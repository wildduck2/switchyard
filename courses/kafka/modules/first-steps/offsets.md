---
id: offsets
title: Offsets
summary: "An offset is a record's number in its partition: it starts at 0, only grows and is never reused. kafka-get-offsets.sh reads a partition's earliest and latest offsets and the offset for a point in time, which together say how many records a partition holds and where a reader should start."
minutes: 30
objectives:
  - Say what an offset is, and why it names one record exactly
  - Read latest and earliest offsets with `kafka-get-offsets.sh`, and choose partitions with `--partitions` and `--topic-partitions`
  - Count the records in a topic from its earliest and latest offsets
  - Find the offset for a point in time with `--time`
  - Say what a consumer's position and a group's committed offset are, and read them with `kafka-consumer-groups.sh`
sources:
  - title: "Design: the consumer position"
    url: https://kafka.apache.org/44/design/design/
  - title: "Basic Kafka operations"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "GetOffsetShell.java (the source of kafka-get-offsets.sh)"
    url: https://raw.githubusercontent.com/apache/kafka/trunk/tools/src/main/java/org/apache/kafka/tools/GetOffsetShell.java
---

## What an offset is

Each partition numbers its records as it appends them: the first is offset 0, the next 1, and so on. The number is the record's address. "The offset for a message never changes. It is the permanent identifier for a position in the log" ([design](https://kafka.apache.org/44/design/design/)). A topic, a partition and an offset together name exactly one record, which the last lesson used with `--partition` and `--offset`.

Three rules follow:

- **Offsets are per partition.** Partition 0 and partition 1 both have an offset 0, and the numbers say nothing about order across partitions.
- **Offsets only grow.** A new record gets the next number. Retention removes old records from the start of the partition, but the remaining records keep their numbers, and the numbers of removed ones are never handed out again.
- **Offsets are not counts of time.** Offset 1000 is the thousand-and-first record kept in that partition, not a time.

So a partition has two ends:

- the **earliest** offset (the log start offset): the oldest record still kept, 0 until anything is removed;
- the **latest** offset (the log end offset): the offset the **next** record will get, one more than the last record's.

## kafka-get-offsets.sh

Make a topic with records in it, three `a` records, two `b` and one `c`. Records with a key go to the partition the key hashes to:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic ledger --partitions 3
Created topic ledger.

$ printf 'a:1\na:2\na:3\nb:1\nb:2\nc:1\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ledger --reader-property parse.key=true --reader-property key.separator=:

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ledger
ledger:0:0
ledger:1:4
ledger:2:2
```

Each line is `topic:partition:offset`, sorted by partition. With no `--time` the tool prints the **latest** offset of every partition. Partition 1 holds offsets 0 to 3: the three `a` records and the `c` record, which hashed to the same partition. Partition 2 holds offsets 0 and 1, the two `b` records, and partition 0 is empty: its latest offset is 0, the offset its first record will get. The total is 0 + 4 + 2 = 6, the six lines written.

`--time` picks which offset:

```console runnable
$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ledger --time earliest
ledger:0:0
ledger:1:0
ledger:2:0

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ledger --time latest --partitions 1
ledger:1:4
```

| `--time` | Gives |
| --- | --- |
| `latest` or `-1` (the default) | the offset the next record will get |
| `earliest` or `-2` | the oldest offset still kept |
| `max-timestamp` or `-3` | the offset of the record with the highest timestamp |
| `earliest-local` or `-4`, `latest-tiered` or `-5`, `earliest-pending-upload` or `-6` | offsets that only mean something with tiered storage: where the part kept on the broker's disk starts, where the part moved to remote storage ends, and the first offset still waiting to be uploaded ([[retention-and-tiered-storage]]) |
| a Unix time in milliseconds | the first offset whose record's timestamp is at or after that time |

`--partitions 1` limits the output to partition 1; it takes a comma-separated list. `--topic` is a regular expression, so `--topic 'ledger|orders'` asks about two topics. `--topic-partitions` combines both in one pattern, such as `ledger:0-1,orders:2`. With no topic at all it reports every topic, internal ones included, unless you add `--exclude-internal-topics`.

## The earliest offset moves

Retention removes the oldest records, and the earliest offset rises. [[retention-and-tiered-storage]] covers retention; here `kafka-delete-records.sh` does the same thing by hand, so you can see it. It reads a JSON file that says, per partition, the offset before which to delete:

```console runnable
$ mkdir -p ~/lab/first-steps && printf '{"version":1,"partitions":[{"topic":"ledger","partition":1,"offset":2}]}\n' > ~/lab/first-steps/delete.json

