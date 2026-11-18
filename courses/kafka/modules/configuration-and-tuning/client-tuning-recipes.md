---
id: client-tuning-recipes
title: Client tuning recipes
summary: "Throughput, latency and durability pull client settings in different directions. Put the producer and consumer settings that earlier modules taught one at a time into profiles for each goal, keep each profile in a properties file, and measure them against each other with kafka-producer-perf-test.sh and kafka-consumer-perf-test.sh in runs made together, reading what changed rather than any single number."
minutes: 40
objectives:
  - Choose producer settings for a throughput, a low-latency and a durability profile, and say what each gives up
  - Choose consumer fetch settings (`fetch.min.bytes`, `fetch.max.wait.ms`, `max.partition.fetch.bytes`, `fetch.max.bytes`) and poll settings (`max.poll.records`, `max.poll.interval.ms`) for a workload
  - Keep a profile in a properties file and apply it with `--command-config`
  - Compare profiles with the perf tools in runs made together, using their summaries and `--print-metrics`
sources:
  - title: "Producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "Consumer configs"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "ProducerPerformance.java (kafka-producer-perf-test.sh), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ProducerPerformance.java
  - title: "ConsumerPerformance.java (kafka-consumer-perf-test.sh), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ConsumerPerformance.java
  - title: "Monitoring: producer and consumer fetch metrics"
    url: https://kafka.apache.org/44/operations/monitoring/
---

## Three goals, one set of knobs

Earlier modules taught the client settings one at a time and showed each one working: batching and compression in [[producer-basics]], acks and idempotence in [[delivery-guarantees]], the poll loop and its fetch settings in [[consumer-groups]]. This lesson puts them together, because in an application you never set one: you choose a goal, and the goal sets several.

| Goal | The question it answers | What it costs |
| --- | --- | --- |
| **Throughput** | How many MB/s can this producer or consumer move? | latency: records wait to fill batches and fetches |
| **Latency** | How soon after `send()` can a consumer see the record? | throughput and broker load: more, smaller requests |
| **Durability** | What can fail before an acknowledged record is lost? | latency: an acknowledgement waits for more replicas |

Durability is mostly not a tuning trade at all: Kafka 4's producer defaults (`acks=all`, idempotence on) are already the durable ones, and the rest is the topic's replication factor and `min.insync.replicas`. The common mistake is to give durability away for a little latency without noticing.

## Producer profiles

| Setting | 4.4 default | Throughput | Low latency | Durability |
| --- | --- | --- | --- | --- |
| `acks` | `all` | `all` | `all`, or `1` if losing a record on a leader failure is acceptable | `all` |
| `enable.idempotence` | `true` | `true` | `true` (it needs `acks=all`; `acks=1` turns it off) | `true` |
| `linger.ms` | 5 | 20 to 100 | 0 | default |
| `batch.size` | 16384 | 131072 to 1048576 | default | default |
| `compression.type` | `none` | `lz4` or `zstd` | `none` or `lz4` | any |
| `buffer.memory` | 33554432 (32 MiB) | larger with many partitions or large batches | default | default |
| `max.in.flight.requests.per.connection` | 5 | 5 | 5 | at most 5, so idempotence keeps order |
| `delivery.timeout.ms` | 120000 | default | lower, if a late record is worthless | higher, to ride out a long failover |
| Topic `min.insync.replicas` (broker side) | 1 | 2 with three replicas | 2 with three replicas | 2 with three replicas |

Why each moves:

- **`linger.ms` and `batch.size`** decide when a batch is sent: when it is full or when it has waited `linger.ms`, whichever comes first. Bigger and longer means fewer requests and better compression; each record waits up to `linger.ms` more. The 4.0 default of 5 ms is already a compromise ([[producer-basics]]).
- **`compression.type`** compresses whole batches, so it gains more the bigger the batches are, and costs producer CPU. `lz4` is cheap; `zstd` packs tighter.
- **`acks`**: `all` waits for every in-sync replica, `1` only for the leader. On a healthy cluster the difference is one replication round trip; on a leader failure, `acks=1` can lose what the leader had acknowledged ([[delivery-guarantees]]).
- **`buffer.memory`** holds batches waiting to be sent, across all partitions. With large batches and many partitions it fills, and `send()` then blocks for up to `max.block.ms`.
- **`min.insync.replicas`** is not a client setting, but it is what makes `acks=all` mean something: with 3 replicas and a minimum of 2, an acknowledged record is on at least two brokers.

Write the profiles down as files. A team that keeps `throughput.properties` and `latency.properties` next to its code argues about them once, in a review:

