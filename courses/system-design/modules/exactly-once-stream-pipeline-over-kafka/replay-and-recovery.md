---
id: replay-and-recovery
title: "Replay and recovery"
summary: "This is the proof the whole capstone was building toward. You kill the processor in the exact gap that double-counts -- after it has produced a batch's output but before the commit -- and then restart it, twice over: once on the naive at-least-once pipeline and once on the transactional one. The at-least-once run reprocesses the crashed batch and the sink counts that window twice, so the total comes out inflated. The transactional run leaves the half-written output in the log marked aborted, resumes from the last committed offset, reprocesses cleanly, and the read_committed sink reports the exact ground truth. Because a crash is transient and timing-dependent, you capture the crash and the recovery as evidence and assert the exactly-once invariant on the record rather than on a live race."
minutes: 38
sandbox: { profile: linux, addons: [docker, docker-tools], nodes: 1 }
objectives:
  - "Kill the processor mid-transaction and show the aborted output in the log, invisible to a read_committed sink"
  - "Prove recovery lost nothing: the processor resumes from the last committed offset and reprocesses the uncommitted batch"
  - "Prove recovery doubled nothing: the final per-window totals equal the ground truth, not the inflated at-least-once result"
  - "Contrast the at-least-once pipeline, which double-counts the crashed batch, with the transactional one, which does not"
  - "Capture the crash and the recovery as evidence and assert the exactly-once invariant on the record, not on the live race"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (rebuilding state after a failure)"
    url: https://dataintensive.net/
  - title: "Exactly-Once Semantics Are Possible: Here's How Kafka Does It"
    url: https://www.confluent.io/blog/exactly-once-semantics-are-possible-heres-how-apache-kafka-does-it/
resources:
  - title: "Transactions in Apache Kafka (fencing on restart with the transactional.id)"
    url: https://www.confluent.io/blog/transactions-apache-kafka/
    kind: article
    note: "Why a restarted producer with the same transactional.id fences the dead one and aborts its open transaction."
---

Two lessons of building come down to one question: when the processor dies in the worst possible
instant, does the pipeline lose a result or double one? You have the fix in hand -- transactions on
the write side, `read_committed` on the read side -- and now you make a crash happen on purpose, in
the exact gap that does the damage, and measure what comes out the far end. First on the naive
pipeline, to see the damage, and then on the transactional one, to see it gone.

## The crash, placed on purpose

A real crash is a SIGKILL at an arbitrary instant, which is impossible to grade because the outcome
depends on where the bullet landed. So you place the crash deterministically, at the one point that
matters: the processor produces a batch's output to `sums`, flushes it, and then calls `os._exit(1)`
*before* it commits. That is the gap. The output is in the log; the input offset has not advanced.
Everything downstream of that line -- the offset commit, the transaction commit -- never runs. This
is the same discipline the checkpointing lessons used: capture the crash at a known offset rather
than racing a random kill, so the evidence is stable even though the moment was not.

The eight readings fall into three batches of three, three and two. The crash is set for batch 2,
whose records are the event-time-10-to-19 window: `a:1 = 1 + 3 = 4` and `b:1 = 2`. If recovery
double-counts, those two windows inflate; if it loses the batch, they vanish. Either way the total
moves off 130, and 130 is how you know it did neither.

```mermaid
stateDiagram-v2
  [*] --> Batch1
  Batch1 --> Batch2: committed (offset advances)
  Batch2 --> Crash: output produced, NOT committed
  Crash --> Recover: restart processor
  Recover --> Batch2b: resume from last committed offset
  Batch2b --> Batch3: committed
  Batch3 --> Done: read_committed sink = 130
  Done --> [*]
```

## At-least-once: the batch counts twice

Run the naive processor and crash it at batch 2. Batch 1 commits its offset the ordinary way; batch 2
produces its output to `sums` and then dies before committing the offset:

```console runnable
$ docker exec app python /app/pipe.py produce
Error response from daemon: No such container: app
$ docker exec app python /app/pipe.py process crash=2
Error response from daemon: No such container: app
```

The process exited non-zero, mid-stream, with batch 2's partial sums already in `sums` and the
consumer group's offset still pointing at the start of batch 2. Now restart it with no crash. It
resumes from the uncommitted offset, which means it reads batch 2 again -- and produces batch 2's
partial sums a second time -- before going on to batch 3:

```console runnable
$ docker exec app python /app/pipe.py process
Error response from daemon: No such container: app
```

Read the sink. Batch 2's windows have been added twice, so `a:1` is 8 instead of 4, `b:1` is 4
instead of 2, and the total is 136 instead of 130:

```console runnable
$ docker exec app python /app/pipe.py sink
Error response from daemon: No such container: app
```

Six extra, exactly the size of the batch the crash fell in. Nothing was lost -- at-least-once never
loses -- but a result was counted twice, which for a sum is just as wrong as losing one. Tear it down
and do it again with the armor on:

```console runnable
$ docker rm -f app broker
```

## Exactly-once: the batch counts once

