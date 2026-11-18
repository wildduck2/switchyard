---
id: controllers-and-zookeeper
title: Dedicated controllers and what ZooKeeper did
summary: "Production clusters run three or five controllers on their own, apart from the brokers. Before Kafka 4, the metadata lived in Apache ZooKeeper and one broker acted as the controller; KIP-500 replaced both with KRaft, and clusters crossed over through the 3.x bridge releases. See what a dedicated layout looks like, what ZooKeeper held and why it went, how a migration ran, what 4.0 removed, and how other systems keep their own metadata."
minutes: 35
objectives:
  - Choose between combined and dedicated controllers, and size a controller quorum
  - Say what ZooKeeper stored for Kafka and how the old controller was elected
  - Explain KIP-500's reasons for moving metadata into an event log inside Kafka
  - Follow a ZooKeeper to KRaft migration through its phases on 3.9, and read an old config for what 4.x no longer accepts
  - Compare how Redpanda, Pulsar, RabbitMQ, NATS JetStream and managed services keep cluster metadata
sources:
  - title: "KRaft: deploying considerations and ZooKeeper migration"
    url: https://kafka.apache.org/44/operations/kraft/
  - title: "KRaft vs ZooKeeper"
    url: https://kafka.apache.org/44/getting-started/zk2kraft/
  - title: "ZooKeeper to KRaft migration (Kafka 3.9 docs)"
    url: https://kafka.apache.org/39/operations/kraft/
  - title: "KIP-500: Replace ZooKeeper with a self-managed metadata quorum"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-500%3A+Replace+ZooKeeper+with+a+Self-Managed+Metadata+Quorum
  - title: "Redpanda architecture (vendor docs)"
    url: https://docs.redpanda.com/current/get-started/architecture/
  - title: "Pulsar architecture overview"
    url: https://pulsar.apache.org/docs/next/concepts-architecture-overview/
  - title: "RabbitMQ metadata store"
    url: https://www.rabbitmq.com/docs/metadata-store
  - title: "RabbitMQ: Khepri and upgrades"
    url: https://www.rabbitmq.com/docs/metadata-store/how-to-enable-khepri
  - title: "RabbitMQ blog: the roadmap for making Khepri the default metadata store"
    url: https://www.rabbitmq.com/blog/2025/09/01/6-khepri-default
  - title: "NATS JetStream clustering"
    url: https://docs.nats.io/running-a-nats-service/configuration/clustering/jetstream_clustering
  - title: "What is Amazon Kinesis Data Streams?"
    url: https://docs.aws.amazon.com/streams/latest/dev/introduction.html
  - title: "Google Cloud Pub/Sub basics"
    url: https://docs.cloud.google.com/pubsub/docs/pubsub-basics
---

## Combined or dedicated

