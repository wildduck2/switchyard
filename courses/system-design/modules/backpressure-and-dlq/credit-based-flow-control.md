---
id: credit-based-flow-control
title: "Credit-based flow control"
summary: "Backpressure is the third answer to a consumer that cannot keep up: not dropping, not buffering without bound, but refusing to accept work faster than it can be handled. The mechanism almost every real system uses for it is credit -- the receiver advertises how many messages it has room for, the sender may send only that many, and each message the receiver finishes returns a credit. This lesson builds a bounded channel over Redis where a credit is a free buffer slot, shows a fast producer forced to wait at the bound instead of overrunning it, and runs a full producer and slow consumer where the buffer never exceeds the credit window and not one message is lost. You capture the maximum depth and the delivered count and assert that the buffer stayed bounded while every message arrived."
minutes: 32
objectives:
  - "Define backpressure as refusing work faster than it can be handled, and credit as the unit that carries it"
  - "Explain why a credit equals a free buffer slot, so outstanding credit bounds the in-flight count by construction"
  - "Show a fast producer paced to a slow consumer: the producer waits for a credit rather than overrunning the buffer or crashing"
  - "Reproduce a bounded channel where the depth never exceeds the credit window and no message is dropped"
  - "Name where credit-based flow control already runs: Reactive Streams, HTTP/2, AMQP 1.0 and TCP's own receive window"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (backpressure and flow control)"
    url: https://dataintensive.net/
  - title: "Designing Event-Driven Systems (Ben Stopford) -- flow control and backpressure"
    url: https://www.confluent.io/designing-event-driven-systems/
resources:
  - title: "Reactive Streams specification"
    url: https://www.reactive-streams.org/
    kind: spec
    note: "request(n): the subscriber demands n elements and the publisher may emit no more than the outstanding demand -- credit by another name."
  - title: "RFC 9113: HTTP/2 -- Flow Control"
    url: https://www.rfc-editor.org/rfc/rfc9113.html
    kind: reference
    note: "WINDOW_UPDATE frames: a receiver advertises a window, the sender may send up to it, and consuming data opens the window again."
---

The previous lesson left a system with three choices when a consumer cannot keep up: drop messages,
buffer them without bound, or push back. Dropping loses data; buffering without bound rises in
latency and eventually falls off a cliff. **Backpressure** is the third, and it is the only one that
neither loses a message nor crashes: the consumer refuses to accept work faster than it can handle,
so the producer is forced to wait, and the slowdown propagates up the chain to whoever is generating
the load. The system stays standing because the slowest stage sets the pace for everyone ahead of it,
instead of being buried by them.

The question is mechanical: how does a slow consumer *make* a fast producer wait, when the two are
separate processes, possibly on separate machines, with a queue between them? The answer almost every
mature system converges on is **credit**. The idea is small and it is the whole lesson: the receiver
tells the sender, up front, how many messages it has room for. That number is the credit, or the
*demand*, or the *window* -- the names differ by protocol, the idea does not. The sender may send up
to its outstanding credit and no more. Each time the receiver finishes a message and frees a slot, it
grants the sender one more credit. The sender's rate is therefore clamped, not by a timer or a guess,
but by the receiver's own progress: it can only ever be as far ahead as the credit allows.

## A credit is a free slot

Here is the reframing that makes credit precise rather than hand-wavy: **a credit is a free slot in
the receiver's buffer.** If the buffer holds at most five messages, there are five credits in
existence, full stop. To send a message the producer must consume a credit; the message now occupies
the slot that credit represented. When the consumer finishes a message and empties a slot, it mints
the credit back. Credits are conserved -- the count of outstanding credits plus the count of messages
in flight is always exactly the buffer size -- and that conservation is what bounds the system. The
in-flight count cannot exceed the buffer size, not because anyone checks a length and compares it to a
limit, but because there is no credit to be had once the slots are full. The bound holds *by
construction*.

Build it over Redis. The work queue is a list; the credit pool is a second list whose length is the
number of free slots. Start a Redis and a reader.

```console runnable
$ docker network create cflow
052862f7ed2eec06c1d4131779bcdf0d9c4cdd537e953325679eca67920ebcf7
$ docker run -d --name redis --network cflow redis:7-alpine
4a525edd7da9f611b83c09c45ab160bc6b487c9aa7743a11d44eb61b064003f3
$ docker run -d --name rc --network cflow redis:7-alpine tail -f /dev/null
38c8b55d8bcca746911331cad8655f0456c7da5b522bc72882075a12fd5893fc
```

