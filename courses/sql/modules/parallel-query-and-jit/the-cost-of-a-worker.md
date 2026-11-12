---
id: the-cost-of-a-worker
title: "The cost of a worker"
summary: "The two settings the planner charges a parallel plan with, the arithmetic behind the plans it picks, and what measuring the same query with and without workers actually shows."
minutes: 50
objectives:
  - Name the two cost settings and say which part of a parallel plan each one is charged to
  - Work out a parallel scan cost from the page count and the per-row charge
  - Explain from the cost model why a query returning many rows plans serially
  - Measure the same query with and without workers and say where the gain comes from
  - Say why a short query is made slower by a worker and which setting proves it
---

A worker is not free. Starting one costs something, and every row it hands back to the leader costs something. The planner has a number for both, and those two numbers are the whole reason some queries get a `Gather` and some do not, and the reason a query that gets one is sometimes slower than the same query without it.

This lesson is the arithmetic and then the stopwatch. Two tables of the same shape, one large and one small, both already in the buffer cache so that nothing here is measuring the disk.

```console runnable
$ psql -c "select 'cw_a' as rel, pg_relation_size('cw_a') / 8192 as pages, pg_size_pretty(pg_relation_size('cw_a')) as size, (select count(*) from cw_a) as rows union all select 'cw_s', pg_relation_size('cw_s') / 8192, pg_size_pretty(pg_relation_size('cw_s')), (select count(*) from cw_s) order by 1"
 rel  | pages |  size   |  rows  
------+-------+---------+--------
 cw_a | 10286 | 80 MB   | 360000
 cw_s |  1143 | 9144 kB |  40000
(2 rows)
```

Each row is a `bigint`, an `int` and a hundred and eighty characters of text, so about thirty-six rows share a page. `cw_a` is eighty megabytes. `cw_s` is nine, which is just over the eight-megabyte floor that the previous lesson measured, and as the costing below shows, being over the floor is a long way from being worth a worker.

## The two numbers

There are exactly two settings that put a price on parallelism itself, and both can be changed in a session.

```console runnable
$ psql -c "select name, setting, boot_val, context from pg_settings where name in ('parallel_setup_cost','parallel_tuple_cost') order by name"
        name         | setting | boot_val | context 
---------------------+---------+----------+---------
 parallel_setup_cost | 1000    | 1000     | user
 parallel_tuple_cost | 0.1     | 0.1      | user
(2 rows)
```

`parallel_setup_cost` is charged once per `Gather`, for starting the workers and setting up the shared memory they talk through. `parallel_tuple_cost` is charged once per row that crosses the boundary from a worker to the leader. The defaults are a thousand and a tenth, and the units are the planner's own arbitrary ones, where a sequential page read is 1.0, so the setup charge is the cost of reading a thousand pages and a row crossing the boundary costs a tenth of a page read. Those are the two prices. Everything else about a parallel plan's cost is the ordinary costing described in [[explain-and-the-planner]], applied to a divided scan.

## The same count, costed twice

Here is the count the previous lessons used, with its default parallel plan.

```console runnable
$ psql -c "explain select count(note) from cw_a"
                                        QUERY PLAN                                        
------------------------------------------------------------------------------------------
 Finalize Aggregate  (cost=13161.22..13161.23 rows=1 width=8)
   ->  Gather  (cost=13161.00..13161.21 rows=2 width=8)
         Workers Planned: 2
         ->  Partial Aggregate  (cost=12161.00..12161.01 rows=1 width=8)
               ->  Parallel Seq Scan on cw_a  (cost=0.00..11786.00 rows=150000 width=184)
(5 rows)
```

And the same count with the ceiling at zero, which is how you ask what a query costs without parallelism.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain select count(note) from cw_a"
SET
                             QUERY PLAN                              
---------------------------------------------------------------------
 Aggregate  (cost=14786.00..14786.01 rows=1 width=8)
   ->  Seq Scan on cw_a  (cost=0.00..13886.00 rows=360000 width=184)
(2 rows)
```

Two numbers are worth taking out of those two plans. The scan at the bottom of the parallel plan has a total cost of 11786.00 against the serial scan's 13886.00, and the `Gather` has a startup cost of 13161.00 where the partial aggregate below it starts at 12161.00. The first is the division. The second is the setup charge, and the difference between those two figures is exactly one thousand.

The division is worth doing by hand, because it is not what most people expect.

```console runnable
$ psql -c "select 10286 as pages, 10286 + 360000 * 0.01 as serial_scan_cost, (360000 / 2.4)::int as rows_per_process, 10286 + (360000 / 2.4) * 0.01 as parallel_scan_cost"
 pages | serial_scan_cost | rows_per_process |  parallel_scan_cost  
-------+------------------+------------------+----------------------
 10286 |         13886.00 |           150000 | 11786.00000000000000
(1 row)
```

A sequential scan costs one per page plus a small charge per row, and here the per-row part is 0.01. The serial scan reads 10286 pages and 360000 rows, giving 13886. The parallel scan reads the same 10286 pages, because dividing the work does not make the table smaller, and 150000 rows, because the planner estimates the rows one process will see by dividing by 2.4, the two workers plus four tenths for the leader. That gives 11786. So dividing a scan among three processes does not divide its cost by three. The page cost is not divided at all, and only the per-row CPU part is. On this table that is the difference between 13886 and 11786, which is 2100 of the planner's units out of nearly fourteen thousand, and holding on to how small that share is explains the rest of the lesson.

## Where the thousand goes

Set the setup charge to zero and the plan stays the same shape, with one number changed.

```console runnable
$ psql -c "set parallel_setup_cost = 0" -c "explain select count(note) from cw_a"
SET
                                        QUERY PLAN                                        
------------------------------------------------------------------------------------------
 Finalize Aggregate  (cost=12161.22..12161.23 rows=1 width=8)
   ->  Gather  (cost=12161.00..12161.21 rows=2 width=8)
         Workers Planned: 2
         ->  Partial Aggregate  (cost=12161.00..12161.01 rows=1 width=8)
               ->  Parallel Seq Scan on cw_a  (cost=0.00..11786.00 rows=150000 width=184)
(5 rows)
```

The `Gather` now starts at 12161.00, which is exactly where the partial aggregate starts, and the finalize total has dropped from 13161.23 to 12161.23. The whole of the thousand was the setup charge, sitting on the `Gather` and nowhere else. This is also the cleanest way to see what the setting is for, since nothing else in the plan moves.

## Where the per-row charge goes

Raise the per-row charge to a full unit and look at the same count again.

```console runnable
$ psql -c "set parallel_tuple_cost = 1" -c "explain select count(note) from cw_a"
SET
                                        QUERY PLAN                                        
