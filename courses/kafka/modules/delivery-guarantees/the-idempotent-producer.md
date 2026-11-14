---
id: the-idempotent-producer
title: The idempotent producer
summary: "With idempotence on, the default since Kafka 3.0, the broker gives each producer an id and the producer numbers its records per partition. The leader keeps the last five batches of every producer and drops a retried copy instead of appending it twice, and refuses a batch that skips ahead, which keeps order with up to five requests in flight. See the ids and sequence numbers in the log, live with kafka-transactions.sh, and in the producer state snapshots, and learn where the guarantee ends."
minutes: 40
objectives:
  - Explain the producer id, the epoch and per-partition sequence numbers, and how the leader uses them to drop duplicates and keep order
  - State the requirements of `enable.idempotence` and why `max.in.flight.requests.per.connection` is capped at 5
  - Show what a conflicting setting does with and without an explicit `enable.idempotence=true`
  - Read producer ids and sequences with `kafka-dump-log.sh`, `kafka-transactions.sh describe-producers` and a `.snapshot` file
  - "Say where idempotence stops protecting: a new producer, another partition, an application resend, an expired producer id"
sources:
  - title: "Design: message delivery semantics"
    url: https://kafka.apache.org/44/design/design/#message-delivery-semantics
  - title: "Producer configs: enable.idempotence, max.in.flight.requests.per.connection"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "Broker configs: producer.id.expiration.ms"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Message format: record batch"
    url: https://kafka.apache.org/44/implementation/message-format/
resources:
  - title: "KIP-98: exactly once delivery and transactional messaging"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-98+-+Exactly+Once+Delivery+and+Transactional+Messaging
    kind: spec
    note: The design of producer ids, epochs and sequence numbers.
  - title: "KIP-679: producer will enable the strongest delivery guarantee by default"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-679%3A+Producer+will+enable+the+strongest+delivery+guarantee+by+default
    kind: spec
    note: Why Kafka 3.0 changed the defaults to acks=all and enable.idempotence=true.
---

## The problem it solves

The previous lessons left two ways for a retry to go wrong. A batch that was written but whose answer was lost gets written again: a **duplicate**. And a batch that failed while a later one in flight succeeded lands after it: a **reordering**. Both come from the same thing: the broker cannot tell one attempt from another.

Kafka 0.11 added the fix. In the design page's words, "the broker assigns each producer an ID and deduplicates messages using a sequence number that is sent by the producer along with every message" ([design: delivery semantics](https://kafka.apache.org/44/design/design/#message-delivery-semantics)). The config page states the result: with `enable.idempotence=true`, "the producer will ensure that exactly one copy of each message is written in the stream", and with it false, "producer retries due to broker failures, etc., may write duplicates of the retried message in the stream" ([producer configs](https://kafka.apache.org/44/configuration/producer-configs/)). Since Kafka 3.0 it is on by default.

## The three numbers

- **Producer id (PID).** When an idempotent producer starts, it asks a broker for an id, a 64-bit number unique in the cluster. Every batch it writes carries it.
- **Producer epoch.** A 16-bit number that goes with the id. A plain idempotent producer keeps epoch 0 and the client bumps it itself to recover from some errors; transactional producers use it to fence an older instance ([[transactions-and-exactly-once]]).
- **Sequence number.** Per partition, the producer numbers its records 0, 1, 2, .... A batch carries the sequence of its first record (`baseSequence`); the last is that plus the record count minus one. A retried batch carries the same numbers as the first attempt.

On the leader, for each producer id, the partition keeps the metadata of the **last five batches** it appended: their sequence ranges and offsets. A new batch is checked against it:

| The batch's sequence is | The leader |
| --- | --- |
| the next one after the last batch | appends it |
| the same as one of the last five batches | does not append it again, and answers with the offset of the copy it has; the client counts it a success |
| further ahead than the next one | refuses it with `OUT_OF_ORDER_SEQUENCE_NUMBER`: a batch before it is missing |

The third row is what keeps order. Back to the example from [[topics-partitions-and-offsets]]: batches A (sequence 0) and B (sequence 1) are in flight, and A fails. B arrives first, and the leader refuses it, since it expected 0. The producer resends A, then B, and they land in order. The config page: idempotence requires at most 5 requests in flight, "with message ordering preserved for any allowable value".

