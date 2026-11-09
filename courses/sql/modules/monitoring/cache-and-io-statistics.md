---
id: cache-and-io-statistics
title: "Cache and I/O statistics"
summary: "The block counters: what a read really means, why a big table never warms up, and why the famous hit ratio is the least useful number in the module."
minutes: 55
objectives:
  - "Read the block counters in `pg_statio_user_tables` and `pg_stat_io` and say which number counts blocks and which counts operations."
  - "Show that a scan of a table larger than the cache leaves almost nothing behind, and explain the ring that does it."
  - "Compute the cache hit ratio, and give three reasons not to page anybody about it."
  - "Use `pg_buffercache` to say what is in the cache right now and what is dirty."
  - "Say what MySQL and SQLite count instead, and which of their tables work with the instrumentation off."
---

The previous lesson counted scans and rows. This one counts pages, and the only question it answers is where each page came from.

Every number here is a count of eight kilobyte blocks, which is the unit [[physical-storage]] measures everything in, sorted into two buckets. A block the server found in its own cache is a hit. A block it had to ask the operating system for is a read. That is the whole vocabulary, and the first thing to get straight is that a read is not a disk. It means the block was not in shared buffers. It may still have come from memory, and on this machine it almost always does.

## The views

Thirteen views carry block counters.

```console runnable
$ psql -c "select c.relname from pg_class c where c.relkind = 'v' and (c.relname like 'pg#_statio#_%' escape '#' or c.relname in ('pg_stat_io', 'pg_stat_database', 'pg_stat_bgwriter', 'pg_stat_checkpointer')) order by 1"
         relname          
--------------------------
 pg_stat_bgwriter
 pg_stat_checkpointer
 pg_stat_database
 pg_stat_io
 pg_statio_all_indexes
 pg_statio_all_sequences
 pg_statio_all_tables
 pg_statio_sys_indexes
 pg_statio_sys_sequences
 pg_statio_sys_tables
 pg_statio_user_indexes
 pg_statio_user_sequences
 pg_statio_user_tables
(13 rows)
```

Nine of them are the `pg_statio` family, which is the same three scopes as the previous lesson, times tables and indexes and sequences. The other four are server wide: `pg_stat_io` is new enough that most advice on the internet predates it, `pg_stat_database` has the counters the famous hit ratio query reads, and the last two belong to the two processes that write blocks out.

They are not the same width.

```console runnable
$ psql -c "select table_name, count(*) as columns from information_schema.columns where table_schema = 'pg_catalog' and table_name in ('pg_statio_user_tables', 'pg_statio_user_indexes', 'pg_statio_user_sequences', 'pg_stat_io', 'pg_stat_database', 'pg_stat_bgwriter', 'pg_stat_checkpointer') group by 1 order by 1"
        table_name        | columns 
--------------------------+---------
 pg_stat_bgwriter         |       4
 pg_stat_checkpointer     |      11
 pg_stat_database         |      30
 pg_stat_io               |      20
 pg_statio_user_indexes   |       7
 pg_statio_user_sequences |       5
 pg_statio_user_tables    |      11
(7 rows)
```

Eleven columns for a table, seven for an index, five for a sequence, and twenty for `pg_stat_io`. The index view is the one to look at first, because it is the smallest view in the whole module.

```console runnable
$ psql -c "select ordinal_position, column_name from information_schema.columns where table_name = 'pg_statio_user_indexes' order by 1"
 ordinal_position |  column_name  
------------------+---------------
                1 | relid
                2 | indexrelid
                3 | schemaname
                4 | relname
                5 | indexrelname
                6 | idx_blks_read
                7 | idx_blks_hit
(7 rows)
```

Five columns of identity and two counters. That is everything the server records about an index's blocks: how many were read and how many were hits. There is no column for which statement did the reading and no column for when.

`pg_stat_io` is the opposite.

```console runnable
$ psql -c "select ordinal_position, column_name, data_type from information_schema.columns where table_name = 'pg_stat_io' order by 1"
 ordinal_position |  column_name   |        data_type         
------------------+----------------+--------------------------
                1 | backend_type   | text
                2 | object         | text
                3 | context        | text
                4 | reads          | bigint
                5 | read_bytes     | numeric
                6 | read_time      | double precision
                7 | writes         | bigint
                8 | write_bytes    | numeric
                9 | write_time     | double precision
               10 | writebacks     | bigint
               11 | writeback_time | double precision
               12 | extends        | bigint
               13 | extend_bytes   | numeric
               14 | extend_time    | double precision
               15 | hits           | bigint
               16 | evictions      | bigint
               17 | reuses         | bigint
               18 | fsyncs         | bigint
               19 | fsync_time     | double precision
               20 | stats_reset    | timestamp with time zone
(20 rows)
```

The first three columns are not counters at all. They are the dimensions the rows are cut by, and every row is one combination of them. After that the counters come in groups of three: a count of operations, the bytes those operations moved, and the time they took. Reads, writes and extends each get that treatment. Then there are the five single counters, of which `hits` and `evictions` and `reuses` are the three this lesson is about, and `stats_reset` at the end.

Note that the `_bytes` columns are `numeric` rather than `bigint`, because a busy server moves more bytes than a `bigint` can hold, and that all three `_time` columns are `double precision` and sit at zero unless somebody turns timing on, which is two sections from here.

The three dimensions do not multiply out.

```console runnable
$ psql -c "select count(*) as rows, count(distinct backend_type) as backend_types, count(distinct object) as objects, count(distinct context) as contexts from pg_stat_io"
 rows | backend_types | objects | contexts 
------+---------------+---------+----------
   79 |            14 |       3 |        5
(1 row)
```

Seventy-nine rows, not fourteen times three times five. Only the combinations that can happen exist.

```console runnable
$ psql -c "select object, context, count(*) as rows from pg_stat_io group by 1, 2 order by 1, 2"
    object     |  context  | rows 
---------------+-----------+------
 relation      | bulkread  |    9
 relation      | bulkwrite |    7
 relation      | init      |   11
 relation      | normal    |   11
 relation      | vacuum    |    8
 temp relation | normal    |    5
 wal           | init      |   14
 wal           | normal    |   14
(8 rows)
```

A relation can be read in any of the five contexts. A temporary relation only ever uses the normal one, because the ring buffers and the vacuum strategy are about shared buffers and a temporary table does not live in them. The WAL object has only two contexts and no `bulkread`, which makes sense once you remember that nothing ever reads the write ahead log in the middle of ordinary work.

The settings that matter here are six.

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name in ('shared_buffers', 'track_io_timing', 'effective_cache_size', 'io_combine_limit', 'io_method', 'io_workers') order by name"
         name         | setting | unit |  context   
----------------------+---------+------+------------
 effective_cache_size | 524288  | 8kB  | user
 io_combine_limit     | 16      | 8kB  | user
 io_method            | worker  |      | postmaster
 io_workers           | 3       |      | sighup
 shared_buffers       | 16384   | 8kB  | postmaster
 track_io_timing      | off     |      | superuser
(6 rows)
```

`shared_buffers` is sixteen thousand three hundred and eighty four blocks, which is one hundred and twenty eight megabytes, and its context is `postmaster`, so changing it costs a restart. `track_io_timing` is off and is a superuser setting. `effective_cache_size` is four gigabytes and is the one setting in this list that does not change any of these numbers at all, which is the subject of a later section. The last three are about how the reads are done rather than how they are counted, and `io_combine_limit` is going to explain a number that otherwise looks wrong.

## A table that does not fit

The measurement that makes everything else in the lesson make sense needs a table bigger than a useful fraction of the cache.

```console runnable
$ psql -c "select pg_size_pretty(pg_relation_size('ca_a')) as size, pg_relation_size('ca_a') / 8192 as pages, (select setting::int / 128 from pg_settings where name = 'shared_buffers') as shared_buffers_mb"
 size  | pages | shared_buffers_mb 
-------+-------+-------------------
 48 MB |  6123 |               128
(1 row)
```

Forty eight megabytes against one hundred and twenty eight, so the table is about three eighths of shared buffers. It will fit, and that turns out not to be the point.

It is in the cache now, because the setup put it there.

```console runnable
$ psql -c "select count(*) as pages_cached from pg_buffercache where relfilenode = pg_relation_filenode('ca_a')"
 pages_cached 
--------------
         6128
(1 row)
```

Six thousand one hundred and twenty eight pages, against six thousand one hundred and twenty three in the table. The extra five are the free space map and the visibility map, which are separate forks of the same relation file and share its `relfilenode`, so a count that filters on `relfilenode` alone counts them too.

Throw them all out.

```console runnable
$ psql -c "select * from pg_buffercache_evict_relation('ca_a')"
 buffers_evicted | buffers_flushed | buffers_skipped 
