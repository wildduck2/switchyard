---
id: backpressure-end-to-end
title: "Backpressure end to end"
summary: "Load shedding drops work at an overloaded stage. Backpressure is the cooperative alternative: instead of absorbing the overload, the slow stage refuses to accept more and that refusal travels back up the chain until the original producer slows down. The thing it replaces is the unbounded queue, which hides overload by swallowing it -- until latency explodes and the process runs out of memory. This lesson contrasts an unbounded buffer that grows without limit against a bounded queue that pushes back, and proves with captured evidence that the bound is what converts 'buffer forever' into 'tell the caller to wait'."
minutes: 32
objectives:
  - "Explain why an unbounded queue hides overload until latency and memory both blow up"
  - "Describe backpressure as a bound on a queue plus a signal that propagates the overload upstream"
  - "Contrast a bounded queue that rejects or blocks with an unbounded queue that buffers"
  - "Show that backpressure at one stage must reach the original producer to prevent collapse, not just move it"
  - "Capture the rejections and the queue depth as evidence and assert the bound held"
sources:
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing"
    url: https://dataintensive.net/
resources:
  - title: "Release It!, 2nd edition -- Backpressure and bounded queues"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
    kind: book
  - title: "Reactive Streams -- specification"
    url: https://www.reactive-streams.org/
    kind: spec
---

Between any fast producer and any slower consumer there is a queue, whether you put one there or not.
The producer hands work in; the consumer takes work out; the gap between their rates piles up in the
middle. The only real question is whether that queue has a limit. If it does not -- if it will accept
every item the producer offers -- then it looks wonderful right up until it kills you, because an
unbounded queue does not remove overload, it *hides* it.

Watch what the unbounded queue does under sustained overload. The producer runs faster than the
consumer, so the queue depth climbs, and climbs, and does not stop. Two things get worse together.
Latency: an item entering a queue with ten thousand items ahead of it waits for all ten thousand to be
processed first, so the time from enqueue to done grows without bound even though the consumer is
working as fast as it ever did. And memory: every queued item is held somewhere, so the queue is a
slow memory leak that ends in an out-of-memory kill. The cruel part is that right up to the crash,
every enqueue *succeeded*. The producer had no idea anything was wrong. The queue absorbed the bad
news and said nothing, and then the process died all at once.

```mermaid
flowchart LR
  P[producer: fast] --> Q["unbounded queue<br/>depth climbs: 10, 1k, 1M..."]
  Q --> C[consumer: slow]
  Q -.-> L["latency grows without bound"]
  Q -.-> M["memory grows until OOM kill"]
```

## Backpressure is a bound plus a signal

**Backpressure** is the fix, and it has two parts, both of which are necessary. The first is a
**bound**: the queue has a maximum depth, and it will not exceed it. The second is a **signal**: when
the queue is full, the attempt to enqueue does not silently succeed -- it either *blocks* the producer
until space frees, or it *fails* with a clear "full, try later". Either way the producer learns,
immediately, that the downstream cannot keep up. That is the pressure, pushed back against the flow.

A bounded queue with a block-on-full signal is self-regulating. The producer cannot get ahead of the
consumer by more than the depth of the queue, because the moment the queue fills, the producer's next
enqueue blocks, and it blocks for exactly as long as it takes the consumer to free a slot. The two
rates lock together at the consumer's rate. Latency stops growing, because the queue never gets deeper
than its bound. Memory stops growing, for the same reason. The system runs at the speed of its slowest
stage -- which is the fastest it could ever have run usefully anyway, since work produced faster than
the consumer can take it was only ever going to pile up.

```mermaid
flowchart LR
  P[producer] -->|enqueue| Q["bounded queue<br/>cap = K"]
  Q -->|dequeue| C[consumer: slow]
  Q -.->|"full: block or reject"| P
  Q -.-> OK["depth capped at K<br/>latency and memory bounded"]
```

## End to end, or you have only moved the problem

Here is the part that the words "end to end" in the title are carrying. Backpressure at one stage is
only useful if the signal reaches the stage that can actually do something about it -- ultimately the
original producer, or the client that is driving the whole thing. If stage B pushes back on stage A,
but stage A responds by buffering the work it cannot hand to B in an unbounded queue of its own, then
you have not fixed anything; you have moved the unbounded queue one hop upstream. The overload is still
being absorbed, just in a different process, and that process will be the one that runs out of memory
instead.

