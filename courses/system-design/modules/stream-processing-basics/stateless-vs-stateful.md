---
id: stateless-vs-stateful
title: "Stateless vs stateful"
summary: "Every stream operator falls into one of two kinds, and the line between them decides almost everything about how the operator scales and how it fails. A stateless operator -- map, filter -- computes its output from the current record and nothing else, so it keeps no memory, parallelizes freely, and a restart costs nothing. A stateful operator -- a count, a running sum, a join -- computes its output from the current record plus everything it has accumulated, so it holds a keyed store that grows, must be partitioned by key, and is gone the instant the process dies unless it was written down. This lesson builds one of each in Python, shows you the state as a literal dictionary, then kills the stateful operator mid-stream to watch its answer go wrong -- and fixes it by checkpointing the state to disk so a restart resumes instead of forgetting."
minutes: 32
objectives:
  - "Define a stateless operator and a stateful operator by what their output depends on"
  - "Build a stateless map and a stateful per-key aggregation and point to where the state lives"
  - "Explain why stateful operators must be partitioned by key and why stateless ones need not be"
  - "Show a stateful operator losing its answer on restart because its state was only in memory"
  - "Checkpoint the state to durable storage so a restart resumes the aggregation instead of starting over"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Stream Processing (Chapter 11)"
    url: https://dataintensive.net/
  - title: "The Dataflow Model (Akidau et al., 2015)"
    url: https://www.vldb.org/pvldb/vol8/p1792-Akidau.pdf
resources:
  - title: "Apache Flink -- Stateful Stream Processing"
    url: https://nightlies.apache.org/flink/flink-docs-stable/docs/concepts/stateful-stream-processing/
    kind: reference
    note: "The production framework's description of keyed state, state backends and checkpoints, which is the engineered form of what this lesson builds by hand."
---

Point at any operator in a stream processing pipeline and ask it one question: to produce the output
for the record in front of you, do you need to remember anything about the records that came before?
The answer sorts every operator into two kinds, and almost everything that matters -- how it scales,
whether it can be moved between machines, what happens when it crashes -- follows from which kind it
is.

A **stateless** operator computes its output from the current record alone. `map` turns each record
into another record. `filter` keeps or drops each record on its own merits. A parse, a projection, a
multiply-by-two, a "is this field present" -- none of them remember anything, because the output for a
record is a function of that record and nothing else. Feed the same record in and you get the same
output out, regardless of what came before or whether anything came before at all.

A **stateful** operator computes its output from the current record *plus* something it has
accumulated from the records before it. A running count has to remember the count. A sum has to
remember the sum. A deduplicator has to remember the keys it has already seen. A stream-stream join
has to remember the records from one side that have not yet found a partner on the other. In every
case there is a value that lives between records, is read and updated as each record arrives, and
*is* the operator's memory. That value is the **state**, and the presence or absence of it is the
whole distinction.

```mermaid
flowchart LR
  subgraph Stateless
    SR[record] --> SF["f(record)"] --> SO[output]
  end
  subgraph Stateful
    TR[record] --> TF["f(record, state)"] --> TO[output]
    TS[(state)] --> TF
    TF --> TS
  end
```

## A stateless map remembers nothing

Build the simplest stateless operator: read integers, emit their squares. The output for each line
depends only on that line.

```console runnable
$ mkdir -p ~/lab/stream/state && cd ~/lab/stream/state
$ cat > map_square.py <<'PY'
import sys
for line in sys.stdin:
    line = line.strip()
    if line:
        print(int(line) ** 2, flush=True)
PY
$ printf '2\n3\n4\n' | python3 map_square.py
4
9
16
```

There is no variable in that program that survives from one line to the next. `line` is overwritten
each iteration; nothing accumulates. That is what makes a stateless operator so pleasant to run on a
cluster. You can split the input across ten machines any way you like -- round-robin, by hash, by
whim -- and each machine squares its share with no coordination, because no machine needs to know what
any other machine saw. If one of them dies halfway through, you re-run its share from the input and
get identical output, because the output was never anything but a function of the input. There is no
memory to lose, so there is nothing a restart can get wrong. Stateless operators are the easy half of
stream processing, and when you can express a step as a stateless map or filter, you almost always
should.

## A stateful aggregation keeps a keyed store

Now the other kind. Count how many records arrive for each key, where the input is lines of
`key value`. The count for a key is not a function of the current record -- it is a function of every
record for that key so far, which means the operator has to hold a running count and update it as each
record arrives.

