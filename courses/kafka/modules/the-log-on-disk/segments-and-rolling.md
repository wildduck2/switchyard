---
id: segments-and-rolling
title: Segments and rolling
summary: "A partition's log is not one file but a row of segments, and only the last one, the active segment, is written. The broker closes it and starts a new one when it reaches segment.bytes, when its records span segment.ms, or when its index fills. Make segments roll by size and by time, watch the broker log it, and change the settings on a live topic with kafka-configs.sh."
minutes: 35
objectives:
  - Explain why a partition's log is split into segments, and which one is active
  - Name the four things that roll a segment, and the settings behind them
  - Roll segments by size with a 1 MiB `segment.bytes`, and by time with `segment.ms`
  - "Say what a roll leaves behind: a trimmed index, a producer snapshot and a log line"
  - Set, read and remove topic configs on a live topic with `kafka-configs.sh`
sources:
  - title: "Implementation: log"
    url: https://kafka.apache.org/44/implementation/log/
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "LogSegment.java (shouldRoll)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/LogSegment.java
  - title: "ProducerPerformance.java (the source of kafka-producer-perf-test.sh)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/tools/src/main/java/org/apache/kafka/tools/ProducerPerformance.java
---

## Why a log is split

A partition grows at its end and is trimmed at its start. If it were one file, trimming would mean rewriting the file. So the broker keeps the log as a row of **segments**: each is a file of records, and the newest one, the **active segment**, is the only one written. When it is big enough or old enough, the broker **rolls**: it closes the active segment, which from then on is never written again, and starts a new one named after the next offset.

