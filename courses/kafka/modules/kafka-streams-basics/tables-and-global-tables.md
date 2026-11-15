---
id: tables-and-global-tables
title: KTable and GlobalKTable
summary: "A KTable reads a compacted topic as a table: each record an upsert, each tombstone a delete, held in a state store with its own changelog unless the topology is optimized to reuse the source topic. Filter a table and watch rows leave as tombstones, turn it back into a stream with toStream, then load a GlobalKTable that every instance holds in full and look orders up in it by a key taken from the value, the first taste of the joins the next module covers."
minutes: 40
objectives:
  - Read a compacted topic as a KTable with builder.table, and say what an update and a tombstone do to it
  - Filter and map a KTable, and explain why a row that stops matching leaves as a tombstone
  - Turn a table into a stream of its changes with toStream, and a stream into a table with toTable
  - Explain the changelog of a source table and how topology.optimization reuses the source topic instead
  - Load a GlobalKTable, look stream records up in it by a key from their value, and compare it with a KTable
sources:
  - title: "Streams DSL: creating source streams and tables"
    url: https://kafka.apache.org/44/streams/developer-guide/dsl-api/
  - title: "Kafka Streams: core concepts"
    url: https://kafka.apache.org/44/streams/core-concepts/
  - title: "Configuring a Streams application"
    url: https://kafka.apache.org/44/streams/developer-guide/config-streams/
  - title: "Managing Streams application topics"
    url: https://kafka.apache.org/44/streams/developer-guide/manage-topics/
resources:
  - title: "KTable Javadoc (4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/kstream/KTable.html
    kind: reference
    note: Every table operation, with how each treats updates and deletes.
  - title: "GlobalKTable Javadoc (4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/kstream/GlobalKTable.html
    kind: reference
    note: What a global table can and cannot do, and how it is bootstrapped.
---

## A table from a topic

[[compaction-and-tables]] rebuilt a table from a compacted topic by hand, with `kcat` and `awk`: read from the beginning, upsert each record, delete each key that has a tombstone. **`builder.table(topic)`** does exactly that inside a Streams application, and keeps the result in a state store.

The DSL page puts the semantics plainly: records with the same key are "interpreted as UPSERT aka INSERT/UPDATE" when the value is not null, and a null value "represents a 'DELETE' or tombstone for the record's key" ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)). A `KTable` is then always the latest value per key, for the keys of the partitions its task owns.

A topic of prices, compacted because it is a table:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic prices --partitions 1 --config cleanup.policy=compact
Created topic prices.

$ for t in expensive price-changes; do kafka-topics.sh --bootstrap-server localhost:9092 --create --topic $t --partitions 1 --config cleanup.policy=compact; done
Created topic expensive.
Created topic price-changes.
```

The two output topics are tables too: `expensive` will be the products that cost 10 or more, `price-changes` every change to the price table.

## The program

```sh runnable
mkdir -p ~/lab/streams
cat > ~/lab/streams/Prices.java <<'EOF'
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.kstream.Consumed;
import org.apache.kafka.streams.kstream.KTable;
import org.apache.kafka.streams.kstream.Materialized;

import java.io.FileInputStream;
import java.util.Properties;

public class Prices {
    public static void main(String[] args) throws Exception {
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, "streams-prices");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
        props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
        props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);
        if (args.length > 0) {
            try (FileInputStream in = new FileInputStream(args[0])) {
                props.load(in);
            }
        }

        StreamsBuilder builder = new StreamsBuilder();
        KTable<String, String> prices = builder.table("prices",
            Consumed.with(Serdes.String(), Serdes.String()), Materialized.as("prices-store"));
        prices.filter((product, price) -> Integer.parseInt(price) >= 10)
            .toStream()
            .to("expensive");
        prices.toStream().to("price-changes");

        KafkaStreams streams = new KafkaStreams(builder.build(props), props);
        Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
        streams.start();
    }
}
EOF
```

What is new:

- **`if (args.length > 0) { ... props.load(in); }`**: if the program is given a file name, it reads that properties file over the settings above. One program can then run with a different `application.id` or extra settings without recompiling. `main` declares `throws Exception` because opening a file can fail. The quickstart's `WordCountDemo` takes its file the same way.
- **`builder.table("prices", Consumed.with(...), Materialized.as("prices-store"))`**: a `KTable<String, String>` read from `prices`. `Consumed` gives the source's serdes, as for a stream. **`Materialized.as("prices-store")`** names the state store that holds the table; the DSL page asks for a name when the table should be queryable ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)), and a name keeps the store stable when the topology changes.
- **`prices.filter((product, price) -> Integer.parseInt(price) >= 10)`**: a `KTable` of the products that cost 10 or more. The predicate is never called with a `null` value: a deleted row is simply deleted from the result too.
- **`.toStream().to("expensive")`**: the filtered table's changes, written out.
- **`prices.toStream().to("price-changes")`**: the table's own changes, written out as they happen.
- **`builder.build(props)`** passes the configuration to the builder. Most settings only matter to `KafkaStreams`, but `topology.optimization` changes how the topology is built, so the builder must see it; with `builder.build()` it would be ignored ([configuration](https://kafka.apache.org/44/streams/developer-guide/config-streams/)).

Compile, start, and write six changes to the price table with kcat: three prices, two updates and a delete. `-K:` splits each line into key and value at the `:`, and `-Z` turns the empty value after `cake:` into a null, a tombstone ([[compaction-and-tables]]):

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/Prices.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Prices > ~/lab/streams/prices.log 2>&1 &

$ printf 'tea:4\ncoffee:12\ncake:15\ncoffee:9\ntea:11\ncake:\n' | kcat -b localhost:9092 -P -t prices -K: -Z
```

