---
id: share-group-dead-letter-queues
title: Dead-letter queues for share groups
summary: "Until 4.4 a share group's archived records simply stopped: rejected or out of attempts, they left no trace but the group's own state. KIP-1191 lets the broker copy each one to a dead-letter topic, with headers saying where it came from and why. This lesson turns it on for a group, reads the DLQ records with and without the original data, breaks the setup on purpose to see what the broker refuses, then settles when to use a share group instead of a consumer group, and how RabbitMQ, SQS, Pulsar, NATS JetStream, Redis Streams and Azure Service Bus handle the same queue problems."
minutes: 45
objectives:
  - Say which records go to a share group's dead-letter queue, and what share.version a cluster needs for it
  - Turn on a DLQ with errors.deadletterqueue.topic.name, a dlq. topic and errors.deadletterqueue.group.enable
  - Read the __dlq.errors.* headers, and copy the original record with errors.deadletterqueue.copy.record.enable
  - Know what the broker does when the DLQ topic is missing, misnamed or not enabled, and what errors.deadletterqueue.auto.create.topics.enable changes
  - Choose between a share group and a consumer group for a workload
  - Compare share groups with RabbitMQ, SQS, Pulsar, NATS JetStream, Redis Streams and Azure Service Bus
sources:
  - title: "KIP-1191: Dead-letter queues for share groups"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1191%3A+Dead-letter+queues+for+share+groups
  - title: "Upgrading: notable changes in 4.4.0"
    url: https://kafka.apache.org/44/getting-started/upgrade/
  - title: "Group configs"
    url: https://kafka.apache.org/44/configuration/group-configs/
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "GroupCoordinatorConfig.java (4.4.0), the cluster DLQ settings"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/group-coordinator/src/main/java/org/apache/kafka/coordinator/group/GroupCoordinatorConfig.java
  - title: "ShareGroupDLQStateManager.java (4.4.0), the DLQ record and its checks"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/server/src/main/java/org/apache/kafka/server/share/dlq/ShareGroupDLQStateManager.java
  - title: "RabbitMQ: quorum queues, poison message handling"
    url: https://www.rabbitmq.com/docs/quorum-queues
  - title: "RabbitMQ: consumer acknowledgements and publisher confirms"
    url: https://www.rabbitmq.com/docs/confirms
  - title: "RabbitMQ: consumers, delivery acknowledgement timeout"
    url: https://www.rabbitmq.com/docs/consumers
  - title: "Amazon SQS: visibility timeout"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html
  - title: "Amazon SQS: dead-letter queues"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-dead-letter-queues.html
  - title: "Apache Pulsar: messaging concepts"
    url: https://pulsar.apache.org/docs/next/concepts-messaging/
  - title: "NATS JetStream: ack responses and redelivery"
    url: https://docs.nats.io/learn/jetstream/acknowledgment
  - title: "NATS JetStream: streams, retention policies"
    url: https://docs.nats.io/nats-concepts/jetstream/streams
  - title: "Redis: streams, consumer groups and claiming"
    url: https://redis.io/docs/latest/develop/data-types/streams/
  - title: "Azure Service Bus: message transfers, locks and settlement"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/message-transfers-locks-settlement
  - title: "Azure Service Bus: dead-letter queues"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-dead-letter-queues
---

## What goes to the DLQ

[[consumer-patterns]] built a dead-letter topic by hand: the consumer catches a failure and produces the record to another topic itself. A share group in 4.4 can have the **broker** do it. The 4.4 notes: "Share groups now support dead-letter queue functionality as outlined in KIP-1191. Any records which are released (beyond max delivery count) or rejected by the share consumer become eligible for DLQ."

So two paths lead there, the two that end in **Archived**:

- **REJECT**: the consumer says the record can never be processed.
- **Out of attempts**: the record's last allowed delivery (`share.delivery.count.limit`) ended in RELEASE or a lock expiry.

No client code changes, and the consumer does not know or care whether a DLQ is configured. The record is archived either way; the DLQ adds a copy. KIP-1191 puts the copy between two states: the record "transitions to the Archiving state, a record is written onto the DLQ topic, and then the record transitions into the Archived state."

