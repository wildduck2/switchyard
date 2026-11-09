---
id: the-join-nodes
title: "The join nodes"
summary: "Three ways to join two tables, and PostgreSQL picks one. This lesson runs the same join as a hash join, a merge join and a nested loop, measures all three in pages, and then reads the variants: the semi and anti joins, the outer joins, the memoized inner side, the hash that spills and the merge that has to sort first."
minutes: 50
objectives:
  - Tell a nested loop, a hash join and a merge join apart in a plan
  - Say what each one needs from its inputs and what it costs here
  - Force each of the three and compare them in buffers
  - Read the semi, anti, outer and full join variants, and the word Right
  - Recognise Memoize, Materialize and a multi-batch hash
  - Map the three onto MySQL and SQLite
sources:
  - title: "PostgreSQL planner method configuration"
    url: https://www.postgresql.org/docs/18/runtime-config-query.html#RUNTIME-CONFIG-QUERY-ENABLE
  - title: "PostgreSQL EXPLAIN"
    url: https://www.postgresql.org/docs/18/sql-explain.html
resources:
  - kind: reference
    title: "MySQL hash joins"
    url: https://dev.mysql.com/doc/refman/8.4/en/hash-joins.html
  - kind: reference
    title: "SQLite the query planner"
    url: https://www.sqlite.org/optoverview.html
---

There are three ways to join two tables, and that is the whole list. Everything a plan prints above a join is one of them, dressed for a particular kind of join.

A nested loop takes each row from one side and looks up the matching rows on the other. A hash join builds a hash table from one side and probes it with the other. A merge join walks both sides at once in key order. The planner costs all three and prints the winner, and this lesson is about recognising which one you got and why.

## The tables

Two hundred thousand orders, two thousand customers, two hundred thousand references with one per order, and a tiny table of four bands to join on an inequality later.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists jn_o" -c "drop table if exists jn_c" -c "drop table if exists jn_x" -c "drop table if exists jn_r" -c "create table jn_c (id int primary key, region text not null, name text not null) with (parallel_workers = 0)" -c "insert into jn_c select g, (array['north','south','east','west'])[(g % 4) + 1], 'customer ' || g from generate_series(1, 2000) g" -c "create table jn_o (id bigint generated always as identity primary key, cust int not null, st text not null, amount numeric(10,2) not null, note text not null) with (parallel_workers = 0)" -c "insert into jn_o (cust, st, amount, note) select (g % 2000) + 1, (array['new','open','held','done','void'])[(g % 5) + 1], ((g % 10000) / 100.0)::numeric(10,2), 'note for row ' || g from generate_series(1, 200000) g" -c "create index jn_o_cu on jn_o (cust)" -c "create table jn_x (id bigint primary key, ref text not null) with (parallel_workers = 0)" -c "insert into jn_x select g, 'ref ' || g from generate_series(1, 200000) g" -c "create table jn_r (lo numeric(10,2) not null, hi numeric(10,2) not null, band text not null) with (parallel_workers = 0)" -c "insert into jn_r values (0, 24.99, 'low'), (25, 49.99, 'mid'), (50, 74.99, 'high'), (75, 99.99, 'top')" -c "set default_statistics_target = 10000" -c "vacuum (analyze) jn_c" -c "vacuum (analyze) jn_o" -c "vacuum (analyze) jn_x" -c "vacuum (analyze) jn_r" && psql -tAq -c "select 'jn_o ' || count(*) || ' orders in ' || (pg_relation_size('jn_o') / 8192) || ' pages' from jn_o" -c "select 'jn_c ' || count(*) || ' customers in ' || (pg_relation_size('jn_c') / 8192) || ' pages' from jn_c" -c "select 'jn_x ' || count(*) || ' references in ' || (pg_relation_size('jn_x') / 8192) || ' pages' from jn_x" -c "select pg_prewarm('jn_o') + pg_prewarm('jn_o_cu') + pg_prewarm('jn_o_pkey') + pg_prewarm('jn_c') + pg_prewarm('jn_c_pkey') + pg_prewarm('jn_x') + pg_prewarm('jn_x_pkey') + pg_prewarm('jn_r') || ' pages prewarmed'"
jn_o 200000 orders in 1869 pages
jn_c 2000 customers in 13 pages
jn_x 200000 references in 1273 pages
4435 pages prewarmed
```

## The hash join

The default for joining a large table to a small one.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_o o join jn_c c on c.id = o.cust" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=182
  ->  Hash Join (actual rows=200000.00 loops=1)
        Hash Cond: (o.cust = c.id)
        Buffers: shared hit=182
        ->  Index Only Scan using jn_o_cu on jn_o o (actual rows=200000.00 loops=1)
              Heap Fetches: 0
              Index Searches: 1
              Buffers: shared hit=169
        ->  Hash (actual rows=2000.00 loops=1)
              Buckets: 2048  Batches: 1  Memory Usage: 87kB
              Buffers: shared hit=13
              ->  Seq Scan on jn_c c (actual rows=2000.00 loops=1)
                    Buffers: shared hit=13
```

Read the bottom first. The `Hash` node scanned the small table and built a hash table from it, reporting the buckets, the batch count and the memory it used. The `Hash Join` above then read the large table and probed that hash table once per row.

The build side is always the second child, which is the one printed last. That is worth memorising, because it reverses the usual reading: in a hash join the node printed second runs first, and the planner chose the small table for it on purpose, since the hash table has to fit in memory.

`Hash Cond` is the equality the hash was built on. A hash join can only serve equality; there is no such thing as a hash join on a range.

## The nested loop

