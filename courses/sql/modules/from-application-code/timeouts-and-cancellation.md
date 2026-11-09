---
id: timeouts-and-cancellation
title: "Timeouts and cancellation"
objective: "Cancel a query from the client and bound it on the server, and explain which one the database obeys."
objectives:
  - "Set each of the five server-side timeouts and read the SQLSTATE and message each one produces."
  - "Cancel a running query from the client and from a third session, and tell a cancel from a timeout by its message."
  - "Say which timeouts abort a statement and which close the connection, and read the difference in the log."
  - "Order two interrupts that race, and name what the application must do after each kind of failure."
---

The lesson before this one built a query by hand and watched a value chosen to be read as syntax take the whole table, then fixed it by binding. The fix assumed one thing the previous lessons never questioned: that the query comes back. A query that binds its parameters perfectly can still run for an hour because the planner chose a bad join, or never return at all because it is waiting behind a lock another session forgot to release, or hold a connection open long after the work is done because the application crashed with a transaction still open. None of those is a bug in the SQL. They are the ways a correct statement goes wrong in time, and the database has a dial for each of them.

This lesson is about those dials and about the other side of the same coin, cancelling a statement that is already running. The server can bound a query before it starts; the client can stop one that has already started; and a third session can reach in and stop either. All three end the statement, two of them with the same SQLSTATE, and the only thing that tells you which happened is the message. Everything here runs against a throwaway cluster, and nothing in it touches the course server or a real system.

## The lab

One cluster on port 6331 logging every statement, with a small table and a role that will stand in for the application. The first thing worth seeing is that every one of the five timeouts is off by default, which is why a fresh server lets a query run forever.

```console runnable
$ psql -w -X -d "$A" -c "select name, setting, unit from pg_settings where name in ('statement_timeout', 'lock_timeout', 'idle_in_transaction_session_timeout', 'transaction_timeout', 'idle_session_timeout') order by name"
                name                 | setting | unit 
-------------------------------------+---------+------
 idle_in_transaction_session_timeout | 0       | ms
 idle_session_timeout                | 0       | ms
 lock_timeout                        | 0       | ms
 statement_timeout                   | 0       | ms
 transaction_timeout                 | 0       | ms
(5 rows)
```

Zero means disabled, and the unit is milliseconds. A brand-new PostgreSQL will wait as long as it takes for anything: a runaway query, a lock, an abandoned transaction, an idle connection. Turning these on is not a tuning nicety, it is the difference between a slow query and a server with no free connections left. Every value below is set small so the lab reaches it in a fraction of a second; in production they are seconds or minutes.

## statement_timeout: a ceiling on one statement

This is the one most people know. It bounds how long a single statement may run before the server cancels it. Set it, then run something that sleeps past it, and the server stops the statement. Here it is first at the SQL level, the way the previous lessons would have shown it, so the error is the plain server message.

```console runnable
$ psql -w -X -d "$A" -c "set statement_timeout='100ms'; select pg_sleep(5)"
SET
ERROR:  canceling statement due to statement timeout
```

The `SET` applied, the `pg_sleep(5)` ran for a tenth of a second, and the server raised `ERROR:  canceling statement due to statement timeout`. From application code the same thing arrives as an exception, and the two things worth reading off it are the SQLSTATE and the message.

```console runnable
$ python3 timeouts.py stmt
sqlstate: 57014
message:  canceling statement due to statement timeout
```

The SQLSTATE is `57014`, which psycopg maps to the exception class `QueryCanceled`, and the message names the cause: a statement timeout. Hold on to that pair, because in a moment two other things will raise the exact same `57014` with a different message, and the message is the only way to tell them apart. The timeout is a ceiling, not a delay: a statement that finishes under it is not touched at all.

```console runnable
$ python3 timeouts.py stmtok
finished under the timeout
```

The sleep of a twentieth of a second under a two-second ceiling returned normally. `statement_timeout` costs a query nothing unless the query exceeds it.

## Where the timeout is set, and for how long

A timeout is a server setting like any other, so it follows the same scope rules. `SET` changes it for the session. `SET LOCAL` changes it only until the end of the current transaction. Passing it in the connection string's `options` sets it for the whole connection from the moment it opens. The one people get wrong is `SET LOCAL`, which quietly reverts.

```console runnable
$ python3 timeouts.py setscope
session: 3s
in txn:   250ms
after:    3s
options:  500ms
```

The session was set to three seconds; inside a transaction `SET LOCAL` lowered it to two hundred and fifty milliseconds; after the commit it was back to three seconds, because `SET LOCAL` is scoped to the transaction and nothing outside it ever saw the lower value. The last line is a second connection opened with `options=-c statement_timeout=500ms`, which carries the setting in the startup packet so the connection has it before the first query. That is the right place for an application to set it: once, at connect time, not per statement. The durable place, not shown here because it outlives the session, is `ALTER ROLE ... SET statement_timeout` or `ALTER DATABASE ... SET statement_timeout`, which makes every future connection start with the value already in place.