The lab runs combined nodes because they are one process each. The KRaft page is plain about production: "Kafka server's process.roles should be set to either broker or controller but not both. Combined mode can be used in development environments, but it should be avoided in critical deployment environments" ([KRaft](https://kafka.apache.org/44/operations/kraft/)). The reasons:

- **Isolation.** A broker under load, a long GC pause, a full disk or a flood of client connections slows the controller in the same JVM, and the controller is what the whole cluster waits on for elections and fencing.
- **Separate rolling and scaling.** With dedicated controllers you restart or upgrade the brokers without touching the quorum, and you add brokers (dozens) without adding voters (three or five).
- **Exposure.** KIP-631 notes that "controller ports, like ZooKeeper ports, should be firewalled off from clients". A dedicated controller has no client listener at all, as node 2 in the last lesson had none.

A dedicated layout, with three controllers and any number of brokers:

```properties
# controller-1.example.com
process.roles=controller
node.id=3001
listeners=CONTROLLER://controller-1.example.com:9093
controller.listener.names=CONTROLLER
controller.quorum.bootstrap.servers=controller-1.example.com:9093,controller-2.example.com:9093,controller-3.example.com:9093
metadata.log.dir=/var/lib/kafka/meta
```

```properties
# broker-1.example.com
process.roles=broker
node.id=1
listeners=PLAINTEXT://broker-1.example.com:9092
controller.listener.names=CONTROLLER
controller.quorum.bootstrap.servers=controller-1.example.com:9093,controller-2.example.com:9093,controller-3.example.com:9093
log.dirs=/data/kafka/d1,/data/kafka/d2
```

- The controller lists only its `CONTROLLER` listener; the broker lists only its client one, but still names `CONTROLLER` in `controller.listener.names`, so it knows which listener name and security protocol to use to reach the controllers.
- Both set the same `controller.quorum.bootstrap.servers`, which "every broker and controller must set".
- Node ids share one numbering, so controllers are given a range of their own, here 3001 and up.
- `metadata.log.dir` puts the metadata log on its own disk. Without it, it goes in the first `log.dirs` entry.

Sizing, from the same page: three or five controllers, "to withstand N concurrent failures the controller cluster must include 2N + 1 controllers"; and the controllers "store all the metadata for the cluster in memory and on disk", for which "5GB of main memory and 5GB of disk space on the metadata log director is sufficient" for a typical cluster. Spread the voters over failure domains, one per rack or zone, so one outage takes one voter. The first provisioning is the dynamic recipe of the last lesson: format one controller with `--standalone` and add the others, or format all three with the same `--initial-controllers` list; brokers are formatted with no quorum flag.

## What ZooKeeper did

Up to Kafka 3.x a cluster was two systems: the brokers, and an **Apache ZooKeeper** ensemble beside them, usually three or five nodes, a replicated tree of small files called **znodes**. Every broker had `zookeeper.connect=zk1:2181,zk2:2181,zk3:2181` in its config, and the cluster's state lived in the tree:

| znode | What it held |
| --- | --- |
| `/brokers/ids/<id>` | one **ephemeral** znode per live broker, with its endpoints; it vanished when the broker's ZooKeeper session expired |
| `/brokers/topics/<topic>` | the topic's partitions and their replica assignment |
| `/brokers/topics/<topic>/partitions/<p>/state` | each partition's leader, leader epoch and ISR |
| `/controller` | an ephemeral znode naming the broker that was controller |
| `/controller_epoch` | the controller's epoch, to fence an old one |
| `/config/topics`, `/config/brokers`, ... | dynamic config overrides |
| `/admin/delete_topics`, `/admin/reassign_partitions` | pending admin requests |
| `/kafka-acl` | ACLs of the ZooKeeper-based authorizer |
| `/cluster/id` | the cluster ID |

The **controller** was one of the brokers. Each broker tried to create the ephemeral `/controller` znode at start, and the one that succeeded was it. When it died, its session expired, the znode vanished, ZooKeeper's **watches** told the other brokers, and they raced to create it again. The winner then read the whole state from ZooKeeper and pushed it to every broker with `LeaderAndIsr` and `UpdateMetadata` requests. The migration docs still show the old way to read the cluster ID, `bin/zookeeper-shell.sh localhost:2181 get /cluster/id` ([3.9 docs](https://kafka.apache.org/39/operations/kraft/)).

### Why it went: KIP-500

KIP-500 (2019) set out the case ([KIP-500](https://cwiki.apache.org/confluence/display/KAFKA/KIP-500%3A+Replace+ZooKeeper+with+a+Self-Managed+Metadata+Quorum)):

- **Pushed state diverged.** When the controller pushed changes, "it is possible for brokers to get some of the changes, but not all. Although the controller retries several times, it eventually give up. This can leave brokers in a divergent state."
- **The controller's memory and ZooKeeper disagreed.** ZooKeeper watches are one-shot and say only that something changed, so "the state in ZooKeeper often doesn't match the state that is held in memory in the controller", and "in some cases, restarting the controller is the only way to resolve the discrepancy".
- **Failover was slow.** A new controller had to load every partition's state from ZooKeeper before it could act, which grew with the partition count and capped how many partitions a cluster could have.
- **Two systems to run.** Two configs, two sets of tools, two security setups. Securing Kafka with SASL and forgetting ZooKeeper was an easy mistake.

The answer is the one this module has shown: "metadata should be stored in Kafka itself", as an event log. Brokers "consume metadata events from the event log", always in the same order, from their last offset; the controllers are a Raft quorum, all of them hot standbys, so failover needs no reload. KIP-500 frames it as Kafka finally getting the benefits it gives its users: "A single number, the offset, describes a consumer's position in the stream."

### The road from ZooKeeper

- **2.8** (2021): KRaft in early access, for testing only.
- **3.3** (2022): KRaft production-ready for new clusters.
- **3.4 to 3.6**: migration of existing ZooKeeper clusters added, then made generally available; ZooKeeper mode deprecated.
- **3.9** (2024): the last 3.x release and the last **bridge release**. Dynamic quorums (KIP-853) arrive.
- **4.0** (2025): ZooKeeper removed. A 4.x broker cannot read ZooKeeper at all.

The 4.4 docs say it in one line: "In order to migrate from ZooKeeper to KRaft you need to use a bridge release. The last bridge release is Kafka 3.9." A ZooKeeper cluster on, say, 3.5 goes to 3.9, migrates to KRaft there, and only then upgrades to 4.x.

### How a migration ran

The 3.9 docs walk through it ([3.9 docs](https://kafka.apache.org/39/operations/kraft/)). In outline:

1. **Prepare.** Every broker on 3.9.1 with `inter.broker.protocol.version=3.9`.
2. **Provision the KRaft controllers** with the *existing* cluster ID, read from a broker's `meta.properties` or from `/cluster/id`, and with `zookeeper.metadata.migration.enable=true` and `zookeeper.connect` in their config, so they can read ZooKeeper. The 3.9 guide formats them with `--standalone`, a dynamic quorum. Their node ids must not clash with any broker id.
3. **Enter migration mode on the brokers**: add `zookeeper.metadata.migration.enable=true`, `controller.quorum.bootstrap.servers` and `controller.listener.names`, and roll them. When the last one restarts, the active KRaft controller copies all the metadata out of ZooKeeper and logs `Completed migration of metadata from Zookeeper to KRaft`.
4. **Hybrid and dual-write.** The KRaft controller is now the controller, and it keeps writing every change back to ZooKeeper too, so a revert stays possible.
5. **Migrate the brokers**: replace `broker.id` with `node.id`, add `process.roles=broker`, remove every `zookeeper.*` line and `inter.broker.protocol.version`, roll them one by one.
6. **Finalize**: remove `zookeeper.metadata.migration.enable` from the controllers and roll them. ZooKeeper is no longer written, and "after this point, it is no longer possible to revert to ZooKeeper mode."

Until step 6 there is a documented way back for each step. Clusters migrated on 3.4 to 3.8, before dynamic quorums existed, have a static quorum, which is one reason the static form of the last lesson is still common.

### What 4.x no longer accepts

The zk2kraft page lists what went with ZooKeeper ([KRaft vs ZooKeeper](https://kafka.apache.org/44/getting-started/zk2kraft/)). The ones an old `server.properties` is likely to carry:

| Removed | In KRaft |
| --- | --- |
| `zookeeper.connect` and every `zookeeper.*` setting | `controller.quorum.bootstrap.servers` |
| `broker.id.generation.enable`, `reserved.broker.max.id` | `node.id`, always set by hand |
| `inter.broker.protocol.version` | the `metadata.version` feature, raised with `kafka-features.sh` |
| `control.plane.listener.name` | `controller.listener.names` |
| `controlled.shutdown.max.retries`, `controlled.shutdown.retry.backoff.ms` | the controller manages a broker's shutdown |
| `password.encoder.*` | none: secrets are stored in records, not encrypted by Kafka |
| `leader.imbalance.per.broker.percentage` | none |

And some behaviour moved: `advertised.listeners` is no longer dynamic, `CreateTopicPolicy` and `AlterConfigPolicy` classes run on the controllers, so their jars go there, and every tool's old `--zookeeper` option is gone in favour of `--bootstrap-server` or `--bootstrap-controller`. `broker.id` itself is still read in 4.4, but deprecated (KIP-1232); write `node.id`.

```task
id: cz-convert
title: Bring an old config into KRaft
goal: |
  `/home/learner/lab/zk-era/server.properties` is a broker config from a ZooKeeper cluster. Write `/home/learner/lab/zk-era/kraft.properties`: the same broker as a KRaft broker of a cluster with dedicated controllers at `controller-1.example.com:9093,controller-2.example.com:9093,controller-3.example.com:9093`, controller listener name `CONTROLLER`, mapped to `PLAINTEXT` in `listener.security.protocol.map`. Keep its id, listeners, log directories and retention, set its role, and drop every setting 4.x no longer has.
setup: |
  mkdir -p /home/learner/lab/zk-era
  rm -f /home/learner/lab/zk-era/kraft.properties
  cat > /home/learner/lab/zk-era/server.properties <<'EOF'
  broker.id=4
  broker.id.generation.enable=false
  listeners=PLAINTEXT://broker-4.example.com:9092
  advertised.listeners=PLAINTEXT://broker-4.example.com:9092
  log.dirs=/data/kafka/d1,/data/kafka/d2
  log.retention.hours=72
  zookeeper.connect=zk1.example.com:2181,zk2.example.com:2181,zk3.example.com:2181/kafka
  zookeeper.session.timeout.ms=18000
  inter.broker.protocol.version=3.5
  controlled.shutdown.max.retries=5
  EOF
folder: /home/learner/lab/zk-era
hints:
  - "`broker.id` becomes `node.id`; `process.roles=broker`."
  - "A KRaft broker needs `controller.quorum.bootstrap.servers` and `controller.listener.names`, and `CONTROLLER:PLAINTEXT` in `listener.security.protocol.map`."
  - "`grep -v -e '^zookeeper' -e ...` drops lines; `echo ... >>` adds them."
checks:
  - name: the role and the id are set
    run: |
      f=/home/learner/lab/zk-era/kraft.properties
      grep -x 'process.roles=broker' $f; grep -x 'node.id=4' $f
    expect: |
      process.roles=broker
      node.id=4
  - name: it finds the controllers
    run: |
      f=/home/learner/lab/zk-era/kraft.properties
      grep -x 'controller.quorum.bootstrap.servers=controller-1.example.com:9093,controller-2.example.com:9093,controller-3.example.com:9093' $f
      grep -x 'controller.listener.names=CONTROLLER' $f
      grep '^listener.security.protocol.map=' $f | grep -c 'CONTROLLER:PLAINTEXT'
    expect: |
      controller.quorum.bootstrap.servers=controller-1.example.com:9093,controller-2.example.com:9093,controller-3.example.com:9093
      controller.listener.names=CONTROLLER
      1
  - name: the broker's own settings are kept
    run: |
      f=/home/learner/lab/zk-era/kraft.properties
      grep -x 'listeners=PLAINTEXT://broker-4.example.com:9092' $f; grep -x 'log.dirs=/data/kafka/d1,/data/kafka/d2' $f; grep -x 'log.retention.hours=72' $f
    expect: |
      listeners=PLAINTEXT://broker-4.example.com:9092
      log.dirs=/data/kafka/d1,/data/kafka/d2
      log.retention.hours=72
  - name: nothing from the ZooKeeper era is left
    run: grep -cE '^(zookeeper\.|broker\.id|inter\.broker\.protocol\.version|controlled\.shutdown\.max\.retries|controller\.quorum\.voters)' /home/learner/lab/zk-era/kraft.properties
    expect: "0"
solution: |
  grep -vE '^(zookeeper\.|broker\.id|inter\.broker\.protocol\.version|controlled\.shutdown\.max\.retries)' ~/lab/zk-era/server.properties > ~/lab/zk-era/kraft.properties
  printf '%s\n' process.roles=broker node.id=4 controller.quorum.bootstrap.servers=controller-1.example.com:9093,controller-2.example.com:9093,controller-3.example.com:9093 controller.listener.names=CONTROLLER listener.security.protocol.map=PLAINTEXT:PLAINTEXT,CONTROLLER:PLAINTEXT >> ~/lab/zk-era/kraft.properties
```

## How others do it

Every clustered broker needs the same thing Kafka's controller provides: one agreed record of which nodes exist, which streams or queues there are, where each replica lives and who leads it. Most systems now keep it in a Raft group of their own; a few still use an external store. From each product's documentation (Part 9 runs RabbitMQ, NATS JetStream and Redpanda beside Kafka):

| Product | Where cluster metadata lives | Consensus | What an operator runs |
| --- | --- | --- | --- |
| **Kafka 4.x** | `__cluster_metadata`, a log the controllers agree on and every broker copies | KRaft (Raft), 3 or 5 voters | dedicated or combined controllers |
| **Kafka with ZooKeeper** (up to 3.9) | ZooKeeper znodes | ZooKeeper's Zab | a separate ZooKeeper ensemble |
| **Redpanda** (vendor docs) | the **controller partition**, holding "metadata update commands (such as creating and deleting topics or users)", with snapshots | a Raft group that "includes all cluster brokers" | nothing extra: every broker takes part |
| **Pulsar** | a **metadata store**, Oxia ("recommended for new clusters"), ZooKeeper, or RocksDB for standalone; a local store per cluster and a **configuration store** shared by an instance | the store's own (Oxia, ZooKeeper) | brokers, BookKeeper bookies, and the metadata store |
| **RabbitMQ** | **Khepri**, "where RabbitMQ records everything except queue and stream messages": users, vhosts, exchanges, queues, bindings, policies | Raft; "a majority of cluster nodes must be available for metadata updates" | nothing extra; the only store from 4.3, the `khepri_db` feature flag before that, Mnesia in older releases |
| **NATS JetStream** | the **meta group**, which every JetStream server belongs to; its elected **meta leader** "owns every decision about where streams and consumers live" | Raft, plus one Raft group per stream and per consumer | nothing extra; three or five servers |
| **Kinesis, Pub/Sub** | inside the service | not visible | nothing: streams and topics are created through the API, console or CLI |

What the table shows:

- **A Raft group inside the broker is now the norm; Pulsar is the exception.** Kafka moved its metadata out of ZooKeeper into its own Raft quorum, RabbitMQ from Mnesia to the Raft-based Khepri, and NATS and Redpanda were built on Raft from the start. Kafka is the one that chose to make it *a separate role*: Redpanda's controller group spans every broker, while Kafka recommends a small set of dedicated controllers, so a cluster of 50 brokers still votes with 3 or 5.
- **Pulsar keeps metadata outside by design.** Its brokers are stateless and BookKeeper holds the data, so a shared metadata store ties the parts together. It is one more system to run, but it lets brokers come and go freely. Oxia, which the Pulsar docs recommend for new clusters, is its way past ZooKeeper's limits, as KRaft was Kafka's.
- **NATS splits the work finest.** The meta group only places streams and consumers; each stream's writes are agreed by that stream's own Raft group. Kafka's equivalent split is the controller quorum for metadata and the ISR protocol, not Raft, for each partition's data ([[replication-and-isr]]). Redpanda uses Raft for both.
- **The managed services hide it.** On Kinesis or Pub/Sub there is no controller to size, patch or lose; the trade is that their limits and failure modes are the provider's.

The RabbitMQ add-on in this course is 4.0.5, from Ubuntu: Khepri is there behind the `khepri_db` feature flag, and Mnesia is what a fresh 4.0 node uses until it is enabled.

When you would pick each, for this concern:

- **Kafka with KRaft** when you want one system to run, a metadata quorum you can size and isolate from the brokers, and the metadata itself as a log you can inspect.
- **Redpanda** when you want no separate controller role at all and accept the vendor's single binary and its licence.
- **Pulsar** when stateless brokers and storage scaled apart matter more than running one system fewer.
- **RabbitMQ 4.x** when the job is routing and work queues and you want the metadata quorum built in; check the version for Khepri.
- **NATS JetStream** when a light server whose placement decisions and data replication are both Raft fits, at small to medium scale.
- **Kinesis or Pub/Sub** when you would rather not operate a quorum at all.

```mistakes
- **Running combined nodes in production because the lab does.** Isolate the controllers; the docs advise against combined mode for critical clusters.
- **Upgrading a ZooKeeper cluster straight to 4.x.** Migrate to KRaft on 3.9 first; 4.x cannot read ZooKeeper.
- **Finalizing a migration before the brokers have run in KRaft for a while.** After finalizing there is no way back.
- **Keeping zookeeper.* lines in a 4.x config "just in case".** They do nothing, and they mislead the next reader.
- **Reading an old blog post's `--zookeeper` commands.** Every tool takes `--bootstrap-server` or `--bootstrap-controller` now.
- **Comparing quorums by node count alone.** Ask what the quorum decides: placement only (NATS's meta group), all metadata (Kafka's controllers), or data too (Redpanda, NATS streams).
```

## Practice

```quiz
id: cz-dedicated
question: Why do the docs advise dedicated controllers for critical clusters?
options:
  - Combined nodes cannot form a quorum
  - text: A busy broker can slow the controller in the same process, and the controllers cannot be rolled or scaled apart from the brokers
    correct: true
  - Dedicated controllers store the data
  - Combined nodes need ZooKeeper
explain: The whole cluster waits on the controller for elections and fencing.
```

```quiz
id: cz-zk-controller
question: How was the controller chosen in a ZooKeeper-based Kafka cluster?
options:
  - By a Raft vote among the brokers
  - text: The first broker to create the ephemeral /controller znode became the controller
    correct: true
  - The broker with the lowest id
  - ZooKeeper itself acted as the controller
explain: When it died, its session expired, the znode vanished and the brokers raced again.
```

```quiz
id: cz-bridge
question: A cluster runs Kafka 3.5 with ZooKeeper. How does it get to 4.4?
options:
  - Upgrade to 4.4 and format the controllers
  - text: Upgrade to 3.9, migrate to KRaft there and finalize, then upgrade to 4.x
    correct: true
  - Migrate on 3.5, then upgrade
  - Export the topics and import them into a new cluster
explain: 3.9 is the last bridge release.
```

```quiz
id: cz-kip500
question: Which problem did KIP-500 name in the ZooKeeper design?
options:
  - ZooKeeper could not store more than 1000 znodes
  - text: Brokers could receive some of the controller's pushed updates and not others, and the controller's memory could drift from ZooKeeper's state
    correct: true
  - ZooKeeper had no replication
  - Producers wrote to ZooKeeper
explain: Brokers pulling one ordered log fixes both.
```

```quiz
id: cz-removed
question: Which of these settings does a Kafka 4.4 broker no longer have? Choose all that apply.
options:
  - text: "`inter.broker.protocol.version`"
    correct: true
  - text: "`zookeeper.connect`"
    correct: true
  - "`log.retention.hours`"
  - "`controller.listener.names`"
explain: The metadata.version feature replaces the first; controller.quorum.bootstrap.servers the second.
```

```quiz
id: cz-nats
question: In NATS JetStream, what does the meta leader decide?
options:
  - The order of every message in every stream
  - text: Where streams and consumers are placed; each stream's writes are agreed by the stream's own Raft group
    correct: true
  - Nothing; NATS has no leaders
  - Which clients may connect
explain: Placement in the meta group, data in per-stream groups.
```
