---
id: interactive-queries
title: Interactive queries
summary: "A Streams application's state stores are a database you can read: query a word count's store from inside the program, on a timer and over a small HTTP endpoint, then start a second instance, let the two split the partitions, and route each lookup to the instance that owns the key with application.server and queryMetadataForKey. The lesson ends with how Flink, Spark, ksqlDB and the others handle state, windows and exactly-once."
minutes: 40
objectives:
  - Query a local key-value store with KafkaStreams.store, StoreQueryParameters and QueryableStoreTypes, with get and all
  - Serve the store over HTTP from the same program, and handle InvalidStateStoreException while tasks move
  - Set application.server and find the instance that owns a key with queryMetadataForKey, then forward the lookup to it
  - Know window-store queries, stale stores on standbys, and the IQv2 query API
  - Compare Kafka Streams' state, windows and exactly-once with Flink, Spark Structured Streaming, ksqlDB, Redpanda Data Transforms, Pulsar Functions, RabbitMQ and NATS, and the cloud services
sources:
  - title: "Interactive queries"
    url: https://kafka.apache.org/44/streams/developer-guide/interactive-queries/
  - title: "KafkaStreams Javadoc (4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/KafkaStreams.html
  - title: "Configuring a Streams application: application.server"
    url: https://kafka.apache.org/44/streams/developer-guide/config-streams/
  - title: "Flink: state backends"
    url: https://nightlies.apache.org/flink/flink-docs-stable/docs/ops/state/state_backends/
  - title: "Flink: windows"
    url: https://nightlies.apache.org/flink/flink-docs-stable/docs/dev/datastream/operators/windows/
  - title: "Flink: Kafka connector (exactly-once sink)"
    url: https://nightlies.apache.org/flink/flink-docs-stable/docs/connectors/datastream/kafka/
  - title: "Spark Structured Streaming programming guide"
    url: https://spark.apache.org/docs/latest/streaming/apis-on-dataframes-and-datasets.html
  - title: "ksqlDB for Confluent Platform (vendor source)"
    url: https://docs.confluent.io/platform/current/ksqldb/overview.html
  - title: "ksqlDB repository and licence"
    url: https://github.com/confluentinc/ksql
  - title: "Redpanda: how data transforms work (vendor source)"
    url: https://docs.redpanda.com/current/develop/data-transforms/how-transforms-work/
  - title: "Pulsar Functions concepts"
    url: https://pulsar.apache.org/docs/next/functions-concepts/
  - title: "Amazon Managed Service for Apache Flink"
    url: https://docs.aws.amazon.com/managed-flink/latest/java/what-is.html
  - title: "Dataflow: exactly-once processing"
    url: https://docs.cloud.google.com/dataflow/docs/concepts/exactly-once
  - title: "Azure Stream Analytics windowing functions"
    url: https://learn.microsoft.com/en-us/azure/stream-analytics/stream-analytics-window-functions
resources:
  - title: "KIP-796: Interactive Query v2"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-796%3A+Interactive+Query+v2
    kind: spec
    note: The query API that sends typed queries to stores and returns per-partition results.
  - title: "RabbitMQ streams"
    url: https://www.rabbitmq.com/docs/streams
    kind: docs
    note: RabbitMQ's log-style queues; processing them is up to the consumers.
  - title: "NATS JetStream"
    url: https://docs.nats.io/nats-concepts/jetstream
    kind: docs
    note: Streams, consumers and the key-value store, with no processing framework of its own.
---

## The store is a database

Every lesson of this module built a table: totals, window counts, joined lines. To read one, the lessons read its output topic from the beginning and kept the last value per key with `awk`. An application that wants the current count of `kafka` cannot do that per request.

