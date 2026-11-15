---
id: pubsub-and-eventbridge
title: Pub/Sub and EventBridge
summary: "Google Cloud Pub/Sub sits between a queue and a log: subscriptions take acknowledgements per message, yet can seek back to a time or a snapshot. Amazon EventBridge routes events by pattern, and keeps them only in an archive, except on its new Custom Event Bus, which retains them and orders them per event group. This lesson maps both onto Kafka, seeks a consumer group to a time and back to a snapshot as Pub/Sub does, and builds an EventBridge rule out of a filtering consumer."
minutes: 40
objectives:
  - Map Pub/Sub topics, subscriptions, ack deadlines, ordering keys, exactly-once delivery, dead-letter topics and export subscriptions onto Kafka
  - Quote Pub/Sub's limits on message size, retention and throughput, region tier by region tier
  - Seek a consumer group to a time with --to-datetime and back to a saved snapshot with --export and --from-file
  - Map EventBridge buses, rules, targets, retries, archives and replays onto Kafka, and say what the Custom Event Bus changes
  - Build a rule out of a consumer group that filters one topic into another
sources:
  - title: "Pub/Sub: subscription overview"
    url: https://docs.cloud.google.com/pubsub/docs/subscription-overview
  - title: "Pub/Sub: subscription properties"
    url: https://docs.cloud.google.com/pubsub/docs/subscription-properties
  - title: "Pub/Sub: topic properties"
    url: https://docs.cloud.google.com/pubsub/docs/topic-properties
  - title: "Pub/Sub: create a topic"
    url: https://docs.cloud.google.com/pubsub/docs/create-topic
  - title: "Pub/Sub quotas and limits"
    url: https://docs.cloud.google.com/pubsub/quotas
  - title: "Pub/Sub: order messages"
    url: https://docs.cloud.google.com/pubsub/docs/ordering
  - title: "Pub/Sub: exactly-once delivery"
    url: https://docs.cloud.google.com/pubsub/docs/exactly-once-delivery
  - title: "Pub/Sub: lease management"
    url: https://docs.cloud.google.com/pubsub/docs/lease-management
  - title: "Pub/Sub: handle message failures"
    url: https://docs.cloud.google.com/pubsub/docs/handling-failures
  - title: "Pub/Sub: replay and purge messages with seek"
    url: https://docs.cloud.google.com/pubsub/docs/replay-overview
  - title: "Pub/Sub: BigQuery subscriptions"
    url: https://docs.cloud.google.com/pubsub/docs/bigquery
  - title: "What Is Amazon EventBridge?"
    url: https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-what-is.html
  - title: "Archiving and replaying events in EventBridge"
    url: https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-archive.html
  - title: "How EventBridge retries delivering events"
    url: https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-rule-retry-policy.html
  - title: "Sending events with PutEvents"
    url: https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-putevents.html
  - title: "EventBridge schemas"
    url: https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-schema.html
  - title: "Amazon EventBridge quotas"
    url: https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-quota.html
  - title: "What is the EventBridge Custom Event Bus?"
    url: https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-custom-bus-what-is.html
  - title: "Ordering and deduplicating events on a Custom Event Bus"
    url: https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-custom-bus-ordering.html
  - title: "Kafka basic operations: managing consumer groups"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
---

## Pub/Sub: topics and subscriptions

