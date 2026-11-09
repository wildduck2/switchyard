---
id: transactions-in-code
title: "Transactions in code"
objective: "Hold a transaction across application calls safely, and name the patterns that leak one."
objectives:
  - "Explain why a psycopg connection is not autocommit by default, and what closing one without committing does."
  - "Use a transaction block and savepoints to commit on success and roll back part or all of the work on failure."
  - "Read a connection's transaction status and spot a leaked or aborted transaction in pg_stat_activity."
  - "Name the patterns that leak a transaction - an idle open one, an aborted one, one handed back to a pool - and the discipline that prevents each."
---

The lessons so far have run one statement at a time and let each one stand on its own. Real application code does not. It reads a row, decides something, writes two others, and needs all of that to happen together or not at all, which is what a transaction is. From a terminal a transaction is three words you type, `BEGIN`, your work, `COMMIT`, and if you forget the last one the worst that happens is you notice. From application code the transaction is held open by an object in your program, and the mistakes are quieter: a transaction nobody committed, a transaction nobody rolled back, a transaction handed to the next piece of code still open. Each of those holds locks and a snapshot on the server for as long as the object lives, which in a long-running program can be a very long time.

This lesson is about holding a transaction correctly from code and about the specific ways code leaks one. It uses psycopg, the driver the rest of the module uses, but the shapes are the same in every driver: an autocommit switch, a block that commits or rolls back for you, savepoints for partial rollback, and a status you can read to find out what state the connection is in. Everything runs against a throwaway cluster with one small table, and the course server is never touched.

## The lab, and the driver's default

One row to start with, in a table called `ledger`.

```console runnable
$ psql -w -X -d "$A" -c "select * from ledger"
 id |  note   
----+---------
  1 | opening
(1 row)
```

The first thing to know about the driver is the thing that surprises people coming from `psql`: a psycopg connection is **not** in autocommit by default. The first statement you run opens a transaction, and nothing you write is durable until you call `commit()`. Run an insert, do not commit, close the connection, and the row is gone.

```console runnable
$ python3 tx.py noauto
fresh status:     IDLE
after insert:     INTRANS
rows after close: 1
after commit:     IDLE
rows after commit: 2
```

Read that top to bottom. A fresh connection is `IDLE`, meaning no transaction is open. The insert moved it to `INTRANS`, a transaction in progress. Closing the connection without committing rolled that transaction back, so a second connection counts one row, the original. Only when the same sequence ends in `commit()` does the connection return to `IDLE` with the work saved, and the second connection now counts two. The lesson of the block is that in this driver, forgetting to commit is not a no-op, it is a rollback.

## Autocommit, and when you can set it

Turn autocommit on and each statement is its own transaction, committed the moment it finishes, which is what `psql` does and what you want for one-shot statements that do not need to be grouped.

```console runnable
$ python3 tx.py auto
fresh status:     IDLE
after insert:     IDLE
rows, no commit:  2
```

With autocommit on the connection never leaves `IDLE`: the insert committed immediately and the second connection saw it with no `commit()` call at all. The one rule is that you cannot flip the switch in the middle of a transaction, because there is an open transaction the switch would have to decide the fate of.

```console runnable
$ python3 tx.py autoerr
refused: can't change 'autocommit' now: connection in transaction status INTRANS
status: INTRANS
```

Running a statement opened a transaction, and the attempt to set autocommit then was refused with `can't change 'autocommit' now: connection in transaction status INTRANS`. Autocommit is something you decide when you open the connection, or at least while it is idle, not something you toggle mid-flight.

## What the server actually sees

The driver does not have a private notion of a transaction; it sends the same `BEGIN` and `COMMIT` a person would type. With statement logging on, a committed unit of work shows all three.

```console runnable
$ python3 tx.py showbegin >/dev/null 2>&1; grep -iE "begin|insert|commit" a/server.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /"
TIME [PID] learner@postgres LOG:  statement: BEGIN
TIME [PID] learner@postgres LOG:  statement: insert into ledger values (2, 'x')
TIME [PID] learner@postgres LOG:  statement: COMMIT
```

`BEGIN`, the insert, `COMMIT`, in order. When you use the managed block in the next section, this is what it emits for you; there is nothing happening on the server that you could not have typed yourself. The value of the driver's tools is not new machinery, it is not forgetting the `COMMIT`.

## The transaction block

