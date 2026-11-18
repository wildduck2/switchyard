---
id: the-metadata-log
title: The metadata log and its snapshots
summary: "Everything the controller decides lands in __cluster_metadata, a one-partition Kafka log replicated by Raft. Read it batch by batch with kafka-dump-log.sh, see a partition's state built from a PartitionRecord and the PartitionChangeRecords after it, make the lab's node take a snapshot every ten seconds, and browse that snapshot as a tree of files with kafka-metadata-shell.sh, one command at a time."
minutes: 40
objectives:
  - Describe `__cluster_metadata` as a one-partition log of metadata records and Raft control records
  - Read a decoded batch from the live segment, and tell metadata records from control records such as `LeaderChange`
  - Follow a partition through `PARTITION_RECORD` and `PARTITION_CHANGE_RECORD`
  - Explain snapshots, their `offset-epoch.checkpoint` names, `metadata.log.max.record.bytes.between.snapshots` and `metadata.log.max.snapshot.interval.ms`
  - Run `kafka-metadata-shell.sh --snapshot FILE COMMAND` for `ls`, `cat`, `find` and `tree`, without leaving its interactive shell waiting
sources:
  - title: "KRaft: debugging tools"
    url: https://kafka.apache.org/44/operations/kraft/
  - title: "Broker configs: metadata.log.* and metadata.max.*"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "KIP-631: The quorum-based Kafka controller"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-631%3A+The+Quorum-based+Kafka+Controller
  - title: "KIP-595: A Raft protocol for the metadata quorum"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-595%3A+A+Raft+Protocol+for+the+Metadata+Quorum
  - title: "MetadataShell.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/shell/src/main/java/org/apache/kafka/shell/MetadataShell.java
  - title: "MetadataImageNode.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/metadata/src/main/java/org/apache/kafka/image/node/MetadataImageNode.java
---

## One partition, two kinds of record

