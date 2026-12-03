---
id: the-dataflow-model
title: "The dataflow model"
summary: "A real job is rarely one map and one reduce; it is a chain of them, and MapReduce pays a brutal tax to chain -- it writes the full intermediate result to the replicated distributed filesystem after every job and reads it back for the next. Dataflow engines like Spark, Tez and Flink keep the same operators but drop the rule that every step is a separate materialized job. A job becomes a directed graph of operators that the engine schedules as a whole, pipelining narrow steps in memory and shuffling only where the data demands it. This lesson expresses the same word-count-then-top-words job both ways, so you feel the MapReduce intermediate hit disk and watch the dataflow version stream through operators in one pass."
minutes: 32
objectives:
  - "Explain why chaining MapReduce jobs materializes and replicates the full intermediate between every step"
  - "Describe a dataflow job as a DAG of operators scheduled as one unit, not a sequence of separate jobs"
  - "Name what dataflow engines keep from MapReduce and what they drop"
  - "Identify which operators are narrow (pipelineable) and which force a shuffle"
  - "Express one multi-step job as an operator pipeline and compare it with the MapReduce chain"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Batch Processing: Beyond MapReduce (Chapter 11)"
    url: https://dataintensive.net/
  - title: "Resilient Distributed Datasets: A Fault-Tolerant Abstraction for In-Memory Cluster Computing (Zaharia et al., 2012)"
    url: https://www.usenix.org/conference/nsdi12/technical-sessions/presentation/zaharia
resources:
  - title: "Apache Spark -- RDD Programming Guide"
    url: https://spark.apache.org/docs/latest/rdd-programming-guide.html
    kind: reference
    note: "The operator vocabulary -- map, filter, reduceByKey, join, sortBy -- that a dataflow job is built from."
---

MapReduce gives you exactly one map and one reduce per job. Almost no real computation fits in one map
and one reduce. Count the words, then keep only the words that appeared at least twice, then sort those
by frequency and take the top ten: that is three steps, and in MapReduce it is more than one job,
because each job has room for only one shuffle. So you run a word-count job, then a second job that
reads its output and filters and sorts. The jobs are glued together by hand, and the glue is the
problem.

Here is the tax, stated plainly. When one MapReduce job finishes, it writes its entire output to the
distributed filesystem -- HDFS or the like -- and because that filesystem replicates everything for
durability, the intermediate result is written three times, to three machines, across the network. The
next job then reads all of it back. So between step one and step two of a job that is conceptually one
pipeline, the full intermediate dataset is serialized, pushed over the network to three nodes, landed
on spinning disk, and pulled back. For a chain of five steps you pay that four times, on data that no
human will ever look at and that exists only to feed the next step. The intermediate state is treated
with exactly the same ceremony as the final answer, and that ceremony is most of why multi-stage
MapReduce jobs were slow.

```mermaid
flowchart LR
  A[input] --> J1[MapReduce job 1: count]
  J1 --> D1[(HDFS: full intermediate, replicated x3)]
  D1 --> J2[MapReduce job 2: filter and sort]
  J2 --> D2[(HDFS: final output)]
```

## The dataflow idea: one graph, not a pile of jobs

Dataflow engines -- Spark, Tez, Flink -- keep almost everything about MapReduce and change one thing.
They keep the operators: map, filter, group-by-key, reduce, join, sort are all still there, and they
keep the shuffle, because gathering by key is still the only way to bring a key's records together.
They keep the idea that your code is made of coarse-grained, deterministic transformations so that any
piece can be recomputed after a failure. What they drop is the rule that every step must be its own
job whose output is a materialized, replicated file.

Instead, you describe the whole computation as a **directed acyclic graph of operators**, and you hand
the entire graph to the engine at once. The engine now sees the whole job, so it can be clever about
it. Where one operator's output feeds straight into the next without needing to regroup by key -- a map
feeding a filter, say -- it does not write anything to a replicated filesystem; it passes records from
one operator to the next in memory, often fusing them so a record is tokenized and tagged and filtered
in a single pass over the data. It only materializes and shuffles where the graph genuinely needs to
regroup by key. The intermediate state that MapReduce wrote three times to disk, dataflow often never
writes at all.

