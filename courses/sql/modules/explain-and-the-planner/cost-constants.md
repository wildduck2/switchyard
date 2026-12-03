---
id: cost-constants
title: "Cost constants"
summary: "Every cost in a plan is a handful of settings multiplied by a handful of counts. This lesson does that arithmetic by hand for a sequential scan, then changes one setting at a time and watches the plan flip from a bitmap scan to an index scan, from a hash join to a nested loop, and from serial to parallel."
minutes: 55
objectives:
  - Reproduce a sequential scan's cost from the page count, the row count and three settings
  - Explain what random_page_cost means and why the ratio is what matters
  - Flip a plan by changing one setting, and measure what the new plan actually reads
  - Say what effective_cache_size and the parallel costs do
  - Set a page cost for one tablespace
  - Explain how MySQL and SQLite handle the same problem
sources:
  - title: "PostgreSQL planner cost constants"
    url: https://www.postgresql.org/docs/18/runtime-config-query.html#RUNTIME-CONFIG-QUERY-CONSTANTS
  - title: "PostgreSQL ALTER TABLESPACE"
    url: https://www.postgresql.org/docs/18/sql-altertablespace.html
resources:
  - kind: reference
    title: "MySQL the optimizer cost model"
    url: https://dev.mysql.com/doc/refman/8.4/en/cost-model.html
  - kind: reference
    title: "SQLite the next generation query planner"
    url: https://www.sqlite.org/queryplanner-ng.html
---

The first lesson of this module said the cost numbers are in arbitrary units and that only their ratios matter. This lesson is where that becomes useful, because those units come from settings you can change, and changing one of them changes which plan the planner picks.

There are five of them that do almost all the work, and a cost is nothing more than those five numbers multiplied by counts the planner already has. The first half of the lesson reproduces a cost by hand. The second half changes one setting at a time and watches plans flip.

## The table

Two hundred thousand rows, an index on a column whose values are scattered across the whole table, and a small table to join to later.

```console runnable
$ psql -tAq -c "set client_min_messages = warning" -c "drop table if exists cn_t" -c "drop table if exists cn_c" -c "create table cn_t (id bigint generated always as identity primary key, cust int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into cn_t (cust, amount, note) select ((g * 7919) % 500) + 1, (g % 1000) + 1, 'row ' || g from generate_series(1, 200000) g" -c "create index cn_t_cust on cn_t (cust)" -c "create table cn_c (cust int primary key, name text not null) with (autovacuum_enabled = off)" -c "insert into cn_c select g, 'customer ' || g from generate_series(1, 500) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) cn_t" -c "vacuum (analyze) cn_c" -c "select 'prewarmed ' || (pg_prewarm('cn_t') + pg_prewarm('cn_t_cust') + pg_prewarm('cn_c')) || ' pages'"
prewarmed 1643 pages
```

```console runnable
$ psql -tAq -c "select relname || ' has ' || relpages || ' pages' from pg_class where relname in ('cn_t', 'cn_t_cust', 'cn_c') order by relname" -c "select 'correlation of cust is ' || round(correlation::numeric, 4) from pg_stats where tablename = 'cn_t' and attname = 'cust'"
cn_c has 4 pages
cn_t has 1470 pages
cn_t_cust has 169 pages
correlation of cust is 0.0020
```

A correlation of two thousandths means the rows for any one customer are spread over the whole table, which is the case where the page costs matter most. [[indexes]]

## The settings

```console runnable
$ psql -tAq -c "select name || ' = ' || setting || coalesce(' ' || unit, '') from pg_settings where name in ('seq_page_cost', 'random_page_cost', 'cpu_tuple_cost', 'cpu_index_tuple_cost', 'cpu_operator_cost', 'parallel_setup_cost', 'parallel_tuple_cost', 'effective_cache_size', 'min_parallel_table_scan_size', 'jit_above_cost') order by name"
cpu_index_tuple_cost = 0.005
cpu_operator_cost = 0.0025
cpu_tuple_cost = 0.01
effective_cache_size = 524288 8kB
jit_above_cost = 100000
min_parallel_table_scan_size = 1024 8kB
parallel_setup_cost = 1000
parallel_tuple_cost = 0.1
random_page_cost = 4
seq_page_cost = 1
```

Ten settings, and the first five are the whole cost model.

A page cost is per page read. The sequential one is the unit: everything is measured against it, which is why it is one. The random one is four, which says that fetching a page the storage was not expecting costs four times as much as reading the next one in order.

A cpu cost is per row or per operation. One hundredth to process a row that comes out of a table, half that for a row that comes out of an index, and a quarter of that for one operator, which means one comparison in a WHERE clause or one call of an aggregate.

The rest are not costs of work but inputs to the model. The cache size is what the planner assumes it can rely on finding in memory, the parallel pair is what it charges for starting workers and shipping rows back from them, the parallel table size is the floor below which it will not consider parallelism at all, and the jit cost is a threshold rather than a cost, the plan cost above which the server compiles expressions to machine code. [[configuration]]

## Where a cost comes from

```console runnable
$ psql -tAq -c "explain select * from cn_t"
Seq Scan on cn_t  (cost=0.00..3470.00 rows=200000 width=26)
```

Three thousand four hundred and seventy, and here it is from the two numbers in the previous block. One thousand four hundred and seventy pages at the sequential page cost of one is one thousand four hundred and seventy. Two hundred thousand rows at one hundredth each is two thousand. Added together they are the cost, exactly.

