---
id: generated-columns
title: "Generated columns"
summary: "A generated column is an expression the server owns. The two kinds in PostgreSQL 18 and which one you get by default, the two refusals that make the column read-only, the four things the expression may not contain, the immutability promise a function can break, what stored costs on disk and virtual costs on every read, the index and constraint limits, and the same feature in SQLite and MySQL."
minutes: 35
objectives:
  - Declare a stored and a virtual generated column and read the kind out of the catalog
  - Explain which writes a generated column refuses and which one it accepts
  - List what a generation expression may not contain, and show the error for each
  - Show that immutability is a promise the server trusts rather than checks
  - Measure what a stored column costs on disk and what a virtual one costs in a plan
  - Add, change and drop a generation expression, and say which of those rewrite the table
sources:
  - title: "PostgreSQL generated columns"
    url: https://www.postgresql.org/docs/18/ddl-generated-columns.html
  - title: "PostgreSQL CREATE TABLE"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
resources:
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
    kind: reference
  - title: "PostgreSQL function volatility categories"
    url: https://www.postgresql.org/docs/18/xfunc-volatility.html
    kind: reference
---

A default is an expression the server runs once, when a row arrives without a value for that column.
A generated column is an expression the server runs **instead of** accepting a value, every time the
row changes. The difference is ownership: a default offers a value and lets you override it, while a
generated column refuses your value outright.

That makes it the right tool for anything that must never disagree with the columns it is derived
from - a line total, a lower-cased key, a split-out part of a timestamp - and the wrong tool for
anything a person is meant to edit later.

## A column the server computes

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sale CASCADE"
$ psql -c "CREATE TABLE sale (id int, qty int, price numeric(10,2), total numeric(12,2) GENERATED ALWAYS AS (qty * price) STORED)"
CREATE TABLE
```

`GENERATED ALWAYS AS (expression)` is the whole syntax, plus one word saying where the value lives.
The column still needs its own type, and the server checks that the expression can be assigned to
it. Describing the table puts the expression in the `Default` column, because that is the catalog
column it is stored in:

```console runnable
$ psql -c "\d sale"
                                         Table "public.sale"
 Column |     Type      | Collation | Nullable |                       Default
--------+---------------+-----------+----------+-----------------------------------------------------
 id     | integer       |           |          |
 qty    | integer       |           |          |
 price  | numeric(10,2) |           |          |
 total  | numeric(12,2) |           |          | generated always as ((qty::numeric * price)) stored
```

The expression came back longer than it went in. `qty` is an `integer` and `price` is a `numeric`,
so the server resolved `*` to the numeric multiply operator and recorded the cast it had to add to
get there. What is stored is the parsed expression tree, not your text, and `\d` is printing that
tree back out.

Insert a row without the generated column and read the whole table:

```console runnable
$ psql -q -c "INSERT INTO sale (id, qty, price) VALUES (1, 3, 2.50)"
$ psql -c "select * from sale"
 id | qty | price | total
----+-----+-------+-------
  1 |   3 |  2.50 |  7.50
(1 row)
```

Three times two and a half is seven and a half, computed by the server at insert time. Nothing in
the application knew the rule.

## Where the kind is recorded

`pg_attribute` has a one-character column for this, and the expression itself sits in `pg_attrdef`
beside every ordinary default:

```console runnable
$ psql -c "select attname, attgenerated, atthasdef, pg_get_expr(d.adbin, d.adrelid) as expr from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum where a.attrelid = 'sale'::regclass and a.attnum > 0 order by attnum"
 attname | attgenerated | atthasdef |           expr
---------+--------------+-----------+--------------------------
 id      |              | f         |
 qty     |              | f         |
 price   |              | f         |
 total   | s            | t         | ((qty)::numeric * price)
(4 rows)
```

`attgenerated` is empty for an ordinary column, `s` for a stored generated one, and `v` for a
virtual one. `atthasdef` is true either way: a generation expression and a default live in the same
place, which is why one `ALTER` can turn one into the other later in this lesson.

The standard view names the same two facts without the single letters:

```console runnable
$ psql -c "select column_name, is_generated, generation_expression from information_schema.columns where table_name = 'sale' order by ordinal_position"
 column_name | is_generated |  generation_expression
-------------+--------------+--------------------------
 id          | NEVER        |
 qty         | NEVER        |
 price       | NEVER        |
 total       | ALWAYS       | ((qty)::numeric * price)
(4 rows)
```

`is_generated` is `ALWAYS` or `NEVER` and says nothing about which kind, so the portable view can
tell you that a column is computed but not whether reading it costs disk or CPU. The letter in
`pg_attribute` is the only place that distinction appears.

## Stored, virtual, and which one you get

Leave the last word off and PostgreSQL 18 still accepts the declaration:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS gv CASCADE"
$ psql -c "CREATE TABLE gv (a int, b int GENERATED ALWAYS AS (a * 2))"
CREATE TABLE
$ psql -tA -F '|' -c "select attname, attgenerated from pg_attribute where attrelid = 'gv'::regclass and attnum > 0 order by attnum"
a|
b|v
```

`v`: the default kind in this version is **virtual**. Nothing is written to the row; the expression
is evaluated when the column is read. Through PostgreSQL 17 the word `STORED` was mandatory and
virtual columns did not exist, so the same statement was an error rather than a different kind of
column. Writing the word you mean is the only way a schema reads the same on both.

The describe output distinguishes them by what it leaves off:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS both2 CASCADE"
$ psql -q -c "CREATE TABLE both2 (a int, s int GENERATED ALWAYS AS (a * 2) STORED, v int GENERATED ALWAYS AS (a * 3) VIRTUAL)"
$ psql -c "\d both2"
                             Table "public.both2"
 Column |  Type   | Collation | Nullable |              Default
--------+---------+-----------+----------+------------------------------------
 a      | integer |           |          |
 s      | integer |           |          | generated always as (a * 2) stored
 v      | integer |           |          | generated always as (a * 3)
```

A trailing `stored` or nothing at all. Both columns read the same way and both report the same thing
to the standard view, including a surprising `is_updatable`:

```console runnable
$ psql -c "select column_name, is_generated, is_updatable from information_schema.columns where table_name = 'both2' order by ordinal_position"
 column_name | is_generated | is_updatable
-------------+--------------+--------------
 a           | NEVER        | YES
 s           | ALWAYS       | YES
 v           | ALWAYS       | YES
