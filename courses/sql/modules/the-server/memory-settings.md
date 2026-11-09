---
id: memory-settings
title: "Memory settings"
summary: "The one pool every connection shares, the three allowances each connection gets for itself, how to watch a query spill to disk and then stop it, and why the setting with cache in its name allocates nothing at all."
minutes: 55
objectives:
  - "Separate the memory a server allocates once from the memory a connection takes per operation."
  - "Read a sort's method and size out of a plan, and make the same sort happen three different ways."
  - "Find a spill from the log, from a catalogue counter and from the plan, and say which number answers which question."
  - "Explain what maintenance_work_mem does to an index build and what it no longer does to a vacuum."
  - "Say what temp_buffers is for and why the buffer cache cannot see a temporary table."
---

PostgreSQL asks the machine for memory in two quite different ways. Once, at startup, it takes a single block of shared memory and never gives it back: that is the buffer cache, and every connection reads and writes through it. Then, while it runs, each connection takes small private allocations for the work it is doing, a sort here and a hash table there, and hands them back when the query ends.

Mixing those two up is the most expensive mistake in this area. The shared block is a number you choose once and change with a restart. The private allowance is a number each connection can change for itself, in a session, mid transaction, and it is charged per operation rather than per connection, which is why the arithmetic people do on it is usually wrong by a factor of several.

This lesson is about what the settings are, where the memory actually goes, and how to see a query run out of it. The sizing advice, the how much should I set it to question, belongs to [[configuration]]. Reading plans in general belongs to [[explain-and-the-planner]]. Here we will make one sort spill to disk and then stop it, three different ways, and read the evidence from three different places.

The work happens on a cluster of our own in `/home/learner/lab/ms-lab`, started on port 5510, holding two tables of two hundred thousand rows each. The cluster was created with the compiled in defaults, so every number below is what a fresh PostgreSQL gives you.

```console runnable
$ cd /home/learner/lab/ms-lab
```

```console runnable
$ export PGHOST=/home/learner/lab/ms-lab PGPORT=5510 PGDATABASE=postgres
```

## Twenty two settings and four that matter

The parameters are grouped into categories, and the memory ones have a category of their own.

```console runnable
$ psql -c "select count(*) from pg_settings where category = 'Resource Usage / Memory'"
 count 
-------
    22
(1 row)
```

Twenty two rows, and most of them are not what anybody means by a memory setting.

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where category = 'Resource Usage / Memory' order by name"
            name            | setting | unit |  context   
----------------------------+---------+------+------------
 autovacuum_work_mem        | -1      | kB   | sighup
 commit_timestamp_buffers   | 32      | 8kB  | postmaster
 dynamic_shared_memory_type | posix   |      | postmaster
 hash_mem_multiplier        | 2       |      | user
 huge_page_size             | 0       | kB   | postmaster
 huge_pages                 | try     |      | postmaster
 logical_decoding_work_mem  | 65536   | kB   | user
 maintenance_work_mem       | 65536   | kB   | user
 max_prepared_transactions  | 0       |      | postmaster
 max_stack_depth            | 2048    | kB   | superuser
 min_dynamic_shared_memory  | 0       | MB   | postmaster
 multixact_member_buffers   | 32      | 8kB  | postmaster
 multixact_offset_buffers   | 16      | 8kB  | postmaster
 notify_buffers             | 16      | 8kB  | postmaster
 serializable_buffers       | 32      | 8kB  | postmaster
 shared_buffers             | 16384   | 8kB  | postmaster
 shared_memory_type         | mmap    |      | postmaster
 subtransaction_buffers     | 32      | 8kB  | postmaster
 temp_buffers               | 1024    | 8kB  | user
 transaction_buffers        | 32      | 8kB  | postmaster
 vacuum_buffer_usage_limit  | 2048    | kB   | user
 work_mem                   | 4096    | kB   | user
(22 rows)
```

Seven of those rows are the buffers for the various transaction logs that arrived in recent versions, `commit_timestamp_buffers` through `transaction_buffers`, and they are all `postmaster` because they are carved out of the same shared block as the buffer cache. Three more describe how shared memory is obtained rather than how much of it there is. `max_prepared_transactions` is here because a prepared transaction needs a slot in shared memory. `max_stack_depth` is not about data at all.

That leaves four settings that are the subject of this lesson.

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name in ('shared_buffers', 'work_mem', 'maintenance_work_mem', 'temp_buffers') order by name"
         name         | setting | unit |  context   
----------------------+---------+------+------------
 maintenance_work_mem | 65536   | kB   | user
 shared_buffers       | 16384   | 8kB  | postmaster
 temp_buffers         | 1024    | 8kB  | user
 work_mem             | 4096    | kB   | user
(4 rows)
```

Read the context column first. `shared_buffers` is `postmaster`, so it is one decision for the whole server and it costs a restart. The other three are `user`, which means any connection can change its own copy of them at any time without permission from anybody.

Read the unit column second. Two of them are counted in eight kilobyte blocks and two in kilobytes, so the raw setting numbers are not comparable. The `setting` column is in the parameter's own unit and nothing else.

Six more settings nearby are worth knowing by name, and the short description is the fastest way to learn what each one is for.

```console runnable
$ psql -c "select name, setting, unit, context, short_desc from pg_settings where name in ('effective_cache_size', 'hash_mem_multiplier', 'autovacuum_work_mem', 'logical_decoding_work_mem', 'vacuum_buffer_usage_limit', 'wal_buffers') order by name" -P expanded=on
-[ RECORD 1 ]----------------------------------------------------------------------
name       | autovacuum_work_mem
setting    | -1
unit       | kB
context    | sighup
short_desc | Sets the maximum memory to be used by each autovacuum worker process.
-[ RECORD 2 ]----------------------------------------------------------------------
name       | effective_cache_size
setting    | 524288
unit       | 8kB
context    | user
short_desc | Sets the planner's assumption about the total size of the data caches.
-[ RECORD 3 ]----------------------------------------------------------------------
name       | hash_mem_multiplier
setting    | 2
unit       | 
context    | user
short_desc | Multiple of "work_mem" to use for hash tables.
-[ RECORD 4 ]----------------------------------------------------------------------
name       | logical_decoding_work_mem
setting    | 65536
unit       | kB
context    | user
short_desc | Sets the maximum memory to be used for logical decoding.
-[ RECORD 5 ]----------------------------------------------------------------------
name       | vacuum_buffer_usage_limit
setting    | 2048
unit       | kB
context    | user
short_desc | Sets the buffer pool size for VACUUM, ANALYZE, and autovacuum.
-[ RECORD 6 ]----------------------------------------------------------------------
name       | wal_buffers
setting    | 512
unit       | 8kB
context    | postmaster
short_desc | Sets the number of disk-page buffers in shared memory for WAL.
```

`autovacuum_work_mem` at minus one means it follows `maintenance_work_mem`. `hash_mem_multiplier` is a multiplier rather than a size, and it is the only one of these that changes how much memory an ordinary query may use. `logical_decoding_work_mem` is the allowance for a replication slot rather than for a query, which is why it is in this category and never in this lesson. `vacuum_buffer_usage_limit` is not an allowance at all, it is a cap on how much of the buffer cache one vacuum may disturb.

And one setting that everybody assumes is in this category is not.

```console runnable
$ psql -c "select name, category from pg_settings where name in ('effective_cache_size', 'shared_buffers', 'wal_buffers') order by name"
         name         |               category                
----------------------+---------------------------------------
 effective_cache_size | Query Tuning / Planner Cost Constants
 shared_buffers       | Resource Usage / Memory
 wal_buffers          | Write-Ahead Log / Settings
(3 rows)
```

`effective_cache_size` is a planner cost constant. It allocates nothing, which we will prove shortly.

## The pool everybody shares

The buffer cache is the one allocation that is made once, at startup, and shared. Its size is `shared_buffers`, counted in blocks, so the number of megabytes depends on the block size the cluster was built with.

```console runnable
$ psql -c "show shared_buffers" -c "show block_size" -c "select setting::bigint * 8192 / 1048576 as megabytes from pg_settings where name = 'shared_buffers'"
 shared_buffers 
----------------
 128MB
(1 row)

 block_size 
------------
 8192
(1 row)

 megabytes 
-----------
       128
(1 row)
```

Sixteen thousand three hundred and eighty four blocks of eight kilobytes is a hundred and twenty eight megabytes, which has been the compiled in default for a long time and is too small for any real server. The supplied module `pg_buffercache` lets you look inside it, one row per buffer, and the row count is the setting.

```console runnable
$ psql -c "select count(*) as buffers from pg_buffercache"
 buffers 
---------
   16384
(1 row)
```

The module is one of the ones that ship with PostgreSQL and have to be created in each database that wants them, which is the subject of [[the-supplied-modules]]. With it, the question what is in the cache right now has an answer. Our two tables are thirteen megabytes each.

```console runnable
$ psql -c "select relname, pg_relation_size(c.oid) / 8192 as pages, pg_size_pretty(pg_relation_size(c.oid)) from pg_class c where relname in ('s', 't2', 's_a') order by relname"
 relname | pages | pg_size_pretty 
---------+-------+----------------
 s       |  1667 | 13 MB
 s_a     |   551 | 4408 kB
 t2      |  1667 | 13 MB
(3 rows)
```

One thousand six hundred and sixty seven pages each, well inside a hundred and twenty eight megabytes of cache, so a server doing nothing else will end up holding all of both. Read one table and then count its buffers.

```console runnable
$ psql -c "select count(*) from s" -c "select count(*) as cached from pg_buffercache b join pg_class c on b.relfilenode = pg_relation_filenode(c.oid) where c.relname = 's'"
 count  
--------
 200000
(1 row)

 cached 
--------
   1671
(1 row)
```

A thousand six hundred and seventy one, which is four more pages than the table has. The extra four are not a mistake and not the index, which is a different relation with a different file. They are the other forks of the same table, and the view has a column that says which.

