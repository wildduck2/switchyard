---
id: backoff-and-jitter
title: "Backoff and jitter"
summary: "Retrying is necessary; retrying all at once is how a recovering dependency gets knocked straight back down. Fixed-interval retries from many clients re-synchronise into spikes, and plain exponential backoff -- delay doubling each attempt -- only moves the spikes to 1s, 2s, 4s without breaking them up, because every client computes the identical delay. Jitter is the missing ingredient: randomise each client's delay so the retries spread across the window instead of landing together. This lesson simulates twenty clients retrying a shared failure, shows the no-jitter herd collapsing into a single instant, and shows full jitter scattering the same retries across the whole window."
minutes: 28
objectives:
  - "Explain the thundering herd: why many clients retrying a shared failure re-synchronise into load spikes"
  - "Compute an exponential backoff schedule and see why, without jitter, every client still fires at the same instants"
  - "Add full jitter and show it decorrelates clients so retries spread across the backoff window"
  - "Name the common jitter strategies -- full, equal, decorrelated -- and what each trades"
  - "Capture the synchronised delays and the spread as evidence and assert the invariant on the capture"
sources:
  - title: "Amazon Builders' Library -- Timeouts, retries, and backoff with jitter"
    url: https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/
  - title: "Exponential Backoff And Jitter (AWS Architecture Blog)"
    url: https://aws.amazon.com/blogs/architecture/exponential-backoff-and-jitter/
resources:
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
    kind: guide
  - title: "Release It!, 2nd ed -- Stability Patterns"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
    kind: book
---

The previous lesson made a single retry safe. This one is about what happens when there are not one
but ten thousand clients, and they all retry at once. The safety property you need there is not about
correctness of effect; it is about not turning your own retries into the thing that keeps the system
down.

Here is the scenario, and it is extremely common. A shared dependency -- a database, an auth service,
a cache tier -- hiccups for a second or two. Every client that was talking to it at that moment gets
an error at roughly the same instant. Every one of those clients, being well-behaved, retries. So a
moment later the dependency, which is just getting back on its feet, is hit by the *entire* set of
failed requests again, all together, in a tight spike. That spike knocks it over again. Its clients
retry again. The dependency never gets a quiet moment to recover, and a one-second blip becomes a
ten-minute outage driven entirely by the retries. This synchronised wave is the **thundering herd**,
and the clients built it out of good intentions.

```mermaid
flowchart TB
  F["dependency blips<br/>(1 second)"] --> E["all N clients get an error<br/>at the same instant"]
  E --> R["all N clients retry<br/>at the same instant"]
  R --> S["spike of N requests<br/>hits the recovering node"]
  S --> F2["node falls over again"]
  F2 --> E
```

## Spacing the attempts: exponential backoff

The first fix is to stop retrying immediately and stop retrying at a fixed interval. **Exponential
backoff** waits longer after each successive failure: a base delay, then double it, then double again.

```
delay(attempt) = base * 2 ^ attempt
```

With a 100 ms base, the schedule a single client follows is a steepening staircase:

```console runnable
$ awk 'BEGIN{base=100; for(a=0;a<6;a++) printf "attempt %d: %d ms\n", a, base*2^a}'
attempt 0: 100 ms
attempt 1: 200 ms
attempt 2: 400 ms
attempt 3: 800 ms
attempt 4: 1600 ms
attempt 5: 3200 ms
```

That is good and necessary -- it caps the rate at which any one client hammers a struggling
dependency, and it gives the dependency geometrically more breathing room after each failed round. If
the problem is one client being too eager, exponential backoff alone solves it.

But the problem is not one client. It is ten thousand clients that all failed at the same instant, and
here is the trap: **every one of them computes the exact same schedule.** They all wait 100 ms, then
all wait 200 ms, then all wait 400 ms. The herd did not disperse; it just learned to stampede on a
timetable. The spikes are now at t+100ms, t+300ms, t+700ms, each one still carrying the whole
population. Backoff reduced the *frequency* of the spikes but did nothing to their *height*, because
nothing in the formula depends on *which* client is running it.

You can see the synchronisation directly. Twenty clients, all at attempt 5, all compute the identical
delay, so there is exactly one distinct value among them:

```console runnable
$ awk 'BEGIN{cap=3200; for(i=0;i<20;i++) print cap}' | sort | uniq -c
     20 3200
```

One line of output: twenty clients, one delay. That single number is a spike with all twenty requests
in it.

## Breaking up the herd: jitter

The missing ingredient is randomness. **Jitter** means each client picks a random delay rather than
the deterministic one, so two clients that failed at the same instant retry at *different* instants.
The variant that spreads most aggressively, called **full jitter** in the AWS taxonomy, draws the
delay uniformly between zero and the backoff ceiling:

```
delay(attempt) = random_between(0, base * 2 ^ attempt)
```