```console runnable
$ wait-for "docker exec rc redis-cli -h redis PING" --timeout 30
```

Make a channel of capacity three: clear both lists and seed the credit pool with three tokens. The
work queue starts empty, and there are three slots to fill.

```console runnable
$ docker exec rc redis-cli -h redis DEL work credits
0
$ docker exec rc redis-cli -h redis RPUSH credits t t t
3
```

## The producer fills the buffer, then waits

To send a message the producer takes one credit -- `LPOP credits` -- and only then enqueues the work.
Send three, which is exactly the capacity: all three acquire a credit and go in, and the credit pool
empties.

```console runnable
$ docker exec rc sh -c 'for i in 1 2 3; do redis-cli -h redis LPOP credits >/dev/null && redis-cli -h redis RPUSH work "msg-$i"; done'
1
2
3
$ docker exec rc redis-cli -h redis LLEN work
3
$ docker exec rc redis-cli -h redis LLEN credits
0
```

The work queue holds three, the credit pool holds zero. Now the producer wants to send a fourth, and
there is no credit to take. The acquire returns nothing:

```console runnable
$ docker exec rc redis-cli -h redis LPOP credits
```

That empty reply is the backpressure. The producer did not drop the fourth message and it did not
force it into the buffer anyway; it simply has no credit, so it waits. Crucially, the buffer did not
grow -- it is still exactly three, the bound, not four:

```console runnable
$ docker exec rc redis-cli -h redis LLEN work
3
```

Compare that with the slow-consumer lesson, where the backlog grew by eight every round with nothing
to stop it. The only difference is the credit pool: here the producer cannot enqueue a fourth message
until a slot is genuinely free, so the depth is pinned at the capacity no matter how fast the producer
tries to run.

## The consumer grants, the producer proceeds

The slot frees when the consumer finishes a message. It takes one off the work queue, does its slow
work, and then mints a credit back into the pool -- the grant.

```console runnable
$ docker exec rc redis-cli -h redis LPOP work
msg-1
$ docker exec rc redis-cli -h redis RPUSH credits t
1
```

Now there is one credit again, and the producer's held fourth message can proceed -- it acquires the
freed credit and enqueues, and the depth returns to three, never having exceeded it.

```console runnable
$ docker exec rc sh -c 'redis-cli -h redis LPOP credits >/dev/null && redis-cli -h redis RPUSH work "msg-4"'
3
$ docker exec rc redis-cli -h redis LLEN work
3
```

That is the entire loop, and the shape of it is the point: for every message the consumer finishes,
exactly one new message may enter. The producer's throughput is clamped to the consumer's throughput,
with a buffer of at most the capacity smoothing the hand-off. A burst still gets absorbed -- up to the
capacity of it -- but a sustained overload no longer accumulates, because the producer is made to wait
precisely as often as the consumer falls behind.

```mermaid
sequenceDiagram
  participant P as Producer
  participant Credits as Credit pool (free slots)
  participant W as Work buffer (bounded)
  participant C as Consumer (slow)
  P->>Credits: acquire a credit
  Credits-->>P: granted (slot reserved)
  P->>W: enqueue message
  Note over P,Credits: no credit left -> producer waits, buffer pinned at capacity
  C->>W: take a message
  C->>C: process (slow)
  C->>Credits: return a credit (grant)
  Credits-->>P: credit available -> held send proceeds
```

## This is how the real protocols do it

Credit-based flow control is not a toy pattern; it is the mechanism underneath several layers you use
every day, each with its own word for the same credit. **Reactive Streams** -- the basis of Project
Reactor, RxJava and the JDK's `Flow` -- makes it explicit: a subscriber calls `request(n)`, and the
publisher may emit at most `n` elements before the subscriber asks for more. The `n` is credit.
**HTTP/2** carries a flow-control window per stream and per connection; a receiver advertises the
window, the sender may send up to it, and a `WINDOW_UPDATE` frame grants more as the receiver consumes
the bytes. **AMQP 1.0** calls it link credit and the verb is literally `flow`. And underneath all of
them, **TCP** has done this since the beginning with its receive window: the receiver advertises how
many bytes it can accept, the sender may have only that many unacknowledged in flight, and each
acknowledgement that frees receive-buffer space reopens the window. Every one of these is the same
conservation you just built -- outstanding credit plus in-flight data equals the buffer -- which is why
a correctly written consumer at any of these layers cannot be overrun by a faster producer.

