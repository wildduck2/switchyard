---
id: paths-costs-and-plans
title: "Paths, costs and plans"
objective: "Compute a scan's cost from the constants in the catalogue, and say why the cheapest path won."
objectives:
  - "Compute the cost of a sequential scan by hand and match it against EXPLAIN."
  - "Separate the startup cost from the total cost, and say which one a LIMIT cares about."
  - "Use the enable settings to read off what each alternative path would have cost."
  - "Say what the cost constants, the visibility map and a function's declared cost change."
---

The previous two lessons were about the numbers the planner starts with and the orders it searches. This one is about the number it compares.

A plan is chosen by cost, and a cost is a single number with no unit. It is not seconds, not pages, not rows. It is an abstract quantity built out of five or six constants, where a sequential page read is one by definition and everything else is priced relative to that. The planner builds a path for every way of producing the rows a node needs, costs each one, and keeps the cheapest. What EXPLAIN prints is the one that won.

The useful thing about the cost model is that it is small. A sequential scan's cost can be computed with a calculator from two numbers in the catalogue and two settings, and the answer is exactly the number EXPLAIN prints. Doing that once is the difference between reading a plan and guessing at it, because a cost you can reproduce is a cost you can argue with.

[[explain-and-the-planner]] is where the plan shapes are read; this is where their numbers come from.

## The lab

A cluster of our own, autovacuum off, one table with two indexes worth of structure on it.

```console runnable
$ cd /home/learner/lab && rm -rf pc && mkdir -p pc && cd /home/learner/lab/pc && W=/home/learner/lab/pc && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5583" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5583 -q && break; sleep 1; done; Q="psql -w -X -h $W -p 5583 -d postgres"; $Q -tAc "select current_setting('port') as the_port, current_setting('server_version_num') as the_version"
5583|180006
```

```console runnable
$ $Q -q -c "create table t (id int primary key, v int, pad text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into t select i, i % 100, 'row ' || i from generate_series(1, 20000) as i" -c "create index t_v on t (v)" -c "analyze t" && $Q -tAc "select (select count(*) from t) as the_rows, (select reltuples::bigint from pg_class where relname = 't') as reltuples, (select relpages from pg_class where relname = 't') as relpages, (select relpages from pg_class where relname = 't_v') as pages_in_the_index"
20000|20000|127|19
```

Twenty thousand rows in a hundred and twenty seven pages, and an index of nineteen pages on the low cardinality column.

## The constants

Every cost in every plan is a sum of multiples of these.

```console runnable
$ $Q -tAc "select name, setting from pg_settings where name like '%page_cost%' or name like 'cpu%cost%' or name like 'parallel%cost%' order by name"
cpu_index_tuple_cost|0.005
cpu_operator_cost|0.0025
cpu_tuple_cost|0.01
parallel_setup_cost|1000
parallel_tuple_cost|0.1
random_page_cost|4
seq_page_cost|1
```

A sequential page read costs one. A random page read costs four, which is the model's statement that reading a page out of order is four times as expensive as reading the next one, a ratio chosen for spinning disks and left alone since. Processing one row costs a hundredth of a page read, evaluating one operator or function call a four hundredth, and processing one index entry two hundredths.

Those five numbers are the whole model for a single scan. There is no constant for memory, none for network, and none for how busy the machine is.

## A sequential scan by hand

The cost of reading a table front to back is the pages it has, at the sequential page price, plus the rows it has, at the per-row price.

```console runnable
$ $Q -c "explain select * from t" 2>&1 | grep -oE "cost=[0-9.]+\.\.[0-9.]+ rows=[0-9]+ width=[0-9]+"
cost=0.00..327.00 rows=20000 width=17
```

```console runnable
$ $Q -tAc "select (relpages * current_setting('seq_page_cost')::numeric) as the_pages_cost, (reltuples * current_setting('cpu_tuple_cost')::numeric) as the_tuples_cost, (relpages * current_setting('seq_page_cost')::numeric + reltuples * current_setting('cpu_tuple_cost')::numeric) as the_total_by_hand from pg_class where relname = 't'"
127|200|327
```

A hundred and twenty seven pages and two hundred for the rows, which is three hundred and twenty seven, which is the number EXPLAIN printed. Not approximately: exactly. The planner did the same arithmetic from the same two catalogue columns.

Two things are worth noticing about that sum. The page count is the dominant term only for a wide table; here the rows cost more than the pages. And the planner used relpages rather than asking the file how big it is, because ANALYZE had just run, so the two agree.

```console runnable
$ $Q -c "explain select * from t where id = 7" 2>&1 | grep -E "Scan|Cond" | sed -E "s/^ +//"
Index Scan using t_pkey on t  (cost=0.29..8.30 rows=1 width=17)
Index Cond: (id = 7)
```

An index scan's cost is built differently. The 0.29 at the front is the startup cost, which is what it costs to get to the first row, and for an index scan it is the cost of descending the tree. The total of 8.30 is the descent plus one index entry plus one random page read for the row, which is a little over four, plus the per-row and per-operator costs.

```console runnable
$ $Q -tAc "select round((relpages * 1.0 + reltuples * 0.01 + reltuples * current_setting('cpu_operator_cost')::numeric)::numeric, 2) as a_seq_scan_with_one_operator_by_hand from pg_class where relname = 't'"
377.00
```

A condition adds one operator evaluation per row to a sequential scan. Three hundred and seventy seven is a hundred and twenty seven plus two hundred plus fifty, and we will see that number again from the planner itself in a moment.

## Startup cost against total cost

Every path has two costs, and the pair is printed in every node of every plan.

```console runnable
$ $Q -c "explain select * from t order by pad" 2>&1 | grep -E "Sort|Seq Scan" | sed -E "s/^ +//"
Sort  (cost=1755.77..1805.77 rows=20000 width=17)
Sort Key: pad
->  Seq Scan on t  (cost=0.00..327.00 rows=20000 width=17)
```

The sort's startup cost is 1755.77 and its total is 1805.77. The startup cost is high because a sort cannot return its first row until it has read every row there is. The fifty between the two is the cost of emitting the rows once they are in order.

```console runnable
$ $Q -c "explain select * from t order by v" 2>&1 | grep -E "Sort|Scan" | sed -E "s/^ +//"
Index Scan using t_v on t  (cost=0.29..884.21 rows=20000 width=17)
```

The same ordering from an index has a startup cost of 0.29 and a total of 884.21. It is more than twice as expensive in total as the sort, because it reads the table in index order, which means a random page read per row rather than a sequential one. If you want every row, the sort wins.

```console runnable
$ $Q -c "explain select * from t order by v limit 10" 2>&1 | grep -E "Limit|Sort|Scan" | sed -E "s/^ +//"
Limit  (cost=0.29..0.73 rows=10 width=17)
->  Index Scan using t_v on t  (cost=0.29..884.21 rows=20000 width=17)
```

With a LIMIT, the index wins, and the reason is in the pair of numbers rather than in either one. The planner computes the cost of a LIMIT node as the startup cost of its input plus the fraction of the input's run cost that the limit will consume. Ten rows out of twenty thousand is a two thousandth of the run, so the index path costs 0.29 plus almost nothing, and the sort path would cost 1755 before it emitted anything at all.

That is the one piece of the cost model worth internalising. A path that is expensive in total can be the right one when only the first few rows are wanted, and a plan that changes when you add a LIMIT is the planner doing exactly what it should.

## Reading the alternatives

The paths the planner rejected are not printed, but there is a way to ask for them.

```console runnable
$ $Q -tAc "select count(*) as settings_that_switch_a_path_off from pg_settings where name like 'enable%'"
24
```

