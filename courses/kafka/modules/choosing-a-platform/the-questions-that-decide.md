---
id: the-questions-that-decide
title: The questions that decide
summary: "Eight modules of this part compared Kafka with RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis Streams, the cloud services and the diskless designs. The choice between them comes down to nine questions about the workload, asked in an order where each one rules out a family of products. This lesson asks them one at a time, answers the first and the third on the node with a RabbitMQ queue beside a Kafka topic, reads the licences that ship on the node, and writes a requirements sheet for a workload in a fixed vocabulary."
minutes: 35
objectives:
  - Name the nine questions that decide between messaging and streaming platforms, and the products each one separates
  - Show on the node that a RabbitMQ queue cannot replay and a Kafka topic can, and that a Kafka topic feeds two groups from one copy
  - Read the licences of the software on the node, and say which licence each product of this part is under
  - Write a workload's answers to the nine questions as a requirements sheet
sources:
  - title: "Apache Kafka 4.4: Use cases"
    url: https://kafka.apache.org/44/getting-started/uses/
  - title: "Apache Kafka 4.4: Design (message delivery semantics, transactions)"
    url: https://kafka.apache.org/44/design/design/
  - title: "Apache Kafka 4.4: Tiered storage"
    url: https://kafka.apache.org/44/operations/tiered-storage/
  - title: "RabbitMQ: quorum queues"
    url: https://www.rabbitmq.com/docs/quorum-queues
  - title: "Redis: licenses"
    url: https://redis.io/legal/licenses/
  - title: "Redpanda: licensing overview (vendor documentation)"
    url: https://docs.redpanda.com/current/get-started/licensing/overview/
resources:
  - title: "Asynchronous messaging options in Azure"
    url: https://learn.microsoft.com/en-us/azure/architecture/guide/technology-choices/messaging
    kind: guide
    note: Microsoft's own guide to choosing between its messaging services; a vendor writing about its own range, and a good example of asking what a message is before choosing where it goes.
---

## One part, nine questions

This part of the course ran the same jobs on Kafka and on its rivals: [[rabbitmq-compared]], [[nats-jetstream-compared]], [[redpanda-compared]], [[pulsar-and-the-rest]], [[cloud-services-compared]] and [[diskless-kafka]]. Each ended with "when you would pick it". This module puts those answers side by side, so you can make the choice for a new workload and defend it.

The choice is not made by reading feature lists. It is made by asking what the workload needs, in an order where each answer rules out a family of products. Nine questions do it:

| # | Question | What it separates |
| --- | --- | --- |
| 1 | Does anyone need a message again after it was handled? | logs from queues |
| 2 | What is the unit of order? | partitions, groups, sessions and keys from "no order" |
| 3 | How many independent readers does each message have? | one copy read many times from one copy per subscriber |
| 4 | Must the broker route each message by its content? | exchanges, subjects and rules from topics |
| 5 | How much data per second, and for how long? | partitioned logs from single-leader streams, and long retention from capped retention |
| 6 | How long may a write take? | local disks from object storage |
| 7 | Must outputs and input positions commit together? | Kafka transactions from at-least-once with deduplication |
| 8 | Who runs it, and on which cloud? | self-run from managed, and one cloud's services from portable protocols |
| 9 | Which licences may you run? | open-source licences from source-available and commercial ones |

The first lesson of this course, [[what-event-streaming-is]], already gave the short form: Kafka fits many events, many readers, history worth keeping and order per entity. The nine questions are that list made precise, plus the four things it left out: routing, latency, exactly-once and who pays for what.

The rest of this lesson takes them one at a time. Make the lab folder and the module's AMQP client first. It is the same small, standard-library Python client [[rabbitmq-compared]] built, and every lesson of this module builds it again, because each lesson starts with an empty `~/lab`:

```sh runnable
mkdir -p ~/lab/choosing
cat > ~/lab/choosing/amqp.py <<'EOF'
@include shared/amqp.py
EOF
```

Its two commands, as [[rabbitmq-compared]] explained them: `consume QUEUE [--idle S]` reads a queue, prints one line per delivery and acknowledges it, and stops after `S` seconds with nothing to read (its `--timeout-ms`); `publish EXCHANGE ROUTING_KEY BODY... [--confirm]` publishes one message per body. This module's sandbox has the `rabbitmq` add-on, RabbitMQ 4.0.5, beside the Kafka node.

