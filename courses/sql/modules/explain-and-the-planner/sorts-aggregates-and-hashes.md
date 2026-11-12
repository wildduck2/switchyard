---
id: sorts-aggregates-and-hashes
title: "Sorts, aggregates and hashes"
summary: "The nodes above the joins. This lesson reads the three sort methods and what each one costs in memory or on disk, the choice between a hash aggregate and a group aggregate and how to see the planner make it, the aggregate that spills to disk, and the distinct, grouping set, window and set operation nodes that are all built out of the same two mechanisms."
minutes: 50
objectives:
  - Read the sort method and memory lines, and tell quicksort, top-N heapsort and external merge apart
  - Recognise an incremental sort and say what the presorted key bought
  - Tell a HashAggregate from a GroupAggregate and say why the planner chose it
  - Read a spilling hash aggregate, its batches and its disk usage
  - Recognise Unique, MixedAggregate, WindowAgg and HashSetOp
  - Map the sort and group machinery onto MySQL and SQLite
sources:
  - title: "PostgreSQL using EXPLAIN"
    url: https://www.postgresql.org/docs/18/using-explain.html
  - title: "PostgreSQL resource consumption, work_mem"
    url: https://www.postgresql.org/docs/18/runtime-config-resource.html#GUC-WORK-MEM
resources:
  - kind: reference
    title: "MySQL ORDER BY optimization"
    url: https://dev.mysql.com/doc/refman/8.4/en/order-by-optimization.html
  - kind: reference
    title: "SQLite query planner"
    url: https://www.sqlite.org/optoverview.html
---

Above the scans and the joins is a small set of nodes that put rows in order, group them, or collapse them. They are the ones that use memory, and they are the ones that spill to disk when they do not get enough of it, which makes them the most common cause of a query that is fast on a small table and slow on a large one.

There are two mechanisms underneath all of them. Sorting puts equal rows next to each other; hashing puts equal rows in the same bucket. Everything in this lesson is one of those two, and the plan says which.

## The table

Two hundred thousand rows, fifty customers, five statuses, fifty-one groups of four thousand consecutive rows, and the default working memory.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists sa_t" -c "create table sa_t (id bigint generated always as identity primary key, cust int not null, grp int not null, st text not null, amount numeric(10,2) not null, note text not null) with (parallel_workers = 0)" -c "insert into sa_t (cust, grp, st, amount, note) select (g % 50) + 1, g / 4000, (array['new','open','held','done','void'])[(g % 5) + 1], ((g % 10000) / 100.0)::numeric(10,2), 'note for row ' || g from generate_series(1, 200000) g" -c "create index sa_t_cu on sa_t (cust)" -c "create index sa_t_gr on sa_t (grp)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) sa_t" && psql -tAq -c "select count(*) || ' rows in ' || (pg_relation_size('sa_t') / 8192) || ' pages, ' || count(distinct cust) || ' customers, ' || count(distinct st) || ' statuses, ' || count(distinct grp) || ' groups' from sa_t" -c "select pg_prewarm('sa_t') + pg_prewarm('sa_t_cu') + pg_prewarm('sa_t_gr') + pg_prewarm('sa_t_pkey') || ' pages prewarmed'" -c "show work_mem"
200000 rows in 1870 pages, 50 customers, 5 statuses, 51 groups
2771 pages prewarmed
4MB
```

## A sort in memory

A sort that fits reports the method and the memory it used.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select * from sa_t where cust = 7 order by amount" | sed '/^Planning:/,$d'
Sort (actual rows=4000.00 loops=1)
  Sort Key: amount
  Sort Method: quicksort  Memory: 347kB
  Buffers: shared hit=1878
  ->  Bitmap Heap Scan on sa_t (actual rows=4000.00 loops=1)
        Recheck Cond: (cust = 7)
        Heap Blocks: exact=1869
        Buffers: shared hit=1875
        ->  Bitmap Index Scan on sa_t_cu (actual rows=4000.00 loops=1)
              Index Cond: (cust = 7)
              Index Searches: 1
              Buffers: shared hit=6
```

`quicksort` is the in-memory method, and three hundred and forty-seven kilobytes is what four thousand rows of this table came to. Note what is being sorted: the whole row, because the query asked for every column, which is why the width of a row matters to a sort.

## A sort on disk

The same sort over the whole table does not fit in four megabytes.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select * from sa_t order by amount" | sed '/^Planning:/,$d'
Sort (actual rows=200000.00 loops=1)
  Sort Key: amount
  Sort Method: external merge  Disk: 11216kB
  Buffers: shared hit=1873, temp read=1402 written=1406
  ->  Seq Scan on sa_t (actual rows=200000.00 loops=1)
        Buffers: shared hit=1870
