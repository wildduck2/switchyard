---
id: the-aborted-state
title: "The aborted state"
summary: "An error inside a transaction does not just fail one statement. It poisons the transaction, and every statement you send after it earns the same refusal until you end the block. That second message is the one that reaches your logs and your exception handler, which is why an incident report so often names a division by zero that nobody can find. This lesson produces the state deliberately, reads its two SQLSTATEs, lists the four statements it will still accept, and measures what it is holding on the server, which turns out to be less than people fear. Then it gets out of the state two ways - the blunt rollback that discards everything, and the savepoint that keeps the work done before the error - and shows the one way of sending the savepoint rescue that silently does not work."
minutes: 50
objectives:
  - Produce the aborted state and read both SQLSTATEs it reports
  - Say which statements the state accepts and what COMMIT does inside it
  - Measure what an aborted transaction holds compared with a healthy open one
  - Recover the usable part of a transaction with SAVEPOINT and ROLLBACK TO
  - Explain why the same rescue fails when it is sent as one multi-statement string
  - Read the transaction status and the two exception classes from a driver
  - Contrast PostgreSQL with engines where a failed statement leaves the transaction usable
sources:
  - title: "PostgreSQL ROLLBACK TO SAVEPOINT"
    url: https://www.postgresql.org/docs/18/sql-rollback-to.html
  - title: "PostgreSQL error codes"
    url: https://www.postgresql.org/docs/18/errcodes-appendix.html
resources:
  - kind: reference
    title: "PostgreSQL SAVEPOINT"
    url: https://www.postgresql.org/docs/18/sql-savepoint.html
  - kind: reference
    title: "psycopg 3 transaction blocks"
    url: https://www.psycopg.org/psycopg3/docs/basic/transactions.html#transaction-blocks
  - kind: reference
    title: "MySQL rollback on error"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-error-handling.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The previous two lessons built transactions and showed where their boundaries fall. This one is about what happens inside a transaction when a statement fails, and it is the single most common source of confusion in this part of the system.

The short version is that a failed statement does not just fail. It marks the whole transaction as doomed, and from that moment the server refuses every statement you send until you end the block. The refusal has its own message and its own error code, and because it is the one that repeats, it is the one that ends up in logs and exception handlers. A great many hours have been spent debugging the second error.

```console runnable
$ mkdir -p /home/learner/lab/ab-lab && cd /home/learner/lab/ab-lab && rm -f *.sql *.py ab.db && psql -q -c "DROP TABLE IF EXISTS ab_t" 2>/dev/null; mysql learner -N -B -e "drop table if exists ab_m" 2>/dev/null; echo ready
ready
```

One table with one row, which is all the state this lesson needs.

```console runnable
$ psql -q -c "create table ab_t (id int primary key)" -c "insert into ab_t values (1)" && psql -q -tAc "select count(*) from ab_t"
1
```

## An error outside a transaction block costs nothing

Start with the case that does not produce the state at all, because the contrast is the whole point. Two statements arrive on one connection, as two separate messages, with no `BEGIN` anywhere. The first one fails.

```console runnable
$ printf 'select 1/0;\nselect 1;\n' | psql -q -tA 2>&1
ERROR:  division by zero
1
```

The error is reported and the next statement runs normally. There is nothing to poison, because the implicit transaction around the failing statement was opened and closed by that statement alone. It opened, it failed, it rolled back, and it ended. The session that is left is a session with no transaction open.

That is why a script full of independent statements survives an error in the middle, and it is the behaviour people have in mind when they are surprised by what comes next.

## The second error is the one you will see

Now the same two statements inside an explicit block. The invocation drops `-q` so the command tags are visible.

```console runnable
$ printf 'begin;\nselect 1/0;\nselect 1;\ncommit;\n' | psql 2>&1 | head -5
BEGIN
ERROR:  division by zero
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
```

Four lines for four statements. `BEGIN` succeeded. The division failed, as it did a moment ago. The `select 1` - a statement that cannot fail - failed anyway, with a message about the transaction rather than about itself. And the `COMMIT` reported the tag `ROLLBACK`, which is the server telling you that the thing you asked to commit was discarded instead.

The two errors carry different codes, which is how code is supposed to tell them apart.

```console runnable
$ printf '\\set VERBOSITY verbose\nbegin;\nselect 1/0;\nselect 1;\nrollback;\n' | psql -q 2>&1 | grep -E "^ERROR"
ERROR:  22012: division by zero
ERROR:  25P02: current transaction is aborted, commands ignored until end of transaction block
```

`22012` is division by zero, a real complaint about a real statement. `25P02` is the aborted state, and it is not a complaint about the statement that earned it at all - the server never looked at that statement. It saw a transaction marked as doomed and declined to do any more work in it.

The practical consequence is a monitoring one. If your error reporting keeps the last error, or the most frequent one, you will see `25P02` and the statement that was perfectly fine. The useful error is the first one, and in a long transaction the first one may be thousands of messages back.

Nothing in the table changed, which is the one thing that did go right.

```console runnable
$ psql -q -tAc "select count(*) from ab_t"
1
```

## What the state will accept

The refusal is not selective. Send three more statements of entirely different kinds and all three earn the same answer.