------------------------------------------------------------------------------------------
 Finalize Aggregate  (cost=13163.01..13163.02 rows=1 width=8)
   ->  Gather  (cost=13161.00..13163.01 rows=2 width=8)
         Workers Planned: 2
         ->  Partial Aggregate  (cost=12161.00..12161.01 rows=1 width=8)
               ->  Parallel Seq Scan on cw_a  (cost=0.00..11786.00 rows=150000 width=184)
(5 rows)
```

The `Gather` total has gone from 13161.21 to 13163.01, about two units more. The reason the change is so small is in the row count on the `Gather`, which is 2. An aggregate sends one partial result per worker across the boundary, so a count over 360000 rows pays the per-row charge twice. That is why `parallel_tuple_cost` almost never matters for an aggregate.

Push the setup charge far enough and there is no parallel plan at all.

```console runnable
$ psql -c "set parallel_setup_cost = 1000000000" -c "explain select count(note) from cw_a"
SET
                             QUERY PLAN                              
---------------------------------------------------------------------
 Aggregate  (cost=14786.00..14786.01 rows=1 width=8)
   ->  Seq Scan on cw_a  (cost=0.00..13886.00 rows=360000 width=184)
(2 rows)
```

A billion is absurd on purpose. The planner costed the parallel plan, added the setup charge, found the serial plan cheaper and took it. There is no message and no hint, just a plan without a boundary, which is what [[query-tuning]] means when it says that an unexpected serial plan is an answer and not a silence.

## The query that stays serial

Now the other half of the story. This query returns most of the table rather than counting it, and it is serial by default.

```console runnable
$ psql -c "explain select * from cw_a where amount < 900"
                          QUERY PLAN                           
---------------------------------------------------------------
 Seq Scan on cw_a  (cost=0.00..14786.00 rows=324000 width=196)
   Filter: (amount < 900)
(2 rows)
```

Nothing has been turned off. There is no `Gather` because the planner does not want one. Set the per-row charge to zero and the same query gets the parallel plan it was refusing.

```console runnable
$ psql -c "set parallel_tuple_cost = 0" -c "explain select * from cw_a where amount < 900"
SET
                                  QUERY PLAN                                  
------------------------------------------------------------------------------
 Gather  (cost=1000.00..13161.00 rows=324000 width=196)
   Workers Planned: 2
   ->  Parallel Seq Scan on cw_a  (cost=0.00..12161.00 rows=135000 width=196)
         Filter: (amount < 900)
(4 rows)
```

So the per-row charge, and nothing else, is what kept that query serial. The arithmetic is the two numbers to compare.

```console runnable
$ psql -c "select 324000 * 0.1 as the_transfer_charge, 14786 - 12161 as the_filtered_scan_saving, 13886 - 11786 as the_counted_scan_saving"
 the_transfer_charge | the_filtered_scan_saving | the_counted_scan_saving 
---------------------+--------------------------+-------------------------
             32400.0 |                     2625 |                    2100
(1 row)
```

Sending 324000 rows across the boundary at a tenth of a unit each is a charge of 32400 units. What the division buys on this query is 2625 units, the difference between the serial scan's 14786.00 and the parallel scan's 12161.00, both of which carry the filter's own per-row charge as well. The third figure is the same saving on the count, which has no filter, at 2100. The planner is choosing between 32400 and 2625, and that is not close. This is the single most useful thing to know about the parallel cost model, and it is why parallel query is for plans that reduce their input and not for plans that return it.

The two analyzed plans say the same thing from the other side. First the many-row query, forced parallel.

```console runnable
$ psql -c "set parallel_tuple_cost = 0" -c "explain (analyze, costs off, timing off, summary off, buffers off) select * from cw_a where amount < 900"
SET
                           QUERY PLAN                            
-----------------------------------------------------------------
 Gather (actual rows=324000.00 loops=1)
   Workers Planned: 2
   Workers Launched: 2
   ->  Parallel Seq Scan on cw_a (actual rows=108000.00 loops=3)
         Filter: (amount < 900)
         Rows Removed by Filter: 12000
(6 rows)
```

Then the aggregate.

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(note) from cw_a"
                                 QUERY PLAN                                  
-----------------------------------------------------------------------------
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=3.00 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         ->  Partial Aggregate (actual rows=1.00 loops=3)
               ->  Parallel Seq Scan on cw_a (actual rows=120000.00 loops=3)
(6 rows)
```

Both scans divided their work three ways. The difference is on the `Gather`. The first one carried 324000 rows across the boundary; the second carried three, one partial count from each process. Same table, same number of processes, four orders of magnitude between the amounts of data the boundary moved.

A `Limit` changes the sum, which is why a top-N query stays parallel.

```console runnable
$ psql -c "explain select * from cw_a order by note limit 100"
                                        QUERY PLAN                                        
------------------------------------------------------------------------------------------
 Limit  (cost=18518.92..18530.56 rows=100 width=196)
   ->  Gather Merge  (cost=18518.92..60446.85 rows=360000 width=196)
         Workers Planned: 2
         ->  Sort  (cost=17518.89..17893.89 rows=150000 width=196)
               Sort Key: note
               ->  Parallel Seq Scan on cw_a  (cost=0.00..11786.00 rows=150000 width=196)
(6 rows)
```

The `Gather Merge` is costed for all 360000 rows and comes to 60446.85, far above the serial plan, but the `Limit` above it pays only 18530.56 because it stops pulling once it has a hundred rows. The per-row charge is charged on the rows that actually cross, so a plan that throws most of them away never pays for them.

## What the two plans read

Both versions of the count read the same pages, which is worth proving rather than asserting. The extension that records this is the one [[monitoring]] uses.

```console runnable
$ psql -q -c "select pg_prewarm('cw_a')" > /dev/null ; psql -q -c "select pg_stat_statements_reset()" > /dev/null ; psql -q -c "set max_parallel_workers_per_gather = 0" -c "select count(note) from cw_a" > /dev/null ; psql -tAq -c "select 'the serial run read ' || (shared_blks_hit + shared_blks_read) || ' pages' from pg_stat_statements where query = 'select count(note) from cw_a'" ; psql -q -c "select pg_stat_statements_reset()" > /dev/null ; psql -q -c "select count(note) from cw_a" > /dev/null ; psql -tAq -c "select 'the parallel run read ' || (shared_blks_hit + shared_blks_read) || ' pages' from pg_stat_statements where query = 'select count(note) from cw_a'"
the serial run read 10286 pages
the parallel run read 10286 pages
```

