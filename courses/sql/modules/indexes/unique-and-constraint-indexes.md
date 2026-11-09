---
id: unique-and-constraint-indexes
title: "Unique indexes and constraints"
summary: "A unique constraint is a rule and a unique index is a structure, and in PostgreSQL the rule is enforced by the structure. This lesson separates the two, shows what each can do that the other cannot, and builds a unique index without locking the table before attaching a constraint to it."
minutes: 50
objectives:
  - Find the index a unique constraint created and the constraint row an index does not create
  - State what a constraint buys over a plain unique index and what it does not
  - Predict how many empty values a unique column accepts, and change that
  - Use a deferrable constraint to make a swap possible, and name what it costs
  - Build a unique index concurrently and attach a constraint to it
  - Name the three kinds of index that cannot back a constraint
sources:
  - title: "PostgreSQL unique constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html#DDL-CONSTRAINTS-UNIQUE-CONSTRAINTS
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
resources:
  - kind: reference
    title: "PostgreSQL CREATE INDEX CONCURRENTLY"
    url: https://www.postgresql.org/docs/18/sql-createindex.html#SQL-CREATEINDEX-CONCURRENTLY
  - kind: reference
    title: "MySQL CREATE INDEX"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-index.html
  - kind: reference
    title: "SQLite CREATE TABLE constraints"
    url: https://www.sqlite.org/lang_createtable.html#unique_constraints
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A unique constraint is something you declare about the data. A unique index is something the server builds. In PostgreSQL the first is implemented by the second, and most of the confusion in this area comes from people knowing that sentence without knowing where the two part company.

They part company in both directions. There are things a constraint can do that an index cannot, and things an index can do that a constraint cannot, and the catalog keeps two separate records whose relationship is worth being able to read.

```console runnable
$ psql -q -c "drop table if exists ui_c2 cascade" -c "drop table if exists ui_c cascade" -c "drop table if exists ui_t cascade" -c "create table ui_t (id bigserial primary key, email text not null, tenant_id int not null, code text, created_at timestamptz not null default now(), constraint ui_t_email_key unique (email))" -c "insert into ui_t (email, tenant_id, code) select 'user' || g || '@example.test', (g % 100) + 1, 'c' || g from generate_series(1, 200000) g" -c "analyze ui_t" && psql -tA -F'|' -c "select count(*), min(email), max(tenant_id) from ui_t" && psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('ui_t')), pg_size_pretty(pg_indexes_size('ui_t'))"
200000|user100000@example.test|100
16 MB|18 MB
```

Two hundred thousand rows, a unique constraint on the email declared in the table definition, and eighteen megabytes of indexes on a table nobody has indexed.

## What the constraint created

```console runnable
$ psql -tA -F'|' -c "select conname, contype, conindid::regclass from pg_constraint where conrelid = 'ui_t'::regclass order by conname" && psql -tA -F'|' -c "select indexrelid::regclass, indisunique, indisprimary from pg_index where indrelid = 'ui_t'::regclass order by 1" && psql -tA -c "select indexdef from pg_indexes where tablename = 'ui_t' order by indexname"
ui_t_created_at_not_null|n|-
ui_t_email_key|u|ui_t_email_key
ui_t_email_not_null|n|-
ui_t_id_not_null|n|-
ui_t_pkey|p|ui_t_pkey
ui_t_tenant_id_not_null|n|-
ui_t_pkey|t|t
ui_t_email_key|t|f
CREATE UNIQUE INDEX ui_t_email_key ON public.ui_t USING btree (email)
CREATE UNIQUE INDEX ui_t_pkey ON public.ui_t USING btree (id)
```

Three things to read here. The constraint catalog has a row of type `u` for the unique constraint, and its index column names an index. The index catalog has a row for that index with its unique flag set. And the stored definition is an ordinary `CREATE UNIQUE INDEX` statement, with nothing in it to say a constraint is involved.

The other four constraint rows are not-null constraints. PostgreSQL 18 records those in the same catalog, which is new and surprises people who learned the catalog on an older version; the dash in the last column means they have no index behind them.

So declaring the constraint built an index, and the index is where the rule actually lives. Every insert consults that index, finds the key or does not, and the error you get is produced by the index code.

## An index that is only an index

```console runnable
$ psql -q -c "create unique index ui_code on ui_t (code)" && psql -tA -F'|' -c "select count(*) from pg_constraint where conrelid = 'ui_t'::regclass and contype = 'u'" && psql -tA -F'|' -c "select indexrelid::regclass, indisunique, (select count(*) from pg_constraint c where c.conindid = i.indexrelid) from pg_index i where indrelid = 'ui_t'::regclass order by 1" && psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('ui_t_email_key')), pg_size_pretty(pg_relation_size('ui_code'))"
1
ui_t_pkey|t|1
ui_t_email_key|t|1
ui_code|t|0
14 MB|4408 kB
```

A unique index created directly adds no constraint row. The count of unique constraints is still one, and the catalog says the new index is unique and is referred to by nothing.

The second thing in that output is a reminder from [[physical-storage]] that entry width is what index size is made of: the index on the email is fourteen megabytes and the one on the short code is four, for the same number of rows.

```console runnable
$ psql -c "insert into ui_t (email, tenant_id, code) values ('user7@example.test', 1, 'zz')" ; psql -c "insert into ui_t (email, tenant_id, code) values ('zz@example.test', 1, 'c7')"
ERROR:  duplicate key value violates unique constraint "ui_t_email_key"
DETAIL:  Key (email)=(user7@example.test) already exists.
ERROR:  duplicate key value violates unique constraint "ui_code"
DETAIL:  Key (code)=(c7) already exists.
```