```sh runnable
mkdir -p ~/lab
printf '%s\n' 'linger.ms=50' 'batch.size=262144' 'compression.type=lz4' > ~/lab/throughput.properties
printf '%s\n' 'linger.ms=0' 'acks=1' > ~/lab/latency.properties
```

`acks=1` in the latency profile is there to make the comparison visible; in a real profile, keep `acks=all` unless the data can be lost.

## Measuring the producer profiles

The perf test takes a profile with `--command-config`, the same option every client tool has, so the file you test is the file you ship. Run the default and both profiles flat out, one after the other on the same topic, and keep the summary and two batching metrics:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic tuning --partitions 3
Created topic tuning.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic tuning --num-records 50000 --record-size 500 --throughput -1 --print-metrics | grep -E 'records sent,.*50th|^producer-metrics:(batch-size-avg|records-per-request-avg):'
50000 records sent, 37064.492216 records/sec (17.67 MB/sec), 628.52 ms avg latency, 792.00 ms max latency, 694 ms 50th, 775 ms 95th, 786 ms 99th, 791 ms 99.9th.
producer-metrics:batch-size-avg:{client-id=perf-producer-client}                            : 16343.790
producer-metrics:records-per-request-avg:{client-id=perf-producer-client}                   : 95.785

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic tuning --num-records 50000 --record-size 500 --throughput -1 --command-config ~/lab/throughput.properties --print-metrics | grep -E 'records sent,.*50th|^producer-metrics:(batch-size-avg|records-per-request-avg):'
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by net.jpountz.util.Native in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/lz4-java-1.11.2.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

50000 records sent, 71942.446043 records/sec (34.30 MB/sec), 40.79 ms avg latency, 293.00 ms max latency, 27 ms 50th, 94 ms 95th, 107 ms 99th, 116 ms 99.9th.
producer-metrics:batch-size-avg:{client-id=perf-producer-client}                            : 213335.269
producer-metrics:records-per-request-avg:{client-id=perf-producer-client}                   : 862.069

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic tuning --num-records 50000 --record-size 500 --throughput -1 --command-config ~/lab/latency.properties --print-metrics | grep -E 'records sent,.*50th|^producer-metrics:(batch-size-avg|records-per-request-avg):'
50000 records sent, 54406.964091 records/sec (25.94 MB/sec), 131.74 ms avg latency, 221.00 ms max latency, 148 ms 50th, 205 ms 95th, 208 ms 99th, 211 ms 99.9th.
producer-metrics:batch-size-avg:{client-id=perf-producer-client}                            : 16322.981
producer-metrics:records-per-request-avg:{client-id=perf-producer-client}                   : 94.877
```

- **`--record-size 500`** makes each record 500 bytes of random capital letters; **`--num-records 50000`** is about 24 MB per run.
- **`--command-config ~/lab/throughput.properties`** loads the profile; anything in `--command-property` would override it.
- **`batch-size-avg`** is the average bytes per partition per request, **`records-per-request-avg`** the average records per request.
- **The four `WARNING` lines** come from Java 25, not from Kafka: lz4 is a native library, and the JVM warns the first time code loads one without `--enable-native-access` ([[producer-basics]] met them). They go to standard error, which is why `grep` let them through, and they appear wherever lz4 is in use: in the throughput profile's runs, and in the consumer runs below, which decompress what that profile wrote.

Your numbers will not match these, and they should not be quoted as Kafka's speed: they are one shared lab machine. Compare the three runs with each other. The throughput profile built batches many times the size of the default's (its `batch.size` is 16 times larger), sent many more records per request, and moved more megabytes a second. The latency profile, with no lingering, sent requests about as small as the default's. Flat out, the "latency" the tool reports is mostly time in the producer's own buffer: records are handed to `send()` faster than the broker takes them and wait behind the ones before them. So the profile that empties its buffer fastest, the throughput one, also shows the lowest latency here, and a flat-out run says nothing about how fast one record gets through. The latency profile also beat the default on this run. On one broker `acks=1` saves no replication round trip, so its two settings do not explain that; the default ran first, on a new topic, and a rerun is the way to tell a real gap from a first-run cost.

Latency is a question for a producer that is not flat out. Cap both profiles at a rate the broker handles easily and compare the percentiles:

```console runnable
$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic tuning --num-records 10000 --record-size 500 --throughput 2000 --command-config ~/lab/latency.properties | tail -1
10000 records sent, 1991.635132 records/sec (0.95 MB/sec), 0.84 ms avg latency, 210.00 ms max latency, 0 ms 50th, 2 ms 95th, 12 ms 99th, 15 ms 99.9th.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic tuning --num-records 10000 --record-size 500 --throughput 2000 --command-config ~/lab/throughput.properties | tail -1
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by net.jpountz.util.Native in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/lz4-java-1.11.2.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

