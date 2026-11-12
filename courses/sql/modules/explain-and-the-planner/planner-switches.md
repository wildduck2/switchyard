---
id: planner-switches
title: "Planner switches"
summary: "The two dozen settings named enable_something, what turning one off really does to a plan, and how to use them to see the plan the planner nearly chose. Also why a switch in a configuration file is a decision about every query on the server, and what to do instead."
minutes: 45
objectives:
  - List the planner switches and say which two are off by default
  - Explain what the Disabled annotation means and why off is not forbidden
  - Use a switch to read the runner-up plan and its cost
  - Measure what one node type is worth on a query
  - Say why a switch belongs in a session and what to fix instead
  - Explain how MySQL and SQLite do the same thing
sources:
  - title: "PostgreSQL planner method configuration"
    url: https://www.postgresql.org/docs/18/runtime-config-query.html#RUNTIME-CONFIG-QUERY-ENABLE
  - title: "PostgreSQL other planner options"
    url: https://www.postgresql.org/docs/18/runtime-config-query.html#RUNTIME-CONFIG-QUERY-OTHER
resources:
  - kind: reference
    title: "MySQL switchable optimizations"
    url: https://dev.mysql.com/doc/refman/8.4/en/switchable-optimizations.html
  - kind: reference
    title: "SQLite PRAGMA automatic_index"
    url: https://www.sqlite.org/pragma.html#pragma_automatic_index
---

Every lesson in this module so far has used these, so here they are properly. There are two dozen settings whose names begin with enable, one per node type, and turning one off makes the planner avoid that node.

What they are for is reading the plan the planner nearly chose. The cost model already decided; a switch lets you see what it decided against and by how much. Used that way they are the most useful diagnostic in the module.

Used the other way, as a setting in a configuration file, they are a decision about every query on the server made from one query you happened to be looking at. The last part of the lesson is why.

## The table

```console runnable
$ psql -tAq -c "set client_min_messages = warning" -c "drop table if exists ps_t" -c "drop table if exists ps_c" -c "create table ps_t (id bigint generated always as identity primary key, cust int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into ps_t (cust, amount, note) select ((g * 7919) % 500) + 1, (g % 1000) + 1, 'row ' || g from generate_series(1, 200000) g" -c "create index ps_t_cust on ps_t (cust)" -c "create table ps_c (cust int primary key, name text not null) with (autovacuum_enabled = off)" -c "insert into ps_c select g, 'customer ' || g from generate_series(1, 500) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) ps_t" -c "vacuum (analyze) ps_c" -c "select 'prewarmed ' || (pg_prewarm('ps_t') + pg_prewarm('ps_t_cust') + pg_prewarm('ps_c')) || ' pages'"
prewarmed 1643 pages
```

## The switches

```console runnable
$ psql -tAq -c "select name from pg_settings where name like 'enable%' order by name"
enable_async_append
enable_bitmapscan
enable_distinct_reordering
enable_gathermerge
enable_group_by_reordering
enable_hashagg
enable_hashjoin
enable_incremental_sort
enable_indexonlyscan
enable_indexscan
enable_material
enable_memoize
enable_mergejoin
enable_nestloop
enable_parallel_append
enable_parallel_hash
enable_partition_pruning
enable_partitionwise_aggregate
enable_partitionwise_join
enable_presorted_aggregate
enable_self_join_elimination
enable_seqscan
enable_sort
enable_tidscan
```

Twenty-four of them, and the names say what they cover. Most are node types from the earlier lessons in this module, a few cover plan shapes you have not met yet, and two of them are not switches you turn off but features you turn on.

```console runnable
$ psql -tAq -c "select count(*) || ' switches, and the ' || count(*) filter (where setting = 'off') || ' that are off by default are ' || string_agg(name, ' and ') filter (where setting = 'off') from pg_settings where name like 'enable%'"
24 switches, and the 2 that are off by default are enable_partitionwise_aggregate and enable_partitionwise_join
```

Everything is on except the two partitionwise ones, which are off because they cost planning time on partitioned tables and are worth it only when there are enough rows per partition to pay for it. [[large-tables]]

## What off actually means

Here is a query with a condition on a column that has no index, so a sequential scan is the only way to answer it.

```console runnable
$ psql -tAq -c "explain select count(*) from ps_t where note = 'row 42'"
Aggregate  (cost=3970.00..3970.01 rows=1 width=8)
  ->  Seq Scan on ps_t  (cost=0.00..3970.00 rows=1 width=0)
        Filter: (note = 'row 42'::text)
```

