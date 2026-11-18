---
id: the-message-queue
title: "The message queue"
summary: "A message-queue broker holds work until a worker takes it, hands each message to exactly one worker, and then throws the message away once the worker says it is done. That last part is the whole personality of a queue: a consumed message is gone, which is what makes a queue perfect for distributing tasks across a pool of workers and useless for anything that needs to read the same event twice. This lesson builds a real queue with a broker and a pool of competing consumers, walks a message through the deliver-then-acknowledge handshake that lets the broker redeliver after a crash, and proves the defining invariant: once a message is acknowledged it is deleted, so a second worker asking for it gets nothing."
minutes: 28
objectives:
  - "Describe a message-queue broker as a store that delivers each message to exactly one consumer and deletes it on acknowledgement"
  - "Walk a message through the deliver, process, acknowledge handshake and explain what each step buys"
  - "Show competing consumers sharing a queue, with each message going to one worker and no other"
  - "Explain why an unacknowledged message is redelivered after a consumer crash, and the duplicate that risks"
  - "Assert the invariant that an acknowledged message is deleted, so no later consumer can read it"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (Message brokers)"
    url: https://dataintensive.net/
  - title: "RabbitMQ -- Consumer Acknowledgements and Publisher Confirms"
    url: https://www.rabbitmq.com/docs/confirms
resources:
  - title: "Redis lists (LMOVE, LREM, RPUSH)"
    url: https://redis.io/docs/latest/develop/data-types/lists/
    kind: docs
    note: "The commands used here to build a reliable queue with a processing list and an explicit ack."
  - title: "AMQP 0-9-1 model explained"
    url: https://www.rabbitmq.com/tutorials/amqp-concepts
    kind: reference
    note: "The exchange, queue and binding model that the classic enterprise broker is built on."
---

A message queue exists to get a piece of work from whoever produced it to whoever will do it, without
those two having to be alive at the same time or know anything about each other. The producer drops a
message into the broker and moves on. The broker keeps it. Some time later a consumer asks for work,
the broker hands it a message, the consumer does the work, and then the consumer tells the broker *I
am done with that one* -- and the broker deletes it.

That final deletion is the most important sentence in this lesson. A queue is not a place where
messages live; it is a place where messages wait, briefly, to be taken away. The normal, healthy,
designed-for end of a message's life in a queue is to be consumed and destroyed. Everything a queue is
good at, and everything it cannot do, follows from that one fact. It is good at spreading a pile of
independent tasks across a pool of workers, because each task needs doing exactly once and then it is
finished. It is hopeless at letting two different services both react to the same event, because the
first consumer to take the message deletes it out from under the second. Hold that distinction; the
next lesson is built entirely on inverting it.

```mermaid
flowchart LR
  P[Producer] -->|enqueue| Q[(Queue in broker)]
  Q -->|deliver one| W1[Worker 1]
  Q -->|deliver another| W2[Worker 2]
  W1 -->|ack: delete it| Q
  W2 -->|ack: delete it| Q
```

## Deliver, then acknowledge

The handshake between broker and consumer has two steps, not one, and the gap between them is where
all the reliability lives. When a consumer takes a message, the broker does **not** immediately forget
it. It marks the message as *delivered but unacknowledged* and starts a clock. The consumer does its
work. Only when the consumer sends an explicit **acknowledgement** does the broker delete the message.
If the consumer crashes, or the clock runs out, before that ack arrives, the broker assumes the work
never happened and puts the message back for someone else to take.

This is what separates a queue from a glorified shared variable. A single destructive read -- take the
message and delete it in one step -- would lose the message the instant a worker died holding it. The
deliver-then-ack split means a crash costs you a redelivery, not a lost task. The price, which the
delivery-semantics module takes apart in full, is that the same message can be delivered twice: once to
the worker that crashed after finishing the work but before acking, and again to the worker that picks
up the redelivery. A queue gives you *at-least-once* delivery for free and makes *exactly-once effect*
your problem to solve with idempotency.

Most production brokers -- RabbitMQ, ActiveMQ, Amazon SQS, Azure Service Bus -- implement exactly this
model, with their own words for it (SQS calls the in-flight window a *visibility timeout*; AMQP calls
the ack a *basic.ack*). We will build it out of Redis lists, because the three commands it takes make
every step visible, and nothing is hidden inside a broker you cannot inspect.

## Build a broker and a pool of workers

Start one container for the broker and two for the workers that will compete for its messages. All
three run `redis:7-alpine` so they carry `redis-cli`; the workers do no work of their own, they just
exec commands against the broker.

