---
id: queues-and-fan-out
title: SQS, SNS and Service Bus, the cloud queues
summary: "Amazon SQS and Azure Service Bus are queues: a worker takes a message, holds a lock on it, and deletes it when done, or lets it come back. SNS and Service Bus topics copy each message to many queues. Kafka 4.4's share groups work the same way on a topic, so this lesson sets each SQS and Service Bus setting beside its share-group counterpart, builds an SQS queue with a redrive policy and an SNS-to-SQS fan-out on the node, and shows where FIFO queues and sessions need a consumer group instead."
minutes: 45
objectives:
  - Tell SQS standard queues from FIFO queues by ordering, duplicates and throughput, region by region
  - Set the visibility timeout, maxReceiveCount and redrive policy beside share.record.lock.duration.ms, share.delivery.count.limit and a share-group dead-letter topic
  - Build an SQS-style queue with a redrive policy out of a share group and a dlq. topic
  - Build an SNS-to-SQS fan-out out of one topic and several share groups
  - Map Service Bus peek-lock settlement, lock duration, MaxDeliveryCount, sessions, duplicate detection and dead-letter subqueues onto Kafka
sources:
  - title: "Amazon SQS message quotas"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/quotas-messages.html
  - title: "Amazon SQS visibility timeout"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html
  - title: "Amazon SQS standard queues"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/standard-queues.html
  - title: "Amazon SQS FIFO queues"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-fifo-queues.html
  - title: "FIFO queue delivery logic in Amazon SQS"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/FIFO-queues-understanding-logic.html
  - title: "Exactly-once processing in Amazon SQS"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/FIFO-queues-exactly-once-processing.html
  - title: "Using dead-letter queues in Amazon SQS"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-dead-letter-queues.html
  - title: "Fanout Amazon SNS notifications to Amazon SQS queues"
    url: https://docs.aws.amazon.com/sns/latest/dg/sns-sqs-as-subscriber.html
  - title: "Amazon SNS message delivery for FIFO topics"
    url: https://docs.aws.amazon.com/sns/latest/dg/fifo-message-delivery.html
  - title: "Amazon SNS endpoints and quotas"
    url: https://docs.aws.amazon.com/general/latest/gr/sns.html
  - title: "Amazon SNS message archiving for FIFO topic owners"
    url: https://docs.aws.amazon.com/sns/latest/dg/message-archiving-and-replay-topic-owner.html
  - title: "Azure Service Bus queues, topics, and subscriptions"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-queues-topics-subscriptions
  - title: "Service Bus message transfers, locks, and settlement"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/message-transfers-locks-settlement
  - title: "Service Bus message sessions"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/message-sessions
  - title: "Service Bus dead-letter queues"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-dead-letter-queues
  - title: "Service Bus duplicate message detection"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/duplicate-detection
  - title: "Service Bus message expiration"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/message-expiration
  - title: "Service Bus quotas and limits"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-quotas
  - title: "Service Bus: use the Java Message Service 2.0 API"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/how-to-use-java-message-service-20
  - title: "Kafka group configs"
    url: https://kafka.apache.org/44/configuration/group-configs/
  - title: "Aiven for Apache Kafka: share groups (vendor source)"
    url: https://aiven.io/docs/products/kafka/concepts/share-groups
---

## SQS: a message is in the queue, in flight, or gone

An SQS consumer receives a message, and "it remains in the queue but becomes temporarily invisible to other consumers". That invisibility is the **visibility timeout**: "If you don't delete it before the timeout expires, the message becomes visible again in the queue and can be retrieved by another consumer" ([visibility timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)). The consumer ends it one of three ways: `DeleteMessage` when done, `ChangeMessageVisibility` to extend it, or `ChangeMessageVisibility` with 0 to give the message back at once.

The limits ([message quotas](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/quotas-messages.html)):

