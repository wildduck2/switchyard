---
id: why-share-groups
title: Why share groups
summary: "A consumer group gives each partition to one member, so a topic with six partitions can keep at most six consumers busy, and one slow record holds up everything behind it in its partition. Share groups (KIP-932, production-ready since Kafka 4.2) lift both limits: any number of consumers read the same partition, each record is handed out under a time-limited lock and acknowledged on its own, and the broker counts how often it has been delivered. The price is ordering. This lesson explains the model and runs a first share consumer."
minutes: 30
objectives:
  - Say why a consumer group cannot use more members than its topic has partitions, and what head-of-line blocking is
  - "Describe a share group: shared partitions, acquisition locks, per-record acknowledgement, delivery counts, no ordering guarantee"
  - Name the share-partition start offset, the in-flight records, the four record states and the share coordinator
  - Check that the cluster has share groups on, and run a first bounded share consumer
sources:
  - title: "Design: the share consumer"
    url: https://kafka.apache.org/44/design/design/
  - title: "KIP-932: Queues for Kafka"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-932%3A+Queues+for+Kafka
  - title: "KafkaShareConsumer (4.4.0 source and Javadoc)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/KafkaShareConsumer.java
  - title: "Upgrading: notable changes in 4.1, 4.2 and 4.4"
    url: https://kafka.apache.org/44/getting-started/upgrade/
  - title: "ShareVersion.java (4.4.0), the share.version feature levels"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/server-common/src/main/java/org/apache/kafka/server/common/ShareVersion.java
  - title: "Basic Kafka operations: managing share groups"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
resources:
  - title: "Apache Kafka 4.2.0 release announcement"
    url: https://kafka.apache.org/blog/2026/02/17/apache-kafka-4.2.0-release-announcement/
    kind: article
    note: The release that made share groups production-ready, with the share-group KIPs that came with it (RENEW, strict fetch limits, lag).
---

## The ceiling a consumer group hits

[[consumer-groups]] showed the rule that makes consumer groups work: each partition goes to exactly one member of the group. It has two consequences that matter when a topic is used as a queue of jobs rather than as an ordered stream.

**The partition count is the ceiling.** A group cannot keep more members busy than the topic has partitions. Six partitions and ten consumers leave four idle, and adding consumers adds nothing. KIP-932 names what people do about it: they "over-partition", creating far more partitions than the data needs, just to have room for consumers. Partitions are not free: each is a set of files on every replica, a leader to elect, and a line in every fetch.

**One slow record blocks its partition.** A member works through its partition in offset order and commits one offset for it. If record 40 takes a minute, records 41 onwards wait, even if other consumers are idle, because no one else may read that partition. This is **head-of-line blocking**. For an ordered stream it is the point; for a pile of independent jobs (send this email, resize this image) it is waste.

Both come from one design choice: progress is a single offset per partition. To let several consumers work on one partition, Kafka has to track progress per record.

## A share group

Kafka 4.0 added a second kind of group for that, as early access; 4.1 shipped it as a preview; 4.2 made it production-ready. The Javadoc of `KafkaShareConsumer`: "Kafka uses the concept of *share groups* to allow a pool of share consumers to cooperate on the work of consuming and processing records." And the difference: "Unlike consumer groups, share groups balance the partitions between all members of the share group permitting multiple consumers to consume from the same partitions. This gives more flexible sharing of records than a consumer group, at the expense of record ordering."

The Javadoc's comparison with other systems: "a share group is roughly equivalent to a *durable shared subscription*", the queue a JMS or AMQP user would recognise. The upgrade notes say when to reach for one: "Use share groups in cases where records are processed one at a time, rather than as part of an ordered stream."