$ kafka-delete-records.sh --bootstrap-server localhost:9092 --offset-json-file ~/lab/first-steps/delete.json
Executing records delete operation
Records delete operation completed:
partition: ledger-1	low_watermark: 2

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ledger --time earliest
ledger:0:0
ledger:1:2
ledger:2:0

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ledger --time latest
ledger:0:0
ledger:1:4
ledger:2:2
```

`kafka-delete-records.sh` says it is starting, then prints one line per partition it changed, the partition as `topic-partition` and its new `low_watermark`, the tool's word for the earliest offset. Records 0 and 1 of partition 1, `a:1` and `a:2`, are gone, so its earliest offset is now 2. Its latest offset did not change, and the record that was offset 2 is still offset 2. Partition 1 now holds two records, 4 - 2, and the topic holds 0 + 2 + 2 = 4.

That is the general rule: **records in a partition = latest - earliest**, as long as nothing in between was compacted away ([[compaction-and-tables]]). The latest offset alone counts every record ever written, not the ones kept.

## Offsets for a time

A record's timestamp lets you ask for "everything since 10:00". Write a second batch to `ledger` a few seconds after the first, then look up when it started:

```console runnable
$ T=$(date +%s%3N)

$ printf 'a:4\na:5\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ledger --reader-property parse.key=true --reader-property key.separator=:

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --partition 1 --offset earliest --timeout-ms 5000 --formatter-property print.offset=true --formatter-property print.timestamp=true 2>/dev/null
CreateTime:1794672511052	Offset:2	3
CreateTime:1794672511053	Offset:3	1
CreateTime:1794672543277	Offset:4	4
CreateTime:1794672543303	Offset:5	5

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ledger --partitions 1 --time $T
ledger:1:4

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ledger --partitions 1 --time $(( $(date +%s%3N) + 60000 ))
```

The consumer shows partition 1 as it now is: offsets 2 and 3 are `a:3` and `c:1` from the first batch, with one timestamp, and offsets 4 and 5 are the new `a:4` and `a:5`, written about thirty seconds later. Both new records went to partition 1, as every `a` does.

`T=$(date +%s%3N)` saved the clock, in milliseconds since 1970, just before the second batch was written. `--time` with a millisecond timestamp returns the first offset whose record's timestamp is at or after it, so `--time $T` answers with the offset where the second batch starts. The second lookup asks for a time a minute in the future, after every record, and prints no line for that partition. Consumers use the same lookup to start at a time, which is how a team replays "everything since the bad deploy".

Timestamps come from producers' clocks, so they are only as good as those clocks; the lookup trusts them.

## Positions and committed offsets

A consumer also thinks in offsets. Its **position** in a partition is the offset of the next record it will read: "the position of a consumer in each partition is just a single integer". That is all the state a reader needs, one number per partition, and it is why Kafka can afford many readers per topic: the broker stores no per-record "delivered" flags.

A consumer group writes its positions to `__consumer_offsets` as **committed offsets**, so a restarted member carries on. `kafka-consumer-groups.sh` shows them next to the latest offsets:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --group audit --from-beginning --timeout-ms 10000 2>/dev/null | wc -l
6

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group audit

Consumer group 'audit' has no active members.

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
audit           ledger          0          0               0               0               -               -               -
audit           ledger          1          6               6               0               -               -               -
audit           ledger          2          2               2               0               -               -               -
```

The group read six records: four from partition 1 (offsets 2 to 5, since 0 and 1 were deleted) and two from partition 2; partition 0 has none. The describe starts with an empty line and `Consumer group 'audit' has no active members.`, since the consumer has exited, then a table with one row per partition the group has committed:

- **`CURRENT-OFFSET`**: the group's committed offset, the next one it will read.
- **`LOG-END-OFFSET`**: the partition's latest offset.
- **`LAG`**: the difference, how many records the group has yet to read. 0 means it is caught up.
- **`CONSUMER-ID`**, **`HOST`**, **`CLIENT-ID`**: the member reading each partition; `-` because the console consumer has exited, as the line above the table says.

Lag is the first number anyone checks when a consumer seems slow, and [[consumer-groups]] and [[monitoring]] come back to it.

```mistakes
- **Comparing offsets across partitions.** Offset 5 in partition 0 and offset 5 in partition 1 are unrelated.
- **Taking the latest offset as the number of records.** It counts every record ever written; subtract the earliest.
- **Taking the latest offset as the last record's offset.** It is the next one's; the last record is latest - 1.
- **Expecting offsets to be renumbered after a delete.** The survivors keep their numbers, and the earliest offset rises.
- **Trusting `--time` more than the clocks.** It reads the producers' timestamps.
```

## Practice

