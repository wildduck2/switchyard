---
id: the-outbox-pattern
title: The transactional outbox
summary: "Capturing tables publishes a service's internal schema: every column, every refactor, every table split becomes a breaking change for consumers. The transactional outbox publishes events instead: the service writes its business row and an event row into an outbox table in one database transaction, and Debezium's outbox event router turns each insert into a clean event on a topic per aggregate type, keyed by the aggregate id. This lesson builds it, shows a rolled-back transaction leaving no event, and makes the consumer idempotent with the event id."
minutes: 40
objectives:
  - Say why capturing business tables directly couples consumers to the schema, and what the outbox publishes instead
  - Write a business row and an outbox row in one transaction, and see a rollback leave neither
  - Configure Debezium's outbox event router (EventRouter) and explain its default columns, routing and key
  - Expand a jsonb payload into JSON, put the event type in a header, and change the topic names
  - Delete outbox rows in the same transaction and still publish the event
  - Make a consumer idempotent with the event id header
sources:
  - title: "Debezium 3.7: outbox event router"
    url: https://debezium.io/documentation/reference/3.7/transformations/outbox-event-router.html
  - title: "Debezium 3.7: PostgreSQL connector"
    url: https://debezium.io/documentation/reference/3.7/connectors/postgresql.html
  - title: "Kafka design: message delivery semantics"
    url: https://kafka.apache.org/44/design/design/#message-delivery-semantics
resources:
  - title: "Reliable microservices data exchange with the outbox pattern (Debezium blog)"
    url: https://debezium.io/blog/2019/02/19/reliable-microservices-data-exchange-with-the-outbox-pattern/
    kind: article
    note: The Debezium team's original write-up of the pattern, with a full example service.
  - title: "Pattern: transactional outbox (microservices.io)"
    url: https://microservices.io/patterns/data/transactional-outbox.html
    kind: article
    note: The pattern in the general microservices vocabulary, with its alternatives.
---

## Why not capture the tables

The last two lessons captured `customers` and `orders` as they are. That is right for replicating a database into a warehouse or a search index, where the consumer wants the table. It is wrong for telling other services what happened:

- **The table is an internal detail.** Rename a column, split `orders` into `orders` and `order_lines`, change a status code from a number to a string, and every consumer breaks. The service's schema has become a public API nobody designed.
- **A row change is not a business event.** An `u` event with `status: 3` says a column changed. "OrderShipped, with the tracking number" is what the warehouse needs, and assembling it from several table events, which arrive on different topics in no shared order, is the consumer's problem.
- **Some events change no table at all**, or several.

What the service wants is the dual write of the first lesson, "save the order, publish OrderPlaced", without the gap between the two. The **transactional outbox** closes it: the event is a row too, written to an `outbox` table **in the same database transaction** as the business change. The database makes the two atomic: both are committed or neither is. CDC then reads the outbox's inserts from the log and publishes them, at least once and in commit order. The service never talks to Kafka.

[[transactions-and-exactly-once]] named this as the pattern for the edge where "a service must change its database and publish an event". This lesson builds it.

## The outbox table

Debezium's [outbox event router](https://debezium.io/documentation/reference/3.7/transformations/outbox-event-router.html) expects, by default, these columns:

| Column | Type | What it is |
| --- | --- | --- |
| `id` | uuid | the event's unique id; becomes a header named `id` |
| `aggregatetype` | text | the kind of thing the event is about, such as `order`; chooses the topic |
| `aggregateid` | text | which one, such as `o-1001`; becomes the record key |
| `type` | text | what happened, such as `OrderPlaced` |
| `payload` | jsonb | the event's body, designed for consumers |

"Aggregate" is the domain-driven-design word for a cluster of data changed as a unit, an order with its lines. Keying by the aggregate id means every event about one order goes to the same partition, in order.

