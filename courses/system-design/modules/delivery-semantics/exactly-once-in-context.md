---
id: exactly-once-in-context
title: "Exactly-once in context"
summary: "Exactly-once is the most oversold phrase in messaging. On the wire it is impossible, for the reason the whole module has been circling: a lost ack is indistinguishable from lost work, so a broker must either risk loss or risk a duplicate, and no cleverness removes that choice. What is achievable, and what every honest system means by the phrase, is exactly-once effect: at-least-once delivery plus an idempotent effect plus an atomic commit that ties the effect and the acknowledgement together so a crash leaves both or neither. You build that atomic commit with a Redis script, see it survive a redelivery, and place Kafka's transactions and the outbox pattern as instances of the same recipe."
minutes: 32
objectives:
  - "State precisely why exactly-once delivery is impossible on an unreliable network"
  - "Define exactly-once effect as at-least-once delivery plus an idempotent effect plus an atomic effect-and-ack commit"
  - "Build an atomic commit that applies the effect and the acknowledgement in one step that cannot half-happen"
  - "Show a redelivery after a crash leaves the effect at exactly one, and name the component that makes it so"
  - "Place Kafka's idempotent producer and transactions, and the transactional outbox, as realisations of the same recipe"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing"
    url: https://dataintensive.net/
  - title: "Kafka: The Definitive Guide, 2nd ed -- Exactly-Once Semantics"
    url: https://www.oreilly.com/library/view/kafka-the-definitive/9781492043080/
resources:
  - title: "Designing Event-Driven Systems (Stopford, free ebook)"
    url: https://www.confluent.io/designing-event-driven-systems/
    kind: book
    note: "The chapter on exactly-once and why it is an effect property built from at-least-once plus idempotence plus atomicity."
  - title: "Redis EVAL and server-side scripts"
    url: https://redis.io/docs/latest/commands/eval/
    kind: reference
    note: "A Lua script runs atomically on the server, which is how the effect and the ack commit as one unit here."
---

"Exactly-once" is printed on a lot of marketing and it is, read literally, a lie. The previous two
lessons have been assembling the reason, and here it is in one sentence: because a lost acknowledgement
is indistinguishable from lost work, a broker handing out a message can only choose between risking
that the message is never processed and risking that it is processed twice -- and no amount of
engineering collapses that into a guarantee that it is processed exactly once *on the wire*. So when a
system claims exactly-once, one of two things is true. Either it is wrong, or -- far more often -- it
means something precise and achievable that is not about delivery at all. This lesson is about naming
that precise thing, building the piece that was still missing, and recognising the famous versions of
it in the wild.

## What is impossible, stated carefully

Exactly-once *delivery* would mean the broker guarantees your consumer's processing runs for each
message once and only once, across any pattern of crashes. It cannot, and the argument is short.
Suppose the consumer processes a message and the broker is waiting for the ack. The ack can be lost in
the network. Now the broker is in a state it cannot escape by observation: it has sent a message and
heard nothing, and *heard nothing* is produced equally by "processed, ack lost", "crashed after
processing", and "crashed before processing". It must act on one assumption. Assume done and you have
at-most-once in the bad case. Assume not-done and redeliver, and you have at-least-once in the bad
case. There is no assumption that is right in all three realities, because the realities are
indistinguishable from where the broker stands. This is the Two Generals result wearing work clothes,
and no faster network or better broker changes it, because the ambiguity is in the information, not the
implementation.

## What is possible: exactly-once effect

Drop the demand that *delivery* happen once and ask instead that the *effect* happen once. That you
can have, and it is what every credible exactly-once system delivers. The recipe has three parts, and
you have already built two of them.

```mermaid
flowchart LR
  A["at-least-once delivery<br/>(never lose the message)"] --> E["exactly-once EFFECT"]
  B["idempotent effect<br/>(a repeat is a no-op)"] --> E
  C["atomic commit<br/>(effect and ack together)"] --> E
```

At-least-once delivery, from the first lesson, guarantees the message is never lost -- the broker
keeps redelivering until it hears an ack. An idempotent effect, from the second, guarantees a
redelivery changes nothing beyond the first application. The third part is the one the dedup trap in
the last lesson pointed at: the effect and the acknowledgement must commit **atomically**, as one unit
that a crash leaves either wholly done or wholly undone, so there is never a state where the effect
happened but the ack did not, nor one where the ack happened but the effect did not. Miss this third
part and the first two are not enough, because the gap between "did the work" and "recorded the ack" is
exactly where loss and duplication leak back in.

