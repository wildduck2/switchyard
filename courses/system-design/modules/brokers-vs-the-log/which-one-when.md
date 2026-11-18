---
id: which-one-when
title: "Which one, when"
summary: "You now have both shapes: the queue that deletes a message when it is consumed, and the log that keeps it so anyone can read it again. This lesson is the engineering judgment of choosing between them. The deciding question is almost always the same one: does more than one independent consumer need to see each message, now or later? If the answer is no -- a unit of work done once by one of a pool of workers -- a queue is simpler and gives you per-message retry, redelivery and dead-lettering for free. If the answer is yes -- several services reacting to the same event, or a future need to replay history -- you need a log, and you pay for its retention and its do-it-yourself offsets. The lesson runs the two side by side on the same three messages so you can watch a late consumer get everything from the log and nothing from the queue, then has you defend a choice for a concrete workload."
minutes: 26
objectives:
  - "State the deciding question -- does each message need more than one independent consumer, now or later -- and use it to pick a queue or a log"
  - "List what a queue gives you cheaply (competing-consumer load balancing, per-message ack, retry and dead-lettering) and what it cannot do (replay, multiple independent subscribers)"
  - "List what a log gives you (retention, replay, many independent consumers, ordering by offset) and what it costs (storage, consumer-owned offsets, no per-message delete)"
  - "Run a queue and a log on the same messages and show a late consumer replaying from the log while getting nothing from the queue"
  - "Choose a queue or a log for a described workload and defend the choice against the alternative"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (Message brokers vs partitioned logs)"
    url: https://dataintensive.net/
  - title: "Designing Event-Driven Systems (Ben Stopford, O'Reilly)"
    url: https://www.confluent.io/designing-event-driven-systems/
resources:
  - title: "Kafka vs traditional message brokers"
    url: https://kafka.apache.org/documentation/#intro_nutshell
    kind: reference
    note: "Where the log model fits against the enterprise-broker model, in the words of the canonical log."
---

Both a queue and a log move messages from a producer to a consumer through a broker, so from a
distance they look interchangeable, and plenty of systems pick one by habit or by whatever was already
installed. They are not interchangeable, and choosing wrong is expensive in a particular way: you tend
not to find out until months later, when someone asks for the one thing your choice cannot do -- *can
we add a second service that also reacts to orders?* on a queue, or *why are we paying to store three
weeks of events nobody replays?* on a log. The choice is worth making deliberately, and it almost
always comes down to a single question.

> **Does each message need to be seen by more than one independent consumer -- either right now, or by
> some future consumer that will want to replay it?**

If no, a queue is the better tool. The message is a unit of work that one worker will do once and then
it is finished; deleting it on acknowledgement is exactly what you want, and the queue throws in
competing-consumer load balancing, per-message redelivery and dead-lettering for nothing. If yes, you
need a log. Several consumers must each see every message, or a consumer that does not exist yet must
be able to start at offset zero and replay history, and only a store that keeps messages instead of
deleting them can do that.

```mermaid
flowchart TB
  Q{"Does each message need more than<br/>one independent consumer, now or later?"}
  Q -->|No: one worker does it once| QUEUE["Queue<br/>deletes on ack, load-balances a pool,<br/>per-message retry and dead-letter"]
  Q -->|Yes: fan-out or replay| LOG["Log<br/>keeps on read, many cursors,<br/>replay from any offset"]
```

## What each one is actually good at

A **queue** is a work distributor, and its strengths all come from the fact that a message is owned by
one consumer until it is done:

- **Competing consumers for free.** Point a pool of workers at one queue and the broker spreads the
  work across them, one message to one worker, no coordination. Scaling is just adding workers.
- **Per-message lifecycle.** Because the broker tracks each in-flight message individually, it can
  redeliver that one message if its worker crashes, retry it a bounded number of times, route it to a
  **dead-letter queue** when it keeps failing, and in many brokers give it a priority. The log has no
  natural equivalent -- it advances a single offset over a sequence, so it cannot single out one
  message to retry while letting the rest proceed.
- **Natural backpressure and a bounded footprint.** Work that is done is gone, so a queue that is
  keeping up stays small. Its depth is a direct, honest measure of how far behind the workers are.

A **log** is a shared source of truth, and its strengths all come from the fact that nothing is
deleted on read:

- **Many independent consumers.** The same stream of events feeds a search indexer, a billing service
  and an analytics pipeline at once, each with its own offset, none affecting the others. One producer,
  many unrelated readers.
- **Replay and reprocessing.** A new consumer backfills from history; a consumer with a fixed bug
  reprocesses from an old offset; a derived store is rebuilt from the events that produced it. This is
  the capability that event sourcing, change-data-capture and stream processing are all built on.
