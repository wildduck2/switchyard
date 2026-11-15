---
id: operating-cdc
title: Operating a CDC connector
summary: "A CDC connector is two systems holding one position: the LSN in Connect's offsets and the slot in PostgreSQL. This lesson runs Debezium on a distributed worker, reads its offsets, stops Connect and watches the slot keep the WAL that piles up, starts it again and sees it resume without a new snapshot, turns on heartbeats, adds a column to a captured table, and cleans up what a deleted connector leaves behind: a slot that would otherwise hold WAL for ever."
minutes: 40
objectives:
  - Run Debezium on a distributed worker and read its source offsets with GET /connectors/{name}/offsets
  - Say when Connect commits source offsets, and why a crash can send some events twice
  - Measure the WAL an inactive slot holds with pg_current_wal_lsn and pg_wal_lsn_diff, and name the settings that cap it
  - Restart Connect and see the connector resume from its offsets without a new snapshot
  - Turn on heartbeats, find the heartbeat topic, and say when heartbeat.action.query is needed
  - Follow a column added to a captured table, and say what consumers must expect
  - Clean up after deleting a connector, its slot, its publication and its offsets
sources:
  - title: "Debezium 3.7: PostgreSQL connector"
    url: https://debezium.io/documentation/reference/3.7/connectors/postgresql.html
  - title: "Kafka Connect: user guide, REST API"
    url: https://kafka.apache.org/44/kafka-connect/user-guide/
  - title: "PostgreSQL 18: pg_replication_slots"
    url: https://www.postgresql.org/docs/18/view-pg-replication-slots.html
  - title: "PostgreSQL 18: replication settings"
    url: https://www.postgresql.org/docs/18/runtime-config-replication.html
  - title: "PostgreSQL 18: logical decoding concepts"
    url: https://www.postgresql.org/docs/18/logicaldecoding-explanation.html
resources:
  - title: "PostgreSQL 18: system administration functions (WAL and slots)"
    url: https://www.postgresql.org/docs/18/functions-admin.html
    kind: reference
    note: pg_current_wal_lsn, pg_wal_lsn_diff, pg_drop_replication_slot and the other functions used here.
  - title: "KIP-875: First-class offsets support in Kafka Connect"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-875%3A+First-class+offsets+support+in+Kafka+Connect
    kind: spec
    note: The offsets endpoints, and why a connector must be STOPPED to change them.
---

## Two positions

A running Debezium connector has its position in two places:

- **Connect's offsets**: the source offset Debezium attaches to every record, mostly an LSN, which the worker stores in the offsets file (standalone) or the `connect-offsets` topic (distributed). On a restart, Debezium reads its last recorded LSN from the offsets and asks the slot to stream from there. By default it does not check that the slot agrees (`offset.mismatch.strategy` is `no_validation`).
- **The slot's `confirmed_flush_lsn`**: what Debezium has told PostgreSQL it no longer needs. Debezium tells it each time Connect commits the connector's offsets. WAL before the slot's `restart_lsn` may be removed.

When the connector runs, both move forward. When it is down, both stand still and PostgreSQL keeps the WAL in between. This lesson runs on a distributed worker, so the offsets and the connector's config are in Kafka topics and survive a worker restart; a standalone worker forgets connectors created through REST when it restarts, as [[kafka-connect]] showed.

```console runnable
$ klab connect distributed
Connect (distributed) up: http://localhost:8083

$ psql -d shop -c 'create table orders (id int primary key, item text, qty int)' -c "insert into orders values (1, 'kettle', 1), (2, 'mug', 4)"
CREATE TABLE
INSERT 0 2
```

The connector, with heartbeats every 10 seconds (below):

