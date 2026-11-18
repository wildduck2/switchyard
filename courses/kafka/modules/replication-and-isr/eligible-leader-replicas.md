---
id: eligible-leader-replicas
title: Eligible leader replicas
summary: "KIP-966's eligible leader replicas let the ISR shrink below min.insync.replicas without losing the replicas that still hold every committed record: they move to the ELR and stay electable. Read the feature with kafka-features.sh, watch a replica enter the ELR when a node stops, read the clean-shutdown marker that keeps a crashed replica out, see a min.insync.replicas change clear the ELR, and turn the feature off and on to see that the high watermark rule stays either way."
minutes: 40
objectives:
  - Explain the "last replica standing" failures that eligible leader replicas fix
  - State the ELR rules, the election order with ELR, and what `LastKnownElr` holds
  - Read `eligible.leader.replicas.version` with `kafka-features.sh describe`, and say where ELR stands in 4.4
  - Watch a replica enter `Elr` on the three-node cluster, and read the clean-shutdown file that tells the controller how a broker stopped
  - Show that changing a topic's `min.insync.replicas` clears its ELR, and that turning the feature off leaves the high watermark rule in place
sources:
  - title: "Eligible leader replicas"
    url: https://kafka.apache.org/44/operations/eligible-leader-replicas/
  - title: "KIP-966: Eligible leader replicas"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-966%3A+Eligible+Leader+Replicas
  - title: "Upgrading to 4.1: ELR on by default for new clusters"
    url: https://kafka.apache.org/44/getting-started/upgrade/
  - title: "Broker configs: min.insync.replicas"
    url: https://kafka.apache.org/44/configuration/broker-configs/
---

## The last replica standing

