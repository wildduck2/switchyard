---
id: kafka-features-in-depth
title: kafka-features.sh in depth
summary: "Format a scratch node at release 3.9, so it starts with most features off, and work through every kafka-features.sh subcommand on it: describe through the broker and the controller, upgrade one feature or a whole release with --dry-run first, watch a dependency refuse an upgrade, see the KIP-848 consumer refused and then accepted, and find out which downgrades the controller allows, which it refuses, and why --unsafe does not help."
minutes: 45
objectives:
  - Format a node at an older release with `kafka-storage.sh format --release-version` and read what it seeded
  - Use `describe`, `upgrade`, `downgrade`, `disable`, `version-mapping` and `feature-dependencies`, with `--bootstrap-server` or `--bootstrap-controller`
  - Validate every change with `--dry-run` first, and read the tool's success and failure lines
  - Raise one feature with `--feature`, several at once, or a whole release with `--release-version`, and know `--metadata` is deprecated
  - See a feature gate in action with a `group.protocol=consumer` consumer before and after `group.version=1`
  - Say which downgrades the controller accepts (features other than metadata.version, metadata versions with no metadata change in between) and which it refuses, `--unsafe` included
sources:
  - title: "FeatureCommand.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/FeatureCommand.java
  - title: "FeatureControlManager.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/metadata/src/main/java/org/apache/kafka/controller/FeatureControlManager.java
  - title: "StorageTool.scala in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/core/src/main/scala/kafka/tools/StorageTool.scala
  - title: "Formatter.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/metadata/src/main/java/org/apache/kafka/metadata/storage/Formatter.java
  - title: "KIP-778: KRaft to KRaft upgrades"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-778%3A+KRaft+to+KRaft+Upgrades
  - title: "Upgrading to 4.4.0"
    url: https://kafka.apache.org/44/getting-started/upgrade/
---

## A node that starts old

The lab's node was formatted by 4.4, so every feature is already at the top. To try upgrades you need a cluster below the top. Only 4.4 is installed, but `kafka-storage.sh format` can start a new cluster at an **older release's levels**, so that the nodes of that release could run it. A 4.4 node formatted at release 3.9 runs 4.4 software with 3.9's metadata: exactly the state of a 3.9 cluster whose nodes have just been rolled to 4.4.

The scratch node of this module is called `old`: node id 8, broker port 9492, controller port 9493, so it runs beside the lab's node without touching it. Its config and logs go in `~/lab/old`, its data in `/var/lib/klab/old/data`:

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

Every line is the combined-node config of [[installing-kafka]], with id 8 and the module's ports. Now format it at 3.9:

```console runnable
$ kafka-storage.sh format --standalone --release-version 3.9 -t $(kafka-storage.sh random-uuid) -c ~/lab/old/server.properties
Bootstrap metadata: BootstrapMetadata(records=[ApiMessageAndVersion(FeatureLevelRecord(name='metadata.version', featureLevel=21) at version 0)], metadataVersionLevel=21, source=format command)
Formatting dynamic metadata voter directory /var/lib/klab/old/data with metadata.version 3.9-IV0.
```

- **`--release-version 3.9`** (`-r`): start at release 3.9's levels, from the same table `version-mapping --release-version 3.9` prints. Formatting at 4.4 seeded six `FeatureLevelRecord`s; at 3.9 only `metadata.version` is above 0, at level 21, so it is the only one written. The features at 0 need no record: no record means off.
- `kraft.version` is not in the list either, but this node will have it at 1. The formatter sets it from the quorum, not from the release: 1 when `controller.quorum.voters` is unset and the quorum is dynamic, as `--standalone` makes it here, written with the voter set.
- **`with metadata.version 3.9-IV0`**: the level the cluster starts at.

`--feature NAME=LEVEL` (`-f`), repeatable, sets single features instead, and the others default to the release's levels. Both at once for `metadata.version` is refused, because it would be ambiguous:

```console runnable
$ kafka-storage.sh format --standalone --release-version 3.9 --feature metadata.version=21 -t $(kafka-storage.sh random-uuid) -c ~/lab/old/server.properties --ignore-formatted
Use --release-version instead of --feature metadata.version=X to avoid ambiguity.
```

The tool checks the flags before it looks at the directory, so the refusal comes first. `--ignore-formatted` is there only so that, had the flags been accepted, the directory formatted a moment ago would have been left as it is instead of failing the command.

Start the node with a 192 MB heap and wait, for at most 90 seconds, for its start line:

```console runnable
$ KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" LOG_DIR=$HOME/lab/old/logs kafka-server-start.sh -daemon ~/lab/old/server.properties

$ i=0; until grep -q 'Kafka Server started' ~/lab/old/logs/server.log 2>/dev/null || [ $i -ge 90 ]; do i=$((i + 1)); sleep 1; done; grep -c 'Kafka Server started' ~/lab/old/logs/server.log
1
```

`LOG_DIR` puts the node's logs in `~/lab/old/logs`. The loop checks once a second and gives up after 90 tries, so it never waits for ever.

## describe

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9492 describe
Feature: eligible.leader.replicas.version          SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 0                Epoch: 11
Feature: group.version                             SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 0                Epoch: 11
Feature: kraft.version                             SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 11
Feature: metadata.version                          SupportedMinVersion: 3.3-IV3          SupportedMaxVersion: 4.4-IV2          FinalizedVersionLevel: 3.9-IV0          Epoch: 11
Feature: share.version                             SupportedMinVersion: 0                SupportedMaxVersion: 2                FinalizedVersionLevel: 0                Epoch: 11
Feature: streams.version                           SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 0                Epoch: 11
Feature: transaction.version                       SupportedMinVersion: 0                SupportedMaxVersion: 2                FinalizedVersionLevel: 0                Epoch: 11
```

The supported ranges are those of the lab's node, since it is the same software. The finalized levels are 3.9's: `metadata.version` at `3.9-IV0`, `kraft.version` 1, everything else 0. A feature with no record is shown at 0. The `describe` subcommand takes one option, `--node-id N`, and the global options come **before** the subcommand: `--bootstrap-server` or `--bootstrap-controller` (one of them, never both: they are mutually exclusive) and `--command-config FILE` with client settings such as TLS. Through the controller:

```console runnable
$ kafka-features.sh --bootstrap-controller localhost:9493 describe | grep -E 'metadata|group'
Feature: group.version                             SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 0                Epoch: 5
Feature: metadata.version                          SupportedMinVersion: 3.3-IV3          SupportedMaxVersion: 4.4-IV2          FinalizedVersionLevel: 3.9-IV0          Epoch: 5
```

The levels match; the `Epoch` is lower, since a controller reports where the features last changed and a broker how far it has read, as the last lesson found. Either door works for every subcommand that talks to the cluster. `--bootstrap-controller` is the one to use when the brokers are down or not yet registered, since feature changes are made by the controller anyway (a broker forwards them).

## A gate, shut

`group.version` 0 means the consumer group protocol of KIP-848 is off. Make a topic with three records and read it with a consumer that asks for that protocol:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9492 --create --topic gate --partitions 1 --replication-factor 1
Created topic gate.

$ printf 'a\nb\nc\n' | kcat -P -b localhost:9492 -t gate

$ kafka-console-consumer.sh --bootstrap-server localhost:9492 --topic gate --group g848 --from-beginning --command-property group.protocol=consumer --timeout-ms 15000 2>&1 | grep -m1 -o 'UnsupportedVersionException.*'
UnsupportedVersionException: The cluster does not support the new CONSUMER group protocol. Set group.protocol=classic on the consumer configs to revert to the CLASSIC protocol until the cluster is upgraded.
```