```console runnable
$ printf 'begin;\nselect 1/0;\nselect 1;\nshow transaction_isolation;\nsavepoint q;\nrollback;\n' | psql -q -tA 2>&1 | head -5
ERROR:  division by zero
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ERROR:  current transaction is aborted, commands ignored until end of transaction block
```

A read, a `SHOW` of a setting, and a new `SAVEPOINT` - all refused. The last one is worth noticing, because the obvious recovery idea is to put a savepoint in once things have gone wrong, and that is exactly the statement the state will not take. The savepoint has to exist before the error.

This is a property of the session, not of how the statements were delivered. The same thing happens when each statement is its own `-c` option, because the options share one connection.

```console runnable
$ psql -q -tA -c "BEGIN" -c "select 1/0" -c "select 1" -c "COMMIT" 2>&1
ERROR:  division by zero
ERROR:  current transaction is aborted, commands ignored until end of transaction block
```

There are exactly four statements the state accepts, and they all end the transaction or rewind it: `COMMIT` (and its synonym `END`), `ROLLBACK` (and `ABORT`), and `ROLLBACK TO SAVEPOINT`. The first of those deserves a careful look, because of what it does not do.

```console runnable
$ printf 'begin;\nselect 1/0;\ncommit;\n' | psql 2>&1 | head -3
BEGIN
ERROR:  division by zero
ROLLBACK
```

The client asked to commit. The server did not raise an error, did not refuse the statement, and did not commit anything. It returned the tag `ROLLBACK`. Code that treats a `COMMIT` which raised no exception as a successful commit is wrong here, and the only signal available is the tag. Most drivers hide the tag, which is why the safe habit is to decide what to do based on whether anything failed earlier rather than on what `COMMIT` reported.

And `ROLLBACK TO SAVEPOINT` is accepted, but only for a savepoint that exists. A name that was never established earns a third code.

```console runnable
$ printf '\\set VERBOSITY verbose\nbegin;\nselect 1/0;\nrollback to savepoint nope;\nrollback;\n' | psql -q 2>&1 | grep -E "^ERROR"
ERROR:  22012: division by zero
ERROR:  3B001: savepoint "nope" does not exist
```

`3B001` rather than `25P02`, which tells you the statement was considered and rejected on its own merits. The transaction is still aborted afterwards.

## What an aborted transaction is holding

A session sitting in this state looks alarming in a monitoring view, and the usual assumption is that it is holding everything a healthy open transaction holds. Measure it instead.

The pattern is the one from the first lesson of this module, with one change: the paused session cannot run `pg_sleep`, because `pg_sleep` is a statement and the state refuses statements. So the pause happens on the client side, between the write that fails and the rollback.

```console runnable
$ ((printf "BEGIN;\nupdate ab_t set id = 5 where id = 1;\nselect 1/0;\n"; sleep 6; printf "ROLLBACK;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction (aborted)'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select state, backend_xid is null as no_xid, xact_start is null as no_start from pg_stat_activity where state = 'idle in transaction (aborted)'"
idle in transaction (aborted)|t|t
```

The state has a name of its own, and it is the name to search for: `idle in transaction (aborted)`. Both other columns are null. The transaction wrote a row, so it had been assigned a transaction id - and that id is gone, along with the transaction start time. The server released both when the transaction aborted. The block is still open as far as the protocol is concerned, but the backend has already rolled back the work.

So how many locks is it holding?

```console runnable
$ psql -tA -c "select count(*) from pg_locks l join pg_stat_activity a on a.pid = l.pid where a.state = 'idle in transaction (aborted)'"
0
```

None. Not one lock of any kind, including the table locks every statement takes. The proof that this is real and not a reporting artefact is to go and write the row that session updated.

```console runnable
$ psql -q -tA -c "update ab_t set id = 7 where id = 1" -c "select string_agg(id::text, ',' order by id) from ab_t" -c "select state from pg_stat_activity where state like 'idle in transaction%'"
7
idle in transaction (aborted)
```

The update returned immediately rather than waiting, the row is now 7, and the other session is still sitting there aborted. Had it held its row lock, this statement would have blocked until the rollback six seconds later.

```console runnable
$ wait; psql -q -tA -c "select string_agg(id::text, ',' order by id) from ab_t"
7
```

Compare that with a transaction in the healthy open state, doing exactly the same write and then pausing without failing.

```console runnable
$ ((printf "BEGIN;\nupdate ab_t set id = 9 where id = 7;\n"; sleep 6; printf "ROLLBACK;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select state, backend_xid is null as no_xid, xact_start is null as no_start from pg_stat_activity where state = 'idle in transaction'" -c "select count(*) from pg_locks l join pg_stat_activity a on a.pid = l.pid where a.state = 'idle in transaction' and l.relation = 'ab_t'::regclass"
idle in transaction|f|f
1
```

```console runnable
$ wait; echo "the healthy one held a lock the aborted one did not"
the healthy one held a lock the aborted one did not
```

An xid, a start time, and a lock on the table. That is the state worth paging about, and the one the previous lesson warned about on pooled connections. The aborted state is the less dangerous of the two: it is holding a connection slot and nothing else.

Which does not make it harmless. A connection returned to a pool in this state will refuse the next borrower's first statement with `25P02`, and the application will report an error about a statement that had nothing wrong with it. The cure is for whoever hands the connection back to roll it back first, and [[monitoring]] covers finding both states on a running server.

## Getting out with the work you already did

