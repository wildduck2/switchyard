---
id: choosing-an-engine
title: Choosing an engine
summary: "No engine wins everywhere. Weigh latency, state size, deployment, team skills, the scope of exactly-once, SQL against code and the cost of running it, in a decision table, then work through six cases. Run a Kafka Streams program under exactly_once_v2, find its transactions and read its output as a read_committed consumer, to see what exactly-once covers and what it does not. End with a comparison across Kafka Streams, Flink, Spark, ksqlDB, Redpanda data transforms, Pulsar Functions and the managed services."
minutes: 40
objectives:
  - Weigh latency, state size, deployment, team skills, exactly-once scope, SQL against code and operating cost for a stream processing job
  - Use a decision table to choose between a consumer loop, Kafka Streams, Flink, Spark Structured Streaming and SQL engines, and justify the choice for worked cases
  - Explain what exactly-once covers in each engine, and why side effects outside Kafka need idempotency in all of them
  - Run a Kafka Streams program with processing.guarantee=exactly_once_v2, find its transactional ids with kafka-transactions.sh and read its output with read_committed
  - Compare Kafka Streams, Flink, Spark, ksqlDB, Redpanda data transforms, Pulsar Functions and the managed services, and say when you would pick each
sources:
  - title: "Kafka Streams: core concepts (processing guarantees)"
    url: https://kafka.apache.org/44/streams/core-concepts/
  - title: "Configuring a Streams application (processing.guarantee)"
    url: https://kafka.apache.org/44/streams/developer-guide/config-streams/
  - title: "Amazon Managed Service for Apache Flink: what it is"
    url: https://docs.aws.amazon.com/managed-flink/latest/java/what-is.html
  - title: "Dataflow: streaming pipelines"
    url: https://docs.cloud.google.com/dataflow/docs/concepts/streaming-pipelines
  - title: "Dataflow: streaming modes"
    url: https://docs.cloud.google.com/dataflow/docs/guides/streaming-modes
  - title: "Dataflow: read from Apache Kafka"
    url: https://docs.cloud.google.com/dataflow/docs/guides/read-from-kafka
  - title: "Introduction to Azure Stream Analytics"
    url: https://learn.microsoft.com/en-us/azure/stream-analytics/stream-analytics-introduction
  - title: "Azure Stream Analytics: Kafka input"
    url: https://learn.microsoft.com/en-us/azure/stream-analytics/stream-analytics-define-kafka-input
  - title: "Confluent Cloud for Apache Flink: overview"
    url: https://docs.confluent.io/cloud/current/flink/overview.html
  - title: "Confluent Cloud for Apache Flink: delivery guarantees and latency"
    url: https://docs.confluent.io/cloud/current/flink/concepts/delivery-guarantees.html
  - title: "Redpanda: how data transforms work"
    url: https://docs.redpanda.com/current/develop/data-transforms/how-transforms-work/
  - title: "Pulsar Functions: overview"
    url: https://pulsar.apache.org/docs/next/functions-overview/
  - title: "Pulsar Functions: concepts (processing guarantees)"
    url: https://pulsar.apache.org/docs/next/functions-concepts/
resources:
  - title: "kafka-transactions.sh in the Kafka 4.4 operations docs"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
    kind: docs
    note: Listing, describing and aborting transactions, the tool this lesson reads Streams' transactions with.
  - title: "KIP-447: Producer scalability for exactly once semantics"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-447%3A+Producer+scalability+for+exactly+once+semantics
    kind: spec
    note: Why exactly_once_v2 needs one transactional producer per thread instead of one per task.
---

## The questions to ask

The earlier lessons gave each engine's shape. Choosing between them starts with the job, not the engine. Eight questions settle most cases:

1. **Where does the data come from and go to?** Only Kafka, or also databases, files, object storage, other streams?
2. **What latency is acceptable?** Milliseconds per record, a few seconds, a minute?
3. **How much state?** Megabytes of lookups, gigabytes of counts, terabytes of 30-day windows?
4. **How is it deployed?** As a service among your others, or on a processing platform someone runs?
5. **What does the team write?** Java services, Python notebooks, SQL?
6. **What must exactly-once cover?** Kafka to Kafka, or into a database, or calls to other systems?
7. **SQL or code?** Will analysts change the logic, or engineers?
8. **What may it cost to run?** Another cluster to operate, or a bill for a managed one?

