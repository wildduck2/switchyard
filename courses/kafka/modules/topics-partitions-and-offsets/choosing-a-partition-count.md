---
id: choosing-a-partition-count
title: Choosing a partition count
summary: "The partition count is a guess you make once: enough partitions for the throughput and the consumers you will need, few enough that the cluster is not paying for thousands of idle logs. This lesson works the arithmetic, shows what each partition costs a broker, and says when growing a topic later is safe."
minutes: 35
objectives:
  - Estimate a partition count from a target throughput and the measured throughput of one partition for producers and consumers
  - Size a topic for the largest consumer group that will read it, with room to grow
  - Name what each partition costs a broker and the cluster (files, memory maps, metadata, leader elections, client memory), and what KRaft changed
  - Decide when `kafka-topics.sh --alter --partitions` is safe (topics without keys) and when it moves keyed data
sources:
  - title: "Basic Kafka operations: adding and removing topics, modifying topics"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Hardware and OS: file descriptors and mmap"
    url: https://kafka.apache.org/44/operations/hardware-and-os/
  - title: "KIP-500: Replace ZooKeeper with a self-managed metadata quorum"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-500%3A+Replace+ZooKeeper+with+a+Self-Managed+Metadata+Quorum
  - title: "How to choose the number of topics/partitions in a Kafka cluster (Jun Rao, Confluent, 2015; vendor source)"
    url: https://www.confluent.io/blog/how-choose-number-topics-partitions-kafka-cluster/
---

## Two ways to be wrong

Too few partitions and the topic hits a ceiling: one partition is one log on one leader, read by one member of each group, so a topic with 4 partitions can never be read by more than 4 busy consumers in a group, however many you start. Raising the count later moves keys, as the last lesson showed.

Too many and every broker pays for logs that hold little: files, memory maps, metadata, replication traffic and longer recoveries. The cost is small per partition and real by the thousand.

The basic operations page lists what the count controls: "The partition count controls how many logs the topic will be sharded into", "each partition must fit entirely on a single server", and "the partition count impacts the maximum parallelism of your consumers" ([basic operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)).

## The throughput estimate

A rule from Jun Rao, one of Kafka's creators, in a 2015 Confluent post (a vendor source, written before KRaft, and still the usual starting point): measure what one partition can take from a producer, `p`, and what one consumer can process from one partition, `c`. For a target throughput `t`, you need "at least max(t/p, t/c) partitions".

- **`t/p`** is how many partitions the writes need. A producer writing to one partition is bound by one leader's disk and network and by one batch at a time per partition.
- **`t/c`** is how many partitions the reads need. Usually the larger of the two, since a consumer does real work per record (a database write, a call to another service) and one consumer handles one partition at a time.

A worked case: the topic must take 60 MB/s. A test producer reaches 20 MB/s into one partition, and one consumer instance processes 5 MB/s.

| | Calculation | Partitions |
| --- | --- | --- |
| Writes | 60 / 20 | 3 |
| Reads | 60 / 5 | 12 |
| Needed | max(3, 12) | 12 |

The consumer side decides: twelve partitions, so twelve consumer instances can each take 5 MB/s. The same post advises sizing for the throughput expected in one or two years, because changing the count later breaks key order. If traffic is expected to double, 24.

Measure `p` and `c` on your own hardware with your own records; [[performance-testing]] does it with `kafka-producer-perf-test.sh` and `kafka-consumer-perf-test.sh`. Numbers from someone else's blog are not yours.

## Sizing for consumers

Throughput is one bound; the largest group is another. If a topic feeds a service that runs 16 instances in its busiest hour, it needs at least 16 partitions or some instances do nothing. A count with many divisors helps the group's work split evenly: 12 partitions divide evenly over 1, 2, 3, 4, 6 or 12 consumers, while 10 over 4 consumers leaves two members with 3 partitions and two with 2.

## What a partition costs

Make a wide topic and look at what the broker holds for it:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic wide --partitions 12
Created topic wide.

$ ls /var/lib/kafka/data | grep -c '^wide-'
12

