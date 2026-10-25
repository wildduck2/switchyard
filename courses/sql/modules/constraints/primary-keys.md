---
id: primary-keys
title: "Primary keys"
summary: "Two words that make three things, and the one constraint a table is allowed only one of. What the catalog writes down, what a composite key stores in which order, why dropping one is refused by every foreign key pointing at it, and what the choice costs once rows exist."
minutes: 34
objectives:
  - Declare a primary key and name the three things the server creates from it
  - Read the duplicate and the null refusal, and the two SQLSTATEs behind them
  - Explain why a table has at most one primary key and why its column cannot go back to nullable
  - Order the columns of a composite key and find that order in the catalog and the standard views
  - Add a primary key to a table full of rows without holding an exclusive lock through the build
  - Say what makes the choice hard to change, from foreign keys to replica identity
sources:
  - title: "PostgreSQL primary keys"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html
  - title: "PostgreSQL CREATE TABLE"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
  - title: "PostgreSQL ALTER TABLE"
    url: https://www.postgresql.org/docs/18/sql-altertable.html
resources:
  - title: "PostgreSQL pg_index"
    url: https://www.postgresql.org/docs/18/catalog-pg-index.html
    kind: reference
  - title: "PostgreSQL logical replication publications"
    url: https://www.postgresql.org/docs/18/logical-replication-publication.html
    kind: reference
  - title: "SQLite rowid tables"
    url: https://www.sqlite.org/rowidtable.html
    kind: reference
---

A primary key is not a new kind of enforcement. It is a unique constraint, a not-null constraint and
a declaration of intent, bundled into two words and limited to one per table. Everything the index
does was in the previous lesson; what is new is the intent, which is the part the rest of the
database reads. Foreign keys point at it, logical replication identifies rows by it, and tools from
migration frameworks to diagram generators treat it as the answer to which row is this.

That makes the choice unusually sticky. A check can be dropped and rewritten in an afternoon. A
primary key has other objects depending on it before the week is out.

## Three things in two words

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS pk_t CASCADE"
$ psql -c "CREATE TABLE pk_t (id int PRIMARY KEY, label text)"
CREATE TABLE
$ psql -c "\d pk_t"
                Table "public.pk_t"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 label  | text    |           |          |
Indexes:
    "pk_t_pkey" PRIMARY KEY, btree (id)

