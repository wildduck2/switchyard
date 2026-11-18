---
id: poison-messages
title: Poison messages
summary: "A poison message is a record that fails every time: bytes the deserializer cannot read, a value no retry will fix, or one that crashes the process outright. In a log, where the consumer's position is one offset, it stops its partition until someone moves past it. This lesson makes a deserialization failure with the console consumer, sees three different outcomes depending on flags and groups, inspects the bad record's bytes with kcat, copies it to a dead-letter topic and skips it with --shift-by 1. It ends with how RabbitMQ, NATS JetStream, Pulsar, Redis Streams, SQS, Pub/Sub, Service Bus and Kinesis count deliveries and dead-letter for you."
minutes: 45
objectives:
  - Name the kinds of poison message and say why each stops a partition
  - Make a deserialization failure, and say what the console consumer does with and without `--skip-message-on-error` and with a group
  - Describe what a Java consumer gets from `RecordDeserializationException` and how it moves past the record
  - Find a stuck group's bad record, read it and its bytes with kcat, copy it to a dead-letter topic and skip it with `--shift-by 1` or `--to-offset`
  - Compare delivery counts, delivery limits and built-in dead-letter queues in RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis Streams, SQS, Pub/Sub, Service Bus and Kinesis
sources:
  - title: "RecordDeserializationException (Javadoc)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/common/errors/RecordDeserializationException.html
  - title: "KIP-1036: Extend RecordDeserializationException exception"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1036%3A+Extend+RecordDeserializationException+exception
  - title: "ConsoleConsumerOptions.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/ConsoleConsumerOptions.java
  - title: "ConsoleConsumer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/ConsoleConsumer.java
  - title: "IntegerDeserializer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/common/serialization/IntegerDeserializer.java
  - title: "Kafka Streams configs (deserialization.exception.handler, errors.dead.letter.queue.topic.name)"
    url: https://kafka.apache.org/44/configuration/kafka-streams-configs/
  - title: "Redpanda: Kafka compatibility"
    url: https://docs.redpanda.com/current/develop/kafka-clients/
  - title: "RabbitMQ: dead letter exchanges"
    url: https://www.rabbitmq.com/docs/dlx
  - title: "RabbitMQ: quorum queues (poison message handling)"
    url: https://www.rabbitmq.com/docs/quorum-queues
  - title: "NATS JetStream: ack responses and redelivery"
    url: https://docs.nats.io/learn/jetstream/acknowledgment
  - title: "Pulsar: messaging concepts (negative acks, retry letter topic, dead letter topic)"
    url: https://pulsar.apache.org/docs/next/concepts-messaging/
  - title: "Redis: XPENDING"
    url: https://redis.io/docs/latest/commands/xpending/
  - title: "Amazon SQS: dead-letter queues"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-dead-letter-queues.html
  - title: "Google Cloud Pub/Sub: handling message failures"
    url: https://docs.cloud.google.com/pubsub/docs/handling-failures
  - title: "Google Cloud Pub/Sub: subscription retry policy"
    url: https://docs.cloud.google.com/pubsub/docs/subscription-retry-policy
  - title: "Azure Service Bus: dead-letter queues"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-dead-letter-queues
  - title: "AWS Lambda: failed batch records for a Kinesis event source"
    url: https://docs.aws.amazon.com/lambda/latest/dg/kinesis-on-failure-destination.html
---

## A record that fails every time

The previous two lessons retried. A **poison message** is the record for which retrying is pointless: it fails the same way on every attempt, on every consumer, after every restart. Four kinds turn up:

- **Bytes the deserializer cannot read.** A producer wrote JSON to a topic whose consumers expect Avro, a schema changed without a compatible path ([[serialization-and-schemas]]), or a test tool wrote a string where an integer belongs. The consumer fails before your code even sees the record.
- **A value your code always rejects.** It deserializes, but a required field is missing, an id refers to nothing, a number is out of range.
- **A value that triggers a bug.** An exception the code never expected, thrown for this record and no other.
- **A value that kills the process.** It runs the consumer out of memory, or into a native crash, before any `catch` can run. The consumer restarts, reads its last commit, fetches the same record, and dies again: a crash loop.

In a log, all four stop the partition, and the reason is the one this module started with: the consumer's position is one offset. It cannot be "past" a record it has not finished. A per-message queue can park one message and hand out the next; a Kafka consumer group has to move its offset past the bad record on purpose, and the question is only whether it does that knowingly, with the record saved somewhere, or by accident.