Writing `commit()` and `rollback()` by hand means every exception path has to remember to roll back, and the ones that forget are exactly the leaks this lesson is about. psycopg's answer is a block: `with conn.transaction():` opens a transaction, commits it when the block ends normally, and rolls it back if the block raises.

```console runnable
$ python3 tx.py ctx
after a clean block: 3
caught:              boom
after a failed block: 3
```

The clean block inserted two rows and committed, taking the count from one to three. The second block inserted a row and then raised; the exception was caught outside the block, and the count stayed at three, because leaving the block through an exception rolled its transaction back. The row that the failed block inserted was never committed. This is the shape to reach for: let the block decide commit against rollback from whether your code succeeded, instead of threading that decision through every return and every except by hand.

## Savepoints, for rolling back part of the work

Blocks nest, and a nested block is not a second transaction, it is a savepoint inside the first. A savepoint is a named point you can roll back to without abandoning the whole transaction, which is how you make one piece of the work optional.

```console runnable
$ python3 tx.py savepoint
inner rolled back, outer continues
rows: [(1, 'opening'), (2, 'outer-A'), (4, 'outer-C')]
```

The outer block inserted `outer-A`, the inner block inserted `inner-B` and then failed, and the outer block carried on and inserted `outer-C`. The committed rows are `opening`, `outer-A` and `outer-C`: the inner failure rolled back `inner-B` alone and left the surrounding transaction intact. What psycopg sent to do that is visible in the log.

```console runnable
$ : > a/server.log; python3 tx.py savepoint >/dev/null 2>&1; grep -iE "savepoint|release|rollback" a/server.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /"
TIME [PID] learner@postgres LOG:  statement: SAVEPOINT "_pg3_2"
TIME [PID] learner@postgres LOG:  statement: ROLLBACK TO "_pg3_2"
TIME [PID] learner@postgres LOG:  statement: RELEASE "_pg3_2"
```

The inner block became `SAVEPOINT "_pg3_2"`, its failure became `ROLLBACK TO "_pg3_2"`, and tidying up became `RELEASE "_pg3_2"`. The outer block was the real `BEGIN` and `COMMIT`. A nested transaction block is a savepoint; that is the whole of what nesting means here.

## The connection's transaction status

Every psycopg connection carries a status you can read, and it is the fastest way to answer the question a leak poses, which is whether this connection is in a transaction right now.

```console runnable
$ python3 tx.py status
start:        IDLE
in txn:       INTRANS
after error:  INERROR
after rollback: IDLE
```

`IDLE` is no transaction. A statement moved it to `INTRANS`, a live transaction. A statement that errored moved it to `INERROR`, a transaction that is still open but has failed and will accept nothing but a rollback. The rollback returned it to `IDLE`. Those four names, read off `conn.pgconn.transaction_status`, are the ground truth about a connection, and the next three sections are each a connection stuck in one of them.

## A leaked transaction, seen from the outside

The classic leak is a transaction opened and never ended, often because code opened it, called out to something slow, and the something slow never came back. The connection sits in `INTRANS` holding whatever it touched. You do not have to guess that this has happened; the server shows it.

```console runnable
$ python3 tx.py leaked
observed state:   idle in transaction
has xact_start:   True
writer blocked:   canceling statement due to lock timeout
```

A second connection read this backend's row out of `pg_stat_activity` and found its state to be `idle in transaction` with a transaction start time set: the session is doing nothing and holding a transaction open. The third line is why that is not harmless. The leaked transaction had taken a row lock with `SELECT ... FOR UPDATE`, so another session's `UPDATE` of that row, given a short `lock_timeout`, gave up with `canceling statement due to lock timeout`. An idle-in-transaction session is not idle in its effects: it holds its locks and its snapshot until someone ends it, which is why the previous lesson's `idle_in_transaction_session_timeout` exists to end it for you.

## The aborted transaction

The other stuck state is the failed one. A statement that errors inside a transaction does not just fail; it poisons the transaction, and every statement after it is refused until the transaction is ended. This is the same rule the timeouts lesson met from the cancel side, here from an ordinary SQL error.

```console runnable
$ python3 tx.py aborted
first error:  23505 duplicate key value violates unique constraint "ledger_pkey"
next stmt:    25P02 current transaction is aborted, commands ignored until end of transaction block
observed:     idle in transaction (aborted)
after rollback, rows: 1
```

