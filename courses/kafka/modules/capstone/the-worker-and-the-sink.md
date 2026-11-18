---
id: the-worker-and-the-sink
title: The worker and the sink
summary: "The priced orders now need doing, each one once, whichever worker picks it up. A share group hands them out record by record; a small Java worker fulfils each with an idempotent insert and answers ACCEPT, RELEASE or REJECT, and the broker copies rejected orders to a dead-letter topic. The same Debezium connector then captures the fulfilments, and a FileStreamSink writes them out. This lesson configures the group, writes and runs the worker, adds the sink, and sends a flaky order and a poison order through to see the retry and the dead letter."
minutes: 45
objectives:
  - Configure a share group before its first member joins, with share.auto.offset.reset, share.isolation.level, share.delivery.count.limit and the two dead-letter settings
  - Write a share consumer in explicit acknowledgement mode that answers ACCEPT, RELEASE or REJECT per record and commits with commitSync
  - Make the worker's effect idempotent with a primary key and on conflict do nothing, and record which delivery fulfilled each order
  - Add a FileStreamSink with StringConverter to the running distributed worker, and follow a fulfilment from the table to the file
  - Send a transient failure and a poison record through, and read the retry in the delivery count and the dead letter's headers
sources:
  - title: "KafkaShareConsumer (4.4.0 source and Javadoc)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/KafkaShareConsumer.java
  - title: "ConsumerRecord (4.4.0 source): deliveryCount"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/ConsumerRecord.java
  - title: "KIP-1191: Dead-letter queues for share groups"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1191%3A+Dead-letter+queues+for+share+groups
  - title: "Group configs"
    url: https://kafka.apache.org/44/configuration/group-configs/
  - title: "Kafka Connect: user guide"
    url: https://kafka.apache.org/44/kafka-connect/user-guide/
  - title: "PostgreSQL 18: INSERT, ON CONFLICT"
    url: https://www.postgresql.org/docs/18/sql-insert.html
---

## Rebuild the pipeline so far

Up to and including the Streams stage, with orders 1001 to 1005 enriched:

```sh runnable
mkdir -p ~/lab/capstone
cat > ~/lab/capstone/capstone.sh <<'CAPSTONE'
@include shared/capstone.sh
CAPSTONE
. ~/lab/capstone/capstone.sh
cap_upto streams
```

```console runnable
$ cap_enriched | jq -r '"\(.order_id) \(.tier) \(.total_cents)"'
1001 gold 2250
1002 standard 2400
1003 standard 1800
1004 gold 1080
1005 unknown 2500
```

`cap_enriched` is the helper's `kcat` read of `orders.enriched`, committed records only, sorted; `jq -r` with `\(...)` prints three fields per order.

## The share group's settings

A share group's settings are group configs, set with `kafka-configs.sh` on a group that need not exist yet ([[share-groups]]). Set them before the first worker joins:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name fulfil --alter --add-config share.auto.offset.reset=earliest,share.isolation.level=read_committed,share.delivery.count.limit=3,errors.deadletterqueue.topic.name=dlq.orders,errors.deadletterqueue.copy.record.enable=true
Completed updating config for group fulfil.
```

Five settings, comma-separated in one `--add-config`:

| Setting | Value | Why |
| --- | --- | --- |
| `share.auto.offset.reset` | `earliest` | a new share group starts at `latest` by default, and would skip the five orders already enriched |
| `share.isolation.level` | `read_committed` | `orders.enriched` is written in transactions; the default, `read_uncommitted`, would hand out records of a transaction Streams later aborts, and the worker would fulfil an order that "never happened" |
| `share.delivery.count.limit` | `3` | at most three deliveries per record, then the broker gives up on it; the default is 5, and the broker allows 2 to 10 |
| `errors.deadletterqueue.topic.name` | `dlq.orders` | records the group gives up on are copied there (Kafka 4.4, `share.version=2`) |
| `errors.deadletterqueue.copy.record.enable` | `true` | copy the record's key, value and headers, not only the `__dlq.errors.*` headers, so the dead letter says which order it was |

`read_committed` has a price the Javadoc names: in a share group the isolation level "applies to the entire share group", and "an open transaction blocks the progress of the share group". Streams commits every 100 ms, so its transactions never stay open long.

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name fulfil --describe | awk 'NR > 1 {print $1}' | sort
errors.deadletterqueue.copy.record.enable=true
errors.deadletterqueue.topic.name=dlq.orders
share.auto.offset.reset=earliest
share.delivery.count.limit=3
share.isolation.level=read_committed
```

