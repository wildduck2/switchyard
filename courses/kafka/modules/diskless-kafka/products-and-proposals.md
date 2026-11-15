---
id: products-and-proposals
title: The products and the proposals
summary: "Five products and one Apache proposal write Kafka's log to object storage, and they differ where the last lessons said they would: who sequences the batches, which store holds the metadata, and whether transactions and compaction work. Read each one from its own docs, flagging vendor claims as vendor claims, read KIP-1150 and its follow-ups as they stand today, compare with how Pulsar, RabbitMQ, NATS and Redis keep their logs, and decide when a diskless design is the right choice and when classic Kafka is."
minutes: 40
objectives:
  - Describe WarpStream, AutoMQ, Bufstream, Redpanda Cloud Topics and Aiven's diskless topics and Inkless, from their own documentation, with vendor claims marked
  - Name the metadata or sequencing component of each design, and the state of KIP-1150, KIP-1163 and KIP-1164 today
  - Say which designs support transactions and compaction, and which state their limits
  - Compare how Pulsar, RabbitMQ streams, NATS JetStream and Redis Streams store their logs
  - Decide between a diskless design and classic Kafka for a workload, from its latency, feature and cost needs
sources:
  - title: "KIP-1150: Diskless Topics"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1150:+Diskless+Topics
  - title: "KIP-1163: Diskless Core"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1163:+Diskless+Core
  - title: "KIP-1164: Diskless Coordinator"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1164:+Diskless+Coordinator
  - title: "Confluent acquires WarpStream (vendor blog)"
    url: https://www.confluent.io/blog/confluent-acquires-warpstream/
  - title: "WarpStream: architecture (vendor documentation)"
    url: https://docs.warpstream.com/warpstream/overview/architecture
  - title: "WarpStream: protocol and feature support (vendor documentation)"
    url: https://docs.warpstream.com/warpstream/kafka/reference/protocol-and-feature-support.md
  - title: "WarpStream: compacted topics (vendor documentation)"
    url: https://docs.warpstream.com/warpstream/kafka/reference/protocol-and-feature-support/compacted-topics.md
  - title: "AutoMQ on GitHub (vendor README)"
    url: https://github.com/AutoMQ/automq
  - title: "AutoMQ: architecture overview (vendor documentation)"
    url: https://docs.automq.com/automq/architecture/overview
  - title: "Jepsen: Bufstream 0.1.0"
    url: https://jepsen.io/analyses/bufstream-0.1.0
  - title: "CoreWeave acquires Bufstream (Buf blog)"
    url: https://buf.build/blog/coreweave-acquires-bufstream
  - title: "Redpanda: Cloud Topics (vendor documentation)"
    url: https://docs.redpanda.com/streaming/current/develop/manage-topics/cloud-topics/
  - title: "Aiven: diskless topics architecture (vendor documentation)"
    url: https://aiven.io/docs/products/kafka/diskless/concepts/diskless-topics-architecture
  - title: "Aiven: diskless topics limitations (vendor documentation)"
    url: https://aiven.io/docs/products/kafka/diskless/concepts/limitations
  - title: "Aiven changelog: diskless topics generally available (vendor source)"
    url: https://aiven.io/changelog/f94d1c50-e81f-4787-a273-2fd9c45ec2e0
  - title: "Aiven: batching and delivery in diskless topics (vendor documentation)"
    url: https://aiven.io/docs/products/kafka/diskless/concepts/batching-and-delivery
  - title: "Inkless on GitHub (Aiven's fork)"
    url: https://github.com/aiven/inkless
  - title: "Pulsar: tiered storage overview"
    url: https://pulsar.apache.org/docs/next/tiered-storage-overview/
  - title: "RabbitMQ: streams"
    url: https://www.rabbitmq.com/docs/streams
  - title: "NATS: JetStream"
    url: https://docs.nats.io/nats-concepts/jetstream
  - title: "Redis: streams"
    url: https://redis.io/docs/latest/develop/data-types/streams/
---

Nothing in this lesson runs one of these products: they are commercial services, or need an object store and a licence the lab does not have. What follows comes from each one's own pages, and every claim from a vendor about its own product is marked as such. The tasks check your reading.

## WarpStream