The five is also why **`max.in.flight.requests.per.connection` must be 5 or less**: "enabling idempotence requires the value of this configuration to be less than or equal to 5, because broker only retains at most 5 batches for each producer." With six in flight, a retry of the first could arrive when the leader no longer remembers it.

## The requirements

Idempotence needs three settings to agree with it ([producer configs](https://kafka.apache.org/44/configuration/producer-configs/)):

| Setting | Required | Default |
| --- | --- | --- |
| `acks` | `all` | `all` |
| `retries` | above 0 | 2147483647 |
| `max.in.flight.requests.per.connection` | at most 5 | 5 |

What happens on a conflict depends on whether you asked for idempotence yourself. "Idempotence is enabled by default if no conflicting configurations are set." If a conflict exists and `enable.idempotence` was not set, idempotence is silently turned off, which is what `acks=1` did in the first lesson. "If idempotence is explicitly enabled and conflicting configurations are set, a `ConfigException` is thrown":

```console runnable
$ printf 'x\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic nowhere --command-property enable.idempotence=true --command-property acks=1 2>&1 | grep ConfigException
org.apache.kafka.common.config.ConfigException: Must set acks to all in order to use the idempotent producer. Otherwise we cannot guarantee idempotence.

$ printf 'x\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic nowhere --command-property enable.idempotence=true --command-property max.in.flight.requests.per.connection=6 2>&1 | grep ConfigException
org.apache.kafka.common.config.ConfigException: To use the idempotent producer, max.in.flight.requests.per.connection must be set to at most 5. Current value is 6.
```

Both producers fail while they are being built, before they connect, so the topic `nowhere` does not need to exist. The console producer prints the whole stack trace of the exception and exits with status 1; `2>&1 | grep ConfigException` keeps its first line, the exception itself with the reason.

That is a good reason to set `enable.idempotence=true` explicitly in production code even though it is the default: a later change to `acks` then fails at startup instead of quietly removing the guarantee.

## The numbers in the log

Every batch on disk carries the producer id, epoch and sequences ([message format](https://kafka.apache.org/44/implementation/message-format/)). Send two runs of the console producer and one run of the perf test into a fresh topic:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic idem --partitions 1 --config segment.bytes=1048576
Created topic idem.

$ printf 'a\nb\nc\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic idem

$ printf 'd\ne\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic idem

$ kafka-dump-log.sh --files /var/lib/kafka/data/idem-0/00000000000000000000.log | grep '^baseOffset' | cut -d' ' -f1-14
baseOffset: 0 lastOffset: 2 count: 3 baseSequence: 0 lastSequence: 2 producerId: 0 producerEpoch: 0
baseOffset: 3 lastOffset: 4 count: 2 baseSequence: 0 lastSequence: 1 producerId: 1 producerEpoch: 0
```

`segment.bytes=1048576` makes segments 1 MiB, the smallest Kafka allows, so a later step can fill one. `cut -d' ' -f1-14` keeps the batch's offsets, count, sequences, producer id and epoch:

- **Two producer ids, 0 and 1.** Each run of the console producer is a new producer, so the broker gave each its own id. The numbers grow by one for each idempotent producer the cluster has handed an id to. The two refused producers above never got that far, so these were the first two on this node; yours depend on what ran before.
- **Sequences start at 0 for each.** The second producer's first record is sequence 0 again, because sequences count per producer id and partition.
- **Epoch 0.** Neither producer needed to bump it.

This is also why idempotence cannot catch an application that runs again: to the broker, the second run is a stranger.

## The numbers, live: kafka-transactions.sh describe-producers

The leader's table of producers can be asked for directly. `kafka-transactions.sh` is the tool for transactions, which the next module uses; its `describe-producers` command lists the active producers of one partition:

```console runnable
$ kafka-transactions.sh --bootstrap-server localhost:9092 describe-producers --topic idem --partition 0
ProducerId	ProducerEpoch	LatestCoordinatorEpoch	LastSequence	LastTimestamp	CurrentTransactionStartOffset	
0         	0            	-1                    	2           	1794677379820	None                         	
1         	0            	-1                    	1           	1794677381578	None                         	
```

- **`ProducerId`**, **`ProducerEpoch`**: as in the log.
- **`LastSequence`**: the sequence of the last record the leader appended for that producer; the next batch must start at one more.
- **`LastTimestamp`**: the timestamp of that producer's last batch, in Unix milliseconds. The broker uses it to expire idle producers.
- **`LatestCoordinatorEpoch`** and **`CurrentTransactionStartOffset`**: transaction state; -1 and `None` for a producer that never ran a transaction.

Both producers have exited, yet both are listed, with the same ids, epochs and last sequences as the log. The tool prints a trailing tab after each column, which is why the lines look ragged. The broker forgets a producer id only after **`producer.id.expiration.ms`**, by default 86400000 (one day) of no writes. The broker configs page adds that setting it the same as or higher than `delivery.timeout.ms` helps prevent an id expiring between a producer's retries, which would let a duplicate in.

## The numbers on disk: producer state snapshots

That table lives in the leader's memory. To rebuild it after a restart without reading the whole log, the broker writes it to a **producer state snapshot**, a file named after an offset with the extension `.snapshot`, each time it rolls to a new segment and when it shuts down cleanly. Fill the 1 MiB segment so it rolls, list the partition's directory, and dump the snapshot:

```console runnable
$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic idem --num-records 15000 --record-size 100 --throughput -1 | tail -1
15000 records sent, 20325.203252 records/sec (1.94 MB/sec), 124.32 ms avg latency, 274.00 ms max latency, 113 ms 50th, 217 ms 95th, 251 ms 99th, 253 ms 99.9th.

$ ls /var/lib/kafka/data/idem-0/
00000000000000000000.index	00000000000000009468.snapshot
00000000000000000000.log	00000000000000009468.timeindex
00000000000000000000.timeindex	leader-epoch-checkpoint
00000000000000009468.index	partition.metadata
00000000000000009468.log

$ kafka-dump-log.sh --files /var/lib/kafka/data/idem-0/*.snapshot
Dumping /var/lib/kafka/data/idem-0/00000000000000009468.snapshot
producerId: 0 producerEpoch: 0 coordinatorEpoch: -1 currentTxnFirstOffset: OptionalLong.empty lastTimestamp: 1794677379820 firstSequence: 0 lastSequence: 2 lastOffset: 2 offsetDelta: 2 timestamp: 1794677379820
producerId: 1 producerEpoch: 0 coordinatorEpoch: -1 currentTxnFirstOffset: OptionalLong.empty lastTimestamp: 1794677381578 firstSequence: 0 lastSequence: 1 lastOffset: 4 offsetDelta: 1 timestamp: 1794677381578
producerId: 2 producerEpoch: 0 coordinatorEpoch: -1 currentTxnFirstOffset: OptionalLong.empty lastTimestamp: 1794677386171 firstSequence: 9315 lastSequence: 9462 lastOffset: 9467 offsetDelta: 147 timestamp: 1794677386171
```

The perf test's last line is its summary: 15,000 records sent at about 20,000 a second, so in under a second, with the average and maximum time from `send()` to acknowledgement and the 50th to 99.9th percentiles of that time. The first lesson of this module reads the line in full. The directory shows what the run did to the partition:

- **Two segments.** `00000000000000000000` and `00000000000000009468` each have a `.log` (the records), an `.index` (offset to file position) and a `.timeindex` (timestamp to offset). The first segment filled its 1 MiB at offset 9467, so the broker rolled to a new one whose name is its first offset, 9468. Yours may roll at a slightly different offset.
- **`00000000000000009468.snapshot`**: the producer state as of offset 9468, written at the roll. Its name is the offset of the new segment, not of anything inside it.
- **`leader-epoch-checkpoint`** maps each leader epoch to its first offset, and **`partition.metadata`** holds the topic id; [[the-log-on-disk]] covers both.

`kafka-dump-log.sh` reads `.snapshot` files as well as `.log` and index files. The glob `*.snapshot` saves you typing an offset you cannot know before the run; the shell expands it to the one file there is. After a `Dumping <file>` line the tool prints one line per producer, with these fields ([DumpLogSegments.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/DumpLogSegments.java)):

- **`producerId`**, **`producerEpoch`**: the producer.
- **`coordinatorEpoch`**, **`currentTxnFirstOffset`**: transaction state, `-1` and `OptionalLong.empty` here: none of these producers ran a transaction.
- **`lastTimestamp`**: when it last wrote, the same value `describe-producers` showed as `LastTimestamp` for producers 0 and 1.
- **`firstSequence`**, **`lastSequence`**, **`lastOffset`**, **`offsetDelta`**: the last batch remembered for it: its first and last sequence, the offset of its last record, and the offset span of the batch (`lastSequence` minus `firstSequence`).
- **`timestamp`**: that batch's timestamp.

There are three lines: producers 0 and 1 from the console runs, with the same last sequences and offsets as the dump of the log, and the perf test, the third idempotent producer on the node, with id 2. The perf test's sequences run 5 behind its offsets, since the console producers wrote offsets 0 to 4 first: its last batch before the roll, 148 records, ends at offset 9467 with `lastSequence` 9462. On a restart the broker loads the newest snapshot and reads only the log after it.

## Where it stops

Idempotence is a promise about **one producer instance writing to one partition, while its id is remembered**. It does nothing for:

- **A new producer.** A restarted application gets a new id and starts its sequences at 0. If it resends what the old one may have written, the broker sees new records. That is exactly the case the two console runs above would be if their input had been the same.
- **An application resend.** If `send()` fails after the delivery timeout and the application calls `send()` again with the same record, that is a new record with a new sequence number, written a second time if the first attempt did land.
- **Several partitions at once.** Each partition checks its own sequences. Writing an order to `orders` and its payment to `payments` atomically needs a transaction ([[transactions-and-exactly-once]]).
- **The consumer.** Reading a record, acting on it and crashing before committing the offset processes it twice. That is [[consumer-patterns]].
- **An expired id.** A producer silent for longer than `producer.id.expiration.ms` is forgotten, along with its last five batches. The broker then accepts its next batch whatever its sequence, since it has nothing to compare it with, so a retry of a batch that was already written is appended again. The same happens when retention deletes the producer's last records.

```mistakes
- **Turning off idempotence for speed.** It costs a few bytes per batch and some memory on the broker, not throughput, and it is what keeps order with 5 requests in flight.
- **Relying on the default without setting it.** A later `acks=1` turns it off silently. Set `enable.idempotence=true` explicitly so a conflict fails at startup.
- **Expecting it to cover a restarted application.** The new instance has a new producer id; its resends are new records.
- **Raising `max.in.flight.requests.per.connection` above 5.** With idempotence on, the producer refuses; with it off, retries can reorder.
- **Reading "exactly one copy" as exactly-once processing.** It is about one producer's retries into one partition, nothing more.
```

## Practice

```quiz
id: ip-dedup
question: A batch with sequence numbers 10 to 14 is appended, but the answer is lost, and the producer resends it. What does the leader do?
options:
  - Appends it again with new offsets
  - text: Recognises the sequences among the last five batches and answers with the original offset, without appending
    correct: true
  - Refuses it with OUT_OF_ORDER_SEQUENCE_NUMBER
  - Asks the producer for a new id
explain: The client counts the answer as a success, and the log holds one copy.
```

```quiz
id: ip-five
question: Why must max.in.flight.requests.per.connection be at most 5 with idempotence?
options:
  - Brokers accept at most 5 connections per producer
  - text: The leader remembers only the last 5 batches of each producer, so a retry of an older one could not be checked
    correct: true
  - Sequence numbers wrap at 5
  - More would exceed max.request.size
explain: '"broker only retains at most 5 batches for each producer."'
```

```quiz
id: ip-order
question: Batches with sequences 0 and 1 are in flight to one partition. The first fails, the second arrives. What keeps them in order?
options:
  - The producer waits for each answer before sending the next
  - text: The leader refuses the batch starting at 1 with OUT_OF_ORDER_SEQUENCE_NUMBER until 0 has been appended
    correct: true
  - The leader sorts batches by sequence
  - The consumer reorders them
explain: The producer then resends 0 and 1 in order.
```

```quiz
id: ip-explicit
question: A producer sets enable.idempotence=true and acks=1. What happens?
options:
  - Idempotence is turned off silently
  - acks is raised to all
  - text: The producer fails to start with a ConfigException
    correct: true
  - It works with leader-only acknowledgements
explain: Explicitly asking for idempotence turns a conflict into an error.
```

```quiz
id: ip-restart
question: An application crashes after send() but before it learns the result, restarts, and sends the same record again. Does the idempotent producer prevent a duplicate?
options:
  - Yes, the sequence number is the same
  - text: No, the restarted producer has a new producer id, so the broker sees a new record
    correct: true
  - Yes, if the record has the same key
  - Only with acks=all
explain: Idempotence covers one producer instance's retries. Across restarts you need transactions or a dedup key the consumer checks.
```

```quiz
id: ip-expire
question: How long does a broker remember an idle producer id by default?
options:
  - 2 minutes, the delivery timeout
  - text: One day (producer.id.expiration.ms=86400000)
    correct: true
  - Until the segment is deleted
  - Forever
explain: After that the broker no longer has its sequences, so it cannot recognise a retried batch from it.
```

```task
id: ip-conflict
title: Fix a config that refuses to start
goal: |
  The file `~/lab/delivery/legacy.properties` asks for idempotence but sets `acks=1`, so a producer using it refuses to start. Fix the file so that it keeps `enable.idempotence=true`, then send the lines `r1`, `r2` and `r3` to the topic `legacy` with the console producer and `--command-config ~/lab/delivery/legacy.properties`.
setup: |
  @include shared/topics.sh
  fresh_topic legacy --partitions 1
  printf 'enable.idempotence=true\nacks=1\nlinger.ms=20\n' > /home/learner/lab/delivery/legacy.properties
folder: /home/learner/lab/delivery
hints:
  - "Idempotence needs `acks=all`."
  - "`sed -i 's/^acks=1$/acks=all/' ~/lab/delivery/legacy.properties` changes the line in place."
checks:
  - name: the file keeps idempotence and asks for all
    run: grep -E '^(acks|enable\.idempotence)=' /home/learner/lab/delivery/legacy.properties | sort
    match: 'acks=(all|-1)\nenable\.idempotence=true'
  - name: legacy holds three records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic legacy 2>/dev/null
    expect: "legacy:0:3"
    within: 20
  - name: they were written by an idempotent producer
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/legacy-0/00000000000000000000.log 2>/dev/null | grep '^baseOffset' | grep -c 'producerId: -1'
    expect: "0"
solution: |
  sed -i 's/^acks=1$/acks=all/' ~/lab/delivery/legacy.properties
  printf 'r1\nr2\nr3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic legacy --command-config ~/lab/delivery/legacy.properties
```

```task
id: ip-snapshot
title: Read a producer state snapshot
goal: |
  The topic `state` rolls a new segment every 1 MiB. Send 15000 records of 100 bytes to it with `kafka-producer-perf-test.sh`, so that the broker writes a producer state snapshot. Then write the producer id recorded in the newest `.snapshot` file in `/var/lib/kafka/data/state-0/` to `~/lab/delivery/pid.txt`, the number alone.
setup: |
  @include shared/topics.sh
  fresh_topic state --partitions 1 --config segment.bytes=1048576
  rm -f /home/learner/lab/delivery/pid.txt
folder: /home/learner/lab/delivery
hints:
  - "`ls /var/lib/kafka/data/state-0/` shows the `.snapshot` file once the segment has rolled."
  - "`kafka-dump-log.sh --files <file>.snapshot | grep -o 'producerId: [0-9]*'`, then keep the number."
checks:
  - name: a snapshot exists
    run: ls /var/lib/kafka/data/state-0/ | grep -c '\.snapshot$' | sed 's/^[1-9][0-9]*$/yes/'
    expect: "yes"
    within: 20
  - name: pid.txt holds the snapshot's producer id
    run: |
      s=$(ls /var/lib/kafka/data/state-0/*.snapshot | tail -1); p=$(kafka-dump-log.sh --files "$s" 2>/dev/null | grep -o 'producerId: [0-9]*' | tail -1 | cut -d' ' -f2); [ -n "$p" ] && [ "$p" = "$(tr -d ' \n' < /home/learner/lab/delivery/pid.txt)" ] && echo match
    expect: "match"
solution: |
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic state --num-records 15000 --record-size 100 --throughput -1
  kafka-dump-log.sh --files $(ls /var/lib/kafka/data/state-0/*.snapshot | tail -1) | grep -o 'producerId: [0-9]*' | tail -1 | cut -d' ' -f2 > ~/lab/delivery/pid.txt
```