A plain `ROLLBACK` always works and always throws away the whole transaction. The more interesting exit keeps the part that succeeded, using a savepoint established before the error.

```console runnable
$ psql -tA -c "BEGIN" -c "savepoint s1" -c "select 1/0" -c "rollback to savepoint s1" -c "select 2" -c "COMMIT" 2>&1
BEGIN
SAVEPOINT
ERROR:  division by zero
ROLLBACK
2
COMMIT
```

Six statements, and read the tags in order. The savepoint was established while things were fine. The division failed and aborted the transaction. `ROLLBACK TO SAVEPOINT` was accepted, and reported the tag `ROLLBACK` - the same word, confusingly, that a full rollback reports. After it the transaction is usable again: `select 2` ran and returned a row, and the `COMMIT` reported `COMMIT` rather than `ROLLBACK`, so this time the work landed.

With real writes the effect is clearer. Three inserts, the middle one a duplicate key, with a savepoint in front of it.

```console runnable
$ psql -q -c "truncate ab_t" -c "insert into ab_t values (1)" && printf 'begin;\ninsert into ab_t values (2);\nsavepoint s1;\ninsert into ab_t values (1);\nrollback to savepoint s1;\ninsert into ab_t values (3);\ncommit;\n' | psql -q 2>&1 | head -2
ERROR:  duplicate key value violates unique constraint "ab_t_pkey"
DETAIL:  Key (id)=(1) already exists.
```

```console runnable
$ psql -q -tAc "select string_agg(id::text, ',' order by id) from ab_t"
1,2,3
```

The error was reported and the transaction committed anyway, with both the insert before the savepoint and the insert after the rescue. Only the failing statement was undone.

## The same rescue that quietly does not work

Now the same seven statements, in the same order, over the same kind of connection - sent as one `psql -c` string rather than one per line.

```console runnable
$ psql -q -c "truncate ab_t" -c "insert into ab_t values (1)" && psql -q -tA -c "BEGIN; insert into ab_t values (2); savepoint s1; insert into ab_t values (1); rollback to savepoint s1; insert into ab_t values (3); COMMIT" 2>&1 | head -2
ERROR:  duplicate key value violates unique constraint "ab_t_pkey"
DETAIL:  Key (id)=(1) already exists.
```

```console runnable
$ psql -q -tAc "select string_agg(id::text, ',' order by id) from ab_t"
1
```

One row. The same statements, the same savepoint, the same rescue, and nothing survived.

The reason is the rule from the previous lesson. Several statements in one string are one protocol message, and when a statement inside a message fails, the server abandons the rest of that message. The `rollback to savepoint s1` was never executed - not refused, not reported, just never reached. Then the message ended, which ended the implicit transaction, which rolled everything back.

This is worth holding on to, because it is a failure that leaves no trace. There is no second error complaining that the rescue did not run. The only evidence is the missing rows. A savepoint rescue has to be sent as its own message, which is what every driver does when you call its methods one at a time, and what psql does for every line of a script.

## The exception handler that keeps the transaction alive

There is one place where an error inside a transaction does not abort it, and it is worth knowing because it looks like a contradiction. A `BEGIN ... EXCEPTION` block in PL/pgSQL runs its body in a subtransaction, which is a savepoint under another name.

```console runnable
$ psql -q -tA -c "BEGIN; do \$\$ begin perform 1/0; exception when division_by_zero then raise notice 'caught inside the block'; end \$\$; select 'the transaction is still alive'; COMMIT" 2>&1
NOTICE:  caught inside the block
the transaction is still alive
```

The division failed, the handler caught it, and the statement after the block ran normally in a transaction that was never marked doomed - in a multi-statement string, where the previous section showed that a real error ends the message. The handler rolled back to the implicit savepoint the block established on entry and carried on. That is the mechanism behind every piece of PL/pgSQL that catches an error and keeps going, and [[functions-and-procedures]] builds on it.

The cost is the same cost a savepoint has, which the next lesson prices: a subtransaction per block entry, so a handler inside a loop over a million rows is a million subtransactions.

## The exit status, and the script that carried on

psql reports an error and keeps reading. By default that includes transaction errors, and the exit status at the end says nothing happened.

```console runnable
$ printf 'begin;\nselect 1/0;\nrollback;\n' | psql -q > /dev/null 2>&1; echo "exit $?"
exit 0
```

Zero, after a transaction that aborted. A deploy script that tests `$?` here concludes the migration worked. The flag that changes it is the one the previous lesson used for a different purpose.

```console runnable
$ printf '\\set ON_ERROR_STOP on\nbegin;\nselect 1/0;\nrollback;\n' | psql -q > /dev/null 2>&1; echo "exit $?"
exit 3
```

Three, and psql stopped at the error rather than reading on. `ON_ERROR_STOP on` belongs in every script that a machine runs, and [[psql-in-depth]] covers the rest of psql's variables.

## From a driver

Everything so far has been psql, which reports errors as text and keeps reading. A driver raises exceptions instead, and the interesting question is what the connection looks like between them. psycopg exposes it as a transaction status on the connection.