## lock_timeout: a ceiling on waiting, not running

`statement_timeout` counts every kind of time a statement spends, including time spent waiting for a lock. `lock_timeout` counts only the waiting. It bounds how long a statement will block trying to acquire a lock before giving up, and it exists because a query that is instant to run can still sit for minutes behind a lock somebody else is holding. Here one session takes an exclusive lock on the table and holds it; a second session, with a short `lock_timeout`, tries to lock the same table.

```console runnable
$ python3 timeouts.py lock
sqlstate: 55P03
message:  canceling statement due to lock timeout
```

The waiting session gave up with `55P03`, which psycopg calls `LockNotAvailable`, and the message is `canceling statement due to lock timeout`. This is a different SQLSTATE from `statement_timeout` because it is a different event: the statement never ran, it only waited, and `lock_timeout` is the dial that bounds the waiting. An application that sets `lock_timeout` is saying it would rather fail fast than queue behind a lock it cannot see.

## The three timeouts that close the connection

The two timeouts so far cancel a statement and leave the connection open to try again. The next three do something harsher: they terminate the connection. They exist for a problem the statement timeouts cannot touch, which is a session that is not running a statement at all but is still holding resources. The first is a transaction left open and idle. A session that runs `BEGIN`, does some work, and then sits there holding a snapshot and whatever locks it took is the single worst thing for a busy database, because its old snapshot stops `VACUUM` from cleaning up anywhere in the cluster. `idle_in_transaction_session_timeout` bounds exactly that.

```console runnable
$ python3 timeouts.py idletx
sqlstate: 25P03
message:  terminating connection due to idle-in-transaction timeout
closed:   True
```

The SQLSTATE is `25P03`, the message is `terminating connection due to idle-in-transaction timeout`, and the line below it, `closed: True`, is the thing to notice: the connection is gone. This is not a cancelled statement you can retry on the same connection; the server hung up. The second of the three is newer, PostgreSQL 17 and up, and bounds the whole transaction rather than one statement in it or the idle time between statements.

```console runnable
$ python3 timeouts.py txtimeout
sqlstate: 25P04
message:  terminating connection due to transaction timeout
closed:   True
```

`transaction_timeout` fired at `25P04` with `terminating connection due to transaction timeout`, and again the connection closed. The difference from `statement_timeout` is that a transaction made of ten fast statements never trips `statement_timeout` but will trip `transaction_timeout` if the ten together, plus the gaps between them, run past the limit. The third bounds a connection that is idle and not even in a transaction, the pooled connection nobody is using.

```console runnable
$ python3 timeouts.py idlesess
sqlstate: 57P05
message:  terminating connection due to idle-session timeout
closed:   True
```

`idle_session_timeout` closed the connection at `57P05` with `terminating connection due to idle-session timeout`. Three different problems, three different SQLSTATEs, one shared consequence: the connection is terminated, so there is nothing to roll back and nothing to retry on, only a connection to reopen. The one caution with `idle_session_timeout` is that it is usually the wrong thing to set on a connection that lives in a pool, because an idle pooled connection is doing its job; it belongs on interactive sessions, not on the pool.

## Cancelling from the client

That is the server bounding things on its own. The other half of the title is the client reaching out and stopping a query it started. A driver does this by opening a second connection to the server and sending a cancel request for the first connection's backend. In psycopg the call is `cancel()`, run from another thread while the first thread is blocked in the query.

```console runnable
$ python3 timeouts.py cancel
sqlstate: 57014
message:  canceling statement due to user request
```

The SQLSTATE is `57014` and the exception is `QueryCanceled`, the very same pair that `statement_timeout` produced. The message is the only difference: `canceling statement due to user request` rather than `due to statement timeout`. That is the heart of the lesson. A timeout and a client cancel are the same event to the server, an interrupt delivered to a running backend, and the server distinguishes them in the message, not the code. An application that branches on the SQLSTATE alone cannot tell a query it cancelled on purpose from one the server killed for running too long.

psycopg has two spellings of the call. The older `cancel()` uses a libpq function that has since been deprecated; the newer `cancel_safe()` uses the current one and is what new code should call. They produce the same result here.

```console runnable
$ python3 timeouts.py cancelsafe
sqlstate: 57014
message:  canceling statement due to user request
```

Same `57014`, same user-request message. The difference is in the C library underneath, not in what the server does; the point of `cancel_safe()` is that it handles the cancel connection's own timeout and encryption properly, which the old call did not.

## Cancelling from SQL

A cancel does not have to come from the connection that is running the query. Any session can ask the server to cancel or kill another backend by its process id, through two functions. `pg_cancel_backend(pid)` sends the same cancel a client would; `pg_terminate_backend(pid)` closes the whole connection. Here a third session cancels a sleeping backend by its pid.