`--describe` prints a header line, then one line per setting with its sensitivity and synonyms, as it did for the customers topic in the first lesson; `awk 'NR > 1 {print $1}'` skips the header and keeps the first field of each line, `name=value`, and `sort` puts the five in a fixed order.

## The worker

The worker needs PostgreSQL's JDBC driver. Debezium's plugin folder has one; the worker takes it from there instead of installing a second copy:

```console runnable
$ ls /opt/kafka-plugins/debezium-connector-postgres | grep '^postgresql-'
postgresql-42.7.13.jar
```

Version 42.7.13 of the driver, the one Debezium 3.7.1 ships with. The program:

```sh runnable
mkdir -p ~/lab/capstone/out
cat > ~/lab/capstone/Worker.java <<'JAVA'
@include shared/Worker.java
JAVA
```

From the top:

- **The properties**: `bootstrap.servers`, **`group.id`** `fulfil`, the share group to join, and **`share.acknowledgement.mode`** `explicit`. In explicit mode the program must acknowledge every record a poll returned before the next poll, or the next poll throws `IllegalStateException` ([[share-groups]]). The implicit default would accept the whole batch at the next poll, and a worker that needs a different answer per record cannot use it.
- **`DriverManager.getConnection("jdbc:postgresql://localhost:5432/shop", ...)`**: one database connection, in autocommit mode, so each insert is committed when `executeUpdate` returns.
- **The insert**: `insert into fulfilments ... values (?, ?, ?, ?, ?) on conflict (order_id) do nothing`. `on conflict (order_id) do nothing` turns a duplicate key into "0 rows inserted" instead of an error ([INSERT](https://www.postgresql.org/docs/18/sql-insert.html)). `executeUpdate` returns the number of rows inserted, 1 or 0, so the worker knows whether it did the work or someone already had.
- **`new KafkaShareConsumer<>(props, new StringDeserializer(), new StringDeserializer())`**: a share consumer with string keys and values, the deserializers passed in instead of named in the properties.
- **The shutdown hook** sets `running` to false and waits up to ten seconds for the main thread, which finishes its batch, commits, closes the consumer and the connection, and prints `worker stopped`. `close()` "attempts to commit any pending acknowledgements and releases any remaining acquired records". `kill -9` skips all of it; the last lesson does that on purpose.
- **`consumer.subscribe(List.of("orders.enriched"))`**, then the loop: `poll(Duration.ofMillis(500))` returns the records the broker has **acquired** for this member, each under a 30-second acquisition lock.
- **`r.deliveryCount()`** returns an `Optional<Short>`, the number of times this record has been delivered to the group, 1 the first time.

Then one answer per record, the heart of the worker:

| Case | Answer | What the broker does |
| --- | --- | --- |
| the value is not JSON, or `qty` is 0 or less | **REJECT**: "do not release it for another delivery attempt" | archives it, and copies it to `dlq.orders` |
| the item is `flaky-gadget` and this is its first delivery | **RELEASE**: "Release it for another delivery attempt" | makes it available again, with the delivery count one higher |
| otherwise: insert, then | **ACCEPT** | marks it done |
| the insert threw an `SQLException` | **RELEASE** | another try, up to the limit |

The `flaky-gadget` rule is made up: it stands for any failure that a second attempt fixes, a timeout or a lock. A bad quantity is the opposite: retrying it three times only delays the dead letter, so it is rejected at once. A database error is assumed to be transient; after the third delivery, the broker archives the record and copies it to the DLQ anyway. The last lesson comes back to what that means during a database outage.

**`consumer.commitSync()`** after each batch sends the acknowledgements to the broker and waits for the answer. Acknowledging only records the answer in the client; the commit, or the next poll, is what tells the broker. The order matters: **insert first, acknowledge second.** A crash between the two leaves an order fulfilled but unacknowledged; its lock expires, it comes back, and the insert does nothing. The opposite order would lose the order instead.

Compile it and start it with a 64 MB heap:

```console runnable
$ javac -cp '/opt/kafka/libs/*' -d ~/lab/capstone/out ~/lab/capstone/Worker.java

$ nohup java -Xmx64m -cp "/opt/kafka/libs/*:$(ls /opt/kafka-plugins/debezium-connector-postgres/postgresql-*.jar):$HOME/lab/capstone/out" Worker >> ~/lab/capstone/worker.log 2>&1 < /dev/null &

$ w=0; until [ "$(psql -d shop -Atc 'select count(*) from fulfilments')" = 5 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done; cat ~/lab/capstone/worker.log
worker started
order 1001 fulfilled (delivery 1)
order 1002 fulfilled (delivery 1)
order 1003 fulfilled (delivery 1)
order 1004 fulfilled (delivery 1)
order 1005 fulfilled (delivery 1)
```

- **The class path** is Kafka's jars, the JDBC driver (`$(ls ...)` puts its full name in), and `out`.
- **The loop** waits until `fulfilments` has five rows, then prints the log. It gives up after 60 tries, so a worker that fulfils nothing cannot hang the lab.
- **The log**: `worker started`, then one line per order, every one on its first delivery. Here they came partition by partition, in offset order within each: 1001 and 1002 from partition 0, 1003 and 1004 from partition 1, 1005 from partition 2. A share group promises no order across records, so another run may differ. Nothing else is in the log: with no logging configuration, the Kafka client and the JDBC driver print nothing here.

The table:

```console runnable
$ psql -d shop -c 'select * from fulfilments order by order_id'
 order_id | customer_id |   tier   | total_cents | attempt 
----------+-------------+----------+-------------+---------
     1001 |           1 | gold     |        2250 |       1
     1002 |           2 | standard |        2400 |       1
     1003 |           3 | standard |        1800 |       1
     1004 |           1 | gold     |        1080 |       1
     1005 |           9 | unknown  |        2500 |       1
(5 rows)
```

And the group, from the broker's side:

```console runnable
$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group fulfil --state

GROUP           COORDINATOR (ID)          STATE           #MEMBERS
fulfil          localhost:9092  (1)       Stable          1

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group fulfil

GROUP           TOPIC           PARTITION  START-OFFSET  LAG
fulfil          orders.enriched 0          0             0
fulfil          orders.enriched 1          0             0
fulfil          orders.enriched 2          0             0
```

- **`--state`**: the group is `Stable` with one member, the worker.
- **`--describe`**: per partition, the **start offset**, below which every record is done (acknowledged or archived), and the **lag**, what is still to be done. Every order is fulfilled, and the lag is 0 on all three partitions: nothing is waiting.
- **The start offsets are still 0**, although every record in every partition is done. Records at or above a start offset can be done too, and the broker moves the start offset forward in its own time; the lag already leaves out the records done above it. So read the lag to see what is waiting, not the start offset.

## The fulfilments go back through CDC

The connector has captured `public.fulfilments` since the second lesson, so each insert is already an event:

```console runnable
$ kcat -b localhost:9092 -C -t shop.public.fulfilments -e -q -f '%k %s\n' 2>/dev/null | while read -r k v; do echo "$k $(echo "$v" | jq -c '{op, after}')"; done
{"order_id":1001} {"op":"c","after":{"order_id":1001,"customer_id":1,"tier":"gold","total_cents":2250,"attempt":1}}
{"order_id":1002} {"op":"c","after":{"order_id":1002,"customer_id":2,"tier":"standard","total_cents":2400,"attempt":1}}
{"order_id":1003} {"op":"c","after":{"order_id":1003,"customer_id":3,"tier":"standard","total_cents":1800,"attempt":1}}
{"order_id":1004} {"op":"c","after":{"order_id":1004,"customer_id":1,"tier":"gold","total_cents":1080,"attempt":1}}
{"order_id":1005} {"op":"c","after":{"order_id":1005,"customer_id":9,"tier":"unknown","total_cents":2500,"attempt":1}}
```

The worker never talked to Kafka about what it did: it wrote a row, and the database's log said so. A fulfilment that was never committed in PostgreSQL can never appear here, and one that was committed always will, which is what the outbox pattern of [[change-data-capture]] is for.

## The sink

The last hop is a second connector in the same Connect worker:

```sh runnable
cat > ~/lab/capstone/capstone-sink.json <<'JSON'
@include shared/capstone-sink.json
JSON
```

- **`connector.class`** `FileStreamSink`, the alias of `org.apache.kafka.connect.file.FileStreamSinkConnector`, from the `connect-file` jar klab puts on the plugin path.
- **`topics`**: what it reads, `shop.public.fulfilments`. A sink reads `topics`, plural, or `topics.regex`.
- **`file`**: where it appends, one line per record.
- **`key.converter`**, **`value.converter`** `StringConverter`: take the bytes as text and write them unchanged. The worker's default `JsonConverter` would parse each event into a Connect map and the FileStreamSink would print that map as `{order_id=1001, ...}`, which is not JSON any more ([[kafka-connect]]).

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/capstone-sink/config --data @/home/learner/lab/capstone/capstone-sink.json
201

$ w=0; until [ "$(cat ~/lab/capstone/fulfilled.txt 2>/dev/null | wc -l)" = 5 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done; jq -c '{op, order: .after.order_id, total: .after.total_cents}' ~/lab/capstone/fulfilled.txt
{"op":"c","order":1001,"total":2250}
{"op":"c","order":1002,"total":2400}
{"op":"c","order":1003,"total":1800}
{"op":"c","order":1004,"total":1080}
{"op":"c","order":1005,"total":2500}

$ curl -s localhost:8083/connectors | jq -c .
["capstone-cdc","capstone-sink"]
```

The loop waits until the file has five lines, and gives up after 60 tries. On its first tries the sink has not written anything: `~/lab/capstone/fulfilled.txt` is the helper's link to `/var/lib/klab/capstone/fulfilled.txt`, and that file does not exist until the sink's first write, so `cat` fails, its `2>/dev/null` hides the error, and `wc -l` counts 0 lines. Once the file holds all five, `jq` prints the fulfilments in the topic's order.

A sink starts from the earliest offset of its topics when its consumer group, `connect-capstone-sink`, has no committed offsets, so it wrote all five fulfilments. Each line is the whole Debezium event, `before`, `after`, `source`, `op` and the timestamps, exactly as Debezium wrote it.

The pipeline is complete: an insert into `orders` becomes, without any other step, a row in `fulfilments` and a line in `fulfilled.txt`.

## A flaky order and a poison order

Two orders that do not go smoothly. 1006 is a `flaky-gadget`, which fails on its first delivery; 1007 has a quantity of 0:

```console runnable
$ psql -d shop -c "insert into orders values (1006, 2, 'flaky-gadget', 1, 999), (1007, 3, 'kettle', 0, 2500)"
INSERT 0 2

$ w=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic dlq.orders | cut -d: -f3)" = 1 ] && [ "$(psql -d shop -Atc 'select count(*) from fulfilments')" = 6 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done; tail -n 3 ~/lab/capstone/worker.log
order 1007 rejected: bad order (delivery 1)
order 1006 released for a retry (delivery 1)
order 1006 fulfilled (delivery 2)
```

The loop waits until the DLQ holds one record and `fulfilments` six rows, and gives up after 60 tries. The two orders are in different partitions, so their lines can come in either order; here 1007's came first. The log tells the two stories:

- **1006**: released on its first delivery, delivered again with the count at 2, fulfilled. The broker did the retry; the worker kept no list of what to try again.
- **1007**: rejected on its first delivery. Nothing more for the worker to do.

The dead letter, with `kcat`, whose `%h` prints a record's headers:

```console runnable
$ kcat -b localhost:9092 -C -t dlq.orders -e -q -f 'key=%k value=%s\n  headers: %h\n' 2>/dev/null
key=1007 value={"order_id":1007,"customer_id":3,"tier":"standard","item":"kettle","qty":0,"total_cents":0}
  headers: __dlq.errors.topic=orders.enriched,__dlq.errors.partition=0,__dlq.errors.offset=3,__dlq.errors.group=fulfil,__dlq.errors.delivery.count=1,__dlq.errors.message=Offset rejected by client.
```

- **`key`** and **`value`**: the original record, because of `errors.deadletterqueue.copy.record.enable=true`. Without it the DLQ record would have no key and no value, only headers. `total_cents` is 0: a quantity of 0 times any price.
- **`__dlq.errors.topic`**, **`partition`**, **`offset`**: where the record was, so it can also be found in `orders.enriched` while retention keeps it. Offset 3 of partition 0 comes after 1001, 1002 and the first transaction's commit marker at offset 2.
- **`__dlq.errors.group`**: the group that gave up, `fulfil`.
- **`__dlq.errors.delivery.count`**: 1, rejected on the first try.
- **`__dlq.errors.message`**: `Offset rejected by client.`, a REJECT; a record that ran out of deliveries would say `Offset delivery count exceeded the threshold.` The broker writes the reason, not the worker: the worker's own reason ("bad order") is only in its log.

And the end of the line:

```console runnable
$ psql -d shop -Atc 'select order_id, attempt from fulfilments where order_id >= 1006'
1006|2

$ w=0; until [ "$(wc -l < ~/lab/capstone/fulfilled.txt)" = 6 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done; jq -r '.after.order_id' ~/lab/capstone/fulfilled.txt | sort -n | uniq -c
      1 1001
      1 1002
      1 1003
      1 1004
      1 1005
      1 1006
```

- **1006** was fulfilled on attempt 2; **1007** is not in `fulfilments` at all.
- **The sink file** has six lines, and `uniq -c` counts each order id once.

The helper's `cap_status` puts the whole pipeline in six numbers:

```console runnable
$ cap_status
orders in PostgreSQL      7
order events in Kafka     7
enriched orders           7
fulfilments in PostgreSQL 6
lines in fulfilled.txt    6
dead letters              1
```

Read down the column: seven orders, seven events, seven enriched (the poison one too: pricing does not judge quantities), six fulfilled, six written out, one dead letter. Every order is accounted for exactly once, either fulfilled or dead-lettered. The last lesson breaks things and checks that these numbers still add up.

```mistakes
- **Setting the group configs after the worker has started.** share.auto.offset.reset only matters when the group first reads a partition; set it before, or the group starts at latest and skips the backlog.
- **Leaving share.isolation.level at read_uncommitted on an exactly-once topic.** The worker can fulfil records of an aborted transaction.
- **Acknowledging before doing the work.** A crash then loses the order. Do the work, then acknowledge, and make the work idempotent.
- **RELEASE for a record that can never succeed.** It only spends deliveries; REJECT it.
- **Expecting the DLQ record to carry the worker's error message.** The broker writes its own reason; log yours, or put it in the record before you reject.
- **Writing a JSON topic with a FileStreamSink and the JsonConverter.** The file gets Java map syntax; use StringConverter for text in, text out.
- **Forgetting copy.record.enable.** The dead letter then holds only headers, and finding the order needs the source topic to still have it.
```

## Practice

```quiz
id: ws-explicit
question: Why does the worker use share.acknowledgement.mode=explicit?
options:
  - Implicit mode is not supported by KafkaShareConsumer
  - text: Because it needs a different answer per record (ACCEPT, RELEASE or REJECT), and implicit mode accepts the whole batch at the next poll
    correct: true
  - Because explicit mode makes the share group exactly-once
  - Because the DLQ only works in explicit mode
explain: In explicit mode every record must be acknowledged before the next poll.
```

```quiz
id: ws-order
question: The worker inserts into fulfilments, then acknowledges. It is killed between the two. What happens to the order?
options:
  - It is lost
  - text: Its lock expires, it is delivered again, the insert finds the key and does nothing, and the worker accepts it
    correct: true
  - It is fulfilled twice
  - It goes to the DLQ
explain: Work first, acknowledgement second, and an idempotent effect. At-least-once delivery, once in effect.
```

```quiz
id: ws-reject-release
question: Which answer should the worker give to an order with a quantity of 0?
options:
  - RELEASE, so that it is tried again
  - ACCEPT, so that it stops coming back
  - text: REJECT, so that the broker archives it and copies it to the DLQ at once
    correct: true
  - No answer, so that the lock expires
explain: A permanent error is not fixed by a retry; RELEASE would only delay the dead letter.
```

```quiz
id: ws-isolation
question: What could go wrong with share.isolation.level=read_uncommitted on orders.enriched?
options:
  - Nothing; Streams never aborts
  - text: The worker could be handed records of a transaction Streams later aborts, and fulfil an order the topic, read committed, does not contain
    correct: true
  - The share group would refuse to start
  - The DLQ would receive every record
explain: Exactly-once output must be read with read_committed.
```

```quiz
id: ws-dlq-headers
question: In the dead letter of order 1007, which header says why the broker archived it?
options:
  - __dlq.errors.group
  - text: __dlq.errors.message, here "Offset rejected by client."
    correct: true
  - __dlq.errors.delivery.count
  - There is none; the worker's message is in the value
explain: A record that ran out of deliveries says "Offset delivery count exceeded the threshold." instead.
```

```quiz
id: ws-converter
question: Why does capstone-sink set StringConverter for keys and values?
options:
  - FileStreamSink only accepts strings
  - text: So the Debezium JSON is written to the file unchanged; the JsonConverter would turn it into a Connect map that prints as {order_id=1001, ...}
    correct: true
  - StringConverter is faster than JsonConverter for every sink
  - Because the topic is compacted
explain: Text in, text out.
```

```task
id: cap-worker
title: Fulfil and write out
goal: |
  The pipeline runs up to the Streams stage, with orders 1001 to 1005 enriched, and `~/lab/capstone/Worker.java` is compiled into `~/lab/capstone/out`. Finish it:
  1. Configure the share group `fulfil`: start at the earliest offset, read committed only, at most 3 deliveries, dead letters to `dlq.orders` with the original record copied.
  2. Start `Worker` in the background with a 64 MB heap and the JDBC driver from Debezium's folder on its class path, its output appended to `~/lab/capstone/worker.log`.
  3. Register the FileStreamSink `capstone-sink`, writing `shop.public.fulfilments` to `/home/learner/lab/capstone/fulfilled.txt` with string converters.
  4. Place orders 1006 (customer 2, `flaky-gadget`, 1 at 999) and 1007 (customer 3, `kettle`, 0 at 2500).
setup: |
  mkdir -p /home/learner/lab/capstone
  cat > /home/learner/lab/capstone/capstone.sh <<'CAPSTONE'
  @include shared/capstone.sh
  CAPSTONE
  . /home/learner/lab/capstone/capstone.sh
  cap_upto streams
  cap_stop Worker
  cap_build_worker
hints:
  - "One `kafka-configs.sh --entity-type groups --entity-name fulfil --alter --add-config a=x,b=y,...` sets all five."
  - "The class path is `\"/opt/kafka/libs/*:$(ls /opt/kafka-plugins/debezium-connector-postgres/postgresql-*.jar):$HOME/lab/capstone/out\"`."
  - "The sink's config is the lesson's `capstone-sink.json`; `PUT /connectors/capstone-sink/config` registers it."
checks:
  - name: The share group has its five settings
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name fulfil --describe | awk 'NR > 1 {print $1}' | grep -E '^(share\.auto\.offset\.reset|share\.isolation\.level|share\.delivery\.count\.limit|errors\.deadletterqueue\.topic\.name|errors\.deadletterqueue\.copy\.record\.enable)=' | sort
    expect: |
      errors.deadletterqueue.copy.record.enable=true
      errors.deadletterqueue.topic.name=dlq.orders
      share.auto.offset.reset=earliest
      share.delivery.count.limit=3
      share.isolation.level=read_committed
  - name: Orders 1001 to 1006 are fulfilled, 1006 on its second delivery
    run: psql -d shop -Atc "select order_id || ':' || attempt from fulfilments order by order_id" | paste -sd' ' -
    expect: "1001:1 1002:1 1003:1 1004:1 1005:1 1006:2"
    within: 90
  - name: The DLQ holds order 1007 and nothing else
    run: kcat -b localhost:9092 -C -t dlq.orders -e -q -f '%k\n' 2>/dev/null | paste -sd' ' -
    expect: "1007"
    within: 90
  - name: The sink file has each fulfilled order once
    run: f=/home/learner/lab/capstone/fulfilled.txt; echo "$(wc -l < $f) $(jq -r '.after.order_id' $f | sort -n | uniq | paste -sd' ' -)"
    expect: 6 1001 1002 1003 1004 1005 1006
    within: 90
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name fulfil --alter --add-config share.auto.offset.reset=earliest,share.isolation.level=read_committed,share.delivery.count.limit=3,errors.deadletterqueue.topic.name=dlq.orders,errors.deadletterqueue.copy.record.enable=true
  nohup java -Xmx64m -cp "/opt/kafka/libs/*:$(ls /opt/kafka-plugins/debezium-connector-postgres/postgresql-*.jar):$HOME/lab/capstone/out" Worker >> ~/lab/capstone/worker.log 2>&1 < /dev/null &
  w=0; until grep -q 'worker started' ~/lab/capstone/worker.log || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  curl -s -o /dev/null -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/capstone-sink/config --data '{"connector.class":"FileStreamSink","topics":"shop.public.fulfilments","file":"/home/learner/lab/capstone/fulfilled.txt","key.converter":"org.apache.kafka.connect.storage.StringConverter","value.converter":"org.apache.kafka.connect.storage.StringConverter"}'
  psql -d shop -c "insert into orders values (1006, 2, 'flaky-gadget', 1, 999), (1007, 3, 'kettle', 0, 2500)"
```