```

The `Nullable` column says `not null` although nobody typed it, and the index is labelled
`PRIMARY KEY` where a unique constraint would have said `UNIQUE CONSTRAINT`. The catalog has the
receipts for both:

```console runnable
$ psql -tA -F '|' -c "select conname, contype, conkey, conindid::regclass, pg_get_constraintdef(oid) from pg_constraint where conrelid='pk_t'::regclass order by contype"
pk_t_id_not_null|n|{1}|-|NOT NULL id
pk_t_pkey|p|{1}|pk_t_pkey|PRIMARY KEY (id)
```

Two rows from one declaration. The `n` row is the not-null constraint, which PostgreSQL 18 records
as a catalog row of its own, and its `conindid` prints as `-` because nothing indexes a not-null
constraint. The `p` row is the primary key, and its `conindid` names the index doing the refusing.
Both were named for you, from the table, the column and the kind, and the index took the `_pkey`
suffix that every tool in the ecosystem recognises. [[the-catalogs]] has the rest of both rows.

The column flag and the index flags are where the enforcement actually lives:

```console runnable
$ psql -tA -F '|' -c "select attname, attnotnull from pg_attribute where attrelid='pk_t'::regclass and attnum>0 order by attnum"
id|t
label|f
$ psql -tA -F '|' -c "select indexrelid::regclass, indisunique, indisprimary, indnullsnotdistinct from pg_index where indrelid='pk_t'::regclass"
pk_t_pkey|t|t|f
```

`indisunique` is the flag that refuses duplicates, exactly as for a unique constraint.
`indisprimary` is the one that is new, and it is how everything else in the server finds the key when
it needs to name a row. `indnullsnotdistinct` is false and will stay false, because a primary key
has no nulls to be distinct about.

## The two refusals

A primary key refuses two different things with two different errors. The duplicate is the unique
index talking:

```console runnable
$ psql -q -c "INSERT INTO pk_t VALUES (1,'a')"
$ psql -c "INSERT INTO pk_t VALUES (1,'b')"
ERROR:  duplicate key value violates unique constraint "pk_t_pkey"
DETAIL:  Key (id)=(1) already exists.
```

Note that it says unique constraint, not primary key, because the thing that refused the row is the
index and it does not care what the index is for:

```console runnable
$ psql -v VERBOSITY=verbose -c "INSERT INTO pk_t VALUES (1,'b')" 2>&1 | head -7
ERROR:  23505: duplicate key value violates unique constraint "pk_t_pkey"
DETAIL:  Key (id)=(1) already exists.
SCHEMA NAME:  public
TABLE NAME:  pk_t
CONSTRAINT NAME:  pk_t_pkey
LOCATION:  _bt_check_unique, nbtinsert.c:666
```

The missing value is a different refusal, from a different part of the server, with a different
SQLSTATE:

```console runnable
$ psql -c "INSERT INTO pk_t VALUES (null,'c')"
ERROR:  null value in column "id" of relation "pk_t" violates not-null constraint
DETAIL:  Failing row contains (null, c).
```

An application that wants to tell a person this identifier is taken has to match 23505, and one that
wants to tell them you forgot the identifier has to match 23502. One declaration, two codes, and no
message anywhere that uses the words primary key.

## Only one, and no way back

The limit is one per table, and the message says so plainly:

```console runnable
$ psql -c "ALTER TABLE pk_t ADD CONSTRAINT pk_t_second PRIMARY KEY (label)"
ERROR:  multiple primary keys for table "pk_t" are not allowed
```

Other columns that have to be unique get unique constraints, as many as the table needs. The primary
key is the one the rest of the database treats as the identity of the row, and a row cannot have two
identities. [[modelling]] is where that choice gets made properly.

While the key is in place, its column cannot go back to being nullable:

```console runnable
$ psql -c "ALTER TABLE pk_t ALTER COLUMN id DROP NOT NULL"
ERROR:  column "id" is in a primary key
```

## What the standard views call it

```console runnable
$ psql -tA -F '|' -c "select constraint_name, constraint_type from information_schema.table_constraints where table_name='pk_t' order by constraint_name"
pk_t_id_not_null|CHECK
pk_t_pkey|PRIMARY KEY
```

`PRIMARY KEY` is one of the four constraint types the standard defines, so this view says exactly
what you would expect, and the not-null row turns up beside it as a `CHECK` the way it does for every
not-null constraint. The columns of the key live in their own view:

```console runnable
$ psql -tA -F '|' -c "select constraint_name, column_name, ordinal_position from information_schema.key_column_usage where table_name='pk_t' order by ordinal_position"
pk_t_pkey|id|1
```

That is the portable way to ask which columns are the key of this table, and the next section but one
is where the `ordinal_position` starts to matter.

## Taking it off

```console runnable
$ psql -c "ALTER TABLE pk_t DROP CONSTRAINT pk_t_pkey"
ALTER TABLE
$ psql -tA -c "select count(*) from pg_index where indrelid='pk_t'::regclass"
0
```

The index went with the constraint, as it does for a unique constraint. The not-null did not:

```console runnable
$ psql -tA -F '|' -c "select attname, attnotnull from pg_attribute where attrelid='pk_t'::regclass and attnum>0 order by attnum"
id|t
label|f
$ psql -tA -F '|' -c "select conname, contype from pg_constraint where conrelid='pk_t'::regclass order by conname"
pk_t_id_not_null|n
```

The not-null constraint the primary key brought along is still there, with its own catalog row, and
it still refuses rows:

```console runnable
$ psql -c "INSERT INTO pk_t VALUES (null,'c')"
ERROR:  null value in column "id" of relation "pk_t" violates not-null constraint
DETAIL:  Failing row contains (null, c).
$ psql -tA -c "select count(*) from pk_t"
1
```

This is a PostgreSQL 18 change worth knowing about, because older versions dropped the implicit
not-null along with the key and left the column nullable. If a migration of yours relies on either
behaviour, say what you mean with an explicit `ALTER COLUMN` rather than letting the primary key
decide.

## More than one column

A composite key is a key over a tuple, and the order you write it in is the order of the index:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS pk_pair CASCADE"
$ psql -c "CREATE TABLE pk_pair (a int, b text, c int, PRIMARY KEY (b, a))"
CREATE TABLE
$ psql -c "\d pk_pair"
              Table "public.pk_pair"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 a      | integer |           | not null |
 b      | text    |           | not null |
 c      | integer |           |          |
Indexes:
    "pk_pair_pkey" PRIMARY KEY, btree (b, a)

```

Every column of the key became not null, and the one outside it did not:

```console runnable
$ psql -tA -F '|' -c "select attname, attnotnull from pg_attribute where attrelid='pk_pair'::regclass and attnum>0 order by attnum"
a|t
b|t
c|f
```

The catalog stores the key columns in key order rather than table order, which is why `conkey` reads
backwards here:

```console runnable
$ psql -tA -F '|' -c "select conname, conkey, pg_get_constraintdef(oid) from pg_constraint where conrelid='pk_pair'::regclass and contype='p'"
pk_pair_pkey|{2,1}|PRIMARY KEY (b, a)
$ psql -tA -F '|' -c "select column_name, ordinal_position from information_schema.key_column_usage where table_name='pk_pair' order by ordinal_position"
b|1
a|2
```

`{2,1}` is attribute 2 then attribute 1, and the standard view agrees with `b` at position 1. The
order is not decoration: a B-tree over `(b, a)` can answer a lookup on `b` alone and cannot answer
one on `a` alone, so writing the key in the wrong order quietly costs you an index you thought you
had. [[indexes]] is where that rule is worked through.

The uniqueness is of the pair, and the error prints the pair:

```console runnable
$ psql -q -c "INSERT INTO pk_pair VALUES (1,'x',9)"
$ psql -c "INSERT INTO pk_pair VALUES (1,'x',10)"
ERROR:  duplicate key value violates unique constraint "pk_pair_pkey"
DETAIL:  Key (b, a)=(x, 1) already exists.
$ psql -c "INSERT INTO pk_pair VALUES (2,'x',10)"
INSERT 0 1
```

And unlike a unique constraint over two columns, there is no null to slip through, because the key
made both columns not null:

```console runnable
$ psql -c "INSERT INTO pk_pair VALUES (1,null,10)"
ERROR:  null value in column "b" of relation "pk_pair" violates not-null constraint
DETAIL:  Failing row contains (1, null, 10).
```

## The key the table makes for itself

Most tables have no natural key worth using, and the usual answer is a number the table generates:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS pk_id CASCADE"
$ psql -c "CREATE TABLE pk_id (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, label text)"
CREATE TABLE
$ psql -c "\d pk_id"
                          Table "public.pk_id"
 Column |  Type   | Collation | Nullable |           Default
--------+---------+-----------+----------+------------------------------
 id     | integer |           | not null | generated always as identity
 label  | text    |           |          |
Indexes:
    "pk_id_pkey" PRIMARY KEY, btree (id)

```

```console runnable
$ psql -q -c "INSERT INTO pk_id (label) VALUES ('a'),('b')"
$ psql -tA -F '|' -c "select id, label from pk_id order by id"
1|a
2|b
```

One table, and three relations in the catalog to support it:

```console runnable
$ psql -tA -F '|' -c "select relname, relkind from pg_class where relname like 'pk\_id%' order by 1"
pk_id|r
pk_id_id_seq|S
pk_id_pkey|i
```

`r` is the table, `S` is the sequence the identity column draws from, and `i` is the index behind the
key. [[creating-tables]] has the sequence side of this, including what happens to the counter when a
transaction rolls back. The only part that belongs to this lesson is that a generated key is a
choice, not a default: it buys a short, stable, meaningless identifier, and it costs you a value that
means nothing outside this database, so imports and merges have to carry a second column that does.

## Upserting through it

The primary key is a conflict target like any other unique constraint, and it can be named two ways:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS pk_up CASCADE"
$ psql -q -c "CREATE TABLE pk_up (id int PRIMARY KEY, label text)"
$ psql -c "INSERT INTO pk_up VALUES (1,'a') ON CONFLICT (id) DO NOTHING"
INSERT 0 1
$ psql -c "INSERT INTO pk_up VALUES (1,'b') ON CONFLICT (id) DO NOTHING"
INSERT 0 0
$ psql -c "INSERT INTO pk_up VALUES (1,'b') ON CONFLICT ON CONSTRAINT pk_up_pkey DO UPDATE SET label = excluded.label"
INSERT 0 1
$ psql -tA -F '|' -c "select id, label from pk_up"
1|b
```

`ON CONFLICT (id)` names the columns and lets the server find the index, which is the form to prefer,
because it keeps working when the constraint is renamed. `ON CONFLICT ON CONSTRAINT pk_up_pkey`
names the constraint, which is the only form available for a constraint you cannot describe by
columns alone. [[writing-data]] has the rest of what the clause can do.

## Adding one to a table that is already full

The first thing the server checks is the rows you already have, and one null stops it:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS pk_none CASCADE"
$ psql -q -c "CREATE TABLE pk_none (a int)"
$ psql -q -c "INSERT INTO pk_none VALUES (1), (null)"
$ psql -c "ALTER TABLE pk_none ADD PRIMARY KEY (a)"
ERROR:  column "a" of relation "pk_none" contains null values
```

Note which half of the key complained. Adding a primary key to data you did not control starts with
finding the rows that have no value for it and deciding what they are, long before any duplicate
turns up.

With a column that is already not null the statement works, and it takes the same two locks as
adding a unique constraint, for the same reason:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS pk_big CASCADE"
$ psql -q -c "CREATE TABLE pk_big (a int NOT NULL)"
$ psql -q -c "INSERT INTO pk_big SELECT g FROM generate_series(1,1000) g"
$ printf "BEGIN;\nALTER TABLE pk_big ADD PRIMARY KEY (a);\nselect mode, granted from pg_locks where relation = 'pk_big'::regclass and locktype = 'relation' order by mode;\nROLLBACK;\n" | psql -q
        mode         | granted
---------------------+---------
 AccessExclusiveLock | t
 ShareLock           | t
(2 rows)

```

The escape is the recipe from the previous lesson with two words changed:

```console runnable
$ psql -c "CREATE UNIQUE INDEX CONCURRENTLY pk_big_a_idx ON pk_big (a)"
CREATE INDEX
$ psql -c "ALTER TABLE pk_big ADD CONSTRAINT pk_big_pkey PRIMARY KEY USING INDEX pk_big_a_idx"
NOTICE:  ALTER TABLE / ADD CONSTRAINT USING INDEX will rename index "pk_big_a_idx" to "pk_big_pkey"
ALTER TABLE
$ psql -c "\d pk_big"
               Table "public.pk_big"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 a      | integer |           | not null |
Indexes:
    "pk_big_pkey" PRIMARY KEY, btree (a)

```

The column was already not null, and that is what made the adoption cheap. Had it been nullable, the
alter would have had to scan the whole table to prove it under exactly the exclusive lock you were
avoiding, so the honest recipe on a live table has three steps: establish the not-null first, with a
`NOT VALID` constraint you validate afterwards, then build the unique index concurrently, then adopt
it. [[changing-a-live-schema]] puts the three in order.

## Why the choice is hard to change