It needs `share.version=2`: "Share group DLQ gets enabled when the Kafka feature `share.version` is upgraded to 2." The lab's node is at 2 (the first lesson checked).

## Five settings

| Setting | Where | Default | What it does |
| --- | --- | --- | --- |
| `errors.deadletterqueue.topic.name` | group config | empty | "The name of the topic to be used as the dead-letter queue (DLQ) topic for this share group. If blank (the default), the group does not have a DLQ topic." |
| `errors.deadletterqueue.copy.record.enable` | group config | `false` | "whether to copy the original record onto the DLQ topic, or just write a record containing the context information headers" |
| `errors.deadletterqueue.group.enable` | topic config, on the DLQ topic | `false` | "Enable this topic to be used as a dead-letter queue for share groups." Without it, "attempts to use this topic as a DLQ will be rejected." |
| `errors.deadletterqueue.topic.name.prefix` | cluster (dynamic broker config) | `dlq.` | "The required prefix of topic names used by dead-letter queue topics for share groups. When set to "", there is no restriction" |
| `errors.deadletterqueue.auto.create.topics.enable` | cluster (dynamic broker config) | `false` | whether the broker creates a group's DLQ topic when it does not exist; KIP-1191 says topics it creates get `errors.deadletterqueue.group.enable=true`, and it is independent of `auto.create.topics.enable` |

Three safety catches, then: a DLQ topic must be named `dlq.something` (by default), must say it accepts dead letters, and must exist unless the cluster creates DLQ topics. A DLQ topic name may not start with `__`, which internal topics use.

## A DLQ for one group

A topic of orders, its DLQ topic, and the group `fulfil` pointed at it:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 1
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic dlq.orders --partitions 1 --config errors.deadletterqueue.group.enable=true
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic dlq.orders.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name fulfil --alter --add-config share.auto.offset.reset=earliest,errors.deadletterqueue.topic.name=dlq.orders
Completed updating config for group fulfil.
```

The topic takes `errors.deadletterqueue.group.enable=true` at creation like any other topic config. The `WARNING` is `kafka-topics.sh`'s for any name with a period or an underscore: metric names turn one into the other, so `dlq.orders` and `dlq_orders` would collide. It is only advice, and the topic was created.

Three keyed orders, all rejected by a consumer that prints key and value:

```console runnable
$ printf 'o-1:apple\no-2:pear\no-3:plum\n' | kcat -b localhost:9092 -P -t orders -K:

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic orders --group fulfil --reject --formatter-property print.key=true --timeout-ms 10000 2>/dev/null
o-1	apple
o-2	pear
o-3	plum
```

The broker writes to the DLQ in the background, after the consumer's REJECT has been recorded. Wait for three records in `dlq.orders` (the loop gives up after 60 tries, so a missing state cannot hang the lab), then read them with `kcat`, which prints headers with `%h`:

```console runnable
$ i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic dlq.orders | cut -d: -f3)" = 3 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t dlq.orders -e -q -f 'offset=%o key=%k value=%s\n  headers: %h\n'
%4|1794701672.810|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
offset=0 key= value=
  headers: __dlq.errors.topic=orders,__dlq.errors.partition=0,__dlq.errors.offset=0,__dlq.errors.group=fulfil,__dlq.errors.delivery.count=1,__dlq.errors.message=Offset rejected by client.
offset=1 key= value=
  headers: __dlq.errors.topic=orders,__dlq.errors.partition=0,__dlq.errors.offset=1,__dlq.errors.group=fulfil,__dlq.errors.delivery.count=1,__dlq.errors.message=Offset rejected by client.
offset=2 key= value=
  headers: __dlq.errors.topic=orders,__dlq.errors.partition=0,__dlq.errors.offset=2,__dlq.errors.group=fulfil,__dlq.errors.delivery.count=1,__dlq.errors.message=Offset rejected by client.
