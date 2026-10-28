---
id: partition-pruning
title: "Partition pruning"
summary: "The read-side payoff, proved rather than assumed. Pruning at plan time, where the unwanted partitions never reach the plan; pruning at run time, where the plan says Subplans Removed or never executed; and the five predicate shapes that quietly turn a twelve-partition table back into a twelve-partition scan."
minutes: 50
objectives:
  - Read a plan and say which partitions it will touch, and prove the number
  - Tell plan-time pruning from run-time pruning by what the plan prints
  - Write the predicate that prunes and recognise the five shapes that do not
  - Know why a parameter or a subquery changes when the pruning happens
  - Say what MySQL reports instead, and that SQLite prunes nothing at all
---

Partitioning a table pays for itself on the write side immediately: dropping a partition is a file unlink, and a vacuum of one partition is a vacuum of one partition. On the read side it pays only when the server can work out, from the query, that most of the partitions cannot contain a matching row. That is partition pruning, and this lesson is about proving it happened rather than assuming it did.

There are two moments at which it can happen, and they look different in the plan.

Plan-time pruning happens while the statement is being planned, when the predicate compares the key against something the planner already knows. The unwanted partitions are not in the plan at all, so there is nothing to see: the plan simply names one table. Everything here is read out of a plan, so the reading of plans from [[explain-and-the-planner]] is assumed.

Run-time pruning happens after planning, when the value arrives: a parameter, a subquery result, a value from the other side of a join. The partitions are in the plan because the planner could not rule them out, and the executor skips them. The plan says so, in one of two ways, and recognising those two lines is most of what this lesson teaches.

## Twelve partitions

```console runnable
$ psql -c "create table pp_e (id bigint generated always as identity, at date not null, cust int not null, amount int not null, primary key (id, at)) partition by range (at)"
CREATE TABLE
```

```console runnable
$ psql -tAq -c "select format('create table pp_e_%s partition of pp_e for values from (%L) to (%L);', to_char(d, 'YYYYMM'), d::date, (d + interval '1 month')::date) from generate_series('2025-01-01'::date, '2025-12-01'::date, interval '1 month') d" > parts.sql; head -2 parts.sql
create table pp_e_202501 partition of pp_e for values from ('2025-01-01') to ('2025-02-01');
create table pp_e_202502 partition of pp_e for values from ('2025-02-01') to ('2025-03-01');
```

Twelve statements written by one query, which is a habit worth having: the partition definitions of a time-partitioned table are mechanical, and generating them from a query beats typing them. The format function with the L placeholder quotes each value as a literal, which is what makes the generated text safe to run.

```console runnable
$ psql -q -f parts.sql; psql -tAq -c "select count(*) || ' partitions' from pg_inherits where inhparent = 'pp_e'::regclass"
12 partitions
```

```console runnable
$ psql -q -c "insert into pp_e (at, cust, amount) select '2025-01-01'::date + (g % 365), g % 50, g from generate_series(1, 12000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) pp_e"
```

```console runnable
$ psql -tAq -c "select tableoid::regclass || ' | ' || count(*) from pp_e group by tableoid order by 1"
pp_e_202501 | 1022
pp_e_202502 | 924
pp_e_202503 | 1023
pp_e_202504 | 990
pp_e_202505 | 1023
pp_e_202506 | 990
pp_e_202507 | 1023
pp_e_202508 | 1023
pp_e_202509 | 990
pp_e_202510 | 1023
pp_e_202511 | 977
pp_e_202512 | 992
```

Twelve thousand rows over three hundred and sixty-five days, about a thousand per month, which is small enough to read and large enough that the plans are the plans you would get on a real table.

## Pruning at plan time

```console runnable
$ psql -c "explain (costs off) select count(*) from pp_e where at >= '2025-03-01' and at < '2025-04-01'"
                                 QUERY PLAN                                 
----------------------------------------------------------------------------
 Aggregate
   ->  Seq Scan on pp_e_202503 pp_e
         Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date))
(3 rows)
```

One partition in the plan and no Append node at all, because there is nothing to append: the planner reduced the twelve to one and then flattened the single-child Append away. This is the best case, and the way to recognise it is that the plan names a partition rather than the parent.

```console runnable
$ psql -c "explain (analyze, timing off, summary off) select count(*) from pp_e where at = '2025-03-05'"
                                             QUERY PLAN                                             
----------------------------------------------------------------------------------------------------
 Aggregate  (cost=19.87..19.88 rows=1 width=8) (actual rows=1.00 loops=1)
   Buffers: shared hit=7
   ->  Seq Scan on pp_e_202503 pp_e  (cost=0.00..19.79 rows=33 width=0) (actual rows=33.00 loops=1)
         Filter: (at = '2025-03-05'::date)
         Rows Removed by Filter: 990
         Buffers: shared hit=7
 Planning:
   Buffers: shared hit=219
(8 rows)
```

With ANALYZE the numbers confirm it. Seven buffers read, which is one partition's worth of pages, and the filter threw away nine hundred and ninety rows of the one thousand and twenty-three in March because the predicate asked for one day. The partition was pruned; the rows inside it still had to be filtered, which is the distinction between what partitioning does and what an index does.

## What the plan looks like without it

The setting that controls plan-time pruning can be turned off, which is the quickest way to see what the work was.

