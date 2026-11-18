---
id: kv-and-object-store
title: KV and object store
summary: "JetStream's key-value store is a stream with one subject per key and a per-subject history limit, and its object store is a stream of chunks. Create a bucket, put, get, create and update with revisions, read a key's history, delete and purge, watch changes, and look at the stream underneath; store a file in an object bucket under a name you choose and fetch it back byte for byte. Then build the same table on Kafka with a compacted topic and tombstones, see what it cannot answer, compare the alternatives, and decide when you would pick NATS JetStream over Kafka, and the reverse."
minutes: 40
objectives:
  - Create a KV bucket with a history, and put, get, get by revision, list and read the history of keys
  - Use create and update as compare-and-set, and read the error a stale revision returns
  - Delete and purge keys and tell the delete marker from a purge
  - Watch a bucket with a bounded nats kv watch, and find the KV_ stream, its subjects and its limits under the bucket
  - Store a file in an object store bucket under a name chosen with --name, list it, fetch it back and compare it, and explain its chunks
  - Build the same table on a compacted Kafka topic with tombstones, and say what it cannot do that the KV store does
  - Say when you would pick NATS JetStream over Kafka, and Kafka over NATS JetStream
sources:
  - title: "NATS docs: key/value store"
    url: https://docs.nats.io/nats-concepts/jetstream/key-value-store
  - title: "NATS docs: key/value store walkthrough"
    url: https://docs.nats.io/nats-concepts/jetstream/key-value-store/kv_walkthrough
  - title: "NATS docs: object store"
    url: https://docs.nats.io/nats-concepts/jetstream/object-store/obj_store
  - title: "NATS docs: JetStream headers (KV-Operation, Nats-Rollup)"
    url: https://docs.nats.io/nats-concepts/jetstream/headers
  - title: "natscli v0.5.1 source: kv and object commands"
    url: https://github.com/nats-io/natscli/blob/v0.5.1/cli/kv_command.go
  - title: "Kafka design: log compaction"
    url: https://kafka.apache.org/44/design/design/
  - title: "RabbitMQ: streams"
    url: https://www.rabbitmq.com/docs/streams
  - title: "Apache Pulsar: concepts and architecture"
    url: https://pulsar.apache.org/docs/next/concepts-architecture-overview/
  - title: "Redpanda: Kafka compatibility"
    url: https://docs.redpanda.com/current/develop/kafka-clients/
  - title: "Amazon SQS: deduplication in FIFO queues"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/using-messagededuplicationid-property.html
  - title: "Google Cloud Pub/Sub: subscription overview"
    url: https://cloud.google.com/pubsub/docs/subscription-overview
  - title: "Azure Service Bus: duplicate detection"
    url: https://learn.microsoft.com/en-us/azure/service-bus-messaging/duplicate-detection
resources:
  - title: "ADR-8: JetStream key-value store"
    url: https://github.com/nats-io/nats-architecture-and-design/blob/main/adr/ADR-8.md
    kind: spec
    note: How every client must map buckets to streams, keys to subjects and deletes to markers; the source of the KV_ and $KV. names.
  - title: "Jepsen: NATS 2.12.1"
    url: https://jepsen.io/analyses/nats-2.12.1
    kind: article
    note: An independent test of JetStream under faults, with lost writes under coordinated power failures caused in part by the default fsync policy; read it before choosing on durability.
  - title: "Redis course: streams"
    url: https://redis.io/docs/latest/develop/data-types/streams/
    kind: docs
    note: Redis Streams, the other in-memory-first log; the Redis course in this site teaches it hands-on.
---

## A table built on a stream

The last three lessons used streams as logs and as queues. JetStream builds two more things out of them. The docs: the Key/Value store lets clients "create buckets and use them as immediately (as opposed to eventually) consistent, persistent associative arrays", and "this is an abstraction on top of the Stream functionality". A **bucket** is a stream, a **key** is a subject in it, a **value** is the last message on that subject, and the **history** is the stream's per-subject limit from the second lesson.

