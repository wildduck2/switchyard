---
id: lock-timeouts-for-migrations
title: "Lock timeouts for migrations"
summary: "A schema change with no deadline waits as long as it takes and takes the whole application down with it while it waits. A deadline of a fifth of a second turns the same change into something that either runs now or is tried again in a minute."
minutes: 45
objectives:
  - Read the four timeout settings that decide what a waiting statement does
  - Give a schema change a lock_timeout and watch it give up instead of queueing
  - Show that the readers behind it wait for the deadline and not for the holder
  - Tell lock_timeout apart from statement_timeout, and know which one can kill a rewrite
  - Wrap a change in a retry loop that keeps the deadline and tries again
  - Ask for a lock with NOWAIT when waiting at all is wrong
  - Take the lock first and run several statements behind it
  - Set the timeout for a session, a transaction, a role or a database
  - Use idle_in_transaction_session_timeout to deal with the holders instead
  - Say what the same deadline is called in MySQL and SQLite
sources:
  - title: "PostgreSQL client connection defaults"
    url: https://www.postgresql.org/docs/18/runtime-config-client.html
  - title: "PostgreSQL LOCK"
    url: https://www.postgresql.org/docs/18/sql-lock.html
resources:
  - title: "PostgreSQL ALTER ROLE"
    url: https://www.postgresql.org/docs/18/sql-alterrole.html
    kind: reference
  - title: "MySQL server system variables"
    url: https://dev.mysql.com/doc/refman/8.4/en/server-system-variables.html
    kind: reference
  - title: "SQLite busy handler"
    url: https://www.sqlite.org/c3ref/busy_timeout.html
    kind: reference
---

The previous lesson left a problem on the table. A schema change that cannot get its lock waits
for as long as the holder takes, and everything that arrives behind it waits too, so the damage
is not the change but the queue. Nothing in the statement says how long it is willing to wait,
because by default the answer is forever.

`lock_timeout` is the answer, and it is the single most valuable setting a migration can carry.
It bounds the time a statement will spend waiting for a lock, and only that: once the lock is
granted the statement runs for as long as the work takes. Set it to a couple of hundred
milliseconds and a change that cannot get in gives up before anybody notices, and the queue
behind it never forms. The change still has to happen, so the deadline comes with a retry, and
the pair of them is the whole pattern. [[migrations]]

## The settings that decide what a waiting statement does

```console runnable
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
$ psql -q -c "CREATE TABLE tm_t (id int PRIMARY KEY, v text)"
$ psql -q -c "INSERT INTO tm_t SELECT g, 'v' || g FROM generate_series(1,500000) g"
$ psql -tA -F '|' -c "select count(*), pg_size_pretty(pg_relation_size('tm_t')) from tm_t"
500000|21 MB
```
```console runnable
$ psql -tA -F '|' -c "select name, setting, unit from pg_settings where name in ('lock_timeout', 'statement_timeout', 'idle_in_transaction_session_timeout', 'deadlock_timeout', 'log_lock_waits') order by name"
deadlock_timeout|1000|ms
idle_in_transaction_session_timeout|0|ms
lock_timeout|0|ms
log_lock_waits|off|
statement_timeout|0|ms
```

Five settings, read out of `pg_settings` with their units so there is no guessing. Three of them
are zero, which means no limit at all: a statement waits for a lock forever, runs forever, and a
transaction may sit idle forever. `deadlock_timeout` is the one with a real default: after one
second of waiting the server stops to look for a deadlock, and that same second is the threshold
`log_lock_waits` uses when it is turned on, which is the cheapest way to get waits into the server
log. Here it is off. [[configuration]] has the file these come from and the levels at which each
one can be set.

The three zeros are the defaults a migration should never accept. What follows gives the first of
them a value.

## A deadline, and what it changes

```console runnable
$ (printf "BEGIN;\nselect count(*) from tm_t;\nselect pg_sleep(8);\nCOMMIT;\n" | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'tm_t'::regclass and mode = 'AccessShareLock'" | grep -qx 1; do sleep 0.1; done; echo "a long reader is holding the table"
a long reader is holding the table
```

A reader holds the table for eight seconds, and the poll waits until the lock is really there
rather than sleeping a guessed amount. Now the schema change, with a deadline on it.

```console runnable
$ S=$(date +%s%N); psql -c "SET lock_timeout = 200" -c "ALTER TABLE tm_t ADD COLUMN c int" 2>&1 | head -3; E=$(( ($(date +%s%N) - S) / 1000000 ))
SET
ERROR:  canceling statement due to lock timeout
$ echo "the change gave up after ${E}ms"
the change gave up after 254ms
$ test $E -lt 2000 && echo "it did not wait for the reader"
it did not wait for the reader
```

`SET lock_timeout = 200` is two hundred milliseconds, because the unit for these settings is
milliseconds when no unit is written. The two `-c` strings are separate statements in the same
session, so the setting is still in force when the second one runs. The change waits its two
hundred milliseconds, gives up, and says exactly why: `canceling statement due to lock timeout`.
That message is worth recognising on sight, because it is the good outcome. The migration failed
and nothing else noticed.

