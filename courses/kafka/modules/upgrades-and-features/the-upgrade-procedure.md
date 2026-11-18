---
id: the-upgrade-procedure
title: The upgrade procedure
summary: "The 4.4 upgrade guide in practice: which clusters can upgrade straight to 4.4 and which need a stop at 3.9 first, what to check before you start (release notes, Java, removed settings, client versions), the rolling restart onto the new software, and the one command that finalizes it. Then 4.4's new formatting rule, KIP-1170, and what it means for rollbacks and new nodes. Simulate the end of a 4.0-to-4.4 upgrade on the scratch node: a 4.4 node with 4.0's metadata, verified and then finalized."
minutes: 40
objectives:
  - Say which clusters can upgrade straight to 4.4, and the paths for older KRaft clusters and ZooKeeper clusters
  - List the checks before an upgrade, client compatibility and KIP-896's minimums among them
  - "Follow the procedure: roll every node onto the new software, verify, then finalize with `kafka-features.sh upgrade --release-version`"
  - Say when a rollback is possible (before finalizing) and when it is not
  - Apply KIP-1170's rule that a broker must not be older than the tool that formatted its storage
  - Simulate the end of a 4.0-to-4.4 upgrade and finalize it, reading the controller's log
sources:
  - title: "Upgrading to 4.4.0"
    url: https://kafka.apache.org/44/getting-started/upgrade/
  - title: "Compatibility"
    url: https://kafka.apache.org/44/getting-started/compatibility/
  - title: "KRaft vs ZooKeeper"
    url: https://kafka.apache.org/44/getting-started/zk2kraft/
  - title: "KRaft"
    url: https://kafka.apache.org/44/operations/kraft/
  - title: "KIP-1170: Unify cluster metadata bootstrapping"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1170%3A+Unify+cluster+metadata+bootstrapping
  - title: "KIP-896: Remove old client protocol API versions in Kafka 4.0"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-896%3A+Remove+old+client+protocol+API+versions+in+Kafka+4.0
  - title: "KIP-778: KRaft to KRaft upgrades"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-778%3A+KRaft+to+KRaft+Upgrades
---

## Where you can start from

The 4.4 upgrade guide's section is headed "Upgrading Servers to 4.4.0 from any version 3.3.x through 4.3.0", and that is all it says: the heading has no text under it. The conditions and the steps are in the 4.0, 4.2 and 4.3 sections, which repeat each other release after release, so read them with 4.4 in place of 4.3 ([upgrade](https://kafka.apache.org/44/getting-started/upgrade/)):

| The cluster now | Path to 4.4 |
| --- | --- |
| KRaft, software and `metadata.version` 3.3.x or later | straight to 4.4: "the software and metadata versions must be at least 3.3.x" |
| KRaft older than 3.3.x | to 3.9.x first: "For clusters in KRaft mode with versions older than 3.3.x, we recommend upgrading to 3.9.x" |
| ZooKeeper mode, any version | "Clusters in ZooKeeper mode have to be migrated to KRaft mode" first: to 3.9 (the last bridge release), migrate to KRaft there and finalize, then to 4.4; [[kraft-and-the-controller]] walks through the migration |

