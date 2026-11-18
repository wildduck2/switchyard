---
id: duplicates-and-idempotency
title: "Duplicates and idempotency"
summary: "At-least-once delivery hands you duplicates, and the previous lesson left a card charged twice. This lesson pays that bill. An idempotent consumer is one where processing a message a second time has no effect beyond the first, and there are two honest ways to get there: give every effect a natural key so re-applying it overwrites rather than adds, or record the message's own id in a dedup store and skip anything you have already seen. You make a redelivered charge a no-op both ways, then meet the trap that the naive dedup store hides -- the mark and the effect are two steps, and a crash between them loses the effect while swearing it was done."
minutes: 34
objectives:
  - "Define an idempotent operation and tell it apart from a merely retryable one"
  - "Make an effect idempotent by keying it on a stable id so a redelivery overwrites instead of appending"
  - "Make a consumer idempotent with a dedup store that records processed message ids and skips repeats"
  - "Reproduce the atomicity gap in the mark-then-act and act-then-mark orderings, and say which failure each gives"
  - "Capture the second delivery and assert that the effect count stayed at one over the evidence"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing"
    url: https://dataintensive.net/
  - title: "Designing Event-Driven Systems (Stopford, free ebook)"
    url: https://www.confluent.io/designing-event-driven-systems/
resources:
  - title: "Kafka: The Definitive Guide, 2nd ed -- Reliable Data Delivery"
    url: https://www.oreilly.com/library/view/kafka-the-definitive/9781492043080/
    kind: book
    note: "The idempotent-consumer and dedup-store patterns, and where their atomicity windows live."
  - title: "Redis SET with NX and HSET"
    url: https://redis.io/docs/latest/commands/set/
    kind: reference
    note: "SET key value NX returns a value only on first write -- the atomic test-and-set behind a dedup store."
---

The last lesson left a card charged twice and a promise that the duplicate could be made harmless.
This is how. The word for it is **idempotency**, and it is the single most useful property a consumer
in an at-least-once system can have. An operation is idempotent when doing it a second time, a third
time, a hundredth time, leaves the system in the same state as doing it once. Setting a value to 7 is
idempotent -- it is 7 afterward no matter how many times you set it. Adding 7 to a counter is not --
each repeat moves the total. At-least-once delivery means every consumer will eventually see a message
twice, so the job is to make the *processing* of a message idempotent even when the underlying work,
like a charge, is not naturally so.

Note the distinction from a merely *retryable* operation. A retryable operation is one you are allowed
to attempt again after a failure; it says nothing about what happens if the first attempt actually
succeeded and you retry anyway. Idempotency is the stronger promise that the retry is safe *even when
the first attempt already took effect*. In an at-least-once world you never know whether the first
attempt took effect -- that was the whole problem -- so retryable is not enough. You need idempotent.

## Two honest routes to idempotent

There are exactly two places to put the idempotency, and they correspond to the two questions you can
ask on redelivery.

```mermaid
flowchart TB
  M["message redelivered"] --> Q{how do we make the repeat a no-op?}
  Q -->|key the effect| E["write to a slot named by a stable id;<br/>re-writing the same slot changes nothing"]
  Q -->|remember the id| D["check a dedup store for the id;<br/>skip the work if already seen"]
  E --> OK["same state either way"]
  D --> OK
```

The first route makes the **effect** idempotent: instead of appending to a ledger, write to a slot
named after something stable in the message, so a second write lands on the same slot and overwrites
it. The second route makes the **consumer** idempotent: keep a record of which message ids you have
already processed, and when one comes back, recognise it and do nothing. The first is cleaner when the
work has a natural key; the second is a general fallback when it does not. We will do both against the
same redelivered charge from last lesson.

## A broker and a redelivery

Same `redis:7-alpine` broker as before. Start it, wait for it, clear the keys.

