---
id: the-failure-drill
title: The failure drill and the review
summary: "A pipeline is proven by breaking it. With every stage running, this lesson kills the worker without warning, keeps taking orders, stops Kafka Connect, takes more orders, and reads where each backlog waits: in PostgreSQL's WAL behind the replication slot, and in the share group. Then it brings both back and proves, with counts that must match, that every order was fulfilled once and the poison orders went to the dead-letter queue and nowhere else, and replays the whole queue to show that redelivery changes nothing. It ends with a review of every choice against the modules that taught it, and how the same pipeline would be built on RabbitMQ, NATS JetStream, Pulsar and a cloud provider."
minutes: 45
objectives:
  - Kill the share-group worker and stop Kafka Connect while orders keep arriving, and say where each backlog is held
  - Read the WAL a replication slot holds, the share group's lag and the pipeline's counts during an outage
  - Bring Connect and the worker back and prove, by invariants, that nothing was lost or doubled
  - Reset the share group to replay every order and show that the idempotent worker fulfils nothing twice
  - Review each design choice against the module that taught it, and name what production would change
  - Say how the pipeline would be built on RabbitMQ, NATS JetStream, Pulsar and AWS, and when you would pick each
sources:
  - title: "Debezium 3.7: PostgreSQL connector"
    url: https://debezium.io/documentation/reference/3.7/connectors/postgresql.html
  - title: "Kafka 4.4 design: the share consumer"
    url: https://kafka.apache.org/44/design/design/
  - title: "PostgreSQL 18: pg_replication_slots"
    url: https://www.postgresql.org/docs/18/view-pg-replication-slots.html
  - title: "Debezium 3.7: Debezium Server"
    url: https://debezium.io/documentation/reference/3.7/operations/debezium-server.html
  - title: "RabbitMQ: quorum queues"
    url: https://www.rabbitmq.com/docs/quorum-queues
  - title: "RabbitMQ: streams"
    url: https://www.rabbitmq.com/docs/streams
  - title: "NATS JetStream: acknowledgment"
    url: https://docs.nats.io/learn/jetstream/acknowledgment
  - title: "NATS JetStream: streams"
    url: https://docs.nats.io/nats-concepts/jetstream/streams
  - title: "Apache Pulsar: messaging concepts"
    url: https://pulsar.apache.org/docs/next/concepts-messaging/
  - title: "Pulsar IO: Debezium source connector"
    url: https://pulsar.apache.org/docs/next/io-cdc-debezium/
  - title: "Pulsar Functions overview"
    url: https://pulsar.apache.org/docs/next/functions-overview/
  - title: "AWS DMS: Kinesis Data Streams as a target"
    url: https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Target.Kinesis.html
  - title: "Amazon SQS: dead-letter queues"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-dead-letter-queues.html
  - title: "AWS Lambda: using Lambda with Amazon SQS"
    url: https://docs.aws.amazon.com/lambda/latest/dg/with-sqs.html
  - title: "Google Cloud Datastream overview"
    url: https://docs.cloud.google.com/datastream/docs/overview
---

## The whole pipeline, running

Rebuild everything, including the flaky order and the poison order:

```sh runnable
mkdir -p ~/lab/capstone
cat > ~/lab/capstone/capstone.sh <<'CAPSTONE'
@include shared/capstone.sh
CAPSTONE
. ~/lab/capstone/capstone.sh
cap_upto all
```

`cap_upto all` runs every stage of the last three lessons and returns when the sink file has every fulfilment. The starting line:

```console runnable
$ cap_status
orders in PostgreSQL      7
order events in Kafka     7
enriched orders           7
fulfilments in PostgreSQL 6
lines in fulfilled.txt    6
dead letters              1

$ klab status
default node: localhost:9092
Connect: http://localhost:8083

$ pgrep -fa 'capstone/[o]ut' | awk '{print $NF}'
Enrich
Worker
```

`klab status` lists what runs: the default node and klab's Connect. `pgrep -fa` prints the process id and the full command line of every match; `awk '{print $NF}'` keeps the last field, the class name. The `[o]` in the pattern matches the letter o, so the pattern does not match its own text: `pgrep` never lists itself, but a shell running a script that contains the pattern has that text on its command line, and would match `capstone/out`. Seven orders, six fulfilled, one dead letter: everything accounted for.

