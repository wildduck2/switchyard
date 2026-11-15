---
id: java-admin-and-config
title: "The Java client: admin, configs and the new protocol"
summary: "The third Java client is Admin: create topics, describe them, list groups and read a group's committed offsets from a program, and handle its futures and errors. Then the config classes and what the client does with a misspelt setting, logging through SLF4J and Log4j 2, and a consumer on the KIP-848 protocol with group.protocol=consumer."
minutes: 40
objectives:
  - Create, describe and inspect with the `Admin` client, and read its `KafkaFuture` results and errors
  - Use the config classes, and find a misspelt setting in the client's log
  - Configure the client's logging with a Log4j 2 file and the `log4j2.configurationFile` property
  - Run a consumer on the KIP-848 protocol with `group.protocol=consumer`, and say which settings it refuses
  - Tell a `Classic` group from a `Consumer` group with `kafka-groups.sh` and with `listGroups()`
sources:
  - title: "Admin (Javadoc 4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/admin/Admin.html
  - title: "DescribeTopicsResult (Javadoc 4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/admin/DescribeTopicsResult.html
  - title: "GroupListing (Javadoc 4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/admin/GroupListing.html
  - title: "Consumer configs"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "Admin configs"
    url: https://kafka.apache.org/44/configuration/admin-configs/
  - title: "The consumer rebalance protocol"
    url: https://kafka.apache.org/44/operations/consumer-rebalance-protocol/
  - title: "ConsumerConfig.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/ConsumerConfig.java
  - title: "AbstractConfig.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/common/config/AbstractConfig.java
resources:
  - title: "Log4j 2 configuration"
    url: https://logging.apache.org/log4j/2.x/manual/configuration.html
    kind: reference
    note: The file formats and the properties the logging section uses.
---

## The Admin client

The third client in `kafka-clients` is **`Admin`**, "The administrative client for Kafka, which supports managing and inspecting topics, brokers, configurations and ACLs" ([Admin](https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/admin/Admin.html)). `kafka-topics.sh`, `kafka-configs.sh` and `kafka-consumer-groups.sh` are front ends to it. An application uses it to create the topics it needs at start, to check a cluster before it runs, or to read a group's lag for a dashboard.

Every lesson starts with an empty `~/lab`, so create the directory again, and a group with offsets for the program to read:

```console runnable
$ mkdir -p ~/lab/clients

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic stock --partitions 2
Created topic stock.

$ printf 'a:1\nb:2\nc:3\n' | kcat -b localhost:9092 -P -t stock -K: -X partitioner=murmur2_random

$ timeout 30 kcat -b localhost:9092 -G stock-readers -o beginning -e -q -f '%k=%s\n' stock
a=1
b=2
c=3
```

`kcat -G stock-readers ... stock` reads the topic as the consumer group `stock-readers`; `-e` makes it exit once it has reached the end of every partition it was given, and on the way out librdkafka's auto-commit commits the positions it read, so the group now has committed offsets. `timeout 30` is a hard stop in case the group never gets its partitions. The next lesson covers kcat.

```sh runnable
cat > ~/lab/clients/Inventory.java <<'EOF'
import java.util.List;
import java.util.Map;
import java.util.Properties;
import java.util.concurrent.ExecutionException;
import org.apache.kafka.clients.admin.Admin;
import org.apache.kafka.clients.admin.AdminClientConfig;
import org.apache.kafka.clients.admin.GroupListing;
import org.apache.kafka.clients.admin.NewTopic;
import org.apache.kafka.clients.admin.TopicDescription;
import org.apache.kafka.clients.consumer.OffsetAndMetadata;
import org.apache.kafka.common.TopicPartition;
import org.apache.kafka.common.TopicPartitionInfo;
import org.apache.kafka.common.errors.TopicExistsException;

public class Inventory {
    public static void main(String[] args) throws Exception {
        Properties props = new Properties();
        props.put(AdminClientConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");

        try (Admin admin = Admin.create(props)) {
            NewTopic topic = new NewTopic("inventory", 3, (short) 1)
                .configs(Map.of("retention.ms", "86400000"));
            try {
                admin.createTopics(List.of(topic)).all().get();
                System.out.println("created inventory");
            } catch (ExecutionException e) {
                if (e.getCause() instanceof TopicExistsException) {
                    System.out.println("inventory already exists");
                } else {
                    throw e;
                }
            }

            TopicDescription d = admin.describeTopics(List.of("inventory"))
                .allTopicNames().get().get("inventory");
            for (TopicPartitionInfo p : d.partitions()) {
                System.out.printf("inventory-%d leader %d replicas %d isr %d%n",
                    p.partition(), p.leader().id(), p.replicas().size(), p.isr().size());
            }

            for (GroupListing g : admin.listGroups().all().get()) {
                System.out.printf("group %s type %s%n",
                    g.groupId(), g.type().map(Object::toString).orElse("unknown"));
            }

            if (args.length > 0) {
                Map<TopicPartition, OffsetAndMetadata> offsets =
                    admin.listConsumerGroupOffsets(args[0]).partitionsToOffsetAndMetadata().get();
                for (Map.Entry<TopicPartition, OffsetAndMetadata> entry : offsets.entrySet()) {
                    System.out.printf("%s committed %s at %d%n",
                        args[0], entry.getKey(), entry.getValue().offset());
                }
            }
        }
    }
}
EOF
```

