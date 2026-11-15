---
id: serializers-and-record-shape
title: Serializers and the shape of a record
summary: "Kafka stores bytes. The producer's key and value serializers turn objects into bytes, and the consumer must use matching deserializers. A record is a key, a value, headers and a timestamp, and its size is limited three times: by the producer's max.request.size, and by the broker's message.max.bytes or the topic's max.message.bytes."
minutes: 40
objectives:
  - Explain `key.serializer` and `value.serializer`, and list the serializers Kafka ships
  - Write a binary key and read it back with a matching and a mismatched deserializer
  - Name the parts of a record and where each is set, including the timestamp and `message.timestamp.type`
  - Explain `max.request.size`, `message.max.bytes` and `max.message.bytes`, and which side refuses an oversized record
  - Raise the limits on both sides to send a large record
sources:
  - title: "Producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Consumer configs (max.partition.fetch.bytes)"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "Introduction (events)"
    url: https://kafka.apache.org/44/getting-started/introduction/
  - title: "Serializer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/common/serialization/Serializer.java
  - title: "StringSerializer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/common/serialization/StringSerializer.java
  - title: "Errors.java (broker error codes, 4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/common/protocol/Errors.java
  - title: "Implementation: messages"
    url: https://kafka.apache.org/44/implementation/messages/
---

## Bytes, and a contract

A broker never looks inside a key or a value. It stores bytes and hands them back. Turning an application's objects into those bytes is the producer's job, and turning them back is the consumer's. The two must agree, and nothing in Kafka checks that they do.

In the Java client the producer is given two classes:

- **`key.serializer`**: a class implementing `org.apache.kafka.common.serialization.Serializer`, for keys.
- **`value.serializer`**: the same, for values.