Both reject a duplicate, and both messages say the same thing: duplicate key value violates unique constraint, followed by a name. The name in the second message is the name of an index. There is no constraint called `ui_code` and the server says constraint anyway, which is the single most effective source of confusion in this part of PostgreSQL. Read it as the thing that was violated, not as a catalog object.

## What a plain index can still do

```console runnable
$ psql -c "create table ui_c (id int primary key, code text references ui_t (code))" ; psql -q -c "create table ui_c2 (id int primary key, email text references ui_t (email))" && psql -tA -F'|' -c "select conname, contype, confrelid::regclass from pg_constraint where conrelid = 'ui_c2'::regclass and contype = 'f'"
CREATE TABLE
ui_c2_email_fkey|f|ui_t
```

A foreign key against a column with nothing but a unique index on it is accepted.

This is worth stating plainly because the opposite is widely believed. A foreign key needs the referenced columns to be provably unique, and PostgreSQL takes a unique index as that proof. It does not require the constraint. The restriction that does exist is narrower: the index has to be a plain unique index on columns, not partial, and not deferrable.

## What a constraint buys

```console runnable
$ psql -c "drop index ui_t_email_key" ; psql -c "drop index ui_code" ; psql -q -c "alter table ui_c drop constraint ui_c_code_fkey" -c "drop index ui_code" && psql -tA -c "select count(*) from pg_index where indrelid = 'ui_t'::regclass" && psql -q -c "create unique index ui_code on ui_t (code)" && psql -tA -c "select count(*) from pg_index where indrelid = 'ui_t'::regclass"
ERROR:  cannot drop index ui_t_email_key because constraint ui_t_email_key on table ui_t requires it
HINT:  You can drop constraint ui_t_email_key on table ui_t instead.
ERROR:  cannot drop index ui_code because other objects depend on it
DETAIL:  constraint ui_c_code_fkey on table ui_c depends on index ui_code
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
2
3
```

Three attempts in one command. The index behind the constraint cannot be dropped, and the hint tells you to drop the constraint instead. The plain unique index cannot be dropped either, but for a different reason: the foreign key created a dependency on it. Remove the dependency and the index drops like any other index, leaving two, and it can be created again, leaving three.

That first refusal is the real difference. A constraint is a declaration that survives the structure implementing it: nobody can drop the index out from under a rule the table declares. A plain unique index is an ordinary object that anybody with the privilege can drop, and the uniqueness is gone with it and nothing records that it was ever intended.

The practical rule is short. If the uniqueness is part of what the table means, declare a constraint. If it exists to make one query fast and happens to be unique, an index is enough.

## The empty values

```console runnable
$ psql -q -c "drop table if exists ui_n" -c "drop table if exists ui_m" -c "create table ui_n (id int, code text, constraint ui_n_code_key unique (code))" -c "insert into ui_n values (1, null), (2, null), (3, 'a')" && psql -tA -F'|' -c "select count(*), count(code) from ui_n" && psql -q -c "create table ui_m (id int, code text, constraint ui_m_code_key unique nulls not distinct (code))" -c "insert into ui_m values (1, null)" ; psql -c "insert into ui_m values (2, null)"
3|1
ERROR:  duplicate key value violates unique constraint "ui_m_code_key"
DETAIL:  Key (code)=(null) already exists.
```

Three rows, one value, and no complaint. A unique constraint in the standard treats two empty values as different from each other, so a column that is unique and nullable accepts any number of empty rows. This is correct, is what the standard says, and is not what most people writing the column had in mind.

The second table changes it. `NULLS NOT DISTINCT` on a unique constraint makes the empty values compare equal to each other, so a second one is rejected and the error names the empty value as the key. It arrived in PostgreSQL 15; before that the way to get this behaviour was a partial index for the empty case or a check constraint.

## Deferring the check

```console runnable
$ psql -q -c "drop table if exists ui_p" -c "create table ui_p (id int primary key, pos int not null, constraint ui_p_pos_key unique (pos))" -c "insert into ui_p values (1, 1), (2, 2), (3, 3)" ; psql -c "update ui_p set pos = pos + 1" ; psql -q -c "alter table ui_p drop constraint ui_p_pos_key" -c "alter table ui_p add constraint ui_p_pos_key unique (pos) deferrable initially deferred" -c "update ui_p set pos = pos + 1" && psql -tA -F'|' -c "select id, pos from ui_p order by id"
ERROR:  duplicate key value violates unique constraint "ui_p_pos_key"
DETAIL:  Key (pos)=(2) already exists.
1|2
2|3
3|4
```

Three rows numbered one to three, and a statement that adds one to every position. It fails, because the row that becomes 2 is checked while a row already holding 2 is still there. There is no order of rows that avoids this and no way to write the statement that does.

The same statement against a deferrable constraint succeeds. A deferrable constraint declared initially deferred is checked once, at the end of the transaction, where the final state is unique and nothing is wrong. [[transactions]] has the general machinery; this is the case that makes people go looking for it.

```console runnable
$ psql -c "insert into ui_p values (4, 2) on conflict (pos) do nothing" ; psql -tA -F'|' -c "select conname, condeferrable, condeferred from pg_constraint where conrelid = 'ui_p'::regclass order by conname"
ERROR:  ON CONFLICT does not support deferrable unique constraints/exclusion constraints as arbiters
ui_p_id_not_null|f|f
ui_p_pkey|f|f
ui_p_pos_key|t|t
ui_p_pos_not_null|f|f
```

