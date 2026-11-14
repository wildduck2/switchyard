---
id: compression
title: Compression
summary: "The producer compresses whole batches with gzip, snappy, lz4 or zstd; the batch stays compressed on the broker's disk and on the way to consumers, which decompress it. Compare the codecs on real-looking records with the perf test, see the codec in each batch with kafka-dump-log.sh, and set a topic's compression.type to make the broker recompress."
minutes: 40
objectives:
  - Explain end-to-end batch compression, and why batching drives the ratio
  - Set `compression.type` and the codec levels on the producer
  - Compare `none`, `gzip`, `snappy`, `lz4` and `zstd` with `compression-rate-avg` and the log's size
  - Read `compresscodec` in `kafka-dump-log.sh` output
  - Use the topic's `compression.type` (`producer`, `uncompressed` or a codec), and know when the broker recompresses
  - Compress from the console producer with `--compression-codec`, which overrides `--command-property`
sources:
  - title: "Design: efficiency (end-to-end batch compression)"
    url: https://kafka.apache.org/44/design/design/#efficiency
  - title: "Producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Message format"
    url: https://kafka.apache.org/44/implementation/message-format/
  - title: "Monitoring: producer metrics"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "ConsoleProducer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ConsoleProducer.java
---

## Compression is per batch

Kafka does not compress records one by one. The design page explains why: "Efficient compression requires compressing multiple messages together rather than compressing each message individually", because much of the redundancy is between records of the same type, the same field names, the same customer ids, repeated in every record ([design](https://kafka.apache.org/44/design/design/#efficiency)). So the producer compresses each **batch**, and the batch travels and is stored that way:

1. The producer builds a batch and compresses its records.
2. The broker receives the compressed batch. It decompresses it to validate it, for example to check that the record count matches the batch header.
3. "The batch will remain compressed in the log and it will also be transmitted to the consumer in compressed form."
4. "The consumer decompresses any compressed data that it receives."

The batch header stays uncompressed: its offsets, count, timestamps and producer id are readable without decompressing. Bits 0 to 2 of the batch's `attributes` field name the codec: 0 none, 1 gzip, 2 snappy, 3 lz4, 4 zstd ([message format](https://kafka.apache.org/44/implementation/message-format/)).

That is also why compression and batching go together. The producer configs say it plainly: "Compression is of full batches of data, so the efficacy of batching will also impact the compression ratio (more batching means better compression)." A batch of one record compresses barely at all.

## The producer settings

| Setting | Default | Values |
| --- | --- | --- |
| `compression.type` | `none` | `none`, `gzip`, `snappy`, `lz4`, `zstd` |
| `compression.gzip.level` | -1 | 1 to 9, or -1 for the codec's default |
| `compression.lz4.level` | 9 | 1 to 17 |
| `compression.zstd.level` | 3 | -131072 to 22 |

A higher level compresses smaller and costs more CPU. Snappy has no levels. The cost is mostly on the producer, which compresses, and the consumer, which decompresses; the broker decompresses to validate but does not recompress unless the topic asks for a different codec.

## Comparing the codecs

Compression depends on the data, so first make data that looks like real events: 2000 JSON orders, one per line.

```console runnable
$ mkdir -p ~/lab/producer-basics && seq 1 2000 | awk '{printf "{\"order_id\":%d,\"customer\":\"customer-%03d\",\"status\":\"created\",\"currency\":\"EUR\",\"total_cents\":%d}\n", $1, $1 % 50, ($1 * 37) % 10000}' > ~/lab/producer-basics/orders.json

$ head -2 ~/lab/producer-basics/orders.json
{"order_id":1,"customer":"customer-001","status":"created","currency":"EUR","total_cents":37}
{"order_id":2,"customer":"customer-002","status":"created","currency":"EUR","total_cents":74}
```

`seq` counts from 1 to 2000 and `awk` turns each number into a JSON line: an id, one of 50 customers, and a made-up total. Each line is about 95 bytes.

`--payload-file` makes the perf test send a randomly chosen line of the file as each record's value. Send 20000 records to a fresh topic per codec and keep the summary and `compression-rate-avg`, "the average ratio of the compressed batch size over the uncompressed size" ([monitoring](https://kafka.apache.org/44/operations/monitoring/)):

```console runnable
$ for c in none gzip snappy lz4 zstd; do kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic comp-$c --partitions 1 >/dev/null; echo "== $c"; kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic comp-$c --num-records 20000 --payload-file ~/lab/producer-basics/orders.json --throughput -1 --command-property compression.type=$c --print-metrics | grep -E 'records sent,.*50th|^producer-metrics:compression-rate-avg:'; done
== none
20000 records sent, 22831.050228 records/sec (2.12 MB/sec), 399.47 ms avg latency, 570.00 ms max latency, 390 ms 50th, 556 ms 95th, 568 ms 99th, 570 ms 99.9th.
producer-metrics:compression-rate-avg:{client-id=perf-producer-client}                      : 1.000
== gzip
20000 records sent, 17513.134851 records/sec (1.63 MB/sec), 260.11 ms avg latency, 525.00 ms max latency, 303 ms 50th, 377 ms 95th, 381 ms 99th, 382 ms 99.9th.
producer-metrics:compression-rate-avg:{client-id=perf-producer-client}                      : 0.117
== snappy
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::load has been called by org.xerial.snappy.SnappyLoader in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/snappy-java-1.1.10.7.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

20000 records sent, 27700.831025 records/sec (2.57 MB/sec), 130.33 ms avg latency, 397.00 ms max latency, 131 ms 50th, 181 ms 95th, 183 ms 99th, 183 ms 99.9th.
producer-metrics:compression-rate-avg:{client-id=perf-producer-client}                        : 0.199
== lz4
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by net.jpountz.util.Native in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/lz4-java-1.11.2.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

20000 records sent, 29112.081514 records/sec (2.70 MB/sec), 129.18 ms avg latency, 361.00 ms max latency, 132 ms 50th, 184 ms 95th, 185 ms 99th, 186 ms 99.9th.
producer-metrics:compression-rate-avg:{client-id=perf-producer-client}                      : 0.175
== zstd
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by com.github.luben.zstd.util.Native$1 in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/zstd-jni-1.5.7-17.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

20000 records sent, 26525.198939 records/sec (2.46 MB/sec), 136.98 ms avg latency, 323.00 ms max latency, 127 ms 50th, 198 ms 95th, 203 ms 99th, 206 ms 99.9th.
producer-metrics:compression-rate-avg:{client-id=perf-producer-client}                      : 0.105
```

`>/dev/null` hides the topic tool's "Created topic" line, and `echo "== $c"` labels each run. Read the ratios as "the compressed batch is this fraction of the original": `0.105` means zstd stored the batches in about a tenth of the space, gzip close behind at `0.115`, then lz4 at `0.173` and snappy at `0.200`. zstd and gzip compressed the most, lz4 and snappy less but cheaply. Throughput moved little on one local broker, where the network is free; across a real network a batch a tenth the size is a tenth the bytes to send and to replicate.

The `WARNING` lines come from Java 25, not from Kafka. snappy, lz4 and zstd are native libraries that their Java wrappers load through JNI, and since Java 24 the JVM warns the first time code loads native code without `--enable-native-access`. The warning is harmless and goes to standard error, which is why `grep` let it through. gzip uses the JDK's own zlib and prints none.

The disk agrees. The segment of each topic holds the same 20000 records:

```console runnable
$ ls -l /var/lib/kafka/data/comp-*-0/*.log | awk '{print $5, $9}'
255778 /var/lib/kafka/data/comp-gzip-0/00000000000000000000.log
381093 /var/lib/kafka/data/comp-lz4-0/00000000000000000000.log
2146272 /var/lib/kafka/data/comp-none-0/00000000000000000000.log
431985 /var/lib/kafka/data/comp-snappy-0/00000000000000000000.log
231519 /var/lib/kafka/data/comp-zstd-0/00000000000000000000.log
```

The sizes follow the ratios: the zstd segment, 230233 bytes, is about a tenth of the uncompressed one's 2146272, and gzip, lz4 and snappy come in the same order as their `compression-rate-avg`. `ls` lists the five names in alphabetical order, and `awk` keeps the size in bytes (field 5) and the name (field 9).

## The data decides

The same codecs on data with no repetition do little. The perf test's `--record-size` makes each value random uppercase letters:

```console runnable
$ for c in lz4 zstd; do echo "== $c"; kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic comp-$c --num-records 20000 --record-size 100 --throughput -1 --command-property compression.type=$c --print-metrics | grep -E '^producer-metrics:compression-rate-avg:'; done
== lz4
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by net.jpountz.util.Native in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/lz4-java-1.11.2.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

producer-metrics:compression-rate-avg:{client-id=perf-producer-client}                      : 0.980
== zstd
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by com.github.luben.zstd.util.Native$1 in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/zstd-jni-1.5.7-17.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

producer-metrics:compression-rate-avg:{client-id=perf-producer-client}                      : 0.597
```

Random letters have almost no repeated strings for lz4 to find, so it saved 2% (`0.980`). zstd still saved about 40% (`0.597`): its entropy coding stores each letter in fewer bits, and 26 equally likely letters need about 4.7 bits of the 8 they take, a ratio of about 0.59. The JNI warnings are back because each run is a new JVM. Already compressed values, images, encrypted payloads, compress not at all. So measure on your own records, and do not turn compression on for data that will not shrink.

## The codec in the log

`kafka-dump-log.sh` shows each batch's codec in `compresscodec`:

```console runnable
$ kafka-dump-log.sh --files /var/lib/kafka/data/comp-zstd-0/00000000000000000000.log | grep '^baseOffset' | head -2 | grep -o 'count: [0-9]*\|size: [0-9]*\|compresscodec: [a-z0-9]*'
count: 145
size: 1766
compresscodec: zstd
count: 145
size: 1763
compresscodec: zstd
```

`head -2` keeps the first two batches, and `grep -o` prints only the parts that match, each on its own line. The first batch holds 145 records of about 95 bytes of value plus each record's own overhead, about 16 KB before compression, the `batch.size`, in 1765 bytes on disk.

With compression on, `batch.size` bounds the producer's estimate of the batch's compressed size. The estimate starts at a ratio of 1, as if nothing compressed, and each batch moves it towards the ratio it observed for that topic: down by at most 0.005 per batch when batches compress better, up faster when they compress worse ([CompressionRatioEstimator.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/common/record/internal/CompressionRatioEstimator.java)). So the first batches of a run hold about `batch.size` of uncompressed records, and the batches of a long-running producer hold more.

## The topic's compression.type

Topics have a `compression.type` too, and it decides what is stored: "Specify the final compression type for a given topic. This configuration accepts the standard compression codecs ('gzip', 'snappy', 'lz4', 'zstd'). It additionally accepts 'uncompressed' which is equivalent to no compression; and 'producer' which means retain the original compression codec set by the producer" ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)).

