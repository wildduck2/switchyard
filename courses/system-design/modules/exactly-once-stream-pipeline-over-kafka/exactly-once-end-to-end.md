---
id: exactly-once-end-to-end
title: "Exactly-once end to end"
summary: "The naive pipeline double-counts a window whenever a crash falls between producing the output and committing the input offset, because those are two steps and a crash fits in the gap. Kafka closes the gap with transactions: the idempotent producer deduplicates retries on the write path, and a transaction commits the produced output and the consumed offsets as one atomic unit, so a crash leaves both or neither. The downstream consumer set to read_committed never sees an aborted transaction's output, which carries the guarantee all the way to the sink. This lesson makes the consume-process-produce loop transactional, proves that read_committed hides an aborted write that read_uncommitted shows, and places the idempotent keyed sink as the complementary cure for sinks that live outside Kafka."
minutes: 36
sandbox: { profile: linux, addons: [docker, docker-tools], nodes: 1 }
objectives:
  - "Explain why exactly-once state is not exactly-once output, and name the two cures: an atomic commit and an idempotent sink"
  - "Turn the consume-process-produce loop transactional: an idempotent producer, begin and commit, and the offsets committed inside the transaction"
  - "Set the downstream consumer to read_committed so an aborted transaction's output never reaches the sink"
  - "Prove the isolation: read_committed hides an aborted write that read_uncommitted shows"
  - "Place Kafka transactions and an idempotent keyed sink as the write-path and sink-path versions of one guarantee"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (atomic commit and idempotence for exactly-once)"
    url: https://dataintensive.net/
  - title: "Exactly-Once Semantics Are Possible: Here's How Kafka Does It"
    url: https://www.confluent.io/blog/exactly-once-semantics-are-possible-heres-how-apache-kafka-does-it/
resources:
  - title: "Transactions in Apache Kafka"
    url: https://www.confluent.io/blog/transactions-apache-kafka/
    kind: article
    note: "The transactional.id, fencing, and the consume-process-produce pattern this lesson builds."
  - title: "Apache Kafka documentation -- isolation.level and read_committed"
    url: https://kafka.apache.org/documentation/#consumerconfigs_isolation.level
    kind: docs
    note: "Why a read_committed consumer skips aborted and open transactions."
---

The previous lesson left a working pipeline with a named crack: the processor produces its output to
`sums` and then commits the input offset, and a crash in that gap makes recovery reprocess the batch
and double-count the window. This lesson seals it. The important thing to understand first is *why*
the crack is there at all, because it is not a Kafka quirk -- it is the same impossibility the
delivery-semantics part proved, and no amount of careful ordering removes it on its own.

## Exactly-once state is not exactly-once output

A stream processor can make its *internal* state exactly-once with nothing but replay: restore the
aggregate, rewind to the committed offset, read forward, and each record folds in exactly once
relative to the restored state. That is what checkpointing buys, and the earlier checkpointing module
built it. The problem is that the output is not internal. The moment the processor *emits* a partial
sum to `sums`, that emission is a side effect in another system, and no checkpoint or offset commit
spans both the emission and the acknowledgement. So after a crash the processor cannot know whether
the output it is about to re-emit already landed. It re-emits. The state was exactly-once; the output
was written twice.

There are exactly two cures, and a real pipeline usually uses both:

```mermaid
flowchart TB
  P["double-write<br/>on replay"] --> A
  P --> B
  A["atomic commit<br/>tie output + offset into one unit<br/>so a crash leaves both or neither"]
  B["idempotent sink<br/>key the write so a repeat<br/>overwrites instead of adding"]
  A --> E["exactly-once effect"]
  B --> E
```

The **atomic commit** removes the gap: output and acknowledgement land together or not at all, so
there is no in-between state for a crash to expose. The **idempotent sink** makes the gap harmless:
if the same result is written twice, the second write is keyed so it overwrites the first instead of
adding to it. Kafka gives you the atomic commit between topics with transactions, and you build the
idempotent sink yourself for anything that is not a Kafka topic. Use both and the pipeline is
exactly-once effect end to end.

