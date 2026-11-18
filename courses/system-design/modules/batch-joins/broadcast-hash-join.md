---
id: broadcast-hash-join
title: "Broadcast hash join"
summary: "When one side of a join is small -- a dimension table, a lookup of countries or products or users -- you do not need to sort and shuffle the huge side at all. You load the small side into an in-memory hash table, copy that table to every machine, and then stream the big side straight through it, probing the hash for each record. There is no sort and no shuffle, which is the whole win: it is a map-side join. This lesson builds it with awk and Python, shows that the probe side streams in constant memory while the build side must fit entirely in RAM, and finds the size where the small side stops being small and the join falls back to sort-merge."
minutes: 30
objectives:
  - "Build a broadcast hash join: load the small side into a hash table and probe it while streaming the big side"
  - "Explain why it needs no sort and no shuffle, and why that makes it a map-side join"
  - "Show that the probe side streams in constant memory while the build side is fully resident"
  - "Find the size threshold where the small side no longer fits and the join must fall back to sort-merge"
  - "Choose between broadcast and sort-merge from the sizes of the two sides"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Batch Processing (Chapter 10)"
    url: https://dataintensive.net/
  - title: "Spark SQL: Relational Data Processing in Spark (Armbrust et al., 2015)"
    url: https://dl.acm.org/doi/10.1145/2723372.2742797
resources:
  - title: "Apache Spark: broadcast join hints"
    url: https://spark.apache.org/docs/latest/sql-performance-tuning.html#broadcast-hint-for-sql-queries
    kind: reference
    note: "The production knob that tells Spark a side is small enough to broadcast, with a default size threshold you can raise."
---

The sort-merge join from the last lesson treats both sides the same: sort this one, sort that one,
merge. That even-handedness is the right call when both sides are genuinely large, but it is wasteful
when they are lopsided, which in practice they usually are. Most joins are a huge fact table against
a small dimension table: a billion events against ten thousand users, a terabyte of orders against a
few hundred products, a year of page views against the list of countries. Sorting and shuffling the
billion-row side so it can meet a ten-thousand-row side is paying the full price of the expensive
operation to accommodate the cheap one.

The broadcast hash join notices the asymmetry and exploits it. If the small side fits in memory, you
do not sort anything. You read the entire small side into an in-memory hash table -- key to record --
once, and you hand a copy of that table to every machine that holds a piece of the big side.
"Broadcast" is that copy: the small table goes everywhere. Then each machine streams its slice of the
big side straight through, and for each record it looks up the join key in the hash table it already
has in memory. A hash lookup is a constant-time operation with no seeking, so the join costs one
sequential pass over the big side and nothing else. No sort, no shuffle, no reducers.

That last part is the headline. The reason sort-merge is expensive on a cluster is the shuffle, the
all-to-all movement of data across the network to get each key onto one reducer. A broadcast join has
no shuffle at all. Every machine already has the whole small side, so it can finish the join for its
slice of the big side entirely on its own, reading no data from any other machine. It is a **map-side
join**: it happens in the map tasks, with no reduce phase, because there is nothing to gather.

## Build the table once, probe it for every record

`awk` makes the shape unmistakable. The idiom `NR==FNR` is true only while awk is reading its first
file, so you use the first file to build the hash and every later file to probe it. Reuse the two
datasets from the sort-merge lesson -- a small `users.csv` keyed by user id, and a big `events.csv`:

```console runnable
$ mkdir -p ~/lab/joins/bhj && cd ~/lab/joins/bhj
$ cat > users.csv <<'CSV'
1,Ada
2,Bri
3,Cy
4,Dot
CSV
$ cat > events.csv <<'CSV'
1,login
3,search
1,logout
2,login
4,purchase
3,login
CSV
$ awk -F, 'NR==FNR{name[$1]=$2; next} {print $1","name[$1]","$2}' users.csv events.csv
1,Ada,login
3,Cy,search
1,Ada,logout
2,Bri,login
4,Dot,purchase
3,Cy,login
```

Read that awk program as two phases. While it is on the first file (`NR==FNR`), it fills the
associative array `name`, keyed by user id -- that is the build phase, and `users.csv` is the build
side. The `next` skips to the following line so nothing is printed yet. Once it moves to the second
file the condition is false, so for each event it prints the id, the name it looks up from the hash,
and the action -- that is the probe phase, and `events.csv` is the probe side. The output is the same
join the sort-merge produced, but notice what did *not* happen: nothing was sorted, and the two files
were never brought into key order against each other.