```

`external merge` means the sort wrote sorted runs to temporary files and then merged them. The disk figure is how much it wrote, and the temp read and written counts are the same traffic measured in blocks. Eleven megabytes on disk for a sort that was allowed four in memory.

Two things follow. A sort that spills is slower than one that does not, by a lot more than the page counts suggest, because the merge passes are sequential reads and writes of a temporary file. And the disk figure is a reasonable guide to how much working memory this sort would have needed, which is the number to think about before raising the setting.

## Top-N heapsort

Add a limit and the sort changes method.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select * from sa_t order by amount limit 10" | sed '/^Planning:/,$d'
Limit (actual rows=10.00 loops=1)
  Buffers: shared hit=1873
  ->  Sort (actual rows=10.00 loops=1)
        Sort Key: amount
        Sort Method: top-N heapsort  Memory: 25kB
        Buffers: shared hit=1873
        ->  Seq Scan on sa_t (actual rows=200000.00 loops=1)
              Buffers: shared hit=1870
```

`top-N heapsort` keeps only the best N rows in a heap as the input streams past, so the memory is a function of the limit rather than of the input. Twenty-five kilobytes for ten rows out of two hundred thousand, against the eleven megabytes the same sort spilled without the limit.

This is the one sort method you can rely on being cheap, and it is why `order by ... limit` is so much better behaved than `order by` alone.

## No sort at all

The cheapest sort is the one that is not in the plan.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select id, cust from sa_t order by cust limit 5" | sed '/^Planning:/,$d'
Limit (actual rows=5.00 loops=1)
  Buffers: shared hit=5
  ->  Index Scan using sa_t_cu on sa_t (actual rows=5.00 loops=1)
        Index Searches: 1
        Buffers: shared hit=5
```

An index on the ordering column means the rows arrive in order already, so there is no sort node and the limit stops the scan after five rows. Five pages for the five smallest customers in two hundred thousand rows. The [[indexes]] module has the mechanics; here the point is only that a missing `Sort` node is the win.

## An incremental sort

In between the two: an index that supplies part of the ordering.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select * from sa_t order by grp, amount limit 10" | sed '/^Planning:/,$d'
Limit (actual rows=10.00 loops=1)
  Buffers: shared hit=53
  ->  Incremental Sort (actual rows=10.00 loops=1)
        Sort Key: grp, amount
        Presorted Key: grp
        Full-sort Groups: 1  Sort Method: top-N heapsort  Average Memory: 25kB  Peak Memory: 25kB
        Pre-sorted Groups: 1  Sort Method: top-N heapsort  Average Memory: 25kB  Peak Memory: 25kB
        Buffers: shared hit=53
        ->  Index Scan using sa_t_gr on sa_t (actual rows=4000.00 loops=1)
              Index Searches: 1
              Buffers: shared hit=43
```

The ordering asks for two columns and the index provides the first, so the rows arrive already grouped by it. An `Incremental Sort` sorts each of those groups separately as it goes, which means it can produce its first rows without reading the whole input, and with a limit above it that is all it does: one group, four thousand rows, fifty-three pages.

`Presorted Key` is the part the index supplied. `Full-sort Groups` and `Pre-sorted Groups` count the groups it had to sort and the groups that were already in order, each with its own method and memory.

Take the incremental sort away and the same query reads the whole table.

```console runnable
$ psql -tAq -c "set enable_incremental_sort = off" -c "explain (analyze, costs off, timing off, summary off) select * from sa_t order by grp, amount limit 10" | sed '/^Planning:/,$d'
Limit (actual rows=10.00 loops=1)
  Buffers: shared hit=1876
  ->  Sort (actual rows=10.00 loops=1)
        Sort Key: grp, amount
        Sort Method: top-N heapsort  Memory: 25kB
        Buffers: shared hit=1876
        ->  Seq Scan on sa_t (actual rows=200000.00 loops=1)
              Buffers: shared hit=1870
```

Fifty-three pages against one thousand eight hundred and seventy-six, for the same ten rows. The node exists for exactly this shape, and it is the reason a two-column ordering with a limit is worth an index on the first column alone.

## A hash aggregate

Grouping has the same two choices as joining.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select st, count(*), sum(amount) from sa_t group by st" | sed '/^Planning:/,$d'
HashAggregate (actual rows=5.00 loops=1)
  Group Key: st
  Batches: 1  Memory Usage: 32kB
  Buffers: shared hit=1870
  ->  Seq Scan on sa_t (actual rows=200000.00 loops=1)
        Buffers: shared hit=1870
```

A `HashAggregate` keeps one entry per group in a hash table and updates it as the rows go past, which means it never sorts anything. Its line is the same one a hash join prints: the batch count and the memory used. Five groups in thirty-two kilobytes.

## A group aggregate

Turn the hash aggregate off and the planner has to sort.

```console runnable
$ psql -tAq -c "set enable_hashagg = off" -c "explain (analyze, costs off, timing off, summary off) select st, count(*), sum(amount) from sa_t group by st" | sed '/^Planning:/,$d'
GroupAggregate (actual rows=5.00 loops=1)
  Group Key: st
  Buffers: shared hit=1873, temp read=534 written=536
  ->  Sort (actual rows=200000.00 loops=1)
        Sort Key: st
        Sort Method: external merge  Disk: 4272kB
        Buffers: shared hit=1873, temp read=534 written=536
        ->  Seq Scan on sa_t (actual rows=200000.00 loops=1)
              Buffers: shared hit=1870
