---
id: parallel-query
title: "Parallel query"
summary: "The four nodes of a parallel plan and what each one means, the difference between workers planned and workers launched, the five settings and one storage parameter that decide the number, and the things that quietly make a query serial again."
minutes: 50
objectives:
  - Read Gather, Gather Merge and the parallel-aware scan under them
  - Tell workers planned from workers launched, and say what each one depends on
  - Divide a per-loop row count by the loop count to get the real total
  - Change the worker count from the settings, from the table, or not at all
  - Name what makes a query serial again, including one that surprises people
---

A parallel plan is the server deciding that one query is worth several processes. The leader starts background workers, they scan different parts of the table at the same time, and their partial answers come back up a single node. Everything you need to read that plan is in four node names and two numbers.

This lesson is about reading the plan and setting the worker count. The deeper arrangements, and what JIT compilation adds, are the subject of [[parallel-query-and-jit]].

## A table worth the trouble

```console runnable
$ psql -c "create table pz_e (id bigint not null, cust int not null, amount int not null, at date not null, note text not null) with (autovacuum_enabled = off)" -c "insert into pz_e select g, g % 1000, g % 500, date '2025-01-01' + ((g % 365) || ' days')::interval, 'row ' || g from generate_series(1, 1000000) g" -c "set default_statistics_target = 1000" -c "vacuum (analyze) pz_e" -c "select pg_size_pretty(pg_relation_size('pz_e')) as size, pg_relation_size('pz_e') / 8192 as pages, (select setting || ' ' || unit from pg_settings where name = 'min_parallel_table_scan_size') as threshold"
CREATE TABLE
INSERT 0 1000000
SET
VACUUM
 size  | pages | threshold 
-------+-------+-----------
 57 MB |  7353 | 1024 8kB
(1 row)
```

Fifty-seven megabytes and seven thousand pages, against a threshold of a thousand and twenty-four pages. A table smaller than that threshold is never scanned in parallel, whatever the settings say, which is why a parallel plan is something you meet on large tables and not on the ones you were testing with.

## The four nodes

```console runnable
$ psql -c "explain (costs off) select count(*) from pz_e"
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Seq Scan on pz_e
(5 rows)
```

Read it from the bottom. Parallel Seq Scan is a scan each process runs over a different part of the table, handing out pages as processes ask for them. Partial Aggregate counts what one process saw. Gather is the node where the leader collects whatever arrives, in whatever order it arrives. Finalize Aggregate adds the partial counts together.

Workers Planned is on the Gather, because the Gather is the node that starts them.

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from pz_e"
                                 QUERY PLAN                                  
-----------------------------------------------------------------------------
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=3.00 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Partial Aggregate (actual rows=1.00 loops=3)
               ->  Parallel Seq Scan on pz_e (actual rows=333333.33 loops=3)
(6 rows)
```

Two numbers to read. Workers Launched says what actually started, which is not always what was planned. And loops on the two lower nodes is three, not two, because the leader does a share of the scanning as well as the gathering.

## The row counts are per loop

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from pz_e where amount < 100"
                                 QUERY PLAN                                 
----------------------------------------------------------------------------
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=3.00 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Partial Aggregate (actual rows=1.00 loops=3)
               ->  Parallel Seq Scan on pz_e (actual rows=66666.67 loops=3)
                     Filter: (amount < 100)
                     Rows Removed by Filter: 266667
(8 rows)
```

The scan reports sixty-six thousand six hundred and sixty-six point six seven rows with loops of three. That is not the answer: it is the answer divided by the loops, because PostgreSQL prints a per-loop average on every node. Multiply by three and you have the two hundred thousand rows below a hundred, and the rows removed by the filter are reported as a per-loop figure too.

Getting this wrong is the most common mistake in reading a parallel plan, and it is worth saying out loud each time: the total is the printed rows times the loop count. [[explain-and-the-planner]] has the general rule, of which this is one case.

## The settings

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name in ('max_worker_processes', 'max_parallel_workers', 'max_parallel_workers_per_gather', 'max_parallel_maintenance_workers') order by name"
               name               | setting | unit |  context   
----------------------------------+---------+------+------------
 max_parallel_maintenance_workers | 2       |      | user
 max_parallel_workers             | 8       |      | user
 max_parallel_workers_per_gather  | 2       |      | user
 max_worker_processes             | 8       |      | postmaster
(4 rows)
```

Four numbers with different jobs.

`max_worker_processes` is the size of the server's whole background worker pool, shared with logical replication and extensions, and it is the only one of the four that needs a restart. `max_parallel_workers` is how much of that pool parallel query may use. `max_parallel_workers_per_gather` is how many one Gather node may ask for, which is the one you change in a session. `max_parallel_maintenance_workers` is the separate allowance for CREATE INDEX and VACUUM.

A query asking for more than any of these gets fewer. [[configuration]] covers what context means for each of them.

## How many workers

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select count(*) from pz_e"
SET
       QUERY PLAN       
------------------------
 Aggregate
   ->  Seq Scan on pz_e
(2 rows)
```

