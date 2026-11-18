---
id: pulsar-architecture
title: "Pulsar: brokers, bookies and namespaces"
summary: "Apache Pulsar splits what a Kafka broker does in two: stateless brokers that serve clients, and Apache BookKeeper bookies that store the data as ledgers. Topics live in namespaces inside tenants, and brokers own them in bundles they can hand off in milliseconds. This lesson reads that design from Pulsar's own docs, sets every part against the Kafka part you know, and covers tiered storage, geo-replication, Pulsar Functions and Pulsar IO. Pulsar does not run in this sandbox; the tasks are done on Kafka and in an answer file."
minutes: 35
objectives:
  - Name Pulsar's brokers, bookies, ledgers, the managed ledger and the metadata store, and say which part holds the data
  - Read a topic name as persistent://tenant/namespace/topic and say what tenants, namespaces and bundles are for
  - Set ensemble, write quorum and ack quorum against Kafka's replication factor, acks=all and min.insync.replicas
  - Say how Pulsar retains messages by default and how that differs from Kafka's retention
  - Describe Pulsar's tiered storage, geo-replication, Functions and IO against Kafka's tiered storage, MirrorMaker 2, Streams and Connect
sources:
  - title: "Pulsar docs: architecture overview"
    url: https://pulsar.apache.org/docs/next/concepts-architecture-overview/
  - title: "Pulsar docs: multi-tenancy"
    url: https://pulsar.apache.org/docs/next/concepts-multi-tenancy/
  - title: "Pulsar docs: broker load balancing (bundles)"
    url: https://pulsar.apache.org/docs/next/administration-load-balance/
  - title: "Pulsar docs: ZooKeeper and BookKeeper administration (persistence policies)"
    url: https://pulsar.apache.org/docs/next/administration-zk-bk/
  - title: "Pulsar docs: messaging concepts (retention and expiry)"
    url: https://pulsar.apache.org/docs/next/concepts-messaging/
  - title: "Pulsar docs: tiered storage overview"
    url: https://pulsar.apache.org/docs/next/tiered-storage-overview/
  - title: "Pulsar docs: geo-replication"
    url: https://pulsar.apache.org/docs/next/concepts-replication/
  - title: "Pulsar docs: administer geo-replication"
    url: https://pulsar.apache.org/docs/next/administration-geo/
  - title: "Pulsar docs: Pulsar Functions overview"
    url: https://pulsar.apache.org/docs/next/functions-overview/
  - title: "Pulsar docs: Pulsar Functions concepts"
    url: https://pulsar.apache.org/docs/next/functions-concepts/
  - title: "Pulsar docs: Pulsar IO overview"
    url: https://pulsar.apache.org/docs/next/io-overview/
  - title: "Apache Pulsar downloads and release lines"
    url: https://pulsar.apache.org/download/
resources:
  - title: "Apache BookKeeper"
    url: https://bookkeeper.apache.org/
    kind: docs
    note: The storage system under Pulsar, with its own docs on ledgers, bookies and quorums.
---

## Why Pulsar is here and not in the sandbox

Apache Pulsar (Apache 2.0) is the other open-source log-based platform people weigh against Kafka. Its latest release is **5.0.1** (26 October 2026), and 5.0 and 4.0 are its LTS lines. A Pulsar standalone server packs a broker, a bookie and a metadata store into one JVM, and it does not fit beside Kafka in this course's 2 GB node, so this lesson and the next teach Pulsar from its documentation, and every hands-on step is done on the Kafka you already run.

Pulsar's docs pages cited here are the "next" version of the docs, the one that tracks the current release.

## Two kinds of server

A Kafka broker does everything: it accepts producers, serves consumers and stores each partition's log on its own disk. Pulsar splits that job:

```
            producers and consumers
                      |
          +-----------+-----------+
          |           |           |
      [broker]    [broker]    [broker]        stateless: serve clients, own topics
          |           |           |
   -------+-----------+-----------+-------
          |      |      |      |
      [bookie] [bookie] [bookie] [bookie]     BookKeeper: store ledgers
                      |
             [metadata store]                 Oxia, ZooKeeper, or RocksDB in standalone
```

