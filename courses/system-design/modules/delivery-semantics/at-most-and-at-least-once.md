---
id: at-most-and-at-least-once
title: "At-most-once and at-least-once"
summary: "A broker's delivery guarantee is not a feature you turn on; it is a consequence of one decision, made by the consumer, about when to acknowledge a message relative to when it does the work. Acknowledge first and a crash loses the message: at-most-once. Acknowledge last and a crash redelivers it: at-least-once. There is no third setting that quietly avoids both, because the network that carries the acknowledgement can lose it too. You reproduce both outcomes against a Redis queue -- a message that vanishes and a message that runs twice -- and capture each as durable evidence."
minutes: 32
objectives:
  - "Explain that a delivery guarantee follows from when the consumer acknowledges, not from a broker flag"
  - "Reproduce at-most-once by acknowledging before the work and crashing: the message is lost"
  - "Reproduce at-least-once with a reliable queue and a crash after the work: the message is redelivered and the effect happens twice"
  - "Say why a lost acknowledgement makes a duplicate unavoidable, so at-least-once cannot be tightened into exactly-once on the wire"
  - "Capture each transient outcome with cap and assert the invariant over the evidence rather than on a live race"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing"
    url: https://dataintensive.net/
  - title: "Kafka: The Definitive Guide, 2nd ed -- Reliable Data Delivery"
    url: https://www.oreilly.com/library/view/kafka-the-definitive/9781492043080/
resources:
  - title: "Designing Event-Driven Systems (Stopford, free ebook)"
    url: https://www.confluent.io/designing-event-driven-systems/
    kind: book
    note: "Chapters on delivery guarantees and why the ack boundary is where the semantics live."
  - title: "Redis LMOVE and the reliable-queue pattern"
    url: https://redis.io/docs/latest/commands/lmove/
    kind: reference
    note: "The atomic move to an in-flight list that turns a plain list into an at-least-once queue."
---

Every broker in this part promises something about a message it hands you, and the promise is always
one of exactly two things. Either the broker guarantees it will never deliver the same message twice,
and accepts that under failure a message may never be delivered at all -- that is **at-most-once**. Or
it guarantees every message is delivered, and accepts that under failure the same message may be
delivered more than once -- that is **at-least-once**. People want a third option, *exactly once*, and
the point of this module is that the wire cannot give it to you; the best you reach is an at-least-once
delivery whose *effect* happens once, which is a different and harder thing, and it is the subject of
the next two lessons.

The surprising part is where the choice between the two lives. It is not a knob on the broker. It is a
single decision the consumer makes: **when do I acknowledge the message relative to when I do the
work it asks for?** An acknowledgement -- an ack -- is the consumer telling the broker *I have this,
you can forget it now*. Everything about delivery semantics follows from whether that sentence is said
before the work or after it.

## The ack is the whole story

Picture a consumer that has three things to do with a message: take it from the broker, do the work
(charge a card, write a row, send an email), and ack so the broker drops it. The order of the last two
is the only real choice, and each order fails in its own direction when the consumer crashes at the
worst possible instant.

```mermaid
sequenceDiagram
  participant B as Broker
  participant C as Consumer
  Note over B,C: at-most-once -- ack first
  B->>C: deliver msg
  C->>B: ack (broker forgets it)
  C--xC: crash before the work
  Note over B,C: work never ran, msg gone -- LOST
  Note over B,C: at-least-once -- ack last
  B->>C: deliver msg
  C->>C: do the work
  C--xC: crash before the ack
  Note over B,C: broker never heard the ack, redelivers -- DUPLICATE
```

Ack first and the window of danger is between the ack and the work: if the consumer dies there, the
broker has already forgotten the message and the work never happened. The message is **lost**. Ack
last and the window moves to between the work and the ack: if the consumer dies there, the broker
never heard the ack, so it hands the message to someone else, and the work runs a **second** time. You
cannot close both windows at once, because they are the same window on opposite sides of the work, and
the work takes non-zero time. That is the entire trade, and the rest of this lesson is watching it
happen.

## A broker you can crash on purpose

A Redis list is a serviceable queue: `RPUSH` to the tail puts a message in, a consumer takes one from
the head. One container is all you need, and the `redis:7-alpine` image carries `redis-cli` so you can
drive it from inside.

```console runnable
$ docker run -d --name broker redis:7-alpine
c7edccf30c3694e4be76f3fa0c0e7184588bf11d98e536620b9a96572b663f95
```

