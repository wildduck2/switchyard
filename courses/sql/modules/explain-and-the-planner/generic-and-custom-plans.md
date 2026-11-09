---
id: generic-and-custom-plans
title: "Generic and custom plans"
summary: "A prepared statement is planned with the parameter values the first five times and then, if the model says it is no worse, planned once without them and reused. How to see which plan you got, what the switch costs when a parameter value is far from average, and how plan_cache_mode takes the decision away from the planner."
minutes: 45
objectives:
  - Prepare a statement and read the plan it executed
  - Say when the server switches to a generic plan and what it compares
  - Read the generic and custom plan counters out of the catalog
  - Measure what a generic plan costs on a skewed parameter value
  - Use plan_cache_mode to force either kind
  - Explain how MySQL and SQLite treat a prepared statement
sources:
  - title: "PostgreSQL PREPARE"
    url: https://www.postgresql.org/docs/18/sql-prepare.html
  - title: "PostgreSQL plan_cache_mode"
    url: https://www.postgresql.org/docs/18/runtime-config-query.html#GUC-PLAN-CACHE-MODE
resources:
  - kind: reference
    title: "MySQL PREPARE statement"
    url: https://dev.mysql.com/doc/refman/8.4/en/prepare.html
  - kind: reference
    title: "SQLite query planner"
    url: https://www.sqlite.org/optoverview.html
---

Everything in this module so far has planned one query with its values in front of it. A prepared statement is the other case. The query text arrives once with holes in it, the values arrive later, and the server has to decide whether to plan it again for every set of values or plan it once with the holes left open and reuse that plan.

It decides both ways. The first five executions are planned with the values, which gives the best plan each time and pays for planning each time. From the sixth, if the plan it can make without the values costs no more than those five did on average, it keeps that one and stops planning. The plan made with the values is a custom plan; the plan made without them is a generic plan.

This matters whether or not you ever type PREPARE, because every serious client library prepares statements for you. That side of it is in [[from-application-code]], the protocol underneath it is in [[the-wire-protocol]], and a query inside a PL/pgSQL function goes through the same cache, which is in [[functions-and-procedures]]. This lesson is the mechanism and how to see it.

## The table

One table with a column whose values are wildly uneven, because that is the case where the two kinds of plan differ. Half the rows carry one tag value and the other half are spread over nearly ten thousand of them.

```console runnable
$ psql -tAq -c "set client_min_messages = warning" -c "drop table if exists gc_t" -c "create table gc_t (id bigint primary key, tag int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into gc_t select g, case when g % 2 = 1 then 1 else 2 + (g % 9973) end, (g % 1000) + 1, 'row ' || g from generate_series(1, 200000) g" -c "create index gc_t_tag on gc_t (tag)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) gc_t" -c "select 'prewarmed ' || (pg_prewarm('gc_t') + pg_prewarm('gc_t_tag')) || ' pages'"
prewarmed 1672 pages
```

```console runnable
$ psql -tAq -c "select 'rows ' || count(*) || ', distinct tags ' || count(distinct tag) || ', tag 1 has ' || count(*) filter (where tag = 1) || ', tag 7 has ' || count(*) filter (where tag = 7) from gc_t" -c "select 'average rows per tag ' || round(count(*) / count(distinct tag)::numeric, 1) from gc_t"
rows 200000, distinct tags 9974, tag 1 has 100000, tag 7 has 10
average rows per tag 20.1
```

Twenty rows per tag on average, ten rows for a typical tag, and a hundred thousand rows for tag 1. Hold on to those three numbers; the whole lesson is the difference between them.

A second table to join to later, one row per row of the first.

```console runnable
$ psql -tAq -c "set client_min_messages = warning" -c "drop table if exists gc_u" -c "create table gc_u (id bigint primary key, extra text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into gc_u select g, 'extra ' || g from generate_series(1, 200000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) gc_u" -c "select 'prewarmed ' || (pg_prewarm('gc_u') + pg_prewarm('gc_u_pkey')) || ' pages'"
prewarmed 1825 pages
```

## Prepare and execute

PREPARE takes a name, the types of the parameters, and the statement. EXECUTE takes the name and the values. The statement lives in the session and disappears with it.

```console runnable
$ psql -tAq -c 'prepare p (int) as select count(*) from gc_t where tag = $1' -c 'execute p (7)' -c 'execute p (1)'
10
100000
```

Ten rows for tag 7 and a hundred thousand for tag 1, from one prepared statement.

## The first plan

EXPLAIN works on EXECUTE, and what it prints is the plan that execution would use. Here is the first one.

```console runnable
$ psql -tAq -c 'prepare p (int) as select count(*) from gc_t where tag = $1' -c 'explain execute p (7)'
Aggregate  (cost=4.50..4.50 rows=1 width=8)
  ->  Index Only Scan using gc_t_tag on gc_t  (cost=0.29..4.47 rows=10 width=0)
        Index Cond: (tag = 7)
```

That is a custom plan. The condition says tag = 7, which means the planner had the value when it planned, looked 7 up in the statistics, and estimated the ten rows that are really there.

## The sixth plan

Now five executions first, then the same EXPLAIN.

```console runnable
$ psql -tAq -c 'prepare p (int) as select count(*) from gc_t where tag = $1' -c 'execute p (7)' -c 'execute p (7)' -c 'execute p (7)' -c 'execute p (7)' -c 'execute p (7)' -c 'explain execute p (7)' -c "select 'generic ' || generic_plans || ', custom ' || custom_plans from pg_prepared_statements"
10
10
10
10
10
Aggregate  (cost=4.70..4.71 rows=1 width=8)
  ->  Index Only Scan using gc_t_tag on gc_t  (cost=0.29..4.65 rows=20 width=0)
        Index Cond: (tag = $1)
generic 1, custom 5
```

The same statement, a different plan. The condition now says tag = $1, the estimate is twenty rows rather than ten, and the counters say one generic plan and five custom ones.

