---
id: the-locks-a-change-takes
title: "The locks a change takes"
summary: "An ALTER TABLE takes a lock before it changes anything, and the lock is what the application feels: a statement that runs in eleven milliseconds can still stop the site for a minute, because everything that arrived while it waited is waiting too."
minutes: 50
objectives:
  - Read the lock a statement holds out of pg_locks while it is still holding it
  - Name the mode every common form of ALTER TABLE takes
  - Say which relations one statement locks, not just which table
  - Watch a schema change stop a plain SELECT until its transaction ends
  - See a queue of readers pile up behind a change that is itself waiting
  - Find the blocker and the blocked with pg_blocking_pids
  - Clear a queue by cancelling the waiting statement
  - Build an index without taking the table away from writers
  - Say how SQLite and MySQL make the same requests wait
sources:
  - title: "PostgreSQL explicit locking"
    url: https://www.postgresql.org/docs/18/explicit-locking.html
  - title: "PostgreSQL pg_locks"
    url: https://www.postgresql.org/docs/18/view-pg-locks.html
resources:
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
    kind: reference
  - title: "PostgreSQL monitoring functions"
    url: https://www.postgresql.org/docs/18/functions-info.html
    kind: reference
  - title: "MySQL metadata locking"
    url: https://dev.mysql.com/doc/refman/8.4/en/metadata-locking.html
    kind: reference
---

Every `ALTER TABLE` takes a lock on the table before it touches anything, holds it until the
transaction ends, and releases it in one go. The work the statement does is one cost and the lock
is another, and they are not the same size at all. The change that adds a column to a table of two
hundred thousand rows finishes in a few milliseconds, which sounds harmless, and it is harmless
right up to the moment it has to wait for someone else: then it sits in the queue, every statement
that arrives after it sits behind it, and a millisecond of work turns into a minute of outage with
nothing in the log to explain it.

So the useful question about a schema change is not how long it runs. It is which lock it takes,
what that lock conflicts with, and who else is holding something on the table right now. All three
are readable. `pg_locks` is a view over the lock manager's shared memory with one row per lock
held or awaited, `pg_stat_activity` says what each session is doing and what it is waiting for,
and `pg_blocking_pids` turns the pair of them into a graph. This lesson reads the mode out of
`pg_locks` for every form of the statement you are likely to write, watches one of them stop a
plain `SELECT`, watches a queue build up behind a change that is itself stuck, and then takes the
queue apart again. [[locking]] has the full conflict matrix and the explicit `LOCK` statement;
what follows is the part of it a migration walks through.

## A table, and a way to read a lock while it is held

```console runnable
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
$ psql -q -c "CREATE TABLE lk_t (id int PRIMARY KEY, v text)" -c "CREATE TABLE lk_p (id int PRIMARY KEY)"
$ psql -q -c "INSERT INTO lk_t SELECT g, 'v' || g FROM generate_series(1,200000) g" -c "INSERT INTO lk_p SELECT g FROM generate_series(1,200000) g"
$ psql -tA -F '|' -c "select count(*), pg_size_pretty(pg_relation_size('lk_t')) from lk_t"
200000|8648 kB
```

The reset drops the whole `public` schema and makes it again, which is the quickest way to start
from nothing. `lk_t` is the table every statement below changes: two hundred thousand rows, a
primary key index, and eight and a half megabytes on disk. `lk_p` is a second table with the same
keys in it, there only so that the foreign key forms further down have a parent to point at.

Reading a lock is awkward for the obvious reason: by the time the statement has finished, the
transaction has ended and the lock is gone. The way around it is one `psql -c` string holding
several statements separated by semicolons. psql sends the whole string as one implicit
transaction, so `BEGIN`, the change, a select from `pg_locks`, and `ROLLBACK` all run in one
session with the lock still held when the select reads it, and the `ROLLBACK` puts the table back
the way it was. `-q` stops psql printing a command tag for each statement, so what comes out is
only the rows the select returned. Four columns matter in that view: `locktype` (what kind of
thing is locked), `relation` (the table, as an oid), `mode` (the lock mode), and `granted` (true
if the session has it, false if it is still waiting for it).

## Every form, and the lock it takes

```console runnable
$ psql -q -tA -c "BEGIN; ALTER TABLE lk_t ADD COLUMN c1 int; SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation'; ROLLBACK"
AccessExclusiveLock
$ psql -q -tA -c "BEGIN; ALTER TABLE lk_t DROP COLUMN v; SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
AccessExclusiveLock
```

`AccessExclusiveLock` is the strongest of the eight modes and it conflicts with all of them,
including the `AccessShareLock` that a plain `SELECT` takes. While a session holds it, nobody else
can read the table, write it, analyze it, or index it. This is the mode most of `ALTER TABLE`
takes, which is why the rest of this lesson is about how long it is held and who is behind it
rather than about avoiding it.

```console runnable
$ psql -q -tA -c "BEGIN; ALTER TABLE lk_t ALTER COLUMN v TYPE varchar(50); SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
AccessExclusiveLock
ShareLock
```

Two rows, one table. A type change that rewrites the table also builds its indexes again, and an
index build takes `ShareLock` on the table it reads; the session ends up holding both modes at
once on `lk_t`. Two rows in `pg_locks` for one relation is normal and means exactly that: two
separate lock requests, both granted. [[indexes]]

```console runnable
$ psql -q -tA -c "BEGIN; ALTER TABLE lk_t ALTER COLUMN v SET NOT NULL; SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
AccessExclusiveLock
$ psql -q -tA -c "BEGIN; ALTER TABLE lk_t RENAME COLUMN v TO w; SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
AccessExclusiveLock
$ psql -q -tA -c "BEGIN; ALTER TABLE lk_t ALTER COLUMN v SET DEFAULT 'x'; SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
AccessExclusiveLock
$ psql -q -tA -c "BEGIN; TRUNCATE lk_t; SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
AccessExclusiveLock
ShareLock
```