## A deserialization failure

Integers on the wire are four bytes, big-endian. Write three of them to a topic, and one three-byte string in the middle:

```console runnable
$ mkdir -p ~/lab/patterns && cd ~/lab/patterns

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic counts --partitions 1
Created topic counts.

$ printf '\000\000\000\007\n\000\000\000\052\nbad\n\000\000\000\011\n' | kcat -b localhost:9092 -P -t counts -p 0
```

- **`printf '\000\000\000\007\n...'`**: `\NNN` is a byte given in octal. `\000\000\000\007` is the integer 7 in four bytes, `\052` is 42 and `\011` is 9; the `\n` after each ends a record, since kcat splits its input at newlines. None of the integers contains the byte `\n`, so the split is safe.
- **`bad`**: three bytes, one too few for an integer: the poison.

Read it with the console consumer, telling it the values are integers:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic counts --from-beginning --value-deserializer org.apache.kafka.common.serialization.IntegerDeserializer --timeout-ms 10000
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
7
42
Processed a total of 3 messages
[2026-11-14 18:48:28,852] ERROR Unknown error when running consumer:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.SerializationException: Size of data received by IntegerDeserializer is not 4
	at org.apache.kafka.common.serialization.IntegerDeserializer.deserialize(IntegerDeserializer.java:32)
	at org.apache.kafka.common.serialization.IntegerDeserializer.deserialize(IntegerDeserializer.java:25)
	at org.apache.kafka.common.serialization.Deserializer.deserialize(Deserializer.java:87)
	at org.apache.kafka.tools.consumer.DefaultMessageFormatter.lambda$deserialize$0(DefaultMessageFormatter.java:125)
	at java.base/java.util.Optional.map(Optional.java:260)
	at org.apache.kafka.tools.consumer.DefaultMessageFormatter.deserialize(DefaultMessageFormatter.java:125)
	at org.apache.kafka.tools.consumer.DefaultMessageFormatter.writeTo(DefaultMessageFormatter.java:187)
	at org.apache.kafka.tools.consumer.ConsoleConsumer.process(ConsoleConsumer.java:121)
	at org.apache.kafka.tools.consumer.ConsoleConsumer.run(ConsoleConsumer.java:81)
	at org.apache.kafka.tools.consumer.ConsoleConsumer.main(ConsoleConsumer.java:62)
```

- **The first line** is a notice every console consumer prints: Kafka 4 has a new group protocol (KIP-848), and the console consumer still uses the classic one unless told `group.protocol=consumer` ([[rebalancing]]). It has nothing to do with the failure; the rest of this lesson hides it with `2>/dev/null` where it gets in the way.
- **`--value-deserializer org.apache.kafka.common.serialization.IntegerDeserializer`**: the class "to use for deserializing values". The console consumer fetches raw bytes and deserializes them while formatting each record; the stack trace shows it, `IntegerDeserializer` called from `DefaultMessageFormatter`, the formatter that prints each record.
- **`7`, `42`**: the first two records, read as integers.
- **`Processed a total of 3 messages`**: the count includes the record that failed, since the tool counts a record before formatting it. It comes before the `ERROR` because the tool prints its total while closing, and only then does its `main` method log the exception as `Unknown error when running consumer` and exit with status 1.
- **`SerializationException: Size of data received by IntegerDeserializer is not 4`**: the deserializer's own check, word for word from its source, followed by the Java stack trace. The tool gives up and exits; `9`, a perfectly good record, is never printed.

A consumer that meets a poison message and stops is the safe failure: nothing is lost, and someone notices. The console consumer has a flag for the other choice:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic counts --from-beginning --value-deserializer org.apache.kafka.common.serialization.IntegerDeserializer --skip-message-on-error --timeout-ms 10000 2>&1 | grep -v '^\s*at '
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
7
42
[2026-11-14 18:48:33,414] ERROR Error processing message, skipping this message:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.SerializationException: Size of data received by IntegerDeserializer is not 4
9
[2026-11-14 18:48:43,420] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 4 messages
```

- **`--skip-message-on-error`**: "If there is an error when processing a message, skip it instead of halt." The error is logged as `Error processing message, skipping this message` and the tool goes on to `9`.
- **`2>&1 | grep -v '^\s*at '`**: merge stderr into stdout and drop the stack frames, so the error lines stay readable.
- **The second ERROR** is the usual end of a `--timeout-ms` run: ten seconds without a record. It is not a failure.
- **`Processed a total of 4 messages`**: all four, the skipped one included.

