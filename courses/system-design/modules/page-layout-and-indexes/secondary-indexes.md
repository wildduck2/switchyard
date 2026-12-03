---
id: secondary-indexes
title: "Secondary indexes"
summary: "A secondary index is a second sorted structure that maps a key you search by to the address of the row that holds it. It turns a full-table scan into a narrow descent, which is the whole reason indexes exist; but on a heap it adds a hop, because the index gives you the row's address and you still have to go to the heap to read the row. This lesson builds a secondary index on a real PostgreSQL table, reads the plan flipping from a sequential scan to an index scan, and names the extra heap fetch that the next lesson learns to remove."
minutes: 30
objectives:
  - "Explain what a secondary index stores and why it needs a hop to the heap to read the row"
  - "Read an EXPLAIN plan change from a sequential scan to an index scan when an index is added"
  - "Describe the cost an index adds to writes and the scan it saves on reads"
  - "Capture which plan the query used as evidence and assert the invariant on the capture"
sandbox: { profile: linux, addons: [docker, docker-tools], nodes: 1 }
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Storage and Retrieval (Chapter 4)"
    url: https://dataintensive.net/
  - title: "Database Internals -- Ubiquitous B-Trees (Part 1)"
    url: https://www.databass.dev/
resources:
  - title: "PostgreSQL Indexes"
    url: https://www.postgresql.org/docs/17/indexes.html
    kind: reference
  - title: "PostgreSQL Using EXPLAIN"
    url: https://www.postgresql.org/docs/17/using-explain.html
    kind: guide
---

Without an index, finding the rows where `k = 42` means reading every page of the table and testing
every row -- a sequential scan, whose cost grows with the whole table no matter how few rows match.
A **secondary index** is the fix: a separate structure, almost always a B-tree, that holds the
values of one or more columns in sorted order, each paired with the address of the row it came from.
Searching it is a descent of a few levels instead of a sweep of millions of rows.

It is called *secondary* to distinguish it from the primary structure that holds the rows. On a
PostgreSQL heap every index is secondary in this sense -- even the primary-key index, which is just a
unique B-tree that happens to point into the heap like any other. The index stores `(key -> ctid)`.
And that is the subtlety this whole lesson turns on: the index gives you the ctid, the *address*, not
the row. To actually read the row's columns you take that ctid and go to the heap page it names. That
second access is the **heap fetch**, and it is the hop a secondary index on a heap cannot avoid.

```mermaid
flowchart LR
  Q["SELECT * WHERE k = 42"] --> IDX["index on k<br/>descend B-tree to 42"]
  IDX -->|"ctid (37, 9)"| HEAP["heap page 37<br/>read line pointer 9, read the tuple"]
  HEAP --> ROW["the row's columns"]
```

So an index scan on a heap is two reads, not one: the index pages to find the ctid, then the heap
page to read the row. For a handful of matching rows that is still enormously cheaper than scanning
the table. For a query that matches a large fraction of the table it can be *worse* than a sequential
scan, because you pay the index descent and then a scattered heap fetch per row, and the planner
knows this -- it will refuse an index it judges unselective and scan the table instead.

## Watch the plan flip

Build a table big enough that a sequential scan is visibly the wrong choice for a point lookup.

```console runnable
$ docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
e48fcc8132e02239260fd75355dd2a8bcec200b2245b343ff28079d2c1037983
$ wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
$ docker exec pg psql -U postgres -c "CREATE TABLE events (k int, payload text)"
CREATE TABLE
$ docker exec pg psql -U postgres -c "INSERT INTO events SELECT g, repeat('x',40) FROM generate_series(1,100000) g"
INSERT 0 100000
$ docker exec pg psql -U postgres -c "ANALYZE events"
ANALYZE
```

With no index on `k`, a point lookup has no choice but to read the whole table.

```console runnable
$ docker exec pg psql -U postgres -c "EXPLAIN (COSTS OFF) SELECT * FROM events WHERE k = 42"
     QUERY PLAN
--------------------
 Seq Scan on events
   Filter: (k = 42)
(2 rows)
```