```console runnable
$ docker network create qnet
9c22afc9598eaecfdb1f905046e1b245490b97c37c669008d54bee77e63c063f
$ docker run -d --name broker --network qnet redis:7-alpine
92043ab496f7516ec152cbec9bbf354ee94a384d68ca9bca9701e61ff4893c2a
$ docker run -d --name w1 --network qnet redis:7-alpine tail -f /dev/null
bca2b41e4a35ebfc6e5e425c66389b596e0a394c7f87b0f2c2d2b4d22a93c2eb
$ docker run -d --name w2 --network qnet redis:7-alpine tail -f /dev/null
f87abfaa9378585e0b96acc75c9a1866f1aea78abbb65798726d4eb84310ad40
```

Do not sleep and hope the broker is listening; **wait for readiness** with a bounded poll that fails
loudly rather than hanging forever.

```console runnable
$ wait-for "docker exec w1 redis-cli -h broker PING" --timeout 30
```

A producer enqueues three jobs. `RPUSH` appends to the tail of a list named `jobs`, so the list is now
a first-in-first-out line of work with `job-1` at the head:

```console runnable
$ docker exec w1 redis-cli -h broker RPUSH jobs job-1 job-2 job-3
3
```

The queue holds three messages, and nothing has been delivered yet:

```console runnable
$ docker exec w1 redis-cli -h broker LLEN jobs
3
```

## Delivering without losing

A naive consumer would pop a message and be done: `LPOP jobs` returns `job-1` and removes it in one
atomic step. That is a destructive read, and it is exactly the thing that loses work when a consumer
dies between taking the message and finishing it -- the message is already gone from the broker and the
work was never done. We want the deliver-then-ack split instead.

The reliable pattern uses a second list, `processing`, as the in-flight holding area. `LMOVE jobs
processing LEFT RIGHT` atomically pops the head of `jobs` and pushes it onto the tail of `processing`,
returning the message to the worker. The message is now delivered -- no other worker can see it,
because it has left `jobs` -- but it is not deleted; it is parked in `processing` as a record that
*this message is out for work and has not been acked*.

```console runnable
$ docker exec w1 redis-cli -h broker LMOVE jobs processing LEFT RIGHT
job-1
```

Worker 1 now holds `job-1`. The queue has two messages left, and one is in flight:

```console runnable
$ docker exec w1 redis-cli -h broker LLEN jobs
2
$ docker exec w1 redis-cli -h broker LRANGE processing 0 -1
job-1
```

Worker 1 does whatever `job-1` means -- sends the email, resizes the image, charges the card -- and
only when that is done does it acknowledge. The ack is a delete from the in-flight list: `LREM
processing 1 job-1` removes one copy of `job-1` from `processing`. Now the message is gone from the
broker entirely. That is the healthy end of its life.

```console runnable
$ docker exec w1 redis-cli -h broker LREM processing 1 job-1
1
$ docker exec w1 redis-cli -h broker LRANGE processing 0 -1
```

The in-flight list is empty again, and `job-1` exists nowhere in the broker. Ask for it back and there
is nothing to give.

## Competing consumers: one message, one worker

The reason to run a pool of workers is throughput: ten workers chewing through a queue clear it roughly
ten times faster than one. The broker makes this safe by guaranteeing that **each message is delivered
to exactly one consumer.** Two workers pulling from the same queue at the same time do not both get the
next message; they get *different* messages, because `LMOVE` is atomic and the broker serialises the
pops.

Worker 1 and worker 2 each take one. There are two messages left (`job-2`, `job-3`), so each worker
gets one and neither gets both:

```console runnable
$ docker exec w1 redis-cli -h broker LMOVE jobs processing LEFT RIGHT
job-2
$ docker exec w2 redis-cli -h broker LMOVE jobs processing LEFT RIGHT
job-3
```

Worker 1 took `job-2`; worker 2 took `job-3`. The queue is empty, and both messages are in flight,
each owned by exactly one worker:

```console runnable
$ docker exec w1 redis-cli -h broker LLEN jobs
0
$ docker exec w1 redis-cli -h broker LRANGE processing 0 -1
job-2
job-3
```

This is the load-balancing property that makes a queue a work distributor. The producer does not pick
a worker and the workers do not coordinate; the broker hands each unit of work to whoever asks next,
and no unit is handed out twice while it is in flight. Scaling the pool is just starting more workers.

## The crash, and the redelivery it causes

Now the reliability payoff. Worker 1 holds `job-2` in flight and then dies -- the container is killed
mid-work, before it could ack. In a destructive-read design, `job-2` would be gone and the work would
simply never happen. Here, `job-2` is still sitting in `processing`, visible to anyone who looks:

```console runnable
$ docker rm -f w1
w1
$ docker exec w2 redis-cli -h broker LRANGE processing 0 -1
job-2
job-3
```

A recovery step -- run by the broker on a real system, or by a janitor process watching for messages
that have been in flight too long -- moves the stranded message back to the ready queue so another
worker can take it. `LMOVE processing jobs RIGHT LEFT` puts `job-2` back at the head of `jobs`:

```console runnable
$ docker exec w2 redis-cli -h broker LMOVE processing jobs RIGHT LEFT
job-3
$ docker exec w2 redis-cli -h broker LRANGE jobs 0 -1
job-3
```

`job-2` is ready to be delivered again. This is the at-least-once guarantee in action: no acked-or-not
message is ever silently dropped, at the cost that a message whose worker crashed *after* doing the
work but *before* acking will be done a second time. The broker cannot tell those two crashes apart --
it sees only the missing ack -- so it redelivers, and your consumer must be built so that a second
delivery of `job-2` does no additional harm. That is the whole subject of duplicates and idempotency a
couple of lessons from now.

## The invariant: acked means gone

Everything above rests on one property you can assert directly, with no race to worry about: **once a
message is acknowledged, it is deleted, and no later consumer can ever read it.** This is what a queue
*is*, and it is exactly the property the next lesson's log does not have. The practice task walks a
message through deliver and ack, then proves that a fresh worker asking the broker for that message
gets nothing back.

```task
id: mq-deliver-ack-delete
title: "Walk a message through deliver, ack, delete"
goal: |
  The setup has built a broker `broker` with an empty queue, and two worker containers `w1` and `w2`,
  all on a network `qnet`. Produce one job, deliver it reliably, acknowledge it, and prove it is gone.

  1. From `w1`, enqueue a single job named `only-job` onto the list `jobs` with `RPUSH`.
  2. From `w1`, deliver it: `LMOVE jobs processing LEFT RIGHT`, which parks it in the in-flight list
     `processing` and returns it to the worker.
  3. From `w1`, acknowledge it: `LREM processing 1 only-job`, which deletes it from the broker.
  4. From `w2` -- a different, fresh worker -- try to take a message with `LMOVE jobs processing LEFT
     RIGHT`. There is nothing to take.

  When you are done the queue is empty, the in-flight list is empty, and the message exists nowhere in
  the broker.
folder: /home/learner/lab/brokers/queue
setup: |
  mkdir -p /home/learner/lab/brokers/queue
  docker rm -f broker w1 w2 >/dev/null 2>&1 || true
  docker network rm qnet >/dev/null 2>&1 || true
  docker network create qnet >/dev/null
  docker run -d --name broker --network qnet redis:7-alpine >/dev/null
  docker run -d --name w1 --network qnet redis:7-alpine tail -f /dev/null >/dev/null
  docker run -d --name w2 --network qnet redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec w1 redis-cli -h broker PING" --timeout 30
  docker exec broker redis-cli DEL jobs processing >/dev/null
hints:
  - "`docker exec w1 redis-cli -h broker RPUSH jobs only-job` enqueues one message."
  - "`LMOVE jobs processing LEFT RIGHT` delivers without deleting; `LREM processing 1 only-job` is the ack that deletes."
  - "After the ack, `LLEN jobs` and `LLEN processing` are both 0, and `w2`'s `LMOVE` returns nothing because there is no message to deliver."
checks:
  - name: "the ready queue is empty after the ack"
    run: docker exec broker redis-cli LLEN jobs
    expect: "0"
    within: 15
  - name: "the in-flight list is empty after the ack"
    run: docker exec broker redis-cli LLEN processing
    expect: "0"
    within: 15
  - name: "a fresh worker gets nothing, because the acked message is gone"
    run: docker exec w2 redis-cli -h broker LMOVE jobs processing LEFT RIGHT | tr -d '\n' | wc -c | tr -d ' '
    expect: "0"
    within: 15
solution: |
  cd /home/learner/lab/brokers/queue
  docker exec w1 redis-cli -h broker RPUSH jobs only-job
  docker exec w1 redis-cli -h broker LMOVE jobs processing LEFT RIGHT
  docker exec w1 redis-cli -h broker LREM processing 1 only-job
  docker exec w2 redis-cli -h broker LMOVE jobs processing LEFT RIGHT
```

Clean up:

```console runnable
$ docker rm -f broker w1 w2
broker
w2
$ docker network rm qnet
qnet
```

