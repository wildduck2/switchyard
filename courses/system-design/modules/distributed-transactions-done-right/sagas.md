---
id: sagas
title: "Sagas"
summary: "A business operation that touches three services touches three databases, and you cannot wrap three databases in one ACID transaction without reaching for 2PC, which blocks. A saga is the other answer: break the operation into a sequence of local transactions, one per service, each committed on its own, with a durable log that records how far the sequence got. This buys availability and no cross-service locks, and it pays with the loss of isolation -- intermediate states are visible to everyone while the saga is still running. This lesson runs an order-payment-inventory saga as four independent local transactions against three separate databases, records each step to a saga log, and reads the steps back."
minutes: 32
objectives:
  - "Explain why a change across services cannot be one ACID transaction, and what a saga replaces it with"
  - "Run a multi-service operation as a sequence of local transactions, each committed independently in its own service database"
  - "Record saga progress to a durable log so the sequence is recoverable, and read the steps back"
  - "Contrast orchestration and choreography as the two ways to drive a saga"
  - "Name what a saga gives up -- atomicity and isolation -- and why the intermediate states are visible"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Atomic Commit and Two-Phase Commit)"
    url: https://dataintensive.net/
  - title: "Sagas (Garcia-Molina & Salem, 1987)"
    url: https://www.cs.cornell.edu/andru/cs711/2002fa/reading/sagas.pdf
resources:
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Workflow (Sagas)"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
    kind: book
  - title: "Microservices Patterns (Chris Richardson) -- Managing transactions with sagas"
    url: https://www.manning.com/books/microservices-patterns
    kind: book
---

Here is the operation. A customer places an order; you take the money, you reserve the stock, and you
mark the order confirmed. On a single database with one schema this is four statements inside one
`BEGIN`/`COMMIT`, and the database gives you the whole of ACID for free: either all four happen or
none do, and nobody else sees a half-done order while you work.

Now put each of those concerns in its own service with its own database, which is the whole point of
splitting a system up: the payment service owns the money, the inventory service owns the stock, the
order service owns the order. The operation now spans three databases on three machines across a
network, and the single `BEGIN`/`COMMIT` is gone. There is no statement you can send that commits in
three databases at once. You have met this wall before: the only protocol that gives genuine atomic
commit across separate resource managers is two-phase commit, and 2PC holds every lock across the
whole exchange and freezes the whole operation if the coordinator dies in the in-doubt window. For a
short transaction inside one datacenter that may be a price worth paying. For an operation that calls
three services over a network, each of which may be slow or down, locking all three for the duration
is exactly the coupling you split the system up to avoid.

A **saga** is the other answer. Instead of one transaction across three databases, you run a
**sequence of local transactions**, one in each service's own database, each committed on its own the
moment it finishes. There is no global transaction and no global lock. The sequence is driven forward
by an orchestrator (or by events the services emit), and its progress is written to a durable **saga
log** so that if the driver crashes, a recovery process can read the log and carry on. The word comes
from a 1987 paper by Garcia-Molina and Salem about long-lived database transactions; the idea
transplants cleanly onto services that each own a database.

```mermaid
flowchart LR
  subgraph one["One ACID transaction (same database)"]
    direction TB
    B["BEGIN"] --> S1["debit account"] --> S2["reserve stock"] --> S3["confirm order"] --> C["COMMIT (all or nothing)"]
  end
  subgraph saga["A saga (three databases)"]
    direction TB
    T1["T1 create order<br/>commit"] --> T2["T2 debit payment<br/>commit"] --> T3["T3 reserve stock<br/>commit"] --> T4["T4 confirm order<br/>commit"]
  end
```

The difference that matters is in the second row: each box commits by itself. After `T2` commits, the
money is gone and stays gone whether or not `T3` ever runs. There is no enclosing transaction to roll
back, because there is no enclosing transaction at all. That fact drives everything else about sagas,
including the next lesson, which is entirely about what you do when a later step fails and the earlier
commits are already permanent.

## Orchestration and choreography

A saga needs something to decide what runs next. There are two shapes.

In **orchestration**, one component -- an orchestrator -- is the brain. It calls the order service,
waits for the reply, calls the payment service, waits, calls inventory, and records each outcome. The
sequence lives in one place you can read, which is why orchestration is easier to reason about and to
recover: the saga log is the orchestrator's state.

