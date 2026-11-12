---
id: indexes-and-constraints-on-partitions
title: "Indexes and constraints on partitions"
summary: "What an index on a partitioned table really is, the four-step recipe for building one without blocking writes, and the exact list of things the server cannot enforce across partitions. Unique, exclusion and foreign keys, both directions, with the error message for each."
minutes: 50
objectives:
  - Read an index on a partitioned table as a tree of indexes with one per partition
  - Build an index on a live partitioned table without holding a write lock
  - Say what a unique constraint containing the partition key does and does not guarantee
  - Name the constraints that cannot be enforced across partitions and the ones that can
  - Give a partition an index or a default of its own
---

An index on a partitioned table is not one index. It is a tree with the same shape as the table: one index per partition, holding that partition's rows, plus an index on the parent which holds nothing and exists only to tie the others together. Every statement in this lesson follows from that one fact, including the awkward parts.

The constraints follow from the same place. A constraint is enforced by something, and on a partitioned table that something lives in a partition, so a constraint the server cannot check inside one partition is a constraint it will refuse to accept. [[indexes]] and [[constraints]] cover both subjects for ordinary tables; this lesson is only about what changes.

## The indexes a partitioned table already has

```console runnable
$ psql -c "create table ic_e (id bigint not null, at date not null, cust int not null, email text not null, amount int not null default 0, primary key (id, at)) partition by range (at)" -c "create table ic_e_202501 partition of ic_e for values from ('2025-01-01') to ('2025-02-01')" -c "create table ic_e_202502 partition of ic_e for values from ('2025-02-01') to ('2025-03-01')" -c "create table ic_e_202503 partition of ic_e for values from ('2025-03-01') to ('2025-04-01')" -c "insert into ic_e (id, at, cust, email, amount) select g, '2025-01-01'::date + (g % 90), g % 50, 'user' || g || '@example.test', g from generate_series(1, 3000) g"
CREATE TABLE
CREATE TABLE
CREATE TABLE
CREATE TABLE
INSERT 0 3000
```

Three months, three thousand rows, a primary key on the pair of the identity column and the date, and a column of addresses we will try to make unique later.

```console runnable
$ psql -c "select indexrelid::regclass as index, indisvalid, relispartition from pg_index join pg_class on pg_class.oid = indexrelid where indrelid = 'ic_e'::regclass or indrelid in (select inhrelid from pg_inherits where inhparent = 'ic_e'::regclass) order by 1"
      index       | indisvalid | relispartition 
------------------+------------+----------------
 ic_e_pkey        | t          | f
 ic_e_202501_pkey | t          | t
 ic_e_202502_pkey | t          | t
 ic_e_202503_pkey | t          | t
(4 rows)
```

Four indexes for one primary key. The one on the parent is not a partition, is marked valid, and has no rows in it; the three on the partitions are partitions in their own right. That is the shape, and the declaration created all of it.

## One statement, four indexes

```console runnable
$ psql -c "create index ic_e_cust_idx on ic_e (cust)" -c "select count(*) || ' indexes now exist in the tree' from pg_index where indexrelid = 'ic_e_cust_idx'::regclass or indexrelid in (select inhrelid from pg_inherits where inhparent = 'ic_e_cust_idx'::regclass)"
CREATE INDEX
            ?column?             
---------------------------------
 4 indexes now exist in the tree
(1 row)
```

CREATE INDEX on the parent built four indexes, one of which is empty. It also held a lock on every partition while it built them, which on three thousand rows is nothing and on a table you actually partitioned is the problem the next section solves.

## The index you cannot build concurrently

```console runnable
$ psql -c "create index concurrently ic_e_amount_idx on ic_e (amount)"
ERROR:  cannot create index on partitioned table "ic_e" concurrently
```

The flag that exists precisely to avoid blocking writers is not accepted on a partitioned table. The reason is the tree: a concurrent build is a careful dance of three transactions over one index, and there is no version of that dance for a parent and its children at once.

What you can do is the dance yourself, one partition at a time, which is the recipe to remember. It belongs with the other two-step operations of [[changing-a-live-schema]], and for the same reason: the expensive part is done where nobody is waiting for it.

```console runnable
$ psql -c "create index ic_e_amount_idx on only ic_e (amount)" -c "select indexrelid::regclass as index, indisvalid from pg_index where indexrelid = 'ic_e_amount_idx'::regclass"
CREATE INDEX
      index      | indisvalid 
-----------------+------------
 ic_e_amount_idx | f
(1 row)
```

ON ONLY builds the parent's index and nothing else, and the parent's index is marked invalid. Invalid here does not mean broken: it means the planner will not use the tree, because the tree is incomplete. Reads carry on using whatever else is available.

```console runnable
$ psql -c "create index concurrently ic_e_202501_amount_idx on ic_e_202501 (amount)" -c "create index concurrently ic_e_202502_amount_idx on ic_e_202502 (amount)" -c "create index concurrently ic_e_202503_amount_idx on ic_e_202503 (amount)"
CREATE INDEX
CREATE INDEX
CREATE INDEX
```

One index per partition, each built with CONCURRENTLY, each blocking nothing. This is the part that takes the time, and it takes it one partition at a time with writes continuing throughout. [[locking]] has the lock modes; the point here is that these three statements take none that a writer cares about.

```console runnable
$ psql -c "alter index ic_e_amount_idx attach partition ic_e_202501_amount_idx" -c "alter index ic_e_amount_idx attach partition ic_e_202502_amount_idx" -c "select indisvalid as valid_after_two from pg_index where indexrelid = 'ic_e_amount_idx'::regclass"
ALTER INDEX
ALTER INDEX
 valid_after_two 
-----------------
 f
(1 row)
```

Attaching an index to the parent's index is the same operation as attaching a table to a parent table, and the parent's index stays invalid while any partition is still missing from it.

