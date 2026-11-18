---
id: end-to-end-latency
title: End-to-end latency
summary: "Produce latency ends when the broker acknowledges a record; end-to-end latency ends when a consumer has it. kafka-e2e-latency.sh measures the second, one record at a time, with batching forced off. Read all its 4.4 options and what it overrides, then measure on a three-node cluster how acks and linger.ms change produce latency and end-to-end latency differently, and why acks=1 makes a producer faster without making records reach consumers sooner."
minutes: 40
objectives:
  - Run `kafka-e2e-latency.sh` with its named options, keys and headers, and read its progress lines, average and percentiles
  - Say what the tool forces (`linger.ms=0`, `fetch.max.wait.ms=0`, a fresh group at the end of the topic) and show that a properties file cannot change it
  - "Explain the parts of end-to-end latency: the producer's wait, the produce round trip, replication up to the high watermark, and the consumer's fetch"
  - Measure `acks=1` and `acks=all` on a three-node cluster with both tools, and explain why consumers see records at the same time either way
  - Measure `linger.ms` at a fixed rate and add it to an end-to-end estimate
sources:
  - title: "EndToEndLatency.java (kafka-e2e-latency.sh), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/EndToEndLatency.java
  - title: "ProducerPerformance.java (kafka-producer-perf-test.sh), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ProducerPerformance.java
  - title: "Design: replication"
    url: https://kafka.apache.org/44/design/design/#replication
  - title: "Producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "Consumer configs"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
---

## Two latencies

A record's life has two ends that matter to different people:

- **Produce latency** is from `send()` to the producer's callback: the broker has the record, with as many replicas as `acks` asked for. It is what the producer perf test reports, and what a producing service waits for.
- **End-to-end latency** is from `send()` to a consumer's `poll()` returning the record. It is what the user of a pipeline notices: an order placed and the warehouse screen showing it.

End-to-end latency is made of parts, in order:

1. **The producer's wait**: up to `linger.ms` for a batch to fill, plus any time queued behind other batches.
2. **The produce round trip**: the request, the leader's append, and for `acks=all`, the followers fetching the record.
3. **Replication up to the high watermark**: a consumer can read a record only after every in-sync replica has it and the leader has moved the high watermark past it ([design: replication](https://kafka.apache.org/44/design/design/#replication), [[replication-and-isr]]).
4. **The consumer's fetch**: a fetch waiting at the broker (`fetch.min.bytes`, `fetch.max.wait.ms`), the reply, and the consumer's own poll loop.

Step 3 is the one people forget. It does not depend on `acks`: a record acknowledged with `acks=1` is still not visible to consumers until the followers have it. The rest of this lesson measures that.

## The tool

`kafka-e2e-latency.sh` runs `org.apache.kafka.tools.EndToEndLatency`. Its 4.4 options:

| Option | What it does |
| --- | --- |
| `--bootstrap-server` | required: the brokers |
| `--topic` | required: created with 1 partition and replication factor 1 if it does not exist |
| `--num-records N` | required: records to send, one at a time |
| `--producer-acks` | required: `1` or `all`, nothing else ("Latency testing requires synchronous acknowledgement") |
| `--record-size N` | required: value bytes |
| `--record-key-size N` | key bytes; at 0, the default, the help says no key, but the source sends an empty, zero-byte key |
| `--num-headers N` | headers per record, default 0 |
| `--record-header-key-size N` | bytes per header key |
| `--record-header-size N` | bytes per header value; `-1` for a null value |
| `--command-config F` | a properties file used for the producer, the consumer and the admin client |

The positional form of older releases (`kafka-e2e-latency.sh localhost:9092 topic 1000 all 100`) still works, prints a deprecation warning, and goes in Kafka 5.0. [[testing-kafka-apps]] used the named form once; here is what the source does with it.

For each record, the tool:

1. builds a key, a value and headers of the requested sizes (each filled with one random capital letter, from a generator seeded with 0);
2. starts a clock, calls `send(record).get()`, which waits for the acknowledgement;
3. calls `poll()` once, which returns as soon as its consumer has the record, and stops the clock; a poll that finds nothing in 60 seconds ends the run with an error;
4. checks the record it read has the same key, value and headers, and is the only one returned;
5. every 1000th record, prints its number and its latency.

After the last record it prints the average and the percentiles, then commits its consumer's position once.

And it fixes some settings, after reading `--command-config`, so a file cannot change them:

- producer `linger.ms=0` ("ensure writes are synchronous"), `max.block.ms` the largest value, `acks` from `--producer-acks`;
- consumer `fetch.max.wait.ms=0` ("ensure we have no temporal batching"), `enable.auto.commit=false`, `auto.offset.reset=latest`, a group named `test-group-` and the time in ms;
- the consumer is assigned every partition of the topic and seeks to the end before the first send.

So the tool measures the best case: no batching, no fetch waiting, one record in flight. It is a closed loop, as the first lesson of this module showed, so it cannot tell you what a stream of records feels; it tells you the floor.

## A run, with keys and headers

```console runnable
$ mkdir -p ~/lab/e2e

$ kafka-e2e-latency.sh --bootstrap-server localhost:9092 --topic e2e-single --num-records 5000 --producer-acks all --record-size 200 --record-key-size 16 --num-headers 2 --record-header-key-size 8 --record-header-size 32
Topic "e2e-single" does not exist. Will create topic with 1 partition(s) and replication factor = 1
0	87.444458
1000	0.6785
2000	0.465167
3000	0.383625
4000	0.41525
Avg latency: 0.9419 ms
Percentiles: 50th = 0, 99th = 6, 99.9th = 40
[2026-11-15 03:00:59,209] WARN [Consumer clientId=consumer-test-group-1794711653518-1, groupId=test-group-1794711653518] Offset commit failed on partition e2e-single-0 at offset 5000: This is not the correct coordinator. (org.apache.kafka.clients.consumer.internals.ConsumerCoordinator)
```

- **`Topic "e2e-single" does not exist...`**: the tool created it. To test a topic with more partitions or replicas, create it first.
- **`0	87.444458`**: record number, a tab, its latency in ms with fractions. Record 0 includes the first metadata fetch and connections, so it is slow, here more than a hundred times the later records; that is the warm-up, and this tool has no option to drop it.
- **`Avg latency: 0.9419 ms`**: the mean over all records, record 0 included.
- **`Percentiles: 50th = 0, 99th = 6, 99.9th = 40`**: from each record's latency in **whole milliseconds, rounded down**, read at index `p x N` of the sorted list. `0` means under 1 ms, `6` between 6 and 7 ms. At 5000 records the 99.9th is the 5th slowest.
- **The `WARN ... Offset commit failed ... This is not the correct coordinator.` line** comes from the final commit. On a reset node that commit is the first use of `__consumer_offsets`, which Kafka creates on demand, and its coordinator was not ready yet. The consumer logs the error, retries, and the commit then succeeds. It goes to stderr and does not affect the result.

The 16-byte key, two headers and 200-byte value are all checked on the way back, so a run is also a small correctness test: a corrupted or reordered record stops it with an error such as `The message value read [...] did not match the message value sent [...]`.

Prove the overrides with a properties file that asks for batching:

```console runnable
$ printf '%s\n' 'linger.ms=200' > ~/lab/e2e/linger.properties

$ kafka-e2e-latency.sh --bootstrap-server localhost:9092 --topic e2e-single --num-records 2000 --producer-acks all --record-size 200 --command-config ~/lab/e2e/linger.properties | tail -2
Avg latency: 1.1061 ms
Percentiles: 50th = 0, 99th = 16, 99.9th = 40
```

A 200 ms linger would put every record's latency above 200 ms. The median stayed under a millisecond and the average about one, because the tool set `linger.ms=0` after reading the file. To see what lingering does to latency, use the producer perf test at a fixed rate, below.

## A cluster, and acks

On one node, `acks=1` and `acks=all` are the same thing: there is one replica. The difference needs followers. Start the three-node cluster; the default node stops while it runs:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic lat --partitions 1 --replication-factor 3 --config min.insync.replicas=2
Created topic lat.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic lat | grep Partition:
	Topic: lat	Partition: 0	Leader: 3	Replicas: 3,1,2	Isr: 3,1,2	Elr: 	LastKnownElr: 
```

Three replicas, all in sync, at least two needed for an `acks=all` write. The leader here is node 3; on your run it may be any of the three. The three nodes, the clients and their JVMs all share the lab's CPU, so run only one tool at a time.

First the **produce latency**, with the producer perf test at a fixed rate the cluster takes easily, `acks=1` and then `acks=all`, `linger.ms=0` both times so only `acks` changes:

```console runnable
$ for acks in 1 all; do kafka-producer-perf-test.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --topic lat --num-records 6000 --record-size 200 --throughput 500 --warmup-records 1000 --command-property acks=$acks linger.ms=0 | tail -1; done
5000 steady state records sent, 498.703371 records/sec (0.10 MB/sec), 0.44 ms avg latency, 38.00 ms max latency, 0 ms 50th, 1 ms 95th, 3 ms 99th, 19 ms 99.9th.
5000 steady state records sent, 498.753117 records/sec (0.10 MB/sec), 1.00 ms avg latency, 52.00 ms max latency, 1 ms 50th, 2 ms 95th, 12 ms 99th, 50 ms 99.9th.
```

- **`--bootstrap-server` with all three brokers**: any one works for bootstrapping; listing all survives one being down.
- **`--throughput 500 --warmup-records 1000`**: a steady stream well under capacity, warm-up left out; the achieved rate matches the cap, so these latencies are not a queue.

With `acks=all` the leader waits until the followers have fetched the record before answering, so produce latency gains a replication round trip. In this run that roughly doubled the average and raised every percentile, the 99th about fourfold. On the same machine with loopback networking that round trip is small; across availability zones it is the largest part.

Now the **end-to-end latency**, same topic, both `acks`:

```console runnable
$ for acks in 1 all; do kafka-e2e-latency.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --topic lat --num-records 3000 --producer-acks $acks --record-size 200 | tail -2; done
[2026-11-15 03:01:50,291] WARN [Consumer clientId=consumer-test-group-1794711705658-1, groupId=test-group-1794711705658] Offset commit failed on partition lat-0 at offset 15000: This is not the correct coordinator. (org.apache.kafka.clients.consumer.internals.ConsumerCoordinator)
[2026-11-15 03:01:50,494] WARN [Consumer clientId=consumer-test-group-1794711705658-1, groupId=test-group-1794711705658] Offset commit failed on partition lat-0 at offset 15000: This is not the correct coordinator. (org.apache.kafka.clients.consumer.internals.ConsumerCoordinator)
[2026-11-15 03:01:50,795] WARN [Consumer clientId=consumer-test-group-1794711705658-1, groupId=test-group-1794711705658] Offset commit failed on partition lat-0 at offset 15000: This is not the correct coordinator. (org.apache.kafka.clients.consumer.internals.ConsumerCoordinator)
Avg latency: 1.2049 ms
Percentiles: 50th = 0, 99th = 27, 99.9th = 46
Avg latency: 1.6745 ms
Percentiles: 50th = 0, 99th = 26, 99.9th = 49
```

The three `WARN ... Offset commit failed` lines are the first run's final commit meeting a coordinator that was not ready yet, as on the single node: the cluster is new, and that commit was its first use of `__consumer_offsets`. They print before both results because `tail -2` shows a run's last two lines only when that run ends, while the warnings go straight to the terminal on stderr.

End to end, the two were close: the same median, under a millisecond, and 99th and 99.9th percentiles within a few ms of each other, where the produce runs above showed `acks=all` with a 99th about four times higher. Both e2e runs were also well above the `acks=1` produce latency: a record acknowledged early still has to reach the consumer. The averages differ by about half a millisecond, a gap a few dozen slow records can make in a run of 3000 on this machine, so repeat before reading anything into it. The tool also adds a little to `acks=all` itself, since it starts polling only after `send().get()` returns. The mechanism is what matters: the producer got its answer sooner with `acks=1`, but the consumer could not read the record until the followers had it and the high watermark moved, which is the same moment either way. That is the part of `acks=1` that is easy to miss: it makes the **producer** faster and less safe ([[delivery-guarantees]]), and it does not make records **reach consumers** any sooner. If a pipeline's goal is end-to-end latency, `acks=1` gives up durability for nothing.

## linger.ms, measured where it applies

The e2e tool cannot linger, so measure `linger.ms` with the producer perf test at the same fixed rate, `acks=all`, 0 against 20 ms:

```console runnable
$ for linger in 0 20; do kafka-producer-perf-test.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --topic lat --num-records 6000 --record-size 200 --throughput 500 --warmup-records 1000 --command-property acks=all linger.ms=$linger | tail -1; done
5000 steady state records sent, 498.852639 records/sec (0.10 MB/sec), 0.75 ms avg latency, 31.00 ms max latency, 1 ms 50th, 2 ms 95th, 6 ms 99th, 27 ms 99.9th.
5000 steady state records sent, 498.504487 records/sec (0.10 MB/sec), 12.58 ms avg latency, 31.00 ms max latency, 13 ms 50th, 23 ms 95th, 25 ms 99th, 28 ms 99.9th.
```

At 500 records a second of 200 bytes, a 16 KiB batch never fills, so every batch waits out its 20 ms. Records arrive spread across that window, so on average each waits about half of it: here the median rose from 1 ms to 13 ms, a little more than half the linger on top of the round trip. With more load, batches fill before the linger runs out and the cost falls, which is why the same setting is cheap on a busy topic and expensive on a quiet one.

Put the measurements together into an estimate for a real pipeline with `acks=all`, `linger.ms=20` and a consumer with `fetch.min.bytes=1`: the produce latency at this rate (a median of about 13 ms here), plus the step from acknowledgement to a consumer having the record, which the e2e runs bound from above (under 2 ms on average here, with a tail of a few tens of ms). With `fetch.min.bytes` raised, add up to `fetch.max.wait.ms` of fetch waiting, as the previous lesson measured. The numbers are this lab's; the sum is the method. On real hardware each term changes, and the one that dominates tells you which setting to look at first.

## Stopping the cluster

```console runnable
$ klab stop
stopped
```

`klab stop` stops the three nodes, deletes their data, starts the default node again on localhost:9092, and prints `stopped` once it has done all that.

```mistakes
- **Reading kafka-e2e-latency.sh as application latency.** It forces linger.ms=0 and fetch.max.wait.ms=0 and sends one record at a time: it is the floor.
- **Passing linger.ms in --command-config to the e2e tool.** The tool overwrites it.
- **Measuring acks on a single node.** With one replica, acks=1 and acks=all do the same work.
- **Expecting acks=1 to speed up consumers.** Consumers read up to the high watermark, which waits for the in-sync followers either way.
- **Letting the tool create the topic you meant to test.** It makes 1 partition with replication factor 1; create the topic first.
- **Running two benchmarks at once on the cluster.** Three brokers and the clients share one machine; one tool at a time.
```

## Practice

```quiz
id: el-what
question: What does kafka-e2e-latency.sh time for each record?
options:
  - From send() to the producer callback
  - text: From send() until its own consumer's poll() returns the record, sending the next only after that
    correct: true
  - The follower's replication lag
  - The time a record waits in the producer's buffer
explain: It waits for send().get(), then polls for the record, then sends the next.
```

```quiz
id: el-linger
question: You give kafka-e2e-latency.sh a properties file with linger.ms=200. What is the median?
options:
  - About 200 ms
  - About 100 ms
  - text: About the same as without it, because the tool sets linger.ms=0 after reading the file
    correct: true
  - The tool refuses the file
explain: The source puts linger.ms=0 into the producer properties after loading --command-config.
```

```quiz
id: el-acks
question: On a three-broker cluster, why is end-to-end latency about the same with acks=1 and acks=all, though produce latency is lower with acks=1?
options:
  - acks is ignored for consumers
  - text: A consumer can read a record only once the in-sync replicas have it and the high watermark has passed it, which happens at the same time either way
    correct: true
  - acks=1 turns replication off
  - The e2e tool always uses acks=all
explain: acks decides when the producer is told; the high watermark decides when consumers can see the record.
```

```quiz
id: el-floor
question: Which statement about kafka-e2e-latency.sh results is right?
options:
  - They are what users of a batching pipeline see
  - text: They are a floor, measured with no batching, no fetch waiting and one record in flight
    correct: true
  - They include coordinated omission correction
  - They measure throughput
explain: An application with linger.ms and fetch.min.bytes adds those waits on top.
```

```quiz
id: el-percent
question: 'The tool prints "Percentiles: 50th = 1, 99th = 2, 99.9th = 6". What does "50th = 1" mean?'
options:
  - Exactly 1.000 ms
  - text: The median record took at least 1 ms and less than 2 ms; latencies are kept as whole ms, rounded down
    correct: true
  - 1 record was slow
  - 1% of records were late
explain: The percentiles use whole milliseconds; a record's fractional latency is printed only on the progress lines, every 1000th record.
```

```task
id: el-single-task
title: Keys, headers and a correctness check
goal: |
  Create the topic `e2e-keys` with 1 partition. Measure end-to-end latency on it with `kafka-e2e-latency.sh`: 4000 records with `acks=all`, a 300-byte value, a 12-byte key, and 3 headers, each with an 8-byte key and a 64-byte value. Save the whole output to `~/lab/e2e/keys.txt`.
setup: |
  @include shared/perf.sh
  labdir e2e
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic e2e-keys >/dev/null 2>&1 || true
hints:
  - "`--record-key-size 12 --num-headers 3 --record-header-key-size 8 --record-header-size 64`"
  - "Create the topic first, so the tool does not create it for you."
checks:
  - name: e2e-keys has 1 partition and holds 4000 records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic e2e-keys 2>/dev/null
    expect: "e2e-keys:0:4000"
  - name: the tool did not have to create the topic
    run: grep -c 'does not exist' /home/learner/lab/e2e/keys.txt
    expect: "0"
  - name: progress lines for records 0, 1000, 2000 and 3000
    run: "grep -E '^[0-9]+\t' /home/learner/lab/e2e/keys.txt | cut -f1"
    expect: |
      0
      1000
      2000
      3000
  - name: an average and the three percentiles
    run: |
      grep -cE '^Avg latency: [0-9.]+ ms$|^Percentiles: 50th = [0-9]+, 99th = [0-9]+, 99\.9th = [0-9]+$' /home/learner/lab/e2e/keys.txt
    expect: "2"
  - name: the records carry a 12-byte key and 3 headers
    run: "kcat -b localhost:9092 -C -t e2e-keys -o -1 -c 1 -e -f '%K|%h\\n' 2>/dev/null | awk -F'|' '{print $1, split($2, h, \",\")}'"
    expect: 12 3
solution: |
  mkdir -p ~/lab/e2e
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic e2e-keys --partitions 1
  kafka-e2e-latency.sh --bootstrap-server localhost:9092 --topic e2e-keys --num-records 4000 --producer-acks all --record-size 300 --record-key-size 12 --num-headers 3 --record-header-key-size 8 --record-header-size 64 > ~/lab/e2e/keys.txt
```

```task
id: el-cluster-task
title: acks on a cluster, both ways
goal: |
  On the three-node cluster (start it with `klab cluster` if it is not running), create the topic `rf3` with 1 partition, replication factor 3 and `min.insync.replicas=2`. Then, on `rf3`, save to `~/lab/e2e/acks.txt`, in this order: the steady-state summary line of a producer perf test with `acks=1`, the same with `acks=all` (each 6000 records of 200 bytes at 500 records a second, the first 1000 as warm-up, `linger.ms=0`), then the `Percentiles:` line of `kafka-e2e-latency.sh` with `--producer-acks 1` and with `--producer-acks all` (each 2000 records of 200 bytes). The checks read the cluster, so leave it running until they pass; `klab stop` stops it afterwards, and the next lesson starts from a reset node either way.
setup: |
  @include shared/perf.sh
  labdir e2e
  cluster_up
  kafka-topics.sh --bootstrap-server $B3 --delete --if-exists --topic rf3 >/dev/null 2>&1 || true
hints:
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic rf3 --partitions 1 --replication-factor 3 --config min.insync.replicas=2`"
  - "`--warmup-records 1000 --command-property acks=1 linger.ms=0 | tail -1 >> ~/lab/e2e/acks.txt`, and `kafka-e2e-latency.sh ... | grep '^Percentiles' >> ~/lab/e2e/acks.txt`"
checks:
  - name: rf3 has 3 replicas and min.insync.replicas=2
    run: "kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic rf3 2>/dev/null | grep -oE 'ReplicationFactor: [0-9]+|min\\.insync\\.replicas=[0-9]+'"
    expect: |
      ReplicationFactor: 3
      min.insync.replicas=2
  - name: two steady-state summaries, then two percentile lines
    run: "awk '{ if ($0 ~ /^5000 steady state records sent, .* 99\\.9th\\.$/) print \"perf\"; else if ($0 ~ /^Percentiles: 50th = [0-9]+, 99th = [0-9]+, 99\\.9th = [0-9]+$/) print \"e2e\"; else print \"other\" }' /home/learner/lab/e2e/acks.txt"
    expect: |
      perf
      perf
      e2e
      e2e
  - name: rf3 holds every record of the four runs
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --topic rf3 2>/dev/null
    expect: "rf3:0:16000"
solution: |
  mkdir -p ~/lab/e2e
  klab status | grep -q '^cluster node' || klab cluster
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic rf3 --partitions 1 --replication-factor 3 --config min.insync.replicas=2
  for acks in 1 all; do kafka-producer-perf-test.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --topic rf3 --num-records 6000 --record-size 200 --throughput 500 --warmup-records 1000 --command-property acks=$acks linger.ms=0 | tail -1; done > ~/lab/e2e/acks.txt
  for acks in 1 all; do kafka-e2e-latency.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --topic rf3 --num-records 2000 --producer-acks $acks --record-size 200 | grep '^Percentiles'; done >> ~/lab/e2e/acks.txt
```
