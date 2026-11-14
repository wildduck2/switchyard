---
id: files-on-disk
title: The files on disk
summary: "A Kafka data directory is plain files: meta.properties with the node's identity, one folder per partition, the metadata log in __cluster_metadata-0, and a handful of checkpoint files where the broker records how far each partition is safe. Read each of them on node 7 and on the lab's node, and decode the bootstrap records formatting wrote."
minutes: 35
objectives:
  - Read `meta.properties` and say what each of its fields is for
  - "Name the files in `__cluster_metadata-0`: the log segment and its indexes, `quorum-state`, `leader-epoch-checkpoint`, `partition.metadata` and the checkpoints"
  - Explain the zero checkpoint and the snapshots that follow it
  - Read the four offset checkpoint files at the top of a data directory
  - Decode the bootstrap records with `kafka-dump-log.sh --cluster-metadata-decoder`
sources:
  - title: "KRaft: metadata log and debugging tools"
    url: https://kafka.apache.org/44/operations/kraft/
  - title: "KIP-1170: Unify cluster metadata bootstrapping"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1170%3A+Unify+cluster+metadata+bootstrapping
  - title: "Broker configs: metadata.log.max.snapshot.interval.ms"
    url: https://kafka.apache.org/44/configuration/broker-configs/
---

## Node 7's data directory

The sandbox empties `~/lab` when a lesson starts, so first build node 7 again, as the last two lessons did: write its config, format it, start it, wait until it has started, stop it, and wait until it has stopped.

```sh runnable
mkdir -p ~/lab/n7
cat > ~/lab/n7/server.properties <<'EOF'
process.roles=broker,controller
node.id=7
listeners=PLAINTEXT://localhost:9492,CONTROLLER://localhost:9493
advertised.listeners=PLAINTEXT://localhost:9492,CONTROLLER://localhost:9493
listener.security.protocol.map=PLAINTEXT:PLAINTEXT,CONTROLLER:PLAINTEXT
controller.listener.names=CONTROLLER
inter.broker.listener.name=PLAINTEXT
controller.quorum.bootstrap.servers=localhost:9493
log.dirs=/home/learner/lab/n7/data
offsets.topic.replication.factor=1
transaction.state.log.replication.factor=1
transaction.state.log.min.isr=1
share.coordinator.state.topic.replication.factor=1
share.coordinator.state.topic.min.isr=1
EOF
kafka-storage.sh format --standalone -t "$(kafka-storage.sh random-uuid)" -c ~/lab/n7/server.properties
KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" LOG_DIR=$HOME/lab/n7/logs kafka-server-start.sh -daemon $HOME/lab/n7/server.properties
timeout 90 sh -c 'until grep -q "Kafka Server started" $HOME/lab/n7/logs/server.log 2>/dev/null; do sleep 1; done'
kafka-server-stop.sh --node-id=7
timeout 60 sh -c 'while pgrep -f "lab/[n]7/server.properties" >/dev/null; do sleep 1; done' && echo stopped
```

Everything Kafka stores lives under `log.dirs`, and it is all ordinary files:

```console runnable
$ ls -la ~/lab/n7/data
total 28
drwxr-xr-x 3 learner learner 4096 Nov 14 15:06 .
drwxr-xr-x 4 learner learner 4096 Nov 14 15:06 ..
-rw-r--r-- 1 learner learner   30 Nov 14 15:06 .kafka_cleanshutdown
drwxr-xr-x 2 learner learner 4096 Nov 14 15:06 __cluster_metadata-0
-rw-r--r-- 1 learner learner    0 Nov 14 15:06 cleaner-offset-checkpoint
-rw-r--r-- 1 learner learner    4 Nov 14 15:06 log-start-offset-checkpoint
-rw-r--r-- 1 learner learner  122 Nov 14 15:06 meta.properties
-rw-r--r-- 1 learner learner    4 Nov 14 15:06 recovery-point-offset-checkpoint
-rw-r--r-- 1 learner learner    0 Nov 14 15:06 replication-offset-checkpoint
```

