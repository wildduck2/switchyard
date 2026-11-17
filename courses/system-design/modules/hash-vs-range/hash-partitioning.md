---
id: hash-partitioning
title: "Hash partitioning"
summary: "Hash partitioning throws the key through a hash function and routes on the result, so adjacent keys land on different partitions and a monotonic write stream scatters evenly instead of piling onto one node. That even spread is exactly what range partitioning could not give you. The cost is the mirror image: because the hash destroys order, there is no contiguous slice of the key space on any one partition, so a range query can no longer prune -- it must fan out to every partition and combine the results. This lesson builds a hash-partitioned table in Postgres, measures the even distribution, and proves that an equality lookup prunes to one partition while a range scan is forced to touch them all."
minutes: 30
objectives:
  - "Explain hash partitioning: route on a hash of the key so adjacent keys scatter and load spreads evenly"
  - "Measure that distinct keys spread evenly across hash partitions, with no monotonic hot spot"
  - "Show that an equality lookup on the key prunes to one partition"
  - "Show the range scan you give up: a range query on a hashed key cannot prune and fans out to every partition"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Chapter 7: Sharding (Partitioning by Hash of Key)"
    url: https://dataintensive.net/
resources:
  - title: "PostgreSQL 17: Table Partitioning"
    url: https://www.postgresql.org/docs/17/ddl-partitioning.html
    kind: reference
    note: "MODULUS/REMAINDER hash partitions, and why the planner can prune an equality on the partition key but not a range."
---

Range partitioning funnelled every time-stamped write onto a single partition because it preserved
the order of the key, and the order of a monotonic key puts every new row at the same end. Hash
partitioning fixes that by doing the one thing range partitioning refused to do: it **destroys the
order**. You take the key, run it through a hash function, and route the row on the hash value rather
than the key itself. Two keys that sort next to each other -- `dev-100` and `dev-101` -- hash to
unrelated values and land on different partitions. A thousand keys arriving in increasing order
scatter across every partition instead of stacking on the last one.

That scattering is the entire point. Load spreads evenly because the hash function has no memory of
which key was "largest" and no concept of "now". Give it a stream of distinct keys, in any order, and
it deals them across the partitions like a shuffled deck. The write hot spot that defined range
partitioning by time simply does not form, because there is no last partition for monotonic keys to
pile onto -- the hash sends consecutive timestamps to different places.

Postgres expresses this with modular arithmetic. You declare the parent `PARTITION BY HASH (key)` and
give each child a `MODULUS` and a `REMAINDER`: with modulus 4, four children claim remainders 0, 1, 2
and 3 of `hash(key) mod 4`. Every possible key maps to exactly one remainder and therefore exactly one
partition, and the mapping is fixed and deterministic -- the same key always goes to the same place,
which is what makes a point lookup possible at all.

```mermaid
flowchart TB
  K["key (e.g. dev-101)"] --> H["hash(key)"]
  H --> M["hash mod 4"]
  M -->|0| P0["part h0"]
  M -->|1| P1["part h1"]
  M -->|2| P2["part h2"]
  M -->|3| P3["part h3"]
  note["adjacent keys dev-100, dev-101, dev-102<br/>scatter to different partitions"]
```

But look at what that diagram costs you. The keys on `part h0` have nothing in common except that
their hashes end in remainder 0 -- they are not a contiguous slice of anything. There is no "range"
living on any one partition. So when you ask for every key between `dev-100` and `dev-200`, the engine
cannot name a partition that holds that range, because the range is smeared across all four. It has to
ask every partition and combine the answers. Hash partitioning trades the range scan for the even
spread, and this lesson makes you watch both halves of that trade happen.

## Build a hash-partitioned table

Bring up Postgres and wait for readiness, same as before.

```console runnable
$ docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
787eb1068359ae390f9f9a345ebc408bf5c3d4e8f7260c9e873a198951677225
$ wait-for "docker exec pg pg_isready -q" --timeout 60
```

Declare the parent `BY HASH` on `device`, then attach four children, each claiming one remainder of
modulus 4:

```console runnable
$ docker exec pg psql -U postgres -q -c "CREATE TABLE events (id bigint GENERATED ALWAYS AS IDENTITY, ts timestamptz NOT NULL, device text NOT NULL, val double precision) PARTITION BY HASH (device)"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE events_h0 PARTITION OF events FOR VALUES WITH (MODULUS 4, REMAINDER 0)"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE events_h1 PARTITION OF events FOR VALUES WITH (MODULUS 4, REMAINDER 1)"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE events_h2 PARTITION OF events FOR VALUES WITH (MODULUS 4, REMAINDER 2)"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE events_h3 PARTITION OF events FOR VALUES WITH (MODULUS 4, REMAINDER 3)"
```

Now load forty thousand rows with forty thousand *distinct* devices, and -- this is the part that
would have killed a range-by-time table -- give every row the same increasing timestamp pattern, as if
they all arrived in a monotonic stream:

```console runnable
$ docker exec pg psql -U postgres -q -c "INSERT INTO events (ts, device, val) SELECT timestamptz '2025-04-01' + g * interval '1 second', 'dev-' || g, random() FROM generate_series(1, 40000) g"
```

Read the distribution across partitions:

```console runnable
$ docker exec pg psql -U postgres -c "SELECT tableoid::regclass AS partition, count(*) FROM events GROUP BY 1 ORDER BY 1"
 partition | count
-----------+-------
 events_h0 |  9838
 events_h1 | 10101
 events_h2 | 10022
 events_h3 | 10039
(4 rows)
```

Four partitions, each holding close to ten thousand rows. The timestamps were monotonic and the device
ids were monotonic, and it did not matter in the slightest: the hash of `device` scattered every row,
and the load landed evenly. This is the table a range partition could not build. There is no hot
partition here and there never will be, no matter how the keys are ordered on the way in.

## The lookup you keep: equality prunes

A fixed, deterministic hash means a point lookup still knows exactly where to go. Ask for one device
and read the plan:

```console runnable
$ docker exec pg psql -U postgres -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM events WHERE device = 'dev-12345'"
                  QUERY PLAN
----------------------------------------------
 Aggregate
   ->  Seq Scan on events_h2 events
         Filter: (device = 'dev-12345'::text)
(3 rows)
```

The plan names exactly one child. The planner computed `hash('dev-12345') mod 4`, found the one
remainder it maps to, and pruned the other three partitions. Equality on the partition key is the
query hash partitioning is *good* at: the hash tells you the partition, so a lookup touches one node
and skips the rest, exactly like the range query did for a date on a range-partitioned table.

## The scan you give up: ranges fan out

Now ask the question hashing cannot answer efficiently -- a range of keys:

```console runnable
$ docker exec pg psql -U postgres -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM events WHERE device BETWEEN 'dev-10000' AND 'dev-20000'"
                                       QUERY PLAN
-----------------------------------------------------------------------------------------
 Aggregate
   ->  Append
         ->  Seq Scan on events_h0 events_1
               Filter: ((device >= 'dev-10000'::text) AND (device <= 'dev-20000'::text))
         ->  Seq Scan on events_h1 events_2
               Filter: ((device >= 'dev-10000'::text) AND (device <= 'dev-20000'::text))
         ->  Seq Scan on events_h2 events_3
               Filter: ((device >= 'dev-10000'::text) AND (device <= 'dev-20000'::text))
         ->  Seq Scan on events_h3 events_4
               Filter: ((device >= 'dev-10000'::text) AND (device <= 'dev-20000'::text))
(10 rows)
```

Every partition appears, under an `Append`. The planner could not prune a single one, because the keys
in your range are smeared across all four partitions by the hash -- `dev-10000` might be on `h2` and
`dev-10001` on `h0`, with no way to know which partition holds "the range" because no partition holds a
range at all. The query has to scan all four partitions and add up the counts. That is a
**scatter-gather**, and it is the standing cost of hash partitioning: a query that wants a contiguous
run of keys pays for the whole cluster, every time.

```mermaid
sequenceDiagram
  participant C as query planner
  participant H0 as part h0
  participant H1 as part h1
  participant H2 as part h2
  participant H3 as part h3
  Note over C,H3: equality: device = 'dev-12345'
  C->>H2: scan (only this one)
  Note over C,H3: range: device BETWEEN 'dev-10000' AND 'dev-20000'
  C->>H0: scan
  C->>H1: scan
  C->>H2: scan
  C->>H3: scan
  Note over C: range cannot prune -> touch every partition
```

