---
id: heap-vs-clustered
title: "Heap vs clustered"
summary: "There are two ways a table can lay its rows out on disk, and the choice decides what a range scan costs. A heap keeps rows in roughly insertion order and lets every index point into it by address; a clustered table stores the rows themselves in the order of one key, so that key's ranges are physically contiguous. This lesson measures the difference on a real PostgreSQL heap, uses CLUSTER to physically reorder it, and reads the correlation statistic that tells the planner whether a range is one sequential sweep or a thousand scattered page reads. It then contrasts PostgreSQL's one-time CLUSTER with InnoDB's always-clustered primary key."
minutes: 32
objectives:
  - "Define a heap table and a clustered (index-organized) table in terms of where the rows physically live"
  - "Show that a heap stores rows in insertion order, so a key range scatters across many pages"
  - "Use CLUSTER to physically order a heap by an index and measure the jump in correlation"
  - "Explain the trade: a clustered layout makes one key's ranges cheap and every other access a hop"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Storage and Retrieval (Chapter 3)"
    url: https://dataintensive.net/
  - title: "Database Internals -- B-Tree Variants and Clustered Indexes (Part 1)"
    url: https://www.databass.dev/
resources:
  - title: "PostgreSQL CLUSTER"
    url: https://www.postgresql.org/docs/17/sql-cluster.html
    kind: reference
  - title: "PostgreSQL pg_stats (correlation)"
    url: https://www.postgresql.org/docs/17/view-pg-stats.html
    kind: reference
  - title: "MySQL InnoDB Index Types (clustered index)"
    url: https://dev.mysql.com/doc/refman/8.0/en/innodb-index-types.html
    kind: docs
---

The last lesson left every row with an address, a ctid of `(block, line pointer)`. The question this
lesson answers is: **in what order do the rows sit across the blocks?** There are two answers, and
they are the two fundamental table layouts.

A **heap** makes no promise about order. A row goes wherever there is free space, which in practice
means roughly insertion order, with vacuumed gaps reused later. PostgreSQL tables are always heaps.
An index on a heap is a separate structure that stores keys and the ctids they map to; the table and
the index are two different files, and the index points into the table by address.

A **clustered** (or index-organized) table is the opposite: the rows *are* the leaves of a B-tree
keyed on one column, so they are stored physically in that key's order. There is no separate heap;
the primary-key index *is* the table. InnoDB, the default MySQL engine, works this way, and so does
every row in SQL Server with a clustered index. Looking a row up by that key walks the tree straight
to the row with no second hop, and a range of that key is a contiguous sweep of pages.

```mermaid
flowchart LR
  subgraph Heap["Heap (PostgreSQL)"]
    direction TB
    HIDX["index on k<br/>k -> ctid"] -->|hop by ctid| HTBL["table file<br/>rows in insertion order"]
  end
  subgraph Clust["Clustered (InnoDB)"]
    direction TB
    CPK["primary-key B-tree<br/>leaves ARE the rows, in k order"]
    CSEC["secondary index<br/>k2 -> primary key"] -->|hop by PK| CPK
  end
```

Neither layout is better in the abstract; they move the cost around. On a heap, every index is equal
-- the primary key has no special standing, and each lookup is one index descent plus one hop to the
heap. On a clustered table, one key (the clustering key) is privileged: its lookups and ranges are
the cheapest reads in the database, and *every other* index pays a hop through the primary key to
reach the row. The art is choosing the clustering key to match your heaviest access pattern.

## A heap scatters a range

Bring up PostgreSQL and build a table whose key is inserted in random order, the way real primary
keys often are when rows arrive by event time but are keyed by a random id.

```console runnable
$ docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
6161ad45744c31e6a0ae2e136b70c185e844e2802e6dd28acbf0db5878100e64
$ wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
$ docker exec pg psql -U postgres -c "CREATE TABLE t (k int, payload text)"
CREATE TABLE
$ docker exec pg psql -U postgres -c "INSERT INTO t SELECT g, repeat('x', 40) FROM generate_series(1, 5000) g ORDER BY random()"
INSERT 0 5000
```

The rows now sit on the heap in random order of `k`. The statistic that captures this is
**correlation**: how closely the physical row order matches the sorted order of a column, from -1 to
1. ANALYZE computes it, and the planner uses it to decide whether an index range scan will read pages
sequentially or jump all over the disk.

```console runnable
$ docker exec pg psql -U postgres -c "ANALYZE t"
ANALYZE
$ docker exec pg psql -U postgres -c "SELECT attname, correlation FROM pg_stats WHERE tablename = 't'"
 attname | correlation
---------+--------------
 k       | -0.000333077
 payload |            1
(2 rows)
```

