---
id: check-constraints
title: "CHECK constraints"
summary: "An expression the server evaluates for every row and refuses only when it comes back false. Which means a null walks through almost every check anyone writes, including yours. What a check may and may not look at, what it costs on an update you thought was unrelated, and the two-step route for adding one to a table that already breaks it."
minutes: 34
objectives:
  - Write a check on one column and on several, named and unnamed, and read the error it raises
  - Explain why a null passes a check and close the hole three different ways
  - Name what a check may not contain, and the two expressions it accepts that it should not
  - Prove that a check runs on every update of the row, not only on the columns it mentions
  - Add a check to a table that already violates it, with NOT VALID and VALIDATE, and name the locks
  - Tell a table check, a domain check and the other engines apart
sources:
  - title: "PostgreSQL check constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html
  - title: "PostgreSQL CREATE TABLE"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
  - title: "PostgreSQL comparison functions"
    url: https://www.postgresql.org/docs/18/functions-comparison.html
resources:
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
    kind: reference
  - title: "SQLite CHECK constraints"
    url: https://www.sqlite.org/lang_createtable.html
    kind: reference
  - title: "MySQL CHECK constraints"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-table-check-constraints.html
    kind: reference
---

`NOT NULL` asks one question with one answer. A check asks any question you can write as an
expression over the row, and that freedom is the whole attraction: prices are positive, an end date
comes after a start date, a status is one of four words, a percentage is between zero and a hundred.
None of that belongs in the application only, because the application is not the only thing that
writes to the database, and it will not be the last thing that does.

The rule the server follows is one sentence, and the rest of this lesson is its consequences. A row
is refused when the expression evaluates to false. Not when it fails to be true: SQL has three
truth values, and the third one passes.

## What a check is

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ck_t CASCADE"
$ psql -c "CREATE TABLE ck_t (id int, price numeric CHECK (price > 0))"
CREATE TABLE
```

`\d` gives checks a section of their own, with the name the server invented and the expression as it
parsed it:

```console runnable
$ psql -c "\d ck_t"
                Table "public.ck_t"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           |          |
 price  | numeric |           |          |
Check constraints:
    "ck_t_price_check" CHECK (price > 0::numeric)

```

The name is table, column and the word check. The literal `0` has grown a cast, because the column
is `numeric` and the server resolved the comparison once, at creation, rather than per row.

A row that makes the expression false is refused:

```console runnable
$ psql -c "INSERT INTO ck_t VALUES (1, -5)"
ERROR:  new row for relation "ck_t" violates check constraint "ck_t_price_check"
DETAIL:  Failing row contains (1, -5).
```

Note what the message does and does not say. It names the constraint, not the column, which is the
single best argument for naming your constraints yourself: `ck_t_price_check` is readable and
`ck_order_total_nonneg` would have been better. The detail line carries the whole row.

Zero is false as well, since the question was strictly greater:

```console runnable
$ psql -c "INSERT INTO ck_t VALUES (1, 0)"
ERROR:  new row for relation "ck_t" violates check constraint "ck_t_price_check"
DETAIL:  Failing row contains (1, 0).
```

Five is true, and the row goes in:

```console runnable
$ psql -c "INSERT INTO ck_t VALUES (1, 5)"
INSERT 0 1
```

The verbose form carries the SQLSTATE and the constraint name as a field of its own:

```console runnable
$ psql -v VERBOSITY=verbose -c "INSERT INTO ck_t VALUES (1, -5)" 2>&1 | head -6
ERROR:  23514: new row for relation "ck_t" violates check constraint "ck_t_price_check"
DETAIL:  Failing row contains (1, -5).
SCHEMA NAME:  public
TABLE NAME:  ck_t
CONSTRAINT NAME:  ck_t_price_check
LOCATION:  ExecConstraints, execMain.c:2076
```

`23514` is the check violation, as distinct from `23502` for a not-null violation. An application
that wants to say *the price must be positive* reads the constraint name out of that field and looks
it up in a table of its own messages. That only works if the names mean something.

## The null that walks through

Now the row that surprises everybody:

```console runnable
$ psql -c "INSERT INTO ck_t VALUES (2, null)"
INSERT 0 1
```

A null price is in the table, under a constraint that says the price is greater than zero. Nothing
went wrong and nothing was bypassed. Ask the server what it thought it was evaluating:

```console runnable
$ psql -tA -F '|' -c "select -5 > 0, null > 0, (null > 0) is null"
f||t
```

`-5 > 0` is false. `null > 0` is not false and not true; it is null, which prints as nothing between
the separators, and the third column proves it. A check refuses a row only on false, so a condition
that cannot be decided lets the row through. Every comparison operator behaves this way, which means
every check written the obvious way has this hole:

```console runnable
$ psql -tA -F '|' -c "select id, price is null from ck_t order by id"
1|f
2|t
```

There are three ways to close it, and the first one is almost always right. Say `NOT NULL` as well
and let the two constraints do one job each. The other two matter when the null is in a comparison
between columns, which is the next section.

## A check over two columns

A check written at the end of the column list can see the whole row, which is how a rule about two
columns is spelled:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ck_book CASCADE"
$ psql -c "CREATE TABLE ck_book (id int, starts date, ends date, CONSTRAINT ck_book_order CHECK (ends > starts))"
CREATE TABLE
$ psql -c "INSERT INTO ck_book VALUES (1, '2026-01-10', '2026-01-05')"
ERROR:  new row for relation "ck_book" violates check constraint "ck_book_order"
DETAIL:  Failing row contains (1, 2026-01-10, 2026-01-05).
```

The name is the one we chose. And the hole is the same hole, now twice as wide, because either
column being null is enough to make the comparison undecidable:

```console runnable
$ psql -c "INSERT INTO ck_book VALUES (2, '2026-01-10', null)"
INSERT 0 1
$ psql -tA -c "select count(*) from ck_book"
1
```

An open ended booking with no end date got in. That may be exactly what you meant, and if it is, the
constraint is correct and the column should stay nullable. If it is not, you need the check to
insist on both values. `IS DISTINCT FROM` is the null-safe comparison, and it closes half the hole:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ck_pair2 CASCADE"
$ psql -c "CREATE TABLE ck_pair2 (a int, b int, CONSTRAINT ck_pair2_diff CHECK (a IS DISTINCT FROM b))"
CREATE TABLE
$ psql -c "INSERT INTO ck_pair2 VALUES (null, null)"
ERROR:  new row for relation "ck_pair2" violates check constraint "ck_pair2_diff"
DETAIL:  Failing row contains (null, null).
$ psql -c "INSERT INTO ck_pair2 VALUES (1, null)"
INSERT 0 1
```

Two nulls are no longer distinct from each other, so that row is refused. One null still is distinct
from a number, so that row passes, which is correct and often not what the author wanted.

`num_nulls` counts the nulls among its arguments, one of the row wide helpers
[[functions-and-operators]] collects, and gives you a condition with no third truth value in it at
all:

```console runnable
$ psql -tA -F '|' -c "select num_nulls(1, null), num_nonnulls(1, null)"
1|1
$ psql -q -c "DROP TABLE IF EXISTS ck_both CASCADE"
$ psql -c "CREATE TABLE ck_both (a int, b int, CONSTRAINT ck_both_filled CHECK (num_nulls(a, b) = 0))"
CREATE TABLE
$ psql -c "INSERT INTO ck_both VALUES (1, null)"
ERROR:  new row for relation "ck_both" violates check constraint "ck_both_filled"
DETAIL:  Failing row contains (1, null).
```

Three spellings, three meanings. Decide which one you want before you write the expression, because
all three look equally correct in a migration file.

## Where it is written

A check is an ordinary row in `pg_constraint`, with `c` for its type:

```console runnable
$ psql -tA -F '|' -c "select conname, contype, convalidated, conkey, pg_get_constraintdef(oid) from pg_constraint where conrelid='ck_t'::regclass"
ck_t_price_check|c|t|{2}|CHECK ((price > (0)::numeric))
```

`conkey` is the list of column numbers the expression mentions, which is how a tool knows a check is
about the second column without parsing anything. `pg_get_constraintdef` adds a layer of parentheses
that `\d` strips; both describe the same parse tree. The expression itself is stored parsed, in a
column `conbin` that is not meant to be read by people, and [[the-catalogs]] reads the rest of that
row.

For a check over two columns, `conkey` holds both numbers in the order they appear in the
expression, not in column order:

```console runnable
$ psql -tA -F '|' -c "select conname, conkey, pg_get_constraintdef(oid) from pg_constraint where conrelid='ck_book'::regclass"
ck_book_order|{3,2}|CHECK ((ends > starts))
```

And a check written after a column that mentions a different column is not a column constraint at
all. The server promotes it, and the name it invents loses the column:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ck_col CASCADE"
$ psql -c "CREATE TABLE ck_col (a int CHECK (a > b), b int)"
CREATE TABLE
$ psql -tA -F '|' -c "select conname, conkey, pg_get_constraintdef(oid) from pg_constraint where conrelid='ck_col'::regclass"
ck_col_check|{1,2}|CHECK ((a > b))
```

`ck_col_check` with no column in it is the catalog telling you this is a table constraint. Write
those at the end of the column list where they belong, and name them.

The standard view has the clause as text:

```console runnable
$ psql -tA -F '|' -c "select constraint_name, check_clause from information_schema.check_constraints where constraint_name = 'ck_t_price_check'"
ck_t_price_check|(price > (0)::numeric)
```

## It runs on every update

A check is not evaluated once per changed column. It is evaluated once per row version, and every
update writes a new row version. Prove it with a function that says when it runs:

```console runnable
$ psql -q -c "DROP FUNCTION IF EXISTS ck_watch(int) CASCADE"
$ psql -c "CREATE FUNCTION ck_watch(v int) RETURNS boolean LANGUAGE plpgsql IMMUTABLE AS 'begin raise notice ''checked %'', v; return true; end'"
CREATE FUNCTION
$ psql -q -c "DROP TABLE IF EXISTS ck_w CASCADE"
$ psql -c "CREATE TABLE ck_w (a int CHECK (ck_watch(a)), note text)"
CREATE TABLE
```

The insert checks the row, as expected:

```console runnable
$ psql -c "INSERT INTO ck_w VALUES (1, 'x')"
NOTICE:  checked 1
INSERT 0 1
```

Now update the other column, which the constraint does not mention:

```console runnable
$ psql -c "UPDATE ck_w SET note = 'y'"
NOTICE:  checked 1
UPDATE 1
```

The check ran again, on a value nobody touched. So a table with eight checks pays for eight
expressions on every update of every row, including the update that only moved a timestamp. That is
usually nothing, and it is not nothing when the expression calls a function that does real work.

```console runnable
$ psql -c "UPDATE ck_w SET a = 2"
NOTICE:  checked 2
UPDATE 1
```

## What a check may not do

A check sees one row and nothing else. The parser enforces the important half of that by refusing
subqueries outright:

```console runnable
$ psql -c "CREATE TABLE ck_sub (a int CHECK (a IN (SELECT 1)))"
ERROR:  cannot use subquery in check constraint
LINE 1: CREATE TABLE ck_sub (a int CHECK (a IN (SELECT 1)))
                                            ^
```

