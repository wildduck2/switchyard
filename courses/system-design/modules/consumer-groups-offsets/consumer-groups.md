---
id: consumer-groups
title: "Consumer groups"
summary: "A single consumer reading a busy topic is a bottleneck, and a log cannot be load-balanced the way a queue is because every consumer must read every message in order. The consumer group is the answer: a set of consumers that share one subscription and divide the topic's partitions between them, so each partition is read by exactly one member and the members run in parallel. This lesson runs a real Kafka broker, puts a topic with several partitions behind a group, and watches the broker hand partitions out as you add consumers. You see the parallelism grow one member at a time, and you watch it stop dead the moment you have more consumers than partitions, because the partition is the unit of parallelism and there is no finer grain to give out."
minutes: 32
objectives:
  - "Explain why a partition is the unit of parallelism in a log, and why each partition goes to exactly one consumer in a group"
  - "Run a consumer group over a multi-partition topic and read the broker's partition-to-consumer assignment"
  - "Add consumers and show throughput scale until the group has one consumer per partition"
  - "Show that a consumer beyond the partition count sits idle, so partition count is the ceiling on group parallelism"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (partitioned logs and consumer offsets)"
    url: https://dataintensive.net/
  - title: "Kafka: The Definitive Guide, 2nd ed -- Kafka Consumers: Reading Data from Kafka"
    url: https://www.confluent.io/resources/kafka-the-definitive-guide/
resources:
  - title: "Apache Kafka documentation -- Consumers and consumer groups"
    url: https://kafka.apache.org/documentation/#intro_consumers
    kind: docs
    note: "The reference for group membership, the group coordinator and the partition assignors used here."
  - title: "Designing Event-Driven Systems (Ben Stopford)"
    url: https://www.confluent.io/designing-event-driven-systems/
    kind: book
    note: "The event-log mindset this module builds on: the log as a shared source of truth many services read at their own pace."
---

In the broker-versus-log lessons you saw the two shapes a message system can take. A queue hands each
message to one consumer and deletes it, so adding consumers splits the work naturally. A log keeps
every message by offset and lets many consumers read the same stream, each at its own position, which
is exactly what you want for replay and for feeding several independent services from one source of
truth. But that second shape has an awkward consequence: if every consumer reads the whole log, then
adding a second consumer does not split the work, it *duplicates* it. Both consumers read all of it.
A log, read the obvious way, cannot be load-balanced at all.

The **consumer group** is how a log gets load-balancing back without giving up the log. A group is a
set of consumers that share a single subscription to a topic. The broker divides the topic's
partitions among the members, and here is the rule that makes the whole thing work: **each partition
is assigned to exactly one consumer in the group.** Every message in a partition is still read in
order, by exactly one member, so ordering survives; but different partitions are read by different
members, so the members run in parallel. Two consumers in a group over a four-partition topic each
own two partitions and each do half the work. That is load-balancing, built on top of the log rather
than instead of it.

The unit being handed out is the partition, and that is the single most important fact about scaling
consumers. You do not split a partition between two consumers -- you cannot, because the offset that
tracks progress is per partition and two consumers advancing it independently would be incoherent.
The partition is atomic. So the parallelism of a group is capped at the number of partitions: a
topic with four partitions can keep at most four consumers busy, and a fifth consumer in the group
gets nothing to do. If you want more parallelism than that, you need more partitions, which is a
decision you make when you create the topic and pay for later when you want to change it.

```mermaid
flowchart LR
  subgraph T["Topic: 4 partitions"]
    P0[(P0)]
    P1[(P1)]
    P2[(P2)]
    P3[(P3)]
  end
  subgraph G["Consumer group"]
    C1[Consumer c1]
    C2[Consumer c2]
  end
  P0 --> C1
  P1 --> C1
  P2 --> C2
  P3 --> C2
```

Two things flow from the one-partition-one-consumer rule, and they are worth saying before you see
them happen. First, parallelism inside a group scales by adding consumers, but only up to the
partition count; beyond that, extra consumers are warm standbys, not extra throughput. Second,
different *groups* are completely independent -- a topic can have an `analytics` group and a
`billing` group reading the same partitions at the same time, each with its own members and its own
progress, because the offset that records where a group has read is kept per group. Scaling a group
and running many groups are different axes, and people conflate them constantly.

