---
id: the-benchmark-argument
title: The benchmark argument, and when to pick which
summary: "Redpanda's headline is speed: lower tail latency on fewer nodes. Read the claim, the best-known rebuttal and what each side tuned, both from vendor-affiliated authors, and what Jepsen found about correctness. Then run the same small producer benchmark against both brokers in the lab, read what it can and cannot say, and finish with what other Kafka-API implementations do and when you would pick Redpanda over Kafka, and the reverse."
minutes: 40
objectives:
  - Summarise Redpanda's published benchmark claims and Jack Vanlightly's analysis of them, saying who each author works for and what each changed
  - List what a fair broker benchmark holds equal (hardware, durability, client settings, workload shape, duration, retention reached) and link it to the method of the performance-testing module
  - Run the same fixed-rate kafka-producer-perf-test.sh benchmark three times against each broker, take the medians, and state what a 2 GB shared sandbox can and cannot show
  - Place Redpanda among the other Kafka-API implementations and services
  - Say when you would pick Redpanda over Kafka, and the reverse, with reasons
sources:
  - title: "Redpanda vs. Kafka: a performance comparison (Redpanda blog, vendor)"
    url: https://redpanda.com/blog/redpanda-vs-kafka-performance-benchmark
  - title: "Kafka vs Redpanda performance: do the claims add up? (Jack Vanlightly, Confluent employee)"
    url: https://jack-vanlightly.com/blog/2023/5/15/kafka-vs-redpanda-performance-do-the-claims-add-up
  - title: "Jepsen: Redpanda 21.10.1"
    url: https://jepsen.io/analyses/redpanda-21.10.1
  - title: "Redpanda: licensing overview (vendor documentation)"
    url: https://docs.redpanda.com/current/get-started/licensing/overview/
  - title: "Redpanda: hardware and software requirements (vendor documentation)"
    url: https://docs.redpanda.com/current/deploy/redpanda/manual/production/requirements/
  - title: "Redpanda: Kafka compatibility (vendor documentation)"
    url: https://docs.redpanda.com/current/develop/kafka-clients/
  - title: "OpenMessaging Benchmark"
    url: https://openmessaging.cloud/docs/benchmarks/
resources:
  - title: "OpenMessaging Benchmark source"
    url: https://github.com/openmessaging/benchmark
    kind: tool
    note: The harness both sides used, with a driver per system; compare a vendor fork's driver settings with these before trusting a number.
---

## The claim

Redpanda's pitch is that the same Kafka API runs faster on less hardware. Its 2022 benchmark post (a vendor source) says: "Redpanda delivers at least 10x faster tail latencies than Apache Kafka and uses up to 3x fewer nodes to do so!" The set-up it describes:

- the OpenMessaging Benchmark (OMB), with its own modifications, the harness [[performance-testing]] introduced;
- "Kafka v3.2.0 and Redpanda v22.2.2";
- broker instances i3en.large, i3en.3xlarge and i3en.6xlarge (local NVMe) for 50 MB/s, 500 MB/s and 1 GB/s, clients on four m5n.8xlarge;
- "Two producers and two consumers", one topic, a 1:1 read-to-write ratio, three runs per workload with a 30-minute warm-up, TLS and SASL-SCRAM on both;
- both "configured for maximum data safety".

That last line is where the argument starts. Redpanda fsyncs on a majority before acknowledging (the previous lesson); Kafka by default does not. "Maximum data safety" for Kafka meant making it fsync too, which is not how Kafka is normally run.

## The rebuttal

In 2023 **Jack Vanlightly**, who says in the post "Now I work at Confluent, with a focus on Apache Kafka and our cloud service" (Confluent sells Kafka), reran the benchmark "on identical hardware", three i3en.6xlarge, with Redpanda's OMB fork, and changed one thing at a time. What he reports:

- Kafka's config in the fork set `log.flush.interval.messages=1`, an fsync for every batch; he removed it ("Issue #1"), and moved Kafka and the clients from Java 11 to 17. He also fixed an OMB bug that lost most latency data on histogram retries.
- **50 producers instead of 4** at the same 1 GB/s: "Redpanda performance deteriorated significantly"; "The 1 GB/s benchmark is not at all generalizable."
- **Record keys**: "Using record keys reduced Redpanda throughput and increased latencies significantly", and Kafka did better there.
- **Long runs**: Redpanda slowed after about 12 hours, which he traced to "the NVMe drives which started exhibiting very high write latencies"; Kafka did not.
- **Retention reached**: "End-to-end latency results for Redpanda are really only valid once the retention size has been reached", once the brokers delete as fast as they write.
- On fsync, he argues Kafka does not need it per write because its replication protocol recovers a crashed replica from the others.