`k` comes back near zero: the physical order has almost nothing to do with the sorted order. You can
see the same fact directly in the ctids. Ask for the ten smallest keys and where they live on disk.

```console runnable
$ docker exec pg psql -U postgres -c "SELECT k, ctid FROM t ORDER BY k LIMIT 10"
 k  |  ctid
----+---------
  1 | (7,73)
  2 | (20,81)
  3 | (40,56)
  4 | (45,27)
  5 | (4,79)
  6 | (30,22)
  7 | (5,2)
  8 | (20,32)
  9 | (0,80)
 10 | (43,38)
(10 rows)
```

The ten smallest values of `k` sit on unrelated blocks all over the heap. A query for `k BETWEEN 1 AND 100` has to
visit up to a hundred different pages to collect a hundred consecutive values, even though the values
are consecutive. The heap stored them by arrival, not by key.

## CLUSTER reorders the heap

PostgreSQL cannot keep a heap clustered, but it can reorder it once, on command, to match an index.
Build the index, then `CLUSTER` the table by it.

```console runnable
$ docker exec pg psql -U postgres -c "CREATE INDEX t_k ON t (k)"
CREATE INDEX
$ docker exec pg psql -U postgres -c "CLUSTER t USING t_k"
CLUSTER
$ docker exec pg psql -U postgres -c "ANALYZE t"
ANALYZE
```

`CLUSTER` rewrites the whole table in index order into a new file, so it takes a heavy lock and is an
offline operation -- you do it in a maintenance window, not on a live table. Now read the correlation
again and look at the ctids.

```console runnable
$ docker exec pg psql -U postgres -c "SELECT correlation FROM pg_stats WHERE tablename = 't' AND attname = 'k'"
 correlation
-------------
           1
(1 row)
$ docker exec pg psql -U postgres -c "SELECT k, ctid FROM t ORDER BY k LIMIT 10"
 k  |  ctid
----+--------
  1 | (0,1)
  2 | (0,2)
  3 | (0,3)
  4 | (0,4)
  5 | (0,5)
  6 | (0,6)
  7 | (0,7)
  8 | (0,8)
  9 | (0,9)
 10 | (0,10)
(10 rows)
```

Correlation is now 1: the physical order and the key order are identical. The ten smallest keys sit
on the first block or two, in order. A scan of `k BETWEEN 1 AND 100` is now a short sequential read of
a couple of pages instead of a scatter across a hundred. That is the entire value of clustering, and
the correlation statistic is exactly how the planner knows to expect it.

The catch is the word *once*. New inserts go wherever there is free space, like any heap, so
correlation decays as the table churns and you must re-`CLUSTER` periodically to restore it. This is
the sharpest difference from InnoDB: InnoDB keeps the primary-key order **continuously**, splitting
and merging B-tree pages as rows arrive, so the clustering never decays -- at the cost of every
insert finding its ordered home instead of going to the end of a heap. PostgreSQL trades maintained
order for cheap appends; InnoDB trades cheap appends for maintained order.

## The trade, stated plainly

A clustered table buys fast lookups and ranges on one key by making the rows live in that key's
order. The bill arrives in two places. First, every **secondary** index on a clustered table stores
the primary key, not a direct row address, so a secondary lookup is two tree descents: find the
primary key in the secondary index, then find the row in the primary-key tree. A fat primary key
(say a UUID string) makes every secondary index fat and every secondary lookup slow. Second, inserts
in a random clustering-key order cause page splits all over the tree, which is why monotonically
increasing keys (an auto-increment, a time-ordered id) are the standard advice for an InnoDB primary
key: they always append to the rightmost page.

A heap pays the opposite way. No key is privileged, so there is no single cheap range scan for free;
you buy range locality per index with CLUSTER or by inserting in order, and you re-earn it as the
table churns. But inserts are cheap, every index is symmetric, and a fat key costs you only in the
one index that contains it. PostgreSQL chose the heap; MySQL chose the clustered tree; neither is
wrong, and knowing which you are on tells you where your range scans will hurt.

```console runnable
$ docker rm -f pg
pg
```

```quiz
id: hc-where-rows-live
question: "What is the defining difference between a heap table and a clustered (index-organized) table?"
options:
  - text: "In a heap the rows live in a separate file in roughly insertion order and indexes point to them by address; in a clustered table the rows ARE the leaves of a B-tree keyed on one column, stored in that key's order"
    correct: true
  - text: "A heap has no indexes; a clustered table has exactly one index"
    correct: false
  - text: "A heap stores rows compressed; a clustered table stores them uncompressed"
    correct: false
  - text: "A heap is kept in memory; a clustered table is kept on disk"
    correct: false
explain: "The distinction is where the row bytes physically sit. A heap is an unordered file of rows, and every index -- primary or secondary -- is a separate structure mapping keys to ctids. A clustered table has no separate heap: the primary-key B-tree's leaf pages hold the rows themselves in key order, so the key's ranges are contiguous and a lookup needs no second hop. PostgreSQL tables are always heaps; InnoDB tables are always clustered on the primary key."
```