In **choreography**, there is no brain. Each service reacts to events and emits its own: the order
service publishes `OrderCreated`, the payment service hears it and publishes `PaymentCaptured`, the
inventory service hears that and publishes `StockReserved`. The flow is implicit in who subscribes to
what. It removes the central component but scatters the logic, and working out "what is this saga
doing right now" means reconstructing it from several services' event streams.

```mermaid
sequenceDiagram
  participant Or as Orchestrator
  participant O as Order svc
  participant P as Payment svc
  participant I as Inventory svc
  Or->>O: create order
  O-->>Or: order #42 pending (committed)
  Or->>P: capture payment for #42
  P-->>Or: debited 30 (committed)
  Or->>I: reserve stock for #42
  I-->>Or: reserved 1 widget (committed)
  Or->>O: confirm order #42
  O-->>Or: confirmed (committed)
  Note over Or: every reply is an<br/>already-committed local transaction
```

This lesson builds an orchestrated saga because you can read its steps in one table. The mechanics of
the local transactions are identical either way; only the thing that decides the next step changes.

## Three services, three databases, one operation

To make "each service owns its database" real without running three heavy containers, use one
PostgreSQL instance holding three separate databases -- `order_svc`, `payment_svc`, `inventory_svc`
-- plus a fourth, `saga`, for the orchestrator's log. A statement in one database cannot see or lock
a table in another, which is exactly the property that separate services have, so each saga step is
a genuinely local transaction.

```console runnable
$ docker run -d --name bank -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine
7a3651324f868ec0a3679ab8349fbdb4fffdf6e6a2f59fb0ba4055594df7bc3a
$ wait-for "docker exec bank pg_isready -U postgres" --timeout 60
$ docker exec bank psql -U postgres -q -c "CREATE DATABASE order_svc" -c "CREATE DATABASE payment_svc" -c "CREATE DATABASE inventory_svc" -c "CREATE DATABASE saga"
```

Seed each service. The customer `alice` has 100 in the payment service; there are 5 `widget` in
inventory; the order service starts empty; the saga log starts empty.

```console runnable
$ docker exec bank psql -U postgres -d payment_svc -q -c "CREATE TABLE accounts (name text primary key, balance int); INSERT INTO accounts VALUES ('alice', 100);"
$ docker exec bank psql -U postgres -d inventory_svc -q -c "CREATE TABLE stock (sku text primary key, qty int); INSERT INTO stock VALUES ('widget', 5);"
$ docker exec bank psql -U postgres -d order_svc -q -c "CREATE TABLE orders (id int primary key, customer text, sku text, amount int, status text);"
$ docker exec bank psql -U postgres -d saga -q -c "CREATE TABLE saga_log (saga_id text, step text, status text, at timestamptz default now());"
```

## Run the saga, step by committed step

Each step is one local transaction in one service's database, and after it commits the orchestrator
records the fact in the saga log. Step one creates the order, in the order service only:

```console runnable
$ docker exec bank psql -U postgres -d order_svc -c "INSERT INTO orders VALUES (42, 'alice', 'widget', 30, 'pending')"
INSERT 0 1
$ docker exec bank psql -U postgres -d saga -c "INSERT INTO saga_log VALUES ('s42', 'create_order', 'committed')"
INSERT 0 1
```

That order row is now permanent. Nothing holds a lock on it; any other transaction in `order_svc`
can read it this instant, and it says `pending`. Step two takes the money, in the payment service
only, guarding against an overdraft in the same statement:

```console runnable
$ docker exec bank psql -U postgres -d payment_svc -c "UPDATE accounts SET balance = balance - 30 WHERE name = 'alice' AND balance >= 30"
UPDATE 1
$ docker exec bank psql -U postgres -d saga -c "INSERT INTO saga_log VALUES ('s42', 'capture_payment', 'committed')"
INSERT 0 1
```

Step three reserves the stock, in the inventory service only, guarding against overselling:

```console runnable
$ docker exec bank psql -U postgres -d inventory_svc -c "UPDATE stock SET qty = qty - 1 WHERE sku = 'widget' AND qty >= 1"
UPDATE 1
$ docker exec bank psql -U postgres -d saga -c "INSERT INTO saga_log VALUES ('s42', 'reserve_stock', 'committed')"
INSERT 0 1
```

Step four confirms the order, back in the order service:

```console runnable
$ docker exec bank psql -U postgres -d order_svc -c "UPDATE orders SET status = 'confirmed' WHERE id = 42"
UPDATE 1
$ docker exec bank psql -U postgres -d saga -c "INSERT INTO saga_log VALUES ('s42', 'confirm_order', 'committed')"
INSERT 0 1
```