```

A `GroupAggregate` wants its input sorted by the grouping key so that each group arrives together, and here that meant an external merge of two hundred thousand rows. Thirty-two kilobytes of hash table against four megabytes of temporary file for the same five rows of output: with a handful of groups, the hash aggregate is not a close call.

The hash aggregate wins when the number of groups is small enough that the hash table fits. The group aggregate wins when the input is already sorted, which is the next plan.

## A group aggregate with nothing to sort

Group by an indexed column and the sort disappears.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select cust, count(*) from sa_t group by cust" | sed '/^Planning:/,$d'
GroupAggregate (actual rows=50.00 loops=1)
  Group Key: cust
  Buffers: shared hit=175
  ->  Index Only Scan using sa_t_cu on sa_t (actual rows=200000.00 loops=1)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=175
```

No hash table and no sort: the index-only scan hands over two hundred thousand rows already in customer order, and the group aggregate counts each group as it passes. One hundred and seventy-five pages, against the one thousand eight hundred and seventy a sequential scan of this table costs.

This is why the planner sometimes prefers a group aggregate even when a hash aggregate would fit. It is not choosing between hashing and sorting, it is choosing between hashing and nothing.

## When the hash aggregate does not fit

A hash aggregate with more groups than memory used to be a planner mistake you could not recover from. Since PostgreSQL 13 it spills.

```console runnable
$ psql -tAq -c "set work_mem = '64kB'" -c "set enable_sort = off" -c "explain (analyze, costs off, timing off, summary off) select note, count(*) from sa_t group by note" | sed '/^Planning:/,$d'
HashAggregate (actual rows=200000.00 loops=1)
  Group Key: note
  Batches: 341  Memory Usage: 169kB  Disk Usage: 9208kB
  Buffers: shared hit=1870, temp read=3604 written=4447
  ->  Seq Scan on sa_t (actual rows=200000.00 loops=1)
        Buffers: shared hit=1870
```

Two hundred thousand groups, which is one per row, in sixty-four kilobytes of working memory. The `Batches` count is how many passes over the spilled data it took, `Memory Usage` is what it kept in memory and `Disk Usage` is what it wrote.

Three hundred and forty-one batches is a disaster, and it is in the plan in black and white. The fix is one of three things: fewer groups, more working memory, or a sorted input and a group aggregate. The setting has its own lesson in [[configuration]].

## A plain aggregate

With no grouping at all, neither mechanism is needed.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*), sum(amount), max(note) from sa_t" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=1870
  ->  Seq Scan on sa_t (actual rows=200000.00 loops=1)
        Buffers: shared hit=1870
```

`Aggregate` with no group key is one row out of however many rows went in, with a running total per aggregate function and no memory to speak of.

## Distinct, and Unique

`DISTINCT` is grouping with no aggregate function, and it gets the same two plans.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select distinct st from sa_t" | sed '/^Planning:/,$d'
HashAggregate (actual rows=5.00 loops=1)
  Group Key: st
  Batches: 1  Memory Usage: 32kB
  Buffers: shared hit=1870
  ->  Seq Scan on sa_t (actual rows=200000.00 loops=1)
        Buffers: shared hit=1870
```

The hash aggregate again, with the grouping key and no aggregate. With the hash aggregate switched off:

```console runnable
$ psql -tAq -c "set enable_hashagg = off" -c "explain (analyze, costs off, timing off, summary off) select distinct st from sa_t" | sed '/^Planning:/,$d'
Unique (actual rows=5.00 loops=1)
  Buffers: shared hit=1873, temp read=217 written=218
  ->  Sort (actual rows=200000.00 loops=1)
        Sort Key: st
        Sort Method: external merge  Disk: 1736kB
        Buffers: shared hit=1873, temp read=217 written=218
        ->  Seq Scan on sa_t (actual rows=200000.00 loops=1)
              Buffers: shared hit=1870
```

A `Sort` with a `Unique` node above it, which walks the sorted rows and drops each one that equals its predecessor. That pair is the other way to answer a distinct, and it is also what you get for `DISTINCT ON` and for the ordered variants in [[grouping-and-aggregates]].

## Grouping sets

Several groupings in one pass get a node that does both mechanisms at once.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select cust, st, count(*) from sa_t group by grouping sets ((cust), (st), ())" | sed '/^Planning:/,$d'
MixedAggregate (actual rows=56.00 loops=1)
  Hash Key: cust
  Hash Key: st
  Group Key: ()
  Batches: 1  Memory Usage: 48kB
  Buffers: shared hit=1870
  ->  Seq Scan on sa_t (actual rows=200000.00 loops=1)
        Buffers: shared hit=1870
