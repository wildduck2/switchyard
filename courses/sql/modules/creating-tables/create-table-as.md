---
id: create-table-as
title: "CREATE TABLE AS"
summary: "One statement builds a table out of a query result. What it copies is column names, types and collations; what it drops is every default, constraint, index, identity, comment and statistic. The two command tags it can return, the column list that renames the output, SELECT INTO as the older spelling, and LIKE INCLUDING ALL for the opposite job of copying a definition and no rows."
minutes: 30
objectives:
  - Build a table from a query and read the command tag the server returns
  - List what the copy inherits from the source and what it leaves behind
  - Rename the copy's columns, and say what happens with too few or too many names
  - Explain where a copied column's name and type come from when the query has neither
  - Use WITH NO DATA, LIMIT 0 and IF NOT EXISTS, and tell their tags apart
  - Copy a definition instead of a result with LIKE and its INCLUDING options
sources:
  - title: "PostgreSQL CREATE TABLE AS"
    url: https://www.postgresql.org/docs/18/sql-createtableas.html
  - title: "PostgreSQL SELECT INTO"
    url: https://www.postgresql.org/docs/18/sql-selectinto.html
resources:
  - title: "PostgreSQL CREATE TABLE, the LIKE clause"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
    kind: reference
  - title: "PostgreSQL ANALYZE"
    url: https://www.postgresql.org/docs/18/sql-analyze.html
    kind: reference
---

Every table so far was described column by column. `CREATE TABLE AS` describes one with a query
instead: run this, keep the answer. It is the fastest way to snapshot a result, to stage a migration,
or to try an idea on a copy of real rows, and it is the fastest way to lose every rule the original
table had, because what it copies is the *result* of a query and a result has no constraints.

## A table from a query

Start with a source table that has one of everything:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS src CASCADE"
$ psql -c "CREATE TABLE src (id int PRIMARY KEY, name text NOT NULL DEFAULT 'anon', total numeric(12,2) GENERATED ALWAYS AS (id * 2) STORED, note text UNIQUE, created date DEFAULT current_date, CONSTRAINT src_id_pos CHECK (id > 0))"
CREATE TABLE
$ psql -q -c "CREATE INDEX src_name ON src (name)"
$ psql -q -c "COMMENT ON TABLE src IS 'the original'"
$ psql -q -c "COMMENT ON COLUMN src.name IS 'who wrote it'"
$ psql -q -c "INSERT INTO src (id, name, note) VALUES (1, 'ada', 'first'), (2, 'bob', 'second')"
$ psql -c "\d src"
                                   Table "public.src"
 Column  |     Type      | Collation | Nullable |                Default
---------+---------------+-----------+----------+---------------------------------------
 id      | integer       |           | not null |
 name    | text          |           | not null | 'anon'::text
 total   | numeric(12,2) |           |          | generated always as ((id * 2)) stored
 note    | text          |           |          |
 created | date          |           |          | CURRENT_DATE
Indexes:
    "src_pkey" PRIMARY KEY, btree (id)
    "src_name" btree (name)
    "src_note_key" UNIQUE CONSTRAINT, btree (note)
Check constraints:
    "src_id_pos" CHECK (id > 0)
```

Five columns, two defaults, a generated column, a primary key, a unique constraint, a plain index, a
check constraint and two comments. Now copy it:

```console runnable
$ psql -c "CREATE TABLE dst AS SELECT * FROM src"
SELECT 2
```

The tag is the first surprise. `CREATE TABLE AS` reports `SELECT` and the number of rows, because
what it did was run a select; the table is a side effect. Scripts that check for a `CREATE TABLE`
tag here will not find one.

```console runnable
$ psql -c "\d dst"
                    Table "public.dst"
 Column  |     Type      | Collation | Nullable | Default
---------+---------------+-----------+----------+---------
 id      | integer       |           |          |
 name    | text          |           |          |
 total   | numeric(12,2) |           |          |
 note    | text          |           |          |
 created | date          |           |          |
```

Five columns with the right names and the right types, including the `numeric(12,2)` precision, and
not one other thing in the whole description. The rows are there:

```console runnable
$ psql -c "select * from dst order by id"
 id | name | total |  note  |  created
----+------+-------+--------+------------
  1 | ada  |  2.00 | first  | 2026-10-25
  2 | bob  |  4.00 | second | 2026-10-25
(2 rows)
```

`total` holds 2.00 and 4.00 as plain numbers now. Nothing recomputes them, and nothing stops a later
update from making them wrong.

## What the copy did not inherit

The catalog is blunt about it. No indexes, no constraints, no comment:

```console runnable
$ psql -tA -F '|' -c "select relname, relkind, relpersistence, relhasindex from pg_class where relname in ('src','dst') order by relname"
dst|r|p|f
src|r|p|t
$ psql -tA -F '|' -c "select (select count(*) from pg_index where indrelid = 'dst'::regclass), (select count(*) from pg_constraint where conrelid = 'dst'::regclass), coalesce(obj_description('dst'::regclass), 'none')"
0|0|none
```

No column is marked not-null, none has a default, and none is generated:

```console runnable
$ psql -tA -F '|' -c "select attname, attnotnull, atthasdef, attgenerated from pg_attribute where attrelid = 'dst'::regclass and attnum > 0 order by attnum"
id|f|f|
name|f|f|
total|f|f|
note|f|f|
created|f|f|
```

Three letters' worth of difference per column, and every one of them is a rule the original table
enforced. The list of what is lost is the whole of the previous four lessons: primary keys, unique
and check constraints covered by [[constraints]], defaults, identity, generation expressions,
indexes, comments, triggers, foreign keys, row-level security and storage parameters.

Identity is worth seeing on its own, because it is the one people expect to survive:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS csrc CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS ccopy CASCADE"
$ psql -q -c 'CREATE TABLE csrc (id int GENERATED BY DEFAULT AS IDENTITY, tag text COLLATE "C")'
$ psql -q -c "INSERT INTO csrc (tag) VALUES ('b'), ('A')"
$ psql -c "CREATE TABLE ccopy AS SELECT * FROM csrc"
SELECT 2
$ psql -tA -F '|' -c "select attname, attidentity, coalesce(nullif(attcollation, 0)::regcollation::text, 'default') from pg_attribute where attrelid = 'csrc'::regclass and attnum > 0 order by attnum"
id|d|default
tag||"C"
$ psql -tA -F '|' -c "select attname, attidentity, coalesce(nullif(attcollation, 0)::regcollation::text, 'default') from pg_attribute where attrelid = 'ccopy'::regclass and attnum > 0 order by attnum"
id||default
tag||"C"
```

