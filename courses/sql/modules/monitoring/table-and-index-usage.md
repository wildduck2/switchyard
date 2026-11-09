---
id: table-and-index-usage
title: "Table and index usage"
summary: "The per-table and per-index counters: which scans moved which number, why an index with no scans may not be droppable, and what the reset function does not reset."
minutes: 55
objectives:
  - "Read `pg_stat_user_tables` and `pg_stat_user_indexes` and say which counter a given plan moves."
  - "Explain why a table reset leaves `idx_scan` where it was, and reset an index properly."
  - "Rank sequential scans by rows read per scan and say which ones matter."
  - "List the indexes nobody has scanned, and give three reasons not to drop one."
  - "Say what MySQL and SQLite offer instead, and what is switched off here."
---

The previous three lessons were about statements. This one is about the tables and indexes underneath them. The counters here answer a different question: not which statement was slow, but which table is being read the hard way and which index is paid for and never used.

They are also the only numbers in the module that are cheap enough to leave on. There is nothing to install for this, no library to preload and no threshold to set, and the counters have been running since the server started. What there is instead is a set of traps, because several of these columns do not count what their names suggest.

## The views

Fifteen views in the catalog carry these numbers.

```console runnable
$ psql -c "select viewname from pg_views where schemaname = 'pg_catalog' and (viewname like 'pg#_stat%tables' escape '#' or viewname like 'pg#_stat%indexes' escape '#') order by viewname"
         viewname         
--------------------------
 pg_stat_all_indexes
 pg_stat_all_tables
 pg_stat_sys_indexes
 pg_stat_sys_tables
 pg_stat_user_indexes
 pg_stat_user_tables
 pg_stat_xact_all_tables
 pg_stat_xact_sys_tables
 pg_stat_xact_user_tables
 pg_statio_all_indexes
 pg_statio_all_tables
 pg_statio_sys_indexes
 pg_statio_sys_tables
 pg_statio_user_indexes
 pg_statio_user_tables
(15 rows)
```

The names decompose. The `pg_stat` prefix is the activity counters and `pg_statio` is the block counters, which the next lesson is about. The middle word is the scope: `all` is every relation, `sys` is the system catalogs, `user` is yours, and the three `xact` views are the pending counters of your own transaction. The last word is `tables` or `indexes`. There is no `pg_statio_xact` family and no `pg_stat_xact_all_indexes`, which is why fifteen rather than sixteen or twenty.

Each `user` view is the `all` view with the system schemas filtered out, so every query below works on `pg_stat_all_tables` as well. Use the `user` ones and you will not have four hundred catalog rows in the way.

Three of the fifteen do the work, and they are different widths.

```console runnable
$ psql -c "select table_name, count(*) as columns from information_schema.columns where table_name in ('pg_stat_user_tables', 'pg_stat_user_indexes', 'pg_statio_user_tables') group by table_name order by table_name"
      table_name       | columns 
-----------------------+---------
 pg_stat_user_indexes  |       9
 pg_stat_user_tables   |      30
 pg_statio_user_tables |      11
(3 rows)
```

Thirty columns for a table, nine for an index, eleven for the block counters. The thirty are worth reading once in order, because the order is the story: what read the table, what wrote to it, how many rows it is thought to hold, and when it was last vacuumed or analyzed.

```console runnable
$ psql -c "select ordinal_position, column_name, data_type from information_schema.columns where table_name = 'pg_stat_user_tables' order by ordinal_position"
 ordinal_position |      column_name       |        data_type         
------------------+------------------------+--------------------------
                1 | relid                  | oid
                2 | schemaname             | name
                3 | relname                | name
                4 | seq_scan               | bigint
                5 | last_seq_scan          | timestamp with time zone
                6 | seq_tup_read           | bigint
                7 | idx_scan               | bigint
                8 | last_idx_scan          | timestamp with time zone
                9 | idx_tup_fetch          | bigint
               10 | n_tup_ins              | bigint
               11 | n_tup_upd              | bigint
               12 | n_tup_del              | bigint
               13 | n_tup_hot_upd          | bigint
               14 | n_tup_newpage_upd      | bigint
               15 | n_live_tup             | bigint
               16 | n_dead_tup             | bigint
               17 | n_mod_since_analyze    | bigint
               18 | n_ins_since_vacuum     | bigint
               19 | last_vacuum            | timestamp with time zone
               20 | last_autovacuum        | timestamp with time zone
               21 | last_analyze           | timestamp with time zone
               22 | last_autoanalyze       | timestamp with time zone
               23 | vacuum_count           | bigint
               24 | autovacuum_count       | bigint
               25 | analyze_count          | bigint
               26 | autoanalyze_count      | bigint
               27 | total_vacuum_time      | double precision
               28 | total_autovacuum_time  | double precision
               29 | total_analyze_time     | double precision
               30 | total_autoanalyze_time | double precision
(30 rows)
```

Four groups. Columns four to nine are reads: two sequential and two index, each with a timestamp of the last one. Columns ten to fourteen are writes, counted as rows rather than statements. Columns fifteen to eighteen are estimates and distances: how many live and dead rows the server believes are there, and how much has changed since the last analyze and the last vacuum. The rest, nineteen to thirty, is the maintenance history, four timestamps, four counts and four accumulated durations, with each pair split into the one you ran and the one autovacuum ran.

The last four, the `total_` durations, are new in version 18. Before that you could see that autovacuum had run four hundred times and not how long it spent.

The index view is narrower and the block view is symmetric.

```console runnable
$ psql -c "select table_name, ordinal_position, column_name from information_schema.columns where table_name in ('pg_stat_user_indexes', 'pg_statio_user_tables') order by table_name, ordinal_position"
      table_name       | ordinal_position |   column_name   
-----------------------+------------------+-----------------
 pg_stat_user_indexes  |                1 | relid
 pg_stat_user_indexes  |                2 | indexrelid
 pg_stat_user_indexes  |                3 | schemaname
 pg_stat_user_indexes  |                4 | relname
 pg_stat_user_indexes  |                5 | indexrelname
 pg_stat_user_indexes  |                6 | idx_scan
 pg_stat_user_indexes  |                7 | last_idx_scan
 pg_stat_user_indexes  |                8 | idx_tup_read
 pg_stat_user_indexes  |                9 | idx_tup_fetch
 pg_statio_user_tables |                1 | relid
 pg_statio_user_tables |                2 | schemaname
 pg_statio_user_tables |                3 | relname
 pg_statio_user_tables |                4 | heap_blks_read
 pg_statio_user_tables |                5 | heap_blks_hit
 pg_statio_user_tables |                6 | idx_blks_read
 pg_statio_user_tables |                7 | idx_blks_hit
 pg_statio_user_tables |                8 | toast_blks_read
 pg_statio_user_tables |                9 | toast_blks_hit
 pg_statio_user_tables |               10 | tidx_blks_read
 pg_statio_user_tables |               11 | tidx_blks_hit
(20 rows)
```

Nine columns for an index: which table it belongs to, its own name and OID, and then four numbers. Eleven for the block counters: read and hit, for the heap, the indexes, the TOAST table and the TOAST table's index.

Now the part that explains most of the confusion in this lesson. Three of the table columns are not the table's own counters at all. They are computed from its indexes.

```console runnable
$ psql -tAq -c "select pg_get_viewdef('pg_stat_all_tables'::regclass, true)" | grep -E "AS (seq_scan|last_seq_scan|seq_tup_read|idx_scan|last_idx_scan|idx_tup_fetch)"
    pg_stat_get_numscans(c.oid) AS seq_scan,
    pg_stat_get_lastscan(c.oid) AS last_seq_scan,
    pg_stat_get_tuples_returned(c.oid) AS seq_tup_read,
    sum(pg_stat_get_numscans(i.indexrelid))::bigint AS idx_scan,
    max(pg_stat_get_lastscan(i.indexrelid)) AS last_idx_scan,
    sum(pg_stat_get_tuples_fetched(i.indexrelid))::bigint + pg_stat_get_tuples_fetched(c.oid) AS idx_tup_fetch,
```

Read those six lines carefully. `seq_scan`, `last_seq_scan` and `seq_tup_read` are functions of `c.oid`, the table. `idx_scan` is a `sum` over `i.indexrelid`, the indexes. `last_idx_scan` is a `max` over the same. And `idx_tup_fetch` is a sum over the indexes plus the table's own tuples-fetched counter.

So `pg_stat_user_tables.idx_scan` is not stored anywhere. It is the total of the `idx_scan` values of that table's indexes, computed when you read the view. That single fact explains the reset behaviour later in this lesson, and it explains why a table with no indexes reports `idx_scan` as null rather than zero: the `sum` of an empty group is null, and the join to `pg_index` is a left join.

The index view is the simple one.

```console runnable
$ psql -tAq -c "select pg_get_viewdef('pg_stat_all_indexes'::regclass, true)" | grep pg_stat_get
    pg_stat_get_numscans(i.oid) AS idx_scan,
    pg_stat_get_lastscan(i.oid) AS last_idx_scan,
    pg_stat_get_tuples_returned(i.oid) AS idx_tup_read,
    pg_stat_get_tuples_fetched(i.oid) AS idx_tup_fetch
```

Four counters, all functions of the index's own OID. `idx_scan` is how many times a scan of this index started. `idx_tup_read` is how many index entries those scans returned. `idx_tup_fetch` is how many live table rows were fetched through it, and it is the one that behaves strangely, for a reason the measurements below will make obvious.

