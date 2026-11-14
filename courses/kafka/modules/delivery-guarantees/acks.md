---
id: acks
title: "acks: what a send waits for"
summary: "acks is the producer setting that says when the leader may answer a produce request: at once (0), once it has written the batch itself (1), or once every in-sync replica has it (all). Each step trades latency for a smaller window in which an acknowledged record can still be lost. See the difference in the offsets the verifiable producer gets back, in the perf test's latency, and in the producer id the log records."
minutes: 35
objectives:
  - Say what the leader waits for under `acks=0`, `acks=1` and `acks=all`, and what each can lose
  - "Recall the replica words the setting depends on: leader, follower, ISR, committed, high watermark"
  - Read `kafka-verifiable-producer.sh` output and explain why `acks=0` returns offset -1
  - Measure what `acks` costs with `kafka-producer-perf-test.sh`, and say why one node hides most of it
  - Show in the log that `acks=0` or `acks=1` turns the idempotent producer off
sources:
  - title: "Design: replication"
    url: https://kafka.apache.org/44/design/design/#replication
  - title: "Design: availability and durability guarantees"
    url: https://kafka.apache.org/44/design/design/#availability-and-durability-guarantees
  - title: "Producer configs: acks, enable.idempotence"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "Design: persistence"
    url: https://kafka.apache.org/44/design/design/#persistence
  - title: "VerifiableProducer.java (the source of kafka-verifiable-producer.sh, 4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/VerifiableProducer.java
---

## The question a producer asks

[[producer-basics]] followed a record from `send()` into a batch and onto the wire. This module is about what comes back. A producer that sent a batch needs one answer: is it safe now, or must I keep it and try again? "Safe" depends on how many copies of the batch exist, so first the words for those copies. [[replication-and-isr]] takes them apart; here is what this module needs.