```mermaid
flowchart LR
  S[small side: users] --> B[build hash table: id to name]
  B --> C[copy table to every machine]
  C --> P1[machine 1: stream its events, probe hash]
  C --> P2[machine 2: stream its events, probe hash]
  P1 --> O[joined output]
  P2 --> O
```

## One side is held; the other merely flows past

The asymmetry between the two sides is the entire character of this join, and it is worth making
physical. The build side is held: every one of its records sits in the hash table for the whole
duration, so the memory the join needs is the size of the small side. The probe side is not held at
all; each record arrives, probes the hash, produces its output, and is immediately forgotten. The
probe side streams in constant memory no matter how big it is.

You can see the probe side's indifference to size directly. Blow `events.csv` up to a hundred
thousand rows and join it against the same four-row `users.csv`; the hash table is still four entries,
and the join still runs in a single pass:

```console runnable
$ cd ~/lab/joins/bhj
$ yes "1,login" | head -n 100000 > big_events.csv
$ awk -F, 'NR==FNR{name[$1]=$2; next} {print $1","name[$1]","$2}' users.csv big_events.csv | wc -l
100000
```

A hundred thousand output rows, and the join never needed more memory than it took to hold four
users. That is the property you are buying: the big side's size does not enter into the memory
budget. Now hold that thought and turn it around, because the build side does not get the same deal.

## Where the small side stops being small

The broadcast join has exactly one precondition, and it is not negotiable: the build side must fit in
the memory of a single machine, because every machine builds the whole hash table. Everything good
about the join -- no sort, no shuffle, a lookup per record -- rests on that table being in RAM. So the
question that decides whether you can use the join at all is: how big does the small side get before
it no longer fits?

Make the dependence on build-side size visible. Load build sides of growing row counts into a Python
dict -- the same hash table awk built -- and measure the memory each one costs with `tracemalloc`:

```console runnable
$ cd ~/lab/joins/bhj
$ cat > buildmem.py <<'PY'
import sys, tracemalloc
rows = int(sys.argv[1])
tracemalloc.start()
table = {}
for i in range(rows):
    table[i] = f"name{i}"
_, peak = tracemalloc.get_traced_memory()
print(f"{rows} rows -> {peak // 1024} KiB resident")
PY
$ for n in 1000 10000 100000 1000000; do python3 buildmem.py "$n"; done
1000 rows -> 106 KiB resident
10000 rows -> 1069 KiB resident
100000 rows -> 14658 KiB resident
1000000 rows -> 121898 KiB resident
```

The memory grows in lockstep with the row count, because every row of the build side is a live entry
in the table. On a laptop this is nothing; the small side of a real join might be a product catalog of
ten thousand rows that costs a megabyte, and a megabyte fits anywhere. But a "small" side has a way of
growing. The dimension table that was ten thousand users last year is fifty million this year, and
fifty million rows at a hundred bytes each is five gigabytes of hash table that every mapper must now
hold at once, on top of the framework and the JVM and everything else. At that point one of two things
happens: the build side does not fit and the job fails with an out-of-memory error, or your system is
smart enough to see the size and silently fall back to a sort-merge join -- paying the shuffle you
were trying to avoid.

Production systems make the threshold a dial. Spark will broadcast a side automatically only if its
estimated size is below `spark.sql.autoBroadcastJoinThreshold`, which defaults to ten megabytes; above
that it plans a shuffle-based join instead. You can raise the dial when you have the memory and know
the side really is bounded, and you can force a broadcast with a hint when the optimizer's size
estimate is wrong. But the dial exists because the question "is the small side small enough?" has no
universal answer -- it is the size of the build side against the memory of one machine, and that is
the single number that decides whether this join is available.

```mermaid
stateDiagram-v2
  [*] --> Check: planner estimates small side
  Check --> Broadcast: fits in one machine's memory
  Check --> SortMerge: too large to hold
  Broadcast --> [*]: map-side join, no shuffle
  SortMerge --> [*]: shuffle both sides, then merge
```

## Choosing between the two joins

The decision reduces to the sizes of the two sides, and it is almost mechanical. If one side fits in
memory, broadcast it and hash-join: you skip the sort and the shuffle, and the join is a single pass
over the big side. If neither side fits in memory, you cannot build a hash table of either one, so the
broadcast join is off the table and sort-merge is the join that still works, at the cost of sorting
and shuffling both sides. The crossover is not about row counts in the abstract; it is about whether
the smaller side fits in the RAM of one machine.