## Something to measure

Four tables. A large one with two hundred thousand rows and an index on a low cardinality column, a child table with a foreign key, a five row lookup table, and a copy of the large one built with room left on each page. Autovacuum is off on all four so that nothing moves a counter while we are not looking, and all four have been vacuumed and analyzed.

```console runnable
$ psql -c "select relname, reltuples::bigint as planner_rows, pg_size_pretty(pg_relation_size(oid)) as size from pg_class where relname like 'ti#_%' escape '#' and relkind = 'r' order by relname"
 relname | planner_rows |    size    
---------+--------------+------------
 ti_a    |       200000 | 10192 kB
 ti_c    |         1000 | 56 kB
 ti_h    |        10000 | 736 kB
 ti_t    |            5 | 8192 bytes
(4 rows)
```

The planner's row count agrees with reality on all four, which it will not after the writes further down. [[physical-storage]] is where `reltuples` and the page counts come from.

Every counter was reset after the build, so this is the clean slate.

```console runnable
$ psql -c "select relname, seq_scan, idx_scan, n_tup_ins, n_live_tup, vacuum_count from pg_stat_user_tables where relname like 'ti#_%' escape '#' order by relname"
 relname | seq_scan | idx_scan | n_tup_ins | n_live_tup | vacuum_count 
---------+----------+----------+-----------+------------+--------------
 ti_a    |        0 |        0 |         0 |          0 |            0
 ti_c    |        0 |        0 |         0 |          0 |            0
 ti_h    |        0 |        0 |         0 |          0 |            0
 ti_t    |        0 |        0 |         0 |          0 |            0
(4 rows)
```

Note the zeros in `n_live_tup` and `vacuum_count`. Both of those were non-zero a moment ago, because building a table inserts two hundred thousand rows and the vacuum that followed counted them. Resetting the counters threw that away. `n_live_tup` is not a row count the server keeps for you, it is a number that vacuum and analyze leave behind, and until one of them runs again it reads zero. A monitoring query that treats `n_live_tup` as the size of a table will report an empty table after a reset.

## What a scan counts

The simplest thing that can happen to a table is a sequential scan of all of it.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "select sum(length(note)) from ti_a"
SET
   sum   
---------
 1888895
(1 row)
```

The `set` turns parallelism off for this one session so that there is exactly one process doing the reading. The sum is of the lengths of all two hundred thousand rows, which is work the server cannot avoid: there is no index on `note`, and even if there were, the lengths are not in it.

```console runnable
$ psql -c "select seq_scan, seq_tup_read, last_seq_scan is not null as ever_scanned from pg_stat_user_tables where relname = 'ti_a'"
 seq_scan | seq_tup_read | ever_scanned 
----------+--------------+--------------
        1 |       200000 | t
(1 row)
```

One scan, two hundred thousand rows read, and a timestamp saying it happened. `seq_tup_read` is rows and not pages, and it is the number that matters more than `seq_scan`: two hundred thousand rows read in one scan is a scan of the whole table, and that is what you are looking for on a large table.

Now the same statement with parallelism back on. First reset the table so the numbers are not cumulative.

```console runnable
$ psql -c "select pg_stat_reset_single_table_counters('ti_a'::regclass)"
 pg_stat_reset_single_table_counters 
-------------------------------------
 
(1 row)
```

```console runnable
$ psql -c "explain (costs off) select sum(length(note)) from ti_a"
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 1
         ->  Partial Aggregate
               ->  Parallel Seq Scan on ti_a
(5 rows)
```

```console runnable
$ psql -c "select sum(length(note)) from ti_a"
   sum   
---------
 1888895
(1 row)
```

One worker was planned, so two processes read the table: the leader and the worker. [[parallel-query-and-jit]] is where that plan shape comes from.

```console runnable
$ psql -c "select seq_scan, seq_tup_read from pg_stat_user_tables where relname = 'ti_a'"
 seq_scan | seq_tup_read 
----------+--------------
        2 |       200000
(1 row)
```

Two scans, two hundred thousand rows. The row count is the table, counted once, because the two processes divided it between them. The scan count is per process. A statement that runs with four workers adds five to `seq_scan` for one pass over the table, so on a server that uses parallel query, `seq_scan` is not a count of statements and `seq_tup_read` divided by `seq_scan` is not the number of rows a statement read.

## What an index scan counts

Three plans use an index three different ways, and each one moves a different pair of counters. The first is a plain index scan for one row.

```console runnable
$ psql -c "explain (costs off) select note from ti_a where id = 7" -c "select note from ti_a where id = 7"
             QUERY PLAN             
------------------------------------
 Index Scan using ti_a_pkey on ti_a
   Index Cond: (id = 7)
(2 rows)

 note  
-------
 row 7
(1 row)
```

```console runnable
$ psql -c "select seq_scan, idx_scan, idx_tup_fetch from pg_stat_user_tables where relname = 'ti_a'"
 seq_scan | idx_scan | idx_tup_fetch 
----------+----------+---------------
        2 |        1 |             1
(1 row)
```

```console runnable
$ psql -c "select indexrelname, idx_scan, idx_tup_read, idx_tup_fetch from pg_stat_user_indexes where relname = 'ti_a' order by indexrelname"
 indexrelname | idx_scan | idx_tup_read | idx_tup_fetch 
--------------+----------+--------------+---------------
 ti_a_amount  |        0 |            0 |             0
 ti_a_pkey    |        1 |            1 |             1
(2 rows)
```

The table reports one index scan and one row fetched through an index. The index reports one scan, one index entry read, and one table row fetched. Everything agrees, and `ti_a_amount` is untouched, which is the first useful thing about the index view: it tells you which index, where the table view only tells you that some index was used.

The second plan is a bitmap scan, which is what the planner picks for the two hundred rows that share a value of `amount`.

```console runnable
$ psql -c "explain (costs off) select sum(length(note)) from ti_a where amount = 7" -c "select sum(length(note)) from ti_a where amount = 7"
                  QUERY PLAN                  
----------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ti_a
         Recheck Cond: (amount = 7)
         ->  Bitmap Index Scan on ti_a_amount
               Index Cond: (amount = 7)
(5 rows)

 sum  
------
 1887
(1 row)
```

```console runnable
$ psql -c "select idx_scan, idx_tup_fetch from pg_stat_user_tables where relname = 'ti_a'"
 idx_scan | idx_tup_fetch 
----------+---------------
        2 |           201
(1 row)
```

```console runnable
$ psql -c "select indexrelname, idx_scan, idx_tup_read, idx_tup_fetch from pg_stat_user_indexes where relname = 'ti_a' order by indexrelname"
 indexrelname | idx_scan | idx_tup_read | idx_tup_fetch 
--------------+----------+--------------+---------------
 ti_a_amount  |        1 |          200 |             0
 ti_a_pkey    |        1 |            1 |             1
(2 rows)
```

Here is the oddity. The index was scanned once and returned two hundred entries, and its `idx_tup_fetch` is zero, while the table's `idx_tup_fetch` went from one to two hundred and one. The two hundred heap rows were fetched, and they were credited to the table and not to the index.

That is the view definition from the first section doing exactly what it says. A bitmap scan does not fetch rows through the index: the index scan builds a bitmap of page numbers, and the bitmap heap scan node reads those pages. The fetches are the table's, and `pg_stat_user_tables.idx_tup_fetch` adds the table's own counter to the sum over the indexes so that they are not lost. [[explain-and-the-planner]] has the node shapes.

The consequence is worth stating plainly: on a server whose queries mostly plan as bitmap scans, `idx_tup_fetch` in the index view is near zero for every index, and that is not evidence that the indexes are not working. Only `idx_scan` and `idx_tup_read` are reliable there.

The same query with bitmap scans turned off proves it.

```console runnable
$ psql -c "set enable_bitmapscan = off" -c "explain (costs off) select sum(length(note)) from ti_a where amount = 7" -c "select sum(length(note)) from ti_a where amount = 7"
SET
                 QUERY PLAN                 
--------------------------------------------
 Aggregate
   ->  Index Scan using ti_a_amount on ti_a
         Index Cond: (amount = 7)
(3 rows)

 sum  
------
 1887
(1 row)
```

```console runnable
$ psql -c "select indexrelname, idx_scan, idx_tup_read, idx_tup_fetch from pg_stat_user_indexes where relname = 'ti_a' order by indexrelname"
 indexrelname | idx_scan | idx_tup_read | idx_tup_fetch 
--------------+----------+--------------+---------------
 ti_a_amount  |        2 |          400 |           200
 ti_a_pkey    |        1 |            1 |             1
(2 rows)
```

Two hundred fetches on the index this time, for the same two hundred rows, because now the plan really does fetch them through the index. The scan count went to two and `idx_tup_read` to four hundred, which is the one number that counted the same work the same way in both plans.

The third plan is an index-only scan, which is what a `count` over an indexed column gets.

```console runnable
$ psql -c "explain (costs off) select count(*) from ti_a where amount = 7" -c "select count(*) from ti_a where amount = 7"
                   QUERY PLAN                    
-------------------------------------------------
 Aggregate
   ->  Index Only Scan using ti_a_amount on ti_a
         Index Cond: (amount = 7)
(3 rows)

 count 
-------
   200
