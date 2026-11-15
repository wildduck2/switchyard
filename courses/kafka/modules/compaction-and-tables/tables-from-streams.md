---
id: tables-from-streams
title: Tables from streams
summary: "A compacted topic is a table written as its own changelog: read it from the beginning, apply each record as an upsert and each tombstone as a delete, and you have the table. Rebuild one with kcat and awk, then find the same idea at the heart of Kafka itself, in __consumer_offsets and __transaction_state, in the changelog topics behind Kafka Streams' state stores, and in Kafka Connect's internal topics and Debezium's tombstones."
minutes: 35
objectives:
  - Explain the duality of a table and its changelog, and why a compacted topic is a table
  - Rebuild a table from a compacted topic by reading it from the beginning, tombstones included
  - Find the tombstones the group coordinator writes to `__consumer_offsets` when a group is deleted
  - Name the compacted topics Kafka Streams and Kafka Connect create, and what policies they use
  - Say what bounds the time to rebuild state from a compacted topic
sources:
  - title: "Design: log compaction"
    url: https://kafka.apache.org/44/design/design/#log-compaction
  - title: "Kafka Streams: managing topics"
    url: https://kafka.apache.org/44/streams/developer-guide/manage-topics/
  - title: "Kafka Connect user guide"
    url: https://kafka.apache.org/44/kafka-connect/user-guide/
  - title: "TopicAdmin.java (Connect's check of its internal topics)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/connect/runtime/src/main/java/org/apache/kafka/connect/util/TopicAdmin.java
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "DumpLogSegments.java (the coordinator record decoders)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4/tools/src/main/java/org/apache/kafka/tools/DumpLogSegments.java
  - title: "Debezium connector for PostgreSQL"
    url: https://debezium.io/documentation/reference/stable/connectors/postgresql.html
resources:
  - title: "The Log: What every software engineer should know about real-time data's unifying abstraction"
    url: https://engineering.linkedin.com/distributed-systems/log-what-every-software-engineer-should-know-about-real-time-datas-unifying
    kind: article
    note: Jay Kreps on tables and logs as two views of the same data; the design docs link it from the compaction section.
---

## A table and its changelog

[[what-event-streaming-is]] put it in one line: replay the log and you get the table; record every change to the table and you get the log. A database does this internally: its write-ahead log is the stream of changes, its tables are what you get by applying them.

A compacted topic is that changelog with the history it no longer needs thrown away:

- **A record** with key `k` and value `v` is an upsert: row `k` is now `v`.
- **A tombstone** for `k` is a delete: row `k` is gone.
- **Reading from the beginning** and applying every record in order gives the current table. Compaction does not change that result, only how many records it takes to get there: the tail holds at most one record per key, the head every change since.

Order matters only per key, and per key is exactly what Kafka keeps in order: a key always goes to the same partition ([[topics-partitions-and-offsets]]), and compaction never reorders. So a table can be rebuilt from many partitions read in any interleaving.

