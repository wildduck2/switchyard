---
id: the-mapreduce-model
title: "The MapReduce model"
summary: "MapReduce is a programming model with exactly two functions you write and a framework that does everything else. You supply a map that turns each input record into key-value pairs, and a reduce that folds all the values for one key into an answer; between them the framework groups every pair by key, which is the whole trick and the whole cost. This lesson builds word count as three honest Unix processes -- map, sort, reduce -- so the stages are not a diagram but real programs piping into each other, and it shows that the sort in the middle is the shuffle. You read the record counts at each stage and see why map and reduce must be pure."
minutes: 30
objectives:
  - "State the MapReduce contract: the shape of map and reduce and what the framework does between them"
  - "Build word count as three separate processes and identify which one is the shuffle"
  - "Read the number of records flowing out of each stage and explain why the sort groups keys"
  - "Explain why map and reduce must be free of side effects, and how that buys fault tolerance"
  - "Name the stages a single MapReduce job runs: input splits, map tasks, shuffle, reduce tasks, output"
sources:
  - title: "MapReduce: Simplified Data Processing on Large Clusters (Dean and Ghemawat, 2004)"
    url: https://research.google.com/archive/mapreduce.html
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Batch Processing (Chapter 11)"
    url: https://dataintensive.net/
resources:
  - title: "Hadoop MapReduce Tutorial"
    url: https://hadoop.apache.org/docs/stable/hadoop-mapreduce-client/hadoop-mapreduce-client-core/MapReduceTutorial.html
    kind: reference
    note: "The production framework that made the model famous, with the same map, shuffle and reduce stages."
---

MapReduce is a deal. You write two functions and the framework promises to run them across a thousand
machines, restart the ones that die, and hand you a sorted answer, and in exchange you agree to express
your whole computation in a shape so rigid it looks at first like it cannot do anything useful. The
shape is two functions:

- **map** takes one input record and emits zero or more key-value pairs.
- **reduce** takes one key and the list of all values that were emitted for it, and emits the answer
  for that key.

That is the entire model the programmer sees. Everything that makes MapReduce a distributed system
lives in the gap between those two functions, where the framework takes every pair your mappers
produced, anywhere in the cluster, and gathers the pairs for each key onto one machine so that reduce
can see them together. Gathering by key is the one hard thing, it is called the **shuffle**, and the
rest of this module is mostly about it.

The reason the model is worth the straitjacket is that those two functions are the only code that
knows anything about your problem. The framework knows nothing about word counting or log analysis; it
knows how to split a file, run a function on each piece, move key-value pairs around, and sort. Because
your code is just a pure function of its input, the framework is free to run it twice, run it on three
machines at once and keep the first answer, or run it on a different machine after the first one caught
fire -- and get the same result every time. That freedom is where fault tolerance comes from, and it is
why the contract forbids your functions from reaching outside their arguments.

## The shape of one job

A single MapReduce job runs in stages, and they always go in the same order. The input is split into
fixed-size pieces; one **map task** runs your map function over each split, in parallel, ideally on the
machine that already holds that split so the data does not move. Each map task writes its output pairs
to its own local disk, partitioned by key. Then the **shuffle**: every **reduce task** pulls, from
every map task, the partition of pairs that belongs to it, and merge-sorts them so that all the values
for one key arrive together and in order. Finally your reduce function runs once per key, and its
output is written to the distributed filesystem.

```mermaid
flowchart LR
  I1[split 1] --> M1[map task 1]
  I2[split 2] --> M2[map task 2]
  I3[split 3] --> M3[map task 3]
  M1 --> SH[shuffle: group every pair by key]
  M2 --> SH
  M3 --> SH
  SH --> R1[reduce task A keys a to m]
  SH --> R2[reduce task B keys n to z]
  R1 --> O[output files]
  R2 --> O
```

Notice where the parallelism is free and where it is not. The map tasks never talk to each other; each
chews through its own split with no coordination, so adding machines adds throughput with no catch. The
reduce tasks are independent of each other too. The one place the whole cluster has to cooperate is the
arrow in the middle, where pairs produced everywhere have to find their way to the right reduce task.
That arrow crosses the network for potentially every record in the dataset, and it is a barrier: a
reduce task cannot start folding a key until it has pulled that key's pairs from every mapper. Hold on
to that; it is the next two lessons.

## Word count as three real processes