(1 row)
```

```console runnable
$ psql -c "select indexrelname, idx_scan, idx_tup_read, idx_tup_fetch from pg_stat_user_indexes where relname = 'ti_a' order by indexrelname"
 indexrelname | idx_scan | idx_tup_read | idx_tup_fetch 
--------------+----------+--------------+---------------
 ti_a_amount  |        3 |          600 |           200
 ti_a_pkey    |        1 |            1 |             1
(2 rows)
```

`idx_tup_read` went up by two hundred and `idx_tup_fetch` did not move at all, because an index-only scan never looks at the table. That is the signature: a growing `idx_tup_read` with a flat `idx_tup_fetch` is an index-only scan, and it is the cheapest thing an index can do.

And now the trap. The obvious way to count the rows in a table is also the one that surprises people.

```console runnable
$ psql -c "explain (costs off) select count(*) from ti_a" -c "select count(*) from ti_a"
       QUERY PLAN       
------------------------
 Aggregate
   ->  Seq Scan on ti_a
(2 rows)

 count  
--------
 200000
(1 row)
```

```console runnable
$ psql -c "select seq_scan, idx_scan from pg_stat_user_tables where relname = 'ti_a'"
 seq_scan | idx_scan 
----------+----------
        3 |        4
(1 row)
```

A bare `count` of this table is a sequential scan, so `seq_scan` went to three. On a different table, with a narrower index, the same statement is an index-only scan and `seq_scan` does not move at all. Which one you get depends on the sizes, so the only way to know which counter your own `count` queries are moving is to read the plan. Several monitoring dashboards show `seq_scan` per table and invite you to conclude that a table with a high count is missing an index. Half the time the scans are a `count` or an export, both of which are supposed to read everything.

## Resetting one table, and why it does not work

Everything so far was measured by resetting the counters first, with the function that takes one relation. It does less than it looks.

```console runnable
$ psql -c "select pg_stat_reset_single_table_counters('ti_a'::regclass)" -c "select seq_scan, idx_scan, idx_tup_fetch from pg_stat_user_tables where relname = 'ti_a'"
 pg_stat_reset_single_table_counters 
-------------------------------------
 
(1 row)

 seq_scan | idx_scan | idx_tup_fetch 
----------+----------+---------------
        0 |        4 |           201
(1 row)
```

The table's own counters went to zero. `seq_scan` is zero, the three sequential columns are gone. And `idx_scan` is still four, with two hundred and one fetches, after a reset of this exact table.

That is the view definition again. `idx_scan` is a sum over the indexes, each index is a relation with its own OID and its own row of counters, and resetting the table did not touch them. The function is called `pg_stat_reset_single_table_counters` and it means single: one relation, the one you named.

So the honest way to reset a table is to reset its indexes too.

```console runnable
$ psql -c "select count(pg_stat_reset_single_table_counters(indexrelid)) as indexes_reset from pg_index where indrelid = 'ti_a'::regclass"
 indexes_reset 
---------------
             2
(1 row)
```

```console runnable
$ psql -c "select seq_scan, idx_scan, idx_tup_fetch from pg_stat_user_tables where relname = 'ti_a'"
 seq_scan | idx_scan | idx_tup_fetch 
----------+----------+---------------
        0 |        0 |             0
(1 row)
```

Two indexes reset, and now everything is zero. That one-liner is worth keeping. It takes the table name once, finds the indexes in `pg_index`, and calls the function on each `indexrelid`. [[the-catalogs]] is where `pg_index` is described.

The same mistake in the other direction is harmless but confusing: resetting an index zeroes that index's row and leaves the table's `seq_scan` alone, which is correct and is also the only way to zero one index without disturbing the others.

The wider resets are `pg_stat_reset_single_function_counters` for a function, and `pg_stat_reset()`, which clears every table, index and function counter in the current database at once. There is no "reset this table and its indexes" function and no way to undo any of them.

## What a write counts

Three statements that change rows, and nothing that reads them.

```console runnable
$ psql -c "update ti_a set note = note || ' x' where id <= 100" -c "update ti_a set amount = amount + 1 where id between 101 and 150" -c "delete from ti_a where id > 199900"
UPDATE 100
UPDATE 50
DELETE 100
```

```console runnable
$ psql -c "select n_tup_ins, n_tup_upd, n_tup_del, n_tup_hot_upd, n_tup_newpage_upd, n_dead_tup from pg_stat_user_tables where relname = 'ti_a'"
 n_tup_ins | n_tup_upd | n_tup_del | n_tup_hot_upd | n_tup_newpage_upd | n_dead_tup 
-----------+-----------+-----------+---------------+-------------------+------------
         0 |       150 |       100 |             0 |               100 |        250
(1 row)
```

Read the write columns as rows and not statements. One hundred and fifty updated rows from two statements, one hundred deleted, and no inserts. `n_dead_tup` is two hundred and fifty, which is the hundred and fifty old row versions the updates left behind plus the hundred the delete did, because in [[mvcc-and-vacuum]] terms an update is a delete and an insert and the old version stays until vacuum removes it.

The two columns that split the updates are the interesting ones. `n_tup_hot_upd` is zero and `n_tup_newpage_upd` is one hundred. A HOT update writes the new row version on the same page as the old one and does not touch any index, which is the cheapest update there is. It needs two things: no indexed column may change, and the page must have room. The first statement changed only `note`, which is not indexed, so it qualified on that count and still got nothing, because this table was built with `fillfactor` at a hundred and every page is full.

`n_tup_newpage_upd`, new in version 16, is the count of updates that had to start a new page. One hundred of the hundred and fifty. The other fifty changed `amount`, which is indexed, so they could never have been HOT and are not counted in either column.

The fourth table was built with `fillfactor` at seventy, which leaves three tenths of every page empty, and the same update of the same unindexed column behaves differently.

```console runnable
$ psql -c "update ti_h set note = note || ' x' where id <= 100"
UPDATE 100
```

```console runnable
$ psql -c "select relname, n_tup_upd, n_tup_hot_upd, n_tup_newpage_upd from pg_stat_user_tables where relname in ('ti_a', 'ti_h') order by relname"
 relname | n_tup_upd | n_tup_hot_upd | n_tup_newpage_upd 
---------+-----------+---------------+-------------------
 ti_a    |       150 |             0 |               100
 ti_h    |       100 |            48 |                52
(2 rows)
```

Forty-eight of the hundred were HOT and fifty-two were not, on a table with room on every page. That is what a real workload looks like: the free space is used up by the first updates to reach a page, and the rest go elsewhere. The number to watch over time is the ratio, because a table whose HOT fraction falls to nothing is a table whose `fillfactor` is wrong for its update pattern, and every one of those updates is writing to every index on the table. [[large-tables]] is where `fillfactor` is set.

The write counters count work and not outcomes, which the next measurement makes uncomfortable.

```console runnable
$ psql -c "select pg_stat_reset_single_table_counters('ti_a'::regclass)" -c "begin; insert into ti_a values (300001, 1, 'rolled back'); rollback;"
 pg_stat_reset_single_table_counters 
-------------------------------------
 
(1 row)

BEGIN
INSERT 0 1
ROLLBACK
```

```console runnable
$ psql -c "select n_tup_ins from pg_stat_user_tables where relname = 'ti_a'"
 n_tup_ins 
-----------
         1
(1 row)
```

The transaction rolled back, and the insert is still counted. One row inserted, by a transaction that threw it away. The counter is a record of work the server did, and inserting a row that is later abandoned is work: the row was written, the index entries were made, and vacuum will have to clean all of it up. A server whose `n_tup_ins` is far ahead of the rows you can see is a server doing a lot of rolling back.

The pending counters live in the `xact` views until the transaction ends.

```console runnable
$ psql -c "begin; insert into ti_a values (300002, 1, 'in flight'); select n_tup_ins from pg_stat_xact_user_tables where relname = 'ti_a'; select n_tup_ins from pg_stat_user_tables where relname = 'ti_a'; rollback;"
BEGIN
INSERT 0 1
 n_tup_ins 
-----------
         1
(1 row)

 n_tup_ins 
-----------
         1
(1 row)

ROLLBACK
```

```console runnable
$ psql -c "select n_tup_ins from pg_stat_user_tables where relname = 'ti_a'"
 n_tup_ins 
-----------
         2
(1 row)
```

Inside the transaction the two views disagree in a specific way. `pg_stat_xact_user_tables` reports one insert, which is this transaction's own pending work, and `pg_stat_user_tables` reports the one from the previous rollback and not this one. After the rollback the main view has both. The `xact` views are the only way for a session to see what it has itself done so far, and they are also the only counters in this lesson that are per session rather than server wide.

## The estimates and the maintenance history

The remaining columns are not counters. They are what vacuum and analyze left behind.

```console runnable
$ psql -c "select n_live_tup, n_dead_tup, n_mod_since_analyze, n_ins_since_vacuum from pg_stat_user_tables where relname = 'ti_a'"
 n_live_tup | n_dead_tup | n_mod_since_analyze | n_ins_since_vacuum 
------------+------------+---------------------+--------------------
          0 |          2 |                   0 |                  2