```console runnable
$ S=$(date +%s%N); psql -tAc "select count(*) from tm_t"; F=$(( ($(date +%s%N) - S) / 1000000 ))
500000
$ echo "a reader that arrived next took ${F}ms"
a reader that arrived next took 59ms
$ test $F -lt 1000 && echo "nothing was queued in front of it"
nothing was queued in front of it
```

This is the part that matters, and it is easy to miss. With the change gone from the queue, a
reader that arrives next runs immediately, because the only thing on the table is another reader
and the two are compatible. Compare that with the previous lesson, where a reader arriving behind
a waiting change sat there for the whole five seconds. The deadline did not just protect the
migration. It protected everything that would have queued behind it.

```console runnable
$ wait; psql -tAc "select count(*) from pg_attribute where attrelid = 'tm_t'::regclass and attname = 'c'"
0
```

And the table is untouched: a statement that is cancelled while waiting has not done anything, so
there is nothing to undo and no half-applied change to clean up.

## What the queue looks like with a deadline in it

```console runnable
$ (printf "BEGIN;\nselect count(*) from tm_t;\nselect pg_sleep(5);\nCOMMIT;\n" | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'tm_t'::regclass and mode = 'AccessShareLock'" | grep -qx 1; do sleep 0.1; done; echo "the long reader is back"
the long reader is back
$ (psql -c "SET lock_timeout = 200" -c "ALTER TABLE tm_t ADD COLUMN d int" > /var/tmp/tm-alt.out 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'tm_t'::regclass and not granted" | grep -qx 1; do sleep 0.1; done; echo "the change is waiting, with a deadline"
the change is waiting, with a deadline
```

The same pileup as before, built deliberately: a long reader holding the table for five seconds, a
schema change behind it with a two hundred millisecond deadline, and the poll waiting until
`pg_locks` shows the ungranted row. Now a plain reader arrives while the change is still waiting.

```console runnable
$ S=$(date +%s%N); psql -tAc "select count(*) from tm_t"; G=$(( ($(date +%s%N) - S) / 1000000 ))
500000
$ echo "the reader behind it waited ${G}ms"
the reader behind it waited 232ms
$ test $G -lt 2000 && echo "it waited for the deadline, not for the long reader"
it waited for the deadline, not for the long reader
```

Two hundred and thirty-two milliseconds, not five seconds. The reader queued behind the change,
exactly as it did in the previous lesson, and then the change hit its deadline, gave up, left the
queue, and the reader went straight through. The worst case for everyone behind a change is now
the deadline you chose rather than the length of the longest query on the system.

```console runnable
$ head -3 /var/tmp/tm-alt.out
SET
ERROR:  canceling statement due to lock timeout
$ psql -tAc "select count(*) from pg_attribute where attrelid = 'tm_t'::regclass and attname = 'd'"
0
```

The change's own output, kept in a file because it ran in the background: the `SET` tag and then
the timeout. No column was added.

## The deadline needs a retry

```console runnable
$ rm -f /var/tmp/tm-err.txt
$ A=0; until A=$(( A + 1 )); psql -q -v ON_ERROR_STOP=1 -c "SET lock_timeout = 200" -c "ALTER TABLE tm_t ADD COLUMN c int" 2>> /var/tmp/tm-err.txt; do sleep 1; done; echo "the change went through"
the change went through
$ echo "it needed $A attempts"
it needed 5 attempts
$ test $A -ge 2 && echo "more than one attempt was needed"
more than one attempt was needed
$ head -1 /var/tmp/tm-err.txt
ERROR:  canceling statement due to lock timeout
```

A deadline on its own only guarantees failure. The loop is the other half: `until` runs the
condition, and the condition here is two commands, so its exit status is psql's.
`-v ON_ERROR_STOP=1` is what makes psql exit non-zero when a statement fails, which is what the
loop tests; without it psql reports the error and still exits zero. Each attempt sets the deadline
again, because a new psql is a new session. Between attempts the loop sleeps a second, and the
standard error of every attempt is appended to one file so the reason is still there afterwards.

Five attempts, five tries at a lock the long reader held for five seconds, and the first one to
arrive after it committed went through. The number of attempts is a property of the day and not
of the script, which is why the script counts them rather than predicting them. A real migration
tool does the same thing with a longer gap and a cap on the attempts, and gives up with a message
a human can act on.

```console runnable
$ wait; psql -tA -F '|' -c "select attname from pg_attribute where attrelid = 'tm_t'::regclass and attnum > 0 order by attnum"
id
v
c
```

The column is there. Nothing in the table knows there were four failures, which is the point of a
retry: the only thing that failed was an attempt.

## Not waiting at all

