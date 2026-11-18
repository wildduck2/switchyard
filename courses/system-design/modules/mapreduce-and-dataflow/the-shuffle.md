---
id: the-shuffle
title: "The shuffle"
summary: "The shuffle is the all-to-all data move between map and reduce: every reduce task has to pull, from every map task, the records whose key belongs to it. It is the only stage that moves data across the network for potentially every record in the dataset, it is a barrier that reduce cannot start before, and it is why batch jobs are usually shuffle-bound rather than CPU-bound. This lesson makes the shuffle's cost a number you can read, then shrinks it with a combiner -- map-side pre-aggregation -- and proves, on captured evidence rather than a live race, that the combiner moved far fewer bytes while computing the identical answer. You come away able to look at a job and estimate its shuffle."
minutes: 32
objectives:
  - "Describe the shuffle as the all-to-all move of each key's pairs from every mapper to the right reducer"
  - "Explain why the shuffle dominates job cost: it crosses the network, spills to disk, sorts, and is a barrier"
  - "Measure the bytes a shuffle would move for a word-count job, with and without a combiner"
  - "Use a combiner (map-side aggregation) to cut shuffle bytes, and show it does not change the result"
  - "Capture the byte measurements as evidence and assert the invariant that the combiner shrank the shuffle"
sources:
  - title: "MapReduce: Simplified Data Processing on Large Clusters (Dean and Ghemawat, 2004)"
    url: https://research.google.com/archive/mapreduce.html
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Batch Processing: The Shuffle (Chapter 10)"
    url: https://dataintensive.net/
resources:
  - title: "Apache Spark -- Shuffle operations and performance"
    url: https://spark.apache.org/docs/latest/rdd-programming-guide.html#shuffle-operations
    kind: reference
    note: "A modern engine's account of why the shuffle is the expensive operation and how to reduce it."
---

Two lessons ago the mapper threw out ten pairs and a Unix `sort` brought the matching keys together. On
one machine that regrouping is a local sort. On a cluster it is the single most expensive thing the job
does, and it has a name worth respecting: the **shuffle**. The map tasks ran wherever the data happened
to live, scattered across the cluster, and each one produced pairs for every possible key. The reduce
tasks are partitioned -- reducer A owns keys `a` through `m`, reducer B owns `n` through `z`, say -- so
before any reducer can fold a key, the pairs for that key have to travel from wherever a mapper emitted
them to the one reducer that owns them. Every mapper has a little bit of every reducer's data, so the
move is **all-to-all**: with M mappers and R reducers, there are up to M times R flows, and between them
they can carry the entire map output across the network.

```mermaid
flowchart LR
  M1[map 1] --> P1{{partition by hash key mod R}}
  M2[map 2] --> P2{{partition by hash key mod R}}
  M3[map 3] --> P3{{partition by hash key mod R}}
  P1 --> RA[reduce A]
  P1 --> RB[reduce B]
  P2 --> RA
  P2 --> RB
  P3 --> RA
  P3 --> RB
```

Mechanically it goes like this. On the map side, each task hashes every pair's key, computes
`hash(key) mod R` to decide which reducer owns it, sorts its output by that partition and key, and
spills it to its own **local** disk -- not the replicated filesystem, just the machine's own disk,
because it is throwaway. On the reduce side, each reducer reaches out to every map task and fetches the
one partition that belongs to it, then merge-sorts those fetched runs so each key's values arrive
together. That fetch-and-merge is the shuffle proper, and three things about it make it the part of the
job you wait on:

- **It crosses the network for nearly every record.** Narrow work -- map, filter -- is local and moves
  nothing. The shuffle can move the whole map output between machines.
- **It hits disk twice.** Mappers spill their sorted output locally; reducers often spill the fetched
  data again while merging, because it does not fit in memory.
- **It is a barrier.** A reduce task cannot begin folding a key until it has pulled that key's pairs
  from *every* mapper, so the slowest mapper feeding a reducer gates that reducer. One straggler in the
  map stage delays the reduce stage.

Put those together and the rule of thumb falls out: batch jobs are usually **shuffle-bound**, not
CPU-bound. The map and reduce functions are often trivial -- increment a counter, pick a maximum -- and
the time goes to moving and sorting the bytes between them. So the first question to ask of any batch
job is not "is my code fast" but "how much data crosses the shuffle", because that is the number that
sets the clock.

## Make the shuffle a number

The bytes that cross the shuffle are exactly the bytes of the map output, so you can measure the
shuffle without a cluster: build the map output and weigh it. Start with a corpus where one word is
very common, because that is where the interesting move is:

```console runnable
$ mkdir -p ~/lab/mapreduce/shuffle && cd ~/lab/mapreduce/shuffle
$ for i in $(seq 1 20); do echo "the cat the dog the bird"; done > input.txt
$ wc -l input.txt
20 input.txt
```

Twenty identical lines, each `the cat the dog the bird`, so `the` appears 60 times and the other three
words 20 times each -- 120 word tokens over four distinct keys. The naive mapper emits one `(word, 1)`
pair per token, and every one of those 120 pairs would have to cross the shuffle:

```console runnable
$ cd ~/lab/mapreduce/shuffle
$ cat > map.py <<'PY'
import sys
for line in sys.stdin:
    for word in line.split():
        print(f"{word}\t1")
PY
$ python3 map.py < input.txt | wc -l
120
$ python3 map.py < input.txt | wc -c
740
```

That byte count is the size of the shuffle for this job: 120 little records, most of them the word
`the` paired with a `1`, all destined for the reducer that owns `the`. On a real job with a billion
rows this is gigabytes crossing the network, and it is pure waste, because the reducer is only going to
add those `1`s up anyway.

## The combiner: do the adding early

Here is the fix the MapReduce paper shipped with from the start: a **combiner**. A combiner is a reduce
that runs on the map side, on each map task's own output, before the shuffle. If reduce is just summing,
then a map task that produced `the 1` sixty times can collapse them to `the 60` right there, locally, and
send one pair instead of sixty. The reducer still sums across map tasks, so the final answer is
identical -- it just sums a handful of partial totals instead of a flood of ones.

```console runnable
$ cd ~/lab/mapreduce/shuffle
$ cat > combine.py <<'PY'
import sys
from collections import defaultdict
counts = defaultdict(int)
for line in sys.stdin:
    word, value = line.rstrip("\n").split("\t")
    counts[word] += int(value)
for word, total in counts.items():
    print(f"{word}\t{total}")
PY
$ python3 map.py < input.txt | python3 combine.py | wc -l
4
$ python3 map.py < input.txt | python3 combine.py | wc -c
29
```

Four records now instead of 120, and a byte count a fraction of the first. The shuffle for this job
just shrank by roughly thirty to one, and it shrinks more the more skewed the data is -- the commoner
`the` gets, the more the combiner saves, which is the opposite of how skew usually hurts you. The
reducer's job did not change and neither did its output; what changed is how much had to cross the wire
to reach it.

A combiner is only valid when the reduce operation is **commutative and associative** -- when combining
partial results in any grouping gives the same answer. Sum, count, min, max and the like qualify.
Average does not, directly: you cannot average a set of averages, so you carry `(sum, count)` through
the combiner and divide only at the very end. Getting this wrong gives a job that is fast and wrong,
which is why the combiner is a deliberate optimization you assert the correctness of, not a default.

## Assert on the capture, not the race

The two byte counts are the evidence, and we treat them the way the whole course treats transient
measurements: capture each one the instant it is true, derive the verdict, and assert the invariant
against the record rather than re-running the measurement inside the check. The exact byte counts depend
on word lengths and will wobble if the corpus changes; the invariant does not wobble, because a combiner
that pre-aggregates cannot produce more records than the raw map output. So we assert the direction --
combiner bytes are fewer than no-combiner bytes -- not the number.

```mermaid
sequenceDiagram
  participant Exp as Experiment
  participant Cap as cap
  participant Ev as /tmp/evidence.jsonl
  participant Chk as check (later)
  Exp->>Cap: cap shuffle phase=nocombiner bytes=720
  Exp->>Cap: cap shuffle phase=combiner bytes=24
  Cap->>Ev: one JSON line each
  Exp->>Exp: combiner < nocombiner ? cap combiner reduced=yes
  Chk->>Ev: assert-evidence combiner --where reduced=yes
  Note over Chk: invariant on the record,<br/>not a re-measured race
```

The practice task does exactly this, and adds the check that matters most: that the answer computed
through the combiner is the same answer -- `the` still totals 60 -- so the optimization is proved to be
free of cost as well as effective.

```quiz
id: sh-what
question: "What is the shuffle, precisely?"
options:
  - text: "The all-to-all move in which every reduce task pulls, from every map task, the pairs whose key is partitioned to it, then merge-sorts them so each key's values arrive together"
    correct: true
  - text: "The random reordering of input records before the map stage, to balance load across mappers"
    correct: false
  - text: "The replication of the final output across several nodes for durability"
    correct: false
  - text: "The step where the reduce function folds each key's values into a total"
    correct: false
explain: "Map tasks run scattered across the cluster and each produces pairs for every key; reduce tasks are partitioned by key. The shuffle is the stage that gets each key's pairs from wherever a mapper emitted them to the single reducer that owns that key -- every mapper holds a little of every reducer's data, so it is an all-to-all transfer, after which each reducer merge-sorts its fetched pieces. It is not a pre-map randomization, not the output replication, and not the fold itself; it is the move-and-regroup between map and reduce."
```