So *this value exists in that other table* is not a check; it is a foreign key. *At most one row may
be active* is not a check either; it is a unique index with a condition on it, which [[indexes]] builds. *The sum of the
children equals the parent* is neither, and ends up in [[triggers]]. Reaching for a check and finding
you need another row is the signal that you want a different tool, and the rest of this module is
those tools.

The parser does not enforce the other half. An expression whose value changes over time is accepted
without a word:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ck_now CASCADE"
$ psql -c "CREATE TABLE ck_now (d date CHECK (d <= current_date))"
CREATE TABLE
$ psql -c "INSERT INTO ck_now VALUES (current_date + 1)" 2>&1 | head -1
ERROR:  new row for relation "ck_now" violates check constraint "ck_now_d_check"
```

Tomorrow is refused today, which looks like the rule you wanted. The trap is that the rule is about
the moment of writing and the constraint is about the row forever. Every row in that table was valid
when it went in and every one of them is checked again by a restore, so a dump taken today and
loaded next year reloads rows the constraint now rejects, and the restore fails halfway, which is a
bad way to meet [[backup-and-restore]]. A volatile function
is accepted too, which is worse:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ck_rand CASCADE"
$ psql -c "CREATE TABLE ck_rand (a int CHECK (a > random()))"
CREATE TABLE
```

That constraint means nothing at all: the same row can pass and fail. Keep check expressions
immutable, which means functions marked `IMMUTABLE` and operators on the row's own columns, and keep
*what is true now* in the application or a trigger.

## Adding one to a table that already breaks it

This is the common case in real work: the rule was always true in the application and was never
written down, and the table has been collecting exceptions since before anyone noticed:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ck_old CASCADE"
$ psql -q -c "CREATE TABLE ck_old (id int, qty int)"
$ psql -q -c "INSERT INTO ck_old VALUES (1,5),(2,-1),(3,null)"
$ psql -c "ALTER TABLE ck_old ADD CONSTRAINT ck_old_qty CHECK (qty > 0)"
ERROR:  check constraint "ck_old_qty" of relation "ck_old" is violated by some row
```

Some row. Not which row, and no detail line, because the server stopped at the first failure during
a scan and has no cheap way to tell you where it was. Finding the rows is a query you write
yourself, with the same expression negated.

`NOT VALID` does the same job here as it did for `NOT NULL`: close the door now, examine the history
later:

```console runnable
$ psql -c "ALTER TABLE ck_old ADD CONSTRAINT ck_old_qty CHECK (qty > 0) NOT VALID"
ALTER TABLE
$ psql -c "INSERT INTO ck_old VALUES (4,-2)"
ERROR:  new row for relation "ck_old" violates check constraint "ck_old_qty"
DETAIL:  Failing row contains (4, -2).
```

New rows are checked from that moment. And new rows still get the null hole, unvalidated or not:

```console runnable
$ psql -c "INSERT INTO ck_old VALUES (5,null)"
INSERT 0 1
```

Validation refuses while the negative row is there:

```console runnable
$ psql -c "ALTER TABLE ck_old VALIDATE CONSTRAINT ck_old_qty"
ERROR:  check constraint "ck_old_qty" of relation "ck_old" is violated by some row
```

Fix the data and validate, and notice what validation does not care about:

```console runnable
$ psql -q -c "UPDATE ck_old SET qty = 1 WHERE qty < 0"
$ psql -c "ALTER TABLE ck_old VALIDATE CONSTRAINT ck_old_qty"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, convalidated from pg_constraint where conrelid='ck_old'::regclass"
ck_old_qty|t
$ psql -tA -F '|' -c "select count(*) filter (where qty is null), count(*) from ck_old"
2|4
```

The constraint is validated and two of the four rows are null. Validation asks whether any row makes
the expression false, and a null does not, so a validated check is not a promise that the column has
values. Only `NOT NULL` is that promise.

## What each step locks

Build something with a thousand rows and rehearse all three statements inside transactions, reading
the lock while it is held:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ck_big CASCADE"
$ psql -q -c "CREATE TABLE ck_big (a int)"
$ psql -q -c "INSERT INTO ck_big SELECT g FROM generate_series(1,1000) g"
```

The straightforward add, which scans:

```console runnable
$ printf "BEGIN;\nALTER TABLE ck_big ADD CONSTRAINT ck_big_a CHECK (a > 0);\nselect mode, granted from pg_locks where relation = 'ck_big'::regclass and locktype = 'relation';\nROLLBACK;\n" | psql -q
        mode         | granted
---------------------+---------
 AccessExclusiveLock | t
(1 row)

```

The `NOT VALID` add, which does not:

```console runnable
$ printf "BEGIN;\nALTER TABLE ck_big ADD CONSTRAINT ck_big_a CHECK (a > 0) NOT VALID;\nselect mode, granted from pg_locks where relation = 'ck_big'::regclass and locktype = 'relation';\nCOMMIT;\n" | psql -q
        mode         | granted
---------------------+---------
 AccessExclusiveLock | t
(1 row)

```

The same lock, which is the part people get wrong. `NOT VALID` does not avoid the exclusive lock; it
avoids the scan, so the lock is held for the time it takes to write one catalog row instead of the
time it takes to read ten million. On a busy table even that short lock has to wait behind the
queries already running, which is what `lock_timeout`, in [[locking]], is for.

Validation is the step that takes a weaker lock:

```console runnable
$ printf "BEGIN;\nALTER TABLE ck_big VALIDATE CONSTRAINT ck_big_a;\nselect mode, granted from pg_locks where relation = 'ck_big'::regclass and locktype = 'relation';\nROLLBACK;\n" | psql -q
           mode           | granted
--------------------------+---------
 ShareUpdateExclusiveLock | t
(1 row)

```