The identity marking is gone and no sequence was created for the copy:

```console runnable
$ psql -tA -c "select count(*) from pg_sequences where sequencename like 'ccopy%'"
0
```

The collation did survive, and that is not an exception: a collation is part of the type of the
expression the query returned, and the copy's columns are typed from those expressions. Anything
that is part of a value's type comes along. Anything that is a rule about a table does not.

## The statistics are missing too

A fresh copy has never been examined, so the planner has nothing to go on:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS guess CASCADE"
$ psql -c "CREATE TABLE guess AS SELECT g AS a FROM generate_series(1,5000) g"
SELECT 5000
$ psql -tA -F '|' -c "select reltuples, relpages from pg_class where relname = 'guess'"
-1|0
```

`-1` means never analysed, which is different from zero rows. The planner falls back to a guess based
on the file size it finds:

```console runnable
$ psql -tAq -c "explain select * from guess"
Seq Scan on guess  (cost=0.00..113.60 rows=8160 width=4)
```

Eight thousand one hundred and sixty, for a table of five thousand rows. One `ANALYZE` fixes it:

```console runnable
$ psql -q -c "ANALYZE guess"
$ psql -tA -F '|' -c "select reltuples, relpages from pg_class where relname = 'guess'"
5000|32
$ psql -tAq -c "explain select * from guess"
Seq Scan on guess  (cost=0.00..82.00 rows=5000 width=4)
```

Autovacuum will get there on its own, but not before the next query, so a staging table that is
created and immediately joined to deserves an explicit `ANALYZE`. [[explain-and-the-planner]] is
where those numbers come from.

```console runnable
$ psql -q -c "DROP TABLE guess"
```

## Renaming the columns on the way out

A column list between the table name and `AS` renames the query's output:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS dst2 CASCADE"
$ psql -c "CREATE TABLE dst2 (who, what) AS SELECT name, note FROM src"
SELECT 2
$ psql -tA -F '|' -c "select attname, atttypid::regtype from pg_attribute where attrelid = 'dst2'::regclass and attnum > 0 order by attnum"
who|text
what|text
```

Names only: there are no types in that list, because the types come from the query and cannot be
overridden. Fewer names than the query has columns is allowed, and the remainder keep the names the
query gave them:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS dst3 CASCADE"
$ psql -c "CREATE TABLE dst3 (only_one) AS SELECT name, note FROM src"
SELECT 2
$ psql -tA -c "select attname from pg_attribute where attrelid = 'dst3'::regclass and attnum > 0 order by attnum"
only_one
note
```

More names than columns is an error, and a useful one: it is the mistake you make when the query
changes and the list does not.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS dst10 CASCADE"
$ psql -c "CREATE TABLE dst10 (a, b, c) AS SELECT name, note FROM src"
ERROR:  too many column names were specified
```

## Where a column's name comes from when the query has none

A query does not have to name its output. Then the server's placeholder becomes the column name,
verbatim, punctuation and all:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS dst11 CASCADE"
$ psql -c "CREATE TABLE dst11 AS SELECT 1"
SELECT 1
$ psql -tA -F '|' -c "select attname, atttypid::regtype from pg_attribute where attrelid = 'dst11'::regclass and attnum > 0 order by attnum"
?column?|integer
```

A column called `?column?` has to be quoted in every query that mentions it afterwards. Two of them
is an error rather than a nuisance, because they collide:

```console runnable
$ psql -c "CREATE TABLE dst5 AS SELECT 1, 2 + 2"
ERROR:  column "?column?" specified more than once
```

Function calls do better, because a function call is named after its function:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS dst12 CASCADE"
$ psql -c "CREATE TABLE dst12 AS SELECT count(*) FROM src"
SELECT 1
$ psql -tA -F '|' -c "select attname, atttypid::regtype from pg_attribute where attrelid = 'dst12'::regclass and attnum > 0 order by attnum"
count|bigint
```

`bigint`, not `int`: the copy's type is whatever the expression's type was, and `count` returns
`bigint`. The same rule decides what happens to a bare literal, which has no type of its own until
something gives it one:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS dst6 CASCADE"
$ psql -c "CREATE TABLE dst6 AS SELECT 'x' AS c, null AS d"
SELECT 1
$ psql -tA -F '|' -c "select attname, atttypid::regtype from pg_attribute where attrelid = 'dst6'::regclass and attnum > 0 order by attnum"
c|text
d|text
```

Both columns are `text`, including the one that is nothing but a null. An untyped literal resolves
to `text` when nothing else decides, and a table built from such a query inherits that choice
permanently. Casting in the query is how you take the decision back: `null::date AS d` makes a date
column. [[type-conversion]] has the full set of rules.

Two columns with the same real name collide the same way the placeholders did:

```console runnable
$ psql -c "CREATE TABLE dst7 AS SELECT id, id FROM src"
ERROR:  column "id" specified more than once
```

## Two tags, and the statement that runs nothing

`WITH NO DATA` builds the shape and skips the rows. The tag changes with it:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS dst4 CASCADE"
$ psql -c "CREATE TABLE dst4 AS SELECT * FROM src WITH NO DATA"
CREATE TABLE AS
$ psql -tA -c "select count(*) from dst4"
0
```

