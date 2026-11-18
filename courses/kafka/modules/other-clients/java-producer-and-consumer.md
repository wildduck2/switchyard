---
id: java-producer-and-consumer
title: "The Java client: producer and consumer"
summary: "The Java client is the one the Kafka project ships and the one every other client is measured against. Write, compile and run a KafkaProducer that sends with a callback, flushes and closes, and a KafkaConsumer that subscribes, polls with a deadline, commits with commitSync and closes, then stop a long-running consumer cleanly with wakeup()."
minutes: 40
objectives:
  - Say why the Java client is the reference client, and which jar holds it
  - Write, compile and run a `KafkaProducer` that sends with a callback, flushes and closes
  - Write a `KafkaConsumer` poll loop that subscribes, polls, commits with `commitSync()` and closes
  - Explain what a committed offset is from the program's side, and see it with `kafka-consumer-groups.sh`
  - Stop a consumer that polls for ever from another thread with `wakeup()` and a shutdown hook
sources:
  - title: "Kafka APIs"
    url: https://kafka.apache.org/44/apis/
  - title: "KafkaProducer (Javadoc 4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/producer/KafkaProducer.html
  - title: "KafkaConsumer (Javadoc 4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/KafkaConsumer.html
  - title: "Producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "Consumer configs"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
resources:
  - title: "Kafka clients (wiki)"
    url: https://cwiki.apache.org/confluence/display/KAFKA/Clients
    kind: reference
    note: The project's list of clients in other languages, with its warning that it cannot vouch for them.
---

## The reference client

