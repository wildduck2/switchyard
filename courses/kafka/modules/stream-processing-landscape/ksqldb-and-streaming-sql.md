---
id: ksqldb-and-streaming-sql
title: ksqlDB and SQL on streams
summary: "ksqlDB puts SQL in front of Kafka Streams: you declare streams and tables over topics, and every persistent query becomes a Kafka Streams application running inside a ksqlDB server. Learn its streams and tables, its persistent, push and pull queries, its licence and what its own sources say about its future, then place Flink SQL and the streaming databases RisingWave and Materialize. Finally, write the table a CREATE TABLE AS SELECT keeps, as a Kafka Streams program, and read it the way a pull query would."
minutes: 35
objectives:
  - Explain what ksqlDB is, how its statements become Kafka Streams applications, and its interactive and headless modes
  - Declare a stream and a table over a topic, and tell persistent, push and pull queries apart, with their limits
  - State ksqlDB's licence and what its repository and Confluent's documentation say about its status, as vendor sources
  - Place Flink SQL, RisingWave and Materialize as other ways to run SQL on Kafka data
  - Build the table a CREATE TABLE AS SELECT maintains as a Kafka Streams aggregation into a compacted topic, find its changelog, and read the latest value per key
sources:
  - title: "ksqlDB documentation"
    url: https://docs.ksqldb.io/en/latest/
  - title: "ksqlDB: how it works"
    url: https://docs.ksqldb.io/en/latest/operate-and-deploy/how-it-works/
  - title: "ksqlDB concepts: streams"
    url: https://docs.ksqldb.io/en/latest/concepts/streams/
  - title: "ksqlDB concepts: tables"
    url: https://docs.ksqldb.io/en/latest/concepts/tables/
  - title: "ksqlDB concepts: queries"
    url: https://docs.ksqldb.io/en/latest/concepts/queries/
  - title: "ksqlDB concepts: materialized views"
    url: https://docs.ksqldb.io/en/latest/concepts/materialized-views/
  - title: "ksqlDB reference: SELECT (pull query)"
    url: https://docs.ksqldb.io/en/latest/developer-guide/ksqldb-reference/select-pull-query/
  - title: "ksqlDB reference: SELECT (push query)"
    url: https://docs.ksqldb.io/en/latest/developer-guide/ksqldb-reference/select-push-query/
  - title: "confluentinc/ksql on GitHub"
    url: https://github.com/confluentinc/ksql
  - title: "Confluent Community License FAQ"
    url: https://www.confluent.io/confluent-community-license-faq/
  - title: "ksqlDB in Confluent Cloud (overview)"
    url: https://docs.confluent.io/cloud/current/ksqldb/overview.html
resources:
  - title: "Confluent's announcement of the Immerok acquisition (2023)"
    url: https://www.confluent.io/blog/cloud-kafka-meets-cloud-flink-with-confluent-and-immerok/
    kind: article
    note: "Vendor source: where Confluent's CEO wrote that Flink is the future of stream processing."
  - title: "RisingWave: Kafka source"
    url: https://docs.risingwave.com/ingestion/sources/kafka
    kind: docs
    note: "Vendor docs: CREATE SOURCE and CREATE TABLE over a Kafka topic."
  - title: "Materialize: CREATE SOURCE from Kafka"
    url: https://materialize.com/docs/sql/create-source/kafka/
    kind: docs
    note: "Vendor docs: connections, sources and the NONE, UPSERT and DEBEZIUM envelopes."
  - title: "Streams DSL: aggregating"
    url: https://kafka.apache.org/44/streams/developer-guide/dsl-api/
    kind: docs
    note: The reduce and aggregate operations the lab program uses, with Materialized.
---

## SQL in front of Kafka Streams

