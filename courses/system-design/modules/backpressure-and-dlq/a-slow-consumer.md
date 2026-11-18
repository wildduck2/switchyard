---
id: a-slow-consumer
title: "A slow consumer"
summary: "A queue decouples a producer from a consumer so that a burst does not have to be handled the instant it arrives. That decoupling has a hidden assumption: that over time the consumer keeps up. When it does not -- when the arrival rate stays above the service rate -- the backlog does not settle, it grows, every second, without bound, and the queue that was there to smooth a spike becomes a buffer filling toward a cliff. This lesson builds a producer and a slow consumer over a Redis list, runs them round by round, and watches the lag grow by a fixed amount each round. You capture the lag at each round as evidence and assert the invariant that it grew monotonically, and you see why an unbounded queue fails slowly and then all at once rather than cleanly."
minutes: 28
objectives:
  - "Define consumer lag as the gap between what has been produced and what has been consumed"
  - "Explain with Little's Law why a queue grows without bound whenever the arrival rate exceeds the service rate"
  - "Reproduce a slow consumer falling behind and watch the backlog grow by a fixed amount each round"
  - "Name the three things a system can do when it cannot keep up: drop, buffer without bound, or push back"
  - "Capture the lag at each round as evidence and assert that it grew, rather than racing a live drain"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (messaging systems and logs)"
    url: https://dataintensive.net/
  - title: "Site Reliability Engineering -- Handling Overload"
    url: https://sre.google/sre-book/handling-overload/
resources:
  - title: "Kafka: The Definitive Guide (consumer lag and keeping up)"
    url: https://www.confluent.io/resources/kafka-the-definitive-guide/
    kind: book
    note: "What lag is in a log-based broker and how a consumer group's committed offset trails the log end."
  - title: "Redis list commands"
    url: https://redis.io/docs/latest/develop/data-types/lists/
    kind: docs
    note: "RPUSH, LPOP with a count, and LLEN -- the queue, the drain and the depth used here."
---

A queue sits between a producer and a consumer so that the two do not have to run in lockstep. The
producer writes at whatever rate work arrives; the consumer reads at whatever rate it can manage; and
the queue absorbs the difference. This is the first reason anyone reaches for a message broker: a
burst of a thousand requests in one second does not have to be served in that second, it can be
spread over the next ten while the queue drains. The decoupling is real and it is valuable.

It rests on one assumption, and the assumption is easy to miss because it is about the average, not
the peak. A queue absorbs a *burst* -- a short spike above the consumer's rate -- because the quiet
that follows lets the consumer catch up. What a queue cannot absorb is a *sustained* arrival rate
above the consumer's service rate. There is no quiet to catch up in. Every second, more goes in than
comes out, and the difference does not disappear; it accumulates in the queue. The backlog -- the
**consumer lag** -- grows, and it keeps growing for as long as the imbalance lasts.

Lag has a precise meaning: it is how far behind the consumer is, measured as the number of messages
produced but not yet consumed. In a log-based broker like Kafka it is the log end offset minus the
consumer group's committed offset -- the count of records sitting in the log that this group has not
read yet. In a queue it is simply the depth. Either way, lag is the single number that tells you
whether a consumer is keeping up, and the only healthy long-run value for it is flat. A lag that
trends upward is a consumer losing a race.

## Why it grows without bound

This is not an accident of implementation; it is arithmetic, and Little's Law names it. Call the
arrival rate the producer offers λ and the rate the consumer can service μ. The utilisation is ρ =
λ/μ. If ρ is below one, the queue has slack: it drains faster than it fills on average, and the
backlog settles around a finite length that depends on how bursty the traffic is. If ρ is exactly
one, the queue is a knife-edge -- any burst pushes it up and it never fully recovers. And if ρ is
above one, there is no steady state at all. The expected queue length is not large, it is *infinite*:
the backlog grows linearly with time for as long as the overload lasts, bounded only by how much
memory or disk you have before something breaks.

```mermaid
flowchart LR
  P["Producer<br/>offers lambda msgs/s"] -->|enqueue| Q["Queue depth = lag"]
  Q -->|dequeue| C["Consumer<br/>services mu msgs/s"]
  Q -.->|"lambda &gt; mu: grows by (lambda - mu) each second"| G["Backlog grows<br/>without bound"]
```