The first insert succeeded; the second violated the primary key and raised `23505`. From that point the transaction was aborted: the next statement, an innocent `select 1`, was refused with `25P02`, `current transaction is aborted, commands ignored until end of transaction block`. The server's own view, read from `pg_stat_activity`, called the state `idle in transaction (aborted)`, the fourth state and the one that says a connection is holding a transaction open that can do nothing but roll back. After the rollback the connection worked again and the count was back to one. A managed block handles all of this for you; the danger is the hand-rolled code that catches the error, keeps going, and meets `25P02` on the very next line.

## Handing a connection back dirty

Put this together with the pooling lesson and you get the leak that is hardest to find, because the code that causes it and the code that fails are not the same code. A pool hands one connection to a series of callers. If one caller leaves a transaction open and hands the connection back, the next caller inherits it.

```console runnable
$ python3 tx.py handback
caller 1 left status: INTRANS
caller 2 gets status: INTRANS
after rollback:       IDLE
rows (caller-1 gone): 1
```

Caller one did some work and left the connection in `INTRANS`. Caller two was handed the same connection and found it already `INTRANS`, inside a transaction it did not open, carrying a row caller one never committed. A pool's defence is to reset on return: the rollback here is what a pool runs before handing a connection to the next borrower, and after it the connection is `IDLE` and caller one's uncommitted row is gone. This is why the pooling lesson's reset-on-return and this lesson's commit-or-rollback are the same discipline: a connection must leave your hands in the state it reached them, which is idle and clean.

## Read-only, and the unit of work

One more tool belongs on a transaction, which is declaring that it will not write. A read-only transaction lets the server reject a write you did not intend, before it happens.

```console runnable
$ python3 tx.py readonly
refused: 25006 cannot execute INSERT in a read-only transaction
```

The connection was set read-only, and the insert inside the block was refused with `25006`, `cannot execute INSERT in a read-only transaction`. For a code path that is only ever meant to read, this turns a stray write into an error instead of a silent change, and on a replica it is the only kind of transaction you can run at all.

Set against everything above, the discipline is one sentence: one transaction per unit of work, opened as late as you can and ended as early as you can, through a block that commits on success and rolls back on failure, on a connection that is idle before you start and idle again when you are done. Every leak in this lesson is a violation of that one sentence. With the lab understood, the cluster is stopped and its folder removed, and the course server is left alone.

```quiz
id: q-tx-default
question: "You open a psycopg connection, run one `INSERT`, and close the connection without calling `commit()`. What happens to the row?"
options:
  - text: "It is rolled back; a psycopg connection is not autocommit by default, so closing without committing discards the open transaction."
    correct: true
    explain: "The first statement opens a transaction that stays open until you commit; closing the connection rolls it back, so forgetting to commit is a rollback, not a no-op."
  - text: "It is saved, because closing a connection flushes any pending work to disk."
    why: "Closing does the opposite: it rolls back the open transaction. Nothing is flushed on close; only `commit()` makes the work durable."
  - text: "It is saved, because individual statements autocommit unless you open a transaction explicitly."
    why: "That is how `psql` behaves, not psycopg. A psycopg connection starts a transaction on the first statement and needs an explicit commit."
  - text: "The driver raises an error at close time because a transaction is still open."
    why: "There is no error; the rollback is silent. The surprise is precisely that nothing complains and the row is simply gone."
```

```quiz
id: q-tx-block
question: "Inside `with conn.transaction():` your code inserts a row and then raises an exception that you catch outside the block. What is committed?"
options:
  - text: "Nothing from that block; leaving it through an exception rolls its transaction back."
    correct: true
    explain: "The block commits only when it ends normally; any exception leaving it triggers a rollback, so the inserted row is discarded."
  - text: "The row, because it was already executed before the exception was raised."
    why: "Executing a statement does not commit it. The block had not reached its end, so it rolled back, and the executed insert went with it."
  - text: "The row, but only if the exception is caught; an uncaught one would commit it."
    why: "It is the reverse of this and also not about catching: the block rolls back on any exception leaving it, caught or not outside."
  - text: "It depends on whether autocommit is set; with autocommit the row survives."
    why: "A transaction block manages its own begin and end regardless of the autocommit default, and it rolled back on the exception."
```

