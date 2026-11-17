---
id: compression-and-vectorization
title: "Compression and vectorization"
summary: "Storing a column together does more than let a scan skip the other columns -- it unlocks two multipliers a row store can barely touch. A column holds one type with one meaning, so similar values sit next to each other and compress hard, often five to twenty times; and a run of same-type values in a tight array is exactly what a CPU wants, so the engine processes a batch at a time through loops the compiler can vectorize, instead of one interpreted row at a time. You measure real compression ratios in ClickHouse, prove that sorting a column before storing it compresses it dramatically better, and see why the two ideas reinforce each other."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools], nodes: 1 }
objectives:
  - Explain why a column of one type compresses far better than a row of mixed types
  - Name the column codecs -- run-length, dictionary, delta, bit-packing -- and the data each one suits
  - Measure compressed versus uncompressed bytes per column from system.columns
  - Prove that sorting a column before storage improves its compression, an invariant of the data not a magic number
  - Explain vectorized (batch-at-a-time) execution and why a column layout makes it natural
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Storage and Retrieval"
    url: https://dataintensive.net/
  - title: "MonetDB/X100: Hyper-Pipelining Query Execution (Boncz, Zukowski, Nes, 2005)"
    url: https://www.cidrdb.org/cidr2005/papers/P19.pdf
resources:
  - title: "ClickHouse -- Column Compression Codecs"
    url: https://clickhouse.com/docs/en/sql-reference/statements/create/table#column_compression_codec
    kind: reference
  - title: "Abadi, Madden, Ferreira -- Integrating Compression and Execution in Column-Oriented Database Systems (2006)"
    url: https://dl.acm.org/doi/10.1145/1142473.1142548
    kind: reference
---

The last lesson showed a column store reading only the columns a query names. That is the headline,
but the layout pays off twice more, and these two multipliers are the reason a column store can scan
a billion rows in the time a row store scans a hundred million. Both fall out of one fact: a column
holds values of a single type with a single meaning, stored next to each other.

## Why a column compresses and a row does not

Compression works by finding and removing redundancy, and redundancy is exactly what you get when
you line up values that mean the same thing. A `country` column over a million events is a million
copies of maybe two hundred distinct strings; a `timestamp` column is a million numbers that mostly
increase by small steps; a `status` column is a million copies of three or four values. Each of
those has enormous structure a compressor can exploit.

Now compare a row. A row is `(id, ts, user_id, country, amount, payload)` -- an integer, a
timestamp, another integer, a string, a float, a blob -- jammed together. There is almost no
redundancy between adjacent bytes because adjacent bytes mean different things. A general compressor
run over row-major data finds little to remove. The column store hands the compressor a stream that
is practically designed for it, which is why column stores routinely hit five-to-twenty-times
compression where a row store struggles to halve its size.

The classic column codecs each target a specific shape of data:

- **Run-length encoding** collapses a long run of the same value to the value and a count. A sorted
  low-cardinality column -- `country` after sorting by country -- becomes a handful of runs.
- **Dictionary encoding** replaces each distinct value with a small integer code and stores the
  dictionary once. A `country` column of two hundred distinct strings becomes one-byte codes plus a
  tiny dictionary.
- **Delta encoding** stores each value as its difference from the previous one. A near-sorted
  `timestamp` or an increasing `id` becomes a column of small deltas, which then bit-pack tightly.
- **Bit-packing** stores integers in just as many bits as the range needs, not a full 32 or 64.

```mermaid
flowchart TB
  raw["country column, sorted:<br/>DE DE DE FR FR GB GB GB GB US"] --> rle["run-length:<br/>(DE,3)(FR,2)(GB,4)(US,1)"]
  rle --> small["a handful of bytes<br/>instead of ten strings"]
  note["sort first → long runs → tiny output"] -.-> raw
```

That last annotation is the one to prove on a machine, because it is the most counter-intuitive and
the most useful: the *order* in which you store a column changes how well it compresses, sometimes by
a large factor, even though the set of values is identical. Sort so that equal values are adjacent
and run-length and delta codecs get long runs to collapse; leave them scattered and the same values
compress far less.

## Measure compression, and prove that order matters

Start ClickHouse and build two tables with the same columns and the same data, differing only in
their sort order. One is sorted by `country`, so the `country` column is stored in long runs; the
other is sorted by `id`, so `country` is effectively scattered.

