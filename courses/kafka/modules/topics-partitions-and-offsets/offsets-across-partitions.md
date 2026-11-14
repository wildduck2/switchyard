---
id: offsets-across-partitions
title: Offsets across partitions, the log end and the high watermark
summary: "Every partition keeps its own offsets, so a topic's state is a list of numbers, one set per partition. Reading those numbers side by side shows how keys spread and where a hot partition is. Each partition also has two ends: the log end offset, where the next record goes, and the high watermark, the end of what consumers may read."
minutes: 30
objectives:
  - Read a topic's offsets partition by partition and spot an uneven spread of keys (a hot partition)
  - Define a partition's log start offset, log end offset and high watermark, and say which one consumers read up to
  - Read per-partition sizes with `kafka-log-dirs.sh` and the high watermark checkpoint file
  - Say what a consumer's position and a group's lag are per partition
sources:
  - title: "Design: replication and committed messages"
    url: https://kafka.apache.org/44/design/design/
  - title: "Basic Kafka operations"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Implementation: the log"
    url: https://kafka.apache.org/44/implementation/log/
  - title: "LogDirsCommand.java (the source of kafka-log-dirs.sh)"
    url: https://raw.githubusercontent.com/apache/kafka/trunk/tools/src/main/java/org/apache/kafka/tools/LogDirsCommand.java
---

## A topic is a list of logs

[[first-steps]] read a partition's earliest and latest offsets with `kafka-get-offsets.sh` and counted records as latest minus earliest. This lesson reads the same numbers across all partitions of a topic at once, because that is where the partitioning choices of this module show up.

Make a topic of orders keyed by customer, where one customer, `big-co`, places most of the orders:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic purchases --partitions 3
Created topic purchases.

$ for i in $(seq 1 40); do echo "big-co:order-$i"; done | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic purchases --reader-property parse.key=true --reader-property key.separator=:

$ printf 'alice:order-1\nbob:order-1\ncarol:order-1\ndave:order-1\nerin:order-1\nfrank:order-1\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic purchases --reader-property parse.key=true --reader-property key.separator=:

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic purchases
purchases:0:2
purchases:1:2
purchases:2:42
```

The `for` loop prints 40 lines `big-co:order-1` to `big-co:order-40` and pipes them in. The six small customers land two per partition, as in the earlier lessons, but `big-co`'s 40 orders all go to one partition with `carol` and `erin`. Partition 2 holds 42 records, the others 2 each.

This is a **hot partition**: whichever consumer owns partition 2 does 90% of the group's work, and adding partitions does not help, because one key always maps to one partition. The only fixes change the key (for example `big-co` plus a region or a bucket number, giving up a single order across all of `big-co`'s records), which [[topic-design]] discusses. `kafka-get-offsets.sh` across the partitions is the quickest way to see skew.

## Two ends of a partition, and one more

[[first-steps]] named two ends of a partition: the **log start offset** (the earliest offset still kept) and the latest offset. The latest is really one of two numbers:

- the **log end offset** (LEO): the offset the next record appended to this replica will get. Each replica has its own; a follower that is behind has a lower one than the leader.
- the **high watermark** (HW): the offset up to which every in-sync replica has the records. Records below it are **committed**: "A message is considered committed only when all replicas in the in-sync replicas (ISR) for that partition have applied it to their log."

Consumers only read below the high watermark: "Only committed messages are ever given out to the consumer" ([design](https://kafka.apache.org/44/design/design/)). A record the leader has appended but the followers have not yet copied is past the high watermark; a consumer does not see it yet, so that if the leader dies and a follower takes over without it, no consumer has read a record that no longer exists.

```
offset:   0   1   2   3   4   5   6   7
          [ kept, committed      ][ not yet copied ]
          ^                       ^               ^
   log start offset       high watermark   log end offset
          (0)                   (5)              (8)
