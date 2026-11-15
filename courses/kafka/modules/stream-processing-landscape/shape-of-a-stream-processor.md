---
id: shape-of-a-stream-processor
title: The shape of a stream processor
summary: "Kafka Streams, Flink, Spark Structured Streaming and ksqlDB look different from the outside, but each has sources, operators, state, a clock and sinks, and each must remember how far it has read. Learn the parts and their names in each engine, tell a library from a cluster, place event time, watermarks and grace periods, and see where each engine keeps its progress: Kafka's committed offsets and changelogs, or a checkpoint of its own. Then run a reader that keeps its position outside Kafka, the way Flink and Spark do."
minutes: 35
objectives:
  - Name the parts every stream processor has (sources, operators, state, time, sinks) and what each engine calls them
  - Tell a library (Kafka Streams) from a cluster (Flink, Spark) and a server (ksqlDB), and what each means to run
  - Place event time, ingestion time and processing time, and compare Flink and Spark watermarks with Kafka Streams' stream time and grace period
  - Explain where Kafka Streams, Flink and Spark keep their read position and their state, and what that means for lag monitoring
  - Run a reader that assigns a partition, keeps its position in a checkpoint file and resumes from it, and say why it is at-least-once
sources:
  - title: "Kafka Streams: core concepts"
    url: https://kafka.apache.org/44/streams/core-concepts/
  - title: "Flink: timely stream processing (event time, watermarks)"
    url: https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/concepts/time/
  - title: "Flink: stateful stream processing (checkpoints, barriers)"
    url: https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/concepts/stateful-stream-processing/
  - title: "Spark Structured Streaming: getting started (fault tolerance)"
    url: https://spark.apache.org/docs/latest/streaming/getting-started.html
  - title: "Spark Structured Streaming + Kafka integration guide"
    url: https://spark.apache.org/docs/latest/streaming/structured-streaming-kafka-integration.html
  - title: "ksqlDB: how it works"
    url: https://docs.ksqldb.io/en/latest/operate-and-deploy/how-it-works/
resources:
  - title: "Flink: Kafka DataStream connector (offset committing)"
    url: https://nightlies.apache.org/flink/flink-docs-release-2.2/docs/connectors/datastream/kafka/
    kind: docs
    note: Where the Flink docs say the Kafka source does not rely on committed offsets for fault tolerance.
  - title: "Spark Structured Streaming: performance tips (offset and commit logs)"
    url: https://spark.apache.org/docs/latest/streaming/performance-tips.html
    kind: docs
    note: Describes the offset log and the commit log in a query's checkpoint, and what breaks when they disagree.
  - title: "The Dataflow Model (Akidau et al., VLDB 2015)"
    url: https://www.vldb.org/pvldb/vol8/p1792-Akidau.pdf
    kind: article
    note: The paper behind watermarks, triggers and allowed lateness as Beam, Flink and Spark use them.
---

## One job, four engines

Take one job: count orders per customer per minute, from a Kafka topic, and write the counts to another topic. [[kafka-streams-basics]] and [[streams-state-and-windows]] wrote jobs like it as Kafka Streams programs. Apache Flink, Spark Structured Streaming and ksqlDB do the same job, and so do the managed services built on them. This module compares them.

Only Kafka runs in this sandbox (and a JDK, from the `kafka-dev` add-on, for small Java programs). Flink and Spark need a cluster of their own and more memory than the node has, so they are taught from their documentation, with their code shown but not run. What *does* run here is each mechanism they share with Kafka Streams, built with Kafka's own tools: a read position kept outside Kafka (this lesson), a transactional sink (the Flink lesson), a start position found by timestamp (the Spark lesson), a table kept by a persistent query (the ksqlDB lesson) and exactly-once processing (the last lesson).

## The parts

Every stream processor has the same five parts, under different names:

| Part | What it does | Kafka Streams | Flink | Spark Structured Streaming | ksqlDB |
| --- | --- | --- | --- | --- | --- |
| **Source** | reads records and knows its position | `builder.stream(topic)` | `KafkaSource`, `env.fromSource(...)` | `spark.readStream.format("kafka")` | `CREATE STREAM ... WITH (KAFKA_TOPIC=...)` |
| **Operators** | one step per record or per group | DSL operations: `filter`, `mapValues`, `groupBy`, `join` | DataStream operators: `map`, `keyBy`, `window`; or SQL | DataFrame operations: `select`, `groupBy`, `window` | SQL: `WHERE`, `GROUP BY`, `JOIN` |
| **State** | what an operator remembers between records | state stores (RocksDB), backed by changelog topics | keyed state in a state backend, snapshotted in checkpoints | state store per partition, in the checkpoint | Kafka Streams state stores, underneath |
| **Time** | which clock windows use, and when they close | the record timestamp, stream time, grace period | event time and watermarks | event-time column and `withWatermark` | `ROWTIME`, `GRACE PERIOD` |
| **Sink** | writes results | `to(topic)` | `KafkaSink`, `stream.sinkTo(...)` | `writeStream.format("kafka")` | the topic behind `CREATE ... AS SELECT` |

