---
id: rewriting-a-table-online
title: "Rewriting a table online"
summary: "Why a table keeps the space its dead rows used, what a plain VACUUM gives back and what it does not, and the two ways to get the file smaller. VACUUM FULL with the lock it takes, and the copy-triggers-and-swap rewrite that takes none."
minutes: 55
objectives:
  - Measure bloat rather than guessing at it
  - Say what a plain VACUUM returns to the table and what it returns to the operating system
  - Name the lock VACUUM FULL takes and show what it does to a reader
  - Rewrite a bloated table with a copy, a trigger and a rename, with no long lock
  - Reclaim an index on its own, and say when VACUUM FULL is the right answer anyway
---

A table that has been updated for a year is larger than the rows in it. Every update writes a new version of the row and leaves the old one behind, and when the old versions are finally dead the space they used stays in the file. [[mvcc-and-vacuum]] explains why that is how it works; this lesson is about getting the space back.

There are two ways. One is a single statement that rewrites the table while holding a lock that stops every reader. The other is a copy, a trigger and a rename, which takes about a dozen steps and no long lock. Knowing both, and knowing which one a given table deserves, is the whole of the lesson.

## Fifteen megabytes becomes forty-five

```console runnable
$ psql -c "create table bt_e (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into bt_e select g, g % 500, 'row ' || g from generate_series(1, 300000) g" -c "vacuum (analyze) bt_e" -c "select pg_size_pretty(pg_relation_size('bt_e')) as heap, pg_relation_size('bt_e') / 8192 as pages, pg_size_pretty(pg_relation_size('bt_e_pkey')) as pkey"
CREATE TABLE
INSERT 0 300000
VACUUM
 heap  | pages |  pkey   
-------+-------+---------
 15 MB |  1911 | 6600 kB
(1 row)
```

Three hundred thousand rows in fifteen megabytes, nineteen hundred pages, with a primary key of six and a half.

```console runnable
$ psql -c "update bt_e set amount = amount + 1" -c "select pg_size_pretty(pg_relation_size('bt_e')) as heap, pg_relation_size('bt_e') / 8192 as pages"
UPDATE 300000
 heap  | pages 
-------+-------
 30 MB |  3822
(1 row)
```

One update of every row and the file has doubled. Nothing was deleted and nothing was added: each row has a new version, the old version is still in the file, and the file had to grow to hold both.

```console runnable
$ psql -c "update bt_e set amount = amount + 1" -c "select pg_size_pretty(pg_relation_size('bt_e')) as heap, pg_relation_size('bt_e') / 8192 as pages, pg_size_pretty(pg_relation_size('bt_e_pkey')) as pkey"
UPDATE 300000
 heap  | pages | pkey  
-------+-------+-------
 45 MB |  5733 | 15 MB
(1 row)
```

A second update and it is three times the size it was, and the index has gone from six and a half megabytes to fifteen. This is the whole mechanism of bloat in two statements, at a scale you can see.

## Measuring it

```console runnable
$ psql -c "select tuple_count, dead_tuple_count, round(free_percent) as free_pct from pgstattuple('bt_e')"
 tuple_count | dead_tuple_count | free_pct 
-------------+------------------+----------
      300000 |           300000 |       31
(1 row)
```

`pgstattuple` reads every page of the table and reports what is in it. Three hundred thousand live rows, three hundred thousand dead ones, and thirty-one per cent of the file free. It is one of the supplied modules rather than part of the server, and it is the honest way to answer the question, because it counts rather than estimates. The cost is that it reads the whole table, so on a very large one use `pgstattuple_approx` or the estimate queries that circulate. [[the-supplied-modules]] has what else is in there.

## What a plain VACUUM gives you

```console runnable
$ psql -c "vacuum bt_e" -c "select pg_size_pretty(pg_relation_size('bt_e')) as heap_after_vacuum, pg_relation_size('bt_e') / 8192 as pages" -c "select tuple_count, dead_tuple_count, round(free_percent) as free_pct from pgstattuple('bt_e')"
VACUUM
 heap_after_vacuum | pages 
-------------------+-------
 45 MB             |  5733
(1 row)

 tuple_count | dead_tuple_count | free_pct 
-------------+------------------+----------
      300000 |                0 |       66
(1 row)
```

The dead rows are gone and the file is exactly the same size. Free space has gone from thirty-one per cent to sixty-six, which is the plain VACUUM's whole promise: the space becomes available for new rows in this table, and nothing is handed back to the operating system.

```console runnable
$ psql -c "insert into bt_e select g, 0, 'tail ' || g from generate_series(300001, 320000) g" -c "select pg_relation_size('bt_e') / 8192 as pages_after_twenty_thousand_more_rows" -c "delete from bt_e where id > 300000" -c "select count(*) || ' rows again' from bt_e"
INSERT 0 20000
 pages_after_twenty_thousand_more_rows 
---------------------------------------
                                  5733
(1 row)

DELETE 20000
     ?column?      
-------------------
 300000 rows again
(1 row)
```

Which is a real promise rather than a technicality. Twenty thousand new rows went into the free space and the file did not grow by a page. A table that is bloated and whose size has stopped growing is a table in equilibrium, and the right answer for it is often nothing at all.

## The lock in the way

```console runnable
$ psql -c "begin; select count(*) from bt_e; select mode from pg_locks where relation = 'bt_e'::regclass; commit;"
BEGIN
 count  
--------
 300000
(1 row)

      mode       
-----------------
 AccessShareLock
(1 row)

COMMIT
```

A reader takes `AccessShareLock`, which conflicts with exactly one other mode.

```console runnable
$ psql -c "begin; lock table bt_e in access exclusive mode; select pg_sleep(4);" > /dev/null 2>&1 & sleep 1; psql -c "set lock_timeout = '500ms'" -c "select count(*) from bt_e"; wait
SET
ERROR:  canceling statement due to lock timeout
LINE 1: select count(*) from bt_e
                             ^
```

That mode is what the next section's statement takes. Here a transaction in another session took it by hand, and a count that would have taken a few milliseconds gave up after half a second instead, because a lock timeout was the only thing standing between it and waiting as long as the rewrite takes.

