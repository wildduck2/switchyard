---
id: skew-in-joins
title: "Skew in joins"
summary: "A join spreads work across reducers by sending every record for a key to the reducer that owns that key. That is fine when keys are evenly sized, and it falls apart when one key is enormous -- a celebrity user, a null foreign key, a default account -- because all of that key's records land on one reducer while the rest sit idle, and the whole job waits on that single straggler. This lesson reproduces a hot key dominating a join, shows the lopsided reducer load it creates, and fixes it by salting: splitting the hot key into several sub-keys so its work spreads across reducers, with the other side replicated to match."
minutes: 32
objectives:
  - "Explain why a join partitions by key and why one hot key creates a single straggler reducer"
  - "Reproduce a skewed key distribution and measure one key dominating the work"
  - "Spread a hot key by salting it into sub-keys and show the load even out"
  - "Explain why the other side of the join must be replicated across the salt values to stay correct"
  - "Recognize the hot-key problem in production and name the engine features that handle it"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Batch Processing (Chapter 11)"
    url: https://dataintensive.net/
  - title: "MapReduce: Simplified Data Processing on Large Clusters (Dean and Ghemawat, 2004)"
    url: https://research.google.com/archive/mapreduce.html
resources:
  - title: "Apache Spark: skew join optimization"
    url: https://spark.apache.org/docs/latest/sql-performance-tuning.html#optimizing-skew-join
    kind: reference
    note: "Spark's adaptive execution detects a skewed partition and splits it automatically, which is salting done by the engine."
---

Both joins you have built partition work by key. The sort-merge join sends every record for a key to
one reducer; the broadcast join avoids the shuffle but still produces each key's output on whichever
machine holds the big-side records for it. The implicit bet in all of this is that keys are roughly
the same size -- that if you spread a thousand keys across ten reducers, each reducer gets about a
hundred keys' worth of work. When that bet holds, the job finishes in the time the slowest reducer
takes, which is about the average, and adding reducers makes it faster.

Real data does not play along. In almost every dataset that matters, a few keys are enormous and the
rest are tiny. One user has ten million followers and everyone else has a few hundred. One product is
in half the orders. One account is the default that unattributed events get stamped with. And the
worst offender is the null or empty key, which is not one entity at all but every record that was
missing a value, all collapsed onto a single key. DDIA calls these **hot keys** or **linchpin
objects**, and they are poison to a join, because the join's one rule -- all records for a key go to
the same reducer -- means all ten million of the hot key's records go to one reducer. That reducer has
more work than the entire rest of the cluster combined, and every other reducer finishes early and
sits idle while the one hot reducer grinds. The job's running time is now the hot reducer's time, and
adding machines does not help at all, because the extra machines have nothing to do. This is **data
skew**, and it is the thing that turns a join that works in the test environment into a job that runs
for eleven hours in production and then fails.

## Reproduce the hot key

Build a dataset with the shape real data has: one key that dominates and a handful of normal ones.
Here `u1` is the celebrity with a hundred and twenty events, while `u2` through `u6` have six each.

```console runnable
$ mkdir -p ~/lab/joins/skew && cd ~/lab/joins/skew
$ ( for i in $(seq 1 120); do echo "u1,click$i"; done; \
    for u in u2 u3 u4 u5 u6; do for i in $(seq 1 6); do echo "$u,click$i"; done; done ) > events.csv
$ awk -F, '{c[$1]++} END{for(k in c) print k, c[k]}' events.csv | sort -k2,2nr
u1 120
u2 6
u3 6
u4 6
u5 6
u6 6
```

One key holds a hundred and twenty of the hundred and fifty records; the other five share the
remaining thirty. That ratio is mild compared with what production delivers, and it is already enough
to ruin a join. To see why, play the role of the shuffle: assign each key to one of four reducers by
hashing it, and count how much work each reducer gets. A small helper does the hash the way a real
framework would:

```console runnable
$ cd ~/lab/joins/skew
$ cat > reducer_of.py <<'PY'
import sys, hashlib
R = 4
counts = [0] * R
for line in sys.stdin:
    key = line.split(",", 1)[0]
    r = int(hashlib.md5(key.encode()).hexdigest(), 16) % R
    counts[r] += 1
for i, c in enumerate(counts):
    print(f"reducer {i}: {c} records")
PY
$ python3 reducer_of.py < events.csv
reducer 0: 126 records
reducer 1: 6 records
reducer 2: 12 records
reducer 3: 6 records
```

