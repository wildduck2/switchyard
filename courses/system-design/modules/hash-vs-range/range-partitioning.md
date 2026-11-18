---
id: range-partitioning
title: "Range partitioning"
summary: "Range partitioning puts a contiguous slice of the key space on each partition: January on one, February on the next, keys A-H here and I-P there. Because the slices are ordered and contiguous, a range query touches only the partitions that overlap the range, and the engine can prune the rest away before it reads a single row. That same ordering is the trap. Partition by a monotonically increasing key such as a timestamp and every new write lands in the one partition that owns 'now', so a cluster of ten machines runs as if it were one. This lesson builds a range-partitioned table in Postgres, watches the planner prune a month-long query down to a single partition, and then reproduces the write hot spot that time-ordered inserts invite."
minutes: 32
objectives:
  - "Explain range partitioning: each partition owns a contiguous, ordered slice of the key space"
  - "Show that an ordered range query prunes to the partitions that overlap it and skips the rest"
  - "Reproduce the write hot spot a monotonic key (a timestamp) invites, where every current write hits one partition"
  - "Say when range partitioning is the right choice and when the hot spot disqualifies it"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Chapter 7: Sharding (Partitioning by Key Range)"
    url: https://dataintensive.net/
resources:
  - title: "PostgreSQL 17: Table Partitioning"
    url: https://www.postgresql.org/docs/17/ddl-partitioning.html
    kind: reference
    note: "Declarative range and hash partitioning, and how the planner prunes partitions at plan time and at run time."
---

A partitioned table is one logical table whose rows are split across several physical tables by a
rule on the key. The rule is the whole design decision, and there are two families of it. This lesson
is the first family: **range partitioning**, where each partition owns a *contiguous, ordered* slice
of the key space. January's rows live on one partition, February's on the next; keys that sort
between `A` and `H` on one, `I` through `P` on another. The boundaries are sorted and they do not
overlap, so for any key there is exactly one partition it can be in, and you can find that partition
by a comparison rather than a scan.

That ordering buys you one specific, valuable thing: **efficient range queries**. Ask for every event
in February and the engine looks at the partition boundaries, sees that only the February partition
can possibly overlap your range, and reads that one partition. It never opens January or March. This
is **partition pruning**, and it is the reason range partitioning exists. A query for a slice of the
key reads a slice of the data, and the rest of the cluster might as well not be there -- in a good
way, this time.

The same property is also the reason range partitioning has a famous failure mode. The boundaries are
ordered, so "the largest key so far" always lives in the last partition. If your key only ever grows
-- a timestamp, an auto-incrementing id, a sequence number -- then *every new row* is the largest key
so far, and every insert goes to the same partition. You bought ten machines and all the writes land
on one of them. The others hold cold history nobody is writing to. That is a **write hot spot**, and
DDIA's canonical example is a sensor network partitioned by timestamp: a hundred thousand sensors all
reporting, and the entire firehose pointed at whichever partition owns today.

```mermaid
flowchart LR
  subgraph keyspace["Key space, split into ordered ranges"]
    P1["part Jan<br/>[01-01, 02-01)"]
    P2["part Feb<br/>[02-01, 03-01)"]
    P3["part Mar<br/>[03-01, 04-01)"]
    P4["part now<br/>[04-01, 05-01)"]
  end
  Q["range query:<br/>ts in February"] -->|overlaps only Feb| P2
  W["every new write<br/>(ts = now)"] -->|always the latest range| P4
  P1 -.cold.-> P1
  P3 -.cold.-> P3
```

The two arrows in that diagram are the whole lesson. The read arrow is why you chose range
partitioning: it hits one partition and skips three. The write arrow is the price: it also hits one
partition, the *same* one, for every write, and that one partition is doing all the work while the
rest sit idle.

## Build a range-partitioned table

This course keeps databases in containers, the way a distributed system keeps every dependency as a
process you start and stop. Bring up a Postgres and wait for it to accept connections rather than
sleeping and hoping.

