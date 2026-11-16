---
id: row-oriented-storage
title: "Row-oriented storage"
summary: "Almost every database you have ever used lays a whole row down together, one tuple after another inside a page. This lesson shows why that layout is exactly right for the work an application server throws at a database all day -- fetch this one row by its key, insert that one row, change a field on a third -- and exactly wrong for the analytical scan. You load a wide table into PostgreSQL and prove two things with the planner's own buffer counts: a point read by key touches a handful of pages, and summing a single column reads the whole table anyway, because the other columns are physically in the way. That second fact is the entire motivation for the column store in the next lesson."
minutes: 30
objectives:
  - Describe the N-ary storage model -- a whole row stored contiguously inside a slotted page
  - "Explain why a row store serves OLTP well: point reads, single-row writes and whole-tuple locality"
  - Show with EXPLAIN (ANALYZE, BUFFERS) that a point read by key touches only a few pages
  - Show that aggregating one column reads every page, because a row store cannot read one column in isolation
  - Capture the buffer counts as evidence and assert the invariant rather than a particular number
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Storage and Retrieval"
    url: https://dataintensive.net/
resources:
  - title: "PostgreSQL -- Database Page Layout"
    url: https://www.postgresql.org/docs/18/storage-page-layout.html
    kind: reference
  - title: "PostgreSQL -- EXPLAIN"
    url: https://www.postgresql.org/docs/18/sql-explain.html
    kind: reference
---

Open almost any database that has ever run a production application -- PostgreSQL, MySQL's InnoDB,
Oracle, SQL Server, SQLite -- and ask how a row is laid out on disk, and you get the same answer.
The whole row sits together. All of its columns, in order, in one contiguous run of bytes, and the
next row sits right after it. A page holds as many whole rows as fit, and the table is a pile of
those pages. This is the **row-oriented** layout, or in the literature the **N-ary storage model**,
NSM, and it is the default because it is the right default for the thing databases were first built
to do.

The thing they were built to do is OLTP: online transaction processing. A user logs in, so fetch
the one row for that user by id. A user places an order, so insert one row into `orders` and one
into `order_items`. A user changes their email, so update one field of one row. The defining shape
of that workload is that it touches **few rows and all of their columns**. You want the whole user
record, not just their email; you write a whole new order, not a single attribute scattered across a
million others. A layout that keeps a row's columns together is a layout that serves one whole row
with one trip to one place, and that is what a row store is.

## A row is contiguous; the page holds rows whole

Earlier in this part you read a single data page: a header, an array of slot pointers growing down
from the top, and the rows themselves growing up from the bottom, each slot pointing at where its
row begins. The thing to hold onto here is what lives inside one of those rows. Every column, laid
out one after another. If the table is `(id, amount, qty, country, note)`, then on disk a row is
`id` then `amount` then `qty` then `country` then `note`, and then the next row's `id` begins.

```mermaid
flowchart TB
  subgraph Page["One 8 KB heap page"]
    direction TB
    H["header + slot array"]
    R1["row 1: id | amount | qty | country | note"]
    R2["row 2: id | amount | qty | country | note"]
    R3["row 3: id | amount | qty | country | note"]
  end
  Q1["point read: WHERE id = 42"] -->|index gives the slot, read one row whole| R2
  Q2["scan: SUM(amount)"] -->|must walk every row, skipping the other 4 columns in each| R1
  Q2 --> R2
  Q2 --> R3
```

Read that diagram twice, because both arrows are the whole lesson. The point read is cheap: an index
turns `id = 42` into "page 7, slot 3", you read that one row, and because the row is contiguous you
have every column the application asked for in a single read. The scan is the uncomfortable one.
`SUM(amount)` needs exactly one column, but `amount` is scattered across the file, eight bytes here,
eight bytes forty bytes later, eight bytes forty bytes after that, with `qty`, `country` and `note`
physically wedged between every pair of values you care about. To read all the `amount` values you
have no choice but to read all the pages, which means reading all the other columns too, and throw
them away. The row store cannot read one column without reading the row it lives in.

## Prove the point read is cheap