```console runnable
$ psql -c "set enable_partition_pruning = off" -c "explain (costs off) select count(*) from pp_e where at >= '2025-03-01' and at < '2025-04-01'"
SET
                                    QUERY PLAN                                    
----------------------------------------------------------------------------------
 Aggregate
   ->  Append
         ->  Seq Scan on pp_e_202501 pp_e_1
               Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date))
         ->  Seq Scan on pp_e_202502 pp_e_2
               Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date))
         ->  Seq Scan on pp_e_202503 pp_e_3
               Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date))
         ->  Seq Scan on pp_e_202504 pp_e_4
               Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date))
         ->  Seq Scan on pp_e_202505 pp_e_5
               Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date))
         ->  Seq Scan on pp_e_202506 pp_e_6
               Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date))
         ->  Seq Scan on pp_e_202507 pp_e_7
               Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date))
         ->  Seq Scan on pp_e_202508 pp_e_8
               Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date))
         ->  Seq Scan on pp_e_202509 pp_e_9
               Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date))
         ->  Seq Scan on pp_e_202510 pp_e_10
               Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date))
         ->  Seq Scan on pp_e_202511 pp_e_11
               Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date))
         ->  Seq Scan on pp_e_202512 pp_e_12
               Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date))
(26 rows)
```

Twelve sequential scans under an Append, each with the same filter, every one of which will read a month that cannot contain a row of March. This is also what the plan looks like when a predicate prevents pruning, which is the next section but one, so it is worth looking at long enough to recognise again.

The setting exists for exactly this: turning it off tells you whether pruning is what makes a query fast. It is on by default and there is no reason to change it in a server configuration. [[configuration]] has the general rules about settings like this one.

```console runnable
$ psql -c "explain (costs off) select count(*) from pp_e where at in ('2025-03-05', '2025-07-05')"
                              QUERY PLAN                              
----------------------------------------------------------------------
 Aggregate
   ->  Append
         ->  Seq Scan on pp_e_202503 pp_e_1
               Filter: (at = ANY ('{2025-03-05,2025-07-05}'::date[]))
         ->  Seq Scan on pp_e_202507 pp_e_2
               Filter: (at = ANY ('{2025-03-05,2025-07-05}'::date[]))
(6 rows)
```

A list of two values prunes to two partitions. The Append is back because there really are two children, and the filter on each is the whole list, which the server still evaluates row by row.

## Volatility decides when pruning can happen

```console runnable
$ psql -tAq -c "select distinct proname || ' | ' || provolatile::text from pg_proc where proname in ('now', 'random', 'to_date', 'date_trunc') order by 1"
date_trunc | i
date_trunc | s
now | s
random | v
to_date | s
```

Every function in PostgreSQL is immutable, stable or volatile, and the three letters are what the catalog stores. [[functions-and-procedures]] is where the classes are defined; what matters here is the consequence.

An immutable function always gives the same answer for the same arguments, so the planner may evaluate it while planning. A stable function gives the same answer within one statement, so the planner may not fold it, but the executor may evaluate it once before the scan begins. A volatile function may give a different answer on every row, so neither can.

That maps exactly onto the two kinds of pruning. An immutable expression prunes at plan time. A stable one prunes at run time, once, before the scans start. A volatile one prunes not at all.

Notice that date_trunc appears twice with two different letters, because the overload on a timestamp without a time zone is immutable and the one on a timestamp with a time zone is stable, since truncating to a month depends on which time zone the month is in. That is the sort of detail that decides whether your query prunes.

## The predicates that prevent pruning

In all five of the following, the answer is the same, and rather than print twelve sequential scans five times the commands count the scan lines of the plan. Twelve means nothing was pruned.

```console runnable
$ psql -c "explain (costs off) select count(*) from pp_e where date_trunc('month', at) = '2025-03-01'" | grep -c "Seq Scan on"
12
```

The key is wrapped in a function. The server has no way to invert date_trunc, so it cannot turn a condition on the result of the function into a condition on the column, and the partition bounds are about the column. This is the same shape as the non-sargable predicate of [[query-tuning]] and it is the most common way to lose pruning.

```console runnable
$ psql -c "explain (costs off) select count(*) from pp_e where at::text like '2025-03%'" | grep -c "Seq Scan on"
12
```

A cast is a function too. Casting the date to text and matching a prefix is a condition on a string, and the bounds are dates. [[type-conversion]] is where the cast rules live.

```console runnable
$ psql -c "explain (costs off) select count(*) from pp_e where extract(month from at) = 3" | grep -c "Seq Scan on"
12
```

Extracting a part of the date is worse than the first two, because there is no rewrite at all: the rows of March 2025 and March 2026 are both month three and they are not contiguous, so no range of dates describes them. A query that really wants every March of every year will read every partition, and that is not a mistake in the query but a mismatch between the question and the partitioning.

```console runnable
$ psql -c "explain (costs off) select count(*) from pp_e where at = '2025-03-05' or cust = 7" | grep -c "Seq Scan on"
12
```

An OR with a non-key column prevents pruning completely, which surprises people who expect the server to prune for the first branch and scan for the second. It cannot, because a row satisfying the second branch could be in any partition, so every partition can contain a matching row. If the two branches are really two questions, two queries combined with UNION ALL each prune on their own.

```console runnable
$ psql -c "explain (costs off) select count(*) from pp_e where at = ('2025-03-01'::date + (random() * 10)::int)" | grep -c "Seq Scan on"
12
```

And a volatile function prunes nothing, at plan time because the planner cannot evaluate it and at run time because its value is not fixed for the statement. There is no Subplans Removed line here, which is the difference from the next section.

## The rewrite

```console runnable
$ psql -c "explain (costs off) select count(*) from pp_e where at >= '2025-03-01' and at < '2025-04-01' and cust = 7"
                                        QUERY PLAN                                         
-------------------------------------------------------------------------------------------
 Aggregate
   ->  Seq Scan on pp_e_202503 pp_e
         Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date) AND (cust = 7))
(3 rows)
```

The condition on the key is a half-open range of constants, and the condition on the other column rides along as a filter. One partition, read once, with the extra predicate costing nothing but the comparison. That is the shape to aim for: compare the partition key against constants, and let everything else be a filter.