```console runnable
$ psql -tAq -c "set enable_seqscan = off" -c "explain select count(*) from ps_t where note = 'row 42'"
Aggregate  (cost=3970.00..3970.01 rows=1 width=8)
  ->  Seq Scan on ps_t  (cost=0.00..3970.00 rows=1 width=0)
        Disabled: true
        Filter: (note = 'row 42'::text)
```

The switch is off and the plan is a sequential scan.

Off does not mean forbidden. It means the planner prefers any plan that does not use this node, and when there is no such plan it uses the node and tells you so with the Disabled line. The cost is unchanged, because the cost is a property of the work, not of your opinion about it.

That line is new-ish. PostgreSQL 17 and later count the disabled nodes in a plan and prefer the plan with fewer of them before comparing costs. Before that the planner added ten billion to a disabled node's cost, which had nearly the same effect and made the cost figures unreadable.

```console runnable
$ psql -tAq -c "set enable_seqscan = off" -c "explain (analyze, timing off, summary off, buffers) select count(*) from ps_t where note = 'row 42'" | sed '/^Planning/,$d'
Aggregate  (cost=3970.00..3970.01 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=1470
  ->  Seq Scan on ps_t  (cost=0.00..3970.00 rows=1 width=0) (actual rows=1.00 loops=1)
        Disabled: true
        Filter: (note = 'row 42'::text)
        Rows Removed by Filter: 199999
        Buffers: shared hit=1470
```

It ran. A sequential scan of every page of the table, one hundred and ninety-nine thousand nine hundred and ninety-nine rows thrown away by the filter, with the switch off the whole time.

So the folk remedy of putting enable_seqscan off in a session to force index use does not force anything. It expresses a preference, and a query with no index to use will scan the table anyway.

```console runnable
$ psql -tAq -c "set enable_sort = off" -c "explain select * from ps_t order by amount limit 10"
Limit  (cost=7791.93..7791.95 rows=10 width=26)
  ->  Sort  (cost=7791.93..8291.93 rows=200000 width=26)
        Disabled: true
        Sort Key: amount
        ->  Seq Scan on ps_t  (cost=0.00..3470.00 rows=200000 width=26)
```

The same for a sort. There is no index on that column, the rows have to be ordered somehow, and the sort stays with a line admitting it was not wanted.

## Reading the runner-up

This is what the switches are for.

```console runnable
$ psql -tAq -c "explain select sum(amount) from ps_t where cust <= 5"
Aggregate  (cost=1601.69..1601.70 rows=1 width=8)
  ->  Bitmap Heap Scan on ps_t  (cost=23.80..1596.69 rows=2000 width=4)
        Recheck Cond: (cust <= 5)
        ->  Bitmap Index Scan on ps_t_cust  (cost=0.00..23.30 rows=2000 width=0)
              Index Cond: (cust <= 5)
```

The bitmap heap scan at one thousand five hundred and ninety-six is the winner. Now turn off one node type at a time and see what else was on the table.

```console runnable
$ for s in enable_bitmapscan enable_indexscan enable_seqscan; do printf '%s off: ' $s; psql -tAq -c "set $s = off" -c "explain select sum(amount) from ps_t where cust <= 5" | sed -n '2s/^ *-> *//p'; done
enable_bitmapscan off: Seq Scan on ps_t  (cost=0.00..3970.00 rows=2000 width=4)
enable_indexscan off: Bitmap Heap Scan on ps_t  (cost=23.80..1596.69 rows=2000 width=4)
enable_seqscan off: Bitmap Heap Scan on ps_t  (cost=23.80..1596.69 rows=2000 width=4)
```

Three things to read there.

Without the bitmap scan the planner falls back to a sequential scan at three thousand nine hundred and seventy, two and a half times the winner. That is the margin, and it is the useful number: this plan choice is not a close call, so the statistics behind it would have to be wrong by a lot before the wrong plan was chosen.

Turning off the index scan changed nothing, because the winning plan does not contain one. A bitmap heap scan is its own node type, and the switch that removes it is enable_bitmapscan.

Turning off the sequential scan also changed nothing, for the same reason. Which is the other half of the folk remedy: to make the planner use a plain index scan you turn off the bitmap scan, and to make it read the whole table in order you turn off both of the others.

## What a node is worth

The other use of a switch is to put a number on one node type.

```console runnable
$ psql -tAq -c "explain select count(*) from ps_t where cust = 7"
Aggregate  (cost=12.29..12.30 rows=1 width=8)
  ->  Index Only Scan using ps_t_cust on ps_t  (cost=0.29..11.29 rows=400 width=0)
        Index Cond: (cust = 7)
```

