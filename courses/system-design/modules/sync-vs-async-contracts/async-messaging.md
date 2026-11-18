---
id: async-messaging
title: "Async messaging"
summary: "A synchronous call couples the caller to the callee in time: if the callee is down or slow, the caller's request is down or slow with it. Asynchronous messaging breaks that coupling by turning the call into an event the caller publishes to a broker and does not wait on. The caller finishes its work the moment the event is durably accepted; the consumer reacts whenever it can, and if it is down the event waits for it. That removes temporal coupling and the caller's dependency on the consumer's address and availability -- but it buys those with real new complexity: eventual consistency, a broker to run, delivery and ordering to reason about, and failures that surface far from where they were caused. This lesson replaces a direct order-to-email call with an OrderPlaced event, takes the consumer down while orders keep flowing, and watches it drain the backlog when it returns."
minutes: 32
objectives:
  - "Explain temporal coupling in a synchronous call and how publishing an event the caller does not wait on removes it"
  - "Name the three couplings async removes -- the caller waits, knows the consumer, and shares its fate -- and what replaces them"
  - "Replace a direct call with an event and show the producer succeeding while the consumer is down"
  - "Show the consumer draining the backlog when it returns, and capture the invariant on evidence rather than a live race"
  - "List the complexity async adds -- eventual consistency, a broker, delivery semantics, ordering and remote failures -- so the trade is honest"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Encoding and Evolution (Message-passing dataflow)"
    url: https://dataintensive.net/
  - title: "Enterprise Integration Patterns -- Messaging"
    url: https://www.enterpriseintegrationpatterns.com/patterns/messaging/Messaging.html
sandbox: { profile: linux, addons: [docker, docker-tools], nodes: 1 }
resources:
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Communication Styles"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
    kind: book
  - title: "The Reactive Manifesto"
    url: https://www.reactivemanifesto.org/
    kind: reference
---

Here is a synchronous order flow that looks reasonable and is quietly fragile. An order service
accepts an order, and before it can tell the customer *order placed*, it calls the email service to
send a confirmation and waits for the reply:

```mermaid
sequenceDiagram
  participant O as Order service
  participant E as Email service
  O->>E: send confirmation (blocks)
  Note over O: order not accepted<br/>until email replies
  E-->>O: ok
  O->>O: now accept the order
```

Read what that costs. The order service cannot accept an order unless the email service is up and
answering. An outage in email -- a service that has nothing to do with whether an order is valid --
becomes an outage in ordering. A slow email service makes every order slow. And the order service has
to know the email service's address and keep a client for it. The business rule is "take the order,
and somebody should eventually send a confirmation," but the synchronous call has encoded it as "take
the order only if email is healthy this instant." The two are not the same, and the gap is where
revenue leaks.

## Turn the call into an event

Asynchronous messaging rewrites the flow around a fact rather than a command. Instead of the order
service *telling* the email service to do something and waiting, it *announces* that something
happened -- an `OrderPlaced` event -- to a broker, and returns the moment the broker durably accepts
it. Whoever cares about orders being placed subscribes and reacts on their own schedule.

```mermaid
sequenceDiagram
  participant O as Order service
  participant B as Broker
  participant E as Email service
  O->>B: publish OrderPlaced
  B-->>O: accepted
  Note over O: order accepted now,<br/>email never consulted
  B-->>E: deliver when E is ready
  E->>E: send confirmation later
```

Three couplings fall away at once. The order service no longer **waits** -- it is done when the event
is stored. It no longer **knows the consumer** -- it publishes to a topic, not to email's address, and
a shipping service and an analytics pipeline can subscribe tomorrow without the order service changing
a line. And it no longer **shares the consumer's fate** -- if email is down, the event sits in the
broker and is delivered when email comes back; the order was accepted regardless.

## See the consumer go down and the orders keep flowing

Set up a broker and two services on a network. The broker is a durable log the order service writes to
and the email service reads from.

```console runnable
$ docker network create shop
ac03ca4392fdbfd7ca458caa66eca6e7d6ad4d7d7c095987a9e639326d7d3a09
$ docker run -d --name broker --network shop redis:7-alpine
b12bc980b9ae6b7ce59ba82d0a1951e6f86204160d30022de1bce11692940580
$ docker run -d --name order-svc --network shop redis:7-alpine tail -f /dev/null
4eb732c3b4044743a7090d515bbcfcecab8c110d54232f744d902694520ffb2b
$ docker run -d --name email-svc --network shop redis:7-alpine tail -f /dev/null
1006fad143fbde2c1abab58e39ac858eab94fadea15fac170f01b0e238f348e6
```