```console runnable
$ psql -c "alter index ic_e_amount_idx attach partition ic_e_202503_amount_idx" -c "select indisvalid as valid_after_three from pg_index where indexrelid = 'ic_e_amount_idx'::regclass"
ALTER INDEX
 valid_after_three 
-------------------
 t
(1 row)
```

The last attach flipped it. There is no statement to validate the parent's index: the server sets the flag itself as soon as every partition has an index attached, which is the signal that the tree is complete.

```console runnable
$ psql -c "explain (costs off) select count(*) from ic_e where amount between 100 and 200"
                              QUERY PLAN                               
-----------------------------------------------------------------------
 Aggregate
   ->  Append
         ->  Bitmap Heap Scan on ic_e_202501 ic_e_1
               Recheck Cond: ((amount >= 100) AND (amount <= 200))
               ->  Bitmap Index Scan on ic_e_202501_amount_idx
                     Index Cond: ((amount >= 100) AND (amount <= 200))
         ->  Bitmap Heap Scan on ic_e_202502 ic_e_2
               Recheck Cond: ((amount >= 100) AND (amount <= 200))
               ->  Bitmap Index Scan on ic_e_202502_amount_idx
                     Index Cond: ((amount >= 100) AND (amount <= 200))
         ->  Bitmap Heap Scan on ic_e_202503 ic_e_3
               Recheck Cond: ((amount >= 100) AND (amount <= 200))
               ->  Bitmap Index Scan on ic_e_202503_amount_idx
                     Index Cond: ((amount >= 100) AND (amount <= 200))
(14 rows)
```

And the planner uses it, with one index scan per partition. A partitioned index is never scanned as one object, because it is not one object.

## Unique means unique within the key

```console runnable
$ psql -c "create unique index ic_e_email_uq on ic_e (email)"
ERROR:  unique constraint on partitioned table must include all partitioning columns
DETAIL:  UNIQUE constraint on table "ic_e" lacks column "at" which is part of the partition key.
```

The rule from the first lesson of the module, in its other form. Uniqueness is enforced by an index, there is no index over the whole table, and an index inside one partition cannot see the rows in another, so the server only accepts a unique constraint it can enforce that way.

```console runnable
$ psql -c "create unique index ic_e_email_uq on ic_e (email, at)" -c "insert into ic_e (id, at, cust, email, amount) values (9001, '2025-01-05', 7, 'twice@example.test', 1)" -c "insert into ic_e (id, at, cust, email, amount) values (9002, '2025-02-05', 7, 'twice@example.test', 1)" -c "select count(*) || ' rows with that address' from ic_e where email = 'twice@example.test'"
CREATE INDEX
INSERT 0 1
INSERT 0 1
         ?column?         
--------------------------
 2 rows with that address
(1 row)
```

Including the partition key makes the constraint legal, and the two inserts show what it means. The same address twice, in two different months, accepted: the constraint is on the pair, and the pairs differ. If you wanted one row per address in the whole table, you did not get it, and there is no way to get it with declarative partitioning.

```console runnable
$ psql -c "insert into ic_e (id, at, cust, email, amount) values (9003, '2025-01-05', 7, 'twice@example.test', 1)"
ERROR:  duplicate key value violates unique constraint "ic_e_202501_email_at_idx"
DETAIL:  Key (email, at)=(twice@example.test, 2025-01-05) already exists.
```

Within one partition it is a real unique constraint and the error names the partition's own index. That is the whole of what it gives you.

What to do when you really need an address to be unique across the whole table is a design question rather than a syntax one. The usual answers are a separate unpartitioned table of addresses with its own unique constraint, which the partitioned table references, or accepting that uniqueness is per partition, which is often what the business rule meant anyway.

## An index a partition owns

```console runnable
$ psql -c "drop index ic_e_202501_amount_idx"
ERROR:  cannot drop index ic_e_202501_amount_idx because index ic_e_amount_idx requires it
HINT:  You can drop index ic_e_amount_idx instead.
```

A partition's index that belongs to a parent's index cannot be dropped on its own, with a hint pointing at the index to drop instead. The tree is maintained from the top.

```console runnable
$ psql -c "create index ic_e_202503_cust_amount_idx on ic_e_202503 (cust, amount)" -c "select inhrelid::regclass as attached_to_parent_index from pg_inherits where inhparent = 'ic_e_cust_idx'::regclass order by 1" -c "select count(*) || ' indexes on the March partition' from pg_index where indrelid = 'ic_e_202503'::regclass"
CREATE INDEX
 attached_to_parent_index 
--------------------------
 ic_e_202501_cust_idx
 ic_e_202502_cust_idx
 ic_e_202503_cust_idx
(3 rows)

             ?column?             
----------------------------------
 5 indexes on the March partition
(1 row)
```

But an index created directly on a partition is just an index on a table. The parent's tree does not list it, and the March partition now has one more index than its siblings. That is a feature worth knowing: the current month, which takes all the writes and most of the reads, can carry indexes that the other eleven do not pay for.

## Constraints that come from the parent

```console runnable
$ psql -c "alter table ic_e add constraint ic_e_amount_positive check (amount >= 0)" -c "select conrelid::regclass as table, conname from pg_constraint where conname like 'ic_e_amount_positive%' order by 1" -c "alter table ic_e_202501 drop constraint ic_e_amount_positive"
ALTER TABLE
    table    |       conname        
-------------+----------------------
 ic_e        | ic_e_amount_positive
 ic_e_202501 | ic_e_amount_positive
 ic_e_202502 | ic_e_amount_positive
 ic_e_202503 | ic_e_amount_positive
(4 rows)

ERROR:  cannot drop inherited constraint "ic_e_amount_positive" of relation "ic_e_202501"
```

A CHECK constraint on the parent is copied to every partition and the copies carry the same name. They are not independent constraints: dropping one from a partition is refused, because the partition inherited it.

```console runnable
$ psql -c "alter table ic_e_202501 alter column email drop not null"
ERROR:  column "email" is marked NOT NULL in parent table
```

