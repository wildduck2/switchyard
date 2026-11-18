---
id: the-first-application
title: The first application
summary: "WordCount, the Kafka quickstart's program, written from scratch: a KStream of lines, flatMapValues into words, groupBy the word, count into a KTable, and toStream into an output topic. Read its Long values with the LongDeserializer, see the record cache decide how many updates come out, and find the repartition topic, the changelog topic and the RocksDB store it created."
minutes: 40
objectives:
  - Build WordCount with stream, flatMapValues, groupBy, count, toStream and to, and explain each step
  - Read a topic of Long values with kafka-console-consumer.sh and the LongDeserializer, and see why the default shows nothing readable
  - Explain why groupBy creates a repartition topic and count a changelog topic, and read their names and configs
  - Explain how the record cache and commit.interval.ms decide how many updates reach the output
  - Find the state store and task directories under state.dir
sources:
  - title: "Kafka Streams quickstart"
    url: https://kafka.apache.org/44/streams/quickstart/
  - title: "Kafka Streams tutorial"
    url: https://kafka.apache.org/44/streams/tutorial/
  - title: "Streams DSL"
    url: https://kafka.apache.org/44/streams/developer-guide/dsl-api/
  - title: "Managing Streams application topics"
    url: https://kafka.apache.org/44/streams/developer-guide/manage-topics/
  - title: "Configuring a Streams application"
    url: https://kafka.apache.org/44/streams/developer-guide/config-streams/
resources:
  - title: "Kafka Streams memory management"
    url: https://kafka.apache.org/44/streams/developer-guide/memory-mgmt/
    kind: docs
    note: The record cache in detail, with the examples of what reaches the output with and without it.
  - title: "WordCountDemo.java (4.4)"
    url: https://github.com/apache/kafka/blob/4.4/streams/examples/src/main/java/org/apache/kafka/streams/examples/wordcount/WordCountDemo.java
    kind: reference
    note: The program the quickstart runs from kafka-streams-examples, close to the one this lesson writes.
---

## What WordCount does