The first reason is that other tables point at it, and what they point at is the index:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS pk_child CASCADE"
$ psql -q -c "CREATE TABLE pk_child (id int, parent int REFERENCES pk_up (id))"
$ psql -c "ALTER TABLE pk_up DROP CONSTRAINT pk_up_pkey"
ERROR:  cannot drop constraint pk_up_pkey on table pk_up because other objects depend on it
DETAIL:  constraint pk_child_parent_fkey on table pk_child depends on index pk_up_pkey
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

Read the detail line twice. The foreign key depends on the index, so the cascade the hint offers
would take the foreign key with it and leave you to put every reference back by hand. Multiply that
by the number of tables referencing this one and you have the real cost of changing a key.

The second reason is that logical replication identifies rows by the primary key:

```console runnable
$ psql -tA -F '|' -c "select relname, relreplident from pg_class where relname in ('pk_up','pk_none') order by 1"
pk_none|d
pk_up|d
```

`d` means default, which means use the primary key. For `pk_up` there is one. For `pk_none` there is
not, and the consequence is that an update or a delete on it cannot be published at all, because a
subscriber would have nothing to match the row on. The way out is to send the whole old row:

```console runnable
$ psql -c "ALTER TABLE pk_none REPLICA IDENTITY FULL"
ALTER TABLE
$ psql -tA -F '|' -c "select relname, relreplident from pg_class where relname in ('pk_up','pk_none') order by 1"
pk_none|f
pk_up|d
```

`f` is full, and it is expensive in both directions: every update writes its entire old row to the
write ahead log, and the subscriber compares every column to find the row to change.
[[replication]] has what each setting costs. The point for this lesson is that a table without a
primary key is not merely untidy, it is a table whose changes are harder to ship.

Which makes the inventory worth running on any database you inherit:

```console runnable
$ psql -tA -c "select c.relname from pg_class c where c.relkind='r' and c.relname like 'pk\_%' and not exists (select 1 from pg_constraint k where k.conrelid=c.oid and k.contype='p') order by 1"
pk_child
pk_none
pk_t
```

Three tables in this lesson have no primary key: the child nobody gave one to, the table whose nulls
refused it, and the very first table, which lost its key four sections ago. Drop the name filter and
join to `pg_namespace` for the schema you care about, and the same query is the first thing to run on
a schema you did not write. [[monitoring]] keeps that sort of check with the others.

## The same job in SQLite

SQLite has primary keys, and then it has `INTEGER PRIMARY KEY`, which is a different thing wearing the
same words:

```console runnable
$ rm -f ~/lab/pk.db
$ sqlite3 ~/lab/pk.db "create table t (id integer primary key, label text); insert into t values (null,'a'); select id, label from t;"
1|a
$ sqlite3 ~/lab/pk.db "pragma table_info(t);"
0|id|INTEGER|0||1
1|label|TEXT|0||0
$ sqlite3 ~/lab/pk.db "pragma index_list(t);"
```

The null came back as 1, because `integer primary key` makes the column an alias for the hidden rowid
that every ordinary SQLite table already has, and a null asks for the next one. The last field of
`table_info` is the position in the key, which is 1 for `id` and 0 for the other column. And
`index_list` printed nothing at all: there is no index, because the table is already stored in rowid
order, so for this one declaration the key is the storage.

Declare a key on anything else and you get an index, and a famous hole:

```console runnable
$ sqlite3 ~/lab/pk.db "create table u (code text primary key, label text); insert into u values (null,'a'); insert into u values (null,'b'); select count(*) from u;"
2
$ sqlite3 ~/lab/pk.db "pragma index_list(u);"
0|sqlite_autoindex_u_1|1|pk|0
$ sqlite3 ~/lab/pk.db "pragma table_info(u);"
0|code|TEXT|0||1
1|label|TEXT|0||0
```

Two rows with no value in a column that `table_info` reports as the primary key. SQLite documents
this as a long standing bug it keeps for compatibility: a `PRIMARY KEY` column is not implicitly
`NOT NULL` unless it is an `INTEGER PRIMARY KEY`. The origin field of `index_list` is `pk` rather
than the `u` a unique clause gives, which is the only sign the index is a key. Write the words
yourself, or use the table form that has no rowid to hide behind:

```console runnable
$ sqlite3 ~/lab/pk.db "create table w (code text primary key, label text) without rowid; insert into w values (null,'x');"
Error: stepping, NOT NULL constraint failed: w.code (19)
$ sqlite3 ~/lab/pk.db "insert into w values ('a','x'); insert into w values ('a','y');"
Error: stepping, UNIQUE constraint failed: w.code (19)
$ sqlite3 ~/lab/pk.db "pragma index_list(w);"
0|sqlite_autoindex_w_1|1|pk|0
```

`WITHOUT ROWID` stores the table in primary key order, the way InnoDB always does, and it enforces
both halves of the key the way the standard says.

## The same job in MySQL

```console runnable
$ mysql learner -e "drop table if exists pk_m; create table pk_m (id int primary key, label text); insert into pk_m values (1,'a'); insert into pk_m values (1,'b');"
ERROR 1062 (23000) at line 1: Duplicate entry '1' for key 'pk_m.PRIMARY'
$ mysql learner -e "insert into pk_m values (null,'c');"
ERROR 1048 (23000) at line 1: Column 'id' cannot be null
```