Wait for the broker to be ready rather than sleeping and hoping:

```console runnable
$ wait-for "docker exec order-svc redis-cli -h broker PING" --timeout 30
```

The email service registers interest by creating a consumer group on the `orders` stream. A consumer
group tracks how far this subscriber has read, independently of anyone else and independently of the
messages still sitting in the log:

```console runnable
$ docker exec broker redis-cli XADD orders '*' type OrderPlaced id warmup
1794612851627-0
$ docker exec broker redis-cli XGROUP CREATE orders email 0
OK
```

Now take the email service down -- a crash, a deploy, a bad node, it does not matter which. In the
synchronous world this is an ordering outage. Here it is nothing:

```console runnable
$ docker stop email-svc
email-svc
```

With email dead, the order service accepts three orders, publishing an `OrderPlaced` event for each.
Every one succeeds, because the order service only ever talks to the broker, which is up:

```console runnable
$ docker exec order-svc redis-cli -h broker XADD orders '*' type OrderPlaced id o1
1794612862319-0
$ docker exec order-svc redis-cli -h broker XADD orders '*' type OrderPlaced id o2
1794612862521-0
$ docker exec order-svc redis-cli -h broker XADD orders '*' type OrderPlaced id o3
1794612862713-0
```

The orders were placed. The confirmations have not been sent -- the email service is still down -- and
that is fine, because the events are durably waiting for it in the log:

```console runnable
$ docker exec broker redis-cli XLEN orders
4
```

Bring the email service back. It rejoins its consumer group and reads everything that arrived while it
was gone, in order, from exactly where it left off:

```console runnable
$ docker start email-svc
email-svc
$ wait-for "docker exec email-svc redis-cli -h broker PING" --timeout 30
$ docker exec email-svc redis-cli -h broker XREADGROUP GROUP email worker COUNT 100 STREAMS orders '>'
orders
1794612851627-0
type
OrderPlaced
id
warmup
1794612862319-0
type
OrderPlaced
id
o1
1794612862521-0
type
OrderPlaced
id
o2
1794612862713-0
type
OrderPlaced
id
o3
```

The backlog drained. The three orders that were accepted while email was unreachable now get their
confirmations, late but not lost. That lateness is the whole trade, and the next section is honest
about it.

## What async costs you

Removing the coupling was not free; it moved the difficulty rather than deleting it.

- **Eventual consistency.** The confirmation is not sent when the order is accepted; it is sent *soon*.
  For a brief window the order exists and the email does not. For a confirmation email that is
  obviously fine. For "the customer's balance must reflect this charge before they can see the page" it
  is not, and no amount of messaging makes an asynchronous result appear synchronously.
- **A broker to run.** You have added a stateful, must-not-lose-data component to your architecture.
  It needs capacity planning, monitoring, and a retention policy, and if it loses a message the event
  is gone silently -- nobody was waiting to notice.
- **Delivery semantics.** The broker gives you at-least-once or at-most-once, rarely clean
  exactly-once, so the email consumer must tolerate seeing the same `OrderPlaced` twice without sending
  two emails. Idempotency becomes the consumer's job, not an afterthought.
- **Ordering.** Events are ordered within a partition, not globally. If `OrderPlaced` and
  `OrderCancelled` for the same order can land on different partitions, the consumer can see the cancel
  before the place.
- **Failures surface far away.** When the synchronous call failed, the order service got an error right
  there and then. When an async consumer chokes on a message, the failure is in the email service, long
  after the order service moved on, with nothing but a stuck offset and a growing lag to tell you. The
  debugging story is genuinely harder.

None of these are reasons not to use messaging. They are the bill, and you pay it deliberately in
exchange for a producer that does not fall over when a downstream consumer does.

## Capture the invariant

The producer-succeeds-while-consumer-is-down behaviour is exactly what the task below asserts, and it
does so on captured evidence rather than on the live system, because whether the consumer happens to be
up at the instant a check runs is a race. Capture what happened when it happened; assert the invariant
on the record.