In your terminal bash also prints a job line such as `[1] 4242` for the `java` command; the captures in this lesson have none, and the numbers vary.

## What the table did

```console runnable
$ i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic price-changes | cut -d: -f3)" = 6 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t price-changes -o beginning -e -q -Z -f '%o %k=%s\n'
0 tea=4
1 coffee=12
2 cake=15
3 coffee=9
4 tea=11
5 cake=NULL
```

`toStream()` on the source table gives back the changelog it was built from: six changes, the delete as a tombstone. With the record cache off, every change goes out as it happens.

```console runnable
$ kcat -b localhost:9092 -C -t expensive -o beginning -e -q -Z -f '%o %k=%s\n'
0 coffee=12
1 cake=15
2 coffee=NULL
3 tea=11
4 cake=NULL
```

The filtered table, change by change:

- **`tea=4`** fails the filter, and **nothing comes out**: tea was not in the result before, so there is nothing to delete. The filter can tell because its source table is materialized, in `prices-store`, so every update reaches the filter with the key's old value as well as its new one; with neither passing, it sends nothing ([KTableFilter](https://github.com/apache/kafka/blob/4.4/streams/src/main/java/org/apache/kafka/streams/kstream/internals/KTableFilter.java)). The [KTable Javadoc](https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/kstream/KTable.html) says a table filter forwards a tombstone for every record it drops: that is what happens over a source that keeps no store, where the filter cannot tell, and it is safe, since deleting a missing row changes nothing downstream.
- **`coffee=12`** and **`cake=15`** pass and are inserted, at offsets 0 and 1.
- **`coffee=9`** fails now: coffee **leaves** the table of expensive products, as a tombstone at offset 2, because its old value, 12, had passed. A stream filter would just have dropped the record and left `coffee=12` as the last word downstream, which would be wrong. A table filter's job is to keep the result table right, so a row that stops matching must be deleted.
- **`tea=11`** passes: tea joins the table.
- **`cake=NULL`**, the delete in the source, is a delete in the result.

Read as a table, the latest per key, `expensive` now says: tea 11, coffee and cake absent. That is the right answer. Every table operation works like this: `filter`, `filterNot`, `mapValues` and the joins take updates and deletes in and send updates and deletes out, so their results are tables too.

`KTable` also has `groupBy` with an aggregation, where an update has to be **subtracted** from the old group and added to the new one (coffee moving from one price band to another); [[streams-state-and-windows]] covers aggregations.

## Streams into tables and back

The two conversions:

- **`KTable.toStream()`**: every change to the table as a record. Deletes become records with a `null` value. Used above twice.
- **`KStream.toTable()`**: reads a stream as a changelog: each record becomes an update for its key, and a `null` value a delete. Useful when a topic of events really is a series of states, such as "latest position of each truck".

## The changelog, and when there is none

The table lives in a store, and a store normally has a changelog:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep prices
prices
streams-prices-prices-store-changelog
```

`streams-prices-prices-store-changelog` is a copy of `prices`: the same keys, the same latest values. For a table read straight from a topic, that copy is redundant. The source topic already is a compacted changelog of the same table, and a new instance could restore the store from it.

`topology.optimization` lets Streams use the source topic as the store's changelog. Its values are `none` (the default), `all`, or a list of single optimizations, one of which is `reuse.ktable.source.topics` ([configuration](https://kafka.apache.org/44/streams/developer-guide/config-streams/)). Stop the program, and run it again as a second application with the optimization on, using the properties file the program can read:

```console runnable
$ pkill -f 'streams/out Prices'; i=0; while pgrep -f 'streams/out Prices' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done