```

`MixedAggregate` is the planner hashing what it can and grouping what it must. There are two hash keys here, one per grouping set, and an empty group key for the grand total, and all three were answered in one pass over the table. Fifty-six rows is the fifty customers, the five statuses and the one total.

## A window function

A window needs its rows in partition and ordering order, so it sits on a sort.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select cust, amount, row_number() over (partition by cust order by amount) from sa_t where cust < 4" | sed '/^Planning:/,$d'
WindowAgg (actual rows=12000.00 loops=1)
  Window: w1 AS (PARTITION BY cust ORDER BY amount ROWS UNBOUNDED PRECEDING)
  Storage: Memory  Maximum Storage: 17kB
  Buffers: shared hit=1888
  ->  Sort (actual rows=12000.00 loops=1)
        Sort Key: cust, amount
        Sort Method: quicksort  Memory: 759kB
        Buffers: shared hit=1888
        ->  Bitmap Heap Scan on sa_t (actual rows=12000.00 loops=1)
              Recheck Cond: (cust < 4)
              Heap Blocks: exact=1870
              Buffers: shared hit=1882
              ->  Bitmap Index Scan on sa_t_cu (actual rows=12000.00 loops=1)
                    Index Cond: (cust < 4)
                    Index Searches: 1
                    Buffers: shared hit=12
```

`WindowAgg` is the node, the window definition is printed as the server normalised it, and the sort below it carries both the partition key and the ordering key. The storage line is the frame the node had to keep in memory. The functions themselves are in [[window-functions]]; in a plan they are one node and whatever ordering they needed.

## A set operation

`EXCEPT`, `INTERSECT` and `UNION` without `ALL` have to remove duplicates too.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select st from sa_t where cust = 1 except select st from sa_t where cust = 2" | sed '/^Planning:/,$d'
HashSetOp Except (actual rows=1.00 loops=1)
  Buffers: shared hit=3749
  ->  Bitmap Heap Scan on sa_t (actual rows=4000.00 loops=1)
        Recheck Cond: (cust = 1)
        Heap Blocks: exact=1870
        Buffers: shared hit=1875
        ->  Bitmap Index Scan on sa_t_cu (actual rows=4000.00 loops=1)
              Index Cond: (cust = 1)
              Index Searches: 1
              Buffers: shared hit=5
  ->  Bitmap Heap Scan on sa_t sa_t_1 (actual rows=4000.00 loops=1)
        Recheck Cond: (cust = 2)
        Heap Blocks: exact=1869
        Buffers: shared hit=1874
        ->  Bitmap Index Scan on sa_t_cu (actual rows=4000.00 loops=1)
              Index Cond: (cust = 2)
              Index Searches: 1
              Buffers: shared hit=5
```

`HashSetOp` is the hash mechanism again, applied to two inputs instead of one. One status in the first customer's rows that no row of the second customer has. The sorted equivalent is a `SetOp` over two sorts, and [[subqueries-ctes-and-sets]] has what the operators mean.

## MySQL

MySQL has the same two mechanisms and a different vocabulary for them.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 200000; drop table if exists sa_m; create table sa_m (id int primary key auto_increment, cust int not null, st varchar(8) not null, amount decimal(10,2) not null, index sa_m_cu (cust)) engine = innodb; insert into sa_m (cust, st, amount) with recursive s (n) as (select 1 union all select n + 1 from s where n < 100000) select (n % 50) + 1, elt((n % 5) + 1, 'new', 'open', 'held', 'done', 'void'), ((n % 10000) / 100.0) from s; analyze table sa_m;" | tail -1
learner.sa_m	analyze	status	OK
```

A grouping with no index to help it goes through a temporary table.

```console runnable
$ mysql learner -N -B --raw -e "explain format=tree select st, count(*) from sa_m group by st" | sed -E 's/ +[(]cost=[^)]*[)]//'
-> Table scan on <temporary>
    -> Aggregate using temporary table
        -> Table scan on sa_m
```

`Aggregate using temporary table` is MySQL's hash aggregate, and the `Table scan on <temporary>` above it is the result being read back out. In the traditional format the same plan says `Using temporary` in the extra column.

With an index on the grouping column there is no temporary table.

```console runnable
$ mysql learner -N -B --raw -e "explain format=tree select cust, count(*) from sa_m group by cust" | sed -E 's/ +[(]cost=[^)]*[)]//'
-> Group aggregate: count(0)
    -> Covering index scan on sa_m using sa_m_cu
```

`Group aggregate` over a covering index scan, which is the group aggregate with nothing to sort, exactly as in PostgreSQL.

A sort is called a sort in the tree format and a filesort in the traditional one.