(3 rows)
```

`is_updatable` answers a question about the relation, not about permission: the table is updatable,
so every column in it is marked `YES`. The next section shows what happens when you believe it.

## The column refuses to be written

```console runnable
$ psql -c "INSERT INTO sale (id, qty, price, total) VALUES (2, 1, 1.00, 99.00)"
ERROR:  cannot insert a non-DEFAULT value into column "total"
DETAIL:  Column "total" is a generated column.
```

The error names the one value that is allowed. `DEFAULT` in that position means *compute it*, which
is what omitting the column already did:

```console runnable
$ psql -c "INSERT INTO sale (id, qty, price, total) VALUES (2, 1, 1.00, DEFAULT)"
INSERT 0 1
```

`UPDATE` gets its own wording of the same rule:

```console runnable
$ psql -c "UPDATE sale SET total = 5 WHERE id = 1"
ERROR:  column "total" can only be updated to DEFAULT
DETAIL:  Column "total" is a generated column.
$ psql -c "UPDATE sale SET total = DEFAULT WHERE id = 1"
UPDATE 1
```

Writing `DEFAULT` is accepted rather than ignored - the row counts as updated - but it does not
force the expression to run again, which is a trap with a section of its own later. The two rows now
read:

```console runnable
$ psql -tA -F '|' -c "select id, qty, price, total from sale order by id"
1|3|2.50|7.50
2|1|1.00|1.00
```

Updating an input column recomputes the generated one in the same statement, with no trigger and no
second write from the client:

```console runnable
$ psql -q -c "UPDATE sale SET qty = 10 WHERE id = 1"
$ psql -tA -F '|' -c "select id, qty, price, total from sale where id = 1"
1|10|2.50|25.00
```

`RETURNING` reads both kinds back out of the row the server just wrote, which is the cheapest way
for an application to learn a computed value and one of the clauses [[writing-data]] is built on:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ret CASCADE"
$ psql -q -c "CREATE TABLE ret (a int, b int GENERATED ALWAYS AS (a * 2) VIRTUAL, c int GENERATED ALWAYS AS (a * 3) STORED)"
$ psql -c "INSERT INTO ret (a) VALUES (7) RETURNING a, b, c"
 a | b  | c
---+----+----
 7 | 14 | 21
(1 row)

INSERT 0 1
```

The virtual column in that list was evaluated for the `RETURNING` clause alone. It is not in the
row on disk, and nothing was written for it.

## What the expression may not contain

The rule is one sentence long: the expression may look at the row being computed and nothing else.
Every refusal below is that sentence in a different costume. Start with the two functions everyone
reaches for first:

```console runnable
$ psql -c "CREATE TABLE bad1 (a int, b timestamptz GENERATED ALWAYS AS (now()) STORED)"
ERROR:  generation expression is not immutable
$ psql -c "CREATE TABLE bad2 (a int, b double precision GENERATED ALWAYS AS (random()) STORED)"
ERROR:  generation expression is not immutable
```

A stored value that nothing can reproduce is a value the server cannot verify after a restore, a
`VACUUM FULL` or a replica replay, so both are rejected at declaration time rather than at insert
time. For a timestamp that should be set once, a `DEFAULT now()` is the right tool, and the previous
lesson covers it.

A subquery is the next thing to go, because it reads other rows:

```console runnable
$ psql -c "CREATE TABLE bad3 (a int, b int GENERATED ALWAYS AS ((select count(*) from sale)) STORED)"
ERROR:  cannot use subquery in column generation expression
LINE 1: ...ATE TABLE bad3 (a int, b int GENERATED ALWAYS AS ((select co...
                                                             ^
```

An aggregate reads other rows too, even without a subquery around it:

```console runnable
$ psql -c "CREATE TABLE bad4 (a int, b int GENERATED ALWAYS AS (sum(a)) STORED)"
ERROR:  aggregate functions are not allowed in column generation expressions
LINE 1: ...ATE TABLE bad4 (a int, b int GENERATED ALWAYS AS (sum(a)) ST...
                                                             ^
```

One generated column may not read another, even in the same row, because there is no defined order
in which the two would be computed:

```console runnable
$ psql -c "CREATE TABLE bad5 (a int, b int GENERATED ALWAYS AS (a + 1) STORED, c int GENERATED ALWAYS AS (b + 1) STORED)"
ERROR:  cannot use generated column "b" in column generation expression
LINE 1: ...AYS AS (a + 1) STORED, c int GENERATED ALWAYS AS (b + 1) STO...
                                                             ^
DETAIL:  A generated column cannot reference another generated column.
```

Repeat the first expression instead of referring to the column: `(a + 2)` says what `(b + 1)` meant.

A column cannot be both offered a default and told what it must be:

```console runnable
$ psql -c "CREATE TABLE bad6 (a int, b int GENERATED ALWAYS AS (a + 1) STORED DEFAULT 5)"
ERROR:  both default and generation expression specified for column "b" of table "bad6"
LINE 1: ... (a int, b int GENERATED ALWAYS AS (a + 1) STORED DEFAULT 5)
                                                             ^
```

The system columns are off limits as well. They are per-version bookkeeping, not row data, and [[transactions]]
explains why `xmin` in particular changes under your feet:

```console runnable
$ psql -c "CREATE TABLE bad7 (a int, b int GENERATED ALWAYS AS (xmin::text::int) STORED)"
ERROR:  cannot use system column "xmin" in column generation expression
LINE 1: ...ATE TABLE bad7 (a int, b int GENERATED ALWAYS AS (xmin::text...
                                                             ^
```

What is left is wide: any immutable function of this row's own columns, and even an expression that
reads no column at all:

```console runnable
$ psql -c "CREATE TABLE bad8 (a int GENERATED ALWAYS AS (1) STORED)"
CREATE TABLE
$ psql -q -c "DROP TABLE bad8"
```

A column that is always `1` is useless, but it is legal, and it shows the check is about what the
expression may reach, not about whether it mentions a column.

## Immutable is a promise, not a proof

The server decides immutability by reading the volatility marking on every function in the
expression. It does not analyse the function body. That gap is visible in both directions, and the
first direction is a function that gets through when it should not:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS t1 CASCADE"
$ psql -q -c "DROP FUNCTION IF EXISTS twice(int)"
$ psql -q -c "CREATE FUNCTION twice(n int) RETURNS int AS 'SELECT n * 2' LANGUAGE sql"
$ psql -tA -c "select provolatile from pg_proc where proname = 'twice'"
v
$ psql -c "CREATE TABLE t1 (a int, b int GENERATED ALWAYS AS (twice(a)) STORED)"
CREATE TABLE
```

`provolatile` is `v`, the default marking, which means volatile - and the declaration was accepted
anyway. The reason is inlining: a one-statement SQL function is substituted into the calling
expression before the immutability check runs, so by the time the check happens there is no function
call left, only `n * 2`. The same function written in PL/pgSQL cannot be inlined, and the check sees
it:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS t2 CASCADE"
$ psql -q -c "DROP FUNCTION IF EXISTS thrice(int)"
$ psql -q -c "CREATE FUNCTION thrice(n int) RETURNS int LANGUAGE plpgsql AS 'BEGIN RETURN n * 3; END'"
$ psql -c "CREATE TABLE t2 (a int, b int GENERATED ALWAYS AS (thrice(a)) STORED)"
ERROR:  generation expression is not immutable
```

Mark it and the same statement is accepted:

```console runnable
$ psql -q -c "CREATE OR REPLACE FUNCTION thrice(n int) RETURNS int LANGUAGE plpgsql IMMUTABLE AS 'BEGIN RETURN n * 3; END'"
$ psql -c "CREATE TABLE t2 (a int, b int GENERATED ALWAYS AS (thrice(a)) STORED)"
CREATE TABLE
$ psql -q -c "INSERT INTO t2 (a) VALUES (4)"
$ psql -tA -F '|' -c "select a, b from t2"
4|12
```

Nothing has verified that `thrice` is immutable. Replace its body and the promise is broken, with no
error anywhere:

```console runnable
$ psql -q -c "CREATE OR REPLACE FUNCTION thrice(n int) RETURNS int LANGUAGE plpgsql IMMUTABLE AS 'BEGIN RETURN n * 100; END'"
$ psql -q -c "INSERT INTO t2 (a) VALUES (5)"
$ psql -tA -F '|' -c "select a, b from t2 order by a"
4|12
5|500
```

One table, one expression, two answers. The old row kept the value computed under the old body
because a stored generated column is read from disk like any other column.

## What actually makes a stored value run again