## Read the steps back

The saga log is the whole point of orchestration: it is a durable, ordered record of how far the
operation got, and it is what a recovery process reads after a crash to decide whether to continue or
to compensate.

```console runnable
$ docker exec bank psql -U postgres -d saga -c "SELECT step, status FROM saga_log WHERE saga_id = 's42' ORDER BY at"
      step       |  status
-----------------+-----------
 create_order    | committed
 capture_payment | committed
 reserve_stock   | committed
 confirm_order   | committed
(4 rows)
```

The end state across the three services is exactly what the single ACID transaction would have left,
reached by four commits instead of one: alice is at 70, there are 4 widgets, the order is confirmed.

```console runnable
$ docker exec bank psql -U postgres -d payment_svc -tAc "SELECT balance FROM accounts WHERE name='alice'"
70
$ docker exec bank psql -U postgres -d inventory_svc -tAc "SELECT qty FROM stock WHERE sku='widget'"
4
$ docker exec bank psql -U postgres -d order_svc -tAc "SELECT status FROM orders WHERE id=42"
confirmed
```

## What you gave up to get here

The saga delivered the same final state, so it is tempting to call it equivalent to the transaction.
It is not, and the difference is the thing to carry out of this lesson.

A saga has **no atomicity** while it runs. Between `T2` and `T3` the money is already gone and the
stock is not yet reserved; that is a real state the system passes through, not a momentary blip hidden
behind a lock. If the orchestrator crashes there, you are left with a half-done operation that a human
or a recovery process must finish or undo. The transaction never had that state; the saga lives in it.

A saga has **no isolation**. The order row sat at `pending` and was readable by everyone the instant
`T1` committed, long before the saga finished. Another transaction -- a report, a second saga, a
customer refreshing a page -- can and will see the intermediate states, because each step committed
them. In database terms a saga exposes the equivalent of dirty reads and lost updates to anything
watching, and it is your job, not the database's, to make those intermediate states safe to see (an
order in `pending` must mean something sensible to the rest of the system).

What you got in exchange is worth the price often enough that sagas run most of the long operations in
large systems: no lock is held across a network, no service waits on another's availability for the
whole operation, and a slow or briefly-down service delays a step rather than freezing the lot. You
traded the database's guarantees for availability and loose coupling, and you took on the obligation
to handle the half-done states yourself. The first half of that obligation -- undoing the steps that
already committed when a later one fails -- is the next lesson.

```quiz
id: sg-why-not-acid
question: "Why can't the order-payment-inventory operation be a single ACID transaction once each concern lives in its own service database?"
options:
  - text: "No single statement commits across three separate databases; the only protocol that gives atomic commit across them is 2PC, which holds locks across the network and blocks if the coordinator dies in the in-doubt window"
    correct: true
  - text: "ACID transactions are not supported by PostgreSQL across multiple tables"
    correct: false
  - text: "The three databases would deadlock on every order, so transactions are disabled across them"
    correct: false
  - text: "A single transaction would be too slow, but it would still be atomic if you waited"
    correct: false
explain: "A local transaction is atomic within one database only. Spanning three separate databases needs an atomic commit protocol, and the one that exists -- two-phase commit -- keeps every participant locked in the prepared state for the whole exchange and freezes all of them if the coordinator is lost before it delivers the decision. A saga sidesteps that by not having a global transaction at all: it runs a sequence of independent local commits and accepts that there is no single all-or-nothing boundary."
```

```quiz
id: sg-local-commits
question: "In the saga above, what is true the moment step T2 (capture_payment) commits but before T3 (reserve_stock) runs?"
options:
  - text: "The money is permanently gone and visible to everyone, the stock is not yet reserved, and there is no enclosing transaction that could roll the debit back"
    correct: true
  - text: "The debit is held in a prepared state and is invisible until the whole saga commits"
    correct: false
  - text: "Nothing is visible yet, because the saga commits all steps together at the end"
    correct: false
  - text: "The debit is automatically undone if T3 has not run within a timeout"
    correct: false
explain: "Each saga step is its own committed local transaction. After T2 commits, the debit is durable and visible immediately -- there is no outer transaction holding it, no prepared state, and no automatic undo. That is precisely why the system genuinely passes through the intermediate state where the money is gone and the stock is not yet reserved, and why undoing a committed step later requires a new compensating transaction rather than a rollback."
```