```console runnable
$ cd /home/learner/lab/ab-lab && printf 'import psycopg\nc = psycopg.connect("dbname=learner")\ntry:\n    c.execute("select 1/0")\nexcept Exception as e:\n    print("first", type(e).__name__, e.sqlstate, c.info.transaction_status.name)\ntry:\n    c.execute("select 1")\nexcept Exception as e:\n    print("second", type(e).__name__, e.sqlstate, c.info.transaction_status.name)\nc.rollback()\nprint("after rollback", c.info.transaction_status.name)\n' > abort.py && cat abort.py
import psycopg
c = psycopg.connect("dbname=learner")
try:
    c.execute("select 1/0")
except Exception as e:
    print("first", type(e).__name__, e.sqlstate, c.info.transaction_status.name)
try:
    c.execute("select 1")
except Exception as e:
    print("second", type(e).__name__, e.sqlstate, c.info.transaction_status.name)
c.rollback()
print("after rollback", c.info.transaction_status.name)
```

Three things get printed for each failure: the exception class, the SQLSTATE the server sent, and the status the connection is in afterwards.

```console runnable
$ cd /home/learner/lab/ab-lab && python3 abort.py
first DivisionByZero 22012 INERROR
second InFailedSqlTransaction 25P02 INERROR
after rollback IDLE
```

The two codes are the ones psql showed, and the driver has turned each into its own class. That is the part worth building on. A handler written for `DivisionByZero` describes a bug in a query; a handler that catches `InFailedSqlTransaction` describes a program that kept using a connection it had already broken. They are different problems and the driver lets you tell them apart without reading any message text.

`INERROR` is the third of the three statuses the previous lesson listed, and it is what `idle in transaction (aborted)` looks like from the client side. Note that there was no `BEGIN` in this script - the driver sent one on the first statement, because its autocommit is off by default, which is how a single failed `execute` leaves a connection unusable in a program that never mentioned transactions.

The rollback puts it back to `IDLE`. In a long-lived program the rule follows directly: anywhere you catch a database error, roll back before you use the connection again.

The driver also has a block that makes savepoints for you, and nesting two of them is the recovery pattern from earlier without any savepoint statements written by hand.

```console runnable
$ cd /home/learner/lab/ab-lab && psql -q -c "truncate ab_t" -c "insert into ab_t values (1)" && printf 'import psycopg\nc = psycopg.connect("dbname=learner")\nwith c.transaction():\n    c.execute("insert into ab_t values (10)")\n    try:\n        with c.transaction():\n            c.execute("insert into ab_t values (1)")\n    except Exception as e:\n        print("inner failed", e.sqlstate, c.info.transaction_status.name)\n    c.execute("insert into ab_t values (11)")\nprint("the outer block committed")\n' > nested.py && python3 nested.py
inner failed 23505 INTRANS
the outer block committed
```

The inner block failed with `23505`, a unique violation. The status printed inside the handler is `INTRANS`, not `INERROR` - the inner block rolled back to its savepoint on the way out, so by the time the handler ran the connection was healthy again. The insert after it worked, and the outer block committed on a normal exit.

```console runnable
$ psql -q -tAc "select string_agg(id::text, ',' order by id) from ab_t"
1,10,11
```

Two of the three rows, which is the same answer the hand-written savepoint produced. This is the shape to reach for from application code: an outer block for the unit of work, an inner block around the part that is allowed to fail, and no statement text about transactions anywhere. [[from-application-code]] goes further into connection handling.

## Other engines

The whole lesson rests on a choice PostgreSQL made that is not the only possible one. A failed statement could just fail, leaving the transaction open and usable, and that is what the other two engines here do.

MySQL, with a script that inserts, hits a duplicate key, runs something harmless, inserts again, and commits.

```console runnable
$ mysql learner -N -B -e "create table ab_m (id int primary key) engine=innodb; insert into ab_m values (1)" && cd /home/learner/lab/ab-lab && printf 'start transaction;\ninsert into ab_m values (2);\ninsert into ab_m values (1);\nselect 0 + 1 as still_usable;\ninsert into ab_m values (3);\ncommit;\n' > ab.sql && cat ab.sql
start transaction;
insert into ab_m values (2);
insert into ab_m values (1);
select 0 + 1 as still_usable;
insert into ab_m values (3);
commit;
```

The `--force` flag tells the client to carry on after an error, which is what a driver would do when the program catches the exception and continues.

```console runnable
$ cd /home/learner/lab/ab-lab && mysql learner -N -B --force < ab.sql 2>&1 | head -2
ERROR 1062 (23000) at line 3: Duplicate entry '1' for key 'ab_m.PRIMARY'
1
```

The error was reported, and then `select 0 + 1` returned 1. No second error, no aborted state. The transaction was never poisoned, so the commit at the end committed.

```console runnable
$ mysql learner -N -B -e "select group_concat(id order by id) from ab_m"
1,2,3
```

Three rows. The failed statement rolled back by itself and nothing else did. That is a defensible design - it is what a savepoint around every statement would give you in Postgres - but the consequence is that a transaction can commit with a hole in it, and a program that ignores the error will never know.

Without the flag the client stops reading, and what happens then is worth seeing because it is a different mechanism.

```console runnable
$ cd /home/learner/lab/ab-lab && mysql learner -N -B -e "truncate ab_m; insert into ab_m values (1)" && mysql learner -N -B < ab.sql 2>&1 | head -2
ERROR 1062 (23000) at line 3: Duplicate entry '1' for key 'ab_m.PRIMARY'
```