| | Consumer group | Share group |
| --- | --- | --- |
| A partition is read by | one member at a time | any number of members at once |
| Useful members | at most the partition count | more than the partition count |
| Progress is | one committed offset per partition | a state per record, plus a start offset |
| A consumer acknowledges | a position ("everything before N is done") | each record: accept, release, reject, renew |
| Order | per partition | none across batches, and a redelivered record can come after later ones (KIP-932) |
| Failure of one record | blocks its partition until handled | that record is retried or given up on; others go on |
| Delivery attempts | not counted | counted, with a limit |
| Assignment | client-side assignors (classic) or the coordinator (consumer protocol) | always the coordinator, with the `simple` assignor |
| Tool | `kafka-consumer-groups.sh` | `kafka-share-groups.sh` |

A share group reads the same topics as consumer groups do, with the same records on disk. Nothing about the topic changes, and "You can have multiple share groups and consumer groups independently consuming from the same topics." A topic can feed an ordered consumer group (analytics, a replica of a table) and a share group of workers (one email per record) at the same time.

## What the broker keeps

For each partition a share group reads, the broker keeps a **share-partition**. KIP-932 defines its two ends:

- The **share-partition start offset** (SPSO): "the starting offset of records which are eligible for consumption". Everything below it is finished.
- The **share-partition end offset** (SPEO): the last offset currently eligible.

The records between them are the **in-flight records**, and each has one of four states:

| State | Means |
| --- | --- |
| **Available** | waiting to be handed to a consumer |
| **Acquired** | handed to one consumer, under a time-limited **acquisition lock** |
| **Acknowledged** | processed successfully; done |
| **Archived** | given up on: rejected, or out of delivery attempts; done |

```text
                fetch                    accept
  Available ──────────────▶ Acquired ─────────────▶ Acknowledged
      ▲                       │  │
      │ release, or lock      │  │ reject, or release / lock expiry
      │ expiry, below limit   │  │ with the delivery count at the limit
      └───────────────────────┘  └─────────────────▶ Archived
```

The window slides: when the records just above the start offset are all Acknowledged or Archived, the start offset moves past them. A record acquired by a slow consumer keeps the start offset where it is, but not the other consumers, who take the records after it. Each acquisition adds one to the record's **delivery count**; the lesson on acknowledgement watches it climb.

Where does this state live? Not in `__consumer_offsets`. A new component, the **share coordinator**, "is responsible for persistence of share-group state on a new internal topic", `__share_group_state` (KIP-932). The upgrade notes for 4.2: it "is automatically created when you first use share groups". It has 50 partitions by default, and a replication factor of 3 (`share.coordinator.state.topic.replication.factor`) with a `min.insync.replicas` of 2 (`share.coordinator.state.topic.min.isr`). The 4.2 notes warn: "If you wish to use share groups in a cluster with fewer than 3 brokers, you must set" both to 1. The lab's single node does, in `/etc/kafka/server.properties`.

Membership is like the consumer protocol of [[rebalancing]]: members heartbeat to the group coordinator, which computes the assignment on the broker. There is no stop-the-world rebalance and no fencing: KIP-932 says "there's no synchronization barrier or fencing involved", because a partition handed to a second member is not taken from the first.

## Is it on?

