---
id: column-oriented-storage
title: "Column-oriented storage"
summary: "A column store turns the row store's layout ninety degrees: instead of keeping a row's columns together, it keeps a column's values together, each column in its own run of bytes. That one change is what lets a query that touches three columns out of fifty read three columns' worth of disk instead of the whole table. You load tens of millions of rows into ClickHouse, run an aggregate over one column, and read back from its own query log exactly how many bytes it touched -- then prove the defining invariant: reading one column does not read the others, which is the thing a row store can never do."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools], nodes: 1 }
objectives:
  - Describe the decomposition storage model -- each column stored in its own contiguous file
  - "Explain why a column store serves OLAP well: a scan reads only the columns the query names"
  - Load a many-million-row table into ClickHouse and run an aggregate over a single column
  - Read per-query bytes from system.query_log and show one-column reads are cheaper than wide reads
  - Capture the measured bytes as evidence and assert that columns are read independently
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Storage and Retrieval"
    url: https://dataintensive.net/
  - title: "C-Store: A Column-oriented DBMS (Stonebraker et al., 2005)"
    url: https://www.vldb.org/archive/website/2005/program/paper/thu/p553-stonebraker.pdf
resources:
  - title: "ClickHouse documentation"
    url: https://clickhouse.com/docs/en/intro
    kind: docs
  - title: "ClickHouse -- MergeTree engine"
    url: https://clickhouse.com/docs/en/engines/table-engines/mergetree-family/mergetree
    kind: reference
---

The previous lesson ended on a ratio: bytes you wanted over bytes you had to read, and on a row
store doing analytics that ratio is dismal because a column's values are scattered through every row
of the table. A column store fixes it by storing data the other way up. Take the table apart by
column. Put all the `amount` values in one file, all the `qty` values in another, all the `country`
values in a third. Each column becomes its own contiguous run of bytes. The row is no longer a thing
on disk; it is reconstructed on demand by reading the same position out of several column files. This
is the **decomposition storage model**, DSM, and it is the layout behind every analytical engine you
have heard of -- ClickHouse, Vertica, BigQuery's Capacitor, Snowflake, DuckDB, Parquet on disk.

The payoff is immediate and it is exactly the thing the row store could not do. A query that sums one
column reads one column's file and nothing else. The other forty-nine columns of a wide fact table
sit untouched on disk. The ratio of bytes wanted to bytes read goes from terrible to nearly one,
because you read nearly nothing but what you asked for.

```mermaid
flowchart LR
  subgraph Row["Row store: one query, every column read"]
    direction TB
    rr["rows interleave all columns;<br/>SUM(amount) still reads every page"]
  end
  subgraph Col["Column store: one query, one column read"]
    direction TB
    c1["amount file  ← SUM(amount) reads only this"]
    c2["qty file"]
    c3["country file"]
    c4["payload file  (untouched)"]
  end
  Row -. turn the layout 90° .-> Col
```

The cost of this is paid at write time and at row-reconstruction time, and it is a real cost. To
insert one row the engine must append to every column file, keeping them aligned so that position
*n* in each file belongs to the same logical row. To hand you a whole row back -- `SELECT *` for one
id -- it must seek into every column file and stitch the pieces together, which is the row store's
cheap operation turned expensive. A column store is therefore a bad transactional database and a
superb analytical one, the mirror image of the trade-off you just measured. It does not replace the
row store; it is the other half of a pair.

## Load a column store and measure what a scan touches

Start ClickHouse, a column store you can drive from the shell, and wait for it to answer a trivial
query before doing anything else.

```console runnable
$ docker run -d --name ch clickhouse/clickhouse-server:24.8
Unable to find image 'clickhouse/clickhouse-server:24.8' locally
24.8: Pulling from clickhouse/clickhouse-server
43395cb79709: Pull complete
4f4fb700ef54: Pull complete
3f23ad7c063e: Pull complete
765de3e5273c: Pull complete
317a19843873: Pull complete
5977051d5f50: Pull complete
6dccd911f5c6: Pull complete
06ae8a104977: Pull complete
1b9f3c55f9d4: Pull complete
6d6aa44868bd: Download complete
Digest: sha256:1ffa82edee000a42c09313bd9f1293d94c570aee74babc1b3ca9983a35fa597b
Status: Downloaded newer image for clickhouse/clickhouse-server:24.8
9b93b6e3af26cee44c17fb626d554c8ca48014b7dfd4be80f129fbd429c9a15d
$ wait-for "docker exec ch clickhouse-client -q 'SELECT 1'" --timeout 90
```

Build a fact table shaped like event data -- a few skinny numeric columns and one fat string
`payload` that no aggregate will ever touch, the same trick as before, so the waste a row store
would pay is visible here as the bytes a column store declines to read. `ORDER BY id` is ClickHouse's
primary key; it decides how rows are laid out within a part.