```console runnable
$ docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
cdf2aa5483dcb59494c8af459c50f5c790111f6becf671becdc73664a7d53ec2
$ wait-for "docker exec pg pg_isready -q" --timeout 60
```

Declare the parent table as partitioned `BY RANGE` on the timestamp, then attach one child partition
per month. Each child owns the half-open interval from its lower bound up to, but not including, its
upper bound, so the boundaries meet without overlapping.

```console runnable
$ docker exec pg psql -U postgres -q -c "CREATE TABLE events (id bigint GENERATED ALWAYS AS IDENTITY, ts timestamptz NOT NULL, device text NOT NULL, val double precision) PARTITION BY RANGE (ts)"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE events_2025_01 PARTITION OF events FOR VALUES FROM ('2025-01-01') TO ('2025-02-01')"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE events_2025_02 PARTITION OF events FOR VALUES FROM ('2025-02-01') TO ('2025-03-01')"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE events_2025_03 PARTITION OF events FOR VALUES FROM ('2025-03-01') TO ('2025-04-01')"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE events_2025_04 PARTITION OF events FOR VALUES FROM ('2025-04-01') TO ('2025-05-01')"
```

`\d+ events` shows the parent with its partition key and the four children hanging off it:

```console runnable
$ docker exec pg psql -U postgres -c "\d+ events"
                                                       Partitioned table "public.events"
 Column |           Type           | Collation | Nullable |           Default            | Storage  | Compression | Stats target | Description
--------+--------------------------+-----------+----------+------------------------------+----------+-------------+--------------+-------------
 id     | bigint                   |           | not null | generated always as identity | plain    |             |              |
 ts     | timestamp with time zone |           | not null |                              | plain    |             |              |
 device | text                     |           | not null |                              | extended |             |              |
 val    | double precision         |           |          |                              | plain    |             |              |
Partition key: RANGE (ts)
Partitions: events_2025_01 FOR VALUES FROM ('2025-01-01 00:00:00+00') TO ('2025-02-01 00:00:00+00'),
            events_2025_02 FOR VALUES FROM ('2025-02-01 00:00:00+00') TO ('2025-03-01 00:00:00+00'),
            events_2025_03 FOR VALUES FROM ('2025-03-01 00:00:00+00') TO ('2025-04-01 00:00:00+00'),
            events_2025_04 FOR VALUES FROM ('2025-04-01 00:00:00+00') TO ('2025-05-01 00:00:00+00')
```

Seed a small, even baseline -- a handful of rows in each month -- so the partitions start life
balanced. The modulo on `generate_series` spreads these rows across the four months:

```console runnable
$ docker exec pg psql -U postgres -q -c "INSERT INTO events (ts, device, val) SELECT timestamptz '2025-01-15' + (g % 4) * interval '1 month', 'dev-' || (g % 50), random() FROM generate_series(1, 400) g"
```

Every row carries a hidden system column, `tableoid`, that names the physical table it actually
landed in. Group by it and you read the distribution across partitions directly:

```console runnable
$ docker exec pg psql -U postgres -c "SELECT tableoid::regclass AS partition, count(*) FROM events GROUP BY 1 ORDER BY 1"
   partition    | count
----------------+-------
 events_2025_01 |   100
 events_2025_02 |   100
 events_2025_03 |   100
 events_2025_04 |   100
(4 rows)
```

Four partitions, roughly a hundred rows each. That is the balanced state you start from, and it is
about to come apart.

## The read you came for: pruning

Ask for one month of data and read the plan the engine chose. `EXPLAIN (COSTS OFF)` prints the shape
without the cost numbers, which are the part that moves with table size and would make any assertion
flaky:

```console runnable
$ docker exec pg psql -U postgres -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM events WHERE ts >= '2025-02-01' AND ts < '2025-03-01'"
                                                                 QUERY PLAN
--------------------------------------------------------------------------------------------------------------------------------------------
 Aggregate
   ->  Seq Scan on events_2025_02 events
         Filter: ((ts >= '2025-02-01 00:00:00+00'::timestamp with time zone) AND (ts < '2025-03-01 00:00:00+00'::timestamp with time zone))
(3 rows)
```