`CREATE TABLE AS` is the tag when no rows were selected, and `SELECT n` is the tag when they were.
The older idiom reaches the same table through the query, and keeps the other tag:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS z1 CASCADE"
$ psql -c "CREATE TABLE z1 AS SELECT * FROM src LIMIT 0"
SELECT 0
```

Both leave an empty table with no statistics. `WITH NO DATA` says what it means and does not have to
plan a query that returns nothing, so prefer it.

`IF NOT EXISTS` is the third way to run nothing, and the one that catches people out:

```console runnable
$ psql -c "CREATE TABLE IF NOT EXISTS dst AS SELECT 1 AS n"
NOTICE:  relation "dst" already exists, skipping
CREATE TABLE AS
$ psql -tA -c "select count(*) from dst"
2
```

The notice, the `CREATE TABLE AS` tag, and a table that still holds the five columns and two rows it
had before. The query was not run and nothing was appended. `IF NOT EXISTS` on this statement means
*skip the whole thing*, not *add the rows if the table is there*.

## SELECT INTO, the same thing in older clothes

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS dst8 CASCADE"
$ psql -c "SELECT * INTO dst8 FROM src WHERE id = 1"
SELECT 1
$ psql -tA -c "select count(*) from dst8"
1
```

Same effect, same tag, fewer options: `SELECT INTO` cannot take a column list, `WITH NO DATA` or
storage parameters, and it reads as a query rather than as a definition. PostgreSQL keeps it for
compatibility and its own documentation recommends `CREATE TABLE AS` instead. There is a sharper
reason to avoid the habit: inside a PL/pgSQL function `SELECT ... INTO` assigns a row to variables
and creates no table at all, so the same words mean two different things depending on where they are
written. [[functions-and-procedures]] is where that version lives.

## The other shapes of the statement

A query can be a bare table reference, which is the shortest full-copy spelling there is:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS dst9 CASCADE"
$ psql -c "CREATE TABLE dst9 AS TABLE src"
SELECT 2
```

It can also be a prepared statement, with its parameters supplied at that moment:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS pr CASCADE"
$ psql -c 'PREPARE q (int) AS SELECT id, name FROM src WHERE id = $1; CREATE TABLE pr AS EXECUTE q(2);'
PREPARE
SELECT 1
```

The new table takes storage parameters like any other, before the `AS`:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ff CASCADE"
$ psql -c "CREATE TABLE ff WITH (fillfactor = 70) AS SELECT * FROM src"
SELECT 2
$ psql -tA -c "select reloptions from pg_class where relname = 'ff'"
{fillfactor=70}
```

And it takes the persistence keywords, which is how most reporting work actually uses it - an
unlogged copy is cheaper to build because it writes no WAL:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ulog CASCADE"
$ psql -c "CREATE UNLOGGED TABLE ulog AS SELECT * FROM src"
SELECT 2
$ psql -tA -F '|' -c "select relname, relpersistence from pg_class where relname = 'ulog'"
ulog|u
```

A temporary copy is cheaper still, and disappears when the session ends. Each `psql -c` is its own
session, so the next command cannot even see it:

```console runnable
$ psql -c "CREATE TEMP TABLE tmpc AS SELECT * FROM src"
SELECT 2
$ psql -tA -c "select count(*) from pg_class where relname = 'tmpc'"
0
```

The next lesson is about those two keywords and what each one trades away.

## The rows land in the query's order

A copy is written row by row in the order the query produced them, so an `ORDER BY` in a
`CREATE TABLE AS` decides the physical order of the new file:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ord CASCADE"
$ psql -q -c "CREATE TABLE ord AS SELECT id, name FROM src ORDER BY id DESC"
$ psql -tA -F '|' -c "select ctid, id from ord"
(0,1)|2
(0,2)|1
```

The first tuple on the first page is `id` 2. That is worth having when the copy will be scanned in
that order, and worth nothing afterwards: the first update moves a row to the end of the file, and a
query without an `ORDER BY` is still entitled to return rows in any order it likes. Treat it as a
one-off clustering, not as a property of the table.

## The whole thing is one transaction

Unlike the sequence in the previous lesson, this statement obeys a rollback completely:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS roll CASCADE"
$ psql -c "BEGIN; CREATE TABLE roll AS SELECT * FROM src; SELECT count(*) FROM roll; ROLLBACK;"
BEGIN
SELECT 2
 count
-------
     2
(1 row)

ROLLBACK
$ psql -c "select count(*) from roll"
ERROR:  relation "roll" does not exist
LINE 1: select count(*) from roll
                             ^
```

The table existed, held rows and answered a query inside the transaction, and left nothing behind.
That makes `CREATE TABLE AS` safe to use mid-migration: if the step fails, the staging table goes
with it.

## When you want the definition and not the rows

`CREATE TABLE AS` is the wrong tool for copying a table's design. The right one is the `LIKE` clause
inside an ordinary `CREATE TABLE`, which copies column names, types and - unlike anything else here -
the not-null markings:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS lk CASCADE"
$ psql -c "CREATE TABLE lk (LIKE src)"
CREATE TABLE
$ psql -c "\d lk"
                    Table "public.lk"
 Column  |     Type      | Collation | Nullable | Default
---------+---------------+-----------+----------+---------
 id      | integer       |           | not null |
 name    | text          |           | not null |
 total   | numeric(12,2) |           |          |
 note    | text          |           |          |
 created | date          |           |          |
