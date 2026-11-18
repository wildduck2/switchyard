---
id: the-log-cleaner
title: The log cleaner
summary: "Compaction is done by the log cleaner, background threads that pick the dirtiest compacted log, map the latest offset of each key in its head, and recopy its closed segments without the records that map overrides. Follow one pass through log-cleaner.log and the checkpoint file, compute the dirty ratio that decides when a log is cleaned, see why the active segment and the last stable offset stop the cleaner, and tune it with the log.cleaner.* broker settings and the per-topic lags."
minutes: 40
objectives:
  - Follow a cleaner thread through choosing a log, building the offset map, recopying segments and swapping them in
  - Compute a log's dirty ratio and say when `min.cleanable.dirty.ratio` and `max.compaction.lag.ms` make it cleanable
  - Name the three things that bound what the cleaner may clean, the active segment first
  - Read a pass in `/var/log/kafka/log-cleaner.log` and the cleaner's `cleaner-offset-checkpoint`
  - Set `log.cleaner.*` broker settings dynamically, and the per-topic `min.compaction.lag.ms`, `max.compaction.lag.ms` and `segment.ms`
sources:
  - title: "Design: log compaction"
    url: https://kafka.apache.org/44/design/design/#log-compaction
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "LogCleaner.java"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/LogCleaner.java
  - title: "LogCleanerManager.java (choosing a log, cleanable offsets)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/LogCleanerManager.java
  - title: "Cleaner.java (one cleaning pass)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/Cleaner.java
  - title: "log4j2.yaml (Kafka's logging config)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/config/log4j2.yaml
---

## The cleaner's loop

Every broker runs `log.cleaner.threads` cleaner threads, one by default, named `kafka-log-cleaner-thread-0` and up. Each loops in the same way ([LogCleaner.java](https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/LogCleaner.java)):

1. **Grab the filthiest log.** Of all partitions whose policy includes `compact`, take those that are cleanable (below), and pick the one with the highest dirty ratio. The docs: "It chooses the log that has the highest ratio of log head to log tail" ([design](https://kafka.apache.org/44/design/design/#log-compaction)).
2. **Clean it**, or, if no log is cleanable, sleep for **`log.cleaner.backoff.ms`**, 15 seconds by default. That sleep is the wait you saw in the first lesson.
3. **Apply retention to the compacted logs**: for `compact,delete` topics, deleting old segments by time and size is done here, in the cleaner thread, not by the retention task of [[the-log-on-disk]].

A pass (`Cleaner.doClean` in [Cleaner.java](https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/Cleaner.java)) has two halves:

- **Build the offset map.** Read the dirty part of the log, the head, from the **first dirty offset** to the **first uncleanable offset**, and record for each key the offset of its latest record. The map "is essentially just a space-compact hash table. It uses exactly 24 bytes per entry": a 16-byte MD5 hash of the key and an 8-byte offset.
- **Recopy.** Read the log "from beginning to end removing keys which have a later occurrence in the log." A record is kept if its offset is at least the map's offset for its key, so the latest one stays and older ones go. Records past the end of the map are kept as they are. Small segments are grouped, up to `segment.bytes` per group, into one new segment, so cleaning many small segments leaves fewer, bigger ones.

The new segment is written under a temporary name, `.cleaned`, renamed `.swap`, then swapped into the log in place of the old ones, which get the `.deleted` suffix and go after `file.delete.delay.ms`: the files [[the-log-on-disk]] listed in a partition's directory. "New, clean segments are swapped into the log immediately so the additional disk space required is just one additional log segment (not a full copy of the log)." Reads go on throughout: "Cleaning does not block reads."

Each pass recopies the whole cleanable range, the tail included: the tail may hold keys the new head overrides.

## What the cleaner may not clean

The first uncleanable offset is the smallest of three ([LogCleanerManager.java](https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/LogCleanerManager.java), `cleanableOffsets`):

| Bound | Why |
| --- | --- |
| The base offset of the **active segment** | "the active segment is always uncleanable": the broker is still appending to it |
| The **last stable offset** | records of transactions still open may be aborted, so they cannot be compacted yet ([[transactions-and-exactly-once]]); without transactions it is the high watermark |
| The first segment whose newest record is younger than **`min.compaction.lag.ms`** | the head is kept uncompacted at least that long |

The active segment rule is the one that surprises people. A compacted topic with the default 1 GiB `segment.bytes` and 7-day `segment.ms` that receives a few kilobytes a day is never compacted for a week. The design docs spell out the consequence: "records become eligible for compaction only through active segment rolling."

## When a log is cleanable

A log's **dirty ratio** is the bytes of its cleanable dirty segments divided by those plus the bytes of its clean tail. With a clean tail of 600 MB and 400 MB of closed dirty segments, it is 400 / 1000 = 0.4. A log is cleanable when either holds:

- its dirty ratio is above **`min.cleanable.dirty.ratio`** (topic; broker default `log.cleaner.min.cleanable.ratio`, 0.5), or
- it has dirty records in closed segments older than **`max.compaction.lag.ms`** (default `9223372036854775807`, never), and some bytes to clean.

The 0.4 log above is not cleaned at the default 0.5, and neither is one at exactly 0.5: the ratio must be above the setting ([LogCleanerManager.java](https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/LogCleanerManager.java), `grabFilthiestCompactedLog`). The topic configs page puts the trade: the default "bounds the maximum space wasted in the log by duplicates (at 50% at most 50% of the log could be duplicates). A higher ratio will mean fewer, more efficient cleanings but will mean more wasted space in the log" ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)). The lab's 0.01 cleans at almost any new data, which is wasteful at scale and fine on a toy.