It does not have to: "Kafka Streams allows direct read-only queries of the state stores by methods, threads, processes or applications external to the stream processing application that created the state stores" ([core concepts](https://kafka.apache.org/44/streams/core-concepts/)). These are **interactive queries**. Three limits come with them ([interactive queries](https://kafka.apache.org/44/streams/developer-guide/interactive-queries/)):

- **Read-only.** "Querying state stores is always read-only to guarantee that the underlying state stores will never be mutated out-of-band." Writes go through the topology.
- **Local.** An instance can read only the stores of its own tasks: with six partitions over three instances, each holds a third of the keys.
- **No network layer.** To answer a request from outside, or for a key on another instance, "you must add a Remote Procedure Call (RPC) layer to your application": an HTTP server, gRPC, anything. Streams tells you *where* a key is; you do the talking.

This lesson builds all three on a word count: a store, an HTTP endpoint in the same program, and a second instance it forwards to.

## The lab

```console runnable
$ mkdir -p ~/lab/streams

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic lines --partitions 2
Created topic lines.

$ printf 'all streams lead to kafka\nhello kafka streams\njoin kafka summit\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic lines
```

Two partitions, so that two instances can split the work later. The lines are [[kafka-streams-basics]]'s: `kafka` three times, `streams` twice.

## The program

```sh runnable
cat > ~/lab/streams/WordQuery.java <<'EOF'
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.common.utils.Bytes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.KeyQueryMetadata;
import org.apache.kafka.streams.KeyValue;
import org.apache.kafka.streams.StoreQueryParameters;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.kstream.Materialized;
import org.apache.kafka.streams.state.HostInfo;
import org.apache.kafka.streams.state.KeyValueIterator;
import org.apache.kafka.streams.state.KeyValueStore;
import org.apache.kafka.streams.state.QueryableStoreTypes;
import org.apache.kafka.streams.state.ReadOnlyKeyValueStore;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Locale;
import java.util.Properties;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

public class WordQuery {
    static KafkaStreams streams;
    static int port;
    static final HttpClient HTTP = HttpClient.newHttpClient();

    static ReadOnlyKeyValueStore<String, Long> store() {
        return streams.store(StoreQueryParameters.fromNameAndType("word-counts", QueryableStoreTypes.keyValueStore()));
    }

    static String local(String word) {
        Long count = store().get(word);
        return count == null ? "none" : count.toString();
    }

    static String all() {
        StringBuilder out = new StringBuilder();
        try (KeyValueIterator<String, Long> it = store().all()) {
            while (it.hasNext()) {
                KeyValue<String, Long> kv = it.next();
                out.append(kv.key).append(' ').append(kv.value).append('\n');
            }
        }
        return out.toString().trim();
    }

    static String where(String word) {
        KeyQueryMetadata meta = streams.queryMetadataForKey("word-counts", word, Serdes.String().serializer());
        return "partition " + meta.partition() + " on " + meta.activeHost().host() + ":" + meta.activeHost().port();
    }

    static String count(String word) throws Exception {
        HostInfo owner = streams.queryMetadataForKey("word-counts", word, Serdes.String().serializer()).activeHost();
        if (owner.port() == port) {
            return local(word);
        }
        HttpRequest request = HttpRequest.newBuilder(URI.create("http://" + owner.host() + ":" + owner.port() + "/local/" + word)).build();
        return HTTP.send(request, HttpResponse.BodyHandlers.ofString()).body().trim() + " (from " + owner.port() + ")";
    }

    static void serve(HttpExchange exchange) throws IOException {
        String[] path = exchange.getRequestURI().getPath().split("/");
        int status = 200;
        String body;
        try {
            body = switch (path[1]) {
                case "local" -> local(path[2]);
                case "count" -> count(path[2]);
                case "where" -> where(path[2]);
                case "all" -> all();
                default -> throw new IllegalArgumentException("no such path");
            };
        } catch (Exception e) {
            status = 503;
            body = "unavailable: " + e.getMessage();
        }
        byte[] bytes = (body + "\n").getBytes(StandardCharsets.UTF_8);
        exchange.sendResponseHeaders(status, bytes.length);
        try (OutputStream out = exchange.getResponseBody()) {
            out.write(bytes);
        }
    }

    public static void main(String[] args) throws IOException {
        port = Integer.parseInt(args[0]);
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-iq");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state-" + port);
        props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
        props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);
        props.put(StreamsConfig.APPLICATION_SERVER_CONFIG, "localhost:" + port);

        StreamsBuilder builder = new StreamsBuilder();
        builder.<String, String>stream("lines")
            .flatMapValues(line -> Arrays.asList(line.toLowerCase(Locale.ROOT).split("\\W+")))
            .groupBy((key, word) -> word)
            .count(Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as("word-counts"));

        streams = new KafkaStreams(builder.build(), props);

        HttpServer server = HttpServer.create(new InetSocketAddress("localhost", port), 0);
        server.createContext("/", WordQuery::serve);
        server.start();

        Executors.newSingleThreadScheduledExecutor().scheduleAtFixedRate(() -> {
            try {
                if (streams.state() == KafkaStreams.State.RUNNING) {
                    System.out.println("local words: " + all().replace('\n', ','));
                }
            } catch (Exception e) {
                System.out.println("not queryable yet: " + e.getMessage());
            }
        }, 5, 5, TimeUnit.SECONDS);

        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            server.stop(0);
            streams.close();
        }));
        streams.start();
        System.out.println("serving on port " + port);
    }
}
EOF
```

The topology is WordCount without the output topic: `count(...)` builds the table in the store `word-counts`, and nothing is written anywhere else. The store is the product.

The query side, method by method:

- **`store()`**: **`streams.store(StoreQueryParameters.fromNameAndType("word-counts", QueryableStoreTypes.keyValueStore()))`** returns a **`ReadOnlyKeyValueStore<String, Long>`** over this instance's copies of the store, one per local task. `QueryableStoreTypes` says what kind of store to expect: `keyValueStore()`, `timestampedKeyValueStore()` (values with their timestamps), `windowStore()`, `sessionStore()`. The handle can be kept; the program asks for it per request for simplicity.
- **`local(word)`**: **`get(word)`** is a point lookup, `null` when this instance has no such key.
- **`all()`**: **`all()`** iterates every key of the local copies; **`range(from, to)`** would iterate a key range, and `approximateNumEntries()` counts roughly. The iterator holds RocksDB resources, so it is closed, here by `try (...)`.
- **`where(word)`**: **`queryMetadataForKey(store, key, keySerializer)`** returns a **`KeyQueryMetadata`**: the partition the key belongs to (computed from the serialized key, the way the producer partitioned it), the **`activeHost()`** that owns that partition, and **`standbyHosts()`**. The hosts are the instances' `application.server` values.
- **`count(word)`**: the routing. If this instance owns the key, look it up; otherwise ask the owner's `/local/` endpoint with the JDK's `HttpClient`, and say who answered.
- **`serve`**: a `com.sun.net.httpserver.HttpServer` handler, the JDK's built-in HTTP server: split the path, run the query, answer 200, or 503 with the exception's message if the query failed.

And the configuration:

- **`APPLICATION_SERVER_CONFIG, "localhost:" + port`**: `application.server`, "A host:port pair pointing to an embedded user defined endpoint" ([config](https://kafka.apache.org/44/streams/developer-guide/config-streams/)). Each instance sends it to the group with its subscription, and so every instance learns where every other one listens. Without it the metadata calls find no instance. Since 4.4 a malformed value fails at once, with a `ConfigException` when the configuration is created (KIP-1245, [upgrade guide](https://kafka.apache.org/44/streams/upgrade-guide/)).
- **`STATE_DIR_CONFIG, .../state-" + port`**: two instances on one machine need two state directories; Streams locks a directory to one process.
- **The timer**: every 5 seconds, a scheduled thread prints the local words to the log while the instance is `RUNNING`. That is the in-process query: a program that reads its own state, for a report, a cache or a check.

## One instance

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/WordQuery.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" WordQuery 7070 > ~/lab/streams/iq-7070.log 2>&1 &

$ i=0; until [ "$(curl -sf localhost:7070/all | wc -l)" -eq 8 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; curl -s localhost:7070/local/kafka
3

$ curl -s localhost:7070/local/streams
2

$ curl -s localhost:7070/local/flink
none

$ curl -s localhost:7070/where/kafka
partition 0 on localhost:7070

$ curl -s localhost:7070/all
all 1
join 1
kafka 3
streams 2
to 1
hello 1
lead 1
summit 1
```

- **The wait** asks for `/all` once a second until it lists eight lines, one per distinct word of the three input lines, and gives up after 60 tries. Before the instance is `RUNNING` and has restored its tasks, `store()` throws an **`InvalidStateStoreException`**, the handler turns it into a 503, and `curl -f` prints nothing for a 503, so `wc -l` counts 0. The wait counts words instead of stopping at the first answer because a store that answers is not necessarily caught up with its input; the timer's first line below shows it.
- **`3`, `2`, `none`**: lookups in the local RocksDB store, no topic read.
- **`partition 0 on localhost:7070`**: `kafka` hashes to partition 0 of the repartition topic, and the one instance owns everything.
- **`/all`** lists the keys of the local stores, partition by partition, each partition in key order: partition 0's five words, `all` to `to`, then partition 1's `hello`, `lead` and `summit`.

The timer writes to the log. This read waits, at most 60 tries, for its first line:

```console runnable
$ i=0; until grep -q '^local words' ~/lab/streams/iq-7070.log || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; grep -v -e '^WARNING' -e '^$' ~/lab/streams/iq-7070.log | head -3
serving on port 7070
local words: all 1,join 1,kafka 3,streams 2,to 1
```

- **`grep -v -e '^WARNING' -e '^$'`** drops the JDK's lines from the top of the log, four `WARNING` lines and a blank one: Java 25 warns when a library loads native code, here RocksDB as the store opened. They are harmless. `head -3` keeps the first three lines that are left, and there were only two.
- **`serving on port 7070`** is the program's own line, printed once `start()` has returned.
- **The first timer line lists only partition 0's five words.** The timer prints every 5 seconds while the instance is `RUNNING`, and this line came at the first tick after the instance got there, before partition 1's counts were in. It must have been written before the wait above saw all eight words: the store only gains words, so a line written after that would list all eight. An instance that is `RUNNING`, with a store that answers, is not necessarily caught up with its input. Read the log a little later and there is a line every 5 seconds, `local words: ` followed by all eight words and counts, separated by commas.

## Two instances

Start a second copy of the same program, same `application.id`, port 7071:

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" WordQuery 7071 > ~/lab/streams/iq-7071.log 2>&1 &

$ i=0; until [ -n "$(curl -sf localhost:7071/all)" ] || [ $i -ge 90 ]; do i=$((i+1)); sleep 1; done; curl -s localhost:7071/all
all 1
join 1
kafka 3
streams 2
to 1

$ curl -s localhost:7070/all
hello 1
lead 1
summit 1
```

The loop asks the new instance for `/all` once a second and gives up after 90 tries; it stops at the first answer that is not empty, which comes once the rebalance has given the new instance a task.

The two instances are one consumer group. The rebalance gave each one partition of the repartition topic, and with it that partition's task and store: the second instance restored its store from the changelog `lab-iq-word-counts-changelog`. Here 7071 took partition 0, with `kafka`, and 7070 kept partition 1, so each `/all` shows one partition's words; which instance gets which is up to the assignor.

```console runnable
$ curl -s localhost:7070/where/kafka
partition 0 on localhost:7071

$ curl -s localhost:7071/where/kafka
partition 0 on localhost:7071

$ curl -s localhost:7070/local/kafka
none

$ curl -s localhost:7070/count/kafka
3 (from 7071)

$ curl -s localhost:7071/count/kafka
3
```

- **Both instances give the same answer to `where`**: the metadata is the group's, shared by every member.
- **`/local/kafka` on the instance that does not own it says `none`**: a local store only knows its own keys. That is the trap of interactive queries without routing.
- **`/count/kafka` on the non-owner forwards** to the owner's `/local/kafka`. Asked on the owner, it answers itself.

That is the whole pattern the docs describe: "We first find the one app instance that manages the count for 'alice' in its local state stores. Then, we query only that single app instance" ([interactive queries](https://kafka.apache.org/44/streams/developer-guide/interactive-queries/)). The other discovery calls, all on `KafkaStreams` in 4.4 ([KafkaStreams](https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/KafkaStreams.html)):

| Method | Returns |
| --- | --- |
| `queryMetadataForKey(store, key, serializer)` | the partition, active host and standby hosts for one key |
| `streamsMetadataForStore(store)` | every instance that hosts the store, each with its `HostInfo`, stores and partitions |
| `metadataForAllStreamsClients()` | every instance of the application |
| `metadataForLocalThreads()` | this instance's threads with their active and standby tasks |

Older names in some docs pages and examples, `allMetadata()`, `allMetadataForStore()` and `metadataForKey()`, are not in the 4.4 API.

Stop both:

```console runnable
$ pkill -f 'streams/out WordQuery'

$ i=0; while pgrep -f 'streams/out WordQuery' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done; pgrep -fc 'streams/out WordQuery'
0
```

## More kinds of query

**Window stores.** A windowed count queried with `QueryableStoreTypes.windowStore()` returns a `ReadOnlyWindowStore`, whose `fetch(key, timeFrom, timeTo)` iterates one key's windows between two instants:

```java
ReadOnlyWindowStore<String, Long> windows = streams.store(
    StoreQueryParameters.fromNameAndType("clicks-per-minute", QueryableStoreTypes.windowStore()));
try (WindowStoreIterator<Long> it = windows.fetch("alice", Instant.ofEpochMilli(0), Instant.now())) {
    while (it.hasNext()) {
        KeyValue<Long, Long> next = it.next();   // key: the window's start, in ms; value: the count
        System.out.println(next.key + " " + next.value);
    }
}
```

**Standbys and one partition.** `StoreQueryParameters` takes **`.enableStaleStores()`**, which also queries standby copies and restoring tasks, for an answer that may be a little behind but available during a failover, and **`.withPartition(n)`**, which queries one partition only. With standby replicas, `KeyQueryMetadata.standbyHosts()` names the instances to fall back to.

**IQv2.** `KafkaStreams.query(StateQueryRequest)` (KIP-796, `@Evolving`) sends a typed query to a store and returns a result per partition, with the position of the store, so a caller can ask for results at least as fresh as a write it made:

```java
StateQueryResult<Long> result = streams.query(
    StateQueryRequest.inStore("word-counts")
        .withQuery(KeyQuery.<String, Long>withKey("kafka"))
        .withPartitions(Set.of(0)));
Long count = result.getOnlyPartitionResult().getResult();
```

`KeyQuery`, `RangeQuery`, `WindowKeyQuery`, `WindowRangeQuery`, and their timestamped variants are built in; 4.4 adds query types that also return each record's headers, for stores built to keep them (KIP-1356). With transactional state stores, `default.interactive.query.isolation.level=READ_COMMITTED` makes queries see only committed writes.

```mistakes
- **Querying before the instance is RUNNING.** `store()` throws `InvalidStateStoreException` while tasks restore or move; retry, or answer 503.
- **Treating a local miss as "no such key".** The key may belong to another instance; ask `queryMetadataForKey` first.
- **Forgetting `application.server`.** The metadata then knows no hosts, and nothing can route.
- **Leaving iterators open.** `all()`, `range()` and `fetch()` hold store resources until closed.
- **Expecting Streams to serve HTTP.** It finds the owner; the endpoint, its security and its timeouts are yours.
- **Writing through a query.** Stores are read-only to queries; send a record to the input instead.
```

## How others do it

State, windows and exactly-once are what separate a stream processor from a consumer loop, and every system draws the lines differently. [[stream-processing-landscape]] runs the comparison in depth; here are the facts for this module's three topics. Vendor documentation is marked as such.

| System | Where it runs | State | Windows and late data | Exactly-once |
| --- | --- | --- | --- | --- |
| Kafka Streams | a library in your program | local RocksDB or in-memory stores, changelog topics | tumbling, hopping, sliding, session; grace; suppress | `exactly_once_v2`, Kafka to Kafka |
| Apache Flink 2.3 | its own cluster | `HashMapStateBackend` (heap, default), `EmbeddedRocksDBStateBackend`, ForSt (experimental, remote files) | tumbling, sliding, session, global; allowed lateness 0 by default; late data to a side output | checkpoints; the Kafka sink commits a transaction per checkpoint |
| Spark Structured Streaming 4.3 | a Spark cluster, in micro-batches | HDFS-backed state store (default), RocksDB provider | tumbling, sliding, session; `withWatermark` | file sink exactly-once; Kafka sink at-least-once |
| ksqlDB | ksqlDB servers, SQL | tables in Kafka Streams stores | Kafka Streams' windows in SQL | Kafka Streams' |
| Redpanda Data Transforms | inside the broker, WebAssembly | none: "Only single record transforms are supported" | none | at-least-once |
| Pulsar Functions | Pulsar's function workers | a state API stored in BookKeeper | window functions, Java only | at-most-once, at-least-once (default), effectively-once |
| RabbitMQ, NATS JetStream | no processing framework | your consumers' own | your code | your code |
| Managed Service for Apache Flink (AWS) | managed Flink | Flink's, with managed checkpoints and snapshots | Flink's | Flink's |
| Google Dataflow | managed Apache Beam | managed | Beam windows, watermarks and late-data thresholds | exactly-once by default, at-least-once mode optional |
| Azure Stream Analytics | managed SQL jobs | managed | tumbling, hopping, sliding, session, snapshot; output at window end | not covered here |

What the rows say:

- **Flink** is the system Kafka Streams is most often weighed against. It runs as a cluster, a JobManager and TaskManagers, so you deploy jobs to it instead of running a program. Its state lives in a **state backend**: `HashMapStateBackend` "holds data internally as objects on the Java heap", `EmbeddedRocksDBStateBackend` keeps serialized state in RocksDB in the TaskManagers' local directories, and all backends write their checkpoints to `execution.checkpointing.dir`, with incremental RocksDB checkpoints on request ([state backends](https://nightlies.apache.org/flink/flink-docs-stable/docs/ops/state/state_backends/)). Where Kafka Streams backs state up continuously to changelog topics, Flink snapshots it periodically to a file system and rolls back to the last snapshot on failure. Its windows are "tumbling windows, sliding windows, session windows and global windows", with triggers you can replace; "By default, the allowed lateness is set to `0`", and late data can go to a side output instead of being dropped silently ([windows](https://nightlies.apache.org/flink/flink-docs-stable/docs/dev/datastream/operators/windows/)). Exactly-once into Kafka: the sink writes "all messages in a Kafka transaction that will be committed to Kafka on a checkpoint", which "delays record visibility effectively until a checkpoint is written", needs a unique `setTransactionalIdPrefix(...)` per application, and downstream readers at `read_committed` ([Kafka connector](https://nightlies.apache.org/flink/flink-docs-stable/docs/connectors/datastream/kafka/)): the same transaction mechanism as Streams, with the checkpoint interval in place of `commit.interval.ms`.
- **Spark Structured Streaming** runs queries as a series of micro-batches on a Spark cluster. "Spark supports three types of time windows: tumbling (fixed), sliding and session", and a watermark from `withWatermark` bounds lateness: "late data within the threshold will be aggregated, but data later than the threshold will start getting dropped". State lives in a state store provider, HDFS-backed by default ("stored in memory map in the first stage, and then backed by files in an HDFS-compatible file system") or the RocksDB provider since 3.2. Its sink table promises the file sink "exactly-once" and the Kafka sink "at-least-once" ([Structured Streaming guide](https://spark.apache.org/docs/latest/streaming/apis-on-dataframes-and-datasets.html)), so a Spark pipeline into Kafka needs idempotent readers.
- **ksqlDB** puts SQL over the same model: it compiles queries into Kafka Streams applications on its own servers, and its materialized tables can be read with pull queries, interactive queries as SQL. It is under the Confluent Community License, not an open-source licence ([repository](https://github.com/confluentinc/ksql)), and Confluent now writes: "For new stream processing workloads, Confluent Platform for Apache Flink® is the recommended stream processing engine", while "ksqlDB remains fully supported for existing applications" ([Confluent docs](https://docs.confluent.io/platform/current/ksqldb/overview.html), vendor source).
- **Redpanda Data Transforms** run WebAssembly functions inside the broker, so there is nothing else to deploy, but "Only single record transforms are supported", with "Up to eight output topics", and "Transform functions have at-least-once delivery"; for "aggregations, joins, or complex transformations" Redpanda points to Redpanda Connect or Flink ([Redpanda docs](https://docs.redpanda.com/current/develop/data-transforms/how-transforms-work/), vendor source). Redpanda speaks the Kafka protocol, so Kafka Streams itself runs against it ([[redpanda-compared]]).
- **Pulsar Functions** are "a serverless computing framework that runs on top of Pulsar" ([overview](https://pulsar.apache.org/docs/next/functions-overview/)). A function can "persist intermediate results in the BookKeeper" through a state interface; window functions exist, "only available in Java"; and the guarantees are at-most-once, at-least-once (the default) and effectively-once, which "is achieved on top of at-least-once processing and guaranteed server-side deduplication" ([Pulsar Functions](https://pulsar.apache.org/docs/next/functions-concepts/)).
- **RabbitMQ and NATS JetStream** move and store messages; neither ships a stream processor. Windows, joins and state are the consumers' own code, with an external database or, in NATS, its key-value store for state ([JetStream](https://docs.nats.io/nats-concepts/jetstream), [RabbitMQ streams](https://www.rabbitmq.com/docs/streams)). Kafka Streams reads only Kafka, so their messages reach it only through a connector that copies them into Kafka.
- **Amazon Managed Service for Apache Flink** (formerly Amazon Kinesis Data Analytics for Apache Flink, [API reference](https://docs.aws.amazon.com/managed-flink/latest/apiv2/Welcome.html)) runs Flink for you: it "handles core capabilities like provisioning compute resources, AZ failover resilience, parallel computation, automatic scaling, and application backups (implemented as checkpoints and snapshots)" ([AWS](https://docs.aws.amazon.com/managed-flink/latest/java/what-is.html)). The model is Flink's.
- **Google Dataflow** runs Apache Beam pipelines. "Streaming pipelines use exactly-once processing by default": "records are processed at least once, and the results are committed exactly once", with an at-least-once mode to cut cost; and the docs are blunt that exactly-once "cannot guarantee that results are complete, because records might arrive late", which is what Beam's late-data thresholds are for ([Dataflow](https://docs.cloud.google.com/dataflow/docs/concepts/exactly-once)).
- **Azure Stream Analytics** writes jobs in SQL with five kinds of window, tumbling, hopping, sliding, session and snapshot, used in `GROUP BY`; "All the windowing operations output results at the end of the window", which is suppress by default ([Azure](https://learn.microsoft.com/en-us/azure/stream-analytics/stream-analytics-window-functions)).

When you would pick each, for stateful processing:

- **Kafka Streams** when input and output are Kafka topics and you want a library in your own service, deployed like any service, with state you can query in place.
- **Flink**, or a managed Flink, for large state, complex event-time logic, many sources and sinks, and a team that can run (or pay for) a processing cluster.
- **Spark Structured Streaming** when the batch side already runs on Spark and seconds of micro-batch latency are fine.
- **ksqlDB** for SQL over Kafka in an existing Confluent installation, knowing its licence and that Confluent's new work goes into Flink.
- **Redpanda Data Transforms** for per-record filtering, masking and routing next to the data, nothing stateful.
- **Pulsar Functions** for light processing inside a Pulsar deployment.
- **Dataflow or Azure Stream Analytics** when the pipeline lives in that cloud and a managed service beats running your own.
- **Your own consumers on RabbitMQ or NATS** when the processing is simple enough not to need windows, joins and recoverable state.

## Practice

```quiz
id: iq-local
question: An application runs on three instances. A request to instance 1 for the key `kafka` returns nothing from its local store. What does that tell you?
options:
  - The key does not exist
  - text: Nothing yet; the key may belong to a task on another instance, which queryMetadataForKey names
    correct: true
  - The store is still restoring
  - Instance 1 has no tasks
explain: Each instance holds only its own partitions' copies of a store.
```

```quiz
id: iq-app-server
question: What is `application.server` for?
options:
  - It makes Kafka Streams start an HTTP server
  - It sets the broker to connect to
  - text: It tells the other instances where this instance's own query endpoint listens, so metadata calls can name it
    correct: true
  - It names the state directory
explain: Streams only distributes the host:port; serving it is your code.
```

```quiz
id: iq-invalid
question: A query throws `InvalidStateStoreException` right after the application starts. Why?
options:
  - The store name is wrong
  - text: The instance is not RUNNING yet, or its tasks are being restored or moved, so the store is not queryable
    correct: true
  - Interactive queries need exactly-once
  - The changelog topic is missing
explain: Retry after the rebalance, or allow stale stores with `enableStaleStores()`.
```

```quiz
id: iq-metadata
question: Which call returns the partition, the active host and the standby hosts of one key?
options:
  - "`streams.store(...)`"
  - "`metadataForAllStreamsClients()`"
  - text: "`queryMetadataForKey(store, key, serializer)`"
    correct: true
  - "`metadataForKey(store, key, serializer)`"
explain: "`metadataForKey` and `allMetadata` are older names that are not in the 4.4 API."
```

```quiz
id: iq-flink-vs
question: How does Flink's fault tolerance for state differ from Kafka Streams'?
options:
  - Flink keeps no state
  - text: Flink snapshots state to a file system in periodic checkpoints and rolls back to the last one; Kafka Streams backs each store up continuously to a changelog topic
    correct: true
  - Both write changelog topics
  - Flink replicates state to standby TaskManagers only
explain: Flink's exactly-once Kafka sink commits its transaction on each checkpoint.
```

```quiz
id: iq-transforms
question: Why would Redpanda Data Transforms not replace a windowed count?
options:
  - They are only available in Redpanda Cloud
  - text: They are single-record transforms with no state, and at-least-once
    correct: true
  - They cannot write to other topics
  - They require Flink
explain: Redpanda's docs point to Redpanda Connect or Flink for aggregations and joins.
```

```task
id: iq-tally
title: Serve a tally
goal: |
  The topic `votes` holds votes, one colour per record, no keys. Write `~/lab/streams/Tally.java` with `application.id` `lab-tally`, state under `~/lab/streams/state`, that counts the votes per colour into a store named `tally`, and serves it over HTTP on `localhost:7080`: `GET /tally/<colour>` answers with the count, or `none` for a colour with no votes. Leave it running.

  The setup creates `votes` with three `red`, two `blue` and one `green`.
folder: /home/learner/lab/streams
setup: |
  @include shared/streams.sh
  stop_app Tally
  drop_app lab-tally
  fresh_topic votes 1
  printf 'red\nblue\nred\ngreen\nblue\nred\n' | $kbin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic votes >/dev/null 2>&1
  mkdir -p /home/learner/lab/streams
hints:
  - "`groupBy((key, colour) -> colour).count(Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as(\"tally\"))`, and no output topic."
  - "Take `store()`, `local()` and `serve()` from `WordQuery.java`, with one path, `/tally/`."
  - "Wait until `curl -sf localhost:7080/tally/red` succeeds, in a bounded loop."
checks:
  - name: GET /tally/red answers 3
    run: curl -s --max-time 5 localhost:7080/tally/red
    expect: "3"
    within: 90
  - name: GET /tally/blue answers 2 and /tally/green 1
    run: echo "$(curl -s --max-time 5 localhost:7080/tally/blue) $(curl -s --max-time 5 localhost:7080/tally/green)"
    expect: "2 1"
    within: 30
  - name: GET /tally/purple answers none
    run: curl -s --max-time 5 localhost:7080/tally/purple
    expect: none
solution: |
  cat > ~/lab/streams/Tally.java <<'EOF'
  import com.sun.net.httpserver.HttpExchange;
  import com.sun.net.httpserver.HttpServer;
  import org.apache.kafka.common.serialization.Serdes;
  import org.apache.kafka.common.utils.Bytes;
  import org.apache.kafka.streams.KafkaStreams;
  import org.apache.kafka.streams.StoreQueryParameters;
  import org.apache.kafka.streams.StreamsBuilder;
  import org.apache.kafka.streams.StreamsConfig;
  import org.apache.kafka.streams.kstream.Materialized;
  import org.apache.kafka.streams.state.KeyValueStore;
  import org.apache.kafka.streams.state.QueryableStoreTypes;
  import org.apache.kafka.streams.state.ReadOnlyKeyValueStore;

  import java.io.IOException;
  import java.io.OutputStream;
  import java.net.InetSocketAddress;
  import java.nio.charset.StandardCharsets;
  import java.util.Properties;

  public class Tally {
      static KafkaStreams streams;

      static String local(String colour) {
          ReadOnlyKeyValueStore<String, Long> store = streams.store(
              StoreQueryParameters.fromNameAndType("tally", QueryableStoreTypes.keyValueStore()));
          Long count = store.get(colour);
          return count == null ? "none" : count.toString();
      }

      static void serve(HttpExchange exchange) throws IOException {
          String[] path = exchange.getRequestURI().getPath().split("/");
          int status = 200;
          String body;
          try {
              if (path.length != 3 || !path[1].equals("tally")) {
                  throw new IllegalArgumentException("no such path");
              }
              body = local(path[2]);
          } catch (Exception e) {
              status = 503;
              body = "unavailable: " + e.getMessage();
          }
          byte[] bytes = (body + "\n").getBytes(StandardCharsets.UTF_8);
          exchange.sendResponseHeaders(status, bytes.length);
          try (OutputStream out = exchange.getResponseBody()) {
              out.write(bytes);
          }
      }

      public static void main(String[] args) throws IOException {
          Properties props = new Properties();
          props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-tally");
          props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
          props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
          props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);

          StreamsBuilder builder = new StreamsBuilder();
          builder.<String, String>stream("votes")
              .groupBy((key, colour) -> colour)
              .count(Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as("tally"));

          streams = new KafkaStreams(builder.build(), props);
          HttpServer server = HttpServer.create(new InetSocketAddress("localhost", 7080), 0);
          server.createContext("/", Tally::serve);
          server.start();
          Runtime.getRuntime().addShutdownHook(new Thread(() -> {
              server.stop(0);
              streams.close();
          }));
          streams.start();
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/Tally.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Tally > ~/lab/streams/tally.log 2>&1 &
  i=0; until curl -sf --max-time 5 localhost:7080/tally/red >/dev/null || [ $i -ge 90 ]; do i=$((i+1)); sleep 1; done
  curl -s localhost:7080/tally/red
```
