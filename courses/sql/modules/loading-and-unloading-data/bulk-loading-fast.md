---
id: bulk-loading-fast
title: "Bulk loading fast"
summary: "A load that takes a minute can take ten, and the difference is entirely in what the server was asked to do for every row. This lesson measures one load three ways - in milliseconds, in bytes of write-ahead log, and in the counters the server keeps - then takes the indexes, the triggers, the constraints and the logging out of the way one at a time, puts them back in the cheap order, freezes the rows on the way in, and ends with the knobs MySQL and SQLite offer for the same job."
minutes: 50
objectives:
  - Measure a load in milliseconds and in bytes of write-ahead log
  - Compare one statement that loads a million rows against ten thousand statements that load one
  - Show what an index present during a load costs, and build it afterwards instead
  - Load into an unlogged table, and say exactly what that trades away
  - Freeze rows during a load, and read the refusal the option gives outside a transaction
  - Disable the triggers that fire for every row, and tell the user triggers from the system ones
  - Load with a foreign key dropped, then add it back and validate it in one pass
  - Watch a running load in pg_stat_progress_copy, and find the counters a build leaves behind
  - Order the steps of a large load the way that costs least
  - Name the equivalents in MySQL and SQLite
sources:
  - title: "PostgreSQL Populating a Database"
    url: https://www.postgresql.org/docs/18/populate.html
  - title: "PostgreSQL CREATE TABLE"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
resources:
  - kind: reference
    title: "PostgreSQL WAL configuration"
    url: https://www.postgresql.org/docs/18/wal-configuration.html
  - kind: reference
    title: "MySQL bulk data loading for InnoDB tables"
    url: https://dev.mysql.com/doc/refman/8.4/en/optimizing-innodb-bulk-data-loading.html
  - kind: reference
    title: "SQLite PRAGMA statements"
    url: https://www.sqlite.org/pragma.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A load is the one operation where the cost of everything the table carries becomes visible at once.
Every index on the table is maintained for every row. Every trigger fires for every row. Every
foreign key is checked for every row. Every byte written to the table is written a second time to
the write-ahead log so a crash cannot lose it. One row at a time none of that is noticeable. A
million rows at a time it is the whole bill.

This lesson loads the same million rows six times and measures each one. The numbers printed below
came from one run on one machine, and yours will be different - a laptop under load, a different
disk, a checkpoint landing in the middle of a load will all move them. What does not move is the
ordering: the slow way is slow by a factor you can see, the cheap steps are cheap in every run, and
the invariants printed beside the timings are the part you can hold on to.

Two meters are used throughout. The first is psql's own, turned on with a backslash command, which
prints the server round trip for each statement. The second is the write-ahead log: the server
hands out a monotonically increasing position, and the number of bytes between two positions is the
amount of log the work in between generated. Bytes of log are a better meter than milliseconds for
comparing strategies, because they do not depend on how warm the cache was.

## What the load costs

The lesson needs a million rows and a file. Both are built here, in a directory the server process
owns, because the server-side COPY used throughout reads and writes as the postgres operating
system user and cannot see into the learner's home directory.
```console runnable
$ psql -q -c "DROP TABLE IF EXISTS bl_t, bl_u, bl_ins, bl_src, bl_marks, bl_audit, bl_c, bl_p" -c "DROP FUNCTION IF EXISTS bl_log()" -c "DROP FUNCTION IF EXISTS bl_wal(text, text)"
$ sudo install -d -o postgres -g learner -m 775 /var/lib/postgresql/xbulk
```

Before loading anything, read the settings that will matter. The write-ahead log level, the amount
of log allowed between checkpoints, the time allowed between them, whether a commit waits for the
log to reach the disk, the memory an index build may use, and how many parallel workers it may
ask for.
```console runnable
$ psql -tA -F '|' -c "select current_setting('wal_level'), current_setting('max_wal_size'), current_setting('checkpoint_timeout'), current_setting('synchronous_commit'), current_setting('maintenance_work_mem'), current_setting('max_parallel_maintenance_workers')"
replica|1GB|5min|on|64MB|2
```

The level is replica, which is the default: enough log to feed a standby, and more than a single
machine strictly needs. A gigabyte of log between checkpoints, five minutes between them, commits
that wait for the disk, sixty-four megabytes for a build, two parallel workers. Those six values
are the budget every number in this lesson is spent against; the ones that are worth changing for a
load are covered in [[configuration]] and in [[durability-and-recovery]].

Now the data. A million rows of four columns - an integer key, an eight character label derived
from a digest, an amount with two decimal places that cycles, and a date that walks a year - and
the same rows written out as a CSV file. Nothing here is random, so the file is the same size on
every run.
```console runnable
$ psql -c "CREATE TABLE bl_src AS select i as id, substr(md5(i::text), 1, 8) as label, ((i % 10000) / 100.0)::numeric(10,2) as amount, make_date(2026, 1, 1) + (i % 365) as day from generate_series(1, 1000000) i"
SELECT 1000000
$ psql -c "COPY bl_src TO '/var/lib/postgresql/xbulk/bl.csv' WITH (FORMAT csv)"
COPY 1000000
$ stat -c '%n %U %G %a %s' /var/lib/postgresql/xbulk/bl.csv
/var/lib/postgresql/xbulk/bl.csv postgres postgres 644 32788896
```

Thirty-two megabytes of text, owned by postgres because the server wrote it, mode 644 because that
is what the server creates. The table those rows came from is fifty megabytes, and because it has
no index and no toast content the total relation size is the same.
```console runnable
$ psql -tA -F '|' -c "select pg_size_pretty(pg_relation_size('bl_src')), pg_size_pretty(pg_total_relation_size('bl_src'))"
50 MB|50 MB
```

## A load, timed and weighed in WAL

The meter for log bytes is a two column table of named positions and a small function that
subtracts one from another. Writing a position into the table is itself a statement that generates
log, which is why the marks are taken as close to the load as they can be: the handful of bytes the
mark costs is lost in the millions the load costs.
```console runnable
$ psql -q -c "CREATE TABLE bl_marks (what text primary key, lsn pg_lsn)" -c "CREATE TABLE bl_t (id int, label text, amount numeric, day date)"
$ psql -q -c 'CREATE FUNCTION bl_wal(text, text) RETURNS numeric LANGUAGE sql AS $f$ select pg_wal_lsn_diff((select lsn from bl_marks where what = $2), (select lsn from bl_marks where what = $1)) $f$'
```

The load itself. One statement, a million rows, with a mark on either side and the timer on only
for the statement in the middle.
```console runnable
$ psql -q -c "INSERT INTO bl_marks VALUES ('a0', pg_current_wal_lsn())" -c "\timing on" -c "COPY bl_t FROM '/var/lib/postgresql/xbulk/bl.csv' WITH (FORMAT csv)" -c "\timing off" -c "INSERT INTO bl_marks VALUES ('a1', pg_current_wal_lsn())"
Time: 648.313 ms
```

