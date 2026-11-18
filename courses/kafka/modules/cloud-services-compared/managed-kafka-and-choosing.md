---
id: managed-kafka-and-choosing
title: Managed Kafka, and choosing
summary: "Amazon MSK, Confluent Cloud, Aiven and Google's Managed Service for Apache Kafka run Kafka for you, and each holds something back: a version, a feature, a setting, a limit. This lesson says what each runs and what it locks, fits a topic to MSK Serverless's limits on the node, puts every service of the module in one sourced table, and ends with when you would pick a cloud service over self-run Kafka, and the reverse."
minutes: 40
objectives:
  - Tell MSK provisioned clusters with Standard or Express brokers from MSK Serverless, and quote their limits
  - Say what Confluent Cloud and Aiven add to Kafka and where their own docs, as vendor sources, put their limits
  - Check a cluster's features and a topic's limits before moving an application to a managed Kafka
  - Read one table of ordering unit, replay, retention, message size, delivery semantics and Kafka compatibility for every service in the module
  - Say when you would pick a cloud service over self-run Kafka, and the reverse
sources:
  - title: "What is Amazon MSK?"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/what-is-msk.html
  - title: "Amazon MSK Express brokers"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/msk-broker-types-express.html
  - title: "What is MSK Serverless?"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/serverless.html
  - title: "Amazon MSK quota"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/limits.html
  - title: "Supported Apache Kafka versions (Amazon MSK)"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/supported-kafka-versions.html
  - title: "Confluent Cloud cluster types (vendor source)"
    url: https://docs.confluent.io/cloud/current/clusters/cluster-types.html
  - title: "Confluent Cloud overview (vendor source)"
    url: https://docs.confluent.io/cloud/current/overview.md
  - title: "Confluent Cloud: manage topics (vendor source)"
    url: https://docs.confluent.io/cloud/current/topics/overview.html
  - title: "Aiven for Apache Kafka (vendor source)"
    url: https://aiven.io/docs/products/kafka
  - title: "Aiven for Apache Kafka: share groups (vendor source)"
    url: https://aiven.io/docs/products/kafka/concepts/share-groups
  - title: "KRaft in Aiven for Apache Kafka (vendor source)"
    url: https://aiven.io/docs/products/kafka/concepts/kraft-mode
  - title: "Aiven: Karapace (vendor source)"
    url: https://aiven.io/docs/products/kafka/karapace
  - title: "Aiven: Standard Kafka and diskless topics (vendor source)"
    url: https://aiven.io/docs/products/kafka/inkless-overview
  - title: "Google Cloud Managed Service for Apache Kafka overview"
    url: https://docs.cloud.google.com/managed-service-for-apache-kafka/docs/overview
  - title: "Kafka topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Kinesis Data Streams quotas and limits"
    url: https://docs.aws.amazon.com/streams/latest/dev/service-sizes-and-limits.html
  - title: "Kinesis: handle duplicate records"
    url: https://docs.aws.amazon.com/streams/latest/dev/kinesis-record-processor-duplicates.html
  - title: "Amazon SQS message quotas"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/quotas-messages.html
  - title: "Amazon SNS endpoints and quotas"
    url: https://docs.aws.amazon.com/general/latest/gr/sns.html
  - title: "Amazon EventBridge quotas"
    url: https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-quota.html
  - title: "Pub/Sub quotas and limits"
    url: https://docs.cloud.google.com/pubsub/quotas
  - title: "Azure Event Hubs quotas and limits"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-quotas
  - title: "Service Bus quotas and limits"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-quotas
---

## What "managed" changes

A managed Kafka keeps the model of this whole course: topics, partitions, offsets, consumer groups, the Kafka protocol. What changes is who runs the brokers and what you may touch. Four questions sort the offers:

1. **Is it Apache Kafka**, or another engine that speaks the protocol?
2. **Which version**, and so which KIPs: share groups (4.2), the new consumer protocol (4.0), share-group DLQs (4.4)?
3. **Which settings are yours**: topic configs, broker configs, ACLs, quotas?
4. **Which limits** replace "whatever your hardware can do": throughput per unit, partitions, message size?

## Amazon MSK