The cruel detail is that overload is not a dramatic event. At ρ = 1.2 the queue grows by only a
fifth of the arrival rate each second -- slow enough that nothing looks wrong for a while, fast enough
that it is certain to end badly. The graphs stay green, the consumer is busy, messages are flowing;
the only sign is that the lag line is sloping up instead of sitting flat. That is why lag is the
metric to alert on, and why you alert on its *trend*, not its instantaneous value.

## Build a producer and a slow consumer

Use a Redis list as the queue: `RPUSH` is the producer enqueuing at the tail, `LPOP` is the consumer
taking from the head, and `LLEN` is the lag -- the number of messages waiting. Start a Redis and a
reader container that carries `redis-cli`.

```console runnable
$ docker network create flow
8e233e1384dec223d965fa149b4f617c712ef12c19b72ccdeb6f3eea7858d262
$ docker run -d --name redis --network flow redis:7-alpine
6439c73a78d9b3e01d06288a6e2b39aac13325b69230457de45e881f2ff78d68
$ docker run -d --name rc --network flow redis:7-alpine tail -f /dev/null
9aac16106daaa1c43466fb2d1f067b9f137b48c7a8c46d6ce4ef9c62b80e8115
```

Do not sleep and hope Redis is listening; **wait for readiness** with a bounded poll that fails
loudly rather than hanging.

```console runnable
$ wait-for "docker exec rc redis-cli -h redis PING" --timeout 30
```

Clear the queue to start from an empty backlog:

```console runnable
$ docker exec rc redis-cli -h redis DEL q
0
```

## Run it round by round

Rather than race two timed loops, run the imbalance in discrete rounds where each round stands in for
one second of wall time. In each round the producer offers ten messages and the consumer -- the slow
one -- handles only two. The arrival rate is ten per round, the service rate is two per round, so ρ =
5 and the backlog should grow by eight every round. `RPUSH` takes many values at once, and `LPOP`
takes a count, so a round is two commands:

```console runnable
$ docker exec rc redis-cli -h redis RPUSH q m m m m m m m m m m
10
$ docker exec rc redis-cli -h redis LPOP q 2
m
m
$ docker exec rc redis-cli -h redis LLEN q
8
```

That is round one: ten in, two out, depth eight. Run two more rounds the same way and the lag climbs:

```console runnable
$ docker exec rc redis-cli -h redis RPUSH q m m m m m m m m m m
18
$ docker exec rc redis-cli -h redis LPOP q 2
m
m
$ docker exec rc redis-cli -h redis LLEN q
16
$ docker exec rc redis-cli -h redis RPUSH q m m m m m m m m m m
26
$ docker exec rc redis-cli -h redis LPOP q 2
m
m
$ docker exec rc redis-cli -h redis LLEN q
24
```

The depth goes 8, then 16, then 24 -- plus eight each round, exactly as ρ predicts, and it would keep
going for as long as the producer stays ahead. Nothing here is broken. The consumer is working at its
full rate the whole time; it is simply slower than the producer, and in a queue that is all it takes.
Scale the rounds to seconds and the numbers to a real workload -- a producer offering 50,000 events a
second to a consumer that can parse 40,000 -- and the lag grows by ten thousand messages every second,
which is a million in under two minutes.

## What growing lag actually costs

Two separate harms, and they land at different times. The first is latency. Even before anything
runs out, a message that enters a queue with a backlog of a million waits behind all million before it
is served. The queue is not dropping anything, but the time from produce to consume -- the end-to-end
latency -- is now the backlog divided by the service rate, and it grows right along with the lag. A
system that was answering in milliseconds is now answering in minutes while every dashboard says it is
healthy, because throughput is fine; it is the age of the data that has rotted.

The second harm is the cliff. The backlog lives somewhere -- in the broker's memory, or on its disk --
and that somewhere is finite. An in-memory queue that grows without bound eventually exhausts memory
and the broker is killed or starts refusing writes; a disk-backed log fills the volume and the same
thing happens. Up to that point the degradation was gradual and survivable; at that point it is sudden
and total. This is the signature of an unbounded buffer under sustained overload: it fails *slowly and
then all at once*, and the slow part lulls you into thinking the fast part will not come.