Give the planner a tiny outer side and it stops hashing anything.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_c c join jn_o o on o.cust = c.id where c.id between 1 and 3" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=10
  ->  Nested Loop (actual rows=300.00 loops=1)
        Buffers: shared hit=10
        ->  Index Only Scan using jn_c_pkey on jn_c c (actual rows=3.00 loops=1)
              Index Cond: ((id >= 1) AND (id <= 3))
              Heap Fetches: 0
              Index Searches: 1
              Buffers: shared hit=3
        ->  Index Only Scan using jn_o_cu on jn_o o (actual rows=100.00 loops=3)
              Index Cond: (cust = c.id)
              Heap Fetches: 0
              Index Searches: 3
              Buffers: shared hit=7
```

Three customers, and the inner node ran three times, which is what `loops=3` says. The inner side is an index-only scan whose condition mentions the outer row, and that is the signature of a nested loop: an `Index Cond` that refers to a column of the other table.

A nested loop costs one index descent per outer row, so it wins when the outer side is small and loses badly when it is not. The whole join here is ten pages.

## The merge join

Give the planner two inputs that already arrive in the same order and it will walk them in step.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_o o join jn_x x on x.id = o.id" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=1100
  ->  Merge Join (actual rows=200000.00 loops=1)
        Merge Cond: (o.id = x.id)
        Buffers: shared hit=1100
        ->  Index Only Scan using jn_o_pkey on jn_o o (actual rows=200000.00 loops=1)
              Heap Fetches: 0
              Index Searches: 1
              Buffers: shared hit=550
        ->  Index Only Scan using jn_x_pkey on jn_x x (actual rows=200000.00 loops=1)
              Heap Fetches: 0
              Index Searches: 1
              Buffers: shared hit=550
```

Both sides are index-only scans of a primary key, so both arrive sorted by the join key, and the merge join reads them in parallel the way you would merge two sorted lists by hand. No hash table, no memory, no per-row lookup: eleven hundred pages for two hundred thousand matched rows.

`Merge Cond` is the equality the two orders agree on. A merge join also needs the keys to be sortable, which every ordinary type is, and it has one more requirement that shows up later in this lesson: if a side is not already sorted, it has to sort it first.

## The same join, three ways

The three plans above are three different queries. Here is one query as all three, which is the comparison that makes the cost model concrete. Start with the hash join from earlier at one hundred and eighty-two pages, then take the hash join away.

```console runnable
$ psql -tAq -c "set enable_hashjoin = off" -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_o o join jn_c c on c.id = o.cust" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=177
  ->  Merge Join (actual rows=200000.00 loops=1)
        Merge Cond: (o.cust = c.id)
        Buffers: shared hit=177
        ->  Index Only Scan using jn_o_cu on jn_o o (actual rows=200000.00 loops=1)
              Heap Fetches: 0
              Index Searches: 1
              Buffers: shared hit=169
        ->  Index Only Scan using jn_c_pkey on jn_c c (actual rows=2000.00 loops=1)
              Heap Fetches: 0
              Index Searches: 1
              Buffers: shared hit=8
```

A merge join at one hundred and seventy-seven pages, over the same two index-only scans. Now take the merge join away too.

```console runnable
$ psql -tAq -c "set enable_hashjoin = off" -c "set enable_mergejoin = off" -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_o o join jn_c c on c.id = o.cust" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=4014
  ->  Nested Loop (actual rows=200000.00 loops=1)
        Buffers: shared hit=4014
        ->  Seq Scan on jn_c c (actual rows=2000.00 loops=1)
              Buffers: shared hit=13
        ->  Index Only Scan using jn_o_cu on jn_o o (actual rows=100.00 loops=2000)
              Index Cond: (cust = c.id)
              Heap Fetches: 0
              Index Searches: 2000
              Buffers: shared hit=4001
```

A nested loop at four thousand and fourteen pages. The index searches line is the reason: two thousand descents of the orders index, one per customer, against the single scan the other two plans did.

One hundred and eighty-two, one hundred and seventy-seven, four thousand and fourteen. The planner picked the hash join, the merge join was within three per cent of it, and the nested loop was twenty-two times worse. Those three numbers are the whole argument, and the switches are how you get them: they are a diagnostic, not a setting to leave turned off.

## Memoize

A nested loop over an outer side with repeated values gets help.

```console runnable
$ psql -tAq -c "set enable_hashjoin = off" -c "set enable_mergejoin = off" -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_o o join jn_c c on c.id = o.cust where o.amount > 99" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=2068
  ->  Nested Loop (actual rows=1980.00 loops=1)
        Buffers: shared hit=2068
        ->  Seq Scan on jn_o o (actual rows=1980.00 loops=1)
              Filter: (amount > '99'::numeric)
              Rows Removed by Filter: 198020
              Buffers: shared hit=1869
        ->  Memoize (actual rows=1.00 loops=1980)
              Cache Key: o.cust
              Cache Mode: logical
              Hits: 1881  Misses: 99  Evictions: 0  Overflows: 0  Memory Usage: 11kB
              Buffers: shared hit=199
              ->  Index Only Scan using jn_c_pkey on jn_c c (actual rows=1.00 loops=99)
                    Index Cond: (id = o.cust)
                    Heap Fetches: 0
                    Index Searches: 99
                    Buffers: shared hit=199
```

The inner side ran one thousand nine hundred and eighty times but the index was searched only ninety-nine, because there are only ninety-nine distinct customers among those orders and a `Memoize` node cached the result of each lookup. `Hits` and `Misses` are exactly that, and `Evictions` would be non-zero if the cache had run out of memory.

A nested loop with a memoized inner side is much cheaper than its loop count suggests, which is why the planner will sometimes choose one where you expect a hash join.

## A join with no equality

