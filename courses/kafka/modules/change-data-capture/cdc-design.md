---
id: cdc-design
title: Designing a CDC pipeline
summary: "The connector runs; now the decisions that make a CDC pipeline right for its consumers: which snapshot mode, and how to snapshot again later; what order consumers can rely on, and what they cannot; what deletes become on a compacted topic; whether exactly-once source support is worth turning on; and which columns must never reach Kafka. Then how the same job is done without Kafka or without Debezium: Debezium Server, PostgreSQL's own logical replication, AWS DMS, Google Datastream and the managed connectors."
minutes: 40
objectives:
  - Choose between the snapshot modes initial, no_data, when_needed, initial_only and always, and say what an incremental snapshot is for
  - State the order a CDC topic keeps (per key, in commit order) and what it does not (across tables, transactions)
  - Read transaction metadata with provide.transaction.metadata
  - Put a CDC topic on cleanup.policy=compact so tombstones remove deleted rows
  - Say what exactly-once source support needs in Connect and in Debezium, and its caveats
  - Keep private columns out of the topics with column.exclude.list and column masking
  - Compare Debezium on Kafka with Debezium Server, PostgreSQL logical replication, AWS DMS, Google Datastream and Confluent's managed CDC connector
sources:
  - title: "Debezium 3.7: PostgreSQL connector"
    url: https://debezium.io/documentation/reference/3.7/connectors/postgresql.html
  - title: "Debezium 3.7: signalling (incremental snapshots)"
    url: https://debezium.io/documentation/reference/3.7/configuration/signalling.html
  - title: "Debezium 3.7: exactly-once delivery"
    url: https://debezium.io/documentation/reference/3.7/configuration/eos.html
  - title: "Kafka Connect: user guide"
    url: https://kafka.apache.org/44/kafka-connect/user-guide/
  - title: "Debezium 3.7: Debezium Server"
    url: https://debezium.io/documentation/reference/3.7/operations/debezium-server.html
  - title: "PostgreSQL 18: logical replication"
    url: https://www.postgresql.org/docs/18/logical-replication.html
  - title: "AWS DMS: creating tasks for ongoing replication (CDC)"
    url: https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Task.CDC.html
  - title: "AWS DMS: Kinesis Data Streams as a target"
    url: https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Target.Kinesis.html
  - title: "Google Cloud Datastream overview"
    url: https://docs.cloud.google.com/datastream/docs/overview
  - title: "Confluent Cloud: PostgreSQL CDC Source V2 (Debezium) connector (vendor docs)"
    url: https://docs.confluent.io/cloud/current/connectors/cc-postgresql-cdc-source-v2-debezium/cc-postgresql-cdc-source-v2-debezium.html
  - title: "Pulsar IO: Debezium source connector"
    url: https://pulsar.apache.org/docs/next/io-cdc-debezium/
resources:
  - title: "Debezium 3.7: outbox event router"
    url: https://debezium.io/documentation/reference/3.7/transformations/outbox-event-router.html
    kind: reference
    note: Every router option, including the predicates for applying it to the outbox only.
---

## Snapshot modes

The first time a connector starts, it has to decide what to do about the rows that already exist. `snapshot.mode`:

| Mode | What it does | When |
| --- | --- | --- |
| `initial` (default) | snapshot only when no offsets are recorded, then stream | most pipelines: the topic must hold every row |
| `no_data` | never snapshot; stream from the stored LSN, or from when the slot was created | consumers want only changes from now on, or the data was loaded another way |
| `when_needed` | snapshot when there are no offsets *or* the recorded LSN is no longer on the server | pipelines that should repair themselves after a lost slot |
| `initial_only` | snapshot, then stop without streaming | a one-off copy |
| `always` | snapshot on every start | small reference tables, rarely anything else |
| `configuration_based`, `custom` | decided by further `snapshot.mode.configuration.based.*` settings, or a plugin of your own | special cases |

The docs warn about `no_data`: use it only when all the relevant changes are still in the WAL, since anything before the slot is not captured.

