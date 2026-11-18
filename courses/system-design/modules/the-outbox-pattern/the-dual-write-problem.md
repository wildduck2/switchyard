---
id: the-dual-write-problem
title: "The dual-write problem"
summary: "Most services have to do two writes at once: change a row in their database and tell the rest of the world about it by publishing an event. Those are two separate systems with no shared transaction, so one can succeed while the other fails, and then the database and the broker disagree forever. This lesson reproduces exactly that: an order commits to Postgres, the event publish to the broker fails, and the two are left out of step. It also shows why swapping the order of the two writes does not fix it, only moves the hole."
minutes: 30
objectives:
  - "Define the dual-write problem: two writes to two systems with no transaction spanning both"
  - Reproduce a database commit that succeeds while the matching event publish fails, and read the resulting divergence
  - Explain why publish-first and commit-first each leave a different failure, not a fixed system
  - "Say why two-phase commit across a database and a broker is not the everyday answer"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Future of Data Systems (end-to-end argument, exactly-once)"
    url: https://dataintensive.net/
  - title: "microservices.io -- Transactional Outbox pattern (problem statement)"
    url: https://microservices.io/patterns/data/transactional-outbox.html
resources:
  - title: "Reliably Save State and Publish Events (Chris Richardson)"
    url: https://microservices.io/post/microservices/patterns/2020/02/24/transactional-outbox.html
    kind: article
    note: "Walks the same dual-write failure and the two orderings before reaching the outbox."
---

A service rarely gets to change just one thing. The usual shape of a write is: record the fact in
your own database, and then tell everyone else it happened. A new order is inserted into the `orders`
table *and* an `OrderPlaced` event is published to a broker so that the warehouse, the billing
service and the analytics pipeline can react. Two writes, and the business depends on them agreeing:
every committed order must have an event, and every event must correspond to a committed order.

The trap is that those two writes land in two different systems -- a database and a message broker --
and there is no transaction that spans both. Your database transaction can commit the row while the
publish to the broker fails. Or the publish can succeed and then the database transaction rolls back.
Either way the two systems now hold contradictory stories, and nothing will ever reconcile them on
its own. This is the **dual-write problem**, and it is the reason the outbox pattern exists.

```mermaid
flowchart TB
  App[Service handling a request] --> DB[(Database: INSERT order)]
  App --> BR[Broker: publish OrderPlaced]
  DB -. commits .-> X{Both land?}
  BR -. may fail .-> X
  X -->|yes| Good[DB and broker agree]
  X -->|no| Bad[One has it, the other does not -- forever]
```

The single-box intuition that betrays you here is atomicity. Inside one database, a transaction gives
you all-or-nothing across many rows: either the whole `BEGIN ... COMMIT` happens or none of it does.
You reach for that same guarantee across the database and the broker and it is simply not there. A
local transaction commits locally; it has no idea the broker exists. The broker's publish is its own
separate operation with its own separate failure modes -- a dropped connection, a full disk, a broker
that is mid-restart. Nothing ties the fate of the two together.

## Reproduce it

Start a Postgres (the service's database) and a Redis (standing in for the broker -- a list is a
perfectly good minimal queue: publishing is `LPUSH`, the backlog length is `LLEN`). The `app`
container carries `redis-cli` and is how the service talks to the broker; database writes go straight
to Postgres with `psql`.

```console runnable
$ docker network create obx
d15c991991be103cdd1ed03dc87f563c0124d7b726dcd32d88254bca3ec02980
$ docker run -d --name pg --network obx \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17
995bc12e2f1b2f3a068031fefcea7b7cac55a049990dc90ceaf64c2af8f7ab77
$ docker run -d --name broker --network obx redis:7-alpine
e454987baa60c406473314480aadf577839be9048563d8ecfecf906e8bb34a07
$ docker run -d --name app --network obx redis:7-alpine tail -f /dev/null
9827ba4edb95516f14b9669a63f5d817bc553c6e6a589c7d0982d85a5156bc29
```

Wait for both to be ready with a bounded poll -- never a fixed sleep, which is a bet on how fast the
image starts:

```console runnable
$ wait-for --timeout 60 -- docker exec pg pg_isready -U postgres -q
$ wait-for --timeout 30 -- docker exec app redis-cli -h broker PING
```

Give the service an `orders` table:

```console runnable
$ docker exec pg psql -U postgres -c "CREATE TABLE orders (id int PRIMARY KEY, item text)"
CREATE TABLE
```

The happy path is the whole point of the design, so see it work first. Insert order 1 and publish
its event. Both land, and the broker's backlog is one event long:

```console runnable
$ docker exec pg psql -U postgres -c "INSERT INTO orders VALUES (1, 'widget')"
INSERT 0 1
$ docker exec app redis-cli -h broker LPUSH order_events "OrderPlaced:1"
1
$ docker exec app redis-cli -h broker LLEN order_events
1
```

Now break the broker between the two writes, which is exactly what a crash or a network blip does in
production. Stop the broker, then run the service's two writes for order 2:

```console runnable
$ docker stop broker
broker
$ docker exec pg psql -U postgres -c "INSERT INTO orders VALUES (2, 'gadget')"
INSERT 0 1
$ docker exec app redis-cli -h broker LPUSH order_events "OrderPlaced:2"
Could not connect to Redis at broker:6379: Name has no usable address
```

The `INSERT` committed -- order 2 is now permanently in the database. The `LPUSH` failed: the broker
is down, so `redis-cli` reports a connection error and the event is gone. The write that succeeded
cannot be taken back, and the write that failed cannot be retried into existence from here, because
the request that would have retried it has already returned to the caller as a success. Bring the
broker back and count what each system holds:

```console runnable
$ docker start broker
broker
$ wait-for --timeout 30 -- docker exec app redis-cli -h broker PING
$ docker exec pg psql -U postgres -tAc "SELECT count(*) FROM orders"
2
$ docker exec app redis-cli -h broker LLEN order_events
1
```

Two orders in the database, one event in the broker. Order 2 exists and nobody downstream will ever
hear about it. The warehouse will not ship it, billing will not charge for it, and no error is firing
anywhere, because from the service's point of view the request succeeded -- it did commit the order.
The divergence is silent, which is what makes it dangerous.

## Swapping the order does not save you

The obvious reaction is to publish first and write to the database second, so that the fragile step
goes first. Walk it through and the hole just moves.

```mermaid
flowchart LR
  subgraph A[Commit first, then publish]
    A1[COMMIT order] --> A2[publish event]
    A2 -->|publish fails| A3[Order with no event: lost event]
  end
  subgraph B[Publish first, then commit]
    B1[publish event] --> B2[COMMIT order]
    B2 -->|commit fails| B3[Event with no order: ghost event]
  end
```

**Commit first, then publish.** If the publish fails you get an order with no event -- the case you
just reproduced. Downstream never hears about a thing that really happened.

**Publish first, then commit.** If the commit fails -- a constraint violation, a deadlock, the
database restarting -- you have already published `OrderPlaced:2` for an order that does not exist and
never will. Now the warehouse ships a phantom order. A **ghost event** is often worse than a lost one,
because a lost event is an omission the business may detect by reconciliation, while a ghost event is
an action taken on a lie.

There is no ordering of two independent writes that is safe, because the failure can always land in
the gap between them. The gap is the problem, not which write is on which side of it.

## Why not two-phase commit

If the trouble is the lack of a transaction spanning both systems, why not use one? That is what
two-phase commit (2PC) and the XA protocol are for: a coordinator asks the database and the broker to
*prepare*, and only if both say yes does it tell both to *commit*. In principle it makes the dual
write atomic.

In practice it is rarely the everyday answer, for reasons the distributed-transactions part covers in
full. Many brokers do not speak XA at all, so the option is simply not on the table. Where it exists,
2PC couples the availability of the two systems -- a prepared transaction holds locks until the
coordinator comes back, and if the coordinator crashes while a participant is *in doubt*, that
participant is stuck holding locks with no one to tell it how to resolve. You have traded a rare
divergence for a new way to wedge both systems at once. The outbox pattern gets the same guarantee a
different way: it removes the second system from the write path entirely, so there is only ever one
transaction to commit. That is the next lesson. First, nail down the failure in a task.

