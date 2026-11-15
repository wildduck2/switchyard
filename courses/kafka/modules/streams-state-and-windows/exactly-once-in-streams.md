---
id: exactly-once-in-streams
title: Exactly-once in Streams
summary: "One setting, processing.guarantee=exactly_once_v2, puts each Streams commit in a Kafka transaction: the output records, the state store's changelog writes and the input offsets commit together or not at all. Crash a counting program in the middle of a transaction, restart it, and read its output at both isolation levels: the aborted attempt is still in the log, and a read_committed reader sees every count once."
minutes: 35
objectives:
  - Turn on exactly-once with processing.guarantee=exactly_once_v2 and say what it puts in one transaction
  - Find the transactional.id Streams uses and follow its transaction with kafka-transactions.sh
  - Crash a program inside a transaction and see the restart abort it, wipe the store and reprocess
  - Read the output with --isolation-level read_uncommitted and read_committed, and explain the difference
  - Explain commit.interval.ms under exactly-once, the transaction timeout, the broker requirements, and what stays outside the guarantee
sources:
  - title: "Configuring a Streams application: processing.guarantee"
    url: https://kafka.apache.org/44/streams/developer-guide/config-streams/
  - title: "Kafka Streams: core concepts (processing guarantees)"
    url: https://kafka.apache.org/44/streams/core-concepts/
  - title: "ActiveTaskCreator.java (4.4.0): the Streams producer's transactional.id"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/streams/src/main/java/org/apache/kafka/streams/processor/internals/ActiveTaskCreator.java
  - title: "StreamsConfig.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/streams/src/main/java/org/apache/kafka/streams/StreamsConfig.java
resources:
  - title: "KIP-447: Producer scalability for exactly once semantics"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-447%3A+Producer+scalability+for+exactly+once+semantics
    kind: spec
    note: Why exactly_once_v2 needs one producer per thread instead of one per task.
  - title: "KIP-129: Streams exactly-once semantics"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-129%3A+Streams+Exactly-Once+Semantics
    kind: spec
    note: The original design, with the failure cases it covers.
---

## One setting

[[transactions-and-exactly-once]] wrote the consume-transform-produce loop by hand: `initTransactions`, `beginTransaction`, send, `sendOffsetsToTransaction`, `commitTransaction`, and the error handling around each. Kafka Streams has that loop inside, behind one setting:

```java
props.put(StreamsConfig.PROCESSING_GUARANTEE_CONFIG, StreamsConfig.EXACTLY_ONCE_V2);
```

