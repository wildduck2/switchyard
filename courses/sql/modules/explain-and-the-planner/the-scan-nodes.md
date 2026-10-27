---
id: the-scan-nodes
title: "The scan nodes"
summary: "Every plan starts at a scan, and PostgreSQL has a dozen of them. This lesson puts the four that matter against one table and measures each in pages: the sequential scan, the index scan, the index-only scan and the bitmap heap scan, with the bitmap combinations, the visibility map and the scan nodes that are not tables at all."
minutes: 50
objectives:
  - Tell the four main scan nodes apart by their line in the plan
  - Say what makes each one the cheapest, and prove it in buffers
  - Read heap blocks, heap fetches and the recheck condition
  - Recognise BitmapAnd and BitmapOr and say when combining indexes pays
  - Recognise the scan nodes that do not read a table
  - Map the four onto MySQL's access types and SQLite's plan words
sources:
  - title: "PostgreSQL using EXPLAIN"
    url: https://www.postgresql.org/docs/18/using-explain.html
  - title: "PostgreSQL index-only scans and covering indexes"
    url: https://www.postgresql.org/docs/18/indexes-index-only-scans.html
resources:
  - kind: reference
    title: "MySQL EXPLAIN join types"
    url: https://dev.mysql.com/doc/refman/8.4/en/explain-output.html#explain-join-types
  - kind: reference
    title: "SQLite EXPLAIN QUERY PLAN"
    url: https://www.sqlite.org/eqp.html
---

The bottom of every plan is a scan. Everything above it joins, sorts, groups or counts what a scan produced, so the scan is where the pages are read and where most of the cost usually is.

There are four scans worth knowing by heart. This lesson runs all four against one table, with the same data and the same cache, and compares them in pages rather than in milliseconds. The answers are not close: for one of the queries below, two of the plans differ by a factor of two hundred and sixty.

## The table

Two hundred thousand rows, three indexes besides the primary key, and everything pulled into the cache first so that no measurement below is paying for a cold read.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists sc_t" -c "create table sc_t (id bigint generated always as identity primary key, cust int not null, st text not null, amount numeric(10,2) not null, note text not null) with (parallel_workers = 0)" -c "insert into sc_t (cust, st, amount, note) select (g % 50) + 1, (array['new','open','held','done','void'])[(g % 5) + 1], ((g % 10000) / 100.0)::numeric(10,2), 'note for row ' || g from generate_series(1, 200000) g" -c "create index sc_t_cu on sc_t (cust)" -c "create index sc_t_st on sc_t (st)" -c "create index sc_t_am on sc_t (amount)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) sc_t" && psql -tAq -c "select count(*) || ' rows, ' || pg_size_pretty(pg_relation_size('sc_t')) || ' in ' || (pg_relation_size('sc_t') / 8192) || ' pages' from sc_t" -c "select pg_prewarm('sc_t') + pg_prewarm('sc_t_cu') + pg_prewarm('sc_t_st') + pg_prewarm('sc_t_am') + pg_prewarm('sc_t_pkey') || ' pages of the table and its four indexes prewarmed'"
200000 rows, 15 MB in 1869 pages
3318 pages of the table and its four indexes prewarmed
```

## The sequential scan

The simplest node there is, and the one you get when nothing else is possible.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from sc_t where note like '%777%'" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=1869
  ->  Seq Scan on sc_t (actual rows=560.00 loops=1)
        Filter: (note ~~ '%777%'::text)
        Rows Removed by Filter: 199440
        Buffers: shared hit=1869
```

A `Seq Scan` reads every page of the table from the first to the last, which is the eighteen hundred and sixty-nine here. A condition that no index can serve becomes a `Filter` on the scan, and the rows it rejects are counted on the line below it.

A sequential scan is not a failure. It is the cheapest plan whenever a large fraction of the table is wanted, because reading pages in order is the fastest thing a storage system does, and because an index that leads to most of the rows costs an index read on top of the table read.

## The index scan

The opposite case: one row, found by its key.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select cust, note from sc_t where id = 4242" | sed '/^Planning:/,$d'
Index Scan using sc_t_pkey on sc_t (actual rows=1.00 loops=1)
  Index Cond: (id = 4242)
  Index Searches: 1
  Buffers: shared hit=7
