---
id: what-kafka-streams-is
title: What Kafka Streams is
summary: "Kafka Streams is a Java library, not a cluster: your program reads topics, runs each record through a processor topology and writes topics, and Kafka itself keeps its offsets, its intermediate data and the backups of its state. Learn the parts (topology, KStream and KTable, tasks, state stores), set them against a hand-written consumer loop, then write, compile and run a first Streams program with javac against the jars Kafka ships."
minutes: 35
objectives:
  - Say what Kafka Streams is and what it is not, and where its state, offsets and intermediate data live
  - Name the parts of a processor topology (source, processors, sink) and read a record's path through one
  - Explain the stream-table duality and how KStream and KTable model it
  - Compare a Streams application with a consumer-producer loop and list what the library adds
  - Write, compile and run a Streams program from a single Java file, feed it records and stop it cleanly
sources:
  - title: "Kafka Streams: introduction"
    url: https://kafka.apache.org/44/streams/introduction/
  - title: "Kafka Streams: core concepts"
    url: https://kafka.apache.org/44/streams/core-concepts/
  - title: "Kafka Streams: architecture"
    url: https://kafka.apache.org/44/streams/architecture/
  - title: "Writing a Streams application"
    url: https://kafka.apache.org/44/streams/developer-guide/write-streams-app/
  - title: "Configuring a Streams application"
    url: https://kafka.apache.org/44/streams/developer-guide/config-streams/
resources:
  - title: "Kafka Streams tutorial: write your own Streams applications"
    url: https://kafka.apache.org/44/streams/tutorial/
    kind: guide
    note: The project's own walk from Pipe to LineSplit to WordCount, with a Maven project instead of javac.
  - title: "KafkaStreams Javadoc (4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/KafkaStreams.html
    kind: reference
    note: The class every program in this module builds, with its states and its close options.
---

## A library, not a cluster

