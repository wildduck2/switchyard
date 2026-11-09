---
id: unique-constraints
title: "Unique constraints"
summary: "A constraint that is an index wearing a constraint's name. Why it lets in as many nulls as you send it, how NULLS NOT DISTINCT changes that, what a unique index can do that a unique constraint cannot, and the two statement recipe for adding one to a table nobody can stop writing to."
minutes: 34
objectives:
  - Declare uniqueness on one column and on several, and read the duplicate key error and its SQLSTATE
  - Explain why several nulls are allowed and when to use NULLS NOT DISTINCT instead
  - Find the index behind the constraint, and say which one the catalog treats as the owner
  - Choose between a unique constraint and a unique index, including partial and expression indexes
  - Add uniqueness to a live table without holding an exclusive lock through the build
  - Say what ON CONFLICT needs, why a swap fails, and what a partitioned table demands
sources:
  - title: "PostgreSQL unique constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html
  - title: "PostgreSQL CREATE INDEX"
    url: https://www.postgresql.org/docs/18/sql-createindex.html
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
resources:
  - title: "PostgreSQL pg_index"
    url: https://www.postgresql.org/docs/18/catalog-pg-index.html
    kind: reference
  - title: "PostgreSQL INSERT with ON CONFLICT"
    url: https://www.postgresql.org/docs/18/sql-insert.html
    kind: reference
  - title: "PostgreSQL index uniqueness checks"
    url: https://www.postgresql.org/docs/18/index-unique-checks.html
    kind: reference
---

`NOT NULL` and `CHECK` look at one row at a time. Uniqueness is the first constraint in this module
that has to know about the other rows, and that changes everything about how it is built. There is
no expression to evaluate: there is a structure, a B-tree, with one entry per row, and the server
refuses the insert that would write an entry that is already there.

That structure is an index, and it is a real index that queries use. A unique constraint is the
index plus a row in the constraint catalog that claims it. Almost everything surprising about
uniqueness in PostgreSQL follows from the two being separable. What that index does for reading is
[[indexes]]; what it refuses while writing is this lesson.

## One of each

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS u_t CASCADE"
$ psql -c "CREATE TABLE u_t (id int, email text UNIQUE)"
CREATE TABLE
```

`\d` does not give uniqueness a section of its own. It appears under `Indexes`, because that is what
it is:

```console runnable
$ psql -c "\d u_t"
                Table "public.u_t"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           |          |
 email  | text    |           |          |
Indexes:
    "u_t_email_key" UNIQUE CONSTRAINT, btree (email)

```

The name ends in `_key` rather than `_check`, and the words `UNIQUE CONSTRAINT` matter: an index
that merely happens to be unique prints `UNIQUE` there instead, and the difference is the subject of
two sections below.

One row goes in, and the second one with the same address does not:

```console runnable
$ psql -q -c "INSERT INTO u_t VALUES (1, 'a@example.com')"
$ psql -c "INSERT INTO u_t VALUES (2, 'a@example.com')"
ERROR:  duplicate key value violates unique constraint "u_t_email_key"
DETAIL:  Key (email)=(a@example.com) already exists.
```

The detail line is the most useful of any constraint error: it names the column or columns and prints
the value that collided, so a support ticket about a failed signup contains the address without
anybody opening a query tool. The verbose form has the rest:

```console runnable
$ psql -v VERBOSITY=verbose -c "INSERT INTO u_t VALUES (2, 'a@example.com')" 2>&1 | head -7
ERROR:  23505: duplicate key value violates unique constraint "u_t_email_key"
DETAIL:  Key (email)=(a@example.com) already exists.
SCHEMA NAME:  public
TABLE NAME:  u_t
CONSTRAINT NAME:  u_t_email_key
LOCATION:  _bt_check_unique, nbtinsert.c:666
```

`23505` is the unique violation, and it is the SQLSTATE an application matches to say *that address
is already registered*. The location names the B-tree code, which is the honest answer about who
refused the row.

## As many nulls as you like

```console runnable
$ psql -c "INSERT INTO u_t VALUES (3, null)"
INSERT 0 1
$ psql -c "INSERT INTO u_t VALUES (4, null)"
INSERT 0 1
$ psql -tA -F '|' -c "select count(*) filter (where email is null), count(*) from u_t"
2|3
```

Two null addresses in a column declared unique. This is not a bug and not a PostgreSQL quirk; it is
the standard, and the reason is the same three valued logic that let a null through a check.
Uniqueness is defined by equality, and no null is equal to anything, including another null. Two
rows with no address are not two rows with the same address, so there is nothing to refuse.

Which means a unique column that is also required says so twice:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS u_req CASCADE"
$ psql -c "CREATE TABLE u_req (email text NOT NULL UNIQUE)"
CREATE TABLE
$ psql -tA -F '|' -c "select conname, contype from pg_constraint where conrelid='u_req'::regclass order by contype"
u_req_email_not_null|n
u_req_email_key|u
```

Two rows for two jobs. The one with `contype` `n` refuses the address that is missing, the one with
`contype` `u` refuses the address that is repeated, and neither of them does the other's work.

## The index is the constraint

The catalog has one row for the constraint, and it points at the index:

```console runnable
$ psql -tA -F '|' -c "select conname, contype, conkey, conindid::regclass, pg_get_constraintdef(oid) from pg_constraint where conrelid='u_t'::regclass"
u_t_email_key|u|{2}|u_t_email_key|UNIQUE (email)
```