```

The node names the index it used. `Index Cond` is what it descended on, and the seven pages are a walk down the B-tree and the one heap page the row turned out to be on.

Seven pages against eighteen hundred and sixty-nine is the whole argument for indexes, and it is also the argument against using one for a large result: each row costs its own descent and its own heap page, so a thousand rows can be a thousand random page reads, which is worse than reading the table in order.

## The index-only scan

The same shape, with the heap left out.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from sc_t where cust = 7" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=7
  ->  Index Only Scan using sc_t_cu on sc_t (actual rows=4000.00 loops=1)
        Index Cond: (cust = 7)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=7
```

Four thousand rows and seven pages. The query asked for a count of rows matching a condition on `cust`, and `cust` is the indexed column, so everything the query needs is in the index and the table is never opened. `Heap Fetches: 0` is the node saying exactly that.

The catch is in the name: it is only possible when every column the query mentions is in the index, including the ones in the `WHERE` clause and the ones in the output.

## The bitmap heap scan

Ask for one more column and the same condition produces a different node.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select note from sc_t where cust = 7" | sed '/^Planning:/,$d'
Bitmap Heap Scan on sc_t (actual rows=4000.00 loops=1)
  Recheck Cond: (cust = 7)
  Heap Blocks: exact=1869
  Buffers: shared hit=1875
  ->  Bitmap Index Scan on sc_t_cu (actual rows=4000.00 loops=1)
        Index Cond: (cust = 7)
        Index Searches: 1
        Buffers: shared hit=6
```

Same index, same four thousand rows, two hundred and sixty-eight times the pages. The `note` column is not in the index, so the rows have to be fetched from the table, and four thousand rows spread evenly over the table means every page of it.

The node is a pair. The `Bitmap Index Scan` at the bottom reads the index and builds a bitmap of the pages that hold matching rows. The `Bitmap Heap Scan` above it then reads those pages in physical order, which is the whole point: a plain index scan would visit the same pages in index order, jumping backwards and forwards, while the bitmap sorts them first.

`Heap Blocks: exact=1869` is how many pages the bitmap named, and `Recheck Cond` is there because a bitmap can be approximate: when it holds too many pages to track row by row it keeps whole pages instead, those pages are reported as `lossy`, and every row on them is tested again. The [[the-other-index-types]] module has a scan where every block is lossy; here the bitmap fitted and nothing needed rechecking.

## The same query, three ways

The planner picks one of these. You can see the other two by turning the winner off.

```console runnable
$ psql -tAq -c "explain (costs off) select note from sc_t where id = 4242" -c "set enable_indexscan = off" -c "explain (costs off) select note from sc_t where id = 4242" -c "set enable_bitmapscan = off" -c "explain (costs off) select note from sc_t where id = 4242"
Index Scan using sc_t_pkey on sc_t
  Index Cond: (id = 4242)
Bitmap Heap Scan on sc_t
  Recheck Cond: (id = 4242)
  ->  Bitmap Index Scan on sc_t_pkey
        Index Cond: (id = 4242)
Seq Scan on sc_t
  Filter: (id = 4242)
```

Index scan, bitmap heap scan, sequential scan, in cost order for a query that returns one row. The switches are a debugging tool and not a configuration setting: what they are for is exactly this, seeing what the planner was choosing between.

## Two indexes at once

A bitmap of pages can be combined with another bitmap before the table is touched.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from sc_t where cust = 7 and st = 'open'" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=1911
  ->  Bitmap Heap Scan on sc_t (actual rows=4000.00 loops=1)
        Recheck Cond: ((cust = 7) AND (st = 'open'::text))
        Heap Blocks: exact=1869
        Buffers: shared hit=1911
        ->  BitmapAnd (actual rows=0.00 loops=1)
              Buffers: shared hit=42
              ->  Bitmap Index Scan on sc_t_cu (actual rows=4000.00 loops=1)
                    Index Cond: (cust = 7)
                    Index Searches: 1
                    Buffers: shared hit=6
              ->  Bitmap Index Scan on sc_t_st (actual rows=40000.00 loops=1)
                    Index Cond: (st = 'open'::text)
                    Index Searches: 1
                    Buffers: shared hit=36
```

`BitmapAnd` intersects the two bitmaps, so the heap scan only visits pages that both indexes agreed on. Here it bought nothing: the two conditions select the same four thousand rows, because in this table every row for that customer happens to have that status, so the second index scan read thirty-six pages to remove nothing.

That is the common case in real schemas too. Combining two indexes pays when the conditions are independent and each one is weakly selective on its own; when they are correlated the planner overestimates how much the second one removes. Correlated columns are what the extended statistics lesson later in this module is about.