```console runnable
$ psql -tAq -c "set enable_indexonlyscan = off" -c "explain select count(*) from ps_t where cust = 7"
Aggregate  (cost=906.45..906.46 rows=1 width=8)
  ->  Bitmap Heap Scan on ps_t  (cost=7.39..905.45 rows=400 width=0)
        Recheck Cond: (cust = 7)
        ->  Bitmap Index Scan on ps_t_cust  (cost=0.00..7.29 rows=400 width=0)
              Index Cond: (cust = 7)
```

Twelve against nine hundred and six, seventy-five times, for the same four hundred rows and the same index. That is what the index-only scan is worth on this query, and the switch is how you find out. [[indexes]]

Two more, from the grouping and join lessons.

```console runnable
$ psql -tAq -c "explain select cust, count(*) from ps_t group by cust" -c "set enable_hashagg = off" -c "explain select cust, count(*) from ps_t group by cust"
HashAggregate  (cost=4470.00..4475.00 rows=500 width=12)
  Group Key: cust
  ->  Seq Scan on ps_t  (cost=0.00..3470.00 rows=200000 width=4)
GroupAggregate  (cost=0.29..4681.30 rows=500 width=12)
  Group Key: cust
  ->  Index Only Scan using ps_t_cust on ps_t  (cost=0.29..3676.30 rows=200000 width=4)
```

The hash aggregate wins by five per cent. That is a close call, and a close call is worth knowing about: a change in the statistics or in the memory setting could tip it either way, and both plans are fine.

```console runnable
$ psql -tAq -c "explain select c.name, sum(t.amount) from ps_c c join ps_t t on t.cust = c.cust group by c.name" -c "set enable_hashjoin = off" -c "explain select c.name, sum(t.amount) from ps_c c join ps_t t on t.cust = c.cust group by c.name"
HashAggregate  (cost=5014.70..5019.70 rows=500 width=20)
  Group Key: c.name
  ->  Hash Join  (cost=15.25..4014.70 rows=200000 width=16)
        Hash Cond: (t.cust = c.cust)
        ->  Seq Scan on ps_t t  (cost=0.00..3470.00 rows=200000 width=8)
        ->  Hash  (cost=9.00..9.00 rows=500 width=16)
              ->  Seq Scan on ps_c c  (cost=0.00..9.00 rows=500 width=16)
HashAggregate  (cost=9609.37..9614.37 rows=500 width=20)
  Group Key: c.name
  ->  Nested Loop  (cost=0.28..8609.37 rows=200000 width=16)
        ->  Seq Scan on ps_t t  (cost=0.00..3470.00 rows=200000 width=8)
        ->  Memoize  (cost=0.28..0.30 rows=1 width=16)
              Cache Key: t.cust
              Cache Mode: logical
              ->  Index Scan using ps_c_pkey on ps_c c  (cost=0.27..0.29 rows=1 width=16)
                    Index Cond: (cust = t.cust)
```

The hash join wins by a factor of two and a half, and the runner-up is the nested loop with a memoize node from the join lesson. Not a close call.

## The other settings

A handful of settings that are not named enable change plans the same way.

```console runnable
$ psql -tAq -c "select name || ' = ' || setting from pg_settings where name in ('geqo', 'geqo_threshold', 'join_collapse_limit', 'from_collapse_limit', 'jit', 'constraint_exclusion', 'cursor_tuple_fraction', 'plan_cache_mode') order by name"
constraint_exclusion = partition
cursor_tuple_fraction = 0.1
from_collapse_limit = 8
geqo = on
geqo_threshold = 12
jit = on
join_collapse_limit = 8
plan_cache_mode = auto
```

The two collapse limits are how many tables the planner will flatten into one join problem before it stops trying to reorder them, and the genetic optimizer is what it uses instead once a join has more relations than its threshold. Lowering a collapse limit is the one way in core PostgreSQL to make the planner respect the order you wrote your joins in, which is occasionally what you want on a generated query with twenty tables in it.

The cursor fraction is why a cursor sometimes gets a different plan from the same query run normally: the planner assumes a cursor will fetch a tenth of the rows and favours plans that start producing quickly. The jit setting belongs with the cost constants, and the plan cache mode is the next lesson. [[configuration]]

## Why they belong in a session

A switch is per session, it affects every query in that session, and it is a diagnostic. Two reasons not to make it permanent.