```sh runnable
mkdir -p ~/lab/cdc
cat > ~/lab/cdc/orders.json <<'EOF'
{
  "connector.class": "io.debezium.connector.postgresql.PostgresConnector",
  "database.hostname": "localhost",
  "database.port": "5432",
  "database.user": "learner",
  "database.password": "learner",
  "database.dbname": "shop",
  "topic.prefix": "shop",
  "plugin.name": "pgoutput",
  "slot.name": "shop_orders",
  "publication.name": "shop_orders",
  "publication.autocreate.mode": "filtered",
  "table.include.list": "public.orders",
  "heartbeat.interval.ms": "10000",
  "key.converter": "org.apache.kafka.connect.json.JsonConverter",
  "key.converter.schemas.enable": "false",
  "value.converter": "org.apache.kafka.connect.json.JsonConverter",
  "value.converter.schemas.enable": "false"
}
EOF
```

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/orders/config --data @/home/learner/lab/cdc/orders.json
201

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shop.public.orders --from-beginning --max-messages 2 --timeout-ms 60000 2>/dev/null | jq -c '{op, after}'
{"op":"r","after":{"id":1,"item":"kettle","qty":1}}
{"op":"r","after":{"id":2,"item":"mug","qty":4}}
```

`201` is "created", and `-o /dev/null -w '%{http_code}\n'` prints only that code. The consumer waits up to 60 seconds for the two snapshot reads.

## The offsets

[[kafka-connect]]'s offsets endpoint shows what the worker has stored for the connector. A worker commits source offsets every `offset.flush.interval.ms`, 60 seconds by default, so right after a start there may be none yet. The loop asks once a second until there is one, and gives up after 90 tries so a missing offset cannot hang the terminal:

```console runnable
$ for i in $(seq 90); do [ "$(curl -s localhost:8083/connectors/orders/offsets | jq '.offsets | length')" = 1 ] && break; sleep 1; done; curl -s localhost:8083/connectors/orders/offsets | jq
{
  "offsets": [
    {
      "partition": {
        "server": "shop"
      },
      "offset": {
        "lsn": 855197848,
        "txId": 1195,
        "ts_usec": 1794732213368367
      }
    }
  ]
}
```

- **`partition`**: `{"server": "shop"}`, the `topic.prefix`. That is why the prefix must not change: a new one is a new partition with no offset, and a new snapshot.
- **`offset`**: Debezium's position. `lsn` is where to resume streaming, `txId` the last transaction, `ts_usec` its time in microseconds. Your numbers will differ. There are no snapshot fields: while a snapshot is running, the offset also carries `snapshot`, `last_snapshot_record` and `snapshot_completed`, and an offset without them tells the connector on a restart that the snapshot finished, so it will not take another. After streamed changes the offset also carries `lsn_commit` and `lsn_proc`, the LSNs of the last commit and the last change processed.

Because offsets are committed on an interval, a worker that crashes, rather than stopping cleanly, restarts from the last commit and sends the events after it again. Debezium's docs are plain about it: "In these abnormal situations, Debezium, like Kafka, provides at least once delivery of change events", and "consumers should always anticipate some duplicate events", by key or by `source.lsn`. A clean stop commits first. The last lesson comes back to exactly-once.

## Connect goes down

Stop the worker and look at the slot:

```console runnable
$ klab stop
stopped

$ psql -d shop -c 'select slot_name, active, inactive_since is not null as has_inactive_since, wal_status from pg_replication_slots'
  slot_name  | active | has_inactive_since | wal_status 
-------------+--------+--------------------+------------
 shop_orders | f      | t                  | reserved
(1 row)
```

`klab stop` stops Connect (the default node was not stopped, so it stays up). The slot is now inactive, and `inactive_since` says since when; the query prints only whether it is set, since the time itself varies. While nobody reads the slot, the business goes on: 5,000 orders in one statement.

```console runnable
$ psql -d shop -c "insert into orders select g, 'bulk', 1 from generate_series(3, 5002) g"
INSERT 0 5000

$ psql -d shop -c "select slot_name, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) as held, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), confirmed_flush_lsn)) as unconfirmed from pg_replication_slots"
  slot_name  |  held  | unconfirmed 
-------------+--------+-------------
 shop_orders | 676 kB | 676 kB
