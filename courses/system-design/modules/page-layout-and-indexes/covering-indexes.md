---
id: covering-indexes
title: "Covering indexes"
summary: "If a secondary index on a heap always pays a hop to the heap to read the row, the way to make a query cheaper is to put everything the query needs into the index itself, so the hop never happens. That is a covering index, and the plan it enables is an index-only scan. This lesson builds one in PostgreSQL with INCLUDE columns, reads the plan turn into an Index Only Scan, and measures the one number that proves the heap fetch is gone -- Heap Fetches: 0 -- while learning why the visibility map, and therefore VACUUM, is what makes that zero possible."
minutes: 30
objectives:
  - "Define a covering index and the index-only scan it enables"
  - "Add INCLUDE columns to an index so a query reads every column it needs from the index alone"
  - "Read Heap Fetches in an EXPLAIN plan and explain why the visibility map and VACUUM control it"
  - "Decide when the extra width of a covering index is worth the read it removes"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Storage and Retrieval (Chapter 4)"
    url: https://dataintensive.net/
  - title: "Database Internals -- Ubiquitous B-Trees (Part 1)"
    url: https://www.databass.dev/
resources:
  - title: "PostgreSQL Index-Only Scans and Covering Indexes"
    url: https://www.postgresql.org/docs/17/indexes-index-only-scans.html
    kind: reference
  - title: "PostgreSQL Visibility Map"
    url: https://www.postgresql.org/docs/17/storage-vm.html
    kind: reference
---

The previous lesson ended on a hop. An index scan on a heap descends the B-tree to find a ctid, then
goes to the heap page to read the row, because the index held only the key and the address. The idea
of a **covering index** is to remove the reason for that second step: if the index already contains
*every column the query asks for*, there is nothing left to fetch from the heap. The query is answered
from the index alone. PostgreSQL calls that plan an **index-only scan**, and it is the fastest way to
serve a read short of having the answer already in memory.

An index covers a query when the query's output columns and its filter columns are all present in the
index. There are two ways to put a column in an index. You can make it part of the key, which sorts
by it and costs B-tree comparison work, or -- since PostgreSQL 11 -- you can add it with `INCLUDE`,
which stores the column in the leaf entries as a passenger: present for reading, not part of the sort
order. `INCLUDE` is exactly right for a column you want to *return* but never *search by*, because it
makes the index cover the query without paying to keep that column sorted.

```mermaid
flowchart TB
  Q["SELECT v FROM t WHERE k BETWEEN 1 AND 50"] --> D{"Does the index on (k) INCLUDE (v)<br/>hold both k and v?"}
  D -->|"no: index has only k"| HOP["Index Scan: descend to k,<br/>then hop to the heap to read v"]
  D -->|"yes: index has k and v"| ONLY["Index Only Scan: read k and v<br/>from the leaf, no heap hop"]
```

## The catch: the visibility map

There is one wrinkle that makes index-only scans subtler than they look, and it is the reason the
practice matters. A PostgreSQL index entry does not record whether its row is visible to your
transaction -- MVCC visibility lives in the heap tuple, not the index. So even with every column in
the index, the engine must still check *is this row visible to me?*, and naively that check means
going to the heap, which would defeat the whole point.

The escape hatch is the **visibility map**, a tiny bitmap with one bit per heap page that says "every
tuple on this page is visible to everyone." When an index-only scan lands on an entry whose heap page
is marked all-visible, it trusts the map and skips the heap entirely. When the page is *not* marked,
it must fetch the heap tuple to check visibility after all -- a **heap fetch**. The visibility map is
set by `VACUUM`. So a freshly loaded table, never vacuumed, has an empty visibility map, and an
index-only scan on it still hits the heap for every row. Vacuum the table and the same plan drops to
zero heap fetches. The covering index gives you the *possibility* of an index-only scan; VACUUM is
what cashes it in.

## Build one and watch the fetches vanish

Make a table with a key you filter on and a value you return, and index only the key at first.

```console runnable
$ docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
f1f2c5adea781be3a1abb3877db97c3c0d91023b2941fd09626a46ab35237e53
$ wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
$ docker exec pg psql -U postgres -c "CREATE TABLE t (k int, v int, payload text)"
CREATE TABLE
$ docker exec pg psql -U postgres -c "INSERT INTO t SELECT g, g*2, repeat('x',40) FROM generate_series(1,100000) g"
INSERT 0 100000
$ docker exec pg psql -U postgres -c "CREATE INDEX t_k ON t (k)"
CREATE INDEX
$ docker exec pg psql -U postgres -c "ANALYZE t"
ANALYZE
```