The first is the index-only scan above. That switch turned a twelve into a nine hundred and six on a query that had nothing to do with whatever made you reach for it. In a configuration file it does that to every query on the server, quietly, for as long as nobody notices.

The second is that the reason you want to force a plan is almost always a bad estimate, and a switch does nothing about the estimate. The three previous lessons are the fix: analyze the table, raise a target, create a statistics object, or add the index the planner would have used if it existed. A switch hides the symptom and leaves the cause in place, and when the data grows it will be hiding a different symptom.

PostgreSQL has no hint syntax in core, which is deliberate and much argued about. What it has instead is the switches for diagnosis, statistics for correction, a materialized common table expression when you genuinely need a plan boundary, and the pg_hint_plan extension if your situation calls for hints. [[extensions]]

## MySQL

MySQL puts all of them in one string.

```console runnable
$ mysql learner -N -B --raw -e "select @@optimizer_switch" | tr ',' '\n' | sed -n '1,9p'
index_merge=on
index_merge_union=on
index_merge_sort_union=on
index_merge_intersection=on
engine_condition_pushdown=on
index_condition_pushdown=on
mrr=on
mrr_cost_based=on
block_nested_loop=on
```

```console runnable
$ mysql learner -N -B --raw -e "select @@optimizer_switch" | tr ',' '\n' | grep -c "=off"
4
```

Twenty-seven flags in one setting, four of them off, and it is session-settable exactly like the PostgreSQL switches. Assigning to it is incremental: you set the one flag you care about and the rest keep their values.

```console runnable
$ mysql learner -N -B --raw -e "drop table if exists ps_m; create table ps_m (id int unsigned not null auto_increment primary key, cust int not null, amount int not null, note varchar(40) not null, key ps_m_cust (cust), key ps_m_amount (amount)) engine=innodb; set session cte_max_recursion_depth = 200000; insert into ps_m (cust, amount, note) with recursive s (n) as (select 1 union all select n + 1 from s where n < 200000) select ((n * 7919) % 500) + 1, (n % 1000) + 1, concat('row ', n) from s; analyze table ps_m"
learner.ps_m	analyze	status	OK
```

```console runnable
$ for w in index_merge=on index_merge=off; do printf '%s: ' $w; mysql learner -N -B --raw -e "set session optimizer_switch = '$w'; explain select count(*) from ps_m where cust = 7 and amount = 7" | awk -F'\t' '{print "access type " $5 ", key " $7 ", extra " $12}'; done
index_merge=on: access type index_merge, key ps_m_amount,ps_m_cust, extra Using intersect(ps_m_amount,ps_m_cust); Using where; Using index
index_merge=off: access type ref, key ps_m_amount, extra Using where
```

The index merge is the MySQL answer to combining two indexes, and turning the flag off is the same diagnostic as turning off the bitmap scan: the planner falls back to one index and a filter, and you can see what the combination was buying.

MySQL also has the thing PostgreSQL does not.

```console runnable
$ mysql learner -N -B --raw -e "explain select /*+ NO_INDEX_MERGE(ps_m) */ count(*) from ps_m where cust = 7 and amount = 7" | awk -F'\t' '{print "access type " $5 ", key " $7 ", extra " $12}'
access type ref, key ps_m_amount, extra Using where
```

An optimizer hint, in a comment after the select keyword, naming the table it applies to. It does for one query what the flag does for the session, which is the more precise tool and the reason MySQL users rarely need to change the session setting at all.

## SQLite

SQLite has one planner switch.

```console runnable
$ mkdir -p /home/learner/lab/ps-probe && rm -f /home/learner/lab/ps-probe/ps.db && sqlite3 /home/learner/lab/ps-probe/ps.db "create table t (id integer primary key, cust int not null, amount int not null); with recursive s (n) as (select 1 union all select n + 1 from s where n < 200000) insert into t select n, ((n * 7919) % 500) + 1, (n % 1000) + 1 from s; create index t_cust on t (cust); create table u (cust int not null, label text not null); with recursive s (n) as (select 1 union all select n + 1 from s where n < 500) insert into u select n, 'label ' || n from s; analyze;" && sqlite3 /home/learner/lab/ps-probe/ps.db "pragma automatic_index" && sqlite3 /home/learner/lab/ps-probe/ps.db "explain query plan select count(*) from t cross join u on u.cust = t.cust where t.cust <= 5"
1
QUERY PLAN
|--SEARCH t USING COVERING INDEX t_cust (cust<?)
|--BLOOM FILTER ON u (cust=?)
`--SEARCH u USING AUTOMATIC COVERING INDEX (cust=?)
```

The pragma is on, and the plan says the second table is being searched through an automatic covering index, which is an index SQLite built for this query and will throw away afterwards. It does that when a join would otherwise scan a table once per row of the other one. The bloom filter line above it is a cheap pre-test that skips the lookup for keys the inner table cannot have.

```console runnable
$ sqlite3 /home/learner/lab/ps-probe/ps.db "pragma automatic_index = off; explain query plan select count(*) from t cross join u on u.cust = t.cust where t.cust <= 5"
QUERY PLAN
|--SEARCH t USING COVERING INDEX t_cust (cust<?)
`--SCAN u
```