- **Brokers**: "The Pulsar message broker is a stateless component." A broker runs an HTTP server for the admin REST API and topic lookups, and a dispatcher, "an asynchronous TCP server over a custom binary protocol". It serves reads from a cache of recent entries and goes to BookKeeper only when a consumer is further behind than the cache holds.
- **Bookies**: "A BookKeeper cluster consisting of one or more bookies handles persistent storage of messages." Each bookie writes to a **journal** first ("journal files contain BookKeeper transaction logs") and to its **ledger directories** in the background; the docs suggest small fast SSDs for the journal and big disks for the ledgers.
- **Metadata store**: "maintains all the metadata of a Pulsar cluster". Its backends are Oxia (recommended), ZooKeeper, and RocksDB for standalone. A separate **configuration store** holds what spans clusters: clusters, tenants, namespaces.

The Kafka equivalents: a broker is both of Pulsar's first two boxes, and KRaft's controller quorum ([[kraft-and-the-controller]]) plays the metadata store's part, inside Kafka itself.

## Ledgers: how a topic is stored

A **ledger** is BookKeeper's unit of storage: "A ledger is an append-only data structure with a single writer" whose entries are spread over several bookies. Once closed, a ledger is read-only, and when its entries are no longer needed "the whole ledger can be deleted from the system."

A topic is a **managed ledger**, a library that "represents the storage layer for a single topic": a list of ledgers, of which only the last is open for writes. The broker that owns the topic is that ledger's single writer. When it closes one ledger and opens the next, the closed one is a **segment** of the topic's log.

Set this beside [[the-log-on-disk]]: a Kafka partition is a directory of segment files on one broker, copied to followers. A Pulsar topic is a list of ledgers, each written to a set of bookies chosen when it opens, so a topic's data is striped over many bookies and no single machine holds all of it.

## Quorums against acks and min.insync.replicas

Each namespace has a **persistence policy** of three numbers, set with `pulsar-admin namespaces set-persistence my-tenant/my-ns -e 3 -w 3 -a 3`:

| Pulsar | Meaning (Pulsar docs) | Closest Kafka setting |
| --- | --- | --- |
| Ensemble **E** (`-e`) | "Number of bookies to use for storing entries in a ledger" | none: Kafka keeps a partition on the same replicas until it is reassigned |
| Write quorum **Qw** (`-w`) | "Replication factor for storing entries (messages) in a ledger" | `replication.factor` |
| Ack quorum **Qa** (`-a`) | "Number of guaranteed copies (acks to wait for before a write is considered completed)" | `acks=all` with `min.insync.replicas` ([[delivery-guarantees]]) |

The rule is **E ≥ Qw ≥ Qa**. With E larger than Qw, entries are striped: E = 5, Qw = 3 writes each entry to 3 of the 5 bookies, a different 3 for successive entries.

The difference that matters: Kafka's `acks=all` waits for the whole in-sync set, and `min.insync.replicas` only says how small that set may get before writes are refused. Pulsar's Qa is a fixed count of copies per write, whatever the other bookies are doing.

## Tenants, namespaces and bundles

Every Pulsar topic has a four-part name:

```
persistent://acme/payments/refunds
|            |    |        |
|            |    |        topic
|            |    namespace
|            tenant
persistent or non-persistent (memory only)
```

- **Tenant**: "an administrative unit for allocating capacity and enforcing an authentication or authorization scheme", and the list of clusters it may use.
- **Namespace**: a group of topics in a tenant. "The configuration policies set on a namespace apply to all the topics created in that namespace": retention, TTL, persistence, replication clusters. The docs add that retention and storage-quota policies are "only available at a namespace level".
- Topics are created automatically when a client first uses them, and `non-persistent://` topics keep messages in memory only.

Kafka has no tenants or namespaces. Teams share a cluster by topic-name prefixes and prefixed ACLs ([[security]]), and every setting is per topic or per broker ([[configuration-and-tuning]]).