```task
id: am-orders-survive-a-dead-consumer
title: "Orders survive a dead consumer"
goal: |
  The setup has built a broker `broker`, an `order-svc` and an `email-svc` on a network `shop`, with an
  `orders` stream and a consumer group `email` already created. Show that turning the consumer into an
  event lets the producer keep working while the consumer is down, and lets the consumer catch up after.

  1. Stop the `email-svc` container so the consumer is down.
  2. From `order-svc`, publish three `OrderPlaced` events to the `orders` stream (ids `o1`, `o2`, `o3`),
     each with `XADD orders '*' type OrderPlaced id <id>`. Each publish returns an id, which means the
     order was accepted. Capture each as the event `order_accepted ok=1`.
  3. Start `email-svc` again, wait for it to answer PING, drain the group with
     `XREADGROUP GROUP email worker COUNT 100 STREAMS orders '>'`, and acknowledge what it read with
     `XACK` so nothing stays pending.

  The producer never depended on the consumer, so all three orders are accepted while email is down, and
  the three events are still in the durable log. When the consumer comes back it reads the backlog and
  acknowledges it, so the group has no pending entries left. Capture the acceptances to evidence rather
  than letting a check race the restart.
folder: /home/learner/lab/contracts/async
setup: |
  mkdir -p /home/learner/lab/contracts/async
  : > /tmp/evidence.jsonl
  docker rm -f broker order-svc email-svc >/dev/null 2>&1 || true
  docker network rm shop >/dev/null 2>&1 || true
  docker network create shop >/dev/null
  docker run -d --name broker --network shop redis:7-alpine >/dev/null
  docker run -d --name order-svc --network shop redis:7-alpine tail -f /dev/null >/dev/null
  docker run -d --name email-svc --network shop redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec order-svc redis-cli -h broker PING" --timeout 30
  docker exec broker redis-cli DEL orders >/dev/null
  docker exec broker redis-cli XADD orders '*' type OrderPlaced id warmup >/dev/null
  docker exec broker redis-cli XGROUP CREATE orders email 0 >/dev/null
hints:
  - "`docker stop email-svc` takes the consumer down; the broker and order-svc stay up, so publishing is unaffected."
  - "Each `XADD` that returns an id is an accepted order: `docker exec order-svc redis-cli -h broker XADD orders '*' type OrderPlaced id o1 >/dev/null && cap order_accepted ok=1`."
  - "After `docker start email-svc`, `wait-for \"docker exec email-svc redis-cli -h broker PING\" --timeout 30` before you drain the group."
  - "`cap <event> k=v` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence order_accepted --where ok=1 --count 3` checks exactly three were recorded."
  - "`XREADGROUP` with `>` only delivers the backlog; acknowledge it with `XACK orders email <id>...`, taking the ids from `XRANGE orders - +` (the lines that look like `<ms>-<seq>`), so `XPENDING` drops to zero."
checks:
  - name: "three orders were accepted while the consumer was down"
    run: assert-evidence order_accepted --where ok=1 --count 3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "all three events reached the durable log"
    run: docker exec broker redis-cli XLEN orders
    expect: "4"
    within: 15
  - name: "the email service drained the backlog after it came back"
    run: docker exec broker redis-cli XPENDING orders email | head -1
    expect: "0"
    within: 20
solution: |
  cd /home/learner/lab/contracts/async
  docker stop email-svc
  for id in o1 o2 o3; do
    docker exec order-svc redis-cli -h broker XADD orders '*' type OrderPlaced id $id >/dev/null && cap order_accepted ok=1
  done
  docker start email-svc
  wait-for "docker exec email-svc redis-cli -h broker PING" --timeout 30
  docker exec email-svc redis-cli -h broker XREADGROUP GROUP email worker COUNT 100 STREAMS orders '>' >/dev/null
  docker exec email-svc redis-cli -h broker XACK orders email $(docker exec broker redis-cli XRANGE orders - + | grep -E '^[0-9]+-[0-9]+$') >/dev/null