## The worker dies

Not a clean stop: `SIGKILL`, as an out-of-memory kill or a lost machine would do it. No shutdown hook, no last commit, no `close()`:

```console runnable
$ pkill -9 -f 'capstone/out Worker'

$ pgrep -fc 'capstone/[o]ut Worker'
0
```

The shop does not know and does not care. Twenty more orders, from `generate_series`, all valid:

```console runnable
$ psql -d shop -c "insert into orders select g, 1 + g % 3, 'mug', 1 + g % 4, 600 from generate_series(2001, 2020) g"
INSERT 0 20

$ cap_wait_eq 'cap_enriched | wc -l' 27; cap_status
orders in PostgreSQL      27
order events in Kafka     27
enriched orders           27
fulfilments in PostgreSQL 6
lines in fulfilled.txt    6
dead letters              1
```

- **`generate_series(2001, 2020) g`**: the numbers 2001 to 2020 as rows; each becomes an order, for customer `1 + g % 3` (1, 2 or 3), with a quantity of `1 + g % 4` (1 to 4).
- **`cap_wait_eq 'cap_enriched | wc -l' 27`**: the helper's bounded wait, until the enriched count is 27; it gives up after 90 tries.

CDC and Streams carried on: 27 orders, 27 events, 27 enriched. The fulfilments stopped at 6. The 20 new orders wait in `orders.enriched`, held by the share group:

```console runnable
$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group fulfil

GROUP           TOPIC           PARTITION  START-OFFSET  LAG
fulfil          orders.enriched 0          3             10
fulfil          orders.enriched 1          0             5
fulfil          orders.enriched 2          2             8

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group fulfil --state

GROUP           COORDINATOR (ID)          STATE           #MEMBERS
fulfil          localhost:9092  (1)       Stable          1
```

- **`START-OFFSET`** stays where it was when the worker died, here 3, 0 and 2, although every order from 1001 to 1007 is done; as the last lesson showed, it can lag behind records that are already done, so it says little on its own. **`LAG`**, summed over the partitions, is 10 + 5 + 8 = 23, for twenty unfulfilled orders. Share-group lag counts offsets, and on this transactional topic some offsets are commit markers: the twenty orders went 9, 4 and 7 to the three partitions, and each partition has one marker after them, so 10 = 9 + 1, 5 = 4 + 1 and 8 = 7 + 1. So read it as "about 20", not as a record count ([[monitoring]]).
- **`STATE Stable`, 1 member**, for now: the broker does not know yet that the worker is dead. It finds out when the member sends no heartbeat for `group.share.session.timeout.ms` (45 seconds by default), and the group becomes `Empty`. A record the dead worker had acquired would stay locked until its 30-second acquisition lock expired, then go to the next member. This worker died between batches, with nothing acquired.

## Connect goes down too

Now the CDC and sink stage. `klab stop` stops Connect cleanly (SIGTERM), which commits the connectors' offsets on the way down; the default node is not klab's to stop, and stays up:

```console runnable
$ klab stop
stopped

$ klab status
default node: localhost:9092
```

Thirty more orders, one of them poison:

```console runnable
$ psql -d shop -c "insert into orders select g, 1 + g % 3, 'kettle', 1 + g % 2, 2500 from generate_series(3001, 3029) g" -c "insert into orders values (3030, 2, 'kettle', 0, 2500)"
INSERT 0 29
INSERT 0 1

$ cap_status
orders in PostgreSQL      57
order events in Kafka     27
enriched orders           27
fulfilments in PostgreSQL 6
lines in fulfilled.txt    6
dead letters              1
```

The 30 new orders are in PostgreSQL and nowhere else. They are not lost: the replication slot keeps every WAL record from the connector's confirmed position on.

```console runnable
$ psql -d shop -c "select slot_name, active, wal_status, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), confirmed_flush_lsn)) as unconfirmed from pg_replication_slots"
 slot_name | active | wal_status | unconfirmed 
-----------+--------+------------+-------------
 capstone  | f      | reserved   | 13 kB
(1 row)
```

- **`active f`**: no one is reading the slot.
- **`wal_status reserved`**: the WAL it needs is still there.
- **`unconfirmed`**: the WAL written since the connector last confirmed, which holds the 30 orders: 13 kB here, a number that varies with whatever else the database wrote.