```console runnable
$ psql -c "select b.relforknumber, count(*) from pg_buffercache b join pg_class c on b.relfilenode = pg_relation_filenode(c.oid) where c.relname = 's' group by 1 order by 1"
 relforknumber | count 
---------------+-------
             0 |  1667
             1 |     3
             2 |     1
(3 rows)
```

Fork zero is the table itself. Fork one is the free space map, three pages of it. Fork two is the visibility map, one page. The vacuum that ran when the table was loaded created both, and reading the table touched them. A count of buffers for a relation that does not group by the fork is counting all of them together.

## Taking it away and putting it back

Two functions make the cache testable, which is the only way to say anything reproducible about it. The first evicts every buffer belonging to one relation.

```console runnable
$ psql -c "select pg_buffercache_evict_relation('s'::regclass)"
 pg_buffercache_evict_relation 
-------------------------------
 (1671,1671,0)
(1 row)
```

Three numbers: how many buffers the function tried to evict, how many it managed, and how many were flushed because they were dirty. Now the cache holds nothing of that table.

```console runnable
$ psql -c "select count(*) as cached from pg_buffercache b join pg_class c on b.relfilenode = pg_relation_filenode(c.oid) where c.relname = 's'"
 cached 
--------
      0
(1 row)
```

Read it again and the pages come back, but only the ones the query needed.

```console runnable
$ psql -c "select count(*) from s" -c "select b.relforknumber, count(*) from pg_buffercache b join pg_class c on b.relfilenode = pg_relation_filenode(c.oid) where c.relname = 's' group by 1 order by 1"
 count  
--------
 200000
(1 row)

 relforknumber | count 
---------------+-------
             0 |  1667
(1 row)
```

One thousand six hundred and sixty seven and nothing else. A sequential scan reads the table and not its maps, so the free space map and the visibility map pages are gone and stay gone until something asks for them.

The second function fills the cache on purpose, without running a query.

```console runnable
$ psql -c "select pg_buffercache_evict_relation('s'::regclass)" -c "select pg_prewarm('s')" -c "select count(*) as cached from pg_buffercache b join pg_class c on b.relfilenode = pg_relation_filenode(c.oid) where c.relname = 's'"
 pg_buffercache_evict_relation 
-------------------------------
 (1667,0,0)
(1 row)

 pg_prewarm 
------------
       1667
(1 row)

 cached 
--------
   1667
(1 row)
```

Evicted, prewarmed, and back to one thousand six hundred and sixty seven. That is what `pg_prewarm` is for: after a restart the cache is empty, and the first users of the morning pay for every read. Prewarming the tables you know will be wanted moves that cost to a moment you chose.

## A setting that allocates nothing

`effective_cache_size` is the one people set expecting something to happen.

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name = 'effective_cache_size'"
         name         | setting | unit | context 
----------------------+---------+------+---------
 effective_cache_size | 524288  | 8kB  | user
(1 row)
```

Half a million blocks, which is four gigabytes, on a machine where the buffer cache is a hundred and twenty eight megabytes and the cluster was told nothing about how much memory the machine has. Nothing was allocated. The number is an assumption, and the planner uses it for exactly one purpose: deciding how much of an index scan it can expect to find in some cache rather than on a disk.

Force a plan that does the same index lookup two hundred thousand times, and tell the planner the caches are tiny.

```console runnable
$ psql -c "set jit = off" -c "set enable_hashjoin = off" -c "set enable_mergejoin = off" -c "set max_parallel_workers_per_gather = 0" -c "set effective_cache_size = '1MB'" -c "explain select count(*) from s x join s y on x.a = y.a"
SET
SET
SET
SET
SET
                                   QUERY PLAN                                   
--------------------------------------------------------------------------------
 Aggregate  (cost=866083.00..866083.01 rows=1 width=8)
   ->  Nested Loop  (cost=0.42..865583.00 rows=200000 width=0)
         ->  Seq Scan on s x  (cost=0.00..3667.00 rows=200000 width=4)
         ->  Index Only Scan using s_a on s y  (cost=0.42..4.30 rows=1 width=4)
               Index Cond: (a = x.a)
(5 rows)
```

Then tell it the caches are four gigabytes, changing nothing else.

```console runnable
$ psql -c "set jit = off" -c "set enable_hashjoin = off" -c "set enable_mergejoin = off" -c "set max_parallel_workers_per_gather = 0" -c "set effective_cache_size = '4GB'" -c "explain select count(*) from s x join s y on x.a = y.a"
SET
SET
SET
SET
SET
                                   QUERY PLAN                                   
--------------------------------------------------------------------------------
 Aggregate  (cost=95871.00..95871.01 rows=1 width=8)
   ->  Nested Loop  (cost=0.42..95371.00 rows=200000 width=0)
         ->  Seq Scan on s x  (cost=0.00..3667.00 rows=200000 width=4)
         ->  Index Only Scan using s_a on s y  (cost=0.42..0.45 rows=1 width=4)
               Index Cond: (a = x.a)
(5 rows)
```

The plan is identical, down to the sequential scan on the outer side. The cost of the inner index lookup went from four point three to nought point four five, and the total from eight hundred and sixty six thousand to ninety six thousand, a factor of nine. No memory moved. The server did not allocate or free a single page. The only thing that changed is what the planner believes about repeated access, and on a real server that belief is what decides between a nested loop and a hash join.

## Three ways to sort two hundred thousand rows

`work_mem` is the allowance for one sort, or one hash table, or one of several other operations that need to hold rows in memory. The default is four megabytes and it has not changed in years.

```console runnable
$ psql -c "show work_mem" -c "select pg_size_pretty(pg_table_size('s'))"
 work_mem 
----------
 4MB
(1 row)

 pg_size_pretty 
----------------
 13 MB
(1 row)
```

Thirteen megabytes of table, four megabytes of allowance. Sorting the whole thing by its text column cannot be done in memory, and PostgreSQL has three strategies for that situation. Which one it used is in the plan, so every example below is an `explain (analyze)` with the costs and the timings turned off, because the costs are estimates and the timings would differ on every run. Parallel workers are turned off as well, for a reason we will come to.

The first strategy is for when you only want the top of the sorted order.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, costs off, timing off, summary off, buffers off) select a, b from s order by b limit 10"
SET
                        QUERY PLAN                         
-----------------------------------------------------------
 Limit (actual rows=10.00 loops=1)
   ->  Sort (actual rows=10.00 loops=1)
         Sort Key: b
         Sort Method: top-N heapsort  Memory: 26kB
         ->  Seq Scan on s (actual rows=200000.00 loops=1)
(5 rows)
```

`top-N heapsort  Memory: 26kB`. Twenty six kilobytes to sort two hundred thousand rows, because a sort with a limit does not sort two hundred thousand rows. It keeps a heap of the ten best it has seen and throws everything else away as it goes. The `limit` is not an afterthought applied to a finished sort, it changes the algorithm. This is the cheapest way out of a memory problem and it is free.

Take the limit off and the same query needs the whole sorted set.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, costs off, timing off, summary off, buffers off) select a, b from s order by b"
SET
                     QUERY PLAN                      
-----------------------------------------------------
 Sort (actual rows=200000.00 loops=1)
   Sort Key: b
   Sort Method: external merge  Disk: 9208kB
   ->  Seq Scan on s (actual rows=200000.00 loops=1)
(4 rows)
```

`external merge  Disk: 9208kB`. The default four megabytes was not enough, so the sort wrote sorted runs to temporary files and merged them. Nine megabytes of disk, and the query worked. Nothing failed, nothing was logged where anybody would see it, and the only sign is one line in a plan nobody ran.

Give it enough memory and the method changes.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '64MB'" -c "explain (analyze, costs off, timing off, summary off, buffers off) select a, b from s order by b"
SET
SET
                     QUERY PLAN                      
-----------------------------------------------------
 Sort (actual rows=200000.00 loops=1)
   Sort Key: b
   Sort Method: quicksort  Memory: 17082kB
   ->  Seq Scan on s (actual rows=200000.00 loops=1)
(4 rows)
```

`quicksort  Memory: 17082kB`. Seventeen megabytes in memory for thirteen megabytes of table, because the rows are copied into the sort with their own overhead. That is the real number this sort wanted, and it is the number to compare an allowance against: not the size of the table, and not the size of the result.

Take the allowance down to a megabyte and the disk figure does not move.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '1MB'" -c "explain (analyze, costs off, timing off, summary off, buffers off) select a, b from s order by b"
SET
SET
                     QUERY PLAN                      
-----------------------------------------------------
 Sort (actual rows=200000.00 loops=1)
   Sort Key: b
   Sort Method: external merge  Disk: 9208kB
   ->  Seq Scan on s (actual rows=200000.00 loops=1)
(4 rows)
```

Still nine thousand two hundred and eight kilobytes. One megabyte and four megabytes spill the same amount, because the amount written is the data that has to go through the files, not the amount by which the allowance was missed. A smaller allowance means more runs to merge rather than more bytes on disk.

## The two numbers that both mean disk

Turn the buffer reporting back on and the plan says something more.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '1MB'" -c "explain (analyze, costs off, timing off, summary off) select a, b from s order by b"
SET
SET
                       QUERY PLAN                        
---------------------------------------------------------
 Sort (actual rows=200000.00 loops=1)
   Sort Key: b
   Sort Method: external merge  Disk: 9208kB
   Buffers: shared hit=1670, temp read=2302 written=2318
   ->  Seq Scan on s (actual rows=200000.00 loops=1)
         Buffers: shared hit=1667
 Planning:
   Buffers: shared hit=107
(8 rows)
```

`temp read=2302 written=2318` counts blocks of temporary file traffic, two thousand three hundred and two read and two thousand three hundred and eighteen written, in eight kilobyte blocks. The `shared hit=1670` on the sort node is the table and its maps coming out of the buffer cache. `Planning: Buffers: shared hit=107` is the planner reading the catalogue, and it is there on every plan and nothing to do with the sort.

So a spilling sort has two sizes: the space the sort used, which is what `Disk` reports, and the traffic through the files, which is what `temp` reports. They are close but not equal, and in a moment the log will give a third number that is smaller than both.