```console runnable
$ python3 timeouts.py pgcancel
sqlstate: 57014
message:  canceling statement due to user request
```

The sleeping query raised `57014` with `canceling statement due to user request`, identical to the client cancel, because it is a client cancel; `pg_cancel_backend` is the server-side door to the same mechanism. This is the function an operator reaches for to stop one runaway query without disturbing the session that is running it. Its louder sibling does not stop the statement, it ends the session.

```console runnable
$ python3 timeouts.py pgterm
sqlstate: 57P01
message:  terminating connection due to administrator command
closed:   True
```

`pg_terminate_backend` produced `57P01`, `terminating connection due to administrator command`, and `closed: True`. Cancel stops the statement and leaves the connection; terminate takes the connection with it. The SQLSTATE is how an application tells the difference after the fact: `57014` means the statement was cancelled and the session survives, `57P01` means an administrator ended the session.

## What a timeout leaves behind

A cancelled statement does not land in a vacuum. If it was inside a transaction, the whole transaction is now in the aborted state, and every statement after it fails until the transaction is ended. This is the same rule from the transactions lessons, seen from the timeout side.

```console runnable
$ python3 timeouts.py aborted
first:    57014 canceling statement due to statement timeout
next:     25P02 current transaction is aborted, commands ignored until end of transaction block
recover:  1
```

The first line is the `57014` from the statement timeout. The second is what the next statement got: `25P02`, `current transaction is aborted, commands ignored until end of transaction block`. The transaction did not quietly continue; it latched into a state where it will accept nothing but a rollback. The third line is the recovery: after `ROLLBACK`, the connection works again and `select 1` returns. This is why the thing an application does after catching `57014` is roll back, not retry the statement in place. The connection is fine; the transaction is not.

The connection-terminating timeouts need no rollback, because there is no transaction and no connection left: the right response to `25P03`, `25P04`, `57P05` and `57P01` is to reconnect, and the right response to `57014` and `55P03` is to roll back and decide whether to retry.

## Which one the database obeys when two race

Set a `statement_timeout` and also fire a client cancel, and both are trying to stop the same query. The server does not merge them; the first interrupt to arrive stops the statement, and the second finds nothing to stop. Here the timeout is a tenth of a second and the cancel is scheduled two seconds out, so the timeout always wins, and the message proves which one did.

```console runnable
$ python3 timeouts.py race
sqlstate: 57014
message:  canceling statement due to statement timeout
```

`57014`, and the message is `canceling statement due to statement timeout`. The timeout got there first. Had the cancel been scheduled first, the same `57014` would have carried the user-request message instead. This is the concrete answer to the title's question: the database obeys whichever interrupt reaches the running backend first, and because both share the code, the message is the only record of which one it was.

## The log tells you ERROR from FATAL

Everything above was read from the client's exception. The server writes its own record, and the one distinction it draws there is the one that matters most operationally: whether the connection survived. A cancelled statement is logged at `ERROR`; a terminated connection is logged at `FATAL`.

```console runnable
$ : > a/server.log; python3 timeouts.py stmt >/dev/null 2>&1; python3 timeouts.py idletx >/dev/null 2>&1; grep -E "ERROR|FATAL" a/server.log | sed -E "s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /"
TIME [PID] learner@postgres ERROR:  canceling statement due to statement timeout
TIME [PID] learner@postgres FATAL:  terminating connection due to idle-in-transaction timeout
```

The statement timeout is an `ERROR`, because the session lived; the idle-in-transaction timeout is a `FATAL`, because the session died. Reading a log, that single word sorts every timeout into the two groups this lesson has been drawing: `ERROR` for the ones you roll back and carry on from, `FATAL` for the ones that cost you the connection. With the lab understood, the cluster is stopped and its folder removed, and the course server is never touched.

```quiz
id: q-tc-shared-sqlstate
question: "A `statement_timeout`, a client `cancel()`, and `pg_cancel_backend()` all stop a running query. What SQLSTATE does the application see, and how does it tell them apart?"
options:
  - text: "All three raise `57014`; only the message differs, saying `statement timeout` or `user request`."
    correct: true
    explain: "To the server all three are one event, an interrupt delivered to a running backend, so the code is shared and the cause is written only in the message."
  - text: "Each raises a distinct SQLSTATE, so branching on the code alone is enough to tell them apart."
    why: "They share `57014`. Branching on the code cannot distinguish a deliberate cancel from a server-imposed timeout; only the message can."
  - text: "`statement_timeout` raises `57014` but the two cancels raise `55P03`."
    why: "`55P03` is `lock_timeout`. Both cancels and `statement_timeout` raise `57014`; `55P03` is a different event, giving up while waiting for a lock."
  - text: "All three raise `57P01`, the administrator-command code."
    why: "`57P01` is what `pg_terminate_backend` raises, and it closes the connection. A cancel stops the statement and raises `57014`, leaving the connection open."
```