## A bucket

```console runnable
$ nats kv add PRICES --history 5
Information for Key-Value Store Bucket PRICES created 2026-11-16 00:04:35

Configuration:

            Bucket Name: PRICES
           History Kept: 5
          Values Stored: 0
             Compressed: false
  Per-Key TTL Supported: false
     Backing Store Kind: JetStream
            Bucket Size: 0 B
    Maximum Bucket Size: unlimited
     Maximum Value Size: unlimited
            Maximum Age: unlimited
       JetStream Stream: KV_PRICES
                Storage: File

Cluster Information:

                   Name: 
                 Leader: NDJPVIOKV6ALAKGA26VHU3BZNGGFUJ4RDMYH2YRP2PPQ5YCA2DOUL6WP
```

- **`--history 5`**: keep the last five values of each key; 1 by default, at most 64. **`History Kept: 5`**.
- **`JetStream Stream: KV_PRICES`**: the stream underneath, named `KV_` plus the bucket.
- **`Per-Key TTL Supported: false`**: `--marker-ttl` would allow a TTL per key (2.11 and later); **`Maximum Age`** is the bucket-wide `--ttl`.
- **`Cluster Information`**: printed even on one server. `Name` is empty because the server belongs to no cluster, and `Leader` is the server's own id: the bucket's stream has one copy, led by the only server there is.
- `kv add` takes no prompts, so no `--defaults` here.

### Put, get, revisions

```console runnable
$ nats kv put PRICES acme 101
101

$ nats kv put PRICES acme 102
102

$ nats kv put PRICES globex 55
55

$ nats kv put PRICES acme 103
103

$ nats kv get PRICES acme
PRICES > acme revision: 4 created @ 2026-11-16 00:04:35

103

$ nats kv get PRICES acme --raw
103

$ nats kv get PRICES acme --revision 2 --raw
102
```

- **`put BUCKET KEY VALUE`**: set the key; the CLI echoes the value.
- **`PRICES > acme revision: 4 created @ ...`**: the bucket, the key, the revision and when it was written, then the value after a blank line.
- **`revision: 4`**: a value's revision is its **stream sequence**. `acme` was written at 1, 2 and 4, `globex` at 3: one sequence across the whole bucket.
- **`--revision 2`**: an older value, still in the history.
- **`--raw`**: the value's bytes only, with no newline after them, so in a terminal the next prompt starts on the same line. That is why this module's checks run `echo` after a `kv get --raw`.

```console runnable
$ nats kv history PRICES acme
╭──────────────────────────────────────────────────────────────╮
│                   History for PRICES > acme                  │
├──────┬──────────┬─────┬─────────────────────┬────────┬───────┤
│ Key  │ Revision │ Op  │ Created             │ Length │ Value │
├──────┼──────────┼─────┼─────────────────────┼────────┼───────┤
│ acme │        1 │ PUT │ 2026-11-16 00:04:35 │ 3      │ 101   │
│ acme │        2 │ PUT │ 2026-11-16 00:04:35 │ 3      │ 102   │
│ acme │        4 │ PUT │ 2026-11-16 00:04:35 │ 3      │ 103   │
╰──────┴──────────┴─────┴─────────────────────┴────────┴───────╯

$ nats kv ls PRICES
globex
acme
```

- **`Op`**: `PUT`, or `DELETE` and `PURGE` below. **`Length`**: the value's size in bytes. Revision 3 is missing from `acme`'s history because it belongs to `globex`.
- **`kv ls`**: the keys in the order of their latest revision, `globex` (3) before `acme` (4), not by name.

### Compare and set

Two operations make a bucket usable for coordination, from the docs: **create**, "associate the value with a key only if there is currently no value associated with that key", and **update**, "compare and set (aka compare and swap)".