`contype` is `u` and `conindid` is the index that enforces it, which here has the same name. The
index has a row of its own with the flags that do the work:

```console runnable
$ psql -tA -F '|' -c "select indexrelid::regclass, indisunique, indnullsnotdistinct, indisprimary from pg_index where indrelid='u_t'::regclass"
u_t_email_key|t|f|f
```

`indisunique` is what refuses the duplicate. `indnullsnotdistinct` is the switch this lesson is named
after and it is false by default. `indisprimary` is false because this is not the primary key, which
is the next lesson. Both rows have a dozen more columns, and [[the-catalogs]] reads them all.

The two objects are not independent. Try to remove the index and the constraint defends it:

```console runnable
$ psql -c "DROP INDEX u_t_email_key"
ERROR:  cannot drop index u_t_email_key because constraint u_t_email_key on table u_t requires it
HINT:  You can drop constraint u_t_email_key on table u_t instead.
```

The hint is the right advice: dropping the constraint takes the index with it, which the section on
live tables measures.

## Making two nulls collide

Since PostgreSQL 15 the standard behaviour has a switch, and it reads exactly like what it does:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS u_nd CASCADE"
$ psql -c "CREATE TABLE u_nd (id int, email text UNIQUE NULLS NOT DISTINCT)"
CREATE TABLE
$ psql -c "\d u_nd"
                Table "public.u_nd"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           |          |
 email  | text    |           |          |
Indexes:
    "u_nd_email_key" UNIQUE CONSTRAINT, btree (email) NULLS NOT DISTINCT

```

Now the second null is a duplicate of the first, and the detail line says so in the only way it can:

```console runnable
$ psql -q -c "INSERT INTO u_nd VALUES (1, null)"
$ psql -c "INSERT INTO u_nd VALUES (2, null)"
ERROR:  duplicate key value violates unique constraint "u_nd_email_key"
DETAIL:  Key (email)=(null) already exists.
```

`Key (email)=(null)` is a sentence you only ever see with this option on. The flag and the
definition both record it:

```console runnable
$ psql -tA -F '|' -c "select indexrelid::regclass, indisunique, indnullsnotdistinct from pg_index where indrelid='u_nd'::regclass"
u_nd_email_key|t|t
$ psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid='u_nd'::regclass"
u_nd_email_key|UNIQUE NULLS NOT DISTINCT (email)
```

Use it when the null means *none* and *none* can only happen once: one row per person with no
external identifier, one unarchived draft per author. Do not use it to avoid writing `NOT NULL`,
because it accepts the null row and then refuses every other one, which is a confusing way to say
required.

## Over more than one column

A constraint over two columns is about the pair, and only the whole pair has to be unique:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS u_pair CASCADE"
$ psql -c "CREATE TABLE u_pair (a int, b int, CONSTRAINT u_pair_ab UNIQUE (a, b))"
CREATE TABLE
$ psql -q -c "INSERT INTO u_pair VALUES (1, 1)"
$ psql -c "INSERT INTO u_pair VALUES (1, 1)"
ERROR:  duplicate key value violates unique constraint "u_pair_ab"
DETAIL:  Key (a, b)=(1, 1) already exists.
$ psql -c "INSERT INTO u_pair VALUES (1, 2)"
INSERT 0 1
```

The null rule applies per entry, so one null anywhere in the pair makes the whole entry
incomparable, and a pair with a null in it can repeat forever:

```console runnable
$ psql -c "INSERT INTO u_pair VALUES (1, null)"
INSERT 0 1
$ psql -c "INSERT INTO u_pair VALUES (1, null)"
INSERT 0 1
$ psql -tA -c "select count(*) from u_pair"
4
```

Four rows under a constraint that says the pair is unique, two of them identical as far as a person
reading the table is concerned. `NULLS NOT DISTINCT` fixes that case too, and `NOT NULL` on both
columns fixes it better. The catalog records the columns in the order you wrote them, which is also
the order of the index and therefore which queries it can help:

```console runnable
$ psql -tA -F '|' -c "select conname, conkey, conindid::regclass from pg_constraint where conrelid='u_pair'::regclass"
u_pair_ab|{1,2}|u_pair_ab
```

## Case, accents, and the index that is not a constraint

Uniqueness is the index's idea of equality, which for `text` means the collation's, which means
exactly equal bytes for these purposes. [[localization]] is where collations decide what equal means;
here the effect is that two addresses differing only in case are two addresses:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS u_case CASCADE"
$ psql -c "CREATE TABLE u_case (email text UNIQUE)"
CREATE TABLE
$ psql -q -c "INSERT INTO u_case VALUES ('Ann@example.com')"
$ psql -c "INSERT INTO u_case VALUES ('ann@example.com')"
INSERT 0 1
$ psql -tA -c "select count(*) from u_case"
2
```

Two accounts, one person, one very annoyed support thread. The fix is an index on an expression, and
the first attempt at it tells you what the table has been collecting:

```console runnable
$ psql -c "CREATE UNIQUE INDEX u_case_lower ON u_case (lower(email))"
ERROR:  could not create unique index "u_case_lower"
DETAIL:  Key (lower(email))=(ann@example.com) is duplicated.
```

A different error from the insert one, with `is duplicated` rather than `already exists`, because
this is a build failing rather than a row being refused. Clean up and build it:

```console runnable
$ psql -q -c "DELETE FROM u_case WHERE email <> 'Ann@example.com'"
$ psql -c "CREATE UNIQUE INDEX u_case_lower ON u_case (lower(email))"
CREATE INDEX
$ psql -c "INSERT INTO u_case VALUES ('ANN@EXAMPLE.COM')"
ERROR:  duplicate key value violates unique constraint "u_case_lower"
DETAIL:  Key (lower(email))=(ann@example.com) already exists.
```

The error calls it a unique constraint, which is the error message being loose. The catalog does
not:

```console runnable
$ psql -c "\d u_case"
             Table "public.u_case"
 Column | Type | Collation | Nullable | Default
