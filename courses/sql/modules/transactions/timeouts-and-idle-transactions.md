---
id: timeouts-and-idle-transactions
title: "Timeouts and idle transactions"
summary: "PostgreSQL ships with every timeout turned off, so by default one statement can run for a day and one transaction can sit open for a week. statement_timeout bounds a statement and leaves the session alive, while idle_in_transaction_session_timeout, idle_session_timeout and transaction_timeout close the connection outright. The damage an idle transaction does is measurable: under repeatable read, or after any write, it pins the oldest version vacuum is allowed to remove, so a table that is updated and vacuumed five times grows from 18 pages to 104 instead of staying flat."
minutes: 50
objectives:
  - Bound a single statement with statement_timeout and read the error it raises
  - Show that the limit is per statement and that a cancelled statement leaves the transaction aborted
  - Set the limit per session, per transaction, per role, per database and per connection
  - Close a session sitting in an open transaction with idle_in_transaction_session_timeout
  - Measure what an idle transaction costs vacuum under each isolation level
  - Find an idle transaction in pg_stat_activity and end it
  - Contrast max_execution_time in MySQL and busy_timeout in SQLite with statement_timeout
sources:
  - title: "PostgreSQL client connection defaults, statement behavior"
    url: https://www.postgresql.org/docs/18/runtime-config-client.html
  - title: "MySQL optimizer hints, MAX_EXECUTION_TIME"
    url: https://dev.mysql.com/doc/refman/8.4/en/optimizer-hints.html
resources:
  - kind: reference
    title: "PostgreSQL server signaling functions"
    url: https://www.postgresql.org/docs/18/functions-admin.html
  - kind: reference
    title: "PostgreSQL the statistics collector views"
    url: https://www.postgresql.org/docs/18/monitoring-stats.html
  - kind: reference
    title: "SQLite PRAGMA busy_timeout"
    url: https://www.sqlite.org/pragma.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A transaction has no natural end. It ends when the client says so, and if the client never says so it
stays open until the connection goes away. PostgreSQL ships with every bound on that turned off, which
means a fresh server will happily let one statement run for a day and one transaction sit open for a
week. Neither of those is an error, and nothing in the server will complain. This lesson turns the
bounds on, one at a time, reads exactly what each one does when it fires, and then measures the damage
an unbounded transaction does to the rest of the database, because the second half is the reason the
first half matters.

```console runnable
$ mkdir -p /home/learner/lab/to-lab && cd /home/learner/lab/to-lab && psql -q -c "drop table if exists to_t" -c "drop table if exists to_b" -c "drop table if exists to_l" 2>/dev/null; mysql learner -N -B -e "drop table if exists to_m; drop table if exists to_big" 2>/dev/null; rm -f to.db to.db-journal a.log; echo ready
ready
```

## The five settings

Five settings bound how long something is allowed to take. Read them out of the server with their
units and the context that says who may change them.

```console runnable
$ psql -tA -F '|' -c "select name, setting, unit, context from pg_settings where name in ('statement_timeout', 'lock_timeout', 'idle_in_transaction_session_timeout', 'idle_session_timeout', 'transaction_timeout') order by name"
idle_in_transaction_session_timeout|0|ms|user
idle_session_timeout|0|ms|user
lock_timeout|0|ms|user
statement_timeout|0|ms|user
transaction_timeout|0|ms|user
```

Every one of them is `0`, which means off. Every one of them is measured in milliseconds, so a bare
number is a number of milliseconds and a string like `'2s'` is also accepted. Every one of them has
context `user`, which means any client can set it for its own session without being a superuser. That
last column is the important one for this lesson: these are not knobs an administrator turns on your
behalf and you then live with. They are settings your own connection can and should set for itself.

What each one bounds, in one line apiece:

- `statement_timeout` bounds one statement. The statement is cancelled, the session survives.
- `lock_timeout` bounds how long one statement waits for a lock, and nothing else.
- `transaction_timeout` bounds one transaction from beginning to end, idle time included.
- `idle_in_transaction_session_timeout` bounds how long a session may sit idle with a transaction open.
- `idle_session_timeout` bounds how long a session may sit idle with no transaction open.

The first two cancel a statement. The last three close the connection. That difference is not a detail
of wording, and the rest of the lesson keeps coming back to it.

## statement_timeout

Set it, then run something slower than the limit.

```console runnable
$ psql -tA -c "set statement_timeout = '200ms'" -c "select pg_sleep(1)" 2>&1
SET
ERROR:  canceling statement due to statement timeout
```

That is the whole mechanism. A background process in the server notices the statement has been running
longer than the limit and sends the backend the same cancel signal a user pressing control C would
send, and the statement stops where it was. The error has its own SQLSTATE, which is what application
code should be matching on rather than the English text.

```console runnable
$ psql -v VERBOSITY=verbose -tA -c "set statement_timeout = '200ms'" -c "select pg_sleep(1)" 2>&1 | grep "^ERROR"
ERROR:  57014: canceling statement due to statement timeout
```

`57014` is `query_canceled`, and it is deliberately the same code a cancel from the client produces. From
the application's side a statement that was cancelled by a timeout and a statement that was cancelled by
a user are the same event, which is correct: in both cases the statement did not finish and the right
response is to decide whether to retry.

## Per statement, not per transaction

The name says statement and it means statement. Here is a transaction with a 300 millisecond limit
that runs for over six hundred milliseconds without anything being cancelled, because no single
statement in it ever came close to the limit.

```console runnable
$ printf "BEGIN;\nset statement_timeout = '300ms';\nselect 'tick' from pg_sleep(0.2);\nselect 'tick' from pg_sleep(0.2);\nselect 'tick' from pg_sleep(0.2);\nselect 'the transaction ran for 600ms and nothing was cancelled';\nCOMMIT;\n" | psql -tA
BEGIN
SET
tick
tick
tick
the transaction ran for 600ms and nothing was cancelled
COMMIT
```

This is the single most common misunderstanding about the setting, and it matters because the thing you
usually want to bound is the transaction, not the statement. A report that runs two hundred quick
queries inside one transaction can hold that transaction open for twenty minutes with `statement_timeout`
set to one second, and the setting will never fire once.

The timer is per statement even when several statements arrive in one message, which is worth checking
separately because so much else about the protocol is per message rather than per statement.

```console runnable
$ psql -tA -c "set statement_timeout = '300ms'; select 'tick' from pg_sleep(0.2); select 'tick' from pg_sleep(0.2); select 'the limit is per statement, not per message'"
SET
tick
tick
the limit is per statement, not per message
```

The edge of that rule is anything the server treats as one statement, however much is going on inside
it. A `DO` block is one statement, so the limit applies to the whole block and the cancel lands wherever
the block happened to be.

```console runnable
$ psql -tA -c "set statement_timeout = '300ms'" -c 'do $$ begin perform pg_sleep(0.2); perform pg_sleep(0.2); end $$' 2>&1
SET
ERROR:  canceling statement due to statement timeout
CONTEXT:  SQL statement "SELECT pg_sleep(0.2)"
PL/pgSQL function inline_code_block line 1 at PERFORM
```