```console runnable
$ cd ~/lab/stream/state
$ cat > agg_count.py <<'PY'
import sys
state = {}                      # key -> running count; this dict IS the state
for line in sys.stdin:
    parts = line.split()
    if not parts:
        continue
    key = parts[0]
    state[key] = state.get(key, 0) + 1
    print(f"{key} {state[key]}", flush=True)
print("STATE:", state, file=sys.stderr)
PY
$ printf 'a x\nb y\na z\na q\nb w\n' | python3 agg_count.py
a 1
b 1
a 2
a 3
b 2
STATE: {'a': 3, 'b': 2}
```

Look at `state`. It is an ordinary dictionary that lives for the whole run, read and written on every
record, holding one entry per key. That dictionary is the operator's memory made literal: `a -> 3`,
`b -> 2`. Everything true of stateful operators in a real engine is true of this dictionary, just
bigger and backed by something sturdier.

Two consequences follow immediately, and they are the reason stateful operators are the hard half.

The first is **partitioning by key**. The count for `a` is correct only if every record for `a` is
seen by the one operator instance that holds `a`'s entry. If you split this input across two machines
round-robin, each would see some of `a`'s records and neither would have the true count. So a stateful
operator cannot be parallelized freely the way a stateless one can -- the stream must first be
*partitioned by key* so that all records for a given key land on the same instance, which is the same
shuffle-by-key idea from MapReduce reappearing, and for the same reason: the thing that has to be
together is a key and all of its data.

```mermaid
flowchart TB
  IN[mixed stream: a, b, a, c, b, a] --> P{partition by key}
  P -->|a, a, a| I1["instance 1<br/>state: a to 3"]
  P -->|b, b| I2["instance 2<br/>state: b to 2"]
  P -->|c| I3["instance 3<br/>state: c to 1"]
```

The second consequence is the one that bites in production: **that dictionary is in memory, and memory
dies with the process.** A stateless map has nothing to lose when it crashes. A stateful aggregation
has its entire answer sitting in a dictionary that evaporates the moment the process exits, and that
turns a crash into a wrong answer rather than merely a pause.

## Killing it mid-stream

Make the loss concrete. Split the same five records into two halves and run the aggregator on each
half as a *separate process*, the way a crash-and-restart would -- the first process handles the first
half and exits, a new process handles the rest:

```console runnable
$ cd ~/lab/stream/state
$ printf 'a x\nb y\n'        | python3 agg_count.py 2>/dev/null   # first process, then it exits
a 1
b 1
$ printf 'a z\na q\nb w\n'   | python3 agg_count.py 2>/dev/null   # fresh process, memory empty
a 1
a 2
b 1
```

The second process counts `a` up from one, not from two, because its `state` dictionary started empty
-- the first process took the real counts to the grave. Run all five through one process and `a` ends
at three; run them through two processes and the second one reports `a` at two and `b` at one, both
wrong. Nothing was dropped and no record was mishandled. The answer is wrong purely because the state
lived only in a memory that did not survive the handover. On a stream that runs for months, "the
process restarted" is not an exotic event -- it is a deployment, an out-of-memory kill, a machine
reboot -- so a stateful operator whose state is only in memory is an operator that silently resets its
answer every time anything disturbs it.

## Checkpointing: write the state down

The fix is to stop keeping the state only in memory. After each update, write the dictionary to
durable storage -- a **checkpoint** -- and on startup, load it back. Now a fresh process resumes with
the counts the previous one had reached, instead of starting from empty.

```console runnable
$ cd ~/lab/stream/state
$ cat > agg_ckpt.py <<'PY'
import sys, json, os
CKPT = "state.json"
state = json.load(open(CKPT)) if os.path.exists(CKPT) else {}   # resume if we can
for line in sys.stdin:
    parts = line.split()
    if not parts:
        continue
    key = parts[0]
    state[key] = state.get(key, 0) + 1
    print(f"{key} {state[key]}", flush=True)
    json.dump(state, open(CKPT, "w"))                            # checkpoint after each record
PY
$ rm -f state.json
$ printf 'a x\nb y\n'        | python3 agg_ckpt.py    # first process writes state.json
a 1
b 1
$ printf 'a z\na q\nb w\n'   | python3 agg_ckpt.py    # second process loads it and continues
a 2
a 3
b 2
$ cat state.json
{"a": 3, "b": 2}learner@node1:~/lab/stream/state$
```

The second process picks up `a` at three and `b` at two -- the same answer a single uninterrupted run
would give. The state outlived the process because it was written down, and the restart became a pause
rather than a reset. That is the entire idea, and it is exactly what a real stream processor does, with
two differences that matter at scale. It does not checkpoint after *every* record -- that would be too
slow -- but periodically, accepting that a crash replays the records since the last checkpoint, which
is safe only if the operator can absorb that replay without double-counting. And it does not write to a
local file but to durable, replicated storage, so the state survives the machine and not just the
process. The exactly-once-and-checkpointing module is this lesson done properly: consistent checkpoints
across many operators at once, and the discipline that lets a replay after recovery produce the same
answer as if the crash had never happened.

