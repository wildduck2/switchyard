---
id: retention-in-depth
title: Retention in depth
summary: "A topic's retention comes from one of five places: the topic itself, the broker, every broker at once, the broker's file, or Kafka's built-in default. Set a cluster-wide default with kafka-configs.sh --entity-default, override it on one topic, read which one wins from the synonyms, keep a topic for ever with -1, and see how retention and compaction share a topic and what the local.retention.* settings will mean once tiered storage is on."
minutes: 35
objectives:
  - Name the broker setting behind each retention topic config, and the order `log.retention.ms`, `log.retention.minutes`, `log.retention.hours`
  - Set `log.retention.ms` for the whole cluster with `kafka-configs.sh --entity-type brokers --entity-default`
  - Read the synonyms chain, from `DYNAMIC_TOPIC_CONFIG` to `DEFAULT_CONFIG`, and say which value applies
  - Keep a topic for ever with `retention.ms=-1` and `retention.bytes=-1`, and size the disk for it
  - Explain how `cleanup.policy=compact,delete` applies retention, and what `local.retention.ms` and `local.retention.bytes` mean
sources:
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Broker configs (update modes and dynamic defaults)"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Basic Kafka operations: modifying topics"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Tiered storage configs"
    url: https://kafka.apache.org/44/configuration/tiered-storage-configs/
  - title: "UnifiedLog.java (deleteOldSegments, localRetentionMs)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/storage/src/main/java/org/apache/kafka/storage/internals/log/UnifiedLog.java
  - title: "ConfigHelper.scala (how describe builds a topic config's synonyms)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/core/src/main/scala/kafka/server/ConfigHelper.scala
---

## Where a retention value comes from

[[the-log-on-disk]] showed how the broker applies `retention.ms` and `retention.bytes`: whole segments, oldest first, at each check. This lesson is about where those two numbers come from and who should set them.

Every topic config has a **server default property**, the broker setting it falls back to. The topic configs page puts it this way: "A given server default config value only applies to a topic if it does not have an explicit topic config override" ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)). The names differ, usually by a `log.` in front:

| Topic config | Broker default | Built-in default | Meaning |
| --- | --- | --- | --- |
| `retention.ms` | `log.retention.ms`, else `log.retention.minutes`, else `log.retention.hours` | 168 hours (7 days) | age limit; `-1` for none |
| `retention.bytes` | `log.retention.bytes` | `-1` | size limit per partition; `-1` for none |
| `local.retention.ms` | `log.local.retention.ms` | `-2` | the part kept on the broker's disk with tiered storage; `-2` means "use `retention.ms`" |
| `local.retention.bytes` | `log.local.retention.bytes` | `-2` | the same for size; `-2` means "use `retention.bytes`" |
| `file.delete.delay.ms` | `log.segment.delete.delay.ms` | 60000 | wait before removing a deleted segment's files |
| `cleanup.policy` | `log.cleanup.policy` | `delete` | `delete`, `compact`, both, or an empty list |

The three broker settings for time are read in order. `log.retention.ms` is "If not set, the value in log.retention.minutes is used"; `log.retention.minutes` is "secondary to log.retention.ms"; `log.retention.hours` is "tertiary", with the default 168 ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)). The two others have no default of their own, so the hours setting is the one that gives seven days on a fresh broker. A topic has only `retention.ms`.

A value can come from five places, highest priority first. `kafka-configs.sh` names each one in its `synonyms`:

| Synonym source | Set by | Applies to |
| --- | --- | --- |
| `DYNAMIC_TOPIC_CONFIG` | `kafka-configs.sh --entity-type topics --entity-name T` or `kafka-topics.sh --config` | one topic |
| `DYNAMIC_BROKER_CONFIG` | `kafka-configs.sh --entity-type brokers --entity-name N` | topics on broker N |
| `DYNAMIC_DEFAULT_BROKER_CONFIG` | `kafka-configs.sh --entity-type brokers --entity-default` | topics on every broker |
| `STATIC_BROKER_CONFIG` | the broker's `server.properties` | topics on that broker, after a restart |
| `DEFAULT_CONFIG` | Kafka's code | everything else |

The dynamic ones are stored in the cluster's metadata log, so every broker sees them and they survive restarts. The broker configs page lists `log.retention.ms`, `log.retention.bytes` and `log.local.retention.ms` with the update mode **cluster-wide**: "May be updated dynamically as a cluster-wide default", and also per broker, for testing. The first two are also in its list of default topic configs that "may be updated without broker restart". `log.retention.check.interval.ms`, which [[the-log-on-disk]] changed in the file, is read-only.

## A cluster-wide default

Make a topic with no retention of its own and ask for everything it has, `--all`:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic page-views
Created topic page-views.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name page-views --describe --all | grep -E '^ *retention\.(ms|bytes)='
  retention.bytes=-1 sensitive=false synonyms={DEFAULT_CONFIG:log.retention.bytes=-1}
  retention.ms=604800000 sensitive=false synonyms={}
