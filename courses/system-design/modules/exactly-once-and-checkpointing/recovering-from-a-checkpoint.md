---
id: recovering-from-a-checkpoint
title: "Recovering from a checkpoint"
summary: "This is where the part pays off: a stateful stream job that checkpoints its state and offset together, crashes mid-stream, recovers from its last checkpoint into an idempotent sink, and comes out with every record counted exactly once -- nothing lost, nothing doubled. You run a real operator over a log, kill it after a checkpoint but before the end, watch the volatile state die with it, then restart it so it restores the checkpointed state, rewinds the input to the checkpointed offset, and replays forward. You capture the crash and the recovery as evidence and assert the end-to-end exactly-once invariant against the deterministic ground truth."
minutes: 34
objectives:
  - "Run the full recovery protocol: restore state, rewind input to the checkpoint offset, replay forward"
  - "Kill a stream job after a checkpoint but before completion and confirm the volatile state is gone"
  - "Explain why replay from a correct (state, offset) checkpoint into an idempotent sink loses nothing and doubles nothing"
  - "Show that the records between the checkpoint and the crash are the ones replayed, and why that is exactly right"
  - "Assert the exactly-once invariant on captured evidence and the deterministic ground truth, not on a live race"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (rebuilding state after a failure)"
    url: https://dataintensive.net/
  - title: "Lightweight Asynchronous Snapshots for Distributed Dataflows (Carbone et al., recovery from a snapshot)"
    url: https://arxiv.org/abs/1506.08603
resources:
  - title: "Stateful Stream Processing (Apache Flink concepts: checkpoints, recovery, savepoints)"
    url: https://nightlies.apache.org/flink/flink-docs-stable/docs/concepts/stateful-stream-processing/
    kind: docs
    note: "How a production processor restores state and restarts the source from the checkpointed offset -- the real version of the operator here."
  - title: "Redis EVAL and server-side scripts"
    url: https://redis.io/docs/latest/commands/eval/
    kind: reference
    note: "The atomic script that snapshots state and advances the offset as one unit, the durable checkpoint in this lab."
---

The two previous lessons each held one half of the guarantee. Checkpointing makes the operator's state
durable and binds it to the offset it reflects. An idempotent sink makes the output survive a replay.
This lesson puts them in one machine and runs it through the failure they exist for: a crash in the
middle of the stream. The claim to prove is the one the part has been building toward -- that a
stateful stream job can lose a process, lose all its in-memory work, and still produce a result in
which every input record is counted exactly once. Not approximately, not eventually; exactly.

## The recovery protocol, in three moves

Recovery is not clever. It is three moves applied in order, and each one is something you already built.

```mermaid
flowchart TB
  C["crash: process and all<br/>in-memory state gone"] --> R1["1. restore operator state<br/>from the last checkpoint"]
  R1 --> R2["2. rewind the input to the<br/>offset in that checkpoint"]
  R2 --> R3["3. replay the log forward<br/>from that offset"]
  R3 --> OK["state and sink reach the<br/>same result as a run with no crash"]
```

First, restore the operator's state from the last durable checkpoint -- the `(state, offset)` pair.
Second, rewind the input to that checkpoint's offset; this is why the source has to be a replayable log
with durable offsets, which the messaging part spent its time building, rather than a fire-and-forget
queue. Third, replay the log forward from that offset. Everything before the offset is already folded
into the restored state, so you do not re-read it. Everything at or after the offset gets applied to
the restored state exactly once as you replay.

The subtle part is what happens to the records *between the last checkpoint and the crash*. Those were
processed once before the crash -- their effect on the state was lost when the process died, but their
output may already be in the sink -- and they are processed *again* on replay, because the checkpoint's
offset sits before them. That double processing is not a flaw; it is the whole point. Relative to the
restored state, those records are applied exactly once, so the *state* is correct. Their *output* is
re-emitted, and that is exactly the re-emit the idempotent sink from the last lesson absorbs: the
re-write overwrites the same deterministic slot with the same value. State correct because the offset
rewound to a consistent cut; output correct because the sink is idempotent. Both halves, doing their
jobs.