```quiz
id: q-tx-savepoint
question: "You nest one `with conn.transaction():` inside another. The inner block fails and you catch it; the outer block continues and commits. What is in the table?"
options:
  - text: "The outer block's rows, but not the inner block's; a nested block is a savepoint, and the inner failure rolled back to it alone."
    correct: true
    explain: "psycopg maps a nested transaction to a SAVEPOINT, so the inner failure does a ROLLBACK TO that savepoint and leaves the surrounding transaction intact."
  - text: "Nothing; the inner failure aborts the whole transaction including the outer block."
    why: "A savepoint is exactly what prevents that. The inner rollback is scoped to the savepoint, and the outer transaction keeps going."
  - text: "Everything, because catching the inner exception means it never affected the transaction."
    why: "The inner block did roll back its own work to the savepoint; its rows are gone. Only the outer block's rows remain."
  - text: "The inner block's rows only, because the inner block committed first."
    why: "A nested block does not commit independently; it releases a savepoint. On failure it rolls back to the savepoint, keeping the outer work, not its own."
```

```quiz
id: q-tx-status
question: "A connection's transaction status reads `INERROR` (the server calls it `idle in transaction (aborted)`). What does that mean and what fixes it?"
options:
  - text: "A statement in the open transaction failed; the transaction accepts nothing but a rollback until you end it."
    correct: true
    explain: "An error poisons the transaction, so every later statement is refused with `25P02` until a ROLLBACK returns the connection to IDLE."
  - text: "The connection was dropped by the server and must be reopened."
    why: "The connection is alive, not dropped; `INERROR` is a live connection holding a failed transaction. A rollback, not a reconnect, clears it."
  - text: "The last statement is still running and you must wait for it."
    why: "That would be an active state; `INERROR` means the statement already failed. Nothing is running, and the transaction is stuck awaiting rollback."
  - text: "It is a transient state that clears itself on the next statement."
    why: "The next statement does not clear it; it is refused with `25P02`. Only an explicit rollback or commit ends the aborted transaction."
```

```quiz
id: q-tx-idle-in-txn
question: "`pg_stat_activity` shows a session as `idle in transaction` with a transaction start time set. Why is that not harmless?"
options:
  - text: "The session holds its locks and its snapshot until the transaction ends, blocking other writers and holding back VACUUM."
    correct: true
    explain: "Idle in transaction means no statement is running but a transaction is open, so everything it touched stays locked and its snapshot pins the cluster's horizon."
  - text: "It is harmless; an idle session consumes nothing until it runs a query."
    why: "An idle session consumes no CPU, but an idle transaction still holds locks and a snapshot, which is the cost that matters here."
  - text: "It means the session is leaking memory on the server."
    why: "It is not a memory leak. The problem is held locks and a held snapshot, which is why a short `lock_timeout` lets another writer prove the lock is held."
  - text: "It only matters if the session is a superuser."
    why: "The role is irrelevant. Any idle-in-transaction session holds its locks and snapshot and can block others and bloat the database."
```

```quiz
id: q-tx-pool-leak
question: "A connection pool hands one connection to a series of callers. One caller leaves a transaction open before handing it back. What does the next caller get, and what prevents it?"
options:
  - text: "The next caller inherits a connection already in a transaction; a pool prevents it by rolling back on return."
    correct: true
    explain: "State is not cleared automatically, so the next borrower sees INTRANS and the previous caller's uncommitted work until the pool resets the connection on return."
  - text: "The next caller gets a fresh transaction, because borrowing a connection resets it."
    why: "Borrowing does not reset anything on its own; that is why a pool must run a rollback or DISCARD on return. Otherwise state carries over."
  - text: "The next caller gets an error immediately, so the leak is caught."
    why: "There is no automatic error; the next caller silently runs inside the inherited transaction. The bug surfaces far from its cause, which is what makes it hard to find."
  - text: "Nothing carries over, because each caller opens its own connection."
    why: "The point of a pool is that callers share connections. The inherited transaction is exactly the hazard the reset-on-return discipline exists to stop."
```

```quiz
id: q-tx-autocommit-switch
question: "You run a statement on a non-autocommit connection, then try to set `conn.autocommit = True`. What happens?"
options:
  - text: "It is refused, because a transaction is already open and the switch cannot decide its fate."
    correct: true
    explain: "Autocommit is set while the connection is idle; once a statement has opened a transaction, the driver refuses to change the mode mid-flight."
  - text: "It succeeds and commits the open transaction as a side effect."
    why: "The driver does not quietly commit your transaction for you; it refuses the change. You decide autocommit before opening a transaction."
  - text: "It succeeds and rolls the open transaction back."
    why: "It neither commits nor rolls back; it raises. The open transaction is left exactly as it was for you to end explicitly."
  - text: "It succeeds silently and applies from the next statement."
    why: "There is nothing silent here; the change is refused while a transaction is open. Set autocommit when the connection is idle."
```

