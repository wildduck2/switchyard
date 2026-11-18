---
id: testing-streams-topologies
title: Testing Streams topologies
summary: "A Kafka Streams topology can be tested with no broker: TopologyTestDriver, from the kafka-streams-test-utils jar Kafka ships, pushes records through the topology one at a time, collects what it writes, and opens its state stores. Build a topology in a method a test can call, pipe input in, read every update out, check the store, control time with record timestamps and the wall clock, and know what the driver does not simulate."
minutes: 35
objectives:
  - Find `kafka-streams-test-utils` in the lab and say what it provides
  - Build a topology in a static method so that the program and its test share it
  - Drive it with `TopologyTestDriver`, `TestInputTopic.pipeInput` and `TestOutputTopic.readKeyValuesToList`
  - Read a state store from the test with `getKeyValueStore`
  - Control stream time with record timestamps and wall-clock time with `advanceWallClockTime`
  - Say what the driver does not exercise (partitions and rebalances, internal topics, the record cache, exactly-once)
sources:
  - title: "Kafka Streams: testing a Streams application"
    url: https://kafka.apache.org/44/streams/developer-guide/testing/
  - title: "TopologyTestDriver (Javadoc 4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/TopologyTestDriver.html
  - title: "TestOutputTopic (Javadoc 4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/TestOutputTopic.html
  - title: "TestInputTopic (Javadoc 4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/TestInputTopic.html
resources:
  - title: "Kafka Streams: DSL API"
    url: https://kafka.apache.org/44/streams/developer-guide/dsl-api/
    kind: reference
    note: The operations the topology here uses, filter, mapValues, groupByKey and reduce, with their serdes.
---

## The test driver ships with Kafka

[[kafka-streams-basics]] ran Streams programs against the lab's node. Each run took seconds to start, to join its group and to commit, and the output had to be read back with a console consumer. A test needs something faster and fully under its control. Kafka provides it in a separate jar, **`kafka-streams-test-utils`**, which a project adds as a test-only dependency (`org.apache.kafka:kafka-streams-test-utils:4.4.0`) ([testing](https://kafka.apache.org/44/streams/developer-guide/testing/)). The Kafka download ships it in `libs`, so the lab has it:

```console runnable
$ ls /opt/kafka/libs | grep -E '^kafka-streams(-test-utils)?-4'
kafka-streams-4.4.0.jar
kafka-streams-test-utils-4.4.0.jar
```

It holds three things:

- **`TopologyTestDriver`** runs a `Topology` inside the test, with no broker. It "simulates the library runtime that continuously fetches records from input topics and processes them by traversing the topology", captures what the topology writes, and lets the test query its state stores ([testing](https://kafka.apache.org/44/streams/developer-guide/testing/)). It simulates every input topic as a single partition.
- **`TestInputTopic`** and **`TestOutputTopic`**, the test's handles on a topic: one pipes records in, the other reads them out.
- **`MockProcessorContext`**, for testing a single hand-written Processor API processor on its own.

The driver processes **each record to the end before it returns**: `pipeInput` sends one record through every processor and every sink, commits, and only then comes back. There are no threads, no polling and nothing to wait for, so a test needs no timeouts.

JUnit is not in the lab, so the test is a `main` that checks and exits 0 or 1, as in the last lesson.

## A topology a test can reach

The test needs the same topology the program runs. Build it in a static method; the program's `main` calls it and starts `KafkaStreams`, the test calls it and starts a driver. The topology here keeps a balance per account: payments arrive keyed by account with the amount as a string; values that are not whole numbers go to `payments-rejected`, the rest are summed per account into the store `balances-store` and every new balance goes to `balances` as a `Long`.

```sh runnable
mkdir -p ~/lab/topology
cat > ~/lab/topology/Balances.java <<'EOF'
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.common.utils.Bytes;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.Topology;
import org.apache.kafka.streams.kstream.Consumed;
import org.apache.kafka.streams.kstream.Grouped;
import org.apache.kafka.streams.kstream.KStream;
import org.apache.kafka.streams.kstream.Materialized;
import org.apache.kafka.streams.kstream.Produced;
import org.apache.kafka.streams.state.KeyValueStore;

public class Balances {
    public static Topology build() {
        StreamsBuilder builder = new StreamsBuilder();
        KStream<String, String> payments = builder.stream("payments", Consumed.with(Serdes.String(), Serdes.String()));

        payments.filter((account, amount) -> !amount.matches("-?[0-9]+"))
            .to("payments-rejected", Produced.with(Serdes.String(), Serdes.String()));

        payments.filter((account, amount) -> amount.matches("-?[0-9]+"))
            .mapValues(amount -> Long.parseLong(amount))
            .groupByKey(Grouped.with(Serdes.String(), Serdes.Long()))
            .reduce(Long::sum, Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as("balances-store")
                .withKeySerde(Serdes.String())
                .withValueSerde(Serdes.Long()))
            .toStream()
            .to("balances", Produced.with(Serdes.String(), Serdes.Long()));

        return builder.build();
    }
}
EOF
```

- **`Consumed.with`, `Grouped.with`, `Materialized...withKeySerde/withValueSerde`, `Produced.with`** give every step its serdes, so the topology does not depend on `default.key.serde` and `default.value.serde` ([[kafka-streams-basics]]): the test can build it with a minimal configuration.
- **The two `filter`s** split the stream on a regular expression: `-?[0-9]+` is an optional minus and one or more digits. Both branches read the same source; `split()` with branches would do the same in one step.
- **`mapValues(amount -> Long.parseLong(amount))`** turns the string into a `Long`; the key is unchanged, so **`groupByKey`** needs no repartition topic.
- **`reduce(Long::sum, ...)`** adds each amount to the account's current balance, kept in the RocksDB store `balances-store`. **`toStream().to("balances", ...)`** sends each new balance on.
- There is no `main`: the class only builds the topology. A program would call `new KafkaStreams(Balances.build(), props).start()`.

## The test

```sh runnable
cat > ~/lab/topology/BalancesTest.java <<'EOF'
import org.apache.kafka.common.serialization.LongDeserializer;
import org.apache.kafka.common.serialization.StringDeserializer;
import org.apache.kafka.common.serialization.StringSerializer;
import org.apache.kafka.streams.KeyValue;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.TestInputTopic;
import org.apache.kafka.streams.TestOutputTopic;
import org.apache.kafka.streams.TopologyTestDriver;
import org.apache.kafka.streams.state.KeyValueStore;

import java.util.List;
import java.util.Properties;

public class BalancesTest {
    static int failed = 0;

    static void check(boolean ok, String name) {
        System.out.println((ok ? "ok   " : "FAIL ") + name);
        if (!ok) failed++;
    }

    public static void main(String[] args) {
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, "balances-test");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "unused:9092");
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/topology/state");

        try (TopologyTestDriver driver = new TopologyTestDriver(Balances.build(), props)) {
            TestInputTopic<String, String> payments =
                driver.createInputTopic("payments", new StringSerializer(), new StringSerializer());
            TestOutputTopic<String, Long> balances =
                driver.createOutputTopic("balances", new StringDeserializer(), new LongDeserializer());
            TestOutputTopic<String, String> rejected =
                driver.createOutputTopic("payments-rejected", new StringDeserializer(), new StringDeserializer());

            payments.pipeInput("acct-1", "500");
            payments.pipeInput("acct-2", "250");
            payments.pipeInput("acct-1", "-100");
            payments.pipeInput("acct-1", "ten");

            List<KeyValue<String, Long>> updates = balances.readKeyValuesToList();
            check(updates.equals(List.of(
                    KeyValue.pair("acct-1", 500L),
                    KeyValue.pair("acct-2", 250L),
                    KeyValue.pair("acct-1", 400L))),
                "one balance update per valid payment, in order: " + updates);
            check(rejected.readValuesToList().equals(List.of("ten")), "the value that is not a number is rejected");
            check(balances.isEmpty(), "nothing else was written");

            KeyValueStore<String, Long> store = driver.getKeyValueStore("balances-store");
            check(store.get("acct-1") == 400L, "the store holds acct-1 = 400");
            check(store.get("acct-3") == null, "an account never seen has no row");
        }
        System.exit(failed == 0 ? 0 : 1);
    }
}
EOF
```

Part by part:

- **The configuration.** The driver needs neither `application.id` nor `bootstrap.servers`: when they are missing it fills in a random dummy application id and a dummy bootstrap address, and `new TopologyTestDriver(topology)` takes no properties at all. Setting **`application.id`** names the store's directory under `state.dir`; **`bootstrap.servers`** is never contacted, so any value does. **`state.dir`** puts the persistent store's RocksDB files under `~/lab/topology/state` instead of `/tmp/kafka-streams`. There are no default serdes, since the topology names its own.
- **`new TopologyTestDriver(topology, props)`** builds the topology's tasks and stores in the test. It is `Closeable`, and **`try (...)`** closes it at the end, which closes its stores and deletes the task directories that hold the store's RocksDB files; the `state` directory itself stays. A test that forgets to close leaks RocksDB handles and files ([testing](https://kafka.apache.org/44/streams/developer-guide/testing/)).
- **`createInputTopic(name, keySerializer, valueSerializer)`** returns a `TestInputTopic` that serializes what the test passes, as a producer would. **`createOutputTopic(name, keyDeserializer, valueDeserializer)`** returns a `TestOutputTopic` that reads and deserializes what the topology wrote to that topic. The serdes here are the other side of the topology's own: the test checks that `balances` really holds 8-byte longs, the bytes a consumer of that topic will get.
- **`pipeInput(key, value)`** sends one record through the whole topology. Unless the test gives a timestamp, the record gets the input topic's: the driver's mocked wall-clock time when the topic was created, the same for every record, since this form of `createInputTopic` does not advance it.
- **`readKeyValuesToList()`** takes every record written to `balances` so far, in order, as `KeyValue` pairs, and removes them; `KeyValue.pair(k, v)` builds the expected ones, and `List.equals` compares element by element. The list shows **every update**: 500, then 250 for the other account, then 400 after the `-100`. The driver sends each record to the end, commits, and flushes the record cache after each one, so no update is merged away, which a real application's cache may do ([[kafka-streams-basics]]).
- **`readValuesToList()`** does the same for values only; `ten` was rejected. **`readValue()`**, **`readKeyValue()`** and **`readRecord()`** take one record (with its timestamp and headers, for `readRecord`), and **`readKeyValuesToMap()`** keeps only the last value per key, the table view. **`isEmpty()`** is true when nothing is left to read, and **`getQueueSize()`** counts what is.
- **`driver.getKeyValueStore("balances-store")`** opens the store by the name the topology gave it, so the test checks the state, not only the output. A store can also be filled before the first record, for a test that starts from existing state; the guide's example builds that store with logging disabled so it can be filled ([testing](https://kafka.apache.org/44/streams/developer-guide/testing/)).
- **`store.get("acct-1") == 400L`** unboxes the `Long`; **`store.get("acct-3") == null`**: a key that was never written has no row.

Compile both files and run the test:

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/topology/out ~/lab/topology/Balances.java ~/lab/topology/BalancesTest.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/topology/out" BalancesTest; echo "exit $?"
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by org.rocksdb.RocksDB in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/rocksdbjni-10.1.3.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

ok   one balance update per valid payment, in order: [KeyValue(acct-1, 500), KeyValue(acct-2, 250), KeyValue(acct-1, 400)]
ok   the value that is not a number is rejected
ok   nothing else was written
ok   the store holds acct-1 = 400
ok   an account never seen has no row
exit 0
```

The four `WARNING` lines come from Java 25, not from Kafka: the store is RocksDB, a native library its Java wrapper loads through JNI, and since Java 24 the JVM warns the first time code loads native code without `--enable-native-access`. The warning is harmless and goes to standard error; adding `--enable-native-access=ALL-UNNAMED` to the `java` command silences it. `KeyValue`'s `toString` prints `KeyValue(key, value)`, which is why the first check adds the list to its name: a failure shows what came out.

## Time in the driver

Windowed operations and punctuations depend on time, and the driver lets the test set it rather than wait for it. There are two clocks ([testing](https://kafka.apache.org/44/streams/developer-guide/testing/)):

- **Stream time** is the largest record timestamp seen so far, and drives windows and grace periods ([[streams-state-and-windows]]). The test sets it by giving records timestamps: `pipeInput(key, value, Instant.parse("2026-11-14T10:00:00Z"))`, or by creating the input topic with a start time and an auto-advance, `createInputTopic(name, ks, vs, Instant.parse("2026-11-14T10:00:00Z"), Duration.ofSeconds(10))`, which gives each record 10 seconds more than the last. A window that closes at 10:05 closes in the test as soon as a record at 10:05 plus the grace period arrives.
- **Wall-clock time** drives punctuations scheduled on `PunctuationType.WALL_CLOCK_TIME`. It is mocked, and moves only when the test calls `driver.advanceWallClockTime(Duration.ofSeconds(20))`, which runs each wall-clock punctuation that has come due, once. A punctuation every 5 seconds fires once for that 20-second jump, not four times, since Streams skips the ones it missed; a test that wants four calls advances the clock four times by 5 seconds.

So a test of "the 5-minute count closes at 10:05 and emits 3" pipes three records timestamped within the window, one after the grace period, and reads one result. It runs in milliseconds, not five minutes.

## What the driver does not test

The driver runs the topology, not a Streams application on a cluster. The things below behave differently, or not at all:

- **Partitions and tasks.** Every input record goes through the topology the same way whatever its key; there are no partitions to be assigned, no rebalance and no standby replica. A key that should have been repartitioned but was not still gives the right answer in the driver, because there is only one copy of each store.
- **Internal topics.** Repartition and changelog topics are not created on a broker; the driver passes the records straight through. Their names, replication factor and cleanup policy are not checked.
- **The record cache and commit interval.** The driver flushes after every record, so it shows every intermediate update; a real application with `statestore.cache.max.bytes` above 0 merges updates to the same key between commits, and a test that counts updates passes in the driver and differs in production.
- **Exactly-once.** With `processing.guarantee=exactly_once_v2` the driver commits through its mock producer's transaction calls, but no transaction reaches a broker: fencing, aborted transactions and `read_committed` readers are not tested.
- **The other programs.** What produces into `payments` and what reads `balances` are outside it.

That is why a Streams application also gets the tests of the next lessons: a run against a real broker with its real configuration, and a check of its output with the cluster's tools.

```mistakes
- **Building the topology inside `main`.** The test cannot reach it. Put it in a method both call.
- **Relying on default serdes the test does not set.** The topology works in the test and fails in the program, or the other way round. Give serdes per operation, or set the same defaults in both.
- **Not closing the driver.** RocksDB handles and state files leak from one test to the next. Use `try (...)` or close it in a teardown.
- **Counting updates.** The driver shows every update; production with caching may merge them. Assert on the final value per key (`readKeyValuesToMap`, the store) unless the updates themselves are the contract.
- **Waiting in a driver test.** Nothing is asynchronous; set the time with timestamps and `advanceWallClockTime` instead.
```

## Practice

```quiz
id: tt-jar
question: Where do TopologyTestDriver, TestInputTopic and TestOutputTopic come from?
options:
  - The kafka-streams jar itself
  - text: The kafka-streams-test-utils jar, which Kafka publishes and ships in libs
    correct: true
  - JUnit
  - Testcontainers
explain: A project adds org.apache.kafka:kafka-streams-test-utils as a test dependency.
```

```quiz
id: tt-sync
question: The test calls pipeInput and then readKeyValuesToList at once. Why is no wait needed?
options:
  - The driver retries the read for 30 seconds
  - text: pipeInput processes the record through the whole topology and commits before it returns
    correct: true
  - readKeyValuesToList blocks until output arrives
  - The test runs with a broker in the same JVM
explain: The driver is synchronous; there are no stream threads.
```

```quiz
id: tt-bootstrap
question: What does TopologyTestDriver do with bootstrap.servers?
options:
  - Connects to it to create the internal topics
  - text: Nothing; it never contacts a broker, so any value does
    correct: true
  - Uses it as the state directory
  - Requires it to be localhost:9092
explain: The driver simulates the topics itself.
```

```quiz
id: tt-window
question: How does a driver test check a 5-minute window without waiting 5 minutes?
options:
  - It sets commit.interval.ms to 0
  - text: It gives the input records timestamps, which move stream time forward
    correct: true
  - It calls Thread.sleep with a shorter time
  - It cannot; windows need a broker
explain: Stream time follows the record timestamps; wall-clock punctuations move with advanceWallClockTime.
```

```quiz
id: tt-limits
question: Which problem passes a TopologyTestDriver test and only shows on a real cluster?
options:
  - A filter that keeps the wrong records
  - A reduce that subtracts instead of adds
  - text: A missing repartition after the key changed, so counts for one key end up split across instances
    correct: true
  - A value written as a String instead of a Long
explain: The driver has no partitions or instances, so every store sees every key.
```

```task
id: tt-alerts
title: Test a topology
goal: |
  The setup writes `~/lab/topology/Alerts.java`, a class with `public static Topology build()`: it reads `readings` (key: sensor id, value: a temperature in whole degrees as a string) and writes to `alerts` every reading above 30, unchanged.

  Write `~/lab/topology/AlertsTest.java`, a public class `AlertsTest` whose `main` uses `TopologyTestDriver` to pipe `s1` = `25`, `s2` = `31` and `s1` = `40` into `readings`, checks that `alerts` then holds exactly `s2` = `31` and `s1` = `40` in that order, and exits 0 when the checks pass and 1 otherwise. Keep its `state.dir` under `~/lab/topology/state`. Compile both into `~/lab/topology/out` and run it.
folder: /home/learner/lab/topology
setup: |
  rm -rf /home/learner/lab/topology
  mkdir -p /home/learner/lab/topology/mutants
  cat > /home/learner/lab/topology/Alerts.java <<'EOF'
  import org.apache.kafka.common.serialization.Serdes;
  import org.apache.kafka.streams.StreamsBuilder;
  import org.apache.kafka.streams.Topology;
  import org.apache.kafka.streams.kstream.Consumed;
  import org.apache.kafka.streams.kstream.Produced;

  public class Alerts {
      public static Topology build() {
          StreamsBuilder builder = new StreamsBuilder();
          builder.stream("readings", Consumed.with(Serdes.String(), Serdes.String()))
              .filter((sensor, degrees) -> Integer.parseInt(degrees) > 30)
              .to("alerts", Produced.with(Serdes.String(), Serdes.String()));
          return builder.build();
      }
  }
  EOF
  sed 's/> 30/>= 0/' /home/learner/lab/topology/Alerts.java > /home/learner/lab/topology/mutants/Alerts.java
hints:
  - "`driver.createInputTopic(\"readings\", new StringSerializer(), new StringSerializer())` and `driver.createOutputTopic(\"alerts\", new StringDeserializer(), new StringDeserializer())`."
  - "`check(alerts.readKeyValuesToList().equals(List.of(KeyValue.pair(\"s2\", \"31\"), KeyValue.pair(\"s1\", \"40\"))), ...)`"
  - "`javac -cp '/opt/kafka/libs/*' -d ~/lab/topology/out ~/lab/topology/Alerts.java ~/lab/topology/AlertsTest.java`"
checks:
  - name: AlertsTest passes against Alerts
    run: d=$(mktemp -d) && cd /home/learner/lab/topology && javac -cp '/opt/kafka/libs/*' -d "$d" Alerts.java AlertsTest.java 2>/dev/null && java -Xmx128m -cp "/opt/kafka/libs/*:$d" AlertsTest >/dev/null 2>&1; echo $?
    expect: "0"
  - name: it fails against an Alerts that lets every reading through
    run: d=$(mktemp -d) && cp /home/learner/lab/topology/AlertsTest.java /home/learner/lab/topology/mutants/Alerts.java "$d/" && cd "$d" && javac -cp '/opt/kafka/libs/*' -d out Alerts.java AlertsTest.java 2>/dev/null && java -Xmx128m -cp "/opt/kafka/libs/*:$d/out" AlertsTest >/dev/null 2>&1; echo $?
    expect: "1"
  - name: it uses TopologyTestDriver
    run: |
      grep -c 'TopologyTestDriver' /home/learner/lab/topology/AlertsTest.java | awk '{print ($1 > 0) ? "yes" : "no"}'
    expect: "yes"
  - name: the classes were compiled into ~/lab/topology/out
    run: ls /home/learner/lab/topology/out/AlertsTest.class /home/learner/lab/topology/out/Alerts.class >/dev/null 2>&1 && echo yes
    expect: "yes"
solution: |
  cat > ~/lab/topology/AlertsTest.java <<'EOF'
  import org.apache.kafka.common.serialization.StringDeserializer;
  import org.apache.kafka.common.serialization.StringSerializer;
  import org.apache.kafka.streams.KeyValue;
  import org.apache.kafka.streams.StreamsConfig;
  import org.apache.kafka.streams.TestInputTopic;
  import org.apache.kafka.streams.TestOutputTopic;
  import org.apache.kafka.streams.TopologyTestDriver;

  import java.util.List;
  import java.util.Properties;

  public class AlertsTest {
      static int failed = 0;

      static void check(boolean ok, String name) {
          System.out.println((ok ? "ok   " : "FAIL ") + name);
          if (!ok) failed++;
      }

      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(StreamsConfig.APPLICATION_ID_CONFIG, "alerts-test");
          props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "unused:9092");
          props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/topology/state");
          try (TopologyTestDriver driver = new TopologyTestDriver(Alerts.build(), props)) {
              TestInputTopic<String, String> readings =
                  driver.createInputTopic("readings", new StringSerializer(), new StringSerializer());
              TestOutputTopic<String, String> alerts =
                  driver.createOutputTopic("alerts", new StringDeserializer(), new StringDeserializer());
              readings.pipeInput("s1", "25");
              readings.pipeInput("s2", "31");
              readings.pipeInput("s1", "40");
              check(alerts.readKeyValuesToList().equals(List.of(KeyValue.pair("s2", "31"), KeyValue.pair("s1", "40"))),
                  "only the readings above 30, in order");
              check(alerts.isEmpty(), "nothing else");
          }
          System.exit(failed == 0 ? 0 : 1);
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/topology/out ~/lab/topology/Alerts.java ~/lab/topology/AlertsTest.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/topology/out" AlertsTest
```