Message brokers expose the same control with a blunter knob. A consumer sets a **prefetch** limit --
RabbitMQ's QoS prefetch count, Kafka's `max.poll.records` combined with pausing a partition -- which is
the standing credit the broker is allowed to have outstanding to that consumer. Set it too high and
the consumer hoards messages it cannot process, re-creating an unbounded buffer inside the client; set
it to a bound it can actually keep up with and the broker holds the rest, applying backpressure at the
source. The number is the credit, and choosing it is choosing how much work may be in flight at once.
The delivery guarantees that make a returned credit safe -- that a message is not lost when a consumer
takes it and then dies before finishing -- are the subject of [[delivery-semantics]]; here the credit
is the flow control, and the acknowledgement that mints it back is assumed honest.

## Assert on the capture, not on the race

Whether the buffer is at two or three at any given microsecond depends on the exact interleaving of
the producer's enqueues and the consumer's grants, so you never grade the live depth -- it would race.
Instead the producer records the **maximum** depth it ever observed while enqueuing, and the consumer
counts what it delivered; you **capture** both as one JSON line with `cap` once the run is finished and
the numbers are fixed, then assert two **invariants**: the maximum depth never exceeded the credit
window, and every message produced was delivered, none dropped. The practice task runs a fast producer
against a slow consumer over a bounded channel and asserts exactly that.

```task
id: cf-bounded-no-loss
title: "Bound the buffer, lose nothing"
goal: |
  The setup has built a Redis `redis` and a reader `rc` carrying two scripts: `send.sh N`, a producer
  that enqueues N messages, each one only after acquiring a credit, recording the largest work-queue
  depth it ever saw into the key `maxdepth`; and `recv.sh`, a slow consumer that takes a message,
  processes it, counts it in `delivered`, and returns a credit -- stopping at a `__DONE__` sentinel.
  The credit pool `credits` is seeded with 5 tokens, so the channel's capacity is 5.

  Run a fast producer of 12 messages against the slow consumer and capture the result:

  1. Start the consumer in the background with `docker exec -d rc sh /root/recv.sh`.
  2. Run the producer in the foreground: `docker exec rc sh /root/send.sh 12`.
  3. Wait until `delivered` reaches 12, then capture the event `flow` with fields
     `maxdepth=<GET maxdepth>`, `delivered=<GET delivered>`, and `dropped=<12 minus delivered>`.

  The buffer should never have exceeded the capacity of 5, and all 12 messages should arrive. The
  instantaneous depth is a moving target, so capture the recorded maximum and the final count and let
  the checks assert the invariants.
hints:
  - "`docker exec -d rc sh /root/recv.sh` runs the consumer detached inside the container; the producer then runs in the foreground and returns once it has enqueued all 12 and the sentinel."
  - "Wait for the consumer to finish with `wait-for 'test \"$(docker exec rc redis-cli -h redis GET delivered)\" = 12' --timeout 30`."
  - "Read the two counters into variables: `md=$(docker exec rc redis-cli -h redis GET maxdepth); dl=$(docker exec rc redis-cli -h redis GET delivered)`."
  - "Capture all three: `cap flow maxdepth=$md delivered=$dl dropped=$((12 - dl))`. The capacity is 5, so maxdepth should be 5 and dropped 0."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f redis rc >/dev/null 2>&1 || true
  docker network rm cflow >/dev/null 2>&1 || true
  docker network create cflow >/dev/null
  docker run -d --name redis --network cflow redis:7-alpine >/dev/null
  docker run -d --name rc --network cflow redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec rc redis-cli -h redis PING" --timeout 30
  docker exec rc redis-cli -h redis DEL work credits delivered maxdepth >/dev/null
  docker exec rc redis-cli -h redis RPUSH credits t t t t t >/dev/null
  docker exec rc redis-cli -h redis SET delivered 0 >/dev/null
  docker exec -i rc sh -c 'cat > /root/send.sh' <<'EOF'
  n="$1"
  max=0
  i=1
  while [ "$i" -le "$n" ]; do
    tok=$(redis-cli -h redis LPOP credits)
    if [ -z "$tok" ]; then sleep 0.05; continue; fi
    redis-cli -h redis RPUSH work "msg-$i" >/dev/null
    d=$(redis-cli -h redis LLEN work)
    if [ "$d" -gt "$max" ]; then max="$d"; fi
    i=$((i + 1))
  done
  redis-cli -h redis SET maxdepth "$max" >/dev/null
  redis-cli -h redis RPUSH work "__DONE__" >/dev/null
  EOF
  docker exec -i rc sh -c 'cat > /root/recv.sh' <<'EOF'
  sleep 1
  while true; do
    m=$(redis-cli -h redis LPOP work)
    if [ -z "$m" ]; then sleep 0.05; continue; fi
    if [ "$m" = "__DONE__" ]; then break; fi
    sleep 0.3
    redis-cli -h redis INCR delivered >/dev/null
    redis-cli -h redis RPUSH credits t >/dev/null
  done
  EOF
checks:
  - name: "the buffer never exceeded the credit window of five"
    run: assert-evidence flow --where maxdepth=5 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "every message was delivered -- backpressure slowed the producer, it did not drop"
    run: assert-evidence flow --where delivered=12 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "nothing was dropped"
    run: assert-evidence flow --where dropped=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the channel drained clean -- the work buffer is empty at the end"
    run: docker exec rc redis-cli -h redis LLEN work
    expect: "0"
    within: 15
solution: |
  docker exec -d rc sh /root/recv.sh
  docker exec rc sh /root/send.sh 12
  wait-for 'test "$(docker exec rc redis-cli -h redis GET delivered)" = 12' --timeout 30
  md=$(docker exec rc redis-cli -h redis GET maxdepth)
  dl=$(docker exec rc redis-cli -h redis GET delivered)
  cap flow maxdepth=$md delivered=$dl dropped=$((12 - dl))
```