```quiz
id: hc-correlation
question: "On a PostgreSQL heap, pg_stats reports correlation near 0 for column k. What does that tell the planner about a scan of k BETWEEN 1 AND 100?"
options:
  - text: "The rows for consecutive k are scattered across unrelated pages, so an index range scan would jump all over the disk rather than read pages sequentially"
    correct: true
  - text: "The column k has no index, so the scan must be sequential"
    correct: false
  - text: "The values of k are nearly all duplicates"
    correct: false
  - text: "The table is nearly empty, so any scan is cheap"
    correct: false
explain: "Correlation measures how closely physical row order matches the column's sorted order, from -1 to 1. Near 0 means the two are unrelated, so collecting a contiguous key range means visiting many unrelated pages. The planner uses this to cost an index range scan: high correlation makes it almost sequential and cheap; low correlation makes each matching row a likely separate page read, and the planner may prefer a sequential scan instead."
```

```quiz
id: hc-secondary-cost
question: "On an InnoDB table clustered on the primary key, why does a lookup through a secondary index cost two tree descents?"
options:
  - text: "A secondary index stores the primary key, not a direct row address, so you descend the secondary index to get the primary key, then descend the primary-key tree to reach the row"
    correct: true
  - text: "InnoDB always reads the whole secondary index into memory first"
    correct: false
  - text: "Secondary indexes are stored on a slower disk than the primary key"
    correct: false
  - text: "The second descent re-validates the first, as a consistency check"
    correct: false
explain: "Because the rows live in the primary-key B-tree, there is no stable row address to point at -- a row can move as pages split and merge. So a secondary index maps its key to the primary key value, and reaching the row means a second descent through the primary-key tree. This is why a fat primary key makes every secondary index fat and every secondary lookup slower, and why the choice of clustering key ripples through the whole schema."
```

## Practice

```task
id: xh-cluster-a-heap
title: "Cluster a scattered heap and prove it ordered"
goal: |
  A PostgreSQL container `pg` is running with a table `orders(k int, payload text)` holding 5000 rows
  that were inserted in random order of `k`, and an index `orders_k` on `k` already exists. ANALYZE has
  been run, so the heap's low correlation is already recorded.

  Physically reorder the heap to match the index, then make the statistics reflect the new order.
  When you are done:

  1. The correlation of `k` must be effectively 1 (the physical order matches the key order).
  2. The row returned by `SELECT k FROM orders LIMIT 1` with no ORDER BY -- that is, the first
     physical row on the heap -- must be the smallest key, 1.

  Re-running ANALYZE after you reorder is part of the job: statistics do not update themselves.
hints:
  - "CLUSTER orders USING orders_k rewrites the table in index order."
  - "Correlation lives in pg_stats and is only recomputed by ANALYZE, so run ANALYZE after CLUSTER."
  - "A bare SELECT ... LIMIT 1 with no ORDER BY returns whatever sits first physically, which after clustering is the smallest key."
setup: |
  docker rm -f pg >/dev/null 2>&1
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
  docker exec pg psql -U postgres -q -c "CREATE TABLE orders (k int, payload text)"
  docker exec pg psql -U postgres -q -c "INSERT INTO orders SELECT g, repeat('x',40) FROM generate_series(1,5000) g ORDER BY random()"
  docker exec pg psql -U postgres -q -c "CREATE INDEX orders_k ON orders (k)"
  docker exec pg psql -U postgres -q -c "ANALYZE orders"
checks:
  - name: "Correlation of k is now effectively 1"
    run: docker exec pg psql -U postgres -tAc "SELECT correlation > 0.99 FROM pg_stats WHERE tablename='orders' AND attname='k'"
    expect: "t"
    within: 30
  - name: "The first physical row holds the smallest key"
    run: docker exec pg psql -U postgres -tAc "SELECT k FROM orders LIMIT 1"
    expect: "1"
    within: 20
solution: |
  docker exec pg psql -U postgres -c "CLUSTER orders USING orders_k"
  docker exec pg psql -U postgres -c "ANALYZE orders"
  docker exec pg psql -U postgres -c "SELECT correlation FROM pg_stats WHERE tablename='orders' AND attname='k'"
```
