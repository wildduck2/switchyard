---
id: the-transactional-outbox
title: "The transactional outbox"
summary: "The fix for the dual-write problem is to stop doing two writes to two systems. Instead, write the event into an outbox table in the same database transaction as the business row, so the two are committed atomically -- both or neither. A separate relay process then reads unsent outbox rows and publishes them to the broker, marking each sent once the broker has it. This lesson builds that: an atomic write that survives a broker outage, and a relay that drains the backlog when the broker returns. It also explains why the relay is at-least-once, which sets up the inbox."
minutes: 34
objectives:
  - Write a business row and its event into an outbox table in one transaction so they commit atomically
  - Show that a broker outage no longer loses the event -- it waits in the outbox until the relay drains it
  - Build a relay that reads unsent outbox rows, publishes them, and marks them sent
  - Explain why the relay is at-least-once and where a duplicate publish comes from
  - Contrast a polling relay with a log-based (CDC) relay that tails the write-ahead log
sources:
  - title: "microservices.io -- Transactional Outbox pattern"
    url: https://microservices.io/patterns/data/transactional-outbox.html
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (change data capture, logs)"
    url: https://dataintensive.net/
resources:
  - title: "microservices.io -- Polling Publisher"
    url: https://microservices.io/patterns/data/polling-publisher.html
    kind: reference
    note: "The polling relay built here, and its log-tailing alternative."
  - title: "Debezium -- Change Data Capture"
    url: https://debezium.io/documentation/reference/stable/index.html
    kind: reference
    note: "A production log-based relay that reads the database WAL instead of polling a table."
---

The dual-write problem came from writing to two systems with no transaction between them. The outbox
pattern removes the second system from the write path. The service writes *only* to its own database,
and it writes two things there in one transaction: the business row, and a row in an **outbox** table
that describes the event it wants published. Because both inserts are in the same transaction, the
database's own atomicity covers them: either the order and its outbox row both commit, or neither
does. There is no interleaving left in which one exists and the other does not.

```mermaid
flowchart TB
  subgraph TX[One database transaction -- atomic]
    O[INSERT into orders] 
    X[INSERT into outbox]
  end
  TX -->|COMMIT| DB[(Database)]
  DB --> R[Relay: read unsent outbox rows]
  R -->|publish| BR[Broker]
  R -->|mark sent| DB
```

The event is now durable the instant the transaction commits, sitting safely in the outbox table even
if the broker is on fire. A separate **relay** (sometimes called a message relay or publisher) reads
rows from the outbox that have not been published yet, publishes each to the broker, and marks it sent.
The broker is still a second system that can fail -- but it is no longer on the critical write path. If
it is down, the outbox rows simply accumulate and the relay drains them when it recovers. Nothing is
lost, because nothing was ever written anywhere but the one database.

## Build the atomic write

Start the same Postgres, Redis broker and app container as before.

```console runnable
$ docker network create obx
2c014507e78102cf4c2a1976da6af2f46234600ca02fc7726c2669d1931f5dfa
$ docker run -d --name pg --network obx \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17
6f41b46345f694a7e046a35b2793439cae97b0418725f20ac5313f71a8ac1af1
$ docker run -d --name broker --network obx redis:7-alpine
fb7d0c6eaea9e3927d8f12225e85c6c70c21453d7aec305aa2242c734767c861
$ docker run -d --name app --network obx redis:7-alpine tail -f /dev/null
1aac529fb96d24a7f49faa3794801f799e81b9742b0528e8521b39117ee501a8
$ wait-for --timeout 60 -- docker exec pg pg_isready -U postgres -q
$ wait-for --timeout 30 -- docker exec app redis-cli -h broker PING
```

Two tables: `orders` for the business data, and `outbox` for events waiting to be published. The
outbox row carries the payload to publish and a `sent_at` timestamp that is null until the relay has
handed it to the broker. A partial index on the unsent rows keeps the relay's query cheap as the sent
rows pile up.

```console runnable
$ docker exec pg psql -U postgres -c "CREATE TABLE orders (id int PRIMARY KEY, item text)"
CREATE TABLE
$ docker exec pg psql -U postgres -c "CREATE TABLE outbox (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, payload text NOT NULL, sent_at timestamptz)"
CREATE TABLE
$ docker exec pg psql -U postgres -c "CREATE INDEX outbox_unsent ON outbox (id) WHERE sent_at IS NULL"
CREATE INDEX
```

Now the write that matters. The business row and the event go in one transaction. Stop the broker
first, to prove the broker plays no part in the write succeeding:

```console runnable
$ docker stop broker
broker
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
BEGIN;
INSERT INTO orders VALUES (1, 'widget');
INSERT INTO outbox (payload) VALUES ('OrderPlaced:1');
COMMIT;
SQL
BEGIN
INSERT 0 1
INSERT 0 1
COMMIT
```

The broker is down and the write still committed, because it never touched the broker. The order
exists and its event is parked in the outbox, unsent:

```console runnable
$ docker exec pg psql -U postgres -tAc "SELECT count(*) FROM orders"
1
$ docker exec pg psql -U postgres -tAc "SELECT id, payload, sent_at FROM outbox WHERE sent_at IS NULL"
1|OrderPlaced:1|
```

Compare that with the previous lesson. There, a broker outage at this exact moment lost the event for
good. Here it costs nothing but a delay: the event is safe in the database, waiting.

## Build the relay

Bring the broker back and run the relay. Its job is a loop, but the body of the loop is the whole
idea: read the unsent rows oldest-first, publish each to the broker, and mark it sent -- but only after
the broker has accepted it.

```console runnable
$ docker start broker
broker
$ wait-for --timeout 30 -- docker exec app redis-cli -h broker PING
```

One pass of the relay, written out so each step is visible. Read the oldest unsent row, publish its
payload, and on success stamp `sent_at`:

```console runnable
$ docker exec pg psql -U postgres -tAc \
    "SELECT id, payload FROM outbox WHERE sent_at IS NULL ORDER BY id LIMIT 1"
1|OrderPlaced:1
$ docker exec app redis-cli -h broker LPUSH order_events "OrderPlaced:1"
1
$ docker exec pg psql -U postgres -c \
    "UPDATE outbox SET sent_at = now() WHERE id = 1"
UPDATE 1
```

The order of those three steps is deliberate and not negotiable: **publish, then mark sent.** If you
marked the row sent first and the publish failed, you would have lost the event -- the dual-write
problem sneaking back in through the relay. By publishing first, the worst case is that you publish and
then crash before the update lands, which republishes the row next time. That is a duplicate, not a
loss, and a duplicate is recoverable. Confirm the backlog is drained and the row is marked:

```console runnable
$ docker exec app redis-cli -h broker LLEN order_events
1
$ docker exec pg psql -U postgres -tAc "SELECT count(*) FROM outbox WHERE sent_at IS NULL"
0
```

The event reached the broker and the outbox has no unsent rows. The guarantee the whole pattern buys
you: every committed order has its event delivered, even though a broker outage sat right in the middle
of it.

## Why the relay is at-least-once, never exactly-once

Look again at the relay's crash window. Between `LPUSH` succeeding and `UPDATE ... sent_at` committing,
the relay can die -- the process is killed, the node reboots, the database connection drops. When it
restarts, the row still has `sent_at IS NULL`, so the relay publishes it again. The broker now has two
`OrderPlaced:1` events.

```mermaid
sequenceDiagram
  participant R as Relay
  participant B as Broker
  participant D as Database
  R->>B: LPUSH OrderPlaced:1
  B-->>R: ok
  Note over R: crash before the UPDATE
  R->>D: (restart) SELECT unsent -> row still unsent
  R->>B: LPUSH OrderPlaced:1 (again)
  Note over B: duplicate delivered
```

This is not a flaw you can engineer away by being clever about the ordering. You have two systems again
-- the broker and the database -- and marking the row sent is itself a second write that can fail after
the first succeeds. The only orderings are publish-then-mark (risks a duplicate) and mark-then-publish
(risks a loss), and between a duplicate and a loss you always choose the duplicate, because a duplicate
can be absorbed downstream and a loss cannot. So the outbox gives you **at-least-once** delivery: every
event is delivered one or more times, never zero. Turning at-least-once into effectively exactly-once is
the consumer's job, with an inbox, which is the next lesson.

## Polling relay vs log-based relay

The relay above **polls**: it runs a query for unsent rows on a schedule. It is simple, it needs no
special database features, and it works on any database that has transactions. Its costs are latency
(an event waits up to one poll interval) and load (the query runs whether or not there is anything to
send). The partial index keeps the query cheap, and you tune the interval against how fresh downstream
needs the events to be.

The alternative is a **log-based** relay, or change data capture (CDC). Instead of querying the outbox
table, it tails the database's write-ahead log -- the same stream the database uses for replication --
and turns each committed insert into the outbox table into a published event. Tools like Debezium do
exactly this against the Postgres WAL. It is lower latency (events flow as the log is written, with no
poll interval) and adds no query load, but it is more machinery to operate and ties you to the
database's replication interface. Both are the same pattern: the event is committed atomically with the
data into one database, and a separate process carries it to the broker. They differ only in how that
process learns a new row exists.