## A parameter and the plan cache

```console runnable
$ psql -c "prepare q (date) as select count(*) from pp_e where at = \$1" -c "execute q ('2025-03-05')" -c "execute q ('2025-03-05')" -c "execute q ('2025-03-05')" -c "execute q ('2025-03-05')" -c "execute q ('2025-03-05')" -c "explain (costs off) execute q ('2025-03-05')"
PREPARE
 count 
-------
    33
(1 row)

 count 
-------
    33
(1 row)

 count 
-------
    33
(1 row)

 count 
-------
    33
(1 row)

 count 
-------
    33
(1 row)

                QUERY PLAN                 
-------------------------------------------
 Aggregate
   ->  Seq Scan on pp_e_202503 pp_e
         Filter: (at = '2025-03-05'::date)
(3 rows)
```

Five executions and then a plan, and the plan has the literal in it and names one partition. The statement is prepared, so the parameter could have become a generic plan at the sixth execution, and it did not: the server compared a generic plan against the custom ones and the custom ones won, because a plan made for a known date prunes eleven partitions away at plan time and a generic plan cannot. On a partitioned table the plan cache has a strong reason to keep planning each execution, which is the opposite of the conclusion the tuning module reached for an unpartitioned lookup.

## Pruning at run time

To see the other kind, force the generic plan.

```console runnable
$ psql -c "set plan_cache_mode = force_generic_plan" -c "prepare q (date) as select count(*) from pp_e where at = \$1" -c "explain (costs off) execute q ('2025-03-05')"
SET
PREPARE
                 QUERY PLAN                 
--------------------------------------------
 Aggregate
   ->  Append
         Subplans Removed: 11
         ->  Seq Scan on pp_e_202503 pp_e_1
               Filter: (at = $1)
(5 rows)
```

There it is. The plan has an Append with one child and a line saying eleven subplans were removed, and the surviving child's filter is the parameter rather than a literal. The eleven were removed by the executor when it started, after the parameter value arrived, which is called initial pruning. Note that this is a plain EXPLAIN with no ANALYZE and the line is there anyway, because PostgreSQL 18 performs initial pruning for an EXPLAIN as well and reports what it removed.

```console runnable
$ psql -c "set plan_cache_mode = force_generic_plan" -c "prepare q (date) as select count(*) from pp_e where at = \$1" -c "explain (analyze, timing off, summary off) execute q ('2025-03-05')"
SET
PREPARE
                                                 QUERY PLAN                                                 
------------------------------------------------------------------------------------------------------------
 Aggregate  (cost=235.96..235.97 rows=1 width=8) (actual rows=1.00 loops=1)
   Buffers: shared hit=7
   ->  Append  (cost=0.00..234.97 rows=395 width=0) (actual rows=33.00 loops=1)
         Buffers: shared hit=7
         Subplans Removed: 11
         ->  Seq Scan on pp_e_202503 pp_e_1  (cost=0.00..19.79 rows=33 width=0) (actual rows=33.00 loops=1)
               Filter: (at = $1)
               Rows Removed by Filter: 990
               Buffers: shared hit=7
 Planning:
   Buffers: shared hit=638
(11 rows)
```

With ANALYZE, the same line and the real numbers: thirty-three rows out of a partition read in seven buffers. A generic plan with run-time pruning reads exactly as little as the custom plan did. What it saves is the planning, and what it costs is that the planner had to cost a plan over twelve partitions without knowing which, which is why the custom plan looked cheaper and won when it was allowed to.

## A value the query computes for itself

```console runnable
$ psql -q -c "create table pp_d (at date not null)" -c "insert into pp_d values ('2025-03-05')" -c "analyze pp_d"
```

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off) select count(*) from pp_e where at = (select max(at) from pp_d)"
                               QUERY PLAN                               
------------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   Buffers: shared hit=8
   InitPlan 1
     ->  Aggregate (actual rows=1.00 loops=1)
           Buffers: shared hit=1
           ->  Seq Scan on pp_d (actual rows=1.00 loops=1)
                 Buffers: shared hit=1
   ->  Append (actual rows=33.00 loops=1)
         Buffers: shared hit=8
         ->  Seq Scan on pp_e_202501 pp_e_1 (never executed)
               Filter: (at = (InitPlan 1).col1)
         ->  Seq Scan on pp_e_202502 pp_e_2 (never executed)
               Filter: (at = (InitPlan 1).col1)
         ->  Seq Scan on pp_e_202503 pp_e_3 (actual rows=33.00 loops=1)
               Filter: (at = (InitPlan 1).col1)
               Rows Removed by Filter: 990
               Buffers: shared hit=7
         ->  Seq Scan on pp_e_202504 pp_e_4 (never executed)
               Filter: (at = (InitPlan 1).col1)
         ->  Seq Scan on pp_e_202505 pp_e_5 (never executed)
               Filter: (at = (InitPlan 1).col1)
         ->  Seq Scan on pp_e_202506 pp_e_6 (never executed)
               Filter: (at = (InitPlan 1).col1)
         ->  Seq Scan on pp_e_202507 pp_e_7 (never executed)
               Filter: (at = (InitPlan 1).col1)
         ->  Seq Scan on pp_e_202508 pp_e_8 (never executed)
               Filter: (at = (InitPlan 1).col1)
         ->  Seq Scan on pp_e_202509 pp_e_9 (never executed)
               Filter: (at = (InitPlan 1).col1)
         ->  Seq Scan on pp_e_202510 pp_e_10 (never executed)
               Filter: (at = (InitPlan 1).col1)
         ->  Seq Scan on pp_e_202511 pp_e_11 (never executed)
               Filter: (at = (InitPlan 1).col1)
         ->  Seq Scan on pp_e_202512 pp_e_12 (never executed)
               Filter: (at = (InitPlan 1).col1)
 Planning:
   Buffers: shared hit=651
