---
id: cdc-in
title: "Orders in: change data capture"
summary: "The first stage takes orders out of PostgreSQL without touching the application: a Debezium connector on a distributed Connect worker reads the three tables through one replication slot and one filtered publication, snapshots the customers, and streams every new order as an event. This lesson rebuilds the data model, starts the worker, registers the connector, and reads what it wrote: the snapshot, the order events, the slot, the publication and the offsets the failure drill will rely on."
minutes: 40
objectives:
  - Rebuild the capstone's data model on a reset node with the capstone helper
  - Say why the pipeline runs Connect in distributed mode, and what the worker keeps in its three internal topics
  - Register one Debezium connector for three tables, with publication.autocreate.mode=filtered because the learner is not a superuser
  - Read the snapshot of the customers and the create events of new orders, and their keys
  - Read the slot, the publication and the connector's source offsets, the state the pipeline resumes from
sources:
  - title: "Debezium 3.7: PostgreSQL connector"
    url: https://debezium.io/documentation/reference/3.7/connectors/postgresql.html
  - title: "Kafka Connect: user guide, REST API and distributed mode"
    url: https://kafka.apache.org/44/kafka-connect/user-guide/
  - title: "PostgreSQL 18: pg_replication_slots"
    url: https://www.postgresql.org/docs/18/view-pg-replication-slots.html
  - title: "PostgreSQL 18: logical replication publications"
    url: https://www.postgresql.org/docs/18/logical-replication-publication.html
---

## Back to where the last lesson ended

The node has been reset: no tables, no topics, an empty `~/lab`. The capstone helper, which the first lesson of this module explains, puts the data model back:

```sh runnable
mkdir -p ~/lab/capstone
cat > ~/lab/capstone/capstone.sh <<'CAPSTONE'
@include shared/capstone.sh
CAPSTONE
. ~/lab/capstone/capstone.sh
cap_upto model
```

`. ~/lab/capstone/capstone.sh` (a dot, then the file) runs the file in the current shell, so its functions stay defined for the rest of the lesson. `cap_upto model` creates the three tables, the three customers and the five topics, and waits until every partition answers.

```console runnable
$ psql -d shop -Atc 'select id, name, tier from customers'
1|Ada|gold
2|Grace|standard
3|Linus|standard

$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -v '^__'
dlq.orders
orders.enriched
shop.public.customers
shop.public.fulfilments
shop.public.orders
```

`-A` prints unaligned rows with `|` between the columns, `-t` leaves out the header and the row count.

## A distributed worker

Start Connect:

```console runnable
$ klab connect distributed
Connect (distributed) up: http://localhost:8083

$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep '^connect-'
connect-configs
connect-offsets
connect-status
```

`klab connect distributed` starts one worker with a 192 MB heap, REST on `localhost:8083`, Debezium and the FileStream connectors on its `plugin.path`, and the group `klab-connect`, and waits until the REST API answers. The worker created its three internal topics ([[kafka-connect]]):

- **`connect-configs`**: every connector's configuration, as given to the REST API.
- **`connect-offsets`**: every source connector's offsets; for Debezium, the LSN to resume from.
- **`connect-status`**: the state of each connector and task.

That is why the pipeline uses distributed mode even with one worker. In the failure drill Connect stops and starts again, and `klab connect` deletes the worker's local folder each time; a standalone worker would come back with no connectors (the ones made through REST are not in its properties files) and no offsets (they were in a file in that folder). A distributed worker reads everything back from the three topics and carries on. A second worker with the same `group.id` would share the connectors' tasks; one is all the node has room for.

## The connector

One connector captures all three tables. Its configuration, in a file:

```sh runnable
cat > ~/lab/capstone/capstone-cdc.json <<'JSON'
@include shared/capstone-cdc.json
JSON
```

The settings are those of [[change-data-capture]], with the capstone's names:

- **`connector.class`**: Debezium's PostgreSQL connector.
- **`database.hostname`**, **`database.port`**, **`database.user`**, **`database.password`**, **`database.dbname`**: the learner on `localhost:5432`, database `shop`. The role has `LOGIN` and `REPLICATION`, which the connector's replication connection needs.
- **`topic.prefix`**: `shop`, so the topics are `shop.public.customers`, `shop.public.orders` and `shop.public.fulfilments`, the ones the last lesson created. The prefix is also the source partition the offsets are stored under; it must never change.
- **`plugin.name`**: `pgoutput`, PostgreSQL's built-in logical decoding plugin. Left out, the connector would ask for `decoderbufs`, which is not installed.
- **`slot.name`**: `capstone`, the replication slot that holds the WAL for this connector, and only this one.
- **`publication.name`**: `capstone`, the publication pgoutput reads.
- **`publication.autocreate.mode`**: **`filtered`**. The default, `all_tables`, would run `CREATE PUBLICATION ... FOR ALL TABLES`, which only a superuser may do, and the learner is not one; the connector would fail. `filtered` creates a publication of the tables in `table.include.list`, which their owner may do.
- **`table.include.list`**: `public.customers,public.orders,public.fulfilments`. All three tables already exist, and that matters: the filtered publication is made from the tables that match when the connector creates it.
- **`key.converter`**, **`value.converter`** and their **`schemas.enable`**: plain JSON without the schema envelope, so the events are small and the next stage can read them with any JSON parser.

There is no `tasks.max`: a slot is read by one process, so a Debezium PostgreSQL connector always runs one task.

Register it with `PUT /connectors/capstone-cdc/config`, which creates the connector or replaces its config:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/capstone-cdc/config --data @/home/learner/lab/capstone/capstone-cdc.json
201