```

A real `CREATE TABLE` tag, no rows at all, and `not null` on the two columns that had it, one of
them only because it was the primary key. Everything else is opt-in, one clause at a time:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS lk3 CASCADE"
$ psql -q -c "CREATE TABLE lk3 (LIKE src INCLUDING DEFAULTS)"
$ psql -c "\d lk3"
                      Table "public.lk3"
 Column  |     Type      | Collation | Nullable |   Default
---------+---------------+-----------+----------+--------------
 id      | integer       |           | not null |
 name    | text          |           | not null | 'anon'::text
 total   | numeric(12,2) |           |          |
 note    | text          |           |          |
 created | date          |           |          | CURRENT_DATE
```

The two defaults arrived and the generation expression did not, because a generation expression is
not a default here - it has its own `INCLUDING GENERATED`. `INCLUDING ALL` turns every option on at
once:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS lk2 CASCADE"
$ psql -c "CREATE TABLE lk2 (LIKE src INCLUDING ALL)"
CREATE TABLE
$ psql -c "\d lk2"
                                   Table "public.lk2"
 Column  |     Type      | Collation | Nullable |                Default
---------+---------------+-----------+----------+---------------------------------------
 id      | integer       |           | not null |
 name    | text          |           | not null | 'anon'::text
 total   | numeric(12,2) |           |          | generated always as ((id * 2)) stored
 note    | text          |           |          |
 created | date          |           |          | CURRENT_DATE
Indexes:
    "lk2_pkey" PRIMARY KEY, btree (id)
    "lk2_name_idx" btree (name)
    "lk2_note_key" UNIQUE CONSTRAINT, btree (note)
Check constraints:
    "src_id_pos" CHECK (id > 0)
```

The defaults, the generation expression, the primary key, the unique constraint, the plain index and
the check constraint are all there. The indexes were renamed after the new table; the check
constraint kept the name it had on `src`, because constraint names only have to be unique within one
table. Comments come across for columns but not for the table itself:

```console runnable
$ psql -tA -F '|' -c "select coalesce(obj_description('lk2'::regclass), 'none'), coalesce(col_description('lk2'::regclass, 2), 'none')"
none|who wrote it
$ psql -tA -c "select count(*) from lk2"
0
```

Zero rows, which is the whole point. And every rule is live from the first insert:

```console runnable
$ psql -q -c "INSERT INTO lk2 (id) VALUES (9)"
$ psql -tA -F '|' -c "select id, name, total, created = current_date as today from lk2"
9|anon|18.00|t
$ psql -c "INSERT INTO lk2 (id) VALUES (9)"
ERROR:  duplicate key value violates unique constraint "lk2_pkey"
DETAIL:  Key (id)=(9) already exists.
```

So the honest way to copy a table and its rows is two statements: `LIKE ... INCLUDING ALL`, then an
`INSERT ... SELECT`. [[changing-a-live-schema]] uses exactly that pair to rebuild a table in place.

## What LIKE still leaves out

The option list is closed, and the server will tell you so:

```console runnable
$ psql -c "CREATE TABLE lk4 (LIKE src INCLUDING TRIGGERS)"
ERROR:  syntax error at or near "TRIGGERS"
LINE 1: CREATE TABLE lk4 (LIKE src INCLUDING TRIGGERS)
                                             ^
```

There is no option for triggers, and none for foreign keys either. A table whose rows point at
another table loses that link in the copy:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS child2 CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS child CASCADE"
$ psql -q -c "CREATE TABLE child (id int REFERENCES src(id), seq int GENERATED BY DEFAULT AS IDENTITY)"
$ psql -q -c "CREATE TABLE child2 (LIKE child INCLUDING ALL)"
$ psql -tA -F '|' -c "select conname, contype::text from pg_constraint where conrelid = 'child'::regclass order by conname"
child_id_fkey|f
child_seq_not_null|n
$ psql -tA -F '|' -c "select conname, contype::text from pg_constraint where conrelid = 'child2'::regclass order by conname"
child_seq_not_null|n
```

`f` is a foreign key and `n` is a not-null constraint. The copy kept the second and not the first.
The identity did come across, with a sequence of its own:

```console runnable
$ psql -c "\d child2"
                           Table "public.child2"
 Column |  Type   | Collation | Nullable |             Default
--------+---------+-----------+----------+----------------------------------
 id     | integer |           |          |
 seq    | integer |           | not null | generated by default as identity
$ psql -tA -c "select count(*) from pg_sequences where sequencename like 'child2%'"
1
```

`EXCLUDING` turns single options back off, and one of them is sharper than it looks:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS lk4 CASCADE"
$ psql -c "CREATE TABLE lk4 (LIKE src INCLUDING ALL EXCLUDING INDEXES)"
CREATE TABLE
$ psql -tA -F '|' -c "select (select count(*) from pg_index where indrelid = 'lk4'::regclass), (select count(*) from pg_constraint where conrelid = 'lk4'::regclass and contype = 'c')"
0|1
```

No indexes at all, which means no primary key and no unique constraint either, since both are
indexes underneath. The check constraint survives because it needs none. Loading a large table and
then adding the indexes afterwards is a real technique, covered in [[large-tables]]; just be aware
which constraints walk out with them.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS lk CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS lk2 CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS lk3 CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS lk4 CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS child2 CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS child CASCADE"
```

## The same job in SQLite

SQLite has `CREATE TABLE AS SELECT` with the same meaning and the same forgetfulness. Its
`pragma table_info` shows what the copy kept:

```console runnable
$ sqlite3 ":memory:" "create table s (id integer primary key, name text not null default 'anon', n int); insert into s (id, n) values (1, 5); create table d as select * from s; select * from d; select 'info'; pragma table_info(s); select 'copy'; pragma table_info(d);"
1|anon|5
info
0|id|INTEGER|0||1
1|name|TEXT|1|'anon'|0
2|n|INT|0||0
copy
0|id|INT|0||0
1|name|TEXT|0||0
2|n|INT|0||0
```