```console runnable
$ mysql learner -N -B --raw -e "explain format=tree select * from sa_m order by amount limit 10" | sed -E 's/ +[(]cost=[^)]*[)]//'
-> Limit: 10 row(s)
    -> Sort: sa_m.amount, limit input to 10 row(s) per chunk
        -> Table scan on sa_m
```

`limit input to 10 row(s) per chunk` is the top-N heapsort. What MySQL does not report is the memory a sort used or whether it spilled: there is a sort buffer size setting and a status counter for merge passes, but nothing per statement and nothing in the plan.

## SQLite

SQLite has one mechanism for all of it, and it says so in plain words.

```console runnable
$ rm -f /home/learner/lab/sa.db && sqlite3 /home/learner/lab/sa.db "create table t (id integer primary key, cust int, st text, amount real); insert into t select value, (value % 50) + 1, 'st' || (value % 5), (value % 10000) / 100.0 from generate_series(1, 100000); create index t_cu on t (cust); analyze;" && sqlite3 /home/learner/lab/sa.db "explain query plan select st, count(*) from t group by st;" && echo "--" && sqlite3 /home/learner/lab/sa.db "explain query plan select cust, count(*) from t group by cust;" && echo "--" && sqlite3 /home/learner/lab/sa.db "explain query plan select distinct st from t;" && echo "--" && sqlite3 /home/learner/lab/sa.db "explain query plan select * from t order by amount limit 10;"
QUERY PLAN
|--SCAN t
`--USE TEMP B-TREE FOR GROUP BY
--
QUERY PLAN
`--SCAN t USING COVERING INDEX t_cu
--
QUERY PLAN
|--SCAN t
`--USE TEMP B-TREE FOR DISTINCT
--
QUERY PLAN
|--SCAN t
`--USE TEMP B-TREE FOR ORDER BY
```

`USE TEMP B-TREE FOR` is the sort, and it is a temporary index built for the purpose, used for an ordering, a grouping or a distinct alike. When an index already supplies the order the line is absent, which is the whole of SQLite's reporting on the subject: there is no method, no memory and no spill figure.

## What to take from this

`Sort Method: quicksort` means the sort fitted in memory, and the memory figure is how much it used.

`Sort Method: external merge` means it did not, and the disk figure is roughly what it would have needed to fit.

`Sort Method: top-N heapsort` means a limit let it keep only the rows it needed, and its memory depends on the limit rather than the input.

`Incremental Sort` means an index supplied the leading part of the ordering. With a limit, it reads one group instead of the whole table.

A missing `Sort` node is better than any of them, and an index on the ordering columns is how you get it.

`HashAggregate` keeps one entry per group in memory and never sorts. `GroupAggregate` needs sorted input and either gets it from an index for nothing or pays for a sort. Few groups favour the hash; an index on the grouping key favours the group aggregate.

A `Batches` count above one on a hash aggregate, with a `Disk Usage` figure beside it, means more groups than memory. Fix the groups, the memory, or the mechanism.

`Unique` over a `Sort` is the sorted answer to a distinct, `MixedAggregate` is several grouping sets in one pass, `WindowAgg` sits on the sort its window needed, and `HashSetOp` is the hash mechanism applied to two inputs.

MySQL calls the hash aggregate a temporary table and the sort a filesort, and reports neither memory nor spills. SQLite builds a temporary B-tree for an ordering, a grouping or a distinct, and reports nothing else at all.

```quiz
id: sa-q1
question: A plan says Sort Method external merge Disk 11216kB. What does the disk figure tell you?
options:
  - text: Roughly how much working memory the sort would have needed to stay in memory
    correct: true
    why: It is the size of the data the sort wrote out, so it is the number to compare against the setting.
  - text: How much disk space is free
    why: It is a measurement of this sort, not of the filesystem.
  - text: How much memory the sort used
    why: The memory figure is printed instead of the disk figure, never both.
  - text: The size of the table
    why: A sort writes the columns it needs, which may be more or less than the table's own size.
explain: An external merge line plus its disk figure is the clearest signal a plan gives about the working memory setting.
```

```quiz
id: sa-q2
question: Why does adding LIMIT 10 to an ORDER BY change the sort method?
options:
  - text: With a limit the sort only has to keep the best ten rows, so it uses a heap instead of sorting everything
    correct: true
    why: Its memory then depends on the limit and not on the input size.
  - text: The limit is applied before the sort
    why: Then the wrong ten rows would come back.
  - text: The planner stops measuring the sort
    why: The method and memory are still reported.
  - text: The sort becomes an index scan
    why: That needs an index, and would remove the sort node entirely.
explain: Top-N heapsort is the reason order by with a limit behaves so much better than order by alone.
```

```quiz
id: sa-q3
question: What does Presorted Key mean on an Incremental Sort?
options:
  - text: The leading columns of the ordering that the input already arrives in
    correct: true
    why: The node then sorts each group of equal leading values on its own.
  - text: The columns that were sorted first
    why: A plain sort has no such division.
  - text: The key the index was built on, whether or not the query uses it
    why: It names the part of this ordering the input supplied.
  - text: The columns that needed no comparison
    why: They are compared, to find where each group ends.
explain: An incremental sort is the middle ground between a full sort and no sort at all.
```

