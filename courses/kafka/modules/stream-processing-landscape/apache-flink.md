---
id: apache-flink
title: Apache Flink
summary: "Flink is a cluster that runs stream processing jobs: a job manager plans them, task managers run them in slots, and checkpoints snapshot every operator's state together with the Kafka offsets it had reached. Read its parts as of Flink 2.3, its DataStream and SQL APIs, its state backends, checkpoints and savepoints and its watermarks, then the Kafka source, the Kafka sink and a Flink SQL table over a topic. Finally, play the exactly-once sink's part with a transactional producer and see why its readers must use read_committed."
minutes: 40
objectives:
  - Describe Flink's job manager (resource manager, dispatcher, job master), task managers and slots, and application and session modes
  - Place the DataStream API, the Table API and Flink SQL, and what Flink 2.0 removed
  - Choose between the hashmap, RocksDB and ForSt state backends, and tell checkpoints from savepoints
  - Read a KafkaSource with its OffsetsInitializer and watermark strategy, and a KafkaSink with its delivery guarantee
  - Read a Flink SQL table over a Kafka topic, with its metadata columns, startup mode and watermark
  - Simulate the exactly-once sink's committed and aborted transactions and read them with read_uncommitted and read_committed
sources:
  - title: "Apache Flink downloads (releases)"
    url: https://flink.apache.org/downloads/
  - title: "Flink 2.0.0 release announcement"
    url: https://flink.apache.org/2025/03/24/apache-flink-2.0.0-a-new-era-of-real-time-data-processing/
  - title: "Flink architecture"
    url: https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/concepts/flink-architecture/
  - title: "Flink: state backends"
    url: https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/ops/state/state_backends/
  - title: "Flink: checkpoints vs savepoints"
    url: https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/ops/state/checkpoints_vs_savepoints/
  - title: "Flink: generating watermarks"
    url: https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/dev/datastream/event-time/generating_watermarks/
  - title: "Flink: windows (allowed lateness, late data)"
    url: https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/dev/datastream/operators/windows/
  - title: "Flink: Kafka DataStream connector"
    url: https://nightlies.apache.org/flink/flink-docs-release-2.2/docs/connectors/datastream/kafka/
  - title: "Flink: Kafka SQL connector"
    url: https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/connectors/table/kafka/
resources:
  - title: "Flink: stateful stream processing"
    url: https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/concepts/stateful-stream-processing/
    kind: docs
    note: Barriers, aligned and unaligned checkpoints, and recovery, with the diagrams.
  - title: "Flink: timely stream processing"
    url: https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/concepts/time/
    kind: docs
    note: Event time, watermarks and how they flow through parallel operators.
  - title: "KafkaProducer Javadoc (4.4): transactions"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/producer/KafkaProducer.html
    kind: reference
    note: initTransactions, beginTransaction, commitTransaction and abortTransaction, which the lab program calls the way Flink's sink does.
---

## What Flink is

Apache Flink is a distributed engine for stateful computations over streams, bounded or unbounded. Where Kafka Streams is a library in your program, Flink is a **cluster** you submit **jobs** to. It reads from Kafka and from many other systems (files, databases through CDC, Kinesis, Pulsar), keeps large state, and offers SQL on top.

