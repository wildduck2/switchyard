---
id: spark-structured-streaming
title: Spark Structured Streaming
summary: "Spark Structured Streaming treats a stream as a table that keeps growing and runs your DataFrame query on it incrementally, by default in small batches. Learn its three execution modes as of Spark 4.3, the Kafka source's options and columns, the checkpoint's offset and commit logs, watermarks and output modes, and why its Kafka sink is at-least-once. Then do by hand what startingTimestamp does: find the first offset at or after a time and read from there."
minutes: 35
objectives:
  - Explain Structured Streaming's model (an unbounded input table, an incremental query, a result table) and its micro-batch, continuous and real-time modes
  - Read a Kafka source with its options (subscribe, startingOffsets, startingTimestamp, maxOffsetsPerTrigger, failOnDataLoss) and its columns, and say why it commits no offsets
  - Explain the checkpoint's offset log and commit log, and how a query recovers
  - Use withWatermark with a window, and know what the append, update and complete output modes emit
  - Explain why the Kafka sink is at-least-once and what to do about duplicates
  - Resolve a start position by timestamp with kafka-get-offsets.sh --time and kcat -o s@, as Spark and Flink sources do
sources:
  - title: "Structured Streaming overview (Spark 4.3)"
    url: https://spark.apache.org/docs/latest/streaming/index.html
  - title: "Structured Streaming: getting started"
    url: https://spark.apache.org/docs/latest/streaming/getting-started.html
  - title: "Structured Streaming: APIs on DataFrames and Datasets"
    url: https://spark.apache.org/docs/latest/streaming/apis-on-dataframes-and-datasets.html
  - title: "Structured Streaming + Kafka integration guide"
    url: https://spark.apache.org/docs/latest/streaming/structured-streaming-kafka-integration.html
  - title: "Structured Streaming: real-time mode"
    url: https://spark.apache.org/docs/latest/streaming/real-time-mode.html
  - title: "Structured Streaming: performance tips"
    url: https://spark.apache.org/docs/latest/streaming/performance-tips.html
  - title: "Apache Spark news (releases)"
    url: https://spark.apache.org/news/index.html
resources:
  - title: "Spark cluster mode overview"
    url: https://spark.apache.org/docs/latest/cluster-overview.html
    kind: docs
    note: The driver, the executors and the cluster managers Spark runs on.
  - title: "kafka-get-offsets.sh in the Kafka 4.4 operations docs"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
    kind: docs
    note: The offsets tool this lesson uses to look offsets up by time.
  - title: "kcat README"
    url: https://github.com/edenhill/kcat
    kind: reference
    note: The -o forms, including s@ and e@ for start and end by timestamp.
---

## A table that keeps growing

