---
id: what-exactly-once-covers
title: What exactly-once covers
summary: "Kafka's exactly-once is a precise promise: a Kafka-to-Kafka read-process-write loop, with read_committed readers, writes each input's effect once. Everything outside that loop, an email, a database row, an HTTP request that produced the input, gets at-least-once and needs idempotence of its own: an outbox, offsets stored with the output, or a consumer that ignores repeats. Then read what Jepsen's analyses found in Kafka's transaction protocol, fairly, and compare how RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis and the cloud services handle the same problem."
minutes: 40
objectives:
  - State the scope of Kafka's exactly-once semantics and the conditions it needs
  - Name the cases it does not cover, and the pattern for each (outbox, offsets with the output, idempotent consumers)
  - Build an idempotent consumer that applies each record once despite duplicates in the topic
  - Summarise Jepsen's findings on Kafka's transaction protocol from the Redpanda 21.10.1 and Bufstream 0.1.0 analyses, and what Kafka 4.0 changed
  - Compare transactions and deduplication across RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis Streams and the cloud services
sources:
  - title: "Design: message delivery semantics"
    url: https://kafka.apache.org/44/design/design/#message-delivery-semantics
  - title: "Design: using transactions"
    url: https://kafka.apache.org/44/design/design/#using-transactions
  - title: "Jepsen: Redpanda 21.10.1"
    url: https://jepsen.io/analyses/redpanda-21.10.1
  - title: "Jepsen: Bufstream 0.1.0"
    url: https://jepsen.io/analyses/bufstream-0.1.0
  - title: "KIP-890: Transactions Server-Side Defense"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-890:+Transactions+Server-Side+Defense
  - title: "RabbitMQ: consumer acknowledgements and publisher confirms"
    url: https://www.rabbitmq.com/docs/confirms
  - title: "RabbitMQ: streams (deduplication)"
    url: https://www.rabbitmq.com/docs/streams
  - title: "NATS JetStream: publishing (avoiding duplicate writes)"
    url: https://docs.nats.io/learn/jetstream/publishing
  - title: "NATS JetStream: delivery and acknowledgment (double ack)"
    url: https://docs.nats.io/learn/jetstream/delivery-and-acknowledgment
  - title: "NATS JetStream: advanced publishing (atomic batch)"
    url: https://docs.nats.io/learn/jetstream/advanced-publishing
  - title: "Redpanda: transactions (vendor docs)"
    url: https://docs.redpanda.com/current/develop/transactions/
  - title: "Pulsar: what are transactions?"
    url: https://pulsar.apache.org/docs/next/txn-what/
  - title: "Redis: transactions"
    url: https://redis.io/docs/latest/develop/using-commands/transactions/
  - title: "Kinesis Data Streams: handle duplicate records"
    url: https://docs.aws.amazon.com/streams/latest/dev/kinesis-record-processor-duplicates.html
  - title: "Amazon SQS: exactly-once processing (FIFO)"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/FIFO-queues-exactly-once-processing.html
  - title: "Google Cloud Pub/Sub: exactly-once delivery"
    url: https://docs.cloud.google.com/pubsub/docs/exactly-once-delivery
  - title: "Azure Event Hubs: Kafka transactions"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/apache-kafka-transactions
  - title: "Azure Service Bus: transactions"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-transactions
---

## The promise, exactly