```

- **`--all`** lists every config of the topic with its effective value, not only the ones set on it. Without it, this topic would show none.
- **`grep -E '^ *retention\.(ms|bytes)='`** keeps the two lines that start with these names. The anchor matters: `local.retention.ms` and `delete.retention.ms` contain `retention.ms` too.
- **`retention.bytes=-1`** comes from **`DEFAULT_CONFIG:log.retention.bytes=-1`**, the broker's built-in default.
- **`retention.ms=604800000`** is seven days in milliseconds, and its **`synonyms={}`** is empty: the tool names no source for it. The seven days are Kafka's built-in `log.retention.hours=168`, converted; the lab's `server.properties` sets none of the three. In the 4.4 source (`ConfigHelper`), the broker synonyms of `retention.ms` are the chain `log.retention.ms`, `log.retention.minutes`, `log.retention.hours`, and the list is cut down to start at `log.retention.ms`. With no value for `log.retention.ms` anywhere, nothing is left, so the hours default is never listed alone.

Now give the whole cluster three days, once, for every topic that does not say otherwise:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config log.retention.ms=259200000
Completed updating default config for brokers in the cluster.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --describe
Default configs for brokers in the cluster are:
  log.retention.ms=259200000 sensitive=false synonyms={DYNAMIC_DEFAULT_BROKER_CONFIG:log.retention.ms=259200000}
  min.insync.replicas=1 sensitive=false synonyms={DYNAMIC_DEFAULT_BROKER_CONFIG:min.insync.replicas=1}

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name page-views --describe --all | grep -E '^ *retention\.ms='
  retention.ms=259200000 sensitive=false synonyms={DYNAMIC_DEFAULT_BROKER_CONFIG:log.retention.ms=259200000, DEFAULT_CONFIG:log.retention.hours=168}
```

- **`--entity-type brokers --entity-default`** is the default for every broker, the `DYNAMIC_DEFAULT_BROKER_CONFIG` row. `--entity-name 1` instead would set it on broker 1 only.
- **`259200000`** is 3 × 24 × 60 × 60 × 1000. Broker settings use the broker's names, `log.retention.ms`, not `retention.ms`.
- **`min.insync.replicas=1`** in the cluster defaults was there before this change. This 4.4 node runs with eligible leader replicas, and with them the controller keeps a cluster-level `min.insync.replicas` ([[replication-and-isr]]). It has nothing to do with retention.
- The topic's effective `retention.ms` changed at once, with no restart and no change to the topic. Its synonyms now start with the dynamic default. Now that `log.retention.ms` has a value, the rest of its chain is listed after it: the built-in `DEFAULT_CONFIG:log.retention.hours=168`, unused.

A topic that must keep longer, say an audit log for 30 days, overrides it:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name page-views --alter --add-config retention.ms=2592000000
Completed updating config for topic page-views.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name page-views --describe
Dynamic configs for topic page-views are:
  retention.ms=2592000000 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:retention.ms=2592000000, DYNAMIC_DEFAULT_BROKER_CONFIG:log.retention.ms=259200000, DEFAULT_CONFIG:log.retention.hours=168}
```

Three sources now, the first wins: 30 days set on the topic, ahead of three days for the cluster and seven built in. Remove the override and the topic falls back to the cluster's three days; remove the default and the cluster falls back to seven:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name page-views --alter --delete-config retention.ms
Completed updating config for topic page-views.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --delete-config log.retention.ms
Completed updating default config for brokers in the cluster.
```

Who should set what: the platform team sets the cluster defaults, so a topic created by anyone gets a sane retention; each team overrides on its own topics, where the reason lives. A topic created by an application with no `--config` gets whatever the default is on that day, which is a reason to keep the default boring.

## Changing retention on a live topic

A new value applies at the next retention check, to the segments already on disk, by the same rules as before.

- **Lowering it deletes data.** A topic that goes from 30 days to one day loses 29 days of closed segments within one `log.retention.check.interval.ms`, five minutes by default. There is no undo: check `kafka-configs.sh --describe` before and after, and check that no consumer group is still reading old data ([[consumer-groups]] shows how to read lag).
- **Raising it only stops future deletes.** Segments already deleted are gone; raising `retention.ms` from one day to 30 keeps the next 30 days, not the last 30.
- **Size limits are per partition.** A topic with 12 partitions and `retention.bytes=10737418240` (10 GiB) holds up to 120 GiB, plus a segment per partition, on every replica. With replication factor 3, the cluster holds 360 GiB for it.

## Keeping data for ever