So the safe recipe for a large table is two transactions: a short exclusive one to add the
constraint `NOT VALID`, and a long gentle one to validate it. The same recipe appears in this module
once more, for foreign keys, where the scan is a join, and it is the shape every migration in
[[changing-a-live-schema]] takes.

## Taking one off, and changing one

A check comes off by name:

```console runnable
$ psql -c "ALTER TABLE ck_big DROP CONSTRAINT ck_big_a"
ALTER TABLE
$ psql -c "ALTER TABLE ck_big DROP CONSTRAINT ck_big_a"
ERROR:  constraint "ck_big_a" of relation "ck_big" does not exist
$ psql -c "ALTER TABLE ck_big DROP CONSTRAINT IF EXISTS ck_big_a"
NOTICE:  constraint "ck_big_a" of relation "ck_big" does not exist, skipping
ALTER TABLE
```

There is no `ALTER CONSTRAINT` that changes the expression. Changing a check means dropping it and
adding the new one, and the add scans the table unless you say `NOT VALID`. Between the two
statements the rule is not enforced, so both belong in one transaction, which means the exclusive
lock is held across the scan. That is the real cost of writing a list of allowed values as a check:
every new value in the list is a migration with a table scan under an exclusive lock. A lookup table
with a foreign key costs an insert instead, which is the trade [[modelling]] weighs.

## Several checks on one table

Nothing stops you having as many as the rules need, mixed with the other kinds:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ck_s CASCADE"
$ psql -c "CREATE TABLE ck_s (id int, status text CHECK (status IN ('new','done')), qty int NOT NULL CHECK (qty > 0))"
CREATE TABLE
$ psql -tA -F '|' -c "select conname, contype, pg_get_constraintdef(oid) from pg_constraint where conrelid='ck_s'::regclass order by conname"
ck_s_qty_check|c|CHECK ((qty > 0))
ck_s_qty_not_null|n|NOT NULL qty
ck_s_status_check|c|CHECK ((status = ANY (ARRAY['new'::text, 'done'::text])))
```

Two things to notice. `IN` is stored as `= ANY` over an array, because that is what the parser turns
it into, so the definition you read back is never quite the text you wrote. And the not-null
constraint sits in the same catalog with type `n`, which matters when you query it.

In the standard view, where everything is a check, they are indistinguishable except by the clause:

```console runnable
$ psql -tA -F '|' -c "select constraint_name, check_clause from information_schema.check_constraints where constraint_name like 'ck\_s%' order by constraint_name"
ck_s_qty_check|(qty > 0)
ck_s_qty_not_null|qty IS NOT NULL
ck_s_status_check|(status = ANY (ARRAY['new'::text, 'done'::text]))
```

A row that breaks two of them gets one error, for whichever the executor reached first:

```console runnable
$ psql -c "INSERT INTO ck_s VALUES (1, 'bad', -1)"
ERROR:  new row for relation "ck_s" violates check constraint "ck_s_qty_check"
DETAIL:  Failing row contains (1, bad, -1).
```

The status is also wrong and the message does not mention it. There is no documented order and no
way to ask for all the failures, so a form that wants to report every problem at once validates in
the application and uses the database as the thing that cannot be talked round.

`\d` lists them in name order, which is a good reason to name related checks with a common prefix:

```console runnable
$ psql -c "\d ck_s"
                Table "public.ck_s"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           |          |
 status | text    |           |          |
 qty    | integer |           | not null |
Check constraints:
    "ck_s_qty_check" CHECK (qty > 0)
    "ck_s_status_check" CHECK (status = ANY (ARRAY['new'::text, 'done'::text]))

```

## The check that children do not get

Table inheritance passes checks down to child tables, and `NO INHERIT` is how you keep one for the
parent alone:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ck_child CASCADE"
$ psql -q -c "DROP TABLE IF EXISTS ck_parent CASCADE"
$ psql -c "CREATE TABLE ck_parent (a int, CONSTRAINT ck_parent_a CHECK (a > 0) NO INHERIT)"
CREATE TABLE
$ psql -c "CREATE TABLE ck_child () INHERITS (ck_parent)"
CREATE TABLE
$ psql -tA -F '|' -c "select conname, connoinherit, coninhcount from pg_constraint where conrelid='ck_parent'::regclass"
ck_parent_a|t|0
$ psql -tA -c "select count(*) from pg_constraint where conrelid='ck_child'::regclass"
0
```

`connoinherit` is the flag and `coninhcount` is how many parents a constraint was inherited from,
which is zero for one declared here. The child has no constraint row at all, and behaves like it:

```console runnable
$ psql -c "INSERT INTO ck_child VALUES (-1)"
INSERT 0 1
$ psql -c "INSERT INTO ck_parent VALUES (-1)"
ERROR:  new row for relation "ck_parent" violates check constraint "ck_parent_a"
DETAIL:  Failing row contains (-1).
```

A row inserted through the child is also visible when you select from the parent, so the parent's
rule is now false of rows you can see in the parent. `\d` prints the flag so you can see it coming:

```console runnable
$ psql -c "\d ck_parent"
             Table "public.ck_parent"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 a      | integer |           |          |
Check constraints:
    "ck_parent_a" CHECK (a > 0) NO INHERIT
Number of child tables: 1 (Use \d+ to list them.)

```

Inheritance is rare in new schemas and partitioning is not the same thing, but the flag is worth
recognising, because a constraint that is quietly not enforced on half the rows is a bad surprise.

## The same rule on the type instead

A domain, which [[data-types]] builds properly, carries checks of its own, and the difference from a
table check is where the rule lives and what the error says:

```console runnable
$ psql -q -c "DROP DOMAIN IF EXISTS ck_pos CASCADE"
$ psql -c "CREATE DOMAIN ck_pos AS int CHECK (VALUE > 0)"
CREATE DOMAIN
$ psql -q -c "DROP TABLE IF EXISTS ck_dom CASCADE"
$ psql -q -c "CREATE TABLE ck_dom (a ck_pos)"
$ psql -c "INSERT INTO ck_dom VALUES (-1)"
ERROR:  value for domain ck_pos violates check constraint "ck_pos_check"
```

`VALUE` is the placeholder for the value being checked. The error names the domain and the
constraint and never mentions the table or the column, which is both the point and the problem. The
table has no constraint of its own:

```console runnable
$ psql -tA -F '|' -c "select conname, contype, pg_get_constraintdef(oid) from pg_constraint where conrelid='ck_dom'::regclass"
```

The row is in the same catalog, attached to the type rather than to a relation, which is what
`contypid` holds:

```console runnable
$ psql -tA -F '|' -c "select conname, contype, pg_get_constraintdef(oid) from pg_constraint where contypid = 'ck_pos'::regtype"
ck_pos_check|c|CHECK ((VALUE > 0))
```

And the null walks through a domain check exactly as it walks through a table check, which is why a
domain that means *a positive number is required* needs its own `NOT NULL` as well:

```console runnable
$ psql -c "INSERT INTO ck_dom VALUES (null)"
INSERT 0 1
```

## The same job in SQLite

SQLite, which [[other-engines]] takes up in full, has checks with the same rule about false and the
same hole for nulls, and a different idea about what to call them:

```console runnable
$ rm -f ~/lab/ck.db
$ sqlite3 ~/lab/ck.db "create table ck (a int check (a > 0)); insert into ck values (-1);"
Error: stepping, CHECK constraint failed: a > 0 (19)
```

With no name given, the message quotes the expression, which is friendlier than PostgreSQL's
invented name and useless to a program trying to decide which rule failed. The null passes here too:

```console runnable
$ sqlite3 ~/lab/ck.db "insert into ck values (null); select count(*), a is null from ck group by a is null;"
1|1
```

One row, and it is null. Name the constraint and the name is what you get back:

```console runnable
$ sqlite3 ~/lab/ck.db "create table ck2 (a int, constraint ck2_pos check (a > 0)); insert into ck2 values (-1);"
Error: stepping, CHECK constraint failed: ck2_pos (19)
```

There is no catalog of constraints to query. The table's text is the record, exactly as typed:

```console runnable
$ sqlite3 ~/lab/ck.db "select sql from sqlite_master where name = 'ck2';"
CREATE TABLE ck2 (a int, constraint ck2_pos check (a > 0))
```

Which also means there is no `ADD CONSTRAINT`. Adding a check to an existing SQLite table is the
twelve step table rebuild from the manual, or a trigger.

## The same job in MySQL

MySQL parsed check constraints and ignored them until 8.0.16, which is recent enough that plenty of
advice on the internet still says they do nothing. They work:

```console runnable
$ mysql learner -e "drop table if exists ck_m; create table ck_m (a int check (a > 0)); insert into ck_m values (-1);"
ERROR 3819 (HY000) at line 1: Check constraint 'ck_m_chk_1' is violated.
```

The invented name is the table, the word chk and a counter, so the second unnamed check on that
table is `ck_m_chk_2` and inserting one in the middle later renumbers nothing. The null passes:

```console runnable
$ mysql learner -e "insert into ck_m values (null); select count(*) from ck_m;"
count(*)
1
```

And the definition is in the table's own text, with the name made explicit:

```console runnable
$ mysql learner -e "show create table ck_m\G"
*************************** 1. row ***************************
       Table: ck_m
Create Table: CREATE TABLE `ck_m` (
  `a` int DEFAULT NULL,
  CONSTRAINT `ck_m_chk_1` CHECK ((`a` > 0))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```

A name you chose survives into the error, which is the same argument as everywhere else:

```console runnable
$ mysql learner -e "drop table if exists ck_m2; create table ck_m2 (a int, constraint ck_pos check (a > 0)); insert into ck_m2 values (-1);"
ERROR 3819 (HY000) at line 1: Check constraint 'ck_pos' is violated.
```

MySQL also has `NOT ENFORCED`, which records a check and never evaluates it, and is not what
PostgreSQL means by `NOT VALID`.

## Putting it away

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ck_t, ck_book, ck_col, ck_pair2, ck_both, ck_w, ck_old, ck_big, ck_s, ck_now, ck_rand, ck_dom, ck_child, ck_parent CASCADE"
$ psql -q -c "DROP FUNCTION IF EXISTS ck_watch(int) CASCADE"
$ psql -q -c "DROP DOMAIN IF EXISTS ck_pos CASCADE"
$ psql -tA -c "select count(*) from pg_class where relname like 'ck\_%'"
0
$ psql -tA -c "select count(*) from pg_proc where proname like 'ck\_%'"
0
$ mysql learner -e "drop table if exists ck_m; drop table if exists ck_m2;"
$ rm -f ~/lab/ck.db
```

One expression per rule, evaluated per row version, refusing only on false, blind to every other row
in the database. Everything in this module after this lesson exists because that last clause is a
real limit.

```quiz
id: ck-null-passes
question: "A column has CHECK (price > 0). What happens to an insert with a null price?"
options:
  - text: "It is accepted, because null > 0 is null rather than false, and a check refuses only false"
    correct: true
  - text: "It is refused, because null is not greater than zero"
    correct: false
  - text: "It is accepted and the null is replaced by zero"
    correct: false
  - text: "It depends on whether the constraint was added with NOT VALID"
    correct: false
