---
id: the-latency-trade
title: Produce latency against cost
summary: "Object stores bill per request and answer in tens to hundreds of milliseconds, so a diskless broker waits to fill a large object before it writes. That is the producer's linger.ms moved to the server. Measure the same trade on the three-node cluster, with linger.ms at 0, 200 and 1000 ms and acks=all, as latency and as requests per second, then read what the KIP and each vendor say their buffer and latency are, and compute the requests a buffer interval costs."
minutes: 40
objectives:
  - Measure produce latency and requests per second with `kafka-producer-perf-test.sh` at `linger.ms` 0, 200 and 1000, with `batch.size` large enough that time closes the batch
  - Read `record-queue-time-avg`, `records-per-request-avg` and `request-rate` from `--print-metrics` and explain them
  - Explain why a diskless broker's commit interval is the same trade at the server, and why lowering it costs money
  - Compute object PUTs per day from the number of brokers and the commit interval
  - Quote the buffer settings and latency targets of KIP-1163, WarpStream, Aiven, AutoMQ and Redpanda as each source states them
sources:
  - title: "Producer configs (linger.ms, batch.size, acks)"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "KIP-1163: Diskless Core"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1163:+Diskless+Core
  - title: "WarpStream: low latency clusters (vendor documentation)"
    url: https://docs.warpstream.com/warpstream/kafka/advanced-agent-deployment-options/low-latency-clusters.md
  - title: "Aiven: batching and delivery in diskless topics (vendor documentation)"
    url: https://aiven.io/docs/products/kafka/diskless/concepts/batching-and-delivery
  - title: "AutoMQ: WAL storage (vendor documentation)"
    url: https://docs.automq.com/automq/architecture/s3stream-shared-streaming-storage/wal-storage
  - title: "Redpanda: Cloud Topics (vendor documentation)"
    url: https://docs.redpanda.com/streaming/current/develop/manage-topics/cloud-topics/
---

## The same trade, one level down

A Kafka producer already makes this trade. `linger.ms` ("This setting defaults to 5 (i.e. 5ms delay)", changed from 0 in 4.0) and `batch.size` (16384 bytes) decide how long a batch waits for more records before it is sent: a longer wait means fewer, larger requests and more latency. [[producer-basics]] and [[performance-testing]] measured it.

A diskless broker does the same at the server, with a bigger reason. A request to a broker's local disk costs nothing per request; a PUT to an object store is billed per request and takes tens to hundreds of milliseconds. So the broker collects writes from all its clients until a time or a size limit, then uploads one object. A producer's records wait first in the producer (`linger.ms`), then in the broker's buffer (the commit interval), then for the PUT and the commit.

The lab has no object store to measure. It has the producer's half of the mechanism, which behaves the same way, so measure that: hold the rate fixed, make `batch.size` large so that only time closes a batch, and change `linger.ms`.

## The sweep

Start the cluster and create a replicated topic, as a real deployment would have:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic linger --partitions 1 --replication-factor 3 --config min.insync.replicas=2
Created topic linger.