`-1` switches a limit off. With both off, a topic keeps every record:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic ledger-archive --config retention.ms=-1 --config retention.bytes=-1
Created topic ledger-archive.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name ledger-archive --describe
Dynamic configs for topic ledger-archive are:
  retention.bytes=-1 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:retention.bytes=-1, DEFAULT_CONFIG:log.retention.bytes=-1}
  retention.ms=-1 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:retention.ms=-1}
```

Both values come first from the topic, `DYNAMIC_TOPIC_CONFIG`. After it, `retention.bytes` lists its built-in default, while `retention.ms` lists nothing more: the cluster default was removed above, so `log.retention.ms` has no value, and describe leaves out the rest of the chain, as on `page-views` at the start.

`retention.bytes=-1` is the default already; setting it on the topic as well protects it from a cluster default someone adds later. The topic configs page describes `retention.ms` as "an SLA on how soon consumers must read their data"; `-1` makes the topic the record itself, which is how event-sourced systems and some audit trails use Kafka. The price is disk on every replica, for ever, and slower recovery when a broker has to copy a partition back. Tiered storage, later in this module, exists for exactly this case.

`retention.ms` must be `-1` or more: its valid values are `[-1,...]`. `-2` is valid only for the `local.*` settings below.

## Retention and compaction together

`cleanup.policy` is a list: `delete`, `compact`, or both. With both, the topic configs page says, "old segments will be discarded per the retention time and size configuration, while retained segments will be compacted" ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)). [[compaction-and-tables]] showed that the log cleaner thread applies the retention of such topics, after compacting them. The usual use is a table whose keys stop mattering after a while: the latest value per session, kept for 30 days.

| `cleanup.policy` | Retention by `retention.ms` and `retention.bytes` | Compaction | `kafka-delete-records.sh` |
| --- | --- | --- | --- |
| `delete` (default) | yes | no | allowed |
| `compact` | no | yes | refused |
| `compact,delete` | yes | yes | allowed |
| empty list | no: "infinite retention" | no | allowed |

The last column is the next lesson's; the "refused" is from the 4.4 broker source (`Partition.deleteRecordsOnLeader`), which rejects deleting records from a topic that compacts without also deleting. An empty list is the 4.4 topic configs page's "no cleanup policies will be applied and log segments will be retained indefinitely"; in the 4.4 source (`UnifiedLog.deleteOldSegments`) such a topic still drops segments below its log start offset, and, with tiered storage, applies local retention to its local segments.

## A preview: local retention

Two more retention settings appear in the table above, and in every `--describe --all`:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name page-views --describe --all | grep -E '^ *local\.retention'
  local.retention.bytes=-2 sensitive=false synonyms={DEFAULT_CONFIG:log.local.retention.bytes=-2}
  local.retention.ms=-2 sensitive=false synonyms={DEFAULT_CONFIG:log.local.retention.ms=-2}
```

With tiered storage, a topic has two retentions: **`retention.ms` and `retention.bytes` for all of its data**, wherever it is, and **`local.retention.ms` and `local.retention.bytes` for the part kept on the broker's own disk**. `-2`, the default, means "the same as the total": "Default value is -2, it represents retention.ms value is to be used. The effective value should always be less than or equal to retention.ms value." A topic with seven days in all and one day locally keeps the last day on the broker and the six days before it only in object storage.

Without tiered storage they do nothing. The 4.4 source picks the limit with `localRetentionMs(config, remoteLogEnabledAndRemoteCopyEnabled)`, which returns `local.retention.ms` only when the topic is tiered and `retention.ms` otherwise; and the check that local is at most total runs only for tiered topics. So the broker accepts `local.retention.ms=1000` on an ordinary topic and keeps its records for `retention.ms`. The rest of this module is about the topics for which they matter.

```mistakes
- **Setting `retention.ms` on a broker.** Broker settings carry the `log.` prefix: `log.retention.ms`.
- **Expecting a cluster default to beat a topic override.** The topic's own value always wins; check the first synonym.
- **Setting `log.retention.hours` dynamically.** Set `log.retention.ms`, which is cluster-wide; the hours and minutes settings are the static fallbacks.
- **Lowering retention on a busy topic without checking lag.** The next check deletes what lagging consumers have not read.
- **Grepping `retention.ms` without an anchor.** `local.retention.ms` and `delete.retention.ms` match too.
- **Expecting `local.retention.ms` to shrink a topic without tiered storage.** It applies only to tiered topics.
```

## Practice

```quiz
id: rd-order
question: "A broker's file sets `log.retention.hours=72` and `log.retention.minutes=600`, and `log.retention.ms` is unset. How long do topics without an override keep data?"
options:
  - 72 hours
  - text: 600 minutes
    correct: true
  - The shorter of the two
  - 7 days
explain: "`log.retention.ms` comes first, then `log.retention.minutes`, then `log.retention.hours`."
```