## One allowance per sort, not per query

This is the part of `work_mem` that catches everybody. The allowance is not what the query may use. It is what one node may use.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '1MB'" -c "explain (analyze, costs off, timing off, summary off) select * from (select a, b from s order by b) x union all select * from (select a, c from t2 order by c) y"
SET
SET
                          QUERY PLAN                           
---------------------------------------------------------------
 Append (actual rows=400000.00 loops=1)
   Buffers: shared hit=3337, temp read=4604 written=4636
   ->  Sort (actual rows=200000.00 loops=1)
         Sort Key: s.b
         Sort Method: external merge  Disk: 9208kB
         Buffers: shared hit=1670, temp read=2302 written=2318
         ->  Seq Scan on s (actual rows=200000.00 loops=1)
               Buffers: shared hit=1667
   ->  Sort (actual rows=200000.00 loops=1)
         Sort Key: t2.c
         Sort Method: external merge  Disk: 9208kB
         Buffers: shared hit=1667, temp read=2302 written=2318
         ->  Seq Scan on t2 (actual rows=200000.00 loops=1)
               Buffers: shared hit=1667
 Planning:
   Buffers: shared hit=117
(16 rows)
```

Two sorts in one plan, each with its own `external merge  Disk: 9208kB`, and the `Append` above them reporting `temp read=4604 written=4636`, exactly double. One query, one megabyte of `work_mem`, eighteen megabytes of temporary files.

A plan with a sort inside a nested loop is worse than that, because the allowance is per execution of the node. This is why the arithmetic of multiplying `max_connections` by `work_mem` gives a number nobody has ever reached and a number nobody is safe at, both at once.

## Finding the spill without running the query yourself

A plan tells you about a query you ran on purpose. The spills that matter are the ones in production, from queries nobody is watching, and there are two places the server records them.

The first is the log. One setting controls it, and this cluster was started with it on.

```console runnable
$ psql -c "show log_temp_files"
 log_temp_files 
----------------
 0
(1 row)
```

Zero means log every temporary file whatever its size. The value is a size, so it is a threshold rather than a switch, which we will use in a minute. Count the log lines, run the spilling query, and read what was added. The counting is necessary because the query returns before the server has finished writing.

```console runnable
$ N=$(wc -l < ms.log)
```

```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '1MB'" -c "select count(*) from (select a, b from s order by b) x" > /dev/null
```

```console runnable
$ until [ "$(wc -l < ms.log)" -gt "$N" ]; do sleep 0.1; done
```

```console runnable
$ sleep 0.4
```

```console runnable
$ tail -n +$((N + 1)) ms.log | sed -E 's/^[^]]+\] //; s/pgsql_tmp[0-9.]+/pgsql_tmpNNN/'
LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmpNNN", size 8626176
STATEMENT:  select count(*) from (select a, b from s order by b) x
```

One line per temporary file with the path relative to the data directory, and the statement that caused it. The path is inside `base/pgsql_tmp`, which is the temporary directory in the default tablespace.

Now look at the size. The log says eight million six hundred and twenty six thousand one hundred and seventy six bytes, which is eight thousand four hundred and twenty four kilobytes. The plan for the same sort said nine thousand two hundred and eight. They are different numbers because they answer different questions: the plan reports the space the sort occupied at its widest, and the log reports how big the file was when it was closed, after the merge had consumed the earlier runs.

The second place is a catalogue counter, per database and cumulative. Reset the statistics so the numbers start from zero.

```console runnable
$ psql -q -c "select pg_stat_reset()"
 pg_stat_reset 
---------------
 
(1 row)
```

```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '1MB'" -c "select count(*) from (select a, b from s order by b) x" > /dev/null
```

```console runnable
$ psql -c "select temp_files, temp_bytes, pg_size_pretty(temp_bytes) from pg_stat_database where datname = current_database()"
 temp_files | temp_bytes | pg_size_pretty 
------------+------------+----------------
          1 |    8626176 | 8424 kB
(1 row)
```

One file, eight million six hundred and twenty six thousand one hundred and seventy six bytes, the same number the log gave. Run the query again.

```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '1MB'" -c "select count(*) from (select a, b from s order by b) x" > /dev/null
```

```console runnable
$ psql -c "select temp_files, temp_bytes, pg_size_pretty(temp_bytes) from pg_stat_database where datname = current_database()"
 temp_files | temp_bytes | pg_size_pretty 
------------+------------+----------------
          2 |   17252352 | 16 MB
(1 row)
```

Two files and twice the bytes. The counter is cumulative since the last reset, which makes it useless as an alarm and perfect as a trend: a database whose `temp_bytes` climbs by gigabytes a day is a database with a `work_mem` problem, and you can see that without having caught a single query in the act.

## A threshold, not a switch

Logging every temporary file is right on a test cluster and wrong on a busy one, where a hundred small sorts a second would drown the log. The setting is a size, so give it one.

```console runnable
$ psql -q -c "alter system set log_temp_files = '10MB'"
```

```console runnable
$ N=$(wc -l < ms.log)
```

```console runnable
$ psql -q -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ until [ "$(wc -l < ms.log)" -gt "$N" ]; do sleep 0.1; done
```

```console runnable
$ sleep 0.4
```

```console runnable
$ tail -n +$((N + 1)) ms.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "log_temp_files" changed to "10MB"
```

The reload took it, as `log_temp_files` is a `sighup` parameter. Now run exactly the same spilling query.

```console runnable
$ N=$(wc -l < ms.log)
```

```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '1MB'" -c "select count(*) from (select a, b from s order by b) x" > /dev/null
```

```console runnable
$ sleep 0.6
```

```console runnable
$ echo "log lines since the query: $(($(wc -l < ms.log) - N))"
log lines since the query: 0
```

Nothing. The sort still spilled, the file was still written, and the log says nothing at all, because eight and a half megabytes is below the ten megabyte threshold. This is worth knowing in both directions. A threshold is how you make the log useful on a real server, and it is also why a silent log is not evidence that nothing spilled.

Put it back to zero for the rest of the lesson.

```console runnable
$ psql -q -c "alter system set log_temp_files = 0" -c "select pg_reload_conf()" > /dev/null
```

## Hash tables get a multiplier

A sort is not the only thing that needs memory. A hash join builds a table of one side in memory, and since version thirteen its allowance has not been `work_mem` but `work_mem` times a multiplier.

```console runnable
$ psql -c "select name, setting from pg_settings where name = 'hash_mem_multiplier'"
        name         | setting 
---------------------+---------
 hash_mem_multiplier | 2
(1 row)
```

The default is two, so a hash table may use twice what a sort may. The reason is that a hash table that does not fit is much more expensive than a sort that does not fit, and the two were tied together for years to the detriment of the hash join.

Force a hash join with an allowance far too small for it.

```console runnable
$ psql -c "set enable_mergejoin = off" -c "set enable_nestloop = off" -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '64kB'" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from s join t2 using (a)"
SET
SET
SET
SET
                            QUERY PLAN                            
------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Hash Join (actual rows=200000.00 loops=1)
         Hash Cond: (s.a = t2.a)
         ->  Seq Scan on s (actual rows=200000.00 loops=1)
         ->  Hash (actual rows=200000.00 loops=1)
               Buckets: 16384  Batches: 32  Memory Usage: 350kB
               ->  Seq Scan on t2 (actual rows=200000.00 loops=1)
(7 rows)
```

`Buckets: 16384  Batches: 32  Memory Usage: 350kB`. Thirty two batches is the hash join equivalent of spilling: the build side was cut into thirty two pieces, each small enough to hold, and the other side was read thirty two times over and partitioned the same way. One batch is what you want. Thirty two is a lot of extra reading.

Now raise the multiplier and change nothing else.

```console runnable
$ psql -c "set enable_mergejoin = off" -c "set enable_nestloop = off" -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '64kB'" -c "set hash_mem_multiplier = 16" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from s join t2 using (a)"
SET
SET
SET
SET
SET
                            QUERY PLAN                            
------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Hash Join (actual rows=200000.00 loops=1)
         Hash Cond: (s.a = t2.a)
         ->  Seq Scan on s (actual rows=200000.00 loops=1)
         ->  Hash (actual rows=200000.00 loops=1)
               Buckets: 32768  Batches: 16  Memory Usage: 703kB
               ->  Seq Scan on t2 (actual rows=200000.00 loops=1)
(7 rows)
```

Sixteen batches instead of thirty two, twice the buckets, twice the memory. Eight times the multiplier halved the batches, which is the shape of the curve here: you buy improvement slowly. Raising `hash_mem_multiplier` is still the better knob than raising `work_mem` when the problem is a hash join, because it leaves every sort in every other query alone.

## And every worker gets its own

One more multiplier that is not written anywhere as a multiplier. A parallel plan runs the same node in several processes, and each process has its own `work_mem`.

```console runnable
$ psql -c "show max_parallel_workers_per_gather" -c "show max_parallel_workers" -c "show max_worker_processes"
 max_parallel_workers_per_gather 
---------------------------------
 2
(1 row)

 max_parallel_workers 
----------------------
 8
(1 row)

 max_worker_processes 
----------------------
 8
(1 row)
```

Two workers per gather by default, out of a pool of eight. Force a parallel sort on our table.

```console runnable
$ psql -c "set min_parallel_table_scan_size = 0" -c "set parallel_setup_cost = 0" -c "set parallel_tuple_cost = 0" -c "set max_parallel_workers_per_gather = 2" -c "explain (costs off) select count(*) from (select a, b from s order by b) x"
SET
SET
SET
SET
                QUERY PLAN                
------------------------------------------
 Aggregate
   ->  Gather Merge
         Workers Planned: 2
         ->  Sort
               Sort Key: s.b
               ->  Parallel Seq Scan on s
