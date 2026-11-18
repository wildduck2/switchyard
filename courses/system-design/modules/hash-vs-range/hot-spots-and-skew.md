---
id: hot-spots-and-skew
title: "Hot spots and skew"
summary: "Hashing spreads distinct keys evenly, but it does nothing for a single key that is itself hot. A celebrity with millions of followers, a giant tenant, a viral post -- each is one key, and one key always hashes to one partition, so every request for it lands on the same node no matter how good the overall spread is. This is skew, and it is the failure that survives a correct hash. The standard fix is to stop treating the hot key as one key: append a small random suffix so it becomes a compound key spread across many partitions. The cost is bookkeeping -- the application must know which keys are split, and every read of a split key must fan out across all its suffixes and combine. This lesson reproduces a celebrity hot spot on a hash-partitioned table, then splits the hot key with a compound key and proves the load spreads."
minutes: 30
objectives:
  - "Explain why a correct hash partitioner still hot-spots on a single high-traffic key (skew)"
  - "Reproduce a celebrity hot spot: all of one key's rows land on a single partition despite even hashing"
  - "Spread the hot key with a compound key (key plus a random bucket) and show the load spread across partitions"
  - "State the cost of the split: the application must track which keys are split, and reads must fan out and recombine"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Chapter 7: Sharding (Skewed Workloads and Relieving Hot Spots)"
    url: https://dataintensive.net/
resources:
  - title: "PostgreSQL 17: Table Partitioning"
    url: https://www.postgresql.org/docs/17/ddl-partitioning.html
    kind: reference
    note: "Hash partitioning on a compound key, and why an equality on only part of the key cannot prune."
---

The previous lesson sold hash partitioning on its even spread, and that sale was honest -- for
*distinct* keys. Forty thousand different devices scattered cleanly across four partitions. But even
load across distinct keys is not the same as even load in production, and the gap between those two is
where real systems fall over.

Consider the keys your system actually sees. Most users have a handful of posts and a trickle of
traffic. One user is a celebrity with fifty million followers, and every one of their posts triggers a
storm of reads and writes. That celebrity is a *single key*. Hash partitioning routes a single key to
a single partition -- that determinism is the feature that let equality lookups prune. So every
request for the celebrity lands on the same partition, and no amount of hashing changes that, because
hashing distributes *across* keys and the celebrity is one key. The partition that owns the celebrity
is hot; the other three are bored. You have a perfectly even hash and a badly overloaded node.

This is **skew**: the load is concentrated on a few keys, and partitioning by key cannot spread the
load *within* a key. It is the failure mode that survives a correct hash, and it is why "just hash the
key" is not the end of the story. DDIA is blunt about the current state of the art here: most systems
cannot relieve a hot key automatically, so the application has to do it by hand.

```mermaid
flowchart TB
  subgraph before["One key, one partition"]
    S1["all 'star' writes"] --> P2["part h2 (HOT)"]
    P0["part h0 (idle)"]
    P1["part h1 (idle)"]
    P3["part h3 (idle)"]
  end
  subgraph after["Compound key: star#bucket"]
    SB["'star' writes,<br/>bucket 0..7"] --> Q0["part h0"]
    SB --> Q1["part h1"]
    SB --> Q2["part h2"]
    SB --> Q3["part h3"]
  end
```

The fix in that diagram is the standard one: take the hot key and make it *not one key*. Append a small
random number -- a bucket -- so `star` becomes `star#0`, `star#1`, ... `star#7`. Now there are eight
compound keys where there was one, they hash to different partitions, and the celebrity's write load
spreads across the cluster instead of pointing at one node. You have manufactured the diversity the
hash needs.

Nothing is free. You split the key on the write side, so you must reassemble it on the read side: to
read everything for `star` you now have to query all eight buckets -- `star#0` through `star#7` -- and
combine the results, because the rows are scattered on purpose. And the application has to *know* that
`star` is a split key and `quiet-user` is not, which is bookkeeping you now own: a record of which keys
are hot enough to split, applied on every read and write. You spread the load by making every access to
the hot key more expensive, and you only do it for the handful of keys hot enough to be worth it.

## Reproduce the celebrity hot spot

Bring up Postgres and build a table hash-partitioned on the author, four partitions, the way the last
lesson left you believing load would spread.

```console runnable
$ docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
8474c5b8ce0372c3bcaeeefc5d6992fbb165b974cf96c2951e996042a4677c8f
$ wait-for "docker exec pg pg_isready -q" --timeout 60
$ docker exec pg psql -U postgres -q -c "CREATE TABLE posts (id bigint GENERATED ALWAYS AS IDENTITY, author text NOT NULL, body text) PARTITION BY HASH (author)"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE posts_h0 PARTITION OF posts FOR VALUES WITH (MODULUS 4, REMAINDER 0)"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE posts_h1 PARTITION OF posts FOR VALUES WITH (MODULUS 4, REMAINDER 1)"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE posts_h2 PARTITION OF posts FOR VALUES WITH (MODULUS 4, REMAINDER 2)"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE posts_h3 PARTITION OF posts FOR VALUES WITH (MODULUS 4, REMAINDER 3)"
```