## A broker, a topic, and a group

Start a single Kafka broker. The official image runs a one-node cluster in KRaft mode with no
external coordinator to stand up, which is all you need to watch a group behave:

```console runnable
$ docker run -d --name kafka apache/kafka:3.8.0
526b7f731d68f3d8b03afffdd14804bcfa1c8d55907e1365bcd4973cf4908a5d
```

Do not sleep and hope the broker is ready. Wait for it to actually answer an admin call, with a
bounded poll that gives up loudly rather than hanging -- the readiness habit from Part 0. The first
start pulls the image and boots a JVM, so give it room:

```console runnable
$ wait-for --timeout 90 -- docker exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list
```

Create a topic with three partitions. Three is enough to show a group split unevenly and then evenly,
and small enough to read at a glance:

```console runnable
$ docker exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --topic events --partitions 3
Created topic events.
$ docker exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic events; echo
Topic: events	TopicId: UAnesXKuQQqrBtUDU45PUg	PartitionCount: 3	ReplicationFactor: 1	Configs: segment.bytes=1073741824
	Topic: events	Partition: 0	Leader: 1	Replicas: 1	Isr: 1	Elr: 	LastKnownElr:
	Topic: events	Partition: 1	Leader: 1	Replicas: 1	Isr: 1	Elr: 	LastKnownElr:
	Topic: events	Partition: 2	Leader: 1	Replicas: 1	Isr: 1	Elr: 	LastKnownElr:
```

Produce a handful of keyed messages. The key decides the partition, so a spread of keys lands
messages across all three partitions rather than piling them on one:

```console runnable
$ docker exec kafka sh -c 'for k in a b c d e f g h i; do echo "$k:msg-$k"; done | /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic events --property parse.key=true --property key.separator=:'
```

## One consumer owns everything

Start a single consumer in a group called `work`, reading from the beginning, detached so it keeps
running while you inspect the group. Give it a client id you will recognise in the assignment table:

```console runnable
$ docker exec -d kafka sh -c '/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group work --from-beginning --consumer-property client.id=c1 > /tmp/c1.log 2>&1'
```

A group does not reach a stable assignment the instant a consumer starts -- it has to join, the
coordinator has to run the assignment round, and that takes a moment. So wait for the group to report
`Stable` before you read its assignment, rather than racing it:

```console runnable
$ wait-for "docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group work --state | grep -q Stable" --timeout 60
```

Now ask the broker who owns what. With one consumer in the group, it owns all three partitions:

```console runnable
$ docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group work; echo

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID                             HOST            CLIENT-ID
work            events          0          -               2               -               c1-219d9b2f-da90-4954-a992-f33513636a21 /127.0.0.1      c1
work            events          1          -               3               -               c1-219d9b2f-da90-4954-a992-f33513636a21 /127.0.0.1      c1
work            events          2          -               4               -               c1-219d9b2f-da90-4954-a992-f33513636a21 /127.0.0.1      c1
```

The describe table has one row per partition, and the columns that matter here are `PARTITION`, the
partition number; `CURRENT-OFFSET`, how far this group has read it; `LOG-END-OFFSET`, how far the
partition goes; `LAG`, the gap between the two; and `CONSUMER-ID`/`CLIENT-ID`, the member that owns
the partition right now. With one member, all three partitions name the same client id. One consumer,
no parallelism -- it is doing the work a plain single reader would do, just with the group machinery
wrapped around it.

## Add a consumer, split the work

Start a second consumer in the same group. The moment it joins, the broker reruns the assignment and
the three partitions are divided between the two members:

```console runnable
$ docker exec -d kafka sh -c '/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group work --from-beginning --consumer-property client.id=c2 > /tmp/c2.log 2>&1'
$ wait-for "docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group work --members | awk '\$NF ~ /^[0-9]+\$/' | wc -l | grep -qx 2" --timeout 60
$ wait-for "docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group work --state | grep -q Stable" --timeout 60
```