Do not sleep and hope Redis is listening; wait for it to answer `PING` with a bounded poll that gives
up loudly rather than hanging.

```console runnable
$ wait-for --timeout 30 -- docker exec broker redis-cli PING
```

Start every experiment from a clean slate so a count means what you think it means. `jobs` is the
queue, `effects` is the ledger of work actually done -- think of each entry in `effects` as one card
charged -- and `processing` is an in-flight list you will meet in a moment.

```console runnable
$ docker exec broker redis-cli DEL jobs processing effects
0
```

## At-most-once: the message that vanishes

The at-most-once consumer takes the message and acks in the same breath. With a Redis list, `LPOP`
*is* that combined take-and-ack: it removes the head and returns it atomically, so the moment you have
the message in your hand the broker no longer has it. Put one job in and pop it:

```console runnable
$ docker exec broker redis-cli RPUSH jobs "charge:ord-1"
1
$ docker exec broker redis-cli LPOP jobs
charge:ord-1
```

`LPOP` returned `charge:ord-1` and the queue is now empty. The consumer holds the message and has not
done the work yet -- it is about to write to `effects`. Now it crashes. We model the crash by simply
not running the next step; a process that died here left no trace. Look at the state the system is in:

```console runnable
$ docker exec broker redis-cli LLEN jobs
0
$ docker exec broker redis-cli LLEN effects
0
```

Both are zero. The queue is empty because `LPOP` removed the message, and `effects` is empty because
the consumer died before it could record the charge. The message is gone and the work never happened.
Nobody is coming back for it: the broker forgot it the instant `LPOP` returned. This is at-most-once in
its purest form -- the message was delivered zero times in effect, and the system is permanently short
one charge with no error anywhere to tell you so. At-most-once never duplicates, and this is the price.

## At-least-once: the message that runs twice

To never lose a message, the consumer must not let the broker forget it until the work is done. A
plain `LPOP` cannot do that, because it removes and returns in one step with no way to put the message
back if you crash. The fix is the **reliable-queue** pattern: instead of popping, atomically *move* the
message from the queue to a second list of in-flight work, do the work, and only then remove it from
the in-flight list. `LMOVE` does the atomic move.

```console runnable
$ docker exec broker redis-cli RPUSH jobs "charge:ord-2"
1
$ docker exec broker redis-cli LMOVE jobs processing LEFT RIGHT
charge:ord-2
```

The message is off `jobs` and on `processing` now -- claimed, but not yet acknowledged. The consumer
does the work:

```console runnable
$ docker exec broker redis-cli RPUSH effects "charge:ord-2"
1
```

The charge is in the ledger. The very next thing the consumer would do is remove the message from
`processing` -- that removal is the ack. And that is exactly where it crashes, before the `LREM`
runs. So `processing` still holds the message:

```console runnable
$ docker exec broker redis-cli LRANGE processing 0 -1
charge:ord-2
```

Now recovery kicks in. Some supervisor notices the consumer is gone and a fresh consumer takes over.
Its job on startup is to reclaim anything stranded in `processing` -- a message sitting there means
*someone claimed this and never acked, so it might not be done*. The recovery consumer cannot know the
work already happened; all it sees is an un-acked message, so it does the only safe thing and
processes it:

```console runnable
$ docker exec broker redis-cli LRANGE processing 0 -1
charge:ord-2
$ docker exec broker redis-cli RPUSH effects "charge:ord-2"
2
$ docker exec broker redis-cli LREM processing 1 "charge:ord-2"
1
```

This time the ack (`LREM`) ran, so `processing` is empty and the system is consistent again -- except
for one thing. Count the ledger:

```console runnable
$ docker exec broker redis-cli LLEN effects
2
```

Two. The card for `ord-2` was charged twice. Nothing malfunctioned: the broker kept its promise never
to lose the message, the recovery consumer did the only safe thing it could, and the result is a
duplicate. That is at-least-once in its purest form -- the message was delivered at least once, here
twice, and the duplicate is the price of never losing it.

## Why you cannot have both

It is tempting to think the duplicate is an artifact of a crude queue and a cleverer broker would
avoid it. It would not, and the reason is the one from the partial-failure lesson: the consumer dies
holding the message after doing the work, and the broker never hears the ack. From the broker's side,
*did the work happen?* is unanswerable -- a missing ack looks identical whether the consumer crashed
before the work, after the work, or after the ack itself was sent and the ack packet was the thing
that got lost. The broker has only two moves: assume the work happened and forget the message (risk
losing it -- at-most-once) or assume it did not and redeliver (risk a duplicate -- at-least-once).
There is no third move, because there is no signal that distinguishes the cases.