(6 rows)
```

`Workers Planned: 2` above a `Sort` inside a `Parallel Seq Scan` means three processes are sorting: two workers and the leader, which joins in. Each has the full `work_mem`, so the query may use three times the allowance, and the `Gather Merge` above them merges three sorted streams. That is the correct behaviour, and it is the reason every example earlier in this lesson turned parallelism off: with it on, the numbers in the plan are a third of the work each and the arithmetic stops being obvious. How a plan becomes parallel is the subject of [[parallel-query-and-jit]].

## The other allowance

`maintenance_work_mem` is the allowance for the operations a person asks for rather than the ones a query needs: building an index, vacuuming, adding a foreign key. Its default is sixteen times `work_mem`, on the reasoning that there is usually one of these running rather than hundreds.

```console runnable
$ psql -c "show maintenance_work_mem" -c "show max_parallel_maintenance_workers"
 maintenance_work_mem 
----------------------
 64MB
(1 row)

 max_parallel_maintenance_workers 
----------------------------------
 2
(1 row)
```

Sixty four megabytes, and a second setting that will matter in a moment. Build an index on the text column with the allowance set absurdly low, with parallelism off for now, and read the log.

```console runnable
$ N=$(wc -l < ms.log)
```

```console runnable
$ psql -q -c "set max_parallel_maintenance_workers = 0" -c "set maintenance_work_mem = '1MB'" -c "create index s_b on s (b)"
```

```console runnable
$ until [ "$(wc -l < ms.log)" -gt "$N" ]; do sleep 0.1; done
```

```console runnable
$ sleep 0.4
```

```console runnable
$ tail -n +$((N + 1)) ms.log | sed -E 's/^[^]]+\] //; s/pgsql_tmp[0-9.]+/pgsql_tmpNNN/'
LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmpNNN", size 10452992
STATEMENT:  create index s_b on s (b)
```

One temporary file of ten million four hundred and fifty two thousand nine hundred and ninety two bytes. An index build is a sort, so it spills exactly like one, and `log_temp_files` catches it with the statement that caused it.

Drop the index and build it again with the default allowance.

```console runnable
$ psql -q -c "drop index s_b"
```

```console runnable
$ N=$(wc -l < ms.log)
```

```console runnable
$ psql -q -c "set max_parallel_maintenance_workers = 0" -c "set maintenance_work_mem = '64MB'" -c "create index s_b on s (b)"
```

```console runnable
$ sleep 0.6
```

```console runnable
$ echo "temporary files logged: $(tail -n +$((N + 1)) ms.log | grep -c 'temporary file')"
temporary files logged: 0
```

Nothing logged. The build fitted in sixty four megabytes. That is the whole effect of `maintenance_work_mem` on an index build and it is pleasingly simple: too small and the sort goes through files, big enough and it does not.

## The index build that always writes

Now put the parallelism back, because this is where the simple story stops. Build the same index at one megabyte with two workers allowed.

```console runnable
$ psql -q -c "drop index s_b"
```

```console runnable
$ N=$(wc -l < ms.log)
```

```console runnable
$ psql -q -c "set max_parallel_maintenance_workers = 2" -c "set maintenance_work_mem = '1MB'" -c "create index s_b on s (b)"
```

```console runnable
$ sleep 1
```

```console runnable
$ echo "temporary files logged: $(tail -n +$((N + 1)) ms.log | grep -c 'temporary file')"
temporary files logged: 1
```

```console runnable
$ tail -n +$((N + 1)) ms.log | grep 'temporary file' | sed -E 's/^[^]]+\] //; s/pgsql_tmp[0-9.]+/pgsql_tmpNNN/'
LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmpNNN", size 10452992
```

One file, and look at the size: ten million four hundred and fifty two thousand nine hundred and ninety two bytes, exactly what the serial build wrote. No workers were used at all. PostgreSQL will not cut the allowance below about thirty two megabytes per participant, so at one megabyte it quietly builds the index on its own. Allowing workers is permission, not instruction.

Try thirty two megabytes.

```console runnable
$ psql -q -c "drop index s_b"
```

```console runnable
$ N=$(wc -l < ms.log)
```

```console runnable
$ psql -q -c "set max_parallel_maintenance_workers = 2" -c "set maintenance_work_mem = '32MB'" -c "create index s_b on s (b)"
```

```console runnable
$ sleep 1
```

```console runnable
$ echo "temporary files logged: $(tail -n +$((N + 1)) ms.log | grep -c 'temporary file')"
temporary files logged: 0
```

Nothing, so that one was serial too and it fitted. Now sixty four.

```console runnable
$ psql -q -c "drop index s_b"
```

```console runnable
$ N=$(wc -l < ms.log)
```

```console runnable
$ psql -q -c "set max_parallel_maintenance_workers = 2" -c "set maintenance_work_mem = '64MB'" -c "create index s_b on s (b)"
```

```console runnable
$ sleep 1
```

```console runnable
$ echo "temporary files logged: $(tail -n +$((N + 1)) ms.log | grep -c 'temporary file')"
temporary files logged: 2
```

```console runnable
$ tail -n +$((N + 1)) ms.log | grep 'temporary file' | sed -E 's/^[^]]+\] //; s/pgsql_tmp[0-9.]+/pgsql_tmpNNN/; s/size [0-9]+/size <bytes>/' | sort
LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmpNNNfileset/0.0", size <bytes>
LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmpNNNfileset/1.0", size <bytes>
```

Two files, at sixty four megabytes, when the serial build at the same sixty four megabytes wrote none. The paths are the reason: they are inside a `fileset` directory and numbered, one per participant. A parallel index build hands each participant's sorted run to the leader through a shared file, so it always writes, however much memory it has. The files are not a sign that anything is too small.

The lesson from the pair is that counting temporary files is a bad way to decide whether `maintenance_work_mem` is big enough, unless you know whether the build was parallel. Set `max_parallel_maintenance_workers` to zero while measuring, or compare like with like. Drop the index one last time.

```console runnable
$ psql -q -c "drop index s_b"
```

## What vacuum does with it now

Vacuum uses the same allowance, under a different name when it is automatic.

```console runnable
$ psql -c "select name, setting, unit from pg_settings where name = 'autovacuum_work_mem'"
        name         | setting | unit 
---------------------+---------+------
 autovacuum_work_mem | -1      | kB
(1 row)
```

Minus one means use `maintenance_work_mem`. The received wisdom about this setting is that vacuum collects the identifiers of dead rows into a buffer of that size, and when the buffer fills it stops, goes and cleans every index, comes back and carries on, so a too small allowance makes a vacuum walk the indexes several times. That is what `index scans` in the verbose output counts.

Make four hundred thousand rows, index them, kill half, and vacuum with one megabyte.

```console runnable
$ psql -q -c "create table v (a int, b text) with (autovacuum_enabled = off)"
```

```console runnable
$ psql -q -c "insert into v select g, md5(g::text) from generate_series(1, 400000) g"
```

```console runnable
$ psql -q -c "create index v_a on v (a)"
```

```console runnable
$ psql -q -c "delete from v where a % 2 = 0"
```

```console runnable
$ psql -c "select pg_size_pretty(pg_table_size('v')), pg_size_pretty(pg_relation_size('v_a'))"
 pg_size_pretty | pg_size_pretty 
----------------+----------------
 26 MB          | 8792 kB
(1 row)
```

```console runnable
$ psql -c "set maintenance_work_mem = '1MB'" -c "vacuum (verbose) v" 2>&1 | grep -E 'vacuuming "postgres.public.v"|index scan needed|^tuples: 200000'
INFO:  vacuuming "postgres.public.v"
INFO:  finished vacuuming "postgres.public.v": index scans: 1
tuples: 200000 removed, 200000 remain, 0 are dead but not yet removable
index scan needed: 3334 pages from table (100.00% of total) had 200000 dead item identifiers removed
```

`index scans: 1`, for two hundred thousand dead item identifiers, in one megabyte. The received wisdom is out of date. Version seventeen replaced the flat array with a radix tree that stores dead identifiers compressed, and the arithmetic that used to say six bytes per dead row and therefore so many passes no longer applies by a wide margin. Getting several index scans out of a modern vacuum takes millions of dead rows and an allowance of a megabyte, and on anything you would meet in practice the answer is one. The vacuum mechanics themselves are the subject of [[mvcc-and-vacuum]].

Note also what the verbose output does not report: how much of the allowance was used. There is no number to compare against, which is another reason the old advice survived so long.

## The allowance with its own buffers

Temporary tables are the odd case. A temporary table belongs to one session, it is dropped when the session ends, and it is not read or written through the shared buffer cache at all. It has its own pool, per session, sized by `temp_buffers`.

```console runnable
$ psql -c "show temp_buffers"
 temp_buffers 
--------------
 8MB
(1 row)
```

Eight megabytes per session, as blocks. Create a temporary table of two hundred thousand rows and go looking for it in the shared cache.

```console runnable
$ psql -c "create temp table tt as select a, b from s" -c "select count(*) as cached from pg_buffercache b join pg_class c on b.relfilenode = pg_relation_filenode(c.oid) where c.relname = 'tt'" -c "select pg_size_pretty(pg_relation_size('tt'))"
SELECT 200000
 cached 
--------
      0
(1 row)

 pg_size_pretty 
----------------
 14 MB
(1 row)
```

Fourteen megabytes of table and not one buffer in the cache. The pages are in the session's own local buffers, and nothing outside that session can see them, which also means `pg_buffercache` is not the way to investigate a temporary table and never will be.

The setting has one unusual rule, which is the only `user` context parameter in this lesson that can be refused.

```console runnable
$ psql -c "create temp table tt (a int)" -c "insert into tt select generate_series(1, 10000)" -c "set temp_buffers = '16MB'"; echo "exit $?"
CREATE TABLE
INSERT 0 10000
ERROR:  invalid value for parameter "temp_buffers": 2048
DETAIL:  "temp_buffers" cannot be changed after any temporary tables have been accessed in the session.
exit 1
```

Exit status one. The local pool is allocated the first time it is needed and cannot then be resized, so the setting has to be changed before the session touches a temporary table. Before, it works.

```console runnable
$ psql -c "create temp table tt (a int)" -c "set temp_buffers = '16MB'" -c "show temp_buffers"
CREATE TABLE
SET
 temp_buffers 