His conclusions: the claims do not generalise, three such brokers are too small for 1 GB/s, Redpanda "can really shine" with the right workload, and "benchmarks are really only useful when you run them yourself and for your own specific workload."

Read both as what they are: a benchmark by the vendor of one product, and a rebuttal by an employee of the main vendor of the other. Neither is neutral, both publish their harness and settings, and both were true for what they ran. The disagreement is almost entirely about which settings count as equal, above all durability.

## Correctness is a separate question

Speed says nothing about whether acknowledged data survives faults. **Jepsen** tested Redpanda 21.10.1 to 21.11.2 in 2022 and found three liveness and seven safety issues, among them "duplicated writes with the default settings" after "any pause, crash, or network partition", reordered messages ("would happily reorder dozens, even hundreds of messages", fixed in 21.10.3), and lost transactional writes (fixed in 21.11.15). Several were fixed during the work; the report recommended upgrading. It also found problems in the Kafka transaction protocol itself, which Kafka shares, and noted that "Kafka's default configuration may acknowledge writes before `fsync`."

That analysis is four years and many versions old. It is evidence of a habit worth copying (test the failure cases), not of the state of 26.2.7. Jepsen's own caveat: "we can prove the presence of bugs, but not their absence."

## What a fair benchmark holds equal

[[performance-testing]] built the method. For two brokers, it adds up to:

| Hold equal | Why it moved the published numbers |
| --- | --- |
| Hardware: instance type, disks, network, the number of brokers | Redpanda is tuned for NVMe and owned cores; Kafka for the page cache and many disks |
| Durability: fsync policy, `acks`, replication factor, write caching | the core of the 2022–2023 dispute |
| The client and its settings: `linger.ms`, `batch.size`, compression, idempotence | batching decides throughput on both |
| The workload shape: producers, partitions, keys, record sizes, read ratio | 4 vs 50 producers and keys vs no keys changed the winner |
| Duration and state: hours, not minutes; retention reached; backlogs drained | drives and deletion change behaviour over time |
| The measurement: open-loop rates, publish delay, percentiles with enough samples | coordinated omission hides stalls ([[performance-testing]]) |
| Versions: current releases of both, the same Java | 2022's Kafka 3.2 is not 2026's 4.4 |

A benchmark that changes one of these between the two systems is measuring that change.

## The same run against both, in the lab

Now a benchmark that can prove nothing about production, run properly anyway, so that you see the method and its limits. The lab's two brokers are not equal: Kafka has a 256 MB heap; Redpanda has one core, 512 MB, development mode and **no fsync at all**; both share one small container on a shared VM, with the producer itself competing for the same CPU. Hold the client, the workload and the rate equal, and do not run flat out: measure latency at a fixed rate below what both can take, with a warm-up discarded ([[performance-testing]]).

```console runnable
$ mkdir -p ~/lab/bench

$ ps -o rss=,comm= -C java,redpanda > ~/lab/bench/rss-before.txt

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic bench --partitions 3
Created topic bench.

$ rpk topic create bench -p 3
TOPIC  STATUS
bench  OK
```

`ps -o rss=,comm= -C java,redpanda` saves each broker's resident memory now, before any load, to compare with after the runs; the `=` after each column name drops the header.

Three runs per broker, each 30,000 records of 200 bytes at 3,000 a second, the first 3,000 as warm-up, keeping only the steady-state summary:

```sh runnable
for port in 9092 19092; do
  for i in 1 2 3; do
    kafka-producer-perf-test.sh --bootstrap-server localhost:$port --topic bench --num-records 30000 --record-size 200 --throughput 3000 --warmup-records 3000 --command-property acks=all | grep 'steady state records'
  done > ~/lab/bench/$port.txt
done
```

Each run takes about ten seconds. `grep 'steady state records'` keeps one line per run, the steady-state summary: the tool also prints a line `In steady state.` before it, which a bare `grep 'steady state'` would keep too. Read the results:

```console runnable
$ for port in 9092 19092; do echo "== $port"; cat ~/lab/bench/$port.txt; done
== 9092
27000 steady state records sent, 2986.725664 records/sec (0.57 MB/sec), 5.42 ms avg latency, 23.00 ms max latency, 5 ms 50th, 9 ms 95th, 12 ms 99th, 20 ms 99.9th.
27000 steady state records sent, 2992.021277 records/sec (0.57 MB/sec), 5.10 ms avg latency, 40.00 ms max latency, 5 ms 50th, 9 ms 95th, 10 ms 99th, 33 ms 99.9th.
27000 steady state records sent, 2992.684549 records/sec (0.57 MB/sec), 4.97 ms avg latency, 26.00 ms max latency, 5 ms 50th, 9 ms 95th, 10 ms 99th, 16 ms 99.9th.
== 19092
27000 steady state records sent, 2995.008319 records/sec (0.57 MB/sec), 4.89 ms avg latency, 16.00 ms max latency, 5 ms 50th, 9 ms 95th, 10 ms 99th, 13 ms 99.9th.
27000 steady state records sent, 2994.011976 records/sec (0.57 MB/sec), 4.91 ms avg latency, 19.00 ms max latency, 5 ms 50th, 9 ms 95th, 10 ms 99th, 14 ms 99.9th.
27000 steady state records sent, 2992.684549 records/sec (0.57 MB/sec), 4.91 ms avg latency, 17.00 ms max latency, 5 ms 50th, 9 ms 95th, 10 ms 99th, 12 ms 99.9th.
```

Three lines per broker, one per run. Each summary line: records in the steady state, the rate achieved, then latency from send to acknowledgement: average, maximum, and the 50th to 99.9th percentiles. Check the rate first: about 3,000 a second on every run means both brokers kept up, so the latencies are latencies and not queueing in the producer. Then take the median of the three runs for each percentile, and look at the spread between runs. With 27,000 records, the 99.9th percentile rests on about 27 records, so it is the noisiest column.

In these runs every rate is within half a percent of 3,000 a second. The medians of the two brokers are within a millisecond of each other at the 50th, 95th and 99th percentiles, and the average latencies are close too. The 99.9th percentile and the maximum move more. The median 99.9th is 20 ms for Kafka and 13 ms for Redpanda, a 7 ms gap, while Kafka's own three runs range from 16 to 33 ms: one broker's runs differ by more than the two brokers do. Your runs will give other numbers; read them the same way.

What this can say: on this sandbox, at this rate, with this client, both brokers acknowledged most records within a few milliseconds, and the differences between them are of the same order as the differences between runs of one broker. What it cannot say: anything about production. Redpanda here skips every fsync; Kafka never fsyncs per write; one core and a shared disk decide more than either design; a 30-second run meets no segment roll worth the name, no retention, no compaction, no drive ageing; one producer with no keys is the easiest workload there is. Stating either broker "faster" from this would repeat, in miniature, the mistake the previous sections took apart.

Look at what the run cost the machine, too, with the same caveats:

```console runnable
$ ps -o rss=,comm= -C java,redpanda > ~/lab/bench/rss-after.txt; paste ~/lab/bench/rss-before.txt ~/lab/bench/rss-after.txt
404744 java	457084 java
100072 redpanda	176132 redpanda
```

Each line is one broker: its RSS in KiB before the runs, then after. One `java` line in each column: the perf tests have exited, so it is the Kafka broker alone.
Kafka grew by about 50 MiB here (404744 to 457084 KiB) and Redpanda by about 75 MiB (100072 to 176132). Redpanda grew as it filled its caches, still well within its 512 MB budget; Kafka grew as the JVM used more of its heap and its own memory. The figures change from run to run, and neither is a sizing rule.

## Clean up

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic bench

$ rpk topic delete bench
TOPIC  STATUS
bench  OK