```console runnable
$ docker exec ch clickhouse-client -q "CREATE TABLE events (id UInt64, ts DateTime, user_id UInt32, country String, amount Float64, payload String) ENGINE = MergeTree ORDER BY id"
$ docker exec ch clickhouse-client -q "INSERT INTO events SELECT number, now() - (number % 10000000), toUInt32(rand() % 100000), (['US','GB','DE','FR','IN'])[toUInt8(number % 5) + 1], (rand() % 1000000) / 100.0, randomPrintableASCII(30) FROM numbers(20000000)"
```

The `payload` column is thirty bytes of high-entropy random text per row -- deliberately
incompressible and large, so it is unambiguously the most expensive column to read. Now run an
aggregate over one skinny column. `FORMAT Null` throws the result away so you measure the scan, not
the printing, and `--query_id` gives this run a name you can find in the log.

```console runnable
$ docker exec ch clickhouse-client --query_id=q_amount -q "SELECT sum(amount) FROM events FORMAT Null"
```

ClickHouse records every query it ran in `system.query_log`, including `read_bytes`, the number of
bytes it actually read from storage to answer it. Flush the log so the record is on disk, then read
it back.

```console runnable
$ docker exec ch clickhouse-client -q "SYSTEM FLUSH LOGS"
$ docker exec ch clickhouse-client -q "SELECT read_bytes FROM system.query_log WHERE query_id='q_amount' AND type='QueryFinish' ORDER BY event_time DESC LIMIT 1"
160000000
```

Now the proof. Run an aggregate that must read the fat `payload` column instead, and compare.

```console runnable
$ docker exec ch clickhouse-client --query_id=q_payload -q "SELECT sum(length(payload)) FROM events FORMAT Null"
$ docker exec ch clickhouse-client -q "SYSTEM FLUSH LOGS"
$ docker exec ch clickhouse-client -q "SELECT read_bytes FROM system.query_log WHERE query_id='q_payload' AND type='QueryFinish' ORDER BY event_time DESC LIMIT 1"
780000000
```

The `payload` scan reads far more bytes than the `amount` scan -- not a little more, a large multiple
more -- because it read a different, bigger column file and left `amount` alone. Sit with what that
means next to the row store. On PostgreSQL in the last lesson, summing `amount` and summing `qty`
cost *exactly the same* because both read every page. Here, two aggregates over two different columns
cost wildly different amounts, because each one reads only its own column. That difference is not a
tuning detail; it is the definition of a column store. The engine can read one column without
reading the row it belongs to, which is the one thing the row store structurally cannot do.

This is why a dashboard query -- `SELECT country, sum(amount) FROM events GROUP BY country` over a
billion-row table -- is routine on a column store and a disaster on a row store. It names two columns
out of six, so it reads two columns out of six. The other four, including the fat payload, never
leave the disk.

```console runnable
$ docker exec ch clickhouse-client -q "SELECT country, sum(amount) FROM events GROUP BY country ORDER BY country"
DE	20000206133.189632
FR	20000352412.609768
GB	20000773448.639763
IN	20003035599.159756
US	19994226375.73036
$ docker rm -f ch
ch
```

## Practice

```task
id: xc-columns-are-independent
title: "Reading one column does not read the others"
goal: |
  The setup has started ClickHouse in a container named `ch` and loaded a table `events` with
  10,000,000 rows: skinny numeric columns and one fat random `payload` string that no aggregate
  below touches. Prove the invariant that defines a column store -- a scan reads only the columns it
  names -- using the engine's own `read_bytes` accounting.

  1. Run `SELECT sum(amount) FROM events FORMAT Null` with query id `q_amount`.
  2. Run `SELECT sum(length(payload)) FROM events FORMAT Null` with query id `q_payload`.
  3. Flush logs, read `read_bytes` for each from `system.query_log` where `type='QueryFinish'`.
  4. The payload scan must read strictly more bytes than the amount scan, because each read only its
     own column. Capture `col_independent ok=1` if `amount_bytes < payload_bytes`, else `ok=0`.

  The byte counts depend on compression and version, so do not assert a number; capture the
  comparison as a boolean with `cap` and assert it with `assert-evidence`, the way the chaos labs do.
hints:
  - "Name each run with `--query_id=NAME` so you can find its exact row in system.query_log."
  - "`SYSTEM FLUSH LOGS` writes the in-memory log to disk; query system.query_log only after it."
  - "Read a single value with `docker exec ch clickhouse-client -q \"SELECT read_bytes FROM system.query_log WHERE query_id='q_amount' AND type='QueryFinish' ORDER BY event_time DESC LIMIT 1\"`."
  - "Compare two integers in the shell with `[ \"$a\" -lt \"$b\" ]`, then `cap col_independent ok=1` or `ok=0`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f ch >/dev/null 2>&1
  docker run -d --name ch clickhouse/clickhouse-server:24.8 >/dev/null
  wait-for "docker exec ch clickhouse-client -q 'SELECT 1'" --timeout 90
  docker exec ch clickhouse-client -q "CREATE TABLE events (id UInt64, ts DateTime, user_id UInt32, country String, amount Float64, payload String) ENGINE = MergeTree ORDER BY id"
  docker exec ch clickhouse-client -q "INSERT INTO events SELECT number, now() - (number % 10000000), toUInt32(rand() % 100000), (['US','GB','DE','FR','IN'])[toUInt8(number % 5) + 1], (rand() % 1000000) / 100.0, randomPrintableASCII(30) FROM numbers(10000000)"
