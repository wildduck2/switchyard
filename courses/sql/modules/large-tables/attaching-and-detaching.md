---
id: attaching-and-detaching
title: "Attaching and detaching partitions"
summary: "Moving a whole table into a partitioned table and out of it again. The verification scan and the constraint that skips it, the lock each operation takes, what DETACH CONCURRENTLY buys and what it refuses to do, and the index work hiding inside an ATTACH."
minutes: 50
objectives:
  - Attach an existing table as a partition and prove what the server checked
  - Skip the verification scan with a constraint the bound implies
  - Say which lock each form of attach and detach takes, and what it blocks
  - Detach a partition without blocking readers, and archive it afterwards
  - Have the indexes ready before the attach rather than after
---

The previous three lessons built partitions with CREATE TABLE PARTITION OF, which makes an empty partition in place. The two statements in this lesson move a whole table in and out of a partitioned table instead, and that is how partitioning is actually operated: next month arrives as a table you loaded at your leisure and then attached, and last year leaves as a table you detached and archived.

Both statements take locks, and one of them takes a lock that stops every reader of the parent. Knowing which is which is the difference between a partition rotation nobody notices and an outage at the top of the month. [[locking]] has the lock modes themselves; this lesson is about which ones these two statements take and why.

## A table that becomes a partition

```console runnable
$ psql -c "create table ad_e (id bigint not null, at date not null, cust int not null, primary key (id, at)) partition by range (at)" -c "create table ad_e_202501 partition of ad_e for values from ('2025-01-01') to ('2025-02-01')" -c "create table ad_e_202502 partition of ad_e for values from ('2025-02-01') to ('2025-03-01')" -c "insert into ad_e select g, '2025-01-01'::date + (g % 59), g % 50 from generate_series(1, 2000) g"
CREATE TABLE
CREATE TABLE
CREATE TABLE
INSERT 0 2000
```

Two months and two thousand rows, which is the table we will add to.

```console runnable
$ psql -c "create table ad_new (like ad_e)" -c "insert into ad_new select g, '2025-03-01'::date + (g % 31), g % 50 from generate_series(2001, 3000) g" -c "select count(*) || ' rows waiting in an ordinary table' from ad_new"
CREATE TABLE
INSERT 0 1000
                ?column?                
----------------------------------------
 1000 rows waiting in an ordinary table
(1 row)
```

An ordinary table, created with LIKE so its columns match, and loaded with a thousand rows of March. Nothing about it says partition: it is a table, and it could have been loaded over an hour by a slow job, indexed, checked and left alone.

```console runnable
$ psql -c "alter table ad_e attach partition ad_new for values from ('2025-03-01') to ('2025-04-01')" -c "select count(*) || ' partitions' from pg_inherits where inhparent = 'ad_e'::regclass" -c "select count(*) || ' rows through the parent' from ad_e"
ALTER TABLE
   ?column?   
--------------
 3 partitions
(1 row)

           ?column?           
------------------------------
 3000 rows through the parent
(1 row)
```

One statement and it is a partition. The parent went from two partitions to three and from two thousand rows to three thousand without a row being copied, because attaching a table does not move data: it changes the catalog so the parent treats that table as one of its partitions.

## What the attach did to the table

```console runnable
$ psql -c "select conname, contype, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'ad_new'::regclass" -c "alter table ad_new add primary key (id, at)"
      conname       | contype | pg_get_constraintdef 
--------------------+---------+----------------------
 ad_e_at_not_null   | n       | NOT NULL at
 ad_e_cust_not_null | n       | NOT NULL cust
 ad_e_id_not_null   | n       | NOT NULL id
 ad_new_pkey        | p       | PRIMARY KEY (id, at)
(4 rows)

ERROR:  multiple primary keys for table "ad_new" are not allowed
```

The attach did not only change the catalog entry for the table. It cloned the parent's primary key onto it, which is why the table now has a constraint named after itself and why adding a primary key by hand is refused. The three NOT NULL constraints came from LIKE, and in PostgreSQL 18 they are catalogued as constraints in their own right with the letter n, named after the parent they were copied from.

That cloning is worth knowing about in advance. If the parent has a primary key, a unique constraint or an index, the attach will make sure the new partition has a matching one, and making one is not free. The last section of the lesson is about doing that work before the attach instead of during it.

```console runnable
$ psql -c "select relispartition, pg_get_expr(relpartbound, oid) as bound from pg_class where relname = 'ad_new'"
 relispartition |                      bound                       
----------------+--------------------------------------------------
 t              | FOR VALUES FROM ('2025-03-01') TO ('2025-04-01')
(1 row)
```

The table is a partition now, with a bound printed back in the syntax that created it.

## The scan you are paying for

An attach has to prove that every row already in the table belongs in the range the bound names. There is no way to prove that from the catalog, so the server reads the table. On a thousand rows that is instant; on the two hundred million rows of an archive table it is minutes, and it holds a lock while it does it.

The server says so if you ask it to. Turning the message level down to debug1 makes the statement report what it decided to do, and the row counters say what it then did.

```console runnable
$ psql -c "alter table ad_e detach partition ad_new" > /dev/null; psql -c "select pg_stat_reset_single_table_counters('ad_new'::regclass)" > /dev/null; psql -c "set client_min_messages = debug1" -c "alter table ad_e attach partition ad_new for values from ('2025-03-01') to ('2025-04-01')"; psql -tAq -c "select 'the attach read ' || seq_tup_read || ' rows while verifying' from pg_stat_all_tables where relid = 'ad_new'::regclass"
SET
DEBUG:  verifying table "ad_new"
ALTER TABLE
the attach read 1000 rows while verifying
```

Verifying table, a thousand rows read. That is the scan, and it is the whole cost of the attach on a table with no indexes to build.

## The constraint that avoids it