```console runnable
$ nats kv create PRICES initech 7
7

$ nats kv create PRICES initech 8
nats: error: nats: nats: API error: code=400 err_code=10071 description=wrong last sequence: 5: key exists

$ nats kv update PRICES acme 104 4
104

$ nats kv update PRICES acme 999 4
nats: error: nats: nats: API error: code=400 err_code=10071 description=wrong last sequence: 6: nats: key revision mismatch
```

Both errors are the server's `wrong last sequence` (code 10071) from the last lesson, carrying the key's real revision, 5 and then 6; the client library adds `key exists` or `key revision mismatch`, and the repeated `nats:` prefixes are the CLI's and the library's wrapping.

- **`create`** succeeded once; the second found the key at revision 5 and failed. That is a lock: whoever creates the key holds it, and deleting it releases it.
- **`update KEY VALUE REVISION`**: write only if the key's current revision is `4`. The first update did (and made revision 6); the second, still holding 4, was refused. This is the same `Nats-Expected-Last-Subject-Sequence` check as the last lesson, which the client library sets for you.

### Delete and purge

```console runnable
$ nats kv del PRICES globex --force

$ nats kv get PRICES globex
nats: error: nats: key not found

$ nats kv history PRICES globex
╭───────────────────────────────────────────────────────────────────╮
│                    History for PRICES > globex                    │
├────────┬──────────┬────────┬─────────────────────┬────────┬───────┤
│ Key    │ Revision │ Op     │ Created             │ Length │ Value │
├────────┼──────────┼────────┼─────────────────────┼────────┼───────┤
│ globex │        3 │ PUT    │ 2026-11-16 00:04:35 │ 2      │ 55    │
│ globex │        7 │ DELETE │ 2026-11-16 00:04:35 │ 0      │       │
╰────────┴──────────┴────────┴─────────────────────┴────────┴───────╯

$ nats kv purge PRICES acme --force

$ nats kv history PRICES acme
╭────────────────────────────────────────────────────────────────╮
│                    History for PRICES > acme                   │
├──────┬──────────┬───────┬─────────────────────┬────────┬───────┤
│ Key  │ Revision │ Op    │ Created             │ Length │ Value │
├──────┼──────────┼───────┼─────────────────────┼────────┼───────┤
│ acme │        8 │ PURGE │ 2026-11-16 00:04:35 │ 0      │       │
╰──────┴──────────┴───────┴─────────────────────┴────────┴───────╯
```

`del` and `purge` print nothing when they succeed.

- **`del`** writes a **delete marker**: an empty message with the header `KV-Operation: DEL`. The key reads as gone (`key not found`), and its history stays: the put at 3 and the `DELETE` at 7, with length 0.
- **`purge`** writes a marker with `KV-Operation: PURGE` *and* `Nats-Rollup: sub`, which tells the stream to drop every earlier message on that subject. The history is now one line, the `PURGE` at 8; revisions 1, 2, 4 and 6 are gone. This is why a KV stream allows rollups.
- **`--force`**: no confirmation prompt. Without it, `del` asks "Delete key PRICES > globex?".

### Watching

A watch is a consumer on the bucket: it first sends the current value of each key, then every change. `nats kv watch` has no count or idle option, so this module bounds it with `timeout`:

```sh runnable
mkdir -p ~/lab/nats
rm -f ~/lab/nats/watch.txt
timeout 6 nats kv watch PRICES > ~/lab/nats/watch.txt 2>&1 &
i=0; until grep -q initech ~/lab/nats/watch.txt || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done
nats kv put PRICES initech 9 > /dev/null
nats kv put PRICES umbrella 12 > /dev/null
wait
cat ~/lab/nats/watch.txt
```

```text
[2026-11-16 00:04:35] PUT PRICES > initech: 7
[2026-11-16 00:04:35] DELETE PRICES > globex
[2026-11-16 00:04:35] PURGE PRICES > acme
[2026-11-16 00:04:35] PUT PRICES > initech: 9
[2026-11-16 00:04:35] PUT PRICES > umbrella: 12
```

