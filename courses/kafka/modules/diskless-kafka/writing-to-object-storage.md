---
id: writing-to-object-storage
title: Writing straight to object storage
summary: "A diskless design takes the log off the broker. Brokers, or agents, become stateless: they buffer writes from many partitions into one object, upload it, and ask a separate coordinator to give the batches their offsets. Read what a classic broker keeps on disk and when it assigns offsets, then follow the diskless write and read paths of KIP-1163 and KIP-1164, what they do to ordering, idempotence, transactions and compaction, and how all this differs from tiered storage."
minutes: 35
objectives:
  - List what a classic broker keeps for each partition replica, and show with `kafka-dump-log.sh` that the leader assigns offsets when it appends
  - Describe the diskless write path, shared objects, a coordinator that orders batches, an acknowledgement after upload and commit, and its read path
  - Look up which object holds an offset from a coordinator's batch table, and count the reads a consumer needs
  - Say what a separate sequencer does to ordering, idempotent producers, transactions and compaction, in KIP-1163 and KIP-1164
  - Tell diskless topics from tiered storage (KIP-405), and say why tiered storage does not remove the replication bill
sources:
  - title: "KIP-1150: Diskless Topics"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1150:+Diskless+Topics
  - title: "KIP-1163: Diskless Core"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1163:+Diskless+Core
  - title: "KIP-1164: Diskless Coordinator"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1164:+Diskless+Coordinator
  - title: "Operations: tiered storage"
    url: https://kafka.apache.org/44/operations/tiered-storage/
  - title: "WarpStream: architecture (vendor documentation)"
    url: https://docs.warpstream.com/warpstream/overview/architecture
  - title: "AutoMQ: architecture overview (vendor documentation)"
    url: https://docs.automq.com/automq/architecture/overview
  - title: "Aiven: batching and delivery in diskless topics (vendor documentation)"
    url: https://aiven.io/docs/products/kafka/diskless/concepts/batching-and-delivery
  - title: "Aiven: diskless topics architecture (vendor documentation)"
    url: https://aiven.io/docs/products/kafka/diskless/concepts/diskless-topics-architecture
  - title: "Aiven: diskless topics limitations (vendor documentation)"
    url: https://aiven.io/docs/products/kafka/diskless/concepts/limitations
---

## What a classic broker holds

Every replica of a classic partition is a directory of files on the broker that holds it ([[the-log-on-disk]]). Make one on the default node and look:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic ledger --partitions 1
Created topic ledger.

$ seq 1 10 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ledger

$ seq 11 15 | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ledger