The source has a not-null column, a default and a primary key in the last field of its row; the copy
has none of the three. Even the declared type shifted from `INTEGER` to `INT`, which matters in
SQLite because `INTEGER PRIMARY KEY` is the one spelling that means *this column is the rowid*.

There is no `LIKE` clause to fall back on:

```console runnable
$ sqlite3 ":memory:" "create table s (a int); create table d like s;"
Error: in prepare, near "like": syntax error
  create table d like s;
                 ^--- error here
```

Copying a definition in SQLite means reading it back as text from `sqlite_master` and running it
again with a new name.

## The same job in MySQL

MySQL keeps more than the other two, which is its own kind of trap:

```console runnable
$ mysql learner -e "drop table if exists s; drop table if exists d; create table s (id int primary key, name varchar(20) not null default 'anon', total decimal(12,2) generated always as (id * 2) stored, key name_idx (name)); insert into s (id, name) values (1, 'ada'), (2, 'bob'); create table d as select * from s; select * from d;"
id	name	total
1	ada	2.00
2	bob	4.00
$ mysql learner -e "show create table d\G"
*************************** 1. row ***************************
       Table: d
Create Table: CREATE TABLE `d` (
  `id` int NOT NULL,
  `name` varchar(20) NOT NULL DEFAULT 'anon',
  `total` decimal(12,2) DEFAULT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```

The not-null markings and the default came across, while the primary key, the index and the
generation expression did not - and the generated column became an ordinary nullable one holding the
numbers it had. A copy that keeps half the rules is harder to reason about than one that keeps none.

MySQL does have the definition-only form, spelled `CREATE TABLE ... LIKE` with no parentheses, and it
copies everything including the indexes:

```console runnable
$ mysql learner -e "drop table if exists d2; create table d2 like s; show create table d2\G"
*************************** 1. row ***************************
       Table: d2
Create Table: CREATE TABLE `d2` (
  `id` int NOT NULL,
  `name` varchar(20) NOT NULL DEFAULT 'anon',
  `total` decimal(12,2) GENERATED ALWAYS AS ((`id` * 2)) STORED,
  PRIMARY KEY (`id`),
  KEY `name_idx` (`name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
$ mysql learner -N -B -e "select count(*) from d2;"
0
```

And `SELECT INTO` is not a table-building statement there at all. It assigns to variables, so the
PostgreSQL spelling is a parse error:

```console runnable
$ mysql learner -e "select * into d3 from s;"
ERROR 1327 (42000) at line 1: Undeclared variable: d3
```

Three engines, three answers about what a copy keeps, which is reason enough to write the definition
out when it matters. [[other-engines]] collects the rest of these differences.

```console runnable
$ mysql learner -e "drop table if exists s; drop table if exists d; drop table if exists d2;"
```

```quiz
id: ca-tag
question: "A script runs CREATE TABLE AS and checks the command tag the server returns. What does it get when the query produced rows?"
options:
  - text: "SELECT and the row count, because the statement ran a query"
    correct: true
  - text: "CREATE TABLE, like any other table-creating statement"
  - text: "CREATE TABLE AS, with no row count"
  - text: "INSERT and the row count, since rows were written"
explain: "The tag is SELECT with the number of rows, and it is CREATE TABLE AS only when no rows were selected, as with WITH NO DATA or a skipped IF NOT EXISTS. A script that keys off CREATE TABLE will miss the successful case."
```
```quiz
id: ca-not-inherited
question: "A table with a primary key, a default, a generated column, an index and a comment is copied with CREATE TABLE AS. What does the copy have?"
options:
  - text: "The column names and types, with their collations, and nothing else"
    correct: true
  - text: "Everything except the comment"
  - text: "The columns and the primary key, since a key is part of the shape"
  - text: "Everything, because the copy is of the table"
explain: "A query result has no rules, so the copy has none either. Names, types and collations survive because they belong to the expressions the query returned; the primary key, the unique and check constraints, the defaults, the generation expression, the index and both comments do not."
```
```quiz
id: ca-identity
question: "The source table's key column is GENERATED BY DEFAULT AS IDENTITY. What is that column in a CREATE TABLE AS copy?"
options:
  - text: "A plain integer column, with no identity and no sequence anywhere"
    correct: true
  - text: "An identity column sharing the original's sequence"
  - text: "An identity column with a new sequence of its own"
  - text: "An integer column with a default of nextval on the old sequence"
explain: "The copy holds the numbers that were handed out and no machinery to hand out more, so the first insert that omits the column stores a null. Nothing in the catalog links the two tables, and no sequence is created."
```
```quiz
id: ca-stats
question: "Straight after a CREATE TABLE AS of five thousand rows, pg_class reports reltuples of -1 for the new table. What does that mean?"
options:
  - text: "It has never been analysed, so the planner estimates from the file size instead"
    correct: true
  - text: "The table is empty"
  - text: "The statistics are stale but usable"
  - text: "The count is unknown because the table is unlogged"
explain: "Minus one is the never-analysed marker, which is deliberately different from zero. Until autovacuum or an explicit ANALYZE runs, the planner guesses from how many pages the file has, and the guess can be off by thousands of rows on a table that is about to be joined."
```
```quiz
id: ca-if-not-exists
question: "CREATE TABLE IF NOT EXISTS t AS SELECT ... runs against a table t that already exists. What happens?"
options:
  - text: "A notice, and nothing else: the query is not even run"
    correct: true
  - text: "The rows the query returns are appended to t"
  - text: "An error, because the table exists"
  - text: "The table is replaced by the query's result"
