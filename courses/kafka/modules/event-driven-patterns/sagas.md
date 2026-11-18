---
id: sagas
title: "Sagas: choreography and compensation"
summary: "A business process that spans services, take the money, ship the parcel, close the order, cannot be one database transaction. A saga runs it as a sequence of local steps, each publishing an event that triggers the next, and undoes completed steps with compensating events when a later one fails. This lesson runs a choreographed order, payment and shipping flow across three topics, watches an out-of-stock lamp trigger a refund and a cancellation, checks the result by counting events by type, and then compares choreography with an orchestrator that sends commands."
minutes: 45
objectives:
  - Say what a saga is, and why a distributed transaction is not used instead
  - Run a choreographed saga across three topics with services that react to each other's events
  - Trigger a compensating event when a later step fails, and trace one order's events across topics
  - Make every saga step idempotent, so re-running a service adds nothing
  - Compare choreography with orchestration, and name the isolation problem sagas leave and its countermeasures
  - Say where the outbox and idempotent consumers fit into each step
sources:
  - title: "microservices.io: Saga"
    url: https://microservices.io/patterns/data/saga.html
  - title: "microservices.io: Transactional outbox"
    url: https://microservices.io/patterns/data/transactional-outbox.html
  - title: "Martin Fowler: What do you mean by \"Event-Driven\"?"
    url: https://martinfowler.com/articles/201701-event-driven.html
resources:
  - title: "Garcia-Molina and Salem: Sagas (1987)"
    url: https://dl.acm.org/doi/10.1145/38713.38742
    kind: article
    note: The paper that named sagas, for long-lived transactions in one database, long before microservices.
---

## A transaction that spans services

Placing an order touches three services, each with its own data: the order service records the order, the payment service charges the customer, the shipping service sends the parcel. If shipping finds the item out of stock, the customer must not stay charged.

