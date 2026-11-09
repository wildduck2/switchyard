---
id: alter-table-basics
title: "ALTER TABLE basics"
summary: "Adding a column, dropping one and renaming one are three catalog writes that look alike and cost three different things, and the only way to tell which of them touches two hundred thousand rows is to read the file node before and after."
minutes: 40
objectives:
  - Add, drop and rename columns, and read the catalog row behind each one
  - Tell a change that rewrites the table from one that only writes the catalog
  - Explain the stored missing value that makes a default instant
  - Say why dropping a column gives back no space until the table is rewritten
  - Read why a column number is never reused
  - Make a change idempotent with IF EXISTS and IF NOT EXISTS
  - Put several changes in one statement and name the lock it takes
  - Find what a drop would take with it before running it
  - Name the two things MySQL can do to a column list that PostgreSQL cannot
sources:
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
  - title: "PostgreSQL pg_attribute"
    url: https://www.postgresql.org/docs/18/catalog-pg-attribute.html
resources:
  - title: "PostgreSQL DDL alter"
    url: https://www.postgresql.org/docs/18/ddl-alter.html
    kind: reference
  - title: "MySQL ALTER TABLE"
    url: https://dev.mysql.com/doc/refman/8.4/en/alter-table.html
    kind: reference
---

A table in production is never finished. A column is wanted, a column turns out to be unused, a name
was wrong from the start, and all three are one statement away. The statement is ALTER TABLE, and the
reason it gets a whole module rather than a paragraph is that three forms of it which look equally
small cost wildly different things: one writes a single catalog row, one reads every row of the
table, and one writes every row of the table into a new file.

This lesson is the vocabulary. It works on a table of two hundred thousand rows, large enough that a
rewrite is visible in the file size and in the file node, and it reads the catalog after every change
so that the thing the statement actually did is on the screen rather than assumed. The lock each form
takes, and what to do about it, is the subject of the three lessons after this one.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS al_t CASCADE" -c "CREATE TABLE al_t (id int PRIMARY KEY, pad text)"
$ psql -c "INSERT INTO al_t SELECT g, repeat('x', 100) FROM generate_series(1,200000) g"
INSERT 0 200000
$ psql -tA -F '|' -c "select count(*), pg_size_pretty(pg_relation_size('al_t')) from al_t"
200000|27 MB
```

Two hundred thousand rows of a hundred characters each, twenty-seven megabytes. Every number below
is read against this table, and `pg_relation_size` is the main instrument: it answers in bytes for
the table's own file, not counting its indexes or its out-of-line storage, and `pg_size_pretty`
rounds it for reading.

## Adding a column

```console runnable
$ psql -c "ALTER TABLE al_t ADD COLUMN note text"
ALTER TABLE
$ psql -tA -F '|' -c "select attname, attnum, attnotnull from pg_attribute where attrelid = 'al_t'::regclass and attnum > 0 order by attnum"
id|1|t
pad|2|f
note|3|f
$ psql -tA -F '|' -c "select count(*) filter (where note is null), count(*), pg_size_pretty(pg_relation_size('al_t')) from al_t"
200000|200000|27 MB
```

Three things to read here. The tag is `ALTER TABLE`, which every form of the statement answers with
and which therefore tells you nothing about what was done. The catalog has a new row: `pg_attribute`
holds one row per column per table, `attnum` is the column's number in that table, `attnotnull` is
its nullability, and the new column got number three because the table had two. And the file is
twenty-seven megabytes, exactly as it was.

That last one is the point. The new column is null in all two hundred thousand rows, and no row was
touched to make it so. A row in PostgreSQL carries a bitmap of which columns in it are null and
stops there; a row written when the table had two columns is a row with two columns in it, and when
the catalog says the table has three, the third is read as null because the row is too short to hold
it. Adding a nullable column with no default is a catalog write whatever the size of the table, and
it is one of the few schema changes that is genuinely free. [[physical-storage]] is where the row
layout that makes this work gets read in full.

## A default the rows never saw

A default is a different matter, because now the existing rows have a value that is not null and is
not in them. Up to PostgreSQL 10 this rewrote the whole table. It no longer does.

```console runnable
$ A=$(psql -tAc "select pg_relation_filenode('al_t')")
$ psql -c "ALTER TABLE al_t ADD COLUMN flag boolean NOT NULL DEFAULT false"
ALTER TABLE
$ psql -tA -F '|' -c "select pg_relation_filenode('al_t') = $A, pg_size_pretty(pg_relation_size('al_t'))"
t|27 MB
```

The shell variable holds `pg_relation_filenode`, which is the number naming the file the table lives
in. A rewrite writes a new file and points the table at it, so the file node changes; a catalog-only
change leaves it alone. The comparison says `t`, the size is unchanged, and two hundred thousand
rows just acquired a column that is `NOT NULL` with a default of false.

The value has to be somewhere, and it is in the catalog.

```console runnable
$ psql -tA -F '|' -c "select attname, atthasmissing, attmissingval from pg_attribute where attrelid = 'al_t'::regclass and attname = 'flag'"
flag|t|{f}
$ psql -tA -F '|' -c "select count(*) filter (where flag), count(*) from al_t"
0|200000
```

`atthasmissing` says this column has a value for rows that predate it, and `attmissingval` is that
value, held as a one-element array because the catalog column is an array type. A row too short to
contain the column is read as the missing value rather than as null, which is exactly the trick the
nullable case used, with a constant instead of a null. The count confirms it from the other side:
nothing is flagged, and all two hundred thousand rows answer the question.

The missing value is used until the row is next written. An update of such a row writes the full
column list, the missing value goes into the row itself, and the catalog entry stays in place for
the rows that have not been touched yet. Nothing has to go and find them.

## The default that rewrites the table

The fast path needs the value to be the same for every row, which means the expression has to be
evaluated once. An expression that answers differently every time cannot be.

```console runnable
$ B=$(psql -tAc "select pg_relation_filenode('al_t')")
$ psql -c "ALTER TABLE al_t ADD COLUMN r double precision DEFAULT random()"
ALTER TABLE
$ psql -tA -F '|' -c "select pg_relation_filenode('al_t') = $B, pg_size_pretty(pg_relation_size('al_t'))"
f|29 MB
$ psql -tA -F '|' -c "select count(*) filter (where r is null), count(distinct r) > 1 from al_t"
0|t
```

A different file node, and the table is two megabytes larger with a double precision column in every
row. The statement read two hundred thousand rows, computed `random()` for each of them, and wrote
them all into a new file, under a lock that excluded everything else for the duration. On a table of
this size that is a second; on a table of two hundred million rows it is the outage that this module
exists to avoid.

The rule is about volatility, which is a property PostgreSQL records for every function. A volatile
function may answer differently for the same arguments within one statement, so it has to be
evaluated per row, so the rows have to be written. The last query proves it happened: every row has
a value, and they are not all the same.

## A generated column, and a default that only looks volatile

Two more cases, on a second table, because they are the two people guess wrong about.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS al_g CASCADE" -c "CREATE TABLE al_g (id int PRIMARY KEY, k text)"
$ psql -q -c "INSERT INTO al_g SELECT g, 'row' || g FROM generate_series(1,200000) g"
$ E=$(psql -tAc "select pg_relation_filenode('al_g')")
$ psql -c "ALTER TABLE al_g ADD COLUMN up text GENERATED ALWAYS AS (upper(k)) STORED"
ALTER TABLE
$ psql -tA -F '|' -c "select pg_relation_filenode('al_g') = $E, pg_size_pretty(pg_relation_size('al_g'))"
f|10 MB
$ psql -tA -F '|' -c "select id, k, up from al_g order by id limit 2"
1|row1|ROW1
2|row2|ROW2
```