Seed a healthy crowd of ordinary authors -- four thousand distinct ones -- so the baseline is spread,
then drop a celebrity on top: ten thousand posts, all by `star`.

```console runnable
$ docker exec pg psql -U postgres -q -c "INSERT INTO posts (author, body) SELECT 'user-' || g, 'post' FROM generate_series(1, 4000) g"
$ docker exec pg psql -U postgres -q -c "INSERT INTO posts (author, body) SELECT 'star', 'post' FROM generate_series(1, 10000) g"
```

Look at where the ordinary authors went, and where the celebrity went:

```console runnable
$ docker exec pg psql -U postgres -c "SELECT tableoid::regclass AS partition, count(*) FROM posts GROUP BY 1 ORDER BY 1"
 partition | count
-----------+-------
 posts_h0  |  1003
 posts_h1  |   981
 posts_h2  | 10995
 posts_h3  |  1021
(4 rows)
```

The four thousand ordinary authors are spread roughly a thousand per partition -- the even spread
hashing promised. But one partition is carrying an extra ten thousand rows, and the other three carry
none of them. Confirm it: count how many distinct partitions hold a `star` row.

```console runnable
$ docker exec pg psql -U postgres -c "SELECT count(DISTINCT tableoid) AS partitions_holding_star FROM posts WHERE author = 'star'"
 partitions_holding_star
-------------------------
                       1
(1 row)
```

One. Every single `star` row is on one partition, because `star` is one key and the hash is a
function: one input, one output, one partition, forever. The hash did its job perfectly and the result
is a hot spot. This is the thing the even-spread demo hid from you.

## Split the hot key with a compound key

Build a second table, partitioned on the *compound* key `(author, bucket)`. The bucket is a small
integer the application chooses at write time.

```console runnable
$ docker exec pg psql -U postgres -q -c "CREATE TABLE posts_split (id bigint GENERATED ALWAYS AS IDENTITY, author text NOT NULL, bucket int NOT NULL, body text) PARTITION BY HASH (author, bucket)"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE ps_h0 PARTITION OF posts_split FOR VALUES WITH (MODULUS 4, REMAINDER 0)"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE ps_h1 PARTITION OF posts_split FOR VALUES WITH (MODULUS 4, REMAINDER 1)"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE ps_h2 PARTITION OF posts_split FOR VALUES WITH (MODULUS 4, REMAINDER 2)"
$ docker exec pg psql -U postgres -q -c "CREATE TABLE ps_h3 PARTITION OF posts_split FOR VALUES WITH (MODULUS 4, REMAINDER 3)"
```

Write the celebrity's ten thousand posts again, but this time give each a random bucket from 0 to 7.
That one extra column is the whole fix:

```console runnable
$ docker exec pg psql -U postgres -q -c "INSERT INTO posts_split (author, bucket, body) SELECT 'star', (floor(random() * 8))::int, 'post' FROM generate_series(1, 10000) g"
```

Count the partitions holding `star` now:

```console runnable
$ docker exec pg psql -U postgres -c "SELECT count(DISTINCT tableoid) AS partitions_holding_star FROM posts_split WHERE author = 'star'"
 partitions_holding_star
-------------------------
                       4
(1 row)
```

More than one -- the eight compound keys `star#0` through `star#7` hash to different partitions, so the
celebrity's write load is spread across the cluster. The hot spot is gone, bought with one random
integer per write.

## The cost you just signed up for

The split spreads writes by scattering the rows on purpose, which means a read for everything by `star`
can no longer prune to one partition -- it was never meant to. The partition key is `(author, bucket)`,
so an equality on `author` alone gives the planner only half the key and it cannot route:

```console runnable
$ docker exec pg psql -U postgres -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM posts_split WHERE author = 'star'"
                  QUERY PLAN
-----------------------------------------------
 Aggregate
   ->  Append
         ->  Seq Scan on ps_h0 posts_split_1
               Filter: (author = 'star'::text)
         ->  Seq Scan on ps_h1 posts_split_2
               Filter: (author = 'star'::text)
         ->  Seq Scan on ps_h2 posts_split_3
               Filter: (author = 'star'::text)
         ->  Seq Scan on ps_h3 posts_split_4
               Filter: (author = 'star'::text)
(10 rows)
```