The obvious repair does nothing:

```console runnable
$ psql -c "UPDATE t2 SET b = DEFAULT"
UPDATE 2
$ psql -tA -F '|' -c "select a, b from t2 order by a"
4|12
5|500
```

Two rows updated, two values unchanged. A stored generated column is recomputed when one of the
columns its expression depends on is written, and `SET b = DEFAULT` writes none of them. Touch the
base column and both rows run through the current body:

```console runnable
$ psql -c "UPDATE t2 SET a = a"
UPDATE 2
$ psql -tA -F '|' -c "select a, b from t2 order by a"
4|400
5|500
```

`a = a` changes nothing and recomputes everything. The declared way to rebuild the column, which
also works when the expression itself is what changed, is to state it again:

```console runnable
$ psql -q -c "CREATE OR REPLACE FUNCTION thrice(n int) RETURNS int LANGUAGE plpgsql IMMUTABLE AS 'BEGIN RETURN n * 3; END'"
$ psql -c "ALTER TABLE t2 ALTER COLUMN b SET EXPRESSION AS (thrice(a))"
ALTER TABLE
$ psql -tA -F '|' -c "select a, b from t2 order by a"
4|12
5|15
```

`SET EXPRESSION` rewrites the table and recomputes every row, so it is the one command that cannot
leave a stale value behind. It also takes an `ACCESS EXCLUSIVE` lock for the whole rewrite, which on
a large table is an outage rather than a migration step.

While a column depends on the function, the function cannot be removed:

```console runnable
$ psql -c "DROP FUNCTION thrice(int)"
ERROR:  cannot drop function thrice(integer) because other objects depend on it
DETAIL:  column b of table t2 depends on function thrice(integer)
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

That dependency is recorded when the column is created, which is also why `CREATE OR REPLACE` is
the only way to change such a function at all.

```console runnable
$ psql -q -c "DROP TABLE t1 CASCADE"
$ psql -q -c "DROP TABLE t2 CASCADE"
$ psql -q -c "DROP FUNCTION twice(int)"
$ psql -q -c "DROP FUNCTION thrice(int)"
```

## What stored costs on disk

A stored column is in the row, so it is in the file. Build the same hundred thousand rows twice,
once with a stored `int` and once with a virtual one:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sp_s CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS sp_v CASCADE"
$ psql -q -c "CREATE TABLE sp_s (a int, b int GENERATED ALWAYS AS (a * 2) STORED)"
$ psql -q -c "CREATE TABLE sp_v (a int, b int GENERATED ALWAYS AS (a * 2) VIRTUAL)"
$ psql -q -c "INSERT INTO sp_s (a) SELECT g FROM generate_series(1,100000) g"
$ psql -q -c "INSERT INTO sp_v (a) SELECT g FROM generate_series(1,100000) g"
$ psql -tA -F '|' -c "select pg_relation_size('sp_s'), pg_relation_size('sp_v'), pg_relation_size('sp_s') - pg_relation_size('sp_v')"
3629056|3629056|0
```

Identical. Every row's total length is rounded up to a multiple of eight bytes, and a single `int`
column leaves four bytes inside that rounding, so the second four-byte column landed in space the
row was already paying for. An earlier lesson in this module measured the same arithmetic from the
other side, where column order cost six bytes a row.

Make the column a `text` of about seventeen characters and the padding runs out:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS w_s CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS w_v CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS w_n CASCADE"
$ psql -q -c "CREATE TABLE w_s (a int, label text GENERATED ALWAYS AS ('row number ' || a) STORED)"
$ psql -q -c "CREATE TABLE w_v (a int, label text GENERATED ALWAYS AS ('row number ' || a) VIRTUAL)"
$ psql -q -c "CREATE TABLE w_n (a int)"
$ psql -q -c "INSERT INTO w_s (a) SELECT g FROM generate_series(1,100000) g"
$ psql -q -c "INSERT INTO w_v (a) SELECT g FROM generate_series(1,100000) g"
$ psql -q -c "INSERT INTO w_n (a) SELECT g FROM generate_series(1,100000) g"
$ psql -tA -F '|' -c "select pg_relation_size('w_s') as stored, pg_relation_size('w_v') as virtual, pg_relation_size('w_n') as plain"
5218304|3629056|3629056
```

The stored table is about 1.4 times the size of the other two, and the virtual table is exactly the
size of the plain one: a virtual column adds a catalog row and nothing else. The values are all
there to be read:

```console runnable
$ psql -tA -F '|' -c "select count(*), count(distinct label), max(length(label)) from w_v"
100000|100000|17
```

## What virtual costs in a plan

`explain` with `verbose` prints the expression each node emits, and that is where the two kinds stop
looking alike:

```console runnable
$ psql -q -c "VACUUM ANALYZE w_s"
$ psql -q -c "VACUUM ANALYZE w_v"
$ psql -tAq -c "explain (verbose, costs off) select label from w_s where a = 7"
Seq Scan on public.w_s
  Output: label
  Filter: (w_s.a = 7)
$ psql -tAq -c "explain (verbose, costs off) select label from w_v where a = 7"
Seq Scan on public.w_v
  Output: ('row number '::text || (a)::text)
  Filter: (w_v.a = 7)
```

The stored column is fetched; the virtual one was replaced by its expression before planning, the
same rewrite a view goes through. Every row the scan returns pays for a concatenation, and every
query that mentions the column pays again, which is the trade: disk once, or CPU per read.

## Indexes, and the one way to index a virtual column

A stored column indexes like any other. A virtual one does not index at all:

```console runnable
$ psql -c "CREATE INDEX w_s_label ON w_s (label)"
CREATE INDEX
$ psql -c "CREATE INDEX w_v_label ON w_v (label)"
ERROR:  indexes on virtual generated columns are not supported
```

There is nothing in the row for the index to point at. What you can do is index the expression
itself, which is what the column was anyway:

```console runnable
$ psql -c "CREATE INDEX w_v_expr ON w_v (('row number ' || a))"
CREATE INDEX
```

An expression index is matched by comparing expression trees, and the planner has already replaced
the column with its expression, so a query written either way finds the index:

```console runnable
$ psql -tAq -c "explain (costs off) select a from w_v where ('row number ' || a) = 'row number 7'"
Bitmap Heap Scan on w_v
  Recheck Cond: (('row number '::text || (a)::text) = 'row number 7'::text)
  ->  Bitmap Index Scan on w_v_expr
        Index Cond: (('row number '::text || (a)::text) = 'row number 7'::text)
$ psql -tAq -c "explain (costs off) select a from w_v where label = 'row number 7'"
Bitmap Heap Scan on w_v
  Recheck Cond: (('row number '::text || (a)::text) = 'row number 7'::text)
  ->  Bitmap Index Scan on w_v_expr
        Index Cond: (('row number '::text || (a)::text) = 'row number 7'::text)
```

Two queries, one plan. [[indexes]] has the rest of what an expression index can and cannot match.

## Constraints on each kind

A stored column can carry anything a plain column can:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS u_s CASCADE"
$ psql -c "CREATE TABLE u_s (a int, b int GENERATED ALWAYS AS (a * 2) STORED UNIQUE)"
CREATE TABLE
$ psql -q -c "DROP TABLE IF EXISTS p_s CASCADE"
$ psql -c "CREATE TABLE p_s (a int, b int GENERATED ALWAYS AS (a * 2) STORED PRIMARY KEY)"
CREATE TABLE
$ psql -q -c "DROP TABLE p_s"
```