The project describes it in one line: "Kafka Streams is a client library for processing and analyzing data stored in Kafka" ([core concepts](https://kafka.apache.org/44/streams/core-concepts/)). Three words in that matter.

- **Client.** A Streams application is a Kafka client like the console consumer or a Connect worker: it connects to `bootstrap.servers`, joins a group, fetches records and produces records. Nothing is installed on the brokers.
- **Library.** It is a jar, `kafka-streams-4.4.0.jar`, that your program links. There is no Streams server, no job manager, no cluster to submit work to. You run your program the way you run any program: a `java` command, a container, a systemd unit. It has "no external dependencies on systems other than Apache Kafka itself" ([core concepts](https://kafka.apache.org/44/streams/core-concepts/)).
- **Data stored in Kafka.** It reads from topics and writes to topics. Data from a database or a file comes in through Connect first ([[kafka-connect]], [[change-data-capture]]).

To scale out, you start the same program again. The copies share the work the way consumers in a group share partitions, and that is no accident: the copies *are* a consumer group, named by the program's `application.id`. If one dies, the others take its partitions.

Kafka also keeps everything a Streams application would otherwise need a second system for:

| What the application needs | Where Kafka Streams keeps it |
| --- | --- |
| How far it has read | committed offsets in `__consumer_offsets`, as for any group ([[consumer-groups]]) |
| Intermediate data between steps that need a different key | **repartition topics**, which the library creates |
| Its state: counts, aggregates, tables | **state stores** on the local disk (RocksDB by default), each backed up to a compacted **changelog topic** ([[compaction-and-tables]]) |
| Exactly-once processing, if asked for | Kafka transactions ([[transactions-and-exactly-once]]) |

So the only things to run are Kafka and your program. Compare that with Apache Flink or Spark, which run as clusters of their own that read from Kafka; [[stream-processing-landscape]] sets them side by side.

## The jars on the node

The module's sandbox adds `kafka-dev`, which installs the OpenJDK 25 compiler next to the Java runtime the `kafka` add-on already has. The Streams library and everything it needs is already in Kafka's `libs` directory, because the Kafka tarball ships it:

```console runnable
$ javac -version
javac 25.0.4.1

$ ls /opt/kafka/libs | grep -E '^(kafka-streams|kafka-clients|rocksdbjni)'
kafka-clients-4.4.0.jar
kafka-streams-4.4.0.jar
kafka-streams-examples-4.4.0.jar
kafka-streams-scala_2.13-4.4.0.jar
kafka-streams-test-utils-4.4.0.jar
rocksdbjni-10.1.3.jar
```

- **`kafka-streams-4.4.0.jar`** is the library: the DSL, the runtime, the state stores.
- **`kafka-clients-4.4.0.jar`** is the producer, consumer and admin client it is built on, and the built-in serializers.
- **`rocksdbjni-10.1.3.jar`** is RocksDB 10.1.3, the embedded key-value database that backs persistent state stores, with its native libraries (Linux's among them) inside the jar.
- **`kafka-streams-examples`** holds the demos the [quickstart](https://kafka.apache.org/44/streams/quickstart/) runs, such as `WordCountDemo`; **`kafka-streams-test-utils`** is the test driver [[testing-kafka-apps]] uses; **`kafka-streams-scala`** is the Scala DSL, deprecated in 4.3 and to be removed in 5.0.

A real project pulls these from Maven Central: `org.apache.kafka:kafka-streams:4.4.0` and `org.apache.kafka:kafka-clients:4.4.0`, the two the docs list as required ([writing a Streams application](https://kafka.apache.org/44/streams/developer-guide/write-streams-app/)). Here `javac -cp '/opt/kafka/libs/*'` puts every jar in that directory on the class path, which is all a single-file program needs.

## The processor topology

A Streams program describes its work as a **processor topology**, "a graph of stream processors (nodes) that are connected by streams (edges)" ([core concepts](https://kafka.apache.org/44/streams/core-concepts/)):

- A **source processor** reads records from one or more topics and has no processor before it.
- A **stream processor** does one step to each record it receives: filter it, change its value, change its key, count it, join it, and passes zero or more records on.
- A **sink processor** writes the records it receives to a topic and has no processor after it.

A record goes through the topology **one at a time, depth first**: the source hands it to the first processor, which hands its output to the next, all the way to the sink, before the source takes the next record. There is no batch and no window unless you ask for one, so a record does not wait for others: its latency from input to output is roughly the time to fetch, process and produce it.

You build the topology in one of two ways:

- **The DSL**, `StreamsBuilder` with operations such as `filter`, `mapValues`, `groupBy`, `count` and `join`. It is the one this module and [[streams-state-and-windows]] use.
- **The Processor API**, where you write the processors yourself and wire them up, for logic the DSL does not have. The DSL's `process` and `processValues` plug a hand-written processor into a DSL topology.

## Streams and tables

The DSL has two main types, and they are the two views of the duality [[compaction-and-tables]] showed with a compacted topic:

- A **`KStream`** is a stream of independent events. Each record is a fact on its own: "order 17 was placed", "page X was viewed". Two records with the same key are two events. A `KStream` is read from a topic with `builder.stream(...)`.
- A **`KTable`** is a changelog: each record is an update to the current value for its key, and a record with a `null` value deletes the key. Two records with the same key mean the second replaced the first. A `KTable` is read with `builder.table(...)`, or produced by an aggregation such as `count()`.

"A stream can be viewed as a table, and a table can be viewed as a stream" ([core concepts](https://kafka.apache.org/44/streams/core-concepts/)): replay a stream of updates and you get a table; record every change to a table and you get a stream. The DSL turns one into the other: `KStream.toTable()` reads a stream as updates, `KTable.toStream()` emits a table's changes as a stream. Counting words, in the next lesson, is the classic case: the words are a `KStream`, the count per word is a `KTable`, and the count's changes go out to a topic as a stream again.

There is a third type, **`GlobalKTable`**, a table that every instance of the application holds in full; the fourth lesson of this module covers it.

## Tasks, threads and state

The unit of parallel work is a **task**. Streams creates one task per input partition (for a topology reading several topics, one per partition number), and "the assignment of partitions to tasks never changes" ([architecture](https://kafka.apache.org/44/streams/architecture/)). What moves between instances is whole tasks, with their state.

- A **stream thread** runs one or more tasks; `num.stream.threads` (default 1) sets how many per instance.
- An **instance** is one running copy of your program. A topic with 4 partitions gives 4 tasks: one instance with one thread runs all four, four instances run one each, and a fifth instance sits idle until another fails.
- A task that keeps state has its own **state store** in a directory under `state.dir`, named after the task. Every write to the store is also produced to the store's **changelog topic**, so if the instance is lost, the task starts on another instance and rebuilds its store from the changelog.

State therefore lives in two places: a fast local copy for the task's own reads and writes, and the durable copy in Kafka. The local disk is a cache that can be thrown away.

## Compared with a consumer loop

You could do the work of a Streams program with the clients [[consumer-groups]] and [[producer-basics]] used. A loop that upper-cases every record of one topic into another looks like this in Java, in outline:

```java
consumer.subscribe(List.of("upper-in"));
while (running) {
    for (ConsumerRecord<String, String> r : consumer.poll(Duration.ofMillis(100))) {
        producer.send(new ProducerRecord<>("upper-out", r.key(), r.value().toUpperCase()));
    }
    producer.flush();
    consumer.commitSync();
}
```

For a stateless step like this one, the loop is fine, and some teams prefer it. The difference appears as soon as the work needs more:

| The work needs | A consumer loop | Kafka Streams |
| --- | --- | --- |
| To count, sum or join | your own map, which is lost when the process dies, plus your own backup | a state store with a changelog, restored for you |
| To regroup by another key | your own intermediate topic and a second loop | `groupBy` or `selectKey` creates and reads a repartition topic |
| To scale out | a consumer group, and your own way to move state with partitions | tasks move with their state; standby replicas keep warm copies |
| Exactly-once | transactions, `sendOffsetsToTransaction`, fencing, by hand ([[transactions-and-exactly-once]]) | `processing.guarantee=exactly_once_v2` |
| Time: windows, late records | your own buckets and timers | windowed aggregations with a grace period ([[streams-state-and-windows]]) |

The cost is a framework: its own threads, its own topics in your cluster, its own rules about keys and partitions, and a Java (or Scala, or Kotlin) program. [[stream-processing-landscape]] weighs it against Flink, Spark and ksqlDB.

## A first program

The first program reads the topic `upper-in` and writes every value, upper-cased, to `upper-out`. Create the two topics, then the source file. Every file this module writes goes under `~/lab/streams`:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic upper-in --partitions 1
Created topic upper-in.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic upper-out --partitions 1
Created topic upper-out.

$ mkdir -p ~/lab/streams
```

A Streams application's input and output topics are **user topics**: they "must be created and manually managed ahead of time" ([managing topics](https://kafka.apache.org/44/streams/developer-guide/manage-topics/)). Streams creates only its internal topics. A program started before its input topic exists stops with a `MissingSourceTopicException`.

```sh runnable
cat > ~/lab/streams/Upper.java <<'EOF'
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.kstream.KStream;

import java.util.Locale;
import java.util.Properties;

public class Upper {
    public static void main(String[] args) {
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, "streams-upper");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
        props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);

        StreamsBuilder builder = new StreamsBuilder();
        KStream<String, String> lines = builder.stream("upper-in");
        lines.mapValues(line -> line.toUpperCase(Locale.ROOT)).to("upper-out");

        KafkaStreams streams = new KafkaStreams(builder.build(), props);
        Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
        streams.start();
    }
}
EOF
```

`cat > file <<'EOF'` writes everything up to the line `EOF` into the file. The quotes around `'EOF'` stop the shell from expanding anything inside, so the Java arrives as written.

Line by line:

- **The imports.** `Serdes` comes from `kafka-clients`; the rest from `kafka-streams`: `KafkaStreams` (the running application), `StreamsBuilder` (the DSL), `StreamsConfig` (the names of the settings) and `KStream`.
- **`public class Upper` with a `main` method.** The file is named after its one public class, as Java requires: `Upper.java` compiles to `Upper.class`, and `java ... Upper` runs its `main`.
- **`Properties props`** holds the configuration, the same key-value settings a client takes. The constants are the setting names: `StreamsConfig.APPLICATION_ID_CONFIG` is the string `"application.id"`.
- **`application.id = streams-upper`** is required and "must be unique within the Kafka cluster". Streams uses it as the consumer `group.id`, as the prefix of its `client.id`s and of its internal topics' names, and as the name of its directory under `state.dir` ([configuration](https://kafka.apache.org/44/streams/developer-guide/config-streams/)). Two programs with the same id are two instances of one application.
- **`bootstrap.servers = localhost:9092`** is the course's node, as for every client.
- **`default.key.serde` and `default.value.serde`** say how to turn bytes into keys and values and back. A **serde** is a serializer and a deserializer in one object; `Serdes.StringSerde` reads and writes UTF-8 strings. Their default is `null`, so without them every operation would need its serdes spelled out. The third lesson overrides them per operation.
- **`state.dir`** is where local state goes; its default is `/tmp/kafka-streams` (`${java.io.tmpdir}/kafka-streams`). `System.getProperty("user.home")` is `/home/learner`, so the lab keeps it in `~/lab/streams/state`, where a reset clears it. A program with no persistent state store, like this one, never creates the directory at all.
- **`commit.interval.ms = 1000`**: how often Streams commits its offsets (and flushes its state stores). The default is 30000, 30 seconds, under at-least-once; one second makes the lab's group show its offsets right away. Production applications usually keep the default.
- **`StreamsBuilder builder`** is the DSL. Calls on it describe the topology; nothing runs yet.
- **`builder.stream("upper-in")`** adds a source processor for the topic and returns a `KStream<String, String>`, typed by the variable it is assigned to. The records are read with the default serdes.
- **`mapValues(line -> line.toUpperCase(Locale.ROOT))`** adds a processor that replaces each value by the result of the lambda and keeps the key. `Locale.ROOT` keeps upper-casing independent of the machine's language settings.
- **`.to("upper-out")`** adds a sink processor that writes each record to the topic, with the default serdes.
- **`builder.build()`** turns the description into a `Topology`. **`new KafkaStreams(topology, props)`** creates the application, still not running.
- **The shutdown hook.** `Runtime.getRuntime().addShutdownHook(...)` registers code the JVM runs when it is asked to stop, by Ctrl-C or a `kill` (SIGTERM). `streams::close` stops the stream threads, commits the last offsets, and flushes and closes the state stores. The project recommends exactly this ([writing a Streams application](https://kafka.apache.org/44/streams/developer-guide/write-streams-app/)). `kill -9` skips it.
- **`streams.start()`** starts the stream threads and returns at once. `main` then ends, but the JVM keeps running because the stream threads are not daemon threads; it stops when the hook has closed them.

`replication.factor`, the replication factor of the internal topics Streams creates, is not set. Its default, `-1`, means "the broker's default", which on this one-node cluster is 1. On a real cluster you would set it to 3.

## Compile and run

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/Upper.java

$ ls ~/lab/streams/out
Upper.class
```

- **`-cp '/opt/kafka/libs/*'`** is the class path to compile against. A path ending in `*` means every jar in that directory; the quotes keep the shell from expanding the `*` into file names itself, which `javac` would not understand.
- **`-d ~/lab/streams/out`** writes the compiled class there, creating the directory.
- No output means it compiled. A mistake prints the file, the line and the error, and writes nothing.

Run it in the background, with everything it prints going to a log file:

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Upper > ~/lab/streams/upper.log 2>&1 &
```

- **`java ... Upper`** starts the JVM and runs `Upper`'s `main`.
- **`-Xmx128m`** caps the heap at 128 MB. The node has 2 GB for everything, and the broker already holds 256 MB; a JVM's default heap is a quarter of the machine's memory.
- **`-cp "/opt/kafka/libs/*:$HOME/lab/streams/out"`**: at run time the class path needs the jars and the directory with `Upper.class`, joined by `:`. Double quotes this time, so the shell expands `$HOME` but still not the `*`.
- **`> ~/lab/streams/upper.log 2>&1`** sends standard output and standard error to the log. **`&`** runs it in the background and gives the prompt back at once. In your terminal bash also prints a job number and a process id, such as `[1] 4242`; the capture above has none, and the numbers vary.

The program logs through Log4j 2, which is in Kafka's `libs` too. With no Log4j configuration file on the class path, Log4j falls back to printing errors only, so a healthy program leaves the log empty:

```console runnable
$ cat ~/lab/streams/upper.log
```

`cat` prints nothing: no errors, and no Log4j notice about the missing configuration either.

Now feed it two lines and read the result:

```console runnable
$ printf 'hello streams\nkafka keeps the log\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic upper-in

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic upper-out --from-beginning --max-messages 2 --timeout-ms 30000
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
HELLO STREAMS
KAFKA KEEPS THE LOG
Processed a total of 2 messages
```

- The producer reads lines from the pipe, one record per line, with no key, and prints no `>` prompts because its input is not a terminal.
- **`--max-messages 2 --timeout-ms 30000`**: stop after two records, or after 30 seconds without one. The timeout also covers the few seconds the program needs to start and join its group the first time.
- The **notice on the first line** is the console consumer's own, and not an error: the tool still uses the classic group protocol unless you set `group.protocol=consumer`, and since Kafka 4.3 a classic consumer says the new protocol is ready ([[rebalancing]] covers KIP-848). Every console consumer in this module prints it, on standard error, so the commands that end in `2>/dev/null` hide it.
- Two records in, two records out, values upper-cased.

The program is a consumer group like any other, named by its `application.id`:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group streams-upper

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID                                                                                                     HOST            CLIENT-ID
streams-upper   upper-in        0          2               2               0               streams-upper-3fdbba6b-2907-484f-a9c9-e6941c798252-StreamThread-1-consumer-7de1b4af-43ce-44a5-beb6-d780ed572067 /127.0.0.1      streams-upper-3fdbba6b-2907-484f-a9c9-e6941c798252-StreamThread-1-consumer
```

- One member, reading `upper-in` partition 0, committed at offset 2: both records done, lag 0.
- **`CLIENT-ID`** shows how Streams names its clients: the `application.id`, a random id for this instance (the **process id**, `3fdbba6b-...` here), the thread (`StreamThread-1`) and the client's role (`consumer`). Each stream thread has its own consumer and its own producer. An application with persistent state stores keeps its process id in its state directory, so a restart reuses it; this stateless one draws a new one at every start.
- **`CONSUMER-ID`** is the member id the broker gave the consumer when it joined: its client id and a random suffix. The ids differ on every run.

Stop it the way an operator would, with a signal the shutdown hook catches, and wait until it has gone:

```console runnable
$ pkill -f 'streams/out Upper'

$ i=0; while pgrep -f 'streams/out Upper' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done; pgrep -fc 'streams/out Upper'
0
```

- **`pkill -f 'streams/out Upper'`** sends SIGTERM to every process whose full command line contains that text: only this `java` command has both the class path and the class name in it.
- The loop checks once a second that the process has gone, and gives up after 30 tries, so a program that will not stop cannot hang the lab: `close()` commits and returns, and the JVM exits. `pgrep -fc` then counts what is left: 0.
- In your terminal bash also reports the finished job before a later prompt, as `[1]+  Exit 143` and the command. 143 is 128 plus 15, the number of SIGTERM: a JVM stopped by a signal exits with that status even after a clean shutdown hook. The capture leaves the line out.

Started again, the program would resume at its committed offset 2, and process only what arrived since. That is the group's committed position at work, and the last lesson of this module resets it.

```mistakes
- **Starting the program before its input topic exists.** Streams does not create user topics; the program stops with `MissingSourceTopicException`.
- **Leaving out the default serdes.** They default to `null`, and the first operation without its own serdes fails at start.
- **Leaving `state.dir` at its default on a shared machine.** It is `/tmp/kafka-streams`; two copies of one application on the machine then share one directory, and a cleaner of `/tmp` deletes state. The lab keeps it under `~/lab`.
- **Reusing an `application.id` for a different program.** The two join the same group, split the partitions, and resume from each other's offsets.
- **Stopping with `kill -9`.** The shutdown hook never runs: no final commit and no flush of the state stores, so the next start reprocesses everything since the last commit.
- **Expecting a Streams cluster to deploy to.** There is none: you run and scale the program yourself.
```

## Practice

```quiz
id: wk-library
question: What do you install on the Kafka brokers to run a Kafka Streams application?
options:
  - The Streams server, one per broker
  - A Streams plugin in the broker's plugin path
  - text: Nothing; the application is a client program that links the kafka-streams library
    correct: true
  - A separate Streams cluster beside Kafka
explain: Streams runs inside your program. Kafka keeps its offsets, internal topics and changelogs.
```

```quiz
id: wk-state
question: Where does a Streams application keep the state of a count?
options:
  - Only in memory, lost on restart
  - Only in a topic, read on every update
  - text: In a local state store under state.dir, backed by a compacted changelog topic in Kafka
    correct: true
  - In the broker's metadata log
explain: The local store is fast; the changelog makes it durable and lets another instance rebuild it.
```

```quiz
id: wk-duality
question: A topic holds the records `(alice, 3)` then `(alice, 5)`. Read as a KTable, what does it say about alice?
options:
  - Alice has 8
  - Alice has 3 and 5, two separate facts
  - text: Alice's current value is 5; the second record replaced the first
    correct: true
  - Nothing until a tombstone arrives
explain: A KTable reads each record as an update for its key. Read as a KStream, the same topic is two events.
```

```quiz
id: wk-appid
question: Which of these does Kafka Streams derive from `application.id`? Choose all that apply.
options:
  - text: The consumer group id
    correct: true
  - text: The prefix of its internal topics' names
    correct: true
  - text: The name of its directory under state.dir
    correct: true
  - The broker it connects to
explain: That is why the id must be unique in the cluster, and why two programs with one id are one application.
```

```quiz
id: wk-tasks
question: The input topic has 4 partitions and you start 6 instances of the application. What happens?
options:
  - Each instance gets two thirds of a partition
  - Streams adds 2 partitions to the topic
  - text: There are 4 tasks; 4 instances run one each and 2 stay idle until another fails
    correct: true
  - The last 2 instances fail to start
explain: Tasks follow input partitions, and the assignment of partitions to tasks never changes.
```

```quiz
id: wk-start
question: In the lesson's program, `streams.start()` returns and `main` ends. Why does the program keep running?
options:
  - "`start()` blocks until a signal arrives"
  - text: The stream threads it started are not daemon threads, so the JVM waits for them
    correct: true
  - The shutdown hook keeps it alive
  - Java programs never end on their own
explain: The shutdown hook runs on SIGTERM and closes them, and then the JVM exits.
```

```task
id: wk-reverse
title: A program of your own
goal: |
  Write a Kafka Streams program `Reverse` in `~/lab/streams/Reverse.java`, with `application.id` `lab-reverse`, that reads the topic `reverse-in` and writes every value spelled backwards to `reverse-out`, keeping the key. Set its `state.dir` to `~/lab/streams/state`, as `Upper` does.

  Compile it into `~/lab/streams/out`, run it in the background, send the three lines `one`, `two` and `three` to `reverse-in`, wait until they have been processed, and stop it with a signal so it closes cleanly. The setup creates both topics.
folder: /home/learner/lab/streams
setup: |
  @include shared/streams.sh
  stop_app Reverse
  drop_app lab-reverse
  fresh_topic reverse-in 1
  fresh_topic reverse-out 1
  mkdir -p /home/learner/lab/streams
hints:
  - "Start from `Upper.java`: change the class name, the `application.id`, the topics and the lambda to `line -> new StringBuilder(line).reverse().toString()`."
  - "`javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/Reverse.java`, then `java -Xmx128m -cp \"/opt/kafka/libs/*:$HOME/lab/streams/out\" Reverse > ~/lab/streams/reverse.log 2>&1 &`."
  - "`printf 'one\\ntwo\\nthree\\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic reverse-in`, then read `reverse-out` with `--max-messages 3 --timeout-ms 30000` before `pkill -f 'streams/out Reverse'`."
checks:
  - name: reverse-out holds the three values spelled backwards
    run: kcat -b localhost:9092 -C -t reverse-out -o beginning -e -q -f '%s\n' 2>/dev/null
    expect: |
      eno
      owt
      eerht
    within: 60
  - name: the group lab-reverse committed all three input records
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group lab-reverse 2>/dev/null | awk '$2 == "reverse-in" {print $4}'
    expect: "3"
    within: 60
  - name: Reverse has stopped
    run: pgrep -f '[s]treams/out Reverse' >/dev/null && echo running || echo stopped
    expect: stopped
    within: 60
solution: |
  cat > ~/lab/streams/Reverse.java <<'EOF'
  import org.apache.kafka.common.serialization.Serdes;
  import org.apache.kafka.streams.KafkaStreams;
  import org.apache.kafka.streams.StreamsBuilder;
  import org.apache.kafka.streams.StreamsConfig;
  import org.apache.kafka.streams.kstream.KStream;

  import java.util.Properties;

  public class Reverse {
      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-reverse");
          props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
          props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);

          StreamsBuilder builder = new StreamsBuilder();
          KStream<String, String> lines = builder.stream("reverse-in");
          lines.mapValues(line -> new StringBuilder(line).reverse().toString()).to("reverse-out");

          KafkaStreams streams = new KafkaStreams(builder.build(), props);
          Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
          streams.start();
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/Reverse.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Reverse > ~/lab/streams/reverse.log 2>&1 &
  printf 'one\ntwo\nthree\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic reverse-in
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic reverse-out --from-beginning --max-messages 3 --timeout-ms 30000 2>/dev/null
  i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group lab-reverse 2>/dev/null | awk '$2 == "reverse-in" {print $4}' | grep -qx 3 || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
  pkill -f 'streams/out Reverse'
  i=0; while pgrep -f 'streams/out Reverse' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
```