`--command-property group.protocol=consumer` sets one consumer config, here the new protocol. The broker runs 4.4 software, which has the protocol, but the cluster's finalized `group.version` is 0, so the broker refuses the new `ConsumerGroupHeartbeat` request and the consumer stops with `UnsupportedVersionException`. The message is the client's own and names the way out: `group.protocol=classic` until the cluster is upgraded, which here means until `group.version` is raised. `2>&1 | grep -m1 -o` keeps only that line of everything the consumer prints. `--timeout-ms` would have stopped it anyway. The classic protocol, the console consumer's default, works fine on this node: the gate holds back only what is new.

## upgrade

The `upgrade` subcommand takes:

| Option | What it does |
| --- | --- |
| `--feature NAME=LEVEL` | raise one feature; repeat it for several in one request |
| `--release-version R` | raise `metadata.version` and every feature to release R's levels |
| `--metadata V` | deprecated: raise `metadata.version` alone, by name |
| `--dry-run` | ask the controller to validate the change without making it |

`--release-version` cannot be combined with the other two. Validate first:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9492 upgrade --feature group.version=1 --dry-run
group.version can be upgraded to 1.
```

`--dry-run` sends the same request with "validate only" set: the controller runs every check, including that each registered node supports level 1, and writes nothing. The tool prints `NAME can be upgraded to LEVEL.` for each feature, or `Can not upgrade NAME to LEVEL.` and the controller's reason (without `--dry-run` the same lines read `was upgraded to` and `Could not upgrade`). Now a feature with a dependency:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9492 upgrade --feature eligible.leader.replicas.version=1 --dry-run; echo "exit $?"
Can not upgrade eligible.leader.replicas.version to 1. The update failed for all features since the following feature had an error: Invalid update version 1 for feature eligible.leader.replicas.version. eligible.leader.replicas.version could not be set to 1 because it depends on metadata.version level 23
1 out of 1 operation(s) failed.
exit 1

$ kafka-features.sh --bootstrap-server localhost:9492 upgrade --feature metadata.version=23 --feature eligible.leader.replicas.version=1 --dry-run
eligible.leader.replicas.version can be upgraded to 1.
metadata.version can be upgraded to 23.
```

- **`The update failed for all features since the following feature had an error:`**: the controller checks the whole request and answers with the first error it found, which the tool prints against every feature in the request.
- **`Invalid update version 1 for feature ...`**: the controller's error, `INVALID_UPDATE_VERSION`, with the reason the last lesson's `feature-dependencies` predicted: ELR needs `metadata.version` 23 and the cluster is at 21.
- **`1 out of 1 operation(s) failed.`**: the tool's summary, on stderr, and it exits 1, so a script can test it.
- **Both in one request** passes: the controller checks dependencies against the levels the request *would* leave, not the current ones. The lines come sorted by feature name.

The old form of naming the metadata version still works, with a warning:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9492 upgrade --metadata 4.0 --dry-run
 `metadata` flag is deprecated and may be removed in a future release.
metadata.version can be upgraded to 25.

$ kafka-features.sh --bootstrap-server localhost:9492 upgrade --release-version 4.4 --feature share.version=1
Can not specify `release-version` with other feature flags.
```

`--metadata 4.0` is the same as `--feature metadata.version=25`; use `--release-version` or `--feature` in scripts. Mixing `--release-version` with `--feature` is refused by the tool before it sends anything.

Now raise the node to release 4.2's levels, the dry run first:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9492 upgrade --release-version 4.2 --dry-run
eligible.leader.replicas.version can be upgraded to 1.
group.version can be upgraded to 1.
kraft.version can be upgraded to 1.
metadata.version can be upgraded to 29.
share.version can be upgraded to 1.
streams.version can be upgraded to 1.
transaction.version can be upgraded to 2.

$ kafka-features.sh --bootstrap-server localhost:9492 upgrade --release-version 4.2
eligible.leader.replicas.version was upgraded to 1.
group.version was upgraded to 1.
kraft.version was upgraded to 1.
metadata.version was upgraded to 29.
share.version was upgraded to 1.
streams.version was upgraded to 1.
transaction.version was upgraded to 2.
```