Skipping with a log line is better than stopping when the log line goes somewhere a person reads, and worse when it does not. Now the third outcome, the one that surprises people. Run the first command again, without the skip flag, but as a group:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic counts --group counter --from-beginning --value-deserializer org.apache.kafka.common.serialization.IntegerDeserializer --timeout-ms 10000 2>/dev/null
7
42

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group counter 2>/dev/null | awk '$1=="counter" {print $3, $4, $5, $6}'
0 3 4 1
```

The tool stopped at the bad record, as before. But the group's commit is 3, past it, with a lag of 1. When the console consumer closes, it seeks back to the first record it fetched and did not get to, to "avoid auto-committing offsets which haven't been consumed"; the bad record was taken off its list before it failed, so the first one not reached is `9`, at offset 3, and closing commits that. The next run of the group prints `9` and nothing else. The poison message was skipped without anyone choosing to: not printed, not saved, and its only trace is the error this run wrote to stderr, which `2>/dev/null` threw away here. Every consumer program has some such rule buried in it; know what yours does before a poison message finds out for you.

## In a Java consumer

The Java client deserializes inside `poll()`. A record its deserializer cannot read makes `poll()` throw a `RecordDeserializationException`, "raised for any error that occurs while deserializing records received by the consumer", and the consumer's position stays on that record, so the next `poll()` throws again. An application that only logs and loops spins on the record for ever.

The exception says where the record is: `topicPartition()` and `offset()`, added by KIP-334 so that, in KIP-1036's words, a consumer can "skip a poison pill". KIP-1036 then added the record itself, because offsets alone still prevented "easy implementation of dead letter queue or simply logging the faulty data": `origin()` (KEY or VALUE, which one failed), `keyBuffer()`, `valueBuffer()`, `headers()`, `timestamp()` and `timestampType()`. The KIP's example catches it, writes the record to a dead-letter topic, and seeks one past:

```java
try {
    for (ConsumerRecord<String, Integer> record : consumer.poll(Duration.ofMillis(100))) {
        handle(record);
    }
    consumer.commitSync();
} catch (RecordDeserializationException e) {
    deadLetters.send(new ProducerRecord<>("counts.dlt", null,
        bytes(e.keyBuffer()), bytes(e.valueBuffer()),
        dltHeaders(e.topicPartition(), e.offset(), e.origin(), e)));
    consumer.seek(e.topicPartition(), e.offset() + 1);
}
```

- **`deadLetters`** is a producer with byte-array serializers: the bytes go to the dead-letter topic exactly as they arrived, since they are precisely what cannot be deserialized.
- **`dltHeaders(...)`** builds the headers of the previous lesson: original topic, partition, offset, and which part failed and why.
- **`seek(..., offset + 1)`** moves past the record; the next commit includes the skip.

Kafka Streams has the same choice as a setting, `deserialization.exception.handler`, which either fails the application (`LogAndFailExceptionHandler`, the default) or logs and continues (`LogAndContinueExceptionHandler`), and with `errors.dead.letter.queue.topic.name` set (KIP-1034) the default handler also writes the failed record to that dead-letter topic ([[kafka-streams-basics]]). And the best defence is upstream: a schema registry that refuses incompatible writes keeps most deserialization poison out of the topic in the first place ([[serialization-and-schemas]]).

## Finding, saving and skipping a bad record

A stuck consumer group has a signature: its committed offset on one partition does not move across restarts, and that partition's lag grows. The committed offset is the bad record's offset, because the consumer could not get past it. Make one: a group `summer` whose consumer, say, crashed on the bad record, and is stopped:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group summer --topic counts:0 --to-offset 2 --execute > /dev/null

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group summer 2>/dev/null | awk '$1=="summer" {print $3, $4, $5, $6}'
0 2 4 2
```

Committed 2, end 4. Read exactly the record at 2, with every field kcat can show:

```console runnable
$ kcat -b localhost:9092 -C -t counts -p 0 -o 2 -c 1 -e -q -f 'offset %o  timestamp %T  key-length %K  value-length %S  headers [%h]\n'
%4|1794682133.113|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
offset 2  timestamp 1794682103869  key-length -1  value-length 3  headers []

$ kcat -b localhost:9092 -C -t counts -p 0 -o 2 -c 1 -e -q -f '%s' | od -An -c -tx1
   b   a   d
  62  61  64

$ kcat -b localhost:9092 -C -t counts -p 0 -o 1 -c 1 -e -q -f '%s' | od -An -c -tx1
  \0  \0  \0   *
  00  00  00  2a
```

