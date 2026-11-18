---
id: batching-and-linger
title: Batching and linger.ms
summary: "A batch closes when it reaches batch.size bytes or when it has waited linger.ms, whichever comes first. Since Kafka 4.0 linger.ms defaults to 5 ms, not 0. Measure what each setting does to requests and latency, see batch.size cap a batch and 0 turn batching off, and learn what buffer.memory and max.block.ms do when the producer outruns the broker."
minutes: 40
objectives:
  - Say what closes a batch, and what `batch.size` and `linger.ms` each bound
  - Know the 4.4 defaults (`batch.size` 16384, `linger.ms` 5) and why `linger.ms` changed from 0 in 4.0
  - Measure the effect of `linger.ms` and `batch.size` with `kafka-producer-perf-test.sh` and producer metrics
  - Explain `buffer.memory` and `max.block.ms`, and the two errors they lead to
  - Keep `delivery.timeout.ms` at least `linger.ms` plus `request.timeout.ms`
sources:
  - title: "Producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "KafkaProducer (Javadoc)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/producer/KafkaProducer.html
  - title: "Design: the producer"
    url: https://kafka.apache.org/44/design/design/#the-producer
  - title: "Monitoring: producer metrics"
    url: https://kafka.apache.org/44/operations/monitoring/
---

## What closes a batch

The record accumulator keeps one open batch per partition. The sender thread takes a batch when it is **ready**, and a batch is ready when the first of these happens:

- it holds **`batch.size`** bytes (default **16384**), or the next record does not fit;
- it has waited **`linger.ms`** milliseconds since it was created (default **5**);
- the application calls `flush()` or `close()`, which make every batch ready at once;
- memory is short and other sends are waiting for it.