## The operator

Here is a stream operator that does all of it against Redis. The log is a Redis list; the offset is an
index into it. The operator keeps its working state in `work:state` (the volatile, in-memory state that
a crash destroys), writes each record's running count to an idempotent `sink` keyed by the record's
key, and every five records commits a checkpoint: an atomic Lua script that snapshots `work:state` into
the durable `ckpt:state` and advances `ckpt:offset` **together**, so the pair can never disagree. A
`stop_after` argument lets you simulate a crash at a chosen record.

```console runnable
$ docker run -d --name broker redis:7-alpine
e7fd27994dcdfa1e05e11f9566a87d9a7ecaef4a015f744493a4e5fc245e0699
$ wait-for --timeout 30 -- docker exec broker redis-cli PING
$ cat > ~/operator.sh <<'EOF'
#!/bin/sh
# usage: operator.sh fresh|recover [stop_after]
R="docker exec broker redis-cli"
MODE="$1"; STOP="${2:-1000000}"; K=5
if [ "$MODE" = fresh ]; then
  $R DEL work:state ckpt:state sink >/dev/null
  $R SET ckpt:offset 0 >/dev/null
  off=0
else
  # the crash took the volatile working state with it; only the checkpoint survived
  $R DEL work:state >/dev/null
  $R EVAL "redis.call('DEL',KEYS[1]); local f=redis.call('HGETALL',KEYS[2]); for i=1,#f,2 do redis.call('HSET',KEYS[1],f[i],f[i+1]) end; return 1" 2 work:state ckpt:state >/dev/null
  off=$($R GET ckpt:offset)
fi
n=$($R LLEN log)
i="$off"; processed=0
while [ "$i" -lt "$n" ]; do
  key=$($R LINDEX log "$i")
  val=$($R HINCRBY work:state "$key" 1)
  $R HSET sink "$key" "$val" >/dev/null          # idempotent sink: overwrite by key
  i=$((i + 1)); processed=$((processed + 1))
  if [ $((i % K)) -eq 0 ]; then                   # atomic checkpoint: state + offset together
    $R EVAL "redis.call('DEL',KEYS[1]); local f=redis.call('HGETALL',KEYS[2]); for j=1,#f,2 do redis.call('HSET',KEYS[1],f[j],f[j+1]) end; redis.call('SET',KEYS[3],ARGV[1]); return 1" 3 ckpt:state work:state ckpt:offset "$i" >/dev/null
    cap checkpoint offset="$i"
  fi
  if [ "$processed" -ge "$STOP" ]; then
    cap crash offset="$i"
    exit 0
  fi
done
cap recovered offset="$i"
EOF
```

Load a known log: the four-record pattern `a b a c` repeated five times, twenty records in all. By
construction the true answer is `a=10, b=5, c=5` -- the ground truth every run must reproduce.

```console runnable
$ docker exec broker redis-cli DEL log
0
$ for r in a b a c a b a c a b a c a b a c a b a c; do docker exec broker redis-cli RPUSH log $r >/dev/null; done
$ docker exec broker redis-cli LLEN log
20
```

## Crash it

Run the operator fresh but tell it to crash after twelve records. It will checkpoint at offset 5 and
offset 10, then die at record 12 -- two records past its last checkpoint.

```console runnable
$ : > /tmp/evidence.jsonl
$ sh ~/operator.sh fresh 12
$ docker exec broker redis-cli GET ckpt:offset
10
$ docker exec broker redis-cli HGETALL ckpt:state
a
5
b
3
c
2
```

The durable checkpoint reflects offset 10 with state `a=5, b=3, c=2` -- the first ten records,
consistent. The working state got as far as record 12, and the sink even holds the output for records
10 and 11. But the checkpoint knows nothing past offset 10, which is correct: it only commits a
consistent cut, and the cut it committed is at 10.