10000 records sent, 1993.223042 records/sec (0.95 MB/sec), 29.92 ms avg latency, 258.00 ms max latency, 30 ms 50th, 53 ms 95th, 57 ms 99th, 60 ms 99.9th.
```

At 2000 records a second, the throughput profile's batches never fill 256 KiB, so every batch waits out its 50 ms linger, and the median sits around half of that or more. The latency profile sends at once. Same throughput, because the cap set it; very different latency. That is the whole trade in two lines: **linger buys throughput when there is load, and costs latency when there is not.**

## Consumer profiles

| Setting | 4.4 default | Throughput | Low latency | What it does |
| --- | --- | --- | --- | --- |
| `fetch.min.bytes` | 1 | 65536 to 1048576 | 1 | the broker holds a fetch until it has this many bytes |
| `fetch.max.wait.ms` | 500 | 500 | 500 | the longest the broker holds a fetch for `fetch.min.bytes` |
| `max.partition.fetch.bytes` | 1048576 (1 MiB) | higher, for large batches | default | the most data per partition per fetch |
| `fetch.max.bytes` | 52428800 (50 MiB) | default | default | the most data per fetch, all partitions |
| `max.poll.records` | 500 | higher if each record is cheap | lower if each record is slow | the most records one `poll()` returns |
| `max.poll.interval.ms` | 300000 (5 min) | default | default | the longest gap between polls before the consumer is removed from the group |

- **`fetch.min.bytes` with `fetch.max.wait.ms`** is the consumer's `linger.ms`. At 1, the broker answers as soon as any data exists, so a caught-up consumer gets each record almost at once, in many small fetches. Raised, the broker waits for more data, up to `fetch.max.wait.ms`: fewer, larger fetches and less broker work, for up to half a second of delay on a quiet topic. On a topic with a backlog it changes nothing, since every fetch already finds plenty.
- **`max.partition.fetch.bytes`** caps each partition's share of a fetch. The consumer configs page notes it is not absolute: a first batch larger than the limit "will still be returned to ensure that the consumer can make progress".
- **`max.poll.records`**, in the consumer configs page's words, "does not impact the underlying fetching behavior. The consumer will cache the records from each fetch request and returns them incrementally from each poll." It sets how much work your code takes between polls, and so whether it finishes within `max.poll.interval.ms`. A consumer that takes 2 seconds per record and polls 500 at a time needs 1000 seconds between polls, three times the default, and is removed from its group in the middle of the work ([[rebalancing]]).

## Measuring the consumer side

`tuning` now holds well over 100,000 records, so a consumer has a backlog to read. `kafka-consumer-perf-test.sh` reads `--num-records` records with a fresh group from the start, and stops after 10 seconds without a record. One caution from its 4.4 source: it sets `max.partition.fetch.bytes` from its own `--fetch-size` option (default 1 MiB), after reading `--command-property`, so set that one with `--fetch-size`:

```console runnable
$ kafka-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic tuning --num-records 100000 --print-metrics | grep -E '^(start\.time|[0-9]{4}-)|^consumer-fetch-manager-metrics:fetch-size-avg:\{client-id=[^,}]*\}'
start.time, end.time, data.consumed.in.MB, MB.sec, data.consumed.in.nMsg, nMsg.sec, rebalance.time.ms, fetch.time.ms, fetch.MB.sec, fetch.nMsg.sec
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by net.jpountz.util.Native in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/lz4-java-1.11.2.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

2026-11-15 02:55:04:017, 2026-11-15 02:55:07:948, 47.8783, 12.1797, 100408, 25542.6100, 3599, 332, 144.2116, 302433.7349
consumer-fetch-manager-metrics:fetch-size-avg:{client-id=perf-consumer-client}                                    : 2993771.471

$ kafka-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic tuning --num-records 100000 --fetch-size 16384 --print-metrics | grep -E '^(start\.time|[0-9]{4}-)|^consumer-fetch-manager-metrics:fetch-size-avg:\{client-id=[^,}]*\}'
start.time, end.time, data.consumed.in.MB, MB.sec, data.consumed.in.nMsg, nMsg.sec, rebalance.time.ms, fetch.time.ms, fetch.MB.sec, fetch.nMsg.sec
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by net.jpountz.util.Native in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/lz4-java-1.11.2.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