The `--members` view is the clean way to see parallelism: one row per member, with a `#PARTITIONS`
column telling you how many partitions each one owns. Three partitions over two members comes out two
and one -- uneven, because three does not divide by two, but every partition is owned and both members
are working:

```console runnable
$ docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group work --members; echo

GROUP           CONSUMER-ID                             HOST            CLIENT-ID       #PARTITIONS
work            c1-219d9b2f-da90-4954-a992-f33513636a21 /127.0.0.1      c1              2
work            c2-0d6a9328-9aa7-46e9-a62a-7198c527abc2 /127.0.0.1      c2              1
```

Add a third consumer and the split becomes perfectly even -- one partition each, the maximum
parallelism this topic can offer:

```console runnable
$ docker exec -d kafka sh -c '/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group work --from-beginning --consumer-property client.id=c3 > /tmp/c3.log 2>&1'
$ wait-for "docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group work --state | grep -q Stable" --timeout 60
$ docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group work --members; echo

GROUP           CONSUMER-ID                             HOST            CLIENT-ID       #PARTITIONS
work            c1-219d9b2f-da90-4954-a992-f33513636a21 /127.0.0.1      c1              1
work            c3-4769e70b-70ba-45c3-a4f6-04f832f9fabd /127.0.0.1      c3              1
work            c2-0d6a9328-9aa7-46e9-a62a-7198c527abc2 /127.0.0.1      c2              1
```

## The fourth consumer sits idle

Here is the ceiling. Add a fourth consumer to a three-partition topic and there is no partition left
to give it. The group stays stable, the member joins, and it owns zero partitions -- a warm standby
that reads nothing until one of the others leaves:

```console runnable
$ docker exec -d kafka sh -c '/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group work --from-beginning --consumer-property client.id=c4 > /tmp/c4.log 2>&1'
$ wait-for "docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group work --state | grep -q Stable" --timeout 60
$ docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group work --members; echo

GROUP           CONSUMER-ID                             HOST            CLIENT-ID       #PARTITIONS
work            c1-219d9b2f-da90-4954-a992-f33513636a21 /127.0.0.1      c1              1
work            c3-4769e70b-70ba-45c3-a4f6-04f832f9fabd /127.0.0.1      c3              1
work            c4-af08b8c8-c6d9-450b-8406-79c582555c24 /127.0.0.1      c4              0
work            c2-0d6a9328-9aa7-46e9-a62a-7198c527abc2 /127.0.0.1      c2              1
```

Four members, one with `#PARTITIONS` of zero. That idle consumer is not useless -- if `c1` dies, the
coordinator will hand its partitions to the standby in the next rebalance, which is the subject of the
last lesson in this module -- but it adds no throughput right now. This is the concrete meaning of
"the partition is the unit of parallelism." You scale a group by adding consumers, and the scaling
runs out exactly when you have one consumer per partition. Want more? Add partitions. That is why
people over-partition topics on purpose: a topic you can only ever read with four consumers is a topic
whose throughput is capped at four readers for its whole life, and repartitioning a live topic is
disruptive. A little head-room in partition count is cheap insurance against a parallelism ceiling you
cannot easily raise.

```mermaid
stateDiagram-v2
  [*] --> OneConsumer
  OneConsumer --> TwoConsumers: add c2, split 2 and 1
  TwoConsumers --> ThreeConsumers: add c3, split 1 each (max)
  ThreeConsumers --> FourConsumers: add c4, it owns 0 (idle)
  FourConsumers --> ThreeConsumers: a member dies, standby takes over
```

Put the broker away when you are done exploring:

```console runnable
$ docker rm -f kafka
kafka
```

```quiz
id: cg-why-group
question: "A log lets many consumers read the same partitions independently. Why can you not just add a second plain consumer to double your read throughput, and what does a consumer group change?"
options:
  - text: "A second independent consumer reads the whole log again, duplicating the work rather than splitting it; a consumer group divides the partitions among its members so each partition is read by exactly one member, which splits the work"
    correct: true
  - text: "A second consumer is refused by the broker until it joins a group, so plain consumers cannot coexist"
    correct: false
  - text: "Plain consumers read only new messages, so the second one sees nothing; a group replays the whole log to every member"
    correct: false
  - text: "A second consumer corrupts the shared offset, so a group is needed to keep separate offsets per consumer"
    correct: false
explain: "The log's gift -- every consumer can read the whole stream -- is also why naive scaling fails: two independent readers each read everything, so you get two copies of the work, not half each. A consumer group restores load-balancing on top of the log by assigning each partition to exactly one member, so ordering within a partition is preserved and the members run in parallel. Separate groups, by contrast, are meant to each read everything, which is the replay-and-fan-out property you keep."
```