"It runs open-source versions of Apache Kafka. This means existing applications, tooling, and plugins from partners and the Apache Kafka community are supported without requiring changes to application code" ([What is MSK?](https://docs.aws.amazon.com/msk/latest/developerguide/what-is-msk.html)). MSK runs the control plane; you get the data plane. It comes in three forms.

**Provisioned, with Standard brokers.** You choose the broker count (at least one per Availability Zone) and size, and provision storage: 1 GiB to 16,384 GiB per broker. Up to 30 brokers per cluster with ZooKeeper, 60 with KRaft, 90 per account by default; 3,000 IAM-authenticated connections per broker ([MSK quota](https://docs.aws.amazon.com/msk/latest/developerguide/limits.html)).

**Provisioned, with Express brokers.** "Brokers include pay-as-you-go storage that scales automatically and requires no sizing", and "each broker node can provide up to 3x more throughput per broker, scale up to 20x faster, and recover 90% quicker compared to standard Apache Kafka brokers" ([Express brokers](https://docs.aws.amazon.com/msk/latest/developerguide/msk-broker-types-express.html)); those are AWS's numbers for its own product. Express brokers "come pre-configured with Amazon MSK's best practice defaults and enforce client throughput quotas", so the broker size sets the throughput: from 15.6 MBps sustained ingress (23.4 MBps maximum) on `express.m7g.large` to 500 MBps sustained (750 maximum) on `express.m7g.16xlarge`, with at most 15 MB/s per partition. The fine print:

- "Express brokers work with Apache Kafka APIs, but don't yet fully support KStreams API."
- "KIP-932: Queues for Kafka is not yet supported on Express brokers."
- "Express brokers are supported on the following Apache Kafka versions: 3.6, 3.8, 3.9, and 4.2", only in three Availability Zones.

**Serverless.** "MSK Serverless is a cluster type for Amazon MSK that makes it possible for you to run Apache Kafka without having to manage and scale cluster capacity", available in 14 Regions, and "MSK Serverless requires IAM access control for all clusters. Apache Kafka access control lists (ACLs) are not supported" ([MSK Serverless](https://docs.aws.amazon.com/msk/latest/developerguide/serverless.html)). Its quotas are per cluster ([MSK quota](https://docs.aws.amazon.com/msk/latest/developerguide/limits.html)):

| Dimension | Quota |
| --- | --- |
| Ingress / egress | 200 MBps / 400 MBps |
| Per partition | 5 MBps in, 10 MBps out |
| Partitions (leaders) | 2,400 non-compacted, 120 compacted |
| Message size | 8 MiB |
| Retention | unlimited |
| Client connections | 3,000 |
| Consumer groups | 500 |

**Versions.** The supported-versions page lists every release MSK has offered with its end-of-support date; on this module's date the ones still in support are 3.8.x, 3.9.x (marked recommended), 4.0.x, 4.1.x and 4.2.x, since 3.6.0 and 3.7.x reached their end of support in June and September 2026. 4.1 "introduces Queues as a preview feature"; "Apache Kafka version 4.2 is currently available on MSK Express brokers only", where queues are not supported ([supported versions](https://docs.aws.amazon.com/msk/latest/developerguide/supported-kafka-versions.html)). As of this page, then, MSK has no Kafka 4.3 or 4.4, and no production-ready share groups on any broker type: the share-group lessons of this course do not port to MSK yet.

Around it: MSK Connect for managed Connect workers (up to 10 workers per connector), and MSK Replicator for cross-cluster copies, "a maximum ingress throughput of 1 GB per second per MSK Replicator".

## Confluent Cloud (vendor source)

Confluent's docs describe "a fully managed, elastic cloud Kafka service built on the Kora engine", "available on AWS, Google Cloud, and Azure, with a cloud-native Apache Kafka engine", next to managed Flink and Tableflow, which can "Represent Kafka topics as open table formats like Apache Iceberg and Delta Lake" ([overview](https://docs.confluent.io/cloud/current/overview.md)). Kora is Confluent's own cloud-native engine, not the Apache Kafka broker as the project releases it; clients connect with the Kafka protocol, from client version 0.11.0.

Five cluster types ([cluster types](https://docs.confluent.io/cloud/current/clusters/cluster-types.html)):

| | Basic | Standard | Enterprise | Dedicated | Freight |
| --- | --- | --- | --- | --- | --- |
| Message size | 8 MB | 8 MB | 20 MB | 20 MB | 20 MB |
| Ingress, cluster | 250 MBps | 250 MBps | 1,920 MBps | 9,120 MBps | 9,120 MBps |
| Egress, cluster | 750 MBps | 750 MBps | 5,760 MBps | 27,360 MBps | 27,360 MBps |
| Partitions (before replication) | 1,500 | 2,500 | 96,000 | 100,000 | 50,000 |
| Storage per partition | 5 TB | unlimited | unlimited | unlimited | unlimited |

Retention can be unbounded: choosing **Infinite** "sets `retention.ms` to -1" ([manage topics](https://docs.confluent.io/cloud/current/topics/overview.html)). "Not all topic parameters can be edited", and broker configs are Confluent's.

## Aiven (vendor source)

Aiven describes its offer as "a fully managed Apache Kafka service", running "on Aiven Cloud or Bring Your Own Cloud (BYOC)", with managed Kafka Connect and MirrorMaker 2 ([Aiven for Apache Kafka](https://aiven.io/docs/products/kafka)). Points that matter to this course:

- **KRaft** from Apache Kafka 3.9: services on 3.9 and later keep their metadata in KRaft, and existing ones move to it during the upgrade to 3.9 ([KRaft in Aiven for Apache Kafka](https://aiven.io/docs/products/kafka/concepts/kraft-mode)).
- **Share groups** "are available on Aiven for Apache Kafka services running Apache Kafka 4.2 or later" ([share groups](https://aiven.io/docs/products/kafka/concepts/share-groups)).
- **Karapace**, "an Aiven-built open-source Schema Registry and REST Proxy" ([Karapace](https://aiven.io/docs/products/kafka/karapace)), the Apache-licensed registry the course's research named beside Apicurio.
- **Diskless topics**: Aiven's Standard Kafka "runs on Kafka 4.x and later", and "Opt-in diskless topics can be used and store all retained data in object storage" ([Standard Kafka](https://aiven.io/docs/products/kafka/inkless-overview)). The next module covers what that design trades.

The pages read for this lesson do not state a maximum message size or retention for Aiven's plans; check the plan you buy.

## Google Cloud Managed Service for Apache Kafka

Google offers Kafka next to Pub/Sub: "a Google Cloud service that helps you run secure, scalable open source Apache Kafka clusters", which "runs the same open source software you may already run". Its overview says "Managed Service for Apache Kafka clusters run on Apache Kafka version 3.7.1", in KRaft mode, and brokers are not upgraded to new minor versions automatically ([overview](https://docs.cloud.google.com/managed-service-for-apache-kafka/docs/overview)).

## Checking before you move

Two checks catch most surprises: the features your application uses, and the limits your topics assume. On the node, the features first. A 4.4 cluster has share groups and their DLQs at `share.version` 2:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9092 describe | grep -E 'share.version|group.version'
Feature: group.version                             SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 38
Feature: share.version                             SupportedMinVersion: 0                SupportedMaxVersion: 2                FinalizedVersionLevel: 2                Epoch: 38
```

- **`SupportedMinVersion` and `SupportedMaxVersion`**: the levels this software can run; **`FinalizedVersionLevel`**: the level the cluster has switched on; **`Epoch`**: an offset in the metadata log, through a broker the offset of the metadata it has loaded, so it varies from run to run; compare levels, never epochs ([[upgrades-and-features]]).
- **`group.version` 1**: the KIP-848 consumer protocol is on.
- **`share.version` 2**: share groups with dead-letter queues, Kafka 4.4. An MSK Express cluster on 4.2 would not offer KIP-932 at all, by MSK's own page; an Aiven service on 4.2 would have share groups but not their 4.4 DLQs.

Then the limits. MSK Serverless takes messages up to 8 MiB and unlimited retention. Make a topic that holds exactly that, and see the broker refuse a 9 MiB record:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic archive --partitions 1 --config max.message.bytes=8388608 --config retention.ms=-1
Created topic archive.

$ head -c 9437184 /dev/zero | tr '\0' x | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic archive --command-property max.request.size=10485760 2>&1 | grep -o 'RecordTooLargeException[^.]*' | head -n 1
RecordTooLargeException: The request included a message larger than the max message size the server will accept

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic archive
archive:0:0
```

The refusal comes from the broker, as `RecordTooLargeException`; `2>&1` sends the producer's error log into the pipe so grep can find it, and `head -n 1` keeps the first match.

- **`max.message.bytes=8388608`**: 8 MiB, "The largest record batch size allowed by Kafka (after compression if compression is enabled)"; the default is 1048588 ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)).
- **`retention.ms=-1`**: "If set to -1, no time limit is applied."
- **`head -c 9437184 /dev/zero | tr '\0' x`**: 9 MiB of `x` with no newline, one record when the input ends.
- **`max.request.size=10485760`**: the producer's own limit, 1 MiB by default, raised so that the broker is the one to refuse.
- **`archive:0:0`**: nothing was written.

Moving to a service with a lower limit than your topics have is the same refusal, in production.

## Every service in one table

The six questions and the limits that bite, for every service in this module. Each cell comes from the service's own docs, linked in this lesson's sources or in the lesson that covered the service; where a page gives values by tier, the cell says so. Confluent and Aiven cells come from their own, vendor, docs.

| Service | Ordering unit | Replay | Retention | Largest message | Delivery | Kafka API |
| --- | --- | --- | --- | --- | --- | --- |
| Apache Kafka 4.4, self-run | partition | any retained offset or time | `retention.ms`, 7 days by default, `-1` for none | `max.message.bytes`, 1048588 by default, configurable | at-least-once by default; exactly-once within Kafka with transactions | native |
| Kinesis Data Streams | shard, per partition key | any retained position, `AT_TIMESTAMP` included | 24 h by default, up to 8760 h | 10 MiB (quotas page), 1 MB (concepts page) | at-least-once: "producer retries and consumer retries" | no |
| SQS standard | none ("best-effort") | no | 4 days by default, 60 s to 14 days | 1 MiB | at-least-once | no |
| SQS FIFO | message group | no | 4 days by default, 60 s to 14 days | 1 MiB | exactly-once processing, 5-minute deduplication | no |
| SNS | none (standard), message group (FIFO) | FIFO topics with an archive policy | none; FIFO archive 1 to 365 days | 256 KiB, up to 1 MiB | at-least-once (standard) | no |
| EventBridge, Classic bus | none | from an archive, not in order | archive: indefinite by default | 1 MB per `PutEvents` request | retried for 24 h and 185 attempts, then dropped or dead-lettered | no |
| EventBridge, Custom Event Bus | event group, per FIFO subscriber | a subscriber's starting position | 1 to 365 days | not stated on the pages read | "exactly-once ingestion" with deduplication and FIFO | no |
| Pub/Sub | ordering key, opt-in, one region | seek to a time or a snapshot | subscription 10 min to 31 days (7 by default); topic up to 31 days | 10 MB | at-least-once; exactly-once on pull subscriptions in one region | no (Managed Service for Apache Kafka is separate) |
| Event Hubs | partition | any retained offset or time | 1 day Basic, 7 days Standard, 90 days Premium and Dedicated (1 h by default) | 256 KB Basic, 1 MB Standard and Premium, 20 MB Dedicated | at-least-once | Standard and up, clients 1.0+; gzip only, Streams and transactions in preview on Premium and Dedicated |
| Service Bus | session | no | TTL: unlimited by default on Standard and Premium, 14 days on Basic | 256 KB Basic and Standard, up to 100 MB Premium over AMQP | at-least-once (peek lock) or at-most-once (receive and delete) | no: AMQP 1.0, and JMS 2.0 on Premium |
| Amazon MSK | partition | as Kafka | provisioned: your storage; Serverless: unlimited | Serverless: 8 MiB; provisioned: your config | as Kafka | Apache Kafka 3.8 to 4.2 in support (4.2 on Express only); Express: KStreams not fully, no KIP-932 |
| Confluent Cloud (vendor) | partition | as Kafka | infinite allowed (`retention.ms=-1`) | 8 MB Basic and Standard, 20 MB above | as Kafka | Kora engine, clients 0.11.0+ |
| Aiven (vendor) | partition | as Kafka | not stated on the pages read | not stated on the pages read | as Kafka | Apache Kafka; share groups from 4.2 |

Three things stand out. Only the logs replay by position, and only Kafka and its managed forms let you keep data with no time limit. The queues are built around per-message locks, receive counts and dead letters, and they cannot replay. And "speaks Kafka" covers a range: MSK and Aiven run Apache Kafka, Confluent Cloud runs its own engine behind the protocol, and Event Hubs implements part of the protocol on a different broker.

## When you would pick a cloud service over self-run Kafka, and the reverse

The module ran each service's job on Kafka. What each side does better, from what you saw and from the services' own docs:

| Job | A cloud service | Self-run Kafka 4.4 |
| --- | --- | --- |
| A work queue for independent jobs | SQS or Service Bus: locks, receive counts, DLQs and redrive, no servers, long locks (12 h, or renewal) | share groups do it since 4.2, DLQs since 4.4; locks of 15 to 60 s by default |
| Per-key order for workers | SQS FIFO message groups, Service Bus sessions: one slow group blocks only itself | a key in a consumer group: one slow record blocks its partition |
| Fan-out to many teams | SNS with SQS, Pub/Sub subscriptions, Service Bus topics; filtering on the service side | one topic, a group per team; filtering in each consumer |
| Routing by event pattern, AWS service events | EventBridge: rules, schema discovery, AWS events on the default bus | a consumer per rule; you write it |
| Replay, late readers, rebuilding state | Kinesis (up to 365 days), Event Hubs (up to 90), Pub/Sub seek (up to 31), the Custom Event Bus (up to 365) | any offset or time, with no time limit and tiered storage, at disk prices |
| Throughput per unit | fixed and documented: a shard, a TU, an MSK Serverless partition | whatever your brokers and disks give, and yours to tune |
| Stream processing, connectors, exactly-once | the cloud's own engines, such as Amazon Managed Service for Apache Flink, which MSK Serverless integrates with, or Azure Stream Analytics, which Event Hubs lists | Kafka Streams, Connect, transactions, and the newest KIPs first |
| Operations | none, or the provider's | brokers, KRaft quorum, upgrades, disks, on-call |
| Portability | tied to one cloud's API | the Kafka protocol, which MSK, Confluent Cloud, Aiven, Event Hubs and Redpanda also speak |

**Pick a cloud queue or bus** (SQS, Service Bus, SNS, EventBridge, Pub/Sub) when the messages are tasks or notifications inside one cloud, when nobody on the team should run brokers, and when you do not need to replay last month: they scale to zero, their limits are written down, and their locks, retries and dead letters are older and longer than a share group's. **Pick a cloud log** (Kinesis, Event Hubs) when you want a partitioned stream with no brokers and a few days to a year of replay, and the cloud's limits per shard or unit fit your peaks. **Pick managed Kafka** (MSK, Confluent Cloud, Aiven) when you want the Kafka model, clients and ecosystem without operating brokers, and check which version and which KIPs each one gives you: as of their pages, MSK stops at 4.2 and has no share groups on Express.

**Pick self-run Kafka** when you need what managed offers lag behind on, such as 4.4's share-group DLQs; when retention with no time limit, high sustained throughput or many partitions would cost more as a service than as disks; when the data must stay on your own machines or in several clouds; or when the team already runs Kafka well. The price is everything Part 8 covered: security, tuning, monitoring, upgrades and the pager.

Comparison pages from companies that sell one of these, Confluent, Aiven, Redpanda, and the clouds about their own services, are vendor sources and argue their side. Every limit in this module came from the provider's own page on the day the module was written; they change, so read the page again before you size anything.

```mistakes
- **Assuming "Kafka-compatible" means every API.** Event Hubs lacks codecs and preview-gates Streams and transactions; MSK Express lacks KIP-932 and full Streams support.
- **Assuming a managed Kafka runs the newest release.** Check the provider's version page against the KIPs you use.
- **Porting topic configs without checking limits.** A larger max.message.bytes or a longer retention than the service allows fails at the first big record or at creation.
- **Choosing a queue service for data you will want to replay.** SQS and Service Bus delete on completion; a log keeps it.
- **Taking a vendor's throughput multiplier as yours.** "Up to 3x" is per instance size, under the vendor's conditions; measure your workload ([[performance-testing]]).
```

## Practice

```quiz
id: mk-express
question: According to AWS's own pages, which of these does an MSK Express broker on Kafka 4.2 not support yet?
options:
  - text: KIP-932, queues for Kafka (share groups)
    correct: true
  - text: The full Kafka Streams API
    correct: true
  - The Kafka producer and consumer APIs
  - KRaft mode
explain: Express brokers work with the Kafka APIs and run in KRaft mode from 3.9.
```

```quiz
id: mk-serverless
question: What is the largest message an MSK Serverless cluster accepts?
options:
  - 1 MiB
  - text: 8 MiB
    correct: true
  - 20 MB
  - 10 MB
explain: 20 MB is Confluent Cloud's Enterprise and above; 10 MB is Pub/Sub's.
```

```quiz
id: mk-kora
question: Which of these managed services does not run the open-source Apache Kafka broker as the project releases it?
options:
  - text: Azure Event Hubs
    correct: true
  - text: Confluent Cloud, on its Kora engine
    correct: true
  - Amazon MSK
  - Google Cloud Managed Service for Apache Kafka
explain: Microsoft says Event Hubs "doesn't use any Apache Kafka code"; Confluent describes Kora as its own cloud-native engine; MSK and Google run open-source Apache Kafka.
```

```quiz
id: mk-replay
question: A team must rebuild a read model from 18 months of events. Which services in this module can keep that much with no workaround?
options:
  - text: Self-run Kafka with retention.ms=-1
    correct: true
  - text: Confluent Cloud with infinite retention
    correct: true
  - Kinesis Data Streams
  - Pub/Sub
explain: Kinesis stops at 365 days, Pub/Sub at 31, Event Hubs at 90. MSK Serverless's retention is also unlimited.
```

```task
id: mk-serverless-topic
title: A topic that fits MSK Serverless
goal: |
  Create the topic `exports` with 3 partitions whose limits match MSK Serverless: messages up to 8 MiB (`max.message.bytes=8388608`) and no time limit on retention.
setup: |
  @include shared/cloud.sh
  drop_topic exports
hints:
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic exports --partitions 3 --config max.message.bytes=8388608 --config retention.ms=-1`"
checks:
  - name: exports has 3 partitions
    run: |
      kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic exports 2>/dev/null | grep -c '^exports:'
    expect: "3"
  - name: exports takes messages up to 8 MiB
    run: |
      kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name exports --describe | grep -o 'max.message.bytes=[0-9]*' | head -n 1
    expect: max.message.bytes=8388608
  - name: exports keeps records with no time limit
    run: |
      kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name exports --describe | grep -o 'retention.ms=-*[0-9]*' | head -n 1
    expect: retention.ms=-1
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic exports --partitions 3 --config max.message.bytes=8388608 --config retention.ms=-1
```

```task
id: mk-pick
title: Pick the service
goal: |
  Write `~/lab/cloud/pick.txt` with five lines, `1=` to `5=`, each followed by one of `sqs`, `kinesis`, `pubsub`, `eventbridge`, `msk` or `self-run-kafka`, the best fit by this module's table:

  1. Resize uploaded images on AWS: each job done once by any of many workers, retried and dead-lettered on failure, no ordering, no replay, no servers to run.
  2. Route events that AWS services emit, by pattern, to several functions in the same account.
  3. On Google Cloud, without Kafka clients: fan events out to teams, keep order per customer, and let a team replay the last two weeks.
  4. On AWS, existing Kafka clients and Connect connectors must keep working against open-source Apache Kafka brokers someone else runs; no share groups needed.
  5. An application relies on Kafka 4.4's share-group dead-letter queues and must keep three years of events on the company's own machines.
setup: |
  @include shared/cloud.sh
  labdir cloud
  rm -f /home/learner/lab/cloud/pick.txt
hints:
  - "Look at the Replay, Retention and Kafka API columns, and at the versions MSK offers."
  - "`printf '1=sqs\\n2=...\\n' > ~/lab/cloud/pick.txt`"
checks:
  - name: "1: a queue"
    run: grep -x '1=[a-z-]*' /home/learner/lab/cloud/pick.txt
    expect: 1=sqs
  - name: "2: a router"
    run: grep -x '2=[a-z-]*' /home/learner/lab/cloud/pick.txt
    expect: 2=eventbridge
  - name: "3: Google's service with ordering keys and seek"
    run: grep -x '3=[a-z-]*' /home/learner/lab/cloud/pick.txt
    expect: 3=pubsub
  - name: "4: managed Apache Kafka on AWS"
    run: grep -x '4=[a-z-]*' /home/learner/lab/cloud/pick.txt
    expect: 4=msk
  - name: "5: Kafka 4.4 on your own machines"
    run: grep -x '5=[a-z-]*' /home/learner/lab/cloud/pick.txt
    expect: 5=self-run-kafka
solution: |
  printf '1=sqs\n2=eventbridge\n3=pubsub\n4=msk\n5=self-run-kafka\n' > ~/lab/cloud/pick.txt
```
