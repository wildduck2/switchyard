---
id: changing-a-column-type
title: "Changing a column type"
summary: "Changing a type is the one schema change that can read every row, write every row, or write nothing at all, and the statement looks identical in all three cases."
minutes: 45
objectives:
  - Write a type change with USING and read the error the server gives without one
  - Tell the type changes that rewrite the table from the ones that only write the catalog
  - Show the same statement rewriting or not rewriting depending on the session time zone
  - Read the refusals a cast gets from data that does not fit the new type
  - Find the statistics, views, indexes and constraints a type change carries with it
  - Widen a key on both sides of a foreign key
  - Keep one bad row from stopping a cast
  - Change several columns in one pass and name the lock the statement takes
  - Say what MySQL and SQLite offer in place of ALTER COLUMN TYPE
sources:
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
  - title: "PostgreSQL system information functions"
    url: https://www.postgresql.org/docs/18/functions-info.html
resources:
  - title: "PostgreSQL numeric types"
    url: https://www.postgresql.org/docs/18/datatype-numeric.html
    kind: reference
  - title: "MySQL online DDL operations"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-online-ddl-operations.html
    kind: reference
---

Of all the changes you can make to a live table, a type change is the one with the widest range of
cost. The statement is always the same shape, four words and a type name, and behind it the server
may write one catalog row, or read every row to check it fits, or write every row into a new file
while nobody else can touch the table. Nothing in the statement says which. The type name does, the
old type does, and in one case the session time zone does.

This lesson measures all three outcomes on the same table, reads the error the server gives when it
will not guess a cast, and then goes looking for everything a type change drags behind it: the
statistics, the indexes, the views, the check constraints and the foreign keys on both sides of a
key. It ends on a cast that fails on one row out of three, and on what to do about that row.

## A table and five types

```console runnable
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
$ psql -q -c "CREATE TABLE ct_t (id int PRIMARY KEY, n text, v varchar(10), amount numeric(10,2), made timestamp)"
$ psql -q -c "INSERT INTO ct_t SELECT g, g::text, 'v' || g, g * 1.5, '2026-01-01 10:00'::timestamp + (g || ' seconds')::interval FROM generate_series(1,200000) g"
$ psql -tA -F '|' -c "select count(*), pg_size_pretty(pg_relation_size('ct_t')) from ct_t"
200000|13 MB
```

Five columns, two hundred thousand rows, thirteen megabytes. `n` holds the number as text, which is
the column this lesson is going to fix; `v` is a `varchar(10)`; `amount` is a `numeric(10,2)`, two
decimal places; `made` is a plain `timestamp` with no time zone. That is a fair sample of the types a
table picks up over a few years of nobody thinking about it.

## The cast the server will not guess

`n` should have been an integer from the start. Ask for it directly.

```console runnable
$ psql -c "ALTER TABLE ct_t ALTER COLUMN n TYPE int" 2>&1 | head -3
ERROR:  column "n" cannot be cast automatically to type integer
HINT:  You might need to specify "USING n::integer".
```

Refused, and the refusal is the useful kind. There is no implicit cast from text to integer, because
PostgreSQL will not silently decide what a text column means as a number; the error says it cannot
cast automatically, and the hint spells out the clause that says what to do instead. That clause is
`USING`, an expression evaluated once per row, with the old row visible to it.

```console runnable
$ A=$(psql -tAc "select pg_relation_filenode('ct_t')")
$ psql -c "ALTER TABLE ct_t ALTER COLUMN n TYPE int USING n::int"
ALTER TABLE
$ psql -tA -F '|' -c "select pg_relation_filenode('ct_t') = $A, pg_size_pretty(pg_relation_size('ct_t'))"
f|12 MB
```

`pg_relation_filenode` is the file the table lives in, and it is captured before the statement so
that the two values can be compared afterwards. The comparison is `f`, a new file: every row was read
through the `USING` expression and written out again. The table also shrank, from thirteen megabytes
to twelve, because four-byte integers take less room than the text spelling of the same numbers. The
file node is the only honest report of a rewrite; the `ALTER TABLE` tag is the same either way, which
is the subject of the previous lesson on physical layout and the catalog in [[physical-storage]].

```console runnable
$ psql -tA -F '|' -c "select attname, format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'ct_t'::regclass and attnum > 0 and not attisdropped order by attnum"
id|integer
n|integer
v|character varying(10)
amount|numeric(10,2)
made|timestamp without time zone
```

`format_type` turns the two catalog columns that describe a type into the name you would write in a
`CREATE TABLE`: `atttypid` is the type and `atttypmod` is the modifier, the number in brackets. `n`
is an `integer` now. Everything else is untouched.

## The changes that cost nothing

Not every type change reads the rows. Widen a `varchar` and compare the file node again.

```console runnable
$ B=$(psql -tAc "select pg_relation_filenode('ct_t')")
$ psql -q -c "ALTER TABLE ct_t ALTER COLUMN v TYPE varchar(20)"
$ psql -tAc "select pg_relation_filenode('ct_t') = $B"
t
```

`t`: the same file. Going from `varchar(10)` to `varchar(20)` cannot make any existing value invalid,
so there is nothing to check and nothing to write. The server knows this and skips the scan, which is
a specific list of cases in the source rather than a general rule, so it is worth knowing which ones
are on it.

```console runnable
$ psql -q -c "ALTER TABLE ct_t ALTER COLUMN v TYPE text"
$ psql -tAc "select pg_relation_filenode('ct_t') = $B"
t
```

Dropping the limit entirely, from `varchar(20)` to `text`, is on the list too. In PostgreSQL `text`
and `varchar(n)` are the same type underneath with a different length check, so removing the check is
free, as covered in [[data-types]].

```console runnable
$ psql -q -c "ALTER TABLE ct_t ALTER COLUMN amount TYPE numeric(12,2)"
$ psql -tAc "select pg_relation_filenode('ct_t') = $B"
t
```

Numeric precision is on the list as well, as long as the scale does not move: `numeric(10,2)` to
`numeric(12,2)` lets the number be wider while keeping the same two decimal places, and no stored
value can be wrong for the new type. The catalog is updated and the rows are left alone.

## The changes that rewrite

