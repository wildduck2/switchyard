---
id: temporary-and-unlogged
title: "Temporary and unlogged tables"
summary: "Two clauses that buy speed by giving up a promise. The per-session schema a temporary table hides in, the three things that can happen to it at commit, the write-ahead log an unlogged table never writes, the extra file on disk that empties it after a crash, what the switch between logged and unlogged costs, the foreign keys both kinds refuse, and the same trade in SQLite and MySQL."
minutes: 35
objectives:
  - Create a temporary table and find the per-session schema it lives in
  - Say which sessions can see a temporary table and when it disappears
  - Choose between the three ON COMMIT behaviours
  - Measure the write-ahead log an unlogged table does not write
  - Prove what an unlogged table loses when the server stops without warning
  - Move a table between logged and unlogged, and name the refusals each kind brings
sources:
  - title: "PostgreSQL CREATE TABLE"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
  - title: "PostgreSQL reliability and the write-ahead log"
    url: https://www.postgresql.org/docs/18/wal-intro.html
resources:
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
    kind: reference
  - title: "PostgreSQL pg_ctl"
    url: https://www.postgresql.org/docs/18/app-pg-ctl.html
    kind: reference
  - title: "PostgreSQL initdb"
    url: https://www.postgresql.org/docs/18/app-initdb.html
    kind: reference
---

An ordinary table makes two promises. It is there for everyone who connects, and it is still there
after the power goes out. Both promises cost work: the rows go through shared buffers so other
sessions can see them, and every change is written twice, once into the write-ahead log and once
into the table's own file.

Two words in `CREATE TABLE` let you hand a promise back. `TEMPORARY` gives up sharing and survival
together: the table belongs to one session and goes away with it. `UNLOGGED` keeps the sharing and
gives up the crash: the table is visible to everyone and is emptied if the server ever stops without
getting its last changes to disk. Neither is a tuning knob you turn on and hope. Each one is a
decision about what you are willing to lose.

## A table nobody else can see

Start with a permanent table for contrast, then make a temporary one. Every `psql` invocation is a
new session, so the whole demonstration has to happen inside one of them. A single `psql` reading
several statements from standard input is one session:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tu_perm CASCADE"
$ psql -q -c "CREATE TABLE tu_perm (a int)"
$ psql -q -c "INSERT INTO tu_perm VALUES (1)"
$ printf 'CREATE TEMP TABLE tu_t (a int);\nINSERT INTO tu_t VALUES (1), (2);\nSELECT * FROM tu_t;\n' | psql
CREATE TABLE
INSERT 0 2
 a
---
 1
 2
(2 rows)
```

`TEMP` and `TEMPORARY` are the same word. Several `-c` flags are one session too, which is the
shorter way to show the same thing:

```console runnable
$ psql -c "CREATE TEMP TABLE tu_t (a int)" -c "SELECT count(*) FROM tu_t"
CREATE TABLE
 count
-------
     0
(1 row)
```

The next `psql` is a different session, and for it the table never existed:

```console runnable
$ psql -c "SELECT * FROM tu_t"
ERROR:  relation "tu_t" does not exist
LINE 1: SELECT * FROM tu_t
                      ^
```

Nothing was dropped. The session ended, and the server deleted the table with it. That is the whole
lifetime rule: a temporary table lives exactly as long as the connection that created it.

## The schema it lives in

A temporary table is not hidden by magic. It is an ordinary table in a schema of its own, created
for the session on first use and named after the backend slot the session got:

```console runnable
$ psql -c "CREATE TEMP TABLE tu_t (a int)" -c "\d tu_t"
CREATE TABLE
              Table "pg_temp_53.tu_t"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 a      | integer |           |          |
```

The number is this session's, and yours will be a different one. Two things in the catalog say what
kind of table it is: `relpersistence` is `t`, and the namespace is the one `pg_my_temp_schema`
returns for the session asking:

```console runnable
$ printf "CREATE TEMP TABLE tu_t (a int);\nselect relname, relpersistence, relnamespace::regnamespace = pg_my_temp_schema()::regnamespace as mine from pg_class where relname = 'tu_t';\n" | psql -tA -F '|'
CREATE TABLE
tu_t|t|t
```

That schema is also why the table is found without being qualified. The search path a session
actually uses puts the temporary schema in front of everything, which `current_schemas(true)` shows
by including the implicit entries:

```console runnable
$ printf 'CREATE TEMP TABLE tu_t (a int);\nselect array_length(current_schemas(true), 1) as schemas, (current_schemas(true))[1] = pg_my_temp_schema()::regnamespace::text as temp_first;\n' | psql -tA -F '|'
CREATE TABLE
3|t
```

Three schemas, and the first one is this session's temporary schema. A session that has not created
a temporary table yet has no temporary schema at all, and `pg_my_temp_schema` returns the zero OID:

```console runnable
$ psql -tAc "select pg_my_temp_schema()"
0
```

## It shadows a permanent table of the same name

Because the temporary schema is searched first, a temporary table with the same name as a permanent
one wins every unqualified mention of that name:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tu_shadow CASCADE"
$ psql -q -c "CREATE TABLE tu_shadow (a text)"
$ psql -q -c "INSERT INTO tu_shadow VALUES ('permanent')"
$ printf "CREATE TEMP TABLE tu_shadow (a text);\nINSERT INTO tu_shadow VALUES ('temporary');\nSELECT a FROM tu_shadow;\nSELECT a FROM public.tu_shadow;\nSET search_path = public, pg_temp;\nSELECT a FROM tu_shadow;\n" | psql -tA
CREATE TABLE
INSERT 0 1
temporary
permanent
SET
permanent
```

Three readings of one name. Unqualified, it is the temporary table. Qualified with `public`, it is
the permanent one. And naming `pg_temp` explicitly in the search path, after `public`, moves the
temporary schema behind it and makes the unqualified name mean the permanent table again. That last
form is the fix when a temporary table in a session has started shadowing something you meant to
read, and it is also the reason a function that must not be fooled by a caller's temporary tables
sets its own `search_path`.

## Where you cannot put one

The temporary schema is not a schema you choose. Asking for a temporary table anywhere else is
refused outright:

```console runnable
$ psql -c "CREATE TEMP TABLE public.tu_nope (a int)"
ERROR:  cannot create temporary relation in non-temporary schema
LINE 1: CREATE TEMP TABLE public.tu_nope (a int)
                          ^
```

Two spellings from the standard are accepted and mean nothing here. `LOCAL` is silently ignored,
because every temporary table in PostgreSQL is local to its session, and `GLOBAL` earns a warning:

```console runnable
$ psql -c "CREATE GLOBAL TEMP TABLE tu_g (a int)"
WARNING:  GLOBAL is deprecated in temporary table creation
LINE 1: CREATE GLOBAL TEMP TABLE tu_g (a int)
               ^
CREATE TABLE
```

And the two words cannot be combined. They sit in the same slot of the grammar, so asking for both
is a syntax error rather than a refusal:

```console runnable
$ psql -c "CREATE UNLOGGED TEMP TABLE tu_ut (a int)"
ERROR:  syntax error at or near "TEMP"
LINE 1: CREATE UNLOGGED TEMP TABLE tu_ut (a int)
                        ^
```

That is not a gap. A temporary table already writes nothing about its rows to the write-ahead log,
which is the whole of what `UNLOGGED` buys.

## Three things that can happen at commit

`ON COMMIT PRESERVE ROWS` is the default and keeps everything until the session ends.
`ON COMMIT DELETE ROWS` empties the table at every commit, which is what a scratch table used once
per transaction wants:

```console runnable
$ printf 'BEGIN;\nCREATE TEMP TABLE tu_d (a int) ON COMMIT DELETE ROWS;\nINSERT INTO tu_d VALUES (1);\nSELECT count(*) FROM tu_d;\nCOMMIT;\nSELECT count(*) FROM tu_d;\n' | psql -tA
BEGIN
CREATE TABLE
INSERT 0 1
1
COMMIT
0
```

The row was there inside the transaction and gone after it. The table itself is still there.
`ON COMMIT DROP` takes the table too:

```console runnable
$ printf 'BEGIN;\nCREATE TEMP TABLE tu_dr (a int) ON COMMIT DROP;\nSELECT count(*) FROM tu_dr;\nCOMMIT;\nSELECT count(*) FROM tu_dr;\n' | psql -tA
BEGIN
CREATE TABLE
0
COMMIT
ERROR:  relation "tu_dr" does not exist
LINE 1: SELECT count(*) FROM tu_dr;
                             ^
```

Outside a transaction that clause is a trap. Each statement is its own transaction, so the create
commits immediately and takes the table with it:

```console runnable
$ printf 'CREATE TEMP TABLE tu_dr2 (a int) ON COMMIT DROP;\nSELECT count(*) FROM tu_dr2;\n' | psql -tA
CREATE TABLE
ERROR:  relation "tu_dr2" does not exist
LINE 1: SELECT count(*) FROM tu_dr2;
                             ^
```

The `CREATE TABLE` tag is honest: the table was created, and then the commit at the end of that one
statement dropped it again.

## Nothing about it is automatic

Autovacuum cannot see into another session's temporary schema, so it never analyses or vacuums a
temporary table. The statistics stay at the never-analysed marker until you run `ANALYZE` yourself,
in the session that owns the table:

```console runnable
$ printf "CREATE TEMP TABLE tu_s (a int);\nINSERT INTO tu_s SELECT g FROM generate_series(1, 5000) g;\nselect reltuples from pg_class where oid = 'tu_s'::regclass;\nANALYZE tu_s;\nselect reltuples from pg_class where oid = 'tu_s'::regclass;\n" | psql -tA
CREATE TABLE
INSERT 0 5000
-1
ANALYZE
5000
```

That is the single most expensive thing people forget about temporary tables. A scratch table is
usually built and then joined to something in the next statement, and the planner is working from a
guess until somebody analyses it. [[explain-and-the-planner]] has what the guess looks like.

It is a real file either way, named after the backend slot rather than the relfilenode alone:

```console runnable
$ printf "CREATE TEMP TABLE tu_s (a int);\nselect pg_relation_filepath('tu_s');\n" | psql -tA
CREATE TABLE
base/16385/t69_29432
```

The `t` and the number after it are the backend slot that owns the table, which is why two sessions
can both have a `tu_s` without colliding on disk. What is different is where the pages are cached:
temporary tables use a private pool sized by `temp_buffers` instead of shared buffers, so one
session's scratch work cannot evict another session's hot pages:

```console runnable
$ psql -tA -F '|' -c "select name, setting, unit from pg_settings where name in ('temp_buffers', 'temp_file_limit') order by name"
temp_buffers|1024|8kB
temp_file_limit|-1|kB
```

A thousand and twenty-four blocks of eight kilobytes is eight megabytes per session, allocated as
needed. `temp_file_limit` is a different thing with a confusing name: it caps the temporary *files*
a query spills for sorts and hashes, not the temporary tables you create.

## Foreign keys refuse to cross the line

A constraint has to be checked against something that exists for as long as the constraint does. A
temporary table and a permanent one do not agree about that, so the server refuses both directions:

```console runnable
$ psql -c "CREATE TEMP TABLE tu_kid (a int REFERENCES tu_perm(a))"
ERROR:  constraints on temporary tables may reference only temporary tables
```

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tu_pkid CASCADE"
$ printf 'CREATE TEMP TABLE tu_par (a int PRIMARY KEY);\nCREATE TABLE tu_pkid (a int REFERENCES tu_par(a));\n' | psql
CREATE TABLE
ERROR:  constraints on permanent tables may reference only permanent tables
```

Two temporary tables in the same session can reference each other, and that is the only crossing
allowed. [[constraints]] has the rest of what a foreign key wants.

## The other half of the trade

An unlogged table is permanent in every way a temporary table is not. Every session sees it, it
survives disconnects and clean restarts, it is in the `public` schema, it takes indexes and
constraints. The one thing it gives up is the write-ahead log, and `psql` says so in the header of
the table description:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tu_u CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS tu_p CASCADE"
$ psql -c "CREATE UNLOGGED TABLE tu_u (a int PRIMARY KEY, t text)"
CREATE TABLE
$ psql -c "CREATE TABLE tu_p (a int PRIMARY KEY, t text)"
CREATE TABLE
$ psql -c "\d tu_u"
           Unlogged table "public.tu_u"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 a      | integer |           | not null |
 t      | text    |           |          |
Indexes:
    "tu_u_pkey" PRIMARY KEY, btree (a)
```

In the catalog it is one letter, `relpersistence` of `u` against `p` for a plain table, and
everything the table brought with it inherits that letter. The primary key's index is unlogged:

```console runnable
$ psql -tA -F '|' -c "select relname, relkind, relpersistence from pg_class where relname in ('tu_u', 'tu_u_pkey', 'tu_p', 'tu_p_pkey') order by relname"
tu_p|r|p
tu_p_pkey|i|p
tu_u|r|u
tu_u_pkey|i|u
```

So is the TOAST table that holds the long values of that `text` column:

```console runnable
$ psql -tA -F '|' -c "select c.relname, t.relpersistence from pg_class c join pg_class t on t.oid = c.reltoastrelid where c.relname in ('tu_u', 'tu_p') order by c.relname"
tu_p|p
tu_u|u
```

That matters more than it looks. There is no way to have a logged table with an unlogged index, or
an unlogged table whose long strings are safe. The whole relation, with its index and its overflow,
is in or out together.

## The extra file that does the emptying

An unlogged relation gets a second file next to its own, the initialization fork, with `_init` on
the end of the name. For a table it is empty, and for an index it holds the one page an empty index
needs:

```console runnable
$ psql -tA -c "select (pg_stat_file(pg_relation_filepath('tu_u') || '_init')).size"
0
$ psql -tA -c "select (pg_stat_file(pg_relation_filepath('tu_u_pkey') || '_init')).size"
8192
```