The thing to carry out of here is the shape of the trade. Stateless operators cost nothing to recover
because there is nothing to recover; that is why you prefer them. Stateful operators carry the answer
in a keyed store that must be partitioned so each key's data stays together and must be made durable so
a restart does not forget -- and the entire apparatus of state backends, checkpoints and recovery in
stream processing exists to pay for the one thing a stateful operator does that a stateless one does
not: remember.

```quiz
id: sv-definition
question: "What is the precise difference between a stateless and a stateful stream operator?"
options:
  - text: "A stateless operator's output is a function of the current record alone; a stateful operator's output depends on the current record plus accumulated memory of earlier records"
    correct: true
  - text: "A stateless operator processes one record at a time; a stateful operator processes records in batches"
    correct: false
  - text: "A stateless operator cannot change its input; a stateful operator can modify records in place"
    correct: false
  - text: "A stateless operator runs on one machine; a stateful operator always runs on many"
    correct: false
explain: "The line is drawn by what the output depends on. map and filter compute their result from the record in front of them and nothing else, so feeding the same record gives the same output every time regardless of history -- stateless. A count, a sum, a dedup or a join must read and update a value that persists between records, and that value is the state -- stateful. Batching, in-place mutation and machine count are all orthogonal to this; a stateless operator can batch and a stateful one can run on a single machine. The dependency on accumulated memory is the whole distinction."
```

```quiz
id: sv-partition
question: "Why can a stateless map be parallelized by splitting records arbitrarily, while a per-key stateful count cannot?"
options:
  - text: "The count for a key is correct only if one instance sees all of that key's records, so the stream must be partitioned by key; a map needs no such grouping because each output depends only on its own record"
    correct: true
  - text: "A stateful operator is slower, so it needs fewer machines to avoid overloading the network"
    correct: false
  - text: "A stateless map produces more records, so it must be spread out, while a count produces fewer and can stay on one machine"
    correct: false
  - text: "Stateful operators cannot run in parallel at all; they are always single-threaded"
    correct: false
explain: "A map's output for a record depends on that record alone, so any split works -- round-robin, by hash, by whim -- and the machines need not coordinate. A per-key count is correct only when every record for a key reaches the one instance holding that key's entry; split a key's records across instances and each has a partial, wrong count. So a stateful operator requires the stream to be partitioned by key first, which is the same shuffle-by-key from MapReduce. Stateful operators do run in parallel -- across keys -- but only after the key-based partition puts each key's data together."
```

```quiz
id: sv-restart
question: "A per-key counter keeps its counts in an in-memory dictionary. The process is killed and a fresh one continues the stream. What happens to the answer?"
options:
  - text: "The new process starts from an empty dictionary, so its counts resume from zero and the totals come out wrong even though no record was dropped"
    correct: true
  - text: "The counts are preserved, because the operating system keeps the dictionary alive across processes"
    correct: false
  - text: "The records in flight are lost, but the counts themselves survive"
    correct: false
  - text: "Nothing changes, because a counter is a stateless operator"
    correct: false
explain: "The dictionary lived only in the dead process's memory, which did not survive the exit, so the new process begins with an empty state and counts up from zero for every key. No record was dropped and nothing was mishandled -- the answer is wrong solely because the state was not durable. On a long-running stream, restarts are routine (deployments, OOM kills, reboots), so an in-memory-only stateful operator silently resets its answer whenever it is disturbed. That is exactly what checkpointing the state to durable storage prevents."
```

```quiz
id: sv-checkpoint
question: "A real stream processor checkpoints state periodically rather than after every record. What does that choice require of the operator?"
options:
  - text: "That it can replay the records since the last checkpoint after a recovery without producing a wrong answer, for example by being idempotent or transactional at the sink"
    correct: true
  - text: "That it never fails between checkpoints, since any records in that gap are lost permanently"
    correct: false
  - text: "That it checkpoints to local disk only, because replicated storage is too slow for periodic writes"
    correct: false
  - text: "That every record carry its own checkpoint, defeating the purpose of batching them"
    correct: false
explain: "Checkpointing after every record is correct but too slow, so real processors checkpoint periodically and accept that a crash loses the in-memory updates since the last checkpoint. On recovery those records are replayed from the source, which only gives the right answer if replaying them does not double-count -- hence idempotent or transactional sinks and consistent checkpoints. The records are not lost, because the source still has them to replay; and the checkpoint goes to durable, replicated storage precisely so the state survives the machine. Making replay-after-recovery produce the same answer as no crash is the subject of the exactly-once module."
```

