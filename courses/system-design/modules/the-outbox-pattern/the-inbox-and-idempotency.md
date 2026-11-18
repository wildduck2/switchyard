---
id: the-inbox-and-idempotency
title: "The inbox and idempotency"
summary: "The outbox relay is at-least-once, so a consumer will sometimes see the same event twice. If the effect is not naturally idempotent -- crediting a balance, incrementing a counter, calling another service -- a duplicate corrupts state. The fix on the consumer side is an inbox: record each event's id as you process it, in the same transaction as the effect, and skip any id you have already seen. This lesson builds a non-idempotent consumer, breaks it with a redelivery, then adds an inbox so a redelivered event has exactly one effect. It also covers idempotency keys and where natural idempotency lets you skip the inbox."
minutes: 32
objectives:
  - Explain why an at-least-once source forces the consumer to be idempotent
  - Break a non-idempotent consumer by redelivering one event and reading the double effect
  - Build an inbox that records each processed event id in the same transaction as its effect
  - Show the same redelivery now has exactly one effect, and read the inbox as the dedupe record
  - "Compare the inbox with natural idempotency and client-supplied idempotency keys"
sources:
  - title: "microservices.io -- Idempotent Consumer pattern"
    url: https://microservices.io/patterns/communication-style/idempotent-consumer.html
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Future of Data Systems (operation identifiers, deduplication)"
    url: https://dataintensive.net/
resources:
  - title: "Stripe -- Idempotent Requests"
    url: https://docs.stripe.com/api/idempotent_requests
    kind: reference
    note: "The client-supplied idempotency key, the inbox's cousin at an API boundary."
---

The outbox gave you at-least-once delivery: no event is ever lost, but some arrive more than once. That
promise is only half a system. It is worth nothing to the consumer if processing the same event twice
does the wrong thing. If the event is `AccountCredited:50`, the second delivery credits another 50 and
the balance is now wrong by exactly the amount of one duplicate. At-least-once from the producer *demands*
idempotency at the consumer; the two are a matched pair, and a design that has one without the other is
broken.

**Idempotent** means applying an operation more than once has the same effect as applying it once. Some
operations are naturally idempotent -- `SET balance = 50` lands on 50 no matter how many times you run it.
Many are not -- `balance = balance + 50` depends on the starting value, so running it twice doubles the
credit. The dangerous ones are the read-modify-write effects and, worse, the side effects that leave the
database entirely: sending an email, charging a card, calling a downstream API. You cannot un-send an
email by running a `SET`.

## Break a non-idempotent consumer

Start a Postgres for the consumer's state and a Redis broker holding the event stream. The consumer
reads events and applies them to an `accounts` balance.

```console runnable
$ docker network create obx
369fe506d08b116a253ed14c0234d51a9a811b7b0cb2390154165244ac2d3d65
$ docker run -d --name pg --network obx \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17
3f16a36f8cfb7d0f2f94c5fe2f50aa51df9abc508def4214266e8445ea0dc35a
$ docker run -d --name broker --network obx redis:7-alpine
8a4c8d1c06ad5df470abae105bae1c561a7bacd792baf1d5f9b997fa0dac201d
$ docker run -d --name app --network obx redis:7-alpine tail -f /dev/null
608e6713e0734e0fab67e43534f25cccdae0a3cef13646f9998c00817932a763
$ wait-for --timeout 60 -- docker exec pg pg_isready -U postgres -q
$ wait-for --timeout 30 -- docker exec app redis-cli -h broker PING
```

One account, starting at zero:

```console runnable
$ docker exec pg psql -U postgres -c "CREATE TABLE accounts (id int PRIMARY KEY, balance int NOT NULL)"
CREATE TABLE
$ docker exec pg psql -U postgres -c "INSERT INTO accounts VALUES (1, 0)"
INSERT 0 1
```

Each event has an id so you can tell one from another. The relay from the previous lesson, being
at-least-once, delivers event `e1` ("credit account 1 by 50") twice -- the classic crash-and-replay.
Put it on the broker's list twice:

```console runnable
$ docker exec app redis-cli -h broker RPUSH stream "e1:credit:1:50"
1
$ docker exec app redis-cli -h broker RPUSH stream "e1:credit:1:50"
2
```

The naive consumer reads each delivery and applies the credit with a read-modify-write update, with no
memory of what it has already seen. Process both deliveries:

```console runnable
$ docker exec pg psql -U postgres -c "UPDATE accounts SET balance = balance + 50 WHERE id = 1"
UPDATE 1
$ docker exec pg psql -U postgres -c "UPDATE accounts SET balance = balance + 50 WHERE id = 1"
UPDATE 1
$ docker exec pg psql -U postgres -tAc "SELECT balance FROM accounts WHERE id = 1"
100
```

The balance is 100. Event `e1` represents a single 50-credit that happened once in the real world, and
the account has been credited twice for it. This is not a rare edge case you can wave away -- at-least-once
guarantees it will happen, so a consumer that cannot tolerate it is simply wrong.

## Add an inbox

The inbox is the mirror of the outbox. Where the outbox records events the producer is about to send,
the inbox records events the consumer has already processed. Before applying an effect, the consumer
asks: have I seen this event id before? If yes, skip it. If no, apply the effect **and** record the id,
both in the same transaction, so the "I have seen it" fact is as durable and as atomic as the effect
itself.

```mermaid
stateDiagram-v2
  [*] --> Received
  Received --> Seen: id already in inbox
  Received --> Apply: id is new
  Seen --> Skipped: do nothing
  Apply --> Done: INSERT inbox id + apply effect\nin ONE transaction, COMMIT
  Skipped --> [*]
  Done --> [*]
```

The one-transaction part is the whole trick, and it is the outbox's lesson applied again: if you applied
the effect and recorded the id as two separate commits, a crash between them would either apply without
recording (so a redelivery applies again) or record without applying (so the effect is lost). Putting the
inbox insert and the effect in one transaction makes "processed" mean exactly "effect applied", with no
gap.

Reset the account and build the inbox:

```console runnable
$ docker exec pg psql -U postgres -c "UPDATE accounts SET balance = 0 WHERE id = 1"
UPDATE 1
$ docker exec pg psql -U postgres -c "CREATE TABLE inbox (event_id text PRIMARY KEY, processed_at timestamptz NOT NULL DEFAULT now())"
CREATE TABLE
```

The primary key on `event_id` does the deduplication for you: a second insert of the same id raises a
unique violation, and the transaction that would have double-credited is rolled back whole. Process the
first delivery of `e1` -- insert the id and apply the credit together:

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
BEGIN;
INSERT INTO inbox (event_id) VALUES ('e1');
UPDATE accounts SET balance = balance + 50 WHERE id = 1;
COMMIT;
SQL
BEGIN
INSERT 0 1
UPDATE 1
COMMIT
```

Now the redelivery. The same transaction runs again, and the `INSERT` into the inbox hits the primary
key. `ON_ERROR_STOP=1` turns the error into a non-zero exit and the `COMMIT` never runs, so the whole
transaction -- the credit included -- is thrown away:

```console runnable
$ docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL'
BEGIN;
INSERT INTO inbox (event_id) VALUES ('e1');
UPDATE accounts SET balance = balance + 50 WHERE id = 1;
COMMIT;
SQL
BEGIN
ERROR:  duplicate key value violates unique constraint "inbox_pkey"
DETAIL:  Key (event_id)=(e1) already exists.
```

That second block fails on the duplicate id. Read the balance and the inbox:

```console runnable
$ docker exec pg psql -U postgres -tAc "SELECT balance FROM accounts WHERE id = 1"
50
$ docker exec pg psql -U postgres -tAc "SELECT count(*) FROM inbox WHERE event_id = 'e1'"
1
```

The balance is 50 and the inbox has exactly one row for `e1`. The event was delivered twice and applied
once, which is **effectively-once**: at-least-once delivery from the outbox, plus dedupe at the inbox,
adds up to each event having exactly one effect. Note what effectively-once is *not* -- it is not a
promise that the network delivers each message once. The duplicate still arrived; the consumer refused to
act on it twice.

## Idempotency keys and natural idempotency

The inbox is the general mechanism, but it is not the only one, and sometimes you need less.

**Natural idempotency.** If the effect is a blind write that does not depend on the current state --
`UPDATE accounts SET balance = 50`, or an upsert that sets a row to a fixed value -- then applying it
twice is harmless and you may not need an inbox at all. This is why event payloads are often written as
*states* ("balance is now 50") rather than *deltas* ("add 50"): a state is idempotent, a delta is not.
When you can shape the event that way, do, because it removes a whole class of bug for free. The catch is
that many real effects genuinely are deltas or external side effects, and for those natural idempotency
is not available.

**Idempotency keys.** The same idea pushed out to an API boundary. A client that calls `POST /charges`
and gets no response does not know whether the charge went through, so it retries -- and might charge the
card twice. The fix is for the client to send an **idempotency key** with the request, a unique id it
generates once and reuses on every retry of that same logical operation. The server keeps a table of keys
it has already acted on -- an inbox by another name -- and on a repeated key it returns the stored result
of the first call instead of doing the work again. Stripe's API works exactly this way. The inbox and the
idempotency key are the same pattern at two different boundaries: dedupe by a stable id, recorded
atomically with the effect.

```mermaid
flowchart TB
  P[Producer: outbox relay] -->|at-least-once, may duplicate| S[Broker / stream]
  S --> C{Consumer: seen this id?}
  C -->|yes| Skip[Skip -- effect already applied once]
  C -->|no| Do[Apply effect + record id in one tx]
  Do --> State[(Consumer state: effectively-once)]