A chain holds only if the backpressure propagates the whole way. B blocks A, so A slows down taking
from the queue in front of it, so *that* queue fills, so it blocks the stage before A, and so on until
the pressure reaches something that can genuinely slow its input rate -- a network socket whose read
you stop calling, a Kafka consumer whose offset you stop advancing, an HTTP server that returns 503,
a user who sees a spinner and waits. The signal has to reach a real source of flow for the chain to
settle. Backpressure that stops halfway is just a tidier place to store the overload until the crash.

```mermaid
flowchart RL
  C["client / source<br/>(slows its input)"] --> A[stage A]
  A --> B[stage B]
  B --> D[stage D: slow]
  D -.->|full| B
  B -.->|full| A
  A -.->|full| C
```

## Buffer without limit, then bound and push back

Model a producer and a slow consumer with a queue that is a directory of files. The consumer is paused
for the burst -- the worst case, a consumer that has stalled completely -- so the producer's behaviour
against the bound is exactly visible. First the unbounded queue: the producer offers twenty items and
the queue takes every one, because nothing stops it.

```console runnable
$ mkdir -p /home/learner/lab/bp && cd /home/learner/lab/bp
$ : > /tmp/evidence.jsonl
$ cat > unbounded.sh <<'EOF'
#!/bin/sh
Q=/home/learner/lab/bp/unbounded; rm -rf "$Q"; mkdir -p "$Q"
n=1
while [ "$n" -le 20 ]; do
  # No bound: every enqueue succeeds, no matter the depth.
  : > "$Q/item.$n"
  n=$((n+1))
done
depth=$(find "$Q" -type f | wc -l)
cap unbounded depth="$depth"
EOF
$ sh unbounded.sh
$ assert-evidence unbounded --where depth=20 && echo GREW_TO_20
assert-evidence ok: event=unbounded where=depth=20 matches=1
GREW_TO_20
```

Twenty items offered, twenty items held, nobody told to wait. On a real server that depth is a number
with no ceiling, and the only event that ever interrupts its growth is the out-of-memory killer.

Now the bounded queue. Capacity five. The producer offers the same twenty items, but each enqueue
first checks the depth: if the queue is full, the enqueue is refused and that refusal is the
backpressure signal the producer must act on.

```console runnable
$ cat > bounded.sh <<'EOF'
#!/bin/sh
Q=/home/learner/lab/bp/bounded; CAP=5; rm -rf "$Q"; mkdir -p "$Q"
n=1
while [ "$n" -le 20 ]; do
  depth=$(find "$Q" -type f | wc -l)
  if [ "$depth" -lt "$CAP" ]; then
    : > "$Q/item.$n"
    cap bp_enqueue ok=1
  else
    # Full: push back on the producer instead of buffering.
    cap bp_enqueue ok=0
  fi
  n=$((n+1))
done
depth=$(find "$Q" -type f | wc -l)
cap bp_final depth="$depth"
EOF
$ sh bounded.sh
```

The bound held and the producer was pushed back. Five items were accepted, fifteen were refused, and
the queue never grew past its cap:

```console runnable
$ assert-evidence bp_enqueue --where ok=1 --count 5  && echo ACCEPTED_5
assert-evidence ok: event=bp_enqueue where=ok=1 matches=5
ACCEPTED_5
$ assert-evidence bp_enqueue --where ok=0 --count 15 && echo PUSHED_BACK_15
assert-evidence ok: event=bp_enqueue where=ok=0 matches=15
PUSHED_BACK_15
$ assert-evidence bp_final  --where depth=5          && echo DEPTH_CAPPED_AT_5
assert-evidence ok: event=bp_final where=depth=5 matches=1
DEPTH_CAPPED_AT_5
```

Those fifteen refusals are the whole point. In the unbounded run they were fifteen invisible
contributions to a depth that would have kept climbing; here they are fifteen explicit signals that
reached the producer while there was still time to react. What the producer does with the signal is
the design decision -- block and wait for a slot, slow its rate, shed the item the way the last lesson
did, or propagate the pressure to its own upstream -- but it cannot do any of those things until it is
told, and the bound is what tells it.

## Backpressure and shedding are the same decision at different ends