## The idempotent producer, then the transaction

Kafka's exactly-once is two mechanisms stacked. The **idempotent producer**, turned on with
`enable.idempotence`, gives each producer a producer id and stamps every record with a sequence
number, so when a retried send arrives twice the broker recognizes the duplicate sequence and drops
it. That fixes the write path: a producer retry after a flaky ack no longer appends the record twice.
It is necessary but not sufficient, because it says nothing about the consumed offset.

The **transaction** is what ties the offset in. A transactional producer declares a
`transactional.id`, and around each batch the processor does four things: `begin_transaction`,
produce the output, `send_offsets_to_transaction` to fold the consumed input offsets into the same
transaction, and `commit_transaction`. The broker commits the produced messages and the offset
advance as one atomic unit. A crash before the commit aborts the whole thing -- the output is marked
aborted and the offset never advances -- so recovery rewinds and reprocesses with nothing left
behind.

```mermaid
sequenceDiagram
  participant C as Consumer (readings)
  participant X as Transactional producer
  participant B as Broker
  X->>B: begin_transaction
  C->>X: batch of records
  X->>B: produce partial sums to sums
  X->>B: send_offsets_to_transaction (readings offsets)
  X->>B: commit_transaction
  Note over B: output + offsets committed atomically
  Note over B: a crash before commit aborts both
```

The processor from the last lesson already has this path; the `transactional=True` branch is the four
steps above. Turning it on is a flag:

```console runnable
$ docker exec app python /app/pipe.py process tx=1
Error response from daemon: No such container: app
```

The one subtle line is `send_offsets_to_transaction(c.position(c.assignment()), c.consumer_group_metadata())`.
It does not commit the offsets the ordinary way; it hands them to the *producer* so they commit
inside the transaction, with the output, under the same atomic marker. That is the whole trick: the
acknowledgement of the input and the production of the output become one write.

## read_committed carries the guarantee to the sink

A transaction on the producer side is only half the story. The output messages are physically in the
`sums` log the instant they are produced, before the transaction commits, and an aborted
transaction's messages stay in the log forever with an abort marker beside them. So the downstream
consumer has to be told to respect the markers. That is `isolation.level`:

- `read_uncommitted` returns every message in offset order, including those from transactions that
  were aborted or never committed. It is the default, and it is wrong for a transactional pipeline.
- `read_committed` returns only messages from committed transactions, skipping aborted ones and
  refusing to read past an open transaction until it resolves. The sink sees the committed output and
  nothing else.

Prove it. Plant an aborted write into `sums` -- a transaction that produces `ghost:9 = 999` and then
aborts -- then run the clean transactional pipeline, then read the sink both ways. First produce the
input, plant the ghost, and process transactionally:

```console runnable
$ docker exec app python /app/pipe.py produce
Error response from daemon: No such container: app
$ docker exec app python /app/pipe.py abort
Error response from daemon: No such container: app
$ docker exec app python /app/pipe.py process tx=1
Error response from daemon: No such container: app
```

A `read_committed` sink ignores the aborted ghost and reports the true total, 130:

```console runnable
$ docker exec app python /app/pipe.py sink iso=read_committed
Error response from daemon: No such container: app
```

A `read_uncommitted` sink over the very same log sees the ghost and reports 1129, the true total plus
the 999 from a transaction that never committed:

```console runnable
$ docker exec app python /app/pipe.py sink iso=read_uncommitted
Error response from daemon: No such container: app
```

Two reads of one log, two different answers, and the difference is a single config line. This is the
mechanism that makes the next lesson's crash recovery work: when the processor dies mid-transaction,
its half-written output sits in `sums` marked aborted, and the `read_committed` sink steps over it as
if it were never there. The atomic commit on the write side and `read_committed` on the read side are
two ends of the same guarantee.

## The idempotent sink, for everything outside Kafka