Join on a range and two of the three methods are gone.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_o o join jn_r r on o.amount between r.lo and r.hi" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=1870
  ->  Nested Loop (actual rows=200000.00 loops=1)
        Join Filter: ((o.amount >= r.lo) AND (o.amount <= r.hi))
        Rows Removed by Join Filter: 600000
        Buffers: shared hit=1870
        ->  Seq Scan on jn_o o (actual rows=200000.00 loops=1)
              Buffers: shared hit=1869
        ->  Materialize (actual rows=4.00 loops=200000)
              Storage: Memory  Maximum Storage: 17kB
              Buffers: shared hit=1
              ->  Seq Scan on jn_r r (actual rows=4.00 loops=1)
                    Buffers: shared hit=1
```

There is no `Hash Cond` and no `Merge Cond`, only a `Join Filter`, which is the condition evaluated for every pair of rows the loop produces. Four bands times two hundred thousand orders is eight hundred thousand pairs tested to return two hundred thousand, and the rejected ones are counted on the line below.

The `Materialize` node under the inner side is the loop remembering the four rows rather than scanning the little table two hundred thousand times. It appears whenever the inner side is cheap to store and expensive to repeat.

A cross join is the same node with nothing to filter on.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_c c cross join jn_r r" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=14
  ->  Nested Loop (actual rows=8000.00 loops=1)
        Buffers: shared hit=14
        ->  Seq Scan on jn_c c (actual rows=2000.00 loops=1)
              Buffers: shared hit=13
        ->  Materialize (actual rows=4.00 loops=2000)
              Storage: Memory  Maximum Storage: 17kB
              Buffers: shared hit=1
              ->  Seq Scan on jn_r r (actual rows=4.00 loops=1)
                    Buffers: shared hit=1
```

## Semi and anti joins

An `EXISTS` is not a join that returns the matching rows; it is a join that stops at the first match.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_c c where exists (select 1 from jn_o o where o.cust = c.id and o.amount > 99)" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=1882
  ->  Hash Right Semi Join (actual rows=99.00 loops=1)
        Hash Cond: (o.cust = c.id)
        Buffers: shared hit=1882
        ->  Seq Scan on jn_o o (actual rows=1980.00 loops=1)
              Filter: (amount > '99'::numeric)
              Rows Removed by Filter: 198020
              Buffers: shared hit=1869
        ->  Hash (actual rows=2000.00 loops=1)
              Buckets: 2048  Batches: 1  Memory Usage: 87kB
              Buffers: shared hit=13
              ->  Seq Scan on jn_c c (actual rows=2000.00 loops=1)
                    Buffers: shared hit=13
```

`Semi Join` is that stop-at-the-first-match. Ninety-nine customers have an order over ninety-nine, and the join produced ninety-nine rows rather than the one thousand nine hundred and eighty it would have produced as an ordinary join.

`NOT EXISTS` gets the mirror image.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_c c where not exists (select 1 from jn_o o where o.cust = c.id and o.amount > 99)" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=1882
  ->  Hash Right Anti Join (actual rows=1901.00 loops=1)
        Hash Cond: (o.cust = c.id)
        Buffers: shared hit=1882
        ->  Seq Scan on jn_o o (actual rows=1980.00 loops=1)
              Filter: (amount > '99'::numeric)
              Rows Removed by Filter: 198020
              Buffers: shared hit=1869
        ->  Hash (actual rows=2000.00 loops=1)
              Buckets: 2048  Batches: 1  Memory Usage: 87kB
              Buffers: shared hit=13
              ->  Seq Scan on jn_c c (actual rows=2000.00 loops=1)
                    Buffers: shared hit=13
```

One thousand nine hundred and one, which is the two thousand customers less the ninety-nine. An anti join emits the outer rows that found nothing, and it is the shape to look for whenever a query asks for what is missing.

Both of these say `Right`, which is the next section.

## Outer joins, and the word Right

A left join keeps every row of the left table whether or not it matched.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_c c left join jn_o o on o.cust = c.id and o.st = 'void'" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=1882
  ->  Hash Right Join (actual rows=41600.00 loops=1)
        Hash Cond: (o.cust = c.id)
        Buffers: shared hit=1882
        ->  Seq Scan on jn_o o (actual rows=40000.00 loops=1)
              Filter: (st = 'void'::text)
              Rows Removed by Filter: 160000
              Buffers: shared hit=1869
        ->  Hash (actual rows=2000.00 loops=1)
              Buckets: 2048  Batches: 1  Memory Usage: 87kB
              Buffers: shared hit=13
              ->  Seq Scan on jn_c c (actual rows=2000.00 loops=1)
                    Buffers: shared hit=13
```

The plan says `Hash Right Join` for a query that said left join, and nothing is wrong. The planner put the orders on the probe side and the customers in the hash table, which swaps the two inputs, so the join that preserves the customers is now preserving its right-hand input and the node name says so.

Read it as a fact about the plan, not about your query: `Right` means the preserved side is the one the plan put second, and `Left` means it is the one the plan put first. The same applies to the semi and anti joins above.

The row count is worth checking too. Forty-one thousand six hundred is forty thousand matched orders plus the one thousand six hundred customers with no cancelled order at all, each of which appears once with nulls.

A full join preserves both sides.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_c c full join jn_r r on c.region = r.band" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=14
  ->  Hash Full Join (actual rows=2004.00 loops=1)
        Hash Cond: (c.region = r.band)
        Buffers: shared hit=14
        ->  Seq Scan on jn_c c (actual rows=2000.00 loops=1)
              Buffers: shared hit=13
        ->  Hash (actual rows=4.00 loops=1)
              Buckets: 1024  Batches: 1  Memory Usage: 9kB
              Buffers: shared hit=1
              ->  Seq Scan on jn_r r (actual rows=4.00 loops=1)
                    Buffers: shared hit=1
```