The implementation page describes it: "The log allows serial appends which always go to the last file. This file is rolled over to a fresh file when it reaches a configurable size" ([implementation](https://kafka.apache.org/44/implementation/log/)). Everything that removes old data works on whole closed segments: retention deletes the oldest files (the fifth lesson), and compaction rewrites closed ones ([[compaction-and-tables]]). The segment is the unit of everything the broker does to old data.

## What rolls a segment

Before each append, the broker asks the active segment whether it should roll. In the 4.4 source (`LogSegment.shouldRoll`), four things make it roll:

| Trigger | Setting (topic, broker default) | Default |
| --- | --- | --- |
| The segment would grow past its size limit with this batch | `segment.bytes`, `log.segment.bytes` | 1 GiB (1073741824) |
| The segment's records span too much time | `segment.ms`, `log.roll.ms` / `log.roll.hours` | 7 days (604800000 ms) |
| The offset index or the time index is full | `segment.index.bytes`, `log.index.size.max.bytes` | 10 MiB |
| The new offsets are too far from the base offset to store as 4-byte relative offsets | (none) | 2^31 - 1 offsets |

Three details matter:

- **The roll happens on an append.** Nothing rolls an idle partition by time; a segment that nobody writes to stays active, however old. Retention has its own way round that, in the fifth lesson.
- **Time is the records' time.** The time check compares the newest timestamp in the incoming batch with the timestamp of the segment's first record, not the wall clock, so a segment rolls when its *records* span `segment.ms`.
- **`segment.jitter.ms`** (default 0) subtracts a random amount, up to that many milliseconds, from `segment.ms` for each segment, so that thousands of partitions created together do not all roll in the same second.

## Rolling by size

`segment.bytes` has a floor. Try a tiny segment:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic rolling --config segment.bytes=102400
Error while executing topic command : Invalid value 102400 for configuration segment.bytes: Value must be at least 1048576
[2026-11-14 15:16:58,358] ERROR org.apache.kafka.common.config.ConfigException: Invalid value 102400 for configuration segment.bytes: Value must be at least 1048576
	at org.apache.kafka.common.config.ConfigDef$Range.ensureValid(ConfigDef.java:1013)
	at org.apache.kafka.common.config.ConfigDef.parseValue(ConfigDef.java:553)
	at org.apache.kafka.common.config.ConfigDef.parse(ConfigDef.java:529)
	at org.apache.kafka.storage.internals.log.LogConfig.validate(LogConfig.java:681)
	at org.apache.kafka.storage.internals.log.LogConfig.validate(LogConfig.java:672)
	at org.apache.kafka.tools.TopicCommand.parseTopicConfigsToBeAdded(TopicCommand.java:170)
	at org.apache.kafka.tools.TopicCommand$CommandTopicPartition.<init>(TopicCommand.java:256)
	at org.apache.kafka.tools.TopicCommand$TopicService.createTopic(TopicCommand.java:437)
	at org.apache.kafka.tools.TopicCommand.execute(TopicCommand.java:105)
	at org.apache.kafka.tools.TopicCommand.mainNoExit(TopicCommand.java:90)
	at org.apache.kafka.tools.TopicCommand.main(TopicCommand.java:85)
 (org.apache.kafka.tools.TopicCommand)
```

The tool prints the reason on its first line, then logs the same exception again as an `ERROR` with its Java stack trace: the first line is the one to read. The check is `LogConfig.validate`, run by the tool itself before it sends anything, so no topic was created.

Since Kafka 4.0 a segment is at least 1 MiB (1048576 bytes); the topic configs page lists `segment.bytes` with "Valid Values: [1048576,...]". Use exactly that:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic rolling --config segment.bytes=1048576
Created topic rolling.
```

Three megabytes will fill three segments. `kafka-producer-perf-test.sh` writes many records fast, which is what it is for; [[performance-testing]] covers it fully. Here it writes 3000 records of 1000 bytes each:

```console runnable
$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic rolling --num-records 3000 --record-size 1000 --throughput -1
3000 records sent, 4279.600571 records/sec (4.08 MB/sec), 265.64 ms avg latency, 394.00 ms max latency, 283 ms 50th, 339 ms 95th, 346 ms 99th, 351 ms 99.9th.
```

- **`--num-records 3000 --record-size 1000`**: 3000 records whose values are 1000 bytes of letters, with no key.
- **`--throughput -1`**: as fast as it can; a positive number caps the records per second.
- The line reports the records per second and the latency percentiles of the sends. Yours will differ; the lab's machine is small and shared.

```console runnable
$ ls -l /var/lib/kafka/data/rolling-0
total 3016
-rw-r--r-- 1 learner learner      504 Nov 14 15:17 00000000000000000000.index
-rw-r--r-- 1 learner learner  1037120 Nov 14 15:17 00000000000000000000.log
-rw-r--r-- 1 learner learner      288 Nov 14 15:17 00000000000000000000.timeindex
-rw-r--r-- 1 learner learner      504 Nov 14 15:17 00000000000000001024.index
-rw-r--r-- 1 learner learner  1037120 Nov 14 15:17 00000000000000001024.log
-rw-r--r-- 1 learner learner       56 Nov 14 15:17 00000000000000001024.snapshot
-rw-r--r-- 1 learner learner      228 Nov 14 15:17 00000000000000001024.timeindex
-rw-r--r-- 1 learner learner 10485760 Nov 14 15:17 00000000000000002048.index
-rw-r--r-- 1 learner learner   964228 Nov 14 15:17 00000000000000002048.log
-rw-r--r-- 1 learner learner       56 Nov 14 15:17 00000000000000002048.snapshot
-rw-r--r-- 1 learner learner 10485756 Nov 14 15:17 00000000000000002048.timeindex
-rw-r--r-- 1 learner learner        8 Nov 14 15:17 leader-epoch-checkpoint
-rw-r--r-- 1 learner learner       43 Nov 14 15:17 partition.metadata
```

Three segments, named after their base offsets 0, 1024 and 2048: 1024 records each in the first two, and the last 952 in the active one. Read it from the top:

- **Each closed `.log` is just under 1 MiB**: 1037120 bytes, against a limit of 1048576. The broker rolls *before* an append that would take the segment past `segment.bytes`, and appends whole batches, so a segment ends one batch short of the limit. The perf test's producer fills batches of 16 records (its `batch.size` is 16384 bytes and each record takes about 1009), so a batch is 16205 bytes; 64 of them are 1037120 bytes, and a 65th would make 1053325, past the limit.
- **The closed segments' indexes are small.** When a segment stops being active, its index files are trimmed to what they hold. 504 bytes is 63 offset-index entries of 8 bytes: the broker adds an entry once more than 4096 bytes (`index.interval.bytes`) have been written since the last one, so with 16 KB batches every batch but the first gets one. The time indexes, 288 and 228 bytes, hold 24 and 19 entries of 12 bytes: a time-index entry is only added when the newest timestamp has moved on since the last entry, and many batches were sent within the same millisecond. Only the active segment, `2048`, still has the 10 MB preallocated ones.
- **`.snapshot` files appeared**, one per roll, named after the new segment's base offset. Each records the producer state at that offset: which producer IDs had written and their last sequence numbers. Each is 56 bytes: a 10-byte header and one 46-byte entry, for the perf test's one producer. The perf test's producer is idempotent, as every Java producer is by default since Kafka 3.0, so there is state to keep. After a crash the broker loads the newest snapshot and replays only the segments after it, instead of the whole log. [[delivery-guarantees]] explains the sequence numbers.
- The active segment is the one with the highest base offset; nothing marks it in the name.

The broker logs every roll in its log, `/var/log/kafka/server.log`:

```console runnable
$ grep 'Rolled new log segment' /var/log/kafka/server.log | grep rolling-0
[2026-11-14 15:17:03,040] INFO [LocalLog partition=rolling-0, dir=/var/lib/kafka/data/rolling-0] Rolled new log segment at offset 1024 in 3 ms. (org.apache.kafka.storage.internals.log.LocalLog)
[2026-11-14 15:17:03,123] INFO [LocalLog partition=rolling-0, dir=/var/lib/kafka/data/rolling-0] Rolled new log segment at offset 2048 in 1 ms. (org.apache.kafka.storage.internals.log.LocalLog)
```

Each line comes from `LocalLog`, the class that holds a partition's segments (the logger's full name is in brackets at the end). The two rolls came 83 milliseconds apart: the whole write took well under a second. The line names the partition and its directory, the base offset of the new segment, and how long the roll took: closing a segment means trimming and flushing its indexes, writing a snapshot and opening three new files.

## Changing a live topic: kafka-configs.sh

`kafka-topics.sh --config` sets configs at creation. On an existing topic, `kafka-configs.sh` reads and changes them, and the change takes effect without restarting anything:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name rolling --describe
Dynamic configs for topic rolling are:
  segment.bytes=1048576 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:segment.bytes=1048576, DEFAULT_CONFIG:log.segment.bytes=1073741824}