A stored generated column is computed from the other columns of the row, so every row has its own
value and the table is rewritten: a new file node and ten megabytes where there were seven. The
values are there and correct, upper case of the key, computed once at rewrite time rather than on
every read. A virtual generated column, which PostgreSQL 18 added and which is computed when it is
read, does not rewrite the table at all, and is the better answer when the expression is cheap.

Now the one that surprises people.

```console runnable
$ F=$(psql -tAc "select pg_relation_filenode('al_g')")
$ psql -c "ALTER TABLE al_g ADD COLUMN seen timestamptz DEFAULT now()"
ALTER TABLE
$ psql -tA -F '|' -c "select pg_relation_filenode('al_g') = $F, count(distinct seen) from al_g"
t|1
```

`now()` is not volatile. It is stable, which means it answers the same for the whole statement, so
the server evaluates it once, stores it as the missing value and writes no rows: the file node is
unchanged and every row shares one timestamp. That is usually what was wanted from a column called
`seen`, and it is worth knowing it is what you will get, because the same statement with
`clock_timestamp()` in it, which is volatile, rewrites the table and gives every row a different
value.

## Dropping a column keeps the bytes

```console runnable
$ C=$(psql -tAc "select pg_relation_filenode('al_t')")
$ psql -c "ALTER TABLE al_t DROP COLUMN pad"
ALTER TABLE
$ psql -tA -F '|' -c "select pg_relation_filenode('al_t') = $C, pg_size_pretty(pg_relation_size('al_t'))"
t|29 MB
```

The file node is the same and the twenty-nine megabytes are still there. A drop is a catalog
operation: the column is marked as gone and the server stops reading it, and the hundred characters
per row that it held are still in every one of those rows, unreachable and occupying space. They go
when the row is next written, or when the whole table is rewritten, and not before.

The catalog shows what marked as gone looks like.

```console runnable
$ psql -tA -F '|' -c "select attname, attnum, attisdropped from pg_attribute where attrelid = 'al_t'::regclass and attnum > 0 order by attnum"
id|1|f
........pg.dropped.2........|2|t
note|3|f
flag|4|f
r|5|f
```

The row is still there, with `attisdropped` set and a name that cannot collide with a real one. The
dots are deliberate: the name holds the old column number, the rest is padding, and nothing you can
type will match it. The row has to stay because the rows of the table still have that column in
them, and the server needs to know how wide it was to find the columns after it.

## Column numbers are not reused

```console runnable
$ psql -c "ALTER TABLE al_t ADD COLUMN pad text"
ALTER TABLE
$ psql -tA -F '|' -c "select attname, attnum from pg_attribute where attrelid = 'al_t'::regclass and attname = 'pad'"
pad|6
```

A new column called `pad`, and it is number six, not number two. The old number belongs to the
dropped column for as long as any row of the table might still contain it, which is until the table
is rewritten, and even then the catalog keeps the gap. Code that reads `attnum` to build a column
list has to skip the dropped rows, which is what `not attisdropped` is for, and code that assumes
the numbers are contiguous is wrong on any table that has lived a while.

## NOT NULL needs a value for the rows that are already there

```console runnable
$ psql -c "ALTER TABLE al_t ADD COLUMN must text NOT NULL" 2>&1 | head -3
ERROR:  column "must" of relation "al_t" contains null values
```

The statement is refused and nothing happens. There are two hundred thousand rows, the new column
would be null in all of them, and `NOT NULL` says it may not be. The fix is either a default, which
the server will store as the missing value and apply instantly, or the three-step dance of adding the
column nullable, filling it in batches and only then adding the constraint, which is a whole lesson
of this module on its own.

## IF EXISTS, for a script that may have run already

```console runnable
$ psql -c "ALTER TABLE al_t ADD COLUMN IF NOT EXISTS note text"
NOTICE:  column "note" of relation "al_t" already exists, skipping
ALTER TABLE
$ psql -c "ALTER TABLE al_t DROP COLUMN IF EXISTS gone"
NOTICE:  column "gone" of relation "al_t" does not exist, skipping
ALTER TABLE
```