With the pragma off, the same join scans the table instead, which is what the automatic index was saving.

That is the whole of SQLite's switching, and the per-query levers are the ones from the previous lesson plus one more: the cross join in that query is not about cross products at all, it is how you tell SQLite not to reorder a join.

## What to take from this

There are twenty-four settings named enable, one per node type, all on except the two partitionwise ones.

Off does not mean forbidden. The planner prefers plans without that node, counts the ones it could not avoid, and prints a Disabled line on them. A query with no alternative runs the node anyway.

So turning off the sequential scan does not force an index, and forcing a plain index scan means turning off the bitmap scan, which is a node type of its own.

The switches are for reading the runner-up plan and its cost. The margin between the two is the number you are after, because it says how fragile the choice is.

They also put a price on one node type, which is how you find out that an index-only scan was worth seventy-five times its alternative on a given query.

The non-enable settings that change plans the same way are the collapse limits and the genetic optimizer for join order, the cursor fraction for cursors, and jit.

A switch in a configuration file is a decision about every query on the server. The reason you wanted it is usually a bad estimate, and the fix for that is statistics or an index.

MySQL keeps the same idea in one optimizer_switch string of twenty-seven flags, settable per session and incrementally, and adds per-query optimizer hints, which PostgreSQL has no equivalent of in core.

SQLite has one switch, for the transient index it builds for a join, and otherwise only per-query instructions.

```quiz
id: ps-q1
question: A session has enable_seqscan off and a query has no index it can use. What happens?
options:
  - text: It does a sequential scan and the plan says the node was disabled
    correct: true
  - text: The query fails with an error
    why: A switch never makes a query fail. It only changes which plan is preferred.
  - text: The planner builds a temporary index to avoid the scan
    why: PostgreSQL never builds an index for one query. That is a SQLite behaviour.
  - text: The scan happens but its cost is multiplied by ten billion
    why: That was the old implementation. Since version 17 the node is counted as disabled and its cost is left alone.
explain: Off is a preference, not a prohibition. With no alternative the planner uses the node and marks it Disabled.
```

```quiz
id: ps-q2
question: A plan is a bitmap heap scan and you want to see what a plain index scan would cost. Which switch do you turn off?
options:
  - text: enable_bitmapscan
    correct: true
  - text: enable_indexscan
    why: That removes the plan you are trying to see.
  - text: enable_seqscan
    why: The winning plan is not a sequential scan, so turning it off changes nothing.
  - text: enable_indexonlyscan
    why: That covers the scan that never opens the table, which is a different node again.
explain: You remove the node that won. A bitmap heap scan is its own node type, and the switch named for it is the one that takes it away.
```

```quiz
id: ps-q3
question: What is the useful number you get from turning off the winning node type?
options:
  - text: The margin between the winner and the runner-up, which says how fragile the choice is
    correct: true
  - text: The real time the query would have taken
    why: A cost is not a time. Measuring the time means running both plans.
  - text: The number of rows the planner got wrong
    why: Row estimates come from the statistics and are visible without any switch.
  - text: Whether the index is being used
    why: That is in the plan already, with no switch needed.
explain: Two costs for the same query, the chosen one and the next best. A margin of a few per cent is a close call; a factor of three is not.
```

```quiz
id: ps-q4
question: Which two planner switches are off by default?
options:
  - text: The two partitionwise ones
    correct: true
  - text: enable_seqscan and enable_indexscan
    why: Those are the two you would least want off, and both are on.
  - text: enable_memoize and enable_material
    why: Both are on, and both appear in plans in the join lesson.
  - text: None of them, every switch is on
    why: Twenty-two are on and two are off.
explain: Partitionwise aggregate and partitionwise join cost planning time on partitioned tables and only pay off with enough rows per partition.
```