Every partition appears in that plan. Reading the celebrity's timeline is now a scatter-gather across
all of them, which is the price of having spread the writes -- and it is a price you pay *only* for the
split keys. An ordinary author's rows still sit together, but the application has to know which authors
are split to know when a read must fan out across buckets and when it can go straight to one partition.
That knowledge -- the list of hot keys and their bucket counts -- is the bookkeeping the fix costs you,
and keeping it current as keys heat up and cool down is work no database does for you yet.

```mermaid
stateDiagram-v2
  [*] --> Even: distinct keys hash-spread evenly
  Even --> Hot: one key takes a huge share of traffic
  Hot --> Split: append a random bucket -> compound key
  Split --> Spread: writes scatter across partitions
  note right of Split
    reads must now fan out over all buckets
    app must track which keys are split
  end note
```

```console runnable
$ docker rm -f pg
pg
```

The rule to carry out: partitioning spreads load across keys, never within a key. When one key is hot
enough to overload its partition, you relieve it by making it several keys -- a compound key with a
random bucket -- and you pay for that with a fan-out on every read of that key and a record of which
keys you have split. Do it for the few keys that need it, and only those, because every split key is a
key you have made more expensive to read.

```quiz
id: hs-why-skew
question: "Your table is correctly hash-partitioned and distinct keys spread evenly. One celebrity account still overloads a single partition. Why?"
options:
  - text: "Hashing spreads load across distinct keys, but a single key always hashes to one partition, so all traffic for one hot key concentrates there no matter how good the overall spread is"
    correct: true
  - text: "The hash function is broken and needs reseeding to redistribute the celebrity's rows"
    correct: false
  - text: "The celebrity's rows arrived in a monotonic order, which created a range-style hot spot"
    correct: false
  - text: "Postgres pins the most active key to the first partition for cache locality"
    correct: false
explain: "A hash is a function: one key maps to one partition, deterministically -- the same property that lets equality lookups prune. So partitioning by key can spread load across many keys but can never spread the load *within* a single key. A celebrity is one key, so every request for it lands on one partition, and the hash is working exactly as designed. This is skew, and it is the failure that survives a correct hash."
```

```quiz
id: hs-compound-fix
question: "How does appending a random bucket (making the key `author#bucket`) relieve the celebrity hot spot?"
options:
  - text: "It turns one hot key into several compound keys that hash to different partitions, so the hot key's writes spread across the cluster instead of landing on one partition"
    correct: true
  - text: "It makes the hash function aware of load so it routes the celebrity's new rows to idle partitions"
    correct: false
  - text: "It compresses the celebrity's rows so they take less space on the hot partition"
    correct: false
  - text: "It moves the celebrity to a dedicated partition reserved for hot keys"
    correct: false
explain: "The hot spot exists because one key maps to one partition. Appending a small random bucket manufactures the diversity the hash needs: `star#0` through `star#7` are eight different compound keys that hash to different partitions, so the celebrity's writes scatter the way distinct users already did. You did not fix the hash -- you gave it more keys to work with. The cost is that a read for `star` must now gather all the buckets."
```

```quiz
id: hs-read-cost
question: "After splitting a hot key across eight buckets, what does it cost to read everything for that key, and what must the application track?"
options:
  - text: "The read must fan out across all eight buckets and recombine, and the application must track which keys are split so it knows when a read needs the fan-out"
    correct: true
  - text: "Nothing changes for reads; the database automatically reassembles the buckets on any query for that key"
    correct: false
  - text: "Reads get faster because the data is spread, so no bookkeeping is needed"
    correct: false
  - text: "The read still prunes to one partition because the author is enough to route it"
    correct: false
explain: "Splitting scatters the rows on purpose, so a read for the whole key has to query every bucket and combine the results -- a scatter-gather you created deliberately. And since only hot keys are split, the application must keep a record of which keys are split and their bucket counts, and apply that knowledge on every read and write. With a compound key of (author, bucket), an equality on author alone cannot even prune, which is why the fan-out is forced. You spread the writes by making every access to the hot key more expensive, so you split only the keys that need it."
```

```task
id: xhs-split-the-celebrity
title: "Reproduce a hot spot, then split it"
goal: |
  The setup has brought up a Postgres container named `pg` and built two tables:
  `posts(id, author, body)` hash-partitioned on `author` across `posts_h0..posts_h3`, already seeded
  with four thousand ordinary authors; and `posts_split(id, author, bucket, body)` hash-partitioned on
  the compound key `(author, bucket)` across `ps_h0..ps_h3`, currently empty.

  Reproduce the celebrity hot spot, then relieve it.

  1. Insert 10000 posts into `posts`, all with author `star`. Then write into `hot.txt` the number of
     distinct partitions that hold a `star` row, as a single line -- read it with
     `count(DISTINCT tableoid)` filtered to `author = 'star'`.
  2. Insert 10000 posts into `posts_split`, all with author `star`, each with a random `bucket` from 0
     to 7. Then write into `spread.txt` the number of distinct partitions that hold a `star` row there,
     the same way.

  Run psql inside the container with `docker exec pg psql -U postgres` and redirect output to files on
  the node.