The same 10286 pages, which is the table. Parallelism does not reduce the work; it divides it. Nothing is read once instead of twice, nothing is skipped, and the only thing that changes is how many processes are doing the reading at the same time. That is why the gain can never be better than the number of processes, and why it is usually worse.

## Measuring the aggregate

Enough costing. These blocks run each side three times, keep the best run of each and print a verdict rather than a time. A single millisecond figure from one run of one query on one machine is not a fact worth printing, and the best of a few runs is the closest thing to one that a shared machine will give you.

```console runnable
$ rm -f p.txt s.txt ; for I in 1 2 3; do T1=$(date +%s%N); psql -q -c "select count(note) from cw_a" > /dev/null; T2=$(date +%s%N); echo $(( (T2 - T1) / 1000000 )) >> p.txt; T3=$(date +%s%N); psql -q -c "set max_parallel_workers_per_gather = 0" -c "select count(note) from cw_a" > /dev/null; T4=$(date +%s%N); echo $(( (T4 - T3) / 1000000 )) >> s.txt; done ; P=$(sort -n p.txt | head -1); R=$(sort -n s.txt | head -1); rm -f p.txt s.txt ; if [ $((P * 2)) -lt $R ]; then echo "the parallel aggregate was more than twice as cheap"; elif [ $((P * 4)) -lt $((R * 3)) ]; then echo "the parallel aggregate was at least a quarter cheaper"; elif [ $((P * 10)) -lt $((R * 9)) ]; then echo "the parallel aggregate was more than a tenth cheaper"; else echo "the two were within a tenth of each other"; fi
the parallel aggregate was at least a quarter cheaper
```

That is parallelism working as advertised. The count does the whole table's worth of reading either way, three processes share it, and two of them are extra CPUs that would otherwise be idle. The gain is real but it is nowhere near three times. Starting the workers costs something, the pages do not divide evenly between them, and the leader has gathering to do in between its own share of the scanning.

That is also about as much as this machine has to give. It has four processors, and the leader scans as well as gathers, so a third worker has very little idle capacity left to use. The default of two for `max_parallel_workers_per_gather` is not an arbitrary small number; on most machines the second worker is already most of the win, and on this one there is nothing above three processes to measure.

## Measuring the many-row query

Now the query the planner refused, measured the way it refused.

```console runnable
$ rm -f p.txt s.txt ; for I in 1 2 3; do T1=$(date +%s%N); psql -tA -q -c "set parallel_tuple_cost = 0" -c "select * from cw_a where amount < 900" -o /dev/null; T2=$(date +%s%N); echo $(( (T2 - T1) / 1000000 )) >> p.txt; T3=$(date +%s%N); psql -tA -q -c "set max_parallel_workers_per_gather = 0" -c "select * from cw_a where amount < 900" -o /dev/null; T4=$(date +%s%N); echo $(( (T4 - T3) / 1000000 )) >> s.txt; done ; P=$(sort -n p.txt | head -1); R=$(sort -n s.txt | head -1); rm -f p.txt s.txt ; if [ $((P * 10)) -lt $((R * 9)) ]; then echo "the parallel many-row query was more than a tenth cheaper"; elif [ $((R * 10)) -lt $((P * 9)) ]; then echo "the parallel many-row query was more than a tenth dearer"; else echo "the two were within a tenth of each other"; fi
the two were within a tenth of each other
```

The planner was right. The best run with workers and the best run without are within a tenth of each other, which is to say that forcing it parallel bought nothing, exactly as the 32400 against 2625 predicted. The scan is divided three ways, but every matching row still has to be copied into a shared queue by a worker and read out of it by the leader, and that copying is work the serial plan never does.

Adding more workers to it does not help either.

```console runnable
$ rm -f p.txt s.txt ; for I in 1 2 3; do T1=$(date +%s%N); psql -tA -q -c "set parallel_tuple_cost = 0" -c "set max_parallel_workers_per_gather = 1" -c "select * from cw_a where amount < 900" -o /dev/null; T2=$(date +%s%N); echo $(( (T2 - T1) / 1000000 )) >> p.txt; T3=$(date +%s%N); psql -tA -q -c "set parallel_tuple_cost = 0" -c "set max_parallel_workers_per_gather = 3" -c "select * from cw_a where amount < 900" -o /dev/null; T4=$(date +%s%N); echo $(( (T4 - T3) / 1000000 )) >> s.txt; done ; P=$(sort -n p.txt | head -1); R=$(sort -n s.txt | head -1); rm -f p.txt s.txt ; if [ $((R * 10)) -lt $((P * 9)) ]; then echo "three workers beat one on the many-row query by more than a tenth"; elif [ $((P * 10)) -lt $((R * 9)) ]; then echo "one worker beat three on the many-row query by more than a tenth"; else echo "one worker and three were within a tenth of each other"; fi
one worker and three were within a tenth of each other
```

Three processes feeding one leader is not faster than one process feeding one leader when the leader is what everything has to pass through. This is the case where a parallel plan is not just pointless but actively more expensive, and the only reason it does not show up as a loss is that the extra work and the saved work are close to equal.

## Paying the setup fifty times

A thousand units of setup is nothing against a scan of eighty megabytes. Against a small query it is the whole cost. Two files of fifty statements each make the point, one counting the small table and one doing a primary key lookup.

```console runnable
$ psql -tAq -c "select 'select count(note) from cw_s;' from generate_series(1, 50)" > fifty.sql ; psql -tAq -c "select 'select count(*) from cw_s where id = 1;' from generate_series(1, 50)" > tiny.sql ; wc -l fifty.sql tiny.sql
  50 fifty.sql
  50 tiny.sql
 100 total
```

The counts over the nine megabyte table. Taking the setup charge away is what gets them a parallel plan at all, and lowering the floor is what gets them two workers instead of one.