```

On this sandbox every partition has one replica, which is its own ISR, so the high watermark catches up with the log end offset as soon as a record is appended. The two only come apart on a cluster, where [[replication-and-isr]] stops a follower and watches them diverge.

`kafka-get-offsets.sh --time latest` reports the high watermark, the end of what a consumer may read, not the leader's log end offset. A consumer group's `LOG-END-OFFSET` column in `kafka-consumer-groups.sh --describe` is the same number despite its name, which is why a group whose lag is 0 has read everything it is allowed to read.

A third, lower end exists for transactions: the **last stable offset**, below which no transaction is still open. A consumer with `isolation.level=read_committed` reads only up to it. [[transactions-and-exactly-once]] covers it.

## The high watermark on disk

The broker writes every partition's high watermark to the `replication-offset-checkpoint` file in its data directory, which [[installing-kafka]] saw empty. Now it has lines:

```console runnable
$ grep '^purchases ' /var/lib/kafka/data/replication-offset-checkpoint | sort
purchases 0 2
purchases 1 2
purchases 2 42
```

Each line is `topic partition high-watermark`. The numbers do not match `kafka-get-offsets.sh`, which said 2, 2 and 42: the file is not updated on every write but rewritten every few seconds (`replica.high.watermark.checkpoint.interval.ms`, 5000 by default), and this copy was written after `big-co`'s 40 orders and before the six small customers' orders. Run the `grep` again a few seconds later and it shows 2, 2 and 42. The live high watermark is in the broker's memory; the file is only a checkpoint of it. On restart the broker reads it to know where committed data ended before it went down.

## Sizes per partition: kafka-log-dirs.sh

Offsets count records. `kafka-log-dirs.sh` reports bytes, per partition, per log directory, per broker:

```console runnable
$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list purchases
Querying brokers for log directories information
Received log directory information from brokers 1
{"brokers":[{"broker":1,"logDirs":[{"partitions":[{"partition":"purchases-0","size":97,"offsetLag":0,"isFuture":false},{"partition":"purchases-1","size":98,"offsetLag":0,"isFuture":false},{"partition":"purchases-2","size":990,"offsetLag":0,"isFuture":false}],"error":null,"logDir":"/var/lib/kafka/data"}]}],"version":1}
```

- **`--describe`**: the only action; it asks every broker (or those in `--broker-list`) for its log directories.
- **`--topic-list purchases`**: only these topics, comma-separated; without it, every topic.
- The first two lines are progress messages; the third line is the result, as one line of JSON.
- **`version`**: the version of this JSON layout, 1.
- **`broker`**, **`logDir`**, **`error`**: which broker, which of its `log.dirs`, and the name of the exception if that directory could not be read (`null` when it is fine). A broker with several disks lists each.
- **`partition`**, **`size`**: the partition and the bytes of its log on that disk, segments and all. Partition 2, at 990 bytes, is about ten times the others, the same skew the offsets showed, now in bytes. The ratio is lower than the record counts' 21 to 1 because every batch carries a header of about 60 bytes and the two small partitions hold one batch of two records each.
- **`offsetLag`**: how far this copy is behind. For a future copy (below) it is how many offsets the copy still has to catch up on; for an ordinary replica it is 0 in practice.
- **`isFuture`**: `true` for a copy being moved to another directory of the same broker by a reassignment ([[reassignment-and-scaling]]).

To pull one field out of the JSON without a JSON tool, `grep -o` works:

```console runnable
$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list purchases 2>/dev/null | grep -o '"partition":"[^"]*","size":[0-9]*'
"partition":"purchases-0","size":97
"partition":"purchases-1","size":98
"partition":"purchases-2","size":990
```

## Positions and lag, per partition

A consumer's progress is one number per partition too: its **position**, the offset of the next record it will read. A group commits one offset per partition, and its **lag** in a partition is the high watermark minus its committed offset. A topic's lag for a group is the sum over its partitions, and the per-partition lags are what tell you where the problem is:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic purchases --group billing --from-beginning --max-messages 10 --timeout-ms 10000 2>/dev/null | wc -l
10

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk '/^GROUP/ || /purchases/ {print $2, $3, $4, $5, $6}'
TOPIC PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG
purchases 0 2 2 0
purchases 1 2 2 0
purchases 2 6 42 36
```

