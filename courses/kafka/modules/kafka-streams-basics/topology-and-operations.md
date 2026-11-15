---
id: topology-and-operations
title: Topology and operations
summary: "Running a Streams application is running a consumer group with state. Print and read Topology.describe(), find the application.id in the group, the topics and the state directory, run two instances and watch tasks move when one stops, reset the application with kafka-streams-application-reset.sh to reprocess its input, run it on the KIP-1071 streams group protocol and manage it with kafka-streams-groups.sh, and preview processing.guarantee. Then see how other platforms do stream processing."
minutes: 45
objectives:
  - Print a topology with Topology.describe() and read its sub-topologies, sources, processors, sinks and stores
  - Find an application's group, internal topics and state by its application.id, and read its offsets and lag
  - Run two instances of one application and explain how tasks are spread and moved
  - Reset an application with kafka-streams-application-reset.sh and its local state, and say what the reset does not touch
  - Run an application on the streams group protocol (group.protocol=streams) and inspect it with kafka-streams-groups.sh
  - Say what processing.guarantee changes, and compare stream processing on other platforms
sources:
  - title: "Kafka Streams architecture"
    url: https://kafka.apache.org/44/streams/architecture/
  - title: "Kafka Streams tutorial (Topology.describe)"
    url: https://kafka.apache.org/44/streams/tutorial/
  - title: "Application reset tool"
    url: https://kafka.apache.org/44/streams/developer-guide/app-reset-tool/
  - title: "Streams rebalance protocol"
    url: https://kafka.apache.org/44/streams/developer-guide/streams-rebalance-protocol/
  - title: "kafka-streams-groups.sh"
    url: https://kafka.apache.org/44/streams/developer-guide/kafka-streams-group-sh/
  - title: "Configuring a Streams application"
    url: https://kafka.apache.org/44/streams/developer-guide/config-streams/
  - title: "Kafka Streams upgrade guide"
    url: https://kafka.apache.org/44/streams/upgrade-guide/
  - title: "RabbitMQ streams"
    url: https://www.rabbitmq.com/docs/streams
  - title: "NATS JetStream"
    url: https://docs.nats.io/nats-concepts/jetstream
  - title: "Redpanda: how data transforms work (vendor documentation)"
    url: https://docs.redpanda.com/current/develop/data-transforms/how-transforms-work/
  - title: "Pulsar Functions overview"
    url: https://pulsar.apache.org/docs/next/functions-overview/
  - title: "Redis Streams"
    url: https://redis.io/docs/latest/develop/data-types/streams/
  - title: "What is Amazon Managed Service for Apache Flink?"
    url: https://docs.aws.amazon.com/managed-flink/latest/java/what-is.html
  - title: "Dataflow overview"
    url: https://docs.cloud.google.com/dataflow/docs/overview
  - title: "Kafka Streams for Apache Kafka in Event Hubs"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/apache-kafka-streams
  - title: "Streams developer guide: topology description plugin"
    url: https://kafka.apache.org/44/streams/developer-guide/topology-description-plugin/
resources:
  - title: "Running Streams applications"
    url: https://kafka.apache.org/44/streams/developer-guide/running-app/
    kind: docs
    note: Starting, scaling and stopping instances, and what happens to state when they move.
  - title: "Naming operators in a Streams DSL application"
    url: https://kafka.apache.org/44/streams/developer-guide/dsl-topology-naming/
    kind: docs
    note: Why generated names break upgrades, and ensure.explicit.internal.resource.naming to forbid them.
  - title: "KIP-1071: Streams rebalance protocol"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1071%3A+Streams+Rebalance+Protocol
    kind: spec
    note: The design of streams groups, with the reasons for moving assignment to the broker.
---

## The program for this lesson

The lesson's WordCount reads `lines`, a topic with two partitions so that two instances have something to share, and writes `word-counts`. It differs from the second lesson's in three places: its `application.id` is `streams-wc`, it reads an optional properties file like the last lesson's `Prices`, and it prints its topology before it starts.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic lines --partitions 2
Created topic lines.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic word-counts --partitions 1 --config cleanup.policy=compact
Created topic word-counts.
```

```sh runnable
mkdir -p ~/lab/streams
cat > ~/lab/streams/WordCount.java <<'EOF'
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.Topology;
import org.apache.kafka.streams.kstream.KStream;
import org.apache.kafka.streams.kstream.Materialized;
import org.apache.kafka.streams.kstream.Produced;

import java.io.FileInputStream;
import java.util.Arrays;
import java.util.Locale;
import java.util.Properties;

public class WordCount {
    public static void main(String[] args) throws Exception {
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, "streams-wc");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
        props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
        props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);
        if (args.length > 0) {
            try (FileInputStream in = new FileInputStream(args[0])) {
                props.load(in);
            }
        }

        StreamsBuilder builder = new StreamsBuilder();
        KStream<String, String> lines = builder.stream("lines");
        lines.flatMapValues(line -> Arrays.asList(line.toLowerCase(Locale.ROOT).split("\\W+")))
            .groupBy((key, word) -> word)
            .count(Materialized.as("counts-store"))
            .toStream()
            .to("word-counts", Produced.with(Serdes.String(), Serdes.Long()));

        Topology topology = builder.build(props);
        System.out.println(topology.describe());

        KafkaStreams streams = new KafkaStreams(topology, props);
        Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
        streams.start();
    }
}
EOF
```

- **`Topology topology = builder.build(props)`** keeps the topology in a variable, because it is used twice. `Topology` comes from `org.apache.kafka.streams`.
- **`topology.describe()`** returns a `TopologyDescription`, and printing it gives the text below. It describes the topology as built; it needs no broker.
- The topology itself is the second lesson's, chained without the `KTable` variable.

Compile and start the first instance, then write one line to each partition with kcat, which takes the partition with `-p`:

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/WordCount.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" WordCount > ~/lab/streams/a.log 2>&1 &

$ echo 'red green blue' | kcat -b localhost:9092 -P -t lines -p 0

$ echo 'red red yellow' | kcat -b localhost:9092 -P -t lines -p 1

$ i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic word-counts | cut -d: -f3)" = 6 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
```