That is the whole recovery plan for an unlogged relation: after a crash the server does not replay
anything into it, it copies the init fork over the main file and the relation is an empty, valid
table again. A logged table has no such file, which a listing of the database directory confirms by
finding nothing with that name:

```console runnable
$ psql -tAc "select count(*) from pg_ls_dir('base/' || (select oid from pg_database where datname = current_database())) f where f = (select relfilenode || '_init' from pg_class where relname = 'tu_u')"
1
$ psql -tAc "select count(*) from pg_ls_dir('base/' || (select oid from pg_database where datname = current_database())) f where f = (select relfilenode || '_init' from pg_class where relname = 'tu_p')"
0
```

[[physical-storage]] has the other forks a relation can have.

## What the log does not get

Now measure it. `pg_current_wal_lsn` is the position the write-ahead log has reached, and
`pg_wal_lsn_diff` turns two positions into bytes. The same twenty thousand rows go into a logged
table, an unlogged table and a temporary table, in one session, with the log position read between
each:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tu_lg CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS tu_ul CASCADE"
$ psql -q -c "CREATE TABLE tu_lg (a int, t text)"
$ psql -q -c "CREATE UNLOGGED TABLE tu_ul (a int, t text)"
$ printf "CREATE TEMP TABLE tu_tp (a int, t text);\nselect pg_current_wal_lsn() as b1 \\\\gset\nINSERT INTO tu_lg SELECT g, repeat('x', 40) FROM generate_series(1, 20000) g;\nselect pg_wal_lsn_diff(pg_current_wal_lsn(), :'b1') as logged \\\\gset\nselect pg_current_wal_lsn() as b2 \\\\gset\nINSERT INTO tu_ul SELECT g, repeat('x', 40) FROM generate_series(1, 20000) g;\nselect pg_wal_lsn_diff(pg_current_wal_lsn(), :'b2') as unlogged \\\\gset\nselect pg_current_wal_lsn() as b3 \\\\gset\nINSERT INTO tu_tp SELECT g, repeat('x', 40) FROM generate_series(1, 20000) g;\nselect (:logged / 1048576.0)::numeric(5,1) as logged_mb, :unlogged as unlogged_bytes, pg_wal_lsn_diff(pg_current_wal_lsn(), :'b3') < 1024 as temp_under_1kb;\n" | psql -tA -F '|'
CREATE TABLE
INSERT 0 20000
INSERT 0 20000
INSERT 0 20000
2.0|0|t
```

Two megabytes of write-ahead log for the logged table. Not one byte for the unlogged one. The
temporary table is in the same position as the unlogged one: the handful of bytes the measurement
allows for is other work on the server, not the rows.

The rows themselves take exactly as much room on disk either way. Nothing is compressed or skipped,
the writing is the same writing:

```console runnable
$ psql -tAc "select pg_relation_size('tu_lg') = pg_relation_size('tu_ul') as same_size"
t
```

## And what that buys

Those two megabytes are work: a second copy of every row, written and flushed in front of the first
one. Turn on timing and load ten times as many rows into each table to see it:

```console runnable
$ psql -q -c "TRUNCATE tu_lg"
$ psql -q -c "TRUNCATE tu_ul"
$ printf "\\\\timing on\nINSERT INTO tu_lg SELECT g, repeat('x', 40) FROM generate_series(1, 200000) g;\nINSERT INTO tu_ul SELECT g, repeat('x', 40) FROM generate_series(1, 200000) g;\n" | psql
Timing is on.
INSERT 0 200000
Time: 82.885 ms
INSERT 0 200000
Time: 53.540 ms
```

Your numbers will be different ones, and the gap is the part that repeats: the unlogged insert runs
in roughly two thirds of the time, and the ratio grows when the write-ahead log is on a disk that is
busy with anything else. That is the entire performance case for unlogged tables, and it is a real
one for staging tables, import scratch space and derived data you can rebuild. It is not a reason to
reach for them anywhere else, as the next section shows.

## The crash

The claim to test is that an unlogged table comes back empty. Doing that to the server this course
runs on would be rude, so build a second one. `initdb` makes a cluster anywhere you can write, and
`pg_ctl` starts it on a port of its own:

```console runnable
$ export PATH=/usr/lib/postgresql/18/bin:$PATH
$ rm -rf ~/lab/crash
$ initdb -D ~/lab/crash -U learner --auth=trust
The files belonging to this database system will be owned by user "learner".
This user must also own the server process.

The database cluster will be initialized with locale "C".
The default database encoding has accordingly been set to "SQL_ASCII".
The default text search configuration will be set to "english".

Data page checksums are enabled.

creating directory /home/learner/lab/crash ... ok
creating subdirectories ... ok
selecting dynamic shared memory implementation ... posix
selecting default "max_connections" ... 100
selecting default "shared_buffers" ... 128MB
selecting default time zone ... Etc/UTC
creating configuration files ... ok
running bootstrap script ... ok
performing post-bootstrap initialization ... ok
syncing data to disk ... ok

Success. You can now start the database server using:

    pg_ctl -D /home/learner/lab/crash -l logfile start