A virtual column cannot carry the ones that need an index behind them, for the same reason the index
was refused:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS u_v CASCADE"
$ psql -c "CREATE TABLE u_v (a int, b int GENERATED ALWAYS AS (a * 2) VIRTUAL UNIQUE)"
ERROR:  unique constraints on virtual generated columns are not supported
```

A `CHECK` needs no index, and works:

```console runnable
$ psql -c "CREATE TABLE u_v (a int, b int GENERATED ALWAYS AS (a * 2) VIRTUAL CHECK (b > 0))"
CREATE TABLE
$ psql -q -c "INSERT INTO u_v (a) VALUES (5)"
$ psql -c "INSERT INTO u_v (a) VALUES (-5)"
ERROR:  new row for relation "u_v" violates check constraint "u_v_b_check"
DETAIL:  Failing row contains (-5, virtual).
```

Read that `DETAIL` again: where the failing value should be, the server printed the word `virtual`.
The row it has in hand has no value for that column, and it will not run the expression a second
time to write an error message, so the report says what kind of column it was. [[constraints]] covers the rest of that message.

`NOT NULL` works on either kind, and on a stored column it fires on what the expression returned
rather than on what you supplied:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS nn2 CASCADE"
$ psql -c "CREATE TABLE nn2 (a int, b int GENERATED ALWAYS AS (a * 2) STORED NOT NULL)"
CREATE TABLE
$ psql -c "INSERT INTO nn2 (a) VALUES (NULL)"
ERROR:  null value in column "b" of relation "nn2" violates not-null constraint
DETAIL:  Failing row contains (null, null).
```

`null * 2` is null, so a constraint on a column nobody wrote to rejected the row. That is a usable
way to require an input column without naming it twice.

## Changing the expression

`SET EXPRESSION AS` replaces the expression on either kind and brings the existing rows with it:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS se CASCADE"
$ psql -q -c "CREATE TABLE se (a int, b int GENERATED ALWAYS AS (a * 2) STORED, c int GENERATED ALWAYS AS (a * 3) VIRTUAL)"
$ psql -q -c "INSERT INTO se (a) VALUES (1),(2)"
$ psql -c "ALTER TABLE se ALTER COLUMN b SET EXPRESSION AS (a * 20)"
ALTER TABLE
$ psql -c "ALTER TABLE se ALTER COLUMN c SET EXPRESSION AS (a * 30)"
ALTER TABLE
$ psql -tA -F '|' -c "select a, b, c from se order by a"
1|20|30
2|40|60
```

The stored column was rewritten row by row; the virtual one only had its catalog entry replaced, and
the new numbers appeared because the expression is evaluated on read. The immutability rule applies
to the new expression too:

```console runnable
$ psql -c "ALTER TABLE se ALTER COLUMN b SET EXPRESSION AS (random())"
ERROR:  generation expression is not immutable
```

## Dropping the expression

`DROP EXPRESSION` turns a generated column into an ordinary one, keeping the values it has:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS dx CASCADE"
$ psql -q -c "CREATE TABLE dx (a int, b int GENERATED ALWAYS AS (a * 2) STORED)"
$ psql -q -c "INSERT INTO dx (a) VALUES (3)"
$ psql -c "ALTER TABLE dx ALTER COLUMN b DROP EXPRESSION"
ALTER TABLE
$ psql -tA -F '|' -c "select attname, attgenerated from pg_attribute where attrelid = 'dx'::regclass and attnum > 0 order by attnum"
a|
b|
```

`attgenerated` is empty again, and the column now accepts writes like any other:

```console runnable
$ psql -q -c "UPDATE dx SET b = 99"
$ psql -tA -F '|' -c "select a, b from dx"
3|99
```

Six becomes ninety-nine with nothing to stop it, which is the point of the command and also its
risk. Running it twice tells you plainly that it is not idempotent, and the `IF EXISTS` form makes
it so:

```console runnable
$ psql -c "ALTER TABLE dx ALTER COLUMN b DROP EXPRESSION"
ERROR:  column "b" of relation "dx" is not a generated column
$ psql -c "ALTER TABLE dx ALTER COLUMN b DROP EXPRESSION IF EXISTS"
NOTICE:  column "b" of relation "dx" is not a generated column, skipping
ALTER TABLE
```

A virtual column cannot be converted this way at all, because there are no values to keep:

```console runnable
$ psql -c "ALTER TABLE se ALTER COLUMN c DROP EXPRESSION"
ERROR:  ALTER TABLE / DROP EXPRESSION is not supported for virtual generated columns
DETAIL:  Column "c" of relation "se" is a virtual generated column.
$ psql -tA -F '|' -c "select attname, attgenerated from pg_attribute where attrelid = 'se'::regclass and attnum > 0 order by attnum"
a|
b|s
c|v
```

Drop the column and add a plain one if that is what you want.

## Adding a column to a table that has rows

This is where the two kinds differ most in practice. Record the file the table is using, then add a
virtual column:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ag2 CASCADE"
$ psql -q -c "CREATE TABLE ag2 (a int)"
$ psql -q -c "INSERT INTO ag2 SELECT g FROM generate_series(1,1000) g"
$ FN=$(psql -tAc "select relfilenode from pg_class where relname = 'ag2'")
$ psql -q -c "ALTER TABLE ag2 ADD COLUMN v int GENERATED ALWAYS AS (a * 3) VIRTUAL"
$ psql -tA -F '|' -c "select relfilenode = $FN as same_file, pg_relation_size('ag2') from pg_class where relname = 'ag2'"
t|40960
```

Same file, same size: a catalog row was added and a thousand rows were left alone. Now a stored one:

```console runnable
$ psql -q -c "ALTER TABLE ag2 ADD COLUMN s int GENERATED ALWAYS AS (a * 2) STORED"
$ psql -tA -F '|' -c "select relfilenode = $FN as same_file, pg_relation_size('ag2') from pg_class where relname = 'ag2'"
f|65536
```

A new file and half again the size. Every row had to be written to hold the new value, under an
`ACCESS EXCLUSIVE` lock, exactly like the rewrite the previous lesson measured for a volatile
default. On a table of any size that is a maintenance window, and it is the strongest argument for
the virtual kind.

## The base column is locked in place

Once an expression names a column, that column cannot be dropped out from under it:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS dep CASCADE"
$ psql -q -c "CREATE TABLE dep (a int, b int GENERATED ALWAYS AS (a * 2) STORED, c int)"
$ psql -c "ALTER TABLE dep DROP COLUMN a"
ERROR:  cannot drop column a of table dep because other objects depend on it
DETAIL:  column b of table dep depends on column a of table dep
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

`CASCADE` here drops the generated column as well, which is almost never what someone wants at that
moment. Its type is pinned too:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ch CASCADE"
$ psql -q -c "CREATE TABLE ch (a int, b int GENERATED ALWAYS AS (a * 2) STORED)"
$ psql -q -c "INSERT INTO ch (a) VALUES (3)"
$ psql -c "ALTER TABLE ch ALTER COLUMN a TYPE bigint"
ERROR:  cannot alter type of a column used by a generated column
DETAIL:  Column "a" is used by generated column "b".
```

Widening an `int` key column to `bigint` is a common migration, and a generated column on top of it
turns into a three-step dance: drop the expression or the column, change the type, put it back.

## COPY leaves the column out

