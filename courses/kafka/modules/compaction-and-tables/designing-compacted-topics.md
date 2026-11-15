---
id: designing-compacted-topics
title: Designing compacted topics
summary: "A compacted topic is only as good as its keys: one key per thing, the same bytes every time, a full state in every value. Combine compaction with retention when keys have a lifetime, see the cleaner drop aborted transactions and keep their markers, list what compaction does not promise, and then see how RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis and the cloud services keep the latest value per key, or do not."
minutes: 45
objectives:
  - Choose a key for a compacted topic, and keep its serialized bytes stable
  - Write full states, not deltas, to a compacted topic, and say why
  - Use `compact,delete` for keys with a lifetime, and see the cleaner apply its retention
  - Explain what the cleaner does with committed, aborted and open transactions, and with an idempotent producer's batches
  - State what compaction does not guarantee
  - Compare last-value-per-key storage in RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis, Kinesis and Event Hubs
sources:
  - title: "Design: log compaction"
    url: https://kafka.apache.org/44/design/design/#log-compaction
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Cleaner.java (batch retention, aborted transactions)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/Cleaner.java
  - title: "CleanedTransactionMetadata.java (when markers may go)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/CleanedTransactionMetadata.java
  - title: "Redpanda: compaction settings (vendor docs)"
    url: https://docs.redpanda.com/current/manage/cluster-maintenance/compaction-settings/
  - title: "Pulsar: topic compaction"
    url: https://pulsar.apache.org/docs/next/concepts-topic-compaction/
  - title: "Pulsar: topic compaction cookbook"
    url: https://pulsar.apache.org/docs/next/cookbooks-compaction/
  - title: "NATS: key-value store under the hood"
    url: https://docs.nats.io/learn/key-value/under-the-hood
  - title: "RabbitMQ: streams"
    url: https://www.rabbitmq.com/docs/streams
  - title: "RabbitMQ last value cache exchange"
    url: https://github.com/rabbitmq/rabbitmq-lvc-exchange
  - title: "Redis: XTRIM"
    url: https://redis.io/docs/latest/commands/xtrim/
  - title: "Kinesis Data Streams: changing the data retention period"
    url: https://docs.aws.amazon.com/streams/latest/dev/kinesis-extended-retention.html
  - title: "Azure Event Hubs: log compaction"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/log-compaction
---

## Choosing the key

Compaction keeps one record per key, so the key decides what the topic is a table of. It should be the **identity of the thing whose state the value describes**: a user id for profiles, an account number for balances, a SKU and warehouse for stock levels. Two rules follow.

**One thing, one key.** A topic keyed by order id holds the latest state of each order. Keyed by customer id, the same records would keep only each customer's latest order and lose the rest. Keyed by event id, every key is unique, nothing is ever removed, and the topic grows like a `delete` topic with infinite retention. When state has parts that change independently, a composite key (`order-17/line-3`) keeps each part.

**The same bytes every time.** The cleaner compares **serialized key bytes**: its offset map stores a hash of the bytes, nothing more (the second lesson). Two keys that mean the same to the application but differ by a byte are two keys to Kafka, and both survive. The ways this happens:

- **JSON keys** whose field order or whitespace varies between producers: `{"id":1,"region":"eu"}` and `{"region":"eu","id":1}`.
- **Schema-registry keys.** The Confluent wire format, which [[serialization-and-schemas]] covers, starts every key with a magic byte and a 4-byte schema id. Evolve the key schema and every key gets new bytes, so old and new records for one entity no longer compact together.
- **Case or padding**: `ACCT-7` and `acct-7`, `7` and `007`.

A plain string or integer key, normalized before it is serialized, avoids all three. And the key must also always land in the same partition: changing the partition count moves keys, and [[topics-partitions-and-offsets]] showed a compacted topic then holds an old and a new value of a moved key in two partitions until the old one is overwritten or deleted.

## Full states, not deltas