Transactions solve the topic-to-topic case because both ends are Kafka and can share a transaction.
The moment your sink is a database, a cache or a ledger, there is no transaction that spans Kafka and
that other system, and you are back to a dual-write with a gap. The cure there is the second one: make
the sink **idempotent** by keying the write on something deterministic.

In this pipeline the natural key is the window. If the processor emitted the *running total* for a
window rather than a per-batch increment, the sink could do a keyed upsert -- `SET total[window] =
value` -- and a replayed message would overwrite the window with the same number instead of adding to
it. Replaying `b:2 = 100` ten times still leaves `b:2 = 100`. The deterministic key is what makes the
repeat a no-op; a random id generated per attempt would defeat it, because the retry would carry a new
id and look like a new write. This is the sink-path twin of the idempotent producer: both deduplicate
a repeat by recognizing a key it has already seen.

The pipeline here uses transactions with an additive sink because both ends are Kafka topics, which is
the cleaner guarantee when you can get it. Reach for the idempotent keyed sink when the final write
leaves Kafka and no shared transaction is available -- the transactional-outbox and two-phase-commit
sinks from earlier modules are both this idea, arranged for two stores that cannot share a commit.

```console runnable
$ docker rm -f app broker
```

```quiz
id: eo-state-vs-output
question: "A stream processor checkpoints its state and recovers by replaying from the last offset. Why is its output still not exactly-once?"
options:
  - text: "Emitting output is a side effect in another system that no checkpoint or offset commit spans, so after a crash the processor re-emits output it already produced -- the state is exactly-once, the output is written twice"
    correct: true
  - text: "Checkpoints are lossy, so some state is always wrong after recovery"
    correct: false
  - text: "Replay is nondeterministic, so the recovered state differs from the original"
    correct: false
  - text: "The output topic has a shorter retention than the input, so old output is lost"
    correct: false
explain: "Replay makes the internal aggregate exactly-once: restore state, rewind, read forward, each record folds in once. But the emission to the output topic happened outside that loop, and nothing ties the emission to the offset advance. So recovery reprocesses the records between the last checkpoint and the crash and emits their output again. Exactly-once state and exactly-once output are different claims, and closing the gap needs an atomic commit, an idempotent sink, or both."
```

```quiz
id: eo-send-offsets
question: "In the transactional loop, what does send_offsets_to_transaction do that an ordinary offset commit does not?"
options:
  - text: "It folds the consumed input offsets into the producer's transaction, so the offset advance commits atomically with the produced output -- both or neither"
    correct: true
  - text: "It commits the offsets faster by batching them"
    correct: false
  - text: "It resets the consumer to the earliest offset before committing"
    correct: false
  - text: "It disables the consumer's own offset tracking permanently"
    correct: false
explain: "An ordinary commit advances the consumed offset as its own separate step, which is exactly the gap that lets a crash double-count. send_offsets_to_transaction hands the offsets to the transactional producer instead, so they are written under the same transaction marker as the output. commit_transaction then makes the output and the offset advance land together, and an abort rolls both back. That single atomic unit is what turns consume-process-produce into an exactly-once loop."
```

```quiz
id: eo-isolation
question: "Why does a transactional pipeline need the downstream consumer set to read_committed?"
options:
  - text: "A transaction's output is physically in the log before it commits, and an aborted transaction's messages stay in the log with an abort marker; read_committed skips them, while the default read_uncommitted would hand the sink output that was never committed"
    correct: true
  - text: "read_committed is faster because it reads fewer partitions"
    correct: false
  - text: "Without it the consumer cannot join a consumer group"
    correct: false
  - text: "read_committed compresses the messages, saving disk"
    correct: false
explain: "The producer-side transaction is only half the guarantee. Messages are written to the log as they are produced, so an aborted or still-open transaction leaves records sitting in the log. read_uncommitted, the default, returns them; the sink would add output from a transaction that never committed. read_committed returns only committed messages and will not read past an open transaction until it resolves, so the sink sees exactly the output the processor committed. The experiment showed this as 130 versus 1129 over the same log."
```