What each part does:

- **`Admin.create(props)`** makes the client. Unlike the consumer, it is thread safe: "Instances returned from the create methods of this interface are guaranteed to be thread safe" ([Admin](https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/admin/Admin.html)). It needs only `bootstrap.servers`; the other settings are on the [admin configs](https://kafka.apache.org/44/configuration/admin-configs/) page, named by `AdminClientConfig`.
- **`new NewTopic("inventory", 3, (short) 1)`**: a topic with 3 partitions and replication factor 1; `(short)` because the replication factor is a Java `short`. **`.configs(Map.of(...))`** sets topic configs at creation, here a one-day `retention.ms`. Other constructors take `Optional.empty()` for either number, meaning "the broker's default".
- **`admin.createTopics(List.of(topic))`** sends one request for a batch of topics and returns a `CreateTopicsResult` at once. Every Admin call works this way: it returns a result object holding **`KafkaFuture`**s, and `.get()` waits for one. `.all()` is one future for the whole batch; `.values()` gives one per topic.
- **`catch (ExecutionException e)`**: a future that failed throws `ExecutionException` from `get()`, with the real error as its cause. `TopicExistsException` means the topic is there already, which a program that creates its topics at every start should treat as success. The program is safe to run twice.
- **`describeTopics(...).allTopicNames().get()`** returns a map from topic name to `TopicDescription`, whose `partitions()` lists each partition's leader, replicas and in-sync replicas ([DescribeTopicsResult](https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/admin/DescribeTopicsResult.html)).
- **`listGroups().all().get()`** returns every group the cluster knows, of every kind, as `GroupListing`s with `groupId()`, `type()`, `protocol()` and `groupState()` ([GroupListing](https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/admin/GroupListing.html)). `type()` is an `Optional`, empty for a broker older than 2.6; `.map(Object::toString).orElse(...)` turns it into text. The older `listConsumerGroups()` is deprecated since 4.1.
- **`listConsumerGroupOffsets(group).partitionsToOffsetAndMetadata().get()`** returns the group's committed offset per partition, the `CURRENT-OFFSET` column of `kafka-consumer-groups.sh --describe`.
- **`throws Exception`** on `main` lets any other failure end the program with its stack trace.

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/clients/out ~/lab/clients/Inventory.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/clients/out" Inventory stock-readers
created inventory
inventory-0 leader 1 replicas 1 isr 1
inventory-1 leader 1 replicas 1 isr 1
inventory-2 leader 1 replicas 1 isr 1
group stock-readers type Classic
stock-readers committed stock-0 at 3
```

- The topic was created, and each of its three partitions is led by node 1, the only node, with one replica in sync.
- **`stock-readers` is a `Classic` group**: kcat joined it with the classic protocol, librdkafka's default. The type names are `Classic`, `Consumer`, `Share` and `Streams`.
- **One committed offset, 3 on `stock-0`.** murmur2 put all three keys, `a`, `b` and `c`, in partition 0 of the two, so `stock-1` is empty and kcat had nothing to commit there. A `TopicPartition` prints as `topic-partition`.

Run it again, and the creation step reports the topic it found:

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/clients/out" Inventory | head -1
inventory already exists
```

## The config classes and a misspelt setting

`ProducerConfig`, `ConsumerConfig` and `AdminClientConfig` (and `StreamsConfig`, `TopicConfig` for topic settings) hold every setting's name as a constant. Using them makes a typo a compile error. A program that writes the names as strings gets no such help: the client accepts any key, uses the ones it knows and ignores the rest. It does say so, but only in its log, at INFO level, which the default setup does not print ([AbstractConfig.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/common/config/AbstractConfig.java)):

```java
log.info("These configurations '{}' were supplied but are not used yet.", unusedKeys);
```

To see it, the program needs a logging configuration.

## Logging

The client logs through **SLF4J**, a logging API; whichever implementation is on the class path does the writing. Kafka's `libs` has Log4j 2 and its SLF4J binding, so a program run with that class path logs through Log4j 2. With no configuration file, Log4j 2 prints errors only, which is why the programs so far printed nothing of their own. The broker and the tools use files in `/opt/kafka/config`:

```console runnable
$ ls /opt/kafka/config | grep log4j2
connect-log4j2.yaml
log4j2.yaml
tools-log4j2.yaml
```

Write a small one for the lab, in Log4j 2's properties format:

```sh runnable
cat > ~/lab/clients/log4j2.properties <<'EOF'
appender.out.type = Console
appender.out.name = OUT
appender.out.target = SYSTEM_ERR
appender.out.layout.type = PatternLayout
appender.out.layout.pattern = %p %c{1} - %m%n
rootLogger.level = WARN
rootLogger.appenderRef.out.ref = OUT
logger.config.name = org.apache.kafka.common.config.AbstractConfig
logger.config.level = INFO
EOF
```

- **`appender.out.*`** defines one appender named `OUT`: a console appender writing to standard error, with a pattern of level (`%p`), the last part of the logger's name (`%c{1}`), the message and a newline.
- **`rootLogger.level = WARN`**: everything logs warnings and errors, so the client's many INFO lines stay quiet.
- **`logger.config.*`**: one logger, `org.apache.kafka.common.config.AbstractConfig`, the class every config class extends, logs at INFO. It prints each client's full configuration at start, and the line about unused keys.

Now a consumer that takes its group, its protocol and any extra settings from the command line, so one program serves the rest of the lesson:

```sh runnable
cat > ~/lab/clients/Reader.java <<'EOF'
import java.time.Duration;
import java.util.List;
import java.util.Properties;
import org.apache.kafka.clients.consumer.ConsumerConfig;
import org.apache.kafka.clients.consumer.ConsumerRecords;
import org.apache.kafka.clients.consumer.KafkaConsumer;
import org.apache.kafka.common.serialization.StringDeserializer;

public class Reader {
    public static void main(String[] args) {
        Properties props = new Properties();
        props.put(ConsumerConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(ConsumerConfig.GROUP_ID_CONFIG, args[0]);
        props.put(ConsumerConfig.GROUP_PROTOCOL_CONFIG, args[1]);
        props.put(ConsumerConfig.KEY_DESERIALIZER_CLASS_CONFIG, StringDeserializer.class);
        props.put(ConsumerConfig.VALUE_DESERIALIZER_CLASS_CONFIG, StringDeserializer.class);
        props.put(ConsumerConfig.AUTO_OFFSET_RESET_CONFIG, "earliest");
        props.put(ConsumerConfig.ENABLE_AUTO_COMMIT_CONFIG, false);
        for (int i = 2; i < args.length; i++) {
            String[] kv = args[i].split("=", 2);
            props.put(kv[0], kv[1]);
        }

        long deadline = System.currentTimeMillis() + 15000;
        int seen = 0;
        try (KafkaConsumer<String, String> consumer = new KafkaConsumer<>(props)) {
            consumer.subscribe(List.of("stock"));
            while (seen < 3 && System.currentTimeMillis() < deadline) {
                ConsumerRecords<String, String> records = consumer.poll(Duration.ofMillis(500));
                seen += records.count();
                if (records.count() > 0) {
                    consumer.commitSync();
                }
            }
        }
        System.out.println(args[0] + " read " + seen);
    }
}
EOF
```

- **`GROUP_PROTOCOL_CONFIG`** is `group.protocol`, `classic` (the default) or `consumer`. The next section is about it.
- **The loop over `args` from index 2** splits each extra word at its first `=` and adds it as a setting, as `--consumer-property` does for the console consumer.

Compile it, and run it with the logging file and a misspelt `max.poll.records`:

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/clients/out ~/lab/clients/Reader.java

$ java -Xmx128m -Dlog4j2.configurationFile=$HOME/lab/clients/log4j2.properties -cp "/opt/kafka/libs/*:$HOME/lab/clients/out" Reader typo-readers classic max.poll.recrods=10 2>&1 | grep -E 'values:|group.protocol =|max.poll.records =|not used'
INFO AbstractConfig - ConsumerConfig values: 
	group.protocol = classic
	max.poll.records = 500
INFO AbstractConfig - These configurations '[max.poll.recrods]' were supplied but are not used yet.
```

- **`-Dlog4j2.configurationFile=...`** is a Java system property; Log4j 2 reads its configuration from that file. Like every JVM option it goes before the class name: anything after `Reader` is an argument to `main`.
- **`2>&1 | grep -E ...`**: the log goes to standard error, so `2>&1` joins it to the pipe, and `grep` keeps four of the many lines the dump prints. The program's own last line, `typo-readers read 3`, does not match, so it is filtered out too.
- **`AbstractConfig`** is the logger's name, `%c{1}` of `org.apache.kafka.common.config.AbstractConfig`: the base class does the logging for all the config classes, which is why the file turns that one logger up.
- **`ConsumerConfig values:`** starts the dump of every setting the consumer resolved, one per line after a tab, sorted by name. `group.protocol = classic` came from the command line; **`max.poll.records = 500`** is the default, because the setting the program meant to change was never set.
- **`These configurations '[max.poll.recrods]' were supplied but are not used yet.`** is the only trace of the typo. The program ran normally and read its three records; without the logging file, nothing at all would have shown the mistake.

The full dump is the quickest way to answer "what is this client actually running with?". It is printed for every producer, consumer and admin client at INFO, which is why production setups often keep `org.apache.kafka` at INFO for that one logger and WARN for the rest, as this file does.

## The new consumer group protocol

Kafka 4.0 made the consumer rebalance protocol of KIP-848 generally available ([[rebalancing]]): the group coordinator on the broker computes the assignment and hands each member its partitions in heartbeats, with no stop-the-world rebalance. A Java consumer opts in with one setting, `group.protocol=consumer`. The default is still `classic`, which is why every console consumer prints the banner about KIP-848 being production-ready.

Run `Reader` once with each protocol, in two new groups:

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/clients/out" Reader old-readers classic
old-readers read 3

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/clients/out" Reader new-readers consumer
new-readers read 3

$ kafka-groups.sh --bootstrap-server localhost:9092 --list
GROUP                TYPE                 PROTOCOL            
old-readers          Classic              consumer             
typo-readers         Classic              consumer             
stock-readers        Classic              consumer             
new-readers          Consumer             consumer             
```

- The same program, the same topic and the same records; only `group.protocol` differs. The application code does not change: `subscribe`, `poll`, `commitSync` and `close` work under both protocols.
- **`kafka-groups.sh --list`** lists groups of every kind with the `type()` and `protocol()` of `listGroups()`. **`TYPE Consumer`** is a KIP-848 group; **`Classic`** is the old protocol. **`PROTOCOL consumer`** is the protocol *type* both share, the name for "a consumer group" as opposed to Connect's `connect`, so it reads `consumer` for both. The groups come in the order the broker returned them, not sorted.
- A group's type is set by its first member, but a classic group can be upgraded while it runs: restart its members one at a time with `group.protocol=consumer`, and the group converts when the first of them joins ([consumer rebalance protocol](https://kafka.apache.org/44/operations/consumer-rebalance-protocol/)). The broker's `group.consumer.migration.policy` (default `bidirectional`) allows or forbids that conversion of a non-empty group ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)).