Start a PostgreSQL server and wait for it to accept connections -- do not sleep and hope, poll until
it is ready and give up loudly if it never is.

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
c050fbba7c76335e89b417799a325a13926cab1d8cba69a7364ca870b58dfc7f
$ wait-for "docker exec pg pg_isready -U postgres -q" --timeout 60
```

Build a wide-ish table with half a million rows and let the planner learn its shape with `ANALYZE`.
The `note` column is there to make each row fat, the way a real table is fat, so that the cost of
dragging whole rows past a scan is visible.

```console runnable
$ docker exec pg psql -U postgres -q -c "CREATE TABLE wide (id bigint PRIMARY KEY, amount numeric(10,2), qty int, country text, note text)"
$ docker exec pg psql -U postgres -q -c "INSERT INTO wide SELECT g, (random()*1000)::numeric(10,2), (random()*100)::int, (ARRAY['US','GB','DE','FR','IN'])[1+floor(random()*5)::int], repeat('x',48) FROM generate_series(1,500000) g"
$ docker exec pg psql -U postgres -q -c "ANALYZE wide"
```

Now ask for one row by its key, and make the planner show its working with buffers. `BUFFERS`
reports how many 8 KB pages the statement actually touched.

```console runnable
$ docker exec pg psql -U postgres -c "EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT * FROM wide WHERE id = 123456"
                                  QUERY PLAN
------------------------------------------------------------------------------
 Index Scan using wide_pkey on wide (actual time=0.059..0.060 rows=1 loops=1)
   Index Cond: (id = 123456)
   Buffers: shared hit=7
 Planning:
   Buffers: shared hit=73
 Planning Time: 1.236 ms
 Execution Time: 0.220 ms
(7 rows)
```

The plan is an **Index Scan**, and the buffer line is tiny -- a few pages for the two or three
levels of the primary-key B-tree, plus the one heap page that holds the row. That is the whole cost
of a point read: the height of an index plus one. It does not grow with the table. A billion-row
table answers the same point read with the same handful of page reads, because a B-tree's depth
grows like the logarithm of the row count and stays in single digits for any table you will ever
build. This is why your application server can fire thousands of `SELECT ... WHERE id = ?` a second
at a row store and the database barely notices.

## Prove the scan reads every column whether it wants to or not

Now the analytical question. Sum one numeric column across the whole table.

```console runnable
$ docker exec pg psql -U postgres -c "EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT sum(amount) FROM wide"
                                         QUERY PLAN
