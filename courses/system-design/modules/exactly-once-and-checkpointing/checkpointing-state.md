---
id: checkpointing-state
title: "Checkpointing state"
summary: "A stateful stream operator keeps a running answer in memory -- a per-key count, a windowed sum, a join buffer -- and memory dies with the process. Checkpointing is the one durable fact a stream processor keeps so it can rebuild that answer after a crash, and the trick that makes it correct is binding the operator's state to the exact input position it reflects, written as one atomic unit. This lesson builds a stateful operator that checkpoints a running count to durable storage with the write-temp-then-rename trick, kills it, and reconstructs the exact same state from the checkpoint alone. It then explains the barrier that makes a snapshot consistent across a whole dataflow without stopping it."
minutes: 30
objectives:
  - "Explain why an operator's in-memory state is lost on a crash and what a checkpoint durably records"
  - "State the central invariant: a checkpoint binds operator state to the input offset it reflects, as one atomic unit"
  - "Checkpoint a running aggregation durably with an atomic write-temp-then-rename"
  - "Reconstruct the exact operator state from a checkpoint after the process is gone"
  - "Describe the barrier (Chandy-Lamport, Flink's asynchronous snapshots) that makes a dataflow-wide snapshot consistent without halting the stream"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (fault tolerance, microbatching and checkpointing)"
    url: https://dataintensive.net/
  - title: "Lightweight Asynchronous Snapshots for Distributed Dataflows (Carbone et al., the Flink snapshot algorithm)"
    url: https://arxiv.org/abs/1506.08603
resources:
  - title: "Distributed Snapshots: Determining Global States of Distributed Systems (Chandy and Lamport, 1985)"
    url: https://lamport.azurewebsites.net/pubs/chandy.pdf
    kind: reference
    note: "The barrier/marker algorithm Flink's checkpointing is built on: record a consistent global state while the system keeps running."
  - title: "Stateful Stream Processing (Apache Flink concepts)"
    url: https://nightlies.apache.org/flink/flink-docs-stable/docs/concepts/stateful-stream-processing/
    kind: docs
    note: "State backends, checkpoints and savepoints in a production stream processor, the real version of the toy here."
---

A batch job has a comfortable relationship with failure: its input sits still in a file, so if the
job dies you run it again from the top and the answer is the same. A stream operator has neither
luxury. Its input is an unbounded, moving log, and its answer -- a per-key count, a windowed sum, the
buffer of a stream-stream join -- lives in memory, accumulated one record at a time. When the process
dies, that memory dies with it, cleanly and completely, the way everything on a single box fails. The
log is still there; the hours of arithmetic that turned it into an answer are not.

So a stream processor keeps exactly one durable thing to climb back out of a crash: a **checkpoint**.
A checkpoint is a saved copy of the operator's state, written to storage that outlives the process,
so that after a restart the operator can load it and pick up where it was instead of recomputing the
whole stream from the beginning of time. That is the entire idea, and it would be unremarkable except
for one detail that is the whole subject of this part: a checkpoint is only useful if you also know
*which input it reflects*.

## State is nothing without the offset it belongs to

Picture the operator as a running count of records per key. It has read the first ten records of the
log and its state says `a=5, b=3, c=2`. If you save only `{a:5, b:3, c:2}` and then crash, where does
the recovered operator resume reading? If it starts again at offset 0, it re-counts the first ten
records on top of a state that already includes them -- every count doubles. If it starts at the end
of the log, it silently skips whatever arrived between the checkpoint and the crash -- counts are
lost. The state is meaningless without the position it corresponds to.

So the real unit a checkpoint saves is a **pair**: the operator state *and* the input offset that
state reflects, bound together so that one can never be read without the other. This is the invariant
the rest of the part leans on, so it is worth saying in one line and keeping:

> A checkpoint records (operator state, input offset) as one atomic fact: the state is exactly what
> you get by replaying the log up to that offset, and no further.

```mermaid
flowchart LR
  L["input log<br/>offset 0..9 read"] --> OP["operator<br/>(running count in memory)"]
  OP -->|"atomic snapshot"| CK["checkpoint<br/>offset = 10<br/>state = a:5 b:3 c:2"]
  OP -.->|"crash loses this"| X["in-memory state gone"]
  CK -->|"survives the crash"| R["recovered operator<br/>resume reading at offset 10<br/>with state a:5 b:3 c:2"]
```

