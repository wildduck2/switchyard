---
id: versions-in-kafka
title: Three kinds of version
summary: "A Kafka cluster has a software version (the release each node runs), a metadata.version (the format of the metadata log, which most new behaviour hangs on) and a level for each feature such as group.version or share.version. Nodes advertise what they support, the controller records what the cluster has finalized, and nothing new is written until an operator raises the level. Read all three on the lab's node, map releases to levels with version-mapping, and look up what a level depends on."
minutes: 35
objectives:
  - Tell the software version from `metadata.version` and from the other feature levels
  - Read a metadata version's name (`4.4-IV2`) and its level (33), and say what an internal version is
  - Name the six 4.4 features, their levels and what each turns on
  - Explain supported ranges, finalized levels and how the controller uses them to keep new records out until every node can read them
  - Map a release to its levels with `version-mapping` and look up dependencies with `feature-dependencies`, in `kafka-features.sh` and `kafka-storage.sh`
  - Place KIP-584, KIP-778 and KIP-1022 in the history of how Kafka gates new behaviour
sources:
  - title: "Upgrading to 4.4.0"
    url: https://kafka.apache.org/44/getting-started/upgrade/
  - title: "KRaft"
    url: https://kafka.apache.org/44/operations/kraft/
  - title: "KIP-584: Versioning scheme for features"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-584%3A+Versioning+scheme+for+features
  - title: "KIP-778: KRaft to KRaft upgrades"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-778%3A+KRaft+to+KRaft+Upgrades
  - title: "KIP-1022: Formatting and updating features"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1022%3A+Formatting+and+Updating+Features
  - title: "MetadataVersion.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/server-common/src/main/java/org/apache/kafka/server/common/MetadataVersion.java
  - title: "Feature.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/server-common/src/main/java/org/apache/kafka/server/common/Feature.java
  - title: "FeatureCommand.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/FeatureCommand.java
resources:
  - title: "FeatureControlManager.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/metadata/src/main/java/org/apache/kafka/controller/FeatureControlManager.java
    kind: reference
    note: "The controller code that accepts or refuses every feature change, with the exact error texts."
---

## Why one version number is not enough

Upgrading a cluster of many nodes means that for a while some nodes run the new release and some the old one. A new release often wants to write something the old one cannot read: a new field in a metadata record, a new record type, a new request between brokers. If the first upgraded node started writing it, the nodes still on the old release would choke on it.

So Kafka separates two things:

- **What a node can do**: fixed by the software it runs. A 4.4 node *understands* every 4.4 record format.
- **What the cluster may do**: a level stored in the cluster's own metadata, which only goes up when an operator says so, after every node runs software that understands it.

That gives three kinds of version, and an operator needs all three:

| Kind | Example | Where it lives | Who changes it |
| --- | --- | --- | --- |
| Software version | `4.4.0` | the jars on each node | you, by installing a release and restarting the node |
| `metadata.version` | `4.4-IV2`, level 33 | the metadata log, cluster-wide | you, with `kafka-features.sh`, after every node runs new enough software |
| Other feature levels | `group.version=1`, `share.version=2` | the metadata log, cluster-wide | the same |

## The software version

```console runnable
$ kafka-topics.sh --version
4.4.0

$ ls /opt/kafka/libs | grep -E '^kafka(-clients|-server|_2\.13)-[0-9]'
kafka-clients-4.4.0.jar
kafka-server-4.4.0.jar
kafka_2.13-4.4.0.jar
```