Clean up:

```console runnable
$ docker rm -f redis rc
redis
rc
$ docker network rm cflow
cflow
```

Backpressure turns an overload from a thing that happens *to* your system into a thing your system
*does*. The slow-consumer lesson showed the imbalance accumulating in a buffer nobody bounded; this
lesson bounded it with credit, and the imbalance went somewhere it had to go anyway -- back onto the
producer, as waiting. That is not a free lunch: a producer that waits is a producer whose own callers
may now wait, and the pressure keeps propagating until it reaches something that can genuinely absorb
it, a load shedder, a rate limiter, a human. But a chain that pushes back along its whole length is a
chain where the slowest link sets the pace and nothing downstream is ever buried. What credit cannot
fix is a single message that can never be processed at all -- one that fails every time it is tried.
That message will sit at the head of the queue consuming credit forever, and the last lesson of the
module is how to get it out of the way.

```quiz
id: cf-what-is-credit
question: "In credit-based flow control, what does one credit represent, and what does that guarantee?"
options:
  - text: "A free slot in the receiver's buffer: the sender must hold a credit to send, so outstanding credit plus in-flight messages always equals the buffer size, and the in-flight count cannot exceed the buffer by construction"
    correct: true
  - text: "A unit of time the sender must wait between messages, which paces it to a fixed rate regardless of the receiver"
    correct: false
  - text: "A retry budget: the number of times a failed message may be resent before it is dropped"
    correct: false
  - text: "A priority level, so higher-credit messages are delivered before lower-credit ones"
    correct: false
explain: "Credit is a free buffer slot, and that framing is what makes the bound exact. There are exactly as many credits as slots; sending consumes a credit and occupies a slot; finishing a message frees a slot and mints the credit back. Because credits are conserved -- outstanding credit plus in-flight messages equals the buffer size at all times -- the number in flight can never exceed the buffer, and nobody has to measure a length and compare it to a limit. The bound holds by construction, which is exactly why it is reliable. It is not a timer, a retry budget, or a priority."
```

```quiz
id: cf-what-happens-no-credit
question: "A producer with credit-based flow control wants to send but has no outstanding credit. What does it do, and what is the effect on the buffer?"
options:
  - text: "It waits until the consumer frees a slot and grants a credit; the buffer stays pinned at its capacity and does not grow, so the producer is slowed rather than overrunning or crashing"
    correct: true
  - text: "It drops the message, since there is no room, which bounds the buffer by losing data"
    correct: false
  - text: "It forces the message in anyway and lets the buffer grow by one, trusting the consumer to catch up"
    correct: false
  - text: "It crashes, because a send with no credit is a protocol error"
    correct: false
explain: "No credit means no free slot, so the producer waits -- that waiting is the backpressure. It does not drop the message (that would lose data), and it does not push past the bound (that would recreate the unbounded buffer from the previous lesson). The buffer stays exactly at capacity until the consumer finishes something and grants a credit, at which point the held send proceeds and the depth returns to the bound, never having exceeded it. The producer's rate is thereby clamped to the consumer's rate, which is the whole purpose: the slow stage sets the pace."
```

