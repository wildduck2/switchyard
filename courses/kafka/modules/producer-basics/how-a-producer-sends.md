---
id: how-a-producer-sends
title: How a producer sends
summary: "send() does not send. It serializes the record, picks a partition, and appends it to a batch in the record accumulator, then returns. A background sender thread drains full or expired batches, groups them by broker, and keeps up to five requests in flight per connection. See it in the log with kafka-dump-log.sh and measure it with kafka-producer-perf-test.sh."
minutes: 40
objectives:
  - "Trace a record through `send()`: interceptors, metadata, serializers, partitioner, size check, accumulator"
  - Explain the record accumulator, batches per partition, the sender thread and in-flight requests
  - See batches on disk with `kafka-dump-log.sh` and read each field of a batch line
  - Compare the console producer's batching with `--sync`, which sends one record at a time
  - Run `kafka-producer-perf-test.sh` and read its summary line and its `--print-metrics` output
sources:
  - title: "Design: the producer"
    url: https://kafka.apache.org/44/design/design/#the-producer
  - title: "Producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "KafkaProducer (Javadoc)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/producer/KafkaProducer.html
  - title: "Message format"
    url: https://kafka.apache.org/44/implementation/message-format/
  - title: "Monitoring: producer metrics"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "KafkaProducer.java (the send path, 4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/producer/KafkaProducer.java
  - title: "ProducerPerformance.java (the source of kafka-producer-perf-test.sh, 4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ProducerPerformance.java
---

## send() only queues

[[first-steps]] wrote records with the console producer and they appeared in the topic. What happened in between is the subject of this module, because nearly every producer setting is about that gap.