```console runnable
$ psql -c "begin; lock table bt_e in access exclusive mode; select mode from pg_locks where relation = 'bt_e'::regclass order by mode; commit;"
BEGIN
LOCK TABLE
        mode         
---------------------
 AccessExclusiveLock
(1 row)

COMMIT
```

`AccessExclusiveLock` conflicts with every other lock mode including `AccessShareLock`, so while it is held nothing reads the table and nothing writes to it. [[locking]] has the full conflict table; the thing to carry is that this is the one mode a plain SELECT cannot work around.

## VACUUM FULL

```console runnable
$ psql -c "create temp table bt_f as select relfilenode from pg_class where relname = 'bt_e'" -c "vacuum full bt_e" -c "select (select relfilenode from bt_f) <> (select relfilenode from pg_class where relname = 'bt_e') as the_table_was_rewritten" -c "select pg_size_pretty(pg_relation_size('bt_e')) as heap, pg_relation_size('bt_e') / 8192 as pages, pg_size_pretty(pg_relation_size('bt_e_pkey')) as pkey"
SELECT 1
VACUUM
 the_table_was_rewritten 
-------------------------
 t
(1 row)

 heap  | pages |  pkey   
-------+-------+---------
 15 MB |  1911 | 6600 kB
(1 row)
```

The table was rewritten, which is what the changed `relfilenode` proves, and it is back to nineteen hundred pages and an index of six and a half megabytes. One statement, nothing to script, and the index rebuilt as part of it.

```console runnable
$ psql -c "select tuple_count, dead_tuple_count, round(free_percent) as free_pct from pgstattuple('bt_e')"
 tuple_count | dead_tuple_count | free_pct 
-------------+------------------+----------
      300000 |                0 |        0
(1 row)
```

No dead rows and no free space. This is the tidiest a table gets.

Two costs come with it. The lock is the one from the previous section, held for the whole rewrite, which on a table of a few hundred megabytes is seconds and on a table of several hundred gigabytes is hours. And the new copy is built before the old one is dropped, so the server needs room for both at once: a hundred gigabyte table needs a hundred gigabytes free, and a disk at eighty per cent has nowhere to put it.

`VACUUM FULL` is the right answer more often than its reputation suggests. A table nothing is reading, a table small enough that the lock is milliseconds, a maintenance window you have anyway, a one-off cleanup after a bulk delete: in all of those it is one statement against a dozen, and the dozen have their own risks.

## When a plain VACUUM does shrink the file

```console runnable
$ psql -c "insert into bt_e select g, 0, 'tail ' || g from generate_series(300001, 320000) g" -c "select pg_relation_size('bt_e') / 8192 as pages_with_the_tail" -c "delete from bt_e where id > 300000" -c "vacuum bt_e" -c "select pg_relation_size('bt_e') / 8192 as pages_after_vacuum_truncated_it"
INSERT 0 20000
 pages_with_the_tail 
---------------------
                2039
(1 row)

DELETE 20000
VACUUM
 pages_after_vacuum_truncated_it 
---------------------------------
                            1911
(1 row)
```

One exception worth knowing. A plain VACUUM can truncate the file when the free space is at the end of it, which is what happened here: the tail rows were appended, deleted, and the pages they were in were the last ones, so VACUUM gave them back. That is also why a bulk delete of the newest rows sometimes shrinks a table and a bulk delete of the oldest rows never does.

The truncation needs a brief `AccessExclusiveLock` of its own, taken only if the pages at the end are empty, and `vacuum_truncate` turns it off for tables where even that is unwelcome.

## The rewrite with no long lock

```console runnable
$ psql -c "update bt_e set amount = amount + 1" -c "update bt_e set amount = amount + 1" -c "select pg_relation_size('bt_e') / 8192 as pages_bloated_again"
UPDATE 300000
UPDATE 300000
 pages_bloated_again 
---------------------
                5733
(1 row)
```

Back to bloated, which is where a real table would be when you decide to do something about it.

The plan is the one every tool in this space implements. Make an empty table of the same shape. Put a trigger on the old one that forwards every change to the new one. Copy the existing rows in batches. Swap the names in a transaction that holds the exclusive lock for the length of two renames. Drop the old table.

```console runnable
$ psql -c "create table bt_new (like bt_e including all)" -c "create function bt_sync() returns trigger language plpgsql as \$\$ begin if tg_op = 'DELETE' then delete from bt_new where id = old.id; return old; end if; insert into bt_new (id, amount, note) values (new.id, new.amount, new.note) on conflict (id) do update set amount = excluded.amount, note = excluded.note; return new; end \$\$" -c "create trigger bt_sync_t after insert or update or delete on bt_e for each row execute function bt_sync()" -c "select count(*) || ' rows in the new table' from bt_new"
CREATE TABLE
CREATE FUNCTION
CREATE TRIGGER
        ?column?         
-------------------------
 0 rows in the new table
(1 row)
```

The new table and the trigger. `LIKE ... INCLUDING ALL` copies the columns, the defaults, the constraints and the indexes, which is what makes the new table a drop-in replacement. The trigger function handles the three cases: a delete removes the row from the copy if it is there, and an insert or an update writes it, with `ON CONFLICT` so that it does not matter whether the copy has that row yet.

That last detail is what makes the whole technique safe. The trigger and the batch copy will both try to write the same rows, in an order nobody controls, and the conflict clause is what makes doing it twice harmless.

```console runnable
$ psql -c "insert into bt_e values (400001, 7, 'arrived during the copy')" -c "update bt_e set note = 'changed during the copy' where id = 1" -c "delete from bt_e where id = 2" -c "select count(*) || ' rows the triggers forwarded' from bt_new" -c "select id, note from bt_new order by id"
INSERT 0 1
UPDATE 1
DELETE 1
           ?column?            
-------------------------------
 2 rows the triggers forwarded
(1 row)

   id   |          note           
--------+-------------------------
      1 | changed during the copy
 400001 | arrived during the copy
(2 rows)
```

Three changes arrive while the copy has not started. An insert, an update and a delete, and the new table has two rows: the inserted one and the updated one. The deleted row was not in the copy yet, so there was nothing to delete.