(1 row)
```

Zero live rows and two dead, after two rolled back inserts, on a table with a hundred and ninety-nine thousand nine hundred rows in it. `n_live_tup` is zero because the reset above cleared it and nothing has run since to put a number back. `n_ins_since_vacuum` is two, which counts both abandoned inserts, and it is the number autovacuum uses to decide whether a table needs its visibility map refreshed.

One vacuum with an analyze fixes all four.

```console runnable
$ psql -c "vacuum (analyze) ti_a"
VACUUM
```

```console runnable
$ psql -c "select n_live_tup, n_dead_tup, n_mod_since_analyze, n_ins_since_vacuum from pg_stat_user_tables where relname = 'ti_a'"
 n_live_tup | n_dead_tup | n_mod_since_analyze | n_ins_since_vacuum 
------------+------------+---------------------+--------------------
     199900 |        252 |                   0 |                  0
(1 row)
```

Now `n_live_tup` is the table, `n_mod_since_analyze` is zero because the analyze just ran, and `n_ins_since_vacuum` is zero because the vacuum did. `n_dead_tup` is two hundred and fifty-two rather than zero, which is the one that needs explaining: vacuum removed the dead row versions but left two hundred and fifty-two dead line pointers behind, because it decided the table was not dirty enough to be worth scanning the indexes to clean them up. `vacuum (verbose)` says so in a line beginning "index scan bypassed". A table whose `n_dead_tup` will not go to zero after a manual vacuum is usually this, and not a stuck transaction.

The history columns are the other half.

```console runnable
$ psql -c "select vacuum_count, analyze_count, total_vacuum_time > 0 as vacuum_time_recorded, total_analyze_time > 0 as analyze_time_recorded, total_autovacuum_time, total_autoanalyze_time from pg_stat_user_tables where relname = 'ti_a'"
 vacuum_count | analyze_count | vacuum_time_recorded | analyze_time_recorded | total_autovacuum_time | total_autoanalyze_time 
--------------+---------------+----------------------+-----------------------+-----------------------+------------------------
            1 |             1 | t                    | t                     |                     0 |                      0
(1 row)
```

One vacuum, one analyze, both with a recorded duration, and nothing from autovacuum because it is switched off on this table. The two timestamps for each, which this query leaves out because they are different on every run, are the ones a health check wants: a large table whose `last_autovacuum` is a week old and whose `n_dead_tup` is in the millions is the shape of a problem that ends in a full disk.

## Finding an index nobody uses

This is the query people come to these views for. Every index on the four tables, least used first, with two columns from the catalog and its size.

```console runnable
$ psql -c "select s.indexrelname, s.idx_scan, i.indisunique, i.indisprimary, pg_size_pretty(pg_relation_size(s.indexrelid)) as size from pg_stat_user_indexes s join pg_index i on i.indexrelid = s.indexrelid where s.relname like 'ti#_%' escape '#' order by s.idx_scan, s.indexrelname"
 indexrelname | idx_scan | indisunique | indisprimary |  size   
--------------+----------+-------------+--------------+---------
 ti_a_amount  |        0 | f           | f            | 1352 kB
 ti_c_pkey    |        0 | t           | t            | 40 kB
 ti_h_amount  |        0 | f           | f            | 88 kB
 ti_t_pkey    |        0 | t           | t            | 16 kB
 ti_h_pkey    |        1 | t           | t            | 248 kB
 ti_c_a_id    |      100 | f           | f            | 40 kB
 ti_a_pkey    |      107 | t           | t            | 4416 kB
(7 rows)
```

Four indexes have never been scanned. That is the list, and it is where the thinking starts rather than ends, because each of those four is a different case.

`ti_a_amount` has been scanned plenty in this lesson. It reads zero because it was reset a few sections ago, which is the problem the last part of this section comes back to.

`ti_t_pkey` is on a five row table. Nobody will ever scan it, because a sequential scan of one page is cheaper than reading an index and the planner knows it. It is still the primary key, so it is holding the uniqueness of the table, and the only way to drop it is to drop the constraint. That is the first reason not to drop an index with no scans.

`ti_c_pkey` is the same case on a thousand rows. The constraint view is where the difference between an index you created and an index a constraint owns becomes visible.

```console runnable
$ psql -c "select conname, contype, conindid::regclass as index from pg_constraint where conrelid = 'ti_c'::regclass order by conname"
      conname       | contype |   index   
--------------------+---------+-----------
 ti_c_a_id_fkey     | f       | ti_a_pkey
 ti_c_a_id_not_null | n       | -
 ti_c_id_not_null   | n       | -
 ti_c_pkey          | p       | ti_c_pkey
(4 rows)
```

Two of the four constraints have an index. `ti_c_pkey` is the primary key with its own index, and `ti_c_a_id_fkey`, the foreign key, points at `ti_a_pkey`, the index on the other table. A foreign key uses the parent's index to check that the value exists, which means `ti_a_pkey` is scanned on every insert into the child whether anybody queries the parent or not. [[constraints]] is where that enforcement is described.

The index that is not there is the one on the child's own column, and the fourth never-scanned index is about that. Here are the child's two indexes.

```console runnable
$ psql -c "select indexrelname, idx_scan from pg_stat_user_indexes where relname = 'ti_c' order by indexrelname"
 indexrelname | idx_scan 
--------------+----------
 ti_c_a_id    |      100
 ti_c_pkey    |        0
(2 rows)
```

`ti_c_a_id` has a hundred scans, and nothing in this lesson has queried `ti_c` at all. They came from the delete of a hundred rows from the parent, back in the writes section: deleting a parent row requires checking that no child references it, and that check scans the child's index. One more delete proves it.

```console runnable
$ psql -c "delete from ti_a where id = 150000"
DELETE 1
```

```console runnable
$ psql -c "select indexrelname, idx_scan, idx_tup_read from pg_stat_user_indexes where relname = 'ti_c' order by indexrelname"
 indexrelname | idx_scan | idx_tup_read 
--------------+----------+--------------
 ti_c_a_id    |      101 |            0
 ti_c_pkey    |        0 |            0
(2 rows)
```

A hundred and one, and `idx_tup_read` is still zero because there was nothing to find. This is the second reason not to drop an index with no scans: it may be the child side of a foreign key, never used by a query and used by every modification of the parent. Without it, each one of those deletes is a sequential scan of the child table, which on a large child is the difference between a delete that takes a millisecond and one that takes a minute.

## The third reason, and the one that hides

The third reason an index can show zero scans is that another index is doing its job. Add a unique index that happens to start with the primary key's column, and reset all three so the comparison is clean.

```console runnable
$ psql -c "create unique index ti_a_id_amount on ti_a (id, amount)" -c "select count(pg_stat_reset_single_table_counters(indexrelid)) as indexes_reset from pg_index where indrelid = 'ti_a'::regclass"
CREATE INDEX
 indexes_reset 
---------------
             3
(1 row)
```

```console runnable
$ psql -c "explain (costs off) select amount from ti_a where id = 7" -c "select amount from ti_a where id = 7"
                  QUERY PLAN                  
----------------------------------------------
 Index Only Scan using ti_a_id_amount on ti_a
   Index Cond: (id = 7)
(2 rows)

 amount 
--------
      7
(1 row)
```

```console runnable
$ psql -c "select indexrelname, idx_scan, last_idx_scan is not null as ever_used from pg_stat_user_indexes where relname = 'ti_a' order by indexrelname"
  indexrelname  | idx_scan | ever_used 
----------------+----------+-----------
 ti_a_amount    |        0 | f
 ti_a_id_amount |        1 | t
 ti_a_pkey      |        0 | f
(3 rows)
```

The lookup by `id` now uses `ti_a_id_amount`, and the primary key reports zero scans and a null `last_idx_scan`, meaning it has not been used at all since the reset. On that evidence you would drop the primary key, which you cannot, and if these had been two ordinary indexes you would have had a real decision to make with the counters pointing the wrong way: the new index is wider and slower for these lookups, and it exists because somebody wanted a covering index for one report.

Drop it and the primary key is useful again.

```console runnable
$ psql -c "drop index ti_a_id_amount" -c "select amount from ti_a where id = 7"
DROP INDEX
 amount 
--------
      7
(1 row)
```

```console runnable
$ psql -c "select indexrelname, idx_scan from pg_stat_user_indexes where relname = 'ti_a' order by indexrelname"
 indexrelname | idx_scan 
--------------+----------
 ti_a_amount  |        0
 ti_a_pkey    |        1
(2 rows)
```

That is the whole lesson about `idx_scan` reading zero. It means no scan of that index has started since its counters were reset. It does not mean the index is doing nothing, because it may be enforcing uniqueness, it may be the child side of a foreign key, or it may be standing behind another index the planner currently prefers. Check those three before dropping anything.

## Sequential scans worth looking at

The other half of the usual question is which tables are being read whole. Give the small lookup table two reads first, so that the ranking has something to be wrong about.

```console runnable
$ psql -c "select count(*) from ti_t" -c "select count(*) from ti_t where label = 'paid'"
 count 
-------
     5
(1 row)

 count 
-------
     1
(1 row)
```

```console runnable
$ psql -c "select relname, seq_scan, seq_tup_read, case when seq_scan = 0 then 0 else seq_tup_read / seq_scan end as rows_per_scan, pg_size_pretty(pg_relation_size(relid)) as size from pg_stat_user_tables where relname like 'ti#_%' escape '#' order by seq_tup_read desc"
 relname | seq_scan | seq_tup_read | rows_per_scan |    size    
---------+----------+--------------+---------------+------------
 ti_a    |        2 |       199900 |         99950 | 10200 kB
 ti_t    |        2 |           10 |             5 | 8192 bytes
 ti_c    |        0 |            0 |             0 | 56 kB
 ti_h    |        0 |            0 |             0 | 744 kB