-----------------+-----------------+-----------------
            6128 |               0 |               0
(1 row)
```

That function is new in version eighteen and it is the reason this lesson can be written at all. `buffers_evicted` is how many it took, `buffers_flushed` is how many of those were dirty and had to be written before they could go, and `buffers_skipped` is how many it could not take because somebody had them pinned. All six thousand one hundred and twenty eight went, none of them were dirty, and nothing was in use.

```console runnable
$ psql -c "select count(*) as pages_cached from pg_buffercache where relfilenode = pg_relation_filenode('ca_a')"
 pages_cached 
--------------
            0
(1 row)
```

An empty cache for this table, which is a thing you can only arrange on purpose.

```console runnable
$ psql -c "select count(pg_stat_reset_single_table_counters(c.oid)) as relations_reset from pg_class c where c.relname like 'ca#_%' escape '#' and c.relkind in ('r', 'i')"
 relations_reset 
-----------------
               5
(1 row)
```

Five relations reset: the table, its two indexes, the small table and its index. Now the counters start from nothing.

The scan below has parallelism turned off, because a parallel scan divides the pages among its workers and [[parallel-query-and-jit]] is where that arithmetic belongs.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "select sum(length(note)) as total from ca_a"
SET
  total   
----------
 36000000
(1 row)
```

```console runnable
$ psql -c "select heap_blks_read, heap_blks_hit from pg_statio_user_tables where relname = 'ca_a'"
 heap_blks_read | heap_blks_hit 
----------------+---------------
           6123 |             0
(1 row)
```

Six thousand one hundred and twenty three reads and not one hit. The scan asked for every page of the table and found none of them, which is exactly what should happen after an eviction, and it is also the one case where `heap_blks_read` is easy to interpret: it is the number of pages in the table.

Here is the part that surprises people.

```console runnable
$ psql -c "select count(*) as pages_cached from pg_buffercache where relfilenode = pg_relation_filenode('ca_a')"
 pages_cached 
--------------
           94
(1 row)
```

Ninety four. The scan read six thousand one hundred and twenty three pages and left ninety four of them behind.

That is deliberate. A sequential scan over a table bigger than a quarter of shared_buffers does not get to use the whole cache; it is given a small ring of buffers, two hundred and fifty six kilobytes of them, and it recycles those as it goes. The reason is politeness. Without the ring, one `select sum(...)` over a large table would evict everything else on the server to cache data that nobody is going to read again, and every other query would start paying for reads. With the ring, the big scan costs the cache almost nothing. The ninety four pages are the last contents of the ring plus the read ahead that was in flight when the scan finished.

The consequence is the thing to remember.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "select sum(length(note)) as total from ca_a"
SET
  total   
----------
 36000000
(1 row)
```

```console runnable
$ psql -c "select heap_blks_read, heap_blks_hit from pg_statio_user_tables where relname = 'ca_a'"
 heap_blks_read | heap_blks_hit 
----------------+---------------
          12152 |            94
(1 row)
```

Twelve thousand one hundred and fifty two reads and ninety four hits. The second scan read six thousand and twenty nine pages again and hit only the ninety four the first one happened to leave. Running the query twice did not warm the table up, and running it a hundred times would not either. A table read through the ring never caches, which is one reason a nightly report over a table the size of the ones in [[large-tables]] costs the same every single night.

That is not a rule about the table's size against the cache, though, which is easy to prove.

```console runnable
$ psql -c "select pg_prewarm('ca_a') as pages_prewarmed"
 pages_prewarmed 
-----------------
            6123
(1 row)
```

`pg_prewarm` is from the same contrib package and it reads with the ordinary strategy rather than the ring, so all six thousand one hundred and twenty three pages go in and stay.

```console runnable
$ psql -c "select count(pg_stat_reset_single_table_counters(c.oid)) as relations_reset from pg_class c where c.relname like 'ca#_a%' escape '#' and c.relkind in ('r', 'i')"
 relations_reset 
-----------------
               3
(1 row)
```

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "select sum(length(note)) as total from ca_a"
SET
  total   
----------
 36000000
(1 row)
```

```console runnable
$ psql -c "select heap_blks_read, heap_blks_hit from pg_statio_user_tables where relname = 'ca_a'"
 heap_blks_read | heap_blks_hit 
----------------+---------------
              0 |          6123
(1 row)
```

No reads at all and six thousand one hundred and twenty three hits. The same statement over the same table, and every page was already there.

```console runnable
$ psql -c "select count(*) as pages_cached from pg_buffercache where relfilenode = pg_relation_filenode('ca_a')"
 pages_cached 
--------------
         6123
(1 row)
```

And they are all still there afterwards. The ring is for pages the scan has to read; a page it finds in the cache is a hit and is left alone. So a forty eight megabyte table on a one hundred and twenty eight megabyte cache can be fully cached and read with no I/O at all, and the only reason the earlier scans were not is that nothing had put the pages there except the scans themselves, and a scan through the ring cannot.

## A table that fits

The other table in this lesson is small.

```console runnable
$ psql -c "select pg_size_pretty(pg_relation_size('ca_s')) as size, pg_relation_size('ca_s') / 8192 as pages"
  size   | pages 
---------+-------
 2776 kB |   347
(1 row)
```

Three hundred and forty seven pages, two and three quarter megabytes, well under the quarter of shared_buffers that triggers the ring.

```console runnable
$ psql -c "explain (analyze, buffers, timing off, costs off, summary off) select sum(length(note)) from ca_s" > /dev/null
```

That command threw its output away on purpose. The first execution of a statement the server has never seen also reads catalog rows for the first time since the last vacuum and sets hint bits on them, and that shows up as a `dirtied=1` in the planning line of the next section's output on some runs and not others. Running it once first takes that out of the measurement. It is the kind of thing that makes a benchmark irreproducible if you do not know it is there.

```console runnable
$ psql -c "select * from pg_buffercache_evict_relation('ca_s')"
 buffers_evicted | buffers_flushed | buffers_skipped 
-----------------+-----------------+-----------------
             351 |               0 |               0
(1 row)
```

Three hundred and fifty one again, which is the three hundred and forty seven pages plus the four pages of the other forks.

## What the plan says

The block counters are not only in the views. [[explain-and-the-planner]] has the other half of them, per statement and per node.

```console runnable
$ psql -c "explain (analyze, buffers, timing off, costs off, summary off) select sum(length(note)) from ca_s"
                      QUERY PLAN                       
-------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   Buffers: shared read=347
   ->  Seq Scan on ca_s (actual rows=17000.00 loops=1)
         Buffers: shared read=347
 Planning:
   Buffers: shared hit=58
(6 rows)
```

`Buffers: shared read=347` under the sequential scan, and the same number repeated at the aggregate above it, because a node's buffer counts include everything below it. The planning line is separate and says fifty eight hits, which is the catalog lookups the planner did, and that number has nothing to do with the table.

Run the same statement again.

```console runnable
$ psql -c "explain (analyze, buffers, timing off, costs off, summary off) select sum(length(note)) from ca_s"
                      QUERY PLAN                       
-------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   Buffers: shared hit=347
   ->  Seq Scan on ca_s (actual rows=17000.00 loops=1)
         Buffers: shared hit=347
 Planning:
   Buffers: shared hit=58
(6 rows)
```

`shared hit=347`. Same plan, same pages, and the difference between the two runs is one word. This is the clearest reading of the hit and read distinction anywhere in PostgreSQL, and it is per statement, which the views are not.

```console runnable
$ psql -c "select count(*) as pages_cached from pg_buffercache where relfilenode = pg_relation_filenode('ca_s')"
 pages_cached 
--------------
          347
(1 row)
```

All three hundred and forty seven pages are in the cache now, and they will stay, because no ring was involved.

## Timing the reads

So far every number has been a count. The time those reads took is a separate setting.

```console runnable
$ psql -c "select name, setting, context, short_desc from pg_settings where name = 'track_io_timing'"
      name       | setting |  context  |                      short_desc                       
-----------------+---------+-----------+-------------------------------------------------------
 track_io_timing | off     | superuser | Collects timing statistics for database I/O activity.
(1 row)
```

Off by default, superuser context, which means a session cannot turn it on for itself unless its role is a superuser, and that it can be turned on server wide without a restart. What it costs is two clock readings per block operation, which on a machine with a fast clock source is small and on a machine without one is not.

```console runnable
$ psql -c "select * from pg_buffercache_evict_relation('ca_s')"
 buffers_evicted | buffers_flushed | buffers_skipped 
-----------------+-----------------+-----------------
             347 |               0 |               0
(1 row)
```