The cleaner keeps the last record and drops the others, so each value must stand alone. A topic of `balance += 10` records compacted down to the last one would leave the balance as "+10". Write the whole new state, `balance = 140`, or keep the deltas in a `delete` topic and the computed state in a compacted one. That is also why a compacted topic is a table and not an event log: it answers "what is the value now", not "what happened" ([[topic-design]] takes up event types per topic).

## Compaction with retention

`compact,delete` is for keys that have a natural lifetime: sessions, carts, windows. Compaction keeps the latest state of each live key; retention removes keys nobody has written to for `retention.ms`, which compaction alone never would.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic carts --partitions 1 --config cleanup.policy=compact,delete --config retention.ms=20000 --config segment.ms=100 --config min.cleanable.dirty.ratio=0.01 --config file.delete.delay.ms=1000
Created topic carts.

$ printf 'c1:2 items\nc2:1 item\nc1:3 items\n' | kcat -b localhost:9092 -P -t carts -K:

$ timeout 120 sh -c 'until kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic carts --time earliest | grep -qx carts:0:3; do sleep 2; done'

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic carts --time earliest; kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic carts --time latest
carts:0:3
carts:0:3
```

The wait polls the earliest offset until it reaches 3, and gives up after two minutes. Twenty seconds after the last write, all three records are gone: the whole log expired, and as in [[the-log-on-disk]] the broker rolled an empty active segment at 3 and deleted the old one. Two differences from a `delete` topic:

- **Retention on a compacted topic is run by the cleaner thread**, after each attempt to clean, every `log.cleaner.backoff.ms`, not by the retention task every `log.retention.check.interval.ms` ([LogCleaner.java](https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/LogCleaner.java), `cleanFilthiestLog`). That is why this happened within 15 seconds or so of the limit, on a node still checking retention every five minutes.
- **Retention is still by whole segment** and by the segment's newest record, so a live key's latest value goes too if it sits in an old segment. Compaction tends to move the survivors of old keys into the first segments, so with `compact,delete` a key must be rewritten within `retention.ms` to be sure of surviving. Kafka Streams sets the retention of a windowed changelog to the window's retention plus 24 hours for that reason.

`retention.ms` and `retention.bytes` are ignored when the policy is `compact` alone.

## Transactions in a compacted topic

Transactional producers write to compacted topics all the time: Kafka Streams with `exactly_once_v2` writes its changelogs in transactions ([[transactions-and-exactly-once]]). The cleaner handles the three cases differently:

- **Open transactions** stop it: it cleans only up to the last stable offset (the second lesson), so a hanging transaction blocks compaction of its partition until it is aborted, which [[transactions-and-exactly-once]] showed `kafka-transactions.sh` doing.
- **Committed records** are compacted like any other.
- **Aborted records are removed** whatever their keys. The offset map does not even read them: "If the batch is aborted, do not bother populating the offset map" ([Cleaner.java](https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/Cleaner.java)). So an aborted write of a newer value never overrides the committed older one.

Write a committed transaction, an aborted one that would have overwritten `acct1`, and a plain record to roll the segment. kcat can commit a transaction but not abort one, so the abort comes from a small Java producer like the one in [[transactions-and-exactly-once]], changed to send keys, since a compacted topic refuses a record without one. Build it first; every lesson starts with an empty `~/lab`:

```sh runnable
mkdir -p ~/lab/txn
cat > ~/lab/txn/KeyedTxnProducer.java <<'EOF'
@include shared/KeyedTxnProducer.java
EOF
javac -cp '/opt/kafka/libs/*' -d ~/lab/txn/out ~/lab/txn/KeyedTxnProducer.java
```

Its arguments are `ID TOPIC ACTION SECONDS KEY:VALUE...`: it sends the records in one transaction, waits `SECONDS`, then commits or aborts.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic balances --partitions 1 --config cleanup.policy=compact --config segment.ms=100 --config min.cleanable.dirty.ratio=0.01 --config file.delete.delay.ms=1000
Created topic balances.

$ printf 'acct1:100\nacct2:50\n' | kcat -b localhost:9092 -P -t balances -K: -X transactional.id=bank 2>/dev/null

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/txn/out" KeyedTxnProducer bank balances abort 0 acct1:999 acct3:7
initTransactions done for bank
sent acct1:999
sent acct3:7
flushed
aborted

$ echo 'acct4:1' | kcat -b localhost:9092 -P -t balances -K:

$ kcat -b localhost:9092 -C -t balances -o beginning -e -q -X isolation.level=read_uncommitted -f '%o %k=%s\n' 2>/dev/null
0 acct1=100
1 acct2=50
3 acct1=999
4 acct3=7
6 acct4=1
```