The other combination is an or.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from sc_t where cust = 7 or st = 'void'" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=1910
  ->  Bitmap Heap Scan on sc_t (actual rows=44000.00 loops=1)
        Recheck Cond: ((cust = 7) OR (st = 'void'::text))
        Heap Blocks: exact=1869
        Buffers: shared hit=1910
        ->  BitmapOr (actual rows=0.00 loops=1)
              Buffers: shared hit=41
              ->  Bitmap Index Scan on sc_t_cu (actual rows=4000.00 loops=1)
                    Index Cond: (cust = 7)
                    Index Searches: 1
                    Buffers: shared hit=6
              ->  Bitmap Index Scan on sc_t_st (actual rows=40000.00 loops=1)
                    Index Cond: (st = 'void'::text)
                    Index Searches: 1
                    Buffers: shared hit=35
```

`BitmapOr` unions the bitmaps, which is how a query with an `OR` over two different columns uses an index at all. Without it the only plan would be a sequential scan.

## A bitmap that pays

The last one read every page. This one does not.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(note) from sc_t where amount < 30" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=746
  ->  Bitmap Heap Scan on sc_t (actual rows=60000.00 loops=1)
        Recheck Cond: (amount < '30'::numeric)
        Heap Blocks: exact=580
        Buffers: shared hit=746
        ->  Bitmap Index Scan on sc_t_am (actual rows=60000.00 loops=1)
              Index Cond: (amount < '30'::numeric)
              Index Searches: 1
              Buffers: shared hit=166
```

Sixty thousand rows, and the bitmap named only five hundred and eighty pages of the eighteen hundred and sixty-nine. The difference is physical: these rows are near each other in the table, so the pages holding them are a third of it. Whether a bitmap heap scan is cheap is decided by how the rows are laid out on disk, which is why the same plan over the same number of rows can be two hundred pages or two thousand.

## Backwards

An index can be walked from either end.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select id from sc_t order by id desc limit 1" | sed '/^Planning:/,$d'
Limit (actual rows=1.00 loops=1)
  Buffers: shared hit=4
  ->  Index Only Scan Backward using sc_t_pkey on sc_t (actual rows=1.00 loops=1)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=4
```

`Index Only Scan Backward` is what a descending order asks for, and with a limit above it the scan stops after one row. Four pages for the largest identity in a table of two hundred thousand rows.

## Heap fetches and the visibility map

The index-only scan has a condition nobody expects the first time. Here is a second table to show it.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists sc_u" -c "create table sc_u (id bigint generated always as identity primary key, cust int not null, amount numeric(10,2) not null) with (parallel_workers = 0)" -c "insert into sc_u (cust, amount) select (g % 50) + 1, (g % 100)::numeric(10,2) from generate_series(1, 20000) g" -c "create index sc_u_cu on sc_u (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) sc_u" && psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from sc_u where cust = 7" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=1 read=2
  ->  Index Only Scan using sc_u_cu on sc_u (actual rows=400.00 loops=1)
        Index Cond: (cust = 7)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=1 read=2
```

Zero heap fetches, as before. Now modify a tenth of the rows.

```console runnable
$ psql -q -c "update sc_u set amount = amount + 1 where id < 2000" && psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from sc_u where cust = 7" | sed '/^Planning:/,$d' | grep -E "Index Only|Heap Fetches|Buffers: shared"
  Buffers: shared hit=29
  ->  Index Only Scan using sc_u_cu on sc_u (actual rows=400.00 loops=1)
        Heap Fetches: 82
        Buffers: shared hit=29
```

Eighty-two heap fetches. The index does not know whether a row is visible to your transaction, so the index-only scan asks the visibility map, a tiny file with two bits per page. If a page is marked all-visible the scan trusts the index entry; if it is not, the scan has to open the page after all. Updating rows clears the bit on every page it touches.

```console runnable
$ psql -q -c "vacuum (analyze) sc_u" && psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from sc_u where cust = 7" | sed '/^Planning:/,$d' | grep -E "Index Only|Heap Fetches|Buffers: shared"
  Buffers: shared hit=3
  ->  Index Only Scan using sc_u_cu on sc_u (actual rows=400.00 loops=1)
        Heap Fetches: 0
        Buffers: shared hit=3
```