- **`-o 2 -c 1 -e`**: one record, at offset 2, and exit.
- **The `CONFWARN` line**: librdkafka's warning on stderr, which kcat triggers itself when the format has `%T` or `%h` (the idempotent consumers lesson has the details). It changes nothing in what is read.
- **`%T`**: the record's timestamp, in milliseconds since the epoch.
- **`%K` and `%S`**: the key's and value's lengths in bytes, -1 for null. The key is null, as it is for every record kcat writes without `-k` or `-K`. A value length of 3 where every good record has 4 is the diagnosis already.
- **`headers [%h]`**: `%h` prints nothing for a record without headers, so the brackets are empty.
- **`-f '%s'`** with no newline, piped into **`od -An -c -tx1`**: dump the value's bytes, each as a character (`-c`) and as hex (`-tx1`), with no address column (`-An`). The bad value is the text `bad`; a good one, offset 1, is `00 00 00 2a`, 42. On the character line `od` shows a zero byte as `\0`, and 0x2a as `*`, its ASCII character.

Save it before skipping. Copy it to a dead-letter topic with the bytes untouched and the headers that say where it came from:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic counts.dlt --partitions 1
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic counts.dlt.

$ kcat -b localhost:9092 -C -t counts -p 0 -o 2 -c 1 -e -q -f '%s\n' | kcat -b localhost:9092 -P -t counts.dlt -p 0 -H orig-topic=counts -H orig-partition=0 -H orig-offset=2 -H 'error=SerializationException: value is 3 bytes, not 4'

$ kcat -b localhost:9092 -C -t counts.dlt -o beginning -e -q -f '%o %s | %h\n'
%4|1794682134.676|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
0 bad | orig-topic=counts,orig-partition=0,orig-offset=2,error=SerializationException: value is 3 bytes, not 4
```

The `WARNING` is the one `kafka-topics.sh` prints for every topic name with a period: metric names turn `.` into `_`, so `counts.dlt` and `counts_dlt` would collide ([[topic-design]]). The record's value has no newline in it, so printing it with `\n` and reading it back as one line keeps it byte for byte. A value that contains newlines or arbitrary binary is safer copied by a program, or with kcat's `-D` delimiter options; the lab's poison is plain text on purpose.

Then move the group past it. Plan first, as always with `--reset-offsets`:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group summer --topic counts:0 --shift-by 1 --dry-run

GROUP           TOPIC           PARTITION  NEW-OFFSET
summer          counts          0          3

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group summer --topic counts:0 --shift-by 1 --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
summer          counts          0          3
```