(1 row)
```

- **`generate_series(3, 5002)`** makes the numbers 3 to 5002, one row each.
- **`pg_current_wal_lsn()`** is where the WAL ends now; **`pg_wal_lsn_diff(a, b)`** the bytes between two LSNs; **`pg_size_pretty`** prints them readably.
- **`held`**: WAL from the slot's `restart_lsn` to the end, the WAL that cannot be recycled because of this slot. **`unconfirmed`**: changes Debezium has not confirmed, which will be sent to it when it comes back. Here the two are the same: the slot had confirmed everything up to the stop, so both count only the WAL written since, mostly the 5,000 inserts. `restart_lsn` lags behind `confirmed_flush_lsn` when a transaction that started earlier was still open.

The sizes vary from run to run, and a few hundred kilobytes is nothing. A connector down for a weekend on a busy database holds gigabytes, and the disk under `pg_wal` fills; when it is full, PostgreSQL stops. That is why production sets **`max_slot_wal_keep_size`**: past it, the slot's `wal_status` goes to `unreserved`, then `lost`, with `invalidation_reason = wal_removed`, and the database lives on. The price is that the connector cannot resume: its offsets point at WAL that is gone. PostgreSQL 18's **`idle_replication_slot_timeout`** does the same for slots idle longer than a duration, checked at each checkpoint. Both are server settings, set in `postgresql.conf` (which the learner role cannot change), and both are off in this lab. Monitor `pg_replication_slots` for inactive slots and growing `held` either way.

A lost slot is a choice between a new snapshot and lost events: Debezium's `snapshot.mode=when_needed` takes a new snapshot when there are no offsets or "a previously recorded offset specifies a log position that is not available on the server", which is usually what you want; the default `initial` would fail or, if the slot was recreated, skip what happened in between.

## Connect comes back

Start the worker again. The connector is not registered again: its config is in the `connect-configs` topic, and the worker starts it on its own.

```console runnable
$ klab connect distributed
Connect (distributed) up: http://localhost:8083

$ curl -s localhost:8083/connectors
["orders"]

$ for i in $(seq 90); do [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic shop.public.orders --partitions 0 | cut -d: -f3)" -ge 5002 ] && break; sleep 1; done

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shop.public.orders --from-beginning --timeout-ms 10000 2>/dev/null | jq -r '.op' | sort | uniq -c
   5000 c
      2 r
```

`klab connect` deletes the worker's local folder each time, but a distributed worker keeps nothing that matters there: configs, offsets and statuses are in Kafka. The loop asks once a second until partition 0 of the topic ends at offset 5,002 or more, the two snapshot reads and the 5,000 new orders, and gives up after 90 tries; `kafka-get-offsets.sh` prints `topic:partition:offset`, and `cut -d: -f3` keeps the offset. The consumer then reads everything and stops after 10 seconds with no new record. The counts: **2 `r`**, still only the original snapshot, and **5,000 `c`**, every order inserted while Connect was down. No new snapshot, nothing lost, and here nothing doubled, because the stop was clean.

The slot is active again, but it has not caught up:

```console runnable
$ psql -d shop -Atc "select active, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), confirmed_flush_lsn)) from pg_replication_slots where slot_name = 'shop_orders'"
t|715 kB

$ w=0; until [ "$(psql -d shop -Atc "select pg_wal_lsn_diff(pg_current_wal_lsn(), confirmed_flush_lsn) < 65536 from pg_replication_slots where slot_name = 'shop_orders'")" = t ] || [ $w -ge 90 ]; do w=$((w+1)); sleep 1; done; psql -d shop -Atc "select active, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), confirmed_flush_lsn)) from pg_replication_slots where slot_name = 'shop_orders'"
t|39 kB
```

The connector has sent all 5,000 events, yet the first query shows the unconfirmed WAL larger than before, the earlier 676 kB plus what the server wrote since. Debezium confirms an LSN to the slot only when Connect commits the offsets of the events up to it (its docs: when no offsets are committed, "the connector does not have an opportunity to send the latest retrieved LSN to the database"), and the worker commits every `offset.flush.interval.ms`, 60 seconds.

The second command waits for that commit. Once a second it asks whether less than 64 kB (65,536 bytes) is unconfirmed, and it gives up after 90 tries so a slot that never moves cannot hang the lab; then it prints the figure again. It fell to 39 kB: at Connect's next offset commit the confirmed position jumped forward, and what is left is WAL written after the last position Debezium confirmed. So a slot always trails its connector by up to one commit interval of WAL, and a connector with nothing to commit does not move it at all, which is what the heartbeats below are for.

## Heartbeats

The connector was registered with `heartbeat.interval.ms=10000`. Every 10 seconds it writes a record to a heartbeat topic, `__debezium-heartbeat.<topic.prefix>` (`topic.heartbeat.prefix` is `__debezium-heartbeat`):

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep heartbeat
__debezium-heartbeat.shop

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic __debezium-heartbeat.shop --max-messages 1 --timeout-ms 30000 --formatter-property print.key=true 2>/dev/null
{"serverName":"shop"}	{"ts_ms":1794732358578}
```