The same two refusals with MySQL numbers, and a key called `PRIMARY` rather than named after the
table, because that one name is reserved for it. The column is not null whether or not anybody said
so:

```console runnable
$ mysql learner -e "describe pk_m;"
Field	Type	Null	Key	Default	Extra
id	int	NO	PRI	NULL
label	text	YES		NULL
$ mysql learner -e "show create table pk_m\G"
*************************** 1. row ***************************
       Table: pk_m
Create Table: CREATE TABLE `pk_m` (
  `id` int NOT NULL,
  `label` text,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```

`PRI` in the `Key` column of `describe` is the short form, and the `NOT NULL` that appears in
`show create table` was never written by hand. Adding the key later converts the column the same way,
without a word:

```console runnable
$ mysql learner -e "drop table if exists pk_m2; create table pk_m2 (id int, label text); describe pk_m2;"
Field	Type	Null	Key	Default	Extra
id	int	YES		NULL
label	text	YES		NULL
$ mysql learner -e "alter table pk_m2 add primary key (id); describe pk_m2;"
Field	Type	Null	Key	Default	Extra
id	int	NO	PRI	NULL
label	text	YES		NULL
```

`YES` became `NO` with no warning. PostgreSQL would have refused the same alter if a null were in
there; MySQL rewrites the column definition and, in its default strict mode, turns later null inserts
into the 1048 above. Composite keys read the same way, in key order:

```console runnable
$ mysql learner -e "drop table if exists pk_m3; create table pk_m3 (a int, b int, primary key (b, a)); show create table pk_m3\G"
*************************** 1. row ***************************
       Table: pk_m3
Create Table: CREATE TABLE `pk_m3` (
  `a` int NOT NULL,
  `b` int NOT NULL,
  PRIMARY KEY (`b`,`a`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```

The difference that matters most is in none of this output. InnoDB stores every table clustered on
its primary key, so the key decides the physical order of the rows and every secondary index carries
a copy of it. A wide or random primary key costs space and write throughput there in a way it does
not in PostgreSQL, which keeps tables in a heap and treats the primary key index like any other.
[[physical-storage]] is where that difference lives, and [[other-engines]] keeps the list of the
rest.

## Putting it away

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS pk_t, pk_pair, pk_id, pk_up, pk_none, pk_big, pk_child CASCADE"
$ mysql learner -e "drop table if exists pk_m; drop table if exists pk_m2; drop table if exists pk_m3;"
$ rm -f ~/lab/pk.db
$ psql -tA -c "select count(*) from pg_class where relname like 'pk\_%'"
0
```

The count covers the tables, their indexes and the sequence the identity column was drawing from,
which all came down with the tables that owned them.

```quiz
id: pk-three-things
question: "What does declaring a column PRIMARY KEY create in PostgreSQL?"
options:
  - text: "A unique index, a not-null constraint on the column, and one catalog row marking the key"
    correct: true
  - text: "Only a catalog row, since the uniqueness is checked by the planner"
    correct: false
  - text: "A unique index and nothing else, with nulls still allowed"
    correct: false
  - text: "A clustered table whose rows are stored in key order"
    correct: false
explain: "The index does the refusing, the not-null closes the hole a unique constraint would leave, and the pg_constraint row with contype p is what foreign keys and logical replication read. Nothing about storage changes, because PostgreSQL keeps tables in a heap regardless of the key."
```

```quiz
id: pk-two-codes
question: "Which SQLSTATE does an application match to tell a person that the identifier they sent is already taken?"
options:
  - text: "23505, the unique violation, because the index refused the row"
    correct: true
  - text: "23502, the not-null violation, because the key was wrong"
    correct: false
  - text: "23514, the check violation, since a primary key is a check"
    correct: false
  - text: "Either one, because a primary key raises its own code for both halves"
    correct: false
explain: "A primary key refuses two different things with two different errors. The duplicate comes from the index as 23505 and the message says unique constraint rather than primary key. The missing value comes from the not-null constraint as 23502. There is no SQLSTATE that means primary key."
```

```quiz
id: pk-only-one
question: "A table needs its email column to be unique as well as its id. What do you declare?"
options:
  - text: "A unique constraint on email, since a table may have only one primary key"
    correct: true
  - text: "A second primary key on email"
    correct: false
  - text: "A composite primary key over id and email"
    correct: false
  - text: "A check constraint that counts the rows with the same address"
    correct: false
explain: "ALTER TABLE refuses the second one with multiple primary keys for table are not allowed. A table can have any number of unique constraints and exactly one primary key, because the primary key is the identity other objects reference. A composite key over both columns would be a different and weaker rule, since it would allow the same address twice under different ids."
```

```quiz
id: pk-drop-notnull
question: "A primary key is dropped with ALTER TABLE DROP CONSTRAINT on PostgreSQL 18. What happens to the column?"
options:
  - text: "The index goes with the constraint and the column stays not null, with a catalog row of its own"
    correct: true
  - text: "The index and the not-null both go, leaving the column nullable"
    correct: false
  - text: "The index stays behind, unowned, and the column stays not null"
    correct: false
  - text: "The drop is refused unless CASCADE is given"
    correct: false
