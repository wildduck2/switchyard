---
id: the-pipeline
title: "The pipeline"
summary: "A stream pipeline is three jobs wearing one coat: a producer that puts events on a log, a stateful processor that reads the log and folds events into per-window aggregates, and a sink that materializes those aggregates where someone can read them. This capstone builds all three over a real single-node Kafka broker in KRaft mode, driven from a Python client that will grow transactions in the next lesson. You stamp each reading with an event-time and a key, aggregate it into tumbling windows in a consume-process-produce loop, and read the materialized totals back. The pipeline works end to end on a clean run, and the cracks it hides on a messy one are what the rest of the module is about."
minutes: 36
sandbox: { profile: linux, addons: [docker, docker-tools], nodes: 1 }
objectives:
  - "Lay out the three stages of a stream pipeline: a producer, a stateful windowed processor, and a sink"
  - "Run a single-node Kafka broker in KRaft mode and drive it from a transaction-capable client"
  - "Build a producer that stamps each event with an event-time and a routing key"
  - "Build a windowed processor as a consume-process-produce loop that aggregates per tumbling window"
  - "Materialize the aggregates in a sink and read the end-to-end result back against a known ground truth"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing"
    url: https://dataintensive.net/
  - title: "Apache Kafka documentation -- Design and the consume-process-produce loop"
    url: https://kafka.apache.org/documentation/#design
resources:
  - title: "Kafka: The Definitive Guide, 2nd ed -- Building Data Pipelines"
    url: https://www.confluent.io/resources/kafka-the-definitive-guide/
    kind: book
    note: "The producer, processor and sink as the three standard roles around a Kafka topic."
  - title: "confluent-kafka-python client"
    url: https://docs.confluent.io/kafka-clients/python/current/overview.html
    kind: reference
    note: "The Producer and Consumer used here; the same client grows transactions in the next lesson."
---

Every stream pipeline you will ever build is the same three jobs. Something *produces* events and
appends them to a log. Something *processes* that log, usually by folding a running aggregate over a
window of time. And something *sinks* the result somewhere a reader can see it: a database row, a
cache key, another topic. The log in the middle is Kafka, and the reason it is a log and not a queue
is the whole point of the earlier parts of this course -- a log is replayable, partitioned and
ordered within a partition, so a processor that falls over can rewind and read again.

This capstone builds the three jobs for real, over a real broker, and then spends two lessons making
the pipeline survive a crash without losing or doubling a single result. This first lesson is the
honest, naive version: it works perfectly on a clean run, and every place it can go wrong under a
restart is a crack we name now and seal later. Build the thing that works before you armor it.

```mermaid
flowchart LR
  G["producer<br/>stamps event-time + key"] -->|readings topic| P
  P["windowed processor<br/>consume-process-produce"] -->|sums topic| S
  S["sink<br/>materialize totals"] --> R[("result<br/>a reader can query")]
  subgraph Kafka
    direction LR
    T1[(readings)]
    T2[(sums)]
  end
```

## The event, and why it carries its own time

A reading in this pipeline is three fields: a **key** that decides which partition it lands in and
which aggregate it belongs to, an **event-time** that says when the thing actually happened, and an
**amount** to sum. The event-time is the field that makes this stream processing rather than
batch arithmetic. A record's timestamp is *when the event occurred*, not when Kafka received it or
when the processor got around to reading it -- those are processing-time, and they drift with load,
retries and replays. Windowing on event-time is the only way a replayed record lands in the same
window it landed in the first time, which is exactly the property a recovery needs. The
event-time-versus-processing-time distinction and watermarks got their own module earlier; here you
just rely on the result: a tumbling window of width ten, so a record's window is its event-time
divided by ten.

The pipeline aggregates a fixed, known set of eight readings so the right answer is a number you can
check. Grouped by key and by tumbling window of width ten, the correct per-window sums are:

```mermaid
flowchart TB
  subgraph w0["window 0 (event-time 0-9)"]
    a0["a: 5 + 5 = 10"]
    b0["b: 10"]
  end
  subgraph w1["window 1 (event-time 10-19)"]
    a1["a: 1 + 3 = 4"]
    b1["b: 2"]
  end
  subgraph w2["window 2 (event-time 20-29)"]
    a2["a: 4"]
    b2["b: 100"]
  end
```

Those six numbers sum to 130. Hold onto 130; it is the ground truth that every run in this module is
measured against.

## One broker, in KRaft mode

Kafka used to need a ZooKeeper ensemble beside it to hold cluster metadata. Modern Kafka runs that
metadata in its own internal Raft quorum -- **KRaft** -- so a single container is a complete, if
unreplicated, cluster: one node that is both the broker serving data and the controller holding the
metadata log. For a capstone on one machine that is exactly what you want.

```console runnable
$ docker rm -f broker >/dev/null 2>&1; true
$ docker run -d --name broker apache/kafka:3.8.0
4fd7e48c2d7fd93c0df3e4859c4391172cb38f5ec876bc605185da59a91e3804
```

The image boots a JVM, which is not instant, so do not sleep and hope -- **wait for readiness** with
a bounded poll that asks the broker to list its topics and gives up loudly if it never answers:

```console runnable
$ wait-for --timeout 90 -- docker exec broker /opt/kafka/bin/kafka-topics.sh \
    --bootstrap-server localhost:9092 --list
```

Every other Kafka lesson in this course drives the broker through `docker exec broker` against
`localhost:9092`, because the single-node image advertises itself as `localhost` and that address is
only correct from inside its own network namespace. The pipeline code is not a shell script, though;
it is a client program. So the trick is to run the client container **inside the broker's network
namespace** with `--network "container:broker"`, which lets the client reach the broker on
`localhost:9092` exactly as the shell tools do. Create the two topics first, with one partition each
for a result you can read in order, and a replication factor of one because there is only one node:

```console runnable
$ docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 \
    --create --topic readings --partitions 1 --replication-factor 1
Created topic readings.
$ docker exec broker /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 \
    --create --topic sums --partitions 1 --replication-factor 1
Created topic sums.
```

## The client, and the three subcommands

The producer, processor and sink are one small Python file with three subcommands. It uses
`confluent-kafka`, the client built on `librdkafka`, because it is the Python client with real
transaction support -- which this lesson does not touch yet, but the next lesson needs, and writing
the pipeline on the client that can grow into it saves a rewrite. Bring up an app container in the
broker's namespace, mount a lab directory into it, and install the client:

```console runnable
$ mkdir -p ~/lab/eos
$ docker run -d --name app --network "container:broker" \
    -v ~/lab/eos:/app -w /app python:3.12-slim tail -f /dev/null
Unable to find image 'python:3.12-slim' locally
3.12-slim: Pulling from library/python
70b4f81c82dc: Pull complete
0373269344dc: Pull complete
0ba3a3e89cd9: Pull complete
bdec8a8ca49a: Download complete
cf4b30a54e0f: Download complete
Digest: sha256:5e2bdb1b0d542d5039cffb8181c65930093949194a65c365dfb1b0fe13a4fa5b
Status: Downloaded newer image for python:3.12-slim
ce9d53c3063054508ec9e019a73a1fe403e3f3cae2a0010c95e297e263c70383
$ wait-for --timeout 60 -- docker exec app pip install -q confluent-kafka
```

Here is the whole pipeline. Read it once: the three jobs are the three functions, and they are
deliberately plain.

```python
import sys, os
from confluent_kafka import Producer, Consumer

BROKER = "localhost:9092"
WINDOW = 10
INPUT, OUTPUT = "readings", "sums"
RESULT = "/app/result.txt"

# key, event-time, amount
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
```

