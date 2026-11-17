---
id: exactly-once-sinks
title: "Exactly-once sinks"
summary: "Checkpointing gives a stream operator exactly-once state inside the dataflow, but the sink -- the database, topic or ledger it writes to -- lives outside the checkpoint, and recovery replays the records between the last checkpoint and the crash, re-emitting output that already happened. This lesson reproduces the double-write with a naive append sink, then fixes it two ways: an idempotent sink keyed by a deterministic result id so a re-emit overwrites rather than adds, and a transactional sink that buffers output and commits it in one unit tied to the checkpoint so a replay's uncommitted output is discarded. You capture a replay against each sink and assert the result is written exactly once."
minutes: 32
objectives:
  - "Explain why exactly-once state is not exactly-once output: the sink is a side effect outside the checkpoint"
  - "Reproduce a double-write by replaying a result into a naive append/increment sink"
  - "Build an idempotent sink keyed by a deterministic result id so a replay overwrites rather than duplicates"
  - "Build a transactional sink that commits buffered output atomically with the checkpoint, discarding a replay's uncommitted output"
  - "Place Flink's two-phase-commit sink and Kafka's transactions as instances of the same two cures"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (idempotence and atomic commit for exactly-once)"
    url: https://dataintensive.net/
  - title: "An Overview of End-to-End Exactly-Once Processing in Apache Flink (two-phase-commit sinks)"
    url: https://flink.apache.org/2018/02/28/an-overview-of-end-to-end-exactly-once-processing-in-apache-flink-with-apache-kafka-too/
resources:
  - title: "Exactly-Once Semantics Are Possible: Here's How Kafka Does It"
    url: https://www.confluent.io/blog/exactly-once-semantics-are-possible-heres-how-apache-kafka-does-it/
    kind: article
    note: "The idempotent producer and transactions, the write-path version of the two cures in this lesson."
  - title: "Redis EVAL and server-side scripts"
    url: https://redis.io/docs/latest/commands/eval/
    kind: reference
    note: "A Lua script runs atomically on the server, which is how the output and the checkpoint mark commit as one unit here."
---

The last lesson left you with a clean guarantee and a hidden crack. Checkpointing makes the operator's
*internal* state exactly-once: restore the state, rewind to the saved offset, replay forward, and the
running count comes out exactly right, because every record is folded in exactly once relative to the
restored state. The crack is that replay. The records between the last checkpoint and the crash get
processed a second time on recovery -- that is not a bug, it is the mechanism -- and if the operator
emitted output for those records the first time through, it emits that output *again* on replay. The
state is exactly-once; the output has been written twice.

This is the same impossibility from the delivery-semantics part wearing stream-processing clothes. The
operator's state and the sink are two different systems, and no checkpoint spans both. So after a crash
the operator cannot know whether the output it is about to re-emit already landed in the sink: the
record was processed, the result was written, and then -- crash -- before the checkpoint advanced. From
the recovered operator's point of view that record is unprocessed, so it reprocesses it and writes the
result again. **Exactly-once state does not imply exactly-once output.** The output is a side effect,
and side effects outside the checkpoint are at-least-once by default.

```mermaid
flowchart LR
  CK["last checkpoint<br/>offset 10"] --> OP["operator replays 10..12"]
  OP -->|"re-emit result for 10, 11, 12"| SINK[(sink)]
  SINK -->|"naive append"| DBL["result written twice"]
  SINK -->|"idempotent / transactional"| ONCE["result written once"]
```

## Reproduce the double-write

Make it concrete with a sink that is the honest default: it appends. The operator computed a window
result -- say the total for key `a` in some window is 7 -- and writes it by adding to a running total.
Start Redis as the sink and write the result once, the way the first pass through the records did:

```console runnable
$ docker run -d --name sink redis:7-alpine
8a362a8af524a02533718d1d8835cd5ccf7f658a5deb71f1366dac402c4df6c0
$ wait-for --timeout 30 -- docker exec sink redis-cli PING
$ docker exec sink redis-cli DEL total
0
$ docker exec sink redis-cli INCRBY total 7
7
```

Now the operator crashes and recovers, replays the records for that window, and writes the same result
again -- an append, because the naive sink has no idea it is a repeat:

```console runnable
$ docker exec sink redis-cli INCRBY total 7
14
$ docker exec sink redis-cli GET total
14
```

The total is 14. The window genuinely held 7; the sink says 14 because the replay doubled it. This is
the stream-processing face of the duplicate problem, and like every version of it, the fix is not to
prevent the replay -- you *need* the replay to not lose data -- but to make the second write harmless.

## Cure one: an idempotent sink

The first cure is the one from the idempotency lesson: make the write keyed and idempotent, so writing
the same result twice leaves the sink in the same state as writing it once. The key must be a
**deterministic result id** -- something the operator computes the same way on the first pass and on
the replay, so the replay addresses the same slot. For a windowed aggregate the natural id is
`(window, key)`: the result for window `w1`, key `a`, always lands in the same place.

Instead of adding to a total, *set* the result at its id. Writing it twice overwrites with the same
value:

```console runnable
$ docker exec sink redis-cli DEL results
0
$ docker exec sink redis-cli HSET results w1:a 7
1
$ docker exec sink redis-cli HSET results w1:a 7
0
$ docker exec sink redis-cli HGET results w1:a
7
$ docker exec sink redis-cli HLEN results
1
```

One field, value 7, after two writes. The replay still happened -- `HSET` ran twice -- but the second
write was a no-op in effect, because it addressed the same deterministic id with the same value. This
is why a windowed result is such a friendly thing to sink: the window and key *are* the id, computed
from the data, identical on every replay. An idempotent sink needs nothing from the checkpoint; it only
needs the result to carry an id the replay will reproduce.

The limit of the idempotent sink is that it must be an *overwrite*, not an *accumulate*. If the
downstream truly needs an append-only record -- an audit log, a running INCR, an email per event --
there is no id to overwrite, and a replay appends a real duplicate. That case needs the second cure.

## Cure two: a transactional sink

The second cure ties the output to the checkpoint so the two commit as one unit. The operator does not
write results straight to the sink. It *buffers* them, and on checkpoint it commits the buffered output
and the checkpoint mark in a single atomic step: either both the output and the new checkpoint become
visible, or neither does. Output produced after the last checkpoint but before the crash is in a buffer
that was never committed, so on recovery it is simply discarded -- the records that produced it are
replayed and produce it again, and *this* time it commits with the checkpoint.

This is the two-phase-commit sink, and Redis lets you model the atomic commit with the same server-side
Lua script the messaging part used: one script writes the result and advances the checkpoint mark
together. The trick that makes the replay safe is to make the commit a no-op when the checkpoint mark
is already at or past this result's checkpoint -- the sink refuses to commit the same checkpoint twice.

First, clear the sink and commit the result for checkpoint 1 atomically with its mark:

```console runnable
$ docker exec sink redis-cli DEL txout txckpt
0
$ docker exec sink redis-cli EVAL "if tonumber(redis.call('GET', KEYS[2]) or '0') >= tonumber(ARGV[2]) then return 'skip' end; redis.call('HSET', KEYS[1], ARGV[1], ARGV[3]); redis.call('SET', KEYS[2], ARGV[2]); return 'commit'" 2 txout txckpt w1:a 1 7
commit
$ docker exec sink redis-cli HGET txout w1:a
7
$ docker exec sink redis-cli GET txckpt
1
```

It returned `commit`, the output holds 7, and the checkpoint mark is 1. Now a crash and a replay: the
recovered operator re-emits the same result for the same checkpoint 1 and runs the same commit script.
Because the mark is already at 1, the script takes the `skip` branch and changes nothing:

```console runnable
$ docker exec sink redis-cli EVAL "if tonumber(redis.call('GET', KEYS[2]) or '0') >= tonumber(ARGV[2]) then return 'skip' end; redis.call('HSET', KEYS[1], ARGV[1], ARGV[3]); redis.call('SET', KEYS[2], ARGV[2]); return 'commit'" 2 txout txckpt w1:a 1 7
skip
$ docker exec sink redis-cli HGET txout w1:a
7
$ docker exec sink redis-cli GET txckpt
1
```