Twenty is the average rows per tag from the first section. That is what a generic plan is: the planner could not look the value up, so it used the average frequency of the column instead.

## The generic plan on its own

You do not have to prepare anything to see it. EXPLAIN has an option that plans the statement as if the parameters were unknown, and it accepts $1 in the text directly.

```console runnable
$ psql -tAq -c 'explain (generic_plan) select count(*) from gc_t where tag = $1'
Aggregate  (cost=4.70..4.71 rows=1 width=8)
  ->  Index Only Scan using gc_t_tag on gc_t  (cost=0.29..4.65 rows=20 width=0)
        Index Cond: (tag = $1)
```

The same plan and the same cost as the one the sixth execution used. This is the quickest way to answer the question of what plan a prepared statement would settle on, and it is the number the server compares against.

## The rule

The decision is one comparison. The server keeps the total cost of each custom plan it makes; from the sixth planning it compares the generic plan's cost against the average of those, plus a small allowance for the planning work the generic plan saves. If the generic plan is no more expensive than that, it wins and no further planning happens.

The allowance is a thousand times the per-operator cost from the previous lesson, which is a quarter of a cost unit at the default. The numbers above are inside it: the custom plan cost 4.50 and the generic plan 4.70, so the generic plan is more expensive, and it was chosen anyway because 0.20 is less than 0.25.

Set the operator cost to zero and the allowance goes with it.

```console runnable
$ psql -tAq -c 'set cpu_operator_cost = 0' -c 'explain (generic_plan) select count(*) from gc_t where tag = $1' -c 'prepare p (int) as select count(*) from gc_t where tag = $1' -c 'execute p (7)' -c 'execute p (7)' -c 'execute p (7)' -c 'execute p (7)' -c 'execute p (7)' -c 'explain execute p (7)' -c "select 'generic ' || generic_plans || ', custom ' || custom_plans from pg_prepared_statements"
Aggregate  (cost=4.30..4.31 rows=1 width=8)
  ->  Index Only Scan using gc_t_tag on gc_t  (cost=0.00..4.30 rows=20 width=0)
        Index Cond: (tag = $1)
10
10
10
10
10
Aggregate  (cost=4.15..4.16 rows=1 width=8)
  ->  Index Only Scan using gc_t_tag on gc_t  (cost=0.00..4.15 rows=10 width=0)
        Index Cond: (tag = 7)
generic 0, custom 6
```

Now the generic plan costs 4.30, the custom plan costs 4.15, there is nothing to cover the difference, and the statement stays custom through all six executions. One setting, no change to the data or the query, and the opposite decision.

## One thing the option will not do

The generic plan option cannot be combined with ANALYZE.

```console runnable
$ psql -tAq -c 'explain (analyze, generic_plan) select count(*) from gc_t where tag = $1'
ERROR:  EXPLAIN options ANALYZE and GENERIC_PLAN cannot be used together
```

That is a real limitation rather than an oversight. A plan with unknown parameters cannot be executed, so there is nothing to measure. To measure a generic plan you prepare the statement, get it to choose one, and run EXPLAIN ANALYZE on the EXECUTE, which is what the next sections do.

## The view

Every prepared statement in the session is a row in a catalog view, with both counters on it.

```console runnable
$ psql -tAq -c 'prepare p (int) as select count(*) from gc_t where tag = $1' -c 'prepare q as select 1' -c "select name || ' | ' || parameter_types::text || ' | ' || result_types::text || ' | generic ' || generic_plans || ' | custom ' || custom_plans from pg_prepared_statements order by name" -c 'deallocate p' -c "select 'prepared now ' || count(*) from pg_prepared_statements" -c 'deallocate all' -c "select 'prepared now ' || count(*) from pg_prepared_statements"
p | {integer} | {bigint} | generic 0 | custom 0
q | {} | {integer} | generic 0 | custom 0
prepared now 1
prepared now 0
```

Six fields worth knowing. The name is what you pass to EXECUTE. The parameter types and result types are arrays of type names, empty for a statement with no parameters. The two counters are how many times each kind of plan has been built, which is the fastest answer to the question of which kind a statement is using now. The view also has the statement text and the time it was prepared, left out here to keep the line short.

DEALLOCATE drops one and DEALLOCATE ALL drops all of them.

## The setting

One setting overrides the whole decision, and it has three values.

```console runnable
$ psql -tAq -c "select name || ' = ' || setting || ', one of ' || array_to_string(enumvals, ', ') from pg_settings where name = 'plan_cache_mode'"
plan_cache_mode = auto, one of auto, force_generic_plan, force_custom_plan
```

Auto is the behaviour above. The other two take the choice away, in either direction, and both are per session like everything in [[configuration]] that changes a plan.

## When it goes wrong

The single-table case above was harmless: both plans were index-only scans and the only difference was the estimate. The damage happens when the estimate is the input to a join.

This is the custom plan for the common value.

```console runnable
$ psql -tAq -c 'prepare j (int) as select count(u.extra) from gc_t t join gc_u u on u.id = t.id where t.tag = $1' -c 'explain execute j (1)'
Aggregate  (cost=9198.31..9198.32 rows=1 width=8)
  ->  Hash Join  (cost=5149.30..8948.31 rows=100000 width=12)
        Hash Cond: (u.id = t.id)
        ->  Seq Scan on gc_u u  (cost=0.00..3274.00 rows=200000 width=20)
        ->  Hash  (cost=3899.30..3899.30 rows=100000 width=8)
              ->  Bitmap Heap Scan on gc_t t  (cost=1179.30..3899.30 rows=100000 width=8)
                    Recheck Cond: (tag = 1)
                    ->  Bitmap Index Scan on gc_t_tag  (cost=0.00..1154.30 rows=100000 width=0)
                          Index Cond: (tag = 1)
```

A hundred thousand rows on the left of a hash join, which reads the other table once and builds a hash table. Now the generic plan for the same query.