## 1. Replay: after a message is handled, does anyone need it again?

This is the question that splits the landscape in two. A **queue** removes a message once a consumer says it is done; a **log** keeps it until retention removes it, whoever read it. Ask it as concrete questions: will a new service need last month's events? Will a bug fix need yesterday's input reprocessed? Will an auditor ask for the record?

See the difference on the node. Three sign-ups into a RabbitMQ queue, then two readers one after the other:

```console runnable
$ rabbitmqadmin declare queue name=signups
queue declared

$ for m in s-1 s-2 s-3; do rabbitmqadmin publish routing_key=signups payload=$m; done
Message published
Message published
Message published

$ python3 ~/lab/choosing/amqp.py consume signups --idle 2 2>/dev/null | wc -l
3

$ python3 ~/lab/choosing/amqp.py consume signups --idle 2 2>/dev/null | wc -l
0
```

- **`rabbitmqadmin declare queue name=signups`**: a classic queue, durable by default.
- **`rabbitmqadmin publish routing_key=signups payload=$m`**: with no `exchange=`, it publishes to the default exchange, which routes a message to the queue named by its routing key.
- **`amqp.py consume signups --idle 2`**: read and acknowledge every message, stop after 2 seconds with none. `2>/dev/null` hides its summary line, `N delivered`, which goes to stderr; `wc -l` counts the deliveries.

The first reader got all three, and acknowledging them deleted them. The second reader got nothing: there is nothing to replay. The same three records in a Kafka topic, read by two consumer groups:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic signups --partitions 1
Created topic signups.

$ printf 's-1\ns-2\ns-3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic signups

$ for g in mailer analytics; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic signups --group $g --from-beginning --timeout-ms 10000 2>/dev/null | wc -l; done
3
3
```

- **`printf ... | kafka-console-producer.sh`**: one record per line; with a pipe as input the producer prints no prompts.
- **`--group $g --from-beginning`**: each group starts at the earliest offset, since it has no committed offset yet.
- **`--timeout-ms 10000`**: stop after 10 seconds without a record. That is how the tool ends a bounded read, not a failure: it logs `ERROR Error processing message, terminating consumer process` with a `TimeoutException`, then `Processed a total of 3 messages`, and exits. Before its first record it also prints a notice that the KIP-848 consumer rebalance protocol is production-ready; it means the console consumer still uses the classic group protocol unless you set `group.protocol=consumer` ([[rebalancing]] covered both). All of that goes to stderr, so `2>/dev/null` hides it and `wc -l` counts only the records.

Both groups read all three, from one stored copy. And either can go back. Move the `analytics` group to the start, as a bug fix would:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group analytics --topic signups --reset-offsets --to-earliest --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
analytics       signups         0          0

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic signups --group analytics --timeout-ms 10000 2>/dev/null | wc -l
3
```

`--reset-offsets --to-earliest --execute` set the group's committed offset on partition 0 to 0 ([[consumer-groups]]); the group must have no active members, which it has not, since the last consumer exited. The second read, without `--from-beginning`, starts from that committed offset and gets all three again.

**If the answer is no**, a queue is the natural home: RabbitMQ queues, SQS, Service Bus queues, a NATS JetStream work-queue stream, Pulsar's shared subscriptions, or a Kafka share group if the jobs are already in Kafka. **If yes**, a log: Kafka and the products that speak its protocol, Kinesis, Event Hubs, Pulsar with retention, RabbitMQ streams, JetStream streams. Most of the other questions then choose within the family.

## 2. The unit of order

Ask: which messages must be handled in the order they were sent? The answer is almost never "all of them". It is usually "the events of one entity": one account, one order, one device, one session.

| Unit of order | Where it exists | Shown in |
| --- | --- | --- |
| none | SQS standard, a RabbitMQ queue with several consumers, a share group, Pulsar shared | [[share-groups]], [[rabbitmq-compared]] |
| per key, many workers | a Kafka partition per key in a consumer group, Pulsar key_shared, SQS FIFO message groups, Service Bus sessions | [[topics-partitions-and-offsets]], [[pulsar-and-the-rest]], [[cloud-services-compared]] |
| per stream | one JetStream stream sequence, one RabbitMQ stream, one Redis stream | [[nats-jetstream-compared]], [[pulsar-and-the-rest]] |
| everything | one partition, one consumer at a time | [[topic-design]] |