The way out is to prove it in advance. If the table already carries a CHECK constraint that implies the partition bound, the server does not need to read the rows: a valid constraint is a proof about every row in the table, which is exactly what the scan was going to establish. [[constraints]] is where CHECK constraints are covered; here it is used as a receipt.

```console runnable
$ psql -c "alter table ad_e detach partition ad_new" -c "alter table ad_new add constraint ad_new_range check (at >= '2025-03-01' and at < '2025-04-01')" > /dev/null; psql -c "select pg_stat_reset_single_table_counters('ad_new'::regclass)" > /dev/null; psql -c "set client_min_messages = debug1" -c "alter table ad_e attach partition ad_new for values from ('2025-03-01') to ('2025-04-01')"; psql -tAq -c "select 'the attach read ' || seq_tup_read || ' rows while verifying' from pg_stat_all_tables where relid = 'ad_new'::regclass"
SET
DEBUG:  partition constraint for table "ad_new" is implied by existing constraints
ALTER TABLE
the attach read 0 rows while verifying
```

The message changed and the counter went to zero. The partition constraint is implied by existing constraints, no rows read, and the attach is now a catalog change and nothing more.

The cost did not disappear, of course: adding the CHECK constraint scanned the table. What changed is when. The scan happened while the table was private and nobody was waiting for it, rather than inside the ATTACH with the lock held. That is the whole technique, and it is the same move as the one in [[changing-a-live-schema]] for adding a validated constraint in two steps.

```console runnable
$ psql -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'ad_new'::regclass and contype = 'c'"
   conname    |                        pg_get_constraintdef                        
--------------+--------------------------------------------------------------------
 ad_new_range | CHECK (((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date)))
(1 row)
```

The constraint stays behind after the attach, where it is now redundant, because the partition bound says the same thing and is enforced by the same mechanism. Dropping it is safe and tidy, and keeping it costs an extra expression evaluated on every insert into that partition.

## What the attach refuses

```console runnable
$ psql -c "create table ad_x (like ad_e)" -c "insert into ad_x values (9001, '2025-05-15', 7)" -c "alter table ad_e attach partition ad_x for values from ('2025-04-01') to ('2025-05-01')"
CREATE TABLE
INSERT 0 1
ERROR:  partition constraint of relation "ad_x" is violated by some row
```

A row that does not belong. The message names the relation rather than the row, which is less helpful than the routing error of the first lesson, and finding the offending rows means a query against the table with the bound as its predicate.

```console runnable
$ psql -c "create table ad_x2 (id bigint not null, at date not null, cust int not null, note text)" -c "alter table ad_e attach partition ad_x2 for values from ('2025-05-01') to ('2025-06-01')"
CREATE TABLE
ERROR:  table "ad_x2" contains column "note" not found in parent "ad_e"
DETAIL:  The new partition may contain only the columns present in parent.
```

A column the parent does not have. The partition may have fewer constraints than the parent and different storage parameters, but not a column of its own, because the parent has to be able to describe every column of every partition.

```console runnable
$ psql -c "create table ad_x3 (id bigint not null, at date not null)" -c "alter table ad_e attach partition ad_x3 for values from ('2025-05-01') to ('2025-06-01')"
CREATE TABLE
ERROR:  child table is missing column "cust"
```

And a column the parent has that the table does not. The two shapes have to match exactly, which in practice means building the table with LIKE and not editing it afterwards.

## Detaching without blocking readers

Detaching is the operation you will plan a maintenance window for, until you learn that there are two forms and only one of them needs it.

The plain form takes an ACCESS EXCLUSIVE lock on the parent, which conflicts with every other lock there is, including the one a plain SELECT takes. A query that is already running holds its own lock, so the detach waits for it; every query that arrives while the detach is waiting queues behind the detach. One long report on the parent, and your partition rotation has stopped the application.

The concurrent form takes a weaker lock in two transactions, and because it needs two transactions it cannot run inside one.

```console runnable
$ printf 'begin;\nalter table ad_e detach partition ad_e_202501 concurrently;\n' | psql
BEGIN
ERROR:  ALTER TABLE ... DETACH CONCURRENTLY cannot run inside a transaction block
```

The error is specific and it is the first thing people meet when they try to put a detach in a migration script with a transaction around it.

```console runnable
$ psql -c "alter table ad_e detach partition ad_e_202501 concurrently" -c "select count(*) || ' partitions left' from pg_inherits where inhparent = 'ad_e'::regclass" -c "select count(*) || ' rows still in the detached table' from ad_e_202501"
ALTER TABLE
     ?column?      
-------------------
 2 partitions left
(1 row)

               ?column?                
---------------------------------------
 1053 rows still in the detached table
(1 row)
```

Outside a transaction block it works, and the table it leaves behind still holds its rows. That is the archive step: the oldest month is now an ordinary table with its own storage, which you can dump with the tools of [[backup-and-restore]], compress, move to another tablespace, or simply drop.

The two transactions are the reason for the weaker lock. The first marks the partition as being detached and waits for every transaction that might still see it as a partition to finish; the second finishes the job. If your session dies between the two, the partition is left half detached, and the way to finish it is the third form of the statement.

```console runnable
$ psql -c "alter table ad_e detach partition ad_e_202502 finalize"
ERROR:  cannot complete detaching partition "ad_e_202502"
DETAIL:  There's no pending concurrent detach.
```

There was nothing to finish here, which is what that message means. When there is, FINALIZE completes the detach that was interrupted, and until you run it the table is in a state where it is not quite a partition and not quite not.

```console runnable
$ psql -c "create table ad_e_def partition of ad_e default" -c "alter table ad_e detach partition ad_e_202502 concurrently" -c "drop table ad_e_def"
CREATE TABLE
ERROR:  cannot detach partitions concurrently when a default partition exists
DROP TABLE
```

