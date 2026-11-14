---
id: the-producer-in-code
title: The producer in code
summary: "Every setting this module used is a line in a program's producer config. Read a Java producer line by line: Properties, KafkaProducer, ProducerRecord, send with a callback, flush and close. Run the same configuration from a file with --command-config, then see how RabbitMQ, NATS JetStream, Redpanda, Pulsar, Kinesis and SQS batch and compress."
minutes: 40
objectives:
  - Read a Java producer and say what each line does, in terms of this module's lessons
  - Tell the errors `send()` throws from those that arrive in the callback or the `Future`
  - Know what the `@confluentinc/kafka-javascript` client changes, ahead of [[node-clients]]
  - Run a producer configuration from a properties file with `--command-config`
  - Compare how RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis Streams, Kinesis and SQS batch and compress
sources:
  - title: "KafkaProducer (Javadoc)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/producer/KafkaProducer.html
  - title: "Kafka APIs: the Producer API"
    url: https://kafka.apache.org/44/apis/
  - title: "Producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "KafkaProducer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/producer/KafkaProducer.java
  - title: "librdkafka configuration"
    url: https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md
  - title: "RabbitMQ: publishers"
    url: https://www.rabbitmq.com/docs/publishers
  - title: "RabbitMQ: configuration (max_message_size)"
    url: https://www.rabbitmq.com/docs/configure
  - title: "RabbitMQ stream Java client: sub-entry batching and compression"
    url: https://rabbitmq.github.io/rabbitmq-stream-java-client/stable/htmlsingle/
  - title: "NATS JetStream: advanced publishing"
    url: https://docs.nats.io/learn/jetstream/advanced-publishing
  - title: "NATS JetStream: stream policies (compression)"
    url: https://docs.nats.io/learn/jetstream/policies
  - title: "Pulsar ProducerBuilder (Javadoc)"
    url: https://pulsar.apache.org/api/client/4.0.x/org/apache/pulsar/client/api/ProducerBuilder.html
  - title: "Pulsar messaging concepts"
    url: https://pulsar.apache.org/docs/next/concepts-messaging/
  - title: "Redpanda: configure producers (vendor docs)"
    url: https://docs.redpanda.com/current/develop/produce-data/configure-producers/
  - title: "Kinesis Data Streams: PutRecords"
    url: https://docs.aws.amazon.com/kinesis/latest/APIReference/API_PutRecords.html
  - title: "Amazon SQS: SendMessageBatch"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/APIReference/API_SendMessageBatch.html
  - title: "Redis pipelining"
    url: https://redis.io/docs/latest/develop/using-commands/pipelining/
---

## A Java producer, line by line