`SET NOT NULL` reads every row to check the promise and takes the strongest lock while it does.
`RENAME COLUMN` and `SET DEFAULT` change a single catalog row, do no work at all on the heap, and
take exactly the same lock: the lock follows the kind of statement, not the amount of work. And
`TRUNCATE`, which throws away the table's files and its indexes' files, holds the same two modes
as the rewrite did.

```console runnable
$ psql -q -tA -c "BEGIN; ALTER TABLE lk_t ADD CONSTRAINT lk_fk FOREIGN KEY (id) REFERENCES lk_p(id); SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
AccessShareLock
ShareRowExclusiveLock
$ psql -q -tA -c "BEGIN; ALTER TABLE lk_t ADD CONSTRAINT lk_fk FOREIGN KEY (id) REFERENCES lk_p(id) NOT VALID; SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
AccessShareLock
ShareRowExclusiveLock
```

Here is the exception worth remembering. `ADD CONSTRAINT ... FOREIGN KEY` takes
`ShareRowExclusiveLock`, which conflicts with writes and with other DDL but not with
`AccessShareLock`: readers keep reading the whole time. The `AccessShareLock` in the second row is
the scan the statement runs over the existing rows to prove they all have parents. Adding it
`NOT VALID` skips that scan but takes the same two modes, so on a busy table the win from
`NOT VALID` is in the duration, not in the strength. This filter only asks about `lk_t`; the
parent table is locked as well, and in the same mode, which is why adding a foreign key to a hot
parent blocks writes on a table the statement does not name. [[constraints]]

```console runnable
$ psql -q -tA -c "BEGIN; ALTER TABLE lk_t ADD CONSTRAINT lk_chk CHECK (v IS NOT NULL) NOT VALID; SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
AccessExclusiveLock
$ psql -q -c "ALTER TABLE lk_t ADD CONSTRAINT lk_chk CHECK (v IS NOT NULL) NOT VALID"
$ psql -q -tA -c "BEGIN; ALTER TABLE lk_t VALIDATE CONSTRAINT lk_chk; SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
ShareUpdateExclusiveLock
```

Adding a check constraint takes the strongest lock even as `NOT VALID`, because it is a catalog
change on the table. Validating it afterwards is the cheap half: `VALIDATE CONSTRAINT` scans every
row under `ShareUpdateExclusiveLock`, which conflicts only with other DDL, with `VACUUM`, and with
itself. Readers and writers go straight past a validation, which is the whole reason the two-step
exists.

```console runnable
$ psql -q -tA -c "BEGIN; ALTER TABLE lk_t ALTER COLUMN v SET STATISTICS 500; SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
ShareUpdateExclusiveLock
$ psql -q -tA -c "BEGIN; ALTER TABLE lk_t SET (fillfactor = 70); SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
ShareUpdateExclusiveLock
$ psql -q -tA -c "BEGIN; CREATE INDEX lk_v ON lk_t (v); SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
ShareLock
$ psql -q -tA -c "BEGIN; ANALYZE lk_t; SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
ShareUpdateExclusiveLock
```

Three more statements that settle for `ShareUpdateExclusiveLock`: changing a column's statistics
target, setting a storage parameter on the table, and `ANALYZE`. `CREATE INDEX` sits between the
two extremes with `ShareLock`, which lets readers in and keeps writers out for as long as the
build takes. [[mvcc-and-vacuum]] has `VACUUM`, which takes the same mode as `ANALYZE` here.

```console runnable
$ psql -q -tA -c "BEGIN; SELECT count(*) FROM lk_t; SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
200000
AccessShareLock
$ psql -q -tA -c "BEGIN; UPDATE lk_t SET v = v WHERE id = 1; SELECT mode FROM pg_locks WHERE relation = 'lk_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK"
RowExclusiveLock
```

And the two modes ordinary traffic takes: a `SELECT` holds `AccessShareLock`, which conflicts with
nothing but `AccessExclusiveLock`, and an `UPDATE` holds `RowExclusiveLock` on the table, which
conflicts with `ShareLock` and everything above it. The row it changed is locked too, but not
here: a row lock lives in the row itself rather than in this view.

```console runnable
$ psql -tA -F '|' -c "select locktype, mode, granted from pg_locks where pid = pg_backend_pid() order by locktype, mode"
relation|AccessShareLock|t
virtualxid|ExclusiveLock|t
```

A session's own locks, read from the session itself. The `relation` row is `pg_locks`: reading the
view takes a read lock on the view. The `virtualxid` row is the interesting one. Every transaction
holds an exclusive lock on its own virtual transaction id, held by nobody else and wanted by
nobody else most of the time, and it is how a session that needs to wait for this transaction to
finish does the waiting: it asks for a share of this lock and blocks until the transaction ends.

## Which relations a change locks, not just which table

```console runnable
$ psql -q -c "CREATE TABLE lk3_t (id int PRIMARY KEY, v text)"
$ psql -q -c "INSERT INTO lk3_t SELECT g, 'v' || g FROM generate_series(1,1000) g"
$ psql -q -tA -F '|' -c "BEGIN; ALTER TABLE lk3_t ADD COLUMN c int; SELECT c.relname, c.relkind, l.mode FROM pg_locks l JOIN pg_class c ON c.oid = l.relation WHERE l.pid = pg_backend_pid() AND c.relnamespace = 'public'::regnamespace ORDER BY 1, 3; ROLLBACK"
lk3_t|r|AccessExclusiveLock
$ psql -q -tA -F '|' -c "BEGIN; ALTER TABLE lk3_t ALTER COLUMN v TYPE varchar(20); SELECT c.relname, c.relkind, l.mode FROM pg_locks l JOIN pg_class c ON c.oid = l.relation WHERE l.pid = pg_backend_pid() AND c.relnamespace = 'public'::regnamespace ORDER BY 1, 3; ROLLBACK"
lk3_t|r|AccessExclusiveLock
lk3_t|r|ShareLock
lk3_t_pkey|i|AccessExclusiveLock
```