```

The `%4|...|CONFWARN|` line is not a record: it is librdkafka's warning, on stderr, that the setting `api.version.request` is deprecated, which comes from how this kcat build sets up its client, as [[first-steps]] explained. `-q` does not silence it, and it changes nothing in what is read.

- **`kafka-get-offsets.sh ... | cut -d: -f3`**: the tool prints `dlq.orders:0:3`, topic, partition and end offset; the loop waits for 3.
- **`-f '...%o ... %k ... %s ... %h'`**: offset, key, value and headers; `-e` stops at the end, `-q` drops kcat's own messages.
- **`key=` and `value=` empty**: by default the DLQ record has **no key and no value**. The 4.4 notes: "The records sent to the DLQ topic by default only contain source record metadata like group, topic name, partition id, offset and delivery count."

The headers, all named `__dlq.errors.*`:

| Header | Value |
| --- | --- |
| `__dlq.errors.topic` | the topic the record came from |
| `__dlq.errors.partition` | its partition, as text |
| `__dlq.errors.offset` | its offset, as text |
| `__dlq.errors.group` | the share group that gave up on it |
| `__dlq.errors.delivery.count` | how many deliveries it had |
| `__dlq.errors.message` | why: `Offset rejected by client.` or `Offset delivery count exceeded the threshold.` |

The source partition decides the DLQ partition: the 4.4 broker writes to partition (source partition modulo the DLQ topic's partition count), and with `acks=-1`, all in-sync replicas.

Metadata only is often enough: the topic, partition and offset find the record in the source topic, as long as retention still holds it. To keep the record itself, copy it:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name fulfil --alter --add-config errors.deadletterqueue.copy.record.enable=true
Completed updating config for group fulfil.

$ printf 'o-4:fig\n' | kcat -b localhost:9092 -P -t orders -K:

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic orders --group fulfil --reject --timeout-ms 10000 2>/dev/null
fig

$ i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic dlq.orders | cut -d: -f3)" = 4 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t dlq.orders -o 3 -e -q -f 'offset=%o key=%k value=%s\n  headers: %h\n'
%4|1794701695.006|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
offset=3 key=o-4 value=fig
  headers: __dlq.errors.topic=orders,__dlq.errors.partition=0,__dlq.errors.offset=3,__dlq.errors.group=fulfil,__dlq.errors.delivery.count=1,__dlq.errors.message=Offset rejected by client.
```

The same warning comes first, then the copy: `key=o-4 value=fig`. Now the key, the value and any headers of the original come along; the 4.4 broker gives each DLQ record the time it was written to the DLQ as its timestamp. KIP-1191: the `__dlq.errors.*` headers overwrite same-named headers of the original, and if the original is already gone (deleted by retention or compaction) the DLQ record has no original data.

The other path, running out of attempts. Lower the limit to 2 and release instead of rejecting:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name fulfil --alter --add-config share.delivery.count.limit=2
Completed updating config for group fulfil.

$ printf 'o-5:kiwi\n' | kcat -b localhost:9092 -P -t orders -K:

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic orders --group fulfil --release --formatter-property print.delivery=true --timeout-ms 10000 2>/dev/null
Delivery:1	kiwi
Delivery:2	kiwi

$ i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic dlq.orders | cut -d: -f3)" = 5 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t dlq.orders -o 4 -e -q -f 'value=%s\n  headers: %h\n'
%4|1794701717.908|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
value=kiwi
  headers: __dlq.errors.topic=orders,__dlq.errors.partition=0,__dlq.errors.offset=4,__dlq.errors.group=fulfil,__dlq.errors.delivery.count=2,__dlq.errors.message=Offset delivery count exceeded the threshold.
```

Two deliveries, both released; the second was the last allowed, so the record was archived and copied with `delivery.count=2` and the other message.

## When the broker will not write

A DLQ write that cannot happen does not stop the group: the record is archived anyway. KIP-1191: for errors that are not retriable, the broker logs an error and the record moves to Archived without a DLQ copy. So a mistake in the setup loses dead letters quietly. The checks the 4.4 broker makes before each write, in order:

1. The group has a DLQ topic name, not starting with `__`.
2. If the topic exists, it has `errors.deadletterqueue.group.enable=true`: otherwise `DLQ is not enabled on configured DLQ topic`.
3. If it does not exist, the cluster creates DLQ topics: otherwise `DLQ topic does not exist and auto create is disabled on cluster`.
4. The name starts with `errors.deadletterqueue.topic.name.prefix`: otherwise `Configured DLQ topic name does not comply with the DLQ topic prefix`.

See check 3 fail, with a group pointed at a topic that does not exist:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name lost --alter --add-config share.auto.offset.reset=earliest,errors.deadletterqueue.topic.name=dlq.missing
Completed updating config for group lost.

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic orders --group lost --reject --timeout-ms 10000 2>/dev/null | wc -l
5

$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -c dlq.missing
0

$ grep -o 'DLQ topic does not exist and auto create is disabled[^,]*' /var/log/kafka/server.log | tail -n 1
DLQ topic does not exist and auto create is disabled on cluster for share group: lost
```