```console runnable
$ psql -tAq -c 'explain (generic_plan) select count(u.extra) from gc_t t join gc_u u on u.id = t.id where t.tag = $1'
Aggregate  (cost=246.50..246.51 rows=1 width=8)
  ->  Nested Loop  (cost=4.87..246.45 rows=20 width=12)
        ->  Bitmap Heap Scan on gc_t t  (cost=4.45..77.70 rows=20 width=8)
              Recheck Cond: (tag = $1)
              ->  Bitmap Index Scan on gc_t_tag  (cost=0.00..4.45 rows=20 width=0)
                    Index Cond: (tag = $1)
        ->  Index Scan using gc_u_pkey on gc_u u  (cost=0.42..8.44 rows=1 width=20)
              Index Cond: (id = t.id)
```

A nested loop, because twenty rows on the outer side is few enough that twenty index lookups into the other table beat reading it. For twenty rows that is the right plan and it costs 246 against 8948.

Both of those are reasonable. The problem is which one gets used.

```console runnable
$ psql -tAq -c 'prepare j (int) as select count(u.extra) from gc_t t join gc_u u on u.id = t.id where t.tag = $1' -c 'execute j (1)' -c 'execute j (1)' -c 'execute j (1)' -c 'execute j (1)' -c 'execute j (1)' -c 'explain (analyze, buffers, timing off, summary off) execute j (1)' | sed '/^Planning/,$d'
100000
100000
100000
100000
100000
Aggregate  (cost=246.50..246.51 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=401556
  ->  Nested Loop  (cost=4.87..246.45 rows=20 width=12) (actual rows=100000.00 loops=1)
        Buffers: shared hit=401556
        ->  Bitmap Heap Scan on gc_t t  (cost=4.45..77.70 rows=20 width=8) (actual rows=100000.00 loops=1)
              Recheck Cond: (tag = $1)
              Heap Blocks: exact=1470
              Buffers: shared hit=1556
              ->  Bitmap Index Scan on gc_t_tag  (cost=0.00..4.45 rows=20 width=0) (actual rows=100000.00 loops=1)
                    Index Cond: (tag = $1)
                    Index Searches: 1
                    Buffers: shared hit=86
        ->  Index Scan using gc_u_pkey on gc_u u  (cost=0.42..8.44 rows=1 width=20) (actual rows=1.00 loops=100000)
              Index Cond: (id = t.id)
              Index Searches: 100000
              Buffers: shared hit=400000
```

The generic plan won the comparison, and then it was executed with the value that produces a hundred thousand rows. The loop count says it all: the inner index scan ran a hundred thousand times instead of twenty, and the plan touched 401556 buffers.

The custom plan for the same value touches 2830, which is the next section. A model cost of 246 against 8948 and a hundred and forty times the actual work. This is the classic prepared-statement incident, and the reason a query that was fast for weeks goes slow after a deploy that changed nothing: a connection was reused, the sixth execution happened, and the statement went generic.

## The same statement, the other value

Nothing about the statement decides this. The values you actually execute it with do.

```console runnable
$ psql -tAq -c 'prepare j (int) as select count(u.extra) from gc_t t join gc_u u on u.id = t.id where t.tag = $1' -c 'execute j (7)' -c 'execute j (7)' -c 'execute j (7)' -c 'execute j (7)' -c 'execute j (7)' -c 'explain execute j (7)' -c "select 'generic ' || generic_plans || ', custom ' || custom_plans from pg_prepared_statements"
10
10
10
10
10
Aggregate  (cost=126.43..126.44 rows=1 width=8)
  ->  Nested Loop  (cost=0.71..126.40 rows=10 width=12)
        ->  Index Scan using gc_t_tag on gc_t t  (cost=0.29..42.03 rows=10 width=8)
              Index Cond: (tag = 7)
        ->  Index Scan using gc_u_pkey on gc_u u  (cost=0.42..8.44 rows=1 width=20)
              Index Cond: (id = t.id)
generic 0, custom 6
```

Six executions with the rare value and not one generic plan. The generic plan costs 246 and the custom plans cost 126 each, so the generic plan loses the comparison every time and the server keeps planning. The mechanism protected itself, on the same statement that failed above.

That is worth stating plainly. A prepared statement is not a risk because it is prepared. It becomes one when the values you use are far enough from the column average that the plan for the average is the wrong shape, and only in the direction where the average looks cheaper.

## Forcing a custom plan

The fix for the plan above is one setting.

```console runnable
$ psql -tAq -c 'prepare j (int) as select count(u.extra) from gc_t t join gc_u u on u.id = t.id where t.tag = $1' -c 'execute j (1)' -c 'execute j (1)' -c 'execute j (1)' -c 'execute j (1)' -c 'execute j (1)' -c 'set plan_cache_mode = force_custom_plan' -c 'explain (analyze, buffers, timing off, summary off) execute j (1)' | sed '/^Planning/,$d'
100000
100000
100000
100000
100000
Aggregate  (cost=9198.31..9198.32 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=2830
  ->  Hash Join  (cost=5149.30..8948.31 rows=100000 width=12) (actual rows=100000.00 loops=1)
        Hash Cond: (u.id = t.id)
        Buffers: shared hit=2830
        ->  Seq Scan on gc_u u  (cost=0.00..3274.00 rows=200000 width=20) (actual rows=200000.00 loops=1)
              Buffers: shared hit=1274
        ->  Hash  (cost=3899.30..3899.30 rows=100000 width=8) (actual rows=100000.00 loops=1)
              Buckets: 131072  Batches: 1  Memory Usage: 4931kB
              Buffers: shared hit=1556
              ->  Bitmap Heap Scan on gc_t t  (cost=1179.30..3899.30 rows=100000 width=8) (actual rows=100000.00 loops=1)
                    Recheck Cond: (tag = 1)
                    Heap Blocks: exact=1470
                    Buffers: shared hit=1556
                    ->  Bitmap Index Scan on gc_t_tag  (cost=0.00..1154.30 rows=100000 width=0) (actual rows=100000.00 loops=1)
                          Index Cond: (tag = 1)
                          Index Searches: 1
                          Buffers: shared hit=86
```