(37 rows)
```

This is the second way run-time pruning prints itself, and it is the one that confuses everybody. The value comes from a subquery, which the plan runs once as an InitPlan, so the planner could not know it. All twelve partitions are in the plan. Eleven of them say never executed, and one of them ran.

The difference from the previous section is where the skipping happened. There, the executor pruned the subplans away before the Append started, and the removed children are not in the output. Here, the pruning happens as the Append runs, child by child, and the children that were skipped are printed with the marker that says the executor never reached them. Both are run-time pruning; the plan shape differs because the first kind can be decided once at startup and the second cannot.

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off) select count(*) from pp_e where at = (select max(at) from pp_d)" | grep -c "never executed"
11
```

Eleven never executed, one executed. If you remember one thing from this lesson, let it be that a partition in the plan is not a partition that was read, and that the two phrases to look for are Subplans Removed on the Append and never executed on a child.

## The setting that is not this

```console runnable
$ psql -c "show constraint_exclusion"
 constraint_exclusion 
----------------------
 partition
(1 row)
```

```console runnable
$ psql -c "set constraint_exclusion = off" -c "explain (costs off) select count(*) from pp_e where at >= '2025-03-01' and at < '2025-04-01'"
SET
                                 QUERY PLAN                                 
----------------------------------------------------------------------------
 Aggregate
   ->  Seq Scan on pp_e_202503 pp_e
         Filter: ((at >= '2025-03-01'::date) AND (at < '2025-04-01'::date))
(3 rows)
```

That setting is about inheritance, not about declarative partitioning, and turning it off changes nothing here. It is the mechanism PostgreSQL used before version 10 for tables partitioned by hand with CHECK constraints and INHERITS, and it works by proving a child's constraint contradicts the query. Declarative partitioning has its own mechanism, controlled by the setting from earlier in the lesson, and it is both faster and more capable.

The reason to know this is that half the advice on the internet about making partitioned tables prune is about constraint_exclusion, and on a declaratively partitioned table it does nothing at all.

```console runnable
$ psql -tAq -c "select count(*) || ' rows in the March partition' from pp_e where at >= '2025-03-01' and at < '2025-04-01'"
1023 rows in the March partition
```

And the answer the pruned query was computing, for completeness: the March partition holds one thousand and twenty-three rows.

## MySQL

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 20000; create table pp_m (id int not null, at date not null, cust int not null, amount int not null, primary key (id, at)) engine = innodb partition by range columns(at) (partition p202501 values less than ('2025-02-01'), partition p202502 values less than ('2025-03-01'), partition p202503 values less than ('2025-04-01'), partition p202504 values less than ('2025-05-01'), partition pmax values less than (maxvalue)); insert into pp_m (id, at, cust, amount) select g, date_add('2025-01-01', interval (g mod 365) day), g mod 50, g from (with recursive s (g) as (select 1 union all select g + 1 from s where g < 12000) select g from s) t; analyze table pp_m;"
learner.pp_m	analyze	status	OK
```

```console runnable
$ mysql learner -N -B --raw -e "explain select count(*) from pp_m where at >= '2025-03-01' and at < '2025-04-01'" | awk -F'\t' '{print "partitions " $4 " | type " $5 " | rows " $10}'
partitions p202503 | type index | rows 1023
```

MySQL reports pruning in a column of the ordinary EXPLAIN, which is easier to read than a plan tree: the partitions column names exactly the partitions this query will open. One partition and a row estimate of a thousand and twenty-three, which is the whole partition, because MySQL is counting rows it will examine rather than pages.

```console runnable
$ mysql learner -N -B --raw -e "explain select count(*) from pp_m where month(at) = 3" | awk -F'\t' '{print "partitions " $4 " | type " $5 " | rows " $10}'
partitions p202501,p202502,p202503,p202504,pmax | type index | rows 12000
```

The function on the key loses pruning in MySQL exactly as it does in PostgreSQL, and the partitions column says so by naming all five. The row estimate goes to twelve thousand, which is the table.

```console runnable
$ mysql learner -N -B --raw -e "set @d = '2025-03-05'; explain select count(*) from pp_m where at = @d" | awk -F'\t' '{print "partitions " $4 " | type " $5 " | rows " $10}'
partitions p202503 | type index | rows 1023
```

A user variable still prunes to one partition. MySQL does its pruning after the values are known, so there is no plan-time and run-time distinction to make: the partitions column is the answer for this execution.

```console runnable
$ mysql learner -N -B --raw -e "explain select count(*) from pp_m where at = '2025-03-05' or cust = 7" | awk -F'\t' '{print "partitions " $4 " | type " $5 " | rows " $10}'
partitions p202501,p202502,p202503,p202504,pmax | type ALL | rows 12000
```

And the OR with a non-key column loses pruning there too, with the access type dropping to a full scan at the same time.

## SQLite

```console runnable
$ sqlite3 pp.db "create table t_a (id int, g text not null check (g = 'a')); create table t_b (id int, g text not null check (g = 'b')); create view t_all as select * from t_a where g = 'a' union all select * from t_b where g = 'b'; insert into t_a values (1, 'a'), (2, 'a'); insert into t_b values (3, 'b');" ".mode list" "select count(*) || ' rows through the view' from t_all"
3 rows through the view
```

The imitation here is sharper than in the previous lessons, because each branch of the view carries its own predicate on the group column as well as a CHECK constraint. If anything could let an engine skip a branch of a union, this would.

```console runnable
$ sqlite3 pp.db "explain query plan select count(*) from t_all where g = 'a'"
QUERY PLAN
|--CO-ROUTINE t_all
|  `--COMPOUND QUERY
|     |--LEFT-MOST SUBQUERY
|     |  `--SCAN t_a
|     `--UNION ALL
|        `--SCAN t_b
`--SCAN t_all
```