Add a condition on a column with no index and the scan has to test every row.

```console runnable
$ psql -tAq -c "explain select count(*) from cn_t where note = 'row 42'"
Aggregate  (cost=3970.00..3970.01 rows=1 width=8)
  ->  Seq Scan on cn_t  (cost=0.00..3970.00 rows=1 width=0)
        Filter: (note = 'row 42'::text)
```

Three thousand nine hundred and seventy. The scan is the same one thousand four hundred and seventy plus two thousand, and the extra five hundred is two hundred thousand rows at the operator cost of a quarter of a hundredth, one comparison each. The aggregate above it starts where the scan ends, because it cannot produce its row until the scan has produced all of them, and the hundredth it adds on top is its own output row.

That is the entire model. Every other cost in this module is the same arithmetic over more complicated page counts, and the index cost formula is longer only because working out how many pages an index scan fetches is harder than counting all of them. [[the-planner-inside]]

## The units are arbitrary

```console runnable
$ psql -tAq -c "explain select sum(amount) from cn_t where cust <= 20"
Aggregate  (cost=1680.30..1680.31 rows=1 width=8)
  ->  Bitmap Heap Scan on cn_t  (cost=90.30..1660.30 rows=8000 width=4)
        Recheck Cond: (cust <= 20)
        ->  Bitmap Index Scan on cn_t_cust  (cost=0.00..88.30 rows=8000 width=0)
              Index Cond: (cust <= 20)
```

```console runnable
$ psql -tAq -c "set seq_page_cost = 0.5" -c "set random_page_cost = 2" -c "set cpu_tuple_cost = 0.005" -c "set cpu_index_tuple_cost = 0.0025" -c "set cpu_operator_cost = 0.00125" -c "explain select sum(amount) from cn_t where cust <= 20"
Aggregate  (cost=840.15..840.15 rows=1 width=8)
  ->  Bitmap Heap Scan on cn_t  (cost=45.15..830.15 rows=8000 width=4)
        Recheck Cond: (cust <= 20)
        ->  Bitmap Index Scan on cn_t_cust  (cost=0.00..44.15 rows=8000 width=0)
              Index Cond: (cust <= 20)
```

Every number in the second plan is exactly half of the one above it, because every setting was halved. Nothing about the choice changed.

That is what it means to say the units are arbitrary. A cost of sixteen hundred is not sixteen hundred of anything; it is sixteen hundred times whatever one sequential page read costs on your machine. What a plan is sensitive to is the ratios between the settings, and the ratio that matters most is the next section.

## random_page_cost

```console runnable
$ for r in 4 1.1 1.0 0.5; do printf 'random_page_cost %s: ' $r; psql -tAq -c "set random_page_cost = $r" -c "explain select sum(amount) from cn_t where cust <= 5" | sed -n '2s/^ *-> *//p'; done
random_page_cost 4: Bitmap Heap Scan on cn_t  (cost=23.80..1596.69 rows=2000 width=4)
random_page_cost 1.1: Bitmap Heap Scan on cn_t  (cost=18.00..1245.89 rows=2000 width=4)
random_page_cost 1.0: Index Scan using cn_t_cust on cn_t  (cost=0.29..1228.29 rows=2000 width=4)
random_page_cost 0.5: Index Scan using cn_t_cust on cn_t  (cost=0.29..631.79 rows=2000 width=4)
```

One query, four values of one setting, and a plan change in the middle.

At the default of four, the bitmap heap scan wins: it reads the index, sorts the page numbers and then reads those pages in physical order, which is a cheaper pattern than jumping around. At one, the plain index scan wins: if a random page costs the same as a sequential one, there is nothing left to pay for jumping around, so the extra work of building a bitmap is wasted. The two plans cross between one and one tenth and one, where their costs are within two per cent of each other.

This is the setting people actually change. The default of four describes a spinning disk. On a solid-state disk a random read is much closer to a sequential one, and the common advice is to set it somewhere between one and one tenth and two, which is enough to make the planner prefer index scans in exactly this kind of case.

Below one it is saying something no storage does, that a random page is cheaper than the page sitting next to it. The next section is why people do it anyway, and why it is not free.

## What the flip actually costs