The hash join is back, the condition says tag = 1 again, and the buffer count is 2830 instead of 401556. The statement is still prepared and the parse work is still saved; only the planning is paid for again.

This is the setting to reach for when a prepared statement in an application has gone generic on a skewed column and you cannot change the application. Set it on the connection, or on the role, or on the database, and the planner behaves as if every execution were the first.

## Forcing a generic plan

The other direction exists too, and it works from the first execution rather than the sixth.

```console runnable
$ psql -tAq -c 'set plan_cache_mode = force_generic_plan' -c 'prepare p (int) as select count(*) from gc_t where tag = $1' -c 'explain execute p (7)' -c "select 'generic ' || generic_plans || ', custom ' || custom_plans from pg_prepared_statements"
Aggregate  (cost=4.70..4.71 rows=1 width=8)
  ->  Index Only Scan using gc_t_tag on gc_t  (cost=0.29..4.65 rows=20 width=0)
        Index Cond: (tag = $1)
generic 1, custom 0
```

One generic plan and zero custom ones, before any custom plan was ever built. This is for the opposite problem: a statement executed thousands of times a second on a column with no skew, where planning it five times is five times more planning than necessary and the generic plan is exactly as good.

It is also how you find out quickly whether a generic plan is what hurt you, without executing anything six times.

## A statement with no parameters

A statement with nothing to substitute has only one plan to make.

```console runnable
$ psql -tAq -c 'prepare np as select count(*) from gc_t where tag = 7' -c 'execute np' -c "select 'generic ' || generic_plans || ', custom ' || custom_plans from pg_prepared_statements"
10
generic 1, custom 0
```

Generic on the first execution, because there is no value to specialise for. The same is true of a prepared statement whose parameters do not appear in any condition that affects plan choice.

## When it does not matter at all

The whole mechanism is invisible on a column whose values are evenly spread.

```console runnable
$ psql -tAq -c 'prepare pa (int) as select count(*) from gc_t where amount = $1' -c 'explain execute pa (42)' -c 'execute pa (42)' -c 'execute pa (42)' -c 'execute pa (42)' -c 'execute pa (42)' -c 'explain execute pa (42)' -c "select 'generic ' || generic_plans || ', custom ' || custom_plans from pg_prepared_statements"
Aggregate  (cost=3970.50..3970.51 rows=1 width=8)
  ->  Seq Scan on gc_t  (cost=0.00..3970.00 rows=200 width=0)
        Filter: (amount = 42)
200
200
200
200
Aggregate  (cost=3970.50..3970.51 rows=1 width=8)
  ->  Seq Scan on gc_t  (cost=0.00..3970.00 rows=200 width=0)
        Filter: (amount = $1)
generic 1, custom 5
```

A thousand distinct values over two hundred thousand rows, so every value matches about two hundred rows, and the average is the right answer for all of them. The plan went generic at the sixth execution and nothing changed but the printed condition. This is the common case, which is why the default is to allow it.

## When the plan is thrown away

A cached plan is not kept forever. Anything that changes what the plan depends on discards it, and the next execution plans again.

```console runnable
$ psql -tAq -c 'prepare p (int) as select count(*) from gc_t where tag = $1' -c 'execute p (1)' -c 'execute p (1)' -c 'execute p (1)' -c 'execute p (1)' -c 'execute p (1)' -c 'execute p (1)' -c "select 'before: generic ' || generic_plans || ', custom ' || custom_plans from pg_prepared_statements" -c 'set default_statistics_target = 10000' -c 'analyze gc_t' -c 'execute p (1)' -c "select 'after: generic ' || generic_plans || ', custom ' || custom_plans from pg_prepared_statements"
100000
100000
100000
100000
100000
100000
before: generic 1, custom 5
100000
after: generic 2, custom 5
```

Six executions, then ANALYZE on the table, then one more execution. The generic counter went from one to two. The statement did not go back to custom plans; it rebuilt the generic plan with the new statistics and carried on. The same thing happens when an index is created or dropped, when a column is added, and when a function the query calls is replaced.

So a generic plan does follow the statistics. What it does not follow is the parameter value, which is the thing that was wrong in the join above.

## MySQL

MySQL has PREPARE and EXECUTE with the same shape, a question mark for each parameter and user variables for the values.

```console runnable
$ mysql learner -N -B -e "drop table if exists gc_m; create table gc_m (id int primary key, tag int not null, amount int not null, note varchar(40) not null, key gc_m_tag (tag)) engine = innodb; set session cte_max_recursion_depth = 200000; insert into gc_m (id, tag, amount, note) with recursive s (g) as (select 1 union all select g + 1 from s where g < 200000) select g, case when g % 2 = 1 then 1 else 2 + (g % 9973) end, (g % 1000) + 1, concat('row ', g) from s; analyze table gc_m; select concat('rows ', count(*), ', distinct tags ', count(distinct tag), ', tag 1 has ', sum(tag = 1), ', tag 7 has ', sum(tag = 7)) from gc_m"
learner.gc_m	analyze	status	OK
rows 200000, distinct tags 9974, tag 1 has 100000, tag 7 has 10
```

```console runnable
$ mysql learner -N -B -e "prepare s from 'select sum(amount) from gc_m where tag = ?'; set @a = 7; set @b = 1; execute s using @a; execute s using @b; show session status like 'Prepared_stmt_count'"
7360
50100000
Prepared_stmt_count	1
```

Two values, two correct answers, and a counter of how many statements this session has prepared.

What MySQL does not give you is any view of which plan was used. The handler counters show the work, and they do follow the value.