The key names the connector's prefix, the value is the time of the heartbeat in milliseconds. Both are plain JSON because the connector turned schemas off for its converters, and those apply to heartbeats too. Without heartbeats (`0`, the default), a connector whose tables do not change sends nothing and commits no new offset. Heartbeats give Connect something to commit, so the offsets and the slot keep moving, and a consumer can tell "nothing changed" from "the connector is stuck".

They are not always enough. The WAL is shared by every database of a PostgreSQL server, but a slot reads one database. If the captured database is quiet and another one is busy, the busy one fills the WAL, and "Debezium then cannot confirm the LSN as replication slots work per-database". Debezium's docs give the fix: **`heartbeat.action.query`**, a statement the connector runs on each heartbeat, writing to a small table that is itself captured, so there is always a recent change to confirm:

```
create table debezium_heartbeat (id int primary key, ts timestamptz);
"heartbeat.action.query": "insert into debezium_heartbeat values (1, now()) on conflict (id) do update set ts = excluded.ts"
"table.include.list": "public.orders,public.debezium_heartbeat"
```

That is a template, not something to run here: with `filtered`, the table must be in `table.include.list` so that it is in the publication.

## A column added

Logical decoding does not carry DDL, but pgoutput sends the table's new shape with the next change after it. Debezium picks it up:

```console runnable
$ psql -d shop -c 'alter table orders add column note text' -c "insert into orders values (5003, 'teapot', 1, 'gift wrap')"
ALTER TABLE
INSERT 0 1

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shop.public.orders --from-beginning --timeout-ms 10000 2>/dev/null | tail -n 1 | jq -c '{op, after}'
{"op":"c","after":{"id":5003,"item":"teapot","qty":1,"note":"gift wrap"}}
```

The consumer reads the whole topic and stops after 10 seconds with no new record, and `tail -n 1` keeps the last event. It has a `note` field; the 5,002 before it do not. With schemaless JSON, consumers simply see a new field and must not fail on it, nor on a field that disappears after a `DROP COLUMN`. With a schema registry, each new shape is a new schema version, and the registry's compatibility rules decide whether it is accepted ([[serialization-and-schemas]]): adding a nullable column is backward compatible, dropping a required one is not. Two changes need care: a **change to the primary key's definition**, for which Debezium's docs give a procedure (put the database or the application into read-only mode, let Debezium process the remaining events, stop it, change the key, go back to read/write, restart it), and a **column type change**, which old consumers may not parse.

## Retiring a connector

Deleting a connector removes its config and halts its tasks, in Connect's words "halting all tasks and deleting its configuration". It does not touch PostgreSQL:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X DELETE localhost:8083/connectors/orders
204

$ psql -d shop -c 'select slot_name, active from pg_replication_slots' -c 'select pubname from pg_publication'
  slot_name  | active 
-------------+--------
 shop_orders | t
(1 row)

   pubname   
-------------
 shop_orders
(1 row)
```

`204` is "no content": the connector is gone. Yet the slot still says `active` `t`. The DELETE returns before the worker has finished stopping the task, so for a moment the task's replication connection is still open. Either way the slot is left behind, and once nothing reads it, it holds every byte of WAL written from then on, for ever. Debezium can drop it itself on a clean stop with `slot.drop.on.stop=true`, but its docs say to "set to true in only testing or development environments", since a dropped slot lets PostgreSQL discard WAL the connector would need to resume. So retiring a connector is three steps: the slot, the publication, and the offsets.

```console runnable
$ psql -d shop -c "select pg_drop_replication_slot('shop_orders')" -c 'drop publication shop_orders'
ERROR:  replication slot "shop_orders" is active for PID 88749
DROP PUBLICATION