Bring the broker and app back up, produce the same eight readings, and run the *transactional*
processor with the crash at batch 2. Batch 1 commits its output and offset together in one
transaction. Batch 2 produces its output inside an open transaction and then dies before
`commit_transaction` -- so the output is in the log but marked as part of a transaction that never
committed:

```console runnable
$ docker exec app python /app/pipe.py produce
Error response from daemon: No such container: app
$ docker exec app python /app/pipe.py process tx=1 crash=2
Error response from daemon: No such container: app
```

Restart the transactional processor. Its `init_transactions` call, with the same `transactional.id`,
**fences** the dead producer -- bumps the epoch so the old instance can never commit -- and aborts
its open transaction. The consumer group resumes from the last *committed* offset, which is the end
of batch 1, so it reprocesses batch 2 and then batch 3, committing each atomically:

```console runnable
$ docker exec app python /app/pipe.py process tx=1
Error response from daemon: No such container: app
```

Read the sink with `read_committed`. The aborted batch 2 output is still physically in the log, but
the sink steps over it, so batch 2's windows are counted exactly once -- from the clean reprocess --
and the total is 130:

```console runnable
$ docker exec app python /app/pipe.py sink iso=read_committed
Error response from daemon: No such container: app
```

That is the whole capstone in one number. The same crash, in the same place, on the same data: 136
without transactions, 130 with them. The difference is not that the transactional run avoided
reprocessing -- it reprocessed batch 2 exactly as the naive run did -- but that its first,
interrupted attempt left nothing a committed reader can see. Reprocessing is fine; it is
*uncommitted output surviving the reprocess* that doubles a result, and the transaction is what makes
the interrupted attempt vanish.

```console runnable
$ docker rm -f app broker
```

## Why you assert on captured evidence

Whether the crash lands before or after any particular internal step depends on timing, and the
recovery races the broker's fencing and offset bookkeeping. If a check tried to observe "the batch
was reprocessed exactly once" live, it would be grading a race. So the practice task uses the
course's evidence contract: it records the crash the moment it happens -- `cap crash batch=2` -- and
records the recovery when the restarted processor finishes -- `cap recovered batch=done` -- each as
one JSON line in `/tmp/evidence.jsonl`. Then it asserts the invariant over the stable record with
`assert-evidence`, and checks the final total against the ground truth once the dust has settled. The
moment was transient; the record of it is not.

```task
id: xk-prove-recovery
title: "Kill the processor and prove exactly-once on evidence"
goal: |
  The setup has started a single-node Kafka broker `broker`, created the `readings` and `sums`
  topics, and brought up an `app` container in the broker's namespace with `confluent-kafka` and the
  transactional `pipe.py` in place. The processor takes `crash=N` to exit mid-batch N, after
  producing that batch's output but before committing.

  Reproduce a mid-stream crash on the transactional pipeline and prove recovery lost and doubled
  nothing, capturing the transient moments as evidence:

  1. Produce the eight readings.
  2. Run the transactional processor with the crash set at batch 2 (`tx=1 crash=2`). It exits
     non-zero. Capture the event `crash` with field `batch=2` straight after.
  3. Restart the transactional processor with no crash (`tx=1`) so it fences the dead one, resumes
     from the last committed offset and finishes. Capture the event `recovered` with field
     `batch=done`.
  4. Read the sink with `iso=read_committed`, then split `result.txt` into `total.txt` (the TOTAL
     line) and `crashed-window.txt` (the two lines for the windows the crashed batch fed, `a:1` and
     `b:1`), sorted.

  The crashed batch fed windows `a:1` and `b:1`; exactly-once means they come out 4 and 2, and the
  total comes out 130 -- not the 136 the at-least-once pipeline gives.
folder: /home/learner/lab/eos
hints:
  - "`docker exec app python /app/pipe.py process tx=1 crash=2 ; cap crash batch=2` captures the crash whatever the exit status, because the semicolon runs cap regardless."
  - "After the restart finishes, `cap recovered batch=done` records the recovery; assert-evidence reads both back."
  - "`grep -E '^a:1|^b:1' result.txt | sort > crashed-window.txt` pulls the two windows the crashed batch fed."
checks:
  - name: "the crash was captured at batch 2"
    run: assert-evidence crash --where batch=2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the recovery was captured"
    run: assert-evidence recovered --where batch=done >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "recovery doubled nothing and lost nothing: the total is the ground truth"
    run: cd /home/learner/lab/eos && test -s total.txt && cat total.txt
    expect: "TOTAL 130"
  - name: "the crashed batch's windows are counted exactly once"
    run: cd /home/learner/lab/eos && test -s crashed-window.txt && cat crashed-window.txt
    expect: |
      a:1 4
      b:1 2
solution: |
  cd /home/learner/lab/eos
  docker exec app python /app/pipe.py produce
  docker exec app python /app/pipe.py process tx=1 crash=2 ; cap crash batch=2
  docker exec app python /app/pipe.py process tx=1 ; cap recovered batch=done
  docker exec app python /app/pipe.py sink iso=read_committed
  grep '^TOTAL' result.txt > total.txt
  grep -E '^a:1|^b:1' result.txt | sort > crashed-window.txt
setup: |
  mkdir -p /home/learner/lab/eos
  rm -f /home/learner/lab/eos/*.txt
  : > /tmp/evidence.jsonl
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

  if __name__ == "__main__":
      cmd = sys.argv[1]
      args = dict(a.split("=", 1) for a in sys.argv[2:] if "=" in a)
      if cmd == "produce":
          produce()
      elif cmd == "process":
          process(transactional=args.get("tx") == "1", crash_at=int(args.get("crash", 0)))
      elif cmd == "sink":
          sink(isolation=args.get("iso", "read_committed"))
  PY
  docker exec app python -c "from confluent_kafka import Producer; p=Producer({'bootstrap.servers':'localhost:9092','transactional.id':'warmup','enable.idempotence':True}); p.init_transactions(); p.begin_transaction(); p.commit_transaction()" >/dev/null 2>&1 || true
```