Change the scale instead and the answer flips.

```console runnable
$ psql -q -c "ALTER TABLE ct_t ALTER COLUMN amount TYPE numeric(12,4)"
$ psql -tAc "select pg_relation_filenode('ct_t') = $B"
f
```

`f`. The stored form of a numeric carries its own digits, and asking for four decimal places where
there were two changes what has to be stored for every value. That is a rewrite, and it is why
`numeric(12,2)` to `numeric(12,4)` is a different kind of statement to `numeric(10,2)` to
`numeric(12,2)` even though both read like widenings.

The other classic rewrite is the one every table of any age eventually needs: a four-byte key running
out of room.

```console runnable
$ I=$(psql -tAc "select pg_relation_filenode('ct_t_pkey')")
$ psql -q -c "ALTER TABLE ct_t ALTER COLUMN id TYPE bigint"
$ psql -tA -F '|' -c "select pg_relation_filenode('ct_t_pkey') = $I, format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'ct_t'::regclass and attname = 'id'"
f|bigint
```

Two things to see here. The column is `bigint`, as asked. And `ct_t_pkey`, the index behind the
primary key, is in a new file as well: an eight-byte column cannot be indexed by an index built for
four-byte values, so every index on the column is rebuilt inside the same statement, under the same
lock. On a large table this is usually the expensive half of the work, which is why
[[large-tables]] treats a key widening as a project rather than a statement.

## The same statement, two different costs

Now the strangest case in the list. Build a second table, and ask the server what time zone this
session is in.

```console runnable
$ psql -q -c "CREATE TABLE c2_t (id int PRIMARY KEY, a int, b int, s varchar(10), amount numeric(16,4), made timestamp)"
$ psql -q -c "INSERT INTO c2_t SELECT g, g, g, 's' || g, g * 1.5, '2026-01-01 10:00'::timestamp + (g || ' seconds')::interval FROM generate_series(1,100000) g"
$ psql -tAc "show timezone"
Etc/UTC
```

`Etc/UTC`, which is what the sandbox is set to and what a well-run server is usually set to. Watch
what a `timestamp` to `timestamptz` change costs in that time zone.

```console runnable
$ D=$(psql -tAc "select pg_relation_filenode('c2_t')")
$ psql -q -c "ALTER TABLE c2_t ALTER COLUMN made TYPE timestamptz"
$ psql -tAc "select pg_relation_filenode('c2_t') = $D"
t
```

`t`. No rewrite. A `timestamp` and a `timestamptz` are both eight bytes, and a `timestamptz` is
stored as an instant in UTC, so when the session time zone is UTC the conversion is the identity
function and PostgreSQL knows it: the stored bytes already mean what the new type says they mean.

```console runnable
$ psql -q -c "ALTER TABLE c2_t ALTER COLUMN made TYPE timestamp"
$ psql -tAc "select pg_relation_filenode('c2_t') = $D"
t
```

The way back is free in the same way and for the same reason. Now run the same statement again with
one `SET` in front of it.

```console runnable
$ psql -q -c "SET timezone TO 'Europe/Paris'" -c "ALTER TABLE c2_t ALTER COLUMN made TYPE timestamptz"
$ psql -tAc "select pg_relation_filenode('c2_t') = $D"
f
$ psql -tA -F '|' -c "select id, made from c2_t where id = 1"
1|2026-01-01 09:00:01+00
```

`f`. In Paris the conversion is not the identity: a plain timestamp of ten in the morning means ten
in the morning Paris time, which is nine in the morning UTC, so every row has to be read, shifted and
written. The statement is identical in both runs. The only difference is the session the migration
happened to run in, which is a good argument for setting the time zone explicitly in a migration
rather than inheriting it, and for keeping the server on UTC and doing the display conversion at the
edges, as [[localization]] argues at length.

## The index comes along, or does not

The key widening above rebuilt its index. A catalog-only change does not.

```console runnable
$ psql -q -c "CREATE INDEX c2_s ON c2_t (s)"
$ E=$(psql -tAc "select pg_relation_filenode('c2_t')")
$ K=$(psql -tAc "select pg_relation_filenode('c2_s')")
$ psql -q -c "ALTER TABLE c2_t ALTER COLUMN s TYPE varchar(20)"
$ psql -tA -F '|' -c "select pg_relation_filenode('c2_t') = $E, pg_relation_filenode('c2_s') = $K"
t|t
```

`t|t`: neither the table nor the index moved. The index entries hold the same values and the same
comparison function, so widening the declared length leaves the index as valid as it was. Compare
that with the `bigint` change, where the index had to be rebuilt because the values themselves
changed shape.

```console runnable
$ psql -tA -F '|' -c "select indexname, indexdef from pg_indexes where tablename = 'c2_t' and indexname = 'c2_s'"
c2_s|CREATE INDEX c2_s ON public.c2_t USING btree (s)
```

The definition is unchanged too, which matters when you are reading a migration afterwards and trying
to work out whether an index was rebuilt. The definition will not tell you; the file node will. More
on how indexes are stored in [[indexes]].

## Data that will not fit

Narrowing is the other direction, and narrowing is where a type change fails after doing all the
work. Try to put a column of values like `v12345` into a `varchar(3)`.

```console runnable
$ psql -c "ALTER TABLE ct_t ALTER COLUMN v TYPE varchar(3)" 2>&1 | head -2
ERROR:  value too long for type character varying(3)
$ psql -c "ALTER TABLE ct_t ALTER COLUMN v TYPE varchar(3) USING left(v, 3)"
ALTER TABLE
$ psql -tA -F '|' -c "select id, v from ct_t where id = 1234"
1234|v12
```

The first statement is refused, and nothing is changed: the server read the rows, found one that does
not fit, raised the error and rolled back its own work. The second statement answers the question the
error asked, by giving a `USING` expression that makes the data fit, and `left(v, 3)` is a real
decision about data rather than a cast. Row 1234 used to say `v1234` and now says `v12`. There is no
undo for that, which is the whole reason a narrowing goes through review.