Two thousand and four rows for two thousand customers and four bands, none of which matched anything. `Hash Full Join` is the only hash join that has to remember which rows of the hash table were never probed, since those are the ones it emits at the end.

## When the hash does not fit

The hash table has to live in memory. When it will not, the join splits into batches.

```console runnable
$ psql -tAq -c "set enable_mergejoin = off" -c "set work_mem = '64kB'" -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_o o join jn_x x on x.id = o.id" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=3142, temp read=1356 written=1356
  ->  Hash Join (actual rows=200000.00 loops=1)
        Hash Cond: (o.id = x.id)
        Buffers: shared hit=3142, temp read=1356 written=1356
        ->  Seq Scan on jn_o o (actual rows=200000.00 loops=1)
              Buffers: shared hit=1869
        ->  Hash (actual rows=200000.00 loops=1)
              Buckets: 16384  Batches: 32  Memory Usage: 374kB
              Buffers: shared hit=1273, temp written=647
              ->  Seq Scan on jn_x x (actual rows=200000.00 loops=1)
                    Buffers: shared hit=1273
```

`Batches: 32` means the build side was divided into thirty-two pieces: PostgreSQL wrote thirty-one of them to temporary files, kept one in memory, and then made a pass over the probe side for each. The `temp read` and `temp written` counts are that traffic, and they are the same counters a spilling sort reports.

Thirty-two batches cost one thousand three hundred and fifty-six blocks of temporary file reads that the single-batch plan did not pay. The setting that decides this is the working memory per operation, which has its own lesson in [[configuration]]; in a plan, any batch count above one is the signal.

## When the merge has to sort

A merge join needs sorted inputs. When an index cannot supply the order, the sort goes in the plan.

```console runnable
$ psql -tAq -c "set enable_hashjoin = off" -c "set enable_nestloop = off" -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_o o join jn_x x on x.id = o.cust + 0" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=187, temp read=442 written=444
  ->  Merge Join (actual rows=200000.00 loops=1)
        Merge Cond: (x.id = ((o.cust + 0)))
        Buffers: shared hit=187, temp read=442 written=444
        ->  Index Only Scan using jn_x_pkey on jn_x x (actual rows=2001.00 loops=1)
              Heap Fetches: 0
              Index Searches: 1
              Buffers: shared hit=9
        ->  Materialize (actual rows=200000.00 loops=1)
              Storage: Memory  Maximum Storage: 20kB
              Buffers: shared hit=178, temp read=442 written=444
              ->  Sort (actual rows=200000.00 loops=1)
                    Sort Key: ((o.cust + 0))
                    Sort Method: external merge  Disk: 3536kB
                    Buffers: shared hit=178, temp read=442 written=444
                    ->  Index Only Scan using jn_o_cu on jn_o o (actual rows=200000.00 loops=1)
                          Heap Fetches: 0
                          Index Searches: 1
                          Buffers: shared hit=169
```

The join key on one side is an expression, so no index is in that order and the planner put a `Sort` under the merge join, which spilled to disk at three and a half megabytes. That sort is the price of the merge join, and it is why the method usually only wins when both sides come out of an index already in the right order.

Two other things in this plan are worth a look. The `Materialize` above the sort is there because a merge join sometimes has to re-read a run of equal keys on the inner side, and materialising is cheaper than rewinding a sort. And the index-only scan on the other side produced two thousand and one rows out of two hundred thousand, because a merge join stops as soon as one of its inputs runs out of keys; the join key only reaches two thousand, so the scan read one row past it and gave up.

## Three tables

Two joins, and the plan is a tree of them.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from jn_o o join jn_c c on c.id = o.cust join jn_x x on x.id = o.id where c.region = 'north'" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=3155
  ->  Hash Join (actual rows=50000.00 loops=1)
        Hash Cond: (x.id = o.id)
        Buffers: shared hit=3155
        ->  Seq Scan on jn_x x (actual rows=200000.00 loops=1)
              Buffers: shared hit=1273
        ->  Hash (actual rows=50000.00 loops=1)
              Buckets: 65536  Batches: 1  Memory Usage: 2466kB
              Buffers: shared hit=1882
              ->  Hash Join (actual rows=50000.00 loops=1)
                    Hash Cond: (o.cust = c.id)
                    Buffers: shared hit=1882
                    ->  Seq Scan on jn_o o (actual rows=200000.00 loops=1)
                          Buffers: shared hit=1869
                    ->  Hash (actual rows=500.00 loops=1)
                          Buckets: 1024  Batches: 1  Memory Usage: 26kB
                          Buffers: shared hit=13
                          ->  Seq Scan on jn_c c (actual rows=500.00 loops=1)
                                Filter: (region = 'north'::text)
                                Rows Removed by Filter: 1500
                                Buffers: shared hit=13
