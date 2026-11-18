---
id: python-and-go
title: Python and Go
summary: "Read the Python client line by line: confluent-kafka-python's Producer with delivery callbacks and poll(), its Consumer with manual commits, its AdminClient futures, its asyncio producer and its serializers. Then the four Go clients (confluent-kafka-go, franz-go, segmentio/kafka-go and IBM/sarama), how each one hashes keys and what each supports. The node has no Python client and no internet, so these programs are read, not run; the task runs a Python configuration through kcat instead."
minutes: 35
objectives:
  - Read a confluent-kafka-python producer, consumer and admin client, and say what each call does
  - Explain why a librdkafka producer must call `poll()`, and what `flush()` returns
  - Name the asyncio producer and the serialization helpers, and when to use them
  - Compare confluent-kafka-go, franz-go, segmentio/kafka-go and Sarama on build, partitioner and features
  - Run a Python client's configuration with kcat, because both pass it to librdkafka
sources:
  - title: "confluent-kafka-python README"
    url: https://raw.githubusercontent.com/confluentinc/confluent-kafka-python/master/README.md
  - title: "confluent-kafka-go README"
    url: https://raw.githubusercontent.com/confluentinc/confluent-kafka-go/master/README.md
  - title: "franz-go README"
    url: https://raw.githubusercontent.com/twmb/franz-go/master/README.md
  - title: "franz-go partitioner.go"
    url: https://raw.githubusercontent.com/twmb/franz-go/master/pkg/kgo/partitioner.go
  - title: "segmentio/kafka-go README"
    url: https://raw.githubusercontent.com/segmentio/kafka-go/main/README.md
  - title: "segmentio/kafka-go balancer.go"
    url: https://raw.githubusercontent.com/segmentio/kafka-go/main/balancer.go
  - title: "IBM/sarama README"
    url: https://raw.githubusercontent.com/IBM/sarama/main/README.md
  - title: "IBM/sarama partitioner.go"
    url: https://raw.githubusercontent.com/IBM/sarama/main/partitioner.go
  - title: "librdkafka configuration"
    url: https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md
resources:
  - title: "confluent-kafka-python API docs"
    url: https://docs.confluent.io/platform/current/clients/confluent-kafka-python/html/index.html
    kind: reference
    note: Every class and method of the Python client, with its parameters.
---

## Read, not run

The node has Python 3, but not the Python Kafka client, and the sandbox has no internet to install it:

```console runnable
$ python3 -c 'import confluent_kafka'
Traceback (most recent call last):
  File "<string>", line 1, in <module>
    import confluent_kafka
ModuleNotFoundError: No module named 'confluent_kafka'
```

So this lesson reads the Python and Go programs line by line instead of running them. That loses less than it seems: the Python client and the Confluent Go client are both wrappers over librdkafka, the library kcat runs, so their configuration is the configuration of the last lesson, and the task at the end runs a Python program's settings through kcat. On your own machine, `pip install confluent-kafka` installs the Python client (pre-built wheels "with all dependencies included", librdkafka among them, [INSTALL.md](https://raw.githubusercontent.com/confluentinc/confluent-kafka-python/master/INSTALL.md)), and `go get -u github.com/confluentinc/confluent-kafka-go/v2/kafka` the Go one ([Python README](https://raw.githubusercontent.com/confluentinc/confluent-kafka-python/master/README.md), [Go README](https://raw.githubusercontent.com/confluentinc/confluent-kafka-go/master/README.md)).

## confluent-kafka-python: the producer

`confluent-kafka` is Confluent's Python client, a wrapper over librdkafka. Its stable line is 2.x; it says it is "compatible with all Apache Kafka brokers >= v0.8" ([README](https://raw.githubusercontent.com/confluentinc/confluent-kafka-python/master/README.md)). A producer:

```python
import json
from confluent_kafka import Producer

def on_delivery(err, msg):
    if err is not None:
        print(f"failed: {err}")
    else:
        print(f"{msg.key().decode()} to {msg.topic()}-{msg.partition()} at {msg.offset()}")

def on_stats(stats_json):
    stats = json.loads(stats_json)
    print("queued:", stats["msg_cnt"], "sent:", stats["txmsgs"])

p = Producer({
    "bootstrap.servers": "localhost:9092",
    "client.id": "orders-py",
    "acks": "all",
    "enable.idempotence": True,
    "partitioner": "murmur2_random",
    "linger.ms": 20,
    "statistics.interval.ms": 10000,
    "stats_cb": on_stats,
})

for i in range(1, 7):
    p.produce("orders", key=f"customer-{i % 3}", value=f"order {i}", callback=on_delivery)
    p.poll(0)

left = p.flush(10)
print("not delivered:", left)
```

Line by line:

- **`Producer({...})`** takes a dict of librdkafka settings, by the names `kcat -X list` showed, with Python values: `True` becomes `true`, numbers become their text. Python adds a few keys of its own that are functions, not strings: **`stats_cb`**, the statistics callback of the last lesson, and also `error_cb`, `on_delivery` (a default delivery callback) and `logger`.
- **`enable.idempotence: True`**: librdkafka's default is `false`, unlike Java; a Python producer that must not duplicate writes it out. **`partitioner: murmur2_random`** places keys as the Java client does.
- **`statistics.interval.ms: 10000` with `stats_cb`**: every 10 s, librdkafka hands `on_stats` the JSON string; `msg_cnt` is what waits in the queue, `txmsgs` what was sent.
- **`p.produce(topic, key=..., value=..., callback=...)`** queues one message and returns at once. Keys and values are bytes; a `str` is encoded as UTF-8. If the local queue is full it raises `BufferError` (the Java producer would block for `max.block.ms` instead).
- **`p.poll(0)`** serves events: it runs the delivery callbacks (and the statistics callback) of messages that have finished, then returns, waiting 0 seconds. Callbacks run only inside `poll()` and `flush()`, on the caller's thread, which is why the loop polls after every `produce()`. The README's own example does the same: "Trigger any available delivery report callbacks from previous produce() calls".
- **`p.flush(10)`** sends everything queued and serves callbacks until all are delivered or 10 s have passed, and returns the number of messages still in the queue: 0 means everything was delivered or failed for good. Calling `flush()` before the program exits is the step that matters: messages still queued when the process ends are lost.
- **`on_delivery(err, msg)`** is the delivery report: `err` is `None` on success, and `msg` has `topic()`, `partition()`, `offset()`, `key()` and `value()`.

The same program in Java was the first lesson's `OrderProducer`. The shapes match (configure, send with a callback, flush), but the threads differ: Java runs callbacks on its sender thread by itself; librdkafka waits for the application to poll.

## The consumer

```python
from confluent_kafka import Consumer, KafkaException

c = Consumer({
    "bootstrap.servers": "localhost:9092",
    "group.id": "orders-py",
    "group.protocol": "consumer",
    "auto.offset.reset": "earliest",
    "enable.auto.commit": False,
})
c.subscribe(["orders"])

try:
    while running:
        msg = c.poll(1.0)
        if msg is None:
            continue
        if msg.error():
            raise KafkaException(msg.error())
        print(f"{msg.topic()}-{msg.partition()}@{msg.offset()} {msg.value().decode()}")
        c.commit(message=msg, asynchronous=False)
finally:
    c.close()
```