Two sleeps of two hundred milliseconds inside one statement is four hundred milliseconds of one
statement, so the limit fired, and the `CONTEXT` lines name the line of PL/pgSQL it was executing at the
time. The same is true of a call to a function you wrote, of a single `INSERT` with a huge `SELECT`
behind it, and of a `CREATE INDEX`.

## The cancel leaves the transaction aborted

A cancelled statement inside a transaction block fails like any other statement, which means the
transaction is now in the aborted state and will refuse everything until it ends.

```console runnable
$ printf "BEGIN;\nset statement_timeout = '200ms';\nselect pg_sleep(1);\nselect 1;\nCOMMIT;\n" | psql -tA 2>&1 | head -5
BEGIN
SET
ERROR:  canceling statement due to statement timeout
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
```

Five lines in order: the transaction opened, the setting took, the slow statement was cancelled, the
next statement was refused because of the state rather than because of anything wrong with it, and the
`COMMIT` reported the tag `ROLLBACK` because there was nothing left to commit. A timeout is not a special
kind of failure that the transaction recovers from on its own. If the work either side of the cancelled
statement mattered, the way to keep it is a savepoint taken before the slow statement, and the way to
lose it silently is to catch the error and carry on.

## Where to set it

A plain `SET` lasts for the session.

```console runnable
$ psql -tA -c "set statement_timeout = '200ms'" -c "show statement_timeout" -c "reset statement_timeout" -c "show statement_timeout"
SET
200ms
RESET
0
```

`SET LOCAL` lasts until the end of the current transaction, whichever way it ends. This is the form to
reach for when one piece of work needs a different limit from the rest of the session, because it
cannot leak.

```console runnable
$ printf "BEGIN;\nset local statement_timeout = '200ms';\nshow statement_timeout;\nCOMMIT;\nshow statement_timeout;\n" | psql -tA
BEGIN
SET
200ms
COMMIT
0
```

A plain `SET` inside a transaction is a different thing, and the difference only shows at the commit.

```console runnable
$ printf "BEGIN;\nset statement_timeout = '200ms';\nshow statement_timeout;\nCOMMIT;\nshow statement_timeout;\n" | psql -tA
BEGIN
SET
200ms
COMMIT
200ms
```

The setting survived the commit, so a helper that opens a transaction and raises the limit inside it
has quietly raised the limit for everything its caller does afterwards. On a pooled connection that
reaches the next borrower. A plain `SET` inside a transaction is rolled back by a rollback, though, which
means the same helper leaves the limit alone when its work fails and changes it when its work succeeds.

```console runnable
$ printf "BEGIN;\nset statement_timeout = '200ms';\nROLLBACK;\nshow statement_timeout;\n" | psql -tA
BEGIN
SET
ROLLBACK
0
```

Above the session there are two stored defaults. One attaches to a database and applies to every
connection to it.

```console runnable
$ psql -q -c "alter database learner set statement_timeout = '400ms'" && psql -tAc "show statement_timeout"
400ms
```

The other attaches to a role and wins over the database one.

```console runnable
$ psql -q -c "alter role learner set statement_timeout = '250ms'" && psql -tAc "show statement_timeout"
250ms
```

Both are rows in one catalog table, and the two columns say which kind each row is.

```console runnable
$ psql -tA -F '|' -c "select setdatabase = 0 as role_wide, setrole = 0 as database_wide, setconfig from pg_db_role_setting order by setrole"
f|t|{statement_timeout=400ms}
t|f|{statement_timeout=250ms}
```

There is a third form of the statement that sets it for one role in one database, which is the one to
use when the same application role connects to a reporting database and a transactional one and wants a
different limit in each. All of them are undone with `RESET` rather than by setting zero, so that the
value falls back to whatever is below it instead of being pinned to off.

```console runnable
$ psql -q -c "alter role learner reset statement_timeout" -c "alter database learner reset statement_timeout" && psql -tAc "show statement_timeout"
0
```

Below the session there is the connection itself. Any setting with context `user` can be sent as a
connection option, which means an application can carry its limit in the connection string rather than
in a statement it has to remember to send.

```console runnable
$ PGOPTIONS="-c statement_timeout=200ms" psql -tA -c "show statement_timeout" -c "select pg_sleep(1)" 2>&1
200ms
ERROR:  canceling statement due to statement timeout
```

That is the form to prefer in application code. It applies from the first statement on the connection,
it cannot be forgotten on a reconnect, and it is visible in the connection configuration rather than
buried in a startup hook. The pattern that follows from the whole section is one limit in the
connection string for ordinary work, raised with `SET LOCAL` inside the few transactions that genuinely
need longer, and a separate role with a much higher limit for migrations and reports.

## A statement waiting for a lock is still a statement

A statement blocked on a lock is not running, but it is not finished either, and `statement_timeout`
counts the whole wall clock. This needs a row to fight over.

```console runnable
$ psql -q -c "create table to_l (id int primary key, v int)" -c "insert into to_l values (1, 0)" && psql -tAc "select v from to_l where id = 1"
0
```

Now another session takes a row lock and holds it for six seconds.

```console runnable
$ (printf "BEGIN;\nupdate to_l set v = 5 where id = 1;\nselect pg_sleep(6);\nROLLBACK;\n" | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'to_l'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done; psql -tA -c "set statement_timeout = '300ms'" -c "update to_l set v = 6 where id = 1" 2>&1
SET
ERROR:  canceling statement due to statement timeout
CONTEXT:  while updating tuple (0,1) in relation "to_l"
```

The poll watches for the other session's row lock rather than betting a fixed sleep against a loaded
machine. The `CONTEXT` line is the useful part of the error, because it says the statement died while
updating a particular tuple rather than while reading anything, which is how a timeout caused by
contention looks different from one caused by a slow query.

The other setting bounds only the waiting, and says so in its message.

```console runnable
$ psql -tA -c "set lock_timeout = '300ms'" -c "update to_l set v = 6 where id = 1" 2>&1 | head -3
SET
ERROR:  canceling statement due to lock timeout
CONTEXT:  while updating tuple (0,1) in relation "to_l"
```

Same statement, same wait, different message, and the difference matters when you are reading logs
after an incident. An error saying lock timeout tells you the statement never got to run. An error
saying statement timeout tells you only that the statement took too long, and you cannot tell from the
message whether it was slow or blocked. Setting both, with `lock_timeout` the smaller of the two, is how
you make the logs answer that question for you. The deeper treatment of what takes which lock is in
[[locking]].

```console runnable
$ wait; psql -tAc "select v from to_l where id = 1"
0
```

The other session rolled back, so the row still holds its original value and neither of the cancelled
updates landed.

## The three that close the connection

The remaining three settings do not cancel a statement. They terminate the backend, and the client
finds out when it next tries to use the connection.