```console runnable
$ psql -c "ALTER TABLE c2_t ALTER COLUMN amount TYPE numeric(5,2)" 2>&1 | head -3
ERROR:  numeric field overflow
DETAIL:  A field with precision 5, scale 2 must round to an absolute value less than 10^3.
$ psql -c "ALTER TABLE c2_t ALTER COLUMN b TYPE smallint" 2>&1 | head -2
ERROR:  smallint out of range
```

The numeric refusal is worth reading twice. A `numeric(5,2)` has five digits with two after the
point, so three before it, and the detail line puts that as an absolute value under ten to the third
power. The `smallint` refusal is the same story in the plainest words a server has. Both of them
happened after the scan started and before anything was committed, which is the good case: the slow,
safe failure.

## The statistics go

A type change takes the column's statistics with it, and this is true even when it does not touch the
rows.

```console runnable
$ psql -q -c "ANALYZE ct_t"
$ psql -tAc "select count(*) from pg_stats where tablename = 'ct_t' and attname = 'amount'"
1
$ psql -q -c "ALTER TABLE ct_t ALTER COLUMN amount TYPE numeric(16,4)"
$ psql -tAc "select count(*) from pg_stats where tablename = 'ct_t' and attname = 'amount'"
0
```

`ANALYZE` gives `amount` a row in `pg_stats`: a histogram, a count of distinct values, the things the
planner needs. The type change from `numeric(12,4)` to `numeric(16,4)` is a catalog-only change, as
established above, and the statistics are gone anyway. The planner will fall back on guesses for that
column until the next `ANALYZE`, which on a big table is the difference between an index scan and a
sequential one, as [[explain-and-the-planner]] shows in detail. Run `ANALYZE` on the table after a
migration; it is cheap and it is often the reason the application got slow at midnight.

## What the column is used by

Some dependencies the server deals with. Others it refuses to guess at.

```console runnable
$ psql -q -c "CREATE VIEW ct_v AS SELECT id, amount FROM ct_t"
$ psql -c "ALTER TABLE ct_t ALTER COLUMN amount TYPE real" 2>&1 | head -3
ERROR:  cannot alter type of a column used by a view or rule
DETAIL:  rule _RETURN on view ct_v depends on column "amount"
$ psql -q -c "DROP VIEW ct_v"
```

A view that selects the column stops the type change dead. The detail line names the rule behind the
view, `_RETURN`, which is how a view is stored, and there is no `CASCADE` to make this one go away
quietly: a view has a column list with types in it, and the server will not rewrite someone's view
definition on a guess. The migration has to drop the view, change the type and recreate the view,
which is three statements in one transaction and the subject of [[views]].

## A key on both sides

A key is two columns in two tables, and a type change touches one of them.

```console runnable
$ psql -q -c "CREATE TABLE ct_p (id int PRIMARY KEY)" -c "CREATE TABLE ct_c (id int, pid int REFERENCES ct_p(id))"
$ psql -q -c "INSERT INTO ct_p SELECT g FROM generate_series(1,1000) g" -c "INSERT INTO ct_c SELECT g, g FROM generate_series(1,1000) g"
$ psql -c "ALTER TABLE ct_p ALTER COLUMN id TYPE bigint"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conrelid = 'ct_c'::regclass and contype = 'f'"
ct_c_pid_fkey|t
```

The parent key is a `bigint` now, and the foreign key constraint is still there and still validated.
PostgreSQL allows a foreign key between different numeric types and revalidates the constraint as
part of the statement, so nothing is broken. But look at what was not changed.

```console runnable
$ psql -tA -F '|' -c "select attrelid::regclass::text as tab, attname, format_type(atttypid, atttypmod) from pg_attribute where attrelid in ('ct_p'::regclass, 'ct_c'::regclass) and attnum > 0 order by 1, attnum"
ct_c|id|integer
ct_c|pid|integer
ct_p|id|bigint
```

`ct_c.pid`, the referencing column, is still an `integer`. The widening stopped at the table named in
the statement, which means the key is only half widened and the half that is left is the one the
application writes to.

```console runnable
$ psql -q -c "INSERT INTO ct_p VALUES (99999999999)"
$ psql -c "INSERT INTO ct_c VALUES (1001, 99999999999)" 2>&1 | head -2
ERROR:  integer out of range
```

There it is. The parent can hold a key above two billion, the child cannot, and the error arrives
from the child table at insert time rather than from the migration at deploy time. This is the most
common way a key widening goes wrong: it is run on the table whose sequence raised the alarm, and the
three tables referring to it are left behind.

```console runnable
$ psql -c "ALTER TABLE ct_c ALTER COLUMN pid TYPE bigint"
ALTER TABLE
$ psql -c "INSERT INTO ct_c VALUES (1001, 99999999999)"
INSERT 0 1
$ psql -tAc "select count(*) from ct_c where pid > 2147483647"
1
```

Widening the child takes its own rewrite and its own lock, and then the key works end to end. Find
every referencing column before you start: `pg_constraint` has one row per foreign key with the
columns on both sides, and [[the-catalogs]] has the query.

```console runnable
$ psql -q -c "ALTER TABLE ct_p ADD CONSTRAINT ct_p_pos CHECK (id > 0)"
$ psql -c "ALTER TABLE ct_p ALTER COLUMN id TYPE numeric"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, convalidated, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'ct_p'::regclass and contype = 'c'"
ct_p_pos|t|CHECK ((id > (0)::numeric))
$ psql -tA -F '|' -c "select conname, convalidated, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'ct_c'::regclass and contype = 'f'"
ct_c_pid_fkey|t|FOREIGN KEY (pid) REFERENCES ct_p(id)
```

Check constraints are the dependency the server does handle, and it handles them by rewriting them.
The constraint was written as `id > 0` against an integer column; after the type change it reads
`id > (0)::numeric`, the same rule recompiled against the new type, and `convalidated` is `t`, so it
was rechecked rather than taken on trust. The foreign key definition comes out unchanged, because it
names columns rather than types.

## Several columns in one pass

Two columns, one statement, one rewrite.

```console runnable
$ psql -c "ALTER TABLE c2_t ALTER COLUMN a TYPE bigint, ALTER COLUMN b TYPE bigint"
ALTER TABLE
$ psql -tA -F '|' -c "select pg_relation_filenode('c2_t') = $E, (select count(*) from pg_attribute where attrelid = 'c2_t'::regclass and atttypid = 'bigint'::regtype)"
f|2
```