The same for NOT NULL. A partition may be stricter than its parent in the sense of carrying its own extra constraints, but it may not be looser.

## Foreign keys both ways

```console runnable
$ psql -c "create table ic_f (cust int primary key, name text not null)" -c "insert into ic_f select g, 'customer ' || g from generate_series(0, 49) g" -c "alter table ic_e add constraint ic_e_cust_fk foreign key (cust) references ic_f (cust)" -c "select count(*) || ' foreign key constraints exist for it' from pg_constraint where contype = 'f' and conname like 'ic_e_cust_fk%'"
CREATE TABLE
INSERT 0 50
ALTER TABLE
                ?column?                
----------------------------------------
 4 foreign key constraints exist for it
(1 row)
```

A foreign key from a partitioned table to an ordinary one works, and the catalog shows why there are four of them. The constraint has to be checked wherever the row lands, so each partition gets its own, and the one on the parent ties them together exactly as an index does.

```console runnable
$ psql -c "insert into ic_e (id, at, cust, email, amount) values (9100, '2025-01-07', 999, 'nobody@example.test', 1)"
ERROR:  insert or update on table "ic_e_202501" violates foreign key constraint "ic_e_cust_fk"
DETAIL:  Key (cust)=(999) is not present in table "ic_f".
```

And it is enforced, with the error naming the partition the row was routed to.

```console runnable
$ psql -c "create table ic_r (ref_id bigint not null, ref_at date not null, note text, foreign key (ref_id, ref_at) references ic_e (id, at))" -c "insert into ic_r values (1, '2025-01-02', 'a row that exists')" -c "insert into ic_r values (999999, '2025-01-02', 'a row that does not')"
CREATE TABLE
INSERT 0 1
ERROR:  insert or update on table "ic_r" violates foreign key constraint "ic_r_ref_id_ref_at_fkey"
DETAIL:  Key (ref_id, ref_at)=(999999, 2025-01-02) is not present in table "ic_e".
```

The other direction works too, which it did not before PostgreSQL 12. An ordinary table can reference a partitioned table, as long as the referenced columns are a unique constraint on it, which for a partitioned table means a constraint containing the partition key. Here that is the primary key.

```console runnable
$ psql -c "delete from ic_e where id = 1 and at = '2025-01-02'"
ERROR:  update or delete on table "ic_e_202501" violates foreign key constraint "ic_r_ref_id_ref_at_fkey_1" on table "ic_r"
DETAIL:  Key (id, at)=(1, 2025-01-02) is still referenced from table "ic_r".
```

The referential action works in the hard direction as well. Deleting a referenced row from the partition it lives in is refused by a constraint declared on the parent, which is the part the implementation had to do work for.

Worth knowing about this direction: the triggers that enforce it are cloned to each partition, so a table referencing a partitioned table with a thousand partitions has a thousand triggers behind that one constraint, and detaching a partition is not free.

## Exclusion constraints

```console runnable
$ psql -c "create table ic_x (id bigint not null, at date not null, room int not null, span daterange not null, exclude using gist (room with =, span with &&)) partition by range (at)"
ERROR:  unique constraint on partitioned table must include all partitioning columns
DETAIL:  EXCLUDE constraint on table "ic_x" lacks column "at" which is part of the partition key.
```

An exclusion constraint is enforced by an index too, so the same rule applies and the error message is the unique constraint one. [[the-other-index-types]] covers GiST and the operators themselves.

```console runnable
$ psql -c "create table ic_x (id bigint not null, at date not null, room int not null, span daterange not null, exclude using gist (at with =, room with =, span with &&)) partition by range (at)" -c "create table ic_x_1 partition of ic_x for values from ('2025-01-01') to ('2025-02-01')" -c "insert into ic_x values (1, '2025-01-05', 7, daterange('2025-01-05', '2025-01-09'))" -c "insert into ic_x values (2, '2025-01-05', 7, daterange('2025-01-07', '2025-01-11'))"
CREATE TABLE
CREATE TABLE
INSERT 0 1
ERROR:  conflicting key value violates exclusion constraint "ic_x_1_at_room_span_excl"
DETAIL:  Key (at, room, span)=(2025-01-05, 7, [2025-01-07,2025-01-11)) conflicts with existing key (at, room, span)=(2025-01-05, 7, [2025-01-05,2025-01-09)).
```

With the partition key in it and compared with equality, it is accepted and it works. The practical reading is that an exclusion constraint on a partitioned table can only prevent overlaps between rows that share a partition key value, which for a booking system partitioned by date means overlapping bookings for the same room on the same day. If you need to prevent overlaps spanning two days, the partition key is the wrong column.

## The one thing a partition decides for itself

```console runnable
$ psql -c "alter table ic_e_202501 alter column amount set default 999" -c "insert into ic_e (id, at, cust, email) values (9200, '2025-01-09', 7, 'default-through-parent@example.test')" -c "insert into ic_e_202501 (id, at, cust, email) values (9201, '2025-01-09', 7, 'default-into-partition@example.test')" -c "select id, amount from ic_e where id in (9200, 9201) order by id"
ALTER TABLE
INSERT 0 1
INSERT 0 1
  id  | amount 
------+--------
 9200 |      0
 9201 |    999
(2 rows)
```

A column default is a property of the table you name in the INSERT. Insert through the parent and you get the parent's default; insert into the partition and you get the partition's. That is the one place where a partition's own definition changes what the data looks like rather than only how it is stored, and it is a good way to confuse someone six months from now.

## Reindexing

```console runnable
$ printf 'begin;\nreindex table ic_e;\n' | psql
BEGIN
ERROR:  REINDEX TABLE cannot run inside a transaction block
CONTEXT:  while reindexing partitioned table "public.ic_e"
```

REINDEX on a partitioned table processes each partition in its own transaction, so it needs to not be inside yours. The message names the partitioned table as the reason.