**What it is.** A reimplementation of the Kafka protocol, not a fork of Kafka's code. Its agent is "a single stateless binary" that talks only to object storage and WarpStream's "Cloud Metadata Store". Confluent announced it had acquired WarpStream on 9 September 2024, Jay Kreps calling it "an innovative Kafka-compatible streaming solution with a unique architecture".

**Where things run.** The agents run in the customer's own cloud account ("customer data is never sent outside the customer VPC"); the control plane, with the metadata, runs in WarpStream's cloud. "Any Agent can act as the leader for any topic", commit offsets for any consumer group or act as the cluster's coordinator, so Kafka requests such as `ElectLeaders` and `AlterPartitionReassignments` "have no meaning or value when using WarpStream" (feature support page).

**Features (vendor documentation).** "WarpStream supports Apache Kafka transactions and Exactly Once Semantics." Compacted topics are supported with an algorithm "very similar" to Kafka's, with limits: no conversion between `delete` and `compact`, "The smallest max.compaction.lag.ms supported in WarpStream is 2 hours", and duplicates may remain beyond "3 million distinct keys in a topic-partition within a file" or "128GiB of uncompressed data in a single partition". Every Kafka request has a maximum timeout of 15 s, except JoinGroup and SyncGroup.

**Latency (vendor documentation).** The previous lesson's table: produce p50 250 ms and p99 500 ms by default, under 80 ms and 150 ms with S3 Express One Zone.

## AutoMQ

**What it is.** "AutoMQ is a fork of the open-source Apache Kafka", under the Apache 2.0 licence. It keeps Kafka's code above the storage layer and replaces the log with **S3Stream**, "a custom-developed streaming storage library", which leaves "completely stateless Broker nodes". Because it is Kafka's own code, it keeps Kafka's partitions and leaders; what moves is the storage, so a reassignment copies no data.

**The WAL.** Object storage alone is slow for small writes, so S3Stream writes first to a write-ahead log, then to object storage. "For AutoMQ Open Source, only S3-compatible storage services are supported as WAL storage options", with "Hundred-millisecond" latency. The commercial editions add EBS and Regional EBS WALs ("Sub-millisecond") and NFS WALs ("Millisecond-level").

**Vendor claims.** "100% Kafka Compatible"; "AutoMQ eliminates cross-AZ traffic costs on AWS and GCP"; "10x Cost Savings and Scaling in Seconds" compared with Kafka. The README is also frank about the trade: "AutoMQ defaults to running on S3 directly, resulting in hundreds of milliseconds of latency", while "The enterprise version offers single-digit millisecond latency".

## Bufstream

**What it is.** A Kafka-compatible system first built by Buf, the Protobuf tooling company. Jepsen's analysis of version 0.1.0 (12 November 2024) describes three parts: an agent, "a stateless service which provides the Kafka API"; the object store, which "stores chunks of records as they are written"; and a coordination service, "(presently etcd)", which "helps agents establish which chunks in storage are committed". With `acks=1` or `acks=all`, a write is acknowledged once "Bufstream is certain the write is durably persisted".

**What Jepsen found.** Five issues in Bufstream itself, among them stuck consumers and lost transaction writes; "As of version 0.1.3, all five issues are resolved." It also found problems in **Kafka's** transaction protocol (KAFKA-17754): Bufstream "continues to exhibit aborted reads, lost writes, and torn transactions", which Kafka's engineers believed KIP-890 "will likely fix". It is an independent test rather than a vendor's own claim, and it shows that implementing Kafka's transactions faithfully also inherits Kafka's protocol bugs.

**Today.** Buf's post of 8 May 2026 announces that CoreWeave acquired Bufstream, adding it to its own platform; Buf keeps its schema registry and Protobuf tools. Bufstream's documentation pages on buf.build now redirect to that post, and the post does not say whether Bufstream stays available to other customers.

## Redpanda Cloud Topics

**What it is.** A per-topic storage mode of Redpanda (the broker of [[redpanda-compared]]): "Cloud Topics are "diskless" Redpanda topics that enable you to store data directly to object storage". "Starting in v26.1", and "This feature requires an enterprise license". They also need an object store, which the lab does not have, so the lab's Redpanda does not run them.