explain: "PostgreSQL 18 records not-null constraints as catalog rows, and the one the primary key brought along survives the drop, so inserts with a null are still refused. Older versions dropped the implicit not-null with the key. Write the ALTER COLUMN you mean rather than relying on either behaviour."
```

```quiz
id: pk-conkey-order
question: "A table declares PRIMARY KEY (b, a). Which lookup can that index answer on its own?"
options:
  - text: "One on b alone, or on b and a together, but not one on a alone"
    correct: true
  - text: "Any lookup on either column, since both are in the key"
    correct: false
  - text: "Only a lookup giving both columns"
    correct: false
  - text: "One on a alone, because a is the first column of the table"
    correct: false
explain: "The key is a B-tree in the order you wrote it, so conkey reads {2,1} and key_column_usage puts b at position 1. A B-tree can be searched on a leading prefix of its columns and no other subset, which is why writing a composite key in the convenient order rather than the useful one quietly costs you an index you thought you had."
```

```quiz
id: pk-using-index
question: "Why add a primary key to a large live table with CREATE UNIQUE INDEX CONCURRENTLY followed by ADD CONSTRAINT USING INDEX?"
options:
  - text: "The build happens without blocking readers and writers, and only the short adoption takes the exclusive lock"
    correct: true
  - text: "Because ALTER TABLE ADD PRIMARY KEY cannot create an index at all"
    correct: false
  - text: "Because the concurrent build skips the uniqueness check, which the adoption then performs"
    correct: false
  - text: "Because a primary key may only be created from an index that already exists"
    correct: false
explain: "The single statement holds AccessExclusiveLock for the whole scan, which blocks reads as well as writes. Splitting it moves the scan into a concurrent build and leaves the alter with nothing to do but update the catalog. The column has to be not null already, or the alter scans the table under that same lock to prove it."
```

```quiz
id: pk-replica-identity
question: "What happens to updates and deletes on a published table that has no primary key and the default replica identity?"
options:
  - text: "They cannot be published, because the subscriber has nothing to identify the row by"
    correct: true
  - text: "They are published with every column, at no extra cost"
    correct: false
  - text: "They are published, and the subscriber matches rows by physical position"
    correct: false
  - text: "They are published and silently applied to the first matching row"
    correct: false
explain: "relreplident d means use the primary key, and a table without one has nothing to send. REPLICA IDENTITY FULL fixes it by writing the entire old row to the write ahead log and making the subscriber compare every column, which works and is expensive. A table with no primary key is a table whose changes are hard to ship."
```

```quiz
id: pk-sqlite-null
question: "A SQLite table declares code text primary key. What does it do with two rows whose code is null?"
options:
  - text: "It accepts both, because only an INTEGER PRIMARY KEY is implicitly not null"
    correct: true
  - text: "It refuses the first one, like PostgreSQL"
    correct: false
  - text: "It accepts the first and refuses the second"
    correct: false
  - text: "It stores both and rewrites the nulls as rowids"
    correct: false
explain: "SQLite documents this as a long standing bug it keeps for compatibility. Only INTEGER PRIMARY KEY, which is an alias for the rowid, is implicitly not null. Write NOT NULL yourself, or declare the table WITHOUT ROWID, which enforces both halves of the key and stores the table in key order."
```

```mistakes
- mistake: "Treating PRIMARY KEY as documentation that costs nothing"
  fix: "It builds a unique index, sets not null on every column of the key, and writes the row that foreign keys and logical replication read. All three are enforcement, and all three take an exclusive lock when you add them to a table that already has rows."
- mistake: "Searching application logs for the words primary key after a failed insert"
  fix: "No message contains them. The duplicate says duplicate key value violates unique constraint and names the index, as 23505, and the missing value says violates not-null constraint, as 23502. Match the SQLSTATE and keep your own sentence for the person."
- mistake: "Declaring a second PRIMARY KEY for another column that must be unique"
  fix: "A table gets one, and the second attempt is refused with multiple primary keys for table are not allowed. Use a unique constraint, as many as the rules need, and keep the primary key for the identity other tables reference."
- mistake: "Assuming the column is nullable again once the primary key is dropped"
  fix: "On PostgreSQL 18 the not-null constraint the key brought along stays behind with a catalog row of its own, and inserts with a null are still refused. Older versions dropped it. Say what you want with an explicit ALTER COLUMN instead of depending on the version."
- mistake: "Ordering a composite key by what reads nicely"
  fix: "The key is a B-tree in your order, and a B-tree answers lookups on a leading prefix only. Put the column you search on alone first, check with conkey or key_column_usage, and add a separate index for the other direction when you need both."
- mistake: "Adding a primary key to a busy table with one ALTER TABLE"
  fix: "The statement holds AccessExclusiveLock while it builds the index, which blocks reads as well as writes. Establish the not-null first, build the unique index with CONCURRENTLY, then adopt it with ADD CONSTRAINT PRIMARY KEY USING INDEX, which has only the catalog to change."
- mistake: "Adopting an index as a primary key on a column that is still nullable"
  fix: "The alter then has to scan the table to prove there are no nulls, under the exclusive lock the concurrent build was there to avoid. Set the not-null in its own step beforehand, with NOT VALID and VALIDATE CONSTRAINT if the table is large."