```console runnable
$ psql -d shop -c 'create table orders (id text primary key, customer text, total_cents int)' -c 'create table outbox (id uuid primary key default gen_random_uuid(), aggregatetype text not null, aggregateid text not null, type text not null, payload jsonb)'
CREATE TABLE
CREATE TABLE
```

`gen_random_uuid()`, built into PostgreSQL, gives each event a random UUID unless the service sets one.

## Writing in one transaction

Placing an order is now two inserts in one transaction:

```sh runnable
psql -d shop <<'SQL'
begin;
insert into orders values ('o-1001', 'ada', 2500);
insert into outbox (aggregatetype, aggregateid, type, payload)
  values ('order', 'o-1001', 'OrderPlaced', '{"order": "o-1001", "customer": "ada", "total_cents": 2500}');
commit;
SQL
```

`psql -d shop <<'SQL'` reads the statements from the heredoc, as if typed. A real service does the same with its database driver: one transaction, two statements. If the process dies before `commit`, PostgreSQL rolls both back. Try a rollback on purpose:

```sh runnable
psql -d shop <<'SQL'
begin;
insert into orders values ('o-1002', 'grace', 900);
insert into outbox (aggregatetype, aggregateid, type, payload)
  values ('order', 'o-1002', 'OrderPlaced', '{"order": "o-1002", "customer": "grace", "total_cents": 900}');
rollback;
SQL
```

```console runnable
$ psql -d shop -Atc 'select id from orders' -c 'select aggregateid, type from outbox'
o-1001
o-1001|OrderPlaced
```

One order, one event. The rolled-back order left neither, and the first lesson showed that a rolled-back transaction never reaches logical decoding either. That is the whole guarantee: **the event exists if and only if the state change committed**.

## The router

The connector captures only the outbox, and runs the router as a single message transform ([[kafka-connect]]):

```sh runnable
mkdir -p ~/lab/cdc
cat > ~/lab/cdc/outbox.json <<'EOF'
{
  "connector.class": "io.debezium.connector.postgresql.PostgresConnector",
  "database.hostname": "localhost",
  "database.port": "5432",
  "database.user": "learner",
  "database.password": "learner",
  "database.dbname": "shop",
  "topic.prefix": "shop",
  "plugin.name": "pgoutput",
  "slot.name": "shop_outbox",
  "publication.name": "shop_outbox",
  "publication.autocreate.mode": "filtered",
  "table.include.list": "public.outbox",
  "tombstones.on.delete": "false",
  "transforms": "outbox",
  "transforms.outbox.type": "io.debezium.transforms.outbox.EventRouter",
  "transforms.outbox.table.expand.json.payload": "true",
  "transforms.outbox.table.fields.additional.placement": "type:header:eventType",
  "key.converter": "org.apache.kafka.connect.storage.StringConverter",
  "value.converter": "org.apache.kafka.connect.json.JsonConverter",
  "value.converter.schemas.enable": "false"
}
EOF
```

What is new:

- **`table.include.list`**: `public.outbox` only. The `orders` table is the service's own business; only events leave.
- **`transforms`**, **`transforms.outbox.type`**: one transform, named `outbox`, of the class `io.debezium.transforms.outbox.EventRouter`. Its settings all start with `transforms.outbox.`.
- **`table.expand.json.payload`**: `true`. Debezium reads a `jsonb` column as a string; without this, the record's value would be that JSON as one quoted string. With it, and the `JsonConverter`, the value is the JSON itself.
- **`table.fields.additional.placement`**: `type:header:eventType` puts the `type` column in a header named `eventType`. The form is `column:placement:alias`, where placement is `header`, `envelope` (a field of the value, which then wraps the payload) or `partition`.
- **`tombstones.on.delete`**: `false`, so that deleting outbox rows (below) writes nothing extra.
- **`key.converter`**: `StringConverter`. The key is the aggregate id, a plain string; with `JsonConverter` it would be written with JSON quotes, `"o-1001"`.

