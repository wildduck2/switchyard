---
id: why-kafka-is-fast
title: Why Kafka is fast
summary: "Kafka writes to disk and is still fast, because of the way it writes: sequential appends that land in the operating system's page cache, no fsync per message, batches that travel from producer to disk to consumer unchanged, sendfile from the cache to the socket, and compression of whole batches. Read the reasons in the design docs and see each one on the lab's node."
minutes: 30
objectives:
  - Explain why sequential disk I/O and the page cache make a log on disk fast
  - Say when Kafka flushes to disk, and where its durability comes from instead
  - Explain the two inefficiencies the design removes, small I/O and byte copying, and what batching and sendfile do about them
  - Compress batches at the producer or at the topic, and compare the size on disk
  - Say why TLS turns zero-copy off
sources:
  - title: "Design: persistence and efficiency"
    url: https://kafka.apache.org/44/design/design/
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "Implementation: network layer"
    url: https://kafka.apache.org/44/implementation/network-layer/
resources:
  - title: "fincore(1)"
    url: https://man7.org/linux/man-pages/man1/fincore.1.html
    kind: reference
    note: How much of a file is in the page cache.
  - title: "sendfile(2)"
    url: https://man7.org/linux/man-pages/man2/sendfile.2.html
    kind: reference
    note: The system call behind Kafka's zero-copy reads.
---

## Don't fear the filesystem