So during the outage the pipeline's backlog is in two places, each held by the system that must not lose it:

| Where | What | Held by | Until |
| --- | --- | --- | --- |
| PostgreSQL's WAL | orders 3001 to 3030 | the slot `capstone` | Debezium confirms them |
| `orders.enriched` | orders 2001 to 2020 | the share group `fulfil` (start offset, record states) | a worker acknowledges them |

The first has a limit: an inactive slot holds WAL until the disk under `pg_wal` is full, unless `max_slot_wal_keep_size` or `idle_replication_slot_timeout` gives up on it first, and then the connector cannot resume ([[change-data-capture]]). The second is bounded by the topic's retention: records deleted before a worker gets to them are gone. In production both are alarms: an inactive slot with growing WAL, and share-group lag that only grows ([[monitoring]]).

## Connect comes back

```console runnable
$ klab connect distributed
Connect (distributed) up: http://localhost:8083

$ curl -s localhost:8083/connectors | jq -c .
["capstone-cdc","capstone-sink"]

$ cap_wait_running capstone-cdc; cap_wait_offset shop.public.orders 57; cap_wait_eq 'cap_enriched | wc -l' 57; cap_status
orders in PostgreSQL      57
order events in Kafka     57
enriched orders           57
fulfilments in PostgreSQL 6
lines in fulfilled.txt    6
dead letters              1
```

The three helper waits run one after the other: until the connector is running, until `shop.public.orders` has 57 events, until 57 orders are enriched, each giving up after 90 tries. Nothing was registered again: the worker read both connectors' configs from `connect-configs` and started them. Debezium read its LSN from `connect-offsets`, found the slot at that position, and streamed the 30 orders the WAL had kept. Were they sent once each?

```console runnable
$ kcat -b localhost:9092 -C -t shop.public.orders -e -q -f '%s\n' 2>/dev/null | jq -r '.op' | sort | uniq -c
     57 c

$ kcat -b localhost:9092 -C -t shop.public.orders -e -q -f '%k\n' 2>/dev/null | sort | uniq -d | wc -l
0
```

57 creates and no snapshot reads: the connector resumed rather than starting over. `uniq -d` prints only keys that appear more than once: none. A clean stop committed the offsets; after a crash, Debezium could have resent the events since its last offset commit, and the next stages would have had to cope, as the replay below shows they can.

Streams priced the 30 orders the moment they arrived. The sink is running too, with nothing new to write: no new fulfilments, because there is still no worker.

## The worker comes back

```console runnable
$ nohup java -Xmx64m -cp "/opt/kafka/libs/*:$(ls /opt/kafka-plugins/debezium-connector-postgres/postgresql-*.jar):$HOME/lab/capstone/out" Worker >> ~/lab/capstone/worker.log 2>&1 < /dev/null &

$ cap_wait_eq "cap_sql 'select count(*) from fulfilments'" 55; cap_wait_eq "wc -l < $HOME/lab/capstone/fulfilled.txt" 55; cap_status
orders in PostgreSQL      57
order events in Kafka     57
enriched orders           57
fulfilments in PostgreSQL 55
lines in fulfilled.txt    55
dead letters              2
```

The two waits, each giving up after 90 tries, hold until the table and then the file have 55 fulfilments. The new worker joined `fulfil`, and the share group handed it everything that was not done: the 20 orders from the first outage and the 30 from the second. 49 were fulfilled, 3030 was rejected. `55 = 6 + 20 + 29`.

## The proof

Counts that match are not enough; the same ids must match. Four invariants, each of which must hold whatever the timing was:

```console runnable
$ psql -d shop -Atc 'select count(*) from orders o left join fulfilments f on f.order_id = o.id where o.qty > 0 and f.order_id is null'
0

$ psql -d shop -Atc 'select count(*) from fulfilments f join orders o on o.id = f.order_id where o.qty <= 0'
0

$ diff <(psql -d shop -Atc 'select order_id from fulfilments order by order_id') <(jq -r '.after.order_id' ~/lab/capstone/fulfilled.txt | sort -n) && echo 'file = table'
file = table

$ kcat -b localhost:9092 -C -t dlq.orders -e -q -f '%k\n' 2>/dev/null | paste -sd' ' -
1007 3030
```