```console runnable
$ mysql learner -N -B -e "select group_concat(id order by id) from ab_m"
1
```

One row. Not because the transaction was aborted but because the client exited with the transaction still open, and the server rolls back an open transaction when the connection goes away. The same property the first lesson in this module relied on, arriving at the Postgres answer by a completely different route.

SQLite behaves the way MySQL does, with its own flavour of the same flag.

```console runnable
$ cd /home/learner/lab/ab-lab && sqlite3 ab.db "create table t (id int primary key); insert into t values (1);" && printf 'begin;\ninsert into t values (2);\ninsert into t values (1);\nselect 0 + 1;\ninsert into t values (3);\ncommit;\nselect group_concat(id) from t;\n' > sq.sql && sqlite3 ab.db < sq.sql 2>&1 | head -4
Runtime error near line 3: UNIQUE constraint failed: t.id (19)
1
1,2,3
```

The constraint failed on line 3, the next statement ran, and the commit kept both inserts around the failure. The error message names the line and the result code, and the transaction was never in anything like the aborted state.

So when you port a routine from either of those engines, the statement that catches an error and carries on is the one to look at. There it kept working; here the next statement earns `25P02` and the whole unit of work is already lost. The migration is not a matter of changing messages, it is a matter of deciding where the savepoints go.

```console runnable
$ cd /home/learner/lab/ab-lab && rm -f *.sql *.py ab.db && psql -q -c "DROP TABLE IF EXISTS ab_t" && mysql learner -N -B -e "drop table if exists ab_m" && echo tidy
tidy
```

## Check your understanding

```quiz
id: ab-second-code
question: "A statement inside a transaction fails, and the next statement is a plain select 1. What SQLSTATE does that select earn?"
options:
  - text: 25P02, because the transaction is aborted and the server did not look at the statement
    correct: true
  - text: 22012, the same code the first failure reported
    correct: false
  - text: 3B001, because no savepoint exists to recover to
    correct: false
  - text: No error, because select 1 cannot fail
    correct: false
explain: "25P02 means the transaction is in the aborted state. It is not a complaint about the statement that received it, which is why the useful error is always the first one in the transaction."
```

```quiz
id: ab-no-block
question: "The same failing statement is sent with no BEGIN anywhere, followed by another statement on the same connection. What happens to the second statement?"
options:
  - text: It runs normally, because the implicit transaction around the failure already ended
    correct: true
  - text: It earns 25P02, because the connection is in the aborted state
    correct: false
  - text: It runs but is silently discarded
    correct: false
  - text: The connection is closed by the server after the error
    correct: false
explain: "The aborted state exists only inside an explicit transaction block. A failed statement outside one takes its own implicit transaction down with it and leaves the session with nothing open."
```

```quiz
id: ab-commit-tag
question: "COMMIT is sent to a transaction that has already failed. What does the server do?"
options:
  - text: Discards the transaction and returns the command tag ROLLBACK
    correct: true
  - text: Raises an error with SQLSTATE 25P02
    correct: false
  - text: Commits the statements that succeeded before the failure
    correct: false
  - text: Returns the tag COMMIT, having committed nothing
    correct: false
explain: "No error is raised, so a client that only watches for exceptions sees a successful commit. The only signal is the tag, and most drivers do not surface it, which is why the decision has to be based on whether anything failed earlier."
```

```quiz
id: ab-accepts
question: "Which of these is accepted while a transaction is in the aborted state?"
options:
  - text: ROLLBACK TO SAVEPOINT s1, where s1 was established before the error
    correct: true
  - text: SAVEPOINT s1
    correct: false
  - text: SHOW transaction_isolation
    correct: false
  - text: SET lc_time
    correct: false
explain: "The state accepts COMMIT, ROLLBACK, their synonyms, and ROLLBACK TO SAVEPOINT. Everything else earns 25P02, including a new savepoint, which is why the savepoint has to exist before the statement that might fail."
```

```quiz
id: ab-holds
question: "A session has been sitting in idle in transaction (aborted) for ten minutes after writing a row. What is it holding?"
options:
  - text: A connection slot, and nothing else - no locks, no transaction id, no start time
    correct: true
  - text: Its row locks and table locks, until someone rolls it back
    correct: false
  - text: A snapshot that stops vacuum reclaiming dead rows
    correct: false
  - text: The same things a healthy open transaction holds
    correct: false
explain: "The backend already rolled back when the transaction aborted, releasing locks and clearing the transaction id and start time. The block stays open only as a protocol state. A healthy idle in transaction is the dangerous one - it keeps its xid, its start time and its locks."
```

```quiz
id: ab-one-string
question: "A savepoint, a failing insert and a rollback to that savepoint are sent together in one psql -c string. The rows before the savepoint do not survive. Why?"
options:
  - text: The server abandons the rest of a message at the first error, so the rollback to savepoint never ran
    correct: true
  - text: ROLLBACK TO SAVEPOINT is not accepted in the aborted state
    correct: false
  - text: A savepoint cannot be established in the same message as the statement it protects
    correct: false
  - text: psql strips savepoint statements from -c strings
    correct: false
explain: "One string is one protocol message. When a statement in it fails, the remaining statements are never executed, so the rescue is skipped silently and the implicit transaction around the message rolls back. A savepoint rescue has to arrive as its own message."
```