explain: "The clause guards the whole statement, so the query is skipped along with the table creation and the tag is CREATE TABLE AS. Using it to top up a table is a common and silent mistake; INSERT INTO with a select is what that wants."
```
```quiz
id: ca-unnamed
question: "Why does CREATE TABLE t AS SELECT 1, 2 + 2 fail?"
options:
  - text: "Both columns would be called the same placeholder name"
    correct: true
  - text: "A query without a FROM clause cannot build a table"
  - text: "Integer literals have no type until something gives them one"
  - text: "A table needs at least one named column in its definition"
explain: "An expression with no alias gets the placeholder name, and two of them collide, so the server reports that the column was specified more than once. One such column is accepted and leaves you a column that has to be quoted forever after; alias every expression instead."
```
```quiz
id: ca-like-plain
question: "CREATE TABLE b (LIKE a) copies which of these from a?"
options:
  - text: "Column names and types, and the not-null markings"
    correct: true
  - text: "Column names and types only"
  - text: "Everything except the rows"
  - text: "Everything except the indexes"
explain: "Not-null is the one rule the plain form brings, which is why a primary key column arrives marked not null even though the key itself does not. Defaults, generation expressions, identity, indexes, constraints, comments and statistics each have their own INCLUDING option."
```
```quiz
id: ca-like-fk
question: "A table has a foreign key to another table. What does CREATE TABLE b (LIKE a INCLUDING ALL) do with it?"
options:
  - text: "Nothing: there is no option for foreign keys, so the copy has none"
    correct: true
  - text: "Copies it, since INCLUDING ALL means everything"
  - text: "Copies it but leaves it NOT VALID until it is validated"
  - text: "Refuses the statement, because the copy would need its own name for it"
explain: "INCLUDING ALL covers a closed list of options, and foreign keys and triggers are not on it - naming TRIGGERS is a syntax error. The copy gets the not-null constraints and the identity sequence, and the reference has to be added by hand."
```

```mistakes
- mistake: "Snapshotting a table with CREATE TABLE AS before a risky change"
  fix: "The snapshot has the rows and none of the rules, so restoring from it means recreating every constraint, index and default by hand. Use pg_dump for the table, or LIKE INCLUDING ALL followed by an INSERT with a select."
- mistake: "Checking for a CREATE TABLE tag in a deployment script"
  fix: "A successful copy reports SELECT and a row count. The CREATE TABLE AS tag appears only when no rows were selected, which is the case a script is least likely to be looking for."
- mistake: "Joining to a staging table the moment it is built"
  fix: "A new copy has reltuples of -1 and relpages of 0, so the planner guesses, and a guess that is wrong by an order of magnitude picks the wrong join. Run ANALYZE on the copy before the queries that use it."
- mistake: "Using IF NOT EXISTS to add rows only when the table is missing"
  fix: "It skips the whole statement, the query included, and reports success. If the intent is to create the table once and load it every time, that is two statements: the create, then an INSERT with a select."
- mistake: "Writing SELECT INTO out of habit"
  fix: "It works in plain SQL and means something completely different in PL/pgSQL, where it assigns a row to variables. In MySQL it is for variables and files and will not create a table at all. CREATE TABLE AS says what it does everywhere."
- mistake: "Leaving expressions unaliased in the query"
  fix: "An unnamed expression becomes a column that has to be quoted in every later query, and two of them is an outright error. Alias every expression, and cast the ones whose type you care about, since an untyped literal lands as text."
- mistake: "Relying on ORDER BY in a copy to keep the rows in order"
  fix: "The rows are written in that order once. The first update moves one to the end of the file, and a query without an ORDER BY may return them in any order anyway. Treat it as a one-off clustering of a read-only copy."
- mistake: "Treating LIKE INCLUDING ALL as a complete clone"
  fix: "Foreign keys and triggers have no option and are never copied, and EXCLUDING INDEXES silently takes the primary key and unique constraints with it. Read the copy back with the describe command before trusting it."
```

## Practice

```task
id: ca-what-the-copy-loses
title: "Everything the copy forgot"
goal: |
  Work in `/home/learner/lab/creating-tables/create-table-as/copy`. The setup has removed any table
  called `xa_src` or `xa_dst`.

  Create `xa_src` with three columns - `id` of type `int` as the primary key, `name` of type `text`
  that is `NOT NULL` with a default of the string `anon`, and `doubled` of type `int` generated
  always as `id * 2`, stored. Add an index called `xa_src_name` on `name`, a comment on the table,
  and two rows: id 1 named `ada` and id 2 named `bob`. Then copy the whole table with
  `CREATE TABLE xa_dst AS SELECT * FROM xa_src` and write four files:

  1. `tag.txt`: the command tag that copy printed.
  2. `cols.txt`: one line per column of the copy, `attname|attnotnull|atthasdef|attgenerated`, from
     `pg_attribute`, in column order.
  3. `counts.txt`: one line, `indexes|constraints|comment` for the copy - the number of rows in
     `pg_index` for it, the number in `pg_constraint` for it, and its table comment or the word
     `none` when it has none.
  4. `stats.txt`: two lines, the copy's `reltuples` before and after an `ANALYZE`.