```quiz
id: ps-q5
question: Why is a planner switch a bad thing to put in postgresql.conf?
options:
  - text: It removes a plan shape from every query on the server, not just the one you were looking at
    correct: true
  - text: The server refuses to start with one set
    why: They are ordinary settings and the server starts happily.
  - text: It makes EXPLAIN output unreadable
    why: It adds one line to the plans that are affected, which is readable enough. The problem is the other queries.
  - text: It only takes effect after a restart
    why: A reload is enough, and that is not the objection.
explain: One query sent you looking; the setting applies to all of them. The index-only scan example is seventy-five times worse on a query that had nothing to do with it.
```

```quiz
id: ps-q6
question: You keep wanting to turn off a switch to get the plan you know is right. What is the actual problem likely to be?
options:
  - text: A bad row estimate, which the switch does not fix
    correct: true
  - text: A planner bug
    why: Possible but very rare. The estimate is the thing to look at first, and the previous lessons show how.
  - text: The cost constants are wrong for your storage
    why: Worth checking, and that is the previous lesson, but a wrong estimate is the more common cause.
  - text: The switch defaults are wrong for your workload
    why: They are on because every node type is the right answer somewhere.
explain: The planner picks the cheapest plan for the numbers it has. When it picks badly, the numbers are usually wrong, and statistics or an index is the fix.
```

```quiz
id: ps-q7
question: What does lowering join_collapse_limit do?
options:
  - text: Stops the planner from flattening and reordering that many joins, so it keeps more of the order you wrote
    correct: true
  - text: Limits how many tables a query may join
    why: It limits reordering, not the join count. A query with more tables still runs.
  - text: Limits how many join methods the planner considers
    why: Those are the enable switches. This one is about join order.
  - text: Switches to the genetic optimizer sooner
    why: That threshold is geqo_threshold, which is a separate setting.
explain: It is the one way in core PostgreSQL to make the planner respect the join order you wrote, which occasionally matters on generated queries with many tables.
```

```quiz
id: ps-q8
question: Where are the MySQL equivalents, and what is the extra thing MySQL has?
options:
  - text: Flags in the optimizer_switch string, plus per-query optimizer hints
    correct: true
  - text: One setting per flag, as in PostgreSQL
    why: They are flags inside a single string setting.
  - text: Rows in mysql.server_cost, changed with a flush
    why: Those are the cost constants from the previous lesson, not the switchable optimizations.
  - text: Nothing comparable, MySQL has only hints
    why: It has both, and the string is session-settable just like the PostgreSQL switches.
explain: The string holds twenty-seven flags and assignment to it is incremental. The hints do the same job for one query, which core PostgreSQL cannot do.
```

```quiz
id: ps-q9
question: A SQLite plan says it is searching a table using an automatic covering index. What is that?
options:
  - text: An index SQLite built for this query and will throw away afterwards
    correct: true
  - text: An index created automatically when the table was created
    why: Those come from a primary key or a unique constraint and have names.
  - text: The covering index you created on that table
    why: A named index appears by name. The word automatic means SQLite made this one itself.
  - text: A sign that ANALYZE has never been run
    why: Unrelated. The automatic index is about the join, not the statistics.
explain: SQLite builds a transient index when a join would otherwise rescan a table once per row of the other, and PRAGMA automatic_index is the switch that controls it.
```

```mistakes
- claim: Turning off enable_seqscan forces the planner to use an index.
  reality: It expresses a preference. With no usable index the plan is still a sequential scan, with a Disabled line on it.
- claim: Turning off enable_indexscan removes every index plan.
  reality: A bitmap heap scan is a different node type with its own switch, and an index-only scan is a third.
- claim: A disabled node's cost is inflated so you can see it was disabled.
  reality: Since PostgreSQL 17 the cost is left alone and the node carries a Disabled line. The inflated cost was the old implementation.
- claim: A switch is a reasonable way to fix a slow query in production.
  reality: It is a diagnostic. In a session it is fine for an afternoon; in a configuration file it changes every query on the server.
- claim: If turning off a switch gives a better plan, the planner was wrong.
  reality: The planner picked the cheapest plan for the numbers it had. Check the estimates before concluding anything about the planner.
- claim: The switches are the only settings that change which plan is chosen.
  reality: The cost constants do, and so do the collapse limits, the genetic optimizer threshold, the cursor fraction and the plan cache mode.
- claim: PostgreSQL has query hints like other databases.
  reality: Not in core. The switches are per session, and per-query hints need the pg_hint_plan extension.
- claim: A switch changes only the query you are investigating.
  reality: It applies to every query in the session, including everything your tooling runs behind you.
- claim: MySQL optimizer_switch has to be set in full.
  reality: Assignment is incremental. You name the flag you want to change and the rest keep their values.
- claim: SQLite has a planner you can configure.
  reality: It has one switch, for the transient index it builds for a join. Everything else is per-query instructions.
```