So the two schemes are mirror images, and neither is free. Range partitioning prunes range queries and
invites a write hot spot. Hash partitioning spreads writes evenly and cannot prune range queries. You
pick based on your dominant query: if you mostly look up single keys and need even write load, hash.
If you mostly scan contiguous ranges and can tolerate the hot partition, range. Many real systems want
both and get neither cleanly, which is why the next lesson is about the key that defeats *both* schemes
-- the single hot key that hashing spreads no better than ordering did.

```console runnable
$ docker rm -f pg
pg
```

The rule to carry out: hashing buys even load by destroying order, and order was the only thing that
made a range query cheap. You cannot prune on a property the partitioning scheme threw away. Choose
hash when your reads are point lookups and your writes must spread; reach for something else when you
need both an even spread and cheap ranges, because no single hash-or-range choice gives you both.

```quiz
id: hp-spread
question: "You hash-partition `events` on `device` across four partitions and insert forty thousand rows whose device ids and timestamps both increase monotonically. How does the load land?"
options:
  - text: "Roughly evenly, about ten thousand rows per partition, because the hash scatters consecutive keys to unrelated partitions"
    correct: true
  - text: "All on the last partition, because the keys are monotonic just like a timestamp"
    correct: false
  - text: "On two of the four partitions, because a modulus-4 hash only uses even remainders"
    correct: false
  - text: "Unpredictably, changing on every run, because hashing is random"
    correct: false
explain: "The whole purpose of hashing the key is to destroy its order before routing, so a monotonic stream of keys scatters across all partitions instead of piling on the last one. That is exactly the hot spot range-by-time could not avoid and hashing does. The hash is deterministic, not random -- the same key always lands on the same partition, which is what the next point proves -- so the even spread is stable across runs, not a coin flip."
```

```quiz
id: hp-equality
question: "On a table hash-partitioned by `device`, why can the planner prune `WHERE device = 'dev-12345'` to a single partition?"
options:
  - text: "The hash is deterministic, so the planner computes hash('dev-12345') mod 4, gets the one remainder it maps to, and knows exactly which partition can hold it"
    correct: true
  - text: "It cannot; equality queries also fan out to every partition under hashing"
    correct: false
  - text: "It reads a central index that maps every key to its partition"
    correct: false
  - text: "Postgres keeps the most recently inserted keys in the first partition, so it checks there first"
    correct: false
explain: "A fixed hash function turns a specific key into a specific remainder, and that remainder names exactly one partition, so an equality lookup needs to touch only that one. This is the query hash partitioning is good at, and it is why point lookups stay cheap: the hash *is* the routing. It works only for equality on the full partition key -- the moment the query asks for a range of keys instead of one key, the hash gives the planner nothing to prune on."
```

```quiz
id: hp-range-lost
question: "Why must `WHERE device BETWEEN 'dev-10000' AND 'dev-20000'` scan every partition on a hash-partitioned table?"
options:
  - text: "The hash destroyed the order, so the keys in that range are smeared across all partitions and no single partition holds a contiguous slice to prune to"
    correct: true
  - text: "Because BETWEEN is always a sequential scan, on any table, partitioned or not"
    correct: false
  - text: "Because the range is too large; a smaller range would prune to one partition"
    correct: false
  - text: "Because Postgres does not support pruning on text columns"
    correct: false
explain: "Pruning needs the partitioning scheme to map a query predicate to a set of partitions. Hashing maps a *key* to a partition, but a *range of keys* has no single hash and its members land all over the cluster, so there is no partition the planner can prove holds the range. It must ask all four and combine -- a scatter-gather. This is the exact cost hash partitioning pays for its even spread, and it is the mirror image of range partitioning, which prunes ranges but hot-spots monotonic writes."
```