A vacuum sets the bits again and the scan is clean. That is the practical rule: an index-only scan on a table that is written to is only index-only in proportion to how recently it was vacuumed, and a plan with a large heap fetch count is a plan asking for a vacuum.

## The scans that are not tables

Four more node names, for completeness, because they turn up in plans and look alarming until you know them.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select cust from sc_t where ctid = '(0,1)'" | sed '/^Planning:/,$d'
Tid Scan on sc_t (actual rows=1.00 loops=1)
  TID Cond: (ctid = '(0,1)'::tid)
  Buffers: shared hit=1
```

A `Tid Scan` goes straight to a physical row location. It is what you get from a condition on `ctid`, and it reads exactly one page.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select * from generate_series(1, 5) g" -c "explain (analyze, costs off, timing off, summary off, buffers off) select * from (values (1, 'a'), (2, 'b')) as v (n, t)"
Function Scan on generate_series g (actual rows=5.00 loops=1)
Values Scan on "*VALUES*" (actual rows=2.00 loops=1)
```

A `Function Scan` is a set-returning function in the from clause, and a `Values Scan` is a literal list of rows. Neither reads a table, which is why neither reports a buffer count.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) with c as materialized (select cust, count(*) n from sc_t group by cust) select * from c where n > 0 union all select * from c where n < 0" | sed '/^Planning:/,$d' | grep -E "Scan|Aggregate|Append"
Append (actual rows=50.00 loops=1)
    ->  GroupAggregate (actual rows=50.00 loops=1)
          ->  Index Only Scan using sc_t_cu on sc_t (actual rows=200000.00 loops=1)
  ->  CTE Scan on c (actual rows=50.00 loops=1)
  ->  CTE Scan on c c_1 (actual rows=0.00 loops=1)
```

A `CTE Scan` reads the result of a common table expression that was materialised. Note the shape: the aggregate ran once, and the two scans above read the stored result, one of them finding nothing.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from sc_t tablesample system (1) repeatable (42)" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=15
  ->  Sample Scan on sc_t (actual rows=1605.00 loops=1)
        Sampling: system ('1'::real) REPEATABLE ('42'::double precision)
        Buffers: shared hit=15
```

A `Sample Scan` is `TABLESAMPLE`. The system method picks whole pages at random, which is why one per cent of the pages produced sixteen hundred rows rather than two thousand; `REPEATABLE` fixes the seed so the same rows come back.

## MySQL

MySQL has the same ideas under a vocabulary of its own. The column the optimizer calls the access type is the equivalent of the node name.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 100000; drop table if exists sc_m; create table sc_m (id int primary key auto_increment, cust int not null, st varchar(8) not null, note text not null, index sc_m_cu (cust), index sc_m_st (st)) engine = innodb; insert into sc_m (cust, st, note) with recursive s (n) as (select 1 union all select n + 1 from s where n < 50000) select (n % 50) + 1, elt((n % 5) + 1, 'new', 'open', 'held', 'done', 'void'), concat('note for row ', n) from s; analyze table sc_m;" | tail -1; mysql learner -N -B -e "explain select count(*) from sc_m; explain select note from sc_m where id = 42; explain select count(*) from sc_m where cust = 7; explain select count(*) from sc_m where cust between 7 and 9; explain select note from sc_m where note like '%777%';" | awk -F'\t' '{print $5 "|" $7 "|" $12}'
learner.sc_m	analyze	status	OK
index|sc_m_cu|Using index
const|PRIMARY|NULL
ref|sc_m_cu|Using index
range|sc_m_cu|Using where; Using index
ALL|NULL|Using where
```

The five rows are a full index scan, a primary key lookup, a non-unique index lookup, a range scan over an index, and a full table scan. `const` is the fastest access type there is, a unique index lookup the optimizer can treat as a constant. `ALL` is the sequential scan. The thing to notice is `Using index` in the extra column: that is MySQL's index-only scan, and it is the one piece of information that is not in the access type.

MySQL has no bitmap scan, so the combining this lesson showed with `BitmapAnd` and `BitmapOr` has only a partial equivalent, the index merge, which is reported as an access type of its own and is used far more rarely.

## SQLite

SQLite prints one word for the distinction that matters most.

```console runnable
$ cd /home/learner/lab/ea-probe && for q in "select count(*) from ea_s" "select note from ea_s where id = 42" "select count(*) from ea_s where cust = 7" "select note from ea_s where cust = 7" "select note from ea_s order by note"; do sqlite3 ea.db "explain query plan $q" | tail -n +2; done
`--SCAN ea_s USING COVERING INDEX ea_s_cu
`--SEARCH ea_s USING INTEGER PRIMARY KEY (rowid=?)
`--SEARCH ea_s USING COVERING INDEX ea_s_cu (cust=?)
`--SEARCH ea_s USING INDEX ea_s_cu (cust=?)
|--SCAN ea_s
`--USE TEMP B-TREE FOR ORDER BY
```