| Setting | Default | Range |
| --- | --- | --- |
| Visibility timeout | 30 seconds | 0 seconds to 12 hours, and "Extending the timeout doesn't reset this 12-hour limit" |
| Message retention | 4 days | 60 seconds to 14 days |
| Message size | | 1 byte to 1,048,576 bytes (1 MiB); larger payloads go to S3 through the Extended Client Library, up to 2 GB |
| Delay | 0 | up to 15 minutes |
| Messages per batch | | 10 |
| In-flight messages, standard queue | | "approximately 120,000" |

There is no replay. Once deleted, a message is gone, and retention only bounds how long an unprocessed one waits.

### Standard and FIFO

A **standard** queue supports "a nearly unlimited number of API calls per second". It is at-least-once and unordered: "more than one copy of a message might be delivered, and messages may occasionally arrive out of order", though it makes "a best-effort attempt to maintain the order" ([standard queues](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/standard-queues.html)).

A **FIFO** queue orders by **message group**: "Within a message group ID, all messages are sent and received in strict order", and "Messages with different message group IDs may arrive or be processed out of order relative to one another". A message group is held while one of its messages is in flight: "No additional messages from the same message group ID are returned until the first message is deleted or becomes visible again" ([FIFO delivery logic](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/FIFO-queues-understanding-logic.html)). FIFO queues also drop duplicate sends: "If you retry the SendMessage action within the 5-minute deduplication interval, Amazon SQS doesn't introduce any duplicates into the queue", keyed on a deduplication ID or a SHA-256 of the body ([exactly-once processing](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/FIFO-queues-exactly-once-processing.html)). AWS calls this exactly-once processing; the visibility-timeout page still warns that "due to the at-least-once delivery model of Amazon SQS, there's no absolute guarantee that a message won't be delivered more than once during the visibility timeout period".

FIFO throughput depends on the mode and the Region. Without high throughput mode, each partition of the queue takes 300 transactions a second per action, or 3,000 messages with batches of 10. With high throughput mode the limits are per Region: up to 70,000 transactions a second in US East (N. Virginia), US West (Oregon) and Europe (Ireland), 19,000 in US East (Ohio) and Europe (Frankfurt), 9,000 in five Asia Pacific and European Regions, 4,500 in Europe (London) and South America (São Paulo), and 2,400 elsewhere, ten times that in messages with batching ([message quotas](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/quotas-messages.html)).

### Dead-letter queues and redrive

A **redrive policy** on the source queue names a dead-letter queue and a `maxReceiveCount`, "the number of times a consumer can receive a message from a source queue before it is moved to a dead-letter queue". A **redrive allow policy** on the dead-letter queue says which source queues may use it: all (the default), up to 10 named ones, or `denyAll`. Messages can later be moved back with "dead-letter queue redrive" ([dead-letter queues](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-dead-letter-queues.html)). Two details catch people out:

- For a standard queue, the message keeps its original enqueue time in the DLQ, so "it is a best practice to always set the retention period of a dead-letter queue to be longer than the retention period of the original queue". A FIFO queue resets it.
- "Don't use a dead-letter queue with a FIFO queue if you don't want to break the exact order of messages or operations."

## The same queue on Kafka

A Kafka 4.4 share group ([[share-groups]]) reads a topic the way an SQS consumer reads a queue: each record is acquired by one consumer under a lock, acknowledged one by one, and redelivered if the lock runs out. Every setting has a counterpart:

| SQS | Share group | Default and bounds |
| --- | --- | --- |
| a queue | a share group on a topic | |
| visibility timeout | `share.record.lock.duration.ms`, the acquisition lock | 30,000 ms, bounded by the broker to 15,000 to 60,000 ms by default |
| `DeleteMessage` | `ACCEPT` | |
| `ChangeMessageVisibility` to 0 | `RELEASE` | |
| `ChangeMessageVisibility` to extend | `RENEW` (4.2+) | |
| receive count, `ApproximateReceiveCount` | the delivery count | |
| `maxReceiveCount` in the redrive policy | `share.delivery.count.limit` | 5, bounded 2 to 10 by default |
| the DLQ named in the redrive policy | `errors.deadletterqueue.topic.name` (share.version 2, Kafka 4.4) | none |
| the DLQ's redrive allow policy | `errors.deadletterqueue.group.enable=true` on the DLQ topic | off, which refuses every group |
| retention, 4 days by default | the topic's `retention.ms`, 7 days by default | |

