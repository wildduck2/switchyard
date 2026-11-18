---
id: cases-money-clouds-and-bridges
title: "Cases: payments, a startup on one cloud, a mixed estate"
summary: "Three more workloads reasoned to one answer each: a bank's payment processor that must not double a debit, four engineers on AWS sending notifications, and a company with forty services on RabbitMQ whose analysts now want ninety days of order events to replay. The last one is answered with two platforms and a bridge, so build the bridge on the node: a RabbitMQ topic exchange drained into a keyed Kafka topic by a shell pipeline, with per-key order kept, and see where its acknowledgement goes wrong and what Kafka Connect does instead. The lesson, and the module, end with how the other platforms bridge to Kafka."
minutes: 45
objectives:
  - Reason exactly-once payments to Kafka with transactions and Kafka Streams, and name the boundary where an idempotent sink takes over
  - Reason a small team on one cloud with no replay to a managed queue, and rule out managed Kafka and the cloud logs
  - Reason a RabbitMQ estate that needs replay to running both platforms with a bridge, and say what each keeps
  - Bridge a RabbitMQ topic exchange into a keyed Kafka topic, keep per-key order, and explain why one bridge consumer per queue keeps it
  - Say where a bridge must acknowledge, and what at-least-once and duplicates mean for it
  - Compare the bridges other platforms offer to and from Kafka, and say when you would pick each
sources:
  - title: "Apache Kafka 4.4: Design (message delivery semantics, transactions)"
    url: https://kafka.apache.org/44/design/design/
  - title: "RabbitMQ Source Connector for Confluent Platform (vendor documentation)"
    url: https://docs.confluent.io/kafka-connectors/rabbitmq-source/current/overview.html
  - title: "RabbitMQ: quorum queues"
    url: https://www.rabbitmq.com/docs/quorum-queues
  - title: "NATS: leaf nodes"
    url: https://docs.nats.io/running-a-nats-service/configuration/leafnodes
resources:
  - title: "kcat"
    url: https://github.com/edenhill/kcat
    kind: tool
    note: The producer end of this lesson's bridge; its README lists the -K delimiter and the format tokens used here.
---

## Case 4: payments

> A bank's payment processor reads payment instructions from a topic, checks each against the account's balance, which it keeps as local state, and writes a debit, a credit and a ledger entry to three output topics. A crash must never apply a payment twice or half-apply it. The customer is waiting: a payment must be acknowledged within 20 ms. The bank runs its own data centres, allows only OSI-approved open-source infrastructure, and its other teams already write Kafka Streams applications. At the end of the pipeline, a sink calls the card network's API.

The sheet: `replay=yes`, `order=key` (per account), `fanout=many`, `routing=producer`, `volume=high`, `retention=days`, `latency=ms`, `eos=yes`, `ops=self`, `licence=open`.

Through the flow: the log branch; not the edge; `ops=self`, so not L2. L3 asks the question this case is about, and fits: the outputs (three topics) and the input offset must commit together, which is what Kafka's transactions do. The design page: the "transactional producer and the consumer using read-committed isolation level can be used generally to provide exactly-once delivery", and "the simplest way to get exactly-once semantics from Kafka is to use Kafka Streams" ([Design](https://kafka.apache.org/44/design/design/)), with `processing.guarantee=exactly_once_v2` and the balance in a state store whose changelog commits in the same transaction ([[streams-state-and-windows]]).

What loses: a diskless design on the 20 ms budget ([[diskless-kafka]]); Redpanda on the licence; RabbitMQ, which has no transaction that spans a consume and several publishes; NATS JetStream, whose deduplication and double acks stop a repeated publish but do not commit outputs with the input position ([[nats-jetstream-compared]]); Pulsar, which has transactions under Apache 2.0, on the stated fact that the bank's teams already build on Kafka Streams.

**Answer: Kafka**, on local disks, with `acks=all`, `min.insync.replicas=2` on three replicas ([[delivery-guarantees]]) and a transactional processor. The card network is outside Kafka, and there exactly-once "generally requires cooperation with such systems": the sink sends an idempotency key per payment (the payment id), so a retried call after a crash is recognised by the card network instead of charging twice ([[transactions-and-exactly-once]]).