Six hundred and forty-eight milliseconds for a million rows, which is the number everything else in
this lesson is compared against. The table is the size it was before it was unloaded.
```console runnable
$ psql -tA -F '|' -c "select count(*), pg_size_pretty(pg_relation_size('bl_t')) from bl_t"
1000000|50 MB
```

Now the second meter. The function subtracts the position before the load from the position after
it and the result is bytes of write-ahead log.
```console runnable
$ psql -tA -F '|' -c "select pg_size_pretty(bl_wal('a0', 'a1')::bigint), round(bl_wal('a0', 'a1') / 1000000) as mb_ish"
31 MB|33
```

Thirty-one megabytes of log for fifty megabytes of table. Two things are worth noticing. The log is
smaller than the table, because the log records the rows and not the free space the pages were
given; and it is the same order of magnitude as the table, because every row written went into the
log as well. That ratio is what the rest of the lesson moves.

The exact figure moves between runs - another session committing, an autovacuum waking up, a
checkpoint forcing a full page image all add to the distance between two log positions - so what is
asserted here is the shape, not the value.
```console runnable
$ psql -tA -F '|' -c "select bl_wal('a0', 'a1') > 20 * 1024 * 1024, bl_wal('a0', 'a1') < 60 * 1024 * 1024, bl_wal('a0', 'a1') > pg_relation_size('bl_t') / 2"
t|t|t
```

## One row at a time

The same rows, inserted one statement at a time. Ten thousand rows rather than a million, because
the point does not need a million, done inside a server-side loop so the measurement is not
dominated by network round trips.
```console runnable
$ psql -q -c "CREATE TABLE bl_ins (id int, label text, amount numeric, day date)" -c "INSERT INTO bl_marks VALUES ('b0', pg_current_wal_lsn())" -c "\timing on" -c 'DO $$ BEGIN FOR i IN 1..10000 LOOP INSERT INTO bl_ins VALUES (i, substr(md5(i::text), 1, 8), ((i % 10000) / 100.0)::numeric(10,2), make_date(2026, 1, 1) + (i % 365)); END LOOP; END $$' -c "\timing off" -c "INSERT INTO bl_marks VALUES ('b1', pg_current_wal_lsn())"
Time: 19.868 ms
```

Ten thousand rows, and the log they generated.
```console runnable
$ psql -tA -F '|' -c "select count(*), pg_size_pretty(bl_wal('b0', 'b1')::bigint) from bl_ins"
10000|784 kB
```

Seven hundred and eighty-four kilobytes for ten thousand rows against thirty-one megabytes for a
million. Divided out, that is eighty bytes of log per row for single-row inserts against
thirty-three for COPY.
```console runnable
$ psql -tA -F '|' -c "select round(bl_wal('a0', 'a1') / 1000000) as copy_per_row, round(bl_wal('b0', 'b1') / 10000) as insert_per_row, bl_wal('b0', 'b1') / 10000 > bl_wal('a0', 'a1') / 1000000"
33|80|t
```

The difference is not the row - the row is identical. It is the per-record overhead: each
single-row insert writes its own log record with its own header, while COPY fills a page and writes
one record covering many rows. A client sending ten thousand separate INSERT statements over a
network pays this and a round trip and a commit per row on top, which is how a load that should
take a second takes an hour.

## The index you load into

An index is a second data structure that has to be told about every row. Build one on the date
column and look at what it costs to carry.
```console runnable
$ psql -c "CREATE INDEX bl_t_day_idx ON bl_t (day)"
CREATE INDEX
$ psql -tA -F '|' -c "select pg_size_pretty(pg_relation_size('bl_t_day_idx')), (select count(*) from pg_index where indrelid = 'bl_t'::regclass)"
6872 kB|1
```

Just under seven megabytes, and the table now has one index. Empty the table and load exactly the
same file again, with the index in place this time.
```console runnable
$ psql -q -c "TRUNCATE bl_t" -c "INSERT INTO bl_marks VALUES ('c0', pg_current_wal_lsn())" -c "\timing on" -c "COPY bl_t FROM '/var/lib/postgresql/xbulk/bl.csv' WITH (FORMAT csv)" -c "\timing off" -c "INSERT INTO bl_marks VALUES ('c1', pg_current_wal_lsn())"
Time: 1092.503 ms (00:01.093)
```

A thousand and ninety-two milliseconds against six hundred and forty-eight. The log tells the same
story, louder.
```console runnable
$ psql -tA -F '|' -c "select pg_size_pretty(bl_wal('c0', 'c1')::bigint), round(bl_wal('c0', 'c1') / 1000000) as mb_ish"
95 MB|100
```

Ninety-five megabytes of log for a load that wrote thirty-one without the index. The index entries
are logged like everything else, and because they arrive in no particular order they are written
into pages all over the index, each of which has to be logged the first time it is touched after a
checkpoint.

Now the other order: no index during the load, index built afterwards.
```console runnable
$ psql -q -c "DROP INDEX bl_t_day_idx" -c "TRUNCATE bl_t" -c "INSERT INTO bl_marks VALUES ('d0', pg_current_wal_lsn())" -c "\timing on" -c "COPY bl_t FROM '/var/lib/postgresql/xbulk/bl.csv' WITH (FORMAT csv)" -c "CREATE INDEX bl_t_day_idx ON bl_t (day)" -c "\timing off" -c "INSERT INTO bl_marks VALUES ('d1', pg_current_wal_lsn())"
Time: 449.421 ms
Time: 192.400 ms
```

Four hundred and forty-nine milliseconds for the load and a hundred and ninety-two for the build,
which is six hundred and forty-one all told against a thousand and ninety-two. The build reads the
table in one pass, sorts the keys, and writes the index out in order.
```console runnable
$ psql -tA -F '|' -c "select pg_size_pretty(bl_wal('d0', 'd1')::bigint), round(bl_wal('d0', 'd1') / 1000000) as mb_ish"
37 MB|39
```

Thirty-seven megabytes against ninety-five. The index is in the log either way, but built in one
sorted pass it is written once, in order, into pages that are each logged once.
```console runnable
$ psql -tA -F '|' -c "select bl_wal('c0', 'c1') > bl_wal('d0', 'd1'), bl_wal('c0', 'c1') > 2 * bl_wal('d0', 'd1'), bl_wal('d0', 'd1') > bl_wal('a0', 'a1')"
t|t|t
```

So: loading with the index present cost more log than loading without it and building it after,
more than twice as much; and building the index afterwards still cost a little more log than the
bare load, which is the index itself. That is the first rule of a large load, and it is the reason
pg_dump writes its indexes after its data rather than before.

## Logging the table at all

The log exists so that a crash cannot lose committed work. A table can opt out of it. An unlogged
table is a real table - it has a file, an index can be built on it, it survives a normal restart -
but its contents are not written to the write-ahead log, which means a crash truncates it to empty
and a standby never sees it at all.
```console runnable
$ psql -c "CREATE UNLOGGED TABLE bl_u (id int, label text, amount numeric, day date)"
CREATE TABLE
$ psql -tA -F '|' -c "select relname, relpersistence from pg_class where relname in ('bl_t', 'bl_u') order by 1"
bl_t|p
bl_u|u
```