One restriction worth knowing before you plan the rotation. A default partition would have to be scanned to work out which of its rows now belong in the range the detached partition is giving up, and the concurrent form cannot do that scan safely, so it refuses outright. A partitioned table with a default partition can only be detached from the slow way.

## The locks each one takes

Rather than take this on trust, look. A statement and a query against the lock table in the same transaction show what the statement is holding.

```console runnable
$ psql -c "alter table ad_e detach partition ad_new" > /dev/null; psql -c "alter table ad_e attach partition ad_new for values from ('2025-03-01') to ('2025-04-01'); select relation::regclass || ' ' || mode from pg_locks where relation in ('ad_e'::regclass, 'ad_new'::regclass) and locktype = 'relation' order by 1"
ALTER TABLE
           ?column?            
-------------------------------
 ad_e ShareUpdateExclusiveLock
 ad_new AccessExclusiveLock
(2 rows)
```

The attach takes SHARE UPDATE EXCLUSIVE on the parent, which does not conflict with reads or writes, and ACCESS EXCLUSIVE on the table being attached, which it owns anyway. An attach is therefore safe to run against a live parent: the parent is readable and writable throughout. The expensive part of an attach is the scan of the new partition, not the lock on the parent.

```console runnable
$ psql -c "alter table ad_e detach partition ad_new; select relation::regclass || ' ' || mode from pg_locks where relation in ('ad_e'::regclass, 'ad_new'::regclass) and locktype = 'relation' order by 1"
ALTER TABLE
          ?column?          
----------------------------
 ad_e AccessExclusiveLock
 ad_new AccessExclusiveLock
(2 rows)
```

The plain detach takes ACCESS EXCLUSIVE on both. That is the lock that stops readers, and the reason the concurrent form exists.

## What a detached table is

```console runnable
$ psql -c "select relispartition, relpartbound is null as no_bound from pg_class where relname = 'ad_new'" -c "select conname, contype from pg_constraint where conrelid = 'ad_new'::regclass order by conname"
 relispartition | no_bound 
----------------+----------
 f              | t
(1 row)

      conname       | contype 
--------------------+---------
 ad_e_at_not_null   | n
 ad_e_cust_not_null | n
 ad_e_id_not_null   | n
 ad_new_pkey        | p
 ad_new_range       | c
(5 rows)
```

Not a partition, no bound, and still carrying everything that was put on it: the cloned primary key, the NOT NULL constraints, and the CHECK constraint we added. Nothing about the detached table says where it came from, which means re-attaching it later is an ordinary attach, and if you kept the CHECK constraint it is an attach with no scan.

## Indexes come with the partition

An index on a partitioned table is a partitioned index: the parent has one, each partition has one, and the parent's exists only to tie the others together. [[indexes]] has the ordinary rules; this is what they look like over a partitioned table. When a table is attached, the server has to end up with that arrangement, and there are two ways it can get there.

```console runnable
$ psql -c "create index ad_e_cust_idx on ad_e (cust)" -c "create table ad_i (like ad_e)" -c "create index ad_i_cust_idx on ad_i (cust)" -c "insert into ad_i select g, '2025-04-01'::date + (g % 30), g % 50 from generate_series(5001, 5500) g"
CREATE INDEX
CREATE TABLE
CREATE INDEX
INSERT 0 500
```

An index on the parent, which built one on each existing partition, and a new table with an index of its own that matches it.

```console runnable
$ B=$(psql -tAq -c "select relfilenode from pg_class where relname = 'ad_i_cust_idx'"); psql -c "alter table ad_e attach partition ad_i for values from ('2025-04-01') to ('2025-05-01')"; A=$(psql -tAq -c "select relfilenode from pg_class where relname = 'ad_i_cust_idx'"); test "$B" = "$A" && echo "the index kept its own file, so it was adopted rather than rebuilt"
ALTER TABLE
the index kept its own file, so it was adopted rather than rebuilt
```

The index file did not change, which means the server adopted the existing index rather than building a new one. That is the win: on a large table, building the index is the expensive part of the attach, and building it before the attach costs the same CPU without the lock.

```console runnable
$ psql -c "select inhrelid::regclass || ' belongs to ' || inhparent::regclass as index_tree from pg_inherits where inhparent = 'ad_e_cust_idx'::regclass order by 1"
                  index_tree                   
-----------------------------------------------
 ad_e_202502_cust_idx belongs to ad_e_cust_idx
 ad_i_cust_idx belongs to ad_e_cust_idx
(2 rows)
```

The catalog shows the arrangement: each partition's index belongs to the index on the parent, exactly as each partition belongs to the parent.

```console runnable
$ psql -tAq -c "select count(*) || ' indexes on it before' from pg_index where indrelid = 'ad_new'::regclass"; psql -c "alter table ad_e attach partition ad_new for values from ('2025-03-01') to ('2025-04-01')"; psql -tAq -c "select count(*) || ' indexes on it after' from pg_index where indrelid = 'ad_new'::regclass"
1 indexes on it before
ALTER TABLE
2 indexes on it after
```

And this is what happens when the matching index is missing. The attach built it, which on a thousand rows is nothing and on a hundred million rows is the thing that made your maintenance window too short. Create every index the parent has on the table first, with the same columns in the same order, and the attach has nothing left to build.

```console runnable
$ psql -c "select inhrelid::regclass as partition, pg_get_expr(relpartbound, inhrelid) as bound from pg_inherits join pg_class on oid = inhrelid where inhparent = 'ad_e'::regclass order by 1"
  partition  |                      bound                       
-------------+--------------------------------------------------
 ad_e_202502 | FOR VALUES FROM ('2025-02-01') TO ('2025-03-01')
 ad_new      | FOR VALUES FROM ('2025-03-01') TO ('2025-04-01')
 ad_i        | FOR VALUES FROM ('2025-04-01') TO ('2025-05-01')
(3 rows)
```

Three partitions, tiled, after all that moving in and out.