- **`--shift-by 1`**: the committed offset plus one, the record after the poison. `--to-offset 3` does the same when you know the number.
- **`--topic counts:0`**: only partition 0. Shifting a whole topic would also skip a good record on every other partition.
- The group must have **no members**: the tool refuses a `Stable` group, as [[consumer-groups]] showed. Stop every instance first, which a crash-looping consumer usually makes easy.

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic counts --group summer --value-deserializer org.apache.kafka.common.serialization.IntegerDeserializer --timeout-ms 10000 2>/dev/null
9
```

The group carries on from `9`, and the poison is in `counts.dlt` with its origin, ready for whoever fixes the producer.

### When the process dies before it can catch anything

A record that crashes the process leaves no exception to catch, so the consumer cannot dead-letter it itself. Two defences: keep the work that could crash (parsing untrusted input, native libraries) small and bounded, with limits on sizes; and have the consumer write the offset it is about to process to local storage first. On startup, if that offset equals the committed one, the last run died on it; after a set number of such starts, dead-letter it and move on without processing. Kafka consumer groups keep no delivery count you could use instead. Share groups do, which is one of the reasons they exist ([[share-groups]]).

```mistakes
- **Catching the deserialization error and looping.** The position does not move; every poll() throws again. Seek past it, after saving it.
- **Skipping without saving.** A skipped record is gone from the group's view; copy it to a dead-letter topic first.
- **Trusting a tool's exit to mean "nothing was committed".** The console consumer in a group commits past the record it failed on.
- **Shifting the whole topic.** --shift-by 1 on --topic t moves every partition; name the partition, t:N.
- **Resetting while instances run.** The tool refuses; stop them, check the group is Empty, then reset.
- **Fixing the consumer but not the producer.** The next poison message is already on its way; fix the source, and use a schema registry.
```

## How others do it

Kafka consumer groups leave poison messages to the consumer: the broker does not count deliveries, so it cannot tell a slow record from a hopeless one. Most per-message systems count deliveries on the broker, stop at a limit, and move the message to a dead-letter queue themselves. Kafka's own share groups now do the same.

| System | Who counts deliveries | At the limit | Dead-letter destination |
| --- | --- | --- | --- |
| **Kafka consumer groups** | nobody; the application | the application blocks, skips, or copies to a dead-letter topic | none built in; Connect sinks have `errors.deadletterqueue.*`, Kafka Streams `errors.dead.letter.queue.topic.name` |
| **Kafka share groups** (4.4) | the broker, a delivery count per record | archived, and written to the group's DLQ topic | `errors.deadletterqueue.topic.name` on the group, with `share.version=2` |
| **Redpanda** | as Kafka consumer groups | as Kafka consumer groups | as Kafka: build it with the same clients and tools |
| **RabbitMQ quorum queues** | the broker, `x-delivery-count` | dropped, or dead-lettered if a DLX is set; limit 20 by default since 4.0 | a dead letter exchange; `x-death` headers record why |
| **NATS JetStream** | the server, per consumer | removed from the pending list after `MaxDeliver` (unlimited by default); an advisory is published | none built in: "JetStream has no built-in dead-letter queue" |
| **Pulsar** | the client and broker, per subscription | after `maxRedeliverCount`, to the dead letter topic | `<topic>-<subscription>-DLQ`, with a `-RETRY` topic for delayed retries |
| **Redis Streams** | the server: the delivery counter in the pending entries list | nothing automatic; the application moves it | a stream the application chooses (the Redis course builds one) |
| **Amazon SQS** | the service: the receive count | after `maxReceiveCount`, to the DLQ | a DLQ queue set in the redrive policy; redrive moves messages back |
| **Google Pub/Sub** | the service: delivery attempts | after the maximum (5 to 100, default 5), to the dead-letter topic | a dead-letter topic on the subscription |
| **Azure Service Bus** | the service: the delivery count | after `MaxDeliveryCount` (10 by default), to the DLQ | a `$deadletterqueue` subqueue of every queue and subscription |
| **Kinesis with Lambda** | Lambda, per batch | by default retries until the record expires, blocking the shard | an on-failure destination (SQS, SNS, S3, Kafka) |

What the rows say:

- **RabbitMQ** dead-letters a message when it is "negatively acknowledged" with `requeue` false, expires, overflows a length limit, or "is returned more times to a quorum queue than the delivery-limit" ([DLX](https://www.rabbitmq.com/docs/dlx)). "Starting with RabbitMQ 4.0, the delivery limit for quorum queues defaults to 20", and a message past it is "dropped (removed) or dead-lettered (if a DLX is configured)" ([quorum queues](https://www.rabbitmq.com/docs/quorum-queues)). The dead-lettered copy carries an `x-death` header with `queue`, `reason` (`rejected`, `expired`, `maxlen`, `delivery_limit`), `count`, `time`, `exchange` and `routing-keys`: RabbitMQ's version of this module's headers, written by the broker. By default dead-lettering is at-most-once ("re-published without publisher confirms"); "Quorum queues support at-least-once dead-lettering". The sandbox's RabbitMQ is 4.0.5, which has the default limit ([[rabbitmq-compared]]).
- **NATS JetStream** gives the consumer four answers per message: ack, nak ("redeliver this message", optionally after a delay), in-progress ("resets the AckWait timer"), and term ("stop trying": "the server never delivers it again"). `AckWait` defaults to 30 seconds and `MaxDeliver` to `-1`, no limit; a `BackOff` list sets the delay before each redelivery that a timeout triggers. At `MaxDeliver` the message leaves the pending list and the server publishes an advisory on `$JS.EVENT.ADVISORY.CONSUMER.MAX_DELIVERIES.<stream>.<consumer>`; a term publishes one on `...MSG_TERMINATED...`. "JetStream has no built-in dead-letter queue": you build one by subscribing to those advisories ([acknowledgment](https://docs.nats.io/learn/jetstream/acknowledgment), [[nats-jetstream-compared]]).
- **Redpanda** speaks the Kafka protocol, so its consumer groups behave like Kafka's here and everything in this module, `kafka-consumer-groups.sh` included, works against it. Its Kafka compatibility page lists the clients Redpanda validates and the features that differ, and it names no broker-side dead-letter queue and no share groups ([compatibility](https://docs.redpanda.com/current/develop/kafka-clients/)); [[redpanda-compared]] checks what it supports.
- **Pulsar** builds both tiers into its client ([concepts](https://pulsar.apache.org/docs/next/concepts-messaging/)). A negative acknowledgement asks for redelivery; with `enableRetry` true, `reconsumeLater(msg, 3, TimeUnit.SECONDS)` sends a message to a retry letter topic named `<topicname>-<subscriptionname>-RETRY`, and after `maxRedeliverCount` it goes to `<topicname>-<subscriptionname>-DLQ`. The copies carry `REAL_TOPIC`, `ORIGIN_MESSAGE_ID` and `RECONSUMETIMES` properties. Two caveats from its docs: the redelivery count kept for nacks "resets to zero whenever the broker closes the subscription dispatcher", and the dead letter topic works only with Shared and Key_Shared subscriptions.
- **Redis Streams** count but do not act. `XPENDING` shows each pending entry's "number of times this message was delivered", which grows when another consumer claims it with `XCLAIM` or it is read again from the history ([XPENDING](https://redis.io/docs/latest/commands/xpending/)). A worker that sees a count above its limit moves the entry to a dead-letter stream and acknowledges it; the Redis course builds exactly that.
- **Amazon SQS** moves a message to a DLQ when it has been received `maxReceiveCount` times without being deleted; the redrive policy names the DLQ and the redrive allow policy says which queues may use it, and "dead-letter queue redrive" moves messages back to the source ([DLQs](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-dead-letter-queues.html)). AWS warns against a DLQ on a FIFO queue when the order of operations matters, the same trade-off as retry topics. For standard queues the DLQ keeps the original enqueue time, so its retention should be longer than the source's.
- **Google Pub/Sub** forwards a message it cannot get acknowledged to a dead-letter topic after the subscription's maximum delivery attempts: "Default value = 5", "Minimum value = 5", "Maximum value = 100". The forwarded copy carries attributes such as `CloudPubSubDeadLetterSourceDeliveryCount` and `CloudPubSubDeadLetterSourceSubscription` ([failures](https://docs.cloud.google.com/pubsub/docs/handling-failures)). Between attempts, "By default, subscriptions use immediate redelivery"; an exponential backoff policy waits between 10 and 600 seconds by default ([retry policy](https://docs.cloud.google.com/pubsub/docs/subscription-retry-policy)).
- **Azure Service Bus** gives every queue and subscription a dead-letter subqueue that "doesn't need to be explicitly created", at `<queue path>/$deadletterqueue`. A message whose delivery count passes the limit, "The default value is 10", moves there with the reason `MaxDeliveryCountExceeded`; "This behavior can't be disabled". An application can dead-letter a message itself with its own reason and description, and nothing cleans the DLQ up: messages stay "until you explicitly retrieve them" ([DLQs](https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-dead-letter-queues)).
- **Kinesis with Lambda** shows the log-based problem in managed form. When a function fails on a batch, Lambda retries "until the records expire, exceed the maximum age ... or reach the configured retry quota", and AWS spells out the consequence: "With the default settings, this means that a bad record can block processing on the affected shard for up to one week." The fixes are settings: `MaximumRetryAttempts`, `MaximumRecordAgeInSeconds`, `BisectBatchOnFunctionError` (split the batch to isolate the bad record) and an on-failure destination, which for SQS and SNS receives only the batch's shard and sequence numbers, not the records ([Lambda and Kinesis](https://docs.aws.amazon.com/lambda/latest/dg/kinesis-on-failure-destination.html)). That last detail is a log's: the records are still in the stream, until retention removes them.

The pattern: the log-based systems, Kafka consumer groups, Redpanda and Kinesis, keep a position rather than per-message state, so a poison message stops a partition until the consumer moves past it, and the dead-letter topic is something you build. Redis Streams sit between the two: a group keeps a position and a pending entry with a delivery count for each message it handed out, so new entries keep flowing, but moving a hopeless one aside is still the application's job. The queue-based systems count deliveries per message and dead-letter by configuration, at the cost of order. Kafka 4.4's share-group DLQs put the second model on Kafka for workloads that want it.

When you would pick each, for this problem:

- **Kafka consumer groups** when order per key and replay matter more than built-in dead-lettering, and you will build or use a retry and DLT layer (Spring's, Connect's, or this module's).
- **Kafka share groups** when you want per-record delivery counts and a broker-side DLQ on Kafka itself, on 4.4.
- **RabbitMQ quorum queues** for work queues where a delivery limit and a dead letter exchange, routed like any other message, cover it.
- **NATS JetStream** when nak with delay, term and a backoff list per consumer are enough, and a dead-letter flow built from advisories is acceptable.
- **Pulsar** when you want retry and dead letter topics built into the client, on Shared subscriptions.
- **SQS, Pub/Sub or Service Bus** when a managed queue with a max delivery count and a DLQ, plus a redrive tool, is the whole requirement.
- **Kinesis with Lambda** on AWS, always with `MaximumRetryAttempts`, a maximum record age and bisecting set, or one bad record holds a shard for a week.

## Practice

```quiz
id: pm-why-block
question: Why does a poison message stop a Kafka consumer group's partition, when a per-message queue can hand out the next message?
options:
  - Kafka locks the partition when a consumer fails
  - text: The group's progress is one offset per partition, and it cannot move past a record the consumer has not finished without someone moving it on purpose
    correct: true
  - The broker redelivers the record until it succeeds
  - Kafka deletes the records after the poison message