```quiz
id: sa-q4
question: When is a GroupAggregate the better plan?
options:
  - text: When its input is already sorted by the grouping key, usually from an index
    correct: true
    why: Then it costs nothing extra, while the hash aggregate would still build a table.
  - text: When there are very few groups
    why: Few groups is the hash aggregate's case.
  - text: When the aggregate functions are expensive
    why: Both nodes call them the same number of times.
  - text: When the table is small
    why: Size alone does not choose between them.
explain: The planner is not choosing between hashing and sorting, it is choosing between hashing and nothing.
```

```quiz
id: sa-q5
question: A HashAggregate reports Batches 341 and a Disk Usage figure. What happened?
options:
  - text: There were far more groups than fitted in the working memory, so the aggregate spilled to disk
    correct: true
    why: Since PostgreSQL 13 it spills rather than exceeding the setting.
  - text: The aggregate ran 341 times
    why: That would be a loop count on the node above.
  - text: The hash table used 341 buckets
    why: Buckets are not reported for an aggregate.
  - text: 341 groups were found
    why: The group count is the node's actual row count.
explain: A batch count above one is the signal; the fix is fewer groups, more memory, or a sorted input.
```

```quiz
id: sa-q6
question: Which node answers a DISTINCT when the hash aggregate is not used?
options:
  - text: Unique, over a Sort
    correct: true
    why: It walks the sorted rows and drops each one equal to its predecessor.
  - text: GroupAggregate
    why: That is for a grouping with aggregate functions.
  - text: HashSetOp
    why: That is for the set operators.
  - text: MixedAggregate
    why: That is for grouping sets.
explain: Distinct is grouping with no aggregate function, and it gets both of the same two plans.
```

```quiz
id: sa-q7
question: What is a MixedAggregate?
options:
  - text: One pass that answers several grouping sets, hashing some and grouping others
    correct: true
    why: The plan prints one hash key per hashed set and a group key for the rest.
  - text: An aggregate over mixed data types
    why: Types do not change the node.
  - text: A hash aggregate that spilled
    why: That is still a HashAggregate, with a disk usage figure.
  - text: An aggregate combined with a window function
    why: A window function is its own node.
explain: Grouping sets, rollup and cube all land on this node when more than one grouping has to be answered at once.
```

```quiz
id: sa-q8
question: What does MySQL print where PostgreSQL prints HashAggregate?
options:
  - text: Aggregate using temporary table, with Using temporary in the traditional format
    correct: true
    why: The result is then read back with a scan of that temporary table.
  - text: Group aggregate
    why: That is the sorted variety, and it needs an index to be cheap.
  - text: Using filesort
    why: That is a sort.
  - text: Hash aggregate
    why: MySQL does not use that name.
explain: Same mechanism, different vocabulary, and no memory or spill figures to go with it.
```

```quiz
id: sa-q9
question: SQLite prints USE TEMP B-TREE FOR GROUP BY. What is it doing?
options:
  - text: Building a temporary index to bring equal rows together, because no existing index supplies the order
    correct: true
    why: The same line appears for an ordering and for a distinct.
  - text: Hashing the groups in memory
    why: SQLite has no hash aggregate.
  - text: Creating a permanent index
    why: It lasts for the statement.
  - text: Spilling the grouping to disk
    why: Whether the temporary B-tree is in memory or in a file is not reported here.
explain: One mechanism, named in plain words, with no measurements beside it.
```

```mistakes
- text: Reading a sort's memory figure as the amount of memory the query needs.
  fix: Each sort and each hash in a plan gets that allowance separately. A plan with four of them can use four times the setting.
- text: Assuming a sort that spills is only a little slower.
  fix: It writes and re-reads every row. The temp blocks in the plan are the real cost, and they are usually the dominant one.
- text: Raising the working memory setting globally to fix one spilling sort.
  fix: Set it for the session or the statement that needs it. The setting is per operation, per connection.
- text: Expecting an incremental sort whenever an index exists.
  fix: It needs the index to supply the leading columns of the ordering, in that order.
- text: Taking a HashAggregate as proof that the grouping is cheap.
  fix: Check its batch count. More groups than memory and it spills, with the disk figure beside it.
- text: Adding an index to make a hash aggregate faster.
  fix: An index does not help a hash aggregate at all. It helps the group aggregate, by removing the sort.
- text: Reading Unique as a uniqueness check.
  fix: It is the node that removes adjacent duplicates from sorted input.
- text: Looking for the sort memory in a MySQL plan.
  fix: It is not reported. There is a sort buffer setting and a server-wide merge pass counter, and nothing per statement.
- text: Expecting SQLite to tell you which mechanism it used for a grouping.
  fix: There is only one, and the plan says so or says nothing.
- text: Comparing two sorts by their time rather than their method and their disk figures.
  fix: The method and the spill are the facts that do not move between runs.
```