There is a middle ground worth naming so you are not surprised by it. When the small side is too big
to broadcast whole but both sides can be partitioned the same way -- hashed into the same number of
buckets on the join key -- each machine can broadcast and hash-join one matching pair of buckets at a
time. That partitioned hash join is a shuffle (you had to hash both sides into buckets) followed by a
per-bucket broadcast join, and it is how real engines join two large tables with a hash rather than a
merge. But the clean case, the one you reach for first and the one that actually skips the shuffle, is
the broadcast join, and its precondition is simply that one side is small enough to carry everywhere.

```quiz
id: bhj-no-shuffle
question: "What is the defining advantage of a broadcast hash join over a sort-merge join on a cluster?"
options:
  - text: "It has no shuffle: every machine already holds the whole small side, so it finishes the join for its slice of the big side locally, with no all-to-all data movement and no reduce phase"
    correct: true
  - text: "It produces a sorted output, which the sort-merge join cannot"
    correct: false
  - text: "It uses less memory, because neither side is held in memory"
    correct: false
  - text: "It is the only join that can express an outer join"
    correct: false
explain: "The expensive part of a sort-merge join on a cluster is the shuffle -- moving data across the network so each key lands on one reducer. A broadcast join eliminates it: the small side is copied to every machine, so each machine has everything it needs to join its slice of the big side without reading from any other machine. That makes it a map-side join with no reduce phase. The trade is memory: every machine must hold the whole small side, which is the precondition the sort-merge join does not have."
```

```quiz
id: bhj-probe-streams
question: "In a broadcast hash join, how does memory usage depend on the size of the two sides?"
options:
  - text: "Memory is the size of the build (small) side, which is held whole in the hash table; the probe (big) side streams through in constant memory regardless of how large it is"
    correct: true
  - text: "Memory is the size of the larger side, since the big side must be hashed too"
    correct: false
  - text: "Memory is the sum of both sides, because both are loaded before the join starts"
    correct: false
  - text: "Memory is constant and independent of both sides"
    correct: false
explain: "Every record of the build side lives in the hash table for the whole join, so the memory footprint is the size of the small side. The probe side is never held: each record arrives, looks up its key, emits its output, and is forgotten, so the big side streams in constant memory no matter how many rows it has. That asymmetry is the whole point -- you can join a billion-row side cheaply precisely because it only ever flows past the resident small table."
```

```quiz
id: bhj-threshold
question: "A dimension table that was 10,000 rows is now 50 million rows. Why might a join that used to be a broadcast join now fail or change plan?"
options:
  - text: "Every machine must hold the whole build side in memory; once it no longer fits, the job either runs out of memory or falls back to a shuffle-based sort-merge join"
    correct: true
  - text: "The hash table's lookups become slower than linear once it holds millions of rows"
    correct: false
  - text: "Broadcast joins only support build sides under a fixed row count, unrelated to memory"
    correct: false
  - text: "The probe side also grew, so it no longer fits in memory either"
    correct: false
explain: "The broadcast join's one precondition is that the build side fits in the memory of a single machine, because every machine builds the whole hash table. Fifty million rows at a hundred bytes is five gigabytes per mapper, which may not fit alongside everything else. Then either the job dies with an out-of-memory error or the planner sees the size and switches to a sort-merge join, paying the shuffle you were avoiding. Spark makes this a dial -- autoBroadcastJoinThreshold, default 10 MB -- because whether a side is small enough has no universal answer; it is the build size against one machine's memory."
```

```quiz
id: bhj-choose
question: "How do you choose between a broadcast hash join and a sort-merge join?"
options:
  - text: "If one side fits in a single machine's memory, broadcast it and hash-join (no sort, no shuffle); if neither side fits, use sort-merge, which streams both and spills the sort to disk"
    correct: true
  - text: "Always broadcast, because it is faster; sort-merge is only for outer joins"
    correct: false
  - text: "Choose by row count alone: fewer than a million rows broadcasts, more sort-merges"
    correct: false
  - text: "Always sort-merge, because broadcasting risks running out of memory"
    correct: false
explain: "The decision is about memory, not abstract row counts: can the smaller side fit in the RAM of one machine? If yes, broadcast it and skip both the sort and the shuffle -- the join is one pass over the big side. If neither side fits, you cannot build a hash table of either, so the broadcast join is unavailable and sort-merge is the one that still works by spilling its sort to disk. Between those extremes sits the partitioned hash join, a shuffle into matching buckets followed by a per-bucket broadcast."
```