The query returns `v` and filters on `k`. The index has `k` but not `v`, so the plan is an ordinary
index scan: it finds the keys in the index and hops to the heap to read each `v`.

```console runnable
$ docker exec pg psql -U postgres -c "EXPLAIN (ANALYZE, COSTS OFF) SELECT v FROM t WHERE k BETWEEN 1 AND 50"
                              QUERY PLAN
----------------------------------------------------------------------
 Index Scan using t_k on t (actual time=0.005..0.011 rows=50 loops=1)
   Index Cond: ((k >= 1) AND (k <= 50))
 Planning Time: 0.254 ms
 Execution Time: 0.039 ms
(4 rows)
```

Now replace the index with one that carries `v` as an `INCLUDE` column, and vacuum the table so the
visibility map is populated.

```console runnable
$ docker exec pg psql -U postgres -c "DROP INDEX t_k"
DROP INDEX
$ docker exec pg psql -U postgres -c "CREATE INDEX t_k_cov ON t (k) INCLUDE (v)"
CREATE INDEX
$ docker exec pg psql -U postgres -c "VACUUM (ANALYZE) t"
VACUUM
```

Ask again, and read the plan carefully.

```console runnable
$ docker exec pg psql -U postgres -c "EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT v FROM t WHERE k BETWEEN 1 AND 50"
                                  QUERY PLAN
-------------------------------------------------------------------------------
 Index Only Scan using t_k_cov on t (actual time=0.005..0.009 rows=50 loops=1)
   Index Cond: ((k >= 1) AND (k <= 50))
   Heap Fetches: 0
   Buffers: shared hit=3
 Planning:
   Buffers: shared hit=81 read=2
 Planning Time: 0.251 ms
 Execution Time: 0.034 ms
(8 rows)
```

Two things changed. The node is now `Index Only Scan using t_k_cov`, and the plan carries a line that
says `Heap Fetches: 0`. The query read `k` to find the range and `v` to return it, both from the index
leaves, and never touched the heap. The `BUFFERS` line confirms it: only index pages were read. That
zero is the whole prize -- the hop from the last lesson, removed.

To see that the zero is really the visibility map's doing, not the covering index's alone, you can
force a page to look un-vacuumed by writing to it, but the cleaner lesson is the inverse you already
saw: before the `VACUUM`, the same covering index would still report heap fetches greater than zero,
because the map had no all-visible bits to trust. Covering index plus vacuum equals zero; either one
alone does not.

## When it is worth it

A covering index is wider than a plain one -- it carries the included columns in every leaf entry --
so it costs more disk, more buffer-pool space, and more write work when those columns change. The
trade is worth it for a hot query that returns a few narrow columns over a selective filter, run
often enough that removing its heap fetches matters. It is a poor trade for a query that returns wide
columns (you would be duplicating the whole row into the index) or runs rarely. And it decays like any
index: if the included column is updated frequently, you pay to maintain the copy in the index on
every such update. The discipline is the same as any index -- cover the queries that are both hot and
narrow, and let the rest pay the hop.

```console runnable
$ docker rm -f pg
pg
```

```quiz
id: cov-definition
question: "What makes an index 'cover' a query, and what plan does that enable?"
options:
  - text: "The index contains every column the query filters on and returns, so the query is answered from the index alone -- an index-only scan with no heap hop"
    correct: true
  - text: "The index is marked UNIQUE, which lets the planner skip the heap"
    correct: false
  - text: "The index is larger than the table, so it contains a copy of the heap"
    correct: false
  - text: "The index is clustered, so the rows are stored inside it"
    correct: false
explain: "An index covers a query when all of the query's referenced columns -- both the ones it filters on and the ones it returns -- are present in the index. Then there is nothing left to read from the heap, and the engine can serve the query with an index-only scan. On a heap that is how you eliminate the per-row heap fetch that an ordinary index scan always pays."
```