Load shedding and backpressure answer the same problem -- a stage that cannot keep up -- from opposite
ends. Shedding is the overloaded stage dropping work that has already arrived. Backpressure is the
overloaded stage refusing to let the work arrive in the first place, by telling the producer to hold.
Backpressure is gentler and strictly better when the producer can be slowed, because an item never
produced costs nothing, while an item produced and then shed cost everything up to the point it was
dropped. But backpressure requires a producer that will listen: a cooperative stage you control, a
protocol with a flow-control window, a client that honours a 503 with a Retry-After. When the producer
cannot or will not slow down -- an open-loop firehose, a paying customer you cannot block, a UDP
sender -- you cannot push back, and shedding is what is left. Real systems use both: backpressure as
far up the chain as the producers cooperate, and shedding at the edge where they do not.

## Assert on the capture, not on the race

If a live consumer were draining the queue while the producer filled it, the exact depth at any instant
would depend on the interleaving of two processes and no check could pin it. So the experiment removes
the race on purpose: the consumer is paused for the burst, which is the worst case the bound must
survive, and each enqueue decision is recorded with `cap` as it happens. The checks then assert stable
invariants over the evidence -- five accepted, fifteen pushed back, final depth exactly the cap -- which
hold regardless of timing because the numbers are facts about the bound, not about the schedule. The
task does the same.

```task
id: bp-bound-and-push-back
title: "Bound the queue and push back"
goal: |
  Work in `/home/learner/lab/bp/task`. A producer must offer twelve items to a queue whose consumer is
  stalled (do not run a consumer). Build two runs and record each with `cap`.

  First, an UNBOUNDED queue: enqueue all twelve items with no limit, then capture the final depth as
  the event `ub` with field `depth=<n>`.

  Then a BOUNDED queue with capacity three: for each of twelve items, check the current depth first;
  if it is below three, enqueue the item and capture `enq ok=1`; if it is at three, refuse the item
  (this is the backpressure signal) and capture `enq ok=0`. After the twelve attempts, capture the
  final depth as `fin depth=<n>`.

  Because the consumer never drains, the unbounded depth reaches twelve, the bounded queue accepts
  exactly three and refuses the other nine, and the bounded depth never exceeds three. The decisions
  are recorded as they happen, so the checks assert the invariant over the evidence.
folder: /home/learner/lab/bp/task
setup: |
  mkdir -p /home/learner/lab/bp/task
  rm -rf /home/learner/lab/bp/task/unbounded /home/learner/lab/bp/task/bounded
  : > /tmp/evidence.jsonl
hints:
  - "A queue is a directory; an item is a file. Enqueue with `: > \"$Q/item.$n\"`; measure depth with `find \"$Q\" -type f | wc -l`."
  - "Unbounded: loop twelve times with no check, then `cap ub depth=$(find ... | wc -l)`."
  - "Bounded: capacity three. Measure depth before each enqueue; below three means `cap enq ok=1` and enqueue, at three means `cap enq ok=0` and skip."
  - "`assert-evidence enq --where ok=1 --count 3` checks exactly three were accepted; `--count 9` on ok=0 checks nine were refused."
checks:
  - name: "the unbounded queue grew to twelve"
    run: assert-evidence ub --where depth=12 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the bounded queue accepted exactly three"
    run: assert-evidence enq --where ok=1 --count 3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the bounded queue pushed back on the other nine"
    run: assert-evidence enq --where ok=0 --count 9 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the bounded depth never exceeded the cap"
    run: assert-evidence fin --where depth=3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/bp/task
  UB=/home/learner/lab/bp/task/unbounded; rm -rf "$UB"; mkdir -p "$UB"
  n=1
  while [ "$n" -le 12 ]; do : > "$UB/item.$n"; n=$((n+1)); done
  cap ub depth="$(find "$UB" -type f | wc -l)"
  BQ=/home/learner/lab/bp/task/bounded; CAP=3; rm -rf "$BQ"; mkdir -p "$BQ"
  n=1
  while [ "$n" -le 12 ]; do
    depth=$(find "$BQ" -type f | wc -l)
    if [ "$depth" -lt "$CAP" ]; then
      : > "$BQ/item.$n"
      cap enq ok=1
    else
      cap enq ok=0
    fi
    n=$((n+1))
  done
  cap fin depth="$(find "$BQ" -type f | wc -l)"