$ w=0; until [ "$(psql -d shop -Atc "select active from pg_replication_slots where slot_name = 'shop_orders'")" = f ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done; psql -d shop -c "select pg_drop_replication_slot('shop_orders')"
 pg_drop_replication_slot 
--------------------------
 
(1 row)
```

Run straight after the DELETE, the drop is refused: `pg_drop_replication_slot` will not drop a slot that a process still streams from, and names that process (the PID differs on every run). psql does not stop at an error unless `ON_ERROR_STOP` is set, so it went on to the second `-c` and dropped the publication.

The next command waits for the task to let go of the slot. Once a second it asks whether the slot is still `active`, until it says `f`, and it gives up after 60 tries so a slot that stays active cannot hang the lab; then it drops the slot. This time `pg_drop_replication_slot` succeeds. It returns nothing (its type is `void`), so psql prints one row with an empty value.

And the third: the connector's offsets are still in `connect-offsets`, under the connector's name and `{"server": "shop"}`. A new connector with the same name would find them, take no snapshot, and ask its new slot for an LSN from before that slot existed; PostgreSQL 15 and later then stream from the new slot's own position, so everything in between is skipped without a word. Either give a new connector a new name, or, before deleting, stop it (`PUT /connectors/orders/stop`) and reset its offsets (`DELETE /connectors/orders/offsets`), the [[kafka-connect]] way.

```console runnable
$ klab stop
stopped
```

```mistakes
- **Deleting a connector and leaving its slot.** The slot holds WAL until the disk fills. Drop the slot, and the publication if nothing else reads it.
- **Running without max_slot_wal_keep_size on a database you care about.** One forgotten slot can stop the whole server.
- **Expecting each event exactly once.** Offsets are committed on an interval; after a crash the events since the last commit come again.
- **Turning on heartbeats and expecting them to fix WAL growth from other databases.** They need heartbeat.action.query writing to a captured table.
- **Recreating a connector under its old name after resetting the slot.** It finds its old offsets in connect-offsets, takes no snapshot, and on PostgreSQL 15 and later silently skips everything between its old offset and the new slot.
- **Dropping the slot the moment the connector is deleted.** The task may still hold it for a second or two; wait until active is f.
- **Assuming consumers will cope with a schema change.** Adding a nullable column is usually safe; a key change or a type change needs a plan.
```

## Practice

```quiz
id: oc-offsets-where
question: Where does a Debezium connector on a distributed worker keep the LSN it resumes from?
options:
  - Only in the replication slot
  - In a file next to the worker
  - text: In Connect's offsets topic; on a start it asks the slot to stream from that LSN
    correct: true
  - In the topic it writes the events to
explain: The slot holds the WAL; the offsets say where in it to resume. By default Debezium does not check that the slot agrees.
```

```quiz
id: oc-down
question: Connect is down for a day while the captured tables keep changing. What does PostgreSQL do?
options:
  - It discards the changes, and the connector takes a new snapshot
  - It blocks writes to the captured tables
  - text: It keeps all the WAL from the slot's restart_lsn on, so the connector can send every change when it returns
    correct: true
  - It buffers the changes in the publication
explain: Unless max_slot_wal_keep_size or idle_replication_slot_timeout invalidates the slot first.
```

```quiz
id: oc-duplicates
question: A Connect worker is killed with SIGKILL 50 seconds after its last offset commit. What happens when it starts again?
options:
  - The connector takes a new snapshot
  - Events from the last 50 seconds are lost
  - text: The connector resumes from the last committed offset, so the events of those 50 seconds are sent again
    correct: true
  - Nothing; Debezium deduplicates by LSN
explain: Debezium is at-least-once; it has no deduplication layer.
```

```quiz
id: oc-heartbeat-query
question: A quiet captured database shares a PostgreSQL server with a very busy one, and the connector's slot keeps holding more and more WAL. What fixes it?
options:
  - heartbeat.interval.ms alone
  - A second slot for the busy database
  - text: heartbeat.interval.ms with heartbeat.action.query writing to a small captured table
    correct: true
  - slot.drop.on.stop=true
explain: The connector needs a change of its own to confirm; the action query makes one on every heartbeat.
```

```quiz
id: oc-delete
question: You delete a Debezium connector through the REST API. What is left?
options:
  - Nothing; Connect drops the slot
  - text: Its topics, and also the slot, the publication and the connector's offsets in connect-offsets
    correct: true
  - Only the topics
  - The slot only if slot.drop.on.stop is true
explain: Drop the slot and publication in PostgreSQL, and reset the offsets if the name will be reused.
```

```command
id: oc-held-query
question: In psql, which expression gives the number of bytes of WAL between the end of the WAL now and a slot's restart_lsn?
accept:
  - pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)
pattern: '^pg_wal_lsn_diff\(\s*pg_current_wal_lsn\(\)\s*,\s*restart_lsn\s*\)$'
placeholder: pg_wal_lsn_diff(…)
```

```task
id: oc-resume
title: Bring the pipeline back
goal: |
  The connector `orders` (Debezium, distributed worker) captured the two rows of `orders` into `shop.public.orders`, and then Connect went down. While it was down, orders 3, 4 and 5 were placed. Bring the pipeline back so that the three new orders reach the topic, without a new snapshot.