```console runnable
$ $Q -tAc "select string_agg(name, ' ' order by name) as every_one_of_them from pg_settings where name like 'enable%'" | fold -s -w 78 | sed -E "s/ +$//"
enable_async_append enable_bitmapscan enable_distinct_reordering
enable_gathermerge enable_group_by_reordering enable_hashagg enable_hashjoin
enable_incremental_sort enable_indexonlyscan enable_indexscan enable_material
enable_memoize enable_mergejoin enable_nestloop enable_parallel_append
enable_parallel_hash enable_partition_pruning enable_partitionwise_aggregate
enable_partitionwise_join enable_presorted_aggregate
enable_self_join_elimination enable_seqscan enable_sort enable_tidscan
```

Twenty four settings, each of which switches off one kind of path or one join strategy. They are not for production tuning. They are for exactly this question: what would it have done instead, and what did it think that would cost.

```console runnable
$ PGOPTIONS='-c enable_seqscan=off' $Q -c "explain select * from t" 2>&1 | grep -E "Scan|Disabled" | sed -E "s/^ +//"
Seq Scan on t  (cost=0.00..327.00 rows=20000 width=17)
Disabled: true
```

With sequential scans off, the plan is still a sequential scan, and the new line says why. In this version the planner does not inflate a disabled path's cost any more; it counts disabled nodes and prefers any plan with fewer of them, so a path that is the only option is used and labelled. Disabled: true means the planner had nothing else.

```console runnable
$ PGOPTIONS='-c enable_seqscan=off -c enable_indexscan=off -c enable_bitmapscan=off' $Q -c "explain select * from t where v = 7" 2>&1 | grep -E "Scan|Disabled" | sed -E "s/^ +//"
Bitmap Heap Scan on t  (cost=5.84..140.80 rows=200 width=17)
Disabled: true
->  Bitmap Index Scan on t_v  (cost=0.00..5.79 rows=200 width=0)
```

Three kinds of scan off and the bitmap scan comes back labelled, because with no sequential scan, no index scan and no bitmap scan there is no way to read a table at all.

So the settings can be used one at a time to price the alternatives.

```console runnable
$ $Q -c "explain select * from t where v = 7" 2>&1 | grep -E "Scan|Cond" | sed -E "s/^ +//"
Bitmap Heap Scan on t  (cost=5.84..140.80 rows=200 width=17)
Recheck Cond: (v = 7)
->  Bitmap Index Scan on t_v  (cost=0.00..5.79 rows=200 width=0)
Index Cond: (v = 7)
```

```console runnable
$ for S in enable_seqscan enable_indexscan enable_bitmapscan; do printf '%s ' "with $S off the cheapest left is a"; PGOPTIONS="-c $S=off" $Q -c "explain select * from t where v = 7" 2>&1 | grep -oE "(Seq Scan|Bitmap Heap Scan|Index Scan|Index Only Scan)" | head -1 | tr -d '\n'; PGOPTIONS="-c $S=off" $Q -c "explain select * from t where v = 7" 2>&1 | grep -oE "\.\.[0-9.]+ rows" | head -1 | sed -E "s/\.\.(.*) rows/ at a total cost of \1/"; done
with enable_seqscan off the cheapest left is a Bitmap Heap Scan at a total cost of 140.80
with enable_indexscan off the cheapest left is a Bitmap Heap Scan at a total cost of 140.80
with enable_bitmapscan off the cheapest left is a Seq Scan at a total cost of 377.00
```

A condition matching two hundred rows out of twenty thousand gets a bitmap scan at 140.80. With sequential scans off the answer is the same, which means the bitmap path was already the cheapest. With index scans off the answer is also the same, which tells you the plain index scan was not what we were looking at. And with bitmap scans off the fall back is a sequential scan at 377, the number computed by hand two sections ago.

Three readings, and from them the shape of the decision: for this condition the planner had a sequential scan at 377, a bitmap scan at 140.80, and a plain index scan somewhere above that, and it took the middle one.

## What the constants change

The ratio between a sequential and a random page read is the setting that moves plans most.

```console runnable
$ $Q -c "explain select * from t where id between 1 and 2000" 2>&1 | grep -E "Scan|Cond" | sed -E "s/^ +//"
Index Scan using t_pkey on t  (cost=0.29..80.29 rows=2000 width=17)
Index Cond: ((id >= 1) AND (id <= 2000))
```

```console runnable
$ PGOPTIONS='-c random_page_cost=1.1' $Q -c "explain select * from t where id between 1 and 2000" 2>&1 | grep -E "Scan|Cond" | sed -E "s/^ +//"
Index Scan using t_pkey on t  (cost=0.29..59.99 rows=2000 width=17)
Index Cond: ((id >= 1) AND (id <= 2000))
```

The same statement, with random_page_cost lowered from four to 1.1, which is what you would set on an SSD where a random read really is nearly as cheap as a sequential one. The cost falls from 80.29 to 59.99. The shape did not change here because the index scan was already winning.

```console runnable
$ $Q -c "explain select * from t where v between 1 and 20" 2>&1 | grep -E "Scan|Cond|Recheck" | sed -E "s/^ +//"
Bitmap Heap Scan on t  (cost=57.29..244.29 rows=4000 width=17)
Recheck Cond: ((v >= 1) AND (v <= 20))
->  Bitmap Index Scan on t_v  (cost=0.00..56.29 rows=4000 width=0)
Index Cond: ((v >= 1) AND (v <= 20))
```

```console runnable
$ PGOPTIONS='-c random_page_cost=1.1' $Q -c "explain select * from t where v between 1 and 20" 2>&1 | grep -E "Scan|Cond|Recheck" | sed -E "s/^ +//"
Index Scan using t_v on t  (cost=0.29..224.36 rows=4000 width=17)
Index Cond: ((v >= 1) AND (v <= 20))
```

Here it does change. Four thousand rows out of twenty thousand is enough that the default model prefers a bitmap scan, which reads the index first, sorts the page numbers, and then reads the heap in physical order to avoid random reads. Drop the price of a random read and the plain index scan wins instead, because the thing the bitmap was buying is no longer worth buying.

That is the practical content of random_page_cost. It is not a performance dial. It is the model's statement about your storage, and getting it wrong moves the boundary between index scans and bitmap scans and sequential scans for every query on the system.

## What the visibility map changes

One more input that is not a setting at all.

```console runnable
$ $Q -q -c "vacuum (analyze) t" && $Q -tAc "select relallvisible as pages_the_visibility_map_calls_all_visible, relpages from pg_class where relname = 't'" && $Q -c "explain select v from t where v between 1 and 20" 2>&1 | grep -E "Scan|Cond" | sed -E "s/^ +//"
127|127
Index Only Scan using t_v on t  (cost=0.29..96.29 rows=4000 width=4)
Index Cond: ((v >= 1) AND (v <= 20))
```

A VACUUM, and all hundred and twenty seven pages are now marked all-visible, and the same range query plans as an index only scan. Before the vacuum an index only scan was possible but not cheap, because for any page not known to be all-visible the executor has to visit the heap anyway to check whether the row is visible, and the planner costs that. After the vacuum there is nothing to check, so the scan reads the index and never touches the table, at 96.29 against the bitmap scan's 244.29.

This is why a table that is never vacuumed loses index only scans, and why a plan can improve after a vacuum with no change to the statistics at all. [[mvcc-and-vacuum]] is where the map itself lives.

## Parallel plans

A parallel plan is costed like any other, with two extra constants.

```console runnable
$ $Q -tAc "select name, setting, unit from pg_settings where name in ('parallel_setup_cost', 'parallel_tuple_cost', 'min_parallel_table_scan_size', 'max_parallel_workers_per_gather') order by name"
max_parallel_workers_per_gather|2|
min_parallel_table_scan_size|1024|8kB
parallel_setup_cost|1000|
parallel_tuple_cost|0.1|
```

```console runnable
$ $Q -c "explain select count(*) from t" 2>&1 | grep -E "Aggregate|Gather|Scan" | sed -E "s/^ +//"
Aggregate  (cost=377.00..377.01 rows=1 width=8)
->  Seq Scan on t  (cost=0.00..327.00 rows=20000 width=0)
```

