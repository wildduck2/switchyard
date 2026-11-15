---
id: the-cloud-landscape
title: Logs, queues, fan-out and routers
summary: "The cloud services that move messages come in four shapes: logs (Kinesis, Event Hubs, and every managed Kafka), queues (SQS, Service Bus queues), fan-out services (SNS, Service Bus topics, Pub/Sub) and routers (EventBridge). This lesson sorts them, sets six questions to ask of each, and answers the questions for Kafka on the node, so the rest of the module can answer them for every cloud service against the same baseline."
minutes: 35
objectives:
  - Sort the cloud messaging services into logs, queues, fan-out services and routers
  - Ask each service six questions, from the unit of order to whether Kafka clients connect
  - Answer the six questions for Kafka with keyed records, two consumer groups and their committed offsets
  - Say for each service who keeps a reader's position, the service or the reader
sources:
  - title: "Amazon Kinesis Data Streams: terminology and concepts"
    url: https://docs.aws.amazon.com/streams/latest/dev/key-concepts.html
  - title: "Amazon SQS visibility timeout"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html
  - title: "Fanout Amazon SNS notifications to Amazon SQS queues"
    url: https://docs.aws.amazon.com/sns/latest/dg/sns-sqs-as-subscriber.html
  - title: "What Is Amazon EventBridge?"
    url: https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-what-is.html
  - title: "Pub/Sub: subscription overview"
    url: https://docs.cloud.google.com/pubsub/docs/subscription-overview
  - title: "Event Hubs features and terminology"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-features
  - title: "Azure Service Bus queues, topics, and subscriptions"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-queues-topics-subscriptions
  - title: "DynamoDB metadata tables and load balancing in KCL"
    url: https://docs.aws.amazon.com/streams/latest/dev/kcl-dynamoDB.html
  - title: "What is Amazon MSK?"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/what-is-msk.html
resources:
  - title: "Asynchronous messaging options in Azure"
    url: https://learn.microsoft.com/en-us/azure/architecture/guide/technology-choices/messaging
    kind: guide
    note: Microsoft's own guide to choosing between Event Hubs, Service Bus and Event Grid; a vendor writing about its own range, and clear about what each is for.
---

## Nothing here runs in the cloud

Every service in this module needs a cloud account, and the lab has neither an account nor the internet. Emulators exist for some of them, but none runs on this node (LocalStack, for one, now needs an auth token). So the module does two things instead:

- It teaches each service **from its own documentation**, with every limit quoted from the page it comes from and linked in the lesson's sources. Limits change; when a page gives different numbers for different tiers or regions, the lesson says so rather than pick one.
- It does **the job each service does on the Kafka node**: a Kinesis shard's limits with client quotas, an SQS visibility timeout with a share group's lock, a Pub/Sub seek with `--to-datetime`, and so on. The graded tasks run on Kafka. Where a question is about reasoning, not commands, the task asks you to write an answer file that a check reads for exact words.

Pages from companies that sell a service (Confluent, Aiven) are named as vendor sources when the module cites them.

## Four shapes

Strip the product names away and the services come in four shapes. A shape is about **where a message lives and what removes it**.

| Shape | What it is | A message is removed when | Services |
| --- | --- | --- | --- |
| Log | an append-only, partitioned sequence that readers read at their own position | its retention runs out, never because someone read it | Kafka, Amazon MSK, Confluent Cloud, Aiven, Amazon Kinesis Data Streams, Azure Event Hubs |
| Queue | a store of messages that competing workers take one at a time | a worker says it is done | Amazon SQS, Azure Service Bus queues |
| Fan-out | a topic that copies each message to every subscription | each copy is removed in its own subscription | Amazon SNS, Azure Service Bus topics and subscriptions, Google Cloud Pub/Sub |
| Router | a bus that matches each event against rules and sends it to targets | it has been delivered (or, on the newest EventBridge bus, its retention runs out) | Amazon EventBridge |

The services say it in their own words:

- Kinesis: "A Kinesis data stream is a set of shards. Each shard has a sequence of data records." Records stay for "the retention period", 24 hours by default ([Kinesis concepts](https://docs.aws.amazon.com/streams/latest/dev/key-concepts.html)).
- Event Hubs: an event hub is "an append-only log that stores events. Equivalent to a Kafka topic." ([Event Hubs features](https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-features)).
- SQS: when you receive a message "it remains in the queue but becomes temporarily invisible to other consumers", and you delete it when you have processed it ([visibility timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)).
- Service Bus: queues offer "First In, First Out (FIFO) message delivery to one or more competing consumers", and a topic subscription "resembles a virtual queue that receives copies of the messages that are sent to the topic" ([queues, topics and subscriptions](https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-queues-topics-subscriptions)).
- SNS with SQS: "you can publish a message to the topic and Amazon SNS sends an Amazon SQS message to the subscribed queue" ([SNS fanout](https://docs.aws.amazon.com/sns/latest/dg/sns-sqs-as-subscriber.html)).
- Pub/Sub: "A topic can have multiple subscriptions, but a given subscription belongs to a single topic" ([subscription overview](https://docs.cloud.google.com/pubsub/docs/subscription-overview)).
- EventBridge: event buses "are routers that receive events and delivers them to zero or more targets" ([what is EventBridge](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-what-is.html)).

Two services blur the lines. Pub/Sub subscriptions take acknowledgements per message like a queue, yet can **seek** back in time like a log. And EventBridge now has two buses: the Classic one routes and forgets, while the newer Custom Event Bus "retains events for a period that you set" and delivers in order per event group ([what is EventBridge](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-what-is.html)), which makes it a log underneath. Kafka blurs them from the other side: a topic is a log, and since 4.2 a **share group** reads it like a queue ([[share-groups]]).

Managed Kafka is not a fifth shape. Amazon MSK "runs open-source versions of Apache Kafka" ([What is Amazon MSK?](https://docs.aws.amazon.com/msk/latest/developerguide/what-is-msk.html)); Confluent Cloud and Aiven run Kafka-compatible services. They are logs, and the last lesson covers what each one changes.

## Six questions

The rest of the module asks every service the same six questions:

1. **The unit of order.** Within what does order hold: a partition, a shard, a message group, a session, an ordering key, or nothing?
2. **The unit of parallelism.** What caps the number of readers working at once on one stream of messages?
3. **Who keeps a reader's position**: the service, or the reader in a store of its own?
4. **What removes a message**: an acknowledgement, or retention?
5. **Replay**: can a reader go back, and how far?
6. **The Kafka API**: do Kafka clients connect unchanged?

Plus the limits that bite: the largest message, the longest retention, throughput per unit.

## Kafka's answers, on the node

Answer them for Kafka first, with the tools from Parts 1 to 3. Make the lab folder and a topic of three partitions, then send five keyed records with kcat:

```console runnable
$ mkdir -p ~/lab/cloud

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic rides --partitions 3
Created topic rides.

$ printf 'car-1:start\ncar-2:start\ncar-1:stop\ncar-3:start\ncar-2:stop\n' | kcat -b localhost:9092 -P -t rides -K:

$ kcat -b localhost:9092 -C -t rides -e -q -f '%p %o %k %s\n' 2>/dev/null | sort
0 0 car-1 start
0 1 car-1 stop
2 0 car-2 start
2 1 car-3 start
2 2 car-2 stop
```

- **`-K:`** splits each input line at the first `:` into key and value.
- **`-f '%p %o %k %s\n'`**: partition, offset, key and value of each record; `-e` stops at the end of every partition, `-q` drops kcat's own messages, and `2>/dev/null` drops the warnings kcat prints on stderr.
- **`sort`** groups the lines by partition, since kcat prints partitions in whatever order its fetches return them.

Both records of `car-1` are in partition 0, `start` before `stop`, and both of `car-2` are in partition 2, in the same order. `car-3` hashed to partition 2 as well, and partition 1 got nothing: which partition a key lands in does not matter here, only that all of its records land in the same one. That is answer 1: **order holds within a partition**, and a key picks the partition. (kcat's default partitioner hashes keys with CRC32, the Java client with murmur2, so the two put a key in different partitions; [[topics-partitions-and-offsets]] showed it.)

Now two applications read the topic, each as its own consumer group:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic rides --group billing --from-beginning --timeout-ms 10000 2>/dev/null | wc -l
5

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic rides --group audit --from-beginning --timeout-ms 10000 2>/dev/null | wc -l
5
```

- **`--group billing`**, **`--group audit`**: two groups, two independent readers.
- **`--timeout-ms 10000`**: stop after 10 seconds without a record, so the command returns. On the way out the consumer logs a `TimeoutException` on stderr, and before its first record it prints a note that the KIP-848 consumer protocol is production-ready, which means the console consumer still uses the classic group protocol unless told otherwise; `2>/dev/null` hides both. [[rebalancing]] covered that protocol.
- **`wc -l`** counts the records each printed.

Both read all five. Reading took nothing away: that is answer 4, **a record is removed by retention, not by being read**. Each group's position is stored by the broker:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
billing         rides           0          2               2               0               -               -               -
billing         rides           1          0               0               0               -               -               -
billing         rides           2          3               3               0               -               -               -
```

The rows follow the kcat output: 2 records in partition 0, none in partition 1, 3 in partition 2, and `billing` has committed the end of each, so `LAG` is 0 everywhere. `CONSUMER-ID`, `HOST` and `CLIENT-ID` are `-` because the console consumer has exited and the group has no members. `CURRENT-OFFSET` is the group's committed offset on each partition, kept in the internal topic `__consumer_offsets` by the group coordinator ([[consumer-groups]]). That is answer 3: **the broker keeps each group's position**. `2>/dev/null` hid the stderr line `Consumer group 'billing' has no active members.`

The other answers come from earlier modules:

| Question | Kafka 4.4 |
| --- | --- |
| Unit of order | the partition |
| Unit of parallelism | one consumer per partition in a consumer group; a share group may put many on one partition, without order |
| Who keeps the position | the broker: committed offsets in `__consumer_offsets` |
| What removes a record | retention (`retention.ms`, `retention.bytes`) or compaction, never a read |
| Replay | any offset or time still retained, with `--reset-offsets` |
| Kafka API | it is the Kafka API |

## Who keeps the position, elsewhere

The third question is the one that most changes how you build a consumer. Each service's own docs answer it:

| Service | Who keeps a reader's position | From the docs |
| --- | --- | --- |
| Kafka | the broker | committed offsets per group |
| Kinesis | the reader | the Kinesis Client Library keeps "the most recent checkpoint sequence number for the shard" in a lease table in DynamoDB, one per application ([KCL and DynamoDB](https://docs.aws.amazon.com/streams/latest/dev/kcl-dynamoDB.html)) |
| Event Hubs over AMQP | the reader | "In AMQP, checkpointing is the consumer's responsibility", usually in Azure Blob Storage ([Event Hubs features](https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-features)) |
| Event Hubs over Kafka | the service | Kafka consumer groups on Event Hubs "can store offsets in the Event Hubs service" ([Kafka FAQ](https://learn.microsoft.com/en-us/azure/event-hubs/apache-kafka-frequently-asked-questions)) |
| SQS, Service Bus | the service | there is no position: each message is in flight or deleted |
| Pub/Sub | the service | acknowledgement state per message, per subscription |

A Kinesis application therefore needs a DynamoDB table and the rights to write it, and pays for it: the KCL page warns that "Your account is charged for the costs associated with the DynamoDB table". A Kafka consumer needs nothing but the cluster.

```mistakes
- **Calling every cloud service "a queue".** Kinesis and Event Hubs are logs: reading does not remove anything, and many applications read the same data.
- **Expecting a queue to replay.** SQS and Service Bus delete a message once it is processed; there is nothing to go back to.
- **Forgetting where the position lives.** A KCL application's checkpoints are in DynamoDB, an AMQP Event Hubs reader's in Blob Storage: both are yours to create, secure and pay for.
- **Treating managed Kafka as a different model.** MSK runs Apache Kafka; what changes is who operates it and which settings you may touch.
```

## Practice

```quiz
id: cl-shape
question: Which of these services are logs, where reading a message does not remove it?
options:
  - text: Amazon Kinesis Data Streams
    correct: true
  - text: Azure Event Hubs
    correct: true
  - Amazon SQS
  - Azure Service Bus queues
explain: Kinesis and Event Hubs keep records for a retention period; SQS and Service Bus remove a message when a worker finishes with it.
```

```quiz
id: cl-position
question: Where does a Kinesis Client Library application keep its position in each shard?
options:
  - In the shard, like a Kafka committed offset
  - text: In a lease table in Amazon DynamoDB, one per application, as a checkpoint sequence number
    correct: true
  - Nowhere; Kinesis deletes records once they are read
  - In an SQS queue
explain: Each lease row holds the shard id, its checkpoint and the worker that owns it.
```

```quiz
id: cl-groups
question: Two Kafka consumer groups read the same topic. What does the second one see?
options:
  - Only the records the first group has not read
  - text: Every record still retained; each group keeps its own committed offsets
    correct: true
  - Nothing until the first group commits
  - Half of the records
explain: The same holds for two Kinesis applications, two Event Hubs consumer groups and two Pub/Sub subscriptions.
```

```task
id: cl-two-apps
title: Two applications, one stream
goal: |
  The setup creates the topic `trips` with 3 partitions and 6 records. Two applications must each process every record: read the whole topic once as the consumer group `pricing` and once as the consumer group `fraud`, so that both groups have committed offsets at the end of every partition.
setup: |
  @include shared/cloud.sh
  stop_clients
  labdir cloud
  drop_group pricing
  drop_group fraud
  fresh_topic trips 3
  printf 't-1:a\nt-2:b\nt-3:c\nt-4:d\nt-5:e\nt-6:f\n' | kcat -b localhost:9092 -P -t trips -K: 2>/dev/null
hints:
  - "`kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic trips --group pricing --from-beginning --timeout-ms 15000`"
  - "Then the same with `--group fraud`."
checks:
  - name: pricing has committed 6 records in all, with no lag
    run: |
      kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pricing 2>/dev/null | awk '$1=="pricing" && $2=="trips" {c += $4; l += $6} END {print c, l}'
    expect: "6 0"
    within: 30
  - name: fraud has committed 6 records in all, with no lag
    run: |
      kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group fraud 2>/dev/null | awk '$1=="fraud" && $2=="trips" {c += $4; l += $6} END {print c, l}'
    expect: "6 0"
    within: 30
  - name: the topic still holds all 6 records
    run: |
      kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic trips 2>/dev/null | awk -F: '{s += $3} END {print s}'
    expect: "6"
solution: |
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic trips --group pricing --from-beginning --timeout-ms 15000
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic trips --group fraud --from-beginning --timeout-ms 15000
```

```task
id: cl-who-keeps
title: Who keeps the position
goal: |
  Write `~/lab/cloud/position.txt` with exactly five lines, in this order: `kafka=`, `kinesis-kcl=`, `eventhubs-amqp=`, `eventhubs-kafka=` and `pubsub=`, each followed by `service` or `reader`: who keeps a reader's position for that service, from the table in this lesson. The broker of Kafka counts as the service.
setup: |
  @include shared/cloud.sh
  labdir cloud
  rm -f /home/learner/lab/cloud/position.txt
hints:
  - "The broker counts as the service. KCL keeps checkpoints in DynamoDB, an AMQP Event Hubs reader in Blob Storage."
  - "`printf 'kafka=service\n...' > ~/lab/cloud/position.txt`"
checks:
  - name: position.txt has the five answers
    run: cat /home/learner/lab/cloud/position.txt
    expect: |
      kafka=service
      kinesis-kcl=reader
      eventhubs-amqp=reader
      eventhubs-kafka=service
      pubsub=service
solution: |
  printf 'kafka=service\nkinesis-kcl=reader\neventhubs-amqp=reader\neventhubs-kafka=service\npubsub=service\n' > ~/lab/cloud/position.txt
```