$ pg_ctl -D ~/lab/crash -o "-p 5433 -k $HOME/lab/crash" -l ~/lab/crash/server.log start > /dev/null
$ pg_isready -h ~/lab/crash -p 5433 -d postgres
/home/learner/lab/crash:5433 - accepting connections
```

The `-k` option puts the socket inside the cluster directory, because the default socket directory
belongs to the packaged server. `pg_ctl start` waits for the server to be ready before it returns,
so there is nothing to sleep for; `pg_isready` is the proof. Now two tables and a thousand rows in
each:

```console runnable
$ psql -h ~/lab/crash -p 5433 -d postgres -q -c "CREATE TABLE keeps (a int)" -c "CREATE UNLOGGED TABLE loses (a int)"
$ psql -h ~/lab/crash -p 5433 -d postgres -c "INSERT INTO keeps SELECT g FROM generate_series(1, 1000) g" -c "INSERT INTO loses SELECT g FROM generate_series(1, 1000) g"
INSERT 0 1000
INSERT 0 1000
$ psql -h ~/lab/crash -p 5433 -d postgres -tA -F '|' -c "select (select count(*) from keeps) as keeps, (select count(*) from loses) as loses"
1000|1000
```

A thousand rows in each, and nothing has been flushed deliberately. `pg_ctl -m immediate` is the
switch that makes this a crash rather than a shutdown: the server stops without a checkpoint and
without writing out its buffers, exactly as it would if the machine lost power:

```console runnable
$ pg_ctl -D ~/lab/crash -m immediate stop > /dev/null
$ pg_isready -h ~/lab/crash -p 5433 -d postgres
/home/learner/lab/crash:5433 - no response
$ pg_ctl -D ~/lab/crash -o "-p 5433 -k $HOME/lab/crash" -l ~/lab/crash/server.log start > /dev/null
$ psql -h ~/lab/crash -p 5433 -d postgres -tA -F '|' -c "select (select count(*) from keeps) as keeps, (select count(*) from loses) as loses"
1000|0
```

There it is. The logged table has all thousand rows, replayed out of the write-ahead log by a
recovery the server ran before it accepted a single connection. The unlogged table is empty, and no
error was raised anywhere: the table is fine, the rows are gone. The server's own log says what it
did:

```console runnable
$ grep -o 'not properly shut down.*' ~/lab/crash/server.log
not properly shut down; automatic recovery in progress
$ grep -c 'redo starts at' ~/lab/crash/server.log
1
```

The rows are the half of this everybody quotes. The other half is the counters, and it is the half
that bites. Make two sequences in the same cluster, one of each kind, and take three values from
each:

```console runnable
$ psql -h ~/lab/crash -p 5433 -d postgres -q -c "CREATE UNLOGGED SEQUENCE us" -c "CREATE SEQUENCE ls"
$ psql -h ~/lab/crash -p 5433 -d postgres -tA -F '|' -c "select nextval('us'), nextval('us'), nextval('us'), nextval('ls'), nextval('ls'), nextval('ls')"
1|2|3|1|2|3
$ psql -h ~/lab/crash -p 5433 -d postgres -tA -F '|' -c "select (select last_value from us) as unlogged, (select last_value from ls) as logged"
3|3
```

Both sit at three. Stop the server the hard way a second time, bring it back, and read them again:

```console runnable
$ pg_ctl -D ~/lab/crash -m immediate stop > /dev/null
$ pg_ctl -D ~/lab/crash -o "-p 5433 -k $HOME/lab/crash" -l ~/lab/crash/server.log start > /dev/null
$ psql -h ~/lab/crash -p 5433 -d postgres -tA -F '|' -c "select (select last_value from us) as unlogged, (select last_value from ls) as logged"
1|33
$ psql -h ~/lab/crash -p 5433 -d postgres -tA -F '|' -c "select nextval('us'), nextval('ls')"
1|34
```

They moved in opposite directions. The logged sequence jumped forward to thirty-three, because
every time the server touches a logged sequence it writes a record claiming the next thirty-two
values, and recovery believes the claim: the next value is thirty-four, and three to thirty-three
are burnt. Values lost that way are an accounting detail, and nothing in the database is wrong
afterwards.

The unlogged one went backward to one, because its one page was never logged, and recovery put the
init fork's fresh copy of that page there, exactly as it did for the table. Its next value is one,
and one, two and three have already been handed out. That is the hazard worth carrying out of this
lesson: a crash makes a logged sequence skip and an unlogged sequence repeat, and the repeat is a
duplicate key in whatever table was counting on it.

A clean shutdown is a different story. The server writes a final checkpoint, which flushes the
unlogged table's pages like everything else, so the rows are still there when it comes back:

```console runnable
$ psql -h ~/lab/crash -p 5433 -d postgres -q -c "INSERT INTO loses SELECT g FROM generate_series(1, 1000) g"
$ pg_ctl -D ~/lab/crash restart -o "-p 5433 -k $HOME/lab/crash" -l ~/lab/crash/server.log > /dev/null
$ psql -h ~/lab/crash -p 5433 -d postgres -tA -F '|' -c "select (select count(*) from keeps) as keeps, (select count(*) from loses) as loses"
1000|1000
$ pg_ctl -D ~/lab/crash stop > /dev/null
$ rm -rf ~/lab/crash
```

So an unlogged table is not volatile in the way a memory table is. It survives restarts, backups of
the file system taken while the server is down, and every disconnect. What it does not survive is
one unclean stop, and that includes the one you did not plan. The same mechanism means an unlogged
table is empty on a physical replica and empty in anything restored from a base backup, because
neither of those has the rows: [[replication]] and [[backup-and-restore]] have what arrives instead.
[[durability-and-recovery]] has the rest of what recovery replays.

## Turning it on and off

`ALTER TABLE` moves a table between the two, and keeps the rows:

```console runnable
$ printf "select pg_relation_size('tu_ul') as size \\\\gset\nselect pg_current_wal_lsn() as b \\\\gset\nALTER TABLE tu_ul SET LOGGED;\nselect pg_wal_lsn_diff(pg_current_wal_lsn(), :'b') > :size as wal_got_the_whole_table;\n" | psql -tA
ALTER TABLE
t
```

Switching a fifteen-megabyte table to logged wrote more than fifteen megabytes of write-ahead log,
because every page of it, and of every index on it, has to go into the log before any of it can be
called durable. The table was rewritten to do that, and the init fork is gone:

```console runnable
$ psql -tAc "select count(*) from pg_ls_dir('base/' || (select oid from pg_database where datname = current_database())) f where f = (select relfilenode || '_init' from pg_class where relname = 'tu_ul')"
0
```

Going back the other way is a rewrite too, and this time the `relfilenode` is the proof:

```console runnable
$ printf "select relfilenode as before from pg_class where relname = 'tu_ul' \\\\gset\nALTER TABLE tu_ul SET UNLOGGED;\nselect relfilenode <> :before as rewritten, relpersistence, (select count(*) from tu_ul) as rows from pg_class where relname = 'tu_ul';\n" | psql -tA -F '|'
ALTER TABLE
t|u|200000
```

A different file, the `u` letter back, and all two hundred thousand rows still present. Both
directions take an `ACCESS EXCLUSIVE` lock for as long as the copy takes, so neither is a thing to
do casually to a large table on a live system. [[changing-a-live-schema]] has the ways around that.

## The refusals that come with the switch

A foreign key has the same problem here as it did with temporary tables, in one direction. A durable
table may not depend on a table that can empty itself, so the switch is refused while a logged child
points at it:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tu_kid2 CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS tu_par2 CASCADE"
$ psql -q -c "CREATE TABLE tu_par2 (a int PRIMARY KEY)"
$ psql -q -c "CREATE TABLE tu_kid2 (a int REFERENCES tu_par2(a))"
$ psql -c "ALTER TABLE tu_par2 SET UNLOGGED"
ERROR:  could not change table "tu_par2" to unlogged because it references logged table "tu_kid2"
```

The wording is back to front: it is `tu_kid2` that references `tu_par2`. The rule it is enforcing is
the right way round, though, and taking the child along first satisfies it:

```console runnable
$ psql -c "ALTER TABLE tu_kid2 SET UNLOGGED"
ALTER TABLE
$ psql -c "ALTER TABLE tu_par2 SET UNLOGGED"
ALTER TABLE
```

The same rule at creation time, stated the other way:

```console runnable
$ psql -c "CREATE TABLE tu_fk1 (a int REFERENCES tu_u(a))"
ERROR:  constraints on permanent tables may reference only permanent tables
$ psql -c "CREATE UNLOGGED TABLE tu_fk2 (a int REFERENCES tu_p(a))"
CREATE TABLE
```

A logged table may not reference an unlogged one. An unlogged table referencing a logged one is
allowed, because the dependency points at something that will still be there.

## What else can be unlogged