The [quickstart](https://kafka.apache.org/44/streams/quickstart/) runs a demo that counts words: lines of text go into `streams-plaintext-input`, and the count of every word comes out of `streams-wordcount-output`, updated every time the word appears again. This lesson writes that program, the [tutorial](https://kafka.apache.org/44/streams/tutorial/)'s `WordCount`, and runs it on the same topics.

It is small and has everything a stateful Streams application has: a stream, a change of key, an aggregation into a table, a state store, and the table's changes written out as a stream.

## The topics

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic streams-plaintext-input --partitions 1
Created topic streams-plaintext-input.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic streams-wordcount-output --partitions 1 --config cleanup.policy=compact
Created topic streams-wordcount-output.
```

The output topic is compacted, as the quickstart creates it, "because the output stream is a changelog stream": each record is the new count for its word, and only the latest per word matters ([quickstart](https://kafka.apache.org/44/streams/quickstart/)). Compaction would eventually leave one record per word, the table ([[compaction-and-tables]]).

## The program

```sh runnable
mkdir -p ~/lab/streams
cat > ~/lab/streams/WordCount.java <<'EOF'
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.kstream.KStream;
import org.apache.kafka.streams.kstream.KTable;
import org.apache.kafka.streams.kstream.Materialized;
import org.apache.kafka.streams.kstream.Produced;

import java.util.Arrays;
import java.util.Locale;
import java.util.Properties;

public class WordCount {
    public static void main(String[] args) {
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, "streams-wordcount");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
        props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
        props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);

        StreamsBuilder builder = new StreamsBuilder();
        KStream<String, String> lines = builder.stream("streams-plaintext-input");
        KTable<String, Long> counts = lines
            .flatMapValues(line -> Arrays.asList(line.toLowerCase(Locale.ROOT).split("\\W+")))
            .groupBy((key, word) -> word)
            .count(Materialized.as("counts-store"));
        counts.toStream().to("streams-wordcount-output", Produced.with(Serdes.String(), Serdes.Long()));

        KafkaStreams streams = new KafkaStreams(builder.build(), props);
        Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
        streams.start();
    }
}
EOF
```

The configuration is the first lesson's, with a new `application.id`, `streams-wordcount`, and one more setting, `statestore.cache.max.bytes`, which the section on the cache below explains. The topology, one step at a time:

- **`builder.stream("streams-plaintext-input")`**: a `KStream<String, String>` of lines. The console producer sends them without keys, so every key is `null`.
- **`flatMapValues(line -> Arrays.asList(...))`**: for each record, the lambda returns a list, and each element becomes a record of its own with the same key. `toLowerCase(Locale.ROOT)` makes `Kafka` and `kafka` one word, and `split("\\W+")` cuts the line at every run of characters that are not letters, digits or `_` (`\W` in a Java regular expression, written `"\\W+"` because a Java string needs the backslash doubled). One line of five words becomes five records. `flatMapValues` cannot change the key, so Streams knows the data is still partitioned as it was.
- **`groupBy((key, word) -> word)`**: chooses a new key for each record, the word itself, and groups the records by it. The result is a `KGroupedStream<String, String>`, which is not a stream you can write anywhere, only something to aggregate. Changing the key is the important part, explained below.
- **`count(Materialized.as("counts-store"))`**: counts the records per key and returns a **`KTable<String, Long>`**, the current count of every word. `Materialized.as("counts-store")` names the state store that holds the counts. Without a name, Streams would make one up from the operator's position in the topology, and adding an operator later would rename the store and orphan its state. The values are `Long`, and `count` gives the store a `Long` serde itself.
- **`counts.toStream()`**: turns the table back into a stream of its changes: every time a count changes, a record `(word, new count)`.
- **`.to("streams-wordcount-output", Produced.with(Serdes.String(), Serdes.Long()))`**: writes that stream to the output topic. **`Produced.with`** gives the serdes for this one sink, because the values are `Long` and the default value serde is for strings. With the default here, the program would fail on the first record with a `ClassCastException`: a `Long` handed to a string serializer.

The imports add `KTable`, `Materialized` and `Produced` from `org.apache.kafka.streams.kstream`, and `Arrays` from the JDK.

## Run it

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/WordCount.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" WordCount > ~/lab/streams/wordcount.log 2>&1 &

$ printf 'all streams lead to kafka\nhello kafka streams\njoin kafka summit\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic streams-plaintext-input
```

Three lines, eleven words, the quickstart's input. In your terminal bash also prints a job line such as `[1] 4242` for the `java` command; the capture has none, and the numbers vary.

## Reading Long values

Read the output the way the first lesson did, printing keys too, and the counts do not show:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic streams-wordcount-output --from-beginning --max-messages 3 --timeout-ms 30000 --formatter-property print.key=true 2>/dev/null | od -c | head -4
0000000   a   l   l  \t  \0  \0  \0  \0  \0  \0  \0 001  \n   s   t   r
0000020   e   a   m   s  \t  \0  \0  \0  \0  \0  \0  \0 001  \n   l   e
0000040   a   d  \t  \0  \0  \0  \0  \0  \0  \0 001  \n
0000054
```

- The console consumer prints values as they are, bytes as text. A `Long` is written by `LongSerializer` as **eight bytes, big-endian**: the count 1 is seven zero bytes and a byte 1. On a terminal that shows as nothing.
- **`od -c`** prints each byte, so the zeros and the `001` are visible: `all`, a tab, `\0` seven times and `001`, a newline, then `streams` and `lead` the same way. `\t` is the tab between key and value, `\n` the end of each record. The numbers on the left are octal byte offsets; `0000054` is the total, 44 bytes.
- `2>/dev/null` hides what the consumer writes to standard error (the notice and `Processed a total of 3 messages`), so only the records reach `od`.

The consumer needs to be told to decode them, with the deserializer that matches the serializer. That is the quickstart's command (which also sets `print.value=true`, the default):

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic streams-wordcount-output --from-beginning --max-messages 11 --timeout-ms 30000 --formatter-property print.key=true --formatter-property key.deserializer=org.apache.kafka.common.serialization.StringDeserializer --formatter-property value.deserializer=org.apache.kafka.common.serialization.LongDeserializer
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
all	1
streams	1
lead	1
to	1
kafka	1
hello	1
kafka	2
streams	2
join	1
kafka	3
summit	1
Processed a total of 11 messages
```