```console runnable
$ (printf "set idle_in_transaction_session_timeout = '1s';\nBEGIN;\nselect 1;\n"; sleep 3; printf "select 2;\nCOMMIT;\n") | psql -tA 2>&1 | head -4
SET
BEGIN
1
FATAL:  terminating connection due to idle-in-transaction timeout
```

The client here is a shell pipeline that deliberately waits three seconds between statements, which is
what a program does while it is waiting for a web request or thinking about what to write next. The
transaction opened, ran one statement, and then sat still for longer than the limit, and the server
closed it. `FATAL` rather than `ERROR` is the server saying it is ending the session, not the statement.
The code is its own.

```console runnable
$ (printf "set idle_in_transaction_session_timeout = '1s';\nBEGIN;\nselect 1;\n"; sleep 3; printf "select 2;\n") | psql -v VERBOSITY=verbose -tA 2>&1 | grep FATAL
FATAL:  25P03: terminating connection due to idle-in-transaction timeout
```

`25P03` is `idle_in_transaction_session_timeout`, and it is in the same class as the aborted state error,
because both are about the state of the transaction rather than about a statement. A driver that sees it
knows the connection is gone and has to be discarded, not rolled back.

The companion setting does the same for a session with no transaction open.

```console runnable
$ (printf "set idle_session_timeout = '1s';\nselect 1;\n"; sleep 3; printf "select 2;\n") | psql -tA 2>&1 | head -3
SET
1
FATAL:  terminating connection due to idle-session timeout
```

This one is much less useful than it looks, and in most deployments is the wrong thing to turn on. An
idle session holding no transaction is cheap, and a connection pool keeps sessions idle on purpose. Set
it and the pool spends its day reconnecting, or worse, hands out a connection the server closed a
moment ago. It earns its place where connections are made by hand and forgotten, not where they are
pooled.

The third one bounds the whole transaction, which is what people usually wanted when they reached for
`statement_timeout`. It arrived in PostgreSQL 17.

```console runnable
$ psql -tA -c "set transaction_timeout = '300ms'" -c "select pg_sleep(1)" 2>&1 | head -2
SET
FATAL:  terminating connection due to transaction timeout
```

Note what that proves. There was no `BEGIN` anywhere, so the transaction here is the implicit one around
a single statement, and the setting bounded it and then killed the connection. Where `statement_timeout`
would have cancelled the statement and left the session usable, this closed the session. It is a blunter
instrument on purpose.

Its real point is that it counts idle time as well as running time, which is the thing neither of the
statement settings can do.

```console runnable
$ (printf "set transaction_timeout = '2s';\nBEGIN;\nselect 1;\n"; sleep 4; printf "select 2;\nCOMMIT;\n") | psql -tA 2>&1 | head -4
SET
BEGIN
1
FATAL:  terminating connection due to transaction timeout
```

Two seconds of total transaction, of which almost all was spent doing nothing, and the limit fired. One
setting bounds both ways a transaction can take too long, which makes it the single most effective
setting in this lesson and the one to reach for first on a server running 17 or later.

## What an idle transaction holds

So far the cost of an idle transaction has been asserted rather than shown. Here it is measured. The
instrument is a verbose vacuum, which says how many dead rows it removed and how many it was not
allowed to remove.

```console runnable
$ psql -q -c "create table to_t (id int)" -c "insert into to_t select g from generate_series(1, 1000) g" -c "vacuum to_t" && psql -tAc "select count(*) from to_t"
1000
```

First case: another session opens a transaction at the default isolation level, reads the table, and
then sits idle.

```console runnable
$ ((printf "BEGIN;\nselect count(*) from to_t;\n"; sleep 6; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select state, backend_xid is null as no_xid, backend_xmin is null as no_xmin from pg_stat_activity where state = 'idle in transaction'"
idle in transaction|t|t
```

Two null columns. `backend_xid` is null because the transaction has not written anything, so it was never
assigned a transaction id. `backend_xmin` is null because at read committed a snapshot lives for one
statement, and the statement finished, so the session is holding no snapshot at all. It is in a
transaction and it is holding nothing that constrains anybody. Delete every row and vacuum.

```console runnable
$ psql -q -c "delete from to_t" && psql -c "vacuum (verbose) to_t" 2>&1 | grep tuples:
tuples: 1000 removed, 0 remain, 0 are dead but not yet removable
```

A thousand dead rows, a thousand removed, nothing held back. A read committed transaction that has only
read and is now idle costs a connection slot and nothing else.

```console runnable
$ wait; psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'"
0
```

Second case, same shape, one word different: the other session asks for repeatable read.

```console runnable
$ psql -q -c "truncate to_t" -c "insert into to_t select g from generate_series(1, 1000) g" -c "vacuum to_t" && echo "a thousand live rows again"
a thousand live rows again
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from to_t;\n"; sleep 6; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select backend_xid is null as no_xid, backend_xmin is null as no_xmin from pg_stat_activity where state = 'idle in transaction'"
t|f
```

Still no transaction id, because it still has not written anything. But `backend_xmin` is set now, because
repeatable read holds one snapshot for the whole transaction and that snapshot has to keep working after
the idle period ends. The same delete and the same vacuum now say something else entirely.

```console runnable
$ psql -q -c "delete from to_t" && psql -c "vacuum (verbose) to_t" 2>&1 | grep tuples:
tuples: 0 removed, 1000 remain, 1000 are dead but not yet removable
```

Nothing removed. Not because vacuum failed, and not because the rows are still live, but because that
idle session is entitled to see them if it ever runs another statement, and vacuum is not allowed to
remove a version anybody can still see. The rows are reclaimed the moment it commits.

```console runnable
$ wait; psql -c "vacuum (verbose) to_t" 2>&1 | grep tuples:
tuples: 1000 removed, 0 remain, 0 are dead but not yet removable
```

Third case: back to read committed, but this time the transaction writes one row before going idle.

```console runnable
$ psql -q -c "truncate to_t" -c "insert into to_t select g from generate_series(1, 1000) g" -c "vacuum to_t" && echo "a thousand live rows again"
a thousand live rows again
```

```console runnable
$ ((printf "BEGIN;\ninsert into to_t values (9999);\n"; sleep 6; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select backend_xid is null as no_xid, backend_xmin is null as no_xmin from pg_stat_activity where state = 'idle in transaction'"
f|t
```

The columns swapped. It has a transaction id now, because it wrote, and no snapshot, because it is read
committed and idle. One of those two is enough.

```console runnable
$ psql -q -c "delete from to_t where id <= 1000" && psql -c "vacuum (verbose) to_t" 2>&1 | grep tuples:
tuples: 0 removed, 1000 remain, 1000 are dead but not yet removable
```

Nothing removed again, for a different reason. An uncommitted transaction id bounds the oldest version
the whole server may remove, because until that transaction ends nobody knows whether its own writes
count, and the rows it might need to be compared against have to stay. The practical rule is the one
worth memorising: an idle transaction is harmless only if it is read committed and has not written. Any
write, or any isolation level above the default, and it is pinning the horizon for every table in the
database, not just the ones it touched. What that horizon is and what else moves it is the subject of
[[mvcc-and-vacuum]].