--------+------+-----------+----------+---------
 email  | text |           |          |
Indexes:
    "u_case_email_key" UNIQUE CONSTRAINT, btree (email)
    "u_case_lower" UNIQUE, btree (lower(email))

```

`UNIQUE CONSTRAINT` for the one declared in the table, plain `UNIQUE` for the one built with
`CREATE INDEX`. And the constraint catalog has only the first:

```console runnable
$ psql -tA -c "select count(*) from pg_constraint where conrelid='u_case'::regclass and contype='u'"
1
```

That is the whole difference, and it is not cosmetic. An expression index or a partial index can
enforce rules a constraint cannot express, and it cannot be the target of a foreign key, cannot be
deferred, and does not appear in the constraint catalog that your migration tool and your
documentation generator read. Declare a constraint when the rule is *this column is a key*; build an
index when the rule is anything else.

## The one active row

The rule *one active row per person* is the most common thing people try to write as a check and
cannot. As a partial unique index it is one line:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS u_one CASCADE"
$ psql -c "CREATE TABLE u_one (id int, person int, active boolean)"
CREATE TABLE
$ psql -c "CREATE UNIQUE INDEX u_one_active ON u_one (person) WHERE active"
CREATE INDEX
```

One active row per person is enforced, and the inactive rows are not in the index at all, so there
can be any number of them:

```console runnable
$ psql -q -c "INSERT INTO u_one VALUES (1, 7, true)"
$ psql -c "INSERT INTO u_one VALUES (2, 7, true)"
ERROR:  duplicate key value violates unique constraint "u_one_active"
DETAIL:  Key (person)=(7) already exists.
$ psql -c "INSERT INTO u_one VALUES (3, 7, false)"
INSERT 0 1
$ psql -c "INSERT INTO u_one VALUES (4, 7, false)"
INSERT 0 1
$ psql -tA -c "select count(*) from u_one"
3
```

This is the shape to reach for whenever a rule is about a subset of the rows, and [[modelling]] has
more of them. It cannot be promoted into a constraint, and the server says why:

```console runnable
$ psql -c "ALTER TABLE u_one ADD CONSTRAINT u_one_c UNIQUE USING INDEX u_one_active"
ERROR:  "u_one_active" is a partial index
LINE 1: ALTER TABLE u_one ADD CONSTRAINT u_one_c UNIQUE USING INDEX ...
                              ^
DETAIL:  Cannot create a primary key or unique constraint using such an index.
```

`\d` shows it as an index with a condition, and nothing claims it:

```console runnable
$ psql -c "\d u_one"
               Table "public.u_one"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           |          |
 person | integer |           |          |
 active | boolean |           |          |
Indexes:
    "u_one_active" UNIQUE, btree (person) WHERE active

```

## Adding one to a live table

A thousand rows is nothing, but the statement that adds uniqueness to them behaves the same way on a
hundred million:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS u_big CASCADE"
$ psql -q -c "CREATE TABLE u_big (a int)"
$ psql -q -c "INSERT INTO u_big SELECT g FROM generate_series(1,1000) g"
```

The index has to be built from every row, and the alter holds its lock for the whole build:

```console runnable
$ printf "BEGIN;\nALTER TABLE u_big ADD CONSTRAINT u_big_a UNIQUE (a);\nselect mode, granted from pg_locks where relation = 'u_big'::regclass and locktype = 'relation' order by mode;\nROLLBACK;\n" | psql -q
        mode         | granted
---------------------+---------
 AccessExclusiveLock | t
 ShareLock           | t
(2 rows)