```console runnable
$ psql -c "insert into bt_new select * from bt_e where id <= 150000 on conflict (id) do nothing" -c "insert into bt_new select * from bt_e where id > 150000 on conflict (id) do nothing" -c "select count(*) || ' rows copied' from bt_new"
INSERT 0 149998
INSERT 0 150000
      ?column?      
--------------------
 300000 rows copied
(1 row)
```

The copy, in two batches. `ON CONFLICT DO NOTHING` is the other half of the pairing: where the trigger has already written a row, the copy leaves it alone, because the trigger's version is the newer one. Real batches are smaller than this and spaced out, because each one is a transaction that holds its own locks and writes its own WAL, and the point of batching is to be interruptible.

```console runnable
$ psql -c "select note from bt_new where id = 1" -c "select count(*) || ' rows with id 2' from bt_new where id = 2" -c "select pg_relation_size('bt_new') / 8192 as pages_in_the_copy"
          note           
-------------------------
 changed during the copy
(1 row)

     ?column?     
------------------
 0 rows with id 2
(1 row)

 pages_in_the_copy 
-------------------
              1911
(1 row)
```

Two proofs that the pairing worked. The row changed during the copy has its new value rather than the one the batch would have written, and the row deleted during the copy is absent. The copy is nineteen hundred pages, which is the size the table should be.

```console runnable
$ psql -c "select count(*) as e from bt_e" -c "select count(*) as n from bt_new" -c "select count(*) || ' rows differ between the two' from (select * from bt_e except select * from bt_new) d"
   e    
--------
 300000
(1 row)

   n    
--------
 300000
(1 row)

           ?column?            
-------------------------------
 0 rows differ between the two
(1 row)
```

And the strongest proof there is: nothing in the old table is missing from the new one, by set difference, both ways would be better but one way is what catches a lost row.

```console runnable
$ psql -c "begin; lock table bt_e, bt_new in access exclusive mode; alter table bt_e rename to bt_old; alter table bt_new rename to bt_e; alter table bt_old rename constraint bt_e_pkey to bt_old_pkey; alter table bt_e rename constraint bt_new_pkey to bt_e_pkey; commit;" -c "select count(*) || ' rows in the table under the old name' from bt_e" -c "select pg_relation_size('bt_e') / 8192 as pages"
BEGIN
LOCK TABLE
ALTER TABLE
ALTER TABLE
ALTER TABLE
ALTER TABLE
COMMIT
                  ?column?                   
---------------------------------------------
 300000 rows in the table under the old name
(1 row)

 pages 
-------
  1911
(1 row)
```

The swap. Two renames inside one transaction, with the lock taken explicitly at the start so that the transaction fails fast rather than deadlocking against a reader, and constraint renames so that the names follow the tables. The whole transaction is four catalog updates and takes the exclusive lock for the duration of those, which is microseconds against the hours a rewrite of the same table would have held it.

Everything pointing at the table by name now points at the new one, because a name is what a view or a function body resolves at run time. Anything pointing at it by object id, which means foreign keys from other tables and dependent views created with the old table's oid baked in, does not: those are the hard part of this technique in a real schema, and they are the reason the tools that do this for a living are worth using. The rule is the one from [[changing-a-live-schema]], which is that the cheap operations are the ones that only write a catalog row.

```console runnable
$ psql -c "select tgname, tgrelid::regclass as on_table from pg_trigger where tgname = 'bt_sync_t'" -c "drop table bt_old" -c "select pg_size_pretty(pg_total_relation_size('bt_e')) as total_now"
  tgname   | on_table 
-----------+----------
 bt_sync_t | bt_old
(1 row)

DROP TABLE
 total_now 
-----------
 21 MB
(1 row)
```

The trigger went with the old table, as it had to, and dropping the old table drops the trigger with it. The function stays, which is fine: it is a dozen lines and it will be wanted again.

That last number is the result. A table that was five thousand seven hundred pages is twenty-one megabytes including its index, the rewrite happened under no lock anyone noticed, and the only exclusive lock was held for two renames.

```console runnable
$ psql -c "select indexrelid::regclass as index, indisvalid from pg_index where indrelid = 'bt_e'::regclass"
   index   | indisvalid 
-----------+------------
 bt_e_pkey | t
(1 row)
```

One thing the swap leaves behind. The index came over with the table and was renamed along with its constraint, so the names are tidy, but they were only tidy because the swap renamed them. Forget that and you have a table called `orders` whose primary key is called `orders_new_pkey`, which is harmless and looks like a mistake for ever.

The extensions that automate all of this, `pg_repack` and `pg_squeeze`, do the same dance with the same caveats, and they do it without a trigger on the hot path in the newer versions. If they are available to you, use them rather than writing the dozen statements by hand; if they are not, the dozen statements are what they do. [[extensions]] covers installing one.

## Just the index

```console runnable
$ psql -c "update bt_e set amount = amount + 1" -c "select pg_relation_size('bt_e_pkey') / 8192 as index_pages_before" -c "reindex index concurrently bt_e_pkey" -c "select pg_relation_size('bt_e_pkey') / 8192 as index_pages_after"
UPDATE 300000
 index_pages_before 
--------------------
               1648
(1 row)

REINDEX
 index_pages_after 
-------------------
               825
(1 row)
```

Often the table is fine and the index is the problem, and then there is nothing to script at all. `REINDEX INDEX CONCURRENTLY` builds a new index beside the old one, swaps them and drops the old one, taking no lock that blocks reads or writes for more than an instant. Sixteen hundred pages become eight hundred and twenty-five.

```console runnable
$ psql -c "select indexrelid::regclass as index, indisvalid from pg_index where indrelid = 'bt_e'::regclass"
   index   | indisvalid 
-----------+------------
 bt_e_pkey | t
(1 row)
```

And the index is valid and has its own name back, because the concurrent reindex does the rename for you. The one thing to check afterwards is exactly this, because a concurrent reindex that is interrupted leaves an invalid index behind with a name ending in `ccnew`, and the fix is to drop that and run it again.

For a primary key or a unique constraint this is the only online route, because dropping and recreating the index by hand would drop the constraint with it.

## CLUSTER

