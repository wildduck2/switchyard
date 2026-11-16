---
id: design-and-data-model
title: Designing the pipeline
summary: "The capstone joins most of the course into one working system: orders written to PostgreSQL leave it through Debezium, a Kafka Streams program prices them with each customer's tier, a share-group worker fulfils each one once with retries and a dead-letter queue, and a sink connector writes the result out. This lesson draws the pipeline, picks the guarantee each hop gives and the module that taught it, sets the memory budget on one small node, and builds the data model: three tables and five topics."
minutes: 35
objectives:
  - Draw the order pipeline from PostgreSQL to the sink file and name the process and the topic at each hop
  - State the delivery guarantee of each hop and how the pipeline still fulfils each order once
  - Explain why the worker writes its result into a table with the order id as primary key
  - Choose each topic's partitions and settings, and say why the customers topic is compacted and the DLQ topic carries errors.deadletterqueue.group.enable
  - Fit the pipeline into a small node's memory, and say what runs at once
  - Create the tables and topics, and use the capstone helper that rebuilds the pipeline in later lessons
sources:
  - title: "Debezium 3.7: PostgreSQL connector"
    url: https://debezium.io/documentation/reference/3.7/connectors/postgresql.html
  - title: "Kafka 4.4 design: the share consumer, message delivery semantics"
    url: https://kafka.apache.org/44/design/design/
  - title: "Kafka Streams core concepts"
    url: https://kafka.apache.org/44/streams/core-concepts/
  - title: "Kafka Connect: user guide"
    url: https://kafka.apache.org/44/kafka-connect/user-guide/
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "KIP-1191: Dead-letter queues for share groups"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1191%3A+Dead-letter+queues+for+share+groups
---

## What you build

A shop takes orders into PostgreSQL, as shops do. Everything after the insert happens through Kafka:

```
 PostgreSQL shop                Kafka Connect (distributed)            Kafka node localhost:9092
 +---------------+   WAL slot   +----------------------------+
 | customers     | -----------> | capstone-cdc (Debezium)    | ---> shop.public.customers  (compacted)
 | orders        |  "capstone"  |                            | ---> shop.public.orders
 | fulfilments   |              |                            | ---> shop.public.fulfilments
 +---------------+              |                            |              |
        ^                       | capstone-sink (FileStream) | <------------+
        |                       +----------------------------+
        |                                      |
        |                                      v
        |                         ~/lab/capstone/fulfilled.txt
        |
        |   Worker (share group fulfil)        Enrich (Kafka Streams, exactly_once_v2)
        +-- insert ... on conflict  <--- orders.enriched <--- shop.public.orders
            do nothing                 |                       + shop.public.customers (global table)
                                       +-- rejected ---> dlq.orders
```

Read it as five hops:

1. **CDC in.** The Debezium connector `capstone-cdc` reads the database's write-ahead log through a replication slot and writes one event per row change: customers to `shop.public.customers`, orders to `shop.public.orders`. Nobody changes the application to send events; the database's own log is the source ([[change-data-capture]]).
2. **Streams in the middle.** `Enrich`, a Kafka Streams program, reads each new order, looks up the customer in a global table built from `shop.public.customers`, prices the order (gold customers get 10% off) and writes one plain JSON record per order to `orders.enriched`, keyed by the order id ([[kafka-streams-basics]], [[streams-state-and-windows]]).
3. **The worker.** `Worker`, a member of the share group `fulfil`, takes orders off `orders.enriched` one record at a time, fulfils each by inserting a row into the `fulfilments` table, and acknowledges it: ACCEPT when done, RELEASE when a retry may help, REJECT when nothing will. Rejected orders are copied by the broker to `dlq.orders` ([[share-groups]]).
4. **Back through CDC.** The `fulfilments` table is captured by the same connector into `shop.public.fulfilments`.
5. **The sink out.** `capstone-sink`, a FileStreamSink connector in the same Connect worker, writes every fulfilment event to `~/lab/capstone/fulfilled.txt` ([[kafka-connect]]).

The file stands in for whatever a real shop would feed: a warehouse system, a search index, a data lake. The lab's Connect has the FileStream connectors and Debezium's PostgreSQL source; there is no JDBC or S3 sink in it, and the last lesson says what changes when the sink is one.