Six words in, six updates out; the loop waits for them and gives up after 60 tries, so a missing update cannot hang the lab. In your terminal bash also prints a job line such as `[1] 4242` for each `java ... &` in this lesson; the captures have none, and the numbers vary.

## Reading a topology

```console runnable
$ head -14 ~/lab/streams/a.log
Topologies:
   Sub-topology: 0
    Source: KSTREAM-SOURCE-0000000000 (topics: [lines])
      --> KSTREAM-FLATMAPVALUES-0000000001
    Processor: KSTREAM-FLATMAPVALUES-0000000001 (stores: [])
      --> KSTREAM-KEY-SELECT-0000000002
      <-- KSTREAM-SOURCE-0000000000
    Processor: KSTREAM-KEY-SELECT-0000000002 (stores: [])
      --> counts-store-repartition-filter
      <-- KSTREAM-FLATMAPVALUES-0000000001
    Processor: counts-store-repartition-filter (stores: [])
      --> counts-store-repartition-sink
      <-- KSTREAM-KEY-SELECT-0000000002
    Sink: counts-store-repartition-sink (topic: counts-store-repartition)
```

```console runnable
$ sed -n '15,28p' ~/lab/streams/a.log
      <-- counts-store-repartition-filter

  Sub-topology: 1
    Source: counts-store-repartition-source (topics: [counts-store-repartition])
      --> KSTREAM-AGGREGATE-0000000003
    Processor: KSTREAM-AGGREGATE-0000000003 (stores: [counts-store])
      --> KTABLE-TOSTREAM-0000000007
      <-- counts-store-repartition-source
    Processor: KTABLE-TOSTREAM-0000000007 (stores: [])
      --> KSTREAM-SINK-0000000008
      <-- KSTREAM-AGGREGATE-0000000003
    Sink: KSTREAM-SINK-0000000008 (topic: word-counts)
      <-- KTABLE-TOSTREAM-0000000007
```

The description is the log's first 28 lines, shown in two parts: `head -14` stops at the sink of sub-topology 0, and `sed -n '15,28p'` prints lines 15 to 28, starting with that sink's `<--` edge. The first `Sub-topology` line is indented one space more than the second; that is how `TopologyDescription` prints, and it means nothing.

How to read it:

- **Sub-topologies** are the parts of the topology that are connected without going through Kafka. A repartition topic cuts the graph in two: sub-topology 0 ends by writing to it, sub-topology 1 begins by reading from it. Each sub-topology has its own tasks, `0_0`, `0_1`, `1_0` and `1_1` here: one per partition of the topics its source reads.
- **`Source`**, **`Processor`** and **`Sink`** are the nodes. A source lists its topics, a sink its topic, a processor the stores it uses.
- **`-->`** names the next node, **`<--`** the previous one: the edges of the graph.
- **Generated names** are the operator's kind and a counter, `KSTREAM-FLATMAPVALUES-0000000001`, numbered in the order the program built them. Names given with `Named`, `Grouped` or `Materialized` replace them; here `count`'s store name, `counts-store`, also named the repartition topic, `counts-store-repartition`, and the three nodes around it.
- **`groupBy` became three nodes in sub-topology 0 and one in sub-topology 1**: `KSTREAM-KEY-SELECT-0000000002` computes the new key, `counts-store-repartition-filter` drops records whose new key is `null` (they cannot be partitioned by key), `counts-store-repartition-sink` writes to the repartition topic, and `counts-store-repartition-source` reads it back. Each is the topic's name and its role.
- The description shows the repartition topic as **`counts-store-repartition`**, without the prefix: the real topic is `streams-wc-counts-store-repartition`, the `application.id` added at run time.
- **`KSTREAM-AGGREGATE-0000000003 (stores: [counts-store])`** is the count, the one stateful node. The numbers then jump to `KTABLE-TOSTREAM-0000000007`: `count` took 3 for itself, then drew 4, 5 and 6 for the repartition sink, filter and source it puts in front of itself. With a named store those three take their names from the repartition topic instead, but the builder draws the numbers all the same, so every later node keeps the number it would have had with generated names.