```console runnable
$ sqlite3 pp.db "explain query plan select count(*) from t_all where g = 'z'"
QUERY PLAN
|--CO-ROUTINE t_all
|  `--COMPOUND QUERY
|     |--LEFT-MOST SUBQUERY
|     |  `--SCAN t_a
|     `--UNION ALL
|        `--SCAN t_b
`--SCAN t_all
```

Both tables are scanned for a value only the first one can hold, and both are scanned for a value neither can hold. SQLite does not use a branch's own WHERE clause, or a table's CHECK constraint, to decide that a branch of a compound query can be skipped, so there is no pruning of any kind to be had. A read through the view is a read of every table in it, and the only way to read one table is to name it.

## What to remember

Plan-time pruning leaves the unwanted partitions out of the plan, so a pruned query names one partition and has no Append node. That is the best case and it needs the key compared against something the planner can evaluate.

Run-time pruning prints one of two lines. Subplans Removed on the Append means the executor pruned children at startup, once the parameter was known. The marker never executed on a child means the Append skipped it as it ran, which is what you get when the value comes from an InitPlan or the other side of a join.

A partition that appears in a plan is not a partition that was read. Reading a plan for pruning means reading those two markers, not counting the scan nodes.

The volatility class of the expression decides which kind of pruning you get: immutable prunes at plan time, stable prunes at run time, volatile does not prune.

Five predicate shapes prevent pruning: a function around the key, a cast of the key, a part extracted from the key, an OR with a non-key column, and a volatile expression. The first two have rewrites, the third does not, and the fourth is two queries.

The rewrite is always the same: compare the partition key against constants, in a half-open range, and let the other conditions be filters.

On a partitioned table the plan cache prefers a custom plan, because a plan made for a known value prunes at plan time and a generic plan cannot. That is the reverse of the advice for an unpartitioned lookup.

The setting that controls declarative pruning is enable_partition_pruning, which is on by default and is worth turning off only to find out what it was doing. constraint_exclusion is the old inheritance mechanism and does nothing for a declaratively partitioned table.

MySQL reports the partitions it will read in a column of EXPLAIN, loses pruning for the same predicate shapes, and makes no distinction between plan time and run time.

SQLite has no pruning. A view over a union reads every table in it even when each branch carries a WHERE clause and a CHECK constraint that contradict the query.
```quiz
id: pp-q1
question: A count over a twelve-partition table planned a single sequential scan on one partition, with no Append node. What happened?
options:
  - text: Eleven partitions were pruned while the statement was planned, and the single-child Append was flattened away
    correct: true
  - text: The other eleven partitions are empty, so the planner left them out
    why: Every partition held about a thousand rows. Emptiness is not what pruning is based on.
  - text: The query named that partition directly
    why: It named the parent. The plan names the partition because that is all that is left of it.
  - text: The Append is missing because the query is an aggregate
    why: The aggregate appears above the scan in every one of these plans. An Append with two children is printed.
explain: Plan-time pruning removes partitions before the plan exists, so there is nothing in the output to see except which partition survived. No Append means one child.
```
```quiz
id: pp-q2
question: A plan contains an Append with one child and the line saying five subplans were removed. When were they removed?
options:
  - text: At executor startup, once the parameter value was known, which is initial run-time pruning
    correct: true
  - text: While planning, and the line is a note about what the planner did
    why: A plan-time prune leaves nothing behind. The line exists precisely because the children were in the plan and then were not run.
  - text: As the Append ran, child by child
    why: That kind of skipping prints the children with a never executed marker instead. Removed children do not appear at all.
  - text: When the statement was prepared
    why: Preparing plans nothing, and the removal depends on the value, which arrives at execution.
explain: Initial pruning happens once, after the values are known and before the first row is fetched. The removed children are gone from the output, leaving only the count.
```
```quiz
id: pp-q3
question: One plan prints an Append with eleven children marked never executed; another prints an Append with one child and a count of removed subplans. What distinguishes them?
options:
  - text: Both are run-time pruning; the first could only be decided as the Append ran, the second once at startup
    correct: true
  - text: The first is run-time pruning and the second is plan-time pruning
    why: A plan-time prune has no Append line to report anything. The removal count is the executor reporting its own work.
  - text: The first query was slower because it visited every partition
    why: It read one partition. Never executed means the executor did not reach that child at all.
  - text: The second plan is wrong, because a partitioned table has twelve children
    why: It has twelve subplans until the executor removes eleven. The plan printed is the plan that ran.
explain: The value from an InitPlan arrives in time for the Append to skip children, but the shape of the plan is fixed. A parameter known at startup lets the executor drop the subplans entirely.
```
```quiz
id: pp-q4
question: A plan over twelve partitions shows twelve sequential scan nodes. How many partitions were read?
options:
  - text: You cannot tell from the plan alone; the markers on the nodes are what say which ones ran
    correct: true
  - text: Twelve, because each scan node is a partition the query reads
    why: Eleven of them said never executed in the example. A node in a plan is a plan, not a measurement.
  - text: One, because only one partition can match a given predicate
    why: That depends entirely on the predicate. A predicate on a non-key column really does read all twelve.
  - text: Twelve, unless the plan says Subplans Removed
    why: Subplans Removed is one of the two markers. The other is never executed on the child itself.