Zero per gather is how you turn the feature off for one query, and it is the quickest way to find out whether parallelism is what is making something fast. The plan is an ordinary aggregate over an ordinary scan.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 8" -c "explain (costs off) select count(*) from pz_e"
SET
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Seq Scan on pz_e
(5 rows)
```

Eight per gather got two workers, so the ceiling was not what decided the number. The planner works it out from the size of the table: one worker to start with, and another every time the table is three times larger than the last threshold, starting from `min_parallel_table_scan_size`.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 8" -c "set min_parallel_table_scan_size = '1MB'" -c "explain (costs off) select count(*) from pz_e"
SET
SET
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 4
         ->  Partial Aggregate
               ->  Parallel Seq Scan on pz_e
(5 rows)
```

Drop the threshold to a megabyte and the same table gets four workers, because the same arithmetic over a smaller starting point reaches further. The formula is worth knowing because it explains the thing people find odd, which is that doubling the table does not double the workers. It is a logarithm, deliberately.

## The number the table carries

```console runnable
$ psql -c "alter table pz_e set (parallel_workers = 4)" -c "set max_parallel_workers_per_gather = 8" -c "explain (costs off) select count(*) from pz_e"
ALTER TABLE
SET
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 4
         ->  Partial Aggregate
               ->  Parallel Seq Scan on pz_e
(5 rows)
```

A table can carry the answer itself. With `parallel_workers` set on the table, the planner skips the arithmetic and uses the number, still capped by the per-gather ceiling.

```console runnable
$ psql -c "alter table pz_e set (parallel_workers = 1)" -c "explain (costs off) select count(*) from pz_e"
ALTER TABLE
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 1
         ->  Partial Aggregate
               ->  Parallel Seq Scan on pz_e
(5 rows)
```

Including downwards. A large table with the parameter set to one gets one worker, which is how you keep a particular table from eating the pool without changing anything globally.

```console runnable
$ psql -c "alter table pz_e reset (parallel_workers)" -c "select reloptions from pg_class where relname = 'pz_e'"
ALTER TABLE
        reloptions        
--------------------------
 {autovacuum_enabled=off}
(1 row)
```

Resetting it puts the table back in the hands of the formula, and the parameter is gone from the table's options.

## Planned against launched

```console runnable
$ psql -c "set max_parallel_workers = 0" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from pz_e"
SET
                                  QUERY PLAN                                  
------------------------------------------------------------------------------
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=1.00 loops=1)
         Workers Planned: 2
         Workers Launched: 0
         ->  Partial Aggregate (actual rows=1.00 loops=1)
               ->  Parallel Seq Scan on pz_e (actual rows=1000000.00 loops=1)
(6 rows)
```

This is the one to recognise. Two workers planned, none launched, and the loops are one, because the leader did the whole scan on its own. The plan is still the parallel plan: the node names, the Partial Aggregate and the Finalize Aggregate are all there, and nothing went wrong.

The number is a request. If the pool has nothing left to give, the Gather starts fewer workers, or none, and the query runs anyway. Here the pool was set to zero to make it happen on purpose; in production it happens when several parallel queries run at once, and a plan whose launched number is habitually below its planned number is a server asking for a larger `max_parallel_workers` or fewer parallel queries. [[monitoring]] has where to watch it.

## The leader's share

```console runnable
$ psql -c "set parallel_leader_participation = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from pz_e"
SET
                                 QUERY PLAN                                  
-----------------------------------------------------------------------------
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=2.00 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Partial Aggregate (actual rows=1.00 loops=2)
               ->  Parallel Seq Scan on pz_e (actual rows=500000.00 loops=2)
(6 rows)
```

With leader participation off, the loops drop to two and each worker scans half the table instead of a third. The leader now only gathers.

The setting is there for a reason that is easy to miss: the leader cannot gather while it is scanning, so on a query that returns many rows through the Gather, a leader that is busy scanning slows everyone down. On an aggregate like this one, where almost nothing comes back through the Gather, letting the leader scan is free work.

## The costs that decide whether to bother

```console runnable
$ psql -c "set parallel_setup_cost = 100000000" -c "explain (costs off) select count(*) from pz_e"
SET
       QUERY PLAN       
------------------------
 Aggregate
   ->  Seq Scan on pz_e
(2 rows)
```

`parallel_setup_cost` is the planner's estimate of what starting workers costs, and it exists to stop the server parallelizing a query that would have finished first. Make it absurd and every parallel plan loses on cost.

```console runnable
$ psql -c "set parallel_tuple_cost = 10" -c "explain (costs off) select cust, count(*) from pz_e group by cust"
SET
       QUERY PLAN       
------------------------
 HashAggregate
   Group Key: cust
   ->  Seq Scan on pz_e
(3 rows)
```

`parallel_tuple_cost` is charged per row passed from a worker to the leader. Raise it and plans that send many rows through the Gather go serial while aggregates, which send almost nothing, stay parallel. These two settings are the whole of how the planner decides whether parallelism is worth it, and the reason a query over a large table sometimes goes serial is that it would have sent too much through the Gather.

## Gather Merge

```console runnable
$ psql -c "explain (costs off) select id from pz_e order by amount limit 100"
                 QUERY PLAN                  
---------------------------------------------
 Limit
   ->  Gather Merge
         Workers Planned: 2
         ->  Sort
               Sort Key: amount
               ->  Parallel Seq Scan on pz_e
(6 rows)
```

Gather is unordered. When the rows have to come back in order, the plan uses Gather Merge instead, which merges already-sorted streams from each process. The Sort is below the Gather Merge, so each process sorts its own part and the leader only merges, which is far less work than sorting everything in one place.

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off, buffers off) select cust, count(*) from pz_e group by cust"
                                    QUERY PLAN                                     