## Building the atomic commit

The dedup store in the last lesson failed because marking the id and doing the work were two steps. The
cure is to perform them in one operation the datastore runs atomically. Redis runs a server-side Lua
script as a single atomic unit -- no other command interleaves, and the script either completes or (on
a crash) is not applied at all -- so we put the effect and the ack in one script.

Start the broker, as before, and set up a message that is claimed into the in-flight list, the way an
at-least-once consumer claims work before processing it.

```console runnable
$ docker run -d --name broker redis:7-alpine
09a2b9e731e4972daaf86baeb7d080113b701bfba51bfa3184e1fd0dd939bdc6
$ wait-for --timeout 30 -- docker exec broker redis-cli PING
$ docker exec broker redis-cli DEL jobs processing balances
0
$ docker exec broker redis-cli RPUSH jobs "charge:ord-3"
1
$ docker exec broker redis-cli LMOVE jobs processing LEFT RIGHT
charge:ord-3
```

The message is in `processing`, claimed but not committed. Now the consumer commits it with one
script that does both halves: `HSET` the keyed, idempotent effect, and `LREM` the message off the
in-flight list as the ack. The script returns the ledger size so you can see it.

```console runnable
$ docker exec broker redis-cli EVAL "redis.call('HSET', KEYS[1], ARGV[1], 'charged'); redis.call('LREM', KEYS[2], 1, ARGV[2]); return redis.call('HLEN', KEYS[1])" 2 balances processing ord-3 "charge:ord-3"
1
```

It returned 1 and `processing` is now empty. Here is the part that matters: there is no instant at
which the `HSET` has run and the `LREM` has not. A crash either happens before the script, in which
case neither ran and the message is still in `processing` to be redelivered, or after the script, in
which case both ran and the message is acked. The dangerous middle state the dedup store had is gone,
because the script is the unit of atomicity.

## Surviving the redelivery

Now prove the whole thing holds under the failure it is meant to survive. Imagine the consumer claimed
the message, and then -- before it could even run the script -- it crashed. The message is stranded in
`processing`, so a recovery consumer reclaims and commits it. Because the effect is keyed and the
commit is atomic, running the commit again is safe. Put the message back in flight to model the
stranded state, then commit it a second time:

```console runnable
$ docker exec broker redis-cli RPUSH processing "charge:ord-3"
1
$ docker exec broker redis-cli EVAL "redis.call('HSET', KEYS[1], ARGV[1], 'charged'); redis.call('LREM', KEYS[2], 1, ARGV[2]); return redis.call('HLEN', KEYS[1])" 2 balances processing ord-3 "charge:ord-3"
1
```

The script ran a second time -- a genuine redelivery -- and the ledger is still 1:

```console runnable
$ docker exec broker redis-cli HLEN balances
1
$ docker exec broker redis-cli LLEN processing
0
```

One charge, in-flight list empty. The message was delivered twice and the effect happened once. That
is exactly-once effect, and notice what produced it: not a magic broker setting, but three ordinary
components stacked -- at-least-once redelivery kept the message alive, the keyed `HSET` made the repeat
a no-op, and the atomic script meant the ack and the effect could never disagree. Pull any one out and
it breaks. Drop at-least-once and a lost message is never retried. Drop the keyed effect and the second
commit double-charges. Drop atomicity and you are back to the two-step dedup gap.

```mermaid
stateDiagram-v2
  [*] --> Queued
  Queued --> InFlight: claim (LMOVE)
  InFlight --> InFlight: crash before commit, redelivered
  InFlight --> Committed: atomic script (HSET + LREM)
  Committed --> [*]
  note right of Committed
    keyed effect makes the
    repeated commit a no-op
  end note
```

## The famous versions are the same recipe

Once you see the three parts, the big-name exactly-once features stop being mysterious; they are this
recipe built into a product.

Kafka's **exactly-once semantics** is two mechanisms. The **idempotent producer** gives every producer
a producer id and every message a sequence number, so when a producer retries a send after a lost ack,
the broker recognises the duplicate sequence number and drops it -- that is a keyed, idempotent effect
on the write path. **Transactions** then let a consume-process-produce application write its output
messages *and* commit its input offsets atomically, in one transaction, so a crash leaves both or
neither -- that is the atomic commit, with the offset playing the role our `LREM` played. Underneath,
the wire is still at-least-once; Kafka retries and deduplicates. The guarantee is on the effect, built
from the same three parts, which is why it only holds inside Kafka's own read-process-write loop and
not for arbitrary side effects.