```quiz
id: q-tc-set-local
question: "Inside a transaction you run `SET LOCAL statement_timeout = '250ms'`. After the transaction commits, what is the session's `statement_timeout`?"
options:
  - text: "Back to whatever it was before the transaction; `SET LOCAL` only lasts until the transaction ends."
    correct: true
    explain: "`SET LOCAL` is scoped to the current transaction, so the lower value disappears at commit or rollback and the session value returns."
  - text: "Still `250ms`, because `SET` of any kind changes the session until you change it back."
    why: "That describes plain `SET`. The `LOCAL` keyword restricts the change to the transaction, which is exactly why people are surprised when it reverts."
  - text: "`0`, because ending a transaction resets all timeouts to their defaults."
    why: "Ending a transaction resets only what `SET LOCAL` changed, back to the session value, not to the default. The session value is untouched."
  - text: "Undefined; mixing `SET LOCAL` with a commit leaves the value in an inconsistent state."
    why: "There is nothing undefined about it. The value deterministically returns to the session setting the moment the transaction ends."
```

```quiz
id: q-tc-idle-in-txn
question: "Why is `idle_in_transaction_session_timeout` worth setting even though the idle session is running no query at all?"
options:
  - text: "An open idle transaction holds its snapshot, which stops `VACUUM` from cleaning up dead rows anywhere in the cluster."
    correct: true
    explain: "The snapshot defines what the session may still see, so no row version it might need can be removed; one forgotten `BEGIN` can bloat the whole database."
  - text: "An idle transaction consumes CPU in a busy loop until it is closed."
    why: "An idle session uses no CPU; it is asleep waiting for the next command. The cost is the held snapshot and locks, not CPU."
  - text: "It is the only way to enforce `statement_timeout` on short queries."
    why: "`statement_timeout` enforces itself per statement. This timeout targets the gap between statements in an open transaction, a different problem."
  - text: "It prevents SQL injection by limiting how long an attacker's session can stay open."
    why: "It has nothing to do with injection. It bounds a resource-holding idle transaction, whoever opened it and for whatever reason."
```

```quiz
id: q-tc-error-vs-fatal
question: "In the server log, one timeout is written at `ERROR` and another at `FATAL`. What does that single word tell you?"
options:
  - text: "`ERROR` means the statement was cancelled but the connection lived; `FATAL` means the connection was terminated."
    correct: true
    explain: "`statement_timeout` and `lock_timeout` cancel a statement and log `ERROR`; the idle and transaction timeouts close the session and log `FATAL`."
  - text: "`FATAL` means the server itself crashed, while `ERROR` is a normal query failure."
    why: "A `FATAL` ends one session, not the server. The server keeps running and serving every other connection."
  - text: "`ERROR` and `FATAL` are the same severity with different spellings in different PostgreSQL versions."
    why: "They are distinct severities. The difference is precisely whether the connection survived, which is the operational fact you need."
  - text: "`ERROR` means the client must reconnect; `FATAL` means it may retry in place."
    why: "It is the other way round. After a `FATAL` the connection is gone and you reconnect; after an `ERROR` you roll back and carry on."
```

```quiz
id: q-tc-lock-vs-stmt
question: "A query takes a tenth of a second to run but sits for two minutes behind another session's lock. Which timeout bounds the two-minute wait?"
options:
  - text: "`lock_timeout`, which bounds only the time spent waiting to acquire a lock."
    correct: true
    explain: "`lock_timeout` counts waiting, not running, so it is the dial for a statement that is instant once it starts but blocks on a lock first."
  - text: "`statement_timeout`, because the wait is part of the statement's total time."
    why: "`statement_timeout` would also fire, but it counts all time including the run; `lock_timeout` is the one that bounds the waiting specifically and can fail faster."
  - text: "`idle_in_transaction_session_timeout`, because the waiting session is idle."
    why: "A session blocked on a lock is not idle; it is actively waiting inside a statement. The idle timeout targets a session doing nothing between statements."
  - text: "Neither; waiting for a lock cannot be bounded and must be waited out."
    why: "`lock_timeout` exists exactly to bound it, and a statement that gives up raises `55P03`, `LockNotAvailable`."
```

```quiz
id: q-tc-aborted
question: "Your code catches a `57014` from a `statement_timeout` inside a transaction and immediately runs the next query on the same connection. What happens?"
options:
  - text: "It fails with `25P02`, `current transaction is aborted`, until you roll back."
    correct: true
    explain: "A cancelled statement aborts its transaction; every later statement is refused with `25P02` until a `ROLLBACK` ends the block."
  - text: "It runs normally, because the connection is still open after a cancel."
    why: "The connection is open, but the transaction is aborted. An open connection is not the same as a usable transaction; the next query is refused."
  - text: "The connection is closed, so it raises a connection error."
    why: "`57014` does not close the connection, unlike the `FATAL` timeouts. The connection lives; it is the transaction that is unusable until rollback."
  - text: "It silently re-runs the cancelled statement from the start."
    why: "Nothing re-runs anything. The server refuses all commands in an aborted block, so there is no silent retry."
```