- **The first lines**: the latest entry of every key in revision order, `initech` at 5, the `globex` delete marker at 7 and the `acme` purge marker at 8, markers included (`--deletes=false` would hide them, `--history` would send every kept revision, `--updates` only new changes).
- **`timeout 6`**: ends the watch after six seconds, the bound this command needs (`timeout` then exits with status 124).
- **The `until` loop**: waits, at most five seconds, for the watcher's first entry, `initech`. Once the watch has started, the server has fixed which current entries it sends first, so the two new puts come after them. Puts made before the watch started would show only as the newest value of `initech`, since a watch begins with the latest entry of each key. **`rm -f`** first, so a file left by an earlier run cannot end the wait early.
- **`nats kv watch PRICES 'user.>'`**: keys are subjects, so a watch can take wildcards.

### The stream underneath

```console runnable
$ nats stream info KV_PRICES | grep -E 'Subjects|Retention|Discard|Per Subject|Rollups|Direct Get|Msg Delete|Messages:'
                     Subjects: $KV.PRICES.>
                    Retention: Limits
               Discard Policy: New
                   Direct Get: true
            Allows Msg Delete: false
               Allows Rollups: true
             Maximum Messages: unlimited
          Maximum Per Subject: 5
                     Messages: 6
             Deleted Messages: 2
           Number of Subjects: 4

$ nats stream subjects KV_PRICES --names
$KV.PRICES.umbrella
$KV.PRICES.acme
$KV.PRICES.globex
$KV.PRICES.initech
```

- **`$KV.PRICES.>`**: every key `k` is the subject `$KV.PRICES.k`. Keys therefore follow subject rules: letters, digits, `-`, `_`, `/`, `=` and `.`, and dots make a hierarchy.
- **`Maximum Per Subject: 5`**: the history. The sixth put of a key drops its oldest.
- **`Discard Policy: New`**: a KV stream refuses a write rather than drop old values when a bucket-wide limit is reached. **`Maximum Messages: unlimited`** is that limit for the message count; the grep for `Messages:` caught it too.
- **`Messages: 6`**: what is left after the lesson's writes: one purge marker for `acme`, the put and the delete marker of `globex`, two values of `initech` and one of `umbrella`. Revisions ran to 10.
- **`Deleted Messages: 2`**: the gaps inside the stream, sequences 4 and 6, `acme` values the purge removed. Sequences 1 and 2 went too, but they were the start of the stream, so the stream's first sequence moved to 3 instead of leaving a gap.
- **The subjects**: one per key, the deleted `globex` included, since its marker is still a message; sorted by message count, fewest first: `umbrella` and `acme` with one each, in no fixed order, then `globex` and `initech` with two.
- **`Allows Rollups: true`**, **`Allows Msg Delete: false`**: purges go through rollups; single messages cannot be deleted through the API.
- **`Direct Get: true`**: a `get` is a direct read of the last message on a subject, by any replica. The docs warn that reads through direct get do not guarantee read-your-writes on a cluster.

Anything that can read a stream can read a bucket: `nats sub '$KV.PRICES.>' --all --raw -T --wait 5s` replays it like the second lesson's streams.

## The object store

An **object store** bucket holds files of any size by cutting them into chunks: "a JetStream-based storage for large objects". Its stream is `OBJ_` plus the bucket.

```console runnable
$ head -c 300000 /dev/urandom > ~/lab/nats/report.bin

$ nats object add FILES --description "Lab files" > /dev/null

$ nats object put FILES ~/lab/nats/report.bin --name report.bin --no-progress

Object information for FILES > report.bin

               Size: 293 KiB
  Modification Time: 2026-11-16 00:04:41
             Chunks: 3
             Digest: SHA-256 3dd1ee2f060e66048631fda7866be2519c25460d4d6458bd9f07fae241ce9afb

$ nats object ls FILES
╭────────────────────────────────────────────╮
│               Bucket Contents              │
├────────────┬─────────┬─────────────────────┤
│ Name       │ Size    │ Time                │
├────────────┼─────────┼─────────────────────┤
│ report.bin │ 293 KiB │ 2026-11-16 00:04:41 │
╰────────────┴─────────┴─────────────────────╯

$ nats object get FILES report.bin -O ~/lab/nats/copy.bin --force --no-progress
Wrote: 293 KiB to /home/learner/lab/nats/copy.bin in 1ms

$ cmp ~/lab/nats/report.bin ~/lab/nats/copy.bin && echo identical
identical
```