A sequence can, and what that costs is the subject of the crash above:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tu_li CASCADE"
$ psql -q -c "DROP SEQUENCE IF EXISTS tu_seq"
$ psql -c "CREATE UNLOGGED SEQUENCE tu_seq"
CREATE SEQUENCE
$ psql -tA -F '|' -c "select relname, relkind, relpersistence from pg_class where relname = 'tu_seq'"
tu_seq|S|u
```

Nothing stops a permanent table from taking its default out of that sequence. There is no check
here like the one on foreign keys, and no warning either:

```console runnable
$ psql -c "CREATE TABLE tu_li (a int DEFAULT nextval('tu_seq'), t text)"
CREATE TABLE
$ psql -tA -F '|' -c "select relname, relpersistence from pg_class where relname in ('tu_li', 'tu_seq') order by relname"
tu_li|p
tu_seq|u
```

A permanent table counting off an unlogged sequence is the exact pair the crash above ruins: the
rows come back and the counter does not, so the next insert starts handing out numbers the table is
still holding. An identity column cannot be assembled wrongly like this, because the server builds
the sequence to match the table it belongs to:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tu_ui CASCADE"
$ psql -q -c "CREATE UNLOGGED TABLE tu_ui (a int GENERATED ALWAYS AS IDENTITY, t text)"
$ psql -tA -F '|' -c "select relname, relpersistence from pg_class where relname like 'tu\_ui%' order by relname"
tu_ui|u
tu_ui_a_seq|u
```

An unlogged table gets an unlogged sequence, and both are reset together by the same recovery, so
the table is empty and the counter is back at one, which is consistent. A default you wrote
yourself is yours to keep consistent.

A materialized view cannot, and says so plainly:

```console runnable
$ psql -c "CREATE UNLOGGED MATERIALIZED VIEW tu_mv AS SELECT 1 AS one"
ERROR:  materialized views cannot be unlogged
```

`CREATE TABLE AS` takes the word in the place the word always goes, which is the shortest way to
build a staging copy that costs no log at all:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tu_as CASCADE"
$ psql -c "CREATE UNLOGGED TABLE tu_as AS SELECT 1 AS a"
SELECT 1
$ psql -tA -F '|' -c "select relname, relpersistence from pg_class where relname = 'tu_as'"
tu_as|u
```

And all three kinds are one column in one catalog, which is the query to run when something is
missing after a restart and you want to know whether it ever promised to be there:

```console runnable
$ printf "CREATE TEMP TABLE tu_three (a int);\nselect relpersistence, count(*) from pg_class where relname in ('tu_u', 'tu_p', 'tu_three') group by relpersistence order by relpersistence;\n" | psql -tA -F '|'
CREATE TABLE
p|1
t|1
u|1
```

`p` for permanent, `t` for temporary, `u` for unlogged. [[the-catalogs]] has the rest of
`pg_class`.

## The same job in SQLite

SQLite has temporary tables and the same lifetime rule, with a tidier story about where they live.
A temporary table goes into a second database called `temp`, attached to the connection:

```console runnable
$ rm -f ~/lab/tu.db
$ sqlite3 ~/lab/tu.db "create table keeps (a int); insert into keeps values (1);"
$ sqlite3 ~/lab/tu.db "create temp table t (a int); insert into t values (1), (2); select count(*) from t;"
2
$ sqlite3 ~/lab/tu.db "select count(*) from t;"
Error: in prepare, no such table: t
```

Each `sqlite3` invocation is one connection, so the second one is a different session and the table
is gone, exactly as in PostgreSQL. The `temp` database is listed beside `main`, with no file name
because it has not needed a file yet:

```console runnable
$ sqlite3 ~/lab/tu.db "create temp table t (a int); pragma database_list;"
0|main|/home/learner/lab/tu.db
1|temp|
$ sqlite3 ~/lab/tu.db -cmd "create temp table t (a int)" ".tables"
keeps   temp.t
$ sqlite3 ~/lab/tu.db "create temp table t (a int); select name, type from sqlite_temp_schema;"
t|table
```

`.tables` prefixes it with the database it is in, and `sqlite_temp_schema` is the `temp` database's
own catalog table. Shadowing works the same way, and a qualified name still reaches the real table:

```console runnable
$ sqlite3 ~/lab/tu.db "create temp table keeps (a int); insert into keeps values (9); select a from keeps; select a from main.keeps;"
9
1
```

There is no unlogged table in SQLite. The durability knob is per connection and applies to the whole
database: `synchronous` says how hard SQLite tries to get a transaction onto the disk, and turning it
off is the same bargain in a different shape:

```console runnable
$ sqlite3 ~/lab/tu.db "pragma synchronous;"
2
$ sqlite3 ~/lab/tu.db "pragma synchronous = off; pragma synchronous;"
0
$ sqlite3 ~/lab/tu.db "pragma synchronous;"
2
$ sqlite3 ~/lab/tu.db "pragma temp_store;"
0
$ rm -f ~/lab/tu.db
```

Two is the default and means a full flush at every commit. Zero means hand the writes to the
operating system and carry on, which loses a transaction on a power cut and can corrupt the
database file outright. The setting is not stored in the file, as the third reading shows: every
connection is back to the default. `temp_store` of zero leaves it to the compiler's choice whether
the `temp` database is a file or memory.

## The same job in MySQL

MySQL has `CREATE TEMPORARY TABLE` with the same session lifetime:

```console runnable
$ mysql learner -e "drop table if exists tu_keeps; create table tu_keeps (a int); insert into tu_keeps values (1);"
$ mysql learner -e "create temporary table tu_t (a int); insert into tu_t values (1), (2); select count(*) from tu_t;"
count(*)
2
$ mysql learner -e "select count(*) from tu_t;"
ERROR 1146 (42S02) at line 1: Table 'learner.tu_t' doesn't exist
```

Where it differs is visibility. There is no temporary schema, so nothing lists the table: neither
`SHOW TABLES` nor `information_schema.tables` admits it exists, even in the session that owns it:

```console runnable
$ mysql learner -e "create temporary table tu_t (a int); show tables like 'tu\_%';"
Tables_in_learner (tu\_%)
tu_keeps
```

The one place it does appear is InnoDB's own view of its session temporary tablespace, under a
generated name, with three hidden columns added to the two that were asked for:

```console runnable
$ mysql learner -e "create temporary table tu_t (a int, b text); select count(*) as tables, min(n_cols) as cols from information_schema.innodb_temp_table_info;"
tables	cols
1	5
```

Shadowing is stricter than PostgreSQL's, and this is the part that bites. While a temporary table
has a permanent table's name, the permanent one cannot be reached at all, not even by qualifying it
with the database:

```console runnable
$ mysql learner -e "create temporary table tu_keeps (a int); insert into tu_keeps values (9); select a from tu_keeps; select a from learner.tu_keeps;"
a
9
a
9
```

Both readings are the temporary table. A script that creates a temporary table named after a real
one has made the real one unreachable for the rest of the connection. `DROP TEMPORARY TABLE` is the
safe way to remove one, because it refuses to drop a permanent table by accident:

```console runnable
$ mysql learner -e "create temporary table tu_t (a int); drop temporary table tu_t; select 'gone' as state;"
state
gone
```

There is no `UNLOGGED` in MySQL. The closest thing is a storage engine that keeps the table in
memory and empties it on restart, which is a stronger version of the same trade:

```console runnable
$ mysql learner -e "drop table if exists tu_mem; create table tu_mem (a int) engine = memory; show create table tu_mem\G"
*************************** 1. row ***************************
       Table: tu_mem
