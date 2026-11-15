---
id: joins
title: Joins
summary: "Kafka Streams joins streams and tables by key: enrich a stream of orders from a table of customers, match ad clicks to impressions within a time window, and join order lines to products by a foreign key in the value. See which side triggers a result, what an update to a table does and does not change, the internal topics each join creates, and what co-partitioning requires, by breaking it."
minutes: 45
objectives:
  - Enrich a KStream from a KTable with join and leftJoin, and say why only the stream side triggers a result
  - Join two KStreams within JoinWindows, and explain why a stream-stream join must be windowed
  - Join two KTables by key and by a foreign key extracted from the value, and watch a table update propagate
  - Explain co-partitioning, see the error when partition counts differ, and fix it with repartition
  - Choose between a KTable and a GlobalKTable for a lookup
sources:
  - title: "Streams DSL: joining"
    url: https://kafka.apache.org/44/streams/developer-guide/dsl-api/
  - title: "Kafka Streams: core concepts (out-of-order handling in joins)"
    url: https://kafka.apache.org/44/streams/core-concepts/
  - title: "CopartitionedTopicsEnforcer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/streams/src/main/java/org/apache/kafka/streams/processor/internals/assignment/CopartitionedTopicsEnforcer.java
resources:
  - title: "KStream Javadoc (4.4)"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/streams/kstream/KStream.html
    kind: reference
    note: Every join overload, with StreamJoined, Joined and the ValueJoinerWithKey variants.
  - title: "KIP-213: Support non-key joining in KTable"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-213+Support+non-key+joining+in+KTable
    kind: spec
    note: How the foreign-key join works with its subscription and response topics.
  - title: "Naming operators in a Kafka Streams DSL application"
    url: https://kafka.apache.org/44/streams/developer-guide/dsl-topology-naming/
    kind: docs
    note: How to give joins and their stores and topics stable names.
---

## Joins by key

A join in Kafka Streams combines two records **with the same key**. That is the whole model: there is no `ON` clause comparing arbitrary columns (the foreign-key join, last in this lesson, is the one exception, and it works by re-keying behind the scenes). What differs between the joins is what the two sides are:

| Left | Right | Windowed | Inner | Left | Outer | Result |
| --- | --- | --- | --- | --- | --- | --- |
| KStream | KStream | yes | yes | yes | yes | KStream |
| KTable | KTable | no | yes | yes | yes | KTable |
| KTable | KTable, foreign key | no | yes | yes | no | KTable |
| KStream | KTable | no | yes | yes | no | KStream |
| KStream | GlobalKTable | no | yes | yes | no | KStream |

From the [DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)'s table. The lab runs one of each of the first, third and fourth rows in one program.

## The lab

```console runnable
$ mkdir -p ~/lab/streams

$ for t in customers orders orders-enriched impressions ad-clicks ad-matches products lines lines-named; do kafka-topics.sh --bootstrap-server localhost:9092 --create --topic $t --partitions 1; done
Created topic customers.
Created topic orders.
Created topic orders-enriched.
Created topic impressions.
Created topic ad-clicks.
Created topic ad-matches.
Created topic products.
Created topic lines.
Created topic lines-named.
```

The tables first, then the streams. A keyed producer line is `key:value`:

```sh runnable
p() { kafka-console-producer.sh --bootstrap-server localhost:9092 --topic "$1" --reader-property parse.key=true --reader-property key.separator=:; }
printf 'c1:alice,paris\nc2:bob,lisbon\n' | p customers
printf 'p1:kettle\np2:toaster\n' | p products
printf 'l1:p1 2\nl2:p2 1\nl3:p1 1\n' | p lines
printf 'c1:o1 30\nc2:o2 10\nc3:o3 5\nc1:o4 12\n' | p orders
printf 'ad1:shown\nad2:shown\n' | p impressions
printf 'ad1:clicked\nad3:clicked\n' | p ad-clicks
```

`p` is a shell function, a short name for the console producer with keys on, used for six topics. It lives only in this shell.