**Bundles** are how brokers share the topics. A namespace's hash range is cut into bundles ("Default is 32"), and a topic goes to the bundle its name hashes into. "Each bundle is independent of the others and thus is independently assigned to different brokers." A busy bundle can be split in two ("bundles can be split but not merged"), and a bundle can be **unloaded**: "closing topics, releasing ownership, and reassigning topics to a new broker", which clients see as "a small latency blip, typically in the order of tens of milliseconds."

That is the payoff of a stateless broker. Moving a topic to another broker moves ownership, not data, because the data is on the bookies. Moving a Kafka partition to another broker copies its whole log ([[reassignment-and-scaling]]).

## Retention: deleted once acknowledged

Kafka keeps a record for `retention.ms` or `retention.bytes`, whether anyone has read it ([[the-log-on-disk]]). Pulsar's default is the reverse: "acknowledged messages are deleted and unacknowledged messages are retained." Two namespace policies change it:

- **Retention** keeps acknowledged messages for a set time or size, so a new subscription or a reader can replay them.
- **Expiry (TTL)** drops *unacknowledged* messages after a set time, so a dead subscription does not keep its backlog for ever.

So a Pulsar namespace with no retention policy behaves like a queue: once every subscription has acknowledged a message, it is gone. Set a retention policy and it behaves like a Kafka topic. The task below does that conversion the other way: a Pulsar retention policy written as a Kafka topic setting.

## Tiered storage

Pulsar offloads closed ledgers to object storage: "All segments of the log (apart from the current segment) written to tiered storage can be offloaded." The offloaders are jclouds-based (Amazon S3, Google Cloud Storage, Azure, Aliyun OSS, and a generic S3-compatible one) and a Hadoop filesystem one. Offloading runs automatically from a namespace policy or by hand through the CLI and REST API, and after it "the messages within these ledgers remain accessible to Pulsar consumers and readers."

Kafka's tiered storage ([[retention-and-tiered-storage]]) is the same idea on closed segments, through a `RemoteStorageManager` plugin, GA since 3.9.

## Geo-replication

Pulsar replicates between clusters inside the brokers: messages are persisted locally, then "replicated asynchronously to the remote clusters by brokers." It is turned on with admin commands, not a separate process:

```sh
bin/pulsar-admin tenants create my-tenant --admin-roles my-admin-role --allowed-clusters us-west,us-east
bin/pulsar-admin namespaces create my-tenant/my-namespace
bin/pulsar-admin namespaces set-clusters my-tenant/my-namespace --clusters us-west,us-east
```

These are the docs' commands for a real Pulsar deployment, not for the sandbox. The first grants the tenant two clusters, the second makes a namespace, and the third replicates every topic in it to both. A producer can narrow one message's targets with `replicationClusters`. Topic names are the same in every cluster, there is no prefix to translate, and ordering "is guaranteed per producer."

Subscriptions are **local**: each cluster keeps its own cursors. **Replicated subscriptions** (the consumer sets `replicateSubscriptionState(true)`) keep a subscription's position "in sync across clusters within a sub-second timeframe", for failover, and they need two-way replication. A synchronous mode exists too: BookKeeper with a region-aware placement policy acknowledges a write only after a majority of data centers have it.

Set beside [[geo-replication]]: MirrorMaker 2 is a set of Connect connectors outside the brokers, remote topics carry the source alias as a prefix, and consumer offsets are translated by checkpoints.

## Pulsar Functions and Pulsar IO

- **Pulsar Functions**: "a serverless computing framework that runs on top of Pulsar". A function reads input topics, runs your code on each message and writes to output topics, in Java, Python or Go. Instances run as threads (Java only), processes, or Kubernetes StatefulSets under the **function workers**. Guarantees are at-most-once, **at-least-once (the default)** or effectively-once, which relies on broker deduplication and a Failover subscription. Functions have a per-function state store in BookKeeper and Java-only window functions. They are meant for "simple per-message computations"; joins and large state belong to an engine such as Flink ([[stream-processing-landscape]]).
- **Pulsar IO**: connectors, where "Source connectors feed data from external systems into Pulsar" and "Sink connectors feed data from Pulsar into external systems". They run on the same function workers, with the same three guarantees and `ATLEAST_ONCE` as the default; a sink keeps effectively-once only if it handles retries idempotently.