KIP-595 sums up the design: it "treats the metadata log as a topic with a single partition", named `__cluster_metadata` ([KIP-595](https://cwiki.apache.org/confluence/display/KAFKA/KIP-595%3A+A+Raft+Protocol+for+the+Metadata+Quorum)). It is stored like any partition, as segments in `__cluster_metadata-0` under the first `log.dirs` entry, or under `metadata.log.dir` when that is set. Two things make it different from your topics:

- **Raft replicates it**, not the ISR protocol of ordinary partitions. A record is committed once a majority of the controllers have it, and the controllers sync it to disk before they count it. The next lesson takes the protocol apart.
- **It holds two kinds of record.** **Metadata records**, the controller's decisions, from `TOPIC_RECORD` to `NO_OP_RECORD`, which the previous lesson counted. And **control records**, Raft's own bookkeeping: `LeaderChange` when a new leader is elected, `KRaftVersion` and `KRaftVoters` for the quorum's version and members, `SnapshotHeader` and `SnapshotFooter` around a snapshot.

Each metadata record is small: a frame type, a record type and a version, each a varint, then the fields in Kafka's protocol encoding, "a total overhead of three bytes" ([KIP-631](https://cwiki.apache.org/confluence/display/KAFKA/KIP-631%3A+The+Quorum-based+Kafka+Controller)). That is the format `--cluster-metadata-decoder` turns back into JSON.

## Reading the live segment

Make some history: a topic, then a partition count change, then a config change.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 2
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9092 --alter --topic orders --partitions 3

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name orders --alter --add-config cleanup.policy=compact
Completed updating config for topic orders.
```

`--alter --partitions 3` adds a third partition to `orders` and prints nothing when it works. Now the first lines of the dump, which are the node's first moments:

```console runnable
$ kafka-dump-log.sh --cluster-metadata-decoder --files /var/lib/kafka/data/__cluster_metadata-0/00000000000000000000.log | head -8 | cut -c1-220
Dumping /var/lib/kafka/data/__cluster_metadata-0/00000000000000000000.log
Log starting offset: 0
baseOffset: 0 lastOffset: 2 count: 3 baseSequence: -1 lastSequence: -1 producerId: -1 producerEpoch: -1 partitionLeaderEpoch: 1 isTransactional: false isControl: true deleteHorizonMs: OptionalLong.empty position: 0 Creat
| offset: 0 CreateTime: 1794731954581 keySize: 4 valueSize: 19 sequence: -1 headerKeys: [] LeaderChange: {"version":0,"leaderId":1,"voters":[{"voterId":1}],"grantingVoters":[{"voterId":1}]}
| offset: 1 CreateTime: 1794731954581 keySize: 4 valueSize: 5 sequence: -1 headerKeys: [] KRaftVersion {"version":0,"kRaftVersion":1}
| offset: 2 CreateTime: 1794731954581 keySize: 4 valueSize: 55 sequence: -1 headerKeys: [] KRaftVoters {"version":0,"voters":[{"voterId":1,"voterDirectoryId":"32v5z0ITSK6SjkK6bzEi7Q","endpoints":[{"name":"CONTROLLER","ho
baseOffset: 3 lastOffset: 11 count: 9 baseSequence: -1 lastSequence: -1 producerId: -1 producerEpoch: -1 partitionLeaderEpoch: 1 isTransactional: false isControl: false deleteHorizonMs: OptionalLong.empty position: 174 C
| offset: 3 CreateTime: 1794731954677 keySize: -1 valueSize: 24 sequence: -1 headerKeys: [] payload: {"type":"BEGIN_TRANSACTION_RECORD","version":0,"data":{"name":"Bootstrap records"}}
```

`Log starting offset: 0` is the first offset in the file. Then batch headers and records, as on the zero checkpoint in [[installing-kafka]], with a few more header fields:

- **`partitionLeaderEpoch: 1`**: the Raft epoch of the leader that wrote the batch. Every batch carries it; that is how a follower knows which leader's history a record belongs to.
- **`isControl: true`** marks a batch of control records, here offsets 0 to 2 (`count: 3`). The first record of a fresh node's log is a **`LeaderChange`**: node 1 won epoch 1, `voters` lists the quorum's members and `grantingVoters` the ones that voted for it. The leader writes one at the start of each epoch, which also lets the high watermark move on at once ([KIP-595](https://cwiki.apache.org/confluence/display/KAFKA/KIP-595%3A+A+Raft+Protocol+for+the+Metadata+Quorum)).
- **`KRaftVersion`** and **`KRaftVoters`** at offsets 1 and 2: until now the quorum's version and its voters were only in the zero checkpoint, so the first leader of a dynamic quorum writes them into the log too. `kRaftVersion` 1 means dynamic, the fourth lesson's subject, and the one voter is node 1 with its directory ID and its controller endpoint.
- The second batch, offsets 3 to 11 (`count: 9`, `isControl: false`), holds metadata records. It opens with **`BEGIN_TRANSACTION_RECORD`** named `Bootstrap records`: the transaction the previous lesson counted, with the six feature levels and the cluster-wide `min.insync.replicas`, closed by an `END_TRANSACTION_RECORD` at offset 11. That is why `controller.log` said `next write offset 3`.

`head -8` stops there; the registrations and the topic come after. `cut -c1-220` keeps long lines readable.

### A partition's history

The topic's records, with the payload only:

```console runnable
$ kafka-dump-log.sh --cluster-metadata-decoder --files /var/lib/kafka/data/__cluster_metadata-0/00000000000000000000.log | grep -E '"type":"(TOPIC|PARTITION|PARTITION_CHANGE|CONFIG)_RECORD"' | sed 's/.*payload: //' | cut -c1-150
{"type":"CONFIG_RECORD","version":0,"data":{"resourceType":4,"resourceName":"","name":"min.insync.replicas","value":"1"}}
{"type":"TOPIC_RECORD","version":0,"data":{"name":"orders","topicId":"32gwFsfCRFiii3DxOxnYRg"}}
{"type":"PARTITION_RECORD","version":2,"data":{"partitionId":0,"topicId":"32gwFsfCRFiii3DxOxnYRg","replicas":[1],"isr":[1],"removingReplicas":[],"addi
{"type":"PARTITION_RECORD","version":2,"data":{"partitionId":1,"topicId":"32gwFsfCRFiii3DxOxnYRg","replicas":[1],"isr":[1],"removingReplicas":[],"addi
{"type":"PARTITION_RECORD","version":2,"data":{"partitionId":2,"topicId":"32gwFsfCRFiii3DxOxnYRg","replicas":[1],"isr":[1],"removingReplicas":[],"addi
{"type":"CONFIG_RECORD","version":0,"data":{"resourceType":2,"resourceName":"orders","name":"cleanup.policy","value":"compact"}}
```

The first line is the cluster-wide `min.insync.replicas` from the bootstrap transaction; the rest is the topic's history, in the order it was written. Adding a partition wrote a third `PARTITION_RECORD`, not a change: partition 2 is new. A **`PARTITION_CHANGE_RECORD`** appears when an existing partition changes: a new leader, a new ISR, a reassignment. It carries `partitionId`, `topicId` and only the fields that changed; a partition's state is its `PARTITION_RECORD` with every change after it applied in order. On one node that has not restarted nothing has moved, so there is none here; on a cluster where brokers stop and leaders move, the controller writes them all the time.

The same history explains why the log keeps growing and why reading it from the start would get slow: a partition that changed leader a thousand times has a thousand and one records, but only its latest state matters. That is what snapshots are for.

## Snapshots

A **snapshot** is the whole metadata state at one offset, written as its own file. KIP-631 describes the difference from the log: "unlike the log, in which there may be multiple records describing a single entity, the snapshot will only contain the minimum number of records needed to describe all the entities." Each node writes its own, from the state it holds in memory, and once a snapshot exists, the log segments before it can be deleted. A node that restarts loads its newest snapshot and replays only the records after it; a broker or controller that falls too far behind is sent a snapshot instead of the records it missed.

When a snapshot is written is set by two settings ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)); whichever is reached first wins:

| Setting | Default | Meaning |
| --- | --- | --- |
| `metadata.log.max.record.bytes.between.snapshots` | 20971520 (20 MiB) | bytes of new records between the latest snapshot and the high watermark |
| `metadata.log.max.snapshot.interval.ms` | 3600000 (1 hour) | time since the last snapshot, if there are committed records it does not contain; 0 turns the timer off |

And how long old ones are kept:

| Setting | Default | Meaning |
| --- | --- | --- |
| `metadata.max.retention.bytes` | 104857600 (100 MiB) | total size of metadata log and snapshots before old ones are deleted |
| `metadata.max.retention.ms` | 604800000 (7 days) | age at which an old segment or snapshot is deleted |
| `metadata.log.segment.bytes` | 1073741824 (1 GiB) | size of one metadata log segment |

Both retention limits are soft: "at least one snapshot must exist before any logs can be deleted".

[[installing-kafka]] found only the zero checkpoint on the lab's node, which holds the bootstrap records and none of the cluster's state. The node has not run for an hour nor written 20 MiB. To get a real snapshot, make the timer short. The setting is read-only, so stop the node, add the line and start it again, as [[the-log-on-disk]] did for retention:

```sh runnable
kafka-server-stop.sh --node-id=1
timeout 60 sh -c 'while pgrep -f "kafka[.]Kafka /etc/kafka/server.properties" >/dev/null; do sleep 1; done'
echo 'metadata.log.max.snapshot.interval.ms=10000' >> /etc/kafka/server.properties
/usr/local/lib/sandbox/start.d/kafka
w=0; until ls /var/lib/kafka/data/__cluster_metadata-0/ | grep -E '^[0-9]{20}-[0-9]{10}[.]checkpoint$' | grep -qv '^00000000000000000000-' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
```

- **`kafka-server-stop.sh --node-id=1`** stops only the node with `node.id=1`, and the `timeout 60 sh -c` line waits until its process is gone, giving up after a minute so a stuck stop cannot hang the terminal.
- **`echo ... >>`** appends the setting; the last value in a properties file wins. The sandbox puts the config back when it resets.
- **`/usr/local/lib/sandbox/start.d/kafka`** starts the node as the sandbox does and returns when it answers.
- **The `until` line** waits for the first snapshot, about ten seconds, and gives up after 60 tries so a missing snapshot cannot hang the lab.

Ten seconds is far too often for a real cluster, where the defaults are right. With the NoOp record every half second there is always something new, so the node now writes a snapshot every ten seconds. The first one comes about ten seconds after the start, not at once: the timer counts from the moment the node started.

```console runnable
$ ls -l /var/lib/kafka/data/__cluster_metadata-0/ | grep checkpoint
-r-------- 1 learner learner      494 Nov 14 23:49 00000000000000000000-0000000000.checkpoint
-r-------- 1 learner learner     1309 Nov 15 08:39 00000000000000000076-0000000002.checkpoint
-rw-r--r-- 1 learner learner       13 Nov 15 08:39 leader-epoch-checkpoint
```

A snapshot's name is **`offset-epoch.checkpoint`**: the **end offset**, one past the last record it contains, padded to 20 digits, then the leader epoch of that last record, padded to 10. The snapshot here, `00000000000000000076-0000000002`, holds every record before offset 76, as of epoch 2; after the restart the epoch is 2, because the restart was a new election. `leader-epoch-checkpoint` is not a snapshot: it is the file in which every Kafka partition keeps the offset at which each leader epoch began. The snapshot files are read-only (`-r--------`) once written; a snapshot never changes. The topic you created and its config are in it, though the node restarted: they were in the log on disk.

Decode the newest one and count its types:

```console runnable
$ S=$(ls /var/lib/kafka/data/__cluster_metadata-0/ | grep -E '^[0-9]{20}-[0-9]{10}[.]checkpoint$' | tail -1)

$ echo $S
00000000000000000076-0000000002.checkpoint

$ kafka-dump-log.sh --cluster-metadata-decoder --files /var/lib/kafka/data/__cluster_metadata-0/$S | grep -o -e '"type":"[A-Z_]*"' -e 'Snapshot[A-Za-z]*' -e 'KRaft[A-Za-z]*' | sort | uniq -c
      2 "type":"CONFIG_RECORD"
      6 "type":"FEATURE_LEVEL_RECORD"
      3 "type":"PARTITION_RECORD"
      1 "type":"REGISTER_BROKER_RECORD"
      1 "type":"REGISTER_CONTROLLER_RECORD"
      1 "type":"TOPIC_RECORD"
      1 KRaftVersion
      1 KRaftVoters
      1 Snapshot
      1 SnapshotFooter
      1 SnapshotHeader
```

The `grep -E` with `^[0-9]{20}-[0-9]{10}[.]checkpoint$` keeps only snapshot names, which leaves out `leader-epoch-checkpoint`; `ls` sorts them by offset, and `tail -1` takes the newest. `S=$(...)` keeps the name for the rest of this terminal session.

No NoOp records, no `LeaderChange`, no history: the snapshot is the current state, one record per thing. One `TOPIC_RECORD` for `orders` and a `PARTITION_RECORD` for each of its three partitions, with no `PARTITION_CHANGE_RECORD`: any change is already folded into the partition's record. Two `CONFIG_RECORD`s, the cluster-wide `min.insync.replicas` and `orders`' `cleanup.policy`. One registration for each side of the combined node, `REGISTER_BROKER_RECORD` and `REGISTER_CONTROLLER_RECORD`. The `REGISTER_BROKER_RECORD` here already says `fenced: false`, so no separate unfence record is needed. The feature levels are back as six `FEATURE_LEVEL_RECORD`s and the quorum as `KRaftVersion` and `KRaftVoters`, so a snapshot is enough to start from on its own. The lone `Snapshot` is the dump's own `Snapshot end offset:` line, which the pattern also matches; `SnapshotHeader` and `SnapshotFooter` are the control records that open and close the file.

## The metadata shell

`kafka-metadata-shell.sh` loads a snapshot, or a log segment, and shows the metadata as a tree of directories and files, like a small file system. The docs show it interactive, typed into a `>>` prompt and left with `exit` ([KRaft](https://kafka.apache.org/44/operations/kraft/)). In this course, and in scripts, give it the command on its own command line instead: it runs that one command and exits ([MetadataShell.java](https://github.com/apache/kafka/blob/4.4/shell/src/main/java/org/apache/kafka/shell/MetadataShell.java)).

```text
kafka-metadata-shell.sh --snapshot FILE [COMMAND [ARGS...]]
```

- **`--snapshot FILE`** (`-s`), required: the snapshot or segment to read.
- **`COMMAND`**: one of `ls`, `cat`, `find`, `tree`, `help` and `man`. The interactive shell also has `cd`, `pwd`, `history` and `exit`, which make no sense for a single command and are refused on the command line. With no command it starts the interactive shell, which waits for input: never do that in a task or a script.

Point it at the live snapshot first:

```console runnable
$ timeout 60 kafka-metadata-shell.sh --snapshot /var/lib/kafka/data/__cluster_metadata-0/$S ls /
Unexpected error: Unable to lock /var/lib/kafka/data. Please ensure that no broker or controller process is using this directory before proceeding.
java.lang.RuntimeException: Unable to lock /var/lib/kafka/data. Please ensure that no broker or controller process is using this directory before proceeding.
	at org.apache.kafka.shell.MetadataShell.takeDirectoryLock(MetadataShell.java:113)
	at org.apache.kafka.shell.MetadataShell.takeDirectoryLockIfExists(MetadataShell.java:100)
	at org.apache.kafka.shell.MetadataShell.initializeWithSnapshotFileReader(MetadataShell.java:151)
	at org.apache.kafka.shell.MetadataShell.run(MetadataShell.java:165)
	at org.apache.kafka.shell.MetadataShell.main(MetadataShell.java:230)
```

It refuses, with the message on the first line and a Java stack trace after it, and exits with status 1. The shell looks two directories up from the file, at the data directory, and if it finds a `.lock` file there it takes the lock first, so it never reads a directory a running node is writing. The running node holds that lock. On a real cluster you run the shell on a copy, so do that:

```sh runnable
mkdir -p ~/lab/meta
cp -f /var/lib/kafka/data/__cluster_metadata-0/$S ~/lab/meta/
```

`cp -f` replaces an earlier copy even though the copy is read-only like the original. `timeout 60` in front of every shell command below is a guard: if the shell ever waits, the command stops after a minute instead of holding the terminal.

```console runnable
$ timeout 60 kafka-metadata-shell.sh --snapshot ~/lab/meta/$S ls /
[2026-11-15 08:39:42,436] ERROR Ignoring control record with type SNAPSHOT_HEADER at offset 0 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:42,438] ERROR Ignoring control record with type KRAFT_VERSION at offset 1 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:42,438] ERROR Ignoring control record with type KRAFT_VOTERS at offset 2 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:42,444] ERROR Ignoring control record with type SNAPSHOT_FOOTER at offset 17 (org.apache.kafka.metadata.util.SnapshotFileReader)
image
local

$ timeout 60 kafka-metadata-shell.sh --snapshot ~/lab/meta/$S ls /image
[2026-11-15 08:39:43,531] ERROR Ignoring control record with type SNAPSHOT_HEADER at offset 0 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:43,533] ERROR Ignoring control record with type KRAFT_VERSION at offset 1 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:43,533] ERROR Ignoring control record with type KRAFT_VOTERS at offset 2 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:43,540] ERROR Ignoring control record with type SNAPSHOT_FOOTER at offset 17 (org.apache.kafka.metadata.util.SnapshotFileReader)
acls
clientQuotas
cluster
configs
delegationToken
features
producerIds
provenance
scram
topics

$ timeout 60 kafka-metadata-shell.sh --snapshot ~/lab/meta/$S cat /image/provenance
[2026-11-15 08:39:44,641] ERROR Ignoring control record with type SNAPSHOT_HEADER at offset 0 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:44,643] ERROR Ignoring control record with type KRAFT_VERSION at offset 1 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:44,643] ERROR Ignoring control record with type KRAFT_VOTERS at offset 2 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:44,650] ERROR Ignoring control record with type SNAPSHOT_FOOTER at offset 17 (org.apache.kafka.metadata.util.SnapshotFileReader)
offset 16, epoch 2, time 2026-11-15T08:39:38.854Z[UTC]
```

Each command starts with a few `ERROR Ignoring control record` lines. They are not a failure: the shell's file reader logs each Raft control record it has no use for, here the `SnapshotHeader`, `KRaftVersion`, `KRaftVoters` and `SnapshotFooter`, at the ERROR level, and goes on. They go to stderr, so a `>` redirect leaves them out of the file.

Outside the interactive shell `ls` prints one name per line. The root has two directories:

- **`/local`**: the shell itself, `version` and `commitId` of the Kafka it came with.
- **`/image`**: the **metadata image**, the state that the snapshot builds, the same structure a broker keeps in memory. Its children: `acls`, `clientQuotas`, `cluster` (brokers and controllers), `configs`, `delegationToken`, `features`, `producerIds`, `provenance`, `scram` and `topics`.
- **`/image/provenance`** is a file: the offset, epoch and time of the last record the shell applied. The shell reads the file as a small log of its own, and the records in a snapshot file are numbered from 0, header first, so this offset counts records inside the file, not offsets of the metadata log. Here offset 16 is the last of the 14 metadata records, which sit at 3 to 16 after the header and the two quorum records; the footer at 17 is the one the last `ERROR` line names. The epoch, 2, is the snapshot's.

The docs page still shows the layout of older releases (`brokers local metadataQuorum topicIds topics` at the root); 4.4 puts everything under `/image`.

```console runnable
$ timeout 60 kafka-metadata-shell.sh --snapshot ~/lab/meta/$S ls /image/topics /image/topics/byName/orders
[2026-11-15 08:39:45,735] ERROR Ignoring control record with type SNAPSHOT_HEADER at offset 0 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:45,737] ERROR Ignoring control record with type KRAFT_VERSION at offset 1 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:45,737] ERROR Ignoring control record with type KRAFT_VOTERS at offset 2 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:45,744] ERROR Ignoring control record with type SNAPSHOT_FOOTER at offset 17 (org.apache.kafka.metadata.util.SnapshotFileReader)
topics:
byId
byName

orders:
0
1
2
id
name

$ timeout 60 kafka-metadata-shell.sh --snapshot ~/lab/meta/$S cat /image/topics/byName/orders/0
[2026-11-15 08:39:46,821] ERROR Ignoring control record with type SNAPSHOT_HEADER at offset 0 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:46,823] ERROR Ignoring control record with type KRAFT_VERSION at offset 1 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:46,824] ERROR Ignoring control record with type KRAFT_VOTERS at offset 2 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:46,830] ERROR Ignoring control record with type SNAPSHOT_FOOTER at offset 17 (org.apache.kafka.metadata.util.SnapshotFileReader)
PartitionRegistration(replicas=[1], directories=[32v5z0ITSK6SjkK6bzEi7Q], isr=[1], removingReplicas=[], addingReplicas=[], elr=[], lastKnownElr=[], leader=1, leaderRecoveryState=RECOVERED, leaderEpoch=2, partitionEpoch=2)
```

- **`/image/topics`** has the topics twice, `byName` and `byId`; the two lead to the same entries.
- A topic directory holds `id`, `name`, and one file per partition, named by its number.
- **`cat`** on a partition prints its **`PartitionRegistration`**: the `PARTITION_RECORD` with every later change applied. Its fields are the record's: `replicas`, `directories`, `isr`, the reassignment lists, `elr` and `lastKnownElr`, `leader`, `leaderEpoch`, `partitionEpoch`, and `leaderRecoveryState`, `RECOVERED` normally and `RECOVERING` after an unclean election ([[a-three-node-cluster]]).
- **`leaderEpoch=2`** and **`partitionEpoch=2`**: even on one node, the restart changed the partition twice. It lost its leader when the node stopped and got node 1 back when the node returned, and each change raised both epochs. The snapshot keeps only the result.

`ls` with several targets prints a heading above each directory's list, the directory's own name and a colon (`topics:`, `orders:`), with a blank line between the lists; with a single directory it prints none. A target that does not exist gets an `ls: PATH: no such file or directory.` line, printed before the lists. The rest of the image:

```console runnable
$ timeout 60 kafka-metadata-shell.sh --snapshot ~/lab/meta/$S cat /image/features/metadataVersion /image/configs/TOPIC:orders/cleanup.policy
[2026-11-15 08:39:47,902] ERROR Ignoring control record with type SNAPSHOT_HEADER at offset 0 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:47,904] ERROR Ignoring control record with type KRAFT_VERSION at offset 1 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:47,904] ERROR Ignoring control record with type KRAFT_VOTERS at offset 2 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:47,910] ERROR Ignoring control record with type SNAPSHOT_FOOTER at offset 17 (org.apache.kafka.metadata.util.SnapshotFileReader)
Optional[4.4-IV2]
compact