- **customers**: `c1` alice in Paris, `c2` bob in Lisbon. No `c3`.
- **products** and **lines**: order lines keyed by line id, whose value names a product and a quantity: `l1` is 2 of `p1`.
- **orders**: keyed by customer id, the value the order id and amount. `o3` is for the unknown customer `c3`.
- **impressions** and **ad-clicks**, keyed by ad: `ad1` was shown and clicked, `ad2` shown only, `ad3` clicked with no impression.

## The program

```sh runnable
cat > ~/lab/streams/ShopJoins.java <<'EOF'
import org.apache.kafka.common.serialization.Serdes;
import org.apache.kafka.streams.KafkaStreams;
import org.apache.kafka.streams.StreamsBuilder;
import org.apache.kafka.streams.StreamsConfig;
import org.apache.kafka.streams.kstream.JoinWindows;
import org.apache.kafka.streams.kstream.KStream;
import org.apache.kafka.streams.kstream.KTable;

import java.time.Duration;
import java.util.Properties;

public class ShopJoins {
    public static void main(String[] args) {
        boolean broken = args.length > 0 && args[0].equals("broken");
        Properties props = new Properties();
        props.put(StreamsConfig.APPLICATION_ID_CONFIG, broken ? "lab-joins-broken" : "lab-joins");
        props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
        props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
        props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
        props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
        props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);

        StreamsBuilder builder = new StreamsBuilder();

        // 1. KStream-KTable: each order, with its customer
        KTable<String, String> customers = builder.table(broken ? "customers-3p" : "customers");
        KStream<String, String> orders = builder.stream("orders");
        orders.join(customers, (order, customer) -> order + " for " + customer)
              .to("orders-enriched");

        // 2. KStream-KStream: a click within 5 minutes of an impression of the same ad
        KStream<String, String> impressions = builder.stream("impressions");
        KStream<String, String> clicks = builder.stream("ad-clicks");
        impressions.join(clicks, (shown, clicked) -> shown + " then " + clicked,
                         JoinWindows.ofTimeDifferenceWithNoGrace(Duration.ofMinutes(5)))
                   .to("ad-matches");

        // 3. KTable-KTable foreign-key join: each order line, with its product's name
        KTable<String, String> products = builder.table("products");
        KTable<String, String> lines = builder.table("lines");
        lines.join(products,
                   line -> line.split(" ")[0],
                   (line, product) -> line.split(" ")[1] + " x " + product)
             .toStream()
             .to("lines-named");

        KafkaStreams streams = new KafkaStreams(builder.build(), props);
        Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
        streams.start();
    }
}
EOF
```

- **`builder.table("customers")`** reads a topic as a **`KTable`**: the latest value per key, kept in a state store. Each record is an upsert, a `null` value a delete ([[compaction-and-tables]]).
- **`orders.join(customers, (order, customer) -> ...)`** is the stream-table join. The **`ValueJoiner`** gets the stream record's value and the table's value for the same key, and returns the joined value; the key stays the customer id.
- **`impressions.join(clicks, joiner, JoinWindows.ofTimeDifferenceWithNoGrace(Duration.ofMinutes(5)))`** is the stream-stream join. Two records join if their keys are equal and their timestamps are at most five minutes apart, in either direction.
- **`lines.join(products, line -> line.split(" ")[0], joiner)`** is the foreign-key join: the second argument, the **foreign-key extractor**, takes a line's value and returns the key of the product it refers to. A `BiFunction` overload also gets the line's key.
- **`toStream().to("lines-named")`**: a table-table join returns a `KTable`, written out as its stream of changes.
- **`broken`** reads the customers from `customers-3p` instead, for the co-partitioning section.

The values are text and the keys strings, so the default serdes do. With other types, `Joined.with(...)` (stream-table) and `StreamJoined.with(...)` (stream-stream) give the serdes and names of the join.

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/ShopJoins.java

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" ShopJoins > ~/lab/streams/joins.log 2>&1 &
```

## Stream-table: enrichment

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders-enriched --from-beginning --timeout-ms 30000 --formatter-property print.key=true 2>/dev/null
c1	o1 30 for alice,paris
c2	o2 10 for bob,lisbon
c1	o4 12 for alice,paris
```