explain: "SQL comparisons with null give null, which is neither true nor false, and the row is refused only when the expression is false. So almost every check anybody writes has a null sized hole in it. The fix is usually to say NOT NULL on the column as well and let each constraint do one job."
```

```quiz
id: ck-only-false
question: "You want a check that requires both a and b to be present and different. Which expression does that?"
options:
  - text: "num_nulls(a, b) = 0 AND a <> b"
    correct: true
  - text: "a <> b"
    correct: false
  - text: "a IS DISTINCT FROM b"
    correct: false
  - text: "coalesce(a, b) IS NOT NULL AND a <> b"
    correct: false
explain: "a <> b passes whenever either side is null. a IS DISTINCT FROM b refuses two nulls but accepts one null against a value, since a value really is distinct from the absence of one. num_nulls counts the nulls among its arguments and gives a condition that is true or false and never unknown, so the first row of the table and the ten millionth behave the same way."
```

```quiz
id: ck-update-reruns
question: "A table has CHECK (f(a)) and you update only the note column of one row. Is the check evaluated?"
options:
  - text: "Yes. Every update writes a new row version and every check on the table is evaluated for it"
    correct: true
  - text: "No. PostgreSQL skips checks whose columns were not modified"
    correct: false
  - text: "Only if the check was added with NOT VALID"
    correct: false
  - text: "Only on the first update after the constraint is added"
    correct: false
explain: "A function in the expression that raises a notice proves it: the notice appears on an update that never touched the column the check mentions. That is usually free and it is not free when the expression calls something expensive, which is one reason to keep check expressions to operators on the row's own columns."
```

```quiz
id: ck-subquery
question: "Which of these can a CHECK constraint not express?"
options:
  - text: "That the value appears in another table, because subqueries are refused outright"
    correct: true
  - text: "A comparison between two columns of the same row"
    correct: false
  - text: "A condition on a value produced by an immutable function"
    correct: false
  - text: "A list of allowed values with IN"
    correct: false
explain: "The parser answers with cannot use subquery in check constraint and a caret under the select. A check sees one row and nothing else, so this value exists over there is a foreign key, at most one active row is a partial unique index, and the sum of the children matches the parent is a trigger. Needing another row is the signal to reach for a different constraint."
```

```quiz
id: ck-notvalid-nulls
question: "You add a check NOT VALID, clean the rows that made it false, and run VALIDATE CONSTRAINT, which succeeds. What do you now know about the column?"
options:
  - text: "That no row makes the expression false, which still permits nulls in it"
    correct: true
  - text: "That every row satisfies the expression and the column has no nulls"
    correct: false
  - text: "That every row was rewritten so the constraint holds"
    correct: false
  - text: "Nothing, because validation only marks the constraint and does not read the rows"
    correct: false
explain: "Validation scans the table and asks the same question the insert path asks, which is whether the expression is false. A null leaves it unknown, so rows with nulls pass validation and a validated check is never a guarantee that the column is populated. Only NOT NULL says that."
```

```quiz
id: ck-locks
question: "On a large table, what does ADD CONSTRAINT ... CHECK (...) NOT VALID avoid, compared with the plain form?"
options:
  - text: "The table scan. Both forms take AccessExclusiveLock, but the NOT VALID form holds it only long enough to write a catalog row"
    correct: true
  - text: "The exclusive lock. NOT VALID takes a weaker lock and scans the table"
    correct: false
  - text: "Both the lock and the scan. NOT VALID is a catalog only change with no lock at all"
    correct: false
  - text: "Nothing on the table itself; it only changes what the error message says"
    correct: false
explain: "Reading pg_locks inside a transaction shows AccessExclusiveLock for both adds. The difference is duration: the plain add holds it for the whole scan, the NOT VALID add for one row of catalog. VALIDATE CONSTRAINT then does the scan under ShareUpdateExclusiveLock, which ordinary reads and writes pass through."
```

```quiz
id: ck-promoted
question: "You write CREATE TABLE t (a int CHECK (a > b), b int). What does the catalog hold?"
options:
  - text: "One table constraint named t_check, with both column numbers in conkey"
    correct: true
  - text: "One column constraint named t_a_check, on column a only"
    correct: false
  - text: "Two constraints, one per column mentioned"
    correct: false
  - text: "An error, because a column constraint may only mention its own column"
    correct: false
explain: "A check written after a column but mentioning another one is promoted to a table constraint, and the invented name loses the column part, which is the catalog telling you what happened. conkey lists the columns in the order they appear in the expression. Write multi column checks at the end of the column list, with a name."
```

```quiz
id: ck-volatile
question: "Why is CHECK (d <= current_date) a trap, even though it is accepted and refuses tomorrow's dates today?"
options:
  - text: "The constraint is re-evaluated on restore, so a dump loaded later fails on rows that were valid when they were written"
    correct: true
  - text: "It is not actually enforced, because current_date is not immutable"
    correct: false
  - text: "It makes every insert take a snapshot, which is slow"
    correct: false
  - text: "PostgreSQL rewrites it to a literal date at creation time"
    correct: false
explain: "A check is a statement about the row for as long as the row exists, and loading a dump runs every check again. A time dependent expression turns yesterday's valid rows into today's violations, and a restore that stops halfway is a bad day. Volatile expressions such as random() are accepted too and mean nothing at all, since the same row can pass and fail."
```

```mistakes
- mistake: "Writing CHECK (col > 0) and believing the column now holds a positive number"
  fix: "It holds a positive number or nothing. A null makes the comparison unknown and the row is refused only on false. Add NOT NULL when the value is required, and keep the check for the shape of the values that are there."
- mistake: "Using a check to say the value exists in another table"
  fix: "The parser refuses subqueries, and a function that queries another table is worse than refused, because it compiles, passes your test and is not re-evaluated when the other table changes. That rule is a foreign key."
- mistake: "Putting now() or current_date in a check"
  fix: "The expression is evaluated again every time the row is written and again by every restore, so rows that were valid when inserted become violations later and the restore fails partway. Keep time of writing rules in the application, a trigger or a default, and keep checks about the values themselves."