```console runnable
$ wait; echo "the other session has committed"
the other session has committed
```

## The bloat, in pages

Rows that cannot be removed are abstract. Pages on disk are not. Here is a table of a thousand rows,
vacuumed, measured in pages.

```console runnable
$ psql -q -c "create table to_b (id int, pad text)" -c "insert into to_b select g, repeat('x', 100) from generate_series(1, 1000) g" -c "vacuum to_b" && psql -tAc "select pg_relation_size('to_b') / 8192 as pages"
18
```

Now update every row five times, vacuuming after each round, with nothing else happening on the server.

```console runnable
$ for i in 1 2 3 4 5; do psql -q -c "update to_b set pad = pad" -c "vacuum to_b"; done; psql -tAc "select pg_relation_size('to_b') / 8192 as pages"
35
```

It roughly doubled and then stopped growing, which is what a healthy table does: each round leaves a
thousand dead rows, each vacuum marks their space reusable, and the next round writes its new versions
into that space instead of extending the file. Start again, and do the same five rounds with one idle
repeatable read transaction sitting in another session.

```console runnable
$ psql -q -c "drop table to_b" -c "create table to_b (id int, pad text)" -c "insert into to_b select g, repeat('x', 100) from generate_series(1, 1000) g" -c "vacuum to_b" && psql -tAc "select pg_relation_size('to_b') / 8192 as pages"
18
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from to_b;\n"; sleep 8; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; for i in 1 2 3 4 5; do psql -q -c "update to_b set pad = pad" -c "vacuum to_b"; done; psql -tAc "select pg_relation_size('to_b') / 8192 as pages"
104
```

Eighteen pages of data in a hundred and four pages of file, after eight seconds. The five vacuums ran
and found nothing they were allowed to reclaim, so every round extended the file. Nothing in this
demonstration is unusual; it is an ordinary update pattern and an ordinary idle transaction. Scale the
eight seconds to the twenty minutes a forgotten transaction really lasts and the shape of every bloat
incident is here: a table five or fifty times its necessary size, an autovacuum that has been running
constantly and reclaiming nothing, and a connection somewhere that nobody is looking at.

The second cost is in planning. A table of a hundred and four pages where eighteen would do is a table
every sequential scan reads six times over, and the planner's estimates are built from those page
counts, so bad plans follow the bloat.

```console runnable
$ wait; echo "the other session has committed"
the other session has committed
```

## The lock, and the timeout that frees it

The other thing an idle transaction holds is its locks, and this is where the timeout earns its keep.
A session takes a row lock, then goes idle with a one-line limit set on itself.

```console runnable
$ ((printf "set idle_in_transaction_session_timeout = '2s';\nBEGIN;\nupdate to_l set v = 1 where id = 1;\n"; sleep 8; printf "COMMIT;\n") | psql -tA > a.log 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'to_l'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done; psql -q -tAc "update to_l set v = 2 where id = 1 returning v"
2
```

That update from this session blocked, because the row was locked, and then went through. It did not
wait eight seconds for the other session to finish sleeping. It waited two, because at two seconds the
server terminated the idle session, which rolled its transaction back and released the lock. The log the
dead session left behind says so.

```console runnable
$ until grep -q FATAL a.log; do sleep 0.2; done; head -4 a.log
SET
BEGIN
UPDATE 1
FATAL:  terminating connection due to idle-in-transaction timeout
```

It set the limit, opened a transaction, reported that its update affected one row, and was then closed
without ever reaching its `COMMIT`. The row holds the value this session wrote, not the one that session
wrote.

```console runnable
$ wait; psql -tAc "select v from to_l where id = 1"
2
```

This is the argument for setting `idle_in_transaction_session_timeout` on every application role, at
something generous like thirty seconds or a minute. The cost of being wrong is one transaction that
deserved to be killed anyway. The cost of not setting it is an application that holds a lock across a
network call and a queue of healthy requests behind it.

## Finding them and ending them

Before a timeout is in place, or when the limit is longer than the incident, the view to look in is
`pg_stat_activity`.

```console runnable
$ ((printf "BEGIN;\nselect count(*) from to_l;\n"; sleep 5; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction' and now() - state_change > interval '2 seconds'" | grep -qx 1; do sleep 0.2; done; psql -tA -F '|' -c "select state, wait_event_type, wait_event, left(query, 24) as last_query from pg_stat_activity where state = 'idle in transaction'"
idle in transaction|Client|ClientRead|select count(*) from to_
```

Three columns worth reading carefully. `state` is the one that matters, and the poll above used
`state_change` rather than `xact_start` on purpose, because what you want to find is a session that has
been idle for a while, not one that has merely been in a transaction for a while. `wait_event` says
`ClientRead`, which means the backend is blocked reading from the socket: it is waiting for the client,
and the client is not going to send anything. And `query` holds a statement that finished long ago. That
last column is the one people misread, because it looks like the session is running that query. It is
not. It is the last thing that session sent, and there is no column anywhere that says what a session
is about to do. More on reading this view in [[monitoring]].

There are two functions for ending a session, and only one of them works here.

```console runnable
$ psql -tAc "select pg_cancel_backend(pid) from pg_stat_activity where state = 'idle in transaction'" && psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'"
t
1
```

`pg_cancel_backend` returned true and did nothing. It cancels the running statement, and an idle
transaction has no running statement to cancel, so the request was delivered and discarded. The session
is still there, still idle, still holding everything it held. This is a genuinely common waste of a few
minutes during an incident.

```console runnable
$ psql -tAc "select pg_terminate_backend(pid) from pg_stat_activity where state = 'idle in transaction' and now() - state_change > interval '2 seconds'"
t
```

`pg_terminate_backend` closes the connection, which rolls the transaction back and releases everything.
The `and now() - state_change` clause is not decoration: a query that terminates every session in state
`idle in transaction` will also kill the one that went idle a millisecond ago in the middle of doing
something legitimate.

```console runnable
$ wait; psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'"
0
```

## From a driver

Both halves of this lesson reach application code through the connection options, which means no
statement has to be sent and nothing can be forgotten.

```console runnable
$ printf 'import psycopg\nc = psycopg.connect("dbname=learner", options="-c statement_timeout=200")\nprint("setting", c.execute("show statement_timeout").fetchone()[0])\ntry:\n    c.execute("select pg_sleep(1)")\nexcept Exception as e:\n    print(type(e).__name__, str(e).splitlines()[0])\nprint("status", c.info.transaction_status.name)\nc.rollback()\nc.close()\n' > t1.py && python3 t1.py
setting 200ms
QueryCanceled canceling statement due to statement timeout
status INERROR
```

A bare `200` was accepted as two hundred milliseconds, the cancel arrived as the exception class
`QueryCanceled`, and the connection is in `INERROR`, which is the aborted state seen from the driver side.
The connection is still usable after a rollback. Compare that with what the other kind of timeout does
to the same program.