- Each order came out with its customer. The key is still the customer id.
- **`o3` is missing.** `c3` is not in the table, and an inner join emits nothing without a match. `orders.leftJoin(customers, ...)` would emit it with `customer` `null`: "the ValueJoiner will be called with `ValueJoiner#apply(leftRecord.value, null)`".
- The orders were joined with the customers even though both topics were filled before the program started. Streams reads both inputs of the task and processes records **in timestamp order across them**, and the customers were produced first. A stream record whose customer had not arrived yet would find nothing.

Now change a customer and send a new order:

```sh runnable
printf 'c1:alice,berlin\n' | p customers
printf 'c1:o5 3\n' | p orders
```

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders-enriched --from-beginning --max-messages 4 --timeout-ms 30000 --formatter-property print.key=true 2>/dev/null
c1	o1 30 for alice,paris
c2	o2 10 for bob,lisbon
c1	o4 12 for alice,paris
c1	o5 3 for alice,berlin
```

The new order has the new city. The old ones did not change and no new record came out for them: in a stream-table join, "Only input records for the left side (stream) trigger the join"; table records "update only the internal right-side join state" ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)). Each order is joined with the customer as it was when the order was processed. That is usually what you want (the order shipped to Paris), and it is why the join's result is a stream, not a table.

With an ordinary table, "as it was" means as it was when Streams processed the order, not at the order's timestamp. A **versioned** table, `builder.table("customers", Materialized.as(Stores.persistentVersionedKeyValueStore("customers-v", Duration.ofDays(1))))`, keeps a history per key, and the join then uses "the latest-by-timestamp record with timestamp less than or equal to the stream record timestamp", a temporal join, and handles out-of-order records. Only a versioned table accepts `Joined.withGracePeriod(...)`, which buffers the stream records so a table update that arrives slightly late can still match.

## Stream-stream: within a window

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ad-matches --from-beginning --timeout-ms 20000 --formatter-property print.key=true 2>/dev/null
ad1	shown then clicked
```

- **`ad1`**: an impression and a click less than five minutes apart: one result.
- **`ad2`** (shown, never clicked) and **`ad3`** (clicked, never shown) have no partner, so the inner join emits nothing for them.

Why a window: a join between two streams has to remember the records of each side, waiting for a partner. Without a bound, that memory grows for ever, so a KStream-KStream join is "always windowed". Each side keeps a window store of its recent records, and a new record on either side joins "for each matching record on the other side": three impressions of `ad1` within five minutes of one click give three results.

Both sides trigger. A late click finds the impressions still in the store; an impression that comes after its click joins with the click. A **left join** (`leftJoin`) also emits impressions that never got a click, with `clicked` `null`, but only once their window has closed: those results "are emitted after the specified grace period passed", so the program cannot be sure no click is coming. Since Kafka 3.1 that is the behaviour; the deprecated `JoinWindows.of(...).grace(...)` "might result in eagerly emitted spurious left results". An **outer join** does the same for both sides.

## Table-table by foreign key

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic lines-named --from-beginning --timeout-ms 20000 --formatter-property print.key=true 2>/dev/null | sort
l1	2 x kettle
l2	1 x toaster
l3	1 x kettle
```

Each line, with its product's name, keyed by line id, once each. Now rename a product:

```sh runnable
printf 'p1:steel kettle\n' | p products
```

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic lines-named --from-beginning --timeout-ms 20000 --formatter-property print.key=true 2>/dev/null | awk -F'\t' '{v[$1] = $2} END {for (k in v) print k "\t" v[k]}' | sort
l1	2 x steel kettle
l2	1 x toaster
l3	1 x steel kettle
```

Both lines of `p1` were renamed, from one product update. A table-table join is triggered by **both** sides, and the result is a table that stays current: "a single update to a right KTable entry will result in an update for each record in the left KTable that has the same foreign key" ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)). The `awk` keeps the last value per key, which is the table. (If `l3` still shows `kettle`, the update was still on its way through the subscription topics; read again.)