Create Table: CREATE TABLE `tu_mem` (
  `a` int DEFAULT NULL
) ENGINE=MEMORY DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
$ mysql learner -e "drop table if exists tu_mem; drop table if exists tu_keeps;"
```

The definition survives a restart and the rows do not, where an unlogged PostgreSQL table loses its
rows only to a crash. [[other-engines]] has more of where the three diverge.

Clean up the permanent objects this lesson made. The temporary ones are already gone, with the
sessions that made them:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tu_perm CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS tu_shadow CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS tu_lg CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS tu_ul CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS tu_fk2 CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS tu_kid2 CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS tu_par2 CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS tu_as CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS tu_li CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS tu_ui CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS tu_u CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS tu_p CASCADE"
$ psql -q -c "DROP SEQUENCE IF EXISTS tu_seq"
$ psql -tAc "select count(*) from pg_class where relname like 'tu\_%'"
0
```

```quiz
id: tu-lifetime
question: "A session creates a temporary table, inserts rows, commits, and keeps working. When does the table disappear?"
options:
  - text: "When the session disconnects, unless ON COMMIT asked for sooner"
    correct: true
  - text: "At the commit, which is what makes it temporary"
  - text: "When the last statement that mentions it finishes"
  - text: "When the server next restarts"
explain: "The default is ON COMMIT PRESERVE ROWS, so the table and its rows live as long as the connection. DELETE ROWS empties it at each commit and DROP removes it, but neither is the default, and nothing outside the session can see it in the meantime."
```
```quiz
id: tu-schema
question: "Where does a temporary table live, and why is it found without being qualified?"
options:
  - text: "In a per-session schema that the search path puts before every other one"
    correct: true
  - text: "In public, with a flag that hides it from other sessions"
  - text: "In pg_catalog, which is always searched first"
  - text: "Outside the catalog entirely, in the session's own memory"
explain: "The session gets a schema named pg_temp_N on first use, and current_schemas(true) shows it at the front of the real search path. It is an ordinary schema holding an ordinary table; the only special thing is who can reach it and how long it lasts."
```
```quiz
id: tu-shadow
question: "A session has a temporary table with the same name as a permanent one. How do you read the permanent one?"
options:
  - text: "Qualify it with its schema, or put pg_temp after that schema in the search path"
    correct: true
  - text: "Drop the temporary table first, because the name is taken"
  - text: "Nothing reaches it until the session ends"
  - text: "Read it normally, since the permanent table wins a tie"
explain: "The temporary schema is searched first, so the bare name means the temporary table. Writing public.name reaches the real one, and naming pg_temp explicitly in the search path moves it behind public for every later statement. MySQL is stricter here: while a temporary table has the name, even a qualified reference reaches the temporary table."
```
```quiz
id: tu-on-commit-drop
question: "CREATE TEMP TABLE t (a int) ON COMMIT DROP runs on its own, not inside BEGIN. What happens?"
options:
  - text: "The table is created and then dropped, and the statement reports success"
    correct: true
  - text: "An error, because the clause needs a transaction"
  - text: "The table is created and the clause is ignored"
  - text: "The table is created and dropped at the end of the session instead"
explain: "A statement on its own is a transaction, so the commit that ends it is the commit the clause was waiting for. The CREATE TABLE tag is true and the table is already gone by the next statement, which is one of the quieter ways to waste an afternoon."
```
```quiz
id: tu-analyze
question: "A script builds a temporary table of fifty thousand rows and immediately joins it to a large permanent table. What is the trap?"
options:
  - text: "Autovacuum never analyses a temporary table, so the planner is working from a guess"
    correct: true
  - text: "A temporary table cannot be joined to a permanent one"
  - text: "The join has to read the temporary table from disk every time"
  - text: "The planner treats a temporary table as empty"
explain: "Autovacuum cannot see another session's temporary schema, so reltuples stays at minus one until the owning session runs ANALYZE itself. Minus one means never analysed, and the planner falls back to estimating from the file size, which is how a hash join turns into a nested loop over fifty thousand rows."
```
```quiz
id: tu-unlogged-crash
question: "An unlogged table has a million rows. The server is shut down cleanly, started, and later killed with an immediate stop and started again. What does the table hold after each start?"
options:
  - text: "A million rows after the clean restart, and none after the immediate one"
    correct: true
  - text: "None after either, because nothing was written to the log"
  - text: "A million after both, because the file was written either way"
  - text: "None after the clean restart, and an error after the immediate one"
explain: "A clean shutdown writes a final checkpoint, which flushes the unlogged table's pages like everything else, so the rows are on disk and still there. An unclean stop leaves the server unable to prove the file is consistent, so recovery copies the init fork over it and the table comes back empty, with no error anywhere."
```
```quiz
id: tu-unlogged-parts
question: "Which parts of an unlogged table are also unlogged?"
options:
  - text: "Its indexes and its TOAST table, with no way to log one of them separately"
    correct: true
  - text: "Only the table itself; indexes are always logged"
  - text: "The table and its indexes, but the TOAST table stays logged"
  - text: "Whichever ones were created with the UNLOGGED word"
explain: "relpersistence is u for the heap, for every index on it and for the TOAST table that holds its long values. That is what makes the recovery sound: everything that would have to agree after a crash is emptied together."
```
```quiz
id: tu-fk
question: "Which foreign key between a logged and an unlogged table does PostgreSQL allow?"
options:
  - text: "An unlogged table referencing a logged one"
    correct: true
  - text: "A logged table referencing an unlogged one"
  - text: "Both, since the two tables are equally permanent"
  - text: "Neither, as with temporary tables"
explain: "The dependency has to point at something at least as durable. An unlogged child of a logged parent is fine, because the parent is still there after a crash. The other way round, the parent could empty itself and leave the child's rows pointing at nothing, so both the CREATE and the later ALTER TABLE SET UNLOGGED are refused."
```

