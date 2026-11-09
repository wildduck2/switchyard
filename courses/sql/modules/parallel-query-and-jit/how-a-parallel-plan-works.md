---
id: how-a-parallel-plan-works
title: "How a parallel plan works"
summary: "The Gather node as the line that divides a plan into the part every process runs and the part the leader runs once, the per-worker instrumentation under it, the parallel-aware and parallel-oblivious nodes below it, and the workers themselves as ordinary backends in the catalog."
minutes: 55
objectives:
  - Point at the line in a plan where parallelism stops and say why
  - Read the per-loop row counts and the per-worker lines under a Gather
  - Tell a parallel-aware node from a parallel-oblivious one in the same plan
  - Explain the planner's row estimate on a parallel scan from the divisor it uses
  - Find the workers of a running query in the catalog and say what they are
---

A parallel plan is not a plan with some parallelism sprinkled through it. It is a plan with a line drawn across it. Below the line, every process runs the same nodes over a different part of the data. Above the line, one process runs the rest once. The node that draws the line is the `Gather`, and almost everything that confuses people about parallel plans is a question about which side of that line something is on.

The earlier lesson in [[large-tables]] read the four node names and set the worker count. This lesson is about the boundary itself, so the questions here are the ones that come next. Which processes executed this node. What does a row count mean when three processes produced it. Why does this scan say it will return four hundred thousand rows when the table has a million. And where, outside the plan, can you see the workers at all.

## A table and a boundary

```console runnable
$ psql -c "select pg_size_pretty(pg_relation_size('qp_a')) as heap, pg_relation_size('qp_a') / 8192 as pages, (select count(*) from qp_a) as rows"
 heap  | pages |  rows   
-------+-------+---------
 50 MB |  6370 | 1000000
(1 row)
```

A million rows in fifty megabytes, six thousand three hundred and seventy pages. The table also has a primary key on `id` and an index on `amount`, which matters later: half the point of this lesson is that the nodes below a `Gather` are not all scans of the same kind.

## The line that divides the plan

```console runnable
$ psql -c "explain (costs off) select count(*) from qp_a"
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Seq Scan on qp_a
(5 rows)
```

Read it from the bottom. The `Parallel Seq Scan` is a scan with a particular property: the processes running it hand pages out to each other, so a page read by one process is not read again by another. The `Partial Aggregate` counts what one process saw. The `Gather` is the boundary. The `Finalize Aggregate` adds the partial counts together.

Now say it as the line: `Parallel Seq Scan` and `Partial Aggregate` are below the `Gather`, so they run in every process. `Finalize Aggregate` is above it, so it runs once, in the leader. `Workers Planned: 2` sits on the `Gather` because the `Gather` is the node that starts the workers, and a plan can have more than one `Gather` in it, each with its own number.

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from qp_a"
                                 QUERY PLAN                                  
-----------------------------------------------------------------------------
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=3.00 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Partial Aggregate (actual rows=1.00 loops=3)
               ->  Parallel Seq Scan on qp_a (actual rows=333333.33 loops=3)
(6 rows)
```

With `analyze` the same plan carries what happened. Three things in it are the whole of reading a parallel plan.

The `Gather` returned three rows. Not a million, not two: three. One partial count arrived from each of the two workers and one from the leader, because the leader scans as well as gathers. Those three rows are what the `Finalize Aggregate` added up to get one.

The two nodes below the `Gather` have `loops=3`. A loop count on an ordinary node means the node was executed that many times, once per row of the node above it. Under a `Gather` it means something else: the node was executed once in each of three processes. Nothing re-executed anything; three processes each ran it once.

The scan says `actual rows=333333.33`. That is not a third of a row count being rounded badly. Every actual row count in an `EXPLAIN ANALYZE` plan is a per-loop average, and this node has three loops, so the figure printed is the total divided by three. Multiply back and you get the million rows the table has. This is the one arithmetic rule worth saying out loud every time you read a parallel plan: the total is the printed rows times the loop count.

## A parallel-aware scan need not be a sequential one

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off, buffers off) select sum(amount) from qp_a where amount > 500" 2>&1 | grep -E "Finalize|Gather|Partial|Parallel Seq|Workers|loops"
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=3.00 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Partial Aggregate (actual rows=1.00 loops=3)
               ->  Parallel Index Only Scan using qp_a_amount on qp_a (actual rows=166333.33 loops=3)
```

The same shape, with the scan replaced. The predicate is on `amount`, which has an index, so the scan below the `Gather` is a `Parallel Index Only Scan`. Parallel awareness is a property a node either has or does not have, and several scan types have it: sequential scans, index scans, index-only scans, bitmap heap scans. What they have in common is a way of dividing the work among the processes that are running them, which for an index scan means the processes take turns advancing through the index rather than each walking all of it.

The row count is a per-loop average again. One hundred and sixty-six thousand three hundred and thirty-three and a third times three is four hundred and ninety-nine thousand rows, which is the number of rows in the table with an `amount` above five hundred.

The grep here keeps the lesson honest rather than short. The full plan also carries a buffer count and an index search count that move from run to run, and the point of the block is the node names and the loops.

## The per-worker lines

A plan under a `Gather` can report each process separately. The `verbose` option turns those lines on.

```console runnable
$ psql -tAq -c "explain (analyze, verbose, costs off, timing off, summary off, buffers off) select count(*) from qp_a" | grep -o "Worker [0-9]*" | sort -u
Worker 0
Worker 1
```

Two labels, `Worker 0` and `Worker 1`, which is the two workers that were launched. The leader has no label of its own: the node line itself carries the average over all three processes, and the workers are the ones singled out.

```console runnable
$ psql -tAq -c "explain (analyze, verbose, costs off, timing off, summary off, buffers off) select count(*) from qp_a" | grep -c "Worker"
6
```

Six lines mention a worker. Two of them are the `Workers Planned` and `Workers Launched` lines on the `Gather`. The other four are instrumentation: two nodes, the `Partial Aggregate` and the `Parallel Seq Scan`, each reporting once per worker. That is the shape to expect, a per-worker line for every instrumented node below the boundary, and it is why a `verbose` parallel plan over a deep subtree gets long quickly.

The reason the lesson counts the lines instead of printing them is that the numbers on them are not stable. The pages do not divide evenly between processes, and they divide differently every time: one run has a worker read three hundred and twenty-two thousand rows and the next has it read three hundred and six thousand. The labels are stable, the totals are stable, the split is not. When you are reading a real plan that is exactly what the per-worker lines are for, since a worker that read a tenth of what the others read is a worker that started late.

