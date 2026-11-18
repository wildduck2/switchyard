---
id: queues-and-logs
title: Queues and logs
summary: "A queue hands each message to one worker and forgets it once it is acknowledged; a log keeps every event and lets each reader keep its own position. Set the two side by side on delivery, retention, replay, push and pull, and ordering, then watch two consumer groups read the same Kafka topic in full while the log stays as it was."
minutes: 40
objectives:
  - Contrast a queue (delete on acknowledge, competing consumers) with a log (retained, each reader at its own offset)
  - Explain push and pull delivery and why Kafka consumers pull
  - Explain how a consumer's position in a log is one offset per partition, and what that makes possible
  - Say what ordering a queue and a log promise, and where Kafka's ordering stops
  - Read one topic from two consumer groups and show that reading removed nothing
  - Say what share groups add to Kafka, and which module covers them
sources:
  - title: "Apache Kafka 4.4: Design, The Consumer"
    url: https://kafka.apache.org/44/design/design/
  - title: "Apache Kafka 4.4: Introduction"
    url: https://kafka.apache.org/44/getting-started/introduction/
  - title: "RabbitMQ: Queues"
    url: https://www.rabbitmq.com/docs/queues
  - title: "RabbitMQ: Streams and Super Streams"
    url: https://www.rabbitmq.com/docs/streams
  - title: "Amazon SQS visibility timeout"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html
---

## Two shapes for the same traffic

Both a queue and a log sit between programs that produce messages and programs that consume them, so that neither has to wait for the other. They differ in one question: **what happens to a message once it has been read?**