(4 rows)
```

Ordered by rows read, which is the right order. `ti_a` read a hundred and ninety-nine thousand nine hundred rows in two scans, and `ti_t` read ten rows in two scans. Both have a `seq_scan` of two. A dashboard that ranks by `seq_scan` puts them side by side and tells you nothing.

The derived column is the one to keep. `seq_tup_read / seq_scan` is the average number of rows a scan of that table read, and it separates the three cases that matter: a large number on a large table is a table being read whole and is worth an index, a small number on a small table is the planner doing the right thing, and a large number with a small `seq_scan` is usually a nightly export rather than a problem. The size column is there to stop you acting on the first case when the table is eight kilobytes.

What this ranking cannot tell you is which statement did the scanning. For that you need the statement view from the first lesson of this module, and the join is by hand: find the table here, then look for its name in `pg_stat_statements`. [[query-tuning]] is where that goes next.

One line about the block counters, which the next lesson is about in full.

```console runnable
$ psql -c "select relname, heap_blks_read, heap_blks_hit > 0 as heap_all_hits, idx_blks_hit > 0 as idx_hits, toast_blks_hit from pg_statio_user_tables where relname in ('ti_a', 'ti_t') order by relname"
 relname | heap_blks_read | heap_all_hits | idx_hits | toast_blks_hit 
---------+----------------+---------------+----------+----------------
 ti_a    |              0 | t             | t        |              0
 ti_t    |              0 | t             | t        |              0
(2 rows)
```

`heap_blks_read` is zero on both tables and every heap and index block was a hit, because everything in this lesson was prewarmed into shared buffers before it started. `toast_blks_hit` is zero for both: `ti_a` has a TOAST table because it has a `text` column, and nothing in it was long enough to be stored out of line, while `ti_t` reports zero rather than null for the same reason. A table with no TOAST table at all reports null in those four columns.

## How old are these numbers

Every count in this lesson is a total since somebody reset it, and nothing in either view says when that was.

```console runnable
$ psql -c "select datname, stats_reset is not null as ever_reset from pg_stat_database where datname = current_database()"
 datname | ever_reset 
---------+------------
 learner | t
(1 row)
```

The database-wide view has a `stats_reset` timestamp, which is the only one there is. It is not per table and not per index. And it has a catch.

```console runnable
$ psql -c "create temp table ti_w as select stats_reset from pg_stat_database where datname = current_database()" -c "select pg_stat_reset_single_table_counters('ti_a'::regclass)" -c "select (select stats_reset from ti_w) <> (select stats_reset from pg_stat_database where datname = current_database()) as database_timestamp_moved"
SELECT 1
 pg_stat_reset_single_table_counters 
-------------------------------------
 
(1 row)

 database_timestamp_moved 
--------------------------
 t
(1 row)
```

That statement saved the timestamp into a temporary table, reset one table's counters, and compared. The timestamp moved. So resetting a single table moves the database's reset timestamp, which means the column answers "when was anything last reset here" and not "how long have these counters been accumulating". The only reliable record of the window a counter covers is one you keep yourself, which is what a monitoring system that reads these views on a schedule is really doing: every reading is a total, and the useful number is the difference between two readings.

## MySQL

MySQL has no per table scan counters without the performance schema, which is off on this machine for the reasons the first lesson of the module gave. What it has instead is a set of server counters that are also per session, and the per session ones are the useful ones. A new connection starts at zero.

```console runnable
$ mysql learner -t -e "show session status like 'Handler_read%'"
+-----------------------+-------+
| Variable_name         | Value |
+-----------------------+-------+
| Handler_read_first    | 0     |
| Handler_read_key      | 0     |
| Handler_read_last     | 0     |
| Handler_read_next     | 0     |
| Handler_read_prev     | 0     |
| Handler_read_rnd      | 0     |
| Handler_read_rnd_next | 0     |
+-----------------------+-------+
```

Seven counters, named after the storage engine calls they count. `Handler_read_first` is "read the first row of an index", `Handler_read_key` is "read a row by key", `Handler_read_next` is "read the next row in index order", `Handler_read_rnd` is "read a row by position", and `Handler_read_rnd_next` is "read the next row in the data file", which is the one a full table scan uses. The names are older than InnoDB and describe the MyISAM way of thinking about a table, which is why a scan of an InnoDB table, where the table is itself an index, still reports them this way.

A full scan of fifty thousand rows in the same session.

```console runnable
$ mysql learner -t -e "select sum(length(note)) from ti_m; show session status like 'Handler_read%'"
+-------------------+
| sum(length(note)) |
+-------------------+
|            438894 |
+-------------------+
+-----------------------+-------+
| Variable_name         | Value |
+-----------------------+-------+
| Handler_read_first    | 1     |
| Handler_read_key      | 1     |
| Handler_read_last     | 0     |
| Handler_read_next     | 0     |
| Handler_read_prev     | 0     |
| Handler_read_rnd      | 0     |
| Handler_read_rnd_next | 50001 |
+-----------------------+-------+
```

`Handler_read_rnd_next` is fifty thousand and one: one call per row and one more that returns nothing and ends the scan. That is the MySQL equivalent of `seq_tup_read`, and the plus one is the equivalent of nothing in PostgreSQL. The `Handler_read_first` of one is the scan starting at the beginning of the clustered index.

An index lookup in a fresh session reads differently.

```console runnable
$ mysql learner -t -e "select count(*) from ti_m where amount = 7; show session status like 'Handler_read%'"
+----------+
| count(*) |
+----------+
|       50 |
+----------+
+-----------------------+-------+
| Variable_name         | Value |
+-----------------------+-------+
| Handler_read_first    | 0     |
| Handler_read_key      | 1     |
| Handler_read_last     | 0     |
| Handler_read_next     | 50    |
| Handler_read_prev     | 0     |
| Handler_read_rnd      | 0     |
| Handler_read_rnd_next | 0     |
+-----------------------+-------+
```

One `Handler_read_key` to find the first matching entry and fifty `Handler_read_next` to walk the rest, for the fifty rows that share that value, and `Handler_read_rnd_next` stays at zero. A session whose `Handler_read_rnd_next` is in the millions and whose `Handler_read_key` is in the hundreds is doing full scans, and that comparison is the whole diagnostic. It is per session, so a connection pool makes it almost useless on a busy server, and global, where the same counters accumulate across every session since the server started, is where you read it instead.

What MySQL has that PostgreSQL does not is the index inventory in the information schema.

```console runnable
$ mysql learner -t -e "select index_name, seq_in_index, column_name, non_unique from information_schema.statistics where table_schema = 'learner' and table_name = 'ti_m' order by index_name, seq_in_index"
+-------------+--------------+-------------+------------+
| INDEX_NAME  | SEQ_IN_INDEX | COLUMN_NAME | NON_UNIQUE |
+-------------+--------------+-------------+------------+
| PRIMARY     |            1 | id          |          0 |
| ti_m_amount |            1 | amount      |          1 |
+-------------+--------------+-------------+------------+
```

One row per column per index, with the position in the index and whether it is unique. PostgreSQL keeps the same facts in `pg_index` and makes you unpack an array to read them. The same table also holds a cardinality estimate per index, which is the planner's and not a usage count.

The row count is in the information schema too, and it is an estimate.

```console runnable
$ mysql learner -t -e "select table_rows = 50000 as exact, abs(cast(table_rows as signed) - 50000) < 2000 as close, index_length > 0 as has_index_pages from information_schema.tables where table_schema = 'learner' and table_name = 'ti_m'"
+-------+-------+-----------------+
| exact | close | has_index_pages |
+-------+-------+-----------------+
|     0 |     1 |               1 |
+-------+-------+-----------------+
```

Not exact, and within two thousand of the truth. For InnoDB, `TABLE_ROWS` is sampled from the index pages and is routinely out by a few per cent, which is the same warning as `reltuples` in PostgreSQL. The difference is that nothing in MySQL offers an exact count without a scan, while `n_live_tup` is at least maintained by vacuum.

Then the one thing in this lesson that MySQL does better. There is a ready-made view for redundant indexes, and it works with the performance schema off, because it reads the index definitions rather than any counter.

```console runnable
$ mysql learner -t -e "create index ti_m_amount_id on ti_m (amount, id); select table_name, redundant_index_name, dominant_index_name from sys.schema_redundant_indexes where table_name = 'ti_m'"
+------------+----------------------+---------------------+
| table_name | redundant_index_name | dominant_index_name |
+------------+----------------------+---------------------+
| ti_m       | ti_m_amount          | ti_m_amount_id      |
+------------+----------------------+---------------------+
```

It found the index this statement just made redundant: `ti_m_amount` is a prefix of `ti_m_amount_id`, so anything the narrow one can answer the wide one can answer too, and the view generates the `alter table` that drops it. PostgreSQL has nothing equivalent in the box, and writing it by hand means comparing the key column arrays of `pg_index`, which [[the-supplied-modules]] has a contributed module for.

The usage-based views are the ones that need the performance schema.

```console runnable
$ mysql learner -t -e "select count(*) as unused_indexes from sys.schema_unused_indexes; select count(*) as full_scans from sys.schema_tables_with_full_table_scans; select count(*) as index_statistics from sys.schema_index_statistics"
+----------------+
| unused_indexes |
+----------------+
|              0 |
+----------------+
+------------+
| full_scans |
+------------+
|          0 |
+------------+
+------------------+
| index_statistics |
+------------------+
|                0 |
+------------------+
```

```console runnable
$ mysql learner -t -e "show variables like 'performance_schema'"
+--------------------+-------+
| Variable_name      | Value |
+--------------------+-------+
| performance_schema | OFF   |
+--------------------+-------+
```

Three views that would answer exactly the questions this lesson is about, and all three return nothing, because the instrumentation they read is off and cannot be turned on from a session. An empty answer from `sys.schema_unused_indexes` looks like good news and means nothing at all here. Checking the variable before believing the view is the same habit the first lesson of the module needed for the digest table.

## SQLite

SQLite has no usage counters of any kind, for the structural reason that has run through this whole module: there is no server, so there is nowhere for a counter accumulated across connections to live. What it has is per statement and per database file.

The per statement answer is the plan, which tells you whether an index was used for one statement.

```console runnable
$ sqlite3 ti.db "explain query plan select sum(amount) from t"
QUERY PLAN
`--SCAN t
```