The defaults the router applies on its own:

- **`route.by.field`**, `aggregatetype`: the column whose value picks the topic.
- **`route.topic.replacement`**, `outbox.event.${routedByValue}`: the topic name, with the routed value in it. An event with `aggregatetype = 'order'` goes to **`outbox.event.order`**.
- **`table.field.event.key`**, `aggregateid`: the record key.
- **`table.field.event.id`**, `id`, put in a header named `id`; **`table.field.event.payload`**, `payload`, the record's value.
- **`table.op.invalid.behavior`**, `warn`: "All changes in an outbox table are expected to be INSERT operations"; an update is logged as a warning and skipped (`error` logs an error instead, `fatal` stops the connector). "The SMT automatically filters out DELETE operations on an outbox table."

```console runnable
$ klab connect standalone
Connect (standalone) up: http://localhost:8083

$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/outbox/config --data @/home/learner/lab/cdc/outbox.json
201

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic outbox.event.order --from-beginning --max-messages 1 --timeout-ms 60000 --formatter-property print.headers=true --formatter-property print.key=true 2>/dev/null
__debezium.context.connectorLogicalName:shop,__debezium.context.taskId:0,__debezium.context.connectorName:postgresql,__debezium.context.runId:01a1df67-c685-784d-b765-530d5468a59e,id:1b57c2b4-f4ff-4e2f-a4bb-2885da364662,eventType:OrderPlaced	o-1001	{"order":"o-1001","customer":"ada","total_cents":2500}
```

The connector's snapshot read the one row in `outbox`, and the router turned that read into an event just as it does an insert. `print.headers=true` prints the headers first, `name:value` separated by commas, then the key, then the value, separated by tabs:

- **headers**: first four `__debezium.context.*` headers that Debezium adds to every record it emits: the logical name (the `topic.prefix`, `shop`), the task, the connector type (`postgresql`) and an id for this run of the task. They feed Debezium's OpenLineage integration, and `extended.headers.enabled=false` on the connector turns them off. Then the router's two: `id`, the event's UUID, and `eventType`, from the `type` column. Your UUIDs will differ;
- **key**: `o-1001`, the aggregate id;
- **value**: the payload, as JSON, with no Debezium envelope: no `before`, no `source`, no `op`. Consumers see the event the service designed, not the table it lives in.

New orders now become events within a second or two of their commit:

```sh runnable
psql -d shop <<'SQL'
begin;
insert into orders values ('o-1003', 'linus', 4200);
insert into outbox (aggregatetype, aggregateid, type, payload)
  values ('order', 'o-1003', 'OrderPlaced', '{"order": "o-1003", "customer": "linus", "total_cents": 4200}');
insert into outbox (aggregatetype, aggregateid, type, payload)
  values ('customer', 'linus', 'CustomerFirstOrder', '{"customer": "linus", "order": "o-1003"}');
commit;
SQL
```

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic outbox.event.order --from-beginning --max-messages 2 --timeout-ms 30000 --formatter-property print.key=true 2>/dev/null
o-1001	{"order":"o-1001","customer":"ada","total_cents":2500}
o-1003	{"order":"o-1003","customer":"linus","total_cents":4200}

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic outbox.event.customer --from-beginning --max-messages 1 --timeout-ms 30000 --formatter-property print.key=true 2>/dev/null
linus	{"order":"o-1003","customer":"linus"}
```

One transaction, two events, routed by their `aggregatetype` to two topics: `outbox.event.order` and `outbox.event.customer`. `o-1002`, rolled back, is nowhere.

The customer event's payload has its keys in another order than the insert wrote them: "jsonb does not preserve white space, does not preserve the order of object keys" ([JSON types](https://www.postgresql.org/docs/18/datatype-json.html)), and it happens to keep shorter keys first. A consumer must never depend on the order of keys in a JSON object.

## Keeping the outbox empty

The outbox only has to hold a row until its insert is in the WAL; nothing reads the table itself. So a service can delete the event in the same transaction:

```sh runnable
psql -d shop <<'SQL'
begin;
insert into orders values ('o-1004', 'ada', 1300);
insert into outbox (aggregatetype, aggregateid, type, payload)
  values ('order', 'o-1004', 'OrderPlaced', '{"order": "o-1004", "customer": "ada", "total_cents": 1300}');