`COPY` with no column list writes every column it can write, which excludes generated ones:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS cp CASCADE"
$ psql -q -c "CREATE TABLE cp (a int, b int GENERATED ALWAYS AS (a * 2) STORED)"
$ psql -q -c "INSERT INTO cp (a) VALUES (1),(2)"
$ psql -c "COPY cp TO STDOUT"
1
2
```

Two rows, one column, no header and no warning. Ask for the column by name and the refusal is
explicit:

```console runnable
$ psql -c "COPY cp (a, b) TO STDOUT"
ERROR:  column "b" is a generated column
DETAIL:  Generated columns cannot be used in COPY.
```

The same rule on the way in, which is what makes the dump above restorable:

```console runnable
$ printf '5\n' | psql -c "COPY cp FROM STDIN"
COPY 1
$ psql -tA -F '|' -c "select a, b from cp order by a"
1|2
2|4
5|10
```

One field in, two columns out. A file that does carry the generated column is rejected as malformed,
because the server is not expecting that field at all:

```console runnable
$ printf '6\t12\n' | psql -c "COPY cp FROM STDIN"
ERROR:  extra data after last expected column
CONTEXT:  COPY cp, line 1: "6	12"
```

## A copy of the table is not a copy of the rule

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sale_copy CASCADE"
$ psql -c "CREATE TABLE sale_copy AS SELECT * FROM sale"
SELECT 2
$ psql -c "\d sale_copy"
                Table "public.sale_copy"
 Column |     Type      | Collation | Nullable | Default
--------+---------------+-----------+----------+---------
 id     | integer       |           |          |
 qty    | integer       |           |          |
 price  | numeric(10,2) |           |          |
 total  | numeric(12,2) |           |          |
```

`CREATE TABLE AS` copies the result of a query, and the result of a query is values. `total` is an
ordinary `numeric` column in the copy, holding the numbers the original computed, free to disagree
with `qty * price` from the first update onwards. The next lesson is about that statement; this is
the one thing to remember about it here.

## The case worth copying

The commonest good use of a generated column is a normalised key: store what the user typed, and let
the server keep the version the unique constraint cares about.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS acct CASCADE"
$ psql -c "CREATE TABLE acct (id int, email text, email_key text GENERATED ALWAYS AS (lower(email)) STORED UNIQUE)"
CREATE TABLE
$ psql -q -c "INSERT INTO acct (id, email) VALUES (1, 'Ada@Example.COM')"
$ psql -c "INSERT INTO acct (id, email) VALUES (2, 'ada@example.com')"
ERROR:  duplicate key value violates unique constraint "acct_email_key_key"
DETAIL:  Key (email_key)=(ada@example.com) already exists.
```

The second address is a different string and the same account, and the constraint caught it without
the application lower-casing anything. Both forms are kept:

```console runnable
$ psql -tA -F '|' -c "select id, email, email_key from acct"
1|Ada@Example.COM|ada@example.com
```

The describe output shows where the constraint ended up:

```console runnable
$ psql -c "\d acct"
                                  Table "public.acct"
  Column   |  Type   | Collation | Nullable |                  Default
-----------+---------+-----------+----------+-------------------------------------------
 id        | integer |           |          |
 email     | text    |           |          |
 email_key | text    |           |          | generated always as (lower(email)) stored
Indexes:
    "acct_email_key_key" UNIQUE CONSTRAINT, btree (email_key)
```

A unique index on `lower(email)` would enforce the same rule in less space. The column earns its
keep when queries want to read the normalised value too, and when writing data through a tool that
cannot be trusted to call `lower` itself.

## The same column in SQLite

SQLite has had both kinds since 3.31, with the same keywords and the opposite set of limits.
[[other-engines]] is where the broader comparison lives; here is the feature side by side:

```console runnable
$ sqlite3 ":memory:" "create table line (qty int, price real, total real generated always as (qty * price) stored, note text generated always as ('q' || qty) virtual); insert into line (qty, price) values (3, 2.5); select * from line;"
3|2.5|7.5|q3
```

The default kind in SQLite is virtual, as it now is in PostgreSQL. Its `pragma table_info` leaves
generated columns out of the column list entirely, which surprises code that builds an insert from
it; the `table_xinfo` form shows them with a flag of 3 for stored and 2 for virtual:

```console runnable
$ sqlite3 ":memory:" "create table t (a int, s int generated always as (a*2) stored, v int generated always as (a*3) virtual); select 'info'; pragma table_info(t); select 'xinfo'; pragma table_xinfo(t);"
info
0|a|INT|0||0
xinfo
0|a|INT|0||0|0
1|s|INT|0||0|3
2|v|INT|0||0|2
```

Writing to one is refused, with the message produced while the statement is being prepared:

```console runnable
$ sqlite3 ":memory:" "create table t (a int, b int generated always as (a * 2) stored); insert into t (a, b) values (1, 9);"
Error: in prepare, cannot INSERT into generated column "b"
```

The immutability rule exists but is enforced later. The declaration is accepted and the insert is
what fails:

```console runnable
$ sqlite3 ":memory:" "create table t (a int, b text generated always as (datetime('now')) virtual); insert into t (a) values (1); select a, length(b) from t;"
Error: stepping, non-deterministic use of datetime() in a generated column
```

`ALTER TABLE` is the mirror image of PostgreSQL. Adding a virtual column works:

```console runnable
$ sqlite3 ":memory:" "create table t (a int); insert into t values (1); alter table t add column v int generated always as (a * 3) virtual; select a, v from t;"
1|3
```

Adding a stored one is refused outright, because SQLite will not rewrite the table to fill it in:

```console runnable
$ sqlite3 ":memory:" "create table t (a int); insert into t values (1); alter table t add column s int generated always as (a * 2) stored; select a, s from t;"
Error: stepping, cannot add a STORED column
```

And the limit PostgreSQL has, SQLite does not: a virtual generated column can be indexed, and the
index is used:

```console runnable
$ sqlite3 ":memory:" "create table t (a int, v int generated always as (a * 3) virtual); create index tv on t (v); insert into t (a) values (1),(2); select a, v from t where v = 6; explain query plan select a from t where v = 6;"
2|6
QUERY PLAN
`--SEARCH t USING INDEX tv (v=?)
```

SQLite stores the index keys as computed values, which is the same thing PostgreSQL does with an
expression index; the difference is only whether you may write the column's name instead of its
expression.

## The same column in MySQL

MySQL has had both kinds since 5.7, and writes the keyword differently: `AS (expression)` with
`STORED` or `VIRTUAL` after it, with `GENERATED ALWAYS` optional.

```console runnable
$ mysql learner -e "drop table if exists line; create table line (qty int, price decimal(10,2), total decimal(12,2) generated always as (qty * price) stored, note varchar(20) generated always as (concat('q', qty)) virtual); insert into line (qty, price) values (3, 2.50); select * from line;"
qty	price	total	note
3	2.50	7.50	q3
```

`SHOW CREATE TABLE` prints the expression back with the character set it resolved the literal to,
which is a reminder that this is a parsed expression and not your text:

```console runnable
$ mysql learner -e "show create table line\G"
*************************** 1. row ***************************
       Table: line
Create Table: CREATE TABLE `line` (
  `qty` int DEFAULT NULL,
  `price` decimal(10,2) DEFAULT NULL,
  `total` decimal(12,2) GENERATED ALWAYS AS ((`qty` * `price`)) STORED,
  `note` varchar(20) GENERATED ALWAYS AS (concat(_latin1'q',`qty`)) VIRTUAL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```