```console runnable
$ printf 'import psycopg, time\nc = psycopg.connect("dbname=learner", options="-c idle_in_transaction_session_timeout=1000")\nc.execute("select 1")\nprint("status", c.info.transaction_status.name)\ntime.sleep(3)\ntry:\n    c.execute("select 2")\nexcept Exception as e:\n    print(type(e).__name__, str(e).splitlines()[0])\nprint("closed", c.closed)\n' > t2.py && python3 t2.py
status INTRANS
IdleInTransactionSessionTimeout terminating connection due to idle-in-transaction timeout
closed True
```

The status after one statement is `INTRANS`, because this driver opened a transaction without being
asked, which is the thing that makes an idle transaction so easy to create by accident from application
code. Three seconds of Python doing nothing and the server closed the connection. The exception class
names the setting, and `closed` is true, so there is nothing to roll back and nothing to reuse: the
pool has to throw this connection away and make another. Code that catches database errors and retries
on the same connection will fail again on every retry. The driver's own transaction handling is covered
in [[from-application-code]].

## Other engines

MySQL has a setting with the same job and a much narrower reach. Build a table of three hundred rows
and an aggregate over its three-way self join, which takes about a second.

```console runnable
$ mysql learner -N -B -e "create table to_big (id int primary key) engine=innodb" && mysql learner -N -B -e "insert into to_big with recursive s(n) as (select 1 union all select n + 1 from s where n < 300) select n from s" && mysql learner -N -B -e "select count(*) from to_big"
300
```

```console runnable
$ mysql learner -N -B -e "select sum(a.id * b.id * c.id) from to_big a join to_big b join to_big c"
92039290875000
```

```console runnable
$ mysql learner -N -B -e "set max_execution_time = 300; select sum(a.id * b.id * c.id) from to_big a join to_big b join to_big c"
ERROR 3024 (HY000) at line 1: Query execution was interrupted, maximum statement execution time exceeded
```

So far so familiar. MySQL also lets the limit ride on the statement itself as an optimizer hint, which
PostgreSQL has no equivalent of and which is genuinely convenient for one known-expensive report.

```console runnable
$ mysql learner -N -B -e "select /*+ MAX_EXECUTION_TIME(300) */ sum(a.id * b.id * c.id) from to_big a join to_big b join to_big c"
ERROR 3024 (HY000) at line 1: Query execution was interrupted, maximum statement execution time exceeded
```

Now the catch, and it is a large one. `max_execution_time` applies only to read-only `SELECT` statements at
the top level. Put the identical aggregate inside an `UPDATE` and the limit does not exist.

```console runnable
$ mysql learner -N -B -e "create table to_m (id bigint primary key) engine=innodb; insert into to_m values (1)" && mysql learner -N -B -e "set max_execution_time = 300; update to_m set id = (select sum(a.id * b.id * c.id) from to_big a join to_big b join to_big c) where id = 1" && mysql learner -N -B -e "select id from to_m"
92039290875000
```

A second of work under a three hundred millisecond limit, no error, and the answer written to the table.
The same hole applies to `INSERT ... SELECT`, to `DELETE` with a subquery, and to anything inside a stored
procedure. Since write statements are exactly the ones that hold locks, the setting misses the cases
that hurt most. There is a second, quieter catch for the read-only case too.

```console runnable
$ mysql learner -N -B -e "set max_execution_time = 300; select benchmark(20000000, md5('x'))"
0
```

That query takes about seven seconds unbounded. Under the limit it returned in three hundred
milliseconds, with no error and a perfectly ordinary looking `0`. The statement was interrupted and the
function reported success anyway. `SLEEP` behaves the same way, returning `1` instead of raising. So a
MySQL client cannot assume that a lack of error means the statement ran to completion.

For the idle side, MySQL has no equivalent of `idle_in_transaction_session_timeout` at all. What it has is
a plain inactivity timeout on the connection, which does not care whether a transaction is open.

```console runnable
$ (printf "set wait_timeout = 2;\nselect 1;\n"; sleep 4; printf "select 2;\n") | mysql learner -N -B 2>&1 | head -3
1
ERROR 4031 (HY000) at line 3: The client was disconnected by the server because of inactivity. See wait_timeout and interactive_timeout for configuring this behavior.
```

A clear message, and a blunt tool: this is PostgreSQL's `idle_session_timeout`, the one that fights with
connection pools, and MySQL ships it at eight hours while shipping nothing for the dangerous case.

```console runnable
$ mysql learner -N -B -e "select concat_ws('|', @@global.max_execution_time, @@global.wait_timeout, @@global.innodb_lock_wait_timeout, @@global.innodb_rollback_on_timeout)"
0|28800|50|0
```

Four defaults worth knowing. No statement limit, eight hours of permitted idleness, and fifty seconds
of waiting for a row lock, which is the one timeout MySQL does turn on by default and which has no
PostgreSQL equivalent among the defaults.

```console runnable
$ mysql learner -N -B -e "truncate to_m; insert into to_m values (1)" && echo "one row, id 1"
one row, id 1
```

```console runnable
$ (printf "begin;\nupdate to_m set id = 7 where id = 1;\nselect sleep(5);\nrollback;\n" | mysql learner -N -B > /dev/null 2>&1) &
$ until mysql learner -N -B -e "select count(*) from information_schema.innodb_trx where trx_rows_locked > 0" | grep -qx 1; do sleep 0.1; done; mysql learner -N -B -e "set innodb_lock_wait_timeout = 2; begin; update to_m set id = 9 where id = 1; commit"
ERROR 1205 (HY000) at line 1: Lock wait timeout exceeded; try restarting transaction
```

The last value in that list of four is the one that surprises people. `innodb_rollback_on_timeout` is off,
which means a lock wait timeout rolls back only the statement that timed out and leaves the transaction
open and usable. A program that treats error 1205 as a transaction failure and retries the whole unit of
work is retrying inside a transaction that still holds everything the earlier statements did.

```console runnable
$ wait; mysql learner -N -B -e "select id from to_m"
1
```

SQLite has no statement deadline of any kind. Its one timeout is about waiting for a lock, and the
default is not to wait.

```console runnable
$ rm -f to.db to.db-journal && sqlite3 to.db "create table t (id int); insert into t values (1)" && sqlite3 to.db "pragma busy_timeout"
0
```

```console runnable
$ (printf "begin immediate;\ninsert into t values (2);\n"; sleep 4; printf "commit;\n") | sqlite3 to.db > /dev/null 2>&1 &
$ until [ -f to.db-journal ]; do sleep 0.1; done; sqlite3 to.db "insert into t values (3)"
Error: stepping, database is locked (5)
```

The poll waits for the journal file to appear, which is the file SQLite writes the old pages into while
a write transaction is open, and so is a real signal that the other connection has the lock rather than
a guess about how fast the machine is. With no busy timeout the write failed immediately. Set one and
the same write waits instead.

```console runnable
$ sqlite3 to.db "pragma busy_timeout = 6000; insert into t values (4)"
6000
```