$ find /var/lib/kafka/data -path '*/wide-*' -type f | wc -l
60
```

Twelve directories, `wide-0` to `wide-11`, and 60 files, five in each before any record arrives: the first segment's `.log`, `.index` and `.timeindex`, plus `leader-epoch-checkpoint` and `partition.metadata`; [[the-log-on-disk]] goes through every file. Each partition costs a broker:

- **File handles.** "Kafka uses file descriptors for log segments and open connections", so a broker with many partitions needs a high open-files limit ([hardware and OS](https://kafka.apache.org/44/operations/hardware-and-os/)).
- **Memory maps.** "Each log segment, allocated per partition, requires a pair of index/timeindex files", each one memory-mapped, "thus, each partition requires minimum 2 map areas", and "creating 50000 partitions on a broker will result allocation of 100000 map areas", which is above Linux's default `vm.max_map_count` of 65530.

See the maps on this node:

```console runnable
$ grep -cE '/wide-[0-9]+/.*\.(index|timeindex)$' /proc/$(pgrep -f 'kafka\.Kafka')/maps
24

$ cat /proc/sys/vm/max_map_count
262144
```

`/proc/PID/maps` lists every memory mapping of a process, one per line; `pgrep -f 'kafka\.Kafka'` finds the broker's process ID by its main class, and `grep -c` counts the lines that map a `wide-N` index or time index. Two maps per partition, as the docs say: 24 for 12 partitions, mapped as soon as the partitions exist, with no record in them yet. `vm.max_map_count` is the kernel's limit of map areas per process. This machine allows 262144, already raised above the 65530 the docs give as the Linux default, as production brokers usually do.

The cluster pays too:

- **Metadata.** Under KRaft every partition is records in the metadata log (`__cluster_metadata`): its replicas, its leader, its in-sync set, and every change to them. Every controller and broker keeps all of it in memory.
- **Leader elections.** When a broker fails, each partition it led needs a new leader, and the controller writes a leadership change for every one of them, which every broker then applies. More partitions per broker, more work before all of them are available again.
- **Replication.** Followers fetch each partition from its leader. Rao's post measured that replicating 1000 partitions between two brokers "can add about 20 ms latency" (2015 hardware).
- **Client memory.** A producer keeps a batch per partition it writes to, so a producer writing to thousands of partitions holds thousands of buffers and fills each one more slowly.

### What KRaft changed

Much of the old advice ("2,000 to 4,000 partitions per broker, low tens of thousands per cluster", from the same 2015 post) came from ZooKeeper: a new controller had to read every partition's state from ZooKeeper before it could act, and that took minutes on big clusters. KRaft keeps the metadata as a log that standby controllers already follow, so "controller failover will not require a lengthy reloading period", and the design aims at "support for more partitions" ([KIP-500](https://cwiki.apache.org/confluence/display/KAFKA/KIP-500%3A+Replace+ZooKeeper+with+a+Self-Managed+Metadata+Quorum)). The broker-side costs above did not change: files, maps, replication and per-partition elections still scale with the count. The ceiling moved; the bill per partition did not. [[kraft-and-the-controller]] looks at the metadata log.

## A short procedure

1. Write down the target throughput a year or two out, and the largest consumer group.
2. Measure one partition for producers and one consumer, on your hardware.
3. Take the largest of `t/p`, `t/c` and the group size. Round up to a number with many divisors, such as 6, 12, 24 or 48.
4. Small topics (a few records a second, a config or command topic) get 1 to 6 partitions; most topics in most clusters need no more than a few dozen.
5. If the topic is keyed and per-key order matters, take the decision as final.

## Growing a topic later

`kafka-topics.sh --alter --partitions N` raises the count at any time, and never lowers it: "Kafka does not currently support reducing the number of partitions for a topic". Whether growing is safe depends on the keys:

| The topic's records | Growing |
| --- | --- |
| No key (logs, metrics, clicks) | Safe. The sticky partitioner starts using the new partitions at the next metadata refresh. |
| Keyed, order does not matter (keys only for compaction or labels) | Safe for order; a compacted topic will hold an old and a new value of a moved key in two partitions until the old one is overwritten or deleted. |
| Keyed, per-key order matters | Keys move, and a moved key's new records can be read before its old ones. Plan a cut-over, or make a new topic. |
| Kafka's internal topics (`__consumer_offsets`, `__transaction_state`, Connect's and Streams' topics) | Never: "Users should **never** manually increase partitions for Kafka's internal state topics". |

When order matters and the topic must grow, a common way out is a new topic: create `orders-v2` with the new count, point producers at it, let consumers finish `orders`, then switch them. Every key's history is then in one partition of the old topic and its future in one partition of the new one.

```mistakes
- **Sizing for today's traffic only.** The count is hard to change for keyed topics; size for the next year or two.
- **Taking partitions as free.** Each one costs files, maps, metadata and recovery time on every broker that holds a replica.
- **Copying 2015's per-broker limits as rules.** They came from ZooKeeper; measure under KRaft.
- **Growing a keyed topic to fix a slow consumer.** It moves keys. Look first at what the consumer does per record.
- **Adding partitions to `__consumer_offsets`.** Group offsets are found by hashing the group ID over its partitions; growing it loses track of them.
```

## Practice

```quiz
id: pc-formula
question: "A topic needs 90 MB/s. One partition takes 30 MB/s from a producer, and one consumer processes 10 MB/s. How many partitions at least?"
options:
  - "3"
  - text: "9"
    correct: true
  - "12"
  - "30"