```quiz
id: q-tc-cancel-mechanism
question: "What is a client cancel, physically, when psycopg's `cancel()` stops a query running on its connection?"
options:
  - text: "A second connection to the server carrying the query's backend pid and a secret cancel key, handled as a best-effort request."
    correct: true
    explain: "The running connection is busy, so the cancel goes on a fresh connection keyed to the backend; the server acts on it when it can, and it is not guaranteed."
  - text: "A control message sent down the same connection the query is running on."
    why: "The running connection is blocked waiting for the query's result and cannot carry a second message. The cancel needs its own connection."
  - text: "A SQL statement the driver runs that tells the server to stop the previous one."
    why: "A cancel is not SQL; the connection is mid-query and could not accept a statement. It is a cancel request in the protocol, on a separate connection."
  - text: "A signal the client sends to the server's operating-system process directly."
    why: "The client has no access to the server's processes, which may be on another machine. It sends a cancel request to the server, which signals the backend itself."
```

```quiz
id: q-tc-terminate-vs-cancel
question: "An operator wants to stop one runaway query but keep the session's connection alive. Which function, and what does the other one do?"
options:
  - text: "`pg_cancel_backend`, which raises `57014`; `pg_terminate_backend` would close the connection with `57P01`."
    correct: true
    explain: "Cancel stops the statement and leaves the session; terminate ends the whole session. The SQLSTATE afterwards records which was used."
  - text: "`pg_terminate_backend`, because it is the gentler of the two."
    why: "Terminate is the harsher one: it drops the connection. Cancel is the one that stops only the statement."
  - text: "Either one; both stop the statement and keep the connection."
    why: "Only cancel keeps the connection. Terminate closes it, which is why the two exist as separate functions."
  - text: "`pg_cancel_backend`, but it also closes the connection as a side effect."
    why: "Cancel does not close the connection; that is the whole point of choosing it. The session survives and can run the next statement."
```

```quiz
id: q-tc-race
question: "A query has a `statement_timeout` of 100ms and a client schedules a `cancel()` at 2s. Both aim to stop it. Which wins, and how do you know?"
options:
  - text: "The timeout, because it reaches the backend first; the message `canceling statement due to statement timeout` records it."
    correct: true
    explain: "The server obeys whichever interrupt arrives first; the later one finds nothing to stop. Since both raise `57014`, the message is the only record of which fired."
  - text: "The cancel, because an explicit client request always overrides a server timeout."
    why: "There is no override; it is a race. The 100ms timeout arrives long before the 2s cancel, so the timeout stops the query."
  - text: "Both, and the query is cancelled twice with two errors."
    why: "A statement is stopped once. The first interrupt ends it; the second has nothing to act on and produces no second error."
  - text: "Neither reliably; the outcome is undefined when two interrupts target one query."
    why: "The outcome is well defined: the first to arrive wins. Here that is deterministically the 100ms timeout, and the message says so."
```

All five server-side timeouts are off by default, so a fresh server waits forever for anything. `statement_timeout` bounds one statement's total time, `lock_timeout` bounds only the time it spends waiting for a lock, and the two are different events with different SQLSTATEs: `57014` for the statement timeout, `55P03` for the lock timeout.

Set a timeout with `SET` for the session, `SET LOCAL` for one transaction only, or `options=-c name=value` in the connection string for the whole connection from the moment it opens. For an application the connection-string form or `ALTER ROLE ... SET` is the right place; setting it per statement is the wrong one. `SET LOCAL` reverts at the end of the transaction, which is the behaviour people forget.

Three timeouts close the connection instead of cancelling a statement: `idle_in_transaction_session_timeout` (`25P03`) for a transaction left open and idle, `transaction_timeout` (`25P04`, PostgreSQL 17 and up) for a whole transaction that runs too long, and `idle_session_timeout` (`57P05`) for a connection that is idle outside any transaction. The idle-in-transaction one matters most because the open transaction's snapshot holds back `VACUUM` across the cluster. Do not put `idle_session_timeout` on pooled connections; an idle pooled connection is doing its job.

A client cancels a running query by opening a second connection that carries the query's backend pid and a secret cancel key, and sending a cancel request on it; it is best-effort. In psycopg the call is `cancel()`, or the newer `cancel_safe()` that uses the current libpq function. A cancel raises `57014` with the message `canceling statement due to user request`, the same code `statement_timeout` raises with a different message.