```console runnable
$ psql -c "update bt_e set amount = amount + 1 where id % 3 = 0" -c "select pg_relation_size('bt_e') / 8192 as pages_before_cluster" -c "cluster bt_e using bt_e_pkey" -c "select pg_relation_size('bt_e') / 8192 as pages_after_cluster" -c "select indisclustered from pg_index where indexrelid = 'bt_e_pkey'::regclass"
UPDATE 100000
 pages_before_cluster 
----------------------
                 4459
(1 row)

CLUSTER
 pages_after_cluster 
---------------------
                1911
(1 row)

 indisclustered 
----------------
 t
(1 row)
```

`CLUSTER` is `VACUUM FULL` with an opinion about the order. It rewrites the table in the order of the index you name, reclaiming the space as it goes, and records on the index that the table is clustered by it.

```console runnable
$ psql -c "select ctid, id from bt_e order by id limit 3"
 ctid  | id 
-------+----
 (0,1) |  1
 (0,2) |  3
 (0,3) |  4
(3 rows)
```

Which you can see in the physical addresses: the first three rows by key are the first three rows in the file. That ordering is worth real money on a table whose queries read ranges of the key, and it decays as soon as updates start, because nothing maintains it. `CLUSTER` takes the same lock as `VACUUM FULL` and needs the same spare space, and the ordering is the only reason to choose it over the simpler statement.

## The settings that matter here

```console runnable
$ psql -c "select name, setting, unit from pg_settings where name in ('maintenance_work_mem', 'vacuum_truncate', 'max_parallel_maintenance_workers') order by name"
               name               | setting | unit 
----------------------------------+---------+------
 maintenance_work_mem             | 65536   | kB
 max_parallel_maintenance_workers | 2       | 
 vacuum_truncate                  | on      | 
(3 rows)
```

`maintenance_work_mem` is the memory a rewrite or an index build may use, and raising it for the session before a large one is the cheapest thing you can do for it. `max_parallel_maintenance_workers` is how many processes an index build may use, which applies to the index rebuild inside a `VACUUM FULL` as well. `vacuum_truncate` is the switch for the truncation of the previous section.

## MySQL

```console runnable
$ mysql learner -B --raw -e "create table bt_m (id int primary key, amount int not null, note varchar(32) not null) engine = innodb; set session cte_max_recursion_depth = 300000; insert into bt_m select seq, seq % 500, concat('row ', seq) from (with recursive s (seq) as (select 1 union all select seq + 1 from s where seq < 200000) select seq from s) g; analyze table bt_m;" > /dev/null 2>&1; mysql learner -B --raw -e "set session information_schema_stats_expiry = 0; select table_name, data_length, data_free from information_schema.tables where table_schema = 'learner' and table_name = 'bt_m'"
TABLE_NAME	DATA_LENGTH	DATA_FREE
bt_m	8929280	4194304
```

InnoDB reports the size of a table and the free space inside it, and the free space is already four megabytes on a table nothing has deleted from, because a B-tree is never completely full.

```console runnable
$ mysql learner -B --raw -e "delete from bt_m where id % 2 = 0; analyze table bt_m;" > /dev/null; mysql learner -B --raw -e "set session information_schema_stats_expiry = 0; select data_length, data_free from information_schema.tables where table_schema = 'learner' and table_name = 'bt_m'"
DATA_LENGTH	DATA_FREE
8929280	4194304
```

Half the rows deleted and the two numbers have not moved, which is the same situation as PostgreSQL after a plain delete, for the same reason. The space is inside the pages of the clustered index, available for new rows in those pages, and not given back.

```console runnable
$ mysql learner -B --raw -e "optimize table bt_m"
Table	Op	Msg_type	Msg_text
learner.bt_m	optimize	note	Table does not support optimize, doing recreate + analyze instead
learner.bt_m	optimize	status	OK
```

`OPTIMIZE TABLE` is the one statement for this, and the note it prints is the interesting part: InnoDB has no optimize operation, so the server rebuilds the table and analyzes it instead. The rebuild is online, which is the real difference from `VACUUM FULL`, and the rebuild is the same thing the next block spells out.

```console runnable
$ mysql learner -B --raw -e "set session information_schema_stats_expiry = 0; select data_length, data_free from information_schema.tables where table_schema = 'learner' and table_name = 'bt_m'; select count(*) as rows_left from bt_m"
DATA_LENGTH	DATA_FREE
4734976	2097152
rows_left
100000
```

Four and a half megabytes from nine, with every row still there.

```console runnable
$ mysql learner -B --raw -e "alter table bt_m engine = innodb, algorithm = inplace, lock = none; set session information_schema_stats_expiry = 0; select data_length from information_schema.tables where table_schema = 'learner' and table_name = 'bt_m'"
DATA_LENGTH
4734976
```

The spelling behind the note. Setting the engine a table already uses rebuilds it, and the two clauses say in place and no locking, which InnoDB supports for this operation. That is MySQL's answer to this whole lesson: one statement that does the rewrite online, with no triggers and no renames, and no choice about how it batches its work.

## SQLite

```console runnable
$ sqlite3 bt.db "create table t (id integer primary key, amount int not null, note text not null); insert into t (id, amount, note) select value, value % 500, 'row ' || value from generate_series(1, 200000); select 'pages ' || (select * from pragma_page_count()), 'freelist ' || (select * from pragma_freelist_count()), 'auto_vacuum ' || (select * from pragma_auto_vacuum());"
pages 1041|freelist 0|auto_vacuum 0
```

A thousand and forty-one pages, no free list and auto-vacuum off, which is the default.

```console runnable
$ sqlite3 bt.db "delete from t where id % 2 = 0; select 'pages ' || (select * from pragma_page_count()), 'freelist ' || (select * from pragma_freelist_count());" ; ls -l bt.db | awk '{print "file bytes " $5}'
pages 1041|freelist 1
file bytes 4263936
```

Delete half the rows and the file is exactly as large as it was, with one page on the free list. The pages are mostly empty rather than free, because a page only reaches the free list when every row in it is gone, which is the same distinction as the other two engines.