```console runnable
$ psql -c "set track_io_timing = on" -c "explain (analyze, buffers, timing off, costs off, summary off) select sum(length(note)) from ca_s" | sed -E 's#(I/O Timings: shared read=)[0-9.]+#\1T#'
SET
                      QUERY PLAN                       
-------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   Buffers: shared read=347
   I/O Timings: shared read=T
   ->  Seq Scan on ca_s (actual rows=17000.00 loops=1)
         Buffers: shared read=347
         I/O Timings: shared read=T
 Planning:
   Buffers: shared hit=58
(8 rows)
```

Two new lines, one per node, and the number in them has been replaced with a `T` by the `sed` on the end of the command, because it moves by a few hundredths of a millisecond from one run to the next and this page has to be the same every time. What matters is not the value but the ratio. Three hundred and forty seven blocks were read in a fraction of a millisecond, which works out at well under a microsecond per block, and no disk in the world answers in under a microsecond. Those reads came out of the operating system's own page cache, which is memory the server does not control and cannot see.

That is the single most important thing about the word `read` in all of these views. It means the block was not in shared buffers. It does not mean anything about where it was instead.

## pg_stat_io

The views so far count blocks. `pg_stat_io` counts the operations that moved them, which is a different number, and the lesson needs a clean reset to show it.

```console runnable
$ psql -c "select pg_stat_reset_shared('io')"
 pg_stat_reset_shared 
----------------------
 
(1 row)
```

```console runnable
$ psql -c "select * from pg_buffercache_evict_relation('ca_a')"
 buffers_evicted | buffers_flushed | buffers_skipped 
-----------------+-----------------+-----------------
            6123 |               0 |               0
(1 row)
```

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "select sum(length(note)) as total from ca_a"
SET
  total   
----------
 36000000
(1 row)
```

```console runnable
$ psql -c "select context, reads, read_bytes, hits > 0 as some_hits, reuses from pg_stat_io where backend_type = 'client backend' and object = 'relation' and (reads > 0 or hits > 0) order by context"
 context  | reads | read_bytes | some_hits | reuses 
----------+-------+------------+-----------+--------
 bulkread |   386 |   50159616 | f         |   6029
 normal   |     0 |          0 | t         |       
(2 rows)
```

Two rows, one per context. The `bulkread` row is the scan: three hundred and eighty six reads, fifty million bytes, no hits at all, and six thousand and twenty nine reuses, which is the ring recycling a buffer it had already filled. The `normal` row is everything else the statement touched, which is catalog pages, and all of it was hits.

Now look at the first two numbers together.

```console runnable
$ psql -c "select (read_bytes / 8192)::bigint as blocks, reads, round(read_bytes / reads / 1024, 1) as kb_per_read, (select setting::int * 8 from pg_settings where name = 'io_combine_limit') as combine_limit_kb from pg_stat_io where backend_type = 'client backend' and object = 'relation' and context = 'bulkread'"
 blocks | reads | kb_per_read | combine_limit_kb 
--------+-------+-------------+------------------
   6123 |   386 |       126.9 |              128
(1 row)
```

Six thousand one hundred and twenty three blocks, three hundred and eighty six reads, and about one hundred and twenty seven kilobytes per read. The server did not ask for the table one page at a time. It combined up to sixteen consecutive blocks into a single request, which is what `io_combine_limit` is, and one hundred and twenty eight kilobytes is that limit in bytes.

So `pg_stat_io.reads` is a count of I/O operations and `heap_blks_read` is a count of blocks, and on a sequential scan they differ by a factor of about sixteen. A dashboard that compares the two without knowing this reports a server whose numbers do not add up. If you want blocks out of `pg_stat_io`, divide `read_bytes` by the block size, which is what the first column of that query does.

The other two objects are easy to see in passing.

```console runnable
$ psql -c "create temp table ca_t as select * from ca_s" -c "select pg_stat_force_next_flush()" -c "select object, context, reads, writes, extends, hits from pg_stat_io where backend_type = 'client backend' and object in ('temp relation', 'wal') and (extends > 0 or writes > 0) order by 1, 2"
SELECT 17000
 pg_stat_force_next_flush 
--------------------------
 
(1 row)

    object     | context | reads | writes | extends | hits 
---------------+---------+-------+--------+---------+------
 temp relation | normal  |     0 |      0 |      12 |  335
 wal           | normal  |     0 |      1 |         |     
(2 rows)
```

A temporary table's blocks are counted under `temp relation`, where `hits` means local buffers rather than shared ones, and `extends` is how many times the file grew. Twelve extends for a seventeen thousand row copy, because an extend takes several blocks at a time as well. The `wal` row is one write, which is the commit record, and WAL is why this object exists: it is the only part of the server's I/O that every single write passes through.

One more shape worth knowing before leaving this view.

```console runnable
$ psql -c "select backend_type, count(*) as rows from pg_stat_io group by 1 order by 1"
    backend_type     | rows 
---------------------+------
 autovacuum launcher |    5
 autovacuum worker   |    6
 background worker   |    8
 background writer   |    4
 checkpointer        |    4
 client backend      |    8
 io worker           |    8
 slotsync worker     |    8
 standalone backend  |    7
 startup             |    7
 walreceiver         |    2
 walsender           |    8
 walsummarizer       |    2
 walwriter           |    2
(14 rows)
```

Fourteen backend types, each with its own small set of rows. Most of them are processes that will never do anything on this machine, like `walreceiver` and `walsummarizer`, and they are in the view with zeroes anyway. The row count differs per backend type because each type can only do some of the combinations; a `checkpointer` has four rows because there are only four things a checkpointer does with blocks.

## What is in the cache right now

Everything above is a counter. `pg_buffercache`, from [[the-supplied-modules]], is the other kind of view entirely: it is a snapshot of the cache itself, one row per buffer.

```console runnable
$ psql -c "select ordinal_position, column_name from information_schema.columns where table_name = 'pg_buffercache' order by 1"
 ordinal_position |   column_name    
------------------+------------------
                1 | bufferid
                2 | relfilenode
                3 | reltablespace
                4 | reldatabase
                5 | relforknumber
                6 | relblocknumber
                7 | isdirty
                8 | usagecount
                9 | pinning_backends
(9 rows)
```

Nine columns, and the three that matter are `relfilenode`, which says which relation the page belongs to, `isdirty`, which says whether it has been changed since it was read, and `usagecount`, which is the number the clock sweep uses to decide what to throw out next.

```console runnable
$ psql -c "select (select count(*) from pg_buffercache) = (select setting::int from pg_settings where name = 'shared_buffers') as every_buffer_listed, (select buffers_used + buffers_unused from pg_buffercache_summary()) as total_buffers"
 every_buffer_listed | total_buffers 
---------------------+---------------
 t                   |         16384
(1 row)
```

Sixteen thousand three hundred and eighty four rows, one per buffer, which is `shared_buffers` exactly. Reading this view means walking the whole buffer descriptor array, so it is not free and it is not something to put on a dashboard that runs every ten seconds.

```console runnable
$ psql -c "select usage_count from pg_buffercache_usage_counts() order by usage_count"
 usage_count 
-------------
           0
           1
           2
           3
           4
           5
(6 rows)
```

The summary function groups the same thing by usage count, and the six values are the whole range: zero for a buffer nobody has touched since it was filled, up to five, which is the cap. A buffer at five has been used five times without the sweep reaching it, and the sweep decrements rather than evicting when it finds one, so a cache full of fives is a cache under pressure.

The question people actually want this view for is where the cache went.

```console runnable
$ psql -c "select c.relname, count(*) as pages from pg_buffercache b join pg_class c on c.relfilenode = b.relfilenode where c.relname like 'ca#_%' escape '#' group by 1 order by 1"
   relname   | pages 
-------------+-------
 ca_a        |    94
 ca_a_amount |   254
 ca_a_pkey   |   825
 ca_s        |   347
 ca_s_pkey   |    49
(5 rows)
```

And there is the answer for this lesson's tables. The big table has the ninety four pages the ring left. Its primary key has eight hundred and twenty five and its other index two hundred and fifty four, because the setup prewarmed those and nothing has evicted them since. The small table has all of its three hundred and forty seven. So the indexes of the large table are taking more than ten times the cache the table itself is, and on a real server that is both completely normal and the first thing worth looking at when the cache is full.

The dirty flag is worth one measurement of its own.

```console runnable
$ psql -c "update ca_a set amount = amount + 1 where id <= 50"
UPDATE 50
```

```console runnable
$ psql -c "select count(*) filter (where b.isdirty) as dirty_pages, count(*) as pages from pg_buffercache b join pg_class c on c.relfilenode = b.relfilenode where c.relname = 'ca_a' and b.relforknumber = 0"
 dirty_pages | pages 