A Pub/Sub publisher writes to a **topic**; each **subscription** of the topic gets every message. "A topic can have multiple subscriptions, but a given subscription belongs to a single topic", and subscriptions come in three types: **pull**, **push** (Pub/Sub calls your HTTPS endpoint), and **export** subscriptions that "export your messages directly to a Google Cloud resource", BigQuery or Cloud Storage ([subscription overview](https://docs.cloud.google.com/pubsub/docs/subscription-overview)).

A subscriber acknowledges each message within its **ack deadline**: 10 seconds by default, 10 to 600 seconds ([subscription properties](https://docs.cloud.google.com/pubsub/docs/subscription-properties)). The client libraries extend it for you "by issuing periodic modifyAckDeadline requests", by default up to an hour ([lease management](https://docs.cloud.google.com/pubsub/docs/lease-management)). Unacknowledged messages come back. "By default, Pub/Sub offers at-least-once delivery with no ordering guarantees on all subscription types."

Against Kafka:

| Pub/Sub | Kafka | |
| --- | --- | --- |
| topic | topic | |
| subscription | a share group (per-message acks, no order) or a consumer group (offsets, order per partition) | each gets every message |
| ack deadline, 10 to 600 s | `share.record.lock.duration.ms`, 15 to 60 s by default | a client extends both |
| ordering key | record key | Pub/Sub orders per key; Kafka per partition |
| dead-letter topic, 5 to 100 delivery attempts | share-group DLQ, `share.delivery.count.limit` 2 to 10 by default | |
| seek to a time | `--reset-offsets --to-datetime` | |
| snapshot | `--reset-offsets --to-current --export`, then `--from-file` | |
| export subscription to BigQuery | a Kafka Connect sink connector ([[kafka-connect]]) | |
| push subscription | no counterpart in the broker; a consumer that calls HTTP | |

### Ordering keys

Ordering is opt-in, at both ends. A publisher sets an **ordering key**, "a string that identifies related messages that should be ordered", and "you must publish all messages with the same ordering key in the same region"; the subscription must have message ordering on, and it cannot be changed after creation ([ordering](https://docs.cloud.google.com/pubsub/docs/ordering)). Each key is capped: "the maximum publisher throughput is 1 MBps for each ordering key" ([quotas](https://docs.cloud.google.com/pubsub/quotas)). Redelivery keeps the order by repeating: "Redeliveries of a message trigger redelivery of all subsequent messages for that key, even acknowledged ones."

That last rule is what a Kafka consumer group does after a crash, too: it restarts from its committed offset and rereads everything after it, for every key in the partition.

### Exactly-once delivery

A pull subscription can turn on **exactly-once delivery**: "No redelivery occurs after the message is successfully acknowledged", and "No redelivery occurs while a message is outstanding". It has limits ([exactly-once delivery](https://docs.cloud.google.com/pubsub/docs/exactly-once-delivery)): "Only the pull subscription type supports exactly-once delivery", within one cloud region, and only "when subscribers connect to the service in the same region". The publisher can still cause duplicates: "A subscription might receive multiple copies of the same message" from publisher retries. And the latency is "significantly higher".

So it is exactly-once **acknowledgement**, a promise about redelivery. Kafka's exactly-once is something else: transactions that commit a consumer's offsets and its output records together, inside Kafka ([[transactions-and-exactly-once]]). A share group's acknowledgements are not transactional at all.

### Dead letters and retries

A subscription can forward undeliverable messages to a **dead-letter topic** after a number of delivery attempts, "an integer between 5 and 100", 5 by default, and "The maximum number of delivery attempts is approximate" ([handling failures](https://docs.cloud.google.com/pubsub/docs/handling-failures)). A retry policy can back off between redeliveries: "The longest backoff duration that you can specify is 600 seconds" ([subscription properties](https://docs.cloud.google.com/pubsub/docs/subscription-properties)). Kafka share groups have the limit and the DLQ ([[share-groups]]) but no backoff: a released record is available again at once.

### Retention, limits and expiry

Pub/Sub keeps messages longer than SQS and shorter than Kafka can:

- A **subscription** keeps unacknowledged messages for 7 days by default, from 10 minutes to 31 days. It can also **retain acknowledged messages** for that duration, which seek needs ([subscription properties](https://docs.cloud.google.com/pubsub/docs/subscription-properties)).
- A **topic** can keep messages too, from 10 minutes to 31 days ([topic properties](https://docs.cloud.google.com/pubsub/docs/topic-properties)), so a subscription can replay messages published before it was created ([create a topic](https://docs.cloud.google.com/pubsub/docs/create-topic)).
- An idle subscription **expires**: "By default, subscriptions expire after 31 days of subscriber inactivity". A Kafka group's committed offsets also expire, after `offsets.retention.minutes` (7 days) with the group empty.

From the [quotas page](https://docs.cloud.google.com/pubsub/quotas): a message's `data` field up to 10 MB, 100 attributes, 10,000 subscriptions on a topic. Throughput quotas are per project and per region tier, counted in 1,000-byte kB:

| Region tier | Publish | Pull and StreamingPull |
| --- | --- | --- |
| Large (europe-west1, europe-west4, us-central1, us-east1, us-east4, us-west1, us-west2) | 4 GB/s | 4 GB/s |
| Medium (asia-east1, asia-northeast1, asia-southeast1, europe-west2, europe-west3) | 800 MB/s | 800 MB/s |
| Small (every other region) | 200 MB/s | 400 MB/s |

## Seek, on the node

Pub/Sub's **seek** is a way of "allowing you to alter the acknowledgment state of messages in bulk". Two forms ([replay overview](https://docs.cloud.google.com/pubsub/docs/replay-overview)):

- **Seek to a time**: "Seeking to a time marks every message received by Pub/Sub before the time as acknowledged", and everything after it as not, so a past time replays and a future time purges. The page warns that it is "imprecise", partly because of "Possible clock skew among Pub/Sub servers".
- **Seek to a snapshot**: a snapshot saves a subscription's acknowledgement state; "The maximum possible lifetime of a snapshot is seven days."

A consumer group's committed offset is the same kind of mark, a single one per partition: everything before it counts as read. Make a topic with three old records, then, in a later second, two new ones, and a group that has read all five:

```console runnable
$ mkdir -p ~/lab/cloud

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic ledger --partitions 1
Created topic ledger.

$ printf 'e-0\ne-1\ne-2\n' | kcat -b localhost:9092 -P -t ledger

$ t=$(date +%s); w=0; until [ "$(date +%s)" -gt "$t" ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 0.2; done

$ printf 'e-3\ne-4\n' | kcat -b localhost:9092 -P -t ledger

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --topic ledger --to-latest --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
replayer        ledger          0          5
```

- **The `until` loop** waits for the clock to pass into the next second, at most 60 tries of 0.2 seconds, so the second batch is written in a later second and its timestamps are later than the first batch's. That can be less than a second later; here it was about half a second.
- **`--to-latest --execute`** on a group that does not exist yet creates it with offset 5 committed: as if it had read and acknowledged everything.

Now seek to the time of the first new record. kcat prints each record's timestamp in milliseconds with `%T`; `--to-datetime` wants `YYYY-MM-DDThh:mm:ss.sss`, which Kafka reads as UTC when no zone is given:

```console runnable
$ kcat -b localhost:9092 -C -t ledger -e -q -f '%o %T %s\n' 2>/dev/null
0 1794751270633 e-0
1 1794751270633 e-1
2 1794751270633 e-2
3 1794751271116 e-3
4 1794751271116 e-4

$ ts=$(kcat -b localhost:9092 -C -t ledger -o 3 -c 1 -e -q -f '%T' 2>/dev/null)

$ dt=$(date -u -d @$((ts / 1000)) +%Y-%m-%dT%H:%M:%S).$(printf '%03d' $((ts % 1000)))

$ echo "$dt"
2026-11-15T14:01:11.116

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --topic ledger --to-datetime "$dt" --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
replayer        ledger          0          3
```

Offsets 0 to 2 share one timestamp, since kcat sent them in one batch, and 3 and 4 share a later one, 483 ms after it. Your timestamps and date will differ; the gap between the batches is what matters.

- **`-o 3 -c 1`**: start at offset 3 and stop after one record; `%T` without a newline, since `$(...)` keeps the value only.
- **`date -u -d @SECONDS`** turns the seconds into a UTC date; `ts % 1000` adds the milliseconds, padded to three digits by `printf '%03d'`.
- **`NEW-OFFSET 3`**: the first record at or after the time. Offsets 0 to 2 stay "acknowledged", 3 and 4 will be read again. A Kinesis `AT_TIMESTAMP` iterator picks the same record.

Kafka's version is exact where Pub/Sub's is approximate: the broker looks the time up in the partition's time index ([[the-log-on-disk]]) and every record carries its own timestamp.

A **snapshot** is an export of the group's offsets to a file, and a seek to it is a reset from the file:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --all-topics --to-current --dry-run --export > ~/lab/cloud/snapshot.csv

$ cat ~/lab/cloud/snapshot.csv
ledger,0,3

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --topic ledger --to-latest --execute > /dev/null

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --from-file ~/lab/cloud/snapshot.csv --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
replayer        ledger          0          3
```

- **`--to-current --dry-run --export`**: plan a reset to where the group already is, change nothing, and print the plan as CSV, `topic,partition,offset`: here `ledger,0,3`.
- **`--from-file`**: apply a saved plan. It needs no `--topic` or `--all-topics`, because the file names the topics and partitions. The group is back at its snapshot, offset 3.

A Kafka snapshot lasts as long as the file, but it is only useful while retention still holds the records it points at. Every reset needs the group to be inactive ([[consumer-groups]]); Pub/Sub seeks a live subscription, and warns that delivered messages "don't instantly become consistent with the seek operation", which "might take as long as a minute".

## BigQuery subscriptions

"A BigQuery subscription is a type of export subscription" that "writes messages to an existing BigQuery table as they are received", with no subscriber code. A topic schema in Avro or Protocol Buffers maps to columns; a message the subscription cannot write is negatively acknowledged and sent again, and moves to a dead-letter topic if one is set. It is at-least-once: "the BigQuery subscription only supports at least once delivery" ([BigQuery subscriptions](https://docs.cloud.google.com/pubsub/docs/bigquery)).

Kafka does the same with a sink connector in Kafka Connect, a process you run (or a managed connector). More moving parts, and the same connector model for every destination.

## EventBridge: a router

An EventBridge **event bus** receives events and a **rule** with an **event pattern** sends each matching event to up to 5 **targets** ([quotas](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-quota.html)). The default bus receives events from AWS services; custom buses take your own, sent with `PutEvents`. EventBridge also has **Pipes**, "for point-to-point integrations", and **Scheduler**, for cron-like jobs ([what is EventBridge](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-what-is.html)).

Delivery is retried: "By default, EventBridge retries sending the event for 24 hours and up to 185 times with an exponential back off and jitter". After that, "the event is dropped", unless the target has a dead-letter queue ([retries](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-rule-retry-policy.html)). Limits on the Classic bus:

- **Size**: a `PutEvents` request holds up to 10 entries, and "The total request size ... must be less than 1 MB (1,048,576 bytes)"; one event can use it all ([PutEvents](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-putevents.html)).
- **Rules**: 300 per bus by default, 100 in af-south-1 and eu-south-1.
- **PutEvents rate**, per Region: 10,000 requests a second in us-east-1, us-west-2 and eu-west-1, down to 400 in the Regions the table does not list ([quotas](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-quota.html)).

The **schema registry** holds the structure of events: schemas for every AWS service's events, schemas you upload, and schemas **discovered** from events on a bus; "EventBridge supports both OpenAPI 3 and JSONSchema Draft4 formats", and you can download code bindings from a schema ([schemas](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-schema.html)). Kafka's schema registries ([[serialization-and-schemas]]) work the other way round: the producer registers the schema, and the registry checks compatibility.

### Archive and replay

A Classic bus keeps nothing. An **archive** keeps the events that match a pattern, "indefinitely" by default or for a number of days; a **replay** sends the events of a time frame back to the source bus, optionally to chosen rules ([archive and replay](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-archive.html)). The docs list the catches:

- "Events aren't necessarily replayed in the same order that they were added to the archive"; a replay works in one-minute intervals.
- "We recommend you delay replaying archived events for 10 minutes to make sure all events are replayed", since events reach the archive late.
- "Archive events can only be replayed to the source event bus", and "You can have a maximum of ten active concurrent replays per account per AWS Region."
- Replayed events carry a `replay-name` field, so targets can tell them apart.

In Kafka the topic is the archive, and a replay is a new consumer group, or an old one reset, reading from a time, in order, at its own pace, without touching anyone else.

### The Custom Event Bus

EventBridge now has a second bus type: "For new applications, start with the Custom Event Bus." The **Custom Event Bus** "routes events to subscribers that you create, retains events for a period that you set, and supports ordered delivery, replay, and non-JSON payloads" ([what is EventBridge](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-what-is.html)). The console calls the older one **Custom Event Bus - Classic**; this lesson says Classic bus. The new bus's features read like a log's ([Custom Event Bus](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-custom-bus-what-is.html)):

- "Retention of every event for 1 to 365 days, set on the bus."
- "Ordered (FIFO) delivery within an event group, per subscriber": the publisher sets `SystemMetadata.EventGroupId`, a subscriber of type `FIFO` delivers in order within each group ([ordering](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-custom-bus-ordering.html)).
- "A starting position for each subscriber, so a new subscriber can read retained events and a paused subscriber can resume without loss."
- Deduplication at publish time, by content or by a key you supply, "within a 5-minute window", which with FIFO subscribers the docs call "exactly-once ingestion".
- `PutRawEvents` for JSON, Avro, Protobuf or raw bytes; a subscriber has one target; a bus takes up to 500,000 events a second, and one event group 1,500 (events plus KB) a second.

One sentence on the ordering page is worth reading twice: "Within a FIFO subscriber, a failed delivery holds up every event group, not only the group of the event that failed." That is a Kafka partition's head-of-line blocking, at the scale of a whole subscriber.

## A rule, on the node

A rule is a filter with somewhere to send what passes. In Kafka the filter runs in a consumer: read the topic as a group, keep what matches, produce it to the target topic. Three events on a bus topic, and a rule that forwards those from `shop`:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic bus --partitions 1
Created topic bus.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop-events --partitions 1
Created topic shop-events.

$ printf '%s\n' '{"source":"shop","detail-type":"OrderPlaced","id":1}' '{"source":"billing","detail-type":"InvoicePaid","id":2}' '{"source":"shop","detail-type":"OrderShipped","id":3}' | kcat -b localhost:9092 -P -t bus

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic bus --group rule-shop --from-beginning --timeout-ms 10000 2>/dev/null | grep '"source":"shop"' | kcat -b localhost:9092 -P -t shop-events

$ kcat -b localhost:9092 -C -t shop-events -e -q 2>/dev/null
{"source":"shop","detail-type":"OrderPlaced","id":1}
{"source":"shop","detail-type":"OrderShipped","id":3}
```

- **`printf '%s\n' ...`**: one JSON event per line, each one record.
- **`--group rule-shop`**: the rule's own position on the bus, so it can stop and resume; EventBridge keeps that state for you.
- **`grep '"source":"shop"'`**: the event pattern `{"source": ["shop"]}`, done the crude way. A real rule runs in a service: a small consumer program, or a Kafka Streams `filter` writing to an output topic ([[kafka-streams-basics]]).

The difference in cost: EventBridge filters on its side and sends you only what matches; a Kafka consumer fetches every record and throws most away, so a busy topic with a picky rule moves a lot of bytes for little. The difference in control: the Kafka rule can be replayed, reset, scaled to the partition count, and changed without asking a service.

```mistakes
- **Expecting a Pub/Sub subscription created today to see yesterday's messages.** Only with topic retention, or with a seek to before its creation.
- **Turning on ordering keys and expecting order on an existing subscription.** Ordering is set when the subscription is created.
- **Reading exactly-once delivery as end-to-end exactly-once.** It stops redelivery after a successful ack, on pull subscriptions in one region; publisher retries can still duplicate.
- **Resetting a Kafka group while it runs.** The tool refuses unless the group is empty; stop the consumers first.
- **Replaying an EventBridge archive and expecting the original order.** Replays go minute by minute, not in order.
- **Filtering a firehose topic in every consumer.** Each consumer pays for every byte; filter once into a narrower topic.
```

## Practice

```quiz
id: pe-ack
question: What are the default and the maximum ack deadline of a Pub/Sub subscription?
options:
  - 30 seconds and 12 hours
  - text: 10 seconds and 600 seconds
    correct: true
  - 1 minute and 5 minutes
  - 30 seconds and 60 seconds
explain: 30 s and 12 h are SQS's visibility timeout; 1 and 5 minutes Service Bus's lock; 30 and 60 s a share group's lock and its default upper bound.
```

```quiz
id: pe-eod
question: Which of these does Pub/Sub's exactly-once delivery require?
options:
  - text: A pull subscription
    correct: true
  - text: Subscribers connecting in the same region
    correct: true
  - A push subscription
  - A Kafka transaction
explain: Push and export subscriptions do not support it.
```

```quiz
id: pe-seek
question: A consumer group has read all 100 records of a partition. You reset it with --to-datetime to a time between the timestamps of offsets 59 and 60. What happens?
options:
  - It rereads all 100
  - text: Its committed offset becomes 60, and the next consumer rereads offsets 60 to 99
    correct: true
  - Its committed offset becomes 59
  - Nothing, because the group has already read them
explain: The reset picks the first record at or after the time, like Pub/Sub marking everything before the time as acknowledged.
```

```quiz
id: pe-archive
question: How does an EventBridge archive replay differ from replaying a Kafka topic with a new consumer group?
options:
  - text: The archive replay is not in the original order, goes only to the source bus, and is limited to ten at once per account and Region
    correct: true
  - The archive keeps events for at most 24 hours
  - The Kafka replay changes what other groups read
  - There is no difference
explain: A Kafka group rereads a partition in order without affecting any other group.
```

```task
id: pe-seek-time
title: Seek to a time
goal: |
  The topic `audit` (1 partition) holds 4 older records (offsets 0 to 3) and, written in a later second, 3 newer ones (offsets 4 to 6). The consumer group `auditor` has read all 7. A bug was fixed: replay from the first newer record, as a Pub/Sub seek to its publish time would. Reset `auditor` with `--to-datetime` to the timestamp of offset 4, so that its committed offset is 4.
setup: |
  @include shared/cloud.sh
  stop_clients
  labdir cloud
  drop_group auditor
  fresh_topic audit 1
  printf 'a-0\na-1\na-2\na-3\n' | kcat -b localhost:9092 -P -t audit 2>/dev/null
  t=$(date +%s); w=0; until [ "$(date +%s)" -gt "$t" ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 0.2; done
  printf 'a-4\na-5\na-6\n' | kcat -b localhost:9092 -P -t audit 2>/dev/null
  /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group auditor --topic audit --to-latest --execute >/dev/null 2>&1
hints:
  - "`kcat -b localhost:9092 -C -t audit -o 4 -c 1 -e -q -f '%T'` prints offset 4's timestamp in milliseconds."
  - "`date -u -d @SECONDS +%Y-%m-%dT%H:%M:%S`, then a dot and the milliseconds padded to three digits."
  - "`kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group auditor --topic audit --to-datetime 2026-11-14T13:05:11.538 --execute`, with your time."
checks:
  - name: auditor's committed offset is 4
    run: |
      kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group auditor 2>/dev/null | awk '$1=="auditor" && $2=="audit" && $3=="0" {print $4}'
    expect: "4"
  - name: audit still holds all 7 records
    run: |
      kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic audit 2>/dev/null | cut -d: -f3
    expect: "7"
solution: |
  ts=$(kcat -b localhost:9092 -C -t audit -o 4 -c 1 -e -q -f '%T' 2>/dev/null)
  dt=$(date -u -d @$((ts / 1000)) +%Y-%m-%dT%H:%M:%S).$(printf '%03d' $((ts % 1000)))
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group auditor --topic audit --to-datetime "$dt" --execute
```

```task
id: pe-rule
title: An EventBridge rule
goal: |
  The topic `events` (1 partition) holds 5 JSON events from the sources `shop`, `billing` and `crm`. Build a rule that sends every event whose source is `billing` to the existing topic `billing-events`, unchanged: read `events` as the consumer group `rule-billing`, keep the lines with `"source":"billing"`, and produce them to `billing-events`.
setup: |
  @include shared/cloud.sh
  stop_clients
  drop_group rule-billing
  fresh_topic billing-events 1
  fresh_topic events 1
  printf '%s\n' '{"source":"shop","id":1}' '{"source":"billing","id":2}' '{"source":"crm","id":3}' '{"source":"billing","id":4}' '{"source":"shop","id":5}' | kcat -b localhost:9092 -P -t events 2>/dev/null
hints:
  - "`kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group rule-billing --from-beginning --timeout-ms 15000 2>/dev/null | grep '\"source\":\"billing\"'`"
  - "Pipe that into `kcat -b localhost:9092 -P -t billing-events`."
checks:
  - name: billing-events holds the two billing events, in order
    run: |
      kcat -b localhost:9092 -C -t billing-events -e -q 2>/dev/null
    expect: |
      {"source":"billing","id":2}
      {"source":"billing","id":4}
    within: 30
  - name: rule-billing has read all five events
    run: |
      kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group rule-billing 2>/dev/null | awk '$1=="rule-billing" && $2=="events" {print $4}'
    expect: "5"
solution: |
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group rule-billing --from-beginning --timeout-ms 15000 2>/dev/null | grep '"source":"billing"' | kcat -b localhost:9092 -P -t billing-events
```