The **transactional outbox** solves the cross-system case: you need to update a database row *and*
publish a message, and there is no transaction that spans both systems. So you write the message into
an `outbox` table in the *same* database transaction as the row change -- one atomic commit -- and a
separate relay reads the outbox and publishes to the broker at-least-once, with the message carrying an
id the consumer dedups on. Again: at-least-once relay, idempotent consumer, atomic commit of effect and
record. The outbox is its own module later in this part; for now, recognise it as the same three parts
arranged for two datastores that cannot share a transaction.

## The task

The task builds the atomic commit and then hits it with a redelivery, asserting the invariant that
defines exactly-once effect: processed more than once, effect exactly once.

```task
id: dsem-exactly-once-effect
title: "Exactly-once effect under a redelivery"
goal: |
  The setup has started a Redis container `broker`, waited for `PING`, cleared the keys, pushed
  `charge:ord-3` onto `jobs`, and truncated `/tmp/evidence.jsonl`.

  Commit the message with an atomic script, then survive a redelivery of it.

  1. Claim the message into the in-flight list with `LMOVE jobs processing LEFT RIGHT`.
  2. Commit it atomically: one `EVAL` that runs `HSET balances ord-3 charged` (the keyed effect) and
     `LREM processing 1 "charge:ord-3"` (the ack) in a single script. Capture the event `commit` with
     `n=1`.
  3. Model a redelivery: `RPUSH processing "charge:ord-3"` to strand it again, then run the *same*
     `EVAL` a second time. Capture the event `commit` with `n=2`.
  4. Read `HLEN balances` into a variable and capture the event `effect` with `count=N`.

  You should capture two `commit` events but an `effect` count of 1: committed twice, charged once.
hints:
  - "The script is one argument: `EVAL \"redis.call('HSET', KEYS[1], ARGV[1], 'charged'); redis.call('LREM', KEYS[2], 1, ARGV[2]); return redis.call('HLEN', KEYS[1])\" 2 balances processing ord-3 \"charge:ord-3\"`."
  - "A Lua script runs atomically, so the HSET and the LREM cannot be interrupted between -- that is the atomic commit the two-step dedup store lacked."
  - "The keyed HSET is what makes the second commit a no-op; without it the redelivery would double the ledger."
  - "`c=$(docker exec broker redis-cli HLEN balances); cap effect count=$c` records the effect count as a bare number to assert on."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f broker >/dev/null 2>&1
  docker run -d --name broker redis:7-alpine >/dev/null
  wait-for --timeout 30 -- docker exec broker redis-cli PING
  docker exec broker redis-cli DEL jobs processing balances >/dev/null
  docker exec broker redis-cli RPUSH jobs "charge:ord-3" >/dev/null
checks:
  - name: "the message was committed twice -- a real redelivery happened"
    run: assert-evidence commit --count 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the effect happened exactly once despite the redelivery"
    run: assert-evidence effect --where count=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the ledger holds one charge and the in-flight list is drained"
    run: docker exec broker sh -c '[ "$(redis-cli HLEN balances)" = 1 ] && [ "$(redis-cli LLEN processing)" = 0 ]' && echo ONCE
    expect: ONCE
    within: 15
solution: |
  docker exec broker redis-cli LMOVE jobs processing LEFT RIGHT >/dev/null
  docker exec broker redis-cli EVAL "redis.call('HSET', KEYS[1], ARGV[1], 'charged'); redis.call('LREM', KEYS[2], 1, ARGV[2]); return redis.call('HLEN', KEYS[1])" 2 balances processing ord-3 "charge:ord-3" >/dev/null
  cap commit n=1
  docker exec broker redis-cli RPUSH processing "charge:ord-3" >/dev/null
  docker exec broker redis-cli EVAL "redis.call('HSET', KEYS[1], ARGV[1], 'charged'); redis.call('LREM', KEYS[2], 1, ARGV[2]); return redis.call('HLEN', KEYS[1])" 2 balances processing ord-3 "charge:ord-3" >/dev/null
  cap commit n=2
  c=$(docker exec broker redis-cli HLEN balances); cap effect count=$c