```quiz
id: rd-synonyms
question: "`--describe` prints `synonyms={DYNAMIC_TOPIC_CONFIG:retention.ms=86400000, DYNAMIC_DEFAULT_BROKER_CONFIG:log.retention.ms=259200000, DEFAULT_CONFIG:log.retention.hours=168}`. What is the topic's retention?"
options:
  - text: One day
    correct: true
  - Three days
  - Seven days
  - The longest of the three
explain: Synonyms are listed highest priority first; the topic's own value wins.
```

```quiz
id: rd-default
question: How do you give every topic without an override a retention of three days, without restarting any broker?
options:
  - "`kafka-configs.sh --entity-type topics --entity-default --alter --add-config retention.ms=259200000`"
  - text: "`kafka-configs.sh --entity-type brokers --entity-default --alter --add-config log.retention.ms=259200000`"
    correct: true
  - Add `log.retention.hours=72` to every broker's file
  - "`kafka-topics.sh --alter --config retention.ms=259200000`"
explain: "`log.retention.ms` is cluster-wide: dynamic, and stored in the metadata log for every broker."
```

```quiz
id: rd-size
question: "A topic has 6 partitions, replication factor 3 and `retention.bytes=1073741824` (1 GiB). About how much disk does it take across the cluster when full?"
options:
  - 1 GiB
  - 6 GiB
  - text: 18 GiB, plus up to a segment per partition replica
    correct: true
  - 3 GiB
explain: The limit is per partition and every replica keeps its own copy.
```

```quiz
id: rd-local
question: "An ordinary topic, without tiered storage, has `retention.ms=604800000` and `local.retention.ms=3600000`. When are its segments deleted?"
options:
  - After one hour
  - text: After seven days, as if `local.retention.ms` were not set
    correct: true
  - Never
  - The broker refuses the config
explain: Local retention applies only to topics with `remote.storage.enable=true`.
```

```quiz
id: rd-compact-delete
question: "What does `cleanup.policy=compact,delete` do?"
options:
  - Compacts the topic, then deletes it
  - Lets each producer choose per record
  - text: Deletes segments by retention time and size, and compacts the segments that remain
    correct: true
  - Is invalid; choose one policy
explain: Both policies apply; the cleaner thread does the deleting for such topics.
```

```task
id: rd-defaults
title: Three days for most, a month for audit
goal: |
  Give every topic in the cluster that has no override a retention of three days (`log.retention.ms` = 259200000), without touching `clicks`. Then make `audit` keep 30 days (`retention.ms` = 2592000000) on the topic itself. Both topics exist.
setup: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --delete-config log.retention.ms >/dev/null 2>&1 || true
  t=clicks
  opts="--partitions 1"
  @include shared/fresh-topic.sh
  t=audit
  opts="--partitions 1"
  @include shared/fresh-topic.sh
hints:
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config log.retention.ms=259200000`"
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name audit --alter --add-config retention.ms=2592000000`"
checks:
  - name: the cluster default is three days
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --describe 2>/dev/null | grep -o 'DYNAMIC_DEFAULT_BROKER_CONFIG:log\.retention\.ms=[0-9-]*'
    expect: "DYNAMIC_DEFAULT_BROKER_CONFIG:log.retention.ms=259200000"
  - name: clicks has no override and gets three days from the cluster default
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name clicks --describe --all 2>/dev/null | grep -E '^ *retention\.ms=' | grep -o 'synonyms={[A-Z_]*:[a-z.]*=[0-9-]*'
    expect: "synonyms={DYNAMIC_DEFAULT_BROKER_CONFIG:log.retention.ms=259200000"
  - name: audit keeps 30 days, set on the topic
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name audit --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:retention\.ms=[0-9-]*'
    expect: "DYNAMIC_TOPIC_CONFIG:retention.ms=2592000000"
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config log.retention.ms=259200000
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name audit --alter --add-config retention.ms=2592000000
```

```task
id: rd-forever
title: A topic that keeps everything
goal: |
  Make the existing topic `events-of-record` keep its records for ever: no time limit and no size limit, both set on the topic itself so that no cluster default can change them.
setup: |
  t=events-of-record
  opts="--partitions 1 --config retention.ms=86400000"
  @include shared/fresh-topic.sh
hints:
  - "`-1` switches a limit off."
  - "`kafka-configs.sh ... --entity-name events-of-record --alter --add-config retention.ms=-1,retention.bytes=-1`"
checks:
  - name: no time limit, set on the topic
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name events-of-record --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:retention\.ms=[0-9-]*'
    expect: "DYNAMIC_TOPIC_CONFIG:retention.ms=-1"
  - name: no size limit, set on the topic
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name events-of-record --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:retention\.bytes=[0-9-]*'
    expect: "DYNAMIC_TOPIC_CONFIG:retention.bytes=-1"
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name events-of-record --alter --add-config retention.ms=-1,retention.bytes=-1
```