The new protocol moves some settings from the client to the broker, and the Java client refuses the ones it no longer uses. The check is in `ConsumerConfig` ([ConsumerConfig.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/ConsumerConfig.java)): under `consumer`, `partition.assignment.strategy`, `heartbeat.interval.ms` and `session.timeout.ms` "cannot be set", and under `classic`, `group.remote.assignor` cannot.

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/clients/out" Reader bad-readers consumer session.timeout.ms=30000 2>&1 | grep -m1 ConfigException
Exception in thread "main" org.apache.kafka.common.config.ConfigException: session.timeout.ms cannot be set when group.protocol=CONSUMER
```

This time the client stopped before it connected, unlike the typo, which it only logged. The `ConfigException` comes straight from `ConsumerConfig`, before the consumer is built, so it is not wrapped in another exception. What replaces each setting:

| Classic, set on the client | Consumer protocol |
| --- | --- |
| `partition.assignment.strategy` (`RangeAssignor`, `CooperativeStickyAssignor`, ...) | `group.remote.assignor` names a server-side assignor, `uniform` or `range`; unset, the broker uses the first of its `group.consumer.assignors` |
| `session.timeout.ms` (45 s) | the broker's `group.consumer.session.timeout.ms` (45 s) |
| `heartbeat.interval.ms` (3 s) | the broker's `group.consumer.heartbeat.interval.ms` (5 s) |

The [consumer configs](https://kafka.apache.org/44/configuration/consumer-configs/) page marks each one: `session.timeout.ms` "is not supported when group.protocol is set to "consumer"", and `group.remote.assignor` "is applied only if group.protocol is set to "consumer"".

```mistakes
- **Ignoring the ExecutionException's cause.** The real error, such as `TopicExistsException`, is `e.getCause()`.
- **Failing on TopicExistsException at start.** A program that creates its topics should treat "already exists" as done.
- **Writing setting names as strings with a typo.** The client logs it once at INFO and carries on with the default; use the config constants.
- **Keeping classic-only settings when switching to group.protocol=consumer.** The consumer refuses to start; move session and heartbeat tuning to the broker.
- **Reading `PROTOCOL consumer` as "the new protocol".** The `TYPE` column says `Classic` or `Consumer`; the protocol type is `consumer` for both.
```

## Practice

```quiz
id: ja-future
question: admin.createTopics(...).all().get() fails because the topic exists. What does the program see?
options:
  - A null return value
  - A TopicExistsException thrown directly by createTopics()
  - text: An ExecutionException from get(), whose cause is a TopicExistsException
    correct: true
  - Nothing; the call silently succeeds