Leave the kind off and MySQL gives you a virtual column, which it has done since long before
PostgreSQL had the choice. The kind appears in the `EXTRA` column of the standard view rather than
in a letter of its own:

```console runnable
$ mysql learner -N -B -e "drop table if exists g; create table g (a int, b int as (a * 2)); insert into g (a) values (4); select a, b from g; select column_name, extra, generation_expression from information_schema.columns where table_schema = 'learner' and table_name = 'g' order by ordinal_position;"
4	8
a
b	VIRTUAL GENERATED	(`a` * 2)
```

```console runnable
$ mysql learner -N -B -e "drop table if exists g2; create table g2 (a int, s int as (a*2) stored, v int as (a*3) virtual); select column_name, extra from information_schema.columns where table_schema='learner' and table_name='g2' order by ordinal_position;"
a
s	STORED GENERATED
v	VIRTUAL GENERATED
```

The write refusal and the immutability refusal both have numbers, which is how they turn up in
application logs:

```console runnable
$ mysql learner -e "insert into g (a, b) values (1, 9);"
ERROR 3105 (HY000) at line 1: The value specified for generated column 'b' in table 'g' is not allowed.
$ mysql learner -e "drop table if exists h; create table h (a int, b datetime as (now()));"
ERROR 3763 (HY000) at line 1: Expression of generated column 'b' contains a disallowed function: now.
```

MySQL names the offending function, which PostgreSQL does not. Like SQLite and unlike PostgreSQL, it
indexes a virtual column directly, storing the computed keys in the index:

```console runnable
$ mysql learner -N -B -e "drop table if exists g; create table g (a int, v int as (a * 3), key (v)); insert into g (a) values (1),(2); select a, v from g where v = 6; explain select a from g where v = 6;"
2	6
1	SIMPLE	g	NULL	ref	v	v	5	const	1	100.00	NULL
```

The `ref` access type and the index named twice are MySQL saying it looked the row up rather than
scanning. Three engines, one feature, and the only portable subset is a stored column with no index
of its own.

```console runnable
$ mysql learner -e "drop table if exists line; drop table if exists g; drop table if exists g2; drop table if exists h;"
```

```quiz
id: gc-default-kind
question: "A column is declared GENERATED ALWAYS AS (a * 2) with no further keyword, on PostgreSQL 18. What kind of column is it?"
options:
  - text: "Virtual, so the expression runs on every read and nothing is written to the row"
    correct: true
  - text: "Stored, since that is the only kind PostgreSQL has ever had"
  - text: "It depends on the column's type and on whether the expression is cheap"
  - text: "Neither, because one of the two keywords is required"
explain: "Version 18 added virtual columns and made them the default. Through version 17 the word STORED was mandatory and the same statement was a syntax error, so a schema that leaves the word out means different things on different servers. Write the kind you mean."
```
```quiz
id: gc-write-refusal
question: "An INSERT names a generated column in its column list. What value may it supply there?"
options:
  - text: "DEFAULT, and nothing else"
    correct: true
  - text: "Any value, which the server then quietly overwrites"
  - text: "Only null, which the server replaces with the computed value"
  - text: "None, because naming the column at all is an error"
explain: "The error says it plainly: a non-DEFAULT value cannot be inserted into a generated column, and on update the column can only be updated to DEFAULT. Naming the column is fine, which is what lets a bulk loader keep a fixed column list."
```
```quiz
id: gc-recompute
question: "A stored generated column holds values computed by an older version of the immutable function behind it. Which statement rebuilds every row?"
options:
  - text: "ALTER TABLE with SET EXPRESSION AS, restating the same expression"
    correct: true
  - text: "An UPDATE that sets the generated column to DEFAULT"
  - text: "VACUUM FULL, since it rewrites every row anyway"
  - text: "REINDEX on the table"
explain: "A stored value is recomputed when a column its expression reads is written, so setting the column itself to DEFAULT updates the row without running the expression. SET EXPRESSION rewrites the table and recomputes every row; an update that touches a base column, even one that sets it to itself, does the same."
```
```quiz
id: gc-virtual-index
question: "A query filters on a virtual generated column and needs an index. What can be indexed?"
options:
  - text: "The expression the column is defined as"
    correct: true
  - text: "The column itself, the same way any other column is indexed"
  - text: "Nothing at all, because no index can reach a virtual column"
  - text: "Only the base columns, one index each"
explain: "CREATE INDEX on a virtual column is refused because there is nothing in the row to point at, but an index on the same expression works, and the planner matches it even for queries written against the column name, because it has already replaced the column with its expression. Making the column stored is the other answer, and it costs disk."
```
```quiz
id: gc-add-column
question: "A table with a million rows gains one generated column. Which kind rewrites the table?"
options:
  - text: "Stored, because the computed value has to be written into every row"
    correct: true
  - text: "Virtual, because every row has to be read to validate the expression"
  - text: "Both, since any new column changes the row layout"
  - text: "Neither, since the value is computed rather than supplied"
explain: "Adding a virtual column is a catalog change: same file, same size, no rows touched. Adding a stored one rewrites the whole table under an ACCESS EXCLUSIVE lock, which on a large table is a maintenance window rather than a migration step."
```
```quiz
id: gc-drop-expression
question: "DROP EXPRESSION is run on a stored generated column. What is left behind?"
options:
  - text: "An ordinary column holding the values the expression last produced"
    correct: true
  - text: "An ordinary column full of nulls"
  - text: "No column at all, because the expression was the column"
  - text: "An error, since an expression can only be replaced and not removed"
explain: "The values stay and the column becomes writable, which is the point and also the risk: nothing afterwards keeps it in step with its inputs. The command is refused for a virtual column, where there are no values to keep, and it is not idempotent unless you add IF EXISTS."
```
```quiz
id: gc-copy
question: "A table has a stored generated column. What does COPY with no column list write?"
options:
  - text: "Every column except the generated one"
    correct: true
  - text: "Every column, with the generated one included"
  - text: "An error, because COPY cannot read a table with a generated column"
  - text: "Every column, with the generated one left empty"
explain: "COPY omits generated columns in both directions, which is exactly what makes its output loadable again. Naming such a column in a COPY column list is an error, so a hand-written loader that lists every column from the catalog has to filter them out."
```
```quiz
id: gc-another-generated
question: "One column is a plus one, and a second column should be one more than the first. What must the second expression say?"
options:
  - text: "a plus two, because a generated column may not read another one"
    correct: true
  - text: "The first column plus one, which is fine as long as the first is stored"
  - text: "The first column plus one, allowed because it is declared earlier"
  - text: "Either form, since the server computes the columns in declaration order"
explain: "The refusal is explicit, and its detail line says a generated column cannot reference another generated column. There is no defined order in which the two would be computed, so the rule is to repeat the first expression inside the second."
```