And this is what it costs. `ON CONFLICT` needs to know which constraint it is resolving against before the statement runs, and a deferrable constraint is not checked at that point, so it cannot be the arbiter. A table whose unique constraint is deferrable cannot use the upsert that every application reaches for.

The catalog records both flags separately: deferrable means it may be deferred, deferred means it is by default. A constraint that is deferrable but not initially deferred behaves like an ordinary one until a transaction says `SET CONSTRAINTS ... DEFERRED`, and still cannot be an `ON CONFLICT` arbiter.

## Building one without locking the table

```console runnable
$ psql -q -c "create unique index concurrently ui_tc on ui_t (tenant_id, code)" && psql -tA -F'|' -c "select indexrelid::regclass, indisunique, indisvalid, (select count(*) from pg_constraint c where c.conindid = i.indexrelid) from pg_index i where indexrelid = 'ui_tc'::regclass" && psql -c "alter table ui_t add constraint ui_tc unique using index ui_tc" && psql -tA -F'|' -c "select conname, contype, conindid::regclass from pg_constraint where conrelid = 'ui_t'::regclass order by conname"
ui_tc|t|t|0
ALTER TABLE
ui_t_created_at_not_null|n|-
ui_t_email_key|u|ui_t_email_key
ui_t_email_not_null|n|-
ui_t_id_not_null|n|-
ui_t_pkey|p|ui_t_pkey
ui_t_tenant_id_not_null|n|-
ui_tc|u|ui_tc
```

Here is the technique the lesson is for. `CREATE UNIQUE INDEX CONCURRENTLY` builds the index without blocking writes, which [[changing-a-live-schema]] covers in general and the last lesson of this module covers in detail. The index that comes out is valid and unique and has no constraint attached, which the catalog confirms.

Then one `ALTER TABLE` turns it into a constraint, reusing the index rather than building another one. The constraint catalog now has a row pointing at the index that already exists.

This matters because the plain form, `ALTER TABLE ... ADD CONSTRAINT ... UNIQUE (col)`, builds its index while holding a lock that blocks every write to the table for the whole build. On a large table that is an outage. The two-step version does the slow part concurrently and the catalog change in a moment.

```console runnable
$ psql -q -c "create unique index ui_part on ui_t (code) where code is not null" -c "create index ui_plain on ui_t (tenant_id)" ; psql -c "alter table ui_t add constraint ui_part unique using index ui_part" ; psql -c "alter table ui_t add constraint ui_plain unique using index ui_plain"
ERROR:  "ui_part" is a partial index
LINE 1: alter table ui_t add constraint ui_part unique using index u...
                             ^
DETAIL:  Cannot create a primary key or unique constraint using such an index.
ERROR:  "ui_plain" is not a unique index
LINE 1: alter table ui_t add constraint ui_plain unique using index ...
                             ^
DETAIL:  Cannot create a primary key or unique constraint using such an index.
```

Not every index qualifies. A partial index cannot back a constraint, because a constraint is a statement about every row and a partial index knows about some of them. A non-unique index cannot, for the obvious reason. An expression index cannot either, with a message in the same shape, which is why the uniqueness over a normalised value from the expression lesson had to stay an index.

```console runnable
$ psql -q -c "drop table if exists ui_k" -c "create table ui_k (id bigint not null, v text)" -c "insert into ui_k select g, 'v' || g from generate_series(1, 1000) g" -c "create unique index concurrently ui_k_pk on ui_k (id)" && psql -c "alter table ui_k add constraint ui_k_pk primary key using index ui_k_pk" && psql -tA -F'|' -c "select conname, contype, conindid::regclass from pg_constraint where conrelid = 'ui_k'::regclass" && psql -tA -F'|' -c "select indexrelid::regclass, indisprimary, indisunique from pg_index where indrelid = 'ui_k'::regclass"
ALTER TABLE
ui_k_id_not_null|n|-
ui_k_pk|p|ui_k_pk
ui_k_pk|t|t
```

The same two steps make a primary key, with the usual extra condition that the columns be not null. The catalog shows the constraint type as `p` and the index as the primary one.

## What is on the table now

```console runnable
$ psql -tA -F'|' -c "select indexrelid::regclass, pg_size_pretty(pg_relation_size(indexrelid)), indisunique, (select count(*) from pg_constraint c where c.conindid = i.indexrelid) from pg_index i where indrelid = 'ui_t'::regclass order by 1" && psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('ui_t')), pg_size_pretty(pg_indexes_size('ui_t'))"
ui_t_pkey|4408 kB|t|1
ui_t_email_key|14 MB|t|2
ui_code|4408 kB|t|0
ui_tc|6184 kB|t|1
ui_part|4408 kB|t|0
ui_plain|1440 kB|f|0
16 MB|34 MB
```

Six indexes, and the column on the right is the one to read: it counts the constraints that point at each index. The email index is required by two of them, the unique constraint and the foreign key from the other table. Two of the six are required by nothing and can be dropped by anybody.

## MySQL

```console runnable
$ mysql learner -N -B -e "drop table if exists ui_m2; create table ui_m2 (id bigint auto_increment primary key, email varchar(190) not null, code varchar(50), unique key ui_m2_email (email)) engine = innodb; insert into ui_m2 (email, code) with recursive s(n) as (select 1 union all select n + 1 from s where n < 1000) select concat('user', n, '@example.test'), concat('c', n) from s; create unique index ui_m2_code on ui_m2 (code)" && mysql learner -B -e "show index from ui_m2" | cut -f2,3,5 && mysql learner -B -e "select constraint_name, constraint_type from information_schema.table_constraints where table_schema = 'learner' and table_name = 'ui_m2' order by constraint_name"
Non_unique	Key_name	Column_name
0	PRIMARY	id
0	ui_m2_email	email
0	ui_m2_code	code
CONSTRAINT_NAME	CONSTRAINT_TYPE
PRIMARY	PRIMARY KEY
ui_m2_code	UNIQUE
ui_m2_email	UNIQUE
```