```console runnable
$ sqlite3 bt.db "vacuum; select 'pages ' || (select * from pragma_page_count()), 'freelist ' || (select * from pragma_freelist_count());" ; ls -l bt.db | awk '{print "file bytes " $5}'
pages 522|freelist 0
file bytes 2138112
```

`VACUUM` in SQLite is the whole database rather than one table. It writes a new file, copies every table into it, and renames it over the old one, which halves the file here. It needs an exclusive lock on the database and room for a second copy of it, so it is `VACUUM FULL` with a wider scope and the same two costs.

```console runnable
$ sqlite3 bt.db "pragma auto_vacuum = incremental; select 'auto_vacuum now ' || (select * from pragma_auto_vacuum());"
auto_vacuum now 0
```

The gotcha that catches everyone. Turning auto-vacuum on for an existing database does nothing, because the setting changes the file format and an existing file is already in the other format.

```console runnable
$ sqlite3 bt.db "pragma auto_vacuum = incremental; vacuum; select 'auto_vacuum now ' || (select * from pragma_auto_vacuum());" ; sqlite3 bt.db "delete from t where id > 100000; select 'freelist ' || (select * from pragma_freelist_count()), 'pages ' || (select * from pragma_page_count()); pragma incremental_vacuum(200); select 'freelist ' || (select * from pragma_freelist_count()), 'pages ' || (select * from pragma_page_count());"
auto_vacuum now 2
freelist 268|pages 523
freelist 68|pages 323
```

What it takes is a VACUUM after the change, and then the mode sticks. From then on, deleted pages go on the free list and `PRAGMA incremental_vacuum` hands as many of them back to the operating system as you ask for, a few hundred at a time, with no exclusive lock on the whole database. That is the closest thing SQLite has to an online rewrite, and for a file that is written continuously it is the arrangement to choose at the start, because choosing it later means one full VACUUM anyway.

## What to remember

Bloat is the space of dead row versions, and the file keeps it. Measure it with `pgstattuple` rather than guessing, and remember that measuring it reads the whole table.

A plain VACUUM makes dead space available for new rows in the same table and returns nothing to the operating system. The exception is the end of the file: if the last pages are empty it truncates them, which is why deleting the newest rows can shrink a table and deleting the oldest never does.

A bloated table whose size has stopped growing is in equilibrium, and the right action for it is usually none.

`VACUUM FULL` rewrites the table, reclaims everything, rebuilds the indexes, takes `AccessExclusiveLock` for the whole rewrite and needs as much free space as the table occupies. `CLUSTER` is the same statement with an ordering, and the ordering is not maintained afterwards.

`AccessExclusiveLock` conflicts with the lock a plain SELECT takes, so a rewrite under it stops readers. That is the one fact that decides whether you can use the single statement.

The online rewrite is a new table made with LIKE INCLUDING ALL, a trigger forwarding every change to it, a batched copy whose statements and whose trigger both use ON CONFLICT so that writing a row twice is harmless, a transaction that renames the two tables and their constraints, and a drop. The exclusive lock lasts for the renames only.

What that technique does not handle is anything referring to the table by object id rather than by name, which means foreign keys and dependent views. `pg_repack` and `pg_squeeze` do the same thing for you and have thought about those cases.

If the index is the bloated part, `REINDEX INDEX CONCURRENTLY` is online, needs no scripting, and is the only route for an index behind a constraint. Check for an invalid leftover index afterwards.

MySQL has one statement, `OPTIMIZE TABLE`, which for InnoDB is an online rebuild, and the explicit spelling of it sets the engine the table already uses with the in-place and no-locking clauses.