```

The inner hash join matched orders to the five hundred northern customers and its fifty thousand rows became the build side of the outer hash join, which then probed with the references table. Hash tables can be built from the output of another join; that is what the second `Hash` node is doing with two and a half megabytes.

The join order is the planner's decision and it is a separate decision from the join method. With three tables there are a handful of orders to consider, with ten there are too many to enumerate, and that is what the genetic query optimizer threshold is for.

## MySQL

MySQL has two of the three. There is no merge join.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 200000; drop table if exists jn_mo; drop table if exists jn_mc; drop table if exists jn_ms; create table jn_mc (id int primary key, region varchar(8) not null, name varchar(40) not null) engine = innodb; insert into jn_mc with recursive s (n) as (select 1 union all select n + 1 from s where n < 2000) select n, elt((n % 4) + 1, 'north', 'south', 'east', 'west'), concat('customer ', n) from s; create table jn_mo (id int primary key auto_increment, cust int not null, st varchar(8) not null, amount decimal(10,2) not null, index jn_mo_cu (cust)) engine = innodb; insert into jn_mo (cust, st, amount) with recursive s (n) as (select 1 union all select n + 1 from s where n < 100000) select (n % 2000) + 1, elt((n % 5) + 1, 'new', 'open', 'held', 'done', 'void'), ((n % 10000) / 100.0) from s; create table jn_ms (st varchar(8) not null, label varchar(20) not null) engine = innodb; insert into jn_ms values ('new','just arrived'),('open','being worked'),('held','waiting'),('done','finished'),('void','cancelled'); analyze table jn_mo, jn_mc, jn_ms;" | tail -3
learner.jn_mo	analyze	status	OK
learner.jn_mc	analyze	status	OK
learner.jn_ms	analyze	status	OK
```

The tree format is the one to use for joins; the costs are left out here because the row estimates come from sampled index statistics and move slightly between runs. A nested loop is spelled out in full:

```console runnable
$ mysql learner -N -B --raw -e "explain format=tree select count(*) from jn_mo o join jn_mc c on c.id = o.cust where c.id between 1 and 3" | sed -E 's/ +[(]cost=[^)]*[)]//'
-> Aggregate: count(0)
    -> Nested loop inner join
        -> Filter: (c.id between 1 and 3)
            -> Covering index range scan on c using PRIMARY over (1 <= id <= 3)
        -> Covering index lookup on o using jn_mo_cu (cust=c.id)
```

And since 8.0.18 there is a hash join, which appears when no index can serve the join condition.

```console runnable
$ mysql learner -N -B --raw -e "explain format=tree select count(*) from jn_mo o join jn_ms s on s.st = o.st" | sed -E 's/ +[(]cost=[^)]*[)]//'
-> Aggregate: count(0)
    -> Inner hash join (o.st = s.st)
        -> Table scan on o
        -> Hash
            -> Table scan on s
```

`Inner hash join` names the condition and the `Hash` node below it is the build side, exactly as in PostgreSQL. What MySQL does not have is the merge join, so a join between two large tables with no usable index is a hash join or nothing.

Outer joins are spelled the way you wrote them.

```console runnable
$ mysql learner -N -B --raw -e "explain format=tree select count(*) from jn_mc c left join jn_mo o on o.cust = c.id and o.st = 'void'" | sed -E 's/ +[(]cost=[^)]*[)]//'
-> Aggregate: count(0)
    -> Nested loop left join
        -> Covering index scan on c using PRIMARY
        -> Filter: (o.st = 'void')
            -> Index lookup on o using jn_mo_cu (cust=c.id)
```

## SQLite

SQLite has one join method. Every join is a nested loop.

```console runnable
$ rm -f /home/learner/lab/jn.db && sqlite3 /home/learner/lab/jn.db "create table c (id integer primary key, name text); create table o (id integer primary key, cust int, amount real); insert into c select value, 'customer ' || value from generate_series(1, 2000); insert into o select value, (value % 2000) + 1, (value % 10000) / 100.0 from generate_series(1, 100000); create index o_cu on o (cust); analyze;" && sqlite3 /home/learner/lab/jn.db "explain query plan select count(*) from o join c on c.id = o.cust;" && echo "--" && sqlite3 /home/learner/lab/jn.db "explain query plan select count(*) from o join c on c.id = o.cust where c.id between 1 and 3;" && echo "--" && sqlite3 /home/learner/lab/jn.db "explain query plan select count(*) from o join c on c.id = o.cust where o.amount > 99;"
QUERY PLAN
|--SCAN c
`--SEARCH o USING COVERING INDEX o_cu (cust=?)
--
QUERY PLAN
|--SEARCH c USING INTEGER PRIMARY KEY (rowid>? AND rowid<?)
`--SEARCH o USING COVERING INDEX o_cu (cust=?)
--
QUERY PLAN
|--SCAN c
`--SEARCH o USING INDEX o_cu (cust=?)
```

Read the plan as the loop nesting: the first line is the outer table and each line below it runs once per row of the line above. A join is fast in SQLite when the inner table has an index on the join column, and slow when it does not, and there is no hash join or merge join to fall back on.

## What to take from this

A `Nested Loop` runs the inner side once per outer row. Its signature is an index condition that mentions a column of the other table, and its cost is the loop count times a lookup.

A `Hash Join` builds a hash table from the second child and probes it with the first. It serves equality only, and the build side has to fit in memory or it splits into batches.

A `Merge Join` walks two sorted inputs in step. It is cheap when both sides come out of an index in the right order and carries a sort when they do not.

`Memoize` caches the inner side of a nested loop and makes the loop count misleading in your favour. Compare `Hits` with `Misses` before concluding anything from the loops.

`Materialize` stores a small inner result so the loop does not rescan it.

`Join Filter` means there was no equality to join on, and its removed-rows line counts the pairs that were tested and thrown away.

`Semi Join` stops at the first match and `Anti Join` emits the rows with no match. `Right` in any of these names means the preserved or tested side is the one the plan put second, which is a fact about the plan and not about your query.

The switches turn each method off so you can see what the others cost. Use them to learn what the planner was choosing between, and never leave one off in a session that matters.

MySQL has nested loops and, since 8.0.18, hash joins, and no merge join. SQLite has nested loops only.

```quiz
id: jn-q1
question: In a hash join, which child is the build side?
options:
  - text: The second one, printed last
    correct: true
    why: It is scanned first and loaded into the hash table before the other side is read.
  - text: The first one, printed directly under the join
    why: That is the probe side, read second.
  - text: Whichever is larger
    why: The planner picks the smaller one, because it has to fit in memory.
  - text: Whichever has an index
    why: A hash join does not need an index on either side.