`--release-version 4.2` is the `version-mapping` table for 4.2 sent as one request: `metadata.version` to 29 and each feature to its 4.2 level. A feature whose 4.2 level is 0 would be left out of an upgrade. One already at its level is still listed: `kraft.version` "was upgraded to 1", which it already was, and nothing about the quorum changed. The request is all or nothing: if one feature fails, the controller writes none of them. `was upgraded to` means the records are in the metadata log.

The gate is open now:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9492 --topic gate --group g848 --from-beginning --command-property group.protocol=consumer --timeout-ms 10000 2>/dev/null
a
b
c

$ kafka-features.sh --bootstrap-server localhost:9492 describe | grep -E 'metadata|share'
Feature: metadata.version                          SupportedMinVersion: 3.3-IV3          SupportedMaxVersion: 4.4-IV2          FinalizedVersionLevel: 4.2-IV1          Epoch: 127
Feature: share.version                             SupportedMinVersion: 0                SupportedMaxVersion: 2                FinalizedVersionLevel: 1                Epoch: 127
```

The same consumer reads the three records: nothing was restarted, the controller wrote `FeatureLevelRecord`s, every node read them from the metadata log, and the broker began accepting the new protocol. `2>/dev/null` hides the consumer's closing lines (the timeout error and the count), which go to stderr.

## downgrade

`downgrade` takes `--feature`, `--release-version`, `--metadata` (deprecated) and `--dry-run` like `upgrade`, plus **`--unsafe`**: "Perform this downgrade even if it may irreversibly destroy metadata." What the controller does with a downgrade, from `FeatureControlManager` in 4.4:

- **A feature other than `metadata.version`** (and `kraft.version`): it checks the dependencies and writes the lower level. Behaviour that level turned on stops being offered.
- **`metadata.version`**: it walks the steps between the two levels. If none of them changed the metadata records (the "Changed metadata" column of the last lesson's table), the downgrade is **safe** and allowed. If any did, it is refused, because the newer records could not be written in the older format without losing information. With `--unsafe` it is refused too: "Unsafe metadata downgrade is not supported in this version." KIP-778 designed lossy downgrades, but they were never built.
- **`kraft.version`**: never lowered. "Can't downgrade the version of this feature."

From 4.2-IV1 (29) back to 4.0 (25), every step in between has "no" in that column:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9492 downgrade --release-version 4.0 --dry-run
eligible.leader.replicas.version can be downgraded to 0.
group.version can be downgraded to 1.
kraft.version can be downgraded to 1.
metadata.version can be downgraded to 25.
share.version can be downgraded to 0.
streams.version can be downgraded to 0.
transaction.version can be downgraded to 2.
```

That is what the 4.2 upgrade notes mean by "cluster metadata downgrade is supported in this version since it has no metadata changes". Unlike `upgrade`, a downgrade by release also sends the features whose target level is 0, and lists the ones that stay where they are (`group.version`, `kraft.version`, `transaction.version`) as "can be downgraded" to the level they already have. Do not run it: go up to 4.4 instead, past steps that did change the records, and try to come back:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9492 upgrade --release-version 4.4 | grep metadata
metadata.version was upgraded to 33.

$ kafka-features.sh --bootstrap-server localhost:9492 downgrade --feature metadata.version=29 --dry-run; echo "exit $?"
Can not downgrade metadata.version to 29. The update failed for all features since the following feature had an error: Unsupported metadata.version downgrade from 33 to 29. Refusing to perform the requested downgrade because it might delete metadata information.
1 out of 1 operation(s) failed.
exit 1