-------------+-------
           4 |    97
(1 row)
```

Fifty updated rows dirtied four pages: the ones holding the old versions that [[mvcc-and-vacuum]] is about, and the one at the end of the table where the new versions went, because this table was built with no free space on any page.

```console runnable
$ psql -c "select * from pg_buffercache_evict_relation('ca_a')"
 buffers_evicted | buffers_flushed | buffers_skipped 
-----------------+-----------------+-----------------
             101 |               8 |               0
(1 row)
```

One hundred and one buffers taken and eight of them written on the way out. The eight is the four dirty heap pages plus four more in the free space map and the visibility map, which the update also changed. That is what `buffers_flushed` is for, and it is the one case where evicting a page costs a write.

```console runnable
$ psql -c "select p.proname, pg_get_function_arguments(p.oid) as arguments from pg_proc p where p.proname like 'pg#_buffercache#_evict%' escape '#' order by 1"
            proname            |                                            arguments                                            
-------------------------------+-------------------------------------------------------------------------------------------------
 pg_buffercache_evict          | integer, OUT buffer_evicted boolean, OUT buffer_flushed boolean
 pg_buffercache_evict_all      | OUT buffers_evicted integer, OUT buffers_flushed integer, OUT buffers_skipped integer
 pg_buffercache_evict_relation | regclass, OUT buffers_evicted integer, OUT buffers_flushed integer, OUT buffers_skipped integer
(3 rows)
```

Three eviction functions, and the shapes are worth noting. One takes a buffer id and returns two booleans, which is the one to use when you have read `pg_buffercache` and want a specific page gone. One takes a `regclass` and is what this lesson has been using. The last takes nothing and empties the entire cache, which is a thing you do on a machine you own and nowhere else.

## The hit ratio

This is the query everybody knows, and the reason it is this late in the lesson is that it is the least useful number in it.

```console runnable
$ psql -c "select pg_stat_reset()"
 pg_stat_reset 
---------------
 
(1 row)
```

```console runnable
$ psql -c "select * from pg_buffercache_evict_relation('ca_s')"
 buffers_evicted | buffers_flushed | buffers_skipped 
-----------------+-----------------+-----------------
             347 |               0 |               0
(1 row)
```

```console runnable
$ psql -c "select sum(length(note)) as total from ca_s" -c "select sum(length(note)) as total from ca_s"
  total  
---------
 2040000
(1 row)

  total  
---------
 2040000
(1 row)
```

One cold scan and one warm one, over a table whose size we know exactly.

```console runnable
$ psql -c "select blks_read, blks_hit > blks_read as more_hits_than_reads, round(100.0 * blks_hit / (blks_hit + blks_read), -1) as hit_percent_nearest_ten from pg_stat_database where datname = current_database()"
 blks_read | more_hits_than_reads | hit_percent_nearest_ten 
-----------+----------------------+-------------------------
       347 | t                    |                      70
(1 row)
```

Three hundred and forty seven blocks read, more hits than reads, and a ratio of about seventy per cent. The percentage is rounded to the nearest ten on purpose: the exact figure moves by a tenth of a point between runs, because `psql` itself reads a few catalog pages and the number of those is not stable, and a lesson whose output has to be identical every time cannot print it.

Now run the same query three more times and look again.

```console runnable
$ psql -q -c "select sum(length(note)) from ca_s" -c "select sum(length(note)) from ca_s" -c "select sum(length(note)) from ca_s" > /dev/null
```

```console runnable
$ psql -c "select blks_read, blks_hit > blks_read as more_hits_than_reads, round(100.0 * blks_hit / (blks_hit + blks_read), -1) as hit_percent_nearest_ten from pg_stat_database where datname = current_database()"
 blks_read | more_hits_than_reads | hit_percent_nearest_ten 
-----------+----------------------+-------------------------
       347 | t                    |                      90
(1 row)
```

Ninety per cent. Nothing about the server changed. No setting was touched, no memory was added, no index was created. The ratio went from seventy to ninety because the denominator kept growing while the numerator stopped. That is the whole problem with it: it is a cumulative average over everything that has happened since the counters were reset, and the longer a server runs, the closer to one hundred it gets no matter how badly it is behaving.

The per table version is the same arithmetic on better numbers.

```console runnable
$ psql -c "select relname, heap_blks_read, heap_blks_hit, round(100.0 * heap_blks_hit / nullif(heap_blks_hit + heap_blks_read, 0), 2) as hit_percent from pg_statio_user_tables where relname like 'ca#_%' escape '#' order by 1"
 relname | heap_blks_read | heap_blks_hit | hit_percent 
---------+----------------+---------------+-------------
 ca_a    |              0 |             0 |            
 ca_s    |            347 |          1388 |       80.00
(2 rows)
```

Three hundred and forty seven reads and one thousand three hundred and eighty eight hits for the small table, which is four warm scans of three hundred and forty seven pages each, and eighty per cent. The big table has a null, because it has no blocks either way: `pg_stat_reset` cleared it and nothing has read it since. A monitoring query that treats null as zero per cent reports a catastrophe on every table nobody has touched.

## What the ratio does not tell you

Three things, and the first has already been measured once.

```console runnable
$ psql -c "select * from pg_buffercache_evict_relation('ca_s')"
 buffers_evicted | buffers_flushed | buffers_skipped 
-----------------+-----------------+-----------------
             347 |               0 |               0
(1 row)
```

```console runnable
$ psql -c "set track_io_timing = on" -c "select sum(length(note)) as total from ca_s" -c "select pg_stat_force_next_flush()" -c "select blk_read_time > 0 as read_time_recorded, blk_read_time * 1000 / blks_read < 5 as under_five_microseconds_per_block from pg_stat_database where datname = current_database()"
SET
  total  
---------
 2040000
(1 row)

 pg_stat_force_next_flush 
--------------------------
 
(1 row)

 read_time_recorded | under_five_microseconds_per_block 
--------------------+-----------------------------------
 t                  | t
(1 row)
```

Timing is on, the read happened, and the time per block is under five microseconds, which means those three hundred and forty seven reads did not touch a disk. On a server with plenty of free memory, almost every read is like this, and the ratio counts them against you anyway. A ninety per cent hit ratio where the ten per cent came out of the operating system's cache is not a problem; a ninety nine per cent ratio where the one per cent is random reads from a spinning disk might be. The ratio cannot tell those apart, and nothing in these views can.

The second thing is that the number is server wide and cumulative, which the previous section demonstrated twice. The only honest way to use it is as a difference between two readings, which is what every monitoring system that graphs it is really doing.

The third is that it says nothing about how much memory the server should have, which is a question people reach for this number to answer. The setting that sounds like it is about that is not.

```console runnable
$ psql -c "select name, setting, unit, short_desc from pg_settings where name = 'effective_cache_size'"
         name         | setting | unit |                               short_desc                               
----------------------+---------+------+------------------------------------------------------------------------
 effective_cache_size | 524288  | 8kB  | Sets the planner's assumption about the total size of the data caches.
(1 row)
```

Read the description again. It is the planner's assumption about the total size of the data caches, which is to say it is an input to cost estimates and nothing else. Setting it to four gigabytes does not reserve four gigabytes, does not cache anything, and does not change a single counter in this lesson. It makes index scans look cheaper, which is covered in [[query-tuning]]. The setting that actually sizes the cache is `shared_buffers`, and changing it means a restart, which is [[configuration]] territory.

## The two processes that write

Reads come from statements. Writes mostly do not, and the two processes responsible have a view each.

```console runnable
$ psql -c "select table_name, ordinal_position, column_name from information_schema.columns where table_name in ('pg_stat_bgwriter', 'pg_stat_checkpointer') order by table_name, ordinal_position"
      table_name      | ordinal_position |     column_name     
----------------------+------------------+---------------------
 pg_stat_bgwriter     |                1 | buffers_clean
 pg_stat_bgwriter     |                2 | maxwritten_clean
 pg_stat_bgwriter     |                3 | buffers_alloc
 pg_stat_bgwriter     |                4 | stats_reset
 pg_stat_checkpointer |                1 | num_timed
 pg_stat_checkpointer |                2 | num_requested
 pg_stat_checkpointer |                3 | num_done
 pg_stat_checkpointer |                4 | restartpoints_timed
 pg_stat_checkpointer |                5 | restartpoints_req
 pg_stat_checkpointer |                6 | restartpoints_done
 pg_stat_checkpointer |                7 | write_time
 pg_stat_checkpointer |                8 | sync_time
 pg_stat_checkpointer |                9 | buffers_written
 pg_stat_checkpointer |               10 | slru_written
 pg_stat_checkpointer |               11 | stats_reset