```console runnable
$ psql -c "reindex table ic_e" -c "select count(*) || ' indexes in the tree are valid' from pg_index where indisvalid and (indrelid = 'ic_e'::regclass or indrelid in (select inhrelid from pg_inherits where inhparent = 'ic_e'::regclass))"
REINDEX
             ?column?             
----------------------------------
 17 indexes in the tree are valid
(1 row)
```

Outside a transaction it reindexes the whole tree. There is a concurrent form of REINDEX as well, with the same restriction on transactions and none of the restrictions that CREATE INDEX has, because by then every partition already has its index and each one can be rebuilt concurrently in turn.

## MySQL

```console runnable
$ mysql learner -N -B --raw -e "create table ic_f (cust int primary key, name varchar(40) not null) engine = innodb; create table ic_m (id int not null, at date not null, cust int not null, email varchar(60) not null, primary key (id, at), foreign key (cust) references ic_f (cust)) engine = innodb partition by range columns(at) (partition p1 values less than ('2025-02-01'), partition pmax values less than (maxvalue));"
ERROR 1506 (HY000) at line 1: Foreign keys are not yet supported in conjunction with partitioning
```

The headline difference, and it is a large one. MySQL does not support foreign keys on partitioned InnoDB tables at all, in either direction, and has not for the whole life of the feature.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 20000; create table ic_m (id int not null, at date not null, cust int not null, email varchar(60) not null, primary key (id, at)) engine = innodb partition by range columns(at) (partition p1 values less than ('2025-02-01'), partition pmax values less than (maxvalue)); insert into ic_m (id, at, cust, email) select g, date_add('2025-01-01', interval (g mod 90) day), g mod 50, concat('user', g, '@example.test') from (with recursive s (g) as (select 1 union all select g + 1 from s where g < 3000) select g from s) t; alter table ic_m add index ic_m_cust_idx (cust); select index_name, count(*) from information_schema.statistics where table_schema = 'learner' and table_name = 'ic_m' group by index_name order by index_name;"
ic_m_cust_idx	1
PRIMARY	2
```

Indexes are per partition in MySQL too, although it does not expose them as objects you can name individually. The catalog counts one row per column of an index rather than one per partition, so the primary key counts two for its two columns.

```console runnable
$ mysql learner -N -B --raw -e "alter table ic_m add constraint ic_m_cust_fk foreign key (cust) references ic_f (cust);"
ERROR 1506 (HY000) at line 1: Foreign keys are not yet supported in conjunction with partitioning
```

Adding the foreign key afterwards gives the same refusal.

```console runnable
$ mysql learner -N -B --raw -e "create table ic_r (ref_id int not null, ref_at date not null, primary key (ref_id, ref_at), foreign key (ref_id, ref_at) references ic_m (id, at)) engine = innodb;"
ERROR 1506 (HY000) at line 1: Foreign keys are not yet supported in conjunction with partitioning
```

And so does referencing a partitioned table from an ordinary one. A partitioned table in MySQL is outside the referential integrity system entirely, which is a real argument for not partitioning a table that other tables point at.

```console runnable
$ mysql learner -N -B --raw -e "alter table ic_m add unique key ic_m_email_uq (email);"
ERROR 1503 (HY000) at line 1: A UNIQUE INDEX must include all columns in the table's partitioning function (prefixed columns are not considered).
```

The unique key rule is the same as PostgreSQL's, worded more plainly and with the extra detail that a prefix of a column does not count. MySQL also has the same consequence, which the next block shows.

```console runnable
$ mysql learner -N -B --raw -e "alter table ic_m add unique key ic_m_email_uq (email, at); insert into ic_m (id, at, cust, email) values (9001, '2025-01-05', 7, 'twice@example.test'), (9002, '2025-02-05', 7, 'twice@example.test'); select count(*) from ic_m where email = 'twice@example.test';"
2
```

The same two rows and the same count. Unique within the key, in both engines, for the same reason.

## SQLite

```console runnable
$ sqlite3 ic.db "create table ic_jan (id int, at text not null check (at >= '2025-01-01' and at < '2025-02-01'), email text not null); create table ic_feb (id int, at text not null check (at >= '2025-02-01' and at < '2025-03-01'), email text not null); create unique index ic_jan_email_uq on ic_jan (email); create unique index ic_feb_email_uq on ic_feb (email); create view ic_all as select * from ic_jan union all select * from ic_feb; insert into ic_jan values (1, '2025-01-10', 'twice@example.test'); insert into ic_feb values (2, '2025-02-10', 'twice@example.test'); select count(*) as rows_with_that_address from ic_all where email = 'twice@example.test';"
2
```

Two tables, each with a unique index on the address column, and the same address in both of them. The uniqueness is per table because an index is per table, which is exactly the limitation the real feature has, arrived at from the other direction.

```console runnable
$ sqlite3 ic.db "insert into ic_jan values (3, '2025-01-11', 'twice@example.test');"
Error: stepping, UNIQUE constraint failed: ic_jan.email (19)
```

Within one table the index does its job.

```console runnable
$ sqlite3 ic.db "create trigger ic_feb_email_global before insert on ic_feb for each row when exists (select 1 from ic_jan where email = new.email) begin select raise(abort, 'that address is already in another partition'); end; insert into ic_feb values (4, '2025-02-11', 'twice@example.test');"
Error: stepping, that address is already in another partition (19)
```

And the only way to get the cross-table rule is to write it yourself. A BEFORE INSERT trigger that looks in the other table and aborts is the whole of what a global unique constraint would be, and it has to be written once per table, kept in step with the set of tables, and it costs a lookup in every other table on every insert. That is what the server is declining to do for you when it refuses a unique constraint without the partition key.

```console runnable
$ sqlite3 ic.db "explain query plan select count(*) from ic_all where email = 'twice@example.test';"
QUERY PLAN
|--CO-ROUTINE ic_all
|  `--COMPOUND QUERY
|     |--LEFT-MOST SUBQUERY
|     |  `--SEARCH ic_jan USING INDEX ic_jan_email_uq (email=?)
|     `--UNION ALL
|        `--SEARCH ic_feb USING INDEX ic_feb_email_uq (email=?)
`--SCAN ic_all
```

