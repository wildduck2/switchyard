---
id: partition-directory
title: A partition's directory
summary: "Every partition a broker holds is one directory under log.dirs, named topic-partition, and everything in it is an ordinary file: the segment that holds the records, its two indexes, the leader epoch checkpoint and the topic ID. Create topics, write records, and read each file, then ask the broker for the same facts with kafka-log-dirs.sh."
minutes: 30
objectives:
  - Find a partition's directory under `log.dirs` and explain its name
  - Name every file in it, `.log`, `.index`, `.timeindex`, `.snapshot`, `.txnindex`, `leader-epoch-checkpoint` and `partition.metadata`, and say what each is for
  - Explain why the index files show 10 MB in `ls -l` and almost nothing in `du`
  - Read the broker's checkpoint files once a topic holds records
  - Read a partition's size and location with `kafka-log-dirs.sh`
sources:
  - title: "Implementation: log"
    url: https://kafka.apache.org/44/implementation/log/
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "LogSegment.java (the source of a segment)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/LogSegment.java
resources:
  - title: "Basic Kafka operations"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
    kind: docs
    note: Where kafka-log-dirs.sh and the other partition tools are used in practice.
---

## One directory per partition

A topic is a name. What the broker stores is its **partitions**, and each partition it holds is one directory in its data directory, the `log.dirs` setting. The lab's node keeps its data in `/var/lib/kafka/data`, the directory [[installing-kafka]] looked at when it held only the metadata log.

Make two topics, one with three partitions and one with one:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic ledger --partitions 3
Created topic ledger.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic journal --partitions 1
Created topic journal.

$ ls /var/lib/kafka/data
__cluster_metadata-0	   ledger-2
cleaner-offset-checkpoint  log-start-offset-checkpoint
journal-0		   meta.properties
ledger-0		   recovery-point-offset-checkpoint
ledger-1		   replication-offset-checkpoint
```

Beside the five partition directories are the node's own files from [[installing-kafka]]: `meta.properties`, the metadata log in `__cluster_metadata-0`, and the four `*-checkpoint` files a later section of this lesson reads. The node runs as `learner`, so listing it needs no `sudo`.

Each directory is named **`topic-partition`**: `ledger-0`, `ledger-1` and `ledger-2` are the three partitions of `ledger`, and `journal-0` the only one of `journal`. The broker made them the moment the controller told it it held those partitions, before any record was written. With several directories in `log.dirs`, each partition lives in exactly one of them, and the broker spreads new partitions over the directories with the fewest.

Because the dash is the separator, the number after the **last** dash is the partition. A topic called `audit-2024` has a partition directory `audit-2024-0`, which is why Kafka reads the name from the right.

Two other suffixes can appear on a partition directory, and both are temporary:

- **`topic-0.<uuid>-delete`**: a deleted partition, renamed at once so the name is free, and removed from disk a little later (after `file.delete.delay.ms`, one minute by default).
- **`topic-0.<uuid>-future`**: a copy being built while a partition moves from one `log.dirs` directory to another. [[reassignment-and-scaling]] moves one.

## The files in a partition

Write three records to `journal` and look inside its directory:

```console runnable
$ printf 'one\ntwo\nthree\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic journal