- **Ordering by offset.** Within a partition the offset is a total order, so consumers see events in
  the sequence they were written, which matters when the events are changes to the same entity.

## What each one costs

Neither is free, and the costs are the mirror image of the strengths.

A **queue** cannot replay and cannot fan out. Once a message is acked it is gone, so you cannot add a
second independent consumer that sees messages the first already took, and you cannot reprocess
yesterday. If you find yourself wanting either, you chose wrong, and retrofitting a queue into a log is
a migration, not a config change.

A **log** makes you pay for what it keeps. Messages accumulate and must be stored, bounded by a
retention policy rather than by being consumed -- too short and you lose the replay you built it for,
too long and you store events no one will read. Every consumer must track its own offset, which is
real bookkeeping and a real source of bugs (replay too much, or skip, if the offset is wrong). And a
log does not load-balance a pool as naturally as a queue: to get competing consumers over a log you
need partitions and consumer groups, where each partition goes to one member of the group -- the
subject of a later module -- and your parallelism is then capped by your partition count.

## See the difference on the same messages

Abstractions argue; a demonstration decides. Put the same three messages into a queue and into a log,
let one consumer process both, then bring a second consumer in late and watch the two brokers answer
it completely differently. Start a broker and two consumers.

```console runnable
$ docker network create cmp
657add4f1d34ed25754d9a485aad3df8eced8af2144f5ddc81946aedd31dcb2c
$ docker run -d --name broker --network cmp redis:7-alpine
8c2416d6eec1c8587b45dde96dfda4d403d1dcd9f3055ee560399931544d3a26
$ docker run -d --name c1 --network cmp redis:7-alpine tail -f /dev/null
1c8319297c8302df1407fa21535da28ad13e17a1d71bd3498acd1698891819eb
$ docker run -d --name c2 --network cmp redis:7-alpine tail -f /dev/null
bd375e9d0d2f3d23510eb8d8cb9b84bf30976d7a15bf57b9fe4ab939e26c9b66
```

```console runnable
$ wait-for "docker exec c1 redis-cli -h broker PING" --timeout 30
```

Produce the same three events twice: once into a queue (`jobs`, a list) and once into a log (`events`,
a stream):

```console runnable
$ docker exec c1 redis-cli -h broker RPUSH jobs m1 m2 m3
3
$ docker exec c1 redis-cli -h broker XADD events 1-1 data m1
1-1
$ docker exec c1 redis-cli -h broker XADD events 2-1 data m2
2-1
$ docker exec c1 redis-cli -h broker XADD events 3-1 data m3
3-1
```

Consumer 1 processes the queue to completion -- deliver and ack each message, exactly as the first
lesson did -- and reads the log from the start:

```console runnable
$ docker exec c1 sh -c 'for m in m1 m2 m3; do redis-cli -h broker LMOVE jobs processing LEFT RIGHT >/dev/null; redis-cli -h broker LREM processing 1 $m >/dev/null; done'
$ docker exec c1 redis-cli -h broker XREAD COUNT 100 STREAMS events 0
events
1-1
data
m1
2-1
data
m2
3-1
data
m3
```

Both stores have now been fully consumed by consumer 1. The queue is empty -- every message was acked
and deleted -- while the log is untouched by the reading:

```console runnable
$ docker exec c1 redis-cli -h broker LLEN jobs
0
$ docker exec c1 redis-cli -h broker XLEN events
3
```

Now consumer 2 arrives late and asks both brokers for the messages. The queue has nothing left to give
it -- the work was done and deleted:

```console runnable
$ docker exec c2 redis-cli -h broker LMOVE jobs processing LEFT RIGHT
```

The log hands consumer 2 the entire history from offset zero, as if it had been listening all along:

```console runnable
$ docker exec c2 redis-cli -h broker XRANGE events - +
1-1
data
m1
2-1
data
m2
3-1
data
m3
```

That is the whole decision in one screen. If consumer 2 is a second service that genuinely needs to
react to those messages, the queue has already failed it and the log has served it perfectly. If
consumer 2 is just another worker in a pool and the messages were one-shot tasks, the queue behaved
exactly right -- the work was done once and not handed out again -- and the log would have let consumer
2 wrongly redo work that was already finished.

## Defend the choice

The practice task reproduces the side-by-side and asserts the two outcomes that make the decision: the
queue gives a late consumer nothing, and the log gives it the full history.