```console runnable
$ mysql learner -N -B -e "prepare s from 'select sum(amount) from gc_m where tag = ?'; set @a = 7; set @b = 1; flush status; execute s using @a; show session status where variable_name in ('Handler_read_key', 'Handler_read_next', 'Handler_read_rnd_next'); flush status; execute s using @b; show session status where variable_name in ('Handler_read_key', 'Handler_read_next', 'Handler_read_rnd_next')"
7360
Handler_read_key	1
Handler_read_next	10
Handler_read_rnd_next	0
50100000
Handler_read_key	1
Handler_read_next	100000
Handler_read_rnd_next	0
```

One index lookup and ten rows read for the rare value, one index lookup and a hundred thousand rows read for the common one, which is just the data. There is no equivalent of the generic and custom counters and no setting like plan_cache_mode.

There is also no way to explain a prepared statement.

```console runnable
$ mysql learner -N -B -e "prepare s from 'select sum(amount) from gc_m where tag = ?'; explain execute s"
ERROR 1146 (42S02) at line 1: Table 'learner.execute' doesn't exist
```

EXPLAIN takes a statement or a table name, so EXECUTE is read as a table that does not exist. To see the plan of a prepared statement in MySQL you explain the same text with literal values and accept that it is not quite the same question.

One limit is worth knowing because it is a server-wide ceiling rather than a per-session one.

```console runnable
$ mysql learner -N -B -e "show variables like 'max_prepared_stmt_count'; prepare s from 'select 1'; show session status like 'Prepared_stmt_count'; deallocate prepare s; show session status like 'Prepared_stmt_count'"
max_prepared_stmt_count	16382
Prepared_stmt_count	1
Prepared_stmt_count	0
```

Sixteen thousand prepared statements across all connections, which is a real limit for an application that prepares a statement per query and never deallocates. DEALLOCATE PREPARE is how the count comes down.

## SQLite

SQLite is the pure version of a generic plan. A statement is prepared, the parameters are bound afterwards, and the plan is made at prepare time with no values at all.

```console runnable
$ sqlite3 gc.db "drop table if exists gc_s" "create table gc_s (id integer primary key, tag int not null, amount int not null, note text not null)" "insert into gc_s (id, tag, amount, note) with recursive s (g) as (select 1 union all select g + 1 from s where g < 200000) select g, case when g % 2 = 1 then 1 else 2 + (g % 9973) end, (g % 1000) + 1, 'row ' || g from s" "create index gc_s_tag on gc_s (tag)" "analyze" "select 'rows ' || count(*) || ', distinct tags ' || count(distinct tag) from gc_s" "select tbl || ' | ' || idx || ' | ' || stat from sqlite_stat1 where idx is not null"
rows 200000, distinct tags 9974
gc_s | gc_s_tag | 200000 21
```

One statistics row, and the number in it is 21, which is the average rows per tag. SQLite has no per-value frequencies at all, so the average is the only answer it has, whether the value is bound or written out.

```console runnable
$ sqlite3 gc.db ".parameter set @v 7" "explain query plan select sum(amount) from gc_s where tag = @v" ".parameter set @v 1" "explain query plan select sum(amount) from gc_s where tag = @v" "explain query plan select sum(amount) from gc_s where tag = 1" "select 'with 7 it returns ' || (select sum(amount) from gc_s where tag = 7) || ' and with 1 it returns ' || (select sum(amount) from gc_s where tag = 1)"
QUERY PLAN
`--SEARCH gc_s USING INDEX gc_s_tag (tag=?)
QUERY PLAN
`--SEARCH gc_s USING INDEX gc_s_tag (tag=?)
QUERY PLAN
`--SEARCH gc_s USING INDEX gc_s_tag (tag=?)
with 7 it returns 7360 and with 1 it returns 50100000
```

Three plans, all identical, two with a bound parameter and one with a literal. Even the literal plan prints a question mark, because SQLite does not make a different plan for a different value. The results differ by a factor of seven thousand and the plan does not move.

That is not a weakness here: the plan is a search on the index either way, which is right for both values. It becomes one in the join case, where SQLite would choose a loop order for the average and have no way to reconsider.

## What to take from this

A prepared statement is planned with the values the first five times and then, if the generic plan is no more expensive than those were on average plus a quarter of a cost unit, once without them.

A custom plan prints the value in its conditions. A generic plan prints $1. That is how you tell which one you are looking at.

The generic plan's row estimate is the column average, which for an equality is the row count divided by the number of distinct values.

EXPLAIN with the generic plan option shows you that plan without preparing anything, and it will not run.

The two counters in the prepared statements view say which kind a live statement is using.

The failure is a parameter value far from the average on a column feeding a join, where the plan for the average is a nested loop and the value produces a hundred thousand rows. A model cost of 246 against 8948, and a hundred and forty times the buffers.

The same statement executed with values near the average never switches, because the generic plan loses the comparison. The values decide, not the statement.

force_custom_plan plans every execution with its values, which is the fix for a skewed column. force_generic_plan plans once from the first execution, which is the fix for a statement executed constantly on an even column.

A statement with no parameters is generic immediately, and a cached plan is discarded and rebuilt when the statistics or the schema change.

MySQL has PREPARE and EXECUTE, a count of prepared statements and a server-wide ceiling on them, no view of which plan was used and no setting to choose. SQLite plans once with the parameters unknown and keeps one average per index, so its plan never depends on a value.

```quiz
id: gc-q1
question: You are looking at the plan of an EXECUTE. How do you tell a generic plan from a custom one?
options:
  - text: A generic plan prints $1 in its conditions where a custom plan prints the value
    correct: true
  - text: A generic plan has no costs
    why: Both have costs. The generic plan's costs come from the column average rather than from the value.
  - text: A generic plan says Generic at the top
    why: There is no such annotation. The condition is the tell.
  - text: A generic plan always has fewer nodes
    why: It can have more or fewer. It is a different plan, not a simpler one.