A total order across everything caps a group at one reader. If the workload truly needs both a total order and many parallel readers, the requirement needs rethinking, not a different broker ([[what-event-streaming-is]]).

## 3. Fan-out: how many independent readers?

Ask: how many separate applications, each at its own pace, need every message? The node showed Kafka's answer: one copy, a committed offset per group. A queue's answer is one copy per subscriber: a RabbitMQ fanout or topic exchange copies the message into each bound queue, SNS sends a copy to each subscribed SQS queue, and each copy is deleted on its own. Pub/Sub and Service Bus topics keep a copy per subscription too ([[cloud-services-compared]]).

One reader, or a handful known in advance, works well either way. Many readers, some not built yet, favour a log: a new reader is a new group that starts from the earliest offset, and the producer never hears of it.

## 4. Per-message routing: must the broker decide where each message goes?

Ask: do consumers want a subset chosen by the message's content, and must that choice change without touching the producers? RabbitMQ's exchanges route by key, pattern and header ([[rabbitmq-compared]]); NATS subjects with `*` and `>` filter on the server ([[nats-jetstream-compared]]); Service Bus subscriptions filter with SQL rules, EventBridge matches event patterns ([[cloud-services-compared]]).

Kafka routes by topic and partition only. A consumer that wants a subset reads everything and filters, or a stream processor writes the subset to a topic of its own ([[kafka-streams-basics]]). That is fine for a few large, well-known slices, and painful for thousands of fine-grained ones (`orders.<region>.<customer>`), which is where subjects and exchanges win.

## 5. Throughput, and how long the data stays

Two numbers. **Throughput**: messages and megabytes per second at peak, now and in two years. **Retention**: how long any message must stay readable.

Throughput: a Kafka topic spreads its partitions over brokers, so adding brokers adds capacity ([[reassignment-and-scaling]]). A JetStream stream, a RabbitMQ stream and a Redis stream each have one leader, so one of them is bounded by one node; each product has its answer (more streams, super streams, more keys), but the default unit does not scale out. Cloud logs sell capacity in units: a Kinesis shard takes 1 MB/s or 1,000 records a second of writes, an Event Hubs throughput unit about the same ([[cloud-services-compared]]).

Retention, from the services' own pages as [[cloud-services-compared]] quoted them:

| Product | Longest retention |
| --- | --- |
| Kafka 4.4 | none: `retention.ms=-1` keeps records with no time limit; tiered storage moves old segments to object storage ([[retention-and-tiered-storage]]) |
| Kinesis Data Streams | 365 days (8760 hours) |
| Azure Event Hubs | 90 days on Premium and Dedicated, 7 on Standard, 1 on Basic |
| Google Pub/Sub | 31 days on a topic or subscription |
| Amazon SQS | 14 days, and no replay at all |
| Redis Streams | what fits in memory, trimmed by count or ID |
| RabbitMQ streams, JetStream streams | what fits on the brokers' disks |

Kafka's tiered storage keeps "completed log segments" in "external storage systems, such as HDFS or S3", behind the same offsets. It needs a RemoteStorageManager plugin, which Kafka does not ship, and it does not support compacted topics ([Tiered storage](https://kafka.apache.org/44/operations/tiered-storage/)).

## 6. The latency budget

Ask: how long may a producer wait for its acknowledgement, and how long may a reader be behind? Milliseconds are the norm for every broker on local disks: classic Kafka, Redpanda, RabbitMQ, NATS. The diskless designs trade that for cost: KIP-1163 aims for "P50 ~500ms P99 ~1-2 sec", and the vendors' figures on S3 Standard are of the same order ([[diskless-kafka]]). The faster diskless variants use single-zone object storage or a disk, and so give back part of what diskless saves.

A payment a user is waiting for has a budget of milliseconds. A clickstream feeding a dashboard, or CDC into a data lake, has seconds.

## 7. Exactly-once