explain: A queue tracks each message, so one can be parked while others go on; a log position cannot skip.
```

```quiz
id: pm-java
question: A Java consumer's poll() throws RecordDeserializationException. The handler logs it and calls poll() again. What happens?
options:
  - The next poll() returns the following records
  - text: poll() throws again for the same record, for ever, because the position has not moved
    correct: true
  - The consumer leaves the group
  - The broker deletes the record
explain: Use topicPartition() and offset() from the exception, save the record, and seek(partition, offset + 1).
```

```quiz
id: pm-1036
question: What did KIP-1036 add to RecordDeserializationException that KIP-334's offsets alone did not give?
options:
  - An automatic dead-letter topic
  - text: The record itself (keyBuffer, valueBuffer, headers, timestamp) and whether the key or the value failed
    correct: true
  - A retry count
  - The producer's client id
explain: With the bytes, a consumer can write the bad record to a dead-letter topic before skipping it.
```

```quiz
id: pm-shift
question: The group billing is stuck on partition 2 of invoices at offset 812. After saving the record, which command moves it past only that record?
options:
  - kafka-consumer-groups.sh --reset-offsets --group billing --topic invoices --shift-by 1 --execute
  - text: kafka-consumer-groups.sh --reset-offsets --group billing --topic invoices:2 --to-offset 813 --execute
    correct: true
  - kafka-consumer-groups.sh --delete-offsets --group billing --topic invoices
  - kafka-consumer-groups.sh --reset-offsets --group billing --topic invoices:2 --to-latest --execute