explain: max(90/30, 90/10) = max(3, 9) = 9.
```

```quiz
id: pc-group
question: A service reading a topic will run 20 instances at peak, and the throughput estimate gives 8 partitions. What count fits?
options:
  - "8"
  - text: "At least 20, since a group cannot keep more members busy than there are partitions"
    correct: true
  - "160"
  - "Any; consumers share partitions"
explain: Take the largest of the throughput estimate and the group size.
```

```quiz
id: pc-maps
question: Why can 50,000 partitions on one broker fail on a default Linux system?
options:
  - The broker refuses more than 32767 partitions
  - text: Each partition maps at least two index files, and 100,000 map areas exceed the default vm.max_map_count of 65530
    correct: true
  - The topic name gets too long
  - KRaft allows only 10,000 partitions
explain: The hardware and OS page gives this example.
```

```quiz
id: pc-kraft
question: What did KRaft change about the cost of partitions?
options:
  - Partitions no longer need files on disk
  - text: Controller failover no longer reloads all partition metadata from ZooKeeper, so clusters can hold more partitions; the per-broker costs stay
    correct: true
  - It removed the limit on consumers per partition
  - Nothing at all
explain: Standby controllers follow the metadata log and have it in memory already.
```

```quiz
id: pc-safe
question: For which topic is raising the partition count safe for order?
options:
  - A topic of order events keyed by order ID, read in order per order
  - text: A topic of web server log lines with no key
    correct: true
  - __consumer_offsets
  - A topic of bank transfers keyed by account
explain: Without keys there is no per-key order to break.
```

```task
id: pc-size
title: Size a topic
goal: |
  A click-tracking topic must take 60 MB/s. A test shows a producer can write 20 MB/s into one partition and one consumer instance processes 5 MB/s. Create the topic `clickstream` with the smallest partition count that meets today's throughput.
setup: |
  @include shared/reset.sh
  reset_topic clickstream
hints:
  - "max(t/p, t/c) = max(60/20, 60/5)."
checks:
  - name: clickstream has 12 partitions
    run: /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic clickstream 2>/dev/null | grep -c '^clickstream:'
    expect: "12"
    within: 20
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic clickstream --partitions 12
```

```task
id: pc-grow
title: Grow the topic that can grow
goal: |
  Two topics have 4 partitions: `orders-by-id`, keyed by order ID and read in order per order, and `access-log`, with no keys. Their consumers need 8 members. Raise the partition count to 8 on the topic where that cannot break any ordering, and leave the other one at 4.
setup: |
  @include shared/reset.sh
  reset_topic orders-by-id
  reset_topic access-log
  make_topic orders-by-id 4
  make_topic access-log 4
hints:
  - "Records without a key have no per-key order to lose."
  - "`kafka-topics.sh --alter --topic ... --partitions 8`"
checks:
  - name: access-log has 8 partitions
    run: /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic access-log 2>/dev/null | grep -c '^access-log:'
    expect: "8"
    within: 20
  - name: orders-by-id still has 4
    run: /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders-by-id 2>/dev/null | grep -c '^orders-by-id:'
    expect: "4"
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --alter --topic access-log --partitions 8
```