The producer's five lines are its own `println`s, as in [[transactions-and-exactly-once]]: `initTransactions done for bank` once it has registered the ID, which kcat used a moment before, so it gets kcat's producer ID with a higher epoch; `sent` as each record is queued in the client, not yet written; `flushed` once both are in the log, inside the open transaction; and `aborted` once `abortTransaction()` has returned.

`read_uncommitted` shows everything that is not a marker: the committed batch at 0 and 1, the aborted one at 3 and 4, and `acct4` at 6. Offsets 2 and 5 are the COMMIT and ABORT markers. Wait until the cleaner has run, when three records are left; the wait gives up after two minutes:

```console runnable
$ timeout 120 sh -c 'until [ "$(kcat -b localhost:9092 -C -t balances -o beginning -e -q -X isolation.level=read_uncommitted 2>/dev/null | wc -l)" -eq 3 ]; do sleep 2; done'

$ kcat -b localhost:9092 -C -t balances -o beginning -e -q -X isolation.level=read_uncommitted -f '%o %k=%s\n' 2>/dev/null
0 acct1=100
1 acct2=50
6 acct4=1

$ kafka-dump-log.sh --files /var/lib/kafka/data/balances-0/00000000000000000000.log | grep baseOffset | cut -d' ' -f1-6,15-20
baseOffset: 0 lastOffset: 1 count: 2 partitionLeaderEpoch: 0 isTransactional: true isControl: false
baseOffset: 2 lastOffset: 2 count: 1 partitionLeaderEpoch: 0 isTransactional: true isControl: true
baseOffset: 5 lastOffset: 5 count: 1 partitionLeaderEpoch: 0 isTransactional: true isControl: true
```
The aborted `acct1=999` and `acct3=7` are gone, even for a reader that asks for uncommitted data, and `acct1` is back to its committed 100. The dump reads the file the cleaner wrote, `00000000000000000000.log`, which holds everything before the active segment; `acct4` at 6 is in the active segment, a file of its own. What the cleaned file keeps:

- **The committed batch** (0 to 1) and its **COMMIT marker** (2, `isControl: true`). A commit marker may go once no record of its transaction is left; these records are the latest for their keys, so it stays.
- **Nothing at 3 and 4.** The aborted batch is gone, header and all. The cleaner keeps an empty header, `count: 0`, only for the batch that holds the last sequence number of a producer that is still active, so the broker can still recognise that producer's retries ([[delivery-guarantees]]). This batch is not that one: the Java client uses KIP-890's protocol, which bumps the producer epoch at the end of every transaction ([[transactions-and-exactly-once]]), so the ABORT marker carries `bank`'s next epoch, and on a new epoch the broker forgets the producer's earlier sequence numbers. An idempotent producer's last batch is kept as such a header, and so is an aborted batch from a client on the older protocol, whose marker keeps the batch's epoch, so dumps of compacted topics written by Java clients often show `count: 0` batches. The cleaner also always keeps the last batch before the high watermark, empty or not, so the log end is not lost.
- **The ABORT marker** (5). "Retain the marker until all batches from the transaction have been removed" ([CleanedTransactionMetadata.java](https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/CleanedTransactionMetadata.java)); once they are, the marker gets a `deleteHorizonMs`, like a tombstone, and goes at a pass after `delete.retention.ms`. A `read_committed` reader that is still behind it needs the marker to know the records before it were aborted, which is the same reason tombstones wait. This marker is also `bank`'s last entry, and the cleaner keeps at least the header of a producer's last marker while the producer is active: "We retain this marker since it has the last producer epoch, which is needed to ensure fencing" ([Cleaner.java](https://raw.githubusercontent.com/apache/kafka/4.4/storage/src/main/java/org/apache/kafka/storage/internals/log/Cleaner.java)).

## What compaction does not guarantee

- **No deduplication for readers.** The head holds every change, so consumers see several values per key until the cleaner runs, and a consumer that keeps up sees them all. "Redpanda's compaction (just like Kafka's) does not guarantee perfect de-duplication of a topic", in a vendor's words ([Redpanda](https://docs.redpanda.com/current/manage/cluster-maintenance/compaction-settings/)).
- **No timing.** A record becomes cleanable after its segment rolls and the dirty ratio or the maximum lag allows, and is cleaned when a cleaner thread gets to it; `max.compaction.lag.ms` "is not a hard guarantee".
- **Only the latest value, at least.** The guarantee is "at least the last known value"; older ones may linger.
- **Per partition.** Two partitions can hold the same key after a repartition, and nothing compacts across them.
- **No lookup.** Kafka cannot fetch a key's value; a reader rebuilds the table or asks a store built from it.
- **No erase on demand.** A tombstone removes data eventually, as the third lesson showed, and only in this topic.

## Running compacted topics

- **Segments**: size `segment.ms` or `max.compaction.lag.ms` so records leave the active segment within the delay you accept. A few hours suits most; the lab's 100 ms would roll a segment per write on a real topic.
- **Dirty ratio**: the default 0.5 means the topic may be twice its compacted size; lower it for topics that are read in full often, such as tables loaded at start-up.
- **The cleaner**: one thread and 128 MiB of offset map per broker serve the whole broker. Many large compacted partitions need more threads and a bigger `log.cleaner.dedupe.buffer.size`; watch `max-dirty-percent` and `max-compaction-delay-secs`.
- **Disk**: a pass needs room for one extra segment group, and compressed batches are decompressed and compressed again, which costs CPU.

## How others do it

Keeping the latest value per key is the job of a table or a key-value store. Only some streaming systems do it inside the log, and the rest leave it to a store beside the log.

| System | Latest value per key in the log? | How |
| --- | --- | --- |
| Kafka | yes | `cleanup.policy=compact`, tombstones, `delete.retention.ms` |
| Redpanda | yes | the same topic configs, its own cluster-wide scheduling |
| Pulsar | yes, beside the log | a compacted ledger built from the topic; readers opt in |
| NATS JetStream | yes | a stream that keeps N messages per subject; the KV store is one |
| RabbitMQ | no, in streams | streams keep by size and age only; a plugin exchange caches the last message per routing key |
| Redis | the store is the table | keys and hash fields hold the latest value; streams trim by length or ID only |
| Kinesis Data Streams | no | records expire after the retention period, 24 hours to 365 days |
| Azure Event Hubs | yes, not on Basic | log compaction keyed by the partition key, tombstones with null payloads |

**Redpanda** supports `compact`, `compact,delete` and `delete`, with Kafka's topic-level names: `delete.retention.ms` (or the cluster's `tombstone_retention_ms`; `-1` keeps tombstones for ever) and `min.cleanable.dirty.ratio` as an override of the cluster's `min_cleanable_dirty_ratio`. Scheduling is its own: a cluster property runs compaction every 10 seconds by default, and memory for key maps is set per shard. Its docs, a vendor source, note that with Tiered Storage v1 it does not remove tombstones of compacted topics; v2, from 26.2, does ([Redpanda](https://docs.redpanda.com/current/manage/cluster-maintenance/compaction-settings/)). The Kafka tools and kcat commands of this module work against it unchanged; [[redpanda-compared]] runs them.

**Pulsar** does not rewrite the topic. Compaction "will iterate over the entire topic from beginning to end", noting the latest occurrence of each key, then "the broker will create a new BookKeeper ledger and make a second iteration through each message on the topic", writing only the latest message per key into it. The topic's metadata then records that ledger and the last compacted message, the compaction horizon ([Pulsar](https://pulsar.apache.org/docs/next/concepts-topic-compaction/)). The full backlog stays for subscribers that want it; a consumer or reader that sets `readCompacted(true)` reads the compacted ledger up to that point, then the topic. It runs when the backlog passes a threshold, set per namespace with `pulsar-admin namespaces set-compaction-threshold --threshold 100M`, or by hand with `pulsar-admin topics compact`, and "Messages that don't have keys are simply ignored by compaction" ([cookbook](https://pulsar.apache.org/docs/next/cookbooks-compaction/)). A message with an empty payload "will be skipped and considered deleted", Pulsar's tombstone, and compaction "applies only to persistent topics" ([Pulsar](https://pulsar.apache.org/docs/next/concepts-topic-compaction/)).

**NATS JetStream** keeps a number of messages per subject in a stream, and its key-value store is exactly that: "A bucket is a JetStream stream named `KV_<bucket>` whose subjects are `$KV.<bucket>.>`", a key is a subject, and the stream's **Maximum Per Subject** "*is* the history depth" ([NATS](https://docs.nats.io/learn/key-value/under-the-hood)). The clients default it to 1 and cap it at 64 ([nats.go](https://github.com/nats-io/nats.go/blob/main/jetstream/kv.go), `KeyValueMaxHistory`). `nats kv del` writes a marker with a `KV-Operation: DEL` header and keeps the history; `nats kv purge` writes a `PURGE` marker with a `Nats-Rollup: sub` header that drops every earlier message for the key. A write replaces the old value at once, so there is no head and tail and no cleaner delay. [[nats-jetstream-compared]] runs it.

**RabbitMQ** streams have "two parameters that control the retention of a stream", `max-length-bytes` and `max-age`, evaluated per segment, and no compaction ([streams](https://www.rabbitmq.com/docs/streams)). The closest thing is the **last value cache exchange** plugin, type `x-lvc`: a direct exchange that remembers the last message per routing key and hands it to each newly bound queue. Its latest release targets RabbitMQ 3.13, and it "requires Mnesia and does not work with Khepri", the metadata store RabbitMQ 4 moves to ([rabbitmq-lvc-exchange](https://github.com/rabbitmq/rabbitmq-lvc-exchange)). The lab's RabbitMQ 4.0.5 does not ship it.

**Redis** needs no compaction because its data model is already the table: `SET user:7 ...` or `HSET user:7 email ...` overwrites in place, and `DEL` deletes at once. Redis Streams, the log, are trimmed by length or by ID with `XTRIM MAXLEN` and `XTRIM MINID`, never per key ([XTRIM](https://redis.io/docs/latest/commands/xtrim/)); the Redis course's streams modules cover them. A common pairing is a Kafka topic as the log and Redis as the table built from it.

**Kinesis Data Streams** keeps records "from 24 hours by default, up to 8760 hours (365 days)" and then makes them inaccessible, whatever their keys ([Kinesis](https://docs.aws.amazon.com/streams/latest/dev/kinesis-extended-retention.html)). A table from a Kinesis stream lives in DynamoDB or another store.

**Azure Event Hubs** has log compaction on its own and over its Kafka endpoint: "Log compaction feature isn't supported in the **basic** tier", so Standard, Premium and Dedicated have it. The compaction key is the partition key, a null payload is a tombstone, consumers see tombstones for a *Tombstone Retention Time (hours)*, and the service runs the compaction job itself: "user can't control it", and it "is triggered non-deterministically". A compacted event hub may hold 1 GB per partition on Standard and 250 GB on Premium and Dedicated ([Event Hubs](https://learn.microsoft.com/en-us/azure/event-hubs/log-compaction)).

When you would pick each:

- **Kafka or Redpanda** when the table and its full change history should live in the same log, readable by many consumers, and rebuildable by any of them.
- **Pulsar** when some subscribers need the whole backlog and others only the latest values, from the same topic.
- **NATS JetStream KV** when you want a small replicated key-value store with watch and history, and immediate overwrite, more than a changelog.
- **Redis** when the table is what you query, by key, at low latency; fed from a log if the history matters.
- **RabbitMQ's LVC exchange** only for handing a new subscriber the latest message per routing key on a 3.13 cluster; otherwise keep state elsewhere.
- **Event Hubs** for compacted topics on Azure, accepting service-controlled timing and the per-partition size cap.
- **Kinesis** when only recent events matter; pair it with a store for state.

```mistakes
- **Keying by event id.** Every key is unique; nothing is ever compacted.
- **Letting key bytes drift.** JSON field order, schema ids and case make one entity several keys.
- **Writing deltas to a compacted topic.** Only the last survives; write full states.
- **Using `compact,delete` and expecting idle keys to stay.** Retention removes them with their segments.
- **Reading a `count: 0` batch in a dump as corruption.** The cleaner keeps an empty header for an active producer's last sequence.
- **Assuming another product's compaction behaves like Kafka's.** Pulsar keeps the backlog and needs `readCompacted`; Event Hubs decides when to compact; RabbitMQ streams do not compact.
```

## Practice

```quiz
id: dc-key
question: A team keys its compacted `orders-state` topic by the JSON `{"orderId":..,"region":..}`, built by two services with different JSON libraries. What can go wrong?
options:
  - Nothing; JSON is JSON
  - text: The same order serialized with fields in another order is a different key, so both values survive
    correct: true
  - The broker rejects JSON keys
  - The records go to random partitions but compact correctly
explain: The cleaner compares a hash of the key bytes.
```

```quiz
id: dc-delta
question: Why must values in a compacted topic be full states rather than changes?
options:
  - Compaction compresses deltas badly
  - text: Only the latest record per key survives, so a delta would lose everything before it
    correct: true
  - Deltas are rejected by the broker
  - Consumers cannot read deltas
explain: Write `balance = 140`, not `balance += 10`.
```

```quiz
id: dc-aborted
question: "A compacted partition holds a committed `k=1` and, later, an aborted `k=2`. After the cleaner has run, what does a `read_uncommitted` consumer see for `k`?"
options:
  - "`k=2`, the latest"
  - Both
  - text: "`k=1`; the cleaner removed the aborted record without letting it override"
    correct: true
  - Nothing
explain: Aborted batches are not put into the offset map and are dropped from the log.
```

```quiz
id: dc-open
question: A producer crashed mid-transaction on a compacted partition, leaving it open. What does this do to compaction?
options:
  - Nothing
  - text: The cleaner cleans only up to the last stable offset, so the partition stops being compacted past the open transaction
    correct: true
  - The cleaner aborts the transaction
  - The cleaner removes the open transaction's records
explain: Records of an open transaction may still be committed or aborted.
```

```quiz
id: dc-empty
question: "A dump of a compacted topic written by a Java producer shows `baseOffset: 40 lastOffset: 55 count: 0`. Why?"
options:
  - The segment is corrupt
  - text: The cleaner removed the records but kept the header, which holds the last sequence of a still-active producer
    correct: true
  - A consumer deleted the records
  - The batch is a transaction marker
explain: The broker needs the producer's last sequence to recognise its retries.
```

```quiz
id: dc-others
question: Which of these keep only the latest value per key without a background cleaner pass, because a write replaces the previous one?
options:
  - text: A NATS JetStream KV bucket with history 1
    correct: true
  - text: A Redis key set with `SET`
    correct: true
  - A Kafka compacted topic
  - A Pulsar topic with compaction
explain: Kafka and Pulsar compact in the background; NATS drops older messages per subject on write, and Redis overwrites in place.
```

```task
id: dc-lifetime
title: Carts that expire
goal: |
  The compacted topic `cart-state` keeps the latest state of every cart for ever. Without recreating it, make it also delete data older than one hour: `cleanup.policy` = `compact,delete` and `retention.ms` = 3600000.
setup: |
  t=cart-state
  opts="--partitions 1 --config cleanup.policy=compact"
  @include shared/fresh-topic.sh
hints:
  - "A list value goes in square brackets in `--add-config`: `cleanup.policy=[compact,delete]`."
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name cart-state --alter --add-config cleanup.policy=[compact,delete],retention.ms=3600000`"
checks:
  - name: cart-state is compacted and deleted by time
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name cart-state --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:[a-z.]*=[a-z0-9,]*[a-z0-9]' | sort
    expect: |
      DYNAMIC_TOPIC_CONFIG:cleanup.policy=compact,delete
      DYNAMIC_TOPIC_CONFIG:retention.ms=3600000
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name cart-state --alter --add-config cleanup.policy=[compact,delete],retention.ms=3600000
```

```task
id: dc-aborted-task
title: Clean out an aborted transfer
goal: |
  The compacted topic `ledger-state` holds, as `balances` did in the lesson, a committed transaction from kcat (`a1:100`, `a2:50` at offsets 0 and 1, its COMMIT marker at 2) and an aborted one from `KeyedTxnProducer` with the same `transactional.id` (`a1:0`, `a3:5` at 3 and 4, its ABORT marker at 5), all in its active segment, with the default `segment.ms` and `min.cleanable.dirty.ratio`. Without recreating it, set `segment.ms` = 100 and `min.cleanable.dirty.ratio` = 0.01, then write `a9:1` (no transaction), which lands at offset 6 and rolls the segment, and let the cleaner remove the aborted records, so that even a `read_uncommitted` reader no longer sees them.
setup: |
  t=ledger-state
  opts="--partitions 1 --config cleanup.policy=compact"
  @include shared/fresh-topic.sh
  printf 'a1:100\na2:50\n' | kcat -b localhost:9092 -P -t ledger-state -K: -X transactional.id=ledger-setup >/dev/null 2>&1
  mkdir -p ~/lab/txn
  cat > ~/lab/txn/KeyedTxnProducer.java <<'EOF'
  @include shared/KeyedTxnProducer.java
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/txn/out ~/lab/txn/KeyedTxnProducer.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/txn/out" KeyedTxnProducer ledger-setup ledger-state abort 0 a1:0 a3:5 >/dev/null 2>&1
  w=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ledger-state 2>/dev/null | cut -d: -f3)" = 6 ] || [ $w -ge 30 ]; do w=$((w+1)); sleep 1; done
hints:
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name ledger-state --alter --add-config segment.ms=100,min.cleanable.dirty.ratio=0.01`"
  - "`echo a9:1 | kcat -b localhost:9092 -P -t ledger-state -K:`"
  - "Read what is left with `kcat -b localhost:9092 -C -t ledger-state -o beginning -e -q -X isolation.level=read_uncommitted -f '%o %k=%s\\n'`."
  - "Once the cleaner has run, `kafka-dump-log.sh --files /var/lib/kafka/data/ledger-state-0/00000000000000000000.log | grep baseOffset` shows the committed batch at 0, the markers at 2 and 5, and nothing at 3 and 4."
checks:
  - name: only the committed records and a9 remain, even read uncommitted
    run: kcat -b localhost:9092 -C -t ledger-state -o beginning -e -q -X isolation.level=read_uncommitted -f '%o %k=%s\n' 2>/dev/null
    expect: |
      0 a1=100
      1 a2=50
      6 a9=1
    within: 120
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name ledger-state --alter --add-config segment.ms=100,min.cleanable.dirty.ratio=0.01
  echo a9:1 | kcat -b localhost:9092 -P -t ledger-state -K:
```