$ rm -r ~/lab/bench
```

## How others do it

Redpanda is one of several ways to get the Kafka API without running Apache Kafka. They differ in what is under it:

| Product | What it is | Under the Kafka API | Licence or model |
| --- | --- | --- | --- |
| **Apache Kafka** | the reference implementation | JVM brokers, local logs, ISR, KRaft, optional tiered storage | Apache 2.0 |
| **Redpanda** | a reimplementation in C++ | Seastar, local logs, Raft per partition; Tiered Storage and Cloud Topics with a licence | BSL; enterprise features under the RCL |
| **AutoMQ** | a fork of Kafka | Kafka's code with storage moved to object storage | Apache 2.0 ([[diskless-kafka]]) |
| **WarpStream** | a reimplementation | stateless agents writing to object storage; owned by Confluent | commercial, bring your own cloud |
| **Bufstream** | a reimplementation | object storage, with metadata in Postgres or etcd | commercial |
| **Amazon MSK, Confluent Cloud, Aiven** | Kafka as a service | Apache Kafka (Confluent's own engine, Kora, in its cloud) | a service ([[cloud-services-compared]]) |
| **Azure Event Hubs** | a different broker with a Kafka endpoint | Event Hubs' own storage and partitions | a service; not every Kafka API ([[cloud-services-compared]]) |

The pattern: everything that speaks the Kafka protocol is compatible to the extent of the requests it implements, and each documents its exceptions. The same three checks apply to all of them: `kafka-cluster.sh api-versions` for the requests, the vendor's list of configs that are accepted and ignored, and your own failure tests for durability.

## When you would pick Redpanda over Kafka, and the reverse

**Pick Redpanda when:**

- You want the Kafka API with **one binary to run**: no JVM to size or tune, no separate schema registry or HTTP proxy, `rpk` for everything. Small teams and edge sites gain the most.
- You want **a fast, light broker for development and CI**: it starts quickly in a container and runs your Kafka clients unchanged, as long as your tests do not rely on what it lacks.
- You want **fsync before every acknowledgement by default** and Raft's majority rule instead of choosing `min.insync.replicas` and unclean-election policy per topic, and you have the NVMe drives to pay for it.
- **Your own benchmark**, on your hardware, with your workload and equal durability, shows it meets your latency goal on fewer or smaller machines. Your benchmark, not the vendor's.
- You will **buy the enterprise licence** for what you need (Tiered Storage, continuous balancing, Shadowing, RBAC) or do not need those features.

**Pick Apache Kafka when:**

- You want **Apache 2.0** and features that stay free: tiered storage, OAUTHBEARER, quotas, MirrorMaker 2, all in the open-source project, with no key that can expire.
- You need **the newest Kafka protocol features**: the KIP-848 consumer protocol, share groups and their dead-letter queues, KIP-890's transaction defence, the newest versions of Produce and Fetch, as soon as they ship. A reimplementation follows them, if it does, later.
- You run **Kafka Streams, Connect and the wider ecosystem** at their edges, where behaviour is defined by Kafka's implementation, not the protocol document.
- You want **the most widely run implementation**: the largest community, the most operators who know it, managed offerings from every cloud, and failure modes that are well documented.
- Your **workload is many producers, many keys and long retention**, the shapes where the rebuttal found Kafka did as well or better, and where your own test should start.

Either way the decision rests on the same three things this module showed: which protocol features you use (check `api-versions`), what durability you need (check fsync, write caching, replication), and how it performs on your workload (run it yourself). [[choosing-a-platform]] puts Redpanda beside every other option in this part.

```mistakes
- **Quoting a vendor benchmark as a fact.** Name the source, its author's employer, the versions and the durability settings, or do not quote it.
- **Benchmarking with different durability.** Kafka with per-write fsync against Redpanda with write caching, or the reverse, measures the fsync policy.
- **Reading a lab run as a production result.** One core, a shared disk, no fsync and a 30-second run say nothing about either broker in production.
- **Trusting Jepsen's 2022 findings, or their absence, for today's version.** Run your own failure tests on the version you deploy.
- **Choosing on performance alone.** Licence, protocol features and the people who can run it matter as much.
```

## Practice

```quiz
id: tb-authors
question: Which statement about the two best-known Redpanda vs Kafka benchmarks is accurate?
options:
  - Both were run by independent researchers
  - text: Redpanda's was run by Redpanda; the rebuttal was written by Jack Vanlightly, who works at Confluent; both are vendor-affiliated
    correct: true
  - The rebuttal used different hardware from the original
  - Both used Kafka 4
explain: He reran it on identical i3en.6xlarge instances with Redpanda's OMB fork, changing one thing at a time.
```

```quiz
id: tb-fsync
question: Which setting in the original benchmark's Kafka configuration did the rebuttal remove first?
options:
  - acks=all
  - text: log.flush.interval.messages=1, which made Kafka fsync every batch
    correct: true
  - compression.type=lz4
  - min.insync.replicas=2
