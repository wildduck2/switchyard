---
id: deleting-records
title: Deleting records on purpose
summary: "kafka-delete-records.sh moves a partition's log start offset forward: every record before it disappears for readers at once, and the bytes leave the disk later, when a whole segment lies below the new start and the retention check removes it. Delete a prefix by offset and to the high watermark, read the tool's errors, watch a consumer group that was behind the new start, and see why deleting records is not a way to erase one person's data."
minutes: 40
objectives:
  - Write an offsets JSON for `kafka-delete-records.sh` and read its `low_watermark` lines
  - Use offset `-1` to delete up to the high watermark, and explain the errors for an offset past it and for a compacted topic
  - Explain when deleted records really leave the disk, and why some stay in a segment that is still kept
  - Say what a consumer group whose committed offset is below the new log start offset sees, and how `auto.offset.reset` decides
  - Choose between deleting records, compaction tombstones, short retention and encryption for erasing personal data
sources:
  - title: "DeleteRecordsCommand.java (the source of kafka-delete-records.sh)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/DeleteRecordsCommand.java
  - title: "Partition.scala (deleteRecordsOnLeader)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/core/src/main/scala/kafka/cluster/Partition.scala
  - title: "UnifiedLog.java (maybeIncrementLogStartOffset, deleteLogStartOffsetBreachedSegments)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/storage/src/main/java/org/apache/kafka/storage/internals/log/UnifiedLog.java
  - title: "Consumer configs: auto.offset.reset"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "Design: log compaction"
    url: https://kafka.apache.org/44/design/design/#log-compaction
resources:
  - title: "Admin.deleteRecords (Javadoc)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/admin/Admin.html
    kind: reference
    note: The Admin API call behind the tool, for doing the same from code.
---

## What the tool does

[[first-steps]] used `kafka-delete-records.sh` once, to show the earliest offset moving. Here is what it does underneath. It reads a JSON file of partitions and offsets and sends one `DeleteRecords` request through the Admin API. For each partition, the leader moves the partition's **log start offset**, the first offset a reader may fetch, to the offset given. That is all it does at that moment: no file is rewritten, no record is removed from a segment. The records before the new start are simply out of range for every reader from then on.

The bytes go later. The retention check of [[the-log-on-disk]] makes a first pass, before size and time, that deletes "segments wholly before the log start offset". A segment qualifies when the **next** segment's base offset is at or below the new start (`deleteLogStartOffsetBreachedSegments` in the 4.4 source). So:

- segments entirely before the new start go at the next check, with the usual `.deleted` rename and `file.delete.delay.ms`;
- the segment that holds the new start stays, with its records before the start still in it, unreadable but on disk, until retention removes the whole segment;
- the active segment has no next segment, so records deleted from it stay on disk until it rolls.

The same pass runs whatever the policy, `delete`, `compact,delete` or an empty list. On a topic that is only `compact`, the broker refuses the request.

## A partition to cut

Make retention check every 5 seconds, as in [[the-log-on-disk]], so the second half of the story happens while you watch. The sandbox puts the config back when you reset it:

```sh runnable
kafka-server-stop.sh --node-id=1
timeout 60 sh -c 'while pgrep -f "kafka[.]Kafka /etc/kafka/server.properties" >/dev/null; do sleep 1; done'
echo 'log.retention.check.interval.ms=5000' >> /etc/kafka/server.properties
/usr/local/lib/sandbox/start.d/kafka
```

Then a topic with 1 MiB segments and 3000 records of 1000 bytes, and a consumer group that has read and committed the first 500:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments --config segment.bytes=1048576 --config file.delete.delay.ms=1000
Created topic payments.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic payments --num-records 3000 --record-size 1000 --throughput -1 >/dev/null

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic payments --group billing --from-beginning --max-messages 500 --timeout-ms 20000 >/dev/null 2>&1