`skip`, still 7, mark still 1. The replay committed nothing because the checkpoint it belonged to was
already durable. This is the shape that works even for accumulating sinks: the unit of commit is the
checkpoint, not the individual result, so once a checkpoint is committed its entire batch of output is
fixed and a replay of that checkpoint is rejected wholesale.

```mermaid
stateDiagram-v2
  [*] --> Buffering
  Buffering --> Committed: atomic commit (output + checkpoint mark)
  Buffering --> Discarded: crash before commit, buffer lost
  Discarded --> Buffering: replay re-produces the output
  Committed --> Committed: replay of a committed checkpoint -> skip (no-op)
  note right of Committed
    mark at or past this checkpoint
    means commit is refused
  end note
```

## The famous versions are these two cures

Flink's end-to-end exactly-once is the transactional sink. Its sink function is a `TwoPhaseCommitSink`:
on each checkpoint it *pre-commits* (flushes buffered output to the external system as an uncommitted
transaction), and only when the checkpoint is confirmed complete across the whole dataflow does it
*commit* that transaction. A crash before the confirmation rolls the pre-committed transaction back, so
the replay re-produces and re-commits it. The external system has to offer a transaction that can span
the gap between pre-commit and commit -- which is why Flink's exactly-once sinks are a short list, not
"any database".

Kafka's transactions are the same idea on the write path, and its idempotent producer is the idempotent
sink: a producer id plus a per-partition sequence number let the broker drop a retried write that
carries a sequence it has already seen -- a keyed, deterministic id exactly like the `(window, key)`
above. Use transactions when the output must be all-or-nothing with the consumed offsets; use the
idempotent producer when an overwrite-by-sequence is enough. Both are in this lesson, scaled up.

## The task

Replay a window result against an idempotent sink and assert it is stored exactly once, capturing the
transient writes as evidence rather than racing the sink.

```task
id: eos-idempotent-once
title: "A replay writes the result exactly once"
goal: |
  The setup has started a Redis container `sink`, waited for `PING`, cleared the keys, and truncated
  `/tmp/evidence.jsonl`. A window aggregate produced the result 7 for `(window w1, key a)`, whose
  deterministic id is `w1:a`.

  Model a first pass and a crash-recovery replay against an idempotent sink.

  1. Write the result on the first pass: `HSET results w1:a 7`. Capture the event `write` with `n=1`.
  2. Replay it after a simulated crash: run the same `HSET results w1:a 7` again. Capture the event
     `write` with `n=2`.
  3. Read the stored value into a variable and capture the event `stored` with `value=<that value>`,
     and read `HLEN results` and capture the event `fields` with `count=<that length>`.

  You should capture two `write` events but a `stored` value of 7 and a `fields` count of 1: written
  twice, present once with the right value.
hints:
  - "`HSET` to the same field with the same value is idempotent: the second write overwrites rather than adds, unlike `INCRBY`."
  - "The deterministic id `w1:a` is what makes the replay address the same slot; a random id each pass would duplicate."
  - "`v=$(docker exec sink redis-cli HGET results w1:a); cap stored value=$v` records the value as a bare number to assert on."
  - "`cap <event> k=v` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence <event> --where k=v` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f sink >/dev/null 2>&1
  docker run -d --name sink redis:7-alpine >/dev/null
  wait-for --timeout 30 -- docker exec sink redis-cli PING
  docker exec sink redis-cli DEL results >/dev/null
checks:
  - name: "the result was written twice -- a real replay happened"
    run: assert-evidence write --count 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the sink holds exactly one field for the result"
    run: assert-evidence fields --where count=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the stored value is the window total, not doubled"
    run: assert-evidence stored --where value=7 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the live sink agrees: one field, value 7"
    run: docker exec sink sh -c '[ "$(redis-cli HLEN results)" = 1 ] && [ "$(redis-cli HGET results w1:a)" = 7 ]' && echo ONCE
    expect: ONCE
    within: 15
solution: |
  docker exec sink redis-cli HSET results w1:a 7 >/dev/null
  cap write n=1
  docker exec sink redis-cli HSET results w1:a 7 >/dev/null
  cap write n=2
  v=$(docker exec sink redis-cli HGET results w1:a); cap stored value=$v
  c=$(docker exec sink redis-cli HLEN results); cap fields count=$c