Now model the crash honestly. The process is gone and its volatile state with it. Throw `work:state`
away so the only thing left is the durable checkpoint:

```console runnable
$ docker exec broker redis-cli DEL work:state
1
$ docker exec broker redis-cli HGETALL work:state
```

Empty. Every record of in-memory arithmetic is gone. All that survived the crash is the checkpoint at
offset 10.

## Recover it

Restart the operator in recovery mode. It restores the state from the checkpoint, reads the
checkpointed offset, and replays the log from there to the end.

```console runnable
$ sh ~/operator.sh recover
$ docker exec broker redis-cli HGETALL sink
a
10
b
5
c
5
$ docker exec broker redis-cli HGETALL work:state
a
10
b
5
c
5
```

The sink reads `a=10, b=5, c=5` and so does the recovered state -- the exact ground truth. Walk the
timeline and see why nothing is off by even one:

```mermaid
flowchart LR
  subgraph before["first run"]
    direction LR
    O0["offset 0"] --> O10["checkpoint @10<br/>a:5 b:3 c:2"] --> OX["crash @12"]
  end
  subgraph after["recovery"]
    direction LR
    R10["restore state @10"] --> RP["replay 10..19"] --> DONE["a:10 b:5 c:5"]
  end
  O10 -. "rewind to offset 10" .-> R10
```

Records 0 through 9 were captured in the checkpoint, so recovery restores them as state and never
re-reads them -- no double. Records 10 and 11 were processed before the crash but sat past the
checkpoint, so recovery replays them; their state effect is applied once relative to the restored
state, and their sink output is overwritten with the identical value -- no double. Records 12 through
19 were never durably processed, and recovery replays them for the first time -- no loss. The offset
rewound to a consistent cut and the sink absorbed the re-emit, so the join of the two lessons is a
result indistinguishable from a run that never crashed.

Change one thing and it breaks, which is the surest way to see what did the work. If the checkpoint had
saved the state but not the offset, recovery would not know to resume at 10 and would either re-read
from 0 (doubling records 0-9) or skip ahead (losing 10-19). If the sink were an `INCRBY` instead of a
keyed `HSET`, the replay of records 10 and 11 would add their output a second time. Each piece is
load-bearing.

## Assert the invariant, not the race

The crash and the recovery are transient and timing-dependent, so the lab captures them as evidence the
moment they happen -- `cap crash offset=12` when the operator dies, `cap recovered offset=20` when
replay reaches the end -- and asserts invariants over the capture rather than racing the live run. The
final counts, by contrast, are stable once recovery completes, and they are fully determined by the
fixed log, so the task asserts them directly against the ground truth `a=10, b=5, c=5`. Exactly-once is
not something you can observe in a single lucky instant; it is an invariant you establish over the
whole run and check against a known answer.