## Practice

```task
id: sa-three-sort-methods
title: Three sort methods
folder: /home/learner/lab/sa-lab/one
goal: |
  Produce all three sort methods against one table and record what each one used.

  Create a table xs_s with 200000 rows: a column amount holding the row number modulo 10000 divided by one hundred as a numeric with two decimal places, and a column note holding the text note for row followed by the row number. Set parallel_workers to 0, collect statistics with a target of 10000, and prewarm the table.

  Measure three statements with explain (analyze, costs off, timing off, summary off) and write the sort method of each to one file, taking only the words after the colon and before the two spaces: a select of everything ordered by amount into disk.txt, the same with a limit of 10 into topn.txt, and a select of everything where the amount is above 99 ordered by the note into memory.txt.

  Then write to spill.txt the word yes if the first plan has a disk figure on its sort method line and the word no if it does not.
setup: |
  rm -f disk.txt topn.txt memory.txt spill.txt
hints:
  - The sort method line has the method, then two spaces, then either Memory or Disk and a size.
  - Two thousand rows of this table fit in the four megabytes the server allows; two hundred thousand do not.
checks:
  - name: the sort that did not fit
    run: cd /home/learner/lab/sa-lab/one && test -s disk.txt && cat disk.txt
    expect: |
      external merge
  - name: the sort with a limit above it
    run: cd /home/learner/lab/sa-lab/one && test -s topn.txt && cat topn.txt
    expect: |
      top-N heapsort
  - name: the sort that fitted
    run: cd /home/learner/lab/sa-lab/one && test -s memory.txt && cat memory.txt
    expect: |
      quicksort
  - name: and the first one wrote to disk
    run: cd /home/learner/lab/sa-lab/one && test -s spill.txt && cat spill.txt
    expect: |
      yes
solution: |
  cd /home/learner/lab/sa-lab/one
  rm -f disk.txt topn.txt memory.txt spill.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xs_s" -c "create table xs_s (id bigint generated always as identity primary key, amount numeric(10,2) not null, note text not null) with (parallel_workers = 0)" -c "insert into xs_s (amount, note) select ((g % 10000) / 100.0)::numeric(10,2), 'note for row ' || g from generate_series(1, 200000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xs_s" -c "select pg_prewarm('xs_s')"
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select * from xs_s order by amount" > p1.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select * from xs_s order by amount limit 10" > p2.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select * from xs_s where amount > 99 order by note" > p3.txt
  grep "Sort Method" p1.txt | sed -E 's/.*Sort Method: (.*)  .*/\1/' > disk.txt
  grep "Sort Method" p2.txt | sed -E 's/.*Sort Method: (.*)  .*/\1/' > topn.txt
  grep "Sort Method" p3.txt | sed -E 's/.*Sort Method: (.*)  .*/\1/' > memory.txt
  grep "Sort Method" p1.txt | grep -q "Disk:" && echo yes > spill.txt || echo no > spill.txt
```

```task
id: sa-hash-or-group
title: Hash or group
folder: /home/learner/lab/sa-lab/two
goal: |
  Make the planner choose each of the two grouping nodes, and show the case where it needs neither mechanism.

  Create a table xs_g with 100000 rows: a column cust holding the row number modulo 40 plus one, a column st holding one of new, open, held, done and void chosen by the row number modulo five, and a column amount holding the row number modulo 100 as a numeric with two decimal places, and a column note holding the text note for row followed by the row number so that the table is wide enough for the index to be worth reading. Set parallel_workers to 0, index cust, collect statistics with a target of 10000, and prewarm the table and both indexes.

  Measure a count of the rows per status with explain (analyze, costs off, timing off, summary off) and write the name of the grouping node to hash.txt and the memory usage figure from its line, including the unit, to hashmem.txt. Measure the same statement with the hash aggregate switched off and write the grouping node name to group.txt and the name of the node directly below it to under.txt.

  Then measure a count of the rows per customer, without switching anything off, and write the name of the node directly below the grouping node to indexed.txt.
setup: |
  rm -f hash.txt hashmem.txt group.txt under.txt indexed.txt
hints:
  - The memory usage figure is on the same line as the batch count.
  - One of the two groupings has an index on its key and the other does not, which is the whole difference.
checks:
  - name: the node that hashes
    run: cd /home/learner/lab/sa-lab/two && test -s hash.txt && test -s hashmem.txt && cat hash.txt hashmem.txt
    expect: |
      HashAggregate
      32kB
  - name: the node that does not
    run: cd /home/learner/lab/sa-lab/two && test -s group.txt && cat group.txt
    expect: |
      GroupAggregate
  - name: what it had to put under itself
    run: cd /home/learner/lab/sa-lab/two && test -s under.txt && cat under.txt
    expect: |
      Sort
  - name: and when the index supplies the order
    run: cd /home/learner/lab/sa-lab/two && test -s indexed.txt && cat indexed.txt
    expect: |
      Index Only Scan
solution: |
  cd /home/learner/lab/sa-lab/two
  rm -f hash.txt hashmem.txt group.txt under.txt indexed.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xs_g" -c "create table xs_g (id bigint generated always as identity primary key, cust int not null, st text not null, amount numeric(10,2) not null, note text not null) with (parallel_workers = 0)" -c "insert into xs_g (cust, st, amount, note) select (g % 40) + 1, (array['new','open','held','done','void'])[(g % 5) + 1], (g % 100)::numeric(10,2), 'note for row ' || g from generate_series(1, 100000) g" -c "create index xs_g_cu on xs_g (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xs_g" -c "select pg_prewarm('xs_g') + pg_prewarm('xs_g_pkey') + pg_prewarm('xs_g_cu')"
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select st, count(*) from xs_g group by st" > p1.txt
  grep -o "HashAggregate" p1.txt | head -1 > hash.txt
  grep "Memory Usage" p1.txt | sed -E 's/.*Memory Usage: //' > hashmem.txt
  psql -tAq -c "set enable_hashagg = off" -c "explain (analyze, costs off, timing off, summary off) select st, count(*) from xs_g group by st" > p2.txt
  grep -o "GroupAggregate" p2.txt | head -1 > group.txt
  grep -o "Sort" p2.txt | head -1 > under.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select cust, count(*) from xs_g group by cust" > p3.txt
  grep -o "Index Only Scan" p3.txt | head -1 > indexed.txt
```