A scan of the whole table, said in two words. Before building an index, one look at what the file holds, and then the same shape of query with an index in place.

```console runnable
$ sqlite3 ti.db "select count(*) from sqlite_master where name like 'sqlite#_stat%' escape '#'"
0
```

```console runnable
$ sqlite3 ti.db "create index t_amount on t (amount)" "explain query plan select count(*) from t where amount = 7"
QUERY PLAN
`--SEARCH t USING COVERING INDEX t_amount (amount=?)
```

Nothing matching `sqlite_stat` exists until something creates it, and `SEARCH t USING COVERING INDEX t_amount` is the index-only scan of the previous sections said in SQLite's vocabulary. `SCAN` against `SEARCH` is the whole distinction, and `EXPLAIN QUERY PLAN` is the only place to read it.

The one thing SQLite accumulates is the planner's estimates, and `analyze` is what writes them.

```console runnable
$ sqlite3 ti.db "analyze"
```

```console runnable
$ sqlite3 -table ti.db "select tbl, idx, stat from sqlite_stat1 order by coalesce(idx, '')"
+-----+----------+------------+
| tbl |   idx    |    stat    |
+-----+----------+------------+
| t   | t_amount | 200000 200 |
+-----+----------+------------+
```

One row per index, holding the number of rows in the table and the average number of rows per distinct value. Two hundred thousand rows, two hundred per value, which happens to be exactly right. This is the same kind of data as PostgreSQL's `pg_statistic` and it is not usage: nothing here says whether the index has ever been used, only what the planner believes it would cost. A stale `sqlite_stat1` makes bad plans, which is why `analyze` matters more in SQLite than the counters this lesson is about.

The inventory is a pragma, as always.

```console runnable
$ sqlite3 ti.db "select name, origin, partial from pragma_index_list('t')"
t_amount|c|0
```

Name, origin and whether it is partial. The origin of `c` means it was created by a `create index` statement, against `pk` for the implicit index behind a primary key and `u` for one behind a unique constraint, which is the same three cases that made the never-scanned list in the PostgreSQL section and the only way SQLite tells you about them.

The nearest thing to a counter needs a build option.

```console runnable
$ printf '.scanstats on\nselect count(*) from t where amount = 7;\n' | sqlite3 ti.db
Warning: .scanstats not available in this build.
200
```

The shell has a `.scanstats` command that reports, per plan node, how many rows a statement actually visited. This library was not compiled with it, which is the usual state of a distribution build, and so the warning is the answer. The library has the same facility for a program through `sqlite3_stmt_scanstatus`, under the same build option.

So the honest summary for SQLite is the one from the whole module: there is no store of usage, there is the plan for one statement and the estimates for the planner, and if you want to know which of your indexes earn their keep you record that in the program that runs the statements. [[other-engines]] is where the three are compared properly.

## What to remember

Fifteen views carry these numbers: `pg_stat` for the activity counters and `pg_statio` for the blocks, times `all` and `sys` and `user`, times tables and indexes, plus three `xact` views for your own transaction.

A table has thirty columns, an index has nine, and the block view has eleven.

`pg_stat_user_tables.idx_scan` is not stored anywhere; it is a sum over the table's indexes, `last_idx_scan` is a max over them, and `idx_tup_fetch` is a sum over them plus the table's own counter.

Resetting a table with `pg_stat_reset_single_table_counters` therefore leaves `idx_scan` exactly where it was; to reset it, call the function on every `indexrelid` in `pg_index` for that table.

`seq_tup_read` is rows and not pages, and divided by `seq_scan` it is the average rows per scan, which is the number that says whether a sequential scan matters.

Parallel query counts one `seq_scan` per process, so a statement with two workers adds three.

A plain index scan credits `idx_tup_fetch` to the index; a bitmap scan credits it to the table, so on a server full of bitmap scans every index reports zero fetches and nothing is wrong.

An index-only scan moves `idx_tup_read` and never `idx_tup_fetch`, because it does not look at the table at all.

A bare `count` may be a sequential scan or an index-only scan depending on the sizes, so read the plan before concluding anything from `seq_scan`.

The write columns count rows and not statements, and a rolled back insert is still counted, because the server did the work.

`n_tup_hot_upd` needs an update that changes no indexed column and a page with room on it; `n_tup_newpage_upd` is the ones that had to start a new page, and a falling HOT fraction is a `fillfactor` problem.

The `xact` views are the only per session counters here, and they hold your transaction's own pending work until it ends.

`n_live_tup` is a number vacuum and analyze leave behind rather than a row count, so it reads zero after a reset until one of them runs again.

`n_dead_tup` can stay non-zero after a manual vacuum, because vacuum skips index cleanup on a table that is barely dirty and says so in its verbose output.

The four `total_` duration columns are new in version 18, and they are the only way to see what vacuum and analyze have cost.

An `idx_scan` of zero has three innocent explanations: the index belongs to a constraint, it is the child side of a foreign key, or a wider index is currently getting the scans.

A foreign key scans the parent's index on every insert into the child and the child's index on every delete from the parent, which is why the child index can be busy with nobody querying the child.

`pg_stat_database.stats_reset` moves when a single table is reset, so it says when something here was last reset and not how old a particular counter is.

MySQL has per session `Handler_read` counters where a full scan is `Handler_read_rnd_next` of rows plus one and an index lookup is one `Handler_read_key` and one `Handler_read_next` per row.

MySQL's `sys.schema_redundant_indexes` works with the performance schema off because it reads definitions, while `schema_unused_indexes` and the full scan views need it and return nothing here.

`information_schema.TABLES.TABLE_ROWS` is an estimate in InnoDB, like `reltuples`, and MySQL has nothing that is maintained the way `n_live_tup` is.

SQLite answers one statement at a time with `SCAN` against `SEARCH` in `EXPLAIN QUERY PLAN`, keeps the planner's estimates in `sqlite_stat1` after an `analyze`, and needs a build option for `.scanstats`, which this library does not have.

```quiz
id: ti-q1
question: You call pg_stat_reset_single_table_counters on a table with two indexes and then read pg_stat_user_tables. Which column has not changed?
options:
  - text: idx_scan, because it is a sum over the table's indexes and they were not reset.
    correct: true
  - text: seq_scan, because sequential scan counters are server wide.
    why: There is nothing server wide about it. The table's own counters, sequential scans included, go to zero.
  - text: n_live_tup, because only vacuum can change it.
    why: The reset sets it to zero as well, which is why a table can report no live rows right after a reset. Vacuum is what puts a number back.
  - text: None of them, because the function resets the whole row.
    why: It resets the table's own entry. Three of the columns in that view are computed from the index entries, which have their own OIDs.
explain: The view definition computes idx_scan as a sum over pg_index. Resetting the table cannot touch numbers that live in the indexes.
```
```quiz
id: ti-q2
question: A query reads two hundred rows through a bitmap index scan. What do the counters show?
options:
  - text: The index gets a scan and two hundred idx_tup_read, and the two hundred fetches are credited to the table.
    correct: true
  - text: The index gets a scan and two hundred fetches, like any other index scan.
    why: A bitmap scan does not fetch rows through the index. It builds a bitmap of pages, and the heap scan node above it reads them, so the index's idx_tup_fetch stays at zero.
  - text: Nothing moves, because a bitmap scan is not an index scan.
    why: The bitmap index scan is still a scan of the index, and both idx_scan and idx_tup_read record it.
  - text: seq_scan goes up, because the heap fetches are sequential.
    why: Reading a set of pages from a bitmap is not a sequential scan and is never counted as one.
explain: pg_stat_user_tables.idx_tup_fetch adds the table's own tuples-fetched counter to the sum over the indexes, which is where bitmap heap fetches land.
```
```quiz
id: ti-q3
question: On a server that uses parallel query, one statement scans a table with two workers. What does seq_scan go up by?
options:
  - text: Three, one for each process that scanned.
    correct: true
  - text: One, because it was one statement.
    why: The counter counts scans of the relation, and each process that opens a scan is counted. One statement can add several.
  - text: Two, because the leader does not scan.
    why: The leader takes part by default, which is what parallel_leader_participation controls, so three processes scanned.
  - text: One, and seq_tup_read goes up by three times the table.
    why: It is the other way round. The scan count is per process and the row count is the table, counted once, because the processes divided the rows between them.