explain: Admin calls return futures; a failed future throws ExecutionException wrapping the real error.
```

```quiz
id: ja-typo
question: A program sets props.put("lingr.ms", "50") on a producer. What happens?
options:
  - The producer refuses to start
  - text: The producer starts with linger.ms at its default and logs the unused key at INFO
    correct: true
  - linger.ms is set to 50 by fuzzy matching
  - The broker rejects the record
explain: Unknown keys are accepted and reported only in the log; the ProducerConfig constants avoid the typo.
```

```quiz
id: ja-protocol
question: Which settings does a Java consumer refuse when group.protocol=consumer? Choose all that apply.
options:
  - text: session.timeout.ms
    correct: true
  - text: heartbeat.interval.ms
    correct: true
  - text: partition.assignment.strategy
    correct: true
  - group.id
explain: Session and heartbeat timing moved to the broker, and assignment to group.remote.assignor.
```

```quiz
id: ja-type
question: kafka-groups.sh --list shows a group as TYPE Classic, PROTOCOL consumer. What does that mean?
options:
  - It is a KIP-848 group
  - text: It is a consumer group on the classic rebalance protocol
    correct: true
  - It is a share group
  - Its members are on two protocols
explain: TYPE Consumer would be KIP-848; PROTOCOL consumer is the protocol type every consumer group has.
```

```quiz
id: ja-thread
question: Which of the three Java clients is not thread safe?
options:
  - KafkaProducer
  - Admin
  - text: KafkaConsumer
    correct: true