```note Why the worker writes to the database, not to a topic
The worker could produce its result straight to a topic. It writes a row instead because a share group gives **at-least-once** delivery: a worker that crashes after its work and before its acknowledgement gets the same order again ([[share-groups]] showed that acknowledgements are not part of any transaction). An insert with the order id as primary key and `on conflict do nothing` makes the second attempt harmless: the order is fulfilled once however often it arrives. That is the idempotent consumer of [[consumer-patterns]], with the effect and the check in one statement. Capturing the table then publishes each fulfilment exactly as often as it happened, once, which is the transactional outbox of [[change-data-capture]] seen from the other side.
```

## The guarantee at each hop

No hop is exactly-once end to end, and the pipeline does not need it to be. What each gives, and what turns it into "each order fulfilled once":

| Hop | Process | Guarantee | What stops a duplicate from mattering |
| --- | --- | --- | --- |
| PostgreSQL to `shop.public.*` | Debezium on Connect | at-least-once: after a crash, events since the last offset commit come again | a clean stop commits first; downstream steps key on the order id |
| `shop.public.orders` to `orders.enriched` | Enrich | exactly-once (`exactly_once_v2`): output, store and input offsets commit in one transaction | readers use `read_committed`, so aborted attempts are invisible |
| `orders.enriched` to `fulfilments` | Worker, share group | at-least-once, per record | primary key on `order_id`, `on conflict do nothing` |
| `shop.public.fulfilments` to the file | FileStreamSink | at-least-once | a clean stop commits first; a real sink would upsert by key |