```quiz
id: cov-include
question: "You want an index to cover SELECT v FROM t WHERE k = ?, where you search by k and return v. Why use INCLUDE (v) rather than making v part of the key?"
options:
  - text: "INCLUDE stores v in the leaf entries so the index covers the query, without paying to keep v sorted or widening the key, since you never search by v"
    correct: true
  - text: "INCLUDE compresses v, which key columns cannot be"
    correct: false
  - text: "A key can hold only one column, so v must be included"
    correct: false
  - text: "INCLUDE columns are checked for uniqueness, which keys are not"
    correct: false
explain: "You search by k, so k belongs in the key where its sort order is used for the range descent. You only return v, so it needs to be present for reading but not sorted. INCLUDE stores v as a passenger in the leaf entries: the index covers the query, but the B-tree does not pay comparison or ordering cost for v, and the internal (non-leaf) pages stay narrow. That is the exact use case INCLUDE was added for."
```

```quiz
id: cov-visibility
question: "A covering index exists, but EXPLAIN shows an index-only scan with Heap Fetches greater than zero. What is going on, and what fixes it?"
options:
  - text: "The heap pages are not marked all-visible, so the scan must hit the heap to check MVCC visibility; VACUUM populates the visibility map and drops the fetches toward zero"
    correct: true
  - text: "The index is missing a column; adding it removes the fetches"
    correct: false
  - text: "Heap fetches are random noise in EXPLAIN and can be ignored"
    correct: false
  - text: "The query is not selective enough, so the planner secretly ran a sequential scan"
    correct: false
explain: "Index entries do not record visibility -- that lives in the heap tuple under MVCC -- so an index-only scan must still answer 'is this row visible to me?'. The visibility map lets it skip that check for heap pages where every tuple is visible to everyone, but the map is populated by VACUUM. On a freshly loaded, never-vacuumed table the map is empty, so the scan falls back to a heap fetch per row. Vacuum the table and the fetches drop to zero. The covering index makes the index-only scan possible; VACUUM makes it actually avoid the heap."
```

## Practice

```task
id: xc-cover-the-query
title: "Cover a query and drive heap fetches to zero"
goal: |
  A PostgreSQL container `pg` is running with a table `metrics(k int, v int, payload text)` holding
  100000 rows and a plain index `metrics_k` on `k` only. ANALYZE has been run.

  The hot query is `SELECT v FROM metrics WHERE k BETWEEN 1 AND 50`. Right now it plans as an ordinary
  index scan that hops to the heap for every `v`. Make it an index-only scan that touches the heap
  zero times:

  1. Create an index on `k` that also carries `v`, so the index covers the query.
  2. Make the visibility map current so the index-only scan can trust it.

  When you are done, the plan for that query must be an `Index Only Scan` and must report
  `Heap Fetches: 0`. Both halves -- the covering index and the vacuum -- are needed for the zero.
hints:
  - "CREATE INDEX metrics_cov ON metrics (k) INCLUDE (v) puts v in the leaf without adding it to the key."
  - "VACUUM sets the all-visible bits in the visibility map; without it an index-only scan still fetches the heap to check visibility."
  - "Read the plan with EXPLAIN (ANALYZE, COSTS OFF) SELECT v FROM metrics WHERE k BETWEEN 1 AND 50 and look for the Heap Fetches line."
setup: |
  docker rm -f pg >/dev/null 2>&1
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
  docker exec pg psql -U postgres -q -c "CREATE TABLE metrics (k int, v int, payload text)"
  docker exec pg psql -U postgres -q -c "INSERT INTO metrics SELECT g, g*2, repeat('x',40) FROM generate_series(1,100000) g"
  docker exec pg psql -U postgres -q -c "CREATE INDEX metrics_k ON metrics (k)"
  docker exec pg psql -U postgres -q -c "ANALYZE metrics"
checks:
  - name: "The query plans as an index-only scan"
    run: docker exec pg psql -U postgres -tAc "EXPLAIN (COSTS OFF) SELECT v FROM metrics WHERE k BETWEEN 1 AND 50" | grep -q "Index Only Scan" && echo CONFIRMED
    expect: CONFIRMED
    within: 20
  - name: "The index-only scan makes zero heap fetches"
    run: 'docker exec pg psql -U postgres -tAc "EXPLAIN (ANALYZE, COSTS OFF) SELECT v FROM metrics WHERE k BETWEEN 1 AND 50" | grep -q "Heap Fetches: 0" && echo CONFIRMED'
    expect: CONFIRMED
    within: 30
solution: |
  docker exec pg psql -U postgres -c "CREATE INDEX metrics_cov ON metrics (k) INCLUDE (v)"
  docker exec pg psql -U postgres -c "VACUUM (ANALYZE) metrics"
  docker exec pg psql -U postgres -c "EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT v FROM metrics WHERE k BETWEEN 1 AND 50"
```
