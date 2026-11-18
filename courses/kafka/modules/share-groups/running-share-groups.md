---
id: running-share-groups
title: Turning on and running share groups
summary: "Share groups are a cluster feature, share.version, that a 4.4 cluster starts with and an upgraded one turns on with kafka-features.sh. Once on, kafka-console-share-consumer.sh reads a topic as a member of a share group. This lesson reads and plans feature changes, goes through every option of the console share consumer, sets where a new group starts with share.auto.offset.reset, runs two share consumers on one partition, and lists the group configs a share group takes, each with the broker settings that bound it."
minutes: 40
objectives:
  - Read share.version with kafka-features.sh describe and version-mapping, and know the upgrade, downgrade and disable commands
  - Use every option of kafka-console-share-consumer.sh, and say which console consumer options it does not have
  - Make a new share group start at the beginning with share.auto.offset.reset, set before the group first reads
  - Run two share consumers on a one-partition topic and see both assigned the same partition
  - Name the share group configs, their defaults and the broker settings that bound them, and know that share and consumer groups share one namespace
sources:
  - title: "Group configs"
    url: https://kafka.apache.org/44/configuration/group-configs/
  - title: "Broker configs (group.share.* and share.coordinator.*)"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Consumer configs (share.acknowledgement.mode, share.acquire.mode)"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "ConsoleShareConsumerOptions.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/ConsoleShareConsumerOptions.java
  - title: "FeatureCommand.java (4.4.0), the kafka-features.sh tool"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/FeatureCommand.java
  - title: "GroupConfig.java (4.4.0), every group config and its broker synonym"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/group-coordinator/src/main/java/org/apache/kafka/coordinator/group/GroupConfig.java
  - title: "Upgrading: notable changes in 4.1, 4.2, 4.3 and 4.4"
    url: https://kafka.apache.org/44/getting-started/upgrade/
---

## The feature level

The last lesson read `share.version` at level 2. Its three levels, from the 4.4 source:

| Level | Gives | Default from |
| --- | --- | --- |
| 0 | no share groups | before 4.2 |
| 1 | share groups (KIP-932) | metadata version 4.2-IV0: "This was a preview in 4.1 which required enabling explicitly." |
| 2 | share groups with dead-letter queues (KIP-1191) | metadata version 4.4-IV0 |

A feature has a level per cluster, kept in the metadata log and set by `kafka-features.sh` ([[upgrades-and-features]] covers the tool in full). A new cluster gets the levels that go with the metadata version it is formatted at. `version-mapping` prints them for a release without touching anything:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9092 version-mapping --release-version 4.4 | grep -E 'metadata.version|share.version'
metadata.version=33 (4.4)
share.version=2

$ kafka-features.sh --bootstrap-server localhost:9092 version-mapping --release-version 4.2 | grep -E 'metadata.version|share.version'
metadata.version=29 (4.2)
share.version=1
```

- **`metadata.version=33 (4.4)`**: feature level 33, the latest metadata version of 4.4 (`4.4-IV2`), the one a cluster formatted by 4.4 starts at, as [[installing-kafka]] saw at format time. The tool echoes the release you asked for in brackets, and `version-mapping` reads only the software, not the cluster.
- **`share.version=2`**: so a 4.4 cluster has share groups and their dead-letter queues from the start. A cluster formatted at 4.2 got level 1, with metadata version 29 (`4.2-IV1`, the last of 4.2).

A cluster that was **upgraded** keeps the levels it had. The 4.1 notes: "To enable share groups, use the `kafka-features.sh` tool to upgrade to `share.version=1`." On a cluster whose brokers all run 4.4, the commands are these (for reading, not for the lab, whose node is already at 2):

```sh
# turn share groups on, then dead-letter queues
kafka-features.sh --bootstrap-server localhost:9092 upgrade --feature share.version=1
kafka-features.sh --bootstrap-server localhost:9092 upgrade --feature share.version=2

# or move metadata.version and every feature to the 4.4 levels at once
kafka-features.sh --bootstrap-server localhost:9092 upgrade --release-version 4.4