The two things MySQL tells you are both here. The index listing marks every one of these as not non-unique, which is its double negative for unique, and the constraint catalog lists both as `UNIQUE`.

That second listing is produced from the indexes. MySQL has no separate constraint object for uniqueness at all: `ADD CONSTRAINT ... UNIQUE` and `CREATE UNIQUE INDEX` build exactly the same thing, the name you give the constraint becomes the name of the index, and the information schema reads the indexes back and reports them as constraints.

```console runnable
$ mysql learner -N -B -e "insert into ui_m2 (email, code) values ('user7@example.test', 'zz')" ; mysql learner -N -B -e "insert into ui_m2 (email, code) values ('a@example.test', null), ('b@example.test', null)" && mysql learner -N -B -e "select count(*), count(code) from ui_m2"
ERROR 1062 (23000) at line 1: Duplicate entry 'user7@example.test' for key 'ui_m2.ui_m2_email'
1002	1000
```

Enforcement is the same, the error names the index as `table.index`, and empty values are distinct from each other here too. MySQL has no `NULLS NOT DISTINCT`; the way to get it is a generated column, which is where the partial index lesson also ended up.

```console runnable
$ mysql learner -N -B -e "alter table ui_m2 drop index ui_m2_email" && mysql learner -B -e "select constraint_name, constraint_type from information_schema.table_constraints where table_schema = 'learner' and table_name = 'ui_m2' order by constraint_name" ; mysql learner -N -B -e "alter table ui_m2 add constraint ui_m2_email unique (email) deferrable initially deferred" ; mysql learner -N -B -e "alter table ui_m2 add constraint ui_m2_email unique (email)" && mysql learner -B -e "show index from ui_m2" | cut -f2,3,5
CONSTRAINT_NAME	CONSTRAINT_TYPE
PRIMARY	PRIMARY KEY
ui_m2_code	UNIQUE
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'deferrable initially deferred' at line 1
Non_unique	Key_name	Column_name
0	PRIMARY	id
0	ui_m2_email	email
0	ui_m2_code	code
```

And the consequence of there being no constraint object: dropping the index removes the constraint, with none of the protest PostgreSQL made. The constraint listing loses the row because the row was only ever a view of the index.

The clause that does not exist is `DEFERRABLE`. MySQL checks unique constraints as each row is written and has no way to defer them, so the rotate in the PostgreSQL section has to be done by moving one row out of the way first.

## SQLite

```console runnable
$ mkdir -p /home/learner/lab/ui-lab && cd /home/learner/lab/ui-lab && rm -f us.db && sqlite3 us.db "create table us_t (id integer primary key, email text not null unique, code text)" "insert into us_t (email, code) values ('a@example.test', 'c1'), ('b@example.test', 'c2')" "create unique index us_code on us_t (code)" && sqlite3 us.db "pragma index_list(us_t)" && sqlite3 us.db "select type, name, tbl_name from sqlite_master where tbl_name = 'us_t' order by name"
0|us_code|1|c|0
1|sqlite_autoindex_us_t_1|1|u|0
index|sqlite_autoindex_us_t_1|us_t
index|us_code|us_t
table|us_t|us_t
```

SQLite is the clearest of the three about where an index came from. The index list has an origin column: `u` means the index was created to enforce a `UNIQUE` clause in the table definition, `c` means a `CREATE INDEX` statement made it, and `pk` would mean a primary key. The automatic one gets a generated name that identifies it as such, and both appear in the schema table as ordinary indexes.

```console runnable
$ cd /home/learner/lab/ui-lab && sqlite3 us.db "insert into us_t values (3, 'a@example.test', 'c3')" ; sqlite3 us.db "insert into us_t (email, code) values ('c@example.test', null), ('d@example.test', null)" && sqlite3 us.db "select count(*), count(code) from us_t" ; sqlite3 us.db "drop index sqlite_autoindex_us_t_1" ; sqlite3 us.db "create table us_d (id integer primary key, pos int, constraint us_d_pos unique (pos) deferrable initially deferred)"
Error: stepping, UNIQUE constraint failed: us_t.email (19)
4|2
Error: in prepare, index associated with UNIQUE or PRIMARY KEY constraint cannot be dropped
Error: in prepare, near "deferrable": syntax error
  ry key, pos int, constraint us_d_pos unique (pos) deferrable initially deferre
                                      error here ---^
```

A duplicate is rejected naming the table and column rather than the index. Empty values are distinct here as well, and there is no clause to change that.

The automatic index cannot be dropped, which is the same protection PostgreSQL gives the index behind a constraint, reached from the other direction: it is not that a constraint requires the index, but that the index is marked as belonging to a constraint.

And `DEFERRABLE` on a unique constraint is a syntax error. SQLite accepts that word on foreign keys only.

## What to take from this

A unique constraint in PostgreSQL is enforced by a unique index. Declaring the constraint creates the index; creating the index does not create the constraint.

The error message says unique constraint either way, so the name in it may be an index with no constraint behind it.

A foreign key can reference a column that has only a unique index. The index must be a plain, complete, non-deferrable unique index on columns.

What a constraint adds is that the index cannot be dropped while the constraint stands, and that the intent is recorded in the catalog rather than inferred from a structure.

A unique column accepts any number of empty values, because the standard treats two empty values as different. `NULLS NOT DISTINCT` changes that in PostgreSQL 15 and later; the other two engines have no equivalent.