```quiz
id: cg-unit
question: "Why is a single partition never split between two consumers in the same group, and what does that imply for scaling?"
options:
  - text: "Progress through a partition is tracked by one per-partition offset, which two consumers advancing independently would make incoherent, so the partition is atomic -- and group parallelism is therefore capped at the partition count"
    correct: true
  - text: "Splitting a partition is allowed but slow, so Kafka avoids it for performance; parallelism is otherwise unbounded"
    correct: false
  - text: "Partitions are split by byte range between consumers, so scaling is limited only by message size"
    correct: false
  - text: "Two consumers can share a partition as long as they read alternate messages, so the cap is twice the partition count"
    correct: false
explain: "A consumer group records one committed offset per partition -- the bookmark for how far the group has read it. Two consumers advancing that single bookmark independently would be nonsense, so a partition goes to exactly one member. That makes the partition the atomic unit of work, and it makes the number of partitions the hard ceiling on how many consumers in a group can be busy at once. Raising the ceiling means adding partitions, a topic-creation-time decision."
```

```quiz
id: cg-idle
question: "You run four consumers in one group over a three-partition topic. What does the fourth consumer do, and what is the lesson?"
options:
  - text: "It owns zero partitions and reads nothing -- a warm standby that will take over if a member dies -- because there is no partition left to assign; partition count is the ceiling on useful parallelism"
    correct: true
  - text: "It shares the busiest partition with another consumer, so throughput rises slightly"
    correct: false
  - text: "It is rejected and exits, because a group cannot have more members than partitions"
    correct: false
  - text: "It triggers Kafka to automatically add a fourth partition to balance the group"
    correct: false
explain: "Three partitions, four members: the assignment gives one partition each to three of them and nothing to the fourth. The idle member is a standby, valuable for failover but adding no throughput now, and it is the clearest possible demonstration that you scale a group only up to one consumer per partition. Beyond that, the only way to go faster is more partitions -- which is why topics are often created with more partitions than the current consumer count needs."
```

```quiz
id: cg-groups-vs-members
question: "A topic is read by an `analytics` group and a `billing` group at the same time. How do these relate to adding more members to one group?"
options:
  - text: "They are a different axis entirely: separate groups each read all partitions independently with their own offsets, while adding members to one group splits that group's partitions among its members"
    correct: true
  - text: "The two groups compete for the same partitions, so only one group can own a partition at a time"
    correct: false
  - text: "Running two groups is the same as running one group with twice the members"
    correct: false
  - text: "The billing group must wait for the analytics group to finish reading before it can start"
    correct: false
explain: "Offsets are kept per group, so each group has its own independent progress through the same partitions -- that is the fan-out property of a log, letting many services consume one source of truth without interfering. Adding members to a single group is the orthogonal move: it load-balances that one group's work across its members. Scaling a group and running many groups solve different problems, and conflating them is a common source of confusion about why 'adding a consumer' sometimes splits work and sometimes duplicates it."
```

## Practice

```task
id: cg-scale-a-group
title: "Scale a group to the partition ceiling"
goal: |
  The setup has started a Kafka broker in a container named `kafka`, created a topic `orders` with
  three partitions, produced a batch of keyed messages across them, and started two consumers (client
  ids `g1` and `g2`) in a group named `fulfil`. The group is stable with two members.

  Work in `/home/learner/lab/cg/scale` and measure the group, then push it past its ceiling. Write
  four files, each a single line:

  1. `covered.txt`: the total number of partitions currently assigned across all members of `fulfil`.
     Read it from the group's `--members` view by summing the `#PARTITIONS` column. With three
     partitions and every one owned, this is `3`.
  2. `active.txt`: the number of members that own at least one partition. With two members over three
     partitions, this is `2`.
  3. Now start two more consumers in the same group (client ids `g3` and `g4`), so the group has four
     members over three partitions, and wait for it to go `Stable` again.
  4. `idle.txt`: the number of members that own zero partitions. With four members and three
     partitions, exactly one member is idle, so this is `1`.
  5. `still.txt`: the total partitions assigned across all four members, which has not changed, so it
     is still `3`.

  Assert invariants, not specific consumer ids: every partition is owned by exactly one member, and
  parallelism is capped by the partition count. Do not hard-code which client id owns what.
