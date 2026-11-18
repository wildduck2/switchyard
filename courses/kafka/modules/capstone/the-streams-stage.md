---
id: the-streams-stage
title: The Streams stage
summary: "Debezium's events are rows with an envelope; the worker wants priced orders. A Kafka Streams program in the middle does that: it keeps the customers as a global table in memory, takes each new order from the CDC topic, joins it to its customer, applies the gold discount and writes one plain record per order, keyed by order id, inside a Kafka transaction. This lesson writes the program, explains every line, runs it with a 96 MB heap, and reads what it wrote, what it skipped and what exactly-once left in the topic."
minutes: 45
objectives:
  - Read Debezium's envelope in a Streams program with Jackson, and keep only creates and snapshot reads
  - Join a stream to a GlobalKTable with a key extractor, and choose a left join so that orders for unknown customers still flow
  - Keep a global table in memory with Stores.inMemoryKeyValueStore, and say when RocksDB would be the better store
  - Re-key the output by order id with selectKey after the join, and say why that needs no repartition topic
  - Turn on exactly_once_v2 and see its transactions and commit markers in the output topic
  - See that a stream-table join is only as fresh as its table
sources:
  - title: "Kafka Streams DSL: GlobalKTable, joins, selectKey"
    url: https://kafka.apache.org/44/streams/developer-guide/dsl-api/
  - title: "Kafka Streams configuration: processing.guarantee, state.dir"
    url: https://kafka.apache.org/44/streams/developer-guide/config-streams/
  - title: "Kafka Streams core concepts"
    url: https://kafka.apache.org/44/streams/core-concepts/
  - title: "Debezium 3.7: PostgreSQL connector, data change events"
    url: https://debezium.io/documentation/reference/3.7/connectors/postgresql.html
---

## Rebuild the pipeline so far

Tables, topics, Connect, the Debezium connector and orders 1001 to 1005:

```sh runnable
mkdir -p ~/lab/capstone
cat > ~/lab/capstone/capstone.sh <<'CAPSTONE'
@include shared/capstone.sh
CAPSTONE
. ~/lab/capstone/capstone.sh
cap_upto orders
```

This takes a minute or two: Connect has to start, and Debezium has to snapshot the customers. `cap_upto orders` returns once the five order events are in `shop.public.orders`.

## What the stage does

Input, one Debezium event per row change in `shop.public.orders`. Output, one record per new order in `orders.enriched`:

```
key   1001
value {"order_id":1001,"customer_id":1,"tier":"gold","item":"kettle","qty":1,"total_cents":2250}
```

Four decisions, each from [[kafka-streams-basics]] and [[streams-state-and-windows]]:

- **Only new orders.** Creates (`c`) and snapshot reads (`r`) go on; updates, deletes and tombstones stop here. The worker fulfils an order once, when it is placed.
- **A global table of customers, joined by a key extractor.** The orders are keyed by order id, the customers by customer id. A `KTable` join needs both sides keyed the same and co-partitioned, so the orders would first be re-keyed by customer and sent through a repartition topic. A **`GlobalKTable`** is a full copy of the customers topic in every instance, so "the input data does not need to be co-partitioned", and a `KeyValueMapper` picks the customer key out of each order ([DSL](https://kafka.apache.org/44/streams/developer-guide/dsl-api/)). It suits a small, slowly changing table like customers.
- **A left join.** An order for a customer the table does not have (1005, customer 9) still goes on, with the tier `unknown` and no discount. An inner join would drop it silently, and a dropped order is worse than an undiscounted one.
- **Exactly-once.** `processing.guarantee=exactly_once_v2` writes each batch of output records and the input offsets in one transaction, so a crash in the middle never doubles an order in `orders.enriched` for a `read_committed` reader.

## The jars

Kafka's `libs` has everything the program needs, including Jackson, the JSON library Kafka's own JSON converter uses:

```console runnable
$ ls /opt/kafka/libs | grep -E '^(kafka-streams|kafka-clients|jackson-core|jackson-databind)-[0-9]'
jackson-core-2.21.7.jar
jackson-databind-2.21.7.jar
kafka-clients-4.4.0.jar
kafka-streams-4.4.0.jar
```

`-E` turns on extended regular expressions, so `(a|b)` means either; `-[0-9]` after the name keeps out `kafka-streams-examples` and the like. Kafka 4.4.0 ships Jackson 2.21.7.

## The program

```sh runnable
mkdir -p ~/lab/capstone/out
cat > ~/lab/capstone/Enrich.java <<'JAVA'
@include shared/Enrich.java
JAVA
```

From the top:

- **`static final ObjectMapper JSON`**: Jackson's parser and writer, made once and shared; an `ObjectMapper` is thread-safe once configured.
- **`parse(text)`** turns a value into a `JsonNode` tree, or `null` for a tombstone (a `null` value) or anything that is not JSON. Every other method goes through it, so one bad record cannot throw out of a lambda and stop the stream thread.
- **`isNewOrder(event)`** keeps events whose `op` is `c` or `r`. `path("op")` returns a "missing" node instead of `null` when a field is absent, so `asText()` gives `""` and the method answers `false`, never a `NullPointerException`.
- **`tierOf(customerEvent)`**: the customer's tier from the global table's value, which is the customer's latest Debezium event. `null` means no such customer; an event whose `after` is not an object is a delete (`after` is `null`). Both are `unknown`.
- **`enrich(orderEvent, customerEvent)`** reads the order's `after`, prices it in whole cents (quantity times price, then 90% for gold, with integer division rounding down) and builds the output with `createObjectNode()` and `put()`. `out.toString()` writes it as compact JSON, fields in the order they were put.

Then `main`:

- **`application.id`** `capstone-enrich`: the group id, the prefix of internal topics and of the transactional ids, and the state directory's name.
- **`default.key.serde`**, **`default.value.serde`**: strings. The program parses JSON itself, inside `enrich`, so it never needs a JSON serde.
- **`state.dir`**: `~/lab/capstone/state`, which the helper made a link to `/var/lib/klab/capstone/state`; the reset between lessons empties it.
- **`processing.guarantee`** `exactly_once_v2` (`StreamsConfig.EXACTLY_ONCE_V2`). It also lowers `commit.interval.ms` from 30,000 to 100 ms, so output becomes visible to `read_committed` readers ten times a second ([config](https://kafka.apache.org/44/streams/developer-guide/config-streams/)).
- **`builder.globalTable("shop.public.customers", Materialized.as(Stores.inMemoryKeyValueStore("customers")))`**: the global table, in a store named `customers` held in the JVM's heap. The default would be RocksDB, which keeps its data on disk and its caches in native memory outside the heap; for three customers, or a few thousand, memory is cheaper and simpler. A global table needs no changelog either way: its source topic is its changelog, and a restart reads it again from the start, which is also why the topic is compacted.
- **`builder.stream("shop.public.orders")`**: the order events, keyed `{"id":1001}`.
- **`.filter((key, event) -> isNewOrder(event))`**: only new orders.
- **`.leftJoin(customers, keyExtractor, joiner)`**: the stream-global table join. The extractor builds the customer's key from the order, `{"id":` and the `customer_id` and `}`, the exact string Debezium wrote as the customers topic's key. The joiner gets the order event and the customer's value, `null` when the table has no such key.
- **`.selectKey((key, order) -> ...order_id...)`**: the new key, the order id as text. It comes after the join on purpose: the DSL repartitions when "a grouping or a join" follows `selectKey`, and here only `to()` follows, which writes the records to the topic with their new keys and needs no repartition topic.
- **`.to("orders.enriched")`**: the output topic, created ahead in the first lesson. The default partitioner spreads the order ids over its three partitions.
- **`setStateListener`** prints each state change, so the log says when the program is `RUNNING`. **The shutdown hook** closes the application on SIGTERM, committing what it has done.

The file is written without a single `!`: the Run button types it into the terminal's interactive shell, which reads `!` in a typed line as history expansion, even inside a quoted heredoc. So the code tests `e == null` and returns early, where Java would usually say `e != null`.

## Compile and run

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/capstone/out ~/lab/capstone/Enrich.java

$ ls ~/lab/capstone/out
Enrich.class

$ nohup java -Xmx96m -cp "/opt/kafka/libs/*:$HOME/lab/capstone/out" Enrich >> ~/lab/capstone/enrich.log 2>&1 < /dev/null &

$ w=0; until grep -q 'state RUNNING' ~/lab/capstone/enrich.log || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done; cat ~/lab/capstone/enrich.log
state REBALANCING
state RUNNING
```

- **`javac -cp '/opt/kafka/libs/*' -d DIR FILE`**: compile against every jar in Kafka's `libs` (the quotes keep the `*` for Java), into `out`. It prints nothing when the code compiles. **`ls`** shows one class file: the lambdas become methods of `Enrich`, not classes of their own.
- **`nohup ... &`**: run in the background and keep running if the terminal goes away. **`>> ~/lab/capstone/enrich.log 2>&1`** appends both output streams to the log, so a restart adds to it rather than wiping it. **`< /dev/null`** gives it no input.
- **`-Xmx96m`**: a 96 MB heap, the stage's share of the node's memory.
- **The loop** waits until the log has `state RUNNING`, then prints the log. It gives up after 60 tries, so a program that never gets there cannot hang the lab.
- **`state REBALANCING`**, then **`state RUNNING`**: the application joined its group and got its one task (one input partition, one task). Before that, the global stream thread read `shop.public.customers` to its end into the store; the stream thread does not start until it has. These two lines are the whole log: the program prints only its state changes, and the Kafka libraries add nothing without a logging configuration.

## What it wrote

```console runnable
$ kcat -b localhost:9092 -C -t orders.enriched -e -q -f '%k %s\n' 2>/dev/null | sort
1001 {"order_id":1001,"customer_id":1,"tier":"gold","item":"kettle","qty":1,"total_cents":2250}
1002 {"order_id":1002,"customer_id":2,"tier":"standard","item":"mug","qty":4,"total_cents":2400}
1003 {"order_id":1003,"customer_id":3,"tier":"standard","item":"teapot","qty":1,"total_cents":1800}
1004 {"order_id":1004,"customer_id":1,"tier":"gold","item":"mug","qty":2,"total_cents":1080}
1005 {"order_id":1005,"customer_id":9,"tier":"unknown","item":"kettle","qty":1,"total_cents":2500}
```

Five orders in, five out:

- **1001** and **1004**, Ada's, are gold: 2500 becomes 2250, and two mugs at 600 become 1080.
- **1002** and **1003** are standard: full price.
- **1005** names customer 9, whom the table has never seen: `unknown`, full price, and still there, because of the left join.

`kcat` reads with `isolation.level=read_committed` by default (librdkafka's default, unlike the Java consumer's), so it sees only committed transactions, which is what every reader of this topic must do ([[transactions-and-exactly-once]]).

Where they went, and what else is in the partitions:

```console runnable
$ kcat -b localhost:9092 -C -t orders.enriched -e -q -f '%p %o %k\n' 2>/dev/null | sort -n
0 0 1001
0 1 1002
1 0 1003
1 1 1004
2 0 1005

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders.enriched
orders.enriched:0:3
orders.enriched:1:3
orders.enriched:2:2
```

`%p` is the partition and `%o` the offset: 1001 and 1002 are in partition 0, 1003 and 1004 in partition 1, 1005 in partition 2, each partition's records from offset 0 on. The end offsets are higher than the record counts: each transaction that wrote to a partition ends with a **commit marker** there, a control record that takes an offset and that no consumer ever sees ([[transactions-and-exactly-once]]). Here each partition has one marker after its records: partition 0 holds 1001 at offset 0, 1002 at 1 and the marker at 2, so its end offset is 3; partition 2 holds 1005 at 0 and the marker at 1, end offset 2. So on a transactional topic, end offsets do not count records. The capstone helper counts the enriched orders by reading them, for this reason.

The transactions come from one producer:

```console runnable
$ kafka-transactions.sh --bootstrap-server localhost:9092 list
TransactionalId                                       	Coordinator	ProducerId	TransactionState	
capstone-enrich-6bbe0d73-c5c6-4cee-aabf-a98c4281c997-1	1          	0         	CompleteCommit  	
```

Under `exactly_once_v2` each stream thread has one transactional producer, named after the application id, the instance's process id and the thread: `capstone-enrich`, then the process id (a UUID), then `-1` for the first and only stream thread. `Coordinator` is the broker that keeps this producer's transaction state, node 1, the only one; `ProducerId` the number the broker gave the producer. `CompleteCommit`: its last transaction is committed.

And the input side, a consumer group like any other:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group capstone-enrich 2>/dev/null | awk '{print $1, $2, $3, $4, $5, $6}'
     
GROUP TOPIC PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG
capstone-enrich shop.public.orders 0 5 5 0
```

`awk` keeps the first six columns. The tool prints an empty line before its table, and `awk` turns it into a line of five spaces, the separators between six empty fields. One row: `shop.public.orders`, all five events read and committed. There is no row for `shop.public.customers`: the global table is read by a separate consumer with no group, which always reads the whole topic.

No internal topics either:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -c '^capstone-enrich-'
0
```

A global table has no changelog, and `selectKey` before `to()` has no repartition topic. A `KTable` join would have added both.

## Updates do not pass

Change an existing order:

```console runnable
$ psql -d shop -c 'update orders set qty = 3 where id = 1002'
UPDATE 1

$ w=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic shop.public.orders | cut -d: -f3)" -ge 6 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t shop.public.orders -o -1 -e -q -f '%s\n' 2>/dev/null | jq -c '{op, after}'
{"op":"u","after":{"id":1002,"customer_id":2,"item":"mug","qty":3,"price_cents":600}}

$ kcat -b localhost:9092 -C -t orders.enriched -e -q -f '%s\n' 2>/dev/null | wc -l
5
```

`-o -1` starts one record before the end, so `kcat` prints the last event: an update, `op: "u"`. The filter stopped it; `orders.enriched` still has five orders. In a real shop an amended order would be its own event type with its own handling, not a silent second fulfilment.

## A join is as fresh as its table

Make Grace a gold customer, then place an order for her:

```console runnable
$ psql -d shop -c "update customers set tier = 'gold' where id = 2"
UPDATE 1

$ w=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic shop.public.customers | cut -d: -f3)" -ge 4 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ psql -d shop -c "insert into orders values (1008, 2, 'mug', 2, 600)"
INSERT 0 1

$ w=0; until kcat -b localhost:9092 -C -t orders.enriched -e -q -f '%k\n' 2>/dev/null | grep -qx 1008 || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done; kcat -b localhost:9092 -C -t orders.enriched -e -q -f '%k %s\n' 2>/dev/null | grep '^1008 '
1008 {"order_id":1008,"customer_id":2,"tier":"gold","item":"mug","qty":2,"total_cents":1080}
```

Gold: 1200 became 1080. The first loop waited until the customer's update was in `shop.public.customers` before the order was placed; both loops give up after 60 tries rather than hang. Without that wait, the two events race: they are in different topics, the global table is updated by its own thread, and the DSL docs note that a `GlobalKTable` has "no notion of time in contrast to a KTable", so Streams does not hold the order back until the table has caught up. An order placed in the same instant as an upgrade may be priced at the old tier. For a discount that is a business question (which tier applies, the one at the time of the order or the latest?); where the answer matters, put the tier into the order row when it is written, and the race is gone.

Leave `Enrich` running; the next lesson builds on it.

```mistakes
- **Joining a KTable without re-keying.** The orders are keyed by order id; a KTable join needs the customer id as key and co-partitioned topics. A GlobalKTable with a key extractor needs neither.
- **An inner join for enrichment.** Orders for unknown customers vanish without a trace. Use leftJoin and mark them.
- **selectKey before a join or a grouping.** It forces a repartition topic. Re-key after the join, right before to().
- **Counting records on a transactional topic by its end offsets.** Commit markers take offsets too. Read the records, with read_committed.
- **Reading exactly-once output with read_uncommitted.** The Java consumer's default; aborted attempts would show up as duplicates. kcat and librdkafka read committed by default.
- **Letting one bad value kill the stream thread.** Parse inside a method that returns null on failure, and filter.
- **Typing Java with ! into an interactive shell.** History expansion rewrites the line. Write the file another way, or avoid the character.
```

## Practice

```quiz
id: st-global
question: Why does Enrich join the orders to a GlobalKTable rather than a KTable?
options:
  - A GlobalKTable is faster for every table size
  - text: The orders are keyed by order id and the customers by customer id; a GlobalKTable needs no co-partitioning and takes a key extractor, so no re-keying or repartition topic is needed
    correct: true
  - KTables cannot read Debezium topics
  - GlobalKTables are exactly-once and KTables are not
explain: The price is a full copy of the customers in every instance, fine for a small table.
```

```quiz
id: st-left
question: Order 1005 names customer 9, who does not exist. What does Enrich write for it?
options:
  - Nothing; the join drops it
  - An error record
  - text: The order with tier unknown and no discount, because the join is a left join
    correct: true
  - The order with the tier of the previous customer
explain: An inner join would drop it.
```

```quiz
id: st-markers
question: orders.enriched holds five orders, but its end offsets add up to more than five. Why?
options:
  - Some orders were written twice
  - text: Each transaction leaves a commit marker in every partition it wrote to, and markers take offsets
    correct: true
  - Debezium writes tombstones into it
  - The share group writes acknowledgements into it
explain: Consumers never see the markers; read_committed readers see each order once.
```

```quiz
id: st-filter
question: An existing order's quantity is updated in PostgreSQL. What reaches orders.enriched?
options:
  - A second enriched record with the new quantity
  - A tombstone for the old record
  - text: Nothing; the filter passes only c and r events
    correct: true
  - The update replaces the old record in place
explain: The worker fulfils each order once, when it is placed.
```

```quiz
id: st-memory
question: Why is the global table kept in an in-memory store instead of the default RocksDB?
options:
  - In-memory stores survive restarts and RocksDB stores do not
  - text: The table is small, and RocksDB would add native memory outside the 96 MB heap on a node with little to spare; a global table is rebuilt from its topic at start either way
    correct: true
  - RocksDB cannot store JSON
  - GlobalKTables only support in-memory stores
explain: For a large table, RocksDB keeps the data on disk instead of in the heap.
```

```task
id: cap-enrich
title: Run the Streams stage
goal: |
  The pipeline runs up to the CDC stage, orders 1001 to 1005 are in `shop.public.orders`, and `~/lab/capstone/Enrich.java` is compiled into `~/lab/capstone/out`. Start `Enrich` in the background with a 96 MB heap, its output appended to `~/lab/capstone/enrich.log`, and wait until it is RUNNING. Then place order 1010: customer 1, a `teapot`, quantity 2, at 1800 cents.
setup: |
  mkdir -p /home/learner/lab/capstone
  cat > /home/learner/lab/capstone/capstone.sh <<'CAPSTONE'
  @include shared/capstone.sh
  CAPSTONE
  . /home/learner/lab/capstone/capstone.sh
  cap_upto orders
  cap_stop Enrich
  cap_build_enrich
hints:
  - "`nohup java -Xmx96m -cp \"/opt/kafka/libs/*:$HOME/lab/capstone/out\" Enrich >> ~/lab/capstone/enrich.log 2>&1 < /dev/null &`"
  - "Wait with a bounded loop on `grep -q 'state RUNNING' ~/lab/capstone/enrich.log`."
  - "`psql -d shop -c \"insert into orders values (...)\"` with the columns id, customer_id, item, qty, price_cents."
checks:
  - name: Enrich is running
    run: pgrep -fc 'capstone/[o]ut Enrich'
    expect: "1"
  - name: Order 1010 is enriched as gold, 3240 cents
    run: kcat -b localhost:9092 -C -t orders.enriched -e -q -f '%k %s\n' 2>/dev/null | grep '^1010 '
    expect: '1010 {"order_id":1010,"customer_id":1,"tier":"gold","item":"teapot","qty":2,"total_cents":3240}'
    within: 60
  - name: Every order in PostgreSQL is enriched exactly once
    run: o=$(psql -d shop -Atc 'select count(*) from orders'); e=$(kcat -b localhost:9092 -C -t orders.enriched -e -q -f '%k\n' 2>/dev/null | sort | uniq | wc -l); d=$(kcat -b localhost:9092 -C -t orders.enriched -e -q -f '%k\n' 2>/dev/null | sort | uniq -d | wc -l); [ "$o" = "$e" ] && [ "$d" = 0 ] && echo same
    expect: same
    within: 60
solution: |
  nohup java -Xmx96m -cp "/opt/kafka/libs/*:$HOME/lab/capstone/out" Enrich >> ~/lab/capstone/enrich.log 2>&1 < /dev/null &
  w=0; until grep -q 'state RUNNING' ~/lab/capstone/enrich.log || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  psql -d shop -c "insert into orders values (1010, 1, 'teapot', 2, 1800)"
```