explain: Printed order and execution order disagree here, which is why the hash join is the usual example of it.
```

```quiz
id: jn-q2
question: Which join method can serve a condition that is not an equality?
options:
  - text: The nested loop
    correct: true
    why: It tests the condition as a join filter for every pair the loop produces.
  - text: The hash join
    why: A hash table can only answer equality.
  - text: The merge join
    why: Walking two sorted inputs in step only works for equality on the sort key.
  - text: All three
    why: Two of them are equality-only.
explain: A range or inequality join is a nested loop with a join filter, every time.
```

```quiz
id: jn-q3
question: A plan says Nested Loop with loops=200000 on the inner side but Index Searches is 2000. What explains it?
options:
  - text: A Memoize node cached the lookups, so only the distinct keys reached the index
    correct: true
    why: Its hits and misses lines give the exact split.
  - text: The inner side was never executed for most rows
    why: Never executed is printed in place of the measurements, and loops would not be counted.
  - text: The loop count is an estimate
    why: With ANALYZE it is a measurement.
  - text: The index was scanned once and cached in the buffer pool
    why: Caching changes hits and reads, not the number of searches.
explain: Memoize is the one node that makes a large loop count cheap.
```

```quiz
id: jn-q4
question: Your query says LEFT JOIN and the plan says Hash Right Join. What happened?
options:
  - text: The planner swapped the two inputs, so the preserved side is now the second one
    correct: true
    why: The node name describes the plan's layout, not the text you wrote.
  - text: The query was rewritten into a right join and the results will differ
    why: The results are identical; only the build and probe sides changed places.
  - text: A right join was faster so the planner chose different semantics
    why: Semantics are never the planner's to choose.
  - text: The join condition was reversed
    why: Reversing an equality changes nothing.
explain: Left and Right in a node name tell you which child is preserved, nothing more.
```

```quiz
id: jn-q5
question: What does Batches 32 on a Hash node mean?
options:
  - text: The build side did not fit in memory and was split into thirty-two pieces written to temporary files
    correct: true
    why: The probe side is then read once per batch, and temp read and written count the traffic.
  - text: The join ran thirty-two times
    why: That would be a loop count, on the join node.
  - text: Thirty-two hash buckets were used
    why: Buckets are reported separately on the same line.
  - text: Thirty-two rows collided in one bucket
    why: Collisions are not reported.
explain: Any batch count above one means the hash spilled, and points at the working memory setting.
```

```quiz
id: jn-q6
question: Why does a merge join sometimes have a Sort node under it?
options:
  - text: Because that side does not arrive in the join key order and a merge needs both sides sorted
    correct: true
    why: An index in the right order removes the sort; an expression key guarantees it.
  - text: Because the query asked for an ordering
    why: An order by sort would be above the join, not under it.
  - text: Because the merge join sorts its output
    why: Its output order is inherited from its inputs.
  - text: Because the planner could not estimate the row count
    why: Estimates do not add nodes.
explain: Sorted inputs are the merge join's one requirement, and the sort is what it costs when they are not.
```

```quiz
id: jn-q7
question: What is a Semi Join?
options:
  - text: A join that stops at the first match and emits the outer row once
    correct: true
    why: It is what an EXISTS subquery becomes.
  - text: A join that returns half the rows
    why: The name is about matching, not about volume.
  - text: A join that is missing a condition
    why: That is a cross join.
  - text: An outer join with the nulls removed
    why: An outer join with nulls removed is an inner join.
explain: Semi and anti joins are the plan's names for EXISTS and NOT EXISTS.
```

```quiz
id: jn-q8
question: Which join methods does MySQL 8.4 have?
options:
  - text: Nested loop and hash join
    correct: true
    why: The hash join arrived in 8.0.18 and there is no merge join.
  - text: All three
    why: There is no merge join.
  - text: Nested loop only
    why: That is SQLite.
  - text: Hash join and merge join
    why: The nested loop is the one it has always had.
explain: With no merge join, a large join with no usable index is a hash join or nothing.
```

```quiz
id: jn-q9
question: What is the Materialize node under the inner side of a nested loop doing?
options:
  - text: Storing a small inner result so the loop does not rescan the table for every outer row
    correct: true
    why: It appears when the inner side is cheap to store and expensive to repeat.
  - text: Writing the join output to a temporary file
    why: It stores an input, not an output, and here it stored it in memory.
  - text: Forcing the inner side to be evaluated once
    why: A subquery evaluated once in advance is an InitPlan.
  - text: Caching the lookups by key
    why: That is Memoize, which is keyed; Materialize is not.
explain: Materialize stores the whole input; Memoize stores a result per key. Both appear under nested loops.
```

```mistakes
- text: Reading a hash join from the top down and thinking the first child runs first.
  fix: The build side is the second child and it runs first. Read a hash join bottom up.
- text: Concluding that a nested loop is a bad plan because it has a large loop count.
  fix: Check for a Memoize node and compare its hits with its misses before judging the loop.
- text: Expecting a hash join for a range condition.
  fix: Hash and merge joins serve equality only. A range join is a nested loop with a join filter.
- text: Treating Hash Right Join on a left join as a bug.
  fix: The word describes which child the plan preserved, not the SQL you wrote.
- text: Ignoring a batch count above one.
  fix: It means the hash spilled to temporary files. Look at the working memory setting.