ksqlDB describes itself as "a database purpose-built for stream processing applications on top of Apache Kafka" ([docs](https://docs.ksqldb.io/en/latest/)). It is a server you run beside Kafka, and its engine is Kafka Streams: "ksqlDB is built on Kafka Streams", and each statement is parsed, planned and turned into a Kafka Streams topology that runs inside the server ([how it works](https://docs.ksqldb.io/en/latest/operate-and-deploy/how-it-works/)).

- **Servers** run the engine; several servers with the same **`ksql.service.id`** form one service that shares the work, the way copies of a Streams program share a group. The id also names the service's internal topics.
- **Interactive mode**: the servers take statements over a REST API, from the CLI or an application, "to add and remove persistent queries without restarting the servers". Every statement is written to a **command topic**, so all servers build the same queries and rebuild them after a restart.
- **Headless mode**: the servers run a fixed SQL file, and "the REST interface isn't available". It suits production, where nobody should add queries by hand.

So a ksqlDB query has Kafka Streams underneath: consumer groups, repartition topics, RocksDB state stores with changelog topics, the same exactly-once setting. What [[kafka-streams-basics]] taught about those applies unchanged.

## Streams and tables in SQL

ksqlDB keeps the stream-table duality from [[compaction-and-tables]] as two kinds of object ([streams](https://docs.ksqldb.io/en/latest/concepts/streams/), [tables](https://docs.ksqldb.io/en/latest/concepts/tables/)):

- **A stream** "is a partitioned, immutable, append-only collection that represents a series of historical facts": Kafka Streams' `KStream`.
- **A table** "is a mutable, partitioned collection that models change over time", and "in contrast with a stream, which represents a historical sequence of events, a table represents what is true as of 'now'": a `KTable`.

```sql
CREATE STREAM orders (customer VARCHAR KEY, amount BIGINT)
  WITH (KAFKA_TOPIC = 'orders', VALUE_FORMAT = 'JSON');

CREATE TABLE customer_totals AS
  SELECT customer, SUM(amount) AS total
  FROM orders
  GROUP BY customer
  EMIT CHANGES;
```

- **`CREATE STREAM ... WITH (KAFKA_TOPIC = 'orders', ...)`** declares an existing topic as a stream. Nothing runs yet; it is a schema over a topic. `VARCHAR KEY` says the column comes from the record key; `VALUE_FORMAT` names how values are encoded (`JSON`, `AVRO`, `PROTOBUF` with a schema registry, `DELIMITED`, `KAFKA`).
- **`CREATE TABLE ... AS SELECT ...`** (CTAS) starts a **persistent query**. It creates an output topic named after the table, and from then on keeps it up to date: every order updates its customer's total. It is a Kafka Streams aggregation with a state store, exactly the program this lesson's lab writes.
- **`EMIT CHANGES`** says the result is a stream of changes, not a one-off answer.

A windowed version adds `WINDOW TUMBLING (SIZE 1 MINUTE, GRACE PERIOD 20 SECONDS)`: the same tumbling windows and grace as Kafka Streams' `TimeWindows.ofSizeAndGrace`, where records arriving after the grace period "are dropped and not included in the aggregate result". **`EMIT FINAL`** in place of `EMIT CHANGES` emits "only the final result of a windowed aggregation", Kafka Streams' `suppress(untilWindowCloses(...))` ([push query](https://docs.ksqldb.io/en/latest/developer-guide/ksqldb-reference/select-push-query/)).

## Three kinds of query

([queries](https://docs.ksqldb.io/en/latest/concepts/queries/))

| Kind | What the docs say | Example | Kafka Streams equivalent |
| --- | --- | --- | --- |
| **Persistent** | "server-side queries that run indefinitely processing rows of events" | `CREATE TABLE ... AS SELECT`, `CREATE STREAM ... AS SELECT` | a running application writing to a topic |
| **Push** | "a client ... subscribes to a result as it changes in real-time"; the result is not written to a topic | `SELECT * FROM orders EMIT CHANGES;` | a consumer reading an output topic from the end |
| **Pull** | "retrieves a result as of 'now'" and terminates; "fetch the current state of a materialized view" | `SELECT * FROM customer_totals WHERE customer = 'alice';` | an interactive query on a state store |

Pull queries have limits worth knowing ([pull query](https://docs.ksqldb.io/en/latest/developer-guide/ksqldb-reference/select-pull-query/)):

- On tables, they work on those built by a **CREATE TABLE AS SELECT**: "Currently, we do not support pull queries against tables created by using a CREATE TABLE statement", that is, a table declared straight over a topic has no store to look in. (They also run against any stream, reading its records as of now.)
- "By default, only key lookups are enabled": `WHERE customer = 'alice'`, an equality on the key. Range scans and table scans are settings you turn on, and they read every row.

A pull query is answered from the table's local RocksDB store: the current state is "stored locally and ephemerally on a specific server by using RocksDB", with its changes "stored durably in a Kafka topic", and after a failure "a new server rematerializes the table from the Kafka changelog" ([materialized views](https://docs.ksqldb.io/en/latest/concepts/materialized-views/)). That is a state store and its changelog.

## Licence and status

ksqlDB is not under the Apache licence. Its repository says "The project is licensed under the Confluent Community License" ([GitHub](https://github.com/confluentinc/ksql)). Confluent's FAQ calls that licence "source-available", says it "is not approved by the OSI", and allows modifying and redistributing the code; the one thing it forbids is the "Excluded Purpose": offering ksqlDB as a SaaS, PaaS or similar online service that competes with Confluent's own ([CCL FAQ](https://www.confluent.io/confluent-community-license-faq/)). Running it for your own applications, including in your own cloud, is allowed. Confluent's Schema Registry and REST Proxy are under the same licence.

On its status, cite only what the sources say. All of them are Confluent's own, so read them as vendor statements:

- The repository's README says: "We are no longer accepting contributions from the community" ([GitHub](https://github.com/confluentinc/ksql)).
- The standalone docs site at docs.ksqldb.io shows "Last update: 2024-10-28" ([docs](https://docs.ksqldb.io/en/latest/)).
- Confluent Cloud's docs say "Confluent Cloud for Apache Flink® is the recommended stream processing engine on Confluent Cloud" for new workloads, while ksqlDB "remains fully supported for existing applications" ([Confluent Cloud ksqlDB](https://docs.confluent.io/cloud/current/ksqldb/overview.html)).
- When Confluent agreed to buy the Flink company Immerok in January 2023, its CEO wrote "we believe that Flink is the future of stream processing", while promising to "continue to invest" in Kafka Streams and KSQL ([Confluent blog](https://www.confluent.io/blog/cloud-kafka-meets-cloud-flink-with-confluent-and-immerok/)).

None of these is a deprecation notice. Together they say that the vendor behind ksqlDB now steers new stream processing to Flink. For a new project that wants SQL over Kafka, that is a reason to look at Flink SQL first; for an existing ksqlDB deployment, it is a reason to know the migration path.

## Other SQL over Kafka

- **Flink SQL** (the Flink lesson): a Kafka topic becomes a table with `'connector' = 'kafka'`, or `upsert-kafka` for a keyed changelog; windows are table functions such as `TUMBLE`. In Confluent Cloud, "Any topic created in Kafka is visible directly as a table in Flink" (vendor docs, [Confluent](https://docs.confluent.io/cloud/current/flink/overview.html)). Apache 2.0.
- **RisingWave** (Apache 2.0, [GitHub](https://github.com/risingwavelabs/risingwave)): a streaming system that, in its vendor's words, unifies ingestion, stream processing, low-latency serving and Iceberg lakehouse management "in a single PostgreSQL-compatible system", reached over the Postgres wire protocol with `psql` or any Postgres driver ([RisingWave](https://docs.risingwave.com/get-started/intro)). `CREATE SOURCE` with `connector='kafka'` "creates a connection without storing data", `CREATE TABLE` stores the ingested data too ([Kafka source](https://docs.risingwave.com/ingestion/sources/kafka)), and materialized views over them are kept up to date incrementally.
- **Materialize** (source-available under the BSL; its self-managed Community Edition is capped at 24 GiB of memory and 48 GiB of disk): its vendor calls it "the live data layer for apps and AI agents", keeping SQL results current as data arrives ([Materialize docs](https://materialize.com/docs/)). A Kafka source picks an **envelope**: `NONE` appends every record as a row, `UPSERT` reads a keyed topic as a table with `null` as a delete, `DEBEZIUM` decodes CDC records ([Kafka source](https://materialize.com/docs/sql/create-source/kafka/)).

The streaming databases differ from ksqlDB in the serving side: you query their views with ordinary SQL over the Postgres protocol, joins and scans included, where ksqlDB's pull queries are mostly key lookups.

## The lab: a CREATE TABLE AS SELECT by hand

The lab writes what `CREATE TABLE customer_totals AS SELECT customer, SUM(amount) ... GROUP BY customer` runs: a Kafka Streams aggregation that keeps the total per customer in a named store and writes every change to a compacted topic.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 1
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic customer-totals --partitions 1 --config cleanup.policy=compact
Created topic customer-totals.

$ mkdir -p ~/lab/streams
```

- **`orders`** is the stream: one record per order, keyed by customer, the amount as the value.
- **`customer-totals`** is the table's topic, **compacted** like the one ksqlDB creates for a CTAS: only the latest total per customer has to stay.

```sh runnable
cat > ~/lab/streams/Totals.java <<'EOF'
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.common.utils.Bytes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.kstream.Consumed;
import org.apache.kafka.streams.kstream.Grouped;
import org.apache.kafka.streams.kstream.Materialized;
import org.apache.kafka.streams.kstream.Produced;
import org.apache.kafka.streams.state.KeyValueStore;

import java.util.Properties;

public class Totals {
    public static void main(String[] args) {
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-totals");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
        props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
        props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);

        StreamsBuilder builder = new StreamsBuilder();
        builder.stream("orders", Consumed.with(Serdes.String(), Serdes.String()))
            .mapValues(amount -> Long.parseLong(amount.trim()))
            .groupByKey(Grouped.with(Serdes.String(), Serdes.Long()))
            .reduce((a, b) -> a + b,
                Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as("customer-totals-store")
                    .withKeySerde(Serdes.String())
                    .withValueSerde(Serdes.Long()))
            .toStream()
            .mapValues(total -> Long.toString(total))
            .to("customer-totals", Produced.with(Serdes.String(), Serdes.String()));

        KafkaStreams streams = new KafkaStreams(builder.build(), props);
        Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
        streams.start();
    }
}
EOF
```

Line by line, what the SQL hides:

- **`application.id = lab-totals`**: ksqlDB builds this from its service id and a query id; it is the group, the prefix of the internal topics and the state directory.
- **`statestore.cache.max.bytes = 0`** turns off the record cache, so every order produces an update right away, as `EMIT CHANGES` suggests. With the cache on, updates to the same key within a commit interval are merged into one.
- **`Consumed.with(String, String)`**: the source with its serdes, `FROM orders`.
- **`mapValues(amount -> Long.parseLong(amount.trim()))`**: the value as a number; ksqlDB does this with the declared column type `amount BIGINT`.
- **`groupByKey(Grouped.with(String, Long))`**: `GROUP BY customer`. The records are already keyed by customer, so there is no repartition topic. A `GROUP BY` on another column would add one.
- **`reduce((a, b) -> a + b, Materialized...as("customer-totals-store"))`**: `SUM(amount)`. `reduce` combines the stored total with each new amount. **`Materialized.as`** names the store, so its changelog is `lab-totals-customer-totals-store-changelog`; the long generic type says it is a key-value store of bytes, with the serdes given after it.
- **`toStream().mapValues(...).to("customer-totals", ...)`**: `EMIT CHANGES` into the table's topic, each total as text.

Compile, run it in the background, and send five orders:

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/Totals.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Totals > ~/lab/streams/totals.log 2>&1 &

$ printf 'alice:10\nbob:5\nalice:25\ncarol:7\nbob:3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders --reader-property parse.key=true --reader-property key.separator=:
```

- **`javac`** prints nothing when the code compiles. **`&`** runs the program in the background, its log in `totals.log`; an interactive shell also prints the job number and process id, such as `[1] 4242`. The producer prints nothing either.
- **`--reader-property parse.key=true --reader-property key.separator=:`**: the text before the `:` is the key, the customer; after it, the value, the amount.

Read the table's topic. This is what a **push query** on the table shows, every change:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic customer-totals --from-beginning --max-messages 5 --timeout-ms 60000 --formatter-property print.key=true 2>/dev/null
alice	10
bob	5
alice	35
carol	7
bob	8
```

- **Key, tab, value**, one line per order, in the order the orders were sent: alice's total goes to 10, then 35; bob's to 5, then 8.
- **`--max-messages 5 --timeout-ms 60000`**: stop after five, or after 60 seconds without one, which also covers the program's start.
- **`2>/dev/null`** hides the consumer's notices on stderr, as in the Flink lesson: the KIP-848 notice and `Processed a total of 5 messages`.

A **pull query** wants the current value per key. ksqlDB answers it from the RocksDB store; from outside the program, the latest record per key in the topic says the same:

```console runnable
$ kcat -b localhost:9092 -C -t customer-totals -o beginning -e -q -f '%k %s\n' | awk '{total[$1] = $2} END {for (c in total) print c, total[c]}' | sort
alice 35
bob 8
carol 7
```

- **`awk '{total[$1] = $2} ...'`** keeps the last value seen for each key, then prints them; `sort` orders them by name. This is the table "as of now".
- After compaction runs, the topic itself keeps only these three records (and the latest of each key always stays).

The store behind it has its changelog, as every ksqlDB table does:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep lab-totals
lab-totals-customer-totals-store-changelog
```

No repartition topic, because the input was already keyed by customer. Stop the program:

```console runnable
$ pkill -f 'streams/out Totals'

$ i=0; while pgrep -f 'streams/out Totals' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done; pgrep -fc 'streams/out Totals'
0
```

`pkill` asks the program to stop, and its shutdown hook closes Kafka Streams cleanly. The loop waits until the process is gone, giving up after 30 tries so a stuck process cannot hang the lab, and `pgrep -fc` then counts what is left: `0`.

A ksqlDB server would have done all of this from the two SQL statements above, and kept the query running across server restarts through its command topic. What it would not have let you do is change the Java: anything ksqlDB's SQL and its user-defined functions cannot express needs Kafka Streams or Flink.

```mistakes
- **Running a pull query on a table declared with CREATE TABLE over a topic.** Pull queries need a table built by CREATE TABLE AS SELECT, which has a state store.
- **Expecting pull queries to scan.** Only key lookups are on by default; scans are settings, and they read every row.
- **Reading the CCL as open source.** It is source-available: free to run and modify, but not to offer as a competing hosted service.
- **Treating vendor statements as a roadmap.** Cite what the repository and the docs say; none of them is a deprecation notice.
- **Leaving the record cache on and expecting one update per record.** With the cache, updates to a key within a commit interval come out as one.
- **Grouping by a column that is not the key without expecting a repartition topic.** SQL hides it; Kafka still has to move each record to the partition of its new key.
```

## Practice

```quiz
id: kq-engine
question: What runs a ksqlDB persistent query?
options:
  - A Flink job the server submits
  - text: A Kafka Streams application inside the ksqlDB server
    correct: true
  - The Kafka brokers
  - A Connect worker
explain: The engine compiles each statement into a Kafka Streams topology, with its groups, internal topics and state stores.
```

```quiz
id: kq-kinds
question: An application wants the current total for customer alice, answered at once and then finished. Which query is that?
options:
  - A persistent query
  - A push query
  - text: A pull query
    correct: true
  - A CREATE STREAM statement
explain: Pull queries fetch the current state of a materialized view, by key, and terminate.
```

```quiz
id: kq-pull-limit
question: Why does a pull query fail on a table created with `CREATE TABLE t (...) WITH (KAFKA_TOPIC='t', ...)`?
options:
  - Tables cannot be queried
  - text: Pull queries need a table built by CREATE TABLE AS SELECT, which has a state store
    correct: true
  - The topic is not compacted
  - Pull queries only work on streams
explain: A table declared over a topic is a schema; a CTAS table is materialized in RocksDB.
```

```quiz
id: kq-license
question: What does the Confluent Community License forbid?
options:
  - Running ksqlDB in production
  - Modifying the source
  - text: Offering ksqlDB as a SaaS or PaaS that competes with Confluent's
    correct: true
  - Using it with Apache Kafka
explain: Confluent calls it source-available and not OSI-approved; running and modifying it for your own use is allowed.
```

```quiz
id: kq-status
question: Which statements come from ksqlDB's own repository or Confluent's documentation? Choose all that apply.
options:
  - text: "The repository is no longer accepting contributions from the community"
    correct: true
  - text: "Confluent Cloud recommends Flink for new stream processing workloads and keeps ksqlDB supported for existing ones"
    correct: true
  - ksqlDB has been deprecated with an end-of-life date
  - ksqlDB was donated to the Apache Software Foundation
explain: Neither source is a deprecation notice; both are vendor statements.
```

```quiz
id: kq-emit-final
question: Which Kafka Streams operation does ksqlDB's `EMIT FINAL` on a windowed aggregation correspond to?
options:
  - "`toStream()`"
  - text: "`suppress(Suppressed.untilWindowCloses(...))`, or the onWindowClose emit strategy"
    correct: true
  - "`groupByKey()`"
  - "`repartition()`"
explain: Both emit one result per window, when the window closes after its grace period.
```

```task
id: kq-page-views
title: A CREATE TABLE AS SELECT of your own
goal: |
  Write the Kafka Streams program behind `CREATE TABLE page_views AS SELECT page, COUNT(*) FROM views GROUP BY page EMIT CHANGES`: `~/lab/streams/PageViews.java`, with `application.id` `lab-pageviews`, reading `views` (keyed by page, the user as value) and writing every count, as text, to `page-views`. Name its store `views-per-page`, keep its state under `~/lab/streams/state`, and turn off the record cache.

  The setup creates both topics (`page-views` compacted). Run the program, send `home:ann`, `cart:ann`, `home:bob`, `pay:ann`, `home:cid` and `pay:bob` to `views` with the page as key, wait until they are counted, and stop it.
folder: /home/learner/lab/streams
setup: |
  @include shared/streams.sh
  stop_app PageViews
  drop_app lab-pageviews
  fresh_topic views 1
  fresh_topic page-views 1 --config cleanup.policy=compact
  mkdir -p /home/learner/lab/streams
hints:
  - "From `Totals.java`: drop the `mapValues` that parses, and replace `reduce(...)` with `count(Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as(\"views-per-page\").withKeySerde(Serdes.String()).withValueSerde(Serdes.Long()))`; `groupByKey` then takes `Grouped.with(Serdes.String(), Serdes.String())`."
  - "Send with `printf 'home:ann\\ncart:ann\\nhome:bob\\npay:ann\\nhome:cid\\npay:bob\\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic views --reader-property parse.key=true --reader-property key.separator=:`."
  - "Wait until the group `lab-pageviews` has committed offset 6 on `views`, then `pkill -f 'streams/out PageViews'`."
checks:
  - name: the latest count per page is cart 1, home 3, pay 2
    run: kcat -b localhost:9092 -C -t page-views -o beginning -e -q -f '%k %s\n' 2>/dev/null | awk '{c[$1] = $2} END {for (p in c) print p, c[p]}' | sort
    expect: |
      cart 1
      home 3
      pay 2
    within: 60
  - name: the store views-per-page has its changelog topic
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -x 'lab-pageviews-views-per-page-changelog'
    expect: "lab-pageviews-views-per-page-changelog"
  - name: no repartition topic was needed
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -c '^lab-pageviews-.*-repartition$'
    expect: "0"
  - name: the group lab-pageviews committed all six views
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group lab-pageviews 2>/dev/null | awk '$2 == "views" {print $4}'
    expect: "6"
    within: 60
solution: |
  mkdir -p ~/lab/streams
  cat > ~/lab/streams/PageViews.java <<'EOF'
  import org.apache.kafka.common.serialization.Serdes;
  import org.apache.kafka.common.utils.Bytes;
  import org.apache.kafka.streams.KafkaStreams;
  import org.apache.kafka.streams.StreamsBuilder;
  import org.apache.kafka.streams.StreamsConfig;
  import org.apache.kafka.streams.kstream.Consumed;
  import org.apache.kafka.streams.kstream.Grouped;
  import org.apache.kafka.streams.kstream.Materialized;
  import org.apache.kafka.streams.kstream.Produced;
  import org.apache.kafka.streams.state.KeyValueStore;

  import java.util.Properties;

  public class PageViews {
      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-pageviews");
          props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
          props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
          props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);

          StreamsBuilder builder = new StreamsBuilder();
          builder.stream("views", Consumed.with(Serdes.String(), Serdes.String()))
              .groupByKey(Grouped.with(Serdes.String(), Serdes.String()))
              .count(Materialized.<String, Long, KeyValueStore<Bytes, byte[]>>as("views-per-page")
                  .withKeySerde(Serdes.String())
                  .withValueSerde(Serdes.Long()))
              .toStream()
              .mapValues(count -> Long.toString(count))
              .to("page-views", Produced.with(Serdes.String(), Serdes.String()));

          KafkaStreams streams = new KafkaStreams(builder.build(), props);
          Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
          streams.start();
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/PageViews.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" PageViews > ~/lab/streams/pageviews.log 2>&1 &
  printf 'home:ann\ncart:ann\nhome:bob\npay:ann\nhome:cid\npay:bob\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic views --reader-property parse.key=true --reader-property key.separator=:
  i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group lab-pageviews 2>/dev/null | awk '$2 == "views" {print $4}' | grep -qx 6 || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
  pkill -f 'streams/out PageViews'
  i=0; while pgrep -f 'streams/out PageViews' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
```