explain: The parameter is what differs, so the condition is where you see it. The counters in the prepared statements view are the other way to tell.
```

```quiz
id: gc-q2
question: How many executions of a prepared statement are planned with their values before the server can switch?
options:
  - text: Five
    correct: true
  - text: One
    why: One would make the whole mechanism pointless. The first five are always custom.
  - text: Ten
    why: Five is the number in the source and the number the counters show.
  - text: It depends on the setting
    why: The setting can switch the mechanism off in either direction, but it does not change the count.
explain: The first five plannings are custom whatever their costs. The comparison starts at the sixth.
```

```quiz
id: gc-q3
question: At the sixth planning, what does the server compare?
options:
  - text: The generic plan's cost against the average of the five custom plan costs, plus a small allowance
    correct: true
  - text: The generic plan's cost against the cheapest custom plan
    why: It is the average, which is why one unusual execution out of five does not decide it.
  - text: The time the five executions took
    why: No execution time enters the decision. It is entirely a comparison of estimated costs.
  - text: The row estimates of the two plans
    why: Row estimates feed the costs, but the comparison itself is on cost.
explain: Estimated costs only. The allowance is a thousand times the per-operator cost, which is a quarter of a cost unit at the defaults, and it exists because the generic plan also saves the planning work.
```

```quiz
id: gc-q4
question: A column has 200000 rows and 10000 distinct values. What will a generic plan estimate for an equality on it?
options:
  - text: 20 rows, whatever the value turns out to be
    correct: true
  - text: The real number of rows for the commonest value
    why: That would need the value, which is exactly what a generic plan does not have.
  - text: 1 row, as a safe floor
    why: The one-row floor is for a value the planner knows is absent, which is a custom plan case.
  - text: 200000 rows, because it cannot tell
    why: It can tell quite a lot. The average is a reasonable guess, just not a per-value one.
explain: Rows divided by distinct values. That is the whole of a generic plan's equality estimate, and it is right for an even column and wrong for a skewed one.
```

```quiz
id: gc-q5
question: A prepared join was fast for weeks and is now slow, with no deploy and no schema change. What is the first thing to check?
options:
  - text: Whether the statement has gone generic and the parameter values are far from the column average
    correct: true
  - text: Whether the table needs vacuuming
    why: Worth checking in general, but it does not explain a change with no change.
  - text: Whether the index was dropped
    why: That would show in the plan immediately and is easy to rule out.
  - text: Whether the server was restarted
    why: A restart would clear every cached plan, which makes a statement go back to custom plans, not forward to a generic one.
explain: A reused connection reaches the sixth execution and switches. Nothing about the application or the schema changed, which is what makes this one hard to find if you do not know the mechanism.
```

```quiz
id: gc-q6
question: An application prepares a statement on a badly skewed column and you cannot change the application. What do you set?
options:
  - text: plan_cache_mode to force_custom_plan
    correct: true
  - text: plan_cache_mode to force_generic_plan
    why: That is the opposite and would lock in the plan that is hurting you.
  - text: A planner switch for the node type the generic plan chose
    why: That removes the node from every query in the session, and the plan would still be built without the value.
  - text: A higher statistics target on the column
    why: Better statistics make the custom plans better. The generic plan still has no value to look up.
explain: Forcing custom plans pays for planning on every execution and gets the right plan for the values actually used. The parse work is still saved.
```

```quiz
id: gc-q7
question: What does force_generic_plan do, and when would you want it?
options:
  - text: Plans once from the first execution, which suits a statement run constantly on an even column
    correct: true
  - text: Plans once from the sixth execution, skipping the comparison
    why: It skips the five custom plans too. The first execution is already generic.
  - text: Makes every execution print $1 without changing the plan
    why: It changes which plan is built, not only how it prints.
  - text: Forces the planner to ignore the statistics
    why: The generic plan uses the statistics. What it does not use is the parameter value.
explain: It saves the five plannings and the comparison. On a column where the average is the right answer for every value, that is free.
```

```quiz
id: gc-q8
question: You prepare a statement with no parameters and execute it once. What do the counters say?
options:
  - text: One generic plan and no custom ones
    correct: true
  - text: One custom plan
    why: A custom plan is one built with parameter values, and there are none.
  - text: Neither, because the counters only move for parameterised statements
    why: The counters move for every prepared statement.
  - text: One of each
    why: Only one plan was built.
explain: With nothing to substitute there is only one plan to make, so it is generic from the start and never reconsidered.
```

```quiz
id: gc-q9
question: How does SQLite decide between a generic and a custom plan?
options:
  - text: It does not, it only ever plans with the parameters unknown
    correct: true
  - text: The same way, after five executions
    why: That is the PostgreSQL mechanism. SQLite has nothing like it.
  - text: It replans on every bind
    why: Binding a value does not replan. The plan is fixed when the statement is prepared.
  - text: It depends on a pragma
    why: There is no pragma for this. The plan is made at prepare time, always.
explain: A SQLite statement is prepared, then bound, then stepped, and the plan is made at prepare time. Its statistics are one average per index prefix, which is the same information a generic plan uses.
```

```mistakes
- claim: A prepared statement is planned once and reused.
  reality: The first five executions are planned with their values. Only from the sixth can the server keep one plan, and only if the model says it is no worse.
- claim: A generic plan is a worse plan.
  reality: It is a plan made with less information. On an evenly spread column it is identical to the custom plans and saves all the planning.
- claim: The switch to a generic plan is about how long the executions took.
  reality: No timing enters the decision. It compares the generic plan's estimated cost against the average estimated cost of the five custom plans.
- claim: If the generic plan is more expensive it will not be chosen.
  reality: It can be more expensive by up to a thousand times the per-operator cost, which is a quarter of a unit at the defaults, because it also saves the planning.
- claim: A better statistics target fixes a bad generic plan.
  reality: It makes the custom plans and the average better. The generic plan still has no parameter value to look up, so the shape it picks for the average does not change.
- claim: EXPLAIN with the generic plan option can be combined with ANALYZE.
  reality: It cannot. A plan with unknown parameters cannot run, so to measure one you prepare the statement, let it go generic, and explain the EXECUTE.