The compatibility page adds one detail about the quorum: a KRaft cluster from 3.3.x to 3.8.x moves to 4.x with its **static** voters (`controller.quorum.voters`) and keeps them ([compatibility](https://kafka.apache.org/44/getting-started/compatibility/)). That page's table is 4.0's, and its note that a static quorum cannot become dynamic is 4.0's too: the KRaft page says "Apache Kafka 4.1 added support for upgrading a cluster from a static controller configuration to a dynamic controller configuration", by raising `kraft.version` to 1, as [[kraft-and-the-controller]] showed ([KRaft](https://kafka.apache.org/44/operations/kraft/)).

Kafka does not require you to stop at each release in between: 3.6 can go straight to 4.4. But the notes of **every** release in between apply, so you read all of them.

## Before you start

**Read the notes from your release to 4.4.** Each "Notable changes" list says what was removed or now behaves differently. 4.0's is the long one: ZooKeeper gone, deprecated APIs and tools removed (the `--zookeeper` and `--whitelist` options among them), Log4j replaced by Log4j2 with a new config format. 4.4's includes: a broker that sets a JWKS endpoint for OAUTHBEARER without an expected audience or issuer now fails at startup, and a broker with two consumer group assignors of the same name fails too. Those are the lines that turn an upgrade into an outage.

**Java.** Since 4.0 "brokers, connect and tools now require Java 17", while clients and Streams need Java 11 ([upgrade](https://kafka.apache.org/44/getting-started/upgrade/), [compatibility](https://kafka.apache.org/44/getting-started/compatibility/)). The lab runs Java 25.

**Settings that went away.** Grep every node's config for the settings the release no longer reads. For 4.x the [zk2kraft page](https://kafka.apache.org/44/getting-started/zk2kraft/) lists them, `zookeeper.connect`, `inter.broker.protocol.version` and `leader.imbalance.per.broker.percentage` among them, as [[kraft-and-the-controller]] tabled, and the last lesson of this module scripts the check. A broker does not log a setting it does not know; it just ignores it, which is how a tuning you relied on silently stops applying.

**Clients.** 4.0 removed the oldest protocol versions (KIP-896). The compatibility table for a 4.x broker:

| Client release | Clients | Streams | Connect |
| --- | --- | --- | --- |
| 0.x, 1.x, 2.0 | not compatible | not compatible | not compatible |
| 2.1 to 2.8 | partly: see the 4.0 notes | limited | limited |
| 3.x | fully | fully | fully |

So before a cluster goes to 4.x, every client must be 2.1 or newer, and in the other direction the 4.x Java client needs brokers 2.1 or newer. Non-Java clients need care too: KIP-896 names the librdkafka, KafkaJS, Sarama and kafka-python releases it checked, and those or newer still work. `kafka-cluster.sh api-versions`, from [[installing-kafka]], shows the lowest version of each request a broker still accepts.

**The cluster is healthy.** No under-replicated or offline partitions, the quorum caught up. The next lesson builds that check.

**Write down the levels.** Save `kafka-features.sh describe`: it is what you finalize from, and what a rollback must match.

## The procedure

The guide's steps for a 4.x upgrade, the same in every 4.x section:

1. **Roll the nodes onto the new software, one at a time.** The guide: "Upgrade the brokers one at a time: shut down the broker, update the code, and restart it." For each node: stop it cleanly, put the new release in place, start it, and wait until the cluster is healthy again before the next. Configuration and data stay as they are. With dedicated controllers, roll them the same way, one at a time; the guide does not mention controllers or fix an order between them and the brokers, and nothing new is used until step 3 anyway.
2. **Verify.** Run the cluster on the new software with the old levels for as long as you need: "Once the cluster's behavior and performance have been verified" is the guide's condition for the next step. During this time every node supports the new levels and none are finalized.
3. **Finalize.**

```sh
bin/kafka-features.sh --bootstrap-server localhost:9092 upgrade --release-version 4.4
```

That raises `metadata.version` and every feature to 4.4's levels in one request, the command the last lesson ran. Only now does the cluster write what 4.4 added.

On a real machine step 1 is usually a new tarball unpacked next to the old one and a symlink switched: the lab's `/opt/kafka` is itself a symlink to `/opt/kafka_2.13-4.4.0`. Package managers and operators such as Strimzi do the same thing their own way.

### Rolling back

Before step 3 you can go back the way you came: roll the nodes onto the old software again. It works because the cluster never wrote anything the old software cannot read. After step 3, it depends on the steps you finalized past. 4.0 to 4.4 crosses 4.3-IV0, 4.4-IV1 and 4.4-IV2, which all changed the metadata records, and the last lesson saw the controller refuse a downgrade across them. That is what the guide means for 4.3 and 4.0: "cluster metadata downgrade is not supported in this version since it has metadata changes". From then on, going back means a new cluster. So step 2 is your rollback window, and its length is your choice.

## KIP-1170: never older than the formatter

4.4 changed what `kafka-storage.sh format` writes. The starting feature levels used to go in a file of their own, `bootstrap.checkpoint`; since KIP-1170 they go in the metadata log's zero checkpoint, `00000000000000000000-0000000000.checkpoint`, with the voter set ([KIP-1170](https://cwiki.apache.org/confluence/display/KAFKA/KIP-1170%3A+Unify+cluster+metadata+bootstrapping)). Older releases expect them in `bootstrap.checkpoint`, so the 4.4 notes say "Storage directories formatted by the `kafka-storage` tool are no longer forward-compatible" and set a rule:

> A Kafka broker must be the same version as, or newer than, the `kafka-storage` tool that formatted its directory, regardless of the `--release-version` chosen at format time.

During an upgrade that matters in two places:

- **Nodes you format mid-upgrade**, a replacement for a failed disk or a new broker, must be formatted with the tool of the release they will **run**, and if you might roll back, with the tool of the *old* release. `--release-version 4.0` on a 4.4 tool is not enough any more.
- **Rolling back.** A node that was only restarted on 4.4 keeps the directory an older tool formatted, and can go back. A node formatted by 4.4's tool cannot run an older release at all.

The existing nodes of an upgraded cluster were formatted by their old tool, so the rule never blocks the upgrade itself.

## The end of an upgrade, simulated

Only 4.4 is installed, so step 1 cannot run here. But its result can: a 4.4 node with 4.0's metadata is exactly what a 4.0 cluster looks like after its last node was rolled. Build one with the scratch node from the last lesson, formatted at 4.0:

```sh runnable
mkdir -p ~/lab/old/logs
cat > ~/lab/old/server.properties <<'EOF'
process.roles=broker,controller
node.id=8
listeners=PLAINTEXT://localhost:9492,CONTROLLER://localhost:9493
advertised.listeners=PLAINTEXT://localhost:9492,CONTROLLER://localhost:9493
listener.security.protocol.map=PLAINTEXT:PLAINTEXT,CONTROLLER:PLAINTEXT
controller.listener.names=CONTROLLER
inter.broker.listener.name=PLAINTEXT
controller.quorum.bootstrap.servers=localhost:9493
log.dirs=/var/lib/klab/old/data
offsets.topic.replication.factor=1
transaction.state.log.replication.factor=1
transaction.state.log.min.isr=1
share.coordinator.state.topic.replication.factor=1
share.coordinator.state.topic.min.isr=1
EOF
```

```console runnable
$ kafka-storage.sh format --standalone --release-version 4.0 -t $(kafka-storage.sh random-uuid) -c ~/lab/old/server.properties | tail -1
Formatting dynamic metadata voter directory /var/lib/klab/old/data with metadata.version 4.0-IV3.

$ KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" LOG_DIR=$HOME/lab/old/logs kafka-server-start.sh -daemon ~/lab/old/server.properties

$ i=0; until grep -q 'Kafka Server started' ~/lab/old/logs/server.log 2>/dev/null || [ $i -ge 90 ]; do i=$((i + 1)); sleep 1; done; grep -c 'Kafka Server started' ~/lab/old/logs/server.log
1
```

This lab starts empty, so the data the "old cluster" would have is written now:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9492 --create --topic orders --partitions 1 --replication-factor 1
Created topic orders.

$ printf 'o1\no2\no3\n' | kcat -P -b localhost:9492 -t orders

$ kafka-console-consumer.sh --bootstrap-server localhost:9492 --topic orders --group billing --from-beginning --max-messages 3 --timeout-ms 15000 2>/dev/null
o1
o2
o3
```

`--max-messages 3` stops the consumer after three records and `--timeout-ms` is the hard stop if they never come; the group `billing` now has committed offsets, as a real application would.

### Verify

What step 2 looks at, on this one node:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9492 describe | awk '{print $2, $8}'
eligible.leader.replicas.version 0
group.version 1
kraft.version 1
metadata.version 4.0-IV3
share.version 0
streams.version 0
transaction.version 2

$ kafka-cluster.sh list-endpoints --bootstrap-server localhost:9492
ID         HOST      PORT       RACK       STATE      ENDPOINT_TYPE  
8          localhost 9492       null       unfenced   broker         
```

`awk '{print $2, $8}'` keeps the feature's name and its `FinalizedVersionLevel`, the second and eighth words of each line. The cluster is at 4.0's levels on 4.4 software: the gap between these and `SupportedMaxVersion` is what step 3 turns on. `list-endpoints` shows broker 8 registered and `unfenced`, with no rack set (`null`): on a real cluster, the list must show every broker, each one serving. (On a real cluster you also run `describe --node-id N` against each node and check its `SupportedMaxVersion` is 4.4-IV2: a node still on old software shows a lower one, and the dry run would fail on it.)

### Finalize

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9492 upgrade --release-version 4.4 --dry-run
eligible.leader.replicas.version can be upgraded to 1.
group.version can be upgraded to 1.
kraft.version can be upgraded to 1.
metadata.version can be upgraded to 33.
share.version can be upgraded to 2.
streams.version can be upgraded to 1.
transaction.version can be upgraded to 2.

$ kafka-features.sh --bootstrap-server localhost:9492 upgrade --release-version 4.4
eligible.leader.replicas.version was upgraded to 1.
group.version was upgraded to 1.
kraft.version was upgraded to 1.
metadata.version was upgraded to 33.
share.version was upgraded to 2.
streams.version was upgraded to 1.
transaction.version was upgraded to 2.
```

The dry run is the real check: the controller checks each level against the supported ranges every registered broker and controller sent it, and a node still on 4.0 software would fail it with "Broker N only supports versions ...". Then the change itself. Look for it in the node's main log, and then in the controller's logs:

```console runnable
$ grep -o 'Upgrading metadata.version from .*' ~/lab/old/logs/server.log

$ grep -h -o 'Upgrading metadata.version from .*' ~/lab/old/logs/controller.log*
Upgrading metadata.version from 4.0-IV3 to 4.4-IV2. (org.apache.kafka.controller.FeatureControlManager)
Upgrading metadata.version from 4.0-IV3 to 4.4-IV2. (org.apache.kafka.controller.FeatureControlManager)
```

Nothing in `server.log`. The controller's code logs through `org.apache.kafka.controller`, which Kafka's `log4j2.yaml` sends to `controller.log` and keeps out of `server.log`. `controller.log*` takes the current file and any it has rolled into, and `-h` leaves the file names off the lines. There `FeatureControlManager` logs `Upgrading metadata.version from 4.0-IV3 to 4.4-IV2.` at WARN, twice: once for the dry run and once for the change, since both run the same check. So the log alone does not prove the upgrade happened; `describe` does. The data is untouched, and the group's offsets with it:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9492 describe | awk '$2 == "metadata.version" {print $8}'
4.4-IV2

$ kafka-consumer-groups.sh --bootstrap-server localhost:9492 --describe --group billing 2>/dev/null | awk '$2 == "orders" {print $2, $3, $4, $5}'
orders 0 3 3
```

`describe --group` prints `GROUP TOPIC PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG ...`, and the awk keeps the topic, partition and the two offsets. The group still has its committed offset 3 of 3. Finalizing changed the format of what the metadata log *will* contain, not what the topics hold. And there is no way back now:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9492 downgrade --release-version 4.0 --dry-run 2>&1 | grep -m1 metadata.version
Can not downgrade eligible.leader.replicas.version to 0. The update failed for all features since the following feature had an error: Unsupported metadata.version downgrade from 33 to 25. Refusing to perform the requested downgrade because it might delete metadata information.
```

The controller answers the whole request with its first error, and the tool prints it against every feature, so the first line that mentions `metadata.version` is the one for `eligible.leader.replicas.version`. The cause is in the message: 33 to 25 crosses steps that changed the records.

Stop the node:

```console runnable
$ kafka-server-stop.sh --node-id=8

$ i=0; while pgrep -f 'lab/[o]ld/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i + 1)); sleep 1; done; pgrep -fc 'lab/[o]ld/server.properties'
0
```

```mistakes
- **Finalizing in the same change window as the roll.** The time between them is your only rollback window; keep it until you trust the new release.
- **Raising features during the roll.** A node still on the old software does not support the new level; the dry run says so, but only if you run it.
- **Skipping releases' notes because you skip the releases.** 3.6 to 4.4 carries every change of 3.7 to 4.4.
- **Formatting a replacement node with the new tool while you might roll back.** Since 4.4 a broker must not be older than its formatter, whatever `--release-version` you pass.
- **Upgrading a ZooKeeper cluster straight to 4.x.** Migrate on 3.9 first.
- **Forgetting the clients.** A 4.x broker refuses clients older than 2.1.
- **Trusting the broker to flag old settings.** It ignores a key it does not know without a word; audit the config yourself.
```

## Practice

```quiz
id: up-path
question: A KRaft cluster runs 3.2. What is its path to 4.4?
options:
  - Straight to 4.4
  - text: Upgrade to 3.9.x first, then to 4.4
    correct: true
  - Migrate to ZooKeeper, then to 4.4
  - Format a new 4.4 cluster with --release-version 3.2
explain: "4.4 needs software and metadata.version at 3.3.x or later."
```

```quiz
id: up-window
question: When can a rolling upgrade be rolled back by putting the old software back?
options:
  - Any time
  - text: Until the metadata version is finalized past a step that changed the records
    correct: true
  - Only during the roll of the first node
  - Never
explain: Before finalizing, the cluster wrote nothing the old software cannot read.
```

```quiz
id: up-1170
question: During a 4.3-to-4.4 upgrade a disk fails and a node needs reformatting. You may roll back to 4.3. Which tool formats it?
options:
  - 4.4's, with --release-version 4.3
  - text: 4.3's kafka-storage.sh
    correct: true
  - Either, the data is the same
  - None; the node formats itself at start
explain: Since KIP-1170 a broker must be the same version as, or newer than, the tool that formatted its directory.
```

```quiz
id: up-clients
question: Which clients can still talk to a Kafka 4.x broker?
options:
  - All of them; old protocol versions stay
  - text: Clients from 2.1 on; 0.x, 1.x and 2.0 clients are not compatible
    correct: true
  - Only 4.x clients
  - Only Java clients
explain: KIP-896 removed the oldest protocol versions in 4.0.
```

```quiz
id: up-finalize
question: What is the last step of the 4.4 procedure?
options:
  - "`kafka-storage.sh format --release-version 4.4` on every node"
  - text: "`kafka-features.sh upgrade --release-version 4.4`, after verifying the cluster on the new software"
    correct: true
  - Setting inter.broker.protocol.version=4.4 and rolling again
  - Nothing; nodes finalize on their own
explain: inter.broker.protocol.version is gone; metadata.version changes online.
```

```task
id: up-simulate
title: Finalize an upgrade from 4.0
goal: |
  The scratch node `old` (broker `localhost:9492`, node id 8) runs 4.4 with release 4.0's levels, as a 4.0 cluster does after its software was rolled; it has a topic `orders` with three records. Check its levels, validate finalizing to 4.4 with a dry run, finalize it, and confirm with `describe`. Then stop the node with `kafka-server-stop.sh --node-id=8` and wait until it is gone. The checks read its metadata from disk.
setup: |
  @include shared/old.sh
  old_reset
  old_config
  old_format 4.0
  old_start
  kafka-topics.sh --bootstrap-server localhost:9492 --create --if-not-exists --topic orders --partitions 1 --replication-factor 1 >/dev/null 2>&1
  printf 'o1\no2\no3\n' | kcat -P -b localhost:9492 -t orders
folder: /home/learner/lab/old
hints:
  - "`kafka-features.sh --bootstrap-server localhost:9492 upgrade --release-version 4.4 --dry-run`, then the same without `--dry-run`."
  - "Stop: `kafka-server-stop.sh --node-id=8`, then `i=0; while pgrep -f 'lab/[o]ld/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i + 1)); sleep 1; done`"
checks:
  - name: the node is stopped
    run: pgrep -f 'lab/[o]ld/server.properties' >/dev/null && echo running || echo stopped
    expect: stopped
    within: 60
  - name: the node was formatted at 4.0 and finalized at 4.4-IV2 (level 33)
    run: |
      cat /home/learner/lab/old/logs/controller.log* 2>/dev/null | grep -q 'Upgrading metadata.version from 4.0-IV3 to 4.4-IV2' || { echo "the controller never logged the upgrade"; exit 0; }
      @include shared/old.sh
      old_level metadata.version
    expect: "33"
  - name: share groups came on with it (share.version 2)
    run: |
      @include shared/old.sh
      old_level share.version
    expect: "2"
  - name: the orders topic is still there
    run: ls /var/lib/klab/old/data | grep -x 'orders-0'
    expect: orders-0
solution: |
  kafka-features.sh --bootstrap-server localhost:9492 describe
  kafka-features.sh --bootstrap-server localhost:9492 upgrade --release-version 4.4 --dry-run
  kafka-features.sh --bootstrap-server localhost:9492 upgrade --release-version 4.4
  kafka-features.sh --bootstrap-server localhost:9492 describe | grep metadata.version
  kafka-server-stop.sh --node-id=8
  i=0; while pgrep -f 'lab/[o]ld/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i + 1)); sleep 1; done
```