The design page opens its section on persistence with a claim that sounds backwards: a message system should store everything on disk. Disks are slow when you seek, and fast when you read and write in order. On the hardware the page describes, a six-disk array, "the performance of linear writes ... is about 600MB/sec" while random writes manage about 100 kB/sec, over 6000 times slower ([design](https://kafka.apache.org/44/design/design/#persistence)). A log is the access pattern disks like best: appends at the end, reads that move forward.

The second half of the argument is memory. Modern operating systems use all free memory as a **page cache** for files. The design takes it as Kafka's cache, "rather than maintain as much as possible in-memory and flush it all out to the filesystem" itself:

- Data in the JVM's heap costs objects and garbage collection; data in the page cache is compact bytes, and a 32 GB machine can cache 28 to 30 GB without any collector pause.
- The page cache survives a broker restart. An in-process cache would start cold and take minutes to warm.
- Writes go into the cache and the kernel writes them out in large sequential runs; reads of recent data come from the cache without touching the disk.

And a log keeps every operation constant-time: "all operations are O(1) and reads do not block writes or each other", where a B-tree's cost grows with its size and every level is a seek. That is why Kafka can keep a week of data, or a year, where a traditional broker slows down as messages pile up.

## The page cache, seen

`fincore` shows how much of a file is in the page cache. Write about 3 MB and look at the segment:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic fast
Created topic fast.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic fast --num-records 3000 --record-size 1000 --throughput -1 >/dev/null

$ fincore /var/lib/kafka/data/fast-0/00000000000000000000.log
RES PAGES  SIZE FILE
 0B     0  2.9M /var/lib/kafka/data/fast-0/00000000000000000000.log
```

- **`RES`** and **`PAGES`**: how much of the file is in memory, in bytes and in 4 KB pages.
- **`SIZE`**: the file's size, 2.9 MB: the 3000 records, all in one segment since this topic keeps the 1 GiB default.

On the lab's node it reports nothing resident. The node is a container with a small memory allowance on a shared machine, and once the kernel has written dirty pages out to disk it is free to drop them from the cache whenever memory is short, so the cache here does not hold on to them. On a broker with memory to spare, `RES` is close to `SIZE` right after a write: the broker wrote into the cache, and a consumer reading the data soon after reads memory. A consumer that is caught up then never reaches the disk at all; the design notes that on such a cluster "you will see no read activity on the disks whatsoever".

## No fsync per message

Writing into the page cache is not writing to the disk. If the machine loses power, data the kernel has not written out yet is lost. Kafka does not force it to disk by default:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name fast --describe --all | grep -E ' flush\.(messages|ms)='
  flush.messages=9223372036854775807 sensitive=false synonyms={DEFAULT_CONFIG:log.flush.interval.messages=9223372036854775807}
  flush.ms=9223372036854775807 sensitive=false synonyms={}
```

`flush.messages` comes from the broker's `log.flush.interval.messages`, at its default. `flush.ms` lists no synonyms: its broker setting, `log.flush.interval.ms`, has no value unless you set one, so the topic falls back to its own built-in default.

`flush.messages` (fsync after this many messages) and `flush.ms` (after this many milliseconds) are both the largest 64-bit number: never. The topic configs page advises against setting them, and the hardware page says why: "durability in Kafka does not require syncing data to disk", because a failed broker recovers from its replicas ([hardware and OS](https://kafka.apache.org/44/operations/hardware-and-os/)). Forcing an fsync adds latency and takes away the kernel's freedom to order its writes. A record acknowledged with `acks=all` is in the page cache of every in-sync replica, and losing it means losing all of those machines before any of them writes it out. [[delivery-guarantees]] and [[replication-and-isr]] build on this. On a single broker, like the lab's, a power cut can lose acknowledged data; a crash of the Kafka process cannot, since the kernel still has the pages.

## Small I/O and byte copying

With the disk sorted out, the design names the two remaining costs: "too many small I/O operations, and excessive byte copying" ([design](https://kafka.apache.org/44/design/design/#efficiency)).

**Small I/O** is solved with batches. Producers group records into batches, the broker appends a batch in one write, and consumers fetch large runs of batches at once. The same records in one-record batches:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic onebyone
Created topic onebyone.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic onebyone --num-records 5000 --record-size 100 --throughput -1 --command-property batch.size=0
5000 records sent, 2624.671916 records/sec (0.25 MB/sec), 972.82 ms avg latency, 1581.00 ms max latency, 943 ms 50th, 1508 ms 95th, 1534 ms 99th, 1581 ms 99.9th.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic fast --num-records 5000 --record-size 100 --throughput -1
5000 records sent, 20661.157025 records/sec (1.97 MB/sec), 6.16 ms avg latency, 210.00 ms max latency, 3 ms 50th, 17 ms 95th, 19 ms 99th, 20 ms 99.9th.
```

**`--command-property batch.size=0`** sets a producer config for the test; a `batch.size` of 0 turns batching off, so each record is its own batch and, with one partition, its own request. The same 5000 records went about eight times slower here, 2625 against 20661 records a second, and the average send waited 973 ms instead of 6, queued behind the requests before it. Your numbers will differ; the gap will not. The segment shows why:

```console runnable
$ kafka-dump-log.sh --files /var/lib/kafka/data/onebyone-0/00000000000000000000.log | grep -c '^baseOffset'
5000
```

5000 batches for 5000 records, each with its own 61-byte header, its own network request and its own append. [[producer-basics]] tunes batching with `batch.size` and `linger.ms`.

**Byte copying** is solved by never changing a batch. The producer, the broker's log and the consumer all use the same binary format, the one `kafka-dump-log.sh` prints, so the broker writes the bytes it received and sends the bytes it stored. That makes the next trick possible.

## Zero-copy with sendfile

Sending a file to a socket the plain way takes four copies and two system calls: the kernel reads the disk into the page cache, the application reads the cache into its own buffer, writes the buffer back into a kernel socket buffer, and the kernel copies that to the network card. Linux's **`sendfile`** system call skips the middle: "Using sendfile, this re-copying is avoided by allowing the OS to send the data from pagecache to the network directly." The Java call is `FileChannel.transferTo`, which the broker uses to serve fetches from segment files.

With ten consumers of one topic, the data is read into the page cache once and sent from it ten times, with no copy through the broker's heap. The broker does not even look at the records it serves.

There is one exception: "sendfile is not used when SSL is enabled". TLS encrypts in the JVM, so the bytes have to come into user space to be encrypted, and the copying is back. [[security]] sets TLS up.

## Compressing whole batches

Records in one batch are often alike: the same field names, the same values. Compressed one by one they shrink little; compressed together they shrink a lot. So Kafka compresses **batches**: the producer compresses a batch, the broker stores it compressed, and the consumer decompresses it. "Kafka supports GZIP, Snappy, LZ4 and ZStandard compression protocols." The broker decompresses a batch only to validate it, and stores and sends it as it came.

Two settings decide the codec:

- **`compression.type` on the producer** (default `none`): the producer compresses each batch.
- **`compression.type` on the topic** (default `producer`): keep whatever the producer chose. Set to a codec, the broker recompresses every batch that does not already use it, costing broker CPU.

Write the same 20000 lines to a plain topic and to one that compresses with zstd:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic plain
Created topic plain.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic squeezed --config compression.type=zstd
Created topic squeezed.

$ seq -f 'order %g placed by customer 42 for 3 items' 1 20000 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic plain

$ seq -f 'order %g placed by customer 42 for 3 items' 1 20000 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic squeezed

$ wc -c /var/lib/kafka/data/plain-0/00000000000000000000.log /var/lib/kafka/data/squeezed-0/00000000000000000000.log
1048749 /var/lib/kafka/data/plain-0/00000000000000000000.log
  69780 /var/lib/kafka/data/squeezed-0/00000000000000000000.log
1118529 total

$ kafka-dump-log.sh --files /var/lib/kafka/data/squeezed-0/00000000000000000000.log | grep -o 'compresscodec: [a-z0-9]*' | sort | uniq -c
     65 compresscodec: zstd
```

The compressed segment is about a fifteenth of the plain one: 69780 bytes against 1048749. `seq -f` prints each number into the format, so the lines share most of their text, which is what compression feeds on; real events with more varied values shrink much less. All 65 batches in `squeezed` say `compresscodec: zstd`, though the console producer sent them uncompressed: the topic's setting made the broker recompress them, one batch at a time, so the count stays what the producer sent, about 16 KB of lines per batch before compression. Compressing at the producer is usually better, since the network carries the smaller batches and the broker does no extra work.

Compression is also where batching pays twice: larger batches compress better, which is one reason to let a producer wait a few milliseconds (`linger.ms`) to fill them.

```mistakes
- **Giving the broker a huge heap "for caching".** Kafka's cache is the page cache; a big heap takes memory from it. The lab's node runs on 256 MB.
- **Setting `flush.messages=1` for safety.** It fsyncs every message and costs most of the throughput; replication is the durability mechanism.
- **Turning batching off to lower latency.** One-record batches multiply the requests; a small `linger.ms` costs a few milliseconds and keeps the throughput.
- **Setting a codec on the topic and not on the producer.** The broker then recompresses every batch with its own CPU.
- **Expecting zero-copy with TLS on.** Encryption happens in the JVM, so sendfile is not used.
```

## Practice

```quiz
id: wf-sequential
question: Why can a log on disk be fast?
options:
  - Kafka keeps every record in its JVM heap
  - text: Appends and forward reads are sequential I/O, and recent data is served from the operating system's page cache
    correct: true
  - It fsyncs every message
  - Disks are as fast at random writes as at sequential ones
explain: Linear writes are thousands of times faster than random ones.
```

```quiz
id: wf-flush
question: By default, when does a Kafka broker fsync a partition's new records?
options:
  - After every message
  - After every batch
  - Every second
  - text: It does not force it; the operating system writes the page cache out, and replication provides durability
    correct: true
explain: flush.messages and flush.ms default to the largest long.
```

```quiz
id: wf-sendfile
question: What does sendfile save when the broker serves a fetch?
options:
  - The disk read
  - text: The copies of the data through the broker's own memory, user space and back
    correct: true
  - Compression
  - The network transfer
explain: The kernel sends from the page cache to the socket directly.
```

```quiz
id: wf-tls
question: Why does Kafka not use sendfile when TLS is on?
options:
  - TLS forbids caching
  - text: The data has to be encrypted in the JVM, so it must be read into user space
    correct: true
  - Consumers cannot decompress TLS data
  - sendfile only works with UDP
explain: Zero-copy and in-process encryption do not mix.
```

```quiz
id: wf-codec
question: "A topic has `compression.type=producer` and a producer sends lz4 batches. How are they stored?"
options:
  - Uncompressed
  - Recompressed with zstd
  - text: As lz4, as the producer sent them
    correct: true
  - With the broker's default codec
explain: "`producer` keeps the producer's codec."
```

```task
id: wf-zipped
title: A topic that compresses
goal: |
  Create the topic `zipped` with one partition whose batches the broker stores compressed with zstd, whatever the producer sends. Then write 1000 lines of text to it from the console producer, uncompressed.
setup: |
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic zipped >/dev/null 2>&1
  timeout 60 sh -c "while kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx zipped; do sleep 1; done"
hints:
  - "`--config compression.type=zstd` at creation."
  - "`seq -f 'line %g' 1 1000 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic zipped`"
checks:
  - name: zipped compresses with zstd
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name zipped --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:compression\.type=[a-z]*'
    expect: "DYNAMIC_TOPIC_CONFIG:compression.type=zstd"
  - name: it holds 1000 records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic zipped 2>/dev/null
    expect: "zipped:0:1000"
  - name: every batch on disk is zstd
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/zipped-0/00000000000000000000.log 2>/dev/null | grep '^baseOffset' | grep -o 'compresscodec: [a-z0-9]*' | sort -u
    expect: "compresscodec: zstd"
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic zipped --partitions 1 --config compression.type=zstd
  seq -f 'line %g' 1 1000 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic zipped
```

```task
id: wf-bench
title: Compress at the producer
goal: |
  The topic `bench` keeps whatever codec its producers use. Run `kafka-producer-perf-test.sh` to send 2000 records of 500 bytes to it, compressed with lz4 by the producer, and save the tool's output to `/home/learner/lab/log-on-disk/bench.txt`.
folder: /home/learner/lab/log-on-disk
setup: |
  mkdir -p /home/learner/lab/log-on-disk
  rm -f /home/learner/lab/log-on-disk/bench.txt
  t=bench
  opts="--partitions 1"
  @include shared/fresh-topic.sh
hints:
  - "`--command-property compression.type=lz4` sets the producer's codec."
  - "`kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic bench --num-records 2000 --record-size 500 --throughput -1 --command-property compression.type=lz4 > ~/lab/log-on-disk/bench.txt`"
checks:
  - name: bench.txt ends with the summary for 2000 records
    run: tail -1 /home/learner/lab/log-on-disk/bench.txt | grep -o '^2000 records sent'
    expect: 2000 records sent
  - name: every batch on disk is lz4
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/bench-0/00000000000000000000.log 2>/dev/null | grep '^baseOffset' | grep -o 'compresscodec: [a-z0-9]*' | sort -u
    expect: "compresscodec: lz4"
solution: |
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic bench --num-records 2000 --record-size 500 --throughput -1 --command-property compression.type=lz4 > ~/lab/log-on-disk/bench.txt
```
