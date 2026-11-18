---
id: how-tiered-storage-works
title: How tiered storage works
summary: "Tiered storage (KIP-405, production-ready since Kafka 3.9) gives each partition two tiers: the broker's disk for recent segments and an object store for the rest. The broker's RemoteLogManager uploads closed segments through a RemoteStorageManager plugin, records them through a RemoteLogMetadataManager in the internal topic __remote_log_metadata, and deletes local copies once local retention allows. Turn it on in the lab with Kafka's own test plugin, LocalTieredStorage, watch segments upload and leave the broker's disk, read offset 0 back from the remote tier, and learn the two retentions, the tiered offsets and the limits."
minutes: 40
objectives:
  - Explain why tiered storage exists, from KIP-405's motivation
  - Name the RemoteLogManager, the RemoteStorageManager and the RemoteLogMetadataManager, say what each does, and say what LocalTieredStorage is and why it is not for production
  - Turn tiered storage on for the lab's node and create a tiered topic
  - Watch a segment upload to the remote tier and its local copy go, and read offset 0 back from the remote tier
  - Tell `local.retention.*` from `retention.*`, and read `earliest`, `earliest-local`, `latest-tiered` and `earliest-pending-upload` on a tiered topic
  - List the limits of tiered storage in 4.4, and what KIP-950, KIP-956, KIP-1241 and the 4.3.2 and 4.4.0 fixes changed
sources:
  - title: "Operations: tiered storage"
    url: https://kafka.apache.org/44/operations/tiered-storage/
  - title: "KIP-405: Kafka Tiered Storage"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-405%3A+Kafka+Tiered+Storage
  - title: "Tiered storage configs"
    url: https://kafka.apache.org/44/configuration/tiered-storage-configs/
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "KIP-950: Tiered Storage Disablement"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-950%3A++Tiered+Storage+Disablement
  - title: "KIP-956: Tiered Storage Quotas"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-956+Tiered+Storage+Quotas
  - title: "Kafka 3.9.0 release notes (KAFKA-15132, tiered storage disablement; KAFKA-15265, remote copy and fetch quotas)"
    url: https://archive.apache.org/dist/kafka/3.9.0/RELEASE_NOTES.html
  - title: "Kafka 4.3.2 release notes"
    url: https://downloads.apache.org/kafka/4.3.2/RELEASE_NOTES.html
  - title: "KIP-1241: Reduce tiered storage redundancy with delayed upload"
    url: https://cwiki.apache.org/confluence/spaces/KAFKA/pages/399278595/KIP-1241+Reduce+tiered+storage+redundancy+with+delayed+upload
  - title: "LocalTieredStorage.java (in the storage test fixtures)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/storage/src/testFixtures/java/org/apache/kafka/server/log/remote/storage/LocalTieredStorage.java
  - title: "RemoteLogManager.java (the copy task)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/storage/src/main/java/org/apache/kafka/server/log/remote/storage/RemoteLogManager.java
  - title: "UnifiedLog.java (fetchOffsetByTimestamp, deletableSegments)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/storage/src/main/java/org/apache/kafka/storage/internals/log/UnifiedLog.java
resources:
  - title: "KAFKA-20732: tiered size retention deleting in-retention data after a leader election"
    url: https://issues.apache.org/jira/browse/KAFKA-20732
    kind: reference
    note: The tiered-storage data-loss bug fixed in 4.3.2 and 4.4.0, with a clear write-up of the race.
---

## Why two tiers

A Kafka partition is a log on the broker's disk, and the "Retention in depth" lesson showed that keeping it longer means more disk on every replica. KIP-405 lists what that costs ([KIP-405](https://cwiki.apache.org/confluence/display/KAFKA/KIP-405%3A+Kafka+Tiered+Storage)):

- **Storage grows with brokers.** More retention means more brokers, which brings CPU and memory nobody needed.
- **Recovery grows with data.** Replacing a broker or moving a partition copies all of its local data over the network first.
- **Big local disks are scarce and dear** in the cloud.
- **Long history gets copied out** to HDFS or S3 by separate pipelines, read by separate code.