explain: Counting scan nodes measures the plan. The two markers, Subplans Removed on the Append and never executed on a child, are what measure the execution.
```
```quiz
id: pp-q5
question: The catalog says now is stable and random is volatile. What does that predict about pruning?
options:
  - text: A predicate using now can prune once at run time; a predicate using random cannot prune at all
    correct: true
  - text: Both prune at plan time, since the planner can evaluate either
    why: Neither can be folded at planning. A stable function may be evaluated once at execution, and a volatile one may not even be that.
  - text: Neither prunes, because only a literal constant can prune
    why: The generic plan pruned on a parameter, which is no more constant than a stable function's result.
  - text: Both prune at run time, since both are evaluated at execution
    why: A volatile function may give a different answer for every row, so no partition can be excluded for the statement.
explain: Immutable prunes at plan time, stable prunes at run time, volatile does not prune. The volatility class of the expression decides which of the three you get.
```
```quiz
id: pp-q6
question: A predicate comparing date_trunc of the partition key against a month read all twelve partitions. What is the fix?
options:
  - text: Compare the key itself against a half-open range of two constants
    correct: true
  - text: Create an index on the expression
    why: An index makes each partition's scan cheaper and tells the planner nothing about which partitions can match.
  - text: Add the expression to the partition key
    why: You cannot change the partition key of an existing table, and the half-open range needs no change to the schema at all.
  - text: Turn the pruning setting back on
    why: It was on. The predicate was the problem, not the setting.
explain: Partition bounds are conditions on the column, so the predicate has to be a condition on the column. This is the sargable rewrite from the tuning module, applied to partitions.
```
```quiz
id: pp-q7
question: A predicate extracting the month from the partition key and comparing it with three read every partition, and the lesson said this one has no rewrite. Why not?
options:
  - text: March of different years is not a contiguous range of dates, so no range on the key describes those rows
    correct: true
  - text: Extract is volatile, so nothing can be evaluated in advance
    why: It is immutable for a date. The problem is that the condition cannot be turned into a range.
  - text: The partitions are monthly, so the question needs yearly partitions
    why: Monthly partitions are exactly right for the query. The problem is a question about every March, which spans them all.
  - text: The comparison is against a numeric, and the key is a date
    why: The type mismatch is not what prevents pruning. A condition on a part of the key is the problem.
explain: Pruning needs a condition the bounds can answer, and the bounds are date ranges. A question about one month of every year genuinely has to read every partition.
```
```quiz
id: pp-q8
question: A predicate of an equality on the key OR an equality on another column read all twelve partitions. Why can the server not prune for the first branch?
options:
  - text: A row satisfying the second branch could be in any partition, so every partition can contain a matching row
    correct: true
  - text: Pruning only works on AND conditions by implementation
    why: It is not an implementation limit. With OR, the whole predicate really can be satisfied by a row in any partition.
  - text: The planner stops looking at the predicate when it meets an OR
    why: It uses what it can. Here there is nothing it can use, because the condition as a whole excludes no partition.
  - text: The other column should have been indexed
    why: An index would help each scan. It would not reduce the number of partitions that can hold a matching row.
explain: Pruning asks whether a partition can contain a matching row. Under OR the answer is yes for all of them, and two queries combined with UNION ALL is how you get two prunes.
```
```quiz
id: pp-q9
question: Turning constraint_exclusion off changed nothing about a declaratively partitioned table's plan. Why?
options:
  - text: It controls the old inheritance mechanism, and declarative partitioning has its own setting
    correct: true
  - text: It only takes effect after a reload
    why: It was set in the session and the plan was made in that session.
  - text: It was already off, and the default is off
    why: The default value is the one that applies to inheritance children, and the plan pruned with it both ways.
  - text: Pruning for declarative partitions is not controlled by any setting
    why: It is controlled by enable_partition_pruning, which turned the pruning off earlier in the lesson.
explain: constraint_exclusion proves a child's CHECK constraint contradicts the query, which is how partitioning worked before version 10. Declarative partitioning uses the bounds directly.
```
```mistakes
- claim: A plan with twelve scan nodes reads twelve partitions.
  reality: Eleven of them said never executed. The markers are the measurement, not the node count.
- claim: If pruning worked there would be a line in the plan saying so.
  reality: Plan-time pruning leaves no trace. The pruned plan simply names one partition and has no Append.
- claim: Subplans Removed means the planner removed them.
  reality: The executor removed them at startup once the parameter was known. The planner could not.
- claim: A plain EXPLAIN cannot show run-time pruning.
  reality: PostgreSQL 18 performs initial pruning for an EXPLAIN too and prints the count of removed subplans.
- claim: A prepared statement on a partitioned table goes generic after five executions like any other.
  reality: The custom plan prunes at plan time and the generic one cannot, so the custom plan usually wins on cost and planning continues.
- claim: Wrapping the key in a function is fine as long as the function is immutable.
  reality: Immutability lets the planner fold the constant side. It does not let it invert the function to get a condition on the column.
- claim: A cast of the key is not a function call.
  reality: It is, and casting the key to text lost pruning exactly as date_trunc did.
- claim: An OR prunes for the branch that mentions the key.
  reality: It prunes nothing, because a row matching the other branch may be in any partition. Two queries under UNION ALL prune separately.
- claim: constraint_exclusion is the setting that makes partitioned tables prune.
  reality: It is the inheritance mechanism from before version 10 and does nothing for a declaratively partitioned table.
- claim: SQLite can skip a branch of a union view when the branch's own WHERE clause contradicts the query.
  reality: It scanned both tables for a value only one could hold, and both again for a value neither could hold.
```
## Practice

```task
id: pp-prune-at-plan-time
title: "Prune at plan time"
goal: |
  A table `pq_a` is built with an identity column, a date `at`, an integer `cust` and a primary key of the identity column and the date, partitioned by range on the date, with six monthly partitions covering January to June 2025 and six thousand rows spread over the first hundred and eighty days.

  Find out which predicates reach one partition and which reach all six, by counting the scan nodes of the plan. Write four files.

  1. `pruned.txt` -- the scan line of the plan of a count over March, with leading spaces removed.
  2. `off.txt` -- the line `with pruning off the plan read N of the 6`, from the same query with plan-time pruning turned off in the session.
  3. `bad.txt` -- the line `the function on the key read N of the 6`, for a count whose predicate compares the month truncated from the key against the first of March.
  4. `good.txt` -- the line `the half-open range read N of the 6`, for a count over March with a second condition on `cust`.