explain: Divide seq_tup_read by seq_scan on a server with parallel query and you get the rows per process, which is not the rows a statement read.
```
```quiz
id: ti-q4
question: An index on a large table reports idx_scan of zero. Which of these means it cannot simply be dropped?
options:
  - text: Any of three things, that it belongs to a constraint, that it is the child side of a foreign key, or that a wider index is getting the scans.
    correct: true
  - text: Nothing; zero scans means the planner has never chosen it and it is safe to drop.
    why: The counter only records scans that a query started. Constraint enforcement and foreign key checks do not appear in it, and a redundant index can take the scans a narrower one would have had.
  - text: Only that it belongs to a constraint, since the other two cases do show up as scans.
    why: A foreign key check on the child side does increment the child index, but a unique constraint's check does not, and a shadowed index shows zero by definition.
  - text: Only that the table is large, because the planner avoids indexes on large tables.
    why: Size is a reason the planner might prefer an index, not avoid one. It has nothing to do with whether the counter can be trusted.
explain: Three innocent explanations, and all three leave the same zero in the same column.
```
```quiz
id: ti-q5
question: A table was built with the default fillfactor and every page is full. One hundred updates change a column that no index covers. What do the update columns show?
options:
  - text: n_tup_upd of one hundred, n_tup_hot_upd of zero and n_tup_newpage_upd of one hundred.
    correct: true
  - text: All three at one hundred, because an unindexed update is always HOT.
    why: Not changing an indexed column is only half of what a HOT update needs. The other half is room on the page, and there is none.
  - text: n_tup_upd of one hundred and nothing else, because the other two are only for indexed columns.
    why: Both columns are about where the new row version went. One of them records every update that had to start a new page, which is all of these.
  - text: n_tup_upd of two hundred, because an update is a delete and an insert.
    why: n_tup_upd counts updated rows, once each. The delete and insert view of it shows up in n_dead_tup, not here.
explain: HOT needs an unindexed update and free space on the page. With fillfactor at a hundred, the second condition fails for everything.
```
```quiz
id: ti-q6
question: A transaction inserts a row and rolls back. What does n_tup_ins show afterwards?
options:
  - text: One, because the server did the work whether or not the transaction kept it.
    correct: true
  - text: Zero, because the insert was undone.
    why: The counters record work and not outcomes. The row was written and the index entries were made, and vacuum still has to clean up after it.
  - text: Zero, because the pending counters are discarded when a transaction aborts.
    why: The xact views hold the pending count during the transaction and the main view receives it when the transaction ends, committed or not.
  - text: One, but only in pg_stat_xact_user_tables.
    why: That view is empty once the transaction is over. The main view is where the count ends up.
explain: A large gap between n_tup_ins and the rows you can see is a server doing a lot of rolling back.
```
```quiz
id: ti-q7
question: Two tables both report a seq_scan of two. One read ten rows in total and the other read two hundred thousand. Which number separates them?
options:
  - text: seq_tup_read, and dividing it by seq_scan gives the rows an average scan read.
    correct: true
  - text: last_seq_scan, because the busy one was scanned more recently.
    why: That column is a timestamp of the most recent scan and says nothing about how much was read.
  - text: idx_scan, because the small table would have used an index.
    why: A five row table is scanned on purpose and has no reason to use an index. The index counters say nothing about the size of a sequential scan.
  - text: Nothing in these views; you need the statement view.
    why: The statement view tells you which statement did it, which is the next question. The size of the scan is right here.
explain: Rank by rows read, not by scans, and keep the table size in the same query so that a tiny table does not look like a problem.
```
```quiz
id: ti-q8
question: With the performance schema off, which of MySQL's sys views still answers a question about indexes?
options:
  - text: schema_redundant_indexes, because it compares index definitions rather than reading counters.
    correct: true
  - text: schema_unused_indexes, because unused means never instrumented.
    why: It reads the performance schema's table io waits. With the instrumentation off it returns no rows, which looks like having no unused indexes.
  - text: schema_tables_with_full_table_scans, because full scans are counted by the handler variables.
    why: The handler variables are separate from that view, which reads the performance schema and is empty here.
  - text: None of them, because every sys view needs it.
    why: Most do. The redundant index view is built from information_schema.statistics and works on any server.
explain: An empty answer from a sys view is not evidence. Check performance_schema first, and know which views do not need it.
```
```quiz
id: ti-q9
question: What does SQLite's sqlite_stat1 contain after an analyze?
options:
  - text: The planner's estimates of the row count and the rows per distinct value, with nothing about usage.
    correct: true
  - text: How many times each index has been used since the file was created.
    why: SQLite keeps no usage counters anywhere, because there is no server for them to accumulate in.
  - text: The plan of the last statement that ran.
    why: That is what EXPLAIN QUERY PLAN prints, per statement, and it is not stored.
  - text: Nothing until the database is vacuumed.
    why: The table is created by analyze, and vacuum has nothing to do with it.
explain: Estimates, not usage. A stale sqlite_stat1 gives bad plans, which is why analyze matters more there than counters do.
```
```mistakes
- claim: Resetting a table's counters resets its indexes too.
  fix: It resets one relation. The table's `idx_scan` is a sum over the index entries, so it does not budge. Reset each `indexrelid` from `pg_index`.
- claim: An index with `idx_scan = 0` is not being used and can be dropped.
  fix: It may be enforcing a constraint, it may be the child side of a foreign key, or a wider index may be taking the scans. Check all three, and check when the counters were last reset.
- claim: Every index scan increments the index's `idx_tup_fetch`.
  fix: A bitmap scan does not. The fetches are credited to the table, which is why that column is zero on a server whose plans are mostly bitmap scans.
- claim: `seq_scan` is the number of statements that read the table whole.
  fix: It is the number of scans, and a parallel query opens one per process. It also counts the scans the planner was right to choose.
- claim: `n_live_tup` is the number of rows in the table.
  fix: It is what the last vacuum or analyze left behind, and a reset sets it to zero. For a count, count.
- claim: `n_dead_tup` goes to zero after a manual vacuum.
  fix: Vacuum skips index cleanup on a barely dirty table and leaves the dead line pointers, which it reports in its verbose output. The number can stay put for a reason that is not a stuck transaction.
- claim: A rolled back transaction leaves the write counters alone.
  fix: The insert is counted, because it happened. The counters measure work, not what survived.
- claim: `pg_stat_database.stats_reset` tells you how long a table's counters have been accumulating.
  fix: It moves when any single table is reset. If you plan to act on a counter, record when you reset it yourself.
- claim: MySQL has no way to find unused indexes without the performance schema.
  fix: It has no way to find unused ones, but `sys.schema_redundant_indexes` finds the ones another index already covers, from the definitions alone.
- claim: SQLite's `sqlite_stat1` shows which indexes are being used.
  fix: It holds the planner's row estimates. SQLite has no usage counters at all; the plan of one statement is as close as it gets.
```
```task
id: ti-move-the-counters
title: "Make each counter move"
goal: |
  A table of fifty thousand rows called `tio_a`, with an index on `amount`, is built for you and every counter on it and on its two indexes has been reset.

  Run three statements in this order and read the counters after each one. Write four files.

  1. `widths.txt` -- the line `30 9`, the number of columns in `pg_stat_user_tables` and in `pg_stat_user_indexes`, taken from the catalog rather than typed.
  2. `seq.txt` -- after `select sum(length(note)) from tio_a`, the table's `seq_scan` and `seq_tup_read` on one line separated by a space.
  3. `only.txt` -- after `select count(*) from tio_a where amount = 7`, the `idx_scan` and `idx_tup_read` and `idx_tup_fetch` of `tio_a_amount` on one line separated by spaces.
  4. `bitmap.txt` -- after `select sum(length(note)) from tio_a where amount = 7`, the table's `idx_tup_fetch` and then that index's `idx_tup_fetch`, on one line separated by a space.
folder: /home/learner/lab/ti-lab/one
setup: |
  mkdir -p /home/learner/lab/ti-lab/one
  psql -q -c "set client_min_messages = warning" -c "drop table if exists tio_a cascade" -c "create table tio_a (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into tio_a select n, n % 1000, 'row ' || n from generate_series(1, 50000) as g (n)" -c "create index tio_a_amount on tio_a (amount)" -c "vacuum (analyze) tio_a"
  psql -q -tAc "select count(pg_stat_reset_single_table_counters(c.oid)) from pg_class c where c.relname like 'tio#_a%' escape '#' and c.relkind in ('r', 'i')" > /dev/null
hints:
  - 'The column counts are in information_schema.columns, one query per view or one query with a group by.'
  - 'psql -tAq and a concatenation with a space in the middle gives you one line with no decoration.'
  - 'The last file wants one number from the table view and one from the index view; two scalar subqueries in one select is the shortest way.'
checks:
  - name: how wide the two views are
    run: cd /home/learner/lab/ti-lab/one && test -s widths.txt && cat widths.txt
    expect: |
      30 9
  - name: one sequential scan of the whole table
    run: cd /home/learner/lab/ti-lab/one && test -s seq.txt && cat seq.txt
    expect: |
      1 50000
  - name: an index only scan reads and does not fetch
    run: cd /home/learner/lab/ti-lab/one && test -s only.txt && cat only.txt
    expect: |
      1 50 0
  - name: and a bitmap scan fetches without the index
    run: cd /home/learner/lab/ti-lab/one && test -s bitmap.txt && cat bitmap.txt
    expect: |
      50 0