$ w=0; until [ -z "$(kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic linger --under-replicated-partitions)" ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
```

Then three runs, 3000 records of 200 bytes at 300 records a second, the first 600 left out as warm-up, `acks=all`, a 1 MiB `batch.size`, and `linger.ms` at 0, 200 and 1000:

```console runnable
$ mkdir -p ~/lab/diskless

$ for l in 0 200 1000; do kafka-producer-perf-test.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --topic linger --num-records 3000 --record-size 200 --throughput 300 --warmup-records 600 --command-property acks=all linger.ms=$l batch.size=1048576 client.id=linger-$l --print-metrics > ~/lab/diskless/linger-$l.txt; done

$ grep -h 'steady state' ~/lab/diskless/linger-0.txt ~/lab/diskless/linger-200.txt ~/lab/diskless/linger-1000.txt
In steady state.
2400 steady state records sent, 296.589224 records/sec (0.06 MB/sec), 153.65 ms avg latency, 1076.00 ms max latency, 104 ms 50th, 380 ms 95th, 958 ms 99th, 1076 ms 99.9th.
In steady state.
2400 steady state records sent, 299.102692 records/sec (0.06 MB/sec), 111.25 ms avg latency, 224.00 ms max latency, 110 ms 50th, 204 ms 95th, 214 ms 99th, 223 ms 99.9th.
In steady state.
2400 steady state records sent, 299.662879 records/sec (0.06 MB/sec), 506.08 ms avg latency, 1017.00 ms max latency, 505 ms 50th, 958 ms 95th, 1003 ms 99th, 1014 ms 99.9th.
```

- **`--throughput 300`**: a fixed rate, so the three runs differ only in `linger.ms`; all three come within a few records a second of it (296.6 to 299.7).
- **`--warmup-records 600`**: the first 600 records (connections, metadata) are left out of the `steady state` line, which counts the other 2400.
- **`In steady state.`**: the tool prints this when the first reporting window after the warm-up closes; `grep 'steady state'` matches it too. The summary is the line that starts with `2400`.
- **`batch.size=1048576`**: at 300 records of 200 bytes a second, 60 KB arrive per second, so a 1 MiB batch never fills and every batch is closed by `linger.ms`. With the default 16 KiB a batch would fill in about a quarter of a second, and a 1000 ms linger would never be reached: a batch is sent at whichever limit comes first, size or time, exactly like a diskless broker's buffer.
- **`client.id=linger-$l`** names each run's client, so its metrics are labelled with it.
- **`--print-metrics`** prints every producer metric after the summary; each run goes to its own file.

Read the medians as ratios, not as numbers: this lab's are not a cloud's. At 200 and 1000, records arrive evenly through each batch's window, so on average a record waits about **half the linger**: the median is 110 ms at 200 and 505 ms at 1000, about half the linger plus a few milliseconds, and it grows about five times from one to the other. The maximum is the full linger plus a round trip, 224 ms and 1017 ms. The rate stayed at about 300 a second throughout.

`linger.ms=0` is not the fastest run here. Its median is 104 ms, about the same as at 200, and its tail is far longer: 958 ms at the 99th percentile against 214. With no linger the producer sends each record almost at once, in small requests, and with `acks=all` every request waits for both followers, on three brokers that share one machine. Requests pile up behind the five the producer may have in flight, so records wait anyway (the next section's metrics show it). Batching takes that load off the brokers.

## What the waiting bought

The other side of the trade is in the metrics:

```console runnable
$ grep -hE '^producer-metrics:(record-queue-time-avg|records-per-request-avg|request-rate):' ~/lab/diskless/linger-0.txt ~/lab/diskless/linger-200.txt ~/lab/diskless/linger-1000.txt
producer-metrics:record-queue-time-avg:{client-id=linger-0}                     : 17.906
producer-metrics:records-per-request-avg:{client-id=linger-0}                   : 7.042
producer-metrics:request-rate:{client-id=linger-0}                              : 10.921
producer-metrics:record-queue-time-avg:{client-id=linger-200}                     : 199.444
producer-metrics:records-per-request-avg:{client-id=linger-200}                   : 66.667
producer-metrics:request-rate:{client-id=linger-200}                              : 1.264
producer-metrics:record-queue-time-avg:{client-id=linger-1000}                     : 905.400
producer-metrics:records-per-request-avg:{client-id=linger-1000}                   : 300.000
producer-metrics:request-rate:{client-id=linger-1000}                              : 0.381
```

- **`record-queue-time-avg`**: "The average time in ms record batches spent in the send buffer". It is timed per batch, from the moment its first record opened it, so when time closes every batch it reads about the whole linger: 199 ms at 200 and 905 ms at 1000. It is lower than 1000 because some batches leave early: with `--print-metrics` the tool flushes the producer at the end, which sends the last batch at once. A record that arrives later in the window waits less, which is why the median latency above was about half the linger. At `linger.ms=0` it is 18 ms, not 0: records waited behind requests already in flight.
- **`records-per-request-avg`**: records per produce request. At 300 records a second, a 1-second linger puts 300 in each, exactly what the metric shows; 200 ms puts about 60 to 67; no linger, about 7.
- **`request-rate`**: requests the client sent per second, averaged over the metrics window. That window is at least 30 seconds (`metrics.sample.window.ms`), longer than these runs of about ten, so the absolute numbers read low; compare them with each other: about 11, 1.3 and 0.4 a second.

Waiting 1000 ms instead of not at all cut the produce requests about 40 times, from one per 7 records to one per 300. On a broker's local disk that saving is small. Against an object store that bills each PUT, it is the whole business case: the diskless broker's commit interval sets how many PUTs it makes, and so what it costs, and it sets the produce latency floor.

## What each design says

Every number here is the source's own; the vendor ones are vendor claims.

| Design | Buffer before upload | Produce latency, as stated |
| --- | --- | --- |
| KIP-1163 (Apache Kafka, proposed) | "up to 250ms or 4MiB (both configurable)" | aims for "P50 ~500ms P99 ~1-2 sec" |
| WarpStream, default (S3 Standard) | `-batchTimeout` default `250ms`, 25 ms linger | p50 250 ms, p99 500 ms; end to end p50 500 ms, p99 900 ms |
| WarpStream, S3 Express One Zone | 50 ms batch timeout, 10 ms linger | p50 under 80 ms, p99 under 150 ms |
| Aiven diskless topics | "typically 250 milliseconds", "commonly 8 MB" | not stated; warns against tuning "under 10 milliseconds" |
| AutoMQ, S3 WAL (the open-source edition's only WAL) | not stated | "Hundred-millisecond" |
| AutoMQ, EBS WAL (commercial) | not stated | "Sub-millisecond" |
| Redpanda Cloud Topics | not stated | end to end "500 ms to as high as a few seconds", generally "1-2 seconds with public cloud stores" |

Three things stand out:

- **The 250 ms buffer is common.** It is KIP-1163's figure, WarpStream's default and Aiven's typical one.
- **Lower latency costs money, and the sources say so.** WarpStream on lowering `-batchTimeout`: "Lowering this value will result in higher cloud infrastructure costs." Aiven warns against tuning for very low latency, "for example, under 10 milliseconds", because it raises costs and gives up the benefits of batching.
- **The faster variants change the storage.** WarpStream's low-latency numbers need S3 Express One Zone, a single-zone object store; AutoMQ's commercial sub-millisecond WAL is a block volume. Each brings back some of what diskless was meant to remove: a single zone or a disk.

## Counting the PUTs

With a time limit only (writes too light to fill the size limit first), each broker uploads one object per interval:

PUTs per day = brokers x 86400 x (1000 / interval in ms)

Six brokers at 250 ms make 6 x 86400 x 4 = 2,073,600 PUTs a day. At 50 ms, five times as many: 10,368,000. Under heavy load the size limit closes objects sooner and there are more PUTs, but each carries more data, so the cost per gigabyte falls. Read your provider's current per-request price; the formula is what carries over.

## Stopping the cluster

```console runnable
$ klab stop
stopped
```

```mistakes
- **Measuring linger.ms with the default batch.size at a high rate.** The batch fills first and the linger never applies.
- **Reading the lab's milliseconds as a cloud's.** Quote the ratios; the round trip to an object store is far longer than loopback.
- **Expecting a shorter commit interval for free.** PUTs scale with 1 / interval.
- **Comparing a vendor's produce latency with another's end-to-end latency.** WarpStream's table gives both; Redpanda's docs give end to end.
- **Forgetting that the producer's linger adds to the broker's buffer.** A diskless write waits in both, then for the PUT and the commit.
```

## Practice

```quiz
id: lt-half
question: "At a fixed rate with batch.size far above what arrives, linger.ms goes from 200 to 1000. What happens to the median produce latency?"
options:
  - It stays the same
  - text: It grows about five times, since records wait on average about half the linger
    correct: true
  - It doubles
  - It falls, because batches are larger
explain: Records arrive evenly through each window; the average wait is half of it.
```

```quiz
id: lt-size
question: "Why does the sweep set batch.size=1048576?"
options:
  - To compress better
  - text: So that time, not size, closes each batch; with 16 KiB a batch would fill before a 1000 ms linger ran out
    correct: true
  - Because acks=all needs it
  - To use less memory
explain: A batch is sent at whichever limit comes first.
```

```quiz
id: lt-rate
question: "In the sweep, `records-per-request-avg` rose from about 7 at linger.ms=0 to 300 at 1000. What would that mean for an object store, if each request were a PUT?"
options:
  - text: About 40 times fewer requests for the same data, so far lower request charges
    correct: true
  - 300 times more storage
  - Lower latency
  - Nothing; object stores bill per byte only
explain: Object stores bill each request, which is why diskless brokers buffer.
```

```quiz
id: lt-250
question: Which buffer interval appears as KIP-1163's figure, WarpStream's default and Aiven's typical value?
options:
  - 5 ms
  - 25 ms
  - text: 250 ms
    correct: true
  - 1 second
explain: "KIP-1163: \"up to 250ms or 4MiB\"; WarpStream: -batchTimeout 250ms; Aiven: \"typically 250 milliseconds\"."
```

```quiz
id: lt-express
question: How does WarpStream reach a produce p99 under 150 ms?
options:
  - By replicating between agents
  - text: With S3 Express One Zone and a shorter batch timeout, at a higher cost
    correct: true
  - By acknowledging before the upload
  - By using local disks
explain: The vendor's table pairs the lower latency with a different storage class.
```

```task
id: lt-sweep
title: Sweep linger.ms
goal: |
  On the three-node cluster (start it with `klab cluster` if it is not running), create the topic `sweep` with 1 partition, replication factor 3 and `min.insync.replicas=2`. Run `kafka-producer-perf-test.sh` on it three times, with `linger.ms` 0, 200 and 1000 in that order: each 3000 records of 200 bytes at 300 records a second, the first 600 as warm-up, `acks=all`, `batch.size=1048576`. Save the three steady-state summary lines (the ones that begin `2400 steady state records sent`), in that order, to `~/lab/diskless/sweep.txt`.
folder: /home/learner/lab/diskless
setup: |
  @include shared/diskless.sh
  labdir diskless
  rm -f /home/learner/lab/diskless/sweep.txt
  cluster_up
  kafka-topics.sh --bootstrap-server $B3 --delete --if-exists --topic sweep >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && kafka-topics.sh --bootstrap-server $B3 --list 2>/dev/null | grep -qx sweep; do i=$((i + 1)); sleep 1; done
hints:
  - "`--warmup-records 600 --command-property acks=all linger.ms=$l batch.size=1048576`"
  - "`for l in 0 200 1000; do ... | grep 'steady state records'; done > ~/lab/diskless/sweep.txt` (a bare `grep 'steady state'` also catches the `In steady state.` marker)"
checks:
  - name: sweep has 3 replicas and min.insync.replicas=2
    run: "kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic sweep 2>/dev/null | grep -oE 'ReplicationFactor: [0-9]+|min\\.insync\\.replicas=[0-9]+'"
    expect: |
      ReplicationFactor: 3
      min.insync.replicas=2
  - name: three steady-state lines of 2400 records
    run: "grep -cE '^2400 steady state records sent, .* 99\\.9th\\.$' /home/learner/lab/diskless/sweep.txt"
    expect: "3"
  - name: sweep holds the records of the three runs
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --topic sweep 2>/dev/null
    expect: "sweep:0:9000"
solution: |
  mkdir -p ~/lab/diskless
  klab status | grep -q '^cluster node' || klab cluster
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic sweep --partitions 1 --replication-factor 3 --config min.insync.replicas=2
  for l in 0 200 1000; do kafka-producer-perf-test.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --topic sweep --num-records 3000 --record-size 200 --throughput 300 --warmup-records 600 --command-property acks=all linger.ms=$l batch.size=1048576 | grep 'steady state records'; done > ~/lab/diskless/sweep.txt
```

```task
id: lt-puts
title: Count the PUTs
goal: |
  A diskless cluster has 6 brokers, each uploading one object per commit interval (the load is light, so the size limit is never reached). Write `~/lab/diskless/puts.txt` with three lines, in this order: `puts_250=` the PUTs per day at a 250 ms interval, `puts_50=` the PUTs per day at 50 ms, and `ratio=` how many times more the second is than the first.
folder: /home/learner/lab/diskless
setup: |
  mkdir -p /home/learner/lab/diskless
  rm -f /home/learner/lab/diskless/puts.txt
hints:
  - "PUTs per day = brokers x 86400 x (1000 / interval in ms)."
  - "`echo $((6 * 86400 * 4))`"
checks:
  - name: puts.txt has the three numbers
    run: cat /home/learner/lab/diskless/puts.txt
    expect: |
      puts_250=2073600
      puts_50=10368000
      ratio=5
solution: |
  mkdir -p ~/lab/diskless
  printf 'puts_250=%s\nputs_50=%s\nratio=%s\n' $((6 * 86400 * 4)) $((6 * 86400 * 20)) 5 > ~/lab/diskless/puts.txt
```