folder: /home/learner/lab/pp-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists pq_a cascade" -c "create table pq_a (id bigint generated always as identity, at date not null, cust int not null, primary key (id, at)) partition by range (at)" > /dev/null
  psql -tAq -c "select format('create table pq_a_%s partition of pq_a for values from (%L) to (%L);', to_char(d, 'YYYYMM'), d::date, (d + interval '1 month')::date) from generate_series('2025-01-01'::date, '2025-06-01'::date, interval '1 month') d" > /tmp/pq_a_parts.sql
  psql -q -f /tmp/pq_a_parts.sql
  psql -q -c "insert into pq_a (at, cust) select '2025-01-01'::date + (g % 180), g % 50 from generate_series(1, 6000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) pq_a" > /dev/null
hints:
  - "A count of the lines matching the scan node is the number of partitions in the plan."
  - "enable_partition_pruning can be set for one psql invocation with its own set command before the explain."
  - "The pruned plan has one scan line and no Append, so grep for the scan and strip the indentation."
checks:
  - name: the pruned plan names one partition
    run: cd /home/learner/lab/pp-lab/one && test -s pruned.txt && cat pruned.txt
    expect: |
      ->  Seq Scan on pq_a_202503 pq_a
  - name: and without pruning it names all of them
    run: cd /home/learner/lab/pp-lab/one && test -s off.txt && cat off.txt
    expect: |
      with pruning off the plan read 6 of the 6
  - name: a function around the key loses it
    run: cd /home/learner/lab/pp-lab/one && test -s bad.txt && cat bad.txt
    expect: |
      the function on the key read 6 of the 6
  - name: and the range keeps it
    run: cd /home/learner/lab/pp-lab/one && test -s good.txt && cat good.txt
    expect: |
      the half-open range read 1 of the 6
solution: |
  cd /home/learner/lab/pp-lab/one
  rm -f pruned.txt off.txt bad.txt good.txt
  psql -c "explain (costs off) select count(*) from pq_a where at >= '2025-03-01' and at < '2025-04-01'" | grep "Seq Scan on" | sed 's/^ *//' > pruned.txt
  N=$(psql -c "set enable_partition_pruning = off" -c "explain (costs off) select count(*) from pq_a where at >= '2025-03-01' and at < '2025-04-01'" | grep -c "Seq Scan on")
  echo "with pruning off the plan read $N of the 6" > off.txt
  N=$(psql -c "explain (costs off) select count(*) from pq_a where date_trunc('month', at) = '2025-03-01'" | grep -c "Seq Scan on")
  echo "the function on the key read $N of the 6" > bad.txt
  N=$(psql -c "explain (costs off) select count(*) from pq_a where at >= '2025-03-01' and at < '2025-04-01' and cust = 7" | grep -c "Seq Scan on")
  echo "the half-open range read $N of the 6" > good.txt
```

```task
id: pp-prune-at-run-time
title: "Prune at run time"
goal: |
  A table `pq_b` is built the same way as the first task, with six monthly partitions and six thousand rows, and a one-row table `pq_c` holds the date of the fifth of March.

  Make the server prune after planning rather than during it, and read both of the ways it reports that. Write four files.

  1. `removed.txt` -- the line reporting removed subplans from the plan of a prepared count on the key, executed for the fifth of March with the generic plan forced, with leading spaces removed.
  2. `param.txt` -- the filter line of the surviving child of that same plan, with leading spaces removed.
  3. `never.txt` -- the line `the subquery plan never executed N partitions`, from a count whose predicate compares the key against the greatest date in `pq_c`.
  4. `custom.txt` -- the filter line of the plan of the same prepared count after five executions without forcing anything, with leading spaces removed.
folder: /home/learner/lab/pp-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists pq_b cascade" -c "drop table if exists pq_c cascade" -c "create table pq_b (id bigint generated always as identity, at date not null, cust int not null, primary key (id, at)) partition by range (at)" > /dev/null
  psql -tAq -c "select format('create table pq_b_%s partition of pq_b for values from (%L) to (%L);', to_char(d, 'YYYYMM'), d::date, (d + interval '1 month')::date) from generate_series('2025-01-01'::date, '2025-06-01'::date, interval '1 month') d" > /tmp/pq_b_parts.sql
  psql -q -f /tmp/pq_b_parts.sql
  psql -q -c "insert into pq_b (at, cust) select '2025-01-01'::date + (g % 180), g % 50 from generate_series(1, 6000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) pq_b" > /dev/null
  psql -q -c "create table pq_c (at date not null)" -c "insert into pq_c values ('2025-03-05')" -c "analyze pq_c" > /dev/null
hints:
  - "plan_cache_mode takes force_generic_plan, and it has to be set in the same session as the prepare and the execute."
  - "A prepared statement lives in one connection, so each psql invocation prepares it again."
  - "The never executed markers appear only with analyze, and counting them is counting the partitions the Append skipped."
checks:
  - name: the executor removed the other subplans
    run: cd /home/learner/lab/pp-lab/two && test -s removed.txt && cat removed.txt
    expect: |
      Subplans Removed: 5
  - name: and the survivor kept the parameter
    run: cd /home/learner/lab/pp-lab/two && test -s param.txt && cat param.txt
    expect: |
      Filter: (at = $1)
  - name: a subquery value skips them as the plan runs
    run: cd /home/learner/lab/pp-lab/two && test -s never.txt && cat never.txt
    expect: |
      the subquery plan never executed 5 partitions
  - name: and left alone the plan cache keeps the value
    run: cd /home/learner/lab/pp-lab/two && test -s custom.txt && cat custom.txt
    expect: |
      Filter: (at = '2025-03-05'::date)