```quiz
id: q-tx-readonly
question: "A code path should only ever read. How do you make an accidental write in it fail, and what error does it give?"
options:
  - text: "Mark the transaction read-only; a write then fails with `25006`, `cannot execute INSERT in a read-only transaction`."
    correct: true
    explain: "A read-only transaction turns a stray write into an error before it happens, and it is the only kind of transaction a physical replica will run at all."
  - text: "Grant the role SELECT only; a write then fails with a read-only transaction error."
    why: "Revoking write privileges gives a permission error (`42501`), not a read-only transaction error, and does not help where the role must also write elsewhere."
  - text: "Set `statement_timeout` low so the write is cancelled."
    why: "A timeout cancels slow statements, not writes. It has nothing to do with preventing an unintended change in a read-only path."
  - text: "There is no way to enforce it; you must review the code by hand."
    why: "A read-only transaction enforces it at the server. The write is rejected with `25006` whether or not anyone reviewed the code."
```

```quiz
id: q-tx-unit-of-work
question: "What single discipline prevents every leak in this lesson - the idle open transaction, the aborted one, the one handed back to a pool?"
options:
  - text: "One transaction per unit of work, opened late and ended early through a block, on a connection that is idle before and after."
    correct: true
    explain: "Each leak is a transaction left open past its work; holding one only for the work and ending it through a block that commits or rolls back closes every gap."
  - text: "Always use autocommit, so there is never an open transaction to leak."
    why: "Autocommit suits one-shot statements but cannot group work that must succeed or fail together. The discipline is scoping the transaction, not abolishing it."
  - text: "Open the transaction as early as possible so it is never forgotten."
    why: "Opening early widens the window the transaction holds locks and a snapshot, which is the opposite of what you want. Open late, end early."
  - text: "Set every timeout low so leaked transactions are killed quickly."
    why: "Timeouts are a backstop for when the discipline fails, not the discipline itself. The fix is to scope the transaction so it is never leaked in the first place."
```

A psycopg connection is not autocommit by default. The first statement opens a transaction, nothing is durable until you call `commit()`, and closing the connection without committing rolls the transaction back. In this driver, forgetting to commit is a rollback, not a no-op.

Turn autocommit on and each statement is its own transaction, committed immediately, which is right for one-shot statements. You set autocommit while the connection is idle; the driver refuses to change it once a transaction is open, because there would be an open transaction whose fate the switch cannot decide.

The driver sends the same `BEGIN` and `COMMIT` a person would type; its tools add no new machinery, they just stop you forgetting the `COMMIT`. The main tool is the block: `with conn.transaction():` opens a transaction, commits it when the block ends normally, and rolls it back if the block raises. Let the block decide commit against rollback from whether your code succeeded, instead of threading that through every return and except by hand.

A nested transaction block is not a second transaction, it is a savepoint. psycopg sends `SAVEPOINT`, and an inner failure becomes `ROLLBACK TO` that savepoint, leaving the surrounding transaction intact. That is how you make one part of the work optional without abandoning the rest.

Every connection carries a transaction status you can read: `IDLE` is no transaction, `INTRANS` is a live one, `INERROR` is a failed one that will accept nothing but a rollback. The server's `pg_stat_activity.state` names the same states in words, adding `idle in transaction` and `idle in transaction (aborted)`. Reading one of these is the fastest way to find out whether a connection is leaking a transaction.

A leaked transaction is one opened and never ended. It sits `idle in transaction`, holding its locks and its snapshot: another writer with a short `lock_timeout` gives up against it, and its snapshot holds back VACUUM across the cluster. The previous lesson's `idle_in_transaction_session_timeout` exists to end such a session for you, but the fix is to not leak it.

An error inside a transaction aborts it. The failed statement raises its own SQLSTATE, and every statement after it is refused with `25P02` until a rollback. A managed block handles this; the danger is hand-rolled code that catches the error, keeps going, and meets `25P02` on the next line.