`SCAN` means every row of that table or index was examined, and `SEARCH` means it descended to the rows it wanted. `USING COVERING INDEX` is the index-only scan, `USING INTEGER PRIMARY KEY` is the lookup by rowid, which is the fastest access SQLite has, and a plan that adds `USE TEMP B-TREE FOR ORDER BY` has no index for the ordering and is sorting.

There is no bitmap scan and no cost model to print beside it.

## What to take from this

A `Seq Scan` reads every page. It is the right plan for a large fraction of a table and the only plan when no index serves the condition.

An `Index Scan` descends the index and fetches each row from the table. Cheapest by far for a few rows, worse than a sequential scan for many.

An `Index Only Scan` never opens the table, but only if every column in the query is in the index, and only in proportion to how recently the table was vacuumed. `Heap Fetches` is how often it had to open the table anyway.

A `Bitmap Heap Scan` is the middle ground: read the index, build a bitmap of pages, read those pages in physical order. `Heap Blocks: exact` is how many pages it visited, and whether that number is small depends on how the rows are laid out, not on how many there are.

`BitmapAnd` and `BitmapOr` combine two indexes before the table is read. The and pays only when the conditions are independent.

Asking for one more column can turn a seven page plan into an eighteen hundred page plan without changing the row count or the index.

`Tid Scan`, `Function Scan`, `Values Scan`, `CTE Scan` and `Sample Scan` are scans over something that is not a table.

MySQL calls this the access type, where `const` and `ref` and `range` and `index` and `ALL` cover the same ground, with `Using index` as the index-only case. SQLite says `SCAN` or `SEARCH`, and `USING COVERING INDEX` for index-only.

```quiz
id: sc-q1
question: The same condition on the same index produced an Index Only Scan reading 7 pages in one query and a Bitmap Heap Scan reading 1875 in another. What differed?
options:
  - text: The second query asked for a column that is not in the index
    correct: true
    why: Once a column outside the index is needed, the rows have to come from the table.
  - text: The second query matched more rows
    why: Both matched four thousand.
  - text: The index was not usable in the second plan
    why: It was; the bitmap index scan under the node used it.
  - text: The table had grown
    why: Nothing was written between the two.
explain: Index-only means every column the query mentions is in the index. One extra column ends it.
```

```quiz
id: sc-q2
question: What is the Bitmap Index Scan under a Bitmap Heap Scan actually producing?
options:
  - text: A bitmap of the pages, and where it fits the rows, that hold matching rows
    correct: true
    why: The heap scan then reads those pages once each, in physical order.
  - text: The matching rows themselves
    why: It produces locations, not rows.
  - text: A sorted list of index keys
    why: The order it produces is physical, not by key.
  - text: An estimate of the pages to read
    why: It is a measurement of the index, not an estimate.
explain: Building a bitmap first is what lets the table be read in page order rather than in index order.
```

```quiz
id: sc-q3
question: Heap Fetches is large on an index-only scan. What does that mean?
options:
  - text: Many of the pages are not marked all-visible, so the scan had to open them
    correct: true
    why: Writes clear the visibility map bits, and a vacuum sets them again.
  - text: The index is missing columns the query needs
    why: Then the plan would not be an index-only scan at all.
  - text: The index is bloated
    why: Bloat shows up as pages read in the index, not as heap fetches.
  - text: The table is larger than the cache
    why: The counter is about visibility, not about caching.
explain: An index-only scan is only as index-only as the visibility map lets it be.
```

```quiz
id: sc-q4
question: When does combining two indexes with BitmapAnd pay?
options:
  - text: When the two conditions are independent and each is weakly selective on its own
    correct: true
    why: Then the intersection is much smaller than either side.
  - text: Whenever two conditions have an index each
    why: If they select the same rows, the second index read is wasted work.
  - text: When the table is small
    why: A small table favours a sequential scan.
  - text: When both conditions are on the same column
    why: One index serves both.
explain: Correlated columns are where the planner's independence assumption, and the BitmapAnd, go wrong.
```