$ ls -l /var/lib/kafka/data/journal-0
total 12
-rw-r--r-- 1 learner learner 10485760 Nov 14 15:16 00000000000000000000.index
-rw-r--r-- 1 learner learner       93 Nov 14 15:16 00000000000000000000.log
-rw-r--r-- 1 learner learner 10485756 Nov 14 15:16 00000000000000000000.timeindex
-rw-r--r-- 1 learner learner        8 Nov 14 15:16 leader-epoch-checkpoint
-rw-r--r-- 1 learner learner       43 Nov 14 15:16 partition.metadata
```

The console producer prints nothing: with its input coming from a pipe it shows no `>` prompts, and it exits when the input ends. The files are the learner's, so you can read them without `sudo`. Five files:

- **`00000000000000000000.log`**: the **segment**, where the records are. The name is the offset of the first record it holds, its **base offset**, padded to 20 digits so that the files sort in offset order. Three short records take 93 bytes: the record batch's 61-byte header, then the three records, 10, 10 and 12 bytes each with their lengths and offset deltas. The next lesson makes a partition with many segments, and the third reads one record by record.
- **`00000000000000000000.index`**: the **offset index** of that segment, from an offset to a byte position in the `.log`.
- **`00000000000000000000.timeindex`**: the **time index**, from a timestamp to an offset.
- **`leader-epoch-checkpoint`**: which leader epoch started at which offset.
- **`partition.metadata`**: the ID of the topic this partition belongs to.

A segment and its indexes share a name: the three together are one segment. The fourth lesson of this module takes the two indexes apart.

Three more kinds of file show up later in a partition's life:

| File | When it appears | What it holds |
| --- | --- | --- |
| `<offset>.snapshot` | when a segment rolls, and when the broker shuts down cleanly | the **producer state**: the last sequence number each idempotent or transactional producer wrote, so a restarted broker still rejects duplicates |
| `<offset>.txnindex` | when a transaction is aborted | the offset ranges of aborted transactions, so a `read_committed` consumer can skip them |
| `<offset>.log.deleted`, `.cleaned`, `.swap` | briefly, while retention deletes a segment or compaction replaces one | the same files under a temporary name, so a crash midway leaves something the broker can recover from |

The log implementation page puts the naming rule simply: "Each log file is named with the offset of the first message it contains" ([implementation](https://kafka.apache.org/44/implementation/log/)).

## Big index files that take no space

The two index files say they are 10 MB each. They are not using 10 MB:

```console runnable
$ du -k /var/lib/kafka/data/journal-0/*
0	/var/lib/kafka/data/journal-0/00000000000000000000.index
4	/var/lib/kafka/data/journal-0/00000000000000000000.log
0	/var/lib/kafka/data/journal-0/00000000000000000000.timeindex
4	/var/lib/kafka/data/journal-0/leader-epoch-checkpoint
4	/var/lib/kafka/data/journal-0/partition.metadata
```

`du -k` prints kilobytes in use. Both indexes use 0: no index entry has been written yet, since the broker adds one only after every 4 KB of records. The three small files each take one 4 KB block, the smallest piece the file system hands out.

`ls -l` prints a file's length; `du` prints the disk blocks it really uses. The broker sets the length of the active segment's index files to `segment.index.bytes`, 10 MB (10485760) by default, up front, without writing anything, so the files are **sparse**: holes the file system does not store. The time index is 10485756 bytes because its entries are 12 bytes long, and 10485760 is rounded down to a multiple of 12. The broker maps both into memory, and when the segment stops being the active one it trims them to the entries they really hold.

## leader-epoch-checkpoint and partition.metadata

```console runnable
$ cat /var/lib/kafka/data/journal-0/leader-epoch-checkpoint
0
1
0 0

$ cat /var/lib/kafka/data/journal-0/partition.metadata; echo
version: 0
topic_id: vOcdjNs1Scm4oZqBz8J_HQ
```

Your topic ID will differ: the controller makes a new random one each time a topic is created. `partition.metadata` has no newline after the ID, which is why the command adds `; echo`.

`leader-epoch-checkpoint` has the layout of every small checkpoint file in Kafka: a format version (`0`), a number of entries (`1`), then the entries. The one entry, `0 0`, says "leader epoch 0 began at offset 0". The **leader epoch** goes up by one every time the partition gets a new leader. It changes only when leadership changes, so on this single broker it stays at 0 while the broker runs; on a cluster, a follower that comes back after a failure uses this list to find where its copy and the new leader's copy part, and cuts its log there. [[replication-and-isr]] shows it happen.

`partition.metadata` holds the **topic ID**, the same one `kafka-topics.sh --describe` prints as `TopicId`:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic journal | head -1
Topic: journal	TopicId: vOcdjNs1Scm4oZqBz8J_HQ	PartitionCount: 1	ReplicationFactor: 1	Configs: min.insync.replicas=1
```

The IDs match. `Configs: min.insync.replicas=1` is the cluster-wide setting that every topic on this node shows, as [[first-steps]] explained.

The ID is how the broker knows a directory belongs to this `journal` and not to an older topic of the same name that was deleted while the broker was down: on start, a directory whose ID does not match the topic the cluster knows by that name is a **stray**, left over from a deleted topic, and the broker does not serve it.

## The broker's checkpoints, now with a topic

The four files at the top of the data directory now have something to say. `replication-offset-checkpoint` holds each partition's **high watermark**, written every few seconds (`replica.high.watermark.checkpoint.interval.ms`, 5 seconds):

```console runnable
$ cat /var/lib/kafka/data/replication-offset-checkpoint
0
4
journal 0 0
ledger 2 0
ledger 1 0
ledger 0 0
```

Version 0, four entries, then `topic partition offset`. Every line says 0 here, `journal` too, although its high watermark is 3, the offset the next record will get. The file is only rewritten every 5 seconds, and in this run it was read before the broker had written it again since the three records arrived. Read it again a few seconds later and the `journal` line says `journal 0 3`: consumers may read offsets 0 to 2. The file is a periodic copy that lets a restarted broker start from a recent high watermark, never the live value; `kafka-get-offsets.sh` asks the broker for that. The `ledger` partitions are empty and stay at 0. The order of the lines is not meaningful. `recovery-point-offset-checkpoint` is written on the same pattern, but only once a minute (`log.flush.offset.checkpoint.interval.ms`), so it may still say 0 for `journal`.

## kafka-log-dirs.sh

Reading the directory needs a shell on the broker. `kafka-log-dirs.sh` asks the broker the same question over the network:

```console runnable
$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list journal,ledger
Querying brokers for log directories information
Received log directory information from brokers 1
{"brokers":[{"broker":1,"logDirs":[{"partitions":[{"partition":"ledger-1","size":0,"offsetLag":0,"isFuture":false},{"partition":"ledger-2","size":0,"offsetLag":0,"isFuture":false},{"partition":"ledger-0","size":0,"offsetLag":0,"isFuture":false},{"partition":"journal-0","size":93,"offsetLag":0,"isFuture":false}],"error":null,"logDir":"/var/lib/kafka/data"}]}],"version":1}
```

- **`--describe`** is the tool's only action. **`--topic-list`** limits it to these topics; without it, every partition is listed. **`--broker-list 1,2`** would limit it to some brokers.
- The first two lines go to standard output too, so a script that parses the JSON takes the last line: `| tail -1`.
- **`logDir`**: the directory, one entry per directory in `log.dirs`. **`error`** is set when a directory has failed, for example a full or broken disk.
- **`partition`**: the partition, named like its directory. The partitions come in no particular order.
- **`size`**: the bytes of all the partition's segments, here the 93 bytes of `journal-0`'s `.log`. Indexes are not counted.
- **`offsetLag`**: for a `-future` copy, how far it is behind the real one; 0 otherwise.
- **`isFuture`**: whether this is such a copy.
- **`version`**, at the very end: the version of this JSON layout, 1, so a script can tell if it changes.

The tool prints no free space for the directory: to see how full the disk is, run `df` on the broker.

```mistakes
- **Taking the number after the first dash for the partition.** Topic names can contain dashes; the partition is after the last one.
- **Reading `ls -l` sizes of index files as disk use.** The active segment's indexes are sparse; use `du`.
- **Deleting a partition's files by hand to free space.** The broker has them open and mapped; change retention or use `kafka-delete-records.sh` instead.
- **Expecting a `.snapshot` file in a new partition.** Producer snapshots are written when a segment rolls or the broker stops cleanly.
- **Parsing all of `kafka-log-dirs.sh`'s output as JSON.** Its first two lines are text; take the last line.
```

## Practice

```quiz
id: pd-name
question: A broker's data directory holds `payments-eu-7`. What is it?
options:
  - Partition 7 of a topic called `payments`, in the region `eu`
  - text: Partition 7 of the topic `payments-eu`
    correct: true
  - Segment 7 of the topic `payments-eu`
  - The seventh replica of `payments-eu`
explain: The partition number follows the last dash.
```

```quiz
id: pd-base
question: What does the name `00000000000000000000.log` say about the segment?
options:
  - It was the first file the broker created
  - It is empty
  - text: Its first record has offset 0
    correct: true
  - It is the active segment
explain: A segment is named after its base offset, padded to 20 digits.
```

```quiz
id: pd-sparse
question: Why does `ls -l` show the active segment's `.index` as 10485760 bytes when it holds a few entries?
options:
  - The broker writes zeros to it on every append
  - text: Its length is set to `segment.index.bytes` up front, as a sparse file, and trimmed when the segment closes
    correct: true
  - It also holds the records
  - It is a copy of the `.log`
explain: "`du` shows the blocks really used: close to none."
```

```quiz
id: pd-topic-id
question: Which file in a partition's directory holds the ID of the topic it belongs to?
options:
  - leader-epoch-checkpoint
  - text: partition.metadata
    correct: true
  - 00000000000000000000.index
  - meta.properties
explain: The same ID `kafka-topics.sh --describe` prints as TopicId.
```

```task
id: pd-topic-id-task
title: The topic ID, from disk
goal: |
  Read the ID of the topic `journal` from its partition's directory, not from a Kafka tool, and write only the ID to `/home/learner/lab/log-on-disk/journal-id.txt`.
setup: |
  mkdir -p /home/learner/lab/log-on-disk
  rm -f /home/learner/lab/log-on-disk/journal-id.txt
  t=journal
  opts="--partitions 1"
  @include shared/fresh-topic.sh
hints:
  - The file is `/var/lib/kafka/data/journal-0/partition.metadata`.
  - "`sed -n 's/^topic_id: //p'` prints what follows `topic_id: `."
checks:
  - name: journal-id.txt holds the ID kafka-topics.sh reports
    run: |
      a=$(cat /home/learner/lab/log-on-disk/journal-id.txt 2>/dev/null)
      b=$(kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic journal 2>/dev/null | head -1 | sed 's/.*TopicId: \([^[:space:]]*\).*/\1/')
      [ -n "$a" ] && [ "$a" = "$b" ] && echo same || echo "file: $a, topic: $b"
    expect: same