```console runnable
$ docker run -d --name broker redis:7-alpine
6cd24f345394b0e517c8b950d9d6eac67a98f2981a9269e1b7bf3c3c0a41265a
$ wait-for --timeout 30 -- docker exec broker redis-cli PING
$ docker exec broker redis-cli DEL jobs processing effects balances seen
0
```

The message carries an order id, which is the stable thing we will key on. Deliver it, and to model
the at-least-once duplicate, process it twice -- once by the original consumer, once by the recovery
consumer that reclaimed it after a crash before the ack.

## Route one: key the effect

Last lesson's ledger was a list and `RPUSH` appended, so two deliveries made two rows. Replace the
list with a hash keyed by order id. `HSET balances ord-2 charged` writes the field `ord-2`; running it
again writes the *same* field, so the hash still has exactly one entry for `ord-2`. The effect is now
idempotent by construction.

```console runnable
$ docker exec broker redis-cli HSET balances ord-2 charged
1
$ docker exec broker redis-cli HSET balances ord-2 charged
0
```

Two deliveries, two `HSET` calls, and the ledger holds one charge:

```console runnable
$ docker exec broker redis-cli HLEN balances
1
$ docker exec broker redis-cli HGET balances ord-2
charged
```

`HLEN` is 1. The second delivery overwrote the first field with the identical value and changed
nothing observable. This is the nicest kind of idempotency because there is no separate bookkeeping to
keep consistent -- the dedup *is* the write. It works whenever the effect can be expressed as "set the
state for key K to V" rather than "do one more of a thing". A great many real effects can be rewritten
this way: "mark order 42 paid" instead of "insert a payment row", "set the user's email to X" instead
of "append an email-change". When you can, prefer it.

## Route two: a dedup store

Some effects have no natural slot -- you really do want to send exactly one receipt email, and
"sending an email" is not a value you can overwrite. For those, remember the message id. The consumer
keeps a set of ids it has already handled, and before doing the work it atomically tests-and-adds the
id: if the id was new, do the work; if it was already there, skip. Redis `SET key value NX` is that
atomic test-and-set -- it writes only if the key did not exist, and reports whether it wrote.

```console runnable
$ docker exec broker redis-cli SET seen:ord-7 1 NX
OK
$ docker exec broker redis-cli SET seen:ord-7 1 NX
```

The first `SET ... NX` returned `OK` -- the id was new, so the consumer would do the work. The second
returned an empty reply -- the id was already there, so the consumer skips. Wrap the real work in that
test and a redelivery costs one Redis round-trip and nothing else. The set of seen ids needs a TTL in
practice, or it grows forever; you keep ids long enough to outlast any possible redelivery and let
them expire after that, which is a bet on the maximum redelivery delay rather than a proof, but a safe
one if you size it generously.

## The trap: the mark and the act are two steps

The dedup store has a gap the keyed effect does not, and it is worth meeting head-on because it is the
most common way an idempotent consumer is quietly broken. The consumer does two things -- mark the id
as seen, and do the work -- and they are separate operations, so a crash can land between them. The
order you put them in decides which way it fails.

```mermaid
sequenceDiagram
  participant C as Consumer
  participant S as Dedup store
  participant W as The work
  Note over C,W: mark-then-act
  C->>S: mark id seen
  C--xC: crash before the work
  Note over C,W: redelivery sees "already seen" -> skips -> effect LOST
  Note over C,W: act-then-mark
  C->>W: do the work
  C--xC: crash before the mark
  Note over C,W: redelivery sees "not seen" -> redoes -> effect DUPLICATED
```

Mark first, and a crash after the mark but before the work leaves an id recorded as handled for work
that never happened. The redelivery checks the store, sees the id, and skips -- so the effect is
**lost**, and worse, lost silently while the dedup store swears it was done. Act first, and a crash
after the work but before the mark leaves work done with no record of it. The redelivery sees an
unknown id and does the work again -- a **duplicate**, exactly the thing the dedup store was supposed
to prevent. So the naive two-step dedup store does not actually give you idempotency; it just moves
the at-least-once-versus-at-most-once choice from the broker's ack into your own two lines of code.