```quiz
id: sc-q5
question: Two bitmap heap scans return 4000 and 60000 rows, and the second reads fewer pages. How?
options:
  - text: The sixty thousand rows are clustered in part of the table and the four thousand are spread over all of it
    correct: true
    why: Pages read depends on the physical layout, not on the row count.
  - text: The second used a better index
    why: The index decides which rows, not which pages they live on.
  - text: The second was measured warm
    why: Both were; and caching changes hits and reads, not the page count.
  - text: The plan is wrong
    why: It is a measurement.
explain: Heap blocks is a fact about the table's layout. This is the whole argument for clustering a table.
```

```quiz
id: sc-q6
question: What does Rows Removed by Filter under a Seq Scan tell you?
options:
  - text: How many rows the scan read and threw away
    correct: true
    why: Every row of the table was read; those that failed the condition are counted here.
  - text: How many rows an index excluded
    why: An index exclusion never reaches the filter.
  - text: How many rows were deleted
    why: Nothing was deleted.
  - text: How many rows failed a constraint
    why: Constraints are not evaluated by a scan.
explain: A large value beside a small output is the signature of a missing index.
```

```quiz
id: sc-q7
question: Which plan node would you expect for a condition on ctid?
options:
  - text: Tid Scan
    correct: true
    why: A physical row location is read directly, one page.
  - text: Index Scan on the primary key
    why: The ctid is not an index key.
  - text: Seq Scan with a filter
    why: Only if the condition is not an equality on ctid.
  - text: Bitmap Heap Scan
    why: There is no index to build a bitmap from.
explain: Tid Scan is the one node that needs neither an index nor a pass over the table.
```

```quiz
id: sc-q8
question: What is MySQL's equivalent of an index-only scan?
options:
  - text: Using index in the extra column
    correct: true
    why: The access type does not say it; the extra column does.
  - text: The access type index
    why: That means a full scan of the index, which is a different thing.
  - text: The access type const
    why: That is a unique lookup treated as a constant.
  - text: The access type ref
    why: That is a lookup on a non-unique index, which may or may not be covering.
explain: Covering is reported separately from the access type in MySQL, which is easy to miss.
```

```quiz
id: sc-q9
question: SQLite prints SCAN for one table and SEARCH for another. What is the difference?
options:
  - text: SCAN examined every row of that table or index; SEARCH descended to the rows it wanted
    correct: true
    why: It is the one distinction the plan always makes.
  - text: SCAN is slower in every case
    why: A scan of a small table beats a search with a lookup per row.
  - text: SEARCH means a covering index was used
    why: Covering is printed separately as USING COVERING INDEX.
  - text: SCAN means no index exists
    why: SCAN USING COVERING INDEX is a scan of an index.
explain: Two words, and they carry the whole distinction that PostgreSQL spells out in four node names.
```

```mistakes
- text: Treating a Seq Scan in a plan as a problem to be fixed.
  fix: It is the right plan for a large fraction of the table. Look at the row count before reaching for an index.
- text: Expecting an index-only scan because an index exists on the filtered column.
  fix: Every column the query mentions has to be in the index, the output ones included. Otherwise it is a bitmap or an index scan.
- text: Reading Heap Blocks as the number of matching rows.
  fix: It is pages. Four thousand rows spread over a table can be every page of it.
- text: Ignoring a large Heap Fetches count.
  fix: It means the visibility map is stale. The fix is a vacuum, not a different index.
- text: Adding a second index so that two conditions can be combined.
  fix: BitmapAnd only pays when the conditions are independent. Measure before and after.
- text: Assuming a bitmap heap scan reads fewer pages than a sequential scan.
  fix: It reads the pages the bitmap named. That can be all of them, plus the index.
- text: Leaving enable_seqscan off after a debugging session.
  fix: The switches exist to show you the alternative plan, not to configure a server.
- text: Reading a Recheck Cond as a sign that something went wrong.
  fix: It is printed on every bitmap heap scan. It only does work when the bitmap went lossy.
- text: Comparing scan nodes by their time rather than their pages.
  fix: Time moves with the cache. Pages do not.
- text: Looking for a bitmap scan in a MySQL plan.
  fix: There is none. The nearest thing is the index merge, which is reported as its own access type.
```

## Practice