$ ls /var/lib/kafka/data/payments-0 | grep '\.log$'
00000000000000000000.log
00000000000000001024.log
00000000000000002048.log
```

Three segments: offsets 0 to 1023, 1024 to 2047, and the active one from 2048. The console consumer read 500 records and, as it closed, committed offset 500 for the group `billing`; its output went to `/dev/null` because each record is 1000 characters of filler.

## Deleting a prefix

The JSON names each partition and the offset **before which** to delete, so `"offset": 1500` keeps 1500 and later:

```console runnable
$ mkdir -p ~/lab/retention && printf '{"version":1,"partitions":[{"topic":"payments","partition":0,"offset":1500}]}\n' > ~/lab/retention/cut.json

$ kafka-delete-records.sh --bootstrap-server localhost:9092 --offset-json-file ~/lab/retention/cut.json
Executing records delete operation
Records delete operation completed:
partition: payments-0	low_watermark: 1500

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic payments --time earliest
payments:0:1500
```

- **`"version":1`** is the only format the tool reads; without the field it assumes 1. **`partitions`** is a list, so one file can cut many partitions of many topics. Naming the same partition twice is an error: "Offset json file contains duplicate topic partitions".
- **`--offset-json-file`** and **`--bootstrap-server`** are required. **`--command-config`** takes a properties file for the Admin client, for a secured cluster ([[security]] uses it).
- **`low_watermark: 1500`** is the partition's new log start offset, as the leader reports it. The earliest offset agrees.

The broker logs the move at once, with its reason, and the next retention check deletes what it can. Wait for segment `0` to go, for at most a minute, then read the log:

```console runnable
$ timeout 60 sh -c 'while [ -e /var/lib/kafka/data/payments-0/00000000000000000000.log ]; do sleep 1; done'