```mermaid
flowchart LR
  S[source: lines] --> T["flatMap: tokenize (narrow)"]
  T --> M["map: word to pair (narrow)"]
  M --> RK{{"reduceByKey: SHUFFLE"}}
  RK --> F["filter: count >= 2 (narrow)"]
  F --> SB["sortBy: count desc (shuffle)"]
  SB --> O[output: top words]
```

The double-outlined operator is the only full shuffle the counting needs; the `source`, `flatMap`,
`map` and `filter` operators are **narrow** -- each output record depends on one input record, so they
pipeline with no data movement and the engine fuses them into one stage. In MapReduce that same job was
two jobs and a replicated trip through HDFS in the middle. Same operators, same shuffle where it is
truly required, but the engine schedules the graph as a unit and skips the ceremony between narrow
steps.

## What is kept and what is dropped

It is worth being precise, because dataflow is often mis-sold as "MapReduce but in memory", which
misses the point.

- **Kept:** the operator model and the shuffle; coarse-grained deterministic transformations;
  recovery by recomputation. A dataflow engine recovers a lost partition by replaying the operators
  that built it from their inputs -- the lineage -- which is the same bet MapReduce made, that pure
  functions can be re-run.
- **Dropped:** the one-shuffle-per-job limit; the rule that every stage materializes to replicated
  storage. A dataflow job can have many shuffles and many narrow stages between them, and it chooses
  where to keep data in memory rather than writing it durably.
- **Added:** whole-graph scheduling and optimization. Because the engine sees the entire DAG before it
  runs anything, it can fuse narrow operators, pick join strategies, reorder where it is safe, and place
  computation near data.

The trade is not free. MapReduce's habit of writing every intermediate to durable, replicated storage
meant that after a failure it had the intermediate sitting right there to restart from. A dataflow
engine that kept the intermediate only in memory has to recompute it from the lineage after a crash,
which can mean redoing a lot of work if the chain was long -- which is why these engines also let you
*choose* to checkpoint expensive intermediates to durable storage, buying back MapReduce's recovery
property exactly where it is worth the cost. Dataflow does not abolish materialization; it makes it a
decision instead of a law.

## The same job, both ways

Build the two-step job and feel the difference. First the MapReduce way: two jobs, a real intermediate
file on disk between them. Reuse the word-count mapper and reducer from the last lesson as job one, and
land its output in a file that job two must read back:

```console runnable
$ mkdir -p ~/lab/mapreduce/df && cd ~/lab/mapreduce/df
$ cat > input.txt <<'TXT'
the quick brown fox
the lazy dog
the fox jumps over the dog
TXT
$ cat > map.py <<'PY'
import sys
for line in sys.stdin:
    for word in line.split():
        print(f"{word}\t1")
PY
$ cat > reduce.py <<'PY'
import sys
current, total = None, 0
def flush():
    if current is not None:
        print(f"{current}\t{total}")
for line in sys.stdin:
    key, value = line.rstrip("\n").split("\t")
    if key != current:
        flush(); current, total = key, 0
    total += int(value)
flush()
PY
$ python3 map.py < input.txt | sort | python3 reduce.py > job1_out.txt
$ cat job1_out.txt
brown	1
dog	2
fox	2
jumps	1
lazy	1
over	1
quick	1
the	4
```

That `job1_out.txt` is the whole point: in a real cluster it is written three times across the network
before job two is allowed to begin. Job two reads it back and does the filter-and-sort:

```console runnable
$ cd ~/lab/mapreduce/df
$ awk -F'\t' '$2 >= 2' job1_out.txt | sort -k2,2nr
the	4
dog	2
fox	2
```

