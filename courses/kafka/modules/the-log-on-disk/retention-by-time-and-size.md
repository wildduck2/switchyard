---
id: retention-by-time-and-size
title: Retention by time and size
summary: "Kafka deletes old data by whole segments: a segment goes when its newest record is older than retention.ms, or when the partition is bigger than retention.bytes without it. A background task checks every log.retention.check.interval.ms, renames the segment, moves the log start offset and deletes the files a minute later. Speed the lab's check up, then watch a topic expire by time and another trimmed by size."
minutes: 40
objectives:
  - Set `retention.ms` and `retention.bytes` on a topic, and say which broker settings they override
  - Explain how the broker decides a segment may go, by its largest timestamp or by the partition's size
  - Say what happens to the active segment when every record has expired
  - Follow a deletion through `log.retention.check.interval.ms`, the `.deleted` rename and `file.delete.delay.ms`
  - Explain why a partition keeps more than its retention, and what a consumer behind the log start offset sees
sources:
  - title: "Implementation: log"
    url: https://kafka.apache.org/44/implementation/log/
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "UnifiedLog.java (deleteOldSegments and its passes)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/UnifiedLog.java
  - title: "Consumer configs: auto.offset.reset"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
---

## Two limits per partition

A topic whose `cleanup.policy` is `delete`, the default, has two limits on what it keeps:

| Topic config | Broker default | Default | What it limits |
| --- | --- | --- | --- |
| `retention.ms` | `log.retention.ms`, else `log.retention.minutes`, else `log.retention.hours` | 7 days (`log.retention.hours=168`) | how old data may get; `-1` for no time limit |
| `retention.bytes` | `log.retention.bytes` | `-1`, no limit | how big **each partition** may get |