- **`meta.properties`**: who this directory belongs to, written by `format`.
- **`.kafka_cleanshutdown`**: a small marker the broker writes at the end of a clean shutdown. When the next start finds it, the broker knows its logs were closed properly and need not be checked for damage; a node killed with `kill -9` leaves none, and its next start recovers the logs.
- **`__cluster_metadata-0`**: partition 0 of the metadata topic, the KRaft log.
- **The four `*-checkpoint` files**: the broker's bookkeeping for ordinary topics, below. Two hold 4 bytes and two are empty: with no topics there is nothing to record, and only two have had their empty header written yet.
- There is no `.lock` here. A running node creates a `.lock` file in each data directory and holds a lock on it, so a second process pointed at the same directory fails at once instead of corrupting it; node 7 is stopped, and a clean stop deletes the file. `ls -la /var/lib/kafka/data` on the running lab node shows one.
- There is no `bootstrap.checkpoint` either, the file older versions wrote at format time; in 4.4 its records went into the metadata log's zero checkpoint, below.
- Every topic partition the broker holds will be another folder here, named `topic-partition`, such as `orders-0`. Node 7 has no topics yet; the next module creates them on the lab's node, and the log-on-disk module at the end of this part reads their folders.

## meta.properties

```console runnable
$ cat ~/lab/n7/data/meta.properties
#
#Sat Nov 14 15:06:56 UTC 2026
cluster.id=zXkAPl0dRSux8hzwHQK5OQ
directory.id=6oiZKFCJR_K41ScEBJ3Ygw
node.id=7
version=1
```

The first two lines are comments Java's `Properties` writer adds: an empty one, then the time the file was written. Then:

- **`cluster.id`**: the cluster this directory belongs to. At start the node checks it against the cluster it joins, so a disk moved to the wrong cluster is refused.
- **`node.id`**: must equal `node.id` in the config. Changing the config's `node.id` without reformatting makes the node refuse to start, which the exam asks you to repair.
- **`directory.id`**: a random ID for this one directory. With several `log.dirs`, each has its own, and the controller tracks which partition lives on which directory. A controller's directory ID is also part of its identity in the quorum, so a wiped and reformatted controller is recognised as new.
- **`version=1`**: the format of this file; 1 is KRaft's.

The lab's node has the same file. On a real server the data directory belongs to a service user such as `kafka`, and reading it takes `sudo`, as below. On this lab the node runs as the learner and the directory is the learner's, so plain `cat /var/lib/kafka/data/meta.properties` works too:

```console runnable
$ cat /var/lib/kafka/data/meta.properties
#
#Sat Nov 14 14:40:53 UTC 2026
cluster.id=wZqzTJE7VMObpSxohC4XlA
directory.id=fXB_1R2MRNiqRvymy_2M5w
node.id=1
version=1
```

`wZqzTJE7VMObpSxohC4XlA` is the lab's fixed cluster ID, the one the add-on formats the node with, and node 1 is the lab's node. Its `directory.id` comes back in the last lesson of this module, in the quorum's voter list.

## The metadata log: __cluster_metadata-0

```console runnable
$ ls -l ~/lab/n7/data/__cluster_metadata-0
total 24
-r-------- 1 learner learner      494 Nov 14 15:06 00000000000000000000-0000000000.checkpoint
-rw-r--r-- 1 learner learner 10485760 Nov 14 15:06 00000000000000000000.index
-rw-r--r-- 1 learner learner     1438 Nov 14 15:06 00000000000000000000.log
-rw-r--r-- 1 learner learner 10485756 Nov 14 15:06 00000000000000000000.timeindex
-rw-r--r-- 1 learner learner       10 Nov 14 15:06 00000000000000000018.snapshot
-rw-r--r-- 1 learner learner        8 Nov 14 15:06 leader-epoch-checkpoint
-rw-r--r-- 1 learner learner       43 Nov 14 15:06 partition.metadata
-rw-r--r-- 1 learner learner      104 Nov 14 15:06 quorum-state
```