- claim: A cached plan is stale after an ANALYZE.
  reality: Changing the statistics discards the cached plan, and the next execution rebuilds it. The generic counter goes up by one and the statement stays generic.
- claim: Setting plan_cache_mode in the configuration file is a reasonable fix.
  reality: Like the planner switches, it applies to every statement on the server. Set it on the connection, the role or the database that has the problem.
- claim: MySQL has the same generic and custom plan distinction.
  reality: It has PREPARE and EXECUTE and a count of prepared statements, no view of which plan ran and no setting to choose one. You cannot even explain a prepared statement.
- claim: SQLite makes a new plan when you bind a different value.
  reality: The plan is made when the statement is prepared, before any value exists. It is rebuilt only when the schema changes.
```

## Practice

```task
id: gc-the-sixth-plan
title: The sixth plan
folder: /home/learner/lab/gc-lab/one
goal: |
  Watch a prepared statement change its plan.

  Create a table xg_a with 200000 rows and four columns, an id column holding the row number as the primary key, a tag column holding 1 when the row number is odd and otherwise 2 plus the row number modulo 9973, an amount column holding the row number modulo 1000 plus one, and a note column holding the word row and the row number. Set parallel_workers to 0, switch autovacuum off on the table, index the tag column, collect statistics with a target of 10000, and prewarm the table and the index.

  In one session, prepare a statement named pa taking an integer that counts the rows whose tag equals the parameter, and run explain on an execution with the value 7. Write the index condition from that plan, with the words Index Cond and the leading spaces stripped, to cond-first.txt.

  In a second session, prepare the same statement, execute it five times with the value 7, then run explain on a sixth execution with the same value. Write that plan's index condition to cond-sixth.txt, its row estimate to rows-sixth.txt, and the two plan counters from the prepared statements view to counters.txt in the form generic N, custom N.
setup: |
  rm -f cond-first.txt cond-sixth.txt rows-sixth.txt counters.txt
hints:
  - A psql invocation is one session, so every statement of a session has to be a -c argument of the same command.
  - The row estimate is the rows field of the scan line, not of the aggregate above it.
checks:
  - name: the first plan was planned with the value
    run: cd /home/learner/lab/gc-lab/one && test -s cond-first.txt && cat cond-first.txt
    expect: |
      (tag = 7)
  - name: and the sixth was not
    run: cd /home/learner/lab/gc-lab/one && test -s cond-sixth.txt && cat cond-sixth.txt
    expect: |
      (tag = $1)
  - name: the generic estimate is the average
    run: cd /home/learner/lab/gc-lab/one && test -s rows-sixth.txt && cat rows-sixth.txt
    expect: |
      20
  - name: one generic plan and five custom ones
    run: cd /home/learner/lab/gc-lab/one && test -s counters.txt && cat counters.txt
    expect: |
      generic 1, custom 5