Both apply at once, and "if both policies are enabled, a segment that either policy marks as eligible is deleted" ([implementation](https://kafka.apache.org/44/implementation/log/)). `retention.bytes` is per partition: a topic with 12 partitions and `retention.bytes` of 1 GiB may hold 12 GiB on each replica.

[[what-event-streaming-is]] read these two on a new topic. This lesson is about how the broker applies them. Deleting records up to an offset by hand, tiered storage and its separate local retention are in [[retention-and-tiered-storage]]; the other policy, `compact`, which keeps the last record per key instead, is [[compaction-and-tables]].

## How the broker applies them

Retention is not checked on each write. A background task runs every **`log.retention.check.interval.ms`** (5 minutes by default) and, for each partition, makes up to three passes over its segments, oldest first, in the 4.4 source (`UnifiedLog.deleteOldSegments`):

1. **Log start offset**: segments wholly before the log start offset, which `kafka-delete-records.sh` can move forward.
2. **Size**: while the partition is bigger than `retention.bytes` by at least the oldest segment's size, that segment goes.
3. **Time**: a segment goes when the broker's time minus the segment's **largest record timestamp** is more than `retention.ms`.

Each pass stops at the first segment it may not delete, so segments always go from the start of the log, never from the middle. And it is always **whole segments**: "Data is deleted one log segment at a time" ([implementation](https://kafka.apache.org/44/implementation/log/)). A segment with one fresh record in it stays, along with all its expired ones.

Two more rules from the source:

- **A segment goes only once all of it is below the high watermark**, so data consumers have not been allowed to read yet is never deleted.
- **When every segment may go, the broker first rolls a new, empty active segment**, named after the log end offset, and then deletes all the old ones, active one included. A partition always has one segment, but an idle topic is still emptied by time retention. Size retention keeps at least `retention.bytes`, so it gets that far only when `retention.bytes` is 0.

Deleting a segment has two steps. At once, the broker moves the partition's **log start offset** to the first segment left and renames the deleted segment's files with a **`.deleted`** suffix, so no reader finds them. Then, after **`file.delete.delay.ms`** (one minute by default; broker default `log.segment.delete.delay.ms`), it removes the files. The delay lets reads already under way finish.

## A faster check for the lab

Five minutes is a long time to watch a terminal. `log.retention.check.interval.ms` is a broker setting, and not one that can be changed on a running broker:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --alter --add-config log.retention.check.interval.ms=5000
Error while executing config command with args '--bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --alter --add-config log.retention.check.interval.ms=5000'
java.util.concurrent.ExecutionException: org.apache.kafka.common.errors.InvalidRequestException: Cannot update these configs dynamically: [log.retention.check.interval.ms]
	at java.base/java.util.concurrent.CompletableFuture.wrapInExecutionException(CompletableFuture.java:345)
	at java.base/java.util.concurrent.CompletableFuture.reportGet(CompletableFuture.java:440)
	at java.base/java.util.concurrent.CompletableFuture.get(CompletableFuture.java:2117)
	at org.apache.kafka.common.internals.KafkaFutureImpl.get(KafkaFutureImpl.java:173)
	at org.apache.kafka.tools.ConfigCommand.alterResourceConfig(ConfigCommand.java:611)
	at org.apache.kafka.tools.ConfigCommand.alterConfig(ConfigCommand.java:259)
	at org.apache.kafka.tools.ConfigCommand.processCommand(ConfigCommand.java:218)
	at org.apache.kafka.tools.ConfigCommand.main(ConfigCommand.java:140)
Caused by: org.apache.kafka.common.errors.InvalidRequestException: Cannot update these configs dynamically: [log.retention.check.interval.ms]
```

The tool repeats the command it ran, then prints the Java exception with its stack trace. The line that matters is the cause, `InvalidRequestException: Cannot update these configs dynamically: [log.retention.check.interval.ms]`: the broker received the request and refused it, and nothing changed.

The broker configs page lists its update mode as **read-only**: only a restart picks it up. Every broker setting has one of three modes: `read-only` (restart), `per-broker` (`--entity-name 1`), or `cluster-wide` (`--entity-default`, for every broker at once). Stop the lab's node, add the line to its config and start it again with the sandbox's start script, which waits until it answers. The sandbox puts the config back when you reset it.

```sh runnable
kafka-server-stop.sh --node-id=1
timeout 60 sh -c 'while pgrep -f "kafka[.]Kafka /etc/kafka/server.properties" >/dev/null; do sleep 1; done'
echo 'log.retention.check.interval.ms=5000' >> /etc/kafka/server.properties
/usr/local/lib/sandbox/start.d/kafka
```

- **`kafka-server-stop.sh --node-id=1`** asks only the process with `node.id=1` to stop, as in [[installing-kafka]].
- The **`timeout 60 sh -c '...'`** line waits until the process is gone, for at most a minute. The `[.]` in the pattern matches a dot but not itself, so `pgrep` does not find its own `sh -c`.
- The **`echo`** appends the setting; the last value in a properties file wins.
- **`/usr/local/lib/sandbox/start.d/kafka`** starts the node the way the sandbox does at boot, with its 256 MB heap, and returns when it answers.

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all | grep 'log.retention.check'
  log.retention.check.interval.ms=5000 sensitive=false synonyms={STATIC_BROKER_CONFIG:log.retention.check.interval.ms=5000, DEFAULT_CONFIG:log.retention.check.interval.ms=300000}
```

`STATIC_BROKER_CONFIG` is a value from the broker's properties file, ahead of the `DEFAULT_CONFIG` of 300000 ms. Topics and their data survived the restart; they are on disk.

## Expiring by time

A topic that keeps records for 20 seconds, and removes the files one second after that:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic expiring --config retention.ms=20000 --config file.delete.delay.ms=1000
Created topic expiring.

$ printf 'a\nb\nc\nd\ne\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic expiring

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic expiring --time earliest
expiring:0:0
```

Five records, offsets 0 to 4, the earliest offset 0. Wait until the earliest offset reaches 5, for at most two minutes:

```console runnable
$ timeout 120 sh -c 'until kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic expiring --time earliest | grep -qx expiring:0:5; do sleep 2; done'

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic expiring --time earliest; kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic expiring --time latest
expiring:0:5
expiring:0:5
```

The `until` loop prints nothing; it returns as soon as `grep -qx` finds the line `expiring:0:5`. Expect it to take 20 to 30 seconds: 20 for the records to expire, then up to 5 for the next check.

The earliest and latest offsets are both 5: the partition holds no records, and the next one will be offset 5. The offsets of the deleted records are never used again. On disk:

```console runnable
$ ls /var/lib/kafka/data/expiring-0
00000000000000000005.log	leader-epoch-checkpoint
00000000000000000005.snapshot	partition.metadata
00000000000000000005.timeindex
```

Segment `0` was the active segment, holding every record, and it went anyway: the broker rolled a new one at the log end offset, 5, then deleted segment `0`. Its files are already gone, `.deleted` copies included, since this topic waits only one second. What is left is the new segment `5`, empty, with the producer snapshot its roll wrote. It has no `.index` yet: the broker opens a segment's index files lazily, the first time something needs them. The retention check read the new segment's time index to learn its newest timestamp, which created `00000000000000000005.timeindex`; nothing has read or written its offset index, so that file does not exist yet. The broker's log tells the story:

```console runnable
$ grep 'expiring-0' /var/log/kafka/server.log | grep -E 'Rolled|Deleting segment|log start offset' | cut -c1-200
[2026-11-14 15:19:05,328] INFO [LocalLog partition=expiring-0, dir=/var/lib/kafka/data/expiring-0] Rolled new log segment at offset 5 in 3 ms. (org.apache.kafka.storage.internals.log.LocalLog)
[2026-11-14 15:19:05,335] INFO [UnifiedLog partition=expiring-0, dir=/var/lib/kafka/data] Incremented log start offset to 5 due to segment deletion (org.apache.kafka.storage.internals.log.UnifiedLog)
[2026-11-14 15:19:05,337] INFO [UnifiedLog partition=expiring-0, dir=/var/lib/kafka/data] Deleting segment LogSegment(baseOffset=0, size=101, lastModifiedTime=1794669522871, largestRecordTimestamp=179
[2026-11-14 15:19:06,343] INFO [LocalLog partition=expiring-0, dir=/var/lib/kafka/data/expiring-0] Deleting segment files LogSegment(baseOffset=0, size=101, lastModifiedTime=1794669522871, largestReco
```

`cut -c1-200` keeps the first 200 characters of each line; the third goes on to give the segment's largest record timestamp and the reason it was deleted, the 20000 ms retention time. In order, within 10 milliseconds: the roll of the new segment `5` (logged by `LocalLog`, which manages the segment files), the log start offset moving to 5, and the deletion of segment `0`, 101 bytes for five one-letter records (logged by `UnifiedLog`, the partition's log as a whole). Then one second later, `file.delete.delay.ms`, the line `Deleting segment files`: the `.deleted` files going from disk.

## Trimming by size

A topic whose partition may hold about 2 MiB, in 1 MiB segments, given 5 MB:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic capped --config segment.bytes=1048576 --config retention.bytes=2097152 --config file.delete.delay.ms=1000
Created topic capped.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic capped --num-records 5000 --record-size 1000 --throughput -1 >/dev/null

$ timeout 120 sh -c 'until kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic capped --time earliest | grep -qv ":0$"; do sleep 2; done'

$ ls /var/lib/kafka/data/capped-0 | grep '\.log$'
00000000000000002048.log
00000000000000003072.log
00000000000000004096.log

$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list capped | tail -1 | grep -o '"size":[0-9]*'
"size":2989853
```

The `grep -qv ":0$"` waits until the earliest offset is no longer 0. Five segments were written: four full ones of 1037120 bytes, 1024 records each as in the second lesson, and the active `4096` with the last 904 records, 915613 bytes. That is 5064093 bytes, 2966941 over the 2097152-byte limit. The size pass deleted segment `0`, leaving the partition 1929821 bytes over; then segment `1024`, leaving it 892701 over; and stopped at `2048`, because deleting its 1037120 bytes would take the partition **below** 2 MiB. Three segments remain, and `kafka-log-dirs.sh` reports their 2989853 bytes. So a partition trimmed by size keeps between `retention.bytes` and `retention.bytes` plus one segment: here about 2.85 MiB for a 2 MiB limit.

## What it means for readers and for disks

- **Data stays longer than the setting.** By time, a segment goes when its *newest* record expires, so its oldest record can live up to `retention.ms` plus the time the segment was active, up to `segment.ms`, plus up to one check interval. By size, a partition keeps up to one segment more than `retention.bytes`. Retention is a lower bound on how long data stays, never an upper one. A law that requires deleting data after 30 days needs `retention.ms` and `segment.ms` set with that in mind.
- **Readers behind the log start offset jump.** A consumer whose next offset has been deleted gets an `OFFSET_OUT_OF_RANGE` error, and its `auto.offset.reset` decides what happens: `earliest` restarts at the log start offset, skipping what was lost; `latest` skips to the end; `none` makes the application handle it ([consumer configs](https://kafka.apache.org/44/configuration/consumer-configs/)). [[consumer-groups]] sets it.
- **A timestamp in the future pins a segment.** A record stamped next year makes its segment's largest timestamp next year, and time retention keeps that segment and every one after it. `message.timestamp.after.max.ms` (one hour by default) refuses such records, and `LogAppendTime` makes them impossible.
- **The disk has to hold more than the limits.** Plan for `retention.bytes` plus a segment per partition, plus the `.deleted` files waiting out their minute.

```mistakes
- **Reading `retention.bytes` as a topic limit.** It is per partition, per replica.
- **Expecting records to vanish at exactly `retention.ms`.** Whole segments go, after the newest record expires, at the next check.
- **Changing `log.retention.check.interval.ms` with `kafka-configs.sh`.** It is read-only; it needs the config file and a restart.
- **Expecting an idle topic to keep its last records for ever.** When all of them expire, the broker rolls a new segment and deletes the active one too.
- **Treating retention as guaranteed deletion.** It is a minimum time kept; size `segment.ms` and the check interval for a deadline.
```

## Practice

```quiz
id: rt-time-rule
question: When may time retention delete a closed segment?
options:
  - When its oldest record is older than `retention.ms`
  - text: When its newest record is older than `retention.ms`
    correct: true
  - When it was created more than `retention.ms` ago
  - When every consumer has read it
explain: The broker compares its time with the segment's largest record timestamp.
```

```quiz
id: rt-size-rule
question: "A partition has `retention.bytes=2097152` and 1 MiB segments. How much does it keep after the size pass?"
options:
  - Exactly 2 MiB
  - Less than 2 MiB
  - text: At least 2 MiB, and up to about one segment more
    correct: true
  - Only the active segment
explain: A segment goes only if the partition stays at or above the limit without it.
```

```quiz
id: rt-active
question: Every record of a partition, all in its active segment, has passed `retention.ms`. What does the broker do at the next check?
options:
  - Nothing; the active segment is never deleted
  - text: Rolls a new empty segment at the log end offset, then deletes the old one
    correct: true
  - Deletes the records inside the segment
  - Deletes the partition
explain: A partition always keeps one segment; the new one is named after the next offset.
```

```quiz
id: rt-deleted
question: What happens right after the broker decides to delete a segment?
options:
  - The files are removed at once
  - text: The log start offset moves past it and its files are renamed with `.deleted`; they are removed after `file.delete.delay.ms`
    correct: true
  - Consumers reading it are disconnected
  - It is moved to tiered storage
explain: The delay lets reads already under way finish.
```

```quiz
id: rt-check
question: How do you make a broker check retention every 5 seconds?
options:
  - "`kafka-configs.sh --entity-type topics --alter --add-config log.retention.check.interval.ms=5000`"
  - "`kafka-configs.sh --entity-type brokers --entity-name 1 --alter --add-config log.retention.check.interval.ms=5000`"
  - text: Set `log.retention.check.interval.ms=5000` in the broker's config file and restart it
    correct: true
  - It cannot be changed
explain: It is a read-only broker config.
```

```task
id: rt-expire
title: Fifteen seconds of sessions
goal: |
  The topic `sessions` holds 10 records. Make it keep records for 15 seconds (`retention.ms` = 15000), without recreating it, and let retention delete them all. The setup has made the lab's node check retention every 5 seconds.
setup: |
  @include shared/fast-retention.sh
  t=sessions
  opts="--partitions 1"
  @include shared/fresh-topic.sh
  seq 1 10 | sed 's/^/session-/' | kcat -b localhost:9092 -P -t sessions
hints:
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name sessions --alter --add-config retention.ms=15000`"
  - "Watch with `kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sessions --time earliest`; it reaches 10 within half a minute."
checks:
  - name: sessions keeps records 15 seconds
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name sessions --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:retention\.ms=[0-9-]*'
    expect: "DYNAMIC_TOPIC_CONFIG:retention.ms=15000"
  - name: every record has been deleted, and the next offset is still 10
    run: |
      kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sessions --time earliest 2>/dev/null
      kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sessions --time latest 2>/dev/null
    expect: |
      sessions:0:10
      sessions:0:10
    within: 120
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name sessions --alter --add-config retention.ms=15000
```

```task
id: rt-cap
title: One megabyte of telemetry
goal: |
  The topic `telemetry` has 1 MiB segments and about 4 MB of records. Without recreating it, limit its partition to 1 MiB (`retention.bytes` = 1048576) and let retention delete its oldest segments. The setup has made the lab's node check retention every 5 seconds.
setup: |
  @include shared/fast-retention.sh
  t=telemetry
  opts="--partitions 1 --config segment.bytes=1048576"
  @include shared/fresh-topic.sh
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic telemetry --num-records 4000 --record-size 1000 --throughput -1 >/dev/null 2>&1
hints:
  - "`kafka-configs.sh ... --entity-name telemetry --alter --add-config retention.bytes=1048576`"
  - "The earliest offset moves past 0 within half a minute: `kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic telemetry --time earliest`."
checks:
  - name: telemetry keeps 1 MiB per partition
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name telemetry --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:retention\.bytes=[0-9-]*'
    expect: "DYNAMIC_TOPIC_CONFIG:retention.bytes=1048576"
  - name: the oldest segments are gone
    run: |
      e=$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic telemetry --time earliest 2>/dev/null | cut -d: -f3)
      [ "${e:-0}" -gt 0 ] && echo trimmed || echo "earliest offset ${e:-unknown}"
    expect: trimmed
    within: 120
  - name: the newest records are all still there
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic telemetry --time latest 2>/dev/null
    expect: "telemetry:0:4000"
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name telemetry --alter --add-config retention.bytes=1048576
```