- mistake: "Expecting the violated by some row error to tell you which row"
  fix: "It never does, for either ADD CONSTRAINT or VALIDATE CONSTRAINT. Find them yourself with a select using the negation of the expression before you run the migration, and remember that rows with nulls are not in that result because they were never violations."
- mistake: "Writing a list of allowed values as a check and treating it as settled"
  fix: "Every change to the list is a drop and an add, and the add scans the table under an exclusive lock unless you say NOT VALID. If the list grows, a lookup table with a foreign key turns each new value into one insert. Keep the check for lists that are genuinely fixed, such as the two values of a flag."
- mistake: "Reading information_schema.check_constraints to list your checks"
  fix: "Every not-null constraint is in there too, as a check whose clause is col IS NOT NULL, because the standard defines it that way. Filter on pg_constraint.contype = 'c' when you want the real ones, and remember the expression you read back is the parsed form, so IN comes back as = ANY over an array."
- mistake: "Relying on the error message to name the column that was wrong"
  fix: "It names the constraint. An unnamed check gets table_column_check, and a check over two columns gets table_check with no column at all. Name every constraint after the rule it enforces, and map the name to a human sentence in the application."
- mistake: "Assuming an update that does not touch the column skips the check"
  fix: "Every check on the table runs for every new row version, whatever changed. Usually that costs nothing. It costs something real when the expression calls a function, and it is the reason a check calling anything expensive belongs in a trigger with a condition instead."
- mistake: "Expecting the other engines to agree about names"
  fix: "SQLite quotes the expression for an unnamed check and has no constraint catalog or ADD CONSTRAINT at all. MySQL invents table_chk_1 and has enforced checks only since 8.0.16, with a NOT ENFORCED option that is not NOT VALID. Name the constraint yourself and all three say the same thing."
```

## Practice

```task
id: xc-refuse-and-pass
title: "Refused, accepted, and the row nobody expected"
goal: |
  Work in `/home/learner/lab/constraints/check-constraints/refuse`. The setup has built `xc_item`
  with a `price` column carrying a check named `xc_item_price_positive`.

  Try a negative price, then a null one, then a real one, and write four files:

  1. `plain.txt`: the first line of the error from inserting price -5, and nothing else.
  2. `verbose.txt`: the first line of the same error with verbose messages on, which carries the
     SQLSTATE.
  3. `rows.txt`: one line, `nulls|rows`, after inserting a null price and then 7: how many rows have
     a null price and how many rows there are.
  4. `con.txt`: one line, `conname|contype|definition`, the constraint row from `pg_constraint`.