```mistakes
- mistake: "Planning an index on a virtual generated column"
  fix: "PostgreSQL refuses it, and so does any unique constraint or primary key on that column. Index the expression instead, which the planner matches for queries written either way, or declare the column STORED and pay the disk."
- mistake: "Marking a function IMMUTABLE so the declaration is accepted"
  fix: "Nothing verifies the claim. The expression is evaluated once per write, so rows computed before the function changed keep their old values and nothing in the database disagrees with itself out loud. If the body has to change, restate the expression with SET EXPRESSION afterwards."
- mistake: "Refreshing a stale column with an update that sets it to DEFAULT"
  fix: "That is accepted and does nothing: a stored column is recomputed only when a column its expression reads is written. Touch a base column, or use ALTER TABLE with SET EXPRESSION AS, which rewrites the table and recomputes every row."
- mistake: "Adding a stored generated column to a large table during a normal deploy"
  fix: "It rewrites every row under an ACCESS EXCLUSIVE lock, in one transaction, with the table unavailable throughout. A virtual column is a catalog row and takes microseconds; if the value must be stored, plan the rewrite like any other table rewrite."
- mistake: "Listing every column from the catalog in a COPY statement"
  fix: "COPY rejects a generated column by name in either direction. Build the column list from the columns where attgenerated is empty, which is what COPY itself does when you give no list at all."
- mistake: "Reading GENERATED ALWAYS AS with no kind as stored"
  fix: "On PostgreSQL 18 that is a virtual column, on 17 it is a syntax error, and in MySQL and SQLite it is virtual as well. The word is three keystrokes and removes the ambiguity from every reader and every version."
- mistake: "Copying a table with CREATE TABLE AS and expecting the rule to come along"
  fix: "The copy gets an ordinary column holding the numbers the original computed, free to drift from the first update onwards. Recreate the table from its definition, with pg_dump or by hand, when the rule matters."
- mistake: "Treating the base column as still yours to change"
  fix: "Once an expression names a column, that column cannot be dropped without CASCADE and its type cannot be altered at all. Widening a key column becomes a three-step migration, so decide the base types before adding the generated column."
```

## Practice

```task
id: gc-stored-and-virtual
title: "One of each kind, and what each refuses"
goal: |
  Work in `/home/learner/lab/creating-tables/generated-columns/kinds`. The setup has removed any
  table called `xg_line`.

  Create `xg_line` with four columns: `qty` of type `int`, `price` of type `numeric(10,2)`, a
  **stored** `total` of type `numeric(12,2)` computed as `qty * price`, and a **virtual** `note` of
  type `text` computed as the letter `q` followed by `qty`. Insert one row with a `qty` of 3 and a
  `price` of 2.50, naming only those two columns. Then write four files:

  1. `rows.txt`: one line, `qty|price|total|note`, read back from the table.
  2. `kinds.txt`: one line per column, `attname|attgenerated`, straight from `pg_attribute`, in
     column order.
  3. `writes.txt`: the output, error lines included, of two attempts in this order - an insert of
     `(1, 1.00, 99.00)` into `qty`, `price` and `total`, then an update setting `note` to the string
     `x`.
  4. `recomputed.txt`: one line in the same shape as `rows.txt`, after setting `qty` to 10.
folder: /home/learner/lab/creating-tables/generated-columns/kinds
setup: |
  mkdir -p /home/learner/lab/creating-tables/generated-columns/kinds
  rm -f /home/learner/lab/creating-tables/generated-columns/kinds/*.txt
  psql -q -c "DROP TABLE IF EXISTS xg_line CASCADE"
hints:
  - "A generated column needs its own type as well as its expression, and the expression goes in parentheses after GENERATED ALWAYS AS."
  - "Both refusals print on stderr, so redirect it into the file with the rest of the output."
  - "Nothing has to be done to recompute the stored column; writing the column it reads is enough."
checks:
  - name: "Both columns computed from the two that were supplied"
    run: cd /home/learner/lab/creating-tables/generated-columns/kinds && test -s rows.txt && cat rows.txt
    expect: "3|2.50|7.50|q3"
  - name: "The catalog letter for each of the four columns"
    run: cd /home/learner/lab/creating-tables/generated-columns/kinds && test -s kinds.txt && cat kinds.txt
    expect: |
      qty|
      price|
      total|s
      note|v
  - name: "One refusal for the insert and a differently worded one for the update"
    run: cd /home/learner/lab/creating-tables/generated-columns/kinds && test -s writes.txt && cat writes.txt
    expect: |
      ERROR:  cannot insert a non-DEFAULT value into column "total"
      DETAIL:  Column "total" is a generated column.
      ERROR:  column "note" can only be updated to DEFAULT
      DETAIL:  Column "note" is a generated column.
  - name: "Both kinds follow the base column"
    run: cd /home/learner/lab/creating-tables/generated-columns/kinds && test -s recomputed.txt && cat recomputed.txt
    expect: "10|2.50|25.00|q10"
solution: |
  cd ~/lab/creating-tables/generated-columns/kinds
  psql -q -c "CREATE TABLE xg_line (qty int, price numeric(10,2), total numeric(12,2) GENERATED ALWAYS AS (qty * price) STORED, note text GENERATED ALWAYS AS ('q' || qty) VIRTUAL)"
  psql -q -c "INSERT INTO xg_line (qty, price) VALUES (3, 2.50)"
  psql -tA -F '|' -c "select qty, price, total, note from xg_line" > rows.txt
  psql -tA -F '|' -c "select attname, attgenerated from pg_attribute where attrelid = 'xg_line'::regclass and attnum > 0 order by attnum" > kinds.txt
  psql -c "INSERT INTO xg_line (qty, price, total) VALUES (1, 1.00, 99.00)" > writes.txt 2>&1
  psql -c "UPDATE xg_line SET note = 'x'" >> writes.txt 2>&1
  psql -q -c "UPDATE xg_line SET qty = 10"
  psql -tA -F '|' -c "select qty, price, total, note from xg_line" > recomputed.txt
  cat rows.txt kinds.txt writes.txt recomputed.txt
```

```task
id: gc-what-is-refused
title: "Four refusals, in four files"
goal: |
  Work in `/home/learner/lab/creating-tables/generated-columns/refusals`. The setup has removed any
  table called `xg_r` or `xg_bad`.

  Collect the output, error lines included, of five statements into four files. Run them in this
  order, and create `xg_r` before the last three.

  1. `mutable.txt`: creating `xg_bad` as `(a int, b timestamptz GENERATED ALWAYS AS (now()) STORED)`.
  2. Create `xg_r` as `(a int, s int GENERATED ALWAYS AS (a * 2) STORED, v int GENERATED ALWAYS AS (a * 3) VIRTUAL)`.
  3. `virtual.txt`: two statements - an index called `xg_r_v` on `xg_r (v)`, then a constraint called
     `xg_r_v_uq` added as `UNIQUE (v)`.
  4. `base.txt`: two statements - dropping column `a`, then altering column `a` to type `bigint`.
  5. `dropexpr.txt`: dropping the expression on column `v`.
folder: /home/learner/lab/creating-tables/generated-columns/refusals
setup: |
  mkdir -p /home/learner/lab/creating-tables/generated-columns/refusals
  rm -f /home/learner/lab/creating-tables/generated-columns/refusals/*.txt
  psql -q -c "DROP TABLE IF EXISTS xg_r CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xg_bad CASCADE"
hints:
  - "Each file is one or two psql calls with their output redirected, the second appending."
  - "The unique constraint has to be added by ALTER TABLE so that it can be given the name the goal asks for."
  - "Only the first of the five statements is about the expression; the other four are about what the column has become."
checks:
  - name: "A volatile function is refused at declaration time"
    run: cd /home/learner/lab/creating-tables/generated-columns/refusals && test -s mutable.txt && cat mutable.txt
    expect: "ERROR:  generation expression is not immutable"
  - name: "Neither an index nor a unique constraint on a virtual column"
    run: cd /home/learner/lab/creating-tables/generated-columns/refusals && test -s virtual.txt && cat virtual.txt
    expect: |
      ERROR:  indexes on virtual generated columns are not supported
      ERROR:  unique constraints on virtual generated columns are not supported
  - name: "The base column can be neither dropped nor retyped"
    run: cd /home/learner/lab/creating-tables/generated-columns/refusals && test -s base.txt && cat base.txt
    expect: |
      ERROR:  cannot drop column a of table xg_r because other objects depend on it
      DETAIL:  column s of table xg_r depends on column a of table xg_r
      column v of table xg_r depends on column a of table xg_r
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      ERROR:  cannot alter type of a column used by a generated column
      DETAIL:  Column "a" is used by generated column "s".
  - name: "A virtual column cannot be turned into a plain one"
    run: cd /home/learner/lab/creating-tables/generated-columns/refusals && test -s dropexpr.txt && cat dropexpr.txt
    expect: |
      ERROR:  ALTER TABLE / DROP EXPRESSION is not supported for virtual generated columns
      DETAIL:  Column "v" of relation "xg_r" is a virtual generated column.
solution: |
  cd ~/lab/creating-tables/generated-columns/refusals
  psql -c "CREATE TABLE xg_bad (a int, b timestamptz GENERATED ALWAYS AS (now()) STORED)" > mutable.txt 2>&1
  psql -q -c "CREATE TABLE xg_r (a int, s int GENERATED ALWAYS AS (a * 2) STORED, v int GENERATED ALWAYS AS (a * 3) VIRTUAL)"
  psql -c "CREATE INDEX xg_r_v ON xg_r (v)" > virtual.txt 2>&1
  psql -c "ALTER TABLE xg_r ADD CONSTRAINT xg_r_v_uq UNIQUE (v)" >> virtual.txt 2>&1
  psql -c "ALTER TABLE xg_r DROP COLUMN a" > base.txt 2>&1
  psql -c "ALTER TABLE xg_r ALTER COLUMN a TYPE bigint" >> base.txt 2>&1
  psql -c "ALTER TABLE xg_r ALTER COLUMN v DROP EXPRESSION" > dropexpr.txt 2>&1
  cat mutable.txt virtual.txt base.txt dropexpr.txt
```