One reducer is carrying the hot key's hundred and twenty records plus whatever else hashed to it,
while the others have a dozen or two. The whole job will wait on that one reducer. No amount of extra
reducers changes this: the hot key is a single key, it hashes to a single reducer, and that reducer
owns all of it. You cannot out-parallelize a hot key by scaling out, because the unit that does not
divide is the key itself.

```mermaid
flowchart TB
  E[events: u1 is hot] --> SH[shuffle: reducer = hash key mod 4]
  SH --> R0["reducer 0: u1 x120 (straggler)"]
  SH --> R1[reducer 1: a few]
  SH --> R2[reducer 2: a few]
  SH --> R3[reducer 3: idle-ish]
  R0 --> W[job waits on reducer 0]
```

## Split the hot key by salting

The fix is to stop treating the hot key as one key. If `u1`'s work is too much for one reducer, break
`u1` into several sub-keys -- `u1#0`, `u1#1`, `u1#2`, `u1#3` -- and scatter its records across them.
This is **salting**: you append a small random (or round-robin) number, the salt, to the hot key, so
what was one giant key becomes `R` medium keys that hash to `R` different reducers. Here the salt is a
round-robin counter so the split is exactly even and the result is easy to check:

```console runnable
$ cd ~/lab/joins/skew
$ awk -F, -v R=4 '{ if ($1=="u1"){k=$1"#"(n%R); n++} else k=$1; print k","$2 }' events.csv > salted.csv
$ awk -F, '{c[$1]++} END{for(k in c) print k, c[k]}' salted.csv | sort -k2,2nr
u1#0 30
u1#1 30
u1#2 30
u1#3 30
u2 6
u3 6
u4 6
u5 6
u6 6
```

The hot key is gone, replaced by four shards of thirty records each. The largest key in the dataset
is now a quarter of what it was, and those four shards hash to four different reducers, so the work
that swamped one reducer is spread across four. Run the reducer assignment again and the load is flat
instead of spiked. You have converted a problem that scaling could not touch into one that scaling can:
double the salt range and the hot key's work halves again.

```mermaid
flowchart TB
  E[events: u1 salted into 4 shards] --> SH[shuffle by salted key]
  SH --> R0["reducer 0: u1#0 x30"]
  SH --> R1["reducer 1: u1#1 x30"]
  SH --> R2["reducer 2: u1#2 x30"]
  SH --> R3["reducer 3: u1#3 x30"]
  R0 --> W[all four finish together]
  R1 --> W
  R2 --> W
  R3 --> W
```

## The catch: the other side must be replicated

Salting splits one side of the join, and that breaks the join unless you do something to the other
side, because correctness depends on matching records meeting on the same reducer. The hot key's
events are now spread across `u1#0` through `u1#3`, but the *profile* for `u1` -- the row on the other
side of the join -- still has the plain key `u1`, which hashes to only one reducer. The events on the
other three reducers would find no profile to join against, and you would silently lose matches.

So the rule is: when you salt the hot key on one side, you must **replicate** the matching row on the
other side across every salt value. The single `u1` profile becomes four rows -- `u1#0`, `u1#1`,
`u1#2`, `u1#3` -- each a copy of the same profile, so that whichever shard an event landed on, its
profile is waiting on that reducer too. The small side pays by carrying `R` copies of each hot key's
row, which is cheap because there are only a few hot keys and the small side is small. This is exactly
what Crunch's sharded join does -- you tell it which keys are hot and it replicates the other input for
them -- and what Pig's skewed join automates by sampling the data first to find the hot keys. The
trade is explicit: you spend a little extra storage and a little duplicated work on the small side to
buy back the parallelism the hot key stole.

```mermaid
flowchart LR
  P["profile u1 (one row)"] --> RP["replicate: u1#0, u1#1, u1#2, u1#3"]
  RP --> J[each salted event finds its profile on its own reducer]
```

## It is the same problem in every engine

You will not usually write the salting by hand, but you will absolutely meet the problem, so you need
to recognize its signature: a job where one task runs many times longer than all the others, a stage
that is 99 percent done for hours, a reducer whose input is orders of magnitude larger than its peers.
That is a hot key, every time. Modern engines fight it for you. Spark's adaptive query execution
detects a partition that is far larger than the median and splits it into sub-partitions at runtime --
salting, performed by the engine once it sees the skew. Hive has a skew-join setting that pulls the
known hot keys into a separate map-side join. But the mechanism underneath all of them is the one you
just built: the hot key is split so its work spreads, and the other side is replicated so the join
stays correct. Knowing that lets you read a stuck job's task list, see the one giant task, and name
the cause -- and, when the engine's automatic handling is not enough, salt the key yourself.