```console runnable
$ (printf "BEGIN;\nselect count(*) from tm_t;\nselect pg_sleep(5);\nCOMMIT;\n" | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'tm_t'::regclass and mode = 'AccessShareLock'" | grep -qx 1; do sleep 0.1; done; echo "one more long reader"
one more long reader
$ S=$(date +%s%N); psql -c "BEGIN; LOCK TABLE tm_t IN ACCESS EXCLUSIVE MODE NOWAIT; ROLLBACK" 2>&1 | head -3; E=$(( ($(date +%s%N) - S) / 1000000 ))
BEGIN
ERROR:  could not obtain lock on relation "tm_t"
$ echo "nowait gave up after ${E}ms"
nowait gave up after 40ms
```

`NOWAIT` is the zero-patience version, and it lives on `LOCK TABLE` rather than on a setting. The
statement asks for the lock, finds it taken, and fails in the time one round trip takes:
`could not obtain lock on relation`. There is no `NOWAIT` on `ALTER TABLE`, which is why the
useful shape is `LOCK TABLE ... NOWAIT` first, inside a transaction, and the `ALTER TABLE` after
it. `SELECT ... FOR UPDATE` takes `NOWAIT` and `SKIP LOCKED` as well, for row locks rather than
table locks. [[locking]]

## statement_timeout is a different promise

```console runnable
$ wait; psql -c "SET statement_timeout = 50" -c "ALTER TABLE tm_t ALTER COLUMN id TYPE bigint" 2>&1 | head -3
SET
ERROR:  canceling statement due to statement timeout
$ psql -tAc "select format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'tm_t'::regclass and attname = 'id'"
integer
```

`statement_timeout` bounds the whole statement, waiting and working together, and that makes it a
dangerous thing to put on a migration by itself. Fifty milliseconds is not enough to rewrite five
hundred thousand rows, so the rewrite is killed in the middle and rolled back; the type is still
`integer` and all the work is thrown away. On a bigger table that is an hour of writing undone
because of a number in a config file.

The two settings answer different questions. `lock_timeout` says how long to wait for a turn.
`statement_timeout` says how long the work itself may take. A migration wants a small
`lock_timeout` and either no `statement_timeout` at all or one chosen for the size of the table.
An application connection wants the opposite: a `statement_timeout` so no query can run away with
the server.

## Take the lock first, then change things

```console runnable
$ psql -q -c "ALTER TABLE tm_t DROP COLUMN c"
$ psql -c "BEGIN; SET LOCAL lock_timeout = 200; LOCK TABLE tm_t IN ACCESS EXCLUSIVE MODE; ALTER TABLE tm_t ADD COLUMN c int; COMMIT"
BEGIN
SET
LOCK TABLE
ALTER TABLE
COMMIT
$ psql -tAc "select count(*) from pg_attribute where attrelid = 'tm_t'::regclass and attname = 'c'"
1
```

Inside one transaction, `SET LOCAL lock_timeout` applies until the transaction ends and no longer,
the `LOCK TABLE` does all the waiting under that deadline, and every statement after it already
has the lock it needs: the `ALTER TABLE` never waits at all. That is the shape to reach for when a
migration has several statements that all need the same table, because it does the waiting once
and either gets everything or nothing.

Note the mode. `ACCESS EXCLUSIVE` is what `ALTER TABLE` is going to take anyway, and asking for a
weaker mode first would mean waiting twice and upgrading in between, which is how a deadlock gets
written by accident.

## Where to put the setting

```console runnable
$ psql -tAc "show lock_timeout"
0
$ psql -q -c "ALTER ROLE learner SET lock_timeout = '3s'"
$ psql -tAc "show lock_timeout"
3s
$ psql -tA -F '|' -c "select r.rolname, s.setconfig from pg_db_role_setting s join pg_roles r on r.oid = s.setrole"
learner|{lock_timeout=3s}
$ psql -q -c "ALTER ROLE learner RESET lock_timeout"
$ psql -tAc "show lock_timeout"
0
```

Four places, in order of how long they last. `SET` lasts for the session, `SET LOCAL` for the
transaction, `ALTER ROLE ... SET` for every future session of that role, and
`ALTER DATABASE ... SET` for every future session that connects to that database. The role and
database settings live in `pg_db_role_setting`, which is the one place to look when a session has
a setting nobody in the application set.

A role-level `lock_timeout` is how a migration user gets the deadline without every script having
to remember it, and it is a much better idea than setting `lock_timeout` in the server
configuration file: there it would apply to the application's statements too, and an ordinary
`UPDATE` that waits two hundred milliseconds for a row lock would start failing. Deadlines belong
to the sessions that want them.

## Dealing with the holder instead

```console runnable
$ (printf "SET idle_in_transaction_session_timeout = 500;\nBEGIN;\nselect count(*) from tm_t;\n"; sleep 2; printf "select 1;\nCOMMIT;\n") | psql -q -tA > /var/tmp/tm-idle.out 2>&1
$ cat /var/tmp/tm-idle.out
500000
FATAL:  terminating connection due to idle-in-transaction timeout
server closed the connection unexpectedly
	This probably means the server terminated abnormally
	before or while processing the request.
connection to server was lost
```