No parallelism here, and the first reason is the size threshold: a table has to be at least eight megabytes before a parallel scan is considered at all, and ours is one.

```console runnable
$ $Q -q -c "alter table t set (parallel_workers = 2)" && PGOPTIONS='-c min_parallel_table_scan_size=0' $Q -c "explain select count(*) from t" 2>&1 | grep -E "Aggregate|Gather|Scan|Workers" | sed -E "s/^ +//"
Aggregate  (cost=377.00..377.01 rows=1 width=8)
->  Seq Scan on t  (cost=0.00..327.00 rows=20000 width=0)
```

Threshold removed and it is still serial, which is the second reason. A parallel plan pays a setup cost of a thousand to start its workers, and the serial plan only costs 377 in total, so the parallel one cannot win.

```console runnable
$ PGOPTIONS='-c min_parallel_table_scan_size=0 -c parallel_setup_cost=0' $Q -c "explain select count(*) from t" 2>&1 | grep -E "Aggregate|Gather|Scan|Workers" | sed -E "s/^ +//"
Finalize Aggregate  (cost=231.38..231.39 rows=1 width=8)
->  Gather  (cost=231.17..231.38 rows=2 width=8)
Workers Planned: 2
->  Partial Aggregate  (cost=231.17..231.18 rows=1 width=8)
->  Parallel Seq Scan on t  (cost=0.00..210.33 rows=8333 width=0)
```

With the setup cost at zero the plan appears, and it is worth reading. Two workers are planned, each scanning a third of the table, each aggregating its share, a Gather node collecting the partial results, and a Finalize Aggregate combining them. The total is 231.38, which is less than 377, so with free workers it would indeed be cheaper.

The thousand is not a mistake. Starting a parallel worker means forking a process, attaching it to shared memory and copying the plan into it, and for a query that would take a few milliseconds that is genuinely the dominant cost. [[parallel-query-and-jit]] is the lesson on the shape of these plans.

## The cost of a function

A function's cost is declared on the function, not inferred from it.

```console runnable
$ $Q -q -c "alter table t set (parallel_workers = 0)" && $Q -q -c "create function slow(int) returns boolean language plpgsql immutable cost 10000 as \$q\$ begin return \$1 > 0; end \$q\$" -c "create function quick(int) returns boolean language plpgsql immutable cost 1 as \$q\$ begin return \$1 > 0; end \$q\$" && $Q -tAc "select proname, procost from pg_proc where proname in ('slow', 'quick') order by proname"
quick|1
slow|10000
```

Two identical functions, one declaring a cost of one and the other ten thousand. The declared number is per call, in units of cpu_operator_cost.

```console runnable
$ $Q -c "explain select * from t where quick(v) and v = 7" 2>&1 | grep -E "Scan|Filter|Cond" | sed -E "s/^ +//"
Bitmap Heap Scan on t  (cost=5.80..141.27 rows=67 width=17)
Recheck Cond: (v = 7)
Filter: quick(v)
->  Bitmap Index Scan on t_v  (cost=0.00..5.79 rows=200 width=0)
Index Cond: (v = 7)
```

```console runnable
$ $Q -c "explain select * from t where slow(v) and v = 7" 2>&1 | grep -E "Scan|Filter|Cond" | sed -E "s/^ +//"
Bitmap Heap Scan on t  (cost=5.80..5140.77 rows=67 width=17)
Recheck Cond: (v = 7)
Filter: slow(v)
->  Bitmap Index Scan on t_v  (cost=0.00..5.79 rows=200 width=0)
Index Cond: (v = 7)
```

The same statement with each. The plan shape is identical, the row estimates are identical, and the total cost goes from 141.27 to 5140.77. The planner cannot know anything about what a function does, so the number you write is the number it uses.

```console runnable
$ $Q -c "explain select * from t where slow(v)" 2>&1 | grep -oE "cost=[0-9.]+\.\.[0-9.]+"
cost=0.00..500327.00
```

```console runnable
$ $Q -c "explain select * from t where quick(v)" 2>&1 | grep -oE "cost=[0-9.]+\.\.[0-9.]+"
cost=0.00..377.00
```

With the condition on its own and no index to help, the difference is five hundred thousand against three hundred and seventy seven, and that is a plan decision waiting to happen: a cheap-looking function that is really expensive gets evaluated on every row of the biggest table in the query, and an expensive-looking one gets pushed as late as the planner can push it. If you write a function that calls out to something slow, declare its cost.

## Sorts and work_mem

Sorting is the one cost that depends on how much memory the sort is allowed.

```console runnable
$ PGOPTIONS='-c work_mem=64kB' $Q -c "explain select * from t order by pad" 2>&1 | grep -oE "Sort|cost=[0-9.]+\.\.[0-9.]+" | tr '\n' ' ' | sed -E "s/ +$//"
Sort cost=2581.77..2631.77 Sort cost=0.00..327.00
```

```console runnable
$ PGOPTIONS='-c work_mem=64MB' $Q -c "explain select * from t order by pad" 2>&1 | grep -oE "Sort|cost=[0-9.]+\.\.[0-9.]+" | tr '\n' ' ' | sed -E "s/ +$//"
Sort cost=1755.77..1805.77 Sort cost=0.00..327.00
```

The same sort, costed twice. With work_mem at sixty four kilobytes the planner expects an external merge sort, which means writing runs to disk and merging them, and the cost is 2581.77. With sixty four megabytes it expects everything to fit in memory and the cost falls to 1755.77. The input scan is the same in both.

```console runnable
$ $Q -c "explain (analyze, timing off, buffers off, costs off) select * from t order by pad" 2>&1 | grep -E "Sort Method|Sort Key" | sed -E "s/^ +//; s/[0-9]+kB/NkB/"
Sort Key: pad
Sort Method: quicksort  Memory: NkB
```

And the executor's own report says which it did. That line is the one to look for when a query is slower than its plan suggests: a plan costed for a quicksort that actually did an external merge sort is a plan whose memory estimate was wrong.

```console runnable
$ $Q -tAc "select count(*) as cost_settings_in_all from pg_settings where name like '%cost%'"
18
```

Eighteen settings with cost in the name, which is the whole model plus the parallel and JIT thresholds. The model is small enough to hold in your head, which is the point of the lesson.

## MySQL

The engine on port 3306 has the same idea with the constants in tables rather than settings.

```console runnable
$ mysql learner -e "select cost_name, cost_value, default_value from mysql.server_cost order by cost_name"
cost_name	cost_value	default_value
disk_temptable_create_cost	NULL	20
disk_temptable_row_cost	NULL	0.5
key_compare_cost	NULL	0.05
memory_temptable_create_cost	NULL	1
memory_temptable_row_cost	NULL	0.1
row_evaluate_cost	NULL	0.1
```

Six server-wide constants, in a real table you can UPDATE. The cost_value column is null for all of them, which means the default in the next column is in force; writing a row there and flushing the cache overrides it.

```console runnable
$ mysql learner -e "select engine_name, device_type, cost_name, cost_value, default_value from mysql.engine_cost order by cost_name"
engine_name	device_type	cost_name	cost_value	default_value
default	0	io_block_read_cost	NULL	1
default	0	memory_block_read_cost	NULL	0.25
```

And two more per engine and storage device, where a block read from memory is priced at a quarter of one from disk. This is the same ratio our random_page_cost expresses, turned the other way round.

```console runnable
$ mysql learner -e "drop table if exists ct" && mysql learner -e "create table ct (id int primary key, v int, pad varchar(40), key (v)) engine = innodb" && mysql learner -e "insert into ct select seq, seq % 100, concat('row ', seq) from (with recursive r (seq) as (select 1 union all select seq + 1 from r where seq < 1000) select seq from r) as g" && mysql learner -e "analyze table ct" | tail -1 && mysql learner -N -e "select concat('rows in ct ', count(*)) from ct"
learner.ct	analyze	status	OK
rows in ct 1000
```