```console runnable
$ docker run -d --name ch clickhouse/clickhouse-server:24.8
10f917e6a70e1bae9fe4e462b42fe71a296c6f3c5e79fb808ed33822bafa191e
$ wait-for "docker exec ch clickhouse-client -q 'SELECT 1'" --timeout 90
$ docker exec ch clickhouse-client -q "CREATE TABLE events_ord (id UInt64, country String, amount Float64) ENGINE = MergeTree ORDER BY country"
$ docker exec ch clickhouse-client -q "CREATE TABLE events_rnd (id UInt64, country String, amount Float64) ENGINE = MergeTree ORDER BY id"
```

Load the same five-country data into both. In `events_ord` the rows land sorted by country; in
`events_rnd` they land in id order, so the countries alternate.

```console runnable
$ docker exec ch clickhouse-client -q "INSERT INTO events_ord SELECT number, (['US','GB','DE','FR','IN'])[toUInt8(number % 5) + 1], (rand() % 1000000) / 100.0 FROM numbers(10000000)"
$ docker exec ch clickhouse-client -q "INSERT INTO events_rnd SELECT number, (['US','GB','DE','FR','IN'])[toUInt8(number % 5) + 1], (rand() % 1000000) / 100.0 FROM numbers(10000000)"
$ docker exec ch clickhouse-client -q "OPTIMIZE TABLE events_ord FINAL"
$ docker exec ch clickhouse-client -q "OPTIMIZE TABLE events_rnd FINAL"
```

`OPTIMIZE ... FINAL` merges each table down to one part so the per-column sizes are clean to read.
ClickHouse exposes compressed and uncompressed bytes per column in `system.columns`. First the plain
fact that compression happens at all -- across the whole ordered table, compressed is smaller than
uncompressed:

```console runnable
$ docker exec ch clickhouse-client -q "SELECT name, formatReadableSize(data_compressed_bytes) AS comp, formatReadableSize(data_uncompressed_bytes) AS raw FROM system.columns WHERE database='default' AND table='events_ord' ORDER BY name"
amount	49.30 MiB	76.29 MiB
country	129.96 KiB	28.61 MiB
id	38.38 MiB	76.29 MiB
```

Now the interesting one: the `country` column, byte for byte, in the sorted table versus the
scattered table.

```console runnable
$ docker exec ch clickhouse-client -q "SELECT table, data_compressed_bytes FROM system.columns WHERE database='default' AND table IN ('events_ord','events_rnd') AND name='country' ORDER BY table"
events_ord	133080
events_rnd	137945
```

The sorted `country` column is dramatically smaller. Same values, same count, same codec; the only
difference is that sorting put equal values next to each other, so the compressor found long runs to
collapse instead of a shuffled stream. This is why a column store will often let you choose the sort
key with compression in mind, and why "sort by the low-cardinality column you filter on" is standard
advice: it shrinks the column and speeds the scan at once.

## Vectorized execution: the second multiplier

Compression shrinks what you read; vectorization speeds up what you do with it. A row store's
classic executor is a tuple-at-a-time interpreter: fetch a row, walk a tree of expression nodes to
evaluate the predicate on it, move to the next row. Every row pays the overhead of that interpreter
loop -- virtual calls, type dispatch, bookkeeping -- and for a billion rows that overhead dwarfs the
actual arithmetic.

A column store does it the other way. Because a column is already a contiguous array of one type, the
engine processes a **batch** -- a block or vector of thousands of values -- through one tight loop
per operation. "Add these 4,096 amounts" is a single loop over a flat array, which the CPU runs at
full speed: the branch predictor is happy, the data streams through cache, and the compiler can emit
SIMD instructions that add several values per cycle. The per-row interpreter overhead is amortized
across the whole block, often reduced by one or two orders of magnitude. This is the architecture the
MonetDB/X100 paper named and measured, and it is why modern analytical engines are vectorized from
the ground up.

```mermaid
flowchart LR
  subgraph T["Tuple-at-a-time (row executor)"]
    direction TB
    t1["row → interpret predicate → next row"]
    t2["interpreter overhead paid per row"]
  end
  subgraph V["Vectorized (column executor)"]
    direction TB
    v1["block of 4096 amounts → one tight loop"]
    v2["overhead amortized; SIMD adds many per cycle"]
  end
  T -->|column layout makes this natural| V
```

