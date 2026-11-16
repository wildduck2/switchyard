---
id: the-log
title: "The log"
summary: "A log is the opposite bet from a queue. Instead of deleting a message when someone reads it, the log keeps every message, in order, forever (or until a retention policy ages it out), and gives each one a monotonically increasing offset. Reading does not consume. A consumer is just a cursor -- a remembered offset -- so any number of independent consumers can read the same messages at their own pace, and a brand-new consumer can start at offset zero and replay the entire history. This lesson builds an append-only log with Redis streams, reads messages back by offset, runs two consumers at different positions over the same data, and proves the defining invariant: reading leaves the log untouched, so the messages are still all there afterwards."
minutes: 30
objectives:
  - "Describe a log as an append-only, offset-addressed sequence where reading does not delete"
  - "Append messages to a log and read them back by offset, both a single position and a range"
  - "Run two independent consumers over the same log at different offsets, each at its own pace"
  - "Explain how a consumer is a remembered offset, and how a new consumer replays history from offset zero"
  - "Assert the invariant that reading leaves the log intact, so every message survives any number of reads"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (Partitioned logs)"
    url: https://dataintensive.net/
  - title: "The Log: What every software engineer should know about real-time data's unifying abstraction (Jay Kreps)"
    url: https://engineering.linkedin.com/distributed-systems/log-what-every-software-engineer-should-know-about-real-time-datas-unifying
resources:
  - title: "Redis streams"
    url: https://redis.io/docs/latest/develop/data-types/streams/
    kind: docs
    note: "XADD, XRANGE and XREAD -- the append-and-read commands used here, with their id/offset model."
  - title: "Apache Kafka -- Design: the log"
    url: https://kafka.apache.org/documentation/#design
    kind: reference
    note: "How the canonical log broker stores a partition as a sequence of records addressed by offset."
---

The last lesson's queue deleted a message the moment a consumer was done with it. A log does the exact
opposite, and that one inversion changes everything built on top of it. A log is an **append-only
sequence of messages**. New messages are added to the end and are never changed. Each message gets a
number -- an **offset** -- that only ever increases, so the offset both names the message and fixes its
place in the order. And, crucially, **reading a message does not remove it.** A consumer reads the
message at offset 5, does whatever it does, and the message at offset 5 is still sitting there,
unchanged, for the next consumer.

Because reading does not consume, a consumer cannot be the thing that owns the message -- there is
nothing to own, the message belongs to the log. Instead a consumer is just a **cursor**: a remembered
offset that says *I have read everything up to here.* To read more, it reads forward from its offset
and advances it. Two consumers are two cursors over the same unchanging data, and they need not be
anywhere near each other: one can be at offset 1000 while another is still catching up at offset 12,
and the log serves both from the same stored messages without either affecting the other. A consumer
that has never read before starts at offset zero and **replays** the entire history from the
beginning. None of this is possible with a queue, because in a queue the messages the new consumer
wants to replay were deleted the instant the first consumer read them.

```mermaid
flowchart LR
  P[Producer] -->|append| L
  subgraph L[Log: append-only, offset-addressed]
    direction LR
    M1[offset 1] --> M2[offset 2] --> M3[offset 3] --> M4[offset 4]
  end
  L -->|cursor at 4| CA[Consumer A]
  L -->|cursor at 2| CB[Consumer B]
  L -->|cursor at 1| CC[New consumer, replaying]
```

This is the abstraction behind Kafka, behind database write-ahead logs and replication logs, behind
event sourcing, and behind most stream-processing systems. We will build it with Redis streams, which
are a log in miniature: `XADD` appends and assigns an offset, `XRANGE` and `XREAD` read by offset, and
nothing a reader does ever shortens the stream.

## Append, and get an offset

Start a broker and two consumer containers, all on `redis:7-alpine` for `redis-cli`.

```console runnable
$ docker network create lognet
71cfe75f3decd35ff1fdbe061d5ff3d18d6a025667f72b13e3baba26019a1cfe
$ docker run -d --name logbroker --network lognet redis:7-alpine
a23a260e65c7babe156234ba1690a71759818a81dd7aee631a0b5ab978629623
$ docker run -d --name ca --network lognet redis:7-alpine tail -f /dev/null
c12171d7a6e6ba36ccf41512e217a0b8f443a8c624285f494286831e09e18909
$ docker run -d --name cb --network lognet redis:7-alpine tail -f /dev/null
2ee019f54d6fc5df09695673b8e01faba7c04b700ee592e6e1c60bdd1fbdf241
```