```quiz
id: sg-orchestration-vs-choreography
question: "What is the main difference between an orchestrated saga and a choreographed one?"
options:
  - text: "Orchestration puts the sequence in one component you can read and recover from a single log; choreography has each service react to events with no central brain, so the flow is implicit and scattered across services"
    correct: true
  - text: "Orchestration uses local transactions and choreography uses one global transaction"
    correct: false
  - text: "Choreography is atomic and orchestration is not"
    correct: false
  - text: "Orchestration cannot be recovered after a crash, but choreography always can"
    correct: false
explain: "Both run the same local-transaction mechanics; what changes is what decides the next step. An orchestrator holds the sequence and its progress in one place -- the saga log -- which is easy to read and to recover. Choreography removes the central component by having each service subscribe to events and emit its own, which decouples the services but scatters the workflow, so understanding or recovering the saga means reconstructing it from several services' event histories."
```

```quiz
id: sg-no-isolation
question: "A reporting query runs against the order service while the saga is between T1 and T4. What does it see, and whose problem is it?"
options:
  - text: "It can see the order in its pending intermediate state because T1 already committed; a saga provides no isolation, so making intermediate states safe to observe is the designer's job, not the database's"
    correct: true
  - text: "It sees nothing, because the saga holds a lock on the order until it completes"
    correct: false
  - text: "It sees the final confirmed order, because the database serialises the saga for readers"
    correct: false
  - text: "It errors out, because reading a row inside an active saga is forbidden"
    correct: false
explain: "Every saga step commits its change, so each intermediate state is immediately visible to any other reader -- there is no isolation boundary around the saga as a whole. The report will see the order as pending, which is a real, committed state. The database will not hide it for you, so part of designing a saga is making every intermediate state (an order in pending, a payment captured but order unconfirmed) a state the rest of the system can see without being wrong."
```

## Practice

```task
id: xsg-run-the-saga
title: "Run an order saga as local transactions and read its steps"
goal: |
  The setup has built one PostgreSQL container `bank` holding four databases: `order_svc`,
  `payment_svc`, `inventory_svc` and `saga`. The customer `alice` has a balance of 100 in
  `payment_svc`; there are 5 `widget` in `inventory_svc`; `order_svc` is empty; the `saga_log` table
  in `saga` is empty.

  Run the saga for order 42 (customer alice, one widget, amount 30) as four independent local
  transactions, one database each, recording each committed step to the saga log:

  1. In `order_svc`, insert order 42 with status `pending`. Then record the step in `saga`:
     `INSERT INTO saga_log VALUES ('s42','create_order','committed')`. Capture it with
     `cap saga_step ok=1`.
  2. In `payment_svc`, debit alice by 30 (only if the balance covers it). Record `capture_payment`
     and capture `cap saga_step ok=1`.
  3. In `inventory_svc`, reserve one widget (only if qty allows). Record `reserve_stock` and capture
     `cap saga_step ok=1`.
  4. In `order_svc`, set order 42 to `confirmed`. Record `confirm_order` and capture
     `cap saga_step ok=1`.

  Each step commits on its own; there is no transaction around the four. Capture each committed step
  to evidence so the check asserts on a stable record rather than racing the saga.
folder: /home/learner/lab/dtx/saga
setup: |
  mkdir -p /home/learner/lab/dtx/saga
  : > /tmp/evidence.jsonl
  docker rm -f bank >/dev/null 2>&1 || true
  docker run -d --name bank -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine >/dev/null
  wait-for "docker exec bank pg_isready -U postgres" --timeout 60
  docker exec bank psql -U postgres -q -c "CREATE DATABASE order_svc" -c "CREATE DATABASE payment_svc" -c "CREATE DATABASE inventory_svc" -c "CREATE DATABASE saga" >/dev/null
  docker exec bank psql -U postgres -d payment_svc -q -c "CREATE TABLE accounts (name text primary key, balance int); INSERT INTO accounts VALUES ('alice', 100);" >/dev/null
  docker exec bank psql -U postgres -d inventory_svc -q -c "CREATE TABLE stock (sku text primary key, qty int); INSERT INTO stock VALUES ('widget', 5);" >/dev/null
  docker exec bank psql -U postgres -d order_svc -q -c "CREATE TABLE orders (id int primary key, customer text, sku text, amount int, status text);" >/dev/null
  docker exec bank psql -U postgres -d saga -q -c "CREATE TABLE saga_log (saga_id text, step text, status text, at timestamptz default now());" >/dev/null
hints:
  - "Each step is one `docker exec bank psql -U postgres -d <service_db> -c \"...\"` followed by the matching insert into the saga log in `-d saga`."
  - "Guard the money and the stock in the statement itself: `UPDATE accounts SET balance = balance - 30 WHERE name='alice' AND balance >= 30`."
  - "`cap saga_step ok=1` after each committed step writes one JSON line; `assert-evidence saga_step --where ok=1 --count 4` checks all four were recorded."
