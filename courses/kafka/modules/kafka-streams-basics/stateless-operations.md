---
id: stateless-operations
title: The DSL's stateless operations
summary: "Most steps in a topology look at one record at a time and keep nothing: filter and filterNot, map and mapValues, flatMap and flatMapValues, selectKey, split into branches, merge, peek and print, to and repartition. Build an order router that uses them, give each source and sink its own serdes with Consumed and Produced, see which operations change the key and so force a repartition, and learn what Kafka 4.0 removed (through, branch, the transformers) and what replaces it."
minutes: 40
objectives:
  - Use filter, filterNot, map, mapValues, flatMap, flatMapValues, selectKey, peek, print and foreach, and say which may change the key
  - Route records into branches with split, branch and defaultBranch, and combine streams with merge
  - Give a source, a sink or a repartition its own serdes with Consumed, Produced and Repartitioned
  - Repartition explicitly with repartition(), and explain why it replaced through()
  - Name the operations Kafka 4.0 removed and the ones that replace them
sources:
  - title: "Streams DSL: stateless transformations"
    url: https://kafka.apache.org/44/streams/developer-guide/dsl-api/
  - title: "Naming operators in a Streams DSL application"
    url: https://kafka.apache.org/44/streams/developer-guide/dsl-topology-naming/
  - title: "Kafka Streams upgrade guide"
    url: https://kafka.apache.org/44/streams/upgrade-guide/
  - title: "Configuring a Streams application"
    url: https://kafka.apache.org/44/streams/developer-guide/config-streams/
resources:
  - title: "KStream Javadoc (4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/kstream/KStream.html
    kind: reference
    note: Every operation on a stream with its overloads, including the Named variants.
  - title: "Data types and serialization"
    url: https://kafka.apache.org/44/streams/developer-guide/datatypes/
    kind: docs
    note: The built-in serdes and how to write your own, for when strings and longs are not enough.
---

## One record at a time

A **stateless** operation decides what to do with a record from the record alone: no store, no memory of earlier records, no changelog. They are most of the steps in a real topology, and they cost nothing beyond the CPU to run them. The [DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/) has these on `KStream`:

| Operation | Records out per record in | May change the key | Notes |
| --- | --- | --- | --- |
| `filter(pred)`, `filterNot(pred)` | 0 or 1 | no | keep the records the predicate accepts, or rejects |
| `mapValues(f)` | 1 | no | new value, same key |
| `map(f)` | 1 | **yes** | returns a `KeyValue` with a new key and value |
| `flatMapValues(f)` | 0 or more | no | a list of values, each with the same key |
| `flatMap(f)` | 0 or more | **yes** | a list of `KeyValue`s |
| `selectKey(f)` | 1 | **yes** | new key, same value |
| `split()` with `branch(...)` | 1 into one branch, or 0 | no | routes each record to the first branch whose predicate matches |
| `merge(other)` | 1 | no | one stream from two |
| `peek(action)` | 1 | no | runs an action and passes the record on |
| `foreach(action)`, `print(...)` | none (terminal) | no | an action at the end of a branch |
| `to(topic)` | none (terminal) | no | writes to a topic |
| `repartition()` | 1 | no | writes to an internal topic and reads it back |

`filter`, `filterNot` and `mapValues` exist on `KTable` too, with table meaning; the next lesson shows it.

The column that matters is the key. The key decides the partition, and the partition decides which task sees the record. An operation that **may change the key**, `map`, `flatMap` or `selectKey`, marks the stream for repartitioning: Streams cannot know whether the new keys are still on the right partitions, so the next grouping or join writes the records through a repartition topic first ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)). `mapValues` and `flatMapValues` cannot touch the key, so they never cause one. Prefer them whenever the key stays the same; that is why WordCount used `flatMapValues`.

## An order router

Orders arrive keyed by order id, with the value `country,item,amount`. The router drops malformed orders, lower-cases the rest, sends European orders to one topic and the rest to another, writes the amount of every order as a number to a third, and rekeys the orders by item into a fourth.