checks:
  - name: "the one-column scan read fewer bytes than the fat-column scan"
    run: assert-evidence col_independent --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the table really holds all ten million rows"
    run: docker exec ch clickhouse-client -q "SELECT count() FROM events"
    expect: "10000000"
    within: 20
solution: |
  docker exec ch clickhouse-client --query_id=q_amount -q "SELECT sum(amount) FROM events FORMAT Null"
  docker exec ch clickhouse-client --query_id=q_payload -q "SELECT sum(length(payload)) FROM events FORMAT Null"
  docker exec ch clickhouse-client -q "SYSTEM FLUSH LOGS"
  amt=$(docker exec ch clickhouse-client -q "SELECT read_bytes FROM system.query_log WHERE query_id='q_amount' AND type='QueryFinish' ORDER BY event_time DESC LIMIT 1")
  pay=$(docker exec ch clickhouse-client -q "SELECT read_bytes FROM system.query_log WHERE query_id='q_payload' AND type='QueryFinish' ORDER BY event_time DESC LIMIT 1")
  [ "$amt" -lt "$pay" ] && cap col_independent ok=1 || cap col_independent ok=0
```

```quiz
id: co-dsm
question: "In the decomposition storage model a column store uses, what is stored contiguously?"
options:
  - text: "All the values of one column together, each column in its own run of bytes, with rows reconstructed by reading the same position across column files"
    correct: true
  - text: "All the columns of one row together, with the next row immediately after"
    correct: false
  - text: "A single dictionary of all distinct values, shared by every column"
    correct: false
  - text: "Only the primary key column; the rest are computed on read"
    correct: false
explain: "DSM stores each column as its own contiguous file: every amount together, every country together. A logical row is not a physical thing any more -- it is reconstructed by reading position n out of each column file and stitching the pieces. That is the inverse of the row store's NSM, and it is why a query that names three columns reads three columns and leaves the rest on disk."
```

```quiz
id: co-bytes
question: "You sum `amount` and separately sum `length(payload)` on the same column-store table, and the payload scan reads far more bytes. Why?"
options:
  - text: "Each aggregate reads only its own column's file, and the payload column is much larger on disk than the amount column, so it reads more"
    correct: true
  - text: "The payload aggregate is more complex, so the engine reads the table twice"
    correct: false
  - text: "ClickHouse always reads the whole table and the extra bytes are logging overhead"
    correct: false
  - text: "The amount column is cached and payload is not, so the difference is only in memory"
    correct: false
explain: "In a column store the scan reads the file for the column it names and no other. amount is a few bytes per row; payload is thirty random bytes per row and does not compress, so its file is much bigger and summing it reads many more bytes. On a row store these two aggregates cost the same because both read every page; the fact that here they differ is the whole point of the layout."
```

```quiz
id: co-reconstruct
question: "What does a column store make expensive that a row store makes cheap?"
options:
  - text: "Fetching or writing a whole row -- it must seek into every column file and align them, instead of touching one contiguous record"
    correct: true
  - text: "Aggregating a single column across billions of rows"
    correct: false
  - text: "Compressing a column of similar values"
    correct: false
  - text: "Counting the number of rows in the table"
    correct: false
explain: "Row reconstruction and single-row writes are the column store's weak point: a whole row lives spread across every column file, so building one or appending one means visiting them all and keeping their positions aligned. That is exactly the row store's cheap, contiguous operation. The two layouts are mirror images, which is why analytical systems keep a column store for scans and leave the transactional system on a row store."
```

```mistakes
- mistake: "Putting the transactional workload on a column store because it was fast for the dashboard"
  fix: "Column stores make whole-row reads and single-row writes expensive -- every column file has to be seeked and aligned. Keep OLTP on a row store and feed a column store from it for analytics; they are a pair, not a replacement."
- mistake: "Selecting `*` out of a column store and concluding it is slow"
  fix: "`SELECT *` is the column store's worst case: it reads and reassembles every column file, the opposite of what the layout optimizes. Name only the columns you need and the scan reads only those; a wide `SELECT *` throws that advantage away."
- mistake: "Assuming adding columns to a column-store table slows existing queries"
  fix: "A query reads only the columns it names, so a table can be hundreds of columns wide and a two-column aggregate still reads two columns. Width is nearly free for queries that stay narrow, which is why analytical schemas are often enormously wide."
```