The persistence column in the catalog is p for permanent and u for unlogged. Load the same million
rows into the unlogged one.
```console runnable
$ psql -q -c "INSERT INTO bl_marks VALUES ('e0', pg_current_wal_lsn())" -c "\timing on" -c "COPY bl_u FROM '/var/lib/postgresql/xbulk/bl.csv' WITH (FORMAT csv)" -c "\timing off" -c "INSERT INTO bl_marks VALUES ('e1', pg_current_wal_lsn())"
Time: 364.039 ms
```

And the log it generated.
```console runnable
$ psql -tA -F '|' -c "select count(*), pg_size_pretty(bl_wal('e0', 'e1')::bigint) from bl_u"
1000000|176 bytes
```

A million rows for a few kilobytes of log, and the kilobytes are the marks themselves and whatever
else the server happened to be doing. Nothing about the rows was logged.
```console runnable
$ psql -tA -F '|' -c "select bl_wal('e0', 'e1') < 100000, bl_wal('e0', 'e1') * 100 < bl_wal('a0', 'a1')"
t|t
```

That is the largest single saving available, and the most dangerous. It is the right choice for a
staging table that will be transformed into a real one, for a table rebuilt by a nightly job, and
for data you can re-derive from a file you still have. It is the wrong choice for anything you
would miss.

A table can be switched back, and switching it back writes the whole table to the log in one go -
so the saving is only a saving if you do not need it logged afterwards.
```console runnable
$ psql -c "ALTER TABLE bl_u SET LOGGED"
ALTER TABLE
$ psql -tA -F '|' -c "select relname, relpersistence, pg_size_pretty(pg_relation_size('bl_u')) from pg_class where relname = 'bl_u'"
bl_u|p|50 MB
```

The persistence column says p again and the fifty megabytes are still there, now written to the log
as part of the switch.

## Freezing the rows on the way in

There is a second cost to a load that does not show up in the load itself. A freshly written row
carries the transaction that wrote it, and every later reader has to work out whether that
transaction committed before it can trust the row. The server records the answer in the row and in
a per-table map of pages that are visible to everyone - the visibility map - but it only does that
work when somebody vacuums the table or reads the page.

Start from the plain load, analyse it, and look at the two numbers the catalog keeps per table.
```console runnable
$ psql -q -c "DROP TABLE bl_u"
$ psql -c "ANALYZE bl_t"
ANALYZE
$ psql -tA -F '|' -c "select relpages > 0, relallvisible, reltuples > 990000 from pg_class where relname = 'bl_t'"
t|0|t
```

The table has pages, the row estimate is right, and the count of pages known to be all-visible is
zero. The first query to touch each page, and the first vacuum, will pay for that.

COPY can do the work during the load instead, with the FREEZE option, which marks the rows as
committed and the pages as all-visible as it writes them. It is only safe when nobody else could
possibly see the table mid-load, so the server insists the table was created or truncated in the
same transaction.
```console runnable
$ psql -c "COPY bl_t FROM '/var/lib/postgresql/xbulk/bl.csv' WITH (FORMAT csv, FREEZE)" 2>&1 | head -2
ERROR:  cannot perform COPY FREEZE because the table was not created or truncated in the current subtransaction
```

Outside a transaction block there is no such transaction, so the option is refused. Put the truncate
and the copy in one transaction and it goes through.
```console runnable
$ psql -c "BEGIN; TRUNCATE bl_t; COPY bl_t FROM '/var/lib/postgresql/xbulk/bl.csv' WITH (FORMAT csv, FREEZE); COMMIT"
BEGIN
TRUNCATE TABLE
COPY 1000000
COMMIT
```

Four statements, one transaction, a million rows. Now the same two catalog numbers.
```console runnable
$ psql -q -c "ANALYZE bl_t" ; psql -tA -F '|' -c "select relallvisible > 0, relallvisible::numeric / relpages > 0.99 from pg_class where relname = 'bl_t'"
t|t
```

Almost every page is marked all-visible, and the work no longer has to be done by the first reader.
The one caveat is the one the manual gives: rows loaded this way are visible to transactions that
started before the load committed, which breaks the usual isolation rules - acceptable for a table
nobody else is looking at yet, and the reason the option exists only for that case. The machinery
behind the visibility map and the freezing is in [[mvcc-and-vacuum]].

Either way, the load should be followed by a vacuum and an analyse. The vacuum sets what the load
left unset; the analyse gives the planner the statistics it needs for the queries that follow.
```console runnable
$ psql -c "VACUUM (ANALYZE) bl_t"
VACUUM
$ psql -tA -F '|' -c "select n_live_tup > 990000, last_vacuum is not null, last_analyze is not null, vacuum_count from pg_stat_user_tables where relname = 'bl_t'"
t|t|t|1
```

The live row estimate is there, both timestamps are set, and the table has been vacuumed once.

## Triggers that fire for every row

A row trigger runs a function for every row the statement touches. Here is one that writes an audit
row for every insert.
```console runnable
$ psql -q -c "CREATE TABLE bl_audit (id int, at timestamptz default now())"
$ psql -c "CREATE FUNCTION bl_log() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN INSERT INTO bl_audit (id) VALUES (NEW.id); RETURN NEW; END'"
CREATE FUNCTION
$ psql -c "CREATE TRIGGER bl_t_audit AFTER INSERT ON bl_t FOR EACH ROW EXECUTE FUNCTION bl_log()"
CREATE TRIGGER
```

Ten thousand rows into the table with the trigger in place.
```console runnable
$ psql -q -c "TRUNCATE bl_t, bl_audit" -c "\timing on" -c "INSERT INTO bl_t select * from bl_src limit 10000"
Time: 19.650 ms
```

And ten thousand audit rows to go with them, which is the whole point of the trigger and also its
whole cost.
```console runnable
$ psql -tA -F '|' -c "select (select count(*) from bl_t), (select count(*) from bl_audit)"
10000|10000
```

Triggers can be switched off for a table. The USER form switches off the ones somebody wrote,
leaving the internal ones the server uses alone.
```console runnable
$ psql -c "ALTER TABLE bl_t DISABLE TRIGGER USER"
ALTER TABLE
$ psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'bl_t'::regclass and not tgisinternal"
bl_t_audit|D
```

The catalog records the state in one character: O for the normal origin setting, D for disabled.
The same load again.
```console runnable
$ psql -q -c "TRUNCATE bl_t, bl_audit" -c "\timing on" -c "INSERT INTO bl_t select * from bl_src limit 10000"
Time: 7.341 ms
```

Nineteen milliseconds became seven, and the audit table stayed empty.
```console runnable
$ psql -tA -F '|' -c "select (select count(*) from bl_t), (select count(*) from bl_audit)"
10000|0
```