$ timeout 60 kafka-metadata-shell.sh --snapshot ~/lab/meta/$S cat /image/cluster/brokers/1 | cut -c1-200
[2026-11-15 08:39:49,002] ERROR Ignoring control record with type SNAPSHOT_HEADER at offset 0 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:49,004] ERROR Ignoring control record with type KRAFT_VERSION at offset 1 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:49,004] ERROR Ignoring control record with type KRAFT_VOTERS at offset 2 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:49,011] ERROR Ignoring control record with type SNAPSHOT_FOOTER at offset 17 (org.apache.kafka.metadata.util.SnapshotFileReader)
BrokerRegistration(id=1, epoch=50, incarnationId=KGJNtp_LTmWXmcXphHXsjQ, listeners=[Endpoint(listenerName='PLAINTEXT', securityProtocol=PLAINTEXT, host='localhost', port=9092)], supportedFeatures={eli
```

- **`/image/features`** has `metadataVersion` and one `finalized_<feature>` file per other feature. `metadataVersion` prints `Optional[4.4-IV2]`: the shell prints Java's `Optional` wrapper around the version as it is, so read it as `4.4-IV2`.
- **`/image/configs`** has one directory per resource with overrides, named `TYPE:name` (`TOPIC:orders`, `BROKER:1`), or just `BROKER` for the cluster-wide default; each setting is a file.
- **`/image/cluster/brokers/1`** is the broker's registration: `epoch`, the broker epoch the controller gave this registration (50 here), its `incarnationId` (a new random ID every time the process starts), listeners, supported features, `rack`, and further on `fenced=false` and `inControlledShutdown=false`.

`find PATH` lists every path under one, and `tree PATH` prints the files with their contents:

```console runnable
$ timeout 60 kafka-metadata-shell.sh --snapshot ~/lab/meta/$S find /image/topics/byName
[2026-11-15 08:39:50,102] ERROR Ignoring control record with type SNAPSHOT_HEADER at offset 0 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:50,104] ERROR Ignoring control record with type KRAFT_VERSION at offset 1 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:50,104] ERROR Ignoring control record with type KRAFT_VOTERS at offset 2 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:50,111] ERROR Ignoring control record with type SNAPSHOT_FOOTER at offset 17 (org.apache.kafka.metadata.util.SnapshotFileReader)
/image/topics/byName
/image/topics/byName/orders
/image/topics/byName/orders/0
/image/topics/byName/orders/1
/image/topics/byName/orders/2
/image/topics/byName/orders/id
/image/topics/byName/orders/name
```

`find` prints the path itself first, then everything below it, sorted by name, each directory followed by its contents.

Every command starts a JVM and loads the whole snapshot again, about a second each here and longer on a real cluster with large metadata; the interactive shell loads it once. Use it there, by hand, and type `exit` when done.

### The zero checkpoint holds no cluster

The docs warn that `00000000000000000000-0000000000.checkpoint` "does not contain cluster metadata". Since 4.4 it holds the bootstrap records ([[installing-kafka]]): the quorum's version and voters, and the six feature levels, nothing else. Open it anyway:

```console runnable
$ cp -f /var/lib/kafka/data/__cluster_metadata-0/00000000000000000000-0000000000.checkpoint ~/lab/meta/