2026-11-15 02:55:09:105, 2026-11-15 02:55:13:115, 47.9074, 11.9470, 100469, 25054.6135, 3236, 774, 61.8958, 129804.9096
consumer-fetch-manager-metrics:fetch-size-avg:{client-id=perf-consumer-client}                                    : 80072.987

$ kafka-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic tuning --num-records 100000 --command-property max.poll.records=10 --print-metrics | grep -E '^(start\.time|[0-9]{4}-)|^consumer-fetch-manager-metrics:fetch-size-avg:\{client-id=[^,}]*\}'
start.time, end.time, data.consumed.in.MB, MB.sec, data.consumed.in.nMsg, nMsg.sec, rebalance.time.ms, fetch.time.ms, fetch.MB.sec, fetch.nMsg.sec
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by net.jpountz.util.Native in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/lz4-java-1.11.2.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

2026-11-15 02:55:14:226, 2026-11-15 02:55:17:882, 47.6875, 13.0436, 100008, 27354.4858, 3241, 415, 114.9097, 240983.1325
consumer-fetch-manager-metrics:fetch-size-avg:{client-id=perf-consumer-client}                                    : 2993771.471
```

The columns, from the tool's source:

- **`start.time`, `end.time`**: the run's wall clock.
- **`data.consumed.in.MB`, `MB.sec`, `data.consumed.in.nMsg`, `nMsg.sec`**: what was read and the rate over the whole run.
- **`rebalance.time.ms`**: time spent joining the group, about 3 seconds here, the classic protocol's initial delay ([[rebalancing]]).
- **`fetch.time.ms`, `fetch.MB.sec`, `fetch.nMsg.sec`**: the same rates with the joining time taken out. This is the column to compare.

Against each other: the default run's `fetch-size-avg` is about 3 MB, roughly 1 MiB from each of the three partitions. With `--fetch-size 16384` it fell to about 80 KB, so the consumer needed many more round trips, and its fetch rate fell to less than half. 80 KB is more than three times 16 KiB because the limit is not absolute: `tuning` also holds the throughput profile's batches of about 200 KB, and a batch larger than the limit is returned whole when it comes first. With `max.poll.records=10`, `fetch-size-avg` was the same as the default's: the fetches did not change, only how the records were handed out, as the docs say. The fetch rate may move a little between runs; the fetch size is the steady signal. `data.consumed.in.nMsg` is a little over 100,000 in each run because the tool checks its count after each poll and counts the whole poll.

```mistakes
- **Tuning from one run.** A shared machine is noisy; compare runs made together, and run each twice before trusting a difference.
- **Quoting a perf-test number as "Kafka's throughput".** It is this machine, this payload and these settings.
- **Measuring latency flat out.** The producer's own queue dominates; cap the rate below what the broker handles.
- **Setting acks=1 for latency without deciding to accept loss.** It also turns idempotence off.
- **Raising max.poll.records to read faster.** It does not change fetching; it only gives your code more work between polls.
- **Setting max.partition.fetch.bytes with --command-property on the consumer perf test.** The tool overwrites it from --fetch-size.
- **Leaving client.id unset.** Metrics, logs and the quotas of the next lesson all key on it.
```

## Practice

```quiz
id: ct-linger-quiet
question: A producer with linger.ms=100 and batch.size=1048576 sends 50 small records a second. What will its records' latency look like?
options:
  - Lower than with the defaults, since batches are more efficient
  - text: Most records wait up to about 100 ms, because batches never fill and every one waits out its linger
    correct: true
  - The same as with the defaults
  - The producer refuses to send until a batch is full
explain: Linger buys throughput when there is load. On a quiet topic it is pure delay.
```

```quiz
id: ct-fetch-min
question: A consumer that is always caught up should send fewer fetches and accept up to 200 ms of extra delay. What do you set?
options:
  - max.poll.records=5000
  - text: fetch.min.bytes to a larger value, such as 65536, and fetch.max.wait.ms=200
    correct: true
  - max.partition.fetch.bytes=16384
  - fetch.max.bytes=1
explain: The broker then holds each fetch until 64 KiB have arrived or 200 ms have passed.
```

```quiz
id: ct-poll-records
question: "Each record takes a consumer 2 seconds to process, and it uses the defaults (max.poll.records=500, max.poll.interval.ms=300000). What goes wrong, and what is the fix?"
options:
  - Nothing; fetching is separate from processing
  - text: A full poll takes about 1000 s of work, more than max.poll.interval.ms, so the consumer is removed from the group; lower max.poll.records, or raise max.poll.interval.ms
    correct: true
  - The broker throttles the consumer
  - The consumer runs out of memory