That is the trap as much as the saving: the rows the trigger would have written are gone, and
nothing will write them later. A trigger disabled for a load has to be a trigger whose work you can
redo in bulk afterwards - which is usually one statement against the table you just loaded - or a
trigger whose work you have decided not to do. Switch it back on.
```console runnable
$ psql -q -c "ALTER TABLE bl_t ENABLE TRIGGER USER" ; psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'bl_t'::regclass and not tgisinternal"
bl_t_audit|O
```

More on what triggers can see and when they fire is in [[triggers]].

## Constraints checked for every row

A foreign key is enforced by a pair of internal triggers, so it costs what a trigger costs. Build a
parent table of three hundred and sixty-five days and a child table that references it.
```console runnable
$ psql -q -c "DROP TRIGGER bl_t_audit ON bl_t" -c "DROP FUNCTION bl_log()" -c "DROP TABLE bl_audit"
$ psql -q -c "CREATE TABLE bl_p (id int primary key)" -c "INSERT INTO bl_p select i from generate_series(1, 365) i" -c "CREATE TABLE bl_c (id int, day_id int)" -c "ALTER TABLE bl_c ADD CONSTRAINT bl_c_fk FOREIGN KEY (day_id) REFERENCES bl_p (id)"
```

A hundred thousand child rows, with the key enforced row by row.
```console runnable
$ psql -q -c "\timing on" -c "INSERT INTO bl_c select i, 1 + (i % 365) from generate_series(1, 100000) i"
Time: 172.416 ms
```

Drop the constraint, empty the table, and load the same rows again.
```console runnable
$ psql -q -c "ALTER TABLE bl_c DROP CONSTRAINT bl_c_fk" -c "TRUNCATE bl_c" -c "\timing on" -c "INSERT INTO bl_c select i, 1 + (i % 365) from generate_series(1, 100000) i"
Time: 23.439 ms
```

A hundred and seventy-two milliseconds became twenty-three. The constraint has to come back, and
adding it back the obvious way would check every row one at a time again. There is a two step form
that does not: add it as NOT VALID, which enforces it for new rows only, then validate it, which
checks the existing rows in a single pass with a join instead of a lookup per row.
```console runnable
$ psql -c "ALTER TABLE bl_c ADD CONSTRAINT bl_c_fk FOREIGN KEY (day_id) REFERENCES bl_p (id) NOT VALID"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conrelid = 'bl_c'::regclass"
bl_c_fk|f
```

The catalog's validated flag is false: the constraint is enforced from now on, but the rows already
there have not been checked. Validate it.
```console runnable
$ psql -q -c "\timing on" -c "ALTER TABLE bl_c VALIDATE CONSTRAINT bl_c_fk"
Time: 5.766 ms
```

Six milliseconds to check a hundred thousand rows against three hundred and sixty-five parents, and
the flag flips.
```console runnable
$ psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conrelid = 'bl_c'::regclass"
bl_c_fk|t
```

With the constraint enforced again, a row with no parent is refused.
```console runnable
$ psql -c "INSERT INTO bl_c VALUES (999999, 99999)" 2>&1 | head -3
ERROR:  insert or update on table "bl_c" violates foreign key constraint "bl_c_fk"
DETAIL:  Key (day_id)=(99999) is not present in table "bl_p".
```

There is a blunter instrument, and it is worth seeing exactly because it is the wrong one. The ALL
form of the trigger switch takes the internal triggers too - including the ones enforcing the
foreign key.
```console runnable
$ psql -c "ALTER TABLE bl_c DISABLE TRIGGER ALL"
ALTER TABLE
$ psql -c "INSERT INTO bl_c VALUES (999999, 99999)"
INSERT 0 1
$ psql -q -c "ALTER TABLE bl_c ENABLE TRIGGER ALL"
```

The row went in. Nothing checked it, because the thing that checks it was switched off.
```console runnable
$ psql -tA -F '|' -c "select (select count(*) from bl_c c left join bl_p p on p.id = c.day_id where p.id is null), (select convalidated from pg_constraint where conname = 'bl_c_fk')"
1|t
```

There is now a child row pointing at a day that does not exist, and the catalog still says the
constraint is validated - because it was, when it was validated, and nothing has told it otherwise.
A later VALIDATE would not help: the constraint is already marked valid, so there is nothing to
validate. Dropping and re-adding it is the only way to find out, and it would fail. Disabling all
triggers to make a load faster is how databases end up with referential rubbish in them that no
constraint will ever report. Clean it up.
```console runnable
$ psql -c "DELETE FROM bl_c WHERE day_id = 99999"
DELETE 1
```

What a constraint promises, and what NOT VALID means for that promise, is the subject of
[[constraints]].

## Watching a load, and paying for the index build

A load that takes an hour is a load somebody will want to watch. The server exposes a row per
running COPY.
```console runnable
$ psql -tA -c "select count(*) from pg_stat_progress_copy"
0
```

No rows, because nothing is copying right now. The columns are the interesting part.
```console runnable
$ psql -c "\d pg_stat_progress_copy"
           View "pg_catalog.pg_stat_progress_copy"
      Column      |  Type   | Collation | Nullable | Default
------------------+---------+-----------+----------+---------
 pid              | integer |           |          |
 datid            | oid     |           |          |
 datname          | name    |           |          |
 relid            | oid     |           |          |
 command          | text    |           |          |
 type             | text    |           |          |
 bytes_processed  | bigint  |           |          |
 bytes_total      | bigint  |           |          |
 tuples_processed | bigint  |           |          |
 tuples_excluded  | bigint  |           |          |
 tuples_skipped   | bigint  |           |          |
```

Bytes processed against bytes total, tuples processed, tuples excluded by a WHERE clause and tuples
skipped by the on-error option. A COPY FROM a file knows the total, so the two byte columns give a
percentage; a COPY FROM standard input does not. The view is one of several progress views covered
in [[monitoring]].

One more knob belongs to the commit rather than the load: whether a commit waits for the log to be
flushed to disk. Turned off, a crash can lose the last few commits but nothing is corrupted, and a
load made of many small transactions stops waiting for the disk once per transaction. It can be set
for one transaction only.
```console runnable
$ psql -q -tA -c "BEGIN" -c "SET LOCAL synchronous_commit = off" -c "select current_setting('synchronous_commit')" -c "COMMIT" -c "select current_setting('synchronous_commit')"
off
on
```

Off inside the block, back to on afterwards, because LOCAL scopes a setting to the transaction. For
a single large COPY this changes almost nothing - there is one commit - which is the point: the
setting pays off for many small transactions, not for one big one.

The index build at the end of a load has knobs of its own. Reload the table and drop the index.
```console runnable
$ psql -q -c "TRUNCATE bl_t" -c "COPY bl_t FROM '/var/lib/postgresql/xbulk/bl.csv' WITH (FORMAT csv)" -c "DROP INDEX IF EXISTS bl_t_day_idx"
$ psql -tA -F '|' -c "select count(*), current_setting('maintenance_work_mem'), current_setting('max_parallel_maintenance_workers') from bl_t"
1000000|64MB|2
```

A million rows, sixty-four megabytes of build memory, two parallel workers allowed. Build the index
with those defaults.
```console runnable
$ psql -q -c "\timing on" -c "CREATE INDEX bl_t_day_idx ON bl_t (day)"
Time: 182.793 ms
```