That shared code is the lesson's core: a timeout and a cancel are one event to the server, so branching on the SQLSTATE cannot tell them apart. The message can. Code that needs to know whether it cancelled a query on purpose or the server killed it must read the message, not just the class.

From SQL, any session can stop another by pid: `pg_cancel_backend(pid)` sends the same cancel a client would and raises `57014`; `pg_terminate_backend(pid)` closes the whole connection and raises `57P01`, `terminating connection due to administrator command`. Cancel keeps the session, terminate takes it.

A cancelled statement inside a transaction aborts the transaction: the next statement fails with `25P02` until you `ROLLBACK`. So after catching `57014` or `55P03`, roll back and then decide whether to retry; the connection is fine. After a connection-terminating timeout there is nothing to roll back, only a connection to reopen.

When two interrupts race, the server obeys whichever reaches the backend first and the later one finds nothing to stop. Because both raise `57014`, the message is the only record of which one fired.

In the server log the distinction that matters is `ERROR` versus `FATAL`: `ERROR` is a cancelled statement on a surviving connection, `FATAL` is a terminated connection. That one word sorts every timeout into the two groups: the ones you roll back from and the ones that cost you the connection.

## Practical tasks

```task
id: tc-t1
title: "Bounding a statement on the server"
folder: /home/learner/lab/tc-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/tc-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6341
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/tc-t1'
  fsync = off
  cluster_name = 'tc-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  log_lock_waits = on
  deadlock_timeout = '100ms'
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  S="host=127.0.0.1 port=6341 dbname=postgres user=learner"
  psql -w -X -q -d "$S" <<'SQL'
  create table items (id serial primary key, label text not null);
  insert into items (label) values ('one'), ('two'), ('three');
  create role app login password 'labpass';
  grant select on items to app;
  grant usage on schema public to app;
  SQL
  cp /var/tmp/timeouts.py $W/timeouts.py
  echo "setup done"
goal: |
  A cluster is running on port 6341 logging every statement, with an items table and a role called app. timeouts.py is already written and reads the port from TPORT. Show that every server-side timeout is off by default, that a statement timeout cancels one statement while a shorter query is untouched, where the timeout is set and for how long, and that lock_timeout bounds waiting rather than running.
  defaults.txt: the five timeouts and the value each one has on a fresh server.
  statement.txt: a statement cancelled by statement_timeout with its SQLSTATE and message, then a query that finishes under the timeout.
  scope.txt: the timeout set through SET, through SET LOCAL inside a transaction, and through the connection options, with the value each one leaves behind.
  lock.txt: a statement that gives up waiting for a lock, with its SQLSTATE and message.
hints:
  - 'Set TPORT to 6341 so timeouts.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are stmt and stmtok for statement.txt, setscope for scope.txt, lock for lock.txt.'
  - 'The defaults come from pg_settings; select name, setting and unit for the five timeout names.'
  - 'A statement timeout raises 57014; a lock timeout raises 55P03; they are different events.'
  - 'SET LOCAL reverts at the end of its transaction, so scope.txt shows the session value return after the commit.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/tc-t1
  W=/home/learner/lab/tc-t1
  export TPORT=6341
  A="host=127.0.0.1 port=6341 dbname=postgres user=learner"
  echo "=== every server-side timeout is off by default" > $W/defaults.txt
  psql -w -X -d "$A" -c "select name, setting, unit from pg_settings where name in ('statement_timeout', 'lock_timeout', 'idle_in_transaction_session_timeout', 'transaction_timeout', 'idle_session_timeout') order by name" >> $W/defaults.txt
  echo "=== a statement timeout cancels one statement, a query under it is untouched" > $W/statement.txt
  python3 timeouts.py stmt >> $W/statement.txt
  python3 timeouts.py stmtok >> $W/statement.txt
  echo "=== where the timeout is set, and for how long" > $W/scope.txt
  python3 timeouts.py setscope >> $W/scope.txt
  echo "=== lock_timeout bounds waiting for a lock, not running" > $W/lock.txt
  python3 timeouts.py lock >> $W/lock.txt
  cd $W
  for F in defaults.txt statement.txt scope.txt lock.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' defaults.txt statement.txt scope.txt lock.txt
  ls -1 defaults.txt statement.txt scope.txt lock.txt
checks:
  - name: "every timeout is off by default"
    run: cd /home/learner/lab/tc-t1 && test -s defaults.txt && cat defaults.txt
    expect: |
      === every server-side timeout is off by default
                      name                 | setting | unit
      -------------------------------------+---------+------
       idle_in_transaction_session_timeout | 0       | ms
       idle_session_timeout                | 0       | ms
       lock_timeout                        | 0       | ms
       statement_timeout                   | 0       | ms
       transaction_timeout                 | 0       | ms
      (5 rows)
  - name: "a statement timeout cancels one statement"
    run: cd /home/learner/lab/tc-t1 && test -s statement.txt && cat statement.txt
    expect: |
      === a statement timeout cancels one statement, a query under it is untouched
      sqlstate: 57014
      message:  canceling statement due to statement timeout
      finished under the timeout
  - name: "where the timeout is set and for how long"
    run: cd /home/learner/lab/tc-t1 && test -s scope.txt && cat scope.txt
    expect: |
      === where the timeout is set, and for how long
      session: 3s
      in txn:   250ms
      after:    3s
      options:  500ms
  - name: "lock_timeout bounds waiting, not running"
    run: cd /home/learner/lab/tc-t1 && test -s lock.txt && cat lock.txt
    expect: |
      === lock_timeout bounds waiting for a lock, not running
      sqlstate: 55P03
      message:  canceling statement due to lock timeout
```