```console runnable
$ for t in orders orders-eu orders-other amounts; do kafka-topics.sh --bootstrap-server localhost:9092 --create --topic $t --partitions 1; done
Created topic orders.
Created topic orders-eu.
Created topic orders-other.
Created topic amounts.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders-by-item --partitions 2
Created topic orders-by-item.
```

```sh runnable
mkdir -p ~/lab/streams
cat > ~/lab/streams/Router.java <<'EOF'
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.kstream.Branched;
import org.apache.kafka.streams.kstream.Consumed;
import org.apache.kafka.streams.kstream.KStream;
import org.apache.kafka.streams.kstream.Named;
import org.apache.kafka.streams.kstream.Printed;
import org.apache.kafka.streams.kstream.Produced;
import org.apache.kafka.streams.kstream.Repartitioned;

import java.util.Locale;
import java.util.Map;
import java.util.Properties;

public class Router {
    public static void main(String[] args) {
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, "streams-router");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
        props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);

        StreamsBuilder builder = new StreamsBuilder();
        KStream<String, String> orders = builder.stream("orders", Consumed.with(Serdes.String(), Serdes.String()));

        KStream<String, String> valid = orders
            .filter((id, v) -> v != null && v.split(",").length == 3, Named.as("only-valid"))
            .mapValues(v -> v.toLowerCase(Locale.ROOT))
            .peek((id, v) -> System.out.println("order " + id + " " + v));

        Map<String, KStream<String, String>> byCountry = valid
            .split(Named.as("country-"))
            .branch((id, v) -> v.startsWith("de,"), Branched.as("de"))
            .branch((id, v) -> v.startsWith("fr,"), Branched.as("fr"))
            .defaultBranch(Branched.as("other"));
        byCountry.get("country-de").merge(byCountry.get("country-fr")).to("orders-eu");
        byCountry.get("country-other").to("orders-other");
        byCountry.get("country-other").print(Printed.<String, String>toSysOut().withLabel("other"));

        valid.mapValues(v -> Long.parseLong(v.split(",")[2]))
            .to("amounts", Produced.with(Serdes.String(), Serdes.Long()));

        valid.selectKey((id, v) -> v.split(",")[1])
            .repartition(Repartitioned.<String, String>as("by-item").withNumberOfPartitions(2))
            .to("orders-by-item");

        KafkaStreams streams = new KafkaStreams(builder.build(), props);
        Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
        streams.start();
    }
}
EOF
```

The configuration is the usual one with the `application.id` `streams-router`. The topology:

- **`builder.stream("orders", Consumed.with(Serdes.String(), Serdes.String()))`**: a source with its own serdes. **`Consumed.with(keySerde, valueSerde)`** overrides the defaults for this one topic; here it repeats them, to show where a topic of `Long` keys or Avro values would say so.
- **`filter((id, v) -> v != null && v.split(",").length == 3, Named.as("only-valid"))`**: keep a record only if it has a value with three comma-separated fields. The lambda takes the key and the value; `v != null` skips tombstones first, since calling a method on `null` would throw. **`Named.as("only-valid")`** names the processor, so the topology's description (the last lesson) shows `only-valid` instead of `KSTREAM-FILTER-0000000001`. The stateless operations of `KStream` and `KTable` have variants that take a `Named`; sources, sinks, groupings and stores take their names in their own config objects instead, `Consumed.as`, `Produced.as`, `Grouped.as` and `Materialized.as` ([naming operators](https://kafka.apache.org/44/streams/developer-guide/dsl-topology-naming/)).
- **`mapValues(v -> v.toLowerCase(Locale.ROOT))`**: same key, lower-cased value, so `DE` and `de` route alike.
- **`peek((id, v) -> System.out.println(...))`**: runs an action on each record and passes it on unchanged. It is for logging and metrics. Its output goes to the program's standard output, so to the log file. The docs warn that side effects in `peek` and `foreach` are outside Kafka's processing guarantees: after a crash a record may be processed again, and its side effect happen twice.
- **`valid`** is a variable holding a `KStream`, and it is used three times below. A stream can feed any number of downstream operations; each record is passed to all of them, in the order they were added.
- **`split(Named.as("country-"))`** starts a branching. Each **`branch(predicate, Branched.as(name))`** adds a branch; a record goes to the **first** branch whose predicate is true, and only to that one. **`defaultBranch(Branched.as("other"))`** takes what no branch matched; without it, those records are dropped. The result is a `Map` from branch names to streams, each name the `split` prefix plus the branch name: `country-de`, `country-fr`, `country-other`.
- **`byCountry.get("country-de").merge(byCountry.get("country-fr"))`**: one stream from two. Order is kept within each input; between them it is whatever order the records arrive in ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)). It goes to `orders-eu`.
- **`print(Printed.<String, String>toSysOut().withLabel("other"))`**: a terminal operation that prints every record of the branch as `[label]: key, value`. For debugging only; `Printed.toFile(...)` writes to a file instead.
- **`valid.mapValues(v -> Long.parseLong(v.split(",")[2]))`**: a new value type, `Long`, the third field. So the sink needs **`Produced.with(Serdes.String(), Serdes.Long())`**, the sink-side counterpart of `Consumed`. A value whose third field is not a number throws `NumberFormatException`; the default `processing.exception.handler`, `LogAndFailProcessingExceptionHandler`, logs it and fails ([configuration](https://kafka.apache.org/44/streams/developer-guide/config-streams/)). That ends the stream thread, and with no uncaught exception handler set, Streams then shuts the whole application down.
- **`valid.selectKey((id, v) -> v.split(",")[1])`**: the item becomes the key. The stream is now marked for repartitioning.
- **`repartition(Repartitioned.<String, String>as("by-item").withNumberOfPartitions(2))`**: repartition **now**, through an internal topic named `streams-router-by-item-repartition` with 2 partitions. After it, the records are on the partition their new key belongs to, and the next step could be a grouping with no further repartition. **`Repartitioned`** sets the topic's name, its partition count, its serdes and its partitioner.
- **`.to("orders-by-item")`** writes the rekeyed orders out.

Compile, start, and send five orders, keyed by id with `:` as the separator; one of them is malformed:

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/Router.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Router > ~/lab/streams/router.log 2>&1 &

$ printf 'o1:DE,book,12\no2:FR,pen,3\no3:US,book,20\no4:broken\no5:de,lamp,40\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders --reader-property parse.key=true --reader-property key.separator=:
```

`--reader-property parse.key=true --reader-property key.separator=:` makes the console producer split each line at the first `:` into key and value, as in [[first-steps]]. In your terminal bash also prints a job line such as `[1] 4242` for the `java` command; the capture has none, and the numbers vary.

## What came out

Wait for the four valid orders to reach `amounts`, then read each topic with kcat, which prints keys and values with one format string:

```console runnable
$ i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic amounts | cut -d: -f3)" = 4 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t orders-eu -o beginning -e -q -f '%k %s\n'
o1 de,book,12
o2 fr,pen,3
o5 de,lamp,40

$ kcat -b localhost:9092 -C -t orders-other -o beginning -e -q -f '%k %s\n'
o3 us,book,20

$ kcat -b localhost:9092 -C -t orders-by-item -o beginning -e -q -f '%p %k %s\n' | sort
0 lamp de,lamp,40
0 pen fr,pen,3
1 book de,book,12
1 book us,book,20
```

- The loop waits, once a second, until the end offset of `amounts` is 4: by then all four valid orders have been processed. It gives up after 60 tries, so a record that never comes cannot hang the lab. `kafka-get-offsets.sh` prints `topic:partition:offset`, and `cut -d: -f3` keeps the offset.
- **`orders-eu`**: o1 and o5 from the `de` branch and o2 from `fr`, merged, lower-cased. `de,lamp,40` arrived as `de` already; `DE,book,12` was lower-cased first, so both matched `de,`.
- **`orders-other`**: o3, the default branch.
- **o4 is nowhere**: `broken` has one field, and the filter dropped it.
- **`orders-by-item`**: rekeyed by item. Both `book` orders are on the same partition, 1, because the key now decides the partition: that is what the repartition was for. `pen` and `lamp` hash to partition 0. `%p` in kcat's format is the partition, and `sort` puts the lines in order by it.

`amounts` holds `Long` values, so it is read with the `LongDeserializer`, as in the last lesson:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic amounts --from-beginning --max-messages 4 --timeout-ms 20000 --formatter-property print.key=true --formatter-property value.deserializer=org.apache.kafka.common.serialization.LongDeserializer 2>/dev/null
o1	12
o2	3
o3	20
o5	40
```

The log file has what `peek` and `print` wrote:

```console runnable
$ grep -E '^(order|\[other\])' ~/lab/streams/router.log
order o1 de,book,12
order o2 fr,pen,3
order o3 us,book,20
[other]: o3, us,book,20
order o5 de,lamp,40
```

`peek` printed its own text, `order` and the key and value; `print` printed `[other]: o3, us,book,20`, the label in brackets, then the key, a comma and the value. The order shows how a record travels: o3 was printed by `peek`, then reached the branches, where the `other` branch's `print` printed it, all before o5 was read. Each record goes depth first through every step before the next.

And the internal topic `repartition()` made:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic streams-router-by-item-repartition | head -1
Topic: streams-router-by-item-repartition	TopicId: AMw331RjQ2yvUAMKjIkSHA	PartitionCount: 2	ReplicationFactor: 1	Configs: min.insync.replicas=1,cleanup.policy=delete,segment.bytes=52428800,retention.ms=-1,message.timestamp.type=CreateTime
```

`<application.id>-<name>-repartition`, with the 2 partitions asked for. In `Configs`, `min.insync.replicas=1` is the cluster-wide setting every topic on this node lists ([[first-steps]]); the other four are the ones Streams gives every repartition topic, as the last lesson's showed. The topic id is random. Stop the router:

```console runnable
$ pkill -f 'streams/out Router'; i=0; while pgrep -f 'streams/out Router' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
```

## Serdes per operation

The defaults in the configuration apply wherever an operation is not told otherwise. Each kind of operation has its own way to say otherwise:

| Where | Class | Example |
| --- | --- | --- |
| a source, `builder.stream` or `builder.table` | `Consumed` | `Consumed.with(Serdes.Long(), Serdes.String())` |
| a sink, `to` | `Produced` | `Produced.with(Serdes.String(), Serdes.Long())` |
| a grouping, `groupBy` or `groupByKey` | `Grouped` | `Grouped.with("by-word", Serdes.String(), Serdes.String())` names the repartition topic too |
| `repartition` | `Repartitioned` | `Repartitioned.with(Serdes.String(), Serdes.Long())` |
| a state store, `count`, `aggregate`, `table` | `Materialized` | `Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as("store").withValueSerde(Serdes.Long())` |

`Serdes` has built-in serdes for `String`, `Long`, `Integer`, `Short`, `Float`, `Double`, `byte[]`, `ByteBuffer`, `Bytes`, `UUID`, `Boolean` and `Void`, and `ListSerde` for lists of one of them; JSON, Avro or Protobuf need a serde of their own or one from a schema registry's library ([[serialization-and-schemas]], [data types](https://kafka.apache.org/44/streams/developer-guide/datatypes/)). A serde mismatch shows at run time, not at compile time: Java's generics do not reach the bytes.

## Writing to topics

`to` has three forms:

- **`to("topic")`** with the default serdes, and **`to("topic", Produced.with(...))`** with others.
- **`to((key, value, recordContext) -> "orders-" + value.split(",")[0])`**: a **`TopicNameExtractor`** that picks the topic per record. Every topic it can return must exist, because Streams does not create user topics.
- `Produced.streamPartitioner(...)` chooses the partition per record, for when the default (the key's hash, as the producer does it) is not what downstream needs.

## What Kafka 4.0 removed

Kafka 4.0 removed every Streams API deprecated up to 3.5 ([upgrade guide](https://kafka.apache.org/44/streams/upgrade-guide/)). Older tutorials and answers still use them, and they no longer compile:

| Removed in 4.0 | Use instead |
| --- | --- |
| `KStream#through("topic")`: write to a user topic and read it back | `repartition()`, which manages the topic itself and purges what it has read |
| `KStream#branch(pred1, pred2, ...)`, which returned an array | `split()` with `branch()` and `defaultBranch()`, which return named branches |
| `transform`, `transformValues`, `flatTransform`, `flatTransformValues`, and the old `process` | `process(...)` with a `Processor`, and `processValues(...)` with a `FixedKeyProcessor` (the Processor API) |

`through()` made you create and manage the intermediate topic yourself, and left its data to retention; `repartition()` does both for you. The old `branch` returned an array whose positions had to match the order of the predicates; named branches cannot be mixed up. `processValues` is the Processor API's way to change values with access to state and headers while promising, like `mapValues`, not to change the key.

```mistakes
- **Using `map` or `selectKey` when the key stays the same.** They mark the stream for repartitioning, and the next grouping writes every record through a topic for nothing. Use `mapValues`.
- **Expecting a record in two branches.** `split()` sends each record to the first branch that matches only; feed the same stream to two filters for that.
- **Forgetting `defaultBranch`.** Records no branch matches are silently dropped.
- **Calling methods on a `null` value in a predicate.** Tombstones reach stateless operations too; check for `null` first.
- **Side effects in `peek` or `foreach` that must happen once.** A record reprocessed after a failure runs them again.
- **Writing `Long` values with the default string serde.** Give `Produced.with(...)`.
- **Copying `through()` or `branch()` from an old example.** Both were removed in 4.0; use `repartition()` and `split()`.
```

## Practice

```quiz
id: so-repartition-mark
question: Which of these operations mark a stream for repartitioning before the next grouping or join? Choose all that apply.
options:
  - text: "`map`"
    correct: true
  - text: "`selectKey`"
    correct: true
  - text: "`flatMap`"
    correct: true
  - "`mapValues`"
  - "`filter`"
explain: Any operation that may change the key does. mapValues, flatMapValues and filter keep it.
```

```quiz
id: so-branch
question: A record matches the predicates of the first and the third branch of a `split()`. Where does it go?
options:
  - To both branches
  - To the third branch
  - text: To the first branch only
    correct: true
  - To the default branch
explain: Predicates are tried in order, and the first match wins.
```

```quiz
id: so-default-branch
question: A `split()` has two branches and no `defaultBranch`. What happens to a record neither matches?
options:
  - It goes to the first branch
  - The stream thread fails
  - text: It is dropped
    correct: true
  - It is written to a dead-letter topic
explain: defaultBranch is how you keep the rest.
```

```quiz
id: so-produced
question: A stream of `KStream<String, Long>` must be written to a topic. What gives the sink the right serdes?
options:
  - "`Consumed.with(Serdes.String(), Serdes.Long())`"
  - text: "`Produced.with(Serdes.String(), Serdes.Long())`"
    correct: true
  - "`Grouped.with(Serdes.String(), Serdes.Long())`"
  - Nothing; Streams infers it from the type
explain: Consumed is for sources, Produced for sinks; generics do not reach the bytes.
```

```quiz
id: so-through
question: An example from 2019 calls `stream.through("orders-by-item")`. What does it become in Kafka 4.4?
options:
  - It still works
  - "`stream.to(\"orders-by-item\")` alone"
  - text: "`stream.repartition(...)`, which manages and purges an internal topic itself"
    correct: true
  - "`stream.merge(...)`"
explain: through() was removed in 4.0; repartition() replaces it.
```

```quiz
id: so-peek
question: What does `peek` do?
options:
  - Reads a record without committing it
  - text: Runs an action on each record and passes the record on unchanged
    correct: true
  - Prints the topology
  - Ends the stream
explain: foreach and print are the terminal versions.
```

```task
id: so-levels
title: Route log lines by level
goal: |
  The topic `logs` holds log lines keyed by host, each value a level and a message, such as `ERROR disk full`. Write and run a Streams program `Levels` in `~/lab/streams/Levels.java`, with `application.id` `lab-levels`, that:

  - sends lines whose value starts with `ERROR ` to `logs-error` and lines that start with `WARN ` to `logs-warn`, using `split()`;
  - drops every other line;
  - removes the level and the space after it from the value, so `ERROR disk full` becomes `disk full`, and keeps the key.

  Keep its state under `~/lab/streams/state`, and stop it once the lines are processed. The setup creates the three topics and fills `logs`.
folder: /home/learner/lab/streams
setup: |
  @include shared/streams.sh
  stop_app Levels
  drop_app lab-levels
  fresh_topic logs 1
  fresh_topic logs-error 1
  fresh_topic logs-warn 1
  printf 'web1:ERROR disk full\nweb2:WARN slow response\nweb1:INFO started\ndb1:ERROR fan stopped\ndb1:DEBUG cache hit\n' | $kbin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic logs --reader-property parse.key=true --reader-property key.separator=: >/dev/null 2>&1
  mkdir -p /home/learner/lab/streams
hints:
  - "`split(Named.as(\"level-\")).branch((h, v) -> v.startsWith(\"ERROR \"), Branched.as(\"error\")).branch((h, v) -> v.startsWith(\"WARN \"), Branched.as(\"warn\")).noDefaultBranch()` returns a map with the keys `level-error` and `level-warn`. `noDefaultBranch()` ends the split without a default."
  - "`mapValues(v -> v.substring(v.indexOf(' ') + 1))` drops the first word and the space; put it before the `split` or on each branch."
  - "Wait for `logs-error` to reach offset 2 with `kafka-get-offsets.sh` before you stop the program."
checks:
  - name: logs-error holds the two errors, without the level
    run: kcat -b localhost:9092 -C -t logs-error -o beginning -e -q -f '%k %s\n' 2>/dev/null
    expect: |
      web1 disk full
      db1 fan stopped
    within: 60
  - name: logs-warn holds the warning, without the level
    run: kcat -b localhost:9092 -C -t logs-warn -o beginning -e -q -f '%k %s\n' 2>/dev/null
    expect: web2 slow response
    within: 60
  - name: the group lab-levels read all five lines
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group lab-levels 2>/dev/null | awk '$2 == "logs" {print $4}'
    expect: "5"
    within: 60
solution: |
  cat > ~/lab/streams/Levels.java <<'EOF'
  import org.apache.kafka.common.serialization.Serdes;
  import org.apache.kafka.streams.KafkaStreams;
  import org.apache.kafka.streams.StreamsBuilder;
  import org.apache.kafka.streams.StreamsConfig;
  import org.apache.kafka.streams.kstream.Branched;
  import org.apache.kafka.streams.kstream.KStream;
  import org.apache.kafka.streams.kstream.Named;

  import java.util.Map;
  import java.util.Properties;

  public class Levels {
      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-levels");
          props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
          props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);

          StreamsBuilder builder = new StreamsBuilder();
          KStream<String, String> logs = builder.stream("logs");
          Map<String, KStream<String, String>> levels = logs
              .split(Named.as("level-"))
              .branch((h, v) -> v.startsWith("ERROR "), Branched.as("error"))
              .branch((h, v) -> v.startsWith("WARN "), Branched.as("warn"))
              .noDefaultBranch();
          levels.get("level-error").mapValues(v -> v.substring(v.indexOf(' ') + 1)).to("logs-error");
          levels.get("level-warn").mapValues(v -> v.substring(v.indexOf(' ') + 1)).to("logs-warn");

          KafkaStreams streams = new KafkaStreams(builder.build(), props);
          Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
          streams.start();
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/Levels.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Levels > ~/lab/streams/levels.log 2>&1 &
  i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic logs-error | cut -d: -f3)" = 2 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
  i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group lab-levels 2>/dev/null | awk '$2 == "logs" {print $4}' | grep -qx 5 || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
  pkill -f 'streams/out Levels'
  i=0; while pgrep -f 'streams/out Levels' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
```