--------------
 16MB
(1 row)
```

Which means a connection pool that sets `temp_buffers` on checkout has to do it as the first statement, and an application that uses temporary tables heavily has to set it in the configuration file or on the role rather than in the session where it matters.

## The sort that needs no memory

Before changing any of these numbers, there is a better question: does this query need to sort at all. An index is a sorted structure, so a plan that reads an index in order does not sort.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '64kB'" -c "explain (analyze, costs off, timing off, summary off, buffers off) select a from s order by a"
SET
SET
                           QUERY PLAN                           
----------------------------------------------------------------
 Index Only Scan using s_a on s (actual rows=200000.00 loops=1)
   Heap Fetches: 0
   Index Searches: 1
(3 rows)
```

Two hundred thousand rows in order with `work_mem` at sixty four kilobytes, because the index is already in order and the executor just walks it. `Heap Fetches: 0` means the visibility map answered for every row and the table was not touched. No sort node, no memory, no spill.

With a range, the same shape.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, costs off, timing off, summary off, buffers off) select a from s where a between 1 and 20000 order by a"
SET
                          QUERY PLAN                           
---------------------------------------------------------------
 Index Only Scan using s_a on s (actual rows=20000.00 loops=1)
   Index Cond: ((a >= 1) AND (a <= 20000))
   Heap Fetches: 0
   Index Searches: 1
(4 rows)
```

That is the real fix for most spilling sorts, and it costs nothing at run time. It is the subject of [[indexes]], and it is worth saying here because the first instinct when a plan says `external merge` is to raise the allowance, and the better instinct is to look at whether the sort should be there at all.

Three numbers to leave in your head before the other engines.

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name in ('work_mem', 'hash_mem_multiplier', 'max_connections') order by name"
        name         | setting | unit |  context   
---------------------+---------+------+------------
 hash_mem_multiplier | 2       |      | user
 max_connections     | 100     |      | postmaster
 work_mem            | 4096    | kB   | user
(3 rows)
```

## The same job in MySQL

MySQL draws the same line in the same place, one shared pool and a set of per connection buffers, and then differs on almost every detail. Start with the per connection ones, which are easy to find because they are named for it.

```console runnable
$ mysql -NB -e "show global variables like '%buffer_size'"
bulk_insert_buffer_size	8388608
innodb_ddl_buffer_size	1048576
innodb_log_buffer_size	67108864
innodb_sort_buffer_size	1048576
join_buffer_size	262144
key_buffer_size	16777216
myisam_sort_buffer_size	8388608
preload_buffer_size	32768
read_buffer_size	131072
read_rnd_buffer_size	262144
select_into_buffer_size	131072
set_operations_buffer_size	262144
sort_buffer_size	262144
```

Thirteen of them, and the four that matter for ordinary queries are `sort_buffer_size` at two hundred and fifty six kilobytes, `join_buffer_size` at the same, `read_buffer_size` at a hundred and twenty eight, and `read_rnd_buffer_size` at two hundred and fifty six. These are what `work_mem` is, split by purpose: MySQL does not have one allowance for several kinds of operation, it has one allowance per kind.

The temporary table settings are separate again.

```console runnable
$ mysql -NB -e "show global variables where variable_name in ('tmp_table_size', 'max_heap_table_size', 'thread_stack', 'internal_tmp_mem_storage_engine', 'temptable_max_ram', 'max_connections')"
internal_tmp_mem_storage_engine	TempTable
max_connections	151
max_heap_table_size	16777216
temptable_max_ram	1073741824
thread_stack	1048576
tmp_table_size	16777216
```

A query that needs an internal temporary table gets one in memory up to `tmp_table_size` or `max_heap_table_size`, whichever is smaller, and on disk after that. `internal_tmp_mem_storage_engine` reading TempTable means those in memory tables come out of a shared allocator capped by `temptable_max_ram` at one gigabyte, which is a layer PostgreSQL has no equivalent of. And `thread_stack` at one megabyte is the per connection cost PostgreSQL does not have at all, because its connections are processes with stacks the operating system grows as needed.

The shared pool is the buffer pool, and the naming makes the family easy to read.

```console runnable
$ mysql -NB -e "show global variables like 'innodb_buffer_pool%'"
innodb_buffer_pool_chunk_size	67108864
innodb_buffer_pool_dump_at_shutdown	ON
innodb_buffer_pool_dump_now	OFF
innodb_buffer_pool_dump_pct	25
innodb_buffer_pool_filename	ib_buffer_pool
innodb_buffer_pool_in_core_file	OFF
innodb_buffer_pool_instances	1
innodb_buffer_pool_load_abort	OFF
innodb_buffer_pool_load_at_startup	ON
innodb_buffer_pool_load_now	OFF
innodb_buffer_pool_size	67108864
```

Sixty four megabytes, in one instance, with a chunk size equal to the whole pool. The chunk is the unit a resize moves, and the number of instances is how many independent pools the memory is split into, both of which are decisions PostgreSQL does not expose because it has one pool and no online resize. MySQL can change this pool on a running server, which the previous lesson showed.

The pool in pages rather than bytes, which is the row to compare against a PostgreSQL buffer count.

```console runnable
$ mysql -NB -e "select pool_size, pool_size * 16384 / 1048576 as megabytes from information_schema.innodb_buffer_pool_stats"
4096	64.0000
```

Four thousand and ninety six pages of sixteen kilobytes against sixteen thousand three hundred and eighty four of eight. Both defaults are small and both are meant to be changed.

## Watching a MySQL sort spill

Our MySQL table has the same two hundred thousand rows.

```console runnable
$ mysql learner -NB -e "select count(*) from ms_m"
200000
```

A sort MySQL cannot get out of doing is a sort on a column with no usable index.

```console runnable
$ mysql learner -NB -e "explain select b from ms_m order by b limit 200000" | awk -F'\t' '{print "access type:", $5, " key:", $7, " extra:", $12}'
access type: ALL  key: NULL  extra: Using filesort
```

`Using filesort` in the Extra column is the equivalent of a `Sort` node, and it says nothing about memory. Unlike PostgreSQL, the plan will not tell you how the sort went, so the first place to look is a status counter.

```console runnable
$ B=$(mysql -NB -e "show global status like 'Sort_merge_passes'" | awk '{print $2}')
```

```console runnable
$ mysql learner -NB -e "set session sort_buffer_size = 32768; select count(*) from (select b from ms_m order by b limit 200000) x"
200000
```

```console runnable
$ mysql -NB -e "show global status like 'Sort_merge_passes'" | awk -v b="$B" '{print "merge passes for that sort:", $2 - b}'
merge passes for that sort: 113
```

A hundred and thirteen merge passes, with a thirty two kilobyte sort buffer. The counter is global and cumulative, so the only way to attribute it to one query is to read it before and after, which is what the subtraction above does. Give the same sort thirty two megabytes.

```console runnable
$ B=$(mysql -NB -e "show global status like 'Sort_merge_passes'" | awk '{print $2}')
```

```console runnable
$ mysql learner -NB -e "set session sort_buffer_size = 33554432; select count(*) from (select b from ms_m order by b limit 200000) x"
200000
```

```console runnable
$ mysql -NB -e "show global status like 'Sort_merge_passes'" | awk -v b="$B" '{print "merge passes for that sort:", $2 - b}'
merge passes for that sort: 0
```

Zero. That is the MySQL signal for a sort that fitted, and it is a counter rather than a plan line.

There is a way to get the whole picture, and it is the closest thing MySQL has to PostgreSQL's `Sort Method` line. The optimizer trace records what the sort decided, in JSON, for the last statement of the session.

```console runnable
$ mysql learner -NB -e "set session optimizer_trace = 'enabled=on'; set session sort_buffer_size = 32768; select count(*) from (select b from ms_m order by b limit 200000) x; select json_pretty(json_remove(json_extract(trace, '\$**.filesort_summary[0]'), '\$[0].num_rows_estimate')) from information_schema.optimizer_trace" | sed 's/\\n/\n/g'
200000
[
  {
    "key_size": 521,
    "row_size": 655,
    "sort_mode": "<varlen_sort_key, packed_additional_fields>",
    "num_rows_found": 200000,
    "sort_algorithm": "std::sort",
    "memory_available": 32768,
    "peak_memory_used": 36472,
    "max_rows_per_buffer": 50,
    "num_initial_chunks_spilled_to_disk": 688
  }
]
```

Everything is there: `memory_available` of thirty two thousand seven hundred and sixty eight, a `peak_memory_used` slightly above it, a `max_rows_per_buffer` of fifty, so fifty rows at a time were sorted and written, and `num_initial_chunks_spilled_to_disk` of six hundred and eighty eight. Six hundred and eighty eight chunks merged in a hundred and thirteen passes. The same sort with a real buffer.

```console runnable
$ mysql learner -NB -e "set session optimizer_trace = 'enabled=on'; set session sort_buffer_size = 33554432; select count(*) from (select b from ms_m order by b limit 200000) x; select json_pretty(json_remove(json_extract(trace, '\$**.filesort_summary[0]'), '\$[0].num_rows_estimate')) from information_schema.optimizer_trace" | sed 's/\\n/\n/g'
200000
[
  {
    "key_size": 521,
    "row_size": 655,
    "sort_mode": "<varlen_sort_key, packed_additional_fields>",
    "num_rows_found": 200000,
    "sort_algorithm": "std::sort",
    "memory_available": 33554432,
    "peak_memory_used": 30729430,
    "max_rows_per_buffer": 50610,
    "num_initial_chunks_spilled_to_disk": 0
  }
]
```

Fifty thousand six hundred and ten rows per buffer, thirty megabytes of peak usage, nothing spilled. Note that `peak_memory_used` is reported in both cases, which PostgreSQL only tells you when the sort fitted. The trace is off by default and expensive, so it is a tool for one query at a time rather than for a production server, but for that one query it is better than anything PostgreSQL offers.

The temporary table side has its own counter, and the same before and after technique.

```console runnable
$ B=$(mysql -NB -e "show global status like 'Created_tmp_disk_tables'" | awk '{print $2}')
```