Joining `pg_locks` to `pg_class` turns the oids into names and the `relnamespace` filter keeps the
catalog tables the statement touched out of the list. `relkind` says what each one is: `r` for an
ordinary table, `i` for an index. `ADD COLUMN` locks the table and nothing else. The type change
locks the table in two modes and takes `AccessExclusiveLock` on the primary key index as well,
because it is about to rebuild it. A statement that locks a table locks its indexes, its TOAST
table, and any sequence it owns, and the ones outside `public` are the rows this filter dropped.
[[the-catalogs]]

## A change that stops a plain select

```console runnable
$ (printf "BEGIN;\nALTER TABLE lk_t ADD COLUMN c int;\nselect pg_sleep(4);\nCOMMIT;\n" | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'lk_t'::regclass and mode = 'AccessExclusiveLock'" | grep -qx 1; do sleep 0.1; done; echo "the schema change has the table"
the schema change has the table
$ S=$(date +%s%N); psql -tAc "select count(*) from lk_t"; E=$(( ($(date +%s%N) - S) / 1000000 ))
200000
$ echo "the select waited ${E}ms"
the select waited 4021ms
$ test $E -gt 1000 && echo "it waited for the whole transaction"
it waited for the whole transaction
$ wait; psql -tA -F '|' -c "select attname from pg_attribute where attrelid = 'lk_t'::regclass and attnum > 0 order by attnum"
id
v
c
```

The first line starts a second session in the background. `printf` feeds it four lines: `BEGIN`,
the `ALTER TABLE`, a four second `pg_sleep`, and `COMMIT`. The change itself finishes in about a
millisecond and the transaction then sits there for four seconds holding `AccessExclusiveLock`,
which is a fair model of a migration tool that runs several statements in one transaction, or of a
human who typed `BEGIN` and then went to read the next line of the runbook.

The second line is a poll rather than a sleep: it asks `pg_locks` for the lock and keeps asking
every tenth of a second until it is there. Waiting for the state you need is always better than
sleeping for a guessed interval, because the guess is wrong on a loaded machine. `grep -qx 1`
matches a line that is exactly `1`, so the loop ends the moment the count says the lock exists.

Then a plain `select count(*)`, the most harmless statement in the file, takes four seconds. It
was not reading anything expensive and it was not competing for CPU. It was waiting for a lock
that a finished statement was still holding, because a lock is held until the transaction ends and
not until the statement does. That is the single most expensive fact in this lesson: an
`ALTER TABLE` inside a long transaction keeps the table shut for the whole transaction.

## The queue behind a change that is waiting

```console runnable
$ (printf "BEGIN;\nselect count(*) from lk_t;\nselect pg_sleep(5);\nCOMMIT;\n" | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'lk_t'::regclass and mode = 'AccessShareLock'" | grep -qx 1; do sleep 0.1; done; echo "a reader has the table"
a reader has the table
$ (psql -q -c "ALTER TABLE lk_t ADD COLUMN d int" > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'lk_t'::regclass and not granted" | grep -qx 1; do sleep 0.1; done; echo "the schema change is waiting"
the schema change is waiting
$ (psql -q -tAc "select count(*) from lk_t" > /var/tmp/lk-sel.out 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'lk_t'::regclass and not granted" | grep -qx 2; do sleep 0.1; done; echo "and so is a reader that arrived after it"
and so is a reader that arrived after it
```

Now the same three parts in the opposite order. A long reader goes first and holds
`AccessShareLock` for five seconds. A schema change arrives second and has to wait for it. A
second plain reader arrives third, and here is the part that surprises people: it waits too.

```console runnable
$ psql -tA -F '|' -c "select mode, granted from pg_locks where relation = 'lk_t'::regclass and locktype = 'relation' order by granted desc, mode"
AccessShareLock|t
AccessExclusiveLock|f
AccessShareLock|f
$ psql -tA -F '|' -c "select wait_event_type, wait_event, count(*) from pg_stat_activity where wait_event_type = 'Lock' group by 1, 2"
Lock|relation|2
$ psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0"
2
```

Three rows for one table. The granted `AccessShareLock` is the long reader. The ungranted
`AccessExclusiveLock` is the schema change. The ungranted `AccessShareLock` is the second reader,
whose mode is perfectly compatible with the first reader's and which is stuck anyway, because a
new request does not jump the queue: it waits behind the oldest waiter. One statement that cannot
get its lock is therefore enough to stop every read on the table, and the thing people remember
afterwards is that reads stopped while nothing was holding a strong lock.

`pg_stat_activity` tells the same story from the session's side: `wait_event_type` is `Lock` and
`wait_event` is `relation` for both waiters, and `pg_blocking_pids` returns a non-empty array for
exactly those two. A monitoring query that counts sessions with a non-empty `pg_blocking_pids` is
the cheapest lock alarm there is. [[monitoring]]

```console runnable
$ wait; cat /var/tmp/lk-sel.out
200000
$ psql -tA -F '|' -c "select attname from pg_attribute where attrelid = 'lk_t'::regclass and attnum > 0 order by attnum"
id
v
c
d
```

Nothing had to be fixed here. The long reader committed, the change took its lock and added its
column, the queued reader went through behind it, and the column list proves the change landed.
Five seconds of stopped reads for a statement that needed a millisecond.

## Taking the queue apart

```console runnable
$ (printf "BEGIN;\nselect count(*) from lk3_t;\nselect pg_sleep(8);\nCOMMIT;\n" | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'lk3_t'::regclass and mode = 'AccessShareLock'" | grep -qx 1; do sleep 0.1; done; echo "a long reader has the table"
a long reader has the table
$ (psql -c "ALTER TABLE lk3_t ADD COLUMN d int" > /var/tmp/lk3-alt.out 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'lk3_t'::regclass and not granted" | grep -qx 1; do sleep 0.1; done; echo "the schema change is waiting"
the schema change is waiting
$ (psql -q -tAc "select count(*) from lk3_t" > /var/tmp/lk3-sel.out 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'lk3_t'::regclass and not granted" | grep -qx 2; do sleep 0.1; done; echo "and a reader is waiting behind it"
and a reader is waiting behind it
```

The same pileup again, this time on a small table and with the schema change's output kept in a
file so we can read what happens to it. Before clearing it, name the edges of the graph.