The Javadoc puts it in one line: "The `send()` method is asynchronous. When called, it adds the record to a buffer of pending record sends and immediately returns. This allows the producer to batch together individual records for efficiency" ([KafkaProducer](https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/producer/KafkaProducer.html)). The design page gives the reason: "the Kafka producer will attempt to accumulate data in memory and to send out larger batches in a single request", trading "a small amount of additional latency" for throughput ([design](https://kafka.apache.org/44/design/design/#the-producer)).

A producer is two things working side by side:

- **The application thread**, the one that calls `send()`. It prepares the record and drops it into a buffer.
- **The sender thread**, a background I/O thread named `kafka-producer-network-thread | <client.id>`. It takes batches out of the buffer, turns them into requests and sends them to the brokers.

## The path of one record

Here is what `send()` does, in order, in the 4.4 Java client ([KafkaProducer.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/producer/KafkaProducer.java)):

```text
application thread                                   sender thread
------------------                                   -------------
send(record)
  1. interceptors (onSend)
  2. wait for topic metadata      (max.block.ms)
  3. key.serializer, value.serializer -> bytes
  4. partitioner -> partition number
  5. size check                   (max.request.size, buffer.memory)
  6. append to the record accumulator
       topic-partition 0: [batch][batch]
       topic-partition 1: [batch]          ---->  7. drain ready batches,
       topic-partition 2: [batch]                    one request per broker
  return a Future                                 8. up to 5 requests in flight
                                                     per connection
                                                  9. response: complete the
                                                     Future, run the callback,
                                                     or retry
```

1. **Interceptors** (`interceptor.classes`, none by default) can look at or change the record first.
2. **Metadata.** The producer must know the topic's partitions and their leaders. The first send to a topic waits for that, up to `max.block.ms` (60000 ms by default).
3. **Serializers** turn the key and the value into bytes. Kafka itself only ever sees bytes. The fifth lesson covers them.
4. **The partitioner** picks the partition, from the key's hash if there is a key. The fourth lesson covers it.
5. **The size check** refuses a record larger than `max.request.size` (1048576 bytes) or larger than the whole buffer, `buffer.memory`.
6. **The record accumulator** keeps, for every partition, a queue of **batches**. The record is appended to the newest batch of its partition, or starts a new one. Memory for batches comes from a pool of `buffer.memory` bytes (32 MiB by default).
7. **The sender thread** drains batches that are ready: full (`batch.size`), or older than `linger.ms`. It groups them by the broker that leads each partition, so one produce request to a broker carries one batch for each of its partitions that has data.
8. **In-flight requests.** Up to `max.in.flight.requests.per.connection` (5) requests per broker connection can be waiting for a reply at once.
9. **The response** completes each record's `Future` and runs its callback with the record's offset, or with an error. A retriable error sends the batch again ([[delivery-guarantees]]).

Two consequences are worth holding on to:

- **The unit that travels and the unit that is stored is the batch, not the record.** A batch goes over the wire as it was built, and the broker appends it to the log as one unit, as [the message format](https://kafka.apache.org/44/implementation/message-format/) says: "Messages (aka Records) are always written in batches."
- **A `send()` that returned has not been delivered.** Until the callback runs, the record may sit in memory. A producer that exits without `flush()` or `close()` loses what is still queued.

## Seeing batches on disk

The broker writes batches into the partition's log segment, a file under the data directory `/var/lib/kafka/data`. `kafka-dump-log.sh` prints a segment batch by batch. [[the-log-on-disk]] covers it in full; here it is a way to see what the producer built.

Create a one-partition topic, then send five lines with the console producer:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic sends --partitions 1
Created topic sends.

$ printf 'one\ntwo\nthree\nfour\nfive\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic sends

$ kafka-dump-log.sh --files /var/lib/kafka/data/sends-0/00000000000000000000.log
Dumping /var/lib/kafka/data/sends-0/00000000000000000000.log
Log starting offset: 0
baseOffset: 0 lastOffset: 4 count: 5 baseSequence: 0 lastSequence: 4 producerId: 0 producerEpoch: 0 partitionLeaderEpoch: 0 isTransactional: false isControl: false deleteHorizonMs: OptionalLong.empty position: 0 CreateTime: 1794675335787 size: 115 magic: 2 compresscodec: none crc: 469045495 isvalid: true
```

The console producer prints nothing when its input is a pipe. The broker runs as the learner, so the data directory and its segments are yours to read. `--files` names the segment to dump; the tool prints which file it dumps and the offset the segment starts at, then one line per batch.

One line, one batch: all five records went in a single batch. The line's fields:

| Field | Here | Meaning |
| --- | --- | --- |
| `baseOffset`, `lastOffset` | 0, 4 | the offsets of the batch's first and last record |
| `count` | 5 | records in the batch |
| `baseSequence`, `lastSequence` | 0, 4 | the producer's sequence numbers for those records, used to drop duplicates ([[delivery-guarantees]]) |
| `producerId`, `producerEpoch` | 0, 0 | the id the broker gave this producer, because idempotence is on by default |
| `partitionLeaderEpoch` | 0 | which leader term wrote the batch ([[replication-and-isr]]) |
| `isTransactional`, `isControl` | false, false | part of a transaction, or a transaction marker ([[transactions-and-exactly-once]]) |
| `deleteHorizonMs` | empty | used by compaction ([[compaction-and-tables]]) |
| `position` | 0 | byte position of the batch in the file |
| `CreateTime` | 1794675335787 | the largest record timestamp in the batch, in Unix milliseconds; the word says the timestamps are the producer's create time |
| `size` | 115 | bytes the batch takes in the file: a 61-byte batch header and five records of about 11 bytes each |
| `magic` | 2 | the record format version; 2 is the only one Kafka 4 writes |
| `compresscodec` | none | the batch's compression (the third lesson) |
| `crc`, `isvalid` | ... | the checksum over the batch, and whether it matches |

Why one batch? The console producer sets `linger.ms` to 1000 unless told otherwise (its `--timeout` option, default 1000 ms), where a plain Java producer waits 5 ms, so its first batch waits up to a second for more records, and five lines arrive well within it.

## One record at a time: --sync

The console producer's `--sync` flag makes it call `send()` and then wait on the returned `Future` before reading the next line, which is what a program does when it writes `producer.send(record).get()`. Each record must be acknowledged before the next is queued, so no batch can hold more than one:

```console runnable
$ printf 'six\nseven\neight\nnine\nten\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic sends --sync

$ kafka-dump-log.sh --files /var/lib/kafka/data/sends-0/00000000000000000000.log | grep '^baseOffset' | cut -d' ' -f1-12
baseOffset: 0 lastOffset: 4 count: 5 baseSequence: 0 lastSequence: 4 producerId: 0
baseOffset: 5 lastOffset: 5 count: 1 baseSequence: 0 lastSequence: 0 producerId: 1
baseOffset: 6 lastOffset: 6 count: 1 baseSequence: 1 lastSequence: 1 producerId: 1
baseOffset: 7 lastOffset: 7 count: 1 baseSequence: 2 lastSequence: 2 producerId: 1
baseOffset: 8 lastOffset: 8 count: 1 baseSequence: 3 lastSequence: 3 producerId: 1
baseOffset: 9 lastOffset: 9 count: 1 baseSequence: 4 lastSequence: 4 producerId: 1
```

`grep '^baseOffset'` keeps only the batch lines, and `cut -d' ' -f1-12` keeps their first twelve space-separated words. Five more batches, one record each. The second run was a new producer, so the broker gave it a new `producerId`, and its sequence numbers start again at 0.

Each of those batches cost a full round trip: a request, a write, a reply. That is why a synchronous send per record is the slowest way to use Kafka, and why the default is to queue and batch.

## In-flight requests

The sender does not wait for one request's reply before sending the next. `max.in.flight.requests.per.connection` (default 5) is "the maximum number of unacknowledged requests the client will send on a single connection before blocking" ([producer configs](https://kafka.apache.org/44/configuration/producer-configs/)).

Several requests in flight raise the risk of reordering: if the first fails and is retried while the second succeeds, the second's records land first. The idempotent producer, on by default, prevents that, and it is why the limit is 5: "enabling idempotence requires the value of this configuration to be less than or equal to 5, because broker only retains at most 5 batches for each producer." [[delivery-guarantees]] takes this apart.

## Measuring: kafka-producer-perf-test.sh

`kafka-producer-perf-test.sh` is a producer that sends generated records as fast as it is allowed and reports throughput and latency. It is the tool this module uses to see what a setting does. Its options ([ProducerPerformance.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ProducerPerformance.java)):

| Option | Meaning |
| --- | --- |
| `--topic` | the topic to write to (required) |
| `--num-records` | how many records to send (required) |
| `--record-size N` | each value is N random uppercase letters; or `--payload-file` to pick random lines from a file, or `--payload-monotonic` for 0, 1, 2, ... |
| `--throughput` | a cap in records per second; `-1` means no cap (required) |
| `--command-property a=b c=d` | producer settings, as a space-separated list after one flag |
| `--command-config file` | producer settings from a file |
| `--print-metrics` | print every producer metric at the end |
| `--key-distribution`, `--record-key-range` | `none` (null keys, the default), `range` or `random` keys from 0 to the range |

Kafka 4.2 renamed `--producer-props` to `--command-property` and `--producer.config` to `--command-config`; the old names still work and print a deprecation note. Unlike the console producer's `--command-property`, which is repeated for each setting, the perf test's takes several settings after one flag.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic perf --partitions 1
Created topic perf.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic perf --num-records 50000 --record-size 100 --throughput -1
50000 records sent, 53022.269353 records/sec (5.06 MB/sec), 254.66 ms avg latency, 384.00 ms max latency, 290 ms 50th, 375 ms 95th, 379 ms 99th, 384 ms 99.9th.
```

The summary line reads:

- **`50000 records sent`**: records that were acknowledged. Failed sends are not counted.
- **`records/sec` and `MB/sec`**: over the whole run, from the first send to the last reply. MB here is 1024 x 1024 bytes of values.
- **`avg latency`, `max latency`**: from `send()` to the callback, per record. With no throughput cap the producer queues records much faster than the broker takes them, so most of this is time spent waiting in the accumulator.
- **`50th` to `99.9th`**: latency percentiles.

A run longer than five seconds also prints a progress line every five seconds (`--reporting-interval` changes that), in the same shape without the percentiles.

## The producer's own numbers

`--print-metrics` prints every metric the producer keeps, a few hundred lines. The ones that describe batching are in the group `producer-metrics` ([monitoring](https://kafka.apache.org/44/operations/monitoring/)):

```console runnable
$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic perf --num-records 50000 --record-size 100 --throughput -1 --print-metrics | grep -E 'records sent|^producer-metrics:(batch-size-avg|records-per-request-avg|record-queue-time-avg|requests-in-flight|request-latency-avg):'
50000 records sent, 51921.079958 records/sec (4.95 MB/sec), 157.80 ms avg latency, 299.00 ms max latency, 115 ms 50th, 290 ms 95th, 297 ms 99th, 299 ms 99.9th.
producer-metrics:batch-size-avg:{client-id=perf-producer-client}                            : 16269.189
producer-metrics:record-queue-time-avg:{client-id=perf-producer-client}                     : 147.911
producer-metrics:records-per-request-avg:{client-id=perf-producer-client}                   : 147.929
producer-metrics:request-latency-avg:{client-id=perf-producer-client}                       : 10.299
producer-metrics:requests-in-flight:{client-id=perf-producer-client}                        : 0.000
```

Each line is `group:name:{tags} : value`, with the names padded so the colons line up; `grep` keeps the summary line and these five out of a few hundred. The second run's summary differs from the first's (avg latency 157.80 ms instead of 254.66 ms): two identical runs on a shared machine rarely give the same numbers, which is why a measurement is worth repeating. The tag `client-id=perf-producer-client` is the perf test's default `client.id`.

- **`batch-size-avg`**: average bytes per batch. Close to 16384, the default `batch.size`, so batches filled up before `linger.ms` ran out: under full load the size limit is what closes a batch.
- **`record-queue-time-avg`**: average milliseconds a batch waited in the accumulator. Most of the latency above.
- **`records-per-request-avg`**: records per produce request. With one partition every request carries one batch, so this is also the records per batch: about 16269 bytes divided by about 110 bytes per record (100 bytes of value plus the record's own overhead) is about 148.
- **`request-latency-avg`**: milliseconds from sending a request to its reply, about 10 here on one local broker.
- **`requests-in-flight`**: requests waiting for a reply at the moment of printing; 0 at the end, as everything was flushed.

The broker answered each request in about 10 milliseconds, yet records waited about 150 on average: the bottleneck was the producer queueing faster than one connection can drain. The next lesson changes `batch.size` and `linger.ms` and watches these numbers move.

```mistakes
- **Treating a returned `send()` as delivered.** It is queued. Only the callback or the `Future` says it arrived.
- **Exiting without `flush()` or `close()`.** Records still in the accumulator are lost.
- **Calling `send().get()` for every record.** Every record becomes its own batch and its own round trip, as `--sync` showed.
- **Reading the perf test's latency as broker latency.** With `--throughput -1` most of it is queueing in the client; `request-latency-avg` is the broker's part.
- **Raising `max.in.flight.requests.per.connection` above 5.** Idempotence requires 5 or fewer; with a higher value and idempotence off, retries can reorder records.
```

## Practice

```quiz
id: hs-returns
question: What has happened when KafkaProducer.send() returns?
options:
  - The broker has written the record
  - All in-sync replicas have the record
  - text: The record is serialized, has a partition, and sits in a batch in the record accumulator
    correct: true
  - The record is on the network
explain: The sender thread sends it later. The callback or Future says when it arrived.
```

```quiz
id: hs-sender
question: Which thread turns batches into produce requests?
options:
  - The thread that called send()
  - text: The background sender thread, kafka-producer-network-thread
    correct: true
  - A thread on the broker
  - The partitioner
explain: The application thread only appends to the accumulator.
```

```quiz
id: hs-request
question: A producer has batches ready for partitions 0, 1 and 2 of one topic, and one broker leads all three. What does the sender send?
options:
  - Three requests, one per partition
  - text: One produce request carrying one batch for each partition
    correct: true
  - One batch holding all records of the three partitions
  - Nothing until linger.ms has passed for all three
explain: Batches are per partition; requests are per broker.
```

```quiz
id: hs-sync
question: Why did --sync give one batch per record?
options:
  - It turns batching off in the broker
  - It sets batch.size to 0
  - text: It waits for each record's acknowledgement before sending the next, so no batch ever holds more than one record
    correct: true
  - It uses a different serializer
explain: It is send().get() per record.
```

```task
id: hs-one-by-one
title: One record per batch
goal: |
  Write the five lines `a`, `b`, `c`, `d` and `e` to the topic `one-by-one` (one partition) so that each record is its own batch in the log.
setup: |
  @include shared/fresh-topic.sh
  fresh_topic one-by-one --partitions 1
hints:
  - "Pipe the lines into `kafka-console-producer.sh`."
  - "`--sync` waits for each record before sending the next."
checks:
  - name: the log holds five batches of one record each
    run: |
      d=$(kafka-dump-log.sh --files /var/lib/kafka/data/one-by-one-0/00000000000000000000.log 2>/dev/null)
      echo "$d" | grep -c '^baseOffset'
      echo "$d" | grep -c '^baseOffset.* count: 1 '
    expect: |
      5
      5
    within: 20
solution: |
  printf 'a\nb\nc\nd\ne\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic one-by-one --sync
```

```task
id: hs-perf
title: A measured run
goal: |
  Send exactly 2000 records of 200 bytes each to the topic `perf-a` with `kafka-producer-perf-test.sh`, with no throughput cap.
setup: |
  @include shared/fresh-topic.sh
  fresh_topic perf-a --partitions 1
hints:
  - "`--num-records`, `--record-size` and `--throughput` are all needed; `-1` means no cap."
checks:
  - name: perf-a holds 2000 records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic perf-a
    expect: "perf-a:0:2000"
    within: 20
solution: |
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic perf-a --num-records 2000 --record-size 200 --throughput -1
```