A snapshot is a long, consistent read. On a large table it takes hours, and the slot does not advance meanwhile, so WAL piles up as in the last lesson. And later, when a table is added to `table.include.list` or a topic is lost, a snapshot of only that table is needed while the others keep streaming. That is an **incremental snapshot**: the connector reads the table in chunks (`incremental.snapshot.chunk.size`, 1,024 rows by default) interleaved with streaming, and can be paused and resumed. You ask for it with a **signal**, a row in a table the connector watches ([signalling](https://debezium.io/documentation/reference/3.7/configuration/signalling.html)):

```
create table debezium_signal (id varchar(42) primary key, type varchar(32) not null, data varchar(2048) null);
"signal.data.collection": "public.debezium_signal"
insert into debezium_signal values ('snap-1', 'execute-snapshot', '{"data-collections": ["public.customers"], "type": "incremental"}');
```

That is a template. The connector must see the inserts into the signal table, and it adds that table to its own filter: "If you use the table.include.list property, you do not need to include the signaling data collection in it", so a `filtered` publication picks it up as well. The events of an incremental snapshot are `op` `r` with `source.snapshot` `incremental`. Signals can also come from a Kafka topic: "By default, Debezium provides the following channels: source and kafka", and the source channel, the table, is the one enabled by default.

## Order

What a CDC topic promises, and what it does not:

- **Per row, in commit order.** All events of one row have the same key, the primary key, so they go to one partition, and a partition keeps order. With one partition per table, as the broker's auto-created topics have here, the whole table is in commit order.
- **Not across tables.** Each table has its own topic. A transaction that inserts an order and its lines produces records on two topics, and a consumer reading both can see the lines first.
- **Not as transactions.** Kafka gets the events one by one; a consumer cannot tell where one database transaction ended unless it is told.

For the last two, `provide.transaction.metadata=true` adds a `transaction` block to each event and a topic `<prefix>.transaction` with a `BEGIN` and an `END` record per transaction, the `END` carrying how many events each table got. A consumer can buffer until it has them all. The outbox of the last lesson is the other answer: design one event that carries what the transaction meant.

## A demo: users, compacted, without secrets

A users table holds what must not leave the database: a password hash, and email addresses that only some consumers may see.

```console runnable
$ psql -d shop -c 'create table users (id int primary key, name text, email text, password_hash text)' -c "insert into users values (1, 'Ada', 'ada@example.com', '\$2b\$12\$Kq3...'), (2, 'Grace', 'grace@example.com', '\$2b\$12\$Zr8...')"
CREATE TABLE
INSERT 0 2
```

The `\$` keeps the shell from reading `$2b` as a variable inside the double quotes.

The topic, created ahead with compaction, so that the broker eventually keeps only the latest event per user and drops deleted ones:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop.public.users --partitions 3 --config cleanup.policy=compact
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic shop.public.users.
```

The `WARNING` is printed for any topic name with a period or an underscore; Debezium's names always have periods, and nothing here collides. Three partitions: events are spread by key, and each user's events stay on one. The connector:

```sh runnable
mkdir -p ~/lab/cdc
cat > ~/lab/cdc/users.json <<'EOF'
{
  "connector.class": "io.debezium.connector.postgresql.PostgresConnector",
  "database.hostname": "localhost",
  "database.port": "5432",
  "database.user": "learner",
  "database.password": "learner",
  "database.dbname": "shop",
  "topic.prefix": "shop",
  "plugin.name": "pgoutput",
  "slot.name": "shop_users",
  "publication.name": "shop_users",
  "publication.autocreate.mode": "filtered",
  "table.include.list": "public.users",
  "column.exclude.list": "public.users.password_hash",
  "column.mask.with.8.chars": "public.users.email",
  "provide.transaction.metadata": "true",
  "key.converter": "org.apache.kafka.connect.json.JsonConverter",
  "key.converter.schemas.enable": "false",
  "value.converter": "org.apache.kafka.connect.json.JsonConverter",
  "value.converter.schemas.enable": "false"
}
EOF
```

- **`column.exclude.list`**: regular expressions matched against `schema.table.column`; matching columns are left out of every event. Its opposite is `column.include.list`; use one.
- **`column.mask.with.8.chars`**: the number is part of the name. The listed columns are replaced with that many asterisks. `column.mask.hash.v2.SHA-256.with.salt.<salt>` instead replaces them with a salted hash, a pseudonym that is the same for the same value, so consumers can still join on it; and `column.truncate.to.<n>.chars` shortens long text.
- **`provide.transaction.metadata`**: as above.

```console runnable
$ klab connect standalone
Connect (standalone) up: http://localhost:8083

$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/users/config --data @/home/learner/lab/cdc/users.json
201

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shop.public.users --from-beginning --max-messages 2 --timeout-ms 60000 2>/dev/null | jq -c '{op, after}'
{"op":"r","after":{"id":2,"name":"Grace","email":"********"}}
{"op":"r","after":{"id":1,"name":"Ada","email":"********"}}

$ psql -d shop -c "update users set name = 'Ada L.' where id = 1" -c 'delete from users where id = 2'
UPDATE 1
DELETE 1

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shop.public.users --from-beginning --max-messages 5 --timeout-ms 60000 --formatter-property print.partition=true --formatter-property print.key=true 2>/dev/null | cut -f1,2,3 | while IFS="$(printf '\t')" read -r p k v; do printf '%s %s ' "$p" "$k"; echo "$v" | jq -c 'if . == null then "TOMBSTONE" else {op, after, tx: .transaction.id} end'; done
Partition:1 {"id":2} {"op":"r","after":{"id":2,"name":"Grace","email":"********"},"tx":null}
Partition:1 {"id":2} {"op":"d","after":null,"tx":"1189:850523248"}
Partition:1 {"id":2} "TOMBSTONE"
Partition:0 {"id":1} {"op":"r","after":{"id":1,"name":"Ada","email":"********"},"tx":null}
Partition:0 {"id":1} {"op":"u","after":{"id":1,"name":"Ada L.","email":"********"},"tx":"1188:850523088"}
```

Five records, as asked. The first read, `--max-messages 2`, is what made this safe: it returned only once both snapshot reads were in the topic, so the slot existed before the `update` and the `delete` ran, and both were streamed as changes. Run them straight after the `PUT` instead, while the connector is still creating its publication and its slot and taking its snapshot, and the snapshot reads the table as they left it, user 1 already renamed and user 2 already gone, with no `u` or `d` event at all: changes made before the slot exists are in no change stream. That is why the task below says to wait for the snapshot before changing anything.

What the five records show:

- **`print.partition=true`** prints each record's partition first: user 2's three records are on partition 1 and user 1's two on partition 0, and every later event for a user goes to the same partition. The consumer read partition 1 before partition 0, so the lines are grouped by partition, not in the order the changes happened (the update ran before the delete). Each user's own lines are in order: the snapshot read `r`, then the change.
- **The delete is two records**: the `d` event, with `after` `null`, and the tombstone, a record with user 2's key and no value, which the `jq` filter prints as `"TOMBSTONE"`. The next section is about them.
- **No `password_hash`**, and **`email`** is eight asterisks: the values never left PostgreSQL, so no consumer, log or backup of the topic can leak them.
- **`tx`**: `null` on the two snapshot reads, which belong to no transaction. The update and the delete carry an `id` in the form `txID:LSN`, the PostgreSQL transaction id and the LSN of the operation. They are two transactions, `1188` and `1189`, because psql runs each `-c` in a transaction of its own. A streamed change's `transaction` block also holds its place in the transaction, `total_order` and `data_collection_order`.

The transactions themselves:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shop.transaction --from-beginning --max-messages 4 --timeout-ms 30000 2>/dev/null | jq -c '{status, id, event_count, data_collections}'
{"status":"BEGIN","id":"1188:850523088","event_count":null,"data_collections":null}
{"status":"END","id":"1188:850523248","event_count":1,"data_collections":[{"data_collection":"public.users","event_count":1}]}
{"status":"BEGIN","id":"1189:850523248","event_count":null,"data_collections":null}
{"status":"END","id":"1189:850523360","event_count":1,"data_collections":[{"data_collection":"public.users","event_count":1}]}
```

Four records, a `BEGIN` and an `END` for each of the two transactions. A `BEGIN` has the same `id` as the change it opens; the `END` has the same transaction id with a later LSN, so a consumer matches the records of one transaction by the part before the colon. An `END` says how many events the transaction produced, in all (`event_count`) and per table (`data_collections`), so a consumer knows when it has seen all of one: one each here, on `public.users`. The delete's tombstone is not counted. The snapshot wrote no transaction records, so the first record on the topic is the update's `BEGIN` ("Metadata for transactions that occur before you deploy the connector is not available").

## Deletes and compaction

On a compacted topic such as `shop.public.users`, a delete that the connector streams is two records: the `d` event, with `before` for consumers that want to know, and the tombstone, as user 2 showed above on partition 1. Compaction keeps the last record per key, so for a deleted user it keeps the tombstone, and after `delete.retention.ms` (a day by default) it removes that too ([[compaction-and-tables]]). The topic converges to one record per row that exists: a table, rebuilt by any new consumer that reads from the beginning, at a size that does not grow with history.

That only works if tombstones are written (`tombstones.on.delete=true`, the default) and the topic is compacted. A topic with the default `cleanup.policy=delete` keeps everything for `retention.ms` and then drops old events whatever they are, so a consumer rebuilding state from it, after a week, misses rows that have not changed in a week. Create CDC topics ahead with the policy you mean, as here, or let Connect create them with `topic.creation.default.*` settings on the connector.

## Exactly-once sources

[[kafka-connect]] described Connect's exactly-once source support (KIP-618): the worker writes a source task's records and its offsets in one Kafka transaction, so after a crash the task resumes exactly where its committed records end, and nothing is sent twice. For Debezium it needs ([exactly-once delivery](https://debezium.io/documentation/reference/3.7/configuration/eos.html)):

- a **distributed** worker, Kafka 3.3 or newer, with **`exactly.once.source.support=enabled`** on every worker (`preparing` during a rolling upgrade);
- **`exactly.once.support=required`** in the connector's config, and `transaction.boundary=poll`, the default;
- consumers that read with `isolation.level=read_committed` ([[transactions-and-exactly-once]]).

PostgreSQL is among the Debezium connectors that support it. Debezium's own page is careful about it: by default "Debezium provides at-least-once delivery guarantees", "Debezium does not implement an internal deduplication layer", and "there is no in-depth study which would analyse correctness of Kafka Connect exactly-once delivery", pointing to the Jepsen reports and open Kafka issues that [[transactions-and-exactly-once]] discussed. The klab worker does not enable it. In practice, consumers keyed by the primary key that upsert, or that skip events with an `lsn` they have seen, are idempotent anyway, and that is the safer design with or without it.

## Privacy

A CDC pipeline copies a database somewhere else, so it copies the database's obligations too:

- **Capture less.** `table.include.list` and `column.exclude.list` decide what leaves; masking and hashing what it looks like. A column excluded at the source cannot leak from a topic, a dead-letter queue, a log or a backup.
- **Deletes must propagate.** A user's right to erasure means the delete must reach every copy. With compacted topics and tombstones, the topic itself forgets the row after `delete.retention.ms`; on a topic with time retention, the old events stay until they expire.
- **`before` images and `REPLICA IDENTITY FULL`** put old values in every update event; an email changed for privacy reasons is then in the topic twice.
- **The connector's role** reads every captured table; give it only `REPLICATION` and `SELECT` on those. Adding a table to a publication takes ownership of the table, so with such a role a database owner creates the publication ahead and the connector runs with `publication.autocreate.mode=disabled`; Debezium's docs say that "in general, it is best to manually create publications for the tables that you want to capture". This lab's role owns the tables, which is why `filtered` works here.

Stop the worker:

```console runnable
$ klab stop
stopped
```

```mistakes
- **Letting the broker auto-create CDC topics with the default delete policy, then rebuilding state from them.** Rows that have not changed within retention.ms are gone. Create compacted topics ahead.
- **Expecting a consumer of several CDC topics to see a transaction at once.** Order is per key; use transaction metadata or an outbox event.
- **Using snapshot.mode=no_data on a database with history you need.** Only changes after the slot are captured.
- **Masking a column in a consumer.** The value already sits in the topic; exclude or mask it at the source.
- **Turning on exactly-once source support and dropping idempotence downstream.** Debezium itself calls its correctness unstudied; consumers should deduplicate anyway.
```

## How others do it

Change data capture is a database problem more than a broker problem, so the comparison is less "which broker" than "what reads the log, and where does it write". Debezium on Kafka Connect is one combination; the others below either replace Kafka, replace Debezium, or replace both. Product claims are from each one's documentation; Confluent's is vendor documentation about its managed service.

| Option | Reads the log with | Writes to | Runs as | Notes |
| --- | --- | --- | --- | --- |
| Debezium on Kafka Connect | pgoutput slot, per connector | Kafka topics, one per table | Connect workers | this module; offsets in Connect, outbox router, signals |
| Debezium Server | the same Debezium connectors | Kinesis, Pub/Sub, Pulsar, Event Hubs, Redis Streams, NATS JetStream, RabbitMQ streams, HTTP, Kafka and more | one standalone process | "without requiring Apache Kafka"; offsets in a file or a store such as Redis |
| Pulsar IO Debezium source | Debezium, embedded | Pulsar topics | Pulsar's connector framework | offsets (and, for MySQL, the database history) in Pulsar topics |
| PostgreSQL logical replication | pgoutput slot | another PostgreSQL | built into PostgreSQL | publications and subscriptions; tables to tables, no events |
| AWS DMS | a logical slot with `test_decoding` | other databases, Kinesis Data Streams, Kafka/MSK, S3 | managed replication instances | full load plus CDC; "does not provide real-time replication" |
| Google Datastream | the source's log | BigQuery, Cloud Storage | serverless | Cloud SQL, Spanner and others through Dataflow templates |
| Confluent Cloud PostgreSQL CDC Source V2 | Debezium, pgoutput only | Confluent Cloud Kafka | managed connector | one task; exactly-once in streaming only |
| RabbitMQ, NATS JetStream, Redis Streams, Kinesis, SQS, Pub/Sub | none of their own | | | they receive CDC events from one of the above |

What the rows say:

- **Debezium Server** "streams change events from a source database directly to messaging and storage systems without requiring Apache Kafka" ([Debezium Server](https://debezium.io/documentation/reference/3.7/operations/debezium-server.html)). It runs the same connectors with the same event format, configured in `config/application.properties` with `debezium.source.*` and `debezium.sink.*` keys; `debezium.sink.type=redis` writes each event to a Redis stream, and `debezium.source.offset.storage=io.debezium.storage.redis.offset.RedisOffsetBackingStore` keeps the offsets in Redis too. It has no Connect cluster, so no task rebalancing: it is one process per source, and its high availability is your process manager's.
- **Pulsar** runs Debezium inside Pulsar IO, with a `.nar` package per database, and keeps the connector's state in Pulsar: `offset.storage.topic` holds "the last committed offsets that the connector successfully completes" ([Pulsar IO](https://pulsar.apache.org/docs/next/io-cdc-debezium/)).
- **PostgreSQL logical replication** is what pgoutput was made for: "a publish and subscribe model with one or more subscribers subscribing to one or more publications on a publisher node", which "takes a snapshot of the table's data on the publisher database and copies it to the subscriber" ([logical replication](https://www.postgresql.org/docs/18/logical-replication.html)). If the destination is another PostgreSQL, for a version upgrade or a read model, it needs no Kafka and no Debezium. It produces no events for anything else.
- **AWS DMS** captures changes "by collecting changes to the database logs using the database engine's native API"; for PostgreSQL it "sets up logical replication slots and uses the test_decoding plugin". Its tasks are "Full load plus CDC" or "CDC only", and its docs say plainly that "AWS DMS CDC does not provide real-time replication" and that there are "no SLAs for CDC latency" ([DMS CDC](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Task.CDC.html)). Into Kinesis it writes JSON records with an `Operation` of `load`, `insert`, `update` or `delete`, partitioned by table, primary key or transaction, and "Kinesis Data Streams don't support deduplication" ([DMS to Kinesis](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Target.Kinesis.html)). Like Debezium, it gets full before images from PostgreSQL only with `REPLICA IDENTITY FULL`; otherwise "PostgreSQL provides only data for columns that are part of the primary key".
- **Google Datastream** is "a serverless change data capture (CDC) and replication service" from PostgreSQL, MySQL, Oracle, SQL Server, MongoDB and others, writing directly to BigQuery and Cloud Storage ([Datastream](https://docs.cloud.google.com/datastream/docs/overview)). It is a pipeline into analytics, not an event stream for services.
- **Confluent Cloud's PostgreSQL CDC Source V2 (Debezium)** is Debezium run for you: initial snapshot, pgoutput only, a topic per table named `<topic.prefix>.<schemaName>.<tableName>`, one task, and exactly-once only for new connectors and only while streaming, not during snapshots ([Confluent docs](https://docs.confluent.io/cloud/current/connectors/cc-postgresql-cdc-source-v2-debezium/cc-postgresql-cdc-source-v2-debezium.html), vendor source). Its docs repeat this module's warnings: a long snapshot holds WAL, and a slot serves one connector at a time.
- **RabbitMQ, NATS JetStream, Redis Streams and the cloud queues** have no CDC of their own: none reads a database's log. They are destinations, fed by Debezium Server, DMS or an application. The outbox pattern works with any of them through Debezium Server; what they then give consumers (ordering per key, replay, compaction) is what [[kafka-connect]] and this course's comparison modules discuss.

When you would pick each, for this problem:

- **Debezium on Kafka Connect** when Kafka is the backbone: many tables, many consumers, replay, compacted topics as tables, the outbox router, and Connect's scaling and offsets.
- **Debezium Server** when the events should land in Kinesis, Pub/Sub, Pulsar, Redis Streams or NATS and there is no Kafka to run.
- **PostgreSQL logical replication** when both ends are PostgreSQL.
- **AWS DMS** for migrations and replication into AWS stores, where minutes of latency are acceptable.
- **Google Datastream** for loading operational databases into BigQuery.
- **A managed Debezium connector** (Confluent Cloud, or the Kafka services of the clouds) when you want this module's pipeline without operating Connect, and accept its limits.

## Practice

```quiz
id: cd-when-needed
question: A connector's slot was invalidated while it was down, so its recorded LSN is gone. Which snapshot.mode makes it take a new snapshot on its own when it restarts?
options:
  - initial
  - no_data
  - text: when_needed
    correct: true
  - initial_only
explain: when_needed snapshots when there are no offsets or the recorded LSN is no longer on the server.
```

```quiz
id: cd-incremental
question: A table is added to a running connector's table.include.list. How do you get its existing rows without snapshotting every table again?
options:
  - Restart the connector with snapshot.mode=always
  - text: Send an execute-snapshot signal for that table, an incremental snapshot interleaved with streaming
    correct: true
  - Delete the connector's offsets
  - Run pg_logical_slot_get_changes on its slot
explain: The signal is a row in the signal table, or a record on the signal topic.
```

```quiz
id: cd-order
question: A transaction inserts an order and three order lines. One connector captures both tables, into shop.public.orders and shop.public.order_lines. What may a consumer of both see?
options:
  - Always the order first, then the lines
  - text: The lines before the order, since order holds per key within a topic, not across topics
    correct: true
  - All four as one record
  - Nothing until the transaction's END record
explain: provide.transaction.metadata or an outbox event lets a consumer handle the transaction as a unit.
```

```quiz
id: cd-compact
question: Why create a CDC topic with cleanup.policy=compact?
options:
  - It makes the connector faster
  - text: The broker keeps the latest event per key and, with tombstones, drops deleted rows, so the topic converges to the table
    correct: true
  - Debezium refuses topics with the delete policy
  - It enables exactly-once delivery
explain: With the delete policy, rows unchanged for retention.ms disappear from the topic.
```

```quiz
id: cd-eos
question: What does exactly-once source support need for a Debezium connector? Choose all that apply.
options:
  - text: A distributed Connect worker with exactly.once.source.support=enabled
    correct: true
  - text: exactly.once.support=required in the connector's config
    correct: true
  - text: Consumers reading with isolation.level=read_committed
    correct: true
  - REPLICA IDENTITY FULL on every table
explain: Standalone workers do not support it; Debezium's own docs still describe its correctness as unstudied.
```

```quiz
id: cd-privacy
question: Where should a password hash column be removed from a CDC pipeline?
options:
  - In each consumer, before storing the event
  - In a stream processor between the CDC topic and the consumers
  - text: At the source, with column.exclude.list, so it never reaches a topic
    correct: true
  - With a topic ACL
explain: Anything that reaches a topic can leak from it, its backups and its dead-letter queues.
```

```quiz
id: cd-server
question: A team runs no Kafka and wants PostgreSQL changes in Amazon Kinesis Data Streams in Debezium's event format. What fits?
options:
  - PostgreSQL logical replication
  - text: Debezium Server with its Kinesis sink
    correct: true
  - Google Datastream
  - RabbitMQ's CDC plugin
explain: Debezium Server runs the same connectors and writes to Kinesis, Pub/Sub, Pulsar, Redis Streams and others without Kafka. RabbitMQ has no CDC of its own.
```

```task
id: cd-users
title: Users without their secrets, on a compacted topic
goal: |
  `shop` has a table `users (id, name, email, password_hash)` with three users, and klab's standalone Connect is running. Capture it with a Debezium connector named `users`, topic prefix `priv`, slot and publication `priv_users`, plain JSON keys and values, so that no event ever carries `password_hash`. Its topic, `priv.public.users`, must use `cleanup.policy=compact`. Then delete the user with id 3.
setup: |
  @include shared/cdc.sh
  fresh_connect standalone
  drop_slot priv_users
  sql 'drop publication if exists priv_users'
  drop_topic priv.public.users
  sql 'drop table if exists users'
  sql "create table users (id int primary key, name text, email text, password_hash text); insert into users values (1, 'Ada', 'ada@example.com', 'h1'), (2, 'Grace', 'grace@example.com', 'h2'), (3, 'Linus', 'linus@example.com', 'h3')"
  mkdir -p /home/learner/lab/cdc
hints:
  - "Create the topic before the connector writes to it: `kafka-topics.sh --create ... --config cleanup.policy=compact`."
  - "`column.exclude.list` takes `schema.table.column`."
  - "Wait for the three snapshot reads before deleting, or the delete may happen before the snapshot."
checks:
  - name: The connector and its task are running
    run: curl -s localhost:8083/connectors/users/status | jq -r '.connector.state, .tasks[].state'
    expect: |
      RUNNING
      RUNNING
    within: 60
  - name: priv.public.users is compacted
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name priv.public.users --describe 2>/dev/null | awk '$1 ~ /^cleanup[.]policy=/ {print $1}'
    expect: cleanup.policy=compact
  - name: The topic holds three snapshot reads, the delete of user 3 and its tombstone
    run: kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic priv.public.users --from-beginning --max-messages 5 --timeout-ms 8000 --command-property allow.auto.create.topics=false 2>/dev/null | jq -r 'if . == null then "tombstone" else .op end' | sort | paste -sd' ' -
    expect: d r r r tombstone
    within: 60
  - name: No event carries password_hash, and the emails are there
    run: kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic priv.public.users --from-beginning --max-messages 5 --timeout-ms 8000 --command-property allow.auto.create.topics=false 2>/dev/null | jq -r 'select(. != null and .op == "r") | "\(.after | has("password_hash")) \(.after.email)"' | sort
    expect: |
      false ada@example.com
      false grace@example.com
      false linus@example.com
    within: 60
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic priv.public.users --partitions 1 --config cleanup.policy=compact
  curl -s -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/users/config --data '{"connector.class":"io.debezium.connector.postgresql.PostgresConnector","database.hostname":"localhost","database.port":"5432","database.user":"learner","database.password":"learner","database.dbname":"shop","topic.prefix":"priv","plugin.name":"pgoutput","slot.name":"priv_users","publication.name":"priv_users","publication.autocreate.mode":"filtered","table.include.list":"public.users","column.exclude.list":"public.users.password_hash","key.converter":"org.apache.kafka.connect.json.JsonConverter","key.converter.schemas.enable":"false","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false"}' >/dev/null
  i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic priv.public.users 2>/dev/null | cut -d: -f3)" = 3 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
  psql -d shop -c 'delete from users where id = 3'
```