```console runnable
$ mysql learner --raw -e "explain format=json select * from ct where v = 7" | tail -n +2 | tr -d '\n' | sed -E "s/.*\"query_cost\": \"([0-9.]+)\".*/the query cost of a lookup by the index is \1/"
the query cost of a lookup by the index is 3.50
```

```console runnable
$ mysql learner --raw -e "explain format=json select * from ct where pad = 'row 7'" | tail -n +2 | tr -d '\n' | sed -E "s/.*\"query_cost\": \"([0-9.]+)\".*/the query cost of a scan is \1/"
the query cost of a scan is 101.00
```

The cost of the whole statement is in the JSON form of EXPLAIN, as one number: three and a half for a lookup through the index, a hundred and one for a scan of the same table. That is the equivalent of our total cost, and the arithmetic behind it is the constants above applied to the index statistics from the previous lesson.

```console runnable
$ mysql learner --raw -e "explain format=tree select * from ct where pad = 'row 7'" | sed -E "s/cost=[0-9.]+/cost=N/g; s/rows=[0-9.]+/rows=N/g" | grep -v "^$"
EXPLAIN
-> Filter: (ct.pad = 'row 7')  (cost=N rows=N)
    -> Table scan on ct  (cost=N rows=N)
```

The tree form prints a cost per node, which is as close as that engine comes to our two-number pairs. It prints one number rather than two: there is no startup cost in its output.

```console runnable
$ mysql learner -e "drop table ct" && mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'"
tables of mine left 0
```

## SQLite

One file, one writer, and no cost model to speak of.

```console runnable
$ rm -f pc1.db && stdbuf -oL sqlite3 pc1.db "create table ct (id integer primary key, v int, w int, u int, pad text)" "insert into ct select value, value % 100, value % 2, 0, 'row ' || value from generate_series(1, 2000)" "create index ct_v on ct (v)" "create index ct_w on ct (w)" "create index ct_u on ct (u)" "select count(*) as the_rows, count(distinct v) as distinct_v, count(distinct w) as distinct_w, count(distinct u) as distinct_u from ct" "select count(*) as tables_named_after_statistics from sqlite_master where name like 'sqlite_stat%'"
2000|100|2|1
0
```

Two thousand rows, one column with a hundred distinct values and one with a single value, an index on each, and nothing in the statistics tables because nothing has been analyzed.

```console runnable
$ stdbuf -oL sqlite3 -table pc1.db "explain query plan select * from ct where u = 0 and pad = 'row 8'"
QUERY PLAN
`--SEARCH ct USING INDEX ct_u (u=?)
```

With no statistics at all, the planner uses the index, because an equality on an indexed column looks like a lookup and a lookup looks cheaper than a scan. It is wrong here: every row in the table has that value.

```console runnable
$ stdbuf -oL sqlite3 pc1.db "analyze" "select tbl, idx, stat from sqlite_stat1 order by idx"
ct|ct_u|2000 2000
ct|ct_v|2000 20
ct|ct_w|2000 1000
```

```console runnable
$ stdbuf -oL sqlite3 -table pc1.db "explain query plan select * from ct where u = 0 and pad = 'row 8'"
QUERY PLAN
`--SCAN ct
```

One ANALYZE and it changes its mind. The number in the statistics row is the average number of rows per distinct value of the index, two thousand out of two thousand, which says the index selects the whole table, and the planner takes a scan instead. That is the entire cost model: one number per index, and the question of whether it is worth using.

```console runnable
$ stdbuf -oL sqlite3 -table pc1.db "explain query plan select * from ct where v = 7 and pad = 'row 7'"
QUERY PLAN
`--SEARCH ct USING INDEX ct_v (v=?)
```

```console runnable
$ stdbuf -oL sqlite3 -table pc1.db "explain query plan select * from ct where w = 0 and pad = 'row 8'"
QUERY PLAN
`--SEARCH ct USING INDEX ct_w (w=?)
```

The hundred-value column keeps its index, with twenty rows per value, and so does the two-value one at a thousand rows per value, which is a looser rule than ours would apply. There is no bitmap scan in that engine and no cost comparison to make, so the choice is between one index and a scan, and it takes the index whenever the index narrows anything at all.

```console runnable
$ stdbuf -oL sqlite3 pc1.db "select count(*) as functions_about_likelihood from pragma_function_list where name in ('likelihood', 'likely', 'unlikely')" "select likelihood(1, 0.5) as what_likelihood_returns, unlikely(1) as what_unlikely_returns"
3
1|1
```

What it has instead of constants is two functions. A likelihood wraps a condition and tells the planner what fraction of rows it will keep, and unlikely is the same thing with a fixed small fraction. They are the only way to influence the plan from the statement, and they do nothing at all at run time.

```console runnable
$ stdbuf -oL sqlite3 pc1.db "select count(*) as pragmas_about_cost from pragma_pragma_list where name like '%cost%'" "pragma optimize" "select count(*) as rows_really from ct where u = 0 and pad = 'row 8'"
0
1
```

No pragma mentions cost. The one pragma with optimizer in its name runs ANALYZE where it thinks it would help, which is the only tuning interface that planner has.

## The three engines

All three price a plan to choose between alternatives, and all three price it with constants rather than measurements. This server exposes the constants as settings, prices pages and rows and operators separately, and prints a startup cost and a total cost for every node. The other server engine keeps its constants in two tables you can update, and prints one cost for the statement in the JSON form. The file based engine has no constants at all: one number per index from ANALYZE, and a decision between a lookup and a scan.

What is the same is where a wrong cost comes from. All three compute cost from a row estimate, so the cost is only as good as the estimate under it, which is the lesson before this one.

## Clearing up

```console runnable
$ rm -f pc1.db && cd /home/learner/lab/pc && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf pc && mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'" && pgrep -c postgres
tables of mine left 0
9
[exit 0]
```

The course cluster is the only thing still running.

```quiz
id: q-pc-what-a-cost-is
question: "What unit is a cost in a plan expressed in?"
options:
  - text: "None; it is an abstract number in which one sequential page read is 1 by definition"
    correct: true
    explain: "Every other constant is priced relative to that one, so costs are comparable with each other and with nothing else."
  - text: "Milliseconds of expected execution time"
    why: "The planner has no idea how fast the machine is. A cost of 377 does not predict a duration."
  - text: "Pages that will be read"
    why: "Pages are one term in the sum. The per-row and per-operator costs are in there too."
  - text: "Rows the node will produce"
    why: "That is the rows estimate, printed separately in the same node."
```

```quiz
id: q-pc-seq-scan-cost
question: "A table has 127 pages and 20000 rows, at the default constants. What does a bare sequential scan of it cost?"
options:
  - text: "327, which is 127 pages at 1 each plus 20000 rows at 0.01 each"
    correct: true
    explain: "That is the whole formula for a sequential scan with no condition, and it matches EXPLAIN exactly."
  - text: "127, because the pages are the only I/O"
    why: "Reading a page still costs something per row in it. The per-row term is twice the page term here."
  - text: "20000, one per row"
    why: "A row costs a hundredth of a page read, not one."
  - text: "It depends on how much of the table is in the buffer cache"
    why: "The planner does not look at the cache contents. The cache is represented only by the constants."
```

```quiz
id: q-pc-startup-cost
question: "Why does adding LIMIT 10 make the planner switch from a sort to an index scan?"
options:
  - text: "Because a LIMIT pays the input's startup cost plus a fraction of its run cost, and the sort's startup cost is the whole sort"
    correct: true
    explain: "A sort cannot emit a row until it has read every row, so all of its cost is startup. An index scan's startup cost is just the descent, and ten rows is a tiny fraction of its run."
  - text: "Because the index scan is cheaper in total, and the LIMIT made the planner notice"
    why: "It is more than twice as expensive in total here. The LIMIT changes which number matters, not which path is cheaper overall."
  - text: "Because LIMIT disables sorting"
    why: "The same statement with LIMIT on an unindexed column still sorts, with a cheaper top-N sort."
  - text: "Because the planner never sorts when an index on the ordering column exists"
    why: "Without the LIMIT in this lab it did exactly that, because the sort was cheaper in total."
```