Two notices and two `ALTER TABLE` tags. `ADD COLUMN IF NOT EXISTS` on a column that is there, and
`DROP COLUMN IF EXISTS` on a column that is not, both do nothing and say so, and both succeed. That
is what makes a migration script runnable twice, which matters more than it sounds: a deployment
that fails halfway leaves some statements applied and some not, and a script of this shape can
simply be run again.

The notice is worth keeping in the deployment log. It is the difference between a statement that did
nothing because the work was already done and a statement that did nothing because it matched the
wrong name.

## Several changes, one statement

```console runnable
$ psql -c "ALTER TABLE al_t ADD COLUMN a int, ADD COLUMN b int, ALTER COLUMN note SET DEFAULT 'none'"
ALTER TABLE
$ psql -tA -c "select string_agg(attname, ',' order by attnum) from pg_attribute where attrelid = 'al_t'::regclass and attnum > 0 and not attisdropped"
id,note,flag,r,pad,a,b
```

Three changes in one statement, separated by commas, and one `ALTER TABLE` tag for all of them. This
is not only tidier: the statement takes its lock once, does one pass of whatever work is needed and
commits once, so a rewrite caused by two of the changes happens once rather than twice. When a
migration adds three columns to a large table, one statement is the version to write.

The column list afterwards is the live columns in number order, dropped ones left out. Note where the
new columns are: at the end, after `pad`, which itself sits after `r` because it was added after the
original `pad` was dropped. Column order in PostgreSQL is the order the columns were added, and
nothing moves it.

A default applies to rows written from now on, and says nothing about the rows already there.

```console runnable
$ psql -q -c "INSERT INTO al_t (id) VALUES (900001)"
$ psql -tA -F '|' -c "select count(*) filter (where note = 'none'), count(*) from al_t"
1|200001
```

One row out of two hundred thousand and one has the default in it, and it is the row inserted after
the default was set. The other two hundred thousand still read null, because `SET DEFAULT` writes one
catalog row and nothing else. This is the opposite of `ADD COLUMN ... DEFAULT`, which does apply to
the rows that are there, through the missing value, and the difference catches people out: adding the
column and setting the default are one statement apart and two different outcomes.

```console runnable
$ psql -c "ALTER TABLE al_t ALTER COLUMN note DROP DEFAULT"
ALTER TABLE
$ psql -tA -F '|' -c "select attname, pg_get_expr(adbin, adrelid) from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum where a.attrelid = 'al_t'::regclass and a.attname in ('note', 'flag', 'r') order by attname"
flag|false
note|
r|random()
```

`DROP DEFAULT` takes the catalog row away again, and `pg_attrdef` is where these expressions live:
one row per column that has a default, joined to `pg_attribute` by the table and the column number,
with `pg_get_expr` turning the stored parse tree back into text. The `flag` column still has its
`false`, `r` still has its `random()`, and `note` now has nothing, which is the empty field in the
middle of the line.

## There is no column order to change

```console runnable
$ psql -c "ALTER TABLE al_t ALTER COLUMN note SET POSITION 1" 2>&1 | head -3
ERROR:  syntax error at or near "POSITION"
LINE 1: ALTER TABLE al_t ALTER COLUMN note SET POSITION 1
                                               ^
```

No such syntax, and the caret is under the word the parser gave up on. PostgreSQL has no way to move
a column, and the usual answer is that it does not matter: `SELECT *` is not a thing to rely on in
application code, and a query that names its columns gets them in the order it asked for. When the
order really does matter, for a tool that reads the table definition, a view with the columns in the
wanted order costs nothing, and rebuilding the table with `CREATE TABLE AS` is the other way.

## The lock, and the rollback

```console runnable
$ printf "BEGIN;\nALTER TABLE al_t ADD COLUMN z int;\nselect mode, granted from pg_locks where relation = 'al_t'::regclass and locktype = 'relation';\nROLLBACK;\n" | psql -tA
BEGIN
ALTER TABLE
AccessExclusiveLock|t
ROLLBACK
$ psql -tA -c "select count(*) from pg_attribute where attrelid = 'al_t'::regclass and attname = 'z'"
0
```

`AccessExclusiveLock`, granted, which is the strongest lock there is: for as long as the statement
holds it, every other session that wants this table waits, including the ones that only want to read
it. The statement itself took a millisecond, so the lock was held for a millisecond, and that is why
adding a nullable column to a huge table is usually safe and occasionally catastrophic - the lesson
on lock timeouts is about the queue that forms behind a lock the statement cannot get.

The rollback is the other half. The column was added inside a transaction, the transaction was rolled
back, and the catalog has no trace of it: DDL in PostgreSQL is transactional, so a migration of six
statements either applies whole or not at all, and a script that fails on its fourth statement leaves
nothing half-done. Most engines cannot do this.

## Renaming

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS al_r, al_r2 CASCADE" -c "CREATE TABLE al_r (id int PRIMARY KEY, old_name text)" -c "INSERT INTO al_r VALUES (1, 'one'), (2, 'two')"
$ psql -q -c "CREATE VIEW al_v AS SELECT id, old_name FROM al_r"
$ psql -c "ALTER TABLE al_r RENAME COLUMN old_name TO new_name"
ALTER TABLE
$ psql -tA -F '|' -c "select attname, attnum from pg_attribute where attrelid = 'al_r'::regclass and attnum > 0 order by attnum"
id|1
new_name|2
```

A rename is the cheapest change in the module: one catalog field, no rows, no lock worth measuring.
The column keeps its number, which is the thing to hold on to - everything that refers to a column
refers to it by number, so a rename cannot break a reference.

The view is the proof.

```console runnable
$ psql -tAc "select pg_get_viewdef('al_v', true)"
 SELECT id,
    new_name AS old_name
   FROM al_r;