```console runnable
$ psql -tA -F '|' -c "select left(b.query, 28) as blocker, left(a.query, 28) as waiting from pg_stat_activity a join pg_stat_activity b on b.pid = any (pg_blocking_pids(a.pid)) where cardinality(pg_blocking_pids(a.pid)) > 0 order by 1, 2"
ALTER TABLE lk3_t ADD COLUMN|select count(*) from lk3_t
select pg_sleep(8);|ALTER TABLE lk3_t ADD COLUMN
```

`pg_blocking_pids(pid)` returns an array of the pids blocking that session, so joining
`pg_stat_activity` to itself on `b.pid = any (pg_blocking_pids(a.pid))` gives one row per edge:
who is waiting, and on whom. `left(query, 28)` trims the statement text to keep the output narrow.
Read it bottom up: the long reader's `pg_sleep` blocks the `ALTER TABLE`, and the `ALTER TABLE`
blocks the `select count(*)` that arrived after it. Note which one is the villain. The change is
both a victim and a cause, and it is the one worth removing.

```console runnable
$ S=$(date +%s%N); psql -tAc "select pg_cancel_backend(pid) from pg_stat_activity where wait_event_type = 'Lock' and query like 'ALTER TABLE%'"; until test -s /var/tmp/lk3-sel.out; do sleep 0.1; done; E=$(( ($(date +%s%N) - S) / 1000000 ))
t
$ cat /var/tmp/lk3-sel.out
1000
$ echo "the queued reader finished ${E}ms after the cancel"
the queued reader finished 113ms after the cancel
$ test $E -lt 3000 && echo "it did not wait for the long reader to end"
it did not wait for the long reader to end
$ cat /var/tmp/lk3-alt.out
ERROR:  canceling statement due to user request
```

`pg_cancel_backend` cancels the statement a session is running and leaves the connection open;
the session gets `ERROR:  canceling statement due to user request`, which is what the file holds.
The filter picks the session that is waiting on a lock and running a statement that starts with
`ALTER TABLE`, which is as close as this view gets to saying the waiting migration. The moment it
is cancelled the queued reader runs, in about a tenth of a second, while the long reader is still
holding its lock for another three or four: the readers were never blocked by each other, only by
the waiter between them.

`pg_terminate_backend` is the heavier version and closes the connection instead of cancelling the
statement. For a stuck schema change, cancel the waiter rather than killing the holder: the holder
is usually a legitimate query, and the waiter is the one making a one millisecond change into an
outage. The next lesson sets `lock_timeout` so that the waiter gives up on its own and nobody has
to go looking for it.

```console runnable
$ wait; psql -tA -F '|' -c "select attname from pg_attribute where attrelid = 'lk3_t'::regclass and attnum > 0 order by attnum"
id
v
$ psql -tAc "select count(*) from pg_locks where relation = 'lk3_t'::regclass"
0
```

The column list has `id` and `v` and no `d`: a cancelled statement changes nothing, exactly like a
rolled back one. And once every session has finished, `pg_locks` has no row for the table at all,
which is what the view looks like for a table nobody is touching.

## The index build that does not take the table

```console runnable
$ psql -q -c "CREATE INDEX CONCURRENTLY lk_ci ON lk_t (v)" &
$ psql -c "INSERT INTO lk_t (id, v) VALUES (999999, 'during')"
INSERT 0 1
$ wait; psql -tA -F '|' -c "select indexname from pg_indexes where tablename = 'lk_t' order by indexname"
lk_ci
lk_t_pkey
$ psql -tAc "select indisvalid from pg_index where indexrelid = 'lk_ci'::regclass"
t
```

`CREATE INDEX CONCURRENTLY` takes `ShareUpdateExclusiveLock`, the weak mode from the validation
list above, and the `INSERT` that runs while it is building goes straight through. It cannot be
measured the way everything else in this lesson was measured, because it refuses to run inside a
transaction block at all: it does two passes over the table with a wait in between, and it has to
commit between them. The price for the weak lock is that it takes longer, it can fail and leave an
invalid index behind, and `indisvalid` is how you check that this one did not. [[indexes]]

## SQLite locks the file, not the table

```console runnable
$ rm -f ~/lab/lk4.db
$ sqlite3 ~/lab/lk4.db "create table t (id integer primary key, v text); insert into t (v) select 'x' from generate_series(1,1000);"
$ sqlite3 ~/lab/lk4.db "pragma journal_mode; pragma busy_timeout;"
delete
0
```

SQLite has no lock table to read because it has nothing as fine-grained as a table lock. The
journal mode is `delete`, the default rollback journal, and `busy_timeout` is zero milliseconds,
which means a connection that finds the database locked gives up at once instead of waiting.

```console runnable
$ ((printf "begin immediate;\ninsert into t (v) values ('w');\n"; sleep 3; printf "commit;\n") | sqlite3 ~/lab/lk4.db > /dev/null 2>&1) &
$ until test -e ~/lab/lk4.db-journal; do sleep 0.05; done; echo "a write transaction is open on the file"
a write transaction is open on the file
$ sqlite3 ~/lab/lk4.db "alter table t add column c int;" 2>&1 | head -2
Error: stepping, database is locked (5)
```

The background job is a held write transaction, built out of a pipe: `printf` sends
`begin immediate` and an insert, then `sleep 3` keeps the pipe open with nothing on it, and the
CLI sits waiting for more input with the transaction still open. While it does, a `-journal` file
exists beside the database, which is what the poll waits for. The schema change on the other
connection is refused on the spot, and the error is about the whole database rather than about the
table: in a rollback-journal database there is one writer at a time for the entire file.

```console runnable
$ S=$(date +%s%N); sqlite3 ~/lab/lk4.db "pragma busy_timeout=20000; alter table t add column c int;" 2>&1 | head -2; E=$(( ($(date +%s%N) - S) / 1000000 ))
20000
$ echo "the change waited ${E}ms and then ran"
the change waited 3013ms and then ran
$ test $E -gt 500 && echo "it waited for the writer to commit"
it waited for the writer to commit
$ wait; sqlite3 ~/lab/lk4.db "select count(*) from t; select count(*) from pragma_table_info('t');"
1001
3
$ rm -f ~/lab/lk4.db
```