The metadata log is stored like any Kafka partition, which is the point of KRaft: the cluster's metadata is a Kafka log.

- **`00000000000000000000.log`**: a **segment**, the file records are appended to, here 1438 bytes after one start. The name is the offset of its first record, padded to 20 digits; when it grows big enough, a new segment starts, named after its first offset.
- **`.index`** and **`.timeindex`**: indexes into the segment, from offset to file position and from time to offset, so a read can jump to the right place. Kafka preallocates them at 10 MB (10485760 bytes) for the active segment; the time index shows 10485756, the largest multiple of its 12-byte entries that fits. They stay that size here even after the clean stop, and are cut to their real size when the log rolls to a new segment. They are sparse files, mostly unwritten, which is why `total 24`, the disk blocks the folder really uses in KiB, is so small next to two 10 MB files. The log-on-disk module at the end of this part takes segments and indexes apart.
- **`00000000000000000000-0000000000.checkpoint`**: the **zero checkpoint**, named `offset-epoch`, here offset 0 in epoch 0. In 4.4 `format` writes it with every bootstrap record (KIP-1170): the starting feature levels, the voters, and any SCRAM users from `--add-scram` ([KIP-1170](https://cwiki.apache.org/confluence/display/KAFKA/KIP-1170%3A+Unify+cluster+metadata+bootstrapping)). It is the snapshot the cluster's history starts from. Its mode `-r--------` means read-only, even for its owner: a finished snapshot never changes.
- **`00000000000000000018.snapshot`**: despite the name, not a metadata snapshot (those end in `.checkpoint`). It is the log's **producer state** snapshot, which every Kafka partition writes, here at offset 18, the end of the log when the node stopped: the producer IDs and sequence numbers that idempotent producers rely on, which the producers part of the course covers. No producer writes to the metadata log, so it holds only a 10-byte header.
- **`quorum-state`**: this node's Raft state, a JSON file: who it last saw as leader, in which epoch, and whom it voted for.
- **`leader-epoch-checkpoint`**: which leader epoch began at which offset, so after a leader change a follower knows where its copy may differ.
- **`partition.metadata`**: the topic ID of this partition, a UUID that stays the same if the topic is deleted and a new one with the same name is created.

```console runnable
$ cat ~/lab/n7/data/__cluster_metadata-0/quorum-state; echo
{"leaderId":7,"leaderEpoch":1,"votedId":-1,"votedDirectoryId":"AAAAAAAAAAAAAAAAAAAAAA","data_version":1}

$ cat ~/lab/n7/data/__cluster_metadata-0/leader-epoch-checkpoint
0
1
1 0

$ cat ~/lab/n7/data/__cluster_metadata-0/partition.metadata; echo
version: 0
topic_id: AAAAAAAAAAAAAAAAAAAAAQ
```

`quorum-state` says node 7 is the leader of epoch 1: it is the only voter, so it leads. `votedId -1` and a `votedDirectoryId` of all zeros (an all-zero UUID prints as a row of `A`s) mean no vote is recorded, and `data_version 1` is the version of the file's own format. The `echo` adds the newline the file lacks. `leader-epoch-checkpoint` has the layout of all of Kafka's small checkpoint files: a format version (0), a count of entries (1), then the entries, here "epoch 1 started at offset 0". `partition.metadata` gives its format version and the metadata topic's ID, `AAAAAAAAAAAAAAAAAAAAAQ`, a fixed well-known UUID (the number 1), the same in every cluster.

### Snapshots

The metadata log grows with every change. A controller does not replay it from the start on every boot: it writes a **snapshot**, the whole metadata state at an offset, as another `offset-epoch.checkpoint` file, and old segments before it can be deleted. A new snapshot is written after `metadata.log.max.record.bytes.between.snapshots` bytes of new records (20 MB by default) or after `metadata.log.max.snapshot.interval.ms` (one hour), whichever comes first. The lab's node:

```console runnable
$ ls /var/lib/kafka/data/__cluster_metadata-0 | grep checkpoint$
00000000000000000000-0000000000.checkpoint
leader-epoch-checkpoint
```

It has only the zero checkpoint: it has run for minutes, not an hour, and written far less than 20 MB of metadata, so it has taken no snapshot yet. The second line is not a snapshot; the `grep` catches `leader-epoch-checkpoint` because its name also ends in `checkpoint`.

The docs point out a catch: the zero checkpoint "does not contain cluster metadata" in the sense of topics and brokers, only the bootstrap records, so to inspect a cluster's state open a later snapshot ([KRaft](https://kafka.apache.org/44/operations/kraft/)). The KRaft module in Part 5 does that with `kafka-metadata-shell.sh`.

## Decoding the bootstrap records

`kafka-dump-log.sh` prints what is inside a segment or a snapshot. `--cluster-metadata-decoder` tells it the records are metadata records and decodes them:

```console runnable
$ kafka-dump-log.sh --cluster-metadata-decoder --files ~/lab/n7/data/__cluster_metadata-0/00000000000000000000-0000000000.checkpoint | cut -c1-150
Dumping /home/learner/lab/n7/data/__cluster_metadata-0/00000000000000000000-0000000000.checkpoint
Snapshot end offset: 0, epoch: 0
baseOffset: 0 lastOffset: 2 count: 3 baseSequence: -1 lastSequence: -1 producerId: -1 producerEpoch: -1 partitionLeaderEpoch: 0 isTransactional: false
| offset: 0 CreateTime: 1794668816249 keySize: 4 valueSize: 11 sequence: -1 headerKeys: [] SnapshotHeader {"version":0,"lastContainedLogTimestamp":179
| offset: 1 CreateTime: 1794668816249 keySize: 4 valueSize: 5 sequence: -1 headerKeys: [] KRaftVersion {"version":0,"kRaftVersion":1}
| offset: 2 CreateTime: 1794668816249 keySize: 4 valueSize: 55 sequence: -1 headerKeys: [] KRaftVoters {"version":0,"voters":[{"voterId":7,"voterDirec
baseOffset: 3 lastOffset: 8 count: 6 baseSequence: -1 lastSequence: -1 producerId: -1 producerEpoch: -1 partitionLeaderEpoch: 0 isTransactional: false
| offset: 3 CreateTime: 1794668816264 keySize: -1 valueSize: 23 sequence: -1 headerKeys: [] payload: {"type":"FEATURE_LEVEL_RECORD","version":0,"data"
| offset: 4 CreateTime: 1794668816264 keySize: -1 valueSize: 39 sequence: -1 headerKeys: [] payload: {"type":"FEATURE_LEVEL_RECORD","version":0,"data"
| offset: 5 CreateTime: 1794668816264 keySize: -1 valueSize: 20 sequence: -1 headerKeys: [] payload: {"type":"FEATURE_LEVEL_RECORD","version":0,"data"
| offset: 6 CreateTime: 1794668816264 keySize: -1 valueSize: 20 sequence: -1 headerKeys: [] payload: {"type":"FEATURE_LEVEL_RECORD","version":0,"data"
| offset: 7 CreateTime: 1794668816264 keySize: -1 valueSize: 22 sequence: -1 headerKeys: [] payload: {"type":"FEATURE_LEVEL_RECORD","version":0,"data"
| offset: 8 CreateTime: 1794668816264 keySize: -1 valueSize: 26 sequence: -1 headerKeys: [] payload: {"type":"FEATURE_LEVEL_RECORD","version":0,"data"
baseOffset: 9 lastOffset: 9 count: 1 baseSequence: -1 lastSequence: -1 producerId: -1 producerEpoch: -1 partitionLeaderEpoch: 0 isTransactional: false
| offset: 9 CreateTime: 1794668816265 keySize: 4 valueSize: 3 sequence: -1 headerKeys: [] SnapshotFooter {"version":0}
```

`cut -c1-150` keeps each line to 150 characters, so the long JSON lines end mid-way; the task below saves them whole. `Dumping` names the file, and `Snapshot end offset: 0, epoch: 0` is the offset and epoch in its name. Records travel in **batches**. Each `baseOffset ... lastOffset ... count` line is a batch header, and each `| offset:` line a record in it. There are three batches, ten records, offsets 0 to 9:

- The first batch holds **control records**, Raft's own: `SnapshotHeader` opens the snapshot, `KRaftVersion` says the quorum is at `kraft.version` 1 (dynamic), and `KRaftVoters` lists the voters, here only node 7 with its directory ID and its controller endpoint. That last one is what `--standalone` wrote.
- The second batch holds **metadata records**, each a JSON `payload` with a `type`: six `FEATURE_LEVEL_RECORD`s, the six features formatting printed in its `Bootstrap metadata:` line, each with its starting level. `kraft.version` is not among them: it lives in the `KRaftVersion` control record.
- The third batch holds one control record, `SnapshotFooter`, which closes the snapshot. A snapshot without its footer is incomplete.
- On each record, `CreateTime` is when it was written, in Unix milliseconds (1794668816249 is 15:06:56 UTC on the day of this capture, the moment of formatting). `keySize: 4` on the control records is their small key, which says what kind of control record each is; `keySize: -1` on the metadata records means no key. `producerId: -1` and `isTransactional: false` say no producer or transaction wrote them; those fields matter for ordinary topics.

To see only the feature levels:

```console runnable
$ kafka-dump-log.sh --cluster-metadata-decoder --files ~/lab/n7/data/__cluster_metadata-0/00000000000000000000-0000000000.checkpoint | grep -o '"name":"[a-z.]*","featureLevel":[0-9]*'
"name":"metadata.version","featureLevel":33
"name":"eligible.leader.replicas.version","featureLevel":1
"name":"group.version","featureLevel":1
"name":"share.version","featureLevel":2
"name":"streams.version","featureLevel":1
"name":"transaction.version","featureLevel":2
```

`grep -o` prints only the part of each line that matches, the feature's name and level. `metadata.version` is stored as a number, its **feature level**, here 33; tools print it as a name, and 33 is the `4.4-IV2` formatting reported.

## The offset checkpoints

The four files at the top of the data directory are the broker's checkpoints for ordinary topics, one line per partition:

| File | What it records per partition |
| --- | --- |
| `recovery-point-offset-checkpoint` | the offset up to which the log is safely flushed to disk; after a crash, only what follows is checked |
| `replication-offset-checkpoint` | the **high watermark**: the last offset copied to enough replicas, the end of what consumers may read |
| `log-start-offset-checkpoint` | the first offset still kept, after retention or `kafka-delete-records.sh` removed older records |
| `cleaner-offset-checkpoint` | how far log compaction has cleaned a compacted topic |

```console runnable
$ cat ~/lab/n7/data/recovery-point-offset-checkpoint
0
0
```

Version 0, zero entries: node 7 has no topics. `log-start-offset-checkpoint` holds the same two lines; `replication-offset-checkpoint` and `cleaner-offset-checkpoint` are still empty files, which the broker reads as no entries. The metadata partition is not in these files; KRaft tracks it itself. Once a topic exists, each line reads `topic partition offset`, for example `orders 0 1500`. Later modules come back to each file: the high watermark with replication, the log start offset with retention, the cleaner offset with compaction.

```mistakes
- **Copying a data directory to another node as is.** Its `meta.properties` carries the old node's `node.id` and `directory.id`; the new node refuses it or is confused with the old one.
- **Deleting `.lock` to start a second node on the same directory.** The lock is there to stop two writers; give each node its own directory.
- **Reading the zero checkpoint to find topics.** It holds only bootstrap records; read a later snapshot.
- **Taking the 10 MB `.index` files for data.** They are preallocated, sparse, and cut to size when the log rolls to a new segment.
- **Taking `00000000000000000018.snapshot` for a metadata snapshot.** It is the producer state; metadata snapshots end in `.checkpoint`.
- **Editing checkpoint files by hand.** The broker rewrites them; use the tools that move offsets.
```

## Practice

```quiz
id: fd-meta
question: Which file says which cluster a data directory belongs to?
options:
  - quorum-state
  - text: meta.properties
    correct: true
  - partition.metadata
  - recovery-point-offset-checkpoint
explain: "It holds cluster.id, node.id, directory.id and version."
```

```quiz
id: fd-zero
question: What does `00000000000000000000-0000000000.checkpoint` in `__cluster_metadata-0` hold in Kafka 4.4?
options:
  - Every topic and partition
  - The first segment of the metadata log
  - text: The bootstrap records formatting wrote, such as feature levels and the voters
    correct: true
  - The consumer offsets
explain: KIP-1170 moved the bootstrap records into this zero checkpoint.
```

```quiz
id: fd-hw
question: Which checkpoint file holds each partition's high watermark?
options:
  - recovery-point-offset-checkpoint
  - text: replication-offset-checkpoint
    correct: true
  - log-start-offset-checkpoint
  - cleaner-offset-checkpoint
explain: The high watermark is the last offset copied to enough replicas.
```

```quiz
id: fd-snapshot
question: Why does a controller write snapshots of the metadata log?
options:
  - To back it up to another machine
  - text: So it need not replay the whole log at start, and older segments can be deleted
    correct: true
  - To compress the log
  - Because brokers cannot read the log
explain: By default after 20 MB of new records or one hour.
```

```task
id: fd-cluster-id
title: The lab's cluster ID, from disk
goal: |
  Read the cluster ID of the lab's node from its `meta.properties` in `/var/lib/kafka/data`, and write only the ID to `/home/learner/lab/cluster-id.txt`.
setup: mkdir -p /home/learner/lab && rm -f /home/learner/lab/cluster-id.txt
hints:
  - "`sed -n 's/^cluster.id=//p' /var/lib/kafka/data/meta.properties` prints the value after `cluster.id=`."
checks:
  - name: cluster-id.txt matches what the running node reports
    run: |
      a=$(cat /home/learner/lab/cluster-id.txt)
      b=$(kafka-cluster.sh cluster-id --bootstrap-server localhost:9092 2>/dev/null | sed -n 's/^Cluster ID: //p')
      [ -n "$a" ] && [ "$a" = "$b" ] && echo same || echo "file: $a, node: $b"
    expect: same
solution: |
  sed -n 's/^cluster.id=//p' /var/lib/kafka/data/meta.properties > ~/lab/cluster-id.txt
```

```task
id: fd-bootstrap
title: Decode the bootstrap records
goal: |
  Node 7 has been built, started once and stopped again; its config is `/home/learner/lab/n7/server.properties`, but this time its data lives outside `~/lab`, in `/var/lib/klab/n7/data`. Decode node 7's zero checkpoint with `kafka-dump-log.sh` and its metadata decoder, and save the whole output to `/home/learner/lab/n7/bootstrap.txt`.
setup: |
  @include shared/n7-reset.sh
  @include shared/n7-config.sh
  @include shared/n7-format.sh
  @include shared/n7-run-once.sh
hints:
  - The file is `/var/lib/klab/n7/data/__cluster_metadata-0/00000000000000000000-0000000000.checkpoint`.
  - "`kafka-dump-log.sh --cluster-metadata-decoder --files <file> > ~/lab/n7/bootstrap.txt`"
checks:
  - name: it decoded the metadata.version feature level
    run: grep -q '"name":"metadata.version"' /home/learner/lab/n7/bootstrap.txt && echo found
    expect: found
  - name: it decoded the voters, with node 7 the only one
    run: grep -o '"voterId":[0-9]*' /home/learner/lab/n7/bootstrap.txt | sort -u
    expect: '"voterId":7'
solution: |
  kafka-dump-log.sh --cluster-metadata-decoder --files /var/lib/klab/n7/data/__cluster_metadata-0/00000000000000000000-0000000000.checkpoint > ~/lab/n7/bootstrap.txt
```