```quiz
id: sh-dominates
question: "Why is the shuffle usually the dominant cost of a batch job, rather than the map or reduce computation?"
options:
  - text: "It crosses the network for nearly every record, spills to disk on both sides, and is a barrier the reduce stage cannot start before, while map and reduce are often trivial per-record work"
    correct: true
  - text: "The map and reduce functions are computationally heavy, and the shuffle just forwards their results quickly"
    correct: false
  - text: "The shuffle recomputes the whole dataset several times to guard against failure"
    correct: false
  - text: "The shuffle compresses and encrypts every record, which is slow"
    correct: false
explain: "Map and reduce are typically cheap per record -- emit a pair, add some numbers. The shuffle is where the data actually moves: it can carry the entire map output across the network, it spills to local disk when the data does not fit in memory on either side, and it is a barrier, because a reducer cannot fold a key until it has fetched that key's pairs from every mapper, so one slow mapper gates the reduce stage. That is why the first question about a batch job's speed is how many bytes cross the shuffle, not how fast the code is."
```

```quiz
id: sh-combiner
question: "A combiner sums the word-count pairs on each map task before the shuffle. What does it change, and when is it valid?"
options:
  - text: "It cuts the bytes crossing the shuffle by pre-aggregating each key locally, without changing the final result; it is valid only when the reduce is commutative and associative, such as sum, count, min or max"
    correct: true
  - text: "It makes the reduce stage unnecessary, since the combiner has already produced the final totals"
    correct: false
  - text: "It changes the result to an approximation in exchange for speed, so it is used only when exact answers are not needed"
    correct: false
  - text: "It is always safe to apply to any reduce function, which is why frameworks enable it by default"
    correct: false
explain: "A combiner is a map-side reduce: it folds a map task's own output before it is shuffled, so sixty `the 1` pairs become one `the 60`, and far fewer bytes cross the network. The reducer still sums across map tasks, so the answer is identical -- but only because sum is commutative and associative, meaning partial results can be combined in any grouping. Average is the classic trap: you must carry sum and count through the combiner and divide at the end, not average the averages. Because a wrong combiner yields a fast wrong answer, it is a deliberate, asserted optimization, not a default."
```

```quiz
id: sh-skew-combiner
question: "The corpus repeats `the` far more than any other word. How does that skew interact with the combiner's benefit?"
options:
  - text: "The more skewed the data, the more the combiner saves, because a common key collapses from many pairs to one on every map task"
    correct: true
  - text: "Skew defeats the combiner, because a common key cannot be pre-aggregated"
    correct: false
  - text: "Skew has no effect on the combiner, which saves the same fraction regardless"
    correct: false
  - text: "Skew makes the combiner produce a wrong answer for the common key"
    correct: false
explain: "The combiner's saving on a key is proportional to how many pairs for that key a single map task emitted: sixty `the 1` pairs collapse to one `the 60`, while a word seen once collapses from one to one and saves nothing. So the commoner a key is, the bigger its collapse, and a skewed corpus is exactly where the combiner shines. This is a rare case where skew helps rather than hurts -- though skew at the reducer, where one key's values all land on one machine, is a real problem the batch-joins module takes up next."
```

## Practice