A deferrable constraint is checked at the end of the transaction, which makes a position swap possible and makes `ON CONFLICT` unusable.

To add a unique constraint to a large table without an outage, build the index with `CREATE UNIQUE INDEX CONCURRENTLY` and then attach it with `ALTER TABLE ... ADD CONSTRAINT ... USING INDEX`. Partial, non-unique and expression indexes cannot be attached.

MySQL has no constraint object for uniqueness, so dropping the index drops the constraint. SQLite records in the index list whether an index came from a constraint, and refuses to drop the ones that did.

```quiz
id: ui-what-backs-what
question: You declare `UNIQUE (email)` on a table. What exists afterwards?
options:
  - text: "A constraint row in the catalog and a unique index, with the constraint pointing at the index that enforces it"
    correct: true
    explain: "The index is where the rule is actually checked."
  - text: "Only a constraint row; the check is done by scanning the table"
    explain: "A scan per insert would be unusable; the index is what makes it cheap."
  - text: "Only a unique index; PostgreSQL records no constraint"
    explain: "That is what CREATE UNIQUE INDEX gives you, not the declaration."
  - text: "Two indexes, one for lookups and one for the constraint"
    explain: "One index serves both."
```

```quiz
id: ui-error-name
question: An insert fails with duplicate key value violates unique constraint `ui_code`, but there is no constraint by that name. What happened?
options:
  - text: "`ui_code` is a unique index with no constraint behind it, and the message says constraint for any uniqueness violation"
    correct: true
    explain: "Read the name as the thing violated, not as a catalog object."
  - text: "The constraint was dropped and the error is stale"
    explain: "Errors are produced from the live structure."
  - text: "The index is corrupt"
    explain: "Nothing about corruption is implied."
  - text: "A trigger raised the error"
    explain: "The wording is the server's own, from the index code."
```

```quiz
id: ui-foreign-key
question: Can a foreign key reference a column that has a unique index but no unique constraint?
options:
  - text: "Yes in PostgreSQL, as long as the index is a plain, complete, non-deferrable unique index"
    correct: true
    explain: "The index is the proof of uniqueness the foreign key needs."
  - text: "No; a foreign key requires a declared constraint"
    explain: "Widely believed and wrong, as the lesson measures."
  - text: "Yes, and a partial unique index works too"
    explain: "A partial index does not cover every row, so it cannot serve."
  - text: "Only if the index is also the primary key"
    explain: "Any qualifying unique index serves."
```

```quiz
id: ui-drop-protection
question: What does a unique constraint give you that a bare unique index does not?
options:
  - text: "The index cannot be dropped while the constraint stands, and the intent is recorded as a declaration"
    correct: true
    explain: "DROP INDEX is refused with a hint to drop the constraint instead."
  - text: "Faster enforcement"
    explain: "Both are enforced by the same index code."
  - text: "The ability to be deferred"
    explain: "True, and the lesson covers it, but the drop protection is the difference that applies to every constraint."
  - text: "Support for empty values"
    explain: "Both treat empty values the same way."
```

```quiz
id: ui-nulls
question: A nullable column has a unique constraint. How many rows may have no value in it?
options:
  - text: "Any number, because the standard treats two empty values as different from each other"
    correct: true
    explain: "`NULLS NOT DISTINCT` is how you change it in PostgreSQL 15 and later."
  - text: "One"
    explain: "That is what NULLS NOT DISTINCT gives, not the default."
  - text: "None; a unique column cannot be nullable"
    explain: "It can, and that is the common case."
  - text: "Any number in PostgreSQL, one in MySQL and SQLite"
    explain: "All three allow any number by default."
```

```quiz
id: ui-deferrable
question: Why does adding one to every row of a unique position column fail against an ordinary constraint?
options:
  - text: "Each row is checked as it is written, and a row taking a value another row still holds collides"
    correct: true
    explain: "No ordering of the rows avoids it; the check has to move to the end of the transaction."
  - text: "The statement updates the index before the table"
    explain: "The order of the two is not the issue."
  - text: "The planner cannot sort the rows correctly"
    explain: "Nothing about the plan is involved."
  - text: "It does not fail; the lesson's table had duplicate positions already"
    explain: "The three positions are distinct and the statement still fails."
```

```quiz
id: ui-deferrable-cost
question: What does a deferrable unique constraint cost you?
options:
  - text: "`ON CONFLICT` cannot use it as the arbiter, so the usual upsert is unavailable"
    correct: true
    explain: "The arbiter has to be checked during the statement, which a deferred constraint is not."
  - text: "The index behind it is not used by queries"
    explain: "It is an ordinary unique index for reading."
  - text: "Writes become slower in proportion to the transaction length"
    explain: "The check is done once at the end rather than repeatedly."
  - text: "It cannot be dropped"
    explain: "It drops like any other constraint."
```

```quiz
id: ui-concurrently
question: What are the two steps for adding a unique constraint to a large live table?
options:
  - text: "`CREATE UNIQUE INDEX CONCURRENTLY`, then `ALTER TABLE ... ADD CONSTRAINT ... UNIQUE USING INDEX`"
    correct: true
    explain: "The slow part runs without blocking writes and the catalog change is instant."
  - text: "`ALTER TABLE ... ADD CONSTRAINT ... UNIQUE (col)` inside a transaction with a short lock timeout"
    explain: "That form builds the index under a lock that blocks every write for the whole build."
  - text: "Create an ordinary index concurrently, then alter it to be unique"
    explain: "There is no statement that makes an existing index unique."
  - text: "Create the constraint as NOT VALID, then validate it"
    explain: "That pattern exists for check and foreign key constraints, not unique ones."
```