solution: |
  cd /home/learner/lab/pp-lab/two
  rm -f removed.txt param.txt never.txt custom.txt
  psql -c "set plan_cache_mode = force_generic_plan" -c "prepare g (date) as select count(*) from pq_b where at = \$1" -c "explain (costs off) execute g ('2025-03-05')" | grep "Subplans Removed" | sed 's/^ *//' > removed.txt
  psql -c "set plan_cache_mode = force_generic_plan" -c "prepare g (date) as select count(*) from pq_b where at = \$1" -c "explain (costs off) execute g ('2025-03-05')" | grep "Filter" | sed 's/^ *//' > param.txt
  N=$(psql -c "explain (analyze, costs off, timing off, summary off) select count(*) from pq_b where at = (select max(at) from pq_c)" | grep -c "never executed")
  echo "the subquery plan never executed $N partitions" > never.txt
  psql -c "prepare c (date) as select count(*) from pq_b where at = \$1" -c "execute c ('2025-03-05')" -c "execute c ('2025-03-05')" -c "execute c ('2025-03-05')" -c "execute c ('2025-03-05')" -c "execute c ('2025-03-05')" -c "explain (costs off) execute c ('2025-03-05')" | grep "Filter" | sed 's/^ *//' > custom.txt
```

```task
id: pp-the-other-engines
title: "The other engines"
goal: |
  A MySQL table `pq_m` is partitioned by range columns on a date with monthly partitions for January to March 2025 and a final partition with no ceiling, holding six thousand rows. A SQLite database `pq.db` holds two tables with CHECK constraints on a group column and a view that unions them, each branch carrying its own condition on that column.

  Read what each engine prunes. Write four files.

  1. `mgood.txt` -- the line `the range read <partitions>`, from the partitions column of a plain EXPLAIN of a count over March.
  2. `mbad.txt` -- the line `the function read <partitions>`, for a count whose predicate compares the month of the key with three.
  3. `mvar.txt` -- the line `the variable read <partitions>`, for a count comparing the key with a user variable holding the fifth of March.
  4. `slite.txt` -- two lines, `the view holds N rows` and `the plan scanned N of the two tables`, the second counted from the scan lines of the query plan of a count through the view where the group is the first table's value.
folder: /home/learner/lab/pp-lab/three
setup: |
  rm -f pq.db
  mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 20000; drop table if exists pq_m; create table pq_m (id int not null, at date not null, cust int not null, primary key (id, at)) engine = innodb partition by range columns(at) (partition p202501 values less than ('2025-02-01'), partition p202502 values less than ('2025-03-01'), partition p202503 values less than ('2025-04-01'), partition pmax values less than (maxvalue)); insert into pq_m (id, at, cust) select g, date_add('2025-01-01', interval (g mod 180) day), g mod 50 from (with recursive s (g) as (select 1 union all select g + 1 from s where g < 6000) select g from s) t; analyze table pq_m;" > /dev/null
  sqlite3 pq.db "create table t_a (id int, g text not null check (g = 'a')); create table t_b (id int, g text not null check (g = 'b')); create view t_all as select * from t_a where g = 'a' union all select * from t_b where g = 'b'; insert into t_a values (1, 'a'), (2, 'a'); insert into t_b values (3, 'b');"
hints:
  - "In the tabular EXPLAIN of the mysql client the fourth tab separated field is the partitions column."
  - "A user variable is set in the same mysql invocation as the statement that reads it."
  - "The view is called t_all, so a pattern matching the scan lines of the two tables has to anchor at the end of the line."
checks:
  - name: MySQL prunes the range
    run: cd /home/learner/lab/pp-lab/three && test -s mgood.txt && cat mgood.txt
    expect: |
      the range read p202503
  - name: and loses it to the function
    run: cd /home/learner/lab/pp-lab/three && test -s mbad.txt && cat mbad.txt
    expect: |
      the function read p202501,p202502,p202503,pmax
  - name: a user variable still prunes
    run: cd /home/learner/lab/pp-lab/three && test -s mvar.txt && cat mvar.txt
    expect: |
      the variable read p202503
  - name: and SQLite prunes nothing
    run: cd /home/learner/lab/pp-lab/three && test -s slite.txt && cat slite.txt
    expect: |
      the view holds 3 rows
      the plan scanned 2 of the two tables
solution: |
  cd /home/learner/lab/pp-lab/three
  rm -f mgood.txt mbad.txt mvar.txt slite.txt
  G=$(mysql learner -N -B --raw -e "explain select count(*) from pq_m where at >= '2025-03-01' and at < '2025-04-01'" | awk -F'\t' '{print $4}')
  B=$(mysql learner -N -B --raw -e "explain select count(*) from pq_m where month(at) = 3" | awk -F'\t' '{print $4}')
  V=$(mysql learner -N -B --raw -e "set @d = '2025-03-05'; explain select count(*) from pq_m where at = @d" | awk -F'\t' '{print $4}')
  echo "the range read $G" > mgood.txt
  echo "the function read $B" > mbad.txt
  echo "the variable read $V" > mvar.txt
  C=$(sqlite3 pq.db "select count(*) from t_all")
  N=$(sqlite3 pq.db "explain query plan select count(*) from t_all where g = 'a'" | grep -cE 'SCAN t_(a|b)$')
  echo "the view holds $C rows" > slite.txt
  echo "the plan scanned $N of the two tables" >> slite.txt
```
