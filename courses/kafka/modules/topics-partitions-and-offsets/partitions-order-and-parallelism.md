---
id: partitions-order-and-parallelism
title: Partitions, the unit of order and parallelism
summary: "A partition is one ordered log. Kafka keeps order inside a partition and promises nothing across partitions, and the same split is what lets a topic be written to, stored on and read from many machines at once. This lesson shows both halves of that trade on one topic."
minutes: 30
objectives:
  - Say what a partition is, and why it is both the unit of order and the unit of parallelism
  - Show that records of one partition come back in the order written, and that a whole topic has no single order
  - Name the record's coordinates (topic, partition, offset) and say why there is no topic-wide offset
  - Say how partitions limit a consumer group's parallelism and spread a topic over brokers
sources:
  - title: "Introduction: main concepts and terminology"
    url: https://kafka.apache.org/44/getting-started/introduction/
  - title: "Design: the producer and the consumer"
    url: https://kafka.apache.org/44/design/design/
  - title: "Basic Kafka operations: adding and removing topics"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "kcat README"
    url: https://raw.githubusercontent.com/edenhill/kcat/master/README.md
---

## One topic, many logs

[[first-steps]] created topics with `--partitions 3` and treated the number as a setting. It is the most important setting a topic has, because a partition is not a slice of a topic: it is a whole log of its own. The introduction puts it this way: "Topics are partitioned, meaning a topic is spread over a number of 'buckets' located on different Kafka brokers" ([introduction](https://kafka.apache.org/44/getting-started/introduction/)).

Each partition:

- is an append-only sequence of records numbered from offset 0;
- lives on one broker as its **leader**, which takes every write and serves reads (replicas on other brokers copy it, [[replication-and-isr]]);
- is a directory of its own on that broker's disk, `orders-0`, `orders-1` and so on, as [[first-steps]] showed.

Two properties follow, and every later module leans on them.

**Order is per partition.** "Kafka guarantees that any consumer of a given topic-partition will always read that partition's events in exactly the same order as they were written." The guarantee is about a topic-partition, not a topic. Two records in different partitions have no order relative to each other at all.

**Parallelism is per partition.** Different partitions can have their leaders on different brokers, so writes and reads of one topic spread over machines: this "allows client applications to both read and write the data from/to many brokers at the same time". In a consumer group, "each partition is consumed by exactly one consumer within each subscribing consumer group at any given time" ([design](https://kafka.apache.org/44/design/design/)), so a partition is also the smallest piece of work one group member can take.

The rest of this lesson makes both visible.

## A topic with three logs

Create a topic with three partitions and look at where they are:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic clicks --partitions 3
Created topic clicks.

$ kcat -b localhost:9092 -L -t clicks
Metadata for clicks (from broker 1: localhost:9092/1):
 1 brokers:
  broker 1 at localhost:9092 (controller)
 1 topics:
  topic "clicks" with 3 partitions:
    partition 0, leader 1, replicas: 1, isrs: 1
    partition 1, leader 1, replicas: 1, isrs: 1
    partition 2, leader 1, replicas: 1, isrs: 1
```

`-L` asks for metadata, `-t clicks` limits it to one topic. The first line says which broker answered (`broker 1`, at `localhost:9092`, node id `/1`). The broker list marks broker 1 `(controller)`: under KRaft, clients never talk to the controllers on port 9093, so a broker names one of the brokers here as the one to send controller-bound admin requests to, and on this combined node that is node 1 itself. Each `partition` line names the partition, the broker that leads it, the brokers holding a copy (`replicas`) and the copies that are up to date (`isrs`). On this one-node sandbox every partition is led by node 1. On a cluster the leaders spread over the brokers, which is the parallelism half of the trade; [[a-three-node-cluster]] shows that layout.

## Order inside each partition

Write six events. Each line is `user:action`, and the user is the key, so every event of one user goes to one partition. The next lesson explains how the producer picks it.

```console runnable
$ printf 'alice:login\nbob:login\ndave:login\nalice:cart\ncarol:login\nbob:pay\nalice:pay\ndave:logout\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic clicks --reader-property parse.key=true --reader-property key.separator=:

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic clicks
clicks:0:5
clicks:1:2
clicks:2:1
```

The console producer prints nothing when its input is a pipe, not even the `>` prompt it shows when you type. `parse.key=true` makes it split each line into a key and a value, and `key.separator=:` says where. `kafka-get-offsets.sh` prints one `topic:partition:offset` line per partition, and the offset is the next one to be written, so here it is also the number of records in each partition.

Eight events went in: alice's three and bob's two to partition 0, dave's two to partition 1, carol's one to partition 2. Now read each partition on its own. `kcat -C` consumes, `-p N` reads one partition, `-o beginning` starts at its first record, `-e` exits at its end, `-q` hides the "Reached end" notices, and `-f` prints the fields you name: `%p` partition, `%o` offset, `%k` key, `%s` value.

```console runnable
$ kcat -b localhost:9092 -C -t clicks -p 0 -o beginning -e -q -f '%p %o %k %s\n'
0 0 alice login
0 1 bob login
0 2 alice cart
0 3 bob pay
0 4 alice pay

$ kcat -b localhost:9092 -C -t clicks -p 1 -o beginning -e -q -f '%p %o %k %s\n'
1 0 dave login
1 1 dave logout
```

Partition 0 holds alice's and bob's events interleaved exactly as they were written: login, login, cart, pay, pay. Partition 1 holds dave's two. Within a partition, offset order is write order, and every reader sees the same order.

## No order across partitions

Now read the whole topic:

```console runnable
$ kcat -b localhost:9092 -C -t clicks -o beginning -e -q -f '%p %o %k %s\n'
0 0 alice login
0 1 bob login
0 2 alice cart
0 3 bob pay
0 4 alice pay
1 0 dave login
1 1 dave logout
2 0 carol login
```

The records came back grouped by partition, in an order that has nothing to do with when they were written: `carol login` was the fifth event written and comes out last, after `dave logout`, which was written last of all, and alice's `pay`, written seventh, comes out before dave's `login`, written third. Run it again and the groups may come in another order. A consumer reading several partitions fetches from each and hands out whatever arrived; within each partition the order holds, between them nothing is promised.

This is why the key matters so much. Everything that must stay in order relative to each other, such as one user's events or one order's steps, has to be in one partition. Everything else may be spread for speed.

```note A topic-wide order costs a partition count of one
A topic with one partition has one total order, and then only one consumer in a group can read it and only one broker leads it. That is the right choice for some small topics, such as a command log that must be applied in sequence, and the wrong one for anything that has to grow.
```

## Coordinates, not a topic-wide offset

Because each partition counts from 0 on its own, `clicks` has three records at offset 0, one in each partition. A record is named by three things: **topic, partition, offset**. `0 2` above is "clicks, partition 0, offset 2", and nothing else in the topic has that name. There is no topic-wide offset and no way to ask for "the 6th record of `clicks`".

The same holds for a reader's progress: "the position of a consumer in each partition is just a single integer" ([design](https://kafka.apache.org/44/design/design/)), one per partition. A group's position in `clicks` is three numbers, not one.

## How partitions bound the parallelism

The partition count caps what can run in parallel:

| Who | Bound by partitions |
| --- | --- |
| Brokers | A partition's data lives on one leader (plus copies), so one topic's writes spread over at most as many leaders as it has partitions. "If you have 20 partitions the full data set (and read and write load) will be handled by no more than 20 servers (not counting replicas)" ([basic operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)). |
| Consumers in one group | Each partition goes to one member at a time, so a group with more members than partitions leaves the extra members idle. Three partitions keep at most three members busy. |
| Disk | "Each partition must fit entirely on a single server", so a partition can never be larger than one broker's log directory. |

Different groups do not compete: each group reads every partition independently. A topic with 3 partitions can feed three busy members in group `billing` and three more in group `analytics` at once.

[[consumer-groups]] runs several members against one topic and shows the idle one. The next lessons cover the other side of the trade: how records are spread over partitions, what breaks per-key order, and how to pick the count.

```mistakes
- **Expecting a topic to keep the order records were written in.** Only a partition does; across partitions there is no order.
- **Comparing offsets across partitions.** Offset 3 in partition 0 and offset 3 in partition 1 say nothing about which came first.
- **Adding consumers past the partition count to go faster.** The extra members of the group sit idle.
- **Thinking a group shares partitions with other groups.** Each group reads all partitions for itself.
```

## Practice

```quiz
id: po-unit
question: What does Kafka guarantee about the order of records?
options:
  - Every consumer reads a topic in the order its records were written
  - text: Every consumer reads a partition in the order its records were written
    correct: true
  - Records are ordered by timestamp across the topic
  - There is no order guarantee at all
explain: The introduction states the guarantee for a topic-partition. Across partitions there is no order.
```

```quiz
id: po-coords
question: Which name points at exactly one record?
options:
  - The topic and the offset
  - text: The topic, the partition and the offset
    correct: true
  - The topic and the key
  - The offset alone
explain: Each partition counts from 0, so an offset needs its partition.
```

```quiz
id: po-group
question: A topic has 4 partitions. A consumer group has 6 members reading it. How many members receive records?
options:
  - "6"
  - text: "4"
    correct: true
  - "1"
  - "24"
explain: Each partition goes to one member of a group at a time, so two members sit idle.
```

```quiz
id: po-two-groups
question: The same 4-partition topic is read by group A with 4 members and group B with 4 members. How many consumers are busy?
options:
  - "4, shared between the groups"
  - text: "8, since each group reads every partition"
    correct: true
  - "2"
  - "16"
explain: Groups are independent. Each one gets all 4 partitions.
```

```quiz
id: po-one
question: Why might someone choose one partition for a topic?
options:
  - It is faster
  - text: It gives one total order over every record, at the cost of one reader per group and one leader
    correct: true
  - It is the only way to use keys
  - It avoids replication
explain: One partition is one log, so it is totally ordered and has no parallelism.
```

```task
id: po-partition-read
title: Read one partition in order
goal: |
  The topic `trips` has three partitions. Write the values of every record in partition 1, in offset order, one per line, to `~/lab/partitions/trip-1.txt`. Make the reader stop by itself.
setup: |
  @include shared/reset.sh
  reset_topic trips
  make_topic trips 3
  mkdir -p /home/learner/lab/partitions
  rm -f /home/learner/lab/partitions/trip-1.txt
  printf 'p0-a\np0-b\n' | kcat -b localhost:9092 -P -t trips -p 0
  printf 'start\npickup\ndropoff\npaid\n' | kcat -b localhost:9092 -P -t trips -p 1
  printf 'p2-a\n' | kcat -b localhost:9092 -P -t trips -p 2
folder: /home/learner/lab/partitions
hints:
  - "`kcat -C -t trips -p 1` reads one partition; `-o beginning -e` reads it from start to end and exits."
  - "`-q` keeps the end-of-partition notice out, and `-f '%s\\n'` prints only values."
checks:
  - name: trip-1.txt holds partition 1 in offset order
    run: cat /home/learner/lab/partitions/trip-1.txt
    expect: |
      start
      pickup
      dropoff
      paid
solution: |
  kcat -b localhost:9092 -C -t trips -p 1 -o beginning -e -q -f '%s\n' > ~/lab/partitions/trip-1.txt
```

```task
id: po-wide
title: A topic for six readers
goal: |
  Create the topic `scans` so that a consumer group of six members can all be busy at once, and no more partitions than that.
setup: |
  @include shared/reset.sh
  reset_topic scans
hints:
  - "One partition per member: `--partitions 6`."
checks:
  - name: scans has 6 partitions
    run: /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic scans 2>/dev/null | grep -c '^scans:'
    expect: "6"
    within: 20
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic scans --partitions 6
```