-----------------------------------------------------------------------------------
 Finalize GroupAggregate (actual rows=1000.00 loops=1)
   Group Key: cust
   ->  Gather Merge (actual rows=3000.00 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Sort (actual rows=1000.00 loops=3)
               Sort Key: cust
               Sort Method: quicksort  Memory: 56kB
               Worker 0:  Sort Method: quicksort  Memory: 56kB
               Worker 1:  Sort Method: quicksort  Memory: 56kB
               ->  Partial HashAggregate (actual rows=1000.00 loops=3)
                     Group Key: cust
                     Batches: 1  Memory Usage: 121kB
                     Worker 0:  Batches: 1  Memory Usage: 121kB
                     Worker 1:  Batches: 1  Memory Usage: 121kB
                     ->  Parallel Seq Scan on pz_e (actual rows=333333.33 loops=3)
(16 rows)
```

The two-stage pattern in full. Each process hashes its own third of the rows into a thousand groups, sorts those groups, and the leader merges three sorted streams of a thousand and adds up the counts for each key. Three thousand rows arriving at the Gather Merge, a thousand coming out of the Finalize, and the per-worker lines showing each process doing the same amount of work.

## What makes a query serial again

```console runnable
$ psql -c "create function pz_bump(n int) returns int language plpgsql as \$\$ begin return n + 1; end \$\$" -c "select proname, proparallel from pg_proc where proname = 'pz_bump'"
CREATE FUNCTION
 proname | proparallel 
---------+-------------
 pz_bump | u
(1 row)
```

Every function has a parallel safety marking, and a function you write gets the cautious one unless you say otherwise. The letter here is u for unsafe.

```console runnable
$ psql -c "explain (costs off) select count(*) from pz_e where pz_bump(amount) > 400"
               QUERY PLAN                
-----------------------------------------
 Aggregate
   ->  Seq Scan on pz_e
         Filter: (pz_bump(amount) > 400)
(3 rows)
```

One unsafe function in the WHERE clause and the plan is serial. The server has no way to know whether your function writes to a table, reads a sequence or depends on session state, so it refuses to run it in a worker at all.

```console runnable
$ psql -c "alter function pz_bump(int) parallel safe" -c "explain (costs off) select count(*) from pz_e where pz_bump(amount) > 400"
ALTER FUNCTION
                     QUERY PLAN                      
-----------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Seq Scan on pz_e
                     Filter: (pz_bump(amount) > 400)
(6 rows)
```

Mark it safe and the parallel plan comes back. This is the most common reason a query over a large table will not go parallel, and it is invisible unless you know to look: the plan shows nothing about safety, it is simply serial. The declaration and what each marking promises are covered in [[functions-and-procedures]]; the short version is that safe means the function does not write, does not depend on session state, and does not care which process runs it.

## A partitioned table

```console runnable
$ psql -c "create table pz_p (id bigint not null, at date not null, amount int not null, note text not null) partition by range (at)" -c "create table pz_p1 partition of pz_p for values from ('2025-01-01') to ('2025-02-01')" -c "create table pz_p2 partition of pz_p for values from ('2025-02-01') to ('2025-03-01')" -c "create table pz_p3 partition of pz_p for values from ('2025-03-01') to ('2025-04-01')" -c "insert into pz_p select g, date '2025-01-01' + ((g % 90) || ' days')::interval, g % 500, 'row ' || g from generate_series(1, 900000) g" -c "vacuum (analyze) pz_p" -c "select count(*) || ' rows over three partitions' from pz_p"
CREATE TABLE
CREATE TABLE
CREATE TABLE
CREATE TABLE
INSERT 0 900000
VACUUM
             ?column?              
-----------------------------------
 900000 rows over three partitions
(1 row)
```

```console runnable
$ psql -c "explain (costs off) select count(*) from pz_p"
                        QUERY PLAN                         
-----------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Append
                     ->  Parallel Seq Scan on pz_p1 pz_p_1
                     ->  Parallel Seq Scan on pz_p3 pz_p_3
                     ->  Parallel Seq Scan on pz_p2 pz_p_2
(8 rows)
```

Parallel Append is the version of Append that hands whole partitions out to processes, so one process can be reading January while another reads March. The three scans are parallel-aware as well, which means two processes can also share one partition.

```console runnable
$ psql -c "explain (costs off) select count(*) from pz_p where at >= date '2025-02-01'"
                          QUERY PLAN                          
--------------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Append
                     ->  Parallel Seq Scan on pz_p3 pz_p_2
                           Filter: (at >= '2025-02-01'::date)
                     ->  Parallel Seq Scan on pz_p2 pz_p_1
                           Filter: (at >= '2025-02-01'::date)
(9 rows)
```

Pruning and parallelism compose. One partition is gone from the plan and the other two are still shared out.

```console runnable
$ psql -c "set enable_parallel_append = off" -c "explain (costs off) select count(*) from pz_p"
SET
                        QUERY PLAN                         
-----------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 1
         ->  Partial Aggregate
               ->  Append
                     ->  Parallel Seq Scan on pz_p1 pz_p_1
                     ->  Parallel Seq Scan on pz_p2 pz_p_2
                     ->  Parallel Seq Scan on pz_p3 pz_p_3
(8 rows)
```

With Parallel Append turned off you can see what it buys. A plain Append under a Gather makes each process walk every partition in turn, and the planner asks for fewer workers because the plan is worth less. The setting is on by default and there is no reason to change it; it is here because turning it off is the clearest way to see what it does.

## A parallel join

```console runnable
$ psql -c "explain (costs off) select count(*) from pz_e e join pz_p p on p.id = e.id"
                             QUERY PLAN                             
--------------------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Hash Join
                     Hash Cond: (e.id = p.id)
                     ->  Parallel Seq Scan on pz_e e
                     ->  Parallel Hash
                           ->  Parallel Append
                                 ->  Parallel Seq Scan on pz_p1 p_1
                                 ->  Parallel Seq Scan on pz_p3 p_3
                                 ->  Parallel Seq Scan on pz_p2 p_2
(12 rows)
```

Two parallel scans under a join, with Parallel Hash as the node that builds one shared hash table that every process reads. The alternative, which older versions did and this plan does not, is a hash table per process built from a full scan of the inner side by each of them.

What to notice in the shape is that the parallelism is below the join, not around it. One Gather sits at the top, and everything beneath it happens in every process.

## Writes

```console runnable
$ psql -c "create table pz_x (amount int not null, note text not null)" -c "explain (costs off) insert into pz_x select amount, note from pz_e where amount < 10"
CREATE TABLE
          QUERY PLAN           
-------------------------------
 Insert on pz_x
   ->  Seq Scan on pz_e
         Filter: (amount < 10)
(3 rows)
```

The Insert is above the scan and the scan is serial. A plain INSERT with a SELECT inside it does not use parallel workers for either half, which is worth knowing when a bulk load is slower than the SELECT that feeds it.

```console runnable
$ psql -c "explain (costs off) create table pz_y as select amount, note from pz_e where amount < 10"
           QUERY PLAN            
---------------------------------
 Gather
   Workers Planned: 2
   ->  Parallel Seq Scan on pz_e
         Filter: (amount < 10)
(4 rows)
```

CREATE TABLE AS is the exception. The same SELECT, this time with a parallel plan under a Gather, because the server knows the target table is new and nobody can see it yet. If you have a slow INSERT with a SELECT inside it and the target is a staging table, that is the rewrite.

## Forcing it

```console runnable
$ psql -c "explain (costs off) select count(*) from pz_x"
       QUERY PLAN       
------------------------
 Aggregate
   ->  Seq Scan on pz_x
(2 rows)
```

A small table gets a serial plan, as it should.

```console runnable
$ psql -c "set debug_parallel_query = on" -c "explain (costs off) select count(*) from pz_x"
SET
          QUERY PLAN          
------------------------------
 Gather
   Workers Planned: 1
   Single Copy: true
   ->  Aggregate
         ->  Seq Scan on pz_x
(5 rows)
```

`debug_parallel_query` puts a Gather over almost any plan and the Single Copy line says that one worker runs the whole thing with no sharing. The point of it is not speed, which it ruins, but to find out whether a function or a query is really parallel safe, because running the plan in a worker is what surfaces the problem. It is a testing setting and belongs nowhere near a production server.

## The pool is shared

```console runnable
$ psql -c "select current_setting('max_parallel_workers') as pool, count(*) || ' parallel workers running now' from pg_stat_activity where backend_type = 'parallel worker'"
 pool |            ?column?            
------+--------------------------------
 8    | 0 parallel workers running now
(1 row)
```

The pool is a server-wide number and the workers running right now are visible as backends of their own. Two things follow: a report with eight parallel queries can starve the ninth down to no workers at all, and a connection count that looks safe can become three times as many processes under load.

## MySQL

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 300000; create table pz_m (id int primary key, amount int not null, note varchar(32) not null) engine = innodb; insert into pz_m select seq, seq % 500, concat('row ', seq) from (with recursive s (seq) as (select 1 union all select seq + 1 from s where seq < 200000) select seq from s) g; analyze table pz_m;" 2>&1 | tail -1
learner.pz_m	analyze	status	OK
```

```console runnable
$ mysql learner -B --raw -e "show variables like 'innodb_parallel_read_threads'; select count(*) from pz_m; set session innodb_parallel_read_threads = 1; select count(*) from pz_m;"
Variable_name	Value
innodb_parallel_read_threads	4
count(*)
200000
count(*)
200000
```

MySQL's parallelism is narrower and needs no plan reading, because there is nothing in the plan to read. `innodb_parallel_read_threads` sets how many threads InnoDB may use to read a clustered index, and the operations that use it are counting rows and checking a table. The count is the same either way, which is the point: the setting changes how the work is divided, not what the answer is.

```console runnable
$ mysql learner -B --raw -e "explain format=tree select count(*) from pz_m"
EXPLAIN
-> Count rows in pz_m
```

And the plan says nothing about it. There is no Gather node, no worker count and no way to tell from EXPLAIN whether the read was divided, which is a real difference from PostgreSQL rather than a cosmetic one. What you get instead is a setting that applies to the operations that support it, with no per-query control and nothing to read afterwards.

## SQLite

```console runnable
$ sqlite3 pz.db "create table t (id integer primary key, amount int not null); insert into t (id, amount) select value, value % 500 from generate_series(1, 200000); select count(*) || ' rows' from t;"
200000 rows
```

```console runnable
$ sqlite3 pz.db "pragma threads; pragma threads = 4; pragma threads;"
0
4
4
```

One query in SQLite is one thread. The only parallelism in the library is in the sorter, which `PRAGMA threads` controls, and it helps a sort large enough to spill to disk and nothing else.

```console runnable
$ sqlite3 pz.db "explain query plan select count(*) from t; explain query plan select amount from t order by amount;"
QUERY PLAN
`--SCAN t
QUERY PLAN
|--SCAN t
`--USE TEMP B-TREE FOR ORDER BY
```

Neither plan has a node about threads, because there is nowhere to put one. For a database that has grown past what one thread can read in the time you have, the answer in SQLite is not a setting: it is reading less, which means the indexes of the earlier modules, or keeping less in one file.

## What to remember

A parallel plan has four node names in it. Parallel Seq Scan is the scan each process runs over part of the table, Partial Aggregate is what one process computed, Gather is where the leader collects results in any order, and Gather Merge is where it collects them in sort order from streams each process sorted itself.

Workers Planned is on the Gather and is a request. Workers Launched is what the pool actually gave, it can be zero, and the query runs either way.

Every actual row count in the plan is a per-loop average. The total is the printed number times the loop count, and the loop count includes the leader unless `parallel_leader_participation` is off.

A table under `min_parallel_table_scan_size` is never scanned in parallel. Above it, the worker count grows by one for every tripling of the table, is capped by `max_parallel_workers_per_gather`, and can be replaced outright by the table's own `parallel_workers` storage parameter in either direction.

`max_worker_processes` is the whole pool and needs a restart, `max_parallel_workers` is parallel query's share of it, and both are server-wide, so one heavy query can leave another with no workers.

`parallel_setup_cost` and `parallel_tuple_cost` are how the planner decides whether to bother. A plan that sends many rows through the Gather is the one that goes serial.

A function with the unsafe marking makes the whole query serial, and your functions get that marking by default. This is the most common reason a query will not parallelize, and the plan gives no hint of it.

A partitioned table gets Parallel Append, which shares both whole partitions and the rows inside them, and it composes with pruning.

INSERT with a SELECT inside it is serial on both halves. CREATE TABLE AS parallelizes its SELECT.

`debug_parallel_query` forces a single-copy Gather over almost anything and exists for testing parallel safety, not for speed.

MySQL has `innodb_parallel_read_threads` for counting and checking, with nothing about it in EXPLAIN. SQLite runs one query in one thread, and `PRAGMA threads` only affects the sorter.
```quiz
id: pz-q1
question: A plan shows a Parallel Seq Scan with actual rows of three hundred and thirty-three thousand three hundred and thirty-three point three three and loops of three. How many rows did the scan read?
options:
  - text: A million, because every actual row count is a per-loop average and the total is the printed number times the loops
    correct: true
  - text: Three hundred and thirty-three thousand, because that is what the node reports
    why: That is one process's share. The loop count is there to tell you there were three of them.
  - text: A million, because each of the three processes read the whole table
    why: The total is right but the reason is not. Each process read a third, and the three shares are what add up to the table.
  - text: It cannot be told from the plan without the buffer counts
    why: The rows and the loops are enough. Multiplying them is the whole calculation.
explain: PostgreSQL divides every actual count by the number of loops before printing it. In a parallel plan the loops are the processes, so the total is the product.
```
```quiz
id: pz-q2
question: Workers Planned is two and the loops under the Gather are three. Where does the third one come from?
options:
  - text: The leader, which scans a share of the table as well as gathering the results
    correct: true
  - text: A worker the planner did not count, started by the Gather when it saw the table size
    why: The Gather starts exactly what was planned, and the plan says what it launched. The third process is the one that was there already.
  - text: The loop count on a parallel node is always one more than the workers, as a convention
    why: It is not a convention. With parallel_leader_participation off the same plan showed two loops.
  - text: The partial aggregate runs once more to finalize the result
    why: Finalizing is a separate node above the Gather, with its own loop count of one.
explain: The leader participates by default. Turning parallel_leader_participation off drops the loops to the number of workers, which is how you can prove where the third one came from.
```
```quiz
id: pz-q3
question: A plan says Workers Planned two and Workers Launched zero, and the query returned the right answer. What happened?
options:
  - text: The pool had no workers to give, so the leader ran the whole parallel plan by itself
    correct: true
  - text: The plan was invalidated and re-planned serially at execution time
    why: The plan in the output is the parallel plan, with the partial and finalize nodes still in it. Nothing was re-planned.
  - text: The query finished before the workers could start
    why: The Gather starts its workers before the scan begins, and it reports what it got. Zero means the request was refused.
  - text: The table turned out to be smaller than the threshold
    why: The size is a planning decision and the plan asked for two. The launch count is about what the server had available.
explain: Workers Planned is a request against a server-wide pool. When the pool is exhausted the Gather launches fewer or none, and the leader does the work, correctly but without the speedup.
```
```quiz
id: pz-q4
question: The same table got two workers with the threshold at a thousand and twenty-four pages and four workers with it at a megabyte. What is the rule?
options:
  - text: One worker at the threshold and one more for every tripling of the table above it
    correct: true
  - text: One worker per megabyte of table, up to the per-gather ceiling
    why: Then a fifty-seven megabyte table would have asked for far more than four. The growth is logarithmic, not linear.
  - text: The worker count is the table size divided by the threshold
    why: That would have given seven workers in the first case. The divisions are by three each time.
  - text: The threshold sets the worker count directly and the size does not matter
    why: The size matters very much. Below the threshold there is no parallel scan at all.
explain: The planner starts at one worker and adds another every time the table is three times the previous threshold. That is why doubling a table rarely changes the worker count.
```
```quiz
id: pz-q5
question: A table has parallel_workers set to one and max_parallel_workers_per_gather is eight. How many workers does a scan of it plan?
options:
  - text: One, because the storage parameter replaces the planner's arithmetic
    correct: true
  - text: Eight, because the per-gather setting is the authority
    why: The per-gather setting is a ceiling, not a target. One is below it, so it does not apply.
  - text: Two, the default the formula would have produced
    why: Setting the parameter is what stops the formula being consulted at all.
  - text: It depends on the table size, which the parameter only influences
    why: The parameter is the answer, not an input to one. The size is what the formula would have used.
explain: The table's parallel_workers is the number, capped only by the per-gather ceiling. Setting it low is how one table is kept from taking workers the rest of the server needs.
```
```quiz
id: pz-q6
question: Raising parallel_tuple_cost turned a group by into a serial plan but left a plain count parallel. Why the difference?
options:
  - text: That cost is charged per row passed from a worker to the leader, and the count passes one row per process while the group by passes a thousand
    correct: true
  - text: Aggregates are exempt from the setting
    why: Both queries are aggregates. What differs is how many rows each one sends up through the Gather.
  - text: The group by needs a sort, and sorts are costed separately
    why: The sort is costed, but it is not what the setting changed. The setting prices the rows crossing the Gather.
  - text: The count was cached from the earlier plan
    why: Plans are not cached between statements here, and the setting was in force for both.
explain: Setup cost is charged once and tuple cost is charged per row returned. A query that sends a lot back through the Gather is the one that stops being worth parallelizing.
```
```quiz
id: pz-q7
question: A query over a fifty-seven megabyte table has a serial plan, the settings are at their defaults and the predicate calls a function you wrote. What is the first thing to check?
options:
  - text: The function's parallel safety marking, which is unsafe unless you declared otherwise
    correct: true
  - text: Whether the table is above min_parallel_table_scan_size
    why: Fifty-seven megabytes is far above the default threshold of eight. That is not what is stopping it.
  - text: Whether the statistics are stale
    why: Statistics change the estimates, not whether a parallel plan is permitted at all.
  - text: Whether max_parallel_workers_per_gather is zero
    why: Worth a look, but the question says the settings are at their defaults, and the default is two.
explain: A function is parallel unsafe unless its declaration says otherwise, and one unsafe function anywhere in the query makes the whole plan serial. Nothing in the plan says so.
```
```quiz
id: pz-q8
question: What does Parallel Append do that a plain Append under a Gather does not?
options:
  - text: It hands different partitions to different processes, instead of having every process walk all of them in turn
    correct: true
  - text: It prunes partitions the query cannot need
    why: Pruning is a separate mechanism and works with either node. The pruned plan still had a Parallel Append over what was left.
  - text: It makes the scans under it parallel aware
    why: The scans were parallel aware in both plans. What changes is whether the children are shared out as whole units.
  - text: It merges the results in order
    why: That is Gather Merge, which is about sort order. Append makes no promises about order at all.
explain: Parallel Append shares the children out as units, which is why the planner values the plan more highly and asks for more workers than it does for a plain Append.
```
```quiz
id: pz-q9
question: An INSERT with a SELECT inside it is slow, and the same SELECT on its own runs with a parallel plan. What is the rewrite worth trying?
options:
  - text: CREATE TABLE AS, which parallelizes its SELECT because nothing can see the new table yet
    correct: true
  - text: Raising max_parallel_workers_per_gather for the insert
    why: The ceiling is not what stops it. An INSERT with a SELECT gets no parallel workers at any ceiling.
  - text: Declaring the insert's target table with a parallel_workers parameter
    why: That parameter is about scanning the table, not writing to it.
  - text: Splitting the insert into batches with a LIMIT and an OFFSET
    why: That makes the reading worse, as the paging lesson showed, and still leaves every batch serial.
explain: The restriction is about writing to a table other transactions can see. CREATE TABLE AS writes to one nobody else can, so the SELECT below it is allowed to run in parallel.
```
```mistakes
- claim: The actual row count on a parallel scan is the number of rows it read.
  reality: It is that number divided by the loops. Three hundred and thirty-three thousand with three loops is a million.
- claim: Workers Planned two means two processes did the work.
  reality: It means two were requested. The leader makes a third unless you turn its participation off, and the launched count can be lower, even zero.
- claim: A plan with Workers Launched zero is a failure.
  reality: It is a parallel plan the leader ran alone, with the right answer and no speedup. It is a sign the pool is too small for the load.
- claim: A bigger table gets proportionally more workers.
  reality: It gets one more for every tripling above the threshold. Fifty-seven megabytes asked for two.
- claim: max_parallel_workers_per_gather is the number of workers.
  reality: It is a ceiling. The number comes from the table size or the table's own parallel_workers parameter.
- claim: The settings are per query, so one query cannot affect another.
  reality: max_worker_processes and max_parallel_workers are server-wide. Several parallel queries at once is how a plan ends up launching nothing.
- claim: A query over a large table will parallelize unless a setting forbids it.
  reality: One parallel unsafe function makes it serial, and functions you write are unsafe by default. The plan shows no reason at all.
- claim: Gather and Gather Merge are the same node with different names.
  reality: Gather takes rows in any order. Gather Merge merges sorted streams and requires the sort below it to be per process.
- claim: Turning on parallelism everywhere makes everything faster.
  reality: parallel_setup_cost and parallel_tuple_cost exist because a plan that sends many rows up through the Gather can be slower in parallel than serially.
- claim: debug_parallel_query is a way to get more parallelism.
  reality: It forces one worker to run the whole plan with no sharing, which is slower. It is for testing whether something is parallel safe.
```
## Practice

```task
id: pz-read-a-parallel-plan
title: "Read a parallel plan"
goal: |
  A table `qa_e` is built with six hundred thousand rows and four thousand four hundred pages, which is comfortably above the threshold for a parallel scan.

  Read the plan of a count over it, work out from the plan how many rows the scan really read, and then turn parallelism off for one statement. Write four files.

  1. `nodes.txt` -- the four node names of the parallel plan, in plan order, one per line, with the leading spaces and the arrows removed and the workers line left out.
  2. `planned.txt` -- the line `planned N`, taken from the workers line of the same plan.
  3. `total.txt` -- the line `the scan read N rows`, where N is the per-loop row count of the parallel scan multiplied by its loop count, taken from a run with ANALYZE.
  4. `off.txt` -- the two node names of the plan the same query gets when the per-gather ceiling is zero, in the same form as the first file.
folder: /home/learner/lab/pz-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists qa_e" -c "create table qa_e (id bigint not null, cust int not null, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into qa_e select g, g % 1000, g % 500, 'row ' || g from generate_series(1, 600000) g" -c "vacuum (analyze) qa_e" > /dev/null
hints:
  - "With -t -A -q the plan comes back as bare lines with their indentation, and no command tags from the SET."
  - "One sed expression can remove the leading spaces and an arrow in the same pass."
  - "grep -o pulls the rows and loops out of the scan line, and awk can multiply two fields and print the result rounded."
checks:
  - name: the four nodes of a parallel plan
    run: cd /home/learner/lab/pz-lab/one && test -s nodes.txt && cat nodes.txt
    expect: |
      Finalize Aggregate
      Gather
      Partial Aggregate
      Parallel Seq Scan on qa_e
  - name: and the workers the Gather asks for
    run: cd /home/learner/lab/pz-lab/one && test -s planned.txt && cat planned.txt
    expect: |
      planned 2
  - name: the per-loop count times the loops is the table
    run: cd /home/learner/lab/pz-lab/one && test -s total.txt && cat total.txt
    expect: |
      the scan read 600000 rows
  - name: and zero per gather is an ordinary plan
    run: cd /home/learner/lab/pz-lab/one && test -s off.txt && cat off.txt
    expect: |
      Aggregate
      Seq Scan on qa_e
solution: |
  cd /home/learner/lab/pz-lab/one
  rm -f nodes.txt planned.txt total.txt off.txt
  psql -tAq -c "explain (costs off) select count(*) from qa_e" | grep -v "Workers Planned" | sed -E 's/^ *(-> +)?//' > nodes.txt
  psql -tAq -c "explain (costs off) select count(*) from qa_e" | grep -oE "Workers Planned: [0-9]+" | sed 's/Workers Planned: /planned /' > planned.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from qa_e" | grep "Parallel Seq Scan" | grep -oE "rows=[0-9.]+ loops=[0-9]+" | awk -F'[= ]' '{printf "the scan read %.0f rows\n", $2 * $4}' > total.txt
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select count(*) from qa_e" | sed -E 's/^ *(-> +)?//' > off.txt
```

```task
id: pz-change-the-number
title: "Change the number"
goal: |
  A table `qa_f` is built with six hundred thousand rows, and a function `qa_bump` is created in PL/pgSQL with no parallel safety marking of its own.

  Move the worker count three different ways and then find the thing that makes the whole query serial whatever the settings say. Write four files.

  1. `formula.txt` -- the line `workers planned N` for a count over `qa_f`, with the per-gather ceiling raised to eight and the minimum table scan size lowered to one megabyte.
  2. `carried.txt` -- the same line again, with the ceiling back at its default and the table carrying a `parallel_workers` of one.
  3. `pool.txt` -- the line `launched N` from a run with ANALYZE, with the whole parallel worker pool set to zero for the session.
  4. `unsafe.txt` -- the line `gather nodes B then A`, where B is the number of Gather lines in the plan of a count whose predicate calls `qa_bump`, and A is the same number after the function has been marked parallel safe.
folder: /home/learner/lab/pz-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists qa_f" -c "drop function if exists qa_bump(int)" -c "create table qa_f (id bigint not null, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into qa_f select g, g % 500, 'row ' || g from generate_series(1, 600000) g" -c "vacuum (analyze) qa_f" -c "create function qa_bump(n int) returns int language plpgsql as \$\$ begin return n + 1; end \$\$" > /dev/null
hints:
  - "Reset the storage parameter before the third file, or the table keeps deciding the number."
  - "A pool of zero still plans workers, which is exactly the point of the third file."
  - "grep -c returns a count and a non-zero status when the count is zero, so end that pipeline with a fallback."
checks:
  - name: a lower threshold reaches further up the formula
    run: cd /home/learner/lab/pz-lab/two && test -s formula.txt && cat formula.txt
    expect: |
      workers planned 4
  - name: and the table's own number replaces it
    run: cd /home/learner/lab/pz-lab/two && test -s carried.txt && cat carried.txt
    expect: |
      workers planned 1
  - name: an empty pool launches nothing and runs anyway
    run: cd /home/learner/lab/pz-lab/two && test -s pool.txt && cat pool.txt
    expect: |
      launched 0
  - name: and an unsafe function is the thing no setting fixes
    run: cd /home/learner/lab/pz-lab/two && test -s unsafe.txt && cat unsafe.txt
    expect: |
      gather nodes 0 then 1
solution: |
  cd /home/learner/lab/pz-lab/two
  rm -f formula.txt carried.txt pool.txt unsafe.txt
  psql -tAq -c "set max_parallel_workers_per_gather = 8" -c "set min_parallel_table_scan_size = '1MB'" -c "explain (costs off) select count(*) from qa_f" | grep -oE "Workers Planned: [0-9]+" | sed 's/Workers Planned: /workers planned /' > formula.txt
  psql -q -c "alter table qa_f set (parallel_workers = 1)" > /dev/null
  psql -tAq -c "explain (costs off) select count(*) from qa_f" | grep -oE "Workers Planned: [0-9]+" | sed 's/Workers Planned: /workers planned /' > carried.txt
  psql -q -c "alter table qa_f reset (parallel_workers)" > /dev/null
  psql -tAq -c "set max_parallel_workers = 0" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from qa_f" | grep -oE "Workers Launched: [0-9]+" | sed 's/Workers Launched: /launched /' > pool.txt
  B=$(psql -tAq -c "explain (costs off) select count(*) from qa_f where qa_bump(amount) > 400" | grep -c "Gather" || true)
  psql -q -c "alter function qa_bump(int) parallel safe" > /dev/null
  A=$(psql -tAq -c "explain (costs off) select count(*) from qa_f where qa_bump(amount) > 400" | grep -c "Gather" || true)
  echo "gather nodes $B then $A" > unsafe.txt
```

```task
id: pz-the-other-engines
title: "The other engines"
goal: |
  A MySQL table `qa_m` holds two hundred thousand rows, and a SQLite database `qa.db` in the task folder holds the same number.

  Find the one setting MySQL has for parallel reads, prove that changing it does not change the answer, look for it in the plan, and then find out what SQLite offers. Write four files.

  1. `mthreads.txt` -- the line `innodb_parallel_read_threads N`, from the MySQL variable, as a name and a value separated by one space.
  2. `mcount.txt` -- the line `same answer with 4 threads and with 1`, or the line `different answers`, decided by counting the rows of `qa_m` at each setting.
  3. `mplan.txt` -- the one plan line of a tree format EXPLAIN of that count, with leading spaces removed.
  4. `sthreads.txt` -- the line `threads D then S`, where D is what `PRAGMA threads` reports in a fresh SQLite connection and S is what it reports after being set to four.
folder: /home/learner/lab/pz-lab/three
setup: |
  rm -f qa.db
  mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 300000; drop table if exists qa_m; create table qa_m (id int primary key, amount int not null) engine = innodb; insert into qa_m select seq, seq % 500 from (with recursive s (seq) as (select 1 union all select seq + 1 from s where seq < 200000) select seq from s) g; analyze table qa_m;" > /dev/null
  sqlite3 qa.db "create table t (id integer primary key, amount int not null); insert into t (id, amount) select value, value % 500 from generate_series(1, 200000);"
hints:
  - "A MySQL session variable has to be set in the same invocation as the statement it applies to."
  - "The tree format plan is one line for this query, and awk or sed can strip its indentation."
  - "PRAGMA threads is per connection, so the default comes back from any connection that has not changed it."
checks:
  - name: MySQL has one setting for it
    run: cd /home/learner/lab/pz-lab/three && test -s mthreads.txt && cat mthreads.txt
    expect: |
      innodb_parallel_read_threads 4
  - name: and it changes the work, not the answer
    run: cd /home/learner/lab/pz-lab/three && test -s mcount.txt && cat mcount.txt
    expect: |
      same answer with 4 threads and with 1
  - name: the plan says nothing about threads
    run: cd /home/learner/lab/pz-lab/three && test -s mplan.txt && cat mplan.txt
    expect: |
      -> Count rows in qa_m
  - name: and SQLite only threads its sorter
    run: cd /home/learner/lab/pz-lab/three && test -s sthreads.txt && cat sthreads.txt
    expect: |
      threads 0 then 4
solution: |
  cd /home/learner/lab/pz-lab/three
  rm -f mthreads.txt mcount.txt mplan.txt sthreads.txt
  mysql learner -N -B --raw -e "show variables like 'innodb_parallel_read_threads'" | awk -F'\t' '{print $1 " " $2}' > mthreads.txt
  F4=$(mysql learner -N -B --raw -e "select count(*) from qa_m")
  O1=$(mysql learner -N -B --raw -e "set session innodb_parallel_read_threads = 1; select count(*) from qa_m")
  if [ "$F4" = "$O1" ]; then echo "same answer with 4 threads and with 1" > mcount.txt; else echo "different answers" > mcount.txt; fi
  mysql learner -N -B --raw -e "explain format=tree select count(*) from qa_m" | sed -E 's/^ *//' > mplan.txt
  D=$(sqlite3 qa.db "pragma threads")
  S4=$(sqlite3 qa.db "pragma threads = 4; pragma threads" | tail -1)
  echo "threads $D then $S4" > sthreads.txt
```