## MySQL

MySQL has no ATTACH and no DETACH. What it has is EXCHANGE PARTITION, which swaps the contents of a partition with an ordinary table of identical structure, and that one statement covers both jobs: exchange with an empty table to empty the partition into it, and exchange with a loaded table to fill the partition from it.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 20000; create table ad_m (id int not null, at date not null, cust int not null, primary key (id, at)) engine = innodb partition by range columns(at) (partition p202501 values less than ('2025-02-01'), partition p202502 values less than ('2025-03-01'), partition pmax values less than (maxvalue)); insert into ad_m (id, at, cust) select g, date_add('2025-01-01', interval (g mod 59) day), g mod 50 from (with recursive s (g) as (select 1 union all select g + 1 from s where g < 2000) select g from s) t; select count(*) from ad_m partition (p202501);"
1053
```

Three partitions and two thousand rows, with a thousand and fifty-three of them in January.

```console runnable
$ mysql learner -N -B --raw -e "create table ad_ms like ad_m; select count(*) from information_schema.partitions where table_schema = 'learner' and table_name = 'ad_ms' and partition_name is not null;"
3
```

The table to exchange with has to be identical in structure and must not be partitioned, and CREATE TABLE LIKE copies the partitioning clause along with everything else, so the copy arrives with three partitions of its own.

```console runnable
$ mysql learner -N -B --raw -e "alter table ad_ms remove partitioning; select count(*) from information_schema.partitions where table_schema = 'learner' and table_name = 'ad_ms' and partition_name is not null;"
0
```

Removing the partitioning leaves one ordinary table, which is what EXCHANGE PARTITION requires.

```console runnable
$ mysql learner -N -B --raw -e "alter table ad_m exchange partition p202501 with table ad_ms; select 'in the partition', count(*) from ad_m partition (p202501) union all select 'in the plain table', count(*) from ad_ms;"
in the partition	0
in the plain table	1053
```

The exchange is instant and it swapped both ways: the partition is empty and the plain table holds the rows that were in it. Dropping the partition afterwards is the archive, and the rows are already outside the partitioned table.

```console runnable
$ mysql learner -N -B --raw -e "insert into ad_ms (id, at, cust) values (9001, '2025-03-15', 7); alter table ad_m exchange partition p202501 with table ad_ms;"
ERROR 1737 (HY000) at line 1: Found a row that does not match the partition
```

The same rule as PostgreSQL applies in the other direction. A row in the plain table that would not belong in the partition stops the exchange, and MySQL words it as a row that does not match. There is a WITHOUT VALIDATION clause that skips the check, and it does what it says, including leaving rows in a partition that cannot be reached through the partition key.

```console runnable
$ mysql learner -N -B --raw -e "alter table ad_m add partition (partition p202503 values less than ('2025-04-01'));"
ERROR 1493 (HY000) at line 1: VALUES LESS THAN value must be strictly increasing for each partition
```

Adding a partition is where the MySQL model and the PostgreSQL model really differ. Ceilings have to increase, and the last partition here has the highest ceiling there is, so there is nowhere to add. You cannot add a partition after MAXVALUE.

```console runnable
$ mysql learner -N -B --raw -e "alter table ad_m reorganize partition pmax into (partition p202503 values less than ('2025-04-01'), partition pmax values less than (maxvalue)); select partition_name, partition_description from information_schema.partitions where table_schema = 'learner' and table_name = 'ad_m' order by partition_ordinal_position;"
p202501	'2025-02-01'
p202502	'2025-03-01'
p202503	'2025-04-01'
pmax	MAXVALUE
```

The way out is REORGANIZE PARTITION, which splits one partition into several and is a copy of the rows rather than a catalog change. That is the cost of the tidier model: a MAXVALUE partition is easy to have and expensive to split, and a plan that adds next month before next month arrives avoids ever needing it.

## SQLite

The imitation of the previous lessons is a table per range under a view that unions them. Attaching and detaching, in that pattern, is editing the view.

```console runnable
$ sqlite3 ad.db "create table ad_jan (id int, at text not null check (at >= '2025-01-01' and at < '2025-02-01')); create table ad_feb (id int, at text not null check (at >= '2025-02-01' and at < '2025-03-01')); create table ad_mar (id int, at text not null check (at >= '2025-03-01' and at < '2025-04-01')); insert into ad_jan values (1, '2025-01-10'), (2, '2025-01-20'); insert into ad_feb values (3, '2025-02-10'); insert into ad_mar values (4, '2025-03-10'); create view ad_all as select * from ad_jan union all select * from ad_feb; select count(*) from ad_all;"
3
```

Three tables, two of them in the view, so the view holds three of the four rows.

```console runnable
$ sqlite3 ad.db "begin; drop view ad_all; create view ad_all as select * from ad_jan union all select * from ad_feb union all select * from ad_mar; commit; select count(*) from ad_all;"
4
```

Adding the third table to the view is a drop and a create inside one transaction, which is instantaneous and atomic because SQLite DDL is transactional and a view is nothing but text. In this one respect the imitation is better than the real thing: there is no lock on any data and no scan of anything.

```console runnable
$ sqlite3 ad.db "begin; drop view ad_all; create view ad_all as select * from ad_feb union all select * from ad_mar; commit; select 'through the view', count(*) from ad_all; select 'still in the table', count(*) from ad_jan;"
through the view|2
still in the table|2
```

And removing it again is the same edit in reverse, with the table left behind holding its rows. The parallel to DETACH is exact, and so is the next step of the archive.

```console runnable
$ sqlite3 ad.db ".backup main ad_arch.db" && sqlite3 ad.db "attach database 'ad_arch.db' as arch; select 'the archive file holds', count(*) from arch.ad_jan; detach database arch; select 'and the live file still holds', count(*) from ad_jan;"
the archive file holds|2
and the live file still holds|2
```

Which is the other sense of attaching in SQLite, and the one the keyword is actually used for. A partition in this pattern can be a table in a different file, and a file is attached with ATTACH DATABASE and read as a schema of its own. Archiving January means copying its table into another file and dropping it here, after which the archive is one file you can move anywhere and still read with the same tools.

## What to remember

Attaching a table as a partition moves no rows. It changes the catalog, verifies that the rows already in the table belong in the bound, and makes the partition's indexes match the parent's.

The verification is a full scan of the table, and a CHECK constraint that implies the bound removes it. With debug1 the server tells you which of the two it did.

The attach also clones the parent's primary key and builds any index the parent has that the table lacks. Create those first, with the same columns in the same order, and the attach has nothing left to do.

An attach takes SHARE UPDATE EXCLUSIVE on the parent, so the parent stays readable and writable throughout.

A plain detach takes ACCESS EXCLUSIVE on the parent, which blocks every reader. DETACH PARTITION CONCURRENTLY takes a weaker lock, cannot run inside a transaction block, and refuses to run at all when the table has a default partition. An interrupted concurrent detach is completed with FINALIZE.

A detached table is an ordinary table with its own storage, holding its rows and keeping the constraints that were put on it. That is what makes it an archive.

MySQL has EXCHANGE PARTITION instead of both statements, which swaps a partition's contents with an identically structured unpartitioned table and refuses when a row would not belong. It cannot add a partition after a MAXVALUE partition, so splitting one with REORGANIZE PARTITION is the only way, and that copies rows.

SQLite has neither. In the tables-and-a-view pattern, attaching and detaching is editing the view, which is atomic and free, and the archive step is a second database file read with ATTACH DATABASE.
```quiz
id: ad-q1
question: An ALTER TABLE attached a thousand-row table to a partitioned table, and the parent went from two thousand rows to three thousand. How many rows were copied?
options:
  - text: None; the attach changed the catalog so the parent treats that table as one of its partitions
    correct: true
  - text: A thousand, from the table into the parent's storage
    why: The parent has no storage of its own. Every row of a partitioned table lives in a partition, and this table became one.
  - text: Three thousand, because the parent was rewritten to include them
    why: Nothing was rewritten. An attach is a catalog operation plus a check.
  - text: None, but the table was rewritten in place to match the parent's layout
    why: The layout already matched, which is what the column checks are about. No rewrite happens either way.