The design page draws the line: "Kafka supports exactly-once delivery in Kafka Streams, and the transactional producer and the consumer using read-committed isolation level can be used generally to provide exactly-once delivery when reading, processing and writing data on Kafka topics. Exactly-once delivery for other destination systems generally requires cooperation with such systems, but Kafka provides the primitives which makes implementing this feasible (see also Kafka Connect). Otherwise, Kafka guarantees at-least-once delivery by default" ([message delivery semantics](https://kafka.apache.org/44/design/design/#message-delivery-semantics)).

Spelled out, the promise holds when all of these are true:

1. **The input is a Kafka topic** and the position in it is a consumer group's committed offset.
2. **The output is Kafka topics**, written by a producer with a stable `transactional.id`.
3. **The offsets are committed inside the transaction**, with `sendOffsetsToTransaction(..., consumer.groupMetadata())`, and the consumer has `enable.auto.commit=false`.
4. **After an abort, the consumer is rewound** to the committed offsets, or recreated.
5. **Every reader of the output uses `read_committed`.**

Kafka Streams with `processing.guarantee=exactly_once_v2` does all five for you, state stores included ([[streams-state-and-windows]]), and the design page calls it "the simplest way to get exactly-once semantics from Kafka" ([using transactions](https://kafka.apache.org/44/design/design/#using-transactions)).

## What it does not cover

**Side effects.** Anything the loop does outside Kafka runs once per attempt. The copier in the fourth lesson made 30 committed copies and, in a typical run with random aborts, five more for each aborted transaction: with three aborts, had each attempt sent an email, 45 emails would have gone out for 30 orders. Commit and abort change what Kafka readers see; they cannot unsend anything.

**The edges of the pipeline.** The first producer, the one that turns an HTTP request or a database change into a record, has no Kafka input offset to commit. If its caller retries the request, it produces the record again, and idempotence does not help, as the first lesson showed. The last consumer, the one that writes to a database or calls an API, has no Kafka output to put in a transaction.

**Readers at `read_uncommitted`**, and readers that read only some of a transaction's partitions: atomicity is about what is eventually visible across all of them.

For each gap there is a pattern:

| Gap | Pattern | Where |
| --- | --- | --- |
| a service must change its database and publish an event | **transactional outbox**: write the event to an outbox table in the same database transaction, and let change data capture publish it | [[change-data-capture]] |
| a sink writes to a store that has transactions | **offsets with the output**: store the consumer's position in the same store, in the same transaction, and start from it. "This can be handled more simply and generally by letting the consumer store its offset in the same place as its output" ([design](https://kafka.apache.org/44/design/design/#message-delivery-semantics)) | [[kafka-connect]] |
| any consumer with an external effect | **idempotent consumer**: give each record a unique ID, and make applying it twice the same as once, an upsert by key or a table of IDs already seen | [[consumer-patterns]] |
| the first producer, behind a retrying caller | **an idempotency key** from the caller, turned into the record key and deduplicated downstream | [[consumer-patterns]] |

The design page says when the last one is enough on its own: "In many cases messages have a primary key and so the updates are idempotent (receiving the same message twice just overwrites a record with another copy of itself)."

## An idempotent consumer in one line

A topic with duplicates, as an at-least-once producer leaves it: payments keyed by their ID, two of them written twice. Applying them by key, and keeping the last value per key, is idempotent: the result is the same however many copies arrive.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic pays --partitions 1
Created topic pays.

$ printf 'pay-1:10\npay-2:25\npay-1:10\npay-3:7\npay-2:25\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic pays --reader-property parse.key=true --reader-property key.separator=:

$ mkdir -p ~/lab/txn && kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic pays --from-beginning --timeout-ms 5000 --formatter-property print.key=true --formatter-property key.separator=: 2>/dev/null | sort -t: -k1,1 -u > ~/lab/txn/ledger.txt

$ cat ~/lab/txn/ledger.txt
pay-1:10
pay-2:25
pay-3:7
```

- **`--reader-property parse.key=true --reader-property key.separator=:`** on the producer: split each input line at the first `:` into the record's key and value, so `pay-1` is the key and `10` the value.
- **`--formatter-property print.key=true --formatter-property key.separator=:`** on the consumer: print each record as `key:value` again. Use these 4.2 names: the old `--property` would also print a deprecation notice on standard output, and the pipe would carry it into `ledger.txt` as a line of the ledger.
- **`2>/dev/null`**: keep the consumer's notice and its timeout lines out of the pipe; they go to standard error.
- **`sort -t: -k1,1 -u`**: split lines at `:`, sort by the first field, the payment ID, and keep one line per ID. It stands in for an upsert keyed by payment ID. Run the whole command again and `ledger.txt` is the same; that is the property that matters, more than how many times a record arrives.

A real consumer does this with a primary key in its database, `INSERT ... ON CONFLICT DO NOTHING`, or a set of processed IDs kept as long as a duplicate can arrive.

## What Jepsen found

Jepsen, Kyle Kingsbury's distributed-systems testing project, has tested two Kafka-compatible systems with the Java Kafka client and, along the way, reported on Kafka's transaction protocol itself. The findings below are about Kafka, not only the system under test.

**Redpanda 21.10.1** (2022, Kafka 3.0.0 also tested) ([analysis](https://jepsen.io/analyses/redpanda-21.10.1)):

- **Transactions interleave their writes.** "Kafka chooses to add writes to the log immediately as each request in a transaction occurs, and to preserve performance, does not lock partitions for the duration of a transaction's writes." Two transactions writing to the same partitions can have their records mixed. Jepsen reported this as a possible write cycle (G0), noting that "both Kafka 3.0.0 and Redpanda exhibit similar write-interleaving behavior. This behavior is a consequence of the transactional protocol itself". Redpanda argued each offset is its own object, so there is no write conflict at all, and Jepsen found "Both of these views seem defensible". This is a property of the design, not a bug that was fixed.
- **The semantics were under-documented**: what `transactional.id` means, what isolation `read_committed` gives beyond hiding aborted records. Most of the other findings, aborted reads and lost writes among them, were Redpanda bugs, fixed in later Redpanda releases.

**Bufstream 0.1.0** (2024, Java client 3.8.0) ([analysis](https://jepsen.io/analyses/bufstream-0.1.0)), in its section on Kafka itself:

- **No authoritative transaction documentation** (KAFKA-17671): "Kafka's official documentation says almost nothing about transactions, leaving users to piece together behavior from a maze of vague, confusing, and contradictory sources."
- **Consumers do not rewind on abort** (KAFKA-17582): the Kafka team confirmed this is intended and users must rewind by hand. The 4.4 design page now says so, as the first lesson quoted.
- **A misleading error** (KIP-588): a transaction timeout surfaced as `ProducerFencedException`, as the third lesson noted.
- **Aborted reads, lost writes and torn transactions** (KAFKA-17754), seen with Kafka itself under process pauses. The cause: "There is no sequence number to order requests from the same client. There is no concept of a transaction number. When a server receives a commit (or abort) message, it has no way to know what transaction the client intended to commit." A delayed commit or produce from one transaction could act on the next. Jepsen reports that "Kafka's engineers believe KIP-890, which was motivated by hanging transactions in Kafka, will likely fix the problem", and KIP-890 is exactly that fix: an epoch per transaction, so each transaction is uniquely identified and late requests are refused ([KIP-890](https://cwiki.apache.org/confluence/display/KAFKA/KIP-890:+Transactions+Server-Side+Defense)).
- **Cycles at `read_committed`**: in Kafka, Redpanda and Bufstream, write cycles (G0) and a form of G1c, transactions linked by a write-write dependency, both with normal operation.

A fair reading. The interleaving and the weak isolation are the design: Kafka transactions give atomic visibility of a group of writes and offsets, not serializable isolation between transactions, and you should not build logic that needs two concurrent transactions ordered as units. The torn-transaction protocol flaw was real in the 3.x clients Jepsen tested; Kafka 4.0's epoch-per-transaction protocol, on by default with 4.x clients, targets it directly, and this course found no published Jepsen re-test of 4.x to confirm or refute the fix. In practice: use 4.x clients and brokers, one poll per transaction as the copier does, rewind or recreate after every abort, keep `read_committed` downstream, and make the consumers at the edges idempotent anyway.

## How others do it

The same two problems, writing a group of messages atomically and consuming and producing without duplicates, across the other systems. Product claims are from each one's own documentation; Redpanda's are vendor docs about a Kafka-compatible product.

| System | Atomic group of writes | Consume and produce atomically | Duplicate protection | Exactly-once, in its own words |
| --- | --- | --- | --- | --- |
| Kafka | transactions across partitions and topics | yes: offsets in the transaction | idempotent producer; `transactional.id` across restarts | Kafka-to-Kafka with `read_committed` |
| Redpanda | the Kafka transaction API, `enable_transactions` true by default | yes, the same API | the same | the same scope, with caveats listed in its docs |
| RabbitMQ (AMQP 0-9-1) | channel transactions, which "decrease throughput by a factor of 250"; publisher confirms instead | no | none in the broker for queues; streams deduplicate by producer name and publishing ID | streams: "effectively-once", using the source offset as the publishing ID |
| NATS JetStream | atomic batch (server 2.12): up to 1,000 messages to one stream, all or nothing | no | `Nats-Msg-Id` within the stream's duplicate window, two minutes by default; double ack on the consumer | deduplication plus double ack, within the window |
| Pulsar | transactions: messages to several topics | yes: acknowledgements across subscriptions are in the transaction | producer deduplication | consume-process-produce exactly once with transactions |
| Redis Streams | `MULTI`/`EXEC` on one server, no rollback | `XACK` and `XADD` in one `MULTI`, on one server | `XADD` idempotent IDs (the Redis course) | none claimed |
| Kinesis Data Streams | none; `PutRecords` can partly fail | no | none: "embed a primary key within the record to remove duplicates later" | none; at-least-once |
| Amazon SQS FIFO | none | no | deduplication ID within a 5-minute interval | "exactly-once processing" within that interval |
| Google Pub/Sub | none | no | exactly-once delivery on pull subscriptions, same region | no redelivery after a successful ack; publish-side duplicates still possible |
| Azure Event Hubs | the Kafka transaction API, public preview, Premium and Dedicated tiers | yes, through the Kafka API | the Kafka idempotent producer | as Kafka's, in preview |
| Azure Service Bus | transactions over one entity; not in the Basic tier | yes: complete and send via a transfer queue, one atomic operation | duplicate detection | atomic receive-and-forward inside Service Bus |

What the rows say:

- **RabbitMQ** has AMQP transactions, but its own docs steer away from them: "transactions are unnecessarily heavyweight and decrease throughput by a factor of 250", so publisher confirms are the normal tool ([confirms](https://www.rabbitmq.com/docs/confirms)), with at-least-once delivery and idempotent consumers. Its streams add producer-side deduplication: "The broker will filter out any outbound message with a publishing ID less than or equal to this limit", and the docs call the read-process-write loop built on it "effectively-once (what other systems call exactly-once)" ([streams](https://www.rabbitmq.com/docs/streams)). Deduplication is not on by default in the clients.
- **NATS JetStream** solves the two ends separately. A publisher tags each message with `Nats-Msg-Id` and "The server refuses to store the same ID twice within the stream's duplicate-tracking window" ([publishing](https://docs.nats.io/learn/jetstream/publishing)); a consumer that cannot be idempotent uses a **double ack**, which "closes that window" of a lost ack at the cost of "a round-trip per message" ([delivery and acknowledgment](https://docs.nats.io/learn/jetstream/delivery-and-acknowledgment)). An atomic batch commits a group to one stream all or nothing ([advanced publishing](https://docs.nats.io/learn/jetstream/advanced-publishing)), but there is no transaction that spans a consumer's ack and a publish.
- **Redpanda** implements Kafka's protocol, so this module applies: "By default, the `enable_transactions` cluster configuration property is set to true", and its docs list limits Kafka does not have, such as a cap on concurrent transactions per coordinator, and that atomicity is not guaranteed during its remote recovery ([Redpanda docs](https://docs.redpanda.com/current/develop/transactions/), vendor source). Jepsen's 2022 analysis is about an old version; [[redpanda-compared]] runs a current one.
- **Pulsar** is the closest to Kafka's model, and goes a step further on the consumer side, since Pulsar acknowledges messages instead of committing offsets: "Acknowledgments across multiple subscriptions are atomic", and its consumers read only committed messages ([Pulsar transactions](https://pulsar.apache.org/docs/next/txn-what/)).
- **Redis** transactions are atomic and isolated on one server, "A request sent by another client will never be served in the middle of the execution of a Redis Transaction", but "Redis does not support rollbacks" ([Redis transactions](https://redis.io/docs/latest/develop/using-commands/transactions/)). Because Redis Streams keep the consumer group's state on the same server, `XACK` of the input and `XADD` of the output in one `MULTI` is a small consume-and-produce transaction, as long as both streams live on one node.
- **Kinesis** promises at-least-once and leaves deduplication to the application: "Your application must anticipate and appropriately handle processing individual records multiple times" ([Kinesis](https://docs.aws.amazon.com/streams/latest/dev/kinesis-record-processor-duplicates.html)).
- **SQS FIFO** deduplicates sends: "If you retry the SendMessage action within the 5-minute deduplication interval, Amazon SQS doesn't introduce any duplicates into the queue" ([SQS](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/FIFO-queues-exactly-once-processing.html)); processing is still once per receive, so the consumer's side effects need care.
- **Pub/Sub** exactly-once delivery means no redelivery after an acknowledgement succeeds, on pull subscriptions only, and "only applies when subscribers connect to the service in the same region"; "A subscription might receive multiple copies of the same message due to publish side duplicates" ([Pub/Sub](https://docs.cloud.google.com/pubsub/docs/exactly-once-delivery)).
- **Event Hubs** accepts Kafka's transactional API, "currently in Public preview in Premium, and Dedicated tier", and aborts a transaction after 15 minutes by default, like Kafka's maximum ([Event Hubs](https://learn.microsoft.com/en-us/azure/event-hubs/apache-kafka-transactions)).
- **Service Bus** has transactions in the classic broker sense, Send, Complete, Abandon, Deadletter, Defer and Renew lock in one scope, with "send via" to receive from one queue and send to another atomically; a transaction "times out after 2 minutes", and the docs warn that databases the handler calls "don't automatically enlist" ([Service Bus](https://learn.microsoft.com/en-us/azure/service-bus-messaging/service-bus-transactions)).

When you would pick each, for this problem:

- **Kafka, or Redpanda**, for stream processing where outputs and positions must move together, with Kafka Streams or the transactional loop, and idempotent sinks at the edges.
- **Pulsar** for the same model with per-message acknowledgements inside the transaction.
- **Azure Service Bus** for classic transactional messaging, a receive, a complete and a forward as one unit, inside one Azure namespace.
- **NATS JetStream** when deduplicated publishes and acknowledged consumption are enough, with all-or-nothing batches to one stream.
- **RabbitMQ, Kinesis, SQS or Pub/Sub** when at-least-once plus idempotent consumers is the design, with SQS FIFO or Pub/Sub's exactly-once delivery narrowing the duplicates inside their windows.
- **Redis Streams** for a small pipeline on one node, where `MULTI` around `XACK` and `XADD` is enough.

```mistakes
- **Calling a pipeline exactly-once because one stage uses transactions.** The first producer and the last consumer usually are not inside any transaction.
- **Sending emails or calling APIs inside the transactional loop.** They run once per attempt; do them from a read_committed consumer that is idempotent.
- **Relying on transaction isolation between concurrent transactions.** Their writes interleave; Kafka promises atomic visibility, not serializability.
- **Taking a vendor's "exactly-once" at its word.** Read the scope: a window, a region, a subscription type, or Kafka-to-Kafka only.
```

## Practice

```quiz
id: eo-scope
question: Which pipeline does Kafka's exactly-once cover end to end?
options:
  - An HTTP handler that produces a record per request
  - A consumer that reads a topic and inserts rows into PostgreSQL
  - text: A consumer that reads a topic and writes results to another topic with a transactional producer, read downstream with read_committed
    correct: true
  - Any pipeline whose producers have enable.idempotence=true
explain: Kafka-to-Kafka read-process-write; the others need idempotence or cooperation from the other system.
```

```quiz
id: eo-email
question: A transactional loop sends a confirmation email for each order and its transactions sometimes abort and retry. What happens to the emails?
options:
  - Aborted transactions recall them
  - text: Each attempt sends them, so some orders get several emails
    correct: true
  - Kafka buffers them until the commit
  - read_committed consumers hide the duplicates from the customer
explain: Only Kafka writes are in the transaction.
```

```quiz
id: eo-outbox
question: A service must update its PostgreSQL database and publish an event, never one without the other. Which pattern fits?
options:
  - A Kafka transaction around the SQL update
  - text: "A transactional outbox: write the event to an outbox table in the same database transaction, and publish it with change data capture"
    correct: true
  - A read_committed consumer
  - Two-phase commit through the consumer group
explain: The database transaction makes both writes atomic; CDC publishes from the outbox.
```

```quiz
id: eo-jepsen-g0
question: What did Jepsen's Redpanda analysis report about Kafka's own transaction protocol?
options:
  - That aborted transactions always commit
  - text: That concurrent transactions' writes interleave in the log, a consequence of the protocol, under-documented, and defensible either way
    correct: true
  - That read_committed returns aborted records in Kafka 3.0
  - That transactions do not work across partitions
explain: The aborted reads found there were Redpanda bugs; the interleaving is Kafka's design.
```

```quiz
id: eo-jepsen-890
question: Jepsen's Bufstream analysis found torn transactions caused by Kafka's protocol having no transaction number. What in Kafka 4.0 targets this?
options:
  - Share groups
  - The new consumer rebalance protocol
  - text: KIP-890's epoch bump on every transaction, so each transaction is uniquely identified and late requests are refused
    correct: true
  - Eligible leader replicas
explain: Jepsen reported that Kafka's engineers expected KIP-890 to fix it.
```

```quiz
id: eo-others
question: Which of these offers a transaction that atomically acknowledges input and publishes output, inside the broker?
options:
  - text: Pulsar transactions
    correct: true
  - text: Azure Service Bus send-via
    correct: true
  - Amazon SQS FIFO
  - Kinesis Data Streams
explain: SQS FIFO deduplicates sends within 5 minutes; Kinesis leaves deduplication to the application.
```

```task
id: eo-idempotent
title: Apply each payment once
goal: |
  The topic `eo-pays` holds payments keyed by payment ID, `pay-<n>`, with values in cents, written by an at-least-once producer, so some appear twice. Write `~/lab/txn/applied.txt`, one `id:amount` line per payment ID, sorted by ID, so that running your command again leaves the file unchanged.
setup: |
  @include shared/txn.sh
  mkdir -p /home/learner/lab/txn
  rm -f /home/learner/lab/txn/applied.txt
  fresh_topic eo-pays --partitions 1
  printf 'pay-4:120\npay-5:80\npay-4:120\npay-6:15\npay-5:80\npay-7:300\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic eo-pays --reader-property parse.key=true --reader-property key.separator=:
hints:
  - "`--formatter-property print.key=true --formatter-property key.separator=:` prints `id:amount`. Use `--formatter-property`, not the deprecated `--property`, whose notice goes to standard output and would land in the file."
  - "`sort -t: -k1,1 -u` keeps one line per ID."
checks:
  - name: applied.txt has each payment once
    run: cat /home/learner/lab/txn/applied.txt
    expect: |
      pay-4:120
      pay-5:80
      pay-6:15
      pay-7:300
solution: |
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic eo-pays --from-beginning --timeout-ms 15000 --formatter-property print.key=true --formatter-property key.separator=: 2>/dev/null | sort -t: -k1,1 -u > ~/lab/txn/applied.txt
```