- **`--formatter-property print.key=true`**: print the key, then a tab, then the value.
- **`key.deserializer=...StringDeserializer`**: decode keys as UTF-8, which the console consumer would print the same way anyway; the quickstart sets it to be explicit.
- **`value.deserializer=...LongDeserializer`**: decode each value's eight bytes as a `long`, and print it in decimal.
- **Eleven records for eleven words.** Every word that arrived produced one update: `kafka` went to 1, then 2, then 3. Read as a table, which is what the compacted topic is, the latest per key is the answer: `kafka` 3, `streams` 2, the rest 1.

## The record cache

Eleven updates came out because of one line in the configuration: `statestore.cache.max.bytes = 0`.

By default every Streams instance has a **record cache** of 10 MB (`statestore.cache.max.bytes`, 10485760, shared by all its threads) in front of its state stores ([configuration](https://kafka.apache.org/44/streams/developer-guide/config-streams/)). An update to a key that is already in the cache replaces the cached one, and the cache passes updates downstream only when it is flushed, which happens on every commit (`commit.interval.ms`, 30 seconds by default) or when it is full ([memory management](https://kafka.apache.org/44/streams/developer-guide/memory-mgmt/); that page still calls the setting by its old, deprecated name, `cache.max.bytes.buffering`). With the defaults, the three `kafka` updates within 30 seconds would leave as one record, `kafka 3`, up to 30 seconds after the last line.

| Setting | Output for this input | When it is written |
| --- | --- | --- |
| cache 10 MB, commit 30 s (the defaults) | about 8 records, one per word | at the next commit |
| cache 0 (the lab) | 11 records, one per input word | as each word is processed |

The final table is the same either way. The cache trades how many intermediate updates downstream sees for less traffic to the output topic and to the changelog. The lab turns it off so that the output is the same on every run and appears at once; the quickstart's `WordCountDemo` does the same. A production application usually keeps it.

## The topics it created

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list
__consumer_offsets
streams-plaintext-input
streams-wordcount-counts-store-changelog
streams-wordcount-counts-store-repartition
streams-wordcount-output
```

Two topics the lesson did not create, both named `<application.id>-<name>-<suffix>`, the convention for internal topics ([managing topics](https://kafka.apache.org/44/streams/developer-guide/manage-topics/)). Both take their middle part from the store's name, `counts-store`.

**`streams-wordcount-counts-store-repartition`** exists because of `groupBy`. The input lines had no key, so they could be on any partition, and so could the words. Counting `kafka` needs every `kafka` in the same task, with the same store. `groupBy` therefore writes each word back to Kafka, **keyed by the word**, into a topic of its own; the producer's partitioner puts each word on one partition of that topic; and a second part of the topology reads it back. "`groupBy` always causes data re-partitioning" ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)). The operations that change the key, `map`, `flatMap` and `selectKey`, mark the stream for repartitioning too, and the next grouping or join pays for it; `mapValues` and `flatMapValues` keep the key and need none.

**`streams-wordcount-counts-store-changelog`** is the backup of the state store: every update to `counts-store` is also written here, keyed by the word. If the instance dies, the task that owns the store starts elsewhere and reads this topic to rebuild it.

Their configurations show what each is for:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name streams-wordcount-counts-store-changelog --describe
Dynamic configs for topic streams-wordcount-counts-store-changelog are:
  cleanup.policy=compact sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:cleanup.policy=compact, DEFAULT_CONFIG:log.cleanup.policy=delete}
  message.timestamp.type=CreateTime sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:message.timestamp.type=CreateTime, DEFAULT_CONFIG:log.message.timestamp.type=CreateTime}

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name streams-wordcount-counts-store-repartition --describe
Dynamic configs for topic streams-wordcount-counts-store-repartition are:
  cleanup.policy=delete sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:cleanup.policy=delete, DEFAULT_CONFIG:log.cleanup.policy=delete}
  message.timestamp.type=CreateTime sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:message.timestamp.type=CreateTime, DEFAULT_CONFIG:log.message.timestamp.type=CreateTime}
  retention.ms=-1 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:retention.ms=-1}
  segment.bytes=52428800 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:segment.bytes=52428800, DEFAULT_CONFIG:log.segment.bytes=1073741824}
```

- `--describe` on a topic lists its own settings, the ones Streams passed when it created the topic. **`synonyms`** shows where else a value could come from: `DYNAMIC_TOPIC_CONFIG` is the topic's own value, and it wins over the broker's `DEFAULT_CONFIG` after it (`log.cleanup.policy=delete`, 1 GB `log.segment.bytes`).
- The changelog is **`compact`**: only the latest count per word is needed to rebuild the store, so compaction keeps it as small as the table.
- The repartition topic is **`delete`** with **`retention.ms=-1`**, no time limit, and small 50 MB segments. Its records are only in transit, and Streams does not leave them to retention: after it has committed past them, it deletes them itself with the admin client's delete-records call, the one `kafka-delete-records.sh` makes ([[retention-and-tiered-storage]]). Small segments let those deletes free disk sooner.
- Both use **`CreateTime`**, so each record keeps the timestamp Streams gave it, which [[streams-state-and-windows]] needs for windows.

Each topic got one partition: a repartition topic gets as many partitions as the largest input topic of its part of the topology, and a changelog as many as the store has tasks. Their replication factor is the broker's default, 1 here, because `replication.factor` was left at `-1`.

```console runnable
$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic streams-wordcount-counts-store-repartition --time earliest
streams-wordcount-counts-store-repartition:0:0

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic streams-wordcount-counts-store-repartition --time latest
streams-wordcount-counts-store-repartition:0:11
```

The eleven words went through the repartition topic, offsets 0 to 10, and the earliest offset is still 0: nothing has been deleted yet. Streams purges what it has committed past at most once every `repartition.purge.interval.ms`, 30 seconds by default, and it had not done so yet when these commands ran. Run the first command again half a minute later and the earliest offset will have moved up to 11, the same as the latest: the words passed through and were deleted.

## The state on disk

```console runnable
$ find ~/lab/streams/state/streams-wordcount -maxdepth 3 | sort
/home/learner/lab/streams/state/streams-wordcount
/home/learner/lab/streams/state/streams-wordcount/.lock
/home/learner/lab/streams/state/streams-wordcount/0_0
/home/learner/lab/streams/state/streams-wordcount/1_0
/home/learner/lab/streams/state/streams-wordcount/1_0/rocksdb
/home/learner/lab/streams/state/streams-wordcount/1_0/rocksdb/counts-store
/home/learner/lab/streams/state/streams-wordcount/kafka-streams-process-metadata
```

- **`streams-wordcount`** is the `application.id`.
- **`0_0`** and **`1_0`** are **task ids**: `<sub-topology>_<partition>`. The topology has two parts, joined by the repartition topic: sub-topology 0 reads the input and writes the repartition topic, sub-topology 1 reads the repartition topic and counts. Each has one task, for partition 0.
- **`1_0/rocksdb/counts-store`** is the RocksDB database of the store, owned by task 1_0. Only the counting task has state; the stateless task's `0_0` is an empty directory.
- **`.lock`** is the application directory's lock. The running instance holds it, so a second instance started on the same directory fails to start instead of sharing it.
- **`kafka-streams-process-metadata`** keeps the instance's process id, so a restarted instance is recognised and gets its tasks back.
- There is **no `.checkpoint`** file yet. A task writes one in its directory to record the changelog offset its local store reflects, so that a restart restores only the changelog records after it instead of the whole topic. It writes it when it closes, and while it runs only after more than 10,000 changelog records since the last one, so this young task has none.

Delete the whole directory and nothing is lost: the next start restores `counts-store` from the changelog. That is the point of the changelog; [[streams-state-and-windows]] does it and watches the restore.

Stop the program:

```console runnable
$ pkill -f 'streams/out WordCount'

$ i=0; while pgrep -f 'streams/out WordCount' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done; pgrep -fc 'streams/out WordCount'
0
```

```mistakes
- **Reading Long values without the LongDeserializer.** They print as eight mostly-zero bytes, which look like empty values.
- **Writing a `KTable<String, Long>` with the default string serdes.** `to()` fails with a `ClassCastException`; give `Produced.with(Serdes.String(), Serdes.Long())`.
- **Expecting every update with the default cache.** Updates to one key within a commit interval are merged; set `statestore.cache.max.bytes=0` only where you need each one.
- **Leaving stores unnamed.** A generated name follows the operator's position; adding a step renames the store and its changelog, and the old state is orphaned.
- **Deleting or reconfiguring the internal topics by hand while the application runs.** They are the application's own; use the reset tool, in the last lesson.
- **Splitting on `\W+` and expecting no empty words.** A line that starts with punctuation gives an empty first word, which is counted; filter it out if it matters.
```

## Practice

```quiz
id: fa-repartition
question: Why does WordCount create the topic `streams-wordcount-counts-store-repartition`?
options:
  - To back up the counts
  - To keep the input for replay
  - text: groupBy changes the key to the word, so the words are written back to Kafka keyed by word, and every occurrence of a word reaches the same task
    correct: true
  - Because the output topic is compacted
explain: The changelog topic is the backup; the repartition topic moves records to the task that owns their new key.
```

```quiz
id: fa-flatmapvalues
question: Why does `flatMapValues` not cause a repartition while `flatMap` does?
options:
  - flatMapValues is stateless and flatMap is stateful
  - text: flatMapValues cannot change the key, so the data stays partitioned as it was
    correct: true
  - flatMap writes to a topic itself
  - They both do
explain: Any operation that may change the key marks the stream for repartitioning before the next grouping or join.
```

```quiz
id: fa-long
question: The console consumer prints the WordCount output's values as empty. What is missing?
options:
  - "`--from-beginning`"
  - text: "`--formatter-property value.deserializer=org.apache.kafka.common.serialization.LongDeserializer`"
    correct: true
  - "`--formatter-property print.value=true`"
  - A compacted output topic
explain: The values are eight-byte big-endian longs; printed as text they are mostly zero bytes.
```

```quiz
id: fa-cache
question: With the default record cache and commit interval, the word `kafka` arrives three times within ten seconds. What reaches the output topic?
options:
  - Three records, 1, 2 and 3, at once
  - text: One record, `kafka 3`, when the cache is flushed at the next commit
    correct: true
  - Nothing until the application stops
  - One record, `kafka 1`
explain: The cache merges updates per key and forwards them on commit or when full.
```

```quiz
id: fa-task-id
question: What does the state directory `1_0` mean?
options:
  - Version 1.0 of the store
  - Instance 1, thread 0
  - text: The task for sub-topology 1, partition 0
    correct: true
  - The first checkpoint
explain: Task ids are `<sub-topology>_<partition>`. The counting part of WordCount is sub-topology 1.
```

```quiz
id: fa-policies
question: Which cleanup policies does Streams give WordCount's two internal topics?
options:
  - text: The changelog `compact`, the repartition topic `delete` with no time limit, purged by Streams itself
    correct: true
  - Both `compact`
  - Both `delete` with a 7-day retention
  - The changelog `delete`, the repartition topic `compact`
explain: A store needs the latest value per key; records in transit are deleted once processed.
```

```task
id: fa-poems
title: Count the words of a poem
goal: |
  The topic `poems` holds three lines of text. Write and run a word count, `PoemCount` in `~/lab/streams/PoemCount.java`, with `application.id` `lab-poems`, that counts the words of `poems` in lower case into a store named `counts` and writes every count to the topic `poem-counts` as a `Long`. Keep its state under `~/lab/streams/state`. Stop it once it has processed the three lines.

  The setup creates `poems` with its lines and an empty, compacted `poem-counts`.
folder: /home/learner/lab/streams
setup: |
  @include shared/streams.sh
  stop_app PoemCount
  drop_app lab-poems
  fresh_topic poems 1
  fresh_topic poem-counts 1 --config cleanup.policy=compact
  printf 'The cat sat\nthe dog sat\nThe end\n' | $kbin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic poems >/dev/null 2>&1
  mkdir -p /home/learner/lab/streams
hints:
  - "Copy `WordCount.java`, rename the class, set the `application.id`, the two topics and `Materialized.as(\"counts\")`."
  - "Keep `Produced.with(Serdes.String(), Serdes.Long())` on the sink."
  - "Read the result with `--formatter-property value.deserializer=org.apache.kafka.common.serialization.LongDeserializer` and `--timeout-ms`."
checks:
  - name: poem-counts, read as a table, holds the count of every word
    run: |
      kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic poem-counts --from-beginning --timeout-ms 8000 --formatter-property print.key=true --formatter-property value.deserializer=org.apache.kafka.common.serialization.LongDeserializer 2>/dev/null | awk -F'\t' '{c[$1] = $2} END {for (w in c) print w "=" c[w]}' | sort
    expect: |
      cat=1
      dog=1
      end=1
      sat=2
      the=3
    within: 90
  - name: the application created its repartition and changelog topics for the store counts
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep '^lab-poems-'
    expect: |
      lab-poems-counts-changelog
      lab-poems-counts-repartition
  - name: the store's RocksDB directory is under ~/lab/streams/state
    run: find /home/learner/lab/streams/state/lab-poems -type d -path '*rocksdb/counts' | wc -l
    expect: "1"
solution: |
  cat > ~/lab/streams/PoemCount.java <<'EOF'
  import org.apache.kafka.common.serialization.Serdes;
  import org.apache.kafka.streams.KafkaStreams;
  import org.apache.kafka.streams.StreamsBuilder;
  import org.apache.kafka.streams.StreamsConfig;
  import org.apache.kafka.streams.kstream.KStream;
  import org.apache.kafka.streams.kstream.KTable;
  import org.apache.kafka.streams.kstream.Materialized;
  import org.apache.kafka.streams.kstream.Produced;

  import java.util.Arrays;
  import java.util.Locale;
  import java.util.Properties;

  public class PoemCount {
      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-poems");
          props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
          props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
          props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);

          StreamsBuilder builder = new StreamsBuilder();
          KStream<String, String> lines = builder.stream("poems");
          KTable<String, Long> counts = lines
              .flatMapValues(line -> Arrays.asList(line.toLowerCase(Locale.ROOT).split("\\W+")))
              .groupBy((key, word) -> word)
              .count(Materialized.as("counts"));
          counts.toStream().to("poem-counts", Produced.with(Serdes.String(), Serdes.Long()));

          KafkaStreams streams = new KafkaStreams(builder.build(), props);
          Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
          streams.start();
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/PoemCount.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" PoemCount > ~/lab/streams/poemcount.log 2>&1 &
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic poem-counts --from-beginning --max-messages 8 --timeout-ms 60000 --formatter-property print.key=true --formatter-property value.deserializer=org.apache.kafka.common.serialization.LongDeserializer 2>/dev/null
  pkill -f 'streams/out PoemCount'
  i=0; while pgrep -f 'streams/out PoemCount' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
```