```quiz
id: q-pc-disabled-true
question: "With enable_seqscan off, the plan is still a sequential scan with a line saying Disabled: true. What does that mean?"
options:
  - text: "The planner had no alternative path, so it used the disabled one and labelled it"
    correct: true
    explain: "In this version disabled paths are counted rather than priced out of reach, and a plan with disabled nodes is used when nothing else can produce the rows."
  - text: "The setting did not take effect for that session"
    why: "It took effect: that is what the label reports."
  - text: "The scan will fail at run time"
    why: "It runs normally. The label is about planning, not execution."
  - text: "The cost shown has been inflated by a large constant"
    why: "Older versions added a huge constant to such paths. This one counts disabled nodes instead, and the cost shown is the real one."
```

```quiz
id: q-pc-enable-settings
question: "What are the enable settings actually useful for?"
options:
  - text: "Asking what the planner would have done instead, and what it thought that would cost"
    correct: true
    explain: "Turning one off and reading the new plan's cost prices an alternative the planner rejected, which is the only way to see the losing paths."
  - text: "Permanently forcing better plans in production"
    why: "They are blunt and system-wide in effect. A plan forced this way cannot improve when the data changes."
  - text: "Disabling features that are not supported by your storage"
    why: "Every path type works everywhere. These are planner switches, not capability flags."
  - text: "Reducing planning time on queries with many joins"
    why: "That is what the collapse limits and the genetic threshold do."
```

```quiz
id: q-pc-random-page-cost
question: "Lowering random_page_cost from 4 to 1.1 turned a bitmap heap scan into a plain index scan. Why?"
options:
  - text: "A bitmap scan exists to turn random heap reads into sequential ones, and that is worth less when a random read is nearly as cheap as a sequential one"
    correct: true
    explain: "The bitmap sorts page numbers before touching the heap. Its benefit is proportional to the gap between the two page costs, so closing the gap removes the reason for it."
  - text: "The setting disables bitmap scans below a threshold"
    why: "It is a price, not a switch. The bitmap path was still costed; it just stopped winning."
  - text: "A lower random page cost makes the index itself cheaper to read, and the index is what changed"
    why: "Both paths read the same index. What changed is the price of the heap access pattern each one implies."
  - text: "Because 1.1 is below the per-row cost, so rows became free"
    why: "The per-row cost is 0.01 and unrelated. Page costs and row costs are separate terms."
```

```quiz
id: q-pc-visibility-map
question: "A VACUUM with no change to the statistics turned a bitmap heap scan into an index only scan. What did the planner learn?"
options:
  - text: "That every page is marked all-visible, so an index only scan need not visit the heap to check visibility"
    correct: true
    explain: "The planner costs the expected heap fetches for an index only scan from the fraction of pages the visibility map calls all-visible. After a vacuum that fraction is one and the fetches cost nothing."
  - text: "That the table is smaller than it thought"
    why: "The page count did not change. Only the all-visible count did."
  - text: "That the index is now covering"
    why: "The index covered the query before the vacuum too. What was missing was the visibility information."
  - text: "That the rows are now frozen, which makes reads cheaper"
    why: "Freezing is about transaction ids and wraparound. It is the all-visible mark that this plan depends on."
```

```quiz
id: q-pc-function-cost
question: "Two identical functions, one declared COST 1 and one COST 10000, give the same plan shape with totals of 141 and 5141. What does that tell you?"
options:
  - text: "That the planner takes the declared cost at face value, because it cannot know what a function does"
    correct: true
    explain: "The number is per call in units of cpu_operator_cost, and it is the only thing the planner knows about the function's expense."
  - text: "That the expensive function was executed during planning"
    why: "Nothing was executed. EXPLAIN without ANALYZE runs no part of the query."
  - text: "That COST changes the row estimate"
    why: "The estimates are identical in both plans. COST is about expense, not selectivity."
  - text: "That the declared cost is in milliseconds"
    why: "It is in the same abstract units as every other cost, relative to one sequential page read."
```

```quiz
id: q-pc-sqlite-analyze
question: "In the file based engine, one ANALYZE turned a search by index into a table scan. What did the statistics row say?"
options:
  - text: "That the index averages two thousand rows per distinct value in a two thousand row table, so it narrows nothing"
    correct: true
    explain: "The whole cost model there is that one number per index, and a number equal to the table size means the index is useless for this condition."
  - text: "That the index is corrupt and cannot be used"
    why: "ANALYZE writes statistics. It does not check structure, and the index is still used for other conditions."
  - text: "That the table has grown since the index was built"
    why: "Nothing was inserted. The planner simply learned the distribution it had been guessing about."
  - text: "That a scan has a lower page count than the index"
    why: "That engine does not count pages per path. It compares the rows-per-value figure against the table."
```

## What to remember

A cost is an abstract number in which one sequential page read is 1, and every other constant is relative to it.

A sequential scan costs relpages times seq_page_cost plus reltuples times cpu_tuple_cost, which EXPLAIN reproduces exactly.

A condition adds one cpu_operator_cost per row, which is where 377 comes from for this table.

Every node prints a startup cost and a total cost, and a LIMIT pays the startup cost plus a fraction of the run.

A sort's cost is almost all startup, because it cannot emit a row until it has read them all.

The twenty four enable settings are how you price the paths the planner rejected.

In this version a disabled path that is the only option is used and labelled Disabled: true rather than priced out of reach.

random_page_cost is a statement about your storage, and it moves the boundary between index scans, bitmap scans and sequential scans everywhere.

A bitmap scan buys sequential heap access with an extra sort, so it stops winning when random reads are cheap.

An index only scan is costed from the fraction of pages the visibility map calls all-visible, so a vacuum can improve a plan with no statistics change.

A parallel plan pays parallel_setup_cost once, which is a thousand by default and is what keeps small queries serial.

A function's COST is declared, per call, in units of cpu_operator_cost, and the planner has nothing else to go on.

A sort is costed for memory or for an external merge according to work_mem, and the executor reports which it used.

The other server engine keeps its constants in mysql.server_cost and mysql.engine_cost and prints one query cost; the file based engine has one number per index and nothing to tune.