```

```task
id: inbox-exactly-once-effect
title: "Dedupe a redelivered event"
goal: |
  The setup has built a network `obx` with Postgres `pg`, a Redis broker `broker`, and an `app`
  container with `redis-cli`. In Postgres: an `accounts` table with account 1 at balance 0, and an
  empty `inbox` table whose primary key is `event_id text`. The broker's list `stream` already holds
  the event `e1:credit:1:50` twice -- a single credit the at-least-once relay delivered twice.

  Make the duplicate harmless.

  1. Process the first delivery: in one transaction, `INSERT INTO inbox (event_id) VALUES ('e1')` and
     `UPDATE accounts SET balance = balance + 50 WHERE id = 1`, then `COMMIT`. Capture
     `applied event=e1 ok=1`.
  2. Process the second (duplicate) delivery with the exact same transaction. The inbox insert will
     violate the primary key and the transaction will abort. Capture the outcome as `applied event=e1
     ok=0` (the second application did not happen).

  Run psql with `-v ON_ERROR_STOP=1` so the duplicate id aborts the whole transaction, credit included.
  Capture each attempt with `cap` and let the checks assert the balance.
hints:
  - "Feed each transaction over a heredoc: `docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL' ... SQL` and branch on its exit status with `&& cap applied event=e1 ok=1 || cap applied event=e1 ok=0`."
  - "The second transaction is byte-for-byte the first; the primary key on event_id is what makes it fail."
  - "A balance of 50 and one inbox row for e1 is the effectively-once result -- delivered twice, applied once."
  - "`assert-evidence applied --where ok=1 --count 1` and `assert-evidence applied --where ok=0 --count 1` together say one application took and one was refused."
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
  docker exec pg psql -U postgres -q -c "CREATE TABLE accounts (id int PRIMARY KEY, balance int NOT NULL)"
  docker exec pg psql -U postgres -q -c "INSERT INTO accounts VALUES (1, 0)"
  docker exec pg psql -U postgres -q -c "CREATE TABLE inbox (event_id text PRIMARY KEY, processed_at timestamptz NOT NULL DEFAULT now())"
  docker exec app redis-cli -h broker RPUSH stream "e1:credit:1:50" >/dev/null
  docker exec app redis-cli -h broker RPUSH stream "e1:credit:1:50" >/dev/null
checks:
  - name: "the account was credited exactly once despite two deliveries"
    run: docker exec pg psql -U postgres -tAc "SELECT balance FROM accounts WHERE id = 1"
    expect: "50"
    within: 15
  - name: "the inbox records the event id once"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM inbox WHERE event_id = 'e1'"
    expect: "1"
    within: 15
  - name: "the first application was captured as applied"
    run: assert-evidence applied --where ok=1 --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the duplicate was captured as refused"
    run: assert-evidence applied --where ok=0 --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL' && cap applied event=e1 ok=1 || cap applied event=e1 ok=0
  BEGIN;
  INSERT INTO inbox (event_id) VALUES ('e1');
  UPDATE accounts SET balance = balance + 50 WHERE id = 1;
  COMMIT;
  SQL
  docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 <<'SQL' && cap applied event=e1 ok=1 || cap applied event=e1 ok=0
  BEGIN;
  INSERT INTO inbox (event_id) VALUES ('e1');
  UPDATE accounts SET balance = balance + 50 WHERE id = 1;
  COMMIT;
  SQL