(15 rows)
```

`pg_stat_bgwriter` is four columns now. It used to be much wider, and anybody reading a tuning guide written before version seventeen will find columns in it that are not there: the block counters moved into `pg_stat_io` and the checkpoint counters moved into `pg_stat_checkpointer`, which is the eleven column view beside it. That split is why a query copied from an old blog post fails with a missing column error rather than a wrong answer.

```console runnable
$ psql -c "select num_timed + num_requested > 0 as checkpoints_since_startup, buffers_written > 0 as buffers_written, sync_time >= 0 as sync_time_recorded from pg_stat_checkpointer"
 checkpoints_since_startup | buffers_written | sync_time_recorded 
---------------------------+-----------------+--------------------
 t                         | t               | t
(1 row)
```

Checkpoints have happened, buffers have been written, and the sync time has been recorded. Those are the numbers [[durability-and-recovery]] is about, and the one worth watching here is the ratio of `num_requested` to `num_timed`, because a server doing more requested checkpoints than timed ones is filling its WAL faster than `checkpoint_timeout` expects.

## MySQL

InnoDB has had buffer pool counters for as long as it has existed, and they are status variables rather than a view.

```console runnable
$ mysql learner -N -B -e "show global status like 'Innodb_buffer_pool_read%'" | cut -f1
Innodb_buffer_pool_read_ahead_rnd
Innodb_buffer_pool_read_ahead
Innodb_buffer_pool_read_ahead_evicted
Innodb_buffer_pool_read_requests
Innodb_buffer_pool_reads
```

Five of them. Two are about read ahead, which PostgreSQL has no equivalent counter for, and the two that matter are the last two: `read_requests` is every page the engine asked for and `reads` is the subset it had to fetch. So the ratio is one minus one over the other.

```console runnable
$ mysql learner -N -B -e "show global status like 'Innodb_buffer_pool_read%'" | awk '{ v[$1] = $2 } END { printf "requests_over_reads %s\n", (v["Innodb_buffer_pool_read_requests"] > v["Innodb_buffer_pool_reads"] ? "yes" : "no"); printf "hit_ratio_over_99_percent %s\n", (100 * (1 - v["Innodb_buffer_pool_reads"] / v["Innodb_buffer_pool_read_requests"]) > 99 ? "yes" : "no") }'
requests_over_reads yes
hit_ratio_over_99_percent yes
```

Both parts hold on this machine. The exact figures are not printed because they are totals since the server started and nothing resets them, which is the same cumulative problem the PostgreSQL ratio has, with the extra twist that MySQL has no reset at all.

The pool itself is described in two places.

```console runnable
$ mysql learner -e "show variables like 'innodb_buffer_pool%size'"
Variable_name	Value
innodb_buffer_pool_chunk_size	67108864
innodb_buffer_pool_size	67108864
```

Sixty four megabytes, and the chunk size equal to the whole pool, which is what MySQL does when the pool is small.

```console runnable
$ mysql learner -e "select pool_size, pool_size * 16384 / 1024 / 1024 as pool_mb, database_pages + free_buffers <= pool_size as accounted, number_pages_get > number_pages_read as more_gets_than_reads, round(100.0 * (number_pages_get - number_pages_read) / number_pages_get, 2) > 99 as above_99_percent from information_schema.innodb_buffer_pool_stats"
pool_size	pool_mb	accounted	more_gets_than_reads	above_99_percent
4096	64.00000000	1	1	1
```

Four thousand and ninety six pages of sixteen kilobytes each, which is the sixty four megabytes again. Note the page size: InnoDB's page is twice PostgreSQL's block, so the same number of pages is twice the memory. The accounting holds, there were more gets than reads, and the ratio is over ninety nine per cent.

There is one column in that table to be careful with.

```console runnable
$ mysql learner -e "select hit_rate, pages_made_young_rate, pages_read_rate from information_schema.innodb_buffer_pool_stats"
hit_rate	pages_made_young_rate	pages_read_rate
0	0	0
```

Zero, and it is not a hit rate of zero. `hit_rate` and the two rate columns beside it are per second rates computed between two runs of the InnoDB monitor, and on a server where the monitor is not running they read zero forever. Anybody who puts that column on a dashboard has a dashboard that says the buffer pool never works.

What MySQL has that PostgreSQL does not is the pool's contents broken down by table without installing anything.

```console runnable
$ mysql learner -e "select table_name, count(*) > 0 as pages_in_pool from information_schema.innodb_buffer_page where table_name like '%ca#_m%' escape '#' group by table_name"
table_name	pages_in_pool
`learner`.`ca_m`	1
```

That is `pg_buffercache` with a group by, and it is in `information_schema` on every MySQL server. The table name comes back quoted the way MySQL writes identifiers.

And it works with the instrumentation off, which is worth pinning down because the last three lessons have been full of empty tables.

```console runnable
$ mysql learner -e "show variables like 'performance_schema'"
Variable_name	Value
performance_schema	OFF
```

```console runnable
$ mysql learner -e "select (select count(*) from performance_schema.global_status) as global_status_rows, (select count(*) from performance_schema.table_io_waits_summary_by_table) as table_io_waits_rows"
global_status_rows	table_io_waits_rows
330	0
```

Three hundred and thirty rows of status variables and zero rows of table I/O waits. So the rule from the previous lessons needs a correction: `performance_schema` being off empties the instrumentation tables, and the status variable tables in the same schema keep working, because they are a different thing wearing the same schema name. The buffer pool numbers in this section are all from the status variables or from `information_schema`, which is why every one of them has an answer.

## SQLite

There is no server, so there is no shared cache. What there is instead is a cache per connection, and four pragmas that describe it.

```console runnable
$ cd /home/learner/lab/ca-probe && sqlite3 ca.db "pragma cache_size; pragma page_size; pragma page_count; pragma mmap_size"
-2000
4096
1048
0
```

A negative `cache_size` is kibibytes, so minus two thousand is a two megabyte cache, which at a four kilobyte page is about five hundred pages. The file is one thousand and forty eight pages. So the default cache holds a little under half of this database, and that is the whole story of the next three measurements.

`mmap_size` is zero, which means reads go through the page cache rather than being mapped, and that is the default.

```console runnable
$ cd /home/learner/lab/ca-probe && sqlite3 ca.db "pragma cache_size = 500; pragma cache_size"
500
```

A positive value is a number of pages instead, and the pragma reports back what you set.

```console runnable
$ cd /home/learner/lab/ca-probe && sqlite3 ca.db "pragma cache_size"
-2000
```

And a new connection is back to the default, because the pragma is per connection and nothing in the file remembers it. There is no `ALTER DATABASE` here and no configuration file; a program that wants a bigger cache sets it on every connection it opens.

The counters are in the shell.

```console runnable
$ cd /home/learner/lab/ca-probe && printf '.stats on\nselect count(*) from t where amount = 7;\n' | sqlite3 ca.db 2>&1 | grep -E "Page cache (hits|misses|writes|spills)"
Page cache hits:                     3
Page cache misses:                   6
Page cache writes:                   0
Page cache spills:                   0
```

Three hits and six misses for a lookup on an indexed column, which is the b-tree descent and the row.

```console runnable
$ cd /home/learner/lab/ca-probe && printf '.stats on\nselect sum(amount) from t;\n' | sqlite3 ca.db 2>&1 | grep -E "Page cache (hits|misses)|Fullscan Steps"
Page cache hits:                     3
Page cache misses:                   528
Fullscan Steps:                      199999
```

Five hundred and twenty eight misses for a full scan of a table whose root is in the cache already, and nearly two hundred thousand full scan steps, which is the row count less one and the same counter the first lesson of this module used. The plan says why.

```console runnable
$ cd /home/learner/lab/ca-probe && sqlite3 ca.db "explain query plan select sum(amount) from t"
QUERY PLAN
`--SCAN t
```

`SCAN t`, so this reads the table and not the index, which is five hundred and twenty eight of the file's one thousand and forty eight pages.

Now the thing the default cache cannot do.

```console runnable
$ cd /home/learner/lab/ca-probe && printf '.stats on\nselect sum(amount) from t;\nselect sum(amount) from t;\n' | sqlite3 ca.db 2>&1 | grep -E "Page cache (hits|misses)"
Page cache hits:                     3
Page cache misses:                   528
Page cache hits:                     4
Page cache misses:                   523
```

Two scans in one connection. The first misses five hundred and twenty eight times and the second misses five hundred and twenty three, because the five hundred page cache cannot hold a five hundred and twenty eight page scan and the pages it keeps are the ones the scan is furthest from needing again. This is the same failure as the PostgreSQL ring, arrived at from the other direction: there, a strategy refuses to use the cache; here, the cache is simply too small, and the result is identical.