Wait for readiness rather than sleeping:

```console runnable
$ wait-for "docker exec ca redis-cli -h logbroker PING" --timeout 30
```

Append three events to a stream called `events`. `XADD` takes the stream name, an offset, and then
field-value pairs for the message body. Redis normally assigns the offset for you when you pass `*`
(it uses a millisecond timestamp plus a sequence number); here we pass explicit offsets `1-1`, `2-1`,
`3-1` so the examples are stable and you can see the ordering plainly. Each message carries one field,
`data`, with a distinct value:

```console runnable
$ docker exec ca redis-cli -h logbroker XADD events 1-1 data e1
1-1
$ docker exec ca redis-cli -h logbroker XADD events 2-1 data e2
2-1
$ docker exec ca redis-cli -h logbroker XADD events 3-1 data e3
3-1
```

The log now holds three messages, and `XLEN` counts them:

```console runnable
$ docker exec ca redis-cli -h logbroker XLEN events
3
```

The offset is not decoration. It is the address of the message, permanent and ordered. Read the whole
log front to back with `XRANGE events - +` (the `-` and `+` mean *from the smallest offset to the
largest*):

```console runnable
$ docker exec ca redis-cli -h logbroker XRANGE events - +
1-1
data
e1
2-1
data
e2
3-1
data
e3
```

Every message comes back with its offset, in order. And you can address any single message by its
offset, the way a Kafka consumer seeks to a position -- read exactly the message at offset `2-1`:

```console runnable
$ docker exec ca redis-cli -h logbroker XRANGE events 2-1 2-1
2-1
data
e2
```

## Two consumers, two speeds, one log

Here is the property the queue could not give you. Two consumers read the same log independently, each
tracking its own offset, and neither disturbs the other or the data.

Consumer A reads everything from the beginning. `XREAD COUNT 100 STREAMS events 0` reads up to 100
messages with offset greater than `0`, which is all three:

```console runnable
$ docker exec ca redis-cli -h logbroker XREAD COUNT 100 STREAMS events 0
events
1-1
data
e1
2-1
data
e2
3-1
data
e3
```

Consumer A has now seen all three and would remember that its cursor is at `3-1`. Consumer B is
slower -- it reads only the first message this time. `XREAD COUNT 1 STREAMS events 0` returns just the
message at offset `1-1`:

```console runnable
$ docker exec cb redis-cli -h logbroker XREAD COUNT 1 STREAMS events 0
events
1-1
data
e1
```

Consumer B's cursor is now at `1-1`. Later, at its own pace, it resumes from exactly where it stopped
by reading messages with offset greater than `1-1`, and picks up the two it has not seen:

```console runnable
$ docker exec cb redis-cli -h logbroker XREAD COUNT 100 STREAMS events 1-1
events
2-1
data
e2
3-1
data
e3
```

Consumer A read the log in one gulp; consumer B read it in two sips, hours apart if it liked. They saw
exactly the same three messages in exactly the same order, because the messages never moved and never
disappeared. The only state that differs between the two consumers is the offset each remembers, and
that state lives with the consumer, not with the log. In Kafka this is literally how it works: the
broker stores the records, and each consumer group stores its own committed offset, which the next
module takes apart.

## Reading never shortens the log

Everything A and B did above was a read, and a read in a log is non-destructive. Count the log again
after all that reading:

```console runnable
$ docker exec ca redis-cli -h logbroker XLEN events
3
```