`max.compaction.lag.ms` does a second thing on compacted topics: it also rolls the active segment. "the effective time-based roll threshold is the smaller of `segment.ms` and `max.compaction.lag.ms`" ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)). So it bounds the whole delay, from a write to the record being cleanable, which `min.cleanable.dirty.ratio` alone cannot do for a quiet topic. It is still "not a hard guarantee since it is still subjected to the availability of log cleaner threads and the actual compaction time."

## One pass, in the cleaner's log

Write three rounds of prices a second apart, so each one rolls a segment:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic prices --partitions 1 --config cleanup.policy=compact --config segment.ms=100 --config min.cleanable.dirty.ratio=0.01 --config file.delete.delay.ms=1000
Created topic prices.

$ for p in 100 101 102; do printf "gold:$p\nsilver:$((p / 10))\n" | kcat -b localhost:9092 -P -t prices -K:; sleep 1; done

$ ls /var/lib/kafka/data/prices-0 | grep '\.log$'
00000000000000000000.log
00000000000000000002.log
00000000000000000004.log
```

`gold` and `silver` three times each, offsets 0 to 5. Segments `0` and `2` are closed; the cleaner may already compact them. `4`, holding the latest prices, is active. Roll it with one more record and wait until the topic holds three records; the wait gives up after two minutes, so a cleaner that never runs cannot hang the terminal:

```console runnable
$ echo 'copper:9' | kcat -b localhost:9092 -P -t prices -K:

$ timeout 120 sh -c 'until [ "$(kcat -b localhost:9092 -C -t prices -o beginning -e -q 2>/dev/null | wc -l)" -eq 3 ]; do sleep 2; done'