```console runnable
$ cd /home/learner/lab/ca-probe && printf 'pragma cache_size = 20000;\n.stats on\nselect sum(amount) from t;\nselect sum(amount) from t;\n' | sqlite3 ca.db 2>&1 | grep -E "Page cache (hits|misses)"
Page cache hits:                     3
Page cache misses:                   528
Page cache hits:                     527
Page cache misses:                   0
```

With a twenty thousand page cache the second scan misses nothing at all and hits five hundred and twenty seven times. Nothing else changed.

So SQLite's answer to this lesson is that the cache is a property of your process, the counters are a property of your statement, and if you want either of them recorded anywhere you record it yourself. Which is, once again, the shape of every engine comparison in this module and in [[other-engines]].

## What to remember

Thirteen views carry block counters: nine `pg_statio` views for tables and indexes and sequences across the three scopes, plus `pg_stat_io`, `pg_stat_database`, `pg_stat_bgwriter` and `pg_stat_checkpointer`.

A table has eleven of those columns, an index has seven, and the index view is nothing but five columns of identity and `idx_blks_read` and `idx_blks_hit`.

A hit is a block found in shared buffers and a read is a block that was not there. A read says nothing about where the block came from instead, and on a machine with free memory it usually came from the operating system's own cache.

`pg_stat_io` is cut by three dimensions, backend type and object and context, and only seventy nine of their combinations exist.

`pg_stat_io.reads` counts I/O operations and `heap_blks_read` counts blocks, and a sequential scan combines up to `io_combine_limit` blocks into one operation, which is sixteen here, so the two numbers differ by about that factor.

To get blocks out of `pg_stat_io`, divide `read_bytes` by eight thousand one hundred and ninety two.

A sequential scan of a table larger than a quarter of `shared_buffers` reads through a ring of two hundred and fifty six kilobytes and recycles it, so the scan leaves almost none of the table in the cache and running it again reads the whole table again.

The ring is for pages the scan reads; pages it finds in the cache are hits and stay, which is why `pg_prewarm` followed by the same scan reports no reads at all.

`pg_buffercache_evict_relation` is new in version eighteen and reports what it evicted, what it had to flush on the way out, and what it could not take because somebody had it pinned.

`pg_buffercache` is one row per buffer, so reading it walks the whole descriptor array, and `isdirty` plus `usagecount` are the two columns worth the walk.

The indexes of a large table usually hold more of the cache than the table does, and that is normal rather than a finding.

`explain (analyze, buffers)` gives the same read and hit counts per node, and its planning line counts the planner's own catalog lookups, which have nothing to do with the table.

`track_io_timing` is off by default, is a superuser setting, and adds two clock readings per block operation; with it on, a read that takes well under a microsecond per block did not come from a disk.

The cache hit ratio is a cumulative average since the counters were reset, so it climbs towards one hundred the longer a server runs and the same server can report seventy and then ninety with nothing changed.

A null hit ratio for a table means no blocks either way since the reset, and a monitoring query that reads it as zero per cent reports a disaster on every quiet table.

`effective_cache_size` is an input to the planner's cost estimates and nothing else; it reserves no memory, caches nothing, and changes no counter in this lesson.

`pg_stat_bgwriter` lost most of its columns in version seventeen, to `pg_stat_io` and to the new `pg_stat_checkpointer`, so a query from an older tuning guide fails on a missing column.

MySQL's ratio comes from two status variables, `Innodb_buffer_pool_read_requests` and `Innodb_buffer_pool_reads`, which are totals since startup with no way to reset them.

InnoDB's page is sixteen kilobytes against PostgreSQL's eight, so a page count means twice as much memory there.

`information_schema.innodb_buffer_page` is MySQL's `pg_buffercache` and needs nothing installed, while the `hit_rate` column beside it is a per interval rate that reads zero on a server whose InnoDB monitor is not running.

Turning `performance_schema` off empties the instrumentation tables and leaves the status variable tables in the same schema working, which is why every buffer pool number in this lesson has an answer.

SQLite's cache is per connection, a negative `cache_size` is kibibytes and a positive one is pages, and a new connection is back to the default because nothing in the file remembers it.