```quiz
id: ab-handler
question: "A PL/pgSQL block with an EXCEPTION clause catches a division by zero inside a transaction. What state is the transaction in afterwards?"
options:
  - text: Usable, because the block ran in a subtransaction that rolled back to its own savepoint
    correct: true
  - text: Aborted, because the error reached the server before the handler
    correct: false
  - text: Committed, because the handler ended the transaction
    correct: false
  - text: Usable, but only until the next statement fails
    correct: false
explain: "A BEGIN block with an EXCEPTION clause establishes an implicit savepoint on entry and rolls back to it when a handler fires. That is the mechanism, and it is also the cost - one subtransaction per entry, which adds up inside a loop."
```

```quiz
id: ab-exit
question: "A psql script runs BEGIN, a failing statement and ROLLBACK. What is the exit status, and what changes it?"
options:
  - text: Zero, and ON_ERROR_STOP on makes it 3 and stops the script at the error
    correct: true
  - text: Three, because an aborted transaction is always a failure
    correct: false
  - text: Zero, and nothing in psql can change it
    correct: false
  - text: One, which is the standard failure status
    correct: false
explain: "By default psql reports the error, keeps reading, and exits zero. A deploy script that tests the exit status concludes the migration worked. ON_ERROR_STOP on fixes both halves of that."
```

```quiz
id: ab-mysql
question: "The same transaction in MySQL hits a duplicate key, the client carries on, and COMMIT runs at the end. What is committed?"
options:
  - text: Everything except the statement that failed, which rolled back on its own
    correct: true
  - text: Nothing, because the failed statement aborted the transaction
    correct: false
  - text: Only the statements before the failure
    correct: false
  - text: Everything, including the duplicate row
    correct: false
explain: "InnoDB rolls back the failing statement and leaves the transaction open and usable, so a program that ignores the error commits a unit of work with a hole in it. Porting such a routine to PostgreSQL means deciding where the savepoints go."
```

## Common mistakes

```mistakes
- mistake: Debugging the error the application reported, when it is the second one.
  fix: A 25P02 names the statement that was refused, not the one that broke. Find the first error in the transaction, which in a long one may be many statements back, and fix that.
- mistake: Catching a database error in application code and carrying on with the same connection.
  fix: Every later statement fails with 25P02 until something rolls back. Issue a rollback in the handler before the connection is used again, and let the unit of work fail rather than reporting an error about an innocent statement.
- mistake: Treating a COMMIT that raised no exception as a successful commit.
  fix: In an aborted transaction the server returns the tag ROLLBACK and raises nothing. Decide based on whether anything failed earlier in the unit of work, since most drivers never show you the tag.
- mistake: Adding a SAVEPOINT after the error, to recover.
  fix: The aborted state refuses SAVEPOINT along with everything else. The savepoint has to be established before the statement that might fail, which means knowing in advance which part is allowed to fail.
- mistake: Sending a savepoint rescue as one multi-statement string.
  fix: The server abandons the rest of a message at the first error, so the ROLLBACK TO SAVEPOINT is never executed and nothing says so. Send the statements one message at a time, which is what a script line and a driver call both do.
- mistake: Rolling back to a savepoint name that was never established.
  fix: That earns 3B001 and leaves the transaction still aborted. Only a savepoint that exists can be rewound to, so the name has to come from a SAVEPOINT the same transaction issued.
- mistake: Hunting an idle in transaction (aborted) session as the cause of a lock wait.
  fix: An aborted transaction holds no locks, no transaction id and no start time - the backend rolled back the moment it aborted. Look for a session in plain idle in transaction, which holds all three.
- mistake: Assuming an aborted connection in a pool is harmless because it holds nothing.
  fix: It refuses the next borrower first statement with 25P02, in code that did nothing wrong. Whatever returns a connection to the pool has to roll it back first.
- mistake: Trusting the exit status of a psql script that uses transactions.
  fix: Without ON_ERROR_STOP the script reads past the error and exits zero. Set it in every script a machine runs, and pair it with --single-transaction when the file is meant to be all or nothing.
- mistake: Porting a routine from MySQL or SQLite that catches an error and keeps going.
  fix: There the transaction stays usable and commits with a hole in it; here the next statement earns 25P02 and the unit of work is already lost. Decide which parts are allowed to fail and put a savepoint around each one.
```

## Practice