folder: /home/learner/lab/creating-tables/create-table-as/copy
setup: |
  mkdir -p /home/learner/lab/creating-tables/create-table-as/copy
  rm -f /home/learner/lab/creating-tables/create-table-as/copy/*.txt
  psql -q -c "DROP TABLE IF EXISTS xa_dst CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xa_src CASCADE"
hints:
  - "The tag is on stdout, so a plain redirect of the psql call that creates the copy captures it."
  - "coalesce with obj_description gives the word none when there is no comment."
  - "reltuples is a column of pg_class, and the first read has to happen before the ANALYZE."
checks:
  - name: "The copy reports a select, not a create"
    run: cd /home/learner/lab/creating-tables/create-table-as/copy && test -s tag.txt && cat tag.txt
    expect: "SELECT 2"
  - name: "No column kept its not-null, its default or its expression"
    run: cd /home/learner/lab/creating-tables/create-table-as/copy && test -s cols.txt && cat cols.txt
    expect: |
      id|f|f|
      name|f|f|
      doubled|f|f|
  - name: "No index, no constraint, no comment"
    run: cd /home/learner/lab/creating-tables/create-table-as/copy && test -s counts.txt && cat counts.txt
    expect: "0|0|none"
  - name: "Never analysed, then counted"
    run: cd /home/learner/lab/creating-tables/create-table-as/copy && test -s stats.txt && cat stats.txt
    expect: |
      -1
      2
solution: |
  cd ~/lab/creating-tables/create-table-as/copy
  psql -q -c "CREATE TABLE xa_src (id int PRIMARY KEY, name text NOT NULL DEFAULT 'anon', doubled int GENERATED ALWAYS AS (id * 2) STORED)"
  psql -q -c "CREATE INDEX xa_src_name ON xa_src (name)"
  psql -q -c "COMMENT ON TABLE xa_src IS 'the original'"
  psql -q -c "INSERT INTO xa_src (id, name) VALUES (1, 'ada'), (2, 'bob')"
  psql -c "CREATE TABLE xa_dst AS SELECT * FROM xa_src" > tag.txt 2>&1
  psql -tA -F '|' -c "select attname, attnotnull, atthasdef, attgenerated from pg_attribute where attrelid = 'xa_dst'::regclass and attnum > 0 order by attnum" > cols.txt
  psql -tA -F '|' -c "select (select count(*) from pg_index where indrelid = 'xa_dst'::regclass), (select count(*) from pg_constraint where conrelid = 'xa_dst'::regclass), coalesce(obj_description('xa_dst'::regclass), 'none')" > counts.txt
  psql -tA -c "select reltuples from pg_class where relname = 'xa_dst'" > stats.txt
  psql -q -c "ANALYZE xa_dst"
  psql -tA -c "select reltuples from pg_class where relname = 'xa_dst'" >> stats.txt
  cat tag.txt cols.txt counts.txt stats.txt
```

```task
id: ca-names-and-tags
title: "Column lists, placeholders and three ways to run nothing"
goal: |
  Work in `/home/learner/lab/creating-tables/create-table-as/names`. The setup has created `xa_src`
  with the columns `id`, `name` and `doubled` and two rows in it.

  Write four files:

  1. `renamed.txt`: the columns of a copy called `xa_two`, built from `SELECT name, doubled FROM xa_src`
     with a column list renaming them to `who` and `what`. One line per column, `attname|type`, with
     the type as `atttypid` cast to `regtype`.
  2. `partial.txt`: the column names, one per line, of a copy called `xa_one` built from the same
     query with a column list of one name only, `only_one`.
  3. `errors.txt`: the error lines from three statements in this order - a copy called `xa_many`
     built from the same two-column query with a list of three names, a copy called `xa_dup` built
     from `SELECT 1, 2 + 2`, and a copy called `xa_dup` built from `SELECT id, id FROM xa_src`.
  4. `tags.txt`: the output of three statements in this order - a copy called `xa_nd` built from
     `SELECT * FROM xa_src WITH NO DATA`, a copy called `xa_l0` built from the same query with
     `LIMIT 0` instead, and a second attempt at `xa_nd` written with `IF NOT EXISTS`.
folder: /home/learner/lab/creating-tables/create-table-as/names
setup: |
  mkdir -p /home/learner/lab/creating-tables/create-table-as/names
  rm -f /home/learner/lab/creating-tables/create-table-as/names/*.txt
  psql -q -c "DROP TABLE IF EXISTS xa_two CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xa_one CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xa_many CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xa_dup CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xa_nd CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xa_l0 CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xa_src CASCADE"
  psql -q -c "CREATE TABLE xa_src (id int PRIMARY KEY, name text NOT NULL DEFAULT 'anon', doubled int GENERATED ALWAYS AS (id * 2) STORED)"
  psql -q -c "INSERT INTO xa_src (id, name) VALUES (1, 'ada'), (2, 'bob')"
hints:
  - "A column list goes between the table name and the word AS, and holds names only."
  - "The notice from IF NOT EXISTS is on stderr, so redirect it into the file with the tag."
  - "Two of the three errors are the same message about a column being specified more than once, with different names in it."
checks:
  - name: "Both columns renamed, types from the query"
    run: cd /home/learner/lab/creating-tables/create-table-as/names && test -s renamed.txt && cat renamed.txt
    expect: |
      who|text
      what|integer
  - name: "One name given, the other kept from the query"
    run: cd /home/learner/lab/creating-tables/create-table-as/names && test -s partial.txt && cat partial.txt
    expect: |
      only_one
      doubled
  - name: "Too many names, and two collisions"
    run: cd /home/learner/lab/creating-tables/create-table-as/names && test -s errors.txt && cat errors.txt
    expect: |
      ERROR:  too many column names were specified
      ERROR:  column "?column?" specified more than once
      ERROR:  column "id" specified more than once
  - name: "Two tags for no rows, one of them twice"
    run: cd /home/learner/lab/creating-tables/create-table-as/names && test -s tags.txt && cat tags.txt
    expect: |
      CREATE TABLE AS
      SELECT 0
      NOTICE:  relation "xa_nd" already exists, skipping
      CREATE TABLE AS
solution: |
  cd ~/lab/creating-tables/create-table-as/names
  psql -q -c "CREATE TABLE xa_two (who, what) AS SELECT name, doubled FROM xa_src"
  psql -tA -F '|' -c "select attname, atttypid::regtype from pg_attribute where attrelid = 'xa_two'::regclass and attnum > 0 order by attnum" > renamed.txt
  psql -q -c "CREATE TABLE xa_one (only_one) AS SELECT name, doubled FROM xa_src"
  psql -tA -c "select attname from pg_attribute where attrelid = 'xa_one'::regclass and attnum > 0 order by attnum" > partial.txt
  psql -c "CREATE TABLE xa_many (a, b, c) AS SELECT name, doubled FROM xa_src" > errors.txt 2>&1
  psql -c "CREATE TABLE xa_dup AS SELECT 1, 2 + 2" >> errors.txt 2>&1
  psql -c "CREATE TABLE xa_dup AS SELECT id, id FROM xa_src" >> errors.txt 2>&1
  psql -c "CREATE TABLE xa_nd AS SELECT * FROM xa_src WITH NO DATA" > tags.txt 2>&1
  psql -c "CREATE TABLE xa_l0 AS SELECT * FROM xa_src LIMIT 0" >> tags.txt 2>&1
  psql -c "CREATE TABLE IF NOT EXISTS xa_nd AS SELECT * FROM xa_src" >> tags.txt 2>&1
  cat renamed.txt partial.txt errors.txt tags.txt
```

```task
id: ca-definition-without-rows
title: "The definition, with and without everything"
goal: |
  Work in `/home/learner/lab/creating-tables/create-table-as/like`. The setup has created `xa_src`
  with the columns `id`, `name` and `doubled`, an index called `xa_src_name` on `name`, two rows,
  and a second table `xa_kid` whose `id` column references `xa_src (id)`.

  Build two copies of `xa_src` with the `LIKE` clause - `xa_lk` with no options, and `xa_lka` with
  `INCLUDING ALL` - and one copy of `xa_kid` called `xa_kid2` with `INCLUDING ALL`. Then write four
  files:

  1. `plain.txt`: one line per column of `xa_lk`, `attname|attnotnull|atthasdef|attgenerated`, in
     column order.
  2. `all.txt`: the same four fields for `xa_lka`.
  3. `brought.txt`: one line, `indexes|rows` for `xa_lka` - the number of rows in `pg_index` for it,
     and the number of rows in the table itself.
  4. `fk.txt`: two lines, the number of foreign-key constraints in `pg_constraint` for `xa_kid` and
     then for `xa_kid2`.
folder: /home/learner/lab/creating-tables/create-table-as/like
setup: |
  mkdir -p /home/learner/lab/creating-tables/create-table-as/like
  rm -f /home/learner/lab/creating-tables/create-table-as/like/*.txt
  psql -q -c "DROP TABLE IF EXISTS xa_lk CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xa_lka CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xa_kid2 CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xa_kid CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xa_src CASCADE"
  psql -q -c "CREATE TABLE xa_src (id int PRIMARY KEY, name text NOT NULL DEFAULT 'anon', doubled int GENERATED ALWAYS AS (id * 2) STORED)"
  psql -q -c "CREATE INDEX xa_src_name ON xa_src (name)"
  psql -q -c "INSERT INTO xa_src (id, name) VALUES (1, 'ada'), (2, 'bob')"
  psql -q -c "CREATE TABLE xa_kid (id int REFERENCES xa_src(id), note text)"
hints:
  - "The LIKE clause goes inside the parentheses of an ordinary CREATE TABLE, with no column list beside it."
  - "A contype of f is a foreign key; count only those rows."
  - "The plain copy keeps one kind of rule, and the primary key column is marked by it even though the key itself is gone."
  - "Including all brings the index along with the primary key's own index, which makes two."
checks:
  - name: "The plain copy keeps the not-null markings and nothing else"
    run: cd /home/learner/lab/creating-tables/create-table-as/like && test -s plain.txt && cat plain.txt
    expect: |
      id|t|f|
      name|t|f|
      doubled|f|f|
  - name: "Including all brings the default and the expression back"
    run: cd /home/learner/lab/creating-tables/create-table-as/like && test -s all.txt && cat all.txt
    expect: |
      id|t|f|
      name|t|t|
      doubled|f|t|s
  - name: "Two indexes and no rows"
    run: cd /home/learner/lab/creating-tables/create-table-as/like && test -s brought.txt && cat brought.txt
    expect: "2|0"
  - name: "The foreign key did not come along"
    run: cd /home/learner/lab/creating-tables/create-table-as/like && test -s fk.txt && cat fk.txt
    expect: |
      1
      0
solution: |
  cd ~/lab/creating-tables/create-table-as/like
  psql -q -c "CREATE TABLE xa_lk (LIKE xa_src)"
  psql -tA -F '|' -c "select attname, attnotnull, atthasdef, attgenerated from pg_attribute where attrelid = 'xa_lk'::regclass and attnum > 0 order by attnum" > plain.txt
  psql -q -c "CREATE TABLE xa_lka (LIKE xa_src INCLUDING ALL)"
  psql -tA -F '|' -c "select attname, attnotnull, atthasdef, attgenerated from pg_attribute where attrelid = 'xa_lka'::regclass and attnum > 0 order by attnum" > all.txt
  psql -tA -F '|' -c "select (select count(*) from pg_index where indrelid = 'xa_lka'::regclass), (select count(*) from xa_lka)" > brought.txt
  psql -q -c "CREATE TABLE xa_kid2 (LIKE xa_kid INCLUDING ALL)"
  psql -tA -c "select count(*) from pg_constraint where conrelid = 'xa_kid'::regclass and contype = 'f'" > fk.txt
  psql -tA -c "select count(*) from pg_constraint where conrelid = 'xa_kid2'::regclass and contype = 'f'" >> fk.txt
  cat plain.txt all.txt brought.txt fk.txt
```