## Practice

```task
id: bhj-broadcast-join
title: "Broadcast a small side and probe a big one"
goal: |
  Work in `/home/learner/lab/joins/bhj-practice`. The setup has written a small `products.csv` with
  lines `sku,label` (four products) and a larger `sales.csv` with lines `sku,qty` (many rows).

  Do a broadcast hash join on `sku` without sorting anything:

  1. Build a hash table from the small side, `products.csv`, mapping each sku to its label.
  2. Stream `sales.csv` through it, and for each sale print `sku,label,qty`. Save the result to
     `joined.csv`.

  The small side is the build side and must be read first; the big side only ever streams past and
  probes the table. Do not sort either file.
folder: /home/learner/lab/joins/bhj-practice
setup: |
  mkdir -p /home/learner/lab/joins/bhj-practice
  rm -f /home/learner/lab/joins/bhj-practice/*.csv
  cat > /home/learner/lab/joins/bhj-practice/products.csv <<'CSV'
  A1,Widget
  B2,Gadget
  C3,Gizmo
  D4,Doohickey
  CSV
  : > /home/learner/lab/joins/bhj-practice/sales.csv
  for i in $(seq 1 2000); do
    echo "A1,1" >> /home/learner/lab/joins/bhj-practice/sales.csv
    echo "B2,2" >> /home/learner/lab/joins/bhj-practice/sales.csv
    echo "C3,3" >> /home/learner/lab/joins/bhj-practice/sales.csv
  done
hints:
  - "awk -F, 'NR==FNR{...build...; next} {...probe...}' products.csv sales.csv reads the small file first and the big file second."
  - "In the build phase store label[$1]=$2; in the probe phase print $1 \",\" label[$1] \",\" $2."
  - "Redirect the awk output to joined.csv; no sort is needed anywhere."
checks:
  - name: "Every sale was joined: 6000 output lines"
    run: cd /home/learner/lab/joins/bhj-practice && test -s joined.csv && wc -l < joined.csv
    expect: "6000"
  - name: "A1 sales carry the Widget label"
    run: cd /home/learner/lab/joins/bhj-practice && grep -m1 '^A1,' joined.csv
    expect: "A1,Widget,1"
  - name: "The label for C3 was looked up from the small side"
    run: cd /home/learner/lab/joins/bhj-practice && grep -c '^C3,Gizmo,3$' joined.csv
    expect: "2000"
  - name: "Nothing was sorted: sales.csv is still in its original order"
    run: cd /home/learner/lab/joins/bhj-practice && head -n 3 joined.csv
    expect: |
      A1,Widget,1
      B2,Gadget,2
      C3,Gizmo,3
solution: |
  cd /home/learner/lab/joins/bhj-practice
  awk -F, 'NR==FNR{label[$1]=$2; next} {print $1","label[$1]","$2}' products.csv sales.csv > joined.csv
```

```command
id: bhj-which-side
question: "In a broadcast hash join, which side is loaded whole into the in-memory hash table -- the big side or the small side? Write 'small' or 'big'."
accept:
  - "small"
  - "the small side"
  - "small side"
explain: "The small side is the build side: it is read once into a hash table that is then copied to every machine. The big side is the probe side -- it streams past the resident table, looking up each record's key, and is never held in memory. That is why the join's memory cost is the size of the small side and the big side's size does not matter, and it is why the precondition is simply that the small side fits in one machine's RAM."
```

## What to carry away

A broadcast hash join exploits the lopsidedness that most joins have: a huge fact side against a small
dimension side. Load the small side into a hash table, copy it to every machine, and stream the big
side through, probing once per record. There is no sort and no shuffle, so it is a map-side join and
the fastest join you can do -- when it is available. Its one precondition is that the small side fits
in the memory of a single machine, which is why a dimension table that quietly grows can turn a fast
broadcast join into an out-of-memory crash or a fallback to sort-merge. Choose by memory: small side
fits, broadcast; neither fits, sort-merge. The next lesson looks at what happens when the data inside
a single key is itself lopsided -- when one key is so hot it swamps whichever join you chose.
