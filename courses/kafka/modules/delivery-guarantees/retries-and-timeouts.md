---
id: retries-and-timeouts
title: Retries, timeouts and which errors are retried
summary: "A failed batch is sent again, as often as needed, until it succeeds, fails with an error that retrying cannot fix, or runs out of delivery.timeout.ms. request.timeout.ms bounds each attempt, retry.backoff.ms and retry.backoff.max.ms space them out, and max.block.ms bounds the wait inside send() itself. Learn the console producer's own defaults, see why one replica can never be short of its minimum, force a non-retriable error, and read what the producer prints."
minutes: 40
objectives:
  - Trace a batch through its attempts, and name the setting that bounds each stage
  - State the defaults of `retries`, `delivery.timeout.ms`, `request.timeout.ms`, `retry.backoff.ms`, `retry.backoff.max.ms` and `max.block.ms`, and the rule that ties them
  - Know the console producer's own defaults for `linger.ms`, `request.timeout.ms` and `retries`, and how to override them
  - Read the producer's retry WARN line and final error for `NOT_ENOUGH_REPLICAS`, and say why a one-replica topic never returns it
  - Force `MESSAGE_TOO_LARGE` and see it fail at once
  - Sort the produce errors into retriable and non-retriable, and say what an application does with each
  - Explain how a retry after a timeout can write a record twice
sources:
  - title: "Producer configs: retries, delivery.timeout.ms, request.timeout.ms, retry.backoff.ms, retry.backoff.max.ms, max.block.ms"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "Protocol: error codes"
    url: https://kafka.apache.org/44/design/protocol/
  - title: "Topic configs: min.insync.replicas, max.message.bytes"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "KafkaProducer (Javadoc)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/producer/KafkaProducer.html
  - title: "ConsoleProducer.java (the console producer's options and defaults, 4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ConsoleProducer.java
  - title: "Partition.scala (effectiveMinIsr, 4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/core/src/main/scala/kafka/cluster/Partition.scala
resources:
  - title: "KIP-91: provide intuitive user timeouts in the producer"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-91+Provide+Intuitive+User+Timeouts+in+The+Producer
    kind: spec
    note: Why delivery.timeout.ms exists and how it replaced counting retries.
---

## A batch's life when things go wrong

A produce request can end three ways: a success, an error code from the broker, or no answer at all. On an error or a missing answer, the producer decides whether to try again. It sends the batch again when the error is **retriable**, meaning the same request might succeed a moment later: a leader is moving, a follower is catching up, a request timed out. It gives up when the error is not retriable, or when the record has been waiting too long.

Since Kafka 2.1 "too long" is a time, not a count. Each stage has its own bound:

```
send() ──max.block.ms──▶ accumulator ──linger.ms──▶ request ──request.timeout.ms──▶ error? ──retry.backoff──▶ request ...
        (metadata, buffer)                 │                                                                      │
        └──────────────────────────── delivery.timeout.ms, from send() returning to the callback ─────────────────┘
```

| Setting | Default | Bounds |
| --- | --- | --- |
| `max.block.ms` | 60000 (1 min) | how long `send()` itself may block, waiting for metadata or for space in the buffer |
| `linger.ms` | 5 | how long a batch waits for more records ([[producer-basics]]) |
| `request.timeout.ms` | 30000 (30 s) | how long the client waits for the answer to one request |
| `retry.backoff.ms` | 100 | the first pause before a retry |
| `retry.backoff.max.ms` | 1000 (1 s) | the longest pause, as the backoff doubles |
| `delivery.timeout.ms` | 120000 (2 min) | "an upper bound on the time to report success or failure after a call to `send()` returns" |
| `retries` | 2147483647 | how many times a failed request is retried |