```task
id: tox-survive-the-outage
title: "Write atomically, relay after the outage"
goal: |
  The setup has built a network `obx` with Postgres `pg` (an empty `orders` table, an `outbox` table
  with columns `id`, `payload`, `sent_at`, and a partial index on the unsent rows), a Redis broker
  `broker`, and an `app` container with `redis-cli`. An event is an `LPUSH` to `order_events`.

  Prove the outbox survives a broker outage, then relay the backlog.

  1. Stop the broker with `docker stop broker`.
  2. In one transaction (`BEGIN; ... COMMIT;`), insert order 1 into `orders` and insert
     `OrderPlaced:1` into `outbox`. Capture `committed id=1 ok=1` if the transaction committed.
  3. Start the broker (`docker start broker`) and `wait-for` it to answer `PING`.
  4. Run one relay pass: select the oldest unsent outbox row, `LPUSH` its payload to `order_events`,
     and only on a successful publish set its `sent_at = now()`. Capture `relayed id=1 ok=1`.

  The commit and the relay each depend on timing, so capture them with `cap` and let the checks assert
  the end state.
hints:
  - "Feed the transaction to psql over a heredoc with ON_ERROR_STOP=1 so a failed statement aborts the whole thing: `docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL' ... SQL`."
  - "Publish before marking sent: `docker exec app redis-cli -h broker LPUSH order_events OrderPlaced:1 >/dev/null 2>&1 && docker exec pg psql -U postgres -c \"UPDATE outbox SET sent_at=now() WHERE id=1\"`."
  - "The event was written with the broker down, so the LLEN after the relay should be exactly 1 and the unsent count 0."
  - "`cap committed id=1 ok=1` right after COMMIT returns records that the atomic write stood despite the outage."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg broker app >/dev/null 2>&1 || true
  docker network rm obx >/dev/null 2>&1 || true
  docker network create obx >/dev/null
  docker run -d --name pg --network obx -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 >/dev/null
  docker run -d --name broker --network obx redis:7-alpine >/dev/null
  docker run -d --name app --network obx redis:7-alpine tail -f /dev/null >/dev/null
  wait-for --timeout 60 -- docker exec pg pg_isready -U postgres -q
  wait-for --timeout 30 -- docker exec app redis-cli -h broker PING
  docker exec pg psql -U postgres -q -c "CREATE TABLE orders (id int PRIMARY KEY, item text)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE outbox (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, payload text NOT NULL, sent_at timestamptz)"
  docker exec pg psql -U postgres -q -c "CREATE INDEX outbox_unsent ON outbox (id) WHERE sent_at IS NULL"
checks:
  - name: "the order committed even though the broker was down"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM orders"
    expect: "1"
    within: 15
  - name: "the outbox has no unsent rows after the relay"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM outbox WHERE sent_at IS NULL"
    expect: "0"
    within: 15
  - name: "the event was delivered to the broker exactly once"
    run: docker exec app redis-cli -h broker LLEN order_events
    expect: "1"
    within: 15
  - name: "the atomic write and the relay were both captured"
    run: assert-evidence committed --where ok=1 --count 1 >/dev/null && assert-evidence relayed --where ok=1 --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  docker stop broker
  docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL' && cap committed id=1 ok=1 || cap committed id=1 ok=0
  BEGIN;
  INSERT INTO orders VALUES (1, 'widget');
  INSERT INTO outbox (payload) VALUES ('OrderPlaced:1');
  COMMIT;
  SQL
  docker start broker
  wait-for --timeout 30 -- docker exec app redis-cli -h broker PING
  row=$(docker exec pg psql -U postgres -tAc "SELECT id FROM outbox WHERE sent_at IS NULL ORDER BY id LIMIT 1")
  pay=$(docker exec pg psql -U postgres -tAc "SELECT payload FROM outbox WHERE id = $row")
  docker exec app redis-cli -h broker LPUSH order_events "$pay" >/dev/null 2>&1 && docker exec pg psql -U postgres -c "UPDATE outbox SET sent_at = now() WHERE id = $row" && cap relayed id=$row ok=1 || cap relayed id=$row ok=0