```mermaid
flowchart TB
  A["Consumer went silent<br/>after being given a message"] --> Q{Did the work happen?}
  Q -->|broker cannot tell| D["Only two safe policies"]
  D --> AMO["Forget it -> at-most-once<br/>(may lose)"]
  D --> ALO["Redeliver it -> at-least-once<br/>(may duplicate)"]
```

So the choice is forced and it is binary. A system that must never drop a payment picks at-least-once
and deals with the duplicates. A system where a stale duplicate is worse than a gap -- a metrics
sample, a sensor reading you will get a fresh one of in a second -- can pick at-most-once and keep
things simple. What almost everything real chooses is at-least-once, because losing data silently is
the worse failure, and then it spends real effort making the duplicate harmless. Making the duplicate
harmless is called idempotency, and it is the next lesson.

## Capture the outcome, assert the invariant

Both outcomes above are states you read after the fact, but in a real experiment the lost-or-duplicated
moment is transient and you record it as it happens. The task captures two runs -- an at-most-once run
that loses its message and an at-least-once run that duplicates it -- and then asserts the invariant
that defines each, over the captured evidence rather than by racing the live broker.

```task
id: dsem-two-guarantees
title: "Lose one message, duplicate another"
goal: |
  The setup has started a Redis container `broker` with `redis-cli`, waited for it to answer `PING`,
  and cleared the keys `jobs`, `processing` and `effects`. It has also truncated `/tmp/evidence.jsonl`.

  Reproduce both delivery guarantees and capture what each did to the ledger.

  At-most-once, losing a message:

  1. `RPUSH jobs "charge:ord-1"`, then `LPOP jobs` to take-and-ack in one step.
  2. The consumer crashes before doing the work, so do not write to `effects`.
  3. Capture the event `atmost` with `effect=N`, where N is the current `LLEN effects` (it will be 0).

  At-least-once, duplicating a message:

  4. `RPUSH jobs "charge:ord-2"`, then `LMOVE jobs processing LEFT RIGHT` to claim it.
  5. Do the work: `RPUSH effects "charge:ord-2"`. The consumer crashes before the `LREM`, so the
     message is stranded in `processing`.
  6. A recovery consumer reclaims it: `RPUSH effects "charge:ord-2"` again, then `LREM processing 1
     "charge:ord-2"`.
  7. Capture the event `atleast` with `effect=N`, where N is the current `LLEN effects` (it will be 2).

  The two counts are what you assert on, so read each `LLEN` into a shell variable and pass it to `cap`.
hints:
  - "`LPOP` removes and returns the head atomically -- that is the take-and-ack of at-most-once; there is no way to put it back, which is exactly why a crash before the work loses it."
  - "`n=$(docker exec broker redis-cli LLEN effects); cap atmost effect=$n` records the ledger length as a bare number you can match with --where."
  - "The duplicate comes from doing the work twice around a crash that skipped the ack: write to effects, skip the LREM, then on recovery write to effects again and run the LREM."
  - "`LREM processing 1 \"charge:ord-2\"` removes one copy of that value from the in-flight list -- that removal is the ack."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f broker >/dev/null 2>&1
  docker run -d --name broker redis:7-alpine >/dev/null
  wait-for --timeout 30 -- docker exec broker redis-cli PING
  docker exec broker redis-cli DEL jobs processing effects >/dev/null
checks:
  - name: "at-most-once lost the message: the ledger stayed empty"
    run: assert-evidence atmost --where effect=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "at-least-once duplicated the message: the ledger holds two"
    run: assert-evidence atleast --where effect=2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the queue and in-flight list are both drained at the end"
    run: docker exec broker sh -c '[ "$(redis-cli LLEN jobs)" = 0 ] && [ "$(redis-cli LLEN processing)" = 0 ]' && echo CLEAN
    expect: CLEAN
    within: 15
solution: |
  docker exec broker redis-cli RPUSH jobs "charge:ord-1" >/dev/null
  docker exec broker redis-cli LPOP jobs >/dev/null
  n=$(docker exec broker redis-cli LLEN effects); cap atmost effect=$n
  docker exec broker redis-cli RPUSH jobs "charge:ord-2" >/dev/null
  docker exec broker redis-cli LMOVE jobs processing LEFT RIGHT >/dev/null
  docker exec broker redis-cli RPUSH effects "charge:ord-2" >/dev/null
  docker exec broker redis-cli RPUSH effects "charge:ord-2" >/dev/null
  docker exec broker redis-cli LREM processing 1 "charge:ord-2" >/dev/null
  n=$(docker exec broker redis-cli LLEN effects); cap atleast effect=$n
