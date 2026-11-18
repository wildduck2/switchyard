---
id: topologies-and-alternatives
title: Active-passive, active-active and the alternatives
summary: "Flows combine into topologies: active-passive for disaster recovery, active-active for writing in every region, aggregation, fan-out and forwarding. Run replication both ways between the two clusters and watch the naming policy stop the loop, read local and remote topics together, and reason about conflicts and ordering across regions. Then set MirrorMaker 2 beside Cluster Linking, Replicator, MSK Replicator and Redpanda Shadowing, and see how RabbitMQ, NATS JetStream, Pulsar and the cloud services replicate between regions."
minutes: 45
objectives:
  - Name the topologies the geo-replication page lists, and the flows each needs
  - Run active-active replication and explain how `DefaultReplicationPolicy` prevents a cycle
  - Read a local topic and its remote copies together with one regular expression
  - Explain why there is no order across regions, and how designs avoid write conflicts
  - Compare MirrorMaker 2 with Cluster Linking, Replicator, MSK Replicator and Redpanda Shadowing
  - Compare Kafka's geo-replication with RabbitMQ federation and shovels, NATS JetStream mirrors and sources, Pulsar geo-replication, Kinesis, Event Hubs and Pub/Sub, and say when you would pick each
sources:
  - title: "Geo-replication (cross-cluster data mirroring)"
    url: https://kafka.apache.org/44/operations/geo-replication-cross-cluster-data-mirroring/
  - title: "KIP-382: MirrorMaker 2.0"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-382%3A+MirrorMaker+2.0
  - title: "Confluent: Cluster Linking (vendor documentation)"
    url: https://docs.confluent.io/platform/current/multi-dc-deployments/cluster-linking/index.html
  - title: "Confluent: mirror topics (vendor documentation)"
    url: https://docs.confluent.io/platform/current/multi-dc-deployments/cluster-linking/mirror-topics-cp.html
  - title: "Confluent Replicator (vendor documentation)"
    url: https://docs.confluent.io/platform/current/multi-dc-deployments/replicator/index.html
  - title: "Amazon MSK Replicator"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/msk-replicator.html
  - title: "Amazon MSK Replicator: topic naming"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/msk-replicator-topic-naming.html
  - title: "Redpanda: Shadowing overview (vendor documentation)"
    url: https://docs.redpanda.com/current/manage/disaster-recovery/shadowing/overview/
  - title: "RabbitMQ: federation plugin"
    url: https://www.rabbitmq.com/docs/federation
  - title: "RabbitMQ: federated exchanges"
    url: https://www.rabbitmq.com/docs/federated-exchanges
  - title: "RabbitMQ: dynamic shovels"
    url: https://www.rabbitmq.com/docs/shovel-dynamic
  - title: "NATS: JetStream mirrors and sources"
    url: https://docs.nats.io/nats-concepts/jetstream/source_and_mirror
  - title: "NATS: gateways and super-clusters"
    url: https://docs.nats.io/running-a-nats-service/configuration/gateways
  - title: "Pulsar: geo-replication concepts"
    url: https://pulsar.apache.org/docs/next/concepts-replication/
  - title: "Pulsar: geo-replication administration"
    url: https://pulsar.apache.org/docs/next/administration-geo/
  - title: "Azure Event Hubs: geo-disaster recovery"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-geo-dr
  - title: "Azure Event Hubs: geo-replication"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/geo-replication
  - title: "Pub/Sub: message storage policies"
    url: https://docs.cloud.google.com/pubsub/docs/resource-location-restriction
  - title: "AWS Big Data Blog: build highly available streams with Amazon Kinesis Data Streams (vendor blog)"
    url: https://aws.amazon.com/blogs/big-data/build-highly-available-streams-with-amazon-kinesis-data-streams/
---

## Topologies