How it works with only key joins underneath ([KIP-213](https://cwiki.apache.org/confluence/display/KAFKA/KIP-213+Support+non-key+joining+in+KTable)):

1. For each line, Streams sends a **subscription** to the product's partition: "line `l1` wants `p1`", through a subscription-registration topic keyed by the product id.
2. The product side keeps the subscriptions in a store and, for each subscription and each product update, sends the product's value back through a **subscription-response** topic keyed by the line id.
3. The line side checks the response is still current (the line may have changed meanwhile) and joins.

So "Kafka Streams internally ensures co-partitioning for Foreign-Key joins": the two tables need not have the same number of partitions. An extractor that returns `null` means "no foreign key": an inner join ignores the record, and a left join (since 3.7, KIP-962) emits it with `null` for the product.

Plain **table-table joins by key** (`left.join(right, joiner)`) need no subscription: both tables have the same key, and an update on either side recomputes that one key.

## The internal topics

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep '^lab-joins-'
lab-joins-KSTREAM-JOINOTHER-0000000011-store-changelog
lab-joins-KSTREAM-JOINTHIS-0000000010-store-changelog
lab-joins-KTABLE-FK-JOIN-SUBSCRIPTION-REGISTRATION-0000000020-topic
lab-joins-KTABLE-FK-JOIN-SUBSCRIPTION-RESPONSE-0000000028-topic
lab-joins-KTABLE-FK-JOIN-SUBSCRIPTION-STATE-STORE-0000000024-changelog
lab-joins-customers-STATE-STORE-0000000000-changelog
lab-joins-lines-STATE-STORE-0000000017-changelog
lab-joins-products-STATE-STORE-0000000014-changelog
```

- **`...-STATE-STORE-...-changelog`** for `customers`, `products` and `lines`: each `builder.table(...)` keeps its table in a store, backed up like any store. With `topology.optimization=all`, Streams reuses the source topic as the changelog of such a table instead of creating one, since the topic already holds the same records.
- **`KSTREAM-JOINTHIS`** and **`KSTREAM-JOINOTHER`**: the window stores of the stream-stream join's two sides.
- **`KTABLE-FK-JOIN-SUBSCRIPTION-REGISTRATION`** and **`-RESPONSE`** are the two topics of the foreign-key join, and **`SUBSCRIPTION-STATE-STORE`** the store of subscriptions.

The numbers follow the operators' positions in the topology, so adding an operator renames them. `Joined.as(...)`, `StreamJoined.as(...)`/`withStoreName(...)` and `TableJoined.as(...)` give the joins stable names ([naming](https://kafka.apache.org/44/streams/developer-guide/dsl-topology-naming/)), and `ensure.explicit.internal.resource.naming=true` makes Streams refuse to start while a name is generated.

## Co-partitioning

Stop the program. The key joins above work because the record for `c1` in `orders` and the record for `c1` in `customers` are in the same task: partition 0 of both. With several partitions, that holds only if the two topics are **co-partitioned**: "The input topics of the join (left side and right side) must have the same number of partitions", and their keys must have been partitioned the same way ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)). Then key `c1` is on partition *n* of both, and task *n* has both.

Break it: a customers topic with three partitions, joined with the one-partition orders.

```console runnable
$ pkill -f 'streams/out ShopJoins'

$ i=0; while pgrep -f 'streams/out ShopJoins' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic customers-3p --partitions 3
Created topic customers-3p.

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" ShopJoins broken > ~/lab/streams/broken.log 2>&1 &

$ i=0; until grep -q 'co-partitioned' ~/lab/streams/broken.log || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; grep -o 'Topics not co-partitioned: \[[^]]*\]' ~/lab/streams/broken.log | head -1
Topics not co-partitioned: [{customers-3p=3, orders=1}]

$ pkill -f 'streams/out ShopJoins'

$ i=0; while pgrep -f 'streams/out ShopJoins' >/dev/null && [ $i -lt 30 ]; do i=$((i+1)); sleep 1; done; pgrep -fc 'streams/out ShopJoins'
0
```

- The check runs when partitions are assigned, and fails with a **`TopologyException`**: `Topics not co-partitioned`, followed by each topic of the join with its partition count, in name order. The wait loop greps the log for it once a second and gives up after 60 tries. The application processes nothing; `pkill` stops whatever is left of it.
- Streams "partly verifies the co-partitioning requirement": it checks partition counts, and it "cannot verify whether the partitioning strategy matches". Two topics with the same count, written by producers that hash keys differently (a custom partitioner, or a client whose default hash is not Kafka's murmur2), join wrongly without any error.

The fix is to repartition one side, usually the one with fewer partitions, up to the other's count: `orders.repartition(Repartitioned.numberOfPartitions(3))` writes the orders through a new internal topic with three partitions, keyed the same way. For a stream-table join, repartition the stream; repartitioning a table needs `toStream().repartition(...).toTable()` and a second store. The same mechanism runs on its own when a step changes the key before a join: `orders.selectKey((k, v) -> ...)` followed by `join` makes Streams insert a `-repartition` topic, as `groupBy` did in [[kafka-streams-basics]].

## GlobalKTable

A **`GlobalKTable`** (`builder.globalTable("customers")`) is a table of which every instance keeps a full copy, all partitions. Joining a stream with it:

- needs **no co-partitioning**: any task can look up any key;
- takes a `KeyValueMapper` that picks the lookup key from the stream record, so the stream can join on a field of its value, without a repartition: "efficient star joins";
- is "fully bootstrapped upon (re)start": an instance reads the whole topic before it processes anything;
- has "no event-time synchronization": the global table is updated by its own thread as records arrive, so which version a stream record sees depends on timing.

It fits small, slowly changing reference data (countries, products, configuration). For large tables, every instance holding everything costs too much, and the partitioned `KTable` is the choice.

```mistakes
- **Expecting a table update to re-emit old stream-table results.** Only stream records trigger a KStream-KTable join.
- **Producing the stream before the table.** A stream record joins with the table as it is when the record is processed; a customer that arrives later is not matched.
- **Joining topics with the same partition count but different partitioners.** Streams checks the count only, and the join silently misses.
- **A stream-stream window shorter than the real delay between the two events.** Pairs further apart never join; size the window from the data.
- **Expecting left-join results at once in a stream-stream join.** Unmatched records come out after the window and grace close.
- **A GlobalKTable for a large table.** Every instance stores all of it and reads all of it at start.
```

## Practice

```quiz
id: jn-trigger
question: In a KStream-KTable join, a customer's city changes in the table. What happens to orders that were already joined?
options:
  - They are re-emitted with the new city
  - text: Nothing; only stream records trigger the join, and the table update only changes the state later orders see
    correct: true
  - They are deleted with tombstones
  - The application fails, because a table changed under a join
explain: Each order is joined with the table as it was when the order was processed.
```

```quiz
id: jn-why-window
question: Why must a KStream-KStream join be windowed?
options:
  - Because streams have no keys
  - text: Each side must remember its records while waiting for a partner, and without a bound that state grows for ever
    correct: true
  - Because joins are only defined on time windows in SQL
  - Because the output must be a windowed KTable
explain: Each side keeps a window store of its recent records.
```

```quiz
id: jn-copartition
question: Which inputs of a KStream-KTable join does Kafka Streams check for co-partitioning, and what does it check?
options:
  - Nothing; co-partitioning is the producers' job
  - Both the partition count and the partitioner
  - text: The partition count of the two topics; it cannot check that their keys were partitioned the same way
    correct: true
  - Only that both topics exist
explain: A mismatch in count fails with `Topics not co-partitioned`; a mismatch in partitioner is silent.
```

```quiz
id: jn-fk
question: Why does a foreign-key join not need the two tables to be co-partitioned?
options:
  - It loads the whole right table into every instance
  - text: Streams routes each subscription to the right table's partition by the foreign key and the response back by the left key, through its own internal topics
    correct: true
  - It only works with one partition
  - It uses a GlobalKTable under the hood
explain: Those are the subscription-registration and subscription-response topics.
```

```quiz
id: jn-global
question: When is a GlobalKTable the better lookup table than a KTable?
options:
  - text: When the table is small and the stream needs to look up a key from its value without repartitioning
    correct: true
  - When the table is very large
  - When the join must use event-time ordering
  - When the stream and table are already co-partitioned
explain: Every instance holds all of it and bootstraps it at start, and its updates are not time-synchronized with the stream.
```

```quiz
id: jn-left-null
question: In `orders.leftJoin(customers, (order, customer) -> ...)`, what does the joiner get for an order whose customer is not in the table?
options:
  - The order is dropped
  - text: The order's value and `null` for the customer
    correct: true
  - An empty string for the customer
  - The previous customer's value
explain: The joiner has to handle the `null`.
```

```task
id: jn-payments
title: Name the payers
goal: |
  The topic `accounts` holds account owners keyed by account id (`a1` is `ana`, `a2` is `ben`), and `payments` holds payments keyed by account id, the amount as the value, one of them for an account that does not exist. Write `~/lab/streams/Payers.java` with `application.id` `lab-payers`, state under `~/lab/streams/state`, that joins each payment with its account's owner and writes `<amount> <owner>` to `payments-named`, keyed by account id, and `<amount> unknown` when the account is not in the table. Leave it running.

  The setup creates the three topics, fills `accounts` first and then `payments`.
folder: /home/learner/lab/streams
setup: |
  @include shared/streams.sh
  stop_app Payers
  drop_app lab-payers
  fresh_topic accounts 1
  fresh_topic payments 1
  fresh_topic payments-named 1
  printf 'a1:ana\na2:ben\n' | $kbin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic accounts --reader-property parse.key=true --reader-property key.separator=: >/dev/null 2>&1
  printf 'a1:15\na3:4\na2:9\n' | $kbin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic payments --reader-property parse.key=true --reader-property key.separator=: >/dev/null 2>&1
  mkdir -p /home/learner/lab/streams
hints:
  - "`builder.table(\"accounts\")` and `builder.stream(\"payments\")`, then `payments.leftJoin(accounts, (amount, owner) -> ...)`."
  - "The joiner gets `null` for `owner` when there is no account."
checks:
  - name: payments-named holds every payment with its owner, or unknown
    run: |
      kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic payments-named --from-beginning --timeout-ms 8000 --formatter-property print.key=true 2>/dev/null | sort
    expect: |
      a1	15 ana
      a2	9 ben
      a3	4 unknown
    within: 90
  - name: lab-payers keeps the accounts table in a store
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -c '^lab-payers-accounts-STATE-STORE-.*-changelog$'
    expect: "1"
solution: |
  cat > ~/lab/streams/Payers.java <<'EOF'
  import org.apache.kafka.common.serialization.Serdes;
  import org.apache.kafka.streams.KafkaStreams;
  import org.apache.kafka.streams.StreamsBuilder;
  import org.apache.kafka.streams.StreamsConfig;
  import org.apache.kafka.streams.kstream.KStream;
  import org.apache.kafka.streams.kstream.KTable;

  import java.util.Properties;

  public class Payers {
      public static void main(String[] args) {
          Properties props = new Properties();
          props.put(StreamsConfig.APPLICATION_ID_CONFIG, "lab-payers");
          props.put(StreamsConfig.BOOTSTRAP_SERVERS_CONFIG, "localhost:9092");
          props.put(StreamsConfig.DEFAULT_KEY_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.DEFAULT_VALUE_SERDE_CLASS_CONFIG, Serdes.StringSerde.class);
          props.put(StreamsConfig.STATE_DIR_CONFIG, System.getProperty("user.home") + "/lab/streams/state");
          props.put(StreamsConfig.COMMIT_INTERVAL_MS_CONFIG, 1000);
          props.put(StreamsConfig.STATESTORE_CACHE_MAX_BYTES_CONFIG, 0);

          StreamsBuilder builder = new StreamsBuilder();
          KTable<String, String> accounts = builder.table("accounts");
          KStream<String, String> payments = builder.stream("payments");
          payments.leftJoin(accounts, (amount, owner) -> amount + " " + (owner == null ? "unknown" : owner))
                  .to("payments-named");

          KafkaStreams streams = new KafkaStreams(builder.build(), props);
          Runtime.getRuntime().addShutdownHook(new Thread(streams::close));
          streams.start();
      }
  }
  EOF
  javac -cp '/opt/kafka/libs/*' -d ~/lab/streams/out ~/lab/streams/Payers.java
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/streams/out" Payers > ~/lab/streams/payers.log 2>&1 &
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic payments-named --from-beginning --max-messages 3 --timeout-ms 60000 --formatter-property print.key=true 2>/dev/null
```