explain: Producers and admin clients are shared; each consumer belongs to one thread.
```

```task
id: ja-create
title: Create a topic from a program
goal: |
  Write a Java program `MakePayments` in `~/lab/clients/MakePayments.java` that uses the `Admin` client to create the topic `payments` with 4 partitions, replication factor 1 and the topic config `retention.ms` = `3600000`. If the topic already exists, it prints a message and ends normally.

  Compile it into `~/lab/clients/out` and run it.
folder: /home/learner/lab/clients
setup: |
  @include shared/clients.sh
  drop_topic payments
  mkdir -p /home/learner/lab/clients
  rm -f /home/learner/lab/clients/out/MakePayments.class
hints:
  - "`new NewTopic(\"payments\", 4, (short) 1).configs(Map.of(\"retention.ms\", \"3600000\"))`"
  - "`admin.createTopics(List.of(topic)).all().get()`, inside a `try` that catches `ExecutionException` and checks `e.getCause() instanceof TopicExistsException`."
checks:
  - name: MakePayments.class was compiled
    run: test -f /home/learner/lab/clients/out/MakePayments.class && echo yes
    expect: "yes"
  - name: payments has 4 partitions
    run: "kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic payments 2>/dev/null | grep -o 'PartitionCount: [0-9]*'"
    expect: "PartitionCount: 4"
    within: 20
  - name: payments keeps records for an hour
    run: kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type topics --entity-name payments 2>/dev/null | grep -o 'retention.ms=[0-9]*' | head -1
    expect: "retention.ms=3600000"
    within: 20