Get the pair right and recovery is exact: restore the state, rewind the input to the saved offset,
replay forward. Every record before the offset is already folded into the restored state; every
record at or after it gets applied exactly once as you replay. Nothing is counted twice and nothing is
skipped -- *provided the pair was written atomically*, which is the next thing to build.

## Atomicity: the pair must be all-or-nothing

If the operator wrote the state to disk and then, as a separate step, wrote the offset, a crash
between the two writes leaves a checkpoint whose state and offset disagree -- and a disagreeing
checkpoint is worse than none, because recovery trusts it. The two halves must commit as one unit that
a crash leaves either wholly present or wholly absent.

On a single file, the cheapest way to get that is the **write-temp-then-rename** trick. Write the new
checkpoint to a temporary file, flush it, then `rename` it over the real name. `rename` within a
filesystem is atomic: any reader sees either the old complete checkpoint or the new complete one, never
a half-written mix. A crash in the middle of writing the temp file leaves the previous good checkpoint
untouched. (A distributed processor does the same thing at a larger scale with a snapshot that is only
*acknowledged* once every operator has durably stored its part -- the atomic-commit idea from the
transactions part, applied to a dataflow.)

Build a tiny operator that does this. It reads a stream one key per line, keeps a running count, and
every five records writes a checkpoint holding the offset and the sorted counts, atomically.

```console runnable
$ mkdir -p ~/lab/checkpointing && cd ~/lab/checkpointing
$ printf 'a\nb\na\nc\na\nb\na\nc\na\nb\n' > stream.txt
$ cat > operator.awk <<'EOF'
# running per-key count; checkpoint (offset, sorted counts) every k records, atomically.
{ c[$1]++; n++; if (n % k == 0) writeck(n) }
function writeck(off,   tmp, key) {
  tmp = ckpt ".tmp"
  printf "offset %d\n", off > tmp
  close(tmp)
  for (key in c) printf "%s %d\n", key, c[key] | ("sort >> " tmp)
  close("sort >> " tmp)
  system("mv " tmp " " ckpt)   # atomic rename: readers see old or new, never half
}
EOF
```

Run it over the ten-record stream with a checkpoint every five:

```console runnable
$ cd ~/lab/checkpointing
$ awk -v k=5 -v ckpt=ckpt.txt -f operator.awk stream.txt
$ cat ckpt.txt
offset 10
a 5
b 3
c 2
```

The checkpoint on disk is the pair. The first line is the offset -- how far into the log this state
reaches -- and the rest is the state the operator had built by then. For this stream the last
checkpoint is at offset 10 with `a=5, b=3, c=2`: exactly what you get by counting the first ten
records, and nothing beyond.

## Recovery rebuilds the exact state, with the process gone

Now throw the operator away entirely -- no in-memory state survives, which is the honest model of a
crash -- and reconstruct the state from the checkpoint file alone. A second tiny program reads the
checkpoint back into a state the recovered operator would hold:

```console runnable
$ cd ~/lab/checkpointing
$ cat > restore.awk <<'EOF'
NR==1 && $1=="offset" { print "restored offset " $2; next }
{ print "restored " $1 " " $2 }
EOF
$ awk -f restore.awk ckpt.txt
restored offset 10
restored a 5
restored b 3
restored c 2
```

The recovered state is identical to the state the live operator held at offset 10, and it came from a
file, not from the process that computed it. That is the whole value of a checkpoint: the arithmetic
is durable, so a restart costs you a replay from the saved offset rather than a replay from the dawn
of the stream. How *much* replay -- how far back the last checkpoint is -- is the knob. Checkpoint
more often and recovery is cheap but the steady-state cost of snapshotting rises; checkpoint rarely and
the steady state is cheap but a crash replays more. The next lesson's sink problem and the recovery
lesson both turn on how far back that offset is.

## The barrier: a consistent snapshot without stopping the stream