The plan names exactly one child, `events_2025_02`, and never mentions the other three. The planner
compared your range against the partition boundaries, proved that only February can overlap, and
pruned the rest away before reading a row. On a table with years of history that is the difference
between reading one month and reading everything.

Now ask a question with no filter on the partition key and watch the pruning vanish:

```console runnable
$ docker exec pg psql -U postgres -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM events WHERE val > 0.9"
                      QUERY PLAN
-------------------------------------------------------
 Aggregate
   ->  Append
         ->  Seq Scan on events_2025_01 events_1
               Filter: (val > '0.9'::double precision)
         ->  Seq Scan on events_2025_02 events_2
               Filter: (val > '0.9'::double precision)
         ->  Seq Scan on events_2025_03 events_3
               Filter: (val > '0.9'::double precision)
         ->  Seq Scan on events_2025_04 events_4
               Filter: (val > '0.9'::double precision)
(10 rows)
```

Every partition appears, under an `Append` node, because a filter on `val` tells the planner nothing
about `ts`, and a row with `val > 0.9` could sit in any month. Pruning only helps when the query
constrains the key the table is partitioned on. That is the single most important thing to internalise
about any partitioning scheme: it speeds up the queries that filter on the partition key, and does
nothing for the rest.

## The write hot spot

Here is the trap. Real event data does not arrive spread evenly across history; it arrives *now*. Every
sensor reading, every log line, every order is stamped with the current time, so every insert carries
a `ts` that falls in the current month. Simulate that firehose: ten thousand rows, all stamped in
April, the latest partition.

```console runnable
$ docker exec pg psql -U postgres -q -c "INSERT INTO events (ts, device, val) SELECT timestamptz '2025-04-10' + (g % 1000) * interval '1 second', 'dev-' || (g % 50), random() FROM generate_series(1, 10000) g"
```

Read the distribution again:

```console runnable
$ docker exec pg psql -U postgres -c "SELECT tableoid::regclass AS partition, count(*) FROM events GROUP BY 1 ORDER BY 1"
   partition    | count
----------------+-------
 events_2025_01 |   100
 events_2025_02 |   100
 events_2025_03 |   100
 events_2025_04 | 10100
(4 rows)
```

Three partitions still hold their hundred-row baseline. `events_2025_04` holds those hundred plus ten
thousand more. The writes did not spread; they piled onto the one partition that owns the present, and
they will keep piling there until the calendar rolls over to May -- at which point the hot spot moves
to the May partition and April goes cold. The hot partition is never the same one for long, but there
is always exactly one, and it is always the newest.

```mermaid
stateDiagram-v2
  [*] --> Balanced: even historical load
  Balanced --> HotApril: time-stamped writes arrive
  HotApril --> HotMay: month rolls over
  note right of HotApril
    all current writes -> one partition
    the other nodes sit idle
  end note
```

This is why a monotonic partition key is a design smell. You get beautiful pruning on historical range
queries and a cluster that writes at the speed of a single machine. The fixes are the rest of this
module: hash the key so writes scatter (and give up the pruning), or keep a range key but make it
*compound* so the hot key is split across partitions. Range partitioning by time is still the right
call for append-mostly archives you query by time window and rarely write to the far past of -- but
you take it knowing the newest partition is where all the heat is.

```console runnable
$ docker rm -f pg
pg
```

The rule to carry out: range partitioning trades on order. Order is what lets the engine prune a range
query to a slice of the cluster, and order is what funnels a monotonic write stream onto a single
partition. You cannot have one without the other; you can only decide whether your workload collects
the refund or pays the bill.