1. **No good order is unfulfilled.** The left join finds orders with a positive quantity and no fulfilment row: none. Nothing was lost.
2. **No bad order is fulfilled.** None of the orders with a quantity of 0 or less has a row.
3. **The file is the table.** `diff <(A) <(B)` compares the output of two commands (the shell runs each `<(...)` and passes its output as a file); it prints nothing when they are identical, and `&&` then prints `file = table`. Every fulfilment is in the file, once, and nothing else is. Nothing was doubled.
4. **The DLQ holds exactly the poison orders**: 1007 and 3030.

And "once" in the table is not luck: `order_id` is the primary key, so a second row for an order cannot exist.

## Replay everything

The worker is at-least-once. To see that redelivery is harmless, deliver every order again. Stop the worker cleanly this time, so it leaves the group at once:

```console runnable
$ pkill -f 'capstone/out Worker'

$ w=0; while pgrep -f 'capstone/[o]ut Worker' >/dev/null && [ $w -lt 30 ]; do w=$((w+1)); sleep 1; done; tail -n 1 ~/lab/capstone/worker.log
worker stopped

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group fulfil --topic orders.enriched --to-earliest --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
fulfil          orders.enriched 0          0
fulfil          orders.enriched 1          0
fulfil          orders.enriched 2          0
```

- **`pkill -f`** sends SIGTERM; the shutdown hook finishes the batch, commits and closes, and the worker prints `worker stopped`. The loop waits until no worker is left, giving up after 30 tries, and `tail -n 1` shows the log's last line.
- **`--reset-offsets --to-earliest --execute`** moves the group's start offset back to 0 on every partition and discards its record states. The tool refuses while the group has members ("instances must be inactive"), which is why the worker had to stop first ([[share-groups]]).

Start a worker with its own log, and wait until it has seen every good order:

```console runnable
$ nohup java -Xmx64m -cp "/opt/kafka/libs/*:$(ls /opt/kafka-plugins/debezium-connector-postgres/postgresql-*.jar):$HOME/lab/capstone/out" Worker >> ~/lab/capstone/replay.log 2>&1 < /dev/null &

$ cap_wait_eq "grep -c 'already fulfilled' $HOME/lab/capstone/replay.log" 55; grep -c ' fulfilled (' ~/lab/capstone/replay.log; grep -c 'already fulfilled' ~/lab/capstone/replay.log; grep -c rejected ~/lab/capstone/replay.log
55
55
2

$ cap_status
orders in PostgreSQL      57
order events in Kafka     57
enriched orders           57
fulfilments in PostgreSQL 55
lines in fulfilled.txt    55
dead letters              4
```

The wait gives up after 90 tries. The three counts are the lines with ` fulfilled (`, with `already fulfilled`, and with `rejected`. All 57 orders came again: 55 found already fulfilled and 2 rejected. `' fulfilled ('` matches every fulfilment line, new or not, since `already fulfilled (` contains it, and `'already fulfilled'` only the repeats: both 55, so not one order was fulfilled anew. `fulfilments` and the file are unchanged. The flaky order was released once more on its first new delivery, and then found already fulfilled.

The DLQ went from 2 to 4: the poison orders were rejected again, and the broker copied them again. A replay re-dead-letters what was already dead-lettered; whoever reads the DLQ must deduplicate by the original topic, partition and offset in the `__dlq.errors.*` headers, or the order id in the copied key.

## Review: every choice, and what taught it