```task
id: sc-four-scans-one-table
title: Four scans, one table
folder: /home/learner/lab/sc-lab/one
goal: |
  Produce all four of the main scan nodes against one table and record what each one read.

  Create a table xs_a with 100000 rows: a column cust holding the row number modulo 50 plus one, and a column note holding the text note for row followed by the row number. Set parallel_workers to 0, index cust, collect statistics with a target of 10000, and prewarm the table and both indexes so nothing below is measured cold.

  Then measure four statements with explain (analyze, costs off, timing off, summary off) and write the name of the scan node, up to and including the word Scan, to one file each: a count of the rows whose note is like a pattern matching 777 anywhere into seq.txt, a select of cust where the identity is 4242 into idx.txt, a count of the rows where cust is 7 into only.txt, and a select of note where cust is 7 into bmp.txt.

  Finally write to pages.txt the shared hit count of the index-only scan and of the bitmap heap scan, one per line, the index-only scan first.
setup: |
  rm -f seq.txt idx.txt only.txt bmp.txt pages.txt
hints:
  - The node name is the first line of each plan, or the second when there is an aggregate above it.
  - Cutting the line at the word on is one way to keep the node name and drop the table name.
checks:
  - name: the scan with no index behind it
    run: cd /home/learner/lab/sc-lab/one && test -s seq.txt && cat seq.txt
    expect: |
      Seq Scan
  - name: one row by its key
    run: cd /home/learner/lab/sc-lab/one && test -s idx.txt && cat idx.txt
    expect: |
      Index Scan
  - name: the table never opened
    run: cd /home/learner/lab/sc-lab/one && test -s only.txt && cat only.txt
    expect: |
      Index Only Scan
  - name: one column more, and a different node
    run: cd /home/learner/lab/sc-lab/one && test -s bmp.txt && test -s pages.txt && cat bmp.txt pages.txt
    expect: |
      Bitmap Heap Scan
      5
      739
solution: |
  cd /home/learner/lab/sc-lab/one
  rm -f seq.txt idx.txt only.txt bmp.txt pages.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xs_a" -c "create table xs_a (id bigint generated always as identity primary key, cust int not null, note text not null) with (parallel_workers = 0)" -c "insert into xs_a (cust, note) select (g % 50) + 1, 'note for row ' || g from generate_series(1, 100000) g" -c "create index xs_a_cu on xs_a (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xs_a" -c "select pg_prewarm('xs_a') + pg_prewarm('xs_a_cu') + pg_prewarm('xs_a_pkey')"
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from xs_a where note like '%777%'" | grep -o "Seq Scan" | head -1 > seq.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select cust from xs_a where id = 4242" | head -1 | sed 's/ using.*//' > idx.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from xs_a where cust = 7" > p1.txt
  grep -o "Index Only Scan" p1.txt | head -1 > only.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select note from xs_a where cust = 7" > p2.txt
  grep -o "Bitmap Heap Scan" p2.txt | head -1 > bmp.txt
  grep -o "shared hit=[0-9]*" p1.txt | head -1 | sed 's/.*=//' > pages.txt
  grep -o "shared hit=[0-9]*" p2.txt | head -1 | sed 's/.*=//' >> pages.txt
```