$ kafka-features.sh --bootstrap-server localhost:9492 downgrade --feature metadata.version=29 --unsafe --dry-run
Can not downgrade metadata.version to 29. The update failed for all features since the following feature had an error: Unsupported metadata.version downgrade from 33 to 29. Unsafe metadata downgrade is not supported in this version.
1 out of 1 operation(s) failed.
```

Steps 30 (cordoned log directories), 32 (CIDR ACLs) and 33 (controller unregistration) changed the metadata records, so 33 to 29 could lose what they added: refused, with or without `--unsafe`. This is why the upgrade notes for 4.0 and 4.3 say "cluster metadata downgrade is not supported in this version since it has metadata changes": once you finalize past a step that changed the records, the only way back is a cluster rebuilt from scratch. Even 33 to 31, inside 4.4, is refused, since 32 and 33 both changed records.

A plain `upgrade` that would lower a level is refused too ("Can't downgrade the version of this feature without setting the upgrade type to either safe or unsafe downgrade."), and a `downgrade` that would raise one ("Can't downgrade to a newer version."): the subcommand states your intent, and the controller holds you to it.

## disable

`disable --feature NAME` sets a feature to 0, the same as `downgrade --feature NAME=0`. It takes `--unsafe` and `--dry-run`, and `--feature` repeats:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9492 disable --feature share.version --dry-run
share.version can be disabled.

$ kafka-features.sh --bootstrap-server localhost:9492 disable --feature kraft.version --dry-run
Can not disable kraft.version. The update failed for all features since the following feature had an error: Invalid update version 0 for feature kraft.version. Can't downgrade the version of this feature.
1 out of 1 operation(s) failed.

$ kafka-features.sh --bootstrap-server localhost:9492 disable --feature metadata.version --dry-run
Can not disable metadata.version. The update failed for all features since the following feature had an error: Invalid update version 0 for feature metadata.version. Local controller 8 only supports versions 7-33
1 out of 1 operation(s) failed.
```

Turning off share groups is allowed: share consumers are then refused, as the KIP-848 consumer was at the start. `kraft.version` cannot go back to a static quorum. And `metadata.version` has no level 0 at all: `Local controller 8 only supports versions 7-33` is the first check the controller runs on any level, against its own supported range, here 7 (`3.3-IV3`) to 33 (`4.4-IV2`). A level some other node cannot handle fails the same way with `Broker N only supports versions ...`.

## Stop the node

```console runnable
$ kafka-server-stop.sh --node-id=8

$ i=0; while pgrep -f 'lab/[o]ld/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i + 1)); sleep 1; done; pgrep -fc 'lab/[o]ld/server.properties'
0
```

`kafka-server-stop.sh --node-id=8` stops only the node whose config says `node.id=8`, not the lab's node. The loop waits, for up to a minute, until no process has the config on its command line; the `[o]` keeps `pgrep` from matching its own command line, and `-c` counts. Its data stays in `/var/lib/klab/old` until the next lesson starts from a clean lab.

```mistakes
- **Skipping `--dry-run`.** It costs nothing and runs every check the real change runs.
- **Finalizing a metadata version you might need to leave.** Past a step that changed the records, there is no way back; `--unsafe` does not help in 4.4.
- **Expecting `--release-version` and `--feature` together.** The tool refuses; send two requests, or list every feature with `--feature`.
- **Raising ELR before metadata.version 23.** Raise both in one request, or the metadata version first.
- **Putting `--bootstrap-server` after the subcommand.** It is a global option: `kafka-features.sh --bootstrap-server ... upgrade ...`.
- **Using `--metadata` in new scripts.** It is deprecated; use `--release-version` or `--feature metadata.version=N`.
```

## Practice

```quiz
id: fd-dry
question: What does `--dry-run` do on `upgrade`, `downgrade` and `disable`?
options:
  - Prints the request without sending it
  - text: Sends the request with validate-only set, so the controller runs every check and writes nothing
    correct: true
  - Applies the change and rolls it back
  - Changes only the node it is sent to
explain: The output says "can be upgraded" instead of "was upgraded".
```

```quiz
id: fd-atomic
question: An `upgrade --release-version 4.2` request has one feature the controller refuses. What happens to the others?
options:
  - They are applied
  - text: None is applied; the request is all or nothing
    correct: true
  - They are applied at the next restart
  - Only metadata.version is applied
explain: The controller returns the first error and writes no records.
```