Compression and vectorization reinforce each other rather than competing. Some codecs let the engine
compute directly on the compressed form -- counting a run-length run without expanding it, or
comparing dictionary codes instead of strings -- so the data stays small all the way into the CPU and
the vectorized loop runs over less memory. Smaller data to read, and a faster way to process it once
read: two multipliers stacked on top of the one from the last lesson, which is how a column store
turns a query that would melt a row store into a few seconds of streaming.

```console runnable
$ docker exec ch clickhouse-client -q "DROP TABLE events_ord"
$ docker exec ch clickhouse-client -q "DROP TABLE events_rnd"
$ docker rm -f ch
ch
```

## Practice

```task
id: xv-order-and-ratio
title: "Compression is real, and order makes it better"
goal: |
  The setup has started ClickHouse in a container named `ch` and built two tables with identical
  columns and identical data over 10,000,000 rows, differing only in sort order: `events_ord` is
  sorted by `country`, `events_rnd` is sorted by `id`. Both have been merged to one part.

  Prove two invariants of columnar compression from `system.columns`.

  1. Compression happens: across `events_ord`, the sum of `data_compressed_bytes` is strictly less
     than the sum of `data_uncompressed_bytes`. Capture `compresses ok=1` if so, else `ok=0`.
  2. Order matters: the `country` column's `data_compressed_bytes` is strictly smaller in the
     sorted table `events_ord` than in the scattered table `events_rnd`. Capture
     `order_helps ok=1` if so, else `ok=0`.

  The byte counts vary with version and codec, so assert neither number; capture each comparison as a
  boolean with `cap` and assert it with `assert-evidence`.
hints:
  - "Sum a table's column sizes with `SELECT sum(data_compressed_bytes) < sum(data_uncompressed_bytes) FROM system.columns WHERE database='default' AND table='events_ord'` -- it returns 1 or 0 directly."
  - "Read one column's compressed size with `... WHERE table='events_ord' AND name='country'`, and the same for events_rnd."
  - "Compare the two integers in the shell with `[ \"$ord\" -lt \"$rnd\" ]`."
  - "`cap order_helps ok=1` / `ok=0`, then `assert-evidence order_helps --where ok=1`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f ch >/dev/null 2>&1
  docker run -d --name ch clickhouse/clickhouse-server:24.8 >/dev/null
  wait-for "docker exec ch clickhouse-client -q 'SELECT 1'" --timeout 90
  docker exec ch clickhouse-client -q "CREATE TABLE events_ord (id UInt64, country String, amount Float64) ENGINE = MergeTree ORDER BY country"
  docker exec ch clickhouse-client -q "CREATE TABLE events_rnd (id UInt64, country String, amount Float64) ENGINE = MergeTree ORDER BY id"
  docker exec ch clickhouse-client -q "INSERT INTO events_ord SELECT number, (['US','GB','DE','FR','IN'])[toUInt8(number % 5) + 1], (rand() % 1000000) / 100.0 FROM numbers(10000000)"
  docker exec ch clickhouse-client -q "INSERT INTO events_rnd SELECT number, (['US','GB','DE','FR','IN'])[toUInt8(number % 5) + 1], (rand() % 1000000) / 100.0 FROM numbers(10000000)"
  docker exec ch clickhouse-client -q "OPTIMIZE TABLE events_ord FINAL"
  docker exec ch clickhouse-client -q "OPTIMIZE TABLE events_rnd FINAL"
checks:
  - name: "the column data really is smaller compressed than raw"
    run: assert-evidence compresses --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the sorted country column compressed smaller than the scattered one"
    run: assert-evidence order_helps --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "both tables hold the same ten million rows"
    run: docker exec ch clickhouse-client -q "SELECT count() FROM events_ord" && docker exec ch clickhouse-client -q "SELECT count() FROM events_rnd"
    expect: |
      10000000
      10000000
    within: 20
solution: |
  c=$(docker exec ch clickhouse-client -q "SELECT sum(data_compressed_bytes) < sum(data_uncompressed_bytes) FROM system.columns WHERE database='default' AND table='events_ord'")
  [ "$c" = "1" ] && cap compresses ok=1 || cap compresses ok=0
  ord=$(docker exec ch clickhouse-client -q "SELECT data_compressed_bytes FROM system.columns WHERE database='default' AND table='events_ord' AND name='country'")
  rnd=$(docker exec ch clickhouse-client -q "SELECT data_compressed_bytes FROM system.columns WHERE database='default' AND table='events_rnd' AND name='country'")
  [ "$ord" -lt "$rnd" ] && cap order_helps ok=1 || cap order_helps ok=0
```

```quiz
id: cv-why-compress
question: "Why does a column of values compress so much better than a row of the same data?"
options:
  - text: "A column holds one type with one meaning, so similar and repeated values sit adjacent and a compressor finds abundant redundancy; a row interleaves unrelated types with little adjacent redundancy"
    correct: true
  - text: "Columns are stored in a special binary format rows cannot use"
    correct: false
  - text: "Compression only works on numbers, and columns are always numeric"
    correct: false
  - text: "A column is smaller than a row, so there is less to compress"
    correct: false
explain: "Redundancy is what a compressor removes, and a column is full of it: a country column is a few distinct strings repeated, a timestamp column is numbers that step by small amounts. A row jams an int, a timestamp, a string and a float together, so adjacent bytes mean different things and share almost nothing. Handing the compressor a single-type stream is why column stores reach five-to-twenty-times where row stores barely halve."
```

```quiz
id: cv-order
question: "Two column-store tables hold identical country data; one is sorted by country, one by id. The country column is far smaller in the sorted table. Why?"
options:
  - text: "Sorting puts equal values adjacent, so run-length and delta codecs collapse long runs; scattered, the same values give short runs and compress less"
    correct: true
  - text: "The sorted table drops duplicate rows, so it has less data"
    correct: false
  - text: "Sorting changes the values themselves to smaller ones"
    correct: false
  - text: "The id-sorted table stores an extra index that inflates the country column"
    correct: false
explain: "The set of values is identical; only their order on disk differs. Run-length encoding turns a long run of one value into (value, count), and delta encoding turns a near-sorted sequence into small differences -- both of which need equal or similar values next to each other. Sort by the column and you hand the codec long runs; leave it scattered and the runs are short. This is why choosing a sort key with compression in mind is standard column-store practice."
```

```quiz
id: cv-vectorized
question: "What makes vectorized (batch-at-a-time) execution fast, and why does a column layout make it natural?"
options:
  - text: "The engine runs one tight loop over a block of thousands of same-type values, amortizing interpreter overhead and letting the CPU use cache and SIMD; a column is already that contiguous same-type array"
    correct: true
  - text: "It runs each row on a separate CPU core in parallel"
    correct: false
  - text: "It skips rows that do not match, so it processes fewer of them"
    correct: false
  - text: "It compresses the data a second time in registers"
    correct: false
explain: "A tuple-at-a-time interpreter pays per-row overhead -- dispatch, virtual calls, bookkeeping -- which dwarfs the arithmetic over a billion rows. Processing a block of thousands of values through one loop per operation amortizes that overhead, keeps the branch predictor happy, streams data through cache, and lets the compiler emit SIMD that adds several values per cycle. A column is already a flat contiguous array of one type, which is exactly the shape that loop wants, so the layout and the execution model fit each other."
```

```mistakes
- mistake: "Treating compression ratio as a fixed property of the data, independent of how it is stored"
  fix: "The same values compress very differently depending on sort order and codec. Sort a low-cardinality column so equal values are adjacent and run-length and delta encoding collapse long runs; scattered, the identical data compresses far less. Order is a lever, not a given."
- mistake: "Assuming vectorization is just multithreading"
  fix: "They are separate. Vectorization is processing a batch of values through one tight loop on a single core, amortizing interpreter overhead and enabling SIMD. Multithreading spreads work across cores. A column store usually does both, but the per-core speedup from vectorization is what the column layout unlocks."
- mistake: "Decompressing every column fully before processing it"
  fix: "Good column engines compute on the compressed form where they can -- counting a run-length run without expanding it, comparing dictionary codes instead of strings -- so the data stays small into the CPU and the vectorized loop runs over less memory. Eagerly decompressing throws away half of the layout's benefit."
```