## Case 5: four engineers on one cloud

> A startup of four engineers, all on AWS, sends notifications: an email or a push message per event, chosen by the user's preference when the event is published. A few hundred a minute. Each notification is sent once; a failed send is retried a few times with a growing delay, then kept for inspection. Nobody needs a notification after it is sent. Nobody on the team wants to run servers, and the bill should be close to zero when the app is quiet.

The sheet: `replay=no`, `order=none`, `fanout=one`, `routing=producer`, `volume=low`, `retention=none`, `latency=seconds`, `eos=no`, `ops=managed`, `licence=any`.

Through the flow: the queue branch. Q1 needs a Kafka the startup does not have. Q2 fits: one cloud, nobody runs brokers. SQS gives per-message visibility timeouts, a `maxReceiveCount` and a dead-letter queue through its redrive policy, and a redrive back to the source after a fix ([[cloud-services-compared]]). Its consumer can raise a message's visibility timeout on each failure for the growing delay.

What loses: managed Kafka (MSK Serverless or Confluent Cloud), which would bring partitions, consumer groups and a cluster bill for a job with no replay and a few hundred messages a minute ([[what-event-streaming-is]] listed small volume and a small team as a reason not to use Kafka); Kinesis, a log with no per-message retry or dead-letter queue, where one bad record holds a shard ([[consumer-patterns]]); EventBridge, a router, which this case does not need, since the producer already knows the channel; self-run RabbitMQ on `ops=managed`.

**Answer: SQS.** Were the same notification to go to several channels at once, SNS in front of one SQS queue per channel would be the fan-out ([[cloud-services-compared]]); the queue that holds the work is still SQS.

## Case 6: a RabbitMQ estate that now needs replay

> A retailer has forty services on RabbitMQ 4.0: commands routed by topic exchanges, request and reply between services, per-message retries with dead-letter exchanges. It works, and the teams know it well. Now the analytics and machine-learning teams want every order event (created, paid, shipped, refunded) for the last 90 days, replayable from any point, loaded into the data warehouse with Kafka Connect and processed with Flink, while new teams keep joining. The company already pays for a platform team that could run a Kafka cluster.

The sheet for the new need: `replay=yes`, `order=key` (per order), `fanout=many`, `routing=producer`, `volume=high`, `retention=days`, `latency=seconds`, `eos=no`, `ops=self`, `licence=any`. The sheet for the forty services has not changed: `replay=no`, `routing=broker`, request-reply.

Three answers are on the table:

- **Move everything to Kafka.** It would rewrite forty working services, and lose what they use RabbitMQ for: routing by pattern at runtime, request and reply, per-message retries with delays ([[rabbitmq-compared]]). The flow sent those to Q3, and they still belong there.
- **Keep only RabbitMQ, and add a RabbitMQ stream.** A stream replays by offset and time, and an exchange can feed it ([[rabbitmq-compared]]). But the new readers need what [[rabbitmq-compared]] listed on Kafka's side: Connect, Flink, many readers at their own offsets, and history that grows with new teams; and a stream is one partition unless the stream plugin's super streams are added.
- **Keep both, and bridge the order events.** The commands stay in RabbitMQ; a topic exchange binding copies the order events into a queue that a bridge drains into a Kafka topic keyed by order id.

**Answer: both.** It is what [[rabbitmq-compared]] called "Pick both": "events in Kafka, tasks derived from them in RabbitMQ", where "The cost is two systems to run and a bridge between them". The platform team covers the first; the bridge is the part to get right, so build one.

## The bridge, on the node

Make the lab folder and the AMQP client, then the RabbitMQ side: a topic exchange `shop` where services publish, and a queue `to-kafka` bound to it with `order.#`, so it gets a copy of every order event and nothing else:

```sh runnable
mkdir -p ~/lab/choosing
cat > ~/lab/choosing/amqp.py <<'EOF'
@include shared/amqp.py
EOF
```