The `6000` is the pragma reporting its new value, not an error; the insert after it succeeded, having
waited about three seconds for the other connection to commit.

```console runnable
$ wait; sqlite3 to.db "select count(*) from t"
3
```

Three rows: the original, the one the other connection committed, and the one that waited. The row that
did not wait is missing. This is the whole of SQLite's story here, and it is a different story: with one
writer at a time, the question is never how long a statement may run but whether a writer is prepared
to queue. Every SQLite application should set a busy timeout, and almost none of them need anything like
`statement_timeout`.

Three engines, and the summary is short. PostgreSQL gives you a bound on the statement, a bound on the
lock wait, a bound on the whole transaction and a bound on idleness inside one, all off by default and
all settable by the connection. MySQL gives you a bound on read-only queries with a hole where the
writes are, and nothing at all for the idle case. SQLite gives you a bound on how long to queue. The one
piece of advice that survives all three is the same: whatever you are connecting to, the limits your
connection does not set are the limits you do not have.

```quiz
id: to-what-statement-timeout-bounds
question: "A transaction runs two hundred statements, each taking about ten milliseconds, with statement_timeout set to one second. How long can that transaction hold its locks?"
options:
  - text: As long as it likes, because the limit applies to each statement separately and no statement ever approaches it
    correct: true
  - text: One second, because the limit applies from the BEGIN
    correct: false
  - text: Two hundred seconds, because each statement gets its own second
    correct: false
  - text: Ten milliseconds times two hundred, because the limit forces the statements to run back to back
    correct: false
explain: "statement_timeout is a bound on one statement and nothing else. A transaction made of fast statements, or one that spends its time waiting for the client between statements, is completely unbounded by it. transaction_timeout is the setting that bounds the transaction."
```

```quiz
id: to-cancel-versus-terminate
question: "A session has been sitting in state idle in transaction for twenty minutes and is holding a lock you need. You run pg_cancel_backend on its pid and it returns true. What happened?"
options:
  - text: Nothing useful; the cancel applies to a running statement and there is none, so the session is still idle and still holding the lock
    correct: true
  - text: The transaction was rolled back and the lock released
    correct: false
  - text: The connection was closed and the client will get an error on its next statement
    correct: false
  - text: The session was moved to the aborted state, so its next statement will fail
    correct: false
explain: "pg_cancel_backend cancels the statement a backend is currently running. An idle transaction is not running a statement, so the request is delivered and discarded, and the return value of true says only that the signal was sent. pg_terminate_backend is the one that ends the session and releases everything."
```

```quiz
id: to-which-idle-transactions-cost
question: "Which of these idle open transactions stops vacuum from reclaiming dead rows anywhere in the database?"
options:
  - text: A repeatable read transaction that has only read, and a read committed transaction that has written
    correct: true
  - text: Only the ones that have written, at any isolation level
    correct: false
  - text: Only the ones holding locks on the table being vacuumed
    correct: false
  - text: All of them, because any open transaction pins the horizon
    correct: false
```

```quiz
id: to-read-committed-idle
question: "An idle read committed transaction that has only run SELECT statements shows null in both backend_xid and backend_xmin. What does that tell you?"
options:
  - text: It holds no transaction id and no snapshot, so it constrains nothing and costs only a connection slot
    correct: true
  - text: The view is reporting incorrectly, because every open transaction has an id
    correct: false
  - text: It is about to be terminated by the server
    correct: false
  - text: Its snapshot is held somewhere else and the columns only show writing transactions
    correct: false
explain: "An id is assigned on the first write, so a read-only transaction never gets one. At read committed the snapshot lives for one statement and is released when the statement ends, which is why an idle one holds nothing. Both of those stop being true the moment it writes or asks for repeatable read."
```

```quiz
id: to-set-local
question: "A function opens a transaction, runs SET statement_timeout to 10min, does its slow work, and commits. What is the state of the session afterwards?"
options:
  - text: The limit is still ten minutes, because a plain SET that is committed outlives the transaction
    correct: true
  - text: The limit is back to whatever it was, because the SET was inside a transaction
    correct: false
  - text: The limit is back to whatever it was, because SET always applies to one statement
    correct: false
  - text: The session is unusable until it reconnects
    correct: false
explain: "A plain SET inside a transaction is rolled back by a rollback and kept by a commit, so the successful path is the one that leaks. SET LOCAL is the form that reverts either way, and is what a helper like this should use."
```

```quiz
id: to-which-settings-close-the-connection
question: "Which of these fires and leaves the session usable?"
options:
  - text: statement_timeout
    correct: true
  - text: idle_in_transaction_session_timeout
    correct: false
  - text: transaction_timeout
    correct: false
  - text: idle_session_timeout
    correct: false
explain: "statement_timeout and lock_timeout cancel a statement and raise an ERROR, so the session lives and the transaction is merely aborted. The other three raise a FATAL and terminate the backend, which is why a driver has to discard the connection rather than roll it back."
```

```quiz
id: to-mysql-max-execution-time
question: "A MySQL application sets max_execution_time to one second on every connection. Which statement can still run for a minute?"
options:
  - text: An UPDATE whose new value comes from a slow subquery
    correct: true
  - text: A SELECT with a three-way join and no index
    correct: false
  - text: A SELECT with an aggregate over a hundred million rows
    correct: false
  - text: A SELECT called with the MAX_EXECUTION_TIME hint set higher is the only exception
    correct: false
explain: "The setting applies only to read-only SELECT statements at the top level. An UPDATE, an INSERT SELECT, a DELETE with a subquery and anything inside a stored procedure are all outside it, which means the statements that hold write locks are exactly the ones it does not bound."
```

```quiz
id: to-the-query-column
question: "pg_stat_activity shows a session in state idle in transaction with a long SELECT in its query column. What is that session doing?"
options:
  - text: Nothing; query holds the last statement it sent, which has already finished
    correct: true
  - text: Running that SELECT, which is why it has been idle for so long
    correct: false
  - text: Waiting for that SELECT to be granted a lock
    correct: false
  - text: Preparing to run that SELECT as soon as the transaction commits
    correct: false
explain: "The query column is the last statement the session sent, not a statement in progress. The state column is what says whether anything is running, and wait_event of ClientRead confirms the backend is blocked reading from the socket, waiting for a client that has stopped talking."
```

```quiz
id: to-sqlite-busy-timeout
question: "What does busy_timeout in SQLite bound?"
options:
  - text: How long a connection waits for another connection to release the database lock before giving up
    correct: true
  - text: How long a statement may run before being cancelled
    correct: false
  - text: How long a connection may sit idle before being closed
    correct: false
  - text: How long a transaction may stay open
    correct: false
explain: "It is a lock wait, which is the same job as lock_timeout in PostgreSQL and innodb_lock_wait_timeout in MySQL. SQLite has no statement deadline at all. With one writer at a time the useful question is whether a writer will queue, and the default is that it will not."
```