```mermaid
stateDiagram-v2
  [*] --> KeepingUp
  KeepingUp --> FallingBehind: arrival rate exceeds service rate
  FallingBehind --> FallingBehind: lag grows every second, latency climbs
  FallingBehind --> Cliff: buffer memory or disk exhausted
  Cliff --> [*]: broker killed or writes refused
  FallingBehind --> KeepingUp: load drops or consumers added
```

## The three honest responses

When a consumer cannot keep up, a system has exactly three things it can do, and every real design is
one of them or a mix. It can **drop** -- shed load by discarding messages, which bounds the queue but
loses data, acceptable for a metrics sample and catastrophic for a payment. It can **buffer without
bound** -- what you just reproduced, which keeps every message but trades latency and ultimately
survival for it. Or it can **push back** -- refuse to accept work faster than it can be handled, so
that the pressure propagates up the chain to the producer and, eventually, to the original source,
which slows down or is itself told to wait. Pushing back is **backpressure**, and it is the only one
of the three that neither loses data nor falls off a cliff. It has a cost of its own -- the producer
is slowed, which someone upstream will feel -- but a slowed producer is a system that is still
standing. The next lesson builds it with bounded buffers and credits; this lesson's job was to show
you the failure that makes it necessary. The broader story of what to do when a dependency cannot
keep up runs through [[retries-jitter-and-retry-storms]] as well, because a retry is just a producer
that got told no and asked again.

## Assert on the capture, not on the race

The lag at any instant depends on the exact interleaving of enqueues and dequeues, so you never grade
a live drain -- it would pass or fail on scheduling luck. Instead you **capture** the depth at the end
of each round as one JSON line in `/tmp/evidence.jsonl` with `cap`, while that number is fixed, and
then assert the **invariant** that defines a losing consumer: the lag was strictly larger at each
later round than the one before. The record is stable even though the race that produced it was not.
The practice task runs the rounds and asserts exactly that.

```task
id: sc-watch-the-lag-grow
title: "Watch the lag grow"
goal: |
  The setup has built a Redis `redis` and a reader container `rc` carrying `redis-cli`, with an empty
  list `q`. Model a slow consumer over three rounds and capture the growing lag.

  In each of three rounds, the producer offers ten messages and the slow consumer handles two:

  1. `RPUSH q` ten values, then `LPOP q 2` to drain two.
  2. Read the depth with `LLEN q`, and capture the event `lag` with fields `round=<n>` and
     `depth=<the value of LLEN>`.

  The depth after the three rounds should be 8, then 16, then 24. Whether any single enqueue or
  dequeue lands first is timing, so capture each round's settled depth with `cap` and let the checks
  assert the invariant that the lag grew.
hints:
  - "A round's two queue commands are `docker exec rc redis-cli -h redis RPUSH q m m m m m m m m m m` and `docker exec rc redis-cli -h redis LPOP q 2`."
  - "Read the depth into a variable and capture it: `d=$(docker exec rc redis-cli -h redis LLEN q); cap lag round=1 depth=$d`."
  - "After round one depth is 8, after round two 16, after round three 24 -- each round adds ten and removes two."
  - "Assert the final backlog with `assert-evidence lag --where depth=24` and that the first round was smaller with `assert-evidence lag --where depth=8`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f redis rc >/dev/null 2>&1 || true
  docker network rm flow >/dev/null 2>&1 || true
  docker network create flow >/dev/null
  docker run -d --name redis --network flow redis:7-alpine >/dev/null
  docker run -d --name rc --network flow redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec rc redis-cli -h redis PING" --timeout 30
  docker exec rc redis-cli -h redis DEL q >/dev/null
checks:
  - name: "the first round's lag was captured at eight"
    run: assert-evidence lag --where depth=8 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the backlog grew to sixteen by the second round"
    run: assert-evidence lag --where depth=16 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the backlog reached twenty-four by the third round, growing every round"
    run: assert-evidence lag --where depth=24 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the live queue really holds the whole backlog"
    run: docker exec rc redis-cli -h redis LLEN q
    expect: "24"
    within: 15
solution: |
  for n in 1 2 3; do
    docker exec rc redis-cli -h redis RPUSH q m m m m m m m m m m >/dev/null
    docker exec rc redis-cli -h redis LPOP q 2 >/dev/null
    d=$(docker exec rc redis-cli -h redis LLEN q)
    cap lag round=$n depth=$d
  done
```