**How.** `redpanda.storage.mode=cloud`, set at creation only. "With Cloud Topics, data from the client is not acknowledged until it is uploaded to object storage." End-to-end latency "can range from 500 ms to as high as a few seconds", generally "1-2 seconds with public cloud stores". "Once created, a Cloud Topic cannot be converted back to a standard Redpanda topic"; from v26.2 one can be converted to and from a Tiered Storage v2 topic.

**Vendor claim.** "This eliminates over 90% of the cost of replicating data over network links in multi-AZ clusters." The docs do not state transaction or compaction support for Cloud Topics; check before relying on either.

## Aiven: diskless topics and Inkless

**Inkless** is Aiven's "Fork of Apache Kafka implementing KIP-1150 -- Diskless Topics". It is published for reading, not as a product: "Inkless is not supposed to be a long-term fork. We don't accept patches", "The code is open exclusively for information purposes", and "We actively work on contributing these changes to Apache Kafka".

**Aiven's managed diskless topics** run that design. A Batch Coordinator "assigns offsets to message batches", tracks where each batch is stored, and "has a single leader that handles updates and preserves message order across the cluster". Aiven's announcement of general availability (8 October 2025, for bring-your-own-cloud deployments on AWS and Google Cloud) says the service "Runs a PostgreSQL-based coordinator, managed as a service integration". Brokers write batches after "typically 250 milliseconds" or "commonly 8 MB", and acknowledge only after the object store has them.

**Limits, as Aiven lists them:** "Transactions are not supported for produce or consume operations." "Compacted topics are not supported." "Kafka Streams state stores are not supported." "You cannot switch a diskless topic back to a classic topic."

## The Apache proposals today

As the Kafka wiki shows them on the day this lesson was written:

| KIP | What | State on its page |
| --- | --- | --- |
| KIP-1150, Diskless Topics | the motivation and the new topic type; "the same external semantics" for ordering, idempotence, transactions, consumer and share groups | **Accepted**; JIRA KAFKA-19161; no release named |
| KIP-1163, Diskless Core | the write and read paths, `diskless.enable` (at creation only), the 250 ms / 4 MiB buffer, P50 ~500 ms target | **Under Discussion** |
| KIP-1164, Diskless Coordinator | offsets, batch metadata and producer state in `__diskless_metadata`, SQLite as a local cache | **Under Discussion** |
| KIP-1272, compacted topics in tiered storage | the route KIP-1150 names for compaction | **Under Discussion** |

So Apache Kafka has agreed that diskless topics belong in it, and is still designing them. Kafka 4.4, the lab's version, has none: the closest it ships is tiered storage ([[retention-and-tiered-storage]]). Check the wiki for later states before you plan around a release.

## Side by side