- mistake: "Leaving a table without a primary key and discovering it at replication time"
  fix: "With the default replica identity, updates and deletes on such a table cannot be published at all. REPLICA IDENTITY FULL makes them work by logging the whole old row and comparing every column on the subscriber. Run the inventory query for keyless tables before you need it."
- mistake: "Relying on a SQLite PRIMARY KEY to mean not null"
  fix: "Only INTEGER PRIMARY KEY, the rowid alias, is implicitly not null, and it quietly fills a null in with the next rowid. Any other primary key column takes as many nulls as you send. Write NOT NULL yourself, or use WITHOUT ROWID."
- mistake: "Carrying a wide or random primary key into MySQL unchanged"
  fix: "InnoDB clusters every table on its primary key and copies the key into every secondary index, so the choice decides physical order and index size. What is merely another index in PostgreSQL is the shape of the table there."
```

## Practice

```task
id: xp-three-things
title: "Everything two words made"
goal: |
  Work in `/home/learner/lab/constraints/primary-keys/three`. Nothing exists yet.

  Create a table called `xp_t` with an `id int` column as its primary key and a `label text` column,
  then read back what the declaration produced and what it refuses, in four files:

  1. `con.txt`: two lines, `conname|contype|definition`, every constraint row the table has, ordered
     by `contype`.
  2. `idx.txt`: one line, `index|indisunique|indisprimary`, from `pg_index`.
  3. `dup.txt`: the first two lines of the error from inserting an id that is already there.
  4. `nul.txt`: the first two lines of the error from inserting a null id.