```task
id: recover-exactly-once
title: "Crash a stream job and recover it exactly once"
goal: |
  The setup has started a Redis container `broker`, waited for `PING`, written `~/operator.sh` (the
  operator from the lesson), loaded a twenty-record log as the pattern `a b a c` repeated five times
  (so the true counts are `a=10, b=5, c=5`), reset the checkpoint, and truncated
  `/tmp/evidence.jsonl`.

  Run the job, crash it mid-stream, and recover it so every record is counted exactly once.

  1. Run `sh ~/operator.sh fresh 12` to process the log and crash after twelve records. It checkpoints
     at offsets 5 and 10 and captures a `crash` event at offset 12.
  2. Model the lost volatile state: `docker exec broker redis-cli DEL work:state`.
  3. Run `sh ~/operator.sh recover` to restore the checkpoint, rewind to the checkpointed offset, and
     replay to the end. It captures a `recovered` event at offset 20.

  The operator captures its own `checkpoint`, `crash` and `recovered` events; you just drive it.
hints:
  - "`sh ~/operator.sh fresh 12` crashes after twelve records, two past the offset-10 checkpoint -- the records that will be replayed."
  - "Deleting `work:state` between the two runs is what makes it a real crash: only the durable checkpoint survives into recovery."
  - "The idempotent `HSET sink key val` is what lets the replay of records 10 and 11 overwrite rather than double."
  - "`assert-evidence crash --where offset=12` confirms the crash happened where expected; the final counts are checked live against the ground truth."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f broker >/dev/null 2>&1
  docker run -d --name broker redis:7-alpine >/dev/null
  wait-for --timeout 30 -- docker exec broker redis-cli PING
  docker exec broker redis-cli DEL log work:state ckpt:state sink >/dev/null
  docker exec broker redis-cli SET ckpt:offset 0 >/dev/null
  for r in a b a c a b a c a b a c a b a c a b a c; do docker exec broker redis-cli RPUSH log $r >/dev/null; done
  cat > /home/learner/operator.sh <<'EOF'
  #!/bin/sh
  R="docker exec broker redis-cli"
  MODE="$1"; STOP="${2:-1000000}"; K=5
  if [ "$MODE" = fresh ]; then
    $R DEL work:state ckpt:state sink >/dev/null
    $R SET ckpt:offset 0 >/dev/null
    off=0
  else
    $R DEL work:state >/dev/null
    $R EVAL "redis.call('DEL',KEYS[1]); local f=redis.call('HGETALL',KEYS[2]); for i=1,#f,2 do redis.call('HSET',KEYS[1],f[i],f[i+1]) end; return 1" 2 work:state ckpt:state >/dev/null
    off=$($R GET ckpt:offset)
  fi
  n=$($R LLEN log)
  i="$off"; processed=0
  while [ "$i" -lt "$n" ]; do
    key=$($R LINDEX log "$i")
    val=$($R HINCRBY work:state "$key" 1)
    $R HSET sink "$key" "$val" >/dev/null
    i=$((i + 1)); processed=$((processed + 1))
    if [ $((i % K)) -eq 0 ]; then
      $R EVAL "redis.call('DEL',KEYS[1]); local f=redis.call('HGETALL',KEYS[2]); for j=1,#f,2 do redis.call('HSET',KEYS[1],f[j],f[j+1]) end; redis.call('SET',KEYS[3],ARGV[1]); return 1" 3 ckpt:state work:state ckpt:offset "$i" >/dev/null
      cap checkpoint offset="$i"
    fi
    if [ "$processed" -ge "$STOP" ]; then
      cap crash offset="$i"
      exit 0
    fi
  done
  cap recovered offset="$i"
  EOF
checks:
  - name: "a crash really happened at offset 12, past the last checkpoint"
    run: assert-evidence crash --where offset=12 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "recovery replayed all the way to the end of the log"
    run: assert-evidence recovered --where offset=20 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the job checkpointed at least twice before the crash"
    run: assert-evidence checkpoint --min 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "nothing lost, nothing doubled: the sink equals the ground truth"
    run: docker exec broker sh -c '[ "$(redis-cli HGET sink a)" = 10 ] && [ "$(redis-cli HGET sink b)" = 5 ] && [ "$(redis-cli HGET sink c)" = 5 ]' && echo EXACTLY_ONCE
    expect: EXACTLY_ONCE
    within: 20
  - name: "the recovered state totals exactly the twenty input records"
    run: docker exec broker sh -c 'a=$(redis-cli HGET sink a); b=$(redis-cli HGET sink b); c=$(redis-cli HGET sink c); echo $((a + b + c))'
    expect: "20"
    within: 20
solution: |
  sh /home/learner/operator.sh fresh 12
  docker exec broker redis-cli DEL work:state >/dev/null
  sh /home/learner/operator.sh recover
```