solution: |
  sed -n 's/^topic_id: //p' /var/lib/kafka/data/journal-0/partition.metadata > ~/lab/log-on-disk/journal-id.txt
```

```task
id: pd-four-dirs
title: Four partitions, one with data
goal: |
  Create the topic `inventory` with 4 partitions, and write one record, `bolt`, to partition 3 only. Its directory then holds a non-empty segment, and the other three partitions stay empty.
setup: |
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic inventory >/dev/null 2>&1
  timeout 60 sh -c "while kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx inventory; do sleep 1; done"
hints:
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic inventory --partitions 4`"
  - "kcat writes to one partition with `-p`: `echo bolt | kcat -b localhost:9092 -P -t inventory -p 3`."
checks:
  - name: four partition directories
    run: ls /var/lib/kafka/data | grep -cE '^inventory-[0-9]+$'
    expect: "4"
    within: 20
  - name: only inventory-3 holds records
    run: |
      for p in 0 1 2 3; do
        if [ -s /var/lib/kafka/data/inventory-$p/00000000000000000000.log ]; then echo "$p data"; else echo "$p empty"; fi
      done
    expect: |
      0 empty
      1 empty
      2 empty
      3 data
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic inventory --partitions 4
  echo bolt | kcat -b localhost:9092 -P -t inventory -p 3
```