The Kafka project ships one set of clients: "only the Java clients are maintained as part of the main Kafka project, the others are available as independent open source projects" ([APIs](https://kafka.apache.org/44/apis/)). The clients wiki has said the same since 0.8: "we are maintaining all but the jvm client external to the main code base" ([Clients](https://cwiki.apache.org/confluence/display/KAFKA/Clients)).

That makes the Java client the reference. A new protocol feature (idempotence, transactions, the KIP-848 consumer protocol, share groups) lands in it first, in the same release as the broker side, and other clients catch up later. The client tools in `bin/` are Java programs built on it: the console producer is a `KafkaProducer`, the console consumer a `KafkaConsumer`, `kafka-topics.sh` an `Admin` client. When another client behaves differently, the Java client's behaviour is the one the docs describe.

[[node-clients]] wrote applications in TypeScript, with a client built on librdkafka. This module tours the others, starting with the Java client itself. You do not need to know Java well: every line is explained, and the programs are single files compiled with `javac`.

## The jar and the compiler

The module's sandbox adds `kafka-dev`, which installs the OpenJDK 25 compiler. The clients are in Kafka's `libs` directory already:

```console runnable
$ javac -version
javac 25.0.4.1

$ ls /opt/kafka/libs | grep -E '^(kafka-clients|slf4j|log4j)'
kafka-clients-4.4.0.jar
log4j-1.2-api-2.25.5.jar
log4j-api-2.25.5.jar
log4j-core-2.25.5.jar
log4j-slf4j-impl-2.25.5.jar
slf4j-api-1.7.36.jar
```

- **`kafka-clients-4.4.0.jar`** holds `KafkaProducer`, `KafkaConsumer`, `Admin`, the serializers and the config classes. A real project gets it from Maven Central as `org.apache.kafka:kafka-clients:4.4.0`; it is the only Kafka jar a producer or consumer needs.
- **`slf4j-api`** is the logging API the client writes to, and **`log4j-*`** is the logging implementation Kafka ships behind it. The next lesson configures it.

Every program in this module lives in `~/lab/clients`, compiles into `~/lab/clients/out`, and runs with a 128 MB heap. Create the directory and the topic the lesson uses:

```console runnable
$ mkdir -p ~/lab/clients

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 3
Created topic orders.
```

## A producer

```sh runnable
cat > ~/lab/clients/OrderProducer.java <<'EOF'
import java.util.Properties;
import org.apache.kafka.clients.producer.KafkaProducer;
import org.apache.kafka.clients.producer.ProducerConfig;
import org.apache.kafka.clients.producer.ProducerRecord;
import org.apache.kafka.common.serialization.StringSerializer;

public class OrderProducer {
    public static void main(String[] args) {
        Properties props = new Properties();
        props.put(ProducerConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(ProducerConfig.CLIENT_ID_CONFIG, "order-producer");
        props.put(ProducerConfig.KEY_SERIALIZER_CLASS_CONFIG, StringSerializer.class);
        props.put(ProducerConfig.VALUE_SERIALIZER_CLASS_CONFIG, StringSerializer.class);
        props.put(ProducerConfig.ACKS_CONFIG, "all");

        try (KafkaProducer<String, String> producer = new KafkaProducer<>(props)) {
            for (int i = 1; i <= 6; i++) {
                String key = "customer-" + (i % 3);
                String value = "order " + i;
                ProducerRecord<String, String> record = new ProducerRecord<>("orders", key, value);
                producer.send(record, (metadata, exception) -> {
                    if (exception != null) {
                        System.err.println("failed " + key + ": " + exception);
                    } else {
                        System.out.printf("sent %s=%s to %s-%d at offset %d%n",
                            key, value, metadata.topic(), metadata.partition(), metadata.offset());
                    }
                });
            }
            producer.flush();
            System.out.println("flushed");
        }
        System.out.println("closed");
    }
}
EOF
```

`cat > file <<'EOF'` writes every line up to `EOF` into the file; the quotes around `'EOF'` stop the shell from touching `$` or anything else inside, so the Java arrives as written.

What each part does:

- **The imports** name the classes the file uses. Everything here comes from `kafka-clients`, except `java.util.Properties`.
- **`public class OrderProducer` with a `main` method.** The file is named after its public class, as Java requires, and `java ... OrderProducer` runs `main`.
- **`Properties props`**: the configuration, the same `name=value` settings as the [producer configs](https://kafka.apache.org/44/configuration/producer-configs/) page and every `--command-config` file. **`ProducerConfig`** holds each name as a constant: `ProducerConfig.ACKS_CONFIG` is the string `"acks"`, so a misspelt constant fails to compile, where a misspelt string would be silently ignored (the next lesson shows that).
- **`bootstrap.servers`**: the brokers to start from. **`client.id`**: the name in broker logs, quotas and metrics.
- **`key.serializer`, `value.serializer`**: required; they turn the `String` key and value into bytes ([[producer-basics]]). The class object works as well as its name.
- **`acks=all`**: wait for every in-sync replica. It is already the default since 3.0, as is `enable.idempotence=true` ([[delivery-guarantees]]); writing it states the intent.
- **`new KafkaProducer<>(props)`** starts the buffer pool and the sender thread. The producer is thread safe; an application makes one and shares it.
- **`try (...) { }`** is Java's try-with-resources: the producer is closed at the end of the block, even after an exception. Of `close()`, the Javadoc says: "This method blocks until all previously sent requests complete" ([Javadoc](https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/producer/KafkaProducer.html)).
- **`String key = "customer-" + (i % 3)`**: three keys, `customer-1`, `customer-2`, `customer-0`, each used twice. The same key always lands in the same partition, so each customer's orders stay in order.
- **`producer.send(record, callback)`** queues the record and returns at once. The callback is a lambda, `(metadata, exception) -> { ... }`, that the producer runs once the broker has answered: `exception` is `null` on success, and `metadata` says where the record landed. It runs on the sender thread, so it must be quick.
- **`producer.flush()`** sends everything queued and waits for every answer, so all six callbacks have run when it returns.

Compile and run it:

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/clients/out ~/lab/clients/OrderProducer.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/clients/out" OrderProducer
sent customer-0=order 3 to orders-1 at offset 0
sent customer-0=order 6 to orders-1 at offset 1
sent customer-2=order 2 to orders-2 at offset 0
sent customer-2=order 5 to orders-2 at offset 1
sent customer-1=order 1 to orders-0 at offset 0
sent customer-1=order 4 to orders-0 at offset 1
flushed
closed
```

- **`-cp '/opt/kafka/libs/*'`** compiles against every jar in Kafka's `libs`; the quotes keep the shell from expanding `*` itself. **`-d ~/lab/clients/out`** writes `OrderProducer.class` there.
- **`java -Xmx128m`** caps the heap at 128 MB on a node that has 2 GB for everything. At run time the class path needs the jars and the `out` directory, joined by `:`; double quotes let the shell expand `$HOME` but not the `*`.
- **The callbacks do not print in send order.** The six records went into three batches, one per partition, and a batch's callbacks run together when the broker's answer for that partition is handled: here `orders-1` first, then `orders-2`, then `orders-0`. Within a partition the order holds: `order 1` before `order 4`, at offsets 0 and 1.
- **One key per partition is a hash result, not a rule.** murmur2 put each key in its own partition here; with other keys two could share one.
- **`flushed` comes after every `sent`**, and **`closed`** after the try block ends. Nothing else is printed: with no Log4j configuration on the class path, the client logs errors only.

## A consumer

```sh runnable
cat > ~/lab/clients/OrderReader.java <<'EOF'
import java.time.Duration;
import java.util.List;
import java.util.Properties;
import org.apache.kafka.clients.consumer.ConsumerConfig;
import org.apache.kafka.clients.consumer.ConsumerRecord;
import org.apache.kafka.clients.consumer.ConsumerRecords;
import org.apache.kafka.clients.consumer.KafkaConsumer;
import org.apache.kafka.common.serialization.StringDeserializer;

public class OrderReader {
    public static void main(String[] args) {
        int expected = Integer.parseInt(args[0]);
        Properties props = new Properties();
        props.put(ConsumerConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(ConsumerConfig.GROUP_ID_CONFIG, "order-readers");
        props.put(ConsumerConfig.KEY_DESERIALIZER_CLASS_CONFIG, StringDeserializer.class);
        props.put(ConsumerConfig.VALUE_DESERIALIZER_CLASS_CONFIG, StringDeserializer.class);
        props.put(ConsumerConfig.AUTO_OFFSET_RESET_CONFIG, "earliest");
        props.put(ConsumerConfig.ENABLE_AUTO_COMMIT_CONFIG, false);

        long deadline = System.currentTimeMillis() + 15000;
        int seen = 0;
        try (KafkaConsumer<String, String> consumer = new KafkaConsumer<>(props)) {
            consumer.subscribe(List.of("orders"));
            while (seen < expected && System.currentTimeMillis() < deadline) {
                ConsumerRecords<String, String> records = consumer.poll(Duration.ofMillis(500));
                for (ConsumerRecord<String, String> r : records) {
                    System.out.printf("%s-%d@%d %s=%s%n",
                        r.topic(), r.partition(), r.offset(), r.key(), r.value());
                    seen++;
                }
                if (records.count() > 0) {
                    consumer.commitSync();
                }
            }
        }
        System.out.println("read " + seen + " of " + expected);
    }
}
EOF
```

What is new:

- **`args[0]`** is the first word after the class name on the command line: how many records to wait for.
- **`group.id = order-readers`**: the consumer group. Without it, `subscribe()` is refused; group management, partition assignment and committed offsets all hang on it ([[consumer-groups]]).
- **The deserializers** mirror the producer's serializers.
- **`auto.offset.reset = earliest`**: where to start when the group has no committed offset yet. The default is `latest`, which would skip the six records already there.
- **`enable.auto.commit = false`**: the default is `true`, committing in the background every `auto.commit.interval.ms` (5 s). Off, the program commits itself, when it chooses.
- **`deadline`**: the loop stops after 15 seconds whatever happens, so a topic with fewer records than expected cannot keep it running for ever. The lab's programs all end on their own.
- **`new KafkaConsumer<>(props)`**. Unlike the producer, "The Kafka consumer is NOT thread-safe" ([Javadoc](https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/KafkaConsumer.html)): one thread owns it. An application that wants parallel consumers runs one per thread.
- **`subscribe(List.of("orders"))`** asks the group for a share of the topic's partitions. Nothing happens on the network yet: joining, assignment and fetching all happen inside `poll()`, and "rebalances will only occur during an active call to poll".
- **`poll(Duration.ofMillis(500))`** returns the records fetched so far, waiting up to 500 ms when there are none. It returns an empty batch, not `null`, when nothing came.
- **`ConsumerRecord`** carries `topic()`, `partition()`, `offset()`, `key()`, `value()`, and also `timestamp()` and `headers()`.
- **`commitSync()`** commits, for every assigned partition, the position after the last record `poll()` returned, and blocks until the broker confirms, the commit fails for good, or `default.api.timeout.ms` (60 s) runs out. "The committed offset should always be the offset of the next message that your application will read" ([Javadoc](https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/KafkaConsumer.html)). Committing after the records have been printed is at-least-once: a crash between printing and committing prints them again on restart ([[consumer-patterns]]).
- **The try block closes the consumer**, which leaves the group at once instead of waiting for the session to time out, so its partitions move to another member quickly.

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/clients/out ~/lab/clients/OrderReader.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/clients/out" OrderReader 6
orders-0@0 customer-1=order 1
orders-0@1 customer-1=order 4
orders-1@0 customer-0=order 3
orders-1@1 customer-0=order 6
orders-2@0 customer-2=order 2
orders-2@1 customer-2=order 5
read 6 of 6
```

Each partition's records come in offset order; the partitions themselves interleave in whatever order their fetches came back. The program stopped as soon as it had six.

The group's committed offsets are on the broker, where any tool can read them:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group order-readers

Consumer group 'order-readers' has no active members.

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
order-readers   orders          0          2               2               0               -               -               -
order-readers   orders          1          2               2               0               -               -               -
order-readers   orders          2          2               2               0               -               -               -
```

- **No active members**: the program closed its consumer and left.
- **`CURRENT-OFFSET` 2** on each partition: the next offset the group will read, which is what `commitSync()` stored. **`LAG` 0**: nothing is left.

Run it again. It has nothing to read, so it waits out its deadline and stops:

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/clients/out" OrderReader 6
read 0 of 6
```

The group resumed at offset 2 on every partition. `auto.offset.reset` played no part this time: it applies only when the group has no committed offset for a partition.

## Stopping a consumer that runs for ever

A real consumer does not stop after N records; it polls until it is told to stop. The KafkaConsumer Javadoc gives the pattern: "The only exception to this rule is wakeup(), which can safely be used from an external thread to interrupt an active operation. In this case, a WakeupException will be thrown from the thread blocking on the operation."

```sh runnable
cat > ~/lab/clients/Follow.java <<'EOF'
import java.time.Duration;
import java.util.List;
import java.util.Properties;
import org.apache.kafka.clients.consumer.ConsumerConfig;
import org.apache.kafka.clients.consumer.ConsumerRecord;
import org.apache.kafka.clients.consumer.KafkaConsumer;
import org.apache.kafka.common.errors.WakeupException;
import org.apache.kafka.common.serialization.StringDeserializer;

public class Follow {
    public static void main(String[] args) {
        Properties props = new Properties();
        props.put(ConsumerConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(ConsumerConfig.GROUP_ID_CONFIG, "order-followers");
        props.put(ConsumerConfig.KEY_DESERIALIZER_CLASS_CONFIG, StringDeserializer.class);
        props.put(ConsumerConfig.VALUE_DESERIALIZER_CLASS_CONFIG, StringDeserializer.class);
        props.put(ConsumerConfig.AUTO_OFFSET_RESET_CONFIG, "earliest");
        props.put(ConsumerConfig.ENABLE_AUTO_COMMIT_CONFIG, false);

        KafkaConsumer<String, String> consumer = new KafkaConsumer<>(props);
        Thread mainThread = Thread.currentThread();
        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            if (mainThread.isAlive()) {
                System.out.println("shutdown requested");
                consumer.wakeup();
                try {
                    mainThread.join(10000);
                } catch (InterruptedException e) {
                    Thread.currentThread().interrupt();
                }
            }
        }));

        long deadline = System.currentTimeMillis() + 120000;
        try {
            consumer.subscribe(List.of("orders"));
            while (System.currentTimeMillis() < deadline) {
                for (ConsumerRecord<String, String> r : consumer.poll(Duration.ofMillis(1000))) {
                    System.out.printf("%s-%d@%d %s%n", r.topic(), r.partition(), r.offset(), r.value());
                }
                consumer.commitSync();
            }
        } catch (WakeupException e) {
            System.out.println("woken up");
        } finally {
            consumer.close();
            System.out.println("closed");
        }
    }
}
EOF
```

- **`Runtime.getRuntime().addShutdownHook(thread)`** registers a thread the JVM starts when it is asked to stop: Ctrl-C, or a SIGTERM from `kill`, systemd or Kubernetes. `kill -9` skips it.
- **The hook calls `consumer.wakeup()`**, the one consumer method that is safe from another thread. If the main thread is inside `poll()` or `commitSync()`, that call throws `WakeupException` at once; if it is between calls, the next one throws.
- **`mainThread.join(10000)`** makes the hook wait, up to 10 s, until the main thread has closed the consumer. Without it the JVM could exit before `close()` has left the group, and the group would wait out the session timeout.
- **`if (mainThread.isAlive())`**: when the program ends on its own, the JVM runs the hooks after `main` has returned and the consumer is closed; then there is nothing to wake.
- **`catch (WakeupException e)`** is the normal exit path, not an error. **`finally`** always closes the consumer, which commits nothing by itself here but leaves the group cleanly.
- **The 120-second deadline** is the lab's safety net; a real service would loop with `while (true)`.

Run it in the background, give it a new record, then stop it as an operator would:

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/clients/out ~/lab/clients/Follow.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/clients/out" Follow > ~/lab/clients/follow.log 2>&1 &

$ i=0; until [ "$(grep -c '^orders-' ~/lab/clients/follow.log)" -ge 6 ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done

$ printf 'customer-9:order 7\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders --property parse.key=true --property key.separator=:
Warning: --property is deprecated and will be removed in a future version. Use --reader-property instead.

$ i=0; until grep -q 'order 7' ~/lab/clients/follow.log || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done

$ pkill -f 'clients/out Follow'

$ i=0; while pgrep -f 'clients/out Follow' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done; cat ~/lab/clients/follow.log
orders-0@0 order 1
orders-0@1 order 4
orders-1@0 order 3
orders-1@1 order 6
orders-2@0 order 2
orders-2@1 order 5
orders-2@2 order 7
shutdown requested
woken up
closed
```

- The first wait loop counts the lines that start with `orders-` until there are six: the new group has joined and read the old records. Each loop gives up after 30 tries, so a missing state cannot hang the lab.
- The console producer's `Warning:` line is about its own options: `--property` still works in 4.4 but is deprecated in favour of `--reader-property`. It printed no `>` prompt, because its input was a pipe.
- **`order 7`** arrived while the consumer was polling and was printed within a second. Its key `customer-9` hashes to partition 2, so it is `orders-2@2`, after `order 2` and `order 5`.
- **`pkill -f 'clients/out Follow'`** sends SIGTERM to the process whose command line contains that text. The JVM started the hook: `shutdown requested`, then the main thread's `poll()` threw (`woken up`), the `finally` closed the consumer (`closed`), the hook's `join` returned, and the JVM exited.

The shell may also print a line such as `[1]  + exit 143  java ...` for the background job: 143 is 128 + 15, the status of a process ended by SIGTERM, even one that shut down cleanly.

```mistakes
- **Sharing one KafkaConsumer between threads.** It is not thread safe; only `wakeup()` may be called from another thread.
- **Treating `WakeupException` as a failure.** It is how `wakeup()` ends the loop; catch it and close.
- **Never closing the consumer.** The group waits for the session to time out before moving its partitions, and the last positions are never committed.
- **Committing before processing.** A crash after the commit and before the work loses those records; commit after.
- **Relying on `auto.offset.reset` for a group that already committed.** It only applies to partitions with no committed offset.
- **Forgetting `flush()` or `close()` on the producer.** Records still in the buffer are lost when the program exits.
```

## Practice

```quiz
id: jc-reference
question: Why is the Java client the reference that other Kafka clients are compared with?
options:
  - It is the fastest client
  - text: It is the only client the Kafka project maintains, released with the broker, and the tools in bin/ are built on it
    correct: true
  - It is the only client that supports consumer groups
  - Other clients are generated from its source
explain: The others are independent projects that implement the same protocol on their own schedule.
```

```quiz
id: jc-callback-order
question: A program sends six records to three partitions, two per partition, then calls flush(). In what order do the six callbacks run?
options:
  - Exactly in send order
  - In random order, even within a partition
  - text: Per partition batch as each is answered; within one partition in send order
    correct: true
  - Only after close()
explain: Callbacks for records to the same partition run in the order the records were sent.
```

```quiz
id: jc-thread
question: Which KafkaConsumer method may be called from a thread other than the one that polls?
options:
  - commitSync()
  - close()
  - text: wakeup()
    correct: true
  - subscribe()
explain: wakeup() makes the blocked or next call on the polling thread throw WakeupException.
```

```quiz
id: jc-commit
question: The consumer has just printed the record at offset 41 of a partition and calls commitSync(). What offset is committed for that partition?
options:
  - "41"
  - text: "42, the next offset to read"
    correct: true
  - The log end offset
  - Nothing until close()
explain: A committed offset is the position of the next record the group will read.
```

```quiz
id: jc-reset
question: The group order-readers has committed offset 2 on every partition. It is started again with auto.offset.reset=earliest. Where does it start?
options:
  - At offset 0, because of earliest
  - text: At offset 2, its committed position
    correct: true
  - At the log end
  - It asks the user
explain: auto.offset.reset only applies when the group has no committed offset for a partition.
```

```task
id: jc-ship
title: A producer of your own
goal: |
  Write a Java producer `Ship` in `~/lab/clients/Ship.java` that sends four records to the topic `shipments` (two partitions, created by the setup): keys `box-1` to `box-4`, each with the value `packed`. Use `acks=all`, print where each record landed from its callback, then flush and close.

  Compile it into `~/lab/clients/out` and run it.
folder: /home/learner/lab/clients
setup: |
  @include shared/clients.sh
  fresh_topic shipments 2
  mkdir -p /home/learner/lab/clients
  rm -f /home/learner/lab/clients/out/Ship.class
hints:
  - "Start from `OrderProducer.java`: change the class name, the topic, the loop to `i <= 4` and the key to `\"box-\" + i`."
  - "`javac -cp '/opt/kafka/libs/*' -d ~/lab/clients/out ~/lab/clients/Ship.java`, then `java -Xmx128m -cp \"/opt/kafka/libs/*:$HOME/lab/clients/out\" Ship`."
checks:
  - name: Ship.class was compiled
    run: test -f /home/learner/lab/clients/out/Ship.class && echo yes
    expect: "yes"
  - name: shipments holds box-1 to box-4, each packed
    run: kcat -b localhost:9092 -C -t shipments -o beginning -e -q -f '%k=%s\n' 2>/dev/null | sort
    expect: |
      box-1=packed
      box-2=packed
      box-3=packed
      box-4=packed
    within: 20
solution: |
  mkdir -p ~/lab/clients
  cat > ~/lab/clients/Ship.java <<'EOF'
  import java.util.Properties;
  import org.apache.kafka.clients.producer.KafkaProducer;
  import org.apache.kafka.clients.producer.ProducerConfig;
  import org.apache.kafka.clients.producer.ProducerRecord;
  import org.apache.kafka.common.serialization.StringSerializer;

  public class Ship {
      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(ProducerConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(ProducerConfig.KEY_SERIALIZER_CLASS_CONFIG, StringSerializer.class);
          props.put(ProducerConfig.VALUE_SERIALIZER_CLASS_CONFIG, StringSerializer.class);
          props.put(ProducerConfig.ACKS_CONFIG, "all");
          try (KafkaProducer<String, String> producer = new KafkaProducer<>(props)) {
              for (int i = 1; i <= 4; i++) {
                  String key = "box-" + i;
                  producer.send(new ProducerRecord<>("shipments", key, "packed"), (metadata, exception) -> {
                      if (exception != null) {
                          System.err.println("failed " + key + ": " + exception);
                      } else {
                          System.out.printf("%s to %s-%d at %d%n", key, metadata.topic(), metadata.partition(), metadata.offset());
                      }
                  });
              }
              producer.flush();
          }
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/clients/out ~/lab/clients/Ship.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/clients/out" Ship
```

```task
id: jc-count
title: A consumer that commits
goal: |
  The topic `parcels` (two partitions) holds five records, written by the setup. Write a Java consumer `Count` in `~/lab/clients/Count.java`, in the group `parcel-count`, that reads them from the beginning, commits with `commitSync()` with auto-commit off, stops once it has five records or after 20 seconds, and closes.

  Compile and run it, so that the group `parcel-count` has committed all five.
folder: /home/learner/lab/clients
setup: |
  @include shared/clients.sh
  drop_group parcel-count
  fresh_topic parcels 2
  printf 'p1:a\np2:b\np3:c\np4:d\np5:e\n' | kcat -b localhost:9092 -P -t parcels -K: -X partitioner=murmur2_random
  wait_end_offset parcels 5
  mkdir -p /home/learner/lab/clients
hints:
  - "Start from `OrderReader.java`: change the class name, the group id, the topic and the deadline."
  - "`auto.offset.reset=earliest` makes a new group start at the beginning; `enable.auto.commit=false` leaves committing to you."
  - "Run it with `java -Xmx128m -cp \"/opt/kafka/libs/*:$HOME/lab/clients/out\" Count 5` if your program takes the count as an argument."
checks:
  - name: Count.class was compiled
    run: test -f /home/learner/lab/clients/out/Count.class && echo yes
    expect: "yes"
  - name: the group parcel-count committed all five records
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group parcel-count 2>/dev/null | awk '$2 == "parcels" {s += $4} END {print s + 0}'
    expect: "5"
    within: 30
  - name: the group has no active members (the consumer closed)
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group parcel-count --members 2>&1 | grep -c 'has no active members'
    expect: "1"
    within: 30
solution: |
  mkdir -p ~/lab/clients
  cat > ~/lab/clients/Count.java <<'EOF'
  import java.time.Duration;
  import java.util.List;
  import java.util.Properties;
  import org.apache.kafka.clients.consumer.ConsumerConfig;
  import org.apache.kafka.clients.consumer.ConsumerRecord;
  import org.apache.kafka.clients.consumer.ConsumerRecords;
  import org.apache.kafka.clients.consumer.KafkaConsumer;
  import org.apache.kafka.common.serialization.StringDeserializer;

  public class Count {
      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(ConsumerConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(ConsumerConfig.GROUP_ID_CONFIG, "parcel-count");
          props.put(ConsumerConfig.KEY_DESERIALIZER_CLASS_CONFIG, StringDeserializer.class);
          props.put(ConsumerConfig.VALUE_DESERIALIZER_CLASS_CONFIG, StringDeserializer.class);
          props.put(ConsumerConfig.AUTO_OFFSET_RESET_CONFIG, "earliest");
          props.put(ConsumerConfig.ENABLE_AUTO_COMMIT_CONFIG, false);
          long deadline = System.currentTimeMillis() + 20000;
          int seen = 0;
          try (KafkaConsumer<String, String> consumer = new KafkaConsumer<>(props)) {
              consumer.subscribe(List.of("parcels"));
              while (seen < 5 && System.currentTimeMillis() < deadline) {
                  ConsumerRecords<String, String> records = consumer.poll(Duration.ofMillis(500));
                  for (ConsumerRecord<String, String> r : records) {
                      System.out.println(r.key() + "=" + r.value());
                      seen++;
                  }
                  if (records.count() > 0) {
                      consumer.commitSync();
                  }
              }
          }
          System.out.println("read " + seen);
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/clients/out ~/lab/clients/Count.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/clients/out" Count
```