---------------------------------------------------------------------------------------------
 Finalize Aggregate (actual time=55.056..61.734 rows=1 loops=1)
   Buffers: shared hit=6173
   ->  Gather (actual time=54.745..61.709 rows=3 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         Buffers: shared hit=6173
         ->  Partial Aggregate (actual time=49.976..49.978 rows=1 loops=3)
               Buffers: shared hit=6173
               ->  Parallel Seq Scan on wide (actual time=0.017..27.683 rows=166667 loops=3)
                     Buffers: shared hit=6173
 Planning:
   Buffers: shared hit=68 read=4
 Planning Time: 0.747 ms
 Execution Time: 61.956 ms
(14 rows)
```

The plan is a **Seq Scan** under an Aggregate, and the buffer count is now the entire table -- every
page, because the only way to visit every `amount` is to visit every row. Here is the part that
makes the row store's limitation concrete rather than abstract: sum a *different* single column and
the cost is identical.

```console runnable
$ docker exec pg psql -U postgres -c "EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT sum(qty) FROM wide"
                                         QUERY PLAN
---------------------------------------------------------------------------------------------
 Finalize Aggregate (actual time=37.430..42.014 rows=1 loops=1)
   Buffers: shared hit=6173
   ->  Gather (actual time=37.188..42.005 rows=3 loops=1)
         Workers Planned: 2
         Workers Launched: 2
         Buffers: shared hit=6173
         ->  Partial Aggregate (actual time=34.221..34.222 rows=1 loops=3)
               Buffers: shared hit=6173
               ->  Parallel Seq Scan on wide (actual time=0.014..18.946 rows=166667 loops=3)
                     Buffers: shared hit=6173
 Planning:
   Buffers: shared hit=57
 Planning Time: 0.415 ms
 Execution Time: 42.178 ms
(14 rows)
```

Same Seq Scan, same number of pages. `amount` is a `numeric` and `qty` is a four-byte int and they
have nothing to do with each other, yet summing either one costs exactly the same, because the work
is not "read the amount values" or "read the qty values", it is "read every page of the table". The
bytes you wanted are a tiny fraction of the bytes you had to read. On this table the `note` column
alone is forty-odd bytes of every row and no analytical query ever looks at it, and you pay to read
it on every scan regardless. Check how big the table is to feel the waste:

```console runnable
$ docker exec pg psql -U postgres -c "SELECT pg_size_pretty(pg_relation_size('wide'))"
 pg_size_pretty
----------------
 48 MB
(1 row)
```

A scan of that whole size, to add up one skinny column. That ratio -- bytes read over bytes wanted
-- is the number the column store in the next lesson drives toward one, and it is why nobody runs a
dashboard query over a billion rows against a row store if they can help it.

## Why the same layout is perfect for writes

The scan looks bad in isolation, but do not forget what the layout buys. A write in OLTP is a whole
row, and a whole row is one contiguous thing to append or stamp out. Insert an order and the
database writes one record into one page and one entry into each relevant index; it does not have to
touch five separate column files and keep them aligned. A transaction that inserts into three tables
touches three places, logs them in the write-ahead log you met earlier, and commits them atomically.
The unit the application thinks in -- a row, a record, an entity -- is the unit the storage engine
stores, so there is no impedance between them. Point write, point read, whole tuple: the row store
and the transactional workload are made for each other, which is exactly why it took the analytical
workload, with its opposite shape, to force a different layout into existence.

```console runnable
$ docker rm -f pg
pg
```

## Practice

```task
id: xr-point-vs-scan
title: "The point read is cheap, the scan reads everything"
goal: |
  The setup has started a PostgreSQL server in a container named `pg` and built a wide table `wide`
  with 300,000 rows: a `bigint` primary key `id`, a `numeric` `amount`, an `int` `qty`, a `country`
  and a fat `note` column. Statistics are already gathered.

  Prove, from the planner's own buffer accounting, the two facts that define a row store. Capture
  each as evidence so the checks assert an invariant and not a page count that drifts with the
  sandbox.

  1. A point read by key uses an Index Scan. Run `EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT * FROM wide WHERE id = 42`
     and capture `point_index ok=1` if the plan contains `Index Scan`, else `ok=0`.
  2. An aggregate over one column uses a Seq Scan. Run the same EXPLAIN on `SELECT sum(amount) FROM wide`
     and capture `scan_seq ok=1` if the plan contains `Seq Scan`, else `ok=0`.
  3. A row store reads all columns no matter which one you want. Measure the total buffers (shared
     hit plus shared read) for `SELECT sum(amount)` and for `SELECT sum(qty)`; they must be equal.
     Capture `row_reads_all ok=1` if the two totals match, else `ok=0`.

  The buffer totals are transient, so capture a boolean verdict with `cap` and let the checks assert
  it with `assert-evidence`, exactly as the partial-failure lab did.
hints:
  - "Get the plan text with `docker exec pg psql -U postgres -c \"EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) <query>\"` and pipe it to `grep -q 'Index Scan'`."
  - "FORMAT JSON makes the buffer numbers machine-readable: `grep -oE '\"Shared (Hit|Read) Blocks\": [0-9]+'`, keep the trailing number, and sum with awk."
  - "Both aggregates are Seq Scans over the same table, so their total block counts are equal regardless of what is already cached; sum hit and read together so the cache split does not matter."
  - "`cap row_reads_all ok=1` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence row_reads_all --where ok=1` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg >/dev/null 2>&1
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec pg pg_isready -U postgres -q" --timeout 60
  docker exec pg psql -U postgres -q -c "CREATE TABLE wide (id bigint PRIMARY KEY, amount numeric(10,2), qty int, country text, note text)"
  docker exec pg psql -U postgres -q -c "INSERT INTO wide SELECT g, (random()*1000)::numeric(10,2), (random()*100)::int, (ARRAY['US','GB','DE','FR','IN'])[1+floor(random()*5)::int], repeat('x',48) FROM generate_series(1,300000) g"
  docker exec pg psql -U postgres -q -c "ANALYZE wide"
checks:
  - name: "the point read used an index scan"
    run: assert-evidence point_index --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the column aggregate used a sequential scan"
    run: assert-evidence scan_seq --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "summing either column read the same number of pages"
    run: assert-evidence row_reads_all --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the point read still returns exactly its one row"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM wide WHERE id = 42"
    expect: "1"
    within: 15
solution: |
  docker exec pg psql -U postgres -c "EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT * FROM wide WHERE id = 42" | grep -q 'Index Scan' && cap point_index ok=1 || cap point_index ok=0
  docker exec pg psql -U postgres -c "EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT sum(amount) FROM wide" | grep -q 'Seq Scan' && cap scan_seq ok=1 || cap scan_seq ok=0
  blk() { docker exec pg psql -U postgres -tAc "EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) SELECT sum($1) FROM wide" | grep -oE '"Shared (Hit|Read) Blocks": [0-9]+' | grep -oE '[0-9]+$' | awk '{s+=$1} END{print s+0}'; }
  a=$(blk amount)
  b=$(blk qty)
  awk -v a="$a" -v b="$b" 'BEGIN{m=a>b?a:b; d=a>b?a-b:b-a; exit !(m>0 && d/m<=0.05)}' && cap row_reads_all ok=1 || cap row_reads_all ok=0
```

```quiz
id: ro-nsm
question: "In the N-ary storage model a row store uses, how are a single row's columns arranged on disk?"
options:
  - text: "Contiguously, all of that row's columns together, with the next row's columns immediately after"
    correct: true
  - text: "Each column in its own file, so column 1 of every row is together, then column 2 of every row"
    correct: false
  - text: "Sorted by value within each column, independent of which row they came from"
    correct: false
  - text: "Compressed into a dictionary shared across all rows, with the row holding only codes"
    correct: false
explain: "NSM stores whole tuples back to back inside a page: id, amount, qty, country, note for row one, then the same for row two. That is why fetching one row by key hands the application every column it asked for from one place, and why summing a single column has to walk past all the other columns in every row. The arrangement where each column lives in its own run of bytes is the column store, which is the next lesson."
```

```quiz
id: ro-point-cost
question: "What is the cost of a point read `SELECT * FROM t WHERE id = 42` on the primary key of a row store, as the table grows?"
options:
  - text: "Roughly the height of the index plus one heap page -- a handful of pages that barely grows with the table"
    correct: true
  - text: "Proportional to the number of rows, because the engine scans to find the key"
    correct: false
  - text: "One page always, regardless of index depth, because the key is hashed to a location"
    correct: false
  - text: "Proportional to the number of columns, since each column is fetched separately"
    correct: false
explain: "An index turns the equality into a location in two or three hops down a B-tree, then one read of the heap page that holds the row. The B-tree's depth grows like the logarithm of the row count, so it stays in single digits for any real table, and the whole row is contiguous so the one heap read returns every column. That flat cost as the table grows is why OLTP traffic lives happily on a row store."
```

```quiz
id: ro-scan-waste
question: "On a wide row-store table, why does `SELECT sum(amount)` cost the same as `SELECT sum(qty)` even though the columns differ in type and width?"
options:
  - text: "Because reading either column means reading every page of the table, since the wanted values are scattered among all the other columns of every row"
    correct: true
  - text: "Because PostgreSQL rewrites both into the same plan and caches the result"
    correct: false
  - text: "Because numeric and integer columns are stored in a shared side file of equal size"
    correct: false
  - text: "Because the aggregate reads only statistics, not the table, so the column does not matter"
    correct: false
explain: "The work is not 'read the amount values', it is 'visit every row', and a row cannot be visited without dragging all its columns off disk. Both queries are Seq Scans over the same pages, so both read the whole table including the fat note column no query wants. The ratio of bytes wanted to bytes read is terrible for analytics, and driving that ratio toward one is precisely what the column store exists to do."
```

```mistakes
- mistake: "Assuming a column store is simply a faster row store, so a row store is always the safe default"
  fix: "They are tuned for opposite workloads. A row store is the right default for OLTP -- point reads and single-row writes -- and the wrong tool for a scan-and-aggregate over billions of rows, where it reads every column to touch one. Match the layout to the access pattern, not to habit."
- mistake: "Reading relpages or the table size and assuming a point read must scan it"
  fix: "A point read by an indexed key touches the index height plus one heap page, independent of table size. Only a scan touches every page. Confirm which plan you got with EXPLAIN before reasoning about cost -- Index Scan and Seq Scan are different universes."
- mistake: "Dropping narrow columns to speed up an analytical scan on a row store"
  fix: "A scan reads whole pages, so the wanted column's width barely moves the cost; it is the other columns wedged into every row that you pay for. Narrowing one column helps a little; the real fix for analytics is a layout that stores each column separately, which is the column store."
```