```task
id: tc-t2
title: "The timeouts that close the connection"
folder: /home/learner/lab/tc-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/tc-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6342
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/tc-t2'
  fsync = off
  cluster_name = 'tc-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  log_lock_waits = on
  deadlock_timeout = '100ms'
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  S="host=127.0.0.1 port=6342 dbname=postgres user=learner"
  psql -w -X -q -d "$S" <<'SQL'
  create table items (id serial primary key, label text not null);
  insert into items (label) values ('one'), ('two'), ('three');
  create role app login password 'labpass';
  grant select on items to app;
  grant usage on schema public to app;
  SQL
  cp /var/tmp/timeouts.py $W/timeouts.py
  echo "setup done"
goal: |
  A cluster is running on port 6342 with the same setup. timeouts.py is already written. Three timeouts do not cancel a statement, they terminate the connection; show each one and then show the single distinction the server log draws between a cancelled statement and a terminated connection.
  idletx.txt: a transaction left open and idle, with its SQLSTATE, message, and whether the connection is closed.
  txtimeout.txt: a whole transaction that runs past its limit, the same way.
  idlesess.txt: a connection idle outside any transaction, the same way.
  log.txt: one cancelled statement and one terminated connection as the server logged them, severity included, with the timestamp and PID masked.
hints:
  - 'Set TPORT to 6342 so timeouts.py reaches this task cluster.'
  - 'The subcommands are idletx, txtimeout and idlesess; each prints sqlstate, message and closed.'
  - 'For log.txt, truncate a/server.log, run stmt and then idletx, and grep for ERROR and FATAL.'
  - 'The three codes are 25P03 for idle-in-transaction, 25P04 for the transaction timeout, and 57P05 for the idle session.'
  - 'A cancelled statement is logged at ERROR and a terminated connection at FATAL, which is the point of log.txt.'
  - 'Mask the timestamp and the bracketed PID in the log line, or the file will not reproduce.'
solution: |
  cd /home/learner/lab/tc-t2
  W=/home/learner/lab/tc-t2
  export TPORT=6342
  M='s/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\] /TIME [PID] /'
  echo "=== a transaction left open and idle closes the connection" > $W/idletx.txt
  python3 timeouts.py idletx >> $W/idletx.txt
  echo "=== a whole transaction that runs too long closes the connection" > $W/txtimeout.txt
  python3 timeouts.py txtimeout >> $W/txtimeout.txt
  echo "=== a connection idle outside any transaction closes too" > $W/idlesess.txt
  python3 timeouts.py idlesess >> $W/idlesess.txt
  echo "=== the log sorts them by severity, ERROR survives and FATAL does not" > $W/log.txt
  : > a/server.log
  python3 timeouts.py stmt > /dev/null 2>&1
  python3 timeouts.py idletx > /dev/null 2>&1
  grep -E "ERROR|FATAL" a/server.log | sed -E "$M" >> $W/log.txt
  cd $W
  for F in idletx.txt txtimeout.txt idlesess.txt log.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' idletx.txt txtimeout.txt idlesess.txt log.txt
  ls -1 idletx.txt txtimeout.txt idlesess.txt log.txt
checks:
  - name: "a transaction left open and idle"
    run: cd /home/learner/lab/tc-t2 && test -s idletx.txt && cat idletx.txt
    expect: |
      === a transaction left open and idle closes the connection
      sqlstate: 25P03
      message:  terminating connection due to idle-in-transaction timeout
      closed:   True
  - name: "a whole transaction that runs too long"
    run: cd /home/learner/lab/tc-t2 && test -s txtimeout.txt && cat txtimeout.txt
    expect: |
      === a whole transaction that runs too long closes the connection
      sqlstate: 25P04
      message:  terminating connection due to transaction timeout
      closed:   True
  - name: "a connection idle outside any transaction"
    run: cd /home/learner/lab/tc-t2 && test -s idlesess.txt && cat idlesess.txt
    expect: |
      === a connection idle outside any transaction closes too
      sqlstate: 57P05
      message:  terminating connection due to idle-session timeout
      closed:   True
  - name: "ERROR for a cancel, FATAL for a termination"
    run: cd /home/learner/lab/tc-t2 && test -s log.txt && cat log.txt
    expect: |
      === the log sorts them by severity, ERROR survives and FATAL does not
      TIME [PID] learner@postgres ERROR:  canceling statement due to statement timeout
      TIME [PID] learner@postgres FATAL:  terminating connection due to idle-in-transaction timeout
```