$ timeout 20 kafka-metadata-shell.sh --snapshot ~/lab/meta/00000000000000000000-0000000000.checkpoint ls /; echo "exit status $?"
[2026-11-15 08:39:51,207] ERROR Ignoring control record with type SNAPSHOT_HEADER at offset 0 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:51,209] ERROR Ignoring control record with type KRAFT_VERSION at offset 1 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:51,209] ERROR Ignoring control record with type KRAFT_VOTERS at offset 2 (org.apache.kafka.metadata.util.SnapshotFileReader)
[2026-11-15 08:39:51,211] ERROR Ignoring control record with type SNAPSHOT_FOOTER at offset 9 (org.apache.kafka.metadata.util.SnapshotFileReader)
image
local
exit status 0
```

It opens and exits normally, status 0, with the same root as a real snapshot. The shell waits until it has applied a record past offset 0, and the feature levels at offsets 3 to 8 give it that; `timeout 20` is only a guard. But the image is almost empty: `features` has the levels, and there are no topics, no brokers and no configs. It is a starting point for a new cluster, not a picture of this one. Always pick a real snapshot, or a log segment.

```mistakes
- **Running kafka-metadata-shell.sh with no command in a script.** It starts the interactive shell and waits for input; give the command after the file.
- **Pointing the shell at a running node's directory.** It cannot take the lock and refuses; copy the snapshot first.
- **Opening the zero checkpoint.** It holds only the bootstrap records: the shell opens it, but shows no topics, brokers or configs.
- **Lowering the snapshot interval on a real cluster.** Every snapshot is a full copy of the metadata; the defaults suit almost everyone.
- **Deleting old metadata segments by hand.** The node deletes them itself once a snapshot covers them.
```

## Practice

```quiz
id: ml-snapshot-name
question: "What does `00000000000000000433-0000000002.checkpoint` say about a snapshot?"
options:
  - It holds offsets 433 to 2
  - text: It contains every record before offset 433, and the last of them was written in leader epoch 2
    correct: true
  - It is the 433rd snapshot, of node 2
  - It was written 433 seconds after epoch 2 began