Apache Spark is a cluster engine for large-scale data processing, best known for batch jobs over files and tables. **Structured Streaming** is its stream engine, built on the same DataFrame and SQL API. The current release is **Spark 4.3.0, of 30 October 2026** ([news](https://spark.apache.org/news/index.html)).

Its model is a table. The stream is an **input table** that rows keep being appended to, and your query is an ordinary DataFrame query over it. "Every trigger interval (say, every 1 second), new rows get appended to the Input Table, which eventually updates the Result Table" ([getting started](https://spark.apache.org/docs/latest/streaming/getting-started.html)). Spark does not rerun the query over the whole table each time; it runs an **incremental** query that combines the previous result, kept as state, with the new rows. "Structured Streaming does not materialize the entire table."

So a team that already writes Spark batch jobs writes a stream job with the same code: `spark.read` becomes `spark.readStream`, `write` becomes `writeStream`.

A Spark application has a **driver**, which plans the query and schedules each batch, and **executors**, which run the tasks, on a cluster manager: standalone, YARN or Kubernetes ([cluster overview](https://spark.apache.org/docs/latest/cluster-overview.html)). As with Flink, you submit the job to a cluster.

## Three execution modes

| Mode | Since | Latency, as the docs state it | Guarantee |
| --- | --- | --- | --- |
| **Micro-batch** (default) | 2.0 | "end-to-end latencies as low as 100 milliseconds" | "exactly-once fault-tolerance guarantees" |
| **Continuous processing** | 2.3 | "as low as 1 millisecond" | "at-least-once guarantees" |
| **Real-time mode** | 4.1.0; stateful operations in 4.3.0 | "often a few milliseconds" | exactly-once processing; delivery depends on the sink |

([overview](https://spark.apache.org/docs/latest/streaming/index.html), [real-time mode](https://spark.apache.org/docs/latest/streaming/real-time-mode.html))

- **Micro-batch** runs the query as "a series of small batch jobs". A **trigger** says when: as soon as the last batch ends (the default), every N seconds (`trigger(processingTime="10 seconds")`), or `availableNow`, which processes everything available in batches and stops: a stream job run like a scheduled batch job.
- **Continuous processing** runs long-lived tasks that process records as they come, with at-least-once guarantees and a limited set of operations.
- **Real-time mode** is the new low-latency path: "Real-time Mode provides the same exactly-once processing guarantees as the default micro-batch engine", but "a sink that performs idempotent or transactional writes can deliver exactly-once, while other sinks deliver at-least-once", and the Kafka sink is one of the latter. The Kafka source is the source that supports it. You turn it on with `.trigger(realTime="5 minutes")` and `outputMode("update")`; the duration "is primarily a checkpoint interval, not the latency target". Some operations, among them stream-stream joins and session windows, are not supported yet.

Micro-batch is what most Spark streaming jobs run, and what the rest of the lesson describes.

## The Kafka source

The connector is a separate package, `org.apache.spark:spark-sql-kafka-0-10_2.13:4.3.0`, added with `spark-submit --packages ...` ([Kafka integration](https://spark.apache.org/docs/latest/streaming/structured-streaming-kafka-integration.html)):

```python
df = (spark.readStream
      .format("kafka")
      .option("kafka.bootstrap.servers", "localhost:9092")
      .option("subscribe", "orders")
      .option("startingOffsets", "earliest")
      .option("maxOffsetsPerTrigger", 10000)
      .load())

orders = df.selectExpr("CAST(key AS STRING) AS customer", "CAST(value AS STRING) AS body", "timestamp")
```

Each Kafka record becomes a row with these columns:

| Column | Type | What it is |
| --- | --- | --- |
| `key`, `value` | binary | the record's bytes; `CAST(... AS STRING)` or a `from_json`/`from_avro` turns them into columns |
| `topic`, `partition`, `offset` | string, int, long | where the record came from |
| `timestamp` | timestamp | the record's Kafka timestamp |
| `timestampType` | int | 0 for `CreateTime`, 1 for `LogAppendTime` |
| `headers` | array | only with `includeHeaders=true` |

The options that matter most:

| Option | Default | What it does |
| --- | --- | --- |
| `subscribe` / `subscribePattern` / `assign` | (one is required) | a topic list, a regex, or explicit partitions as JSON |
| `kafka.bootstrap.servers` | (required) | any option prefixed `kafka.` goes to the Kafka consumer |
| `startingOffsets` | `latest` for streaming, `earliest` for batch | where a query **with no checkpoint** starts; or JSON per partition, `-2` earliest, `-1` latest |
| `startingTimestamp` | none | start at the first offset at or after this time, on every partition; takes precedence over `startingOffsetsByTimestamp` and `startingOffsets` |
| `maxOffsetsPerTrigger` | none | a cap on records per batch, so a large backlog is worked off in batches of bounded size |
| `failOnDataLoss` | `true` | fail the query when offsets it expected are gone (topic deleted, retention passed); "This may be a false alarm" |
| `minPartitions` | none | split Kafka partitions into more Spark tasks, a hint |

Two things a Kafka user notices:

- **The default start is `latest`.** A new streaming query reads only what arrives after it starts, the opposite of Flink's `earliest()` default.
- **No consumer group of yours, and no commits.** "Kafka source will create a unique group id for each query automatically" (prefix `spark-kafka-source`), "Kafka source doesn't commit any offset", and `auto.offset.reset` cannot be set: "Structured Streaming manages which offsets are consumed internally, rather than rely on the kafka Consumer to do it." Setting `kafka.group.id` is possible but to "do this with extreme caution".

## The checkpoint

Every streaming query gets a `checkpointLocation`, a directory on durable storage. "The engine uses checkpointing and write-ahead logs to record the offset range of the data being processed in each trigger" ([getting started](https://spark.apache.org/docs/latest/streaming/getting-started.html)). It holds two logs ([performance tips](https://spark.apache.org/docs/latest/streaming/performance-tips.html)), plus the state of stateful operators:

- **The offset log**: before batch N runs, Spark writes the offset range it will process.
- **The commit log**: after batch N has written its output, Spark records that it is done. So the commit log is never ahead of the offset log; the performance tips page, on restarting a query, asks you to "ensure the latest batch for commit log is equal or one batch earlier than the latest batch for offset log".

On restart, a batch that is in the offset log but not in the commit log is run again, over exactly the same offsets. This is the reader with its own checkpoint from the first lesson of this module, with its `batch` and `offset` files: the same range, reprocessed after a crash. Whether the output then has duplicates depends on the sink.

## Watermarks and output modes

A windowed count with a watermark ([APIs](https://spark.apache.org/docs/latest/streaming/apis-on-dataframes-and-datasets.html)):

```python
from pyspark.sql.functions import window

counts = (orders
    .withWatermark("timestamp", "10 minutes")
    .groupBy(window("timestamp", "1 minute"), "customer")
    .count())

query = (counts.selectExpr("customer AS key", "CAST(count AS STRING) AS value")
    .writeStream
    .format("kafka")
    .option("kafka.bootstrap.servers", "localhost:9092")
    .option("topic", "order-counts")
    .option("checkpointLocation", "/checkpoints/order-counts")
    .outputMode("update")
    .start())
```

- **`withWatermark("timestamp", "10 minutes")`**: the watermark is the max event time seen minus 10 minutes. "For a specific window ending at time T, the engine will maintain state and allow late data to update the state until (max event time seen by the engine - late threshold > T)."
- The guarantee is one-sided: "A watermark delay of '2 hours' guarantees that the engine will never drop any data that is less than 2 hours delayed", but data later than that "is not guaranteed to be dropped; it may or may not get aggregated". Kafka Streams' grace period is exact: a record for a closed window is always dropped.
- **`groupBy(window("timestamp", "1 minute"), "customer")`**: tumbling one-minute windows per customer; `window(col, "10 minutes", "5 minutes")` would be hopping windows.
- **The Kafka sink** wants a `value` column (and optionally `key`, `topic`, `headers`, `partition`), so the query renames and casts its columns.

The **output mode** says what each batch writes:

| Mode | What each batch emits | With a windowed aggregation and a watermark |
| --- | --- | --- |
| `append` | only rows that will never change again | a window is emitted once, after the watermark passes it: Kafka Streams' `suppress(untilWindowCloses(...))` |
| `update` | the rows that changed in this batch | every update, like Kafka Streams without suppression; the watermark still drops old state |
| `complete` | the whole result table, every batch | state is never dropped |

## The Kafka sink: at-least-once

The integration guide is plain about it: "Take note that Apache Kafka only supports at least once write semantics. Consequently, when writing (either Streaming Queries or Batch Queries) to Kafka, some records may be duplicated" ([Kafka integration](https://spark.apache.org/docs/latest/streaming/structured-streaming-kafka-integration.html)). The page does not mention transactions or `isolation.level` at all. A batch that is rerun after a crash writes its records again.

Kafka itself has had transactions since 0.11 (Flink's sink uses them); the "only" describes what Spark's sink does with Kafka. The ways around it:

- **Make the output idempotent by key**: write a key that identifies the result (the customer and the window start), and read the topic as a table, the latest value per key. A duplicate is then a second identical update.
- **Deduplicate downstream**: a consumer keeps the ids it has seen, or a later Spark query uses `dropDuplicatesWithinWatermark(["id"])`, which drops duplicates arriving within the watermark's delay.
- **Write to a sink that is idempotent**: Spark's file and table sinks (Delta Lake, Iceberg) commit each batch once, which is why Spark streaming jobs often end in a lakehouse table, not in Kafka.

## Starting from a time

`startingTimestamp` and Flink's `OffsetsInitializer.timestamp(ms)` answer the same question: from which offset on each partition does "from 10:00 on" begin? Both ask Kafka with the **ListOffsets** request by timestamp, which returns, per partition, the earliest offset whose timestamp is at or after the given time. `kafka-get-offsets.sh --time` sends the same request.

Create a topic and send three events, then two more a moment later:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic sp-events --partitions 1
Created topic sp-events.

$ printf 'e1\ne2\ne3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic sp-events

$ kcat -b localhost:9092 -C -t sp-events -o beginning -e -q -f '%o %T %s\n'
%4|1794710461.628|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
0 1794710461158 e1
1 1794710461167 e2
2 1794710461167 e3
```

- **The `%4|...|CONFWARN|...` line** is not a record. It is a warning from librdkafka, the library kcat is built on, printed on stderr; [[first-steps]] explained it. kcat turns on the old setting `api.version.request` itself when its format prints `%T`, or when `-o s@` looks offsets up by time, and this librdkafka marks that setting deprecated. It changes nothing in what is read, and it never reaches a pipe, a file or a `$(...)`, which take only stdout.
- **`-f '%o %T %s\n'`**: offset, timestamp in milliseconds since 1970 (here `CreateTime`, set by the producer), value. The three were sent within a few milliseconds of each other; yours have other values.

Take the moment just after the last of them as the mark, then send the rest:

```console runnable
$ mkdir -p ~/lab/spark

$ echo $(( $(kcat -b localhost:9092 -C -t sp-events -o -1 -e -q -f '%T') + 1 )) > ~/lab/spark/mark
%4|1794710462.237|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.

$ printf 'e4\ne5\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic sp-events
```

- **`kcat ... -o -1 -e -q -f '%T'`**: start one record before the end (`-o -1`, the last record), print its timestamp, stop. The same warning shows on the terminal, while `$(...)` takes only the timestamp from stdout. `$(( ... + 1 ))` adds a millisecond: the mark is later than every record so far, and earlier than the two the next command sends, which a new JVM a second later stamps with its own time.

Now ask Kafka where the mark falls:

```console runnable
$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sp-events --time $(cat ~/lab/spark/mark)
sp-events:0:3

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sp-events --time -2
sp-events:0:0

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sp-events --time -1
sp-events:0:5
```

- **`--time <ms>`**: offset 3, the first record at or after the mark, `e4`. That is what `startingTimestamp` would resolve to for partition 0.
- **`--time -2`** is the earliest offset, `startingOffsets=earliest` (`-2` in Spark's JSON form too); **`--time -1`** the end offset, `latest` (`-1`). With a time later than every record, the answer is the end offset.

kcat can look up and read in one step with `-o s@<ms>`, start at a timestamp:

```console runnable
$ kcat -b localhost:9092 -C -t sp-events -o s@$(cat ~/lab/spark/mark) -e -q -f '%o %s\n'
%4|1794710468.012|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
3 e4
4 e5
```

The warning is there again, this time because `-o s@` looks the offset up by time. kcat found offset 3, the same answer as `kafka-get-offsets.sh --time`, and read `e4` and `e5`.

The lookup uses record timestamps, so it is only as good as they are: with `CreateTime`, a producer with a wrong clock moves the answer. A topic with `LogAppendTime` gives broker times instead.

## When teams pick Spark

From the docs' own framing and the model above:

- **The team and the data are already on Spark**: batch jobs on a lakehouse, notebooks, Databricks or a Spark cluster. One API for batch and stream, one engine to run.
- **The output is a table, not a topic**: Delta Lake or Iceberg sinks commit each batch once, which sidesteps the at-least-once Kafka sink.
- **Seconds of latency are fine**: micro-batches of a second or more, with `availableNow` for jobs that run on a schedule.

It is a weaker fit for per-record latency in milliseconds with large state (Flink's ground, or Spark's newer real-time mode with its limits), for Kafka-to-Kafka exactly-once (Flink, Kafka Streams), and for a small service with no cluster to run (Kafka Streams).

```mistakes
- **Expecting a new query to read the topic's history.** Streaming `startingOffsets` defaults to `latest`; set `earliest` or a timestamp.
- **Changing `startingOffsets` on a query that has a checkpoint.** The checkpoint wins; the option applies only to a query started without one.
- **Reading a Spark query's progress from Kafka.** It commits no offsets and uses a generated group id; use the query's progress metrics.
- **Assuming exactly-once into Kafka.** The Kafka sink is at-least-once; key the output so duplicates are harmless, or deduplicate downstream.
- **Reading the watermark as a hard cut-off.** Spark guarantees not to drop data within the delay, but may still aggregate some data that is later.
- **Leaving `failOnDataLoss` on for a topic with short retention.** A query that falls behind retention stops; decide whether that is what you want, and say so explicitly.
```

## Practice

```quiz
id: sp-model
question: In Structured Streaming's model, what is a stream?
options:
  - A sequence of RDDs
  - text: An input table that rows keep being appended to, queried incrementally
    correct: true
  - A Kafka consumer group
  - A file Spark tails
explain: The query is an ordinary DataFrame query; Spark keeps its result up to date as rows arrive, without rereading the whole table.
```

```quiz
id: sp-default-start
question: A new Spark streaming query with no checkpoint and no startingOffsets reads a topic that already holds a million records. Where does it start?
options:
  - At the earliest offset
  - At the group's committed offsets
  - text: At the latest offset, so it reads only new records
    correct: true
  - It fails until startingOffsets is set
explain: Streaming queries default to latest; batch queries to earliest. Flink's KafkaSource defaults to earliest.
```

```quiz
id: sp-commits
question: Where does a Spark Structured Streaming query keep the Kafka offsets it has processed?
options:
  - In __consumer_offsets, under spark-kafka-source
  - text: In the offset and commit logs of its checkpointLocation
    correct: true
  - In the Kafka record headers
  - Nowhere; it rereads from the start on restart
explain: The Kafka source commits nothing. A batch in the offset log but not the commit log is rerun on restart.
```

```quiz
id: sp-sink
question: What guarantee does Spark's Kafka sink give when a batch is rerun after a failure?
options:
  - Exactly-once, with Kafka transactions
  - text: At-least-once; records of the rerun batch may be written twice
    correct: true
  - At-most-once
  - It depends on acks
explain: Key the output so a duplicate is a repeated update, deduplicate downstream, or write to an idempotent table sink.
```

```quiz
id: sp-append
question: A windowed count with a watermark runs in append mode. When is a window's count written?
options:
  - On every batch that changes it
  - text: Once, after the watermark passes the window's end
    correct: true
  - Every batch, with the whole result table
  - Only when the query stops
explain: Append emits rows that will never change; update emits each change; complete emits everything each batch.
```

```quiz
id: sp-ts-lookup
question: A topic's partition holds records with timestamps 100, 200, 300 at offsets 0, 1, 2. What does a lookup by timestamp 150 return?
options:
  - Offset 0
  - text: Offset 1, the first record at or after 150
    correct: true
  - Offset 2
  - The end offset, 3
explain: That is what startingTimestamp, Flink's OffsetsInitializer.timestamp and kafka-get-offsets.sh --time all resolve to.
```

```command
id: sp-earliest-cmd
question: Print the earliest offset of every partition of the topic `sp-events` with kafka-get-offsets.sh on localhost:9092.
accept:
  - kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sp-events --time -2
pattern: '^kafka-get-offsets\.sh --bootstrap-server localhost:9092 --topic sp-events --time -2$'
placeholder: kafka-get-offsets.sh …
```

```task
id: sp-from-mark
title: Start from a point in time
goal: |
  The setup creates the topic `sp-orders` (one partition). Send the three values `a1`, `a2`, `a3`. Write the timestamp of the last of them plus one millisecond to `~/lab/spark/mark`. Then send `b1` and `b2`.

  Look up the offset for the mark with `kafka-get-offsets.sh` and save its output to `~/lab/spark/start.txt`, then read the topic from the mark with kcat and save the values, one per line, to `~/lab/spark/from-mark.txt`.
folder: /home/learner/lab/spark
setup: |
  @include shared/streams.sh
  fresh_topic sp-orders 1
  rm -rf /home/learner/lab/spark
hints:
  - "`echo $(( $(kcat -b localhost:9092 -C -t sp-orders -o -1 -e -q -f '%T') + 1 )) > ~/lab/spark/mark` right after sending `a1` to `a3`."
  - "`kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sp-orders --time $(cat ~/lab/spark/mark) > ~/lab/spark/start.txt`"
  - "`kcat -b localhost:9092 -C -t sp-orders -o s@$(cat ~/lab/spark/mark) -e -q -f '%s\\n' > ~/lab/spark/from-mark.txt`"
checks:
  - name: the mark is a timestamp in milliseconds
    run: cat /home/learner/lab/spark/mark
    match: '[0-9]{13}'
  - name: the lookup found offset 3, the first record after the mark
    run: cat /home/learner/lab/spark/start.txt
    expect: "sp-orders:0:3"
  - name: reading from the mark gave b1 and b2
    run: cat /home/learner/lab/spark/from-mark.txt
    expect: |
      b1
      b2
  - name: the topic holds the five records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sp-orders --time -1
    expect: "sp-orders:0:5"
solution: |
  mkdir -p ~/lab/spark
  printf 'a1\na2\na3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic sp-orders
  echo $(( $(kcat -b localhost:9092 -C -t sp-orders -o -1 -e -q -f '%T') + 1 )) > ~/lab/spark/mark
  printf 'b1\nb2\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic sp-orders
  kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sp-orders --time $(cat ~/lab/spark/mark) > ~/lab/spark/start.txt
  kcat -b localhost:9092 -C -t sp-orders -o s@$(cat ~/lab/spark/mark) -e -q -f '%s\n' > ~/lab/spark/from-mark.txt
```