Exactly-once over Kafka is not one feature you switch on; it is three things working together, and
you built each of them. The idempotent producer deduplicates retries on the write path. The
transaction ties the produced output and the consumed offset into one atomic commit, so a crash
leaves both or neither. And `read_committed` on the downstream consumer refuses to show the sink any
output from a transaction that did not commit. Take any one away and the 130 becomes a 136 or a
124. Together they are the guarantee the capstone set out to prove: a stream pipeline that survives a
restart without losing or doubling a result.

```quiz
id: rr-where-crash
question: "Why is the crash placed deterministically after producing a batch's output but before committing, rather than as a random kill?"
options:
  - text: "That instant is the exact gap that double-counts, and placing it there makes the outcome reproducible and gradeable instead of depending on where a random kill landed"
    correct: true
  - text: "A random kill cannot be done in a container"
    correct: false
  - text: "Producing after committing would be faster"
    correct: false
  - text: "The broker only aborts transactions that were killed at that specific line"
    correct: false
explain: "Produce-then-commit is the gap the whole module is about: the output exists, the offset has not advanced. A SIGKILL at a random instant might land anywhere and would grade differently each run. Placing the exit right in that gap makes the failure the one that matters and makes it reproducible, so the evidence is stable. This is the same discipline the checkpointing lessons used -- cap the crash at a known point rather than race a random kill."
```

```quiz
id: rr-136
question: "On the at-least-once pipeline, the crash at batch 2 makes the total come out 136 instead of 130. What happened?"
options:
  - text: "Batch 2's output was produced and committed to the log, but its offset was not, so recovery reprocessed batch 2 and produced its windows a second time; the additive sink counted them twice"
    correct: true
  - text: "Batch 2 was lost, so the total is missing six"
    correct: false
  - text: "The broker duplicated every message on restart"
    correct: false
  - text: "read_committed added the aborted output to the committed output"
    correct: false
explain: "At-least-once never loses -- the offset stayed at the start of batch 2, so recovery re-read it. But in the non-transactional pipeline batch 2's output was already appended to sums with no transaction marker, so it was permanently visible. Reprocessing appended it again, and the additive sink summed both copies: a:1 became 8, b:1 became 4, and the total rose by the batch's six. For a sum, a double is as wrong as a loss."
```

```quiz
id: rr-fencing
question: "When the transactional processor restarts, what does init_transactions with the same transactional.id do to the dead instance's open transaction?"
options:
  - text: "It fences the dead producer by bumping the epoch so it can never commit, and aborts its open transaction, so the half-written batch-2 output is marked aborted and a read_committed sink skips it"
    correct: true
  - text: "It waits for the dead producer to come back and commit"
    correct: false
  - text: "It deletes the sums topic and starts over"
    correct: false
  - text: "It commits the dead producer's open transaction to avoid losing work"
    correct: false
explain: "The transactional.id is stable across restarts, which is what lets a new instance take over cleanly. init_transactions bumps the producer epoch, fencing any older instance of that id out of ever committing, and aborts whatever transaction it had open. So batch 2's interrupted output stays in the log marked aborted, the committed offset is still the end of batch 1, and recovery reprocesses batch 2 into a fresh committed transaction. The read_committed sink never sees the aborted copy."
```

```quiz
id: rr-three-parts
question: "Which combination delivers the exactly-once result, and what happens if you drop one piece?"
options:
  - text: "Idempotent producer plus transactional commit of output-with-offsets plus read_committed on the sink; drop any one and a crash can double or lose a result"
    correct: true
  - text: "read_committed alone is enough; the other two are optimizations"
    correct: false
  - text: "The idempotent producer alone guarantees exactly-once end to end"
    correct: false
  - text: "Transactions alone, with no consumer-side setting, deliver exactly-once to the sink"
    correct: false
explain: "The idempotent producer stops a retried send from appending twice on the write path. The transaction makes the output and the consumed offset commit as one unit, so recovery cannot leave committed output with an un-advanced offset or the reverse. read_committed stops the sink from reading output a transaction never committed. Drop the transaction and you have the 136 double; drop read_committed and the sink reads the aborted batch; drop idempotence and a producer retry duplicates within a batch. All three, together, give the 130."
```