explain: Attaching is how a table becomes a partition, and it moves no data. What it costs is the verification of the rows already there and any index the parent has that the table lacks.
```
```quiz
id: ad-q2
question: With the message level at debug1, an attach printed that it was verifying the table and the row counter showed a thousand rows read. What was it verifying?
options:
  - text: That every row already in the table falls inside the bound the attach names
    correct: true
  - text: That the table has the same columns as the parent
    why: That is checked from the catalog and needs no rows. A mismatch is reported before any scan.
  - text: That the rows do not violate the parent's primary key
    why: Uniqueness is enforced per partition, so rows in a new partition cannot collide with rows in another one.
  - text: That the table is not already a partition of something else
    why: One catalog lookup answers that. The scan exists because no catalog entry can prove where a thousand rows fall.
explain: A partition's bound is a constraint on every row in it, so the server has to establish that it holds before it can believe it. With no proof available, the only way is to read the rows.
```
```quiz
id: ad-q3
question: With a CHECK constraint on the table that implies the bound, the same attach read zero rows. What happened to the work?
options:
  - text: It moved earlier; adding the constraint scanned the table, outside the attach and outside its lock
    correct: true
  - text: It disappeared, because the constraint makes the check unnecessary
    why: The check is still necessary. It was performed when the constraint was added and validated.
  - text: The server trusted the constraint without validating it
    why: The constraint was validated when it was created. An unvalidated constraint would not be accepted as proof.
  - text: The attach deferred the check until the first query
    why: Nothing is deferred. The proof already exists, which is why there is nothing left to do.
explain: A valid CHECK constraint is a proof about every row in the table, which is exactly what the verification scan was going to establish. The scan still happened, at a moment of your choosing.
```
```quiz
id: ad-q4
question: After attaching a table created with LIKE, adding a primary key to it failed with a complaint about multiple primary keys. Where did the first one come from?
options:
  - text: The attach cloned the parent's primary key onto the new partition
    correct: true
  - text: LIKE copied it from the parent
    why: A plain LIKE copies columns and NOT NULL constraints. Indexes and keys need INCLUDING clauses.
  - text: The table had an implicit key on its first column
    why: There is no such thing. A table without a declared key has none.
  - text: The insert created one when it loaded the rows
    why: Loading rows creates nothing. The key appeared when the table became a partition.
explain: A partitioned table's key is enforced by a per-partition index, so every partition has to have one. The attach makes sure of it, and making one is work the attach does under its lock.
```
```quiz
id: ad-q5
question: The lock table showed the attach holding SHARE UPDATE EXCLUSIVE on the parent and ACCESS EXCLUSIVE on the table being attached. What does that mean for the application?
options:
  - text: The parent stays readable and writable throughout the attach
    correct: true
  - text: Readers of the parent are blocked until the attach finishes
    why: That is the plain detach, which takes ACCESS EXCLUSIVE on the parent. This lock does not conflict with reads or writes.
  - text: Writers of the parent are blocked but readers are not
    why: SHARE UPDATE EXCLUSIVE conflicts with schema changes and vacuums, not with ordinary writes.
  - text: Nothing is blocked, since neither lock conflicts with anything
    why: ACCESS EXCLUSIVE on the attached table blocks everything on that table, which is fine while it is still private.