In one database this is a transaction. Across services it would be a distributed transaction, two-phase commit over three databases and a broker, which few systems support and which blocks everyone while one participant is slow. Kafka's own transactions cover only Kafka's topics and offsets ([[transactions-and-exactly-once]]). A 4.4 producer can take part in a two-phase commit that an external transaction manager runs (the producer setting `transaction.two.phase.commit.enable`), but that needs such a manager, and the blocking comes with it. microservices.io states the problem, "How to implement transactions that span services?", and the answer: "A saga is a reliably coordinated sequence of local transactions." If a step fails, "the changes made by the completed steps are undone by compensating transactions" ([Saga](https://microservices.io/patterns/data/saga.html)).

There are two ways to coordinate the steps:

- **Choreography**: "each local transaction publishes domain events that trigger local transactions in other services". No one is in charge; each service listens and reacts.
- **Orchestration**: "an orchestrator (object) tells the participants what local transactions to execute". One service is in charge and sends commands.

This lesson runs the first and then sets the second against it.

## The flow

| Step | Service | Reads | Writes |
| --- | --- | --- | --- |
| 1 | order | (a client) | `OrderPlaced` to `orders` |
| 2 | payment | `OrderPlaced` | `PaymentAccepted` (up to 500) or `PaymentDeclined` to `payments` |
| 3 | shipping | `PaymentAccepted`, and the item from `OrderPlaced` | `Shipped` or `ShipmentFailed` (lamps are out of stock) to `shipments` |
| 4 | payment | `ShipmentFailed` | `PaymentRefunded`, the compensation |
| 5 | order | `Shipped`, `PaymentDeclined`, `PaymentRefunded` | `OrderConfirmed` or `OrderCancelled` to `orders` |

Every event is keyed by the order id, so all of an order's events in one topic are in one partition, in order, and the order id is the **correlation id** that ties the saga together across topics. Each service owns one topic and only writes there.

```console runnable
$ mkdir -p ~/lab/saga && cd ~/lab/saga

$ for t in orders payments shipments; do kafka-topics.sh --bootstrap-server localhost:9092 --create --topic $t --partitions 1; done
Created topic orders.
Created topic payments.
Created topic shipments.
```

## The services

Each service is a short script that does one pass: read what is in the topics, act on what it has not acted on yet, publish its events, exit. Run it again and it does nothing new. That is the property a saga step needs above all: Kafka delivers at least once, services restart, and a step that runs twice must not charge twice ([[consumer-patterns]]). The scripts get it the same way the previous lesson's handler did: they decide from the events already published, so "have I done this for o-1?" is answered by the topic itself.

The order service's entry point:

```sh runnable
cat > ~/lab/saga/place.sh <<'EOF'
@include shared/place.sh
EOF
```

`OrderPlaced` carries the customer, the amount and the item: event-carried state, so that payment and shipping never call the order service back (the first lesson).

The payment service:

```sh runnable
cat > ~/lab/saga/payment.sh <<'EOF'
@include shared/payment.sh
EOF
```

- **The `for` loop** reads the three topics from offset 0 into files, one JSON event per line.
- **`$done`**: an object keyed by `"<order> <type>"`, built from the payment events already published, so `$done["o-1 PaymentAccepted"]` is that event or `null`.
- **The first branch**: every `OrderPlaced` (`unique_by(.order)` so a duplicate order counts once) with neither an acceptance nor a decline yet gets a decision. `{type: "PaymentAccepted", order, amount}` is jq shorthand for `{type: ..., order: .order, amount: .amount}`.
- **The second branch, after the comma**: every `ShipmentFailed` whose order was accepted and not yet refunded gets a `PaymentRefunded` for the accepted amount. This is the compensating transaction: the charge cannot be taken back, so a refund is added. It belongs to the payment service, the one that made the change it undoes.
- **`sed` and `kcat -P`**: print the decisions, then publish them to `payments`.

The shipping service:

```sh runnable
cat > ~/lab/saga/shipping.sh <<'EOF'
@include shared/shipping.sh
EOF
```

It reacts only to `PaymentAccepted`, takes the item from the order's `OrderPlaced` (`$orders[.order].sku`), and ships it or fails it. Note what it does not do: it does not tell payment to refund. It publishes the fact, `ShipmentFailed`, and payment decides what that means for its own data.

The order service's side, which closes each order once:

```sh runnable
cat > ~/lab/saga/orders.sh <<'EOF'
@include shared/orders.sh
EOF
```

And a tool to follow one order across all three topics:

```sh runnable
cat > ~/lab/saga/trace.sh <<'EOF'
@include shared/trace.sh
EOF
```

`-f "%T $t %k %s\n"` prints each record's timestamp (`%T`, milliseconds), the topic, the key and the value; the double quotes let the shell put the topic name in. `awk '$3 == o'` keeps one order's records, `sort -s -n -k1,1` orders them by timestamp, keeping ties in place, and `cut -d' ' -f2,4-` drops the timestamp and the key.

## Running the saga

Three orders: one that should go through, one too expensive to pay for, and one for a lamp:

```console runnable
$ sh place.sh o-1 ada 120 tea
placed o-1

$ sh place.sh o-2 grace 900 desk
placed o-2

$ sh place.sh o-3 linus 250 lamp
placed o-3
```

In production each service runs all the time and reacts within milliseconds. Here each runs when you run it, which makes the steps visible. One round of all three:

```console runnable
$ sh payment.sh; sh shipping.sh; sh orders.sh
payment: {"type":"PaymentAccepted","order":"o-1","amount":120}
payment: {"type":"PaymentDeclined","order":"o-2","amount":900,"reason":"over the limit of 500"}
payment: {"type":"PaymentAccepted","order":"o-3","amount":250}
shipping: {"type":"Shipped","order":"o-1","sku":"tea","tracking":"trk-o-1"}
shipping: {"type":"ShipmentFailed","order":"o-3","sku":"lamp","reason":"out of stock"}
orders: {"type":"OrderConfirmed","order":"o-1"}
orders: {"type":"OrderCancelled","order":"o-2","reason":"PaymentDeclined"}
```

o-1 is done. o-2 was declined: nothing had been changed yet, so there is nothing to compensate, and the order is cancelled. o-3 was charged and could not be shipped; the payment service had already run when the failure came, so the refund waits for its next pass. Another round:

```console runnable
$ sh payment.sh; sh shipping.sh; sh orders.sh
payment: {"type":"PaymentRefunded","order":"o-3","amount":250}
orders: {"type":"OrderCancelled","order":"o-3","reason":"PaymentRefunded"}

$ sh payment.sh; sh shipping.sh; sh orders.sh
```

The compensation ran, the order is cancelled, and the third round finds nothing to do: the saga has settled. The order in which the services run does not matter; any order, run often enough, reaches the same end. That is choreography: no step knows the whole flow, and the flow emerges from each reacting to the others.

### Tracing one order

```console runnable
$ sh trace.sh o-3
orders {"type":"OrderPlaced","order":"o-3","customer":"linus","amount":250,"sku":"lamp"}
payments {"type":"PaymentAccepted","order":"o-3","amount":250}
shipments {"type":"ShipmentFailed","order":"o-3","sku":"lamp","reason":"out of stock"}
payments {"type":"PaymentRefunded","order":"o-3","amount":250}
orders {"type":"OrderCancelled","order":"o-3","reason":"PaymentRefunded"}
```

Five events in three topics, joined by the order id. This is the only place the whole saga is written down: in the data, not in any program. Fowler's warning about event notification applies with force: "it can be hard to see such a flow as it's not explicit in any program text." Production systems add a trace id header to every event and a tracing system to draw the flow; a `trace.sh` over the topics is the homemade version.

### Checking by counting

Timings vary, offsets vary with retries; counts by type are invariants. Three orders in means three payment decisions, one refund for one failed shipment, three closings:

```console runnable
$ for t in orders payments shipments; do echo "$t:"; kcat -b localhost:9092 -C -t $t -o beginning -e -q -f '%s\n' 2>/dev/null | jq -r .type | sort | uniq -c; done
orders:
      2 OrderCancelled
      1 OrderConfirmed
      3 OrderPlaced
payments:
      2 PaymentAccepted
      1 PaymentDeclined
      1 PaymentRefunded
shipments:
      1 ShipmentFailed
      1 Shipped
```

`jq -r .type` prints each event's type; `sort | uniq -c` counts them, the count right-aligned before each type. The rules a correct run must satisfy, whatever the timing: every `OrderPlaced` has exactly one payment decision; every `ShipmentFailed` has exactly one `PaymentRefunded`; every order is closed exactly once. A monitoring job that checks those per order catches a stuck or doubled saga.

## Compensations are not rollbacks

A compensation is a new forward step, not an undo button:

- **It is visible.** Between `PaymentAccepted` and `PaymentRefunded` the customer was charged, and their bank statement shows both. microservices.io calls this the lack of isolation: other transactions can see a saga's intermediate state, so "a saga developer must typical use countermeasures, which are design techniques that implement isolation" (the page's own wording).
- **It must succeed.** A refund that fails cannot be left failed; it is retried until it goes through, so it must be idempotent and must not depend on anything that can refuse it. The `$done` check is what lets payment retry it safely.
- **Some steps cannot be compensated.** An email sent, a parcel handed to the courier. Put them last, after every step that can still fail, so nothing after them needs undoing.
- **It is designed by hand.** The page lists "Lack of automatic rollback": "a developer must design compensating transactions that explicitly undo changes made earlier in a saga".

The saga page leaves the countermeasures to its author's book, Chris Richardson's *Microservices Patterns*, which names several. Three common ones: a **semantic lock**, a status such as `PENDING` on the order so other flows treat it as not final until the saga closes it; **commutative updates**, designing steps so their order does not matter (credits and debits on a ledger rather than overwriting a balance); and **re-reading** a value before acting on it, in case a concurrent saga changed it.

## Each step is a local transaction and a publish

Every step in a real saga changes a service's database and publishes an event, and the two must happen together: a charge recorded without its `PaymentAccepted` stalls the saga, and an event without the charge tells shipping to ship an unpaid order. The saga page: "In order to be reliable, a service must atomically update its database and publish a message/event." The answers are the transactional outbox, built with Debezium in [[change-data-capture]], or event sourcing, where the event is the update (the second lesson). The outbox's relay publishes at least once, "The Message relay might publish a message more than once", so "a message consumer must be idempotent" ([outbox](https://microservices.io/patterns/data/transactional-outbox.html)); the next service's `$done` check is exactly that. In the lab the topics are each service's only state, so publishing the event is the local transaction.

## Orchestration

The same saga with an orchestrator: an order-saga service holds the state of every order's saga and sends commands, and the participants only answer.

| Step | Orchestrator sends | Participant answers |
| --- | --- | --- |
| 1 | `ChargePayment` to `payment-commands` | `PaymentAccepted` or `PaymentDeclined` to `saga-replies` |
| 2 | `ShipOrder` to `shipping-commands` | `Shipped` or `ShipmentFailed` |
| 3, on failure | `RefundPayment` to `payment-commands` | `PaymentRefunded` |
| 4 | marks the order confirmed or cancelled | |

The orchestrator keeps each saga's state, `o-3: charged, shipping failed, refunding`, as a compacted topic keyed by order id (the first lesson's carried state, for itself) or in its database with an outbox. Its commands carry the order id as the correlation id, and the replies carry it back.

| | Choreography | Orchestration |
| --- | --- | --- |
| Who knows the flow | nobody; it is in the events | the orchestrator, in one place |
| Coupling | services know each other's events | participants know only their commands; the orchestrator knows everyone |
| Adding a step | a new service subscribes; others may need to react | change the orchestrator |
| Seeing a stuck order | trace the events across topics | read the orchestrator's state |
| Risk | cyclic reactions, nobody owns the outcome | the orchestrator becomes a central brain with all the logic |
| Fits | short flows, two or three steps, stable | long flows, many steps, timeouts, human tasks |

Orchestration also gives timeouts a home: "if shipping has not answered in an hour, refund and cancel" is one timer in the orchestrator, while in choreography it would be a service watching for the absence of an event. Workflow engines (Temporal, Camunda, AWS Step Functions) are orchestrators as a product; they are not Kafka-specific, and the commands and replies can still travel over Kafka topics.

```mistakes
- **Saga steps that are not idempotent.** At-least-once delivery runs a step twice; check what you already did before acting.
- **Asking another service to compensate.** Publish the fact (ShipmentFailed); the service that made the change decides how to undo it.
- **Treating a compensation as a rollback.** Others saw the intermediate state; design countermeasures such as a pending status.
- **Uncompensatable steps early in the saga.** Send the email after everything that can still fail.
- **Updating the database and publishing in two separate steps.** Use an outbox or event sourcing.
- **A long choreography nobody can draw.** Past a few steps, an orchestrator, or at least a trace, keeps the flow visible.
- **Keys other than the saga's id.** Without the order id as key and correlation id, an order's events are scattered and cannot be joined.
```

## Practice

```quiz
id: sg-what
question: What is a saga?
options:
  - A distributed two-phase commit across services
  - text: A coordinated sequence of local transactions, with compensating transactions to undo completed steps when a later one fails
    correct: true
  - A Kafka transaction spanning several topics
  - A long-running consumer group
explain: "microservices.io: \"A saga is a reliably coordinated sequence of local transactions.\""
```

```quiz
id: sg-compensate
question: o-2 was declined by payment before anything else happened. Which compensations does its saga need?
options:
  - A refund
  - A ShipmentCancelled event
  - text: None; no step had changed anything yet, so the order is simply cancelled
    correct: true
  - A refund and a cancellation
explain: Compensation undoes completed steps only.
```

```quiz
id: sg-who
question: In the choreographed saga, shipping finds the item out of stock. What does it publish?
options:
  - A RefundPayment command to the payment service
  - text: The fact, ShipmentFailed, which the payment service reacts to with a refund
    correct: true
  - An OrderCancelled event
  - Nothing; it waits for the orchestrator
explain: Each service publishes what happened in its own domain; the owner of the charge undoes it.
```

```quiz
id: sg-isolation
question: Why does a saga need countermeasures such as a pending status?
options:
  - Kafka reorders events across partitions
  - text: Its intermediate states are visible to other transactions, because each step commits on its own
    correct: true
  - The compensations may run before the steps
  - Compacted topics hide intermediate states
explain: The lack of isolation is the price of not holding locks across services.
```

```quiz
id: sg-orchestration
question: Which is an advantage of orchestration over choreography?
options:
  - No service needs to know any other
  - text: The whole flow, and each saga's current state, is in one place, where timeouts can live too
    correct: true
  - It needs no compensations
  - It needs no correlation id
explain: The cost is a central service that holds all the logic.
```

```quiz
id: sg-atomic
question: What must each saga step do atomically, and how?
options:
  - Commit its consumer offset and its output, with auto-commit
  - text: Update its database and publish its event, with a transactional outbox or event sourcing
    correct: true
  - Publish to all topics at once, with a Kafka transaction
  - Nothing; sagas are eventually consistent
explain: Otherwise a charge without its event, or an event without its charge, breaks the saga.
```

```task
id: sg-flow
title: Run a saga to the end
goal: |
  `~/lab/saga` holds the lesson's five scripts, and the topics `orders`, `payments` and `shipments` exist and are empty. Place four orders with `place.sh`: `o-11` for `ada`, 80, `tea`; `o-12` for `grace`, 700, `chair`; `o-13` for `linus`, 300, `lamp`; `o-14` for `ada`, 40, `milk`. Then run the services until the saga has settled: a round of `payment.sh`, `shipping.sh` and `orders.sh` prints nothing.
setup: |
  @include shared/edp.sh
  labdir saga
  @include shared/saga.sh
  fresh_topic orders 1
  fresh_topic payments 1
  fresh_topic shipments 1
folder: /home/learner/lab/saga
hints:
  - "`sh ~/lab/saga/place.sh o-11 ada 80 tea`, and so on."
  - "A failed shipment needs a second round for its refund, and a third shows that nothing is left."
checks:
  - name: orders holds 4 placed, 2 confirmed, 2 cancelled
    run: kcat -b localhost:9092 -C -t orders -o beginning -e -q -f '%s\n' 2>/dev/null | jq -r .type | sort | uniq -c | awk '{print $2, $1}'
    expect: |
      OrderCancelled 2
      OrderConfirmed 2
      OrderPlaced 4
  - name: payments holds 3 accepted, 1 declined, 1 refunded
    run: kcat -b localhost:9092 -C -t payments -o beginning -e -q -f '%s\n' 2>/dev/null | jq -r .type | sort | uniq -c | awk '{print $2, $1}'
    expect: |
      PaymentAccepted 3
      PaymentDeclined 1
      PaymentRefunded 1
  - name: o-13 was refunded and cancelled
    run: cd /home/learner/lab/saga && sh trace.sh o-13 | cut -d' ' -f2- | jq -r .type
    expect: |
      OrderPlaced
      PaymentAccepted
      ShipmentFailed
      PaymentRefunded
      OrderCancelled
solution: |
  cd ~/lab/saga
  sh place.sh o-11 ada 80 tea
  sh place.sh o-12 grace 700 chair
  sh place.sh o-13 linus 300 lamp
  sh place.sh o-14 ada 40 milk
  for round in 1 2 3; do sh payment.sh; sh shipping.sh; sh orders.sh; done
```

```task
id: sg-status
title: Where is each order?
goal: |
  Three orders are in flight, and the services have run one round each, so one saga has not settled yet. Build a status view from the `orders` topic alone: write `~/lab/saga/status.txt` with one line per order, `ORDER STATUS`, sorted by order, where the status is `pending` after `OrderPlaced`, `confirmed` after `OrderConfirmed` and `cancelled` after `OrderCancelled`.
setup: |
  @include shared/edp.sh
  labdir saga
  @include shared/saga.sh
  fresh_topic orders 1
  fresh_topic payments 1
  fresh_topic shipments 1
  cd /home/learner/lab/saga
  sh place.sh o-21 ada 60 tea >/dev/null
  sh place.sh o-22 grace 450 lamp >/dev/null
  sh place.sh o-23 linus 800 desk >/dev/null
  sh payment.sh >/dev/null
  sh shipping.sh >/dev/null
  sh orders.sh >/dev/null
hints:
  - "`reduce .[] as $e ({}; if $e.type == \"OrderPlaced\" then .[$e.order] = \"pending\" elif ... else . end)` over `jq -s`."
  - "`to_entries[] | \"\\(.key) \\(.value)\"` with `jq -r`, then `sort`."
checks:
  - name: status.txt shows o-22 still pending
    run: cat /home/learner/lab/saga/status.txt
    expect: |
      o-21 confirmed
      o-22 pending
      o-23 cancelled
solution: |
  kcat -b localhost:9092 -C -t orders -o beginning -e -q -f '%s\n' 2>/dev/null | jq -s -r 'reduce .[] as $e ({}; if $e.type == "OrderPlaced" then .[$e.order] = "pending" elif $e.type == "OrderConfirmed" then .[$e.order] = "confirmed" elif $e.type == "OrderCancelled" then .[$e.order] = "cancelled" else . end) | to_entries[] | "\(.key) \(.value)"' | sort > ~/lab/saga/status.txt
```