$ printf 'application.id=streams-prices-opt\ntopology.optimization=all\n' > ~/lab/streams/prices-opt.properties

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Prices ~/lab/streams/prices-opt.properties > ~/lab/streams/prices-opt.log 2>&1 &

$ i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group streams-prices-opt 2>/dev/null | grep -q '^streams-prices-opt *prices ' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep prices
prices
streams-prices-prices-store-changelog
```

- The properties file sets two lines, which override the program's own `application.id`. A new id means a new group, a new state directory and new internal topics: a separate application reading the same topics.
- The loop waits until the new group has a committed offset on `prices`, so the application is running. It gives up after 60 tries, so a group that never appears cannot hang the lab.
- **No `streams-prices-opt-...-changelog`**: the store is restored from `prices` itself. The only changelog in the list is the first application's.

The catch is that the source topic must now be a faithful changelog: compacted, with keys that the store's serde reads, and never written in a way the table should not see. The optimization is off by default; turn it on only for a source topic that is all of that. Stop the second run too:

```console runnable
$ pkill -f 'streams/out Prices'; i=0; while pgrep -f 'streams/out Prices' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
```

## GlobalKTable

A `KTable` is **partitioned**: with a 5-partition topic, each of five instances holds one fifth of the table, "populated with data from only 1 partition" ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)). To look a record up in that table, the record must be in the task that holds the key: the two topics must be **co-partitioned**, the same number of partitions and the same key, so key `p1` is on the same partition number in both. Joins in the next module rely on that.

A **`GlobalKTable`** is "populated with data from all partitions of the topic" in every instance. Every instance holds the whole table, so any record can look up any key, and the lookup key can come from anywhere in the record, not only its key. The price is that every instance reads and stores the whole topic. It suits small, slowly changing reference data: products, currencies, country codes.

| | `KTable` | `GlobalKTable` |
| --- | --- | --- |
| Each instance holds | the partitions of its tasks | every partition |
| Read by | the group's consumers, as tasks | a separate global consumer, with no group, from all partitions |
| Lookup from a stream | by the stream's key, co-partitioned | by any key computed from the record |
| Changelog | its own, unless reusing the source | none: the source topic is its changelog |
| Time | updates are processed in timestamp order with the stream | "has no notion of time": read at start-up, then kept up to date by its own thread |
| Cost | its share of the data | the whole topic, in every instance |

## Looking up products

Sales arrive keyed by sale id with a product id as the value. The products are a compacted topic keyed by product id. The topics are deliberately not co-partitioned: three partitions against one.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic products --partitions 3 --config cleanup.policy=compact
Created topic products.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic sales --partitions 1
Created topic sales.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic sales-named --partitions 1
Created topic sales-named.

$ printf 'p1:kettle\np2:toaster\n' | kcat -b localhost:9092 -P -t products -K:
```

```sh runnable
cat > ~/lab/streams/Enrich.java <<'EOF'
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.kstream.GlobalKTable;
import org.apache.kafka.streams.kstream.KStream;
import org.apache.kafka.streams.kstream.Materialized;

import java.util.Properties;

public class Enrich {
    public static void main(String[] args) {
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, "streams-enrich");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
        props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);

        StreamsBuilder builder = new StreamsBuilder();
        GlobalKTable<String, String> products = builder.globalTable("products", Materialized.as("products-store"));
        KStream<String, String> sales = builder.stream("sales");
        sales.leftJoin(products,
                (saleId, productId) -> productId,
                (productId, name) -> name == null ? productId + " (unknown)" : name)
            .to("sales-named");

        KafkaStreams streams = new KafkaStreams(builder.build(), props);
        Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
        streams.start();
    }
}
EOF
```

- **`builder.globalTable("products", Materialized.as("products-store"))`**: a `GlobalKTable` of the whole `products` topic, in a store named `products-store`.
- **`sales.leftJoin(products, keySelector, joiner)`**: for each sale, look a key up in the global table and combine the two values.
  - The **key selector** `(saleId, productId) -> productId` says which key to look up: here the sale's value. With a `KTable` this would have to be the sale's key.
  - The **joiner** `(productId, name) -> ...` gets the sale's value and the table's value for that key, and returns the new value. The sale's key, the sale id, stays.
  - **`leftJoin`** keeps sales whose product is not in the table, with `name` as `null`; the joiner then writes the product id and `(unknown)`. **`join`** would drop them.