```console runnable
$ rabbitmqadmin declare exchange name=shop type=topic
exchange declared

$ rabbitmqadmin declare queue name=to-kafka
queue declared

$ rabbitmqadmin declare binding source=shop destination=to-kafka routing_key='order.#'
binding declared

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 3
Created topic orders.
```

- **`type=topic`**: routing keys are dot-separated words, and `#` in a binding matches zero or more of them ([[rabbitmq-compared]]). Quote the pattern, or the shell reads `#` as a comment.
- **`to-kafka`**: the bridge's own queue. The forty services' queues keep receiving their copies; this binding adds one more, and nothing else changes.
- **`orders`, 3 partitions**: the Kafka side, keyed by order id, so the events of one order share a partition.

Publish what the services would: three orders through their life, and one command that is not an order event. Each body is `<order id>:<event>`, so the bridge can find the key:

```console runnable
$ python3 ~/lab/choosing/amqp.py publish shop order.created o-1:created o-2:created o-3:created --confirm
ack 1 o-1:created
ack 2 o-2:created
ack 3 o-3:created

$ python3 ~/lab/choosing/amqp.py publish shop order.paid o-1:paid o-3:paid --confirm
ack 1 o-1:paid
ack 2 o-3:paid

$ python3 ~/lab/choosing/amqp.py publish shop order.shipped o-1:shipped --confirm
ack 1 o-1:shipped

$ python3 ~/lab/choosing/amqp.py publish shop invoice.send inv-9:send --confirm
ack 1 inv-9:send

$ sudo rabbitmqctl -q list_queues name messages
name	messages
to-kafka	6
```

- **`publish shop order.created ...`**: to the exchange `shop` with the routing key `order.created`, one message per body; `--confirm` prints the broker's `ack` for each. The numbers are the confirm sequence of each connection, so every `publish` starts again at 1.
- **`invoice.send`**: matches no binding of `to-kafka`. Here no queue takes it, so the broker drops it; in the real estate, the invoicing service's own queue would. It is still acked: the broker confirms a message that no queue takes as soon as it finds no queue for it. Publishing with `--mandatory` would have it returned instead.
- **`list_queues name messages`**: `-q` drops `rabbitmqctl`'s banner but keeps the column header line. **`to-kafka 6`**: the six order events, in the order they were published.

Now the bridge: read the queue, keep the body, and produce it to Kafka with the part before the `:` as the key:

```console runnable
$ python3 ~/lab/choosing/amqp.py consume to-kafka --idle 3 2>/dev/null | sed 's/.* body=//' | kcat -b localhost:9092 -P -t orders -K:

$ sudo rabbitmqctl -q list_queues name messages
name	messages
to-kafka	0
```

- **`amqp.py consume to-kafka --idle 3`**: one line per delivery, `delivery=N redelivered=false body=...`, acknowledging each; it stops after 3 idle seconds, and the pipe closes behind it.
- **`sed 's/.* body=//'`**: removes everything up to `body=`, leaving `o-1:created`.
- **`kcat -P -t orders -K:`**: produce each line as one record, split at the first `:` into key and value; kcat waits for its outstanding deliveries before it exits when its input ends, and prints nothing when they all succeed. `amqp.py`'s `6 delivered` summary goes to stderr, which `2>/dev/null` hides, so the pipeline returns after the 3 idle seconds with no output at all. The queue's count of `0` shows that it ran.

The Kafka side, every record with its partition and key:

```console runnable
$ kcat -b localhost:9092 -C -t orders -e -q -f '%p %k %s\n' 2>/dev/null | sort -s -k1,1
1 o-3 created
1 o-3 paid
2 o-1 created
2 o-2 created
2 o-1 paid
2 o-1 shipped
```