The defaults of the two locks are the same, 30 seconds; the ranges are not. SQS allows 0 seconds to 12 hours, a share group 15 to 60 seconds unless the broker's bounds are widened, and a long job renews instead. One difference runs deeper: SQS **moves** a message to its DLQ, while Kafka writes a new record there, by default "metadata only", with the source topic, partition and offset in its headers, and the original stays in its topic until retention removes it.

Build it. A topic `jobs`, a DLQ topic that allows share groups, and the group `workers` with a receive limit of 3:

```console runnable
$ mkdir -p ~/lab/cloud

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic jobs --partitions 1
Created topic jobs.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic dlq.jobs --partitions 1 --config errors.deadletterqueue.group.enable=true
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic dlq.jobs.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name workers --alter --add-config share.auto.offset.reset=earliest,share.delivery.count.limit=3,errors.deadletterqueue.topic.name=dlq.jobs
Completed updating config for group workers.
```

- **`dlq.jobs`**: a share group's DLQ topic must start with `dlq.` (the broker's `errors.deadletterqueue.topic.name.prefix`), and must have `errors.deadletterqueue.group.enable=true`, like a redrive allow policy that lets queues in.
- **`share.auto.offset.reset=earliest`**: a new share group starts at the end of the topic unless told otherwise, as an SQS queue holds only what arrives after it exists; `earliest` takes the records already there.
- **`share.delivery.count.limit=3`**: `maxReceiveCount` 3.

Send three jobs and run a worker that fails every one, answering RELEASE, which is `ChangeMessageVisibility` to 0:

```console runnable
$ printf 'job-1\njob-2\njob-3\n' | kcat -b localhost:9092 -P -t jobs

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic jobs --group workers --release --formatter-property print.delivery=true --timeout-ms 10000 2>/dev/null
Delivery:1	job-1
Delivery:1	job-2
Delivery:1	job-3
Delivery:2	job-1
Delivery:2	job-2
Delivery:2	job-3
Delivery:3	job-1
Delivery:3	job-2
Delivery:3	job-3
```

- **`--release`**: the console tool answers RELEASE for each record it prints.
- **`print.delivery=true`**: prints each record's delivery count, the `ApproximateReceiveCount` of SQS.

The records came back in rounds: all three on delivery 1, all three again on delivery 2, then on delivery 3. Each RELEASE made a record available again, and each fetch took the three together. Three deliveries each, then nothing: at the limit, the broker archives the record and writes to the DLQ in the background. Wait for three records there, then read their headers:

```console runnable
$ w=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic dlq.jobs | cut -d: -f3)" = 3 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t dlq.jobs -e -q -f '%h\n' 2>/dev/null
__dlq.errors.topic=jobs,__dlq.errors.partition=0,__dlq.errors.offset=0,__dlq.errors.group=workers,__dlq.errors.delivery.count=3,__dlq.errors.message=Offset delivery count exceeded the threshold.
__dlq.errors.topic=jobs,__dlq.errors.partition=0,__dlq.errors.offset=1,__dlq.errors.group=workers,__dlq.errors.delivery.count=3,__dlq.errors.message=Offset delivery count exceeded the threshold.
__dlq.errors.topic=jobs,__dlq.errors.partition=0,__dlq.errors.offset=2,__dlq.errors.group=workers,__dlq.errors.delivery.count=3,__dlq.errors.message=Offset delivery count exceeded the threshold.
```

One line per DLQ record, in the order of the originals, offsets 0, 1 and 2; each names the source topic, partition and offset, the group, the delivery count that ended it, 3, and the reason.

- **`cut -d: -f3`**: `kafka-get-offsets.sh` prints `dlq.jobs:0:3`; the third field is the end offset. The loop stops at 3 or after 60 tries.
- **`%h`**: kcat prints the record's headers.
- **`__dlq.errors.message`**: the reason, like Service Bus's `DeadLetterReason`. A REJECT gives `Offset rejected by client.` instead.