setup: |
  @include shared/cdc.sh
  fresh_connect distributed
  drop_slot shop_orders
  sql 'drop publication if exists shop_orders'
  drop_topic shop.public.orders
  drop_topic __debezium-heartbeat.shop
  sql 'drop table if exists orders'
  sql "create table orders (id int primary key, item text, qty int); insert into orders values (1, 'kettle', 1), (2, 'mug', 4)"
  put_connector orders '{"connector.class":"io.debezium.connector.postgresql.PostgresConnector","database.hostname":"localhost","database.port":"5432","database.user":"learner","database.password":"learner","database.dbname":"shop","topic.prefix":"shop","plugin.name":"pgoutput","slot.name":"shop_orders","publication.name":"shop_orders","publication.autocreate.mode":"filtered","table.include.list":"public.orders","key.converter":"org.apache.kafka.connect.json.JsonConverter","key.converter.schemas.enable":"false","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false"}'
  wait_running orders
  wait_records shop.public.orders 2
  n=0
  until [ "$(curl -s localhost:8083/connectors/orders/offsets | jq '.offsets | length' 2>/dev/null)" = 1 ]; do n=$((n+1)); [ "$n" -ge 120 ] && break; sleep 1; done
  klab stop >/dev/null 2>&1 || true
  wait_inactive shop_orders
  sql "insert into orders values (3, 'teapot', 1), (4, 'tray', 2), (5, 'spoon', 6)"
hints:
  - "`klab status` says what runs. The connector's config is kept in Kafka, so it needs no new registration."
  - "`curl -s localhost:8083/connectors/orders/status` shows when it is running again."
checks:
  - name: The three new orders reached the topic as creates
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic shop.public.orders --from-beginning --timeout-ms 8000 2>/dev/null | jq -r 'select(.op == "c") | .after.id' | sort -nu | paste -sd' ' -
    expect: 3 4 5
    within: 90
  - name: The snapshot was not taken again
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic shop.public.orders --from-beginning --timeout-ms 8000 2>/dev/null | jq -r 'select(.op == "r") | .after.id' | sort -nu | paste -sd' ' -
    expect: 1 2
  - name: The slot is in use again
    run: psql -d shop -Atc "select active from pg_replication_slots where slot_name = 'shop_orders'"
    expect: t
    within: 30
solution: |
  klab connect distributed
```

```task
id: oc-retire
title: Retire a connector properly
goal: |
  The connector that read the table `legacy` was deleted from Connect last month, but nobody cleaned up PostgreSQL. Its replication slot and its publication are both named `legacy_orders`, and the slot has been holding WAL ever since. Remove both. Leave the slot `billing` alone: its connector still exists.
setup: |
  @include shared/cdc.sh
  drop_slot legacy_orders
  drop_slot billing
  sql 'drop publication if exists legacy_orders'
  sql 'drop publication if exists billing'
  sql 'drop table if exists legacy'
  sql 'drop table if exists invoices'
  sql 'create table legacy (id int primary key, v text); create table invoices (id int primary key, v text)'
  sql 'create publication legacy_orders for table legacy; create publication billing for table invoices'
  sql "select pg_create_logical_replication_slot('legacy_orders', 'pgoutput')"
  sql "select pg_create_logical_replication_slot('billing', 'pgoutput')"
  sql "insert into legacy select g, 'x' from generate_series(1, 2000) g"
hints:
  - "`pg_replication_slots` and `pg_publication` list what exists."
  - "`select pg_drop_replication_slot('NAME')` drops a slot; `drop publication NAME` a publication."
checks:
  - name: The slot legacy_orders is gone
    run: psql -d shop -Atc "select count(*) from pg_replication_slots where slot_name = 'legacy_orders'"
    expect: "0"
  - name: The publication legacy_orders is gone
    run: psql -d shop -Atc "select count(*) from pg_publication where pubname = 'legacy_orders'"
    expect: "0"
  - name: The slot billing and its publication remain
    run: psql -d shop -Atc "select (select count(*) from pg_replication_slots where slot_name = 'billing') || ' ' || (select count(*) from pg_publication where pubname = 'billing')"
    expect: 1 1
solution: |
  psql -d shop -c "select pg_drop_replication_slot('legacy_orders')" -c 'drop publication legacy_orders'
```
