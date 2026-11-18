---
id: jetstream-streams
title: JetStream streams
summary: "A JetStream stream captures a set of subjects to storage, numbers every message with one sequence, and removes messages by limits, by interest or as a work queue. Create streams with nats stream add, publish with acknowledgements, read their state, subjects and single messages, look at the files on disk, and push each limit until it acts, old messages dropped or new ones refused. Then set a stream against a Kafka topic: retention settings, one sequence against per-partition offsets, and partitions made from subjects."
minutes: 40
objectives:
  - Create a stream with nats stream add and every flag it takes non-interactively, and read each line nats stream info prints
  - Publish with JetStream acknowledgements, and tell a stored message from a core NATS publish nobody captured
  - Read a stream with nats stream state, subjects and get, and replay it with nats sub --all
  - Apply max-msgs, max-bytes, max-age and max-msgs-per-subject with discard old and discard new, and see the error a full discard-new stream returns
  - Name the three retention policies, the two storage types and what replicas mean on one server
  - Set a stream's single sequence against Kafka's per-partition offsets, its limits against retention.ms and retention.bytes, and split a stream by subject with the partition() transform
sources:
  - title: "NATS docs: JetStream"
    url: https://docs.nats.io/nats-concepts/jetstream
  - title: "NATS docs: streams"
    url: https://docs.nats.io/nats-concepts/jetstream/streams
  - title: "NATS docs: JetStream model deep dive"
    url: https://docs.nats.io/using-nats/jetstream/model_deep_dive
  - title: "NATS docs: subject mapping and partitioning"
    url: https://docs.nats.io/nats-concepts/subject_mapping
  - title: "natscli v0.5.1 source: stream command"
    url: https://github.com/nats-io/natscli/blob/v0.5.1/cli/stream_command.go
  - title: "Kafka topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Kafka implementation: the log"
    url: https://kafka.apache.org/44/implementation/log/
resources:
  - title: "NATS by Example: limits-based stream"
    url: https://natsbyexample.com/examples/jetstream/limits-stream/go
    kind: guide
    note: The same limits in Go, with the stream state printed after each step (a Synadia-maintained site).
  - title: "NATS JetStream architecture and design records"
    url: https://github.com/nats-io/nats-architecture-and-design
    kind: reference
    note: The ADRs behind streams, direct get, atomic batches and schedules; ADR-1 describes the JetStream JSON API the CLI calls.
---

## A stream is a recorder on subjects

The last lesson's core NATS forgot every message. A JetStream **stream** is a recorder you point at subjects: "Streams consume normal NATS subjects, any message published on those subjects will be captured in the defined storage system." Publishers do not change: they publish to `orders.eu.created` as before. If a stream listens on `orders.>`, the server also writes the message to that stream's storage and gives it the next **stream sequence** number.

Two things follow that have no Kafka counterpart:

- **The stream is decoupled from the subject.** Core subscribers on `orders.>` still get messages live, whether a stream exists or not. A stream can capture several unrelated subjects (`ORDERS.*` and `SHIPPING.state`, in the docs' example), and two streams may not overlap.
- **A publish can ask for a receipt.** A JetStream publish is a request: the server answers with a **PubAck** naming the stream and the sequence once the message is stored. A plain publish is stored too, but the publisher never learns whether it was.

Kafka's topic is both the address and the storage: you produce *to* the topic, and the broker answers with an offset (with `acks=1` or `all`, [[delivery-guarantees]]).

## Creating a stream

`nats stream add` asks a question for every setting it is not given. A typed lab command must not wait at a prompt, so every `stream add` in this module passes `--defaults`, which accepts the default for everything not on the command line, and names what matters explicitly:

```console runnable
$ nats stream add ORDERS --subjects 'orders.>' --storage file --retention limits --discard old --defaults
Stream ORDERS was created

Information for Stream ORDERS created 2026-11-16 00:02:13

                     Subjects: orders.>
                     Replicas: 1
                      Storage: File

Options:

                    Retention: Limits
              Acknowledgments: true
               Discard Policy: Old
             Duplicate Window: 2m0s
                   Direct Get: true
  Allows Atomic Batch Publish: false
    Allows Fast Batch Publish: false
              Allows Counters: false
            Allows Msg Delete: true
       Allows Per-Message TTL: false
                 Allows Purge: true
             Allows Schedules: false
               Allows Rollups: false

Limits:

             Maximum Messages: unlimited
          Maximum Per Subject: unlimited
                Maximum Bytes: unlimited
                  Maximum Age: unlimited
         Maximum Message Size: unlimited
            Maximum Consumers: unlimited

State:

                 Host Version: 2.15.3
           Required API Level: 0 hosted at level 5
                     Messages: 0
                        Bytes: 0 B
               First Sequence: 0
                Last Sequence: 0
             Active Consumers: 0
```

`stream add` confirms with `Stream ORDERS was created` and then prints the same report `nats stream info ORDERS` would. The flags, and the line each one becomes:

- **`ORDERS`**: the stream's name. By convention upper case; names cannot contain spaces, `.`, `*` or `>`.
- **`--subjects 'orders.>'`**: the subjects it captures (a comma-separated list, or the flag repeated). **`Subjects: orders.>`**.
- **`--storage file`**: **`Storage: File`**, messages in files under the server's store directory. `memory` keeps them in RAM: faster, gone when the server restarts. The storage type cannot be changed later.
- **`--retention limits`**: **`Retention: Limits`**, the default: messages leave only when a limit says so. The other two, `interest` and `work` (work queue), come below and in the next lesson. Retention cannot be changed after creation either.
- **`--discard old`**: **`Discard Policy: Old`**: when a limit is reached, drop the oldest. `new` refuses the new message instead.
- **`Replicas: 1`**: one copy. On a cluster, `--replicas 3` (or 5, the maximum) makes the stream a Raft group of that many servers; this lab has one server.
- **`Acknowledgments: true`**: the stream answers JetStream publishes with a PubAck (`--no-ack` turns it off, for streams that record requests whose reply subjects must not get a stored-receipt).
- **`Duplicate Window: 2m0s`**: how long the stream remembers `Nats-Msg-Id` headers to drop duplicates; the fourth lesson.
- **`Direct Get: true`**: any replica may answer single-message reads, not only the leader. The CLI turns it on by default.
- **The `Allows` rows**: optional features, all at their defaults: atomic and fast batch publishing (the fourth lesson), distributed counters, deleting or purging messages through the API, per-message TTLs (`Nats-TTL` header), scheduled messages, and rollups (`Nats-Rollup` header, the last lesson's KV store uses it).
- **`Limits`**: all `unlimited`, because `--defaults` sets `-1` for each. The section below sets them.
- **`State`**: empty. `First Sequence: 0` and `Last Sequence: 0` on a stream that has never stored anything. **`Host Version: 2.15.3`** is the server holding the stream, and **`Required API Level: 0 hosted at level 5`** says the stream's settings need no newer JetStream feature (level 0), on a server that supports level 5. A stream that used a newer feature would show a higher required level, and a server below it could not host the stream.

The CLI turned all that into one JSON request to the server's JetStream API, a request on the subject `$JS.API.STREAM.CREATE.ORDERS`. Every `nats stream` and `nats consumer` command is such a request; `--trace` on any of them prints the API calls.

## Publishing with a receipt

`nats pub --jetstream` (`-J`) sends a JetStream publish and prints the PubAck:

```console runnable
$ nats pub -J orders.eu.created "order 1"
00:02:13 Published 7 bytes to "orders.eu.created"
00:02:13 Stored in Stream: ORDERS Sequence: 1

$ nats pub -J orders.us.created "order 2"
00:02:13 Published 7 bytes to "orders.us.created"
00:02:13 Stored in Stream: ORDERS Sequence: 2

$ nats pub orders.eu.paid "order 1 paid"
00:02:13 Published 12 bytes to "orders.eu.paid"

$ nats pub -J orders.eu.shipped "order 1 shipped"
00:02:13 Published 15 bytes to "orders.eu.shipped"
00:02:13 Stored in Stream: ORDERS Sequence: 4

$ nats pub -J orders.eu.created "order 3"
00:02:13 Published 7 bytes to "orders.eu.created"
00:02:13 Stored in Stream: ORDERS Sequence: 5
```

- **`Stored in Stream: ORDERS Sequence: 1`**: the PubAck. The message is on disk (per the stream's storage) and its number is 1.
- **The plain `nats pub`** printed no receipt, but sequence 3 went to it: the next JetStream publish got 4. A stream records every matching message, acknowledged or not.

Now publish with `-J` to a subject no stream captures:

```console runnable
$ nats pub -J invoices.eu.created "invoice 7"
00:02:13 Published 9 bytes to "invoices.eu.created"
nats: error: nats: no responders available for request
```

The CLI logs `Published 9 bytes` as it sends, before any answer, so that line only says the request went out. A JetStream publish is a request, and with no stream on the subject nobody answers it: the server returned no responders at once, and the CLI turned it into the error. That is how a producer finds out it published into the void, which a plain `nats pub` never tells it.

## Reading a stream

```console runnable
$ nats stream state ORDERS
State for Stream ORDERS created 2026-11-16 00:02:13

State:

        Host Version: 2.15.3
  Required API Level: 0 hosted at level 5
            Messages: 5
               Bytes: 280 B
      First Sequence: 1 @ 2026-11-16 00:02:13
       Last Sequence: 5 @ 2026-11-16 00:02:13
    Active Consumers: 0
  Number of Subjects: 4
```

- **`Messages: 5`**, **`First Sequence: 1`**, **`Last Sequence: 5`**: the whole stream, numbered once. The time after `@` is when that message was stored.
- **`Bytes: 280 B`**: the stored size, more than the 48 bytes of bodies: each message is stored with its subject, headers, timestamp and a checksum.
- **`Number of Subjects: 4`**: distinct subjects in the stream: `orders.eu.created`, `orders.us.created`, `orders.eu.paid`, `orders.eu.shipped`.

The subjects it holds, one per line with `--names` (without it, a table with each subject's message count):

```console runnable
$ nats stream subjects ORDERS --names
orders.eu.paid
orders.eu.shipped
orders.us.created
orders.eu.created
```

The list keeps the default sort, by message count, fewest first: `orders.eu.created` holds two messages and comes last, and the three with one each come in no fixed order. `--sort name` sorts by name.

One message by sequence:

```console runnable
$ nats stream get ORDERS 3
Item: ORDERS#3 received 2026-11-16 00:02:13.79277888 +0000 UTC (200ms) on Subject orders.eu.paid

order 1 paid
```

`ORDERS#3` is the stream and the sequence, then the time the message was stored, its age in parentheses, and its subject; the body follows after a blank line. This is the plain `nats pub` from above, stored without a receipt.

And the whole stream, replayed. With a JetStream option such as `--all`, `nats sub` reads the stream through a temporary **ordered consumer** (the next lesson's subject) instead of subscribing live:

```console runnable
$ nats sub 'orders.>' --all --raw -T --wait 5s
00:02:14 Subscribing to subject orders.> from first received message 
order 1
order 2
order 1 paid
order 1 shipped
order 3
```

- **`Subscribing to subject orders.> from first received message`**: the CLI's log line on stderr. For a JetStream subscription `--raw` keeps this line and drops only the line it would print above each message, so the bodies come one per line.
- **`--all`**: start at the first message (`--new`, `--last`, `--since 1h`, `--start-sequence N` and `--last-per-subject` are the other starts).
- **`-T`** (`--terminate-at-end`): stop when nothing is left to deliver, which is why the output ends right after `order 3`. **`--wait 5s`** bounds it anyway.
- **Replay works twice.** Run it again and the same five come back: reading changed nothing, as with a Kafka topic and unlike the core subscription of the last lesson.

`nats stream view` pages through a stream interactively; it needs a terminal and asks before each page, so this module uses `get` and `sub` instead.

### On disk

The lab's server keeps JetStream under `/var/lib/nats/jetstream`, one directory per account (`$G` here), one per stream:

```console runnable
$ ls '/var/lib/nats/jetstream/$G/streams/ORDERS' '/var/lib/nats/jetstream/$G/streams/ORDERS/msgs'
'/var/lib/nats/jetstream/$G/streams/ORDERS':
meta.inf  meta.sum  msgs  obs

'/var/lib/nats/jetstream/$G/streams/ORDERS/msgs':
1.blk
```

The single quotes keep the shell from reading `$G` as a variable.

- **`meta.inf`**: the stream's configuration as JSON, **`meta.sum`** its checksum.
- **`msgs/1.blk`**: a **message block**, the stream's segment file: messages appended in sequence order. When a block reaches its size limit the server starts `2.blk`, and limits delete whole blocks or messages inside them.
- **`obs/`**: consumer state ("observables", the old name for consumers), empty until the next lesson.

It is the same shape as Kafka's partition directory from [[the-log-on-disk]]: an append-only file per segment, numbered. Two differences: there is no index file beside the block, where Kafka writes an `.index` and a `.timeindex` next to every segment, and the unit is one directory per *stream*, where Kafka has one per *partition*.

## Limits and discard

A stream takes four size limits: **`--max-msgs`**, **`--max-bytes`**, **`--max-age`** and **`--max-msgs-per-subject`**. The docs: "whichever limit is hit first will cause the automatic deletion of the respective message(s)". And **`--max-msg-size`** refuses any single message larger than it.

### Discard old: a moving window

```console runnable
$ nats stream add LATEST --subjects 'latest.>' --max-msgs 3 --discard old --defaults > /dev/null

$ nats pub -J latest.price "tick {{Count}}" --count 5 2>&1 | grep Stored
00:02:14 Stored in Stream: LATEST Sequence: 1
00:02:14 Stored in Stream: LATEST Sequence: 2
00:02:14 Stored in Stream: LATEST Sequence: 3
00:02:14 Stored in Stream: LATEST Sequence: 4
00:02:14 Stored in Stream: LATEST Sequence: 5

$ nats stream state LATEST
State for Stream LATEST created 2026-11-16 00:02:14

State:

        Host Version: 2.15.3
  Required API Level: 0 hosted at level 5
            Messages: 3
               Bytes: 144 B
      First Sequence: 3 @ 2026-11-16 00:02:14
       Last Sequence: 5 @ 2026-11-16 00:02:14
    Active Consumers: 0
  Number of Subjects: 1
```

- **`> /dev/null`**: `stream add` prints the whole info block; this one is not needed.
- **`--count 5`** with **`{{Count}}`**: five JetStream publishes, `tick 1` to `tick 5`. The CLI logs on stderr, hence `2>&1` before `grep`.
- **All five were accepted**, and the stream now holds sequences 3 to 5. Messages 1 and 2 were dropped to stay at three. This is Kafka's behaviour too: retention removes the oldest, and the log's start moves forward (`kafka-get-offsets.sh --time earliest`).

### Discard new: a full stream refuses

```console runnable
$ nats stream add CAPPED --subjects 'capped.>' --max-msgs 3 --discard new --defaults > /dev/null

$ nats pub -J capped.job "job {{Count}}" --count 5
00:02:14 Published 5 bytes to "capped.job"
00:02:14 Stored in Stream: CAPPED Sequence: 1
00:02:14 Published 5 bytes to "capped.job"
00:02:14 Stored in Stream: CAPPED Sequence: 2
00:02:14 Published 5 bytes to "capped.job"
00:02:14 Stored in Stream: CAPPED Sequence: 3
00:02:14 Published 5 bytes to "capped.job"
nats: error: maximum messages exceeded (10077)

$ nats stream info CAPPED --json | python3 -c 'import json,sys; s=json.load(sys.stdin)["state"]; print(s["messages"], s["first_seq"], s["last_seq"])'
3 1 3
```

- **`maximum messages exceeded (10077)`**: the PubAck was an error, and 10077 is JetStream's code for it. The CLI logged `Published 5 bytes` for the fourth message as it sent it, then got the refusal and stopped: the fifth was never sent. A producer that cares gets the refusal and can slow down, buffer or alert.
- **`--json`**: every `info` command can print the API's JSON instead of the table. Its fields are the API's names: `state.messages`, `state.first_seq`, `state.last_seq`, and in `config`, `retention`, `discard`, `max_msgs`, `max_age` (nanoseconds), and so on. This module's checks read them with `python3`.

Kafka has no discard-new. A topic never refuses a record because of retention; the broker refuses only when it cannot write at all (a full disk takes the log directory offline, [[troubleshooting]]) or throttles a client over its quota ([[configuration-and-tuning]]). A bounded buffer that pushes back on producers is a JetStream design option, not a Kafka one.

### Max age: time-based expiry

```console runnable
$ nats stream add SHORT --subjects 'short.>' --max-age 5s --defaults > /dev/null

$ nats pub -J short.event "soon gone" 2>/dev/null

$ i=0; until [ "$(nats stream info SHORT --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["state"]["messages"])')" = 0 ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done; echo "gone after about $i s"
gone after about 5 s
```

The loop reads the message count once a second and gives up after 30 tries, so a message that never expires cannot hang the lab. The message expired five seconds after it was stored, to within a second. With `--defaults` and a max age under two minutes, the CLI also sets the duplicate window to the max age, since remembering message ids longer than the messages live makes no sense; `> /dev/null` hid the report that would show `Duplicate Window: 5s`. Kafka's `retention.ms` works on whole segments instead: a record leaves only when its entire segment is older than the limit and the segment has rolled ([[the-log-on-disk]]), so Kafka's expiry is coarse where JetStream's is per message.

### Per subject: the last N for each

`--max-msgs-per-subject 1` keeps only the latest message on each subject: a table of current values, which is what the KV store in the last lesson is built on.

```console runnable
$ nats stream add PRICES --subjects 'price.>' --max-msgs-per-subject 1 --defaults > /dev/null

$ nats pub price.acme "101" 2>/dev/null; nats pub price.acme "102" 2>/dev/null; nats pub price.globex "55" 2>/dev/null; nats pub price.acme "103" 2>/dev/null

$ nats sub 'price.>' --all --raw -T --wait 5s 2>/dev/null
55
103
```

The stream holds two messages, the last per subject, in sequence order: `55` for `price.globex` at sequence 3, then `103` for `price.acme` at sequence 4. This is what Kafka's log compaction does ([[compaction-and-tables]]), with one difference: JetStream removes the old value at once, when the new one is stored, while Kafka's log cleaner runs later and only on closed segments.

## Retention policies

The limits apply in every policy. On top of them:

| Retention | A message is removed when | Typical use |
| --- | --- | --- |
| `limits` (default) | a limit removes it | an event log, like a Kafka topic |
| `interest` | every consumer that existed when it arrived (and whose filter matches) has acknowledged it | fan-out to known subscribers, deleting what all have handled |
| `work` (work queue) | the one consumer for its subject acknowledges it | a job queue, like a RabbitMQ queue |

With `interest`, "if messages are published to the stream, they will be immediately deleted so there is no interest" when no consumer exists yet:

```console runnable
$ nats stream add FANOUT --subjects 'fanout.>' --retention interest --defaults > /dev/null

$ nats pub -J fanout.news "nobody is listening"
00:02:19 Published 19 bytes to "fanout.news"
00:02:19 Stored in Stream: FANOUT Sequence: 1

$ nats stream info FANOUT --json | python3 -c 'import json,sys; s=json.load(sys.stdin)["state"]; print(s["messages"], s["last_seq"])'
0 1
```

Stored, acknowledged with sequence 1, and removed at once: nobody had an interest in it. The next lesson adds consumers to an interest stream and to a work queue.

## Storage and replicas

`--storage memory` keeps the stream in RAM. And replicas need a cluster:

```console runnable
$ nats stream add MEM --subjects 'mem.>' --storage memory --defaults | grep Storage
                      Storage: Memory

$ nats stream add TRIPLE --subjects 'triple.>' --replicas 3 --defaults
nats: error: could not create Stream: replicas > 1 not supported in non-clustered mode (10074)
```

- **`Storage: Memory`**: the grep kept only that row of the report.
- **`replicas > 1 not supported in non-clustered mode (10074)`**: one server cannot hold three copies, so it refuses to create the stream at all rather than create it with fewer replicas than asked.

On a NATS cluster with JetStream on, an R3 stream is a Raft group: the leader takes the write, a majority of the three must store it before the PubAck goes back, and a new leader is elected if the leader goes away. [[replication-and-isr]]'s comparison table set this beside Kafka's ISR: JetStream needs a majority (two of three) for every write, where Kafka with `acks=all` needs every in-sync replica and lets `min.insync.replicas` decide how few are enough.

## Kafka: retention and partitions

The same orders in a Kafka topic with three partitions and retention settings:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 3 --config retention.ms=600000 --config retention.bytes=1048576
Created topic orders.

$ kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type topics --entity-name orders
Dynamic configs for topic orders are:
  retention.bytes=1048576 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:retention.bytes=1048576, DEFAULT_CONFIG:log.retention.bytes=-1}
  retention.ms=600000 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:retention.ms=600000}

$ printf 'eu:order 1\nus:order 2\neu:order 1 paid\neu:order 1 shipped\neu:order 3\n' | kcat -b localhost:9092 -P -t orders -K:

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders
orders:0:5
orders:1:0
orders:2:0
```

- **`Dynamic configs`**: the two settings the topic overrides. `DEFAULT_CONFIG:log.retention.bytes=-1` is the broker default it replaces, no size limit. The `retention.ms` line lists only the topic's own value: the broker's built-in default is set in hours, `log.retention.hours=168`, and describe lists it as a synonym only when `log.retention.ms` is set too.
- **`orders:0:5`**, partitions 1 and 2 empty: all five records went to partition 0. kcat hashes keys with CRC32 (librdkafka's `consistent_random` partitioner, not the Java client's murmur2), and both `eu` and `us` hash to partition 0 of three. With only two distinct keys, two of three partitions staying empty is an ordinary outcome; a hash spreads load only over many keys.

| | JetStream stream | Kafka topic |
| --- | --- | --- |
| Numbering | one sequence for the whole stream | one offset sequence per partition |
| Order | total, for every message in the stream | per partition only |
| Count limit | `max_msgs`, and per subject `max_msgs_per_subject` | none |
| Size limit | `max_bytes`, for the stream | `retention.bytes`, **per partition** |
| Age limit | `max_age`, per message | `retention.ms`, per closed segment |
| When full | `discard old` drops the oldest, `discard new` refuses | always drops the oldest segments |
| Last value per key | `max_msgs_per_subject 1`, at once | `cleanup.policy=compact`, eventually |
| Parallel readers | many consumers on one stream; ordering is per consumer | at most one group member per partition |

The row that matters most is the first. A stream is totally ordered because it is one log on one leader. That is simple and it is a ceiling: a stream's writes go through one server (its Raft leader), however big the cluster. Kafka spreads one topic's partitions over many brokers and pays for it with ordering only per partition.

### Partitions made from subjects

When one stream is not enough, NATS partitions by **subject**. A subject mapping can rewrite a subject with a deterministic `partition(n, token...)` function, a hash of the chosen tokens into `0..n-1`. `nats server mapping` tests a mapping locally, without the server:

```console runnable
$ nats server mapping 'orders.*' 'orders.{{partition(3,1)}}.{{wildcard(1)}}' orders.cust-17
orders.2.cust-17

$ nats server mapping 'orders.*' 'orders.{{partition(3,1)}}.{{wildcard(1)}}' orders.cust-42
orders.0.cust-42

$ nats server mapping 'orders.*' 'orders.{{partition(3,1)}}.{{wildcard(1)}}' orders.cust-17
orders.2.cust-17
```

- **`'orders.*'`**: the source pattern. **`{{wildcard(1)}}`** copies the first wildcard's token, **`{{partition(3,1)}}`** hashes it into one of three buckets.
- **The same key always maps to the same bucket**: `cust-17` went to bucket 2 both times, `cust-42` to bucket 0. That is exactly Kafka's key partitioner: per-key order is kept within a bucket.

A stream can apply the same transform to what it stores (ORDERS goes first, because two streams may not capture overlapping subjects). Then each bucket is a subject range that consumers filter on (`orders.0.>`), or that separate streams capture, one per bucket, which can be led by different servers:

```console runnable
$ nats stream rm -f ORDERS

$ nats stream add SHARDED --subjects 'orders.>' --transform-source 'orders.*' --transform-destination 'orders.{{partition(3,1)}}.{{wildcard(1)}}' --defaults | grep -E 'Subjects|Transform'
                     Subjects: orders.>
            Subject Transform: orders.* to orders.{{partition(3,1)}}.{{wildcard(1)}}

$ for c in cust-17 cust-42 cust-17 cust-8; do nats pub -J orders.$c "order for $c" 2>/dev/null; done

$ nats stream subjects SHARDED --names
orders.0.cust-42
orders.1.cust-8
orders.2.cust-17
```

- **`Subject Transform: orders.* to ...`**: the stream rewrites each subject as it stores the message; the publishers still sent to `orders.cust-17` and so on.
- **The subjects**: the same buckets as the local test, and `cust-8` in bucket 1. `orders.2.cust-17` holds two messages, so the count sort puts it last.

Unlike Kafka partitions, the buckets are a naming convention: the count lives in the mapping, consumers choose which buckets they read by filter, and nothing assigns buckets to group members for you.

## Clean up

```console runnable
$ for s in ORDERS LATEST CAPPED SHORT PRICES FANOUT MEM SHARDED; do nats stream rm -f $s 2>/dev/null; done

$ nats stream ls
No Streams defined

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic orders
```

- **`nats stream rm -f`**: delete without asking. The messages and the stream's directory on disk go at once, with any consumers. `ORDERS` was already gone; `2>/dev/null` hid the error for it.

```mistakes
- **Running nats stream add without --defaults in a script.** It prompts for every setting it is not given, and a script waits for ever.
- **Publishing without -J and assuming the stream has it.** A plain publish to a captured subject is stored, but the publisher never learns whether, or whether any stream captured it at all.
- **Choosing a retention policy or storage type to fix later.** Neither can be changed on an existing stream; create a new one.
- **Reading Kafka's retention.bytes as a topic limit.** It is per partition; a 12-partition topic holds up to 12 times the value.
- **Expecting max-msgs-per-subject and Kafka compaction to act alike.** JetStream removes the old value when the new one is stored; Kafka's cleaner runs later, on closed segments.
- **Making one huge stream the unit of scale.** A stream's writes go through one leader; split by subject when one stream is not enough.
```

## Practice

```quiz
id: js-capture
question: A stream captures `orders.>`. A client runs a plain `nats pub orders.eu.created x` (no -J). What happens?
options:
  - The message is not stored, because only JetStream publishes are stored
  - text: The message is stored and gets the next sequence, but the publisher receives no acknowledgement
    correct: true
  - The publish fails with no responders
  - The message is stored only if a consumer exists
explain: Streams capture every message on their subjects. -J makes the publish a request answered by a PubAck.
```

```quiz
id: js-noresp
question: "`nats pub -J invoices.new x` prints `no responders available for request`. Why?"
options:
  - The server is down
  - text: No stream captures `invoices.new`, so nobody answers the JetStream publish request
    correct: true
  - The message is too large
  - The stream is full and uses discard new
explain: A JetStream publish is request-reply. A full discard-new stream answers with an error such as "maximum messages exceeded" instead.
```

```quiz
id: js-discard
question: A stream has max-msgs 3 and discard new. A producer publishes a fourth message with -J. What does it get?
options:
  - A PubAck, and message 1 is removed
  - text: An error; the message is refused and the stream keeps 1 to 3
    correct: true
  - A PubAck with sequence 4, and the stream grows to 4
  - Nothing until a consumer acknowledges a message
explain: Discard old would have dropped the oldest; discard new pushes back on the producer.
```

```quiz
id: js-order
question: How is a JetStream stream ordered, compared with a Kafka topic?
options:
  - text: One sequence for the whole stream, so every message is in a single order; Kafka orders only within each partition
    correct: true
  - Both are ordered only per key
  - The stream is ordered per subject only
  - Kafka orders the whole topic; JetStream only per subject
explain: That single order is why a stream's writes go through one leader, and why NATS splits load across streams or subject buckets.
```

```quiz
id: js-interest
question: An interest-retention stream has no consumers. A message is published with -J. What is in the stream afterwards?
options:
  - The message, until a consumer reads it
  - text: Nothing; it was stored, acknowledged and removed at once, because no consumer had an interest
    correct: true
  - The message, until max-age
  - The publish fails
explain: Interest streams keep a message only for the consumers that existed when it arrived.
```

```quiz
id: js-perkey
question: Which stream setting gives a table of the latest value per subject, like a compacted Kafka topic?
options:
  - "`--max-msgs 1`"
  - text: "`--max-msgs-per-subject 1`"
    correct: true
  - "`--retention interest`"
  - "`--discard new`"
explain: "max-msgs 1 would keep one message in the whole stream. The KV store is a stream with max-msgs-per-subject set to its history."
```

```quiz
id: js-partition
question: "What does the mapping `orders.* -> orders.{{partition(3,1)}}.{{wildcard(1)}}` do?"
options:
  - Creates three Kafka partitions
  - Sends each message to three subjects
  - text: Rewrites each subject to one of three buckets by a hash of its first wildcard token, the same bucket every time for the same token
    correct: true
  - Picks a random bucket per message
explain: The deterministic hash keeps per-key order within a bucket, as Kafka's key partitioner does; random(n) would pick at random.
```

```task
id: js-bounded-buffer
title: A bounded buffer that pushes back
goal: |
  Create a file-storage stream `EVENTS` on the subjects `events.>` with limits retention, at most 5 messages, and discard new. Then publish seven messages to `events.click` with JetStream acknowledgements, so that the stream accepts five and refuses two.

  On the Kafka side, create the topic `events` with one partition and `retention.bytes=1048576`.
setup: |
  @include shared/nats.sh
  drop_streams EVENTS
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic events >/dev/null 2>&1 || true
hints:
  - "`nats stream add EVENTS --subjects 'events.>' --storage file --retention limits --max-msgs 5 --discard new --defaults`"
  - "`nats pub -J events.click \"click {{Count}}\" --count 7` stops at the first refusal; publish the last two separately if you want to see both refused."
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic events --partitions 1 --config retention.bytes=1048576`"
checks:
  - name: EVENTS keeps at most 5 messages and discards new ones
    run: nats stream info EVENTS --json 2>/dev/null | python3 -c 'import json,sys; c=json.load(sys.stdin)["config"]; print(c["storage"], c["retention"], c["max_msgs"], c["discard"], c["subjects"])'
    expect: "file limits 5 new ['events.>']"
  - name: EVENTS holds sequences 1 to 5 and nothing else
    run: nats stream info EVENTS --json 2>/dev/null | python3 -c 'import json,sys; s=json.load(sys.stdin)["state"]; print(s["messages"], s["first_seq"], s["last_seq"])'
    expect: "5 1 5"
    within: 20
  - name: A sixth publish is refused
    run: nats pub -J events.click "probe" 2>&1 | grep -c 'Stored in Stream'
    expect: "0"
  - name: The Kafka topic events has retention.bytes 1048576
    run: kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type topics --entity-name events 2>/dev/null | grep -o 'retention.bytes=1048576 ' | head -n 1
    expect: retention.bytes=1048576
solution: |
  nats stream add EVENTS --subjects 'events.>' --storage file --retention limits --max-msgs 5 --discard new --defaults
  nats pub -J events.click "click {{Count}}" --count 7
  nats pub -J events.click "click 7"
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic events --partitions 1 --config retention.bytes=1048576
```