```task
id: dw-out-of-step
title: "Commit the order, lose the event"
goal: |
  The setup has built a network `obx` with a Postgres `pg` (an empty `orders` table already created),
  a Redis broker `broker`, and an `app` container that carries `redis-cli`. An event is an `LPUSH` to
  the list `order_events`; the backlog length is `LLEN order_events`.

  Reproduce the dual-write divergence and capture it.

  1. Insert order 1 into `orders` and publish its event `OrderPlaced:1` to the broker. Both should
     succeed -- capture `wrote who=1 ok=1` and `event who=1 ok=1`.
  2. Stop the broker with `docker stop broker` to simulate a broker outage mid-request.
  3. Insert order 2 into `orders` (this commits), then try to publish `OrderPlaced:2`. The publish
     will fail against the stopped broker. Capture `wrote who=2 ok=1` and, for the failed publish,
     `event who=2 ok=0`.
  4. Start the broker again with `docker start broker` and `wait-for` it to answer `PING`.

  Which writes succeeded is the transient fact, so record each with `cap` and let the checks assert
  the invariant: two orders committed, one event delivered.
hints:
  - "A publish succeeded if redis-cli returned cleanly: `docker exec app redis-cli -h broker LPUSH order_events OrderPlaced:2 >/dev/null 2>&1 && cap event who=2 ok=1 || cap event who=2 ok=0`."
  - "The INSERT for order 2 commits even though the later publish fails -- that is the whole point; capture `wrote who=2 ok=1` right after it returns."
  - "`wait-for --timeout 30 -- docker exec app redis-cli -h broker PING` brings you back to a live broker before the final counts."
  - "The divergence invariant is `assert-evidence event --where ok=0 --count 1` together with two `wrote ok=1` records."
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
checks:
  - name: "both orders committed to the database"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM orders"
    expect: "2"
    within: 15
  - name: "only one event reached the broker"
    run: docker exec app redis-cli -h broker LLEN order_events
    expect: "1"
    within: 15
  - name: "the second publish was captured as a failure"
    run: assert-evidence event --where ok=0 --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "both orders were captured as committed"
    run: assert-evidence wrote --where ok=1 --count 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  docker exec pg psql -U postgres -c "INSERT INTO orders VALUES (1, 'widget')" && cap wrote who=1 ok=1 || cap wrote who=1 ok=0
  docker exec app redis-cli -h broker LPUSH order_events OrderPlaced:1 >/dev/null 2>&1 && cap event who=1 ok=1 || cap event who=1 ok=0
  docker stop broker
  docker exec pg psql -U postgres -c "INSERT INTO orders VALUES (2, 'gadget')" && cap wrote who=2 ok=1 || cap wrote who=2 ok=0
  docker exec app redis-cli -h broker LPUSH order_events OrderPlaced:2 >/dev/null 2>&1 && cap event who=2 ok=1 || cap event who=2 ok=0
  docker start broker
  wait-for --timeout 30 -- docker exec app redis-cli -h broker PING
```

```console runnable
$ docker rm -f pg broker app
pg
broker
app
$ docker network rm obx
obx
```

The dual-write problem is not a bug in any one line of code; it is the absence of a guarantee you
assumed you had. The moment a request has to change two systems that do not share a transaction, some
interleaving of success and failure leaves them disagreeing, and the only question is which disagreement
you prefer. The outbox pattern answers it by refusing the choice: write everything to one system, and
let a separate step carry it to the other.