Five rejected, none copied, and the only sign is a line in the broker log, `/var/log/kafka/server.log`. The `grep` stops at the first comma; the full message goes on to name the topic, `dlq.missing`. Check 1 is the one caught early, when the config is set:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name lost --alter --add-config errors.deadletterqueue.topic.name=__bad
Error while executing config command with args '--bootstrap-server localhost:9092 --entity-type groups --entity-name lost --alter --add-config errors.deadletterqueue.topic.name=__bad'
java.util.concurrent.ExecutionException: org.apache.kafka.common.errors.InvalidConfigurationException: errors.deadletterqueue.topic.name: DLQ topic name must not start with '__'
	at java.base/java.util.concurrent.CompletableFuture.wrapInExecutionException(CompletableFuture.java:345)
	at java.base/java.util.concurrent.CompletableFuture.reportGet(CompletableFuture.java:440)
	at java.base/java.util.concurrent.CompletableFuture.get(CompletableFuture.java:2117)
	at org.apache.kafka.common.internals.KafkaFutureImpl.get(KafkaFutureImpl.java:173)
	at org.apache.kafka.tools.ConfigCommand.alterResourceConfig(ConfigCommand.java:611)
	at org.apache.kafka.tools.ConfigCommand.alterConfig(ConfigCommand.java:259)
	at org.apache.kafka.tools.ConfigCommand.processCommand(ConfigCommand.java:218)
	at org.apache.kafka.tools.ConfigCommand.main(ConfigCommand.java:140)
Caused by: org.apache.kafka.common.errors.InvalidConfigurationException: errors.deadletterqueue.topic.name: DLQ topic name must not start with '__'
```

The group config check refuses the name before anything is written; the lines between the first and the last are the tool's Java stack trace.

With `errors.deadletterqueue.auto.create.topics.enable`, a missing DLQ topic is created instead. It is a cluster-wide dynamic setting, so `kafka-configs.sh --entity-type brokers --entity-default` changes it without a restart:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config errors.deadletterqueue.auto.create.topics.enable=true
Completed updating default config for brokers in the cluster.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name auto --alter --add-config share.auto.offset.reset=earliest,errors.deadletterqueue.topic.name=dlq.auto
Completed updating config for group auto.

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic orders --group auto --reject --timeout-ms 10000 2>/dev/null | wc -l
5

$ i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic dlq.auto 2>/dev/null | cut -d: -f3)" = 5 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name dlq.auto --describe
Dynamic configs for topic dlq.auto are:
  errors.deadletterqueue.group.enable=true sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:errors.deadletterqueue.group.enable=true}
  message.timestamp.type=CreateTime sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:message.timestamp.type=CreateTime, DEFAULT_CONFIG:log.message.timestamp.type=CreateTime}

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --delete-config errors.deadletterqueue.auto.create.topics.enable
Completed updating default config for brokers in the cluster.
```

The broker created `dlq.auto` with `errors.deadletterqueue.group.enable=true`, as KIP-1191 says, and wrote the five records (the loop waited for its end offset to reach 5). It also pinned `message.timestamp.type=CreateTime` on the topic: the broker stamps each DLQ record with the time it writes it, and a cluster default of `LogAppendTime` would otherwise replace that stamp. The topic's partitions and replicas come from the cluster defaults. The last command puts the default back. Auto-creation is convenient, and it is off by default for the usual reason: a typo in a group config then makes a topic instead of an error.

What else to know:

- **Duplicates are possible.** KIP-1191: the DLQ write is not atomic with the share-group state write, so in rare cases one archived record gives more than one DLQ record. Readers of a DLQ should tolerate them; the `__dlq.errors.topic`, `partition` and `offset` headers identify the record.
- **The DLQ is an ordinary topic.** It has its own retention, replicas and ACLs, and any consumer can read it. To retry a record after a fix, produce it back to the source topic (with `copy.record.enable`, its key and value are right there).
- **Watch it.** KIP-1191 adds group-tagged meters to `ShareGroupMetrics`: `DeadLetterQueueRecordCount`, `DeadLetterQueueTotalProduceRequestsPerSec` and `DeadLetterQueueFailedProduceRequestsPerSec`; the last one is the alarm for dead letters being lost.

```mistakes
- **Naming the DLQ topic orders-dlq.** The default prefix is dlq., so the broker refuses to write and the records are archived without a copy.
- **Creating the DLQ topic without errors.deadletterqueue.group.enable=true.** Same result: no copy, one broker log line.
- **Expecting the original key and value in the DLQ by default.** Set errors.deadletterqueue.copy.record.enable=true, or look the record up by its headers while retention keeps it.
- **Relying on the DLQ for every archived record without watching DeadLetterQueueFailedProduceRequestsPerSec.** A failed DLQ write is logged, not retried forever.
- **Assuming exactly one DLQ record per failure.** The write is not atomic with the state write; duplicates are rare but possible.
```

## Share group or consumer group?

Both read the same topics; the question is how the work should be shared. KIP-932 and the 4.2 notes put the line where this module did: share groups "in cases where records are processed one at a time, rather than as part of an ordered stream".