The ISR model has a weak spot at its end. KIP-966 starts from it: an unclean shutdown, such as a power cut, is a case "where unflushed data in the OS page cache is lost". That is normally fine: the replica leaves the ISR and must catch up before it rejoins. But when the ISR has shrunk to one replica and that one crashes and loses its tail, it is still the only in-sync replica, so it is elected leader again when it returns, and the others cut their logs to match it. Committed records are then gone from every copy ([KIP-966](https://cwiki.apache.org/confluence/display/KAFKA/KIP-966%3A+Eligible+Leader+Replicas)).

The KIP's example: replication factor 3, `min.insync.replicas=2`. Brokers 0 and 1 drop out of the ISR in a network partition, leaving broker 2 alone. Broker 2 then loses power, restarts with less of its log, becomes leader as the last ISR member, and the data that 0 and 1 still had is truncated away.

The opposite case hurt too. Once the ISR is below the minimum, nothing new can be committed with `acks=all`, so replicas that dropped out after that point still hold every committed record. They could lead safely, but they are not in the ISR, so only an unclean election could choose them.

## The ELR

**Eligible leader replicas** (ELR) are replicas that are not in the ISR but still hold every committed record. The operations page says the high watermark rule below "makes some replicas that are not in the ISR safe to become the leader", and "the KRaft controller stores such replicas in the PartitionRecord field called `Eligible Leader Replicas`" ([eligible leader replicas](https://kafka.apache.org/44/operations/eligible-leader-replicas/)). The rules, from KIP-966:

- **Who joins**: when the ISR drops below `min.insync.replicas`, the replicas that were in the ISR just before and are now leaving it move to the ELR. They "guarantee to have the data at least to High Watermark".
- **Why that stays true**: the high watermark does not advance while the ISR is below the minimum, so nothing new becomes committed that the ELR members lack. KIP-966 brought this rule too, but brokers apply it whether the feature is on or not (the last section shows it).
- **What ELR members may be**: out of the ISR, behind, even stopped. An ELR member is never also in the ISR.
- **When the ELR is emptied**: when the ISR is back to the minimum.
- **Who is thrown out**: a member that comes back from an **unclean** shutdown. It may have lost its tail, so it is removed from the ELR and has to rejoin the ISR by catching up like any follower.

Leader election then goes, from the operations page:

1. If the ISR is not empty, pick one of its members.
2. Else, if the ELR is not empty, pick one that is not fenced.
3. Else, pick the last known leader if it is unfenced, as before 4.0.

**`LastKnownElr`** holds, in 4.4, the last leader of a partition that has none. The controller writes it there the first time the partition becomes leaderless, clears it once the partition has a leader again, and uses it for step 3: with the ISR and the ELR both empty, that broker is elected if it is back and unfenced (`PartitionChangeBuilder` in the controller's source). The last lesson shows it on a partition that loses its only replica. KIP-966 first meant the field for ELR members thrown out after an unclean shutdown, for a second part, "unclean recovery", that would look for the most complete replica among them, with settings such as `unclean.recovery.strategy`. The 4.4 broker configs list none of those settings.

What the high watermark rule costs: `acks=0` and `acks=1` writes made while the ISR is below the minimum are accepted and stay invisible to consumers, as [[delivery-guarantees]] saw. For topics written that way the KIP's advice is to set `min.insync.replicas=1`.

## Is it on?

ELR is a **feature** of the cluster, `eligible.leader.replicas.version`, managed with `kafka-features.sh`. It came in 4.0, not enabled by default, and since 4.1 "will be enabled by default on the new clusters" ([upgrade notes](https://kafka.apache.org/44/getting-started/upgrade/)). klab formats a new cluster at the newest version, so it is on:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ kafka-features.sh --bootstrap-server localhost:9092 describe
Feature: eligible.leader.replicas.version          SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 25
Feature: group.version                             SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 25
Feature: kraft.version                             SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 0                Epoch: 25
Feature: metadata.version                          SupportedMinVersion: 3.3-IV3          SupportedMaxVersion: 4.4-IV2          FinalizedVersionLevel: 4.4-IV2          Epoch: 25
Feature: share.version                             SupportedMinVersion: 0                SupportedMaxVersion: 2                FinalizedVersionLevel: 2                Epoch: 25
Feature: streams.version                           SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 25
Feature: transaction.version                       SupportedMinVersion: 0                SupportedMaxVersion: 2                FinalizedVersionLevel: 2                Epoch: 25
```

One line per feature, in name order:

- **`SupportedMinVersion`**, **`SupportedMaxVersion`**: the levels this software can run. `metadata.version` names its levels by release, from `3.3-IV3` up to `4.4-IV2`; the others are plain numbers.
- **`FinalizedVersionLevel`**: the level the cluster runs now. `eligible.leader.replicas.version` is at 1: ELR is on. 0 would be off.
- **`Epoch`**: the offset of the newest record in the cluster metadata the answering broker has applied (`KRaftMetadataCache` in the 4.4 source). It is the same on every line and grows with every metadata change, so yours differs.

`kraft.version` is at 0 because klab's cluster has a static quorum, set with `controller.quorum.voters` ([[kraft-and-the-controller]]). The other features, the consumer group protocol (`group.version`), share groups, the Streams protocol and transactions, are at their newest levels; [[upgrades-and-features]] reads them one by one.

A cluster upgraded from 4.0 or older keeps 0 until an operator raises it with `kafka-features.sh upgrade --feature eligible.leader.replicas.version=1`, or with `kafka-features.sh upgrade --release-version 4.4`, which raises every feature to that release's level. The metadata shell in [[kraft-and-the-controller]] showed the `elr` and `lastKnownElr` fields of a partition's registration.

## A replica enters the ELR

Two topics that need all three replicas in sync, with node 1 as the leader of both:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic vault --replica-assignment 1:2:3 --config min.insync.replicas=3
Created topic vault.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic loose --replica-assignment 1:2:3 --config min.insync.replicas=3
Created topic loose.

$ printf 'v1\nv2\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic vault

$ klab kill 3
node 3 stopped

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic vault,loose | grep Partition:
	Topic: loose	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 3	LastKnownElr: 
	Topic: vault	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 3	LastKnownElr: 
```

Node 3 left both ISRs, which fell to two, below the minimum of three. Node 3 was in sync when it left, so it went to the ELR. If nodes 1 and 2 were now lost, node 3 could be elected cleanly when it returns, since the high watermark has not moved since it left. Without ELR it would be an ordinary out-of-sync replica.

## How the controller knows a stop was clean

ELR depends on telling a clean stop from a crash. When a broker shuts down cleanly, it writes a marker into each of its log directories, and KIP-966 put its **broker epoch** in it, the number the controller gave this broker's registration:

```console runnable
$ ls -a /var/lib/klab/n3/data | grep clean
.kafka_cleanshutdown
cleaner-offset-checkpoint

$ cat /var/lib/klab/n3/data/.kafka_cleanshutdown; echo
{"version":0,"brokerEpoch":16}
```

The marker is `.kafka_cleanshutdown`, a small JSON file with its format version and node 3's broker epoch, 16 here; yours may differ. `grep clean` also found `cleaner-offset-checkpoint`, the log cleaner's file ([[compaction-and-tables]]). When node 3 starts again, it sends that epoch to the controller with its registration. If it matches the epoch the controller has for node 3, the stop was clean and node 3 keeps its place in the ELR. If the file is missing, as after `kill -9` or a power cut, the controller treats the stop as unclean and removes node 3 from the ELR, so a replica that may have lost its tail is never elected on trust. The broker deletes the marker when it starts, so the next crash leaves none.

## Changing the minimum clears the ELR

The operations page lists side effects of the feature. One is easy to trip on: "If `min.insync.replicas` is updated for a topic, the ELR state will be cleaned." Lower `vault`'s minimum to 2, so it can take `acks=all` writes with node 3 down:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name vault --add-config min.insync.replicas=2
Completed updating config for topic vault.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic vault,loose | grep Partition:
	Topic: loose	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 3	LastKnownElr: 
	Topic: vault	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 	LastKnownElr: 

$ printf 'v3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic vault

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic vault
vault:0:3
```

`vault` meets its new minimum with two, so it is writable again: the `acks=all` write went through, and the high watermark moved to 3. Its ELR is empty. That is consistent, since a partition at its minimum has no ELR, but it also means node 3's standing is gone: once the high watermark moved past `v2`, node 3 no longer has every committed record. `loose` still keeps node 3.

The cluster-wide minimum changes under ELR as well. A cluster-level `min.insync.replicas` is created if none exists, the broker-level ones are removed, and altering it per broker is refused:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type brokers --entity-default
Default configs for brokers in the cluster are:
  min.insync.replicas=1 sensitive=false synonyms={DYNAMIC_DEFAULT_BROKER_CONFIG:min.insync.replicas=1}

$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type brokers --entity-name 1 --add-config min.insync.replicas=2 2>&1 | head -2
Error while executing config command with args '--bootstrap-server localhost:9092 --alter --entity-type brokers --entity-name 1 --add-config min.insync.replicas=2'
java.util.concurrent.ExecutionException: org.apache.kafka.common.errors.InvalidConfigurationException: Broker-level min.insync.replicas cannot be altered while ELR is enabled.
```

`--entity-default` reads the cluster-wide defaults that apply to every broker. `DYNAMIC_DEFAULT_BROKER_CONFIG` says the value lives in the cluster metadata, not in a `server.properties`. The per-broker alter is refused. The error goes to stderr, so `2>&1` sends it through the pipe, and `head -2` keeps its first two lines. The first is `kafka-configs.sh`'s general error line, which repeats the arguments. The second is the top of a Java stack trace, and it carries the controller's reason, an `InvalidConfigurationException`: "Broker-level min.insync.replicas cannot be altered while ELR is enabled." The rest of the trace is cut off. To change the minimum for the whole cluster, alter it at the cluster level, with `--entity-default`; know that doing so cleans "all the ELR state", for every partition, even if the value is unchanged.

## Turning it off

Turn the feature off, to see what it changes. The operations page calls setting it to 0 the safe way down: "Downgrades are safe to perform by setting `eligible.leader.replicas.version=0`."

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9092 downgrade --feature eligible.leader.replicas.version=0
eligible.leader.replicas.version was downgraded to 0.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic loose | grep Partition:
	Topic: loose	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 3	LastKnownElr: 

$ printf 'l1\nl2\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic loose --command-property acks=1

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic loose
loose:0:0
```

The downgrade went through, and two things did not change.

- **`loose` still shows `Elr: 3`.** KIP-966: once the feature is downgraded, "all the ELR related fields will be removed on the next partition change", and the controller ignores them until then. Nothing has changed `loose`'s partition since.
- **The two `acks=1` records stay invisible.** The high watermark is still 0, as it would be with the feature on. KIP-966 says of the high watermark rule: "this new requirement is not guarded by any feature flags/Metadata version". Brokers have applied it since Kafka 3.7.

What the feature switches is the controller's side: keeping an ELR, electing from it, and letting an ISR empty. The high watermark rule, and the invisible `acks=1` records that come with it, stay either way. Turn it back on:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9092 upgrade --feature eligible.leader.replicas.version=1
eligible.leader.replicas.version was upgraded to 1.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic loose | grep Partition:
	Topic: loose	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 3	LastKnownElr: 

$ printf 'l3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic loose --command-property acks=1

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic loose
loose:0:0
```

After the upgrade, `loose` still shows `Isr: 1,2` and `Elr: 3`. No partition change came between the downgrade and the upgrade, so the ELR fields were never removed, and with the feature on again the controller uses them. Node 3 is still a valid eligible leader: the high watermark of `loose` has not moved since it left, so it holds every committed record.

`l3` joins `l1` and `l2` above the high watermark, which is still 0: the rule held all along. All three become readable once the ISR is back to three, when node 3 returns:

```console runnable
$ klab start 3
node 3 started
```

```mistakes
- **Lowering a topic's `min.insync.replicas` in an outage to "unstick" it.** It works, and it drops the ELR, the record of which replicas still had everything.
- **Expecting ELR on an upgraded cluster.** Only new clusters since 4.1 get it on; older ones need `kafka-features.sh upgrade`.
- **Writing with `acks=1` to topics with a high minimum.** Under the high watermark rule those records are invisible while the ISR is short; give such topics `min.insync.replicas=1`.
- **Turning ELR off to make such records visible.** The high watermark rule does not depend on the feature; only the ISR coming back to the minimum, or a lower minimum, moves it.
- **Reading `LastKnownElr` as more eligible replicas.** It holds the last leader of a partition that has none, which the controller elects only when the ISR and ELR are both empty, the way Kafka did before 4.0.
```

## Practice

```quiz
id: elr-who
question: Which replicas move to the ELR?
options:
  - Every replica that is out of the ISR
  - text: The replicas that leave the ISR when it drops below min.insync.replicas
    correct: true
  - The replicas of the preferred leader's broker
  - Replicas that crashed
explain: They had every committed record when they left, and the high watermark cannot move while the ISR is short.
```

```quiz
id: elr-strict
question: Why do ELR members still hold every committed record?
options:
  - They keep fetching while out of the ISR
  - text: The high watermark does not advance while the ISR is below the minimum
    correct: true
  - The controller copies records to them
  - acks=all writes go to them too
explain: KIP-966 brought that rule with the feature, and brokers apply it whether the feature is on or not.
```

```quiz
id: elr-order
question: The ISR of a partition is empty. Which replica does the controller elect first?
options:
  - The preferred leader, whatever its state
  - text: An unfenced member of the ELR
    correct: true
  - Any live replica
  - A member of LastKnownElr
explain: The order is ISR, then unfenced ELR, then the last known leader.
```

```quiz
id: elr-unclean
question: An ELR member comes back after a power cut, with no clean-shutdown marker. What happens?
options:
  - It is elected leader if the ISR is empty
  - text: It is removed from the ELR and must catch up to rejoin the ISR
    correct: true
  - The controller deletes its data
  - Nothing changes
explain: It may have lost unflushed records, so it is not trusted as a clean candidate.
```

```quiz
id: elr-alter
question: A topic's ISR is below its minimum and its ELR holds node 3. You change the topic's min.insync.replicas. What happens to the ELR?
options:
  - Nothing
  - It is moved to LastKnownElr
  - text: It is cleared
    correct: true
  - Node 3 is added back to the ISR
explain: Changing the topic's minimum clears its ELR; the cluster-wide minimum clears every partition's.
```

```command
id: elr-cmd-features
question: List the cluster's feature versions, on the cluster at localhost:9092.
accept:
  - kafka-features.sh --bootstrap-server localhost:9092 describe
pattern: '^kafka-features\.sh --bootstrap-server localhost:9092 describe$'
placeholder: kafka-features.sh …
```

```task
id: elr-read
title: Read the ELR
goal: |
  Node 2 is down, and the topic `vault` needs all three replicas in sync. Write the node id the controller keeps as an eligible leader replica of `vault`'s partition to `~/lab/elr/elr.txt`, and the cluster's finalized level of `eligible.leader.replicas.version` to `~/lab/elr/level.txt`, each as a bare number.
setup: |
  @include shared/cluster.sh
  cluster_up
  labdir elr
  # the lesson turns the feature off and on; a learner who stopped halfway left it at 0
  kafka-features.sh --bootstrap-server $B3 upgrade --feature eligible.leader.replicas.version=1 >/dev/null 2>&1 || true
  ctopic vault --replica-assignment 1:2:3 --config min.insync.replicas=3
  klab kill 2 >/dev/null
folder: /home/learner/lab/elr
hints:
  - "`grep -o 'Elr: [0-9,]*' | head -1` takes the first `Elr:` field, before `LastKnownElr`."
  - "`kafka-features.sh --bootstrap-server localhost:9092 describe | grep eligible`, then the number after `FinalizedVersionLevel:`."
checks:
  - name: elr.txt says 2
    run: cat /home/learner/lab/elr/elr.txt
    expect: "2"
  - name: level.txt says 1
    run: cat /home/learner/lab/elr/level.txt
    expect: "1"
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic vault | grep Partition: | grep -o 'Elr: [0-9,]*' | head -1 | cut -d' ' -f2 > ~/lab/elr/elr.txt
  kafka-features.sh --bootstrap-server localhost:9092 describe | grep eligible | grep -o 'FinalizedVersionLevel: [0-9]*' | cut -d' ' -f2 > ~/lab/elr/level.txt
```

```task
id: elr-unblock
title: Writable again, knowingly
goal: |
  Node 3 is down, and `acks=all` writes to `vault`, which needs three in sync, are refused. Keep node 3 stopped. Make `vault` accept `acks=all` writes with two replicas in sync, and write one record to it with `acks=all`.
setup: |
  @include shared/cluster.sh
  cluster_up
  ctopic vault --replica-assignment 1:2:3 --config min.insync.replicas=3
  klab kill 3 >/dev/null
hints:
  - "`kafka-configs.sh --alter --entity-type topics --entity-name vault --add-config min.insync.replicas=2`"
  - "Then pipe one line into the console producer, whose default is `acks=all`."
checks:
  - name: node 3 is still stopped
    run: klab status | grep -c '^cluster node 3:'
    expect: "0"
  - name: vault needs two in sync
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192 --describe --topic vault 2>/dev/null | grep -o 'min.insync.replicas=[0-9]*'
    expect: min.insync.replicas=2
  - name: vault's ELR is empty
    run: 'kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192 --describe --topic vault 2>/dev/null | grep Partition: | grep -c ''Elr: [0-9]'''
    expect: "0"
  - name: vault holds one committed record
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092,localhost:9192 --topic vault 2>/dev/null
    expect: "vault:0:1"
    within: 30
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name vault --add-config min.insync.replicas=2
  printf 'v1\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic vault
```

## Back to one node

```console runnable
$ klab stop
stopped
```