```task
id: xb-the-two-errors
title: The two errors and what the state will take
goal: |
  Work in `/home/learner/lab/ab-lab/one`. The table `xb_a (id int primary key)` holds one row, `1`.

  Send a transaction that begins, divides by zero, selects a constant and rolls back, with
  `VERBOSITY verbose` set first so the SQLSTATEs are printed, and record the two codes.

  Then send a transaction that begins, divides by zero and commits, without `-q`, and record the
  last line the client printed.

  Then send a transaction that begins, divides by zero and then tries three more statements of
  different kinds before rolling back, and record how many of them were refused for the same
  reason.

  Then read the table back.

  Write four files:

  - `codes.txt`: two lines, the SQLSTATE of the first error and the SQLSTATE of the second, in that order, five characters each and nothing else.
  - `tag.txt`: one line, the command tag the server returned for the COMMIT.
  - `refused.txt`: one line, the number of statements that were refused because the transaction was aborted.
  - `rows.txt`: one line, the number of rows in the table afterwards.
folder: /home/learner/lab/ab-lab/one
setup: |
  mkdir -p /home/learner/lab/ab-lab/one
  rm -f /home/learner/lab/ab-lab/one/*.txt
  psql -q -c "DROP TABLE IF EXISTS xb_a" -c "create table xb_a (id int primary key)" -c "insert into xb_a values (1)" 2>/dev/null
hints:
  - 'A verbose ERROR line reads ERROR, two spaces, the code, a colon, then the text, so sed can lift the code out of it.'
  - 'grep -c counts matching lines, which is one way to count identical refusals.'
  - 'Without -q psql prints a command tag for every statement, and the tag for the last one is the last line.'
checks:
  - name: The first error is the real one and the second is the aborted state
    run: cd /home/learner/lab/ab-lab/one && test -s codes.txt && cat codes.txt
    expect: |
      22012
      25P02
  - name: COMMIT reported a rollback
    run: cd /home/learner/lab/ab-lab/one && test -s tag.txt && cat tag.txt
    expect: |
      ROLLBACK
  - name: All three later statements were refused
    run: cd /home/learner/lab/ab-lab/one && test -s refused.txt && cat refused.txt
    expect: |
      3
  - name: The table is untouched
    run: cd /home/learner/lab/ab-lab/one && test -s rows.txt && cat rows.txt
    expect: |
      1
solution: |
  cd /home/learner/lab/ab-lab/one
  printf '\\set VERBOSITY verbose\nbegin;\nselect 1/0;\nselect 1;\nrollback;\n' | psql -q 2>&1 | sed -n 's/^ERROR:  \([0-9A-Z]*\):.*/\1/p' > codes.txt
  printf 'begin;\nselect 1/0;\ncommit;\n' | psql 2>&1 | tail -1 > tag.txt
  printf 'begin;\nselect 1/0;\nselect 1;\nshow transaction_isolation;\nsavepoint q;\nrollback;\n' | psql -q 2>&1 | grep -c "current transaction is aborted" > refused.txt
  psql -q -tAc "select count(*) from xb_a" > rows.txt
  cat codes.txt tag.txt refused.txt rows.txt
```

```task
id: xb-what-the-state-holds
title: What the state holds, and what psql reports
goal: |
  Work in `/home/learner/lab/ab-lab/two`. The table `xb_b (id int primary key)` holds one row, `1`.

  Background a session that begins a transaction, divides by zero, pauses on the client side for a
  few seconds and then rolls back. Wait for its state to appear in `pg_stat_activity` rather than
  sleeping a fixed time, and record the state together with whether its transaction start time is
  null.

  Do the same again with a session that begins a transaction, runs a statement that succeeds and
  then pauses, and record the same two things for it.

  Then send a transaction that begins, divides by zero and tries to roll back to a savepoint that
  was never established, with `VERBOSITY verbose` set, and record the SQLSTATE of that refusal.

  Then run a script that begins, divides by zero and rolls back, once with psql as it comes and
  once with `ON_ERROR_STOP` turned on, and record the two exit statuses.

  Write four files:

  - `aborted.txt`: one line, the state of the failed session and whether its xact_start is null, separated by a pipe.
  - `healthy.txt`: one line, the same two values for the session that did not fail.
  - `missing.txt`: one line, the SQLSTATE earned by rolling back to a savepoint that does not exist.
  - `exit.txt`: two lines, the exit status without ON_ERROR_STOP and then with it.
folder: /home/learner/lab/ab-lab/two
setup: |
  mkdir -p /home/learner/lab/ab-lab/two
  rm -f /home/learner/lab/ab-lab/two/*.txt
  psql -q -c "DROP TABLE IF EXISTS xb_b" -c "create table xb_b (id int primary key)" -c "insert into xb_b values (1)" 2>/dev/null
hints:
  - 'The failed session cannot run pg_sleep, so the pause belongs in the shell between the failing statement and the rollback.'
  - 'An until loop that polls pg_stat_activity and sleeps a tenth of a second is the way to wait for a state to appear.'
  - 'The two states have different names, so a query can ask for one exactly rather than with a pattern.'
checks:
  - name: The aborted session kept no start time
    run: cd /home/learner/lab/ab-lab/two && test -s aborted.txt && cat aborted.txt
    expect: |
      idle in transaction (aborted)|t
  - name: The healthy one did
    run: cd /home/learner/lab/ab-lab/two && test -s healthy.txt && cat healthy.txt
    expect: |
      idle in transaction|f
  - name: A savepoint that does not exist earns its own code
    run: cd /home/learner/lab/ab-lab/two && test -s missing.txt && cat missing.txt
    expect: |
      3B001
  - name: The exit status only tells the truth when asked to
    run: cd /home/learner/lab/ab-lab/two && test -s exit.txt && cat exit.txt
    expect: |
      0
      3
solution: |
  cd /home/learner/lab/ab-lab/two
  ((printf "BEGIN;\nselect 1/0;\n"; sleep 4; printf "ROLLBACK;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction (aborted)'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select state, xact_start is null from pg_stat_activity where state = 'idle in transaction (aborted)'" > aborted.txt; wait
  ((printf "BEGIN;\nselect 1;\n"; sleep 4; printf "ROLLBACK;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select state, xact_start is null from pg_stat_activity where state = 'idle in transaction'" > healthy.txt; wait
  printf '\\set VERBOSITY verbose\nbegin;\nselect 1/0;\nrollback to savepoint nope;\nrollback;\n' | psql -q 2>&1 | sed -n 's/^ERROR:  \([0-9A-Z]*\):.*/\1/p' | tail -1 > missing.txt
  printf 'begin;\nselect 1/0;\nrollback;\n' | psql -q > /dev/null 2>&1; echo "$?" > exit.txt
  printf '\\set ON_ERROR_STOP on\nbegin;\nselect 1/0;\nrollback;\n' | psql -q > /dev/null 2>&1; echo "$?" >> exit.txt
  cat aborted.txt healthy.txt missing.txt exit.txt
```