## The divisor in the estimate

```console runnable
$ psql -c "explain (costs on, timing off, summary off) select count(*) from qp_a"
                                       QUERY PLAN                                       
----------------------------------------------------------------------------------------
 Finalize Aggregate  (cost=12578.55..12578.56 rows=1 width=8)
   ->  Gather  (cost=12578.33..12578.54 rows=2 width=8)
         Workers Planned: 2
         ->  Partial Aggregate  (cost=11578.33..11578.34 rows=1 width=8)
               ->  Parallel Seq Scan on qp_a  (cost=0.00..10536.67 rows=416667 width=0)
(5 rows)
```

With costs on, the `Parallel Seq Scan` says `rows=416667`. The table has a million rows and nothing is being filtered, so where does four hundred and sixteen thousand come from.

```console runnable
$ psql -c "select 1000000 / 2.4 as rows_per_process"
  rows_per_process   
---------------------
 416666.666666666667
(1 row)
```

It is the table divided by two point four. The planner estimates the rows one process will see by dividing the total by the number of processes, and the number it uses for two workers plus a leader is not three but two point four. The leader is charged as four tenths of a process because it stops scanning whenever it has gathering to do, and over a plan where rows flow back through the `Gather` steadily that is most of its time.

This is worth knowing for a plain reason. A row estimate on a parallel node is an estimate per process, and comparing it against the table's row count without dividing is how people conclude the statistics are wrong when they are fine. The same applies to the cost figures: the cost on a node below a `Gather` is the cost of one process's share.

## Gather Merge

A `Gather` collects rows in whatever order they arrive. When the rows have to come back in order, the plan needs the other boundary node.

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off, buffers off) select amount % 100 as bucket, count(*) from qp_a group by bucket order by bucket limit 5"
                                       QUERY PLAN                                        
-----------------------------------------------------------------------------------------
 Limit (actual rows=5.00 loops=1)
   ->  Finalize GroupAggregate (actual rows=5.00 loops=1)
         Group Key: ((amount % 100))
         ->  Gather Merge (actual rows=16.00 loops=1)
               Workers Planned: 2
               Workers Launched: 2
               ->  Sort (actual rows=68.67 loops=3)
                     Sort Key: ((amount % 100))
                     Sort Method: quicksort  Memory: 28kB
                     Worker 0:  Sort Method: quicksort  Memory: 28kB
                     Worker 1:  Sort Method: quicksort  Memory: 28kB
                     ->  Partial HashAggregate (actual rows=100.00 loops=3)
                           Group Key: (amount % 100)
                           Batches: 1  Memory Usage: 65kB
                           Worker 0:  Batches: 1  Memory Usage: 65kB
                           Worker 1:  Batches: 1  Memory Usage: 65kB
                           ->  Parallel Seq Scan on qp_a (actual rows=333333.33 loops=3)
(17 rows)
```

Five sections of this plan, bottom to top, and every one of them is on a definite side of the line.

The `Parallel Seq Scan` runs in three processes, a third of the table each. The `Partial HashAggregate` runs in three processes, each hashing its own third into a hundred buckets, which is why its row count is exactly one hundred with three loops: each process produced all hundred groups for the rows it happened to see. The `Sort` runs in three processes, each sorting its own hundred rows, and the three `Sort Method` lines are one per process with the node line being the leader's own. The `Gather Merge` is the boundary, and it merged three sorted streams, pulling sixteen rows before the `Limit` above it had the five it needed. The `Finalize GroupAggregate` ran once, adding up the three partial counts for each key in key order.

The arrangement is the reason `Gather Merge` exists. Sorting a million rows once is more work than three processes sorting a third each and one process merging three ordered streams, and the merge is cheap because the inputs are already ordered.

```console runnable
$ psql -c "explain (costs off) select id, note from qp_a order by note desc limit 10"
                 QUERY PLAN                  
---------------------------------------------
 Limit
   ->  Gather Merge
         Workers Planned: 2
         ->  Sort
               Sort Key: note DESC
               ->  Parallel Seq Scan on qp_a
(6 rows)
```

The same boundary without an aggregate. Ten rows are wanted in `note` order, so each process sorts its own third and keeps the ten it would contribute, and the `Gather Merge` merges the three streams and stops after ten. The plan is printed without `analyze` here on purpose: the per-process row counts on a `Gather Merge` that stops early depend on which process answered first, so they are a number that changes between two identical runs.

## When the leader does the aggregating

```console runnable
$ psql -c "explain (costs off) select count(*) from qp_a where note = 'row 500000'"
                    QUERY PLAN                     
---------------------------------------------------
 Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Parallel Seq Scan on qp_a
               Filter: (note = 'row 500000'::text)
(5 rows)
```

A count with a selective filter, and the top of the plan is a plain `Aggregate`, not the `Finalize Aggregate` and `Partial Aggregate` pair. There is nothing wrong with it. The planner costed a two-stage aggregate against one that lets the matching rows travel up through the `Gather` and be counted once in the leader, and with one matching row in a million the second is cheaper, because a partial aggregate is work and the thing it saves is the transfer of rows that are not there.

What this plan proves is that the boundary matters and the aggregate does not. `Parallel Seq Scan` is still below the `Gather`, so the scanning is still divided three ways. The counting is simply above the line.

## An aggregate with no combine function

```console runnable
$ psql -c "explain (costs off) select percentile_cont(0.5) within group (order by amount) from qp_a"
       QUERY PLAN       
------------------------
 Aggregate
   ->  Seq Scan on qp_a
(2 rows)
```

A serial plan, and not because of the table. There is no two-stage form of this aggregate to build.

```console runnable
$ psql -c "select aggfnoid::regprocedure as aggregate, case when aggcombinefn = 0 then 'none' else aggcombinefn::regproc::text end as combine from pg_aggregate where aggfnoid::regprocedure::text in ('count()', 'avg(integer)', 'percentile_cont(double precision,double precision)') order by 1"
                     aggregate                      |     combine      
----------------------------------------------------+------------------
 avg(integer)                                       | int4_avg_combine
 count()                                            | int8pl
 percentile_cont(double precision,double precision) | none