- **`-C -e -q`**: consume, stop at the end of every partition, no informational messages; `-f '%p %k %s\n'` prints partition, key and value.
- **`sort -s -k1,1`**: groups the lines by partition and keeps the order within each (`-s`, stable), since kcat prints partitions in whatever order its fetches return.
- **Partitions 1 and 2, none in 0**: kcat picks a key's partition from a hash of the key, so `o-1` and `o-2` both landed in 2, `o-3` in 1, and partition 0 got nothing. A hash spreads keys evenly only over many keys; with three, an empty partition is normal. Another key set lands elsewhere, and nothing here depends on which partition a key gets.

Each order's events are in one partition and in the order they were published: `o-1` created, paid, shipped, with `o-2`'s event between them in the same partition. That held for two reasons, and both matter in production:

- **One queue, one bridge consumer.** A RabbitMQ queue with several consumers hands messages out round-robin, and "order" is lost across them ([[rabbitmq-compared]]). Two bridge processes on `to-kafka` could produce `o-1:paid` before `o-1:created`. Scale a bridge by splitting the queue by key (a consistent-hash exchange, or one queue per key range), never by adding consumers to one queue.
- **A key the bridge can find.** Here it is the start of the body; a real bridge maps a header or the routing key to the Kafka key. With no key, records spread over partitions and per-order order is gone ([[topics-partitions-and-offsets]]).

## Where the bridge acknowledges

Look at the pipeline again for what happens on a failure. `amqp.py` acknowledges each message right after it prints the line, before `kcat` has even read it. If `kcat` dies, or Kafka refuses the write, RabbitMQ has already deleted the message: **at most once**, and a silent loss.