And the reads are lopsided. The operations page: "Kafka data is mostly consumed in a streaming fashion using tail reads. Tail reads leverage OS's page cache to serve the data instead of disk reads. Older data is typically read from the disk for backfill or failure recovery purposes and is infrequent" ([tiered storage](https://kafka.apache.org/44/operations/tiered-storage/)).

So tiered storage splits each partition in two. "The local tier is the same as the current Kafka that uses the local disks on the Kafka brokers to store the log segments. The new remote tier uses external storage systems, such as HDFS or S3, to store the completed log segments." Local retention can drop to hours while the topic as a whole keeps days or months in the remote tier, which is cheap, elastic, and nobody's disk to fill.

It is the same topic, with the same offsets and the same clients. A consumer that asks for offset 0 of a tiered topic gets it; the broker fetches it from the remote tier. Producers notice nothing. This lesson shows exactly that on the lab's node.

KIP-405 was a long project; its page records it as merged and production-ready since **Kafka 3.9**, and the operations page links the "Kafka Tiered Storage GA Release Notes".

## The moving parts

```
 producers --> leader broker ------------------------------------------------+
               | partition orders-0, local tier (log.dirs)                   |
               |   segment 0 | segment 1024 | segment 2048 | active segment  |
               |        |                                                    |
               |   RemoteLogManager --copy/fetch/delete--> RemoteStorageManager plugin --> S3, GCS, Azure, HDFS
               |        |                                                    |
               |        +--segment events--> RemoteLogMetadataManager ---> __remote_log_metadata
               +-------------------------------------------------------------+
```

The leader's RemoteLogManager copies closed segments through the RemoteStorageManager plugin to the object store, and records each copy through the RemoteLogMetadataManager.

| Part | What it does | Who provides it |
| --- | --- | --- |
| **RemoteLogManager (RLM)** | a broker component: on the leader, copies eligible segments and deletes expired remote ones; on every replica, serves reads of remote data | Kafka; internal, not a plugin |
| **RemoteStorageManager (RSM)** | the interface to the object store: copy a segment and its indexes, fetch a byte range or an index, delete a segment | a plugin; Kafka ships no production implementation |
| **RemoteLogMetadataManager (RLMM)** | the list of remote segments, with "strongly consistent semantics" | Kafka ships one, `TopicBasedRemoteLogMetadataManager`, which keeps it in `__remote_log_metadata`; replaceable |

The **RSM** has five methods in KIP-405: `copyLogSegmentData`, `fetchLogSegment` (from a start position, or between two), `fetchIndex` (offset, timestamp, producer snapshot, transaction or leader-epoch index), and `deleteLogSegmentData`. "Copying and Deleting APIs are expected to be idempotent", because the RLM retries.

The **RLMM** keeps, for each remote segment, which partition it belongs to, its offsets and leader epochs, its size and its state. The default puts this in an internal topic, **`__remote_log_metadata`**, "an internal non compact topic" in KIP-405's words, with 50 partitions and replication factor 3 by default (`remote.log.metadata.topic.num.partitions`, `remote.log.metadata.topic.replication.factor`), and unlimited retention (`remote.log.metadata.topic.retention.ms=-1`; the configs page says it "should be more than the maximum retention period of any topic enabled with tiered storage"). Each user partition maps to one metadata partition by a hash of its topic id and partition number, and every broker consumes the metadata partitions for the partitions it hosts. The object store itself is never listed to find segments: the metadata topic is the source of truth.

## LocalTieredStorage, the lab's remote tier

Kafka ships the interfaces, not a plugin for S3 or any other store. Its own tests use one that writes to a folder: **`org.apache.kafka.server.log.remote.storage.LocalTieredStorage`**. Its source describes it as "An implementation of RemoteStorageManager which relies on the local file system to store offloaded log segments", and limits it: its scope "should be limited to a test or well-defined self-contained use-case" ([LocalTieredStorage.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/storage/src/testFixtures/java/org/apache/kafka/server/log/remote/storage/LocalTieredStorage.java)). The operations page's quick start uses it for the same reason this course does: to see tiered storage work without an object store.

It lives in the storage module's **test fixtures**, not in the release's `libs/`. The docs build the jar from source with `./gradlew clean :storage:testFixturesJar`; Apache also publishes it to Maven Central as `kafka-storage-4.4.0-test-fixtures.jar`, and the lab's kafka add-on put that file in a folder of its own:

```console runnable
$ ls /opt/kafka/libs-test
kafka-storage-4.4.0-test-fixtures.jar

$ ls /opt/kafka/libs | grep -E '^kafka-storage'
kafka-storage-4.4.0.jar
kafka-storage-api-4.4.0.jar
```

- **`/opt/kafka/libs-test`** holds only the test jar, so the broker loads it for the plugin alone, never on its own classpath.
- **`kafka-storage-api`** in `libs/` holds the `RemoteStorageManager` and `RemoteLogMetadataManager` interfaces; **`kafka-storage`** holds the broker's log code and the topic-based metadata manager. Neither holds a RemoteStorageManager that stores segments anywhere.

Never run `LocalTieredStorage` in production. Its "remote" tier is a folder, here on the same disk as the broker's data: it frees no disk, and it is lost with the machine. A production cluster loads a plugin for an object store, such as Aiven's open-source `tiered-storage-for-apache-kafka`, which the last lesson of this module reads.

## Turn it on

`remote.log.storage.system.enable` is read-only, like the retention check in [[the-log-on-disk]]: the broker reads it at start. So stop the lab's node, add the settings to its file, make the folder for the remote tier, and start the node again. The sandbox puts the file back and empties `/var/lib/klab` when it resets, so every lesson and task that uses tiered storage turns it on again.

```sh runnable
kafka-server-stop.sh --node-id=1
w=0; until ! pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
cat >> /etc/kafka/server.properties <<'EOF'
remote.log.storage.system.enable=true
remote.log.metadata.manager.listener.name=PLAINTEXT
remote.log.storage.manager.class.name=org.apache.kafka.server.log.remote.storage.LocalTieredStorage
remote.log.storage.manager.class.path=/opt/kafka/libs-test/*
remote.log.storage.manager.impl.prefix=rsm.config.
remote.log.metadata.manager.impl.prefix=rlmm.config.
rsm.config.dir=/var/lib/klab/remote
rlmm.config.remote.log.metadata.topic.replication.factor=1
rlmm.config.remote.log.metadata.topic.min.isr=1
log.retention.check.interval.ms=1000
remote.log.manager.task.interval.ms=1000
EOF
mkdir -p /var/lib/klab/remote
/usr/local/lib/sandbox/start.d/kafka
w=0; until kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -qx __remote_log_metadata || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
```

- **`kafka-server-stop.sh --node-id=1`** and the **`until ! pgrep ...`** loop stop the node and wait until its process is gone, as in [[installing-kafka]]. The loop gives up after 60 tries, so a node that never stops cannot hang the terminal. The `[.]` matches the dot in `kafka.Kafka` but not the pattern's own text, so no command that merely contains the pattern is mistaken for the node.
- **`cat >> ... <<'EOF'`** appends the lines up to `EOF` to the node's file; the quotes around `'EOF'` make the shell copy them exactly as written.
- The first line switches the feature on; the next five name the metadata manager's listener and the plugin, its jar folder and the two prefixes; `rsm.config.dir` is where `LocalTieredStorage` keeps the remote tier; the two `rlmm.config.` lines fit the metadata topic to one broker. The next lesson reads each line.
- The last two lines are for the lab only: check local retention and run the RLM's copy and expiry tasks **every second** instead of every five minutes and every 30 seconds, so you see each step within seconds.
- **`/usr/local/lib/sandbox/start.d/kafka`** starts the node as the sandbox does and returns once it answers.
- The last loop waits, up to 60 tries, for the metadata manager to create its topic, `__remote_log_metadata`.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list
__remote_log_metadata
```

On a reset node it is the only topic: the metadata manager created it on the node's first start with tiering on. `__consumer_offsets` appears later, the first time a consumer group is used.

## A tiered topic

A topic is tiered when it says so. Create one with 1 MiB segments, so that a few MB of records make several, and keep each segment locally for one second once it is uploaded:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic tiered --partitions 1 --config remote.storage.enable=true --config local.retention.ms=1000 --config segment.bytes=1048576 --config file.delete.delay.ms=1000
Created topic tiered.

$ echo 'first record' | kcat -b localhost:9092 -P -t tiered

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic tiered --num-records 4000 --record-size 1000 --throughput -1
4000 records sent, 6968.641115 records/sec (6.65 MB/sec), 163.58 ms avg latency, 286.00 ms max latency, 145 ms 50th, 281 ms 95th, 285 ms 99th, 286 ms 99.9th.
```

- **`--config remote.storage.enable=true`** tiers this topic. A broker with tiering off refuses it.
- **`--config local.retention.ms=1000`**: keep a segment on the broker's disk one second past its newest record, and only once it is uploaded. `retention.ms` keeps its default, seven days, for the topic as a whole.
- **`--config segment.bytes=1048576`** is the smallest segment size allowed, and **`--config file.delete.delay.ms=1000`** removes a deleted segment's files one second after it is deleted, as in [[the-log-on-disk]].
- **`echo 'first record' | kcat ... -P`** writes one record you can recognise at offset 0.
- **`kafka-producer-perf-test.sh`** then writes 4000 records of 1000 bytes, about 4 MB, as fast as it can (`--throughput -1`). Its one line is its summary: records per second, MB per second and the latency percentiles; [[performance-testing]] reads it in full.

## Watch a segment leave

The partition now holds about four segments of data, three of them closed. With the lab's one-second tasks, uploads and local deletes follow within seconds, once the node has been up for half a minute: a broker runs its first retention check 30 seconds after it starts. Wait until the first offset on the broker's disk is no longer 0, then look at both tiers:

```console runnable
$ w=0; until kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic tiered --time earliest-local | grep -qv ':0$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ find /var/lib/klab/remote -name '*.log' | sort
/var/lib/klab/remote/kafka-tiered-storage/tiered-0-E_QcJYXyTxaBhBqBT_2nHg/00000000000000000000-qfzelKDURzi2QPdyJoypvg.log
/var/lib/klab/remote/kafka-tiered-storage/tiered-0-E_QcJYXyTxaBhBqBT_2nHg/00000000000000001025-6X41WhUWSleNsZOzX5hGIA.log
/var/lib/klab/remote/kafka-tiered-storage/tiered-0-E_QcJYXyTxaBhBqBT_2nHg/00000000000000002049-k1FoACdXT7uBdLSP2eL1_w.log

$ ls /var/lib/klab/remote/kafka-tiered-storage/tiered-0-*/ | grep '^00000000000000000000-'
00000000000000000000-qfzelKDURzi2QPdyJoypvg.index
00000000000000000000-qfzelKDURzi2QPdyJoypvg.leader_epoch_checkpoint
00000000000000000000-qfzelKDURzi2QPdyJoypvg.log
00000000000000000000-qfzelKDURzi2QPdyJoypvg.snapshot
00000000000000000000-qfzelKDURzi2QPdyJoypvg.timeindex

$ ls /var/lib/kafka/data/tiered-0/
00000000000000000000.index.deleted	00000000000000002049.timeindex.deleted
00000000000000000000.log.deleted	00000000000000003073.index
00000000000000000000.timeindex.deleted	00000000000000003073.log
00000000000000001025.index.deleted	00000000000000003073.snapshot
00000000000000001025.log.deleted	00000000000000003073.timeindex
00000000000000001025.snapshot.deleted	00000000000000004001.log
00000000000000001025.timeindex.deleted	00000000000000004001.snapshot
00000000000000002049.index.deleted	leader-epoch-checkpoint
00000000000000002049.log.deleted	partition.metadata
00000000000000002049.snapshot.deleted
```

- **The `until` loop** asks for `earliest-local`, the first offset still on the broker's disk, until a line no longer ends in `:0`; it gives up after 60 tries, so a node that never uploads cannot hang the terminal.
- **`kafka-tiered-storage/`** is the root `LocalTieredStorage` makes inside `rsm.config.dir`.
- **`tiered-0-E_QcJYXyTxaBhBqBT_2nHg`**: one folder per partition, named after the topic, the partition and the **topic id** (the one `kafka-topics.sh --describe` shows), so a topic deleted and created again under the same name never mixes with the old one's data. Your ids differ.
- **`00000000000000000000-qfzelKDURzi2QPdyJoypvg`**: the segment's base offset, then its **remote segment id**, a UUID in base64, new for every copy attempt, so a half-finished copy is never confused with a later one.
- **Base offsets 0, 1025 and 2049**: the small kcat record and the first 1024 perf-test records fit in segment 0's 1 MiB, so each later segment starts one offset after a multiple of 1024.
- **Five files per segment**: the records, the offset and time indexes, the producer snapshot and the leader-epoch checkpoint, everything a reader or a new replica needs. A segment with aborted transactions also has a `.txnindex`.
- **The broker's own folder** is caught on the way. Segments 0, 1025 and 2049 are uploaded and deleted: their files carry `.deleted`, and go one second later (`file.delete.delay.ms=1000`). Segment 3073 was the active segment until a moment ago. An active segment is never uploaded, so when it passed local retention the broker rolled it (the 4.4 source logs "Rolling the active segment to make it eligible for deletion"), and that roll made the new, empty active segment `4001`, named after the next offset. Segment 3073 is closed now but not yet uploaded; the next RLM run uploads it and the next check deletes it.

Your listing may stop at another point on the way. Run the commands again a few seconds later: the remote folder gains segment 3073, and the broker keeps only the empty segment 4001. The offsets and sizes below show that end state.

The broker's log tells it in order:

```console runnable
$ grep -o 'Copied [0-9]*[.]log to remote storage' /var/log/kafka/server.log
Copied 00000000000000000000.log to remote storage
Copied 00000000000000001025.log to remote storage
Copied 00000000000000002049.log to remote storage

$ grep 'due to local log retention time' /var/log/kafka/server.log | sed 's/.*baseOffset=\([0-9]*\),.*\(due to local log retention time [0-9]*ms breach\).*/\1 \2/'
0 due to local log retention time 1000ms breach
1025 due to local log retention time 1000ms breach
2049 due to local log retention time 1000ms breach
```

- **`Copied ... to remote storage`** is the RemoteLogManager's line after each upload; the full line goes on `with segment-id:` and the id you saw in the file names.
- **`due to local log retention time 1000ms breach`** is the local delete. On an ordinary topic the same line says `log retention time`; here it names the local limit.
- **`sed`** keeps the segment's base offset and the reason from each long line.
- **Three of each**, as in the listing: when these ran, segment 3073 had not been uploaded yet. Run them again later and a fourth line of each appears.

## The life of a segment

What you watched, step by step. On the leader, an RLM task runs for each tiered partition every `remote.log.manager.task.interval.ms` (30 seconds by default, one second in the lab):

1. **Copy.** A segment is eligible once it is closed, no longer the active segment, and ends below the last stable offset (so no open transaction is cut). The RLM writes a `COPY_SEGMENT_STARTED` event to the metadata topic, calls the RSM's `copyLogSegmentData` with the segment, its offset, time and transaction indexes, its producer snapshot and its leader-epoch checkpoint, then writes `COPY_SEGMENT_FINISHED`. One task run copies every eligible segment, oldest first. KIP-405: "Local logs are not cleaned up till those segments are copied successfully to remote even though their retention time/size is reached."
2. **Delete locally.** The local retention check uses `local.retention.ms` and `local.retention.bytes`, and a local segment may go only once it is in the remote tier: in the 4.4 source, `isSegmentEligibleForDeletion` asks that its last offset be at or below the partition's **highest offset in remote storage**. The partition's **local log start offset** moves; its log start offset does not.
3. **Expire remotely.** The leader's expiration task applies `retention.ms` and `retention.bytes` to the whole log, remote and local, oldest first. For each expired remote segment it writes `DELETE_SEGMENT_STARTED`, calls `deleteLogSegmentData`, and writes `DELETE_SEGMENT_FINISHED`. Now the **log start offset** moves, and followers follow it.

Followers do not upload. They replicate only what is on the leader's local disk, and they learn about the remote part from the metadata topic. A follower that asks for an offset the leader no longer has locally gets `OFFSET_MOVED_TO_TIERED_STORAGE`, rebuilds what it needs to start from the leader's local log start offset (its leader-epoch history and producer state, fetched from the remote tier), and replicates from there. That is the recovery win: a new replica copies only the local tier.

## Two retentions

With tiered storage on, a partition has three starts and one end:

```
offset:   0                      4001 (log end)
          |-- remote only ------|
          ^ log start            ^ local log start
                               ^ 4000, highest offset in remote storage
```

In the lab every record is now only in the remote tier, and the broker's disk holds an empty active segment. On a busy production topic the picture has a middle part, segments uploaded but not yet past local retention, which are in both tiers:

```
offset:   0            4000                 9799 9800           10000
          |-- remote only --|-- remote and local --|-- local only --|
          ^ log start       ^ local log start      ^ highest offset in remote storage
                                                       ^ earliest pending upload
                                                                    ^ log end
```

| Setting | Limits | Default |
| --- | --- | --- |
| `retention.ms`, `retention.bytes` | the **whole** log, remote and local together | 7 days, no size limit |
| `local.retention.ms`, `local.retention.bytes` | the **local** part | `-2`: the same as the whole |

The 4.4 configs say local "should always be less than or equal to" total, and for tiered topics the broker enforces it, as the next lesson shows. A typical production topic: `retention.ms` of 30 days, `local.retention.ms` of a few hours to a day, enough for consumers that keep up and for a broker restart, never for a backfill.

`kafka-get-offsets.sh` asks for each of these points, as [[first-steps]] listed:

| `--time` | Gives on a tiered topic | Gives on an ordinary topic |
| --- | --- | --- |
| `earliest`, `-2` | the log start offset, the first offset anywhere | the log start offset |
| `earliest-local`, `-4` | the local log start offset, the first offset on the broker's disk | the log start offset |
| `latest-tiered`, `-5` | the highest offset in remote storage | nothing (the broker answers `-1`, which the tool does not print) |
| `earliest-pending-upload`, `-6` | the first offset not yet uploaded; nothing once every record is uploaded | nothing |
| `latest`, `-1` | the log end offset | the log end offset |

Ask the tiered topic for all five:

```console runnable
$ for t in earliest earliest-local latest-tiered earliest-pending-upload latest; do printf '%s: ' $t; kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic tiered --time $t | tr '\n' ' '; echo; done
earliest: tiered:0:0 
earliest-local: tiered:0:4001 
latest-tiered: tiered:0:4000 
earliest-pending-upload: 
latest: tiered:0:4001 
```

- The **`for`** loop runs the tool once per `--time`; `printf '%s: '` prints the name without a newline, `tr '\n' ' '` keeps the answer on the same line, and `echo` ends it.
- **`earliest` is 0**: the topic still holds every record. **`earliest-local` is 4001**: none of them is on the broker's disk. Segment 3073 has gone the same way as the others since the listing above.
- **`latest-tiered` is 4000**, the last offset of the newest uploaded segment.
- **`earliest-pending-upload` prints nothing**: nothing waits for an upload. In the 4.4 source the broker works the offset out as the highest remote offset plus one, or the log start offset if that is later, here 4001. But it answers `-1` for any such lookup at or past the high watermark, where there is nothing to read, and the tool does not print `-1`.
- **`latest` is 4001**, the next offset to be written: one kcat record and 4000 perf-test records.

## Reading from the remote tier

Read offset 0, which is in no file under `/var/lib/kafka/data`:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic tiered --partition 0 --offset 0 --max-messages 1 --timeout-ms 20000 --formatter-property print.offset=true
Offset:0	first record
Processed a total of 1 messages
```

- **`--partition 0 --offset 0`** reads one partition from a given offset, without a consumer group. **`--max-messages 1`** stops after one record, and **`--timeout-ms 20000`** stops it anyway after 20 seconds without one, so it always returns.
- **`--formatter-property print.offset=true`** prints each record's offset before its value, with a tab between.
- **`Offset:0`, then `first record`**: the record came from `/var/lib/klab/remote`, through the plugin. The consumer did nothing special.
- **`Processed a total of 1 messages`** is the tool's summary, on standard error. The KIP-848 notice that a console consumer usually prints first is missing here: it is about the consumer group protocol, and the 4.4 tool skips it with `--partition`, which uses no group.

What the broker did: the fetch asked for an offset below the local log start offset, so the RLM took over. The fetch waits in a remote-fetch purgatory, a reader thread (`remote.log.reader.threads`, 10) finds the remote segment for the offset in the metadata, fetches the index and then the byte range through the RSM, and the records go back to the consumer. Indexes fetched from the remote tier are cached on the broker's disk, up to `remote.log.index.file.cache.total.size.bytes` (1 GiB).

- **Latency is the object store's.** A read from an object store is a network request, far slower than the page cache that serves tail reads; `remote.fetch.max.wait.ms` (500 ms) bounds how long a fetch that includes remote partitions waits.
- **Backpressure.** If more than `remote.log.reader.max.pending.tasks` (100) reads are queued, fetches fail with an error until the queue drains.
- **Errors.** KIP-405 planned an error code of its own for a remote store that is down, `TIERED_STORAGE_NOT_AVAILABLE`, but 4.4 has none. A failed remote read reaches the consumer as `UNKNOWN_SERVER_ERROR` for that partition, which the Java consumer logs as a warning before it fetches again, and the broker counts it in `RemoteFetchErrorsPerSec`. The local tier keeps serving tail reads.

The broker's own view of its disk says the same. `kafka-log-dirs.sh`, from [[the-log-on-disk]], reports each partition's size on the broker's disk:

```console runnable
$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list tiered | tail -1 | grep -o '"partition":"[^"]*","size":[0-9]*'
"partition":"tiered-0","size":0

$ find /var/lib/klab/remote -name '*.log' -exec stat -c %s {} + | awk '{s+=$1} END {print s}'
4051330
```

- **`"size":0`**: the partition takes nothing on the broker's disk but an empty segment, now that segment 3073 has been rolled, uploaded and deleted too. `kafka-log-dirs.sh` counts the local tier only.
- **The `find ... -exec stat -c %s {} +`** line prints the size of every remote `.log` file and `awk` adds them: about 4 MB, the whole topic, in the remote tier.

## Limits, and what changed since 3.9

The operations page lists four limits in 4.4:

- **Compacted topics are not supported.** A tiered topic must have `cleanup.policy=delete` (or an empty list).
- **Disabling the feature on a broker needs every tiered topic disabled or deleted first.** A broker that starts with `remote.log.storage.system.enable=false` while such topics exist fails: "You have to delete all topics with the property remote.storage.enable=true before disabling tiered storage cluster-wide".
- **Admin actions for tiered storage need clients from 3.0 on.**
- **Segments without a producer snapshot file**, possible on topics created before 2.8.0, are not supported.

The first is easy to see:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic tiered-table --config remote.storage.enable=true --config cleanup.policy=compact
Error while executing topic command : Remote log storage only supports topics with cleanup.policy=delete or cleanup.policy being an empty list.
[2026-11-15 03:56:06,314] ERROR org.apache.kafka.common.errors.InvalidConfigurationException: Remote log storage only supports topics with cleanup.policy=delete or cleanup.policy being an empty list.
 (org.apache.kafka.tools.TopicCommand)
```

The message is the 4.4 source's `validateRemoteStorageRequiresDeleteCleanupPolicy`; the tool prints it once as its own error line and once in the logged `InvalidConfigurationException`, and the topic is not created. KIP-405 also listed JBOD (several `log.dirs`) as a non-goal; check your release notes before combining them.

The KIPs since:

| KIP | Release | What it added |
| --- | --- | --- |
| [KIP-950](https://cwiki.apache.org/confluence/display/KAFKA/KIP-950%3A++Tiered+Storage+Disablement) | 3.9, KRaft only | switching tiering off per topic: `remote.log.copy.disable` keeps remote data read-only; `remote.log.delete.on.disable` deletes it |
| [KIP-956](https://cwiki.apache.org/confluence/display/KAFKA/KIP-956+Tiered+Storage+Quotas) | 3.9 | broker-wide caps on upload and remote-read throughput, `remote.log.manager.copy.max.bytes.per.second` and `remote.log.manager.fetch.max.bytes.per.second` |
| [KIP-1241](https://cwiki.apache.org/confluence/spaces/KAFKA/pages/399278595/KIP-1241+Reduce+tiered+storage+redundancy+with+delayed+upload) | 4.4 | delayed upload, `remote.copy.lag.ms` and `remote.copy.lag.bytes` |

KIP-950's page says "We will implement for KRaft only in v3.9.0"; the 3.9.0 release notes list both, as KAFKA-15132 (disable and re-enable) and KAFKA-15265 (remote copy and fetch quotas). The operations page of 4.3 has no delayed upload; 4.4's does, and points at KIP-1241.

And two data-loss fixes shipped in **4.3.2** (2026-10-23) and **4.4.0** (2026-10-22), which any cluster with tiered storage on an older release should take:

- **KAFKA-20732**, tiered storage: after a leader election, the copy and expiration tasks race. If expiration runs first, the leader counts the local segments twice, believes `retention.bytes` is exceeded, and deletes the oldest in-retention data from both tiers on every replica; consumers get `OFFSET_OUT_OF_RANGE`.
- **KAFKA-20979**, any topic: a clean shutdown could leave a truncated time index whose size was never synced, so after a restart a segment's largest timestamp read as 0 and time retention deleted segments far too early.

```mistakes
- **Expecting Kafka to ship an S3 plugin.** It ships the interfaces and the metadata manager; the RemoteStorageManager is yours to choose.
- **Running `LocalTieredStorage` in production.** It is a test plugin that copies segments to a folder; it saves no disk and survives nothing.
- **Tiering a compacted topic.** Not supported; the broker refuses it.
- **Reading `earliest-local` as the first offset a consumer can read.** That is `earliest`; older offsets come from the remote tier.
- **Reading `kafka-log-dirs.sh` as the topic's size.** It reports the local tier only.
- **Expecting the remote tier to serve tail reads.** Recent data is read locally; the remote tier is for history and recovery.
- **Running tiered storage on a release before 4.3.2.** KAFKA-20732 can delete in-retention data after a leader election; its report reproduces it on 3.9.0.
```

## Practice

```quiz
id: ts-ships
question: Which part of tiered storage does Apache Kafka 4.4 ship ready to use in production?
options:
  - A RemoteStorageManager for S3
  - text: The RemoteLogMetadataManager that keeps segment metadata in `__remote_log_metadata`
    correct: true
  - "`LocalTieredStorage`, a RemoteStorageManager for the local filesystem"
  - Nothing; tiered storage is a Confluent feature
explain: The RSM is a plugin you choose; LocalTieredStorage is a test fixture, outside the release's libs/.
```

```quiz
id: ts-eligible
question: When may the leader upload a segment to the remote tier?
options:
  - As soon as a record is written
  - text: Once the segment is closed and ends below the last stable offset
    correct: true
  - When local retention has expired it
  - When a consumer asks for it
explain: The active segment is never uploaded, nor data in open transactions.
```

```quiz
id: ts-local-delete
question: A segment has passed `local.retention.ms`, but its upload keeps failing. What happens to it?
options:
  - It is deleted locally anyway
  - text: It stays on the local disk until the copy succeeds
    correct: true
  - It is moved to `.deleted` and kept for a minute
  - The partition goes offline
explain: Local segments go only once their offsets are in the remote tier.
```

```quiz
id: ts-retentions
question: "A tiered topic has `retention.ms` of 30 days and `local.retention.ms` of 1 day. How old is the oldest record a consumer can read?"
options:
  - About 1 day
  - text: About 30 days
    correct: true
  - About 31 days
  - It depends on the consumer
explain: "`retention.ms` limits the whole log; local retention only decides where it is kept."
```

```quiz
id: ts-offsets
question: "On a tiered topic, `earliest` gives 0 and `earliest-local` gives 4001. What does that mean?"
options:
  - Offsets 0 to 4000 were deleted
  - text: Offsets 0 to 4000 are only in the remote tier, and a consumer can still read them
    correct: true
  - The broker is still uploading offset 0
  - The topic has 4001 partitions
explain: The log start offset is 0; the broker's disk starts at 4001.
```

```quiz
id: ts-log-dirs
question: "`kafka-log-dirs.sh` reports a tiered partition at a size of a few kilobytes, but the topic holds 4 MB. Why?"
options:
  - The tool counts compressed bytes
  - text: It reports the partition's local tier only; the rest is in the remote tier
    correct: true
  - The records have expired
  - It reports one segment per partition
explain: The broker's disk holds only what local retention keeps.
```

```quiz
id: ts-metadata
question: Where does the default RemoteLogMetadataManager keep the list of remote segments?
options:
  - In each broker's `meta.properties`
  - By listing the bucket in the object store
  - text: In the internal topic `__remote_log_metadata`
    correct: true
  - In the KRaft metadata log
explain: 50 partitions and replication factor 3 by default, with unlimited retention.
```

```quiz
id: ts-fix
question: What did KAFKA-20732, fixed in 4.3.2 and 4.4.0, do?
options:
  - Let compacted topics be tiered
  - text: After a leader election, sometimes counted local segments twice and deleted in-retention data from both tiers
    correct: true
  - Uploaded the active segment
  - Leaked the plugin's credentials in logs
explain: The expiration task could run before the copy task had learned the highest offset in remote storage.
```

```task
id: ts-tier-a-topic
title: Tier a topic and read it back
goal: |
  The setup has turned tiered storage on for the lab's node. Create the topic `orders-archive` with one partition, tiered (`remote.storage.enable=true`), 1 MiB segments (`segment.bytes=1048576`) and one second of local retention (`local.retention.ms=1000`). Write the record `first order` to it first, then 4000 records of 1000 bytes with `kafka-producer-perf-test.sh`. Within a minute segment 0 is uploaded and its local copy deleted (the setup restarted the node, whose first retention check waits 30 seconds), and offset 0 can only be served from the remote tier.
setup: |
  @include shared/tiered-on.sh
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic orders-archive >/dev/null 2>&1
  w=0; until ! kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx orders-archive || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
hints:
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders-archive --partitions 1 --config remote.storage.enable=true --config local.retention.ms=1000 --config segment.bytes=1048576`"
  - "`echo 'first order' | kcat -b localhost:9092 -P -t orders-archive`, then `kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic orders-archive --num-records 4000 --record-size 1000 --throughput -1`."
checks:
  - name: orders-archive is tiered, set on the topic
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name orders-archive --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:remote\.storage\.enable=[a-z]*'
    expect: "DYNAMIC_TOPIC_CONFIG:remote.storage.enable=true"
  - name: segment 0 of this topic is in the remote tier
    run: |
      id=$(kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders-archive 2>/dev/null | head -1 | sed 's/.*TopicId: \([^[:space:]]*\).*/\1/')
      find /var/lib/klab/remote/kafka-tiered-storage -path "*/orders-archive-0-$id/00000000000000000000-*.log" 2>/dev/null | grep -q . && echo uploaded || echo "no remote segment 0 for topic id ${id:-unknown}"
    expect: uploaded
    within: 90
  - name: the broker's disk no longer starts at offset 0
    run: |
      e=$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders-archive --time earliest-local 2>/dev/null | cut -d: -f3)
      [ "${e:-0}" -gt 0 ] && echo "local copy gone" || echo "earliest-local is ${e:-unknown}"
    expect: local copy gone
    within: 90
  - name: the topic still starts at 0
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders-archive --time earliest 2>/dev/null
    expect: "orders-archive:0:0"
  - name: offset 0 is read back from the remote tier
    run: kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders-archive --partition 0 --offset 0 --max-messages 1 --timeout-ms 8000 --command-property allow.auto.create.topics=false 2>/dev/null
    expect: first order
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders-archive --partitions 1 --config remote.storage.enable=true --config local.retention.ms=1000 --config segment.bytes=1048576
  echo 'first order' | kcat -b localhost:9092 -P -t orders-archive
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic orders-archive --num-records 4000 --record-size 1000 --throughput -1
```

```task
id: ts-two-retentions
title: A month in all, a day on disk
goal: |
  The setup has turned tiered storage on. Create the topic `clickstream-archive`, tiered, that keeps 30 days in all (`retention.ms` = 2592000000) and one day on the broker's disk (`local.retention.ms` = 86400000), every setting on the topic itself.
setup: |
  @include shared/tiered-on.sh
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic clickstream-archive >/dev/null 2>&1
  w=0; until ! kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx clickstream-archive || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
hints:
  - "Three `--config` options at creation: `remote.storage.enable`, `retention.ms` and `local.retention.ms`."
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic clickstream-archive --config remote.storage.enable=true --config retention.ms=2592000000 --config local.retention.ms=86400000`"
checks:
  - name: clickstream-archive is tiered
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name clickstream-archive --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:remote\.storage\.enable=[a-z]*'
    expect: "DYNAMIC_TOPIC_CONFIG:remote.storage.enable=true"
  - name: 30 days in all
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name clickstream-archive --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:retention\.ms=[0-9-]*'
    expect: "DYNAMIC_TOPIC_CONFIG:retention.ms=2592000000"
  - name: one day on the broker's disk
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name clickstream-archive --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:local\.retention\.ms=[0-9-]*'
    expect: "DYNAMIC_TOPIC_CONFIG:local.retention.ms=86400000"
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic clickstream-archive --config remote.storage.enable=true --config retention.ms=2592000000 --config local.retention.ms=86400000
```