The other half of the problem is the session that is holding the table while doing nothing, which
is almost always a transaction somebody left open. `idle_in_transaction_session_timeout` ends those
on a timer: the session reads, goes idle inside its transaction for longer than the setting allows,
and the server terminates the connection. The client finds out the next time it tries to use it,
which is the `FATAL` and the four lines after it, and every lock the transaction held was released
the moment it died.

Set on the server, that one setting removes the most common cause of a stuck migration. It is not
a substitute for a deadline on the change, because a long running query is not idle and will not
be touched by it, but between the two of them a schema change stops being a gamble.

```console runnable
$ rm -f /var/tmp/tm-err.txt /var/tmp/tm-idle.out /var/tmp/tm-alt.out
```

## The same deadline in the other engines

```console runnable
$ mysql learner -e "drop table if exists tm_m;"
$ mysql learner -e "create table tm_m (id int primary key, v varchar(20));"
$ mysql learner -e "insert into tm_m with recursive s(g) as (select 1 union all select g+1 from s where g < 1000) select g, 'v' from s;"
$ mysql learner -e "select @@lock_wait_timeout, @@innodb_lock_wait_timeout;"
@@lock_wait_timeout	@@innodb_lock_wait_timeout
31536000	50
```

MySQL has two settings with similar names and very different jobs. `innodb_lock_wait_timeout` is
fifty seconds and it is about row locks inside InnoDB. `lock_wait_timeout` is the one that covers
metadata locks, which is what a schema change waits for, and its default is thirty-one million
five hundred and thirty-six thousand seconds. That is a year, and it is the same promise
PostgreSQL makes with a zero: wait forever.

```console runnable
$ (mysql learner -e "start transaction; select count(*) from tm_m; select sleep(5); commit;" > /dev/null 2>&1) &
$ until mysql -N learner -e "select count(*) from information_schema.processlist where state = 'User sleep'" | grep -qx 1; do sleep 0.1; done; echo "a transaction is holding the table"
a transaction is holding the table
$ S=$(date +%s%N); mysql learner -e "set session lock_wait_timeout = 1; alter table tm_m add column c int, algorithm=instant;" 2>&1 | head -2; E=$(( ($(date +%s%N) - S) / 1000000 ))
ERROR 1205 (HY000) at line 1: Lock wait timeout exceeded; try restarting transaction
$ echo "mysql gave up after ${E}ms"
mysql gave up after 1015ms
$ wait; mysql learner -e "describe tm_m;"
Field	Type	Null	Key	Default	Extra
id	int	NO	PRI	NULL
v	varchar(20)	YES		NULL
$ mysql learner -e "drop table if exists tm_m;"
```

One second of patience, and the familiar refusal: `Lock wait timeout exceeded`, with the advice to
try again that is the whole retry pattern in four words. The table is unchanged. A MySQL migration
wants `set session lock_wait_timeout` at the top of the script for exactly the reason a PostgreSQL
one wants `SET lock_timeout`.

```console runnable
$ rm -f ~/lab/tm.db
$ sqlite3 ~/lab/tm.db "create table t (id integer primary key, v text); insert into t (v) select 'x' from generate_series(1,1000);"
$ ((printf "begin immediate;\ninsert into t (v) values ('w');\n"; sleep 3; printf "commit;\n") | sqlite3 ~/lab/tm.db > /dev/null 2>&1) &
$ until test -e ~/lab/tm.db-journal; do sleep 0.05; done; echo "a writer has the file"
a writer has the file
```
```console runnable
$ S=$(date +%s%N); sqlite3 -cmd ".timeout 300" ~/lab/tm.db "alter table t add column c int;" 2>&1 | head -2; E=$(( ($(date +%s%N) - S) / 1000000 ))
Error: stepping, database is locked (5)
$ echo "sqlite gave up after ${E}ms"
sqlite gave up after 311ms
```

SQLite's version is the busy timeout, set per connection, and the CLI spells it both as
`pragma busy_timeout` and as the `.timeout` dot command. Three hundred milliseconds against a
writer that holds the file for three seconds gives the same answer as a `lock_timeout` that is too
short: it waits its three hundred milliseconds and reports that the database is locked.

```console runnable
$ S=$(date +%s%N); sqlite3 -cmd ".timeout 20000" ~/lab/tm.db "alter table t add column c int;" 2>&1 | head -2; E=$(( ($(date +%s%N) - S) / 1000000 ))
$ echo "with a longer timeout it waited ${E}ms and ran"
with a longer timeout it waited 2723ms and ran
$ wait; sqlite3 ~/lab/tm.db "select count(*) from pragma_table_info('t');"
3
```

Twenty seconds of patience against the same three second writer, and the change goes through after
two and a bit. SQLite has no queue and no lock table, so a busy timeout is a retry loop built into
the driver: it keeps asking until the deadline passes. [[other-engines]]

## Putting it away

```console runnable
$ rm -f ~/lab/tm.db
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
```