```mistakes
- mistake: "Passing data between two commands in a temporary table"
  fix: "Two psql invocations are two sessions, and the second one cannot see the first one's table. Keep the whole job in one session, with several -c flags or a script read from standard input, or use a real table."
- mistake: "Joining a freshly built temporary table without analysing it"
  fix: "Nothing analyses it for you. Run ANALYZE in the same session right after the load, before the statement that joins it; reltuples of minus one means the planner is guessing from the page count."
- mistake: "Using ON COMMIT DROP outside an explicit transaction"
  fix: "The implicit commit at the end of the CREATE drops the table immediately, and the command still reports success. Open a transaction around the work, or use PRESERVE ROWS and drop the table when you are done."
- mistake: "Giving a temporary table the name of a permanent one"
  fix: "Every unqualified mention of the name in that session now means the scratch table, including mentions inside views and functions that did not set their own search_path. In MySQL even the qualified name is captured. Prefix scratch tables with something, and keep that prefix out of the real schema."
- mistake: "Making a busy table unlogged to speed up writes"
  fix: "One unclean stop empties it, with no error and no way back. Unlogged is for data you can rebuild from somewhere else: staging tables, import scratch space, derived caches. Anything a user would miss belongs in a logged table."
- mistake: "Treating an unlogged table as a memory table"
  fix: "It is a normal file in a normal tablespace, cached in shared buffers, and it survives disconnects, clean restarts and a copy of a stopped data directory. What it does not survive is a crash. If you want it empty at every start, that is MySQL's MEMORY engine or a temporary table, not UNLOGGED."
- mistake: "Expecting unlogged data on a replica or in a restored backup"
  fix: "Both are built from the write-ahead log, which has nothing about those rows, so the table arrives empty. Build it on the replica from its source, or make it logged if the replica needs the rows."
- mistake: "Switching a large table to logged in the middle of the day"
  fix: "SET LOGGED rewrites the table under an ACCESS EXCLUSIVE lock and writes the whole of it, indexes included, into the write-ahead log. Plan it like any other rewrite: off peak, with room for the log, or build the logged copy beside it instead."
- mistake: "Pointing a permanent table's default at an unlogged sequence"
  fix: "The server accepts the pair without a word, and a crash then resets the counter while keeping the rows, so the next inserts repeat numbers the table already holds. Keep a sequence as persistent as the rows that cite it, and let identity columns build their own, which the server matches to the table."
```

## Practice

```task
id: tu-the-session-boundary
title: "Where a temporary table starts and stops"
goal: |
  Work in `/home/learner/lab/creating-tables/temporary-and-unlogged/session`. The setup has removed
  any table called `xt_t`, `xt_d` or `xt_perm`.

  Write four files:

  1. `one.txt`: the whole output of one `psql` session that creates a temporary table `xt_t` with an
     `int` column `a`, inserts the three values 1, 2 and 3, and counts the rows. Use `-tA` so the
     count is the bare number.
  2. `two.txt`: the output, error included, of a second `psql` that counts the rows of `xt_t`.
  3. `where.txt`: one line, `relpersistence|mine` for `xt_t` out of `pg_class` - the persistence
     letter, and whether the table's namespace is the one `pg_my_temp_schema` returns for this
     session. Keep the command tag out of the file.
  4. `commit.txt`: two lines and nothing else, the row count inside a transaction and the row count
     after it, for a temporary table `xt_d` declared `ON COMMIT DELETE ROWS` with one row inserted.
folder: /home/learner/lab/creating-tables/temporary-and-unlogged/session
setup: |
  mkdir -p /home/learner/lab/creating-tables/temporary-and-unlogged/session
  rm -f /home/learner/lab/creating-tables/temporary-and-unlogged/session/*.txt
  psql -q -c "DROP TABLE IF EXISTS xt_perm CASCADE"
hints:
  - "One session means one psql: pipe several statements into it with printf, or pass several -c flags."
  - "The second file wants stderr too, so redirect both streams into it."
  - "grep is the shortest way to keep only the numbers out of a transcript."
checks:
  - name: "One session saw the table it made"
    run: cd /home/learner/lab/creating-tables/temporary-and-unlogged/session && test -s one.txt && cat one.txt
    expect: |
      CREATE TABLE
      INSERT 0 3
      3
  - name: "The next session never heard of it"
    run: cd /home/learner/lab/creating-tables/temporary-and-unlogged/session && test -s two.txt && cat two.txt
    expect: |
      ERROR:  relation "xt_t" does not exist
      LINE 1: SELECT count(*) FROM xt_t
                                   ^
  - name: "Temporary, and in this session's own schema"
    run: cd /home/learner/lab/creating-tables/temporary-and-unlogged/session && test -s where.txt && cat where.txt
    expect: "t|t"
  - name: "The row survived the transaction and not the commit"
    run: cd /home/learner/lab/creating-tables/temporary-and-unlogged/session && test -s commit.txt && cat commit.txt
    expect: |
      1
      0
solution: |
  cd ~/lab/creating-tables/temporary-and-unlogged/session
  printf 'CREATE TEMP TABLE xt_t (a int);\nINSERT INTO xt_t VALUES (1), (2), (3);\nSELECT count(*) FROM xt_t;\n' | psql -tA > one.txt
  psql -c "SELECT count(*) FROM xt_t" > two.txt 2>&1
  printf "CREATE TEMP TABLE xt_t (a int);\nselect relpersistence, relnamespace::regnamespace = pg_my_temp_schema()::regnamespace as mine from pg_class where relname = 'xt_t';\n" | psql -tA -F '|' | grep -v '^CREATE' > where.txt
  printf 'BEGIN;\nCREATE TEMP TABLE xt_d (a int) ON COMMIT DELETE ROWS;\nINSERT INTO xt_d VALUES (1);\nSELECT count(*) FROM xt_d;\nCOMMIT;\nSELECT count(*) FROM xt_d;\n' | psql -tA | grep -E '^[0-9]+$' > commit.txt
  cat one.txt two.txt where.txt commit.txt
```