- text: Leaving a planner switch off after an experiment.
  fix: They exist to show you the alternative. A session with one off is not the server you are tuning.
- text: Assuming a merge join is free because it needs no memory.
  fix: It needs sorted inputs. If an index cannot supply them, the sort is in the plan and it can spill.
- text: Reading a semi join's row count as the number of matching rows in the inner table.
  fix: A semi join emits one outer row per match found, and stops looking after the first.
- text: Comparing join methods by their time on a warm cache.
  fix: Compare the buffer counts. They are the same on every machine.
- text: Trying to force a join order with the planner switches.
  fix: They choose methods, not orders. The order is a separate decision with its own settings.
```

## Practice

```task
id: jn-three-plans-for-one-join
title: Three plans for one join
folder: /home/learner/lab/jn-lab/one
goal: |
  Make the planner produce all three join methods for one query and compare what they read.

  Create a table xj_c of 1000 customers with an integer identity as the primary key and a name, and a table xj_o of 50000 orders with an identity primary key, a cust column holding the row number modulo 1000 plus one, and an amount holding the row number modulo 100 as a numeric with two decimal places. Set parallel_workers to 0 on both, index cust, collect statistics with a target of 10000, and prewarm both tables and all three indexes.

  Measure a count of the rows of the join of the two tables on the customer identity with explain (analyze, costs off, timing off, summary off), and write the name of the join node to hash.txt. Measure the same statement with the hash join switched off and write the node name to merge.txt. Measure it once more with the merge join switched off as well and write the node name to loop.txt, and the loop count of its inner node to loops.txt.
setup: |
  rm -f hash.txt merge.txt loop.txt loops.txt
hints:
  - The switches are session settings, so they have to be set in the same psql invocation as the explain.
  - The loop count is the loops field of the second child of the nested loop.
checks:
  - name: the planner's own choice
    run: cd /home/learner/lab/jn-lab/one && test -s hash.txt && cat hash.txt
    expect: |
      Hash Join
  - name: with the hash join gone
    run: cd /home/learner/lab/jn-lab/one && test -s merge.txt && cat merge.txt
    expect: |
      Merge Join
  - name: with both gone
    run: cd /home/learner/lab/jn-lab/one && test -s loop.txt && cat loop.txt
    expect: |
      Nested Loop
  - name: one pass of the inner side per customer
    run: cd /home/learner/lab/jn-lab/one && test -s loops.txt && cat loops.txt
    expect: |
      1000