(3 rows)
```

An aggregate can be computed in parallel only if there is a way to take two partial results and put them together. In the catalog that is the combine function, and `pg_aggregate` has a column for it. `count` combines with `int8pl`, which is integer addition: two partial counts add. `avg` over an integer combines with `int4_avg_combine`, which adds both the running sum and the running count of the two partials. `percentile_cont` has none, and cannot have one, because a median is not a function of two medians: you need all the values in one place to find the middle one.

This is the first of the things that quietly makes a plan serial, and it is a property of the aggregate rather than of your query. The others, including the one that is a property of your own functions, belong with the rest of what can and cannot go parallel.

## One hash table or three

```console runnable
$ psql -c "explain (costs off) select count(*) from qp_a a join qp_b b on b.id = a.amount"
                                    QUERY PLAN                                    
----------------------------------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Hash Join
                     Hash Cond: (a.amount = b.id)
                     ->  Parallel Seq Scan on qp_a a
                     ->  Parallel Hash
                           ->  Parallel Index Only Scan using qp_b_pkey on qp_b b
(9 rows)
```

A join below the boundary, and two nodes in it are new. `Parallel Hash Join` is the join, and `Parallel Hash` is the node that builds the hash table. The parallel form builds one hash table that all three processes write into and then all three read from, which is why the scan feeding it is a `Parallel Index Only Scan`: the inner side is divided among the processes too, because they are filling one shared table between them.

```console runnable
$ psql -c "set enable_parallel_hash = off" -c "explain (costs off) select count(*) from qp_a a join qp_b b on b.id = a.amount"
SET
                     QUERY PLAN                      
-----------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Hash Join
                     Hash Cond: (a.amount = b.id)
                     ->  Parallel Seq Scan on qp_a a
                     ->  Hash
                           ->  Seq Scan on qp_b b
(9 rows)
```

Turning the parallel hash off shows what it is worth. The join is now an ordinary `Hash Join`, the build side is an ordinary `Hash`, and the scan under it is an ordinary `Seq Scan` with no parallel awareness. A node without parallel awareness that sits below a `Gather` still runs in every process, and it has no way to divide its work, so every process scans the whole inner table and builds its own private copy of the hash table. Three processes, three full scans of `qp_b`, three hash tables with the same contents in them.

That is the general rule for the region below the boundary, and it is worth stating plainly because it is the source of most surprises down there. Every node below a `Gather` executes in every process. Parallel-aware nodes divide their input between the processes; parallel-oblivious nodes repeat their work in each of them.

```console runnable
$ psql -c "set enable_hashjoin = off" -c "set enable_mergejoin = off" -c "explain (costs off) select count(*) from qp_a a join qp_b b on b.id = a.amount"
SET
SET
                               QUERY PLAN                                
-------------------------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Nested Loop
                     ->  Parallel Seq Scan on qp_a a
                     ->  Memoize
                           Cache Key: a.amount
                           Cache Mode: logical
                           ->  Index Only Scan using qp_b_pkey on qp_b b
                                 Index Cond: (id = a.amount)
(11 rows)
```

A nested loop below the boundary makes the same point from the other side. The outer side is a `Parallel Seq Scan`, so the rows are divided three ways. The inner side is an `Index Only Scan` with no parallel awareness, executed once per outer row in the process that holds that row, which is correct and is not duplicated work. The `Memoize` above it is a per-process cache, so each process caches the lookups it performed, and three processes mean three caches that do not share entries.

## One process builds the bitmap

```console runnable
$ psql -c "set enable_indexonlyscan = off" -c "set enable_indexscan = off" -c "explain (costs off) select count(*) from qp_a where amount between 1 and 200"
SET
SET
                                QUERY PLAN                                 
---------------------------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Bitmap Heap Scan on qp_a
                     Recheck Cond: ((amount >= 1) AND (amount <= 200))
                     ->  Bitmap Index Scan on qp_a_amount
                           Index Cond: ((amount >= 1) AND (amount <= 200))
(8 rows)
```

The clearest exception to the rule lives in a bitmap plan. `Parallel Bitmap Heap Scan` is parallel-aware and divides the heap pages among the processes. The `Bitmap Index Scan` below it is not parallel-aware, and it is also not repeated in every process.

```console runnable
$ psql -c "set enable_indexonlyscan = off" -c "set enable_indexscan = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from qp_a where amount between 1 and 200" 2>&1 | grep -E "Finalize|Gather|Workers|Partial|Bitmap|loops"
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=3.00 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Partial Aggregate (actual rows=1.00 loops=3)
               ->  Parallel Bitmap Heap Scan on qp_a (actual rows=66666.67 loops=3)
                     ->  Bitmap Index Scan on qp_a_amount (actual rows=200000.00 loops=1)
```

The loop counts say what happened. The `Parallel Bitmap Heap Scan` has `loops=3` and a per-loop average of sixty-six thousand, which times three is the two hundred thousand matching rows. The `Bitmap Index Scan` has `loops=1` and the whole two hundred thousand rows on it. One process built the bitmap, once, and the others waited at the boundary of the heap scan until it was ready, and then all three walked the pages the bitmap named.

So a `loops=1` on a node below a `Gather` is information, not a glitch. It means exactly one process executed that node, which for a bitmap index scan is by design.

## A plan with no Gather in it

```console runnable
$ psql -c "explain (costs off) select count(*) from qp_a where amount = 7"
                   QUERY PLAN                    
-------------------------------------------------
 Aggregate
   ->  Index Only Scan using qp_a_amount on qp_a
         Index Cond: (amount = 7)
(3 rows)
```

A query that touches two hundred rows out of a million gets an index-only scan and no boundary at all. There is nothing to divide: the whole plan is cheaper than starting a worker.

Most plans on most databases look like this, which is the thing to hold on to when a parallel plan appears somewhere unexpected. Parallel query is for the plans that read a large fraction of a large table, and the planner's own costing is what keeps it away from the rest.

## Both sides of a join in every process

```console runnable
$ psql -c "explain (costs off) select count(*) from qp_a a join qp_a b on b.id = a.id + 1"
                        QUERY PLAN                         
-----------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Hash Join
                     Hash Cond: ((a.id + 1) = b.id)
                     ->  Parallel Seq Scan on qp_a a
                     ->  Parallel Hash
                           ->  Parallel Seq Scan on qp_a b