folder: /home/learner/lab/constraints/primary-keys/three
setup: |
  mkdir -p /home/learner/lab/constraints/primary-keys/three
  rm -f /home/learner/lab/constraints/primary-keys/three/*.txt
  psql -q -c "DROP TABLE IF EXISTS xp_t CASCADE" 2>/dev/null
hints:
  - "Both constraint rows come from pg_constraint, with contype n ordering before p."
  - "Use id 1 with label a for the first row, then id 1 again for the duplicate."
  - "The errors go to standard error, so redirect them before piping to head."
checks:
  - name: "Two constraints from one declaration"
    run: cd /home/learner/lab/constraints/primary-keys/three && test -s con.txt && cat con.txt
    expect: |
      xp_t_id_not_null|n|NOT NULL id
      xp_t_pkey|p|PRIMARY KEY (id)
  - name: "The index is unique and primary"
    run: cd /home/learner/lab/constraints/primary-keys/three && test -s idx.txt && cat idx.txt
    expect: "xp_t_pkey|t|t"
  - name: "The duplicate came from the index"
    run: cd /home/learner/lab/constraints/primary-keys/three && test -s dup.txt && cat dup.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xp_t_pkey"
      DETAIL:  Key (id)=(1) already exists.
  - name: "The null came from the not-null"
    run: cd /home/learner/lab/constraints/primary-keys/three && test -s nul.txt && cat nul.txt
    expect: |
      ERROR:  null value in column "id" of relation "xp_t" violates not-null constraint
      DETAIL:  Failing row contains (null, c).
solution: |
  cd /home/learner/lab/constraints/primary-keys/three
  psql -q -c "CREATE TABLE xp_t (id int PRIMARY KEY, label text)"
  psql -tA -F '|' -c "select conname, contype, pg_get_constraintdef(oid) from pg_constraint where conrelid='xp_t'::regclass order by contype" > con.txt
  psql -tA -F '|' -c "select indexrelid::regclass, indisunique, indisprimary from pg_index where indrelid='xp_t'::regclass" > idx.txt
  psql -q -c "INSERT INTO xp_t VALUES (1,'a')"
  psql -c "INSERT INTO xp_t VALUES (1,'b')" 2>&1 | head -2 > dup.txt
  psql -c "INSERT INTO xp_t VALUES (null,'c')" 2>&1 | head -2 > nul.txt
```

```task
id: xp-composite-order
title: "The order you wrote it in"
goal: |
  Work in `/home/learner/lab/constraints/primary-keys/order`. Nothing exists yet.

  Create a table called `xp_pair` with columns `a int`, `b text` and `c int`, whose primary key is
  `b` then `a`, and then show that the order is real and that the key reached only its own columns,
  in four files:

  1. `def.txt`: one line, `conkey|definition`, for the primary key row.
  2. `cols.txt`: two lines, `column|position`, from `information_schema.key_column_usage`, in
     position order.
  3. `dup.txt`: the first two lines of the error from inserting the same pair twice.
  4. `nn.txt`: three lines, `attname|attnotnull`, for the three columns in table order.
folder: /home/learner/lab/constraints/primary-keys/order
setup: |
  mkdir -p /home/learner/lab/constraints/primary-keys/order
  rm -f /home/learner/lab/constraints/primary-keys/order/*.txt
  psql -q -c "DROP TABLE IF EXISTS xp_pair CASCADE" 2>/dev/null
hints:
  - "PRIMARY KEY (b, a) goes at the end of the column list, as a table level clause."
  - "Insert 1, x, 9 first and then 1, x, 10 for the duplicate."
  - "conkey holds attribute numbers in key order, so expect them the other way round from the table."
checks:
  - name: "The key is stored in key order"
    run: cd /home/learner/lab/constraints/primary-keys/order && test -s def.txt && cat def.txt
    expect: "{2,1}|PRIMARY KEY (b, a)"
  - name: "The standard view agrees"
    run: cd /home/learner/lab/constraints/primary-keys/order && test -s cols.txt && cat cols.txt
    expect: |
      b|1
      a|2
  - name: "The pair is what has to be unique"
    run: cd /home/learner/lab/constraints/primary-keys/order && test -s dup.txt && cat dup.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xp_pair_pkey"
      DETAIL:  Key (b, a)=(x, 1) already exists.
  - name: "Only the key columns became not null"
    run: cd /home/learner/lab/constraints/primary-keys/order && test -s nn.txt && cat nn.txt
    expect: |
      a|t
      b|t
      c|f
solution: |
  cd /home/learner/lab/constraints/primary-keys/order
  psql -q -c "CREATE TABLE xp_pair (a int, b text, c int, PRIMARY KEY (b, a))"
  psql -tA -F '|' -c "select conkey, pg_get_constraintdef(oid) from pg_constraint where conrelid='xp_pair'::regclass and contype='p'" > def.txt
  psql -tA -F '|' -c "select column_name, ordinal_position from information_schema.key_column_usage where table_name='xp_pair' order by ordinal_position" > cols.txt
  psql -q -c "INSERT INTO xp_pair VALUES (1,'x',9)"
  psql -c "INSERT INTO xp_pair VALUES (1,'x',10)" 2>&1 | head -2 > dup.txt
  psql -tA -F '|' -c "select attname, attnotnull from pg_attribute where attrelid='xp_pair'::regclass and attnum>0 order by attnum" > nn.txt
```

```task
id: xp-adopt-an-index
title: "A key for a table nobody can stop writing to"
goal: |
  Work in `/home/learner/lab/constraints/primary-keys/adopt`. The setup has built `xp_big` with a
  single `a int NOT NULL` column and a thousand rows, and no key.

  Give it a primary key named `xp_big_pkey` without ever holding an exclusive lock through a table
  scan, then find out why it will be hard to remove again, in four files:

  1. `notice.txt`: the one notice line the adopting statement printed.
  2. `con.txt`: one line, `conname|contype|definition`, for the primary key row.
  3. `refused.txt`: the three lines you get when you try to drop that key after a table called
     `xp_child` with a `parent int` column references it.
  4. `idx.txt`: one line, `index|indisprimary`, from `pg_index`.
folder: /home/learner/lab/constraints/primary-keys/adopt
setup: |
  mkdir -p /home/learner/lab/constraints/primary-keys/adopt
  rm -f /home/learner/lab/constraints/primary-keys/adopt/*.txt
  psql -q -c "DROP TABLE IF EXISTS xp_child CASCADE" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xp_big CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xp_big (a int NOT NULL)"
  psql -q -c "INSERT INTO xp_big SELECT g FROM generate_series(1,1000) g"
hints:
  - "Build the index first, as xp_big_a_idx, with CREATE UNIQUE INDEX CONCURRENTLY and no transaction around it."
  - "ALTER TABLE xp_big ADD CONSTRAINT xp_big_pkey PRIMARY KEY USING INDEX xp_big_a_idx adopts it, and its notice arrives on standard error."
  - "The child only needs parent int REFERENCES xp_big (a) for the drop to be refused."
checks:
  - name: "The adoption renamed the index"
    run: cd /home/learner/lab/constraints/primary-keys/adopt && test -s notice.txt && cat notice.txt
    expect: 'NOTICE:  ALTER TABLE / ADD CONSTRAINT USING INDEX will rename index "xp_big_a_idx" to "xp_big_pkey"'
  - name: "The key is there"
    run: cd /home/learner/lab/constraints/primary-keys/adopt && test -s con.txt && cat con.txt
    expect: "xp_big_pkey|p|PRIMARY KEY (a)"
  - name: "The foreign key depends on the index"
    run: cd /home/learner/lab/constraints/primary-keys/adopt && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  cannot drop constraint xp_big_pkey on table xp_big because other objects depend on it
      DETAIL:  constraint xp_child_parent_fkey on table xp_child depends on index xp_big_pkey
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
  - name: "The adopted index is the primary one"
    run: cd /home/learner/lab/constraints/primary-keys/adopt && test -s idx.txt && cat idx.txt
    expect: "xp_big_pkey|t"
solution: |
  cd /home/learner/lab/constraints/primary-keys/adopt
  psql -q -c "CREATE UNIQUE INDEX CONCURRENTLY xp_big_a_idx ON xp_big (a)"
  psql -c "ALTER TABLE xp_big ADD CONSTRAINT xp_big_pkey PRIMARY KEY USING INDEX xp_big_a_idx" 2>&1 | head -1 > notice.txt
  psql -tA -F '|' -c "select conname, contype, pg_get_constraintdef(oid) from pg_constraint where conrelid='xp_big'::regclass and contype='p'" > con.txt
  psql -q -c "CREATE TABLE xp_child (id int, parent int REFERENCES xp_big (a))"
  psql -c "ALTER TABLE xp_big DROP CONSTRAINT xp_big_pkey" 2>&1 | head -3 > refused.txt
  psql -tA -F '|' -c "select indexrelid::regclass, indisprimary from pg_index where indrelid='xp_big'::regclass" > idx.txt
```