The reads are fine, though, and better than the earlier lessons suggested: a predicate on an indexed column searches each table's own index. SQLite cannot skip a branch of the union, but it does use the index inside each branch, which is the same arrangement a partitioned index gives you.

## What to remember

An index on a partitioned table is a tree: one index per partition with the rows, and an index on the parent with none. Everything else in the lesson follows from that.

CREATE INDEX on the parent builds the whole tree and holds a lock on every partition while it does. CONCURRENTLY is not accepted on a partitioned table, and the four-step recipe replaces it: create the index ON ONLY the parent, which leaves it invalid, create an index concurrently on each partition, attach each one to the parent's index, and the parent's index becomes valid by itself when the last partition is attached.

A unique or exclusion constraint on a partitioned table has to contain every partition key column, because it is enforced by a per-partition index. It then guarantees uniqueness of the whole key within a partition and nothing across partitions. There is no way to make a single column unique across the whole table.

A partition's index that belongs to the parent's index cannot be dropped alone. An index created directly on a partition belongs to nobody and can, which is how one hot partition gets extra indexes.

CHECK and NOT NULL constraints are copied from the parent to every partition and cannot be dropped from a partition.

Foreign keys work in both directions. From a partitioned table, each partition gets its own constraint. To a partitioned table, the referenced columns must be a unique constraint containing the partition key, and the enforcing triggers are cloned per partition.

A column default is the only thing in this lesson a partition decides for itself, and only for inserts that name the partition.

REINDEX works on a partitioned table and cannot run inside a transaction block, because it uses one transaction per partition.