## Practice

```task
id: sv-build-both
title: "A stateless map, a stateful count, and a state that survives a restart"
goal: |
  Work in `/home/learner/lab/stream/ops`. The setup has written `events.txt`, lines of `key value`,
  and split it into `first.txt` (the first records) and `second.txt` (the rest), so you can simulate a
  process dying partway through by running one program over each half.

  Build the two kinds of operator and prove the state point.

  1. Write a stateless map that reads `value` fields and emits something per record that depends only
     on that record -- for instance, the length of each value. Run it over `events.txt` and save to
     `mapped.txt`. One output line per input line, in order.
  2. Write a stateful per-key counter that keeps its counts in a dictionary and, after each record,
     writes the dictionary to `state.json`; on startup it loads `state.json` if it exists. Run it over
     `first.txt`, then run the same program again over `second.txt` -- the second run is a fresh
     process standing in for a restart. It must load the state the first run left behind and continue
     the counts, not start over.

  The whole point is the second run: its counts for a key must equal what a single uninterrupted run
  over `events.txt` would produce, because the state was checkpointed to `state.json` and reloaded.
folder: /home/learner/lab/stream/ops
setup: |
  mkdir -p /home/learner/lab/stream/ops
  rm -f /home/learner/lab/stream/ops/*.txt /home/learner/lab/stream/ops/state.json
  cat > /home/learner/lab/stream/ops/events.txt <<'TXT'
  a apple
  b bat
  a avocado
  c cat
  a apricot
  b bee
  TXT
  head -3 /home/learner/lab/stream/ops/events.txt > /home/learner/lab/stream/ops/first.txt
  tail -3 /home/learner/lab/stream/ops/events.txt > /home/learner/lab/stream/ops/second.txt
hints:
  - "A stateless map reads each line, takes the second field, and prints a function of only that field; nothing carries between lines."
  - "The stateful counter keeps a dict, does state[key] = state.get(key, 0) + 1 per record, then json.dump(state, open('state.json','w')) after each update."
  - "On startup load the checkpoint: state = json.load(open('state.json')) if os.path.exists('state.json') else {}. Delete state.json before the first run so it starts clean."
  - "Run the counter over first.txt, then over second.txt with the same program -- the second invocation is the restart, and it should read state.json back in."
checks:
  - name: "The stateless map emitted one line per input record, six in all"
    run: cd /home/learner/lab/stream/ops && test -s mapped.txt && wc -l < mapped.txt
    expect: "6"
  - name: "After the restart, the checkpointed state counts a three times"
    run: cd /home/learner/lab/stream/ops && python3 -c "import json;print(json.load(open('state.json'))['a'])"
    expect: "3"
  - name: "The checkpointed state counts b twice"
    run: cd /home/learner/lab/stream/ops && python3 -c "import json;print(json.load(open('state.json'))['b'])"
    expect: "2"
  - name: "The restarted run resumed from the checkpoint instead of starting over -- c is present with count 1"
    run: cd /home/learner/lab/stream/ops && python3 -c "import json;print(json.load(open('state.json'))['c'])"
    expect: "1"
solution: |
  cd /home/learner/lab/stream/ops
  cat > map_len.py <<'PY'
  import sys
  for line in sys.stdin:
      parts = line.split()
      if len(parts) >= 2:
          print(len(parts[1]), flush=True)
  PY
  python3 map_len.py < events.txt > mapped.txt
  cat > agg_ckpt.py <<'PY'
  import sys, json, os
  CKPT = "state.json"
  state = json.load(open(CKPT)) if os.path.exists(CKPT) else {}
  for line in sys.stdin:
      parts = line.split()
      if not parts:
          continue
      key = parts[0]
      state[key] = state.get(key, 0) + 1
      print(f"{key} {state[key]}", flush=True)
      json.dump(state, open(CKPT, "w"))
  PY
  rm -f state.json
  python3 agg_ckpt.py < first.txt
  python3 agg_ckpt.py < second.txt
```

## What to carry away

Every operator is stateless or stateful, and the difference is simply whether its output needs memory
of earlier records. Stateless operators -- map, filter -- carry nothing, split across machines any way
you like, and cost nothing to recover, which is why you reach for them first. Stateful operators carry
a keyed store that you saw as a literal dictionary; that store forces the stream to be partitioned by
key so each key's data stays together, and it dies with the process unless you write it down. You
watched an in-memory counter reset its answer on a restart, and you fixed it by checkpointing the state
to disk so the restart resumed. Real engines do the same thing with periodic consistent checkpoints to
durable storage, which is the exactly-once module. The next lesson takes the hardest common stateful
operator -- a join between two streams -- and shows why its state has to be bounded by time or it grows
without end.