| The workload | Use |
| --- | --- |
| Order per key matters (account balances, a table's change log, a state machine) | consumer group |
| Stateful processing, joins, windows (Kafka Streams) | consumer group (streams group) |
| Exactly-once read-process-write ([[transactions-and-exactly-once]]) | consumer group |
| Independent jobs (emails, thumbnails, webhooks, API calls) | share group |
| More workers than partitions, or a worker count that follows the load | share group |
| Jobs of very different lengths, where one slow job must not hold up others | share group |
| Per-record retry and give-up, with the broker counting attempts | share group |
| Replay from a point in time | either: `--reset-offsets` exists for both |

Two cases are less obvious. A topic with a few partitions and slow, independent processing used to push teams to over-partition or to write their own thread pool with per-record offset tracking. A share group does that bookkeeping in the broker. On the other hand, a share group costs the broker more state: a lock and a state per in-flight record, written to `__share_group_state`, where a consumer group stores one offset per partition. For fast, cheap records a consumer group is the leaner choice, even when order does not matter.

And both can read one topic: a consumer group keeps an ordered projection while a share group of workers sends one email per record.

## How others do it

Share groups bring Kafka into the territory of the classic queues. The questions are the same everywhere: how a message is held while a consumer works on it, how a consumer says "failed, try again" or "failed, never again", how many tries a message gets, and where it goes after the last one.

| System | While a consumer works | Negative answer | Tries | After the last try | Order |
| --- | --- | --- | --- | --- | --- |
| Kafka share group (4.4) | acquisition lock, 30 s (15 to 60 s), RENEW to extend | RELEASE (retry), REJECT (never) | `share.delivery.count.limit` 5 (2 to 10) | archived; copied to a `dlq.` topic if configured | none across batches |
| RabbitMQ quorum queue | held until ack or channel close; delivery acknowledgement timeout 30 min | `basic.nack`/`basic.reject`, `requeue=true` or `false` | delivery limit 20 (since 4.0) | dropped, or dead-lettered through a DLX | queue order, lost with several consumers |
| Amazon SQS | visibility timeout, 30 s default, up to 12 h; `ChangeMessageVisibility` | let it time out, or set visibility to 0 | `maxReceiveCount` in the redrive policy | moved to the DLQ queue; redrive moves it back | none (standard), per group (FIFO) |
| Pulsar shared / key_shared | ack timeout, off by default | negative ack, redelivered after a delay (1 min default) | `maxRedeliverCount` | `<topic>-<subscription>-DLQ` topic | none (shared), per key (key_shared) |
| NATS JetStream | `AckWait` 30 s; in-progress resets it | nak (with optional delay), term | `MaxDeliver`, -1 (no limit) by default | advisory on `$JS.EVENT.ADVISORY.CONSUMER.MAX_DELIVERIES...`; message stays in the stream | none across workers |
| Redis Streams group | pending entries list, no timer; others claim after an idle time | none built in; `XNACK` from 8.8 | delivery counter in `XPENDING` | none built in: the application moves it | none across consumers |
| Azure Service Bus | peek-lock, 1 min default, 5 min max, renewable | Abandon (retry), DeadLetter (never), Defer | `MaxDeliveryCount` 10 | `$deadletterqueue` subqueue, kept until removed | sessions for order |

What the rows say:

- **RabbitMQ** is the queue most share-group users come from. Consumers on one queue "receive messages from it in a round-robin fashion" ([consumers](https://www.rabbitmq.com/docs/consumers)). A consumer acks, or answers `basic.nack`/`basic.reject`: with `requeue=true` "the broker will requeue the delivery", with `requeue=false` the message goes to a dead-letter exchange if one is configured, "otherwise it will be discarded" ([confirms](https://www.rabbitmq.com/docs/confirms)): RELEASE and REJECT. Quorum queues count deliveries in the `x-delivery-count` header, and "Starting with RabbitMQ 4.0, the delivery limit for quorum queues defaults to 20"; past it "the message will be dropped (removed) or dead-lettered (if a DLX is configured)" ([quorum queues](https://www.rabbitmq.com/docs/quorum-queues)). For dead letters that survive a crash, set `dead-letter-strategy` to `at-least-once` with `overflow` `reject-publish`. Instead of a lock, RabbitMQ has a delivery acknowledgement timeout, "The default timeout is 30 minutes"; when it fires the messages "are returned to the queue for redelivery". The sandbox runs RabbitMQ 4.0.5: the 4.3 changes on those pages (counting only real failures, the `x-acquired-count` header, timeouts on quorum queues only, delayed retry) are not in it. The big difference: an acked message is deleted, so a RabbitMQ queue cannot be replayed; a share group can be reset.
- **Amazon SQS** has the closest lock model. A received message "remains in the queue but becomes temporarily invisible to other consumers"; "The default visibility timeout for a queue is 30 seconds", extendable with `ChangeMessageVisibility` but with "a maximum limit of 12 hours from when the message is first received" ([visibility timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)), the cousin of RENEW. Setting the timeout to 0 "immediately makes the message available", a RELEASE. A redrive policy's `maxReceiveCount` is "the number of times a consumer can receive a message from a source queue before it is moved to a dead-letter queue", and DLQ redrive moves messages back ([dead-letter queues](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-dead-letter-queues.html)). There is no REJECT: a consumer that gives up deletes the message or lets it reach the receive count. Standard queues allow "approximately 120,000 in-flight messages", the counterpart of `share.partition.max.record.locks`.
- **Pulsar** has had share groups' model for years as subscription types. "Shared subscriptions do not guarantee message ordering or support cumulative acknowledgment"; **Key_Shared** keeps "messages with the same key or same ordering key" on one consumer, which share groups do not offer ([messaging concepts](https://pulsar.apache.org/docs/next/concepts-messaging/)). Negative acks redeliver after a delay ("the default value is 1 min"); the ack timeout is "disabled" by default. The dead letter topic, named "<topicname>-<subscriptionname>-DLQ", takes messages past `maxRedeliverCount`, and a retry letter topic holds messages to consume again later. Pulsar is taught from its docs here ([[pulsar-and-the-rest]]).
- **NATS JetStream** has the richest set of answers. Ack; nak, "redeliver this message", optionally after a delay; term, "This message can never be handled, so don't deliver it again to anyone"; and in-progress, which "resets the AckWait timer so a long job doesn't trip redelivery" ([acknowledgment](https://docs.nats.io/learn/jetstream/acknowledgment)): ACCEPT, RELEASE, REJECT and RENEW, one for one. `AckWait` "defaults to 30 seconds"; `MaxDeliver` "The default is `-1`, which means no limit". "JetStream has no built-in dead-letter queue": at the limit the server publishes an advisory and the message stays in the stream, so a dead-letter flow is code that listens for advisories. A stream with `WorkQueuePolicy` retention deletes each message once acked ([streams](https://docs.nats.io/nats-concepts/jetstream/streams)). [[nats-jetstream-compared]] runs it beside Kafka.
- **Redis Streams** consumer groups keep a pending entries list: for each entry, the consumer, "the *idle time* in milliseconds ... and finally the number of times that a given message was delivered" ([streams](https://redis.io/docs/latest/develop/data-types/streams/)). There is no lock timer: "A consumer has to inspect the list of pending messages, and will have to claim specific messages", with `XCLAIM` or `XAUTOCLAIM` and a minimum idle time, "otherwise the server will leave the messages pending forever". No delivery limit or DLQ is built in; the application reads the counter and moves a poison entry to another stream. Redis 8.8 added `XNACK`, which "Releases claimed messages back to the group's PEL without acknowledging them". The Redis course covers this in its consumer groups module.
- **Azure Service Bus** is the closest managed match. Peek-lock: "the service holds an exclusive lock so that other competing receivers can't see it"; "The default value for the lock duration is 1 minute", "The maximum value is 5 minutes", and the lock can be renewed. Complete is ACCEPT, Abandon is RELEASE, DeadLetter is REJECT straight to the DLQ ([locks and settlement](https://learn.microsoft.com/en-us/azure/service-bus-messaging/message-transfers-locks-settlement)). The delivery limit "default value is 10"; past it the message goes to the queue's own dead-letter subqueue with the reason `MaxDeliveryCountExceeded`, and "There's no automatic cleanup of the DLQ" ([dead-letter queues](https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-dead-letter-queues)). Sessions give ordered processing per session id. [[cloud-services-compared]] puts it beside SQS and Pub/Sub.

The pattern: every queue holds a message for one consumer for a while, lets it say "again" or "never", counts tries and has somewhere for the last failures to go. Kafka share groups now have all four, with two things the classic queues lack: the records stay in the log after they are done, so a share group can be reset and replay, and the same topic can feed ordered consumer groups at the same time. What they lack is per-key ordering (Pulsar's Key_Shared, SQS FIFO groups, Service Bus sessions) and a delay before a retry (Pulsar's negative-ack delay, a NATS nak with a delay); for those, the retry topics of [[consumer-patterns]] are still the Kafka answer.

When you would pick each, for a work queue:

- **Kafka share groups** when the jobs already live in Kafka, you want to replay them, or the same events also feed ordered consumers, and per-key order and delayed retries are not needed.
- **RabbitMQ quorum queues** for a self-hosted work queue with routing, priorities and dead-letter exchanges, where messages are deleted when done.
- **SQS** for a managed queue on AWS with nothing to run, up to 12 hours per message.
- **Pulsar** when one platform must offer shared, key-ordered and exclusive subscriptions on the same topic.
- **NATS JetStream** for a light work queue in one small server, with the full set of ack answers.
- **Azure Service Bus** for a managed queue on Azure with sessions for ordered work and a built-in DLQ.
- **Redis Streams** when Redis is already there and the application can claim and dead-letter for itself.

## Practice

```quiz
id: dlq-paths
question: With a DLQ configured, which records does a share group copy to it?
options:
  - Every record the group reads
  - Records whose acquisition lock expired once
  - text: Records that are archived, by a REJECT or by running out of delivery attempts
    correct: true
  - Records that were RELEASEd, on every release
explain: The 4.4 notes - "Any records which are released (beyond max delivery count) or rejected by the share consumer become eligible for DLQ."
```

```quiz
id: dlq-version
question: A cluster upgraded from 4.2 to 4.4 runs share groups, and setting errors.deadletterqueue.topic.name on a group produces no DLQ records. What is the first thing to check?
options:
  - That the consumers run the 4.4 client
  - text: That share.version is 2, with kafka-features.sh describe
    correct: true
  - That auto.create.topics.enable is true
  - That the group uses explicit acknowledgement
explain: DLQs need share.version=2, which an upgraded cluster does not get until kafka-features.sh upgrade raises it.
```

```quiz
id: dlq-default-record
question: With default settings, what does a share-group DLQ record contain?
options:
  - The original key, value and headers
  - text: No key or value, and __dlq.errors.* headers naming the topic, partition, offset, group, delivery count and reason
    correct: true
  - Only the original value
  - A JSON document describing the failure
explain: errors.deadletterqueue.copy.record.enable=true copies the original record as well.
```

```quiz
id: dlq-prefix
question: A group's errors.deadletterqueue.topic.name is orders-dead, the topic exists with errors.deadletterqueue.group.enable=true, and the cluster settings are default. What happens to a rejected record?
options:
  - It is copied to orders-dead
  - The REJECT fails and the record is redelivered
  - text: It is archived without a DLQ copy, because the name lacks the required dlq. prefix; the broker logs an error
    correct: true
  - The broker renames the topic to dlq.orders-dead
explain: errors.deadletterqueue.topic.name.prefix defaults to dlq.; a failed DLQ write never blocks the group.
```

```quiz
id: dlq-choose
question: Which workload fits a consumer group better than a share group?
options:
  - Sending one email per signup, with spikes of traffic
  - Resizing uploaded images of very different sizes
  - text: Applying account transactions, where each account's events must be applied in order
    correct: true
  - Calling a flaky webhook, retrying each failure a few times
explain: Share groups give up ordering; per-key order needs one reader per partition.
```

```quiz
id: dlq-others
question: Which system's acknowledgements match ACCEPT, RELEASE, REJECT and RENEW most closely?
options:
  - Redis Streams (XACK only)
  - text: NATS JetStream (ack, nak, term, in-progress)
    correct: true
  - Amazon SQS standard queues (delete only)
  - Kafka consumer groups (commit)
explain: Term never redelivers, nak redelivers, and in-progress resets AckWait.
```

```task
id: dlq-intake
title: A dead-letter queue for the intake group
goal: |
  The topic `forms` (one partition) holds three records that can never be processed. Give the share group `intake` a dead-letter queue: create the topic `dlq.forms` (one partition) so that it accepts dead letters, and set group configs on `intake` so that it starts at the beginning, uses `dlq.forms` as its DLQ, and copies the original records into it. Then read `forms` once in `intake` with a bounded console share consumer that rejects every record.
setup: |
  @include shared/reset.sh
  stop_share_consumers
  drop_share_group intake share.auto.offset.reset errors.deadletterqueue.topic.name errors.deadletterqueue.copy.record.enable
  drop_topic dlq.forms
  fresh_topic forms 1
  printf 'form-1\nform-2\nform-3\n' | kcat -b localhost:9092 -P -t forms
hints:
  - "`kafka-topics.sh ... --create --topic dlq.forms --partitions 1 --config errors.deadletterqueue.group.enable=true`"
  - "One call for the group: `--entity-type groups --entity-name intake --alter --add-config share.auto.offset.reset=earliest,errors.deadletterqueue.topic.name=dlq.forms,errors.deadletterqueue.copy.record.enable=true`"
  - "`kafka-console-share-consumer.sh ... --topic forms --group intake --reject --timeout-ms 20000`"
checks:
  - name: dlq.forms accepts dead letters
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name dlq.forms --describe 2>/dev/null | grep -o 'errors.deadletterqueue.group.enable=true' | head -n 1
    expect: errors.deadletterqueue.group.enable=true
  - name: intake has finished all three records (LAG 0 on partition 0)
    run: kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group intake 2>/dev/null | awk '$1=="intake" {print $3, $5}'
    expect: "0 0"
    within: 30
  - name: dlq.forms holds copies of the three records
    run: kcat -b localhost:9092 -C -t dlq.forms -e -q -f '%s\n' 2>/dev/null | sort -u
    expect: |
      form-1
      form-2
      form-3
    within: 60
  - name: each was rejected by intake
    run: kcat -b localhost:9092 -C -t dlq.forms -e -q -f '%h\n' 2>/dev/null | grep '__dlq.errors.group=intake' | grep 'Offset rejected by client' | grep -o '__dlq.errors.offset=[0-9]*' | sort -u
    expect: |
      __dlq.errors.offset=0
      __dlq.errors.offset=1
      __dlq.errors.offset=2
    within: 60
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic dlq.forms --partitions 1 --config errors.deadletterqueue.group.enable=true
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name intake --alter --add-config share.auto.offset.reset=earliest,errors.deadletterqueue.topic.name=dlq.forms,errors.deadletterqueue.copy.record.enable=true
  kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic forms --group intake --reject --timeout-ms 20000 2>/dev/null
```