solution: |
  mkdir -p ~/lab/clients
  cat > ~/lab/clients/MakePayments.java <<'EOF'
  import java.util.List;
  import java.util.Map;
  import java.util.Properties;
  import java.util.concurrent.ExecutionException;
  import org.apache.kafka.clients.admin.Admin;
  import org.apache.kafka.clients.admin.AdminClientConfig;
  import org.apache.kafka.clients.admin.NewTopic;
  import org.apache.kafka.common.errors.TopicExistsException;

  public class MakePayments {
      public static void main(String[] args) throws Exception {
          Properties props = new Properties();
          props.put(AdminClientConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          try (Admin admin = Admin.create(props)) {
              NewTopic topic = new NewTopic("payments", 4, (short) 1)
                  .configs(Map.of("retention.ms", "3600000"));
              try {
                  admin.createTopics(List.of(topic)).all().get();
                  System.out.println("created payments");
              } catch (ExecutionException e) {
                  if (e.getCause() instanceof TopicExistsException) {
                      System.out.println("payments already exists");
                  } else {
                      throw e;
                  }
              }
          }
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/clients/out ~/lab/clients/MakePayments.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/clients/out" MakePayments
```

```task
id: ja-new-protocol
title: A consumer on the new protocol
goal: |
  The topic `ledger-in` (two partitions) holds three records, written by the setup. Write a Java consumer `Ledger` in `~/lab/clients/Ledger.java`, in the group `ledger`, that uses the KIP-848 protocol, reads the three records from the beginning, commits them with `commitSync()`, stops after three records or 20 seconds, and closes.

  Compile and run it, so that `kafka-groups.sh --list` shows `ledger` as a `Consumer` group with all three records committed.
folder: /home/learner/lab/clients
setup: |
  @include shared/clients.sh
  drop_group ledger
  fresh_topic ledger-in 2
  printf 'l1:10\nl2:20\nl3:30\n' | kcat -b localhost:9092 -P -t ledger-in -K: -X partitioner=murmur2_random
  wait_end_offset ledger-in 3
  mkdir -p /home/learner/lab/clients
hints:
  - "`props.put(ConsumerConfig.GROUP_PROTOCOL_CONFIG, \"consumer\")`"
  - "Do not set `session.timeout.ms`, `heartbeat.interval.ms` or `partition.assignment.strategy`: the new protocol refuses them."
checks:
  - name: ledger is a Consumer (KIP-848) group
    run: kafka-groups.sh --bootstrap-server localhost:9092 --list 2>/dev/null | awk '$1 == "ledger" {print $2}'
    expect: "Consumer"
    within: 30
  - name: the group ledger committed all three records
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group ledger 2>/dev/null | awk '$2 == "ledger-in" {s += $4} END {print s + 0}'
    expect: "3"
    within: 30
solution: |
  mkdir -p ~/lab/clients
  cat > ~/lab/clients/Ledger.java <<'EOF'
  import java.time.Duration;
  import java.util.List;
  import java.util.Properties;
  import org.apache.kafka.clients.consumer.ConsumerConfig;
  import org.apache.kafka.clients.consumer.ConsumerRecords;
  import org.apache.kafka.clients.consumer.KafkaConsumer;
  import org.apache.kafka.common.serialization.StringDeserializer;

  public class Ledger {
      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(ConsumerConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(ConsumerConfig.GROUP_ID_CONFIG, "ledger");
          props.put(ConsumerConfig.GROUP_PROTOCOL_CONFIG, "consumer");
          props.put(ConsumerConfig.KEY_DESERIALIZER_CLASS_CONFIG, StringDeserializer.class);
          props.put(ConsumerConfig.VALUE_DESERIALIZER_CLASS_CONFIG, StringDeserializer.class);
          props.put(ConsumerConfig.AUTO_OFFSET_RESET_CONFIG, "earliest");
          props.put(ConsumerConfig.ENABLE_AUTO_COMMIT_CONFIG, false);
          long deadline = System.currentTimeMillis() + 20000;
          int seen = 0;
          try (KafkaConsumer<String, String> consumer = new KafkaConsumer<>(props)) {
              consumer.subscribe(List.of("ledger-in"));
              while (seen < 3 && System.currentTimeMillis() < deadline) {
                  ConsumerRecords<String, String> records = consumer.poll(Duration.ofMillis(500));
                  seen += records.count();
                  if (records.count() > 0) {
                      consumer.commitSync();
                  }
              }
          }
          System.out.println("ledger read " + seen);
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/clients/out ~/lab/clients/Ledger.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/clients/out" Ledger
```