```task
id: sc-two-indexes-at-once
title: Two indexes at once
folder: /home/learner/lab/sc-lab/two
goal: |
  Make the planner combine two indexes, both ways, and say what each combination cost.

  Create a table xs_b with 100000 rows: a column a holding the row number modulo 100, a column b holding the row number modulo 101, and a column note holding the text note for row followed by the row number. Set parallel_workers to 0, index a and b separately, collect statistics with a target of 10000, and prewarm everything.

  Measure a count of the rows where a is 7 and b is 7 with explain (analyze, costs off, timing off, summary off) and write the name of the node that combines the two bitmaps to and.txt, and the actual row count of the bitmap heap scan to androws.txt.

  Measure a count of the rows where a is 7 or b is 7 and write the combining node name to or.txt and the actual row count of its bitmap heap scan to orrows.txt.
setup: |
  rm -f and.txt androws.txt or.txt orrows.txt
hints:
  - The combining node sits between the heap scan and the two index scans.
  - Two columns with different moduli are very nearly independent, which is what makes the intersection worth taking.
checks:
  - name: the intersection node
    run: cd /home/learner/lab/sc-lab/two && test -s and.txt && cat and.txt
    expect: |
      BitmapAnd
  - name: the intersection is small
    run: cd /home/learner/lab/sc-lab/two && test -s androws.txt && cat androws.txt
    expect: |
      10.00
  - name: the union node
    run: cd /home/learner/lab/sc-lab/two && test -s or.txt && cat or.txt
    expect: |
      BitmapOr
  - name: the union is nearly the two sides added up
    run: cd /home/learner/lab/sc-lab/two && test -s orrows.txt && cat orrows.txt
    expect: |
      1981.00
solution: |
  cd /home/learner/lab/sc-lab/two
  rm -f and.txt androws.txt or.txt orrows.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xs_b" -c "create table xs_b (id bigint generated always as identity primary key, a int not null, b int not null, note text not null) with (parallel_workers = 0)" -c "insert into xs_b (a, b, note) select g % 100, g % 101, 'note for row ' || g from generate_series(1, 100000) g" -c "create index xs_b_a on xs_b (a)" -c "create index xs_b_b on xs_b (b)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xs_b" -c "select pg_prewarm('xs_b') + pg_prewarm('xs_b_a') + pg_prewarm('xs_b_b')"
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from xs_b where a = 7 and b = 7" > p1.txt
  grep -o "BitmapAnd" p1.txt > and.txt
  grep "Bitmap Heap Scan" p1.txt | sed -E 's/.*actual rows=([0-9.]+) .*/\1/' > androws.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from xs_b where a = 7 or b = 7" > p2.txt
  grep -o "BitmapOr" p2.txt > or.txt
  grep "Bitmap Heap Scan" p2.txt | sed -E 's/.*actual rows=([0-9.]+) .*/\1/' > orrows.txt
```

```task
id: sc-the-visibility-map
title: The visibility map
folder: /home/learner/lab/sc-lab/three
goal: |
  Show that an index-only scan is only index-only while the visibility map says so.

  Create a table xs_c with 40000 rows: a column cust holding the row number modulo 40 plus one, and a column amount holding the row number modulo 100 as a numeric with two decimal places. Set parallel_workers to 0, index cust, and collect statistics with a target of 10000, which includes a vacuum.

  Measure a count of the rows where cust is 9 with explain (analyze, costs off, timing off, summary off) and write the heap fetches number to clean.txt.

  Update the amount of every row whose identity is below 4000, measure the same statement again, and write the heap fetches number to dirty.txt. Then write to grew.txt the word yes if the second number is larger than the first.

  Vacuum the table, measure once more, and write the heap fetches number to swept.txt.
setup: |
  rm -f clean.txt dirty.txt grew.txt swept.txt
hints:
  - Collecting statistics with vacuum (analyze) sets the visibility map at the same time.
  - The number is the last field of the heap fetches line.
checks:
  - name: a freshly vacuumed table needs no heap fetches
    run: cd /home/learner/lab/sc-lab/three && test -s clean.txt && cat clean.txt
    expect: |
      0
  - name: the update left work for the scan
    run: cd /home/learner/lab/sc-lab/three && test -s dirty.txt && cat dirty.txt
    expect: |
      205
  - name: the count went up
    run: cd /home/learner/lab/sc-lab/three && test -s grew.txt && cat grew.txt
    expect: |
      yes
  - name: a vacuum puts it back
    run: cd /home/learner/lab/sc-lab/three && test -s swept.txt && cat swept.txt
    expect: |
      0
solution: |
  cd /home/learner/lab/sc-lab/three
  rm -f clean.txt dirty.txt grew.txt swept.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xs_c" -c "create table xs_c (id bigint generated always as identity primary key, cust int not null, amount numeric(10,2) not null) with (parallel_workers = 0)" -c "insert into xs_c (cust, amount) select (g % 40) + 1, (g % 100)::numeric(10,2) from generate_series(1, 40000) g" -c "create index xs_c_cu on xs_c (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xs_c"
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from xs_c where cust = 9" | grep "Heap Fetches" | sed 's/.*: //' > clean.txt
  psql -q -c "update xs_c set amount = amount + 1 where id < 4000"
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from xs_c where cust = 9" | grep "Heap Fetches" | sed 's/.*: //' > dirty.txt
  C=$(cat clean.txt); D=$(cat dirty.txt)
  psql -tAq -c "select case when $D > $C then 'yes' else 'no' end" > grew.txt
  psql -q -c "vacuum (analyze) xs_c"
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from xs_c where cust = 9" | grep "Heap Fetches" | sed 's/.*: //' > swept.txt
```