```

```console runnable
$ docker rm -f broker
broker
```

Exactly-once is not a delivery guarantee you switch on; it is an effect guarantee you assemble. Keep
the message alive with at-least-once, make the effect a no-op on repeat with a key, and commit the
effect and the acknowledgement as one atomic unit. Every real system that earns the phrase -- Kafka's
transactions, the transactional outbox -- is those three parts, and every system that claims it without
all three is quietly shipping at-least-once with a nicer label. The rest of this part is about living
well with messages at scale: keeping them in order, spreading them across partitions, and handling the
consumer that cannot keep up.

```quiz
id: dsem-eo-impossible
question: "Why is exactly-once *delivery* impossible on an unreliable network?"
options:
  - text: "A lost acknowledgement is indistinguishable from lost work, so after sending a message and hearing nothing the broker must assume either done (risking loss) or not-done (risking a duplicate) -- no assumption is right in all cases"
    correct: true
  - text: "Networks are too slow to deliver an ack within the timeout, so delivery can never be confirmed in time"
    correct: false
  - text: "Brokers lack the storage to remember which messages were delivered, so they cannot avoid redelivering"
    correct: false
  - text: "It is possible, but only with a synchronous two-phase commit between broker and consumer on every message"
    correct: false
explain: "The impossibility is informational, not a matter of speed or storage. Silence after sending a message is produced equally by processed-but-ack-lost, crashed-after-processing, and crashed-before-processing, and the broker cannot tell them apart. So it must pick an assumption, and each assumption is wrong in at least one of the three realities -- yielding at-most-once or at-least-once, never a clean exactly-once on the wire. This is the Two Generals result applied to message delivery."
```

```quiz
id: dsem-eo-recipe
question: "What three ingredients combine to give exactly-once *effect*?"
options:
  - text: "At-least-once delivery, an idempotent effect, and an atomic commit that ties the effect and the acknowledgement together"
    correct: true
  - text: "A reliable network, a fast broker, and a consumer that never crashes"
    correct: false
  - text: "At-most-once delivery, a dedup store, and a two-phase commit across the broker and the consumer"
    correct: false
  - text: "Exactly-once delivery plus a retry policy plus a dead-letter queue"
    correct: false
explain: "At-least-once keeps the message alive so nothing is lost; an idempotent effect makes a redelivery a no-op; and the atomic commit removes the gap between doing the work and acknowledging it, so a crash leaves both or neither. All three are required -- drop at-least-once and a lost message is never retried, drop idempotence and the retry double-applies, drop atomicity and you are back to the two-step dedup gap. Exactly-once effect is assembled from these, not switched on."
```

```quiz
id: dsem-eo-atomic
question: "The atomic commit in the lab runs the effect (`HSET`) and the ack (`LREM`) inside one Redis script. What does the atomicity buy that two separate commands would not?"
options:
  - text: "There is no instant where the effect ran but the ack did not, or the reverse, so a crash leaves the message either fully committed or still in flight to be safely redelivered"
    correct: true
  - text: "It runs faster, so the window for a crash is too small to matter in practice"
    correct: false
  - text: "It prevents the message from ever being redelivered, which is what makes the effect happen once"
    correct: false
  - text: "It locks the broker so no other consumer can claim the message during processing"
    correct: false
explain: "The dedup store in the previous lesson broke because marking the id and doing the work were two steps with a crash-sized gap between them. Running both in one atomic script closes the gap: the script completes or it does not, so the effect and the ack are always in agreement. A crash before the script leaves the message in flight for a safe, idempotent redelivery; a crash after leaves it fully committed. Speed only shrinks the window; atomicity removes it."
```

```quiz
id: dsem-eo-kafka
question: "Kafka advertises exactly-once semantics. In terms of the three-part recipe, what is it actually providing?"
options:
  - text: "The idempotent producer is a keyed, deduplicated effect on the write path, and transactions give an atomic commit of output messages with input offsets -- over a wire that is still at-least-once"
    correct: true
  - text: "Kafka genuinely delivers each message to the network exactly once, making the recipe unnecessary"
    correct: false
  - text: "Kafka uses a reliable network layer that eliminates lost acks, so duplicates cannot occur"
    correct: false
  - text: "Kafka's exactly-once works for any external side effect, such as sending an email or charging a card"
    correct: false
explain: "Kafka's producer id and per-message sequence numbers let the broker drop a retried duplicate -- an idempotent effect keyed by sequence number. Transactions let a consume-process-produce loop commit its produced messages and its consumed offsets atomically, so a crash leaves both or neither -- the atomic commit, with the offset as the ack. The wire is still at-least-once underneath; Kafka retries and deduplicates. That is why the guarantee holds inside Kafka's own read-process-write loop but not for arbitrary side effects, which have no sequence number Kafka can dedup on."
```