$ ls /var/lib/kafka/data/ledger-0/
00000000000000000000.index  00000000000000000000.timeindex  partition.metadata
00000000000000000000.log    leader-epoch-checkpoint
```

- **`.log`, `.index`, `.timeindex`**: the segment and its offset and time indexes.
- **`leader-epoch-checkpoint`**: which leader epoch began at which offset, used to cut a returning replica's log ([[replication-and-isr]]).
- **`partition.metadata`**: the topic id.

Beside these the broker keeps the producer state (for idempotence and transactions) in memory and in `.snapshot` files, and the high watermark in `replication-offset-checkpoint` at the top of the data directory. The listing has no `.snapshot` yet: the broker writes one when a segment rolls or the broker shuts down, not on every append. All of it is **state**: a broker that holds replicas cannot be replaced by an empty one without copying them, which is what made the reassignments of [[reassignment-and-scaling]] take as long as the data was large.

Now see who gave the records their offsets:

```console runnable
$ kafka-dump-log.sh --files /var/lib/kafka/data/ledger-0/00000000000000000000.log | grep -o 'baseOffset: [0-9]* lastOffset: [0-9]* count: [0-9]*'
baseOffset: 0 lastOffset: 9 count: 10
baseOffset: 10 lastOffset: 14 count: 5
```

Two producers, two batches: offsets 0 to 9 (`count: 10`) and 10 to 14 (`count: 5`). The second producer knew nothing of the first, yet its batch starts at 10. A producer sends each batch with offsets counted from 0; the **leader** sets the real base offset at the moment it appends the batch to its log. In classic Kafka the partition leader is the **sequencer**: one broker per partition, which is why every write must go to it, and why a producer cannot simply use the broker in its own zone.

## The diskless write path

A diskless design removes the per-partition files and the per-partition sequencer from the broker. KIP-1163 ("Diskless Core") describes the write path for Apache Kafka, and the vendors' designs follow the same shape:

1. **Any broker accepts a produce** for any diskless partition: "produce requests do not need to be handled by the partition leader". A producer can use the broker in its own zone.
2. **The broker buffers** produce requests from all its clients, for all partitions, "until exceeding some size or time limit": `diskless.append.buffer.max.bytes` and `diskless.append.commit.interval.ms`. The KIP's latency breakdown says "up to 250ms or 4MiB (both configurable)".
3. **It uploads one object**, a shared log segment (the KIP also calls it a WAL segment) holding batches of many partitions, to object storage.
4. **It commits the batch coordinates** (the object, and each batch's partition and byte range) to the **Diskless Coordinator** of KIP-1164.
5. **The coordinator assigns offsets** to the batches, which orders them within each partition, persists the coordinates, then answers.
6. **The broker answers the buffered produce requests.** Only now does the producer's `send()` complete.

WarpStream's agents work the same way: "Data streams directly from the Agent to object storage", agents "make a few files per second, but each file contains records from multiple topics and partitions", and a metadata store keeps "the mapping between files in object storage and ranges of offsets in each Kafka topic-partition". Writing one object per partition instead would be far too many requests: the page puts a file per partition every 100 ms at "roughly $130/month in S3 PUT operations alone", per partition.

Two consequences follow from step 6:

- **`acks` stops meaning much.** Aiven's diskless topics "always acknowledge writes only after the data is successfully stored in object storage", whatever the producer's `acks` says ([batching and delivery](https://aiven.io/docs/products/kafka/diskless/concepts/batching-and-delivery), vendor documentation). There are no followers to wait for, and no faster answer to give.
- **Produce latency includes the buffer wait, a PUT and a commit.** KIP-1163 aims for "a Produce request latency of P50 ~500ms P99 ~1-2 sec". The next lesson measures the same trade with a producer's `linger.ms`.

## A coordinator's table

The coordinator holds, per partition, a table of batches: offset range, object, position. A consumer asks for an offset; the broker looks it up, reads that byte range from the object store (or its cache), and returns it. An example:

| Object | Partition | Offsets | Bytes in the object |
| --- | --- | --- | --- |
| `wal-0001` | `orders-0` | 0 to 99 | 0 to 52 KB |
| `wal-0001` | `orders-1` | 0 to 49 | 52 to 78 KB |
| `wal-0002` | `orders-0` | 100 to 179 | 0 to 41 KB |
| `wal-0002` | `payments-0` | 0 to 9 | 41 to 46 KB |
| `wal-0003` | `orders-1` | 50 to 120 | 0 to 37 KB |

Offset 150 of `orders-0` is in `wal-0002`. Reading `orders-1` from 0 to 120 takes two ranged reads, one from `wal-0001` and one from `wal-0003`. Each object mixes partitions, so a consumer of one partition reads small slices of many objects. That is why every design **merges** the small objects later into per-partition ones: WarpStream's agents compact "those small files into larger files" in the background (a file-level merge, not Kafka's log compaction); KIP-1164 works "by periodically combining batches from Diskless topics into Kafka segments and offloading them to tiered storage".

The read side of KIP-1163 keeps Kafka's own mechanism: "Diskless will rely on the existing follower fetching mechanism" (`PreferredReadReplica`, the KIP-392 feature of the last lesson), so consumers read from a replica in their rack; "Local segments on replicas will be the caching mechanism, not the persistence mechanism", and a replica reads the object store when the offset is not in its cache. Replicas still exist, but for caching and client placement: "Kafka delegates replication of diskless topics to object storage, and does not perform replication itself", "these replicas are never added to the ISR", and "It is a valid state for the partition to be healthy, with an empty ISR." Leaders are still elected, for two jobs only: "Partition leaders are still elected to upload to tiered storage, and handle share fetches" ("ShareFetch requests can only be served by the share-partition leader").

## What a separate sequencer changes

Moving the sequencer from the partition leader to a coordinator touches every guarantee that depended on it:

- **Ordering.** Order within a partition is the order in which the coordinator commits batches, not the order in which they reached different brokers. One producer still sees its own records in order, because its batches carry sequence numbers (below). Aiven's Batch Coordinator "preserves message order within partitions" (vendor documentation); within an object there is no order across partitions, and none is needed.
- **Idempotent producers.** In classic Kafka the leader checks each batch's producer id, epoch and sequence against the `.snapshot` state. In KIP-1164 the check moves to the commit: each batch in a `DisklessCommitFile` request carries its producer id, epoch and base and last sequence, and the reply marks each with `IsDuplicate`, "True if this batch was a duplicate of an already committed batch." KIP-1163 says idempotent produce is planned to work as for classic topics, with details in a separate KIP.
- **Transactions.** The coordinator needs producer and transaction state too. KIP-1163 targets "v2 and newer transaction versions" only (the KIP-890 protocol of [[transactions-and-exactly-once]]), with transactions able to span diskless and classic topics; KIP-1164 leaves transaction management "out of scope" for a later KIP. Products differ most here: Aiven's diskless topics state that "Transactions are not supported for produce or consume operations."
- **Compaction.** Compaction rewrites a partition's log by key. With the log spread over shared objects, there is no per-partition file to rewrite. KIP-1150 says "Diskless Topics can be compacted by offloading to Tiered Storage and performing compaction there", which depends on KIP-1272 ("Support compacted topic in tiered storage"), itself still under discussion. Aiven: "Compacted topics are not supported." WarpStream supports them with its own algorithm and limits (the last lesson lists them).
- **The coordinator itself** must be durable and ordered. KIP-1164 keeps it inside Kafka: "The source of truth for the coordinator will be the `__diskless_metadata` topic", which "will have multiple partitions, effectively creating multiple coordinators", each partition's leader coordinating a shard of user partitions, and a local SQLite database that is "a local metadata cache, not the source of truth". The vendors use other stores (the last lesson).

## Stateless brokers

With no log on the broker, a broker holds only caches and buffered, not yet acknowledged, writes. AutoMQ's architecture page describes the result as "completely stateless Broker nodes", which makes "second-level partition reassignment" possible because no data is copied, where classic Kafka scaling "typically takes several hours". WarpStream's agent is "a single stateless binary", and "any Agent can act as the leader for any topic". This is the **elasticity** half of the argument: adding or removing a broker is starting or stopping a process, which suits autoscaling and spot instances.

## Diskless is not tiered storage

[[retention-and-tiered-storage]] taught Kafka's tiered storage (KIP-405): "Kafka cluster is configured with two tiers of storage - local and remote" ([tiered storage](https://kafka.apache.org/44/operations/tiered-storage/)). Closed segments are uploaded to object storage and deleted locally after `local.retention.*`. That cuts **disk** cost and makes brokers lighter to move, but every write still goes to a leader and is replicated to the followers on local disks first: the replication line of the last lesson's bill is untouched. Diskless writes go to object storage **first**, so the copies between brokers never happen.

The two meet. KIP-1150 has diskless topics "copy data to Tiered Storage", so the object store holds first the shared WAL objects and later ordinary tiered segments, and readers of old data use the tiered-storage path. The default node has tiering off:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic tiered-try --config remote.storage.enable=true
Error while executing topic command : Tiered Storage functionality is disabled in the broker. Topic cannot be configured with remote log storage.
[2026-11-15 14:05:05,859] ERROR org.apache.kafka.common.errors.InvalidConfigurationException: Tiered Storage functionality is disabled in the broker. Topic cannot be configured with remote log storage.
 (org.apache.kafka.tools.TopicCommand)
```