`f|2`: one new file, two `bigint` columns. Run that as two statements and the table is rewritten
twice, the lock is taken twice, and the window in which other sessions are queueing is twice as long.
Commas are free. Everything a migration has to do to one table belongs in one `ALTER TABLE`.

```console runnable
$ psql -tA -F '|' -c "select attname, format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'c2_t'::regclass and attnum > 0 and not attisdropped order by attname"
a|bigint
amount|numeric(16,4)
b|bigint
id|integer
made|timestamp with time zone
s|character varying(20)
```

The whole column list, in one place, at the end of the exercise: the two keys that were widened, the
numeric that kept its scale, the `varchar` that was lengthened twice, the `id` that was left as an
`integer` on purpose, and the timestamp that is now a `timestamptz`.

## The default comes along

A column with a default has an expression in `pg_attrdef`, and that expression has a type too.

```console runnable
$ psql -q -c "CREATE TABLE ct_d (k int DEFAULT 7, s text DEFAULT 'none')"
$ psql -q -c "ALTER TABLE ct_d ALTER COLUMN k TYPE bigint"
$ psql -tA -F '|' -c "select attname, pg_get_expr(adbin, adrelid) from pg_attrdef join pg_attribute on attrelid = adrelid and attnum = adnum where adrelid = 'ct_d'::regclass order by attnum"
k|7
s|'none'::text
```

The default was `7` as an integer and is now `7` as a `bigint`, which prints the same way because a
small integer literal needs no decoration. The untouched column shows what decoration looks like when
it is needed: `'none'::text`. The rule is that the default is cast along with the column, and if it
cannot be cast the statement is refused rather than quietly dropping it.

## One bad row in three

The `USING` expression runs on every row, and a row that does not survive it stops everything.

```console runnable
$ psql -q -c "CREATE TABLE ct_bad (n text)"
$ psql -q -c "INSERT INTO ct_bad VALUES ('1'), ('2'), ('abc')"
$ psql -c "ALTER TABLE ct_bad ALTER COLUMN n TYPE int USING n::int" 2>&1 | head -2
ERROR:  invalid input syntax for type integer: "abc"
$ psql -tAc "select format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'ct_bad'::regclass and attname = 'n'"
text
```

Three rows, one of them the word `abc`, and the cast raises the same error it would raise in a
`SELECT`. The column is still `text` afterwards: the statement is one transaction, and a transaction
that raises an error changes nothing. On a table of two hundred million rows this is forty minutes of
rewriting thrown away on the last row, which is why a cast like this gets a `SELECT` with the same
expression first.

```console runnable
$ psql -c "ALTER TABLE ct_bad ALTER COLUMN n TYPE int USING (case when pg_input_is_valid(n, 'integer') then n::int end)"
ALTER TABLE
$ psql -tA -F '|' -c "select n is null as lost, count(*) from ct_bad group by 1 order by 1"
f|2
t|1
```

`pg_input_is_valid` is the function for this. It asks whether a string would be accepted as a given
type, as a boolean, without raising anything, and it turns a failing cast into a decision: keep what
parses, null the rest. Two rows kept their value and one became null, and the one that became null is
now a row you can go and look at. The alternative decisions are a default value, a second column for
the text that did not parse, or stopping the migration and fixing the data first; what you cannot do
is run the plain cast and hope. More on casts and the functions around them in [[type-conversion]].

## The lock, and taking it back

Every form of this statement takes the strongest table lock there is.

```console runnable
$ printf "BEGIN;\nALTER TABLE c2_t ALTER COLUMN b TYPE int;\nselect mode, granted from pg_locks where relation = 'c2_t'::regclass and locktype = 'relation' order by mode;\nROLLBACK;\n" | psql -tA
BEGIN
ALTER TABLE
AccessExclusiveLock|t
ShareLock|t
ROLLBACK
```

`AccessExclusiveLock`, granted, which excludes everything including a plain `SELECT`, and a
`ShareLock` taken inside the statement while the table is rebuilt. Nothing else can read the table
until the transaction ends, so the cost of a type change is not the time the statement takes but the
time the lock is held, which is the subject of the next three lessons and of [[locking]].

```console runnable
$ printf "BEGIN;\nALTER TABLE ct_bad ALTER COLUMN n TYPE text;\nselect format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'ct_bad'::regclass and attname = 'n';\nROLLBACK;\n" | psql -tA
BEGIN
ALTER TABLE
text
ROLLBACK
$ psql -tAc "select format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'ct_bad'::regclass and attname = 'n'"
integer
```

And the thing that makes all of this survivable: DDL is transactional. Inside the transaction the
column reads as `text`, after the rollback it is an `integer` again, and there is no half-applied
state in between. A migration of six type changes either happens or does not.

## What it costs

Two statements on half a million rows, one of each kind, timed from the shell.

```console runnable
$ psql -q -c "CREATE TABLE ct_big (id int, s varchar(20))"
$ psql -q -c "INSERT INTO ct_big SELECT g, 'x' || g FROM generate_series(1,500000) g"
$ S=$(date +%s%N); psql -q -c "ALTER TABLE ct_big ALTER COLUMN s TYPE varchar(40)"; F=$(( ($(date +%s%N) - S) / 1000000 ))
$ S=$(date +%s%N); psql -q -c "ALTER TABLE ct_big ALTER COLUMN id TYPE bigint"; R=$(( ($(date +%s%N) - S) / 1000000 ))
$ echo "catalog ${F}ms rewrite ${R}ms"
catalog 12ms rewrite 137ms
$ test $F -lt $R && echo "the catalog change was faster"
the catalog change was faster
```

Twelve milliseconds against a hundred and thirty-seven. The numbers will differ on your machine and
the ratio will differ with the table, but the shape holds: the catalog-only change is constant time
and the rewrite is linear in the number of rows. At ten million rows the rewrite is seconds, at a
hundred million it is minutes, and all of it is minutes with the table locked.

```console runnable
$ psql -tA -F '|' -c "select pg_size_pretty(pg_relation_size('ct_big')), (select count(*) from ct_big)"
22 MB|500000
```