```

```console runnable
$ rm -rf /home/learner/lab/bp
```

Every producer and consumer have a queue between them, and the only choice is whether it has a bound.
Without one, the queue hides overload by swallowing it, and latency and memory climb together until the
process dies with every enqueue still reporting success. With a bound and a signal, the full queue
pushes back on the producer, the two rates lock at the speed of the slow stage, and the overload
becomes visible while there is still time to act on it. The signal has to travel the whole chain to the
real source of flow, or you have only moved the unbounded queue upstream. Backpressure slows the
producer; shedding drops what the producer sent anyway; graceful degradation, next, is what you serve
when the thing you depend on is simply gone.

```quiz
id: bp-unbounded
question: "A fast producer feeds a slow consumer through an unbounded in-memory queue under sustained overload. What is the characteristic failure?"
options:
  - text: "Latency and memory both climb without bound while every enqueue keeps succeeding, until the process is OOM-killed -- the overload was hidden, not handled"
    correct: true
  - text: "The queue rejects new items once it is full, so the producer slows down gracefully"
    correct: false
  - text: "The consumer speeds up to match the producer, so the queue stays shallow"
    correct: false
  - text: "Throughput collapses immediately because the producer blocks on the first enqueue"
    correct: false
explain: "An unbounded queue accepts everything, so under sustained overload its depth only grows. Each queued item adds to the memory footprint and to the wait time of everything behind it, so latency and memory rise together, and the first hard signal the producer gets is the crash. The danger is precisely that enqueues keep succeeding: the queue absorbs the bad news silently, so nothing upstream slows down until the process dies all at once."
```

```quiz
id: bp-two-parts
question: "Backpressure is often summarised as 'a bounded queue'. What is the second, equally necessary part?"
options:
  - text: "A signal: when the queue is full, the enqueue must block the producer or fail loudly, so the producer learns the downstream cannot keep up and can react"
    correct: true
  - text: "A larger buffer, sized so the bound is never actually reached in practice"
    correct: false
  - text: "A faster consumer thread pool that drains the queue before it fills"
    correct: false
  - text: "A timer that drops the oldest item whenever a new one arrives"
    correct: false
explain: "A bound with no signal is just a queue that silently drops or silently blocks with no feedback -- the producer still does not know to slow down. Backpressure is the bound plus the propagation: the full queue blocks the producer until a slot frees, or fails the enqueue with a clear 'full, try later'. That feedback is the pressure pushed back against the flow, and it is what locks the producer's rate to the consumer's."
```

```quiz
id: bp-end-to-end
question: "Stage B applies backpressure to stage A, but A responds by buffering the rejected work in an unbounded queue of its own. What have you achieved?"
options:
  - text: "Nothing structural: the unbounded queue has moved one hop upstream, so A now absorbs the overload and A is the process that will run out of memory"
    correct: true
  - text: "A clean fix: A's buffer smooths the burst so B never sees overload again"
    correct: false
  - text: "A doubling of total capacity, since there are now two queues instead of one"
    correct: false
  - text: "A guarantee of exactly-once delivery between A and B"
    correct: false
explain: "Backpressure only helps if the signal reaches a stage that can actually slow its input. If A answers B's pushback by buffering without limit, the overload is still being absorbed -- just in A's address space instead of B's -- and A becomes the next thing to die. The pressure has to propagate the whole way to a real source of flow: a socket you stop reading, an offset you stop advancing, a client you return 503 to. Backpressure that stops halfway is a tidier place to store the overload until the crash."
```

```quiz
id: bp-vs-shed
question: "When is backpressure preferable to load shedding, and when must you fall back to shedding instead?"
options:
  - text: "Prefer backpressure when the producer can be slowed, since work never produced costs nothing; fall back to shedding when the producer will not or cannot slow -- an open-loop firehose, a client you cannot block"
    correct: true
  - text: "Always prefer shedding, because backpressure adds latency that shedding avoids"
    correct: false
  - text: "They are interchangeable; the choice is purely stylistic"
    correct: false
  - text: "Prefer backpressure only for reads and shedding only for writes"
    correct: false
explain: "Backpressure and shedding solve the same overload from opposite ends. Backpressure stops the work being produced, which is strictly cheaper than producing it and then dropping it -- so it wins whenever the producer is cooperative and can be told to hold. But it requires a producer that listens: a flow-control window, a consumer you control, a client that honours Retry-After. Against an open-loop sender that cannot be slowed, there is nothing to push back on, and shedding at the edge is what remains. Real systems use backpressure up the cooperative part of the chain and shedding where it ends."
```