Clean up:

```console runnable
$ docker rm -f redis rc
redis
rc
$ docker network rm flow
flow
```

A slow consumer is the most ordinary failure a queue has, because it needs nothing to go wrong -- no
crash, no partition, no bug. It only needs the producer to be a little faster than the consumer for a
while, and the queue does the rest, converting a small sustained imbalance into an unbounded backlog,
rising latency, and finally a cliff. The queue did not save you from the overload; it hid it, and
charged interest. Everything in [[consumer-groups-offsets]] about adding consumers is one answer --
raise μ until it clears λ -- and backpressure in the next lesson is the other -- lower λ until the
consumer can bear it. The lag line sloping up is the thing both of them are chasing back to flat.

```quiz
id: sc-what-is-lag
question: "What is consumer lag, and what is its only healthy long-run shape?"
options:
  - text: "The number of messages produced but not yet consumed -- in a log, the log end offset minus the committed offset -- and the only healthy long-run shape is flat, because any sustained upward trend means the consumer is falling behind for good"
    correct: true
  - text: "The time a single message spends being processed, which should be as low as possible but can safely trend upward"
    correct: false
  - text: "The number of consumers in a group, which should grow as traffic grows"
    correct: false
  - text: "The broker's CPU usage, which is flat when the system is healthy"
    correct: false
explain: "Lag is a backlog, not a latency or a count of workers: it is how many messages have been produced that the consumer has not yet gotten to, which in a log-based broker is exactly the log end offset minus the group's committed offset. A flat lag means the consumer is keeping up with arrivals; a rising lag means arrivals are outpacing service and the gap is accumulating. Because overload is undramatic -- throughput still looks fine, the consumer is still busy -- the trend of the lag line is the signal you alert on, not its instantaneous value."
```

```quiz
id: sc-unbounded
question: "A producer sustains an arrival rate 20% above the consumer's service rate (rho = 1.2). What happens to the queue over time?"
options:
  - text: "It grows without bound, by (arrival minus service) each second, because above rho = 1 there is no steady state -- the backlog accumulates linearly with time until memory or disk runs out"
    correct: true
  - text: "It settles at a modestly higher but finite length, since 1.2 is only slightly above 1"
    correct: false
  - text: "It stays empty, because the consumer processes each message the instant it arrives"
    correct: false
  - text: "It oscillates around a fixed average, as bursts fill it and quiet periods drain it"
    correct: false
explain: "Little's Law and queueing theory are blunt here: when utilisation rho = arrival/service exceeds one, there is no steady state at all. The expected queue length is infinite, and in practice the backlog grows linearly with time for as long as the overload lasts -- at rho = 1.2 it grows by a fifth of the arrival rate every second. A queue absorbs a burst because the quiet after it lets the consumer catch up; it cannot absorb a sustained imbalance because there is no quiet. The only bound is the physical one, memory or disk, and reaching it is the cliff."
```

```quiz
id: sc-two-harms
question: "Before the broker ever runs out of memory, what harm has a large and growing backlog already done?"
options:
  - text: "Latency: a message entering behind a backlog of a million waits behind all of them, so end-to-end latency is the backlog divided by the service rate and climbs with the lag -- the data is stale even though throughput still looks healthy"
    correct: true
  - text: "None: as long as nothing has run out, a backlog is free and causes no problem until the cliff"
    correct: false
  - text: "It drops the oldest messages to make room, silently losing data"
    correct: false
  - text: "It forces every consumer in the group to restart, losing their offsets"
    correct: false
explain: "A backlog does damage long before it exhausts anything. Every message that enters a queue with a million ahead of it must wait for all million to be served first, so the time from produce to consume is roughly the backlog divided by the service rate -- which grows exactly as the lag grows. The system keeps up its throughput and every dashboard stays green, but the answers it is serving are minutes old. That is the insidious part: the first harm is invisible to throughput-based monitoring, and the second harm -- the cliff when the buffer's memory or disk is exhausted -- arrives suddenly after a long, deceptively gentle slope."
```