And the rewrite leaves a table of the new size, with the old file dropped at commit: a rewrite needs
room for both copies at once, which is the other thing to check before starting one on a table that
is most of the disk. The space is given back when the transaction commits, as [[mvcc-and-vacuum]]
explains for the ordinary case.

## SQLite and MySQL

SQLite does not have this statement at all, and mostly does not need it.

```console runnable
$ rm -f ~/lab/ct.db
$ sqlite3 ~/lab/ct.db "create table t (id integer primary key, n text); insert into t (n) values ('1'),('2'); select typeof(n), n from t;"
text|1
text|2
$ sqlite3 ~/lab/ct.db "alter table t alter column n type int;"
Error: in prepare, near "alter": syntax error
  alter table t alter column n type int;
                ^--- error here
$ sqlite3 ~/lab/ct.db "alter table t modify column n int;"
Error: in prepare, near "modify": syntax error
  alter table t modify column n int;
                ^--- error here
```

Neither `ALTER COLUMN` nor `MODIFY COLUMN` parses. What SQLite has instead is type affinity: the
declared type is a preference rather than a rule, and the column accepts whatever you give it.

```console runnable
$ sqlite3 ~/lab/ct.db "insert into t (n) values (42); select typeof(n), n from t order by rowid;"
text|1
text|2
text|42
$ sqlite3 ~/lab/ct.db "create table t2 (a); insert into t2 values (1), ('one'), (2.5); select typeof(a), a from t2;"
integer|1
text|one
real|2.5
```

The integer 42 went into a `text` column and came back as the string `42`, because a `text` affinity
converts what it can. A column declared with no type at all keeps each value as whatever it was
given, integer, text and real in the same column. Changing a column's type in SQLite therefore means
changing a word in the stored schema, which is what the twelve-step recipe in its documentation is
for: build a new table, copy, drop, rename.

```console runnable
$ mysql learner -e "drop table if exists ct_m;"
$ mysql learner -e "create table ct_m (id int primary key, s varchar(10));"
$ mysql learner -e "insert into ct_m values (1, 'abcdefghij');"
$ mysql learner -e "alter table ct_m modify column s varchar(20), algorithm=inplace;"
```

MySQL spells the statement `MODIFY COLUMN`, and it takes the same algorithm hints as the rest of its
DDL. Widening a `varchar` from ten to twenty is accepted in place, because both lengths need one byte
of length prefix and the stored rows do not change.

```console runnable
$ mysql learner -e "alter table ct_m modify column s varchar(300), algorithm=inplace;" 2>&1 | head -2
ERROR 1846 (0A000) at line 1: ALGORITHM=INPLACE is not supported. Reason: Cannot change column type INPLACE. Try ALGORITHM=COPY.
$ mysql learner -e "alter table ct_m modify column id bigint, algorithm=inplace;" 2>&1 | head -2
ERROR 1846 (0A000) at line 1: ALGORITHM=INPLACE is not supported. Reason: Cannot change column type INPLACE. Try ALGORITHM=COPY.
```

Cross the 255-byte boundary, where the length prefix grows to two bytes, and the in-place algorithm
is refused with an error naming the reason and the algorithm to use instead. A plain `int` to `bigint`
is refused the same way. `ALGORITHM=COPY` is a table rebuild holding a metadata lock, which is the
MySQL equivalent of everything above, with one difference that matters: there is no rollback.

```console runnable
$ mysql learner -e "alter table ct_m modify column s varchar(5);" 2>&1 | head -2
ERROR 1265 (01000) at line 1: Data truncated for column 's' at row 1
$ mysql learner -e "alter table ct_m change column s label varchar(40); describe ct_m;"
Field	Type	Null	Key	Default	Extra
id	int	NO	PRI	NULL
label	varchar(40)	YES		NULL
$ mysql learner -e "drop table if exists ct_m;"
```

Narrowing past the data gives the error MySQL gives for truncation, which in a non-strict
configuration would have been a warning and a truncated column. And `CHANGE COLUMN` is the form that
renames and retypes in one go, which PostgreSQL has no equivalent of: there, a rename and a type
change are two actions in one statement. More comparisons in [[other-engines]].

## Putting it away

```console runnable
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
$ rm -f ~/lab/ct.db
```

Four things to carry out of this lesson. The statement does not tell you what it costs, so the file
node before and after is the measurement, and the rule behind it is that a change which cannot make
any stored value wrong is free while a change to what is stored is linear in the rows. The session
matters as much as the statement in at least one case, which is the general warning that a migration
should set what it depends on rather than inherit it. A type belongs to more than its column, so the
statistics, the indexes, the views, the check constraints and both sides of every key are part of the
change whether the migration says so or not. And a cast runs on every row, so the one row that will
not cast decides what happens to the other hundred million, which makes the expression worth testing
in a `SELECT` long before it goes in an `ALTER TABLE`.

```quiz
id: ct-using
question: "ALTER TABLE t ALTER COLUMN n TYPE int on a text column. What does the server do?"
options:
  - text: Refuses it, saying the column cannot be cast automatically, and names the USING clause in a hint
    correct: true
  - text: Casts every value and fails only on the rows that are not numbers
    correct: false
  - text: Casts every value, putting null where the text is not a number
    correct: false
  - text: Accepts it and does the conversion lazily as rows are read
    correct: false
explain: "There is no implicit cast from text to integer, and the server will not pick one for you. The USING clause is where you say what the conversion is, as an expression over the old row, and it is evaluated once per row."
```

```quiz
id: ct-free
question: "Which of these type changes does not read the rows?"
options:
  - text: varchar(10) to varchar(20)
    correct: true
  - text: numeric(12,2) to numeric(12,4)
    correct: false
  - text: integer to bigint
    correct: false
  - text: text to varchar(20)
    correct: false
explain: "Widening a varchar cannot make a stored value invalid, so there is nothing to check. Going the other way, or from unlimited text to a limited varchar, needs a scan to prove every value fits, and changing what is stored needs a rewrite."
```

