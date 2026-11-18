---
id: the-debezium-connector
title: Debezium's PostgreSQL connector
summary: "Debezium is a set of Kafka Connect source connectors that do what the last lesson did by hand, for real: hold a replication slot, read pgoutput, take a consistent snapshot of the tables first, and turn each row change into a record with the row before, the row after, where it came from and what happened. This lesson registers the connector with curl on klab's Connect, explains every setting it needs, and reads the snapshot, the create, update and delete events, the tombstones and the full before images of REPLICA IDENTITY FULL."
minutes: 45
objectives:
  - Find the Debezium PostgreSQL connector in a Connect worker's plugins
  - Register it with PUT /connectors/{name}/config, and explain database.*, topic.prefix, plugin.name, slot.name, publication.name, publication.autocreate.mode and table.include.list
  - Override the converters per connector to get plain JSON
  - Read the initial snapshot and say what op r and source.snapshot mean
  - Read the key and the value envelope of an event (before, after, source, transaction, op, ts_ms) and the c, u and d operations
  - Explain the tombstone after a delete, and get full before images with REPLICA IDENTITY FULL
sources:
  - title: "Debezium 3.7: PostgreSQL connector"
    url: https://debezium.io/documentation/reference/3.7/connectors/postgresql.html
  - title: "Kafka Connect: user guide, REST API"
    url: https://kafka.apache.org/44/kafka-connect/user-guide/
  - title: "PostgreSQL 18: pg_replication_slots"
    url: https://www.postgresql.org/docs/18/view-pg-replication-slots.html
resources:
  - title: "Debezium releases"
    url: https://debezium.io/releases/
    kind: reference
    note: Which Debezium version supports which Kafka, Java and PostgreSQL versions.
  - title: "Debezium tutorial"
    url: https://debezium.io/documentation/reference/stable/tutorial.html
    kind: guide
    note: The project's own walk-through, on MySQL in containers, with the same event structure.
---

## What Debezium is