- **Replicas.** Each partition is stored on as many brokers as its replication factor. On the course's one node every topic has one replica; the three-node cluster in the third lesson gives a topic three.
- **Leader and followers.** One replica is the **leader**: producers write to it and consumers read from it. The others are **followers** that fetch from the leader and append what they get, in the same order.
- **ISR.** "The leader keeps track of the set of 'in sync' replicas, which is known as the ISR" ([design: replication](https://kafka.apache.org/44/design/design/#replication)). A follower that has not caught up with the leader's log end within `replica.lag.time.max.ms` (broker default 30000, 30 seconds) is dropped from it. The leader is always in its own ISR.
- **Committed.** "A message is considered committed only when all replicas in the in-sync replicas (ISR)" have it. The **high watermark** is the offset up to which records are committed.
- **What consumers see.** "Only committed messages are ever given out to the consumer." A record above the high watermark is in the leader's log but not yet readable.

The promise that follows: "a committed message will not be lost, as long as there is at least one in sync replica alive." `acks` decides how much of that the producer waits for before it is told "done".

## The three values

`acks` is "the number of acknowledgments the producer requires the leader to have received before considering a request complete" ([producer configs](https://kafka.apache.org/44/configuration/producer-configs/)). Its values are `0`, `1`, `all`, and `-1`, which means the same as `all`. The default has been `all` since Kafka 3.0; before that it was `1`.

| `acks` | The leader answers when | The reply carries | An acknowledged record is lost if |
| --- | --- | --- | --- |
| `0` | never; the producer does not wait for an answer | no offset (the client reports -1) | anything goes wrong: the request is dropped, the leader fails before writing, the batch is rejected |
| `1` | it has written the batch to its own log | the offset | the leader fails before any follower has copied the batch, and a follower becomes leader |
| `all` | every replica in the current ISR has the batch | the offset | every replica that had it is lost; how many that is depends on `min.insync.replicas` (the third lesson) |

The design page puts the replication side of the same table this way: the record "is committed asynchronously across the set of in-sync replicas if `acks=0`", "synchronously only on the leader if `acks=1`", and with `acks=all` "acknowledgement happens as soon as all the current in-sync replicas have received" it ([design: availability and durability](https://kafka.apache.org/44/design/design/#availability-and-durability-guarantees)).

Two things the table does not say:

- **`acks=0` does not mean nothing is written.** The broker still appends the batch and replicates it. The producer just never learns whether it did, so it cannot retry: `retries` has no effect under `acks=0`.
- **`acks` does not change what consumers see.** With any value, a consumer reads a record only once it is committed. `acks=1` tells the producer "written" earlier than consumers are told.

## Watching the answer: kafka-verifiable-producer.sh

The console producer prints nothing for a record that succeeds. `kafka-verifiable-producer.sh`, a test tool shipped in `bin/`, prints one JSON line for every acknowledgement, with the offset the broker gave the record. It writes the values `0`, `1`, `2`, ... so its output is easy to check. Create a topic and send three records with each `acks` value:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic acks-demo --partitions 1
Created topic acks-demo.

$ kafka-verifiable-producer.sh --bootstrap-server localhost:9092 --topic acks-demo --max-messages 3 --acks 0
{"timestamp":1794669776265,"name":"startup_complete"}
{"timestamp":1794669776476,"name":"producer_send_success","key":null,"value":"0","partition":0,"offset":-1,"topic":"acks-demo"}
{"timestamp":1794669776478,"name":"producer_send_success","key":null,"value":"1","partition":0,"offset":-1,"topic":"acks-demo"}
{"timestamp":1794669776478,"name":"producer_send_success","key":null,"value":"2","partition":0,"offset":-1,"topic":"acks-demo"}
{"timestamp":1794669776486,"name":"shutdown_complete"}
{"timestamp":1794669776487,"name":"tool_data","sent":3,"acked":3,"target_throughput":-1,"avg_throughput":13.45291479820628}
```

The lines, in order:

- **`startup_complete`**: the producer is built and about to send.
- **`producer_send_success`**: one per record whose callback reported success, with its `key` (null here), `value`, `topic`, `partition` and `offset`. Under `acks=0` the offset is **-1**: the producer config page says that with `acks=0` "the offset given back for each record will always be set to -1", since no reply came back to carry one. "Success" here only means the request left the client.
- **`shutdown_complete`**: the producer was closed after the last record.
- **`tool_data`**: totals. `sent` records handed to `send()`, `acked` callbacks that reported success, `target_throughput` the `--throughput` cap (-1, none), `avg_throughput` records per second over the run. Three records in a fraction of a second make that last number meaningless here.

The tool's options used here: `--topic`, `--max-messages` (how many to send, then stop; -1 sends until killed), and `--acks`, a number: 0, 1 or -1 for `all` (the default is -1). One thing it sets for itself: `retries=0` ([VerifiableProducer.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/VerifiableProducer.java)), so a failed send is reported, not retried, and the tool is never an idempotent producer, whatever `--acks` says. Now the other two values:

```console runnable
$ kafka-verifiable-producer.sh --bootstrap-server localhost:9092 --topic acks-demo --max-messages 3 --acks 1 | grep send_success
{"timestamp":1794669777815,"name":"producer_send_success","key":null,"value":"0","partition":0,"offset":3,"topic":"acks-demo"}
{"timestamp":1794669777817,"name":"producer_send_success","key":null,"value":"1","partition":0,"offset":4,"topic":"acks-demo"}
{"timestamp":1794669777817,"name":"producer_send_success","key":null,"value":"2","partition":0,"offset":5,"topic":"acks-demo"}

$ kafka-verifiable-producer.sh --bootstrap-server localhost:9092 --topic acks-demo --max-messages 3 --acks -1 | grep send_success
{"timestamp":1794669779121,"name":"producer_send_success","key":null,"value":"0","partition":0,"offset":6,"topic":"acks-demo"}
{"timestamp":1794669779123,"name":"producer_send_success","key":null,"value":"1","partition":0,"offset":7,"topic":"acks-demo"}
{"timestamp":1794669779123,"name":"producer_send_success","key":null,"value":"2","partition":0,"offset":8,"topic":"acks-demo"}
```

Now the replies carry offsets. They start at 3, which tells you the three `acks=0` records were written at offsets 0 to 2 after all; the producer just was not told. `grep send_success` keeps only the acknowledgement lines.

## What acks costs

Each step up adds a wait on the broker side. Try to measure it with the perf test from [[producer-basics]], 50,000 records of 100 bytes, once per value:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic acks-perf --partitions 1
Created topic acks-perf.

$ for a in 0 1 all; do echo "== acks=$a"; kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic acks-perf --num-records 50000 --record-size 100 --throughput -1 --command-property acks=$a | tail -1; done
== acks=0
50000 records sent, 67476.383266 records/sec (6.44 MB/sec), 152.48 ms avg latency, 210.00 ms max latency, 191 ms 50th, 208 ms 95th, 209 ms 99th, 210 ms 99.9th.
== acks=1
50000 records sent, 62578.222778 records/sec (5.97 MB/sec), 179.69 ms avg latency, 370.00 ms max latency, 191 ms 50th, 324 ms 95th, 369 ms 99th, 370 ms 99.9th.
== acks=all
50000 records sent, 75301.204819 records/sec (7.18 MB/sec), 239.31 ms avg latency, 335.00 ms max latency, 268 ms 50th, 322 ms 95th, 334 ms 99th, 335 ms 99.9th.
```

`--command-property acks=$a` sets the producer's `acks` for each run; `tail -1` keeps the summary line (a run longer than five seconds also prints progress lines). Each summary gives the records per second, the same in MB per second, and the latency from `send()` to the callback: average, maximum and percentiles.

The three runs show no clean ordering. `acks=all` had the highest throughput and the highest average latency, `acks=0` was not the fastest, and a second run would shuffle them again. That is the lesson of this block, not a failed measurement:

- **The latency here is mostly queueing.** `--throughput -1` hands all 50,000 records to `send()` as fast as it can, so most of them wait in the producer's buffer behind earlier batches. Hundreds of milliseconds of that wait swamp the fraction of a millisecond the broker's answer takes on the same machine.
- **One node has no followers to wait for.** The ISR is the leader alone, so "every in-sync replica has it" is reached the moment the leader writes the batch, and `acks=all` waits for exactly what `acks=1` waits for.
- **`acks=0` saves only the answer.** The producer still builds, batches and sends every record; it just does not wait for the reply. With the broker answering in well under a millisecond, there is little to save.
- **Short runs are noisy.** Each run starts a new JVM, which is still warming up for most of a one-second run.

On a real cluster the cost of `acks=all` is real: it also waits for the slowest in-sync follower's next fetch, usually a few milliseconds more on a local network, and more across racks or zones. It shows up in the 99th-percentile latency of a producer sending at a steady rate (`--throughput` set below what the cluster can take), not in a flat-out run like this one. Batching hides most of it from throughput: while one request waits for its followers, up to four more are in flight behind it.

## What acks=1 risks

`acks=1` loses a record in one specific race. The leader of partition 0 appends a batch at offset 100 and answers the producer. Before either follower fetches it, the leader's machine fails. The controller makes a follower the leader; its log ends at 99. The producer was told offset 100 was written, and offset 100 is gone. When the old leader comes back, it finds its log ahead of the new leader's and truncates it, so even its own copy is removed.

This lesson does not stage that race, because it depends on killing a broker inside a window of milliseconds. [[a-three-node-cluster]] kills leaders on purpose. The rule to take away: `acks=1` is safe against everything except the leader failing in the short window before followers catch up, and on a busy cluster that window is always open for some partition.

## What acks=all does not promise

`acks=all` waits for the **current** ISR, and the ISR shrinks when followers fall behind or brokers fail. If it shrinks to the leader alone, `acks=all` waits for exactly what `acks=1` waits for. The design page says it plainly: without a minimum, `acks=all` "succeeds once all current in-sync replicas" have the record, even if only one remains. The topic setting `min.insync.replicas` sets that minimum, and the third lesson shows it.

`acks=all` is also not a disk flush. Kafka writes "to a persistent log on the filesystem without necessarily flushing to disk" ([design: persistence](https://kafka.apache.org/44/design/design/#persistence)): the acknowledged batch is in the page cache of every ISR member, and the operating system writes it to disk later. Durability comes from copies on several machines, not from `fsync`. A power failure that takes out every replica at once can lose acknowledged records. The last lesson compares this with Redpanda, which flushes before it acknowledges.

## acks and idempotence

The idempotent producer, which the fourth lesson opens up, is on by default but needs `acks=all`. The config page: "Idempotence is enabled by default if no conflicting configurations are set." Set `acks=1` and you have set a conflicting configuration, so the producer turns idempotence off without a word. The log shows it. Send one batch with `acks=1` and one with the default:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic acks-pid --partitions 1
Created topic acks-pid.

$ printf 'a\nb\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic acks-pid --command-property acks=1

$ printf 'c\nd\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic acks-pid

$ kafka-dump-log.sh --files /var/lib/kafka/data/acks-pid-0/00000000000000000000.log | grep '^baseOffset' | cut -d' ' -f1-12
baseOffset: 0 lastOffset: 1 count: 2 baseSequence: -1 lastSequence: -1 producerId: -1
baseOffset: 2 lastOffset: 3 count: 2 baseSequence: 0 lastSequence: 1 producerId: 1
```

`cut -d' ' -f1-12` keeps the first twelve words of each batch line, the offsets, the count, the sequences and the producer id. The first batch has `producerId: -1` and sequences of -1: a producer without idempotence has no id and numbers nothing, so the broker has nothing to deduplicate with. The second batch, from a producer with the defaults, got an id from the broker and numbered its records 0 and 1.

Why id 1 and not 0? The node hands out ids in order, one per idempotent producer. The verifiable producer never asked for one, because of its `retries=0`, and neither did the `acks=0` and `acks=1` perf runs; the `acks=all` perf run was the first idempotent producer on this node and got 0. Your number depends on what ran before; what matters is -1 against a real id.

The node runs as the learner, so its data directory is readable without `sudo`.

The setting is also a warning sign in code review: `acks=1` "for speed" quietly gives up both the replication wait and duplicate protection.

```mistakes
- **Reading `acks=1` as "durable on one broker, so fine".** An acknowledged record is lost when the leader fails before a follower copies it.
- **Believing `acks=all` means "all replicas".** It means all replicas in the current ISR, which can be the leader alone. Pair it with `min.insync.replicas`.
- **Expecting `acks=0` to be retried.** The producer never hears of a failure, so it cannot retry. The offsets it reports are -1.
- **Setting `acks=1` and expecting idempotence.** It switches idempotence off, without an error unless `enable.idempotence=true` is also set explicitly.
- **Reading a flat-out perf run as the cost of `acks`.** With `--throughput -1` on one node, queueing in the producer dominates the latency; measure at a steady rate on a cluster.
- **Treating `acks=all` as a disk flush.** Kafka acknowledges from the page cache; replicas on other machines are the durability.
```

## Practice

```quiz
id: ak-zero-offset
question: A producer with acks=0 reports offset -1 for every record. Why?
options:
  - The records were not written
  - text: The broker sends no reply, so there is no offset to report
    correct: true
  - Offsets start at -1 on a new topic
  - The topic has no leader
explain: The records are usually written; the producer is simply never told where.
```

```quiz
id: ak-one-risk
question: With acks=1, which event can lose a record the producer was told was written?
options:
  - A consumer crashes before reading it
  - text: The leader fails before any follower has copied the batch, and a follower becomes leader
    correct: true
  - A follower falls out of the ISR
  - The producer is closed after the reply
explain: The new leader's log ends before the record, and the old leader truncates its copy when it returns.
```

```quiz
id: ak-all-current
question: A partition has three replicas, but two followers have fallen out of the ISR. min.insync.replicas is 1. What does acks=all wait for?
options:
  - All three replicas
  - Two replicas
  - text: The leader alone, since it is the whole ISR
    correct: true
  - Nothing; the write fails
explain: acks=all waits for the current ISR. Only min.insync.replicas can refuse the write.
```

```quiz
id: ak-consumers
question: A record is acknowledged under acks=1 but not yet copied to the followers. Can a consumer read it?
options:
  - Yes, as soon as the leader has it
  - text: No, consumers only get records below the high watermark, that is committed ones
    correct: true
  - Only a consumer with acks=1
  - Only from a follower
explain: '"Only committed messages are ever given out to the consumer."'
```

```quiz
id: ak-idem-off
question: A producer sets acks=1 and nothing else. What happens to idempotence?
options:
  - The producer fails to start
  - text: It is turned off without an error, since acks=1 conflicts with it
    correct: true
  - It stays on
  - acks is raised to all
explain: Only an explicit enable.idempotence=true turns the conflict into a ConfigException.
```

```task
id: ak-zero
title: Fire and forget
goal: |
  Send 10 records to the topic `metrics-raw` with `acks=0`, using `kafka-verifiable-producer.sh`. Then check that the topic holds them, and that no batch in the log carries a producer id: `acks=0` turns idempotence off (and this tool's own `retries=0` would too).
setup: |
  @include shared/topics.sh
  fresh_topic metrics-raw --partitions 1
hints:
  - "`kafka-verifiable-producer.sh --bootstrap-server localhost:9092 --topic metrics-raw --max-messages 10 --acks 0`"
  - "`kafka-dump-log.sh --files /var/lib/kafka/data/metrics-raw-0/00000000000000000000.log` shows the batches."
checks:
  - name: metrics-raw holds 10 records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic metrics-raw 2>/dev/null
    expect: "metrics-raw:0:10"
    within: 20
  - name: no batch has a producer id
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/metrics-raw-0/00000000000000000000.log 2>/dev/null | grep '^baseOffset' | grep -vc 'producerId: -1'
    expect: "0"
solution: |
  kafka-verifiable-producer.sh --bootstrap-server localhost:9092 --topic metrics-raw --max-messages 10 --acks 0
  kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic metrics-raw
```

```task
id: ak-contrast
title: Leader-only, then the default
goal: |
  Write three lines to the topic `clicks` with the console producer and `acks=1`. Then write three more with the producer's defaults. The log should show the first batch without a producer id and the last batch with one.
setup: |
  @include shared/topics.sh
  fresh_topic clicks --partitions 1
hints:
  - "`--command-property acks=1` on the first run, nothing on the second."
  - "Pipe the lines in with `printf 'x\\ny\\nz\\n' |` so the producer ends with its input."
checks:
  - name: clicks holds 6 records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic clicks 2>/dev/null
    expect: "clicks:0:6"
    within: 20
  - name: the first batch has no producer id
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/clicks-0/00000000000000000000.log 2>/dev/null | grep '^baseOffset' | head -1 | grep -o 'producerId: -\{0,1\}[0-9]*'
    expect: "producerId: -1"
  - name: the last batch has one
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/clicks-0/00000000000000000000.log 2>/dev/null | grep '^baseOffset' | tail -1 | grep -o 'producerId: -\{0,1\}[0-9]*'
    match: 'producerId: [0-9]+'
solution: |
  printf 'c1\nc2\nc3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic clicks --command-property acks=1
  printf 'c4\nc5\nc6\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic clicks
```