explain: Without :2 every partition moves by one; --to-latest skips everything not yet read.
```

```quiz
id: pm-console-group
question: The console consumer, in a group and without --skip-message-on-error, fails on a record it cannot deserialize. What did the lab show about the group's commit?
options:
  - It stays on the bad record
  - text: It is past the bad record, so the next run of the group never sees it
    correct: true
  - Nothing is committed for the run
  - The group is deleted
explain: On close it seeks back to the first fetched record it had not reached, which is the one after the bad record, and commits that.
```

```quiz
id: pm-others-count
question: Which of these counts deliveries per message and moves a message to a dead-letter destination by configuration, without application code?
options:
  - A Kafka consumer group
  - Redis Streams
  - text: An Azure Service Bus queue, after MaxDeliveryCount (10 by default)
    correct: true
  - NATS JetStream
explain: Redis Streams count but leave the move to the application; JetStream publishes an advisory and has no built-in DLQ.
```

```quiz
id: pm-others-kinesis
question: A Lambda function consuming a Kinesis stream fails on one record, with the default event source mapping settings. What does AWS say can happen?
options:
  - The record goes to a DLQ after three attempts
  - text: The bad record can block processing on its shard for up to one week
    correct: true
  - Lambda skips it immediately
  - The stream deletes the record
explain: Set MaximumRetryAttempts, MaximumRecordAgeInSeconds and BisectBatchOnFunctionError, and an on-failure destination.
```

```command
id: pm-shift-cmd
question: The group ledger has no members and is stuck at the poison record on partition 0 of payments. Move it one record forward on that partition only, applying the change.
accept:
  - kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group ledger --topic payments:0 --shift-by 1 --execute
