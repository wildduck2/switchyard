---
id: state-stores
title: State stores and changelogs
summary: "Every aggregation, table and join in Kafka Streams keeps its state in a named state store on the local disk, backed up to a compacted changelog topic. Name a store with Materialized.as, choose RocksDB or an in-memory store, delete the local state and watch a restore listener rebuild it from the changelog, then see what standby replicas and 4.4's transactional state stores change."
minutes: 40
objectives:
  - Name a state store with Materialized.as and choose a persistent (RocksDB) or an in-memory store with Stores
  - Find a store's changelog topic, <application.id>-<store>-changelog, and read it
  - Delete an instance's local state and watch the store restored from its changelog with a StateRestoreListener
  - Explain why an in-memory store restores on every start and a RocksDB store only the tail
  - Explain num.standby.replicas, warmup replicas and acceptable.recovery.lag, and what KIP-892's transactional state stores change in 4.4
sources:
  - title: "Streams DSL: stateful transformations"
    url: https://kafka.apache.org/44/streams/developer-guide/dsl-api/
  - title: "Kafka Streams: core concepts (states)"
    url: https://kafka.apache.org/44/streams/core-concepts/
  - title: "Configuring a Streams application"
    url: https://kafka.apache.org/44/streams/developer-guide/config-streams/
  - title: "Kafka Streams memory management"
    url: https://kafka.apache.org/44/streams/developer-guide/memory-mgmt/
  - title: "Kafka Streams upgrade guide (4.4: KIP-892)"
    url: https://kafka.apache.org/44/streams/upgrade-guide/
resources:
  - title: "Stores Javadoc (4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/state/Stores.html
    kind: reference
    note: Every built-in store supplier, persistent and in-memory, key-value, window and session.
  - title: "StreamsConfig.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/streams/src/main/java/org/apache/kafka/streams/StreamsConfig.java
    kind: reference
    note: The source of every setting in this module, with its default and its documentation string.
  - title: "KIP-892: Transactional semantics for StateStores"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-892%3A+Transactional+Semantics+for+StateStores
    kind: spec
    note: Why stores were wiped after a crash under exactly-once, and how buffering uncommitted writes fixes it.
---

## Where state lives

[[kafka-streams-basics]] counted words into a store called `counts-store` and found two things it left behind: a RocksDB directory under `state.dir` and a topic named `streams-wordcount-counts-store-changelog`. This lesson is about those two.

The core concepts page puts it in two sentences: "Kafka Streams provides so-called state stores, which can be used by stream processing applications to store and query data", and "Kafka Streams offers fault-tolerance and automatic recovery for local state stores" ([core concepts](https://kafka.apache.org/44/streams/core-concepts/)). Every stateful operation has one:

| Operation | Store type the DSL creates ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)) |
| --- | --- |
| `count`, `reduce`, `aggregate` without windows; a `KTable` read from a topic and materialized | `TimestampedKeyValueStore` (or a `VersionedKeyValueStore`, if you ask for one) |
| the same over time windows | `TimestampedWindowStore` |
| the same over session windows | `SessionStore` |
| a stream-stream join | two window stores, one per side |

A store is local: it lives in the process, on the disk under `state.dir`, and one task owns each copy. That is what makes it fast, a lookup is a read from the local disk or memory, and it is also why it needs a backup. The backup is the **changelog topic**: every write to the store is also produced to a compacted topic named `<application.id>-<store name>-changelog`. If the instance dies, its tasks start somewhere else, and the new owner reads the changelog to rebuild the store before it processes a record ([[compaction-and-tables]] explains why compaction keeps exactly what a rebuild needs).

## The lab

One topic of orders keyed by customer, the amount as the value, and an output topic for the running total per customer:

```console runnable
$ mkdir -p ~/lab/streams

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 1
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic customer-totals --partitions 1
Created topic customer-totals.

$ printf 'alice:30\nbob:10\nalice:12\ncarol:7\nbob:5\nalice:8\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders --reader-property parse.key=true --reader-property key.separator=:
```

`parse.key=true` with `key.separator=:` splits each line at the first `:` into the key and the value, so `alice:30` is the record with key `alice` and value `30`. Alice ordered 30, 12 and 8 (50 in all), Bob 10 and 5 (15), Carol 7.

## The program