Now the backoff value is a *ceiling* on the wait, not the wait itself, and twenty clients at attempt 5
scatter across the whole zero-to-3200 ms window instead of piling onto 3200. Draw twenty full-jitter
delays and bucket them into 400 ms bins to see the spread:

```console runnable
$ awk 'BEGIN{srand(); for(i=0;i<20;i++) print int(rand()*3201)}' | awk '{print int($1/400)}' | sort -n | uniq -c
      4 0
      2 2
      5 4
      2 5
      2 6
      5 7
```

Instead of one bin holding all twenty, the requests land in several bins with a handful each. That is
the whole point: the same twenty retries, the same backoff ceiling, but the load is now smeared across
time rather than concentrated at one instant, and the recovering dependency sees a gentle trickle it
can absorb instead of a wall it cannot.

There are a few named strategies, and the AWS study that popularised them measured each against a
simulated server:

- **Full jitter**: `random(0, cap)`. Maximum spread, lowest peak load. The usual default.
- **Equal jitter**: `cap/2 + random(0, cap/2)`. Keeps half the backoff as a guaranteed minimum wait,
  then jitters the other half. A little less spread, but no client retries sooner than `cap/2`, which
  some people prefer so very early retries do not cluster near zero.
- **Decorrelated jitter**: `min(maxcap, random(base, prev_delay * 3))`. The next delay is derived from
  the previous one rather than from the attempt number, which breaks up correlation between clients
  even more over a long sequence of retries.

For almost everything, full jitter is the right choice and the one to reach for by default. The
precise strategy matters far less than the single fact that *there is* jitter at all -- a synchronised
retry with any randomness beats a perfectly spaced one with none.

```mermaid
stateDiagram-v2
  [*] --> Try
  Try --> Success: ok
  Try --> Backoff: fail
  Backoff --> Try: wait random(0, base*2^n)
  Success --> [*]
  note right of Backoff
    the random() is what
    decorrelates the herd;
    without it every client
    waits the identical time
  end note
```

## Assert on the schedule, not on wall-clock timing

Whether two real retries actually collide depends on scheduler timing, so the robust thing to assert
is the *schedule each client computes*, which is deterministic for the no-jitter case and bounded for
the jitter case. The task captures the twenty no-jitter delays (which must all be identical), captures
that every jittered delay stays within its ceiling, and captures which time-buckets the jittered
retries occupied -- then asserts the herd collapsed to one bucket while jitter spread across many.

```task
id: backoff-spread-the-herd
title: "Collapse the herd, then scatter it"
goal: |
  No containers here -- this is pure retry-schedule arithmetic, run on the node. Twenty clients all
  failed at the same instant and are computing the delay before their retry at attempt 5, with a base
  of 100 ms, so the exponential ceiling is 100 * 2^5 = 3200 ms.

  Show the no-jitter herd, then the full-jitter spread, and capture both as evidence.

  1. No jitter: every client computes the identical delay, 3200 ms. Capture the event `nojitter` with
     field `delay=3200` once per client, for all twenty clients.
  2. Full jitter: draw twenty delays uniformly in the range 0 to 3200 ms. Draw all twenty from a single
     random seed (seeding once per draw in a tight loop gives you the same number every time). For each
     draw that lands within 0..3200, capture the event `jitter` with field `inrange=1`.
  3. Bucket each jittered delay into 400 ms bins (bin = delay / 400). The first time a bin is hit,
     capture the event `spread` with fields `bucket=<bin>` and `present=1`, so there is exactly one
     `spread` record per distinct occupied bin.

  The invariant: the no-jitter delays are all one value (a single spike), every jittered delay respects
  its ceiling, and the jittered retries occupy several distinct buckets (the spread).
hints:
  - "Generate all twenty jittered delays in one awk run so srand() is called once: `awk 'BEGIN{srand(); for(i=0;i<20;i++) print int(rand()*3201)}' > /tmp/jit.txt`."
  - "A bare number captures cleanly: `cap nojitter delay=3200` inside a loop that runs twenty times."
  - "Track distinct buckets with marker files: `b=$((d/400)); if [ ! -e /tmp/bk_$b ]; then : > /tmp/bk_$b; cap spread bucket=$b present=1; fi`."
  - "Assert the spread with a minimum count, not an exact one: `assert-evidence spread --where present=1 --min 4`, since the exact number of occupied buckets is random."
setup: |
  : > /tmp/evidence.jsonl
  rm -f /tmp/bk_* /tmp/jit.txt
checks:
  - name: "all twenty no-jitter clients computed the identical delay (one spike)"
    run: assert-evidence nojitter --where delay=3200 --count 20 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "every jittered delay stayed within its backoff ceiling"
    run: assert-evidence jitter --where inrange=1 --count 20 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the jittered retries spread across several distinct buckets"
    run: assert-evidence spread --where present=1 --min 4 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  i=0
  while [ $i -lt 20 ]; do i=$((i+1)); cap nojitter delay=3200; done
  awk 'BEGIN{srand(); for(i=0;i<20;i++) print int(rand()*3201)}' > /tmp/jit.txt
  rm -f /tmp/bk_*
  while read d; do
    [ "$d" -ge 0 ] && [ "$d" -le 3200 ] && cap jitter inrange=1
    b=$((d/400))
    if [ ! -e /tmp/bk_$b ]; then : > /tmp/bk_$b; cap spread bucket=$b present=1; fi
  done < /tmp/jit.txt
```