Still three. This is the invariant that defines a log and separates it from a queue: **no number of
reads, by any number of consumers, removes a message.** The only things that ever shorten a log are an
explicit trim (`XTRIM`, or Kafka's log compaction and retention) and the passage of time against a
retention policy -- never a read. That is precisely why a new consumer can show up long after the fact
and replay the whole history: the history is still there because reading it is not what deletes it.

A brand-new consumer, one that has never touched this log, starts its cursor at `0` and sees
everything from the first message onward, as if it had been there all along:

```console runnable
$ docker run --rm --network lognet redis:7-alpine redis-cli -h logbroker XRANGE events - + COUNT 1
1-1
data
e1
```

The message at offset `1-1` is still the first thing it reads. In a queue, offset `1-1` would have been
deleted the instant consumer A acked it, and this late consumer would get nothing.

## The invariant: reading leaves the log intact

The practice task proves the log's defining property directly, and because reading is deterministic
and never races anything, you can assert on the live state rather than on a captured snapshot: produce
a fixed set of messages, read them back from several consumers, and show the log is exactly as long
afterward as it was before, with the first message still replayable by someone who just arrived.

```task
id: log-read-is-nondestructive
title: "Prove reading does not consume"
goal: |
  The setup has built a log broker `logbroker` holding a stream `events` with three messages at
  offsets `1-1`, `2-1`, `3-1` (values `e1`, `e2`, `e3`), and two consumer containers `ca` and `cb` on
  a network `lognet`. Read the log from several consumers and prove reading removed nothing.

  1. From `ca`, read the whole log from the start: `XREAD COUNT 100 STREAMS events 0`.
  2. From `cb`, read only the first message: `XREAD COUNT 1 STREAMS events 0`, then resume from offset
     `1-1` with `XREAD COUNT 100 STREAMS events 1-1`.
  3. Read the log once more from `ca` from the start, to hammer the point that re-reading is allowed.

  When you are done, `events` still holds all three messages and a fresh consumer starting at offset
  zero can still read the first one.
folder: /home/learner/lab/brokers/log
setup: |
  mkdir -p /home/learner/lab/brokers/log
  docker rm -f logbroker ca cb >/dev/null 2>&1 || true
  docker network rm lognet >/dev/null 2>&1 || true
  docker network create lognet >/dev/null
  docker run -d --name logbroker --network lognet redis:7-alpine >/dev/null
  docker run -d --name ca --network lognet redis:7-alpine tail -f /dev/null >/dev/null
  docker run -d --name cb --network lognet redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec ca redis-cli -h logbroker PING" --timeout 30
  docker exec logbroker redis-cli DEL events >/dev/null
  docker exec logbroker redis-cli XADD events 1-1 data e1 >/dev/null
  docker exec logbroker redis-cli XADD events 2-1 data e2 >/dev/null
  docker exec logbroker redis-cli XADD events 3-1 data e3 >/dev/null
hints:
  - "`XREAD COUNT n STREAMS events <offset>` returns messages with offset strictly greater than the one you pass, so `0` means from the very start."
  - "A consumer's position is just the offset it last saw; `cb` resumes by passing `1-1` instead of `0`."
  - "`XLEN events` counts the messages; it is the same before and after any amount of reading."
checks:
  - name: "the log still holds all three messages after all the reading"
    run: docker exec logbroker redis-cli XLEN events
    expect: "3"
    within: 15
  - name: "a fresh consumer starting at the beginning still reads the first message"
    run: docker run --rm --network lognet redis:7-alpine redis-cli -h logbroker EVAL "return redis.call('XRANGE', KEYS[1], '-', '+', 'COUNT', 1)[1][2][2]" 1 events
    expect: "e1"
    within: 20
  - name: "reading from yet another consumer still removes nothing"
    run: docker run --rm --network lognet redis:7-alpine sh -c 'redis-cli -h logbroker XREAD COUNT 100 STREAMS events 0 >/dev/null; redis-cli -h logbroker XLEN events'
    expect: "3"
    within: 20
solution: |
  cd /home/learner/lab/brokers/log
  docker exec ca redis-cli -h logbroker XREAD COUNT 100 STREAMS events 0
  docker exec cb redis-cli -h logbroker XREAD COUNT 1 STREAMS events 0
  docker exec cb redis-cli -h logbroker XREAD COUNT 100 STREAMS events 1-1
  docker exec ca redis-cli -h logbroker XREAD COUNT 100 STREAMS events 0
```

Clean up:

```console runnable
$ docker rm -f logbroker ca cb
logbroker
ca
cb
$ docker network rm lognet
lognet
```

A log keeps what a queue throws away. Messages are appended, addressed by an ever-increasing offset,
and never removed by a read; a consumer is nothing but a remembered offset, so many consumers read the
same messages at their own pace and a new one can replay the whole history from the start. That
retention is the log's superpower and also its bill: the messages pile up and must be stored, aged out
by a retention policy rather than by being consumed, and every consumer has to track its own offset
because the log will not track it for them. You now have both shapes in hand -- the queue that deletes
on read and the log that keeps on read -- and the next lesson is the engineering judgment of choosing
between them for a real workload.

```quiz
id: log-read-nondestructive
question: "In a log, what happens to a message when a consumer reads it?"
options:
  - text: "Nothing -- the message stays at its offset, unchanged, available to any other consumer or to the same consumer again"
    correct: true
  - text: "It is deleted, the same as in a queue, once the consumer acknowledges it"
    correct: false
  - text: "It is moved to the end of the log so it can be reprocessed"
    correct: false
  - text: "It is hidden from that one consumer but still visible to others"
    correct: false
explain: "Reading a log is non-destructive. The message belongs to the log, not to any consumer, and a read is just a copy out at a given offset -- it leaves the stored message exactly where it was. This is the single inversion that separates a log from a queue, and everything else follows from it: because reading does not consume, many independent consumers can read the same data, and a new consumer can replay the entire history from offset zero. Only an explicit trim or a retention policy ever removes a message from a log."
```

```quiz
id: log-consumer-is-an-offset
question: "Two consumers read the same log, one currently at offset 1000 and one at offset 12. Where does the 'I have read up to here' position live, and what does it mean for the two consumers?"
options:
  - text: "It lives with each consumer as a remembered offset, so the two read the same stored messages entirely independently and at their own pace"
    correct: true
  - text: "It lives in the log, which hands each message to whichever consumer asks first"
    correct: false
  - text: "It lives in the log, which deletes a message once both consumers have passed its offset"
    correct: false
  - text: "The two consumers must stay within a few offsets of each other or the log blocks the faster one"
    correct: false
explain: "A consumer in a log is just a cursor -- an offset it remembers -- and that state belongs to the consumer, not to the log. The log stores the messages once and serves them to anyone reading at any offset, so a consumer far ahead and a consumer far behind draw from the same unchanging data without affecting each other. This is why a slow consumer in a log does not block a fast one and does not cause messages to be lost: nothing is consumed, and each consumer's progress is its own private bookmark. In Kafka the committed offset is stored per consumer group for exactly this reason."
```

```quiz
id: log-replay
question: "A new consumer that has never read a particular log starts up. What can it see, and why?"
options:
  - text: "The entire history from offset zero, because reads never deleted the earlier messages, so they are still stored"
    correct: true
  - text: "Only messages produced after it connected, because earlier messages were consumed by other consumers"
    correct: false
  - text: "Nothing, until a producer sends a new message addressed to it"
    correct: false
  - text: "Only the most recent message, because the log keeps just the tail"
    correct: false
explain: "Because reading is non-destructive, the messages other consumers already read are still in the log, so a brand-new consumer can start its cursor at zero and replay everything from the beginning. This is impossible with a queue, where those messages were deleted the instant the first consumer acked them. Replay is the log's defining capability: it is what lets you add a new downstream service and backfill it from history, reprocess a stream after fixing a bug, or rebuild a derived store from the events that produced it -- bounded only by the retention policy, not by what has already been consumed."
```

```mistakes
- mistake: "Expecting a log to delete a message once it has been read, the way a queue does"
  fix: "A read never removes anything from a log. Messages are removed only by an explicit trim or by a retention policy that ages them out by time or size. If you want work to disappear once it is done, you want a queue; a log deliberately keeps everything so that other consumers and future consumers can still read it."
- mistake: "Assuming the log tracks each consumer's position for you"
  fix: "The log stores messages; it does not store where each consumer is. The offset is the consumer's own state -- in Kafka the consumer group commits it, in a hand-built log you store it yourself. If a consumer forgets its offset and restarts at zero it will replay the whole log, and if it restarts past where it really got to it will skip messages. Owning the offset is part of being a log consumer."
- mistake: "Treating a log as unbounded free storage because reads do not consume"
  fix: "Nothing shrinks a log except trimming and retention, so a log grows without limit unless you set a policy to bound it by age or size. That retention is a real cost and a real decision: too short and you lose the replay you built the log for, too long and you pay to store events no one will ever read again. Choose it from how far back any consumer might legitimately need to replay."
- mistake: "Using a single shared cursor for several consumers to 'save bookkeeping'"
  fix: "If two consumers share one offset, you have rebuilt a queue badly: advancing the shared cursor for one consumer makes the other skip messages it never read. The whole point of a log is that each consumer has its own independent offset over the same data. Give every independent consumer its own cursor, or use consumer groups when you want a pool to share the work within one logical consumer."
```