```

```console runnable
$ docker rm -f pg broker app
pg
broker
app
$ docker network rm obx
obx
```

The outbox and the inbox are the two halves of end-to-end exactly-once effects across a database and a
broker, and neither works without the other. The outbox makes the producer never lose an event, at the
cost of sometimes sending it twice. The inbox makes the consumer never act on an event twice, so the
duplicates the outbox admits cost nothing. Put them together and a committed change on one side produces
exactly one effect on the other, across two systems that share no transaction and across every crash in
between -- which is the guarantee the whole module set out to buy.

```quiz
id: inbox-why
question: "Why does an at-least-once delivery source force the consumer to be idempotent?"
options:
  - text: "At-least-once means some events are delivered more than once, so a consumer whose effect is not idempotent will apply that effect too many times and corrupt its state"
    correct: true
  - text: "Because at-least-once delivery is slower, and idempotency speeds it back up"
    correct: false
  - text: "Because the broker requires consumers to acknowledge each message exactly once"
    correct: false
  - text: "It does not; at-least-once already guarantees each event is processed once"
    correct: false
explain: "At-least-once trades the risk of loss for the certainty of occasional duplicates -- it will deliver some events more than once. If applying an event twice changes the result (balance = balance + 50 run twice), the consumer's state goes wrong. Idempotency at the consumer is the matched other half: it lets the guaranteed duplicates land without doing damage."
```

```quiz
id: inbox-one-tx
question: "Why must the inbox insert and the effect be in the same transaction?"
options:
  - text: "So that 'event recorded as processed' and 'effect applied' are atomic -- a crash between two separate commits would either reprocess the event or lose the effect"
    correct: true
  - text: "Because Postgres requires inserts and updates to share a transaction"
    correct: false
  - text: "To make the consumer faster by batching two statements"
    correct: false
  - text: "So the inbox row can be rolled back without touching the effect"
    correct: false
explain: "If you recorded the id in one transaction and applied the effect in another, a crash in the gap breaks the pairing: record-then-crash means the effect never happens but redelivery is now skipped (lost effect), and apply-then-crash means the effect happened but the id was not recorded (redelivery reapplies). One transaction makes 'processed' mean exactly 'effect applied', with no window where they disagree."
```

```quiz
id: inbox-effectively-once
question: "After the inbox dedupes a redelivered event, we say the system has effectively-once processing. What does that actually mean?"
options:
  - text: "The event may still be delivered more than once, but it produces exactly one effect because the consumer refuses to apply a duplicate"
    correct: true
  - text: "The network now guarantees each message is transmitted exactly one time"
    correct: false
  - text: "The producer stops sending duplicates once the consumer acknowledges the first copy"
    correct: false
  - text: "Duplicates are silently dropped by the broker before the consumer sees them"
    correct: false
explain: "Effectively-once is about effects, not transmissions. The duplicate still arrives at the consumer -- the broker and relay are unchanged. What changes is that the consumer checks the event id against its inbox and declines to apply an id it has already applied, so two deliveries yield one credit. There is no exactly-once network; there is at-least-once delivery plus consumer-side dedupe that adds up to one effect."
```

```quiz
id: inbox-natural
question: "When can you skip the inbox and rely on natural idempotency instead?"
options:
  - text: "When the effect is a blind write that does not depend on current state -- setting a row to a fixed value -- so applying it twice lands on the same result; it does not help for deltas or external side effects"
    correct: true
  - text: "Whenever the broker is configured for at-least-once delivery"
    correct: false
  - text: "Only when there is a single consumer, never with a consumer group"
    correct: false
  - text: "Never; the inbox is always strictly required"
    correct: false
explain: "An effect like SET balance = 50 is idempotent by nature: run it any number of times and the balance is 50, so a duplicate is harmless and no inbox is needed. This is why events are often modeled as states rather than deltas. But read-modify-write effects (balance = balance + 50) and side effects that leave the database (charge a card, send an email) are not naturally idempotent, and for those you need the inbox or an idempotency key."
```

```mistakes
- mistake: "Consuming an at-least-once stream with a non-idempotent effect and no dedupe"
  fix: "At-least-once will deliver some events twice, guaranteed, so a read-modify-write or external side effect will eventually run twice and corrupt state. Add an inbox keyed on the event id, or an idempotency key, before trusting the consumer."
- mistake: "Recording the processed event id in a separate transaction from the effect"
  fix: "A crash between the two commits either loses the effect or lets a redelivery reapply it. Insert the id and apply the effect in one transaction so processed means exactly effect-applied."
- mistake: "Modeling events as deltas (add 50) when a state (balance is 50) would do"
  fix: "A delta is not idempotent and forces you to dedupe; a state is idempotent and a duplicate is harmless. When the domain allows it, send the resulting state so natural idempotency protects you for free."
- mistake: "Letting the inbox table grow without bound"
  fix: "You only need to remember ids long enough to outlast any possible redelivery. Keep a retention window -- prune inbox rows older than the broker's maximum redelivery horizon -- rather than storing every id processed for all time."
```