```console runnable
$ docker rm -f broker
broker
$ rm -f ~/operator.sh
```

That is the end of the part, and it is worth standing back from. A stream processor earns exactly-once
not from a magic flag but from three plain mechanisms stacked: a replayable log with durable offsets so
the input can be rewound, a checkpoint that binds state to offset atomically so recovery resumes at a
consistent cut, and an idempotent or transactional sink so the unavoidable replay does not double the
output. Pull any one and the guarantee collapses into at-least-once or at-most-once. Every production
stream processor that advertises exactly-once -- Flink with its barriers and two-phase-commit sinks,
Kafka Streams with its transactions -- is these same three parts, engineered hard. You have now built a
small, honest version of all three and watched it survive the crash it was designed for.

```quiz
id: recover-protocol
question: "What are the three moves of recovery from a checkpoint, in order?"
options:
  - text: "Restore the operator state from the last checkpoint, rewind the input to that checkpoint's offset, then replay the log forward from that offset."
    correct: true
  - text: "Replay the entire log from offset 0, then overwrite the state with the checkpoint, then truncate the sink."
    correct: false
  - text: "Rewind the input to offset 0, restore the state, then skip forward to the crash point without reprocessing."
    correct: false
  - text: "Reconstruct the state by reading the sink, rewind to the last offset, then resume."
    correct: false
explain: "Recovery restores the (state, offset) pair, rewinds the replayable input to that offset, and replays forward. Records before the offset are already folded into the restored state and are never re-read; records at or after it are applied exactly once relative to the restored state. This is why the source must be a replayable log with durable offsets rather than a fire-and-forget queue -- without the ability to rewind, there is nothing to replay from the consistent cut the checkpoint recorded."
```

```quiz
id: recover-between
question: "The last checkpoint was at offset 10 and the job crashed at offset 12. What happens to records 10 and 11 on recovery, and why is it correct?"
options:
  - text: "They are replayed, because the checkpoint offset sits before them; their effect on the restored state is applied exactly once, and their already-written output is overwritten with the identical value by the idempotent sink -- so neither the state nor the output doubles."
    correct: true
  - text: "They are skipped, because they were already processed before the crash, which is why no duplication occurs."
    correct: false
  - text: "They are lost, because the checkpoint did not include them, which is an acceptable trade for availability."
    correct: false
  - text: "They are replayed and do double the result, which is unavoidable and tolerated as at-least-once."
    correct: false
explain: "Records between the last checkpoint and the crash are exactly the ones that get reprocessed, and that is the mechanism, not a defect. Their earlier state effect died with the volatile memory, so replaying them rebuilds that effect once relative to the restored state. Their earlier output may already be in the sink, so the replay re-emits it -- and the idempotent sink absorbs the re-emit by overwriting the same deterministic slot with the same value. The offset rewinding to a consistent cut keeps the state exact; the idempotent sink keeps the output exact."
```

```quiz
id: recover-break
question: "In the lab, which single change would turn the exactly-once result into a wrong one, and how?"
options:
  - text: "Saving the state in the checkpoint but not the offset: recovery would not know to resume at 10, so it would re-read from 0 (doubling records 0-9) or skip ahead (losing records 10-19)."
    correct: true
  - text: "Checkpointing every four records instead of every five: the counts would come out different."
    correct: false
  - text: "Using a larger Redis instance: the state would no longer fit and recovery would truncate it."
    correct: false
  - text: "Running the recovery immediately instead of after a delay: the replay would race the checkpoint."
    correct: false
explain: "The checkpoint's correctness rides on binding state to the offset it reflects. Drop the offset and recovery has no consistent point to resume from: resuming at 0 re-applies records already in the restored state, resuming at the end skips records never folded in. The checkpoint interval only changes how much gets replayed, not the final answer; the instance size and the timing of recovery are irrelevant because the invariant is asserted over the deterministic ground truth, not a live race. The offset is the load-bearing half of the pair."
```