$ psql -tA -F '|' -c "select id, old_name from al_v order by id"
1|one
2|two
```

The view was created over `old_name` and still works, and its definition now reads
`new_name AS old_name`: the reference followed the rename and the view's own column name did not
change. That cuts both ways. Nothing breaks, which is what you want at three in the morning, and the view is now
a place where the old name lives on, which is how a schema ends up with two names for one thing. The
same is true of a renamed table.

```console runnable
$ psql -c "ALTER TABLE al_r RENAME TO al_r2"
ALTER TABLE
$ psql -tA -F '|' -c "select tablename, indexname from pg_indexes where tablename = 'al_r2'"
al_r2|al_r_pkey
$ psql -tAc "select pg_get_viewdef('al_v', true)"
 SELECT id,
    new_name AS old_name
   FROM al_r2;
```

The table is `al_r2`, its primary key index is still called `al_r_pkey`, and the view definition
reads `FROM al_r2`. Renaming a table renames exactly the table: indexes, constraints and sequences
keep the names they were given, and the ones the server invented carry the old table name around
with them until someone renames those too. `ALTER INDEX ... RENAME TO` is the statement for that, and
a migration that renames a table and forgets it leaves a trail.

```console runnable
$ psql -c "ALTER TABLE al_r2 RENAME COLUMN new_name TO third_name"
ALTER TABLE
$ psql -tA -F '|' -c "select id, old_name from al_v order by id"
1|one
2|two
```

Renamed again, and the view still answers under its own column name. The reference is by number, so
it survives any number of renames, and the view is the standard way to rename a column that running
code still reads - a lesson later in this module builds that out into a deployment plan.

## What a drop takes with it

The drop above was of a plain column nothing else used. Most columns are not like that.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS al_s CASCADE" -c "CREATE TABLE al_s (id int PRIMARY KEY, pad text)"
$ psql -q -c "INSERT INTO al_s SELECT g, repeat('x', 100) FROM generate_series(1,200000) g"
$ psql -q -c "CREATE INDEX al_s_pad ON al_s (pad)"
$ psql -q -c "CREATE VIEW al_sv AS SELECT id, pad FROM al_s"
$ psql -tA -c "select string_agg(indexname, ',' order by indexname) from pg_indexes where tablename = 'al_s'"
al_s_pad,al_s_pkey
```

A fresh table with an index on `pad` and a view over it: two indexes, counting the primary key, and
one dependent view.