```

Two locks on one table: `AccessExclusiveLock` from altering it and `ShareLock` from building the
index. `AccessExclusiveLock` conflicts with everything, plain selects included, so for as long as
the build runs nobody reads this table and nobody writes to it. [[locking]] has the full table of
which mode blocks which. On a large table that is an outage,
and the way out is to build the index first, on its own, with a lock that lets writes through. That
form has one hard restriction:

```console runnable
$ printf "BEGIN;\nCREATE UNIQUE INDEX CONCURRENTLY u_big_a_idx ON u_big (a);\nROLLBACK;\n" | psql -q
ERROR:  CREATE INDEX CONCURRENTLY cannot run inside a transaction block
```

It cannot be inside a transaction because it does its work in several passes and commits between
them, which is also why it can fail and leave an invalid index behind. Run it alone:

```console runnable
$ psql -c "CREATE UNIQUE INDEX CONCURRENTLY u_big_a_idx ON u_big (a)"
CREATE INDEX
$ psql -tA -F '|' -c "select indexrelid::regclass, indisunique from pg_index where indrelid='u_big'::regclass"
u_big_a_idx|t
$ psql -tA -c "select count(*) from pg_constraint where conrelid='u_big'::regclass"
0
```

Uniqueness is enforced from this moment, and there is no constraint. The second statement adopts the
index, and announces what it is about to do to its name:

```console runnable
$ psql -c "ALTER TABLE u_big ADD CONSTRAINT u_big_a UNIQUE USING INDEX u_big_a_idx"
NOTICE:  ALTER TABLE / ADD CONSTRAINT USING INDEX will rename index "u_big_a_idx" to "u_big_a"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, contype, conindid::regclass, pg_get_constraintdef(oid) from pg_constraint where conrelid='u_big'::regclass"
u_big_a|u|u_big_a|UNIQUE (a)
```

That alter still takes `AccessExclusiveLock`, but it has nothing to scan, so it holds it for the
length of a catalog update instead of the length of a build. What you end up with is exactly the
constraint the one liner would have made:

```console runnable
$ psql -c "INSERT INTO u_big VALUES (1)"
ERROR:  duplicate key value violates unique constraint "u_big_a"
DETAIL:  Key (a)=(1) already exists.
```

This two statement recipe is the standard way to add uniqueness to a table nobody can stop writing
to, and the same pattern appears again for primary keys and for foreign keys in
[[changing-a-live-schema]]. The relationship runs
the other way too, so dropping the constraint takes the index it adopted:

```console runnable
$ psql -c "ALTER TABLE u_big DROP CONSTRAINT u_big_a"
ALTER TABLE
$ psql -tA -c "select count(*) from pg_index where indrelid='u_big'::regclass"
0
```

## What ON CONFLICT needs

`INSERT ... ON CONFLICT` is how you write insert this unless it is already there, and it needs a
unique constraint or index to aim at. Without one it refuses rather than guess:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS u_noc CASCADE"
$ psql -q -c "CREATE TABLE u_noc (a int, b text)"
$ psql -c "INSERT INTO u_noc VALUES (1,'x') ON CONFLICT (a) DO NOTHING"
ERROR:  there is no unique or exclusion constraint matching the ON CONFLICT specification
```

Give it one, and the three outcomes are all readable in the command tag:

```console runnable
$ psql -q -c "ALTER TABLE u_noc ADD CONSTRAINT u_noc_a UNIQUE (a)"
$ psql -c "INSERT INTO u_noc VALUES (1,'x') ON CONFLICT (a) DO NOTHING"
INSERT 0 1
$ psql -c "INSERT INTO u_noc VALUES (1,'y') ON CONFLICT (a) DO NOTHING"
INSERT 0 0
$ psql -c "INSERT INTO u_noc VALUES (1,'y') ON CONFLICT (a) DO UPDATE SET b = excluded.b"
INSERT 0 1
$ psql -tA -F '|' -c "select a, b from u_noc"
1|y
```

`INSERT 0 1` for the row that went in, `INSERT 0 0` for the collision that was ignored, and
`INSERT 0 1` again for the collision that turned into an update, because the tag counts rows
affected rather than rows inserted. A partial or expression index can be the target too, named by
its expression and its predicate rather than by a constraint name, which is how the one active row
pattern above gets an upsert of its own. The rest of what [[writing-data]] can do with conflicts
builds on the constraint being there.

## The swap that cannot happen yet

Positions, sort orders and every other unique small integer eventually need two rows to trade
values, and the obvious statements do not work:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS u_sw CASCADE"
$ psql -q -c "CREATE TABLE u_sw (id int, n int UNIQUE)"
$ psql -q -c "INSERT INTO u_sw VALUES (1,1),(2,2)"
$ psql -c "UPDATE u_sw SET n = 2 WHERE n = 1"
ERROR:  duplicate key value violates unique constraint "u_sw_n_key"
DETAIL:  Key (n)=(2) already exists.
```

That refusal is fair, because the statement would have left two rows holding 2. This one is harder
to accept:

```console runnable
$ psql -c "UPDATE u_sw SET n = 3 - n"
ERROR:  duplicate key value violates unique constraint "u_sw_n_key"
DETAIL:  Key (n)=(2) already exists.
$ psql -tA -F '|' -c "select id, n from u_sw order by id"
1|1
2|2
```

Every value the statement was going to leave behind is unique, since 1 becomes 2 and 2 becomes 1.
But a unique index is checked as each row is written, and the first row written collides with the
second row as it still is. The table is untouched afterwards, because the failed statement took its
own changes back with it.

There are three ways out. Move one row to a value nobody uses and then move it back, in three
statements. Make the column not unique and enforce the rule somewhere you control. Or declare the
constraint `DEFERRABLE` and ask for the check to happen at the end of the transaction instead of at
each row, which is a lesson of its own later in this module.

## A partitioned table wants the key

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS u_part CASCADE"
$ psql -c "CREATE TABLE u_part (id int, region text, UNIQUE (id)) PARTITION BY LIST (region)"
ERROR:  unique constraint on partitioned table must include all partitioning columns
DETAIL:  UNIQUE constraint on table "u_part" lacks column "region" which is part of the partition key.
$ psql -c "CREATE TABLE u_part (id int, region text, UNIQUE (id, region)) PARTITION BY LIST (region)"
CREATE TABLE
$ psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid='u_part'::regclass"
u_part_id_region_key|UNIQUE (id, region)
```

A partitioned table has one index per partition and no index across all of them, so the only
uniqueness the server can promise is one it can check inside a single partition. Putting the
partition key in the constraint is what guarantees that two rows which would collide are in the same
partition. The consequence for design is blunt and worth knowing before you partition anything: a
table partitioned by month cannot have a unique email address. [[large-tables]] is where the rest of
that trade lives.

## The same job in SQLite