```

Only `segment.bytes` is listed: it is the one config set on this topic. The cluster-wide `min.insync.replicas=1` that `kafka-topics.sh --describe` shows is not a topic config, so it is not here.

- **`--entity-type topics --entity-name rolling`**: what to configure. Other entity types include `brokers`, `clients`, `users`, `ips` and `groups`.
- **`--describe`** lists the configs set on the topic itself. Add `--all` to list every config with its effective value.
- **`sensitive=false`**: the value is not a password, so it is shown.
- **`synonyms`**: every place the value could come from, highest priority first. `DYNAMIC_TOPIC_CONFIG` is the value set on this topic; `DEFAULT_CONFIG:log.segment.bytes=1073741824` is the broker's default it overrides. A topic config is named without `log.`; its broker default usually has it.

Change and remove configs with `--alter`:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name rolling --alter --add-config segment.ms=3600000,segment.jitter.ms=60000
Completed updating config for topic rolling.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name rolling --alter --delete-config segment.jitter.ms
Completed updating config for topic rolling.
```

**`--add-config`** takes `name=value` pairs separated by commas; a value that itself contains commas goes in square brackets, `name=[a,b]`. **`--delete-config`** takes names and puts each one back to the broker's default. Neither changes segments already closed; the new limits apply from the next append.

## Rolling by time

`segment.ms` is at least 1 millisecond, so a short one is easy to see. Make a topic whose segments span at most 10 seconds of records, write one record, wait a little longer than that, and write another:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic ticking --config segment.ms=10000
Created topic ticking.

$ echo first | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ticking

$ sleep 11

$ echo second | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ticking

$ ls /var/lib/kafka/data/ticking-0 | grep '\.log$'
00000000000000000000.log
00000000000000000001.log
```

`second`'s timestamp was 11 seconds after `first`'s, the first record of the active segment, so the broker rolled before appending it, and `second` is the only record of segment `1`. Had nobody written `second`, segment `0` would have stayed active indefinitely.

## Choosing segment sizes

The defaults, 1 GiB or 7 days, suit busy topics. The choice trades two costs:

- **Smaller segments** let retention and compaction act at a finer grain, since they only remove whole closed segments. But each segment is three open files and two memory maps, so a broker with 10,000 partitions of tiny segments holds a great many file handles and maps, and the operating system's limits (`ulimit -n`, `vm.max_map_count`) start to matter ([hardware and OS](https://kafka.apache.org/44/operations/hardware-and-os/)).
- **Larger segments** mean fewer files, but data stays until a whole segment can go: a quiet topic with 1 GiB segments may keep data well past its retention, because its active segment is never full.

A low-traffic topic with short retention is the case where `segment.ms` earns its keep: it closes segments by time so retention can remove them.

```mistakes
- **Setting `segment.bytes` below 1 MiB.** Kafka 4 refuses it; 1048576 is the minimum.
- **Expecting `segment.ms` to roll an idle partition.** Rolling happens on an append; without writes the active segment stays.
- **Expecting a config change to rewrite old segments.** New limits apply from the next append.
- **Making segments tiny on a broker with many partitions.** Every segment costs open files and memory maps.
- **Forgetting `--entity-type topics`.** `kafka-configs.sh` configures many kinds of entity and needs to be told which.
```

## Practice

```quiz
id: sr-active
question: Which segment of a partition does the broker append to?
options:
  - The one with the lowest base offset
  - The smallest one
  - text: The active segment, the one with the highest base offset
    correct: true
  - Any segment with free space