## Practice

```task
id: ps-what-off-means
title: What off means
folder: /home/learner/lab/ps-lab/one
goal: |
  Show that a switch expresses a preference rather than a prohibition.

  Create a table xp_a with 100000 rows and four columns, an identity primary key, a cust column holding the row number modulo 500 plus one, an amount column holding the row number modulo 1000 plus one, and a note column holding twenty letter x characters. Set parallel_workers to 0, switch autovacuum off on the table, and vacuum analyze it.

  Run explain on a count of the rows where note equals the text nope, once normally and once with enable_seqscan off, keeping both plans.

  From the plan with the switch off, write the scan node's name to node.txt, with no trailing space and no table name, and write the line that says the node was disabled, with its leading spaces stripped, to disabled.txt.

  Then write the scan node's total cost from the normal plan to cost-on.txt and from the plan with the switch off to cost-off.txt.
setup: |
  rm -f node.txt disabled.txt cost-on.txt cost-off.txt
hints:
  - The scan node is the second line of each plan, under the aggregate.
  - A cost is unchanged by a switch, so the two cost files should hold the same number.
checks:
  - name: the scan is still there
    run: cd /home/learner/lab/ps-lab/one && test -s node.txt && cat node.txt
    expect: |
      Seq Scan
  - name: and it says it was disabled
    run: cd /home/learner/lab/ps-lab/one && test -s disabled.txt && cat disabled.txt
    expect: |
      Disabled: true
  - name: the cost with the switch on
    run: cd /home/learner/lab/ps-lab/one && test -s cost-on.txt && cat cost-on.txt
    expect: |
      2084.00
  - name: and the same cost with it off
    run: cd /home/learner/lab/ps-lab/one && test -s cost-off.txt && cat cost-off.txt
    expect: |
      2084.00
solution: |
  cd /home/learner/lab/ps-lab/one
  rm -f node.txt disabled.txt cost-on.txt cost-off.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xp_a" -c "create table xp_a (id bigint generated always as identity primary key, cust int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xp_a (cust, amount, note) select (g % 500) + 1, (g % 1000) + 1, repeat('x', 20) from generate_series(1, 100000) g" -c "vacuum (analyze) xp_a"
  psql -tAq -c "explain select count(*) from xp_a where note = 'nope'" > on.txt
  psql -tAq -c "set enable_seqscan = off" -c "explain select count(*) from xp_a where note = 'nope'" > off.txt
  sed -n '2s/^ *-> *//p' off.txt | sed -E 's/ on .*//' > node.txt
  grep "Disabled" off.txt | sed 's/^ *//' > disabled.txt
  sed -nE '2s/.*\.\.([0-9.]+) rows.*/\1/p' on.txt > cost-on.txt
  sed -nE '2s/.*\.\.([0-9.]+) rows.*/\1/p' off.txt > cost-off.txt
```