```

Clean up:

```console runnable
$ docker rm -f broker order-svc email-svc
broker
order-svc
email-svc
$ docker network rm shop
shop
```

Asynchronous messaging is the right shape when the caller does not need the result to continue -- when
the real rule is "this happened, and someone should react," not "get me this answer now." It trades a
producer coupled to its consumer's availability for a system that is eventually consistent, carries a
broker, and fails in places far from where the cause was. That trade is sometimes clearly worth it,
sometimes clearly not, and often genuinely close. Making that call deliberately -- from latency,
coupling and failure needs rather than fashion -- is the last lesson of this module.

```quiz
id: am-temporal-coupling
question: "What is the temporal coupling in a synchronous order-to-email call, and how does publishing an event remove it?"
options:
  - text: "The order cannot be accepted unless the email service is up and answering at that instant; publishing an event lets the order service finish as soon as the broker stores it, so email's availability no longer gates the order"
    correct: true
  - text: "The two services must share a clock; the event synchronises their clocks so they agree on order time"
    correct: false
  - text: "The call is slow because email is slow; the event makes the network faster"
    correct: false
  - text: "The order service holds a lock while calling email; the event releases the lock sooner"
    correct: false
explain: "Temporal coupling means the caller's success depends on the callee being available at the moment of the call. A synchronous order-to-email call makes an email outage an ordering outage, because the order is not accepted until email replies. Turning it into an OrderPlaced event the order service publishes and does not wait on breaks that dependency: the order is accepted when the broker durably stores the event, and email reacts whenever it can -- even after it has been down and come back."
```

```quiz
id: am-three-couplings
question: "Beyond not waiting, which coupling does publishing to a topic (rather than calling the consumer directly) also remove?"
options:
  - text: "The producer no longer needs to know the consumer's address or even that it exists, so new consumers can subscribe without the producer changing"
    correct: true
  - text: "The producer no longer needs to serialise its messages, because topics are schemaless"
    correct: false
  - text: "The producer no longer needs the network, because the broker is in-process"
    correct: false
  - text: "The producer no longer needs to handle errors, because topics cannot fail"
    correct: false
explain: "A direct call names the callee -- its address, its client, its very existence are baked into the caller. Publishing to a topic inverts that: the producer announces OrderPlaced to the broker and does not know or care who consumes it, so a shipping service and an analytics pipeline can subscribe later without the order service changing a line. That is why async is the natural shape for fan-out, and it is a different coupling from the temporal one, though they are removed by the same move."
```

```quiz
id: am-the-bill
question: "A team replaces every synchronous call with events to 'decouple everything.' What is the honest cost they have taken on?"
options:
  - text: "Eventual consistency, a broker to operate, delivery and ordering semantics to reason about, and failures that surface in the consumer long after and far from the cause"
    correct: true
  - text: "Nothing real; asynchronous messaging is strictly better and has no downsides once the broker is installed"
    correct: false
  - text: "Only higher latency, which is always acceptable for background work"
    correct: false
  - text: "The loss of all ordering guarantees, which no broker can provide"
    correct: false
explain: "Messaging moves difficulty, it does not delete it. The result is now eventually consistent, so there is a window where the order exists and the email does not -- fine for a confirmation, wrong for 'the balance must show before the page loads.' You run a stateful broker that must not lose data. You inherit at-least-once delivery, so consumers must be idempotent, and partition-local ordering, so cross-entity order is not guaranteed. And failures appear in the consumer, detached from the cause, which is harder to debug than a synchronous error returned on the spot. Decouple where the caller truly need not wait, not everywhere by reflex."
```

```mistakes
- mistake: "Making a synchronous call for work the caller does not actually need finished"
  fix: "If the real rule is 'this happened and someone should react,' a synchronous call encodes a stricter, wrong rule: 'do this now or fail.' That makes an unrelated downstream outage your own. Publish an event the caller does not wait on, and the caller succeeds the moment the event is durably stored, with the reaction happening on the consumer's schedule."
- mistake: "Assuming an event means the work is done"
  fix: "A published event means the work will happen soon, not now. There is a window where the order exists and the confirmation has not been sent. For a confirmation that is fine; for anything a user must see as already-applied on their next request, eventual consistency is the wrong model and you need the synchronous result or a read-your-writes design."
- mistake: "Writing an async consumer that is not idempotent"
  fix: "Brokers deliver at-least-once far more often than exactly-once, so the same OrderPlaced can arrive twice after a redelivery or a consumer restart. A consumer that sends an email per delivery sends duplicates. Make the effect idempotent -- key it on the order id, record what you have already handled -- so a repeat delivery is a no-op."
- mistake: "Treating the broker as fire-and-forget infrastructure you do not have to run"
  fix: "The broker is now a stateful component on the critical path of every decoupled interaction. If it loses a message, the event is gone and nobody was waiting to notice. It needs capacity, monitoring, a retention policy and a durability story, and the producer should only consider an event published once the broker has durably accepted it."
```