```task
id: wow-queue-vs-log-replay
title: "A late consumer, two answers"
goal: |
  The setup has built a broker `broker` and two consumer containers `c1` and `c2` on a network `cmp`.
  It has produced the same three messages `m1`, `m2`, `m3` into a queue (the list `jobs`) and into a
  log (the stream `events`, at offsets `1-1`, `2-1`, `3-1`). Make consumer 1 fully consume both, then
  show what is left for a late consumer 2.

  1. On `c1`, process the queue: for each of the three messages, `LMOVE jobs processing LEFT RIGHT` to
     deliver and `LREM processing 1 <message>` to ack and delete it.
  2. On `c1`, read the whole log from the start with `XREAD COUNT 100 STREAMS events 0`.
  3. Leave consumer 2 to ask both brokers afterwards.

  When you are done the queue is empty and the log still holds all three messages, so a late consumer
  gets nothing from the queue and the full history from the log.
folder: /home/learner/lab/brokers/compare
setup: |
  mkdir -p /home/learner/lab/brokers/compare
  docker rm -f broker c1 c2 >/dev/null 2>&1 || true
  docker network rm cmp >/dev/null 2>&1 || true
  docker network create cmp >/dev/null
  docker run -d --name broker --network cmp redis:7-alpine >/dev/null
  docker run -d --name c1 --network cmp redis:7-alpine tail -f /dev/null >/dev/null
  docker run -d --name c2 --network cmp redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec c1 redis-cli -h broker PING" --timeout 30
  docker exec broker redis-cli DEL jobs processing events >/dev/null
  docker exec broker redis-cli RPUSH jobs m1 m2 m3 >/dev/null
  docker exec broker redis-cli XADD events 1-1 data m1 >/dev/null
  docker exec broker redis-cli XADD events 2-1 data m2 >/dev/null
  docker exec broker redis-cli XADD events 3-1 data m3 >/dev/null
hints:
  - "A loop does the queue in three steps: `for m in m1 m2 m3; do redis-cli -h broker LMOVE jobs processing LEFT RIGHT >/dev/null; redis-cli -h broker LREM processing 1 $m >/dev/null; done`."
  - "Reading the log with `XREAD ... STREAMS events 0` does not delete anything, so `XLEN events` stays 3."
  - "A late consumer taking from the empty queue gets an empty reply; the log still answers a fresh `XRANGE events - +` with all three."
checks:
  - name: "the queue is empty after consumer 1 acked every message"
    run: docker exec broker redis-cli LLEN jobs
    expect: "0"
    within: 15
  - name: "a late consumer gets nothing from the queue"
    run: docker exec c2 redis-cli -h broker LMOVE jobs processing LEFT RIGHT | tr -d '\n' | wc -c | tr -d ' '
    expect: "0"
    within: 15
  - name: "the log still holds all three messages for a late consumer"
    run: docker exec broker redis-cli XLEN events
    expect: "3"
    within: 15
  - name: "the late consumer can replay the first message from the log"
    run: docker exec c2 redis-cli -h broker EVAL "return redis.call('XRANGE', KEYS[1], '-', '+', 'COUNT', 1)[1][2][2]" 1 events
    expect: "m1"
    within: 15
solution: |
  cd /home/learner/lab/brokers/compare
  docker exec c1 sh -c 'for m in m1 m2 m3; do redis-cli -h broker LMOVE jobs processing LEFT RIGHT >/dev/null; redis-cli -h broker LREM processing 1 $m >/dev/null; done'
  docker exec c1 redis-cli -h broker XREAD COUNT 100 STREAMS events 0
```

Clean up:

```console runnable
$ docker rm -f broker c1 c2
broker
c1
c2
$ docker network rm cmp
cmp
```

Name the choice for a real workload and you can almost always trace it back to the deciding question.
Here is one to commit to:

```command
id: wow-pick-the-log
question: "One 'order placed' event must update a search index, a billing service, and an analytics pipeline -- each independently, and each able to be rebuilt from history after a bug fix. Which broker shape fits: a queue or a log? Answer with one word."
accept:
  - "log"
  - "a log"
  - "the log"
  - "Log"
placeholder: "queue | log"
explain: "Three independent consumers each need to see every event, and you want to rebuild them from history after fixing a bug -- both are fan-out plus replay, which is exactly what a log provides and a queue cannot. A queue would hand the first 'order placed' message to whichever of the three services asked first and delete it, so the other two would never see it, and nothing could be replayed after a fix. With a log, each service keeps its own offset over the same retained stream and can reprocess from any point. If instead this were 'send one confirmation email per order', a single one-shot task, a queue would be the simpler right answer."
```

Pick the queue when the message is a task to be done once by one of many workers, and lean on its
redelivery and dead-lettering. Pick the log when the message is an event that several consumers care
about, or that someone will want to replay, and accept its retention bill and its offsets. When a
system needs both -- and large ones usually do -- it runs both: a log as the durable backbone that
every service reads at its own pace, and queues hanging off it for the one-shot work each service then
needs done. The rest of this part fills in the machinery that makes each one safe at scale: delivery
semantics, ordering and partitions, consumer groups and offsets, backpressure and dead letters, and
the outbox that ties a database write to a published event.