```

```console runnable
$ docker rm -f broker
broker
```

The guarantee was never a property of the broker alone. It was the consumer's ack timing, and the two
timings fail in opposite directions that cannot both be avoided. At-most-once trades loss for never
duplicating; at-least-once trades duplicates for never losing. Almost everyone picks at-least-once and
then has to make a redelivered message a no-op, which is where we go next.

```quiz
id: dsem-ack-timing
question: "What actually determines whether a consumer gets at-most-once or at-least-once delivery?"
options:
  - text: "When it acknowledges relative to doing the work: ack before the work risks loss (at-most-once); ack after the work risks a duplicate (at-least-once)"
    correct: true
  - text: "A configuration flag on the broker that selects the guarantee independently of the consumer"
    correct: false
  - text: "Whether the network between broker and consumer is reliable; a reliable network gives exactly-once"
    correct: false
  - text: "The broker's storage durability: a broker that fsyncs every message gives at-least-once, one that does not gives at-most-once"
    correct: false
explain: "The guarantee is a consequence of ack timing, which the consumer controls. Acknowledging before the work means a crash in the gap loses the message, because the broker has already forgotten it. Acknowledging after the work means a crash in the gap redelivers it, because the broker never heard the ack. Durability and network quality change how often a crash happens, not which of the two outcomes a crash produces."
```

```quiz
id: dsem-lpop-loses
question: "A consumer does `LPOP jobs` to take a message, then crashes before writing the result. What is the state of the system?"
options:
  - text: "The message is gone and the work never happened; no one will retry it, because LPOP removed it from the queue atomically when it was taken"
    correct: true
  - text: "The message is still on the queue, because the work did not complete, and a new consumer will pick it up"
    correct: false
  - text: "The message is on a dead-letter queue, where failed messages go automatically"
    correct: false
  - text: "Redis rolls back the LPOP when it detects the consumer died, restoring the message"
    correct: false
explain: "LPOP removes and returns the head in one atomic step, so the instant the consumer holds the message the broker no longer has it -- that is the take-and-ack of at-most-once. A crash before the work leaves the queue empty and the work undone, with nothing left to retry from. Redis does not track consumer liveness or roll anything back; the message is simply lost, which is the guarantee's defining cost."
```

```quiz
id: dsem-reliable-queue
question: "In the reliable-queue pattern the consumer moves a message to a `processing` list, does the work, then removes it. Why does a crash between the work and the removal cause a duplicate?"
options:
  - text: "The message is left in `processing`, so a recovery consumer reclaims it and redoes the work, because it cannot tell the work already happened"
    correct: true
  - text: "The LMOVE is not atomic, so the message exists on both lists and is processed from each"
    correct: false
  - text: "Redis duplicates the message internally when it detects the missing removal"
    correct: false
  - text: "The work writes to `effects` twice by itself when interrupted"
    correct: false
explain: "The removal from `processing` is the ack, and it never ran, so the message sits in the in-flight list looking exactly like a message that was claimed but may not be done. A recovery consumer has no way to know the work already completed -- a stranded message carries no record of the effect -- so it safely redoes the work, producing the second effect. The duplicate is the direct price of guaranteeing the message is never lost."
```

```quiz
id: dsem-no-third-option
question: "Why can't a smarter broker give exactly-once delivery on the wire, avoiding both loss and duplication?"
options:
  - text: "When a consumer goes silent after being handed a message, the broker cannot tell whether the work happened, so it must either forget the message (risk loss) or redeliver it (risk a duplicate) -- there is no third signal"
    correct: true
  - text: "It can, by using TCP, which guarantees every packet is delivered exactly once"
    correct: false
  - text: "It can, by having the consumer send the ack before the message is processed, which closes both windows"
    correct: false
  - text: "Exactly-once is possible but too slow, so brokers choose not to offer it for performance"
    correct: false
explain: "A silent consumer is the unanswerable case from partial failure: a missing ack is identical whether the work ran or not, and whether the ack itself was the thing that got lost. With no signal to distinguish the cases, the broker has only two policies -- forget (at-most-once) or redeliver (at-least-once). TCP's per-connection delivery does not survive a crash and reconnect, and acking before processing is just at-most-once. What people call exactly-once is built one layer up, by making the duplicate harmless, not by perfecting delivery."
```
