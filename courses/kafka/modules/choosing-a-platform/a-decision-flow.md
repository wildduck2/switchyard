---
id: a-decision-flow
title: A decision table and flow
summary: "The nine questions, put in an order that rules out the most first: replay, then the ops team and the cloud, then the hard constraints (the edge, exactly-once, the latency budget, the licence), then the conveniences. Follow the flow, read the decision table where every branch names the module that showed it, check a cluster's share.version before sending a queue to share groups, and place six requirement profiles on the flow."
minutes: 35
objectives:
  - Follow a decision flow from the replay question to a product, in an order that rules out the most first
  - Read a decision table in which every branch points at the course module that showed it
  - Check `share.version` with `kafka-features.sh` before choosing share groups, and say what levels 1 and 2 give
  - Place requirement profiles on the flow and name one product for each
sources:
  - title: "Apache Kafka 4.4: Design (the share consumer, transactions)"
    url: https://kafka.apache.org/44/design/design/
  - title: "Apache Kafka 4.4: Tiered storage"
    url: https://kafka.apache.org/44/operations/tiered-storage/
  - title: "RabbitMQ: quorum queues"
    url: https://www.rabbitmq.com/docs/quorum-queues
  - title: "NATS: leaf nodes"
    url: https://docs.nats.io/running-a-nats-service/configuration/leafnodes
  - title: "Amazon MSK: supported Apache Kafka versions"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/supported-kafka-versions.html
resources:
  - title: "KIP-932: Queues for Kafka"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-932%3A+Queues+for+Kafka
    kind: spec
    note: The proposal behind share groups, the reason a Kafka shop's queue branch can now end in Kafka.
---

## Why an order

The nine questions of the last lesson do not weigh the same. Some are hard constraints that remove whole families at once: data that must be read again cannot go to SQS; a write that must be acknowledged in 5 ms cannot go to a diskless topic; a company that runs only OSI-approved software cannot run Redpanda's Community Edition. Others are conveniences: subjects are nicer than topics for fine-grained addressing, but a stream processor can split a topic.

So the flow asks the eliminating questions first, and stops at the first branch that fits. It does not give "it depends": each path ends at one product, and when two would work, the tie is broken by what the earlier questions already said.

## The flow

```text
1. replay?
   no  -> the queue branch (Q)
   yes -> the log branch (L)

Q. a queue
   Q1  already on Kafka 4.2+ (share.version 1, DLQs at 2), no per-key order across workers,
       no delayed retries or priorities                                   -> Kafka share groups
   Q2  one cloud, nobody runs brokers                                       -> SQS (AWS),
       Service Bus (Azure: sessions, duplicate detection), Pub/Sub (Google Cloud)
   Q3  per-message routing by key, pattern or header, priorities, delayed retries,
       AMQP, MQTT or STOMP clients                                          -> RabbitMQ (quorum queues)
   Q4  service-to-service requests, fine-grained subjects, a small server or the edge -> NATS JetStream
   Q5  Redis already runs, the backlog fits in memory, a few workers        -> Redis Streams

L. a log
   L1  the edge: small boxes, flaky links, store and forward, commands to devices -> NATS JetStream
       (leaf nodes), bridged to a central log
   L2  ops=managed on one cloud:
         Kafka clients, Connect or Streams needed                           -> managed Kafka
           (MSK, Confluent Cloud, Aiven; check the version and the KIPs)
         none of that, retention within the cap                             -> the cloud's log
           (Kinesis up to 365 days, Event Hubs up to 90)
   L3  eos=yes (outputs and input offsets commit together)                  -> Kafka (transactions,
       Kafka Streams exactly_once_v2), on local disks
   L4  latency=seconds, volume=high, a cross-zone bill on AWS or Google Cloud,
       no transactions or compaction needed                                 -> a diskless design
   L5  tenants and namespaces with their own policies, key_shared order wider than partitions
                                                                            -> Pulsar
   L6  licence=any, one binary and no JVM wanted, your own benchmark agrees -> Redpanda
   L7  everything else: many readers, history, order per key, the ecosystem -> Apache Kafka
```

A few choices in that order need a reason:

- **L1 before L2.** The edge is physical: a box with 512 MB of memory on a ship cannot run a Kafka broker and a controller well, whoever operates the centre.
- **L2 before L3.** A team with nobody to run brokers should not self-run Kafka even for exactly-once; a managed Kafka gives it transactions, if its version and settings allow them.
- **L3 before L4.** Exactly-once workloads are usually the latency-sensitive ones too (payments), and the diskless products' feature lists are where transactions and compaction go missing ([[diskless-kafka]]).
- **L6 late.** Redpanda's advantages, one binary and Raft with fsync by default, are real, and its own benchmark claims are disputed; [[redpanda-compared]] concluded that your benchmark, not a vendor's, decides. A late branch means it wins when nothing earlier decided and the licence allows it.
- **Kafka last, not first.** Not because it is the fallback, but because most paths that reach L7 have already ruled out everything that would have done better at something specific.

## The decision table

Each branch, with what decides it and the module that showed it on the node or from the docs:

| Branch | Pick | What decides it | Shown in |
| --- | --- | --- | --- |
| Q1 | Kafka share groups | per-record acks, delivery counts and broker-side DLQs on a topic you already have; no order across batches, locks of 15 to 60 s by default, no delayed retries | [[share-groups]], [[rabbitmq-compared]] |
| Q2 | SQS, Service Bus, Pub/Sub | nothing to run, visibility timeouts up to 12 h (SQS), redrive, sessions for ordered work (Service Bus) | [[cloud-services-compared]] |
| Q3 | RabbitMQ | exchanges route by key, pattern and header at runtime; quorum queues with a delivery limit (20 by default since 4.0) and dead-letter exchanges; priorities (32 levels from 4.3); AMQP, MQTT, STOMP | [[rabbitmq-compared]] |
| Q4 | NATS JetStream | subjects with `*` and `>`, request-reply, queue groups, pull consumers with ack, nak and term, one small static binary | [[nats-jetstream-compared]] |
| Q5 | Redis Streams | consumer groups with per-entry acks and claims, in the Redis you already run, trimmed by count or ID | [[pulsar-and-the-rest]] |
| L1 | NATS JetStream with leaf nodes | a leaf node is "a NATS server that opens an outbound connection to a remote NATS system": no inbound firewall rule at the site, local clients see a normal server | [[nats-jetstream-compared]], [[kafka-connect]] (the NATS-Kafka bridge) |
| L2 | managed Kafka, or Kinesis or Event Hubs | the Kafka model without brokers to run; check versions (MSK stops at 4.2, no KIP-932 on Express); cloud logs cap retention at 365 and 90 days | [[cloud-services-compared]] |
| L3 | Kafka | transactions and `read_committed` commit outputs with input offsets, Kafka to Kafka; Kafka Streams `exactly_once_v2`; idempotent sinks at the edges | [[transactions-and-exactly-once]], [[streams-state-and-windows]] |
| L4 | a diskless design | no replication traffic between zones; produce latency of about half a second to a couple of seconds; check transactions and compaction per product | [[diskless-kafka]] |
| L5 | Pulsar | tenants, namespaces and bundles; key_shared and shared on one topic; geo-replication per namespace; three kinds of server to run | [[pulsar-and-the-rest]] |
| L6 | Redpanda | the Kafka API in one C++ binary, Raft per partition with fsync; BSL and an enterprise licence for Tiered Storage; lags new KIPs (no share groups, no KIP-848 in the lab's version) | [[redpanda-compared]] |
| L7 | Apache Kafka | partitions that scale out, retention with no time limit and tiered storage, Connect, Streams, Debezium, every managed offering, Apache 2.0 | the whole course |

Two cells deserve a note. **SQS FIFO** is described by AWS as "exactly-once processing" ([[cloud-services-compared]]); in the terms of [[transactions-and-exactly-once]] it is at-least-once delivery with a 5-minute deduplication window, which is why it sits in Q2 and not L3. And **NATS appears twice**, at Q4 and L1: JetStream is both a work queue and a log, and what puts it on the path is the shape of the system (many services, subjects, the edge), not the replay answer.

## Checking a branch on the node: share groups

Branch Q1 assumes the Kafka you run has share groups, and not every Kafka does: a 4.0 cluster had them only as early access, MSK's Express brokers on 4.2 do not support KIP-932 at all, and share-group dead-letter queues need 4.4 ([[share-groups]], [[cloud-services-compared]]). The feature level tells you before you design around it:

```console runnable
$ mkdir -p ~/lab/choosing

$ kafka-features.sh --bootstrap-server localhost:9092 describe | grep -E 'share.version|group.version'
Feature: group.version                             SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 59
Feature: share.version                             SupportedMinVersion: 0                SupportedMaxVersion: 2                FinalizedVersionLevel: 2                Epoch: 59
```

- **`kafka-features.sh ... describe`**: every feature the cluster knows, one line each ([[upgrades-and-features]]).
- **`SupportedMaxVersion`**: the highest level this broker's software can run. **`FinalizedVersionLevel`**: the level the cluster has switched on. Only the finalized level counts.
- **`group.version 1`**: the KIP-848 consumer protocol is on ([[rebalancing]]).
- **`share.version 2`**: share groups (level 1) with their dead-letter queues (level 2, Kafka 4.4). A cluster at level 0, or with no such line, has no share groups, and Q1 is closed to it until an upgrade.
- **`Epoch`**: an offset in the metadata log, the same on every line. Asked through a broker, as here, it is how far that broker has read the log, so it rises as the log grows and differs from node to node and run to run ([[upgrades-and-features]]). Compare levels, never epochs.

The same check works on a managed cluster you can reach with a Kafka client, and is quicker than reading a provider's version page: if a feature's finalized level is 0, the branch is closed whatever the marketing says.

## The flow is not the whole answer

The flow picks a primary platform. Three things it does not do:

- **It does not forbid two.** A system with commands and events often runs a queue and a log, with a bridge between them; [[rabbitmq-compared]] called it "Pick both", with the cost of two systems and a bridge. The last lesson of this module builds such a bridge.
- **It does not replace a test.** Every comparison module ended the same way: vendor benchmarks and "X vs Y" pages argue their side, and the scenario that decides is your own workload, run on the candidate ([[performance-testing]]).
- **It has a date.** Share groups moved a whole class of workloads from Q3 to Q1 in 2026; MSK's version page or a diskless product's limits page may move a branch next year. Re-check the cells that decide your case against the current docs.

```mistakes
- **Asking the conveniences first.** Subjects, a nicer CLI or a familiar client do not matter if the data must be replayed for seven years.
- **Choosing share groups without checking share.version.** A cluster at level 0 has none, and an MSK Express cluster does not support KIP-932.
- **Sending exactly-once work to a diskless product without reading its limits.** Transactions and compaction are where they differ.
- **Reading SQS FIFO's "exactly-once processing" as Kafka's exactly-once.** It is deduplication in a window, on one queue.
- **Treating the flow's answer as permanent.** Versions and limits change; the decision is as current as the docs it rests on.
```

## Practice

```quiz
id: df-order
question: Why does the flow ask about replay before anything else?
options:
  - Because replay is the most common requirement
  - text: 'Because it removes a whole family at once: a queue cannot give a message back after it was handled, a log can'
    correct: true
  - Because Kafka is the only product with replay
  - Because it is the cheapest to check
explain: Hard constraints first, conveniences last.
```

```quiz
id: df-managed
question: A team on AWS with nobody to run brokers needs Kafka Connect and Kafka clients for an event log. Which branch?
options:
  - L3, self-run Kafka for exactly-once
  - text: L2, managed Kafka, after checking the version and KIPs it offers
    correct: true
  - Q2, SQS
  - L6, Redpanda
explain: The Kafka ecosystem points at Kafka; ops=managed points at a managed Kafka. SQS has no replay.
```

```quiz
id: df-share-version
question: 'kafka-features.sh shows `share.version ... FinalizedVersionLevel: 1`. What does the cluster offer?'
options:
  - No share groups
  - text: Share groups, but not their dead-letter queues, which need level 2 (Kafka 4.4)
    correct: true
  - Share groups and dead-letter queues
  - Only the KIP-848 consumer protocol
explain: Only the finalized level counts; level 2 adds the DLQs.
```

```quiz
id: df-sqs-fifo
question: Why does SQS FIFO sit in the queue branch and not in L3, despite AWS describing it as exactly-once processing?
options:
  - Because it is slower
  - text: Because it is at-least-once delivery with a 5-minute deduplication window on one queue; it does not commit a step's outputs with its input position
    correct: true
  - Because it cannot keep order
  - Because it has no Kafka API
explain: L3 is about read-process-write loops whose outputs and offsets commit together.
```

```quiz
id: df-redpanda-late
question: Why is Redpanda's branch late in the flow?
options:
  - It cannot run the Kafka API
  - text: 'Its advantages are real but conditional: a licence that some companies rule out, newer KIPs that lag, and benchmark claims that only your own test can settle'
    correct: true
  - It has no replay
  - It only runs in the cloud
explain: A late branch wins when nothing earlier decided and the licence allows it.
```

```task
id: df-features
title: Can this cluster take the queue branch?
goal: |
  Before sending a work queue to share groups, check the node's Kafka. Save the one line `kafka-features.sh` prints for `share.version` to `~/lab/choosing/share.txt`, nothing else.
folder: /home/learner/lab/choosing
setup: |
  mkdir -p /home/learner/lab/choosing
  rm -f /home/learner/lab/choosing/share.txt
hints:
  - "`kafka-features.sh --bootstrap-server localhost:9092 describe`"
  - "`grep share.version` keeps only that line."
checks:
  - name: the share.version line, finalized at 2
    run: cat /home/learner/lab/choosing/share.txt
    match: 'Feature: share\.version\s+SupportedMinVersion: 0\s+SupportedMaxVersion: 2\s+FinalizedVersionLevel: 2\s+Epoch: [0-9]+'
solution: |
  kafka-features.sh --bootstrap-server localhost:9092 describe | grep share.version > ~/lab/choosing/share.txt
```

```task
id: df-profiles
title: Six profiles on the flow
goal: |
  Place each profile on the flow and write one product per line to `~/lab/choosing/flow.txt`, as `p1=<product>` to `p6=<product>`, in order, using only these names: `kafka`, `share-groups`, `redpanda`, `diskless`, `rabbitmq`, `nats`, `pulsar`, `redis-streams`, `sqs`, `servicebus`, `pubsub`, `kinesis`, `eventhubs`, `managed-kafka`.

  - **p1**: no replay. Jobs must be routed to worker pools by patterns over their type (`invoice.*.eu`), with two priority levels and a 10-minute delay before a retry. Self-hosted. The existing Python services already speak AMQP.
  - **p2**: no replay. The company runs Kafka 4.4 with `share.version` 2, the jobs are already records in a topic, they have no order, retries may come at once, and failures should land in a dead-letter topic.
  - **p3**: a log of IoT readings on AWS, read by two serverless functions, kept 3 days, a few hundred records a second. Nobody runs brokers, and no Kafka client, Connect or Streams is involved.
  - **p4**: 2 GB/s of application logs in AWS across three zones, read by batch analytics a few seconds later; the cross-zone bill is most of the cost; no transactions, no compacted topics.
  - **p5**: a read-process-write pipeline whose output records and input offsets must commit together, produce latency under 20 ms, a self-run platform team, Apache-licensed software only.
  - **p6**: no replay, on Azure, nobody runs brokers, and each customer's commands must be processed in order by a pool of workers.
setup: |
  mkdir -p /home/learner/lab/choosing
  rm -f /home/learner/lab/choosing/flow.txt
folder: /home/learner/lab/choosing
hints:
  - "p1: routing patterns, priorities and delayed retries over AMQP are branch Q3."
  - "p2: already on Kafka at share.version 2, no order, DLQ wanted: branch Q1. p6: a managed queue on Azure with per-customer order is Service Bus with sessions (Q2)."
  - "p3: ops=managed, no Kafka ecosystem, retention within the cap: the cloud's log on AWS (L2). p4: seconds of latency and a cross-zone bill: L4. p5: exactly-once with millisecond latency: L3."
checks:
  - name: p1 and p2, the queue branch with routing and on Kafka
    run: sed -n 1,2p /home/learner/lab/choosing/flow.txt
    expect: |
      p1=rabbitmq
      p2=share-groups
  - name: p3 and p4, a managed log and a cost-driven log
    run: sed -n 3,4p /home/learner/lab/choosing/flow.txt
    expect: |
      p3=kinesis
      p4=diskless
  - name: p5 and p6, exactly-once and a managed ordered queue
    run: sed -n 5,6p /home/learner/lab/choosing/flow.txt
    expect: |
      p5=kafka
      p6=servicebus
  - name: six lines
    run: wc -l < /home/learner/lab/choosing/flow.txt | tr -d ' '
    expect: "6"
solution: |
  printf 'p1=rabbitmq\np2=share-groups\np3=kinesis\np4=diskless\np5=kafka\np6=servicebus\n' > ~/lab/choosing/flow.txt
```