```console runnable
$ mysql learner -NB -e "set session tmp_table_size = 16384; set session max_heap_table_size = 16384; select count(*) from (select b, count(*) from ms_m group by b) x"
200000
```

```console runnable
$ mysql -NB -e "show global status like 'Created_tmp_disk_tables'" | awk -v b="$B" '{print "disk temporary tables for that query:", $2 - b}'
disk temporary tables for that query: 2
```

Two, for one grouping query, with the limit set to sixteen kilobytes. `Created_tmp_disk_tables` against `Created_tmp_tables` is the ratio people watch, and it is the MySQL version of `temp_files` in `pg_stat_database`.

Session and global are separate here, as they are in PostgreSQL, but the spelling is different and worth seeing once.

```console runnable
$ mysql -NB -e "select @@global.sort_buffer_size as global_bytes; set session sort_buffer_size = 1048576; select @@session.sort_buffer_size as session_bytes; select @@global.sort_buffer_size as global_bytes_again"
262144
1048576
262144
```

A session set leaves the global value alone, and new connections keep getting the global one. The variable is read with a prefix rather than with a different function, which is the only real difference.

And the arithmetic nobody should trust, for the record.

```console runnable
$ mysql -NB -e "select @@max_connections * (@@sort_buffer_size + @@join_buffer_size + @@read_buffer_size) / 1048576 as megabytes_if_every_connection_sorted"
94.3750
```

Ninety four megabytes if every one of a hundred and fifty one connections sorted and joined and scanned at once. The same calculation in PostgreSQL is wrong for the opposite reason: there the allowance is per operation, so the real worst case is higher than the product, not lower.

## And in SQLite

SQLite has no server, so every one of these settings is per connection, and most of them are per connection whether you like it or not. Start a fresh database with one table.

```console runnable
$ rm -f ms.db
```

```console runnable
$ sqlite3 ms.db "create table t (a integer primary key, b text)"
```

Six pragmas cover the whole subject.

```console runnable
$ sqlite3 ms.db "pragma cache_size" "pragma page_size" "pragma temp_store" "pragma mmap_size" "pragma soft_heap_limit" "pragma hard_heap_limit"
-2000
4096
0
0
0
0
```

`cache_size` of minus two thousand is the one to understand. A negative value means kibibytes and a positive value means pages, so the default is two thousand kibibytes of cache rather than two thousand pages. That sign convention exists because the page size can change and a cache measured in pages would silently change meaning with it.

Both forms work and read back as they were written.

```console runnable
$ sqlite3 ms.db "pragma cache_size = 100" "pragma cache_size"
100
```

```console runnable
$ sqlite3 ms.db "pragma cache_size = -8000" "pragma cache_size"
-8000
```

A hundred means a hundred pages, which at four kilobytes a page is four hundred kilobytes, a quarter of the default. Minus eight thousand means eight thousand kibibytes, four times the default. And neither survives the process.

```console runnable
$ sqlite3 ms.db "pragma cache_size"
-2000
```

Back to the default, because each `sqlite3` invocation is a new connection and nothing about this was written to the file. That is the whole difference from the server engines and it is the thing applications get wrong.

`temp_store` says where a sort that does not fit goes.

```console runnable
$ sqlite3 ms.db "pragma temp_store = memory" "pragma temp_store"
2
```

```console runnable
$ sqlite3 ms.db "pragma temp_store"
0
```

Two means memory, and reading it from a new connection gives nought, which means use the compiled in default. Setting it to memory is how you tell SQLite to keep temporary tables and sort runs in RAM, and it is per connection like everything else.

`mmap_size` is the one setting here with no PostgreSQL analogue.

```console runnable
$ sqlite3 ms.db "pragma mmap_size = 268435456" "pragma mmap_size"
268435456
268435456
```

Two hundred and fifty six megabytes, reported twice because the set itself returns the value. The database file is then mapped into the process and read without a copy into the page cache, which is faster for reads and has nothing to do with the sort allowances.

The two heap limits are soft and hard caps on everything SQLite allocates.

```console runnable
$ sqlite3 ms.db "pragma soft_heap_limit = 16777216" "pragma soft_heap_limit" "pragma hard_heap_limit = 33554432" "pragma hard_heap_limit"
16777216
16777216
33554432
33554432
```

Both off by default. The soft limit makes SQLite try to release memory when it passes the figure, and the hard limit makes an allocation above it fail rather than succeed, which is a safety belt for an embedded process rather than a performance setting.

Finally, the defaults are compiled in, so the library can tell you what they were.

```console runnable
$ sqlite3 ms.db "pragma compile_options" | grep -E 'CACHE|PAGE_SIZE|TEMP_STORE|MMAP|MEMORY'
DEFAULT_CACHE_SIZE=-2000
DEFAULT_MMAP_SIZE=0
DEFAULT_PAGE_SIZE=4096
DEFAULT_PCACHE_INITSZ=20
MAX_DEFAULT_PAGE_SIZE=32768
MAX_MMAP_SIZE=0x7fff0000
MAX_PAGE_SIZE=65536
TEMP_STORE=1
```

`DEFAULT_CACHE_SIZE=-2000`, `DEFAULT_PAGE_SIZE=4096`, `TEMP_STORE=1`. That last one is why `temp_store` reading nought means files: a compiled in value of one means files by default and allow the pragma to override. A build with two there would default to memory, and the pragma would read the same nought on both.

```console runnable
$ sqlite3 ms.db "select count(*) from pragma_compile_options"
59

[rc 0]
```

Fifty nine compiled in options altogether, which is where to look first when the same version of SQLite behaves differently on two machines.

## What to remember

`shared_buffers` is one allocation for the whole server, made at startup and changed only by a restart. Everything else in this lesson is per connection and changeable in a session.

`work_mem` is the allowance for one node of one plan, not for one query and not for one connection. Two sorts in a plan get two allowances, and a sort inside a nested loop gets one per execution.

A sort with a `limit` is a different algorithm. Twenty six kilobytes sorted two hundred thousand rows here, against seventeen megabytes without the limit.

A spilling sort has three sizes that are all correct. The plan reports the space the sort occupied at its widest, the log reports the file as it was when it closed, and `temp_bytes` in `pg_stat_database` adds up every file since the counter was reset.

`log_temp_files` is a threshold in kilobytes, not a switch. A log that says nothing proves nothing unless the threshold is zero.

`hash_mem_multiplier` is the allowance for hash tables, two by default, and raising it is the right fix for a hash join with too many batches because it leaves every sort alone.

`effective_cache_size` allocates nothing. It is a planner cost constant, and its only job is to change what repeated index access is assumed to cost.

Each parallel worker gets its own `work_mem`, so a plan with two workers may use three allowances for one node.

An index build spills when `maintenance_work_mem` is too small, and a parallel index build writes temporary files whatever the allowance is, because the participants hand their sorted runs to the leader through files.

A vacuum with a tiny `maintenance_work_mem` no longer makes several index passes in any ordinary case. Version seventeen compressed the dead item identifiers, and two hundred thousand of them fitted in one megabyte.

A temporary table lives in the session's own buffers, so `pg_buffercache` cannot see it, and `temp_buffers` cannot be changed once a session has touched one.

MySQL splits `work_mem` into a buffer per purpose and reports sorts through cumulative status counters rather than through the plan, with the optimizer trace as the one place that shows what a sort actually decided.

In SQLite every one of these settings is per connection, a negative `cache_size` means kibibytes while a positive one means pages, and nothing you set survives the process.

```quiz
id: ms-q1
question: A query plan has two Sort nodes, each reporting external merge, and work_mem is set to 4MB. How much memory was this one query allowed for sorting?
options:
  - text: Eight megabytes, because the allowance is per sort node and there are two of them.
    correct: true
  - text: Four megabytes, because the allowance is per query.
    why: There is no per query allowance anywhere in PostgreSQL. The parameter is consulted by each node that needs working memory, independently.
  - text: Four megabytes, because the allowance is per connection and one connection ran the query.
    why: Per connection would make the arithmetic of max_connections times work_mem a real limit. It is not, in either direction.
  - text: Eight megabytes, but only because both sorts spilled. Two sorts that fitted would have shared one allowance.
    why: Whether a sort fits makes no difference to what it was allowed. Both nodes were allowed four megabytes each before either of them tried.
explain: the allowance is charged per node, and per execution of a node
```

```quiz
id: ms-q2
question: The same query sorted two hundred thousand rows twice, once reporting top-N heapsort with twenty six kilobytes and once reporting quicksort with seventeen megabytes. What was different?
options:
  - text: The first one had a limit, so the executor kept only the rows that could still be in the answer.
    correct: true
  - text: The first one had more work_mem, so it could use the cheaper algorithm.
    why: It is the other way round. The heapsort used less memory than was available, and more memory would not have made PostgreSQL choose it.
  - text: The first one read fewer rows from the table.
    why: Both plans show a sequential scan of all two hundred thousand rows. The limit applies above the sort, and the sort still saw everything.
  - text: The first one was sorting a smaller column.
    why: Both sorted the same text column of the same table. The column width sets how much one row costs, not which algorithm is used.
explain: a limit changes the algorithm rather than trimming a finished sort
```

```quiz
id: ms-q3
question: A plan says external merge Disk 9208kB, the log says the temporary file was 8626176 bytes, and pg_stat_database says temp_bytes is 8626176. Which of these is the bug?
options:
  - text: None of them. The plan reports the widest the sort got and the other two report the file as it was closed.
    correct: true
  - text: The plan, which rounds up to whole blocks and therefore overstates.
    why: Block rounding would account for a few kilobytes at most. The difference here is almost eight hundred kilobytes, and it is the merge consuming earlier runs.
  - text: The log, because it reports one file while the sort used several.
    why: It reports one line per file, so several files would give several lines. Here the final tape was one file.
  - text: The counter, which only counts files that were deleted cleanly.
    why: The counter adds a file when it is closed, however the transaction ends. It agreed exactly with the log, which is the point.
explain: three numbers, three questions, and all three were right
```