```quiz
id: of-latest
question: kafka-get-offsets.sh prints orders:2:40. What does 40 mean?
options:
  - Partition 2 holds 40 records
  - The last record in partition 2 has offset 40
  - text: The next record written to partition 2 will get offset 40
    correct: true
  - 40 records have been read from partition 2
explain: The latest offset is one past the last record. The count also depends on the earliest offset.
```

```quiz
id: of-count
question: A partition's earliest offset is 120 and its latest is 200, with no compaction. How many records does it hold?
options:
  - "200"
  - "120"
  - text: "80"
    correct: true
  - "320"
explain: Records kept = latest - earliest.
```

```quiz
id: of-reuse
question: Retention deletes offsets 0 to 99 of a partition. What offset does the next record get?
options:
  - "0, reusing the freed numbers"
  - "100"
  - text: The latest offset as it was before, since offsets are never reused
    correct: true
  - The earliest offset
explain: Deleting from the start moves the earliest offset, not the latest.
```

```quiz
id: of-time
question: What does kafka-get-offsets.sh --time T return for a partition, with T in milliseconds?
options:
  - The offset written at exactly that time, or nothing
  - text: The first offset whose record's timestamp is at or after that time
    correct: true
  - The last offset before that time
  - The record with that timestamp
explain: A time after every record prints no line for the partition.
```

```quiz
id: of-lag
question: In kafka-consumer-groups.sh --describe, CURRENT-OFFSET is 70 and LOG-END-OFFSET is 100. What is the LAG, and what does it mean?
options:
  - text: 30, the records the group has yet to read in that partition
    correct: true
  - 170, the total records
  - 70, the records read
  - 30, the records deleted
explain: Lag is the latest offset minus the committed offset.
```

```task
id: of-count-task
title: How many records are kept?
goal: |
  Some of the oldest records of the topic `archive` have been deleted. Write the number of records it still holds, across all its partitions, as a plain number, to `~/lab/first-steps/count.txt`.
setup: |
  mkdir -p /home/learner/lab/first-steps
  rm -f /home/learner/lab/first-steps/count.txt
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic archive >/dev/null 2>&1
  kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic archive --partitions 3 >/dev/null 2>&1
  printf 'a\nb\nc\nd\ne\n' | kcat -b localhost:9092 -P -t archive -p 0
  printf 'a\nb\nc\nd\ne\nf\ng\n' | kcat -b localhost:9092 -P -t archive -p 1
  printf 'a\nb\nc\n' | kcat -b localhost:9092 -P -t archive -p 2
  printf '{"version":1,"partitions":[{"topic":"archive","partition":0,"offset":2},{"topic":"archive","partition":1,"offset":4}]}\n' > /tmp/archive-delete.json
  kafka-delete-records.sh --bootstrap-server localhost:9092 --offset-json-file /tmp/archive-delete.json >/dev/null 2>&1
hints:
  - "`kafka-get-offsets.sh --topic archive --time earliest`, and again with `--time latest`."
  - "Per partition, records kept = latest - earliest. Add the three."
checks:
  - name: count.txt says 9
    run: tr -d ' \n' < /home/learner/lab/first-steps/count.txt
    expect: "9"
solution: |
  kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic archive --time earliest
  kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic archive --time latest
  echo 9 > ~/lab/first-steps/count.txt
```

```task
id: of-last
title: The last record of a partition
goal: |
  Write the value of the last record in partition 2 of `archive` to `~/lab/first-steps/last.txt`, reading it by its offset with `kafka-console-consumer.sh`.
setup: |
  mkdir -p /home/learner/lab/first-steps
  rm -f /home/learner/lab/first-steps/last.txt
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic archive >/dev/null 2>&1
  kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic archive --partitions 3 >/dev/null 2>&1
  printf 'a\nb\nc\nd\ne\n' | kcat -b localhost:9092 -P -t archive -p 0
  printf 'a\nb\nc\nd\ne\nf\ng\n' | kcat -b localhost:9092 -P -t archive -p 1
  printf 'p2-first\np2-middle\np2-last\n' | kcat -b localhost:9092 -P -t archive -p 2
hints:
  - "`kafka-get-offsets.sh --topic archive --partitions 2` gives the latest offset; the last record is one less."
  - "`--partition 2 --offset N --max-messages 1`"
checks:
  - name: last.txt holds the last record of partition 2
    run: cat /home/learner/lab/first-steps/last.txt
    expect: "p2-last"
solution: |
  kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic archive --partitions 2
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic archive --partition 2 --offset 2 --max-messages 1 --timeout-ms 10000 2>/dev/null > ~/lab/first-steps/last.txt
```