SQLite's VACUUM rewrites the whole database file with an exclusive lock and needs room for a second copy. Turning auto-vacuum on afterwards does nothing until a VACUUM runs, after which incremental vacuum returns pages a few hundred at a time.
```quiz
id: bt-q1
question: One update of every row in a fifteen megabyte table left it at thirty megabytes. Nothing was inserted or deleted. Where did the extra fifteen megabytes come from?
options:
  - text: The old version of every row, which the update left behind rather than overwriting
    correct: true
  - text: The index, whose entries were rewritten into the table's file
    why: The index grew too, and is measured separately. The table grew because it holds two versions of every row.
  - text: Free space the server reserved in each page for future updates
    why: The default fillfactor leaves no reserve for a heap table. The growth is row versions, not reserved space.
  - text: The write-ahead log, which is counted in the table's size
    why: The log is separate files and is not part of a relation size. The versions are in the table.
explain: An update writes a new row version and marks the old one dead. Both are in the file until a vacuum reclaims the dead one, and the file had to grow to hold the new versions.
```
```quiz
id: bt-q2
question: After a plain VACUUM the dead tuple count is zero, the free space is sixty-six per cent and the file is exactly as large as before. What did the VACUUM accomplish?
options:
  - text: It made the dead space available for new rows in this table, which is all a plain VACUUM promises
    correct: true
  - text: Nothing, since the file did not shrink
    why: Two thirds of the file is now reusable. The next twenty thousand rows went into it without the file growing.
  - text: It returned the space to the operating system, which the size query has not noticed yet
    why: The size query reads the file. Plain VACUUM does not shrink the file except by truncating empty pages at the end.
  - text: It deferred the reclaim to the next autovacuum run
    why: The reclaim happened here, which is why the dead count is zero. What it did not do is give the space back to the operating system.
explain: Plain VACUUM reclaims space for reuse inside the table. Twenty thousand new rows then went into that space without the file growing by a page.
```
```quiz
id: bt-q3
question: A table is sixty-six per cent free space and its size has been steady for months. What should you do about it?
options:
  - text: Nothing, because the free space is being reused and a rewrite would reclaim space the table is about to need again
    correct: true
  - text: VACUUM FULL, during the next maintenance window
    why: That reclaims space the table is about to need again, at the cost of a lock and a second copy.
  - text: The online rewrite, since the table is clearly bloated
    why: The same objection, with more moving parts. Steady size means the free space is being reused.
  - text: Lower the fillfactor so that updates stay in their pages
    why: A lower fillfactor makes the table larger on purpose. It helps HOT updates on a different kind of table, not this one.
explain: A table whose size has stopped growing is in equilibrium with its own churn. Reclaiming the space means growing the file again as the churn continues.
```
```quiz
id: bt-q4
question: A count that normally takes milliseconds failed with a lock timeout while another session held AccessExclusiveLock. What does that tell you about the lock VACUUM FULL takes?
options:
  - text: It conflicts with the AccessShareLock a plain SELECT takes, so readers wait for the whole rewrite
    correct: true
  - text: The count was waiting on a row lock held by the rewrite
    why: The message says lock timeout on the statement and the other session took a table lock. No rows were touched.
  - text: The timeout was too short, and a longer one would have let the count through
    why: A longer timeout means waiting longer. The lock is held for the whole rewrite, however long that is.
  - text: Only writers conflict with it, and the count was blocked by something else
    why: AccessExclusiveLock conflicts with every mode, including the AccessShareLock a SELECT takes.
explain: AccessExclusiveLock conflicts with every mode including the one a SELECT takes. Without the timeout the count would have waited as long as the rewrite took.
```
```quiz
id: bt-q5
question: A hundred gigabyte table is bloated to two hundred, the disk has sixty gigabytes free, and there is a maintenance window tonight. Can VACUUM FULL be used?
options:
  - text: No, because it builds the new copy before dropping the old one and the new copy needs about a hundred gigabytes
    correct: true
  - text: Yes, because the window covers the lock and that is the only constraint
    why: Space is the other constraint, and here it is the binding one.
  - text: Yes, because it rewrites the table in place and needs no extra space
    why: It writes a new copy and then drops the old one, which is why the relfilenode changes.
  - text: No, because VACUUM FULL cannot run on a table over a hundred gigabytes
    why: There is no size limit on the statement. There is a space requirement.
explain: The rewrite needs room for both copies at once. The lock is the famous cost and the space is the one that stops the statement outright.
```
```quiz
id: bt-q6
question: In the online rewrite, both the trigger and the batched copy may write the same row. Which clause makes that harmless?
options:
  - text: ON CONFLICT, which lets the trigger overwrite and lets the copy skip
    correct: true
  - text: The exclusive lock taken at the start of each batch
    why: The batches take no exclusive lock, and taking one would defeat the purpose.
  - text: The order of the batches, which has to follow the primary key
    why: The order of the batches is yours to choose and does not make a double write safe.
  - text: The AFTER timing of the trigger, which makes the copy win
    why: The timing decides when the trigger runs relative to the row change, not how it interacts with the copy.
explain: The trigger writes with ON CONFLICT DO UPDATE because its version is newer, and the copy writes with ON CONFLICT DO NOTHING because the trigger may already have been there. Together they make doing it twice safe.
```
```quiz
id: bt-q7
question: After the swap, what is left pointing at the table that was renamed out of the way?
options:
  - text: Anything that resolved it by object id, which means foreign keys from other tables and dependent views
    correct: true
  - text: Nothing, because the rename updates every reference
    why: A rename updates one catalog row. Dependencies recorded by object id still point at the renamed table.
  - text: Every query in the application, until the connections are recycled
    why: Queries name the table and the name resolves at run time, so they find the new one immediately.
  - text: The indexes, which stay with the old name
    why: The indexes went with their tables. Renaming them is tidiness, not correctness.
explain: A name is resolved at run time, so views and function bodies follow the rename. Object ids were recorded when the dependency was created and do not, which is the hard part of the technique in a real schema.
```
```quiz
id: bt-q8
question: The primary key index of a busy table is twice the size it should be and the table itself is fine. What is the one-statement fix?
options:
  - text: REINDEX INDEX CONCURRENTLY, which builds a new index beside the old one and swaps them with no blocking lock
    correct: true
  - text: Drop the index and create it concurrently again
    why: Dropping the index behind a primary key drops the constraint with it.
  - text: VACUUM FULL on the table, which rebuilds its indexes
    why: It would work and it takes the lock that stops every reader, for a problem that has an online fix.
  - text: CLUSTER on that index, which rewrites the table in its order
    why: The same lock, for the same reason, and the table was not the problem.
explain: The concurrent reindex is online and is the only route for an index behind a constraint, because dropping that index by hand would drop the constraint with it.
```
```quiz
id: bt-q9
question: PRAGMA auto_vacuum was set to incremental on an existing SQLite database and reading it back gave zero. Why?
options:
  - text: The mode is part of the file format, so an existing file needs a VACUUM before the change takes effect
    correct: true
  - text: Incremental auto-vacuum is not supported, and the value fell back to none
    why: It is supported. The read came back as none because the file is still in the other format.
  - text: The pragma is per connection and the read used a different one
    why: Both statements ran in the same connection, and auto_vacuum is a property of the file rather than the connection.
  - text: The database had no free pages, so the setting had nothing to record
    why: The setting records a mode, not a count. It did not take because the file format had to change first.
explain: Auto-vacuum changes how the file tracks free pages, which is a format decision. A VACUUM rewrites the file in the new format, and only then does the mode stick.
```
```mistakes
- claim: VACUUM reclaims disk space.
  reality: It reclaims space for reuse inside the table. The file shrinks only when the pages at its end are empty.
- claim: Bloat is always worth fixing.
  reality: A table whose size has stopped growing is reusing its free space. Rewriting it means growing the file again.
- claim: VACUUM FULL is in place.
  reality: It builds a new copy and drops the old one, so it needs as much free space as the table occupies.
- claim: VACUUM FULL only blocks writers.
  reality: It takes AccessExclusiveLock, which conflicts with the lock a plain SELECT takes. Nothing reads the table while it runs.
- claim: VACUUM FULL should never be used.
  reality: On a small table, a table nothing is reading, or a cleanup after a bulk delete, it is one statement instead of a dozen, and the dozen have their own risks.
- claim: The online rewrite has no exclusive lock.
  reality: It has one, for the two renames. The difference is that it lasts microseconds instead of hours.
- claim: Renaming the new table over the old one fixes every reference.
  reality: Names resolve at run time and follow the rename. Foreign keys and dependent views recorded an object id and do not.
- claim: The index comes out of the rewrite with the right name.
  reality: It comes out with the name LIKE gave it. The swap has to rename the constraints too, or the primary key of orders is called orders_new_pkey for ever.
- claim: A bloated index needs the table rewritten.
  reality: REINDEX INDEX CONCURRENTLY handles the index on its own, online, and is the only route for one behind a constraint.
- claim: CLUSTER keeps the table in order.
  reality: It puts the table in order once and records which index it used. Nothing maintains the order as rows are updated.
```