(9 rows)
```

A self join, and both scans below the boundary are parallel-aware. Each process scans a third of the outer side and, through the `Parallel Hash`, writes a third of the inner side into the one shared hash table. Two parallel-aware scans of the same table in one plan are not a mistake and not twice the work: between them the three processes read the table twice, once for each side of the join, which is what the serial plan would also have done.

## The workers are real backends

The workers are not threads and they are not hidden. They are processes with their own entries in the catalog, and that is where you look when the plan is not in front of you.

```console runnable
$ psql -q -c "select count(*) from qp_a where qp_hold(id)" > /dev/null 2>&1 & sleep 1; psql -c "select backend_type, count(*) as processes from pg_stat_activity where leader_pid is not null group by 1"; wait
  backend_type   | processes 
-----------------+-----------
 parallel worker |         2
(1 row)
```

A query is started in the background, and while it runs the catalog is asked for the rows whose `leader_pid` is set. `leader_pid` is the column that makes this possible: it is null for an ordinary session and holds the leader's process id for a parallel worker. Two rows, both with a `backend_type` of `parallel worker`.

```console runnable
$ psql -q -c "select count(*) from qp_a where qp_hold(id)" > /dev/null 2>&1 & sleep 1; psql -c "select count(distinct query) as distinct_query_texts, count(*) as processes from pg_stat_activity where leader_pid is not null or pid in (select leader_pid from pg_stat_activity where leader_pid is not null)"; wait
 distinct_query_texts | processes 
----------------------+-----------
                    1 |         3
(1 row)
```

The same query, counting the whole group. Three processes, one query text. A parallel worker reports the same `query` as its leader, so a monitoring view that groups by query text counts one query here and three processes, and the difference between those two numbers is the thing worth knowing about a server running parallel queries. The connection count does not change when a query goes parallel. The process count does.

```console runnable
$ psql -q -c "select count(*) from qp_a where qp_hold(id)" > /dev/null 2>&1 & sleep 1; psql -c "select (select count(*) from pg_stat_activity where leader_pid is not null) as workers_now, (select count(*) from pg_stat_activity where backend_type = 'client backend') as client_backends"; wait
 workers_now | client_backends 
-------------+-----------------
           2 |               2
(1 row)
```

Two workers, and two client backends: the one running the query and the one asking the question. A `backend_type` of `client backend` is a session someone connected; a parallel worker is not one, so it is not in that count. This is why a connection limit and a process limit are different limits, and it is also why [[monitoring]] counts both.

## Taking the leader out of the scan

```console runnable
$ psql -c "set parallel_leader_participation = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from qp_a" 2>&1 | grep -E "Workers|Parallel Seq|loops"
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=2.00 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Partial Aggregate (actual rows=1.00 loops=2)
               ->  Parallel Seq Scan on qp_a (actual rows=500000.00 loops=2)
```

With `parallel_leader_participation` off the loop counts drop to two, the per-loop average rises to half a million, and the `Gather` returns two rows instead of three. The leader no longer scans; it only gathers.

The setting is not there to make things slower. The leader cannot gather while it is scanning, so on a plan where many rows come back through the `Gather` a leader busy scanning holds everybody up, and taking it out of the scan can be faster even though there is less scanning capacity. On an aggregate, where almost nothing comes back up, letting the leader scan is free work. Turning it off is also how you read a plan whose per-worker lines you want to compare without the leader's share muddling the node averages.

## Asking for more workers than the table is worth

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 4" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from qp_a" 2>&1 | grep -E "Workers|loops"
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=3.00 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Partial Aggregate (actual rows=1.00 loops=3)
               ->  Parallel Seq Scan on qp_a (actual rows=333333.33 loops=3)
```

The per-gather ceiling is raised to four and the plan still launches two. The ceiling is a cap, not a request: the number of workers a plan asks for is worked out from the size of the table, one worker to start with and another every time the table triples, and raising the cap above what that arithmetic produced changes nothing. Lowering it below that number does.

```console runnable
$ psql -c "explain (costs off) select count(*) from qp_a where id between 1 and 100"
                   QUERY PLAN                    
-------------------------------------------------
 Aggregate
   ->  Index Only Scan using qp_a_pkey on qp_a
         Index Cond: ((id >= 1) AND (id <= 100))
(3 rows)
```

And the other end of the same point: a query the planner costs cheaply enough gets no boundary node at all, so no ceiling applies to it. A hundred rows by primary key is an index-only scan in one process on a server with every parallel setting turned up.

## The settings that shape the boundary

```console runnable
$ psql -c "select name, setting, context from pg_settings where name in ('parallel_leader_participation', 'enable_parallel_hash', 'enable_parallel_append', 'debug_parallel_query', 'min_parallel_table_scan_size') order by name"
             name              | setting | context 
-------------------------------+---------+---------
 debug_parallel_query          | off     | user
 enable_parallel_append        | on      | user
 enable_parallel_hash          | on      | user
 min_parallel_table_scan_size  | 1024    | user
 parallel_leader_participation | on      | user
(5 rows)
```

Five settings that change the shape of the region below a `Gather`, all of them settable in a session, which is what the `user` context means. `min_parallel_table_scan_size` is the floor a table has to clear before a parallel scan is considered at all, a thousand and twenty-four pages here, which is eight megabytes. `enable_parallel_hash` is the one that chose between one shared hash table and three private ones. `enable_parallel_append` governs the node that hands whole partitions to processes. `parallel_leader_participation` is the leader's share. `debug_parallel_query` is a testing setting that forces a `Gather` over almost any plan, which is how you find out whether something is parallel safe rather than whether it is faster.

```console runnable
$ psql -c "select name, setting from pg_settings where name in ('max_parallel_workers_per_gather', 'max_parallel_workers', 'max_worker_processes') order by name"
              name               | setting 
---------------------------------+---------
 max_parallel_workers            | 8
 max_parallel_workers_per_gather | 2
 max_worker_processes            | 8
(3 rows)
```

And three that are server-wide. `max_worker_processes` is the whole background worker pool, shared with logical replication and extensions, and the only one of the three that needs a restart. `max_parallel_workers` is parallel query's share of that pool. `max_parallel_workers_per_gather` is the ceiling on one `Gather` node. The pool is why `Workers Launched` can be smaller than `Workers Planned`: the number on the plan is a request, and a server with several parallel queries running can have nothing left to give. The settings themselves, and what to set them to, are the subject of the next lessons in this module and of [[configuration]].

## MySQL

```console runnable
$ mysql learner -e "select @@innodb_parallel_read_threads as parallel_read_threads, @@innodb_ddl_threads as ddl_threads"
parallel_read_threads	ddl_threads
4	4
```

MySQL divides work between threads in two places, and both are settings rather than plan nodes. `innodb_parallel_read_threads` is how many threads InnoDB may use when it reads a clustered index for the operations that support it, and `innodb_ddl_threads` is the same idea for building an index.