```quiz
id: ui-cannot-attach
question: Which index can be attached to a new unique constraint with USING INDEX?
options:
  - text: "A plain unique index on one or more columns"
    correct: true
    explain: "Partial, non-unique and expression indexes are all refused."
  - text: "A unique index with a WHERE clause"
    explain: "A constraint is a statement about every row; a partial index is not."
  - text: "A unique index over `lower(email)`"
    explain: "Refused for containing expressions, which is why that uniqueness stays an index."
  - text: "Any index on the right columns"
    explain: "It must be unique."
```

```mistakes
- mistake: "Reading an error that says unique constraint and looking for a constraint by that name"
  why: "The wording is the same whether or not a constraint exists."
  fix: "Check pg_index as well. A name with no constraint row is a plain unique index."
- mistake: "Adding a unique constraint to a large live table with a single ALTER TABLE"
  why: "It is one statement and it works on the test database in a second."
  fix: "The index is built under a lock that blocks writes. Build it concurrently first and attach it."
- mistake: "Expecting a nullable unique column to allow one empty row"
  why: "Uniqueness sounds like it should cover the empty case."
  fix: "It allows any number. Use NULLS NOT DISTINCT, or make the column not null if that is what you meant."
- mistake: "Making a constraint deferrable because it sounds safer"
  why: "Deferring sounds like a free relaxation."
  fix: "It removes ON CONFLICT as an option. Make it deferrable only where a statement genuinely needs the end-of-transaction check."
- mistake: "Dropping a unique index that a foreign key depends on"
  why: "The index looks like a redundant one somebody left behind."
  fix: "The drop is refused and names the dependency. Check what points at an index before removing it."
- mistake: "Believing a foreign key needs a declared unique constraint"
  why: "It is in a great deal of written advice."
  fix: "A plain unique index serves, as long as it is complete and not deferrable."
- mistake: "Trying to attach a partial or expression unique index to a constraint"
  why: "It enforces uniqueness, so it feels like a constraint already."
  fix: "It is refused. Uniqueness over a subset or over an expression can only exist as an index."
- mistake: "Dropping a MySQL unique index and expecting the constraint to remain"
  why: "The information schema lists it as a constraint."
  fix: "That listing is generated from the indexes. Dropping the index drops the rule."
- mistake: "Writing DEFERRABLE in MySQL or SQLite"
  why: "The word appears in both their manuals."
  fix: "Only for foreign keys in SQLite, and not at all for unique constraints in MySQL."
- mistake: "Creating both a unique constraint and a separate index on the same column"
  why: "The constraint is a rule and the index is for queries, so it feels like two things."
  fix: "The constraint already built an index. The second one is a duplicate structure maintained on every write."
```

## Practice

```task
id: ui-constraint-and-index
title: "The constraint and the index"
goal: |
  Separate the two records PostgreSQL keeps, and find out which of them protects the other.

  Work in `/home/learner/lab/ui-lab/one`. Create a table `xu_a` with a `bigserial` primary key `id`, a `text` column `email` that is not null, a `text` column `code`, and a unique constraint named `xu_a_email_key` on the email. Fill it with 1,000 rows whose email is the letter u, the counter, and `@example.test`, and whose code is the letter c and the counter. Then create a unique index `xu_a_code` on the code.

  Write these four files in that folder:

  - `cat.txt`, one line: the number of unique constraints on the table and the number of unique indexes on it that are not the primary key, separated by a bar.
  - `err.txt`, two lines: the name the server reports for each of two rejected inserts, one repeating an existing email and one repeating an existing code, with the surrounding quotes removed.
  - `drop.txt`, two lines: the word `dropped` or `refused` for `drop index xu_a_email_key`, then for `drop index xu_a_code`.
  - `gone.txt`, the number of indexes on the table that are not the primary key, after dropping the constraint `xu_a_email_key` with `ALTER TABLE`.
folder: /home/learner/lab/ui-lab/one
setup: |
  mkdir -p /home/learner/lab/ui-lab/one
  rm -f /home/learner/lab/ui-lab/one/cat.txt /home/learner/lab/ui-lab/one/err.txt /home/learner/lab/ui-lab/one/drop.txt /home/learner/lab/ui-lab/one/gone.txt
  psql -q -c "drop table if exists xu_a cascade" 2>/dev/null
  true
hints:
  - "`pg_constraint` takes `contype = 'u'`, and `pg_index` has `indisunique` and `indisprimary`."
  - "`sed -n 's/.*violates unique constraint //p'` pulls the name out of the error, and `tr -d` removes the quotes."
  - "Wrap each drop in an `if` with its error discarded to get the dropped or refused answer."
checks:
  - name: "one constraint and two unique indexes"
    run: cat /home/learner/lab/ui-lab/one/cat.txt
    expect: "1|2"
  - name: "both messages name the structure that rejected the row"
    run: tr '\n' ' ' < /home/learner/lab/ui-lab/one/err.txt
    expect: "xu_a_email_key xu_a_code"
  - name: "the index behind the constraint is protected and the plain one is not"
    run: tr '\n' ' ' < /home/learner/lab/ui-lab/one/drop.txt
    expect: "refused dropped"
  - name: "dropping the constraint takes its index with it"
    run: cat /home/learner/lab/ui-lab/one/gone.txt
    expect: "0"
solution: |
  mkdir -p /home/learner/lab/ui-lab/one
  cd /home/learner/lab/ui-lab/one
  psql -q -c "create table xu_a (id bigserial primary key, email text not null, code text, constraint xu_a_email_key unique (email))" -c "insert into xu_a (email, code) select 'u' || g || '@example.test', 'c' || g from generate_series(1, 1000) g" -c "create unique index xu_a_code on xu_a (code)"
  psql -tA -F'|' -c "select (select count(*) from pg_constraint where conrelid = 'xu_a'::regclass and contype = 'u'), (select count(*) from pg_index where indrelid = 'xu_a'::regclass and indisunique and not indisprimary)" > cat.txt
  psql -c "insert into xu_a (email, code) values ('u7@example.test', 'zz')" 2>&1 | sed -n 's/.*violates unique constraint //p' | tr -d '"' > err.txt
  psql -c "insert into xu_a (email, code) values ('zz@example.test', 'c7')" 2>&1 | sed -n 's/.*violates unique constraint //p' | tr -d '"' >> err.txt
  if psql -q -c "drop index xu_a_email_key" 2>/dev/null; then echo dropped > drop.txt; else echo refused > drop.txt; fi
  if psql -q -c "drop index xu_a_code" 2>/dev/null; then echo dropped >> drop.txt; else echo refused >> drop.txt; fi
  psql -q -c "alter table xu_a drop constraint xu_a_email_key"
  psql -tA -c "select count(*) from pg_index where indrelid = 'xu_a'::regclass and not indisprimary" > gone.txt
  cat cat.txt err.txt drop.txt gone.txt
```