The [producer configs](https://kafka.apache.org/44/configuration/producer-configs/) put the first two together: "once we get batch.size worth of records for a partition it will be sent immediately regardless of this setting, however if we have fewer than this many bytes accumulated for this partition we will 'linger' for the specified time waiting for more records to show up."

So `batch.size` is an upper bound on a batch's size and `linger.ms` an upper bound on how long it waits. Neither is a target: under light load a batch leaves with one record after 5 ms; under heavy load it fills long before.

## batch.size

"This configuration controls the default batch size in bytes. No attempt will be made to batch records larger than this size." Three more lines of the doc matter in practice:

- A record bigger than `batch.size` is not refused; it goes in a batch of its own. The hard limit on a record is `max.request.size` (the fifth lesson).
- "a batch size of zero will disable batching entirely": every record becomes its own batch.
- "we will always allocate a buffer of the specified batch size in anticipation of additional records." A producer writing to many partitions holds one such buffer per partition with data, so a large `batch.size` costs memory.

A request to a broker carries one batch per partition, so `batch.size` is per partition, not per request. `max.request.size` caps the request.

## linger.ms

`linger.ms` "can be thought of as analogous to Nagle's algorithm in TCP": rather than sending a record at once, the producer waits a little in case more come. It is the setting that trades latency for fewer, larger requests.

**The default changed in Kafka 4.0, from 0 to 5.** The docs give the reason: "the efficiency gains from larger batches typically result in similar or lower producer latency despite the increased linger." With 0, a busy producer sends many tiny requests, each with its own overhead on the client and the broker, and the queue behind them grows; 5 ms of waiting lets requests carry more and often ends with lower latency overall. Older guides that say "linger.ms defaults to 0" are describing Kafka 3.x and earlier.

Two notes from the docs:

- `linger.ms=0` does not mean no batching. "records that arrive close together in time will generally batch together even with linger.ms=0" ([Javadoc](https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/producer/KafkaProducer.html)): while a request is in flight, new records pile into the next batch.
- "broker backpressure can result in a higher effective linger time than this setting": if all in-flight slots are taken, ready batches wait anyway.

## Measuring linger.ms

To see `linger.ms` at work the producer must not be flooding the broker, or batches fill on size alone. `--throughput 2000` caps the perf test at 2000 records a second, one every half millisecond. Run it three times with `linger.ms` at 0, 5 and 50, and keep the summary line and two metrics:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic linger --partitions 1
Created topic linger.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic linger --num-records 10000 --record-size 100 --throughput 2000 --command-property linger.ms=0 --print-metrics | grep -E 'records sent,.*50th|^producer-metrics:(records-per-request-avg|request-rate):'
10000 records sent, 1998.800720 records/sec (0.19 MB/sec), 14.03 ms avg latency, 540.00 ms max latency, 1 ms 50th, 127 ms 95th, 162 ms 99th, 169 ms 99.9th.
producer-metrics:records-per-request-avg:{client-id=perf-producer-client}                   : 6.046
producer-metrics:request-rate:{client-id=perf-producer-client}                              : 47.655

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic linger --num-records 10000 --record-size 100 --throughput 2000 --command-property linger.ms=5 --print-metrics | grep -E 'records sent,.*50th|^producer-metrics:(records-per-request-avg|request-rate):'
10000 records sent, 1998.401279 records/sec (0.19 MB/sec), 5.89 ms avg latency, 355.00 ms max latency, 5 ms 50th, 13 ms 95th, 21 ms 99th, 24 ms 99.9th.
producer-metrics:records-per-request-avg:{client-id=perf-producer-client}                   : 16.750
producer-metrics:request-rate:{client-id=perf-producer-client}                              : 17.291

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic linger --num-records 10000 --record-size 100 --throughput 2000 --command-property linger.ms=50 --print-metrics | grep -E 'records sent,.*50th|^producer-metrics:(records-per-request-avg|request-rate):'
10000 records sent, 1998.401279 records/sec (0.19 MB/sec), 29.25 ms avg latency, 215.00 ms max latency, 28 ms 50th, 54 ms 95th, 58 ms 99th, 64 ms 99.9th.
producer-metrics:records-per-request-avg:{client-id=perf-producer-client}                   : 108.696
producer-metrics:request-rate:{client-id=perf-producer-client}                              : 2.754
```

The grep keeps the final summary (the one line with `50th` in it; the run also prints a progress line every five seconds without percentiles) and two metrics. Your numbers will differ; the direction will not:

- **`records-per-request-avg`** went from about 6 to 17 to 109. At 2000 records a second, 50 ms of lingering gathers about 100 records, as the arithmetic says. The smaller lingers gather more than the arithmetic's 0 and 10, because the perf test's throttle does not space records evenly: it sends a burst, then sleeps to get back under the cap, and a burst lands in one batch. Even `linger.ms=0` batched six records a request, the effect the Javadoc describes: records that arrive while a request is in flight wait for the next one.
- **`request-rate`** fell by the same factor, 47.7 to 17.3 to 2.8. It is not requests per second of this run: Kafka's rate metrics divide by at least their sample window, 30 seconds by default (`metrics.sample.window.ms`), so a five-second run reads low. Compare the three runs with each other. Fewer requests is less work for the broker, which matters most when many producers share it.
- **Latency.** The median rose with the linger, 1 ms, 5 ms, 28 ms: a record that opens a batch waits the full linger, the last one in waits almost nothing. The average tells the other half of the story: `linger.ms=0` averaged 14.03 ms with a 95th percentile of 127 ms, worse than `linger.ms=5` at 5.89 ms and 13 ms, because six-record requests queued up behind each other. That is the reason Kafka 4.0 moved the default from 0 to 5. One run on a shared machine is noisy, so rerun before trusting a single pair of numbers.

Throughput is the same in all three because the cap set it. Where `linger.ms` pays is a busy cluster: with thousands of producers, ten times fewer requests is the difference between a broker that keeps up and one that does not.

## Measuring batch.size

Now the opposite case: no throughput cap, so batches fill on size. With `batch.size=1024`, batches cannot pass 1 KB:

```console runnable
$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic linger --num-records 50000 --record-size 100 --throughput -1 --command-property batch.size=1024 --print-metrics | grep -E 'records sent,.*50th|^producer-metrics:(batch-size-avg|records-per-request-avg):'
50000 records sent, 24606.299213 records/sec (2.35 MB/sec), 986.39 ms avg latency, 1481.00 ms max latency, 1021 ms 50th, 1413 ms 95th, 1476 ms 99th, 1481 ms 99.9th.
producer-metrics:batch-size-avg:{client-id=perf-producer-client}                            : 933.000
producer-metrics:records-per-request-avg:{client-id=perf-producer-client}                   : 8.000
```

Each batch holds 8 records: a 61-byte batch header plus 8 records of about 109 bytes (100 of value plus per-record overhead) is the 933 bytes of `batch-size-avg`, and a ninth record would pass 1024. The run reached about half the rate of the first lesson's run with the default 16384, and its records waited about a second on average, because every 8 records cost a request. On one partition, one batch is one request.

## Turning batching off

`batch.size=0` makes every record its own batch, whatever `linger.ms` says. Send ten records with a long linger and look at the log:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic nobatch --partitions 1
Created topic nobatch.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic nobatch --num-records 10 --record-size 100 --throughput -1 --command-property batch.size=0 linger.ms=1000
10 records sent, 40.983607 records/sec (0.00 MB/sec), 39.10 ms avg latency, 231.00 ms max latency, 18 ms 50th, 231 ms 95th, 231 ms 99th, 231 ms 99.9th.

$ kafka-dump-log.sh --files /var/lib/kafka/data/nobatch-0/00000000000000000000.log | grep -c '^baseOffset'
10
```

Ten batches for ten records, despite the one-second linger, and no record waited for it: the max latency is 231 ms, the first send's wait for metadata, and the median 18 ms. With `batch.size=0` each batch gets a buffer just large enough for its one record, so it is full, and ready, as soon as that record is in. With only 10 records the 95th, 99th and 99.9th percentiles are all the slowest record. The price is one batch, and on one partition one request, per record: the slowest way to send, as `--sync` was.

## buffer.memory and max.block.ms

All batches share one pool of memory, **`buffer.memory`**, 33554432 bytes (32 MiB) by default: "The total bytes of memory the producer can use to buffer records waiting to be sent to the server. If records are sent faster than they can be delivered to the server the producer will block for max.block.ms after which it will fail with an exception."

So when the producer outruns the brokers, `send()` stops returning at once. It waits for memory for up to **`max.block.ms`**, 60000 ms by default, and then fails with `BufferExhaustedException`. `max.block.ms` also bounds the wait for metadata in `send()` (the first lesson's step 2), and for `partitionsFor()` and the transaction calls. The metric `bufferpool-wait-time-ns-total` counts the time sends spent waiting for memory, and `buffer-available-bytes` how much is free.

A record larger than the whole pool can never fit, so the producer refuses it at once. Give the perf test a pool of 100000 bytes and records of 200000:

```console runnable
$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic linger --num-records 1 --record-size 200000 --throughput -1 --command-property buffer.memory=100000 2>&1 | grep -E 'Exception|records sent'
org.apache.kafka.common.errors.RecordTooLargeException: The message is 200087 bytes when serialized which is larger than the total memory buffer you have configured with the buffer.memory configuration.
0 records sent, 0.000000 records/sec (0.00 MB/sec), NaN ms avg latency, 0.00 ms max latency, 0 ms 50th, 0 ms 95th, 0 ms 99th, 0 ms 99.9th.
```

- **`2>&1`** sends the error, which the perf test prints to standard error with its stack trace, into the pipe, and the grep keeps the exception line and the summary.
- **`200087 bytes`** is the producer's upper-bound estimate of the record's size in a batch: the 200000-byte value plus the most a record header and a batch header can take.
- **`0 records sent`** and **`NaN ms avg latency`**: nothing was acknowledged, so the average divides by zero.

The record never reached the accumulator. The same check refuses a record larger than `max.request.size`, which the fifth lesson uses.

## Timeouts that must agree

`linger.ms` adds to how long a record can take, and one more setting bounds the total. **`delivery.timeout.ms`** (default 120000, two minutes) is "an upper bound on the time to report success or failure after a call to `send()` returns", covering the time in the accumulator, the wait for the broker and any retries. The docs require that it "be greater than or equal to the sum of `request.timeout.ms` and `linger.ms`". With the defaults that is 120000 against 30000 + 5. If you raise `linger.ms` a lot, check this sum; [[delivery-guarantees]] covers the retry side.

## Choosing values

| Goal | Settings to try |
| --- | --- |
| Lowest latency per record | `linger.ms=0`, default `batch.size` |
| Default balance | leave `linger.ms=5`, `batch.size=16384` |
| High throughput, fewer requests | `linger.ms` 10 to 100, `batch.size` 65536 to 1048576, with compression (next lesson) |
| Many partitions, little memory | keep `batch.size` modest; it is allocated per partition with data |

Measure with the perf test on your own records and network, at your real rate. The numbers above came from one broker on the same machine, where a request costs almost nothing.

```mistakes
- **Believing `linger.ms` defaults to 0.** That was Kafka 3.x and earlier. Since 4.0 it is 5.
- **Raising `batch.size` alone.** Under light load batches leave on `linger.ms` long before they fill, so a larger `batch.size` changes nothing.
- **Setting `batch.size=0` for low latency.** It turns batching off and costs a request per record; `linger.ms=0` is the setting for low latency.
- **Measuring `linger.ms` without a throughput cap.** Batches then fill on size, and the linger never matters.
- **Raising `linger.ms` without checking `delivery.timeout.ms`.** It must be at least `linger.ms` plus `request.timeout.ms`.
- **A huge `batch.size` with thousands of partitions.** One buffer per partition with data adds up.
```

## Practice

```quiz
id: bl-closes
question: With batch.size=16384 and linger.ms=5, when does a batch with 2 KB of records leave, if no more records come?
options:
  - When it reaches 16384 bytes
  - Immediately
  - text: After it has waited 5 ms
    correct: true
  - Never, until flush()
explain: Whichever bound is reached first; here the linger.
```

```quiz
id: bl-default
question: What is linger.ms's default in Kafka 4.4?
options:
  - "0"
  - "1"
  - text: "5"
    correct: true
  - "100"
explain: It changed from 0 to 5 in 4.0.
```

```quiz
id: bl-big-record
question: batch.size is 16384 and a 50 KB record is sent. max.request.size is the default 1048576. What happens?
options:
  - It is refused with RecordTooLargeException
  - It is split across four batches
  - text: It is sent in a batch of its own
    correct: true
  - It waits for batch.size to grow
explain: batch.size only stops batching; max.request.size is the hard limit.
```

```quiz
id: bl-buffer
question: The brokers are slow and buffer.memory is full. What does send() do?
options:
  - Drops the record silently
  - Returns at once with an error
  - text: Blocks for up to max.block.ms waiting for memory, then fails with BufferExhaustedException
    correct: true
  - Writes the record to disk
explain: buffer-available-bytes and bufferpool-wait-time-ns-total show it happening.
```

```quiz
id: bl-measure
question: Why did the linger.ms comparison cap the perf test at 2000 records a second?
options:
  - The broker cannot take more
  - text: Without a cap, batches fill on batch.size and linger.ms never comes into play
    correct: true
  - linger.ms only works with a cap
  - To keep the topic small
explain: linger.ms matters when records arrive slower than batches fill.
```

```task
id: bl-one-batch
title: Three hundred records, one batch
goal: |
  With `kafka-producer-perf-test.sh`, send 300 records of 100 bytes to the topic `bulk` (one partition) so that all 300 are in a single batch in the log. With the default settings they take at least two.
setup: |
  @include shared/fresh-topic.sh
  fresh_topic bulk --partitions 1
hints:
  - "300 records of about 110 bytes are about 33 KB, more than the default `batch.size`."
  - "Raise `batch.size` to 65536, and give the batch time to fill with a long `linger.ms`, such as 1000."
  - "`--command-property batch.size=65536 linger.ms=1000`"
checks:
  - name: the log holds one batch of 300 records
    run: |
      d=$(kafka-dump-log.sh --files /var/lib/kafka/data/bulk-0/00000000000000000000.log 2>/dev/null)
      echo "$d" | grep -c '^baseOffset'
      echo "$d" | grep -c '^baseOffset.* count: 300 '
    expect: |
      1
      1
    within: 20
solution: |
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic bulk --num-records 300 --record-size 100 --throughput -1 --command-property batch.size=65536 linger.ms=1000
```

```task
id: bl-no-batching
title: Batching off
goal: |
  With `kafka-producer-perf-test.sh`, send 12 records of 50 bytes to the topic `singles` (one partition) with batching turned off, so the log holds 12 batches of one record each.
setup: |
  @include shared/fresh-topic.sh
  fresh_topic singles --partitions 1
hints:
  - "A `batch.size` of zero disables batching."
checks:
  - name: the log holds twelve one-record batches
    run: |
      d=$(kafka-dump-log.sh --files /var/lib/kafka/data/singles-0/00000000000000000000.log 2>/dev/null)
      echo "$d" | grep -c '^baseOffset'
      echo "$d" | grep -c '^baseOffset.* count: 1 '
    expect: |
      12
      12
    within: 20
solution: |
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic singles --num-records 12 --record-size 50 --throughput -1 --command-property batch.size=0
```