```task
id: ps-the-runner-up
title: The runner-up
folder: /home/learner/lab/ps-lab/two
goal: |
  Use a switch to read the plan the planner decided against.

  Create a table xp_b with 200000 rows and four columns, an identity primary key, a cust column holding the row number times 7919 modulo 500 plus one so that the values are scattered, an amount column holding the row number modulo 1000 plus one, and a note column holding twenty letter x characters. Set parallel_workers to 0, switch autovacuum off on the table, index the cust column, collect statistics with a target of 10000, and prewarm the table and the index.

  Run explain on a sum of amount over the rows where cust is 5 or less. Write the scan node's name, without the table or index name, to node-default.txt and its total cost to cost-default.txt.

  Then run the same query with the switch for that node type turned off, and write the new scan node's name to node-runner-up.txt and its total cost to cost-runner-up.txt.
setup: |
  rm -f node-default.txt cost-default.txt node-runner-up.txt cost-runner-up.txt
hints:
  - The winning node is a bitmap heap scan, and the switch for it is named after the node.
  - Strip the arrow from the front of the line and everything from the word on or using to the end.
checks:
  - name: the plan that won
    run: cd /home/learner/lab/ps-lab/two && test -s node-default.txt && cat node-default.txt
    expect: |
      Bitmap Heap Scan
  - name: and its cost
    run: cd /home/learner/lab/ps-lab/two && test -s cost-default.txt && cat cost-default.txt
    expect: |
      1801.63
  - name: the plan it beat
    run: cd /home/learner/lab/ps-lab/two && test -s node-runner-up.txt && cat node-runner-up.txt
    expect: |
      Seq Scan
  - name: and what it would have cost
    run: cd /home/learner/lab/ps-lab/two && test -s cost-runner-up.txt && cat cost-runner-up.txt
    expect: |
      4167.00
solution: |
  cd /home/learner/lab/ps-lab/two
  rm -f node-default.txt cost-default.txt node-runner-up.txt cost-runner-up.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xp_b" -c "create table xp_b (id bigint generated always as identity primary key, cust int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xp_b (cust, amount, note) select ((g * 7919) % 500) + 1, (g % 1000) + 1, repeat('x', 20) from generate_series(1, 200000) g" -c "create index xp_b_cust on xp_b (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xp_b" -c "select pg_prewarm('xp_b') + pg_prewarm('xp_b_cust')"
  psql -tAq -c "explain select sum(amount) from xp_b where cust <= 5" | sed -n '2s/^ *-> *//p' > d.txt
  psql -tAq -c "set enable_bitmapscan = off" -c "explain select sum(amount) from xp_b where cust <= 5" | sed -n '2s/^ *-> *//p' > r.txt
  sed -E 's/ (on|using) .*//' d.txt > node-default.txt
  sed -E 's/ (on|using) .*//' r.txt > node-runner-up.txt
  sed -E 's/.*\.\.([0-9.]+) rows.*/\1/' d.txt > cost-default.txt
  sed -E 's/.*\.\.([0-9.]+) rows.*/\1/' r.txt > cost-runner-up.txt
```

```task
id: ps-what-a-node-is-worth
title: What a node is worth
folder: /home/learner/lab/ps-lab/three
goal: |
  Put a number on one node type.

  Create a table xp_c with 200000 rows and the same four columns as the previous task, with cust scattered the same way and note holding twenty letter x characters. Set parallel_workers to 0, switch autovacuum off on the table, index the cust column, collect statistics with a target of 10000, and prewarm the table and the index.

  Run explain on a count of the rows where cust is 7. Write the scan node's name, without the index name, to node-default.txt and its total cost to cost-default.txt.

  Then run the same query with the switch for that node type turned off, and write the new scan node's name to node-without.txt and its total cost to cost-without.txt.
setup: |
  rm -f node-default.txt cost-default.txt node-without.txt cost-without.txt
hints:
  - The count only needs the indexed column, so the winning node never opens the table.
  - The switch is the one named for that scan, and the plan that replaces it goes back to the table.
checks:
  - name: the plan that won
    run: cd /home/learner/lab/ps-lab/three && test -s node-default.txt && cat node-default.txt
    expect: |
      Index Only Scan
  - name: and its cost
    run: cd /home/learner/lab/ps-lab/three && test -s cost-default.txt && cat cost-default.txt
    expect: |
      11.29
  - name: the plan without it
    run: cd /home/learner/lab/ps-lab/three && test -s node-without.txt && cat node-without.txt
    expect: |
      Bitmap Heap Scan
  - name: and what the node was worth
    run: cd /home/learner/lab/ps-lab/three && test -s cost-without.txt && cat cost-without.txt
    expect: |
      946.68
solution: |
  cd /home/learner/lab/ps-lab/three
  rm -f node-default.txt cost-default.txt node-without.txt cost-without.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xp_c" -c "create table xp_c (id bigint generated always as identity primary key, cust int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xp_c (cust, amount, note) select ((g * 7919) % 500) + 1, (g % 1000) + 1, repeat('x', 20) from generate_series(1, 200000) g" -c "create index xp_c_cust on xp_c (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xp_c" -c "select pg_prewarm('xp_c') + pg_prewarm('xp_c_cust')"
  psql -tAq -c "explain select count(*) from xp_c where cust = 7" | sed -n '2s/^ *-> *//p' > d.txt
  psql -tAq -c "set enable_indexonlyscan = off" -c "explain select count(*) from xp_c where cust = 7" | sed -n '2s/^ *-> *//p' > r.txt
  sed -E 's/ (on|using) .*//' d.txt > node-default.txt
  sed -E 's/ (on|using) .*//' r.txt > node-without.txt
  sed -E 's/.*\.\.([0-9.]+) rows.*/\1/' d.txt > cost-default.txt
  sed -E 's/.*\.\.([0-9.]+) rows.*/\1/' r.txt > cost-without.txt
```