```quiz
id: skew-why-straggler
question: "Why does one hot key create a single straggler reducer that scaling out cannot fix?"
options:
  - text: "A join sends all records for a key to one reducer, so all of the hot key's records land on one reducer regardless of how many reducers exist -- the key is the unit that does not divide"
    correct: true
  - text: "Hot keys hash poorly, so adding reducers eventually spreads them if you add enough"
    correct: false
  - text: "The reducer for the hot key runs on slower hardware than the others"
    correct: false
  - text: "The hot key's records are larger in bytes, not more numerous, so compression would fix it"
    correct: false
explain: "The join's defining rule is that every record for a key goes to the same reducer. A hot key is a single key, so it hashes to a single reducer, and that reducer owns every one of its records -- ten million of them if that is how many there are -- while the other reducers finish early and idle. Adding reducers gives the extra machines nothing to do, because the thing that will not divide is the key itself. The job's running time becomes the hot reducer's time, which is why skew defeats horizontal scaling."
```

```quiz
id: skew-salting
question: "What does salting a hot key do, and what does it buy you?"
options:
  - text: "It appends a small number to the hot key so one giant key becomes several medium sub-keys that hash to different reducers, spreading the work the single key could not divide"
    correct: true
  - text: "It encrypts the key so an attacker cannot tell which key is hot"
    correct: false
  - text: "It removes the hot key's records from the join to keep the job fast"
    correct: false
  - text: "It sorts the hot key's records so the reducer processes them faster"
    correct: false
explain: "Salting splits the hot key: appending a salt of 0..R-1 turns u1 into u1#0 through u1#R-1, which hash to R different reducers, so the work that swamped one reducer now spreads across R of them. It converts a problem scaling could not touch -- a single indivisible key -- into one it can, since widening the salt range splits the work further. The cost is paid on the other side of the join, which must be replicated across the salt values."
```

```quiz
id: skew-replicate
question: "After you salt the hot key on the events side of a join, why must you replicate the matching row on the profiles side across all salt values?"
options:
  - text: "The events are now spread across u1#0..u1#R-1 on different reducers, but the single plain-keyed profile hashes to only one; without a copy on each salt value, events on the other reducers find no match and are silently lost"
    correct: true
  - text: "Replication is only a performance optimization; the join is correct without it, just slower"
    correct: false
  - text: "To make the profiles side the same size as the events side so the shuffle is balanced"
    correct: false
  - text: "Because the profile row must be sorted to match the salted events"
    correct: false
explain: "Correctness in a join depends on matching records meeting on the same reducer. Salting scatters the hot key's events across R reducers, but the one profile row still carries the plain key u1 and reaches only one of them, so events on the other R-1 reducers would find no profile and drop out of the result. Replicating the profile as u1#0..u1#R-1 puts a copy on every reducer a salted event could land on. The small side carries R copies of each hot key's row -- cheap, because there are few hot keys -- which is exactly what Crunch's sharded join and Pig's skewed join do."
```

```quiz
id: skew-signature
question: "You see a batch job where one task has been running for hours while every other task finished quickly and the stage is stuck at 99 percent. What is the most likely cause?"
options:
  - text: "Data skew from a hot key: one key's records all went to one task, which now has far more work than its peers, and the job cannot finish until it does"
    correct: true
  - text: "The cluster is out of memory, since a slow task always means an OOM condition"
    correct: false
  - text: "The input was not sorted, so the join produced a partial result"
    correct: false
  - text: "Network congestion between the mappers and reducers, which slows all tasks equally"
    correct: false
explain: "One task running many times longer than its peers, a stage stuck near complete, a reducer whose input dwarfs the others -- that signature is a hot key, every time. All of that key's records landed on one task, which has orders of magnitude more work than the rest, and the job waits on it while the others idle. The fix is the one you built: split the hot key by salting so its work spreads, replicating the other side to stay correct. Spark's adaptive execution and Hive's skew-join setting automate exactly this."
```

## Practice