```quiz
id: wow-deciding-question
question: "What is the single question that most reliably decides between a queue and a log for a workload?"
options:
  - text: "Does each message need to be seen by more than one independent consumer, now or by a future consumer that will replay it?"
    correct: true
  - text: "Is the message large or small?"
    correct: false
  - text: "Does the producer send messages faster than one consumer can handle?"
    correct: false
  - text: "Is the system written in a language with a good Kafka client?"
    correct: false
explain: "The deleting-versus-keeping difference between the two shapes maps almost perfectly onto this one question. If only one consumer will ever process each message -- a one-shot task done by a worker pool -- deleting on ack is exactly right and a queue gives you redelivery and dead-lettering on top. If several consumers each need every message, or a future consumer will replay history, you must keep the messages, which is what a log does. Throughput, message size and client quality are real concerns but secondary: they influence how you run the chosen shape, not which shape the workload fundamentally needs."
```

```quiz
id: wow-queue-strengths
question: "You need to retry one specific failing message a few times and then route it to a dead-letter queue if it still fails, while the rest of the stream proceeds. Which shape does this naturally, and why?"
options:
  - text: "A queue, because the broker tracks each in-flight message individually and can redeliver, retry and dead-letter that one message without affecting the others"
    correct: true
  - text: "A log, because the offset lets you single out and reprocess just the failing message"
    correct: false
  - text: "Either one equally well, since both track per-message delivery state"
    correct: false
  - text: "Neither; per-message retry requires a database, not a broker"
    correct: false
explain: "Per-message lifecycle is a queue strength and a log weakness. A queue holds each in-flight message separately, so it can redeliver exactly the one that failed, count its attempts, and divert it to a dead-letter queue when it exhausts them, all while every other message flows through untouched. A log advances a single offset over a sequence, so it has no natural way to retry one message while letting later ones proceed -- a stuck message either blocks the offset or is skipped. When your error handling is per-message, that is a strong pull toward a queue."
```

```quiz
id: wow-both
question: "A large system uses a log as a durable event backbone that many services read, and also runs queues. Why would it want both rather than one?"
options:
  - text: "The log gives every service its own replayable view of all events, while queues hanging off it handle the one-shot work each service then needs done with per-message retry and load balancing"
    correct: true
  - text: "Running both is always a mistake; a well-designed system uses exactly one broker shape"
    correct: false
  - text: "The queue stores the events and the log is only a backup of the queue"
    correct: false
  - text: "The log is for small messages and the queue is for large ones"
    correct: false
explain: "The two shapes solve different problems, so large systems commonly use each for what it is best at. The log is the shared, retained source of truth: every service subscribes at its own offset and can replay. But within a service, the actual work triggered by an event -- send this email, resize this image, charge this card -- is one-shot task work, and that belongs in a queue with its redelivery, dead-lettering and competing-consumer load balancing. The log fans events out to services; queues distribute the resulting tasks within a service. Reaching for one does not forbid the other."
```

```mistakes
- mistake: "Picking a queue because it is simpler, then being asked to add a second consumer of the same messages"
  fix: "A queue deletes each message when its one consumer acks, so a second independent consumer can never see messages the first already took. If there is any chance a second service will need to react to the same events, or that you will want to replay them, start with a log. Retrofitting fan-out onto a queue after the fact is a migration, not a setting."
- mistake: "Choosing a log for simple one-shot background jobs and then fighting it"
  fix: "A log keeps every message and makes each consumer track its own offset, which is overhead you do not need for 'do this task once'. Worse, a log does not load-balance a pool without partitions and consumer groups, and it has no per-message retry or dead-letter. For fire-and-forget task work done by a worker pool, a queue is simpler and does more for you out of the box."
- mistake: "Assuming the log's retention is free because reads do not consume"
  fix: "Nothing but trimming and retention shrinks a log, so you are paying to store every event for the whole retention window whether or not anyone replays it. Set the window from the furthest-back replay any consumer could legitimately need -- not 'forever' by default -- and treat storage as a real line item in the choice, because it is the queue's deletion that you are deliberately giving up."
- mistake: "Treating queue depth and log lag as the same signal"
  fix: "A queue's depth is work not yet done and drains to zero when consumers keep up, so it is a direct backlog measure. A log's length only ever grows until retention trims it, and never reflects whether consumers are caught up; the signal there is each consumer's lag -- how far its offset trails the log's end. Monitoring a log as if its length meant backlog will have you alarmed at a perfectly healthy system."
```