MySQL has the same unique key rule and no foreign keys on partitioned tables at all, in either direction. SQLite's imitation has per-table indexes, which gives the same per-partition uniqueness, and a trigger is the only way to reach across tables.
```quiz
id: ic-q1
question: A partitioned table with three partitions has one primary key, and the catalog lists four indexes. Which one holds no rows?
options:
  - text: The index on the parent, which exists to tie the three partition indexes together
    correct: true
  - text: None of them, the four share the rows between them
    why: Three of them hold the rows of their own partition. The fourth holds nothing at all.
  - text: The one on the partition that has no rows yet
    why: All three partitions had a thousand rows each. The empty index is the parent's, by design.
  - text: The parent's index holds a copy of every row, which is how the key is enforced
    why: If it did, uniqueness across partitions would be enforceable. It is not, because there is no such index.
explain: An index on a partitioned table is a tree. The parent's index has no storage and no entries; it is the object the partition indexes are attached to.
```
```quiz
id: ic-q2
question: CREATE INDEX CONCURRENTLY on a partitioned table is refused outright. What is the reason?
options:
  - text: A concurrent build is a sequence of transactions over one index, and there is no version of it that covers a parent and its partitions at once
    correct: true
  - text: Concurrent builds are not supported on tables with foreign keys
    why: Foreign keys have nothing to do with it. The refusal is about the table being partitioned.
  - text: The parent has no storage, so there is nothing to build concurrently
    why: The partitions do have storage, and building their indexes is the work. The restriction is about coordinating the whole tree.
  - text: It would need a lock on the parent anyway, so the flag would make no difference
    why: The per-partition builds take no lock a writer minds, which is exactly why the manual recipe works.
explain: The server declines to do the dance across a whole tree in one statement. You do it yourself, one partition at a time, and attach the results.
```
```quiz
id: ic-q3
question: After CREATE INDEX ON ONLY the parent, the new index is marked not valid. What does that mean here?
options:
  - text: The tree is incomplete, so the planner will not use it, and nothing is wrong with the index itself
    correct: true
  - text: The build failed and the index has to be dropped and rebuilt
    why: Nothing failed. The flag is the server saying the tree does not yet cover every partition.
  - text: The index is corrupt and REINDEX is needed
    why: There is nothing to repair. Attaching an index for every partition clears the flag.
  - text: Writes to the table will be rejected until it becomes valid
    why: Writes carry on throughout, which is the point of the whole recipe.
explain: Invalid on a partitioned index means incomplete. Reads use whatever else is available and writes continue; the flag clears itself once every partition has an index attached.
```
```quiz
id: ic-q4
question: Two of three partition indexes were attached and the parent's index was still not valid. Then the third was attached and it became valid. Which statement made it valid?
options:
  - text: None, the server sets the flag itself as soon as every partition has an index attached
    correct: true
  - text: The third ATTACH PARTITION, which carries an implicit validate
    why: The attach added the last missing child. The flag change is a consequence the server drew, not something the statement asked for.
  - text: A REINDEX would be needed, and the output simply did not show it
    why: No reindex was run. The flag flipped on the attach that completed the tree.
  - text: ALTER INDEX VALIDATE, which is the statement for this
    why: There is no such statement for a partitioned index. There is nothing for you to validate.
explain: Completeness of the tree is the only condition. The server checks it on each attach and flips the flag when the last partition arrives.
```
```quiz
id: ic-q5
question: A unique index on the pair of an address column and the partition key accepted the same address twice, in two different months. What went wrong?
options:
  - text: Nothing, a unique constraint containing the partition key is unique on the whole key within one partition and says nothing across partitions
    correct: true
  - text: The index was built before the rows were inserted and so missed them
    why: Both rows were inserted after the index existed, and the index rejected a repeat of the pair.
  - text: The two rows differ in the identity column, so the pair differs
    why: The identity column is not in this index. What differs is the date, which is.
  - text: Uniqueness is only enforced after an ANALYZE
    why: It is enforced by the index at insert time. Statistics have no part in it.
explain: The pairs differ, so both are accepted. That is all a unique constraint containing the partition key can promise, because the index that enforces it lives inside one partition.
```
```quiz
id: ic-q6
question: Dropping a partition's index was refused with a hint naming the parent's index, and yet an index created directly on the same partition dropped without complaint. What is the difference?
options:
  - text: The first belongs to the parent's index and is maintained from the top, the second belongs to nobody
    correct: true
  - text: The first was a unique index and the second was not
    why: Both were plain indexes. What differs is whether each is part of a tree.
  - text: The first was in use by a running query
    why: The refusal names a dependency on another index, not a lock or a running statement.
  - text: Indexes on partitions can never be dropped individually
    why: The one created directly on the partition was dropped individually, which is how a hot partition gets extras.
explain: An index attached to a parent's index is a dependent object. An index created on a partition in its own right is just an index on a table.
```
```quiz
id: ic-q7
question: A CHECK constraint added to the parent appeared on all four relations with the same name, and dropping it from one partition was refused. Why?
options:
  - text: The partition's copy is inherited, so it can only be dropped where it was declared
    correct: true
  - text: The constraint is still being validated on that partition
    why: It was validated when it was added. The refusal is about where the constraint was declared.
  - text: The copies are independent, and this one is referenced by the parent's copy
    why: They are not independent. The word in the error is inherited.
  - text: Only the table owner may drop it, and the partition has a different owner
    why: One role owns everything here. Ownership is not what the message is about.
explain: CHECK and NOT NULL constraints are copied to every partition and marked inherited. A partition may add constraints of its own but may not shed the parent's.
```
```quiz
id: ic-q8
question: A foreign key declared once on a partitioned table produced four rows in the constraint catalog. What are they?
options:
  - text: One per partition, which does the checking, plus one on the parent that ties them together
    correct: true
  - text: One per referenced column plus two for the actions
    why: The key had one column and the default actions. The count follows the partitions, not the columns.
  - text: Three failed attempts and one that succeeded
    why: One statement ran and succeeded. All four rows are part of the one constraint.
  - text: One for the constraint and three for its triggers
    why: The triggers are in a different catalog. These four rows are constraints.
explain: A row can only be checked where it lands, so each partition gets its own constraint. The parent's row is the one you declared and the one you would drop.
```
```quiz
id: ic-q9
question: In SQLite, the two tables standing in for partitions each had a unique index on the address column, and the same address appeared in both. What does that illustrate?
options:
  - text: An index is per table in every engine, which is the same reason a partitioned table cannot enforce uniqueness across partitions
    correct: true
  - text: SQLite does not really enforce unique indexes
    why: A repeat inside one table was rejected. The index works; it just cannot see the other table.
  - text: The view should have had the unique index instead
    why: A view has no storage and no index. There is nothing there to enforce anything.
  - text: The two tables need a shared index, which SQLite does not support
    why: No engine supports one index over several tables. That absence is the whole subject of the lesson.
explain: The imitation arrives at the real feature's limitation from the other direction. Uniqueness is a property of an index, and an index covers one table.
```
```mistakes
- claim: An index on a partitioned table is one index.
  reality: It is a tree. Three partitions and one primary key gave four indexes, one of which holds nothing.
- claim: CREATE INDEX CONCURRENTLY works on a partitioned table if you give it time.
  reality: It is refused outright. The replacement is four steps, and the per-partition builds are the concurrent ones.
- claim: An invalid partitioned index is broken.
  reality: It is incomplete. The flag clears itself when the last partition index is attached, and no statement validates it.
- claim: A unique constraint containing the partition key makes the other column unique.
  reality: The same address was accepted twice in two months. It makes the whole key unique within one partition.
- claim: You can get a globally unique column on a partitioned table by indexing the parent.
  reality: There is no index over the whole table, so there is nothing to enforce it. The answers are a separate table or a trigger.
- claim: A partition's indexes are fixed by the parent.
  reality: The parent's tree is, but a partition may carry extra indexes of its own, which is how the current month pays for what the other eleven do not.
- claim: A partition can drop a constraint it does not need.
  reality: An inherited CHECK or NOT NULL cannot be dropped from a partition. Only extra constraints the partition declared are its own.
- claim: A partitioned table cannot be referenced by a foreign key.
  reality: It can since PostgreSQL 12, as long as the referenced columns are a unique constraint containing the partition key. The enforcing triggers are cloned per partition.
- claim: REINDEX works on a partitioned table like any other statement.
  reality: It uses one transaction per partition, so it cannot run inside yours. The message names the partitioned table as the reason.
- claim: MySQL partitioning is the same feature with different spelling.
  reality: It has no foreign keys on partitioned tables at all, in either direction, which takes the table out of the referential integrity system entirely.
```
## Practice