```

```console runnable
$ docker rm -f pg broker app
pg
broker
app
$ docker network rm obx
obx
```

The outbox turns a two-system atomic write, which you cannot have, into a one-system atomic write, which
you can, plus a relay that is allowed to be sloppy in exactly one direction: it may deliver twice but
never zero times. That one-sided sloppiness is the price, and it is a price worth paying, because a
duplicate is a problem the consumer can solve on its own. Making the consumer solve it -- with an inbox
and idempotency -- is next.

```quiz
id: tox-atomic
question: "Why does writing the event into an outbox table in the same transaction as the order avoid the dual-write problem?"
options:
  - text: "Both inserts are in one database transaction, so the database's own atomicity commits them together or not at all -- there is no longer a second system in the write path to diverge from"
    correct: true
  - text: "The outbox table is replicated to the broker automatically by Postgres"
    correct: false
  - text: "The broker participates in the database transaction via two-phase commit"
    correct: false
  - text: "The outbox write is faster, so it always finishes before any failure can occur"
    correct: false
explain: "The event becomes just another row written in the same local transaction as the business data, and local transactions are atomic within one database. There is no broker involved at commit time, so there is no interleaving where the order exists and its event does not. The broker is reached later, by a separate relay, off the critical write path."
```

```quiz
id: tox-order
question: "Why must the relay publish to the broker before marking the outbox row sent, rather than the other way around?"
options:
  - text: "Publish-first means the worst case is a duplicate (crash after publish, before the mark), which is recoverable; mark-first risks losing the event entirely if the publish then fails"
    correct: true
  - text: "The broker rejects any event whose outbox row is not yet marked sent"
    correct: false
  - text: "Marking first is faster, so it should always go first"
    correct: false
  - text: "The order makes no difference as long as both eventually happen"
    correct: false
explain: "Marking the row sent is a second write that can fail after the publish, so the relay faces the same two-write dilemma in miniature. Publish-then-mark risks a duplicate on a crash in the gap; mark-then-publish risks a lost event. You always prefer the duplicate, because a duplicate can be absorbed by an idempotent consumer while a lost event cannot be recovered."
```

```quiz
id: tox-atleastonce
question: "The outbox relay guarantees at-least-once delivery. What does that mean and why can't it be exactly-once?"
options:
  - text: "Every event is delivered one or more times, never zero; it cannot be exactly-once because the relay can crash between a successful publish and marking the row sent, causing a replay"
    correct: true
  - text: "Every event is delivered at most once; duplicates are impossible because the outbox row is unique"
    correct: false
  - text: "Events may be delivered zero or more times, so some are lost and some duplicated"
    correct: false
  - text: "Exactly-once is achieved automatically once the partial index is in place"
    correct: false
explain: "At-least-once means no event is ever lost but some may arrive more than once. The duplicate comes from the relay's crash window: it published, then died before committing sent_at, so on restart it finds the row still unsent and publishes again. No ordering of two writes removes this, which is why effectively-once requires the consumer to deduplicate -- the inbox."
```

```quiz
id: tox-cdc
question: "How does a log-based (CDC) relay differ from the polling relay, and what do they have in common?"
options:
  - text: "CDC tails the database write-ahead log instead of querying the outbox table, giving lower latency and no query load; both are the same pattern -- atomic write into one database, separate process carries it to the broker"
    correct: true
  - text: "CDC writes directly to the broker from within the transaction, so no relay is needed"
    correct: false
  - text: "CDC removes the need for an outbox table because the broker reads the orders table directly"
    correct: false
  - text: "They are unrelated patterns that happen to share a name"
    correct: false
explain: "A polling relay runs a query for unsent rows on an interval -- simple and portable, but with poll-interval latency and steady query load. A CDC relay reads the WAL (as Debezium does against Postgres) and emits an event per committed row, with lower latency and no polling, at the cost of more operational machinery. Both keep the event's write atomic with the data inside one database and move delivery to a separate step."
```

```mistakes
- mistake: "Marking the outbox row sent before the broker has actually accepted the publish"
  fix: "That reintroduces the dual-write loss: if the publish then fails the event is gone and the row looks delivered. Always publish first and mark sent only on success, accepting that a crash in the gap causes a replay rather than a loss."
- mistake: "Expecting the outbox to give exactly-once delivery"
  fix: "It gives at-least-once. The relay's crash window between publish and mark guarantees duplicates are possible. Plan for the consumer to deduplicate -- an inbox -- rather than trying to make the relay perfect."
- mistake: "Letting the relay query scan the whole outbox table as sent rows accumulate"
  fix: "Index the unsent rows -- a partial index WHERE sent_at IS NULL -- so the relay's query stays cheap no matter how many sent rows pile up, and prune or archive old sent rows on a schedule."
- mistake: "Publishing the event from inside the application request after the commit, skipping the relay"
  fix: "That is the dual write again -- the publish is back on the critical path and a failure after commit loses the event. The whole point is to commit the event into the outbox and let a separate relay deliver it."
```