folder: /home/learner/lab/constraints/check-constraints/refuse
setup: |
  mkdir -p /home/learner/lab/constraints/check-constraints/refuse
  rm -f /home/learner/lab/constraints/check-constraints/refuse/*.txt
  psql -q -c "DROP TABLE IF EXISTS xc_item CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xc_item (id int, price numeric CONSTRAINT xc_item_price_positive CHECK (price > 0))"
hints:
  - "The error goes to standard error, so redirect it into standard output before piping it to head."
  - "Use id 1 for the refused row, 2 for the null one and 3 for the price of 7."
  - "count(*) filter (where price is null) and count(*) in one select give you both numbers on one line."
checks:
  - name: "The negative price was refused"
    run: cd /home/learner/lab/constraints/check-constraints/refuse && test -s plain.txt && cat plain.txt
    expect: 'ERROR:  new row for relation "xc_item" violates check constraint "xc_item_price_positive"'
  - name: "The verbose line carries 23514"
    run: cd /home/learner/lab/constraints/check-constraints/refuse && test -s verbose.txt && cat verbose.txt
    expect: 'ERROR:  23514: new row for relation "xc_item" violates check constraint "xc_item_price_positive"'
  - name: "The null price got in and the good one did too"
    run: cd /home/learner/lab/constraints/check-constraints/refuse && test -s rows.txt && cat rows.txt
    expect: "1|2"
  - name: "The catalog row is a check"
    run: cd /home/learner/lab/constraints/check-constraints/refuse && test -s con.txt && cat con.txt
    expect: "xc_item_price_positive|c|CHECK ((price > (0)::numeric))"
solution: |
  cd /home/learner/lab/constraints/check-constraints/refuse
  psql -c "INSERT INTO xc_item VALUES (1, -5)" 2>&1 | head -1 > plain.txt
  psql -v VERBOSITY=verbose -c "INSERT INTO xc_item VALUES (1, -5)" 2>&1 | head -1 > verbose.txt
  psql -q -c "INSERT INTO xc_item VALUES (2, null)"
  psql -q -c "INSERT INTO xc_item VALUES (3, 7)"
  psql -tA -F '|' -c "select count(*) filter (where price is null), count(*) from xc_item" > rows.txt
  psql -tA -F '|' -c "select conname, contype, pg_get_constraintdef(oid) from pg_constraint where conrelid='xc_item'::regclass" > con.txt
```

```task
id: xc-close-both-doors
title: "Make the check mean what its author thought"
goal: |
  Work in `/home/learner/lab/constraints/check-constraints/pair`. The setup has built `xc_pair` with
  columns `a` and `b` and a constraint `xc_pair_diff` that says they differ.

  Show that the constraint lets a half filled row through, then replace it with one named
  `xc_pair_both` that requires both values to be present and different. Write four files:

  1. `loose.txt`: the command tag from inserting `(1, null)` under the original constraint.
  2. `after.txt`: the first line of the error from inserting `(1, null)` again under the new one.
  3. `rows.txt`: one line, `nulls|rows`, after you have also inserted `(1, 2)`: how many rows have a
     null `b` and how many rows there are.
  4. `con.txt`: one line, `conname|definition`, for the constraint the table ends up with.

  Empty the table before you swap the constraints, or the new one cannot be added.
folder: /home/learner/lab/constraints/check-constraints/pair
setup: |
  mkdir -p /home/learner/lab/constraints/check-constraints/pair
  rm -f /home/learner/lab/constraints/check-constraints/pair/*.txt
  psql -q -c "DROP TABLE IF EXISTS xc_pair CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xc_pair (a int, b int, CONSTRAINT xc_pair_diff CHECK (a <> b))"
hints:
  - "Without -q, psql prints the command tag for a successful insert on standard output."
  - "num_nulls over both columns is the condition with no third truth value in it."
  - "Dropping a constraint and adding one are two ALTER TABLE actions, each with its own statement."
checks:
  - name: "The loose constraint accepted the half filled row"
    run: cd /home/learner/lab/constraints/check-constraints/pair && test -s loose.txt && cat loose.txt
    expect: "INSERT 0 1"
  - name: "The new constraint refuses it"
    run: cd /home/learner/lab/constraints/check-constraints/pair && test -s after.txt && cat after.txt
    expect: 'ERROR:  new row for relation "xc_pair" violates check constraint "xc_pair_both"'
  - name: "Only the complete row is in the table"
    run: cd /home/learner/lab/constraints/check-constraints/pair && test -s rows.txt && cat rows.txt
    expect: "0|1"
  - name: "The definition is the one that counts nulls"
    run: cd /home/learner/lab/constraints/check-constraints/pair && test -s con.txt && cat con.txt
    expect: "xc_pair_both|CHECK (((num_nulls(a, b) = 0) AND (a <> b)))"
solution: |
  cd /home/learner/lab/constraints/check-constraints/pair
  psql -c "INSERT INTO xc_pair VALUES (1, null)" > loose.txt
  psql -q -c "DELETE FROM xc_pair"
  psql -q -c "ALTER TABLE xc_pair DROP CONSTRAINT xc_pair_diff"
  psql -q -c "ALTER TABLE xc_pair ADD CONSTRAINT xc_pair_both CHECK (num_nulls(a, b) = 0 AND a <> b)"
  psql -c "INSERT INTO xc_pair VALUES (1, null)" 2>&1 | head -1 > after.txt
  psql -q -c "INSERT INTO xc_pair VALUES (1, 2)"
  psql -tA -F '|' -c "select count(*) filter (where b is null), count(*) from xc_pair" > rows.txt
  psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid='xc_pair'::regclass" > con.txt
```

```task
id: xc-add-to-a-full-table
title: "Add a check to a table that already breaks it"
goal: |
  Work in `/home/learner/lab/constraints/check-constraints/full`. The setup has built `xc_log` with
  three rows: one good quantity, one negative, one null.

  Get the rule `qty > 0` enforced under the name `xc_log_qty` without ever holding an exclusive lock
  through a scan, and without deleting anything. Write four files:

  1. `refused.txt`: the first line of the error the plain add gives you.
  2. `added.txt`: the command tag from the add that does not read the existing rows.
  3. `blocked.txt`: the first line of the error from inserting a quantity of -9 afterwards.
  4. `done.txt`: one line, `convalidated|nulls`, after you have set the negative quantity to 3 and
     validated the constraint: the constraint's flag and the number of rows whose quantity is null.
folder: /home/learner/lab/constraints/check-constraints/full
setup: |
  mkdir -p /home/learner/lab/constraints/check-constraints/full
  rm -f /home/learner/lab/constraints/check-constraints/full/*.txt
  psql -q -c "DROP TABLE IF EXISTS xc_log CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xc_log (id int, qty int)"
  psql -q -c "INSERT INTO xc_log VALUES (1,5),(2,-3),(3,null)"
hints:
  - "NOT VALID goes at the end of the ADD CONSTRAINT action."
  - "The tag for a successful ALTER TABLE is printed on standard output when you leave -q off."
  - "The null row never blocks validation, so do not touch it."
checks:
  - name: "The plain add was refused by some row"
    run: cd /home/learner/lab/constraints/check-constraints/full && test -s refused.txt && cat refused.txt
    expect: 'ERROR:  check constraint "xc_log_qty" of relation "xc_log" is violated by some row'
  - name: "The second add went through"
    run: cd /home/learner/lab/constraints/check-constraints/full && test -s added.txt && cat added.txt
    expect: "ALTER TABLE"
  - name: "New rows were refused straight away"
    run: cd /home/learner/lab/constraints/check-constraints/full && test -s blocked.txt && cat blocked.txt
    expect: 'ERROR:  new row for relation "xc_log" violates check constraint "xc_log_qty"'
  - name: "Validated, with the null row still there"
    run: cd /home/learner/lab/constraints/check-constraints/full && test -s done.txt && cat done.txt
    expect: "t|1"
solution: |
  cd /home/learner/lab/constraints/check-constraints/full
  psql -c "ALTER TABLE xc_log ADD CONSTRAINT xc_log_qty CHECK (qty > 0)" 2>&1 | head -1 > refused.txt
  psql -c "ALTER TABLE xc_log ADD CONSTRAINT xc_log_qty CHECK (qty > 0) NOT VALID" > added.txt
  psql -c "INSERT INTO xc_log VALUES (4,-9)" 2>&1 | head -1 > blocked.txt
  psql -q -c "UPDATE xc_log SET qty = 3 WHERE qty < 0"
  psql -q -c "ALTER TABLE xc_log VALIDATE CONSTRAINT xc_log_qty"
  psql -tA -F '|' -c "select c.convalidated, (select count(*) from xc_log where qty is null) from pg_constraint c where c.conrelid='xc_log'::regclass" > done.txt
```