explain: The name is the end offset (exclusive) and the epoch.
```

```quiz
id: ml-change
question: Partition 0 of `orders` has one PARTITION_RECORD and three PARTITION_CHANGE_RECORDs after it. What is its current state?
options:
  - The PARTITION_RECORD
  - The last PARTITION_CHANGE_RECORD alone
  - text: The PARTITION_RECORD with the three changes applied in order
    correct: true
  - Whatever the broker reports
explain: A change record carries only the fields that changed.
```

```quiz
id: ml-when
question: With the defaults, when does a node write a new metadata snapshot?
options:
  - Every minute
  - text: After 20 MiB of new records or one hour, whichever comes first
    correct: true
  - On every topic creation
  - Only when an operator asks
explain: metadata.log.max.record.bytes.between.snapshots and metadata.log.max.snapshot.interval.ms.
```

```quiz
id: ml-lock
question: "`kafka-metadata-shell.sh --snapshot /var/lib/kafka/data/__cluster_metadata-0/<snapshot> ls /` fails with \"Unable to lock /var/lib/kafka/data\". Why?"
options:
  - The snapshot is corrupt
  - text: A running node holds the lock on that data directory, and the shell takes it before reading; copy the snapshot elsewhere
    correct: true
  - The shell needs sudo
  - The shell only reads log segments