The canonical MapReduce job is counting how often each word appears in a pile of text, and Unix lets us
build it out of three genuinely separate programs so the stages stop being abstract. The insight,
which is as old as Unix and which the DDIA batch chapter leans on hard, is that a shell pipeline

```
map | sort | reduce
```

is MapReduce in miniature: the `sort` in the middle is the shuffle. It takes the unordered pairs the
mapper threw out and brings every occurrence of the same key next to its siblings, which is exactly the
service the distributed shuffle provides, done on one machine by one of the most optimized programs
ever written.

Set up a tiny corpus:

```console runnable
$ mkdir -p ~/lab/mapreduce/wc && cd ~/lab/mapreduce/wc
$ cat > input.txt <<'TXT'
the quick brown fox
the lazy dog
the fox jumps
TXT
$ cat input.txt
the quick brown fox
the lazy dog
the fox jumps
```

The mapper reads records (here, lines) and for every word emits the pair `(word, 1)`. It does not
count anything -- it cannot, because the other occurrences of a word may be in other splits handled by
other mappers. All it knows is "I saw this word once", and it says so:

```console runnable
$ cd ~/lab/mapreduce/wc
$ cat > map.py <<'PY'
import sys
for line in sys.stdin:
    for word in line.split():
        print(f"{word}\t1")
PY
$ python3 map.py < input.txt
the	1
quick	1
brown	1
fox	1
the	1
lazy	1
dog	1
the	1
fox	1
jumps	1
```

That is ten lines of output for ten word tokens, in the order the words appeared, with `the` scattered
across the stream. The mapper has deliberately made the data bigger and dumber: it turned a compact
sentence into one record per token. This is normal. Map is about reshaping into key-value pairs, not
about being clever.

Now the shuffle. Pipe the pairs through `sort`, and every `the` lands next to every other `the`:

```console runnable
$ cd ~/lab/mapreduce/wc
$ python3 map.py < input.txt | sort
brown	1
dog	1
fox	1
fox	1
jumps	1
lazy	1
quick	1
the	1
the	1
the	1
```

The stream is the same ten records, but now grouped by key. Nothing has been counted yet; the sort has
only arranged the data so that counting becomes a local, one-pass job. That rearrangement is the entire
contribution of the shuffle, and on a cluster it is the part that moves data across the network.

The reducer reads the sorted stream and folds each run of identical keys into one total. Because the
input is sorted, it never has to hold more than one key's running count in memory -- when the key
changes, the previous key is finished and can be emitted:

```console runnable
$ cd ~/lab/mapreduce/wc
$ cat > reduce.py <<'PY'
import sys
current, total = None, 0
def flush():
    if current is not None:
        print(f"{current}\t{total}")
for line in sys.stdin:
    key, value = line.rstrip("\n").split("\t")
    if key != current:
        flush()
        current, total = key, 0
    total += int(value)
flush()
PY
$ python3 map.py < input.txt | sort | python3 reduce.py
brown	1
dog	1
fox	2
jumps	1
lazy	1
quick	1
the	3
```

There is the answer: `the` three times, `fox` twice, the rest once each, emitted in key order because
that is the order the shuffle delivered. Three programs, two of them yours, one of them the framework's
job standing in for the shuffle, and the data flowing one way through all three.

## Why the functions may not cheat

Look again at what `reduce.py` is allowed to touch: its standard input and nothing else. It opens no
files, reads no clock, calls no other service, keeps no counter that survives the process. That is not
tidiness, it is the price of the deal. The framework reserves the right to run your reduce for a given
key on whatever machine is free, to run it a second time if the first machine goes quiet, and to throw
away a half-finished attempt and start over. If reduce had incremented a row in a database, a retried
attempt would increment it twice and the answer would depend on how many times the framework happened
to run it -- which is not an answer at all.

```mermaid
stateDiagram-v2
  [*] --> Running: framework assigns task
  Running --> Done: emits output, deterministic
  Running --> Lost: machine dies or goes silent
  Lost --> Rerun: framework reassigns the same input
  Rerun --> Done: same input, same output
  Done --> [*]
```

Because the functions are pure, that retry loop is safe and invisible: the same split always produces
the same pairs, the same key always folds to the same total, so a task can be re-run any number of
times and the job's output does not change. This is the quiet reason MapReduce could run across
thousands of cheap machines that failed constantly. The fault tolerance is not bolted on; it falls out
of the model the moment you refuse to let map and reduce have side effects. Break that rule -- write to
an external system from inside reduce -- and you have not just a style problem, you have a job whose
answer changes when a machine dies.