```task
id: xhp-spread-and-scatter
title: "Measure the spread, then lose the range scan"
goal: |
  The setup has brought up a Postgres container named `pg` and built a table `events(id, ts, device,
  val)` hash-partitioned on `device` across four partitions `events_h0` through `events_h3`, then
  loaded forty thousand rows with forty thousand distinct, monotonically increasing device ids.

  Prove both faces of hash partitioning: the even spread you want, and the range scan you give up.

  1. Write the per-partition row counts into `spread.txt`, one line per partition as `partition|count`,
     ordered by partition name, read from `tableoid::regclass`.
  2. Capture the plan of an equality lookup, `SELECT count(*) FROM events WHERE device = 'dev-12345'`,
     into `equality.txt` with `EXPLAIN (COSTS OFF)`. It must name exactly one partition.
  3. Capture the plan of a range query, `SELECT count(*) FROM events WHERE device BETWEEN 'dev-10000'
     AND 'dev-20000'`, into `range.txt` with `EXPLAIN (COSTS OFF)`. It must name all four partitions.

  Run psql inside the container with `docker exec pg psql -U postgres` and redirect output to files on
  the node.
folder: /home/learner/lab/hash-vs-range/hash
setup: |
  mkdir -p /home/learner/lab/hash-vs-range/hash
  rm -f /home/learner/lab/hash-vs-range/hash/*.txt
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for "docker exec pg pg_isready -q" --timeout 60
  docker exec pg psql -U postgres -q -c "CREATE TABLE events (id bigint GENERATED ALWAYS AS IDENTITY, ts timestamptz NOT NULL, device text NOT NULL, val double precision) PARTITION BY HASH (device)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE events_h0 PARTITION OF events FOR VALUES WITH (MODULUS 4, REMAINDER 0)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE events_h1 PARTITION OF events FOR VALUES WITH (MODULUS 4, REMAINDER 1)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE events_h2 PARTITION OF events FOR VALUES WITH (MODULUS 4, REMAINDER 2)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE events_h3 PARTITION OF events FOR VALUES WITH (MODULUS 4, REMAINDER 3)"
  docker exec pg psql -U postgres -q -c "INSERT INTO events (ts, device, val) SELECT timestamptz '2025-04-01' + g * interval '1 second', 'dev-' || g, random() FROM generate_series(1, 40000) g"
hints:
  - "`SELECT tableoid::regclass, count(*) FROM events GROUP BY 1 ORDER BY 1` with `-tA -F '|'` gives `partition|count` lines with no borders."
  - "EXPLAIN (COSTS OFF) prints just the plan shape; the partition names in it are what you assert on."
  - "The equality plan should contain exactly one `events_h*` name; the range plan should contain all four under an Append."
  - "You do not need to disable seqscan; forty thousand rows is enough that each small partition is just scanned."
checks:
  - name: "All four partitions got a roughly even share (each between 9000 and 11000)"
    run: cd /home/learner/lab/hash-vs-range/hash && test -s spread.txt && test "$(wc -l < spread.txt | tr -d ' ')" = "4" && awk -F'|' '{if ($2+0 < 9000 || $2+0 > 11000) bad=1} END {exit bad}' spread.txt && echo CONFIRMED
    expect: CONFIRMED
  - name: "The equality lookup pruned to a single partition"
    run: cd /home/learner/lab/hash-vs-range/hash && test -s equality.txt && test "$(grep -oE 'events_h[0-9]+' equality.txt | sort -u | wc -l | tr -d ' ')" = "1" && echo CONFIRMED
    expect: CONFIRMED
  - name: "The range query fanned out to all four partitions"
    run: cd /home/learner/lab/hash-vs-range/hash && test -s range.txt && test "$(grep -oE 'events_h[0-9]+' range.txt | sort -u | wc -l | tr -d ' ')" = "4" && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/hash-vs-range/hash
  docker exec pg psql -U postgres -tA -F '|' -c "SELECT tableoid::regclass, count(*) FROM events GROUP BY 1 ORDER BY 1" > spread.txt
  docker exec pg psql -U postgres -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM events WHERE device = 'dev-12345'" > equality.txt
  docker exec pg psql -U postgres -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM events WHERE device BETWEEN 'dev-10000' AND 'dev-20000'" > range.txt
```

```mistakes
- mistake: "Choosing hash partitioning and still expecting range queries to prune"
  fix: "Hashing destroys the order the key had, so a range of keys is smeared across every partition and the planner cannot prune any of them. A range query becomes a scatter-gather over the whole cluster. If range scans are your common query, hash partitioning is the wrong tool -- that is what range partitioning is for."
- mistake: "Thinking hash partitioning makes the distribution random and therefore unstable"
  fix: "The hash is deterministic, not random. The same key always routes to the same partition, which is exactly why an equality lookup can prune to one partition and why the spread is reproducible. 'Random-looking' and 'random' are different -- the scatter is fixed for a given key and Postgres version."
- mistake: "Assuming even spread across partitions means even load in production"
  fix: "Even spread across distinct keys does not save you from a single hot key. If one key -- a celebrity user, a giant tenant -- takes a huge share of traffic, every one of its requests hashes to the same partition, so that partition is hot no matter how good the overall spread is. That is the skew the next lesson is about."
```