$ w=0; until [ "$(curl -s localhost:8083/connectors/capstone-cdc/status | jq -r '[.connector.state, .tasks[]?.state] | join(" ")')" = "RUNNING RUNNING" ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done; curl -s localhost:8083/connectors/capstone-cdc/status | jq -c '{connector: .connector.state, tasks: [.tasks[].state]}'
{"connector":"RUNNING","tasks":["RUNNING"]}
```

- **`-o /dev/null -w '%{http_code}\n'`**: throw the body away and print only the HTTP status. `201` is Created; a second PUT of the same name answers `200`.
- **`--data @/home/...`**: the body from the file; `~` would not be expanded after `@`.
- **The loop** asks for the status once a second until the connector and its one task are both `RUNNING`, then prints the states. It gives up after 60 tries, so a connector that never starts cannot hang the lab. A `FAILED` task has its reason in `.tasks[0].trace`.
- **`.tasks[]?`**: the loop's first tries can come before the worker has a status for the new connector. That answer is an error object with no `tasks` field; `.tasks[]` would make `jq` stop with `Cannot iterate over null`, while the `?` makes it yield nothing, so the comparison just fails and the loop tries again. The last command prints the status once both are running.

## What it created in PostgreSQL

```console runnable
$ w=0; until [ "$(psql -d shop -Atc "select active from pg_replication_slots where slot_name = 'capstone'")" = t ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ psql -d shop -c 'select slot_name, plugin, slot_type, active from pg_replication_slots'
 slot_name |  plugin  | slot_type | active 
-----------+----------+-----------+--------
 capstone  | pgoutput | logical   | t
(1 row)

$ psql -d shop -Atc "select pubname, tablename from pg_publication_tables order by tablename"
capstone|customers
capstone|fulfilments
capstone|orders
```

- **The loop** waits until the slot is `active`, and gives up after 60 tries. The task reports `RUNNING` as soon as it starts, before Debezium has taken its snapshot, and Debezium attaches to the slot only after the snapshot, which for three customers is over in moments; a query in between would show `f`.
- **The slot** `capstone` is a logical slot for `pgoutput`. `active` is `t`: the connector's task is attached to the slot and reads from it, and stays attached for as long as the connector runs. PostgreSQL keeps every WAL record from the slot's position on, until the connector confirms it. The drill relies on this.
- **The publication** `capstone` covers exactly the three tables, as `filtered` promised ([publications](https://www.postgresql.org/docs/18/logical-replication-publication.html)).

## The snapshot

The connector found no offsets, so it took a snapshot first (`snapshot.mode=initial`): it read every row of the three tables in one transaction, then started streaming from the position it had noted. The customers are in Kafka:

```console runnable
$ kcat -b localhost:9092 -C -t shop.public.customers -e -q -f '%k %s\n' 2>/dev/null | while read -r k v; do echo "$k $(echo "$v" | jq -c '{op, after}')"; done
{"id":1} {"op":"r","after":{"id":1,"name":"Ada","tier":"gold"}}
{"id":2} {"op":"r","after":{"id":2,"name":"Grace","tier":"standard"}}
{"id":3} {"op":"r","after":{"id":3,"name":"Linus","tier":"standard"}}
```

- **`kcat -C -t TOPIC -e -q`**: consume the topic from the start, stop at its end (`-e`), and print nothing of kcat's own (`-q`). `kcat` is a single C program, far lighter than a console consumer's JVM, which matters with four JVMs on the node. `2>/dev/null` drops a warning librdkafka prints on standard error about a deprecated setting.
- **`-f '%k %s\n'`**: the key, a space, the value, a newline. The loop splits each line at the first space and gives the value to `jq`.
- **The key**, `{"id":1}`: the row's primary key as JSON. The Streams stage will look customers up by exactly this string.
- **`op: "r"`**: a read from the snapshot. `after` is the row.

No events for `orders` and `fulfilments`: they are empty, and a snapshot of an empty table writes nothing.

## Orders arrive

The first five orders. Customer 9 does not exist, on purpose:

```console runnable
$ psql -d shop -c "insert into orders values (1001, 1, 'kettle', 1, 2500), (1002, 2, 'mug', 4, 600), (1003, 3, 'teapot', 1, 1800), (1004, 1, 'mug', 2, 600), (1005, 9, 'kettle', 1, 2500)"
INSERT 0 5

$ w=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic shop.public.orders | cut -d: -f3)" -ge 5 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t shop.public.orders -e -q -f '%k %s\n' 2>/dev/null | while read -r k v; do echo "$k $(echo "$v" | jq -c '{op, after, txId: .source.txId}')"; done
{"id":1001} {"op":"c","after":{"id":1001,"customer_id":1,"item":"kettle","qty":1,"price_cents":2500},"txId":822}
{"id":1002} {"op":"c","after":{"id":1002,"customer_id":2,"item":"mug","qty":4,"price_cents":600},"txId":822}
{"id":1003} {"op":"c","after":{"id":1003,"customer_id":3,"item":"teapot","qty":1,"price_cents":1800},"txId":822}
{"id":1004} {"op":"c","after":{"id":1004,"customer_id":1,"item":"mug","qty":2,"price_cents":600},"txId":822}
{"id":1005} {"op":"c","after":{"id":1005,"customer_id":9,"item":"kettle","qty":1,"price_cents":2500},"txId":822}
```

- **`kafka-get-offsets.sh ... | cut -d: -f3`**: the tool prints `shop.public.orders:0:5`, topic, partition and end offset; `cut` keeps the offset, and the loop waits until it is at least 5. It prints nothing, and gives up after 60 tries so a connector that is not streaming cannot hang the lab.
- **`op: "c"`**: a create, streamed from the WAL, not from the snapshot.
- **`txId`**: the PostgreSQL transaction, `822` here (the number depends on how many transactions the database has run). One `insert` statement of five rows is one transaction, so all five events share it. Debezium writes them one record each; Kafka has no idea they belonged together, which is why per-key order is all a CDC topic promises ([[change-data-capture]]).

These five events are the pipeline's input. The next stage turns each `c` (and each `r`, should orders ever be snapshotted) into a priced order. It will skip `u` and `d`: an order is fulfilled once, when it is placed.

## The state the pipeline resumes from

The connector's position is in two places, and both survive a Connect restart. In PostgreSQL, the slot's confirmed position:

```console runnable
$ psql -d shop -Atc "select pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), confirmed_flush_lsn)) from pg_replication_slots where slot_name = 'capstone'"
960 bytes
```

`pg_wal_lsn_diff(pg_current_wal_lsn(), confirmed_flush_lsn)` is how much WAL the connector has not yet confirmed; `pg_size_pretty` prints it readably. 960 bytes here, under a kilobyte, and the number varies with what the database has written since. It is not 0 even though the five orders are already in Kafka: Debezium confirms a position to PostgreSQL when Connect commits the connector's offsets, which is the next thing to look at. A small number that goes up and down is a connector keeping up; one that only grows is a connector that has stopped confirming.

In Kafka, the source offsets. The worker commits them every `offset.flush.interval.ms`, 60 seconds by default, so the loop waits up to 90 seconds for the first commit:

```console runnable
$ w=0; until [ "$(curl -s localhost:8083/connectors/capstone-cdc/offsets | jq '.offsets | length')" = 1 ] || [ $w -ge 90 ]; do w=$((w+1)); sleep 1; done; curl -s localhost:8083/connectors/capstone-cdc/offsets | jq -c '.offsets[] | {partition, lsn: .offset.lsn}'
{"partition":{"server":"shop"},"lsn":38770360}
```

The loop waits until the reply holds one offset, and gives up after 90 tries. `partition` is `{"server": "shop"}`, the `topic.prefix`; `lsn` the WAL position to resume from, as one number. PostgreSQL writes the same position as two 32-bit halves in hex: 38770360 is `0/24F96B8`. The offset holds more fields than the LSN; the `jq` filter keeps only `lsn`. When Connect is stopped in the last lesson, it is this offset, kept in `connect-offsets`, and this slot, kept in PostgreSQL, that let the connector pick up every order placed while it was away, without a new snapshot.

```mistakes
- **Leaving publication.autocreate.mode at its default.** all_tables needs a superuser; the learner is not one, and the task fails creating the publication.
- **Creating a table after the connector.** The filtered publication has only the tables that matched when it was made; create the tables first, or restart the connector so it updates the publication.
- **Running the capstone on a standalone worker.** A restart through klab forgets the connectors and their offsets; the drill needs distributed mode.
- **Expecting a snapshot of an empty table to write something.** No rows, no events; the topic stays empty until the first insert.
- **Reading the events with a console consumer per check.** Each is a JVM with a 256 MB heap; on a full node use kcat.
```

## Practice

```quiz
id: ci-distributed
question: Why does the capstone run Connect in distributed mode with a single worker?
options:
  - Because Debezium only runs in distributed mode
  - text: Because a distributed worker keeps connector configs and source offsets in Kafka topics, so a restart picks up where it stopped
    correct: true
  - Because distributed mode needs less memory
  - Because the FileStreamSink needs several workers
explain: klab deletes the worker's local folder on each start; a standalone worker would come back empty.
```

```quiz
id: ci-filtered
question: The connector runs as the learner, who owns the tables but is not a superuser. What does publication.autocreate.mode=filtered do?
options:
  - Filters out rows the learner may not read
  - text: Creates a publication of only the tables in table.include.list, which the tables' owner may do
    correct: true
  - Disables the publication and reads the slot directly
  - Creates a publication FOR ALL TABLES
explain: FOR ALL TABLES, the default all_tables mode, needs a superuser.
```

```quiz
id: ci-key
question: What is the key of the event for customer 2 in shop.public.customers?
options:
  - "2"
  - text: '{"id":2}'
    correct: true
  - '{"customer_id":2}'
  - The key is null
explain: The JsonConverter without schemas writes the primary key as a JSON object. The Streams stage looks customers up by this exact string.
```

```quiz
id: ci-op
question: Orders 1001 to 1005 were inserted after the connector was running. What op do their events carry, and what would they carry if they had been there before it started?
options:
  - text: c now; r if they had been read by the snapshot
    correct: true
  - r in both cases
  - c in both cases
  - u now; c before
explain: r events come from the snapshot only.
```

```quiz
id: ci-two-positions
question: Connect is stopped for an hour while orders keep coming. Which two pieces of state let the connector send every one of them when it comes back, without a new snapshot?
options:
  - The orders table and the orders topic
  - text: The replication slot, which keeps the WAL, and the source offset in connect-offsets, which says where to resume
    correct: true
  - The publication and the connector's config
  - The consumer group of the Streams stage
explain: The slot holds the changes; the offset says where in them to start.
```

```task
id: cap-cdc
title: Capture the shop
goal: |
  The data model is in place and klab's distributed Connect is running. Register the Debezium PostgreSQL connector `capstone-cdc`: database `shop` on `localhost:5432` as `learner` (password `learner`), topic prefix `shop`, `pgoutput`, a slot and a publication both named `capstone`, a filtered publication of `public.customers`, `public.orders` and `public.fulfilments`, and JSON keys and values without schemas. When it is running, insert orders 1001 to 1005 as in the lesson.
setup: |
  mkdir -p /home/learner/lab/capstone
  cat > /home/learner/lab/capstone/capstone.sh <<'CAPSTONE'
  @include shared/capstone.sh
  CAPSTONE
  . /home/learner/lab/capstone/capstone.sh
  cap_upto model
  cap_connect
hints:
  - "The lesson's `capstone-cdc.json` has every setting; `curl -X PUT ... /connectors/capstone-cdc/config --data @/home/learner/lab/capstone/capstone-cdc.json` registers it."
  - "`publication.autocreate.mode` must be `filtered`, and the three tables go in `table.include.list`, comma-separated."
  - "Wait until the status says RUNNING before inserting, or the orders arrive as snapshot reads (that is fine for the checks too)."
checks:
  - name: The connector and its task are running
    run: curl -s localhost:8083/connectors/capstone-cdc/status | jq -r '.connector.state, .tasks[].state'
    expect: |
      RUNNING
      RUNNING
    within: 60
  - name: The publication capstone covers the three tables
    run: psql -d shop -Atc "select tablename from pg_publication_tables where pubname = 'capstone' order by tablename" | paste -sd' ' -
    expect: customers fulfilments orders
  - name: The slot capstone uses pgoutput
    run: psql -d shop -Atc "select plugin from pg_replication_slots where slot_name = 'capstone'"
    expect: pgoutput
  - name: The three customers are in their topic
    run: kcat -b localhost:9092 -C -t shop.public.customers -e -q -f '%s\n' 2>/dev/null | jq -r '.after.name' | paste -sd' ' -
    expect: Ada Grace Linus
    within: 60
  - name: Orders 1001 to 1005 are in their topic
    run: kcat -b localhost:9092 -C -t shop.public.orders -e -q -f '%s\n' 2>/dev/null | jq -r 'select(.op == "c" or .op == "r") | .after.id' | sort -n | paste -sd' ' -
    expect: 1001 1002 1003 1004 1005
    within: 60
solution: |
  curl -s -o /dev/null -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/capstone-cdc/config --data '{"connector.class":"io.debezium.connector.postgresql.PostgresConnector","database.hostname":"localhost","database.port":"5432","database.user":"learner","database.password":"learner","database.dbname":"shop","topic.prefix":"shop","plugin.name":"pgoutput","slot.name":"capstone","publication.name":"capstone","publication.autocreate.mode":"filtered","table.include.list":"public.customers,public.orders,public.fulfilments","key.converter":"org.apache.kafka.connect.json.JsonConverter","key.converter.schemas.enable":"false","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false"}'
  w=0; until [ "$(curl -s localhost:8083/connectors/capstone-cdc/status | jq -r '[.connector.state, .tasks[].state] | join(" ")')" = "RUNNING RUNNING" ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  psql -d shop -c "insert into orders values (1001, 1, 'kettle', 1, 2500), (1002, 2, 'mug', 4, 600), (1003, 3, 'teapot', 1, 1800), (1004, 1, 'mug', 2, 600), (1005, 9, 'kettle', 1, 2500)"
```