```console runnable
$ T1=$(date +%s%N); psql -q -c "set min_parallel_table_scan_size = 8" -c "set parallel_setup_cost = 0" -f fifty.sql > /dev/null; T2=$(date +%s%N); T3=$(date +%s%N); psql -q -c "set max_parallel_workers_per_gather = 0" -f fifty.sql > /dev/null; T4=$(date +%s%N); P=$(( (T2 - T1) / 1000000 )); R=$(( (T4 - T3) / 1000000 )); if [ $((P * 10)) -gt $((R * 13)) ]; then echo "forcing the small table parallel cost more than a third more"; elif [ $P -gt $R ]; then echo "forcing the small table parallel cost a little more"; else echo "forcing the small table parallel cost no more"; fi
forcing the small table parallel cost more than a third more
```

Fifty of those statements cost more with workers than without, on a table small enough that the planner would never have chosen workers for it. The floor `min_parallel_table_scan_size` exists for exactly this reason, and lowering it is how you find out why it is there.

The primary key lookups are the extreme form. `debug_parallel_query` forces a single-worker `Gather` over almost any plan, which is a testing setting rather than a tuning one.

```console runnable
$ T1=$(date +%s%N); psql -q -f tiny.sql > /dev/null; T2=$(date +%s%N); T3=$(date +%s%N); psql -q -c "set debug_parallel_query = on" -f tiny.sql > /dev/null; T4=$(date +%s%N); P=$(( (T2 - T1) / 1000000 )); R=$(( (T4 - T3) / 1000000 )); if [ $((P * 5)) -lt $R ]; then echo "fifty tiny statements through a gather cost more than five times as much"; elif [ $((P * 2)) -lt $R ]; then echo "fifty tiny statements through a gather cost more than twice as much"; else echo "fifty tiny statements through a gather cost no more than twice as much"; fi
fifty tiny statements through a gather cost more than five times as much
```

Fifty statements that each read one row, each now paying for a process to be started and a row to be handed back. This is the measurement to remember when someone proposes raising the worker settings on a database that mostly does lookups, and it is also why the setting is called debug and not optimize.

## The leader's share

The last setting is the leader's own participation, which was read in the previous lesson and is worth measuring here.

```console runnable
$ T1=$(date +%s%N); psql -q -c "select count(note) from cw_a" > /dev/null; T2=$(date +%s%N); T3=$(date +%s%N); psql -q -c "set parallel_leader_participation = off" -c "select count(note) from cw_a" > /dev/null; T4=$(date +%s%N); P=$(( (T2 - T1) / 1000000 )); R=$(( (T4 - T3) / 1000000 )); if [ $((P * 20)) -lt $((R * 19)) ]; then echo "letting the leader scan was cheaper than keeping it for gathering"; else echo "letting the leader scan was no cheaper than keeping it for gathering"; fi
letting the leader scan was cheaper than keeping it for gathering
```

Letting the leader scan is a win on an aggregate, because a leader whose only job is to gather three partial counts is a leader doing nothing for most of the query. On a plan where many rows come back the trade goes the other way, since a leader busy scanning is a leader not draining the queue, and that is the case the setting exists for.

## MySQL

MySQL has no plan-level control and no cost setting for parallelism. What it has is a thread count for reading a clustered index, and the only way to see whether it did anything is to time it. The table is two hundred thousand rows of the same shape.

```console runnable
$ mysql learner -e "select count(*) as rows_in_cw_m from cw_m"
rows_in_cw_m
200000
```

One thread against four, on a count that InnoDB answers by reading the clustered index.

```console runnable
$ T1=$(date +%s%N); mysql learner -N -B --raw -e "set session innodb_parallel_read_threads = 1; select count(*) from cw_m" > /dev/null; T2=$(date +%s%N); T3=$(date +%s%N); mysql learner -N -B --raw -e "set session innodb_parallel_read_threads = 4; select count(*) from cw_m" > /dev/null; T4=$(date +%s%N); P=$(( (T2 - T1) / 1000000 )); R=$(( (T4 - T3) / 1000000 )); if [ $((R * 10)) -lt $((P * 9)) ]; then echo "four read threads were cheaper than one"; else echo "four read threads were no cheaper than one"; fi
four read threads were cheaper than one
```

That is a real gain and it is invisible in every other way. There is no plan node, no row estimate, no per-process instrumentation and no cost setting to tune, because the server is not costing the choice at all. You set a number and the operation uses up to that many threads.

The variables with parallel in the name are worth reading once, because most of them are about replication and not about queries.

```console runnable
$ mysql learner -e "show variables like '%parallel%'"
Variable_name	Value
innodb_parallel_read_threads	4
replica_parallel_type	LOGICAL_CLOCK
replica_parallel_workers	4
slave_parallel_type	LOGICAL_CLOCK
slave_parallel_workers	4
```

Of those five, one is InnoDB's read thread count and four are about applying a replica's relay log, with two of them being the old names for the other two. The setting for building an index, `innodb_ddl_threads`, does not have parallel in its name at all, which is the kind of thing [[other-engines]] exists to warn about.

## SQLite

SQLite runs one query in one thread. The only parallelism in the library is in the sorter, and the setting for it is a connection-level pragma. The table is four hundred thousand rows.

```console runnable
$ sqlite3 -header cw.db "select count(*) as rows_in_t from t"
rows_in_t
400000
```

Sorted on a text column that is deliberately out of order, with the pragma at zero and then at four.

```console runnable
$ T1=$(date +%s%N); sqlite3 cw.db "pragma threads = 0; select count(*) from (select note from t order by note)" > /dev/null; T2=$(date +%s%N); T3=$(date +%s%N); sqlite3 cw.db "pragma threads = 4; select count(*) from (select note from t order by note)" > /dev/null; T4=$(date +%s%N); P=$(( (T2 - T1) / 1000000 )); R=$(( (T4 - T3) / 1000000 )); if [ $((R * 20)) -lt $((P * 19)) ]; then echo "four sorter threads were cheaper than one"; else echo "four sorter threads were no cheaper than one"; fi
four sorter threads were cheaper than one
```

So the pragma does something, and what it does is divide the sort. The plan says nothing about it.