The plan is a `Seq Scan` with a filter on `k`. Now add the index and ask again.

```console runnable
$ docker exec pg psql -U postgres -c "CREATE INDEX events_k ON events (k)"
CREATE INDEX
$ docker exec pg psql -U postgres -c "EXPLAIN (COSTS OFF) SELECT * FROM events WHERE k = 42"
             QUERY PLAN
-------------------------------------
 Index Scan using events_k on events
   Index Cond: (k = 42)
(2 rows)
```

The plan is now an `Index Scan using events_k`. The engine descends the B-tree to the entry for 42,
reads the ctid, and fetches the one heap page that holds the row, instead of reading all of `events`.
Turn on `BUFFERS` with a real execution and you can see both halves of the work -- the index pages and
the heap page -- and how few of them there are.

```console runnable
$ docker exec pg psql -U postgres -c "EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT * FROM events WHERE k = 42"
                                  QUERY PLAN
-------------------------------------------------------------------------------
 Index Scan using events_k on events (actual time=0.021..0.021 rows=1 loops=1)
   Index Cond: (k = 42)
   Buffers: shared hit=1 read=2
 Planning:
   Buffers: shared hit=64
 Planning Time: 0.159 ms
 Execution Time: 0.045 ms
(7 rows)
```

The buffer count is a tiny number of pages: a couple of index pages down to the leaf, plus the one
heap page the ctid pointed at. Compare that with the sequential scan, which had to touch every page of
the table. That difference -- a handful of pages versus the whole relation -- is what the index bought.

## What the index costs

An index is not free, and the cost falls on writes. Every `INSERT` must add an entry to every index
on the table, in sorted position, which may split a B-tree page. Every `UPDATE` that changes an
indexed column must move the entry. Every `DELETE` leaves an entry to be cleaned up later. A table
with eight indexes turns one row insert into nine structures to maintain, and that write amplification
is the reason "just add an index" is not always the answer -- a write-heavy table pays for every index
on every write, forever, to speed up the reads that use them.

The second cost is space: an index is a copy of its key columns plus a ctid per row, so a wide index
on a big table is itself a big object on disk and in the buffer pool. The rule of thumb that falls out
of this is to index the columns you filter and join on, and no more -- each index is a standing bet
that the reads it serves are worth the writes and space it costs.

## Capture which plan ran, then assert it

Whether the planner picks the index depends on the statistics and the predicate, and you should never
assert on a live plan by eye. Capture which scan the query used as a line of evidence, then assert the
invariant against the record. That is the pattern the practice task uses: run the point lookup's plan,
record whether it was an index scan or a sequential scan, and assert that once the index exists the
lookup uses it.

```console runnable
$ docker rm -f pg
pg
```

```quiz
id: si-what-it-stores
question: "On a PostgreSQL heap, what does a secondary index actually store, and why does reading a row through it take a second access?"
options:
  - text: "It stores the key paired with the row's ctid; the index gives you the address, so you still have to go to the heap page named by the ctid to read the row's columns"
    correct: true
  - text: "It stores a full copy of every row, so no second access is ever needed"
    correct: false
  - text: "It stores the key paired with the row's byte offset in memory, which is always already cached"
    correct: false
  - text: "It stores only the key; the row is found by scanning the table for that key"
    correct: false
explain: "A heap secondary index maps key to ctid. The descent finds the ctid cheaply, but a ctid is an address, not a row, so the engine must then read the heap page the ctid names to get the columns -- the heap fetch. That hop is cheap when few rows match and expensive and scattered when many do, which is why the planner weighs selectivity before choosing an index scan over a sequential scan."
```