Debezium says it plainly: "Debezium provides at-least-once delivery guarantees" ([Debezium](https://debezium.io/documentation/reference/3.7/connectors/postgresql.html)). Kafka's own design page names the three choices, "At most once", "At least once" and "Exactly once – Each message is processed once and only once", and adds: "Exactly-once delivery for other destination systems generally requires cooperation with such systems" ([design](https://kafka.apache.org/44/design/design/)). The primary key is that cooperation.

## The data model

Three tables:

```sql
create table customers (id int primary key, name text not null, tier text not null);
create table orders (id int primary key, customer_id int not null, item text not null, qty int not null, price_cents int not null);
create table fulfilments (order_id int primary key, customer_id int not null, tier text not null, total_cents bigint not null, attempt int not null);
```

- **`customers`**: three people, with a `tier` of `gold` or `standard`. The tier decides the price.
- **`orders`**: what the shop writes. Money is in whole cents (`price_cents`), never a floating-point number. `customer_id` has no foreign key on purpose: order 1005 will name customer 9, who does not exist, so you can see what the enrichment does with a missing customer. `qty` has no check either: order 1007 will have a quantity of 0, the poison order that must end in the dead-letter queue and nowhere else.
- **`fulfilments`**: what the worker writes, one row per fulfilled order. **`order_id` is the primary key**, the line that makes the worker idempotent. `total_cents` is what was charged, after the discount, `attempt` the delivery on which the order was fulfilled.

Every captured table has a primary key, so every event has a key: `{"id":1001}` for an order, `{"order_id":1001}` for a fulfilment. Each row's changes land on one partition, in order ([[change-data-capture]]).

## The topics

Debezium would create its topics on first write with the broker's defaults, and a Streams program refuses to start while its input topic is missing (`MissingSourceTopicException`), so the pipeline creates all five ahead:

| Topic | Partitions | Settings | Why |
| --- | --- | --- | --- |
| `shop.public.customers` | 1 | `cleanup.policy=compact` | read as a table; compaction keeps the latest event per customer, and the tombstone after a delete removes them ([[compaction-and-tables]]) |
| `shop.public.orders` | 1 | defaults | Debezium writes it with one task, so more partitions would not make the source faster |
| `shop.public.fulfilments` | 1 | defaults | the same |
| `orders.enriched` | 3 | defaults | the worker's queue; keyed by order id, so a later consumer group that needs per-order order still has it, and three partitions leave room to spread the load ([[topic-design]]) |
| `dlq.orders` | 1 | `errors.deadletterqueue.group.enable=true` | the share group's dead-letter queue; the broker refuses to write dead letters to a topic without this setting ([[share-groups]]) |

A share group does not need partitions to scale: several workers can share one partition. Three partitions on `orders.enriched` are for the topic's other possible readers, not for the worker.

The names follow two schemes: Debezium's `<topic.prefix>.<schema>.<table>` for the CDC topics, and `<entity>.<what happened>` for the pipeline's own. Both contain dots, which is why `kafka-topics.sh` prints its warning about periods and underscores: keep to one of the two in a cluster, and these names use no underscores.

## What runs at once

The node is small, and everything runs on it. The budget, with the heaps the course uses:

| Process | Heap | Where it comes from |
| --- | --- | --- |
| Kafka node (broker and controller) | 256 MB | the default node, always on |
| Kafka Connect, distributed, with Debezium and the FileStreamSink | 192 MB | `klab connect distributed` |
| Enrich (Kafka Streams) | 96 MB | `java -Xmx96m`; the customers table is in memory, not RocksDB |
| Worker (share consumer and JDBC) | 64 MB | `java -Xmx64m` |
| PostgreSQL 18 | shared buffers 128 MB by default | the `kafka-cdc` add-on |

A JVM uses more than its heap (code, threads, buffers), so the four JVMs and PostgreSQL come to roughly 1.1 GB of resident memory together.

Two consequences for the lessons:

- **One Kafka node, not a cluster.** A three-node cluster alone takes about as much memory as all of this ([[a-three-node-cluster]]), so the failure drill in the last lesson stops Connect and the worker, not a broker. Broker failures were [[a-three-node-cluster]]'s drill.
- **One Connect worker for both connectors**, and **no console share consumer as the worker.** The console tools start a JVM with a 256 MB heap each; the worker is a small Java program with 64 MB. Commands that only read a topic use `kcat`, a C program, wherever they can.

## Building the model

Create the tables, then the three customers:

```console runnable
$ mkdir -p ~/lab/capstone

$ psql -d shop -c 'create table customers (id int primary key, name text not null, tier text not null)' -c 'create table orders (id int primary key, customer_id int not null, item text not null, qty int not null, price_cents int not null)' -c 'create table fulfilments (order_id int primary key, customer_id int not null, tier text not null, total_cents bigint not null, attempt int not null)'
CREATE TABLE
CREATE TABLE
CREATE TABLE

$ psql -d shop -c "insert into customers values (1, 'Ada', 'gold'), (2, 'Grace', 'standard'), (3, 'Linus', 'standard')"
INSERT 0 3
```

`psql -d shop` connects to the `shop` database as the learner, through the local socket, with no password; each `-c` runs one statement and prints its command tag. `INSERT 0 3`: the `0` is a leftover field (an object id that is always 0 now), the `3` the rows inserted.

Then the topics:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop.public.customers --partitions 1 --config cleanup.policy=compact
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic shop.public.customers.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop.public.orders --partitions 1
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic shop.public.orders.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop.public.fulfilments --partitions 1
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic shop.public.fulfilments.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders.enriched --partitions 3
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic orders.enriched.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic dlq.orders --partitions 1 --config errors.deadletterqueue.group.enable=true
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic dlq.orders.
```

- **`--partitions N`**: the topic's partition count. There is no `--replication-factor`: the one node's default, 1, is all it can have.
- **`--config cleanup.policy=compact`**: a topic config at creation. Compaction runs on closed segments, so the topic keeps at least the latest event per key, never fewer ([[compaction-and-tables]]).
- **`--config errors.deadletterqueue.group.enable=true`**: the topic config of KIP-1191 that lets a share group's dead letters in. It is a 4.4 setting; an older broker rejects it as unknown.
- **The `WARNING`** is printed for every name with a period or an underscore, as above.

Check what was made:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -v '^__'
dlq.orders
orders.enriched
shop.public.customers
shop.public.fulfilments
shop.public.orders

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name shop.public.customers --describe
Dynamic configs for topic shop.public.customers are:
  cleanup.policy=compact sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:cleanup.policy=compact, DEFAULT_CONFIG:log.cleanup.policy=delete}
```

`grep -v '^__'` drops Kafka's internal topics, whose names start with two underscores, so the list shows only the five you made. `--describe` on one topic prints a header, `Dynamic configs for topic shop.public.customers are:`, then one line for each setting made on the topic itself: the value, `sensitive=false` (not a password, so the value is shown), and its **synonyms**, every place the value could come from, the one that wins first. Here that is the dynamic topic config `cleanup.policy=compact`, over the broker default `log.cleanup.policy=delete`.

## The helper for later lessons

Each lesson starts from a reset node: no tables, no topics, an empty `~/lab`. So each later lesson begins by rebuilding the pipeline up to where it left off, with a helper script, `capstone.sh`, that does exactly what the lessons do by hand. Its functions:

| Function | Does |
| --- | --- |
| `cap_model` | this lesson: the tables, the customers, the five topics |
| `cap_connect`, `cap_cdc` | the next lesson: Connect in distributed mode, the Debezium connector, its snapshot |
| `cap_orders` | orders 1001 to 1005 |
| `cap_streams` | the third lesson: `Enrich` compiled and running |
| `cap_worker`, `cap_sink` | the fourth: the share group's settings, `Worker` running, the sink connector |
| `cap_problem_orders` | orders 1006 and 1007, the retried one and the poison one |
| `cap_upto STAGE` | all of the above in order, up to `model`, `cdc`, `orders`, `streams`, `worker`, `sink` or `all` |
| `cap_status` | one count per stage, the drill's dashboard |

Every function is safe to run twice: it creates a table with `if not exists`, inserts with `on conflict do nothing`, registers a connector only if Connect does not have it, starts a program only if it is not running, and then waits, at most 90 seconds per wait, until its stage has done its work. The files the running pipeline keeps writing, `enrich.log`, `worker.log`, the sink's `fulfilled.txt` and the Streams `state` folder, live in `/var/lib/klab/capstone`; `~/lab/capstone` holds links to them under those names, so every path in the lessons works as written, and the reset between lessons empties both places. A later lesson's first block writes the script to `~/lab/capstone/capstone.sh`, sources it with `.`, and runs `cap_upto` for the stages before it. You can also run it now:

```sh runnable
cat > ~/lab/capstone/capstone.sh <<'CAPSTONE'
@include shared/capstone.sh
CAPSTONE
. ~/lab/capstone/capstone.sh
cap_upto model
```

`cap_upto model` finds the tables, the customers and the topics already there and leaves them as they are; all it adds is the links in `~/lab/capstone`. That is the point: the helper gets a reset node to a lesson's starting line, and leaves a node that is already there alone.

```mistakes
- **Letting Debezium and the broker create the topics.** They get the broker's defaults: one partition, no compaction, and no `errors.deadletterqueue.group.enable` for the DLQ. Create them ahead.
- **Expecting exactly-once from end to end.** CDC, the share group and the sink are at-least-once. Make the effects idempotent by key instead.
- **Making the worker's effect a plain insert or a produce.** A redelivered order is then fulfilled twice. Put the order id in a primary key and let the second insert do nothing.
- **Storing money as a float.** Use integer cents, as `price_cents` and `total_cents` do.
- **Mixing periods and underscores in topic names.** Their metric names can collide; keep to one.
- **Sizing the lab like production.** One node, small heaps and replication factor 1 are what a 2 GB machine allows; a real pipeline runs three brokers and more workers.
```

## Practice

```quiz
id: dm-idempotent
question: Why does the worker fulfil an order by inserting into fulfilments with the order id as primary key and on conflict do nothing?
options:
  - Because share groups deliver each record exactly once and the key is only for lookups
  - text: Because a share group delivers at least once, and the second insert of the same order then does nothing
    correct: true
  - Because Debezium cannot capture tables without a primary key
  - Because Kafka Streams needs a primary key for its global table
explain: Redeliveries after a crash or a lock expiry are harmless when the effect is keyed by the order id.
```

```quiz
id: dm-eos-hop
question: Which hop of the pipeline is exactly-once by Kafka's own mechanism?
options:
  - PostgreSQL to the CDC topics, through Debezium
  - text: shop.public.orders to orders.enriched, through Kafka Streams with exactly_once_v2
    correct: true
  - orders.enriched to the fulfilments table, through the share group
  - shop.public.fulfilments to the file, through the FileStreamSink
explain: Streams commits its output and input offsets in one Kafka transaction. Kafka-to-Kafka is where exactly-once applies.
```

```quiz
id: dm-compact
question: Why is shop.public.customers created with cleanup.policy=compact?
options:
  - So that Debezium writes it faster
  - text: Because it is read as a table, and compaction keeps the latest event per customer key for as long as the topic exists
    correct: true
  - Because compacted topics allow more partitions
  - Because the share group requires compacted topics
explain: A table built from a deleting topic would lose customers whose last change is older than the retention time.
```

```quiz
id: dm-dlq-topic
question: What happens to the share group's dead letters if dlq.orders lacks errors.deadletterqueue.group.enable=true?
options:
  - The broker sets it on the first write
  - The worker gets an error on REJECT
  - text: The broker refuses to write them there; the records are archived without a copy and only the broker log says so
    correct: true
  - They go to __consumer_offsets instead
explain: KIP-1191 makes the DLQ topic opt in, and a failed DLQ write does not stop the group.
```

```quiz
id: dm-drill
question: Why does this capstone's failure drill stop Connect and the worker rather than a broker?
options:
  - Because a single broker cannot be stopped
  - text: Because the pipeline runs on one node to fit in memory, and stopping the only broker would stop everything; broker failures need a cluster
    correct: true
  - Because Kafka brokers never fail
  - Because Connect holds the data
explain: The cluster drills belong to the three-node cluster module, which runs alone in the node's memory.
```

```task
id: cap-model
title: Build the data model
goal: |
  Create the capstone's data model, as in the lesson: in the database `shop`, the tables `customers` (id, name, tier), `orders` (id, customer_id, item, qty, price_cents) and `fulfilments` (order_id, customer_id, tier, total_cents, attempt), each with its first column as primary key; the customers 1 Ada gold, 2 Grace standard and 3 Linus standard; and the topics `shop.public.customers` (1 partition, compacted), `shop.public.orders` (1), `shop.public.fulfilments` (1), `orders.enriched` (3) and `dlq.orders` (1, open to share-group dead letters).
setup: |
  mkdir -p /home/learner/lab/capstone
hints:
  - "The `create table` statements are in the lesson; `psql -d shop -c '...'` runs one."
  - "`--config cleanup.policy=compact` and `--config errors.deadletterqueue.group.enable=true` go on `kafka-topics.sh --create`."
checks:
  - name: The three tables have their columns, in order
    run: psql -d shop -Atc "select table_name || '.' || column_name from information_schema.columns where table_schema = 'public' and table_name in ('customers', 'orders', 'fulfilments') order by table_name, ordinal_position" | paste -sd' ' -
    expect: customers.id customers.name customers.tier fulfilments.order_id fulfilments.customer_id fulfilments.tier fulfilments.total_cents fulfilments.attempt orders.id orders.customer_id orders.item orders.qty orders.price_cents
  - name: Each table has a primary key
    run: psql -d shop -Atc "select count(*) from information_schema.table_constraints where table_schema = 'public' and constraint_type = 'PRIMARY KEY' and table_name in ('customers', 'orders', 'fulfilments')"
    expect: "3"
  - name: The three customers are there
    run: psql -d shop -Atc "select id || ' ' || name || ' ' || tier from customers order by id"
    expect: |
      1 Ada gold
      2 Grace standard
      3 Linus standard
  - name: The five topics have their partition counts
    run: for t in shop.public.customers shop.public.orders shop.public.fulfilments orders.enriched dlq.orders; do echo "$t $(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic $t 2>/dev/null | grep -c .)"; done
    expect: |
      shop.public.customers 1
      shop.public.orders 1
      shop.public.fulfilments 1
      orders.enriched 3
      dlq.orders 1
  - name: The customers topic is compacted and the DLQ topic takes dead letters
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name shop.public.customers --describe | grep -o 'cleanup.policy=compact' | head -n 1; kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name dlq.orders --describe | grep -o 'errors.deadletterqueue.group.enable=true' | head -n 1
    expect: |
      cleanup.policy=compact
      errors.deadletterqueue.group.enable=true
solution: |
  psql -d shop -c 'create table customers (id int primary key, name text not null, tier text not null)' -c 'create table orders (id int primary key, customer_id int not null, item text not null, qty int not null, price_cents int not null)' -c 'create table fulfilments (order_id int primary key, customer_id int not null, tier text not null, total_cents bigint not null, attempt int not null)'
  psql -d shop -c "insert into customers values (1, 'Ada', 'gold'), (2, 'Grace', 'standard'), (3, 'Linus', 'standard')"
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop.public.customers --partitions 1 --config cleanup.policy=compact
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop.public.orders --partitions 1
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop.public.fulfilments --partitions 1
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders.enriched --partitions 3
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic dlq.orders --partitions 1 --config errors.deadletterqueue.group.enable=true
```