solution: |
  cd /home/learner/lab/jn-lab/one
  rm -f hash.txt merge.txt loop.txt loops.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xj_o" -c "drop table if exists xj_c" -c "create table xj_c (id int generated always as identity primary key, name text not null) with (parallel_workers = 0)" -c "insert into xj_c (name) select 'customer ' || g from generate_series(1, 1000) g" -c "create table xj_o (id bigint generated always as identity primary key, cust int not null, amount numeric(10,2) not null) with (parallel_workers = 0)" -c "insert into xj_o (cust, amount) select (g % 1000) + 1, (g % 100)::numeric(10,2) from generate_series(1, 50000) g" -c "create index xj_o_cu on xj_o (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xj_c" -c "vacuum (analyze) xj_o" -c "select pg_prewarm('xj_c') + pg_prewarm('xj_c_pkey') + pg_prewarm('xj_o') + pg_prewarm('xj_o_pkey') + pg_prewarm('xj_o_cu')"
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from xj_o o join xj_c c on c.id = o.cust" | grep -o "Hash Join" | head -1 > hash.txt
  psql -tAq -c "set enable_hashjoin = off" -c "explain (analyze, costs off, timing off, summary off) select count(*) from xj_o o join xj_c c on c.id = o.cust" | grep -o "Merge Join" | head -1 > merge.txt
  psql -tAq -c "set enable_hashjoin = off" -c "set enable_mergejoin = off" -c "explain (analyze, costs off, timing off, summary off) select count(*) from xj_o o join xj_c c on c.id = o.cust" > p3.txt
  grep -o "Nested Loop" p3.txt | head -1 > loop.txt
  grep -oE "loops=[0-9]+" p3.txt | tail -1 | sed 's/.*=//' > loops.txt
```

```task
id: jn-semi-and-anti
title: Semi and anti
folder: /home/learner/lab/jn-lab/two
goal: |
  Produce the two join nodes that an EXISTS and a NOT EXISTS turn into, and check their row counts against each other.

  Create a table xj_d of 500 customers with an integer identity as the primary key and a name, and a table xj_e of 20000 orders with an identity primary key, a cust column holding the row number modulo 500 plus one, and a st column holding one of new, open, held, done and void chosen by the row number modulo five. Set parallel_workers to 0 on both, index cust, collect statistics with a target of 10000, and prewarm everything.

  Write to semi.txt the last two words of the join node name of a count of the customers for which an order with a status of void exists, and the actual row count of that node to semirows.txt. Write to anti.txt the last two words of the join node name of a count of the customers for which no such order exists, and its actual row count to antirows.txt. Finally write to total.txt the two row counts added together as an integer.
setup: |
  rm -f semi.txt semirows.txt anti.txt antirows.txt total.txt
hints:
  - EXISTS becomes one of these node names and NOT EXISTS the other.
  - The two counts have to add up to the number of customers, since every customer is in exactly one of the two groups.
checks:
  - name: the node an EXISTS produces
    run: cd /home/learner/lab/jn-lab/two && test -s semi.txt && cat semi.txt
    expect: |
      Semi Join
  - name: the node a NOT EXISTS produces
    run: cd /home/learner/lab/jn-lab/two && test -s anti.txt && cat anti.txt
    expect: |
      Anti Join
  - name: one customer in five has a cancelled order
    run: cd /home/learner/lab/jn-lab/two && test -s semirows.txt && cat semirows.txt
    expect: |
      100.00
  - name: and the other four in five have none
    run: cd /home/learner/lab/jn-lab/two && test -s antirows.txt && test -s total.txt && cat antirows.txt total.txt
    expect: |
      400.00
      500
solution: |
  cd /home/learner/lab/jn-lab/two
  rm -f semi.txt semirows.txt anti.txt antirows.txt total.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xj_e" -c "drop table if exists xj_d" -c "create table xj_d (id int generated always as identity primary key, name text not null) with (parallel_workers = 0)" -c "insert into xj_d (name) select 'customer ' || g from generate_series(1, 500) g" -c "create table xj_e (id bigint generated always as identity primary key, cust int not null, st text not null) with (parallel_workers = 0)" -c "insert into xj_e (cust, st) select (g % 500) + 1, (array['new','open','held','done','void'])[(g % 5) + 1] from generate_series(1, 20000) g" -c "create index xj_e_cu on xj_e (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xj_d" -c "vacuum (analyze) xj_e" -c "select pg_prewarm('xj_d') + pg_prewarm('xj_d_pkey') + pg_prewarm('xj_e') + pg_prewarm('xj_e_pkey') + pg_prewarm('xj_e_cu')"
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from xj_d d where exists (select 1 from xj_e e where e.cust = d.id and e.st = 'void')" > p1.txt
  grep -o "Semi Join" p1.txt | head -1 > semi.txt
  grep "Semi Join" p1.txt | sed -E 's/.*actual rows=([0-9.]+) .*/\1/' > semirows.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from xj_d d where not exists (select 1 from xj_e e where e.cust = d.id and e.st = 'void')" > p2.txt
  grep -o "Anti Join" p2.txt | head -1 > anti.txt
  grep "Anti Join" p2.txt | sed -E 's/.*actual rows=([0-9.]+) .*/\1/' > antirows.txt
  A=$(cat semirows.txt); B=$(cat antirows.txt)
  psql -tAq -c "select ($A + $B)::int" > total.txt
```

```task
id: jn-the-hash-that-does-not-fit
title: The hash that does not fit
folder: /home/learner/lab/jn-lab/three
goal: |
  Show what happens to a hash join when the build side is larger than the memory it is allowed.

  Create two tables of 200000 rows each, xj_f and xj_g, both with a bigint id as the primary key and a text column holding the word row followed by the row number, both with parallel_workers set to 0. Collect statistics with a target of 10000 and prewarm both tables and both indexes.

  Measure a count of the rows of the join of the two tables on their identities with explain (analyze, costs off, timing off, summary off), the merge join switched off so that the plan is a hash join, and the working memory set to 64MB. Write the batch count of its Hash node to plenty.txt.

  Measure the same statement again with the working memory set to 64kB instead, and write the batch count to little.txt, the word yes to spill.txt if that plan's first buffers line mentions temporary blocks, and the word no to nospill.txt if the first plan's first buffers line does not.
setup: |
  rm -f plenty.txt little.txt spill.txt nospill.txt
hints:
  - The batch count is on the same line as the buckets and the memory usage.
  - A plan that spilled has the word temp on its buffers lines.
checks:
  - name: one batch when the memory is enough
    run: cd /home/learner/lab/jn-lab/three && test -s plenty.txt && cat plenty.txt
    expect: |
      1
  - name: more than one when it is not
    run: cd /home/learner/lab/jn-lab/three && test -s little.txt && awk '$1 > 1 {print "more than one"} $1 <= 1 {print "one"}' little.txt
    expect: |
      more than one
  - name: the small hash wrote temporary files
    run: cd /home/learner/lab/jn-lab/three && test -s spill.txt && cat spill.txt
    expect: |
      yes
  - name: the large one did not
    run: cd /home/learner/lab/jn-lab/three && test -s nospill.txt && cat nospill.txt
    expect: |
      no
solution: |
  cd /home/learner/lab/jn-lab/three
  rm -f plenty.txt little.txt spill.txt nospill.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xj_f" -c "drop table if exists xj_g" -c "create table xj_f (id bigint primary key, payload text not null) with (parallel_workers = 0)" -c "insert into xj_f select g, 'row ' || g from generate_series(1, 200000) g" -c "create table xj_g (id bigint primary key, payload text not null) with (parallel_workers = 0)" -c "insert into xj_g select g, 'row ' || g from generate_series(1, 200000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xj_f" -c "vacuum (analyze) xj_g" -c "select pg_prewarm('xj_f') + pg_prewarm('xj_f_pkey') + pg_prewarm('xj_g') + pg_prewarm('xj_g_pkey')"
  psql -tAq -c "set enable_mergejoin = off" -c "set work_mem = '64MB'" -c "explain (analyze, costs off, timing off, summary off) select count(*) from xj_f f join xj_g g on g.id = f.id" > p1.txt
  psql -tAq -c "set enable_mergejoin = off" -c "set work_mem = '64kB'" -c "explain (analyze, costs off, timing off, summary off) select count(*) from xj_f f join xj_g g on g.id = f.id" > p2.txt
  grep -oE "Batches: [0-9]+" p1.txt | head -1 | sed 's/.*: //' > plenty.txt
  grep -oE "Batches: [0-9]+" p2.txt | head -1 | sed 's/.*: //' > little.txt
  grep "Buffers:" p2.txt | head -1 | grep -q temp && echo yes > spill.txt
  grep "Buffers:" p1.txt | head -1 | grep -q temp || echo no > nospill.txt
```