A hundred and eighty-two milliseconds, and an index of the usual size.
```console runnable
$ psql -tA -c "select pg_size_pretty(pg_relation_size('bl_t_day_idx'))"
6872 kB
```

Now the same build with four times the memory and the parallel workers forbidden.
```console runnable
$ psql -q -c "DROP INDEX bl_t_day_idx" -c "SET maintenance_work_mem = '256MB'" -c "SET max_parallel_maintenance_workers = 0" -c "\timing on" -c "CREATE INDEX bl_t_day_idx ON bl_t (day)"
Time: 205.035 ms
```

Two hundred and five milliseconds - slower, despite the extra memory, because the two workers that
were helping are gone and this sort already fitted in memory at sixty-four megabytes. More memory
than the sort needs buys nothing.
```console runnable
$ psql -tA -c "select pg_size_pretty(pg_relation_size('bl_t_day_idx'))"
6872 kB
```

The index is byte for byte the size it was: these settings change how the index is built, never
what is built. To see the memory matter, take it away. Record the number of temporary files the
database has written, then build the same index with a megabyte of build memory.
```console runnable
$ psql -q -c "CREATE TABLE bl_tf AS select temp_files as n from pg_stat_database where datname = current_database()"
$ psql -q -c "DROP INDEX bl_t_day_idx" -c "SET maintenance_work_mem = '1MB'" -c "SET max_parallel_maintenance_workers = 0" -c "\timing on" -c "CREATE INDEX bl_t_day_idx ON bl_t (day)"
Time: 224.135 ms
```

Slower again, and this time for a reason that is visible in a counter rather than a clock.
```console runnable
$ psql -tA -F '|' -c "select (select n from bl_tf) < (select temp_files from pg_stat_database where datname = current_database()), (select temp_files - (select n from bl_tf) > 0 from pg_stat_database where datname = current_database())"
t|t
```

The temporary file counter moved: the sort did not fit in a megabyte, so it spilled to disk and the
build read it back. That is what maintenance_work_mem buys - sorts that stay in memory - and why
raising it for the duration of a load and lowering it afterwards is a normal thing to do. It is
per-build and per-worker, not per-server, so four parallel workers can use four times the figure.

The remaining knobs are the checkpoint ones, and they matter because every checkpoint during a load
forces the first write to each page to carry a full copy of that page into the log.
```console runnable
$ psql -tA -F '|' -c "select name, setting, unit from pg_settings where name in ('max_wal_size', 'checkpoint_timeout', 'checkpoint_completion_target', 'wal_buffers') order by 1"
checkpoint_completion_target|0.9|
checkpoint_timeout|300|s
max_wal_size|1024|MB
wal_buffers|512|8kB
```

A gigabyte of log allowed between checkpoints, three hundred seconds between them, nine tenths of
that interval used to spread the writes out, and four megabytes of log buffers. A load that writes
more than a gigabyte of log will checkpoint in the middle whatever the timeout says, and raising
the allowance is the usual way to make a big load checkpoint less often.

## The order that wins

Everything above, put together, is a recipe. For a large load into an existing table: drop or
disable what is checked per row, load with one statement per batch rather than one per row, put
back what you dropped using the bulk form, then vacuum and analyse. For a large load into a new
table: create it, load it, and only then index and constrain it - and if nothing else can see it
yet, consider loading it unlogged or frozen.
```console runnable
$ psql -tA -c "select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'bl%'"
10
```

Ten objects in the public schema with names starting bl - the tables and their indexes. Take
them all away, the function with them, and the directory too.
```console runnable
$ psql -q -c "DROP TABLE bl_t, bl_ins, bl_src, bl_marks, bl_c, bl_p, bl_tf" -c "DROP FUNCTION bl_wal(text, text)"
$ sudo rm -rf /var/lib/postgresql/xbulk
$ psql -tA -c "select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'bl%'"
0
```

## MySQL and SQLite

MySQL has the same shape of answer with different names. The bulk loader is LOAD DATA, which is
pinned to one directory on the server and switched off on both sides for a local file, as the
earlier lesson on the client side of a copy showed. The per-row checks have session switches.
```console runnable
$ mysql -B -N -e "select @@global.secure_file_priv, @@session.unique_checks, @@session.foreign_key_checks, @@session.autocommit"
/var/lib/mysql-files/	1	1	1
```

The loader directory, and three session variables all on: unique checks, foreign key checks, and
autocommit. Turning the first two off during a load tells InnoDB not to verify uniqueness and
referential integrity row by row; turning autocommit off makes the whole load one transaction
instead of one per statement. The log has a knob too.
```console runnable
$ mysql -B -N -e "select @@global.innodb_flush_log_at_trx_commit, @@global.bulk_insert_buffer_size, @@global.innodb_buffer_pool_size"
1	8388608	67108864
```

Flushing the log at every commit is the durable default; one and two are the looser settings, and
the buffer sizes decide how much of the work stays in memory. Loading a local file needs the
capability turned on at both ends.
```console runnable
$ mysql -B -N -e "show variables like 'local_infile'"
local_infile	OFF
```

Off, as the earlier lesson found. The older advice for a load was to turn the keys off while loading
and rebuild them afterwards - which is the same idea as building a PostgreSQL index after the
load - but it only ever worked for the MyISAM engine.
```console runnable
$ mysql learner -e "drop table if exists bl_m" ; mysql learner -e "create table bl_m (id int primary key, label char(8), amount decimal(10,2))"
$ mysql learner -e "alter table bl_m disable keys; show warnings;"
Level	Code	Message
Note	1031	Table storage engine for 'bl_m' doesn't have this option
```

A note rather than an error: InnoDB does not have that option, and says so. What it does have is
the three session switches, which work on any table.
```console runnable
$ mysql learner -e "set unique_checks = 0; set foreign_key_checks = 0; set autocommit = 0; insert into bl_m select n, left(md5(n), 8), n / 100 from (with recursive seq as (select 1 as n union all select n + 1 from seq where n < 1000) select n from seq) s; commit;"
$ mysql -B -N learner -e "select count(*), min(id), max(id) from bl_m"
1000	1	1000
```

A thousand rows in one transaction with the per-row checks off. SQLite's version of the same
conversation is two pragmas and a transaction.
```console runnable
$ mysql learner -e "drop table bl_m"
$ rm -f /home/learner/lab/bl.db
$ sqlite3 /home/learner/lab/bl.db "pragma journal_mode; pragma synchronous;"
delete
2
```

The defaults are the rollback journal and synchronous level two, which means the journal is flushed
at every commit. Turn the flushing off, move the journal into memory, and wrap ten thousand inserts
in one transaction.
```console runnable
$ sqlite3 /home/learner/lab/bl.db "pragma synchronous = off; pragma journal_mode = memory; create table t (id int, label text); begin; insert into t select value, hex(value) from generate_series(1, 10000); commit; select count(*) from t;"
memory
10000
```