folder: /home/learner/lab/cg/scale
setup: |
  mkdir -p /home/learner/lab/cg/scale
  rm -f /home/learner/lab/cg/scale/*.txt
  docker rm -f kafka >/dev/null 2>&1
  docker run -d --name kafka apache/kafka:3.8.0 >/dev/null
  wait-for --timeout 90 -- docker exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list
  docker exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 3 >/dev/null 2>&1
  docker exec kafka sh -c 'for k in a b c d e f g h i j k l; do echo "$k:v-$k"; done | /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders --property parse.key=true --property key.separator=:'
  docker exec -d kafka sh -c '/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --group fulfil --from-beginning --consumer-property client.id=g1 > /tmp/g1.log 2>&1'
  docker exec -d kafka sh -c '/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --group fulfil --from-beginning --consumer-property client.id=g2 > /tmp/g2.log 2>&1'
  wait-for --timeout 60 -- sh -c "docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group fulfil --state | grep -q Stable"
hints:
  - "The members view is `kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group fulfil --members`; the last column of each data row is #PARTITIONS."
  - "Select only data rows regardless of the header or blank lines with `awk '$NF ~ /^[0-9]+$/'`, then sum with `{s+=$NF} END{print s}` or count with conditions on $NF."
  - "Start a consumer detached inside the broker with `docker exec -d kafka sh -c '/opt/kafka/bin/kafka-console-consumer.sh ... --consumer-property client.id=g3 > /tmp/g3.log 2>&1'`."
  - "After adding members, wait for the group with `wait-for --timeout 60 -- sh -c \"docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group fulfil --state | grep -q Stable\"` before reading the assignment."
checks:
  - name: "Every partition is owned (three assigned across two members)"
    run: cd /home/learner/lab/cg/scale && test -s covered.txt && cat covered.txt
    expect: "3"
  - name: "Both starting members are doing work"
    run: cd /home/learner/lab/cg/scale && test -s active.txt && cat active.txt
    expect: "2"
  - name: "With four members over three partitions, exactly one is idle"
    run: cd /home/learner/lab/cg/scale && test -s idle.txt && cat idle.txt
    expect: "1"
  - name: "Adding consumers past the partition count did not assign more partitions"
    run: cd /home/learner/lab/cg/scale && test -s still.txt && cat still.txt
    expect: "3"
solution: |
  cd /home/learner/lab/cg/scale
  M="docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group fulfil --members"
  $M | awk '$NF ~ /^[0-9]+$/ {s+=$NF} END{print s+0}' > covered.txt
  $M | awk '$NF ~ /^[0-9]+$/ && $NF>0 {c++} END{print c+0}' > active.txt
  docker exec -d kafka sh -c '/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --group fulfil --from-beginning --consumer-property client.id=g3 > /tmp/g3.log 2>&1'
  docker exec -d kafka sh -c '/opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --group fulfil --from-beginning --consumer-property client.id=g4 > /tmp/g4.log 2>&1'
  wait-for --timeout 60 -- sh -c "docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group fulfil --state | grep -q Stable"
  $M | awk '$NF ~ /^[0-9]+$/ && $NF==0 {c++} END{print c+0}' > idle.txt
  $M | awk '$NF ~ /^[0-9]+$/ {s+=$NF} END{print s+0}' > still.txt
```

A consumer group is load-balancing rebuilt on top of a log: partitions are dealt out one per
consumer, the work runs in parallel, and the parallelism runs out the instant you have a consumer for
every partition. The next lesson looks inside a single partition's assignment at the number that
records how far a consumer has read -- the offset -- and shows how the timing of when you commit it
decides whether a crash loses messages or repeats them.