**A queue** holds messages until a consumer has dealt with them. RabbitMQ's documentation calls a queue "an ordered collection of messages providing FIFO semantics" ([Queues](https://www.rabbitmq.com/docs/queues)). The broker delivers each message to one consumer, the consumer acknowledges it when done, and the broker deletes it. RabbitMQ's streams page says it plainly: all its queue types have destructive consume behaviour, and messages are deleted from the queue once a consumer has finished with them ([Streams](https://www.rabbitmq.com/docs/streams)). Amazon SQS works the same way: a received message stays in the queue but is hidden from other consumers for a **visibility timeout** (30 seconds by default), and the consumer deletes it when it has processed it; if it does not, the message reappears for another consumer ([SQS visibility timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)).

**A log** keeps messages for as long as its retention says, whether or not anyone read them. The broker does not track which messages were consumed. Each reader has its own position, an offset, and moves it forward as it goes; in Kafka a consumer group commits that offset to the broker, but it is still one number per partition, not a mark on each message. Kafka's introduction: "events are not deleted after consumption" ([Introduction](https://kafka.apache.org/44/getting-started/introduction/)).

| | Queue (RabbitMQ classic and quorum queues, SQS) | Log (Kafka topic, RabbitMQ stream, Kinesis) |
| --- | --- | --- |
| After a message is processed | Deleted on acknowledgement | Kept until retention removes it |
| Who tracks progress | The broker, per message | The reader: one offset per partition, which it commits (Kafka stores it for the group) |
| Several workers on one stream of work | Built in: competing consumers each take different messages | Split by partition: each partition goes to one member of a group |
| Several independent readers | One queue per reader, each a copy | Built in: any number of readers, no copies |
| Read old messages again | No, they are gone | Yes, move the offset back |
| Typical delivery | RabbitMQ pushes to consumers; SQS consumers poll | Pulled by consumers |
| Order | RabbitMQ: FIFO per queue, until redelivery or priorities reorder it; SQS: best effort, or per message group in FIFO queues | Total order within a partition |

The rest of this lesson takes those rows one at a time.

## Who remembers what was read

Kafka's design document explains why it does not track consumption on the broker. Most messaging systems "keep metadata about what messages have been consumed on the broker", and that brings two problems ([Design, Consumer Position](https://kafka.apache.org/44/design/design/)):

- If the broker marks a message consumed as soon as it sends it, and the consumer crashes before processing it, "that message will be lost".
- If the broker waits for an acknowledgement, and the consumer processes the message but fails before acknowledging, "the message will be consumed twice". The broker also has to keep state for every single message.

Kafka's answer is that "the position of a consumer in each partition is just a single integer, the offset of the next message to consume". A whole partition's progress is one number, cheap to store and to check. The consumer saves it, **commits** it, back to Kafka now and then, and a restarted consumer continues from there.

That integer gives Kafka its "side benefit": "A consumer can deliberately rewind back to an old offset and re-consume data." This is **replay**, and a queue cannot do it, because the messages are gone. Replay is how you fix a bug and reprocess yesterday's events, fill a new database from history, or test a new consumer against real traffic.

## Push and pull

In a **push** system the broker sends messages to consumers as they arrive. RabbitMQ registers a consumer and "will push messages to the client", with a **prefetch** limit on how many unacknowledged messages a consumer may hold ([Queues](https://www.rabbitmq.com/docs/queues)). Push gets messages out fast, but the broker has to guess how much each consumer can take.

In a **pull** system the consumer asks for messages when it is ready. Kafka consumers pull. The design document gives the reason: "A pull-based system has the nicer property that the consumer simply falls behind and catches up when it can", and a pull can fetch everything after the consumer's position in one batch ([Design, Push vs. pull](https://kafka.apache.org/44/design/design/)). A slow consumer cannot be flooded, and a consumer that was down for an hour simply reads an hour of events when it comes back. The cost is that a consumer with nothing to do keeps asking, which Kafka softens with long polls that wait on the broker for data to arrive.

## Many workers, many readers

A queue shines at **competing consumers**: ten workers take messages from one queue, each message goes to exactly one worker, and adding workers adds throughput, one message at a time.

A log shines at **fan-out**: the billing service, the search indexer and the analytics loader all read every order, each at its own pace, from one copy. A queue gives each reader its own copy instead, one queue per reader.

Kafka shares work through **consumer groups**. Consumers that use the same group id split the topic's partitions between them, so each partition is read by one member, and the group commits one offset per partition. A different group reads the whole topic again, independently. So within a group, work is shared by partition, not by message, and a group can have at most as many busy members as the topic has partitions. The consumer-groups module covers this in full.

That limit is why Kafka 4 added **share groups** ("queues for Kafka", KIP-932), production-ready since Kafka 4.2, with dead-letter topics added in 4.4: members of a share group take individual records from the same partitions, acknowledge each record, and get unacknowledged ones redelivered, as queue consumers do, while the records stay in the log. The design document introduces them as "another type of group" for cases where "some traditional messaging workloads are not a good fit for consumer groups" ([Design, The Share Consumer](https://kafka.apache.org/44/design/design/)). They have a module of their own, [[share-groups]].

## Ordering

A queue is FIFO, but only until something goes wrong: a message that is redelivered after a failed worker, or one with a higher priority, comes out of order, and several competing consumers finish messages in whatever order they finish.

A Kafka topic promises a total order **within a partition**. Events with the same key go to the same partition, so all of one user's or one order's events are read in the order they were written. There is no order across partitions. A topic with one partition, like the ones in this module, has one order for everything, and also only one reader per group at a time. The trade between order and parallelism is the subject of [[topics-partitions-and-offsets]].

## See it: two groups, one log

Make a topic with four orders:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders-demo --partitions 1
Created topic orders-demo.

$ printf 'o1\no2\no3\no4\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders-demo
```

Read it as the consumer group `billing`:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders-demo --group billing --from-beginning --max-messages 4 --timeout-ms 10000
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
o1
o2
o3
o4
Processed a total of 4 messages
```

- **`--group billing`** makes this consumer a member of the group `billing`. The group commits its offset as it reads, and the consumer commits once more when it closes.
- **`--from-beginning`**, with a group, applies only when the group has no committed offset yet: it sets where a brand-new group starts. A group that has an offset always continues from it.

Run the same command again, with a timeout so it gives up:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders-demo --group billing --from-beginning --max-messages 4 --timeout-ms 5000
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
[2026-11-14 14:42:37,536] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 0 messages
```

- **`--timeout-ms 5000`** stops the consumer if no event arrives for five seconds.
- **`ERROR Error processing message, terminating consumer process`** with **`org.apache.kafka.common.errors.TimeoutException`** is how the console consumer reports that the timeout ran out. It looks like a failure, but it is the normal end of a bounded read, and it goes to standard error like the notice.
- **`Processed a total of 0 messages`**: the group got nothing this time.

Nothing came back. `billing` committed offset 4, so it continues from there, and there is nothing after 4 yet. To this group, the topic behaves like a drained queue. But the events are still there, and another group sees all of them:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders-demo --group shipping --from-beginning --max-messages 4 --timeout-ms 10000
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
o1
o2
o3
o4
Processed a total of 4 messages

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders-demo --time -2
orders-demo:0:0
```

`shipping` read all four from offset 0, and the earliest offset is still 0: two groups consumed everything and nothing was deleted. Ask the broker where each group stands:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing

Consumer group 'billing' has no active members.

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
billing         orders-demo     0          4               4               0               -               -               -
```

- **`kafka-consumer-groups.sh --describe --group billing`** shows a group's committed offsets, one row per partition.
- **`has no active members`**: the console consumer has exited, so the group is empty; its offsets are kept.
- **`CURRENT-OFFSET`** 4 is the committed offset: the next event this group will read.
- **`LOG-END-OFFSET`** 4 is the partition's end, the same number `kafka-get-offsets.sh --time -1` prints.
- **`LAG`** is the difference, 0: the group has read everything. Lag is the number to watch on any consumer, and [[consumer-groups]] reads it in full.
- **`CONSUMER-ID`**, **`HOST`** and **`CLIENT-ID`** name the member that owns the partition, `-` while nobody does.

Replay is moving that offset back. The consumer-groups module does it with `kafka-consumer-groups.sh --reset-offsets`; for now, note that it is possible at all only because the log kept the events.

```mistakes
- **Expecting a Kafka topic to empty as it is read.** Reading moves a group's offset; only retention deletes events.
- **Adding consumers to a group beyond the partition count.** Within a consumer group each partition has one reader; the extra members sit idle. Share groups lift this limit.
- **Expecting order across partitions.** Kafka orders events within a partition only.
- **Thinking `--from-beginning` replays for a group that has read before.** It only sets where a new group starts.
- **Choosing a log because replay sounds useful when the job is a work queue with per-message retries.** That is a queue's job, or a share group's.
```

## Practice

```quiz
id: ql-delete
question: In a RabbitMQ classic or quorum queue, what happens to a message once its consumer acknowledges it?
options:
  - It stays until retention removes it
  - text: It is deleted
    correct: true
  - It moves to a stream
  - It is sent to every other consumer
explain: Queues have destructive consume behaviour. A log keeps messages until retention removes them.
```

```quiz
id: ql-position
question: How does Kafka track how far a consumer group has read a partition?
options:
  - A flag on every message
  - text: One committed offset per partition, the next message to read
    correct: true
  - A list of acknowledged message ids on the broker
  - It does not; consumers start from the end each time
explain: '"The position of a consumer in each partition is just a single integer."'
```

```quiz
id: ql-pull
question: Why do Kafka consumers pull rather than have the broker push?
options:
  - Pushing is not possible over TCP
  - text: A consumer that falls behind simply catches up when it can, and it can fetch a large batch at once
    correct: true
  - Pull has lower latency than push in every case
  - Brokers cannot tell when a consumer connects
explain: A slow consumer cannot be flooded, and one that was down reads the backlog when it comes back.
```

```quiz
id: ql-replay
question: Which of these can a Kafka consumer group do that a classic queue cannot?
options:
  - text: Read events again after it has processed them, by moving its offset back
    correct: true
  - Deliver each message to exactly one of several workers
  - Acknowledge a message
  - Hold messages until a consumer connects
explain: Replay needs the events to still be there, which a queue does not keep.
```

```quiz
id: ql-groups
question: Group `a` has read all 10 events of a one-partition topic. Group `b` has never read it. What does `b` get when it reads with `--from-beginning`?
options:
  - Nothing, the events were consumed
  - text: All 10 events
    correct: true
  - Only events written after `a` finished
  - An error
explain: Each group has its own offset, and reading by `a` deleted nothing.
```

```quiz
id: ql-order
question: What order does Kafka guarantee?
options:
  - One order across the whole topic, whatever the partitions
  - text: The order of events within each partition
    correct: true
  - No order at all
  - The order of acknowledgements
explain: Events with the same key land in the same partition, so they keep their order.
```

```task
id: ql-two-groups
title: Two readers, one log
goal: |
  Create the topic `orders` with one partition and write four events to it: `o1`, `o2`, `o3` and `o4`. Then read the whole topic as the consumer group `billing`, and again as the consumer group `shipping`, so that both groups have committed offset 4. The topic must still start at offset 0.
setup: |
  @include shared/reset.sh
  reset_group billing
  reset_group shipping
  reset_topic orders
hints:
  - "`printf 'o1\\no2\\no3\\no4\\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders`"
  - "`kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --group billing --from-beginning --max-messages 4 --timeout-ms 10000`, then the same with `shipping`."
checks:
  - name: orders holds four events from offset 0
    run: /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders --time -2 2>/dev/null; /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders --time -1 2>/dev/null
    expect: |
      orders:0:0
      orders:0:4
  - name: billing has committed offset 4
    run: /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk '$2 == "orders" { print $4 }'
    expect: "4"
  - name: shipping has committed offset 4
    run: /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group shipping 2>/dev/null | awk '$2 == "orders" { print $4 }'
    expect: "4"
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 1
  printf 'o1\no2\no3\no4\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --group billing --from-beginning --max-messages 4 --timeout-ms 10000
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --group shipping --from-beginning --max-messages 4 --timeout-ms 10000
```