A replication flow goes one way, from a source alias to a target alias. Topologies are sets of flows. The geo-replication page names five ([geo-replication](https://kafka.apache.org/44/operations/geo-replication-cross-cluster-data-mirroring/)):

| Topology | Flows | For |
| --- | --- | --- |
| Active/passive (active/standby) | `A->B` | disaster recovery: producers and consumers on A, a warm copy on B |
| Active/active | `A->B, B->A` | writing in every region, reading everything everywhere |
| Aggregation | `A->K, B->K, C->K` | edge or regional clusters feeding one central cluster |
| Fan-out | `K->A, K->B, K->C` | one source of truth copied to many readers |
| Forwarding | `A->B, B->C, C->D` | a chain, each cluster relaying to the next |

The page's larger example has three data centers, two clusters in each: active-active inside each data center, and the first cluster of each replicating to the first of the others. The same file runs in every data center, each process started with `--clusters` naming its two local clusters, so it only writes nearby.

**Active-passive** is the previous lesson: one flow, a standby that receives remote topics and checkpoints, and a failover that moves producers and consumers when the primary is lost. Its cost is a second cluster that serves nothing until the day it is needed, and a failover that is only as good as the last time it was rehearsed.

## Active-active in the lab

Both clusters take writes. Give each its own `orders`, with its own records:

```console runnable
$ klab second
second cluster up: localhost:9392

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9392 --create --topic orders
Created topic orders.

$ printf 'eu-1\neu-2\neu-3\n' | kcat -b localhost:9092 -P -t orders

$ printf 'us-1\nus-2\n' | kcat -b localhost:9392 -P -t orders
```

One file, both flows, and no topic list, so each flow takes its default, `topics = .*`:

```console runnable
$ mkdir -p ~/lab/mm2
```

```sh runnable
cat > ~/lab/mm2/mm2.properties <<'EOF'
clusters = primary, secondary
primary.bootstrap.servers = localhost:9092
secondary.bootstrap.servers = localhost:9392
primary->secondary.enabled = true
secondary->primary.enabled = true
replication.factor = 1
checkpoints.topic.replication.factor = 1
heartbeats.topic.replication.factor = 1
offset-syncs.topic.replication.factor = 1
offset.storage.replication.factor = 1
status.storage.replication.factor = 1
config.storage.replication.factor = 1
refresh.topics.interval.seconds = 10
EOF
```

```console runnable
$ LOG_DIR=$HOME/lab/mm2/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" connect-mirror-maker.sh -daemon ~/lab/mm2/mm2.properties

$ timeout 180 sh -c 'until kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic secondary.orders 2>/dev/null | grep -qx secondary.orders:0:2; do sleep 2; done'

$ timeout 120 sh -c 'until kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic primary.orders 2>/dev/null | grep -qx primary.orders:0:3; do sleep 2; done'

$ timeout 60 sh -c 'until kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx secondary.heartbeats; do sleep 2; done'

$ kafka-topics.sh --bootstrap-server localhost:9092 --list --exclude-internal | grep -v '^mm2-'
heartbeats
orders
secondary.checkpoints.internal
secondary.heartbeats
secondary.orders

$ kafka-topics.sh --bootstrap-server localhost:9392 --list --exclude-internal | grep -v '^mm2-'
heartbeats
orders
primary.checkpoints.internal
primary.orders
```

`--exclude-internal` leaves out `__consumer_offsets`, and the `grep` the Connect topics and offset syncs. Each flow now has its checkpoints topic on its target, `secondary.checkpoints.internal` on the primary for groups that read on the secondary. Each cluster now has its own `orders`, holding only what was written there, and the other's as a remote topic. The primary also has `secondary.heartbeats`, which the commands waited for; the secondary's `primary.heartbeats` is not in its list yet only because nothing waited for it, and it appears on a later look for new topics, within 10 seconds or so with this file. And nothing more: there is no `primary.secondary.orders` on the primary and no `secondary.primary.orders` on the secondary, although both flows replicate `.*`.

That is the **cycle rule**. Before replicating a topic, the source connector reads the source alias out of its name with the replication policy, and refuses if it is the flow's target; for a name with several prefixes it checks each alias in turn. On the `secondary->primary` flow, `primary.orders` has source `primary`, the flow's target: it came from there, so it is not sent back. KIP-382: "topics that already contain "us-west" in the prefix won't be replicated to the us-west cluster", so "the same cluster alias will not appear twice in a topic name", and "any topology of clusters is supported, not just DAGs". The docs' note on active-active says the same from the operator's side: as long as both flows are in the same file, "you do not need to explicitly add topics.exclude settings to prevent replication loops".

The rule works because the default policy writes the origin into the name. With `IdentityReplicationPolicy`, `orders` on the primary and `orders` on the secondary would be the same name, the policy could not tell a copy from an original, and both flows would copy each record back and forth without end: identity is for one-way flows.

## Reading everything

A consumer that wants every order, wherever it was placed, reads the local topic and the remote ones:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --include '(secondary\.)?orders' --from-beginning --timeout-ms 10000 2>/dev/null | sort
eu-1
eu-2
eu-3
us-1
us-2

$ kafka-console-consumer.sh --bootstrap-server localhost:9392 --include '(primary\.)?orders' --from-beginning --timeout-ms 10000 2>/dev/null | sort
eu-1
eu-2
eu-3
us-1
us-2
```

`--include` takes a regular expression of topic names instead of `--topic`; `(secondary\.)?orders` matches `orders` and `secondary.orders`. Both regions see all five orders. A consumer that wants only its region's orders subscribes to `orders` alone. KIP-382 made this the design: "Topics are never merged or repartitioned within the connector. Instead, merging is left to the consumer." **Aggregation** is the same idea with more sources: a central cluster K receives `us-west.orders`, `us-east.orders` and `eu.orders`, and an analytics job subscribes to `.*\.orders`.

Stop MirrorMaker:

```console runnable
$ pkill -f 'MirrorMaker /home/learner/lab/mm2'; timeout 60 sh -c 'while pgrep -f "[M]irrorMaker /home/learner/lab/mm2" >/dev/null; do sleep 1; done'
```

## Conflicts and ordering across regions

The output above was sorted, because there is no other order to give it. Kafka orders records within a partition. `orders` on the primary and `primary.orders` on the secondary are different partitions, each in order, and a consumer reading both interleaves them as its fetches return. A consumer in the other region interleaves them differently, and both lag behind by the replication delay. So:

- **No global order.** "Order placed in EU" and "order cancelled in US" for the same customer can arrive in either order, and in different orders in each region.
- **Write conflicts are real.** If both regions update the same entity, say customer 42's address in a compacted `customers` topic, each region's `customers` holds its own last write, and each remote copy the other's. There is no merge; every reader must decide which wins.

Designs that run active-active well avoid the conflict rather than resolve it:

- **A home region per key.** Each customer, account or tenant is owned by one region, and writes for it go there, from wherever they start. Every region reads everything; each key has one writer, so one order.
- **Region-local facts.** Events that only happen in one place (this shop's sales, this data center's logs) never conflict; aggregation just reads them all.
- **Merge rules when you must.** Versions, timestamps from a common clock, or commutative updates (counters, sets), and consumers that apply them idempotently.

KIP-382 also lists a problem it left for later: the "diamond problem", fan-out then fan-in, where the same record reaches a cluster by two paths and arrives twice. Topologies with more than one path between two clusters need deduplication downstream.

Failover in active-active is lighter than in active-passive. Consumers in each region already read the other's records; when a region is lost, its producers move to the surviving region and write its local topics, and the groups there continue. Each flow has its own checkpoints, so whichever way a group moves, its position in the region's local topic is translated to the remote copy. Its position in a remote topic is not translated back to the original: as the previous lesson's failback showed, MirrorMaker only translates from a topic to its copy.

## Byte-for-byte alternatives

MirrorMaker 2 is a consumer and a producer: it writes new records, which is why offsets differ and need translating. The other tools fall in two groups.

| Tool | From whom | How it copies | Topic names | Offsets | Consumer groups | What it needs |
| --- | --- | --- | --- | --- | --- | --- |
| MirrorMaker 2 | Apache Kafka | consume and produce, on Connect | `source.topic` by default, or identical | new; translated by checkpoints | checkpoints; optional sync | any Kafka clusters; you run it |
| Cluster Linking | Confluent (vendor) | the destination brokers fetch from the source | mirror topics, same name (or a prefix) | **preserved**, "byte-for-byte, offset-preserving" | `consumer.offset.sync.enable` (default false) | destination on Confluent Server (Enterprise) or Confluent Cloud |
| Replicator | Confluent (vendor) | a Kafka Connect connector | same name by default | new; translated by timestamp | for Java consumers with Confluent's timestamp interceptor | Connect workers and a Confluent licence |
| MSK Replicator | AWS | managed | prefixed `<sourceKafkaClusterAlias>.topic` (default) or identical | new records on the target | group offsets synchronized | MSK targets; source MSK or self-managed Kafka |
| Shadowing | Redpanda (vendor) | byte-level copy into a shadow cluster | shadow topics, read-only until failover | **preserved** | replicated | a Redpanda shadow cluster and an enterprise licence |

From their own documentation, each named as the vendor's:

- **Confluent Cluster Linking** (vendor documentation) "enables you to directly connect clusters and mirror topics from one cluster to another", and "does not require running Connect". Mirror topics are "byte-for-byte, offset-preserving asynchronous copies of their source topics", and "read-only; you can consume them in the same way as any other topic, but you cannot produce into them". Two commands end the mirroring ([commands](https://docs.confluent.io/platform/current/multi-dc-deployments/cluster-linking/commands.html)): **promote**, for migrations, which "checks that there is 0 lag between the source topic and the mirror topic, and does one final sync of the metadata (consumer group offsets and topic configs)" before making the mirror a normal topic, and **failover**, for disasters, which "does not perform additional checks or syncs" and "always succeeds". With offsets preserved, a consumer moves with no translation at all. It is a Confluent Server feature, not Apache Kafka.
- **Confluent Replicator** (vendor documentation) "is implemented as a connector" on Kafka Connect, needs a Confluent licence, keeps topic names by default and "protects against circular replication by using provenance headers". It translates consumer offsets by timestamp, for Java consumers that run Confluent's `ConsumerTimestampsInterceptor`. Confluent itself now says "For most use cases, the recommended approach is to use Cluster Linking and Schema Linking over Replicator."
- **Amazon MSK Replicator** is "a fully managed feature of Amazon MSK", for cross-region or same-region replication between MSK clusters in one account, or from self-managed Kafka into MSK Provisioned. It replicates "topic configurations, Access Control Lists (ACLs), and consumer group offsets". Its default **Prefixed** mode names copies `<sourceKafkaClusterAlias>.topic`, MirrorMaker's convention; its **Identical** mode keeps names and avoids loops another way: it "embeds identifiers for source cluster and topic into the header of each record being replicated (`__mskmr`)".
- **Redpanda Shadowing** (vendor documentation) "establishes asynchronous, offset-preserving replication from a source cluster to a Redpanda shadow cluster", from "any Kafka API-compatible cluster, such as Apache Kafka, Confluent Cloud, or Confluent Platform". It replicates topic configs, consumer group offsets, ACLs and schemas; the shadow "remains in read-only mode" until failover makes its topics writable. It "operates exclusively in asynchronous mode and doesn't support active-active configurations", and "requires an enterprise license". Redpanda speaks the Kafka protocol, so MirrorMaker 2 also works with it, as source or target.

The trade is the same everywhere. Offset-preserving copies make failover simple, no translation and no re-reads, but they make the target a read-only mirror of one source, which fits active-passive and migration. MirrorMaker's new records and prefixed names cost a translation step, and buy active-active, aggregation and any topology, between any Kafka clusters, with Apache Kafka alone.

## How others do it

Every system that runs in more than one place copies data between places. The difference is whether the copy is a separate tool, a feature of the broker, or not your concern at all.

- **RabbitMQ** has two plugins. The **federation** plugin is meant to "replicate or move messages between brokers that have the plugin enabled but do not belong to the same cluster" ([federation](https://www.rabbitmq.com/docs/federation)). Upstreams are runtime parameters (`rabbitmqctl set_parameter federation-upstream ...`), and policies choose the exchanges or queues to federate. A federated exchange receives what is published to its upstream; a federated queue "lets a local consumer receive messages from an upstream queue", moving messages to where the consumers are. Links are asynchronous, assume connections between clusters "will fail from time to time", and join brokers of different RabbitMQ versions. For federated exchanges, loops are bounded by `max-hops`, "a limit placed on the number of times a message can be copied over a link" ([federated exchanges](https://www.rabbitmq.com/docs/federated-exchanges)); federated queues have no such limit. The **shovel** "unidirectionally moves messages from a source to a destination", consuming and republishing like MirrorMaker; dynamic shovels are runtime parameters, with `ack-mode` `on-confirm` (the default, which "handles network errors and broker failures without losing messages"), `on-publish` or `no-ack` ([dynamic shovels](https://www.rabbitmq.com/docs/shovel-dynamic)), and `src-delete-after` turns one into a one-off move. Neither carries a consumer's position: a moved message is simply gone from the source queue, or a fresh copy at the destination.
- **NATS JetStream** builds copies into streams. A **mirror** "continuously copies every message from one upstream stream", is read-only, and keeps the origin's sequence numbers: "If `orders.created` was sequence `1` in `ORDERS`, it's sequence `1` in the mirror too". A stream with **sources** "pulls from several upstreams at once and merges them into a single stream", can take its own writes too, and gives messages "fresh sequence numbers as they arrive"; "messages from one upstream keep their own order, but across upstreams there's no ordering guarantee" ([mirrors and sources](https://docs.nats.io/nats-concepts/jetstream/source_and_mirror)). Clusters join into a **super-cluster** with gateways: "a gateway carries interest across regions, not stream copies", passing a message on only when the other cluster has a subscriber for it ([gateways](https://docs.nats.io/running-a-nats-service/configuration/gateways)). A stream's replicas work within one cluster, and a copy that survives the loss of that cluster is a mirror. A mirror is Kafka's active-passive with preserved positions; sources are aggregation.
- **Pulsar** has geo-replication in the broker. It is allowed per tenant, "managed at the namespace level" with `pulsar-admin namespaces set-clusters my-tenant/my-namespace --clusters us-west,us-east,us-cent`, and can be set per topic ([administration](https://pulsar.apache.org/docs/next/administration-geo/)). Messages are "persisted to the local cluster and then replicated asynchronously to the remote clusters by brokers"; a synchronous mode on a region-aware BookKeeper acknowledges only when "the majority of data centers" have the write ([concepts](https://pulsar.apache.org/docs/next/concepts-replication/)). Topics keep one name in every cluster. Pulsar "replicates topic data, not subscriptions": **replicated subscriptions** (`replicateSubscriptionState(true)` on the consumer, with two-way replication) keep the mark-delete position in sync "within a sub-second timeframe", for failover, and the docs warn that active use in several clusters means duplicate processing. A producer can even pick clusters per message with `replicationClusters`.
- **Redpanda** speaks the Kafka API, so MirrorMaker 2 runs against it unchanged; for disaster recovery between Redpanda clusters it adds Shadowing (vendor documentation, above), offset-preserving and active-passive, under its enterprise licence.
- **Kinesis Data Streams** has no built-in cross-region replication. A stream lives in one region, across three availability zones; AWS's own guidance (vendor blog) for regional resilience is to build a warm or cold standby stream in a second region yourself, with a Lambda function that reads the primary stream and writes the copy, and it warns that this "can result in events being out of order" ([AWS Big Data Blog](https://aws.amazon.com/blogs/big-data/build-highly-available-streams-with-amazon-kinesis-data-streams/)). Positions do not carry over: consumers in the failover region keep their own.
- **Azure Event Hubs** has two features. **Geo-disaster recovery** (Standard, Premium, Dedicated) replicates a namespace's configuration, event hubs and consumer groups, and "does not replicate the event data": failover repoints an alias to the secondary, and consumers start over by position or time ([geo-DR](https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-geo-dr)). **Geo-replication** (Premium and Dedicated only) does "byte-to-byte replication of metadata, event data, and consumer offset", synchronous (RPO 0, both regions needed to write) or asynchronous (a maximum lag you set, throttling past it), behind one hostname, with promotion always started by the customer; Kafka clients' committed offsets replicate with the data ([geo-replication](https://learn.microsoft.com/en-us/azure/event-hubs/geo-replication)).
- **Google Pub/Sub** is global by design. Publishers use the global endpoint, and "Pub/Sub automatically stores the messages in the nearest Google Cloud region"; subscribers anywhere receive them, from wherever they are stored. What you control is where messages may live, with a **message storage policy** (`allowedPersistenceRegions`) for data residency ([storage policies](https://docs.cloud.google.com/pubsub/docs/resource-location-restriction)). There is no second cluster to replicate to, and no failover to run.

| | Mechanism | Positions after a move | Two-way writing | You run |
| --- | --- | --- | --- | --- |
| Kafka + MirrorMaker 2 | consume and produce, prefixed remote topics | translated by checkpoints, conservatively | yes, loops stopped by names | MirrorMaker on Connect |
| Cluster Linking, Redpanda Shadowing (vendors) | byte copy into read-only mirrors | preserved | no (mirrors are read-only) | a licensed feature of the brokers |
| RabbitMQ federation, shovel | consume and republish between brokers | none; messages move or are copied | federated exchanges, loops bounded by `max-hops` | plugins on the brokers |
| NATS JetStream mirrors, sources | built into streams | mirrors keep sequences; sources renumber | sources aggregate several upstreams | stream configs |
| Pulsar geo-replication | built into the brokers, per namespace or topic | replicated subscriptions | yes, same topic names | broker settings |
| Kinesis | none built in | your application's | your design | your own replicator |
| Event Hubs | geo-DR (metadata) or geo-replication (data) | geo-replication keeps offsets | no, one primary | a tier and a setting |
| Pub/Sub | global service | not applicable | publish anywhere | nothing |

**When you would pick it:**

- **Kafka with MirrorMaker 2** when you need active-active, aggregation or any topology between Kafka clusters you run, with only Apache Kafka, and can make consumers tolerate a few re-reads after a failover.
- **Cluster Linking or Redpanda Shadowing** when you are on that vendor's platform and want disaster recovery or migration without offset translation, and a read-only standby is what you want.
- **MSK Replicator** when the target is MSK and you would rather AWS ran the replication; it writes new records and translates offsets as MirrorMaker does, which AWS calls "approximate, not exact" ([offset sync](https://docs.aws.amazon.com/msk/latest/developerguide/msk-replicator-bidirectional-offset-sync.html)).
- **RabbitMQ federation or shovels** when you move work between sites, so a message is processed somewhere, rather than keep a replayable copy of a log.
- **NATS JetStream mirrors and sources** when you want copies declared on the streams themselves, with mirrors keeping sequence numbers.
- **Pulsar** when geo-replication should be a broker setting per namespace, with the same topic names everywhere and replicated subscriptions.
- **Event Hubs geo-replication** when you are on Azure Premium or Dedicated and want a managed standby, synchronous if the data must not be lost.
- **Pub/Sub** when you would rather not have regions to fail over between at all, and its delivery model fits.
- **Kinesis** only if you accept building and running the cross-region copy yourself.

```mistakes
- **Using `IdentityReplicationPolicy` with flows in both directions.** Copies and originals share a name and the flows loop.
- **Expecting one order across regions.** Order holds per partition; local and remote topics interleave differently in each region.
- **Letting two regions write the same keys of a compacted topic.** Each region keeps its own last write; give each key a home region.
- **Producing to a remote topic.** It has one writer, MirrorMaker; produce to the local topic.
- **Assuming every replicator translates offsets the same way.** Byte-for-byte mirrors preserve them; MirrorMaker translates; federation and shovels have no positions to carry.
- **Treating Event Hubs geo-disaster recovery as data replication.** It copies metadata only; geo-replication copies data.
```

## Practice

```quiz
id: ta-cycle
question: Both flows primary->secondary and secondary->primary replicate .* with the default policy. Why is primary.orders on the secondary not copied back to the primary?
options:
  - topics.exclude lists it by default
  - text: Its name says it came from primary, the flow's target, so the cycle rule skips it
    correct: true
  - Remote topics are internal topics
  - MirrorMaker only copies topics it created itself
explain: The source alias is read from the name, for every prefix, and the same alias never appears twice in a topic name.
```

```quiz
id: ta-aggregate
question: A consumer on the primary should read every order, local and from the secondary. What does it subscribe to?
options:
  - orders
  - secondary.orders
  - text: Both, for example with the pattern (secondary\.)?orders
    correct: true
  - primary.orders
explain: Merging is left to the consumer; the local topic holds only local records.
```

```quiz
id: ta-order
question: Customer 7 is updated in the EU cluster and, a second later, in the US cluster. In what order does a consumer in the EU see the two updates?
options:
  - Always EU first, by timestamp
  - Always US first, since it is newer
  - text: In no guaranteed order; they are in different partitions of different topics
    correct: true
  - In the same order as a consumer in the US
explain: Give each key a home region, or carry versions and merge.
```

```quiz
id: ta-linking
question: What does Cluster Linking do differently from MirrorMaker 2?
options:
  - It renames topics with the source alias
  - text: It makes read-only, offset-preserving mirror topics, so consumers move without translation
    correct: true
  - It runs as a Kafka Connect connector
  - It supports active-active writing to the same mirror topic
explain: It is a Confluent Server feature (vendor documentation), not part of Apache Kafka.
```

```quiz
id: ta-msk
question: How does MSK Replicator's Identical mode avoid replication loops when names do not change?
options:
  - It refuses two-way replication
  - text: It adds a header with the source cluster and topic to each replicated record
    correct: true
  - It keeps a list of replicated offsets
  - It prefixes the records' keys
explain: The header is __mskmr; the default Prefixed mode uses names, like MirrorMaker.
```

```quiz
id: ta-eventhubs
question: Which Event Hubs feature copies the events themselves to another region?
options:
  - Geo-disaster recovery
  - text: Geo-replication, on Premium and Dedicated
    correct: true
  - Availability zones
  - Capture
explain: Geo-disaster recovery replicates metadata only.
```

```quiz
id: ta-nats
question: What is the difference between a NATS JetStream mirror and a stream with sources?
options:
  - text: A mirror copies one stream, read-only, keeping sequence numbers; sources merge several streams, take local writes and renumber
    correct: true
  - A mirror spans clusters; sources stay in one
  - Sources keep sequence numbers; a mirror renumbers
  - There is none
explain: Across several upstreams, sources give no ordering guarantee.
```

```task
id: ta-active-active
title: Both ways at once
goal: |
  Each cluster has its own `orders`: three records on the primary, two on the secondary. Run one MirrorMaker 2, file at `~/lab/mm2/mm2.properties`, with flows in both directions, and wait until each cluster holds the other's orders as a remote topic. Stop MirrorMaker. Then read every order, local and remote, from the primary and write them sorted, one per line, to `/home/learner/lab/aa/all.txt`.
setup: |
  @include shared/mm2.sh
  mm2_fresh
  ptopic orders
  kafka-topics.sh --bootstrap-server $S --create --if-not-exists --topic orders >/dev/null 2>&1 || true
  printf 'eu-1\neu-2\neu-3\n' | kcat -b $P -P -t orders
  printf 'us-1\nus-2\n' | kcat -b $S -P -t orders
  rm -rf /home/learner/lab/mm2 /home/learner/lab/aa
  labdir mm2
  labdir aa
hints:
  - "`primary->secondary.enabled = true` and `secondary->primary.enabled = true`, with no `topics` lines."
  - "Wait for `secondary.orders:0:2` on localhost:9092 and `primary.orders:0:3` on localhost:9392."
  - "`kafka-console-consumer.sh --bootstrap-server localhost:9092 --include '(secondary\\.)?orders' --from-beginning --timeout-ms 10000 2>/dev/null | sort`"
checks:
  - name: the primary holds the secondary's orders
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic secondary.orders 2>/dev/null
    expect: "secondary.orders:0:2"
  - name: the secondary holds the primary's orders
    run: kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic primary.orders 2>/dev/null
    expect: "primary.orders:0:3"
  - name: no topic went round the loop
    run: (kafka-topics.sh --bootstrap-server localhost:9092 --list; kafka-topics.sh --bootstrap-server localhost:9392 --list) 2>/dev/null | grep -cE '^(primary\.secondary|secondary\.primary)\.'
    expect: "0"
  - name: all.txt holds the five orders, sorted
    run: cat /home/learner/lab/aa/all.txt
    expect: |
      eu-1
      eu-2
      eu-3
      us-1
      us-2
  - name: MirrorMaker has stopped
    run: pgrep -fc '[M]irrorMaker /home/learner/lab/'
    expect: "0"
    within: 60
solution: |
  cat > ~/lab/mm2/mm2.properties <<'EOF'
  clusters = primary, secondary
  primary.bootstrap.servers = localhost:9092
  secondary.bootstrap.servers = localhost:9392
  primary->secondary.enabled = true
  secondary->primary.enabled = true
  replication.factor = 1
  checkpoints.topic.replication.factor = 1
  heartbeats.topic.replication.factor = 1
  offset-syncs.topic.replication.factor = 1
  offset.storage.replication.factor = 1
  status.storage.replication.factor = 1
  config.storage.replication.factor = 1
  EOF
  LOG_DIR=$HOME/lab/mm2/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" connect-mirror-maker.sh -daemon ~/lab/mm2/mm2.properties
  timeout 180 sh -c 'until kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic secondary.orders 2>/dev/null | grep -qx secondary.orders:0:2; do sleep 2; done'
  timeout 120 sh -c 'until kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic primary.orders 2>/dev/null | grep -qx primary.orders:0:3; do sleep 2; done'
  pkill -f 'MirrorMaker /home/learner/lab/mm2'
  timeout 60 sh -c 'while pgrep -f "[M]irrorMaker /home/learner/lab/mm2" >/dev/null; do sleep 1; done'
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --include '(secondary\.)?orders' --from-beginning --timeout-ms 10000 2>/dev/null | sort > ~/lab/aa/all.txt
```

## Back to one node

```console runnable
$ pkill -f 'MirrorMaker /home/learner/lab/mm2'; timeout 60 sh -c 'while pgrep -f "[M]irrorMaker /home/learner/lab/mm2" >/dev/null; do sleep 1; done'

$ klab stop
stopped
```

This ends Part 5. The cluster is built, replicated, rebalanced and now copied to another; Part 6 connects it to everything else, starting with Kafka Connect, the framework MirrorMaker 2 has been running on all along.