folder: /home/learner/lab/hash-vs-range/skew
setup: |
  mkdir -p /home/learner/lab/hash-vs-range/skew
  rm -f /home/learner/lab/hash-vs-range/skew/*.txt
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for "docker exec pg pg_isready -q" --timeout 60
  docker exec pg psql -U postgres -q -c "CREATE TABLE posts (id bigint GENERATED ALWAYS AS IDENTITY, author text NOT NULL, body text) PARTITION BY HASH (author)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE posts_h0 PARTITION OF posts FOR VALUES WITH (MODULUS 4, REMAINDER 0)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE posts_h1 PARTITION OF posts FOR VALUES WITH (MODULUS 4, REMAINDER 1)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE posts_h2 PARTITION OF posts FOR VALUES WITH (MODULUS 4, REMAINDER 2)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE posts_h3 PARTITION OF posts FOR VALUES WITH (MODULUS 4, REMAINDER 3)"
  docker exec pg psql -U postgres -q -c "INSERT INTO posts (author, body) SELECT 'user-' || g, 'post' FROM generate_series(1, 4000) g"
  docker exec pg psql -U postgres -q -c "CREATE TABLE posts_split (id bigint GENERATED ALWAYS AS IDENTITY, author text NOT NULL, bucket int NOT NULL, body text) PARTITION BY HASH (author, bucket)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE ps_h0 PARTITION OF posts_split FOR VALUES WITH (MODULUS 4, REMAINDER 0)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE ps_h1 PARTITION OF posts_split FOR VALUES WITH (MODULUS 4, REMAINDER 1)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE ps_h2 PARTITION OF posts_split FOR VALUES WITH (MODULUS 4, REMAINDER 2)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE ps_h3 PARTITION OF posts_split FOR VALUES WITH (MODULUS 4, REMAINDER 3)"
hints:
  - "`SELECT 'star', 'post' FROM generate_series(1,10000)` inserts ten thousand rows all for the one author."
  - "For the split, pick the bucket with `(floor(random() * 8))::int` in the SELECT list."
  - "`count(DISTINCT tableoid)` over `WHERE author = 'star'` gives the number of partitions holding the hot key; read it with `-tA` so the file is just the number."
  - "The first number must be 1 (one key, one partition); the second must be greater than 1 (the buckets spread across partitions)."
checks:
  - name: "The un-split celebrity concentrated on exactly one partition"
    run: cd /home/learner/lab/hash-vs-range/skew && test -s hot.txt && test "$(tr -d '[:space:]' < hot.txt)" = "1" && echo CONFIRMED
    expect: CONFIRMED
  - name: "The compound key spread the celebrity across more than one partition"
    run: cd /home/learner/lab/hash-vs-range/skew && test -s spread.txt && test "$(tr -d '[:space:]' < spread.txt)" -gt 1 && echo CONFIRMED
    expect: CONFIRMED
  - name: "All ten thousand split rows were actually written"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM posts_split WHERE author = 'star'"
    expect: "10000"
solution: |
  cd /home/learner/lab/hash-vs-range/skew
  docker exec pg psql -U postgres -q -c "INSERT INTO posts (author, body) SELECT 'star', 'post' FROM generate_series(1, 10000) g"
  docker exec pg psql -U postgres -tAc "SELECT count(DISTINCT tableoid) FROM posts WHERE author = 'star'" > hot.txt
  docker exec pg psql -U postgres -q -c "INSERT INTO posts_split (author, bucket, body) SELECT 'star', (floor(random() * 8))::int, 'post' FROM generate_series(1, 10000) g"
  docker exec pg psql -U postgres -tAc "SELECT count(DISTINCT tableoid) FROM posts_split WHERE author = 'star'" > spread.txt
```

```mistakes
- mistake: "Believing an even hash spread means you are safe from hot spots"
  fix: "Even spread holds across distinct keys, not within one key. A single high-traffic key -- a celebrity, a huge tenant, a viral item -- hashes to one partition and overloads it while the rest idle. Measure load per key, not just rows per partition, or the skew hides behind a healthy-looking average."
- mistake: "Splitting every key with a random bucket to be safe"
  fix: "Every split key becomes a scatter-gather on read and adds bookkeeping. Splitting keys that are not hot makes all their reads slower for no benefit. Split only the handful of keys hot enough to overload a partition, and keep a record of which ones you split so reads know when to fan out."
- mistake: "Splitting the write path but forgetting the read path"
  fix: "A compound key scatters the rows on purpose, so reading everything for that key must query all the buckets and recombine. With a (key, bucket) partition key, an equality on the key alone cannot even prune. If you add the bucket on write but read as though the key were whole, you will silently see only one bucket's worth of data."
```