```quiz
id: dw-what
question: "What exactly is the dual-write problem?"
options:
  - text: "A request must write to two systems that share no transaction, so one write can succeed while the other fails, leaving the two permanently inconsistent"
    correct: true
  - text: "Two clients write to the same database row at once and the second overwrites the first"
    correct: false
  - text: "A database commit is slower than a broker publish, so events arrive before the data is visible"
    correct: false
  - text: "A broker delivers the same message twice, so a consumer processes it twice"
    correct: false
explain: "The defining feature is two separate systems with no transaction spanning both. The database commit is atomic within the database and the broker publish is atomic within the broker, but nothing makes the pair atomic together, so a failure in the gap between them leaves one with the write and the other without it. The other options are real problems -- lost updates, read-after-write lag, redelivery -- but they are not this one."
```

```quiz
id: dw-reproduce
question: "In the experiment, the order-2 INSERT committed and then the LPUSH failed because the broker was stopped. What is the lasting consequence?"
options:
  - text: "Order 2 exists in the database but no OrderPlaced event will ever be delivered for it, and no error fires because the request already returned success"
    correct: true
  - text: "Order 2 is rolled back automatically when the broker publish fails"
    correct: false
  - text: "The event is queued locally and delivered as soon as the broker returns"
    correct: false
  - text: "The database detects the broker failure and marks order 2 as unpublished"
    correct: false
explain: "The commit is independent of the broker, so it stands. The publish is gone -- there is no local queue holding it, which is precisely what the outbox will add. From the caller's side the request succeeded, so nothing retries and nothing alerts. Downstream simply never learns order 2 happened, which is a silent divergence rather than a loud failure."
```

```quiz
id: dw-ordering
question: "Why doesn't publishing the event first and committing the database row second solve the problem?"
options:
  - text: "It moves the failure instead of removing it: if the commit then fails you have published an event for an order that does not exist -- a ghost event, often worse than a lost one"
    correct: true
  - text: "It fully solves it, because the broker publish is the more reliable of the two writes"
    correct: false
  - text: "It cannot work because brokers refuse to accept an event before its row exists"
    correct: false
  - text: "It only helps if the broker and database run on the same host"
    correct: false
explain: "The gap between two independent writes is the problem, and reordering just decides which side of the gap the orphan lands on. Commit-first risks a lost event (order with no event); publish-first risks a ghost event (event with no order). A ghost event is frequently worse, because downstream acts on something that never really happened -- shipping a phantom order -- rather than merely missing something that did."
```

```quiz
id: dw-2pc
question: "Why is two-phase commit across the database and the broker not the everyday fix?"
options:
  - text: "Many brokers do not support XA at all, and where it exists 2PC couples the two systems' availability and can leave a participant blocked in-doubt if the coordinator crashes"
    correct: true
  - text: "2PC is impossible in theory, so no system has ever implemented it"
    correct: false
  - text: "2PC is slower but otherwise strictly better, so it is always the right default"
    correct: false
  - text: "2PC only works between two databases, never between a database and anything else"
    correct: false
explain: "2PC does make the dual write atomic in principle, but it requires both participants to speak a prepare/commit protocol, which many brokers simply do not, and it trades a rare divergence for a new failure mode: a prepared participant holds locks until the coordinator resolves it, and a coordinator crash can wedge it in-doubt. The outbox sidesteps all of this by keeping the write path inside one system, so there is only one transaction to commit."
```

```mistakes
- mistake: "Treating a database commit and a broker publish as if they were one atomic step"
  fix: "They are two operations in two systems with no shared transaction. Design for the case where the first succeeds and the second fails, every time, because some fraction of requests will hit exactly that interleaving."
- mistake: "Reordering the two writes and believing the race is gone"
  fix: "Reordering only chooses between a lost event and a ghost event. Both are divergences. The only real fix is to stop doing two independent writes -- write once, relay separately, which is the outbox."
- mistake: "Reaching for two-phase commit as the default cure"
  fix: "XA is often unavailable on the broker and, where available, blocks participants in-doubt on a coordinator crash and couples the two systems' uptime. Prefer the outbox unless you have a hard requirement that genuinely needs distributed transactions."
- mistake: "Assuming a failed publish will be noticed because something will error"
  fix: "The request already returned success after the commit, so nothing retries and nothing alerts. The divergence is silent and only surfaces later as a missing downstream effect, often found by reconciliation long after the fact."
```