The counters are why naming matters. Add a `filter` before `flatMapValues`, and every generated name after it shifts by one. For stateless nodes nothing breaks; but an unnamed store, its changelog and its repartition topic are named the same way, and a renamed store starts empty while the old changelog is orphaned ([naming](https://kafka.apache.org/44/streams/developer-guide/dsl-topology-naming/)). `ensure.explicit.internal.resource.naming=true` makes an application refuse to start while any internal topic or store has a generated name.

## The application id, everywhere

`application.id` is the group, the topic prefix and the state directory:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group streams-wc | awk 'NF {print $2, $3, $4, $5, $6}'
TOPIC PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG
lines 0 1 1 0
lines 1 1 1 0
streams-wc-counts-store-repartition 0 5 5 0
streams-wc-counts-store-repartition 1 1 1 0
```

- **`awk 'NF {print $2, $3, $4, $5, $6}'`** skips the blank line the tool prints first and keeps the columns from the topic to the lag; the consumer and client ids after them are long.
- The group reads **two topics**: `lines`, the input, for sub-topology 0, and the repartition topic for sub-topology 1. Lag on the repartition topic is lag inside the application, between its two halves.
- One line per partition went in; six words went through the repartition topic, split between its partitions by word: five to partition 0 (`red` three times among them, since one word always hashes to one partition) and one to partition 1. Another set of words would split differently.

```console runnable
$ ls ~/lab/streams/state/streams-wc
0_0  0_1  1_0  1_1  kafka-streams-process-metadata
```

Four task directories, all in this one instance: `1_0` and `1_1` hold the count's store, and `0_0` and `0_1`, the stateless tasks, are empty. `ls` hides the `.lock` file the second lesson showed.

## Two instances

A second instance is the same program started again. It needs its own `state.dir`: two instances on one machine cannot share one, because the directory holds the instance's process id and the running instance locks it (the `.lock` file), so a second one on the same directory fails to start. The properties file gives it one:

```console runnable
$ printf 'state.dir=%s/lab/streams/state-b\n' "$HOME" > ~/lab/streams/b.properties

$ cat ~/lab/streams/b.properties
state.dir=/home/learner/lab/streams/state-b

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" WordCount ~/lab/streams/b.properties > ~/lab/streams/b.log 2>&1 &

$ i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group streams-wc --state 2>/dev/null | grep -Eq 'Stable +2 *$' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
```

- **`printf 'state.dir=%s/...' "$HOME"`** writes the path with `$HOME` filled in, because a properties file has no variables.
- The loop waits until the group's state is `Stable` with 2 members, and gives up after 60 tries so a group that never settles cannot hang the lab: `--state` prints the group, its coordinator, the assignment strategy, the state and the member count, and `grep -Eq 'Stable +2 *$'` looks for `Stable` followed by `2` at the end of the line.

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group streams-wc --members --verbose

GROUP           CONSUMER-ID                                                                                                  HOST            CLIENT-ID                                                               #PARTITIONS     CURRENT-EPOCH   CURRENT-ASSIGNMENT                            TARGET-EPOCH    TARGET-ASSIGNMENT   
streams-wc      streams-wc-1ada3b5b-8f13-4588-b06d-9f3c52592093-StreamThread-1-consumer-753ea3ab-0dae-41ec-aec6-3e837da65be4 /127.0.0.1      streams-wc-1ada3b5b-8f13-4588-b06d-9f3c52592093-StreamThread-1-consumer 2               -               lines:1;streams-wc-counts-store-repartition:1 -               -                   
streams-wc      streams-wc-c018964b-483a-40e9-9dbf-3a4c91e3565a-StreamThread-1-consumer-7198c8be-015e-4f65-9b7e-4d77a8a92a21 /127.0.0.1      streams-wc-c018964b-483a-40e9-9dbf-3a4c91e3565a-StreamThread-1-consumer 2               -               lines:0;streams-wc-counts-store-repartition:0 -               -                   
```

Each instance owns one partition of each topic: one task of each sub-topology. Here one has `lines:1` and the repartition topic's partition 1, tasks `0_1` and `1_1`, and the other the two partitions 0; which instance gets which is the assignor's choice. `--verbose` adds the epoch and target columns, which only groups on the consumer protocol fill in; for a classic group they show `-`. The **assignor** that decides this is Streams' own, `StreamsPartitionAssignor`, which Streams sets in place of the consumer's ([configuration](https://kafka.apache.org/44/streams/developer-guide/config-streams/)). It spreads stateful tasks evenly, and prefers to give a task to the instance that already holds its state.

The instance that gave up a stateful task did not lose anything: the new owner restored the store from the changelog before processing. With **`num.standby.replicas`** (default 0, recommended 1), each stateful task would also have a standby copy on another instance, kept up to date from the changelog, so a failover would not wait for a restore ([architecture](https://kafka.apache.org/44/streams/architecture/)).

Now stop the first instance. Its command line ends with `WordCount`, the second's with the properties file, so a `$` at the end of the pattern picks the first only:

```console runnable
$ pkill -f 'streams/out WordCount$'

$ i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group streams-wc --state 2>/dev/null | grep -Eq 'Stable +1 *$' || [ $i -ge 120 ]; do i=$((i+1)); sleep 1; done

$ echo 'blue blue' | kcat -b localhost:9092 -P -t lines -p 0

$ i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic word-counts | cut -d: -f3)" = 8 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic word-counts --partition 0 --offset 6 --max-messages 2 --timeout-ms 20000 --formatter-property print.key=true --formatter-property value.deserializer=org.apache.kafka.common.serialization.LongDeserializer 2>/dev/null
blue	2
blue	3
```

- The wait is long, up to two minutes (it gives up after 120 tries, so a group that never settles cannot hang the lab), and that is the lesson. On the classic group protocol a closing Streams instance **does not leave the group**: "the consumer remains in the group on close", so that an instance restarted quickly gets its tasks back without a rebalance ([upgrade guide](https://kafka.apache.org/44/streams/upgrade-guide/)). The group notices it has gone only when its session times out (`session.timeout.ms`, 45 seconds by default), and then rebalances to one member, which now owns all four tasks. Until then, the first instance's tasks are processed by nobody.
- Since Kafka 4.2, `streams.close(...)` with a `CloseOptions` whose membership operation is `LEAVE_GROUP` forces a leave (KIP-1153); the streams group protocol below leaves on close by default.
- The survivor now owns all four tasks, so it processes the new line on partition 0 whichever instance owned that partition before, and `blue` goes from 1 to 2 and 3. The count continued from the state the first instance had built: the only instance that ever counted `blue` before was the first, so the survivor restored that store from the changelog when it took the task over, at its own start or at this rebalance.
- **`--partition 0 --offset 6`** makes the console consumer read one partition from a given offset, here the two new updates only.

Stop the second instance too. Its process ends at once, but the group keeps it as a member until its session times out, so wait for the group to be empty:

```console runnable
$ pkill -f 'streams/out WordCount'; i=0; while pgrep -f 'streams/out WordCount' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done

$ i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group streams-wc --state 2>/dev/null | grep -Eq 'Empty +0 *$' || [ $i -ge 120 ]; do i=$((i+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group streams-wc --state | awk 'NF {print $(NF-1), $NF}'

Consumer group 'streams-wc' has no active members.
STATE #MEMBERS
Empty 0
```

The blank line and `Consumer group 'streams-wc' has no active members.` are the tool's notice for an empty group. It writes them to standard error, so they skip the `awk`; the heading and the state, the last two columns of standard output, come through it.

## Resetting an application

To reprocess the input from the start, after fixing a bug in the program, the committed offsets have to go back, and the state built from the old run has to go: otherwise the new run would count on top of the old counts. **`kafka-streams-application-reset.sh`** does the Kafka half ([reset tool](https://kafka.apache.org/44/streams/developer-guide/app-reset-tool/)):

- it resets the group's offsets on the **input topics** you name, to the beginning by default;
- it **deletes the internal topics**, the repartition and changelog topics, which also deletes the group's offsets on them.

It does **not** reset the output topics, which downstream consumers may be reading, and it does **not** touch the local state directories, which live on the machines where the instances ran. And "all instances of your application must be stopped": the group must be empty.

Try it with `--dry-run` first, as the docs advise, since the real run "makes irreversible changes":

```console runnable
$ kafka-streams-application-reset.sh --bootstrap-server localhost:9092 --application-id streams-wc --input-topics lines --dry-run
----Dry run displays the actions which will be performed when running Streams Reset Tool----
Reset-offsets for input topics [lines]
Following input topics offsets will be reset to (for consumer group streams-wc)
Topic: lines Partition: 0 Offset: 0
Topic: lines Partition: 1 Offset: 0
Done.
Deleting inferred internal topics [streams-wc-counts-store-repartition, streams-wc-counts-store-changelog]
Done.

$ kafka-streams-application-reset.sh --bootstrap-server localhost:9092 --application-id streams-wc --input-topics lines
Reset-offsets for input topics [lines]
Following input topics offsets will be reset to (for consumer group streams-wc)
Topic: lines Partition: 0 Offset: 0
Topic: lines Partition: 1 Offset: 0
Done.
Deleting inferred internal topics [streams-wc-counts-store-repartition, streams-wc-counts-store-changelog]
Done.
```

The two runs print the same plan; only the dry run's first line says that nothing was done.

- **`--application-id streams-wc`**: the application, and so the group and the topic prefix.
- **`--input-topics lines`**: the topics whose offsets to reset. `--to-earliest` is the default; `--to-offset`, `--to-datetime`, `--by-duration`, `--shift-by`, `--to-latest` and `--from-file` pick another position, one per run.
- **`Deleting inferred internal topics`**: the tool found the internal topics by the application's prefix and the `-changelog` and `-repartition` suffixes. `--internal-topics` would name them yourself.
- `--force` removes members still in the group, such as the ones a closed instance leaves behind until its session times out; it is not a way to reset a running application.

Then the local state, on every machine an instance ran on. `KafkaStreams#cleanUp()`, called before `start()`, deletes the application's local state (it may leave the directory itself with its metadata files); with no such call in the program, delete the directories:

```console runnable
$ rm -rf ~/lab/streams/state/streams-wc ~/lab/streams/state-b/streams-wc

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group streams-wc 2>/dev/null | awk '$1 == "streams-wc" {print $2, $3, $4}'
lines 0 0
lines 1 0

$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -c '^streams-wc-'
0
```

The group's offsets on `lines` are 0, and its internal topics are gone. Start the application again and it counts the three lines from scratch:

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" WordCount > ~/lab/streams/a.log 2>&1 &

$ i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic word-counts | cut -d: -f3)" = 16 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic word-counts --partition 0 --offset 8 --max-messages 8 --timeout-ms 20000 --formatter-property print.key=true --formatter-property value.deserializer=org.apache.kafka.common.serialization.LongDeserializer 2>/dev/null | awk -F'\t' '{print; c[$1] = $2} END {for (w in c) print "latest", w, c[w]}'
red	1
red	2
yellow	1
red	3
blue	1
blue	2
blue	3
green	1
latest yellow 1
latest blue 3
latest red 3
latest green 1
```

Eight more updates, recounted from 1, ending at the same counts; the `awk` prints each record and then the latest value per word. The order of the updates depends on how the tasks happened to interleave, and `awk`'s `for (w in c)` prints the latest values in no set order, so both can differ on your run. `word-counts` now holds both runs, 16 records: the reset did not touch it. Read as a table, the latest per key, it is right; a consumer reading it as a stream of events would see every count twice. When that matters, write the new run to a new output topic, or delete and recreate the old one while nothing reads it.

Stop it before the next part:

```console runnable
$ pkill -f 'streams/out WordCount'; i=0; while pgrep -f 'streams/out WordCount' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
```

## The streams group protocol

So far the application has been a **classic consumer group**: its members join, one of them, the group leader, runs `StreamsPartitionAssignor` on the client, and the broker passes the result around. [[rebalancing]] described what that costs: every change stops the group for a round trip of joins and syncs.

KIP-1071 gives Kafka Streams its own group type, a **streams group**, on the same idea as the consumer protocol of KIP-848: the broker's group coordinator computes the assignment of tasks, continuously, and each member learns its part on its next heartbeat ([streams rebalance protocol](https://kafka.apache.org/44/streams/developer-guide/streams-rebalance-protocol/)). It is generally available for a core set of features since 4.2, and "enabled by default on new clusters starting with Apache Kafka 4.2", which includes the course's node. An application opts in with **`group.protocol=streams`** (the default is `classic`).

Its limits in this version, from the same page: no warm-up tasks, no regular-expression subscriptions, no rack-aware or high-availability assignor built in (the broker's default assignor is `sticky`, set by `group.streams.assignors`), significant topology changes need a new group, and an application cannot move from a classic group to a streams group while it runs.

That last point is why the demo uses a new `application.id`. Run the program as `streams-wc2` on the new protocol:

```console runnable
$ printf 'application.id=streams-wc2\ngroup.protocol=streams\n' > ~/lab/streams/v2.properties

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" WordCount ~/lab/streams/v2.properties > ~/lab/streams/v2.log 2>&1 &

$ i=0; until kafka-groups.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -q '^streams-wc2 ' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kafka-groups.sh --bootstrap-server localhost:9092 --list
GROUP                TYPE                 PROTOCOL            
streams-wc           Classic              consumer             
streams-wc2          Streams              streams              
```

`kafka-groups.sh` lists every kind of group: the old application is a `Classic` group of protocol type `consumer`, the new one a `Streams` group of protocol `streams`. No console consumer shows up: the ones in this lesson read with `--partition` and commit no offsets, so they leave no group behind. A streams group is not a consumer group, so `kafka-consumer-groups.sh` does not manage it; **`kafka-streams-groups.sh`** does ([kafka-streams-groups.sh](https://kafka.apache.org/44/streams/developer-guide/kafka-streams-group-sh/)):

```console runnable
$ kafka-streams-groups.sh --bootstrap-server localhost:9092 --list
streams-wc2

$ kafka-streams-groups.sh --bootstrap-server localhost:9092 --describe --group streams-wc2 --state
GROUP           COORDINATOR (ID)          ASSIGNOR        STATE                     #MEMBERS
streams-wc2     localhost:9092 (1)        sticky          Stable                    1

$ kafka-streams-groups.sh --bootstrap-server localhost:9092 --describe --group streams-wc2 --members
GROUP           MEMBER                 PROCESS                              CLIENT-ID                                                                ASSIGNMENTS
streams-wc2     _yQ3Voy9Ru62D6cJr7weIw 6e2fd255-926f-4fc5-91bb-1c04c688737d streams-wc2-6e2fd255-926f-4fc5-91bb-1c04c688737d-StreamThread-1-consumer ACTIVE: 0:[0,1]; 1:[0,1]; 
```

- **`--list`** names the streams groups only.
- **`--describe --state`** shows the group's coordinator (the node `localhost:9092`, id 1), its assignor, `sticky`, the broker's default, its state and its member count. With `--verbose` it adds the group's **epochs**: the group epoch counts changes to the group (members, topology), the target assignment epoch the assignment the coordinator has computed for it.
- **`--describe --members`** shows each member: its member id, its **process** (the instance's process id, the same UUID as in its client id) and its tasks. `ACTIVE: 0:[0,1]; 1:[0,1];` reads as sub-topology, then partitions: active tasks of sub-topology 0 on partitions 0 and 1, and of sub-topology 1 on partitions 0 and 1. Standby and warm-up tasks would follow as `STANDBY:` and `WARMUP:`. The coordinator assigns **tasks**, not partitions: it knows the topology, which the members send when they join. `--verbose` adds the member's epochs, its protocol and its target assignment.
- **`--describe --offsets`** shows the offsets and lag on the input and repartition topics, and **`--topology`** prints the topology the members sent. That is new in 4.4 and needs the broker setting `group.streams.topology.description.plugin.class`, which is unset by default; without it the tool prints `No topology description is stored for streams group 'streams-wc2'.` and exits with an error ([topology description plugin](https://kafka.apache.org/44/streams/developer-guide/topology-description-plugin/)).

The reset of a streams group is in this tool too. The reset tool's own page says so: with the streams rebalance protocol, use the streams groups tool instead ([reset tool](https://kafka.apache.org/44/streams/developer-guide/app-reset-tool/)). Stop the instance and look at what a reset would do. A dynamic member of a streams group leaves the group when it closes ([upgrade guide](https://kafka.apache.org/44/streams/upgrade-guide/)), so this time there is no wait for a session timeout:

```console runnable
$ pkill -f 'streams/out WordCount'; i=0; while pgrep -f 'streams/out WordCount' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done

$ kafka-streams-groups.sh --bootstrap-server localhost:9092 --group streams-wc2 --reset-offsets --all-input-topics --to-earliest --dry-run

GROUP                          TOPIC                          PARTITION  NEW-OFFSET     
streams-wc2                    lines                          0          0              
streams-wc2                    lines                          1          0              
```

The dry run works at once, and that shows the member has left: the tool refuses a reset, dry run included, while the group is in any state but `Empty` or `Dead`. Both partitions of `lines`, the group's one input topic, would go back to offset 0.

- **`--reset-offsets`** with one position (`--to-earliest`, `--to-latest`, `--to-current`, `--to-offset`, `--shift-by`, `--to-datetime`, `--by-duration`, `--from-file`) and a scope (`--all-input-topics`, or `--input-topic` per topic), like `kafka-consumer-groups.sh`.
- **`--dry-run`** shows, **`--execute`** does it. With `--execute`, **`--delete-all-internal-topics`** (or `--delete-internal-topic NAME`) also removes the changelog and repartition topics, the other half of what `kafka-streams-application-reset.sh` does.
- **`--delete --group streams-wc2`** deletes the group itself, and with `--delete-all-internal-topics` its topics too. `--delete-offsets` removes offsets for some input topics only.

The local state is still yours to delete, as before.

## Processing guarantees

`processing.guarantee` decides what a failure can do to the output ([configuration](https://kafka.apache.org/44/streams/developer-guide/config-streams/)):

- **`at_least_once`**, the default. Offsets are committed every `commit.interval.ms` (30 s by default) after the output has been sent. A crash between the two reprocesses the records since the last commit: the output and the changelogs may get some records twice. For WordCount that means a count can be updated twice for one word, and so be too high.
- **`exactly_once_v2`**. Each task's output, its changelog writes and its input offsets are committed in one Kafka transaction ([[transactions-and-exactly-once]]), so after a crash either all of a batch's effects are there or none are. It needs brokers 2.5 or newer, sets the commit interval to 100 ms, makes the consumers read with `isolation.level=read_committed`, and turns on idempotence. Consumers of the output must read committed too, or they see aborted records.

`exactly_once` and `exactly_once_beta`, the older values, were deprecated in 3.0 and are gone: the setting's own entry lists only `at_least_once` and `exactly_once_v2`, and an old example that sets one of the others fails with a configuration error. Exactly-once covers what happens inside Kafka; a side effect in `peek` or `foreach`, an HTTP call, a database write, is outside the transaction. [[streams-state-and-windows]] turns it on and breaks an instance to show the difference.

```mistakes
- **Two instances on one machine sharing a `state.dir`.** The first holds the directory's lock, and the second fails to start; give each its own.
- **Running the reset tool while an instance runs.** The group must be empty; stop every instance first.
- **Resetting the offsets and forgetting the local state.** The restarted application counts on top of the old store; delete the state directories or call `cleanUp()`.
- **Expecting the reset to clear the output topic.** It does not; downstream sees the reprocessed records as new ones.
- **Switching an existing application to `group.protocol=streams` while it runs.** Online migration between the protocols is not supported in this version.
- **Using `kafka-consumer-groups.sh` on a streams group.** It is another group type; use `kafka-streams-groups.sh`, and `kafka-groups.sh --list` to see types.
- **Leaving stores and repartition topics unnamed in an application you will change.** Generated names shift, and state is orphaned.
```

## How others do it

Stream processing, in the sense of this module (a program that reads a log, keeps state, regroups by key and writes results back), is something Kafka does with a library that runs beside it. Most other platforms have no such library: they store and deliver messages, and processing is your application's loop or a separate engine.

| Platform | What processes the data | Shape |
| --- | --- | --- |
| Kafka | Kafka Streams in your program; or Flink, Spark, ksqlDB beside it ([[stream-processing-landscape]]) | library, state in local stores backed by changelog topics |
| RabbitMQ | no processing layer; RabbitMQ streams are logs for fan-out, replay, throughput and large backlogs, read by clients ([streams](https://www.rabbitmq.com/docs/streams)) | your consumer loop; super streams with single active consumer for ordered, partitioned reads |
| NATS JetStream | no processing layer; streams, consumers and a key-value store ([JetStream](https://docs.nats.io/nats-concepts/jetstream)) | your consumer loop, state in the KV store if you like |
| Redpanda | Kafka API, so a Kafka Streams program connects to it as a client; in the broker, data transforms in WebAssembly: "only single record transforms are supported", at-least-once, up to eight outputs, and for aggregations and joins it points to Redpanda Connect or Flink (vendor docs, [data transforms](https://docs.redpanda.com/current/develop/data-transforms/how-transforms-work/)) | stateless steps in the broker; stateful work elsewhere |
| Pulsar | Pulsar Functions: functions that "perform simple computations on messages before routing", in Java, Python or Go, with state in BookKeeper if configured ([functions](https://pulsar.apache.org/docs/next/functions-overview/)) | lightweight per-message compute run by Pulsar |
| Redis Streams | no processing layer; an append-only log whose consumer groups read and acknowledge entries, and your code keeps state, often in Redis itself ([Redis Streams](https://redis.io/docs/latest/develop/data-types/streams/)) | your consumer loop |
| Amazon Kinesis | Amazon Managed Service for Apache Flink, which runs Flink jobs in Java, Scala, Python or SQL ([AWS](https://docs.aws.amazon.com/managed-flink/latest/java/what-is.html)) | a managed engine beside the stream |
| Google Pub/Sub | Dataflow, "unified stream and batch data processing at scale", running Apache Beam pipelines ([Dataflow](https://docs.cloud.google.com/dataflow/docs/overview)) | a managed engine beside the topic |
| Azure Event Hubs | Kafka Streams against its Kafka endpoint, in public preview on the Premium and Dedicated tiers only, with topics switched to `CreateTime`, limits on compaction and retention, and no delete-records call on topics kept for ever, the call Streams purges its repartition topics with ([Event Hubs](https://learn.microsoft.com/en-us/azure/event-hubs/apache-kafka-streams)) | the library, on a Kafka-compatible service with caveats |

What the comparison says about Kafka Streams:

- It needs nothing but Kafka, because it keeps its state, its intermediate data and its offsets in Kafka topics. That is also why it runs only against Kafka or a service that implements enough of Kafka (transactions, compaction, the admin calls for internal topics); Event Hubs' list of required changes shows how much it relies on.
- A broker-side transform (Redpanda) or a function runtime (Pulsar) is closer to a `filter` and `mapValues` running in the platform; the stateful half of this module (counts, tables, joins) is what they leave to a real stream processor.
- The cloud streams pair with a managed engine, Flink or Beam, which is a cluster someone else runs: more capable for large windows and SQL, more moving parts and cost.

**When you would pick it:** Kafka Streams when the data is already in Kafka, the team writes JVM code, and the processing (filtering, enriching, counting, joining by key) should ship as an ordinary service; a consumer loop when the step is stateless and small; Flink or a managed engine when the job is large, needs SQL, or reads from more than Kafka; a broker transform or a Pulsar Function for a stateless per-record step close to the data.

## Practice

```quiz
id: to-subtopology
question: Why does WordCount's description show two sub-topologies?
options:
  - One per input partition
  - One per thread
  - text: The repartition topic cuts the graph in two; each part is connected without going through Kafka
    correct: true
  - One for the store and one for the output
explain: Each sub-topology has its own tasks, one per partition of the topics it reads.
```

```quiz
id: to-names
question: Why name stores and repartition topics with Materialized and Grouped instead of using generated names?
options:
  - Generated names are too long for Kafka
  - text: Generated names follow the operator's position, so changing the topology renames them and orphans their state
    correct: true
  - Named stores are faster
  - Unnamed stores have no changelog
explain: ensure.explicit.internal.resource.naming=true refuses to start while any generated name remains.
```

```quiz
id: to-reset-scope
question: What does `kafka-streams-application-reset.sh --application-id app --input-topics in` do? Choose all that apply.
options:
  - text: Resets the group's offsets on `in` to the beginning
    correct: true
  - text: Deletes the application's repartition and changelog topics
    correct: true
  - Deletes the output topics
  - Deletes the local state directories on every machine
explain: Output topics and local state are left alone; delete the state or call cleanUp().
```

```quiz
id: to-two-instances
question: Two instances of one application run on the same machine. What must differ between them?
options:
  - The application.id
  - The bootstrap.servers
  - text: The state.dir
    correct: true
  - Nothing
explain: The state directory holds the instance's process id, and the running instance locks it. A different application.id would make it a different application.
```

```quiz
id: to-streams-tool
question: An application runs with `group.protocol=streams`. Which tool resets its offsets?
options:
  - "`kafka-consumer-groups.sh --reset-offsets`"
  - text: "`kafka-streams-groups.sh --reset-offsets`"
    correct: true
  - "`kafka-share-groups.sh --reset-offsets`"
  - None; streams groups cannot be reset
explain: A streams group is its own group type; the reset tool's page points there for the streams protocol.
```

```quiz
id: to-eos
question: What does `processing.guarantee=exactly_once_v2` add over the default?
options:
  - It makes side effects in `foreach` happen once
  - text: Each task's output, changelog writes and input offsets commit in one Kafka transaction
    correct: true
  - It turns off the record cache
  - It needs a ZooKeeper ensemble
explain: Effects outside Kafka are outside the transaction.
```

```task
id: to-reset
title: Reset an application
goal: |
  The application `streams-wc`, this lesson's WordCount (already in `~/lab/streams`, compiled), has processed the topic `lines` and is stopped. Reset it so that its next start reprocesses `lines` from the beginning with empty state: its offsets on `lines` back to the beginning, its internal topics deleted, and its local state under `~/lab/streams/state` deleted. Do not start it again.
folder: /home/learner/lab/streams
setup: |
  @include shared/streams.sh
  @include shared/wordcount.sh
  stop_app WordCount
  write_wordcount
  # a run of the application leaves a new log and new state files, so a second setup keeps what the
  # first left when it is all still there: streams-wc stopped, both records of lines processed, its
  # two internal topics, six counts in word-counts and its local state
  processed() {
    [ -d /home/learner/lab/streams/state/streams-wc ] || return 1
    [ "$($kbin/kafka-get-offsets.sh --bootstrap-server $b --topic lines 2>/dev/null | sort | tr '\n' ' ')" = "lines:0:1 lines:1:1 " ] || return 1
    [ "$($kbin/kafka-get-offsets.sh --bootstrap-server $b --topic word-counts 2>/dev/null | awk -F: '{s += $3} END {print s + 0}')" = 6 ] || return 1
    [ "$($kbin/kafka-topics.sh --bootstrap-server $b --list 2>/dev/null | grep -c '^streams-wc-')" = 2 ] || return 1
    [ "$($kbin/kafka-consumer-groups.sh --bootstrap-server $b --describe --group streams-wc 2>/dev/null | awk '$2 == "lines" {print $3 ":" $4}' | sort | tr '\n' ' ')" = "0:1 1:1 " ] || return 1
    $kbin/kafka-consumer-groups.sh --bootstrap-server $b --describe --group streams-wc --state 2>/dev/null | grep -Eq 'Empty +0 *$'
  }
  if ! processed; then
    drop_app streams-wc
    fresh_topic lines 2
    fresh_topic word-counts 1 --config cleanup.policy=compact
    echo 'red green blue' | kcat -b localhost:9092 -P -t lines -p 0 2>/dev/null
    echo 'red red yellow' | kcat -b localhost:9092 -P -t lines -p 1 2>/dev/null
    java -Xmx128m -cp "/opt/kafka/libs/*:/home/learner/lab/streams/out" WordCount > /home/learner/lab/streams/a.log 2>&1 &
    wait_end_offset word-counts 6
    n=0
    until [ "$($kbin/kafka-consumer-groups.sh --bootstrap-server $b --describe --group streams-wc 2>/dev/null | awk '$2 == "lines" {s += $4} END {print s + 0}')" = 2 ]; do
      n=$((n+1)); [ "$n" -ge 60 ] && break
      sleep 1
    done
    stop_app WordCount
    n=0
    until $kbin/kafka-consumer-groups.sh --bootstrap-server $b --describe --group streams-wc --state 2>/dev/null | grep -Eq 'Empty +0 *$'; do
      n=$((n+1)); [ "$n" -ge 120 ] && break
      sleep 1
    done
  fi
hints:
  - "`kafka-streams-application-reset.sh --bootstrap-server localhost:9092 --application-id streams-wc --input-topics lines`; try `--dry-run` first."
  - "The tool leaves local state alone: `rm -rf ~/lab/streams/state/streams-wc`."
checks:
  - name: the group's offsets on both partitions of lines are 0
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group streams-wc 2>/dev/null | awk '$2 == "lines" {print $3, $4}' | sort
    expect: |
      0 0
      1 0
  - name: the application's internal topics are gone
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -c '^streams-wc-'
    expect: "0"
    within: 60
  - name: its local state is gone
    run: test -e /home/learner/lab/streams/state/streams-wc && echo present || echo gone
    expect: gone
solution: |
  kafka-streams-application-reset.sh --bootstrap-server localhost:9092 --application-id streams-wc --input-topics lines --dry-run
  kafka-streams-application-reset.sh --bootstrap-server localhost:9092 --application-id streams-wc --input-topics lines
  rm -rf ~/lab/streams/state/streams-wc
```

```task
id: to-streams-group
title: Run on the streams group protocol
goal: |
  This lesson's WordCount is in `~/lab/streams`, compiled. Run it as a new application, `lab-wc-streams`, on the streams group protocol, without changing the program: give it a properties file `~/lab/streams/streams.properties`. Let it process `lines`, so that it creates its internal topics, then stop it.
folder: /home/learner/lab/streams
setup: |
  @include shared/streams.sh
  @include shared/wordcount.sh
  stop_app WordCount
  drop_app lab-wc-streams
  rm -f /home/learner/lab/streams/streams.properties
  fresh_topic lines 2
  fresh_topic word-counts 1 --config cleanup.policy=compact
  write_wordcount
  echo 'red green blue' | kcat -b localhost:9092 -P -t lines -p 0 2>/dev/null
  echo 'red red yellow' | kcat -b localhost:9092 -P -t lines -p 1 2>/dev/null
hints:
  - "Two lines: `application.id=lab-wc-streams` and `group.protocol=streams`."
  - "Pass the file as the program's argument: `java -Xmx128m -cp \"/opt/kafka/libs/*:$HOME/lab/streams/out\" WordCount ~/lab/streams/streams.properties > ~/lab/streams/s.log 2>&1 &`."
  - "Wait until `word-counts` ends at offset 6, then `pkill -f 'streams/out WordCount'`."
checks:
  - name: lab-wc-streams is a streams group
    run: kafka-groups.sh --bootstrap-server localhost:9092 --list 2>/dev/null | awk '$1 == "lab-wc-streams" {print $2}'
    expect: Streams
    within: 60
  - name: kafka-streams-groups.sh lists it
    run: kafka-streams-groups.sh --bootstrap-server localhost:9092 --list 2>/dev/null | awk '{print $1}' | grep -x lab-wc-streams
    expect: lab-wc-streams
  - name: the application created its changelog and repartition topics
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep '^lab-wc-streams-'
    expect: |
      lab-wc-streams-counts-store-changelog
      lab-wc-streams-counts-store-repartition
    within: 60
solution: |
  printf 'application.id=lab-wc-streams\ngroup.protocol=streams\n' > ~/lab/streams/streams.properties
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" WordCount ~/lab/streams/streams.properties > ~/lab/streams/s.log 2>&1 &
  i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic word-counts | cut -d: -f3)" = 6 ] || [ $i -ge 90 ]; do i=$((i+1)); sleep 1; done
  pkill -f 'streams/out WordCount'
  i=0; while pgrep -f 'streams/out WordCount' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
```
