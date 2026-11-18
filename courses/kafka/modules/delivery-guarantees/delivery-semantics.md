---
id: delivery-semantics
title: At most once, at least once, exactly once
summary: "The three delivery guarantees, seen from the producer: which settings give each, where records are still lost under the strongest settings, and where duplicates still come from with idempotence on. Make an application-level duplicate on purpose and find it, then see how RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis Streams and the cloud services answer the same question."
minutes: 45
objectives:
  - Define at-most-once, at-least-once and exactly-once, and name the producer settings that give each
  - List where acknowledged records can still be lost, and what each cause needs
  - List where duplicates still come from with the idempotent producer, and make one with an application resend
  - Write a producer configuration for durability, and say what it does not cover
  - Compare publisher acknowledgements and deduplication in RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis Streams, Kinesis, SQS FIFO and Service Bus, and say when you would pick each
sources:
  - title: "Design: message delivery semantics"
    url: https://kafka.apache.org/44/design/design/#message-delivery-semantics
  - title: "Design: availability and durability guarantees"
    url: https://kafka.apache.org/44/design/design/#availability-and-durability-guarantees
  - title: "Producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "RabbitMQ: consumer acknowledgements and publisher confirms"
    url: https://www.rabbitmq.com/docs/confirms
  - title: "RabbitMQ: quorum queues"
    url: https://www.rabbitmq.com/docs/quorum-queues
  - title: "RabbitMQ: streams"
    url: https://www.rabbitmq.com/docs/streams
  - title: "NATS JetStream: publishing"
    url: https://docs.nats.io/learn/jetstream/publishing
  - title: "Redpanda: configure producers (vendor documentation)"
    url: https://docs.redpanda.com/current/develop/produce-data/configure-producers/
  - title: "Pulsar: message deduplication"
    url: https://pulsar.apache.org/docs/next/cookbooks-deduplication/
  - title: "Pulsar: messaging concepts"
    url: https://pulsar.apache.org/docs/next/concepts-messaging/
  - title: "Amazon Kinesis Data Streams: handle duplicate records"
    url: https://docs.aws.amazon.com/streams/latest/dev/kinesis-record-processor-duplicates.html
  - title: "Amazon SQS: exactly-once processing (FIFO)"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/FIFO-queues-exactly-once-processing.html
  - title: "Azure Service Bus: duplicate message detection"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/duplicate-detection
---

## Three guarantees