- **`put BUCKET FILE --name report.bin`**: `--name` chooses the object's name. Without it, natscli 0.5.1 names the object after the path exactly as the command gave it, here `/home/learner/lab/nats/report.bin`, because the shell expands `~` before the CLI sees it. **`Size: 293 KiB`**: the 300,000 bytes. **`Chunks: 3`**: three messages of up to 128 KiB each, plus one metadata message with the name, size and **`Digest`** (SHA-256), which `get` checks.
- **`ls`**: the bucket's objects by name; `report.bin` is the name the put chose.
- **`get BUCKET NAME -O FILE`**: fetch the object by its name and write it to `FILE`. Without `-O`, `get` writes to the object's name in the current directory. **`Wrote: 293 KiB to ... in ...`**: the size, the file and how long it took.
- **`--force`**: replace `copy.bin` without asking if it is already there; without it, `get` asks "Replace existing target file" first. **`--no-progress`**: no progress bar.
- **`identical`**: `cmp` found no difference, so the copy matches the original byte for byte. `get` also checks the digest as it reads the chunks.
- **`/dev/urandom`**: random bytes, so the file does not compress.

Kafka has no object store. Its records are limited to `message.max.bytes`, 1 MiB by default (raisable, and costly to raise because brokers and consumers buffer whole batches). The Kafka pattern for big payloads is the **claim check**: put the file in object storage (S3 or similar) and send a record that points to it.

## The same table on Kafka

A compacted topic is Kafka's table ([[compaction-and-tables]]). The same prices, keyed, with a tombstone for the delete:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic prices --partitions 1 --config cleanup.policy=compact
Created topic prices.

$ printf 'acme:101\nacme:102\nglobex:55\nacme:103\n' | kcat -b localhost:9092 -P -t prices -K:

$ printf 'globex:\n' | kcat -b localhost:9092 -P -t prices -K: -Z

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic prices --from-beginning --formatter-property print.key=true --formatter-property key.separator== --timeout-ms 8000 2>/dev/null
acme=101
acme=102
globex=55
acme=103
globex=null
```

- **`print.key=true`** with **`key.separator==`**: the console consumer prints each key, then `=`, then the value. A tombstone has no value, and the console consumer prints it as `null`.
- **`-Z`**: kcat sends an empty value as **null**, a tombstone: the Kafka delete marker, removed after `delete.retention.ms` (24 hours) once compacted.
- **All five records are there.** Compaction runs later, on closed segments, when the dirty ratio passes `min.cleanable.dirty.ratio` (0.5). Until then a reader sees every version, and even after it, a reader sees the latest per key *plus* whatever the cleaner has not reached.

What the KV store answers and the compacted topic does not:

| Question | NATS KV | Compacted Kafka topic |
| --- | --- | --- |
| What is the value of `acme` now? | `kv get`: one direct read | read the whole partition and keep the last per key, or ask a Kafka Streams state store ([[streams-state-and-windows]]) |
| What were its last five values? | `kv history`, guaranteed by `--history 5` | whatever compaction has not removed yet; no guarantee |
| Write only if nobody changed it? | `kv update` with a revision | not possible on the topic; single-writer design or a transaction |
| Write only if it does not exist? | `kv create` | not possible |
| Tell me when `acme` changes | `kv watch PRICES acme` | consume the partition and filter on the key |
| Delete it | `kv del` (marker) or `kv purge` (marker and history) | a tombstone |
| How big can it get? | a stream's limits; values up to the max payload | partitions spread over brokers; terabytes are normal |

The last row is the reverse view. A KV bucket is one stream, so one leader and a size that fits one server's disk. A compacted Kafka topic with a hundred partitions spreads a table over a cluster, and Kafka Streams turns it into a `KTable` with local RocksDB state per partition. JetStream's KV is a configuration and coordination store (feature flags, leader locks, service discovery, session state); Kafka's compacted topics are the changelog of large tables that stream processors join against.

## Clean up

```console runnable
$ nats kv rm PRICES --force