```task
id: xb-getting-out-with-the-work
title: Two ways out, and the one that silently is not
goal: |
  Work in `/home/learner/lab/ab-lab/three`. The table `xb_c (id int primary key)` holds one row, `1`.

  Send a transaction, one statement per line, that inserts `2`, establishes a savepoint, inserts `1`
  and fails on the duplicate, rolls back to the savepoint, inserts `3` and commits. Read the ids
  back.

  Then put the table back to one row and send exactly the same seven statements as a single psql
  `-c` string. Read the ids back again.

  Then write a program that uses the installed driver to divide by zero, then run a second statement
  on the same connection, then roll back, printing the connection transaction status after the first
  failure, the SQLSTATE of the second failure, and the status after the rollback.

  Then put the table back to one row and write a second program that opens a transaction block,
  inserts `10`, opens a nested block that inserts a duplicate `1` and catches the failure, inserts
  `11`, and leaves the outer block normally. Read the ids back.

  Write four files:

  - `kept.txt`: one line, the ids after the line-by-line transaction, comma separated and in order.
  - `lost.txt`: one line, the ids after the same statements in one string.
  - `driver.txt`: one line, the status after the first failure, the SQLSTATE of the second, and the status after the rollback, separated by pipes.
  - `nested.txt`: one line, the ids after the nested blocks, comma separated and in order.
folder: /home/learner/lab/ab-lab/three
setup: |
  mkdir -p /home/learner/lab/ab-lab/three
  rm -f /home/learner/lab/ab-lab/three/*.txt /home/learner/lab/ab-lab/three/*.py
  psql -q -c "DROP TABLE IF EXISTS xb_c" -c "create table xb_c (id int primary key)" -c "insert into xb_c values (1)" 2>/dev/null
hints:
  - 'string_agg with an order by inside it puts the ids on one line in order.'
  - 'The driver is psycopg, and the status lives on c.info.transaction_status.name while the code lives on the exception as sqlstate.'
  - 'A nested transaction block is c.transaction() used twice, and the inner one becomes a savepoint.'
checks:
  - name: Line by line, the savepoint rescue works
    run: cd /home/learner/lab/ab-lab/three && test -s kept.txt && cat kept.txt
    expect: |
      1,2,3
  - name: The same statements in one string keep nothing
    run: cd /home/learner/lab/ab-lab/three && test -s lost.txt && cat lost.txt
    expect: |
      1
  - name: The driver reports the state and the second code
    run: cd /home/learner/lab/ab-lab/three && test -s driver.txt && cat driver.txt
    expect: |
      INERROR|25P02|IDLE
  - name: Nested blocks keep the work around the failure
    run: cd /home/learner/lab/ab-lab/three && test -s nested.txt && cat nested.txt
    expect: |
      1,10,11
solution: |
  cd /home/learner/lab/ab-lab/three
  printf 'begin;\ninsert into xb_c values (2);\nsavepoint s1;\ninsert into xb_c values (1);\nrollback to savepoint s1;\ninsert into xb_c values (3);\ncommit;\n' | psql -q > /dev/null 2>&1
  psql -q -tAc "select string_agg(id::text, ',' order by id) from xb_c" > kept.txt
  psql -q -c "truncate xb_c" -c "insert into xb_c values (1)"
  psql -q -tA -c "BEGIN; insert into xb_c values (2); savepoint s1; insert into xb_c values (1); rollback to savepoint s1; insert into xb_c values (3); COMMIT" > /dev/null 2>&1
  psql -q -tAc "select string_agg(id::text, ',' order by id) from xb_c" > lost.txt
  printf 'import psycopg\nc = psycopg.connect("dbname=learner")\ntry:\n    c.execute("select 1/0")\nexcept Exception as e:\n    a = c.info.transaction_status.name\ntry:\n    c.execute("select 1")\nexcept Exception as e:\n    b = e.sqlstate\nc.rollback()\nprint(a + "|" + b + "|" + c.info.transaction_status.name)\n' > driver.py
  python3 driver.py > driver.txt
  psql -q -c "truncate xb_c" -c "insert into xb_c values (1)"
  printf 'import psycopg\nc = psycopg.connect("dbname=learner")\nwith c.transaction():\n    c.execute("insert into xb_c values (10)")\n    try:\n        with c.transaction():\n            c.execute("insert into xb_c values (1)")\n    except Exception:\n        pass\n    c.execute("insert into xb_c values (11)")\n' > nested.py
  python3 nested.py
  psql -q -tAc "select string_agg(id::text, ',' order by id) from xb_c" > nested.txt
  cat kept.txt lost.txt driver.txt nested.txt
```