Kafka's equivalents are Kafka Streams, a library inside your application ([[kafka-streams-basics]]), and Kafka Connect, a separate worker cluster ([[kafka-connect]]). Pulsar runs both kinds of code on its own function workers.

## The map

| Kafka 4.4 | Pulsar 5.0 |
| --- | --- |
| broker: serves clients and stores partitions | broker (stateless) + bookies (BookKeeper) |
| KRaft controller quorum | metadata store: Oxia or ZooKeeper, plus a configuration store |
| partition log: segment files on each replica | managed ledger: a list of ledgers striped over bookies |
| `replication.factor`, `acks=all`, `min.insync.replicas` | E, Qw, Qa per namespace |
| topic | topic, in a namespace, in a tenant |
| partition | a partitioned topic is N internal topics; one non-partitioned topic can still feed many consumers (next lesson) |
| reassignment copies data | unloading a bundle moves ownership only |
| retention regardless of reads | deleted once acknowledged, unless a retention policy keeps it |
| tiered storage (KIP-405) | tiered storage offloaders |
| MirrorMaker 2 | geo-replication in the brokers |
| Kafka Streams, Connect | Pulsar Functions, Pulsar IO |

The price of Pulsar's split is more to run: brokers, bookies and a metadata store, each a cluster of its own. Pulsar's architecture comparisons against Kafka are mostly written by StreamNative, a company that sells Pulsar, and Kafka's by Confluent: both are vendor sources.

## A Pulsar policy written as a Kafka topic

You will not run Pulsar, but every Pulsar policy above has a Kafka form. A namespace that keeps acknowledged messages for two hours and its data in three copies becomes a Kafka topic with `retention.ms` of two hours. The replication factor has to stay 1 on this one-broker node:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic refunds --partitions 3 --config retention.ms=7200000
Created topic refunds.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name refunds --describe
Dynamic configs for topic refunds are:
  retention.ms=7200000 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:retention.ms=7200000}
```

- **`--config retention.ms=7200000`**: two hours in milliseconds, set on the topic at creation.
- **`Dynamic configs for topic refunds`**: only the settings made on the topic itself.
- **`synonyms={DYNAMIC_TOPIC_CONFIG:retention.ms=7200000}`**: where the value comes from, here the topic's own setting and nothing else. The default it overrides is Kafka's built-in `log.retention.hours=168` (seven days), but the tool lists the broker chain for `retention.ms` only from `log.retention.ms` on, and nothing sets that on this node, so no broker synonym shows ([[retention-and-tiered-storage]]).

The difference that stays: in Pulsar, a namespace with no retention deletes acknowledged messages; in Kafka, a topic always keeps records for its retention, read or not.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic refunds
```

```mistakes
- **Thinking a Pulsar broker stores data.** Bookies store it; a broker can be replaced without moving a byte.
- **Equating Qa with min.insync.replicas.** Qa is how many copies each write waits for; min.insync.replicas is the floor under the in-sync set that acks=all waits for.
- **Expecting a Pulsar topic to keep read messages.** By default acknowledged messages are deleted; set a retention policy to replay.
- **Looking for tenants in Kafka.** Kafka has none; prefixes and prefixed ACLs stand in for them.
- **Reading Pulsar Functions as a stream processor.** They are per-message functions; joins and large state need an engine.
- **Taking a vendor's Pulsar-versus-Kafka post as neutral.** StreamNative sells Pulsar and Confluent sells Kafka.
```

## Practice

```quiz
id: pa-stateless
question: A Pulsar broker that owns a topic is killed. What has to happen before another broker can serve the topic?
options:
  - The topic's data is copied from the dead broker's disk
  - text: Another broker takes ownership of the topic's bundle and reads the data from the bookies
    correct: true
  - A follower replica on another broker becomes leader
  - The topic is unavailable until the broker restarts
explain: Brokers are stateless; the data is in BookKeeper. In Kafka a follower replica is elected leader instead.
```