```quiz
id: ct-scale
question: "Why does numeric(12,2) to numeric(12,4) rewrite the table when numeric(10,2) to numeric(12,2) does not?"
options:
  - text: Because the scale is part of what is stored for each value, and the precision alone is only a check
    correct: true
  - text: Because 12 is the precision in both, so the server sees no change at all
    correct: false
  - text: Because a wider scale needs more disk and a wider precision does not
    correct: false
  - text: Because only the first of the two is on the server's list of safe changes
    correct: false
explain: "A numeric carries its own digits and its own scale in the stored value. Raising the precision only loosens a check the stored values already pass; changing the scale changes the value that has to be stored, so every row is written."
```

```quiz
id: ct-tz
question: "ALTER TABLE t ALTER COLUMN made TYPE timestamptz on a large table. What does it cost?"
options:
  - text: Nothing if the session time zone is UTC, and a full rewrite otherwise
    correct: true
  - text: A full rewrite always, because the type is different
    correct: false
  - text: Nothing ever, because both types are eight bytes
    correct: false
  - text: Nothing if the column has no values before 1970
    correct: false
explain: "A timestamptz is stored as an instant in UTC. In a UTC session the conversion is the identity function and the stored bytes already mean what the new type says, so the server skips the scan; in any other zone every value has to be shifted and written."
```

```quiz
id: ct-index
question: "What happens to the indexes on a column whose type changes?"
options:
  - text: They are rebuilt inside the same statement if the table is rewritten, and left alone if it is not
    correct: true
  - text: They are always rebuilt, because the catalog entry for the column changed
    correct: false
  - text: They are dropped, and have to be recreated by the migration
    correct: false
  - text: They are marked invalid until the next REINDEX
    correct: false
explain: "An index holds the values, so a change to what is stored forces a rebuild, under the same lock and usually taking longer than the table itself. A catalog-only change leaves the index entries as valid as they were."
```

```quiz
id: ct-stats
question: "A catalog-only type change on a column with up-to-date statistics. What happens to the statistics?"
options:
  - text: They are dropped, and the planner guesses about that column until the next ANALYZE
    correct: true
  - text: They are kept, because the rows did not change
    correct: false
  - text: They are rebuilt by the statement itself
    correct: false
  - text: They are kept but marked stale, and autovacuum refreshes them within the minute
    correct: false
explain: "The statistics are typed data about a column whose type just changed, so they go, whether or not the rows were read. Autovacuum will get there eventually; a migration that cares about the next hour runs ANALYZE itself."
```

```quiz
id: ct-fk
question: "A key is widened to bigint on the parent table only. What happens next?"
options:
  - text: The foreign key stays valid, and inserts into the child fail with integer out of range once the keys get large
    correct: true
  - text: The statement is refused until the child column is widened too
    correct: false
  - text: The child column is widened with the parent, since the key must match
    correct: false
  - text: The foreign key is marked not valid, and has to be revalidated
    correct: false
explain: "PostgreSQL allows a foreign key between different numeric types and revalidates it as part of the change, so nothing looks wrong at deploy time. The failure arrives from the child table, in the application, when a key finally exceeds what an integer can hold."
```

```quiz
id: ct-view
question: "A view selects the column whose type you want to change. What do you do?"
options:
  - text: Drop the view, change the type and recreate the view, in one transaction
    correct: true
  - text: Use CASCADE, which updates the view to the new type
    correct: false
  - text: Nothing special, since the view refers to the column by number
    correct: false
  - text: Recreate the view first with an explicit cast, which makes it independent of the column type
    correct: false
explain: "The statement is refused with a detail line naming the rule behind the view, and there is no CASCADE that rewrites a view definition. Because DDL is transactional, the drop and the recreate can be in the same transaction as the type change, so no session ever sees the view missing."
```

```quiz
id: ct-engines
question: "What does MySQL do with ALTER TABLE t MODIFY COLUMN id bigint, ALGORITHM=INPLACE?"
options:
  - text: Refuses it with an error saying the type cannot be changed in place and to try ALGORITHM=COPY
    correct: true
  - text: Accepts it, since widening a key is an in-place operation
    correct: false
  - text: Accepts it but silently falls back to a copy
    correct: false
  - text: Refuses it unless the table is empty
    correct: false
explain: "A type change in MySQL is a table rebuild, and asking for the in-place algorithm makes the server say so rather than quietly doing the expensive thing. Widening a varchar within the same length-prefix class is the exception, which is why ten to twenty is accepted and ten to three hundred is not."
```

```mistakes
- mistake: "Assuming a type change is cheap, or assuming it is expensive"
  fix: "Both guesses are wrong about half the time, and the statement and its tag look identical in every case. Capture pg_relation_filenode before and after on a copy of the table, and know which of the two you are running before it goes anywhere near production."
- mistake: "Widening a key on the table that raised the alarm"
  fix: "The parent goes to bigint, the foreign key is revalidated, the deploy is green, and the first key above two billion fails on insert into a child table nobody changed. List every referencing column from pg_constraint first, and widen the whole key in one migration."
- mistake: "Letting the migration inherit the session time zone"
  fix: "The same timestamp to timestamptz change is free in UTC and a full rewrite in any other zone, so a migration that works in staging can lock a table for ten minutes in production because the deploy host has a different TZ. Set the time zone explicitly at the top of the migration."
- mistake: "Forgetting ANALYZE after the migration"
  fix: "A type change drops the column's statistics even when it does not touch a row, and the planner then guesses at selectivity on that column. The application gets slow some minutes later for reasons that have nothing to do with the migration in anyone's mind. Run ANALYZE on the table in the same deploy."
- mistake: "Narrowing a column with a USING expression that quietly truncates"
  fix: "left(v, 3) makes the statement succeed by throwing data away, and there is no undo once the old file is gone. A narrowing is a data decision that belongs in review, with the count of rows it would change measured first by a SELECT."
- mistake: "Running a cast on a big table without testing the expression"
  fix: "One row that will not cast raises an error after the server has rewritten everything, and the whole transaction rolls back. Run the expression as a SELECT with a WHERE clause for the rows that fail, or guard it with pg_input_is_valid, before an ALTER TABLE spends forty minutes finding the bad row for you."
- mistake: "Answering the view dependency with CASCADE"
  fix: "CASCADE on a drop does not adapt dependent objects, it drops them, and here it is not even offered. Drop the view, change the type and recreate the view in one transaction: transactional DDL is exactly what makes that safe."
- mistake: "One statement per column"
  fix: "Four columns in four statements is four locks and up to four rewrites of the same table, with other sessions queueing in between. One ALTER TABLE with four comma-separated actions is one lock and one pass."
- mistake: "Starting a rewrite without room for two copies of the table"
  fix: "A rewrite writes a new file and drops the old one at commit, so the disk needs both at once, plus the write-ahead log the change generates. On a table that is a third of the volume this is how a migration becomes an outage."
- mistake: "Porting the migration to MySQL unchanged"
  fix: "MODIFY COLUMN takes the same shape and gives none of the guarantees: ALGORITHM=INPLACE is refused for a type change, the copy holds a metadata lock, and there is no transactional DDL to roll back to. A failed type change there leaves the table in whatever state the server reached."
```

