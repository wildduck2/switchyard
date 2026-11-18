---
id: when-to-use-kafka
title: When to use Kafka, and when not
summary: "Kafka's own documentation lists seven uses, from messaging to a commit log for other systems, and they share one shape: many events, many readers, and history worth keeping. Go through them, then through the jobs Kafka does badly, and meet one limit for real: a 2 MB event refused by the producer, and the claim-check pattern that sends a reference instead."
minutes: 30
objectives:
  - Name the uses the Kafka documentation lists and the shape they have in common
  - Recognise jobs that fit a queue, a request-reply call or a database better than Kafka
  - Read the error Kafka gives for an event larger than the producer's `max.request.size`
  - "Use the claim-check pattern: store a large payload elsewhere and send a reference"
  - Read a vendor's "when not to use Kafka" claim critically, and check it against the current release
sources:
  - title: "Apache Kafka 4.4: Use cases"
    url: https://kafka.apache.org/44/getting-started/uses/
  - title: "Apache Kafka 4.4: Introduction"
    url: https://kafka.apache.org/44/getting-started/introduction/
  - title: "Apache Kafka 4.4: Design"
    url: https://kafka.apache.org/44/design/design/
  - title: "Apache Kafka protocol support in Azure Event Hubs"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/azure-event-hubs-apache-kafka-overview
resources:
  - title: "Claim Check (Enterprise Integration Patterns)"
    url: https://www.enterpriseintegrationpatterns.com/patterns/messaging/StoreInLibrary.html
    kind: reference
    note: "The pattern this lesson uses for large payloads, from the book that named most messaging patterns."
---

## What Kafka is used for