Ten thousand rows, and the journal mode reported back as memory. The transaction is the important
part: without it SQLite commits each insert separately, journal and all, and a loop of ten thousand
inserts takes as many disk flushes. The pragmas are the dangerous part, and they are also not
sticky in the way you might expect.
```console runnable
$ sqlite3 /home/learner/lab/bl.db "pragma synchronous; pragma journal_mode;"
2
delete
$ rm -f /home/learner/lab/bl.db
```

Both back to their defaults. The synchronous level and the memory journal mode are properties of the
connection, not of the file, so they have to be set again by whoever opens the database next - which
makes them exactly right for a loading script and useless as a permanent setting. The one journal
mode that does stick in the file is WAL.
```quiz
id: bl-two-meters
question: "Why is the number of bytes of write-ahead log a better meter for comparing two load strategies than the time the load took?"
options:
  - text: It does not depend on how warm the cache was or what else the machine was doing
    correct: true
  - text: It is the only number the server records
    correct: false
  - text: The log is written before the table, so it is written first and measured first
    correct: false
  - text: Time cannot be measured from psql at all
    correct: false
explain: "A timing mixes the work with the conditions - a cold cache, a busy disk, a checkpoint landing in the middle. The log bytes are the work the server committed to writing, which is the thing the strategy changes."
```

```quiz
id: bl-per-row
question: "A million rows loaded with COPY generated about thirty-three bytes of log per row; ten thousand rows inserted one statement at a time generated about eighty. Why?"
options:
  - text: Each single-row insert writes its own log record with its own header, while COPY writes one record covering many rows
    correct: true
  - text: The rows inserted one at a time were larger
    correct: false
  - text: COPY does not log the rows at all
    correct: false
  - text: The insert statements were compressed and the COPY was not
    correct: false
explain: "The row is identical either way. The difference is the per-record overhead, and it is why a client sending one INSERT per row pays several times over - in log bytes, in round trips and in commits."
```

```quiz
id: bl-index-present
question: "What did loading a million rows into a table that already had one index cost, against loading into a bare table and building the index afterwards?"
options:
  - text: About twice the time and more than twice the log
    correct: true
  - text: The same time and the same log, since the index has to be built either way
    correct: false
  - text: Less time, because the index helped find the insertion point
    correct: false
  - text: More time but less log, because the index entries replace the row entries
    correct: false
explain: "The index entries arrive in no order and scatter across the index, so each page is touched and logged again and again. Built afterwards, the keys are sorted once and the index is written out in order."
```

```quiz
id: bl-unlogged-trade
question: "What does an unlogged table trade away for its very small log footprint?"
options:
  - text: A crash truncates it to empty, and a standby never has its contents at all
    correct: true
  - text: It cannot be indexed or queried
    correct: false
  - text: It is dropped at the end of the session
    correct: false
  - text: Its rows are not visible to other sessions
    correct: false
explain: "It is a real table with real files and real indexes; what it lacks is the log records that would let recovery or a standby reproduce it. A temporary table is the one that disappears with the session."
```

```quiz
id: bl-set-logged
question: "A table was loaded unlogged and then switched with ALTER TABLE ... SET LOGGED. What did the switch cost?"
options:
  - text: The whole table was written to the log at that point
    correct: true
  - text: Nothing, the switch is a catalog change
    correct: false
  - text: The table was dropped and had to be reloaded
    correct: false
  - text: The log was rewritten from the beginning
    correct: false
explain: "The switch has to make the table recoverable, which means logging everything in it. Loading unlogged and switching is only a saving if the table can stay unlogged, or if the one bulk write is cheaper than the per-row writes would have been."
```

```quiz
id: bl-freeze-rule
question: "Why does COPY ... WITH (FREEZE) insist that the table was created or truncated in the current transaction?"
options:
  - text: Because rows marked as frozen are visible to transactions that could not otherwise see them, which is only safe when nobody else can see the table yet
    correct: true
  - text: Because COPY needs the table to be empty to use the fast path
    correct: false
  - text: Because truncating resets the visibility map
    correct: false
  - text: Because the option is only implemented for new tables
    correct: false
explain: "Freezing says the rows are committed and the pages all-visible before the loading transaction has committed. That breaks the usual isolation rules, so the server limits it to a table the transaction itself created or emptied."
```

```quiz
id: bl-trigger-user
question: "What is the difference between ALTER TABLE ... DISABLE TRIGGER USER and DISABLE TRIGGER ALL?"
options:
  - text: USER switches off only the triggers somebody wrote; ALL also switches off the internal ones, including the ones enforcing foreign keys
    correct: true
  - text: USER applies to the current role only, ALL to every role
    correct: false
  - text: ALL also disables the triggers on other tables that reference this one
    correct: false
  - text: There is no difference, USER is an alias for ALL
    correct: false
explain: "A foreign key is enforced by a pair of internal triggers. Switching all triggers off takes those with them, so rows go in unchecked while the catalog still says the constraint is valid."
```

```quiz
id: bl-not-valid
question: "What does adding a foreign key as NOT VALID and then validating it buy over adding it the plain way?"
options:
  - text: The existing rows are checked in one pass instead of one lookup per row, and the constraint is enforced for new rows from the moment it is added
    correct: true
  - text: The existing rows are never checked
    correct: false
  - text: The constraint is cheaper to enforce afterwards
    correct: false
  - text: It avoids taking any lock on the table
    correct: false
explain: "NOT VALID separates the two jobs an ADD CONSTRAINT does. New rows are enforced immediately; the back check runs when you ask for it, as one join, and can be scheduled for a quiet moment."
```

```quiz
id: bl-mwm
question: "What does raising maintenance_work_mem buy during an index build, and what is the figure per?"
options:
  - text: A sort that stays in memory instead of spilling to temporary files, and the figure is per build and per parallel worker
    correct: true
  - text: A larger index, and the figure is per server
    correct: false
  - text: A faster scan of the table, and the figure is per session
    correct: false
  - text: Nothing at all, it only affects vacuum
    correct: false
explain: "A build sorts the keys. If the sort fits, nothing touches the disk and the temporary file counters stay still; if it does not, the sort spills and is read back. Four parallel workers can each use the full figure, so the memory a build can take is the setting times the workers."
```