```quiz
id: cf-vs-unbounded
question: "Why does the credit-based channel stay bounded under a sustained fast producer, when the plain queue in the previous lesson grew without bound under the same imbalance?"
options:
  - text: "The only difference is the credit pool: the producer cannot enqueue until a slot is genuinely free, so a sustained overload is converted into producer waiting rather than accumulating in the buffer"
    correct: true
  - text: "The credit channel processes messages faster, so the consumer keeps up where it could not before"
    correct: false
  - text: "The credit channel silently drops messages above the capacity, which keeps the depth flat"
    correct: false
  - text: "Redis enforces a maximum list length automatically when a credit pool exists"
    correct: false
explain: "The consumer's service rate is identical in both lessons -- credit does not make it faster, and it does not drop anything. What changes is that the producer can no longer enqueue freely: it must acquire a credit, and credits only exist for free slots, so once the buffer is full the producer simply waits. The same sustained imbalance that accumulated as an ever-growing backlog in the plain queue is instead absorbed as producer waiting, which is bounded and survivable. The depth is pinned at the capacity by construction, not by any length check Redis performs."
```

```quiz
id: cf-real-protocols
question: "Which of these is credit-based flow control, by another name?"
options:
  - text: "All of them: Reactive Streams request(n), HTTP/2's flow-control window with WINDOW_UPDATE, AMQP 1.0 link credit, and TCP's receive window -- each advertises how much the receiver can accept and reopens as it consumes"
    correct: true
  - text: "Only Reactive Streams request(n); the others are congestion control, which is unrelated"
    correct: false
  - text: "Only TCP's receive window; the application-layer ones are just timeouts"
    correct: false
  - text: "None; credit-based flow control is specific to message brokers and does not appear in network protocols"
    correct: false
explain: "The same mechanism recurs at every layer because it is the right answer to the same problem. Reactive Streams makes it explicit with request(n); HTTP/2 advertises a per-stream and per-connection window and grants more with WINDOW_UPDATE as data is consumed; AMQP 1.0 calls it link credit and the verb is flow; and TCP's receive window has worked this way since the start -- the receiver advertises how many bytes it can hold and reopens the window as the application reads. Every one is the same conservation: outstanding credit plus in-flight data equals the buffer, so a correct receiver cannot be overrun. Broker prefetch (RabbitMQ QoS, Kafka pausing) is the same idea with a single standing-credit knob."
```

```mistakes
- mistake: "Setting a broker's prefetch or max-in-flight very high to maximise throughput"
  fix: "Prefetch is the standing credit the broker may have outstanding to a consumer. Set it far above what the consumer can process and the consumer hoards messages in its own client-side buffer, recreating the unbounded queue inside the application where no broker metric can see it. Set it to a bound the consumer can actually keep up with, so the broker holds the surplus and backpressure is applied at the source. Higher prefetch buys a little pipelining and then only hides the overload."
- mistake: "Treating backpressure as free because no data is lost and nothing crashes"
  fix: "Backpressure does not make the overload disappear; it relocates it. The producer waits, which means the producer's own callers may wait, and the pressure propagates up the chain until it reaches something that can truly absorb it -- a load shedder, a rate limiter, or a human deciding to provision more. A chain that pushes back is one where the slowest stage sets the pace; that is survivable, but someone upstream feels it, and if nothing upstream can absorb it you have only moved the queue, not removed it."
- mistake: "Acknowledging or granting credit when a message is received rather than when it is processed"
  fix: "If the consumer returns a credit the instant it takes a message off the queue, the credit no longer tracks free buffer slots -- it tracks received messages -- so the producer can refill the slot while the consumer is still working, and the in-flight count climbs past the intended bound. Grant the credit only after the work is done and the slot is genuinely free. The conservation that bounds the system depends on the grant meaning done, not merely received."
- mistake: "Assuming credit-based flow control also handles a message that can never succeed"
  fix: "Credit paces a producer to a consumer that is merely slow; it does nothing for a message the consumer can never process. That poison message sits at the head, is retried, holds its slot and its credit, and blocks the ones behind it indefinitely. Flow control and failed-message handling are separate problems: bound the buffer with credit, and route the unprocessable message to a dead-letter queue, which is the next lesson."
```