```quiz
id: rp-pruning
question: "A table is range-partitioned by month on `ts`. You run `SELECT count(*) FROM events WHERE ts >= '2025-02-01' AND ts < '2025-03-01'`. What does the planner do?"
options:
  - text: "It compares the range against the partition boundaries, proves only the February partition can overlap, and reads just that one -- partition pruning"
    correct: true
  - text: "It reads every partition and discards the rows that fall outside February, because count() must see all rows"
    correct: false
  - text: "It reads the first and last partitions to find the boundaries, then the February one"
    correct: false
  - text: "It cannot prune a count query, because count has no WHERE clause to push down"
    correct: false
explain: "Because the partitions own ordered, non-overlapping ranges, the planner can decide from the boundaries alone that only February overlaps the query's range, and it prunes the other three partitions before reading a row. That pruning is the entire reason to range-partition. It only happens when the query constrains the partition key -- a filter on a non-key column like `val` tells the planner nothing about `ts`, so every partition is scanned."
```

```quiz
id: rp-hotspot
question: "You range-partition events by timestamp across ten machines. Real traffic is a steady stream of newly time-stamped events. Where do the writes go?"
options:
  - text: "All to the single partition that owns the current time window, so one machine takes the whole write load while the other nine hold cold history"
    correct: true
  - text: "Evenly across all ten machines, because there are many distinct timestamps"
    correct: false
  - text: "To a random partition per write, because the millisecond part of the timestamp varies"
    correct: false
  - text: "To the partition with the fewest rows, because Postgres balances inserts"
    correct: false
explain: "A timestamp is monotonically increasing, so every new event is the largest key seen so far, and the largest key always lives in the last partition. The many distinct timestamps are all distinct values *inside the same current range*, so they route to the same partition. The result is a write hot spot that moves to the next partition only when the time window rolls over. Distinct keys do not help; what matters is that they all fall in one partition's range."
```

```quiz
id: rp-when
question: "For which workload is range partitioning by time the right choice despite the hot spot?"
options:
  - text: "An append-mostly archive queried by time window, where writes land on the newest partition but reads of a date range prune cleanly and the far past is rarely written"
    correct: true
  - text: "A high-write OLTP system where every user updates their own record constantly, spread evenly over time"
    correct: false
  - text: "A key-value cache where every access is a point lookup by a random key"
    correct: false
  - text: "Any system, because pruning always outweighs the hot spot"
    correct: false
explain: "Range-by-time pays off when your reads are range scans over a time window -- 'everything in Q1', 'last week's logs' -- because those prune to a few partitions, and when the write hot spot is tolerable because writes are append-mostly and you rarely rewrite old data. A point-lookup or evenly-spread-update workload gets no pruning benefit and still pays the hot-spot cost, so it wants hashing instead. The choice is always about whether your queries filter on the ordered key."
```