```mistakes
- mistake: Disabling all triggers on a table to make a load faster
  fix: Disable only the user triggers. The ALL form takes the internal triggers that enforce foreign keys, so rows go in unchecked and the catalog still reports the constraint as validated - a later VALIDATE will not even look.
- mistake: Creating the indexes before loading the data
  fix: Load first, index afterwards. Every index on the table is maintained for every row during the load, in no particular order; built afterwards it is one sorted pass.
- mistake: Loading a large file with one INSERT statement per row from the client
  fix: Use COPY, or at least batch many rows into one statement inside one transaction. One statement per row pays a log record, a round trip and a commit for every row.
- mistake: Treating an unlogged table as a normal table that happens to be faster
  fix: Use it only for data you can rebuild. A crash truncates it to empty without warning, and it never reaches a standby.
- mistake: Expecting ALTER TABLE SET LOGGED to be a catalog change
  fix: Budget for it. The switch writes the whole table to the log, so the saving from loading unlogged is only real if the table can stay unlogged.
- mistake: Reaching for COPY FREEZE on a table other sessions can already see
  fix: Keep it for a table the same transaction created or truncated, which is what the server insists on. Frozen rows are visible to transactions that should not see them yet.
- mistake: Finishing a large load without a vacuum and an analyse
  fix: Run both. The vacuum sets the visibility map the load left unset, and without the analyse the planner is working from statistics that predate the data.
- mistake: Raising maintenance_work_mem in the configuration file and leaving it there
  fix: Raise it for the session that builds the indexes. It is per build and per parallel worker, so a global figure is multiplied by every concurrent build on the server.
- mistake: Measuring a load once and quoting the number
  fix: Measure it twice, and measure the log bytes as well. A checkpoint landing inside one run, or a cache that was warm for the second, moves a timing far more than the strategy does.
- mistake: Disabling a trigger for the load and never doing its work
  fix: Decide before you disable it. The rows the trigger would have written are not queued anywhere, so if they are needed they have to be produced by one statement after the load.
```

## Practice

Three loads, each done the cheap way, each proved from the catalog rather than from a clock.

```task
id: xb-order
title: "The order that wins"
goal: |
  Work in `/home/learner/lab/bl-lab/order`. The setup has made `/var/lib/postgresql/xbload`
  writable by you and owned by the server, put a five thousand row CSV in it as `rows.csv` with
  columns id, label and day and no header, and dropped any table left from before.

  Load it the cheap way, in this order - create the table, copy the rows in, build the index, then
  vacuum and analyse - and prove each step.

  Write four files:

  1. `order.txt`: four lines, the command tags of the four statements in the order you ran them.
  2. `rows.txt`: one line, pipe separated - the row count, the earliest day and the latest day.
  3. `idx.txt`: one line, pipe separated - how many indexes the table has and the name of the one index.
  4. `stats.txt`: one line, pipe separated - whether the row estimate in the catalog is five thousand and whether any page is marked all-visible.
folder: /home/learner/lab/bl-lab/order
setup: |
  mkdir -p /home/learner/lab/bl-lab/order
  rm -f /home/learner/lab/bl-lab/order/*.txt
  sudo install -d -o postgres -g learner -m 775 /var/lib/postgresql/xbload
  psql -q -c "DROP TABLE IF EXISTS xo_t"
  psql -q -c "COPY (select i, substr(md5(i::text), 1, 8), date '2026-01-01' + (i % 365) from generate_series(1, 5000) i) TO '/var/lib/postgresql/xbload/rows.csv' WITH (FORMAT csv)"
hints:
  - 'The table needs three columns to match the file - an integer, a text label and a date.'
  - 'The four tags are CREATE TABLE, COPY 5000, CREATE INDEX and VACUUM, and a double angle bracket appends each one to the same file.'
  - 'The catalog columns are reltuples and relallvisible in pg_class, and pg_index has one row per index with indrelid pointing at the table.'
checks:
  - name: The four steps, in the cheap order
    run: cd /home/learner/lab/bl-lab/order && test -s order.txt && cat order.txt
    expect: |
      CREATE TABLE
      COPY 5000
      CREATE INDEX
      VACUUM
  - name: The rows arrived and span the year
    run: cd /home/learner/lab/bl-lab/order && test -s rows.txt && cat rows.txt
    expect: "5000|2026-01-01|2026-12-31"
  - name: One index, built after the load
    run: cd /home/learner/lab/bl-lab/order && test -s idx.txt && cat idx.txt
    expect: "1|xo_t_day_idx"
  - name: The catalog knows the table
    run: cd /home/learner/lab/bl-lab/order && test -s stats.txt && cat stats.txt
    expect: "t|t"
solution: |
  cd ~/lab/bl-lab/order
  psql -c "CREATE TABLE xo_t (id int, label text, day date)" > order.txt
  psql -c "COPY xo_t FROM '/var/lib/postgresql/xbload/rows.csv' WITH (FORMAT csv)" >> order.txt
  psql -c "CREATE INDEX xo_t_day_idx ON xo_t (day)" >> order.txt
  psql -c "VACUUM (ANALYZE) xo_t" >> order.txt
  psql -tA -F '|' -c "select count(*), min(day), max(day) from xo_t" > rows.txt
  psql -tA -F '|' -c "select (select count(*) from pg_index where indrelid = 'xo_t'::regclass), (select relname from pg_class where relname = 'xo_t_day_idx')" > idx.txt
  psql -tA -F '|' -c "select reltuples = 5000, relallvisible > 0 from pg_class where relname = 'xo_t'" > stats.txt
  cat order.txt rows.txt idx.txt stats.txt
```

```task
id: xb-unlogged
title: "Unlogged, then logged, then frozen"
goal: |
  Work in `/home/learner/lab/bl-lab/unlogged`. The setup has made `/var/lib/postgresql/xbload`
  writable by you and owned by the server, put the same five thousand row CSV in it as `rows.csv`,
  and dropped any table left from before.

  Load the file into an unlogged table, read its persistence out of the catalog, switch it to
  logged and read it again. Then try COPY with the FREEZE option on its own, collect the refusal,
  and do it properly inside one transaction.

  Write four files:

  1. `persist.txt`: two lines - the persistence character of the table while it is unlogged, then after the switch.
  2. `refusal.txt`: one line, the first line of the error a FREEZE outside a transaction block gives.
  3. `frozen.txt`: two lines - whether any page is marked all-visible after the plain load and an
     analyse, then the same answer after the frozen load and an analyse.
  4. `rows.txt`: one line, the row count after the frozen load.
folder: /home/learner/lab/bl-lab/unlogged
setup: |
  mkdir -p /home/learner/lab/bl-lab/unlogged
  rm -f /home/learner/lab/bl-lab/unlogged/*.txt
  sudo install -d -o postgres -g learner -m 775 /var/lib/postgresql/xbload
  psql -q -c "DROP TABLE IF EXISTS xu_t"
  psql -q -c "COPY (select i, substr(md5(i::text), 1, 8), date '2026-01-01' + (i % 365) from generate_series(1, 5000) i) TO '/var/lib/postgresql/xbload/rows.csv' WITH (FORMAT csv)"
hints:
  - 'CREATE UNLOGGED TABLE takes the keyword between CREATE and TABLE, and relpersistence in pg_class is one character.'
  - 'The refusal comes from running the FREEZE copy on its own; send the error through head -1 to keep the first line only.'
  - 'The working form is one psql argument holding BEGIN, TRUNCATE, the COPY with FREEZE, and COMMIT separated by semicolons.'
  - 'relallvisible in pg_class is the count of pages known to be all-visible, and an analyse is what recounts it.'
checks:
  - name: Unlogged, then logged
    run: cd /home/learner/lab/bl-lab/unlogged && test -s persist.txt && cat persist.txt
    expect: |
      u
      p
  - name: The refusal names the reason
    run: cd /home/learner/lab/bl-lab/unlogged && test -s refusal.txt && cat refusal.txt
    expect: 'ERROR:  cannot perform COPY FREEZE because the table was not created or truncated in the current subtransaction'
  - name: The frozen load marked the pages, the plain one did not
    run: cd /home/learner/lab/bl-lab/unlogged && test -s frozen.txt && cat frozen.txt
    expect: |
      f
      t
  - name: The rows are all there
    run: cd /home/learner/lab/bl-lab/unlogged && test -s rows.txt && cat rows.txt
    expect: "5000"
solution: |
  cd ~/lab/bl-lab/unlogged
  psql -q -c "CREATE UNLOGGED TABLE xu_t (id int, label text, day date)"
  psql -q -c "COPY xu_t FROM '/var/lib/postgresql/xbload/rows.csv' WITH (FORMAT csv)"
  psql -tA -c "select relpersistence from pg_class where relname = 'xu_t'" > persist.txt
  psql -q -c "ANALYZE xu_t"
  psql -tA -c "select relallvisible > 0 from pg_class where relname = 'xu_t'" > frozen.txt
  psql -q -c "ALTER TABLE xu_t SET LOGGED"
  psql -tA -c "select relpersistence from pg_class where relname = 'xu_t'" >> persist.txt
  psql -c "COPY xu_t FROM '/var/lib/postgresql/xbload/rows.csv' WITH (FORMAT csv, FREEZE)" 2>&1 | head -1 > refusal.txt
  psql -q -c "BEGIN; TRUNCATE xu_t; COPY xu_t FROM '/var/lib/postgresql/xbload/rows.csv' WITH (FORMAT csv, FREEZE); COMMIT"
  psql -q -c "ANALYZE xu_t"
  psql -tA -c "select relallvisible > 0 from pg_class where relname = 'xu_t'" >> frozen.txt
  psql -tA -c "select count(*) from xu_t" > rows.txt
  cat persist.txt refusal.txt frozen.txt rows.txt
```