```console runnable
$ mysql learner -e "create table qp_m (id int primary key, amount int not null) engine = innodb; set session cte_max_recursion_depth = 300000; insert into qp_m select seq, seq % 1000 from (with recursive s (seq) as (select 1 union all select seq + 1 from s where seq < 200000) select seq from s) g; select count(*) as rows_loaded from qp_m"
rows_loaded
200000
```

A table of two hundred thousand rows to ask about. The recursive generator needs its depth limit raised in the same invocation, since the limit is a session setting and each `mysql` command is its own session.

```console runnable
$ mysql learner -B --raw -e "explain format=tree select count(*) from qp_m"
EXPLAIN
-> Count rows in qp_m
```

The count has a plan of one line. `Count rows in qp_m` is InnoDB answering a count of a whole table from its own structures, and whether it divided that read between threads is not in the plan, because there is nowhere in a MySQL plan to put it.

```console runnable
$ mysql learner -B --raw -e "explain format=tree select count(*) from qp_m where amount > 500" | sed -E 's/  [(]cost=[0-9]+ rows=[0-9]+[)]//'
EXPLAIN
-> Aggregate: count(0)
    -> Filter: (qp_m.amount > 500)
        -> Table scan on qp_m
```

With a filter, the plan has the three nodes you would expect and still says nothing about threads. There is no `Gather`, no worker count, no per-process instrumentation and no way to tell from `EXPLAIN` whether anything was divided. That is a real difference rather than a cosmetic one: in PostgreSQL the parallelism is in the plan and you read it there, and in MySQL it is a property of the operation and you take it on trust. The cost and row figures are trimmed from this block because the row estimate is sampled from the index and moves between runs; [[other-engines]] has more on what MySQL's plans do and do not carry.

## SQLite

```console runnable
$ sqlite3 /home/learner/lab/qp-probe/qp.db "create table t (id integer primary key, amount int not null); insert into t (id, amount) select value, value % 1000 from generate_series(1, 200000); pragma threads;"
0
```

One query, one thread. The only parallelism in the library is in the sorter, and `PRAGMA threads` is how many helper threads it may use. The default is zero.

```console runnable
$ sqlite3 /home/learner/lab/qp-probe/qp.db "pragma threads = 4; select 'the sorter may use ' || (select * from pragma_threads()) || ' threads';"
4
the sorter may use 4 threads
```

Setting it prints the new value and then the function form confirms it. Four threads for the sorter is the whole of what SQLite will do in parallel, and it only helps a sort large enough to be worth dividing.

```console runnable
$ sqlite3 /home/learner/lab/qp-probe/qp.db "explain query plan select amount, count(*) from t group by amount order by count(*) desc;"
QUERY PLAN
|--SCAN t
|--USE TEMP B-TREE FOR GROUP BY
`--USE TEMP B-TREE FOR ORDER BY
```

The plan of a query that sorts twice, and there is nothing about threads in it. `SCAN t` reads the table, one temporary B-tree groups and another orders, and all of it happens in the one thread that called `sqlite3_step`. For a SQLite database that has grown past what one thread can read in the time available, the answer is not a setting: it is reading less, which means the indexes of [[indexes]] or keeping less in one file.

## What to remember

A `Gather` is a line across the plan. Nodes below it run in every process; nodes above it run once, in the leader. `Gather Merge` is the same line with ordering, merging streams that each process sorted itself.

Every actual row count is a per-loop average, and under a boundary node the loop count is the number of processes that ran the node, including the leader unless leader participation is off. The total is the printed rows times the loops.

A node below the boundary is parallel-aware or it is not. A parallel-aware node divides its input among the processes. A parallel-oblivious one repeats its work in each of them, which is why turning off `enable_parallel_hash` turns one shared hash table into three private copies built from three full scans. A bitmap index scan is the exception worth remembering: one process builds the bitmap, `loops=1` says so, and all three then share the heap pages it named.

A row estimate on a parallel node is per process, computed by dividing the table by two point four for two workers and a leader, because the leader is charged as four tenths of a process.

An aggregate can only go parallel if it has a combine function in `pg_aggregate`, which is why `count` and `avg` parallelize and `percentile_cont` cannot.

The workers are ordinary backends. They have rows in `pg_stat_activity` with `leader_pid` set and a `backend_type` of `parallel worker`, they report their leader's query text, and they are not counted as client backends, so a parallel query raises the process count without raising the connection count.

MySQL divides some reads between threads through `innodb_parallel_read_threads` and tells you nothing about it in `EXPLAIN`, and SQLite runs one query in one thread with `PRAGMA threads` affecting only the sorter.
```quiz
id: qp-q1
question: In a plan whose top node is a Finalize Aggregate over a Gather over a Partial Aggregate over a Parallel Seq Scan, which nodes run in more than one process?
options:
  - text: The Partial Aggregate and the Parallel Seq Scan, because they are below the Gather
    correct: true
  - text: Only the Parallel Seq Scan, because it is the only node with Parallel in its name
    why: The name says the node divides its input. Running in every process is a consequence of being below the boundary, and the Partial Aggregate is below it too.
  - text: All four, because the whole plan is a parallel plan
    why: The Finalize Aggregate runs once, in the leader. That is what makes it the finalize step.
  - text: The Gather and everything under it, because the Gather starts the workers
    why: The Gather starts them and then runs in the leader alone, collecting what they send. It is the boundary, not part of the divided region.
explain: A Gather draws a line across the plan. Below it, every process executes the same nodes over a different part of the data. Above it, the leader executes the rest once.
```
```quiz
id: qp-q2
question: Under a Gather, a Parallel Bitmap Heap Scan has loops of three and the Bitmap Index Scan below it has loops of one. What happened?
options:
  - text: One process built the bitmap and all three then divided the heap pages it named
    correct: true
  - text: The plan was not really parallel, since a loop count of one means one process
    why: One node had one process. The heap scan above it had three, which is where the parallelism is.
  - text: The index scan ran three times and the plan is misreporting it
    why: The loop count is what the executor counted. A bitmap index scan below a Gather is built once on purpose.
  - text: Two workers failed to start, so only the leader ran the index scan
    why: Workers Launched would have said so, and the heap scan would have had one loop as well.