explain: The dispute was mostly about which durability settings count as equal.
```

```quiz
id: tb-findings
question: Which changes did the rebuttal report as hurting Redpanda's results?
options:
  - text: 50 producers instead of 4 at the same throughput
    correct: true
  - text: Using record keys
    correct: true
  - text: Runs of many hours, once its drives showed high write latencies
    correct: true
  - Turning TLS off
explain: His conclusion was that the results do not generalise and that you must benchmark your own workload.
```

```quiz
id: tb-lab
question: Suppose one of your runs in this lab shows Redpanda's p99 latency lower than Kafka's at 3000 records a second. What can you conclude?
options:
  - Redpanda is faster in production
  - Kafka is misconfigured
  - text: Nothing about production; the brokers have different resources and durability (no fsync on Redpanda), share one small machine, and ran a short, keyless, single-producer workload
    correct: true
  - Redpanda is faster on one core
explain: Compare the difference between brokers with the spread between runs of one broker first.
```

```quiz
id: tb-equal
question: Which of these must a fair broker benchmark hold equal?
options:
  - text: The fsync and write-caching policy
    correct: true
  - text: The number of producers, partitions and keys
    correct: true
  - text: The run length and whether retention has been reached
    correct: true
  - The vendor that publishes the result
explain: The full list is in this lesson's table; performance-testing gives the method.
```

```quiz
id: tb-pick
question: A team needs share groups and the KIP-848 consumer protocol, wants only Apache-licensed software, and runs Kafka Streams. Which fits?
options:
  - Redpanda Community Edition
  - text: Apache Kafka
    correct: true
  - Redpanda with an enterprise licence
  - Any Kafka-API product, since the API is the same
explain: This Redpanda does not advertise those APIs, and its licence is the BSL.
```

```task
id: tb-bench
title: A fair little benchmark, three runs each
goal: |
  The setup creates the topic `bench` with 3 partitions on both brokers. Run `kafka-producer-perf-test.sh` three times against each broker with the same settings: 20000 records of 100 bytes, at 2000 records a second, the first 2000 as warm-up, with `acks=all`. Save only the steady-state summary lines: Kafka's three in `~/lab/bench/kafka.txt`, Redpanda's three in `~/lab/bench/redpanda.txt`.
setup: |
  @include shared/rp.sh
  stop_clients
  labdir bench
  ktopic bench 3
  rtopic bench 3
hints:
  - "`--num-records 20000 --record-size 100 --throughput 2000 --warmup-records 2000 --command-property acks=all`"
  - "`for i in 1 2 3; do kafka-producer-perf-test.sh --bootstrap-server localhost:9092 ... | grep 'steady state records'; done > ~/lab/bench/kafka.txt`, then the same with 19092. A bare `grep 'steady state'` would also keep the tool's `In steady state.` line."
checks:
  - name: kafka.txt has three steady-state summaries of 18000 records
    run: grep -cE '^18000 steady state records sent, .* 99\.9th\.$' /home/learner/lab/bench/kafka.txt
    expect: "3"
  - name: redpanda.txt has three steady-state summaries of 18000 records
    run: grep -cE '^18000 steady state records sent, .* 99\.9th\.$' /home/learner/lab/bench/redpanda.txt
    expect: "3"
  - name: nothing else in either file
    run: cat /home/learner/lab/bench/kafka.txt /home/learner/lab/bench/redpanda.txt | wc -l
    expect: "6"
  - name: Kafka's bench holds the three runs
    run: |
      kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic bench 2>/dev/null | awk -F: '{s += $3} END {print s}'
    expect: "60000"
  - name: Redpanda's bench holds the three runs
    run: |
      kafka-get-offsets.sh --bootstrap-server localhost:19092 --topic bench 2>/dev/null | awk -F: '{s += $3} END {print s}'
    expect: "60000"
solution: |
  for i in 1 2 3; do kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic bench --num-records 20000 --record-size 100 --throughput 2000 --warmup-records 2000 --command-property acks=all | grep 'steady state records'; done > ~/lab/bench/kafka.txt
  for i in 1 2 3; do kafka-producer-perf-test.sh --bootstrap-server localhost:19092 --topic bench --num-records 20000 --record-size 100 --throughput 2000 --warmup-records 2000 --command-property acks=all | grep 'steady state records'; done > ~/lab/bench/redpanda.txt
```