checks:
  - name: "four committed steps were recorded"
    run: assert-evidence saga_step --where ok=1 --count 4 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the saga log holds the four steps in order"
    run: docker exec bank psql -U postgres -d saga -tAc "SELECT string_agg(step, ',' ORDER BY at) FROM saga_log WHERE saga_id='s42'"
    expect: "create_order,capture_payment,reserve_stock,confirm_order"
    within: 15
  - name: "payment was debited exactly once"
    run: docker exec bank psql -U postgres -d payment_svc -tAc "SELECT balance FROM accounts WHERE name='alice'"
    expect: "70"
    within: 15
  - name: "stock was reserved exactly once"
    run: docker exec bank psql -U postgres -d inventory_svc -tAc "SELECT qty FROM stock WHERE sku='widget'"
    expect: "4"
    within: 15
  - name: "the order ends confirmed"
    run: docker exec bank psql -U postgres -d order_svc -tAc "SELECT status FROM orders WHERE id=42"
    expect: "confirmed"
    within: 15
solution: |
  cd /home/learner/lab/dtx/saga
  docker exec bank psql -U postgres -d order_svc -c "INSERT INTO orders VALUES (42,'alice','widget',30,'pending')"
  docker exec bank psql -U postgres -d saga -c "INSERT INTO saga_log VALUES ('s42','create_order','committed')" && cap saga_step ok=1
  docker exec bank psql -U postgres -d payment_svc -c "UPDATE accounts SET balance = balance - 30 WHERE name='alice' AND balance >= 30"
  docker exec bank psql -U postgres -d saga -c "INSERT INTO saga_log VALUES ('s42','capture_payment','committed')" && cap saga_step ok=1
  docker exec bank psql -U postgres -d inventory_svc -c "UPDATE stock SET qty = qty - 1 WHERE sku='widget' AND qty >= 1"
  docker exec bank psql -U postgres -d saga -c "INSERT INTO saga_log VALUES ('s42','reserve_stock','committed')" && cap saga_step ok=1
  docker exec bank psql -U postgres -d order_svc -c "UPDATE orders SET status='confirmed' WHERE id=42"
  docker exec bank psql -U postgres -d saga -c "INSERT INTO saga_log VALUES ('s42','confirm_order','committed')" && cap saga_step ok=1
```

Clean up:

```console runnable
$ docker rm -f bank
bank
```

A saga is the practical answer to a change across services: a chain of local commits, driven by an
orchestrator or by events, with a log that makes it recoverable. It trades the database's atomicity
and isolation for availability and loose coupling. The trade is only honest if you handle the
half-done states, and the first thing you must be able to do is undo the steps that already committed
when a later one fails. That is compensation, next.

```mistakes
- mistake: "Treating a saga as if it were a transaction that rolls back on failure"
  fix: "A saga has no rollback. Each step is already committed by the time the next one runs, so there is nothing to undo automatically. Recovering from a mid-saga failure means running new compensating transactions that semantically reverse the committed steps, which is a different mechanism with its own failure modes."
- mistake: "Assuming the intermediate states are hidden from other readers"
  fix: "Every step commits, so every intermediate state is immediately visible to any other transaction -- there is no isolation around the saga. An order sits at pending, a payment is captured before the order confirms. Design each intermediate state to be meaningful and safe to observe, because the rest of the system will observe it."
- mistake: "Driving the saga without recording progress durably"
  fix: "If the orchestrator holds the sequence only in memory and crashes between steps, nobody knows how far it got, and you cannot safely continue or compensate. Write each committed step to a durable saga log before moving on, so a recovery process can read the log and finish the job."
- mistake: "Putting the saga log in one of the service databases and calling the step and its log entry one transaction"
  fix: "The service's local commit and the orchestrator's log entry live in different databases, so they are two transactions, not one -- the same dual-write problem the outbox pattern exists to solve. Be clear that the log records that a step committed; it does not make the step and the record atomic. If you need that atomicity, the step must write its own outbox row in its own database."
```