The current release is **Flink 2.3.0, of 25 June 2026**, after 2.2.0 (December 2025), 2.1.0 (July 2025) and 2.0.0 (24 March 2025) ([downloads](https://flink.apache.org/downloads/)). 2.0 was the first major release in years and removed a lot ([2.0 announcement](https://flink.apache.org/2025/03/24/apache-flink-2.0.0-a-new-era-of-real-time-data-processing/)):

- the **DataSet API** (batch is now the DataStream API in batch mode, or SQL), and the **Scala** DataStream and DataSet APIs;
- the old connector interfaces, "SourceFuction, SinkFunction and Sink V1" (sic), so 1.x connectors built on them do not run on 2.x;
- **per-job** deployment mode ("no longer supported"; application mode replaces it), support for Java 8 (Java 11 is the minimum, 17 the default and recommended version, and 21 is supported), and the old `flink-conf.yaml` in favour of `config.yaml`;
- state compatibility: "State Compatibility is not guaranteed between 1.x and 2.x", so a job moves to 2.x without its old state, or through a migration.

It added **disaggregated state** (state kept primarily in a distributed file system such as S3, with the new **ForSt** backend), and **materialized tables**, which came in 1.20, now accept schema and query updates.

## The cluster

A running Flink cluster has two kinds of process ([architecture](https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/concepts/flink-architecture/)):

- **The JobManager** coordinates. It has three parts: the **ResourceManager**, "responsible for resource de-/allocation and provisioning"; the **Dispatcher**, which "provides a REST interface to submit Flink applications for execution and starts a new JobMaster for each submitted job"; and one **JobMaster** per job, "responsible for managing the execution of a single JobGraph". It also triggers checkpoints.
- **TaskManagers** "execute the tasks of a dataflow, and buffer and exchange the data streams". Each has a fixed number of **task slots**, "the smallest unit of resource scheduling in a TaskManager"; a job with parallelism 8 needs 8 slots somewhere.

Two ways to run it:

- **Application mode**: "a dedicated Flink cluster that only executes jobs from one Flink Application". One job, one cluster, the usual choice on Kubernetes (the Flink Kubernetes Operator deploys it from a custom resource).
- **Session mode**: "a pre-existing, long-running cluster that can accept multiple application submissions". Jobs share task managers, so one bad job can hurt the others.

Compare with Kafka Streams: there, the "cluster" is the set of running copies of your program, the "job manager" is the group coordinator in the broker, and the "task slot" is a stream thread.

## The APIs

Flink has layers, from the most control to the most declarative:

- **ProcessFunction**, inside the DataStream API: per-record code with access to keyed state and timers. This is where custom windowing and late-event handling go.
- **The DataStream API** (Java, Python): sources, `map`, `filter`, `keyBy`, `window`, `process`, sinks. It is Kafka Streams' DSL plus the Processor API in one.
- **The Table API** (Java, Python): relational operations in code, `select`, `where`, `groupBy`, on tables.
- **Flink SQL**: the same as SQL statements, run from the SQL client, the SQL gateway, or embedded in a program.

AWS's guide to its managed Flink puts the choice well: start at the highest level that works, and use the DataStream API when you need "fine-grained control over state", asynchronous calls to an external service, or "custom timers" ([Amazon Managed Service for Apache Flink](https://docs.aws.amazon.com/managed-flink/latest/java/what-is.html)).

## State backends, checkpoints and savepoints

Keyed state lives in a **state backend**, chosen with `state.backend.type` ([state backends](https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/ops/state/state_backends/)):

| `state.backend.type` | Where state is | Suited to |
| --- | --- | --- |
| `hashmap` (default) | "objects on the Java heap" of the task manager | state that fits in memory; fastest access |
| `rocksdb` | "a RocksDB database that is (per default) stored in the TaskManager local data directories" | state larger than memory; supports **incremental** checkpoints |
| `forst` | SST files on a remote file system, "HDFS, S3, etc." | state larger than local disk; "still in the experimental stage and is not fully available for production" |

A **checkpoint** writes every operator's state and every source's position to durable storage, `execution.checkpointing.dir` (an S3 or HDFS path in production), at an interval you set. Flink takes them on its own and uses them to recover. A **savepoint** is the same kind of snapshot taken on demand, for an upgrade or a change to the job ([checkpoints vs savepoints](https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/ops/state/checkpoints_vs_savepoints/)):

| | Checkpoint | Savepoint |
| --- | --- | --- |
| Owner | Flink: a checkpoint "is created, owned, and released by Flink" | the user: "created, owned and deleted solely by the user" |
| Purpose | automatic recovery after a failure | planned operations: upgrade Flink, change the job, rescale, move clusters |
| Format | the backend's native format, possibly incremental | a canonical, backend-independent format by default |
| Lifetime | deleted when the job is cancelled, unless retained | never deleted by Flink |

Kafka Streams has no savepoint: its state is in changelog topics, so a new version of the program restores from them if its store names and topology are compatible, or is reset ([[kafka-streams-basics]]).

## Watermarks and late data

A Flink source gets a **watermark strategy**. The common one ([generating watermarks](https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/dev/datastream/event-time/generating_watermarks/)):

```java
WatermarkStrategy
    .<Tuple2<Long, String>>forBoundedOutOfOrderness(Duration.ofSeconds(20))
    .withTimestampAssigner((event, timestamp) -> event.f0)
    .withIdleness(Duration.ofMinutes(1));
```

- **`forBoundedOutOfOrderness(20 s)`**: the watermark is the highest event time seen so far minus 20 seconds (minus 1 ms). Records up to 20 seconds out of order are on time.
- **`withTimestampAssigner(...)`** takes the event time from the record, here its first field: the job of Kafka Streams' `TimestampExtractor`. Without one, a Kafka source uses the record's Kafka timestamp.
- **`withIdleness(1 min)`**: an input that sends nothing for a minute stops counting towards the minimum, so it does not hold the watermark back. With Kafka, watermarks are generated "inside the Kafka consumer, per Kafka partition" and merged, and the Kafka source "does not go automatically in an idle state if the parallelism is higher than the number of partitions" ([Kafka connector](https://nightlies.apache.org/flink/flink-docs-release-2.2/docs/connectors/datastream/kafka/)): a reader with no partition at all holds the watermark at its start until you add idleness or lower the parallelism.

An event-time window "fires once the watermark passes the end of a window", and "by default, late elements are dropped when the watermark is past the end of the window" ([windows](https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/dev/datastream/operators/windows/)). Two things on top of what Kafka Streams has:

- **`allowedLateness(...)`** keeps a window's state after it fired, and a late record fires it again with an updated result. Its default is 0. In Kafka Streams the grace period does both jobs: the window updates until grace ends, then closes.
- **`sideOutputLateData(tag)`** sends the dropped records to a separate stream, which you can write to a dead-letter topic. Kafka Streams only counts them in `dropped-records-total` ([[streams-state-and-windows]]).

## Reading Kafka: the KafkaSource

The Kafka connector is not in Flink's binary distribution; it is a separate project, `org.apache.flink:flink-connector-kafka`, with versions named after both releases: **`5.0.0-2.2`** is connector 5.0.0 for Flink 2.2, and the downloads page lists it as compatible with Flink 2.1.x and 2.2.x. As of this writing the 2.3 documentation still says "There is no connector (yet) available for Flink version 2.3", so a Kafka job today runs on Flink 2.2 ([downloads](https://flink.apache.org/downloads/), [SQL connector](https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/connectors/table/kafka/)).

```java
KafkaSource<String> source = KafkaSource.<String>builder()
    .setBootstrapServers("localhost:9092")
    .setTopics("orders")
    .setGroupId("order-counts")
    .setStartingOffsets(OffsetsInitializer.committedOffsets(OffsetResetStrategy.EARLIEST))
    .setValueOnlyDeserializer(new SimpleStringSchema())
    .build();

DataStream<String> orders = env.fromSource(source, WatermarkStrategy.forBoundedOutOfOrderness(Duration.ofSeconds(20)), "orders");
```

- **`setTopics`**, or a pattern, or explicit partitions; the source **assigns** partitions to its parallel readers itself and discovers new ones.
- **`setGroupId`** names the group it commits offsets under, for monitoring only, on each completed checkpoint (the first lesson).
- **`setStartingOffsets(...)`** applies when the job starts without a checkpoint. `OffsetsInitializer.earliest()`, `latest()`, `timestamp(ms)` ("the first record whose timestamp is greater than or equals a timestamp"), `committedOffsets()`, and `committedOffsets(OffsetResetStrategy.EARLIEST)` (the group's offsets, earliest where it has none). Without the call, the default is `earliest()`. Restored from a checkpoint, the job ignores all of these and uses the checkpoint's positions.
- **`setValueOnlyDeserializer(new SimpleStringSchema())`** turns each value into a `String`; a full `KafkaRecordDeserializationSchema` sees the key, headers and timestamp too.
- **`setBounded(OffsetsInitializer.latest())`**, not shown, makes the same source a batch job: "When all partitions have reached their stopping offsets, the source will exit."

## Writing Kafka: the KafkaSink

```java
KafkaSink<String> sink = KafkaSink.<String>builder()
    .setBootstrapServers("localhost:9092")
    .setRecordSerializer(KafkaRecordSerializationSchema.builder()
        .setTopic("order-counts")
        .setValueSerializationSchema(new SimpleStringSchema())
        .build())
    .setDeliveryGuarantee(DeliveryGuarantee.EXACTLY_ONCE)
    .setTransactionalIdPrefix("order-counts")
    .build();

counts.sinkTo(sink);
```

The sink has three guarantees, and **the default is `NONE`** ([Kafka connector](https://nightlies.apache.org/flink/flink-docs-release-2.2/docs/connectors/datastream/kafka/)):

| `DeliveryGuarantee` | What it does |
| --- | --- |
| `NONE` | "messages may be lost in case of issues on the Kafka broker" |
| `AT_LEAST_ONCE` | flushes on every checkpoint; "No messages will be lost ... but messages may be duplicated when Flink restarts" |
| `EXACTLY_ONCE` | "the KafkaSink will write all messages in a Kafka transaction that will be committed to Kafka on a checkpoint" |

Both the second and the third need checkpointing on. Exactly-once has three conditions of its own:

- **A transactional id prefix**, unique per application on the cluster: "Please ensure that you use unique transactionalIdPrefix across your applications running on the same Kafka cluster." Each parallel writer derives its `transactional.id` from it, which is how a restarted job fences the writers of its previous run ([[transactions-and-exactly-once]]).
- **A transaction timeout** that outlives a checkpoint interval plus a restart: "it is highly recommended to tweak Kafka transaction timeout", since Kafka aborts a transaction that stays open longer than `transaction.timeout.ms`, and the data in it is lost. The broker caps the timeout at `transaction.max.timeout.ms`, 15 minutes by default.
- **Readers that read only committed data.** Records written in a transaction are in the log at once, but only `isolation.level=read_committed` consumers wait for the commit. A default Java consumer, and the console consumer, read uncommitted.

The price is latency: output becomes visible once per checkpoint. Confluent's managed Flink, which commits "approximately every minute", says each exactly-once statement "typically adds up to roughly one minute of latency" (vendor docs, [Confluent](https://docs.confluent.io/cloud/current/flink/concepts/delivery-guarantees.html)).

## Flink SQL over a topic

Flink SQL declares a topic as a table with the `kafka` connector ([SQL connector](https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/connectors/table/kafka/)):

```sql
CREATE TABLE orders (
  `customer` STRING,
  `amount`   BIGINT,
  `ts`       TIMESTAMP_LTZ(3) METADATA FROM 'timestamp',
  WATERMARK FOR `ts` AS `ts` - INTERVAL '20' SECOND
) WITH (
  'connector' = 'kafka',
  'topic' = 'orders',
  'properties.bootstrap.servers' = 'localhost:9092',
  'properties.group.id' = 'order-counts',
  'scan.startup.mode' = 'earliest-offset',
  'format' = 'json'
);

SELECT window_start, customer, COUNT(*) AS orders
FROM TABLE(TUMBLE(TABLE orders, DESCRIPTOR(ts), INTERVAL '1' MINUTE))
GROUP BY window_start, window_end, customer;
```

- **`METADATA FROM 'timestamp'`** reads the record's Kafka timestamp into a column. The other metadata columns are `topic`, `partition`, `headers`, `leader-epoch`, `offset` and `timestamp-type`.
- **`WATERMARK FOR ts AS ts - INTERVAL '20' SECOND`** is the bounded-out-of-orderness strategy in SQL.
- **`scan.startup.mode`**: `group-offsets` (the default), `earliest-offset`, `latest-offset`, `timestamp` or `specific-offsets`.
- **`format`** (a synonym for `value.format`): `json`, `csv`, `avro`, `avro-confluent` with a schema registry, and more.
- **`TUMBLE(...)`** is a windowing table function; `HOP`, `CUMULATE` and `SESSION` are the others.
- As a sink, the table takes `sink.delivery-guarantee` (`at-least-once` by default in SQL, or `exactly-once` with `sink.transactional-id-prefix`).

A plain `kafka` table is append-only. The **`upsert-kafka`** connector reads a keyed topic as a changelog, the latest value per key with `null` as a delete: Kafka Streams' `KTable` in SQL form.

## The exactly-once sink, played by hand

Flink is not in the sandbox, but its exactly-once sink is a Kafka transactional producer, and that is. A short Java program plays a job through two checkpoints and a failure:

1. Checkpoint 1 completes: the sink commits the transaction holding `order-1` and `order-2`.
2. The job writes `order-3`, then fails before checkpoint 2 completes: on recovery, the transaction is aborted.
3. The job is restored from checkpoint 1, processes `order-3` again, and checkpoint 2 completes: it is committed.

Create the topic and the program. Every file of this module's programs goes under `~/lab/streams`:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic sink-out --partitions 1
Created topic sink-out.

$ mkdir -p ~/lab/streams
```

```sh runnable
cat > ~/lab/streams/TxnSink.java <<'EOF'
import org.apache.kafka.clients.producer.KafkaProducer;
import org.apache.kafka.clients.producer.ProducerConfig;
import org.apache.kafka.clients.producer.ProducerRecord;
import org.apache.kafka.common.serialization.StringSerializer;

import java.util.Properties;

public class TxnSink {
    public static void main(String[] args) {
        Properties props = new Properties();
        props.put(ProducerConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(ProducerConfig.TRANSACTIONAL_ID_CONFIG, "lab-flink-sink-0");
        props.put(ProducerConfig.KEY_SERIALIZER_CLASS_CONFIG, StringSerializer.class);
        props.put(ProducerConfig.VALUE_SERIALIZER_CLASS_CONFIG, StringSerializer.class);

        try (KafkaProducer<String, String> producer = new KafkaProducer<>(props)) {
            producer.initTransactions();

            // checkpoint 1 completes: commit
            producer.beginTransaction();
            producer.send(new ProducerRecord<>("sink-out", "order-1"));
            producer.send(new ProducerRecord<>("sink-out", "order-2"));
            producer.commitTransaction();

            // the job fails before checkpoint 2: abort
            producer.beginTransaction();
            producer.send(new ProducerRecord<>("sink-out", "order-3"));
            producer.flush();
            producer.abortTransaction();

            // restored from checkpoint 1, order-3 is replayed and checkpoint 2 completes: commit
            producer.beginTransaction();
            producer.send(new ProducerRecord<>("sink-out", "order-3"));
            producer.commitTransaction();
        }
    }
}
EOF
```

- **`transactional.id = lab-flink-sink-0`**: a Flink writer's id is its prefix plus a number per parallel writer; one writer here. Setting it turns on idempotence too.
- **`initTransactions()`** registers the id with the transaction coordinator and fences any older producer with the same id: what a restarted Flink job does to its previous run's writers.
- **`beginTransaction()` ... `commitTransaction()`**: everything sent in between becomes visible to `read_committed` readers at once, at the commit.
- **`flush()` then `abortTransaction()`**: `flush` makes sure `order-3` really is in the log before the abort, as it would be in a job that failed mid-checkpoint. The abort writes an abort marker; the record stays in the log, marked as aborted.
- **`try (...)`** closes the producer at the end, and the program exits.

Compile it and run it. It needs no input and ends on its own:

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/TxnSink.java

$ java -Xmx64m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" TxnSink
```

Neither command prints anything: `javac` is silent when the code compiles, and the program writes only to Kafka. On a fresh node the first `initTransactions()` takes a few seconds: the broker creates the internal topic `__transaction_state` first.

Now read the topic as a reader that does not wait for commits, then as one that does:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic sink-out --from-beginning --timeout-ms 10000 2>/dev/null
order-1
order-2
order-3
order-3

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic sink-out --from-beginning --timeout-ms 10000 --command-property isolation.level=read_committed 2>/dev/null
order-1
order-2
order-3
```

- **The console consumer reads uncommitted by default.** It shows the aborted `order-3` and the replayed one: the duplicate an exactly-once Flink job seems to produce, seen by a reader that is not set up for it.
- **`--command-property isolation.level=read_committed`**: a consumer setting passed to the tool; the reader skips aborted records and stops at the last stable offset, before any open transaction. Each order once.
- **`2>/dev/null`** hides what the consumer prints on stderr: first a notice that "The consumer rebalance protocol (KIP-848) is production-ready!", which means the console consumer still uses the classic group protocol unless you set `group.protocol=consumer` ([[rebalancing]] covers it); then, when `--timeout-ms` ends the read, an `ERROR Error processing message, terminating consumer process` line with a `TimeoutException`, and `Processed a total of N messages`. That is how the tool ends a bounded read, not a failure. Neither read has `--max-messages`, because the point is what is not there; the 10-second timeout ends each one.

The offsets show where the transaction markers went. kcat reads committed by default (librdkafka's default), so ask it for uncommitted to see everything:

```console runnable
$ kcat -b localhost:9092 -C -t sink-out -o beginning -e -q -X isolation.level=read_uncommitted -f '%o %s\n'
0 order-1
1 order-2
3 order-3
5 order-3

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sink-out
sink-out:0:7
```

- Four records at offsets 0, 1, 3 and 5. The gaps at 2 and 4, and offset 6, are **control records**: the commit marker of the first transaction, the abort marker of the second and the commit marker of the third. Consumers never return them.
- **End offset 7** for four records. Under exactly-once, a topic's offsets are not a record count.

The coordinator's view of the transactional id:

```console runnable
$ kafka-transactions.sh --bootstrap-server localhost:9092 describe --transactional-id lab-flink-sink-0
CoordinatorId	TransactionalId 	ProducerId	ProducerEpoch	TransactionState	TransactionTimeoutMs	CurrentTransactionStartTimeMs	TransactionDurationMs	TopicPartitions	
1            	lab-flink-sink-0	0         	3            	CompleteCommit  	60000               	1794710418341                	32076                	               	
```

- **`CoordinatorId 1`**: the broker whose transaction coordinator owns this id, the node itself. **`ProducerId 0`** is the id the broker gave this producer; ids are handed out in order, so yours is higher if other producers ran on the node first.
- **`TransactionState CompleteCommit`**: the last transaction was committed and nothing is open, so `TopicPartitions` is empty. A Flink job between checkpoints shows `Ongoing` here, with the partitions it has written to.
- **`ProducerEpoch 3`**: the epoch rises when a producer with this id is fenced or, with Kafka 4's transaction protocol, at the end of each transaction: a new id, three transactions, epoch 3. Run the program again and it goes on rising from there.
- **`TransactionTimeoutMs 60000`** is the producer's default `transaction.timeout.ms`, one minute. `CurrentTransactionStartTimeMs` is when the last transaction began, and `TransactionDurationMs` is the time from then to now, so it keeps growing after the commit; both differ on every run.

This is the whole contract between Flink's exactly-once sink and its readers: Flink makes sure the committed transactions hold each result once; readers must read `read_committed` to see only those.

```mistakes
- **Leaving the KafkaSink at its default.** `DeliveryGuarantee.NONE` can lose records on a broker problem. Set `AT_LEAST_ONCE` or `EXACTLY_ONCE`, and turn checkpointing on.
- **Exactly-once without read_committed readers.** The default consumer reads aborted records, so a job that restarted shows duplicates downstream.
- **A transaction timeout shorter than a checkpoint plus a restart.** Kafka aborts the open transaction and the data in it is lost; the broker's `transaction.max.timeout.ms` caps the timeout at 15 minutes unless raised.
- **Sharing a transactional id prefix between jobs.** One job fences the other's writers.
- **Running a Kafka job on a Flink release the connector does not support.** Check the connector's compatibility list; as of the 2.3 docs, no Kafka connector supports 2.3 yet.
- **Forgetting idleness.** One partition that goes quiet, or a source with more readers than partitions, holds every event-time window back.
```

## Practice

```quiz
id: fl-jobmanager
question: Which part of a Flink cluster starts a new JobMaster for each submitted job?
options:
  - The ResourceManager
  - text: The Dispatcher
    correct: true
  - A TaskManager
  - The task slot
explain: The Dispatcher provides the REST interface for submissions; each JobMaster manages one job's execution graph.
```

```quiz
id: fl-savepoint
question: You want to upgrade a Flink job's code without losing its state. What do you take before stopping it?
options:
  - A checkpoint, which Flink deletes when the job is cancelled
  - text: A savepoint, which is owned by you and never deleted by Flink
    correct: true
  - A copy of the consumer group's offsets
  - Nothing; the state is in Kafka
explain: Savepoints exist for planned changes; checkpoints for automatic recovery.
```

```quiz
id: fl-backend
question: A job's keyed state will be far larger than the task managers' memory and should be checkpointed incrementally. Which production-ready state backend fits?
options:
  - hashmap
  - text: rocksdb
    correct: true
  - forst
  - jobmanager
explain: RocksDB keeps state on local disk and supports incremental checkpoints. ForSt goes further, onto remote storage, but its docs call it experimental.
```

```quiz
id: fl-late
question: By default, what does a Flink event-time window do with a record that arrives after the watermark has passed the window's end?
options:
  - Fires again with the record included
  - text: Drops it
    correct: true
  - Holds it until the next window
  - Sends it to a dead-letter topic
explain: Allowed lateness is 0 by default. allowedLateness(...) keeps the window updatable; sideOutputLateData(...) collects what is dropped.
```

```quiz
id: fl-sink-default
question: What delivery guarantee does a KafkaSink built without setDeliveryGuarantee give?
options:
  - EXACTLY_ONCE
  - AT_LEAST_ONCE
  - text: NONE, which may lose messages on a broker problem
    correct: true
  - It refuses to build
explain: The DataStream sink defaults to NONE; the SQL connector's sink.delivery-guarantee defaults to at-least-once.
```

```quiz
id: fl-readers
question: A Flink job writes to Kafka with EXACTLY_ONCE and restarts once. A downstream service with default consumer settings sees one record twice. Why?
options:
  - The sink is not really exactly-once
  - text: The default isolation.level is read_uncommitted, so the service also reads the aborted transaction's records
    correct: true
  - The service's group rebalanced
  - Kafka duplicated the record during replication
explain: Set isolation.level=read_committed on readers of a transactional sink.
```

```task
id: fl-pay-sink
title: Play an exactly-once sink through a failure
goal: |
  Write `~/lab/streams/PaySink.java`, a program with the transactional id `lab-pay-sink` that writes to the topic `pay-out` (created by the setup) in three transactions: it commits `p1`; then writes `p2` and `p3`, flushes and aborts; then writes `p2` and `p3` again and commits. Compile it into `~/lab/streams/out` and run it once.

  A `read_committed` reader must then see `p1`, `p2`, `p3` once each, while a `read_uncommitted` reader sees five records.
folder: /home/learner/lab/streams
setup: |
  @include shared/streams.sh
  fresh_topic pay-out 1
  mkdir -p /home/learner/lab/streams
hints:
  - "Start from `TxnSink.java`: rename the class, change the transactional id and the topic, and give the second and third transactions two `send` calls each."
  - "`javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/PaySink.java`, then `java -Xmx64m -cp \"/opt/kafka/libs/*:$HOME/lab/streams/out\" PaySink`."
  - "Check with `kcat -b localhost:9092 -C -t pay-out -o beginning -e -q -f '%s\\n'` (committed only) and the same with `-X isolation.level=read_uncommitted`."
checks:
  - name: a read_committed reader sees p1, p2, p3 once each
    run: kcat -b localhost:9092 -C -t pay-out -o beginning -e -q -X isolation.level=read_committed -f '%s\n' 2>/dev/null
    expect: |
      p1
      p2
      p3
    within: 30
  - name: a read_uncommitted reader also sees the two aborted records
    run: kcat -b localhost:9092 -C -t pay-out -o beginning -e -q -X isolation.level=read_uncommitted -f '%s\n' 2>/dev/null | wc -l
    expect: "5"
  - name: the transactional id lab-pay-sink ended with a commit
    run: kafka-transactions.sh --bootstrap-server localhost:9092 describe --transactional-id lab-pay-sink 2>/dev/null
    match: '[\s\S]*lab-pay-sink[\s\S]*CompleteCommit[\s\S]*'
    within: 30
solution: |
  mkdir -p ~/lab/streams
  cat > ~/lab/streams/PaySink.java <<'EOF'
  import org.apache.kafka.clients.producer.KafkaProducer;
  import org.apache.kafka.clients.producer.ProducerConfig;
  import org.apache.kafka.clients.producer.ProducerRecord;
  import org.apache.kafka.common.serialization.StringSerializer;

  import java.util.Properties;

  public class PaySink {
      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(ProducerConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(ProducerConfig.TRANSACTIONAL_ID_CONFIG, "lab-pay-sink");
          props.put(ProducerConfig.KEY_SERIALIZER_CLASS_CONFIG, StringSerializer.class);
          props.put(ProducerConfig.VALUE_SERIALIZER_CLASS_CONFIG, StringSerializer.class);

          try (KafkaProducer<String, String> producer = new KafkaProducer<>(props)) {
              producer.initTransactions();

              producer.beginTransaction();
              producer.send(new ProducerRecord<>("pay-out", "p1"));
              producer.commitTransaction();

              producer.beginTransaction();
              producer.send(new ProducerRecord<>("pay-out", "p2"));
              producer.send(new ProducerRecord<>("pay-out", "p3"));
              producer.flush();
              producer.abortTransaction();

              producer.beginTransaction();
              producer.send(new ProducerRecord<>("pay-out", "p2"));
              producer.send(new ProducerRecord<>("pay-out", "p3"));
              producer.commitTransaction();
          }
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/PaySink.java
  java -Xmx64m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" PaySink
```