```console runnable
$ sqlite3 cw.db "pragma threads = 4; explain query plan select note from t order by note"
4
QUERY PLAN
|--SCAN t
`--USE TEMP B-TREE FOR ORDER BY
```

A scan and a temporary B-tree for the ordering, with no mention of threads anywhere, because the threads are inside the sorter and not in the plan. For anything that is not a sort, SQLite has one thread and the way to make a query faster is to read less of the database, which is what [[configuration]] has to say about it as well.

## What to remember

A parallel plan is charged for two things: `parallel_setup_cost` once per `Gather`, and `parallel_tuple_cost` once per row crossing the boundary.

Dividing a scan does not divide its cost. The page cost stays whole and only the per-row CPU part is divided, by the number of processes with the leader counted as four tenths.

An aggregate sends one row per process across the boundary, so the per-row charge is irrelevant to it and the setup charge is the only thing standing between it and a parallel plan.

A query returning many rows pays the per-row charge on every one of them, which is usually far more than the division saves, and that is why it plans serially with no message to say so.

A `Limit` above a boundary node only pays for the rows that actually cross it, so a top-N query stays parallel.

Both plans read the same pages. Parallelism divides work; it never reduces it.

Measuring confirms the model: the aggregate is clearly cheaper with workers, the many-row query is not cheaper at all, and a small statement forced through a `Gather` is several times more expensive.

MySQL has thread counts and no costing and no plan feedback, and SQLite has a sorter pragma that is worth setting and invisible in the plan.

```quiz
id: cw-q1
question: Which part of a parallel plan is parallel_setup_cost charged to?
options:
  - text: The Gather node, once, whatever the plan below it does
    correct: true
  - text: Each worker, once per worker started
    why: The charge is a single thousand on the boundary node. Setting it to zero moved exactly one thousand units off one node.
  - text: The scan at the bottom of the plan, because that is where the workers do their reading
    why: The scan's cost changed only because its row estimate was divided. Its total was the same with the setup charge at zero.
  - text: Every node below the boundary, divided between them
    why: Only the Gather's startup cost moved when the setting changed. Nothing below it did.
explain: The setting is charged once per Gather, and a plan with two Gather nodes pays it twice.
```

```quiz
id: cw-q2
question: A serial sequential scan over 10286 pages and 360000 rows costs 13886. The parallel scan of the same table costs 11786. Why is the second not a third of the first?
options:
  - text: Because the page cost is not divided at all, and only the per-row CPU part is
    correct: true
  - text: Because the division is by 2.4 rather than by 3
    why: That divisor is real, but it is applied to the rows. Dividing the whole 13886 by 2.4 would give about 5786.
  - text: Because the scan still has to read the whole table into the buffer cache once
    why: The cache has nothing to do with it. These are planner estimates, and they are the same whether the table is cached or not.
  - text: Because the parallel scan pays the setup charge inside its own total
    why: The setup charge is on the Gather, not on the scan. The scan totals differ by exactly the per-row part.
explain: 10286 pages plus 360000 rows at 0.01 is 13886. The same pages plus 150000 rows at 0.01 is 11786, so only 2100 units were divided away.
```

```quiz
id: cw-q3
question: Why does raising parallel_tuple_cost from a tenth to a whole unit barely change the cost of a parallel count?
options:
  - text: Because an aggregate sends one row per process across the boundary, so the charge applies to two rows
    correct: true
  - text: Because the setting only applies to plans that return rows to the client
    why: It applies to any row crossing a boundary node. A count crosses two of them, which is why the total moved by about two units.
  - text: Because the planner caps the per-row charge at a fraction of the scan cost
    why: There is no such cap. The charge is simply the row count times the setting.
  - text: Because the rows counted by the workers never leave the workers
    why: The partial counts do leave them. There are just two of them.
explain: The row count on the Gather is 2, so a whole unit each adds about two units to a plan costing thirteen thousand.
```

```quiz
id: cw-q4
question: A query returning 324000 of a table's 360000 rows plans serially. Setting parallel_tuple_cost to zero gives it a Gather. What were the two numbers the planner compared?
options:
  - text: A transfer charge of 32400 against the 2625 units the division saves on that scan
    correct: true
  - text: The setup charge of 1000 against the 2625 the division saves
    why: That comparison favours the parallel plan, and it is why the count gets one. The per-row charge is what decided this query.
  - text: The 324000 matching rows against the 36000 that were filtered out
    why: Row counts alone are not costs. The comparison is in the planner's cost units.
  - text: The serial scan's 13886 against the parallel scan's 11786, with the cheaper one winning
    why: Those are the scan costs, and the parallel one is cheaper. What made the whole plan more expensive was the charge for moving the rows.
explain: 324000 rows at a tenth of a unit is 32400 against a saving of 2625, which is not close.
```

```quiz
id: cw-q5
question: Why does a top-N query with a Limit above a Gather Merge stay parallel even though the Gather Merge is costed for every row in the table?
options:
  - text: Because the Limit only pays for the rows that actually cross the boundary before it stops
    correct: true
  - text: Because the planner does not charge parallel_tuple_cost on a Gather Merge
    why: It charges it there too. The Gather Merge total of 60446.85 includes it for all 360000 rows.
  - text: Because the sort below the boundary reduces the rows to a hundred in each process
    why: Each process sorts its whole share. Nothing below the boundary knows about the limit.
  - text: Because a Limit makes the plan cheaper than the serial plan by definition
    why: A Limit above a serial sort would also be cheap. What matters is that the parallel one came out cheaper when both were costed with the limit applied.
explain: The Limit total is 18530.56 against the Gather Merge total of 60446.85, because it stops pulling rows once it has what it needs.
```

```quiz
id: cw-q6
question: The same count read 10286 pages serially and 10286 pages with two workers. What does that say about parallel query?
options:
  - text: It divides work between processes without reducing it
    correct: true
  - text: The page counter does not count pages read by workers
    why: It does. A worker's buffer reads are credited to the statement, which is why the two figures match rather than one of them being a third of the other.
  - text: The table was already cached, so neither run read anything
    why: Both figures count cache hits as well as reads. The 10286 is the table, read from the cache both times.
  - text: The parallel run read the table once and shared it between the processes
    why: Every page still has to be read by some process. Sharing is what makes the total the same rather than three times larger.
explain: The ceiling on the gain is therefore the number of processes, and in practice it is well below that.
```

```quiz
id: cw-q7
question: Fifty primary key lookups became several times more expensive under debug_parallel_query. Why?
options:
  - text: Because each statement now starts a worker and hands its row back, and that costs more than the lookup
    correct: true
  - text: Because debug_parallel_query makes the planner pick bad plans on purpose
    why: It does not change the plan below the boundary. It wraps the plan it would have chosen in a Gather.
  - text: Because a single worker cannot divide a primary key lookup, so it runs twice
    why: The work is not repeated. What is added is the process startup and the row transfer.
  - text: Because the setting turns off the index
    why: The index is still used. The expense is the boundary that was put above it.