| Design | Code base | Metadata and sequencing | Transactions | Compaction | Licence |
| --- | --- | --- | --- | --- | --- |
| Classic Kafka | Apache Kafka | the partition leader; KRaft for cluster metadata | yes | yes | Apache 2.0 |
| KIP-1150 family | Apache Kafka, proposed | Diskless Coordinator on `__diskless_metadata` | planned, transaction v2 only | planned, via tiered storage | Apache 2.0 |
| WarpStream | reimplementation | WarpStream's Cloud Metadata Store (control plane) | yes (vendor) | yes, with stated limits (vendor) | commercial |
| AutoMQ | fork of Kafka | Kafka's leaders, storage in S3Stream | "100% Kafka Compatible" (vendor) | same claim | Apache 2.0 |
| Bufstream | reimplementation | etcd (in Jepsen's 0.1.0 analysis) | yes; tested by Jepsen | not stated in the sources read | commercial; now CoreWeave's |
| Redpanda Cloud Topics | Redpanda | not stated | not stated | not stated | enterprise licence |
| Aiven diskless | Inkless, Kafka fork | Batch Coordinator, with Aiven-managed PostgreSQL | no | no | managed service |

The columns where the cells differ are the ones that matter for choosing: a design that does not support transactions cannot run the exactly-once pipelines of [[transactions-and-exactly-once]], and one without compaction cannot hold the tables of [[compaction-and-tables]] or a Kafka Streams state store's changelog.

```mistakes
- **Treating "Kafka-compatible" as "has every Kafka feature".** Transactions, compaction and Streams state differ between products; read each one's limits.
- **Quoting vendor savings as measurements.** "Over 90%", "10x" and "eliminates cross-AZ traffic costs" are the vendors' own words.
- **Planning on KIP-1150 in a release.** It is accepted; its core and coordinator KIPs are under discussion, and 4.4 has no diskless topics.
- **Forgetting that some conversions are one-way.** Aiven diskless and Redpanda Cloud Topics cannot become classic topics again; KIP-1163's `diskless.enable` is set only at creation.
- **Choosing diskless on Azure for the network bill.** Azure does not charge cross-zone traffic; the case rests on storage and elasticity there.
```

## How others do it

None of the brokers compared in this part writes its log straight to object storage; the closest offload old data, as Kafka's tiered storage does:

| System | Where the log lives | Object storage |
| --- | --- | --- |
| Pulsar | BookKeeper ledgers on bookies' disks | tiered storage offloads sealed segments ("the segments of the log are copied one by one to tiered storage") to S3, GCS or Azure; the active segment stays in BookKeeper |
| RabbitMQ streams | "Streams always store data on disk", "persistent and replicated", a leader and replicas | none for streams |
| NATS JetStream | streams "configurable for storage (memory or disk)", replicated | its Object Store is built **on** streams, the reverse |
| Redis Streams | a Redis data type that "acts like an append-only log", in the server's memory with its persistence and replication | none |
| Redpanda | local disk, Raft per partition | Tiered Storage, and Cloud Topics (above) |

When you would pick one of them for this reason: Pulsar when you want storage and serving split and old data offloaded by design, without giving up low-latency writes to bookies; the others when the log is small or short-lived enough that its replication bill does not matter.

## When you would pick a diskless design over classic Kafka, and the reverse

Pick a **diskless design** when:

- **The cross-zone bill dominates.** High-throughput topics in AWS or Google Cloud, replicated across three zones, where the last lesson's 2 GB of replication per GB written is most of the cost. On Azure, which "does not charge cross-AZ traffic", the main reason is gone.
- **Latency of half a second to a couple of seconds is fine.** Logs, metrics, clickstreams, CDC into a lake, anything read in batches by analytics.
- **You want elastic brokers.** Stateless agents scale in and out with load, without reassignments that copy data.
- **The features you need are supported by the product you pick.** Read its limits page: Aiven's has no transactions or compaction; WarpStream states compaction limits; the Apache version is still under discussion.

Keep **classic Kafka** when:

- **Produce latency must be milliseconds.** Payments, request-reply, operational events a user is waiting for. A diskless design reaches tens of milliseconds only by moving back to single-zone storage or a disk.
- **You rely on transactions, compaction or Kafka Streams state** and the diskless product you could use does not support them, or has not been tested as Bufstream was.
- **You run outside a cloud, or in one that does not bill cross-zone traffic.** On your own hardware there is no per-gigabyte zone charge to save, and an object store may be the slowest thing you own.
- **You need the open-source Apache Kafka you can run anywhere today.** The KIP-1150 family is not released; AutoMQ is the open-source fork that exists now, with the S3 WAL's latency.

Many teams end with both: classic topics for the low-latency, transactional core, and diskless topics (KIP-1150 allows them side by side in one cluster) or a diskless product for the bulk streams.

## Practice

```quiz
id: pp-warp
question: What is WarpStream?
options:
  - A fork of Apache Kafka under Apache 2.0
  - text: A reimplementation of the Kafka protocol with stateless agents in the customer's cloud and a metadata store in WarpStream's, acquired by Confluent in 2024
    correct: true
  - A Redpanda feature
  - An Apache Kafka KIP
explain: The agents write to object storage; the control plane holds the metadata.
```

```quiz
id: pp-automq
question: Which statement about AutoMQ is right?
options:
  - It is closed source
  - text: It is a fork of Apache Kafka under Apache 2.0 that replaces the log with S3Stream; its open-source edition supports only S3-compatible storage as its WAL
    correct: true
  - It has no partitions
  - It needs etcd
explain: The commercial editions add EBS and NFS WALs for lower latency.
```

```quiz
id: pp-aiven
question: Which of these does Aiven list as unsupported on its diskless topics?
options:
  - text: Transactions
    correct: true
  - text: Compacted topics
    correct: true
  - text: Kafka Streams state stores
    correct: true
  - Consumer groups
explain: Its limitations page lists all three, plus switching back to a classic topic.
```

```quiz
id: pp-kip
question: What state are KIP-1150 and KIP-1163 in, on their wiki pages?
options:
  - Both released in Kafka 4.4
  - Both rejected
  - text: KIP-1150 accepted; KIP-1163 under discussion
    correct: true
  - KIP-1150 under discussion; KIP-1163 accepted
explain: The idea is agreed; the design of the core and the coordinator is not yet voted.
```

```quiz
id: pp-jepsen
question: What did Jepsen's Bufstream 0.1.0 analysis find about transactions?
options:
  - Nothing; all passed
  - text: Bufstream bugs that were fixed by 0.1.3, and problems in Kafka's own transaction protocol that Bufstream inherits
    correct: true
  - That Bufstream does not support transactions
  - That etcd lost data
explain: KAFKA-17754, which KIP-890 was expected to fix.
```

```quiz
id: pp-azure
question: A team runs Kafka on Azure across three zones. Why is the cross-zone argument for diskless weak there?
options:
  - Azure has no object storage
  - text: KIP-1150 notes that Azure does not charge cross-AZ traffic
    correct: true
  - Azure has only one zone per region
  - Diskless designs do not run on Azure
explain: Storage cost and elasticity remain as reasons; the network bill does not.
```

```task
id: pp-components
title: Who keeps the metadata
goal: |
  Write `~/lab/diskless/components.txt` with six lines, in this order, each `name=value`, from this lesson's reading:

  - `warpstream=` `control-plane` or `etcd` or `postgresql` or `kafka-topic`: where WarpStream's metadata lives
  - `bufstream=` the same choice, for Bufstream 0.1.0 as Jepsen describes it
  - `aiven=` the same choice, for the store Aiven manages for its diskless topics' metadata
  - `kip1164=` the same choice, for KIP-1164's source of truth
  - `kip1150=` `accepted` or `under-discussion`
  - `kip1163=` `accepted` or `under-discussion`
folder: /home/learner/lab/diskless
setup: |
  mkdir -p /home/learner/lab/diskless
  rm -f /home/learner/lab/diskless/components.txt
hints:
  - "KIP-1164 keeps its truth in `__diskless_metadata`, a Kafka topic."
checks:
  - name: components.txt has the six answers
    run: cat /home/learner/lab/diskless/components.txt
    expect: |
      warpstream=control-plane
      bufstream=etcd
      aiven=postgresql
      kip1164=kafka-topic
      kip1150=accepted
      kip1163=under-discussion
solution: |
  mkdir -p ~/lab/diskless
  printf '%s\n' warpstream=control-plane bufstream=etcd aiven=postgresql kip1164=kafka-topic kip1150=accepted kip1163=under-discussion > ~/lab/diskless/components.txt
```

```task
id: pp-choose
title: Choose a design
goal: |
  For each workload, write `diskless` or `classic` to `~/lab/diskless/choice.txt`, one line each, `s1=` to `s4=`, in order:

  - `s1`: clickstream at 400 MB/s on AWS across three zones, read hourly by a lake loader; 2 seconds of delay is fine.
  - `s2`: a payment service that needs produce p99 under 20 ms and exactly-once transactions between topics.
  - `s3`: a compacted topic holding the latest customer profile per key, on Aiven's diskless topics.
  - `s4`: application logs at 200 MB/s on Google Cloud across three zones, no transactions, no compaction, read by a search indexer that tolerates a second of delay.
folder: /home/learner/lab/diskless
setup: |
  mkdir -p /home/learner/lab/diskless
  rm -f /home/learner/lab/diskless/choice.txt
hints:
  - "Check latency first, then the features the product supports, then the network bill."
checks:
  - name: choice.txt has the four choices
    run: cat /home/learner/lab/diskless/choice.txt
    expect: |
      s1=diskless
      s2=classic
      s3=classic
      s4=diskless
solution: |
  mkdir -p ~/lab/diskless
  printf '%s\n' s1=diskless s2=classic s3=classic s4=diskless > ~/lab/diskless/choice.txt
```