```console runnable
$ psql -c "ALTER TABLE al_s DROP COLUMN pad" 2>&1 | head -4
ERROR:  cannot drop column pad of table al_s because other objects depend on it
DETAIL:  view al_sv depends on column pad of table al_s
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

Refused, with the dependent object named and a hint. This is the catalog's dependency tracking doing
its job, and the error is the good case: the statement that would have broken the view did not run.
`CASCADE` is the other path, and what it does is drop the view - not adapt it, not warn about it,
drop it. On a schema with a dozen views over a table, `CASCADE` is a statement whose effects you
cannot predict from reading it, which is why the lesson on dependencies in this module spends its
time in the catalog instead.

```console runnable
$ psql -q -c "DROP VIEW al_sv"
$ D=$(psql -tAc "select pg_relation_filenode('al_s')")
$ psql -c "ALTER TABLE al_s DROP COLUMN pad"
ALTER TABLE
$ psql -tA -c "select string_agg(indexname, ',' order by indexname) from pg_indexes where tablename = 'al_s'"
al_s_pkey
```

With the view gone the drop succeeds, and the index on the column went with it silently. That is the
asymmetry worth remembering: an index exists only to serve its columns, so it is dropped with them
and the statement says nothing, while a view is an object someone else may be using, so it refuses.
Neither behaviour is announced in the tag.

```console runnable
$ psql -tA -F '|' -c "select pg_relation_filenode('al_s') = $D, pg_size_pretty(pg_relation_size('al_s'))"
t|27 MB
$ psql -c "VACUUM FULL al_s"
VACUUM
$ psql -tA -F '|' -c "select pg_relation_filenode('al_s') = $D, pg_size_pretty(pg_relation_size('al_s'))"
f|7080 kB
```

Twenty-seven megabytes before the vacuum and seven after it, on a table whose live data is an integer
per row. The dropped column was ninety per cent of the table and it was still on disk until
`VACUUM FULL` wrote a new file without it, which is what the changed file node says. That is a
rewrite under the same exclusive lock as any other, so it is not the thing to run on a busy table in
the afternoon; [[mvcc-and-vacuum]] has the alternatives, and [[large-tables]] has the version that
runs online.

## SQLite and MySQL

```console runnable
$ rm -f ~/lab/al.db
$ sqlite3 ~/lab/al.db "create table t (id integer primary key, a text, b text); insert into t values (1,'x','y'); select * from t;"
1|x|y
$ sqlite3 ~/lab/al.db "alter table t add column c text default 'z' not null; select * from t;"
1|x|y|z
$ sqlite3 ~/lab/al.db "alter table t rename column a to a2; select group_concat(name) from pragma_table_info('t');"
id,a2,b,c
$ sqlite3 ~/lab/al.db "alter table t drop column b; select group_concat(name) from pragma_table_info('t');"
id,a2,c
```

SQLite has grown into this. `ADD COLUMN` is old, with a restriction PostgreSQL does not have: the
default must be a constant, so a column with a computed default cannot be added at all.
`RENAME COLUMN` arrived in 3.25 and `DROP COLUMN` in 3.35, and both do what they say here. What they do
underneath is different: SQLite stores the table's text definition and edits it, so a drop rewrites
every row of the table, and there is no notion of a dropped column number hanging around.

The restrictions show up when something refers to the column.

```console runnable
$ sqlite3 ~/lab/al.db "alter table t drop column id;" 2>&1 | head -3
Error: in prepare, cannot drop PRIMARY KEY column: "id"
$ sqlite3 ~/lab/al.db "create index ti on t (a2); alter table t drop column a2;" 2>&1 | head -3
Error: stepping, error in index ti after drop column: no such column: a2
```

A primary key column cannot be dropped at all, and dropping an indexed column fails halfway through
with a message about the index, having already changed the table definition. The lesson is to check
what refers to a column before dropping it on any engine, and that SQLite's answer to a schema
change it cannot do is the twelve-step dance in its own documentation: new table, copy, drop, rename.

MySQL is the opposite case. It can do things to a column list that PostgreSQL cannot.

```console runnable
$ mysql learner -e "drop table if exists al_m;"
$ mysql learner -e "create table al_m (id int primary key, a text, b text); insert into al_m values (1, 'x', 'y');"
$ mysql learner -e "alter table al_m add column c int first; show columns from al_m;"
Field	Type	Null	Key	Default	Extra
c	int	YES		NULL
id	int	NO	PRI	NULL
a	text	YES		NULL
b	text	YES		NULL
```

`FIRST` puts the new column at the front of the table, which PostgreSQL has no syntax for at any
price. The column list is a real, reorderable thing in MySQL.

```console runnable
$ mysql learner -e "alter table al_m add column d int after a; select group_concat(column_name order by ordinal_position) as cols from information_schema.columns where table_schema = 'learner' and table_name = 'al_m';"
cols
c,id,a,d,b
$ mysql learner -e "alter table al_m drop column b, algorithm=instant;" 2>&1 | head -2
$ mysql learner -e "alter table al_m rename column a to a2; select group_concat(column_name order by ordinal_position) as cols from information_schema.columns where table_schema = 'learner' and table_name = 'al_m';"
cols
c,id,a2,d
```

`AFTER a` positions the next one in the middle, the instant drop of a column takes no time and no
rewrite, and the rename works as it does everywhere. The price of all this is paid elsewhere: MySQL
has no transactional DDL, so a migration of six statements that fails on the fourth leaves three
applied, and `ALGORITHM=INSTANT` is a request the server may refuse with an error that names a
reason, which means the fast path has to be tested rather than assumed.

## Putting it away

```console runnable
$ mysql learner -e "drop table if exists al_m;"
$ psql -q -c "DROP VIEW IF EXISTS al_v" -c "DROP TABLE IF EXISTS al_t, al_r, al_r2 CASCADE"
$ rm -f ~/lab/al.db
$ psql -q -c "DROP TABLE IF EXISTS al_s, al_g CASCADE"
```

Four things to carry out of this lesson. The tag is the same for every form of the statement, so the
only way to know what a change did is to read the file node before and after it, and the rule is
that a value which differs per row has to be written per row. A column is a catalog row, which is
why adding a nullable one is free, why a constant default is free through the stored missing value,
and why dropping one gives back no space at all until something rewrites the table. Numbers are
never reused and the dropped row stays in the catalog, so anything that walks `pg_attribute` has to
skip the dropped columns rather than counting on the numbering. And renames are by number
underneath, so they cannot break a reference and will not fix one either: the view goes on reading
the column under whatever name it was created with.

```quiz
id: al-free
question: "ALTER TABLE t ADD COLUMN note text on a table of two hundred million rows. What does it cost?"
options:
  - text: One catalog row, whatever the size of the table, because a row too short to hold the column reads as null
    correct: true
  - text: A pass over every row to write the null, which is fast but not free
    correct: false
  - text: A rewrite of the whole table into a new file
    correct: false
  - text: Nothing on the table, but a rebuild of every index on it
    correct: false
explain: "A row stores the columns it was written with and a bitmap of which of them are null; a column added later is simply not in it and is read as null. The size is unchanged, the file node is unchanged, and the statement is over before the lock is interesting."
```

```quiz
id: al-missing
question: "ADD COLUMN flag boolean NOT NULL DEFAULT false on a large table does not rewrite it. Where is the false?"
options:
  - text: In the catalog, as the column's missing value, used for every row too short to hold the column
    correct: true
  - text: In each row, written by a background worker after the statement returns
    correct: false
  - text: Nowhere, because the column is computed from the default on every read
    correct: false
  - text: In the first page of the table, as a header the server consults
    correct: false
explain: "pg_attribute carries atthasmissing and attmissingval for exactly this. The value goes into a row the next time that row is written for any other reason, and the catalog entry serves the rows nobody has touched yet."
```

```quiz
id: al-volatile
question: "Two statements add a column with a default. One default is random() and one is now(). Which rewrites the table?"
options:
  - text: Only random(), because it is volatile and has to be evaluated for every row
    correct: true
  - text: Both, because any default has to be written into the rows
    correct: false
  - text: Neither, because a default is always stored in the catalog
    correct: false
  - text: Only now(), because a timestamp is wider than a double
    correct: false
explain: "Volatility is the test. A stable function such as now() answers the same for the whole statement, so one value is stored as the missing value; a volatile one may differ per row, so the rows have to be written. clock_timestamp() is the volatile spelling of now() and does rewrite."
```

```quiz
id: al-drop-space
question: "A column holding ninety per cent of a table's bytes is dropped. What happens to the file?"
options:
  - text: Nothing, until the rows are rewritten or the table is, because the drop is a catalog change
    correct: true
  - text: It shrinks by about ninety per cent as the statement runs
    correct: false
  - text: It shrinks when the next plain VACUUM runs
    correct: false
  - text: It shrinks at the next checkpoint
    correct: false