delete from outbox where aggregateid = 'o-1004';
commit;
SQL
```

```console runnable
$ psql -d shop -Atc "select count(*) from outbox where aggregateid = 'o-1004'"
0

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic outbox.event.order --from-beginning --max-messages 3 --timeout-ms 30000 --formatter-property print.key=true 2>/dev/null | tail -n 1
o-1004	{"order":"o-1004","customer":"ada","total_cents":1300}
```

The table has no row for `o-1004`, yet the topic has its event. The read takes the topic's first three records and `tail -n 1` keeps the last, so the third event in the topic is `o-1004`, with its key and payload. Nobody ever saw the row in the table, but the WAL has the insert, and Debezium publishes it. The delete is filtered out by the router, and with `tombstones.on.delete=false` no tombstone follows. The table stays empty without a clean-up job. Debezium can also skip the table entirely: PostgreSQL's `pg_logical_emit_message()` writes a message straight into the WAL, which Debezium emits with `op` `m`, and its [DecodeLogicalDecodingMessageContent](https://debezium.io/documentation/reference/3.7/transformations/decode-logical-decoding-message-content.html) transform turns such a message into a create event that the outbox router can then route. A table is the simpler, more portable choice.

## Changing the names

Topic names follow `route.topic.replacement`. To publish to `events.order` instead:

```
"transforms.outbox.route.topic.replacement": "events.${routedByValue}"
```

`${routedByValue}` is the value of the `route.by.field` column, captured by the default `route.topic.regex`, `(?<routedByValue>.*)`. In a heredoc with quoted `'EOF'`, or in single quotes on the command line, the shell leaves `${...}` alone; in double quotes it would replace it with an empty variable. `route.by.field` can name another column, `table.field.event.key` another key column, and `table.field.event.timestamp` a column for the record's timestamp (by default it is the time of the Debezium event).

## Consumers must be idempotent

The outbox gives **atomic state and event**, not exactly-once delivery. Debezium is at-least-once: after a crash, the events since the last offset commit come again. So a consumer must apply each event once however many times it arrives, the idempotent consumer of [[consumer-patterns]]. The event id is what makes that easy: it is unique per event, set in the same transaction as the state, and carried in the `id` header.

A consumer that records the ids it has applied, in the same transaction as its own changes, does the job: `insert into processed_events (event_id) values ($1) on conflict do nothing`, and apply the event only if a row was inserted. In the shell, a set of seen ids stands in for that table, and the key is the header named `id`, looked up by name:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic outbox.event.order --from-beginning --max-messages 3 --timeout-ms 30000 --formatter-property print.headers=true 2>/dev/null | awk -F'\t' '{ n = split($1, h, ","); id = ""; for (i = 1; i <= n; i++) if (h[i] ~ /^id:/) id = h[i]; if (!(id in seen)) { seen[id] = 1; print $2 } }'
{"order":"o-1001","customer":"ada","total_cents":2500}
{"order":"o-1003","customer":"linus","total_cents":4200}
{"order":"o-1004","customer":"ada","total_cents":1300}
```

`awk -F'\t'` splits each line at the tab: `$1` is the headers, `$2` the value. `n = split($1, h, ",")` breaks the headers apart and keeps their number, and `for (i = 1; i <= n; i++) if (h[i] ~ /^id:/) id = h[i]` walks them and keeps the one that starts with `id:`. The `seen` array holds each id once, and a value is printed only the first time its id comes. Three events with three different ids went in, so all three came out: `o-1001`, `o-1003` and `o-1004`. Fed the same topic twice, or a topic with duplicates, it prints each event once.