```quiz
id: eo-idempotent-sink
question: "Your sink is a database, not a Kafka topic, so no transaction spans Kafka and the database. How do you still get exactly-once effect?"
options:
  - text: "Make the write idempotent by keying it on something deterministic -- a window id -- and upserting, so a replayed result overwrites with the same value instead of adding"
    correct: true
  - text: "Use read_committed on the consumer; that alone makes the database write exactly-once"
    correct: false
  - text: "Generate a fresh random id per write attempt so each write is unique"
    correct: false
  - text: "There is no way; exactly-once is impossible once the sink leaves Kafka"
    correct: false
explain: "read_committed guarantees the message reaches the sink exactly once from Kafka's side, but the act of applying it to the database is a separate side effect with its own gap. Keying the write on a deterministic value -- the window -- and upserting makes a repeat a no-op: the same window overwrites with the same number. A random per-attempt id defeats this, because the retry looks like a new write. This is the idempotent-sink cure, and the transactional outbox and two-phase-commit sinks are the same idea for two stores that cannot share a commit."
```

## Practice

```task
id: xk-prove-isolation
title: "Make it transactional and prove the isolation"
goal: |
  The setup has started a single-node Kafka broker `broker`, created the `readings` and `sums`
  topics, and brought up an `app` container in the broker's namespace with `confluent-kafka` and the
  pipeline's `pipe.py` in place. The `pipe.py` here has the transactional processor path and an
  `abort` subcommand that produces `ghost:9 = 999` inside a transaction and then aborts it.

  Run the pipeline transactionally with an aborted ghost write in the log, then read the sink two ways
  and write two files into `/home/learner/lab/eos`:

  1. `committed.txt`: one line, the `TOTAL` from a `read_committed` sink.
  2. `uncommitted.txt`: one line, the `TOTAL` from a `read_uncommitted` sink over the same log.

  The order is: produce, abort (plant the ghost), process with `tx=1`, then sink each way. The
  committed total is the ground truth 130; the uncommitted total is 130 plus the 999 the aborted
  transaction wrote but never committed.
folder: /home/learner/lab/eos
hints:
  - "`docker exec app python /app/pipe.py abort` plants the aborted ghost:9=999 into sums before you process."
  - "`process tx=1` runs the transactional path; the sink takes `iso=read_committed` or `iso=read_uncommitted`."
  - "Each sink overwrites result.txt, so grep the TOTAL out into its file before running the other sink."
checks:
  - name: "a read_committed sink ignores the aborted ghost"
    run: cd /home/learner/lab/eos && test -s committed.txt && cat committed.txt
    expect: "TOTAL 130"
  - name: "a read_uncommitted sink over the same log sees it"
    run: cd /home/learner/lab/eos && test -s uncommitted.txt && cat uncommitted.txt
    expect: "TOTAL 1129"
solution: |
  cd /home/learner/lab/eos
  docker exec app python /app/pipe.py produce
  docker exec app python /app/pipe.py abort
  docker exec app python /app/pipe.py process tx=1
  docker exec app python /app/pipe.py sink iso=read_committed
  grep '^TOTAL' result.txt > committed.txt
  docker exec app python /app/pipe.py sink iso=read_uncommitted
  grep '^TOTAL' result.txt > uncommitted.txt
setup: |
  mkdir -p /home/learner/lab/eos
  rm -f /home/learner/lab/eos/*.txt
  docker rm -f app broker >/dev/null 2>&1 || true
  docker run -d --name broker apache/kafka:3.8.0 >/dev/null
  wait-for --timeout 90 -- docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list
  docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --topic readings --partitions 1 --replication-factor 1 >/dev/null
  docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --topic sums --partitions 1 --replication-factor 1 >/dev/null
  docker run -d --name app --network "container:broker" -v /home/learner/lab/eos:/app -w /app python:3.12-slim tail -f /dev/null >/dev/null
  wait-for --timeout 60 -- docker exec app pip install -q confluent-kafka
  cat > /home/learner/lab/eos/pipe.py <<'PY'
  import sys, os
  from confluent_kafka import Producer, Consumer

  BROKER = "localhost:9092"
  WINDOW = 10
  INPUT, OUTPUT = "readings", "sums"
  RESULT = "/app/result.txt"

  RECORDS = [
      ("a", 1, 5), ("a", 3, 5), ("b", 2, 10), ("a", 11, 1),
      ("b", 13, 2), ("a", 12, 3), ("b", 21, 100), ("a", 22, 4),
  ]

  def produce():
      p = Producer({"bootstrap.servers": BROKER})
      for key, ts, amt in RECORDS:
          p.produce(INPUT, key=key, value="%d %d" % (ts, amt))
      p.flush()
      print("produced %d records" % len(RECORDS))

  def process(transactional=False, crash_at=0, batch=3):
      pconf = {"bootstrap.servers": BROKER}
      if transactional:
          pconf["transactional.id"] = "eos-proc"
          pconf["enable.idempotence"] = True
      p = Producer(pconf)
      if transactional:
          p.init_transactions()
      c = Consumer({"bootstrap.servers": BROKER, "group.id": "eos-proc",
                    "auto.offset.reset": "earliest", "enable.auto.commit": False,
              "session.timeout.ms": 6000, "heartbeat.interval.ms": 2000})
      c.subscribe([INPUT])
      n = 0
      while True:
          msgs, idle = [], 0
          while len(msgs) < batch and idle < 20:
              m = c.poll(1.0)
              if m is None:
                  idle += 1
              elif not m.error():
                  idle = 0
                  msgs.append(m)
          if not msgs:
              break
          n += 1
          if transactional:
              p.begin_transaction()
          sums = {}
          for m in msgs:
              ts, amt = m.value().decode().split()
              w = int(ts) // WINDOW
              key = "%s:%d" % (m.key().decode(), w)
              sums[key] = sums.get(key, 0) + int(amt)
          for key, v in sums.items():
              p.produce(OUTPUT, key=key, value=str(v))
          p.flush()
          if crash_at == n:
              print("CRASH mid-batch %d (output written, not committed)" % n)
              os._exit(1)
          if transactional:
              p.send_offsets_to_transaction(c.position(c.assignment()),
                                            c.consumer_group_metadata())
              p.commit_transaction()
          else:
              c.commit(asynchronous=False)
          print("batch %d committed: %s" % (n, sums))
      c.close()
      print("processor done")

  def sink(isolation="read_committed"):
      c = Consumer({"bootstrap.servers": BROKER, "group.id": "sink-%d" % os.getpid(),
                    "auto.offset.reset": "earliest", "enable.auto.commit": False,
                    "isolation.level": isolation})
      c.subscribe([OUTPUT])
      totals, idle = {}, 0
      while idle < 8:
          m = c.poll(1.0)
          if m is None:
              idle += 1
          elif not m.error():
              idle = 0
              key = m.key().decode()
              totals[key] = totals.get(key, 0) + int(m.value().decode())
      c.close()
      with open(RESULT, "w") as f:
          for key in sorted(totals):
              f.write("%s %d\n" % (key, totals[key]))
          f.write("TOTAL %d\n" % sum(totals.values()))
      print(open(RESULT).read(), end="")

  def abort():
      p = Producer({"bootstrap.servers": BROKER, "transactional.id": "ghost",
                    "enable.idempotence": True})
      p.init_transactions()
      p.begin_transaction()
      p.produce(OUTPUT, key="ghost:9", value="999")
      p.flush()
      p.abort_transaction()
      print("aborted ghost:9=999 into %s" % OUTPUT)

  if __name__ == "__main__":
      cmd = sys.argv[1]
      args = dict(a.split("=", 1) for a in sys.argv[2:] if "=" in a)
      if cmd == "produce":
          produce()
      elif cmd == "process":
          process(transactional=args.get("tx") == "1", crash_at=int(args.get("crash", 0)))
      elif cmd == "sink":
          sink(isolation=args.get("iso", "read_committed"))
      elif cmd == "abort":
          abort()
  PY
```