Ask the precise form: must a step's outputs and its position in its input commit together, so that a crash never doubles or loses an effect? Kafka's design page states its scope: the "transactional producer and the consumer using read-committed isolation level can be used generally to provide exactly-once delivery" for reading, processing and writing Kafka topics, and Kafka Streams is "the simplest way to get exactly-once semantics from Kafka" ([Design](https://kafka.apache.org/44/design/design/)). Writing to an external system "generally requires cooperation with such systems": an idempotent sink, or the offset stored in the same place as the output ([[transactions-and-exactly-once]]).

Everywhere else, the honest answer is at-least-once plus deduplication: JetStream's `Nats-Msg-Id` window, SQS FIFO's 5-minute deduplication, Service Bus duplicate detection, Pub/Sub's exactly-once delivery on pull subscriptions ([[delivery-guarantees]], [[nats-jetstream-compared]]). Those stop a retried publish or a redelivery inside a window. They do not commit a processing step's output with its input position.

## 8. The ops team and the cloud

Ask: who carries the pager, and where must the data live? Running Kafka well is everything Part 8 covered: [[security]], [[configuration-and-tuning]], [[monitoring]], [[upgrades-and-features]], [[troubleshooting]]. A team with nobody to do that should not self-run any broker.

- **On one cloud, with no wish to run brokers**: that cloud's queues and logs (SQS, SNS, EventBridge, Kinesis; Pub/Sub; Service Bus, Event Hubs), or a managed Kafka.
- **Managed Kafka** (MSK, Confluent Cloud, Aiven) keeps the Kafka model, but check the version: as of their own pages, MSK stops at Kafka 4.2 and has no share groups on Express brokers ([[cloud-services-compared]]).
- **On your own machines, or across clouds**: self-run, and the Kafka protocol is the most portable choice, since MSK, Confluent Cloud, Aiven, Event Hubs and Redpanda all speak it.

## 9. The licence

Some companies allow only licences approved by the Open Source Initiative for infrastructure; others accept source-available licences, or buy commercial ones. The licences, from the projects' own pages:

| Product | Licence |
| --- | --- |
| Apache Kafka | Apache License 2.0 |
| RabbitMQ | Mozilla Public License 2.0 |
| NATS server and JetStream | Apache License 2.0 |
| Apache Pulsar | Apache License 2.0 |
| Redpanda | Business Source License for the Community Edition; enterprise features under the Redpanda Community License with a key ([[redpanda-compared]]) |
| Redis 8 | "the Redis Source Available License v2 (RSALv2), the Server Side Public License v1 (SSPLv1), and the GNU Affero General Public License v3 (AGPLv3)", one of the three at the user's choice ([Redis licenses](https://redis.io/legal/licenses/)) |
| Cloud services | the provider's terms; nothing to run |

The licence also reaches the pieces around the broker: Confluent Schema Registry is under the Confluent Community License, which is why this course runs Apicurio ([[serialization-and-schemas]]), and Redpanda's Tiered Storage needs its enterprise licence ([[retention-and-tiered-storage]]).

The node carries the licences of what it runs. The Kafka tarball ships its licence at the top of `/opt/kafka`, and the RabbitMQ server ships its own licence files in its directory under `/usr/lib/rabbitmq/lib`:

```console runnable
$ grep -m 2 -E 'Apache License|Version 2.0' /opt/kafka/LICENSE | sed 's/^ *//'
Apache License
Version 2.0, January 2004

$ head -1 /usr/lib/rabbitmq/lib/rabbitmq_server-*/LICENSE
This package, the RabbitMQ server is licensed under the MPL2.0.

$ kafka-topics.sh --version
4.4.0

$ sudo rabbitmqctl version
4.0.5
```

- **`grep -m 2 -E ...`**: the first two lines that match, the licence's title and version; `sed 's/^ *//'` drops the centring spaces. The file goes on to list the licences of the libraries Kafka bundles.
- **`rabbitmq_server-*/LICENSE`**: the server's directory is named after its version, so the `*` finds it without naming one. `LICENSE` is RabbitMQ's own statement, and its first line names the licence: MPL 2.0, as in the table. The same directory holds a `LICENSE-*` file for each bundled library, the jQuery and Flot of the management UI among them, each under its own licence.
- **`kafka-topics.sh --version`** and **`sudo rabbitmqctl version`** give the versions; `rabbitmqctl` needs `sudo` in this lab, since it reads the Erlang cookie.

Clean up:

```console runnable
$ rabbitmqadmin delete queue name=signups
queue deleted

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic signups
```

## A requirements sheet

The nine answers, written down before any product is named, are the input to the next lesson's flow. This module writes them in a fixed vocabulary, one `question=answer` per line, so a check can read them:

| Line | Answers |
| --- | --- |
| `replay=` | `yes`, `no` |
| `order=` | `none`, `key`, `all` |
| `fanout=` | `one` (one application reads each message), `many` |
| `routing=` | `broker` (the broker must route by content), `producer` (the topic or queue is enough) |
| `volume=` | `low` (hundreds a second or fewer), `high` (thousands and more) |
| `retention=` | `none` (gone when handled), `days`, `years` |
| `latency=` | `ms`, `seconds` |
| `eos=` | `yes` (outputs and input positions commit together), `no` |
| `ops=` | `self`, `managed` |
| `licence=` | `open` (OSI-approved only), `any` |

Question 5 has two lines, volume and retention, so the sheet has ten.

```mistakes
- **Starting from a product.** "We use Kafka, so this goes in Kafka" skips the questions; answer them first, then see whether the product you have fits.
- **Answering "order" with "all".** Almost every workload needs order per entity, and a total order caps a group at one reader.
- **Confusing replay with retention as a buffer.** SQS keeps a message up to 14 days, but nobody can read it again once it is deleted.
- **Calling deduplication exactly-once.** A deduplication window stops a repeated publish; it does not commit a step's output with its input position.
- **Forgetting the pieces around the broker.** A schema registry, a connector or tiered storage may carry a licence the broker does not.
```

## Practice

```quiz
id: tq-first
question: Which question splits the landscape into its two families first?
options:
  - How many messages a second
  - text: Whether anyone needs a message again after it was handled
    correct: true
  - Which cloud the company uses
  - Which programming language the clients use
explain: A queue deletes on acknowledgement; a log keeps the message for its retention, read or not.
```

```quiz
id: tq-second-reader
question: On the node, a second consumer of the RabbitMQ queue `signups` read 0 messages, and a second Kafka group read 3. Why?
options:
  - The RabbitMQ consumer timed out too early
  - text: Acknowledging deleted the messages from the queue; the Kafka topic kept its records, and each group has its own offset
    correct: true
  - Kafka copied the records once per group
  - RabbitMQ needs --from-beginning
explain: One stored copy in Kafka, read by any number of groups at their own positions.
```

```quiz
id: tq-order
question: A bank's ledger events must be applied in order for each account, and many workers share the load. What is the unit of order?
options:
  - None
  - text: Per key, the account
    correct: true
  - Everything, in one sequence
  - Per worker
explain: A total order would allow only one worker; per-account order allows one per partition, or per message group or session.
```

```quiz
id: tq-routing
question: Which of these route or filter each message on the broker by its content?
options:
  - text: RabbitMQ topic and headers exchanges
    correct: true
  - text: NATS subjects with wildcards
    correct: true
  - text: Service Bus subscription rules and EventBridge event patterns
    correct: true
  - A Kafka topic with a consumer group
explain: Kafka routes by topic and partition; a subset needs a consumer that filters or a stream processor.
```

```quiz
id: tq-retention
question: Records must stay readable for 5 years. Which of these can hold them as a replayable stream?
options:
  - Amazon SQS
  - Kinesis Data Streams
  - Google Pub/Sub
  - text: Kafka, with retention.ms=-1 or a long retention, and tiered storage for the old segments
    correct: true
explain: SQS keeps up to 14 days and cannot replay; Kinesis up to 365 days; Pub/Sub up to 31.
```

```quiz
id: tq-eos
question: Which is exactly-once in the sense of Kafka's transactions?
options:
  - SQS FIFO deduplication in a 5-minute window
  - JetStream's Nats-Msg-Id window
  - text: A read-process-write loop whose output records and input offsets commit in one transaction, read with read_committed
    correct: true
  - acks=all
explain: The windows stop repeated publishes; transactions commit a step's output with its input position.
```

```quiz
id: tq-licence
question: A company allows only OSI-approved open-source licences for its infrastructure. Which of these are ruled out as self-run brokers?
options:
  - Apache Kafka
  - RabbitMQ
  - text: Redpanda Community Edition
    correct: true
  - NATS JetStream
explain: Redpanda's Community Edition is under the Business Source License, which is source-available, not OSI-approved. Kafka and NATS are Apache 2.0, RabbitMQ MPL 2.0.
```

```task
id: tq-sheet
title: A requirements sheet for a clickstream
goal: |
  A retailer's clickstream: up to 40,000 events a second at peak. Every event is read by three applications, analytics, fraud detection and recommendations, each at its own pace, and each reads all of them (none wants a subset). The events of one shopping session must stay in order; different sessions need not. Data scientists re-run models over the last 30 days. Dashboards may be a few seconds behind. No money moves on these events, and analytics drops duplicates by event id. A platform team runs the company's own data centre, and legal allows only OSI-approved open-source licences for infrastructure.

  Write the ten lines of this workload's requirements sheet to `~/lab/choosing/sheet.txt`, in this order, one `question=answer` per line, with the vocabulary of the lesson's table: `replay`, `order`, `fanout`, `routing`, `volume`, `retention`, `latency`, `eos`, `ops`, `licence`.
folder: /home/learner/lab/choosing
setup: |
  @include shared/choose.sh
  mkdir -p /home/learner/lab/choosing
  rm -f /home/learner/lab/choosing/sheet.txt
hints:
  - "Re-running models over 30 days is a replay, and 30 days is `days`, not `years`."
  - "Order per session is order per key. Nobody wants a subset chosen by the broker, so `routing=producer`."
  - "Duplicates are dropped downstream and no outputs need to commit with their input positions: `eos=no`. A platform team in their own data centre is `ops=self`."
  - "`printf 'replay=yes\\norder=key\\n...' > ~/lab/choosing/sheet.txt`"
checks:
  - name: replay, order, fan-out and routing
    run: sed -n 1,4p /home/learner/lab/choosing/sheet.txt
    expect: |
      replay=yes
      order=key
      fanout=many
      routing=producer
  - name: volume, retention and latency
    run: sed -n 5,7p /home/learner/lab/choosing/sheet.txt
    expect: |
      volume=high
      retention=days
      latency=seconds
  - name: exactly-once, ops and licence
    run: sed -n 8,10p /home/learner/lab/choosing/sheet.txt
    expect: |
      eos=no
      ops=self
      licence=open
  - name: ten lines, nothing else
    run: wc -l < /home/learner/lab/choosing/sheet.txt | tr -d ' '
    expect: "10"
solution: |
  printf 'replay=yes\norder=key\nfanout=many\nrouting=producer\nvolume=high\nretention=days\nlatency=seconds\neos=no\nops=self\nlicence=open\n' > ~/lab/choosing/sheet.txt
```

```task
id: tq-facts
title: What the node runs, and under which licence
goal: |
  Write two lines to `~/lab/choosing/facts.txt`: the product, its version as the node reports it, and its licence as an SPDX short name, separated by single spaces. First Kafka, as `kafka <version> Apache-2.0`, then RabbitMQ, as `rabbitmq <version> MPL-2.0` (the licence its `LICENSE` file names). Take the versions from `kafka-topics.sh --version` and `sudo rabbitmqctl version`.
folder: /home/learner/lab/choosing
setup: |
  mkdir -p /home/learner/lab/choosing
  rm -f /home/learner/lab/choosing/facts.txt
hints:
  - "`echo \"kafka $(kafka-topics.sh --version) Apache-2.0\" > ~/lab/choosing/facts.txt`"
  - "`sudo rabbitmqctl version` prints the version alone; append with `>>`."
checks:
  - name: the Kafka line matches the node's Kafka
    run: '[ "$(sed -n 1p /home/learner/lab/choosing/facts.txt)" = "kafka $(kafka-topics.sh --version 2>/dev/null) Apache-2.0" ] && echo same'
    expect: same
  - name: the RabbitMQ line matches the node's RabbitMQ
    run: '[ "$(sed -n 2p /home/learner/lab/choosing/facts.txt)" = "rabbitmq $(sudo rabbitmqctl version 2>/dev/null) MPL-2.0" ] && echo same'
    expect: same
  - name: two lines
    run: wc -l < /home/learner/lab/choosing/facts.txt | tr -d ' '
    expect: "2"
solution: |
  echo "kafka $(kafka-topics.sh --version) Apache-2.0" > ~/lab/choosing/facts.txt
  echo "rabbitmq $(sudo rabbitmqctl version) MPL-2.0" >> ~/lab/choosing/facts.txt
```