## Practice

```task
id: xc-using
title: "The cast, and what it rewrote"
goal: |
  Work in `/home/learner/lab/schema/type/using`. The table
  `xc_t (id int PRIMARY KEY, n text, v varchar(10))` holds fifty thousand rows, where `n` is the
  decimal spelling of `id` and `v` is the letter v followed by it.

  Ask for `n` as an `integer` with no `USING` clause and keep the refusal. Then widen `v` to
  `varchar(30)`, then change `n` to `integer` properly, reading the table's file node before and
  after each of the two changes.

  Write four files:

  1. `refused.txt`: the two lines of the refusal.
  2. `node.txt`: two lines, one per change in that order, each `t` or `f` for whether the file node
     was the same afterwards as before.
  3. `types.txt`: three lines, `attname|type` for the live columns in column number order, with the
     type spelled the way a CREATE TABLE would spell it.
  4. `sum.txt`: one line, the sum of `n` after the change.
folder: /home/learner/lab/schema/type/using
setup: |
  mkdir -p /home/learner/lab/schema/type/using
  rm -f /home/learner/lab/schema/type/using/*.txt
  psql -q -c "DROP TABLE IF EXISTS xc_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xc_t (id int PRIMARY KEY, n text, v varchar(10))" 2>/dev/null
  psql -q -c "INSERT INTO xc_t SELECT g, g::text, 'v' || g FROM generate_series(1,50000) g" 2>/dev/null
hints:
  - "The refusal is two lines, an error and a hint, and the hint spells out the clause to use."
  - "format_type takes the two catalog columns that describe a type and returns the name you would write."
  - "A shell variable can hold the file node across the statement that might change it."
checks:
  - name: The server will not guess the cast
    run: cd /home/learner/lab/schema/type/using && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  column "n" cannot be cast automatically to type integer
      HINT:  You might need to specify "USING n::integer".
  - name: One change wrote the catalog and one wrote the table
    run: cd /home/learner/lab/schema/type/using && test -s node.txt && cat node.txt
    expect: |
      t
      f
  - name: Both columns have their new types
    run: cd /home/learner/lab/schema/type/using && test -s types.txt && cat types.txt
    expect: |
      id|integer
      n|integer
      v|character varying(30)
  - name: Every value survived the cast
    run: cd /home/learner/lab/schema/type/using && test -s sum.txt && cat sum.txt
    expect: "1250025000"
solution: |
  cd /home/learner/lab/schema/type/using
  psql -c "ALTER TABLE xc_t ALTER COLUMN n TYPE int" 2>&1 | head -2 > refused.txt
  A=$(psql -tAc "select pg_relation_filenode('xc_t')")
  psql -q -c "ALTER TABLE xc_t ALTER COLUMN v TYPE varchar(30)"
  psql -q -tAc "select pg_relation_filenode('xc_t') = $A" > node.txt
  B=$(psql -tAc "select pg_relation_filenode('xc_t')")
  psql -q -c "ALTER TABLE xc_t ALTER COLUMN n TYPE int USING n::int"
  psql -q -tAc "select pg_relation_filenode('xc_t') = $B" >> node.txt
  psql -q -tA -F '|' -c "select attname, format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'xc_t'::regclass and attnum > 0 and not attisdropped order by attnum" > types.txt
  psql -q -tAc "select sum(n) from xc_t" > sum.txt
  cat refused.txt node.txt types.txt sum.txt
```