Give the same connection a busy timeout and the same statement waits instead of failing. The
`20000` in the output is the pragma echoing the value it set. Three seconds later the writer
commits, the schema change gets its lock, adds the column, and the table ends up with the writer's
row and the new column both. A busy timeout is the closest SQLite comes to a lock queue, and it is
not a queue: every waiter retries on its own, so the one that gets in next is whichever one happens
to ask at the right moment.

## MySQL waits for a metadata lock

```console runnable
$ mysql learner -e "drop table if exists lk3_m;"
$ mysql learner -e "create table lk3_m (id int primary key, v varchar(20));"
$ mysql learner -e "insert into lk3_m with recursive s(g) as (select 1 union all select g+1 from s where g < 1000) select g, 'v' from s;"
```
```console runnable
$ mysql learner -e "select count(*) from performance_schema.metadata_locks where object_name = 'lk3_m';"
count(*)
0
$ mysql learner -e "select @@performance_schema;"
@@performance_schema
0
$ mysql learner -e "select count(*) from performance_schema.setup_instruments;"
count(*)
0
```

MySQL's answer to `pg_locks` is `performance_schema.metadata_locks`, and in this build it is
empty: the performance schema is compiled in and switched off, so every table in it has no rows
at all. What is left is `information_schema.processlist`, which is always there and tells you what
each thread is doing and what state it is in.

```console runnable
$ (mysql learner -e "start transaction; select count(*) from lk3_m; select sleep(5); commit;" > /dev/null 2>&1) &
$ until mysql -N learner -e "select count(*) from information_schema.processlist where state = 'User sleep'" | grep -qx 1; do sleep 0.1; done; echo "a transaction has read the table and is still open"
a transaction has read the table and is still open
$ (mysql learner -e "alter table lk3_m add column c int, algorithm=instant;" > /var/tmp/lk3-my.out 2>&1) &
$ until mysql -N learner -e "select count(*) from information_schema.processlist where state = 'Waiting for table metadata lock'" | grep -qx 1; do sleep 0.1; done; echo "the instant change is waiting for a metadata lock"
the instant change is waiting for a metadata lock
```
```console runnable
$ mysql learner -e "select state, left(info, 30) as statement from information_schema.processlist where state = 'Waiting for table metadata lock';"
state	statement
Waiting for table metadata lock	alter table lk3_m add column c
```

`Waiting for table metadata lock` is the state every MySQL DBA learns to read. A transaction that
has so much as read the table holds a metadata lock on it until it commits, and the schema change
waits for that, however cheap the change is: this one is `ALGORITHM=INSTANT`, the form that only
writes a catalog row, and it still sits in the queue. Instant means instant once it has the lock.

```console runnable
$ wait; cat /var/tmp/lk3-my.out
$ mysql learner -e "describe lk3_m;"
Field	Type	Null	Key	Default	Extra
id	int	NO	PRI	NULL
v	varchar(20)	YES		NULL
c	int	YES		NULL
$ mysql learner -e "drop table if exists lk3_m;"
```

When the transaction commits, the waiting statement goes through with no output at all, and the
column is there. The shape of the problem is the same in both engines and so is the fix: find the
transaction that is holding the table, and stop starting schema changes behind it.
[[other-engines]]

## Putting it away

```console runnable
$ rm -f /var/tmp/lk-sel.out /var/tmp/lk3-alt.out /var/tmp/lk3-sel.out /var/tmp/lk3-my.out
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
```

Two numbers to carry out of this lesson. The first is that a lock is held until the transaction
ends, so the cost of a schema change is the length of the transaction it is in and not the length
of the statement. The second is that a statement waiting for a lock blocks everything that arrives
after it, so the damage a change does is measured from the moment it starts waiting, not from the
moment it starts working. [[migrations]] builds the habits that follow from those two facts, and
the next lesson gives the waiting change a deadline of its own.