```mistakes
- mistake: Setting statement_timeout and believing transactions are now bounded.
  fix: The limit applies to one statement. A transaction of fast statements, or one that waits for the client between them, is unbounded by it. Use transaction_timeout on 17 and later, and idle_in_transaction_session_timeout everywhere.
- mistake: Catching the timeout error inside a transaction and carrying on.
  fix: The transaction is aborted and will refuse every later statement until it ends. Either roll back to a savepoint taken before the slow statement, or roll the whole thing back.
- mistake: Using pg_cancel_backend on a session that is idle in transaction.
  fix: There is no statement to cancel, so it returns true and does nothing. pg_terminate_backend is the one that ends the session and releases its locks.
- mistake: Terminating every session in state idle in transaction during an incident.
  fix: Some of them went idle a millisecond ago and are about to send their next statement. Filter on the age of state_change so you only kill the ones that have genuinely been abandoned.
- mistake: Assuming an idle transaction is harmless because it is only reading.
  fix: That is true only at read committed with no write. Repeatable read holds a snapshot for the whole transaction, and any write holds a transaction id, and either one stops vacuum reclaiming dead rows in every table in the database.
- mistake: Raising statement_timeout with a plain SET inside a transaction in a helper.
  fix: A commit keeps that value for the rest of the session, and on a pooled connection for the next borrower. Use SET LOCAL, which reverts however the transaction ends.
- mistake: Turning on idle_session_timeout to tidy up connections.
  fix: That one closes idle sessions with no transaction open, which is exactly what a connection pool keeps on purpose. The dangerous case is idle_in_transaction_session_timeout, and it is the one to set.
- mistake: Reading the query column in pg_stat_activity as the statement a session is running.
  fix: It is the last statement the session sent, finished or not. Read the state column for that, and wait_event for what it is blocked on.
- mistake: Relying on MySQL max_execution_time to bound an application.
  fix: It covers read-only top-level SELECT statements only, so every write and everything inside a procedure is unbounded. It also interrupts BENCHMARK and SLEEP without raising an error at all.
- mistake: Treating MySQL error 1205 as a failed transaction and retrying the unit of work.
  fix: With innodb_rollback_on_timeout off, which is the default, only the statement was rolled back and the transaction is still open holding everything the earlier statements did. Roll back explicitly before retrying.
```

## Practice

```task
id: xt-bounding-a-statement
title: Bounding a statement
goal: |
  Work in `/home/learner/lab/to-lab/one`.

  Set `statement_timeout` to 200 milliseconds for one session and run a statement that sleeps for a
  second. Record the error line the server answers with, and nothing else.

  Then send one transaction, as separate statements, that sets the limit to 300 milliseconds, runs
  three statements that each sleep for two tenths of a second and report the word `tick`, reports a
  final message of your own, and commits. Record everything it printed.

  Then send a transaction that sets the limit to 200 milliseconds, runs a statement that sleeps for a
  second, runs another statement after it, and commits. Record the first five lines.

  Then show that `SET LOCAL` does not outlive its transaction, by reading the setting inside a
  transaction that commits and again afterwards.

  Write four files:

  - `cancel.txt`: one line, the error from the cancelled statement.
  - `perstmt.txt`: everything the long transaction printed, in order.
  - `aborted.txt`: the first five lines of the transaction whose statement was cancelled.
  - `local.txt`: two lines, the setting inside the transaction and the setting after the commit.
folder: /home/learner/lab/to-lab/one
setup: |
  mkdir -p /home/learner/lab/to-lab/one
  rm -f /home/learner/lab/to-lab/one/*.txt
  psql -q -c "alter role learner reset statement_timeout" 2>/dev/null
hints:
  - 'Errors go to standard error, so redirect it with 2>&1 before piping or saving.'
  - 'A select with a from clause of pg_sleep returns one row, so select something from pg_sleep to get a word out of it.'
  - 'Statements piped into psql one per line are separate messages, which is what makes the per statement limit visible.'
checks:
  - name: The slow statement was cancelled
    run: cd /home/learner/lab/to-lab/one && test -s cancel.txt && cat cancel.txt
    expect: |
      ERROR:  canceling statement due to statement timeout
  - name: The transaction outlived the limit
    run: cd /home/learner/lab/to-lab/one && test -s perstmt.txt && grep -c tick perstmt.txt && head -2 perstmt.txt && tail -1 perstmt.txt
    expect: |
      3
      BEGIN
      SET
      COMMIT
  - name: The cancelled statement left the transaction aborted
    run: cd /home/learner/lab/to-lab/one && test -s aborted.txt && sed -n '3,5p' aborted.txt
    expect: |
      ERROR:  canceling statement due to statement timeout
      ERROR:  current transaction is aborted, commands ignored until end of transaction block
      ROLLBACK
  - name: SET LOCAL did not outlive its transaction
    run: cd /home/learner/lab/to-lab/one && test -s local.txt && cat local.txt
    expect: |
      200ms
      0
solution: |
  cd /home/learner/lab/to-lab/one
  psql -q -tA -c "set statement_timeout = '200ms'" -c "select pg_sleep(1)" > cancel.txt 2>&1
  printf "BEGIN;\nset statement_timeout = '300ms';\nselect 'tick' from pg_sleep(0.2);\nselect 'tick' from pg_sleep(0.2);\nselect 'tick' from pg_sleep(0.2);\nselect 'it survived';\nCOMMIT;\n" | psql -tA > perstmt.txt 2>&1
  printf "BEGIN;\nset statement_timeout = '200ms';\nselect pg_sleep(1);\nselect 1;\nCOMMIT;\n" | psql -tA 2>&1 | head -5 > aborted.txt
  printf "BEGIN;\nset local statement_timeout = '200ms';\nshow statement_timeout;\nCOMMIT;\nshow statement_timeout;\n" | psql -q -tA > local.txt
  cat cancel.txt perstmt.txt aborted.txt local.txt
```