explain: "The bytes are inside rows the server has stopped reading, so a plain vacuum has nothing to reclaim - nothing is dead. VACUUM FULL, or any other rewrite, writes a new file without the column, and that is when the space comes back."
```

```quiz
id: al-attnum
question: "A table has had a column dropped. What does pg_attribute look like?"
options:
  - text: The dropped column still has its row and its number, under a name nothing can match, and the next column added takes a new number
    correct: true
  - text: The row is deleted and the following columns are renumbered
    correct: false
  - text: The row is deleted and the number is given to the next column added
    correct: false
  - text: The row stays with its name and an attisdropped flag, so the name can be reused
    correct: false
explain: "The rows of the table still contain the column, so its width has to stay known; the name becomes a padded string holding the old number, which nothing you can type will collide with. Anything reading the catalog has to filter on not attisdropped."
```

```quiz
id: al-notnull
question: "ADD COLUMN must text NOT NULL on a table with rows in it?"
options:
  - text: It is refused, saying the column contains null values, and nothing is changed
    correct: true
  - text: It works, and the column is empty text in every row
    correct: false
  - text: It works, and the constraint is recorded as not valid
    correct: false
  - text: It works on an empty table only, and blocks until the table is empty otherwise
    correct: false
explain: "The constraint has to hold the moment it exists, and there is no value for the rows that are there. A default solves it instantly, and when no default is wanted the column goes on nullable, is filled in batches and takes its constraint afterwards."
```

```quiz
id: al-rename-view
question: "A column a view selects is renamed. What happens to the view?"
options:
  - text: It keeps working and keeps its own column name, because it refers to the column by number
    correct: true
  - text: It breaks until it is recreated
    correct: false
  - text: It keeps working and its column is renamed with the table's
    correct: false
  - text: The rename is refused while a view depends on the column
    correct: false
explain: "Everything that refers to a column refers to its number, so a rename cannot break a reference. The view definition then reads new_name AS old_name, which is both the reason renames are safe and the reason old names survive in a schema."
```

```quiz
id: al-ddl-txn
question: "A migration of six ALTER TABLE statements fails on the fourth, inside a transaction. What is applied?"
options:
  - text: None of them, because DDL in PostgreSQL is transactional
    correct: true
  - text: The first three, since each statement commits as it runs
    correct: false
  - text: The first three, and the fourth is left half applied
    correct: false
  - text: All six, with the fourth skipped
    correct: false
explain: "This is one of the strongest reasons to write migrations against PostgreSQL in the first place: a failed deployment leaves the schema exactly as it was. MySQL cannot do it, so a migration tool for MySQL has to make every statement separately reversible."
```

```quiz
id: al-engines
question: "What can MySQL do to a column list that PostgreSQL cannot?"
options:
  - text: Put a new column first or after a named column, and drop a column instantly
    correct: true
  - text: Add a column with a computed default without a rewrite
    correct: false
  - text: Roll back a schema change
    correct: false
  - text: Rename a column without rewriting the table
    correct: false
explain: "FIRST and AFTER make the column list a real order, and ALGORITHM=INSTANT covers both adds and drops. What MySQL gives up for it is transactional DDL, and the instant algorithm is a request the server may refuse."
```

```mistakes
- mistake: "Reading the ALTER TABLE tag as a report of what happened"
  fix: "Every form of the statement answers ALTER TABLE, whether it wrote one catalog row or two hundred million rows into a new file. Capture pg_relation_filenode and pg_relation_size before and after on a copy of the table, and know which of the two you are about to run before you run it on the real one."
- mistake: "Adding a column with a volatile default to a large table"
  fix: "random(), clock_timestamp() and anything calling them force a per-row evaluation and therefore a full rewrite under an exclusive lock. Add the column nullable, fill it in batches, then set the default for future rows; the end state is the same and no statement holds the table for more than a moment."
- mistake: "Expecting a dropped column to give the disk back"
  fix: "The drop is a catalog change and the bytes stay in every existing row. A plain vacuum will not help, because nothing is dead. If the space matters, plan a rewrite - VACUUM FULL under a lock, or an online table rewrite - and if it does not, leave it and let the rows lose the column as they are updated."
- mistake: "Answering a dependency error with CASCADE"
  fix: "CASCADE does not adapt the dependent objects, it drops them, and the error text names only the first one. Read pg_depend, or the catalog views over it, to see the whole list first; a column with four views on it needs four decisions, not one keyword."
- mistake: "Walking pg_attribute without filtering dropped columns"
  fix: "Dropped columns keep their rows and their numbers, so a column list built from attnum alone contains padded dotted names and gaps. Every such query needs attnum > 0 AND NOT attisdropped, and anything that assumes the numbers are contiguous is wrong on any table that has been maintained."
- mistake: "Adding a NOT NULL column with no default to a table with rows"
  fix: "It is refused outright, which is the kind thing to do. Either give it a default, which is instant through the missing value, or take the three steps: nullable column, backfill in batches, then the constraint, which is what the rest of this module is about."
- mistake: "Renaming a column and assuming nothing holds the old name"
  fix: "Nothing breaks, which is the trap: views, rules and anything else that referenced the column by number now read new_name AS old_name and go on serving the old name to their callers. Grep the schema for the old name after a rename, and recreate the views you meant to update."
- mistake: "Renaming a table and forgetting what the server named after it"
  fix: "Indexes, constraints and sequences keep the names they had, so a table renamed from orders to sales_order still has an orders_pkey on it and a sequence called orders_id_seq. ALTER INDEX, ALTER SEQUENCE and ALTER TABLE ... RENAME CONSTRAINT are the statements to add to the same migration."
- mistake: "Writing one statement per change"
  fix: "Three statements take the lock three times and may rewrite the table three times, and between them other sessions get in and queue up again. Commas are free: one ALTER TABLE with several actions takes one lock, does one pass and commits once."
- mistake: "Porting the migration to MySQL unchanged"
  fix: "The statements mostly survive and the safety does not. There is no transactional DDL, so a failure halfway leaves a half-migrated schema and the rollback has to be written by hand, and ALGORITHM=INSTANT may be refused for reasons that depend on the table history. Test the migration on a copy of the real table, not an empty one."