[Debezium](https://debezium.io/documentation/reference/3.7/connectors/postgresql.html) is an open-source (Apache 2.0) set of CDC connectors for Kafka Connect: PostgreSQL, MySQL and MariaDB, MongoDB, SQL Server, Oracle, Db2 and others. Each reads its database's change log, as the last lesson did with `test_decoding`, and does the parts that are hard to get right:

- it creates and holds a **replication slot**, so no change is lost while it is down;
- it takes a **snapshot** of the tables first, so the topic starts with the rows that existed, not only the changes after it started;
- it turns each change into a **record with a fixed structure**, the same for every table and every database;
- it stores its position, an LSN, as the **source offset** that [[kafka-connect]] keeps for it, and resumes from there.

The PostgreSQL connector reads through **pgoutput**, the plugin built into PostgreSQL since version 10 (it can also use `decoderbufs`, a plugin you would have to install, and that is still its default; this lab sets `pgoutput` every time). One connector reads one database and runs one task: a slot is read by one process at a time, so the work cannot be split.

The lab has Debezium 3.7.1 under `/opt/kafka-plugins`, which klab's worker puts on its `plugin.path`:

```console runnable
$ ls /opt/kafka-plugins/debezium-connector-postgres | grep -E '^(debezium|postgresql)'
debezium-api-3.7.1.Final.jar
debezium-config-3.7.1.Final.jar
debezium-connect-plugins-3.7.1.Final.jar
debezium-connector-common-3.7.1.Final.jar
debezium-connector-postgres-3.7.1.Final.jar
debezium-openlineage-api-3.7.1.Final.jar
debezium-util-3.7.1.Final.jar
postgresql-42.7.13.jar

$ klab connect standalone
Connect (standalone) up: http://localhost:8083

$ curl -s localhost:8083/connector-plugins | jq -r '.[] | select(.class | test("debezium")) | "\(.class) \(.type) \(.version)"'
io.debezium.connector.postgresql.PostgresConnector source 3.7.1.Final
```

The folder is one plugin, with its own class loader, as [[kafka-connect]] explained: Debezium's jars, its PostgreSQL JDBC driver (`postgresql-42.7.13.jar`), and the libraries they need, which the `grep` leaves out. `jq`'s `select(.class | test("debezium"))` keeps the entries whose class matches, and the string with `\(...)` prints three fields. `GET /connector-plugins` lists connectors only, so the one line is the connector. The outbox event router used later in this module is a transform in the same folder, in `debezium-connect-plugins-3.7.1.Final.jar`.

## A table to capture

```console runnable
$ psql -d shop -c 'create table customers (id int primary key, name text, email text)' -c "insert into customers values (1, 'Ada', 'ada@example.com'), (2, 'Grace', 'grace@example.com')"
CREATE TABLE
INSERT 0 2
```

Two rows exist before the connector does. A connector that only streamed changes would never tell anyone about them; the snapshot will.

## Registering the connector

The configuration, in a file so it can be read and reused:

```sh runnable
mkdir -p ~/lab/cdc
cat > ~/lab/cdc/customers.json <<'EOF'
{
  "connector.class": "io.debezium.connector.postgresql.PostgresConnector",
  "database.hostname": "localhost",
  "database.port": "5432",
  "database.user": "learner",
  "database.password": "learner",
  "database.dbname": "shop",
  "topic.prefix": "shop",
  "plugin.name": "pgoutput",
  "slot.name": "shop_customers",
  "publication.name": "shop_customers",
  "publication.autocreate.mode": "filtered",
  "table.include.list": "public.customers",
  "key.converter": "org.apache.kafka.connect.json.JsonConverter",
  "key.converter.schemas.enable": "false",
  "value.converter": "org.apache.kafka.connect.json.JsonConverter",
  "value.converter.schemas.enable": "false"
}
EOF
```

The `<<'EOF'` heredoc writes everything up to the `EOF` line into the file, and the quotes around `EOF` stop the shell from touching anything inside. Each setting, from the [connector's property list](https://debezium.io/documentation/reference/3.7/connectors/postgresql.html):

- **`connector.class`**: `io.debezium.connector.postgresql.PostgresConnector`.
- **`database.hostname`**, **`database.port`**, **`database.user`**, **`database.password`**, **`database.dbname`**: where to connect and as whom. Debezium connects over TCP twice: a normal JDBC connection for the snapshot and metadata, and a replication connection for the slot. Both use the password; the role needs `REPLICATION` and `LOGIN`. A real deployment keeps the password out of the config with a config provider, as [[kafka-connect]] showed.
- **`topic.prefix`**: names this database's events, and every topic: changes to `public.customers` go to **`shop.public.customers`**, "*topicPrefix.schemaName.tableName*". It is also the source partition the offsets are stored under, so it must be unique per connector and must not change once events have been written.
- **`plugin.name`**: `pgoutput`. Leave it out and the connector tries `decoderbufs`, which this PostgreSQL does not have.
- **`slot.name`**: the slot to create or reuse, `debezium` by default. "When deploying multiple connector instances, each must use a unique slot name": a slot streams to one process at a time, so a second connector on the same slot fails while the first holds it, and if the two take turns, each confirms changes the other never sees.
- **`publication.name`**: the publication pgoutput reads, `dbz_publication` by default.
- **`publication.autocreate.mode`**: what to do when that publication does not exist. The default, `all_tables`, creates one `FOR ALL TABLES`, which the last lesson showed only a superuser may do. **`filtered`** creates (and later updates) one for the tables that `table.include.list` selects, which the owner of the tables may do. `disabled` never creates one and fails if it is missing, for a database team that manages publications itself; `no_tables` creates an empty one, for a connector that captures only logical decoding messages. Debezium also leaves the operations in `skipped.operations` (truncates, by default) out of a publication it creates.
- **`table.include.list`**: comma-separated regular expressions matched against the whole `schema.table` name. Unset means every table. `table.exclude.list` is the opposite; use one or the other.
- **`key.converter`**, **`value.converter`** and their **`.schemas.enable`**: the worker's default is `JsonConverter` with schemas on, which wraps every key and value in `{"schema": ..., "payload": ...}`, several kilobytes of schema per event. Turned off here per connector, so the events are plain JSON and readable. In production you would rather use a schema registry ([[serialization-and-schemas]]).

Note what is not there: `tasks.max` (the connector always runs one task), and any topic settings (the topics are created by the broker on first write, with `num.partitions=1`, since `auto.create.topics.enable` is on by default; the last lesson of this module creates one ahead).

Register it with `PUT /connectors/customers/config`, the create-or-replace call of [[kafka-connect]]:

```console runnable
$ curl -s -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/customers/config --data @/home/learner/lab/cdc/customers.json | jq -c '{name, type}'
{"name":"customers","type":"source"}

$ for i in $(seq 30); do s=$(curl -s localhost:8083/connectors/customers/status | jq -r '[.connector.state, .tasks[].state] | join(" ")'); [ "$s" = "RUNNING RUNNING" ] && break; sleep 1; done; echo "$s"
RUNNING RUNNING
```

`--data @file` sends the file's content as the body; the path is written out in full because `~` is not expanded after `@`. The reply is the connector's config and its tasks; `jq -c '{name, type}'` keeps two fields. The loop asks for the connector's and the task's states once a second and stops when both are `RUNNING`; it gives up after 30 tries, so a connector that never starts cannot hang the terminal, and then prints the last state it saw.

If the state is `FAILED`, the reason is in the status's `trace` field (`curl -s localhost:8083/connectors/customers/status | jq -r '.tasks[0].trace'`) and in `/var/lib/klab/connect/logs/connect.log`. The usual causes: a wrong password, a missing `REPLICATION` attribute, `wal_level` not `logical`, or `publication.autocreate.mode` left at `all_tables`, which on this lab fails with "must be superuser to create FOR ALL TABLES publication".

## What it created

In PostgreSQL, a slot that is now in use, and a publication of the one table:

```console runnable
$ psql -d shop -c 'select slot_name, plugin, active from pg_replication_slots'
   slot_name    |  plugin  | active 
----------------+----------+--------
 shop_customers | pgoutput | t
(1 row)

$ psql -d shop -Atc 'select pubname, tablename from pg_publication_tables'
shop_customers|customers
```

`active` is `t` now: the connector's task holds a replication connection to the slot and streams from it. In Kafka, the topic:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list
shop.public.customers
```

It is the only topic. A standalone worker keeps its offsets in a file, so there are no `connect-*` topics, and no consumer has run yet on this node, so `__consumer_offsets` does not exist either.

## The snapshot

When a connector starts with no offsets, the default `snapshot.mode`, `initial`, reads every captured table first. The docs list the steps: open a transaction (at the `snapshot.isolation.mode` level, `serializable` by default), read the current position in the log, scan the tables, emitting a read event for each row, commit, and record that the snapshot is done in the offsets. Streaming then starts from the position read in step 2, which "ensures that the connector does not miss any updates" committed while the snapshot ran.

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shop.public.customers --from-beginning --max-messages 2 --timeout-ms 30000 2>/dev/null | jq -c '{op, before, after, snapshot: .source.snapshot}'
{"op":"r","before":null,"after":{"id":1,"name":"Ada","email":"ada@example.com"},"snapshot":"first"}
{"op":"r","before":null,"after":{"id":2,"name":"Grace","email":"grace@example.com"},"snapshot":"last"}
```

- **`--max-messages 2 --timeout-ms 30000`**: stop after two records, or after 30 seconds without one, whichever comes first. `2>/dev/null` hides the consumer's log lines on standard error. Among them is the notice `The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out.`, which every console consumer prints first: it is not an error, only a reminder that the console consumer still uses the classic group protocol unless told otherwise ([[rebalancing]] covers KIP-848). When `--timeout-ms` rather than `--max-messages` ends a read, the consumer also logs `ERROR Error processing message, terminating consumer process` with a `TimeoutException` and the number of messages it processed; that is how it ends a bounded read, not a failure.
- **`op: "r"`**: a *read*, an event from the snapshot, not from a change. Consumers that only care about the current state treat it like an insert.
- **`before: null`**, **`after`**: a read has no previous state; `after` is the row.
- **`source.snapshot`**: whether the event came from the snapshot, with markers for its first and last record, `first` and `last` here; `false` for streamed changes.

## The anatomy of an event

The whole of the first record, key and value. `--formatter-property print.key=true` prints the key, then a tab, then the value, and `print.value=false` leaves the value out, so the first command prints only the key; the second prints only the value, laid out by `jq`:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shop.public.customers --from-beginning --max-messages 1 --timeout-ms 30000 --formatter-property print.key=true --formatter-property print.value=false 2>/dev/null
{"id":1}

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shop.public.customers --from-beginning --max-messages 1 --timeout-ms 30000 2>/dev/null | jq
{
  "before": null,
  "after": {
    "id": 1,
    "name": "Ada",
    "email": "ada@example.com"
  },
  "source": {
    "version": "3.7.1.Final",
    "connector": "postgresql",
    "name": "shop",
    "ts_ms": 1794714167232,
    "snapshot": "first",
    "db": "shop",
    "sequence": "[null,\"632955328\"]",
    "ts_us": 1794714167232029,
    "ts_ns": 1794714167232029000,
    "schema": "public",
    "table": "customers",
    "txId": 1064,
    "lsn": 632955328,
    "xmin": null,
    "origin": null,
    "origin_lsn": null
  },
  "transaction": null,
  "op": "r",
  "ts_ms": 1794714167350,
  "ts_us": 1794714167350837,
  "ts_ns": 1794714167350837294
}
```

The times, `txId` and `lsn` will differ on your machine.

**The key** is the row's primary key, as a JSON object: `{"id":1}`. Every change to the same row has the same key, so it lands on the same partition and stays in order, and log compaction can keep the latest per row ([[compaction-and-tables]]). A table without a primary key gives events with a null key, unless `message.key.columns` names columns to key by.

**The value** is Debezium's envelope:

- **`before`**: the row before the change, or `null`.
- **`after`**: the row after the change, or `null` for a delete.
- **`source`**: where the change came from.
  - `version`, `connector`, `name`: the Debezium version, the connector type, and the `topic.prefix`.
  - `ts_ms` (with `ts_us` and `ts_ns`, the same instant in finer units): when the change was made in the database, its commit time. For a snapshot read, when the row was read.
  - `snapshot`: as above.
  - `db`, `schema`, `table`: the database, schema and table of the row.
  - `txId`: the PostgreSQL transaction id, the `xid` of the last lesson.
  - `lsn`: the change's position in the WAL, as a number. `0/19A2B30` in PostgreSQL's notation is `0x19A2B30`.
  - `sequence`: a string holding a JSON array of two LSNs, the last committed one and the current one, for ordering events when the same LSN is seen twice after a restart. "Either value may be null"; in a snapshot read the first one is.
  - `xmin`: only filled when the connector is set to track it (`xmin.fetch.interval.ms`, off by default); `null` here.
  - `origin`, `origin_lsn`: the replication origin of the transaction and its LSN there, filled only for changes that PostgreSQL's own logical replication applied from another server; `null` for changes made on this one.
- **`transaction`**: `null` unless `provide.transaction.metadata` is on (the last lesson).
- **`op`**: what happened: `c` create, `u` update, `d` delete, `r` read (snapshot), `t` truncate, `m` a logical decoding message.
- **`ts_ms`**, **`ts_us`**, **`ts_ns`** (top level): when *Debezium processed* the event. The difference between it and `source.ts_ms` is the capture lag.

## Changes

Now some real changes, the same as in the last lesson:

```console runnable
$ psql -d shop -c "insert into customers values (3, 'Linus', 'linus@example.com')" -c "update customers set email = 'ada@example.org' where id = 1" -c 'delete from customers where id = 2'
INSERT 0 1
UPDATE 1
DELETE 1

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shop.public.customers --from-beginning --max-messages 6 --timeout-ms 30000 --formatter-property print.key=true 2>/dev/null | cut -f1,2 | while IFS="$(printf '\t')" read -r k v; do printf '%s ' "$k"; echo "$v" | jq -c 'if . == null then "TOMBSTONE" else {op, before, after} end'; done
{"id":1} {"op":"r","before":null,"after":{"id":1,"name":"Ada","email":"ada@example.com"}}
{"id":2} {"op":"r","before":null,"after":{"id":2,"name":"Grace","email":"grace@example.com"}}
{"id":3} {"op":"c","before":null,"after":{"id":3,"name":"Linus","email":"linus@example.com"}}
{"id":1} {"op":"u","before":null,"after":{"id":1,"name":"Ada","email":"ada@example.org"}}
{"id":2} {"op":"d","before":{"id":2,"name":null,"email":null},"after":null}
{"id":2} "TOMBSTONE"
```

The pipeline splits each line at the tab, prints the key, and gives the value to `jq`. The console consumer prints a null value as the word `null`, which `jq` reads as JSON null and turns into `TOMBSTONE`. Line by line:

- **`c`**, a create: `before` null, `after` the new row.
- **`u`**, an update: `after` the new row, and **`before` null**. The table's replica identity is `DEFAULT`, so the log carried no old values, exactly as `test_decoding` showed. Consumers that need to know what changed cannot tell from this event alone.
- **`d`**, a delete: `after` null, and `before` holds only the key; the other columns are null because the log had nothing else.
- **A tombstone**: a record with the same key, `{"id":2}`, and a null value. Debezium writes one after every delete (`tombstones.on.delete` is `true` by default) for [[compaction-and-tables]]: on a compacted topic it lets the broker remove every record for that key, eventually the tombstone too. A consumer that parses every value as JSON must expect nulls.

The rows come in commit order, with the snapshot first, all on one partition. With more partitions they would be spread by key, and order would hold per row.

## REPLICA IDENTITY FULL

For a complete `before`, set the table's replica identity to `FULL`, as in the last lesson:

```console runnable
$ psql -d shop -c 'alter table customers replica identity full'
ALTER TABLE

$ psql -d shop -c "update customers set name = 'Ada L.' where id = 1" -c 'delete from customers where id = 3'
UPDATE 1
DELETE 1

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shop.public.customers --from-beginning --max-messages 9 --timeout-ms 30000 2>/dev/null | tail -n 3 | jq -c 'if . == null then "TOMBSTONE" else {op, before, after} end'
{"op":"u","before":{"id":1,"name":"Ada","email":"ada@example.org"},"after":{"id":1,"name":"Ada L.","email":"ada@example.org"}}
{"op":"d","before":{"id":3,"name":"Linus","email":"linus@example.com"},"after":null}
"TOMBSTONE"
```

Now the update says the name went from `Ada` to `Ada L.`, and the delete says what was deleted. The cost is in PostgreSQL: every update and delete writes the whole old row to the WAL, which matters on wide, busy tables. Debezium's `replica.identity.autoset.values` can set the identity of captured tables for you, for example `public.customers:FULL`.

`FULL` also matters for values PostgreSQL stores out of line (TOAST, large text and bytea). With `DEFAULT`, an update that does not touch such a column carries no value for it, and Debezium puts a placeholder (`__debezium_unavailable_value`, the `unavailable.value.placeholder` setting) in `after`. A consumer that writes `after` straight into another store would overwrite real text with the placeholder.

Stop the worker when you are done:

```console runnable
$ klab stop
stopped
```

The slot stays, inactive, holding WAL from where the connector stopped. A reset of the lab drops it; on a real system, the third lesson's cleanup does.

```mistakes
- **Leaving publication.autocreate.mode at all_tables with a non-superuser role.** The connector fails to create the publication. Use filtered, or have a superuser create it.
- **Leaving plugin.name out.** The default is decoderbufs, which a stock PostgreSQL does not have.
- **Giving two connectors the same slot.name.** The second fails while the first holds the slot, and if they take turns, each consumes changes the other never sees.
- **Parsing every value as JSON.** Deletes are followed by tombstones with a null value.
- **Expecting before on updates with REPLICA IDENTITY DEFAULT.** It is null; set FULL on tables whose consumers need old values.
- **Changing topic.prefix on a running pipeline.** It renames every topic and the offsets' source partition, so the connector starts over with a new snapshot.
```

## Practice

```quiz
id: dc-topic
question: A connector has topic.prefix=erp and captures the table sales.invoices. Which topic do its events go to?
options:
  - invoices
  - erp.invoices
  - text: erp.sales.invoices
    correct: true
  - sales.invoices.erp
explain: The default is topicPrefix.schemaName.tableName.
```

```quiz
id: dc-autocreate
question: The connector connects as a role that owns the captured tables but is not a superuser. Which publication.autocreate.mode lets it create its publication?
options:
  - all_tables, the default
  - disabled
  - text: filtered
    correct: true
  - no_tables, because it then adds the tables
explain: filtered creates a publication of the included tables, which the tables' owner may do; FOR ALL TABLES needs a superuser.
```

```quiz
id: dc-op-r
question: What does op r mean in a Debezium event?
options:
  - A row was replaced by an update
  - text: The row was read during a snapshot
    correct: true
  - The event was replayed after a restart
  - A row was restored from a backup
explain: c, u and d are changes; r comes from snapshots only.
```

```quiz
id: dc-two-times
question: Which field says when the change was committed in the database, and which says when Debezium processed it?
options:
  - text: source.ts_ms for the database, the top-level ts_ms for Debezium
    correct: true
  - The top-level ts_ms for the database, source.ts_ms for Debezium
  - Both are the commit time
  - source.lsn for the database, ts_ms for Debezium
explain: The difference between them is the capture lag.
```

```quiz
id: dc-tombstone
question: After a d event for key {"id":2}, Debezium writes another record with the same key. What is it, and why?
options:
  - A duplicate of the delete, for at-least-once delivery
  - text: A tombstone, a null value, so that log compaction can remove every record for that key
    correct: true
  - A heartbeat for the slot
  - The row's last snapshot read
explain: tombstones.on.delete is true by default.
```

```quiz
id: dc-before
question: A table has REPLICA IDENTITY DEFAULT and a primary key. What is in before for an update that does not change the key?
options:
  - The whole old row
  - Only the primary key
  - text: 'null'
    correct: true
  - The columns that changed
explain: The log carries no old values for such an update; REPLICA IDENTITY FULL would put the whole old row there.
```

```quiz
id: dc-one-task
question: Why does a Debezium PostgreSQL connector run a single task whatever tasks.max says?
options:
  - Debezium is not thread-safe
  - text: It reads one replication slot, and a slot is read by one process at a time
    correct: true
  - Connect allows one task per source connector
  - pgoutput supports one table per slot
explain: To spread the load you run several connectors, each with its own slot and tables.
```

```task
id: dc-products
title: Capture the products table
goal: |
  The table `products` in `shop` holds three products, and klab's standalone Connect is running. Register a Debezium PostgreSQL connector named `products` that captures `public.products` only, with the topic prefix `inv`, through `pgoutput`, with a slot and a publication both named `inv_products`, and plain JSON keys and values (no schemas). When the three snapshot events are in the topic, change the price of product 2 to 450.
setup: |
  @include shared/cdc.sh
  fresh_connect standalone
  drop_slot inv_products
  sql 'drop publication if exists inv_products'
  drop_topic inv.public.products
  sql 'drop table if exists products'
  sql "create table products (id int primary key, name text, price_cents int); insert into products values (1, 'kettle', 2500), (2, 'teapot', 1800), (3, 'mug', 600)"
  mkdir -p /home/learner/lab/cdc
hints:
  - "Start from the lesson's `customers.json`: change `topic.prefix`, `slot.name`, `publication.name` and `table.include.list`."
  - "`publication.autocreate.mode` must be `filtered`, and `plugin.name` must be `pgoutput`."
  - "`kafka-console-consumer.sh ... --from-beginning --max-messages 3 --timeout-ms 30000` waits for the snapshot."
checks:
  - name: The connector and its task are running
    run: curl -s localhost:8083/connectors/products/status | jq -r '.connector.state, .tasks[].state'
    expect: |
      RUNNING
      RUNNING
    within: 60
  - name: The topic holds three snapshot reads, then one update
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic inv.public.products --from-beginning --max-messages 4 --timeout-ms 8000 2>/dev/null | jq -r '.op' | paste -sd' ' -
    expect: r r r u
    within: 60
  - name: The update sets product 2 to 450
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic inv.public.products --from-beginning --max-messages 4 --timeout-ms 8000 2>/dev/null | jq -c 'select(.op == "u") | .after'
    expect: '{"id":2,"name":"teapot","price_cents":450}'
    within: 60
  - name: The slot inv_products uses pgoutput
    run: psql -d shop -Atc "select plugin from pg_replication_slots where slot_name = 'inv_products'"
    expect: pgoutput
solution: |
  curl -s -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/products/config --data '{"connector.class":"io.debezium.connector.postgresql.PostgresConnector","database.hostname":"localhost","database.port":"5432","database.user":"learner","database.password":"learner","database.dbname":"shop","topic.prefix":"inv","plugin.name":"pgoutput","slot.name":"inv_products","publication.name":"inv_products","publication.autocreate.mode":"filtered","table.include.list":"public.products","key.converter":"org.apache.kafka.connect.json.JsonConverter","key.converter.schemas.enable":"false","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false"}' >/dev/null
  i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic inv.public.products 2>/dev/null | cut -d: -f3)" = 3 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
  psql -d shop -c 'update products set price_cents = 450 where id = 2'
```

```task
id: dc-full-delete
title: Know what was deleted
goal: |
  The connector `people` captures `public.people` into `crm.public.people` and is running. Make its delete events carry the whole deleted row, then delete the person with id 2.
setup: |
  @include shared/cdc.sh
  fresh_connect standalone
  drop_slot crm_people
  sql 'drop publication if exists crm_people'
  drop_topic crm.public.people
  sql 'drop table if exists people'
  sql "create table people (id int primary key, name text, city text); insert into people values (1, 'Ada', 'London'), (2, 'Grace', 'Arlington'), (3, 'Linus', 'Helsinki')"
  put_connector people '{"connector.class":"io.debezium.connector.postgresql.PostgresConnector","database.hostname":"localhost","database.port":"5432","database.user":"learner","database.password":"learner","database.dbname":"shop","topic.prefix":"crm","plugin.name":"pgoutput","slot.name":"crm_people","publication.name":"crm_people","publication.autocreate.mode":"filtered","table.include.list":"public.people","key.converter":"org.apache.kafka.connect.json.JsonConverter","key.converter.schemas.enable":"false","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false"}'
  wait_running people
  wait_records crm.public.people 3
hints:
  - "What a delete carries about the old row is the table's replica identity."
  - "Change it before the delete: the log is written at the moment of the change."
checks:
  - name: The delete event's before is the whole row of person 2
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic crm.public.people --from-beginning --max-messages 4 --timeout-ms 8000 2>/dev/null | jq -c 'select(. != null and .op == "d") | .before'
    expect: '{"id":2,"name":"Grace","city":"Arlington"}'
    within: 60
  - name: Person 2 is gone from the table
    run: psql -d shop -Atc 'select count(*) from people where id = 2'
    expect: "0"
solution: |
  psql -d shop -c 'alter table people replica identity full'
  psql -d shop -c 'delete from people where id = 2'
```