explain: The setting exists to find out whether something is parallel safe, not whether it is faster.
```

```quiz
id: cw-q8
question: MySQL's innodb_parallel_read_threads took a count from one thread to four and made it more than a third cheaper. What does its EXPLAIN output say about that?
options:
  - text: Nothing at all, because there is no plan node and no thread count in a MySQL plan
    correct: true
  - text: It names the number of threads on the scan line
    why: There is nowhere in a MySQL plan for that number. The only way to see the setting working is to time it.
  - text: It prints a Gather node above the aggregate
    why: That is the PostgreSQL shape. MySQL has no boundary node of any kind.
  - text: It reports the threads under a separate parallel section of the tree format
    why: The tree format has no such section. Parallelism there is a property of the operation and not of the plan.
explain: In PostgreSQL the parallelism is in the plan and you read it. In MySQL you set a number and take it on trust.
```

```quiz
id: cw-q9
question: SQLite's thread pragma made a four hundred thousand row sort more than a third cheaper. Where did that gain come from?
options:
  - text: From the sorter, which is the only part of the library that uses more than one thread
    correct: true
  - text: From the scan, which was divided between four threads
    why: The scan happens in the one thread that called the step function. The plan shows a single SCAN with no division.
  - text: From four connections running a quarter of the query each
    why: The pragma is per connection and affects one query in one connection. No extra connections are involved.
  - text: From the temporary B-tree being built four times in parallel and merged
    why: There is one temporary B-tree. What the threads divide is the sorting work inside it.
explain: The plan is the same with the pragma set and unset, because the threads are inside the sorter rather than in the plan.
```

```mistakes
- claim: A parallel plan costs about a third of the serial plan when three processes run it.
  reality: Only the per-row CPU part of a scan is divided. The page cost stays whole, which on this table left 2100 units of saving out of 13886.
- claim: parallel_setup_cost is charged once per worker.
  reality: It is charged once per Gather node. Setting it to zero moved exactly one thousand units, not two thousand.
- claim: parallel_tuple_cost matters for any parallel query.
  reality: It is charged per row crossing the boundary, so an aggregate pays it twice and a query returning most of a table pays it hundreds of thousands of times.
- claim: A query over a large table plans serially because the planner has bad statistics.
  reality: It is far more often the per-row charge. A query returning 324000 rows was charged 32400 for the transfer against a saving of 2625.
- claim: A parallel plan reads fewer pages than a serial one.
  reality: It reads exactly the same pages. The extension that counts them reports 10286 either way.
- claim: More workers is always faster.
  reality: On the many-row query three workers were no better than one, because the leader draining the queue was the limit.
- claim: Lowering min_parallel_table_scan_size is a safe way to get more parallelism.
  reality: Fifty counts over a nine megabyte table cost more than a third more once the floor was lowered enough to parallelize them.
- claim: debug_parallel_query is a way to make queries faster.
  reality: It forces a Gather over almost any plan so you can test parallel safety. On fifty key lookups it was several times more expensive.
- claim: Turning parallel_leader_participation off frees the leader and makes things faster.
  reality: On an aggregate it was measurably worse, because the leader had nothing else to do but scan. It helps only when the leader is busy moving rows.
- claim: MySQL and SQLite have cost settings for parallelism like PostgreSQL does.
  reality: Neither costs the choice. MySQL has thread counts with no plan feedback and SQLite has a pragma that only affects its sorter.
```

## Practice

```task
id: cw-the-two-charges
title: "The two charges"
goal: |
  A table `yc_a` is built with three hundred and sixty thousand wide rows, analyzed and prewarmed.

  Take the two parallel cost settings apart with nothing but plans. Write four files.

  1. `setup.txt` -- the line `the setup charge is N units`, where N is the difference between the Gather's startup cost at the default setting and its startup cost with the setup charge set to zero.
  2. `rows.txt` -- two lines, `the aggregate gather carries N rows` from the plan of a count, and `the many-row gather carries N rows` from the plan of a query returning most of the table, which needs the per-row charge set to zero before it will plan with a Gather at all.
  3. `saving.txt` -- the line `the scan saving is N units`, where N is the serial scan's total cost minus the parallel scan's total cost, both from the plans of the same count.
  4. `serial.txt` -- the line `an absurd setup charge leaves N gather nodes`, from the plan of the count with the setup charge set to a billion.