The toy above has one operator, so "the offset" is unambiguous. A real dataflow is a graph of
operators -- map, then keyed aggregate, then window -- each with its own state, connected by channels
that have records in flight between them. Snapshotting *that* consistently is the hard version of the
problem: if you save operator A's state at one instant and operator B's at a later one, a record that
A had already emitted but B had not yet processed is counted by neither, or by both, and the global
snapshot is corrupt.

The classic answer is the **Chandy-Lamport** algorithm, and Flink's checkpointing is a direct
descendant of it. The source injects a special record called a **barrier** into the stream at a chosen
offset. The barrier flows through the graph with the data. When an operator receives the barrier on
its input, it snapshots its own state and forwards the barrier downstream; it does not stop processing.
Because the barrier travels in-band with the records, every operator snapshots at the *same logical
cut* of the stream -- everything before the barrier is in the snapshot, everything after it is not --
even though the operators snapshot at different wall-clock moments. No global pause, no stop-the-world:
the stream keeps flowing while a consistent snapshot assembles itself behind the barrier.

```mermaid
sequenceDiagram
  participant Src as Source
  participant A as Map
  participant B as Aggregate
  participant Store as Checkpoint store
  Src->>A: records ... then BARRIER(offset=10)
  A->>A: snapshot A's state at the barrier
  A->>Store: store A's partial state
  A->>B: records ... then BARRIER(offset=10)
  B->>B: snapshot B's state at the barrier
  B->>Store: store B's partial state
  Note over Store: checkpoint 10 is COMPLETE only<br/>once every operator's part is stored
```

The checkpoint is declared complete -- and only then usable for recovery -- once every operator has
durably stored its part behind that barrier. That completion is the atomic commit again: a global
checkpoint either fully exists, with every operator's state cut at the same barrier, or it does not
count. The single-file rename you built is the same promise at the smallest possible scale.

## The task

Build the operator, checkpoint a running count atomically, then prove recovery reconstructs the exact
state from the checkpoint with the live state discarded.

```task
id: ckpt-restore-exact
title: "Checkpoint a running count and restore it"
goal: |
  The setup has created `~/lab/checkpointing-task` with a ten-record `stream.txt` (keys, one per
  line) and two programs: `operator.awk`, which keeps a running per-key count and checkpoints the
  pair `(offset, sorted counts)` every `k` records with an atomic temp-then-rename, and
  `restore.awk`, which reads a checkpoint back into restored state.

  1. Run the operator over `stream.txt` with a checkpoint every five records, writing the checkpoint
     to `ckpt.txt`.
  2. Reconstruct the state from `ckpt.txt` alone, writing the result to `restored.txt`.

  The checkpoint must hold the offset the state reflects and the counts in sorted key order; the
  restored state must match the state the live operator held at that offset.
folder: /home/learner/lab/checkpointing-task
setup: |
  mkdir -p /home/learner/lab/checkpointing-task
  cd /home/learner/lab/checkpointing-task
  rm -f ckpt.txt restored.txt
  printf 'a\nb\na\nc\na\nb\na\nc\na\nb\n' > stream.txt
  cat > operator.awk <<'EOF'
  { c[$1]++; n++; if (n % k == 0) writeck(n) }
  function writeck(off,   tmp, key) {
    tmp = ckpt ".tmp"
    printf "offset %d\n", off > tmp
    close(tmp)
    for (key in c) printf "%s %d\n", key, c[key] | ("sort >> " tmp)
    close("sort >> " tmp)
    system("mv " tmp " " ckpt)
  }
  EOF
  cat > restore.awk <<'EOF'
  NR==1 && $1=="offset" { print "restored offset " $2; next }
  { print "restored " $1 " " $2 }
  EOF
hints:
  - "Pass the knobs as awk variables: `awk -v k=5 -v ckpt=ckpt.txt -f operator.awk stream.txt`."
  - "The last checkpoint reflects offset 10, the whole stream; count the keys in the first ten lines to predict it."
  - "`awk -f restore.awk ckpt.txt > restored.txt` turns the saved pair back into restored state."
checks:
  - name: "the checkpoint holds the offset and the sorted counts it reflects"
    run: cd /home/learner/lab/checkpointing-task && test -s ckpt.txt && cat ckpt.txt
    expect: |
      offset 10
      a 5
      b 3
      c 2
  - name: "recovery reconstructs the exact state from the checkpoint alone"
    run: cd /home/learner/lab/checkpointing-task && test -s restored.txt && cat restored.txt
    expect: |
      restored offset 10
      restored a 5
      restored b 3
      restored c 2
solution: |
  cd /home/learner/lab/checkpointing-task
  awk -v k=5 -v ckpt=ckpt.txt -f operator.awk stream.txt
  awk -f restore.awk ckpt.txt > restored.txt
```