explain: Closed segments are never written again.
```

```quiz
id: sr-triggers
question: Which of these make the broker roll a new segment?
options:
  - text: The next batch would take the segment past `segment.bytes`
    correct: true
  - text: The incoming records' timestamps are `segment.ms` past the segment's first record
    correct: true
  - text: The segment's offset index or time index is full
    correct: true
  - A consumer reaches the end of the segment
  - The broker's clock passes `segment.ms` while nobody writes
explain: Rolls happen on appends, by size, record time, a full index, or offsets too far from the base.
```

```quiz
id: sr-min
question: What is the smallest `segment.bytes` Kafka 4.4 accepts?
options:
  - 4096 bytes
  - 102400 bytes
  - text: 1048576 bytes (1 MiB)
    correct: true
  - 1073741824 bytes (1 GiB)
explain: 1 GiB is the default; 1 MiB is the floor.
```

```quiz
id: sr-synonym
question: "`kafka-configs.sh --describe` prints `synonyms={DYNAMIC_TOPIC_CONFIG:segment.ms=3600000, DEFAULT_CONFIG:log.roll.hours=168}`. Which value applies to the topic?"
options:
  - text: 3600000 ms, set on the topic
    correct: true
  - 168 hours, the broker default
  - The smaller of the two
  - Neither until the broker restarts
explain: Synonyms are listed highest priority first, and a topic config takes effect at once.
```

```task
id: sr-roll
title: Three segments at least
goal: |
  Create the topic `metrics` with one partition and 1 MiB segments (`segment.bytes` = 1048576), then write at least 3000 records of 1000 bytes to it, so that its partition has at least three segments.
setup: |
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic metrics >/dev/null 2>&1
  timeout 60 sh -c "while kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx metrics; do sleep 1; done"
hints:
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic metrics --config segment.bytes=1048576`"
  - "`kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic metrics --num-records 3000 --record-size 1000 --throughput -1`"
checks:
  - name: metrics has 1 MiB segments set on the topic
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name metrics --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:segment\.bytes=[0-9]*'
    expect: "DYNAMIC_TOPIC_CONFIG:segment.bytes=1048576"
  - name: its partition has three segments or more
    run: |
      n=$(ls /var/lib/kafka/data/metrics-0/*.log 2>/dev/null | wc -l)
      [ "$n" -ge 3 ] && echo "3 or more" || echo "$n segments"
    expect: 3 or more
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic metrics --config segment.bytes=1048576
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic metrics --num-records 3000 --record-size 1000 --throughput -1
```

```task
id: sr-alter
title: Hourly segments on a live topic
goal: |
  The topic `audit` exists with the broker's defaults. Without recreating it, make its segments roll after one hour of records (`segment.ms` = 3600000), with up to one minute of jitter (`segment.jitter.ms` = 60000).
setup: |
  t=audit
  opts="--partitions 1"
  @include shared/fresh-topic.sh
  kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic audit | head -1 | sed 's/.*TopicId: \([^[:space:]]*\).*/\1/' > /tmp/audit-topic-id
hints:
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name audit --alter --add-config ...`"
  - Two configs go in one `--add-config`, separated by a comma.
checks:
  - name: audit sets segment.ms and segment.jitter.ms
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name audit --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:segment\.[a-z.]*=[0-9]*' | sort
    expect: |
      DYNAMIC_TOPIC_CONFIG:segment.jitter.ms=60000
      DYNAMIC_TOPIC_CONFIG:segment.ms=3600000
  - name: it is still the same topic, created by the setup
    run: |
      a=$(cat /tmp/audit-topic-id 2>/dev/null)
      b=$(kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic audit 2>/dev/null | head -1 | sed 's/.*TopicId: \([^[:space:]]*\).*/\1/')
      [ -n "$a" ] && [ "$a" = "$b" ] && echo same || echo "setup made $a, now $b"
    expect: same
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name audit --alter --add-config segment.ms=3600000,segment.jitter.ms=60000
```