To redrive, a program reads the DLQ, fetches each original by topic, partition and offset (or sets `errors.deadletterqueue.copy.record.enable=true` so the DLQ holds a copy), and produces it to the source topic again. There is no built-in redrive.

What the share group cannot be is a FIFO queue. A share group "Doesn't guarantee strict processing order", as [Aiven's docs](https://aiven.io/docs/products/kafka/concepts/share-groups) (a vendor source) put it for their Kafka service, and [[share-groups]] showed the same on the node. A FIFO queue's message group maps instead onto a **key in a consumer group**: the key picks a partition, one consumer owns the partition, and records arrive in order. Kafka holds back more than SQS does, though: a slow record blocks its whole partition, every key in it, while SQS blocks only its message group.

## SNS: one topic, a queue per subscriber

SNS pushes each published message to every subscription. With queues as subscribers, "you can publish a message to the topic and Amazon SNS sends an Amazon SQS message to the subscribed queue", wrapped in a JSON document with `Type`, `MessageId`, `TopicArn`, `Message` and a signature ([SNS fanout](https://docs.aws.amazon.com/sns/latest/dg/sns-sqs-as-subscriber.html)). Each queue then has its own consumers, visibility timeouts and DLQ.

SNS has the same two kinds as SQS. Standard topics are at-least-once and promise no order. **FIFO** topics, paired with FIFO queues, are for workloads that "need to preserve strict message ordering or de-duplication"; paired with standard queues they give "best-effort ordering and at-least-once delivery" at a lower cost. FIFO topics "can't deliver messages to customer managed endpoints, such as email addresses ... or HTTP(S) endpoints" ([FIFO topics](https://docs.aws.amazon.com/sns/latest/dg/fifo-message-delivery.html)). Limits ([SNS quotas](https://docs.aws.amazon.com/general/latest/gr/sns.html)):

- **Message size**: 256 KiB by default, raised "up to 1,048,576 bytes (1 MiB) by setting the topic's MaximumMessageSize attribute".
- **Subscriptions**: 12,500,000 per standard topic, 100 per FIFO topic.
- **Publish rate per account**, varying by Region: 30,000 messages a second in US East (N. Virginia); 9,000 in US West (Oregon) and Europe (Ireland); 1,500 for standard topics (3,000 for FIFO) in eight more; 300 for standard topics (3,000 for FIFO) in the rest. A FIFO message group takes at most 300 messages a second.

SNS keeps nothing by default. **Message archiving**, "only available for application-to-application (A2A) FIFO topics", keeps every message "for a minimum of one day to a maximum of 365 days", and a subscriber can ask for a replay from the archive ([archiving](https://docs.aws.amazon.com/sns/latest/dg/message-archiving-and-replay-topic-owner.html)).

In Kafka, the topic is the SNS topic and each share group is one subscribed SQS queue: every group gets every record, and each has its own locks, delivery counts and DLQ. The topic keeps the records for its retention, so a group added tomorrow can start at `earliest`, which an SQS queue subscribed tomorrow cannot. Two subscribers on one topic:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 1
Created topic orders.

$ printf 'order-1\norder-2\n' | kcat -b localhost:9092 -P -t orders

$ for g in invoices shipping; do kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name $g --alter --add-config share.auto.offset.reset=earliest; done
Completed updating config for group invoices.
Completed updating config for group shipping.

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic orders --group invoices --timeout-ms 10000 2>/dev/null
order-1
order-2

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic orders --group shipping --timeout-ms 10000 2>/dev/null
order-1
order-2

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group invoices 2>/dev/null

GROUP           TOPIC           PARTITION  START-OFFSET  LAG
invoices        orders          0          0             0

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group shipping 2>/dev/null

GROUP           TOPIC           PARTITION  START-OFFSET  LAG
shipping        orders          0          0             0
```

- **The `for` loop** sets `share.auto.offset.reset` on both groups before either exists.
- **Both groups printed both orders**: two subscriptions, each a full copy. The console share consumer accepts each record it prints unless told otherwise.
- **`LAG 0`** for each: both have accepted everything, independently. A slow `shipping` would not hold back `invoices`.
- **`START-OFFSET 0`**, not 2: the tool shows the share-partition's state as last written to `__share_group_state`, and the broker moves the start offset past finished records only after a write, so the move shows up at the next write ([[share-groups]]). LAG is the column that says a group is done.

## Azure Service Bus

Service Bus has both shapes in one service: queues "offer First In, First Out (FIFO) message delivery to one or more competing consumers", and topics with subscriptions, where "Each published message is made available to each subscription registered with the topic", optionally filtered by SQL or correlation rules ([queues, topics and subscriptions](https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-queues-topics-subscriptions)). The Premium tier also speaks JMS 2.0: "JMS 2.0 API support requires the Azure Service Bus Premium tier" ([JMS 2.0](https://learn.microsoft.com/en-us/azure/service-bus-messaging/how-to-use-java-message-service-20)).

### Receive modes and settlement

- **Receive and delete**: the broker marks the message consumed when it sends it. "If the consumer crashes before processing the message, the message is lost", which the docs call **at-most-once**.
- **Peek lock**: the message is locked; the receiver **completes** it, **abandons** it ("Service Bus unlocks the message and makes it available to be received again"), **dead-letters** it, or **defers** it. This is **at-least-once** ([settlement](https://learn.microsoft.com/en-us/azure/service-bus-messaging/message-transfers-locks-settlement)).

"The default value for the lock duration is 1 minute", "The maximum value is 5 minutes, so you need to renew the lock if you want to have it longer". When the lock is abandoned or expires, the delivery count goes up, and at **MaxDeliveryCount**, 10 by default, "the message is moved to the DLQ" with the reason `MaxDeliveryCountExceeded` ([dead-letter queues](https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-dead-letter-queues)). Every queue and subscription has its DLQ built in, at `<queue path>/$deadletterqueue`, and "There's no automatic cleanup of the DLQ".

| Service Bus | Kafka share group |
| --- | --- |
| Complete | `ACCEPT` |
| Abandon | `RELEASE` |
| Dead-letter | `REJECT`, with a DLQ topic configured |
| Renew lock | `RENEW` |
| Defer | no counterpart |
| lock duration, 1 min default, 5 min max | `share.record.lock.duration.ms`, 30 s default, 15 to 60 s by default |
| MaxDeliveryCount, 10 | `share.delivery.count.limit`, 5 |
| `DeadLetterReason`, `DeadLetterErrorDescription` | `__dlq.errors.message` and the other `__dlq.errors.*` headers |
| the DLQ subqueue, always there | a `dlq.` topic you create and enable |
| receive and delete, at-most-once | a consumer group that commits before processing |

### Sessions

A **session** is Service Bus's message group. A sender sets the session ID; a receiver accepts a session and "holds an exclusive lock on all messages with that session's session ID in the queue or subscription", including those that arrive later, so "Sessions provide concurrent demultiplexing of interleaved message streams while preserving and guaranteeing ordered delivery" ([sessions](https://learn.microsoft.com/en-us/azure/service-bus-messaging/message-sessions)). A session also has **session state**, an opaque object of up to a message's size (256 KB on Standard, 100 MB on Premium) for the receiver to keep its progress in. "The basic tier of Service Bus doesn't support sessions."

The Kafka counterpart is again a key in a consumer group, with two differences: Kafka assigns whole partitions, so every key in a partition goes to the same member, where Service Bus locks one session at a time; and session state becomes a compacted topic or a Kafka Streams state store ([[compaction-and-tables]]).

### Duplicate detection and expiry

With duplicate detection on, Service Bus remembers each `MessageId` for a window, "10 minutes for queues and topics, with a minimum value of 20 seconds and a maximum value of 7 days", and drops a repeat while reporting the send as a success ([duplicate detection](https://learn.microsoft.com/en-us/azure/service-bus-messaging/duplicate-detection)). Not on Basic. Kafka's idempotent producer is narrower: it drops a producer's own retries by producer id and sequence number, not two sends of the same business id from different processes.

Messages expire by time-to-live. Without one, the TTL "is the largest possible value for a signed 64-bit integer" on Standard and Premium; "For the basic tier, the default (also maximum) expiration time is 14 days" ([expiration](https://learn.microsoft.com/en-us/azure/service-bus-messaging/message-expiration)).

### Limits

From the [quotas page](https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-quotas):

| Limit | Basic | Standard | Premium |
| --- | --- | --- | --- |
| Message size | 256 KB | 256 KB | up to 100 MB over AMQP (1 MB by default per entity), 1 MB over HTTP |
| Queue or topic size | 1 to 5 GB, 80 GB with partitioning | the same | 80 GB |
| Subscriptions per topic | 2,000 | 2,000 | 2,000 |
| Operations per second | 1,000 | 1,000 | no fixed limit; depends on messaging units |

```mistakes
- **Setting a visibility timeout or lock shorter than the work.** The message comes back while the first worker still has it, and runs twice. Renew instead (ChangeMessageVisibility, renew lock, RENEW).
- **Expecting a share group to keep FIFO order.** Use a key in a consumer group, which orders per partition and blocks the whole partition behind a slow record.
- **Expecting a Kafka DLQ record to be the message.** By default it holds headers only; turn on errors.deadletterqueue.copy.record.enable to copy the record.
- **Forgetting the DLQ topic's enable flag.** Without errors.deadletterqueue.group.enable=true the broker refuses to write, as an SQS DLQ with denyAll would.
- **A DLQ with shorter retention than its source.** Standard SQS keeps the original enqueue time; Kafka DLQ records point at originals that retention may already have deleted.
- **Using receive-and-delete for work that matters.** It is at-most-once by design.
```

## Practice

```quiz
id: qf-visibility
question: Which share-group setting plays the role of the SQS visibility timeout?
options:
  - share.delivery.count.limit
  - text: share.record.lock.duration.ms
    correct: true
  - share.auto.offset.reset
  - retention.ms
explain: Both default to 30 seconds; SQS allows up to 12 hours, a share group 60 seconds unless the broker's bounds are raised.
```

```quiz
id: qf-redrive
question: An SQS redrive policy has maxReceiveCount 4. What is the share-group equivalent?
options:
  - text: share.delivery.count.limit=4 with errors.deadletterqueue.topic.name set to an enabled dlq. topic
    correct: true
  - share.record.lock.duration.ms=4000
  - max.poll.records=4
  - A retry topic with four partitions
explain: The delivery limit stops redelivery; the DLQ settings say where the broker writes the record's details.
```

```quiz
id: qf-fifo
question: An SQS FIFO queue orders by message group. What gives the same per-group order in Kafka?
options:
  - A share group
  - text: The group id as the record key, read by a consumer group
    correct: true
  - One topic per group, read by a share group
  - The idempotent producer
explain: The key picks a partition and one member reads it in order; a share group gives no ordering.
```

```quiz
id: qf-sns
question: Three SQS queues subscribe to one SNS topic. What is the closest Kafka setup?
options:
  - Three topics, one per queue
  - One share group with three members
  - text: One topic read by three share groups
    correct: true
  - One consumer group with three partitions
explain: Every group gets every record; members of one group split them.
```

```quiz
id: qf-sb-mode
question: Which Service Bus receive mode is at-most-once?
options:
  - Peek lock
  - text: Receive and delete
    correct: true
  - Sessions
  - Deferral
explain: The message is consumed when sent, so a crash loses it.
```

```task
id: qf-redrive-queue
title: A queue with a redrive policy
goal: |
  The setup creates the topic `payments` with 1 partition and 4 records. Make it behave like an SQS queue whose redrive policy has `maxReceiveCount` 2 and the dead-letter queue `dlq.payments`: create `dlq.payments` (1 partition) so share groups may use it, configure the share group `payers` to start at the earliest record, give up after 2 deliveries and dead-letter to `dlq.payments`, then run a `payers` worker that releases every record until all four reach the DLQ.
setup: |
  @include shared/cloud.sh
  stop_clients
  drop_share_group payers share.auto.offset.reset share.delivery.count.limit errors.deadletterqueue.topic.name
  drop_topic dlq.payments
  fresh_topic payments 1
  printf 'pay-1\npay-2\npay-3\npay-4\n' | kcat -b localhost:9092 -P -t payments 2>/dev/null
hints:
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic dlq.payments --partitions 1 --config errors.deadletterqueue.group.enable=true`"
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name payers --alter --add-config share.auto.offset.reset=earliest,share.delivery.count.limit=2,errors.deadletterqueue.topic.name=dlq.payments`"
  - "`kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic payments --group payers --release --timeout-ms 15000`"
checks:
  - name: payers gives up after 2 deliveries
    run: |
      kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name payers --describe | grep -o 'share.delivery.count.limit=[0-9]*' | head -n 1
    expect: share.delivery.count.limit=2
  - name: dlq.payments allows share groups
    run: |
      kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name dlq.payments --describe | grep -o 'errors.deadletterqueue.group.enable=[a-z]*' | head -n 1
    expect: errors.deadletterqueue.group.enable=true
  - name: all four payments reached the DLQ after 2 deliveries
    run: |
      kcat -b localhost:9092 -C -t dlq.payments -e -q -f '%h\n' 2>/dev/null | grep '__dlq.errors.group=payers' | grep -c '__dlq.errors.delivery.count=2'
    expect: "4"
    within: 60
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic dlq.payments --partitions 1 --config errors.deadletterqueue.group.enable=true
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name payers --alter --add-config share.auto.offset.reset=earliest,share.delivery.count.limit=2,errors.deadletterqueue.topic.name=dlq.payments
  kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic payments --group payers --release --timeout-ms 15000
```

```task
id: qf-fan-out
title: An SNS fan-out
goal: |
  The setup creates the topic `signups` with 1 partition and 3 records. Two services each need every signup, as two SQS queues subscribed to one SNS topic would: make share groups `welcome-email` and `crm-sync` that start at the earliest record, and run one consumer in each that accepts all three.
setup: |
  @include shared/cloud.sh
  stop_clients
  drop_share_group welcome-email share.auto.offset.reset
  drop_share_group crm-sync share.auto.offset.reset
  fresh_topic signups 1
  printf 'user-1\nuser-2\nuser-3\n' | kcat -b localhost:9092 -P -t signups 2>/dev/null
hints:
  - "Set `share.auto.offset.reset=earliest` on each group with `kafka-configs.sh --entity-type groups`."
  - "`kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic signups --group welcome-email --timeout-ms 15000`, then the same for `crm-sync`."
  - "Read LAG, not START-OFFSET: the start offset shown can stay behind after every record is accepted."
checks:
  - name: both groups start at the earliest record
    run: |
      for g in welcome-email crm-sync; do kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name $g --describe 2>/dev/null | grep -o 'share.auto.offset.reset=earliest' | head -n 1; done
    expect: |
      share.auto.offset.reset=earliest
      share.auto.offset.reset=earliest
  - name: welcome-email has accepted all three
    run: |
      kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group welcome-email 2>/dev/null | awk '$1=="welcome-email" && $2=="signups" {print $3, $5}'
    expect: "0 0"
    within: 30
  - name: crm-sync has accepted all three
    run: |
      kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group crm-sync 2>/dev/null | awk '$1=="crm-sync" && $2=="signups" {print $3, $5}'
    expect: "0 0"
    within: 30
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name welcome-email --alter --add-config share.auto.offset.reset=earliest
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name crm-sync --alter --add-config share.auto.offset.reset=earliest
  kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic signups --group welcome-email --timeout-ms 15000
  kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic signups --group crm-sync --timeout-ms 15000
```