```quiz
id: fd-safe
question: "When does the controller accept `downgrade --feature metadata.version=N`?"
options:
  - Always, with --unsafe
  - text: When no metadata version step between N and the current level changed the metadata records
    correct: true
  - Only within one release
  - Never
explain: 4.2-IV1 to 4.0-IV3 is accepted; 4.4-IV2 to 4.2-IV1 is refused, and --unsafe is not supported in 4.4.
```

```quiz
id: fd-kraft
question: Which feature can never be lowered?
options:
  - share.version
  - group.version
  - text: kraft.version
    correct: true
  - transaction.version
explain: "The controller answers \"Can't downgrade the version of this feature.\""
```

```quiz
id: fd-gate
question: A 4.4 cluster has `group.version` finalized at 0. What happens to a consumer with `group.protocol=consumer`?
options:
  - It falls back to the classic protocol on its own
  - text: It is refused with UnsupportedVersionException, while classic consumers keep working
    correct: true
  - The cluster raises group.version for it
  - It works, because the brokers run 4.4
explain: The finalized level, not the software, decides.
```

```command
id: fd-cmd-dry
question: Validate, without applying it, raising the cluster at localhost:9492 to release 4.4's levels.
accept:
  - kafka-features.sh --bootstrap-server localhost:9492 upgrade --release-version 4.4 --dry-run
  - kafka-features.sh --bootstrap-server localhost:9492 upgrade --dry-run --release-version 4.4
pattern: '^kafka-features\.sh --bootstrap-server localhost:9492 upgrade( --release-version 4\.4 --dry-run| --dry-run --release-version 4\.4)$'
placeholder: kafka-features.sh …
```

```task
id: fd-to-42
title: Bring a 3.9 node to 4.2, without Streams groups
goal: |
  The scratch node `old` (config `~/lab/old/server.properties`, broker `localhost:9492`, node id 8) runs, formatted at release 3.9. Raise it to release 4.2's levels, then turn the Streams rebalance protocol (`streams.version`) off, since nobody runs Streams on it yet. Then stop the node with `kafka-server-stop.sh --node-id=8` and wait until it is gone. The checks read its metadata from disk.
setup: |
  @include shared/old.sh
  old_reset
  old_config
  old_format 3.9
  old_start
folder: /home/learner/lab/old
hints:
  - "`kafka-features.sh --bootstrap-server localhost:9492 upgrade --release-version 4.2`, with `--dry-run` first if you like."
  - "`kafka-features.sh --bootstrap-server localhost:9492 disable --feature streams.version`"
  - "Stop: `kafka-server-stop.sh --node-id=8`, then `i=0; while pgrep -f 'lab/[o]ld/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i + 1)); sleep 1; done`"
checks:
  - name: the node is stopped
    run: pgrep -f 'lab/[o]ld/server.properties' >/dev/null && echo running || echo stopped
    expect: stopped
    within: 60
  - name: metadata.version is at 29 (4.2-IV1)
    run: |
      @include shared/old.sh
      old_level metadata.version
    expect: "29"
  - name: share groups are on at level 1
    run: |
      @include shared/old.sh
      old_level share.version
    expect: "1"
  - name: streams.version was turned off after the upgrade
    run: |
      @include shared/old.sh
      m=$OD/data/__cluster_metadata-0
      for f in $(ls $m/*.log 2>/dev/null); do kafka-dump-log.sh --cluster-metadata-decoder --files "$f" 2>/dev/null; done | grep -o '"name":"streams.version","featureLevel":[0-9]*' | sed 's/.*://' | tr '\n' ' '
    match: '([01] )*1( 0)+'
solution: |
  kafka-features.sh --bootstrap-server localhost:9492 upgrade --release-version 4.2 --dry-run
  kafka-features.sh --bootstrap-server localhost:9492 upgrade --release-version 4.2
  kafka-features.sh --bootstrap-server localhost:9492 disable --feature streams.version
  kafka-server-stop.sh --node-id=8
  i=0; while pgrep -f 'lab/[o]ld/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i + 1)); sleep 1; done
```