$ nats object rm FILES --force

$ nats kv ls
No Key-Value buckets found

$ nats stream ls --all
No Streams defined

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic prices
```

- **`kv rm BUCKET`** with no key deletes the whole bucket, which is its stream. **`object rm BUCKET`** likewise.
- **`nats stream ls --all`**: without `--all`, `stream ls` hides the `KV_` and `OBJ_` streams of buckets; with it, `No Streams defined` shows that both went.

## How others do it

The module ran four jobs on NATS and Kafka: routing by name, a work queue with acknowledgements, a replayable log with deduplicated writes, and a table. How the other systems in this course do them:

| System | Addressing | Work queue with per-message acks | Replay | Dedup on publish | Table / KV |
| --- | --- | --- | --- | --- | --- |
| NATS JetStream | subjects with `*` and `>`; streams capture them | pull consumer, ack, nak, term, ack wait, max deliver | any consumer from any sequence or time | `Nats-Msg-Id` in a window | KV buckets, with history and compare-and-set |
| Kafka | topics; keys pick partitions | share groups (4.2), or a consumer group per partition | offsets and timestamps | idempotent producer, per session | compacted topics, Kafka Streams tables |
| RabbitMQ ([[rabbitmq-compared]]) | exchanges and bindings, topic patterns with `*` and `#` | queues, the classic model | streams (3.9+), by offset or time | stream publisher ids and publishing ids | none |
| Redpanda ([[redpanda-compared]]) | Kafka's | Kafka's API | Kafka's | Kafka's | Kafka's compaction |
| Pulsar ([[pulsar-and-the-rest]]) | topics, namespaces, regex subscriptions | Shared and Key_Shared subscriptions with per-message acks | cursors, reset by id or time | broker deduplication by producer name and sequence | compaction and TableView |
| Redis Streams | stream keys | consumer groups with XACK and XCLAIM | by entry id | IDMP (8.x) | Redis itself |
| SQS / SNS | queue and topic ARNs, SNS filter policies | the queue: visibility timeout, DLQ after maxReceiveCount | none | FIFO queues: a MessageDeduplicationId in a 5-minute window | none |
| Google Pub/Sub | topics and subscriptions with filters | pull subscriptions with ack deadlines | seek to a time or snapshot, with topic retention | none on publish; exactly-once delivery stops redeliveries to a subscription | none |
| Azure Service Bus / Event Hubs | queues, topics with SQL filters / event hubs | Service Bus queues with peek-lock / Event Hubs: none | Service Bus: none / Event Hubs: offsets | Service Bus: duplicate detection by MessageId, 10-minute window by default (20 s to 7 days) | none |

Two patterns stand out. JetStream's `Nats-Msg-Id` window is the same idea as SQS FIFO's `MessageDeduplicationId` ("within a 5-minute deduplication window") and Service Bus's duplicate detection: an application-chosen id remembered for a while. And NATS is the only one here with a key-value store in the box; everywhere else the table is either a compacted log (Kafka, Redpanda, Pulsar) or a separate database.

## When you would pick NATS JetStream over Kafka, and the reverse

Pick **NATS JetStream** when:

- **The system is mostly service-to-service messaging**, with some of it durable. Core NATS request-reply, queue groups and subject routing need no topics, no partitions and no client-side plumbing, and JetStream adds persistence where it is needed without a second product.
- **Addressing is fine-grained.** Millions of subjects (`orders.<region>.<customer>`) cost nothing, consumers filter on the server, and wildcards replace topic sprawl.
- **Work queues need per-message acknowledgement** with redelivery, delivery limits and many workers on one stream, without counting partitions.
- **It must run small or far from a data centre.** One static binary, small memory, leaf nodes for edge sites that sync back; Kafka's JVM brokers and controller quorum are heavier.
- **You need a KV store or object store** for coordination next to the messages, with compare-and-set and watches.

Pick **Kafka** when:

- **Throughput per topic must scale out.** A JetStream stream is one Raft group with one leader; a Kafka topic spreads partitions over the cluster. For one firehose of events at hundreds of MB/s, partitions are the tool.
- **The log is the system of record**, kept for weeks or forever (with tiered storage), replayed by many independent teams, read by stream processors.
- **The ecosystem matters**: Kafka Connect with hundreds of connectors and Debezium for change data capture ([[change-data-capture]]), Kafka Streams and Flink, schema registries, every managed cloud offering the Kafka protocol. NATS has connectors and bridges, but far fewer.
- **You need exactly-once processing across topics**: transactions that commit outputs and input offsets together.
- **Durability under correlated failure is the first requirement**, and you want the most scrutinised replication design: Kafka's, tested for over a decade. Read Jepsen's 2025 analysis of NATS 2.12.1 (lost writes under coordinated power failures, caused at least in part by the default fsync policy) before deciding on data you cannot lose, and read the vendor posts on either side (Synadia's for NATS, Confluent's for Kafka) as vendor posts.

Many teams run both: NATS between services and at the edge, Kafka as the durable event backbone, and a bridge between them ([[kafka-connect]] named the NATS-Kafka bridge).

```mistakes
- **Treating a KV bucket as a big database.** It is one stream; size and write throughput are one leader's.
- **Expecting kv watch to exit on its own.** It runs until stopped; bound it with timeout in scripts.
- **Using del when the history should go.** del leaves the history and a marker; purge rolls up the key's subject.
- **Leaving out --name on nats object put.** The object is then named after the path as given, /home/... included, and a get by the file's base name answers "object not found".
- **Reading a compacted Kafka topic as "latest value only".** Until the cleaner runs, every version is there; consumers must keep the last per key.
- **Putting large files in Kafka records.** message.max.bytes is about 1 MiB by default; use a claim check, or an object store.
- **Choosing on a vendor benchmark.** Benchmarks from Synadia, Confluent or Redpanda measure what their authors chose; run your workload.
```

## Practice

```quiz
id: kv-what
question: What is a JetStream KV bucket underneath?
options:
  - A separate embedded database
  - text: A stream named KV_<bucket>, with one subject per key and a per-subject limit equal to the history
    correct: true
  - A compacted Kafka topic
  - A core NATS subject with no storage
explain: The bucket PRICES is the stream KV_PRICES on $KV.PRICES.>.
```

```quiz
id: kv-revision
question: What is a KV value's revision?
options:
  - A counter per key, starting at 1
  - text: The stream sequence of the message that holds it, shared across all keys of the bucket
    correct: true
  - A timestamp
  - The value's hash
explain: That is why acme went 1, 2, 4 when globex was written at 3.
```

```quiz
id: kv-update
question: "`nats kv update PRICES acme 50 4` fails with wrong last sequence: 6. What happened?"
options:
  - The bucket is full
  - text: Someone wrote acme after revision 4; the compare-and-set saw revision 6 and refused the write
    correct: true
  - Revision 4 was purged
  - The value is too large
explain: Re-read the key, decide again with revision 6.
```

```quiz
id: kv-purge
question: What is the difference between `nats kv del` and `nats kv purge` on a key?
options:
  - None
  - text: del adds a delete marker and keeps the history; purge adds a marker with Nats-Rollup sub, which removes the earlier history
    correct: true
  - del removes the bucket; purge removes the key
  - purge works only on object stores
explain: Both make the key read as not found.
```

