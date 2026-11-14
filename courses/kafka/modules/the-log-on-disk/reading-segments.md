---
id: reading-segments
title: Reading segments with kafka-dump-log.sh
summary: "A segment is a run of record batches, each with a header that says which offsets it holds, who wrote it and when, followed by the records. kafka-dump-log.sh prints them: batch headers alone, then every record with its key and value. Read each field, tell CreateTime from LogAppendTime, and decode a producer snapshot."
minutes: 35
objectives:
  - Dump a segment with `kafka-dump-log.sh --files`, shallow and with `--print-data-log`
  - Read every field of a batch header and of a record line
  - Tell a batch from an idempotent producer from one written by kcat
  - Explain `CreateTime` and `LogAppendTime`, and set `message.timestamp.type` on a topic
  - Use `--skip-record-metadata`, `--max-bytes` and the decoder options, and dump a `.snapshot` file
sources:
  - title: "Implementation: message format"
    url: https://kafka.apache.org/44/implementation/message-format/
  - title: "Implementation: log"
    url: https://kafka.apache.org/44/implementation/log/
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "DumpLogSegments.java (the source of kafka-dump-log.sh)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/tools/src/main/java/org/apache/kafka/tools/DumpLogSegments.java
---

## Batches and records

A producer does not send records one by one. It groups the records for one partition into a **record batch**, and the broker stores the batch exactly as it arrived: the segment file is a row of batches, back to back. Each batch has a header with what all its records share (the first and last offset, the producer, the timestamp type, the compression, a checksum), then the records, each with only what is its own (an offset delta, a timestamp delta, a key, a value, headers). The format is "magic" version 2, the only one Kafka 4 writes ([message format](https://kafka.apache.org/44/implementation/message-format/)).

`kafka-dump-log.sh` reads segment files directly, without asking the broker, and prints them. Make something to read: three keyed records from the console producer, then one from kcat.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shipments --partitions 1
Created topic shipments.

$ printf 'p1:packed\np2:packed\np1:shipped\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic shipments --reader-property parse.key=true --reader-property key.separator=:

$ echo 'p3:packed' | kcat -b localhost:9092 -P -t shipments -K:
```

`parse.key` and `key.separator` split each line at the `:` into key and value, as [[first-steps]] did; kcat's `-K:` does the same. Neither prints anything when its input comes from a pipe: the console producer shows no `>` prompts then.

## The shallow dump

```console runnable
$ kafka-dump-log.sh --files /var/lib/kafka/data/shipments-0/00000000000000000000.log
Dumping /var/lib/kafka/data/shipments-0/00000000000000000000.log
Log starting offset: 0
baseOffset: 0 lastOffset: 2 count: 3 baseSequence: 0 lastSequence: 2 producerId: 0 producerEpoch: 0 partitionLeaderEpoch: 0 isTransactional: false isControl: false deleteHorizonMs: OptionalLong.empty position: 0 CreateTime: 1794675448832 size: 107 magic: 2 compresscodec: none crc: 3033079607 isvalid: true
baseOffset: 3 lastOffset: 3 count: 1 baseSequence: -1 lastSequence: -1 producerId: -1 producerEpoch: -1 partitionLeaderEpoch: 0 isTransactional: false isControl: false deleteHorizonMs: OptionalLong.empty position: 107 CreateTime: 1794675449303 size: 76 magic: 2 compresscodec: none crc: 2875351962 isvalid: true
```

**`--files`** takes one file or several, separated by commas. Without other options the tool is **shallow**: one line per batch, no records. `Dumping` names the file, and `Log starting offset` is the base offset read from its name. Then each batch:

| Field | Meaning |
| --- | --- |
| `baseOffset`, `lastOffset`, `count` | the first and last offset in the batch and how many records it holds; the console producer's three lines went as one batch, offsets 0 to 2 |
| `baseSequence`, `lastSequence` | the producer's sequence numbers for the first and last record; the broker uses them to refuse a retried batch it already has. `-1` when the producer is not idempotent |
| `producerId`, `producerEpoch` | the ID the broker gave the idempotent producer and its epoch: `0`, the first ID this cluster handed out, and epoch `0`; `-1` for kcat, which by default is not idempotent |
| `partitionLeaderEpoch` | the leader epoch when the batch was written, the same number `leader-epoch-checkpoint` keeps |
| `isTransactional` | whether the batch is part of a transaction ([[transactions-and-exactly-once]]) |
| `isControl` | whether it is a control batch, a marker Kafka writes itself to commit or abort a transaction, not data |
| `deleteHorizonMs` | for compacted topics, when tombstones in it may be removed; empty otherwise ([[compaction-and-tables]]) |
| `position` | the byte offset of the batch in the file: the first at 0, the second at 107, right after the first |
| `CreateTime` | the batch's largest timestamp, and the timestamp type: `CreateTime` or `LogAppendTime` |
| `size` | the batch's length in bytes, its 12-byte prefix (offset and length) included, so `position + size` is the next batch's position: 0 + 107 = 107. The first batch is a 61-byte header and three records of 15, 15 and 16 bytes; kcat's is the header and one 15-byte record, 76 |
| `magic` | the format version, 2 |
| `compresscodec` | `none`, `gzip`, `snappy`, `lz4` or `zstd`; a compressed batch has its records compressed together |
| `crc`, `isvalid` | a CRC-32C checksum of the batch from its attributes to its end, and whether it matches. The leader epoch is left out of it, so a broker can set the epoch without recomputing the checksum. A broker recovering after a crash checks exactly this |

The two batches tell their producers apart. The console producer is a Java producer, idempotent by default, so its batch has a producer ID and sequence numbers. kcat, built on librdkafka, does not turn idempotence on unless asked (`-X enable.idempotence=true`), so its batch has `-1` in all four fields.

## Records: --print-data-log

```console runnable
$ kafka-dump-log.sh --files /var/lib/kafka/data/shipments-0/00000000000000000000.log --print-data-log
Dumping /var/lib/kafka/data/shipments-0/00000000000000000000.log
Log starting offset: 0
baseOffset: 0 lastOffset: 2 count: 3 baseSequence: 0 lastSequence: 2 producerId: 0 producerEpoch: 0 partitionLeaderEpoch: 0 isTransactional: false isControl: false deleteHorizonMs: OptionalLong.empty position: 0 CreateTime: 1794675448832 size: 107 magic: 2 compresscodec: none crc: 3033079607 isvalid: true
| offset: 0 CreateTime: 1794675448823 keySize: 2 valueSize: 6 sequence: 0 headerKeys: [] key: p1 payload: packed
| offset: 1 CreateTime: 1794675448832 keySize: 2 valueSize: 6 sequence: 1 headerKeys: [] key: p2 payload: packed
| offset: 2 CreateTime: 1794675448832 keySize: 2 valueSize: 7 sequence: 2 headerKeys: [] key: p1 payload: shipped
baseOffset: 3 lastOffset: 3 count: 1 baseSequence: -1 lastSequence: -1 producerId: -1 producerEpoch: -1 partitionLeaderEpoch: 0 isTransactional: false isControl: false deleteHorizonMs: OptionalLong.empty position: 107 CreateTime: 1794675449303 size: 76 magic: 2 compresscodec: none crc: 2875351962 isvalid: true
| offset: 3 CreateTime: 1794675449303 keySize: 2 valueSize: 6 sequence: -1 headerKeys: [] key: p3 payload: packed
```

**`--print-data-log`** turns on **deep iteration**, reading inside each batch, and prints its records, each line starting with `|`:

- **`offset`**: the record's offset, the base offset plus its delta.
- **`CreateTime`**: its own timestamp, in milliseconds since 1970. The batch header's is the largest of them: offsets 1 and 2 were stamped in the same millisecond, 9 ms after offset 0, and the header carries that time.
- **`keySize`**, **`valueSize`**: in bytes; `-1` means null, as a tombstone's value is.
- **`sequence`**: this record's sequence number, `baseSequence` plus its position in the batch.
- **`headerKeys`**: the names of its headers; their values are not printed.
- **`key`**, **`payload`**: the key and the value, decoded as UTF-8 strings. The key is left out when there is none.

Other options shape the output:

- **`--deep-iteration`** alone prints the record lines without `key` and `payload`.
- **`--skip-record-metadata`** prints only the key and payload of each record, `| key: p1 payload: packed`, handy for grepping values.
- **`--max-bytes N`** stops after N bytes of batches, for a quick look at the start of a 1 GiB segment.
- **`--key-decoder-class`** and **`--value-decoder-class`** take a class that turns bytes into text; the default is `StringDecoder`. For Avro or Protobuf values the strings are unreadable without one.
- **`--offsets-decoder`**, **`--transaction-log-decoder`**, **`--share-group-state-decoder`** and **`--cluster-metadata-decoder`** decode Kafka's own internal topics. The last one decoded the bootstrap records in [[installing-kafka]]; [[consumer-groups]] reads `__consumer_offsets` with the first.

A segment can be dumped while the broker writes to it: the tool only reads, and stops at the last complete batch.

## CreateTime and LogAppendTime

Every record has a timestamp, and a topic decides whose clock it is, with **`message.timestamp.type`**:

- **`CreateTime`** (the default): the producer sets it, normally to when the record was created. It is the time of the event, and it survives being copied to another cluster. The broker only rejects timestamps too far off its own clock: more than `message.timestamp.after.max.ms` in the future (one hour by default) or more than `message.timestamp.before.max.ms` in the past (no limit by default).
- **`LogAppendTime`**: the broker overwrites it with its own clock when it appends the batch. It is the time the record arrived, always in order within a partition.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic stamped --config message.timestamp.type=LogAppendTime
Created topic stamped.

$ printf 'a\nb\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic stamped

$ kafka-dump-log.sh --files /var/lib/kafka/data/stamped-0/00000000000000000000.log --print-data-log | cut -c1-120
Dumping /var/lib/kafka/data/stamped-0/00000000000000000000.log
Log starting offset: 0
baseOffset: 0 lastOffset: 1 count: 2 baseSequence: 0 lastSequence: 1 producerId: 1 producerEpoch: 0 partitionLeaderEpoch
| offset: 0 LogAppendTime: 1794675454472 keySize: -1 valueSize: 1 sequence: 0 headerKeys: [] payload: a
| offset: 1 LogAppendTime: 1794675454472 keySize: -1 valueSize: 1 sequence: 1 headerKeys: [] payload: b
```

`cut -c1-120` keeps the first 120 characters of each line so the record lines fit on screen; the batch header line is cut before its timestamp, which there reads `LogAppendTime` too. `producerId: 1` is the next ID the cluster handed out, to this second console producer. Neither record has a key, so `keySize` is `-1` and no `key:` is printed.

Both records show the same `LogAppendTime`: the broker stamps the batch once, and with that type every record in it reads the batch's time. The records' own timestamps are still in the file, but no reader uses them. A consumer sees the type as well; `print.timestamp=true` prints `LogAppendTime:1794669460519` instead of `CreateTime:`.

Timestamps matter beyond display: time-based retention and `segment.ms` both work from them, and so does looking up an offset by time. A producer that writes timestamps from the wrong year can keep a segment from ever expiring; `LogAppendTime` rules that out at the cost of losing the event's own time.

## A producer snapshot

`kafka-dump-log.sh` also reads the `.snapshot` files a roll leaves. Make the topic `rolling` of the last lesson again, with 1 MiB segments and 3000 records of 1000 bytes, so it rolls at offsets 1024 and 2048, and dump the first snapshot:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic rolling --config segment.bytes=1048576
Created topic rolling.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic rolling --num-records 3000 --record-size 1000 --throughput -1 >/dev/null

$ kafka-dump-log.sh --files /var/lib/kafka/data/rolling-0/00000000000000001024.snapshot
Dumping /var/lib/kafka/data/rolling-0/00000000000000001024.snapshot
producerId: 2 producerEpoch: 0 coordinatorEpoch: -1 currentTxnFirstOffset: OptionalLong.empty lastTimestamp: 1794675458783 firstSequence: 1008 lastSequence: 1023 lastOffset: 1023 offsetDelta: 15 timestamp: 1794675458783
```

One line per producer that had written to the partition by offset 1024: its ID and epoch, the coordinator epoch and first offset of an open transaction (none here), and its last batch, sequences 1008 to 1023 ending at offset 1023. A broker that restarts loads this, so a retry of that batch is still recognised as a duplicate.

```mistakes
- **Reading the batch header's `CreateTime` as the first record's time.** It is the largest timestamp in the batch.
- **Expecting kcat's batches to carry producer IDs.** librdkafka is not idempotent unless `enable.idempotence=true`.
- **Grepping a shallow dump for a value.** Values are printed only with `--print-data-log`.
- **Taking `LogAppendTime` for when the event happened.** It is when the broker appended it; `CreateTime` keeps the event's time.
- **Dumping a whole 1 GiB segment to look at its start.** Use `--max-bytes`.
```

## Practice

```quiz
id: rs-batch
question: "A batch header reads `baseOffset: 40 lastOffset: 44 count: 5`. What is in it?"
options:
  - Offsets 40 to 44, one record
  - text: Five records, offsets 40 to 44
    correct: true
  - Forty records
  - The records between two segments
explain: A batch holds consecutive offsets; count is how many.
```

```quiz
id: rs-producer
question: "A batch has `producerId: -1 baseSequence: -1`. What does that tell you?"
options:
  - The batch is corrupt
  - text: The producer that wrote it was not idempotent
    correct: true
  - It is a control batch
  - It was written by the broker
explain: Idempotent producers get an ID and number their records.
```

```quiz
id: rs-position
question: "A batch is at `position: 106` with `size: 79`. Where does the next batch start?"
options:
  - At 106
  - At 79
  - text: At 185
    correct: true
  - At the next offset
explain: size includes the batch's prefix, so position + size is the next batch.
```

```quiz
id: rs-logappend
question: A topic sets `message.timestamp.type=LogAppendTime`. A producer sends a record stamped a week ago. What timestamp is stored for readers?
options:
  - A week ago
  - text: The broker's time when it appended the batch
    correct: true
  - The consumer's time when it reads it
  - It is rejected as too old
explain: The broker overwrites the timestamp with its own clock.
```

```quiz
id: rs-print
question: Which option makes kafka-dump-log.sh print keys and values?
options:
  - "`--deep-iteration`"
  - text: "`--print-data-log`"
    correct: true
  - "`--verify-index-only`"
  - "`--files`"
explain: "`--deep-iteration` alone prints record lines without contents."
```

```task
id: rs-offset
title: The key at offset 27
goal: |
  The topic `parcels` holds 40 keyed records. Using `kafka-dump-log.sh` on its segment, find the record at offset 27 and write only its key to `/home/learner/lab/log-on-disk/key27.txt`.
folder: /home/learner/lab/log-on-disk
setup: |
  mkdir -p /home/learner/lab/log-on-disk
  rm -f /home/learner/lab/log-on-disk/key27.txt
  t=parcels
  opts="--partitions 1"
  @include shared/fresh-topic.sh
  seq 0 39 | awk '{ printf "c%03d:%s\n", ($1 * 37) % 100, ($1 % 2 ? "in" : "out") }' | kcat -b localhost:9092 -P -t parcels -K:
hints:
  - The segment is `/var/lib/kafka/data/parcels-0/00000000000000000000.log`.
  - "`--print-data-log` prints lines like `| offset: 27 CreateTime: ... key: ... payload: ...`."
  - "`grep '^| offset: 27 '`, then `sed 's/.* key: \\([^ ]*\\) payload:.*/\\1/'`."
checks:
  - name: key27.txt holds the key at offset 27
    run: cat /home/learner/lab/log-on-disk/key27.txt
    expect: c099
solution: |
  kafka-dump-log.sh --files /var/lib/kafka/data/parcels-0/00000000000000000000.log --print-data-log | grep '^| offset: 27 ' | sed 's/.* key: \([^ ]*\) payload:.*/\1/' > ~/lab/log-on-disk/key27.txt
```

```task
id: rs-logappend-task
title: The broker's clock
goal: |
  Create the topic `arrivals` with one partition whose records carry the broker's append time, write the three records `x`, `y` and `z` to it, and save the dump of its segment, records included, to `/home/learner/lab/log-on-disk/arrivals.txt`.
folder: /home/learner/lab/log-on-disk
setup: |
  mkdir -p /home/learner/lab/log-on-disk
  rm -f /home/learner/lab/log-on-disk/arrivals.txt
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic arrivals >/dev/null 2>&1
  timeout 60 sh -c "while kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx arrivals; do sleep 1; done"
hints:
  - "`--config message.timestamp.type=LogAppendTime` at creation."
  - "`printf 'x\\ny\\nz\\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic arrivals`"
  - "`kafka-dump-log.sh --files /var/lib/kafka/data/arrivals-0/00000000000000000000.log --print-data-log > ~/lab/log-on-disk/arrivals.txt`"
checks:
  - name: arrivals uses LogAppendTime
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name arrivals --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:message\.timestamp\.type=[A-Za-z]*'
    expect: "DYNAMIC_TOPIC_CONFIG:message.timestamp.type=LogAppendTime"
  - name: the dump has the three records, each with LogAppendTime
    run: |
      grep '^| offset: ' /home/learner/lab/log-on-disk/arrivals.txt | sed 's/^| offset: \([0-9]*\) \([A-Za-z]*\): .* payload: \(.*\)$/\1 \2 \3/'
    expect: |
      0 LogAppendTime x
      1 LogAppendTime y
      2 LogAppendTime z
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic arrivals --partitions 1 --config message.timestamp.type=LogAppendTime
  printf 'x\ny\nz\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic arrivals
  kafka-dump-log.sh --files /var/lib/kafka/data/arrivals-0/00000000000000000000.log --print-data-log > ~/lab/log-on-disk/arrivals.txt
```