explain: A bitmap index scan is not parallel-aware and is not repeated either. One process builds the bitmap while the others wait, and the parallel-aware heap scan above it shares out the pages.
```
```quiz
id: qp-q3
question: With enable_parallel_hash turned off, a hash join below a Gather has an ordinary Seq Scan on its build side. How many copies of the inner table are scanned?
options:
  - text: Three, one in each process, each building its own private hash table
    correct: true
  - text: One, because a plan node is executed once however many processes are running
    why: Every node below a Gather executes in every process. That is the rule the parallel-aware nodes exist to work around.
  - text: One, because the processes share the hash table whatever the setting says
    why: Sharing it is exactly what the setting controls. Without it each process builds its own.
  - text: Two, because only the workers build hash tables and the leader reuses one
    why: The leader is a process like the others down there, and it builds its own copy too.
explain: A parallel-oblivious node below a Gather repeats its whole work in every process. Parallel Hash exists so that one shared table is built between them instead.
```
```quiz
id: qp-q4
question: A Parallel Seq Scan over a table of a million rows with no filter estimates rows of four hundred and sixteen thousand six hundred and sixty-seven. Why that number?
options:
  - text: It is a million divided by two point four, the planner's divisor for two workers and a participating leader
    correct: true
  - text: The statistics are stale and the planner thinks the table is smaller
    why: The estimate is per process. Multiply it back by the divisor and it is the table.
  - text: The planner expects two fifths of the rows to be filtered out by the scan
    why: There is no filter on the node. The division is for the processes, not for a predicate.
  - text: It is a million divided by three, rounded up for safety
    why: A third of a million is three hundred and thirty-three thousand. The leader is counted as four tenths of a process, which gives two point four.
explain: Row and cost estimates on a node below a Gather are per process. The leader is charged as four tenths because it stops scanning whenever it has gathering to do.
```
```quiz
id: qp-q5
question: What does Gather Merge do that Gather does not?
options:
  - text: It merges already-sorted streams from the processes, so the rows come out of the boundary in order
    correct: true
  - text: It sorts the rows that arrive from the workers
    why: The Sort nodes are below it, one per process. The merge node only interleaves streams that are already ordered.
  - text: It waits for every worker to finish before returning anything
    why: A merge needs one row from each stream, not all of them. It can return its first row as soon as each process has produced one.
  - text: It combines partial aggregates, which a plain Gather cannot do
    why: Combining partials is the Finalize Aggregate's job, above either boundary node.
explain: Gather takes rows in arrival order. Gather Merge takes ordered streams and merges them, which is why the Sort sits below it and is executed once per process.
```
```quiz
id: qp-q6
question: Why can a median over a large table not be computed in parallel?
options:
  - text: The aggregate has no combine function, because a median cannot be derived from the medians of two halves
    correct: true
  - text: The table is not large enough for a parallel plan
    why: The same table parallelizes a count happily. The limit is in the aggregate.
  - text: Ordered-set aggregates are disabled for parallel query by a setting
    why: There is no such setting. The catalog simply has no combine function for it to use.
  - text: It needs a sort, and sorts cannot run below a Gather
    why: Sorts run below a Gather all the time, which is what Gather Merge merges.
explain: An aggregate goes parallel only if two partial results can be combined, which pg_aggregate records as the combine function. count combines with integer addition, avg combines its sum and count, and percentile_cont has nothing to combine.
```
```quiz
id: qp-q7
question: A count with a very selective filter plans as a plain Aggregate directly above a Gather, with no Partial Aggregate below it. What does that mean?
options:
  - text: The scanning is still divided, and the counting happens once in the leader because so few rows travel up
    correct: true
  - text: The plan is not parallel, since a parallel aggregate always has two stages
    why: The Parallel Seq Scan below the Gather is still shared out between the processes. Only the aggregate is above the line.
  - text: The planner made a mistake that a two-stage aggregate would fix
    why: It costed both shapes. With one matching row in a million, a partial aggregate is work that saves nothing.
  - text: The filter is evaluated in the leader rather than in the workers
    why: The Filter is on the scan node, below the boundary, so each process filters its own share.
explain: The boundary is what divides the work, not the aggregate. A two-stage aggregate pays off when it shrinks what crosses the Gather, and here almost nothing crosses it anyway.
```
```quiz
id: qp-q8
question: A parallel query is running. What do its workers look like in pg_stat_activity?
options:
  - text: One row each with leader_pid set to the leader's process id, a backend_type of parallel worker, and the leader's own query text
    correct: true
  - text: Nothing, because workers are threads inside the leader process
    why: They are separate processes with their own catalog rows, which is why the pool that limits them is a process limit.
  - text: One row each counted as a client backend, since they hold their own connections
    why: A parallel worker has no connection. The client backend count does not move when a query goes parallel.
  - text: One row for the group, with a worker count in a column
    why: There is a row per process. Counting the rows whose leader_pid is set is how you get the number.
explain: Workers are ordinary backends with leader_pid set and a backend_type of parallel worker, reporting their leader's query. A parallel query therefore raises the process count without raising the connection count.
```
```quiz
id: qp-q9
question: With parallel_leader_participation off, the loops under the Gather drop from three to two. What else changes?
options:
  - text: The per-loop row count rises, since the same rows are now divided between two processes instead of three
    correct: true
  - text: The total number of rows read falls by a third, since a process was taken away
    why: The table is the same size. The same rows are read by fewer processes, so each reads more.
  - text: Workers Launched drops from two to one
    why: The workers are unaffected. The setting only decides whether the leader takes a share of the scan.
  - text: Nothing else, because the setting only affects the plan's cost estimates
    why: The loops and the per-loop averages are both measurements, and both move.
explain: The leader stops scanning and only gathers. Two processes split the table, so the per-loop average goes up and the Gather receives two partial rows instead of three.
```
```mistakes
- claim: A node with loops of one below a Gather means the plan did not really run in parallel.
  reality: It means one process executed that node. A bitmap index scan is built once by design while the heap scan above it has a loop per process.
- claim: Only the nodes with Parallel in their name run in the workers.
  reality: Every node below the Gather runs in every process. The name tells you the node divides its input rather than repeating it.
- claim: Turning off enable_parallel_hash just makes the hash join a bit slower.
  reality: It makes each process scan the whole inner table and build its own hash table. Three processes become three full scans and three copies.
- claim: A row estimate of four hundred and sixteen thousand on a million-row table means the statistics are wrong.
  reality: Estimates below a Gather are per process. The planner divides by two point four for two workers and a participating leader.