```quiz
id: lk-held
question: "An ALTER TABLE ADD COLUMN runs in three milliseconds inside a transaction that then does other work for a minute. How long is the table unreadable?"
options:
  - text: A minute, because the lock is held until the transaction ends
    correct: true
  - text: Three milliseconds, because the lock is released when the statement finishes
    correct: false
  - text: It is never unreadable, because adding a column does not touch the rows
    correct: false
  - text: Until the next checkpoint writes the catalog change out
    correct: false
explain: "Locks are released at the end of the transaction, not at the end of the statement. A cheap schema change inside a long transaction keeps AccessExclusiveLock for the whole transaction, and nothing else can read the table for that long."
```
```quiz
id: lk-queue
question: "A long SELECT holds the table. An ALTER TABLE arrives and waits. A second plain SELECT arrives after that. What happens to the second SELECT?"
options:
  - text: It waits, because new requests queue behind the oldest waiter rather than jumping it
    correct: true
  - text: It runs, because its mode is compatible with the lock the first SELECT holds
    correct: false
  - text: It runs, because readers never wait in PostgreSQL
    correct: false
  - text: It fails with a lock error rather than waiting
    correct: false
explain: "The two readers are perfectly compatible with each other, and it makes no difference: the waiting ALTER TABLE is ahead of the second reader in the queue, so the reader waits for it. One statement that cannot get its lock is enough to stop all reads on the table."
```
```quiz
id: lk-fk
question: "Which of these takes a lock that still lets plain SELECTs through?"
options:
  - text: ALTER TABLE ... ADD CONSTRAINT ... FOREIGN KEY, which takes ShareRowExclusiveLock
    correct: true
  - text: ALTER TABLE ... RENAME COLUMN, because it only changes a name
    correct: false
  - text: ALTER TABLE ... ALTER COLUMN ... SET DEFAULT, because it writes one catalog row
    correct: false
  - text: TRUNCATE, because it does not read any row
    correct: false
explain: "Adding a foreign key takes ShareRowExclusiveLock, which conflicts with writes and other DDL but not with the AccessShareLock a reader holds. The other three take AccessExclusiveLock, which conflicts with everything, however little work they do."
```
```quiz
id: lk-validate
question: "ALTER TABLE t VALIDATE CONSTRAINT c scans every row. What does it hold while it scans?"
options:
  - text: ShareUpdateExclusiveLock, which readers and writers walk straight past
    correct: true
  - text: AccessExclusiveLock, like the statement that added the constraint
    correct: false
  - text: ShareLock, so readers continue and writers wait
    correct: false
  - text: No table lock at all, since it changes one catalog row at the end
    correct: false
explain: "Validation is the half of the two-step that is cheap to hold: ShareUpdateExclusiveLock conflicts with other DDL, with VACUUM and with itself, and with nothing an application does. That is why the expensive scan is moved into it."
```
```quiz
id: lk-work
question: "RENAME COLUMN does no work on the heap and SET NOT NULL scans every row. What does that tell you about their locks?"
options:
  - text: Nothing - both take AccessExclusiveLock, because the mode follows the form of the statement and not the amount of work
    correct: true
  - text: The rename takes a weaker lock, since there is nothing to protect
    correct: false
  - text: The rename takes a stronger lock, since the name is in every plan cache
    correct: false
  - text: The scan takes a weaker lock, since it only reads
    correct: false
explain: "The lock mode is a property of the statement form, listed in the ALTER TABLE documentation, not something the server works out from the size of the job. A rename and a full scan both hold the strongest mode there is; they differ only in how long."
```
```quiz
id: lk-relations
question: "A column type change on a table with a primary key shows locks on more than one relation. Which ones?"
options:
  - text: The table in two modes, and AccessExclusiveLock on the index it is about to rebuild
    correct: true
  - text: Only the table, because an index is not a relation
    correct: false
  - text: The table and every table with a foreign key pointing at it
    correct: false
  - text: The table and pg_class, which is the only other thing a schema change writes
    correct: false
explain: "Indexes are relations with their own lock rows, and a rewrite rebuilds them, so they are locked too. A statement that locks a table also locks its indexes, its TOAST table and any sequence it owns, which is why reading pg_locks by relation name misses half the picture."
```
```quiz
id: lk-cancel
question: "A schema change is waiting behind a long analytical query, and a queue of readers has formed behind the schema change. What is the cheapest way to get reads working again?"
options:
  - text: Cancel the waiting schema change, which lets the queue through while the long query keeps running
    correct: true
  - text: Terminate the long query, since it is the session at the head of the queue
    correct: false
  - text: Terminate every session in the queue so they can reconnect and retry
    correct: false
  - text: Nothing can be done until the long query finishes on its own
    correct: false
explain: "The readers were never blocked by the long query, only by the waiter between them. pg_cancel_backend on the schema change clears the queue in milliseconds and leaves the legitimate query alone; terminating the holder throws away its work and closes its connection."
```
```quiz
id: lk-cic
question: "What is true of CREATE INDEX CONCURRENTLY and not of CREATE INDEX?"
options:
  - text: It takes a lock that lets writes continue, and it cannot run inside a transaction block
    correct: true
  - text: It takes no lock on the table at all
    correct: false
  - text: It is faster, because it skips the second pass over the table
    correct: false
  - text: It leaves no index behind if it fails
    correct: false
explain: "The concurrent build holds ShareUpdateExclusiveLock instead of ShareLock, so inserts and updates go through while it runs. The price is that it makes two passes with a wait between them and has to commit in between, so it cannot be wrapped in BEGIN, it takes longer, and a failure leaves an invalid index for you to drop."
```
```quiz
id: lk-engines
question: "What makes a schema change wait in SQLite and in MySQL?"
options:
  - text: In SQLite another connection's write transaction on the whole file, and in MySQL a transaction holding a metadata lock on the table
    correct: true
  - text: In SQLite a reader on the same table, and in MySQL a row lock held by an open transaction
    correct: false
  - text: Neither waits - both apply schema changes immediately and report conflicts afterwards
    correct: false
  - text: In SQLite a table lock, and in MySQL the InnoDB buffer pool flush
    correct: false
explain: "SQLite locks the database file, so one writer anywhere in it is enough, and with the default busy timeout of zero the schema change is refused rather than queued. MySQL holds a metadata lock on a table from the first statement that touches it until the transaction commits, and even an ALGORITHM=INSTANT change waits for it."
```
```mistakes
- mistake: "Judging a schema change by how long the statement runs"
  fix: "The statement is the cheap part. What the application feels is the lock, which starts when the statement starts waiting and ends when the transaction ends. Measure the window, not the work."
- mistake: "Running a migration inside one long transaction"
  fix: "Every lock the transaction has taken is held until it commits, so a rename at the top of the script keeps the table shut for the whole script. Keep each schema change in its own short transaction, and do the slow parts outside them."
- mistake: "Assuming a waiting change only delays itself"
  fix: "Everything that arrives after a waiter queues behind it, including plain SELECTs that would have been compatible with the lock actually held. One blocked ALTER TABLE stops all reads on the table, which is how a one millisecond change becomes an outage."
- mistake: "Killing the long query at the head of the queue"
  fix: "That throws away real work and often reconnects straight into the same jam. Cancel the waiting schema change instead: the queue behind it clears at once and the query that was holding the table is left alone."
- mistake: "Reading pg_locks by table name only"
  fix: "A change locks the indexes, the TOAST table and the sequences too, and those rows have different relation oids. Join pg_locks to pg_class to see the whole set, or you will think a statement locked one thing when it locked five."
- mistake: "Trusting a sleep to catch a lock in the act"
  fix: "On a loaded machine the sleep is either too short to see anything or long enough to miss it. Poll pg_locks for the state you expect and carry on the moment it is there, which is also the only version that works on someone else's hardware."
- mistake: "Forgetting that a lock survives the statement's failure"
  fix: "A statement that errors inside an open transaction has not released anything; the transaction is still holding every lock it took until the rollback. An idle in transaction session with an aborted statement in it blocks exactly as hard as a working one."
- mistake: "Treating ALGORITHM=INSTANT in MySQL as lock-free"
  fix: "Instant means the change itself writes a catalog row and no rows. It still needs the table's metadata lock, so a transaction that read the table an hour ago and never committed will hold it up for as long as it stays open."
- mistake: "Expecting SQLite to queue schema changes"
  fix: "With the default busy timeout of zero, a change that finds the file locked fails immediately with a database is locked error rather than waiting. Set a busy timeout if you want it to wait, and remember the retry is per connection, so there is no fair order."
- mistake: "Leaving an invalid index behind after a concurrent build"
  fix: "CREATE INDEX CONCURRENTLY can fail halfway and leaves an index that the planner ignores and the writers still maintain. Check indisvalid after every concurrent build and drop the ones that say false, concurrently as well."
```