$ kcat -b localhost:9092 -C -t prices -o beginning -e -q -f '%o %k=%s\n' 2>/dev/null
4 gold=102
5 silver=10
6 copper=9
```

The cleaner logs to its own file. Kafka's logging config sends the loggers of `org.apache.kafka.storage.internals.log.LogCleaner`, its `CleanerThread` and `Cleaner` to `log-cleaner.log` ([log4j2.yaml](https://raw.githubusercontent.com/apache/kafka/4.4/config/log4j2.yaml)), in the lab `/var/log/kafka/log-cleaner.log`:

```console runnable
$ grep -A9 'prices-0' /var/log/kafka/log-cleaner.log | cut -c1-220
[2026-11-14 19:19:12,572] INFO Cleaner 0: Beginning cleaning of log prices-0 (org.apache.kafka.storage.internals.log.Cleaner)
[2026-11-14 19:19:12,573] INFO Cleaner 0: Building offset map for prices-0... (org.apache.kafka.storage.internals.log.Cleaner)
[2026-11-14 19:19:12,614] INFO Cleaner 0: Building offset map for log prices-0 for 3 segments in offset range [0, 6). (org.apache.kafka.storage.internals.log.Cleaner)
[2026-11-14 19:19:12,617] INFO Cleaner 0: Offset map for log prices-0 complete. (org.apache.kafka.storage.internals.log.Cleaner)
[2026-11-14 19:19:12,622] INFO Cleaner 0: Cleaning log prices-0 (cleaning prior to Sat Nov 14 19:19:04 UTC 2026, discarding tombstones prior to upper bound deletion horizon Thu Jan 01 00:00:00 UTC 1970)... (org.apache.ka
[2026-11-14 19:19:12,624] INFO Cleaner 0: Cleaning LogSegment(baseOffset=0, size=90, lastModifiedTime=1794683942909, largestRecordTimestamp=1794683942893) in log prices-0 into 0 with an upper bound deletion horizon 0 com
[2026-11-14 19:19:12,625] INFO Cleaner 0: Cleaning LogSegment(baseOffset=2, size=90, lastModifiedTime=1794683943950, largestRecordTimestamp=1794683943931) in log prices-0 into 0 with an upper bound deletion horizon 0 com
[2026-11-14 19:19:12,625] INFO Cleaner 0: Cleaning LogSegment(baseOffset=4, size=90, lastModifiedTime=1794683944979, largestRecordTimestamp=1794683944967) in log prices-0 into 0 with an upper bound deletion horizon 0 com
[2026-11-14 19:19:12,628] INFO Cleaner 0: Swapping in cleaned segment LogSegment(baseOffset=0, size=90, lastModifiedTime=1794683944979, largestRecordTimestamp=1794683944967) for segment(s) [LogSegment(baseOffset=0, size=
[2026-11-14 19:19:12,631] INFO [kafka-log-cleaner-thread-0]: 
	Log cleaner thread 0 cleaned log prices-0 (dirty section = [0, 6])
	0.0 MB of log processed in 0.1 seconds (0.0 MB/sec).
	Indexed 0.0 MB in 0.0 seconds (0.0 Mb/sec, 77.2% of total time)
	Buffer utilization: 0.0%
	Cleaned 0.0 MB in 0.0 seconds (0.0 Mb/sec, 22.8% of total time)
	Start size: 0.0 MB (6 messages)
	End size: 0.0 MB (2 messages)
	66.7% size reduction (66.7% fewer messages)
 (org.apache.kafka.storage.internals.log.LogCleaner$CleanerThread)
```

`cut -c1-220` cuts the longest lines at 220 characters, so their ends are missing here. This run caught one pass over all three segments. If the cleaner had woken between the rolls, your log also shows an earlier pass over `[0, 4)`, and the later one maps only `[4, 6)`.

The pass, line by line:

- **`Cleaner 0:`** is the cleaner thread's number. One thread, so 0.
- **`Building offset map ... for 3 segments in offset range [0, 6)`**: the head, from the first dirty offset 0 up to, not including, 6, the base of the active segment `copper` is in. Three segments read, and the map has two entries: `gold` at 4, `silver` at 5.
- **`cleaning prior to ...`**: the last-modified time of the last segment it may clean, here segment `4`'s `lastModifiedTime`. **`discarding tombstones prior to upper bound deletion horizon`**, and the `upper bound deletion horizon 0` in each `Cleaning LogSegment` line, are the rule for logs in the old, pre-2017 record format. Each of those lines ends, past the cut, with `retaining deletes.` or `discarding deletes.` under that rule ([Cleaner.java](https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/Cleaner.java)). For today's format the tombstone rule is in the batches themselves, the third lesson's subject. The 1970 date is that old rule's horizon of zero: no segment had been cleaned yet.
- **`Cleaning LogSegment(baseOffset=0, ...) ... into 0`**, and the same for 2 and 4: all three go into one new segment with base offset 0, since together they are far below `segment.bytes`.
- **`Swapping in cleaned segment ... for segment(s) [...]`**: the new segment replaces the three.
- **The summary** from the thread: the dirty section `[0, 6]`, the bytes read and how the time split between building the map (`Indexed`) and recopying (`Cleaned`), how full the map's buffer got, and the effect, 6 messages in and 2 out.

On disk, two segments are left: the cleaned `0`, holding offsets 4 and 5, and the active `6`.

```console runnable
$ ls /var/lib/kafka/data/prices-0 | grep '\.log$'
00000000000000000000.log
00000000000000000006.log
```

## The checkpoint

The cleaner remembers how far it got in **`cleaner-offset-checkpoint`**, one file per log directory, which [[installing-kafka]] found empty:

```console runnable
$ cat /var/lib/kafka/data/cleaner-offset-checkpoint
0
1
prices 0 6
```

The format is the one every checkpoint file of [[installing-kafka]] uses: a version (0), the number of entries, then one line per partition, `topic partition offset`. The offset is the **first dirty offset**: everything below 6 in `prices` is clean tail, everything from 6 on is head. The next pass starts its offset map there. A broker that restarts reads it, so it does not clean a whole log again. If a partition is truncated below its checkpoint, the cleaner resets it to the log start offset.

The dirty ratio of `prices` is now 0: no closed segment from offset 6 on. It rises when `copper`'s segment rolls.

## Tuning the cleaner

The broker settings, from the [broker configs](https://kafka.apache.org/44/configuration/broker-configs/) page, with their update modes:

| Setting | Default | Update mode | What it does |
| --- | --- | --- | --- |
| `log.cleaner.threads` | 1 | cluster-wide | cleaner threads per broker |
| `log.cleaner.backoff.ms` | 15000 | cluster-wide | "The amount of time to sleep when there are no logs to clean" |
| `log.cleaner.dedupe.buffer.size` | 134217728 (128 MiB) | cluster-wide | "The total memory used for log deduplication across all cleaner threads", the offset maps |
| `log.cleaner.io.buffer.load.factor` | 0.9 | cluster-wide | how full an offset map may get; higher cleans more per pass, with more hash collisions |
| `log.cleaner.io.buffer.size` | 524288 | cluster-wide | read and write buffers, across all threads |
| `log.cleaner.io.max.bytes.per.second` | no limit | cluster-wide | throttle: the cleaner's read plus write I/O stays under this on average |
| `log.cleaner.min.cleanable.ratio` | 0.5 | cluster-wide | default for `min.cleanable.dirty.ratio` |
| `log.cleaner.min.compaction.lag.ms` | 0 | cluster-wide | default for `min.compaction.lag.ms` |
| `log.cleaner.max.compaction.lag.ms` | 9223372036854775807 | cluster-wide | default for `max.compaction.lag.ms` |
| `log.cleaner.delete.retention.ms` | 86400000 (1 day) | cluster-wide | default for `delete.retention.ms`, the third lesson |
| `log.cleaner.enable` | true | read-only | deprecated; leave it on |

The dedupe buffer sets how many keys one pass can map: 128 MiB times 0.9, at 24 bytes an entry, is about 5 million keys with one thread. A head with more distinct keys than that is cleaned in several passes, each mapping as much as fits. The docs' larger example: "with 8GB of cleaner buffer one cleaner iteration can clean around 366GB of log head (assuming 1kB messages)." The buffer is split across threads, and a thread uses at most 2 GB of it.

Unlike `log.retention.check.interval.ms` in [[the-log-on-disk]], these are **cluster-wide**: they change on a running broker, for every broker at once, with `--entity-default`. Make the cleaner look for work every 5 seconds:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config log.cleaner.backoff.ms=5000
Completed updating default config for brokers in the cluster.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --describe
Default configs for brokers in the cluster are:
  log.cleaner.backoff.ms=5000 sensitive=false synonyms={DYNAMIC_DEFAULT_BROKER_CONFIG:log.cleaner.backoff.ms=5000}
  min.insync.replicas=1 sensitive=false synonyms={DYNAMIC_DEFAULT_BROKER_CONFIG:min.insync.replicas=1}

$ grep 'Starting the log cleaner' /var/log/kafka/log-cleaner.log /var/log/kafka/server.log | tail -1
/var/log/kafka/log-cleaner.log:[2026-11-14 19:19:15,999] INFO Starting the log cleaner (org.apache.kafka.storage.internals.log.LogCleaner)
```

- **`--entity-type brokers --entity-default`**: the cluster-wide default for every broker, stored in the cluster's metadata, so it survives restarts.
- **`DYNAMIC_DEFAULT_BROKER_CONFIG`**: where the value now comes from, ahead of the properties file and the built-in default.
- **`min.insync.replicas=1`** was already there. This 4.4 node runs with eligible leader replicas, and with them the controller keeps a cluster-level `min.insync.replicas` ([[replication-and-isr]]). It has nothing to do with the cleaner.
- A change to one of the cleaner's own settings, the threads, the two buffers, the load factor, the I/O limit or the backoff, **restarts the cleaner threads** (`LogCleaner.reconfigure` shuts them down and starts them again), hence the new `Starting the log cleaner` line, which `log4j2.yaml` sends to `log-cleaner.log`. A pass in progress is abandoned and done again later. The ratio, lag and tombstone defaults are topic defaults and change without a restart of the threads.

`--entity-name 1` instead of `--entity-default` would set it for broker 1 only; cluster-wide settings accept both. Put the default back:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --delete-config log.cleaner.backoff.ms
Completed updating default config for brokers in the cluster.
```

## The per-topic lags

`min.compaction.lag.ms` keeps records out of the tail for a while, for consumers that must see every change. Give a topic 30 seconds:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic quotes --partitions 1 --config cleanup.policy=compact --config segment.ms=100 --config min.cleanable.dirty.ratio=0.01 --config min.compaction.lag.ms=30000
Created topic quotes.

$ printf 'q1:a\nq1:b\nq1:c\n' | kcat -b localhost:9092 -P -t quotes -K:; sleep 1; echo 'q2:x' | kcat -b localhost:9092 -P -t quotes -K:

$ sleep 20; kcat -b localhost:9092 -C -t quotes -o beginning -e -q -K: 2>/dev/null
q1:a
q1:b
q1:c
q2:x
```

Twenty seconds after the roll, and well past the cleaner's 15-second sleep, nothing is compacted: segment `0`'s newest record is younger than 30 seconds, so it is the first uncleanable segment. Wait for the cleaner, for at most two minutes:

```console runnable
$ timeout 120 sh -c 'until [ "$(kcat -b localhost:9092 -C -t quotes -o beginning -e -q 2>/dev/null | wc -l)" -eq 2 ]; do sleep 2; done'

$ kcat -b localhost:9092 -C -t quotes -o beginning -e -q -K: 2>/dev/null
q1:c
q2:x
```

The lag compares the broker's clock with the segment's **largest record timestamp**, as time retention does, so a producer with a wrong clock moves it too.

The two lags together give a window: a record stays in the head at least `min.compaction.lag.ms` and becomes cleanable at most `max.compaction.lag.ms` after it is written, cleaner capacity permitting. Kafka Streams uses the minimum on versioned state stores, setting `min.compaction.lag.ms` to the store's history retention plus 24 hours (the fourth lesson).

## Watching it in production

The docs name the metrics to watch, under `kafka.log`: **`uncleanable-partitions-count`** (partitions whose cleaning threw an exception and that the cleaner now skips), **`max-clean-time-secs`** (the longest recent pass), and **`max-compaction-delay-secs`** (how far past `max.compaction.lag.ms` the worst log is). `max-dirty-percent` and `max-buffer-utilization-percent` show how dirty the dirtiest log is and how full the offset map got. A cleaner thread that dies or a partition marked uncleanable leaves its compacted topics growing, `__consumer_offsets` among them, until a restart; the warning `Unexpected exception thrown when cleaning log ... Marking its partition (...) as uncleanable` in `log-cleaner.log` is the line to alert on. [[monitoring]] wires these up.

```mistakes
- **Leaving 1 GiB segments on a slow compacted topic.** The active segment is never cleaned; set `segment.ms` or `max.compaction.lag.ms`.
- **Expecting `min.cleanable.dirty.ratio` to bound the delay.** A quiet topic may never reach it; `max.compaction.lag.ms` bounds the time.
- **Restarting a broker to change `log.cleaner.*` settings.** Most are cluster-wide and change with `kafka-configs.sh --entity-default`.
- **Ignoring `uncleanable-partitions-count`.** A partition the cleaner gave up on grows without bound.
- **Expecting a hard deadline from `max.compaction.lag.ms`.** It depends on free cleaner threads and how long passes take.
- **Reading `cleaner-offset-checkpoint` as the number of records kept.** It is the first dirty offset, where the next pass starts.
```

## Practice

```quiz
id: lc-active
question: A compacted topic has `segment.bytes` = 1 GiB and `segment.ms` = 7 days, and gets 10 MB a day. When is a record written today first compacted?
options:
  - Within 15 seconds
  - text: Not before its segment rolls, up to 7 days from the segment's first record
    correct: true
  - When the dirty ratio reaches 0.5, whatever the segment
  - Never
explain: The active segment is never cleaned; at 10 MB a day the segment rolls by time, not size.
```

```quiz
id: lc-ratio
question: A log has a 300 MB clean tail and 100 MB of closed dirty segments, with `min.cleanable.dirty.ratio` = 0.5 and no lags set. Is it cleanable?
options:
  - text: No; its dirty ratio is 0.25
    correct: true
  - Yes; it has dirty segments
  - Yes; its dirty ratio is 0.33
  - Only if it is the only compacted log
explain: 100 / (300 + 100) = 0.25, below 0.5.
```

```quiz
id: lc-bounds
question: Which of these bound how far the cleaner may clean a log?
options:
  - text: The base offset of the active segment
    correct: true
  - text: The last stable offset
    correct: true
  - text: Segments whose newest record is younger than `min.compaction.lag.ms`
    correct: true
  - The committed offsets of the consumer groups
  - The log start offset
explain: The first uncleanable offset is the smallest of the three; consumer positions play no part.
```

```quiz
id: lc-map
question: How does a cleaner pass decide that a record in the tail is superseded?
options:
  - It compares values
  - text: Its offset map holds a later offset for the record's key, taken from the head
    correct: true
  - The record is older than `delete.retention.ms`
  - A consumer has read it
explain: The map holds, per key hash, the offset of the latest record in the head.
```

```quiz
id: lc-checkpoint
question: "`cleaner-offset-checkpoint` has the line `prices 0 6`. What does 6 mean?"
options:
  - Six records were removed
  - The partition holds six records
  - text: Offsets below 6 are cleaned; the next pass maps the head from offset 6
    correct: true
  - The log end offset
explain: It is the first dirty offset of partition 0 of prices.
```

```quiz
id: lc-backoff
question: How do you make every broker's cleaner check for work every 5 seconds without a restart?
options:
  - It is read-only; edit `server.properties` and restart
  - text: "`kafka-configs.sh --entity-type brokers --entity-default --alter --add-config log.cleaner.backoff.ms=5000`"
    correct: true
  - "`kafka-configs.sh --entity-type topics --alter --add-config log.cleaner.backoff.ms=5000`"
  - Set `min.cleanable.dirty.ratio` to 0
explain: The cleaner settings are cluster-wide; a change restarts the cleaner threads.
```

```task
id: lc-checkpoint-task
title: How far the cleaner got
goal: |
  The topic `rates` has been compacted once. Find its partition's line in the cleaner's checkpoint file, in the lab's log directory, and write that line, exactly as it is in the file, to `/home/learner/lab/compaction/rates-checkpoint.txt`.
folder: /home/learner/lab/compaction
setup: |
  mkdir -p /home/learner/lab/compaction
  rm -f /home/learner/lab/compaction/rates-checkpoint.txt
  t=rates
  opts="--partitions 1 --config cleanup.policy=compact --config segment.ms=100 --config min.cleanable.dirty.ratio=0.01"
  @include shared/fresh-topic.sh
  printf 'eur:1.08\nusd:1.00\ngbp:1.27\neur:1.09\nusd:1.00\ngbp:1.26\n' | kcat -b localhost:9092 -P -t rates -K: 2>/dev/null
  sleep 1
  echo 'chf:1.13' | kcat -b localhost:9092 -P -t rates -K: 2>/dev/null
  timeout 120 sh -c 'until [ "$(kcat -b localhost:9092 -C -t rates -o beginning -e -q 2>/dev/null | wc -l)" -eq 4 ]; do sleep 2; done'
hints:
  - The file is `/var/lib/kafka/data/cleaner-offset-checkpoint`.
  - "Each entry is `topic partition offset`; `grep '^rates '` finds the one for `rates`."
checks:
  - name: rates-checkpoint.txt holds the checkpoint line for rates
    run: cat /home/learner/lab/compaction/rates-checkpoint.txt
    expect: rates 0 6
solution: |
  grep '^rates ' /var/lib/kafka/data/cleaner-offset-checkpoint > ~/lab/compaction/rates-checkpoint.txt
```

```task
id: lc-backoff-task
title: A busier cleaner
goal: |
  Without restarting the broker, make the log cleaner of every broker in the cluster sleep 5 seconds (`log.cleaner.backoff.ms` = 5000) instead of 15 when it finds nothing to clean.
setup: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --delete-config log.cleaner.backoff.ms >/dev/null 2>&1 || true
hints:
  - The setting is cluster-wide, so it is set with `--entity-type brokers --entity-default`.
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config ...`"
checks:
  - name: the cluster-wide default is 5000
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --describe 2>/dev/null | grep -o 'DYNAMIC_DEFAULT_BROKER_CONFIG:log\.cleaner\.backoff\.ms=[0-9]*'
    expect: "DYNAMIC_DEFAULT_BROKER_CONFIG:log.cleaner.backoff.ms=5000"
  - name: broker 1 uses it
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all 2>/dev/null | grep -o '^ *log\.cleaner\.backoff\.ms=[0-9]*' | tr -d ' '
    expect: "log.cleaner.backoff.ms=5000"
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config log.cleaner.backoff.ms=5000
```