# step back, or set a feature to level 0
kafka-features.sh --bootstrap-server localhost:9092 downgrade --feature share.version=1
kafka-features.sh --bootstrap-server localhost:9092 disable --feature share.version
```

- **`upgrade --feature share.version=2`**: raise one feature. Each takes `--dry-run`, which asks the controller to validate the change and prints `share.version can be upgraded to 2.` or why not.
- **`upgrade --release-version 4.4`**: the whole cluster to a release's levels, the step after a rolling upgrade of every broker.
- **`downgrade`**, **`disable`**: lower a feature, or set it to 0. Whether the controller allows it depends on the feature, and `--unsafe` exists for downgrades that may lose metadata.

Ask what a downgrade would do, without doing it:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9092 downgrade --feature share.version=1 --dry-run
share.version can be downgraded to 1.
```

The controller would allow it. Nothing changed: `--dry-run` only validates. At level 1 a share group would still work, without dead-letter queues; at 0 a share consumer would be refused.

One more thing a small cluster needs, from the last lesson: the state topic's replication settings. The lab's node sets them:

```console runnable
$ grep share /etc/kafka/server.properties
share.coordinator.state.topic.replication.factor=1
share.coordinator.state.topic.min.isr=1
```

The other `share.coordinator.*` broker settings shape that topic: `share.coordinator.state.topic.num.partitions` (50, "should not change after deployment"), `share.coordinator.state.topic.segment.bytes` (100 MiB), `share.coordinator.state.topic.compression.codec` (0, none), `share.coordinator.write.timeout.ms` (5000, how long the coordinator waits for the state topic's replicas) and `share.coordinator.load.buffer.size` (5 MiB, the batch size when loading state).

## The console share consumer

`kafka-console-share-consumer.sh` "helps to read data from Kafka topics using share groups and outputs it to standard output". Its options, from the 4.4 source:

| Option | What it does |
| --- | --- |
| `--bootstrap-server` | required: the brokers to connect to |
| `--topic` | required: the one topic to read |
| `--group` | the share group; default `console-share-consumer` |
| `--max-messages N` | stop after N records |
| `--timeout-ms N` | stop when no record has come for N ms |
| `--reject` | acknowledge every record with REJECT instead of ACCEPT |
| `--release` | acknowledge every record with RELEASE instead of ACCEPT |
| `--reject-message-on-error` | if formatting a record fails, reject it instead of stopping |
| `--command-property K=V` | a consumer config; repeatable |
| `--command-config FILE` | consumer configs from a file; `--command-property` wins |
| `--formatter CLASS` | the formatter; default `DefaultMessageFormatter` |
| `--formatter-property K=V` | formatter settings: `print.key`, `print.value`, `print.offset`, `print.partition`, `print.timestamp`, `print.headers`, `print.delivery`, `print.epoch`, separators, `null.literal`, deserializers |
| `--formatter-config FILE` | formatter settings from a file |
| `--key-deserializer`, `--value-deserializer` | classes for keys and values |
| `--enable-systest-events` | print lifecycle events too, for Kafka's system tests |

Deprecated since 4.2: `--consumer-property` (use `--command-property`), `--consumer-config` (use `--command-config`) and `--property` (use `--formatter-property`). `--reject` and `--release` cannot be given together.

What it lacks, compared with `kafka-console-consumer.sh`, says something about share groups: no `--from-beginning`, no `--offset`, no `--partition`. A share consumer does not choose where to read or which partition; the group's share-partition state decides both. Two settings are fixed: the tool sets `share.acknowledgement.mode=explicit` and acknowledges each record itself, ACCEPT by default, right after printing it. Its `client.id` is `console-share-consumer` unless you set one.

`print.delivery=true` is new: it prints each record's **delivery count**, which the next lesson uses. And like the console consumer, it ends a `--timeout-ms` run with an ERROR line and a count, on stderr:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic backlog --partitions 1
Created topic backlog.

$ seq 1 5 | sed 's/^/order-/' | kcat -b localhost:9092 -P -t backlog

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic backlog --group late --timeout-ms 10000
[2026-11-15 03:49:03,986] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleShareConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 0 messages
```

Zero records. The five orders were there before the group `late` existed, and a new share group starts at the end.

The ERROR line and the `TimeoutException` are how the tool ends a bounded read, not a failure: no record came for 10 seconds, so it stopped and reported its count. Unlike the console consumer, it prints no notice about the KIP-848 protocol first; a share group has only the share protocol.

## Where a new group starts

The starting point is a **group config**, `share.auto.offset.reset`, "The strategy to initialize the share-partition start offset":

- **`latest`** (the default): the end of the partition.
- **`earliest`**: the beginning.
- **`by_duration:<duration>`**: the first record newer than now minus the duration, written in ISO 8601 (`by_duration:PT1H` for one hour). "Negative duration is not allowed."

It belongs to the group, not to the consumer, so it is set on the broker with `kafka-configs.sh --entity-type groups`, which [[rebalancing]] used for consumer groups. Set it on a new group, `early`, before its first read:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name early --alter --add-config share.auto.offset.reset=earliest
Completed updating config for group early.

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic backlog --group early --timeout-ms 10000 2>/dev/null
order-1
order-2
order-3
order-4
order-5
```

It applies only while a share-partition has **no start offset written yet**. The broker writes the start offset to `__share_group_state` with the group's first acknowledgement, so a group that has acknowledged nothing, like `late`, still has none, and its next read starts by the setting in force then. Once a group has acknowledged records, changing the setting moves nothing; moving an existing group back is `kafka-share-groups.sh --reset-offsets`, in the lesson on operating share groups.

## Two consumers, one partition

Here is what a consumer group cannot do. The topic `jobs` has one partition; two share consumers in the group `pool` read it at once. Each writes the offsets it gets to its own file.

Two consumer settings make the split easy to see. `share.acquire.mode` "Controls the acquire mode for a share consumer": the default, `batch_optimized`, may take a whole batch of records at a time ("the number of records returned in each poll() call may exceed max.poll.records to align with batch boundaries"), so one consumer could take all twenty records written in one batch. `record_limit` makes `max.poll.records` a hard limit, and with `max.poll.records=1` each fetch takes one record:

```console runnable
$ mkdir -p ~/lab/share-groups

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic jobs --partitions 1
Created topic jobs.

$ for i in 1 2; do kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group pool --command-property share.acquire.mode=record_limit --command-property max.poll.records=1 --formatter-property print.offset=true --timeout-ms 30000 > ~/lab/share-groups/w$i.txt 2>/dev/null & done

$ w=0; until kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group pool --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ w=0; until [ "$(kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group pool --members 2>/dev/null | grep -c ' jobs:0$')" = 2 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group pool --members

GROUP           CONSUMER-ID            HOST            CLIENT-ID              #PARTITIONS  ASSIGNMENT
pool            8C9CPjSeSWynF6_9K_eyFA /127.0.0.1      console-share-consumer 1            jobs:0
pool            ZQDjSlNyQFyzvuoWSA4E8Q /127.0.0.1      console-share-consumer 1            jobs:0
```

The first loop waits for both members, the second until both hold `jobs:0` in `--members`, so they are fetching before any job is written; each gives up after 60 tries, so a missing state cannot hang the lab. Then the members:

- **`CONSUMER-ID`**: a random id the member made up, as under the consumer protocol.
- **`CLIENT-ID`**: `console-share-consumer`.
- **`#PARTITIONS 1`** and **`ASSIGNMENT jobs:0`**, for **both**. The operations guide: "You can see that both members have been assigned the same partition which they are sharing."

Now twenty jobs, and the two files when both consumers have stopped:

```console runnable
$ seq 1 20 | sed 's/^/job-/' | kcat -b localhost:9092 -P -t jobs

$ wait

$ wc -l ~/lab/share-groups/w1.txt ~/lab/share-groups/w2.txt
  9 /home/learner/lab/share-groups/w1.txt
 11 /home/learner/lab/share-groups/w2.txt
 20 total

$ head -n 4 ~/lab/share-groups/w1.txt
Offset:1	job-2
Offset:3	job-4
Offset:5	job-6
Offset:7	job-8

$ cat ~/lab/share-groups/w1.txt ~/lab/share-groups/w2.txt | cut -f2 | sort -V | uniq | wc -l
20
```

Both consumers got records from the same partition, interleaved by offset, and each of the twenty went to exactly one: 9 lines and 11 lines make 20, and together they hold 20 different jobs. Here `w1.txt` started with every other offset, 1, 3, 5 and 7. Offsets count from 0, so offset 1 holds `job-2`. `print.offset=true` put `Offset:N` and a tab before each value; `cut -f2` takes the value back off. The split varies from run to run, because whichever consumer asks first gets the next record, so your counts and offsets will differ.

Why not always use `record_limit`? Every fetch takes one round trip for one record. `batch_optimized` hands out records in the batches they were written in, and prefetches, which is much faster when there is more than one record to go around. The KafkaShareConsumer Javadoc: `record_limit` "is slower but gives the application tighter control on how many records are fetched and when the acquisition locks begin".

How does the coordinator split partitions among members? With the broker's `group.share.assignors`, whose only built-in assignor is `simple` (the default): KIP-932 says it "attempts to balance the number of consumers assigned to the subscribed partitions". With fewer members than partitions each member gets several partitions; with more, several members get the same one. A share group holds at most `group.share.max.size` members, 200 by default.

## The group configs

Like consumer groups since KIP-848, a share group takes dynamic **group configs** that override the broker's defaults, each within bounds the broker sets. From the 4.4 group configs page and source:

| Group config | Default | Broker default and bounds |
| --- | --- | --- |
| `share.auto.offset.reset` | `latest` | none (group only) |
| `share.isolation.level` | `read_uncommitted` | none (group only) |
| `share.record.lock.duration.ms` | 30000 | `group.share.record.lock.duration.ms`; `group.share.min.record.lock.duration.ms` 15000 to `group.share.max.record.lock.duration.ms` 60000 |
| `share.delivery.count.limit` | 5 | `group.share.delivery.count.limit`; `group.share.min.delivery.count.limit` 2 to `group.share.max.delivery.count.limit` 10 |
| `share.partition.max.record.locks` | 2000 | `group.share.partition.max.record.locks`; `group.share.min.partition.max.record.locks` 100 to `group.share.max.partition.max.record.locks` 4000 |
| `share.renew.acknowledge.enable` | `true` | none (group only) |
| `share.session.timeout.ms` | 45000 | `group.share.session.timeout.ms`; 45000 to 60000 |
| `share.heartbeat.interval.ms` | 5000 | `group.share.heartbeat.interval.ms`; 5000 to 15000 |
| `share.assignment.interval.ms` | 1000 | `group.share.assignment.interval.ms`; 0 to 15000 |
| `errors.deadletterqueue.topic.name` | empty: no DLQ | none (group only) |
| `errors.deadletterqueue.copy.record.enable` | `false` | none (group only) |

The delivery and record-lock limits became group configs in 4.3 ("New group configs have been introduced: share.delivery.count.limit, share.partition.max.record.locks and share.renew.acknowledge.enable"), along with their broker bounds, and `share.assignment.interval.ms` came the same release (KIP-1263); the lock duration was a group config from the start. The next lesson uses them, and the last lesson the two `errors.deadletterqueue.*` ones. A value outside the broker's bounds is refused when you set it, with a message naming the range:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name pool --alter --add-config share.delivery.count.limit=20
Error while executing config command with args '--bootstrap-server localhost:9092 --entity-type groups --entity-name pool --alter --add-config share.delivery.count.limit=20'
java.util.concurrent.ExecutionException: org.apache.kafka.common.errors.InvalidConfigurationException: share.delivery.count.limit must be in the range 2 to 10 inclusive.
	at java.base/java.util.concurrent.CompletableFuture.wrapInExecutionException(CompletableFuture.java:345)
	at java.base/java.util.concurrent.CompletableFuture.reportGet(CompletableFuture.java:440)
	at java.base/java.util.concurrent.CompletableFuture.get(CompletableFuture.java:2117)
	at org.apache.kafka.common.internals.KafkaFutureImpl.get(KafkaFutureImpl.java:173)
	at org.apache.kafka.tools.ConfigCommand.alterResourceConfig(ConfigCommand.java:611)
	at org.apache.kafka.tools.ConfigCommand.alterConfig(ConfigCommand.java:259)
	at org.apache.kafka.tools.ConfigCommand.processCommand(ConfigCommand.java:218)
	at org.apache.kafka.tools.ConfigCommand.main(ConfigCommand.java:140)
Caused by: org.apache.kafka.common.errors.InvalidConfigurationException: share.delivery.count.limit must be in the range 2 to 10 inclusive.
```

The message is in the first and last lines, `share.delivery.count.limit must be in the range 2 to 10 inclusive.`; the lines between are the tool's Java stack trace, and the config was not changed.

## One namespace for every kind of group

Group ids are shared between consumer, share and streams groups. KIP-932: "If there's a consumer group with a particular name, you cannot create a share group with the same name." The first use decides the type. Make a consumer group, then try to join it as a share consumer:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic backlog --group billing --from-beginning --timeout-ms 5000 2>/dev/null | wc -l
5

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic backlog --group billing --timeout-ms 10000
[2026-11-15 03:50:46,952] ERROR [ShareConsumer clientId=console-share-consumer, groupId=billing] ShareGroupHeartbeatRequest failed due to unexpected error GROUP_ID_NOT_FOUND: Group billing is not a share group. (org.apache.kafka.clients.consumer.internals.ShareHeartbeatRequestManager)
[2026-11-15 03:50:46,954] ERROR [ShareConsumer clientId=console-share-consumer, groupId=billing] Member RO5BsaZGTbWXftbamt3g0Q with epoch 0 transitioned to fatal state (org.apache.kafka.clients.consumer.internals.ShareMembershipManager)
[2026-11-15 03:50:56,919] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleShareConsumer)
org.apache.kafka.common.errors.GroupIdNotFoundException: Group billing is not a share group.
Processed a total of 0 messages
```

The share consumer was refused because `billing` is a consumer group. Its first heartbeat failed with `GROUP_ID_NOT_FOUND`, the member went into a fatal state, and the tool then stopped with a `GroupIdNotFoundException` instead of the usual `TimeoutException`. That is the error KIP-932 names for using a group of the wrong type: "attempts to perform operations for one kind of group on a group of the incorrect type will fail with a GroupIdNotFoundException". KIP-932 recommends "choosing a naming convention for groups in advance", so the two kinds never collide.

```mistakes
- **Setting share.auto.offset.reset after the group has acknowledged records.** It only applies to a share-partition with no start offset written yet; reset an existing group with kafka-share-groups.sh --reset-offsets.
- **Passing auto.offset.reset or --from-beginning to a share consumer.** Where a share group starts is the group config share.auto.offset.reset, on the broker.
- **Expecting record_limit to be free.** One record per fetch is a round trip per record; keep batch_optimized unless you need the tight limit.
- **Reusing a consumer group's id for a share group.** Group ids are one namespace, and the first use decides the type.
- **Upgrading share.version before every broker runs a release that supports it.** Upgrade the software first, then the feature.
```

## Practice

```quiz
id: run-level
question: A cluster was formatted by Kafka 4.2 and its brokers have since been upgraded to 4.4. What is its share.version until someone changes it?
options:
  - 0
  - text: 1, the level that came with its 4.2 metadata version; dead-letter queues need an upgrade to 2
    correct: true
  - 2, because the brokers run 4.4
  - It has no share.version feature
explain: Feature levels stay where they were until kafka-features.sh upgrade raises them.
```

```quiz
id: run-from-beginning
question: How do you make a brand-new share group read a topic from its first record?
options:
  - Pass --from-beginning to kafka-console-share-consumer.sh
  - Set auto.offset.reset=earliest with --command-property
  - text: Set the group config share.auto.offset.reset=earliest with kafka-configs.sh --entity-type groups before the group first reads
    correct: true
  - Give the consumer --offset earliest
explain: The console share consumer has no --from-beginning; the start is a group config.
```

```quiz
id: run-two-members
question: Two share consumers in one group read a topic with one partition. What does --describe --members show?
options:
  - One member with the partition and one with none
  - text: Both members, each with ASSIGNMENT topic:0
    correct: true
  - Two members with half a partition each
  - An error, because there are more members than partitions
explain: The simple assignor gives a partition to several members of a share group.
```

```quiz
id: run-acquire
question: What does share.acquire.mode=record_limit change?
options:
  - It limits how many records the group may have in flight
  - text: Each poll returns at most max.poll.records records and the consumer does not prefetch
    correct: true
  - It makes records come in offset order
  - It sets the delivery count limit
explain: The default, batch_optimized, may exceed max.poll.records to keep batches whole.
```

```quiz
id: run-bounds
question: You set share.record.lock.duration.ms=120000 on a group. What happens with default broker settings?
options:
  - text: It is refused, because group.share.max.record.lock.duration.ms is 60000
    correct: true
  - It is accepted and locks last two minutes
  - It is accepted but capped at 30000
  - It changes the broker default for every group
explain: Each share group config is bounded by a min and a max broker setting.
```

```task
id: run-shared
title: Two workers on one partition
goal: |
  The topic `tickets` has one partition and 12 records, written before any share group read it. Make the share group `desk` start at the beginning, then read `tickets` with two console share consumers in `desk`, both started in the background and bounded with `--timeout-ms`, writing what they read to `~/lab/share-groups/d1.txt` and `~/lab/share-groups/d2.txt`. While both are members, save the output of `kafka-share-groups.sh --describe --group desk --members` to `~/lab/share-groups/desk-members.txt`.
setup: |
  mkdir -p /home/learner/lab/share-groups
  rm -f /home/learner/lab/share-groups/d1.txt /home/learner/lab/share-groups/d2.txt /home/learner/lab/share-groups/desk-members.txt
  @include shared/reset.sh
  stop_share_consumers
  drop_share_group desk share.auto.offset.reset
  fresh_topic tickets 1
  seq 1 12 | sed 's/^/ticket-/' | kcat -b localhost:9092 -P -t tickets
hints:
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name desk --alter --add-config share.auto.offset.reset=earliest`"
  - "`for i in 1 2; do kafka-console-share-consumer.sh ... --group desk --timeout-ms 20000 > ~/lab/share-groups/d$i.txt 2>/dev/null & done`"
  - "A member can show in `--state` a few seconds before its assignment does. Wait until `kafka-share-groups.sh ... --describe --group desk --members` shows two lines ending in `tickets:0`, then save that output, then `wait`."
checks:
  - name: desk starts at the beginning
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name desk --describe 2>/dev/null | grep -o 'share.auto.offset.reset=earliest' | head -n 1
    expect: share.auto.offset.reset=earliest
  - name: desk-members.txt shows two members, both on tickets:0
    run: awk '$1=="desk" {print $NF}' /home/learner/lab/share-groups/desk-members.txt
    expect: |
      tickets:0
      tickets:0
  - name: the group has finished all 12 records (LAG 0 on partition 0)
    run: kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group desk 2>/dev/null | awk '$1=="desk" {print $3, $5}'
    expect: "0 0"
    within: 60
  - name: together the two files hold each ticket exactly once
    run: cat /home/learner/lab/share-groups/d1.txt /home/learner/lab/share-groups/d2.txt | sort -V | tr '\n' ' '
    expect: "ticket-1 ticket-2 ticket-3 ticket-4 ticket-5 ticket-6 ticket-7 ticket-8 ticket-9 ticket-10 ticket-11 ticket-12"
    within: 60
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name desk --alter --add-config share.auto.offset.reset=earliest
  for i in 1 2; do kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic tickets --group desk --timeout-ms 20000 > ~/lab/share-groups/d$i.txt 2>/dev/null & done
  w=0; until [ "$(kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group desk --members 2>/dev/null | grep -c ' tickets:0$')" = 2 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group desk --members > ~/lab/share-groups/desk-members.txt
  wait
```