Every tool prints the release it belongs to with `--version`, the bare number and nothing else. The jar names say the same: `kafka-clients` is the client library, `kafka-server` and `kafka_2.13` the broker (2.13 is the Scala version the broker's remaining Scala code is built with). A release number is `major.minor.patch`: 4.4.0 is the first release of the 4.4 line, and 4.4.1 would be a patch with fixes only. The software version is per node, and during a rolling upgrade nodes differ.

## metadata.version

`metadata.version` is the format of the metadata log, and with it most of what a release adds to the cluster. KIP-778 introduced it for KRaft: it "takes over (and expands on) the role of inter.broker.protocol.version", the setting ZooKeeper-era clusters used ([KIP-778](https://cwiki.apache.org/confluence/display/KAFKA/KIP-778%3A+KRaft+to+KRaft+Upgrades)). It has two forms:

- a **name** such as `4.4-IV2`: the release it came with and an **internal version**, `IV0`, `IV1`, `IV2`..., one step for each change made during that release's development;
- a **level**, a plain number that grows by one with every step: `4.4-IV2` is level 33.

The 4.4 source lists every one, with a flag that says whether the step changed the metadata records themselves. That flag matters later, for downgrades:

| Level | Name | Changed metadata | What came with it |
| --- | --- | --- | --- |
| 7 | 3.3-IV3 | yes | the oldest a 4.4 node supports |
| 21 | 3.9-IV0 | no | the last 3.x release |
| 22 | 4.0-IV0 | no | group.version 1 (KIP-848) |
| 23 | 4.0-IV1 | yes | eligible leader replicas records (KIP-966) |
| 24 | 4.0-IV2 | no | transaction.version 1 and 2 (KIP-890) |
| 25 | 4.0-IV3 | no | asynchronous remote ListOffsets (KIP-1075) |
| 26 | 4.1-IV0 | no | ELR on by default for new clusters |
| 27 | 4.1-IV1 | no | Fetch v18 between replicas (KIP-1166) |
| 28 | 4.2-IV0 | no | share groups on by default (KIP-932) |
| 29 | 4.2-IV1 | no | streams groups on by default (KIP-1071) |
| 30 | 4.3-IV0 | yes | cordoned log directories (KIP-1066) |
| 31 | 4.4-IV0 | no | share-group dead-letter queues (KIP-1191) |
| 32 | 4.4-IV1 | yes | CIDR host patterns in ACLs (KIP-1276) |
| 33 | 4.4-IV2 | yes | controller unregistration (KIP-1312) |
| 34 | 4.5-IV0 | no | unstable: refused unless `unstable.feature.versions.enable=true` |

Levels 8 to 20 are the 3.4 to 3.8 steps, left out here. When you write a release without an internal version, as in `--release-version 4.0`, it means that release's **last** step: `4.0` is `4.0-IV3`, level 25. The 4.4 upgrade notes refer to these names, for example: controller unregistration "Requires metadata version `4.4-IV2`".

## The other features

Since KIP-1022, a behaviour that can be turned on separately has a feature of its own, each with its own small numbers ([KIP-1022](https://cwiki.apache.org/confluence/display/KAFKA/KIP-1022%3A+Formatting+and+Updating+Features)). 4.4 has six, from `Feature.java` and the classes it lists:

| Feature | Levels | What a level turns on | Default from |
| --- | --- | --- | --- |
| `kraft.version` | 0, 1 | 1: a dynamic controller quorum (KIP-853) | 3.9-IV0 |
| `transaction.version` | 0, 1, 2 | 2: the stronger transaction protocol (KIP-890) | 4.0-IV2 |
| `group.version` | 0, 1 | 1: the consumer group protocol (KIP-848) | 4.0-IV0 |
| `eligible.leader.replicas.version` | 0, 1 | 1: eligible leader replicas (KIP-966); needs `metadata.version` 23 | 4.1-IV0 |
| `share.version` | 0, 1, 2 | 1: share groups (KIP-932); 2: their dead-letter queues (KIP-1191) | 4.2-IV0, 4.4-IV0 |
| `streams.version` | 0, 1 | 1: the Streams rebalance protocol (KIP-1071) | 4.2-IV1 |

Level 0 means off. "Default from" is the metadata version at which a newly formatted cluster gets that level without asking; an existing cluster keeps the levels it has until an operator raises them. That is why a cluster upgraded from 4.1 to 4.4 still has no share groups until someone raises `share.version`, as [[share-groups]] showed.

## How a level gates new behaviour

Three pieces fit together, from KIP-584 and KIP-778:

1. **Supported ranges.** Each node knows, from its software, the lowest and highest level it can handle for every feature, and sends them to the controller when it registers.
2. **Finalized levels.** The active controller keeps one level per feature for the whole cluster, as `FeatureLevelRecord`s in the metadata log. KIP-584: "The controller will be the one and only entity modifying the information about finalized feature version levels."
3. **The checks.** The controller refuses to finalize a level that some registered node does not support. It refuses to register a broker that cannot support the levels already finalized, so that broker stays fenced and serves nothing. And code that would write a new record type, or answer a new request, first asks whether the finalized level allows it.

So a 4.4 node in a cluster finalized at 4.0 behaves like a 4.0 node where the metadata is concerned: it can *read* 4.4 records but none are written. Clients see the finalized levels too: every broker puts its supported and finalized features in its `ApiVersions` response, so a client can tell whether the cluster has, say, the consumer group protocol.

Read the ranges and finalized levels on the lab's node:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9092 describe
Feature: eligible.leader.replicas.version          SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 27
Feature: group.version                             SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 27
Feature: kraft.version                             SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 27
Feature: metadata.version                          SupportedMinVersion: 3.3-IV3          SupportedMaxVersion: 4.4-IV2          FinalizedVersionLevel: 4.4-IV2          Epoch: 27
Feature: share.version                             SupportedMinVersion: 0                SupportedMaxVersion: 2                FinalizedVersionLevel: 2                Epoch: 27
Feature: streams.version                           SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 27
Feature: transaction.version                       SupportedMinVersion: 0                SupportedMaxVersion: 2                FinalizedVersionLevel: 2                Epoch: 27
```

[[installing-kafka]] read this table once; now read it as an operator. `SupportedMinVersion` and `SupportedMaxVersion` are the range this node's software handles. `FinalizedVersionLevel` is what the cluster runs at. On a node formatted by 4.4 the two meet at the top: there is nothing to upgrade. After a rolling upgrade from an older release they do not, and the gap between `FinalizedVersionLevel` and `SupportedMaxVersion` is exactly what finalizing the upgrade will turn on. `Epoch` is an offset in the metadata log: asked through the broker, the offset of the metadata the broker has loaded, so it rises as the log grows and differs from node to node and run to run.

The levels sit in the metadata log like any other record. On a combined node a tool can ask the broker port or the controller port, and `--node-id N` asks one particular node:

```console runnable
$ kafka-features.sh --bootstrap-controller localhost:9093 describe --node-id 1 | grep metadata.version
Feature: metadata.version                          SupportedMinVersion: 3.3-IV3          SupportedMaxVersion: 4.4-IV2          FinalizedVersionLevel: 4.4-IV2          Epoch: 11
```

`--node-id` matters in a mixed cluster during an upgrade: each node reports its *own* supported range, so you can find the one still on old software. Without it, the tool asks whichever node the admin client picks.

The levels are the same through both doors, but the `Epoch` is not: 11 here against the broker's 27. A controller reports the offset at which the features last changed, which stays put until someone changes a level; a broker reports the offset of everything it has loaded. Compare levels, never epochs.

## Releases and levels: version-mapping

`version-mapping` prints the levels a release implies. It reads only the software, not the cluster, so it needs no `--bootstrap-server`:

```console runnable
$ kafka-features.sh version-mapping
metadata.version=33 (4.4-IV2)
kraft.version=1
transaction.version=2
group.version=1
eligible.leader.replicas.version=1
share.version=2
streams.version=1

$ kafka-features.sh version-mapping --release-version 4.0
metadata.version=25 (4.0)
kraft.version=1
transaction.version=2
group.version=1
eligible.leader.replicas.version=0
share.version=0
streams.version=0

$ kafka-features.sh version-mapping --release-version 3.9
metadata.version=21 (3.9)
kraft.version=1
transaction.version=0
group.version=0
eligible.leader.replicas.version=0
share.version=0
streams.version=0
```

- With no `--release-version`, the newest stable mapping, 4.4's. The features come in the order `Feature.java` lists them, not sorted by name as in `describe`.
- **`metadata.version=25 (4.0)`**: the level, and in brackets the release you typed. `4.0` means its last step, `4.0-IV3`, level 25, and the other lines are what a cluster at that level gets by default: a 4.0 cluster has the consumer group protocol and the new transactions, but no ELR, share or streams groups.
- At 3.9 everything but `kraft.version` is 0: the consumer group protocol and the new transactions did not exist yet.

`kafka-storage.sh` has the same subcommand, since the same table sets the levels a newly formatted node starts at:

```console runnable
$ kafka-storage.sh version-mapping --release-version 4.2 | head -2
metadata.version=29 (4.2)
kraft.version=1
```

A release the tool does not know is refused with the list of the ones it does:

```console runnable
$ kafka-features.sh version-mapping --release-version 3.2
Unknown metadata.version '3.2'. Supported metadata.version are: 3.3-IV3, 3.4-IV0, 3.5-IV0, 3.5-IV1, 3.5-IV2, 3.6-IV0, 3.6-IV1, 3.6-IV2, 3.7-IV0, 3.7-IV1, 3.7-IV2, 3.7-IV3, 3.7-IV4, 3.8-IV0, 3.9-IV0, 4.0-IV0, 4.0-IV1, 4.0-IV2, 4.0-IV3, 4.1-IV0, 4.1-IV1, 4.2-IV0, 4.2-IV1, 4.3-IV0, 4.4-IV0, 4.4-IV1, 4.4-IV2, 4.5-IV0

$ echo $?
1
```

The message goes to stderr and the tool exits 1. The list starts at `3.3-IV3`, the oldest a 4.4 node supports, and runs to `4.5-IV0`, the unstable step from the table above: lookups accept unstable versions, though a cluster refuses to run at one.

## Dependencies: feature-dependencies

Some levels need another feature at some level first. `feature-dependencies` says which:

```console runnable
$ kafka-features.sh feature-dependencies --feature eligible.leader.replicas.version=1
eligible.leader.replicas.version=1 requires:
    metadata.version=23 (4.0-IV1)

$ kafka-features.sh feature-dependencies --feature share.version=2 --feature group.version=1
share.version=2 has no dependencies.
group.version=1 has no dependencies.

$ kafka-features.sh feature-dependencies --feature metadata.version=33
metadata.version=33 (4.4-IV2) has no dependencies.

$ kafka-features.sh feature-dependencies --feature transaction.version=3
No feature:transaction.version with feature level 3
```

ELR level 1 needs metadata version 23 because that is where the ELR fields were added to the partition records: the feature cannot be on while the records have nowhere to keep it. `--feature` repeats for several lookups. A level the software does not define is an error, printed on stderr with exit status 1. Besides the listed ones, every feature above 0 needs a minimum `metadata.version` that the tool does not print. KIP-1022 put it at 3.3-IV0, the first version that could write feature levels to the metadata log; since 4.4 supports nothing older than 3.3-IV3, the controller checks for level 7.

## How it got here

- **KIP-584** (ZooKeeper era): introduced *supported* and *finalized* feature versions, an epoch, the `UpdateFeatures` API that only the controller serves, and the first `kafka-features` tool. Its motivation was the old `inter.broker.protocol.version`: "Changes to this configuration key requires a costly broker restart", which meant every upgrade restarted every broker twice, once for the new software and once for the new protocol version.
- **KIP-778** (KRaft): `metadata.version` replaces `inter.broker.protocol.version` and changes online, so an upgrade is one rolling restart and then a command. It splits downgrades into lossless and lossy ones, the tool's plain and `--unsafe` downgrades, which the next lesson tries.
- **KIP-1022**: feature defaults per release, `--release-version` and `--feature` on `kafka-storage.sh format`, `version-mapping` and `feature-dependencies` on both tools, and `upgrade --release-version`; the old `upgrade --metadata` option is kept but deprecated. It is also where `transaction.version` and `group.version` were defined.

ZooKeeper clusters kept `inter.broker.protocol.version` to the end; [[kraft-and-the-controller]] lists it among the settings 4.0 no longer reads.

```mistakes
- **Reading the software version as the cluster's version.** A node can run 4.4 in a cluster finalized at 4.0; `describe` shows both.
- **Expecting new features right after a rolling upgrade.** Nothing new is written until the levels are raised.
- **Thinking an upgraded cluster has the defaults of a new one.** It keeps its old levels; a 4.4 cluster formatted fresh and one upgraded from 4.1 differ until someone runs `kafka-features.sh upgrade`.
- **Reading `4.0` as `4.0-IV0`.** A bare release means its last internal version, here `4.0-IV3`.
- **Raising a feature before its dependency.** ELR level 1 needs `metadata.version` 23 first, or in the same command.
```

## Practice

```quiz
id: vk-three
question: A node runs Kafka 4.4.0 and `describe` shows `metadata.version` finalized at `4.0-IV3`. What is true?
options:
  - The node is broken
  - text: The node can read 4.4 metadata, but the cluster writes only what 4.0-IV3 allows until the level is raised
    correct: true
  - The node writes 4.4 records and the others ignore them
  - The cluster is in ZooKeeper mode
explain: The software sets what a node understands; the finalized level sets what the cluster writes.
```

```quiz
id: vk-bare
question: "Which metadata version does `--release-version 4.0` mean?"
options:
  - 4.0-IV0, level 22
  - text: 4.0-IV3, level 25, the last internal version of 4.0
    correct: true
  - Every 4.0 internal version at once
  - The newest version the node supports
explain: version-mapping prints `metadata.version=25 (4.0)`.
```

```quiz
id: vk-register
question: A broker whose software supports metadata versions up to 4.0-IV3 starts in a cluster finalized at 4.4-IV2. What does the controller do?
options:
  - Lowers the cluster to 4.0-IV3
  - text: Refuses its registration, so the broker stays fenced and serves nothing
    correct: true
  - Registers it and translates the records for it
  - Deletes the 4.4 records
explain: "KIP-778: a broker that cannot support the finalized features is rejected at registration."
```

```quiz
id: vk-gap
question: In `describe`, what does a gap between `FinalizedVersionLevel` and `SupportedMaxVersion` tell an operator?
options:
  - That a node is out of date
  - text: That the software supports more than the cluster uses, and raising the level would turn it on
    correct: true
  - That the controller is lagging
  - Nothing; they always differ
explain: On a freshly formatted 4.4 node they are equal.
```

```quiz
id: vk-584
question: What problem did KIP-584 and KIP-778 set out to remove?
options:
  - ZooKeeper's session timeouts
  - text: The double roll, restarting every broker once for new software and again for a new inter.broker.protocol.version
    correct: true
  - Slow consumer rebalances
  - Unclean leader elections
explain: metadata.version changes online, so an upgrade is one roll and a command.
```

```task
id: vk-mapping
title: Save the 4.2 mapping
goal: |
  Write the feature levels that release 4.2 implies, exactly as `kafka-features.sh version-mapping` prints them, to `/home/learner/lab/versions/map-4.2.txt`.
setup: mkdir -p /home/learner/lab/versions && rm -f /home/learner/lab/versions/map-4.2.txt
hints:
  - "`kafka-features.sh version-mapping --release-version 4.2`"
  - "`> ~/lab/versions/map-4.2.txt` sends it to the file."
checks:
  - name: the file holds the 4.2 metadata version
    run: head -1 /home/learner/lab/versions/map-4.2.txt
    expect: metadata.version=29 (4.2)
  - name: it is the tool's whole mapping
    run: |
      [ -s /home/learner/lab/versions/map-4.2.txt ] || { echo "map-4.2.txt is missing or empty"; exit 0; }
      kafka-features.sh version-mapping --release-version 4.2 2>/dev/null | diff - /home/learner/lab/versions/map-4.2.txt >/dev/null && echo same || echo different
    expect: same
solution: |
  kafka-features.sh version-mapping --release-version 4.2 > ~/lab/versions/map-4.2.txt
```

```task
id: vk-dependency
title: Find what ELR needs
goal: |
  Find the metadata version that `eligible.leader.replicas.version=1` depends on, and write its name (such as `3.9-IV0`), and nothing else, to `/home/learner/lab/versions/elr-needs.txt`.
setup: mkdir -p /home/learner/lab/versions && rm -f /home/learner/lab/versions/elr-needs.txt
hints:
  - "`kafka-features.sh feature-dependencies --feature eligible.leader.replicas.version=1`"
  - "The name is in brackets on the `metadata.version=` line; `sed -n 's/.*(\\(.*\\)).*/\\1/p'` prints what is between them."
checks:
  - name: elr-needs.txt names the metadata version
    run: cat /home/learner/lab/versions/elr-needs.txt
    expect: 4.0-IV1
solution: |
  kafka-features.sh feature-dependencies --feature eligible.leader.replicas.version=1 | sed -n 's/.*(\(.*\)).*/\1/p' > ~/lab/versions/elr-needs.txt
```
