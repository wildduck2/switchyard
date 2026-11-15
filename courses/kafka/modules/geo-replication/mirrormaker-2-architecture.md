---
id: mirrormaker-2-architecture
title: MirrorMaker 2's architecture
summary: "MirrorMaker 2 is three Kafka Connect connectors and a driver that runs them without a Connect cluster. Learn what the source, checkpoint and heartbeat connectors each do, write a connect-mirror-maker.sh properties file line by line, run a flow from the primary to the secondary, read every topic it creates on both clusters with the formatters Kafka ships, and choose how remote topics are named."
minutes: 45
objectives:
  - Say what MirrorSourceConnector, MirrorCheckpointConnector and MirrorHeartbeatConnector each do
  - Name the three ways to run MirrorMaker 2, and what dedicated mode's herders are
  - Write a properties file with `clusters`, bootstrap servers, a flow, its topics and the replication factors
  - Start and stop `connect-mirror-maker.sh`, and find its log
  - Read every topic MirrorMaker 2 creates on both clusters, with the heartbeat and offset-sync formatters
  - Name remote topics with `DefaultReplicationPolicy` or `IdentityReplicationPolicy`, and say what each risks
sources:
  - title: "Geo-replication (cross-cluster data mirroring)"
    url: https://kafka.apache.org/44/operations/geo-replication-cross-cluster-data-mirroring/
  - title: "MirrorMaker configs"
    url: https://kafka.apache.org/44/configuration/mirrormaker-configs/
  - title: "KIP-382: MirrorMaker 2.0"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-382%3A+MirrorMaker+2.0
  - title: "connect-mirror-maker.properties, the sample configuration"
    url: https://github.com/apache/kafka/blob/4.4/config/connect-mirror-maker.properties
resources:
  - title: "ReplicationPolicy.java: the names of the internal topics"
    url: https://github.com/apache/kafka/blob/4.4/connect/mirror-client/src/main/java/org/apache/kafka/connect/mirror/ReplicationPolicy.java
    kind: reference
    note: heartbeatsTopic, offsetSyncsTopic and checkpointsTopic, and how a remote topic name is read.
  - title: "IdentityReplicationPolicy.java"
    url: https://github.com/apache/kafka/blob/4.4/connect/mirror-client/src/main/java/org/apache/kafka/connect/mirror/IdentityReplicationPolicy.java
    kind: reference
    note: Why it keeps names, and why it cannot detect cycles.
  - title: "KIP-597: MirrorMaker2 internal topics formatters"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-597%3A+MirrorMaker2+internal+topics+Formatters
    kind: spec
    note: The HeartbeatFormatter, CheckpointFormatter and OffsetSyncFormatter used in this module.
---

## From MirrorMaker to MirrorMaker 2

Kafka has shipped a cross-cluster copier for a long time. The first MirrorMaker was a consumer and a producer in one process, much like the previous lesson's kcat pipe, with the same faults: default configs on new topics, partitioning lost, no group migration, no active-active. KIP-382 replaced it with **MirrorMaker 2**, "a new multi-cluster, cross-data-center replication engine based on the Connect framework" ([KIP-382](https://cwiki.apache.org/confluence/display/KAFKA/KIP-382%3A+MirrorMaker+2.0)). The old one was deprecated in 3.0 and is gone from Kafka 4; in 4.4, "MirrorMaker" means MirrorMaker 2, started with `connect-mirror-maker.sh`.