Now the dataflow way: one process, the operators composed as Python generators so records stream from
one to the next and nothing lands on disk between them. Each operator is a function from an iterator to
an iterator; chaining them builds the DAG, and the final `for` loop is the one pass that pulls records
all the way through:

```console runnable
$ cd ~/lab/mapreduce/df
$ cat > pipeline.py <<'PY'
import sys
from collections import defaultdict

def source(f):                      # read lines
    for line in f:
        yield line
def flat_map_tokens(lines):         # narrow: line -> words
    for line in lines:
        for w in line.split():
            yield w
def map_to_pair(words):             # narrow: word -> (word, 1)
    for w in words:
        yield (w, 1)
def reduce_by_key(pairs):           # SHUFFLE: group and sum
    counts = defaultdict(int)
    for k, v in pairs:
        counts[k] += v
    for k, v in counts.items():
        yield (k, v)
def filter_min(pairs, n):           # narrow: keep count >= n
    for k, v in pairs:
        if v >= n:
            yield (k, v)
def sort_desc(pairs):               # shuffle: by count, descending
    yield from sorted(pairs, key=lambda kv: -kv[1])

dag = sort_desc(filter_min(reduce_by_key(map_to_pair(flat_map_tokens(source(sys.stdin)))), 2))
for k, v in dag:
    print(f"{k} {v}")
PY
$ python3 pipeline.py < input.txt
the 4
fox 2
dog 2
```

Same answer as the two MapReduce jobs, from one process with no `job1_out.txt`. The narrow operators --
`flat_map_tokens`, `map_to_pair`, `filter_min` -- never buffer the whole dataset; they hand one record
at a time to the next operator, which is the pipelining a real engine does across machines in memory.
Only `reduce_by_key` has to see pairs for a key together, so it is the one operator that would be a
shuffle on a cluster, and `sort_desc` the one global ordering at the end. The shape of the computation
is identical to the MapReduce version; what changed is that the engine was handed the whole graph and
got to skip the replicated round trip in the middle.

## Reading the comparison

The two versions compute the same thing, so the difference is entirely in the plumbing. MapReduce drew
a hard line after the count and made the intermediate a first-class, durable, replicated artifact,
which bought easy restart at the cost of a network-and-disk round trip on data nobody wanted to keep.
Dataflow erased that line, let the narrow steps pipeline in memory, and shuffled only at the one
operator that regroups by key. For a three-line toy the cost is invisible; for a five-stage job over a
terabyte, erasing four replicated round trips through HDFS is the difference between minutes and hours.
That is the whole reason Spark displaced raw MapReduce for iterative and multi-stage work, and it is why
the next lesson zooms in on the one thing both models still have to pay for: the shuffle itself.

```quiz
id: df-tax
question: "What does a chain of MapReduce jobs pay between each step that a dataflow engine can avoid?"
options:
  - text: "It writes the full intermediate result to the replicated distributed filesystem and reads it all back for the next job, so the data is serialized, sent across the network to several nodes, and landed on disk between every step"
    correct: true
  - text: "It re-runs the map function twice per step to guard against corruption"
    correct: false
  - text: "It recompiles the job's code between steps, which dataflow caches"
    correct: false
  - text: "It sorts the data an extra time that dataflow skips entirely"
    correct: false
explain: "Each MapReduce job has room for one shuffle, so a multi-step job is several jobs glued together, and the glue is a materialized intermediate: job one writes its whole output to the distributed filesystem, which replicates it for durability, and job two reads it all back. That round trip -- serialize, send to three nodes, write to disk, read back -- happens between every pair of steps, on data that exists only to feed the next step. A dataflow engine pipelines narrow steps in memory and only materializes where it chooses to, so it avoids the round trips the graph does not require."
```