- **`producer`**, the default, stores batches as the producer sent them.
- **A codec**: if the producer's batch uses another codec, or none, the broker decompresses and recompresses it with the topic's codec, at the cost of broker CPU. The topic-level `compression.gzip.level`, `compression.lz4.level` and `compression.zstd.level` set the level it uses.
- **`uncompressed`**: the broker stores batches uncompressed, decompressing any that arrive compressed.

The broker-wide default is the broker setting of the same name, `compression.type`, also `producer` by default ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)).

Make a topic that stores gzip, and send it plain records:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic recompress --partitions 1 --config compression.type=gzip
Created topic recompress.

$ printf 'alpha\nbeta\ngamma\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic recompress

$ kafka-dump-log.sh --files /var/lib/kafka/data/recompress-0/00000000000000000000.log | grep -o 'count: [0-9]*\|compresscodec: [a-z0-9]*'
count: 3
compresscodec: gzip
```

The producer sent `none`; the log holds gzip. The setting can also be changed on an existing topic with `kafka-configs.sh`, and applies to batches written after the change:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name recompress --alter --add-config compression.type=lz4
Completed updating config for topic recompress.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name recompress --describe
Dynamic configs for topic recompress are:
  compression.type=lz4 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:compression.type=lz4, DEFAULT_CONFIG:compression.type=producer}
```