Both plans return the same eight thousand rows. Here is what each one reads.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select sum(amount) from cn_t where cust <= 20" | sed '/^Planning/,$d'
Aggregate  (cost=1680.30..1680.31 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=1478
  ->  Bitmap Heap Scan on cn_t  (cost=90.30..1660.30 rows=8000 width=4) (actual rows=8000.00 loops=1)
        Recheck Cond: (cust <= 20)
        Heap Blocks: exact=1470
        Buffers: shared hit=1478
        ->  Bitmap Index Scan on cn_t_cust  (cost=0.00..88.30 rows=8000 width=0) (actual rows=8000.00 loops=1)
              Index Cond: (cust <= 20)
              Index Searches: 1
              Buffers: shared hit=8
```

```console runnable
$ psql -tAq -c "set random_page_cost = 0.5" -c "explain (analyze, buffers, timing off, summary off) select sum(amount) from cn_t where cust <= 20" | sed '/^Planning/,$d'
Aggregate  (cost=898.79..898.80 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=8008
  ->  Index Scan using cn_t_cust on cn_t  (cost=0.29..878.79 rows=8000 width=4) (actual rows=8000.00 loops=1)
        Index Cond: (cust <= 20)
        Index Searches: 1
        Buffers: shared hit=8008
```

The bitmap plan touched one thousand four hundred and seventy-eight buffers: every page of the table once, plus eight index pages. The index scan touched eight thousand and eight, one per row, because it goes back to the table for each row it finds and a row's page is pinned again every time.

So the model called the index scan half the price while it did five times the buffer work. Both numbers are hits here, because the table was prewarmed and the whole thing fits in the cache, which is the honest case for lowering the setting: if the pages are in memory, a random one really does cost about what a sequential one costs. What the measurement shows is that there is still a per-row cost the page costs do not describe, so a very low value buys you plans that are worse than the model thinks.

A plan's cost is a prediction. The pages and the buffers are a measurement. When they disagree, the measurement is the one to believe.

## seq_page_cost

The other side of the same ratio.

```console runnable
$ psql -tAq -c "set seq_page_cost = 4" -c "explain select sum(amount) from cn_t where cust <= 20"
Aggregate  (cost=6068.27..6068.28 rows=1 width=8)
  ->  Index Scan using cn_t_cust on cn_t  (cost=0.29..6048.27 rows=8000 width=4)
        Index Cond: (cust <= 20)
```

Nothing was said about random reads here. Raising the sequential page cost to four made reading the whole table in order four times more expensive, and since the random cost was already four, the ratio is now one to one and the index scan wins again.

That is the thing to keep hold of. There is no absolute value of either page cost that is correct; there are only the two together, and lowering the random one and raising the sequential one do the same thing to a plan.

## The cpu costs

```console runnable
$ for c in 0.01 0.05 0.1; do printf 'cpu_tuple_cost %s: ' $c; psql -tAq -c "set cpu_tuple_cost = $c" -c "explain select sum(amount) from cn_t where cust <= 100" | sed -n '2s/^ *-> *//p'; done
cpu_tuple_cost 0.01: Bitmap Heap Scan on cn_t  (cost=446.30..2416.30 rows=40000 width=4)
cpu_tuple_cost 0.05: Bitmap Heap Scan on cn_t  (cost=446.30..4016.30 rows=40000 width=4)
cpu_tuple_cost 0.1: Bitmap Heap Scan on cn_t  (cost=446.30..6016.30 rows=40000 width=4)
```

Forty thousand rows, three values of the per-row cost, and the plan never changes.

The cost went up by forty thousand rows times each rise in the setting: sixteen hundred for the step from a hundredth to five hundredths, and two thousand for the step from five hundredths to a tenth. The startup figure did not move at all, because that part of the plan is the bitmap index scan, which pays the index row cost and the operator cost and not this one.

Raising these settings does not usually flip a plan, because every plan pays them on the same rows. It tips the balance only between plans that process different numbers of rows, which is why a very high row cost favours an index scan: this plan would have gone up by sixteen hundred while a sequential scan of the same table would have gone up by eight thousand.

## effective_cache_size

```console runnable
$ for e in 4MB 32MB 4GB; do printf 'effective_cache_size %s: ' $e; psql -tAq -c "set random_page_cost = 0.5" -c "set effective_cache_size = '$e'" -c "explain select sum(amount) from cn_t where cust <= 5" | sed -n '2s/^ *-> *//p'; done
effective_cache_size 4MB: Index Scan using cn_t_cust on cn_t  (cost=0.29..766.29 rows=2000 width=4)
effective_cache_size 32MB: Index Scan using cn_t_cust on cn_t  (cost=0.29..631.79 rows=2000 width=4)
effective_cache_size 4GB: Index Scan using cn_t_cust on cn_t  (cost=0.29..631.79 rows=2000 width=4)
```

The one setting here that is not a cost and is not per anything.

The table is eleven and a half megabytes. Told it has four megabytes of cache, the planner assumes a page it needs twice will have fallen out between the two reads and charges for both, and the index scan costs seven hundred and sixty-six. Told it has thirty-two megabytes, it assumes the second read is free and the cost drops to six hundred and thirty-two, where it stays no matter how much more cache you promise, because the whole table already fits.

It allocates nothing. It is a claim about how much memory the operating system and the server have between them for caching this data, and the usual advice is to set it to somewhere around half to three quarters of the machine's memory. Its only effect is to make index scans look cheaper, which is what it should do on a machine where the data really is cached.

## It is not only scans

```console runnable
$ psql -tAq -c "explain select c.name, sum(t.amount) from cn_c c join cn_t t on t.cust = c.cust where c.cust <= 20 group by c.name"
HashAggregate  (cost=4046.29..4046.48 rows=19 width=20)
  Group Key: c.name
  ->  Hash Join  (cost=8.84..4008.29 rows=7600 width=16)
        Hash Cond: (t.cust = c.cust)
        ->  Seq Scan on cn_t t  (cost=0.00..3470.00 rows=200000 width=8)
        ->  Hash  (cost=8.61..8.61 rows=19 width=16)
              ->  Index Scan using cn_c_pkey on cn_c c  (cost=0.27..8.61 rows=19 width=16)
                    Index Cond: (cust <= 20)
```

```console runnable
$ psql -tAq -c "set random_page_cost = 1.1" -c "explain select c.name, sum(t.amount) from cn_c c join cn_t t on t.cust = c.cust where c.cust <= 20 group by c.name"
HashAggregate  (cost=1892.20..1892.39 rows=19 width=20)
  Group Key: c.name
  ->  Nested Loop  (cost=0.57..1854.20 rows=7600 width=16)
        ->  Index Scan using cn_c_pkey on cn_c c  (cost=0.27..2.81 rows=19 width=16)
              Index Cond: (cust <= 20)
        ->  Index Scan using cn_t_cust on cn_t t  (cost=0.29..93.44 rows=400 width=8)
              Index Cond: (cust = c.cust)
```

The same query, one setting, two different join methods.

At the default, the planner reads the whole table once and builds a hash table: four thousand and forty-six. At one and one tenth, it runs nineteen index scans on the big table, one per customer: eighteen hundred and ninety-two. The nested loop was always available and always needed the same nineteen index descents; all that changed is what the planner thinks a descent costs. [[the-planner-inside]]

This is the biggest practical effect of the setting. A server left at the spinning-disk default on solid-state storage will choose sequential scans and hash joins for queries that should be using indexes, and it will do it quietly, because every one of those plans is a perfectly reasonable plan for the storage the planner was told about.

## One tablespace at a time

Both page costs can be set for a single tablespace, which is what you want when one set of tables is on different storage from another.

```console runnable
$ for o in "set (random_page_cost = 1.0)" "reset (random_page_cost)"; do psql -tAq -c "alter tablespace pg_default $o" -c "select 'pg_default options: ' || coalesce(array_to_string(spcoptions, ' '), 'none') from pg_tablespace where spcname = 'pg_default'" -c "explain select sum(amount) from cn_t where cust <= 5" | sed -n '1p;3s/^ *-> *//p'; done
pg_default options: random_page_cost=1.0
Index Scan using cn_t_cust on cn_t  (cost=0.29..1228.29 rows=2000 width=4)
pg_default options: none
Bitmap Heap Scan on cn_t  (cost=23.80..1596.69 rows=2000 width=4)
```

The option sits in the tablespace catalog, it applies to every table in that tablespace, and a session setting has no say in it. Reset removes it.

## The parallel costs

A different table, because parallelism is switched off per table on all the others in this lesson.

```console runnable
$ psql -tAq -c "set client_min_messages = warning" -c "drop table if exists cn_p" -c "create table cn_p (id bigint generated always as identity primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into cn_p (amount, note) select (g % 1000) + 1, 'row ' || g from generate_series(1, 200000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) cn_p" -c "select 'prewarmed ' || pg_prewarm('cn_p') || ' pages'" -c "select relpages || ' pages, and min_parallel_table_scan_size is ' || current_setting('min_parallel_table_scan_size') from pg_class where relname = 'cn_p'"
prewarmed 1274 pages
1274 pages, and min_parallel_table_scan_size is 8MB
```

Ten megabytes, which is over the floor, so a parallel plan will be considered.

```console runnable
$ for p in 1000 0; do printf 'parallel_setup_cost %s\n' $p; psql -tAq -c "set parallel_setup_cost = $p" -c "explain select sum(amount) from cn_p"; done
parallel_setup_cost 1000
Aggregate  (cost=3774.00..3774.01 rows=1 width=8)
  ->  Seq Scan on cn_p  (cost=0.00..3274.00 rows=200000 width=4)
parallel_setup_cost 0
Finalize Aggregate  (cost=2744.80..2744.81 rows=1 width=8)
  ->  Gather  (cost=2744.59..2744.80 rows=2 width=8)
        Workers Planned: 1
        ->  Partial Aggregate  (cost=2744.59..2744.60 rows=1 width=8)
              ->  Parallel Seq Scan on cn_p  (cost=0.00..2450.47 rows=117647 width=4)
```

At the default the plan is serial. With the setup charge removed, the same query gets a Gather over a Parallel Seq Scan and the cost drops from three thousand seven hundred and seventy-four to two thousand seven hundred and forty-four.

Those two numbers are the whole decision. Splitting the scan saves about a thousand, and the setup charge is a thousand, so at the default there is nothing left over and the planner keeps the plan it already had. The charge is there because starting a worker is real work, and it is what stops the planner using parallelism on queries where the saving is small.

The other parallel setting is per row, charged on every row a worker ships back to the leader. It is a tenth, which is ten times the ordinary row cost, and it is why parallelism is chosen for aggregates, which send one row back per worker, far more often than for queries that return their rows to the client.

## MySQL

MySQL has the same idea and keeps the numbers in two tables rather than in settings.

```console runnable
$ mysql learner -N -B --raw -e "select concat(cost_name, ' = ', coalesce(cost_value, 'not set'), ', default ', default_value) from mysql.server_cost order by cost_name; select concat(engine_name, ' ', cost_name, ' = ', coalesce(cost_value, 'not set'), ', default ', default_value) from mysql.engine_cost order by cost_name"
disk_temptable_create_cost = not set, default 20
disk_temptable_row_cost = not set, default 0.5
key_compare_cost = not set, default 0.05
memory_temptable_create_cost = not set, default 1
memory_temptable_row_cost = not set, default 0.1
row_evaluate_cost = not set, default 0.1
default io_block_read_cost = not set, default 1
default memory_block_read_cost = not set, default 0.25
```

Two tables because some of the costs belong to the server and some to the storage engine. A null value means use the default, and the default column is there in the same row.

The engine costs are the page costs: reading a block from disk is one, reading one that is already in the buffer pool is a quarter. The server costs are the per-row and per-comparison numbers, plus four for temporary tables, which exist because a MySQL plan that groups or sorts without an index builds one.

```console runnable
$ mysql learner -N -B --raw -e "drop table if exists cn_m; create table cn_m (id int unsigned not null auto_increment primary key, cust int not null, amount int not null, note varchar(40) not null, key cn_m_cust (cust)) engine=innodb; set session cte_max_recursion_depth = 200000; insert into cn_m (cust, amount, note) with recursive s (n) as (select 1 union all select n + 1 from s where n < 200000) select ((n * 7919) % 500) + 1, (n % 1000) + 1, concat('row ', n) from s; analyze table cn_m"
learner.cn_m	analyze	status	OK
```

```console runnable
$ mysql learner -N -B --raw -e "explain format=tree select count(*) from cn_m where cust = 7"
-> Aggregate: count(0)  (cost=80.3 rows=1)
    -> Covering index lookup on cn_m using cn_m_cust (cust=7)  (cost=40.3 rows=400)
```

The cost is on each node of the tree format, and the arithmetic is as short as PostgreSQL's: the lookup reads four hundred rows for forty, and the aggregate above it adds four hundred rows at the row evaluation cost of a tenth.

Changing one is an UPDATE and a flush.

```console runnable
$ for v in 1 null; do mysql learner -N -B --raw -e "update mysql.server_cost set cost_value = $v where cost_name = 'row_evaluate_cost'; flush optimizer_costs; select concat('row_evaluate_cost = ', coalesce(cost_value, 'not set')) from mysql.server_cost where cost_name = 'row_evaluate_cost'"; mysql learner -N -B --raw -e "explain format=tree select count(*) from cn_m where cust = 7"; done
row_evaluate_cost = 1
-> Aggregate: count(0)  (cost=440 rows=1)
    -> Covering index lookup on cn_m using cn_m_cust (cust=7)  (cost=400 rows=400)

row_evaluate_cost = not set
-> Aggregate: count(0)  (cost=80.3 rows=1)
    -> Covering index lookup on cn_m using cn_m_cust (cust=7)  (cost=40.3 rows=400)
```

Ten times the row cost and ten times both figures. Then a null value puts it back.

Two differences from PostgreSQL are worth keeping. The change is server-wide, not per session, so there is no equivalent of trying a value for one query. And it takes effect on the flush rather than on the UPDATE, which means a cost table edited without the flush is a change that has not happened yet.

## SQLite

SQLite has no cost settings at all.

```console runnable
$ mkdir -p /home/learner/lab/cn-probe && rm -f /home/learner/lab/cn-probe/cn.db && sqlite3 /home/learner/lab/cn-probe/cn.db "create table t (id integer primary key, cust int not null, amount int not null); with recursive s (n) as (select 1 union all select n + 1 from s where n < 200000) insert into t select n, ((n * 7919) % 500) + 1, (n % 1000) + 1 from s; create index t_cust on t (cust); analyze;" && sqlite3 /home/learner/lab/cn-probe/cn.db "select tbl || ' | ' || idx || ' | ' || stat from sqlite_stat1 order by idx"
t | t_cust | 200000 400
```

What it has is the one statistics row per index from the previous lessons, and a cost model with the numbers built in. There is no page cost to tell it that your storage is fast, and no row cost to tell it that your rows are wide.

```console runnable
$ sqlite3 /home/learner/lab/cn-probe/cn.db "explain query plan select sum(amount) from t where cust <= 20" && sqlite3 /home/learner/lab/cn-probe/cn.db "explain query plan select sum(amount) from t not indexed where cust <= 20"
QUERY PLAN
`--SEARCH t USING INDEX t_cust (cust<?)
QUERY PLAN
`--SCAN t
```

So the only lever is per query. The first plan uses the index because the statistics say an equality on that column matches four hundred rows out of two hundred thousand. The second says NOT INDEXED, which tells the planner it may not use any index on that table, and it scans.

There is also an INDEXED BY form that names the index the planner must use. Both are the SQLite answer to a plan you disagree with: not a setting that changes how it costs plans, but an instruction for one query.

## What to take from this

A cost is five settings multiplied by counts. A sequential scan is pages times the page cost plus rows times the row cost, and you can check it by hand.

The units are arbitrary. Halving every setting halves every cost and changes nothing, so what a plan is sensitive to is the ratios.

random_page_cost over seq_page_cost is the ratio that matters. The default four to one describes a spinning disk, one and one tenth to one describes solid-state storage, and the value decides bitmap scans against index scans and hash joins against nested loops.

Lowering it is not free. Measure the plan it gives you: an index scan can touch five times the buffers of the bitmap scan it replaced and still cost less in the model.

The cpu costs rarely flip a plan, because every plan pays them on the same rows. They tip plans that process different numbers of rows.

effective_cache_size is not a cost and allocates nothing. It tells the planner how much of the data it may assume is cached, and its only effect is to make index scans cheaper.

Both page costs can be set per tablespace, which is how one server describes two kinds of storage.

parallel_setup_cost is what the parallel plan has to beat, and parallel_tuple_cost is charged per row shipped to the leader, which is why aggregates go parallel and large result sets do not.

MySQL keeps the same constants in mysql.server_cost and mysql.engine_cost, changed by an UPDATE and a FLUSH OPTIMIZER_COSTS, server-wide rather than per session.

SQLite has no cost settings. The only levers are the statistics and the per-query NOT INDEXED and INDEXED BY forms.

```quiz
id: cn-q1
question: A table has 1470 pages and 200000 rows. What is the cost of a sequential scan of it at the default settings?
options:
  - text: 3470, the pages at one each plus the rows at a hundredth each
    correct: true
  - text: 1470, the pages at one each
    why: The per-row cost is charged as well, and here it is larger than the page cost.
  - text: 2000, the rows at a hundredth each
    why: The pages are charged too; the scan has to read them.
  - text: It depends on how much of the table is cached
    why: The cost model has no idea what is cached. That is what effective_cache_size claims on its behalf, and it does not change a sequential scan's cost.
explain: Pages times seq_page_cost plus rows times cpu_tuple_cost. For a sequential scan with no condition, that is the whole formula.
```

```quiz
id: cn-q2
question: Every cost setting is halved. What happens to the plan?
options:
  - text: Nothing changes except that every cost is half as large
    correct: true
  - text: Sequential scans become more attractive
    why: Nothing becomes more attractive, because every alternative was scaled by the same factor.
  - text: Index scans become more attractive
    why: Same reason. Scaling everything changes no ratio.
  - text: The planner refuses settings below the defaults
    why: Any non-negative value is accepted.
explain: The units are arbitrary. Only the ratios between the settings affect which plan wins.
```

```quiz
id: cn-q3
question: What does random_page_cost of 4 say?
options:
  - text: Reading a page the storage was not expecting costs four times reading the next one in order
    correct: true
  - text: Four pages are read at a time
    why: It is a price per page, not a count.
  - text: A random page read takes four milliseconds
    why: The units are arbitrary and relative to seq_page_cost, not milliseconds.
  - text: An index scan may fetch at most four pages per row
    why: It caps nothing. It is a multiplier in a cost formula.
explain: It is a price relative to seq_page_cost, which is one. Four to one describes a spinning disk, and solid-state storage is much closer to one.
```

```quiz
id: cn-q4
question: On solid-state storage, which change has the same effect on plans as lowering random_page_cost?
options:
  - text: Raising seq_page_cost by the same factor
    correct: true
  - text: Lowering cpu_tuple_cost
    why: That changes the per-row charge, which both plans pay on their own row counts; it is a different lever.
  - text: Raising effective_cache_size
    why: It makes index scans cheaper, but through the page-fetch estimate rather than the page price, and it stops helping once the data fits.
  - text: Lowering parallel_setup_cost
    why: That only decides whether a parallel plan is worth starting.
explain: Only the ratio of the two page costs matters, so lowering one and raising the other do the same thing.
```

```quiz
id: cn-q5
question: You lower random_page_cost and the plan becomes an index scan that reads five times as many buffers as the bitmap scan it replaced. What does that tell you?
options:
  - text: The model now underprices this plan, and the measurement is the thing to believe
    correct: true
  - text: The buffer counters are measuring something unrelated to cost
    why: They measure the work the plan did, which is exactly what a cost is supposed to predict.
  - text: The new plan is faster because the cost is lower
    why: The cost is a prediction. A plan that touches five times the buffers is doing more work, whatever the prediction said.
  - text: The table needs a vacuum
    why: Nothing here is about visibility or bloat.
explain: A cost is a prediction and the buffers are a measurement. A very low random page cost buys plans the model prices below what they really do.
```

```quiz
id: cn-q6
question: What does effective_cache_size do?
options:
  - text: Tells the planner how much data it may assume is cached, which makes index scans look cheaper
    correct: true
  - text: Reserves that much memory for caching table pages
    why: It allocates nothing. The server's own cache is shared_buffers.
  - text: Caps the memory a single query may use
    why: That is work_mem, and it is a different setting with a different job.
  - text: Sets the size of the operating system page cache
    why: It only describes what the planner may assume about it.
explain: It is an input to the formula that estimates how many page fetches an index scan really needs, and it stops mattering once the data fits inside it.
```

```quiz
id: cn-q7
question: A query over a ten megabyte table is not parallel, and setting parallel_setup_cost to 0 makes it parallel and drops the cost by a thousand. What was happening?
options:
  - text: Splitting the scan saved about what the setup charge costs, so there was nothing left over
    correct: true
  - text: The table was below the size floor for parallelism
    why: It is above the floor, which is why a parallel plan was costed at all.
  - text: The server had no worker processes free
    why: The plan is chosen by cost at planning time; a shortage of workers at run time is a different thing.
  - text: Aggregates cannot be parallel at the default settings
    why: They are the most common parallel plan. The setup charge was the only obstacle here.
explain: A parallel plan has to beat the serial one by more than parallel_setup_cost. Here the saving and the charge were about the same size.
```

```quiz
id: cn-q8
question: How do you tell PostgreSQL that one set of tables lives on faster storage than another?
options:
  - text: Put them in their own tablespace and set its page cost options
    correct: true
  - text: Set random_page_cost per table with ALTER TABLE
    why: There is no per-table page cost. The per-object level is the tablespace.
  - text: Set it per session before querying those tables
    why: A session setting applies to every table the session touches, including the ones on the other storage.
  - text: PostgreSQL works it out from the file system
    why: It measures nothing about the storage. Every page cost is something you told it.
explain: ALTER TABLESPACE takes seq_page_cost and random_page_cost, which apply to every table in that tablespace and override the session value.
```

```quiz
id: cn-q9
question: Where are the equivalent constants in MySQL, and what makes a change to one take effect?
options:
  - text: In mysql.server_cost and mysql.engine_cost, after FLUSH OPTIMIZER_COSTS
    correct: true
  - text: In the my.cnf file, after a restart
    why: They are rows in tables, not configuration file settings, though a restart would also pick them up.
  - text: In session variables, immediately
    why: There is no session-level cost constant in MySQL; the change is server-wide.
  - text: In information_schema.optimizer_costs, after ANALYZE TABLE
    why: No such view, and ANALYZE TABLE recollects statistics rather than costs.
explain: The two tables hold the server costs and the storage engine costs, a null value means use the default, and the flush is what makes the server reread them.
```

```mistakes
- claim: A cost of three thousand means three thousand milliseconds, or pages, or rows.
  reality: It means three thousand times whatever one sequential page read costs. The units are arbitrary and only ratios matter.
- claim: Lowering random_page_cost makes queries faster.
  reality: It makes index scans look cheaper, which changes which plan is chosen. Whether the new plan is faster is a separate question you measure.
- claim: random_page_cost below one is a reasonable setting for fast storage.
  reality: It says a random page costs less than the page beside it, which no storage does. Values between one and one tenth and two are the ones people defend.
- claim: effective_cache_size reserves memory.
  reality: It allocates nothing. It is a claim about how much of the data the planner may assume is cached.
- claim: The cpu cost settings are a good way to change a plan.
  reality: Every plan pays them on its own rows, so they shift costs without usually changing the choice. The page cost ratio is the lever.
- claim: The cost settings only affect which scan is used.
  reality: They decide join methods too, and a server left at the spinning-disk default will prefer hash joins over nested loops with index lookups.
- claim: Cost settings can be set per table.
  reality: The page costs can be set per tablespace, and everything else is per session or server-wide.
- claim: A parallel plan is used whenever the table is big enough.
  reality: It also has to beat the serial plan by more than parallel_setup_cost, and every row shipped to the leader is charged at parallel_tuple_cost.
- claim: jit_above_cost is a cost of doing the compilation.
  reality: It is a threshold. A plan whose cost is above it gets compiled, which is why a bad estimate can turn compilation on for a query that does not need it.
- claim: Changing a MySQL cost table takes effect on the UPDATE.
  reality: It takes effect on FLUSH OPTIMIZER_COSTS, and until then the server is still using the old values.
```

## Practice

```task
id: cn-the-cost-of-a-scan
title: The cost of a scan
folder: /home/learner/lab/cn-lab/one
goal: |
  Reproduce a sequential scan's cost from the settings and the catalog.

  Create a table xn_a with 100000 rows and four columns, an identity primary key, a cust column holding the row number modulo 500 plus one, an amount column holding the row number modulo 1000 plus one, and a note column holding twenty letter x characters. Set parallel_workers to 0, switch autovacuum off on the table, and vacuum analyze it.

  Write the table's page count from the class catalog to pages.txt.

  Run explain on a select of every row and every column, and write the scan node's total cost, the number after the two dots, to explain-cost.txt.

  Then compute that same cost from the catalog and the settings, as the page count times seq_page_cost plus the row count times cpu_tuple_cost, rounded to two decimal places, and write it to computed.txt.

  Finally run explain on a count of the rows where note equals the text nope, and write the scan node's total cost to filter-cost.txt.
setup: |
  rm -f pages.txt explain-cost.txt computed.txt filter-cost.txt
hints:
  - The catalog columns are relpages and reltuples, and current_setting returns a setting as text.
  - The scan node is the second line of the plan for the count, because the aggregate is the first.
checks:
  - name: the page count
    run: cd /home/learner/lab/cn-lab/one && test -s pages.txt && cat pages.txt
    expect: |
      834
  - name: the cost the planner printed
    run: cd /home/learner/lab/cn-lab/one && test -s explain-cost.txt && cat explain-cost.txt
    expect: |
      1834.00
  - name: the same cost computed by hand
    run: cd /home/learner/lab/cn-lab/one && test -s computed.txt && cat computed.txt
    expect: |
      1834.00
  - name: and the filter adds one operator per row
    run: cd /home/learner/lab/cn-lab/one && test -s filter-cost.txt && cat filter-cost.txt
    expect: |
      2084.00
solution: |
  cd /home/learner/lab/cn-lab/one
  rm -f pages.txt explain-cost.txt computed.txt filter-cost.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xn_a" -c "create table xn_a (id bigint generated always as identity primary key, cust int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xn_a (cust, amount, note) select (g % 500) + 1, (g % 1000) + 1, repeat('x', 20) from generate_series(1, 100000) g" -c "vacuum (analyze) xn_a"
  psql -tAq -c "select relpages from pg_class where relname = 'xn_a'" > pages.txt
  psql -tAq -c "explain select * from xn_a" | sed -E 's/.*\.\.([0-9.]+) rows.*/\1/' > explain-cost.txt
  psql -tAq -c "select (relpages * current_setting('seq_page_cost')::numeric + reltuples * current_setting('cpu_tuple_cost')::numeric)::numeric(10,2) from pg_class where relname = 'xn_a'" > computed.txt
  psql -tAq -c "explain select count(*) from xn_a where note = 'nope'" | sed -nE '2s/.*\.\.([0-9.]+) rows.*/\1/p' > filter-cost.txt
```

```task
id: cn-flip-a-plan
title: Flip a plan
folder: /home/learner/lab/cn-lab/two
goal: |
  Change one setting and record the plan it chose on each side of the change.

  Create a table xn_b with 200000 rows and four columns, an identity primary key, a cust column holding the row number times 7919 modulo 500 plus one so that the values are scattered, an amount column holding the row number modulo 1000 plus one, and a note column holding twenty letter x characters. Set parallel_workers to 0, switch autovacuum off on the table, index the cust column, collect statistics with a target of 10000, and prewarm the table and the index.

  Run explain on a sum of amount over the rows where cust is 5 or less, with random_page_cost at its default of 4, and write the scan node's name to node-default.txt and its total cost to cost-default.txt. The name is the part of the line before the word on or using, with no trailing space.

  Then run the same query with random_page_cost set to 0.5 and write the new scan node's name to node-low.txt and its total cost to cost-low.txt.
setup: |
  rm -f node-default.txt cost-default.txt node-low.txt cost-low.txt
hints:
  - The scan node is the second line of the plan, below the aggregate.
  - One sed can strip the arrow from the front and another the table name from the back.
checks:
  - name: the default plan
    run: cd /home/learner/lab/cn-lab/two && test -s node-default.txt && cat node-default.txt
    expect: |
      Bitmap Heap Scan
  - name: and its cost
    run: cd /home/learner/lab/cn-lab/two && test -s cost-default.txt && cat cost-default.txt
    expect: |
      1801.63
  - name: the plan a cheap random page gives
    run: cd /home/learner/lab/cn-lab/two && test -s node-low.txt && cat node-low.txt
    expect: |
      Index Scan
  - name: and its cost
    run: cd /home/learner/lab/cn-lab/two && test -s cost-low.txt && cat cost-low.txt
    expect: |
      661.79
solution: |
  cd /home/learner/lab/cn-lab/two
  rm -f node-default.txt cost-default.txt node-low.txt cost-low.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xn_b" -c "create table xn_b (id bigint generated always as identity primary key, cust int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xn_b (cust, amount, note) select ((g * 7919) % 500) + 1, (g % 1000) + 1, repeat('x', 20) from generate_series(1, 200000) g" -c "create index xn_b_cust on xn_b (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xn_b" -c "select pg_prewarm('xn_b') + pg_prewarm('xn_b_cust')"
  psql -tAq -c "set random_page_cost = 4" -c "explain select sum(amount) from xn_b where cust <= 5" | sed -n '2s/^ *-> *//p' > p-default.txt
  psql -tAq -c "set random_page_cost = 0.5" -c "explain select sum(amount) from xn_b where cust <= 5" | sed -n '2s/^ *-> *//p' > p-low.txt
  sed -E 's/ (on|using) .*//' p-default.txt > node-default.txt
  sed -E 's/ (on|using) .*//' p-low.txt > node-low.txt
  sed -E 's/.*\.\.([0-9.]+) rows.*/\1/' p-default.txt > cost-default.txt
  sed -E 's/.*\.\.([0-9.]+) rows.*/\1/' p-low.txt > cost-low.txt
```

```task
id: cn-the-parallel-charge
title: The parallel charge
folder: /home/learner/lab/cn-lab/three
goal: |
  Find out what the setup charge is holding back.

  Create a table xn_c with 200000 rows and three columns, an identity primary key, an amount column holding the row number modulo 1000 plus one, and a note column holding twenty letter x characters. Switch autovacuum off on the table, leave parallelism alone, collect statistics with a target of 10000, and prewarm the table.

  Run explain on a sum of amount over the whole table and write the name of the top node, the part of the line before the cost, to top-default.txt.

  Then run the same query with parallel_setup_cost set to 0 and write the name of the new top node to top-zero.txt, the number of workers the plan says it planned to workers.txt, and the top node's total cost to cost-zero.txt.
setup: |
  rm -f top-default.txt top-zero.txt workers.txt cost-zero.txt
hints:
  - The worker count is on its own line of the plan, under the Gather.
  - Strip from the space before the opening bracket of the cost to the end of the line.
checks:
  - name: the serial plan
    run: cd /home/learner/lab/cn-lab/three && test -s top-default.txt && cat top-default.txt
    expect: |
      Aggregate
  - name: the plan with no setup charge
    run: cd /home/learner/lab/cn-lab/three && test -s top-zero.txt && cat top-zero.txt
    expect: |
      Finalize Aggregate
  - name: one worker was planned
    run: cd /home/learner/lab/cn-lab/three && test -s workers.txt && cat workers.txt
    expect: |
      1
  - name: and it costs less than the serial plan
    run: cd /home/learner/lab/cn-lab/three && test -s cost-zero.txt && cat cost-zero.txt
    expect: |
      3137.81
solution: |
  cd /home/learner/lab/cn-lab/three
  rm -f top-default.txt top-zero.txt workers.txt cost-zero.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xn_c" -c "create table xn_c (id bigint generated always as identity primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into xn_c (amount, note) select (g % 1000) + 1, repeat('x', 20) from generate_series(1, 200000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xn_c" -c "select pg_prewarm('xn_c')"
  psql -tAq -c "explain select sum(amount) from xn_c" | sed -n '1s/ *(cost.*//p' > top-default.txt
  psql -tAq -c "set parallel_setup_cost = 0" -c "explain select sum(amount) from xn_c" | sed -n '1s/ *(cost.*//p' > top-zero.txt
  psql -tAq -c "set parallel_setup_cost = 0" -c "explain select sum(amount) from xn_c" | sed -nE 's/.*Workers Planned: ([0-9]+)/\1/p' > workers.txt
  psql -tAq -c "set parallel_setup_cost = 0" -c "explain select sum(amount) from xn_c" | sed -nE '1s/.*\.\.([0-9.]+) rows.*/\1/p' > cost-zero.txt
```