```task
id: sh-measure-and-combine
title: "Weigh the shuffle, then shrink it with a combiner"
goal: |
  Work in `/home/learner/lab/mapreduce/shuffle`. The setup has written `input.txt` (twenty lines of
  `the cat the dog the bird`) and truncated `/tmp/evidence.jsonl`. Measure the shuffle a word-count job
  would move, cut it with a combiner, and prove the cut was real and free.

  1. Write a mapper that emits one `word<TAB>1` per token. Run it over `input.txt`, measure the bytes of
     its output with `wc -c`, and `cap shuffle phase=nocombiner bytes=<n>`. These are the bytes the
     shuffle moves with no combiner.
  2. Write a combiner that sums the pairs by key (a map-side reduce). Pipe the mapper through it, measure
     the bytes with `wc -c`, and `cap shuffle phase=combiner bytes=<n>`.
  3. If the combiner's bytes are fewer than the no-combiner bytes, `cap combiner reduced=yes`, otherwise
     `cap combiner reduced=no`. Then write `verdict.txt` with the single line `shuffle_reduced=yes`,
     written only when `assert-evidence` confirms the invariant held.
  4. Finish the job by reducing the combiner's output across keys into `counts.txt`, to prove the answer
     is unchanged -- `the` must still total 60.

  You never assert the exact byte counts, which depend on word lengths; you assert that the combiner
  moved fewer bytes, which holds on any corpus because pre-aggregation cannot produce more records than
  the raw map output.
folder: /home/learner/lab/mapreduce/shuffle
setup: |
  mkdir -p /home/learner/lab/mapreduce/shuffle
  rm -f /home/learner/lab/mapreduce/shuffle/*.txt
  : > /tmp/evidence.jsonl
  for i in $(seq 1 20); do echo "the cat the dog the bird"; done > /home/learner/lab/mapreduce/shuffle/input.txt
hints:
  - "Capture a shell variable from the measurement: nocombiner=$(python3 map.py < input.txt | wc -c | tr -dc 0-9), then cap shuffle phase=nocombiner bytes=$nocombiner."
  - "The combiner is the same code as a reducer but run on the map output before the shuffle: a defaultdict(int) summing by key, then print one line per key."
  - "Compare the two with awk: `awk \"BEGIN{exit !($combiner < $nocombiner)}\"` exits zero when the combiner moved fewer bytes; use that to decide which cap line to write."
  - "Gate the verdict file on the evidence: `: > verdict.txt; assert-evidence combiner --where reduced=yes && echo shuffle_reduced=yes >> verdict.txt`."
checks:
  - name: "The no-combiner shuffle size was captured"
    run: assert-evidence shuffle --where phase=nocombiner && echo INVARIANT_HELD
    expect: "INVARIANT_HELD"
  - name: "The combiner moved fewer bytes than the raw map output"
    run: assert-evidence combiner --where reduced=yes && echo INVARIANT_HELD
    expect: "INVARIANT_HELD"
  - name: "The verdict file records the invariant"
    run: cd /home/learner/lab/mapreduce/shuffle && test -s verdict.txt && cat verdict.txt
    expect: "shuffle_reduced=yes"
  - name: "The combined answer is still correct: the totals 60"
    run: cd /home/learner/lab/mapreduce/shuffle && awk '$1=="the"{print $2}' counts.txt
    expect: "60"
solution: |
  cd /home/learner/lab/mapreduce/shuffle
  cat > map.py <<'PY'
  import sys
  for line in sys.stdin:
      for word in line.split():
          print(f"{word}\t1")
  PY
  cat > combine.py <<'PY'
  import sys
  from collections import defaultdict
  counts = defaultdict(int)
  for line in sys.stdin:
      word, value = line.rstrip("\n").split("\t")
      counts[word] += int(value)
  for word, total in counts.items():
      print(f"{word}\t{total}")
  PY
  nocombiner=$(python3 map.py < input.txt | wc -c | tr -dc 0-9)
  cap shuffle phase=nocombiner bytes=$nocombiner
  combiner=$(python3 map.py < input.txt | python3 combine.py | wc -c | tr -dc 0-9)
  cap shuffle phase=combiner bytes=$combiner
  if awk "BEGIN{exit !($combiner < $nocombiner)}"; then cap combiner reduced=yes; else cap combiner reduced=no; fi
  : > verdict.txt
  assert-evidence combiner --where reduced=yes && echo shuffle_reduced=yes >> verdict.txt
  python3 map.py < input.txt | python3 combine.py | sort | python3 combine.py > counts.txt
```

```command
id: sh-combiner-safe
question: "A combiner is only safe when the reduce operation has a certain pair of algebraic properties, so partial results can be combined in any grouping. Name those two properties (two words joined by `and`, as in `X and Y`)."
accept:
  - "commutative and associative"
  - "associative and commutative"
placeholder: "X and Y"
explain: "A combiner folds some of a key's values early, on the map side, and the reducer folds the rest later; for the final answer to match the un-combined one, it must not matter how the values were grouped into partial folds. That is exactly commutativity (order does not matter) and associativity (grouping does not matter). Sum, count, min and max have both. Average does not, which is why you carry (sum, count) through the combiner and divide only at the end -- averaging the averages would be fast and wrong."
```

## What to carry away

The shuffle is the move that defines a batch job's cost: an all-to-all transfer that carries each key's
pairs from every mapper to the reducer that owns it, across the network, through local disk on both
sides, behind a barrier the reduce stage waits on. That is why batch jobs are shuffle-bound and why the
sharpest lever you have is cutting what crosses it -- which you did with a combiner, folding each common
key on the map side so thirty pairs became one, and you proved on captured evidence that it moved fewer
bytes while leaving the answer at exactly 60. The combiner is the first of a family of shuffle-avoiding
tricks. The next module takes up the biggest one: joins, where the whole game is deciding whether the
two sides meet at a shuffle or whether you can broadcast one of them and skip the move entirely.