A correct bridge acknowledges the source only after the destination confirms: consume from RabbitMQ with manual acks, produce to Kafka with `acks=all`, and send `basic.ack` when the producer's delivery report says the record is written. A crash between the write and the ack then redelivers the message, and Kafka gets it twice: **at least once**, with duplicates. Confluent's RabbitMQ Source connector states exactly that: it "guarantees that records are delivered at least once to the Kafka topic", and "If the connector restarts, there may be some duplicate records in the Kafka topic" ([RabbitMQ Source connector](https://docs.confluent.io/kafka-connectors/rabbitmq-source/current/overview.html), vendor documentation). It is a commercial connector: "You can use this connector for a 30-day trial period without a license key", then a Confluent subscription.

So the Kafka side must tolerate duplicates: an event id in every record, and consumers that skip ids they have applied ([[consumer-patterns]]). That is the same rule as for any at-least-once pipe, and the reason the bridge's events carry their order id and event name.

Clean up:

```console runnable
$ rabbitmqadmin -q delete queue name=to-kafka

$ rabbitmqadmin -q delete exchange name=shop

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic orders
```

## How others do it

Every platform in this part has a way to move messages to and from Kafka. [[kafka-connect]] compared the integration tools; for bridging, the options are:

| Between Kafka and | Bridge | Runs where | Delivery, as documented | Licence or model |
| --- | --- | --- | --- | --- |
| RabbitMQ | Confluent's RabbitMQ Source and Sink connectors, on Kafka Connect | Connect workers | source: at least once, duplicates on restart | commercial, 30-day trial (vendor) |
| RabbitMQ | RabbitMQ Shovel and Federation | inside RabbitMQ | acks and confirms, AMQP to AMQP only: they do not speak Kafka | MPL 2.0 |
| RabbitMQ, NATS and many more | Redpanda Connect | one binary beside both | acknowledges the input after the output has it: at least once | some components need an enterprise licence (vendor) |
| NATS, JetStream | the NATS-Kafka bridge | a program beside both | as each side's clients give | Apache 2.0 |
| Pulsar | Pulsar IO's Kafka source and sink | Pulsar's function workers | at-most-once, at-least-once or effectively-once, chosen per connector | Apache 2.0 |
| Redpanda, MSK, Confluent Cloud, Aiven | MirrorMaker 2, or the vendor's replicator | Connect workers, or the service | at least once; offsets translated by checkpoints ([[geo-replication]]) | Apache 2.0, or the service |
| Event Hubs | none needed: Kafka clients and Connect talk to its Kafka endpoint | the service | as Kafka clients | Standard tier and up ([[cloud-services-compared]]) |
| Kinesis, SQS, MSK | EventBridge Pipes; a Connect connector | AWS, or Connect workers | order kept "if a source enforces order" (Pipes) | AWS services |

**When you would pick it:** Kafka Connect with a RabbitMQ connector when Kafka is the hub, Connect already runs and the licence is acceptable; Redpanda Connect for a light bridge with mapping logic and no Connect cluster to run; the NATS-Kafka bridge to join an edge or service mesh on NATS to a Kafka backbone, subject to topic; MirrorMaker 2 to move whole topics between Kafka-API clusters, Redpanda included; Event Hubs' Kafka endpoint when the other side is already Azure; and a small consumer of your own, like this lesson's, only when it acknowledges after the write, keeps one consumer per ordered queue, and carries an id the far side can deduplicate on.

```mistakes
- **Acknowledging before the destination confirms.** The bridge is then at most once: a failed write loses messages the source has already deleted.
- **Scaling a bridge by adding consumers to one queue.** Round-robin delivery breaks per-key order; split the queue by key instead.
- **Bridging without a key.** Records spread over partitions and the per-entity order the source had is gone.
- **Expecting a bridge to be exactly-once.** At least once is the documented best for the RabbitMQ connector; make the Kafka consumers idempotent.
- **Moving a working estate wholesale.** Keep the commands where routing and request-reply live, and bridge the events that need history.
```

## Practice

```quiz
id: cm-payments
question: In case 4, what makes Kafka the answer over NATS JetStream?
options:
  - JetStream cannot keep data on disk
  - text: The outputs and the input position must commit together, which Kafka's transactions do; JetStream's deduplication and double acks stop repeated publishes but do not commit a step's outputs with its input
    correct: true
  - JetStream cannot order per key
  - The bank is on AWS
explain: Exactly-once in Kafka is a read-process-write transaction, Kafka to Kafka.
```

```quiz
id: cm-card-network
question: In case 4, the last sink calls the card network's API. How is a doubled charge prevented there?
options:
  - Kafka transactions cover the API call
  - text: The sink sends an idempotency key (the payment id), so the card network recognises a retried call
    correct: true
  - read_committed on the sink
  - acks=all
explain: Outside Kafka, exactly-once needs the external system's cooperation.
```

```quiz
id: cm-startup
question: Why does case 5 end at SQS and not at MSK Serverless?
options:
  - MSK Serverless cannot store messages
  - text: There is no replay, the volume is a few hundred a minute, and nobody runs servers; a managed queue gives per-message retries and a DLQ without a cluster
    correct: true
  - SQS is faster
  - MSK Serverless is not on AWS
explain: Small volume and a small team were a reason not to use Kafka from the first module on.
```

```quiz
id: cm-order-bridge
question: Two copies of the bridge consume the RabbitMQ queue to-kafka at once. What can go wrong?
options:
  - Nothing; Kafka sorts by key
  - text: RabbitMQ hands messages to the two round-robin, so o-1:paid may reach Kafka before o-1:created
    correct: true
  - Each message is written twice
  - The queue refuses the second consumer
explain: Scale by splitting the queue by key, not by adding consumers to one queue.
```

```quiz
id: cm-ack
question: When should a RabbitMQ-to-Kafka bridge acknowledge a message?
options:
  - As soon as it receives it
  - text: After the Kafka producer's delivery report says the record is written
    correct: true
  - Never; RabbitMQ deletes it anyway
  - After the Kafka consumer reads it
explain: That makes the bridge at least once, with duplicates after a crash, which consumers must tolerate.
```

```task
id: cm-answers
title: Three more cases
goal: |
  Write this lesson's three answers to `~/lab/choosing/cases-b.txt`, one per line, in this order: `payments=<answer>`, `startup=<answer>`, `estate=<answer>`, with names from the module's list (`kafka`, `share-groups`, `redpanda`, `diskless`, `rabbitmq`, `nats`, `pulsar`, `redis-streams`, `sqs`, `servicebus`, `pubsub`, `kinesis`, `eventhubs`, `managed-kafka`), plus `both` for running RabbitMQ and Kafka with a bridge.
folder: /home/learner/lab/choosing
setup: |
  mkdir -p /home/learner/lab/choosing
  rm -f /home/learner/lab/choosing/cases-b.txt
hints:
  - "Payments: outputs and input offsets commit together, 20 ms, open-source only, Kafka Streams already in use."
  - "The startup: no replay, AWS, nobody runs servers, a few hundred a minute."
  - "The estate: forty working services that need routing and request-reply, and new readers that need replay, Connect and Flink."
checks:
  - name: payments
    run: sed -n 1p /home/learner/lab/choosing/cases-b.txt
    expect: payments=kafka
  - name: the startup
    run: sed -n 2p /home/learner/lab/choosing/cases-b.txt
    expect: startup=sqs
  - name: the estate
    run: sed -n 3p /home/learner/lab/choosing/cases-b.txt
    expect: estate=both
  - name: three lines
    run: wc -l < /home/learner/lab/choosing/cases-b.txt | tr -d ' '
    expect: "3"
solution: |
  printf 'payments=kafka\nstartup=sqs\nestate=both\n' > ~/lab/choosing/cases-b.txt
```

```task
id: cm-bridge
title: Bridge the order events
goal: |
  The setup built the RabbitMQ side: a topic exchange `shop`, a queue `to-kafka` bound with `order.#`, and five order events already in it, each body `<order id>:<event>`. It also made the Kafka topic `orders` with 3 partitions. Drain `to-kafka` into `orders` with `~/lab/choosing/amqp.py` and `kcat`, using the order id as the Kafka key, so that every order's events stay in one partition and in order.
folder: /home/learner/lab/choosing
setup: |
  @include shared/choose.sh
  stop_clients
  install_amqp
  drop_queues to-kafka
  drop_exchanges shop
  fresh_topic orders 3
  rabbitmqadmin -q declare exchange name=shop type=topic
  rabbitmqadmin -q declare queue name=to-kafka
  rabbitmqadmin -q declare binding source=shop destination=to-kafka routing_key='order.#'
  python3 /home/learner/lab/choosing/amqp.py publish shop order.created o-7:created o-8:created --confirm >/dev/null
  python3 /home/learner/lab/choosing/amqp.py publish shop order.paid o-7:paid o-8:paid --confirm >/dev/null
  python3 /home/learner/lab/choosing/amqp.py publish shop order.refunded o-7:refunded --confirm >/dev/null
hints:
  - "`python3 ~/lab/choosing/amqp.py consume to-kafka --idle 3 2>/dev/null` prints `delivery=N redelivered=false body=o-7:created`."
  - "`sed 's/.* body=//'` keeps the body; `kcat -b localhost:9092 -P -t orders -K:` splits it at the `:` into key and value."
checks:
  - name: orders holds the five events
    run: |
      kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders 2>/dev/null | awk -F: '{s += $3} END {print s}'
    expect: "5"
    within: 20
  - name: o-7's events in one partition, in order
    run: kcat -b localhost:9092 -C -t orders -e -q -f '%k %s\n' 2>/dev/null | grep '^o-7 '
    expect: |
      o-7 created
      o-7 paid
      o-7 refunded
  - name: o-8's events in one partition, in order
    run: kcat -b localhost:9092 -C -t orders -e -q -f '%k %s\n' 2>/dev/null | grep '^o-8 '
    expect: |
      o-8 created
      o-8 paid
  - name: every key has a single partition
    run: kcat -b localhost:9092 -C -t orders -e -q -f '%k %p\n' 2>/dev/null | sort -u | cut -d' ' -f1 | uniq -d | wc -l | tr -d ' '
    expect: "0"
  - name: to-kafka is drained
    run: sudo rabbitmqctl -q list_queues --no-table-headers name messages | awk '$1=="to-kafka" {print $2}'
    expect: "0"
    within: 20
solution: |
  python3 ~/lab/choosing/amqp.py consume to-kafka --idle 3 2>/dev/null | sed 's/.* body=//' | kcat -b localhost:9092 -P -t orders -K:
```
