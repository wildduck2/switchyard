---
id: planner-settings
title: "Planner settings"
summary: "The switches that tell the planner what it may not use, the cost constants that tell it what the hardware costs, and the line between the ones that belong in a configuration file and the ones that belong in a session."
minutes: 55
objectives:
  - "List the four planner categories and say why every setting in all four is `user` context."
  - "Read a plan's cost out of the cost constants by hand, and change one constant to move the plan."
  - "Use the `enable_` switches to find out what the planner was weighing, and explain why they do not forbid anything."
  - "Set `random_page_cost` and `effective_cache_size` for a cluster, and say why the switches do not belong there."
  - "Do the same job in MySQL with `optimizer_switch` and the cost tables, and in SQLite, which has neither."
---

Every lesson in this module so far has been about settings that change what the
server does. This one is about settings that change what the server *thinks*,
which is a different kind of thing and wants a different kind of care.

Nothing in this category makes a query faster or slower by itself. The planner
takes a parse tree and produces a plan, and to choose between the plans it could
produce it needs two kinds of information: statistics about the data, which come
from `ANALYZE` and are not settings, and a model of what the machine costs,
which is settings. Change the model and the planner chooses differently. It may
choose better. It may choose worse. The query that was running is unaffected
either way, because the only thing that moved was an arithmetic constant inside
a cost function.

That is why these settings behave unlike every other group in this module. They
are all changeable by any session, none of them needs a restart, and the two
most common mistakes are the mirror image of each other: putting a switch into
the configuration file that was only ever meant for one session, and leaving a
cost constant at a default that was chosen for a spinning disk in 1999.

We will do this on a cluster of its own again, with autovacuum off so that the
statistics do not move underneath a measurement.