- claim: Gather Merge sorts the rows coming back from the workers.
  reality: Each process sorts its own share in a Sort node below the boundary. The merge node only interleaves streams that are already in order.
- claim: An aggregate above a Gather with no Partial Aggregate under it is a serial plan.
  reality: The scan below the Gather is still shared out. The planner chose to count once in the leader because almost nothing crosses the boundary.
- claim: Any aggregate can be computed in parallel if the table is large enough.
  reality: It needs a combine function in pg_aggregate. percentile_cont has none and cannot have one.
- claim: The per-worker lines in a verbose plan are reproducible numbers to compare across runs.
  reality: The split of pages between processes changes from run to run. The labels and the totals are stable, the shares are not.
- claim: A parallel query uses extra connections, so the connection limit covers it.
  reality: Workers are backends without connections. They come out of max_worker_processes, which is why a safe connection count can still be three times as many processes.
- claim: Raising max_parallel_workers_per_gather gives a query more workers.
  reality: It raises a ceiling. The request comes from the size of the table, so a plan already below the old ceiling asks for exactly the same number.
```
## Practice

```task
id: qp-read-the-boundary
title: "Read the boundary"
goal: |
  A table `yq_a` is built with six hundred thousand rows, which is thirty megabytes and comfortably above the threshold for a parallel scan.

  Take the plan of a count over the whole table and read the boundary out of it. Write four files.

  1. `nodes.txt` -- the four node names of the plan, one per line, in the order they are printed, with the leading spaces and arrows removed and the Workers Planned line left out.
  2. `loops.txt` -- the line `the scan ran in N processes`, with N taken from the loop count on the parallel scan.
  3. `total.txt` -- the line `the scan read N rows`, with N computed from the scan's own numbers as the per-loop rows times the loops.
  4. `gather.txt` -- the line `the finalize returned A and the gather returned B`, with the two actual row counts as the plan prints them.