The pattern to carry out of here is four lines long. Set `lock_timeout` to something small. Run
the change. If it fails with a lock timeout, wait and run it again. Cap the attempts and tell
somebody when they run out. Everything else in this lesson is a variation on it: `NOWAIT` for no
patience, `LOCK TABLE` first for several statements behind one wait, a role setting so the script
cannot forget, and `idle_in_transaction_session_timeout` so the thing it was waiting for stops
happening. The next lesson takes a change that no deadline can make safe, a rename that running
code still depends on, and splits it into steps that are each safe on their own.

```quiz
id: tm-what
question: "A statement runs with lock_timeout set to 200ms. It waits 180ms for its lock and then rewrites the table for four minutes. What happens?"
options:
  - text: It succeeds - lock_timeout bounds the waiting only, not the work
    correct: true
  - text: It is cancelled at 200ms, because the setting bounds the statement
    correct: false
  - text: It is cancelled at 200ms into the rewrite, because the clock restarts
    correct: false
  - text: It succeeds but the lock is released at 200ms
    correct: false
explain: "lock_timeout is the time a statement will spend waiting to acquire a lock. Once it has the lock the setting has nothing more to say, and the statement runs to completion however long the work takes. The setting that bounds the work is statement_timeout."
```
```quiz
id: tm-queue
question: "A long reader holds a table. A schema change with a 200ms lock_timeout queues behind it, and a plain SELECT queues behind the change. How long does that SELECT wait?"
options:
  - text: About 200ms, because the change leaves the queue when its deadline passes
    correct: true
  - text: As long as the long reader takes, because it is behind both of them
    correct: false
  - text: Nothing, because its mode is compatible with the reader at the front
    correct: false
  - text: 200ms plus the time the long reader has left
    correct: false
explain: "This is the real reason to set the deadline. The SELECT does queue behind the waiting change, but only until the change gives up: the moment it leaves the queue the SELECT is compatible with the reader at the front and runs. The worst case for everything behind a change becomes the deadline you chose."
```
```quiz
id: tm-stmt
question: "A migration sets statement_timeout to 50ms and runs a type change that has to rewrite five hundred thousand rows. What is the result?"
options:
  - text: The rewrite is killed partway through and rolled back, so the column keeps its old type and the work is lost
    correct: true
  - text: The rewrite finishes, because statement_timeout only bounds the wait for the lock
    correct: false
  - text: The column is left half converted, with some rows in the new type
    correct: false
  - text: The statement is refused before it starts, since the server estimates the duration first
    correct: false
explain: "statement_timeout covers waiting and working together, so it cancels the rewrite in the middle. The transaction rolls back and nothing is half done, which is the good news; the bad news is that an hour of rewriting on a large table is thrown away because of a setting that was meant for runaway queries."
```
```quiz
id: tm-retry
question: "A shell loop runs psql with a lock_timeout and treats a non-zero exit status as the signal to try again. What else does it need?"
options:
  - text: ON_ERROR_STOP, because without it psql reports the error and still exits zero
    correct: true
  - text: Nothing - psql exits non-zero whenever a statement fails
    correct: false
  - text: A SET statement_timeout as well, or the retry will hang
    correct: false
  - text: A separate connection per attempt, which psql cannot do
    correct: false
explain: "By default psql prints the error, carries on with the next statement and exits zero, so a loop that tests the exit status sees success and stops retrying. -v ON_ERROR_STOP=1 makes it stop at the first error and exit non-zero, which is what makes the loop work."
```
```quiz
id: tm-nowait
question: "Where does NOWAIT live, and what does it do?"
options:
  - text: On LOCK TABLE and on SELECT ... FOR UPDATE, and it fails at once rather than waiting
    correct: true
  - text: On ALTER TABLE, as an alternative to setting lock_timeout
    correct: false
  - text: On any statement, as a prefix
    correct: false
  - text: On LOCK TABLE only, and it waits for deadlock_timeout before failing
    correct: false
explain: "There is no NOWAIT on ALTER TABLE, which is why the pattern is to take the lock explicitly first. LOCK TABLE ... NOWAIT fails in one round trip with could not obtain lock on relation, and FOR UPDATE takes NOWAIT and SKIP LOCKED for row locks."
```
```quiz
id: tm-lockfirst
question: "Why would a migration write BEGIN, SET LOCAL lock_timeout, LOCK TABLE, then several ALTER TABLE statements?"
options:
  - text: So all the waiting happens once, under the deadline, and the statements behind the lock never wait at all
    correct: true
  - text: Because ALTER TABLE cannot take its own lock inside a transaction
    correct: false
  - text: Because SET LOCAL is the only form that affects ALTER TABLE
    correct: false
  - text: To release the lock between the statements and let readers in
    correct: false
explain: "Each statement would otherwise do its own waiting, and each wait is a fresh chance to form a queue. One explicit LOCK TABLE under the deadline gets the whole transaction its lock or nothing, and every statement after it already holds what it needs. Ask for the mode the changes will need, not a weaker one."
```
```quiz
id: tm-where
question: "Where should a non-zero lock_timeout be set?"
options:
  - text: On the migration session or the migration role, so ordinary application statements are unaffected
    correct: true
  - text: In postgresql.conf, so nothing in the system can ever wait too long
    correct: false
  - text: On the database, so every connection to it inherits the deadline
    correct: false
  - text: Nowhere - it can only be set per statement
    correct: false
explain: "A server-wide lock_timeout applies to the application too, and an ordinary UPDATE that waits a fifth of a second for a row lock would start failing. Put it on the session that wants it, or on the role the migrations connect as, where pg_db_role_setting records it and no script can forget it."
```
```quiz
id: tm-idle
question: "What does idle_in_transaction_session_timeout end?"
options:
  - text: A session that is sitting inside an open transaction doing nothing, releasing every lock it held
    correct: true
  - text: Any session that has been connected longer than the setting allows
    correct: false
  - text: A long running query, once it passes the limit
    correct: false
  - text: A transaction, by rolling it back and leaving the connection open
    correct: false
explain: "It only fires on a transaction that is open and idle, and it terminates the connection rather than just the transaction, so every lock goes away at once. A query that is actually running is not idle and this setting will never touch it, which is why it is a complement to a deadline on the change and not a replacement for one."
```
```quiz
id: tm-engines
question: "Which setting bounds a MySQL schema change's wait for a table, and what is its default?"
options:
  - text: lock_wait_timeout, and the default is a year
    correct: true
  - text: innodb_lock_wait_timeout, and the default is fifty seconds
    correct: false
  - text: metadata_lock_timeout, and the default is one second
    correct: false
  - text: There is none - MySQL schema changes fail immediately if the table is in use
    correct: false
explain: "innodb_lock_wait_timeout is fifty seconds and governs row locks inside InnoDB. The one that covers the metadata lock a schema change needs is lock_wait_timeout, whose default of 31536000 seconds is a year, which is the same promise as PostgreSQL's zero: wait forever. Set it per session at the top of a migration."
```
```mistakes
- mistake: "Running a migration with no lock_timeout"
  fix: "The default is zero, which means wait forever, so the change inherits the duration of the longest thing on the table and lends it to everything that arrives behind it. Set a couple of hundred milliseconds and lose the attempt instead of the afternoon."
- mistake: "Using statement_timeout as the deadline for a schema change"
  fix: "It bounds the work as well as the wait, so it cancels a rewrite in the middle and throws away everything it had written. Use lock_timeout for the wait, and pick statement_timeout, if you want one at all, from the size of the table."
- mistake: "Setting a deadline with no retry behind it"
  fix: "A deadline turns a hang into a failure, which is only an improvement if something tries again. Loop with a gap between attempts, cap the attempts, and report when the cap is reached - that last message is the one a human should act on."
- mistake: "Writing the retry loop without ON_ERROR_STOP"
  fix: "psql prints the error and exits zero by default, so the loop sees a success and stops after the first attempt. -v ON_ERROR_STOP=1 is what makes the exit status mean anything."
- mistake: "Treating every lock timeout as an incident"
  fix: "A single timeout is the design working: the change stepped aside so the application would not queue. The thing to alert on is a migration that exhausted its attempts, not one that lost a couple of them."
- mistake: "Putting lock_timeout in the server configuration file"
  fix: "Then the application has a deadline too, and ordinary statements that wait a moment for a row lock start failing in production. Deadlines belong to the sessions that want them: SET for a session, SET LOCAL for a transaction, ALTER ROLE for the migration user."
- mistake: "Holding a deadline but doing the whole migration in one transaction"
  fix: "Each lock request gets its own deadline, and the locks already taken are held while the next one waits, so a ten statement transaction can wait ten times and queue people behind it the whole way. Take the locks you need once with LOCK TABLE, or split the migration into short transactions."
- mistake: "Retrying immediately in a tight loop"
  fix: "With no gap the retries arrive while the holder is still working, so they add connections and contention without improving the odds. Sleep between attempts, and sleep longer each time if the thing you are waiting for is slow."
- mistake: "Setting innodb_lock_wait_timeout and expecting it to cover MySQL schema changes"
  fix: "That one is for row locks inside InnoDB. A schema change waits for a metadata lock, which is lock_wait_timeout, and its default is a year. Set the right one, per session, at the top of the script."
- mistake: "Expecting SQLite's busy timeout to give a fair queue"
  fix: "There is no queue: every blocked connection retries on its own until its timeout passes, so the next one in is whichever asked at the right moment. A busy timeout bounds the patience of one connection and promises nothing about order."
```