explain: An attach is safe to run against a live parent. The cost to plan for is the scan and the index build on the new partition, not the lock on the parent.
```
```quiz
id: ad-q6
question: DETACH PARTITION CONCURRENTLY fails inside a transaction block. Why can it not be made to work there?
options:
  - text: It runs in two transactions, waiting between them for anything still treating the table as a partition
    correct: true
  - text: It takes a lock that cannot be held across a transaction boundary
    why: Its weaker lock is a consequence of the two-transaction design rather than the cause of the restriction.
  - text: It commits as soon as it succeeds and would break the enclosing transaction's atomicity
    why: Plenty of statements commit nothing and still work in a transaction. This one needs two commits of its own.
  - text: Concurrent operations are never allowed in an explicit transaction
    why: Most are. CREATE INDEX CONCURRENTLY shares this restriction for the same reason, but it is a property of these statements, not of transactions.
explain: Waiting for other transactions to finish means the statement's own first transaction has to commit so they can see it. A transaction cannot wait for transactions that are waiting for it.
```
```quiz
id: ad-q7
question: What is DETACH PARTITION FINALIZE for?
options:
  - text: Completing a concurrent detach that was interrupted between its two transactions
    correct: true
  - text: Making a detach permanent so it cannot be rolled back
    why: A committed detach is already permanent. There is no second step for a plain detach.
  - text: Dropping the detached table once you no longer need it
    why: The detached table is an ordinary table and DROP TABLE drops it.
  - text: Removing the leftover constraints from a detached table
    why: Those are ordinary constraints and ALTER TABLE drops them.
explain: Between the two transactions the partition is in a transitional state. FINALIZE is how you finish the job when the session that started it died, and it complains clearly when there is nothing to finish.
```
```quiz
id: ad-q8
question: A concurrent detach was refused because the table has a default partition. What would the server have had to do?
options:
  - text: Work out which rows in the default partition now belong in the range being given up, which needs a scan it cannot do safely in two steps
    correct: true
  - text: Move the detached partition's rows into the default partition
    why: The detached partition keeps its rows. That is the point of detaching rather than dropping.
  - text: Rebuild the default partition's indexes
    why: Nothing about the default partition's indexes changes when another partition leaves.
  - text: Take an exclusive lock on the default partition, which concurrent operations are not allowed to do
    why: The restriction is about the scan the change implies, not about the lock on that one table.
explain: After the detach, the range the partition covered belongs to the default partition, so rows in that range would have to be allowed in it. Proving that without blocking writers is what the concurrent form cannot do.
```
```quiz
id: ad-q9
question: In MySQL, adding a partition to a table whose last partition has a ceiling of MAXVALUE was refused, and REORGANIZE PARTITION worked. What is the difference in cost?
options:
  - text: The reorganize copies the rows of the partition it splits, where adding a partition would have copied nothing
    correct: true
  - text: There is none; reorganize is the spelling MySQL prefers
    why: Adding is a catalog change. Reorganizing rewrites the partitions it names.
  - text: The reorganize takes a weaker lock
    why: It takes at least as strong a lock and does far more work while holding it.
  - text: The reorganize has to be run on each partition in turn
    why: One statement names the partition to split and the partitions to split it into.
explain: Ceilings have to increase, so there is no room after MAXVALUE. Splitting it is the only way, and it moves rows. A rotation that creates next month before next month arrives never needs it.
```
```mistakes
- claim: Attaching a table copies its rows into the partitioned table.
  reality: It moves nothing. The parent went from two thousand rows to three thousand because a table with a thousand rows became one of its partitions.
- claim: An attach is instant because it is just a catalog change.
  reality: It verifies every row against the bound and builds any index the parent has that the table lacks. On a large table both are measured in minutes.
- claim: A CHECK constraint makes the verification work disappear.
  reality: It moves the scan to the moment the constraint was added, which is before the lock and outside the maintenance window.
- claim: The partition can have an extra column as long as the parent's columns are all there.
  reality: A column the parent does not have is refused, because the parent has to describe every column of every partition.
- claim: Detaching is cheap, since dropping a partition is cheap.
  reality: The plain detach takes ACCESS EXCLUSIVE on the parent, which blocks every reader of every partition until it finishes.
- claim: A detach belongs in a migration script wrapped in a transaction.
  reality: The concurrent form refuses to run in one, because it needs two transactions of its own.
- claim: An interrupted concurrent detach leaves the partition attached.
  reality: It leaves it half detached, and FINALIZE is what completes the job.
- claim: DETACH PARTITION CONCURRENTLY always works.
  reality: Not on a table with a default partition. There it refuses, and the plain form is the only one available.
- claim: Create the indexes on the new partition after attaching it, when it is part of the table.
  reality: Then the attach builds them while holding its lock. Create them first with the same columns in the same order and the attach adopts them.
- claim: MySQL EXCHANGE PARTITION just swaps two tables, so anything can go in.
  reality: It refuses a row that would not belong in the partition, and the clause that skips the check will happily leave unreachable rows behind.
```
## Practice

```task
id: ad-attach-a-table
title: "Attach a table"
goal: |
  A table `aq_a` is partitioned by range on a date column `at`, with monthly partitions for January and February 2025 and two thousand rows across them, and the primary key is the pair of the identity column and the date. Beside it, an ordinary table `aq_n` was created with LIKE and loaded with a thousand rows of March 2025.

  Attach `aq_n` as the March partition, with the message level turned down so the server says what it did, and then read the catalog for what the attach changed. Write four files.

  1. `verify.txt` -- the debug line about verifying the table, printed by the attach itself.
  2. `attached.txt` -- the bound of `aq_n` as the catalog prints it.
  3. `rows.txt` -- the line `the parent now holds N rows`.
  4. `cloned.txt` -- the name of the primary key constraint that now exists on `aq_n`.