Three things in that code are the whole lesson. The producer sets a **key**, which is what pins every
`a` reading to one partition so its running sum is never split across partitions. The processor is a
**consume-process-produce loop**: it reads a batch from `readings`, folds each record into a
per-window sum, produces one aggregate per window to `sums`, and only then commits the input it
consumed. And the sink reads `sums` and **adds** the partial sums it finds, because the processor
emits one partial sum per batch per window and the sink is where the partials for a window meet.

Write it into the lab directory the app container mounts:

```console runnable
$ cat > ~/lab/eos/pipe.py <<'PY'
# ... the file above ...
PY
```

## Run the three jobs

Produce the eight readings onto `readings`:

```console runnable
$ docker exec app python /app/pipe.py produce
```

Run the processor. It reads `readings` in batches of three, aggregates each batch into per-window
partial sums, writes them to `sums`, and commits its input offsets:

```console runnable
$ docker exec app python /app/pipe.py process
```

Run the sink. It reads every partial sum from `sums` and materializes the per-window totals into
`result.txt`:

```console runnable
$ docker exec app python /app/pipe.py sink
```

On a clean run, the `TOTAL` line is 130 and the six per-window lines match the ground truth. The
pipeline works. That is the thing to build first and the thing to be suspicious of, because "works on
a clean run" is the weakest claim in distributed systems.

## The crack, named but not yet fixed

Look again at the processor's non-transactional path. It does two things that must happen together
and does them one after the other: it produces the output to `sums` and flushes it, and *then* it
commits the input offsets. Between those two steps the records are already in `sums` but the broker
still thinks the processor has not consumed them. If the processor dies in that gap, recovery rewinds
to the uncommitted offset, re-reads the same batch, and produces the same partial sums to `sums` a
second time. The sink adds them. The window is now counted twice.

That is the at-least-once double-write, and it is not a bug in this code -- it is the default
behavior of a consume-process-produce loop, the same impossibility from the delivery-semantics part
in stream-processing clothes. The output and the acknowledgement are two systems with a crash-sized
gap between them. The next lesson closes the gap with Kafka transactions and an idempotent sink; the
lesson after that kills the processor in exactly that gap and proves the fix holds on captured
evidence. For now, tear the pipeline down:

```console runnable
$ docker rm -f app broker
app
broker
```

```quiz
id: pl-three-jobs
question: "What are the three jobs a stream pipeline is always made of, in order?"
options:
  - text: "A producer that appends events to a log, a stateful processor that folds them into per-window aggregates, and a sink that materializes the result"
    correct: true
  - text: "A load balancer, a cache and a database"
    correct: false
  - text: "A leader, a set of followers and a client"
    correct: false
  - text: "An ingest buffer, a batch job run nightly and a report"
    correct: false
explain: "The producer puts events on the log, the processor reads the log and aggregates over windows, and the sink writes the aggregates where a reader can see them. The log in the middle is what makes the shape work under failure: it is replayable and ordered within a partition, so a processor that falls over rewinds and reads again rather than losing the events it had not finished with. A nightly batch job is the thing this shape replaces."
```

```quiz
id: pl-event-time
question: "Why does the processor window on each record's event-time rather than on the time it reads the record?"
options:
  - text: "Event-time is a property of the record, so a replayed record lands in the same window it did the first time; processing-time drifts with load, retries and replays"
    correct: true
  - text: "Processing-time is unavailable from a Kafka consumer"
    correct: false
  - text: "Event-time is always larger, so the windows are bigger and cheaper"
    correct: false
  - text: "They are the same number in a correctly configured cluster"
    correct: false
explain: "Recovery is the reason. If a crash forces the processor to re-read a batch, each record must fold into the same window it folded into before, or the aggregate changes depending on when the crash happened -- which is exactly the nondeterminism exactly-once is supposed to remove. Event-time is carried in the record and does not move, so a replay is deterministic. Processing-time moves every time the pipeline stalls or replays, so a window keyed on it would reshuffle on recovery."
```