```task
id: xc-deps
title: "Everything the type belongs to"
goal: |
  Work in `/home/learner/lab/schema/type/deps`. The table
  `xc_d (id int PRIMARY KEY, qty int, amount numeric(10,2))` holds twenty thousand rows, has an index
  `xc_d_amount` on `amount`, a view `xc_dv` selecting `id` and `amount`, and a check constraint
  `xc_d_pos` written as `qty > 0`.

  Try to change `amount` to `real` while the view is there and keep the first two lines of the
  refusal. Then drop the view, run `ANALYZE`, and make two changes to `amount` in turn -
  `numeric(14,2)` and then `numeric(14,4)` - reading the file node of the table and of the index each
  time. Finally change `qty` to `numeric` and read the check constraint back.

  Write four files:

  1. `view.txt`: two lines, the error and detail of the refusal.
  2. `nodes.txt`: two lines, one per change to `amount`, each `table|index` with `t` or `f` for
     whether that file node was the same afterwards as before.
  3. `stats.txt`: two lines, the number of `pg_stats` rows for `amount` just after the `ANALYZE` and
     again after the `numeric(14,2)` change.
  4. `cons.txt`: one line, `conname|convalidated|definition` for the check constraint after `qty`
     became a `numeric`.
folder: /home/learner/lab/schema/type/deps
setup: |
  mkdir -p /home/learner/lab/schema/type/deps
  rm -f /home/learner/lab/schema/type/deps/*.txt
  psql -q -c "DROP VIEW IF EXISTS xc_dv" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xc_d CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xc_d (id int PRIMARY KEY, qty int, amount numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xc_d SELECT g, g, g * 1.5 FROM generate_series(1,20000) g" 2>/dev/null
  psql -q -c "CREATE INDEX xc_d_amount ON xc_d (amount)" 2>/dev/null
  psql -q -c "CREATE VIEW xc_dv AS SELECT id, amount FROM xc_d" 2>/dev/null
  psql -q -c "ALTER TABLE xc_d ADD CONSTRAINT xc_d_pos CHECK (qty > 0)" 2>/dev/null
hints:
  - "The detail line of the refusal names a rule rather than the view itself."
  - "pg_stats has one row per column it has statistics for, so counting rows for one column answers whether it has any."
  - "pg_get_constraintdef prints a constraint the way the server would write it now, not the way you typed it."
checks:
  - name: The view stops the change
    run: cd /home/learner/lab/schema/type/deps && test -s view.txt && cat view.txt
    expect: |
      ERROR:  cannot alter type of a column used by a view or rule
      DETAIL:  rule _RETURN on view xc_dv depends on column "amount"
  - name: The precision was free and the scale was not
    run: cd /home/learner/lab/schema/type/deps && test -s nodes.txt && cat nodes.txt
    expect: |
      t|t
      f|f
  - name: The statistics went with the type
    run: cd /home/learner/lab/schema/type/deps && test -s stats.txt && cat stats.txt
    expect: |
      1
      0
  - name: The constraint was recompiled against the new type
    run: cd /home/learner/lab/schema/type/deps && test -s cons.txt && cat cons.txt
    expect: "xc_d_pos|t|CHECK ((qty > (0)::numeric))"
solution: |
  cd /home/learner/lab/schema/type/deps
  psql -c "ALTER TABLE xc_d ALTER COLUMN amount TYPE real" 2>&1 | head -2 > view.txt
  psql -q -c "DROP VIEW xc_dv"
  psql -q -c "ANALYZE xc_d"
  psql -q -tAc "select count(*) from pg_stats where tablename = 'xc_d' and attname = 'amount'" > stats.txt
  T=$(psql -tAc "select pg_relation_filenode('xc_d')")
  I=$(psql -tAc "select pg_relation_filenode('xc_d_amount')")
  psql -q -c "ALTER TABLE xc_d ALTER COLUMN amount TYPE numeric(14,2)"
  psql -q -tA -F '|' -c "select pg_relation_filenode('xc_d') = $T, pg_relation_filenode('xc_d_amount') = $I" > nodes.txt
  psql -q -tAc "select count(*) from pg_stats where tablename = 'xc_d' and attname = 'amount'" >> stats.txt
  T=$(psql -tAc "select pg_relation_filenode('xc_d')")
  I=$(psql -tAc "select pg_relation_filenode('xc_d_amount')")
  psql -q -c "ALTER TABLE xc_d ALTER COLUMN amount TYPE numeric(14,4)"
  psql -q -tA -F '|' -c "select pg_relation_filenode('xc_d') = $T, pg_relation_filenode('xc_d_amount') = $I" >> nodes.txt
  psql -q -c "ALTER TABLE xc_d ALTER COLUMN qty TYPE numeric"
  psql -q -tA -F '|' -c "select conname, convalidated, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'xc_d'::regclass and contype = 'c'" > cons.txt
  cat view.txt nodes.txt stats.txt cons.txt
```

```task
id: xc-badrow
title: "The one row that will not cast"
goal: |
  Work in `/home/learner/lab/schema/type/badrow`. The table `xc_b (id int PRIMARY KEY, n text)` holds
  a thousand rows, where `n` is the decimal spelling of `id` for the first nine hundred and
  ninety-nine and the word `abc` for row 1000.

  Run the plain cast and keep the error. Show that the column is unchanged. Then run the cast again
  with a guard, so that a value which would not cast becomes null instead of stopping the statement,
  and count what happened.

  Write four files:

  1. `fail.txt`: one line, the error from the plain cast.
  2. `still.txt`: one line, the type of `n` after that error.
  3. `counts.txt`: two lines, `lost|count`, grouped by whether `n` is null after the guarded cast,
     with false first.
  4. `rows.txt`: one line, the id of every row whose `n` is null.
folder: /home/learner/lab/schema/type/badrow
setup: |
  mkdir -p /home/learner/lab/schema/type/badrow
  rm -f /home/learner/lab/schema/type/badrow/*.txt
  psql -q -c "DROP TABLE IF EXISTS xc_b CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xc_b (id int PRIMARY KEY, n text)" 2>/dev/null
  psql -q -c "INSERT INTO xc_b SELECT g, g::text FROM generate_series(1,999) g" 2>/dev/null
  psql -q -c "INSERT INTO xc_b VALUES (1000, 'abc')" 2>/dev/null
hints:
  - "The error names the type and quotes the value it could not read."
  - "A function in PostgreSQL 16 and later asks whether a string would be accepted as a type, without raising anything."
  - "A CASE expression with no ELSE branch answers null."
checks:
  - name: One row stops the whole statement
    run: cd /home/learner/lab/schema/type/badrow && test -s fail.txt && cat fail.txt
    expect: 'ERROR:  invalid input syntax for type integer: "abc"'
  - name: The failed statement changed nothing
    run: cd /home/learner/lab/schema/type/badrow && test -s still.txt && cat still.txt
    expect: "text"
  - name: The guard kept what parsed and nulled the rest
    run: cd /home/learner/lab/schema/type/badrow && test -s counts.txt && cat counts.txt
    expect: |
      f|999
      t|1
  - name: The row that was lost can be found again
    run: cd /home/learner/lab/schema/type/badrow && test -s rows.txt && cat rows.txt
    expect: "1000"
solution: |
  cd /home/learner/lab/schema/type/badrow
  psql -c "ALTER TABLE xc_b ALTER COLUMN n TYPE int USING n::int" 2>&1 | head -1 > fail.txt
  psql -q -tAc "select format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'xc_b'::regclass and attname = 'n'" > still.txt
  psql -q -c "ALTER TABLE xc_b ALTER COLUMN n TYPE int USING (case when pg_input_is_valid(n, 'integer') then n::int end)"
  psql -q -tA -F '|' -c "select n is null as lost, count(*) from xc_b group by 1 order by 1" > counts.txt
  psql -q -tAc "select id from xc_b where n is null order by id" > rows.txt
  cat fail.txt still.txt counts.txt rows.txt
```