```console runnable
$ initdb -D pc -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1; echo "autovacuum = off" >> pc/postgresql.conf; echo initdb ok
initdb ok
```

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5449 -k /home/learner/lab/pl" start | tail -1
server started
```

Everything below talks to that cluster, so the connection variables are exported
once.

```console runnable
$ export PGHOST=/home/learner/lab/pl PGPORT=5449 PGDATABASE=postgres
```

```console runnable
$ psql -tAq -c "select version()" | cut -c 1-22
PostgreSQL 18.6 (Ubunt
```

## The four categories

The planner's settings are not one category but four, and the split is a real
one rather than a filing convenience.

```console runnable
$ psql -c "select category, count(*) from pg_settings where category like 'Query Tuning%' group by 1 order by 1"
                  category                   | count 
---------------------------------------------+-------
 Query Tuning / Genetic Query Optimizer      |     7
 Query Tuning / Other Planner Options        |     8
 Query Tuning / Planner Cost Constants       |    13
 Query Tuning / Planner Method Configuration |    24
(4 rows)
```

The method configuration is the switches: twenty four booleans, one per kind of
plan node. The cost constants are the model of the machine. The genetic query
optimizer is the fallback planner for joins too wide to plan exhaustively. The
other planner options are the leftovers, and they are the most interesting of
the four because each one is its own small story.

Before anything else, the column that governs the whole lesson.

```console runnable
$ psql -tAq -c "select count(*) filter (where context = 'user') || ' of ' || count(*) || ' are user context' from pg_settings where category like 'Query Tuning%'"
52 of 52 are user context
```

Fifty two settings, and every single one of them is `user` context. There is no
planner setting that needs a restart, no planner setting that needs a reload,
and no planner setting an ordinary role may not change for itself. Compare that
with the last four lessons, where a wrong value could refuse to start the server
or silently halve its durability. Here the worst case is a slow query.

That fact is the reason the planner settings are the easiest group to
experiment with and the easiest group to leave a mess in. A session can set any
of them; nothing stops a session from setting one and never setting it back.

## The twenty four switches

```console runnable
$ psql -c "select name, setting from pg_settings where category = 'Query Tuning / Planner Method Configuration' order by 1 limit 12"
            name            | setting 
----------------------------+---------
 enable_async_append        | on
 enable_bitmapscan          | on
 enable_distinct_reordering | on
 enable_gathermerge         | on
 enable_group_by_reordering | on
 enable_hashagg             | on
 enable_hashjoin            | on
 enable_incremental_sort    | on
 enable_indexonlyscan       | on
 enable_indexscan           | on
 enable_material            | on
 enable_memoize             | on
(12 rows)
```

```console runnable
$ psql -c "select name, setting from pg_settings where category = 'Query Tuning / Planner Method Configuration' order by 1 offset 12"
              name              | setting 
--------------------------------+---------
 enable_mergejoin               | on
 enable_nestloop                | on
 enable_parallel_append         | on
 enable_parallel_hash           | on
 enable_partition_pruning       | on
 enable_partitionwise_aggregate | off
 enable_partitionwise_join      | off
 enable_presorted_aggregate     | on
 enable_self_join_elimination   | on
 enable_seqscan                 | on
 enable_sort                    | on
 enable_tidscan                 | on
(12 rows)
```

The naming is completely regular: `enable_` plus the name of a plan node. If you
have read a plan and seen a node type, as [[explain-and-the-planner]] did at
length, there is a switch with that name.

Twenty two of the twenty four are on. The two that are off are worth knowing by
name.

```console runnable
$ psql -tAq -c "select name from pg_settings where category = 'Query Tuning / Planner Method Configuration' and setting = 'off'"
enable_partitionwise_aggregate
enable_partitionwise_join
```

Those two are off not because they are bad but because they cost planning time
on partitioned tables and only pay for themselves when the partitions are large.
They are the only two planner switches that anybody sets to `on` in a
configuration file on purpose.

## What a switch actually does

This is the part that is almost always taught wrong. Read the names and you
would think `enable_seqscan = off` forbids sequential scans. It does not. It
makes them expensive, and if the only plan available is a sequential scan, the
planner uses one anyway.

Start from the plan the server picks on its own.

```console runnable
$ psql -q -c "create table t as select g i, (g % 1000) k, 'row ' || g s from generate_series(1, 500000) g" > /dev/null; psql -q -c "create index t_k on t (k)" > /dev/null; psql -q -c "vacuum analyze t" > /dev/null; echo table loaded
table loaded
```

```console runnable
$ psql -tAq -c "select pg_size_pretty(pg_relation_size('t')) || ' heap, ' || pg_size_pretty(pg_relation_size('t_k')) || ' index, ' || pg_relation_size('t') / 8192 || ' pages'"
25 MB heap, 3600 kB index, 3200 pages
```

```console runnable
$ psql -c "explain (costs off) select * from t where k = 7"
           QUERY PLAN           
--------------------------------
 Bitmap Heap Scan on t
   Recheck Cond: (k = 7)
   ->  Bitmap Index Scan on t_k
         Index Cond: (k = 7)
(4 rows)
```

A bitmap scan, which is the usual answer for a few hundred rows out of half a
million. Now turn off the index scan.

```console runnable
$ psql -c "set enable_indexscan = off" -c "explain (costs off) select * from t where k = 7"
SET
           QUERY PLAN           
--------------------------------
 Bitmap Heap Scan on t
   Recheck Cond: (k = 7)
   ->  Bitmap Index Scan on t_k
         Index Cond: (k = 7)
(4 rows)
```

Nothing changed, and that is correct. `enable_indexscan` governs the *Index
Scan* node. A *Bitmap Index Scan* is a different node with a different switch.
This is the first thing the switches teach you: they are named after plan nodes,
not after intentions, and if you want to take away an access path you have to
know which node it is.

```console runnable
$ psql -c "set enable_indexscan = off" -c "set enable_bitmapscan = off" -c "explain (costs off) select * from t where k = 7"
SET
SET
          QUERY PLAN          
------------------------------
 Gather
   Workers Planned: 2
   ->  Parallel Seq Scan on t
         Filter: (k = 7)
(4 rows)
```

With both index paths gone, the planner falls back to reading the whole table.
Now take that away too, which leaves it nothing at all.

```console runnable
$ psql -c "set enable_indexscan = off" -c "set enable_bitmapscan = off" -c "set enable_seqscan = off" -c "explain (costs off) select * from t where k = 7"
SET
SET
SET
           QUERY PLAN           
--------------------------------
 Bitmap Heap Scan on t
   Disabled: true
   Recheck Cond: (k = 7)
   ->  Bitmap Index Scan on t_k
         Index Cond: (k = 7)
(5 rows)
```

It went back to the bitmap scan, and said so: `Disabled: true`. The node is the
cheapest available plan even carrying the penalty, so the planner used it and
marked it. In versions before 17 the same situation showed up as a plan with a
cost of around ten billion, and reading a plan meant knowing that
`cost=10000000000.00` was a flag rather than a number. The explicit field is a
great deal easier to see.

The same thing happens one level up, with a node that is not an access path at
all.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set enable_sort = off" -c "explain (costs on, buffers off) select * from t order by s"
SET
SET
                           QUERY PLAN                           
----------------------------------------------------------------
 Sort  (cost=65783.92..67033.92 rows=500000 width=18)
   Disabled: true
   Sort Key: s
   ->  Seq Scan on t  (cost=0.00..8200.00 rows=500000 width=18)
(4 rows)
```

There is no way to produce sorted output without sorting, so the sort happens,
marked. A switch is a thumb on the scale, not a prohibition.

Which is exactly why the switches are a diagnostic tool and not a tuning tool.
Turning one off and re-reading the plan tells you what the planner's second
choice was and what it thought that choice cost. That is a question worth asking
when a plan surprises you, and it is one of the first moves [[query-tuning]]
reaches for. It is not an instruction worth leaving in a configuration file,
because the conditions that made the second choice better today will not hold
next month, and nothing will tell you.

```console runnable
$ psql -tAq -c "set enable_seqscan = off" -c "select setting, reset_val, source from pg_settings where name = 'enable_seqscan'"
off|on|session
```

The session set it, `reset_val` remembers that the cluster's answer is `on`, and
the source says `session`. A `reset enable_seqscan`, or simply a new connection,
puts it back.

## The cost constants

The thirteen constants are the planner's model of the machine.

```console runnable
$ psql -c "select name, setting, unit from pg_settings where category = 'Query Tuning / Planner Cost Constants' order by 1"
             name             | setting | unit 
------------------------------+---------+------
 cpu_index_tuple_cost         | 0.005   | 
 cpu_operator_cost            | 0.0025  | 
 cpu_tuple_cost               | 0.01    | 
 effective_cache_size         | 524288  | 8kB
 jit_above_cost               | 100000  | 
 jit_inline_above_cost        | 500000  | 
 jit_optimize_above_cost      | 500000  | 
 min_parallel_index_scan_size | 64      | 8kB
 min_parallel_table_scan_size | 1024    | 8kB
 parallel_setup_cost          | 1000    | 
 parallel_tuple_cost          | 0.1     | 
 random_page_cost             | 4       | 
 seq_page_cost                | 1       | 
(13 rows)
```

Five of them are the model proper, three are about when to compile a query to
machine code, three are about parallel plans, one is a lie the planner is told
about the operating system, and one is the unit the other costs are measured in.

There is no unit at the bottom. A cost of 1.0 is one sequential page read,
because `seq_page_cost` is 1.0 and everything else is defined relative to it.
Change `seq_page_cost` and you have not made the planner think pages are
expensive; you have changed what one cost unit means, and every other constant
has quietly become cheaper. That is why nobody changes `seq_page_cost` and
everybody changes `random_page_cost`.

The arithmetic is simple enough to do by hand, which is the best way to believe
it.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain (costs on, buffers off) select count(*) from t"
SET
                          QUERY PLAN                           
---------------------------------------------------------------
 Aggregate  (cost=9450.00..9450.01 rows=1 width=8)
   ->  Seq Scan on t  (cost=0.00..8200.00 rows=500000 width=0)
(2 rows)
```

Three thousand two hundred pages at `seq_page_cost`, five hundred thousand rows
at `cpu_tuple_cost`, and five hundred thousand rows through the aggregate at
`cpu_operator_cost`.

```console runnable
$ psql -tAq -c "select 3200 * 1.0 || ' pages, ' || 500000 * 0.01 || ' tuples, ' || 500000 * 0.0025 || ' operator, ' || (3200 * 1.0 + 500000 * 0.01 + 500000 * 0.0025) || ' total'"
3200.0 pages, 5000.00 tuples, 1250.0000 operator, 9450.0000 total
```

Eight thousand two hundred for the scan, and nine thousand four hundred and
fifty once the aggregate has looked at every row, to the last decimal place.
There is no mystery in a cost number. It is a short sum over four constants and
two statistics, and the two statistics are `relpages` and `reltuples`, which
`VACUUM` sets exactly rather than estimating.

Row *estimates* are a different matter: they come from a random sample taken by
`ANALYZE`, so the `rows=` figure for a predicate moves a little every time the
table is analysed. That is why most of the plans below are printed without
costs. The shape is the lesson; the fourth decimal place is noise.

Double the page cost and the sum moves, and so does the plan.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set seq_page_cost = 2" -c "explain (costs on, buffers off) select count(*) from t"
SET
SET
                                   QUERY PLAN                                   
--------------------------------------------------------------------------------
 Aggregate  (cost=10618.42..10618.43 rows=1 width=8)
   ->  Index Only Scan using t_k on t  (cost=0.42..9368.42 rows=500000 width=0)
(2 rows)
```

At twice the price per page, reading three thousand two hundred heap pages costs
more than walking an index of four hundred and fifty, so the index wins. Nothing
about the machine changed. One constant did.

## The one constant worth changing

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select * from t where k < 300"
SET
           QUERY PLAN           
--------------------------------
 Bitmap Heap Scan on t
   Recheck Cond: (k < 300)
   ->  Bitmap Index Scan on t_k
         Index Cond: (k < 300)
(4 rows)
```

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set random_page_cost = 1.1" -c "explain (costs off) select * from t where k < 300"
SET
SET
        QUERY PLAN         
---------------------------
 Index Scan using t_k on t
   Index Cond: (k < 300)
(2 rows)
```

`random_page_cost` is the ratio between a random page read and a sequential one.
The default of 4.0 says a random read costs four times a sequential read, which
was roughly true of a spinning disk and is wildly wrong for anything made this
decade. On an SSD the real ratio is close to 1.0, and on a table that is mostly
in the buffer cache it is closer still.

Set it to 1.1 and the planner stops being afraid of the index. This is the
single most valuable planner setting there is, and the one most often left at
its default. The value of 1.1 rather than 1.0 is conventional: it keeps a small
preference for sequential reads, which are still cheaper in reality because of
readahead.

`effective_cache_size` is the other half of the same idea, and it is not an
allocation. The server does not reserve it, touch it or know whether it exists.
It is a number the planner is told to assume about how much of the table is
likely to be in memory somewhere, counting the operating system's page cache as
well as the shared buffers.

```console runnable
$ psql -q -c "create table d as select g i from generate_series(1, 200) g" > /dev/null; psql -q -c "vacuum analyze d" > /dev/null; echo small table loaded
small table loaded
```

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set enable_bitmapscan = off" -c "set effective_cache_size = '4MB'" -c "explain (costs off) select * from d join t on t.k = d.i"
SET
SET
SET
        QUERY PLAN         
---------------------------
 Hash Join
   Hash Cond: (t.k = d.i)
   ->  Seq Scan on t
   ->  Hash
         ->  Seq Scan on d
(5 rows)
```

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set enable_bitmapscan = off" -c "set effective_cache_size = '16GB'" -c "explain (costs off) select * from d join t on t.k = d.i"
SET
SET
SET
           QUERY PLAN            
---------------------------------
 Merge Join
   Merge Cond: (t.k = d.i)
   ->  Index Scan using t_k on t
   ->  Sort
         Sort Key: d.i
         ->  Seq Scan on d
(6 rows)
```

A hash join at four megabytes, a merge join at sixteen gigabytes. The planner
decided that with that much cache the repeated index lookups a merge join needs
would mostly be hits, and the merge became cheaper than building a hash table
over half a million rows. The usual starting value is half to three quarters of
the machine's memory, because the operating system is caching the data files
whether Postgres knows it or not.

## The parallel constants

Three of the thirteen decide whether a plan gets workers at all.

```console runnable
$ psql -c "explain (costs on, buffers off) select count(*) from t"
                                     QUERY PLAN                                     
------------------------------------------------------------------------------------
 Finalize Aggregate  (cost=6804.38..6804.39 rows=1 width=8)
   ->  Gather  (cost=6804.17..6804.38 rows=2 width=8)
         Workers Planned: 2
         ->  Partial Aggregate  (cost=5804.17..5804.18 rows=1 width=8)
               ->  Parallel Seq Scan on t  (cost=0.00..5283.33 rows=208333 width=0)
(5 rows)
```

```console runnable
$ psql -c "set min_parallel_table_scan_size = '1GB'" -c "set enable_indexonlyscan = off" -c "explain (costs on, buffers off) select count(*) from t"
SET
SET
                          QUERY PLAN                           
---------------------------------------------------------------
 Aggregate  (cost=9450.00..9450.01 rows=1 width=8)
   ->  Seq Scan on t  (cost=0.00..8200.00 rows=500000 width=0)
(2 rows)
```

`min_parallel_table_scan_size` is a floor: a table smaller than it is never
scanned in parallel. Raise it above the table and the Gather disappears, and the
cost goes back to the nine thousand four hundred and fifty we worked out by
hand.

```console runnable
$ psql -c "set parallel_setup_cost = 0" -c "set parallel_tuple_cost = 0" -c "explain (costs on, buffers off) select count(*) from t"
SET
SET
                                     QUERY PLAN                                     
------------------------------------------------------------------------------------
 Finalize Aggregate  (cost=5804.18..5804.19 rows=1 width=8)
   ->  Gather  (cost=5804.17..5804.18 rows=2 width=8)
         Workers Planned: 2
         ->  Partial Aggregate  (cost=5804.17..5804.18 rows=1 width=8)
               ->  Parallel Seq Scan on t  (cost=0.00..5283.33 rows=208333 width=0)
(5 rows)
```

`parallel_setup_cost` is a fixed charge of a thousand added to every parallel
plan, standing for the cost of starting the workers and the shared memory they
need. It is what stops the planner from parallelising a query that takes four
milliseconds. Set it to zero and the Gather's cost drops by exactly a thousand,
which is a good way to see that it really is a flat addition rather than a
multiplier.

## When a query is compiled

```console runnable
$ psql -c "select name, setting from pg_settings where name like 'jit%' order by 1"
          name           | setting 
-------------------------+---------
 jit                     | on
 jit_above_cost          | 100000
 jit_debugging_support   | off
 jit_dump_bitcode        | off
 jit_expressions         | on
 jit_inline_above_cost   | 500000
 jit_optimize_above_cost | 500000
 jit_profiling_support   | off
 jit_provider            | llvmjit
 jit_tuple_deforming     | on
(10 rows)
```

Three of the cost constants are thresholds rather than prices. When a plan's
total cost is above `jit_above_cost`, the expressions in it are compiled to
machine code before execution instead of being walked as a tree; above the other
two, the compiler also inlines and optimises. The defaults are high on purpose,
because compiling takes real time and only pays off on a query that is going to
run for a while.

Our aggregate costs about six thousand eight hundred, well under the hundred
thousand threshold, so nothing is compiled.

```console runnable
$ psql -c "explain (analyze, costs on, timing off, buffers off) select count(*) from t" 2>&1 | grep -E "Aggregate|JIT|Functions|Options" | head -4
 Finalize Aggregate  (cost=6804.38..6804.39 rows=1 width=8) (actual rows=1.00 loops=1)
         ->  Partial Aggregate  (cost=5804.17..5804.18 rows=1 width=8) (actual rows=1.00 loops=3)
```

Drop the threshold to zero and the same query is compiled.

```console runnable
$ psql -c "set jit_above_cost = 0" -c "set jit_optimize_above_cost = -1" -c "set jit_inline_above_cost = -1" -c "explain (analyze, costs on, timing off, buffers off) select count(*) from t" 2>&1 | grep -E "JIT|Functions|Options"
 JIT:
   Functions: 8
   Options: Inlining false, Optimization false, Expressions true, Deforming true
```

Eight functions compiled, with inlining and optimisation left off because their
thresholds were set below zero, which disables them. On a query this short the
compilation costs more than it saves, which is the whole reason the default is
a hundred thousand rather than nothing. The deeper story of what gets compiled
and when belongs to [[parallel-query-and-jit]].

## Total cost and first row

Everything so far has compared total costs. The planner actually tracks two
numbers per node, a startup cost and a total cost, and which one it optimises
for depends on what is asking.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set random_page_cost = 200" -c "explain (costs on, buffers off) select * from t order by k" | awk '{ out = ""; rest = $0; while (match(rest, /[0-9]+\.[0-9][0-9]/)) { v = substr(rest, RSTART, RLENGTH); r = (v + 0 > 100000) ? sprintf("%d", int(v / 1000 + 0.5) * 1000) : v; out = out substr(rest, 1, RSTART - 1) r; rest = substr(rest, RSTART + RLENGTH) } print out rest }'
SET
SET
                           QUERY PLAN                           
----------------------------------------------------------------
 Sort  (cost=353000..354000 rows=500000 width=18)
   Sort Key: k
   ->  Seq Scan on t  (cost=0.00..8200.00 rows=500000 width=18)
(3 rows)
```

A sort: expensive to start, because nothing comes out until every row is in,
but cheaper overall than walking an index with `random_page_cost` set
absurdly high. Now ask for the same rows through a cursor.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set random_page_cost = 200" -c "set cursor_tuple_fraction = 0.0001" -c "begin" -c "explain (costs on, buffers off) declare c cursor for select * from t order by k" | awk '{ out = ""; rest = $0; while (match(rest, /[0-9]+\.[0-9][0-9]/)) { v = substr(rest, RSTART, RLENGTH); r = (v + 0 > 100000) ? sprintf("%d", int(v / 1000 + 0.5) * 1000) : v; out = out substr(rest, 1, RSTART - 1) r; rest = substr(rest, RSTART + RLENGTH) } print out rest }'
SET
SET
SET
BEGIN
                               QUERY PLAN                               
------------------------------------------------------------------------
 Index Scan using t_k on t  (cost=0.42..737000 rows=500000 width=18)
(1 row)
```

The index scan, whose total is twice the sort's but whose first row costs
nothing. `cursor_tuple_fraction` is the planner's guess at how much of a cursor
a client will actually read; at the default of 0.1 it optimises for a tenth, and
at one ten-thousandth it optimises almost entirely for the first row. If an
application opens cursors and reads a handful of rows from each, that default is
costing it.

The costs above a hundred thousand are rounded to the nearest thousand here,
because the index scan's total depends on a correlation statistic that moves
slightly with each sample.

## How many join orders the planner will consider

A query joining n tables has a number of possible join orders that grows faster
than anything else in the planner. Two settings put a ceiling on how many the
planner will look at, and a third replaces the search entirely once the ceiling
is passed.

```console runnable
$ psql -q -c "create table a1 as select g i from generate_series(1,100) g" > /dev/null; psql -q -c "create table a2 as select g i from generate_series(1,100) g" > /dev/null; psql -q -c "create table a3 as select g i from generate_series(1,100) g" > /dev/null; psql -q -c "analyze a1" > /dev/null; psql -q -c "analyze a2" > /dev/null; psql -q -c "analyze a3" > /dev/null; echo three tables loaded
three tables loaded
```

```console runnable
$ psql -c "explain (costs off) select * from a1 join (a2 join a3 on a2.i = a3.i) on a1.i = a2.i"
            QUERY PLAN            
----------------------------------
 Hash Join
   Hash Cond: (a2.i = a3.i)
   ->  Hash Join
         Hash Cond: (a1.i = a2.i)
         ->  Seq Scan on a1
         ->  Hash
               ->  Seq Scan on a2
   ->  Hash
         ->  Seq Scan on a3
(9 rows)
```

The query was written with `a2` and `a3` joined to each other first, and the
planner ignored that and built its own order. That is the normal and desirable
behaviour: `join_collapse_limit` is the number of items the planner will flatten
an explicit `JOIN` tree into before planning, and at the default of 8 a
three-way join is flattened completely.

```console runnable
$ psql -c "set join_collapse_limit = 1" -c "explain (costs off) select * from a1 join (a2 join a3 on a2.i = a3.i) on a1.i = a2.i"
SET
            QUERY PLAN            
----------------------------------
 Hash Join
   Hash Cond: (a2.i = a1.i)
   ->  Hash Join
         Hash Cond: (a2.i = a3.i)
         ->  Seq Scan on a2
         ->  Hash
               ->  Seq Scan on a3
   ->  Hash
         ->  Seq Scan on a1
(9 rows)
```

At 1 it flattens nothing, so the written nesting is the join order. The shape is
the same but the conditions moved: `a2` joined to `a3` first, exactly as
written, and `a1` joined to the result. That is the escape hatch for a query
whose join order the planner keeps getting wrong, and it is a blunt one, because
it applies to every join in the statement.

`from_collapse_limit` is the same idea for subqueries in the `FROM` clause
rather than explicit `JOIN` syntax.

```console runnable
$ psql -c "explain (costs off) select * from a1, (select a2.i x from a2, a3 where a2.i = a3.i) s where a1.i = s.x"
            QUERY PLAN            
----------------------------------
 Hash Join
   Hash Cond: (a2.i = a3.i)
   ->  Hash Join
         Hash Cond: (a1.i = a2.i)
         ->  Seq Scan on a1
         ->  Hash
               ->  Seq Scan on a2
   ->  Hash
         ->  Seq Scan on a3
(9 rows)
```

```console runnable
$ psql -c "set from_collapse_limit = 1" -c "explain (costs off) select * from a1, (select a2.i x from a2, a3 where a2.i = a3.i) s where a1.i = s.x"
SET
            QUERY PLAN            
----------------------------------
 Hash Join
   Hash Cond: (a2.i = a1.i)
   ->  Hash Join
         Hash Cond: (a2.i = a3.i)
         ->  Seq Scan on a2
         ->  Hash
               ->  Seq Scan on a3
   ->  Hash
         ->  Seq Scan on a1
(9 rows)
```

Same effect, different syntax. The two settings exist separately because the two
kinds of nesting are flattened at different points in the planner, and the
conventional advice is to raise or lower them together.

## When the planner gives up and guesses

```console runnable
$ psql -c "select name, setting, short_desc from pg_settings where category = 'Query Tuning / Genetic Query Optimizer' order by 1"
        name         | setting |                             short_desc                             
---------------------+---------+--------------------------------------------------------------------
 geqo                | on      | Enables genetic query optimization.
 geqo_effort         | 5       | GEQO: effort is used to set the default for other GEQO parameters.
 geqo_generations    | 0       | GEQO: number of iterations of the algorithm.
 geqo_pool_size      | 0       | GEQO: number of individuals in the population.
 geqo_seed           | 0       | GEQO: seed for random path selection.
 geqo_selection_bias | 2       | GEQO: selective pressure within the population.
 geqo_threshold      | 12      | Sets the threshold of FROM items beyond which GEQO is used.
(7 rows)
```

Past `geqo_threshold` items in one `FROM` list, Postgres stops enumerating join
orders and runs a genetic algorithm instead: generate a population of random
orders, cost them, breed the good ones, repeat. It is a real optimiser with real
randomness in it, and the reason it exists is that the exhaustive search does
not finish.

```console runnable
$ for n in 1 2 3 4 5 6 7 8 9 10 11 12; do psql -q -c "create table j$n as select g i from generate_series(1,50) g" > /dev/null; psql -q -c "analyze j$n" > /dev/null; done; echo twelve tables loaded
twelve tables loaded
```

```console runnable
$ printf '%s\n' "select count(*) from j1, j2, j3, j4, j5, j6, j7, j8, j9, j10, j11, j12" "where j1.i = j2.i and j2.i = j3.i and j3.i = j4.i and j4.i = j5.i" "and j5.i = j6.i and j6.i = j7.i and j7.i = j8.i and j8.i = j9.i" "and j9.i = j10.i and j10.i = j11.i and j11.i = j12.i" > wide.sql; cat wide.sql
select count(*) from j1, j2, j3, j4, j5, j6, j7, j8, j9, j10, j11, j12
where j1.i = j2.i and j2.i = j3.i and j3.i = j4.i and j4.i = j5.i
and j5.i = j6.i and j6.i = j7.i and j7.i = j8.i and j8.i = j9.i
and j9.i = j10.i and j10.i = j11.i and j11.i = j12.i
```

```console runnable
$ A=$(psql -tAq -c "set geqo = off" -c "set join_collapse_limit = 12" -c "explain (analyze, costs on, timing off, summary on) $(cat wide.sql)" | grep "Planning Time" | sed 's/[^0-9.]//g'); echo "exhaustive planning over 300 ms: $(awk -v a=$A 'BEGIN { print (a > 300) ? "yes" : "no" }')"
exhaustive planning over 300 ms: yes
```

```console runnable
$ B=$(psql -tAq -c "set geqo = on" -c "set geqo_threshold = 2" -c "set join_collapse_limit = 12" -c "explain (analyze, costs on, timing off, summary on) $(cat wide.sql)" | grep "Planning Time" | sed 's/[^0-9.]//g'); echo "genetic planning under 100 ms: $(awk -v b=$B 'BEGIN { print (b < 100) ? "yes" : "no" }')"
genetic planning under 100 ms: yes
```

```console runnable
$ echo "genetic at least ten times faster: $(awk -v a=$A -v b=$B 'BEGIN { print (a / b >= 10) ? "yes" : "no" }')"
genetic at least ten times faster: yes
```

Over a second of planning against something in the tens of milliseconds, for a
query that executes in under three. That is the cliff `geqo_threshold` exists to
stop you falling off, and twelve tables is not an unusual number in a reporting
query.

The obvious worry is what the random search costs in plan quality.

```console runnable
$ psql -tAq -c "set geqo = off" -c "set join_collapse_limit = 12" -c "explain (costs on) $(cat wide.sql)" | head -1
Aggregate  (cost=32.56..32.57 rows=1 width=8)
```

```console runnable
$ psql -tAq -c "set geqo = on" -c "set geqo_threshold = 2" -c "set join_collapse_limit = 12" -c "explain (costs on) $(cat wide.sql)" | head -1
Aggregate  (cost=32.56..32.57 rows=1 width=8)
```

The same cost, to the penny. On a query this regular the genetic search finds
the optimum easily; on a less regular one it would find something close and
occasionally something worse. `geqo_seed` is there so that a plan can be made
reproducible, and the three settings that read zero are computed from
`geqo_effort` at planning time rather than being genuinely zero. What the search
is searching through is the subject of [[the-planner-inside]].

The practical advice is short. Leave `geqo` on. If a specific query is planning
slowly and the plan is good, raise `geqo_threshold` for that session and measure.
If a specific query plans fast and the plan is bad, lower it.

## The leftovers

```console runnable
$ psql -c "select name, setting, enumvals from pg_settings where category = 'Query Tuning / Other Planner Options' order by 1"
            name            |  setting  |                  enumvals                   
----------------------------+-----------+---------------------------------------------
 constraint_exclusion       | partition | {partition,on,off}
 cursor_tuple_fraction      | 0.1       | 
 default_statistics_target  | 100       | 
 from_collapse_limit        | 8         | 
 jit                        | on        | 
 join_collapse_limit        | 8         | 
 plan_cache_mode            | auto      | {auto,force_generic_plan,force_custom_plan}
 recursive_worktable_factor | 10        | 
(8 rows)
```

Eight settings with nothing in common except that they did not fit anywhere
else. Three of them are worth a demonstration.

```console runnable
$ psql -q -c "create table ck (i int check (i > 1000))" > /dev/null; echo constrained table created
constrained table created
```

```console runnable
$ psql -c "explain (costs off) select * from ck where i < 10"
     QUERY PLAN     
--------------------
 Seq Scan on ck
   Filter: (i < 10)
(2 rows)
```

```console runnable
$ psql -c "set constraint_exclusion = on" -c "explain (costs off) select * from ck where i < 10"
SET
        QUERY PLAN        
--------------------------
 Result
   One-Time Filter: false
(2 rows)
```

`constraint_exclusion` lets the planner use a table's `CHECK` constraints to
prove a `WHERE` clause can never match, and skip the scan entirely. At the
default of `partition` it does this only for partitions and inheritance
children, because on an ordinary table the proof usually fails and the attempt
is wasted planning time. Turn it on and the planner proves that a column
constrained to be above a thousand is never below ten, and replaces the whole
scan with a one-time false.

```console runnable
$ psql -tAq -c "explain (costs on, buffers off) with recursive r as (select 1 i union all select i + 1 from r where i < 10) select * from r" | head -1
CTE Scan on r  (cost=2.65..3.27 rows=31 width=4)
```

```console runnable
$ psql -tAq -c "set recursive_worktable_factor = 1" -c "explain (costs on, buffers off) with recursive r as (select 1 i union all select i + 1 from r where i < 10) select * from r" | head -1
CTE Scan on r  (cost=0.37..0.59 rows=11 width=4)
```

`recursive_worktable_factor` is the planner's guess at how many times larger a
recursive CTE's final result is than its non-recursive term. The default of ten
turns one starting row into an estimate of thirty one; a factor of one turns it
into eleven. Neither is right here, because the planner cannot know a recursive
query will stop at ten iterations. It is a knob for the case where you do know.

`default_statistics_target` is the one leftover that is not really a planner
setting at all: it controls how much data `ANALYZE` collects, which is an input
to the planner rather than part of it.

```console runnable
$ psql -tAq -c "select coalesce(array_length(most_common_vals::text::text[], 1), 0) || ' common values, ' || array_length(histogram_bounds::text::text[], 1) || ' histogram bounds' from pg_stats where tablename = 't' and attname = 'i'"
0 common values, 101 histogram bounds
```

```console runnable
$ psql -q -c "alter table t alter column i set statistics 20" > /dev/null; psql -q -c "analyze t" > /dev/null; psql -tAq -c "select coalesce(array_length(most_common_vals::text::text[], 1), 0) || ' common values, ' || array_length(histogram_bounds::text::text[], 1) || ' histogram bounds' from pg_stats where tablename = 't' and attname = 'i'"
0 common values, 21 histogram bounds
```

```console runnable
$ psql -q -c "alter table t alter column i set statistics -1" > /dev/null; psql -q -c "analyze t" > /dev/null; echo back to the default
back to the default
```

A unique column gets no common-value list and a histogram with exactly one more
bound than the target. Raising the target makes the estimates better and
`ANALYZE` slower, and the sensible way to use it is per column, as above, rather
than cluster wide. A hundred is a good default; a thousand on the two or three
columns a reporting query filters on is a good deal.

## One more switch worth meeting

```console runnable
$ psql -q -c "create table d2 as select (g % 20) i from generate_series(1, 2000) g" > /dev/null; psql -q -c "vacuum analyze d2" > /dev/null; echo repeated keys loaded
repeated keys loaded
```

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set enable_hashjoin = off" -c "set enable_mergejoin = off" -c "explain (costs off) select * from d2 join t on t.k = d2.i"
SET
SET
SET
              QUERY PLAN               
---------------------------------------
 Nested Loop
   ->  Seq Scan on d2
   ->  Memoize
         Cache Key: d2.i
         Cache Mode: logical
         ->  Index Scan using t_k on t
               Index Cond: (k = d2.i)
(7 rows)
```

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "set enable_hashjoin = off" -c "set enable_mergejoin = off" -c "set enable_memoize = off" -c "explain (costs off) select * from d2 join t on t.k = d2.i"
SET
SET
SET
SET
           QUERY PLAN            
---------------------------------
 Nested Loop
   ->  Seq Scan on d2
   ->  Index Scan using t_k on t
         Index Cond: (k = d2.i)
(4 rows)
```

`Memoize` caches the inner side of a nested loop keyed on the outer value, so
that two thousand outer rows with only twenty distinct values do twenty index
lookups rather than two thousand. It is on by default and it is almost always
right; the switch exists because when the planner's estimate of the distinct
count is wrong, the cache is pure overhead.

## Which of these belong in the file

Every one of the fifty two can be written into `postgresql.conf` and every one
of them can be set by a session, so the question is not what is possible but
what is wise. The answer divides cleanly in two.

The cost constants describe the hardware, and the hardware is the same for every
query. They belong in the file.

```console runnable
$ psql -c "alter system set random_page_cost = 1.1" -c "select pg_reload_conf()"
ALTER SYSTEM
 pg_reload_conf 
----------------
 t
(1 row)
```

```console runnable
$ psql -tAq -c "select setting, source, sourcefile is not null as from_a_file from pg_settings where name = 'random_page_cost'"
1.1|configuration file|t
```

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select * from t where k < 300"
SET
        QUERY PLAN         
---------------------------
 Index Scan using t_k on t
   Index Cond: (k < 300)
(2 rows)
```

```console runnable
$ psql -c "alter system reset random_page_cost" -c "select pg_reload_conf()"
ALTER SYSTEM
 pg_reload_conf 
----------------
 t
(1 row)
```

```console runnable
$ psql -tAq -c "select setting, source from pg_settings where name = 'random_page_cost'"
4|default
```

A cluster-wide statement, a reload, every session from then on plans with it,
and a reset puts the compiled-in four back. `random_page_cost`,
`effective_cache_size` and, on a partitioned schema, the two partitionwise
switches are the settings that belong there, and the five lessons before this
one have already shown every rung the value could sit on.

The `enable_` switches do not describe the hardware. They describe one query
that one person was debugging on one afternoon, and they belong in that
person's session and nowhere else. A switch in `postgresql.conf` is a time bomb:
it changes every plan in the cluster, it leaves no trace in the plan output
beyond a `Disabled: true` on whatever node happened to be cheapest anyway, and
the person who finds it in two years will have no idea why it is there.

Between the two there is a middle rung that is genuinely useful, which is the
per role setting from the first lesson of this module.

```console runnable
$ psql -q -c "create role pl_reader login" > /dev/null 2>&1; psql -q -c "alter role pl_reader set random_page_cost = 1.1" > /dev/null; psql -q -c "alter role pl_reader set enable_seqscan = off" > /dev/null; psql -tAq -c "select rolname, setconfig::text from pg_db_role_setting s join pg_roles r on r.oid = s.setrole where rolname = 'pl_reader'"
pl_reader|{random_page_cost=1.1,enable_seqscan=off}
```

```console runnable
$ psql -U pl_reader -tAq -c "select current_setting('random_page_cost') || ' and ' || current_setting('enable_seqscan') || ' from ' || (select source from pg_settings where name = 'random_page_cost')"
1.1 and off from user
```

The reporting role plans with a low random page cost and no sequential scans;
every other role is unaffected. That is the right place for a planner setting
that is true of a workload rather than of a machine, and `source` reading `user`
is how you tell such a setting from one in the file.

## What Postgres does not have

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select /*+ SeqScan(t) */ * from t where k = 7"
SET
           QUERY PLAN           
--------------------------------
 Bitmap Heap Scan on t
   Recheck Cond: (k = 7)
   ->  Bitmap Index Scan on t_k
         Index Cond: (k = 7)
(4 rows)
```

The comment is a comment. Postgres parsed it, threw it away, and planned the
query exactly as it would have anyway. There is no hint syntax in core
Postgres, by a deliberate and long-standing decision: the argument is that a
hint is a plan frozen at the moment someone wrote it, and it will still be
frozen when the data has grown by two orders of magnitude.

The practical consequence is that the settings in this lesson are the only
lever, and the two ways to apply them to one statement are a `SET` before it in
the same session or a function with a `SET` clause, both of which the first
lesson of this module covered. There is an extension that adds the hint syntax
for people who need it, which [[extensions]] gets to.

## MySQL

MySQL answers the same question with a different shape: not a setting per node
type, but one string holding a flag per optimisation.

```console runnable
$ mysql -NB -e "select @@optimizer_switch" | tr ',' '\n' | head -14
index_merge=on
index_merge_union=on
index_merge_sort_union=on
index_merge_intersection=on
engine_condition_pushdown=on
index_condition_pushdown=on
mrr=on
mrr_cost_based=on
block_nested_loop=on
batched_key_access=off
materialization=on
semijoin=on
loosescan=on
firstmatch=on
```

```console runnable
$ mysql -NB -e "select @@optimizer_switch" | tr ',' '\n' | tail -13
duplicateweedout=on
subquery_materialization_cost_based=on
use_index_extensions=on
condition_fanout_filter=on
derived_merge=on
use_invisible_indexes=off
skip_scan=on
hash_join=on
subquery_to_derived=off
prefer_ordering_index=on
hypergraph_optimizer=off
derived_condition_pushdown=on
hash_set_operations=on
```

```console runnable
$ mysql -NB -e "select @@optimizer_switch" | tr ',' '\n' | awk 'END { print NR " flags" } /=on$/ { on++ } /=off$/ { off++ } END { print on " on, " off " off" }'
27 flags
23 on, 4 off
```

Twenty seven flags in one variable, each the name of a transformation the
optimizer may apply. Notice what these are not: there is no `seq_page_cost`
among them and no `enable_hashjoin`. They are closer to the Postgres `enable_`
switches than to the cost constants, but they are named after *optimisations*
rather than after plan nodes, which makes them harder to map onto a plan you are
reading and easier to understand in isolation.

```console runnable
$ mysql -e "show global variables like 'optimizer\_%'" | grep -v optimizer_switch
Variable_name	Value
optimizer_max_subgraph_pairs	100000
optimizer_prune_level	1
optimizer_search_depth	62
optimizer_trace	enabled=off,one_line=off
optimizer_trace_features	greedy_search=on,range_optimizer=on,dynamic_range=on,repeated_subselect=on
optimizer_trace_limit	1
optimizer_trace_max_mem_size	1048576
optimizer_trace_offset	-1
```

Four more variables round it out. `optimizer_search_depth` is the one with the
clearest Postgres parallel: at 62 the optimizer searches exhaustively, and
setting it lower makes it greedy past that depth, which is the same trade
`geqo_threshold` makes. `optimizer_prune_level` at 1 lets it discard partial
plans that already cost more than the best complete one. `optimizer_trace` is
not a tuning setting at all but a debugging one, and it is off here because the
sandbox's own configuration file turns the performance schema off.

```console runnable
$ mysql learner -e "drop table if exists pl_t; create table pl_t (i int primary key, k int, s varchar(20), key (k)); set session cte_max_recursion_depth = 300000; insert into pl_t (i, k, s) with recursive g(n) as (select 1 union all select n + 1 from g where n < 200000) select n, n % 1000, concat('row ', n) from g" && mysql learner -e "analyze table pl_t"
Table	Op	Msg_type	Msg_text
learner.pl_t	analyze	status	OK
```

```console runnable
$ mysql learner -e "explain select * from pl_t where k = 7" | cut -f 3,5,6,7,11,12
table	type	possible_keys	key	filtered	Extra
pl_t	ref	k	k	100.00	NULL
```

```console runnable
$ mysql -NB learner -e "explain format=json select * from pl_t where k = 7" | sed 's/\\n/\n/g' | python3 -c "import json, sys; q = json.load(sys.stdin)['query_block']; t = q['table']; print('query cost', q['cost_info']['query_cost']); print(t['access_type'], t['key'], t['rows_examined_per_scan'], 'rows'); print(t['cost_info'])"
query cost 70.00
ref k 200 rows
{'read_cost': '50.00', 'eval_cost': '20.00', 'prefix_cost': '70.00', 'data_read_per_join': '18K'}
```

The cost is in the plan, and it decomposes. Fifty to find the two hundred rows
and twenty to evaluate them, because two hundred rows at `row_evaluate_cost` of
0.1 is exactly twenty. MySQL will tell you the arithmetic if you ask in JSON,
which Postgres will not.

Now a switch.

```console runnable
$ mysql learner -e "explain select * from pl_t where k = 7 or i = 9" | cut -f 3,5,6,7,11,12
table	type	possible_keys	key	filtered	Extra
pl_t	index_merge	PRIMARY,k	k,PRIMARY	100.00	Using union(k,PRIMARY); Using where
```

```console runnable
$ mysql learner -e "set optimizer_switch='index_merge=off'; explain select * from pl_t where k = 7 or i = 9" | cut -f 3,5,6,7,11,12
table	type	possible_keys	key	filtered	Extra
pl_t	ALL	PRIMARY,k	NULL	0.10	Using where
```

Index merge on, and the optimizer reads both indexes and unions the results. Off,
and it reads the whole table. The syntax is the thing to notice: the assignment
is not a replacement of the whole string but a patch applied to it.

```console runnable
$ mysql -NB learner -e "set optimizer_switch='index_merge=off,skip_scan=off'; select @@session.optimizer_switch" | tr ',' '\n' | grep -E "index_merge=|skip_scan="
index_merge=off
skip_scan=off
```

```console runnable
$ mysql -NB -e "select @@global.optimizer_switch like '%index_merge=on%' as global_untouched"
1
```

Two flags changed, the other twenty five untouched, and the global value is
exactly as it was. This is the same session-versus-global split every MySQL
variable has, and here it matters more than usual, because setting
`optimizer_switch` globally has the same time-bomb quality as putting
`enable_seqscan = off` in `postgresql.conf`.

## The cost model in a table

Where Postgres keeps its cost constants in the configuration file, MySQL keeps
them in two tables in the `mysql` database, which is a genuinely different
design.

```console runnable
$ mysql -e "select cost_name, cost_value, default_value from mysql.server_cost order by cost_name"
cost_name	cost_value	default_value
disk_temptable_create_cost	NULL	20
disk_temptable_row_cost	NULL	0.5
key_compare_cost	NULL	0.05
memory_temptable_create_cost	NULL	1
memory_temptable_row_cost	NULL	0.1
row_evaluate_cost	NULL	0.1
```

```console runnable
$ mysql -e "select engine_name, device_type, cost_name, cost_value, default_value from mysql.engine_cost"
engine_name	device_type	cost_name	cost_value	default_value
default	0	io_block_read_cost	NULL	1
default	0	memory_block_read_cost	NULL	0.25
```

A `NULL` in `cost_value` means use `default_value`. The engine table is split by
engine and by device type so that a cost can be given for one storage engine
only, which Postgres has no equivalent of at all.

```console runnable
$ mysql -NB learner -e "explain format=json select count(*) from pl_t" | sed 's/\\n/\n/g' | python3 -c "import json, sys; print('before', round(float(json.load(sys.stdin)['query_block']['cost_info']['query_cost']) / 1000) * 1000)"
before 20000
```

```console runnable
$ mysql -e "update mysql.server_cost set cost_value = 1.0 where cost_name = 'row_evaluate_cost'" && mysql -e "flush optimizer_costs" && echo costs flushed
costs flushed
```

```console runnable
$ mysql -NB learner -e "explain format=json select count(*) from pl_t" | sed 's/\\n/\n/g' | python3 -c "import json, sys; print('after ', round(float(json.load(sys.stdin)['query_block']['cost_info']['query_cost']) / 1000) * 1000)"
after  200000
```

```console runnable
$ mysql -e "select cost_name, cost_value, default_value, last_update is not null as stamped from mysql.server_cost where cost_name = 'row_evaluate_cost'"
cost_name	cost_value	default_value	stamped
row_evaluate_cost	1	0.1	1
```

A tenfold change in the cost of evaluating a row, and a tenfold change in the
cost of a plan that evaluates two hundred thousand of them. The row that was
`NULL` now holds 1, `default_value` still remembers 0.1, and a timestamp records
when it was changed.

Three things about that sequence are worth keeping. The change is a `DML`
statement against a table, so it is transactional and replicated like any other
write. It does nothing until `FLUSH OPTIMIZER_COSTS`, and even then it affects
only sessions that connect afterwards. And setting the value back to `NULL`
rather than to 0.1 is the right way to undo it, because `NULL` means follow the
default and 0.1 means pin it at today's default forever.

```console runnable
$ mysql -e "update mysql.server_cost set cost_value = null where cost_name = 'row_evaluate_cost'" && mysql -e "flush optimizer_costs" && mysql -NB learner -e "explain format=json select count(*) from pl_t" | sed 's/\\n/\n/g' | python3 -c "import json, sys; print('back  ', round(float(json.load(sys.stdin)['query_block']['cost_info']['query_cost']) / 1000) * 1000)"
back   20000
```

## The thing MySQL has that Postgres refuses to

```console runnable
$ mysql learner -e "explain select /*+ NO_INDEX_MERGE(pl_t) */ * from pl_t where k = 7 or i = 9" | cut -f 3,5,6,7,11,12
table	type	possible_keys	key	filtered	Extra
pl_t	ALL	PRIMARY,k	NULL	0.10	Using where
```

```console runnable
$ mysql learner -e "explain select /*+ NO_RANGE_OPTIMIZATION(pl_t k) */ * from pl_t where k between 1 and 5" | cut -f 3,5,6,7,11,12
table	type	possible_keys	key	filtered	Extra
pl_t	ALL	k	NULL	11.11	Using where
```

A comment that is not a comment. The hint sits inside the statement, applies to
that statement and no other, names the table it acts on, and for the range hint
the index as well. No session state is touched and nothing has to be set back.

This is the honest answer to the objection Postgres makes about hints. A hint
written into a statement is still frozen in time, but at least it is frozen
where you can see it, in the statement it affects, rather than three rungs away
in a configuration file. For a single pathological query it is the better tool,
and it is the reason a MySQL session rarely needs to touch `optimizer_switch`
at all.

```console runnable
$ mysql learner -e "set optimizer_switch='hypergraph_optimizer=on'; select 1" 2>&1 | head -1
ERROR 3999 (42000) at line 1: The hypergraph optimizer does not yet support 'use in non-debug builds'
```

The newest optimizer in the family, off by default, and in a release build it
refuses rather than warns. Worth knowing because it is the direction MySQL's
join planning is going, and because the refusal names the reason, which not
every refusal does.

## SQLite

SQLite has no planner settings. Not few: none. There is no cost constant, no
switch per node type, no join order limit and no threshold. The query planner's
cost model is compiled into the library and the only way to change it is to
build a different library.

```console runnable
$ sqlite3 pl.db "create table t (i integer primary key, k int, s text); create index t_k on t (k); with recursive g(n) as (select 1 union all select n + 1 from g where n < 200000) insert into t select n, n % 1000, 'row ' || n from g; select count(*) || ' rows' from t"
200000 rows
```

```console runnable
$ sqlite3 pl.db "explain query plan select * from t where k = 7"
QUERY PLAN
`--SEARCH t USING INDEX t_k (k=?)
```

A search using the index, with no statistics at all, because SQLite's planner
has defaults it applies to any index it has never measured.

```console runnable
$ sqlite3 pl.db "select count(*) || ' tables named sqlite_stat' from sqlite_schema where name like 'sqlite_stat%'"
0 tables named sqlite_stat
```

```console runnable
$ sqlite3 pl.db "analyze; select tbl, idx, stat from sqlite_stat1 order by idx"
t|t_k|200000 200
```

`ANALYZE` writes one row per index into a table in the database file. The `stat`
column here says two hundred thousand rows in the table and about two hundred
rows per distinct value of `k`, which is right. That single string is the whole
of what SQLite knows about the data, and it is persistent: it is in the file,
it is copied with the file, and it survives every connection.

```console runnable
$ sqlite3 pl.db "explain query plan select * from t where k < 300"
QUERY PLAN
`--SEARCH t USING INDEX t_k (k<?)
```

Same plan. The statistics confirmed what the planner had guessed, which is the
usual outcome on a well-indexed query and the reason SQLite gets away with so
little.

```console runnable
$ sqlite3 pl.db "pragma analysis_limit; pragma automatic_index"
0
1
```

Two pragmas is the entire configuration surface the planner has, and only one of
them is about planning. `analysis_limit` caps how many index rows `ANALYZE`
reads, so that running it on a large database is bounded; zero means no limit.

```console runnable
$ sqlite3 pl.db "create table u (i int, k int); with recursive g(n) as (select 1 union all select n + 1 from g where n < 2000) insert into u select n, n % 1000 from g; analyze; select tbl, idx, stat from sqlite_stat1 where tbl = 'u'"
u||2000
```

```console runnable
$ sqlite3 pl.db "pragma automatic_index = off; explain query plan select count(*) from u, t where t.s = u.k"
QUERY PLAN
|--SCAN u
`--SCAN t
```

```console runnable
$ sqlite3 pl.db "pragma automatic_index = on; explain query plan select count(*) from u, t where t.s = u.k"
QUERY PLAN
|--SCAN t
|--BLOOM FILTER ON u (k=?)
`--SEARCH u USING AUTOMATIC COVERING INDEX (k=?)
```

`automatic_index` is the one real switch, and it is the opposite of a Postgres
`enable_` setting: it permits something rather than forbidding it. When a join
has no usable index, SQLite will build a transient one in memory for the
duration of the statement, and here it also builds a Bloom filter to skip most
of the probes. Turn it off and you get the nested full scan that would otherwise
happen. It is on by default and the only reason to turn it off is to find out
whether a missing permanent index is what is hurting.

Everything else in SQLite that moves the planner goes in the query.

```console runnable
$ sqlite3 pl.db "explain query plan select * from t where likely(k = 7)"
QUERY PLAN
`--SCAN t
```

```console runnable
$ sqlite3 pl.db "explain query plan select * from t where unlikely(k = 7)"
QUERY PLAN
`--SEARCH t USING INDEX t_k (k=?)
```

`likely()` and `unlikely()` are selectivity assertions written into the `WHERE`
clause. Tell the planner a condition is usually true and an index is not worth
the trouble; tell it the condition is rare and the index is. Same query, same
data, same database, two plans, and nothing was configured.

```console runnable
$ sqlite3 pl.db "explain query plan select * from t indexed by t_k where k = 7"
QUERY PLAN
`--SEARCH t USING INDEX t_k (k=?)
```

```console runnable
$ sqlite3 pl.db "explain query plan select * from t not indexed where k = 7"
QUERY PLAN
`--SCAN t
```

```console runnable
$ sqlite3 pl.db "explain query plan select * from t indexed by t_k where s = 'row 7'"
QUERY PLAN
`--SCAN t USING INDEX t_k
```

`INDEXED BY` and `NOT INDEXED` are the hard version, and the last one shows how
hard: told to use `t_k` for a query that filters on `s`, SQLite used it, as a
full scan of the index, which is almost certainly worse than scanning the table.
The documentation is explicit that these exist to make a query fail loudly if a
schema change removes the index it depends on, not to tune anything.

```console runnable
$ sqlite3 pl.db "pragma analysis_limit = 400; pragma analysis_limit"
400
400
```

Three engines, three answers. Postgres gives you fifty two settings and no
hints. MySQL gives you twenty seven flags, a cost model in a table, and hints.
SQLite gives you two pragmas and two functions you write into the query. The
amount of machinery tracks exactly how much the engine is expected to know about
hardware it has never seen.

```console runnable
$ psql -q -c "drop role pl_reader" > /dev/null 2>&1 || psql -q -c "alter role pl_reader reset all" > /dev/null 2>&1; pg_ctl -D pc -m fast stop | tail -1
server stopped
```

## What to remember

All fifty two planner settings are `user` context, so none of them needs a restart and any session can change any of them for itself.

An `enable_` switch is named after a plan node, not after an intention, so turning off the index scan leaves the bitmap index scan alone.

A switch does not forbid a node, it makes it expensive, and when the node is used anyway the plan says `Disabled: true`.

A cost is a short sum over the constants and two statistics, and a sequential scan of 3200 pages holding 500000 rows costs 3200 plus 5000 exactly.

Row estimates come from a random sample, so a `rows=` figure for a predicate moves slightly between one `ANALYZE` and the next while a page count does not.

`random_page_cost` is the ratio of a random read to a sequential one, and the default of 4.0 was chosen for a spinning disk.

`effective_cache_size` allocates nothing, it is a number the planner is told to assume about the operating system's cache as well as the shared buffers.

`join_collapse_limit = 1` makes the written join order the planned one, and past `geqo_threshold` items the planner stops enumerating orders and breeds them instead.

The cost constants describe hardware and belong in the configuration file, the switches describe one afternoon's debugging and belong in a session.

MySQL keeps its switches in one string and its cost model in two tables, and unlike Postgres it accepts hints written into the statement.

SQLite has no planner settings at all, only `ANALYZE` writing one row per index into the file and `likely()` and `unlikely()` written into the query.

```quiz
id: pl-q1
question: With `enable_indexscan`, `enable_bitmapscan` and `enable_seqscan` all off, what does the planner do with `select * from t where k = 7`?
options:
  - text: 'It uses the cheapest plan anyway and marks the node `Disabled: true`'
    correct: true
  - text: It raises an error saying no plan is possible
    why: There is no such error. A switch adds a penalty to a path, and a penalised path is still a path.
  - text: It returns the rows without a plan, by scanning the table directly
    why: Every statement is executed by a plan. There is no path around the planner.
  - text: It ignores the three switches, because they contradict each other
    why: The switches are independent and all three were applied. What you see is their combined effect, not a conflict.
explain: The switches add a penalty rather than removing the path. When every path is penalised, one of them is still the cheapest, and in version 17 and later the plan says so with an explicit `Disabled` field instead of the ten-billion cost that older versions used.
```

```quiz
id: pl-q2
question: Why did setting `enable_indexscan = off` leave the bitmap plan for `where k = 7` completely unchanged?
options:
  - text: Because a Bitmap Index Scan is a different plan node, governed by `enable_bitmapscan`
    correct: true
  - text: Because the setting needs a reload before it takes effect
    why: Every planner setting is `user` context and takes effect in the session that issues it, with no reload at all.
  - text: Because the planner had already cached the plan from the previous statement
    why: Each `psql -c` is planned fresh, and `plan_cache_mode` concerns prepared statements rather than one-off queries.
  - text: Because the index is small enough that the switch does not apply
    why: No switch has a size threshold. The switches are unconditional penalties on a node type.
explain: The switches are named after plan node types. `Index Scan` and `Bitmap Index Scan` are two different nodes with two different switches, which is the first thing to check when a switch seems to do nothing.
```

```quiz
id: pl-q3
question: A table holds 3200 pages and 500000 rows, and all the cost constants are at their defaults. What does a plain sequential scan of it cost?
options:
  - text: 8200.00, being 3200 pages at 1.0 plus 500000 rows at 0.01
    correct: true
  - text: 3200.00, because only the page reads count
    why: Every row also passes through `cpu_tuple_cost`, which is 0.01 and adds 5000 to the total.
  - text: 9450.00, which is the number the planner printed
    why: 9450.00 was the cost of the aggregate above the scan, which adds 500000 rows at `cpu_operator_cost`. The scan itself stops at 8200.00.
  - text: It depends on `random_page_cost`, which is 4.0 by default
    why: A sequential scan reads pages in order and is charged `seq_page_cost`. `random_page_cost` prices the scattered reads an index scan makes.
explain: A cost is arithmetic over the constants and two statistics. `relpages` times `seq_page_cost` plus `reltuples` times `cpu_tuple_cost` is the whole of a sequential scan, and both statistics are set exactly by `VACUUM` rather than sampled.
```

```quiz
id: pl-q4
question: How much memory does `effective_cache_size = 16GB` cause the server to allocate?
options:
  - text: None at all, it is a number the planner is told to assume
    correct: true
  - text: Sixteen gigabytes, reserved at startup like the shared buffers
    why: That is `shared_buffers`. `effective_cache_size` is not an allocation and the server never touches a byte on account of it.
  - text: Sixteen gigabytes, but only when a query actually needs it
    why: No memory is ever requested for it. It appears only inside the planner's cost arithmetic for repeated index access.
  - text: Half of it, with the other half left to the operating system
    why: Nothing is allocated, so there is nothing to divide. The setting already means the total cache including the operating system's.
explain: The setting is the planner's assumption about how much of a table is likely to be in memory somewhere, counting the operating system's page cache. Raising it makes repeated index lookups look cheaper, which is why it moved the join from a hash to a merge, and it costs nothing to raise.
```

```quiz
id: pl-q5
question: A cluster runs on SSDs and `random_page_cost` is still 4.0. What is the likely effect on its plans?
options:
  - text: The planner overprices index access and prefers sequential scans that are not actually cheaper
    correct: true
  - text: Index scans run four times slower than they should
    why: No query runs differently because of a cost constant. Only the choice between plans changes.
  - text: Nothing, because `random_page_cost` only applies to spinning disks
    why: The constant is applied to every random page read the planner costs, whatever the hardware under it is.
  - text: The planner will refuse parallel plans
    why: Parallel plans are governed by `parallel_setup_cost`, `parallel_tuple_cost` and the two minimum size settings.
explain: The default of 4.0 says a random read costs four times a sequential one, which was roughly true of a spinning disk. On an SSD the real ratio is near 1.0, and the conventional setting of 1.1 keeps a small preference for sequential reads because of readahead.
```

```quiz
id: pl-q6
question: What happens when a query's `FROM` list has more items than `geqo_threshold`?
options:
  - text: The planner stops enumerating join orders and searches genetically instead
    correct: true
  - text: The query is refused with an error naming the setting
    why: Nothing is refused. The threshold selects a different search algorithm, and the query plans either way.
  - text: The extra tables are joined in the order they were written
    why: That is what `join_collapse_limit = 1` does. The genetic optimiser still chooses an order, it just does not try them all.
  - text: Planning time rises sharply because more orders are considered
    why: The opposite. The threshold exists because the exhaustive search does not finish, and crossing it took planning from over a second down to tens of milliseconds.
explain: Past the threshold, Postgres generates a population of random join orders, costs them, breeds the good ones and repeats. On a regular query it finds the same plan the exhaustive search would, far faster, and `geqo_seed` exists so that a given plan can be reproduced.
```

```quiz
id: pl-q7
question: Where does `enable_seqscan = off` belong?
options:
  - text: In the session doing the investigation, and nowhere else
    correct: true
  - text: In `postgresql.conf`, so every session benefits from the better plans
    why: It changes every plan in the cluster, leaves no visible trace beyond a `Disabled` field, and nothing will tell the next person why it is there.
  - text: Set for the role that runs the slow reports
    why: A per role setting is right for something true of a workload, like a low `random_page_cost`, but a switch is true of one query on one afternoon.
  - text: Written as a hint comment in the statement it applies to
    why: Postgres has no hint syntax in core, and the comment is discarded by the parser without any effect at all.
explain: Turning a switch off and re-reading the plan tells you what the planner's second choice was and what it thought that choice cost, which is a question worth asking once. The conditions that made the second choice better today will not hold next month, and a switch in a file will not notice.
```

```quiz
id: pl-q8
question: In `mysql.server_cost`, what does a `cost_value` of `NULL` mean?
options:
  - text: Use the compiled-in default shown in `default_value`
    correct: true
  - text: The cost is zero, so that operation is free
    why: A zero cost would be written as 0, and it would badly distort the plans. `NULL` means the row carries no override.
  - text: The row has been deleted and is awaiting cleanup
    why: The rows are fixed; the table holds one per cost name and `NULL` is its normal unset state.
  - text: The cost has not been flushed with `FLUSH OPTIMIZER_COSTS` yet
    why: The flush governs when a change reaches the server, not what the stored value means. An unflushed change still shows its new value in the table.
explain: Setting a value back to `NULL` is the right way to undo an override, because `NULL` means follow the default while writing the current default in by hand pins it forever. The change is also an ordinary `UPDATE`, so it is transactional and replicated, and it reaches only sessions that connect after the flush.
```

```quiz
id: pl-q9
question: How do you tell SQLite's planner that a condition in a `WHERE` clause is rare enough to be worth an index?
options:
  - text: Wrap the condition in `unlikely()` inside the query
    correct: true
  - text: Lower the equivalent of `random_page_cost` with a pragma
    why: SQLite has no cost constants at all. The cost model is compiled into the library.
  - text: Run `ANALYZE` with a higher `analysis_limit`
    why: '`ANALYZE` measures the data as it is. It cannot be told that a particular predicate is selective.'
  - text: Add `INDEXED BY` naming the index to use
    why: That forces the index whatever the cost says, even into a full index scan, and the documentation says it exists to make a query fail loudly if the index is dropped.
explain: The two functions are selectivity assertions written into the query rather than configured anywhere. With `likely()` the planner skips the index, with `unlikely()` it uses it, and the database file, the data and the statistics are identical in both cases.
```

```task
id: pl-switch
title: "What a switch really does"
goal: |
  Build a cluster of your own on port 5451 with autovacuum off, load a table of five hundred thousand rows holding an integer `i`, an integer `k` that is `i` modulo a thousand, and a short string, index `k`, analyse it, and write four files.

  1. `same.txt` -- one line, `t` or `f`, whether the plan for `select * from t where k = 7` is byte for byte the same with `enable_indexscan = off` as without it.
  2. `marked.txt` -- one line, the field the plan gains when `enable_indexscan`, `enable_bitmapscan` and `enable_seqscan` are all off, with no leading spaces.
  3. `sort.txt` -- one line, the top node of the plan for `select * from t order by s` with `enable_sort = off` and no parallel workers, with no leading spaces.
  4. `reset.txt` -- one line, the setting, the reset value and the source of `enable_seqscan` after a session has set it off, separated by vertical bars.
folder: /home/learner/lab/pl-lab/switch
setup: |
  mkdir -p /home/learner/lab/pl-lab/switch
  rm -f /home/learner/lab/pl-lab/switch/same.txt /home/learner/lab/pl-lab/switch/marked.txt /home/learner/lab/pl-lab/switch/sort.txt /home/learner/lab/pl-lab/switch/reset.txt
hints:
  - 'Write the two plans to files and compare them with cmp, which says nothing when they match.'
  - 'The field you want is the only line of the plan containing the word Disabled.'
  - 'A sed that strips leading spaces turns the indented plan line into a bare node name.'
  - 'pg_settings has a reset_val column as well as setting and source.'
checks:
  - name: the switch that changed nothing
    run: cd /home/learner/lab/pl-lab/switch && test -s same.txt && cat same.txt
    expect: |
      t
  - name: what the plan says instead
    run: cd /home/learner/lab/pl-lab/switch && test -s marked.txt && cat marked.txt
    expect: |
      Disabled: true
  - name: the node that happened anyway
    run: cd /home/learner/lab/pl-lab/switch && test -s sort.txt && cat sort.txt
    expect: |
      Sort
  - name: where the value came from
    run: cd /home/learner/lab/pl-lab/switch && test -s reset.txt && cat reset.txt
    expect: |
      off|on|session
timeout: 300
solution: |
  cd /home/learner/lab/pl-lab/switch
  rm -f same.txt marked.txt sort.txt reset.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/pl-lab/switch
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5451 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5451 PGDATABASE=postgres
  psql -q -c "create table t as select g i, (g % 1000) k, 'row ' || g s from generate_series(1, 500000) g" > /dev/null
  psql -q -c "create index t_k on t (k)" > /dev/null
  psql -q -c "vacuum analyze t" > /dev/null
  psql -tAq -c "explain (costs off) select * from t where k = 7" > p1.txt
  psql -tAq -c "set enable_indexscan = off" -c "explain (costs off) select * from t where k = 7" > p2.txt
  if cmp -s p1.txt p2.txt; then echo t > same.txt; else echo f > same.txt; fi
  psql -tAq -c "set enable_indexscan = off" -c "set enable_bitmapscan = off" -c "set enable_seqscan = off" -c "explain (costs off) select * from t where k = 7" | grep Disabled | sed 's/^ *//' > marked.txt
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set enable_sort = off" -c "explain (costs off) select * from t order by s" | head -1 | sed 's/^ *//' > sort.txt
  psql -tAq -c "set enable_seqscan = off" -c "select setting || '|' || reset_val || '|' || source from pg_settings where name = 'enable_seqscan'" > reset.txt
  rm -f p1.txt p2.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: pl-cost
title: "The cost is arithmetic"
goal: |
  Build a cluster of your own on port 5452 with autovacuum off, load a table `t` of three hundred thousand rows holding an integer `i`, an integer `k` that is `i` modulo a thousand, and a short string, index `k`, load a second table `d` of two hundred integers, vacuum and analyse both, and write four files. Use no parallel workers anywhere.

  1. `hand.txt` -- one line, the cost of a sequential scan of `t` worked out by hand from `pg_class` and the two cost constants that apply, to two decimal places and no thousands separator.
  2. `plan.txt` -- one line, the total cost the planner reports for `select * from t`, to two decimal places.
  3. `flip.txt` -- one line, the top node of the plan for `select * from t where k < 200` at the default `random_page_cost` and then at 1.1, each without the relation or index name, separated by a vertical bar.
  4. `cache.txt` -- one line, the top node of the plan for `select * from d join t on t.k = d.i` with the bitmap scan off, at `effective_cache_size` of 4MB and then of 16GB, separated by a vertical bar.
folder: /home/learner/lab/pl-lab/cost
setup: |
  mkdir -p /home/learner/lab/pl-lab/cost
  rm -f /home/learner/lab/pl-lab/cost/hand.txt /home/learner/lab/pl-lab/cost/plan.txt /home/learner/lab/pl-lab/cost/flip.txt /home/learner/lab/pl-lab/cost/cache.txt
hints:
  - 'relpages and reltuples are columns of pg_class, and current_setting returns text that has to be cast before it can be multiplied.'
  - 'to_char with the FM prefix gives two decimals and no padding.'
  - 'The total cost in a plan line is the number after the two dots and before the word rows.'
  - 'A sed can strip ` on t` from a Bitmap Heap Scan line and ` using t_k on t` from an Index Scan line.'
checks:
  - name: the cost by hand
    run: cd /home/learner/lab/pl-lab/cost && test -s hand.txt && cat hand.txt
    expect: |
      4920.00
  - name: and the cost the planner printed
    run: cd /home/learner/lab/pl-lab/cost && test -s plan.txt && cat plan.txt
    expect: |
      4920.00
  - name: one constant moves the plan
    run: cd /home/learner/lab/pl-lab/cost && test -s flip.txt && cat flip.txt
    expect: |
      Bitmap Heap Scan|Index Scan
  - name: and so does a number that allocates nothing
    run: cd /home/learner/lab/pl-lab/cost && test -s cache.txt && cat cache.txt
    expect: |
      Hash Join|Merge Join
timeout: 300
solution: |
  cd /home/learner/lab/pl-lab/cost
  rm -f hand.txt plan.txt flip.txt cache.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/pl-lab/cost
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5452 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5452 PGDATABASE=postgres
  psql -q -c "create table t as select g i, (g % 1000) k, 'row ' || g s from generate_series(1, 300000) g" > /dev/null
  psql -q -c "create index t_k on t (k)" > /dev/null
  psql -q -c "create table d as select g i from generate_series(1, 200) g" > /dev/null
  psql -q -c "vacuum analyze t" > /dev/null
  psql -q -c "vacuum analyze d" > /dev/null
  psql -tAq -c "select to_char(relpages * current_setting('seq_page_cost')::float8 + reltuples * current_setting('cpu_tuple_cost')::float8, 'FM999999990.00') from pg_class where relname = 't'" > hand.txt
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs on, buffers off) select * from t" | sed -E 's/.*\.\.([0-9]+\.[0-9]+) rows.*/\1/' > plan.txt
  A=$(psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select * from t where k < 200" | head -1 | sed 's/^ *//' | sed 's/ on t$//')
  B=$(psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set random_page_cost = 1.1" -c "explain (costs off) select * from t where k < 200" | head -1 | sed 's/^ *//' | sed -E 's/ using .*//')
  echo "$A|$B" > flip.txt
  C=$(psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set enable_bitmapscan = off" -c "set effective_cache_size = '4MB'" -c "explain (costs off) select * from d join t on t.k = d.i" | head -1 | sed 's/^ *//')
  D=$(psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set enable_bitmapscan = off" -c "set effective_cache_size = '16GB'" -c "explain (costs off) select * from d join t on t.k = d.i" | head -1 | sed 's/^ *//')
  echo "$C|$D" > cache.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: pl-order
title: "Join order, and where a setting belongs"
goal: |
  Build a cluster of your own on port 5453 with autovacuum off, create twelve tables `j1` to `j12` of fifty integers each and analyse them, and write four files.

  1. `collapse.txt` -- two lines in name order, the name and the default value of each setting whose name ends in `collapse_limit`, separated by a vertical bar.
  2. `geqo.txt` -- one line, `t` or `f`, whether planning a twelve way equijoin across all twelve tables with `geqo` off takes at least ten times as long as with `geqo` on and `geqo_threshold` at 2. Raise `join_collapse_limit` to 12 for both measurements.
  3. `where.txt` -- one line, the value and the source of `random_page_cost` after `alter system` has set it to 1.1 and the configuration has been reloaded, separated by a vertical bar.
  4. `role.txt` -- one line, the stored configuration of a login role named `pl_rep` that has been given `random_page_cost = 1.1`, as the catalogue holds it.
folder: /home/learner/lab/pl-lab/order
setup: |
  mkdir -p /home/learner/lab/pl-lab/order
  rm -f /home/learner/lab/pl-lab/order/collapse.txt /home/learner/lab/pl-lab/order/geqo.txt /home/learner/lab/pl-lab/order/where.txt /home/learner/lab/pl-lab/order/role.txt
hints:
  - 'A like pattern ending in collapse_limit matches both of them and nothing else.'
  - 'explain analyze with summary on prints a Planning Time line that a sed can reduce to its number.'
  - 'alter system changes nothing until pg_reload_conf has been called.'
  - 'pg_db_role_setting joins to pg_roles on setrole, and setconfig is an array that has to be cast to text.'
checks:
  - name: the two limits and their defaults
    run: cd /home/learner/lab/pl-lab/order && test -s collapse.txt && cat collapse.txt
    expect: |
      from_collapse_limit|8
      join_collapse_limit|8
  - name: what the genetic search is worth
    run: cd /home/learner/lab/pl-lab/order && test -s geqo.txt && cat geqo.txt
    expect: |
      t
  - name: a constant in the file
    run: cd /home/learner/lab/pl-lab/order && test -s where.txt && cat where.txt
    expect: |
      1.1|configuration file
  - name: and the same constant for one role
    run: cd /home/learner/lab/pl-lab/order && test -s role.txt && cat role.txt
    expect: |
      {random_page_cost=1.1}
timeout: 300
solution: |
  cd /home/learner/lab/pl-lab/order
  rm -f collapse.txt geqo.txt where.txt role.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/pl-lab/order
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5453 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5453 PGDATABASE=postgres
  psql -tAq -c "select name || '|' || setting from pg_settings where name like '%collapse_limit' order by name" > collapse.txt
  for n in 1 2 3 4 5 6 7 8 9 10 11 12; do psql -q -c "create table j$n as select g i from generate_series(1,50) g" > /dev/null; psql -q -c "analyze j$n" > /dev/null; done
  Q="select count(*) from j1, j2, j3, j4, j5, j6, j7, j8, j9, j10, j11, j12 where j1.i = j2.i and j2.i = j3.i and j3.i = j4.i and j4.i = j5.i and j5.i = j6.i and j6.i = j7.i and j7.i = j8.i and j8.i = j9.i and j9.i = j10.i and j10.i = j11.i and j11.i = j12.i"
  A=$(psql -tAq -c "set geqo = off" -c "set join_collapse_limit = 12" -c "explain (analyze, costs on, timing off, summary on) $Q" | grep "Planning Time" | sed 's/[^0-9.]//g')
  B=$(psql -tAq -c "set geqo = on" -c "set geqo_threshold = 2" -c "set join_collapse_limit = 12" -c "explain (analyze, costs on, timing off, summary on) $Q" | grep "Planning Time" | sed 's/[^0-9.]//g')
  awk -v a="$A" -v b="$B" 'BEGIN { print (a / b >= 10) ? "t" : "f" }' > geqo.txt
  psql -q -c "alter system set random_page_cost = 1.1" > /dev/null
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  psql -tAq -c "select setting || '|' || source from pg_settings where name = 'random_page_cost'" > where.txt
  psql -q -c "create role pl_rep login" > /dev/null 2>&1
  psql -q -c "alter role pl_rep set random_page_cost = 1.1" > /dev/null
  psql -tAq -c "select setconfig::text from pg_db_role_setting s join pg_roles r on r.oid = s.setrole where rolname = 'pl_rep'" > role.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