```quiz
id: ms-q4
question: log_temp_files is set to 10MB and the log has said nothing all day. What do you know?
options:
  - text: That no single temporary file over ten megabytes was written. Smaller spills are invisible.
    correct: true
  - text: That no query has spilled to disk.
    why: That would be true at zero. At ten megabytes a sort writing eight megabytes spills in complete silence, which is the trap.
  - text: That the logging collector is off, since a threshold that high suppresses the setting.
    why: The threshold suppresses lines below it and nothing else. A spill of eleven megabytes would be logged the same as at zero.
  - text: That work_mem is large enough for the workload.
    why: Even at zero the log would only tell you about spills, and plenty of memory problems do not spill. At ten megabytes it is telling you even less.
explain: the setting is a size, so silence means below the size rather than nothing happened
```

```quiz
id: ms-q5
question: A hash join reports Batches 32 and the query is slow. Which change is the most targeted fix?
options:
  - text: Raise hash_mem_multiplier, which raises the allowance for hash tables and leaves every sort at the same work_mem.
    correct: true
  - text: Raise work_mem, which the hash table allowance is derived from.
    why: It works, and it also raises the allowance for every sort in every query on the server, which is exactly what you were trying to avoid.
  - text: Turn off enable_hashjoin so the planner picks a merge join instead.
    why: That trades a join that needs memory for one that needs a sort, which needs memory too. It also applies to every join in the query.
  - text: Add an index on the join column so the hash table is not needed.
    why: A hash join does not use an index on the join column, and the planner chose a hash join over the nested loop an index would serve. The index would change the plan rather than the batching.
explain: the multiplier exists so hash tables can be raised without touching sorts
```

```quiz
id: ms-q6
question: You raise effective_cache_size from 4GB to 16GB on a server with eight gigabytes of RAM. What happens to the memory the server uses?
options:
  - text: Nothing at all. The setting allocates no memory and only changes what the planner assumes about repeated reads.
    correct: true
  - text: The buffer cache grows to sixteen gigabytes at the next restart, and the server will not start.
    why: That would be shared_buffers. This parameter is in the planner cost constants category and is never allocated.
  - text: Each connection may now cache more, so memory use grows with the number of connections.
    why: There is no per connection cache of this kind. Connections read through the shared buffer cache, whose size is a different setting.
  - text: Nothing immediately, but the server will start using more memory for sorts because the planner expects more to be cached.
    why: Sort memory comes from work_mem alone. The planner's cache assumption changes which plan is chosen, not what a sort is allowed.
explain: a cost constant with cache in its name, which is why everybody expects it to allocate something
```

```quiz
id: ms-q7
question: An index build with max_parallel_maintenance_workers set to 2 wrote two temporary files at a maintenance_work_mem of 64MB, while the same build with workers turned off wrote none. What does that tell you about the allowance?
options:
  - text: Nothing. A parallel build always passes the workers' sorted runs to the leader through files.
    correct: true
  - text: That sixty four megabytes is too small, since the parallel build had to spill.
    why: The serial build at the same sixty four megabytes wrote nothing, which proves the data fitted. The files are how the participants communicate.
  - text: That each worker got a third of the allowance and a third was not enough.
    why: The allowance is indeed divided between participants, but the files would be there even if each had gigabytes. They are the handover, not an overflow.
  - text: That the two files are the two workers running out, and the leader managed without one.
    why: There were two files for two participants, the leader being one of them. Counting files does not count workers that failed.
explain: counting temporary files only measures the allowance when the build is serial
```

```quiz
id: ms-q8
question: You set maintenance_work_mem to 1MB and vacuum a table with two hundred thousand dead rows, expecting several index scans. The verbose output says index scans 1. Why?
options:
  - text: Because version seventeen stores the dead item identifiers in a compressed radix tree, so far more of them fit in a megabyte than the old arithmetic assumed.
    correct: true
  - text: Because the table has only one index, and the count is the number of indexes scanned.
    why: It counts passes over the indexes, not indexes. A single index scanned three times would report three.
  - text: Because a vacuum ignores maintenance_work_mem and uses autovacuum_work_mem instead.
    why: That setting is minus one, which means follow maintenance_work_mem, and it applies to autovacuum rather than to a vacuum you typed.
  - text: Because two hundred thousand dead rows is too few to fill any buffer, at any setting.
    why: Under the old flat array two hundred thousand identifiers at six bytes each would have needed more than a megabyte and forced a second pass. The storage changed, not the row count.
explain: the old six bytes per dead row arithmetic is obsolete, and the advice built on it with it
```

```quiz
id: ms-q9
question: A session creates a temporary table, inserts ten thousand rows, and then sets temp_buffers. What happens, and where are the table's pages?
options:
  - text: The set is refused with exit status one, and the pages are in the session's own local buffers where pg_buffercache cannot see them.
    correct: true
  - text: The set succeeds and takes effect for the next temporary table, and the pages are in the shared buffer cache like any other table.
    why: Both halves are wrong. The parameter cannot be changed once a temporary table has been accessed, and temporary tables never go through the shared cache.
  - text: The set is refused because temp_buffers needs superuser rights, and the pages are in local buffers.
    why: The context is user, so rights are not the problem. The error says the parameter cannot be changed after any temporary tables have been accessed.
  - text: The set succeeds, the local pool is resized, and pg_buffercache shows the pages under a null relfilenode.
    why: The pool is allocated once and never resized, and a local buffer has no row in pg_buffercache at all rather than a row with nulls.
explain: allocated on first use, never resized, and invisible from outside the session
```

```task
id: ms-sort
title: "Three sort methods and one allowance each"
goal: |
  Make a cluster of your own on port 5511 with two tables of two hundred thousand rows, then make the same sort behave three different ways and read the evidence out of the plan and the catalogue. Write four files.

  1. `methods.txt` -- three lines, the sort method reported for the query with a limit, for the full sort with a large allowance, and for the full sort with a small one, in that order and without the memory or disk figure.
  2. `spill.txt` -- one line with two fields, the number of temporary files and the number of bytes `pg_stat_database` counted for one spilling sort after the statistics were reset.
  3. `persort.txt` -- one number, how many sort nodes of a plan with two sorts in it spilled to disk when the allowance was one megabyte.
  4. `hash.txt` -- one line with two fields, the batch count a hash join reported at the default multiplier and at a multiplier of sixteen, both with a tiny allowance.
folder: /home/learner/lab/ms-lab/sort
setup: |
  mkdir -p /home/learner/lab/ms-lab/sort
  rm -f /home/learner/lab/ms-lab/sort/methods.txt /home/learner/lab/ms-lab/sort/spill.txt /home/learner/lab/ms-lab/sort/persort.txt /home/learner/lab/ms-lab/sort/hash.txt
hints:
  - 'Turn parallelism off for every plan with set max_parallel_workers_per_gather = 0, or the numbers are a share of the work each.'
  - 'Use explain (analyze, costs off, timing off, summary off, buffers off) so the plan has nothing in it that changes between runs.'
  - 'The method is the text after Sort Method and before the two spaces in front of Memory or Disk.'
  - 'A hash join needs enable_mergejoin and enable_nestloop turned off before the planner will choose it with an allowance that small.'
checks:
  - name: the three sort methods in order
    run: cd /home/learner/lab/ms-lab/sort && test -s methods.txt && cat methods.txt
    expect: |
      top-N heapsort
      quicksort
      external merge
  - name: one file and its size from the catalogue
    run: cd /home/learner/lab/ms-lab/sort && test -s spill.txt && cat spill.txt
    expect: |
      1 8626176
  - name: both sorts of the plan spilled
    run: cd /home/learner/lab/ms-lab/sort && test -s persort.txt && cat persort.txt
    expect: |
      2
  - name: the multiplier halved the batches
    run: cd /home/learner/lab/ms-lab/sort && test -s hash.txt && cat hash.txt
    expect: |
      32 16
solution: |
  cd /home/learner/lab/ms-lab/sort
  rm -f methods.txt spill.txt persort.txt hash.txt
  if [ -f c/postmaster.pid ]; then pg_ctl -D c -m immediate stop > /dev/null; fi
  rm -rf c c.log
  initdb -D c -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D c -l c.log -o "-p 5511 -k /home/learner/lab/ms-lab/sort" start > /dev/null
  export PGHOST=/home/learner/lab/ms-lab/sort PGPORT=5511 PGDATABASE=postgres
  psql -q -c "create table s (a int, b text) with (autovacuum_enabled = off)"
  psql -q -c "insert into s select g, md5(g::text) from generate_series(1, 200000) g"
  psql -q -c "create table t2 (a int, c text) with (autovacuum_enabled = off)"
  psql -q -c "insert into t2 select g, md5((g + 1)::text) from generate_series(1, 200000) g"
  psql -q -c "vacuum (analyze) s" -c "vacuum (analyze) t2"
  P="explain (analyze, costs off, timing off, summary off, buffers off)"
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "$P select a, b from s order by b limit 10" | sed -n 's/.*Sort Method: //p' | sed 's/  Memory.*//; s/  Disk.*//' > methods.txt
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '64MB'" -c "$P select a, b from s order by b" | sed -n 's/.*Sort Method: //p' | sed 's/  Memory.*//; s/  Disk.*//' >> methods.txt
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '1MB'" -c "$P select a, b from s order by b" | sed -n 's/.*Sort Method: //p' | sed 's/  Memory.*//; s/  Disk.*//' >> methods.txt
  psql -tAq -c "select pg_stat_reset()" > /dev/null
  psql -q -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '1MB'" -c "select count(*) from (select a, b from s order by b) x" > /dev/null
  psql -tAq -c "select temp_files || ' ' || temp_bytes from pg_stat_database where datname = current_database()" > spill.txt
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '1MB'" -c "$P select * from (select a, b from s order by b) x union all select * from (select a, c from t2 order by c) y" | grep -c "external merge" > persort.txt
  H1=$(psql -tAq -c "set enable_mergejoin = off" -c "set enable_nestloop = off" -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '64kB'" -c "$P select count(*) from s join t2 using (a)" | sed -n 's/.*Batches: \([0-9]*\).*/\1/p')
  H2=$(psql -tAq -c "set enable_mergejoin = off" -c "set enable_nestloop = off" -c "set max_parallel_workers_per_gather = 0" -c "set work_mem = '64kB'" -c "set hash_mem_multiplier = 16" -c "$P select count(*) from s join t2 using (a)" | sed -n 's/.*Batches: \([0-9]*\).*/\1/p')
  echo "$H1 $H2" > hash.txt
  pg_ctl -D c -m fast stop > /dev/null
```