folder: /home/learner/lab/qp-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yq_a cascade" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "create table yq_a (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into yq_a select g, g % 1000, 'row ' || g from generate_series(1, 600000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yq_a" > /dev/null
hints:
  - "The -tAq flags give you the plan with no header and no row count, which is what you want to feed to sed."
  - "A plan line under the top node starts with spaces and then an arrow, so one sed with two expressions cleans both off."
  - "awk will multiply the two numbers for you if you pull them out with a sed capture first, and printf with %d prints the product without a decimal point."
checks:
  - name: the four nodes in plan order
    run: cd /home/learner/lab/qp-lab/one && test -s nodes.txt && cat nodes.txt
    expect: |
      Finalize Aggregate
      Gather
      Partial Aggregate
      Parallel Seq Scan on yq_a
  - name: three processes ran the scan
    run: cd /home/learner/lab/qp-lab/one && test -s loops.txt && cat loops.txt
    expect: |
      the scan ran in 3 processes
  - name: the per-loop rows times the loops is the table
    run: cd /home/learner/lab/qp-lab/one && test -s total.txt && cat total.txt
    expect: |
      the scan read 600000 rows
  - name: one row out of the finalize and three into it
    run: cd /home/learner/lab/qp-lab/one && test -s gather.txt && cat gather.txt
    expect: |
      the finalize returned 1.00 and the gather returned 3.00
solution: |
  cd /home/learner/lab/qp-lab/one
  rm -f nodes.txt loops.txt total.txt gather.txt
  psql -tAq -c "explain (costs off) select count(*) from yq_a" | grep -v "Workers Planned" | sed 's/^ *//; s/^-> *//' > nodes.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from yq_a" | grep "Parallel Seq Scan" | grep -o "loops=[0-9]*" | sed 's/loops=/the scan ran in /; s/$/ processes/' > loops.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from yq_a" | grep "Parallel Seq Scan" | sed -E 's/.*actual rows=([0-9.]+) loops=([0-9]+).*/\1 \2/' | awk '{printf "the scan read %d rows\n", $1 * $2}' > total.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from yq_a" | grep -E "Gather|Finalize Aggregate" | grep -o "rows=[0-9.]*" | tr '\n' ' ' | sed -E 's/rows=([0-9.]+) rows=([0-9.]+) */the finalize returned \1 and the gather returned \2/' > gather.txt
```

```task
id: qp-which-process-ran-what
title: "Which process ran what"
goal: |
  A table `yq_b` of six hundred thousand rows with an index on `amount`, and a smaller table `yq_c` of a hundred thousand rows with a primary key, are built for you.

  Find out which nodes below a boundary ran in every process and which did not. Write four files.

  1. `bitmap.txt` -- the two bitmap node names of a plan that counts the rows with an `amount` between one and two hundred, each followed by ` with loops N`, with the index scan and the heap scan both there. Index scans and index-only scans have to be turned off in the same session for the planner to choose a bitmap.
  2. `shared.txt` -- three lines from the plan of a count over the join of the two tables on `yq_c.id` and `yq_b.amount`, being the join node, the hash build node and the scan under the hash, with the spaces and arrows removed.
  3. `private.txt` -- the same three lines from the same plan with `enable_parallel_hash` turned off.
  4. `leader.txt` -- the line `N processes read R rows each` from a count over `yq_b` with `parallel_leader_participation` turned off.
folder: /home/learner/lab/qp-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yq_b cascade" -c "drop table if exists yq_c cascade" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "create table yq_b (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into yq_b select g, g % 1000, 'row ' || g from generate_series(1, 600000) g" -c "create index yq_b_amount on yq_b (amount)" -c "create table yq_c (id bigint primary key, tag text not null) with (autovacuum_enabled = off)" -c "insert into yq_c select g, 'tag ' || (g % 50) from generate_series(1, 100000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yq_b" -c "vacuum (analyze) yq_c" > /dev/null
hints:
  - "A setting given with its own -c flag applies to the rest of the same psql invocation, which is how you get a plan under a changed setting."
  - "Both bitmap node lines contain the word Bitmap and the condition lines do not, so one grep is enough for the first file."
  - "For the join files, throwing away the lines with Cond in them and the lines that name the larger table leaves exactly the three nodes asked for."
checks:
  - name: one process built the bitmap and three scanned the heap
    run: cd /home/learner/lab/qp-lab/two && test -s bitmap.txt && cat bitmap.txt
    expect: |
      Parallel Bitmap Heap Scan on yq_b with loops 3
      Bitmap Index Scan on yq_b_amount with loops 1
  - name: one hash table built between the processes
    run: cd /home/learner/lab/qp-lab/two && test -s shared.txt && cat shared.txt
    expect: |
      Parallel Hash Join
      Parallel Hash
      Parallel Index Only Scan using yq_c_pkey on yq_c b
  - name: and one private copy in each of them
    run: cd /home/learner/lab/qp-lab/two && test -s private.txt && cat private.txt
    expect: |
      Hash Join
      Hash
      Seq Scan on yq_c b
  - name: without the leader the shares get bigger
    run: cd /home/learner/lab/qp-lab/two && test -s leader.txt && cat leader.txt
    expect: |
      2 processes read 300000.00 rows each
solution: |
  cd /home/learner/lab/qp-lab/two
  rm -f bitmap.txt shared.txt private.txt leader.txt
  psql -tAq -c "set enable_indexonlyscan = off" -c "set enable_indexscan = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from yq_b where amount between 1 and 200" | grep "Bitmap" | sed 's/^ *//; s/^-> *//' | sed -E 's/ [(]actual rows=[0-9.]+ loops=([0-9]+)[)]/ with loops \1/' > bitmap.txt
  psql -tAq -c "explain (costs off) select count(*) from yq_b a join yq_c b on b.id = a.amount" | sed 's/^ *//; s/^-> *//' | grep -vE "Cond|Aggregate|Gather|Workers|on yq_b" > shared.txt
  psql -tAq -c "set enable_parallel_hash = off" -c "explain (costs off) select count(*) from yq_b a join yq_c b on b.id = a.amount" | sed 's/^ *//; s/^-> *//' | grep -vE "Cond|Aggregate|Gather|Workers|on yq_b" > private.txt
  psql -tAq -c "set parallel_leader_participation = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from yq_b" | grep "Parallel Seq Scan" | sed -E 's/.*actual rows=([0-9.]+) loops=([0-9]+).*/\2 processes read \1 rows each/' > leader.txt
```

```task
id: qp-the-workers-and-the-engines
title: "The workers and the engines"
goal: |
  A table `yq_d` of six hundred thousand rows and a function `yq_hold` that sleeps for two seconds on every hundred thousandth row are built for you, along with a MySQL table `yq_m` and a SQLite database `yq.db` in the task folder.

  Catch a parallel query's workers in the catalog, then ask the other two engines what they will say about threads. Write four files.

  1. `workers.txt` -- the line `parallel worker | 2` taken from `pg_stat_activity` while a count over `yq_d` with `yq_hold` in its predicate is running in the background, grouped by backend type.
  2. `notclient.txt` -- the line `2 workers and 0 of them are client backends`, from the same view while the same query runs.
  3. `mysql.txt` -- two lines, the one-line tree plan of a count over `yq_m` with its leading spaces removed, and then the line `the plan says nothing about threads`, which is what a case-insensitive count of thread in that plan comes to.
  4. `sqlite.txt` -- the line `threads 0 then 4`, from the thread pragma before and after setting it.
folder: /home/learner/lab/qp-lab/three
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yq_d cascade" -c "drop function if exists yq_hold(bigint)" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "create table yq_d (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into yq_d select g, g % 1000, 'row ' || g from generate_series(1, 600000) g" -c "create function yq_hold(i bigint) returns boolean language plpgsql parallel safe as \$\$ begin if i % 100000 = 0 then perform pg_sleep(2); end if; return true; end \$\$" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yq_d" > /dev/null
  rm -f yq.db
  sqlite3 yq.db "create table t (id integer primary key, amount int not null); insert into t (id, amount) select value, value % 1000 from generate_series(1, 200000);"
  mysql learner -B --raw -e "drop table if exists yq_m; create table yq_m (id int primary key, amount int not null) engine = innodb; set session cte_max_recursion_depth = 300000; insert into yq_m select seq, seq % 1000 from (with recursive s (seq) as (select 1 union all select seq + 1 from s where seq < 200000) select seq from s) g;" > /dev/null
hints:
  - "Start the slow query in the background with a trailing ampersand, and wait for the workers to appear by polling the view rather than by sleeping a fixed number of seconds."
  - "A count with an aggregate in the GROUP BY is refused, so group in a subquery and build the line from its two columns outside."
  - "A filtered aggregate counts the rows matching a condition inside the same scan, which is how one query gives both numbers for the second file."
checks:
  - name: the workers are in the catalog as workers
    run: cd /home/learner/lab/qp-lab/three && test -s workers.txt && cat workers.txt
    expect: |
      parallel worker | 2
  - name: and none of them holds a connection
    run: cd /home/learner/lab/qp-lab/three && test -s notclient.txt && cat notclient.txt
    expect: |
      2 workers and 0 of them are client backends
  - name: MySQL counts the rows and says nothing about threads
    run: cd /home/learner/lab/qp-lab/three && test -s mysql.txt && cat mysql.txt
    expect: |
      -> Count rows in yq_m
      the plan says nothing about threads
  - name: SQLite takes the pragma and uses it only for sorting
    run: cd /home/learner/lab/qp-lab/three && test -s sqlite.txt && cat sqlite.txt
    expect: |
      threads 0 then 4
solution: |
  cd /home/learner/lab/qp-lab/three
  rm -f workers.txt notclient.txt mysql.txt sqlite.txt
  psql -q -c "select count(*) from yq_d where yq_hold(id)" > /dev/null 2>&1 &
  for i in 1 2 3 4 5 6 7 8 9 10; do
    N=$(psql -tAq -c "select count(*) from pg_stat_activity where leader_pid is not null")
    if [ "$N" = "2" ]; then break; fi
    sleep 1
  done
  psql -tAq -c "select bt || ' | ' || n from (select backend_type as bt, count(*) as n from pg_stat_activity where leader_pid is not null group by 1) s" > workers.txt
  psql -tAq -c "select count(*) || ' workers and ' || count(*) filter (where backend_type = 'client backend') || ' of them are client backends' from pg_stat_activity where leader_pid is not null" > notclient.txt
  wait
  mysql learner -N -B --raw -e "explain format=tree select count(*) from yq_m" | sed 's/^ *//' | sed '/^$/d' > mysql.txt
  mysql learner -N -B --raw -e "explain format=tree select count(*) from yq_m" | grep -ci thread | sed 's/^0$/the plan says nothing about threads/' >> mysql.txt
  D=$(sqlite3 yq.db "pragma threads")
  F=$(sqlite3 yq.db "pragma threads = 4; pragma threads" | tail -1)
  echo "threads $D then $F" > sqlite.txt
```