The design docs list the uses this enables: reloading a cache or a search index after a restart, event sourcing, and "journaling for high-availability", where "a process that does local computation can be made fault-tolerant by logging out changes that it makes to its local state so another process can reload these changes and carry on if it should fail" ([design](https://kafka.apache.org/44/design/design/#log-compaction)).

## Rebuilding a table

A topic of product prices, three partitions, with updates and a delete:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic catalog --partitions 3 --config cleanup.policy=compact
Created topic catalog.

$ printf 'tea:4\ncoffee:5\nmilk:2\ntea:5\nsugar:1\ncoffee:6\n' | kcat -b localhost:9092 -P -t catalog -K:

$ printf 'milk:\n' | kcat -b localhost:9092 -P -t catalog -K: -Z

$ kcat -b localhost:9092 -C -t catalog -o beginning -e -q -f '%p %o %k=%s\n' -Z 2>/dev/null | sort
0 0 tea=4
0 1 tea=5
0 2 sugar=1
1 0 coffee=5
1 1 coffee=6
2 0 milk=2
2 1 milk=NULL
```

Each key stays in its partition, here `tea` and `sugar` in 0, `coffee` in 1 and `milk` in 2, and each partition is in order. Turn the changelog into a table with `awk`, the way any consumer would with a map:

```console runnable
$ kcat -b localhost:9092 -C -t catalog -o beginning -e -q -K: -Z 2>/dev/null | awk -F: '{ if ($2 == "NULL") delete t[$1]; else t[$1] = $2 } END { for (k in t) print k "=" t[k] }' | sort
coffee=6
sugar=1
tea=5
```

- **`-K: -Z`**: each record as `key:value`, a null value as `NULL`.
- **`awk -F:`** splits each line at the `:`. A value of `NULL` deletes the key from the array `t`; anything else sets it. At the end it prints what is left.
- The result is the table: three rows, `milk` deleted.

The order of the partitions in kcat's output does not matter, only the order within each, which is why this works with three. It would break in two ways that real consumers must avoid too: a value that itself contains the separator, and a real value that equals the null marker. Clients do not have that problem; they see `null`.

No cleaner pass ran here (the records are still in the active segments), and the table is right anyway. Compaction is an optimisation of the rebuild, not a condition for it.

## Rebuilding as a consumer does

A service that keeps a table in memory or in a local database rebuilds it at start-up the same way:

- It reads **every partition from the beginning**, usually without a consumer group or with `auto.offset.reset=earliest` and no commits, so every instance builds the whole table, or each builds the part for its assigned partitions.
- It reads **up to the end offsets it saw at start**, then switches to following the topic live.
- It applies tombstones as deletes, and finishes within `delete.retention.ms` (the last lesson).

The time this takes is the size of the compacted topic divided by the read rate. Compaction is what keeps that bounded: without it, a topic that receives a million updates a day for a thousand keys would make every restart replay every update ever made. With it, the restart reads roughly a thousand records plus the dirty head. `min.cleanable.dirty.ratio` decides how big that head may get: at 0.5 a rebuild may read up to twice the size of the table.

## Kafka's own tables

Kafka keeps its own state this way. Its coordinators are state machines whose state is a compacted topic.

**`__consumer_offsets`**, [[consumer-groups]] showed, holds the group coordinator's state: a record per commit, keyed by group, topic and partition, and records for each group's metadata. Compaction leaves the latest commit per key. When a group is deleted, or its offsets expire after `offsets.retention.minutes` (10080, a week, once the group is empty), the coordinator writes **tombstones** for those keys, and the cleaner later removes the commits and then the tombstones.

See one. Make a group commit, delete the group, and decode the active segments of all 50 partitions with one `kafka-dump-log.sh`:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic catalog --group auditor --from-beginning --timeout-ms 5000 >/dev/null
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
[2026-11-14 19:21:08,644] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 7 messages

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group auditor
Deletion of requested consumer groups ('auditor') was successful.

$ kafka-dump-log.sh --offsets-decoder --files $(ls /var/lib/kafka/data/__consumer_offsets-*/*.log | paste -sd, -) | grep '"group":"auditor"' | sed 's/^| offset: \([0-9]*\) .* key: \(.*\) payload: \(.\{0,40\}\).*/\1 \2 \3/'
0 {"type":"2","data":{"group":"auditor"}} {"version":"3","data":{"protocolType":""
1 {"type":"2","data":{"group":"auditor"}} {"version":"3","data":{"protocolType":"c
2 {"type":"1","data":{"group":"auditor","topic":"catalog","partition":0}} {"version":"4","data":{"offset":3,"leade
3 {"type":"1","data":{"group":"auditor","topic":"catalog","partition":1}} {"version":"4","data":{"offset":2,"leade
4 {"type":"1","data":{"group":"auditor","topic":"catalog","partition":2}} {"version":"4","data":{"offset":2,"leade
5 {"type":"1","data":{"group":"auditor","topic":"catalog","partition":0}} {"version":"4","data":{"offset":3,"leade
6 {"type":"1","data":{"group":"auditor","topic":"catalog","partition":1}} {"version":"4","data":{"offset":2,"leade
7 {"type":"1","data":{"group":"auditor","topic":"catalog","partition":2}} {"version":"4","data":{"offset":2,"leade
8 {"type":"2","data":{"group":"auditor"}} {"version":"3","data":{"protocolType":"c
9 {"type":"1","data":{"group":"auditor","topic":"catalog","partition":2}} <DELETE>
10 {"type":"1","data":{"group":"auditor","topic":"catalog","partition":0}} <DELETE>
11 {"type":"1","data":{"group":"auditor","topic":"catalog","partition":1}} <DELETE>
12 {"type":"2","data":{"group":"auditor"}} <DELETE>
```

- The **banner** on the first line is a notice, not an error: the console consumer still uses the classic group protocol by default, and since Kafka 4.3 a classic consumer says the new one is ready. [[rebalancing]] covers KIP-848. The `ERROR ... TimeoutException` is how `--timeout-ms` ends the console consumer, and `Processed a total of 7 messages` counts the records it read, the tombstone included.
- **`paste -sd, -`** joins the 50 file names with commas, the form `--files` takes, so one JVM reads them all. The `sed` keeps each record's offset, its key and the first 40 characters of its value.
- **`--offsets-decoder`** decodes the coordinator's records, as [[the-log-on-disk]] listed. The key's `type` says what the record is: `1` an offset commit, keyed by group, topic and partition, and `2` the group's metadata, keyed by the group alone. A null value prints as **`<DELETE>`** ([DumpLogSegments.java](https://raw.githubusercontent.com/apache/kafka/4.4/tools/src/main/java/org/apache/kafka/tools/DumpLogSegments.java)).
- **Offsets 0, 1 and 8** are the group's metadata as it changed: when the group was created, still without a protocol type (`"protocolType":""`), when the consumer joined (`"c` is the start of `consumer`), and when it left.
- **Offsets 2 to 7** are the commits, two per partition at the same offsets: the console consumer commits automatically while it runs and once more as it closes. Partition 0 of `catalog` holds 3 records, so its committed position is 3; partitions 1 and 2 hold 2 each.
- **Offsets 9 to 12** are the delete: a tombstone for each of the three commit keys, then one for the group's metadata key.

All thirteen records went to one partition of `__consumer_offsets`, the one the group's name maps to; on this fresh node no other group had written there, so the offsets start at 0. Compaction will leave none of them: every key here ends with a tombstone. When the cleaner reaches them, the commits and metadata go at the first pass and the tombstones at a pass at least a day later. `__consumer_offsets` uses 100 MB segments (`offsets.topic.segment.bytes`, "kept relatively small in order to facilitate faster log compaction and cache loads"), and a new coordinator for a partition loads its state by reading that partition from the beginning: exactly the rebuild above ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)).

**`__transaction_state`** is the transaction coordinator's table, keyed by `transactional.id`, also compacted with 100 MB segments; [[transactions-and-exactly-once]] read its records. The cluster's metadata, `__cluster_metadata`, is the exception: KRaft keeps it as a log with periodic snapshots instead of compaction ([[kraft-and-the-controller]]).

## Kafka Streams' changelogs

A Kafka Streams application keeps state, counts, joins and aggregates, in local **state stores** (RocksDB or in memory), and backs each with a **changelog topic** in Kafka: every write to the store is also a record in the topic. If the instance dies, another restores the store by reading the changelog, the rebuild above ([[streams-state-and-windows]]).

The [managing topics](https://kafka.apache.org/44/streams/developer-guide/manage-topics/) page lists how Streams creates them. Names "follow the naming convention `<application.id>-<operatorName>-<suffix>`", for example `wordcount-counts-store-changelog`:

| Internal topic | `cleanup.policy` | Other settings |
| --- | --- | --- |
| changelog of a key-value store | `compact` | |
| changelog of a windowed store | `delete,compact` | retention: the store's retention plus 24 hours, so old windows expire |
| changelog of a versioned store | `compact` | `min.compaction.lag.ms`: the store's history retention plus 24 hours, so old versions stay readable |
| repartition topic | `delete` | `retention.ms` = -1; Streams deletes what it has read with the admin API |

A windowed store's keys include the window, so they never repeat after the window closes: compaction alone would keep every window for ever, and `delete` lets them age out. A versioned store needs older values for a while, hence the minimum lag. And a **KTable** read straight from a compacted topic can use that topic as its own changelog instead of a copy, when the application sets `topology.optimization=all` ([[kafka-streams-basics]]).

## Kafka Connect's internal topics

A distributed Connect cluster ([[kafka-connect]]) keeps all its state in three topics, set by `config.storage.topic`, `offset.storage.topic` and `status.storage.topic`. The [user guide](https://kafka.apache.org/44/kafka-connect/user-guide/) asks the same of each: the config topic "should have a single partition, be replicated, and be configured for compaction"; the offsets topic "should have many partitions, be replicated, and be configured for compaction"; the status topic "can have multiple partitions, be replicated, and be configured for compaction".

Connect checks the policy at start. An existing topic whose policy is anything but exactly `compact` stops the worker ([TopicAdmin.java](https://raw.githubusercontent.com/apache/kafka/4.4/connect/runtime/src/main/java/org/apache/kafka/connect/util/TopicAdmin.java)):

```text
Topic 'connect-offsets' supplied via the 'offset.storage.topic' property is required to have 'cleanup.policy=compact'
to guarantee consistency and durability of source connector offsets, but found the topic currently has
'cleanup.policy=delete'. Continuing would likely result in eventually losing source connector offsets and problems
restarting this Connect cluster in the future. Change the 'offset.storage.topic' property in the Connect worker
configurations to use a topic with 'cleanup.policy=compact'.
```

`compact,delete` is refused too: retention would eventually delete a connector's last offset or its config.

Connectors that capture database changes produce compacted topics of their own. Debezium ([[change-data-capture]]) keys each change by the row's primary key, and by default follows a delete event with a tombstone: `tombstones.on.delete` (default `true`) "allows Kafka to completely delete all events that pertain to the key of the deleted row in case log compaction is enabled for the topic" ([Debezium PostgreSQL](https://debezium.io/documentation/reference/stable/connectors/postgresql.html)). A compacted CDC topic is then a copy of the table, rebuildable by any consumer.

```mistakes
- **Building a table from a topic read with a group that commits.** A restarted instance resumes at its commit and never sees the start of the table; rebuild from offset 0.
- **Expecting one partition's order across keys.** Order is per partition; rebuild per key, which is all a table needs.
- **Creating Connect's internal topics with `delete` or `compact,delete`.** The worker refuses to start; they must be `compact` only.
- **Making a windowed changelog `compact` only.** Window keys never repeat, so nothing is ever removed; Streams uses `delete,compact`.
- **Forgetting the tombstone when deleting a row.** Without it the deleted key stays in the compacted topic for good.
```

## Practice

```quiz
id: tt-duality
question: How does a consumer turn a compacted topic into a table?
options:
  - It reads only the tail
  - It reads only the latest segment
  - text: It reads every partition from the beginning, upserting each record and deleting each key that has a tombstone
    correct: true
  - It asks the broker for the latest value of each key
explain: Kafka has no "get by key"; the table is what applying the changelog in order gives.
```

```quiz
id: tt-partitions
question: A table is rebuilt from a compacted topic with 12 partitions, read in whatever order records arrive. Why is the result correct?
options:
  - Kafka orders records across partitions
  - text: Every record for a key is in one partition, in order, and a table only needs per-key order
    correct: true
  - Compaction merges the partitions
  - It is not correct
explain: Records for different keys may interleave freely; the latest per key is still the last one seen.
```

```quiz
id: tt-offsets-tombstone
question: What does the group coordinator write to `__consumer_offsets` when a group is deleted?
options:
  - Nothing; it truncates the partition
  - A record with offset -1
  - text: Tombstones for the group's offset keys and its metadata key
    correct: true
  - A transaction marker
explain: The cleaner then removes the commits, and later the tombstones.
```

```quiz
id: tt-streams
question: Which `cleanup.policy` does Kafka Streams give the changelog of a windowed store?
options:
  - "`compact`"
  - "`delete`"
  - text: "`delete,compact`"
    correct: true
  - None; windowed stores have no changelog
explain: Window keys never repeat, so retention must remove old windows; compaction keeps the latest per window.
```

```quiz
id: tt-connect
question: A Connect worker starts against an existing `connect-offsets` topic whose `cleanup.policy` is `compact,delete`. What happens?
options:
  - It works; compaction is enabled
  - It changes the policy itself
  - text: It refuses to start; the topic must have exactly `cleanup.policy=compact`
    correct: true
  - It logs a warning and continues
explain: Retention would eventually delete connector offsets or configs.
```

```task
id: tt-table
title: Rebuild the catalog
goal: |
  The topic `shelf` has three partitions and holds a history of item counts, with some items deleted by tombstones. Rebuild the table it describes: write one line per item still present, `item=count`, sorted by item, to `/home/learner/lab/compaction/shelf.txt`. Deleted items must not appear.
folder: /home/learner/lab/compaction
setup: |
  mkdir -p /home/learner/lab/compaction
  rm -f /home/learner/lab/compaction/shelf.txt
  t=shelf
  opts="--partitions 3 --config cleanup.policy=compact"
  @include shared/fresh-topic.sh
  printf 'pens:10\nink:4\npads:7\npens:9\nclips:50\nink:3\ntape:2\npads:6\npens:8\n' | kcat -b localhost:9092 -P -t shelf -K: 2>/dev/null
  printf 'tape:\nink:\n' | kcat -b localhost:9092 -P -t shelf -K: -Z 2>/dev/null
  printf 'glue:1\nclips:49\n' | kcat -b localhost:9092 -P -t shelf -K: 2>/dev/null
hints:
  - "`kcat -b localhost:9092 -C -t shelf -o beginning -e -q -K: -Z` prints `item:count`, and `item:NULL` for a tombstone."
  - "`awk -F: '{ if ($2 == \"NULL\") delete t[$1]; else t[$1] = $2 } END { for (k in t) print k \"=\" t[k] }'`, then `sort`."
checks:
  - name: shelf.txt is the current table
    run: cat /home/learner/lab/compaction/shelf.txt
    expect: |
      clips=49
      glue=1
      pads=6
      pens=8
solution: |
  kcat -b localhost:9092 -C -t shelf -o beginning -e -q -K: -Z 2>/dev/null | awk -F: '{ if ($2 == "NULL") delete t[$1]; else t[$1] = $2 } END { for (k in t) print k "=" t[k] }' | sort > ~/lab/compaction/shelf.txt
```

```task
id: tt-connect-topics
title: Topics for a Connect cluster
goal: |
  Create the three internal topics a distributed Connect cluster would use, compacted as Connect requires (`cleanup.policy` = `compact`, nothing else):

  - `lab-connect-configs` with 1 partition
  - `lab-connect-offsets` with 25 partitions
  - `lab-connect-status` with 5 partitions
setup: |
  for t in lab-connect-configs lab-connect-offsets lab-connect-status; do
    kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic "$t" >/dev/null 2>&1
  done
  timeout 60 sh -c "while kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -q '^lab-connect-'; do sleep 1; done"
hints:
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic lab-connect-configs --partitions 1 --config cleanup.policy=compact`"
  - The other two differ only in name and `--partitions`.
checks:
  - name: each topic has its partition count and cleanup.policy=compact
    run: |
      for t in lab-connect-configs lab-connect-offsets lab-connect-status; do
        kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic "$t" 2>/dev/null | head -1 | grep -o 'PartitionCount: [0-9]*' | sed "s/^/$t /"
        kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name "$t" --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:cleanup\.policy=[a-z,]*[a-z]' | sed "s/^/$t /"
      done
    expect: |
      lab-connect-configs PartitionCount: 1
      lab-connect-configs DYNAMIC_TOPIC_CONFIG:cleanup.policy=compact
      lab-connect-offsets PartitionCount: 25
      lab-connect-offsets DYNAMIC_TOPIC_CONFIG:cleanup.policy=compact
      lab-connect-status PartitionCount: 5
      lab-connect-status DYNAMIC_TOPIC_CONFIG:cleanup.policy=compact
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic lab-connect-configs --partitions 1 --config cleanup.policy=compact
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic lab-connect-offsets --partitions 25 --config cleanup.policy=compact
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic lab-connect-status --partitions 5 --config cleanup.policy=compact
```