explain: 500 records x 2 s = 1000 s between polls. Fetch settings do not help; the work per poll must fit the interval.
```

```quiz
id: ct-compare
question: Two producer perf-test runs on a shared lab machine report 14.99 MB/sec and 24.83 MB/sec. What can you conclude?
options:
  - Kafka does about 25 MB/s
  - text: Only that, run together on this machine and payload, the second settings moved more data than the first; rerun before trusting the size of the gap
    correct: true
  - The second run had less load
  - Nothing at all
explain: Compare runs made together, and read directions rather than absolute figures.
```

```task
id: ct-throughput-profile
title: A throughput profile, tested
goal: |
  Write a producer profile `~/lab/bulk.properties` for a bulk loader: `acks=all`, `linger.ms` of at least 20, `batch.size` of at least 131072, and `compression.type` of `lz4` or `zstd`. Then send 20000 records of 500 bytes to the topic `bulk` with `kafka-producer-perf-test.sh` and that file, flat out, and save the tool's last line to `~/lab/bulk.txt`.
setup: |
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/bulk.properties /home/learner/lab/bulk.txt
  t=bulk
  opts="--partitions 3"
  @include shared/fresh-topic.sh
hints:
  - "`printf '%s\\n' 'acks=all' 'linger.ms=50' 'batch.size=262144' 'compression.type=lz4' > ~/lab/bulk.properties`"
  - "`kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic bulk --num-records 20000 --record-size 500 --throughput -1 --command-config ~/lab/bulk.properties | tail -1 > ~/lab/bulk.txt`"
checks:
  - name: acks=all
    run: grep -E '^acks=' /home/learner/lab/bulk.properties | tail -1
    expect: acks=all
  - name: linger.ms is at least 20
    run: "grep -E '^linger\\.ms=' /home/learner/lab/bulk.properties | tail -1 | cut -d= -f2 | awk '{print ($1 >= 20) ? \"ok\" : \"too low\"}'"
    expect: ok
  - name: batch.size is at least 131072
    run: "grep -E '^batch\\.size=' /home/learner/lab/bulk.properties | tail -1 | cut -d= -f2 | awk '{print ($1 >= 131072) ? \"ok\" : \"too low\"}'"
    expect: ok
  - name: compression is lz4 or zstd
    run: grep -E '^compression\.type=' /home/learner/lab/bulk.properties | tail -1
    match: 'compression\.type=(lz4|zstd)'
  - name: bulk.txt holds the final summary of 20000 records
    run: cat /home/learner/lab/bulk.txt
    match: '20000 records sent, .* 50th, .*'
  - name: the records are in the topic
    run: "kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic bulk 2>/dev/null | awk -F: '{s+=$3} END {print (s >= 20000) ? \"ok\" : s}'"
    expect: ok
solution: |
  printf '%s\n' 'acks=all' 'linger.ms=50' 'batch.size=262144' 'compression.type=lz4' > ~/lab/bulk.properties
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic bulk --num-records 20000 --record-size 500 --throughput -1 --command-config ~/lab/bulk.properties | tail -1 > ~/lab/bulk.txt
```

```task
id: ct-slow-consumer
title: A consumer for slow records
goal: |
  A consumer spends up to 30 seconds on each record. Write `~/lab/slow.properties` so that one `poll()` returns at most 20 records and the consumer is not removed from its group while it works through all 20: `max.poll.interval.ms` must be at least 600000. Leave the fetch settings at their defaults.
setup: |
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/slow.properties
hints:
  - "20 records at 30 s each is 600 s, so the interval must be at least 600000 ms."
  - "`printf '%s\\n' 'max.poll.records=20' 'max.poll.interval.ms=660000' > ~/lab/slow.properties`"
checks:
  - name: at most 20 records per poll
    run: "grep -E '^max\\.poll\\.records=' /home/learner/lab/slow.properties | tail -1 | cut -d= -f2 | awk '{print ($1 >= 1 && $1 <= 20) ? \"ok\" : \"no\"}'"
    expect: ok
  - name: max.poll.interval.ms covers 20 slow records
    run: "grep -E '^max\\.poll\\.interval\\.ms=' /home/learner/lab/slow.properties | tail -1 | cut -d= -f2 | awk '{print ($1 >= 600000) ? \"ok\" : \"no\"}'"
    expect: ok
  - name: the fetch settings are left alone
    run: grep -cE '^(fetch\.|max\.partition\.fetch)' /home/learner/lab/slow.properties
    expect: "0"
solution: |
  printf '%s\n' 'max.poll.records=20' 'max.poll.interval.ms=660000' > ~/lab/slow.properties
```