- **`--entity-type topics --entity-name recompress`**: which object to configure.
- **`--alter --add-config name=value`**: set a topic config; `--delete-config name` removes it again, back to the default.
- **`--describe`**: list the topic's configs that are set. `sensitive=false` says the value is not a secret, so it is shown. `synonyms` shows where the value comes from, the one in force first: `DYNAMIC_TOPIC_CONFIG` is the topic's own setting, and `DEFAULT_CONFIG` the built-in default, `producer`, that it overrides. A broker-wide `compression.type` would show up between them.

[[configuration-and-tuning]] goes through `kafka-configs.sh` in full. The usual advice is to leave topics at `producer` and compress in the producer, so the broker does no recompression; a codec on the topic is for when you do not control the producers.

## The console producer's own flag

The console producer always sets `compression.type` itself, from its `--compression-codec` option, after reading `--command-property` and `--command-config` ([ConsoleProducer.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ConsoleProducer.java)). Without the flag it sets `none`, so a `compression.type` passed as a property is overwritten:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic codec-test --partitions 1
Created topic codec-test.

$ printf 'x\ny\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic codec-test --command-property compression.type=zstd

$ printf 'x\ny\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic codec-test --compression-codec zstd
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by com.github.luben.zstd.util.Native$1 in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/zstd-jni-1.5.7-17.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