- The result is a `KStream<String, String>`, written to `sales-named`.

Run it, then send three sales, one for a product that does not exist:

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/Enrich.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Enrich > ~/lab/streams/enrich.log 2>&1 &

$ printf 's1:p1\ns2:p2\ns3:p9\n' | kcat -b localhost:9092 -P -t sales -K:

$ i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sales-named | cut -d: -f3)" = 3 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t sales-named -o beginning -e -q -f '%k %s\n'
s1 kettle
s2 toaster
s3 p9 (unknown)
```

Each sale found its product, although `products` has three partitions and `sales` one: every instance has all of `products`. Add the product and send another sale for it:

```console runnable
$ printf 'p9:blender\n' | kcat -b localhost:9092 -P -t products -K:

$ sleep 2; printf 's4:p9\n' | kcat -b localhost:9092 -P -t sales -K:

$ i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sales-named | cut -d: -f3)" = 4 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; kcat -b localhost:9092 -C -t sales-named -o 3 -e -q -f '%k %s\n'
s4 blender
```

The global table picked the new product up while running. Its updates come in on their own thread, not in step with the sales: a sale sent a moment after its product may still miss it, which is why the command waits two seconds before sending `s4`. That is what "no notion of time" means in practice: a `KTable` join would process the product and the sale in timestamp order instead. And `s3` stays `p9 (unknown)`: a stream-table join looks up at the time of the stream record and is never revisited.

No changelog was created for `products-store`, and the global table's consumer is in no group:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -c enrich
0

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group streams-enrich 2>/dev/null | awk '$1 == "streams-enrich" {print $1, $2, $3}'
streams-enrich sales 0
```

No topic of `streams-enrich` at all: the topology has no repartition and no changelog. The group has one row, `sales` partition 0: it reads only `sales`. The global consumer assigns itself every partition of `products` and keeps its position in the global store's checkpoint file, under `~/lab/streams/state/streams-enrich/global`. Stop it:

```console runnable
$ pkill -f 'streams/out Enrich'; i=0; while pgrep -f 'streams/out Enrich' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
```

```mistakes
- **Filtering a table and expecting dropped rows to vanish quietly.** A row that stops matching leaves as a tombstone; downstream must handle `null` values.
- **Reading a table topic with `builder.stream`.** Each record is then an event, and an update looks like a second, separate fact.
- **Setting `topology.optimization` and building with `builder.build()`.** The builder never sees the setting; use `builder.build(props)`.
- **Reusing a source topic as a changelog when it is not compacted or carries other writers' junk.** The restored store is whatever the topic says.
- **Joining a stream to a KTable that is not co-partitioned.** Use a GlobalKTable, or repartition one side.
- **A GlobalKTable of a large, busy topic.** Every instance reads and stores all of it.
- **Expecting a global table update to apply to records already joined.** A stream-table join looks up once, when the stream record is processed.
```

## Practice

```quiz
id: tg-upsert
question: A KTable reads the records `(tea, 4)`, `(tea, 11)`, `(tea, null)` in that order. What does it hold for tea?
options:
  - 15
  - 11
  - text: Nothing; the null value deleted the row
    correct: true
  - 4, 11 and null
explain: A non-null value is an upsert; a null value is a tombstone.
```

```quiz
id: tg-filter
question: A KTable filter keeps prices of 10 or more. Coffee's price changes from 12 to 9. What does the filter's result emit for coffee?
options:
  - Nothing; the record is dropped
  - "`coffee=9`"
  - text: A tombstone for coffee, so it leaves the result table
    correct: true
  - "`coffee=12` again"
explain: "A table filter keeps its result right, so a row that stops matching must be deleted."
```

```quiz
id: tg-optimize
question: What does `topology.optimization=all` change for a KTable read with `builder.table`?
options:
  - It caches the table in memory
  - text: The store uses the source topic as its changelog, so no separate changelog topic is created
    correct: true
  - It turns the table into a GlobalKTable
  - Nothing unless the topic is not compacted
explain: The setting has to reach the builder through builder.build(props).
```

```quiz
id: tg-global-vs
question: Why can a stream join a GlobalKTable that is not co-partitioned with it?
options:
  - GlobalKTables repartition the stream
  - text: Every instance holds every partition of the global table, so any key can be looked up anywhere
    correct: true
  - GlobalKTables have one partition
  - It cannot
explain: A KTable holds only its tasks' partitions, so a KTable join needs matching partitions.
```