The Kafka documentation lists seven uses ([Use cases](https://kafka.apache.org/44/getting-started/uses/)):

- **Messaging.** Kafka as a replacement for a traditional message broker, with "better throughput, built-in partitioning, replication, and fault-tolerance" for large-scale message processing.
- **Website activity tracking.** The original use at LinkedIn: page views, searches and other actions published to topics as "real-time publish-subscribe feeds", one topic per activity type, read by real-time processing, monitoring and the data warehouse.
- **Metrics.** Operational data from many applications aggregated into "centralized feeds of operational data".
- **Log aggregation.** Application and server logs collected as "a cleaner abstraction of log or event data as a stream of messages", with lower latency than collecting files.
- **Stream processing.** Data flowing through "processing pipelines consisting of multiple stages": raw events read from one topic, enriched or aggregated, and written to another, with Kafka Streams or another processor.
- **Event sourcing.** An application design where "state changes are logged as a time-ordered sequence of records", which Kafka's support for very large stored logs suits.
- **Commit log.** Kafka as an "external commit-log for a distributed system": nodes replicate data through it, and a failed node re-syncs by reading it.

To those, today's practice adds two that grew out of Connect: **change data capture**, streaming every change of a database into topics ([[change-data-capture]]), and **integration** between services that publish events instead of calling each other.

They share a shape:

- **Many events**: thousands to millions a second, where a broker that handles each message individually would struggle.
- **Many readers**: several independent systems want the same events, now or later.
- **History worth keeping**: someone will want to replay, backfill a new system, or rebuild state from the log.
- **Order per entity**: the events of one user, order or row must stay in order, and the events of different ones need not.

When a job has most of those, Kafka is a strong fit. When it has none of them, Kafka is probably more machine than the job needs.

## When something else fits better

- **A task queue with per-message handling.** Send this email, resize that image, with retries, delays, priorities and a dead-letter queue for failures. Brokers built around queues, such as RabbitMQ, SQS and Service Bus, do this directly. Kafka's consumer groups share work by partition and track one offset per partition, so one slow or poisoned message holds up its whole partition. Share groups (Kafka 4.2, with dead-letter topics in 4.4) bring per-record acknowledgement to Kafka; [[share-groups]] sets them against RabbitMQ and SQS.
- **Request and reply.** A caller that needs an answer now is better served by HTTP or gRPC, or by NATS's request-reply. Over Kafka, every reply needs a reply topic, a correlation id and a consumer waiting on it; [[event-driven-patterns]] shows why that fights the log.
- **Large payloads.** Kafka is built for events of bytes to kilobytes. By default a producer refuses a request over 1 MB, and so does the broker. Videos, PDFs and model files go to object storage, and the event carries a reference: the demonstration below.
- **Routing by content.** RabbitMQ's exchanges route each message by its routing key or headers, and Service Bus and Pub/Sub filter by rules on the broker. Kafka routes by topic and partition only; a consumer that wants a subset reads everything and filters, or a stream processor writes the subset to its own topic.
- **Querying current state.** A topic is not a database: you cannot ask it for "the order with id 42" or "all orders over 100". Keep the current state in a database, a cache or a Kafka Streams state store fed from the topic.
- **Small volume and a small team.** A few hundred messages a minute between two services do not need a cluster to run, secure, monitor and upgrade. A managed queue or a managed Kafka service saves that work; so might the database you already have.
- **One order for everything at scale.** A total order across all events needs one partition, and one partition is read by one consumer per group at a time. If you truly need both, the problem needs rethinking, not a different broker.

## Reading "when not to use Kafka" critically

Pages that tell you when not to use Kafka are often written by someone selling the alternative. Microsoft's Event Hubs documentation is a fair example of a careful one: it says Kafka "doesn't implement, for instance, the competing-consumer queue pattern", cannot filter by "server-evaluated rules other than plain offsets", and has "no facilities to track the lifecycle of a job initiated by a message or sidelining faulty messages into a dead-letter queue" ([Event Hubs for Kafka](https://learn.microsoft.com/en-us/azure/event-hubs/azure-event-hubs-apache-kafka-overview)).

Two of those three points were true of consumer groups and are now answered in Apache Kafka itself: share groups implement competing consumers with per-record acknowledgement, production-ready since 4.2, and Kafka 4.4 adds dead-letter topics for them. The point about server-side filtering still stands. The lesson is not that Microsoft is wrong, but that such claims have a date: check them against the release you will run, which for this course is 4.4.

## See a limit: the 1 MB event

Make a topic and try to send one event of 2,000,000 bytes:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic big-demo --partitions 1
Created topic big-demo.

$ head -c 2000000 /dev/zero | tr '\0' x | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic big-demo
[2026-11-14 14:43:24,623] ERROR Error when sending message to topic big-demo with key: null, value: 2000000 bytes with error: (org.apache.kafka.clients.producer.internals.ErrorLoggingCallback)
org.apache.kafka.common.errors.RecordTooLargeException: The message is 2000088 bytes when serialized which is larger than 1048576, which is the value of the max.request.size configuration.
```

- **`head -c 2000000 /dev/zero | tr '\0' x`** makes a line of two million `x` characters, with no newline. The console producer sends it as one event.
- **`ERROR Error when sending message to topic big-demo`** is the producer's callback reporting that the send failed, with the key (`null`, since this line has none) and the value's size. Like every log line of the tools, it goes to standard error.
- **`RecordTooLargeException`** names the reason. **`2000088 bytes when serialized`** is the value plus 88 bytes of overhead: the record's own fields and the header of the batch that would carry it. **`1048576`** is 1 MiB, the default of the producer setting **`max.request.size`**, the largest request the producer will send.

The producer refused the event before it reached the broker. The broker has its own limit too, `message.max.bytes`, about 1 MB by default, and a topic can override it with `max.message.bytes`. The limits can be raised, but large events make every replica, every consumer fetch and every retry carry them; [[configuration-and-tuning]] looks at what raising them costs.

```console runnable
$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic big-demo --time -1
big-demo:0:0
```

Nothing was written: the log end offset is still 0.

## The claim check

The **claim check** pattern solves it: store the large payload somewhere built for large objects, object storage in production, and send an event that says where it is. The event stays small, every reader gets the reference, and only the readers that need the payload fetch it.

```console runnable
$ mkdir -p ~/lab/claim-demo && head -c 2000000 /dev/zero > ~/lab/claim-demo/video-1.bin

$ echo "video-1:$HOME/lab/claim-demo/video-1.bin" | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic big-demo --reader-property parse.key=true --reader-property key.separator=:

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic big-demo --from-beginning --max-messages 1 --timeout-ms 10000 --formatter-property print.key=true
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
video-1	/home/learner/lab/claim-demo/video-1.bin
Processed a total of 1 messages
```

The event is a key, `video-1`, and a path of about 40 bytes; the 2 MB file stayed on disk. In production the path would be an object storage URL, and the event would also carry what a reader needs to decide whether to fetch it: the size, the content type, a checksum.

```mistakes
- **Choosing Kafka for a handful of messages between two services.** The cluster costs more than the problem.
- **Using a consumer group as a work queue with slow, failing jobs.** One stuck message blocks its partition; use a queue or a share group.
- **Raising message size limits to push files through Kafka.** Store the file elsewhere and send a reference.
- **Taking a "when not to use Kafka" page at face value.** Check who wrote it and which Kafka release it describes.
```

## Practice

```quiz
id: wk-shape
question: Which job fits Kafka best?
options:
  - Two services sending a few requests a minute and waiting for answers
  - text: Every click on a website, read by analytics, recommendations and fraud detection, kept for a month for reprocessing
    correct: true
  - Storing user profile photos
  - Sending a password-reset email exactly when a user asks
explain: Many events, many readers and history worth keeping.
```

```quiz
id: wk-not
question: Which of these are jobs where something other than Kafka's consumer groups is usually the better fit?
options:
  - text: A task queue with per-message retries, delays and priorities
    correct: true
  - text: A synchronous request that needs an answer in the same call
    correct: true
  - text: Moving 500 MB video files between services
    correct: true
  - Feeding the same stream of orders to five independent services
explain: Fan-out to many readers is what a log is for. The other three fit a queue (or a share group), a direct call, and object storage with a claim check.
```

```quiz
id: wk-too-large
question: A producer sends a 3 MB event with default settings. What happens?
options:
  - The broker splits it into three events
  - text: The producer refuses it with RecordTooLargeException, because it is larger than max.request.size
    correct: true
  - It is written and compressed
  - The consumer receives only the first 1 MB
explain: '`max.request.size` defaults to 1048576 bytes, and the broker has its own limit too.'
```

```quiz
id: wk-claim
question: What does an event carry in the claim-check pattern?
options:
  - The whole payload, compressed
  - text: A reference to where the payload is stored, plus what a reader needs to decide whether to fetch it
    correct: true
  - Nothing; the consumer polls object storage instead
  - The payload split over several events
explain: The event stays small; the payload lives in storage built for large objects.
```

```quiz
id: wk-dated
question: A vendor page says Kafka cannot do competing consumers or dead-letter queues. What is the right reading in Kafka 4.4?
options:
  - It is correct and always will be
  - text: It describes consumer groups; share groups now provide competing consumers with per-record acks, and 4.4 adds dead-letter topics for them
    correct: true
  - Kafka has always had dead-letter queues in the broker
  - Share groups were removed in 4.4
explain: Claims like this have a date; check them against the release you run.
```

```task
id: wk-claim-check
title: Send the claim, not the file
goal: |
  The file `/home/learner/lab/claim/report-7.bin` is 2,000,000 bytes, too large for an event. Send one event to the topic `reports` (it already exists, with one partition) with the key `report-7` and, as the value, the file's full path `/home/learner/lab/claim/report-7.bin`. The topic must end with exactly one event.
setup: |
  @include shared/reset.sh
  reset_topic reports
  /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic reports --partitions 1 >/dev/null 2>&1
  mkdir -p /home/learner/lab/claim
  head -c 2000000 /dev/zero > /home/learner/lab/claim/report-7.bin
folder: /home/learner/lab/claim
hints:
  - "Send a line `report-7:/home/learner/lab/claim/report-7.bin` with `--reader-property parse.key=true --reader-property key.separator=:`."
  - "Only the first `:` splits key from value, so the path may contain more."
checks:
  - name: reports holds exactly one event
    run: /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic reports --time -1 2>/dev/null
    expect: "reports:0:1"
  - name: the event is report-7 with the file's path
    run: /opt/kafka/bin/kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic reports --from-beginning --max-messages 1 --timeout-ms 8000 --formatter-property print.key=true --formatter-property key.separator=' => ' 2>/dev/null
    expect: "report-7 => /home/learner/lab/claim/report-7.bin"
  - name: the file is still 2,000,000 bytes
    run: wc -c < /home/learner/lab/claim/report-7.bin | tr -d ' '
    expect: "2000000"
solution: |
  echo 'report-7:/home/learner/lab/claim/report-7.bin' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic reports --reader-property parse.key=true --reader-property key.separator=:
```