What it does, from the docs: it "replicates topics (data plus configurations)", "replicates consumer groups including offsets to migrate applications between clusters", "replicates ACLs", "preserves partitioning", and "automatically detects new topics and partitions" ([geo-replication](https://kafka.apache.org/44/operations/geo-replication-cross-cluster-data-mirroring/)).

## Three connectors

MirrorMaker 2 is built on **Kafka Connect**, the framework Part 6 covers in full. What you need here: a **connector** is a plugin that moves data between Kafka and something else; it splits its work into **tasks**; tasks run inside **workers**; and Connect stores each task's progress (its source offsets) in a Kafka topic, so a restarted task continues where it stopped. MirrorMaker 2 is three source connectors, each reading something from the source cluster and writing to the target:

| Connector | Reads from the source | Writes to the target |
| --- | --- | --- |
| `MirrorSourceConnector` | the records of the replicated topics; topic configs, partition counts and ACLs | the records into remote topics; configs, partitions and ACLs onto them; offset syncs |
| `MirrorCheckpointConnector` | the committed offsets of consumer groups | checkpoints: those offsets translated to the target, in `<source>.checkpoints.internal`, and optionally into the groups themselves |
| `MirrorHeartbeatConnector` | nothing | a heartbeat record every second into `heartbeats` |

The source connector's tasks are a consumer on the source and a producer on the target, with Connect keeping track of the source offsets. Records are copied as bytes, with `ByteArrayConverter`, so nothing is decoded or re-encoded: key, value, headers, timestamp and partition number are kept. KIP-382 also proposed a `MirrorSinkConnector`; it never shipped.

## Three ways to run it

KIP-382 lists four. The fourth, a "legacy mode" run by the old MirrorMaker scripts, went with those scripts; the three that remain:

1. **A dedicated MirrorMaker cluster**, `connect-mirror-maker.sh` with one properties file. No Connect cluster needed: the driver runs the Connect workers itself. This is what the geo-replication page documents, and what this module runs.
2. **Connectors in an existing distributed Connect cluster**, created through Connect's REST API with settings like `source.cluster.alias`, `target.cluster.alias` and `source.cluster.bootstrap.servers`. The records go to the Kafka cluster the Connect workers use. The docs warn that "the names of configuration settings may vary between deployment modes".
3. **A standalone Connect worker** with a `MirrorSourceConnector` config, for small or test setups.

In dedicated mode, the driver creates one **herder** per source-to-target pair. A herder is what a Connect worker uses to join its group and share connectors and tasks; MirrorMaker's herder for `primary->secondary` coordinates through the target cluster, `secondary`, and stores its configs, offsets and status there. Running more MirrorMaker processes with the same file makes them find each other through those groups and share the tasks: "MirrorMaker processes that are configured to replicate the same Kafka clusters run in a distributed setup". The same mechanism is why the docs warn that two processes with different settings for the same target cluster are "racy": they share one configuration, and the elected leader's wins.

## The properties file

Make a folder in `~/lab` and write the file:

```console runnable
$ mkdir -p ~/lab/mm2
```

```sh runnable
cat > ~/lab/mm2/mm2.properties <<'EOF'
# the clusters and their aliases
clusters = primary, secondary
primary.bootstrap.servers = localhost:9092
secondary.bootstrap.servers = localhost:9392

# one flow: primary to secondary, the topic orders only
primary->secondary.enabled = true
primary->secondary.topics = orders

# one broker per cluster: everything MirrorMaker creates gets one replica
replication.factor = 1
checkpoints.topic.replication.factor = 1
heartbeats.topic.replication.factor = 1
offset-syncs.topic.replication.factor = 1
offset.storage.replication.factor = 1
status.storage.replication.factor = 1
config.storage.replication.factor = 1

# lab speed: look for new topics every 10 s instead of every 10 minutes
refresh.topics.interval.seconds = 10
EOF
```

Line by line:

- **`clusters`** (required) names the clusters with **aliases**, short names MirrorMaker uses in topic names, internal topics and metrics. Pick them once: renaming an alias renames every remote topic.
- **`<alias>.bootstrap.servers`** (required) is how to reach each cluster. Any setting prefixed with an alias applies to that cluster's clients; `<alias>.security.protocol=SSL` and its keystore settings are how a real flow is secured.
- **`primary->secondary.enabled = true`** turns on the **replication flow** from `primary` to `secondary`. Flows are directional and off by default (`{source}->{target}.enabled`, default `false`); two-way replication needs both.
- **`primary->secondary.topics = orders`** is the topics to replicate on that flow, a comma-separated list of names or regular expressions, each matched against the whole name. The default for every flow is `topics = .*`. A setting with the `source->target.` prefix applies to that flow only; without it, to all flows.
- **`replication.factor`** is the replication factor of the **remote topics** MirrorMaker creates on the target. Its default is 2, which one broker cannot satisfy.
- **`checkpoints.topic.replication.factor`**, **`heartbeats.topic.replication.factor`** and **`offset-syncs.topic.replication.factor`** are MirrorMaker's own topics, default 3 each.
- **`offset.storage.replication.factor`**, **`status.storage.replication.factor`** and **`config.storage.replication.factor`** are the three topics every distributed Connect worker keeps. These seven lines are the sample `connect-mirror-maker.properties`'s own, set to 1 there too, with the advice that "For anything other than development testing, a value greater than 1 is recommended to ensure availability such as 3."
- **`refresh.topics.interval.seconds`** is how often the source connector looks for new topics and partitions on the source, default 600. Ten seconds is for the lab.

## Starting it

```console runnable
$ klab second
second cluster up: localhost:9392

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 2
Created topic orders.

$ for p in 0 1; do seq 1 5 | sed "s/^/p$p-/" | kcat -b localhost:9092 -P -t orders -p $p; done

$ LOG_DIR=$HOME/lab/mm2/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" connect-mirror-maker.sh -daemon ~/lab/mm2/mm2.properties
```

The topic gets two partitions with five records each (`kcat -p` picks the partition). Then the start line:

- **`connect-mirror-maker.sh`** runs `org.apache.kafka.connect.mirror.MirrorMaker` with the file given. It can also take `--clusters` with aliases, the next lesson's subject.
- **`-daemon`** starts it in the background and returns at once; its console output goes to `mirrorMaker.out` in `LOG_DIR`.
- **`LOG_DIR`** is where its logs go; the script's own log configuration writes `connect.log` there.
- **`KAFKA_HEAP_OPTS`** caps the heap at 192 MB. The script's default is `-Xms256M -Xmx2G`, too much beside two clusters in the lab.

Nothing is replicated at once: "After startup, it may take a few minutes until a MirrorMaker process first begins to replicate data." The herders join their groups, the leader configures the connectors, and the tasks start. Wait for the remote topic to fill, with a bound:

```console runnable
$ timeout 180 sh -c 'until kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic primary.orders 2>/dev/null | grep -qx primary.orders:1:5; do sleep 2; done'

$ kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic primary.orders
primary.orders:0:5
primary.orders:1:5
```

`timeout 180` ends the loop after three minutes if nothing arrives, instead of waiting for ever. The remote topic is **`primary.orders`**, with the same two partitions and five records in each: partition i of the source went to partition i of the remote topic.

The log shows the herders:

```console runnable
$ grep -o 'creating herder for [a-z>-]*' ~/lab/mm2/logs/connect.log
creating herder for secondary->primary
creating herder for primary->secondary

$ grep -c 'Kafka MirrorMaker started' ~/lab/mm2/logs/connect.log
1
```

`creating herder for` is logged once per herder as the process starts, and `Kafka MirrorMaker started` once, when all of them are up. Two herders for one flow, and the order they are created in does not matter. `secondary->primary` replicates nothing, since that flow is not enabled. It exists for heartbeats: by default a herder is created for every pair of clusters, enabled or not, unless `emit.heartbeats.enabled` is false for that pair. Its heartbeat connector writes heartbeats into the primary, which the enabled flow then copies to the secondary: a round trip that shows MirrorMaker can write to the primary and carry what is there to the secondary.

## What it created

```console runnable
$ timeout 60 sh -c 'until kafka-topics.sh --bootstrap-server localhost:9392 --list 2>/dev/null | grep -qx primary.heartbeats; do sleep 2; done'

$ kafka-topics.sh --bootstrap-server localhost:9092 --list
__consumer_offsets
heartbeats
mm2-configs.secondary.internal
mm2-offset-syncs.secondary.internal
mm2-offsets.secondary.internal
mm2-status.secondary.internal
orders

$ kafka-topics.sh --bootstrap-server localhost:9392 --list
__consumer_offsets
heartbeats
mm2-configs.primary.internal
mm2-offsets.primary.internal
mm2-status.primary.internal
primary.checkpoints.internal
primary.heartbeats
primary.orders
```

The first command waits, for up to a minute, for `primary.heartbeats`. It comes later than `primary.orders`: the primary's `heartbeats` topic is only created once the other herder's heartbeat connector starts, and the source connector notices it on its next look for new topics, every 10 seconds with this file.

Every name, by cluster:

| Topic | On | Written by | Holds |
| --- | --- | --- | --- |
| `primary.orders` | secondary | the source connector | the copy of `orders`, a **remote topic** |
| `mm2-offset-syncs.secondary.internal` | primary | the source connector | **offset syncs**: pairs of a source offset and the target offset it became, for each replicated partition. It lives on the source by default (`offset-syncs.topic.location = source`) |
| `primary.checkpoints.internal` | secondary | the checkpoint connector | **checkpoints**: groups' committed offsets, translated, keyed by group, topic and partition |
| `heartbeats` | both | each herder's heartbeat connector | one heartbeat a second for its flow |
| `primary.heartbeats` | secondary | the source connector | the primary's `heartbeats`, replicated like any topic |
| `mm2-configs.<source>.internal`, `mm2-offsets.<source>.internal`, `mm2-status.<source>.internal` | the target of each herder | the herder's Connect worker | Connect's own topics: connector configs, the source connector's progress through each source partition, and connector and task status |
| `__consumer_offsets` | both | the brokers | created when the herders' groups first joined |

The checkpoint, heartbeat and offset-sync topics have one partition each and are compacted, like `__consumer_offsets`: only the latest record for each key matters. Notice which herder writes where: the `primary->secondary` herder keeps its Connect topics on the secondary and its offset syncs on the primary, and the `secondary->primary` herder keeps its Connect topics on the primary.

`mm2-offsets.primary.internal` is the reason a restarted MirrorMaker does not copy everything again: it stores, for each source partition, the last source offset that was copied. Deleting it, or starting a new target cluster, makes MirrorMaker start each partition from the beginning.

## Reading the internal topics

Their records are binary, written with Kafka's internal serialisation. Kafka ships a formatter for each, which the console consumer loads with `--formatter`. The heartbeats on the secondary:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9392 --topic heartbeats --from-beginning --max-messages 1 --timeout-ms 10000 --formatter org.apache.kafka.connect.mirror.formatters.HeartbeatFormatter
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
Heartbeat{sourceClusterAlias=primary, targetClusterAlias=secondary, timestamp=1794706021387}
Processed a total of 1 messages

$ kafka-console-consumer.sh --bootstrap-server localhost:9392 --topic primary.heartbeats --from-beginning --max-messages 1 --timeout-ms 10000 --formatter org.apache.kafka.connect.mirror.formatters.HeartbeatFormatter 2>/dev/null
Heartbeat{sourceClusterAlias=secondary, targetClusterAlias=primary, timestamp=1794706021472}
```

The first line of every console consumer is a notice from the client, not an error: the new consumer rebalance protocol of KIP-848 is production-ready, and the console consumer still uses the classic group protocol unless given `group.protocol=consumer` ([[rebalancing]] covers both). It goes to standard error, so `2>/dev/null` hides it, together with the closing `Processed a total of 1 messages`. The rest:

- **`--formatter org.apache.kafka.connect.mirror.formatters.HeartbeatFormatter`** decodes each record into `Heartbeat{...}`: the flow's source and target aliases and the time it was made, in milliseconds. These are the oldest heartbeats in each topic, from the first seconds after MirrorMaker started.
- **`--max-messages 1`** stops after one record, and **`--timeout-ms 10000`** stops after ten seconds without a record, whichever comes first, so the command always returns.

The `heartbeats` topic on the secondary holds the `primary->secondary` herder's heartbeats: proof that the MirrorMaker process can write to the secondary. `primary.heartbeats` holds the heartbeats the `secondary->primary` herder wrote into the primary, copied back by the enabled flow: proof the primary's data reaches the secondary. KIP-382's monitoring idea is exactly that: a consumer on the target that sees fresh heartbeats in a remote heartbeats topic knows "a) the connector is running and b) the corresponding source cluster is available". With many clusters the names chain, like `backup.us-west.us-east.heartbeats`, and that is how `RemoteClusterUtils.upstreamClusters()` finds every cluster upstream.

The offset syncs on the primary:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic mm2-offset-syncs.secondary.internal --from-beginning --timeout-ms 10000 --formatter org.apache.kafka.connect.mirror.formatters.OffsetSyncFormatter 2>/dev/null | grep orders
OffsetSync{topicPartition=orders-0, upstreamOffset=0, downstreamOffset=0}
OffsetSync{topicPartition=orders-1, upstreamOffset=0, downstreamOffset=0}
OffsetSync{topicPartition=orders-0, upstreamOffset=4, downstreamOffset=4}
OffsetSync{topicPartition=orders-1, upstreamOffset=4, downstreamOffset=4}
```

Each says "source offset `upstreamOffset` of this partition is target offset `downstreamOffset`". The first record MirrorMaker copies from each partition gets one at once, offset 0 here. The next four do not get their own, since the mapping has not drifted; MirrorMaker keeps the latest of them and writes it at Connect's next periodic offset commit, within about a minute. That is the `upstreamOffset=4` pair, the last record of each partition. Run the command sooner and you see only the two lines for offset 0. Here the two numbers agree, since both topics started empty; the fourth lesson makes them differ, explains when a sync is written, and uses these syncs to translate group offsets. The topic also holds syncs for `heartbeats-0`, the other replicated topic, which `grep` left out.

## The records

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9392 --topic primary.orders --partition 1 --offset 0 --max-messages 5 --timeout-ms 10000 2>/dev/null
p1-1
p1-2
p1-3
p1-4
p1-5
```

`--partition 1 --offset 0` reads one partition from a given offset, with no group. The remote partition holds exactly the source partition's records, in order. The timestamps are the originals too, unlike the hand copy:

```console runnable
$ kcat -b localhost:9092 -C -t orders -p 1 -o 0 -c 1 -e -q -f '%T\n'
%4|1794706063.139|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
1794706004352

$ kcat -b localhost:9392 -C -t primary.orders -p 1 -o 0 -c 1 -e -q -f '%T\n'
%4|1794706063.201|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
1794706004352
```

After librdkafka's `CONFWARN` line, which the first lesson met, both print the same timestamp: the remote record carries the time the original was produced, not the time MirrorMaker copied it.

## Stopping it

The docs stop MirrorMaker with SIGTERM: "`kill <MirrorMaker pid>`". `pkill -f` finds the process by its command line, which holds the path of its properties file:

```console runnable
$ pkill -f 'MirrorMaker /home/learner/lab/mm2'

$ timeout 60 sh -c 'while pgrep -f "[M]irrorMaker /home/learner/lab/mm2" >/dev/null; do sleep 1; done'
```

`pkill` sends SIGTERM, and MirrorMaker stops its connectors and leaves its groups. The loop waits until the process has gone, up to a minute. Inside `sh -c`, the pattern is written `[M]irrorMaker`: the regular expression still matches "MirrorMaker", but no longer matches the text of the `sh -c` command itself, which would otherwise keep the loop waiting on its own shell. A configuration change needs exactly this: "To make configuration changes take effect, the MirrorMaker process(es) must be restarted."

## Naming remote topics

The **replication policy** decides how a remote topic is named, and how a name is read back. The default, `replication.policy.class = org.apache.kafka.connect.mirror.DefaultReplicationPolicy`, names it `{source}.{source_topic_name}`, with the separator set by `replication.policy.separator`, default `.`:

```
us-west         us-east
=========       =================
                bar-topic
foo-topic  -->  us-west.foo-topic
```

KIP-382 calls these **remote topics** and gives them firm rules: a remote topic has the same number of partitions as its source, "remote partition i is a replica of source partition i", and it has a single source. Local and remote records never mix in one partition, which is what makes active-active and aggregation possible later. Reading a name back, the default policy treats everything before the first separator as a source alias. So `primary.orders` comes from `primary`, and a local topic called `eu.orders` would look like a remote topic from a cluster called `eu`. That only matters if `eu` is one of your aliases, but it is a reason to avoid the separator in your own topic names.

**`org.apache.kafka.connect.mirror.IdentityReplicationPolicy`** keeps the names: `orders` is replicated to `orders`. Heartbeats are still prefixed (`primary.heartbeats`), so monitoring keeps working. It suits **migrations** and simple **active-passive** setups where clients should not change topic names. What it gives up is in its source: the policy "cannot know the source of a remote topic based on its name alone", so MirrorMaker cannot detect a cycle from the name. Two flows in opposite directions with the identity policy would copy every record back and forth for ever. The last lesson shows the default policy stopping exactly that loop.

The separator also names the checkpoint and offset-sync topics, unless `replication.policy.internal.topic.separator.enabled` is false, which the configs page says may be needed when upgrading from older versions that did not let those names be customised, so the existing topics keep being used.

```mistakes
- **Leaving the default replication factors on a small target.** `replication.factor` (2) and the internal topics (3) fail to create on a one- or two-broker cluster.
- **Forgetting `{source}->{target}.enabled = true`.** Flows are off by default; MirrorMaker starts and replicates nothing.
- **Running two MirrorMaker processes with different files for the same target.** They share one configuration through the target cluster, and only one file's settings win.
- **Using `IdentityReplicationPolicy` for two-way replication.** Nothing in the name says where a record came from, so the flows loop.
- **Expecting replication the moment MirrorMaker starts.** The herders join and the connectors start first; wait for the remote topic with a bound.
- **Deleting `mm2-offsets.<source>.internal` on the target.** MirrorMaker forgets how far it got and copies every partition from the start.
```

## Practice

```quiz
id: ma-checkpoint
question: Which connector writes the translated offsets of consumer groups to the target?
options:
  - MirrorSourceConnector
  - text: MirrorCheckpointConnector
    correct: true
  - MirrorHeartbeatConnector
  - MirrorSinkConnector
explain: The source connector writes the offset syncs the translation is based on; the checkpoint connector writes the checkpoints.
```

```quiz
id: ma-name
question: With the default policy, what is the topic invoices on the cluster aliased eu called on the cluster aliased us?
options:
  - invoices
  - us.invoices
  - text: eu.invoices
    correct: true
  - invoices.eu
explain: "{source}.{source_topic_name}, with the separator replication.policy.separator, default '.'."
```

```quiz
id: ma-herders
question: A file enables only primary->secondary. Why does MirrorMaker also create a secondary->primary herder?
options:
  - To replicate secondary's topics back
  - text: For heartbeats; a herder is created for every pair unless heartbeats are turned off for it
    correct: true
  - To store the offset syncs
  - It does not; that is a misconfiguration
explain: Its heartbeats land on the primary and come back to the secondary as primary.heartbeats.
```

```quiz
id: ma-syncs
question: Where is mm2-offset-syncs.secondary.internal by default?
options:
  - On the secondary
  - text: On the primary, the source cluster
    correct: true
  - In the Connect offsets topic
  - In a local file
explain: offset-syncs.topic.location defaults to source; it can be set to target.
```

```quiz
id: ma-identity
question: What does IdentityReplicationPolicy change, and what does it cost?
options:
  - text: Remote topics keep the source name; MirrorMaker can no longer detect replication cycles from names
    correct: true
  - Remote topics get a random name; offsets are kept
  - Nothing is renamed, including heartbeats; monitoring stops working
  - Records are no longer copied as bytes
explain: Heartbeats are still prefixed. Two-way replication with it loops.
```

```quiz
id: ma-progress
question: MirrorMaker restarts. How does it know where to resume each source partition?
options:
  - From the committed offsets of a consumer group on the source
  - text: From the Connect offsets topic its herder keeps on the target, mm2-offsets.<source>.internal
    correct: true
  - From the offset syncs
  - It starts from the end of each partition
explain: The source connector's consumer uses no group; Connect stores its progress.
```

```task
id: ma-flow
title: Replicate a keyed topic
goal: |
  The primary has `clicks`, three partitions with 4, 2 and 3 records. Start a MirrorMaker 2 flow from the primary (alias `primary`) to the second cluster (alias `secondary`) that replicates only `clicks`, with a properties file at `~/lab/mm2/mm2.properties`. Wait until the remote topic holds every record, partition by partition, then stop MirrorMaker.
setup: |
  @include shared/mm2.sh
  mm2_fresh
  ptopic clicks --partitions 3
  seq 1 4 | sed 's/^/c0-/' | kcat -b $P -P -t clicks -p 0
  seq 1 2 | sed 's/^/c1-/' | kcat -b $P -P -t clicks -p 1
  seq 1 3 | sed 's/^/c2-/' | kcat -b $P -P -t clicks -p 2
  rm -rf /home/learner/lab/mm2
  labdir mm2
hints:
  - "`clusters`, the two `bootstrap.servers`, `primary->secondary.enabled = true` and `primary->secondary.topics = clicks`, plus the seven replication factors set to 1."
  - "`LOG_DIR=$HOME/lab/mm2/logs KAFKA_HEAP_OPTS=\"-Xmx192m -Xms192m\" connect-mirror-maker.sh -daemon ~/lab/mm2/mm2.properties`"
  - "Wait with `timeout 180 sh -c 'until ...; do sleep 2; done'` on `kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic primary.clicks`, then `pkill -f 'MirrorMaker /home/learner/lab/mm2'`."
checks:
  - name: primary.clicks has every record, in the same partitions
    run: kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic primary.clicks 2>/dev/null
    expect: |
      primary.clicks:0:4
      primary.clicks:1:2
      primary.clicks:2:3
    within: 60
  - name: no other topic of the primary was replicated
    run: kafka-topics.sh --bootstrap-server localhost:9392 --list 2>/dev/null | grep -E '^primary\.' | grep -vx -e primary.clicks -e primary.heartbeats -e primary.checkpoints.internal | wc -l
    expect: "0"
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
  primary->secondary.topics = clicks
  replication.factor = 1
  checkpoints.topic.replication.factor = 1
  heartbeats.topic.replication.factor = 1
  offset-syncs.topic.replication.factor = 1
  offset.storage.replication.factor = 1
  status.storage.replication.factor = 1
  config.storage.replication.factor = 1
  EOF
  LOG_DIR=$HOME/lab/mm2/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" connect-mirror-maker.sh -daemon ~/lab/mm2/mm2.properties
  timeout 180 sh -c 'until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic primary.clicks 2>/dev/null | grep -cxE "primary.clicks:(0:4|1:2|2:3)")" = 3 ]; do sleep 2; done'
  pkill -f 'MirrorMaker /home/learner/lab/mm2'
  timeout 60 sh -c 'while pgrep -f "[M]irrorMaker /home/learner/lab/mm2" >/dev/null; do sleep 1; done'
```

```task
id: ma-keep-name
title: Keep the topic's name
goal: |
  The team is migrating `ledger` to the second cluster and its clients must keep using the name `ledger`. Replicate `ledger` from the primary to the secondary with a policy that keeps topic names, using `~/lab/mm2/mm2.properties`. Wait until all five records are there, then stop MirrorMaker.
setup: |
  @include shared/mm2.sh
  mm2_fresh
  ptopic ledger
  seq 1 5 | sed 's/^/entry-/' | kcat -b $P -P -t ledger
  rm -rf /home/learner/lab/mm2
  labdir mm2
hints:
  - "`replication.policy.class = org.apache.kafka.connect.mirror.IdentityReplicationPolicy`"
  - "The rest of the file is the first task's, with `primary->secondary.topics = ledger`."
checks:
  - name: ledger on the secondary has the five records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic ledger 2>/dev/null
    expect: "ledger:0:5"
    within: 60
  - name: no prefixed copy was made
    run: kafka-topics.sh --bootstrap-server localhost:9392 --list 2>/dev/null | grep -cx primary.ledger
    expect: "0"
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
  primary->secondary.topics = ledger
  replication.policy.class = org.apache.kafka.connect.mirror.IdentityReplicationPolicy
  replication.factor = 1
  checkpoints.topic.replication.factor = 1
  heartbeats.topic.replication.factor = 1
  offset-syncs.topic.replication.factor = 1
  offset.storage.replication.factor = 1
  status.storage.replication.factor = 1
  config.storage.replication.factor = 1
  EOF
  LOG_DIR=$HOME/lab/mm2/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" connect-mirror-maker.sh -daemon ~/lab/mm2/mm2.properties
  timeout 180 sh -c 'until kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic ledger 2>/dev/null | grep -qx ledger:0:5; do sleep 2; done'
  pkill -f 'MirrorMaker /home/learner/lab/mm2'
  timeout 60 sh -c 'while pgrep -f "[M]irrorMaker /home/learner/lab/mm2" >/dev/null; do sleep 1; done'
```

## Back to one node

If MirrorMaker still runs from the lesson, stop it first, then the second cluster:

```console runnable
$ pkill -f 'MirrorMaker /home/learner/lab/mm2'; timeout 60 sh -c 'while pgrep -f "[M]irrorMaker /home/learner/lab/mm2" >/dev/null; do sleep 1; done'

$ klab stop
stopped
```

The primary keeps `heartbeats`, the offset syncs and the `secondary->primary` herder's Connect topics until the reset. The next lesson filters topics, watches configs and partitions follow, and measures the flow's lag.