```quiz
id: tg-global-key
question: In `sales.leftJoin(products, (saleId, productId) -> productId, joiner)`, what is the second argument for?
options:
  - It sets the output key
  - text: It picks the key to look up in the global table, here from the sale's value
    correct: true
  - It filters sales
  - It names the store
explain: A GlobalKTable join can look up a key computed from any part of the record; the output keeps the stream's key.
```

```quiz
id: tg-global-changelog
question: Which internal topic does a GlobalKTable store get?
options:
  - A compacted changelog
  - A repartition topic
  - text: None; it restores from its source topic
    correct: true
  - A changelog with `delete,compact`
explain: The source topic is already the global table's changelog.
```

```task
id: tg-stock
title: A table of what is in stock
goal: |
  The compacted topic `stock` holds item counts keyed by item, with updates and one tombstone. Write and run a Streams program `Stock` in `~/lab/streams/Stock.java`, with `application.id` `lab-stock`, that reads `stock` as a `KTable` in a store named `stock-store` and writes the table of items with a count greater than 0 to the compacted topic `in-stock`, so that `in-stock`, read as a table, lists exactly the items in stock. Keep its state under `~/lab/streams/state`, turn the record cache off, and stop the program once it has processed the topic.

  The setup creates `stock`, fills it, and creates an empty `in-stock`.
folder: /home/learner/lab/streams
setup: |
  @include shared/streams.sh
  stop_app Stock
  drop_app lab-stock
  fresh_topic stock 1 --config cleanup.policy=compact
  fresh_topic in-stock 1 --config cleanup.policy=compact
  printf 'pens:3\nink:0\npads:5\npens:0\nglue:2\nclips:7\nink:4\n' | kcat -b localhost:9092 -P -t stock -K: 2>/dev/null
  printf 'pads:\n' | kcat -b localhost:9092 -P -t stock -K: -Z 2>/dev/null
  mkdir -p /home/learner/lab/streams
hints:
  - "`builder.table(\"stock\", Materialized.as(\"stock-store\"))`, then `.filter((item, n) -> Integer.parseInt(n) > 0).toStream().to(\"in-stock\")`."
  - "`props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);` turns the cache off."
  - "Wait until the group `lab-stock` has committed offset 8 on `stock`, then stop it."
checks:
  - name: in-stock, read as a table, lists clips, glue and ink
    run: |
      kcat -b localhost:9092 -C -t in-stock -o beginning -e -q -K: -Z 2>/dev/null | awk -F: '{ if ($2 == "NULL") delete t[$1]; else t[$1] = $2 } END { for (k in t) print k "=" t[k] }' | sort
    expect: |
      clips=7
      glue=2
      ink=4
    within: 60
  - name: pens and pads left in-stock as tombstones
    run: |
      kcat -b localhost:9092 -C -t in-stock -o beginning -e -q -K: -Z 2>/dev/null | grep -E '^(pens|pads):NULL$' | sort -u
    expect: |
      pads:NULL
      pens:NULL
    within: 60
  - name: the store stock-store has its changelog
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -x lab-stock-stock-store-changelog
    expect: lab-stock-stock-store-changelog
solution: |
  cat > ~/lab/streams/Stock.java <<'EOF'
  import org.apache.kafka.common.serialization.Serdes;
  import org.apache.kafka.streams.KafkaStreams;
  import org.apache.kafka.streams.StreamsBuilder;
  import org.apache.kafka.streams.StreamsConfig;
  import org.apache.kafka.streams.kstream.KTable;
  import org.apache.kafka.streams.kstream.Materialized;

  import java.util.Properties;

  public class Stock {
      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-stock");
          props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
          props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
          props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);

          StreamsBuilder builder = new StreamsBuilder();
          KTable<String, String> stock = builder.table("stock", Materialized.as("stock-store"));
          stock.filter((item, n) -> Integer.parseInt(n) > 0).toStream().to("in-stock");

          KafkaStreams streams = new KafkaStreams(builder.build(), props);
          Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
          streams.start();
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/Stock.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Stock > ~/lab/streams/stock.log 2>&1 &
  i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group lab-stock 2>/dev/null | awk '$2 == "stock" {print $4}' | grep -qx 8 || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
  pkill -f 'streams/out Stock'
  i=0; while pgrep -f 'streams/out Stock' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done
```