```task
id: xrp-prune-and-pile
title: "Prune a range, then watch it pile up"
goal: |
  The setup has brought up a Postgres container named `pg` and built a range-partitioned table
  `events(id, ts, device, val)` with four monthly partitions -- `events_2025_01` through
  `events_2025_04` -- and seeded a small, even baseline across all four.

  Prove both faces of range partitioning: the pruning you want, and the hot spot you do not.

  1. Capture the plan of `SELECT count(*) FROM events WHERE ts >= '2025-02-01' AND ts < '2025-03-01'`
     into `prune.txt` with `EXPLAIN (COSTS OFF)`. It must mention only the February partition.
  2. Simulate a firehose of current writes: insert exactly 10000 rows whose `ts` all fall inside April
     2025 (any times in that month), with any `device` and `val`.
  3. Write the per-partition row counts into `counts.txt`, one line per partition as
     `partition|count`, ordered by partition name, read from `tableoid::regclass`.

  Run psql inside the container with `docker exec pg psql -U postgres` and redirect output to files on
  the node.
folder: /home/learner/lab/hash-vs-range/range
setup: |
  mkdir -p /home/learner/lab/hash-vs-range/range
  rm -f /home/learner/lab/hash-vs-range/range/*.txt
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for "docker exec pg pg_isready -q" --timeout 60
  docker exec pg psql -U postgres -q -c "CREATE TABLE events (id bigint GENERATED ALWAYS AS IDENTITY, ts timestamptz NOT NULL, device text NOT NULL, val double precision) PARTITION BY RANGE (ts)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE events_2025_01 PARTITION OF events FOR VALUES FROM ('2025-01-01') TO ('2025-02-01')"
  docker exec pg psql -U postgres -q -c "CREATE TABLE events_2025_02 PARTITION OF events FOR VALUES FROM ('2025-02-01') TO ('2025-03-01')"
  docker exec pg psql -U postgres -q -c "CREATE TABLE events_2025_03 PARTITION OF events FOR VALUES FROM ('2025-03-01') TO ('2025-04-01')"
  docker exec pg psql -U postgres -q -c "CREATE TABLE events_2025_04 PARTITION OF events FOR VALUES FROM ('2025-04-01') TO ('2025-05-01')"
  docker exec pg psql -U postgres -q -c "INSERT INTO events (ts, device, val) SELECT timestamptz '2025-01-15' + (g % 4) * interval '1 month', 'dev-' || (g % 50), random() FROM generate_series(1, 400) g"
hints:
  - "EXPLAIN (COSTS OFF) prints just the plan shape; the partition names in it are what you assert on, not the costs."
  - "A February range query is `WHERE ts >= '2025-02-01' AND ts < '2025-03-01'`; the plan should name only events_2025_02."
  - "For the April burst, `generate_series(1,10000)` with a ts like `'2025-04-10' + (g % 1000) * interval '1 second'` keeps every row inside April."
  - "`SELECT tableoid::regclass, count(*) FROM events GROUP BY 1 ORDER BY 1` with `-tA -F '|'` gives `partition|count` lines with no borders."
checks:
  - name: "The February query pruned to a single partition"
    run: cd /home/learner/lab/hash-vs-range/range && test -s prune.txt && test "$(grep -oE 'events_2025_[0-9]+' prune.txt | sort -u | wc -l | tr -d ' ')" = "1" && grep -q "events_2025_02" prune.txt && echo CONFIRMED
    expect: CONFIRMED
  - name: "The April partition absorbed the whole burst"
    run: cd /home/learner/lab/hash-vs-range/range && test -s counts.txt && test "$(grep '^events_2025_04|' counts.txt | cut -d'|' -f2)" -ge 10000 && echo CONFIRMED
    expect: CONFIRMED
  - name: "The three older partitions stayed cold (well under a thousand each)"
    run: cd /home/learner/lab/hash-vs-range/range && test -s counts.txt && awk -F'|' '/^events_2025_0[123]\|/ {if ($2+0 > 1000) bad=1} END {exit bad}' counts.txt && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/hash-vs-range/range
  docker exec pg psql -U postgres -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM events WHERE ts >= '2025-02-01' AND ts < '2025-03-01'" > prune.txt
  docker exec pg psql -U postgres -q -c "INSERT INTO events (ts, device, val) SELECT timestamptz '2025-04-10' + (g % 1000) * interval '1 second', 'dev-' || (g % 50), random() FROM generate_series(1, 10000) g"
  docker exec pg psql -U postgres -tA -F '|' -c "SELECT tableoid::regclass, count(*) FROM events GROUP BY 1 ORDER BY 1" > counts.txt
```

```mistakes
- mistake: "Expecting pruning to speed up every query on a range-partitioned table"
  fix: "Pruning only fires when the query constrains the partition key. A filter on a non-key column scans every partition under an Append node. If your common queries filter on something other than the partition key, range partitioning on that key buys you nothing but the hot spot."
- mistake: "Range-partitioning by an auto-increment id or a timestamp to get even load"
  fix: "A monotonic key does the opposite. Every new row is the largest key so far and lands in the last partition, so all writes concentrate on one partition. Use a monotonic range key only when writes are append-mostly and the hot spot on the newest partition is acceptable; otherwise hash the key."
- mistake: "Asserting on the cost numbers or row estimates in an EXPLAIN plan"
  fix: "Costs and estimated rows move with table size, statistics and settings, so a check that greps a number is flaky. Use EXPLAIN (COSTS OFF) and assert on the stable shape -- which partitions appear in the plan -- which is the invariant you actually care about."
```