The tool reports the broker's refusal twice: once as `Error while executing topic command`, then as an `ERROR` log line with a timestamp, the exception, `InvalidConfigurationException`, and the class that logged it, `TopicCommand`. No topic was created. [[retention-and-tiered-storage]] turned tiering on by restarting the node with Kafka's test plugin, `LocalTieredStorage`, whose "remote" tier is a local folder, and watched closed segments leave the broker's disk; this lesson does not need it. Kafka 4.4 has no diskless topics at all: KIP-1150 is accepted, and its core and coordinator KIPs are under discussion.

```mistakes
- **Calling tiered storage diskless.** Tiered storage uploads closed segments after local replication; the replication traffic stays.
- **Expecting acks=1 to make a diskless write faster.** The write is acknowledged after the upload and the commit, whatever `acks` says.
- **Thinking stateless means no replicas.** KIP-1163 keeps replicas for caching and client placement; they are just never in the ISR.
- **Reading WarpStream's "compaction" as log compaction.** It merges small files; key-based compaction is a separate feature with its own limits.
- **Assuming every Kafka feature carries over.** Transactions and compaction are where diskless products differ; read each product's limits.
```

## Practice

```quiz
id: wo-sequencer
question: In classic Kafka, which component assigns a batch's offsets?
options:
  - The producer
  - The controller
  - text: The partition leader, when it appends the batch to its log
    correct: true
  - The followers, by majority
explain: Producers send offsets counted from 0; the leader sets the base offset at append time.
```

```quiz
id: wo-ack
question: In KIP-1163's write path, when does the producer get its acknowledgement?
options:
  - When the broker has the record in memory
  - When two followers have it
  - text: After the broker has uploaded the shared object and the coordinator has committed the batches and assigned their offsets
    correct: true
  - When a consumer has read it
explain: The broker answers the buffered requests only after the commit.
```

```quiz
id: wo-shared
question: Why does a diskless broker write one object holding many partitions instead of one per partition?
options:
  - Object stores cannot hold small files
  - text: Object stores bill every request, so one larger PUT for many partitions costs far less than many small ones
    correct: true
  - To keep partitions in order
  - Kafka requires it
explain: The price is a later merge into per-partition objects.
```