```task
id: tu-what-the-log-skips
title: "The log, the forks and the index"
goal: |
  Work in `/home/learner/lab/creating-tables/temporary-and-unlogged/log`. The setup has removed any
  table called `xt_u` or `xt_p`.

  Create `xt_u` as an unlogged table and `xt_p` as a plain one, both with an `int` primary key `a`
  and a `text` column `t`. Then write four files:

  1. `kinds.txt`: two lines, `relname|relpersistence` for `xt_u` and for its primary key index, in
     name order.
  2. `forks.txt`: two lines, the number of files in the database's directory whose name is the
     table's `relfilenode` followed by `_init` - first for `xt_u`, then for `xt_p`.
  3. `wal.txt`: one line, `logged_a_lot|unlogged_bytes`. Insert twenty thousand rows into each
     table in one session, reading the write-ahead log position before and after each insert; the
     first field is whether the logged insert moved it by more than a million bytes, the second is
     how many bytes the unlogged insert moved it. Keep the INSERT tags out of the file.
  4. `toast.txt`: one line, the `relpersistence` of the TOAST table that belongs to `xt_u`.
folder: /home/learner/lab/creating-tables/temporary-and-unlogged/log
setup: |
  mkdir -p /home/learner/lab/creating-tables/temporary-and-unlogged/log
  rm -f /home/learner/lab/creating-tables/temporary-and-unlogged/log/*.txt
  psql -q -c "DROP TABLE IF EXISTS xt_u CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xt_p CASCADE"
hints:
  - "pg_ls_dir reads a directory inside the data directory, and the database's own directory is base plus its OID."
  - "pg_current_wal_lsn with gset puts a position in a psql variable, and pg_wal_lsn_diff turns two of them into bytes."
  - "reltoastrelid in pg_class points at the TOAST table, which is a row in pg_class like any other."
checks:
  - name: "The index is as unlogged as the table"
    run: cd /home/learner/lab/creating-tables/temporary-and-unlogged/log && test -s kinds.txt && cat kinds.txt
    expect: |
      xt_u|u
      xt_u_pkey|u
  - name: "One init fork, and none for the logged table"
    run: cd /home/learner/lab/creating-tables/temporary-and-unlogged/log && test -s forks.txt && cat forks.txt
    expect: |
      1
      0
  - name: "Megabytes for one, nothing for the other"
    run: cd /home/learner/lab/creating-tables/temporary-and-unlogged/log && test -s wal.txt && cat wal.txt
    expect: "t|0"
  - name: "The overflow table came along"
    run: cd /home/learner/lab/creating-tables/temporary-and-unlogged/log && test -s toast.txt && cat toast.txt
    expect: "u"
solution: |
  cd ~/lab/creating-tables/temporary-and-unlogged/log
  psql -q -c "CREATE UNLOGGED TABLE xt_u (a int PRIMARY KEY, t text)"
  psql -q -c "CREATE TABLE xt_p (a int PRIMARY KEY, t text)"
  psql -tA -F '|' -c "select relname, relpersistence from pg_class where relname in ('xt_u', 'xt_u_pkey') order by relname" > kinds.txt
  psql -tAc "select count(*) from pg_ls_dir('base/' || (select oid from pg_database where datname = current_database())) f where f = (select relfilenode || '_init' from pg_class where relname = 'xt_u')" > forks.txt
  psql -tAc "select count(*) from pg_ls_dir('base/' || (select oid from pg_database where datname = current_database())) f where f = (select relfilenode || '_init' from pg_class where relname = 'xt_p')" >> forks.txt
  printf "select pg_current_wal_lsn() as b1 \\\\gset\nINSERT INTO xt_p SELECT g, repeat('x', 40) FROM generate_series(1, 20000) g;\nselect pg_wal_lsn_diff(pg_current_wal_lsn(), :'b1') as logged \\\\gset\nselect pg_current_wal_lsn() as b2 \\\\gset\nINSERT INTO xt_u SELECT g, repeat('x', 40) FROM generate_series(1, 20000) g;\nselect :logged > 1000000 as logged_a_lot, pg_wal_lsn_diff(pg_current_wal_lsn(), :'b2') as unlogged_bytes;\n" | psql -tA -F '|' | grep -v '^INSERT' > wal.txt
  psql -tAc "select t.relpersistence from pg_class c join pg_class t on t.oid = c.reltoastrelid where c.relname = 'xt_u'" > toast.txt
  cat kinds.txt forks.txt wal.txt toast.txt
```

```task
id: tu-the-unclean-stop
title: "Pull the plug on a cluster of your own"
goal: |
  Work in `/home/learner/lab/creating-tables/temporary-and-unlogged/crash`. Nothing here touches the
  server the rest of the course uses.

  Build a cluster of your own in a directory called `data` inside the task folder with `initdb`,
  owned by `learner` and with trust authentication, and start it on port 5434 with its socket inside
  that directory. Create a logged table `keeps` and an unlogged table `loses` in the `postgres`
  database, put a thousand rows in each, then stop the server with an immediate shutdown and start
  it again. Write four files:

  1. `ready.txt`: the line `pg_isready` printed while the cluster was up.
  2. `before.txt`: one line, `keeps|loses` row counts before the shutdown.
  3. `after.txt`: the same line after the restart.
  4. `log.txt`: the part of the server log from the words `not properly` to the end of that line.

  Stop the server when you are done.
folder: /home/learner/lab/creating-tables/temporary-and-unlogged/crash
setup: |
  mkdir -p /home/learner/lab/creating-tables/temporary-and-unlogged/crash
  rm -f /home/learner/lab/creating-tables/temporary-and-unlogged/crash/*.txt
  rm -rf /home/learner/lab/creating-tables/temporary-and-unlogged/crash/data
hints:
  - "The server programs are in /usr/lib/postgresql/18/bin, which is not on the path by default."
  - "pg_ctl takes server options with -o, where -p sets the port and -k the socket directory."
  - "pg_ctl start waits until the server is ready, so there is nothing to sleep for."
  - "An immediate shutdown is pg_ctl stop -m immediate, and it is what makes this a crash."
checks:
  - name: "The cluster came up on its own socket"
    run: cd /home/learner/lab/creating-tables/temporary-and-unlogged/crash && test -s ready.txt && cat ready.txt
    expect: "/home/learner/lab/creating-tables/temporary-and-unlogged/crash/data:5434 - accepting connections"
  - name: "A thousand rows in each before the stop"
    run: cd /home/learner/lab/creating-tables/temporary-and-unlogged/crash && test -s before.txt && cat before.txt
    expect: "1000|1000"
  - name: "One table came back and one came back empty"
    run: cd /home/learner/lab/creating-tables/temporary-and-unlogged/crash && test -s after.txt && cat after.txt
    expect: "1000|0"
  - name: "The server said what it was doing"
    run: cd /home/learner/lab/creating-tables/temporary-and-unlogged/crash && test -s log.txt && cat log.txt
    expect: "not properly shut down; automatic recovery in progress"
  - name: "The server is stopped again"
    run: cd /home/learner/lab/creating-tables/temporary-and-unlogged/crash && test -s data/server.log && ! /usr/lib/postgresql/18/bin/pg_isready -h "$PWD/data" -p 5434 -d postgres > /dev/null 2>&1 && echo stopped
    expect: "stopped"
solution: |
  cd ~/lab/creating-tables/temporary-and-unlogged/crash
  export PATH=/usr/lib/postgresql/18/bin:$PATH
  initdb -D data -U learner --auth=trust > /dev/null
  pg_ctl -D data -o "-p 5434 -k $PWD/data" -l data/server.log start > /dev/null
  pg_isready -h "$PWD/data" -p 5434 -d postgres > ready.txt
  psql -h "$PWD/data" -p 5434 -d postgres -q -c "CREATE TABLE keeps (a int)" -c "CREATE UNLOGGED TABLE loses (a int)" -c "INSERT INTO keeps SELECT g FROM generate_series(1, 1000) g" -c "INSERT INTO loses SELECT g FROM generate_series(1, 1000) g"
  psql -h "$PWD/data" -p 5434 -d postgres -tA -F '|' -c "select (select count(*) from keeps) as keeps, (select count(*) from loses) as loses" > before.txt
  pg_ctl -D data -m immediate stop > /dev/null
  pg_ctl -D data -o "-p 5434 -k $PWD/data" -l data/server.log start > /dev/null
  psql -h "$PWD/data" -p 5434 -d postgres -tA -F '|' -c "select (select count(*) from keeps) as keeps, (select count(*) from loses) as loses" > after.txt
  grep -o 'not properly shut down.*' data/server.log > log.txt
  pg_ctl -D data stop > /dev/null
  cat ready.txt before.txt after.txt log.txt
```