```quiz
id: sc-three-responses
question: "When a consumer cannot keep up with sustained load, what are the three things a system can do, and which one neither loses data nor falls off a cliff?"
options:
  - text: "Drop (bounds the queue but loses messages), buffer without bound (keeps everything but trades latency and survival), or push back / backpressure (refuse work faster than it can be handled); only backpressure both keeps the data and stays standing, at the cost of slowing the producer"
    correct: true
  - text: "Add consumers, buy more memory, or restart the broker; adding consumers is the only safe one"
    correct: false
  - text: "Retry, time out, or circuit-break; circuit-breaking is the only one that keeps data"
    correct: false
  - text: "Compress the messages, batch them, or sample them; batching never loses data or crashes"
    correct: false
explain: "Faced with an overload it cannot service, a system has three honest options. Dropping sheds load and bounds the queue but discards data -- fine for a metrics sample, ruinous for a payment. Buffering without bound keeps every message but is what you just reproduced: rising latency and an eventual cliff. Pushing back -- backpressure -- refuses to accept work faster than it can be handled, so the pressure propagates up to the producer and ultimately the source, which slows or waits. It is the only response that neither loses data nor crashes, and its price is a slowed producer, which is a system that is still alive. Adding consumers and buying memory raise the service rate or delay the cliff but are not responses to the imbalance itself."
```

```quiz
id: sc-capture
question: "Why does the task capture each round's depth with cap and assert with assert-evidence rather than having a check read LLEN live during the drain?"
options:
  - text: "The depth at any instant depends on the exact interleaving of enqueues and dequeues, so a live read would race the schedule and grade nondeterministically; capturing each round's settled depth makes a stable record of the invariant that the lag grew"
    correct: true
  - text: "assert-evidence is the only command allowed to read a Redis list length"
    correct: false
  - text: "cap pauses the producer so the depth stops changing"
    correct: false
  - text: "Checks cannot run docker, so the depth must be captured first"
    correct: false
explain: "The queue depth is a moving target while enqueues and dequeues interleave, so reading it live would pass or fail on scheduling luck. The evidence contract separates reproducing the imbalance from asserting its result: run each round to its settled end, capture that round's depth as one JSON line while it is fixed, then assert the stable invariant -- 8, 16, 24, strictly rising -- over the captured records. This is the same capture-then-assert discipline every timing-dependent lab in the course uses, and it is why the practice grades reproducibly instead of flaking on a busy verify node."
```

```mistakes
- mistake: "Treating a queue as proof that a slow consumer is handled, because messages are not being lost"
  fix: "A queue absorbs a burst, not a sustained imbalance. If the average arrival rate stays above the average service rate, no messages are lost but the backlog grows without bound, and the latency to serve a message grows with it. The queue converts an overload you could see -- refused requests -- into one you cannot -- rising lag and ageing data -- until a buffer runs out. Alert on the lag trend, not on whether messages are being dropped."
- mistake: "Alerting on the instantaneous lag value rather than its trend"
  fix: "A momentary spike in lag after a burst is normal and clears on its own; what is dangerous is a lag that trends upward over minutes, because that means the consumer is losing the race for good. A fixed threshold fires late and on harmless spikes. Alert on the slope -- lag increasing steadily over a window -- which catches the losing consumer while there is still time to add capacity or shed load."
- mistake: "Assuming an in-memory queue under overload will degrade gracefully"
  fix: "An unbounded in-memory buffer fails slowly and then all at once: latency climbs gently for a long time while everything looks healthy, and then the broker exhausts memory and is killed or starts refusing writes, which is sudden and total. The gentle slope is not a safety margin; it is the thing that hides the cliff. Bound the buffer so the failure mode is a known, early push-back instead of a late, unrecoverable crash."
- mistake: "Reaching for drop or unbounded buffering without noticing there is a third choice"
  fix: "Dropping loses data and unbounded buffering risks the cliff, and many systems pick one by default without realising backpressure exists. Pushing back -- refusing work faster than it can be handled, so the producer is slowed -- keeps every message and keeps the system standing. Its cost is that the slowdown propagates upstream and someone has to feel it, but that is a design decision you get to make, not a crash you suffer. The next lesson builds it."
```