```quiz
id: wo-isr
question: What does KIP-1163 say about the ISR of a diskless partition?
options:
  - It must hold three replicas
  - text: Diskless replicas are never in the ISR, and an empty ISR is a valid healthy state
    correct: true
  - It holds only the leader
  - The coordinator is the ISR
explain: Durability comes from the object store, not from followers.
```

```quiz
id: wo-tiered
question: Which statement about tiered storage (KIP-405) and diskless topics is right?
options:
  - They are two names for the same thing
  - text: Tiered storage uploads closed segments after local replication, so the replication traffic stays; diskless writes go to object storage first
    correct: true
  - Tiered storage removes followers
  - Diskless topics cannot use tiered storage
explain: KIP-1150 has diskless topics copy data into tiered storage later.
```

```quiz
id: wo-coord
question: Where does KIP-1164's Diskless Coordinator keep its source of truth?
options:
  - In PostgreSQL
  - In a local SQLite file
  - text: In the internal topic `__diskless_metadata`, with SQLite only as a local cache
    correct: true
  - In ZooKeeper
explain: "\"The SQLite DB will be a local metadata cache, not the source of truth.\""
```

```task
id: wo-offsets
title: Show who assigned the offsets
goal: |
  On the default node, create the topic `seq` with 1 partition. Write the lines `a`, `b` and `c` to it with one console producer, then the lines `d` and `e` with a second one. Save the base and last offset of every batch in its first segment to `~/lab/diskless/batches.txt`, one batch per line, in the form `baseOffset: N lastOffset: M`, using `kafka-dump-log.sh`.
folder: /home/learner/lab/diskless
setup: |
  @include shared/diskless.sh
  labdir diskless
  rm -f /home/learner/lab/diskless/batches.txt
  if klab status | grep -q '^cluster node'; then klab stop >/dev/null; fi
  kafka-topics.sh --bootstrap-server $B --delete --if-exists --topic seq >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && kafka-topics.sh --bootstrap-server $B --list 2>/dev/null | grep -qx seq; do i=$((i + 1)); sleep 1; done
hints:
  - "`printf '%s\\n' a b c | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic seq`"
  - "`kafka-dump-log.sh --files /var/lib/kafka/data/seq-0/00000000000000000000.log | grep -o 'baseOffset: [0-9]* lastOffset: [0-9]*'`"
checks:
  - name: seq holds 5 records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic seq 2>/dev/null
    expect: "seq:0:5"
  - name: batches.txt matches the segment
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/seq-0/00000000000000000000.log 2>/dev/null | grep -o 'baseOffset: [0-9]* lastOffset: [0-9]*' > /tmp/wo-batches.expected
      if [ -s /tmp/wo-batches.expected ] && cmp -s /tmp/wo-batches.expected /home/learner/lab/diskless/batches.txt; then echo same; else echo differs; fi
    expect: same
  - name: the batches run from 0 to 4 without a gap
    run: "awk '{ if ($2 != next_) bad=1; next_ = $4 + 1 } END { print (bad ? \"gap\" : \"from 0 to \" next_ - 1) }' next_=0 /home/learner/lab/diskless/batches.txt"
    expect: "from 0 to 4"
solution: |
  mkdir -p ~/lab/diskless
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic seq --partitions 1
  printf '%s\n' a b c | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic seq
  printf '%s\n' d e | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic seq
  kafka-dump-log.sh --files /var/lib/kafka/data/seq-0/00000000000000000000.log | grep -o 'baseOffset: [0-9]* lastOffset: [0-9]*' > ~/lab/diskless/batches.txt
```

```task
id: wo-lookup
title: Read the coordinator's table
goal: |
  Use the coordinator table in this lesson (objects `wal-0001` to `wal-0003`). Write `~/lab/diskless/lookup.txt` with four lines, in this order:

  - `orders-0@150=` the object that holds offset 150 of `orders-0`
  - `orders-1@50=` the object that holds offset 50 of `orders-1`
  - `reads_orders-1=` how many ranged object reads a consumer needs for `orders-1` offsets 0 to 120
  - `partitions_in_wal-0002=` how many partitions have batches in `wal-0002`
folder: /home/learner/lab/diskless
setup: |
  mkdir -p /home/learner/lab/diskless
  rm -f /home/learner/lab/diskless/lookup.txt
hints:
  - "Find the row whose partition matches and whose offset range contains the offset."
checks:
  - name: lookup.txt has the four answers
    run: cat /home/learner/lab/diskless/lookup.txt
    expect: |
      orders-0@150=wal-0002
      orders-1@50=wal-0003
      reads_orders-1=2
      partitions_in_wal-0002=2
solution: |
  mkdir -p ~/lab/diskless
  printf '%s\n' orders-0@150=wal-0002 orders-1@50=wal-0003 reads_orders-1=2 partitions_in_wal-0002=2 > ~/lab/diskless/lookup.txt
```