## Practice

```task
id: bt-measure-and-reclaim
title: "Measure it and reclaim it"
goal: |
  A table `za_e` is built with a hundred thousand rows, a primary key and autovacuum turned off, and then every row is updated twice so the file holds three versions of each one.

  Measure the bloat, find out what a plain VACUUM gives back, then rewrite the table and rebuild its index, writing down the page count on each side of every step. Write four files.

  1. `bloat.txt` -- the line `tuples N dead N free_pct N` from pgstattuple before anything is vacuumed, with the percentage rounded to a whole number.
  2. `plain.txt` -- the line `pages before N after N` around a plain VACUUM of the table.
  3. `full.txt` -- the line `pages before N after N` around a VACUUM FULL of the table.
  4. `reindex.txt` -- the line `index pages before N after N` around a concurrent rebuild of the primary key index, after one more update of every row has bloated it again.
folder: /home/learner/lab/bt-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists za_e" -c "create table za_e (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into za_e select g, g % 500, 'row ' || g from generate_series(1, 100000) g" -c "vacuum (analyze) za_e" -c "update za_e set amount = amount + 1" -c "update za_e set amount = amount + 1" > /dev/null
hints:
  - "The pgstattuple extension is already installed, and round applied to its free_percent gives a whole number."
  - "pg_relation_size divided by eight thousand one hundred and ninety-two is the page count, and the same function takes the name of an index as readily as the name of a table."
  - "A plain VACUUM returns space inside the file, so capture the page count into a shell variable before it runs and compare it afterwards."
checks:
  - name: every row is in the file three times
    run: cd /home/learner/lab/bt-lab/one && test -s bloat.txt && cat bloat.txt
    expect: |
      tuples 100000 dead 100000 free_pct 31
  - name: a plain vacuum changed nothing about the size of the file
    run: cd /home/learner/lab/bt-lab/one && test -s plain.txt && cat plain.txt
    expect: |
      pages before 1911 after 1911
  - name: the rewrite gave two thirds of it back
    run: cd /home/learner/lab/bt-lab/one && test -s full.txt && cat full.txt
    expect: |
      pages before 1911 after 637
  - name: and the index came back to half its size on its own
    run: cd /home/learner/lab/bt-lab/one && test -s reindex.txt && cat reindex.txt
    expect: |
      index pages before 551 after 276
solution: |
  cd /home/learner/lab/bt-lab/one
  rm -f bloat.txt plain.txt full.txt reindex.txt
  psql -tAq -c "select 'tuples ' || tuple_count || ' dead ' || dead_tuple_count || ' free_pct ' || round(free_percent) from pgstattuple('za_e')" > bloat.txt
  B=$(psql -tAq -c "select pg_relation_size('za_e') / 8192")
  psql -q -c "vacuum za_e" > /dev/null
  A=$(psql -tAq -c "select pg_relation_size('za_e') / 8192")
  echo "pages before $B after $A" > plain.txt
  psql -q -c "vacuum full za_e" > /dev/null
  C=$(psql -tAq -c "select pg_relation_size('za_e') / 8192")
  echo "pages before $A after $C" > full.txt
  psql -q -c "update za_e set amount = amount + 1" > /dev/null
  D=$(psql -tAq -c "select pg_relation_size('za_e_pkey') / 8192")
  psql -q -c "reindex index concurrently za_e_pkey" > /dev/null
  E=$(psql -tAq -c "select pg_relation_size('za_e_pkey') / 8192")
  echo "index pages before $D after $E" > reindex.txt
```

```task
id: bt-the-rewrite-with-no-long-lock
title: "The rewrite with no long lock"
goal: |
  A table `za_f` is built the same way and bloated the same way, and this time the rewrite has to happen without holding a lock for longer than a rename takes.

  Make a copy of the table, put a trigger on the original so every change reaches the copy, fill the copy in two batches, prove the two agree, and then swap them in one short transaction. Write four files.

  1. `forwarded.txt` -- the line `N rows the trigger forwarded`, counted in the copy after an insert and an update have gone through the original and before any batch is copied.
  2. `copied.txt` -- the line `N rows copied`, counted in the copy after two batches have filled it.
  3. `same.txt` -- the line `N rows differ`, from the rows of the original that are not in the copy.
  4. `swapped.txt` -- the line `N rows and the file is smaller yes`, written after the swap, with the last word decided by comparing the page count of the table before the swap against the page count after it.
folder: /home/learner/lab/bt-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists za_f cascade" -c "drop table if exists za_new cascade" -c "drop table if exists za_old cascade" -c "drop function if exists za_sync()" -c "create table za_f (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into za_f select g, g % 500, 'row ' || g from generate_series(1, 100000) g" -c "vacuum (analyze) za_f" -c "update za_f set amount = amount + 1" -c "update za_f set amount = amount + 1" > /dev/null
hints:
  - "LIKE with INCLUDING ALL gives the copy the same columns, defaults and indexes, and names the copy's primary key constraint after the copy rather than after the original."
  - "The trigger has to handle a delete as well as an insert and an update, and TG_OP tells the function which of the three it is running in."
  - "Two tables cannot share an index name, so the swap transaction renames the old table's primary key out of the way before it renames the new one's into place."
checks:
  - name: the trigger carried both changes across on its own
    run: cd /home/learner/lab/bt-lab/two && test -s forwarded.txt && cat forwarded.txt
    expect: |
      2 rows the trigger forwarded
  - name: the batches filled the rest without disturbing them
    run: cd /home/learner/lab/bt-lab/two && test -s copied.txt && cat copied.txt
    expect: |
      100001 rows copied
  - name: and the two tables agree row for row
    run: cd /home/learner/lab/bt-lab/two && test -s same.txt && cat same.txt
    expect: |
      0 rows differ
  - name: the swap left the same rows in a smaller file
    run: cd /home/learner/lab/bt-lab/two && test -s swapped.txt && cat swapped.txt
    expect: |
      100001 rows and the file is smaller yes
solution: |
  cd /home/learner/lab/bt-lab/two
  rm -f forwarded.txt copied.txt same.txt swapped.txt
  psql -q -c "create table za_new (like za_f including all)" -c "create function za_sync() returns trigger language plpgsql as \$\$ begin if tg_op = 'DELETE' then delete from za_new where id = old.id; return old; end if; insert into za_new (id, amount, note) values (new.id, new.amount, new.note) on conflict (id) do update set amount = excluded.amount, note = excluded.note; return new; end \$\$" -c "create trigger za_sync_t after insert or update or delete on za_f for each row execute function za_sync()" > /dev/null
  psql -q -c "insert into za_f values (200001, 7, 'arrived')" -c "update za_f set note = 'changed' where id = 1" > /dev/null
  psql -tAq -c "select count(*) || ' rows the trigger forwarded' from za_new" > forwarded.txt
  psql -q -c "insert into za_new select * from za_f where id <= 50000 on conflict (id) do nothing" -c "insert into za_new select * from za_f where id > 50000 on conflict (id) do nothing" > /dev/null
  psql -tAq -c "select count(*) || ' rows copied' from za_new" > copied.txt
  psql -tAq -c "select count(*) || ' rows differ' from (select * from za_f except select * from za_new) d" > same.txt
  B=$(psql -tAq -c "select pg_relation_size('za_f') / 8192")
  psql -q -c "begin; lock table za_f, za_new in access exclusive mode; alter table za_f rename to za_old; alter table za_new rename to za_f; alter table za_old rename constraint za_f_pkey to za_old_pkey; alter table za_f rename constraint za_new_pkey to za_f_pkey; commit;" > /dev/null
  psql -q -c "drop table za_old" > /dev/null
  A=$(psql -tAq -c "select pg_relation_size('za_f') / 8192")
  if [ "$A" -lt "$B" ]; then W=yes; else W=no; fi
  psql -tAq -c "select count(*) || ' rows and the file is smaller $W' from za_f" > swapped.txt
```