## Reading the stages

The thing worth internalizing is how the record count changes as data flows through. Map took three
lines of text and produced ten pairs: it *expanded* the data, because it emits one pair per token.
Sort produced the same ten pairs, reordered: the shuffle never changes how many records there are, only
where they are. Reduce took the ten pairs and produced seven: one line per distinct key, because that
is what folding by key does. Expand, regroup, collapse. Every MapReduce job has that silhouette, and
when you are reasoning about whether a job will be slow, the question is always how much data survives
the map into the shuffle, because that is what crosses the wire.

```quiz
id: mr-contract
question: "In the MapReduce model, what does the framework do that the programmer does not write?"
options:
  - text: "It groups every key-value pair produced by the mappers so that all values for one key reach the same reduce call -- the shuffle -- and it schedules, parallelizes and retries the tasks"
    correct: true
  - text: "It decides what key each record should have, so the mapper only has to read the input"
    correct: false
  - text: "It folds the values for each key into a total, which is why reduce is optional"
    correct: false
  - text: "It writes the business logic; map and reduce are just configuration"
    correct: false
explain: "The programmer writes exactly two functions: map, which turns a record into key-value pairs, and reduce, which folds the values for one key. Everything between and around them belongs to the framework -- splitting the input, running map tasks in parallel, the shuffle that gathers each key's pairs onto one reducer, sorting them, and re-running any task that fails. The mapper chooses the keys and the reducer does the folding; the framework's unique job is the shuffle and the orchestration around it."
```

```quiz
id: mr-sort-is-shuffle
question: "In the pipeline `map.py | sort | reduce.py`, what role does `sort` play relative to a real MapReduce job?"
options:
  - text: "It is the shuffle: it brings every occurrence of the same key next to its siblings so the reducer can fold each key in one local pass"
    correct: true
  - text: "It is the reduce step, since sorting is what produces the final answer"
    correct: false
  - text: "It is an optimization that can be removed without changing the result"
    correct: false
  - text: "It is the map step, because it transforms every record"
    correct: false
explain: "The reducer folds a run of identical keys and relies on them arriving adjacent; `sort` is what makes them adjacent, which is precisely what the distributed shuffle does by gathering each key's pairs onto one reduce task and merge-sorting them. Remove the sort and the reducer sees `the 1` three times scattered among other keys and cannot total them in one pass. The sort is not cosmetic -- it is the step that moves and regroups the data, and on a cluster it is the one that crosses the network."
```

```quiz
id: mr-pure
question: "Why must map and reduce avoid side effects such as writing to a database or reading a clock?"
options:
  - text: "The framework may run a task more than once -- as a retry after a failure or a duplicate of a straggler -- so only a pure function of the input gives the same answer no matter how many times it runs"
    correct: true
  - text: "Side effects make the code slower, and MapReduce is designed for speed above all"
    correct: false
  - text: "The framework forbids system calls for security reasons"
    correct: false
  - text: "Databases cannot be reached from inside a cluster"
    correct: false
explain: "Fault tolerance in MapReduce comes from being able to re-run any task on any machine and get the same result. If reduce incremented an external counter, a retried or duplicated attempt would increment it twice and the output would depend on the framework's scheduling, not on the data. Purity -- output is a function of input and nothing else -- is what lets the framework retry freely, which is what lets it survive thousands of machines failing. It falls out of the model rather than being added to it."
```

```quiz
id: mr-record-counts
question: "Word count maps three lines into ten pairs, the sort passes ten pairs through, and reduce emits seven lines. What do those three counts tell you about the stages?"
options:
  - text: "Map expands (one pair per token), the shuffle preserves the count while regrouping, and reduce collapses to one record per distinct key"
    correct: true
  - text: "Map and reduce both shrink the data, and the shuffle is where it grows"
    correct: false
  - text: "The counts should all be equal; seven is a bug in the reducer"
    correct: false
  - text: "Reduce always produces more records than map, because it adds the totals"
    correct: false
explain: "Map emits one `(word, 1)` per token, so three short lines become ten pairs -- map typically expands. The sort reorders those ten pairs but never changes how many there are; the shuffle moves and regroups data, it does not create or destroy records. Reduce folds each run of identical keys into a single total, so ten pairs over seven distinct words become seven output lines. Expand, regroup, collapse is the shape of nearly every MapReduce job, and how much survives the map into the shuffle is what decides the cost."
```