All from the [producer configs](https://kafka.apache.org/44/configuration/producer-configs/). Read the last two together. `retries` is the largest `int`, so in practice the producer retries until `delivery.timeout.ms` runs out, and the docs say so: "Users should generally prefer to leave this config unset and instead use `delivery.timeout.ms` to control retry behavior." Retries stop on success, on a non-retriable error, or at the delivery timeout. `retries=0` turns retrying off.

The backoff is exponential: 100 ms, then 200, 400, 800, then 1000 for every later attempt. Each wait gets random jitter with "a factor of 0.2": it falls between 20% below and 20% above its value, so that many producers do not retry in step. If `retry.backoff.ms` is set above `retry.backoff.max.ms`, then "`retry.backoff.max.ms` will be used as a constant backoff from the beginning without any exponential increase."

## The rule that ties them

`delivery.timeout.ms` "should be greater than or equal to the sum of `request.timeout.ms` and `linger.ms`": a record must at least have time to linger and to make one attempt. The producer checks this when it starts. Ask the console producer for a 2-second delivery timeout:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic retry-demo --partitions 1
Created topic retry-demo.

$ printf 'x\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic retry-demo --command-property delivery.timeout.ms=2000 2>&1 | grep ConfigException
Caused by: org.apache.kafka.common.config.ConfigException: delivery.timeout.ms should be equal to or larger than linger.ms + request.timeout.ms
```

The producer refused to start, before it connected, and wrote nothing. The line `grep` kept starts with `Caused by:`: the check runs inside the producer's constructor, so the top of the stack trace is a `KafkaException` saying the producer could not be built, and the `ConfigException` that names the rule is its cause, further down. The idempotence checks of the fourth lesson run earlier, while the configuration is parsed, so their `ConfigException` is the first line of its trace.

2000 is too small even though the Java client's defaults, 5 + 30000, play no part here: the console producer does not use those defaults. It sets several producer settings from its own options, unless you set them yourself with `--command-property` or a `--command-config` file ([ConsoleProducer.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ConsoleProducer.java)):

| Console producer option | Its default | Producer setting | The Java client's default |
| --- | --- | --- | --- |
| `--timeout` | 1000 | `linger.ms` | 5 |
| `--request-timeout-ms` | 1500 | `request.timeout.ms` | 30000 |
| `--message-send-max-retries` | 3 | `retries` | 2147483647 |
| `--retry-backoff-ms` | 100 | `retry.backoff.ms` | 100 |
| `--request-required-acks` | -1 | `acks` | `all` |
| `--max-block-ms` | 60000 | `max.block.ms` | 60000 |

So this producer had `linger.ms` 1000 and `request.timeout.ms` 1500: 2500 in all, more than the 2000 asked for. A 10-second delivery timeout would have fitted on the console producer, and would not fit on a producer with the Java defaults, whose sum is 30005. When you set `delivery.timeout.ms` yourself below the sum, the producer refuses to start with this `ConfigException`, and the console producer prints the stack trace and exits with status 1; `2>&1 | grep ConfigException` keeps the one line that matters. Had you left it unset and raised `linger.ms` or `request.timeout.ms` past it, the producer would have raised the delivery timeout to the sum and logged a warning instead.

The `retries` row matters more than it looks: the console producer gives up after 3 retries, a second or so of backoff, long before any delivery timeout. Everything this lesson says about two minutes of retrying is about an application's producer, not about the console tool, unless you pass `--command-property retries=2147483647`.

Set both, and the check passes: `request.timeout.ms=5000` overrides the tool's 1500, and 1000 + 5000 fits inside a 10-second delivery timeout, so this producer starts and writes `x`, silently:

```console runnable
$ printf 'x\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic retry-demo --command-property delivery.timeout.ms=10000 --command-property request.timeout.ms=5000
```

## A retriable error: NOT_ENOUGH_REPLICAS

The next lesson meets `min.insync.replicas` properly on a cluster. It looks like a way to make the broker refuse every write with a retriable error on one node: a topic with one replica that demands two in sync. Try it:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic trap --partitions 1 --config min.insync.replicas=2
Created topic trap.

$ printf 'x\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic trap --command-property delivery.timeout.ms=8000 --command-property request.timeout.ms=5000
```

No output, and no error: the write succeeded. `kafka-topics.sh` accepted `min.insync.replicas=2` on a one-replica topic without a warning, and the leader then accepted the `acks=all` write. The broker never compares the ISR with a minimum larger than the replication factor. It uses "the effective min ISR of min(replication factor, min ISR)", in the words of a comment in the broker's source ([Partition.scala](https://raw.githubusercontent.com/apache/kafka/4.4.0/core/src/main/scala/kafka/cluster/Partition.scala)). Here that is min(1, 2) = 1, and an ISR of one always meets it. A one-replica topic can never be short of in-sync replicas, so `NOT_ENOUGH_REPLICAS` needs replicas that can go missing: the next lesson stops a node of a three-node cluster to get one.

What the producer does when the broker does answer `NOT_ENOUGH_REPLICAS` is the same for any retriable error. Its sender thread logs one WARN line per failed attempt. The text comes from the client's `Sender` class; this is an example, with the leading timestamp in square brackets left out:

```
WARN [Producer clientId=console-producer] Got error produce response with correlation id 7 on topic-partition strict-0, retrying (2 attempts left). Error: NOT_ENOUGH_REPLICAS (org.apache.kafka.clients.producer.internals.Sender)
```

- **`correlation id`** numbers the requests on the connection.
- **`strict-0`** is the partition, topic and number.
- **`2 attempts left`** counts down from `retries`. With the console producer's 3 it reaches 0 after the third retry, and the next failure is final. With the Java default of 2147483647 it never gets near 0; the delivery timeout ends it first.
- **`Error: NOT_ENOUGH_REPLICAS`** is the broker's error code.
- The time between the lines is the backoff: about 100 ms, then 200, 400, up to the 1-second cap.

When retrying ends, the record's callback gets the error. The console producer's callback, `ErrorLoggingCallback`, prints it like this, as the next lesson shows on the cluster (timestamp left out):

```
ERROR Error when sending message to topic strict with key: null, value: 2 bytes with error: (org.apache.kafka.clients.producer.internals.ErrorLoggingCallback)
org.apache.kafka.common.errors.NotEnoughReplicasException: Messages are rejected since there are fewer in-sync replicas than required.
```

`value: 2 bytes` is the size of the value, since the tool does not print data, and `NotEnoughReplicasException` is the Java exception for the code, with the code's description. When the delivery timeout runs out instead, while the batch waits between attempts or for an answer, the callback gets a `TimeoutException` whose message starts "Expiring 1 record(s) for strict-0:" and says how many milliseconds have passed since the batch was created. Both mean the same to the application: Kafka tried for as long as it was allowed and the record is not written.

A producer with the Java defaults retries `NOT_ENOUGH_REPLICAS` for two minutes before saying anything above WARN level. That is the right default for a short leader election; it is also why a producer pointed at a broken partition looks hung. The console producer, with its 3 retries, gives up within a second or two, which is why its failures look so much quicker than an application's.

## A non-retriable error: MESSAGE_TOO_LARGE

Some errors cannot get better by waiting. A topic's `max.message.bytes` caps the size of a batch the broker accepts. Set it low and send one record above it:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic small --partitions 1 --config max.message.bytes=1024
Created topic small.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic small --num-records 1 --record-size 2000 --throughput -1 2>&1 | grep -E 'Exception|records sent'
org.apache.kafka.common.errors.RecordTooLargeException: The request included a message larger than the max message size the server will accept.
0 records sent, 0.000000 records/sec (0.00 MB/sec), NaN ms avg latency, 0.00 ms max latency, 0 ms 50th, 0 ms 95th, 0 ms 99th, 0 ms 99.9th.
```

`MESSAGE_TOO_LARGE` is not retriable, so the first answer is the final one, even though the perf test runs with the Java default of unlimited retries. `2>&1` merges the error output into the pipe so `grep` sees the exception, which the perf test prints from its callback; the exception's message is the code's description. The summary counts `0 records sent`, since no callback reported success, and with no successful record there is nothing to average, so the average latency is `NaN` and the rest are 0. Had the batch held several records, the producer would first have split it and tried the halves; a single record that is too large has nowhere left to go.

Compare this with [[producer-basics]], where `RecordTooLargeException` came from the client before anything was sent, because the record was larger than the producer's own `max.request.size`. Here the client sent it and the broker refused it.

## Which errors are retried

The protocol page lists every error code with a retriable flag ([protocol: error codes](https://kafka.apache.org/44/design/protocol/)). The ones a producer meets:

| Error (code) | Retriable | What happened |
| --- | --- | --- |
| `NOT_LEADER_OR_FOLLOWER` (6) | yes | the broker is no longer the partition's leader; the producer refreshes metadata and sends to the new one |
| `LEADER_NOT_AVAILABLE` (5) | yes | an election is in progress |
| `UNKNOWN_TOPIC_OR_PARTITION` (3) | yes | the broker does not host the partition, often just-created topic metadata that has not spread yet |
| `REQUEST_TIMED_OUT` (7) | yes | the broker did not complete the request in time, for example waiting on followers under `acks=all` |
| `NETWORK_EXCEPTION` (13) | yes | the connection closed before an answer |
| `NOT_ENOUGH_REPLICAS` (19) | yes | the ISR is smaller than `min.insync.replicas`; nothing was written |
| `NOT_ENOUGH_REPLICAS_AFTER_APPEND` (20) | yes | the leader wrote the batch, then the ISR shrank below the minimum before it was confirmed |
| `CORRUPT_MESSAGE` (2) | yes | the batch failed its CRC check, perhaps damaged on the way |
| `KAFKA_STORAGE_ERROR` (56) | yes | a disk error on the broker; the partition will move |
| `THROTTLING_QUOTA_EXCEEDED` (89) | yes | not a produce error: it is the controller mutation quota on creating and deleting topics. A produce quota does not fail requests; the broker delays its answer and tells the client how long it throttled |
| `MESSAGE_TOO_LARGE` (10) | no | the batch is over `max.message.bytes` |
| `RECORD_LIST_TOO_LARGE` (18) | no | the batch is larger than the segment size |
| `INVALID_RECORD` (87) | no | the broker's validation refused a record, such as a record without a key on a compacted topic |
| `TOPIC_AUTHORIZATION_FAILED` (29) | no | the client may not write to the topic ([[security]]) |
| `INVALID_REQUIRED_ACKS` (21) | no | an `acks` value the broker does not accept |
| `OUT_OF_ORDER_SEQUENCE_NUMBER` (45), `DUPLICATE_SEQUENCE_NUMBER` (46), `UNKNOWN_PRODUCER_ID` (59) | no | the idempotent producer's checks; the client handles these itself (the fourth lesson) |
| `INVALID_PRODUCER_EPOCH` (47), `PRODUCER_FENCED` (90) | no | a newer producer took over this producer's identity ([[transactions-and-exactly-once]]) |

In the Java client every retriable error is a subclass of `RetriableException`, which is how code can tell the two kinds apart in a callback. By the time the callback sees a retriable exception, though, retrying has already failed for `delivery.timeout.ms`.

Some errors never reach the broker. `send()` throws or fails the callback at once for a record that cannot be serialized, a record over `max.request.size`, or a full buffer or missing metadata after `max.block.ms`, which arrives as a `TimeoutException`.

## What the application does

The producer has already retried everything worth retrying. What reaches the callback with an exception is a record that is **not written**, as far as the producer can tell. The application's choices:

- **Fail loudly.** Log, count, alert. For many systems the right reaction to "Kafka refused writes for two minutes" is to stop and let an operator look.
- **Keep the record somewhere.** Write it to a local file or a database table and send it later. That is the idea behind the outbox pattern, [[change-data-capture]].
- **Send it again yourself.** Possible, but the next lesson's subject is why it may now be written twice.

What it must not do is ignore the callback, or not wait for it. A program that calls `send()` and exits, or never looks at the result, has `acks=0` semantics whatever it configured.

## How a retry writes twice

"The request timed out" does not mean "the batch was not written". The broker may have appended it and the answer may have been lost, or it may still be waiting for followers under `acks=all` when the client gives up on the request. The client then sends the batch again, and without idempotence the broker appends a second copy. The config page ties the request timeout to this: it "should be larger than `replica.lag.time.max.ms` (a broker configuration) to reduce the possibility of message duplication due to unnecessary producer retries."

With the idempotent producer, on by default, the broker recognises the second copy and does not append it. The fourth lesson shows how.

```mistakes
- **Raising `retries` to "make delivery reliable".** It is already effectively infinite. Set `delivery.timeout.ms` to how long the application can wait.
- **Setting `delivery.timeout.ms` below `linger.ms` + `request.timeout.ms`.** The producer refuses to start when you set it explicitly.
- **Taking the console producer's behaviour for the client's defaults.** It sets `linger.ms` 1000, `request.timeout.ms` 1500 and `retries` 3 unless you override them.
- **Expecting `min.insync.replicas` above the replication factor to block writes.** The broker uses the smaller of the two, so the setting is silently capped.
- **Mistaking a long silence for a hang.** A producer retrying a retriable error says nothing above WARN for two minutes by default.
- **Retrying non-retriable errors in application code.** A record that is too large or not authorized fails the same way every time.
- **Lowering `request.timeout.ms` far below `replica.lag.time.max.ms`.** Requests time out while the broker is still waiting for followers, and each retry is a chance of a duplicate when idempotence is off.
```

## Practice

```quiz
id: rt-until
question: With the Java producer's default settings, when does a producer stop retrying a batch that keeps failing with NOT_LEADER_OR_FOLLOWER?
options:
  - After 3 attempts
  - After 2147483647 attempts
  - text: When delivery.timeout.ms (2 minutes) has passed since send() returned
    correct: true
  - Never
explain: retries is so large that the delivery timeout always ends it first.
```

```quiz
id: rt-rule
question: A producer sets linger.ms=100, request.timeout.ms=30000 and delivery.timeout.ms=20000 explicitly. What happens?
options:
  - text: The producer refuses to start with a ConfigException
    correct: true
  - delivery.timeout.ms is raised to 30100 with a warning
  - Records wait at most 20 seconds
  - request.timeout.ms is lowered to 20000
explain: The delivery timeout must be at least linger.ms + request.timeout.ms. It is only adjusted silently when you did not set it yourself.
```

```quiz
id: rt-retriable
question: Which of these errors does the producer retry?
options:
  - text: NOT_ENOUGH_REPLICAS
    correct: true
  - MESSAGE_TOO_LARGE
  - text: NOT_LEADER_OR_FOLLOWER
    correct: true
  - TOPIC_AUTHORIZATION_FAILED
  - text: REQUEST_TIMED_OUT
    correct: true
explain: The first, third and last can succeed a moment later. A too-large batch and a missing permission cannot.
```

```quiz
id: rt-after-append
question: What does NOT_ENOUGH_REPLICAS_AFTER_APPEND tell the producer that NOT_ENOUGH_REPLICAS does not?
options:
  - The batch was lost
  - text: The leader had already written the batch when the ISR fell below the minimum
    correct: true
  - The topic was deleted
  - The error is not retriable
explain: A retry may then write it again, which is one more reason to keep idempotence on.
```

```quiz
id: rt-backoff
question: With the defaults, roughly how long does the producer wait before its fifth retry of a batch?
options:
  - 100 ms
  - 500 ms
  - text: 1000 ms, the cap of retry.backoff.max.ms
    correct: true
  - 1600 ms
explain: 100, 200, 400, 800, then capped at 1000, each with about 20% jitter.
```

```command
id: rt-cmd
question: Run the console producer against the topic `orders` on localhost:9092 so that it gives up on a record after 15 seconds, with a 10-second request timeout.
accept:
  - kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders --command-property delivery.timeout.ms=15000 --command-property request.timeout.ms=10000
  - kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders --command-property request.timeout.ms=10000 --command-property delivery.timeout.ms=15000
pattern: '^kafka-console-producer\.sh (?=.*--bootstrap-server localhost:9092)(?=.*--topic orders)(?=.*--command-property delivery\.timeout\.ms=15000)(?=.*--command-property request\.timeout\.ms=10000)(?:--bootstrap-server localhost:9092|--topic orders|--command-property delivery\.timeout\.ms=15000|--command-property request\.timeout\.ms=10000| )+$'
placeholder: kafka-console-producer.sh …
```

```task
id: rt-too-big
title: Make room for a large record
goal: |
  The topic `uploads` refuses batches over 1000 bytes. Raise its `max.message.bytes` to `5000`, then send one record of 4000 bytes to it with `kafka-producer-perf-test.sh`, so that it is written.
setup: |
  @include shared/topics.sh
  fresh_topic uploads --partitions 1 --config max.message.bytes=1000
hints:
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name uploads --add-config max.message.bytes=5000`"
  - "`kafka-producer-perf-test.sh ... --num-records 1 --record-size 4000 --throughput -1`"
checks:
  - name: uploads allows 5000 bytes
    run: kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type topics --entity-name uploads 2>/dev/null | grep -o 'max.message.bytes=[0-9]*' | head -1
    expect: "max.message.bytes=5000"
  - name: uploads holds one record
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic uploads 2>/dev/null
    expect: "uploads:0:1"
    within: 20
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name uploads --add-config max.message.bytes=5000
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic uploads --num-records 1 --record-size 4000 --throughput -1
```

```task
id: rt-fast-fail
title: Fail within ten seconds
goal: |
  Write a producer config file `~/lab/delivery/fast-fail.properties` for a producer that keeps retrying a failed record until 10 seconds after `send()` and then gives up, with a 5-second request timeout. Since the console producer would otherwise cap `retries` at its own 3, the file also sets `retries` to the Java default, `2147483647`. Then send the line `f1` to the topic `fast` with the console producer and `--command-config ~/lab/delivery/fast-fail.properties`; a combination the producer refuses would stop it before it sends.
setup: |
  @include shared/topics.sh
  fresh_topic fast --partitions 1
  rm -f /home/learner/lab/delivery/fast-fail.properties
folder: /home/learner/lab/delivery
hints:
  - "One `name=value` per line: `delivery.timeout.ms`, `request.timeout.ms` and `retries`."
  - "The console producer's `linger.ms` is 1000, so 5000 + 1000 fits inside 10000."
checks:
  - name: the file sets both timeouts and the retries
    run: grep -E '^(delivery\.timeout\.ms|request\.timeout\.ms|retries)=' /home/learner/lab/delivery/fast-fail.properties | sort
    expect: |
      delivery.timeout.ms=10000
      request.timeout.ms=5000
      retries=2147483647
  - name: a producer with it started and wrote f1
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic fast 2>/dev/null
    expect: "fast:0:1"
    within: 20
solution: |
  printf 'delivery.timeout.ms=10000\nrequest.timeout.ms=5000\nretries=2147483647\n' > ~/lab/delivery/fast-fail.properties
  printf 'f1\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic fast --command-config ~/lab/delivery/fast-fail.properties
```