The hardest leak to find comes from a pool: one caller leaves a transaction open and hands the connection back, and the next caller inherits an `INTRANS` connection carrying work it never wrote. A pool's defence is to reset on return, the same rollback this lesson runs; a connection must leave your hands as it reached them, idle and clean.

Declare a read-only transaction on a path that should only read, and a stray write fails with `25006` before it happens; on a replica it is the only transaction you can run. The one discipline behind all of this: one transaction per unit of work, opened late and ended early through a block that commits on success and rolls back on failure, on a connection idle before you start and idle again when you are done.

## Practical tasks

```task
id: tx-t1
title: "The driver transaction model"
folder: /home/learner/lab/tx-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/tx-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6361
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/tx-t1'
  fsync = off
  cluster_name = 'txl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  S="host=127.0.0.1 port=6361 dbname=postgres user=learner"
  psql -w -X -q -d "$S" <<'SQL'
  create table ledger (id int primary key, note text not null);
  insert into ledger values (1, 'opening');
  create role app login password 'labpass';
  grant select, insert, update, delete on ledger to app;
  grant usage on schema public to app;
  SQL
  cp /var/tmp/tx.py $W/tx.py
  echo "setup done"
goal: |
  A cluster is running on port 6361 logging every statement, with a ledger table holding one row and a role called app. tx.py is already written and reads the port from XPORT. Show how the driver handles transactions: that a connection is not autocommit by default, what autocommit changes, when you may set it, and what a transaction block does.
  model.txt: a fresh connection's status, an insert that moves it into a transaction, the row count after closing without a commit, and the count after committing instead.
  autocommit.txt: the same insert with autocommit on, showing the status never leaves idle and the row persists with no commit call.
  switch.txt: an attempt to set autocommit after a statement has opened a transaction, and the refusal.
  block.txt: a transaction block that commits and one that raises, with the row count after each.
hints:
  - 'Set XPORT to 6361 so tx.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are noauto for model.txt, auto for autocommit.txt, autoerr for switch.txt, ctx for block.txt.'
  - 'A psycopg connection is not autocommit by default, so closing without a commit rolls the open transaction back.'
  - 'The status names come from the libpq transaction status: IDLE, INTRANS, INERROR.'
  - 'Setting autocommit is refused once a statement has opened a transaction, with a message naming INTRANS.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/tx-t1
  W=/home/learner/lab/tx-t1
  export XPORT=6361
  echo "=== a connection is not autocommit; forgetting to commit rolls back" > $W/model.txt
  python3 tx.py noauto >> $W/model.txt
  echo "=== autocommit makes each statement its own transaction" > $W/autocommit.txt
  python3 tx.py auto >> $W/autocommit.txt
  echo "=== autocommit cannot be changed inside an open transaction" > $W/switch.txt
  python3 tx.py autoerr >> $W/switch.txt
  echo "=== a transaction block commits on success and rolls back on an exception" > $W/block.txt
  python3 tx.py ctx >> $W/block.txt
  cd $W
  for F in model.txt autocommit.txt switch.txt block.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' model.txt autocommit.txt switch.txt block.txt
  ls -1 model.txt autocommit.txt switch.txt block.txt
checks:
  - name: "a connection is not autocommit by default"
    run: cd /home/learner/lab/tx-t1 && test -s model.txt && cat model.txt
    expect: |
      === a connection is not autocommit; forgetting to commit rolls back
      fresh status:     IDLE
      after insert:     INTRANS
      rows after close: 1
      after commit:     IDLE
      rows after commit: 2
  - name: "autocommit makes each statement its own transaction"
    run: cd /home/learner/lab/tx-t1 && test -s autocommit.txt && cat autocommit.txt
    expect: |
      === autocommit makes each statement its own transaction
      fresh status:     IDLE
      after insert:     IDLE
      rows, no commit:  2
  - name: "autocommit cannot change mid-transaction"
    run: cd /home/learner/lab/tx-t1 && test -s switch.txt && cat switch.txt
    expect: |
      === autocommit cannot be changed inside an open transaction
      refused: can't change 'autocommit' now: connection in transaction status INTRANS
      status: INTRANS
  - name: "a block commits on success, rolls back on failure"
    run: cd /home/learner/lab/tx-t1 && test -s block.txt && cat block.txt
    expect: |
      === a transaction block commits on success and rolls back on an exception
      after a clean block: 3
      caught:              boom
      after a failed block: 3
```