explain: The lock keeps two processes from using one directory.
```

```command
id: ml-ls-topics
question: List the topics by name in the snapshot `~/lab/meta/snap.checkpoint` with the metadata shell, as one command that exits on its own.
accept:
  - kafka-metadata-shell.sh --snapshot ~/lab/meta/snap.checkpoint ls /image/topics/byName
  - kafka-metadata-shell.sh -s ~/lab/meta/snap.checkpoint ls /image/topics/byName
  - timeout 60 kafka-metadata-shell.sh --snapshot ~/lab/meta/snap.checkpoint ls /image/topics/byName
pattern: '^(timeout [0-9]+ )?kafka-metadata-shell\.sh (--snapshot|-s) ~/lab/meta/snap\.checkpoint ls /image/topics/byName/?$'
placeholder: kafka-metadata-shell.sh …
```

```task
id: ml-shell
title: Read a partition from a snapshot
goal: |
  The lab's node now takes a snapshot every ten seconds, and the topic `payments` (2 partitions) exists in its newest snapshot. Copy that snapshot into `/home/learner/lab/meta/`, and with the metadata shell, in non-interactive mode, save the registration of partition 1 of `payments` to `/home/learner/lab/meta/payments-1.txt` and the image's provenance to `/home/learner/lab/meta/provenance.txt`.