```task
id: xb-checks-off
title: "The checks that fire per row"
goal: |
  Work in `/home/learner/lab/bl-lab/checks`. The setup has dropped any table, function or trigger
  left from before.

  Build a parent table `xc_p` holding the numbers one to three hundred and sixty-five, a child
  table `xc_c` with an id and a day_id, and an audit table `xc_audit`. Then do two things.

  First the constraint. Load two thousand child rows with no foreign key in place, add the key as
  NOT VALID, read the validated flag, validate it, and read the flag again. Then try a child row
  whose parent does not exist and collect the refusal.

  Second the trigger. Put an AFTER INSERT row trigger on `xc_c` that writes the id into
  `xc_audit`, load two thousand more rows, count both tables, disable the user triggers, empty and
  reload, count both tables again, and switch the trigger back on.

  Write four files:

  1. `valid.txt`: two lines - the validated flag before and after the validation.
  2. `refusal.txt`: one line, the first line of the error the orphan row gives.
  3. `audit.txt`: two lines, each pipe separated - the child count and the audit count with the trigger on, then with it disabled.
  4. `tg.txt`: one line, pipe separated - the trigger name and its enabled character after you switch it back on.
folder: /home/learner/lab/bl-lab/checks
setup: |
  mkdir -p /home/learner/lab/bl-lab/checks
  rm -f /home/learner/lab/bl-lab/checks/*.txt
  psql -q -c "DROP TABLE IF EXISTS xc_c, xc_p, xc_audit" -c "DROP FUNCTION IF EXISTS xc_log()"
hints:
  - 'The flag is convalidated in pg_constraint, and conrelid can be compared against a table name cast to regclass.'
  - 'ALTER TABLE ... DISABLE TRIGGER USER leaves the internal triggers alone, and tgenabled in pg_trigger is O for the normal setting and D for disabled.'
  - 'Count both tables in one line with two scalar subqueries, and append the second line to the same file.'
checks:
  - name: Not valid, then valid
    run: cd /home/learner/lab/bl-lab/checks && test -s valid.txt && cat valid.txt
    expect: |
      f
      t
  - name: The orphan row is refused
    run: cd /home/learner/lab/bl-lab/checks && test -s refusal.txt && cat refusal.txt
    expect: 'ERROR:  insert or update on table "xc_c" violates foreign key constraint "xc_c_fk"'
  - name: The trigger fired, then did not
    run: cd /home/learner/lab/bl-lab/checks && test -s audit.txt && cat audit.txt
    expect: |
      2000|2000
      2000|0
  - name: The trigger is back on
    run: cd /home/learner/lab/bl-lab/checks && test -s tg.txt && cat tg.txt
    expect: "xc_c_audit|O"
solution: |
  cd ~/lab/bl-lab/checks
  psql -q -c "CREATE TABLE xc_p (id int primary key)" -c "INSERT INTO xc_p select i from generate_series(1, 365) i"
  psql -q -c "CREATE TABLE xc_c (id int, day_id int)" -c "CREATE TABLE xc_audit (id int)"
  psql -q -c "INSERT INTO xc_c select i, 1 + (i % 365) from generate_series(1, 2000) i"
  psql -q -c "ALTER TABLE xc_c ADD CONSTRAINT xc_c_fk FOREIGN KEY (day_id) REFERENCES xc_p (id) NOT VALID"
  psql -tA -c "select convalidated from pg_constraint where conrelid = 'xc_c'::regclass" > valid.txt
  psql -q -c "ALTER TABLE xc_c VALIDATE CONSTRAINT xc_c_fk"
  psql -tA -c "select convalidated from pg_constraint where conrelid = 'xc_c'::regclass" >> valid.txt
  psql -c "INSERT INTO xc_c VALUES (999999, 99999)" 2>&1 | head -1 > refusal.txt
  psql -q -c "CREATE FUNCTION xc_log() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN INSERT INTO xc_audit (id) VALUES (NEW.id); RETURN NEW; END'"
  psql -q -c "CREATE TRIGGER xc_c_audit AFTER INSERT ON xc_c FOR EACH ROW EXECUTE FUNCTION xc_log()"
  psql -q -c "TRUNCATE xc_c, xc_audit" -c "INSERT INTO xc_c select i, 1 + (i % 365) from generate_series(1, 2000) i"
  psql -tA -F '|' -c "select (select count(*) from xc_c), (select count(*) from xc_audit)" > audit.txt
  psql -q -c "ALTER TABLE xc_c DISABLE TRIGGER USER"
  psql -q -c "TRUNCATE xc_c, xc_audit" -c "INSERT INTO xc_c select i, 1 + (i % 365) from generate_series(1, 2000) i"
  psql -tA -F '|' -c "select (select count(*) from xc_c), (select count(*) from xc_audit)" >> audit.txt
  psql -q -c "ALTER TABLE xc_c ENABLE TRIGGER USER"
  psql -tA -F '|' -c "select tgname, tgenabled from pg_trigger where tgrelid = 'xc_c'::regclass and not tgisinternal" > tg.txt
  cat valid.txt refusal.txt audit.txt tg.txt
```