```quiz
id: kv-kafka
question: Which question can a compacted Kafka topic not answer by itself?
options:
  - What were all the values of a key ever written, as long as compaction has not run?
  - text: Write this value only if the key is still at the version I read
    correct: true
  - Rebuild the table from the beginning
  - Delete a key
explain: Kafka has no conditional append; tombstones delete, a full read rebuilds the table.
```

```quiz
id: kv-pick
question: Which situation points to Kafka rather than NATS JetStream?
options:
  - Request-reply between many small services
  - Work queues with per-message redelivery and many workers on one stream
  - text: One event stream of hundreds of MB/s that many teams replay for months, with CDC in and stream processing on it
    correct: true
  - A small edge site that syncs to the cloud
explain: Partitions scale one topic across brokers, and the Connect and Streams ecosystem is Kafka's.
```

```task
id: kv-table-both
title: The same table on both systems
goal: |
  Create a KV bucket `PROFILES` that keeps 3 values per key. Put `user.1` three times, with the values `alice`, `alice2` and `alice3`, and put `user.2` once, with the value `bob`. Then delete `user.2`.

  On Kafka, create a one-partition topic `profiles` with `cleanup.policy=compact`, and produce `user.1:alice`, `user.1:alice2`, `user.1:alice3`, `user.2:bob` and a tombstone for `user.2`.
setup: |
  @include shared/nats.sh
  drop_kv PROFILES
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic profiles >/dev/null 2>&1 || true
hints:
  - "`nats kv add PROFILES --history 3`, then `nats kv put PROFILES user.1 alice` and so on."
  - "`nats kv del PROFILES user.2 --force`"
  - "`printf 'user.1:alice\\nuser.1:alice2\\nuser.1:alice3\\nuser.2:bob\\n' | kcat -b localhost:9092 -P -t profiles -K:`, then `printf 'user.2:\\n' | kcat -b localhost:9092 -P -t profiles -K: -Z`."
checks:
  - name: PROFILES keeps three values per key
    run: nats stream info KV_PROFILES --json 2>/dev/null | python3 -c 'import json,sys; c=json.load(sys.stdin)["config"]; print(c["max_msgs_per_subject"], c["subjects"])'
    expect: "3 ['$KV.PROFILES.>']"
  - name: user.1 is alice3
    run: nats kv get PROFILES user.1 --raw 2>/dev/null; echo
    expect: alice3
  - name: user.1 has three revisions
    run: nats kv history PROFILES user.1 2>/dev/null | grep -cw PUT
    expect: "3"
  - name: user.2 is deleted
    run: nats kv get PROFILES user.2 2>&1 | grep -c 'key not found'
    expect: "1"
  - name: profiles is a compacted topic
    run: kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type topics --entity-name profiles 2>/dev/null | grep -o 'cleanup.policy=compact ' | head -n 1
    expect: cleanup.policy=compact
  - name: profiles holds five records with the tombstone last
    run: kcat -b localhost:9092 -C -t profiles -e -q -f '%k=%S\n' 2>/dev/null | tail -n 1; kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic profiles 2>/dev/null
    expect: |-
      user.2=-1
      profiles:0:5
    within: 30
solution: |
  nats kv add PROFILES --history 3
  nats kv put PROFILES user.1 alice
  nats kv put PROFILES user.1 alice2
  nats kv put PROFILES user.1 alice3
  nats kv put PROFILES user.2 bob
  nats kv del PROFILES user.2 --force
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic profiles --partitions 1 --config cleanup.policy=compact
  printf 'user.1:alice\nuser.1:alice2\nuser.1:alice3\nuser.2:bob\n' | kcat -b localhost:9092 -P -t profiles -K:
  printf 'user.2:\n' | kcat -b localhost:9092 -P -t profiles -K: -Z
```