- **`group.protocol: consumer`**: the KIP-848 protocol, the same setting as in Java and kcat. As there, `session.timeout.ms` and `heartbeat.interval.ms` are not supported with it.
- **`enable.auto.commit: False`**: commit by hand. librdkafka's auto-commit commits the offsets it has *stored*, and with `enable.auto.offset.store` true (the default) it stores each message's offset as `poll()` hands it over, before the program has processed it. Turning auto-commit off and committing after processing is the at-least-once pattern of [[consumer-patterns]].
- **`c.poll(1.0)`** returns one message, or `None` after 1 second with none. Unlike the Java `poll()`, which returns a batch, it is one message per call (`consume(num_messages=...)` returns a list).
- **`msg.error()`** is set for errors delivered as messages, such as a partition end event when `enable.partition.eof` is on. A real program decides which ones are fatal; this one raises.
- **`c.commit(message=msg, asynchronous=False)`** commits that message's offset plus one, synchronously, the Python form of `commitSync()` for one record. Committing every message is slow; real programs commit every N messages or every few seconds.
- **`c.close()`** leaves the group and commits nothing more, as in Java. Python has no `wakeup()`: the loop checks a flag (`running` here) that a signal handler clears, and the 1-second `poll()` timeout bounds how long that takes.

## The admin client

The README's admin example creates two topics ([README](https://raw.githubusercontent.com/confluentinc/confluent-kafka-python/master/README.md)):

```python
from confluent_kafka.admin import AdminClient, NewTopic

a = AdminClient({'bootstrap.servers': 'mybroker'})

new_topics = [NewTopic(topic, num_partitions=3, replication_factor=1) for topic in ["topic1", "topic2"]]

fs = a.create_topics(new_topics)

for topic, f in fs.items():
    try:
        f.result()  # The result itself is None
        print(f"Topic {topic} created")
    except Exception as e:
        print(f"Failed to create topic {topic}: {e}")
```

- **`create_topics(new_topics)`** returns a dict from topic name to a `concurrent.futures.Future`, one per topic, like the Java `CreateTopicsResult.values()`.
- **`f.result()`** waits for that topic, and raises a `KafkaException` if it failed; an existing topic fails with the error code `TOPIC_ALREADY_EXISTS`, the Python face of Java's `TopicExistsException`.

## asyncio and serializers

Two parts of the Python client have no Java counterpart:

- **`AIOProducer`** (and `AIOConsumer`) in `confluent_kafka.aio` are "A fully asynchronous producer" for programs built on `asyncio`. `await p.produce("mytopic", value=b"hello")` returns a future, and awaiting that gives the delivered message, so delivery reports become awaitable instead of callbacks served by `poll()`.

  ```python
  import asyncio
  from confluent_kafka.aio import AIOProducer

  async def main():
      p = AIOProducer({"bootstrap.servers": "mybroker"})
      try:
          delivery_future = await p.produce("mytopic", value=b"hello")
          delivered_msg = await delivery_future
          await p.flush()
      finally:
          await p.close()

  asyncio.run(main())
  ```

  Use it in an `asyncio` application (a FastAPI service, say), where a blocking `flush()` would stall the event loop; use the plain `Producer` everywhere else.
- **Serializers.** `confluent_kafka.serialization` has `StringSerializer`, `IntegerSerializer` and friends, and `confluent_kafka.schema_registry` has Avro, Protobuf and JSON Schema serializers that register and look up schemas in a registry ([[serialization-and-schemas]]). The README calls them explicitly before `produce()`: `value=json_serializer(user, SerializationContext('mytopic', MessageField.VALUE))`. Java plugs serializers into the producer's config instead; in Python the program serializes and hands `produce()` bytes.

A next-generation Python client is in preview as `confluent-kafka` 4.4.0b1: "built on a native Rust core" and mirroring the Java client's API, versioned after Apache Kafka, not for production, and not compatible with 2.x code ([README](https://raw.githubusercontent.com/confluentinc/confluent-kafka-python/master/README.md)). `pip install confluent-kafka` still installs 2.x.

## Go: four clients

Go has no client that everyone agrees on. Four are in wide use, and they differ in how they are built and how they place keys.

**confluent-kafka-go** wraps librdkafka through cgo, so everything this module said about librdkafka applies. Its producer, in the recommended function-based style:

```go
p, err := kafka.NewProducer(&kafka.ConfigMap{
    "bootstrap.servers":  "localhost:9092",
    "enable.idempotence": true,
    "partitioner":        "murmur2_random",
})
if err != nil {
    panic(err)
}
defer p.Close()

go func() {
    for e := range p.Events() {
        if m, ok := e.(*kafka.Message); ok {
            if m.TopicPartition.Error != nil {
                fmt.Println("failed:", m.TopicPartition.Error)
            } else {
                fmt.Println("delivered to", m.TopicPartition)
            }
        }
    }
}()

topic := "orders"
p.Produce(&kafka.Message{
    TopicPartition: kafka.TopicPartition{Topic: &topic, Partition: kafka.PartitionAny},
    Key:            []byte("customer-1"),
    Value:          []byte("order 1"),
}, nil)
p.Flush(15000)
```

- **`kafka.ConfigMap`** holds librdkafka settings by name, as Python's dict does.
- **`p.Events()`** is a Go channel that carries the delivery reports; a goroutine ranges over it. The client polls librdkafka itself and feeds the channel, so there is no `poll()` to call, unlike Python.
- **`kafka.PartitionAny`** lets the partitioner choose. **`p.Flush(15000)`** waits up to 15 s and returns the count still queued.

Its consumer polls with `c.ReadMessage(time.Second)`, which returns a timeout error when nothing came, and `c.SubscribeTopics([]string{"orders"}, nil)` subscribes. The README lists prebuilt librdkafka for macOS, glibc and musl Linux and Windows, so `go get` needs no C library, but "`CGO_ENABLED` must NOT be set to `0`", and Alpine builds need the `musl` build tag ([README](https://raw.githubusercontent.com/confluentinc/confluent-kafka-go/master/README.md)).

**franz-go** is "A complete Apache Kafka client written in Go", "Written in pure Go (no wrapper lib for a C library or other bindings)", and claims to be "Feature complete" for "Kafka >= 0.8.0 through v4.4+" ([README](https://raw.githubusercontent.com/twmb/franz-go/master/README.md)):

```go
cl, err := kgo.NewClient(
    kgo.SeedBrokers("localhost:9092"),
    kgo.ConsumerGroup("orders-franz"),
    kgo.ConsumeTopics("orders"),
)
if err != nil {
    panic(err)
}
defer cl.Close()

ctx := context.Background()
rec := &kgo.Record{Topic: "orders", Key: []byte("customer-1"), Value: []byte("order 1")}
if err := cl.ProduceSync(ctx, rec).FirstErr(); err != nil {
    fmt.Println("failed:", err)
}

fetches := cl.PollFetches(ctx)
fetches.EachRecord(func(r *kgo.Record) {
    fmt.Println(string(r.Key), string(r.Value))
})
```

- One **`kgo.Client`** is producer and consumer at once, configured with option functions instead of a string map.
- **`ProduceSync`** waits for the result; `Produce` with a callback is the asynchronous form.
- **`PollFetches`** returns everything fetched; `EachRecord` walks it. The group commits on its own by default: "the default is to autocommit every 5s" ([config.go](https://raw.githubusercontent.com/twmb/franz-go/master/pkg/kgo/config.go)).
- Its default partitioner, `UniformBytesPartitioner`, hashes keyed records with "murmur2 (Kafka's default)", so keys land where the Java client puts them ([partitioner.go](https://raw.githubusercontent.com/twmb/franz-go/master/pkg/kgo/partitioner.go)). Its producer is idempotent by default, as Java's is; it supports transactions and exactly-once, KIP-848 as an opt-in (the `ServerSideBalancer` group option, Kafka 4.0 or later), and has an admin package, `kadm`.

**segmentio/kafka-go** offers "both low and high level APIs" and was written because other Go clients lacked `context` support ([README](https://raw.githubusercontent.com/segmentio/kafka-go/main/README.md)). Its `Writer` defaults to "a round-robin distribution" ([writer.go](https://raw.githubusercontent.com/segmentio/kafka-go/main/writer.go)), the **`RoundRobin`** balancer, which ignores keys altogether, so keyed records are not kept together unless you choose a balancer; `Murmur2Balancer` matches the Java client and `CRC32Balancer` matches librdkafka's default ([balancer.go](https://raw.githubusercontent.com/segmentio/kafka-go/main/balancer.go)). Its README says it "is currently tested with Kafka versions 0.10.1.0 to 2.7.1" and documents no transactional producer.

**IBM/sarama** is "an MIT-licensed Go client library for Apache Kafka", the oldest of the four, and supports "the two latest stable releases of Kafka and Go" ([README](https://raw.githubusercontent.com/IBM/sarama/main/README.md)). Its default partitioner, `NewHashPartitioner`, hashes keys with FNV-1a ([partitioner.go](https://raw.githubusercontent.com/IBM/sarama/main/partitioner.go)): neither Java's murmur2 nor librdkafka's CRC32. It has an idempotent and a transactional producer. Its README does not mention KIP-848, and its release notes name it only for one admin call, the KIP-848 `ConsumerGroupDescribe` API, in 1.61.0 ([releases](https://github.com/IBM/sarama/releases)).

| Go client | Built on | Default key placement | Idempotence and transactions | KIP-848 |
| --- | --- | --- | --- | --- |
| confluent-kafka-go v2 | librdkafka, cgo | CRC32 (`consistent_random`); set `murmur2_random` | yes, as librdkafka | as librdkafka (production-ready from 2.12) |
| franz-go | pure Go | murmur2, as Java | yes | yes, opt in |
| segmentio/kafka-go | pure Go | round robin, keys ignored | no transactions documented | not mentioned |
| IBM/sarama | pure Go | FNV-1a | yes | only the `ConsumerGroupDescribe` call (1.61.0) |

Three Go services on one keyed topic, each with its client's default, would put the same key in three different partitions.

## A Python configuration, run by kcat

A Python service creates its producer like this:

```python
p = Producer({
    "bootstrap.servers": "localhost:9092",
    "client.id": "orders-py",
    "acks": "all",
    "enable.idempotence": True,
    "compression.type": "zstd",
    "partitioner": "murmur2_random",
})
```

Every key in that dict is a librdkafka setting, so kcat can run it: write the same lines to a file in librdkafka's text form (`True` is `true`) and pass it with `-F`. kcat then produces as the Python service would: the same codec, the same partition per key, an idempotent producer. That is how to try a Python or Go service's configuration on a machine without Python or Go, which is the task below. Two settings in it are worth checking in the log afterwards. `enable.idempotence=true` gives each batch a `producerId` of 0 or more, where a producer without idempotence writes `producerId: -1` ([[delivery-guarantees]]). `compression.type=zstd` shows as `compresscodec: zstd`, but only on batches that compression makes smaller: librdkafka sends a batch uncompressed when the compressed copy would be no smaller, so a batch of three records of a few bytes each is written as `compresscodec: none`, while three 600-byte records come out as `compresscodec: zstd`.

```mistakes
- **Calling produce() in a loop without poll().** Delivery callbacks never run, and the queue of reports grows until `BufferError`.
- **Ignoring what flush() returns.** A non-zero count means messages were still queued when the timeout ran out.
- **Leaving auto-commit on in a librdkafka consumer that must not lose work.** Offsets are stored as messages are handed over, before they are processed.
- **Assuming every Go client hashes keys like Java.** Only franz-go does by default; confluent-kafka-go needs `murmur2_random`, kafka-go a `Murmur2Balancer`, Sarama a custom hash.
- **Building confluent-kafka-go with CGO_ENABLED=0.** It needs cgo for librdkafka; choose a pure Go client if cgo is not allowed.
```

## Practice

```quiz
id: pg-poll
question: In confluent-kafka-python, where do delivery callbacks run?
options:
  - On a background thread, as soon as the broker answers
  - text: Inside the application's calls to poll() and flush()
    correct: true
  - In the broker
  - Only at close()
explain: librdkafka queues delivery reports until the application polls.
```

```quiz
id: pg-flush
question: p.flush(10) returns 3. What does that mean?
options:
  - Three messages were delivered
  - text: Three messages were still in the queue when the 10-second timeout ran out
    correct: true
  - Three callbacks failed
  - It is the number of batches sent
explain: 0 means nothing is left queued.
```

```quiz
id: pg-autocommit
question: Why can librdkafka's default auto-commit lose work after a crash?
options:
  - It never commits
  - text: It stores each message's offset as poll() hands it over and commits that in the background, before processing may have finished
    correct: true
  - It commits to the wrong group
  - It commits only on close()
explain: Turn enable.auto.commit off and commit after processing, or set enable.auto.offset.store=false and store offsets yourself.
```

```quiz
id: pg-go-default
question: A Go service uses segmentio/kafka-go's Writer with its default balancer and sends keyed records. Where do two records with the same key go?
options:
  - text: Wherever round robin puts them, possibly two different partitions
    correct: true
  - Always the same partition, by murmur2
  - Always the same partition, by CRC32
  - Partition 0
explain: The default RoundRobin balancer ignores keys; choose Murmur2Balancer to match Java.
```

```quiz
id: pg-purego
question: Which Go clients are pure Go, with no C library? Choose all that apply.
options:
  - text: franz-go
    correct: true
  - text: segmentio/kafka-go
    correct: true
  - text: IBM/sarama
    correct: true
  - confluent-kafka-go
explain: confluent-kafka-go wraps librdkafka through cgo.
```

```task
id: pg-py-config
title: A Python configuration through kcat
goal: |
  The Python service in the section above, "A Python configuration, run by kcat", creates its producer with six settings.

  Write the same six settings as a kcat config file `~/lab/clients/orders-py.conf`, one `name=value` per line, in librdkafka's text form (`True` is `true`). Then, using that file, send the three records `o1:sku-7`, `o2:sku-8` and `o3:sku-9` (key `o1`, value `sku-7`, and so on) to the topic `py-orders` (one partition), as the Python service would.
folder: /home/learner/lab/clients
setup: |
  @include shared/clients.sh
  fresh_topic py-orders 1
  mkdir -p /home/learner/lab/clients
  rm -f /home/learner/lab/clients/orders-py.conf
hints:
  - "`printf 'bootstrap.servers=localhost:9092\\nclient.id=orders-py\\nacks=all\\nenable.idempotence=true\\ncompression.type=zstd\\npartitioner=murmur2_random\\n' > ~/lab/clients/orders-py.conf`"
  - "`printf 'o1:sku-7\\no2:sku-8\\no3:sku-9\\n' | kcat -F ~/lab/clients/orders-py.conf -P -t py-orders -K:`"
checks:
  - name: orders-py.conf has the six settings
    run: grep -cxE 'bootstrap\.servers=localhost:9092|client\.id=orders-py|acks=all|enable\.idempotence=true|compression\.type=zstd|partitioner=murmur2_random' /home/learner/lab/clients/orders-py.conf
    expect: "6"
  - name: py-orders holds the three records
    run: kcat -b localhost:9092 -C -t py-orders -o beginning -e -q -f '%k:%s\n' 2>/dev/null
    expect: |
      o1:sku-7
      o2:sku-8
      o3:sku-9
    within: 20
  - name: every batch comes from an idempotent producer
    run: |
      d=$(kafka-dump-log.sh --files /var/lib/kafka/data/py-orders-0/00000000000000000000.log 2>/dev/null | grep '^baseOffset')
      echo "$d" | grep -c 'producerId: [0-9]'
      echo "$d" | grep -c 'producerId: -1 '
    match: '[1-9][0-9]*\n0'
    within: 20
solution: |
  mkdir -p ~/lab/clients
  printf 'bootstrap.servers=localhost:9092\nclient.id=orders-py\nacks=all\nenable.idempotence=true\ncompression.type=zstd\npartitioner=murmur2_random\n' > ~/lab/clients/orders-py.conf
  printf 'o1:sku-7\no2:sku-8\no3:sku-9\n' | kcat -F ~/lab/clients/orders-py.conf -P -t py-orders -K:
```