```task
id: ui-nulls-and-deferral
title: "Empty values and the end of the transaction"
goal: |
  Measure how many empty values a unique column accepts, change it, and make a statement work that cannot work otherwise.

  Work in `/home/learner/lab/ui-lab/two`.

  Create `xu_b` with an `int` column `id`, a `text` column `code`, and a unique constraint `xu_b_code_key` on the code. Insert four rows, three with no code and one with the code `a`. Write `nulls.txt`, one line: the number of rows and the number of rows with a code, separated by a bar.

  Create `xu_c` the same way but with the constraint written `unique nulls not distinct (code)`, insert one row with no code, then try a second. Write `nd.txt`, the word `accepted` or `rejected` for that second insert.

  Create `xu_p` with an `int primary key` `id`, an `int` column `pos` that is not null, and a unique constraint `xu_p_pos_key` on the position that is `deferrable initially deferred`. Insert positions 1, 2 and 3 for ids 1, 2 and 3, then add one to every position in a single statement. Write `rot.txt`, the positions in id order separated by spaces. Then try `insert into xu_p values (4, 2) on conflict (pos) do nothing` and write `oc.txt`, the word `accepted` or `rejected`.
folder: /home/learner/lab/ui-lab/two
setup: |
  mkdir -p /home/learner/lab/ui-lab/two
  rm -f /home/learner/lab/ui-lab/two/nulls.txt /home/learner/lab/ui-lab/two/nd.txt /home/learner/lab/ui-lab/two/rot.txt /home/learner/lab/ui-lab/two/oc.txt
  psql -q -c "drop table if exists xu_b" -c "drop table if exists xu_c" -c "drop table if exists xu_p" 2>/dev/null
  true
hints:
  - "`count(code)` counts the rows where the code has a value, and `count(*)` counts them all."
  - "`string_agg` with an order by gives the positions on one line."
  - "The upsert fails for a reason that has nothing to do with the row; read the message before writing the answer."
checks:
  - name: "a unique column takes any number of empty values"
    run: cat /home/learner/lab/ui-lab/two/nulls.txt
    expect: "4|1"
  - name: "nulls not distinct makes the second one a duplicate"
    run: cat /home/learner/lab/ui-lab/two/nd.txt
    expect: "rejected"
  - name: "the deferred check lets every position move at once"
    run: cat /home/learner/lab/ui-lab/two/rot.txt
    expect: "2 3 4"
  - name: "a deferrable constraint cannot arbitrate an upsert"
    run: cat /home/learner/lab/ui-lab/two/oc.txt
    expect: "rejected"
solution: |
  mkdir -p /home/learner/lab/ui-lab/two
  cd /home/learner/lab/ui-lab/two
  psql -q -c "create table xu_b (id int, code text, constraint xu_b_code_key unique (code))" -c "insert into xu_b values (1, null), (2, null), (3, null), (4, 'a')"
  psql -tA -F'|' -c "select count(*), count(code) from xu_b" > nulls.txt
  psql -q -c "create table xu_c (id int, code text, constraint xu_c_code_key unique nulls not distinct (code))" -c "insert into xu_c values (1, null)"
  if psql -q -c "insert into xu_c values (2, null)" 2>/dev/null; then echo accepted > nd.txt; else echo rejected > nd.txt; fi
  psql -q -c "create table xu_p (id int primary key, pos int not null, constraint xu_p_pos_key unique (pos) deferrable initially deferred)" -c "insert into xu_p values (1, 1), (2, 2), (3, 3)" -c "update xu_p set pos = pos + 1"
  psql -tA -c "select string_agg(pos::text, ' ' order by id) from xu_p" > rot.txt
  if psql -q -c "insert into xu_p values (4, 2) on conflict (pos) do nothing" 2>/dev/null; then echo accepted > oc.txt; else echo rejected > oc.txt; fi
  cat nulls.txt nd.txt rot.txt oc.txt
```