```console runnable
$ rm -f ~/lab/u.db
$ sqlite3 ~/lab/u.db "create table t (a int unique); insert into t values (1); insert into t values (1);"
Error: stepping, UNIQUE constraint failed: t.a (19)
$ sqlite3 ~/lab/u.db "insert into t values (null); insert into t values (null); select count(*), count(a) from t;"
3|1
```

Same rule about nulls, and a message that names the column rather than a constraint, because the
constraint has no name. What it has is an index SQLite made up a name for:

```console runnable
$ sqlite3 ~/lab/u.db "pragma index_list(t);"
0|sqlite_autoindex_t_1|1|u|0
```

The columns are sequence number, name, unique, origin and partial, and the origin `u` means this
index came from a unique clause rather than a `CREATE INDEX`. The pair rule matches PostgreSQL too:

```console runnable
$ sqlite3 ~/lab/u.db "create table p (a int, b int, unique (a, b)); insert into p values (1, null); insert into p values (1, null); select count(*) from p;"
2
$ sqlite3 ~/lab/u.db "select name, sql from sqlite_master where type = 'index';"
sqlite_autoindex_t_1|
sqlite_autoindex_p_1|
```

Both rows have an empty `sql` column, because nobody wrote a statement for them. SQLite has partial
indexes and `ON CONFLICT` as well, plus the older spelling `INSERT OR IGNORE`, but it has no
equivalent of `NULLS NOT DISTINCT`, and no way to add a constraint to an existing table.

## The same job in MySQL

```console runnable
$ mysql learner -e "drop table if exists u_m; create table u_m (a int unique); insert into u_m values (1); insert into u_m values (1);"
ERROR 1062 (23000) at line 1: Duplicate entry '1' for key 'u_m.a'
$ mysql learner -e "insert into u_m values (null), (null); select count(*), count(a) from u_m;"
count(*)	count(a)
3	1
```

1062 is the duplicate entry error, inside SQLSTATE class 23000, which is the same integrity
violation class PostgreSQL numbers 23505 within. The name in the message is `u_m.a`, which is the
table and the index, because MySQL named the index after its column when nobody named it. There is
no separate constraint object to find:

```console runnable
$ mysql learner -e "show create table u_m\G"
*************************** 1. row ***************************
       Table: u_m
Create Table: CREATE TABLE `u_m` (
  `a` int DEFAULT NULL,
  UNIQUE KEY `a` (`a`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```

`UNIQUE KEY` is the whole story: an index with a flag, exactly as in PostgreSQL, but without the
constraint row on top of it. Nulls are always distinct, with no option to change that, and the pair
rule is the same again:

```console runnable
$ mysql learner -e "drop table if exists u_m2; create table u_m2 (a int, b int, unique (a, b)); insert into u_m2 values (1, null), (1, null); select count(*) from u_m2;"
count(*)
2
```

MySQL does enforce uniqueness case insensitively for the default collation, which is the opposite of
the PostgreSQL behaviour this lesson measured, and a real difference to remember when you move a
schema between them. [[other-engines]] keeps the full list of those differences.

## Putting it away

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS u_t, u_req, u_nd, u_pair, u_case, u_one, u_big, u_noc, u_sw, u_part CASCADE"
$ mysql learner -e "drop table if exists u_m; drop table if exists u_m2;"
$ rm -f ~/lab/u.db
$ psql -tA -c "select count(*) from pg_class where relname like 'u\_%'"
0
```

Dropping each table took its indexes with it, named ones included, which is the last thing the
catalog has to say about uniqueness being an index underneath.

```quiz
id: u-many-nulls
question: "A column is declared UNIQUE and two rows are inserted with a null in it. What happens?"
options:
  - text: "Both rows are accepted, because no null is equal to another null, so there is nothing to refuse"
    correct: true
  - text: "The second row is refused, because the column already holds a null"
    correct: false
  - text: "Both rows are accepted and the second null is stored as an empty string"
    correct: false
  - text: "The first row is accepted and the second only inside a transaction"
    correct: false
explain: "Uniqueness is defined through equality, and a comparison with null is never true. Two rows with no value are not two rows with the same value. Since PostgreSQL 15 you can ask for the other behaviour with UNIQUE NULLS NOT DISTINCT, and when the value is genuinely required the honest fix is NOT NULL."
```

```quiz
id: u-nulls-not-distinct
question: "What does UNIQUE NULLS NOT DISTINCT change?"
options:
  - text: "Nulls collide with each other, so the column accepts at most one of them"
    correct: true
  - text: "Nulls are refused altogether, as if the column were NOT NULL"
    correct: false
  - text: "Nulls are stored as a special value that sorts before every other one"
    correct: false
  - text: "Nothing in the data, only the wording of the error the server prints"
    correct: false
explain: "The flag lands on the index as indnullsnotdistinct, and the second null insert gets the duplicate key error with a detail line that reads Key (col)=(null) already exists. Use it where one missing value may happen once and only once. It is not a replacement for NOT NULL, because it accepts the null row and then refuses every other one."
```

```quiz
id: u-constraint-vs-index
question: "Which of these can a unique index do that a unique constraint cannot?"
options:
  - text: "Cover only some of the rows, or an expression computed from the columns"
    correct: true
  - text: "Be the target of a foreign key"
    correct: false
  - text: "Be deferred to the end of a transaction"
    correct: false
  - text: "Appear in information_schema.table_constraints"
    correct: false