A SQLite scan bigger than the cache misses almost as often on the second run as on the first, which is the same outcome as the PostgreSQL ring reached from the other direction.
```quiz
id: ca-q1
question: A forty eight megabyte table is evicted from a one hundred and twenty eight megabyte cache and then scanned twice. The second scan reports ninety four hits and six thousand and twenty nine reads. Why?
options:
  - text: A sequential scan over a table that big reads through a small ring of buffers and recycles them, so the first scan left only the ring's last contents behind.
    correct: true
  - text: The table does not fit in shared_buffers, so most of it can never be cached.
    why: It fits comfortably. Prewarming the same table puts all six thousand one hundred and twenty three pages in the cache and keeps them there.
  - text: The second scan was a parallel query and each worker read its own share.
    why: Parallelism was turned off for both scans, and in any case the blocks would be counted the same either way.
  - text: Another session evicted the pages between the two scans.
    why: Nothing else is running. The eviction is done by the scan itself, by design.
explain: A scan of a table larger than a quarter of shared_buffers uses the bulkread strategy, which is a ring of two hundred and fifty six kilobytes, so a big scan costs the rest of the cache almost nothing and gains nothing from repetition.
```
```quiz
id: ca-q2
question: In these views, what does a read mean?
options:
  - text: The block was not in shared buffers when it was asked for.
    correct: true
  - text: The block was fetched from a physical disk.
    why: It may have come from the operating system's page cache, which the server cannot see. With timing on, these reads took under a microsecond per block, which no disk can do.
  - text: The block was read rather than written.
    why: Writes have their own counters. The read and hit pair is about where the block was found, not which direction it moved.
  - text: The block was read by a statement rather than by a background process.
    why: Both are counted, and pg_stat_io splits them by backend type.
explain: Hit and read is a question about shared buffers and nothing else. Where a read came from is invisible from inside the server.
```
```quiz
id: ca-q3
question: One scan of a table reports heap_blks_read of 6123 while pg_stat_io reports 386 reads for the same work. What explains the difference?
options:
  - text: pg_stat_io counts I/O operations, and consecutive blocks are combined into one operation up to io_combine_limit.
    correct: true
  - text: pg_stat_io only counts reads that reached the disk.
    why: It counts the same reads. The difference is the unit, not the subset.
  - text: The statio view counts both forks of the relation and pg_stat_io counts only the heap.
    why: Neither view works that way, and the forks are a handful of pages rather than a factor of sixteen.
  - text: pg_stat_io had been reset partway through the scan.
    why: It was reset before the scan, which is why the numbers are small and readable.
explain: Divide read_bytes by the block size to get blocks out of pg_stat_io. Here that gives exactly the 6123 the statio view reports, at about one hundred and twenty seven kilobytes per operation.
```
```quiz
id: ca-q4
question: You raise effective_cache_size from four gigabytes to twelve. Which of these changes?
options:
  - text: Nothing in these views, because it is an input to the planner's cost estimates.
    correct: true
  - text: The hit ratio improves, because more data is cached.
    why: It caches nothing. The setting that sizes the cache is shared_buffers, and it needs a restart.
  - text: pg_buffercache returns more rows.
    why: That view has exactly one row per buffer, which is shared_buffers and nothing else.
  - text: Reads become cheaper because more of them are satisfied from memory.
    why: Reads are satisfied by whatever is actually in memory. This setting only changes what the planner assumes about that.
explain: The short description says it outright. It is the planner's assumption about the total size of the data caches, which makes index scans look cheaper, and it moves no counter here.
```
```quiz
id: ca-q5
question: A server reports a hit ratio of seventy per cent, and four queries later the same query reports ninety. What happened?
options:
  - text: Nothing did. The ratio is a cumulative average since the counters were reset, so repeated hits keep raising it.
    correct: true
  - text: The cache warmed up and is now holding more of the working set.
    why: The same three hundred and forty seven pages were cached the whole time. What grew was the hit count, not the cache.
  - text: Somebody reset the counters in between.
    why: A reset would have taken the reads with it. The read count stayed at three hundred and forty seven.
  - text: The four queries were cheaper than the earlier ones.
    why: They were the same query. Being cheap is not what moved the ratio, being counted is.
explain: Any server that runs long enough reports a ratio near one hundred. The only honest use of the number is the difference between two readings.
```
```quiz
id: ca-q6
question: A per table hit ratio query returns a null for one table. What does that mean?
options:
  - text: No blocks were read and none were hit for that table since the counters were reset.
    correct: true
  - text: The table has no indexes, so the division had nothing to divide.
    why: The heap counters do not involve indexes at all, and the index view has its own pair.
  - text: Statistics collection is turned off for that table.
    why: There is no per table switch for this. A null here is an empty numerator and denominator.
  - text: The table has never been vacuumed.
    why: Vacuum leaves estimates behind in the activity view. The block counters have nothing to do with it.
explain: The division is by zero and nullif turns it into a null. A monitoring query that coalesces that to zero reports nought per cent for every table nobody has touched.
```
```quiz
id: ca-q7
question: A tuning guide written in 2022 reads buffers_backend and buffers_checkpoint from pg_stat_bgwriter. On this server that query fails. Why?
options:
  - text: Those columns were moved in version seventeen, the block counters into pg_stat_io and the checkpoint counters into pg_stat_checkpointer.
    correct: true
  - text: The background writer is disabled, so the view is empty.
    why: An empty view would return no rows rather than an error about a column that does not exist.
  - text: Reading that view needs the pg_monitor role.
    why: Permissions give you a redacted answer or a privilege error, not a missing column.
  - text: Those counters are only populated when track_io_timing is on.
    why: That setting adds the time columns. It does not create or remove any column.
explain: pg_stat_bgwriter is four columns now. The error is the useful kind, because it tells you the query is older than the server rather than quietly returning the wrong number.
```
```quiz
id: ca-q8
question: On MySQL with performance_schema off, which of these returns real numbers?
options:
  - text: The InnoDB buffer pool status variables and information_schema.innodb_buffer_page.
    correct: true
  - text: Nothing in performance_schema at all.
    why: The status variable tables in that schema keep working. It is the instrumentation tables that come back empty.
  - text: The hit_rate column of innodb_buffer_pool_stats, which is the ratio you want.
    why: That column is a per second rate computed between runs of the InnoDB monitor, and it reads zero here.
  - text: Only SHOW ENGINE INNODB STATUS, because everything else needs instrumentation.
    why: Both the status variables and the information_schema tables answer without it.
explain: The rule from the earlier lessons needs a correction. Turning the performance schema off empties the instrumentation tables and leaves the status variable tables alone.
```
```quiz
id: ca-q9
question: A SQLite connection reports a cache_size of minus two thousand. What is the cache?
options:
  - text: Two megabytes, because a negative value is kibibytes, which at a four kilobyte page is about five hundred pages.
    correct: true
  - text: Two thousand pages, with the sign meaning the cache can shrink.
    why: A positive value is pages. The sign is what chooses the unit.
  - text: Two thousand bytes.
    why: The unit for a negative value is kibibytes, so this is about two megabytes.
  - text: Unlimited, because a negative size means no limit.
    why: There is no unlimited setting. The next scan in the lesson misses five hundred and twenty three times because this cache is too small for it.
explain: Negative is kibibytes and positive is pages, the setting is per connection, and a new connection is back to the default because nothing in the file remembers it.
```
```mistakes
- claim: A read in these views means the block came off a disk.
  fix: It means the block was not in shared buffers. With `track_io_timing` on, the reads in this lesson took under a microsecond per block, which is the operating system's cache and not a disk.
- claim: Running a query twice warms its table up.
  fix: Not if the table is larger than a quarter of `shared_buffers`. The scan reads through a ring of two hundred and fifty six kilobytes and leaves almost nothing behind, so the second run reads the whole table again.
- claim: `pg_stat_io.reads` and `heap_blks_read` are the same number in different views.
  fix: One counts I/O operations and the other counts blocks. A sequential scan combines up to `io_combine_limit` blocks per operation, which makes them differ by about sixteen. Divide `read_bytes` by the block size to compare them.
- claim: Raising `effective_cache_size` gives the server more cache.
  fix: It gives the planner a different assumption. It reserves no memory and moves no counter here. `shared_buffers` is the setting that sizes the cache, and it needs a restart.
- claim: A hit ratio above ninety nine per cent means the cache is the right size.
  fix: It mostly means the server has been up a while. The ratio is cumulative, it counts the catalogs, and it cannot tell an operating system cache read from a random disk read.
- claim: A null in a per table hit ratio means something is wrong with the table.
  fix: It means no blocks either way since the reset. Coalescing it to zero is how a dashboard ends up paging somebody about a table nobody has queried.
- claim: Evicting a page from the cache is free.
  fix: Not if it is dirty. `pg_buffercache_evict_relation` reports what it had to flush, and in this lesson four dirty heap pages cost eight writes once the other forks were counted.
- claim: `performance_schema` being off means no MySQL buffer pool numbers.
  fix: The status variables and `information_schema.innodb_buffer_page` both work. It is the instrumentation tables, like `table_io_waits_summary_by_table`, that come back empty.
- claim: SQLite's page cache is shared between connections.
  fix: There is no server to share it. It is per connection, it dies with the process, and `cache_size` has to be set on every connection that wants something other than the default.
```
```task
id: ca-read-or-hit
title: "Read it cold, read it warm"
goal: |
  A table called `cao_a` of twelve thousand rows is built for you and every page of it and of its index is in the cache. Write four files.

  1. `widths.txt` -- the line `11 7`, the number of columns in `pg_statio_user_tables` and in `pg_statio_user_indexes`, read from the catalog rather than typed.
  2. `cold.txt` -- evict the table from the cache, reset its counters, read the whole table once, then write two booleans separated by a space. The first is whether `heap_blks_read` equals the number of pages in the table. The second is whether `heap_blks_hit` is zero.
  3. `warm.txt` -- read the whole table a second time and write two more booleans the same way. The first is whether `heap_blks_read` is still the page count. The second is whether `heap_blks_hit` is now the page count as well.
  4. `cached.txt` -- one boolean, whether the number of this table's fork zero pages in `pg_buffercache` equals the number of pages in the table.
folder: /home/learner/lab/ca-lab/one
setup: |
  mkdir -p /home/learner/lab/ca-lab/one
  psql -q -c "set client_min_messages = warning" -c "drop table if exists cao_a cascade" -c "create table cao_a (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into cao_a select n, n % 100, repeat('y', 120) from generate_series(1, 12000) as g (n)" -c "vacuum (analyze) cao_a" -c "checkpoint"
  psql -q -tAc "select count(pg_prewarm(c.oid)) from pg_class c where c.relname like 'cao#_a%' escape '#' and c.relkind in ('r', 'i')" > /dev/null
hints:
  - 'The page count of a table is pg_relation_size divided by 8192, and you can put that expression straight into the comparison.'
  - 'psql -tAqF with a space as the separator prints two boolean columns as t and t on one line.'
  - 'pg_buffercache rows carry relforknumber, and fork zero is the table itself rather than its free space or visibility maps.'
checks:
  - name: how wide the two block views are
    run: cd /home/learner/lab/ca-lab/one && test -s widths.txt && cat widths.txt
    expect: |
      11 7
  - name: a cold scan is all reads
    run: cd /home/learner/lab/ca-lab/one && test -s cold.txt && cat cold.txt
    expect: |
      t t
  - name: and the second scan is all hits
    run: cd /home/learner/lab/ca-lab/one && test -s warm.txt && cat warm.txt
    expect: |
      t t
  - name: a table this size keeps every page
    run: cd /home/learner/lab/ca-lab/one && test -s cached.txt && cat cached.txt
    expect: |
      t
solution: |
  cd /home/learner/lab/ca-lab/one
  rm -f widths.txt cold.txt warm.txt cached.txt
  psql -tAqc "select (select count(*) from information_schema.columns where table_name = 'pg_statio_user_tables') || ' ' || (select count(*) from information_schema.columns where table_name = 'pg_statio_user_indexes')" > widths.txt
  psql -q -tAc "select buffers_evicted from pg_buffercache_evict_relation('cao_a')" > /dev/null
  psql -q -tAc "select count(pg_stat_reset_single_table_counters(c.oid)) from pg_class c where c.relname = 'cao_a'" > /dev/null
  psql -q -c "select sum(length(note)) from cao_a" > /dev/null
  psql -tAqF ' ' -c "select heap_blks_read = pg_relation_size('cao_a') / 8192, heap_blks_hit = 0 from pg_statio_user_tables where relname = 'cao_a'" > cold.txt
  psql -q -c "select sum(length(note)) from cao_a" > /dev/null
  psql -tAqF ' ' -c "select heap_blks_read = pg_relation_size('cao_a') / 8192, heap_blks_hit = pg_relation_size('cao_a') / 8192 from pg_statio_user_tables where relname = 'cao_a'" > warm.txt
  psql -tAqc "select count(*) = pg_relation_size('cao_a') / 8192 from pg_buffercache where relfilenode = pg_relation_filenode('cao_a') and relforknumber = 0" > cached.txt
```
```task
id: ca-the-ratio-climbs
title: "Watch the ratio climb"
goal: |
  Two tables are built for you. `car_a` has twelve thousand rows and `car_b` has a hundred, and nothing is going to read `car_b` at all. Write four files.

  1. `two.txt` -- reset every statistic in this database, evict `car_a` from the cache, read the whole table twice, and write its hit percentage from `pg_statio_user_tables` rounded to two decimal places.
  2. `four.txt` -- read it twice more and write the same percentage again.
  3. `db.txt` -- two booleans separated by a space, from this database's row in `pg_stat_database`. The first is whether `blks_read` is above zero, the second whether `blks_hit` is greater than `blks_read`.
  4. `none.txt` -- the same hit percentage for `car_b`, or the words `no blocks either way` if the arithmetic gives a null.
folder: /home/learner/lab/ca-lab/two
setup: |
  mkdir -p /home/learner/lab/ca-lab/two
  psql -q -c "set client_min_messages = warning" -c "drop table if exists car_a cascade" -c "drop table if exists car_b cascade" -c "create table car_a (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into car_a select n, n % 100, repeat('y', 120) from generate_series(1, 12000) as g (n)" -c "create table car_b (id int primary key, note text not null) with (autovacuum_enabled = off)" -c "insert into car_b select n, 'row ' || n from generate_series(1, 100) as g (n)" -c "vacuum (analyze) car_a, car_b" -c "checkpoint"
hints:
  - 'pg_stat_reset takes no arguments and clears every table, index and function counter in the current database.'
  - 'One cold read and one warm read of the same pages is one read and one hit for each page, which is a number you can work out before you run anything.'
  - 'nullif in the denominator is what turns the division by zero into a null, and coalesce on the outside is where the words go.'
checks:
  - name: one cold read and one warm read
    run: cd /home/learner/lab/ca-lab/two && test -s two.txt && cat two.txt
    expect: |
      50.00
  - name: two more warm reads and nothing else changed
    run: cd /home/learner/lab/ca-lab/two && test -s four.txt && cat four.txt
    expect: |
      75.00
  - name: the database wide counters agree
    run: cd /home/learner/lab/ca-lab/two && test -s db.txt && cat db.txt
    expect: |
      t t
  - name: and a table nobody read reports nothing
    run: cd /home/learner/lab/ca-lab/two && test -s none.txt && cat none.txt
    expect: |
      no blocks either way
solution: |
  cd /home/learner/lab/ca-lab/two
  rm -f two.txt four.txt db.txt none.txt
  psql -q -c "select pg_stat_reset()" > /dev/null
  psql -q -tAc "select buffers_evicted from pg_buffercache_evict_relation('car_a')" > /dev/null
  psql -q -c "select sum(length(note)) from car_a" -c "select sum(length(note)) from car_a" > /dev/null
  psql -tAqc "select round(100.0 * heap_blks_hit / (heap_blks_hit + heap_blks_read), 2) from pg_statio_user_tables where relname = 'car_a'" > two.txt
  psql -q -c "select sum(length(note)) from car_a" -c "select sum(length(note)) from car_a" > /dev/null
  psql -tAqc "select round(100.0 * heap_blks_hit / (heap_blks_hit + heap_blks_read), 2) from pg_statio_user_tables where relname = 'car_a'" > four.txt
  psql -tAqF ' ' -c "select blks_read > 0, blks_hit > blks_read from pg_stat_database where datname = current_database()" > db.txt
  psql -tAqc "select coalesce(round(100.0 * heap_blks_hit / nullif(heap_blks_hit + heap_blks_read, 0), 2)::text, 'no blocks either way') from pg_statio_user_tables where relname = 'car_b'" > none.txt
```
```task
id: ca-what-it-does-not-say
title: "What the numbers do not say"
goal: |
  A PostgreSQL table `cas_a`, a MySQL table `cas_m` and a SQLite database `cas.db` are built for you. Write four files.

  1. `ops.txt` -- reset the shared I/O counters, evict `cas_a`, read it whole, and write two booleans separated by a space for your own backend's `relation` row in the `normal` context. The first is whether `reads` is fewer than the blocks those reads moved. The second is whether those blocks are at least the page count of the table.
  2. `timing.txt` -- reset and evict again, turn `track_io_timing` on for the session that does the reading, read the table whole, and write two booleans the same way. The first is whether `read_time` is above zero. The second is whether it works out at under five microseconds per block.
  3. `mysql.txt` -- one line with two values separated by a space, from MySQL. The first is whether InnoDB's buffer pool hit ratio computed from `information_schema.innodb_buffer_pool_stats` is above ninety nine per cent. The second is whether `performance_schema.table_io_waits_summary_by_table` is empty.
  4. `sqlite.txt` -- the words `cold then warm` if, in one connection with a twenty thousand page cache, a full scan of `t` misses pages the first time and misses none the second.
folder: /home/learner/lab/ca-lab/three
setup: |
  mkdir -p /home/learner/lab/ca-lab/three
  psql -q -c "set client_min_messages = warning" -c "drop table if exists cas_a cascade" -c "create table cas_a (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into cas_a select n, n % 100, repeat('y', 120) from generate_series(1, 12000) as g (n)" -c "vacuum (analyze) cas_a" -c "checkpoint"
  mysql learner -e "drop table if exists cas_m" > /dev/null 2>&1
  mysql learner -e "set session cte_max_recursion_depth = 1000000; create table cas_m (id int primary key, amount int not null) engine = innodb; insert into cas_m with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select n, n % 100 from s; analyze table cas_m" > /dev/null
  mysql learner -N -B -e "select sum(amount) from cas_m" > /dev/null
  rm -f /home/learner/lab/ca-lab/three/cas.db
  sqlite3 /home/learner/lab/ca-lab/three/cas.db "create table t (id integer primary key, amount integer not null); insert into t with recursive s (n) as (select 1 union all select n + 1 from s where n < 60000) select n, n % 100 from s;"
hints:
  - 'read_bytes divided by 8192 is the block count, and the row you want has backend_type of client backend with object relation.'
  - 'read_time is in milliseconds, so multiplying by a thousand and dividing by the blocks gives microseconds per block.'
  - 'The shell prints Page cache misses twice when you run two statements with .stats on, and awk can compare the first with the second.'
checks:
  - name: reads are operations and not blocks
    run: cd /home/learner/lab/ca-lab/three && test -s ops.txt && cat ops.txt
    expect: |
      t t
  - name: and they were far too fast for a disk
    run: cd /home/learner/lab/ca-lab/three && test -s timing.txt && cat timing.txt
    expect: |
      t t
  - name: mysql answers with the performance schema off
    run: cd /home/learner/lab/ca-lab/three && test -s mysql.txt && cat mysql.txt
    expect: |
      1 1
  - name: and sqlite only warms up if the cache is big enough
    run: cd /home/learner/lab/ca-lab/three && test -s sqlite.txt && cat sqlite.txt
    expect: |
      cold then warm
solution: |
  cd /home/learner/lab/ca-lab/three
  rm -f ops.txt timing.txt mysql.txt sqlite.txt
  psql -q -c "select pg_stat_reset_shared('io')" > /dev/null
  psql -q -tAc "select buffers_evicted from pg_buffercache_evict_relation('cas_a')" > /dev/null
  psql -q -c "select sum(length(note)) from cas_a" > /dev/null
  psql -tAqF ' ' -c "select reads < (read_bytes / 8192)::bigint, (read_bytes / 8192)::bigint >= pg_relation_size('cas_a') / 8192 from pg_stat_io where backend_type = 'client backend' and object = 'relation' and context = 'normal'" > ops.txt
  psql -q -c "select pg_stat_reset_shared('io')" > /dev/null
  psql -q -tAc "select buffers_evicted from pg_buffercache_evict_relation('cas_a')" > /dev/null
  psql -q -c "set track_io_timing = on" -c "select sum(length(note)) from cas_a" > /dev/null
  psql -tAqF ' ' -c "select read_time > 0, read_time * 1000 / (read_bytes / 8192) < 5 from pg_stat_io where backend_type = 'client backend' and object = 'relation' and context = 'normal'" > timing.txt
  mysql learner -N -B -e "select concat(round(100.0 * (number_pages_get - number_pages_read) / number_pages_get, 2) > 99, ' ', (select count(*) from performance_schema.table_io_waits_summary_by_table) = 0) from information_schema.innodb_buffer_pool_stats" > mysql.txt
  printf 'pragma cache_size = 20000;\n.stats on\nselect sum(amount) from t;\nselect sum(amount) from t;\n' | sqlite3 cas.db 2>&1 | grep "Page cache misses" | awk 'NR == 1 { a = $4 } NR == 2 { print (a > 0 && $4 == 0 ? "cold then warm" : "no") }' > sqlite.txt
```