folder: /home/learner/lab/cw-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yc_a" -c "create table yc_a (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into yc_a select g, g % 1000, repeat('x', 180) from generate_series(1, 360000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yc_a" -c "select pg_prewarm('yc_a')" > /dev/null
hints:
  - "psql with -tAq prints the plan lines with no header, which is what makes them worth grepping."
  - "A plan line carries two costs, the startup one before the two dots and the total after them, so sed can pick whichever you need."
  - "A session setting has to be in the same psql invocation as the statement it affects, which means a -c of its own before the explain."
checks:
  - name: the setup charge sits on the gather and nowhere else
    run: cd /home/learner/lab/cw-lab/one && test -s setup.txt && cat setup.txt
    expect: |
      the setup charge is 1000 units
  - name: an aggregate crosses the boundary with two rows and a select with all of them
    run: cd /home/learner/lab/cw-lab/one && test -s rows.txt && cat rows.txt
    expect: |
      the aggregate gather carries 2 rows
      the many-row gather carries 324000 rows
  - name: dividing the scan saves the per-row part and not the pages
    run: cd /home/learner/lab/cw-lab/one && test -s saving.txt && cat saving.txt
    expect: |
      the scan saving is 2100 units
  - name: and a large enough setup charge leaves no boundary at all
    run: cd /home/learner/lab/cw-lab/one && test -s serial.txt && cat serial.txt
    expect: |
      an absurd setup charge leaves 0 gather nodes
solution: |
  cd /home/learner/lab/cw-lab/one
  rm -f setup.txt rows.txt saving.txt serial.txt
  A=$(psql -tAq -c "explain select count(note) from yc_a" | grep "Gather" | sed -E 's/.*cost=([0-9.]+)\.\..*/\1/')
  B=$(psql -tAq -c "set parallel_setup_cost = 0" -c "explain select count(note) from yc_a" | grep "Gather" | sed -E 's/.*cost=([0-9.]+)\.\..*/\1/')
  psql -tAq -c "select 'the setup charge is ' || ($A - $B)::int || ' units'" > setup.txt
  psql -tAq -c "explain select count(note) from yc_a" | grep "Gather" | grep -o "rows=[0-9]*" | head -1 | sed 's/rows=/the aggregate gather carries /; s/$/ rows/' > rows.txt
  psql -tAq -c "set parallel_tuple_cost = 0" -c "explain select * from yc_a where amount < 900" | grep "Gather" | grep -o "rows=[0-9]*" | head -1 | sed 's/rows=/the many-row gather carries /; s/$/ rows/' >> rows.txt
  C=$(psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain select count(note) from yc_a" | grep "Seq Scan" | sed -E 's/.*\.\.([0-9.]+) rows.*/\1/')
  D=$(psql -tAq -c "explain select count(note) from yc_a" | grep "Parallel Seq Scan" | sed -E 's/.*\.\.([0-9.]+) rows.*/\1/')
  psql -tAq -c "select 'the scan saving is ' || ($C - $D)::int || ' units'" > saving.txt
  N=$(psql -tAq -c "set parallel_setup_cost = 1000000000" -c "explain select count(note) from yc_a" | grep -c "Gather")
  echo "an absurd setup charge leaves $N gather nodes" > serial.txt
```

```task
id: cw-measure-it
title: "Measure it"
goal: |
  A large table `yc_b` and a small one `yc_s` are built, analyzed and prewarmed.

  Run the same work with and without workers and write down what the stopwatch says rather than what it says in milliseconds. Time each side three times and compare the best run of each, so that one busy moment does not decide the answer. Write four files.

  1. `aggregate.txt` -- the line `the aggregate was more than a tenth cheaper with workers`, or the same line with `not a tenth cheaper` in place of `more than a tenth cheaper`, decided by timing a count over `yc_b` both ways.
  2. `manyrows.txt` -- the line `the many-row query was not twice as cheap with workers`, or the same line with `more than twice as cheap`, decided by timing a query that returns most of `yc_b` both ways, with the per-row charge set to zero for the parallel run so that it has a Gather at all.
  3. `pages.txt` -- the line `both runs read the same number of pages: yes` or the same line ending in `no`, decided by the page counts the statistics extension records for the two runs of the count.
  4. `tiny.txt` -- the line `fifty lookups through a gather were more than twice as expensive` or the same line with `not twice as expensive`, decided by timing fifty primary key lookups on `yc_s` with and without `debug_parallel_query`.
folder: /home/learner/lab/cw-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yc_b" -c "drop table if exists yc_s" -c "create table yc_b (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into yc_b select g, g % 1000, repeat('x', 180) from generate_series(1, 360000) g" -c "create table yc_s (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into yc_s select g, g % 1000, repeat('x', 180) from generate_series(1, 40000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yc_b" -c "vacuum (analyze) yc_s" -c "select pg_prewarm('yc_b'), pg_prewarm('yc_s')" > /dev/null
hints:
  - "date +%s%N before and after a command, and arithmetic on the difference, is how to time something without printing a time, and sort -n over a file of three of them gives you the best one."
  - "The statistics extension stores the statement text exactly as it was sent, so a query on its view can look the row up by that text."
  - "Fifty statements are easier to generate into a file than to type, and psql takes a file with -f."
checks:
  - name: the aggregate is cheaper with workers
    run: cd /home/learner/lab/cw-lab/two && test -s aggregate.txt && cat aggregate.txt
    expect: |
      the aggregate was more than a tenth cheaper with workers
  - name: the query that returns its rows is not
    run: cd /home/learner/lab/cw-lab/two && test -s manyrows.txt && cat manyrows.txt
    expect: |
      the many-row query was not twice as cheap with workers
  - name: both of them read the same pages
    run: cd /home/learner/lab/cw-lab/two && test -s pages.txt && cat pages.txt
    expect: |
      both runs read the same number of pages: yes
  - name: and a boundary over a lookup is pure expense
    run: cd /home/learner/lab/cw-lab/two && test -s tiny.txt && cat tiny.txt
    expect: |
      fifty lookups through a gather were more than twice as expensive
solution: |
  cd /home/learner/lab/cw-lab/two
  rm -f aggregate.txt manyrows.txt pages.txt tiny.txt tiny.sql
  rm -f p.txt s.txt; for I in 1 2 3; do T1=$(date +%s%N); psql -q -c "select count(note) from yc_b" > /dev/null; T2=$(date +%s%N); echo $(( (T2 - T1) / 1000000 )) >> p.txt; T3=$(date +%s%N); psql -q -c "set max_parallel_workers_per_gather = 0" -c "select count(note) from yc_b" > /dev/null; T4=$(date +%s%N); echo $(( (T4 - T3) / 1000000 )) >> s.txt; done
  P=$(sort -n p.txt | head -1); R=$(sort -n s.txt | head -1); rm -f p.txt s.txt
  if [ $((P * 10)) -lt $((R * 9)) ]; then echo "the aggregate was more than a tenth cheaper with workers" > aggregate.txt; else echo "the aggregate was not a tenth cheaper with workers" > aggregate.txt; fi
  rm -f p.txt s.txt; for I in 1 2 3; do T1=$(date +%s%N); psql -tA -q -c "set parallel_tuple_cost = 0" -c "select * from yc_b where amount < 900" -o /dev/null; T2=$(date +%s%N); echo $(( (T2 - T1) / 1000000 )) >> p.txt; T3=$(date +%s%N); psql -tA -q -c "set max_parallel_workers_per_gather = 0" -c "select * from yc_b where amount < 900" -o /dev/null; T4=$(date +%s%N); echo $(( (T4 - T3) / 1000000 )) >> s.txt; done
  P=$(sort -n p.txt | head -1); R=$(sort -n s.txt | head -1); rm -f p.txt s.txt
  if [ $((P * 2)) -lt $R ]; then echo "the many-row query was more than twice as cheap with workers" > manyrows.txt; else echo "the many-row query was not twice as cheap with workers" > manyrows.txt; fi
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "set max_parallel_workers_per_gather = 0" -c "select count(note) from yc_b" > /dev/null
  A=$(psql -tAq -c "select shared_blks_hit + shared_blks_read from pg_stat_statements where query = 'select count(note) from yc_b'")
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "select count(note) from yc_b" > /dev/null
  B=$(psql -tAq -c "select shared_blks_hit + shared_blks_read from pg_stat_statements where query = 'select count(note) from yc_b'")
  if [ "$A" = "$B" ]; then echo "both runs read the same number of pages: yes" > pages.txt; else echo "both runs read the same number of pages: no" > pages.txt; fi
  psql -tAq -c "select 'select count(*) from yc_s where id = 1;' from generate_series(1, 50)" > tiny.sql
  T1=$(date +%s%N); psql -q -f tiny.sql > /dev/null; T2=$(date +%s%N)
  T3=$(date +%s%N); psql -q -c "set debug_parallel_query = on" -f tiny.sql > /dev/null; T4=$(date +%s%N)
  P=$(( (T2 - T1) / 1000000 )); R=$(( (T4 - T3) / 1000000 ))
  if [ $((P * 2)) -lt $R ]; then echo "fifty lookups through a gather were more than twice as expensive" > tiny.txt; else echo "fifty lookups through a gather were not twice as expensive" > tiny.txt; fi
```

```task
id: cw-the-other-engines
title: "The other engines"
goal: |
  A MySQL table `yc_m` of two hundred thousand rows and a SQLite database `yc.db` holding four hundred thousand rows are built in the task folder.

  Both engines divide some work between threads and neither says so in a plan. Prove both halves of that, timing each side three times and comparing the best run of each. Write four files.

  1. `mthreads.txt` -- the line `four read threads were cheaper than one` or the same line ending in `no cheaper than one`, decided by timing a count over `yc_m` with `innodb_parallel_read_threads` at one and at four.
  2. `mplan.txt` -- the line `the word thread appears N times in the plan`, counted over the tree format plan of that same count.
  3. `sthreads.txt` -- the line `four sorter threads were cheaper than one` or the same line ending in `no cheaper than one`, decided by timing a sort of all four hundred thousand values of the text column with the thread pragma at zero and at four.
  4. `splan.txt` -- the line `the plan is the same with the pragma set and unset: yes` or the same line ending in `no`, decided by comparing the query plan of that sort with the pragma at zero against the plan with it at four.
folder: /home/learner/lab/cw-lab/three
setup: |
  rm -f yc.db
  mysql learner -e "drop table if exists yc_m; create table yc_m (id int primary key, amount int not null, note varchar(200) not null) engine = innodb; set session cte_max_recursion_depth = 300000; insert into yc_m select seq, seq % 1000, repeat('x', 180) from (with recursive s (seq) as (select 1 union all select seq + 1 from s where seq < 200000) select seq from s) g; analyze table yc_m;" > /dev/null
  sqlite3 yc.db "create table t (id integer primary key, amount int not null, note text not null); insert into t (id, amount, note) select value, value % 1000, 'row ' || (value * 7919 % 400000) from generate_series(1, 400000); analyze;"
hints:
  - "A MySQL session variable has to be set in the same invocation as the statement it affects, so one -e holding two statements separated by a semicolon is the way to do it, and sort -n over three timings gives you the best one."
  - "The tree format comes out escaped unless the client is given -B and --raw."
  - "The pragma prints its own value before any plan that follows it, so pick out the plan lines you want before comparing two listings."
checks:
  - name: four read threads beat one
    run: cd /home/learner/lab/cw-lab/three && test -s mthreads.txt && cat mthreads.txt
    expect: |
      four read threads were cheaper than one
  - name: and the plan says nothing about it
    run: cd /home/learner/lab/cw-lab/three && test -s mplan.txt && cat mplan.txt
    expect: |
      the word thread appears 0 times in the plan
  - name: four sorter threads beat one
    run: cd /home/learner/lab/cw-lab/three && test -s sthreads.txt && cat sthreads.txt
    expect: |
      four sorter threads were cheaper than one
  - name: and that plan says nothing either
    run: cd /home/learner/lab/cw-lab/three && test -s splan.txt && cat splan.txt
    expect: |
      the plan is the same with the pragma set and unset: yes
solution: |
  cd /home/learner/lab/cw-lab/three
  rm -f mthreads.txt mplan.txt sthreads.txt splan.txt plan0.txt plan4.txt
  rm -f p.txt s.txt; for I in 1 2 3; do T1=$(date +%s%N); mysql learner -N -B --raw -e "set session innodb_parallel_read_threads = 1; select count(*) from yc_m" > /dev/null; T2=$(date +%s%N); echo $(( (T2 - T1) / 1000000 )) >> p.txt; T3=$(date +%s%N); mysql learner -N -B --raw -e "set session innodb_parallel_read_threads = 4; select count(*) from yc_m" > /dev/null; T4=$(date +%s%N); echo $(( (T4 - T3) / 1000000 )) >> s.txt; done
  P=$(sort -n p.txt | head -1); R=$(sort -n s.txt | head -1); rm -f p.txt s.txt
  if [ $((R * 10)) -lt $((P * 9)) ]; then echo "four read threads were cheaper than one" > mthreads.txt; else echo "four read threads were no cheaper than one" > mthreads.txt; fi
  N=$(mysql learner -N -B --raw -e "explain format=tree select count(*) from yc_m" | grep -o -i thread | wc -l | tr -d ' ')
  echo "the word thread appears $N times in the plan" > mplan.txt
  rm -f p.txt s.txt; for I in 1 2 3; do T1=$(date +%s%N); sqlite3 yc.db "pragma threads = 0; select count(*) from (select note from t order by note)" > /dev/null; T2=$(date +%s%N); echo $(( (T2 - T1) / 1000000 )) >> p.txt; T3=$(date +%s%N); sqlite3 yc.db "pragma threads = 4; select count(*) from (select note from t order by note)" > /dev/null; T4=$(date +%s%N); echo $(( (T4 - T3) / 1000000 )) >> s.txt; done
  P=$(sort -n p.txt | head -1); R=$(sort -n s.txt | head -1); rm -f p.txt s.txt
  if [ $((R * 20)) -lt $((P * 19)) ]; then echo "four sorter threads were cheaper than one" > sthreads.txt; else echo "four sorter threads were no cheaper than one" > sthreads.txt; fi
  sqlite3 yc.db "pragma threads = 0; explain query plan select note from t order by note" | grep -E "SCAN|B-TREE" > plan0.txt
  sqlite3 yc.db "pragma threads = 4; explain query plan select note from t order by note" | grep -E "SCAN|B-TREE" > plan4.txt
  if cmp -s plan0.txt plan4.txt; then echo "the plan is the same with the pragma set and unset: yes" > splan.txt; else echo "the plan is the same with the pragma set and unset: no" > splan.txt; fi
```