```task
id: skew-spread-the-hot-key
title: "Measure a hot key, then salt it flat"
goal: |
  Work in `/home/learner/lab/joins/skew-practice`. The setup has written `events.csv` with lines
  `key,payload`, where one key is hot and dominates the dataset.

  Measure the skew, then spread it:

  1. Write `before.txt` with one line per key as `key count`, sorted by count descending (highest
     first). This shows the hot key dominating.
  2. Salt only the hot key into 4 shards using a round-robin counter, turning `<hot>` into
     `<hot>#0`, `<hot>#1`, `<hot>#2`, `<hot>#3`. Write the salted stream (`saltedkey,payload`) to
     `salted.csv`.
  3. Write `after.txt` with one line per key as `key count` over `salted.csv`, sorted by count
     descending.

  The hot key is `u1`. Spread its records as evenly as you can, so that after salting no single key is
  larger than one quarter of the hot key's original count.
folder: /home/learner/lab/joins/skew-practice
setup: |
  mkdir -p /home/learner/lab/joins/skew-practice
  rm -f /home/learner/lab/joins/skew-practice/*.txt /home/learner/lab/joins/skew-practice/salted.csv
  ( for i in $(seq 1 120); do echo "u1,click$i"; done
    for u in u2 u3 u4 u5 u6; do for i in $(seq 1 6); do echo "$u,click$i"; done; done
  ) > /home/learner/lab/joins/skew-practice/events.csv
hints:
  - "Count keys with awk -F, '{c[$1]++} END{for(k in c) print k, c[k]}' and sort with sort -k2,2nr."
  - "Salt in awk: when $1 is u1, build the key as $1 \"#\" (n%4) and increment n; otherwise keep $1. Print the key, a comma, then $2."
  - "The round-robin counter n starts at 0 and increments only on hot-key rows, so the 120 rows split 30 per shard."
checks:
  - name: "before.txt shows u1 as the hot key with 120 records"
    run: cd /home/learner/lab/joins/skew-practice && test -s before.txt && head -n1 before.txt
    expect: "u1 120"
  - name: "salted.csv no longer contains the bare hot key u1"
    run: cd /home/learner/lab/joins/skew-practice && grep -c '^u1,' salted.csv
    expect: "0"
  - name: "the hot key was split into exactly four salted shards"
    run: cd /home/learner/lab/joins/skew-practice && cut -d, -f1 salted.csv | grep '^u1#' | sort -u | wc -l | tr -d ' '
    expect: "4"
  - name: "after salting, the largest key is 30 -- a quarter of the original hot key"
    run: cd /home/learner/lab/joins/skew-practice && test -s after.txt && sort -k2,2nr after.txt | head -n1 | awk '{print $2}'
    expect: "30"
solution: |
  cd /home/learner/lab/joins/skew-practice
  awk -F, '{c[$1]++} END{for(k in c) print k, c[k]}' events.csv | sort -k2,2nr > before.txt
  awk -F, -v R=4 '{ if ($1=="u1"){k=$1"#"(n%R); n++} else k=$1; print k","$2 }' events.csv > salted.csv
  awk -F, '{c[$1]++} END{for(k in c) print k, c[k]}' salted.csv | sort -k2,2nr > after.txt
```

```command
id: skew-other-side
question: "You salt a hot key on one side of a join into several shards. To keep the join correct, what must you do to the matching row on the other side?"
accept:
  - "replicate it"
  - "replicate"
  - "replicate it across all salt values"
  - "copy it to every salt value"
explain: "Salting scatters the hot key's records across several reducers, but the matching row on the other side still carries the plain key and reaches only one of them. You must replicate that row across every salt value -- one copy per shard -- so that whichever shard a record landed on, its match is waiting on that reducer. The small side carries R copies of each hot key's row, which is cheap because there are few hot keys, and it is exactly what Crunch's sharded join and Pig's skewed join do."
```

## What to carry away

A join bets that keys are evenly sized, and real data breaks that bet with hot keys -- a celebrity, a
default account, the null foreign key that swallows every missing value. Because all records for a key
go to one reducer, a hot key creates a straggler that the whole job waits on, and scaling out does not
help because a single key does not divide. Salting divides it: split the hot key into sub-keys so its
work spreads across reducers, and replicate the other side across the salt values so the join stays
correct. Engines like Spark and Hive now do this automatically, but the signature -- one task running
for hours while the rest idle -- is yours to recognize, and the fix underneath every automatic version
is the one you just ran by hand. That closes the batch-joins module: sort-merge for two large sides,
broadcast for one small side, and salting for when a single key is larger than any reducer can bear.