A message queue is a work distributor with a two-step handshake: the broker delivers a message to one
consumer and holds it in flight until that consumer acks, at which point it is deleted. The split
between deliver and ack is what survives a crash -- an unacked message is redelivered rather than lost
-- and the deletion on ack is what makes a queue a one-shot pipe: every message is done once, by one
worker, and then it is gone. That deletion is also the queue's hard limit. You cannot ask it for
yesterday's messages, you cannot add a second consumer that sees events the first one already took, and
you cannot replay. For all of that you need a thing that keeps its messages instead of deleting them,
which is the log, and it is next.

```quiz
id: mq-ack-deletes
question: "In a message-queue broker, what normally happens to a message once a consumer has finished processing it and acknowledged it?"
options:
  - text: "The broker deletes it; the message's designed end of life is to be consumed and destroyed"
    correct: true
  - text: "The broker keeps it so other consumers can read it later at their own pace"
    correct: false
  - text: "The broker moves it to the end of the queue to be processed again"
    correct: false
  - text: "The broker archives it to disk and serves it to any consumer that asks for that offset"
    correct: false
explain: "A queue is a place where messages wait to be taken away, not a place where they live. The acknowledgement is the consumer telling the broker the work is done, and the broker's response is to delete the message. This single fact is the whole personality of a queue: it distributes each unit of work to exactly one consumer, which does it once, after which the message is gone. Keeping messages for replay or for multiple independent readers is precisely what a queue does not do, and what a log does."
```

```quiz
id: mq-deliver-ack-split
question: "Why does a reliable broker split delivery and acknowledgement into two steps, holding the message 'in flight' in between, instead of deleting it the moment it is delivered?"
options:
  - text: "So that a consumer crash before the ack causes a redelivery rather than a lost message, giving at-least-once delivery"
    correct: true
  - text: "So that two consumers can both receive the same message and process it in parallel"
    correct: false
  - text: "So that the producer can cancel a message after it has been delivered but before it is processed"
    correct: false
  - text: "To make delivery faster, because deleting on delivery is an expensive disk write"
    correct: false
explain: "If the broker deleted the message on delivery, a worker that died mid-work would take the message to the grave with it and the task would never happen. The deliver-then-ack split means the broker keeps the message marked in-flight until the consumer explicitly confirms success; a crash or a timeout before that ack sends the message back out for someone else. That is at-least-once delivery. The cost is that a worker which finished the work but crashed before acking causes a duplicate, which is why consumers must be idempotent."
```

```quiz
id: mq-competing-consumers
question: "Two workers pull from the same queue at the same moment, and the queue holds two messages. What does each worker get?"
options:
  - text: "Each worker gets a different message; the broker delivers each message to exactly one consumer"
    correct: true
  - text: "Both workers get both messages, and whichever acks first wins"
    correct: false
  - text: "Both workers get the first message, because it is at the head of the queue"
    correct: false
  - text: "Neither gets anything until the producer assigns messages to specific workers"
    correct: false
explain: "The broker serialises the deliveries, so competing consumers share the work rather than duplicating it: one message to one worker, the next to the next worker. This is the load-balancing property that makes a queue a work distributor -- adding workers adds throughput without any coordination between them and without any message being done twice. It is also why a queue cannot fan the same event out to several independent subscribers: the first taker removes the message for everyone else."
```

```mistakes
- mistake: "Using a destructive read (take-and-delete in one step) and assuming no work is ever lost"
  fix: "A single atomic pop deletes the message before the worker has done anything with it, so a crash mid-work loses the task silently. Use the deliver-then-ack split: move the message to an in-flight holding area on delivery, and delete it only when the worker acks success. A crash then leaves the message recoverable instead of gone."
- mistake: "Assuming a queue gives exactly-once delivery because each message goes to one worker"
  fix: "Each message goes to one worker at a time, but a worker that completes the work and then crashes before acking will have its message redelivered -- the broker cannot distinguish 'crashed before doing the work' from 'crashed after doing the work', it sees only the missing ack. You get at-least-once, so design consumers to be idempotent and expect the occasional duplicate."
- mistake: "Reaching for a queue when several different services each need to react to the same event"
  fix: "The first consumer to take a message deletes it for everyone, so a queue fans a stream of work out across a pool of interchangeable workers, not out to distinct subscribers each wanting their own copy. When every subscriber needs to see every event -- and maybe replay them later -- you want a log, where reading does not consume."
- mistake: "Letting messages pile up in the in-flight list and never recovering them"
  fix: "A message delivered to a worker that crashed before acking sits in the in-flight area indefinitely unless something moves it back. Real brokers do this with a visibility timeout that returns the message to the ready queue after a bounded wait; if you build the pattern yourself, you need the equivalent janitor, or crashed work stalls forever."
```