folder: /home/learner/lab/ad-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists aq_a cascade" -c "drop table if exists aq_n cascade" > /dev/null
  psql -q -c "create table aq_a (id bigint not null, at date not null, cust int not null, primary key (id, at)) partition by range (at)" -c "create table aq_a_202501 partition of aq_a for values from ('2025-01-01') to ('2025-02-01')" -c "create table aq_a_202502 partition of aq_a for values from ('2025-02-01') to ('2025-03-01')" -c "insert into aq_a select g, '2025-01-01'::date + (g % 59), g % 50 from generate_series(1, 2000) g" > /dev/null
  psql -q -c "create table aq_n (like aq_a)" -c "insert into aq_n select g, '2025-03-01'::date + (g % 31), g % 50 from generate_series(2001, 3000) g" > /dev/null
hints:
  - "client_min_messages set to debug1 in the same psql invocation as the attach makes it report what it decided."
  - "The debug lines go to standard error, and the attach prints more than one of them, so redirect and pick the one about verifying."
  - "pg_get_expr over relpartbound prints a bound back in the syntax that created it."
checks:
  - name: the attach verified the rows
    run: cd /home/learner/lab/ad-lab/one && test -s verify.txt && cat verify.txt
    expect: |
      DEBUG:  verifying table "aq_n"
  - name: the table is a partition with a bound
    run: cd /home/learner/lab/ad-lab/one && test -s attached.txt && cat attached.txt
    expect: |
      FOR VALUES FROM ('2025-03-01') TO ('2025-04-01')
  - name: and its rows arrived without being copied
    run: cd /home/learner/lab/ad-lab/one && test -s rows.txt && cat rows.txt
    expect: |
      the parent now holds 3000 rows
  - name: the attach cloned the parent's key
    run: cd /home/learner/lab/ad-lab/one && test -s cloned.txt && cat cloned.txt
    expect: |
      aq_n_pkey
solution: |
  cd /home/learner/lab/ad-lab/one
  rm -f verify.txt attached.txt rows.txt cloned.txt
  psql -c "set client_min_messages = debug1" -c "alter table aq_a attach partition aq_n for values from ('2025-03-01') to ('2025-04-01')" 2>&1 | grep "verifying" > verify.txt
  psql -tAq -c "select pg_get_expr(relpartbound, oid) from pg_class where relname = 'aq_n'" > attached.txt
  psql -tAq -c "select 'the parent now holds ' || count(*) || ' rows' from aq_a" > rows.txt
  psql -tAq -c "select conname from pg_constraint where conrelid = 'aq_n'::regclass and contype = 'p'" > cloned.txt
```

```task
id: ad-attach-free-detach-safely
title: "Attach for free and detach safely"
goal: |
  A table `aq_b` is partitioned the same way, with January and February partitions and two thousand rows, and an ordinary table `aq_c` holds a thousand rows of March 2025 and already has the primary key the parent has.

  Make the attach cost nothing, read the lock it takes, and then detach the January partition the way that does not block readers. Write four files.

  1. `implied.txt` -- two lines, the debug line saying the partition constraint is implied by existing constraints, and the line `the attach read N rows`, where the number comes from the rows read sequentially from `aq_c` during the attach.
  2. `locks.txt` -- the lock modes the attach holds on the parent and on the table, as `relation mode` lines in sorted order, read from the lock table in the same transaction as the attach.
  3. `intx.txt` -- the error line from attempting a concurrent detach inside a transaction block.
  4. `archive.txt` -- two lines, `the detached table still holds N rows` and `and it is no longer a partition: true`, after a concurrent detach of the January partition.
folder: /home/learner/lab/ad-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists aq_b cascade" -c "drop table if exists aq_b_202501 cascade" -c "drop table if exists aq_c cascade" > /dev/null
  psql -q -c "create table aq_b (id bigint not null, at date not null, cust int not null, primary key (id, at)) partition by range (at)" -c "create table aq_b_202501 partition of aq_b for values from ('2025-01-01') to ('2025-02-01')" -c "create table aq_b_202502 partition of aq_b for values from ('2025-02-01') to ('2025-03-01')" -c "insert into aq_b select g, '2025-01-01'::date + (g % 59), g % 50 from generate_series(1, 2000) g" > /dev/null
  psql -q -c "create table aq_c (like aq_b)" -c "alter table aq_c add primary key (id, at)" -c "insert into aq_c select g, '2025-03-01'::date + (g % 31), g % 50 from generate_series(2001, 3000) g" > /dev/null
hints:
  - "A CHECK constraint whose condition implies the bound is what the server looks for, and it has to be added and validated before the attach."
  - "Reset the counters for the table in a psql invocation of its own, so the previous statement's counters have already been flushed."
  - "Two statements in one psql -c string run in the same transaction, so a query against pg_locks after the statement sees what it holds."
checks:
  - name: the attach read nothing
    run: cd /home/learner/lab/ad-lab/two && test -s implied.txt && cat implied.txt
    expect: |
      DEBUG:  partition constraint for table "aq_c" is implied by existing constraints
      the attach read 0 rows
  - name: and did not lock the parent against readers
    run: cd /home/learner/lab/ad-lab/two && test -s locks.txt && cat locks.txt
    expect: |
      aq_b ShareUpdateExclusiveLock
      aq_c AccessExclusiveLock
  - name: a concurrent detach refuses a transaction block
    run: cd /home/learner/lab/ad-lab/two && test -s intx.txt && cat intx.txt
    expect: |
      ERROR:  ALTER TABLE ... DETACH CONCURRENTLY cannot run inside a transaction block
  - name: and leaves an ordinary table holding its rows
    run: cd /home/learner/lab/ad-lab/two && test -s archive.txt && cat archive.txt
    expect: |
      the detached table still holds 1053 rows
      and it is no longer a partition: true