setup: |
  @include shared/snapshots-on.sh
  kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic payments --partitions 2 >/dev/null 2>&1 || true
  wait_snapshot payments
  rm -rf /home/learner/lab/meta
  mkdir -p /home/learner/lab/meta
folder: /home/learner/lab/meta
hints:
  - "The newest snapshot: `ls /var/lib/kafka/data/__cluster_metadata-0/ | grep -E '^[0-9]{20}-[0-9]{10}[.]checkpoint$' | tail -1`"
  - "The partition is the file `/image/topics/byName/payments/1`; `cat` it."
  - "`/image/provenance` is a file too."
checks:
  - name: payments-1.txt holds a partition registration led by node 1
    run: cat /home/learner/lab/meta/payments-1.txt
    match: 'PartitionRegistration\(replicas=\[1\].*leader=1,.*\)'
  - name: provenance.txt says offset, epoch and time
    run: cat /home/learner/lab/meta/provenance.txt
    match: 'offset [0-9]+, epoch [0-9]+, time .+'
  - name: a snapshot was copied into ~/lab/meta
    run: ls /home/learner/lab/meta | grep -E '^[0-9]{20}-[0-9]{10}[.]checkpoint$' | grep -vc '^00000000000000000000-'
    match: '[1-9][0-9]*'
solution: |
  S=$(ls /var/lib/kafka/data/__cluster_metadata-0/ | grep -E '^[0-9]{20}-[0-9]{10}[.]checkpoint$' | tail -1)
  cp -f /var/lib/kafka/data/__cluster_metadata-0/$S ~/lab/meta/
  timeout 60 kafka-metadata-shell.sh --snapshot ~/lab/meta/$S cat /image/topics/byName/payments/1 > ~/lab/meta/payments-1.txt
  timeout 60 kafka-metadata-shell.sh --snapshot ~/lab/meta/$S cat /image/provenance > ~/lab/meta/provenance.txt
```