```task
id: sa-the-aggregate-that-spills
title: The aggregate that spills
folder: /home/learner/lab/sa-lab/three
goal: |
  Show a hash aggregate running out of memory, and prove it is the number of groups that did it.

  Create a table xs_h with 100000 rows: a column few holding the row number modulo 10, and a column many holding the text key followed by the row number, so that one column has ten distinct values and the other a hundred thousand. Set parallel_workers to 0, collect statistics with a target of 10000, and prewarm the table.

  Measure a count of the rows per value of the many column with explain (analyze, costs off, timing off, summary off), the working memory set to 64kB and the sort switched off so that the plan has to be a hash aggregate. Write the word yes to spilled.txt if its hash aggregate line has a disk usage figure, and the word more than one or one to batches.txt according to its batch count.

  Measure the same statement over the few column with the same two settings, and write the word yes or no to clean.txt according to whether its hash aggregate line has a disk usage figure, and its batch count to onebatch.txt.
setup: |
  rm -f spilled.txt batches.txt clean.txt onebatch.txt
hints:
  - Switching the sort off is what stops the planner answering with a group aggregate instead.
  - The batch count, the memory usage and the disk usage are all on the line under the group key.
checks:
  - name: a hundred thousand groups do not fit
    run: cd /home/learner/lab/sa-lab/three && test -s spilled.txt && cat spilled.txt
    expect: |
      yes
  - name: so it took more than one pass
    run: cd /home/learner/lab/sa-lab/three && test -s batches.txt && cat batches.txt
    expect: |
      more than one
  - name: ten groups fit in the same memory
    run: cd /home/learner/lab/sa-lab/three && test -s clean.txt && cat clean.txt
    expect: |
      no
  - name: in one pass
    run: cd /home/learner/lab/sa-lab/three && test -s onebatch.txt && cat onebatch.txt
    expect: |
      1
solution: |
  cd /home/learner/lab/sa-lab/three
  rm -f spilled.txt batches.txt clean.txt onebatch.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xs_h" -c "create table xs_h (id bigint generated always as identity primary key, few int not null, many text not null) with (parallel_workers = 0)" -c "insert into xs_h (few, many) select g % 10, 'key ' || g from generate_series(1, 100000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xs_h" -c "select pg_prewarm('xs_h')"
  psql -tAq -c "set work_mem = '64kB'" -c "set enable_sort = off" -c "explain (analyze, costs off, timing off, summary off) select many, count(*) from xs_h group by many" > p1.txt
  psql -tAq -c "set work_mem = '64kB'" -c "set enable_sort = off" -c "explain (analyze, costs off, timing off, summary off) select few, count(*) from xs_h group by few" > p2.txt
  grep "Batches:" p1.txt | grep -q "Disk Usage:" && echo yes > spilled.txt || echo no > spilled.txt
  grep -oE "Batches: [0-9]+" p1.txt | sed 's/.*: //' | awk '$1 > 1 {print "more than one"} $1 <= 1 {print "one"}' > batches.txt
  grep "Batches:" p2.txt | grep -q "Disk Usage:" && echo yes > clean.txt || echo no > clean.txt
  grep -oE "Batches: [0-9]+" p2.txt | sed 's/.*: //' > onebatch.txt
```