```task
id: ic-the-index-tree
title: "The index tree"
goal: |
  A table `ic_ta` is partitioned by range on a date with three monthly partitions and three thousand rows, and it has a primary key on the pair of the identity column and the date.

  Count the indexes that one primary key produced, meet the refusal that makes building an index on a live partitioned table a four-step job, and then do it in four steps. Write four files.

  1. `tree.txt` -- the line `N indexes for one primary key`, counting every index on the parent and on its partitions.
  2. `refused.txt` -- the first line of the error from CREATE INDEX CONCURRENTLY on the parent, for an index on the amount column.
  3. `invalid.txt` -- the line `the parent index is valid` or `the parent index is not valid`, taken from the catalog after creating that index on only the parent.
  4. `valid.txt` -- the same line again, after an index has been built concurrently on each partition and attached to the parent's index.
folder: /home/learner/lab/ic-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists ic_ta cascade" -c "create table ic_ta (id bigint not null, at date not null, cust int not null, amount int not null default 0, primary key (id, at)) partition by range (at)" -c "create table ic_ta_202501 partition of ic_ta for values from ('2025-01-01') to ('2025-02-01')" -c "create table ic_ta_202502 partition of ic_ta for values from ('2025-02-01') to ('2025-03-01')" -c "create table ic_ta_202503 partition of ic_ta for values from ('2025-03-01') to ('2025-04-01')" -c "insert into ic_ta (id, at, cust, amount) select g, date '2025-01-01' + ((g % 90) || ' days')::interval, g % 50, g % 500 from generate_series(1, 3000) g" -c "analyze ic_ta" > /dev/null
hints:
  - "pg_inherits lists a partitioned table's partitions, so one query over the parent and that list counts the whole tree."
  - "The name refused by the concurrent statement is free to use again, because the refusal created nothing."
  - "indisvalid in pg_index is the flag, and a case expression turns it into a sentence."
checks:
  - name: one primary key made four indexes
    run: cd /home/learner/lab/ic-lab/one && test -s tree.txt && cat tree.txt
    expect: |
      4 indexes for one primary key
  - name: and a concurrent build is refused
    run: cd /home/learner/lab/ic-lab/one && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  cannot create index on partitioned table "ic_ta" concurrently
  - name: the parent's index starts out incomplete
    run: cd /home/learner/lab/ic-lab/one && test -s invalid.txt && cat invalid.txt
    expect: |
      the parent index is not valid
  - name: and becomes valid when the last partition is attached
    run: cd /home/learner/lab/ic-lab/one && test -s valid.txt && cat valid.txt
    expect: |
      the parent index is valid
solution: |
  cd /home/learner/lab/ic-lab/one
  rm -f tree.txt refused.txt invalid.txt valid.txt
  psql -tAq -c "select count(*) || ' indexes for one primary key' from pg_index where indrelid = 'ic_ta'::regclass or indrelid in (select inhrelid from pg_inherits where inhparent = 'ic_ta'::regclass)" > tree.txt
  psql -tAq -c "create index concurrently ic_ta_amount_idx on ic_ta (amount)" 2>&1 | head -1 > refused.txt
  psql -q -c "create index ic_ta_amount_idx on only ic_ta (amount)" > /dev/null
  psql -tAq -c "select 'the parent index is ' || case when indisvalid then 'valid' else 'not valid' end from pg_index where indexrelid = 'ic_ta_amount_idx'::regclass" > invalid.txt
  psql -q -c "create index concurrently ic_ta_202501_amount_idx on ic_ta_202501 (amount)" > /dev/null
  psql -q -c "create index concurrently ic_ta_202502_amount_idx on ic_ta_202502 (amount)" > /dev/null
  psql -q -c "create index concurrently ic_ta_202503_amount_idx on ic_ta_202503 (amount)" > /dev/null
  psql -q -c "alter index ic_ta_amount_idx attach partition ic_ta_202501_amount_idx" -c "alter index ic_ta_amount_idx attach partition ic_ta_202502_amount_idx" -c "alter index ic_ta_amount_idx attach partition ic_ta_202503_amount_idx" > /dev/null
  psql -tAq -c "select 'the parent index is ' || case when indisvalid then 'valid' else 'not valid' end from pg_index where indexrelid = 'ic_ta_amount_idx'::regclass" > valid.txt
```

```task
id: ic-what-it-cannot-enforce
title: "What it cannot enforce"
goal: |
  A table `ic_tb` is partitioned by range on a date with three monthly partitions, three thousand rows of unique addresses, and a CHECK constraint on the parent named `ic_tb_amount_positive`. An ordinary table `ic_tc` holds the fifty customer numbers.

  Try to make the address column unique, find out what the constraint you are allowed to create actually guarantees, try to drop the parent's CHECK from one partition, and count what one foreign key declaration produces. Write four files.

  1. `nokey.txt` -- the first line of the error from a unique index on the address column alone.
  2. `twice.txt` -- the line `N rows with that address` after creating a unique index on the address and the date together and inserting the same address twice, once in January and once in February.
  3. `inherited.txt` -- the first line of the error from dropping `ic_tb_amount_positive` from the January partition.
  4. `fks.txt` -- the line `N foreign key constraints` after adding a foreign key from the parent's customer column to `ic_tc`, counting the constraint rows whose name begins with the one you gave.
folder: /home/learner/lab/ic-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists ic_tb cascade" -c "drop table if exists ic_tc cascade" -c "create table ic_tc (cust int primary key)" -c "insert into ic_tc select g from generate_series(0, 49) g" -c "create table ic_tb (id bigint not null, at date not null, cust int not null, email text not null, amount int not null default 0, primary key (id, at)) partition by range (at)" -c "create table ic_tb_202501 partition of ic_tb for values from ('2025-01-01') to ('2025-02-01')" -c "create table ic_tb_202502 partition of ic_tb for values from ('2025-02-01') to ('2025-03-01')" -c "create table ic_tb_202503 partition of ic_tb for values from ('2025-03-01') to ('2025-04-01')" -c "insert into ic_tb (id, at, cust, email, amount) select g, date '2025-01-01' + ((g % 90) || ' days')::interval, g % 50, 'user' || g || '@example.test', g % 500 from generate_series(1, 3000) g" -c "alter table ic_tb add constraint ic_tb_amount_positive check (amount >= 0)" -c "analyze ic_tb" > /dev/null
hints:
  - "Both inserts have to supply an identity value of their own, because the column is a plain bigint here."
  - "The two inserted rows land in different partitions, which is the whole point of the count."
  - "contype equal to the letter f in pg_constraint is a foreign key, and the per-partition copies are named after the one you declared."
checks:
  - name: a unique index needs the partition key
    run: cd /home/learner/lab/ic-lab/two && test -s nokey.txt && cat nokey.txt
    expect: |
      ERROR:  unique constraint on partitioned table must include all partitioning columns
  - name: and the one it allows is unique per partition
    run: cd /home/learner/lab/ic-lab/two && test -s twice.txt && cat twice.txt
    expect: |
      2 rows with that address
  - name: a partition cannot drop its parent's constraint
    run: cd /home/learner/lab/ic-lab/two && test -s inherited.txt && cat inherited.txt
    expect: |
      ERROR:  cannot drop inherited constraint "ic_tb_amount_positive" of relation "ic_tb_202501"
  - name: and one foreign key is four constraints
    run: cd /home/learner/lab/ic-lab/two && test -s fks.txt && cat fks.txt
    expect: |
      4 foreign key constraints
solution: |
  cd /home/learner/lab/ic-lab/two
  rm -f nokey.txt twice.txt inherited.txt fks.txt
  psql -tAq -c "create unique index ic_tb_email_uq on ic_tb (email)" 2>&1 | head -1 > nokey.txt
  psql -q -c "create unique index ic_tb_email_uq on ic_tb (email, at)" > /dev/null
  psql -q -c "insert into ic_tb (id, at, cust, email) values (900001, '2025-01-15', 1, 'twice@example.test')" -c "insert into ic_tb (id, at, cust, email) values (900002, '2025-02-15', 1, 'twice@example.test')" > /dev/null
  psql -tAq -c "select count(*) || ' rows with that address' from ic_tb where email = 'twice@example.test'" > twice.txt
  psql -tAq -c "alter table ic_tb_202501 drop constraint ic_tb_amount_positive" 2>&1 | head -1 > inherited.txt
  psql -q -c "alter table ic_tb add constraint ic_tb_cust_fk foreign key (cust) references ic_tc (cust)" > /dev/null
  psql -tAq -c "select count(*) || ' foreign key constraints' from pg_constraint where conname like 'ic_tb_cust_fk%' and contype = 'f'" > fks.txt
```