```task
id: tx-t2
title: "What the server sees, and savepoints"
folder: /home/learner/lab/tx-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/tx-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6362
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/tx-t2'
  fsync = off
  cluster_name = 'txl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  S="host=127.0.0.1 port=6362 dbname=postgres user=learner"
  psql -w -X -q -d "$S" <<'SQL'
  create table ledger (id int primary key, note text not null);
  insert into ledger values (1, 'opening');
  create role app login password 'labpass';
  grant select, insert, update, delete on ledger to app;
  grant usage on schema public to app;
  SQL
  cp /var/tmp/tx.py $W/tx.py
  echo "setup done"
goal: |
  A cluster is running on port 6362 with the same setup. tx.py is already written. The driver sends the same BEGIN and COMMIT a person would type; show that, show that a nested block is a savepoint, and read the connection's transaction status through its states.
  begin.txt: the server's log of one committed unit of work, with the timestamp and PID masked.
  savepoint.txt: an outer block and an inner block that fails, with the rows that survive proving the inner failure was scoped to a savepoint.
  savelog.txt: the SAVEPOINT, ROLLBACK TO and RELEASE the nested block emitted, masked.
  status.txt: the transaction status at a fresh connection, inside a transaction, after a failed statement, and after a rollback.
hints:
  - 'Set XPORT to 6362 so tx.py reaches this task cluster.'
  - 'The subcommands are showbegin for begin.txt, savepoint for both savepoint.txt and savelog.txt, status for status.txt.'
  - 'showbegin starts the log at the BEGIN itself, so grep for begin, insert and commit after running it.'
  - 'For savelog.txt truncate a/server.log, run savepoint, and grep for savepoint, release and rollback.'
  - 'A nested transaction block becomes a SAVEPOINT; the inner failure is a ROLLBACK TO that savepoint.'
  - 'The four statuses are IDLE, INTRANS, INERROR and then IDLE again after the rollback.'
solution: |
  cd /home/learner/lab/tx-t2
  W=/home/learner/lab/tx-t2
  export XPORT=6362
  M='s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /'
  echo "=== the server sees BEGIN, the work, and COMMIT" > $W/begin.txt
  python3 tx.py showbegin >/dev/null 2>&1
  grep -iE "begin|insert|commit" a/server.log | sed -E "$M" >> $W/begin.txt
  echo "=== a nested block is a savepoint; the inner failure keeps the outer work" > $W/savepoint.txt
  python3 tx.py savepoint >> $W/savepoint.txt
  echo "=== the savepoint, rollback-to and release the nested block emitted" > $W/savelog.txt
  : > a/server.log
  python3 tx.py savepoint >/dev/null 2>&1
  grep -iE "savepoint|release|rollback" a/server.log | sed -E "$M" >> $W/savelog.txt
  echo "=== the connection's transaction status at each step" > $W/status.txt
  python3 tx.py status >> $W/status.txt
  cd $W
  for F in begin.txt savepoint.txt savelog.txt status.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' begin.txt savepoint.txt savelog.txt status.txt
  ls -1 begin.txt savepoint.txt savelog.txt status.txt
checks:
  - name: "BEGIN, the work, and COMMIT"
    run: cd /home/learner/lab/tx-t2 && test -s begin.txt && cat begin.txt
    expect: |
      === the server sees BEGIN, the work, and COMMIT
      TIME [PID] learner@postgres LOG:  statement: BEGIN
      TIME [PID] learner@postgres LOG:  statement: insert into ledger values (2, 'x')
      TIME [PID] learner@postgres LOG:  statement: COMMIT
  - name: "a nested block is a savepoint"
    run: cd /home/learner/lab/tx-t2 && test -s savepoint.txt && cat savepoint.txt
    expect: |
      === a nested block is a savepoint; the inner failure keeps the outer work
      inner rolled back, outer continues
      rows: [(1, 'opening'), (2, 'outer-A'), (4, 'outer-C')]
  - name: "the savepoint the driver emitted"
    run: cd /home/learner/lab/tx-t2 && test -s savelog.txt && cat savelog.txt
    expect: |
      === the savepoint, rollback-to and release the nested block emitted
      TIME [PID] learner@postgres LOG:  statement: SAVEPOINT "_pg3_2"
      TIME [PID] learner@postgres LOG:  statement: ROLLBACK TO "_pg3_2"
      TIME [PID] learner@postgres LOG:  statement: RELEASE "_pg3_2"
  - name: "the transaction status through its states"
    run: cd /home/learner/lab/tx-t2 && test -s status.txt && cat status.txt
    expect: |
      === the connection's transaction status at each step
      start:        IDLE
      in txn:       INTRANS
      after error:  INERROR
      after rollback: IDLE
```