`processing.guarantee` takes `at_least_once` (the default) or `exactly_once_v2`, and nothing else: 4.0 removed `exactly_once`, the first version of exactly-once with one producer per task, and `exactly_once_beta`, the old name of v2 ([config](https://kafka.apache.org/44/streams/developer-guide/config-streams/), [upgrade guide](https://kafka.apache.org/44/streams/upgrade-guide/)). Some paragraphs of the config page still call them deprecated, but the 4.4 code rejects both. With `exactly_once_v2`, "updates on the state stores, and writes to the output topics will be completed atomically", and the results are "reflected exactly once in the output Kafka topic" ([core concepts](https://kafka.apache.org/44/streams/core-concepts/)).

What one commit puts in one transaction:

| Write | Topic |
| --- | --- |
| the output records | the sink topics |
| every update of every state store | the stores' changelog topics |
| records on their way between sub-topologies | the repartition topics |
| how far the input has been read | the group's offsets in `__consumer_offsets` |

All of them commit, or none. If the application dies in between, the next owner of the task aborts the open transaction, restores its stores from changelogs that hold only committed writes, and starts from the committed input offsets, so the aborted work is redone once and only its committed version is visible. And because Streams' own consumers read with `isolation.level=read_committed` under exactly-once, a chain of Streams applications passes the guarantee along.

## The lab

A count per key, made exactly-once, with a way to crash it on purpose:

```console runnable
$ mkdir -p ~/lab/streams

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic eos-in --partitions 1
Created topic eos-in.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic eos-out --partitions 1
Created topic eos-out.
```

```sh runnable
cat > ~/lab/streams/EosCount.java <<'EOF'
import org.apache.kafka.clients.producer.ProducerConfig;
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.common.utils.Bytes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.kstream.Materialized;
import org.apache.kafka.streams.state.KeyValueStore;

import java.io.File;
import java.util.Properties;

public class EosCount {
    public static void main(String[] args) {
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-eos");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
        props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);
        props.put(StreamsConfig.PROCESSING_GUARANTEE_CONFIG, StreamsConfig.EXACTLY_ONCE_V2);
        // lab only: hold each transaction open for up to 10 minutes
        props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 600000);
        props.put(StreamsConfig.producerPrefix(ProducerConfig.TRANSACTION_TIMEOUT_CONFIG), 900000);

        File armed = new File(System.getProperty("user.home"), "lab/streams/crash-armed");
        StreamsBuilder builder = new StreamsBuilder();
        builder.<String, String>stream("eos-in")
            .peek((key, value) -> {
                if (value.equals("crash") && armed.delete()) {
                    System.out.println("crashing on " + key);
                    Runtime.getRuntime().halt(1);
                }
            })
            .groupByKey()
            .count(Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as("counts"))
            .toStream()
            .mapValues(count -> Long.toString(count))
            .to("eos-out");

        KafkaStreams streams = new KafkaStreams(builder.build(), props);
        Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
        streams.start();
    }
}
EOF
```

- **`PROCESSING_GUARANTEE_CONFIG, EXACTLY_ONCE_V2`**: the setting.
- **`COMMIT_INTERVAL_MS_CONFIG, 600000`**: under exactly-once a commit is a transaction commit, and its default interval drops from 30 seconds to **100 ms**, so results reach `read_committed` readers within a tenth of a second. The lab sets ten minutes so that a transaction stays open while you look at it. Never do this outside a lab.
- **`producerPrefix(ProducerConfig.TRANSACTION_TIMEOUT_CONFIG)`** is `producer.transaction.timeout.ms`, a setting for the producers Streams creates. Under exactly-once Streams lowers it to 10 seconds by default; a commit interval longer than the transaction timeout fails at start with `IllegalArgumentException: Transaction timeout 10000 was set lower than streams commit interval 600000`, because the broker would abort every transaction before its commit ([StreamsConfig](https://raw.githubusercontent.com/apache/kafka/4.4.0/streams/src/main/java/org/apache/kafka/streams/StreamsConfig.java)). 900000, 15 minutes, is the broker's `transaction.max.timeout.ms` default, the most a producer may ask for.
- **`peek`** runs a function on each record and passes it on unchanged. Here: if the value is `crash` and the file `~/lab/streams/crash-armed` existed (`delete()` returns `true` only if it deleted it), print a line and **`Runtime.getRuntime().halt(1)`**: end the JVM at once, without shutdown hooks, as a power cut or `kill -9` would. Deleting the file first means the crash happens once, not again on every restart.
- **`count(Materialized...as("counts"))`** counts per key into the store `counts`, whose changelog is `lab-eos-counts-changelog`.

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/EosCount.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" EosCount > ~/lab/streams/eos.log 2>&1 &

$ printf 'a:x\nb:x\na:x\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic eos-in --reader-property parse.key=true --reader-property key.separator=:
```

## An open transaction

The three counts are in the output topic, inside a transaction that has not committed:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic eos-out --from-beginning --isolation-level read_uncommitted --max-messages 3 --timeout-ms 60000 --formatter-property print.key=true 2>/dev/null
a	1
b	1
a	2

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic eos-out --from-beginning --isolation-level read_committed --timeout-ms 10000 --formatter-property print.key=true 2>&1 | tail -1
Processed a total of 0 messages
```

- **`--isolation-level read_uncommitted`**, the console consumer's default and the Java consumer's, reads everything in the log up to the high watermark, open transactions included: three counts.
- **`--isolation-level read_committed`** reads only up to the **last stable offset**, the first offset of the oldest open transaction, here 0, so nothing ([[transactions-and-exactly-once]]). It waits ten seconds and stops; `2>&1 | tail -1` keeps only its summary line.

The transaction itself:

```console runnable
$ kafka-transactions.sh --bootstrap-server localhost:9092 list
TransactionalId                               	Coordinator	ProducerId	TransactionState	
lab-eos-d6a46ccf-9d91-45ee-95a3-85b079a7b261-1	1          	1         	Ongoing         	

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic eos-out
eos-out:0:3
```

- **`lab-eos-<process id>-1`**: Streams builds its producer's `transactional.id` as `application.id + "-" + processId + "-" + threadIdx` ([ActiveTaskCreator](https://raw.githubusercontent.com/apache/kafka/4.4.0/streams/src/main/java/org/apache/kafka/streams/processor/internals/ActiveTaskCreator.java)). The process id is the UUID in `kafka-streams-process-metadata` under the state directory, kept across restarts when the application has a persistent store, so a restarted instance uses the same `transactional.id`. `1` is the stream thread. One producer per thread is what `_v2` means: version 1 needed one per task, and so thousands of producers in a large application (KIP-447).
- **`Coordinator`** `1` is the broker that coordinates the transaction, the node's only one, and **`ProducerId`** `1` is the id the broker gave this producer.
- **`Ongoing`**: the transaction is open, as it will be for up to ten minutes.
- **End offset 3**: three records, no marker yet.

## Crash inside the transaction

Arm the crash and send it:

```console runnable
$ touch ~/lab/streams/crash-armed

$ printf 'a:crash\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic eos-in --reader-property parse.key=true --reader-property key.separator=:

$ i=0; while pgrep -f 'streams/out EosCount' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done; cat ~/lab/streams/eos.log
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by org.rocksdb.RocksDB in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/rocksdbjni-10.1.3.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

crashing on a

$ kafka-transactions.sh --bootstrap-server localhost:9092 list
TransactionalId                               	Coordinator	ProducerId	TransactionState	
lab-eos-d6a46ccf-9d91-45ee-95a3-85b079a7b261-1	1          	1         	Ongoing         	
```

The four `WARNING` lines at the top of the log are the JDK's, not the program's: Java 25 warns when a library loads native code, here RocksDB as the store opened. They are harmless. After them comes the program's own `crashing on a`, the last thing it printed.

The process is gone, its transaction is not: the coordinator has no idea the producer died, and will abort the transaction only when its 15-minute timeout passes, or when a producer with the same `transactional.id` starts. Meanwhile every `read_committed` reader of `eos-out` is stuck at offset 0. That is the price of a long commit interval, and the reason for the 100 ms default and the 10-second transaction timeout under exactly-once.

## Restart

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" EosCount > ~/lab/streams/eos2.log 2>&1 &

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic eos-out --from-beginning --isolation-level read_uncommitted --max-messages 7 --timeout-ms 60000 --formatter-property print.key=true 2>/dev/null
a	1
b	1
a	2
a	1
b	1
a	2
a	3

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic eos-out
eos-out:0:8
```

What the restart did, in order:

1. It read the same process id from the state directory, so its producer had the same `transactional.id`. **`initTransactions`** with that id told the coordinator to abort the open transaction and fence the old producer: an **ABORT marker** went into `eos-out` at offset 3. The producer kept its id, still `1` in the last listing below, with a higher epoch, and the epoch is what fences the old one.
2. Its task's store was not trusted: under exactly-once, after a crash, the RocksDB data may hold writes whose transaction aborted. Streams **wiped the store** and restored it from `lab-eos-counts-changelog`, reading only committed records. There were none, so the store started empty. (This wipe is what 4.4's transactional state stores avoid; this module's first lesson describes them.)
3. The group had no committed offset for `eos-in`, so it read from the start and processed all four records again: `a 1`, `b 1`, `a 2` and, the crash file now gone, `a 3` for the record `a:crash`.

The log now has 3 aborted records, a marker and 4 new ones: end offset 8. The new four are in a new open transaction. Stop the program cleanly, and `close()` commits it:

```console runnable
$ pkill -f 'streams/out EosCount'

$ i=0; while pgrep -f 'streams/out EosCount' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic eos-out --from-beginning --isolation-level read_committed --timeout-ms 10000 --formatter-property print.key=true 2>/dev/null
a	1
b	1
a	2
a	3

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic eos-out --from-beginning --isolation-level read_uncommitted --timeout-ms 10000 2>/dev/null | wc -l
7

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic eos-out
eos-out:0:9

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group lab-eos 2>/dev/null | awk '$2 == "eos-in" {print $2, $4, $5, $6}'
eos-in 4 4 0

$ kafka-transactions.sh --bootstrap-server localhost:9092 list
TransactionalId                               	Coordinator	ProducerId	TransactionState	
lab-eos-d6a46ccf-9d91-45ee-95a3-85b079a7b261-1	1          	1         	CompleteCommit  	
```

- **`read_committed`: four counts, each once**, the counts of a run that processed four records. The aborted `a 1`, `b 1`, `a 2` are hidden.
- **`read_uncommitted`: seven records.** The aborted attempt is still in the log; a reader at the default isolation level sees duplicates, the first `a 2` followed by a second `a 1`. Exactly-once output exists only for readers that ask for it.
- **End offset 9**: the COMMIT marker took the last offset.
- **The group's offset on `eos-in` is 4, lag 0**, committed in the same transaction as the output.
- **`CompleteCommit`**: the transaction finished. The id stays listed until it expires (`transactional.id.expiration.ms`, 7 days by default).

## What it does not cover

- **Anything outside Kafka.** The program's `crashing on a` line, an email, an HTTP call, a row written to a database: they run once per attempt, aborted or not. Do side effects from a `read_committed` consumer downstream, idempotently, or through a sink connector that is exactly-once on its own side ([[kafka-connect]]).
- **Readers at `read_uncommitted`.** As above. Every consumer of a Streams application's output topics, and of its changelogs if anything reads them, needs `isolation.level=read_committed`. The Java client defaults to `read_uncommitted`; librdkafka-based clients default to `read_committed`.
- **The first producer.** Records written twice into the input by a producer that retried without idempotence are two records to Streams. Exactly-once starts at the input topic.
- **Latency.** A `read_committed` reader sees results only after the commit, up to `commit.interval.ms` later, and an open transaction holds back everything behind it on its partitions.

The costs: a transaction commit every 100 ms per thread, markers in every partition written, and a store wipe and full restore after every crash unless `enable.transactional.statestores` is on. On the broker side, exactly-once needs brokers of 2.5 or newer, and "by default exactly-once processing requires a cluster of at least three brokers". The docs' advice is replication factor 3 with `min.insync.replicas=2` for every topic involved: `__transaction_state`, `__consumer_offsets`, the internal topics (set with `replication.factor` and the topic prefix settings) and your own ([config](https://kafka.apache.org/44/streams/developer-guide/config-streams/)). The lab's single broker sets `transaction.state.log.replication.factor=1` and `transaction.state.log.min.isr=1`, the docs' setting for development, which is the only reason it works here.

```mistakes
- **Turning on exactly_once_v2 and reading the output at read_uncommitted.** Aborted attempts show up as duplicates; downstream consumers need `read_committed`.
- **A long commit.interval.ms under exactly-once.** Results stay invisible until the commit, and a crashed instance blocks read_committed readers until the transaction times out.
- **A transaction timeout shorter than the commit interval.** Streams refuses to start: every transaction would be aborted.
- **Expecting side effects to run once.** Only Kafka writes are in the transaction.
- **Running exactly-once on a cluster whose `__transaction_state` has replication factor 1.** The lab's single node does; a production cluster loses its transactions with that broker.
- **Running two instances with the same state directory.** They would share a process id and a transactional.id; Streams locks the directory and refuses.
```

## Practice

```quiz
id: eo-what-atomic
question: Under `exactly_once_v2`, which writes does one Streams commit make atomic? Choose all that apply.
options:
  - text: The output records
    correct: true
  - text: The state stores' changelog writes
    correct: true
  - text: The input offsets
    correct: true
  - An HTTP call made in `peek`
explain: Everything Streams writes to Kafka goes into the thread's transaction; nothing else does.
```

```quiz
id: eo-commit-default
question: What is the default `commit.interval.ms` under `exactly_once_v2`, and why is it so short?
options:
  - 30 seconds, the same as at-least-once
  - text: 100 ms, because results reach read_committed readers only when their transaction commits
    correct: true
  - 10 seconds, the transaction timeout
  - 0, every record is its own transaction
explain: At-least-once keeps 30 seconds, since its output is visible at once.
```

```quiz
id: eo-txn-id
question: How does Kafka Streams make sure a restarted instance aborts the transaction its crashed predecessor left open?
options:
  - It calls kafka-transactions.sh abort
  - It waits for the transaction timeout
  - text: It uses the same transactional.id, built from the application.id, the process id kept in the state directory and the thread index, so initTransactions aborts and fences the old one
    correct: true
  - The group coordinator aborts it during the rebalance
explain: That is `application.id-processId-threadIdx` in ActiveTaskCreator.
```

```quiz
id: eo-wipe
question: After a crash under exactly-once without transactional state stores, why does Streams wipe a task's RocksDB store?
options:
  - RocksDB files are corrupted by every crash
  - text: The local store may hold writes from the aborted transaction, which the restore from the committed changelog must not keep
    correct: true
  - The changelog is deleted on abort
  - To free disk space
explain: KIP-892's transactional stores buffer uncommitted writes so the store can be kept.
```

```quiz
id: eo-read-uncommitted
question: The output topic of an exactly-once Streams application holds an aborted attempt and a committed one. What does a console consumer with no `--isolation-level` print?
options:
  - Only the committed records
  - text: Both attempts, because its default is read_uncommitted
    correct: true
  - Nothing until the transactions expire
  - Only the aborted records
explain: The Java consumer, and so the console consumer, default to read_uncommitted.
```

```command
id: eo-read-committed-cmd
question: Read the topic `eos-out` from the beginning with the console consumer, seeing only committed records, and stop after 10 seconds without a record.
accept:
  - kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic eos-out --from-beginning --isolation-level read_committed --timeout-ms 10000
pattern: '^kafka-console-consumer\.sh (?=.*--bootstrap-server localhost:9092)(?=.*--topic eos-out)(?=.*--from-beginning)(?=.*--isolation-level read_committed)(?=.*--timeout-ms 10000).*$'
placeholder: kafka-console-consumer.sh …
```

```task
id: eo-words
title: Count words exactly once
goal: |
  The topic `eos-lines` holds one line, `to be or not to be`. Write `~/lab/streams/EosWords.java`, a word count with `application.id` `lab-eos-words`, state under `~/lab/streams/state`, the record cache off, and `processing.guarantee` `exactly_once_v2` with its default commit interval. It counts the words of `eos-lines` into a store named `words` and writes each count as text to `eos-word-counts`. Leave it running.

  The setup creates both topics and the line.
folder: /home/learner/lab/streams
setup: |
  @include shared/streams.sh
  stop_app EosWords
  drop_app lab-eos-words
  fresh_topic eos-lines 1
  fresh_topic eos-word-counts 1
  printf 'to be or not to be\n' | $kbin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic eos-lines >/dev/null 2>&1
  mkdir -p /home/learner/lab/streams
hints:
  - "Start from WordCount in [[kafka-streams-basics]], add `props.put(StreamsConfig.PROCESSING_GUARANTEE_CONFIG, StreamsConfig.EXACTLY_ONCE_V2)`, and write the counts with `mapValues(c -> Long.toString(c))`."
  - "Leave `commit.interval.ms` out: under exactly-once it defaults to 100 ms."
  - "Check with `--isolation-level read_committed`."
checks:
  - name: a read_committed reader sees the final count of every word
    run: |
      kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic eos-word-counts --from-beginning --isolation-level read_committed --timeout-ms 8000 --formatter-property print.key=true 2>/dev/null | awk -F'\t' '{c[$1] = $2} END {for (w in c) print w "=" c[w]}' | sort
    expect: |
      be=2
      not=1
      or=1
      to=2
    within: 90
  - name: the application writes in transactions (a transactional.id lab-eos-words-...)
    run: |
      kafka-transactions.sh --bootstrap-server localhost:9092 list 2>/dev/null | awk '$1 ~ /^lab-eos-words-/ {f = 1} END {print (f ? "found" : "none")}'
    expect: found
    within: 30
  - name: eos-word-counts holds transaction markers after its records
    run: |
      n=$(kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic eos-word-counts --from-beginning --isolation-level read_committed --timeout-ms 8000 2>/dev/null | wc -l)
      e=$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic eos-word-counts 2>/dev/null | awk -F: '{s += $3} END {print s + 0}')
      [ "$n" -gt 0 ] && [ "$e" -gt "$n" ] && echo markers || echo none
    expect: markers
    within: 30
solution: |
  cat > ~/lab/streams/EosWords.java <<'EOF'
  import org.apache.kafka.common.serialization.Serdes;
  import org.apache.kafka.common.utils.Bytes;
  import org.apache.kafka.streams.KafkaStreams;
  import org.apache.kafka.streams.StreamsBuilder;
  import org.apache.kafka.streams.StreamsConfig;
  import org.apache.kafka.streams.kstream.Materialized;
  import org.apache.kafka.streams.state.KeyValueStore;

  import java.util.Arrays;
  import java.util.Locale;
  import java.util.Properties;

  public class EosWords {
      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-eos-words");
          props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
          props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);
          props.put(StreamsConfig.PROCESSING_GUARANTEE_CONFIG, StreamsConfig.EXACTLY_ONCE_V2);

          StreamsBuilder builder = new StreamsBuilder();
          builder.<String, String>stream("eos-lines")
              .flatMapValues(line -> Arrays.asList(line.toLowerCase(Locale.ROOT).split("\\W+")))
              .groupBy((key, word) -> word)
              .count(Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as("words"))
              .toStream()
              .mapValues(count -> Long.toString(count))
              .to("eos-word-counts");

          KafkaStreams streams = new KafkaStreams(builder.build(), props);
          Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
          streams.start();
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/EosWords.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" EosWords > ~/lab/streams/eoswords.log 2>&1 &
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic eos-word-counts --from-beginning --isolation-level read_committed --max-messages 6 --timeout-ms 60000 --formatter-property print.key=true 2>/dev/null
```