Share groups are a **feature** of the cluster, switched on by the `share.version` feature level. Level 1 is share groups; level 2 adds dead-letter queues (4.4). A cluster formatted by Kafka 4.4 with default features starts at the latest levels:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9092 describe | grep share.version
Feature: share.version                             SupportedMinVersion: 0                SupportedMaxVersion: 2                FinalizedVersionLevel: 2                Epoch: 24
```

**`FinalizedVersionLevel: 2`** is what the cluster runs: share groups, with dead-letter queues. **`SupportedMaxVersion: 2`** is the highest this broker's software knows. `Epoch` differs from node to node; nothing here depends on it. A 4.1 cluster had to turn the preview on by hand; the next lesson shows the commands.

## A first share consumer

Kafka ships a console tool for share groups beside the console consumer, `kafka-console-share-consumer.sh`. Make a topic with one partition and a folder for the output:

```console runnable
$ mkdir -p ~/lab/share-groups

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic tasks --partitions 1
Created topic tasks.
```

Start one share consumer in the group `first`, in the background, writing what it reads to a file. `--timeout-ms 20000` ends it once 20 seconds pass with no new record, so nothing is left running:

```console runnable
$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic tasks --group first --timeout-ms 20000 > ~/lab/share-groups/first.txt 2>/dev/null &
```

A new share group starts reading at the **end** of each partition, like a console consumer without `--from-beginning`, and there is no `--from-beginning` here. The end is taken when the consumer first fetches from the partition, and that waits on the group coordinator: it answers the consumer's first heartbeat with no partitions, sets up the share-partition, and hands it over on a later heartbeat, which can take a few seconds. Records written before then are skipped. So wait until `kafka-share-groups.sh --describe --members` shows the member holding `tasks:0` (the loop gives up after 60 tries, so a missing state cannot hang the lab), then look at the share-partition:

```console runnable
$ w=0; until kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group first --members 2>/dev/null | grep -q ' tasks:0$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group first

GROUP           TOPIC           PARTITION  START-OFFSET  LAG
first           tasks           0          -             -
```

The tool starts its output with a blank line, then one line per share-partition:

- **`START-OFFSET -`**: no start offset written yet. When the group coordinator sets up a share-partition, KIP-932 says, "The SPSO is not known yet and is initialized to -1". The broker picks the real one (the end, offset 0) when the consumer first fetches, but writes it to `__share_group_state` only with the first acknowledgement, and the tool shows what was written.
- **`LAG -`**: the records from the start offset to the end of the partition that are not finished yet. With no start offset written there is no lag to count either.

The lesson on operating share groups reads every column of this tool. Now produce three records, wait for the consumer to end, and read the file:

```console runnable
$ printf 'resize photo-1\nresize photo-2\nresize photo-3\n' | kcat -b localhost:9092 -P -t tasks

$ wait

$ cat ~/lab/share-groups/first.txt
resize photo-1
resize photo-2
resize photo-3
```

`wait` returns once the consumer has had no new record for 20 seconds, and the file holds the three records in order. The output looks like a console consumer's. What happened underneath differs: the broker handed the three records to the consumer as Acquired, the tool acknowledged each with ACCEPT after printing it, and the share-partition moved its start offset past them:

```console runnable
$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group first

GROUP           TOPIC           PARTITION  START-OFFSET  LAG
first           tasks           0          0             0
```

**`LAG 0`**: all three are finished. **`START-OFFSET`** reads 0, not 3. The broker writes the share-partition's state with the start offset it has at that moment, and moves the start offset past the finished records only after the write succeeds; the tool shows the written state, so the move appears at the next write. Read LAG for progress. The group still exists with no members, as consumer groups do, and the cluster lists it with its type:

```console runnable
$ kafka-groups.sh --bootstrap-server localhost:9092 --list
GROUP                TYPE                 PROTOCOL            
first                Share                share                

$ kafka-topics.sh --bootstrap-server localhost:9092 --list
__consumer_offsets
__share_group_state
tasks
```

- **`TYPE Share`**, **`PROTOCOL share`**: a share group, formed with the share protocol, where [[consumer-groups]] showed `Classic` and `consumer`.
- **`__share_group_state`**: created when the group first needed it, as the 4.2 notes say.
- **`__consumer_offsets`**: share groups use it too. The group coordinator keeps every group's members, epochs and assignments there, share groups included (KIP-932); only the per-record state goes to `__share_group_state`.

```mistakes
- **Using a share group where order matters.** Records of one partition go to several consumers, and a redelivered record can come after later ones. Keep ordered streams on consumer groups.
- **Expecting a new share group to read what is already in the topic.** It starts at the end by default; the next lesson changes that with share.auto.offset.reset.
- **Running share groups on a cluster of one or two brokers without lowering share.coordinator.state.topic.replication.factor and share.coordinator.state.topic.min.isr.** The state topic cannot be created with three replicas.
- **Looking for share-group progress in __consumer_offsets.** It is in __share_group_state, kept by the share coordinator.
```

## Practice

```quiz
id: why-ceiling
question: A topic has 4 partitions. A consumer group has 10 members. How many members receive records?
options:
  - text: At most 4; the other 6 own no partition and sit idle
    correct: true
  - All 10, each getting a share of each partition
  - 10, after the coordinator splits each partition
  - None until the partition count is raised to 10