The lookup by name matters. The first header, `h[1]`, is `__debezium.context.connectorLogicalName:shop` on every record, as the first read of the topic showed, so a script that took `h[1]` as the id would treat every event after the first as a duplicate and drop it. A deduplication key that is not unique per event loses real events without a word.

## What it costs

- **Two writes per change**, and a table that churns. With the delete in the same transaction, the table stays small; otherwise it needs a clean-up job.
- **Events are designed by hand.** That is the point, and also work: someone writes the payload and keeps it compatible, ideally with a schema ([[serialization-and-schemas]]).
- **Order is per aggregate**, not global: events for two orders can be read in either order on different partitions, which is what keying by the aggregate id is for.
- **It is at-least-once.** Pair it with idempotent consumers.

```mistakes
- **Publishing from the service after the commit "as well, to be quick".** That is the dual write again; let CDC be the only publisher.
- **Capturing the business tables and the outbox in one connector without care.** The router would try to route every table's events. Capture only the outbox, or apply the router with a predicate.
- **Forgetting table.expand.json.payload.** The value is then the payload as one JSON string, escaped.
- **Updating outbox rows.** The router expects inserts only; updates are logged and skipped.
- **Using double quotes around a route.topic.replacement with ${routedByValue}.** The shell replaces it with nothing.
- **Assuming the outbox makes delivery exactly-once.** It makes state and event atomic; consumers still deduplicate by event id.
- **Picking the event id by its position among the headers.** Debezium puts its own `__debezium.context.*` headers first; look the id header up by name.
```

## Practice

```quiz
id: ob-why
question: What does the transactional outbox guarantee?
options:
  - Each event is delivered exactly once to every consumer
  - text: An event is published if and only if the business change it describes was committed
    correct: true
  - Events are published in one global order across all aggregates
  - The service's tables are copied to Kafka
explain: The database transaction makes the two writes atomic; CDC publishes the committed insert at least once.
```

```quiz
id: ob-topic
question: With the router's defaults, an outbox row has aggregatetype payment and aggregateid p-17. Where does its event go, with which key?
options:
  - shop.public.outbox, key {"id":"<uuid>"}
  - text: outbox.event.payment, key p-17
    correct: true
  - payment, key p-17
  - outbox.event.p-17, key payment
explain: route.by.field is aggregatetype, route.topic.replacement outbox.event.${routedByValue}, and table.field.event.key aggregateid.
```

```quiz
id: ob-expand
question: The payload column is jsonb, and table.expand.json.payload is left at false. What is the record's value?
options:
  - The JSON object, as with true
  - text: The JSON as a single string, quoted and escaped
    correct: true
  - Debezium's before/after envelope
  - 'Null'
explain: Debezium reads jsonb as a string; expanding it needs the setting and the JsonConverter.
```

```quiz
id: ob-delete
question: The service inserts an outbox row and deletes it in the same transaction. What is published?
options:
  - Nothing, because the row is not in the table at commit
  - The event, then a delete event
  - text: The event; the router filters out the delete
    correct: true
  - Only a tombstone
explain: The insert is in the WAL; the router drops DELETE operations on the outbox.
```

```quiz
id: ob-idempotent
question: Why do consumers of outbox events still need to be idempotent?
options:
  - Because the outbox table may hold the same row twice
  - text: Because Debezium is at-least-once, so events after the last offset commit are sent again after a crash
    correct: true
  - Because Kafka reorders events within a partition
  - They do not; the outbox makes delivery exactly-once
explain: The event id header is the natural deduplication key.
```

```quiz
id: ob-coupling
question: Why publish outbox events rather than capture the orders table directly, for other services?
options:
  - Capturing tables is slower
  - text: Table events expose the internal schema, so every refactor breaks consumers; outbox events are designed as a contract
    correct: true
  - Debezium cannot capture tables with a text primary key
  - Table events have no key
explain: Capturing tables is right for replication; events between services are better designed.
```