Backoff without jitter is a half-fix that feels like a whole one, which is why it is such a common
mistake: the retry graph looks beautifully spaced from any single client's point of view, and the
dependency still gets stampeded on a schedule. The rule to carry: every retry gets exponential backoff
*and* jitter, together, always. The next lesson shows what the fully-stacked version of this failure
looks like -- retries that do not just synchronise but multiply through the layers of a system -- and
how a small blip becomes a load multiplier large enough to be the outage.

```quiz
id: backoff-herd
question: "Why do many clients retrying a shared dependency failure create load spikes even when each client behaves reasonably?"
options:
  - text: "They all fail at roughly the same instant, so they all retry at roughly the same instant, concentrating the whole population's requests into a narrow window that re-breaks the recovering dependency"
    correct: true
  - text: "Each client retries too many times, so the total request count grows without bound"
    correct: false
  - text: "The clients corrupt each other's connections when they retry simultaneously"
    correct: false
  - text: "Retries use more CPU than first attempts, so the dependency runs out of capacity"
    correct: false
explain: "The spike comes from synchronisation, not from any single client being greedy. A shared failure delivers errors to the whole client population at the same moment, so their retries line up into a wave. The dependency, just recovering, is hit by that whole wave at once and falls over again, and the cycle repeats. The problem is the timing correlation between clients, which is exactly what jitter removes."
```

```quiz
id: backoff-plain-exponential
question: "A team adds exponential backoff but no jitter. Clients still cause synchronised spikes. Why?"
options:
  - text: "Every client computes the identical delay from the same formula, so backoff moves the spikes to 1s, 2s, 4s but keeps the whole population landing together at each one"
    correct: true
  - text: "Exponential backoff increases the delay too slowly to matter at scale"
    correct: false
  - text: "The clients' clocks drift, which re-synchronises them over time"
    correct: false
  - text: "Backoff only applies to the first retry, so later retries are immediate"
    correct: false
explain: "The backoff formula depends only on the attempt number, not on which client is running it, so all clients that failed together wait the same 100 ms, then the same 200 ms, then the same 400 ms. The spikes are spaced further apart in time but each one still carries the entire herd. Backoff controls how often a spike happens; only jitter controls whether the requests within a round are spread out or piled up."
```

```quiz
id: backoff-full-jitter
question: "What does full jitter -- delay = random(0, base * 2^attempt) -- change about the retry schedule?"
options:
  - text: "The backoff value becomes a ceiling rather than the wait itself, so clients that failed together pick different random waits and scatter their retries across the whole window"
    correct: true
  - text: "It makes every client wait exactly half the backoff, halving the peak load"
    correct: false
  - text: "It removes backoff entirely and retries at a constant random interval"
    correct: false
  - text: "It increases the delay so retries are so rare that spikes cannot form"
    correct: false
explain: "Full jitter reinterprets the exponential value as the maximum of a uniform random draw, so instead of all clients waiting exactly the ceiling, each waits somewhere between zero and the ceiling. Two clients that failed at the same instant now retry at different instants, spreading the load across the backoff window and flattening the spike. The growth of the window with each attempt is retained; what is added is decorrelation between clients."
```

```quiz
id: backoff-which-jitter
question: "Between full, equal, and decorrelated jitter, how should you choose for a typical client?"
options:
  - text: "Default to full jitter; the presence of any jitter matters far more than which variant, and full jitter gives the widest spread and lowest peak for most cases"
    correct: true
  - text: "Always use decorrelated jitter, because it is the only one that prevents synchronisation"
    correct: false
  - text: "Use equal jitter everywhere, because a guaranteed minimum wait is always required"
    correct: false
  - text: "Avoid jitter on fast dependencies, where deterministic backoff is more predictable"
    correct: false
explain: "All three strategies decorrelate clients and all three beat no jitter; the AWS study found full jitter gives the lowest peak load and competitive total work for most workloads, which is why it is the sensible default. Equal jitter keeps a guaranteed minimum wait (cap/2) if you specifically want that, and decorrelated jitter derives each delay from the previous one to spread long retry sequences. The important decision is to jitter at all -- a deterministic schedule, however cleverly spaced, keeps the herd synchronised."
```
</content>