```task
id: ms-build
title: "What the maintenance allowance does and what it no longer does"
goal: |
  On a cluster of your own on port 5512 with log_temp_files turned on, build the same index four times and vacuum a table once, and record what each one wrote. Write four files.

  1. `serial.txt` -- one line with two fields, how many temporary files were logged for a build at one megabyte and at sixty four megabytes, both with parallel maintenance workers turned off.
  2. `size.txt` -- one number, the size in bytes of the file the one megabyte serial build wrote.
  3. `parallel.txt` -- one line with two fields, how many temporary files were logged for the same two builds with two parallel maintenance workers allowed.
  4. `vac.txt` -- one number, the index scan count a verbose vacuum reports for a table with two hundred thousand dead rows and a maintenance allowance of one megabyte.
folder: /home/learner/lab/ms-lab/build
setup: |
  mkdir -p /home/learner/lab/ms-lab/build
  rm -f /home/learner/lab/ms-lab/build/serial.txt /home/learner/lab/ms-lab/build/size.txt /home/learner/lab/ms-lab/build/parallel.txt /home/learner/lab/ms-lab/build/vac.txt
hints:
  - 'Put log_temp_files = 0 in postgresql.conf before starting the cluster, and start it with pg_ctl -l so the log is a file you can count lines in.'
  - 'Count the log lines before each build and read only the new ones, because the builds are otherwise identical in the log.'
  - 'Drop the index between builds, since create index on an existing name fails and leaves you measuring nothing.'
  - 'The vacuum line to read is the one that says finished vacuuming, and the number after index scans is at the end of it.'
checks:
  - name: the serial builds, one spilling and one not
    run: cd /home/learner/lab/ms-lab/build && test -s serial.txt && cat serial.txt
    expect: |
      1 0
  - name: the size of the file the small build wrote
    run: cd /home/learner/lab/ms-lab/build && test -s size.txt && cat size.txt
    expect: |
      10452992
  - name: the parallel build writes even when the allowance is plenty
    run: cd /home/learner/lab/ms-lab/build && test -s parallel.txt && cat parallel.txt
    expect: |
      1 2
  - name: two hundred thousand dead rows in one index pass
    run: cd /home/learner/lab/ms-lab/build && test -s vac.txt && cat vac.txt
    expect: |
      1
solution: |
  cd /home/learner/lab/ms-lab/build
  rm -f serial.txt size.txt parallel.txt vac.txt
  if [ -f c/postmaster.pid ]; then pg_ctl -D c -m immediate stop > /dev/null; fi
  rm -rf c c.log
  initdb -D c -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf 'log_temp_files = 0\n' >> c/postgresql.conf
  pg_ctl -D c -l c.log -o "-p 5512 -k /home/learner/lab/ms-lab/build" start > /dev/null
  export PGHOST=/home/learner/lab/ms-lab/build PGPORT=5512 PGDATABASE=postgres
  psql -q -c "create table s (a int, b text) with (autovacuum_enabled = off)"
  psql -q -c "insert into s select g, md5(g::text) from generate_series(1, 200000) g"
  psql -q -c "vacuum (analyze) s"
  N=$(wc -l < c.log)
  psql -q -c "set max_parallel_maintenance_workers = 0" -c "set maintenance_work_mem = '1MB'" -c "create index s_b on s (b)"
  sleep 1
  A=$(tail -n +$((N + 1)) c.log | grep -c "temporary file")
  tail -n +$((N + 1)) c.log | sed -n 's/.*temporary file.*size //p' > size.txt
  psql -q -c "drop index s_b"
  N=$(wc -l < c.log)
  psql -q -c "set max_parallel_maintenance_workers = 0" -c "set maintenance_work_mem = '64MB'" -c "create index s_b on s (b)"
  sleep 1
  Z=$(tail -n +$((N + 1)) c.log | grep -c "temporary file")
  echo "$A $Z" > serial.txt
  psql -q -c "drop index s_b"
  N=$(wc -l < c.log)
  psql -q -c "set max_parallel_maintenance_workers = 2" -c "set maintenance_work_mem = '1MB'" -c "create index s_b on s (b)"
  sleep 1
  A=$(tail -n +$((N + 1)) c.log | grep -c "temporary file")
  psql -q -c "drop index s_b"
  N=$(wc -l < c.log)
  psql -q -c "set max_parallel_maintenance_workers = 2" -c "set maintenance_work_mem = '64MB'" -c "create index s_b on s (b)"
  sleep 1
  Z=$(tail -n +$((N + 1)) c.log | grep -c "temporary file")
  echo "$A $Z" > parallel.txt
  psql -q -c "drop index s_b"
  psql -q -c "create table v (a int, b text) with (autovacuum_enabled = off)"
  psql -q -c "insert into v select g, md5(g::text) from generate_series(1, 400000) g"
  psql -q -c "create index v_a on v (a)"
  psql -q -c "delete from v where a % 2 = 0"
  psql -c "set maintenance_work_mem = '1MB'" -c "vacuum (verbose) v" 2>&1 | sed -n 's/.*finished vacuuming "postgres.public.v": index scans: //p' > vac.txt
  pg_ctl -D c -m fast stop > /dev/null
```

```task
id: ms-pool
title: "The pool everybody shares and the one nobody else can see"
goal: |
  On a cluster of your own on port 5513, look inside the buffer cache with pg_buffercache, take one table out of it and put it back, and then prove that a temporary table is not in there at all. Write four files.

  1. `pool.txt` -- one line with two fields, how many buffers the cache has and the value of shared_buffers.
  2. `cache.txt` -- one line with two fields, how many buffers the table occupies immediately after being evicted and after being read once.
  3. `forks.txt` -- one number, how many distinct forks of that table are in the cache after an evict followed by a plain vacuum.
  4. `temp.txt` -- one line with two fields, how many buffers a temporary table of the same two hundred thousand rows occupies in the cache, and the exit status of setting temp_buffers in a session that has already used one.
folder: /home/learner/lab/ms-lab/pool
setup: |
  mkdir -p /home/learner/lab/ms-lab/pool
  rm -f /home/learner/lab/ms-lab/pool/pool.txt /home/learner/lab/ms-lab/pool/cache.txt /home/learner/lab/ms-lab/pool/forks.txt /home/learner/lab/ms-lab/pool/temp.txt
hints:
  - 'pg_buffercache has to be created in the database before the view exists, and it is one of the modules that ship with the server.'
  - 'Join pg_buffercache to pg_class on pg_relation_filenode of the class oid, which is the only way to turn a file number back into a name.'
  - 'A sequential scan reads the table and not its maps, so to see three forks in the cache something has to read the free space map and the visibility map.'
  - 'The temporary table has to be created and counted inside one psql invocation, because it is gone when that connection closes.'
checks:
  - name: the cache size two ways
    run: cd /home/learner/lab/ms-lab/pool && test -s pool.txt && cat pool.txt
    expect: |
      16384 128MB
  - name: evicted and read back
    run: cd /home/learner/lab/ms-lab/pool && test -s cache.txt && cat cache.txt
    expect: |
      0 1667
  - name: the table and both of its maps
    run: cd /home/learner/lab/ms-lab/pool && test -s forks.txt && cat forks.txt
    expect: |
      3
  - name: a temporary table is invisible and the setting is refused
    run: cd /home/learner/lab/ms-lab/pool && test -s temp.txt && cat temp.txt
    expect: |
      0 1
solution: |
  cd /home/learner/lab/ms-lab/pool
  rm -f pool.txt cache.txt forks.txt temp.txt
  if [ -f c/postmaster.pid ]; then pg_ctl -D c -m immediate stop > /dev/null; fi
  rm -rf c c.log
  initdb -D c -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D c -l c.log -o "-p 5513 -k /home/learner/lab/ms-lab/pool" start > /dev/null
  export PGHOST=/home/learner/lab/ms-lab/pool PGPORT=5513 PGDATABASE=postgres
  psql -q -c "create extension pg_buffercache"
  psql -q -c "create table s (a int, b text) with (autovacuum_enabled = off)"
  psql -q -c "insert into s select g, md5(g::text) from generate_series(1, 200000) g"
  psql -q -c "vacuum (analyze) s"
  psql -tAq -c "select count(*) || ' ' || current_setting('shared_buffers') from pg_buffercache" > pool.txt
  Q="select count(*) from pg_buffercache b join pg_class c on b.relfilenode = pg_relation_filenode(c.oid) where c.relname = 's'"
  psql -tAq -c "select pg_buffercache_evict_relation('s'::regclass)" > /dev/null
  A=$(psql -tAq -c "$Q")
  psql -tAq -c "select count(*) from s" > /dev/null
  Z=$(psql -tAq -c "$Q")
  echo "$A $Z" > cache.txt
  psql -q -c "vacuum s"
  psql -tAq -c "select count(distinct b.relforknumber) from pg_buffercache b join pg_class c on b.relfilenode = pg_relation_filenode(c.oid) where c.relname = 's'" > forks.txt
  A=$(psql -tAq -c "create temp table tt as select a, b from s" -c "select count(*) from pg_buffercache b join pg_class c on b.relfilenode = pg_relation_filenode(c.oid) where c.relname = 'tt'" | tail -1)
  psql -c "create temp table tt (a int)" -c "insert into tt select generate_series(1, 10000)" -c "set temp_buffers = '16MB'" > /dev/null 2>&1
  echo "$A $?" > temp.txt
  pg_ctl -D c -m fast stop > /dev/null
```