The design page names them ([design: delivery semantics](https://kafka.apache.org/44/design/design/#message-delivery-semantics)):

- **At most once**: "Messages may be lost but are never redelivered."
- **At least once**: "Messages are never lost but may be redelivered."
- **Exactly once**: "Each message is processed once and only once."

For a producer the question is narrower: after `send()`, does the record end up in the partition zero times, once, or more than once? The page explains why it is hard. When a producer sends and hears nothing back, it cannot tell whether the failure happened before or after the record was committed. It can stay silent and risk a loss, or send again and risk a duplicate. Before 0.11 that was the whole choice; idempotence and transactions added a third answer.

| Guarantee for the producer | Settings | What gives it up |
| --- | --- | --- |
| At most once | `acks=0`, or `retries=0`; idempotence off | every failure is a loss; nothing is ever written twice by a retry |
| At least once | `acks=all`, retries on, `min.insync.replicas` of 2 or more; idempotence off | a retry after a lost answer writes a second copy |
| Exactly once per partition, per producer session | the same, with `enable.idempotence=true` (the default) | nothing within the session; across sessions and partitions, see below |
| Exactly once across partitions and restarts | a `transactional.id` and transactions, with `read_committed` consumers | the next module, [[transactions-and-exactly-once]] |

The default producer since 3.0 sits in the third row. What it leaves open is the rest of this lesson.

## Where records are still lost

With `acks=all`, idempotence and the defaults, a record the producer was told was written can still vanish:

- **`min.insync.replicas` left at 1.** The ISR shrinks to the leader, `acks=all` acknowledges one copy, and the leader's disk dies. Fix: a minimum of 2 with three replicas (the third lesson).
- **Unclean leader election.** With `unclean.leader.election.enable=true`, a replica that missed records can become leader, and those records are gone. It is false by default; leave it.
- **All replicas lose power at once.** Kafka acknowledges from the page cache and flushes later ("without necessarily flushing to disk"). Replicas in separate racks or zones with separate power make this unlikely; `flush.messages` and `flush.ms` can force a flush per record or per interval, at a large cost, and the docs recommend replication instead.
- **Replication factor 1.** One disk, one copy, whatever `acks` says.

And records the producer was never told about are lost by the application, not by Kafka:

- **Not waiting for the result.** A program that calls `send()` and exits, or never looks at the callback, does not know what was written. Call `flush()` or `close()` before exiting, and check every callback.
- **Ignoring a failed callback.** After `delivery.timeout.ms` the producer gives up and reports it; a program that only logs at debug level has quietly dropped the record.
- **A full buffer.** When `buffer.memory` is full for longer than `max.block.ms`, `send()` itself fails. The record never reached the producer.

## Where duplicates still come from

The idempotent producer removes duplicates caused by its own retries. Everything else can still write a record twice:

- **An application resend.** `send()` reports a `TimeoutException` after the delivery timeout. The record may or may not have been written; the application sends it again; the producer gives it a new sequence number.
- **A restart.** An application crashes after sending but before recording that it sent, restarts with a new producer id, and sends the same work again.
- **Two instances doing the same work.** A job scheduler runs a task twice, and both instances produce its output.
- **A consumer that also produces.** It reads a record, writes a result, and crashes before committing its offset; after the restart it reads the record again and writes the result again. Transactions fix this one for Kafka-to-Kafka pipelines ([[transactions-and-exactly-once]]).
- **Consumers in general.** Even a log with exactly one copy can be processed twice; that is [[consumer-patterns]].

The common cure for the first four is the same: give every record a **business key** that says what it is (an order id, an event id), and let the reader drop what it has already seen. Kafka cannot do that for you, because only the application knows that two records with different offsets are the same event.

Make an application-level duplicate on purpose. Two runs of the console producer stand for an application that sends a batch, thinks it failed, restarts and sends it again:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic orders-in --partitions 1
Created topic orders-in.

$ printf 'o-1:new\no-2:new\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders-in --reader-property parse.key=true --reader-property key.separator=:

$ printf 'o-1:new\no-2:new\no-3:new\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders-in --reader-property parse.key=true --reader-property key.separator=:

$ kcat -b localhost:9092 -C -t orders-in -o beginning -e -q -f '%o %k %s\n'
0 o-1 new
1 o-2 new
2 o-1 new
3 o-2 new
4 o-3 new

$ kafka-dump-log.sh --files /var/lib/kafka/data/orders-in-0/00000000000000000000.log | grep '^baseOffset' | cut -d' ' -f1-12
baseOffset: 0 lastOffset: 1 count: 2 baseSequence: 0 lastSequence: 1 producerId: 0
baseOffset: 2 lastOffset: 4 count: 3 baseSequence: 0 lastSequence: 2 producerId: 1
```

`--reader-property parse.key=true` makes the console producer split each line into a key and a value, at the `key.separator`, here `:`. `kcat -C` consumes; `-t` names the topic, `-o beginning` starts at the first offset, `-e` exits at the end of the partition, `-q` drops kcat's own messages, and `-f '%o %k %s\n'` prints the offset, the key and the value of each record.

Both runs were idempotent producers, and the log holds `o-1` and `o-2` twice: `o-1` at offsets 0 and 2, `o-2` at 1 and 3. The dump shows why idempotence did not help: two producer ids, 0 and 1, each starting at sequence 0. To the broker these are five different records. A reader that keys on the order id finds the repeats:

```console runnable
$ kcat -b localhost:9092 -C -t orders-in -o beginning -e -q -f '%k\n' | sort | uniq -d
o-1
o-2
```

`-f '%k\n'` prints only keys, `sort` brings equal keys together and `uniq -d` prints each key that appears more than once. A real consumer does the same check against a store of the ids it has handled.

## A durable producer, written down

The settings that matter, in one file. Most are already the defaults; writing them down makes a later change visible in review and makes a conflict fail at startup:

```properties
# wait for every in-sync replica; with min.insync.replicas=2 on the topic, at least two copies
acks=all
# drop the producer's own retried duplicates and keep order; fail at startup on a conflict
enable.idempotence=true
# how long the application can wait before it hears about a failure;
# leave retries at its default and let this bound them
delivery.timeout.ms=120000
# up to 5 requests in flight keeps order with idempotence; more is refused
max.in.flight.requests.per.connection=5
```

The console producer is the exception to "already the defaults": it sets `retries` to 3 itself, so a file meant to make it behave like an application's producer also needs `retries=2147483647` (the second lesson).

And on the topic, set by whoever owns it: `--replication-factor 3 --config min.insync.replicas=2`, with `unclean.leader.election.enable` left false. The producer cannot set these, and without them `acks=all` means less than it says.

What this does not cover: application resends, restarts, two writers, and consumers. Those need a business key, transactions, or an idempotent consumer.

## How others do it

Every system that accepts writes over a network faces the same two questions: when does the publisher hear "safe", and what happens when it sends the same thing twice? The products below answer from their own documentation; Part 9 runs RabbitMQ, NATS JetStream and Redpanda beside Kafka.

| Product | The publisher is told "safe" when | Duplicates from a publisher's retry | Notes |
| --- | --- | --- | --- |
| **Kafka** | `acks=all`: every in-sync replica has it in memory; `min.insync.replicas` sets the floor | dropped by the idempotent producer within one producer session and partition; a business key for the rest | no `fsync` before the ack; durability from copies |
| **RabbitMQ**, quorum queue | a publisher confirm (`basic.ack`), sent once "a quorum" of the queue's replicas (3 by default) have accepted it | not deduplicated; the consumer must be idempotent | confirms are per channel, opted into with `confirm.select` |
| **RabbitMQ**, stream | a publish confirm after the stream's replicas have it | deduplicated by producer name plus publishing id | the log-shaped queue type ([[rabbitmq-compared]]) |
| **NATS JetStream** | the `PubAck` reply, once the stream has stored it | dropped when the publish carries the same `Nats-Msg-Id` within the stream's duplicate window, 2 minutes by default; the `PubAck` says `duplicate: true` | core NATS without JetStream is at most once |
| **Redpanda** (vendor docs) | `acks=all`: a majority of replicas (Raft) have it, each flushed with `fsync` | Kafka's idempotent producer, on by default | write caching relaxes `acks=all` to "acknowledged on a majority" without waiting for `fsync` |
| **Pulsar** | the broker's send receipt, after BookKeeper has stored it | dropped when deduplication is on for the namespace or topic, by producer name and sequence id; off by default | the client needs a fixed producer name and no send timeout |
| **Redis Streams** | the `XADD` reply; replication to replicas is asynchronous unless `WAIT` is used | dropped with `IDMP` or `IDMPAUTO` since Redis 8.6 (the Redis course) | memory first; durability from AOF settings |
| **Kinesis Data Streams** | the `PutRecord` response | not deduplicated: a retried record gets a new sequence number; AWS says to embed a primary key and drop repeats when processing | |
| **SQS FIFO** | the `SendMessage` response | dropped when the `MessageDeduplicationId` (or a hash of the body, with content-based deduplication) repeats within 5 minutes | standard queues may deliver duplicates |
| **Azure Service Bus** | the send's completion | dropped when the `MessageId` repeats within the duplicate detection window, 10 minutes by default (20 seconds to 7 days); Standard and Premium tiers | the duplicate is reported as accepted and discarded |

What the table shows:

- **Most acknowledge after replication, and the quorum-based systems count a majority.** Redis is the exception, replicating after it answers unless the client asks with `WAIT`. RabbitMQ quorum queues, NATS JetStream clusters and Redpanda wait for a majority of a Raft group. Kafka waits for the ISR, which can be all replicas or, if followers fall out, fewer, so it adds `min.insync.replicas` to put a floor under it. A three-replica Raft group and a Kafka topic with three replicas and a minimum of 2 survive the same single failure.
- **The flush differs.** Redpanda (by its own docs) flushes before acknowledging `acks=all`; Kafka relies on copies in several page caches. Redpanda's write caching moves it to Kafka's position, by choice.
- **Kafka's deduplication is automatic but narrow; the others are explicit but wider.** Kafka needs no message id from the application and catches every retry the client makes, but not a resend from a new producer. NATS, SQS FIFO and Service Bus deduplicate by an id the application chooses, so a restarted application that resends with the same id is caught too, within a time window. Pulsar sits between, keyed by producer name, so a restarted producer with the same name is caught.

When you would pick each, for this concern:

- **Kafka** when the producer's own retries are the main risk and a business key handles the rest, or when transactions between Kafka topics are needed.
- **RabbitMQ quorum queues** when you want per-message confirms on a work queue and consumers that are idempotent anyway.
- **NATS JetStream** when an application-chosen message id should catch resends after a restart, with a light server.
- **Redpanda** when you want the Kafka API with a flush before every `acks=all` acknowledgement, weighing the vendor's claims as vendor claims.
- **Pulsar** when broker-side deduplication across producer restarts matters and a named producer per source fits.
- **SQS FIFO or Service Bus** when a managed queue with a deduplication id is enough and the throughput limits fit.
- **Kinesis** when you are on AWS, want a stream rather than a queue, and will deduplicate downstream.

```mistakes
- **Calling the default producer "exactly once".** It is exactly once per partition within one producer session; a restart or a resend can still duplicate.
- **Leaving `min.insync.replicas` at 1 and trusting `acks=all`.** One copy can be all there is.
- **Exiting without `flush()` or checking callbacks.** The producer may have lost records the program never heard about.
- **Resending a failed record and expecting Kafka to deduplicate it.** It is a new record to the broker; carry a business key.
- **Comparing "acks" across products as if they meant the same thing.** Check what each waits for: a majority, the ISR, an `fsync`, or nothing.
```

## Practice

```quiz
id: ds-atmost
question: Which producer settings give at-most-once delivery?
options:
  - text: acks=0
    correct: true
  - text: retries=0 with idempotence off
    correct: true
  - acks=all with idempotence on
  - acks=all with min.insync.replicas=2
explain: Without an answer or without a retry, a failure is a loss and never a duplicate.
```

```quiz
id: ds-loss
question: A producer uses acks=all and idempotence. The topic has three replicas and min.insync.replicas=1. How can an acknowledged record be lost?
options:
  - It cannot
  - text: The ISR shrinks to the leader, the record is acknowledged with one copy, and the leader's disk fails
    correct: true
  - A consumer reads it twice
  - The producer retries it
explain: With a minimum of 1, acks=all can mean one copy.
```

```quiz
id: ds-dup-source
question: Which of these can still write a duplicate when the idempotent producer is on?
options:
  - text: The application resends a record after send() reported a TimeoutException
    correct: true
  - text: The application restarts and resends work it may already have sent
    correct: true
  - The producer retries a batch after a lost answer
  - text: Two instances of a job run the same task
    correct: true
explain: Only the producer's own retries within one session are deduplicated.
```

```quiz
id: ds-nats
question: How does NATS JetStream catch a publish that is sent twice?
options:
  - By the producer id and sequence number, like Kafka
  - text: By a Nats-Msg-Id header that repeats within the stream's duplicate window, 2 minutes by default
    correct: true
  - It does not; consumers must deduplicate
  - By hashing every message forever
explain: Because the id is the application's, a restarted publisher that reuses it is caught too.
```

```quiz
id: ds-redpanda
question: According to Redpanda's documentation, what does it do before acknowledging an acks=all write, unless write caching is on?
options:
  - Nothing beyond the leader's write
  - text: Waits for a majority of replicas, each having flushed it with fsync
    correct: true
  - Waits for every replica, without fsync
  - Writes it to object storage
explain: Kafka acknowledges from the ISR's page cache; write caching makes Redpanda do the same.
```

```task
id: ds-find-dups
title: Find the resent events
goal: |
  An application wrote sign-up events to the topic `signups`, keyed by user id, then restarted and sent some of them again. Write every key that appears more than once, in sorted order, one per line, to `~/lab/delivery/dups.txt`.
setup: |
  @include shared/topics.sh
  fresh_topic signups --partitions 1
  rm -f /home/learner/lab/delivery/dups.txt
  printf 'u1:ada\nu2:grace\nu3:linus\nu4:barbara\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic signups --reader-property parse.key=true --reader-property key.separator=: >/dev/null 2>&1
  printf 'u3:linus\nu4:barbara\nu5:edsger\nu6:frances\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic signups --reader-property parse.key=true --reader-property key.separator=: >/dev/null 2>&1
folder: /home/learner/lab/delivery
hints:
  - "`kcat -b localhost:9092 -C -t signups -o beginning -e -q -f '%k\\n'` prints the keys."
  - "`sort | uniq -d` keeps the ones that repeat."
checks:
  - name: dups.txt lists the resent keys
    run: cat /home/learner/lab/delivery/dups.txt
    expect: |
      u3
      u4
solution: |
  kcat -b localhost:9092 -C -t signups -o beginning -e -q -f '%k\n' | sort | uniq -d > ~/lab/delivery/dups.txt
```

```task
id: ds-durable
title: Write down a durable producer
goal: |
  Write `~/lab/delivery/durable.properties` for a producer that waits for every in-sync replica, fails at startup if anything would turn idempotence off, and gives up on a record, reporting the failure, 60 seconds after `send()`. Then use it to send the line `ok` to the topic `durable-check` with the console producer.
setup: |
  @include shared/topics.sh
  fresh_topic durable-check --partitions 1
  rm -f /home/learner/lab/delivery/durable.properties
folder: /home/learner/lab/delivery
hints:
  - "Three lines: `acks`, `enable.idempotence` and `delivery.timeout.ms` (in milliseconds)."
  - "`--command-config ~/lab/delivery/durable.properties`"
checks:
  - name: the file sets the three settings
    run: grep -E '^(acks|enable\.idempotence|delivery\.timeout\.ms)=' /home/learner/lab/delivery/durable.properties | sort
    match: 'acks=(all|-1)\ndelivery\.timeout\.ms=60000\nenable\.idempotence=true'
  - name: durable-check holds the record from an idempotent producer
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/durable-check-0/00000000000000000000.log 2>/dev/null | grep '^baseOffset' | grep -o 'count: [0-9]* baseSequence: 0' | head -1
    expect: "count: 1 baseSequence: 0"
    within: 20
solution: |
  printf 'acks=all\nenable.idempotence=true\ndelivery.timeout.ms=60000\n' > ~/lab/delivery/durable.properties
  printf 'ok\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic durable-check --command-config ~/lab/delivery/durable.properties
```