```

```console runnable
$ docker rm -f sink
sink
```

Exactly-once output is never a property the sink has for free; it is one of two things you build. If
the result has a natural, deterministic id and the write is an overwrite, key the sink by that id and a
replay is a no-op. If the output must accumulate or must be all-or-nothing with the offsets, buffer it
and commit it transactionally with the checkpoint so a replay's uncommitted work is discarded. Flink's
two-phase-commit sink and Kafka's transactions are these two cures at production scale, and both still
rely on the replay underneath -- the replay is what guarantees nothing is lost; the cure is only what
stops it from being counted twice. The next lesson runs the whole machine: checkpoint the state, kill
the job, recover from the checkpoint into an idempotent sink, and prove end to end that nothing was
lost or doubled.

```quiz
id: eos-state-not-output
question: "An operator checkpoints its state and recovers correctly, yet its downstream database ends up with duplicated rows. How is that possible?"
options:
  - text: "Exactly-once state does not imply exactly-once output: the records between the last checkpoint and the crash are replayed on recovery, and the operator re-emits their output to the sink, which is a side effect outside the checkpoint."
    correct: true
  - text: "The checkpoint was corrupted, so the restored state was wrong and produced extra rows."
    correct: false
  - text: "The database lost its own transaction log and replayed writes internally."
    correct: false
  - text: "Checkpointing never recovers state correctly; the duplication proves the state was doubled too."
    correct: false
explain: "Recovery works by replaying the log from the last checkpoint's offset. Records after that offset were already processed once before the crash, so their output was already written; the replay processes them again and writes again. The operator's internal state is exactly-once because every record is folded in exactly once relative to the restored state, but the sink is a separate system no checkpoint spans, so its writes are at-least-once unless you make them idempotent or transactional. The replay is the mechanism that prevents loss; the duplication is its side effect on an unguarded sink."
```

```quiz
id: eos-deterministic-id
question: "An idempotent sink keys each write by a result id so a replay overwrites instead of duplicating. Why must that id be deterministic across passes?"
options:
  - text: "The replay must address the same slot the first pass wrote, so the id has to be computed the same way from the data both times -- (window, key) works; a random id or a wall-clock timestamp would make the replay write to a new slot and duplicate."
    correct: true
  - text: "A deterministic id is shorter, so it saves space in the sink."
    correct: false
  - text: "Determinism lets the sink sort the writes, which is required for idempotence."
    correct: false
  - text: "It is not required; any unique id per write gives idempotence."
    correct: false
explain: "Idempotence here means the second write lands on exactly the same location as the first and overwrites it. That only holds if the operator computes the same id on the replay as on the first pass, so the id must be a pure function of the data -- the window and key of an aggregate are ideal. A random UUID or a timestamp generated at write time differs on the replay, so the sink gets a brand-new row and the duplicate is back. This is the same reason Kafka's idempotent producer keys on a producer id plus a per-partition sequence number rather than anything it makes up at send time."
```

```quiz
id: eos-transactional
question: "What does a transactional (two-phase-commit) sink do that an idempotent overwrite sink cannot?"
options:
  - text: "It handles output that must accumulate or be all-or-nothing with the offsets: output is buffered and committed in one unit with the checkpoint, so a replay of an already-committed checkpoint is rejected wholesale and uncommitted output from before a crash is discarded."
    correct: true
  - text: "It is faster because it batches writes."
    correct: false
  - text: "It removes the need for the replay, so no record is ever processed twice."
    correct: false
  - text: "It works without any support from the external system, unlike the idempotent sink."
    correct: false
explain: "An idempotent sink requires the write to be an overwrite addressed by a deterministic id; it cannot make an append-only or accumulating output exactly-once, because there is no slot to overwrite. The transactional sink moves the unit of commit up to the checkpoint: buffer the output, commit it atomically with the checkpoint mark, and refuse to commit a checkpoint that is already durable. Output produced before a crash but after the last checkpoint was never committed, so it is discarded and the replay re-produces and commits it. The cost is the reverse of the idempotent sink's: it needs the external system to offer a transaction that spans pre-commit and commit, which is why Flink's exactly-once sinks are a short list."
```