`2>/dev/null` keeps the console consumer's notices out of `wc -l`, which counts the 10 values it printed. `awk` keeps the header and the rows for `purchases`, columns 2 to 6. The consumer stopped after 10 records and committed where it was, 2 + 2 + 6 = 10: in this run it happened to get partitions 0 and 1 first, so they are fully read, and partition 2, the hot one, has 36 records left. Which partitions a bounded read drains first depends on which fetch answers come back first, so another run can split the 10 differently. A total lag of 36 says the group is behind; the per-partition view says it is behind on one partition only, the one `big-co` lives in. [[consumer-groups]] goes into commits and lag.

```mistakes
- **Reading the topic's total and missing the skew.** Look at offsets per partition; one partition can hold most of the records.
- **Fixing a hot key with more partitions.** One key always maps to one partition; change the key, not the count.
- **Expecting consumers to read up to the log end offset.** They read up to the high watermark, the end of the committed records.
- **Taking `LOG-END-OFFSET` in the group output as the leader's LEO.** It is the end a consumer may read to.
```

## Practice

```quiz
id: oa-hw
question: What is a partition's high watermark?
options:
  - The offset the next record will get on the leader
  - The oldest offset still kept
  - text: The offset up to which every in-sync replica has the records, the end of what consumers may read
    correct: true
  - The largest timestamp in the partition
explain: Records below it are committed; "only committed messages are ever given out to the consumer".
```

```quiz
id: oa-order
question: Which order always holds for one partition?
options:
  - high watermark <= log start offset <= log end offset
  - text: log start offset <= high watermark <= log end offset
    correct: true
  - log end offset <= high watermark
  - They are always equal
explain: Retention moves the start up; replication moves the high watermark up to the end.
```

```quiz
id: oa-single
question: On a single broker with replication factor 1, how do the high watermark and the log end offset compare?
options:
  - The high watermark is always 0
  - text: They are equal as soon as a record is appended, since the only replica is the whole ISR
    correct: true
  - The log end offset is always lower
  - The high watermark is not defined
explain: They only differ when followers have yet to copy records.
```

```quiz
id: oa-hot
question: kafka-get-offsets.sh shows orders:0:120, orders:1:9800, orders:2:140. What is the likely cause and fix?
options:
  - Too few partitions; add more
  - text: One very busy key maps to partition 1; change the key to spread that customer's records
    correct: true
  - The consumer of partition 1 is slow; restart it
  - Retention deleted partitions 0 and 2
explain: A key always maps to one partition, so more partitions do not split it.
```

```quiz
id: oa-lag
question: A group's lag per partition is 0, 0, 5000, 0. What does that tell you that the total of 5000 does not?
options:
  - Nothing more
  - text: The group is behind on one partition only, so look at that partition's consumer or its keys
    correct: true
  - The topic has four consumers
  - The group is caught up
explain: Per-partition lag points at a hot partition or one stuck member.
```

```task
id: oa-hottest
title: Find the hot partition
goal: |
  The topic `telemetry` has 4 partitions. Write the number of the partition that holds the most records to `~/lab/partitions/hot.txt`, and the number of records in the whole topic to `~/lab/partitions/total.txt`, each as a plain number.
setup: |
  @include shared/reset.sh
  reset_topic telemetry
  make_topic telemetry 4
  mkdir -p /home/learner/lab/partitions
  rm -f /home/learner/lab/partitions/hot.txt /home/learner/lab/partitions/total.txt
  seq 1 6 | kcat -b localhost:9092 -P -t telemetry -p 0
  seq 1 4 | kcat -b localhost:9092 -P -t telemetry -p 1
  seq 1 7 | kcat -b localhost:9092 -P -t telemetry -p 2
  seq 1 31 | kcat -b localhost:9092 -P -t telemetry -p 3
folder: /home/learner/lab/partitions
hints:
  - "`kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic telemetry` prints `topic:partition:latest` per partition; nothing was deleted, so latest is the count."
  - "`echo 3 > ~/lab/partitions/hot.txt`, then add the four numbers."
checks:
  - name: hot.txt names partition 3
    run: tr -d ' \n' < /home/learner/lab/partitions/hot.txt
    expect: "3"
  - name: total.txt says 48
    run: tr -d ' \n' < /home/learner/lab/partitions/total.txt
    expect: "48"
solution: |
  kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic telemetry
  echo 3 > ~/lab/partitions/hot.txt
  echo 48 > ~/lab/partitions/total.txt
```