The names differ; the shape does not. An operator that needs state keeps it **per key**, and the engine moves the key's state with the key when work is spread over more machines. Flink's docs describe its keyed state as "an embedded key/value store" ([stateful stream processing](https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/concepts/stateful-stream-processing/)); Kafka Streams' is one, RocksDB.

## Library, cluster, server

What you deploy is the first real difference.

- **Kafka Streams is a library.** Your program links a jar, and you run copies of the program; the copies form a consumer group and share the partitions ([[kafka-streams-basics]]). There is nothing else to run.
- **Flink and Spark are clusters.** A coordinator (Flink's job manager, Spark's driver) plans the work and hands pieces of it to workers (Flink's task managers, Spark's executors). You package your job and **submit** it to the cluster, which runs it, restarts failed pieces and rescales it. The cluster runs on Kubernetes, YARN, standalone machines, or as a managed service.
- **ksqlDB is a server.** You run ksqlDB servers and send them SQL statements over a REST API or the CLI; "ksqlDB is built on Kafka Streams", and each persistent statement becomes a Kafka Streams application inside the server ([how it works](https://docs.ksqldb.io/en/latest/operate-and-deploy/how-it-works/)).

A library fits the way a team already ships services: a container, a health check, a deployment. A cluster is one more platform to run, and in return it does things a library leaves to you: scheduling, rescaling, reading from many systems besides Kafka, and SQL.

## Time

[[streams-state-and-windows]] separated three clocks: **event time** (when the event happened, at its source), **ingestion time** (when the broker stored it, a topic with `LogAppendTime`) and **processing time** (when the processor happens to look at it). Every engine supports the first and the last; Flink's docs define them the same way: "Event time is the time that each individual event occurred on its producing device", while "processing time refers to the system time of the machine that is executing the respective operation" ([time](https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/concepts/time/)).

The hard part is out-of-order data: when can a window of event time close, if a late record might still arrive? The engines answer with two forms of the same idea.

- **Kafka Streams: stream time and grace.** Each task's stream time is the largest timestamp it has seen. A window closes when stream time passes its end plus the **grace period**, and a record for a closed window is dropped.
- **Flink, Spark and Beam: watermarks.** "A Watermark(t) declares that event time has reached time t in that stream" ([Flink, time](https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/concepts/time/)). The usual watermark is the largest event time seen minus a fixed bound on how out of order the data is: Flink's `forBoundedOutOfOrderness(Duration.ofSeconds(20))`, Spark's `withWatermark("timestamp", "10 minutes")`. A window fires when the watermark passes its end.

A bound of 20 seconds on a watermark and a grace period of 20 seconds accept the same late records. The difference is where the clock lives. Kafka Streams keeps one per task, so a quiet partition holds back only its own windows. Flink takes the **minimum** over its inputs: an operator's "current event time is the minimum of its input streams' event times" ([time](https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/concepts/time/)), so one idle Kafka partition holds back every window downstream, which is why Flink's watermark strategies have `withIdleness(...)`. The Flink lesson comes back to this.

## Progress and state: changelogs and checkpoints

A stream processor that crashes must come back knowing two things: how far it had read, and what its state was at that point. If the two do not match, it counts some records twice or not at all. This is where the engines differ most.

| | Read position | State | Recovery |
| --- | --- | --- | --- |
| **Kafka Streams** | committed offsets in `__consumer_offsets`, under the `application.id` group | local stores, every write also sent to a compacted **changelog topic** | restore each store from its changelog, resume from the committed offsets; under exactly-once both move in one transaction |
| **Flink** | inside the **checkpoint**: "for each parallel stream data source, the offset/position in the stream when the snapshot was started" | inside the same checkpoint, written by the state backend to durable storage (S3, HDFS) | redeploy the job, give every operator its state from the last completed checkpoint, reset the sources to its positions ([stateful stream processing](https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/concepts/stateful-stream-processing/)) |
| **Spark** | the query's `checkpointLocation`: "The engine uses checkpointing and write-ahead logs to record the offset range of the data being processed in each trigger" ([getting started](https://spark.apache.org/docs/latest/streaming/getting-started.html)) | state store files in the same checkpoint directory | rerun the last batch whose offsets were logged but not committed |
| **ksqlDB** | as Kafka Streams | as Kafka Streams | as Kafka Streams |

Kafka Streams keeps everything in Kafka; Flink and Spark keep everything in a checkpoint of their own and treat Kafka as a replayable source. A Flink checkpoint is a consistent snapshot of the whole job: the job manager starts it, the sources inject **barriers** into the streams, "barriers never overtake records", and each operator saves its state when the barrier passes, so the snapshot holds the state that matches the source positions exactly ([stateful stream processing](https://nightlies.apache.org/flink/flink-docs-release-2.3/docs/concepts/stateful-stream-processing/)).

This has a consequence an operator meets on day one: **lag**.

- A Kafka Streams application's lag is in `kafka-consumer-groups.sh --describe --group <application.id>`, like any group's.
- Flink's Kafka source "commits the current consuming offset when checkpoints are completed", but "does NOT rely on committed offsets for fault tolerance. Committing offset is only for exposing the progress of consumer and consuming group for monitoring" ([Flink Kafka connector](https://nightlies.apache.org/flink/flink-docs-release-2.2/docs/connectors/datastream/kafka/)). The group's lag is up to one checkpoint interval behind, and resetting the group's offsets does nothing to a job restored from a checkpoint.
- Spark's Kafka source "doesn't commit any offset", and creates "a unique group id for each query automatically" ([Spark + Kafka](https://spark.apache.org/docs/latest/streaming/structured-streaming-kafka-integration.html)). Kafka's group tools see nothing useful; lag comes from Spark's own progress metrics.

## A reader with its own checkpoint

A Flink or Spark source does not join a group to share partitions; the engine decides which worker reads which partition and **assigns** them, and keeps the position itself. You can build the same thing with Kafka's tools: a reader that assigns a partition, decides which offsets this batch covers, processes them, and only then records the new position in a file. It is Spark's micro-batch in miniature: an offset log entry, the batch, a commit entry.

Make a topic with three orders:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic ck-orders --partitions 1
Created topic ck-orders.

$ printf 'o1\no2\no3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ck-orders

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ck-orders --partitions 0
ck-orders:0:3
```

- The producer reads one record per line from the pipe and prints nothing.
- **`kafka-get-offsets.sh`** asks the broker for offsets without joining a group. With no `--time` it returns the **end offset**, the offset the next record will get, as `topic:partition:offset`. Three records, offsets 0 to 2, so the end is 3. `--partitions 0` limits it to partition 0.

Now the batch. It is several commands in a row, so it goes in one block:

```sh runnable
mkdir -p ~/lab/ckpt
start=$(cat ~/lab/ckpt/offset 2>/dev/null || echo 0)
end=$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ck-orders --partitions 0 | cut -d: -f3)
echo "$start $end" > ~/lab/ckpt/batch
kcat -b localhost:9092 -C -t ck-orders -p 0 -o "$start" -e -q -f '%o %s\n' | awk -v end="$end" '$1 < end {sub(/^[0-9]+ /, ""); print}' >> ~/lab/ckpt/out.txt
echo "$end" > ~/lab/ckpt/offset
```

Line by line:

- **`start=$(cat ~/lab/ckpt/offset 2>/dev/null || echo 0)`**: the position from the last run, or 0 when there is no checkpoint yet. `2>/dev/null` hides the "No such file" message of the first run.
- **`end=$(... | cut -d: -f3)`**: the end offset now, the third `:`-separated field of `ck-orders:0:3`. Records that arrive after this moment belong to the next batch. Fixing the range *before* reading is what Spark does: "every trigger", it decides the offset range and logs it.
- **`echo "$start $end" > ~/lab/ckpt/batch`**: the batch's range, written before any work. It is this reader's **offset log**. After a crash, it says what the unfinished batch was meant to cover.
- **`kcat -C -t ck-orders -p 0 -o "$start" -e -q -f '%o %s\n'`**: consume (`-C`) partition 0 (`-p 0`) from offset `$start` (`-o`), exit at the end of the partition (`-e`), quietly (`-q`), printing the offset and the value. With `-p` and no `-G`, kcat **assigns** the partition: no group, no committed offsets, nothing in `__consumer_offsets`.
- **`awk -v end="$end" '$1 < end {...}'`** keeps only records below the batch's end, in case more arrived while kcat read, drops the offset with `sub(...)`, and prints the value. **`>> ~/lab/ckpt/out.txt`** appends the batch to the output, the sink.
- **`echo "$end" > ~/lab/ckpt/offset`**: the new position, written last. It is this reader's **commit log**.

Run it, then look at what it left:

```console runnable
$ cat ~/lab/ckpt/batch ~/lab/ckpt/offset
0 3
3

$ cat ~/lab/ckpt/out.txt
o1
o2
o3
```

- **`0 3`**: the batch covered offsets 0 up to, not including, 3.
- **`3`**: the next batch starts at offset 3.
- **`out.txt`** has the three orders.

Two more orders arrive. Send them:

```console runnable
$ printf 'o4\no5\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ck-orders
```

Then run the batch again, the same steps as before:

```sh runnable
start=$(cat ~/lab/ckpt/offset 2>/dev/null || echo 0)
end=$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ck-orders --partitions 0 | cut -d: -f3)
echo "$start $end" > ~/lab/ckpt/batch
kcat -b localhost:9092 -C -t ck-orders -p 0 -o "$start" -e -q -f '%o %s\n' | awk -v end="$end" '$1 < end {sub(/^[0-9]+ /, ""); print}' >> ~/lab/ckpt/out.txt
echo "$end" > ~/lab/ckpt/offset
```

And read the files:

```console runnable
$ cat ~/lab/ckpt/batch ~/lab/ckpt/offset
3 5
5

$ cat ~/lab/ckpt/out.txt
o1
o2
o3
o4
o5

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list
```

- **`3 5`** and **`5`**: the second batch started where the checkpoint said, offset 3, and covered up to, not including, 5, the end after `o4` and `o5`. The next batch starts at 5.
- **`out.txt`** has `o1` to `o5`, each order once: the first batch's three, then the second's two.
- **The group list is empty**: `--list` prints nothing, because neither kcat with `-p` nor the console producer joins a group. Kafka has no idea how far this reader has got. That is the position of a Spark query: its progress is in its checkpoint directory, and Kafka's lag tools have nothing to show.

### What happens on a crash

Suppose the reader dies after appending to `out.txt` but before writing `offset`. The next run reads the old offset and processes the same range again: the orders appear in `out.txt` twice. The checkpoint makes the reader **at-least-once**, not exactly-once.

Every checkpointing engine meets this at its sink, and closes the gap in one of two ways:

- **An idempotent sink**: writing the same batch twice gives the same result, for example an upsert by key, or a file named after the batch number that is overwritten. Spark: "The streaming sinks are designed to be idempotent for handling reprocessing", and "using replayable sources and idempotent sinks, Structured Streaming can ensure end-to-end exactly-once semantics" ([getting started](https://spark.apache.org/docs/latest/streaming/getting-started.html)).
- **A transactional sink**: the output of a batch stays invisible until the checkpoint that covers it is complete, then is committed in one step. Flink's Kafka sink does this with Kafka transactions, the next lesson's subject.

Kafka Streams avoids the gap a third way: its offsets, its state and its output are all in Kafka, so one Kafka transaction covers all three ([[transactions-and-exactly-once]]).

```mistakes
- **Reading a Flink or Spark job's lag from its consumer group.** Flink commits offsets only when a checkpoint completes, for monitoring; Spark commits none and uses a new group id per query. Use the engine's own metrics.
- **Resetting a group's offsets to move a Flink or Spark job.** The job restores its positions from its checkpoint and ignores the group. Change the start position in the job, or start it without its checkpoint.
- **Writing the position before the output.** The reader then skips a batch after a crash: at-most-once. Position last gives at-least-once; exactly-once needs an idempotent or transactional sink.
- **Treating a watermark bound and a grace period as different ideas.** They are the same allowance for out-of-order data; the difference is whether the clock is per task (Kafka Streams) or the minimum over inputs (Flink).
- **Expecting a library to schedule itself.** Kafka Streams has no cluster: rescaling is starting or stopping copies of your program.
```

## Practice

```quiz
id: sh-parts
question: In Flink, what plays the role of Kafka Streams' state store with its changelog topic?
options:
  - The consumer group's committed offsets
  - text: Keyed state in a state backend, snapshotted with the source positions in a checkpoint
    correct: true
  - A compacted topic Flink creates per operator
  - The job manager's memory
explain: Flink keeps state and positions in its own checkpoints, in durable storage; Kafka is only the replayable source.
```

```quiz
id: sh-library
question: Which of these is a library linked into your own program rather than a cluster or server you run?
options:
  - text: Kafka Streams
    correct: true
  - Apache Flink
  - Spark Structured Streaming
  - ksqlDB
explain: Flink and Spark run jobs submitted to a cluster; ksqlDB servers run Kafka Streams applications for the SQL you send them.
```

```quiz
id: sh-watermark
question: A Flink job reads a Kafka topic with 4 partitions, and partition 3 receives nothing for an hour. With a plain bounded-out-of-orderness watermark, what happens to event-time windows downstream?
options:
  - Only windows for keys on partition 3 wait
  - text: All of them wait, because the operator's event time is the minimum over its inputs
    correct: true
  - They close on processing time instead
  - Flink drops partition 3
explain: withIdleness(...) marks a silent input as idle so it stops holding the watermark back. Kafka Streams' stream time is per task, so there only that partition's windows wait.
```

```quiz
id: sh-lag
question: Why does `kafka-consumer-groups.sh` show nothing useful for a Spark Structured Streaming query?
options:
  - Spark uses a different Kafka protocol
  - text: Spark's Kafka source commits no offsets and keeps its progress in the query's checkpoint
    correct: true
  - Spark deletes its group after each batch
  - The tool needs a Spark plugin
explain: Spark creates a unique group id per query and records offset ranges in its own offset log.
```

```quiz
id: sh-crash
question: The lesson's reader crashes after appending a batch to out.txt and before writing the new offset. What does the next run do?
options:
  - Skips the batch
  - text: Reads the same range again, so the batch appears twice in out.txt
    correct: true
  - Detects the crash and deduplicates
  - Fails until the file is fixed
explain: Position last makes it at-least-once. An idempotent or transactional sink is what makes the result exactly-once.
```

```quiz
id: sh-grace
question: Which Kafka Streams setting plays the part of a Flink watermark's out-of-orderness bound?
options:
  - commit.interval.ms
  - text: The window's grace period
    correct: true
  - The record cache size
  - num.stream.threads
explain: Both say how late a record may be and still count in its window.
```

```task
id: sh-payments
title: A checkpointed reader of your own
goal: |
  Build the lesson's reader for the topic `ck-payments` (one partition, created by the setup), keeping its files in `~/lab/ckpt-pay`: the batch range in `batch`, the next offset in `offset`, the values in `out.txt`.

  Send the four values `p1` to `p4`, run one batch, then send `p5` and `p6` and run a second batch. Each value must be in `out.txt` exactly once, in order, and the reader must not use a consumer group.
folder: /home/learner/lab/ckpt-pay
setup: |
  @include shared/streams.sh
  fresh_topic ck-payments 1
  rm -rf /home/learner/lab/ckpt-pay
hints:
  - "Copy the lesson's batch block and change `~/lab/ckpt` to `~/lab/ckpt-pay` and `ck-orders` to `ck-payments` everywhere."
  - "`printf 'p1\\np2\\np3\\np4\\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ck-payments` sends the first four."
  - "After the second batch, `batch` holds `4 6` and `offset` holds `6`."
checks:
  - name: out.txt holds p1 to p6 once each, in order
    run: cat /home/learner/lab/ckpt-pay/out.txt
    expect: |
      p1
      p2
      p3
      p4
      p5
      p6
  - name: the checkpoint says the next batch starts at offset 6
    run: cat /home/learner/lab/ckpt-pay/offset
    expect: "6"
  - name: the last batch covered offsets 4 to 6
    run: cat /home/learner/lab/ckpt-pay/batch
    expect: "4 6"
  - name: the topic holds exactly the six records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ck-payments --partitions 0
    expect: "ck-payments:0:6"
solution: |
  mkdir -p ~/lab/ckpt-pay
  printf 'p1\np2\np3\np4\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ck-payments
  start=$(cat ~/lab/ckpt-pay/offset 2>/dev/null || echo 0)
  end=$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ck-payments --partitions 0 | cut -d: -f3)
  echo "$start $end" > ~/lab/ckpt-pay/batch
  kcat -b localhost:9092 -C -t ck-payments -p 0 -o "$start" -e -q -f '%o %s\n' | awk -v end="$end" '$1 < end {sub(/^[0-9]+ /, ""); print}' >> ~/lab/ckpt-pay/out.txt
  echo "$end" > ~/lab/ckpt-pay/offset
  printf 'p5\np6\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ck-payments
  start=$(cat ~/lab/ckpt-pay/offset 2>/dev/null || echo 0)
  end=$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic ck-payments --partitions 0 | cut -d: -f3)
  echo "$start $end" > ~/lab/ckpt-pay/batch
  kcat -b localhost:9092 -C -t ck-payments -p 0 -o "$start" -e -q -f '%o %s\n' | awk -v end="$end" '$1 < end {sub(/^[0-9]+ /, ""); print}' >> ~/lab/ckpt-pay/out.txt
  echo "$end" > ~/lab/ckpt-pay/offset
```