explain: "A partial index with a WHERE clause, or an index over lower(email), enforces rules no constraint can express. The price is the three other options, which all need a real constraint row behind the index. Declare a constraint when the rule is that the column is a key, and build an index when the rule is anything else."
```

```quiz
id: u-drop-index
question: "DROP INDEX is run on the index behind a unique constraint. What happens?"
options:
  - text: "It is refused, with a hint to drop the constraint instead"
    correct: true
  - text: "The index goes and the constraint stays behind, enforcing nothing"
    correct: false
  - text: "Both go, because they are the same object"
    correct: false
  - text: "It succeeds and the index is rebuilt on the next insert"
    correct: false
explain: "The constraint depends on the index, so the drop is refused and the hint names the statement that works. Dropping the constraint removes both, and that holds for an index you built yourself and then had adopted with ADD CONSTRAINT USING INDEX."
```

```quiz
id: u-concurrently
question: "Why must CREATE UNIQUE INDEX CONCURRENTLY run outside a transaction block?"
options:
  - text: "It does its work in several passes and commits between them"
    correct: true
  - text: "It takes an exclusive lock that a transaction is not allowed to hold"
    correct: false
  - text: "It writes to the catalog without logging, which a rollback could not undo"
    correct: false
  - text: "It has to run as a superuser, and a transaction cannot change role"
    correct: false
explain: "The concurrent build waits for older transactions to finish between its passes, which is only possible if it commits as it goes, so the server refuses to start one inside a transaction block. That is also why a failed build can leave an invalid index behind, and why adopting the index is a second statement."
```

```quiz
id: u-onconflict
question: "An INSERT with ON CONFLICT (a) DO NOTHING runs on a table with no unique constraint or index on a. What happens?"
options:
  - text: "It is refused, because nothing matches the conflict specification"
    correct: true
  - text: "It inserts the row, since no conflict can be detected"
    correct: false
  - text: "It does nothing, silently"
    correct: false
  - text: "It scans the whole table and compares every row"
    correct: false
explain: "ON CONFLICT needs an arbiter, which means a unique or exclusion constraint or a unique index over exactly those columns, and the server will neither invent one nor fall back to a scan. A partial or expression index can be the arbiter, named through its columns and its predicate rather than by a constraint name."
```

```quiz
id: u-swap
question: "A table has a unique column n holding 1 and 2, and one UPDATE sets n to 3 - n. What happens?"
options:
  - text: "It is refused, because the rows are checked one at a time as they are written"
    correct: true
  - text: "It succeeds, because every value is distinct once the statement ends"
    correct: false
  - text: "It succeeds, but only on a table with fewer than two rows"
    correct: false
  - text: "It is refused, because an UPDATE may not read the column it is setting"
    correct: false
explain: "The index is checked as each row is written, and the first row written collides with the second row as it still is. The statement rolls back and the table is unchanged. Move one row to a spare value and back in separate statements, or declare the constraint DEFERRABLE and defer the check to the end of the transaction."
```

```quiz
id: u-partition
question: "Why must a unique constraint on a partitioned table include every partition key column?"
options:
  - text: "Each partition has its own index and there is none spanning all of them"
    correct: true
  - text: "The partition key is always part of the primary key"
    correct: false
  - text: "Otherwise the planner cannot route a lookup to a single partition"
    correct: false
  - text: "It is a syntax rule with no effect on what gets enforced"
    correct: false
explain: "With no index across the partitions, the server can only promise uniqueness it is able to check inside one of them, and putting the partition key in the constraint is what guarantees two colliding rows land in the same partition. A table partitioned by month therefore cannot have a unique email address."
```

```mistakes
- mistake: "Reading a UNIQUE column as every row here has a different value"
  fix: "It says every row that has a value has a different one. Nulls are never compared, so there can be as many of them as the table has rows. Add NOT NULL when the value is required, or NULLS NOT DISTINCT when the missing value may happen once and only once."
- mistake: "Using NULLS NOT DISTINCT to make a column required"
  fix: "It accepts the first null and refuses every one after it, which is a confusing way to say required and a baffling error for the second person who leaves the field blank. NOT NULL is the constraint for required, and the two are often written together."
- mistake: "Expecting UNIQUE (a, b) to stop two rows holding 1 and nothing"
  fix: "A null anywhere in the pair makes the whole entry incomparable, so pairs containing a null repeat without limit. Put NOT NULL on both columns when the pair is a key, which is what a primary key over two columns does for you."
- mistake: "Assuming a unique email column means one account per address"
  fix: "Uniqueness is the index notion of equality, which for text is exact. Two addresses differing only in case are two different values. Enforce the real rule with a unique index over lower(email), or store the address already folded, and expect the first build to fail if the duplicates are already in there."
- mistake: "Writing a check constraint or a trigger for one active row per person"
  fix: "A check sees one row and cannot know about the others, and a trigger has to take its own locks to be correct under concurrency. A partial unique index on (person) WHERE active is one line and the server enforces it with the same machinery as any other unique index."
- mistake: "Adding uniqueness to a busy table with a single ALTER TABLE"
  fix: "The alter holds AccessExclusiveLock while it builds the index, which blocks reads as well as writes for the length of the scan. Build it with CREATE UNIQUE INDEX CONCURRENTLY first, then adopt it with ADD CONSTRAINT USING INDEX, which only has the catalog to update."
- mistake: "Expecting DROP CONSTRAINT to leave the index behind"
  fix: "It drops the index as well, including one you built separately and then had adopted. If the index has to survive, build a second one first, or drop the constraint and rebuild the index concurrently afterwards."