```quiz
id: si-plan-flip
question: "A point lookup on a 100k-row table plans as a Seq Scan. You add a B-tree index on the filtered column and ANALYZE. What changes, and what does the index scan do?"
options:
  - text: "The plan becomes an Index Scan: the engine descends the B-tree to the matching key, reads the ctid, and fetches just the heap page that holds the row, touching a handful of pages instead of the whole table"
    correct: true
  - text: "Nothing changes; the planner ignores indexes for equality predicates"
    correct: false
  - text: "The plan becomes a Seq Scan in parallel, splitting the table across workers"
    correct: false
  - text: "The index replaces the table, so the heap is deleted"
    correct: false
explain: "With a selective equality predicate and an index, the planner switches from reading every page to descending the index and fetching only the matching heap page(s). EXPLAIN (ANALYZE, BUFFERS) shows the small page count: a few index pages plus the heap page(s) the ctids point at. The index does not replace the heap; it is a second structure that points into it, which is exactly why the heap fetch still happens."
```

```quiz
id: si-write-cost
question: "Why is 'just add an index' a poor default on a write-heavy table?"
options:
  - text: "Every index must be maintained on every write -- inserts add a sorted entry, updates move it, deletes leave cleanup -- so N indexes turn one row write into N+1 structures to maintain, plus the space each index occupies"
    correct: true
  - text: "Indexes slow down reads, which matters more on write-heavy tables"
    correct: false
  - text: "An index can only be added while the table is empty"
    correct: false
  - text: "Indexes are stored in memory and compete with the operating system"
    correct: false
explain: "An index is a standing cost paid on every write to keep it in sorted order, and a standing space cost on disk and in the buffer pool. On a read-heavy table that trade is usually worth it; on a write-heavy table each extra index multiplies the write work. The discipline is to index the columns you actually filter and join on and no more, and to treat each index as a bet that its reads outweigh its writes."
```

## Practice

```task
id: xs-add-the-index
title: "Add the index and capture the plan it buys"
goal: |
  A PostgreSQL container `pg` is running with a table `visits(k int, payload text)` holding 100000
  rows and no index on `k`. ANALYZE has already been run. The evidence file has been reset.

  Make the point lookup `SELECT * FROM visits WHERE k = 42` use an index, and capture proof that it
  does:

  1. Create a B-tree index on `k`.
  2. Run the plan for that lookup, and capture the event `lookup` with field `plan=index` if the plan
     uses an index scan, or `plan=seq` if it is still a sequential scan. Capture the real result, do
     not assume it.

  The checks assert the captured evidence and confirm the index exists, so both the index and the
  capture have to be real.
hints:
  - "CREATE INDEX visits_k ON visits (k) builds the secondary index."
  - "Grep the plan to decide what to capture: docker exec pg psql -U postgres -tAc \"EXPLAIN (COSTS OFF) SELECT * FROM visits WHERE k = 42\" | grep -q 'Index Scan' && cap lookup plan=index || cap lookup plan=seq"
  - "cap appends one JSON line to /tmp/evidence.jsonl; assert-evidence lookup --where plan=index reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg >/dev/null 2>&1
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
  docker exec pg psql -U postgres -q -c "CREATE TABLE visits (k int, payload text)"
  docker exec pg psql -U postgres -q -c "INSERT INTO visits SELECT g, repeat('x',40) FROM generate_series(1,100000) g"
  docker exec pg psql -U postgres -q -c "ANALYZE visits"
checks:
  - name: "The captured plan shows the lookup used an index scan"
    run: assert-evidence lookup --where plan=index >/dev/null && echo CONFIRMED
    expect: CONFIRMED
    within: 20
  - name: "A B-tree index on k actually exists"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM pg_indexes WHERE tablename='visits' AND indexdef LIKE '%(k)%'"
    expect: "1"
    within: 20
solution: |
  docker exec pg psql -U postgres -c "CREATE INDEX visits_k ON visits (k)"
  docker exec pg psql -U postgres -tAc "EXPLAIN (COSTS OFF) SELECT * FROM visits WHERE k = 42" | grep -q 'Index Scan' && cap lookup plan=index || cap lookup plan=seq
```