```

## Practice

```task
id: xa-add
title: "Three columns, three different costs"
goal: |
  Work in `/home/learner/lab/schema/alter/add`. The table `xa_t (id int PRIMARY KEY, pad text)` holds
  fifty thousand rows.

  Add three columns, one at a time, reading the table's file node before and after each one: a
  nullable `note text`, then a `flag boolean NOT NULL DEFAULT false`, then an
  `r double precision DEFAULT random()`. Then attempt a fourth, `must text NOT NULL`, which the table
  will refuse.

  Write four files:

  1. `nodes.txt`: three lines, one per added column in that order, each `t` or `f` for whether the
     file node was the same after the statement as before it.
  2. `miss.txt`: two lines, `attname|atthasmissing|attmissingval` for the `flag` column - the
     first read straight after `flag` is added, the second after `r` is added.
  3. `cols.txt`: one line, the live column names in column number order, separated by commas.
  4. `refused.txt`: the first line of the refusal.
folder: /home/learner/lab/schema/alter/add
setup: |
  mkdir -p /home/learner/lab/schema/alter/add
  rm -f /home/learner/lab/schema/alter/add/*.txt
  psql -q -c "DROP TABLE IF EXISTS xa_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xa_t (id int PRIMARY KEY, pad text)" 2>/dev/null
  psql -q -c "INSERT INTO xa_t SELECT g, repeat('x', 100) FROM generate_series(1,50000) g" 2>/dev/null
hints:
  - "pg_relation_filenode takes the table name as a string, and a shell variable can hold it across two statements."
  - "The missing value is an array, and it prints with braces around it."
  - "A rewrite writes every column of every row, including the one the catalog had been answering for."
  - "A column list from the catalog needs the dropped columns left out, even on a table that has never had one."
checks:
  - name: Only the volatile default rewrote the table
    run: cd /home/learner/lab/schema/alter/add && test -s nodes.txt && cat nodes.txt
    expect: |
      t
      t
      f
  - name: The catalog holds the constant until a rewrite writes it into the rows
    run: cd /home/learner/lab/schema/alter/add && test -s miss.txt && cat miss.txt
    expect: |
      flag|t|{f}
      flag|f|
  - name: The new columns went on the end
    run: cd /home/learner/lab/schema/alter/add && test -s cols.txt && cat cols.txt
    expect: "id,pad,note,flag,r"
  - name: A not-null column needs a value for the rows that are there
    run: cd /home/learner/lab/schema/alter/add && test -s refused.txt && cat refused.txt
    expect: 'ERROR:  column "must" of relation "xa_t" contains null values'
solution: |
  cd /home/learner/lab/schema/alter/add
  A=$(psql -tAc "select pg_relation_filenode('xa_t')")
  psql -q -c "ALTER TABLE xa_t ADD COLUMN note text"
  psql -q -tAc "select pg_relation_filenode('xa_t') = $A" > nodes.txt
  B=$(psql -tAc "select pg_relation_filenode('xa_t')")
  psql -q -c "ALTER TABLE xa_t ADD COLUMN flag boolean NOT NULL DEFAULT false"
  psql -q -tAc "select pg_relation_filenode('xa_t') = $B" >> nodes.txt
  psql -q -tA -F '|' -c "select attname, atthasmissing, attmissingval from pg_attribute where attrelid = 'xa_t'::regclass and attname = 'flag'" > miss.txt
  C=$(psql -tAc "select pg_relation_filenode('xa_t')")
  psql -q -c "ALTER TABLE xa_t ADD COLUMN r double precision DEFAULT random()"
  psql -q -tAc "select pg_relation_filenode('xa_t') = $C" >> nodes.txt
  psql -q -tA -F '|' -c "select attname, atthasmissing, attmissingval from pg_attribute where attrelid = 'xa_t'::regclass and attname = 'flag'" >> miss.txt
  psql -q -tAc "select string_agg(attname, ',' order by attnum) from pg_attribute where attrelid = 'xa_t'::regclass and attnum > 0 and not attisdropped" > cols.txt
  psql -c "ALTER TABLE xa_t ADD COLUMN must text NOT NULL" 2>&1 | head -1 > refused.txt
  cat nodes.txt miss.txt cols.txt refused.txt
```

```task
id: xa-drop
title: "What the drop takes with it"
goal: |
  Work in `/home/learner/lab/schema/alter/drop`. The table `xa_d (id int PRIMARY KEY, pad text)` holds
  fifty thousand rows, has an index called `xa_d_pad` on its `pad` column, and has a view `xa_dv`
  selecting both columns.

  Try to drop `pad` while the view is there, keeping the first three lines of the refusal. Then drop
  the view and drop the column for real, reading the index list before and after, and the catalog row
  the dropped column leaves behind. Finally rewrite the table with a full vacuum.

  Write four files:

  1. `dep.txt`: three lines, the refusal from the first attempt.
  2. `idx.txt`: two lines, the index names of the table as one comma separated list before the drop
     and then after it.
  3. `gone.txt`: one line, `attname|attnum|attisdropped` for the dropped column.
  4. `size.txt`: two lines - `t` or `f` for whether the file node survived the drop, and then `t` or
     `f` for whether the file is smaller after the full vacuum than it was before the drop.
folder: /home/learner/lab/schema/alter/drop
setup: |
  mkdir -p /home/learner/lab/schema/alter/drop
  rm -f /home/learner/lab/schema/alter/drop/*.txt
  psql -q -c "DROP VIEW IF EXISTS xa_dv" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xa_d CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xa_d (id int PRIMARY KEY, pad text)" 2>/dev/null
  psql -q -c "INSERT INTO xa_d SELECT g, repeat('x', 100) FROM generate_series(1,50000) g" 2>/dev/null
  psql -q -c "CREATE INDEX xa_d_pad ON xa_d (pad)" 2>/dev/null
  psql -q -c "CREATE VIEW xa_dv AS SELECT id, pad FROM xa_d" 2>/dev/null
hints:
  - "The refusal names the dependent object in its detail line and offers a keyword in its hint line."
  - "The size has to be read into a shell variable before the drop, because afterwards it is too late."
  - "Only one row of pg_attribute for this table has attisdropped set."
checks:
  - name: A view refuses to let its column go
    run: cd /home/learner/lab/schema/alter/drop && test -s dep.txt && cat dep.txt
    expect: |
      ERROR:  cannot drop column pad of table xa_d because other objects depend on it
      DETAIL:  view xa_dv depends on column pad of table xa_d
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
  - name: The index on the column went with it, and said nothing
    run: cd /home/learner/lab/schema/alter/drop && test -s idx.txt && cat idx.txt
    expect: |
      xa_d_pad,xa_d_pkey
      xa_d_pkey
  - name: The column keeps its number under a name nothing can match
    run: cd /home/learner/lab/schema/alter/drop && test -s gone.txt && cat gone.txt
    expect: "........pg.dropped.2........|2|t"
  - name: The bytes left when the table was rewritten, not when the column was dropped
    run: cd /home/learner/lab/schema/alter/drop && test -s size.txt && cat size.txt
    expect: |
      t
      t
solution: |
  cd /home/learner/lab/schema/alter/drop
  psql -c "ALTER TABLE xa_d DROP COLUMN pad" 2>&1 | head -3 > dep.txt
  psql -q -tAc "select string_agg(indexname, ',' order by indexname) from pg_indexes where tablename = 'xa_d'" > idx.txt
  psql -q -c "DROP VIEW xa_dv"
  D=$(psql -tAc "select pg_relation_filenode('xa_d')")
  S=$(psql -tAc "select pg_relation_size('xa_d')")
  psql -q -c "ALTER TABLE xa_d DROP COLUMN pad"
  psql -q -tAc "select string_agg(indexname, ',' order by indexname) from pg_indexes where tablename = 'xa_d'" >> idx.txt
  psql -q -tAc "select pg_relation_filenode('xa_d') = $D" > size.txt
  psql -q -tA -F '|' -c "select attname, attnum, attisdropped from pg_attribute where attrelid = 'xa_d'::regclass and attisdropped" > gone.txt
  psql -q -c "VACUUM FULL xa_d"
  psql -q -tAc "select pg_relation_size('xa_d') < $S" >> size.txt
  cat dep.txt idx.txt gone.txt size.txt
```

```task
id: xa-rename
title: "Two renames and one view"
goal: |
  Work in `/home/learner/lab/schema/alter/rename`. The table `xa_r (id int PRIMARY KEY, old_name text)`
  holds `1, one` and `2, two`, and the view `xa_rv` selects both of its columns.

  Rename the column `old_name` to `new_name`, then rename the table to `xa_r2`, and find out what
  followed and what did not.

  Write four files:

  1. `num.txt`: one line, `attname|attnum` for the renamed column.
  2. `view.txt`: one line, `body|from` - whether the view definition now contains the text
     `new_name AS old_name`, and whether it reads from `xa_r2`, each `t` or `f`.
  3. `rows.txt`: two lines, `id|old_name` from the view, ordered by id, read under the view's own
     column name.
  4. `idxname.txt`: one line, `tablename|indexname` for the table's only index.
folder: /home/learner/lab/schema/alter/rename
setup: |
  mkdir -p /home/learner/lab/schema/alter/rename
  rm -f /home/learner/lab/schema/alter/rename/*.txt
  psql -q -c "DROP VIEW IF EXISTS xa_rv" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xa_r, xa_r2 CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xa_r (id int PRIMARY KEY, old_name text)" 2>/dev/null
  psql -q -c "INSERT INTO xa_r VALUES (1, 'one'), (2, 'two')" 2>/dev/null
  psql -q -c "CREATE VIEW xa_rv AS SELECT id, old_name FROM xa_r" 2>/dev/null
hints:
  - "pg_get_viewdef with a second argument of true prints the definition the way psql does."
  - "The tilde operator asks whether a string matches a regular expression."
  - "The view was created with one column name and the rename did not reach it."
checks:
  - name: The column kept its number through the rename
    run: cd /home/learner/lab/schema/alter/rename && test -s num.txt && cat num.txt
    expect: "new_name|2"
  - name: The definition followed both renames
    run: cd /home/learner/lab/schema/alter/rename && test -s view.txt && cat view.txt
    expect: "t|t"
  - name: The view still answers under the old name
    run: cd /home/learner/lab/schema/alter/rename && test -s rows.txt && cat rows.txt
    expect: |
      1|one
      2|two
  - name: The index is still named after the old table
    run: cd /home/learner/lab/schema/alter/rename && test -s idxname.txt && cat idxname.txt
    expect: "xa_r2|xa_r_pkey"
solution: |
  cd /home/learner/lab/schema/alter/rename
  psql -q -c "ALTER TABLE xa_r RENAME COLUMN old_name TO new_name"
  psql -q -c "ALTER TABLE xa_r RENAME TO xa_r2"
  psql -q -tA -F '|' -c "select attname, attnum from pg_attribute where attrelid = 'xa_r2'::regclass and attname = 'new_name'" > num.txt
  psql -q -tA -F '|' -c "select pg_get_viewdef('xa_rv', true) ~ 'new_name AS old_name', pg_get_viewdef('xa_rv', true) ~ 'FROM xa_r2'" > view.txt
  psql -q -tA -F '|' -c "select id, old_name from xa_rv order by id" > rows.txt
  psql -q -tA -F '|' -c "select tablename, indexname from pg_indexes where tablename = 'xa_r2'" > idxname.txt
  cat num.txt view.txt rows.txt idxname.txt
```