The way out is to stop treating them as two steps. Either make the mark and the effect one atomic unit
-- a single transaction that writes both, so a crash leaves both or neither -- or go back to route one
and key the effect so there is nothing to mark. The keyed effect wins precisely because it collapses
the two steps into one write that cannot half-happen. The atomic-transaction route is real too, and it
is the heart of exactly-once, which is the next lesson. For now the task proves route one does what it
claims: a redelivery leaves the ledger at one.

```task
id: dsem-idempotent-consumer
title: "Make the redelivery a no-op"
goal: |
  The setup has started a Redis container `broker`, waited for `PING`, cleared the keys, and truncated
  `/tmp/evidence.jsonl`. A message `charge:ord-2` will be delivered twice, modelling an at-least-once
  redelivery after a crash.

  Make the second delivery have no effect beyond the first, using the keyed-effect route.

  1. First delivery: record the charge with `HSET balances ord-2 charged`. Capture the event `deliver`
     with `n=1`.
  2. Second delivery (the redelivery): record it the same way, `HSET balances ord-2 charged` again.
     Capture the event `deliver` with `n=2`.
  3. After both, read `HLEN balances` into a variable and capture the event `ledger` with `count=N`.

  You should capture two `deliver` events (the message really was processed twice) but a `ledger`
  count of 1 (the effect happened once). That gap -- processed twice, effect once -- is idempotency.
hints:
  - "`HSET balances ord-2 charged` writes the field named ord-2; running it again overwrites the same field, so the hash never grows past one entry for that order."
  - "Capture the two deliveries as the same event with a different field: `cap deliver n=1` then `cap deliver n=2`, so `assert-evidence deliver --count 2` sees both."
  - "`c=$(docker exec broker redis-cli HLEN balances); cap ledger count=$c` records the effect count as a bare number."
  - "The point is the mismatch: two deliver events, one ledger count. A list with RPUSH would have given count=2 -- the hash key is what makes the repeat a no-op."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f broker >/dev/null 2>&1
  docker run -d --name broker redis:7-alpine >/dev/null
  wait-for --timeout 30 -- docker exec broker redis-cli PING
  docker exec broker redis-cli DEL jobs processing effects balances seen >/dev/null
checks:
  - name: "the message was delivered twice"
    run: assert-evidence deliver --count 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the effect happened exactly once: the ledger count is 1"
    run: assert-evidence ledger --where count=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the ledger really holds one charge for ord-2 and nothing else"
    run: docker exec broker sh -c '[ "$(redis-cli HLEN balances)" = 1 ] && [ "$(redis-cli HGET balances ord-2)" = charged ]' && echo ONE
    expect: ONE
    within: 15
solution: |
  docker exec broker redis-cli HSET balances ord-2 charged >/dev/null
  cap deliver n=1
  docker exec broker redis-cli HSET balances ord-2 charged >/dev/null
  cap deliver n=2
  c=$(docker exec broker redis-cli HLEN balances); cap ledger count=$c
```

```console runnable
$ docker rm -f broker
broker
```

Idempotency is the tax at-least-once makes you pay, and these are the two honest ways to pay it: key
the effect so the repeat overwrites, or remember the id and skip -- but only if the remember and the
act are one atomic unit, because two steps reintroduce the very loss-or-duplicate choice you were
trying to escape. Hold onto that last point. When people say a system is "exactly-once", what they
have built is at-least-once delivery plus an idempotent effect, made atomic. Naming that precisely,
and seeing what it actually requires, is the last lesson of the module.