```quiz
id: pl-namespace
question: "The single-node Kafka image advertises itself as localhost:9092. Why run the client container with --network \"container:broker\" instead of putting it on a normal user network?"
options:
  - text: "Sharing the broker's network namespace lets the client reach it on localhost:9092, the address the broker advertises; on a separate network the client would resolve the name but then be told to connect to its own localhost"
    correct: true
  - text: "A user network cannot carry TCP, only HTTP"
    correct: false
  - text: "It makes the client faster by skipping DNS"
    correct: false
  - text: "Kafka refuses connections from containers on user networks"
    correct: false
explain: "A Kafka client connects to a bootstrap address, then the broker hands back the advertised listener address for all further traffic. The single-node image advertises localhost:9092, which is only correct inside the broker's own namespace. Joining that namespace makes localhost:9092 mean the broker for the client too, so the advertised address works unchanged -- the same reason the course's shell lessons all run through docker exec on the broker. Reconfiguring advertised listeners is the alternative, and heavier."
```

```quiz
id: pl-crack
question: "In the non-transactional processor, what is the crack that a crash can open between producing to sums and committing the input offsets?"
options:
  - text: "The partial sums are already in sums but the offsets are not committed, so recovery re-reads the same batch, re-produces the same sums, and the sink adds the window twice"
    correct: true
  - text: "The offsets are committed but the sums are lost, so the window is dropped"
    correct: false
  - text: "Nothing: Kafka commits the produce and the offset atomically by default"
    correct: false
  - text: "The broker rejects the second produce because the keys already exist"
    correct: false
explain: "Produce-then-commit is two steps with a crash-sized gap. A crash after the produce and before the commit leaves the output written and the input apparently unconsumed, so recovery reprocesses the batch and emits its partial sums again. The sink, which adds partials, now counts that window twice. This is the at-least-once default of a consume-process-produce loop, not a coding mistake; the next lesson ties the produce and the offset commit into one transaction so a crash leaves both or neither."
```

## Practice

```task
id: xk-run-the-pipeline
title: "Run the pipeline end to end"
goal: |
  The setup has started a single-node Kafka broker named `broker`, created the `readings` and `sums`
  topics, and brought up an `app` container in the broker's network namespace with `confluent-kafka`
  installed and `/home/learner/lab/eos/pipe.py` in place (the file from this lesson).

  Run the three jobs in order and write two files into `/home/learner/lab/eos`:

  1. `total.txt`: one line, the `TOTAL` line from the sink's `result.txt`, and nothing else.
  2. `windows.txt`: the six per-window lines from `result.txt`, sorted, without the TOTAL line.

  The eight readings are fixed, so the correct total is 130 and the six windows are known. Produce,
  then process, then sink, then pull the two files out of `result.txt`.
folder: /home/learner/lab/eos
hints:
  - "`docker exec app python /app/pipe.py produce` then `process` then `sink`, in that order."
  - "The sink writes /home/learner/lab/eos/result.txt because /app is that directory mounted into the container."
  - "`grep '^TOTAL' result.txt > total.txt` and `grep -v '^TOTAL' result.txt | sort > windows.txt` split the file."
checks:
  - name: "the end-to-end total is the ground truth"
    run: cd /home/learner/lab/eos && test -s total.txt && cat total.txt
    expect: "TOTAL 130"
  - name: "the per-window totals are correct"
    run: cd /home/learner/lab/eos && test -s windows.txt && cat windows.txt
    expect: |
      a:0 10
      a:1 4
      a:2 4
      b:0 10
      b:1 2
      b:2 100
solution: |
  cd /home/learner/lab/eos
  docker exec app python /app/pipe.py produce
  docker exec app python /app/pipe.py process
  docker exec app python /app/pipe.py sink
  grep '^TOTAL' result.txt > total.txt
  grep -v '^TOTAL' result.txt | sort > windows.txt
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
```
