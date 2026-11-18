---
id: the-landscape
title: The landscape at a glance
summary: "Kafka is one of a dozen systems that move events between programs. Place RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis Streams, the cloud services and the new diskless designs on one map, by the questions from the last lesson: queue or log, what a read does, replay, ordering and protocol. Then set a topic's retention to match a cloud stream's longest."
minutes: 40
objectives:
  - Place each major messaging and streaming system on a map of queues and logs
  - Say which systems speak the Kafka protocol, and what that does and does not promise
  - Compare retention and replay across Kafka, RabbitMQ streams, NATS JetStream, Pulsar, Kinesis and SQS
  - Say what diskless Kafka is and why object storage changes the cost of running Kafka
  - Read a topic's retention with `kafka-configs.sh` and create a topic with its own retention
sources:
  - title: "RabbitMQ: Streams and Super Streams"
    url: https://www.rabbitmq.com/docs/streams
  - title: "RabbitMQ: Queues"
    url: https://www.rabbitmq.com/docs/queues
  - title: "NATS: JetStream"
    url: https://docs.nats.io/nats-concepts/jetstream
  - title: "NATS: Streams"
    url: https://docs.nats.io/nats-concepts/jetstream/streams
  - title: "Redpanda: Introduction to Redpanda (vendor documentation)"
    url: https://docs.redpanda.com/current/get-started/intro-to-events/
  - title: "Apache Pulsar: Messaging concepts"
    url: https://pulsar.apache.org/docs/next/concepts-messaging/
  - title: "Redis streams"
    url: https://redis.io/docs/latest/develop/data-types/streams/
  - title: "Amazon Kinesis Data Streams: Terminology and concepts"
    url: https://docs.aws.amazon.com/streams/latest/dev/key-concepts.html
  - title: "Amazon SQS visibility timeout"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html
  - title: "Google Cloud Pub/Sub overview"
    url: https://docs.cloud.google.com/pubsub/docs/overview
  - title: "Apache Kafka protocol support in Azure Event Hubs"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/azure-event-hubs-apache-kafka-overview
  - title: "KIP-1150: Diskless Topics"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1150:+Diskless+Topics
---

## Why a map

Every system in this lesson moves messages from producers to consumers, and every vendor's page says theirs is fast, durable and scalable. The useful differences are in the questions of the last lesson: does a read delete the message or move a position? Can a reader go back? What order is promised, and over what? Who runs it, and what does it speak on the wire?

This lesson gives the first answer for each, on one map. Part 9 of the course comes back to each product: it runs RabbitMQ, NATS JetStream and Redpanda beside Kafka in the sandbox ([[rabbitmq-compared]], [[nats-jetstream-compared]], [[redpanda-compared]]), and teaches Pulsar, the cloud services and the diskless designs from their documentation ([[pulsar-and-the-rest]], [[cloud-services-compared]], [[diskless-kafka]]). From Part 2 on, every module ends with a section on how the others handle that module's problem.

A note on sources: a product's own documentation is the best source for how it works, and the worst for how it compares. Where a claim comes from a vendor, this course says so.

## Systems you run yourself