```quiz
id: df-dag
question: "What is the essential structural difference between a MapReduce job and a dataflow job?"
options:
  - text: "A dataflow job is one directed acyclic graph of operators handed to the engine as a unit, which can contain many shuffles and many narrow stages; a MapReduce job is a single map-shuffle-reduce, and multi-step work is several such jobs"
    correct: true
  - text: "A dataflow job has no shuffle, while a MapReduce job is built around one"
    correct: false
  - text: "A dataflow job runs only in memory and never touches disk, while MapReduce never uses memory"
    correct: false
  - text: "A dataflow job uses different operators entirely; map and reduce do not exist in it"
    correct: false
explain: "Both models use the same operators and both shuffle to regroup by key. The structural change is that a dataflow job is the whole computation expressed as one operator DAG given to the engine at once, so it can span many shuffles and many narrow stages and be scheduled and optimized as a unit. MapReduce caps a job at a single shuffle, so a multi-step computation becomes a sequence of separate jobs with materialized intermediates between them. Dataflow did not throw out map and reduce; it threw out the one-shuffle-per-job boundary."
```

```quiz
id: df-narrow
question: "In the DAG source -> flatMap -> map -> reduceByKey -> filter -> sortBy, which operators are narrow (pipelineable with no data movement) and which force a shuffle?"
options:
  - text: "source, flatMap, map and filter are narrow and pipeline in memory; reduceByKey forces a shuffle because it must gather all records for a key, and sortBy needs a global ordering"
    correct: true
  - text: "Every operator forces a shuffle, since each one transforms records"
    correct: false
  - text: "Only map and filter are narrow; flatMap forces a shuffle because it changes the record count"
    correct: false
  - text: "Nothing shuffles, because the whole graph runs in one process"
    correct: false
explain: "A narrow operator produces each output record from a single input record, so it needs no data from other partitions and the engine can fuse it with its neighbours into one in-memory pass -- that covers source, flatMap, map and filter (changing the record count, as flatMap does, does not require a shuffle; it is still one-record-in). reduceByKey must bring every record for a given key together, which is the shuffle, and a global sortBy needs a total ordering across partitions, which also moves data. The art of writing fast dataflow jobs is minimizing what crosses those shuffle boundaries."
```

```quiz
id: df-recovery
question: "If a dataflow engine keeps an intermediate only in memory, what has it given up compared to MapReduce, and how does it buy it back?"
options:
  - text: "It gave up having the intermediate sitting in durable storage to restart from, so after a crash it must recompute the lost partition from its lineage; it buys the property back by choosing to checkpoint expensive intermediates to durable storage"
    correct: true
  - text: "It gave up determinism, so its results can differ between runs; there is no way to recover it"
    correct: false
  - text: "Nothing -- in-memory intermediates are automatically replicated, so recovery is identical"
    correct: false
  - text: "It gave up the ability to use the shuffle, so joins no longer work"
    correct: false
explain: "MapReduce wrote every intermediate to replicated storage, which was expensive but meant a failed job could restart from the materialized intermediate. A dataflow engine that holds the intermediate in memory recovers a lost partition instead by replaying the operators that built it from their inputs -- the lineage -- which works because the operators are deterministic, but can mean redoing a long chain of work. So these engines let you checkpoint chosen intermediates to durable storage, restoring MapReduce's cheap-restart property exactly where the recomputation would be too costly. Materialization becomes a decision rather than a law."
```

## Practice