solution: |
  cd /home/learner/lab/gc-lab/one
  rm -f cond-first.txt cond-sixth.txt rows-sixth.txt counters.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xg_a" -c "create table xg_a (id bigint primary key, tag int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xg_a select g, case when g % 2 = 1 then 1 else 2 + (g % 9973) end, (g % 1000) + 1, 'row ' || g from generate_series(1, 200000) g" -c "create index xg_a_tag on xg_a (tag)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xg_a" -c "select pg_prewarm('xg_a'), pg_prewarm('xg_a_tag')" > /dev/null
  psql -tAq -c 'prepare pa (int) as select count(*) from xg_a where tag = $1' -c 'explain execute pa (7)' > first.txt
  psql -tAq -c 'prepare pa (int) as select count(*) from xg_a where tag = $1' -c 'execute pa (7)' -c 'execute pa (7)' -c 'execute pa (7)' -c 'execute pa (7)' -c 'execute pa (7)' -c 'explain execute pa (7)' -c "select 'generic ' || generic_plans || ', custom ' || custom_plans from pg_prepared_statements" > sixth.txt
  sed -n 's/^ *Index Cond: //p' first.txt > cond-first.txt
  grep "Index Cond" sixth.txt | sed 's/^ *Index Cond: //' > cond-sixth.txt
  grep "Index Only Scan" sixth.txt | sed -E 's/.*rows=([0-9]+).*/\1/' > rows-sixth.txt
  grep "^generic" sixth.txt > counters.txt
```

```task
id: gc-the-two-plans
title: The two plans
folder: /home/learner/lab/gc-lab/two
goal: |
  Put the custom and the generic plan for a join side by side.

  Create a table xg_b with 200000 rows and four columns, an id column holding the row number as the primary key, a tag column holding 1 when the row number is odd and otherwise 2 plus the row number modulo 9973, an amount column holding the row number modulo 1000 plus one, and a note column holding the word row and the row number. Index the tag column. Create a second table xg_c with 200000 rows, an id column holding the row number as the primary key and an extra column holding the word extra and the row number. Set parallel_workers to 0 and switch autovacuum off on both, collect statistics with a target of 10000, and prewarm both tables and both indexes.

  Prepare a statement named jb taking an integer that counts the extra column over the two tables joined on their id columns, where the tag of the first equals the parameter, and run explain on an execution with the value 1. Write the join node's name, without the cost that follows it, to node-custom.txt and its total cost to cost-custom.txt.

  Then run explain with the generic plan option on the same query text, written with $1 in place of the parameter, and write that join node's name to node-generic.txt and its total cost to cost-generic.txt.
setup: |
  rm -f node-custom.txt cost-custom.txt node-generic.txt cost-generic.txt
hints:
  - The join node is the second line of each plan, under the aggregate.
  - A total cost is the second number of the cost field.
checks:
  - name: the plan made with the value
    run: cd /home/learner/lab/gc-lab/two && test -s node-custom.txt && cat node-custom.txt
    expect: |
      Hash Join
  - name: and what it costs
    run: cd /home/learner/lab/gc-lab/two && test -s cost-custom.txt && cat cost-custom.txt
    expect: |
      8948.31
  - name: the plan made without it
    run: cd /home/learner/lab/gc-lab/two && test -s node-generic.txt && cat node-generic.txt
    expect: |
      Nested Loop
  - name: and what that costs
    run: cd /home/learner/lab/gc-lab/two && test -s cost-generic.txt && cat cost-generic.txt
    expect: |
      246.45
solution: |
  cd /home/learner/lab/gc-lab/two
  rm -f node-custom.txt cost-custom.txt node-generic.txt cost-generic.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xg_b" -c "drop table if exists xg_c" -c "create table xg_b (id bigint primary key, tag int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xg_b select g, case when g % 2 = 1 then 1 else 2 + (g % 9973) end, (g % 1000) + 1, 'row ' || g from generate_series(1, 200000) g" -c "create index xg_b_tag on xg_b (tag)" -c "create table xg_c (id bigint primary key, extra text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xg_c select g, 'extra ' || g from generate_series(1, 200000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xg_b" -c "vacuum (analyze) xg_c" -c "select pg_prewarm('xg_b'), pg_prewarm('xg_b_tag'), pg_prewarm('xg_c'), pg_prewarm('xg_c_pkey')" > /dev/null
  psql -tAq -c 'prepare jb (int) as select count(c.extra) from xg_b b join xg_c c on c.id = b.id where b.tag = $1' -c 'explain execute jb (1)' > custom.txt
  psql -tAq -c 'explain (generic_plan) select count(c.extra) from xg_b b join xg_c c on c.id = b.id where b.tag = $1' > generic.txt
  sed -n '2s/^ *-> *//p' custom.txt | sed -E 's/  \(cost.*//' > node-custom.txt
  sed -nE '2s/.*\.\.([0-9.]+) rows.*/\1/p' custom.txt > cost-custom.txt
  sed -n '2s/^ *-> *//p' generic.txt | sed -E 's/  \(cost.*//' > node-generic.txt
  sed -nE '2s/.*\.\.([0-9.]+) rows.*/\1/p' generic.txt > cost-generic.txt
```

```task
id: gc-force-either-kind
title: Force either kind
folder: /home/learner/lab/gc-lab/three
goal: |
  Take the decision away from the planner in both directions.

  Create a table xg_d with 200000 rows and four columns, an id column holding the row number as the primary key, a tag column holding 1 when the row number is odd and otherwise 2 plus the row number modulo 9973, an amount column holding the row number modulo 1000 plus one, and a note column holding the word row and the row number. Set parallel_workers to 0, switch autovacuum off on the table, index the tag column, collect statistics with a target of 10000, and prewarm the table and the index.

  In one session, set plan_cache_mode to force_custom_plan, prepare a statement named pd taking an integer that counts the rows whose tag equals the parameter, execute it five times with the value 1, and run explain on a sixth execution with the same value. Write that plan's index condition, with the words Index Cond and the leading spaces stripped, to cond-custom.txt and the two counters to counters-custom.txt in the form generic N, custom N.

  In a second session, set plan_cache_mode to force_generic_plan, prepare the same statement, and run explain on its first execution with the value 7. Write that plan's index condition to cond-generic.txt and the two counters to counters-generic.txt.
setup: |
  rm -f cond-custom.txt counters-custom.txt cond-generic.txt counters-generic.txt
hints:
  - Forcing custom plans means the sixth execution is planned with its value like the first five.
  - Forcing generic plans means the first execution never gets a custom plan at all.
checks:
  - name: six executions and still the value
    run: cd /home/learner/lab/gc-lab/three && test -s cond-custom.txt && cat cond-custom.txt
    expect: |
      (tag = 1)
  - name: and no generic plan was built
    run: cd /home/learner/lab/gc-lab/three && test -s counters-custom.txt && cat counters-custom.txt
    expect: |
      generic 0, custom 6
  - name: one execution and no value
    run: cd /home/learner/lab/gc-lab/three && test -s cond-generic.txt && cat cond-generic.txt
    expect: |
      (tag = $1)
  - name: and no custom plan was built
    run: cd /home/learner/lab/gc-lab/three && test -s counters-generic.txt && cat counters-generic.txt
    expect: |
      generic 1, custom 0
solution: |
  cd /home/learner/lab/gc-lab/three
  rm -f cond-custom.txt counters-custom.txt cond-generic.txt counters-generic.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xg_d" -c "create table xg_d (id bigint primary key, tag int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xg_d select g, case when g % 2 = 1 then 1 else 2 + (g % 9973) end, (g % 1000) + 1, 'row ' || g from generate_series(1, 200000) g" -c "create index xg_d_tag on xg_d (tag)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xg_d" -c "select pg_prewarm('xg_d'), pg_prewarm('xg_d_tag')" > /dev/null
  psql -tAq -c 'set plan_cache_mode = force_custom_plan' -c 'prepare pd (int) as select count(*) from xg_d where tag = $1' -c 'execute pd (1)' -c 'execute pd (1)' -c 'execute pd (1)' -c 'execute pd (1)' -c 'execute pd (1)' -c 'explain execute pd (1)' -c "select 'generic ' || generic_plans || ', custom ' || custom_plans from pg_prepared_statements" > forced-custom.txt
  psql -tAq -c 'set plan_cache_mode = force_generic_plan' -c 'prepare pd (int) as select count(*) from xg_d where tag = $1' -c 'explain execute pd (7)' -c "select 'generic ' || generic_plans || ', custom ' || custom_plans from pg_prepared_statements" > forced-generic.txt
  grep "Index Cond" forced-custom.txt | sed 's/^ *Index Cond: //' > cond-custom.txt
  grep "^generic" forced-custom.txt > counters-custom.txt
  grep "Index Cond" forced-generic.txt | sed 's/^ *Index Cond: //' > cond-generic.txt
  grep "^generic" forced-generic.txt > counters-generic.txt
```