```task
id: xt-what-an-idle-transaction-holds
title: What an idle transaction holds
goal: |
  Work in `/home/learner/lab/to-lab/two`. The table `xt_b (id int)` holds a thousand rows and has been
  vacuumed.

  Start a background session that opens a repeatable read transaction, reads the table, waits, and
  commits. Wait for it to appear in `pg_stat_activity` as idle in transaction, then record whether it
  holds a transaction id and whether it holds a snapshot.

  With it still sitting there, delete every row from the table and run a verbose vacuum. Record the
  line of that vacuum's output that counts tuples.

  After the background session has committed, run the verbose vacuum again and record the same line.

  Then start a background session that opens an ordinary transaction, reads the table, waits and
  commits. Run `pg_cancel_backend` on it and record how many sessions are still idle in transaction,
  then run `pg_terminate_backend` on it and record the same count again.

  Write four files:

  - `held.txt`: one line, two values separated by a vertical bar, saying whether the transaction id is
    null and whether the snapshot is null, in that order.
  - `blocked.txt`: one line, the tuple line from the vacuum that ran while the transaction was open.
  - `freed.txt`: one line, the tuple line from the vacuum that ran after it committed.
  - `kill.txt`: two lines, the count of idle transactions after the cancel and after the terminate.
folder: /home/learner/lab/to-lab/two
setup: |
  mkdir -p /home/learner/lab/to-lab/two
  rm -f /home/learner/lab/to-lab/two/*.txt
  psql -q -c "DROP TABLE IF EXISTS xt_b" -c "create table xt_b (id int)" -c "insert into xt_b select g from generate_series(1, 1000) g" -c "vacuum xt_b" 2>/dev/null
hints:
  - 'backend_xid and backend_xmin in pg_stat_activity are the two columns to test for null.'
  - 'A client that sleeps between statements is what produces the idle in transaction state; a transaction containing pg_sleep is active, not idle.'
  - 'vacuum (verbose) writes its report to standard error, so redirect it before grepping.'
checks:
  - name: The idle repeatable read transaction holds a snapshot and no id
    run: cd /home/learner/lab/to-lab/two && test -s held.txt && cat held.txt
    expect: |
      t|f
  - name: Vacuum could not reclaim anything while it sat there
    run: cd /home/learner/lab/to-lab/two && test -s blocked.txt && cat blocked.txt
    expect: |
      tuples: 0 removed, 1000 remain, 1000 are dead but not yet removable
  - name: The same vacuum reclaimed everything once it committed
    run: cd /home/learner/lab/to-lab/two && test -s freed.txt && cat freed.txt
    expect: |
      tuples: 1000 removed, 0 remain, 0 are dead but not yet removable
  - name: A cancel left it alone and a terminate ended it
    run: cd /home/learner/lab/to-lab/two && test -s kill.txt && cat kill.txt
    expect: |
      1
      0
solution: |
  cd /home/learner/lab/to-lab/two
  ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from xt_b;\n"; sleep 8; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
  psql -q -tA -F '|' -c "select backend_xid is null, backend_xmin is null from pg_stat_activity where state = 'idle in transaction'" > held.txt
  psql -q -c "delete from xt_b"
  psql -c "vacuum (verbose) xt_b" 2>&1 | grep tuples: > blocked.txt
  wait
  psql -c "vacuum (verbose) xt_b" 2>&1 | grep tuples: > freed.txt
  ((printf "BEGIN;\nselect count(*) from xt_b;\n"; sleep 6; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
  psql -q -tAc "select pg_cancel_backend(pid) from pg_stat_activity where state = 'idle in transaction'" > /dev/null
  psql -q -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" > kill.txt
  psql -q -tAc "select pg_terminate_backend(pid) from pg_stat_activity where state = 'idle in transaction'" > /dev/null
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 0; do sleep 0.1; done
  psql -q -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" >> kill.txt
  wait
  cat held.txt blocked.txt freed.txt kill.txt
```

```task
id: xt-the-other-engines
title: The other engines
goal: |
  Work in `/home/learner/lab/to-lab/three`. The MySQL table `xt_big (id int primary key)` holds three
  hundred rows.

  Run an aggregate over the three-way self join of that table, which takes about a second, and record
  the number it returns. Run the same query again with `max_execution_time` set to three hundred
  milliseconds and record the error line. Then put the identical aggregate inside an `UPDATE` of the
  table `xt_m`, under the same limit, and record the value it managed to write.

  Then make a SQLite database `xt.db` with a table `t (id int)` holding one row. Start a background
  connection that begins an immediate transaction, inserts a row, waits and commits. Once it holds the
  lock, try to insert from a second connection with no busy timeout and record the error. Try again
  with a busy timeout of six seconds, and after the background connection has committed record how
  many rows the table holds.

  Write four files:

  - `plain.txt`: one line, the number the unbounded query returns.
  - `killed.txt`: one line, the error from the bounded query.
  - `write.txt`: one line, the value the bounded UPDATE wrote.
  - `sqlite.txt`: two lines, the error from the write with no busy timeout and then the final row count.
folder: /home/learner/lab/to-lab/three
setup: |
  mkdir -p /home/learner/lab/to-lab/three
  rm -f /home/learner/lab/to-lab/three/*.txt /home/learner/lab/to-lab/three/xt.db /home/learner/lab/to-lab/three/xt.db-journal
  mysql learner -N -B -e "drop table if exists xt_big; drop table if exists xt_m; create table xt_big (id int primary key) engine=innodb; create table xt_m (id bigint primary key) engine=innodb; insert into xt_m values (1)" 2>/dev/null
  mysql learner -N -B -e "insert into xt_big with recursive s(n) as (select 1 union all select n + 1 from s where n < 300) select n from s" 2>/dev/null
hints:
  - 'A three-way self join of three hundred rows is twenty seven million combinations, which is enough work to outlast a three hundred millisecond limit.'
  - 'max_execution_time applies only to read-only top-level SELECT statements, which is the point of the UPDATE part.'
  - 'A write transaction in SQLite creates a journal file beside the database, which is a reliable thing to poll for.'
checks:
  - name: The unbounded aggregate returned its answer
    run: cd /home/learner/lab/to-lab/three && test -s plain.txt && cat plain.txt
    expect: |
      92039290875000
  - name: The bounded aggregate was interrupted
    run: cd /home/learner/lab/to-lab/three && test -s killed.txt && cat killed.txt
    expect: |
      ERROR 3024 (HY000) at line 1: Query execution was interrupted, maximum statement execution time exceeded
  - name: The same work inside an UPDATE was not bounded at all
    run: cd /home/learner/lab/to-lab/three && test -s write.txt && cat write.txt
    expect: |
      92039290875000
  - name: SQLite refused the write without a busy timeout and took it with one
    run: cd /home/learner/lab/to-lab/three && test -s sqlite.txt && cat sqlite.txt
    expect: |
      Error: stepping, database is locked (5)
      3
solution: |
  cd /home/learner/lab/to-lab/three
  mysql learner -N -B -e "select sum(a.id * b.id * c.id) from xt_big a join xt_big b join xt_big c" > plain.txt
  mysql learner -N -B -e "set max_execution_time = 300; select sum(a.id * b.id * c.id) from xt_big a join xt_big b join xt_big c" > /dev/null 2> killed.txt
  mysql learner -N -B -e "set max_execution_time = 300; update xt_m set id = (select sum(a.id * b.id * c.id) from xt_big a join xt_big b join xt_big c) where id = 1"
  mysql learner -N -B -e "select id from xt_m" > write.txt
  sqlite3 xt.db "create table t (id int); insert into t values (1)"
  (printf "begin immediate;\ninsert into t values (2);\n"; sleep 4; printf "commit;\n") | sqlite3 xt.db > /dev/null 2>&1 &
  until [ -f xt.db-journal ]; do sleep 0.1; done
  sqlite3 xt.db "insert into t values (3)" 2> sqlite.txt
  sqlite3 xt.db "pragma busy_timeout = 6000; insert into t values (4)" > /dev/null
  wait
  sqlite3 xt.db "select count(*) from t" >> sqlite.txt
  cat plain.txt killed.txt write.txt sqlite.txt
```