- mistake: "Pointing ON CONFLICT at a column and expecting it to work"
  fix: "It needs a unique or exclusion constraint or a unique index over exactly that set of columns, and the refusal reads there is no unique or exclusion constraint matching the ON CONFLICT specification. Add the constraint, or name the columns the index really has, with its predicate when the index is partial."
- mistake: "Swapping two unique values in one UPDATE"
  fix: "The check happens as each row is written, not when the statement ends, so the first row written collides with the row it is trading with. Use a spare value and three statements, or a DEFERRABLE constraint that you defer for the transaction."
- mistake: "Partitioning a table that needs a unique email address"
  fix: "A unique constraint on a partitioned table has to contain every partition key column, so uniqueness across partitions is not something the server can offer at all. Decide what has to be unique before choosing a partition key, not after the table is already split."
```

## Practice

```task
id: xu-one-email-each
title: "One address each, and as many blanks as you like"
goal: |
  Work in `/home/learner/lab/constraints/unique-constraints/email`. The setup has built an empty
  `xu_user` table with `id` and `email` columns and no constraints at all.

  Add a named unique constraint, then find out what it refuses and what it lets through, and write
  four files:

  1. `err.txt`: the first two lines of the error from inserting an address that is already there.
  2. `rows.txt`: one line, `nulls|rows`, after inserting two rows with a null address: how many rows
     have no address and how many rows there are.
  3. `con.txt`: one line, `conname|contype|definition|index`, the constraint row from
     `pg_constraint` with the index it points at.
  4. `drop.txt`: the first two lines of what happens when you try to drop that index by name.