## The decision table

| | Consumer loop | Kafka Streams | Flink | Spark Structured Streaming | SQL: ksqlDB, Flink SQL, streaming databases |
| --- | --- | --- | --- | --- | --- |
| **Sources and sinks** | anything your code reaches | Kafka in, Kafka out (Connect for the rest) | Kafka and many others, through connectors | Kafka, files, tables, others | ksqlDB: Kafka; Flink SQL: Flink's connectors; databases: their sources |
| **Latency** | per record | per record, plus the commit interval for exactly-once (100 ms default) | per record; exactly-once output visible per checkpoint | micro-batch: from about 100 ms, usually seconds; real-time mode: milliseconds | as the engine underneath |
| **State size** | what you build | local RocksDB per task, restored from changelogs: restore time grows with state | RocksDB with incremental checkpoints; ForSt on remote storage (experimental) | state stores in the checkpoint | as the engine underneath |
| **Deployment** | your service | your service: scale by running more copies | a cluster (application or session mode), Kubernetes operator, or managed | a cluster (standalone, YARN, Kubernetes), or Databricks and other managed | ksqlDB servers; a Flink cluster; a database |
| **Team skills** | any language | JVM | Java, Python, SQL | Python, Scala, Java, SQL | SQL |
| **Exactly-once scope** | by hand, with transactions | Kafka to Kafka: offsets, state and output in one transaction | end to end, with transactional or idempotent sinks | end to end with idempotent sinks; the Kafka sink is at-least-once | ksqlDB: as Kafka Streams; others: as their engine |
| **Changing the logic** | redeploy | redeploy; store names must stay compatible, or reset | savepoint, change, restore (operator ids must stay stable) | restart from the checkpoint if the query is compatible | `CREATE OR REPLACE` within limits; else a new query |
| **Operating cost** | lowest | low: no cluster, but internal topics and local disks | a cluster to run, or a managed bill | a cluster to run, or a managed bill | a server or service to run |

Three rules of thumb fall out of it:

- **Stateless and small: a consumer loop**, in whatever language the team writes. Filter, transform, call a service, write somewhere. [[node-clients]] writes them in TypeScript.
- **Kafka in, Kafka out, keyed state, a JVM team: Kafka Streams.** It ships as an ordinary service, and exactly-once covers the whole loop.
- **Many systems, huge state or windows, or SQL for many teams: Flink.** Spark when the team and the data already live on Spark and the output is a table.

## Exactly-once: what it covers

Every engine says "exactly-once", and each means something narrower than it sounds:

- **Kafka Streams**: "processing results" are "reflected exactly once in the output Kafka topic as well as in the state stores", because offset commits, store updates and output writes are one Kafka transaction ([core concepts](https://kafka.apache.org/44/streams/core-concepts/)). Kafka to Kafka only.
- **Flink**: state is exactly-once through checkpoints; output is exactly-once if the sink is transactional (Kafka's `EXACTLY_ONCE`) or idempotent, and readers read committed data.
- **Spark**: exactly-once with replayable sources and idempotent sinks; the Kafka sink is at-least-once.
- **Everyone**: an email sent, an HTTP call made, a row written by your own code inside a `map` is a **side effect**, and a replay repeats it. No engine can undo it. Give each effect an idempotency key the receiver checks, or write the effect to a topic and let a sink with its own guarantees deliver it.

The rest of this lesson's lab shows the Kafka Streams case: what `exactly_once_v2` turns on, and what a reader sees.

## The lab: exactly_once_v2

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic eos-in --partitions 1
Created topic eos-in.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic eos-out --partitions 1
Created topic eos-out.

$ mkdir -p ~/lab/streams
```

```sh runnable
cat > ~/lab/streams/EosUpper.java <<'EOF'
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;

import java.util.Locale;
import java.util.Properties;

public class EosUpper {
    public static void main(String[] args) {
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-eos-upper");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
        props.put(StreamsConfig.PROCESSING_GUARANTEE_CONFIG, StreamsConfig.EXACTLY_ONCE_V2);

        StreamsBuilder builder = new StreamsBuilder();
        builder.<String, String>stream("eos-in")
            .mapValues(v -> v.toUpperCase(Locale.ROOT))
            .to("eos-out");

        KafkaStreams streams = new KafkaStreams(builder.build(), props);
        Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
        streams.start();
    }
}
EOF
```

The one new line is **`processing.guarantee = exactly_once_v2`** (`StreamsConfig.EXACTLY_ONCE_V2`); the default is `at_least_once`. It changes four things without another line of code:

- Each stream thread gets a **transactional producer**, and the thread's work between two commits (output records, changelog writes, and the input offsets, sent with `sendOffsetsToTransaction`) becomes one transaction.
- The thread's consumer reads with **`isolation.level=read_committed`**, so an upstream transactional writer's aborted records never enter the topology.
- **`commit.interval.ms` drops from 30000 to 100**: each commit ends a transaction, and output is visible to `read_committed` readers only then. Short transactions keep the latency low; the program here does not set it.
- The producers are idempotent with `acks=all`, which transactions require.

`exactly_once_v2` needs brokers of 2.5 or newer ([core concepts](https://kafka.apache.org/44/streams/core-concepts/)). The older per-task `exactly_once`, and `exactly_once_beta`, have not been supported since Kafka Streams 4.0 ([upgrade guide](https://kafka.apache.org/44/streams/upgrade-guide/)): 4.4 accepts only `at_least_once` and `exactly_once_v2`, though its configuration page still lists the old values as deprecated.

Compile and run it, and send three records:

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/EosUpper.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" EosUpper > ~/lab/streams/eos.log 2>&1 &

$ printf 'one\ntwo\nthree\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic eos-in

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic eos-out --from-beginning --max-messages 3 --timeout-ms 60000 --command-property isolation.level=read_committed 2>/dev/null
ONE
TWO
THREE
```

- `javac`, the program started with `&` and the producer print nothing here; an interactive shell adds a job line such as `[1] 4242` for the background program.
- **`--command-property isolation.level=read_committed`**: the reader the output of an exactly-once application is meant for. A `read_uncommitted` reader would see the same three here, but after a crash it would also see the records of the aborted transaction.
- **`--max-messages 3 --timeout-ms 60000`** stops after the three, or after a minute without a record, which covers the program's start; `2>/dev/null` hides the consumer's notices on stderr, as in the Flink lesson.

The transactions behind them:

```console runnable
$ kafka-transactions.sh --bootstrap-server localhost:9092 list
TransactionalId                                     	Coordinator	ProducerId	TransactionState	
lab-eos-upper-cad57712-cb2c-4273-8d82-43772426da7d-1	1          	1         	CompleteCommit  	
```

- **`TransactionalId lab-eos-upper-<process id>-1`**: the `application.id`, the instance's process id (a random UUID kept in its state directory, `cad57712-...` here, another on your node) and the thread number. One per stream thread, which is what made v2 scale: v1 needed one producer per task ([KIP-447](https://cwiki.apache.org/confluence/display/KAFKA/KIP-447%3A+Producer+scalability+for+exactly+once+semantics)).
- **`Coordinator 1`** is the node whose transaction coordinator owns the id; **`ProducerId`** is the producer id it gave the thread's producer, a number handed out in order.
- **`TransactionState`**: `Ongoing` while a transaction is open, `CompleteCommit` just after a commit, as here; a thread with nothing to do may show `Empty`, so yours may differ.
- Only the Streams program's id is listed. On a node where the Flink lesson's program ran since the last reset, `lab-flink-sink-0` would be listed too.

And the markers in the output topic, one commit marker per transaction that wrote to it:

```console runnable
$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic eos-out
eos-out:0:4
```

End offset 4: three records and one commit marker, so here the three went out in one transaction. How many markers there are depends on how the records fell into the 100 ms commits, so another run can end higher, which is why the lab checks never count offsets of a transactional topic.

Stop it:

```console runnable
$ pkill -f 'streams/out EosUpper'

$ i=0; while pgrep -f 'streams/out EosUpper' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done; pgrep -fc 'streams/out EosUpper'
0
```

As in the ksqlDB lesson, the loop waits for the program to exit, giving up after 30 tries so a stuck process cannot hang the lab, and `0` says nothing is left.

### State size

The other number that decides between Kafka Streams and Flink is state size. In Kafka Streams it is the size of each store's changelog, which `kafka-log-dirs.sh` reports per partition, in bytes:

```sh
kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list <APP_ID>-<STORE>-changelog
```

A task that moves to another instance restores its store by reading the whole changelog partition. At 50 MB/s, 10 GB of state is over three minutes before the task works again; standby replicas (`num.standby.replicas`) keep a warm copy elsewhere to avoid that ([[streams-state-and-windows]]). Flink with RocksDB checkpoints incrementally to remote storage and restores from it, which scales further, at the cost of running that storage and the cluster.

## Worked cases

**1. Enrich every order with the customer's tier.** Orders and customers are topics (customers from CDC, [[change-data-capture]]); the output goes back to Kafka. A Java team runs services on Kubernetes. *Kafka Streams*: a stream-table join, a few gigabytes of state, exactly-once Kafka to Kafka, deployed like any other service.

**2. Fraud scores over 30-day sliding windows, from card events in Kafka and account changes from three databases, with terabytes of state.** *Flink*: CDC sources beside the Kafka source, RocksDB with incremental checkpoints, savepoints for upgrades. Run on the Flink Kubernetes Operator, or managed if the team does not want to run it.

**3. A data team on Databricks wants clickstream counts in a Delta table every minute.** *Spark Structured Streaming*: the code is their batch code, the sink is a table that commits each batch once, and a minute of latency is fine.

**4. Analysts want to write their own filters and aggregations over topics in SQL.** *Flink SQL*, self-run or managed (Confluent Cloud for Apache Flink, Amazon Managed Service for Apache Flink Studio). ksqlDB does it too, but its own vendor now recommends Flink for new work on Confluent Cloud. If the results are to be queried like a database, joins and all, a streaming database (RisingWave, Materialize).

**5. Redact a field in every record before it leaves the cluster.** Stateless, per record. A *single message transform* in the Connect sink ([[kafka-connect]]) or a *consumer loop*; on Redpanda, a *data transform* in the broker; on Pulsar, a *Pulsar Function*. A Flink cluster for this is overkill.

**6. Send a confirmation email for every paid order, exactly once.** No engine can: the email is a side effect. Any of them (or a consumer loop) with an **idempotency key** per order that the mail service checks, or a table of sent ids checked before sending.

```mistakes
- **Choosing by benchmark.** Vendor benchmarks measure what the vendor is good at; measure your own job, and weigh the team and the operations as heavily as throughput.
- **Assuming exactly-once covers side effects.** It covers what the engine controls: state and transactional or idempotent sinks. Use idempotency keys for the rest.
- **Counting offsets of a transactional topic.** Commit and abort markers take offsets; count records with a read_committed consumer.
- **Underestimating restore time.** A Kafka Streams task restores its whole changelog when it moves; size standby replicas and changelogs before the state grows.
- **Running a cluster for a stateless step.** A consumer loop or an SMT is easier to operate than any engine.
```

## How others do it

The closing comparison of this module: the engines and the managed services that run them, on the questions above.

| Engine or service | What it is | APIs | State | Guarantee into Kafka | Runs where |
| --- | --- | --- | --- | --- | --- |
| **Kafka Streams** | library in your program | Java DSL, Processor API | RocksDB stores, changelog topics | exactly-once with `exactly_once_v2` ([Kafka](https://kafka.apache.org/44/streams/core-concepts/)) | your service, against Kafka |
| **Apache Flink** | cluster: job manager, task managers | DataStream, Table API, SQL | hashmap, RocksDB, ForSt; checkpoints and savepoints | `EXACTLY_ONCE` sink with transactions; default `NONE` ([Flink](https://nightlies.apache.org/flink/flink-docs-release-2.2/docs/connectors/datastream/kafka/)) | your cluster, Kubernetes |
| **Spark Structured Streaming** | cluster: driver, executors | DataFrames, SQL | state stores in the checkpoint | at-least-once ([Spark](https://spark.apache.org/docs/latest/streaming/structured-streaming-kafka-integration.html)) | your cluster, Databricks and others |
| **ksqlDB** | server running Kafka Streams | SQL | as Kafka Streams | as Kafka Streams | your servers (CCL); Confluent Cloud |
| **Redpanda data transforms** | WebAssembly in the broker | Go, Rust, JavaScript SDKs | none: "only single record transforms are supported" | "at-least-once delivery" (vendor docs, [Redpanda](https://docs.redpanda.com/current/develop/data-transforms/how-transforms-work/)) | inside Redpanda; one input topic, up to eight outputs |
| **Pulsar Functions** | functions run by Pulsar | Java, Python, Go | per function, in BookKeeper if configured | Pulsar, not Kafka: at-most-once, at-least-once (default), effectively-once ([Pulsar](https://pulsar.apache.org/docs/next/functions-concepts/)) | inside a Pulsar cluster |
| **Amazon Managed Service for Apache Flink** | Flink run by AWS; named Amazon Kinesis Data Analytics until August 2023 ([AWS blog](https://aws.amazon.com/blogs/aws/announcing-amazon-managed-service-for-apache-flink-renamed-from-amazon-kinesis-data-analytics/)); the older Kinesis Data Analytics for SQL applications was shut down in January 2026 ([AWS](https://docs.aws.amazon.com/kinesisanalytics/latest/dev/discontinuation.html)) | Java, Scala, Python, SQL; Studio notebooks | Flink's, with checkpoints and snapshots run by AWS | Flink's ([AWS](https://docs.aws.amazon.com/managed-flink/latest/java/what-is.html)) | AWS; MSK or self-run Kafka as a source |
| **Google Dataflow (Apache Beam)** | managed runner for Beam pipelines | Beam SDK; KafkaIO in Java, and in Python and Go through multi-language pipelines | managed; windows, watermarks, triggers, allowed lateness | exactly-once streaming mode by default, at-least-once as an option ([streaming modes](https://docs.cloud.google.com/dataflow/docs/guides/streaming-modes)); KafkaIO "doesn't commit back to Kafka" by default ([Dataflow](https://docs.cloud.google.com/dataflow/docs/guides/read-from-kafka)) | Google Cloud |
| **Azure Stream Analytics** | managed SQL job, billed in streaming units | SQL with temporal extensions, JavaScript and C# UDFs | managed, built-in checkpoints | "exactly once event processing and at-least-once delivery" ([Azure](https://learn.microsoft.com/en-us/azure/stream-analytics/stream-analytics-introduction)); a Kafka input must use `LogAppendTime` ([Kafka input](https://learn.microsoft.com/en-us/azure/stream-analytics/stream-analytics-define-kafka-input)) | Azure, and IoT Edge |
| **Confluent Cloud for Apache Flink** | serverless Flink on Confluent Cloud | SQL, Java Table API, Python Table API (preview) | managed; compute pools that "scale automatically between zero and their maximum size" | exactly-once by default, committing "approximately every minute"; read_uncommitted readers get under 100 ms with possible duplicates (vendor docs, [Confluent](https://docs.confluent.io/cloud/current/flink/concepts/delivery-guarantees.html)) | Confluent Cloud; "Any topic created in Kafka is visible directly as a table" |

What the table says:

- **Two shapes dominate**: the library (Kafka Streams, and ksqlDB built on it) and the Flink-style cluster (Flink itself and three of the managed services: AWS, Confluent, and Dataflow's Beam model, which Flink's watermarks come from). Spark is the cluster for teams already on Spark.
- **Compute inside the platform is light**: Redpanda transforms are stateless, one record at a time; Pulsar Functions can keep per-function state in BookKeeper (and have window functions in Java). Both do per-record work close to the data and leave joins and large state to an engine.
- **Exactly-once into Kafka** is offered by Kafka Streams and Flink's transactional sink (and services built on them); Spark's Kafka sink and Redpanda transforms are at-least-once. Managed services choose a default for you, and Confluent's documents the minute of latency it costs.
- **The cloud services trade control for operations**: no cluster to run, but their version of Flink or Beam, their limits (Azure's `LogAppendTime` rule), and a bill per unit of compute.

**When you would pick it:** Kafka Streams for Kafka-to-Kafka processing shipped as an ordinary JVM service; Flink (self-run, or managed by AWS or Confluent) for large state, many sources, SQL for many teams, or exactly-once beyond Kafka; Spark Structured Streaming when the team and its tables are on Spark; ksqlDB only where it already runs; Dataflow or Azure Stream Analytics when the rest of the pipeline lives on that cloud; Redpanda transforms or Pulsar Functions for stateless per-record steps inside those platforms; and a plain consumer loop whenever the step is stateless and small.

## Practice

```quiz
id: ch-stateless
question: A job drops records whose `country` field is empty and writes the rest to another topic. The team writes TypeScript. What fits best?
options:
  - A Flink cluster
  - Spark Structured Streaming
  - text: A consumer loop in TypeScript, or a single message transform in Connect
    correct: true
  - ksqlDB
explain: Stateless per-record work needs no engine; a cluster adds operations without adding anything the job needs.
```

```quiz
id: ch-eos-scope
question: A Kafka Streams application with exactly_once_v2 calls a payment API for each record. After a crash, what can happen?
options:
  - Nothing; exactly-once covers the call
  - text: The call is repeated for records reprocessed after the last commit, so the API needs an idempotency key
    correct: true
  - The transaction rolls back the payment
  - Kafka blocks the second call
explain: Exactly-once covers offsets, state stores and output topics in one Kafka transaction, not side effects.
```

```quiz
id: ch-eos-changes
question: Which changes does processing.guarantee=exactly_once_v2 make to a Kafka Streams application without other configuration? Choose all that apply.
options:
  - text: Stream threads use transactional producers
    correct: true
  - text: The application's consumers read with read_committed
    correct: true
  - text: commit.interval.ms defaults to 100 instead of 30000
    correct: true
  - Output topics are made compacted
explain: Each commit ends a transaction, so commits are frequent to keep output latency low.
```

```quiz
id: ch-state
question: A Kafka Streams task holds 40 GB of state and moves to another instance with no standby replica. What decides how long it is out of service?
options:
  - The commit interval
  - text: The time to read its changelog partition and rebuild the store
    correct: true
  - The number of input partitions
  - The broker's retention
explain: num.standby.replicas keeps warm copies so a move does not need a full restore.
```

```quiz
id: ch-azure
question: What does Azure Stream Analytics require of a Kafka topic it reads?
options:
  - It must be compacted
  - text: Its timestamp type must be LogAppendTime
    correct: true
  - It must have one partition
  - It must use Avro
explain: Microsoft's docs say LogAppendTime is the only timestamp type the Kafka input supports.
```

```quiz
id: ch-redpanda
question: Which of these can a Redpanda data transform do on its own?
options:
  - Count records per key over a minute
  - Join two topics
  - text: Rewrite each record, and write the result to one or more of up to eight output topics
    correct: true
  - Exactly-once writes
explain: Transforms are single-record and at-least-once; Redpanda's docs point to Redpanda Connect or Flink for aggregations and joins.
```

```command
id: ch-list-txn
question: List all transactions the cluster on localhost:9092 knows about.
accept:
  - kafka-transactions.sh --bootstrap-server localhost:9092 list
pattern: '^kafka-transactions\.sh --bootstrap-server localhost:9092 list$'
placeholder: kafka-transactions.sh …
```

```task
id: ch-eos-count
title: An exactly-once count
goal: |
  Write `~/lab/streams/EosCount.java`, a Kafka Streams program with `application.id` `lab-eos-count` and `processing.guarantee` `exactly_once_v2`, that counts the records of `eos-clicks` per key into a store named `eos-counts-store` and writes every count, as text, to `eos-counts`. Keep its state under `~/lab/streams/state`.

  The setup creates both topics. Run the program, send `a:x`, `b:x`, `a:x`, `c:x`, `a:x` to `eos-clicks` with the letter as key, wait until they are counted, and stop it.
folder: /home/learner/lab/streams
setup: |
  @include shared/streams.sh
  stop_app EosCount
  drop_app lab-eos-count
  fresh_topic eos-clicks 1
  fresh_topic eos-counts 1 --config cleanup.policy=compact
  mkdir -p /home/learner/lab/streams
hints:
  - "Start from `EosUpper.java` and the lab of the ksqlDB lesson: `groupByKey()`, then `count(Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as(\"eos-counts-store\").withKeySerde(Serdes.String()).withValueSerde(Serdes.Long()))`, `toStream()`, `mapValues(c -> Long.toString(c))`, `to(\"eos-counts\")`."
  - "Send with `printf 'a:x\\nb:x\\na:x\\nc:x\\na:x\\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic eos-clicks --reader-property parse.key=true --reader-property key.separator=:`."
  - "Wait until the group `lab-eos-count` has committed offset 5 on `eos-clicks`, then `pkill -f 'streams/out EosCount'`."
checks:
  - name: a read_committed reader sees the latest counts a 3, b 1, c 1
    run: kcat -b localhost:9092 -C -t eos-counts -o beginning -e -q -X isolation.level=read_committed -f '%k %s\n' 2>/dev/null | awk '{c[$1] = $2} END {for (k in c) print k, c[k]}' | sort
    expect: |
      a 3
      b 1
      c 1
    within: 60
  - name: the application ran with transactions (a transactional id starts with lab-eos-count-)
    run: kafka-transactions.sh --bootstrap-server localhost:9092 list 2>/dev/null | awk 'NR > 1 {print $1}' | grep -c '^lab-eos-count-'
    match: '[1-9][0-9]*'
  - name: the store eos-counts-store has its changelog topic
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -x 'lab-eos-count-eos-counts-store-changelog'
    expect: "lab-eos-count-eos-counts-store-changelog"
  - name: the group lab-eos-count committed all five records
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group lab-eos-count 2>/dev/null | awk '$2 == "eos-clicks" {print $4}'
    expect: "5"
    within: 60
solution: |
  mkdir -p ~/lab/streams
  cat > ~/lab/streams/EosCount.java <<'EOF'
  import org.apache.kafka.common.serialization.Serdes;
  import org.apache.kafka.common.utils.Bytes;
  import org.apache.kafka.streams.KafkaStreams;
  import org.apache.kafka.streams.StreamsBuilder;
  import org.apache.kafka.streams.StreamsConfig;
  import org.apache.kafka.streams.kstream.Materialized;
  import org.apache.kafka.streams.state.KeyValueStore;

  import java.util.Properties;

  public class EosCount {
      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-eos-count");
          props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
          props.put(StreamsConfig.PROCESSING_GUARANTEE_CONFIG, StreamsConfig.EXACTLY_ONCE_V2);

          StreamsBuilder builder = new StreamsBuilder();
          builder.<String, String>stream("eos-clicks")
              .groupByKey()
              .count(Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as("eos-counts-store")
                  .withKeySerde(Serdes.String())
                  .withValueSerde(Serdes.Long()))
              .toStream()
              .mapValues(c -> Long.toString(c))
              .to("eos-counts");

          KafkaStreams streams = new KafkaStreams(builder.build(), props);
          Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
          streams.start();
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/EosCount.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" EosCount > ~/lab/streams/eoscount.log 2>&1 &
  printf 'a:x\nb:x\na:x\nc:x\na:x\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic eos-clicks --reader-property parse.key=true --reader-property key.separator=:
  i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group lab-eos-count 2>/dev/null | awk '$2 == "eos-clicks" {print $4}' | grep -qx 5 || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
  pkill -f 'streams/out EosCount'
  i=0; while pgrep -f 'streams/out EosCount' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
```