| Choice | Instead of | Why | Module |
| --- | --- | --- | --- |
| Debezium reads the WAL | the application sending events (dual write) | a dual write loses or invents events when one side fails | [[change-data-capture]] |
| `publication.autocreate.mode=filtered` | `all_tables` | the learner is not a superuser | [[change-data-capture]] |
| Connect in distributed mode | standalone | configs and offsets survive a restart in Kafka topics | [[kafka-connect]] |
| One partition for the CDC topics | more | one Debezium task writes them; order per key needs nothing more | [[topic-design]] |
| Compacted `shop.public.customers` | delete retention | it is read as a table, rebuilt from the topic at every start | [[compaction-and-tables]] |
| GlobalKTable, in memory, left join | KTable with a repartition, inner join | no co-partitioning, no lost orders, no native memory | [[kafka-streams-basics]], [[streams-state-and-windows]] |
| `exactly_once_v2` and `read_committed` downstream | at-least-once Streams | no doubled order in `orders.enriched`, ever | [[transactions-and-exactly-once]] |
| A share group | a consumer group | workers scale past the partition count, records retried one by one | [[share-groups]] |
| An idempotent insert keyed by order id | a plain insert or a produce | at-least-once delivery becomes once in effect | [[consumer-patterns]] |
| REJECT for bad data, RELEASE for transient errors, limit 3 | retrying everything | poison goes straight to the DLQ; retries are bounded | [[consumer-patterns]], [[share-groups]] |
| The broker's share-group DLQ, record copied | a hand-built dead-letter topic | no code, and the original record kept | [[share-groups]] |
| The fulfilment published by CDC of its table | the worker producing it | the event exists exactly when the row does: the outbox | [[change-data-capture]] |
| FileStreamSink with StringConverter | a real sink | the lab has no JDBC or S3 sink; text in, text out | [[kafka-connect]] |
| Plain JSON without schemas | Avro or Protobuf with a registry | readable in a lesson; no contract between the stages | [[serialization-and-schemas]] |

What production changes, in order of importance:

- **Three brokers**, replication factor 3, `min.insync.replicas=2`, for every topic and for Connect's, Streams' and the share coordinator's internal topics ([[replication-and-isr]], [[a-three-node-cluster]]). This pipeline on one node has no answer to a broker failure: everything waits until it is back.
- **Schemas** between the stages, with compatibility rules, so a column added to `orders` cannot break `Enrich` ([[serialization-and-schemas]]).
- **A real sink that upserts by key**, such as a JDBC sink in upsert mode, so a Connect crash that resends events cannot double a row downstream. The FileStreamSink only appends; it was safe here because Connect stopped cleanly.
- **Alerts** on the slot's inactive time and held WAL, connector and task states, Streams' state, and share-group lag ([[monitoring]]), and `max_slot_wal_keep_size` so a dead connector cannot fill the database's disk.
- **A database outage plan for the worker.** It releases a record on an `SQLException`, and after three deliveries the broker dead-letters it. During a ten-minute outage every order would end in the DLQ. A worker that sees the database down should stop polling and wait (the consumer-group answer of [[consumer-patterns]] was `pause()`), and the DLQ should be replayable, which the copied records make possible.
- **Security**: TLS and SASL on the listeners, ACLs per stage, the database password out of the connector config ([[security]]).
- **More of each stage**: more Streams instances (up to one per input partition), more workers (as many as the load needs, since a share group is not limited by partitions), and more Connect workers in the same group.

## How others would build it

The same shop, on each of the other platforms of this course. Product claims are from each one's own documentation.

| Stage | Kafka (this module) | RabbitMQ | NATS JetStream | Pulsar | AWS |
| --- | --- | --- | --- | --- | --- |
| CDC in | Debezium on Connect | Debezium Server, `rabbitmq` sink | Debezium Server, `nats-jetstream` sink | Pulsar IO Debezium source | DMS to Kinesis, or Debezium on MSK Connect |
| Enrich | Kafka Streams, global table | a consumer service with its own cache | a service, customers in a KV bucket | Pulsar Functions | Lambda or Managed Service for Apache Flink |
| Work queue | share group | quorum queue | work-queue stream, pull consumer | Shared subscription | SQS |
| Retries | RELEASE, `share.delivery.count.limit` | requeue, delivery limit 20 | nak, `MaxDeliver` | negative ack, `maxRedeliverCount` | visibility timeout, `maxReceiveCount` |
| Dead letters | `dlq.` topic, by the broker | dead-letter exchange | none built in: an advisory | `<topic>-<subscription>-DLQ` | DLQ queue, redrive |
| Replay | reset the share group | only from a stream, not a queue | from the stream, by sequence or time | reset the subscription's cursor | none in SQS; Kinesis by sequence or time |
| Sink out | Connect sink | a consumer | a consumer | Pulsar IO sink | Firehose, or Lambda |

What the rows say:

- **The CDC stage does not change much.** Debezium runs without Kafka as Debezium Server, which "streams change events from a source database directly to messaging and storage systems without requiring Apache Kafka", with sinks for RabbitMQ (`debezium.sink.type=rabbitmq`, "publishing captured change events to a configured RabbitMQ Stream"), NATS JetStream (`nats-jetstream`), Pulsar, Kinesis, Pub/Sub and others ([Debezium Server](https://debezium.io/documentation/reference/3.7/operations/debezium-server.html)). It is one process per source, with its offsets in a file or a store, and no Connect cluster to fail over to. Pulsar runs Debezium inside Pulsar IO and keeps its offsets in a Pulsar topic ([Pulsar IO](https://pulsar.apache.org/docs/next/io-cdc-debezium/)).
- **RabbitMQ** has the work queue, not the middle. A quorum queue counts deliveries, "Starting with RabbitMQ 4.0, the delivery limit for quorum queues defaults to 20", and past it the message is "dead-lettered (if a DLX is configured)"; for dead letters that survive a crash, set `dead-letter-strategy` to `at-least-once` with `overflow` `reject-publish` ([quorum queues](https://www.rabbitmq.com/docs/quorum-queues)). Enrichment is a service that consumes, looks the customer up, and publishes again; RabbitMQ has no stream processor and no table. An acked message is gone, so replaying the fulfilment queue is not possible unless the events also went to a RabbitMQ stream, which keeps a log with offsets ([streams](https://www.rabbitmq.com/docs/streams)). [[rabbitmq-compared]] runs the work queue side by side.
- **NATS JetStream** has the richest acknowledgements: ack, nak (optionally after a delay), term ("This message can never be handled"), and in-progress ([acknowledgment](https://docs.nats.io/learn/jetstream/acknowledgment)), one for one with ACCEPT, RELEASE, REJECT and RENEW. The queue is a stream with `WorkQueuePolicy` retention, which deletes each message once acked ([streams](https://docs.nats.io/nats-concepts/jetstream/streams)). "JetStream has no built-in dead-letter queue": a worker past `MaxDeliver` leaves the message in the stream and the server publishes an advisory, so the DLQ is code that listens for advisories. The customers could live in a NATS KV bucket that the enrichment service reads. [[nats-jetstream-compared]] has the details.
- **Pulsar** is the closest match. A Shared subscription hands out messages to many consumers without ordering, negative acks redeliver after a delay, and messages past `maxRedeliverCount` go to a dead letter topic named `<topicname>-<subscriptionname>-DLQ` ([messaging concepts](https://pulsar.apache.org/docs/next/concepts-messaging/)). The enrichment can run as Pulsar Functions, "a serverless computing framework that runs on top of Pulsar", which can keep state in BookKeeper ([functions](https://pulsar.apache.org/docs/next/functions-overview/)). It is also more to run: brokers, BookKeeper and a metadata store ([[pulsar-and-the-rest]]).
- **AWS** splits the pipeline across services. DMS captures PostgreSQL into Kinesis Data Streams with an `Operation` of `load`, `insert`, `update` or `delete`, and "Kinesis Data Streams don't support deduplication" ([DMS to Kinesis](https://docs.aws.amazon.com/dms/latest/userguide/CHAP_Target.Kinesis.html)). The work queue is SQS, with a redrive policy whose `maxReceiveCount` moves a message to a dead-letter queue ([SQS DLQ](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-dead-letter-queues.html)), and the worker a Lambda function. AWS gives the same advice as this module: "Lambda event source mappings process each event at least once, and duplicate processing of records can occur", so "we strongly recommend that you make your function code idempotent", and report batch item failures so the good messages of a batch are not retried ([Lambda with SQS](https://docs.aws.amazon.com/lambda/latest/dg/with-sqs.html)). On Google Cloud, Datastream reads the database's log into BigQuery and Cloud Storage ([Datastream](https://docs.cloud.google.com/datastream/docs/overview)), which suits analytics more than a fulfilment queue; Pub/Sub with a dead-letter topic would be the queue. [[cloud-services-compared]] sets the services side by side.
- **Redpanda** speaks the Kafka protocol, so Connect, Debezium and Kafka Streams run against it unchanged; whether a given platform implements share groups (KIP-932) is the question to ask before moving the worker, since they are a new protocol, not part of the client APIs Kafka-compatible systems have copied so far ([[redpanda-compared]]).

When you would pick each, for this pipeline:

- **Kafka** when the events have many readers, need replay, and benefit from tables in topics and exactly-once processing between stages, and you can run brokers, Connect and Streams.
- **RabbitMQ** when the heart of it is the work queue, with routing and priorities, and the events need no replay or stream processing.
- **NATS JetStream** for a small footprint and a work queue with every kind of acknowledgement, when you are willing to write the dead-letter flow and the enrichment as services.
- **Pulsar** when one platform should offer the log, the shared queue and built-in DLQs, and you can operate BookKeeper.
- **A cloud provider's services** when nothing should be operated by you, and the pipeline can live with at-least-once at every hop and idempotent functions.

```mistakes
- **Drilling with clean stops only.** A clean stop commits; a crash does not. Kill the worker with -9 to test what production will do to it.
- **Proving a pipeline with counts alone.** Equal counts can hide one lost and one doubled. Compare the ids.
- **Resetting a share group with a member still in it.** The tool refuses; stop the workers first.
- **Treating share-group lag as a record count on a transactional topic.** Commit markers take offsets; it is an estimate.
- **Forgetting the slot during an outage.** An inactive slot holds WAL until the database's disk is full; alert on it and cap it.
- **Replaying without expecting the DLQ to grow.** Poison records are rejected again; readers of the DLQ must deduplicate.
- **Calling the pipeline exactly-once.** Only the Streams hop is; the rest is at-least-once made safe by keys.
```

## Practice

```quiz
id: fd-backlog
question: Connect is stopped and orders keep arriving. Where are the new orders until it comes back?
options:
  - In the orders topic, unread
  - In Connect's memory
  - text: In PostgreSQL's WAL, kept by the replication slot from the connector's confirmed position on
    correct: true
  - Nowhere; they will be picked up by a new snapshot
explain: The slot is inactive, and wal_status says whether the WAL it needs is still there.
```

```quiz
id: fd-worker-backlog
question: The worker is killed. Where are the orders enriched after that, and what keeps them?
options:
  - In the worker's memory, lost
  - text: In orders.enriched, at or above the share group's start offset, until a member acknowledges them
    correct: true
  - In the DLQ, until the worker returns
  - In the Streams state store
explain: Records the dead member had acquired come back when their locks expire.
```

```quiz
id: fd-no-snapshot
question: After Connect restarts, shop.public.orders holds only c events, no r. What does that show?
options:
  - That the snapshot failed
  - text: That the connector resumed from its stored offset and slot instead of taking a new snapshot
    correct: true
  - That Debezium does not snapshot orders
  - That the events were written twice
explain: Its offsets in connect-offsets say the snapshot was done; streaming resumed from the LSN.
```

```quiz
id: fd-proof
question: fulfilments has 55 rows and fulfilled.txt 55 lines. Why does the drill still compare the ids?
options:
  - Because wc -l is unreliable
  - text: Because one lost order and one doubled order would leave the counts equal
    correct: true
  - Because the file has a header line
  - Because the share group renumbers orders
explain: diff of the two sorted id lists catches both.
```

```quiz
id: fd-replay
question: After a reset to earliest, every order is delivered again. Why does fulfilments not change?
options:
  - The share group skips records it has seen before
  - The worker remembers the orders in memory
  - text: Each insert hits the existing primary key and on conflict do nothing inserts nothing
    correct: true
  - Streams removes duplicates
explain: The effect is idempotent, so redelivery is harmless.
```

```quiz
id: fd-dlq-replay
question: The replay also redelivers the two poison orders. What happens to dlq.orders?
options:
  - Nothing; the broker remembers they were dead-lettered
  - text: It gets two more records, copies of the same two orders
    correct: true
  - It is emptied by the reset
  - The poison orders are fulfilled this time
explain: The reset discards the group's record states; readers of the DLQ must deduplicate.
```

```quiz
id: fd-others
question: Which platform's dead-letter handling needs your own code that listens for advisories?
options:
  - RabbitMQ with a dead-letter exchange
  - Pulsar with maxRedeliverCount
  - text: NATS JetStream
    correct: true
  - SQS with a redrive policy
explain: JetStream has no built-in DLQ; the server publishes an advisory when MaxDeliver is reached.
```

```task
id: cap-drill
title: Run the drill
goal: |
  The whole pipeline runs, with orders 1001 to 1007 through it. Run the drill:
  1. Kill the worker with SIGKILL.
  2. Place orders 2001 to 2020: `insert into orders select g, 1 + g % 3, 'mug', 1 + g % 4, 600 from generate_series(2001, 2020) g`.
  3. Stop Connect with `klab stop`.
  4. Place orders 3001 to 3010 (`select g, 1 + g % 3, 'kettle', 1, 2500 from generate_series(3001, 3010) g`) and order 3011 for customer 2, a `kettle` with quantity 0 at 2500.
  5. Start Connect again in distributed mode, and start the worker again, its output appended to `~/lab/capstone/worker.log`.
setup: |
  mkdir -p /home/learner/lab/capstone
  cat > /home/learner/lab/capstone/capstone.sh <<'CAPSTONE'
  @include shared/capstone.sh
  CAPSTONE
  . /home/learner/lab/capstone/capstone.sh
  cap_upto all
hints:
  - "`pkill -9 -f 'capstone/out Worker'` kills it; `klab stop` stops Connect and leaves the node."
  - "`klab connect distributed` brings both connectors back from connect-configs; you do not register them again."
  - "Start the worker with the `nohup java -Xmx64m ...` line of the last lesson."
checks:
  - name: Both connectors are running
    run: for c in capstone-cdc capstone-sink; do curl -s localhost:8083/connectors/$c/status | jq -r '[.connector.state, .tasks[].state] | join(" ")'; done
    expect: |
      RUNNING RUNNING
      RUNNING RUNNING
    within: 90
  - name: One worker runs
    run: pgrep -fc 'capstone/[o]ut Worker'
    expect: "1"
  - name: Every good order is fulfilled, the 30 new ones included, and no bad one
    run: echo "$(psql -d shop -Atc 'select count(*) from fulfilments where order_id between 2001 and 2020 or order_id between 3001 and 3010') $(psql -d shop -Atc 'select count(*) from orders o left join fulfilments f on f.order_id = o.id where o.qty > 0 and f.order_id is null') $(psql -d shop -Atc 'select count(*) from fulfilments f join orders o on o.id = f.order_id where o.qty <= 0')"
    expect: 30 0 0
    within: 120
  - name: The CDC topic has every order once, all streamed, no new snapshot
    run: t=shop.public.orders; echo "$(kcat -b localhost:9092 -C -t $t -e -q -f '%s\n' 2>/dev/null | jq -r '.op' | sort -u | paste -sd' ' -) $(kcat -b localhost:9092 -C -t $t -e -q -f '%k\n' 2>/dev/null | sort | uniq -d | wc -l)"
    expect: c 0
    within: 90
  - name: The sink file is the fulfilments table, each order once
    run: f=/home/learner/lab/capstone/fulfilled.txt; a=$(jq -r '.after.order_id' $f | sort -n); b=$(psql -d shop -Atc 'select order_id from fulfilments order by order_id'); if [ "$a" = "$b" ]; then echo "$(wc -l < $f) lines, file = table"; else echo "file $(echo "$a" | grep -c .) ids, $(echo "$a" | uniq -d | grep -c .) twice; table $(echo "$b" | grep -c .); sink $(curl -s localhost:8083/connectors/capstone-sink/status | jq -r '[.connector.state, .tasks[]?.state] | join(" ")')"; fi
    match: '[0-9]+ lines, file = table'
    within: 90
  - name: The poison order 3011 is in the DLQ, once
    run: kcat -b localhost:9092 -C -t dlq.orders -e -q -f '%k\n' 2>/dev/null | grep -cx 3011
    expect: "1"
    within: 90
solution: |
  pkill -9 -f 'capstone/out Worker'
  psql -d shop -c "insert into orders select g, 1 + g % 3, 'mug', 1 + g % 4, 600 from generate_series(2001, 2020) g"
  klab stop
  psql -d shop -c "insert into orders select g, 1 + g % 3, 'kettle', 1, 2500 from generate_series(3001, 3010) g" -c "insert into orders values (3011, 2, 'kettle', 0, 2500)"
  klab connect distributed
  nohup java -Xmx64m -cp "/opt/kafka/libs/*:$(ls /opt/kafka-plugins/debezium-connector-postgres/postgresql-*.jar):$HOME/lab/capstone/out" Worker >> ~/lab/capstone/worker.log 2>&1 < /dev/null &
```