pattern: '^kafka-consumer-groups\.sh (?=.*--bootstrap-server localhost:9092)(?=.*--reset-offsets)(?=.*--group ledger)(?=.*--topic payments:0)(?=.*--shift-by 1)(?=.*--execute)(?:(?:--bootstrap-server localhost:9092|--reset-offsets|--group ledger|--topic payments:0|--shift-by 1|--execute) ?){6}$'
placeholder: kafka-consumer-groups.sh …
```

```task
id: pm-skip
title: Save the poison message, then skip it
goal: |
  The group `stock-svc` is stuck: its consumer fails on the same record of `stock` (one partition) after every restart, and it is stopped now. Find the record at the group's committed offset and write it to `~/lab/patterns/poison.txt` as one line, `OFFSET KEY VALUE`. Copy it, with its key and value, to `stock.dlt`, with the headers `orig-topic=stock`, `orig-partition=0` and `orig-offset=OFFSET`. Then move `stock-svc` one record forward, so it continues with the record after.
setup: |
  @include shared/reset.sh
  clean_lab poison.txt
  drop_group stock-svc
  fresh_topic stock 1
  fresh_topic stock.dlt 1
  printf 'k1:s1\nk2:s2\nk3:BAD-s3\nk4:s4\nk5:s5\n' | kcat -b localhost:9092 -P -t stock -p 0 -K:
  set_offset stock-svc stock:0 2
hints:
  - "`kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group stock-svc` shows the committed offset in CURRENT-OFFSET."
  - "`kcat -b localhost:9092 -C -t stock -p 0 -o OFFSET -c 1 -e -q -f '%o %k %s\\n'` prints the line for poison.txt; with `-f '%s\\n'` and a second kcat with `-P -t stock.dlt -k KEY -H ...` it copies the record."
  - "`--reset-offsets --group stock-svc --topic stock:0 --shift-by 1 --execute` moves the group."
checks:
  - name: poison.txt names the record
    run: cat /home/learner/lab/patterns/poison.txt
    expect: "2 k3 BAD-s3"
  - name: stock.dlt holds the record with its origin
    run: |
      kcat -b localhost:9092 -C -t stock.dlt -o beginning -e -q -f '%k %s %h\n' 2>/dev/null | while read -r k v h; do echo "$k $v $(printf '%s\n' "$h" | tr ',' '\n' | grep -E '^(orig-topic|orig-partition|orig-offset)=' | sort | tr '\n' ' ')"; done
    expect: "k3 BAD-s3 orig-offset=2 orig-partition=0 orig-topic=stock"
  - name: stock-svc continues at offset 3
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group stock-svc 2>/dev/null | awk '$1=="stock-svc" {print $4, $6}'
    expect: "3 2"
    within: 30
solution: |
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group stock-svc
  kcat -b localhost:9092 -C -t stock -p 0 -o 2 -c 1 -e -q -f '%o %k %s\n' > ~/lab/patterns/poison.txt
  kcat -b localhost:9092 -C -t stock -p 0 -o 2 -c 1 -e -q -f '%s\n' | kcat -b localhost:9092 -P -t stock.dlt -p 0 -k k3 -H orig-topic=stock -H orig-partition=0 -H orig-offset=2
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group stock-svc --topic stock:0 --shift-by 1 --execute
```

```task
id: pm-deser
title: Read integers past a bad record
goal: |
  The topic `readings` (one partition) holds four-byte integers, and one record that is not. Read the whole topic with the console consumer, deserializing values with `org.apache.kafka.common.serialization.IntegerDeserializer`, so that it carries on past the bad record instead of stopping. Write the numbers it prints, one per line, to `~/lab/patterns/readings.txt`, and make sure the consumer stops by itself.
setup: |
  @include shared/reset.sh
  clean_lab readings.txt
  fresh_topic readings 1
  printf '\000\000\000\007\n\000\000\000\052\nbad\n\000\000\000\011\n' | kcat -b localhost:9092 -P -t readings -p 0
hints:
  - "`--value-deserializer org.apache.kafka.common.serialization.IntegerDeserializer --skip-message-on-error`"
  - "Add `--from-beginning --timeout-ms 10000`, and send stderr to `/dev/null` so only the numbers reach the file."
checks:
  - name: readings.txt holds 7, 42 and 9
    run: tr '\n' ' ' < /home/learner/lab/patterns/readings.txt
    expect: "7 42 9"
solution: |
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic readings --from-beginning --value-deserializer org.apache.kafka.common.serialization.IntegerDeserializer --skip-message-on-error --timeout-ms 10000 2>/dev/null > ~/lab/patterns/readings.txt
```