folder: /home/learner/lab/constraints/unique-constraints/email
setup: |
  mkdir -p /home/learner/lab/constraints/unique-constraints/email
  rm -f /home/learner/lab/constraints/unique-constraints/email/*.txt
  psql -q -c "DROP TABLE IF EXISTS xu_user CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xu_user (id int, email text)"
hints:
  - "Name the constraint xu_user_email_unique, and the index it creates gets the same name."
  - "Insert id 1 with a@example.com, then id 2 with the same address for the error."
  - "conindid cast to regclass prints the index name rather than its number."
checks:
  - name: "The repeated address was refused"
    run: cd /home/learner/lab/constraints/unique-constraints/email && test -s err.txt && cat err.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xu_user_email_unique"
      DETAIL:  Key (email)=(a@example.com) already exists.
  - name: "Both blanks got in"
    run: cd /home/learner/lab/constraints/unique-constraints/email && test -s rows.txt && cat rows.txt
    expect: "2|3"
  - name: "The catalog row points at its index"
    run: cd /home/learner/lab/constraints/unique-constraints/email && test -s con.txt && cat con.txt
    expect: "xu_user_email_unique|u|UNIQUE (email)|xu_user_email_unique"
  - name: "The constraint defends its index"
    run: cd /home/learner/lab/constraints/unique-constraints/email && test -s drop.txt && cat drop.txt
    expect: |
      ERROR:  cannot drop index xu_user_email_unique because constraint xu_user_email_unique on table xu_user requires it
      HINT:  You can drop constraint xu_user_email_unique on table xu_user instead.
solution: |
  cd /home/learner/lab/constraints/unique-constraints/email
  psql -q -c "ALTER TABLE xu_user ADD CONSTRAINT xu_user_email_unique UNIQUE (email)"
  psql -q -c "INSERT INTO xu_user VALUES (1, 'a@example.com')"
  psql -c "INSERT INTO xu_user VALUES (2, 'a@example.com')" 2>&1 | head -2 > err.txt
  psql -q -c "INSERT INTO xu_user VALUES (3, null)"
  psql -q -c "INSERT INTO xu_user VALUES (4, null)"
  psql -tA -F '|' -c "select count(*) filter (where email is null), count(*) from xu_user" > rows.txt
  psql -tA -F '|' -c "select conname, contype, pg_get_constraintdef(oid), conindid::regclass from pg_constraint where conrelid='xu_user'::regclass" > con.txt
  psql -c "DROP INDEX xu_user_email_unique" 2>&1 | head -2 > drop.txt
```

```task
id: xu-nulls-collide
title: "The same column, two opinions about nothing"
goal: |
  Work in `/home/learner/lab/constraints/unique-constraints/collide`. Build two tables with the same
  shape, `id int` and `code text`, and give each a named unique constraint on `code`.

  - `xu_plain` gets a constraint named `xu_plain_code`, written the ordinary way.
  - `xu_strict` gets a constraint named `xu_strict_code`, written so that two nulls collide.

  Insert two rows with a null code into each and write four files:

  1. `plain.txt`: how many rows `xu_plain` ended up with.
  2. `strict.txt`: the first two lines of the error from the second insert into `xu_strict`.
  3. `defs.txt`: two lines, `table|definition`, from `pg_constraint` for both tables, ordered by
     table name.
  4. `flags.txt`: two lines, `index|indnullsnotdistinct`, from `pg_index` for both tables, ordered
     by index name.
folder: /home/learner/lab/constraints/unique-constraints/collide
setup: |
  mkdir -p /home/learner/lab/constraints/unique-constraints/collide
  rm -f /home/learner/lab/constraints/unique-constraints/collide/*.txt
  psql -q -c "DROP TABLE IF EXISTS xu_plain CASCADE" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xu_strict CASCADE" 2>/dev/null
hints:
  - "The words go between UNIQUE and the column list, so the clause reads UNIQUE NULLS NOT DISTINCT (code)."
  - "conrelid cast to regclass prints the table name, and the definition comes from pg_get_constraintdef."
  - "An IN list over both regclass values gets you one query for the pair, with order by 1 for the ordering."
checks:
  - name: "The plain table took both blanks"
    run: cd /home/learner/lab/constraints/unique-constraints/collide && test -s plain.txt && cat plain.txt
    expect: "2"
  - name: "The strict table refused the second one"
    run: cd /home/learner/lab/constraints/unique-constraints/collide && test -s strict.txt && cat strict.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xu_strict_code"
      DETAIL:  Key (code)=(null) already exists.
  - name: "The two definitions differ by three words"
    run: cd /home/learner/lab/constraints/unique-constraints/collide && test -s defs.txt && cat defs.txt
    expect: |
      xu_plain|UNIQUE (code)
      xu_strict|UNIQUE NULLS NOT DISTINCT (code)
  - name: "The flag is on the index"
    run: cd /home/learner/lab/constraints/unique-constraints/collide && test -s flags.txt && cat flags.txt
    expect: |
      xu_plain_code|f
      xu_strict_code|t
solution: |
  cd /home/learner/lab/constraints/unique-constraints/collide
  psql -q -c "CREATE TABLE xu_plain (id int, code text, CONSTRAINT xu_plain_code UNIQUE (code))"
  psql -q -c "CREATE TABLE xu_strict (id int, code text, CONSTRAINT xu_strict_code UNIQUE NULLS NOT DISTINCT (code))"
  psql -q -c "INSERT INTO xu_plain VALUES (1, null)"
  psql -q -c "INSERT INTO xu_plain VALUES (2, null)"
  psql -tA -c "select count(*) from xu_plain" > plain.txt
  psql -q -c "INSERT INTO xu_strict VALUES (1, null)"
  psql -c "INSERT INTO xu_strict VALUES (2, null)" 2>&1 | head -2 > strict.txt
  psql -tA -F '|' -c "select conrelid::regclass, pg_get_constraintdef(oid) from pg_constraint where conrelid in ('xu_plain'::regclass, 'xu_strict'::regclass) order by 1" > defs.txt
  psql -tA -F '|' -c "select indexrelid::regclass, indnullsnotdistinct from pg_index where indrelid in ('xu_plain'::regclass, 'xu_strict'::regclass) order by 1" > flags.txt
```

```task
id: xu-one-active-row
title: "One shift at a time"
goal: |
  Work in `/home/learner/lab/constraints/unique-constraints/shift`. The setup has built `xu_shift`
  with `id int`, `person int` and `active boolean`, and nothing enforced.

  Enforce one active row per person with a partial unique index named `xu_shift_active`, prove it
  both ways, then try to turn it into a constraint, and write four files:

  1. `refused.txt`: the first two lines of the error from a second active row for person 7.
  2. `rows.txt`: how many rows the table holds once you have also added two inactive rows for
     person 7.
  3. `promote.txt`: the first line of the error from trying to adopt the index as a constraint
     named `xu_shift_c`.
  4. `def.txt`: the index definition as `pg_indexes` reports it.
folder: /home/learner/lab/constraints/unique-constraints/shift
setup: |
  mkdir -p /home/learner/lab/constraints/unique-constraints/shift
  rm -f /home/learner/lab/constraints/unique-constraints/shift/*.txt
  psql -q -c "DROP TABLE IF EXISTS xu_shift CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xu_shift (id int, person int, active boolean)"
hints:
  - "The predicate goes at the end, so the statement reads CREATE UNIQUE INDEX name ON table (person) WHERE active."
  - "Use ids 1 and 2 for the two active rows and 3 and 4 for the inactive ones."
  - "ALTER TABLE xu_shift ADD CONSTRAINT xu_shift_c UNIQUE USING INDEX xu_shift_active is the adoption that fails."
checks:
  - name: "The second active row was refused"
    run: cd /home/learner/lab/constraints/unique-constraints/shift && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xu_shift_active"
      DETAIL:  Key (person)=(7) already exists.
  - name: "The inactive rows were not in the index"
    run: cd /home/learner/lab/constraints/unique-constraints/shift && test -s rows.txt && cat rows.txt
    expect: "3"
  - name: "A partial index cannot become a constraint"
    run: cd /home/learner/lab/constraints/unique-constraints/shift && test -s promote.txt && cat promote.txt
    expect: 'ERROR:  "xu_shift_active" is a partial index'
  - name: "The definition carries the predicate"
    run: cd /home/learner/lab/constraints/unique-constraints/shift && test -s def.txt && cat def.txt
    expect: "CREATE UNIQUE INDEX xu_shift_active ON public.xu_shift USING btree (person) WHERE active"
solution: |
  cd /home/learner/lab/constraints/unique-constraints/shift
  psql -q -c "CREATE UNIQUE INDEX xu_shift_active ON xu_shift (person) WHERE active"
  psql -q -c "INSERT INTO xu_shift VALUES (1, 7, true)"
  psql -c "INSERT INTO xu_shift VALUES (2, 7, true)" 2>&1 | head -2 > refused.txt
  psql -q -c "INSERT INTO xu_shift VALUES (3, 7, false)"
  psql -q -c "INSERT INTO xu_shift VALUES (4, 7, false)"
  psql -tA -c "select count(*) from xu_shift" > rows.txt
  psql -c "ALTER TABLE xu_shift ADD CONSTRAINT xu_shift_c UNIQUE USING INDEX xu_shift_active" 2>&1 | head -1 > promote.txt
  psql -tA -c "select indexdef from pg_indexes where tablename = 'xu_shift'" > def.txt
```