## Practice

```task
id: mr-build-word-count
title: "Build word count as map, shuffle, reduce"
goal: |
  Work in `/home/learner/lab/mapreduce/count`. The setup has written `input.txt` with three lines of
  text. Build word count as three stages and capture two of them to files.

  1. Write a mapper that reads lines on standard input and prints one `word<TAB>1` pair per word token.
  2. Run `map | sort` and save the sorted pair stream to `shuffled.txt`. This is the shuffle: every
     occurrence of a word must end up adjacent to its siblings.
  3. Write a reducer that reads the sorted pairs and prints `word<TAB>count` once per distinct word, and
     save the final result to `counts.txt`.

  Do not count words in the mapper -- it can only see its own input and must emit one pair per token, so
  all the totalling happens in the reducer after the sort has grouped the keys.
folder: /home/learner/lab/mapreduce/count
setup: |
  mkdir -p /home/learner/lab/mapreduce/count
  rm -f /home/learner/lab/mapreduce/count/*.txt
  cat > /home/learner/lab/mapreduce/count/input.txt <<'TXT'
  the quick brown fox
  the lazy dog
  the fox jumps
  TXT
hints:
  - "A mapper is two nested loops: for each line on stdin, for each word in line.split(), print the word, a tab, and 1."
  - "The shuffle is just `python3 map.py < input.txt | sort > shuffled.txt`; plain `sort` groups identical keys because the key is the start of each line."
  - "A streaming reducer keeps a current key and a running total, flushes the total when the key changes, and flushes once more at the end so the last key is emitted."
checks:
  - name: "The shuffle produced one pair per token, ten in all"
    run: cd /home/learner/lab/mapreduce/count && test -s shuffled.txt && wc -l < shuffled.txt
    expect: "10"
  - name: "The shuffle really is sorted by key"
    run: cd /home/learner/lab/mapreduce/count && sort -c shuffled.txt && echo SORTED
    expect: "SORTED"
  - name: "the was counted three times"
    run: cd /home/learner/lab/mapreduce/count && awk '$1=="the"{print $2}' counts.txt
    expect: "3"
  - name: "fox was counted twice"
    run: cd /home/learner/lab/mapreduce/count && awk '$1=="fox"{print $2}' counts.txt
    expect: "2"
  - name: "there is one line per distinct word, seven in all"
    run: cd /home/learner/lab/mapreduce/count && wc -l < counts.txt
    expect: "7"
solution: |
  cd /home/learner/lab/mapreduce/count
  cat > map.py <<'PY'
  import sys
  for line in sys.stdin:
      for word in line.split():
          print(f"{word}\t1")
  PY
  cat > reduce.py <<'PY'
  import sys
  current, total = None, 0
  def flush():
      if current is not None:
          print(f"{current}\t{total}")
  for line in sys.stdin:
      key, value = line.rstrip("\n").split("\t")
      if key != current:
          flush()
          current, total = key, 0
      total += int(value)
  flush()
  PY
  python3 map.py < input.txt | sort > shuffled.txt
  python3 reduce.py < shuffled.txt > counts.txt
```

```command
id: mr-which-is-shuffle
question: "In the pipeline that builds word count, which single standard Unix command stands in for the MapReduce shuffle? Write just the command word."
accept:
  - "sort"
  - "sort"
placeholder: "the command word"
explain: "The shuffle's job is to bring every pair with the same key together so the reducer can fold each key in one pass. In the shell pipeline that is exactly what `sort` does: it takes the mapper's unordered pairs and groups every occurrence of a key adjacent to its siblings. On a real cluster the shuffle also moves those pairs across the network to the right reduce task, but the regroup-by-key service is the same one `sort` provides here."
```

## What to carry away

MapReduce is two pure functions and a framework that does the one genuinely distributed thing between
them: gather every pair by key. You wrote both functions and watched the framework's job stand in as a
Unix `sort`, and you saw the silhouette every job has -- map expands into pairs, the shuffle regroups
them without changing their number, reduce collapses them to one record per key. The rigidity of the
model is what buys the freedom to retry any task anywhere, which is what let it run on cheap machines
that failed by the thousand. The next lesson takes the same word count and asks what happens when one
map and one reduce is not enough -- when the job is really a chain of steps -- and why the answer to
that question is a different model.