```task
id: bt-the-other-engines
title: "The other engines"
goal: |
  A MySQL table `za_m` and a SQLite database `za.db` are built in the task folder, each with a hundred thousand rows of which every second one is then deleted.

  Reclaim the space in both and write down what each engine says and what each file does. Write four files.

  1. `mnote.txt` -- the message MySQL prints for OPTIMIZE TABLE on an InnoDB table, taken from the message column of its one output row.
  2. `msize.txt` -- the line `data_length N then N`, read from information_schema before the optimize and after it.
  3. `spages.txt` -- the line `pages before N after N` around a SQLite VACUUM, from the page count pragma.
  4. `svac.txt` -- the line `auto_vacuum N then N`, where the first number is what the auto-vacuum pragma reports after being set to incremental on the existing database and the second is what it reports when the same setting is followed by a VACUUM in one invocation.
folder: /home/learner/lab/bt-lab/three
setup: |
  rm -f za.db
  mysql learner -B --raw -e "drop table if exists za_m; create table za_m (id int primary key, amount int not null, note varchar(32) not null) engine = innodb; set session cte_max_recursion_depth = 300000; insert into za_m select seq, seq % 500, concat('row ', seq) from (with recursive s (seq) as (select 1 union all select seq + 1 from s where seq < 100000) select seq from s) g; delete from za_m where id % 2 = 0; analyze table za_m;" > /dev/null 2>&1
  sqlite3 za.db "create table t (id integer primary key, amount int not null, note text not null); insert into t (id, amount, note) select value, value % 500, 'row ' || value from generate_series(1, 100000); delete from t where id % 2 = 0;"
hints:
  - "information_schema caches table sizes for a day, so set information_schema_stats_expiry to zero in the same invocation that reads data_length."
  - "OPTIMIZE TABLE prints one row of four columns, and the one you want is the fourth of the row whose third column is the word note."
  - "Setting the auto-vacuum pragma on a database that already has pages does nothing by itself, so the second reading needs the setting and a VACUUM in one invocation."
checks:
  - name: InnoDB does not optimize a table, it rebuilds it
    run: cd /home/learner/lab/bt-lab/three && test -s mnote.txt && cat mnote.txt
    expect: |
      Table does not support optimize, doing recreate + analyze instead
  - name: and the rebuild gave back what the delete left behind
    run: cd /home/learner/lab/bt-lab/three && test -s msize.txt && cat msize.txt
    expect: |
      data_length 4734976 then 2637824
  - name: SQLite halved the file
    run: cd /home/learner/lab/bt-lab/three && test -s spages.txt && cat spages.txt
    expect: |
      pages before 507 after 254
  - name: and only took the setting when a vacuum followed it
    run: cd /home/learner/lab/bt-lab/three && test -s svac.txt && cat svac.txt
    expect: |
      auto_vacuum 0 then 2
solution: |
  cd /home/learner/lab/bt-lab/three
  rm -f mnote.txt msize.txt spages.txt svac.txt
  MB=$(mysql learner -N -B --raw -e "set session information_schema_stats_expiry = 0; select data_length from information_schema.tables where table_schema = 'learner' and table_name = 'za_m'")
  mysql learner -N -B --raw -e "optimize table za_m" | awk -F'\t' '$3 == "note" {print $4}' > mnote.txt
  MA=$(mysql learner -N -B --raw -e "set session information_schema_stats_expiry = 0; select data_length from information_schema.tables where table_schema = 'learner' and table_name = 'za_m'")
  echo "data_length $MB then $MA" > msize.txt
  SB=$(sqlite3 za.db "pragma page_count")
  sqlite3 za.db "vacuum"
  SA=$(sqlite3 za.db "pragma page_count")
  echo "pages before $SB after $SA" > spages.txt
  V1=$(sqlite3 za.db "pragma auto_vacuum = incremental; pragma auto_vacuum" | tail -1)
  V2=$(sqlite3 za.db "pragma auto_vacuum = incremental; vacuum; pragma auto_vacuum" | tail -1)
  echo "auto_vacuum $V1 then $V2" > svac.txt
```