```quiz
id: dsem-idem-def
question: "Which operation is idempotent -- safe to apply any number of times with the same result as applying it once?"
options:
  - text: "`SET balance:ord-2 = charged` -- writing the same value to the same key leaves the same state no matter how many times it runs"
    correct: true
  - text: "`INCR charges` -- incrementing a counter, because each call is a valid operation"
    correct: false
  - text: "`RPUSH effects charge:ord-2` -- appending to a list, because the list reliably stores the message"
    correct: false
  - text: "`send_email(receipt)` -- sending a receipt, because email delivery is itself reliable"
    correct: false
explain: "Idempotency is about the state after repeats, not about whether each call is valid. Setting a key to a fixed value is idempotent: the state is identical after one write or ten. Incrementing a counter and appending to a list both move the state on every call, so a redelivery changes the result. Sending an email has a visible external effect each time. The first is the keyed-effect route; the others need a dedup layer to become safe under at-least-once."
```

```quiz
id: dsem-keyed-effect
question: "Last lesson's duplicate came from `RPUSH effects charge:ord-2` running twice. Replacing it with `HSET balances ord-2 charged` fixes the duplicate. Why?"
options:
  - text: "The second HSET writes the same field `ord-2` with the same value, overwriting rather than adding, so the ledger holds one entry however many times the message is redelivered"
    correct: true
  - text: "HSET refuses to write a field that already exists, so the second call is rejected"
    correct: false
  - text: "Redis deduplicates identical commands automatically within a time window"
    correct: false
  - text: "HSET is slower, so the redelivery times out before it can add a second entry"
    correct: false
explain: "RPUSH appends, so two deliveries made two rows. HSET addresses a slot by the field name, and the order id is a stable name, so the second delivery lands on the same slot and overwrites it with an identical value -- the state does not move. There is no rejection; HSET happily writes an existing field, and that is the point, because overwriting with the same value is exactly a no-op. Keying the effect collapses dedup into the write itself, with no separate bookkeeping to keep consistent."
```

```quiz
id: dsem-dedup-gap
question: "A consumer marks the message id as seen in a dedup store, then does the work, and it crashes between the two. What happens on redelivery?"
options:
  - text: "The redelivery finds the id already marked and skips the work, so the effect is lost -- silently, while the dedup store reports the message as handled"
    correct: true
  - text: "The redelivery redoes the work, producing a duplicate, because the crash rolled back the mark"
    correct: false
  - text: "Nothing is wrong: marking first guarantees exactly-once because the id is recorded before anything else"
    correct: false
  - text: "Redis detects the crash and removes the mark so the work can be retried"
    correct: false
explain: "Mark-then-act fails toward loss: the id is recorded as handled, but the work never ran, so the redelivery sees a known id and skips -- the effect is gone and the store lies that it was done. Act-then-mark fails the other way, toward a duplicate. Either ordering of two separate steps reintroduces the loss-versus-duplicate choice inside your own code. The fix is to make the mark and the effect one atomic unit, or to key the effect so there is no separate mark at all."
```

```quiz
id: dsem-retryable-vs-idem
question: "What is the difference between an operation that is merely retryable and one that is idempotent, and why does at-least-once need the stronger one?"
options:
  - text: "Retryable means safe to attempt again after a failure; idempotent means safe to apply again even when the first attempt already succeeded. At-least-once redelivers messages whose first processing may well have succeeded, so retryable is not enough"
    correct: true
  - text: "They are the same property under two names; any retryable operation is automatically idempotent"
    correct: false
  - text: "Idempotent is weaker: it only promises the operation can be retried, while retryable promises the same result"
    correct: false
  - text: "Retryable applies to reads and idempotent applies to writes; at-least-once is a write guarantee, so it needs idempotent"
    correct: false
explain: "Retryable says nothing about the case where the first attempt actually took effect -- it only licenses another attempt after an observed failure. Idempotency covers precisely the dangerous case: the first attempt succeeded, you did not learn that it did, and you apply it again anyway. At-least-once delivery is exactly that situation, because a redelivery happens when an ack was lost, which is most likely after the work already ran. So a consumer under at-least-once must be idempotent, not just retryable."
```