```task
id: ui-attach-and-elsewhere
title: "Build it first, declare it second"
goal: |
  Add a unique constraint the way a live table needs it added, find out which indexes cannot be used that way, and see what the other two engines keep.

  Work in `/home/learner/lab/ui-lab/three`.

  Create `xu_d` with a `bigint` column `id` that is not null and a `text` column `tag`, fill it with 500 rows numbered from one whose tag is the letter t and the counter, and build a unique index `xu_d_u` on the id with `CREATE UNIQUE INDEX CONCURRENTLY`. Write `pre.txt`, one line: whether the index is valid and how many constraints point at it, separated by a bar. Attach it with `alter table xu_d add constraint xu_d_u unique using index xu_d_u` and write `post.txt`, one line: the constraint's type and the index it points at, separated by a bar.

  Create a partial unique index `xu_d_p` on the tag where the tag is not empty, and an ordinary index `xu_d_n` on the tag. Write `ref.txt`, two lines: `accepted` or `refused` for attaching each of them to a new unique constraint of the same name.

  In MySQL, create `xu_m` with a `bigint auto_increment` primary key `id`, a `varchar(190)` column `email` that is not null, and a unique key `xu_m_email` on the email, engine InnoDB, with two rows in it. Write `my.txt`, two lines: the constraint type reported for `xu_m_email` in `information_schema.table_constraints`, then the number of rows that view has for that name after `alter table xu_m drop index xu_m_email`.

  In SQLite, in a database `xu.db`, create `xs_u` with an `integer primary key` `id`, a `text` column `email` that is unique, and a `text` column `code`, then create a unique index `xs_u_code` on the code. Write `sq.txt`, two lines: the origin column of every row of `pragma_index_list('xs_u')` joined with spaces, then `dropped` or `refused` for dropping `sqlite_autoindex_xs_u_1`.
folder: /home/learner/lab/ui-lab/three
setup: |
  mkdir -p /home/learner/lab/ui-lab/three
  rm -f /home/learner/lab/ui-lab/three/pre.txt /home/learner/lab/ui-lab/three/post.txt /home/learner/lab/ui-lab/three/ref.txt /home/learner/lab/ui-lab/three/my.txt /home/learner/lab/ui-lab/three/sq.txt /home/learner/lab/ui-lab/three/xu.db
  psql -q -c "drop table if exists xu_d" 2>/dev/null
  mysql learner -N -B -e "drop table if exists xu_m" 2>/dev/null
  true
hints:
  - "`CREATE INDEX CONCURRENTLY` cannot share a command with other statements; give it its own `-c`."
  - "`pg_constraint` has `conindid`, which is the index a constraint points at."
  - "`pragma_index_list` can be selected from like a table, so `group_concat` works on it."
checks:
  - name: "the build gives a valid index no constraint owns and the attach reuses it"
    run: cat /home/learner/lab/ui-lab/three/pre.txt /home/learner/lab/ui-lab/three/post.txt | tr '\n' ' '
    expect: "t|0 u|xu_d_u"
  - name: "a partial index and a non-unique index are both refused"
    run: tr '\n' ' ' < /home/learner/lab/ui-lab/three/ref.txt
    expect: "refused refused"
  - name: "MySQL loses the constraint with the index"
    run: tr '\n' ' ' < /home/learner/lab/ui-lab/three/my.txt
    expect: "UNIQUE 0"
  - name: "SQLite records where each index came from and protects one of them"
    run: tr '\n' ' ' < /home/learner/lab/ui-lab/three/sq.txt
    expect: "c u refused"
solution: |
  mkdir -p /home/learner/lab/ui-lab/three
  cd /home/learner/lab/ui-lab/three
  psql -q -c "create table xu_d (id bigint not null, tag text)" -c "insert into xu_d select g, 't' || g from generate_series(1, 500) g" -c "create unique index concurrently xu_d_u on xu_d (id)"
  psql -tA -F'|' -c "select indisvalid, (select count(*) from pg_constraint c where c.conindid = i.indexrelid) from pg_index i where indexrelid = 'xu_d_u'::regclass" > pre.txt
  psql -q -c "alter table xu_d add constraint xu_d_u unique using index xu_d_u"
  psql -tA -F'|' -c "select contype, conindid::regclass from pg_constraint where conname = 'xu_d_u'" > post.txt
  psql -q -c "create unique index xu_d_p on xu_d (tag) where tag is not null" -c "create index xu_d_n on xu_d (tag)"
  if psql -q -c "alter table xu_d add constraint xu_d_p unique using index xu_d_p" 2>/dev/null; then echo accepted > ref.txt; else echo refused > ref.txt; fi
  if psql -q -c "alter table xu_d add constraint xu_d_n unique using index xu_d_n" 2>/dev/null; then echo accepted >> ref.txt; else echo refused >> ref.txt; fi
  mysql learner -N -B -e "create table xu_m (id bigint auto_increment primary key, email varchar(190) not null, unique key xu_m_email (email)) engine = innodb; insert into xu_m (email) values ('a@example.test'), ('b@example.test')"
  mysql learner -N -B -e "select constraint_type from information_schema.table_constraints where table_schema = 'learner' and table_name = 'xu_m' and constraint_name = 'xu_m_email'" > my.txt
  mysql learner -N -B -e "alter table xu_m drop index xu_m_email"
  mysql learner -N -B -e "select count(*) from information_schema.table_constraints where table_schema = 'learner' and table_name = 'xu_m' and constraint_name = 'xu_m_email'" >> my.txt
  sqlite3 xu.db "create table xs_u (id integer primary key, email text unique, code text)" "create unique index xs_u_code on xs_u (code)"
  sqlite3 xu.db "select group_concat(origin, ' ') from pragma_index_list('xs_u')" > sq.txt
  if sqlite3 xu.db "drop index sqlite_autoindex_xs_u_1" 2>/dev/null; then echo dropped >> sq.txt; else echo refused >> sq.txt; fi
  cat pre.txt post.txt ref.txt my.txt sq.txt
```