```task
id: ob-payments
title: Publish payments through an outbox
goal: |
  `shop` has a table `payments (id text primary key, order_id text, amount_cents int)` and an empty table `outbox` with the router's default columns, and klab's standalone Connect is running. Register a connector named `outbox` that captures only `public.outbox` with the outbox event router, with the topic prefix `shop`, slot and publication `shop_outbox`, the payload expanded to JSON, plain string keys, and topics named `events.<aggregatetype>`. Then, in one transaction, record the payment `p-7` of 1250 cents for the order `o-1001`, with an outbox event of aggregate type `payment`, aggregate id `p-7`, type `PaymentReceived` and the payload `{"payment": "p-7", "order": "o-1001", "amount_cents": 1250}`.
setup: |
  @include shared/cdc.sh
  fresh_connect standalone
  drop_slot shop_outbox
  sql 'drop publication if exists shop_outbox'
  drop_topic events.payment
  drop_topic outbox.event.payment
  sql 'drop table if exists payments'
  sql 'drop table if exists outbox'
  sql 'create table payments (id text primary key, order_id text, amount_cents int)'
  sql 'create table outbox (id uuid primary key default gen_random_uuid(), aggregatetype text not null, aggregateid text not null, type text not null, payload jsonb)'
  mkdir -p /home/learner/lab/cdc
hints:
  - "Start from the lesson's `outbox.json`, and add `transforms.outbox.route.topic.replacement` set to `events.${routedByValue}`."
  - "Write the JSON with a quoted heredoc (`<<'EOF'`) or in single quotes, so the shell leaves `${routedByValue}` alone."
  - "`psql -d shop <<'SQL'` with `begin;`, the two inserts and `commit;`."
checks:
  - name: The connector and its task are running
    run: curl -s localhost:8083/connectors/outbox/status | jq -r '.connector.state, .tasks[].state'
    expect: |
      RUNNING
      RUNNING
    within: 60
  - name: events.payment holds the event, keyed p-7, with the payload as JSON
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic events.payment --from-beginning --max-messages 1 --timeout-ms 8000 --formatter-property print.key=true 2>/dev/null | awk -F'\t' '{print $1}'; kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic events.payment --from-beginning --max-messages 1 --timeout-ms 8000 2>/dev/null | jq -c '{payment, order, amount_cents}'
    expect: |
      p-7
      {"payment":"p-7","order":"o-1001","amount_cents":1250}
    within: 60
  - name: The payment row was committed
    run: psql -d shop -Atc "select order_id, amount_cents from payments where id = 'p-7'"
    expect: o-1001|1250
solution: |
  curl -s -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/outbox/config --data '{"connector.class":"io.debezium.connector.postgresql.PostgresConnector","database.hostname":"localhost","database.port":"5432","database.user":"learner","database.password":"learner","database.dbname":"shop","topic.prefix":"shop","plugin.name":"pgoutput","slot.name":"shop_outbox","publication.name":"shop_outbox","publication.autocreate.mode":"filtered","table.include.list":"public.outbox","tombstones.on.delete":"false","transforms":"outbox","transforms.outbox.type":"io.debezium.transforms.outbox.EventRouter","transforms.outbox.table.expand.json.payload":"true","transforms.outbox.route.topic.replacement":"events.${routedByValue}","key.converter":"org.apache.kafka.connect.storage.StringConverter","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false"}' >/dev/null
  psql -d shop -c "begin" -c "insert into payments values ('p-7', 'o-1001', 1250)" -c "insert into outbox (aggregatetype, aggregateid, type, payload) values ('payment', 'p-7', 'PaymentReceived', '{\"payment\": \"p-7\", \"order\": \"o-1001\", \"amount_cents\": 1250}')" -c "commit"
```