```task
id: tc-t3
title: "Cancelling, racing, and recovering"
folder: /home/learner/lab/tc-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/tc-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6343
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/tc-t3'
  fsync = off
  cluster_name = 'tc-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  log_lock_waits = on
  deadlock_timeout = '100ms'
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  S="host=127.0.0.1 port=6343 dbname=postgres user=learner"
  psql -w -X -q -d "$S" <<'SQL'
  create table items (id serial primary key, label text not null);
  insert into items (label) values ('one'), ('two'), ('three');
  create role app login password 'labpass';
  grant select on items to app;
  grant usage on schema public to app;
  SQL
  cp /var/tmp/timeouts.py $W/timeouts.py
  echo "setup done"
goal: |
  A cluster is running on port 6343 with the same setup. timeouts.py is already written. Cancel a running query from the client and from a third session, race a timeout against a cancel, and show what a cancelled statement leaves behind inside a transaction.
  cancel.txt: a client cancel in its two spellings, cancel and cancel_safe, each with its SQLSTATE and message.
  fromsql.txt: pg_cancel_backend and pg_terminate_backend against a sleeping backend, with the SQLSTATE each one produces and whether the connection survives.
  race.txt: a statement with a short statement_timeout and a later client cancel, showing which interrupt the server obeyed.
  aborted.txt: a cancelled statement inside a transaction, the error the next statement gets, and the rollback that recovers.
hints:
  - 'Set TPORT to 6343 so timeouts.py reaches this task cluster.'
  - 'The subcommands are cancel and cancelsafe for cancel.txt, pgcancel and pgterm for fromsql.txt, race and aborted for the last two.'
  - 'A client cancel and pg_cancel_backend both raise 57014 with the user-request message; the message is how you tell them from a timeout.'
  - 'pg_terminate_backend raises 57P01 and closes the connection, which is why fromsql.txt reports closed.'
  - 'In race.txt the 100ms timeout beats the 2s cancel, so the message names the statement timeout.'
  - 'In aborted.txt the next statement gets 25P02 until the rollback, after which the connection works again.'
solution: |
  cd /home/learner/lab/tc-t3
  W=/home/learner/lab/tc-t3
  export TPORT=6343
  echo "=== cancelling from the client, two spellings of the same call" > $W/cancel.txt
  python3 timeouts.py cancel >> $W/cancel.txt
  python3 timeouts.py cancelsafe >> $W/cancel.txt
  echo "=== cancelling and terminating another backend from SQL" > $W/fromsql.txt
  python3 timeouts.py pgcancel >> $W/fromsql.txt
  python3 timeouts.py pgterm >> $W/fromsql.txt
  echo "=== two interrupts race and the first one wins" > $W/race.txt
  python3 timeouts.py race >> $W/race.txt
  echo "=== a cancelled statement aborts its transaction until rollback" > $W/aborted.txt
  python3 timeouts.py aborted >> $W/aborted.txt
  cd $W
  for F in cancel.txt fromsql.txt race.txt aborted.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' cancel.txt fromsql.txt race.txt aborted.txt
  ls -1 cancel.txt fromsql.txt race.txt aborted.txt
checks:
  - name: "cancelling from the client"
    run: cd /home/learner/lab/tc-t3 && test -s cancel.txt && cat cancel.txt
    expect: |
      === cancelling from the client, two spellings of the same call
      sqlstate: 57014
      message:  canceling statement due to user request
      sqlstate: 57014
      message:  canceling statement due to user request
  - name: "cancelling and terminating from SQL"
    run: cd /home/learner/lab/tc-t3 && test -s fromsql.txt && cat fromsql.txt
    expect: |
      === cancelling and terminating another backend from SQL
      sqlstate: 57014
      message:  canceling statement due to user request
      sqlstate: 57P01
      message:  terminating connection due to administrator command
      closed:   True
  - name: "the first interrupt wins the race"
    run: cd /home/learner/lab/tc-t3 && test -s race.txt && cat race.txt
    expect: |
      === two interrupts race and the first one wins
      sqlstate: 57014
      message:  canceling statement due to statement timeout
  - name: "a cancel aborts its transaction until rollback"
    run: cd /home/learner/lab/tc-t3 && test -s aborted.txt && cat aborted.txt
    expect: |
      === a cancelled statement aborts its transaction until rollback
      first:    57014 canceling statement due to statement timeout
      next:     25P02 current transaction is aborted, commands ignored until end of transaction block
      recover:  1
```