solution: |
  cd /home/learner/lab/ti-lab/one
  rm -f widths.txt seq.txt only.txt bitmap.txt
  psql -tAq -c "select (select count(*) from information_schema.columns where table_name = 'pg_stat_user_tables') || ' ' || (select count(*) from information_schema.columns where table_name = 'pg_stat_user_indexes')" > widths.txt
  psql -q -c "select sum(length(note)) from tio_a" > /dev/null
  psql -tAq -c "select seq_scan || ' ' || seq_tup_read from pg_stat_user_tables where relname = 'tio_a'" > seq.txt
  psql -q -c "select count(*) from tio_a where amount = 7" > /dev/null
  psql -tAq -c "select idx_scan || ' ' || idx_tup_read || ' ' || idx_tup_fetch from pg_stat_user_indexes where indexrelname = 'tio_a_amount'" > only.txt
  psql -q -c "select sum(length(note)) from tio_a where amount = 7" > /dev/null
  psql -tAq -c "select (select idx_tup_fetch from pg_stat_user_tables where relname = 'tio_a') || ' ' || (select idx_tup_fetch from pg_stat_user_indexes where indexrelname = 'tio_a_amount')" > bitmap.txt
```
```task
id: ti-reset-properly
title: "Reset a table, and then reset it properly"
goal: |
  A table called `tir_a` with an index on `amount` is built for you, and every counter on it and its indexes is at zero.

  Give it one sequential scan and two index scans, then reset it twice, the wrong way and then the right way. Write four files, each holding the table's `seq_scan` and `idx_scan` on one line separated by a space, except the third.

  1. `after.txt` -- after `select sum(length(note)) from tir_a`, then `select note from tir_a where id = 7`, then `select count(*) from tir_a where amount = 7`.
  2. `table.txt` -- after calling `pg_stat_reset_single_table_counters` on the table.
  3. `indexes.txt` -- the number the per-index reset reports, which is how many indexes it reset.
  4. `zero.txt` -- after that reset.
folder: /home/learner/lab/ti-lab/two
setup: |
  mkdir -p /home/learner/lab/ti-lab/two
  psql -q -c "set client_min_messages = warning" -c "drop table if exists tir_a cascade" -c "create table tir_a (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into tir_a select n, n % 1000, 'row ' || n from generate_series(1, 50000) as g (n)" -c "create index tir_a_amount on tir_a (amount)" -c "vacuum (analyze) tir_a"
  psql -q -tAc "select count(pg_stat_reset_single_table_counters(c.oid)) from pg_class c where c.relname like 'tir#_a%' escape '#' and c.relkind in ('r', 'i')" > /dev/null
hints:
  - 'The lookup by id and the count by amount are one index scan each, on two different indexes.'
  - 'The function takes a regclass, so a quoted table name with a cast is enough, and it returns nothing worth keeping.'
  - 'For the third file, count the function calls over pg_index filtered by indrelid, and let the count be the answer.'
checks:
  - name: three statements, three scans
    run: cd /home/learner/lab/ti-lab/two && test -s after.txt && cat after.txt
    expect: |
      1 2
  - name: the table reset leaves the index scans
    run: cd /home/learner/lab/ti-lab/two && test -s table.txt && cat table.txt
    expect: |
      0 2
  - name: two indexes to reset
    run: cd /home/learner/lab/ti-lab/two && test -s indexes.txt && cat indexes.txt
    expect: |
      2
  - name: and now it is really zero
    run: cd /home/learner/lab/ti-lab/two && test -s zero.txt && cat zero.txt
    expect: |
      0 0
solution: |
  cd /home/learner/lab/ti-lab/two
  rm -f after.txt table.txt indexes.txt zero.txt
  psql -q -c "select sum(length(note)) from tir_a" -c "select note from tir_a where id = 7" -c "select count(*) from tir_a where amount = 7" > /dev/null
  psql -tAq -c "select seq_scan || ' ' || idx_scan from pg_stat_user_tables where relname = 'tir_a'" > after.txt
  psql -q -tAc "select pg_stat_reset_single_table_counters('tir_a'::regclass)" > /dev/null
  psql -tAq -c "select seq_scan || ' ' || idx_scan from pg_stat_user_tables where relname = 'tir_a'" > table.txt
  psql -tAq -c "select count(pg_stat_reset_single_table_counters(indexrelid)) from pg_index where indrelid = 'tir_a'::regclass" > indexes.txt
  psql -tAq -c "select seq_scan || ' ' || idx_scan from pg_stat_user_tables where relname = 'tir_a'" > zero.txt
```
```task
id: ti-what-not-to-drop
title: "Three indexes you must not drop"
goal: |
  A parent table `tid_p` of fifty thousand rows with an index on `amount`, a child table `tid_k` of five hundred rows with a foreign key and an index on the referencing column, and a MySQL table `tid_m` with two overlapping indexes are built for you. Every PostgreSQL counter involved is at zero.

  Produce the evidence for each of the three reasons an index with no scans is not droppable. Write four files.

  1. `child.txt` -- the `idx_scan` of `tid_k_a_id` before and after `delete from tid_p where id = 40000`, on one line separated by a space.
  2. `constraint.txt` -- the one line beginning with ERROR that `drop index tid_k_pkey` prints.
  3. `stolen.txt` -- after adding a unique index on `(id, amount)` called `tid_p_id_amount`, resetting every index of `tid_p`, and running `select amount from tid_p where id = 7`, the name and `idx_scan` of each of the three indexes, one per line in alphabetical order, separated by a space.
  4. `mysql.txt` -- the redundant index and the dominant index of `tid_m` as MySQL names them, on one line separated by a space.
folder: /home/learner/lab/ti-lab/three
setup: |
  mkdir -p /home/learner/lab/ti-lab/three
  psql -q -c "set client_min_messages = warning" -c "drop table if exists tid_k, tid_p cascade" -c "create table tid_p (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into tid_p select n, n % 1000, 'row ' || n from generate_series(1, 50000) as g (n)" -c "create table tid_k (id bigint primary key, a_id bigint not null references tid_p (id)) with (autovacuum_enabled = off)" -c "create index tid_k_a_id on tid_k (a_id)" -c "insert into tid_k select n, n from generate_series(1, 500) as g (n)" -c "create index tid_p_amount on tid_p (amount)" -c "vacuum (analyze) tid_p, tid_k"
  psql -q -tAc "select count(pg_stat_reset_single_table_counters(c.oid)) from pg_class c where c.relname like 'tid#_%' escape '#' and c.relkind in ('r', 'i')" > /dev/null
  mysql learner -N -B -e "set session cte_max_recursion_depth = 1000000; drop table if exists tid_m; create table tid_m (id bigint primary key, amount int not null, key tid_m_amount (amount), key tid_m_amount_id (amount, id)); insert into tid_m select n, n % 100 from (with recursive s (n) as (select 1 union all select n + 1 from s where n < 1000) select n from s) g" > /dev/null
hints:
  - 'Nothing queries the child table, so its index can only be moved by something that touches the parent.'
  - 'The drop fails rather than printing a warning, so keep the standard error and take the first line.'
  - 'The MySQL answer is one row from a sys view that needs no instrumentation, and -N -B gives it to you without decoration.'
checks:
  - name: the child index before and after a parent delete
    run: cd /home/learner/lab/ti-lab/three && test -s child.txt && cat child.txt
    expect: |
      0 1
  - name: the index a constraint owns
    run: cd /home/learner/lab/ti-lab/three && test -s constraint.txt && cat constraint.txt
    expect: |
      ERROR:  cannot drop index tid_k_pkey because constraint tid_k_pkey on table tid_k requires it
  - name: the wider index takes the scans
    run: cd /home/learner/lab/ti-lab/three && test -s stolen.txt && cat stolen.txt
    expect: |
      tid_p_amount 0
      tid_p_id_amount 1
      tid_p_pkey 0
  - name: and what mysql calls redundant
    run: cd /home/learner/lab/ti-lab/three && test -s mysql.txt && cat mysql.txt
    expect: |
      tid_m_amount tid_m_amount_id
solution: |
  cd /home/learner/lab/ti-lab/three
  rm -f child.txt constraint.txt stolen.txt mysql.txt
  BEFORE=$(psql -tAq -c "select idx_scan from pg_stat_user_indexes where indexrelname = 'tid_k_a_id'")
  psql -q -c "delete from tid_p where id = 40000" > /dev/null
  echo "$BEFORE $(psql -tAq -c "select idx_scan from pg_stat_user_indexes where indexrelname = 'tid_k_a_id'")" > child.txt
  psql -c "drop index tid_k_pkey" 2>&1 | grep '^ERROR' > constraint.txt
  psql -q -c "create unique index tid_p_id_amount on tid_p (id, amount)" > /dev/null
  psql -q -tAc "select count(pg_stat_reset_single_table_counters(indexrelid)) from pg_index where indrelid = 'tid_p'::regclass" > /dev/null
  psql -q -c "select amount from tid_p where id = 7" > /dev/null
  psql -tAq -c "select indexrelname || ' ' || idx_scan from pg_stat_user_indexes where relname = 'tid_p' order by indexrelname" > stolen.txt
  mysql learner -N -B -e "select concat(redundant_index_name, ' ', dominant_index_name) from sys.schema_redundant_indexes where table_name = 'tid_m'" > mysql.txt
```