```task
id: gc-space-and-index
title: "What each kind costs, measured"
goal: |
  Work in `/home/learner/lab/creating-tables/generated-columns/space`. The setup has removed any
  table called `xg_s`, `xg_v`, `xg_p` or `xg_a`.

  Build three tables with the same ten thousand rows: `xg_s (a int, label text ...)` with a stored
  `label` of the text `row ` followed by `a`, `xg_v` with the same expression as a virtual column,
  and `xg_p (a int)` with no second column at all. Fill each with the integers 1 to 10000. Then
  write four files:

  1. `sizes.txt`: one line, `virtual_is_free|stored_costs`, comparing `pg_relation_size` of the three
     tables - the first true when the virtual table is exactly the size of the plain one, the second
     true when the stored table is larger than the plain one.
  2. `output.txt`: two lines, the `Output` line of `explain (verbose, costs off)` for a select of
     `label` where `a = 7`, first from `xg_s` and then from `xg_v`, with the leading spaces removed.
  3. `idx.txt`: two lines - the output of creating an index called `xg_v_label` on `xg_v (label)`,
     then the number of rows in `pg_class` whose name is `xg_v_label` or `xg_v_expr` after creating
     an index called `xg_v_expr` on the same expression the column uses.
  4. `rewrite.txt`: two lines, `same` or `different` each. Create `xg_a (a int)`, fill it with the
     integers 1 to 1000, and note its `relfilenode`. Add a virtual column and compare again, then add
     a stored column and compare once more.
folder: /home/learner/lab/creating-tables/generated-columns/space
setup: |
  mkdir -p /home/learner/lab/creating-tables/generated-columns/space
  rm -f /home/learner/lab/creating-tables/generated-columns/space/*.txt
  psql -q -c "DROP TABLE IF EXISTS xg_s CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xg_v CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xg_p CASCADE"
  psql -q -c "DROP TABLE IF EXISTS xg_a CASCADE"
hints:
  - "generate_series fills a table in one statement, and a select of two comparisons returns the two booleans in one line."
  - "The Output line is the one that differs between the kinds; grep for it and strip the indentation with sed."
  - "Read the relfilenode into a shell variable before the first ALTER, then compare it after each one."
checks:
  - name: "Virtual costs nothing, stored costs something"
    run: cd /home/learner/lab/creating-tables/generated-columns/space && test -s sizes.txt && cat sizes.txt
    expect: "t|t"
  - name: "One plan fetches the column, the other computes it"
    run: cd /home/learner/lab/creating-tables/generated-columns/space && test -s output.txt && cat output.txt
    expect: |
      Output: label
      Output: ('row '::text || (a)::text)
  - name: "One of the two indexes exists"
    run: cd /home/learner/lab/creating-tables/generated-columns/space && test -s idx.txt && cat idx.txt
    expect: |
      ERROR:  indexes on virtual generated columns are not supported
      1
  - name: "Only the stored column rewrote the table"
    run: cd /home/learner/lab/creating-tables/generated-columns/space && test -s rewrite.txt && cat rewrite.txt
    expect: |
      same
      different
solution: |
  cd ~/lab/creating-tables/generated-columns/space
  psql -q -c "CREATE TABLE xg_s (a int, label text GENERATED ALWAYS AS ('row ' || a) STORED)"
  psql -q -c "CREATE TABLE xg_v (a int, label text GENERATED ALWAYS AS ('row ' || a) VIRTUAL)"
  psql -q -c "CREATE TABLE xg_p (a int)"
  psql -q -c "INSERT INTO xg_s (a) SELECT g FROM generate_series(1,10000) g"
  psql -q -c "INSERT INTO xg_v (a) SELECT g FROM generate_series(1,10000) g"
  psql -q -c "INSERT INTO xg_p (a) SELECT g FROM generate_series(1,10000) g"
  psql -tA -F '|' -c "select pg_relation_size('xg_v') = pg_relation_size('xg_p') as virtual_is_free, pg_relation_size('xg_s') > pg_relation_size('xg_p') as stored_costs" > sizes.txt
  psql -tAq -c "explain (verbose, costs off) select label from xg_s where a = 7" | grep Output | sed 's/^ *//' > output.txt
  psql -tAq -c "explain (verbose, costs off) select label from xg_v where a = 7" | grep Output | sed 's/^ *//' >> output.txt
  psql -c "CREATE INDEX xg_v_label ON xg_v (label)" > idx.txt 2>&1
  psql -q -c "CREATE INDEX xg_v_expr ON xg_v (('row ' || a))"
  psql -tA -c "select count(*) from pg_class where relname in ('xg_v_label','xg_v_expr')" >> idx.txt
  psql -q -c "CREATE TABLE xg_a (a int)"
  psql -q -c "INSERT INTO xg_a (a) SELECT g FROM generate_series(1,1000) g"
  N=$(psql -tAc "select relfilenode from pg_class where relname = 'xg_a'")
  psql -q -c "ALTER TABLE xg_a ADD COLUMN v int GENERATED ALWAYS AS (a * 3) VIRTUAL"
  psql -tA -c "select case when relfilenode = $N then 'same' else 'different' end from pg_class where relname = 'xg_a'" > rewrite.txt
  psql -q -c "ALTER TABLE xg_a ADD COLUMN s int GENERATED ALWAYS AS (a * 2) STORED"
  psql -tA -c "select case when relfilenode = $N then 'same' else 'different' end from pg_class where relname = 'xg_a'" >> rewrite.txt
  cat sizes.txt output.txt idx.txt rewrite.txt
```