$ grep 'payments-0' /var/log/kafka/server.log | grep -E 'log start offset|Deleting segment' | cut -c1-180
[2026-11-15 03:54:39,176] INFO [UnifiedLog partition=payments-0, dir=/var/lib/kafka/data] Incremented log start offset to 1500 due to client delete records request (org.apache.kafk
[2026-11-15 03:54:58,956] INFO [UnifiedLog partition=payments-0, dir=/var/lib/kafka/data] Deleting segments due to log start offset 1500 breach: LogSegment(baseOffset=0, size=10371
```

`client delete records request` is the reason the code gives (`LogStartOffsetIncrementReason.ClientRecordDeletion`); retention's own moves say `segment deletion`. The second line is the retention check's first pass, deleting segment `0` because the next segment, `1024`, starts below 1500. Here it came about 20 seconds after the first: a broker runs its first retention check 30 seconds after it starts (`log.initial.task.delay.ms`, an internal setting, 30000 by default in the 4.4 source), and the node had just been restarted. After that it checks every 5 seconds. `cut -c1-180` shortens each long line. On disk:

```console runnable
$ ls /var/lib/kafka/data/payments-0 | grep '\.log$'
00000000000000001024.log
00000000000000002048.log

$ kafka-dump-log.sh --files /var/lib/kafka/data/payments-0/00000000000000001024.log | grep -m1 'baseOffset'
baseOffset: 1024 lastOffset: 1039 count: 16 baseSequence: 1024 lastSequence: 1039 producerId: 0 producerEpoch: 0 partitionLeaderEpoch: 0 isTransactional: false isControl: false deleteHorizonMs: OptionalLong.empty position: 0 CreateTime: 1794714872612 size: 16205 magic: 2 compresscodec: none crc: 2647667786 isvalid: true
```

Segment `0` is gone. Segment `1024` is still there and still begins at offset 1024: its first batch holds offsets 1024 to 1039, 16 records as the perf test batched them. So records 1024 to 1499 are on the disk, readable by anyone with access to the files, and by no client. They go when segment `1024` goes, by retention or by a later delete past 2048.

## What readers see

A reader that asks for a deleted offset gets `OFFSET_OUT_OF_RANGE`, and its `auto.offset.reset` decides what happens: `earliest` moves to the log start offset, `latest` to the end, `by_duration:<duration>` to the first record within that time of now, and `none` raises an error to the application ([consumer configs](https://kafka.apache.org/44/configuration/consumer-configs/)). The group `billing` committed 500, now below the start:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk 'NF {print $2, $3, $4, $5, $6}'
TOPIC PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG
payments 0 500 3000 2500
```

The lag, 2500, is end minus committed offset; it counts the 1000 records that no longer exist. A lag alert on this group fires for records nobody can read. When the group starts again, its committed offset is out of range, and the reset policy chooses:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic payments --group billing --command-property auto.offset.reset=earliest --max-messages 1 --timeout-ms 20000 --formatter-property print.offset=true 2>/dev/null | cut -c1-30
Offset:1500	BOUXOJLSKSJNPWBSHN
```

The value after the tab is the perf test's filler, random capital letters, cut to the line's first 30 characters by `cut -c1-30`. With `earliest`, the group resumes at 1500, the first record that still exists, and skips the 1000 it never read. With `latest`, the console consumer's default when there is no `--from-beginning`, it would have jumped to 3000 and skipped 2500. Before you delete records that a group has not read, decide which of those you want, or move the group yourself with `kafka-consumer-groups.sh --reset-offsets` ([[consumer-groups]]).

## Everything, and the errors

`-1` as the offset means "the high watermark", the end of what consumers may read; it empties a partition without looking up its end first:

```console runnable
$ printf '{"version":1,"partitions":[{"topic":"payments","partition":0,"offset":-1}]}\n' > ~/lab/retention/all.json

$ kafka-delete-records.sh --bootstrap-server localhost:9092 --offset-json-file ~/lab/retention/all.json
Executing records delete operation
Records delete operation completed:
partition: payments-0	low_watermark: 3000
```

Two requests the broker turns down, each reported on the partition's line, not as a failure of the whole tool:

```console runnable
$ printf '{"version":1,"partitions":[{"topic":"payments","partition":0,"offset":5000}]}\n' > ~/lab/retention/past.json

$ kafka-delete-records.sh --bootstrap-server localhost:9092 --offset-json-file ~/lab/retention/past.json
Executing records delete operation
Records delete operation completed:
[2026-11-15 03:55:09,230] ERROR [AdminClient clientId=adminclient-1] DeleteRecords request for topic partition payments-0 failed due to an unexpected error OFFSET_OUT_OF_RANGE (org.apache.kafka.clients.admin.internals.DeleteRecordsHandler)
partition: payments-0	error: org.apache.kafka.common.errors.OffsetOutOfRangeException: The requested offset is not within the range of offsets maintained by the server.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic profiles --config cleanup.policy=compact
Created topic profiles.

$ printf 'u1:a\nu2:b\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic profiles --reader-property parse.key=true --reader-property key.separator=:

$ printf '{"version":1,"partitions":[{"topic":"profiles","partition":0,"offset":1}]}\n' > ~/lab/retention/compact.json

$ kafka-delete-records.sh --bootstrap-server localhost:9092 --offset-json-file ~/lab/retention/compact.json
Executing records delete operation
Records delete operation completed:
[2026-11-15 03:55:13,304] ERROR [AdminClient clientId=adminclient-1] DeleteRecords request for topic partition profiles-0 failed due to an unexpected error POLICY_VIOLATION (org.apache.kafka.clients.admin.internals.DeleteRecordsHandler)
partition: profiles-0	error: org.apache.kafka.common.errors.PolicyViolationException: Request parameters do not satisfy the configured policy.
```

Each refusal shows twice. The Admin client logs the error code first, as an `ERROR` line from `DeleteRecordsHandler`; then the tool prints the partition's line with the exception. A `DeleteRecords` response carries only an error code per partition, not the broker's own reason, so the text after the exception's name is the code's generic description.

- **An offset past the high watermark** is refused with `OFFSET_OUT_OF_RANGE`. The broker's own reason, which stays on the broker, is "Cannot increment the log start offset to 5000 ... since it is larger than the high watermark 3000" in the 4.4 source. The log start offset can never pass the records consumers may read.
- **A `compact` topic** is refused with `POLICY_VIOLATION`. The broker's reason is "Records of partition profiles-0 can not be deleted due to the configured policy". Compacted topics are tables, and cutting a prefix off a table drops keys that have no newer value. A `compact,delete` topic is allowed.

## Erasing a person's data

Laws such as the GDPR give people a right to have their data erased. Kafka has three tools, none of them a "delete where user = 42":

| Tool | What it removes | When the bytes go | Fits |
| --- | --- | --- | --- |
| `kafka-delete-records.sh` | every record before an offset, in one partition | when the whole segment is below the new start, at a retention check | dropping a bad batch, a test run, or old data early |
| a **tombstone** (key with a null value) on a compacted topic | earlier values of one key | when the cleaner recopies the segment; the tombstone itself after `delete.retention.ms` | data keyed by the person, kept as a table ([[compaction-and-tables]]) |
| short **`retention.ms`** with `segment.ms` | everything older than the limit | within `retention.ms` + `segment.ms` + a check interval | event streams whose old data has no value |

`kafka-delete-records.sh` cannot remove one person's records from the middle of a partition: it works by offset, and everything before the offset goes with them. Tombstones remove one key, but only from a compacted topic, only once the cleaner has run, and only from that topic.

And every tool removes data from this cluster's partitions only. Copies elsewhere stay: replicas catch up by themselves, but MirrorMaker targets ([[geo-replication]]), Connect sinks, Streams state stores, consumers' databases and backups are not touched. A common design for erasure on an immutable log is to keep each person's personal data encrypted with a key of their own, held outside Kafka, and to delete the key; the records remain and can no longer be read. It is a pattern, not a Kafka feature, and a legal question as much as a technical one.

```mistakes
- **Expecting `kafka-delete-records.sh` to free disk at once.** It moves the log start offset; files go at the next retention check, and only whole segments.
- **Giving the offset of the last record to delete.** The offset is the first one kept: `"offset": 1500` deletes 0 to 1499.
- **Deleting records a consumer group has not read with its reset policy at `latest`.** The group jumps to the end and skips everything in between.
- **Reading a group's lag as records left to process after a delete.** Lag still counts the deleted offsets until the group moves past them.
- **Using deleted records as proof of erasure.** Records before the new start can stay in a kept segment, and copies outside the topic stay entirely.
```

## Practice

```quiz
id: dr-offset
question: "An offsets JSON says `{\"topic\":\"orders\",\"partition\":2,\"offset\":100}`. Which records does it delete?"
options:
  - Offset 100 only
  - text: Offsets before 100 in partition 2
    correct: true
  - Offsets 100 and later in partition 2
  - Offsets before 100 in every partition
explain: The offset is the new log start offset, the first record kept.
```

```quiz
id: dr-minus-one
question: "What does `\"offset\": -1` mean in the JSON?"
options:
  - The last record only
  - The earliest offset
  - text: The high watermark, so everything consumers could read is deleted
    correct: true
  - It is invalid
explain: The leader converts -1 to the partition's high watermark.
```

```quiz
id: dr-disk
question: "A partition has segments 0, 1024 and 2048 (active). After deleting records before 1500, which `.log` files remain once the next retention check has run?"
options:
  - "2048 only"
  - text: "1024 and 2048"
    correct: true
  - "0, 1024 and 2048"
  - "A new segment starting at 1500"
explain: Segment 1024 holds the new start, so it stays, with records 1024 to 1499 still in it.
```

```quiz
id: dr-compact
question: "`kafka-delete-records.sh` on a topic with `cleanup.policy=compact` prints `PolicyViolationException`. Why?"
options:
  - The topic has no keys
  - text: The broker refuses to cut records from a topic that compacts without also deleting
    correct: true
  - The offset is past the high watermark
  - The tool needs `--command-config`
explain: "`compact,delete` topics are allowed; `compact` alone is a table."
```

```quiz
id: dr-group
question: A consumer group committed offset 500. Records before 1500 are deleted. The group restarts with `auto.offset.reset=latest`. Where does it read from?
options:
  - 500
  - 1500
  - text: The end of the partition
    correct: true
  - It fails until an operator resets it
explain: "Its committed offset is out of range, so the reset policy applies; `earliest` would give 1500 and `none` an error."
```

```quiz
id: dr-gdpr
question: A user asks for their data to be erased. Their events are spread through an ordinary `delete` topic keyed by order id. What can `kafka-delete-records.sh` do?
options:
  - Delete the user's records only
  - text: Only delete every record before an offset, theirs and everyone else's
    correct: true
  - Delete their records from every replica and every mirror
  - Nothing; it only works on compacted topics
explain: It cuts a prefix by offset. Per-person erasure needs keys and tombstones, retention, or keys held outside Kafka.
```

```task
id: dr-cut
title: Cut two partitions
goal: |
  The topic `refunds` has 10 records in partition 0 and 6 in partition 1. A bad batch landed at the start of partition 0: delete its records at offsets 0 to 3. Partition 1 is a test run: delete all of it. Write the offsets JSON to `~/lab/retention/refunds.json` and run it in one call of `kafka-delete-records.sh`.
folder: /home/learner/lab/retention
setup: |
  mkdir -p /home/learner/lab/retention
  rm -f /home/learner/lab/retention/refunds.json
  t=refunds
  opts="--partitions 2"
  @include shared/fresh-topic.sh
  seq 1 10 | kcat -b localhost:9092 -P -t refunds -p 0
  seq 1 6 | kcat -b localhost:9092 -P -t refunds -p 1
hints:
  - "The offset is the first record kept: 4 for partition 0."
  - "For partition 1, `-1` means the high watermark."
  - "`printf '{\"version\":1,\"partitions\":[{\"topic\":\"refunds\",\"partition\":0,\"offset\":4},{\"topic\":\"refunds\",\"partition\":1,\"offset\":-1}]}\\n' > ~/lab/retention/refunds.json`"
checks:
  - name: refunds.json names both partitions
    run: grep -o '"partition"' /home/learner/lab/retention/refunds.json | wc -l | tr -d ' '
    expect: "2"
  - name: partition 0 starts at 4 and partition 1 is empty
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic refunds --time earliest 2>/dev/null | sort
    expect: |
      refunds:0:4
      refunds:1:6
  - name: no offsets were lost at the end
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic refunds --time latest 2>/dev/null | sort
    expect: |
      refunds:0:10
      refunds:1:6
solution: |
  printf '{"version":1,"partitions":[{"topic":"refunds","partition":0,"offset":4},{"topic":"refunds","partition":1,"offset":-1}]}\n' > ~/lab/retention/refunds.json
  kafka-delete-records.sh --bootstrap-server localhost:9092 --offset-json-file ~/lab/retention/refunds.json
```

```task
id: dr-resume
title: Resume past the hole
goal: |
  The group `auditors` read the first 2 records of `events` (`e0` and `e1`) and committed offset 2. Then records before offset 6 were deleted. Start the group again so that it reads every record that still exists, from the earliest one on, and write what it reads to `~/lab/retention/resumed.txt`, one value per line. Stop the consumer with `--timeout-ms`.
folder: /home/learner/lab/retention
setup: |
  mkdir -p /home/learner/lab/retention
  rm -f /home/learner/lab/retention/resumed.txt /tmp/events-cut.json
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group auditors >/dev/null 2>&1 || true
  t=events
  opts="--partitions 1"
  @include shared/fresh-topic.sh
  seq 0 9 | sed 's/^/e/' | kcat -b localhost:9092 -P -t events
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group auditors --from-beginning --max-messages 2 --timeout-ms 20000 >/dev/null 2>&1
  printf '{"version":1,"partitions":[{"topic":"events","partition":0,"offset":6}]}\n' > /tmp/events-cut.json
  kafka-delete-records.sh --bootstrap-server localhost:9092 --offset-json-file /tmp/events-cut.json >/dev/null 2>&1
hints:
  - "The committed offset 2 is out of range now, so `auto.offset.reset` decides; the console consumer's default for a group is `latest`."
  - "`--command-property auto.offset.reset=earliest`"
  - "`kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group auditors --command-property auto.offset.reset=earliest --timeout-ms 10000 > ~/lab/retention/resumed.txt`"
checks:
  - name: resumed.txt holds the four records that still exist
    run: cat /home/learner/lab/retention/resumed.txt
    expect: |
      e6
      e7
      e8
      e9
  - name: the group has committed the end of the partition
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group auditors 2>/dev/null | awk '$2 == "events" {print $3, $4}'
    expect: "0 10"
    within: 30
solution: |
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group auditors --command-property auto.offset.reset=earliest --timeout-ms 10000 > ~/lab/retention/resumed.txt
```