A checkpoint is the one durable memory a stream processor keeps, and its correctness rides entirely on
binding the state to the offset it reflects and writing the two as one atomic unit. Restore the state,
rewind the input to the offset, replay forward: that is recovery, and it is exact. But it is only exact
for the operator's *internal* state. The moment the operator also writes to the outside world -- a
database, another topic, a ledger -- a replay from the last checkpoint re-emits output that already
happened, and the clean story develops a leak. Plugging that leak is the next lesson.

```quiz
id: ckpt-why-pair
question: "Why does a checkpoint save the input offset alongside the operator's state, rather than the state by itself?"
options:
  - text: "Without the offset, a recovered operator cannot know where to resume reading: start too early and it re-applies records already folded into the state (doubling), start too late and it skips records (loss). The state is meaningless without the position it reflects."
    correct: true
  - text: "The offset is only metadata for monitoring; the state alone is enough to recover correctly."
    correct: false
  - text: "The offset lets the operator compress the state, which would otherwise be too large to store."
    correct: false
  - text: "Saving the offset lets the processor skip checkpointing the state when the offset has not advanced."
    correct: false
explain: "A checkpoint's state is precisely the result of replaying the log up to some offset. Recovery works by restoring that state and then replaying the log from that same offset forward. If the saved offset is wrong or absent, the replay either re-counts records already in the restored state or jumps past records that are not, so counts double or vanish. The (state, offset) pair is the atomic unit; neither half is useful without the other."
```

```quiz
id: ckpt-atomic-rename
question: "The operator writes each checkpoint to a temp file and then renames it over the real checkpoint file. What does the rename buy?"
options:
  - text: "Atomicity: a reader always sees either the complete previous checkpoint or the complete new one, never a half-written mix, and a crash mid-write leaves the previous good checkpoint intact."
    correct: true
  - text: "Speed: renaming is faster than writing, so the checkpoint interval can be shorter."
    correct: false
  - text: "Compression: the rename deduplicates identical checkpoints to save disk."
    correct: false
  - text: "Ordering: it guarantees checkpoints are applied in offset order during recovery."
    correct: false
explain: "If state and offset were written in two steps straight into the live file, a crash between them would leave a checkpoint whose state and offset disagree, and recovery trusts that corrupt pair. Writing to a temp file and renaming makes the swap atomic within the filesystem, so the checkpoint is all-or-nothing. A distributed processor gets the same all-or-nothing guarantee at graph scale by only declaring a checkpoint complete once every operator has stored its part behind the barrier."
```

```quiz
id: ckpt-barrier
question: "In a multi-operator dataflow, how does a barrier (as in Chandy-Lamport and Flink) produce a consistent global snapshot without stopping the stream?"
options:
  - text: "A barrier is injected into the stream at a chosen offset and flows in-band with the records; each operator snapshots its state when the barrier reaches it and forwards it, so every operator cuts the stream at the same logical point even though they snapshot at different wall-clock moments."
    correct: true
  - text: "A coordinator pauses every operator at the same instant, snapshots them all, then resumes, giving a globally frozen moment."
    correct: false
  - text: "Each operator snapshots on a shared wall-clock timer, so the snapshots line up in real time."
    correct: false
  - text: "The source stops emitting records until every operator confirms it has finished its current state, then snapshots begin."
    correct: false
explain: "The barrier travels with the data, so the cut it defines is logical, not temporal: everything before the barrier is in the snapshot and everything after it is not, at every operator, regardless of when each one happens to see the barrier. Operators keep processing the whole time, so there is no stop-the-world pause. The global checkpoint is declared complete only once every operator has durably stored its part behind that barrier, which is the atomic-commit guarantee applied to the whole graph."
```