```task
id: df-operator-pipeline
title: "Express the job as a dataflow pipeline"
goal: |
  Work in `/home/learner/lab/mapreduce/dataflow`. The setup has written `input.txt`. Build the job
  "count the words, keep the ones that appear at least twice, and list them from most frequent to least"
  as a single streaming operator pipeline -- one process, no intermediate file on disk -- and write the
  result to `top.txt`, one `word count` per line (space separated), ordered by count descending.

  Build it from narrow operators that pass records one at a time (tokenize, map to a pair, filter) and
  the one operator that must regroup by key (sum the counts). The whole thing runs as one pass; there
  must be no job-one output file written between the counting and the filtering.

  With this corpus the words appearing at least twice are `the` (4) and `dog` and `fox` (2 each), so the
  first line of `top.txt` is `the 4`.
folder: /home/learner/lab/mapreduce/dataflow
setup: |
  mkdir -p /home/learner/lab/mapreduce/dataflow
  rm -f /home/learner/lab/mapreduce/dataflow/*.txt
  cat > /home/learner/lab/mapreduce/dataflow/input.txt <<'TXT'
  the quick brown fox
  the lazy dog
  the fox jumps over the dog
  TXT
hints:
  - "Each operator is a generator: it takes an iterator and yields transformed records, so chaining them builds the DAG and one final loop pulls everything through in a single pass."
  - "Summing by key is the only operator that must see a key's records together; a defaultdict(int) over the stream does it, then yield each (key, total)."
  - "Sort the surviving pairs with key=lambda kv: -kv[1] to get descending counts, and print each as `word count` with a space."
checks:
  - name: "The most frequent qualifying word is first"
    run: cd /home/learner/lab/mapreduce/dataflow && test -s top.txt && head -1 top.txt
    expect: "the 4"
  - name: "Only words with count >= 2 survive, three of them"
    run: cd /home/learner/lab/mapreduce/dataflow && wc -l < top.txt
    expect: "3"
  - name: "Every surviving count is at least two"
    run: cd /home/learner/lab/mapreduce/dataflow && awk '$2<2{bad=1} END{print (bad?"NO":"YES")}' top.txt
    expect: "YES"
  - name: "The counts are in descending order"
    run: cd /home/learner/lab/mapreduce/dataflow && awk 'NR>1 && $2>prev{bad=1} {prev=$2} END{print (bad?"NO":"YES")}' top.txt
    expect: "YES"
solution: |
  cd /home/learner/lab/mapreduce/dataflow
  cat > pipeline.py <<'PY'
  import sys
  from collections import defaultdict
  def source(f):
      for line in f:
          yield line
  def flat_map_tokens(lines):
      for line in lines:
          for w in line.split():
              yield w
  def map_to_pair(words):
      for w in words:
          yield (w, 1)
  def reduce_by_key(pairs):
      counts = defaultdict(int)
      for k, v in pairs:
          counts[k] += v
      for k, v in counts.items():
          yield (k, v)
  def filter_min(pairs, n):
      for k, v in pairs:
          if v >= n:
              yield (k, v)
  def sort_desc(pairs):
      yield from sorted(pairs, key=lambda kv: -kv[1])
  dag = sort_desc(filter_min(reduce_by_key(map_to_pair(flat_map_tokens(source(sys.stdin)))), 2))
  for k, v in dag:
      print(f"{k} {v}")
  PY
  python3 pipeline.py < input.txt > top.txt
```

```command
id: df-which-shuffles
question: "In the operator pipeline source -> flatMap -> map -> reduceByKey -> filter -> sortBy, name the first operator that forces a shuffle (the first one that cannot be a narrow one-record-in, one-record-out step). Write just the operator name."
accept:
  - "reduceByKey"
  - "reducebykey"
  - "reduce_by_key"
placeholder: "operator name"
explain: "flatMap and map produce each output from a single input record, so they are narrow and pipeline with no data movement. reduceByKey is the first operator that must bring together every record sharing a key, which cannot be done one-record-at-a-time within a partition -- it needs the matching records from every partition, which is the shuffle. sortBy later also moves data for a global ordering, but reduceByKey is the first shuffle boundary in the graph, and it is where the real cost of this job lives."
```

## What to carry away

Dataflow keeps MapReduce's operators and its shuffle and its bet on deterministic recomputation, and
drops the rule that every step is a separate job whose output is a replicated file. You built the same
count-filter-sort job as a two-job MapReduce chain with a real intermediate on disk and as a one-pass
operator pipeline with none, and the only difference between them was the ceremony in the middle.
Narrow operators pipeline for free; the shuffle is the boundary that costs. The next lesson opens up
that boundary and measures it, because whether you are running MapReduce or a modern dataflow engine,
the shuffle is the part of the job that moves the data, and the part that decides how long you wait.