**RabbitMQ** is a message broker. Producers publish to **exchanges**, which route messages to **queues** by rules (direct, topic, fanout, headers), and consumers get messages pushed to them. Its classic and quorum queues delete a message once it is acknowledged. It also has **streams**, which "model an append-only log of messages that can be repeatedly read until they expire", with "non-destructive consumer semantics": a consumer attaches at `first`, `last`, `next`, an offset or a timestamp ([Streams](https://www.rabbitmq.com/docs/streams)). So RabbitMQ is a queue broker that also has logs. Open source under the MPL 2.0.

**NATS** is a small, fast messaging system built around **subjects**. Core NATS delivers "at most once": a subscriber that is not connected misses the message. **JetStream** adds persistence: a **stream** stores the messages of some subjects, consumers read and acknowledge them, and unacknowledged ones are redelivered. A stream's retention policy decides what a read does: `Limits` (the default) keeps messages "until it hits a limit (size, age, or count)", like a log, while `Interest` and `WorkQueue` "delete messages once a consumer has read them", like a queue ([Streams](https://docs.nats.io/nats-concepts/jetstream/streams)). One binary, Apache 2.0.

**Redpanda** is a separate implementation of the Kafka protocol, written in C++ as a single binary, with Raft replication for every partition. Kafka clients and tools work against it unchanged: Redpanda says it is "compatible with the Kafka API, so it works with the full ecosystem of tools and integrations built on Kafka" ([Redpanda docs](https://docs.redpanda.com/current/get-started/intro-to-events/)). Its documentation also claims "up to 10x lower p99 latencies"; that is a vendor's claim, disputed by other vendors' benchmarks, and [[redpanda-compared]] looks at the argument. Source-available, not open source; the Redpanda module explains its licences.

**Apache Pulsar** separates serving from storage: stateless **brokers** handle producers and consumers, and **Apache BookKeeper** stores the data. A topic has **subscriptions**, and each subscription's type chooses queue or stream behaviour: `Exclusive` and `Failover` give one consumer the whole stream in order, `Shared` spreads messages round-robin over many consumers like a queue, and `Key_Shared` spreads them while keeping each key on one consumer. By default Pulsar deletes messages once every subscription has acknowledged them, and keeps them longer only if retention is set ([Messaging concepts](https://pulsar.apache.org/docs/next/concepts-messaging/)). Apache 2.0.

**Redis Streams** are a data type inside Redis: "a data structure that acts like an append-only log", with consumer groups that split entries between consumers, which the Redis docs compare to "what Kafka (TM) does with consumer groups" ([Redis streams](https://redis.io/docs/latest/develop/data-types/streams/)). Acknowledging an entry does not delete it; trimming does. The stream lives in memory, so it suits small, fast streams, not months of history. The Redis course's streams modules teach it in full.

## Cloud services

**Amazon Kinesis Data Streams** is a managed log. A stream is a set of **shards**, each a sequence of records with sequence numbers, chosen by a partition key: the same shape as Kafka's partitions. Each shard takes up to 1 MB or 1,000 records a second in and 2 MB a second out, and records are kept 24 hours by default, up to 365 days ([Kinesis concepts](https://docs.aws.amazon.com/streams/latest/dev/key-concepts.html)). It does not speak the Kafka protocol.

**Amazon SQS** is a managed queue: received messages are hidden for a visibility timeout (30 seconds by default, at most 12 hours) and deleted by the consumer when processed; standard queues are at-least-once with best-effort order, FIFO queues keep order per message group ([SQS visibility timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)). **SNS** fans a message out to many subscribers, often to several SQS queues.

**Google Cloud Pub/Sub** is a managed messaging service that, in Google's words, "combines the horizontal scalability of Apache Kafka and Pulsar" with features of brokers such as RabbitMQ, like dead-letter queues and filtering, and scales by "per-message parallelism" rather than partitions ([Pub/Sub overview](https://docs.cloud.google.com/pubsub/docs/overview)).

**Azure Event Hubs** is a managed partitioned log with a Kafka endpoint: Kafka clients connect by changing only their configuration, on the Standard, Premium and Dedicated tiers. Microsoft maps the concepts one to one: a Kafka cluster is a namespace, a topic is an event hub, and partitions, consumer groups and offsets keep their names ([Event Hubs for Kafka](https://learn.microsoft.com/en-us/azure/event-hubs/azure-event-hubs-apache-kafka-overview)). **Azure Service Bus** is Azure's queue broker, with queues, topics, sessions and dead-letter queues.

**Managed Kafka** is real Apache Kafka run for you: Amazon MSK, Google Cloud Managed Service for Apache Kafka, Confluent Cloud, Aiven and others. What they add, and what they hide, is in [[cloud-services-compared]].

## Diskless Kafka

Kafka was designed for brokers with local disks, replicating each partition to brokers in other availability zones. In the cloud, that replication is expensive: KIP-1150 notes that "two out of the 3 major clouds charge for cross-availability-zone traffic" ([KIP-1150](https://cwiki.apache.org/confluence/display/KAFKA/KIP-1150:+Diskless+Topics)).

**Diskless** designs write data straight to object storage such as S3, which is already replicated across zones, and use local disk only as a cache. The price is latency: KIP-1150 says diskless topics "will incur higher produce latency", and they trade cost against latency per topic. KIP-1150 is accepted in Apache Kafka but not part of 4.4. Products already built this way include WarpStream (now part of Confluent), AutoMQ, Bufstream and Redpanda's Cloud Topics; [[diskless-kafka]] compares them.

## The first map

| System | Shape | What a read does | Replay | Order | Kafka protocol | Where it runs |
| --- | --- | --- | --- | --- | --- | --- |
| Apache Kafka | Log (plus share groups for queue use) | Moves the group's offset | Yes, any retained offset | Per partition | Yes, the reference | Self-hosted or managed |
| RabbitMQ queues | Queue | Deletes on ack | No | FIFO per queue, until redelivery | No | Self-hosted or managed |
| RabbitMQ streams | Log | Moves the consumer's offset | Yes, by offset or time | Per stream | No | Self-hosted or managed |
| NATS JetStream | Log or queue, by retention policy | Limits: moves position; WorkQueue: deletes | Yes, by sequence or time (Limits) | Per stream | No | Self-hosted or managed |
| Redpanda | Log | Moves the group's offset | Yes | Per partition | Yes, a reimplementation | Self-hosted or managed |
| Apache Pulsar | Log with queue-style subscriptions | Acks per subscription; deleted when all have acked, unless retained | With retention, by message id or time | Per partition (Exclusive, Failover) | Not natively | Self-hosted or managed |
| Redis Streams | Log in memory | Moves the group's last-read id | Yes, until trimmed | Per stream | No | Self-hosted or managed |
| Amazon Kinesis | Log | Moves the reader's position | Yes, within 24 h to 365 d | Per shard | No | AWS only |
| Amazon SQS | Queue | Deleted by the consumer | No | FIFO queues: per message group | No | AWS only |
| Google Pub/Sub | Queue-like, per-message | Acked per subscription | With seek, if the topic or subscription keeps acked messages | With ordering keys | No | Google Cloud only |
| Azure Event Hubs | Log | Moves the reader's offset | Yes, within retention | Per partition | Yes, an endpoint | Azure only |
| Azure Service Bus | Queue | Completed messages are removed | No | With sessions | No | Azure only |
| Diskless Kafka | Log on object storage | Moves the group's offset | Yes | Per partition | Yes | Mostly managed |

Three things to take from it now:

- **"Speaks Kafka" is not "is Kafka".** Redpanda, Event Hubs and the diskless products accept Kafka clients, but each implements some features and versions and not others. Event Hubs, for one, lists Kafka Streams and transactions as public preview features on its Premium and Dedicated tiers only. Check the feature you need, not the logo.
- **The line between queues and logs is blurring.** RabbitMQ added streams, NATS JetStream is both, Pulsar's subscription types are both, and Kafka added share groups. The question is no longer which product but which behaviour a given flow needs.
- **Retention is the line that does not blur.** How long the data stays, and whether reading removes it, decides whether you can replay, add a new reader next month, or rebuild a table from history.

## Retention, side by side

A Kafka topic's retention is a per-topic setting, `retention.ms`, with a default of seven days. Read it on a new topic:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic landscape-demo --partitions 1
Created topic landscape-demo.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name landscape-demo --describe --all | grep -E ' (retention\.ms|retention\.bytes)='
  retention.bytes=-1 sensitive=false synonyms={DEFAULT_CONFIG:log.retention.bytes=-1}
  retention.ms=604800000 sensitive=false synonyms={}
```

- **`kafka-configs.sh`** reads and changes configuration of topics, brokers, clients and users.
- **`--entity-type topics --entity-name landscape-demo`** chooses what to describe: this one topic.
- **`--describe --all`** prints every setting with its current value. Without `--all`, it prints only the ones set on this topic itself.
- **`grep -E`** keeps only the two retention lines of the long `--all` listing.
- **`retention.bytes=-1`** means no size limit per partition: only time removes old data. **`synonyms={DEFAULT_CONFIG:log.retention.bytes=-1}`** says where the value comes from: no one set it on the topic, so it is the broker's setting `log.retention.bytes` at its default.
- **`retention.ms=604800000`** is seven days in milliseconds. Its **`synonyms={}`** is empty: the tool names no source for it. The seven days are still the broker's default, which the broker sets in hours, `log.retention.hours=168`, and converts to milliseconds; the tool does not list that conversion as a synonym. Once you set `retention.ms` on a topic, the synonyms show it as `DYNAMIC_TOPIC_CONFIG`, as the task below checks.
- **`sensitive=false`** means the value is not a secret; passwords show as `null`.

Seven days is the 2011 paper's "typically 7 days". Kinesis keeps records 24 hours unless you pay for more; SQS deletes on processing and keeps unread messages for days, not months. A Kafka topic can keep data for as long as you have disk for it, `retention.ms=-1` for ever, and [[retention-and-tiered-storage]] shows how tiered storage moves old segments to object storage so that long retention stays affordable.

```mistakes
- **Comparing products by their own benchmarks.** Vendor numbers measure the vendor's chosen workload; check who wrote them.
- **Assuming a Kafka-compatible service supports every Kafka feature.** Transactions, Streams, compaction and the newest protocols vary; check each one.
- **Choosing a queue and later needing replay.** A queue cannot give back what it deleted; if history matters, put the events in a log first.
- **Forgetting that retention is per topic.** One topic can keep a day, another a year, on the same cluster.
```

## Practice

```quiz
id: ld-kafka-api
question: Which of these accept clients that speak the Kafka protocol?
options:
  - text: Redpanda
    correct: true
  - text: Azure Event Hubs (Standard tier and up)
    correct: true
  - Amazon SQS
  - RabbitMQ classic queues
  - Amazon Kinesis Data Streams
explain: Redpanda reimplements the protocol and Event Hubs has a Kafka endpoint. SQS, RabbitMQ and Kinesis have their own APIs.
```

```quiz
id: ld-nats
question: A NATS JetStream stream uses the `WorkQueue` retention policy. How does it behave?
options:
  - 'Like a log: it keeps messages until a size, age or count limit'
  - text: 'Like a queue: a message is deleted once a consumer has read and acknowledged it'
    correct: true
  - It keeps nothing; delivery is at most once
  - It keeps messages for exactly two minutes
explain: '`Limits` is the log-like default; `Interest` and `WorkQueue` delete once read.'
```

```quiz
id: ld-pulsar
question: What decides whether a Pulsar subscription behaves like a queue or like a stream?
options:
  - The topic's partition count
  - text: The subscription type, such as Shared or Exclusive
    correct: true
  - Whether BookKeeper is used
  - The client language
explain: Shared spreads messages over consumers like a queue; Exclusive and Failover give one consumer the whole stream in order.
```

```quiz
id: ld-diskless
question: What do diskless Kafka designs trade for lower cost in the cloud?
options:
  - Durability
  - text: Higher produce latency, because writes go to object storage
    correct: true
  - The Kafka protocol
  - Ordering within a partition
explain: Object storage removes cross-zone replication traffic but takes longer to acknowledge a write.
```

```quiz
id: ld-kinesis
question: How long does Amazon Kinesis Data Streams keep records by default?
options:
  - Until they are read
  - text: 24 hours, extendable up to 365 days
    correct: true
  - 7 days
  - For ever
explain: Kafka's default is 7 days per topic, and it can be unlimited.
```

```task
id: ld-retention
title: A year of clicks
goal: |
  Create the topic `clickstream` with one partition that keeps its events for 365 days, the longest Kinesis allows: set `retention.ms` on the topic to 31536000000.
setup: |
  @include shared/reset.sh
  reset_topic clickstream
hints:
  - "`kafka-topics.sh --create` takes `--config name=value`."
  - "Check with `kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name clickstream --describe`."
checks:
  - name: clickstream exists with one partition
    run: /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic clickstream --time -1 2>/dev/null
    expect: "clickstream:0:0"
  - name: clickstream keeps events for 365 days, set on the topic
    run: /opt/kafka/bin/kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name clickstream --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:retention\.ms=[0-9-]*'
    expect: "DYNAMIC_TOPIC_CONFIG:retention.ms=31536000000"
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic clickstream --partitions 1 --config retention.ms=31536000000
```