$ kafka-dump-log.sh --files /var/lib/kafka/data/codec-test-0/00000000000000000000.log | grep -o 'compresscodec: [a-z0-9]*'
compresscodec: none
compresscodec: zstd
```

The first run asked for zstd through `--command-property` and got none, and it printed no JNI warning, because it never loaded the zstd library; the second used `--compression-codec zstd` and got zstd. `--compression-codec` with no value means gzip. The perf test has no such flag and takes `compression.type` from `--command-property` as it is.

```mistakes
- **Compressing without batching.** One-record batches barely shrink; compression pays with `linger.ms` and `batch.size` that let batches fill.
- **Compressing data that does not compress.** Random, encrypted or already compressed values only cost CPU.
- **Setting a codec on the topic that differs from the producers'.** The broker then decompresses and recompresses every batch.
- **Passing `compression.type` to the console producer with `--command-property`.** It is overwritten; use `--compression-codec`.
- **Expecting the broker to compress on its own.** With the topic at `producer`, what the producer sends is what is stored.
```

## Practice

```quiz
id: cm-unit
question: What does the producer compress?
options:
  - Each record separately
  - Each request
  - text: Each batch, as a whole
    correct: true
  - Each segment on the broker
explain: Similar records in one batch compress far better together.
```

```quiz
id: cm-consumer
question: A topic with compression.type=producer receives zstd batches. What does a consumer get?
options:
  - Records the broker decompressed for it
  - text: The zstd batches as stored, which the consumer decompresses
    correct: true
  - An error, unless it asks for zstd
  - gzip batches
explain: The batch stays compressed end to end.
```

```quiz
id: cm-topic
question: A topic has compression.type=gzip and a producer sends lz4 batches. What is stored?
options:
  - lz4 batches
  - text: gzip batches; the broker recompresses
    correct: true
  - Uncompressed batches
  - The produce request is refused
explain: A codec on the topic is the final codec. producer keeps the producer's.
```

```quiz
id: cm-ratio
question: compression-rate-avg is 0.25. What does it mean?
options:
  - 25% of batches were compressed
  - text: Compressed batches are on average a quarter of their uncompressed size
    correct: true
  - Compression took 25% of the CPU
  - The ratio is 4 to 1 in the wrong direction
explain: It is the compressed size over the uncompressed size; lower is better.
```

```task
id: cm-zstd
title: zstd from the console
goal: |
  Write the lines of `~/lab/producer-basics/events.txt` to the topic `orders-zstd` (one partition) with the console producer, compressed with zstd, so that every batch in the log is zstd.
setup: |
  mkdir -p /home/learner/lab/producer-basics
  seq 1 50 | awk '{printf "{\"event\":\"order-created\",\"order\":%d}\n", $1}' > /home/learner/lab/producer-basics/events.txt
  @include shared/fresh-topic.sh
  fresh_topic orders-zstd --partitions 1
hints:
  - "`--command-property compression.type=zstd` is overwritten by the console producer."
  - "`--compression-codec zstd`, and `< ~/lab/producer-basics/events.txt`."
checks:
  - name: orders-zstd holds the 50 lines
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders-zstd
    expect: "orders-zstd:0:50"
    within: 20
  - name: every batch is zstd
    run: |
      d=$(kafka-dump-log.sh --files /var/lib/kafka/data/orders-zstd-0/00000000000000000000.log 2>/dev/null | grep '^baseOffset')
      echo "$d" | grep -c 'compresscodec: zstd'
      echo "$d" | grep -vc 'compresscodec: zstd'
    match: '[1-9][0-9]*\n0'
solution: |
  kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders-zstd --compression-codec zstd < ~/lab/producer-basics/events.txt
```

```task
id: cm-topic-gzip
title: Let the broker compress
goal: |
  The producers writing to `legacy` cannot be changed and send uncompressed batches. Make the topic `legacy` store gzip, then write the three lines `one`, `two` and `three` to it with the console producer, without compression.
setup: |
  @include shared/fresh-topic.sh
  fresh_topic legacy --partitions 1
hints:
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name legacy --alter --add-config compression.type=gzip`"
  - "Set the config first; it applies to batches written after it."
checks:
  - name: the topic's compression.type is gzip
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name legacy --describe 2>/dev/null | grep -c '^ *compression.type=gzip '
    expect: "1"
  - name: the log holds the three records in gzip
    run: |
      d=$(kafka-dump-log.sh --files /var/lib/kafka/data/legacy-0/00000000000000000000.log 2>/dev/null | grep '^baseOffset')
      echo "$d" | grep -c 'compresscodec: gzip'
      echo "$d" | grep -vc 'compresscodec: gzip'
      kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic legacy
    match: '[1-9][0-9]*\n0\nlegacy:0:3'
    within: 20
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name legacy --alter --add-config compression.type=gzip
  printf 'one\ntwo\nthree\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic legacy
```