## Practice

```task
id: xt-deadline
title: "A deadline on the change"
goal: |
  Work in `/home/learner/lab/schema/timeouts/deadline`. The table
  `xt_t (id int PRIMARY KEY, v text)` holds a hundred thousand rows.

  Hold the table in a background session for six seconds with a reader, then try to add a column
  with `lock_timeout` set to two hundred milliseconds and keep what the attempt printed. Time a
  plain `select count(*)` that arrives after the attempt gave up, and record whether it was quick.
  Show that the table was left alone.

  Write four files:

  1. `settings.txt`: two lines, `name|setting|unit`, for `lock_timeout` and `statement_timeout`
     as they come out of the box.
  2. `err.txt`: two lines, what the attempt printed.
  3. `fast.txt`: one line, `t` if the reader that arrived next took less than a second, `f` if
     not.
  4. `cols.txt`: the column names of `xt_t` afterwards, one per line.
folder: /home/learner/lab/schema/timeouts/deadline
setup: |
  mkdir -p /home/learner/lab/schema/timeouts/deadline
  rm -f /home/learner/lab/schema/timeouts/deadline/*.txt
  psql -q -c "DROP TABLE IF EXISTS xt_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xt_t (id int PRIMARY KEY, v text)" 2>/dev/null
  psql -q -c "INSERT INTO xt_t SELECT g, 'v' FROM generate_series(1,100000) g" 2>/dev/null
hints:
  - "pg_settings has a row per setting with its unit, which saves guessing whether a number is seconds or milliseconds."
  - "Two -c strings run in the same session, so a SET in the first one is still in force in the second."
  - "date +%s%N before and after a command gives nanoseconds, and dividing the difference by a million gives milliseconds."
checks:
  - name: Both timeouts start at nothing
    run: cd /home/learner/lab/schema/timeouts/deadline && test -s settings.txt && cat settings.txt
    expect: |
      lock_timeout|0|ms
      statement_timeout|0|ms
  - name: The attempt gave up on the lock
    run: cd /home/learner/lab/schema/timeouts/deadline && test -s err.txt && cat err.txt
    expect: |
      SET
      ERROR:  canceling statement due to lock timeout
  - name: The reader behind it was not delayed
    run: cd /home/learner/lab/schema/timeouts/deadline && test -s fast.txt && cat fast.txt
    expect: "t"
  - name: The table is as it was
    run: cd /home/learner/lab/schema/timeouts/deadline && test -s cols.txt && cat cols.txt
    expect: |
      id
      v
solution: |
  cd /home/learner/lab/schema/timeouts/deadline
  psql -q -tA -F '|' -c "select name, setting, unit from pg_settings where name in ('lock_timeout', 'statement_timeout') order by name" > settings.txt
  (printf "BEGIN;\nselect count(*) from xt_t;\nselect pg_sleep(6);\nCOMMIT;\n" | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_locks where relation = 'xt_t'::regclass and mode = 'AccessShareLock'" | grep -qx 1; do sleep 0.1; done
  psql -c "SET lock_timeout = 200" -c "ALTER TABLE xt_t ADD COLUMN c int" > err.txt 2>&1
  S=$(date +%s%N); psql -q -tAc "select count(*) from xt_t" > /dev/null; F=$(( ($(date +%s%N) - S) / 1000000 ))
  test $F -lt 1000 && echo t > fast.txt || echo f > fast.txt
  wait
  psql -q -tA -c "select attname from pg_attribute where attrelid = 'xt_t'::regclass and attnum > 0 order by attnum" > cols.txt
  cat settings.txt err.txt fast.txt cols.txt
```
```task
id: xt-retry
title: "No patience, then some"
goal: |
  Work in `/home/learner/lab/schema/timeouts/retry`. The table
  `xt_r (id int PRIMARY KEY, v text)` holds a thousand rows.

  Hold it for five seconds with a background reader. While that reader has it, ask for the lock
  with `NOWAIT` inside a transaction and keep the refusal. Then run `ALTER TABLE xt_r ADD COLUMN
  c int` in a retry loop: a two hundred millisecond `lock_timeout` on every attempt, a second of
  sleep between them, every attempt's standard error appended to one file, and the loop ending
  when the statement succeeds. Count the attempts.

  Write four files:

  1. `nowait.txt`: two lines, what the NOWAIT attempt printed.
  2. `err.txt`: one line, the reason the first retry failed.
  3. `tries.txt`: one line, `t` if it took more than one attempt, `f` if not.
  4. `cols.txt`: the column names of `xt_r` afterwards, one per line.
folder: /home/learner/lab/schema/timeouts/retry
setup: |
  mkdir -p /home/learner/lab/schema/timeouts/retry
  rm -f /home/learner/lab/schema/timeouts/retry/*.txt
  psql -q -c "DROP TABLE IF EXISTS xt_r CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xt_r (id int PRIMARY KEY, v text)" 2>/dev/null
  psql -q -c "INSERT INTO xt_r SELECT g, 'v' FROM generate_series(1,1000) g" 2>/dev/null
hints:
  - "There is no NOWAIT on ALTER TABLE, so the lock has to be asked for explicitly inside a transaction."
  - "until takes a list as its condition, and the exit status of the list is the status of its last command."
  - "psql needs ON_ERROR_STOP before its exit status says anything about whether the statement worked."
checks:
  - name: Asking without waiting is refused at once
    run: cd /home/learner/lab/schema/timeouts/retry && test -s nowait.txt && cat nowait.txt
    expect: |
      BEGIN
      ERROR:  could not obtain lock on relation "xt_r"
  - name: The first attempt lost the lock, not the work
    run: cd /home/learner/lab/schema/timeouts/retry && test -s err.txt && cat err.txt
    expect: 'ERROR:  canceling statement due to lock timeout'
  - name: It took more than one go
    run: cd /home/learner/lab/schema/timeouts/retry && test -s tries.txt && cat tries.txt
    expect: "t"
  - name: The column is there in the end
    run: cd /home/learner/lab/schema/timeouts/retry && test -s cols.txt && cat cols.txt
    expect: |
      id
      v
      c
solution: |
  cd /home/learner/lab/schema/timeouts/retry
  (printf "BEGIN;\nselect count(*) from xt_r;\nselect pg_sleep(5);\nCOMMIT;\n" | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_locks where relation = 'xt_r'::regclass and mode = 'AccessShareLock'" | grep -qx 1; do sleep 0.1; done
  psql -c "BEGIN; LOCK TABLE xt_r IN ACCESS EXCLUSIVE MODE NOWAIT; ROLLBACK" > nowait.txt 2>&1
  A=0; until A=$(( A + 1 )); psql -q -v ON_ERROR_STOP=1 -c "SET lock_timeout = 200" -c "ALTER TABLE xt_r ADD COLUMN c int" 2>> err.txt; do sleep 1; done
  test $A -gt 1 && echo t > tries.txt || echo f > tries.txt
  wait
  head -1 err.txt > first.txt && mv first.txt err.txt
  psql -q -tA -c "select attname from pg_attribute where attrelid = 'xt_r'::regclass and attnum > 0 order by attnum" > cols.txt
  cat nowait.txt err.txt tries.txt cols.txt
```
```task
id: xt-work
title: "The timeout that kills the work"
goal: |
  Work in `/home/learner/lab/schema/timeouts/work`. The table
  `xt_w (id int PRIMARY KEY, v text)` holds five hundred thousand rows and nobody else is
  touching it.

  Ask for `id` to become `bigint` with `statement_timeout` set to fifty milliseconds and keep what
  the attempt printed, then read the column's type. Run the same change with no timeout and read
  the type again. Finally, open a transaction with
  `idle_in_transaction_session_timeout` set to five hundred milliseconds, read the table, leave it
  idle for two seconds, and keep the line the server sent when it gave up on you.

  Write four files:

  1. `killed.txt`: two lines, what the first attempt printed.
  2. `type.txt`: one line, the type of `id` after it.
  3. `then.txt`: one line, the type of `id` after the second attempt.
  4. `fatal.txt`: one line, the FATAL the idle session got.
folder: /home/learner/lab/schema/timeouts/work
setup: |
  mkdir -p /home/learner/lab/schema/timeouts/work
  rm -f /home/learner/lab/schema/timeouts/work/*.txt /home/learner/lab/schema/timeouts/work/*.out
  psql -q -c "DROP TABLE IF EXISTS xt_w CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xt_w (id int PRIMARY KEY, v text)" 2>/dev/null
  psql -q -c "INSERT INTO xt_w SELECT g, 'v' FROM generate_series(1,500000) g" 2>/dev/null
hints:
  - "format_type of atttypid and atttypmod is how a column's type comes out of the catalog as the name you would write."
  - "A statement cancelled partway through a rewrite rolls back, so look at the type rather than at the file."
  - "printf can send a few statements into psql and then a sleep can keep the session idle before the last one."
checks:
  - name: The rewrite was cancelled, not the wait
    run: cd /home/learner/lab/schema/timeouts/work && test -s killed.txt && cat killed.txt
    expect: |
      SET
      ERROR:  canceling statement due to statement timeout
  - name: The type did not change
    run: cd /home/learner/lab/schema/timeouts/work && test -s type.txt && cat type.txt
    expect: "integer"
  - name: Without the timeout it went through
    run: cd /home/learner/lab/schema/timeouts/work && test -s then.txt && cat then.txt
    expect: "bigint"
  - name: An idle transaction is ended by the server
    run: cd /home/learner/lab/schema/timeouts/work && test -s fatal.txt && cat fatal.txt
    expect: 'FATAL:  terminating connection due to idle-in-transaction timeout'
solution: |
  cd /home/learner/lab/schema/timeouts/work
  psql -c "SET statement_timeout = 50" -c "ALTER TABLE xt_w ALTER COLUMN id TYPE bigint" > killed.txt 2>&1
  psql -q -tAc "select format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'xt_w'::regclass and attname = 'id'" > type.txt
  psql -q -c "ALTER TABLE xt_w ALTER COLUMN id TYPE bigint"
  psql -q -tAc "select format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'xt_w'::regclass and attname = 'id'" > then.txt
  (printf "SET idle_in_transaction_session_timeout = 500;\nBEGIN;\nselect count(*) from xt_w;\n"; sleep 2; printf "select 1;\nCOMMIT;\n") | psql -q -tA > idle.out 2>&1
  grep '^FATAL' idle.out > fatal.txt
  rm -f idle.out
  cat killed.txt type.txt then.txt fatal.txt
```