## Practice

```task
id: xl-modes
title: "The mode each form takes"
goal: |
  Work in `/home/learner/lab/schema/locks/modes`. The table
  `xl_t (id int PRIMARY KEY, v text)` holds a thousand rows, `xl_p` holds the same keys as a
  parent for a foreign key, and `xl_t` already carries a not-valid check constraint called
  `xl_chk`.

  Read the lock each of four statements takes on `xl_t` while it is still holding it, and roll
  each one back so the next one starts from the same table. One `psql -c` string can hold
  `BEGIN`, the statement, a select from `pg_locks`, and `ROLLBACK`.

  Write four files, each holding the mode or modes in alphabetical order and nothing else:

  1. `rename.txt`: renaming `v` to `w`.
  2. `validate.txt`: validating `xl_chk`.
  3. `fk.txt`: adding a foreign key on `id` pointing at `xl_p`. Two lines.
  4. `index.txt`: creating an index on `v`.
folder: /home/learner/lab/schema/locks/modes
setup: |
  mkdir -p /home/learner/lab/schema/locks/modes
  rm -f /home/learner/lab/schema/locks/modes/*.txt
  psql -q -c "DROP TABLE IF EXISTS xl_t CASCADE" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xl_p CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xl_p (id int PRIMARY KEY)" 2>/dev/null
  psql -q -c "CREATE TABLE xl_t (id int PRIMARY KEY, v text)" 2>/dev/null
  psql -q -c "INSERT INTO xl_p SELECT g FROM generate_series(1,1000) g" 2>/dev/null
  psql -q -c "INSERT INTO xl_t SELECT g, 'v' FROM generate_series(1,1000) g" 2>/dev/null
  psql -q -c "ALTER TABLE xl_t ADD CONSTRAINT xl_chk CHECK (v IS NOT NULL) NOT VALID" 2>/dev/null
hints:
  - "psql sends one -c string as a single implicit transaction, so the select from pg_locks runs with the lock still held."
  - "The rows for a table have locktype relation, and relation is an oid you can write as a cast of the table name."
  - "Two of these four take the strongest mode there is, one takes the weakest of the schema change modes, and one takes two modes at once."
checks:
  - name: A rename takes the strongest lock there is
    run: cd /home/learner/lab/schema/locks/modes && test -s rename.txt && cat rename.txt
    expect: "AccessExclusiveLock"
  - name: Validation takes the weak one
    run: cd /home/learner/lab/schema/locks/modes && test -s validate.txt && cat validate.txt
    expect: "ShareUpdateExclusiveLock"
  - name: A foreign key takes two modes and neither stops a reader
    run: cd /home/learner/lab/schema/locks/modes && test -s fk.txt && cat fk.txt
    expect: |
      AccessShareLock
      ShareRowExclusiveLock
  - name: An index build keeps readers and loses writers
    run: cd /home/learner/lab/schema/locks/modes && test -s index.txt && cat index.txt
    expect: "ShareLock"
solution: |
  cd /home/learner/lab/schema/locks/modes
  psql -q -tA -c "BEGIN; ALTER TABLE xl_t RENAME COLUMN v TO w; SELECT mode FROM pg_locks WHERE relation = 'xl_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK" > rename.txt
  psql -q -tA -c "BEGIN; ALTER TABLE xl_t VALIDATE CONSTRAINT xl_chk; SELECT mode FROM pg_locks WHERE relation = 'xl_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK" > validate.txt
  psql -q -tA -c "BEGIN; ALTER TABLE xl_t ADD CONSTRAINT xl_fk FOREIGN KEY (id) REFERENCES xl_p(id); SELECT mode FROM pg_locks WHERE relation = 'xl_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK" > fk.txt
  psql -q -tA -c "BEGIN; CREATE INDEX xl_v ON xl_t (v); SELECT mode FROM pg_locks WHERE relation = 'xl_t'::regclass AND locktype = 'relation' ORDER BY mode; ROLLBACK" > index.txt
  cat rename.txt validate.txt fk.txt index.txt
```
```task
id: xl-queue
title: "A queue, and the way out of it"
goal: |
  Work in `/home/learner/lab/schema/locks/queue`. The table
  `xl_q (id int PRIMARY KEY, v text)` holds a thousand rows.

  Build the pileup from this lesson on it, with three background sessions in this order: a reader
  that holds the table for eight seconds, an `ALTER TABLE xl_q ADD COLUMN d int` that has to wait
  for it, and a plain `select count(*)` that arrives last. Wait for each one to be in the state
  you need by polling `pg_locks` rather than by sleeping.

  With all three in place, read the lock table, count the sessions that are blocked, then cancel
  the waiting schema change and keep the error it reports.

  Write four files:

  1. `locks.txt`: three lines, `mode|granted`, the granted row first and the ungranted ones in
     alphabetical order after it.
  2. `waiters.txt`: one line, how many sessions have a non-empty `pg_blocking_pids`.
  3. `cancel.txt`: one line, the error the cancelled schema change printed.
  4. `cols.txt`: the column names of `xl_q` afterwards, one per line, in attribute order.
folder: /home/learner/lab/schema/locks/queue
setup: |
  mkdir -p /home/learner/lab/schema/locks/queue
  rm -f /home/learner/lab/schema/locks/queue/*.txt /home/learner/lab/schema/locks/queue/*.out
  psql -q -c "DROP TABLE IF EXISTS xl_q CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xl_q (id int PRIMARY KEY, v text)" 2>/dev/null
  psql -q -c "INSERT INTO xl_q SELECT g, 'v' FROM generate_series(1,1000) g" 2>/dev/null
hints:
  - "A session that holds a table for a while is printf feeding BEGIN, a select, a pg_sleep and COMMIT into psql in the background."
  - "Poll with until, a count from pg_locks and grep -qx, so the next step starts the moment the state is there."
  - "pg_cancel_backend takes a pid, and pg_stat_activity knows which session is waiting on a lock and what statement it is running."
checks:
  - name: One holder and two waiters, one of them a plain reader
    run: cd /home/learner/lab/schema/locks/queue && test -s locks.txt && cat locks.txt
    expect: |
      AccessShareLock|t
      AccessExclusiveLock|f
      AccessShareLock|f
  - name: Two sessions are blocked
    run: cd /home/learner/lab/schema/locks/queue && test -s waiters.txt && cat waiters.txt
    expect: "2"
  - name: The schema change was cancelled, not the holder
    run: cd /home/learner/lab/schema/locks/queue && test -s cancel.txt && cat cancel.txt
    expect: 'ERROR:  canceling statement due to user request'
  - name: The cancelled change left the table alone
    run: cd /home/learner/lab/schema/locks/queue && test -s cols.txt && cat cols.txt
    expect: |
      id
      v
solution: |
  cd /home/learner/lab/schema/locks/queue
  (printf "BEGIN;\nselect count(*) from xl_q;\nselect pg_sleep(8);\nCOMMIT;\n" | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_locks where relation = 'xl_q'::regclass and mode = 'AccessShareLock'" | grep -qx 1; do sleep 0.1; done
  (psql -c "ALTER TABLE xl_q ADD COLUMN d int" > alt.out 2>&1) &
  until psql -tAc "select count(*) from pg_locks where relation = 'xl_q'::regclass and not granted" | grep -qx 1; do sleep 0.1; done
  (psql -q -tAc "select count(*) from xl_q" > sel.out 2>&1) &
  until psql -tAc "select count(*) from pg_locks where relation = 'xl_q'::regclass and not granted" | grep -qx 2; do sleep 0.1; done
  psql -q -tA -F '|' -c "select mode, granted from pg_locks where relation = 'xl_q'::regclass and locktype = 'relation' order by granted desc, mode" > locks.txt
  psql -q -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0" > waiters.txt
  psql -q -tAc "select pg_cancel_backend(pid) from pg_stat_activity where wait_event_type = 'Lock' and query like 'ALTER TABLE%'" > /dev/null
  wait
  head -1 alt.out > cancel.txt
  psql -q -tA -F '|' -c "select attname from pg_attribute where attrelid = 'xl_q'::regclass and attnum > 0 order by attnum" > cols.txt
  rm -f alt.out sel.out
  cat locks.txt waiters.txt cancel.txt cols.txt
```
```task
id: xl-file
title: "One writer for the whole file"
goal: |
  Work in `/home/learner/lab/schema/locks/file`. The SQLite database `xl.db` has one table `t`
  with two columns and a thousand rows in it.

  Read the two settings that decide what a blocked statement does. Then hold a write transaction
  open on the file from one connection, in the background, and try to add a column from another:
  keep the refusal. Give a second attempt a busy timeout of twenty seconds and let it through.

  Write four files:

  1. `pragmas.txt`: two lines, the journal mode and the busy timeout.
  2. `locked.txt`: one line, the error the first attempt got.
  3. `cols.txt`: one line, how many columns `t` has at the end.
  4. `rows.txt`: one line, how many rows `t` has at the end.
folder: /home/learner/lab/schema/locks/file
setup: |
  mkdir -p /home/learner/lab/schema/locks/file
  rm -f /home/learner/lab/schema/locks/file/*.txt /home/learner/lab/schema/locks/file/xl.db
  sqlite3 /home/learner/lab/schema/locks/file/xl.db "create table t (id integer primary key, v text); insert into t (v) select 'x' from generate_series(1,1000);" 2>/dev/null
hints:
  - "The sqlite3 CLI reads statements from standard input, so a pipe that stays open keeps a transaction open with it."
  - "A rollback journal database grows a file next to it whose name ends in -journal while a write transaction is open."
  - "pragma busy_timeout can be set in the same invocation as the statement that needs it, and pragma_table_info counts the columns."
checks:
  - name: A rollback journal and no patience at all
    run: cd /home/learner/lab/schema/locks/file && test -s pragmas.txt && cat pragmas.txt
    expect: |
      delete
      0
  - name: The whole file is locked, not the table
    run: cd /home/learner/lab/schema/locks/file && test -s locked.txt && cat locked.txt
    expect: "Error: stepping, database is locked (5)"
  - name: The second attempt waited and added the column
    run: cd /home/learner/lab/schema/locks/file && test -s cols.txt && cat cols.txt
    expect: "3"
  - name: The writer's row is there too
    run: cd /home/learner/lab/schema/locks/file && test -s rows.txt && cat rows.txt
    expect: "1001"
solution: |
  cd /home/learner/lab/schema/locks/file
  sqlite3 xl.db "pragma journal_mode; pragma busy_timeout;" > pragmas.txt
  ((printf "begin immediate;\ninsert into t (v) values ('w');\n"; sleep 3; printf "commit;\n") | sqlite3 xl.db > /dev/null 2>&1) &
  until test -e xl.db-journal; do sleep 0.05; done
  sqlite3 xl.db "alter table t add column c int;" 2>&1 | head -1 > locked.txt
  sqlite3 xl.db "pragma busy_timeout=20000; alter table t add column c int;" > /dev/null 2>&1
  wait
  sqlite3 xl.db "select count(*) from pragma_table_info('t');" > cols.txt
  sqlite3 xl.db "select count(*) from t;" > rows.txt
  cat pragmas.txt locked.txt cols.txt rows.txt
```