Only the Java clients are part of the Kafka project: "However only the Java clients are maintained as part of the main Kafka project, the others are available as independent open source projects" ([APIs](https://kafka.apache.org/44/apis/)). The console producer and the perf test are Java programs built on the same `KafkaProducer` class, so a Java producer is the clearest way to see everything this module did in one place. This course writes its applications in TypeScript ([[node-clients]]), so read this one rather than run it.

```java
import java.nio.charset.StandardCharsets;
import java.util.Properties;
import org.apache.kafka.clients.producer.KafkaProducer;
import org.apache.kafka.clients.producer.Producer;
import org.apache.kafka.clients.producer.ProducerConfig;
import org.apache.kafka.clients.producer.ProducerRecord;
import org.apache.kafka.common.serialization.StringSerializer;

public class OrderProducer {
    public static void main(String[] args) {
        Properties props = new Properties();
        props.put(ProducerConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(ProducerConfig.CLIENT_ID_CONFIG, "orders-app");
        props.put(ProducerConfig.KEY_SERIALIZER_CLASS_CONFIG, StringSerializer.class.getName());
        props.put(ProducerConfig.VALUE_SERIALIZER_CLASS_CONFIG, StringSerializer.class.getName());
        props.put(ProducerConfig.LINGER_MS_CONFIG, 20);
        props.put(ProducerConfig.BATCH_SIZE_CONFIG, 32768);
        props.put(ProducerConfig.COMPRESSION_TYPE_CONFIG, "lz4");

        try (Producer<String, String> producer = new KafkaProducer<>(props)) {
            for (int i = 0; i < 1000; i++) {
                ProducerRecord<String, String> record =
                    new ProducerRecord<>("orders", "order-" + i, "{\"id\":" + i + "}");
                record.headers().add("source", "checkout".getBytes(StandardCharsets.UTF_8));

                producer.send(record, (metadata, exception) -> {
                    if (exception != null) {
                        System.err.println("not sent: " + exception);
                    } else {
                        System.out.printf("%s-%d@%d%n",
                            metadata.topic(), metadata.partition(), metadata.offset());
                    }
                });
            }
            producer.flush();
        }
    }
}
```

What each part does:

- **`Properties props`**: the producer's configuration, the same names as the [producer configs](https://kafka.apache.org/44/configuration/producer-configs/) page and as `--command-property`. `ProducerConfig` holds each name as a constant, so `LINGER_MS_CONFIG` is the string `linger.ms` and a typo is a compile error instead of a setting silently ignored.
- **`bootstrap.servers`**: one or more brokers to start from; the producer learns the rest of the cluster from them, as every tool's `--bootstrap-server` does.
- **`client.id`**: a name that appears in broker logs, quotas and the metrics' `client-id` tag, and in the sender thread's name, `kafka-producer-network-thread | orders-app`.
- **The two serializers**, required, here `StringSerializer` for both (the fifth lesson).
- **`linger.ms=20`, `batch.size=32768`**: wait up to 20 ms and up to 32 KB per partition batch (the second lesson).
- **`compression.type=lz4`**: compress each batch (the third lesson).
- **`new KafkaProducer<>(props)`**: starts the buffer pool and the sender thread. A producer "is thread safe and sharing a single producer instance across threads will generally be faster than having multiple instances" ([Javadoc](https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/producer/KafkaProducer.html)): create one per application, not one per message.
- **`try (...)`**: `Producer` is `Closeable`, so the block calls `close()` at its end, which sends what is still queued, waits for replies and stops the thread. "Failure to close the producer after use will leak these resources."
- **`new ProducerRecord<>(topic, key, value)`**: the record. Other constructors add a partition, a timestamp and headers (the fifth lesson). Here the key `order-<i>` sends each order to the partition its hash picks (the fourth lesson).
- **`record.headers().add(name, bytes)`**: a header; its value is bytes, not run through the serializers.
- **`producer.send(record, callback)`**: queues the record and returns a `Future<RecordMetadata>` at once (the first lesson). The callback runs once the outcome is known, on the producer's sender thread, so it must be quick: hand slow work to another thread.
- **`metadata.partition()`, `metadata.offset()`**: where the record landed. `RecordMetadata` also has the timestamp and the serialized key and value sizes.
- **`producer.flush()`**: makes every batch ready at once and waits for all of them, here before `close()` does the same.

For one record at a time, `producer.send(record).get()` waits on the `Future` and returns the `RecordMetadata`, or throws the error; it is what the console producer's `--sync` does, with its cost.

## Where errors come from

A failed send reports itself in one of two places:

- **Thrown by `send()` itself**, before anything is queued: a `SerializationException` when a serializer fails or the object is the wrong type, an `InterruptException`, an `IllegalStateException` after `close()`.
- **Through the callback and the `Future`**: everything that happens later, and some that happen in `send()` but are reported this way, such as the `RecordTooLargeException` of the size check and the `TimeoutException` when metadata or memory took longer than `max.block.ms` ([KafkaProducer.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/producer/KafkaProducer.java) passes these to the callback). The perf test's stack traces in this module came from its callback.

A program that only checks exceptions around `send()` misses most failures. Check the callback, or the `Future`. [[delivery-guarantees]] sorts the errors into retriable and fatal.

## The same configuration from a file

The settings of the program fit in a properties file, one `name=value` per line, and the Kafka tools read such a file with `--command-config`:

```console runnable
$ mkdir -p ~/lab/producer-basics && printf 'client.id=orders-app\nlinger.ms=20\nbatch.size=32768\ncompression.type=lz4\n' > ~/lab/producer-basics/orders-app.properties

$ cat ~/lab/producer-basics/orders-app.properties
client.id=orders-app
linger.ms=20
batch.size=32768
compression.type=lz4

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic orders --partitions 3
Created topic orders.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic orders --num-records 1000 --record-size 100 --throughput -1 --key-distribution range --record-key-range 100 --command-config ~/lab/producer-basics/orders-app.properties --print-metrics | grep -E 'records sent|^producer-metrics:(batch-size-avg|record-queue-time-avg):'
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by net.jpountz.util.Native in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/lz4-java-1.11.2.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

1000 records sent, 2421.307506 records/sec (0.23 MB/sec), 133.96 ms avg latency, 407.00 ms max latency, 133 ms 50th, 144 ms 95th, 146 ms 99th, 407 ms 99.9th.
producer-metrics:batch-size-avg:{client-id=orders-app}                            : 21837.200
producer-metrics:record-queue-time-avg:{client-id=orders-app}                     : 83.200
```

The lz4 warning is Java 25's notice about native code from the compression lesson. The `client-id` tag now reads `orders-app`, taken from the file, and `batch-size-avg` is about 22 KB, more than the default 16384 could hold: the file's `batch.size=32768` is in force. Records waited about 83 ms in the accumulator, far more than the file's 20 ms `linger.ms`. The perf test queues all 1000 records within a few milliseconds, so batches do not wait for the linger at all; they wait for the first connection and metadata, and then behind the requests already in flight. `linger.ms` is an upper bound on the wait for more records, not on the time in the queue. `--command-property` settings, if given too, win over the file's. The console producer reads the same file format, with the exception of `compression.type`, which its `--compression-codec` overrides (the third lesson). Keeping a producer's settings in a file is also how you test a program's configuration with the perf test before you ship it.

## A look ahead: the TypeScript client

[[node-clients]] uses `@confluentinc/kafka-javascript`, which is built on librdkafka, not on the Java client. Its producer has the same shape: a config object, a `connect()`, `send()` calls that return promises, and a `disconnect()` that flushes. Most setting names are the same, but some defaults are librdkafka's ([librdkafka configuration](https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md)):

| Setting | Java client | librdkafka |
| --- | --- | --- |
| `linger.ms` | 5 | 5 |
| `batch.size` | 16384 | 1000000 |
| batch record cap | none | `batch.num.messages` 10000 |
| compression | `compression.type` none | `compression.codec` (alias `compression.type`) none |
| partitioner for keys | murmur2 | `consistent_random` (CRC32); `murmur2_random` matches Java |

The partitioner row is the one that bites: the fourth lesson showed it. `@confluentinc/kafka-javascript` softens it in one place: its KafkaJS-style producer sets `partitioner` to `murmur2_random` itself when it is given a `kafkaJS` configuration block, so it agrees with Java there; its librdkafka-style API keeps librdkafka's default.

```mistakes
- **One producer per message.** A producer is expensive to start and thread safe; share one.
- **Never closing the producer.** Queued records are lost and the thread leaks; close it, or flush before exit.
- **Checking only for exceptions thrown by `send()`.** Most failures arrive in the callback or the `Future`.
- **Slow work in the callback.** It runs on the sender thread and holds up every other send.
- **Assuming another client has the Java defaults.** librdkafka's `batch.size` and partitioner differ.
```

## How others do it

Every system that moves messages faces the same trade: one network round trip per message is slow, and grouping messages costs latency and needs the client to keep them in memory. Compression only pays on groups. The systems differ in who does the grouping and what the server keeps.

| System | Who batches, and how | Compression | Size limit per message |
| --- | --- | --- | --- |
| Kafka | the client, per partition: `batch.size` 16 KB, `linger.ms` 5 ms; batches are stored as sent | client-side per batch: gzip, snappy, lz4, zstd; stored and delivered compressed | 1 MiB per batch by default (`message.max.bytes`) |
| Redpanda | the same Kafka clients and settings | the same codecs and topic `compression.type` | configurable, as Kafka |
| RabbitMQ queues (AMQP) | no batching in the protocol; publishers send each message and wait for confirms in groups | none; `content-encoding` is a label the broker "does not validate or use" | `max_message_size` 16 MiB |
| RabbitMQ streams (stream protocol) | the client: `batchSize` 100, `batchPublishingDelay` 100 ms; optional sub-entry batching | sub-entries compressed by the client: gzip, Snappy, LZ4, zstd; none by default | set by the broker, not covered here |
| NATS JetStream | one `PubAck` per message; async publish overlaps them; atomic batch (2.12), fast-ingest batch (2.14) | storage only: stream `compression` `s2`, default none | `max_payload`, a server setting |
| Pulsar | the client, on by default since 2.0: 1 ms, 1000 messages, 128 KB | client-side per batch: LZ4, ZLIB, ZSTD, SNAPPY | the broker's `maxMessageSize`; chunking splits larger, off by default |
| Redis Streams | none; one `XADD` per entry, many sent in one round trip by pipelining | none | the server's bulk-string limit, `proto-max-bulk-len` |
| Kinesis Data Streams | the caller: `PutRecords`, up to 500 records and 10 MiB per call | none by the service | 10 MiB per record; a shard takes 1 MB/s or 1,000 records/s |
| Amazon SQS | the caller: `SendMessageBatch`, up to 10 messages | none; bodies must be text (XML, JSON, unformatted) | 1 MiB per message and per batch |

What the rows say:

- **RabbitMQ's classic queues** route each message through an exchange to queues and delete it on ack, so there is no stored batch to keep. The [publishers guide](https://www.rabbitmq.com/docs/publishers) batches only the waiting: "publish a group of messages, wait for all outstanding confirms", and warns that publishing and waiting for each confirm "has a very significant negative effect on throughput", the same lesson as `--sync`. **RabbitMQ streams**, its log, look much like Kafka: the [stream Java client](https://rabbitmq.github.io/rabbitmq-stream-java-client/stable/htmlsingle/) batches 100 messages or 100 ms, and with `subEntrySize` above 1 it squeezes several messages into one slot and compresses them together, which "will go directly to disc after it reached the broker", as a Kafka batch does. Its docs note the cost: "increased latency and potential duplicated messages even when deduplication is enabled".
- **NATS JetStream** acknowledges every message. [Advanced publishing](https://docs.nats.io/learn/jetstream/advanced-publishing) speeds it up by not waiting: async publish fires publishes and collects the acks later, and warns of "the order trap", a retried message landing after later ones, which is Kafka's in-flight reordering problem that idempotence solves. An atomic batch (server 2.12) commits up to 1,000 messages all or nothing, closer to a Kafka transaction than to a Kafka batch. Compression is a storage setting: `s2` "makes a file-storage stream compress message blocks on disk" ([policies](https://docs.nats.io/learn/jetstream/policies)), on the server, not chosen per producer.
- **Redpanda** speaks the Kafka protocol, so everything in this module applies unchanged: its own guide, a vendor source, lists the same `batch.size`, `linger.ms` and `compression.type` ([Redpanda docs](https://docs.redpanda.com/current/develop/produce-data/configure-producers/)). [[redpanda-compared]] runs it.
- **Pulsar** batches like Kafka, on by default: "When enabled, default batch delay is set to 1 ms and default batch size is 1000 messages", and at most 128 KB, and "If compression is enabled, messages will be compressed at the batch level" ([ProducerBuilder](https://pulsar.apache.org/api/client/4.0.x/org/apache/pulsar/client/api/ProducerBuilder.html)). One difference: for a Key_Shared subscription the default batcher "may pack messages with different keys into the same batch", so producers switch to the key-based batcher ([concepts](https://pulsar.apache.org/docs/next/concepts-messaging/)).
- **Redis Streams** add one entry per `XADD`. A client cuts the round trips with [pipelining](https://redis.io/docs/latest/develop/using-commands/pipelining/), sending many commands before reading the replies; each entry is still stored on its own. The Redis course covers streams in depth.
- **Kinesis** has no client-side accumulator in its API; [`PutRecords`](https://docs.aws.amazon.com/kinesis/latest/APIReference/API_PutRecords.html) is the batch, written by the caller. AWS's Kinesis Producer Library, a separate client, adds a Kafka-like buffer on top, collecting records into `PutRecords` calls and packing small records into one. It maps each record's partition key to a shard with an MD5 hash, Kinesis's version of the key hash. A batch can partly fail ("A single record failure does not stop the processing of subsequent records"), and `FailedRecordCount` tells the caller to resend those, which "doesn't guarantee the ordering of records". Kafka's batch to one partition is appended whole or not at all.
- **SQS** batches at most ten messages per call, and reports each one ([`SendMessageBatch`](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/APIReference/API_SendMessageBatch.html)): "you should check for batch errors even when the call returns an HTTP status code of 200". Compressing is up to the application, and since bodies are text, compressed bytes must be encoded, base64 for example.

When you would pick each, for this problem:

- **Kafka or Redpanda** when you send many small events and want the client to batch and compress for you, with the batch stored as sent.
- **Pulsar** for the same batching with its subscription types, if you run its broker and BookKeeper split.
- **RabbitMQ queues** when each message is routed and handled on its own and per-message latency matters more than throughput; **RabbitMQ streams** for a log with Kafka-like batching inside a RabbitMQ estate.
- **NATS JetStream** for small messages where a per-message ack is fine, or when you want all-or-nothing groups without transactions.
- **Kinesis or SQS** when you want no servers to run and accept doing the batching, the retries of partial failures and any compression in your own code.

## Practice

```quiz
id: pc-share
question: A web service sends a Kafka record for every request it serves, on many threads. How many KafkaProducer instances should it create?
options:
  - One per request
  - One per thread
  - text: One, shared by all threads
    correct: true
  - One per partition
explain: The producer is thread safe, and one instance batches records from every thread together.
```

```quiz
id: pc-errors
question: A record is larger than max.request.size. Where does a Java program see the RecordTooLargeException?
options:
  - It is thrown by send()
  - text: In the callback, and when calling get() on the Future
    correct: true
  - In the broker's log only
  - Nowhere; the record is dropped
explain: send() passes the size check's error to the callback; a SerializationException, by contrast, is thrown.
```

```quiz
id: pc-callback
question: Why must a send callback be quick?
options:
  - It has a timeout of 1 ms
  - text: It runs on the producer's sender thread, which also sends every other batch
    correct: true
  - It blocks the broker
  - It holds the partition lock
explain: Hand slow work to another thread.
```

```quiz
id: pc-others
question: Which of these systems leaves batching entirely to the caller, with a fixed maximum per call?
options:
  - Kafka
  - Pulsar
  - text: Amazon SQS, with SendMessageBatch of up to 10 messages
    correct: true
  - The RabbitMQ stream client
explain: Kafka and Pulsar clients batch on their own; Kinesis PutRecords is the other caller-batched one.
```

```task
id: pc-config-file
title: Ship the configuration as a file
goal: |
  Write the producer configuration `~/lab/producer-basics/app.properties` with these five settings, one per line: `acks=all`, `linger.ms=20`, `batch.size=32768`, `compression.type=lz4` and `client.id=orders-app`. Then use it with `kafka-producer-perf-test.sh --command-config` to send 1000 records of 100 bytes to the topic `app-out` (one partition).
setup: |
  mkdir -p /home/learner/lab/producer-basics
  rm -f /home/learner/lab/producer-basics/app.properties
  @include shared/fresh-topic.sh
  fresh_topic app-out --partitions 1
hints:
  - "`printf 'acks=all\\nlinger.ms=20\\n...' > ~/lab/producer-basics/app.properties`"
  - "`--command-config ~/lab/producer-basics/app.properties`"
checks:
  - name: app.properties has the five settings
    run: grep -cxE 'acks=all|linger\.ms=20|batch\.size=32768|compression\.type=lz4|client\.id=orders-app' /home/learner/lab/producer-basics/app.properties
    expect: "5"
  - name: app-out holds 1000 records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic app-out
    expect: "app-out:0:1000"
    within: 20
  - name: every batch is lz4
    run: |
      d=$(kafka-dump-log.sh --files /var/lib/kafka/data/app-out-0/00000000000000000000.log 2>/dev/null | grep '^baseOffset')
      echo "$d" | grep -c 'compresscodec: lz4'
      echo "$d" | grep -vc 'compresscodec: lz4'
    match: '[1-9][0-9]*\n0'
solution: |
  printf 'acks=all\nlinger.ms=20\nbatch.size=32768\ncompression.type=lz4\nclient.id=orders-app\n' > ~/lab/producer-basics/app.properties
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic app-out --num-records 1000 --record-size 100 --throughput -1 --command-config ~/lab/producer-basics/app.properties
```