explain: A consumer group gives each partition to one member; a share group would let all 10 read.
```

```quiz
id: why-hol
question: In a consumer group, record 40 of a partition takes a minute to process. What happens to records 41 onwards in that partition?
options:
  - Another member of the group takes them
  - text: They wait, because only the one member that owns the partition reads it, in order
    correct: true
  - The broker skips record 40 after max.poll.interval.ms
  - They are redelivered to the same member
explain: This is head-of-line blocking; a share group hands the later records to other consumers.
```

```quiz
id: why-tradeoff
question: What does a share group give up compared with a consumer group?
options:
  - Durability of the records
  - Reading the same topic as other groups
  - text: Ordering; records of one partition go to several consumers, and redeliveries can come out of order
    correct: true
  - Acknowledgement of records
explain: The KafkaShareConsumer Javadoc calls it "more flexible sharing of records than a consumer group, at the expense of record ordering".
```

```quiz
id: why-states
question: A consumer has fetched a record and holds its acquisition lock. Which state is the record in?
options:
  - Available
  - text: Acquired
    correct: true
  - Acknowledged
  - Archived
explain: Available, Acquired, Acknowledged and Archived are the four states; the last two are final.
```

```quiz
id: why-state-topic
question: Where does a share group's per-record state live?
options:
  - In __consumer_offsets, with the consumer groups
  - In the consumer's memory only
  - text: In __share_group_state, written by the share coordinator
    correct: true
  - In the partition's own log segment
explain: The internal topic is created the first time share groups are used.
```

```task
id: why-first
title: A first share group
goal: |
  The topic `greetings` (one partition) is empty. Read it with one console share consumer in the share group `intro`, started in the background and bounded with `--timeout-ms`, writing what it reads to `~/lab/share-groups/intro.txt`. Once the consumer has been assigned the partition, produce the three records `hello`, `hola` and `salut` to `greetings`, and let the consumer read them and stop by itself.
setup: |
  mkdir -p /home/learner/lab/share-groups
  rm -f /home/learner/lab/share-groups/intro.txt
  @include shared/reset.sh
  stop_share_consumers
  drop_share_group intro
  fresh_topic greetings 1
hints:
  - "`kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic greetings --group intro --timeout-ms 20000 > ~/lab/share-groups/intro.txt 2>/dev/null &`"
  - "A new share group starts at the end, so wait for `kafka-share-groups.sh ... --describe --group intro --members` to show the member with `greetings:0` before producing."
  - "`printf 'hello\\nhola\\nsalut\\n' | kcat -b localhost:9092 -P -t greetings`, then `wait`."
checks:
  - name: intro is a share group
    run: kafka-groups.sh --bootstrap-server localhost:9092 --list 2>/dev/null | awk '$1=="intro" {print $2, $3}'
    expect: Share share
  - name: the group has finished all three records (LAG 0 on partition 0)
    run: kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group intro 2>/dev/null | awk '$1=="intro" {print $3, $5}'
    expect: "0 0"
    within: 60
  - name: intro.txt holds the three records
    run: cat /home/learner/lab/share-groups/intro.txt
    expect: |
      hello
      hola
      salut
    within: 60
solution: |
  kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic greetings --group intro --timeout-ms 20000 > ~/lab/share-groups/intro.txt 2>/dev/null &
  w=0; until kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group intro --members 2>/dev/null | grep -q ' greetings:0$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  printf 'hello\nhola\nsalut\n' | kcat -b localhost:9092 -P -t greetings
  wait
```