Both are required; there is no default ([producer configs](https://kafka.apache.org/44/configuration/producer-configs/)). The interface is small ([Serializer.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/common/serialization/Serializer.java)):

```java
public interface Serializer<T> extends Closeable {
    default void configure(Map<String, ?> configs, boolean isKey) { }
    byte[] serialize(String topic, T data);
    default byte[] serialize(String topic, Headers headers, T data) {
        return serialize(topic, data);
    }
    default void close() { }
}
```

`serialize` gets the topic and the object and returns the bytes; the second form also sees the record's headers, so a serializer can write, say, a schema id into a header. `configure` receives the producer's settings and is told whether this instance is for keys or values.

## The serializers Kafka ships

The package `org.apache.kafka.common.serialization` has a serializer and a deserializer for each of these:

| Class prefix | Bytes written |
| --- | --- |
| `String` | the string in UTF-8; `key.serializer.encoding`, `value.serializer.encoding` or `serializer.encoding` choose another charset |
| `Integer`, `Long`, `Short` | 4, 8 or 2 bytes, big-endian |
| `Float`, `Double` | 4 or 8 bytes, IEEE 754, big-endian |
| `Boolean` | 1 byte |
| `UUID` | the UUID's string form in UTF-8 |
| `ByteArray`, `ByteBuffer`, `Bytes` | the bytes as given |
| `Void` | only null |
| `List` | a list of values with an inner serializer |

The console tools and the perf test use `ByteArraySerializer`: they produce the bytes of the text you type. Real applications use `StringSerializer` for simple keys and a schema-aware serializer for values, Avro, Protobuf or JSON Schema with a registry, which [[serialization-and-schemas]] covers. A null key or value is not serialized at all; it stays null.

## A binary key

An `IntegerSerializer` writes the number 42 as four bytes: `00 00 00 2A`. The console producer can write those bytes too, because it sends the bytes of each line, and `printf` can print any byte with an octal escape: `\000` is a zero byte, and `*` is 0x2A.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic ints --partitions 1
Created topic ints.

$ printf '\000\000\000*:answer\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ints --reader-property parse.key=true --reader-property key.separator=:

$ kcat -b localhost:9092 -C -t ints -o beginning -e -q -f 'key %K bytes, value %S bytes\n'
key 4 bytes, value 6 bytes
```

kcat's `%K` and `%S` print the key's and the value's length. The zero bytes survived: the console producer's line reader splits on newlines and on the separator only, and passes every other byte through. The key is the four bytes of the integer 42 and the value the six bytes of `answer`. Read it with the console consumer and the matching deserializer:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ints --from-beginning --max-messages 1 --timeout-ms 10000 --key-deserializer org.apache.kafka.common.serialization.IntegerDeserializer --formatter-property print.key=true
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
42	answer
Processed a total of 1 messages
```

The first line is a notice the console consumer prints every time, not an error: Kafka 4 has a new consumer group protocol (KIP-848), and the console consumer still uses the classic one unless `group.protocol=consumer` is set. [[rebalancing]] covers the difference; until then, ignore the line. `--max-messages 1` stops after one record, `--timeout-ms 10000` is the hard stop if none comes, and `Processed a total of 1 messages` is the consumer's closing count.

`--key-deserializer` names the class that turns the key's bytes back into an object, which the formatter prints with `toString()`. `--formatter-property print.key=true` prints the key at all, and the tab between key and value is the formatter's default `key.separator`.

With the wrong deserializer the bytes do not fit:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ints --from-beginning --max-messages 1 --timeout-ms 10000 --key-deserializer org.apache.kafka.common.serialization.LongDeserializer --formatter-property print.key=true 2>&1 | grep -m1 -o 'SerializationException.*'
SerializationException: Size of data received by LongDeserializer is not 8
```

`LongDeserializer` wants eight bytes and got four. The consumer does not skip the record: it stops at the first one it cannot deserialize and prints a stack trace, and `2>&1 | grep -m1 -o` keeps just the root cause from it. A deserializer that does not fail can be worse: a `StringDeserializer` on those four bytes prints three invisible zero bytes and a `*`, with no error. That is the contract problem: if a producer changes its serializer, every consumer reads garbage or fails, which is why teams put a schema registry between them.

## The parts of a record

"Conceptually, an event has a key, value, timestamp, and optional metadata headers" ([introduction](https://kafka.apache.org/44/getting-started/introduction/)). In the Java client a `ProducerRecord` carries:

| Part | Set by | Notes |
| --- | --- | --- |
| `topic` | the application | required |
| `partition` | the application, optional | otherwise the partitioner |
| `key` | the application, optional | serialized by `key.serializer`; decides the partition |
| `value` | the application | serialized by `value.serializer`; may be null, a tombstone on compacted topics |
| `headers` | the application, optional | name-value pairs; the name a string, the value bytes; not serialized by the serializers |
| `timestamp` | the application, optional | otherwise the producer's clock at `send()` |

The broker adds the **offset**, and, for some topics, replaces the timestamp.

## Timestamps

The topic's `message.timestamp.type` decides which time a record keeps ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)):

- **`CreateTime`**, the default: the producer's timestamp is kept.
- **`LogAppendTime`**: the broker overwrites it with its own clock when it appends the batch.

Under `CreateTime` the broker still checks the producer's clock. `message.timestamp.after.max.ms` (default 3600000, one hour) is how far in the future a timestamp may be, and `message.timestamp.before.max.ms` (default 9223372036854775807, no limit) how far in the past; a record outside is rejected. A producer with a clock an hour fast has its records refused.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic appended --partitions 1 --config message.timestamp.type=LogAppendTime
Created topic appended.

$ printf 'hello\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic appended

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic appended --from-beginning --max-messages 1 --timeout-ms 10000 --formatter-property print.timestamp=true 2>/dev/null
LogAppendTime:1794669733348	hello
```

`2>/dev/null` hides the notice and the closing count, which the console consumer writes to standard error. `print.timestamp=true` prints the timestamp type and the value in Unix milliseconds. On the topics before, the same line reads `CreateTime:...`. Timestamps matter for retention by time, for finding offsets by time ([[first-steps]]), and for windows in Kafka Streams.

## How big a record can be

Three limits stand between a producer and the log:

| Setting | Where | Default | Limits |
| --- | --- | --- | --- |
| `max.request.size` | producer | 1048576 | a produce request, and so "effectively a cap on the maximum uncompressed record batch size" |
| `message.max.bytes` | broker | 1048588 | "The largest record batch size allowed by Kafka (after compression if compression is enabled)" |
| `max.message.bytes` | topic | the broker's `message.max.bytes` | the same, for one topic |

The producer checks a record against `max.request.size` before it queues it, as the second lesson's `buffer.memory` check did. The broker checks each batch, after compression, against the topic's limit. 1048588 is 1 MiB plus 12 bytes, room for a batch's offset and length fields around a 1 MiB batch.

Send a 2 MB record and the producer refuses it first:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic big --partitions 1
Created topic big.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic big --num-records 1 --record-size 2000000 --throughput -1 2>&1 | grep -E 'Exception|records sent'
org.apache.kafka.common.errors.RecordTooLargeException: The message is 2000088 bytes when serialized which is larger than 1048576, which is the value of the max.request.size configuration.
0 records sent, 0.000000 records/sec (0.00 MB/sec), NaN ms avg latency, 0.00 ms max latency, 0 ms 50th, 0 ms 95th, 0 ms 99th, 0 ms 99.9th.
```

`2000088 bytes` is the producer's upper-bound estimate again: the 2000000-byte value plus the most the record's fields and the 61-byte batch header can take. No request was sent; the summary counts 0 records.

Raise the producer's limit, and the broker refuses it instead:

```console runnable
$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic big --num-records 1 --record-size 2000000 --throughput -1 --command-property max.request.size=3000000 2>&1 | grep -E 'Exception|records sent'
org.apache.kafka.common.errors.RecordTooLargeException: The request included a message larger than the max message size the server will accept.
0 records sent, 0.000000 records/sec (0.00 MB/sec), NaN ms avg latency, 0.00 ms max latency, 0 ms 50th, 0 ms 95th, 0 ms 99th, 0 ms 99.9th.
```

This time the record left the producer, and the reply came back refused. That message is the broker's error `MESSAGE_TOO_LARGE`, code 10 ([Errors.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/common/protocol/Errors.java)). It is not retriable: the producer reports it at once. When a batch of several records is refused this way, the producer splits it and tries again, which the metric `batch-split-rate` counts; a single record cannot be split.

Raise the topic's limit as well, and the record goes through:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name big --alter --add-config max.message.bytes=3000000
Completed updating config for topic big.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic big --num-records 1 --record-size 2000000 --throughput -1 --command-property max.request.size=3000000 | tail -1
1 records sent, 1.694915 records/sec (3.23 MB/sec), 537.00 ms avg latency, 537.00 ms max latency, 537 ms 50th, 537 ms 95th, 537 ms 99th, 537 ms 99.9th.

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic big
big:0:1
```

Consumers can read it with their default settings: "If the first record batch in the first non-empty partition of the fetch is larger than this limit, the batch will still be returned to ensure that the consumer can make progress" ([consumer configs](https://kafka.apache.org/44/configuration/consumer-configs/), `max.partition.fetch.bytes`). Still, large records strain every part of the system, memory on the producer, the broker and every consumer, and replication. The usual advice is to keep records small and put large blobs in object storage, sending a reference through Kafka.

```mistakes
- **Changing a serializer without telling consumers.** They read garbage or fail; Kafka does not check.
- **Using `StringDeserializer` to "look at" binary data.** It prints nonsense without an error.
- **Raising `max.request.size` alone.** The broker's `message.max.bytes`, or the topic's `max.message.bytes`, refuses the record next.
- **Forgetting the limit is after compression on the broker.** A batch that compresses well can pass the broker while its uncompressed size is over `max.request.size` on the producer.
- **A producer clock far ahead.** Records over `message.timestamp.after.max.ms` in the future are rejected under `CreateTime`.
```

## Practice

```quiz
id: sr-default
question: What is the default key.serializer of the Java producer?
options:
  - StringSerializer
  - ByteArraySerializer
  - text: There is none; it must be set
    correct: true
  - The one the topic declares
explain: Both serializers are required. The console tools set ByteArraySerializer themselves.
```

```quiz
id: sr-int
question: How does IntegerSerializer write 42?
options:
  - The two characters "4" and "2"
  - text: Four bytes, big-endian, 00 00 00 2A
    correct: true
  - One byte
  - Eight bytes
explain: StringSerializer would write the characters.
```

```quiz
id: sr-limits
question: A producer has max.request.size=3000000 and sends a 2 MB uncompressed record to a topic with the default limits. Who refuses it?
options:
  - The producer, before queueing it
  - text: The broker, with MESSAGE_TOO_LARGE
    correct: true
  - Nobody; it is split
  - The consumer
explain: The topic's max.message.bytes defaults to the broker's message.max.bytes, 1048588.
```

```quiz
id: sr-logappend
question: A topic has message.timestamp.type=LogAppendTime. What timestamp do its records have?
options:
  - The producer's create time
  - text: The broker's clock when it appended the batch
    correct: true
  - The consumer's read time
  - None
explain: CreateTime, the default, keeps the producer's.
```

```task
id: sr-blob
title: Let a large record through
goal: |
  Send one record of 1500000 bytes to the topic `blobs` with `kafka-producer-perf-test.sh`. Raise the limits it hits, the topic's and the producer's, to 2000000.
setup: |
  @include shared/fresh-topic.sh
  fresh_topic blobs --partitions 1
hints:
  - "The topic: `kafka-configs.sh ... --entity-type topics --entity-name blobs --alter --add-config max.message.bytes=2000000`"
  - "The producer: `--command-property max.request.size=2000000`"
checks:
  - name: the topic's max.message.bytes is 2000000
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name blobs --describe 2>/dev/null | grep -c '^ *max.message.bytes=2000000 '
    expect: "1"
  - name: blobs holds one record
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic blobs
    expect: "blobs:0:1"
    within: 20
  - name: the record is 1500000 bytes
    run: kcat -b localhost:9092 -C -t blobs -o beginning -e -q -X fetch.message.max.bytes=4000000 -f '%S\n'
    expect: "1500000"
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name blobs --alter --add-config max.message.bytes=2000000
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic blobs --num-records 1 --record-size 1500000 --throughput -1 --command-property max.request.size=2000000
```

```task
id: sr-int-key
title: An integer key
goal: |
  Write one record to the topic `scores` whose key is the integer 7 as `IntegerSerializer` would write it (four bytes, big-endian), and whose value is the text `seven`.
setup: |
  @include shared/fresh-topic.sh
  fresh_topic scores --partitions 1
hints:
  - "7 is the bytes `\\000\\000\\000\\007` in `printf` octal escapes."
  - "Then split key and value with `--reader-property parse.key=true --reader-property key.separator=:`."
checks:
  - name: the key is 4 bytes
    run: kcat -b localhost:9092 -C -t scores -o beginning -e -q -f '%K %s\n'
    expect: "4 seven"
    within: 20
  - name: IntegerDeserializer reads it as 7
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic scores --from-beginning --max-messages 1 --timeout-ms 8000 --key-deserializer org.apache.kafka.common.serialization.IntegerDeserializer --formatter-property print.key=true --formatter-property key.separator=' ' 2>/dev/null
    expect: "7 seven"
solution: |
  printf '\000\000\000\007:seven\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic scores --reader-property parse.key=true --reader-property key.separator=:
```