solution: |
  cd /home/learner/lab/ad-lab/two
  rm -f implied.txt locks.txt intx.txt archive.txt
  psql -q -c "alter table aq_c add constraint aq_c_range check (at >= '2025-03-01' and at < '2025-04-01')" > /dev/null
  psql -c "select pg_stat_reset_single_table_counters('aq_c'::regclass)" > /dev/null
  psql -c "set client_min_messages = debug1" -c "alter table aq_b attach partition aq_c for values from ('2025-03-01') to ('2025-04-01')" 2>&1 | grep "^DEBUG" > implied.txt
  psql -tAq -c "select 'the attach read ' || seq_tup_read || ' rows' from pg_stat_all_tables where relid = 'aq_c'::regclass" >> implied.txt
  psql -q -c "alter table aq_b detach partition aq_c" > /dev/null
  psql -tAq -c "alter table aq_b attach partition aq_c for values from ('2025-03-01') to ('2025-04-01'); select relation::regclass || ' ' || mode from pg_locks where relation in ('aq_b'::regclass, 'aq_c'::regclass) and locktype = 'relation' order by 1" > locks.txt
  printf 'begin;\nalter table aq_b detach partition aq_b_202501 concurrently;\n' | psql 2>&1 | grep "^ERROR" > intx.txt
  psql -q -c "alter table aq_b detach partition aq_b_202501 concurrently" > /dev/null
  psql -tAq -c "select 'the detached table still holds ' || count(*) || ' rows' from aq_b_202501" > archive.txt
  psql -tAq -c "select 'and it is no longer a partition: ' || not relispartition from pg_class where relname = 'aq_b_202501'" >> archive.txt
```

```task
id: ad-the-other-engines
title: "The other engines"
goal: |
  A MySQL table `aq_m` is partitioned by range columns on a date with partitions for January and February 2025 and a final partition whose ceiling is MAXVALUE, holding two thousand rows. A SQLite database `aq.db` holds two tables with CHECK constraints on their date column and a view over the first of them only.

  Empty the January partition into an ordinary table, meet the two refusals MySQL has in this area, and add a table to the SQLite view. Write four files.

  1. `mex.txt` -- the line `the partition holds N and the plain table holds N`, after exchanging the January partition with an unpartitioned copy of the table.
  2. `merr.txt` -- the error from exchanging again once a row that does not belong has been added to the plain table, with the text `at line 1` removed.
  3. `madd.txt` -- the error from adding a partition for March, with the same text removed.
  4. `slite.txt` -- the line `the view held N rows and then N`, from the row count through the view before and after adding the second table to it.
folder: /home/learner/lab/ad-lab/three
setup: |
  rm -f aq.db
  mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 20000; drop table if exists aq_m; drop table if exists aq_ms; create table aq_m (id int not null, at date not null, cust int not null, primary key (id, at)) engine = innodb partition by range columns(at) (partition p202501 values less than ('2025-02-01'), partition p202502 values less than ('2025-03-01'), partition pmax values less than (maxvalue)); insert into aq_m (id, at, cust) select g, date_add('2025-01-01', interval (g mod 59) day), g mod 50 from (with recursive s (g) as (select 1 union all select g + 1 from s where g < 2000) select g from s) t;" > /dev/null
  sqlite3 aq.db "create table aq_jan (id int, at text not null check (at >= '2025-01-01' and at < '2025-02-01')); create table aq_feb (id int, at text not null check (at >= '2025-02-01' and at < '2025-03-01')); insert into aq_jan values (1, '2025-01-10'), (2, '2025-01-20'); insert into aq_feb values (3, '2025-02-10'); create view aq_all as select * from aq_jan;"
hints:
  - "CREATE TABLE LIKE copies the partitioning clause too, and EXCHANGE PARTITION needs a table with no partitioning at all."
  - "The counts can be read in the same statement with scalar subqueries and concat."
  - "A view is replaced by dropping it and creating it again, which SQLite will do inside one transaction."
checks:
  - name: the exchange emptied the partition
    run: cd /home/learner/lab/ad-lab/three && test -s mex.txt && cat mex.txt
    expect: |
      the partition holds 0 and the plain table holds 1053
  - name: and refuses a row that does not belong
    run: cd /home/learner/lab/ad-lab/three && test -s merr.txt && cat merr.txt
    expect: |
      ERROR 1737 (HY000): Found a row that does not match the partition
  - name: nothing can be added after MAXVALUE
    run: cd /home/learner/lab/ad-lab/three && test -s madd.txt && cat madd.txt
    expect: |
      ERROR 1493 (HY000): VALUES LESS THAN value must be strictly increasing for each partition
  - name: and in SQLite attaching is editing the view
    run: cd /home/learner/lab/ad-lab/three && test -s slite.txt && cat slite.txt
    expect: |
      the view held 2 rows and then 3
solution: |
  cd /home/learner/lab/ad-lab/three
  rm -f mex.txt merr.txt madd.txt slite.txt
  mysql learner -N -B --raw -e "create table aq_ms like aq_m; alter table aq_ms remove partitioning;" > /dev/null
  mysql learner -N -B --raw -e "alter table aq_m exchange partition p202501 with table aq_ms; select concat('the partition holds ', (select count(*) from aq_m partition (p202501)), ' and the plain table holds ', (select count(*) from aq_ms));" > mex.txt
  mysql learner -N -B --raw -e "insert into aq_ms (id, at, cust) values (9001, '2025-03-15', 7); alter table aq_m exchange partition p202501 with table aq_ms;" 2>&1 | sed -E 's/ at line 1//' > merr.txt
  mysql learner -N -B --raw -e "alter table aq_m add partition (partition p202503 values less than ('2025-04-01'));" 2>&1 | sed -E 's/ at line 1//' > madd.txt
  A=$(sqlite3 aq.db "select count(*) from aq_all")
  sqlite3 aq.db "begin; drop view aq_all; create view aq_all as select * from aq_jan union all select * from aq_feb; commit;"
  B=$(sqlite3 aq.db "select count(*) from aq_all")
  echo "the view held $A rows and then $B" > slite.txt
```