```sh runnable
cat > ~/lab/streams/Totals.java <<'EOF'
import org.apache.kafka.common.TopicPartition;
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.common.utils.Bytes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.kstream.Grouped;
import org.apache.kafka.streams.kstream.Materialized;
import org.apache.kafka.streams.processor.StateRestoreListener;
import org.apache.kafka.streams.state.KeyValueStore;
import org.apache.kafka.streams.state.Stores;

import java.util.Properties;

public class Totals {
    public static void main(String[] args) {
        boolean memory = args.length > 0 && args[0].equals("memory");

        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, memory ? "lab-totals-memory" : "lab-totals");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
        props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
        props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);

        Materialized<String, Long, KeyValueStore<Bytes, byte[]>> store = memory
            ? Materialized.<String, Long>as(Stores.inMemoryKeyValueStore("totals"))
            : Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as("totals");

        StreamsBuilder builder = new StreamsBuilder();
        builder.<String, String>stream("orders")
            .mapValues(v -> Long.parseLong(v))
            .groupByKey(Grouped.with(Serdes.String(), Serdes.Long()))
            .reduce(Long::sum, store.withKeySerde(Serdes.String()).withValueSerde(Serdes.Long()))
            .toStream()
            .mapValues(total -> Long.toString(total))
            .to("customer-totals");

        KafkaStreams streams = new KafkaStreams(builder.build(), props);
        streams.setGlobalStateRestoreListener(new StateRestoreListener() {
            public void onRestoreStart(TopicPartition tp, String name, long start, long end) {
                System.out.println("restoring " + name + " from " + tp + ", offsets " + start + " to " + end);
            }
            public void onBatchRestored(TopicPartition tp, String name, long batchEnd, long restored) {
            }
            public void onRestoreEnd(TopicPartition tp, String name, long total) {
                System.out.println("restored " + name + ": " + total + " records");
            }
        });
        Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
        streams.start();
    }
}
EOF
```

The configuration is [[kafka-streams-basics]]'s: string serdes by default, state under `~/lab/streams/state`, a one-second commit and the record cache off, so every update reaches the output and the changelog at once. What is new:

- **`args[0]`** chooses the store. With no argument the program is `lab-totals` with a RocksDB store; with `memory` it is a second application, `lab-totals-memory`, with an in-memory store. Two `application.id`s, so the two never share a group, a changelog or a state directory.
- **`Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as("totals")`** names the store `totals` and leaves its kind to the default, which is RocksDB (`dsl.store.suppliers.class`, default `RocksDBDslStoreSuppliers` ([config](https://kafka.apache.org/44/streams/developer-guide/config-streams/))). The three type parameters are the key, the value and the kind of store underneath: a key-value store of raw bytes, because a store holds serialized keys and values.
- **`Materialized.<String, Long>as(Stores.inMemoryKeyValueStore("totals"))`** passes a **store supplier** instead of a name. `Stores` makes every built-in kind: `persistentKeyValueStore`, `persistentTimestampedKeyValueStore`, `inMemoryKeyValueStore`, `lruMap`, and window, session and versioned stores ([Stores](https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/state/Stores.html)). The supplier carries the name, `totals` again.
- **`withKeySerde(Serdes.String()).withValueSerde(Serdes.Long())`** tells the store how to turn keys and values into bytes, for the store and for its changelog.
- **`mapValues(v -> Long.parseLong(v))`** turns the value `"30"` into the number 30. Only the value changes, so there is no repartition. The method reference `Long::parseLong` does not compile here, because `mapValues` has a one-argument and a two-argument form and `parseLong` fits both.
- **`groupByKey(Grouped.with(Serdes.String(), Serdes.Long()))`** groups by the existing key, the customer. **`Grouped.with`** gives the serdes of the grouped records, which are no longer the default strings. `groupByKey` never repartitions on its own; [[kafka-streams-basics]]'s `groupBy` did, because it chose a new key.
- **`reduce(Long::sum, ...)`** keeps one value per key: the first amount, then the sum of the stored total and each new amount. `reduce` cannot change the type; `aggregate` can, with an initializer.
- **`mapValues(total -> Long.toString(total))`** writes the total as text, so the console consumer can print it without a `LongDeserializer`.
- **`setGlobalStateRestoreListener`** registers a listener that is "triggered whenever a StateStore is being restored", for every store of the instance, despite the word global in its name ([KafkaStreams](https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/KafkaStreams.html)). It must be set before `start()`. `onRestoreStart` gets the changelog partition and the offsets to restore between, `onBatchRestored` is called after each batch (left empty here), and `onRestoreEnd` the number of records restored. `System.out.println` goes to the log file.

## Run it with RocksDB

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/Totals.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Totals > ~/lab/streams/totals.log 2>&1 &

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic customer-totals --from-beginning --max-messages 6 --timeout-ms 60000 --formatter-property print.key=true 2>/dev/null
alice	30
bob	10
alice	42
carol	7
bob	15
alice	50
```

Six orders, six updates: each is the new total for its customer. `2>/dev/null` hides the consumer's own log lines, the KIP-848 banner and the summary line ([[kafka-streams-basics]] explained both).

The store and its changelog:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep '^lab-totals'
lab-totals-totals-changelog

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic lab-totals-totals-changelog --from-beginning --max-messages 6 --timeout-ms 30000 --formatter-property print.key=true --formatter-property value.deserializer=org.apache.kafka.common.serialization.LongDeserializer 2>/dev/null
alice	30
bob	10
alice	42
carol	7
bob	15
alice	50

$ find ~/lab/streams/state/lab-totals -maxdepth 3 | sort
/home/learner/lab/streams/state/lab-totals
/home/learner/lab/streams/state/lab-totals/.lock
/home/learner/lab/streams/state/lab-totals/0_0
/home/learner/lab/streams/state/lab-totals/0_0/rocksdb
/home/learner/lab/streams/state/lab-totals/0_0/rocksdb/totals
/home/learner/lab/streams/state/lab-totals/kafka-streams-process-metadata
```

- **One internal topic**, `lab-totals-totals-changelog`: `<application.id>-<store>-changelog`. No repartition topic, because `groupByKey` kept the key.
- **The changelog holds the same six updates** as the output, as `Long`s: the changelog is written with the store's serdes, so it needs the `LongDeserializer`, while the output was turned into text. It is compacted, and once the cleaner runs only `alice 50`, `bob 15` and `carol 7` need to stay ([[compaction-and-tables]]).
- **`0_0/rocksdb/totals`**: task `0_0` (sub-topology 0, partition 0) owns the RocksDB database of the store `totals`. A store is split the same way as its input: one copy per partition, each owned by one task. With 6 partitions there would be six RocksDB databases, `0_0` to `0_5`, which can live on six different instances.
- **`.lock`** and **`kafka-streams-process-metadata`**, as in [[kafka-streams-basics]]: the running instance's lock on the directory, and its process id.
- **No `.checkpoint` file** in `0_0`. Up to 4.2 a task recorded its store's changelog offset in a `.checkpoint` file there. Since 4.3 (KIP-1035) the store keeps that offset itself, RocksDB in "a dedicated offsets column family inside each RocksDB instance" ([upgrade guide](https://kafka.apache.org/44/streams/upgrade-guide/)), so the task directory holds only the store.

RocksDB keeps its data on the disk, under that directory, and its block cache, index and filter blocks and memtables in memory, **off the Java heap** ([memory management](https://kafka.apache.org/44/streams/developer-guide/memory-mgmt/)). `-Xmx128m` does not bound it. Each store and each partition is a separate RocksDB instance with its own memtables (16 MB each by default, `write_buffer_size`), so an application with many stores and partitions can use much more memory than its heap. A `RocksDBConfigSetter` class named in `rocksdb.config.setter` changes RocksDB's options, and the memory guide's `BoundedMemoryRocksDBConfig` shares one block cache and one write buffer manager across all stores to put a ceiling on the total.

## Lose the local state

Stop the program, then delete its state directory, as if the instance had moved to a new machine with an empty disk:

```console runnable
$ pkill -f 'streams/out Totals'

$ i=0; while pgrep -f 'streams/out Totals' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done; pgrep -fc 'streams/out Totals'
0

$ rm -rf ~/lab/streams/state/lab-totals
```

Start it again and send one more order:

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Totals > ~/lab/streams/totals2.log 2>&1 &

$ i=0; until grep -q '^restored' ~/lab/streams/totals2.log || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; cat ~/lab/streams/totals2.log
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by org.rocksdb.RocksDB in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/rocksdbjni-10.1.3.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

restoring totals from lab-totals-totals-changelog-0, offsets 0 to 6
restored totals: 6 records

$ printf 'alice:1\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders --reader-property parse.key=true --reader-property key.separator=:

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic customer-totals --from-beginning --max-messages 7 --timeout-ms 30000 --formatter-property print.key=true 2>/dev/null | tail -1
alice	51
```

- **The wait loop** checks the log once a second for a line that starts with `restored`, and gives up after 60 tries so a restore that never ends cannot hang the lab.
- **The four `WARNING` lines** and the blank line after them are the JDK's, not the program's: Java 25 warns the first time code loads a native library without `--enable-native-access`, here RocksDB's, as the store opened. They are harmless. They go to standard error, which `2>&1` sends to the log as well; adding `--enable-native-access=ALL-UNNAMED` to the `java` command silences them.
- **`restoring totals from lab-totals-totals-changelog-0, offsets 0 to 6`**: the task found no local store, so it read its changelog partition from the start, offset 0, up to its end, 6. The end is the offset the next record will get, so the six records are at offsets 0 to 5.
- **`restored totals: 6 records`**: six records replayed into a new RocksDB database. Only after that does the task process input; while it restores, the instance is in the state `REBALANCING` and the task is not running.
- **`alice 51`**: the total went on from 50. The group's committed offset on `orders` was 6, so the program did not reprocess the six orders; it rebuilt the store from the changelog and processed only the new one.

The committed input offset and the restored store agree because they were committed together: Streams commits the input offsets only after the changelog writes are flushed. Under at-least-once a crash between the two can replay a few records, which update the store again, so a total can count an order twice. This module's exactly-once lesson closes that gap.

Restart it without deleting anything, and there is nothing to restore:

```console runnable
$ pkill -f 'streams/out Totals'

$ i=0; while pgrep -f 'streams/out Totals' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Totals > ~/lab/streams/totals3.log 2>&1 &

$ i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group lab-totals --state 2>/dev/null | grep -q Stable || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; cat ~/lab/streams/totals3.log
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by org.rocksdb.RocksDB in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/rocksdbjni-10.1.3.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

restoring totals from lab-totals-totals-changelog-0, offsets 7 to 7
restored totals: 0 records
```

The loop asks once a second until `kafka-consumer-groups.sh --describe --state` reports the group `Stable`, which means the instance has joined and been given its task, and gives up after 60 tries.

After the JDK's warning, the log shows a restore of nothing: **`offsets 7 to 7`**, **`0 records`**. The changelog now holds seven records, at offsets 0 to 6, the last one `alice 51`. After a clean close, the store's changelog offset is recorded in the store itself (since 4.3, [upgrade guide](https://kafka.apache.org/44/streams/upgrade-guide/)) and the RocksDB data is on the disk, so the task found a store that already held everything up to offset 6. The restore started at 7, which is the end, and the listener was still called, for 0 records. After a crash the restore replays the changelog from the last offset that reached the disk. Since 4.3 that offset is made durable only when RocksDB flushes a memtable or the store closes cleanly, so for a quiet store it can be well behind, and the replay longer ([memory management](https://kafka.apache.org/44/streams/developer-guide/memory-mgmt/)).

```console runnable
$ pkill -f 'streams/out Totals'

$ i=0; while pgrep -f 'streams/out Totals' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done; pgrep -fc 'streams/out Totals'
0
```

## The in-memory store

Run the same program with `memory`: a second application with the same topology over the same seven orders, the store in a Java hash map:

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Totals memory > ~/lab/streams/memory.log 2>&1 &

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic lab-totals-memory-totals-changelog --from-beginning --max-messages 7 --timeout-ms 60000 --formatter-property print.key=true --formatter-property value.deserializer=org.apache.kafka.common.serialization.LongDeserializer 2>/dev/null | tail -1
alice	51

$ pkill -f 'streams/out Totals memory'

$ i=0; while pgrep -f 'streams/out Totals memory' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Totals memory > ~/lab/streams/memory2.log 2>&1 &

$ i=0; until grep -q '^restored' ~/lab/streams/memory2.log || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; cat ~/lab/streams/memory2.log
restoring totals from lab-totals-memory-totals-changelog-0, offsets 0 to 7
restored totals: 7 records

$ ls ~/lab/streams/state/lab-totals-memory
ls: cannot access '/home/learner/lab/streams/state/lab-totals-memory': No such file or directory
```

- The first run wrote its own changelog, `lab-totals-memory-totals-changelog`: an in-memory store is logged the same way by default.
- **After a clean stop, the restart restored all seven records**, offsets 0 to 7. Nothing of an in-memory store survives the process, so every start reads the whole changelog. That is cheap for seven records and slow for seven hundred million.
- **No state directory at all**: `ls` finds no `lab-totals-memory` under `~/lab/streams/state`. An application without a persistent store creates no directory, no task directories and no `kafka-streams-process-metadata` file, and it takes a new process id on every start.
- **No `WARNING` lines** in `memory2.log`: this application never loads RocksDB, so the JDK has no native library to warn about.

```console runnable
$ pkill -f 'streams/out Totals memory'

$ i=0; while pgrep -f 'streams/out Totals' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done; pgrep -fc 'streams/out Totals'
0
```

| | RocksDB (`Materialized.as("name")`, the default) | In memory (`Stores.inMemoryKeyValueStore`) |
| --- | --- | --- |
| Where the data is | on the disk under `state.dir`, with off-heap caches | on the Java heap |
| Size limit | the disk | the heap |
| After a clean restart | restores nothing | restores the whole changelog |
| After a crash | restores the changelog after its last offset on disk; under exactly-once, all of it (see below) | restores the whole changelog |
| Reads | a local RocksDB lookup, cached | a hash-map lookup |

**Logging can be turned off**: `Materialized.as(...).withLoggingDisabled()` makes a store with no changelog, so nothing is written for it to Kafka and nothing can be restored. That only fits state you can afford to lose or rebuild from the input. `withLoggingEnabled(Map.of(...))` keeps the changelog and sets configs on it, such as `min.insync.replicas`.

## Standby replicas

A restore takes as long as reading the changelog. For a store of gigabytes, a failover means minutes in which the task processes nothing. **Standby replicas** shorten that: `num.standby.replicas` (default `0`) keeps that many extra copies of every store on other instances, which read the changelog all the time and so stay nearly current. "Increase the number of standbys to 1 to get instant fail-over, i.e., high-availability" ([config](https://kafka.apache.org/44/streams/developer-guide/config-streams/)).

- A standby task never processes input; it only applies the changelog to its copy. When the active task's instance dies, Streams gives the task to the instance with the standby, which has only a short tail to restore.
- The default assignor (the high-availability task assignor) also keeps tasks where their state is: it gives a stateful active task only to an instance whose copy is caught up, within `acceptable.recovery.lag` records (default 10000) of the changelog's end, if one exists. When balance says the task belongs on an instance that is not caught up, the task stays where it is and that instance gets a **warmup replica**, an extra standby that restores in the background. A **probing rebalance**, every `probing.rebalance.interval.ms` (10 minutes by default), checks the warmups and moves the task once one has caught up. `max.warmup.replicas` (default 2) caps how many warm up at once.
- A standby needs another instance: on one machine with one instance there is nowhere to put it, so the lab's setting would do nothing.
- A standby costs a full copy of the state and the reads of the changelog. `num.standby.replicas=1` doubles the disk; it does not double the processing.
- `rack.aware.assignment.tags` places standbys in other racks or zones than the active task, so a zone failure does not take both.

## Transactional state stores, KIP-892

Under exactly-once (this module's fourth lesson), a store has a problem: RocksDB writes are applied at once, but the changelog writes and output that belong to them are in a Kafka transaction that may abort. After a crash the local store may hold writes whose transaction was aborted, and Streams cannot tell which. So before 4.4, **under exactly-once, a task that crashed wiped its stores and restored them from the whole changelog**, and the larger the state, the longer the outage.

Kafka 4.4 adds **transactional state stores** (KIP-892), off by default ([upgrade guide](https://kafka.apache.org/44/streams/upgrade-guide/)):

| Setting | Default | What it does |
| --- | --- | --- |
| `enable.transactional.statestores` | `false` | "state stores will buffer writes in a transaction buffer (if supported by the state store implementation), before committing them when the corresponding Kafka changelog transaction has committed" ([StreamsConfig](https://raw.githubusercontent.com/apache/kafka/4.4.0/streams/src/main/java/org/apache/kafka/streams/StreamsConfig.java)) |
| `statestore.uncommitted.max.bytes` | `67108864` (64 MB) | the most uncommitted bytes across an instance's transactional stores "before an early commit is triggered, regardless of commit.interval.ms" |
| `default.interactive.query.isolation.level` | `READ_UNCOMMITTED` | with `READ_COMMITTED`, interactive queries see a write only after its commit |

With it on, "Under EOS, state stores will no longer be wiped on-error and rebuilt from scratch. In the event of an error (under either EOS or ALOS), only the writes since the last successful commit will be lost and replayed through the topology." The cost is memory for the buffer, which is what the 64 MB bound is for.

```mistakes
- **Leaving stores unnamed.** A generated name follows the operator's position in the topology; a new step renames the store and its changelog, and the old state is orphaned.
- **Sizing memory by `-Xmx` with RocksDB stores.** RocksDB's caches and memtables are off-heap, per store and per partition; bound them with a `RocksDBConfigSetter`.
- **Choosing an in-memory store for large state.** It restores the whole changelog on every start, and it has to fit in the heap.
- **Turning logging off to save writes.** The store then cannot be restored on another instance, or after its directory is lost.
- **Expecting standbys on a single instance.** A standby is placed on another instance; with one, it is never created.
- **Turning on `enable.transactional.statestores` and keeping a small heap.** Uncommitted writes are buffered up to `statestore.uncommitted.max.bytes`, 64 MB by default.
```

## Practice

```quiz
id: ss-changelog-name
question: An application with `application.id` `billing` materializes a store named `balances`. What is its changelog topic called?
options:
  - "`balances-changelog`"
  - text: "`billing-balances-changelog`"
    correct: true
  - "`billing-changelog-balances`"
  - "`__billing_balances`"
explain: Internal topics are `<application.id>-<name>-<suffix>`.
```

```quiz
id: ss-restore-when
question: You delete an instance's state directory and start it again. What happens before it processes new input?
options:
  - It reprocesses the input topic from offset 0
  - It starts with an empty store and the totals start again
  - text: It restores each store from its changelog, then resumes from the committed input offsets
    correct: true
  - It refuses to start without its state directory
explain: The changelog is the store's backup; the committed offsets say where processing stopped.
```

```quiz
id: ss-memory-restart
question: Why does the in-memory store restore its whole changelog after a clean restart, while the RocksDB store restores nothing?
options:
  - The in-memory store has no changelog
  - text: Nothing of an in-memory store survives the process, while RocksDB's data and its changelog offset stay on the disk
    correct: true
  - RocksDB restores lazily, on the first read
  - The in-memory store is compacted and RocksDB is not
explain: A persistent store only needs the changelog records written after the offset it recorded.
```

```quiz
id: ss-offheap
question: A Streams application has 10 RocksDB-backed stores over 12 partitions and runs with `-Xmx512m`. Why can its process use far more than 512 MB?
options:
  - The record cache is outside the heap
  - text: Each store partition is a RocksDB instance with its own off-heap block cache and memtables
    correct: true
  - The changelog topics are kept in memory
  - Java ignores -Xmx for stream threads
explain: Bound it with a RocksDBConfigSetter that shares one cache and write buffer manager.
```

```quiz
id: ss-standby
question: What does `num.standby.replicas=1` buy?
options:
  - Two active tasks per partition, for twice the throughput
  - A second changelog topic
  - text: A second copy of each store on another instance, kept current from the changelog, so a failover restores only a short tail
    correct: true
  - Replication factor 2 for the internal topics
explain: Standbys never process input; the replication factor of the internal topics is `replication.factor`.
```

```quiz
id: ss-kip892
question: Before 4.4, what happened to a crashed task's stores under exactly-once, and what does `enable.transactional.statestores=true` change?
options:
  - text: They were wiped and restored from the whole changelog; with transactional stores only the writes since the last commit are lost and replayed
    correct: true
  - They were kept as they were; transactional stores now wipe them
  - Nothing happens to stores under exactly-once
  - They were restored from a snapshot on the broker
explain: The store could hold writes from an aborted transaction, so it could not be trusted; buffering uncommitted writes fixes that.
```

```task
id: ss-stock
title: Restore a stock count
goal: |
  The topic `stock-moves` holds four stock movements keyed by product (`apple:10`, `pear:4`, `apple:-3`, `apple:2`). Write `~/lab/streams/Stock.java`, a Streams program with `application.id` `lab-stock`, state under `~/lab/streams/state`, that sums the movements per product into a RocksDB store named `levels` and writes each new level, as text, to the topic `stock-levels`. Give it a restore listener that prints `restored <store> <records>` when a restore ends.

  Run it until `stock-levels` shows `apple` at 9, stop it, delete its state directory `~/lab/streams/state/lab-stock`, and start it again with its output going to `~/lab/streams/stock2.log`, so the store is restored from its changelog. Leave it running.
folder: /home/learner/lab/streams
setup: |
  @include shared/streams.sh
  stop_app Stock
  drop_app lab-stock
  fresh_topic stock-moves 1
  fresh_topic stock-levels 1
  printf 'apple:10\npear:4\napple:-3\napple:2\n' | $kbin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic stock-moves --reader-property parse.key=true --reader-property key.separator=: >/dev/null 2>&1
  mkdir -p /home/learner/lab/streams
  rm -f /home/learner/lab/streams/stock*.log
hints:
  - "Start from `Totals.java`: `Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as(\"levels\")` and `reduce(Long::sum, ...)`. `mapValues(v -> Long.parseLong(v))` reads `-3`; the method reference `Long::parseLong` does not compile there, because `mapValues` has a one-argument and a two-argument form and `parseLong` fits both."
  - "In `onRestoreEnd`, print `\"restored \" + name + \" \" + total`."
  - "Wait for the restore with `until grep -q '^restored' ~/lab/streams/stock2.log || [ $i -ge 60 ]` in a bounded loop."
checks:
  - name: stock-levels, read as a table, holds apple 9 and pear 4
    run: |
      kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic stock-levels --from-beginning --timeout-ms 8000 --formatter-property print.key=true 2>/dev/null | awk -F'\t' '{c[$1] = $2} END {for (k in c) print k "=" c[k]}' | sort
    expect: |
      apple=9
      pear=4
    within: 60
  - name: the store levels has its changelog topic
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep '^lab-stock-'
    expect: lab-stock-levels-changelog
  - name: the second run restored levels from its four changelog records
    run: grep '^restored' /home/learner/lab/streams/stock2.log
    expect: restored levels 4
    within: 60
  - name: the program is running again
    run: pgrep -fc '[l]ab/streams/out Stock'
    expect: "1"
solution: |
  cat > ~/lab/streams/Stock.java <<'EOF'
  import org.apache.kafka.common.TopicPartition;
  import org.apache.kafka.common.serialization.Serdes;
  import org.apache.kafka.common.utils.Bytes;
  import org.apache.kafka.streams.KafkaStreams;
  import org.apache.kafka.streams.StreamsBuilder;
  import org.apache.kafka.streams.StreamsConfig;
  import org.apache.kafka.streams.kstream.Grouped;
  import org.apache.kafka.streams.kstream.Materialized;
  import org.apache.kafka.streams.processor.StateRestoreListener;
  import org.apache.kafka.streams.state.KeyValueStore;

  import java.util.Properties;

  public class Stock {
      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-stock");
          props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
          props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
          props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);

          StreamsBuilder builder = new StreamsBuilder();
          builder.<String, String>stream("stock-moves")
              .mapValues(v -> Long.parseLong(v))
              .groupByKey(Grouped.with(Serdes.String(), Serdes.Long()))
              .reduce(Long::sum, Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as("levels")
                  .withKeySerde(Serdes.String()).withValueSerde(Serdes.Long()))
              .toStream()
              .mapValues(level -> Long.toString(level))
              .to("stock-levels");

          KafkaStreams streams = new KafkaStreams(builder.build(), props);
          streams.setGlobalStateRestoreListener(new StateRestoreListener() {
              public void onRestoreStart(TopicPartition tp, String name, long start, long end) {
              }
              public void onBatchRestored(TopicPartition tp, String name, long batchEnd, long restored) {
              }
              public void onRestoreEnd(TopicPartition tp, String name, long total) {
                  System.out.println("restored " + name + " " + total);
              }
          });
          Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
          streams.start();
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/Stock.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Stock > ~/lab/streams/stock.log 2>&1 &
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic stock-levels --from-beginning --max-messages 4 --timeout-ms 60000 --formatter-property print.key=true 2>/dev/null
  i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic lab-stock-levels-changelog 2>/dev/null | awk -F: '{s += $3} END {print s + 0}')" = 4 ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
  pkill -f 'streams/out Stock'
  i=0; while pgrep -f 'streams/out Stock' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
  rm -rf ~/lab/streams/state/lab-stock
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Stock > ~/lab/streams/stock2.log 2>&1 &
  i=0; until grep -q '^restored' ~/lab/streams/stock2.log || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
```