```quiz
id: pa-quorum
question: A namespace has E=5, Qw=3, Qa=2. How many bookies store each entry, and how many must confirm a write?
options:
  - 5 store it, 3 confirm
  - text: 3 store it, 2 confirm
    correct: true
  - 2 store it, 2 confirm
  - 5 store it, 2 confirm
explain: The ensemble is the set of bookies the ledger is striped over; each entry goes to Qw of them, and Qa acks complete the write.
```

```quiz
id: pa-name
question: In persistent://acme/payments/refunds, what is payments?
options:
  - The tenant
  - text: The namespace, where retention, TTL, persistence and replication policies are set
    correct: true
  - A partition
  - The cluster
explain: The tenant is acme and the topic refunds.
```

```quiz
id: pa-retention
question: A Pulsar namespace has no retention policy, and every subscription has acknowledged a message. What happens to it?
options:
  - It is kept for seven days, like a Kafka topic
  - text: It can be deleted; only unacknowledged messages are retained by default
    correct: true
  - It moves to tiered storage
  - It is kept until TTL expires
explain: TTL is for unacknowledged messages. Kafka keeps records for their retention whether they were read or not.
```

```quiz
id: pa-bundle
question: Why can Pulsar move a busy topic to another broker in tens of milliseconds, where Kafka's reassignment can take hours?
options:
  - Pulsar topics are smaller
  - text: Moving a bundle moves ownership only; the data stays on the bookies
    correct: true
  - Pulsar skips replication during the move
  - Pulsar moves only the newest segment
explain: A Kafka reassignment copies the partition's log to the new replicas.
```

```quiz
id: pa-geo
question: Which is true of Pulsar geo-replication?
options:
  - It runs as Kafka Connect connectors
  - Remote topics get the source cluster's name as a prefix
  - text: The brokers replicate asynchronously to the clusters a namespace lists, and subscriptions stay local unless replicated subscriptions are on
    correct: true
  - It is synchronous by default
explain: MirrorMaker 2 is the one with connectors and prefixes.
```

```task
id: pa-map
title: Pulsar parts in a file
goal: |
  Write `~/lab/pulsar/parts.txt` with exactly four lines, `stores=`, `stateless=`, `policies=` and `default=` in that order, each followed by one lowercase word:

  - `stores=`: the Pulsar server that stores messages (`broker` or `bookie`).
  - `stateless=`: the Pulsar server that is stateless (`broker` or `bookie`).
  - `policies=`: the level where retention and persistence policies are set (`tenant`, `namespace` or `topic`).
  - `default=`: what Pulsar does by default with a message every subscription has acknowledged (`keep` or `delete`).
setup: |
  mkdir -p /home/learner/lab/pulsar
  rm -f /home/learner/lab/pulsar/parts.txt
hints:
  - "Write it with `printf '%s\\n' 'stores=...' ... > ~/lab/pulsar/parts.txt`."
  - "BookKeeper's servers are the bookies."
checks:
  - name: parts.txt has the four answers
    run: tr -d ' \r' < /home/learner/lab/pulsar/parts.txt | tr 'A-Z' 'a-z' | grep -v '^$'
    expect: |
      stores=bookie
      stateless=broker
      policies=namespace
      default=delete
solution: |
  mkdir -p ~/lab/pulsar
  printf '%s\n' stores=bookie stateless=broker policies=namespace default=delete > ~/lab/pulsar/parts.txt
```

```task
id: pa-retention-topic
title: A retention policy as a topic
goal: |
  A Pulsar namespace keeps acknowledged messages for **six hours**. Create the Kafka topic `audit` with **2** partitions that keeps its records for the same time, set on the topic itself.
setup: |
  @include shared/pr.sh
  drop_topic audit
hints:
  - "Six hours is 21600000 milliseconds."
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic audit --partitions 2 --config retention.ms=21600000`"
checks:
  - name: audit has 2 partitions
    run: kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic audit 2>/dev/null | grep -o 'PartitionCount:.[0-9]*'
    expect: "PartitionCount: 2"
  - name: audit keeps records for six hours
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name audit --describe 2>/dev/null | grep -o '^ *retention.ms=[0-9]*' | tr -d ' '
    expect: retention.ms=21600000
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic audit --partitions 2 --config retention.ms=21600000
```