```task
id: ic-the-other-engines
title: "The other engines"
goal: |
  A MySQL table `ic_tm` is partitioned by range on a date with two partitions, an unpartitioned MySQL table `ic_tp` holds customer numbers, and a SQLite database `ic.db` in the task folder has two CHECK constrained tables under a view, each with a unique index on its address column.

  Find out what MySQL thinks of a foreign key and of a unique key on a partitioned table, then show that SQLite's per-table indexes give per-partition uniqueness, and write the trigger that would be needed to reach across tables. Write four files.

  1. `mfk.txt` -- the first line of the error from adding a foreign key on `ic_tm` that references `ic_tp`.
  2. `muq.txt` -- the first line of the error from adding a unique key on the address column of `ic_tm`.
  3. `scount.txt` -- the line `N rows with that address` from the view, after inserting the same address into both SQLite tables.
  4. `strig.txt` -- the error line from a third insert into the February table, after a BEFORE INSERT trigger on it has been created that aborts with the message `that address is already in another partition` when the address is already in the January table.
folder: /home/learner/lab/ic-lab/three
setup: |
  rm -f ic.db
  mysql learner -N -B --raw -e "drop table if exists ic_tm; drop table if exists ic_tp; create table ic_tp (cust int primary key) engine = innodb; create table ic_tm (id int not null, at date not null, email varchar(64) not null, primary key (id, at)) engine = innodb partition by range columns (at) (partition p1 values less than ('2025-02-01'), partition p2 values less than ('2025-03-01'));" > /dev/null
  sqlite3 ic.db "create table ic_jan (id integer primary key, at text not null check (at >= '2025-01-01' and at < '2025-02-01'), email text not null); create table ic_feb (id integer primary key, at text not null check (at >= '2025-02-01' and at < '2025-03-01'), email text not null); create unique index ic_jan_email on ic_jan (email); create unique index ic_feb_email on ic_feb (email); create view ic_all as select * from ic_jan union all select * from ic_feb;"
hints:
  - "Both MySQL errors arrive on standard error, so redirect it before taking the first line."
  - "The address has to go into both SQLite tables with a date each table's CHECK constraint accepts."
  - "A trigger body that selects raise(abort, ...) from the other table fires only when that select finds a row, and new.email is the address being inserted."
checks:
  - name: MySQL has no foreign keys on a partitioned table
    run: cd /home/learner/lab/ic-lab/three && test -s mfk.txt && cat mfk.txt
    expect: |
      ERROR 1506 (HY000) at line 1: Foreign keys are not yet supported in conjunction with partitioning
  - name: and the same unique key rule as PostgreSQL
    run: cd /home/learner/lab/ic-lab/three && test -s muq.txt && cat muq.txt
    expect: |
      ERROR 1503 (HY000) at line 1: A UNIQUE INDEX must include all columns in the table's partitioning function (prefixed columns are not considered).
  - name: SQLite indexes are per table, so the address is in both
    run: cd /home/learner/lab/ic-lab/three && test -s scount.txt && cat scount.txt
    expect: |
      2 rows with that address
  - name: and only a trigger reaches across them
    run: cd /home/learner/lab/ic-lab/three && test -s strig.txt && cat strig.txt
    expect: |
      Error: stepping, that address is already in another partition (19)
solution: |
  cd /home/learner/lab/ic-lab/three
  rm -f mfk.txt muq.txt scount.txt strig.txt
  mysql learner -N -B --raw -e "alter table ic_tm add constraint ic_tm_fk foreign key (id) references ic_tp (cust)" 2>&1 | head -1 > mfk.txt
  mysql learner -N -B --raw -e "alter table ic_tm add unique key ic_tm_email_uq (email)" 2>&1 | head -1 > muq.txt
  sqlite3 ic.db "insert into ic_jan (id, at, email) values (1, '2025-01-15', 'twice@example.test'); insert into ic_feb (id, at, email) values (2, '2025-02-15', 'twice@example.test');"
  sqlite3 ic.db "select count(*) || ' rows with that address' from ic_all where email = 'twice@example.test'" > scount.txt
  sqlite3 ic.db "create trigger ic_feb_email_global before insert on ic_feb begin select raise(abort, 'that address is already in another partition') from ic_jan where email = new.email; end;"
  sqlite3 ic.db "insert into ic_feb (id, at, email) values (3, '2025-02-20', 'twice@example.test')" 2>&1 | head -1 > strig.txt
```