```task
id: tx-t3
title: "The patterns that leak a transaction"
folder: /home/learner/lab/tx-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/tx-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6363
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/tx-t3'
  fsync = off
  cluster_name = 'txl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  S="host=127.0.0.1 port=6363 dbname=postgres user=learner"
  psql -w -X -q -d "$S" <<'SQL'
  create table ledger (id int primary key, note text not null);
  insert into ledger values (1, 'opening');
  create role app login password 'labpass';
  grant select, insert, update, delete on ledger to app;
  grant usage on schema public to app;
  SQL
  cp /var/tmp/tx.py $W/tx.py
  echo "setup done"
goal: |
  A cluster is running on port 6363 with the same setup. tx.py is already written. Produce the three ways application code leaks a transaction and show each from the outside, then show the read-only transaction that prevents a different mistake.
  idle.txt: a transaction left open and idle, its state in pg_stat_activity, and a second writer blocked by the lock it holds.
  aborted.txt: an error inside a transaction, the code the next statement gets, the aborted state the server reports, and the recovery after a rollback.
  handback.txt: a connection left in a transaction by one caller and inherited by the next, and the rollback that cleans it.
  readonly.txt: a write refused inside a read-only transaction, with its SQLSTATE.
hints:
  - 'Set XPORT to 6363 so tx.py reaches this task cluster.'
  - 'The subcommands are leaked for idle.txt, aborted for aborted.txt, handback for handback.txt, readonly for readonly.txt.'
  - 'The leaked transaction holds a row lock, so a second writer with a short lock_timeout gives up with 55P03.'
  - 'An error aborts the transaction, so the next statement is refused with 25P02 until the rollback.'
  - 'The handback case shows the second caller inheriting an INTRANS connection, which the rollback returns to IDLE.'
  - 'A read-only transaction refuses a write with 25006, cannot execute INSERT in a read-only transaction.'
solution: |
  cd /home/learner/lab/tx-t3
  W=/home/learner/lab/tx-t3
  export XPORT=6363
  echo "=== a transaction left open and idle holds a lock" > $W/idle.txt
  python3 tx.py leaked >> $W/idle.txt
  echo "=== an error aborts the transaction until rollback" > $W/aborted.txt
  python3 tx.py aborted >> $W/aborted.txt
  echo "=== a connection handed back dirty leaks its transaction to the next caller" > $W/handback.txt
  python3 tx.py handback >> $W/handback.txt
  echo "=== a read-only transaction rejects a write" > $W/readonly.txt
  python3 tx.py readonly >> $W/readonly.txt
  cd $W
  for F in idle.txt aborted.txt handback.txt readonly.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' idle.txt aborted.txt handback.txt readonly.txt
  ls -1 idle.txt aborted.txt handback.txt readonly.txt
checks:
  - name: "a leaked transaction holds its locks"
    run: cd /home/learner/lab/tx-t3 && test -s idle.txt && cat idle.txt
    expect: |
      === a transaction left open and idle holds a lock
      observed state:   idle in transaction
      has xact_start:   True
      writer blocked:   canceling statement due to lock timeout
  - name: "an aborted transaction until rollback"
    run: cd /home/learner/lab/tx-t3 && test -s aborted.txt && cat aborted.txt
    expect: |
      === an error aborts the transaction until rollback
      first error:  23505 duplicate key value violates unique constraint "ledger_pkey"
      next stmt:    25P02 current transaction is aborted, commands ignored until end of transaction block
      observed:     idle in transaction (aborted)
      after rollback, rows: 1
  - name: "a connection handed back dirty"
    run: cd /home/learner/lab/tx-t3 && test -s handback.txt && cat handback.txt
    expect: |
      === a connection handed back dirty leaks its transaction to the next caller
      caller 1 left status: INTRANS
      caller 2 gets status: INTRANS
      after rollback:       IDLE
      rows (caller-1 gone): 1
  - name: "a read-only transaction rejects a write"
    run: cd /home/learner/lab/tx-t3 && test -s readonly.txt && cat readonly.txt
    expect: |
      === a read-only transaction rejects a write
      refused: 25006 cannot execute INSERT in a read-only transaction
```