## Practical tasks
```task
id: p-pc-costing-a-scan-by-hand
title: "Costing a scan by hand"
folder: /home/learner/lab/pc-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pc-t1
  cd /home/learner/lab/pc-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt byhand.txt startup.txt limit.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5584 with autovacuum off and a table of twenty thousand rows with a primary key and an index on a column of a hundred distinct values, analyze it, then write facts.txt with the port and the rows, the pages and the rows the catalogue holds for the table, the page and cpu cost constants with their values, how many settings have cost in the name, and how many switch a path off.
  2. Write byhand.txt with the cost and the row and width estimates a bare sequential scan gets, the pages term and the rows term and their total computed from the catalogue by hand, the same arithmetic with one operator added per row, and the cost a sequential scan of the same table with one condition on it really gets.
  3. Write startup.txt with the plan a sort of the whole table gets, the plan the same ordering from the index gets, and one line saying why the startup cost of a sort is the whole sort.
  4. Write limit.txt with the plan the indexed ordering gets with a limit of ten, the plan an unindexed ordering gets with the same limit, and the plan the indexed ordering gets with the limit when the index paths are switched off.
hints:
  - 'relpages and reltuples from pg_class and current_setting of the two constants are everything the arithmetic needs'
  - 'grep -oE over the cost and rows and width fields keeps the estimate and drops the node name'
  - 'PGOPTIONS with enable_bitmapscan=off and enable_indexscan=off prices a sequential scan of a condition that would otherwise use the index'
  - 'a limit node pays the startup cost of its input plus a fraction of the run, so compare the two numbers rather than the totals'
solution: |
  cd /home/learner/lab/pc-t1
  W=/home/learner/lab/pc-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5584" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5584 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5584 -d postgres"
  $Q -q -c "create table t (id int primary key, v int, pad text) with (autovacuum_enabled = false, parallel_workers = 0)"
  $Q -q -c "insert into t select i, i % 100, 'row ' || i from generate_series(1, 20000) as i"
  $Q -q -c "create index t_v on t (v)"
  $Q -q -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as the_rows" >> facts.txt
  $Q -tAc "select relpages, reltuples::bigint from pg_class where relname = 't'" >> facts.txt
  $Q -tAc "select name, setting from pg_settings where name like '%page_cost%' or name like 'cpu%cost%' order by name" >> facts.txt
  $Q -tAc "select count(*) as cost_settings_in_all from pg_settings where name like '%cost%'" >> facts.txt
  $Q -tAc "select count(*) as settings_that_switch_a_path_off from pg_settings where name like 'enable%'" >> facts.txt
  $Q -c "explain select * from t" 2>&1 | grep -oE "cost=[0-9.]+\.\.[0-9.]+ rows=[0-9]+ width=[0-9]+" >> byhand.txt
  $Q -tAc "select (relpages * current_setting('seq_page_cost')::numeric) as the_pages_cost, (reltuples * current_setting('cpu_tuple_cost')::numeric) as the_tuples_cost, (relpages * current_setting('seq_page_cost')::numeric + reltuples * current_setting('cpu_tuple_cost')::numeric) as the_total_by_hand from pg_class where relname = 't'" >> byhand.txt
  $Q -tAc "select round((relpages * 1.0 + reltuples * 0.01 + reltuples * current_setting('cpu_operator_cost')::numeric)::numeric, 2) as with_one_operator_by_hand from pg_class where relname = 't'" >> byhand.txt
  PGOPTIONS='-c enable_bitmapscan=off -c enable_indexscan=off' $Q -c "explain select * from t where v = 7" 2>&1 | grep -oE "cost=[0-9.]+\.\.[0-9.]+ rows=[0-9]+" >> byhand.txt
  $Q -c "explain select * from t order by pad" 2>&1 | grep -E "Sort|Seq Scan" | sed -E "s/^ //" >> startup.txt
  $Q -c "explain select * from t order by v" 2>&1 | grep -E "Sort|Scan" | sed -E "s/^ //" >> startup.txt
  $Q -tAc "select 'the sort cannot return a row until it has read every one of them' as why_the_startup_cost_is_high" >> startup.txt
  $Q -c "explain select * from t order by v limit 10" 2>&1 | grep -E "Limit|Sort|Scan" | sed -E "s/^ //" >> limit.txt
  $Q -c "explain select * from t order by pad limit 10" 2>&1 | grep -E "Limit|Sort|Scan" | sed -E "s/^ //" >> limit.txt
  PGOPTIONS='-c enable_indexscan=off -c enable_bitmapscan=off' $Q -c "explain select * from t order by v limit 10" 2>&1 | grep -E "Limit|Sort|Scan" | sed -E "s/^ //" >> limit.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the constants and the catalogue"
    run: cd /home/learner/lab/pc-t1 && test -s facts.txt && cat facts.txt
    expect: |
      5584|20000
      127|20000
      cpu_index_tuple_cost|0.005
      cpu_operator_cost|0.0025
      cpu_tuple_cost|0.01
      random_page_cost|4
      seq_page_cost|1
      18
      24
  - name: "byhand.txt has the arithmetic and the estimate"
    run: cd /home/learner/lab/pc-t1 && test -s byhand.txt && cat byhand.txt
    expect: |
      cost=0.00..327.00 rows=20000 width=17
      127|200|327
      377.00
      cost=0.00..377.00 rows=200
  - name: "startup.txt has both costs of a sort"
    run: cd /home/learner/lab/pc-t1 && test -s startup.txt && cat startup.txt
    expect: |
      Sort  (cost=1755.77..1805.77 rows=20000 width=17)
        Sort Key: pad
        ->  Seq Scan on t  (cost=0.00..327.00 rows=20000 width=17)
      Index Scan using t_v on t  (cost=0.29..884.21 rows=20000 width=17)
      the sort cannot return a row until it has read every one of them
  - name: "limit.txt has the path a limit chooses"
    run: cd /home/learner/lab/pc-t1 && test -s limit.txt && cat limit.txt
    expect: |
      Limit  (cost=0.29..0.73 rows=10 width=17)
        ->  Index Scan using t_v on t  (cost=0.29..884.21 rows=20000 width=17)
      Limit  (cost=759.19..759.22 rows=10 width=17)
        ->  Sort  (cost=759.19..809.19 rows=20000 width=17)
              Sort Key: pad
              ->  Seq Scan on t  (cost=0.00..327.00 rows=20000 width=17)
      Limit  (cost=759.19..759.22 rows=10 width=17)
        ->  Sort  (cost=759.19..809.19 rows=20000 width=17)
              Sort Key: v
              ->  Seq Scan on t  (cost=0.00..327.00 rows=20000 width=17)
```
```task
id: p-pc-the-paths-for-one-condition
title: "The paths for one condition"
folder: /home/learner/lab/pc-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pc-t2
  cd /home/learner/lab/pc-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt paths.txt tuning.txt functions.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5585 with autovacuum off and the same table of twenty thousand rows with both indexes, analyze it, then write facts.txt with the port and the rows, the plan a lookup by the primary key gets, the plan an equality on the hundred value column gets, and the rows it really returns.
  2. Write paths.txt with one line per scan setting saying which kind of scan is cheapest once that setting is off and what it costs, then the plan a bare select gets with sequential scans off, and the plan the equality gets with all three kinds of scan off.
  3. Write tuning.txt with the plan a range matching a fifth of the table gets, the plan it gets with the random page cost lowered to 1.1, then the all visible and total page counts after a vacuum, and the plan the same range gets over only the indexed column afterwards.
  4. Write functions.txt with two functions of your own declaring a cost of one and ten thousand with the costs the catalogue holds, the plans the equality gets with each of them added as a condition, the cost each function alone gets over the whole table, and the rows the expensive one really returns.
hints:
  - 'the three settings to try one at a time are enable_seqscan and enable_indexscan and enable_bitmapscan'
  - 'a disabled path that is the only way to read the table is used and labelled, so grep for Disabled as well as Scan'
  - 'relallvisible beside relpages in pg_class is what an index only scan is costed from'
  - 'the cost on a function is declared rather than measured, so create two identical ones and change only the number'
solution: |
  cd /home/learner/lab/pc-t2
  W=/home/learner/lab/pc-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5585" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5585 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5585 -d postgres"
  $Q -q -c "create table t (id int primary key, v int, pad text) with (autovacuum_enabled = false, parallel_workers = 0)"
  $Q -q -c "insert into t select i, i % 100, 'row ' || i from generate_series(1, 20000) as i"
  $Q -q -c "create index t_v on t (v)"
  $Q -q -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as the_rows" >> facts.txt
  $Q -c "explain select * from t where id = 7" 2>&1 | grep -E "Scan|Cond" | sed -E "s/^ //" >> facts.txt
  $Q -c "explain select * from t where v = 7" 2>&1 | grep -E "Scan|Cond" | sed -E "s/^ //" >> facts.txt
  $Q -tAc "select count(*) as rows_really from t where v = 7" >> facts.txt
  for S in enable_seqscan enable_indexscan enable_bitmapscan; do printf '%s ' "with $S off the cheapest left is a"; PGOPTIONS="-c $S=off" $Q -c "explain select * from t where v = 7" 2>&1 | grep -oE "(Seq Scan|Bitmap Heap Scan|Index Scan|Index Only Scan)" | head -1 | tr -d '\n'; PGOPTIONS="-c $S=off" $Q -c "explain select * from t where v = 7" 2>&1 | grep -oE "\.\.[0-9.]+ rows" | head -1 | sed -E "s/\.\.(.*) rows/ at a total cost of \1/"; done >> paths.txt
  PGOPTIONS='-c enable_seqscan=off' $Q -c "explain select * from t" 2>&1 | grep -E "Scan|Disabled" | sed -E "s/^ //" >> paths.txt
  PGOPTIONS='-c enable_seqscan=off -c enable_indexscan=off -c enable_bitmapscan=off' $Q -c "explain select * from t where v = 7" 2>&1 | grep -E "Scan|Disabled" | sed -E "s/^ //" >> paths.txt
  $Q -c "explain select * from t where v between 1 and 20" 2>&1 | grep -E "Scan|Cond|Recheck" | sed -E "s/^ //" >> tuning.txt
  PGOPTIONS='-c random_page_cost=1.1' $Q -c "explain select * from t where v between 1 and 20" 2>&1 | grep -E "Scan|Cond" | sed -E "s/^ //" >> tuning.txt
  $Q -q -c "vacuum (analyze) t"
  $Q -tAc "select relallvisible, relpages from pg_class where relname = 't'" >> tuning.txt
  $Q -c "explain select v from t where v between 1 and 20" 2>&1 | grep -E "Scan|Cond" | sed -E "s/^ //" >> tuning.txt
  $Q -q -c "create function slow(int) returns boolean language plpgsql immutable cost 10000 as \$q\$ begin return \$1 > 0; end \$q\$"
  $Q -q -c "create function quick(int) returns boolean language plpgsql immutable cost 1 as \$q\$ begin return \$1 > 0; end \$q\$"
  $Q -tAc "select proname, procost from pg_proc where proname in ('slow', 'quick') order by proname" >> functions.txt
  $Q -c "explain select * from t where quick(v) and v = 7" 2>&1 | grep -E "Scan|Filter|Cond" | sed -E "s/^ //" >> functions.txt
  $Q -c "explain select * from t where slow(v) and v = 7" 2>&1 | grep -E "Scan|Filter|Cond" | sed -E "s/^ //" >> functions.txt
  $Q -c "explain select * from t where quick(v)" 2>&1 | grep -oE "cost=[0-9.]+\.\.[0-9.]+" >> functions.txt
  $Q -c "explain select * from t where slow(v)" 2>&1 | grep -oE "cost=[0-9.]+\.\.[0-9.]+" >> functions.txt
  $Q -tAc "select count(*) as rows_really from t where slow(v)" >> functions.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the plan for each condition"
    run: cd /home/learner/lab/pc-t2 && test -s facts.txt && cat facts.txt
    expect: |
      5585|20000
      Index Scan using t_pkey on t  (cost=0.29..8.30 rows=1 width=17)
        Index Cond: (id = 7)
      Bitmap Heap Scan on t  (cost=5.84..140.80 rows=200 width=17)
        Recheck Cond: (v = 7)
        ->  Bitmap Index Scan on t_v  (cost=0.00..5.79 rows=200 width=0)
              Index Cond: (v = 7)
      200
  - name: "paths.txt has the alternatives priced"
    run: cd /home/learner/lab/pc-t2 && test -s paths.txt && cat paths.txt
    expect: |
      with enable_seqscan off the cheapest left is a Bitmap Heap Scan at a total cost of 140.80
      with enable_indexscan off the cheapest left is a Bitmap Heap Scan at a total cost of 140.80
      with enable_bitmapscan off the cheapest left is a Seq Scan at a total cost of 377.00
      Seq Scan on t  (cost=0.00..327.00 rows=20000 width=17)
        Disabled: true
      Bitmap Heap Scan on t  (cost=5.84..140.80 rows=200 width=17)
        Disabled: true
        ->  Bitmap Index Scan on t_v  (cost=0.00..5.79 rows=200 width=0)
  - name: "tuning.txt has the index only scan after the vacuum"
    run: cd /home/learner/lab/pc-t2 && test -s tuning.txt && cat tuning.txt
    expect: |
      Bitmap Heap Scan on t  (cost=57.29..244.29 rows=4000 width=17)
        Recheck Cond: ((v >= 1) AND (v <= 20))
        ->  Bitmap Index Scan on t_v  (cost=0.00..56.29 rows=4000 width=0)
              Index Cond: ((v >= 1) AND (v <= 20))
      Index Scan using t_v on t  (cost=0.29..224.36 rows=4000 width=17)
        Index Cond: ((v >= 1) AND (v <= 20))
      127|127
      Index Only Scan using t_v on t  (cost=0.29..96.29 rows=4000 width=4)
        Index Cond: ((v >= 1) AND (v <= 20))
  - name: "functions.txt has both declared costs"
    run: cd /home/learner/lab/pc-t2 && test -s functions.txt && cat functions.txt
    expect: |
      quick|1
      slow|10000
      Bitmap Heap Scan on t  (cost=5.80..141.27 rows=67 width=17)
        Recheck Cond: (v = 7)
        Filter: quick(v)
        ->  Bitmap Index Scan on t_v  (cost=0.00..5.79 rows=200 width=0)
              Index Cond: (v = 7)
      Bitmap Heap Scan on t  (cost=5.80..5140.77 rows=67 width=17)
        Recheck Cond: (v = 7)
        Filter: slow(v)
        ->  Bitmap Index Scan on t_v  (cost=0.00..5.79 rows=200 width=0)
              Index Cond: (v = 7)
      cost=0.00..377.00
      cost=0.00..500327.00
      19800
```
```task
id: p-pc-parallel-plans-and-the-others
title: "Parallel plans, and the other two engines"
folder: /home/learner/lab/pc-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pc-t3
  cd /home/learner/lab/pc-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt parallel.txt mysql.txt sqlite.txt initdb.log lab.log
  rm -f pc1.db
  mysql learner -e "drop table if exists pct" > /dev/null 2>&1
goal: |
  1. Make a cluster of your own on port 5586 with autovacuum off and a table of twenty thousand rows, analyze it, then write facts.txt with the port and the rows, the two parallel cost settings and the scan size threshold and the workers per gather with their units, and how many settings have parallel in the name.
  2. Write parallel.txt with the plan a count gets, the plan it gets with the scan size threshold at zero, the plan it gets with the setup cost at zero as well, then the sort cost of an ordering with the work memory at sixty four kilobytes and at sixty four megabytes on one line each, and the sort method the executor reports with the memory masked.
  3. Write mysql.txt with the server cost constants and the engine cost constants of the other server engine with their values and defaults, a table of your own there of a thousand rows with an index, what analyze reports, the rows, the cost of a lookup by the index and the cost of a scan out of the JSON form, the plan in tree form with the costs and rows masked, and the tables of yours left.
  4. Write sqlite.txt with a SQLite table of two thousand rows with two indexes where one column has a hundred distinct values and the other one, the plan a condition on the single valued column gets before any analyze, the statistics rows an analyze writes, the plan the same condition gets afterwards, the plan a condition on the hundred valued column gets, the pragmas about cost, the rows it really returns, and a three row table naming what each engine prices a plan with.
hints:
  - 'a parallel plan has to clear the scan size threshold and then earn back the setup cost, so remove them one at a time'
  - 'the sort cost on one line comes from grep -oE of Sort and the cost field piped through tr'
  - 'mysql.server_cost and mysql.engine_cost are ordinary tables, and the JSON form of explain carries a query_cost field'
  - 'the statistics row for an index whose value is the whole table says so, and the planner reads it the next time it plans'
solution: |
  cd /home/learner/lab/pc-t3
  W=/home/learner/lab/pc-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5586" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5586 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5586 -d postgres"
  $Q -q -c "create table t (id int primary key, v int, pad text) with (autovacuum_enabled = false)"
  $Q -q -c "insert into t select i, i % 100, 'row ' || i from generate_series(1, 20000) as i"
  $Q -q -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as the_rows" >> facts.txt
  $Q -tAc "select name, setting, unit from pg_settings where name in ('parallel_setup_cost', 'parallel_tuple_cost', 'min_parallel_table_scan_size', 'max_parallel_workers_per_gather') order by name" >> facts.txt
  $Q -tAc "select count(*) as settings_whose_name_mentions_parallel from pg_settings where name like '%parallel%'" >> facts.txt
  $Q -c "explain select count(*) from t" 2>&1 | grep -E "Aggregate|Gather|Scan" | sed -E "s/^ //" >> parallel.txt
  PGOPTIONS='-c min_parallel_table_scan_size=0' $Q -c "explain select count(*) from t" 2>&1 | grep -E "Aggregate|Gather|Scan|Workers" | sed -E "s/^ //" >> parallel.txt
  PGOPTIONS='-c min_parallel_table_scan_size=0 -c parallel_setup_cost=0' $Q -c "explain select count(*) from t" 2>&1 | grep -E "Aggregate|Gather|Scan|Workers" | sed -E "s/^ //" >> parallel.txt
  PGOPTIONS='-c work_mem=64kB' $Q -c "explain select * from t order by pad" 2>&1 | grep -oE "Sort|cost=[0-9.]+\.\.[0-9.]+" | tr '\n' ' ' | sed -E "s/ +$//" >> parallel.txt
  printf '\n' >> parallel.txt
  PGOPTIONS='-c work_mem=64MB' $Q -c "explain select * from t order by pad" 2>&1 | grep -oE "Sort|cost=[0-9.]+\.\.[0-9.]+" | tr '\n' ' ' | sed -E "s/ +$//" >> parallel.txt
  printf '\n' >> parallel.txt
  $Q -c "explain (analyze, timing off, buffers off, costs off) select * from t order by pad" 2>&1 | grep -E "Sort Method" | sed -E "s/^ +//; s/[0-9]+kB/NkB/" >> parallel.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
  mysql learner -e "select cost_name, cost_value, default_value from mysql.server_cost order by cost_name" >> mysql.txt
  mysql learner -e "select engine_name, device_type, cost_name, cost_value, default_value from mysql.engine_cost order by cost_name" >> mysql.txt
  mysql learner -e "drop table if exists pct"
  mysql learner -e "create table pct (id int primary key, v int, pad varchar(40), key (v)) engine = innodb"
  mysql learner -e "insert into pct select seq, seq % 100, concat('row ', seq) from (with recursive r (seq) as (select 1 union all select seq + 1 from r where seq < 1000) select seq from r) as g"
  mysql learner -e "analyze table pct" | tail -1 >> mysql.txt
  mysql learner -N -e "select concat('rows in pct ', count(*)) from pct" >> mysql.txt
  mysql learner --raw -e "explain format=json select * from pct where v = 7" | tail -n +2 | tr -d '\n' | sed -E "s/.*\"query_cost\": \"([0-9.]+)\".*/the query cost of a lookup by the index is \1/" >> mysql.txt
  printf '\n' >> mysql.txt
  mysql learner --raw -e "explain format=json select * from pct where pad = 'row 7'" | tail -n +2 | tr -d '\n' | sed -E "s/.*\"query_cost\": \"([0-9.]+)\".*/the query cost of a scan is \1/" >> mysql.txt
  printf '\n' >> mysql.txt
  mysql learner --raw -e "explain format=tree select * from pct where pad = 'row 7'" | sed -E "s/cost=[0-9.]+/cost=N/g; s/rows=[0-9.]+/rows=N/g" | grep -v "^$" >> mysql.txt
  mysql learner -e "drop table pct"
  mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'" >> mysql.txt
  rm -f pc1.db
  stdbuf -oL sqlite3 pc1.db "create table ct (id integer primary key, v int, u int, pad text)" "insert into ct select value, value % 100, 0, 'row ' || value from generate_series(1, 2000)" "create index ct_v on ct (v)" "create index ct_u on ct (u)" "select count(*) as the_rows, count(distinct v) as distinct_v, count(distinct u) as distinct_u from ct" >> sqlite.txt
  stdbuf -oL sqlite3 -table pc1.db "explain query plan select * from ct where u = 0 and pad = 'row 8'" >> sqlite.txt
  stdbuf -oL sqlite3 pc1.db "analyze" "select tbl, idx, stat from sqlite_stat1 order by idx" >> sqlite.txt
  stdbuf -oL sqlite3 -table pc1.db "explain query plan select * from ct where u = 0 and pad = 'row 8'" >> sqlite.txt
  stdbuf -oL sqlite3 -table pc1.db "explain query plan select * from ct where v = 7 and pad = 'row 7'" >> sqlite.txt
  stdbuf -oL sqlite3 pc1.db "select count(*) as pragmas_about_cost from pragma_pragma_list where name like '%cost%'" "select count(*) as rows_really from ct where u = 0 and pad = 'row 8'" >> sqlite.txt
  rm -f pc1.db
  stdbuf -oL sqlite3 pc2.db "create table engines (engine text, what_the_cost_model_is text)" "insert into engines values ('postgres', 'page and cpu constants you can set'), ('mysql', 'two tables of cost constants'), ('sqlite', 'no cost model, one number per index')" "select * from engines order by engine" >> sqlite.txt
  rm -f pc2.db
checks:
  - name: "facts.txt has the parallel settings"
    run: cd /home/learner/lab/pc-t3 && test -s facts.txt && cat facts.txt
    expect: |
      5586|20000
      max_parallel_workers_per_gather|2|
      min_parallel_table_scan_size|1024|8kB
      parallel_setup_cost|1000|
      parallel_tuple_cost|0.1|
      12
  - name: "parallel.txt has the gather and the sort costs"
    run: cd /home/learner/lab/pc-t3 && test -s parallel.txt && cat parallel.txt
    expect: |
      Aggregate  (cost=377.00..377.01 rows=1 width=8)
        ->  Seq Scan on t  (cost=0.00..327.00 rows=20000 width=0)
      Aggregate  (cost=377.00..377.01 rows=1 width=8)
        ->  Seq Scan on t  (cost=0.00..327.00 rows=20000 width=0)
      Finalize Aggregate  (cost=231.38..231.39 rows=1 width=8)
        ->  Gather  (cost=231.17..231.38 rows=2 width=8)
              Workers Planned: 2
              ->  Partial Aggregate  (cost=231.17..231.18 rows=1 width=8)
                    ->  Parallel Seq Scan on t  (cost=0.00..210.33 rows=8333 width=0)
      Sort cost=2581.77..2631.77 Sort cost=0.00..327.00
      Sort cost=1755.77..1805.77 Sort cost=0.00..327.00
      Sort Method: quicksort  Memory: NkB
  - name: "mysql.txt has the cost tables and the query cost"
    run: cd /home/learner/lab/pc-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      cost_name	cost_value	default_value
      disk_temptable_create_cost	NULL	20
      disk_temptable_row_cost	NULL	0.5
      key_compare_cost	NULL	0.05
      memory_temptable_create_cost	NULL	1
      memory_temptable_row_cost	NULL	0.1
      row_evaluate_cost	NULL	0.1
      engine_name	device_type	cost_name	cost_value	default_value
      default	0	io_block_read_cost	NULL	1
      default	0	memory_block_read_cost	NULL	0.25
      learner.pct	analyze	status	OK
      rows in pct 1000
      the query cost of a lookup by the index is 3.50
      the query cost of a scan is 101.00
      EXPLAIN
      -> Filter: (pct.pad = 'row 7')  (cost=N rows=N)
          -> Table scan on pct  (cost=N rows=N)
      tables of mine left 0
  - name: "sqlite.txt has the plan before and after analyze"
    run: cd /home/learner/lab/pc-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      2000|100|1
      QUERY PLAN
      `--SEARCH ct USING INDEX ct_u (u=?)
      ct|ct_u|2000 2000
      ct|ct_v|2000 20
      QUERY PLAN
      `--SCAN ct
      QUERY PLAN
      `--SEARCH ct USING INDEX ct_v (v=?)
      0
      1
      mysql|two tables of cost constants
      postgres|page and cpu constants you can set
      sqlite|no cost model, one number per index
```
