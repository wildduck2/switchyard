---
id: the-429-check
title: "The 429 check"
summary: "A rate limiter is only as good as its behaviour under the load it exists to stop, so the last step is to drive real traffic past the limit and prove what comes back. This lesson wires the shared Redis counter into a limiter that returns HTTP 429 once the window is full, drives a known number of requests at it from two containers at once, and captures every response code as it happens. Then it asserts the invariant that makes a limiter correct: with the window fixed and the limit set, exactly the limit's worth of requests get 200 and every one past it gets 429, no matter which container sent it or in what order."
minutes: 30
objectives:
  - "Explain what HTTP 429 means and why a limiter returns it rather than dropping or queuing silently"
  - "Wire the shared Redis counter into an allow-or-429 decision over a fixed window"
  - "Drive a known load past the limit from two containers against one shared counter"
  - "Capture every response code as evidence and assert the 200/429 split as an invariant"
  - "Say why the count of 429s is a sound thing to grade on while the timing of them is not"
sources:
  - title: "Release It! 2nd ed -- Stability Patterns"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
  - title: "RFC 6585 -- Additional HTTP Status Codes (429 Too Many Requests)"
    url: https://www.rfc-editor.org/rfc/rfc6585
resources:
  - title: "MDN -- 429 Too Many Requests"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Status/429
    kind: reference
    note: "What 429 means to a client and the Retry-After header that tells it when to come back."
---

A rate limiter that has never been driven past its limit is a hypothesis, not a defence. The whole
point of the thing is its behaviour when the load exceeds what you allow, and that is exactly the
behaviour you cannot see in normal running, because normal running is under the limit by definition.
So the last step in building a limiter is always the same: generate more load than it permits, on
purpose, and prove that the requests past the line get turned away and the ones under it get served.

When a limiter turns a request away it does not drop it silently and it does not hang it in a queue
forever. It returns a specific, standard answer: **HTTP 429, Too Many Requests**. The 429 is a
promise to the caller -- *I am refusing this on purpose, you are over your rate, this is not a crash
and not a bug, slow down and come back*. A good limiter pairs it with a `Retry-After` header saying
when the window resets, so a well-behaved client knows exactly how long to wait rather than hammering
blindly. The code matters because it is unambiguous: a 500 would tell the client the server broke and
invite a retry storm, a 200 would be a lie, and a dropped connection would look like a network fault.
429 says the one true thing, which is "you, specifically, are asking too fast."

```mermaid
flowchart TB
  R["request arrives"] --> I["INCR the window counter<br/>in the shared store"]
  I --> Q{"count <= limit?"}
  Q -->|yes| OK["200 OK<br/>serve the request"]
  Q -->|no| TMR["429 Too Many Requests<br/>+ Retry-After"]
```

## The limiter decision, wired to a status code

The previous lesson established the one correct primitive: an atomic `INCR` on a counter in a store
every instance shares. Turning that into an HTTP limiter is a short step. Each request increments the
window's counter and reads back the new value; if the value is within the limit the handler serves the
request and returns 200; if it is over, the handler returns 429 and does no work. A real service puts
an `EXPIRE` on the key so the window rolls over -- a fixed window of so many requests per second -- but
for a test we want the window to stay still so the arithmetic is exact, so we hold the window open and
drive a fixed number of requests through it.

Stand up a Redis and two client containers that will play the role of load generators hitting the same
shared counter. They run `redis:7-alpine` for `redis-cli`; the limiter decision is the `INCR`-and-check
your service handler would run.

```console runnable
$ docker network create load
fcab936afa3ce8665cd172d8113ca412ae41d75cb71056246d42e383edb54198
$ docker run -d --name redis  --network load redis:7-alpine
9bf1bf19427d9380139eb2c522cf2731aa11eb633aa76665344f7798360e7e7f
$ docker run -d --name gen1   --network load redis:7-alpine tail -f /dev/null
a1c4b2c898749ef7f38fde182bf5b291b5699dce1849417bd62add5fc4b83922
$ docker run -d --name gen2   --network load redis:7-alpine tail -f /dev/null
ff57b78f0d0c4da18475c9729f19c32705357d3a379f94714e0a3e3be44b53bc
```

Wait for Redis, and start the window clean:

```console runnable
$ wait-for --timeout 30 -- docker exec gen1 redis-cli -h redis PING
$ docker exec gen1 redis-cli -h redis DEL window
0
```

## Drive it past the line

Set the limit to ten and drive twenty-five requests at it, alternating between the two generators so
the load genuinely arrives from two places against one shared counter. Each request does the limiter's
job -- `INCR window`, compare the returned value with the limit -- and records the status code it would
return:

```console runnable
$ for i in $(seq 1 25); do \
    if [ $((i % 2)) -eq 1 ]; then gen=gen1; else gen=gen2; fi; \
    n=$(docker exec "$gen" redis-cli -h redis INCR window); \
    if [ "$n" -le 10 ]; then code=200; else code=429; fi; \
    echo "req $i via $gen -> $code"; \
  done
req 1 via gen1 -> 200
req 2 via gen2 -> 200
req 3 via gen1 -> 200
req 4 via gen2 -> 200
req 5 via gen1 -> 200
req 6 via gen2 -> 200
req 7 via gen1 -> 200
req 8 via gen2 -> 200
req 9 via gen1 -> 200
req 10 via gen2 -> 200
req 11 via gen1 -> 429
req 12 via gen2 -> 429
req 13 via gen1 -> 429
req 14 via gen2 -> 429
req 15 via gen1 -> 429
req 16 via gen2 -> 429
req 17 via gen1 -> 429
req 18 via gen2 -> 429
req 19 via gen1 -> 429
req 20 via gen2 -> 429
req 21 via gen1 -> 429
req 22 via gen2 -> 429
req 23 via gen1 -> 429
req 24 via gen2 -> 429
req 25 via gen1 -> 429
```

The shape is the thing to see, and it does not depend on timing because the counter is atomic and the
window is held open: the first ten requests to reach Redis, whichever generator sent them, get back
values one through ten and are served with 200; the eleventh through twenty-fifth get back eleven
through twenty-five and are refused with 429. Ten served, fifteen refused, out of twenty-five, every
run. Confirm the counter counted them all -- twenty-five increments, none lost, which is the atomic
primitive from the last lesson doing its job under real concurrency:

```console runnable
$ docker exec gen1 redis-cli -h redis GET window
25
```

## Why the count, and not the clock

You could try to grade this by timing -- how fast the 429s came back, how long the whole run took --
and it would be the wrong thing to measure, because those numbers move with the box, the container
scheduler, and the moment. What does not move is the split: with the window fixed at a limit of ten,
exactly ten requests are served and exactly fifteen are refused, regardless of which generator won each
race to Redis or in what order the responses came back. That split is the invariant the limiter
guarantees, and an invariant is the only sound thing to assert on.

So each request captures its own response code as evidence as it is decided, and the check asserts the
split over the recorded codes rather than re-reading a live counter or timing a live run. The evidence
is a stable record of what happened; the counts over it are the same every run even though the exact
interleaving never is.

```mermaid
sequenceDiagram
  participant G1 as gen1
  participant G2 as gen2
  participant R as Redis (window)
  participant E as evidence
  G1->>R: INCR -> 1..10 region
  R-->>G1: value within limit
  G1->>E: cap req code=200
  G2->>R: INCR -> past 10
  R-->>G2: value over limit
  G2->>E: cap req code=429
  Note over E: 10 x code=200, 15 x code=429 (invariant)
```

## The practice: drive, capture, assert

```task
id: xr-429-count
title: "Drive load past the limit and count the 429s"
goal: |
  The setup has built a docker network `load` with a Redis service `redis` and two load generators
  `gen1` and `gen2`, all on `redis:7-alpine`. The evidence file `/tmp/evidence.jsonl` has been
  truncated and the counter key `window` deleted so the window starts empty.

  The limit is 10 requests for this window, and you will drive 25 requests at it from the two
  generators combined. Each request is the limiter's own decision: increment the shared window counter
  atomically and turn the result into a status code.

  1. Loop 25 times. On each iteration pick a generator -- alternate `gen1` and `gen2` so the load
     arrives from both against the one counter.
  2. For the request, run `redis-cli -h redis INCR window` on the chosen generator and read the
     returned value. If the value is less than or equal to the limit of 10, the request is served, so
     capture `req code=200`; otherwise it is refused, so capture `req code=429`.

  The outcome of each request is order-dependent, so capture every code with `cap` and let the checks
  assert the split over the evidence, not over a live counter.
folder: /home/learner/lab/resilience/load
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f redis gen1 gen2 >/dev/null 2>&1 || true
  docker network rm load >/dev/null 2>&1 || true
  docker network create load >/dev/null
  docker run -d --name redis --network load redis:7-alpine >/dev/null
  docker run -d --name gen1 --network load redis:7-alpine tail -f /dev/null >/dev/null
  docker run -d --name gen2 --network load redis:7-alpine tail -f /dev/null >/dev/null
  mkdir -p /home/learner/lab/resilience/load
  wait-for --timeout 30 -- docker exec gen1 redis-cli -h redis PING
  docker exec gen1 redis-cli -h redis DEL window >/dev/null
hints:
  - "Pick the generator with the loop index: `if [ $((i % 2)) -eq 1 ]; then gen=gen1; else gen=gen2; fi`."
  - "INCR returns the new value on stdout: `n=$(docker exec \"$gen\" redis-cli -h redis INCR window)`."
  - "Decide the code in the shell: `if [ \"$n\" -le 10 ]; then cap req code=200; else cap req code=429; fi`."
  - "With the window held open, the first 10 increments land within the limit and the remaining 15 go over, so the split is fixed at 10 and 15."
checks:
  - name: "Exactly 10 requests were served with 200 -- the limit's worth"
    run: assert-evidence req --where code=200 --count 10 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "Exactly 15 requests were refused with 429 -- everything past the limit"
    run: assert-evidence req --where code=429 --count 15 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "All 25 requests were accounted for"
    run: assert-evidence req --count 25 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The shared counter counted every request -- 25 atomic increments, none lost"
    run: docker exec gen1 redis-cli -h redis GET window
    expect: "25"
    within: 15
solution: |
  for i in $(seq 1 25); do
    if [ $((i % 2)) -eq 1 ]; then gen=gen1; else gen=gen2; fi
    n=$(docker exec "$gen" redis-cli -h redis INCR window)
    if [ "$n" -le 10 ]; then cap req code=200; else cap req code=429; fi
  done
```

Clean up:

```console runnable
$ docker rm -f redis gen1 gen2
redis
gen1
gen2
$ docker network rm load
load
```

That closes the module. You built a token bucket and a leaky bucket in Rust and saw that they agree on
who gets in and differ on what the server behind them sees; you moved the counter into a shared store
and learned that the move costs you a race the single process never had, which an atomic increment
pays off; and here you drove the shared limiter past its line and proved, on captured evidence, that it
returns exactly the limit's worth of 200s and a 429 for everything over. A rate limiter is a small
thing -- a counter, a comparison, and the honesty to say no cheaply -- and it is one of the few pieces
that stands between a healthy service and the overload that takes it down. The rest of this part is
about what happens when, despite the limiter, the overload arrives anyway.

```quiz
id: tfn-why-429
question: "Why does a rate limiter return HTTP 429 for a request over the limit, rather than a 500, a 200, or a dropped connection?"
options:
  - text: "429 unambiguously says the client is being refused on purpose for exceeding its rate -- not a server failure, not a success, not a network fault -- so a well-behaved client backs off (often guided by Retry-After) instead of retrying into the overload"
    correct: true
  - text: "429 is faster for the server to send than the other codes, which reduces load"
    correct: false
  - text: "500 and 200 are not valid responses to a rate-limited request, so 429 is the only legal choice"
    correct: false
  - text: "429 causes the client's browser to automatically wait, with no cooperation needed from the client"
    correct: false
explain: "The status code is a contract. A 500 says the server broke, which invites an immediate retry and can turn a rate limit into a retry storm. A 200 is simply false -- the request was not served. A dropped connection looks like a network fault and is retried blindly. 429 says exactly one thing: you are over your rate, this refusal is deliberate, come back later -- and with a Retry-After header it tells the client precisely when. That clarity is what lets clients respond correctly instead of making the overload worse."
```

```quiz
id: tfn-split
question: "The lab drives 25 requests at a limiter with a fixed window and a limit of 10, from two generators at once, and asserts exactly 10 got 200 and 15 got 429. Why is that split the same on every run despite the two generators racing?"
options:
  - text: "The counter is incremented atomically and the window is held open, so whichever request reaches Redis first gets the next value; the first 10 to arrive land within the limit and the other 15 go over, regardless of which generator sent them or in what order"
    correct: true
  - text: "The load balancer assigns exactly 5 of the first 10 slots to each generator, forcing an even split"
    correct: false
  - text: "Redis rejects the 11th through 25th requests itself, so they never reach the limiter"
    correct: false
  - text: "The split is not actually stable; the test tolerates any count between 8 and 12 for the 200s"
    correct: false
explain: "Atomic INCR serialises the 25 increments into a single order -- values 1 through 25 -- no matter how the two generators interleave. The window is held open, so the limit stays at 10 for the whole run. The ten requests that get values 1 through 10 are within the limit and served; the fifteen that get 11 through 25 are over and refused. Which generator wins each race affects the labels on the requests, not the counts, so the 10/15 split is invariant. That is exactly why the check asserts the counts and not the timing or the per-generator breakdown."
```

```quiz
id: tfn-capture
question: "Why capture each response code with `cap` and assert the counts with `assert-evidence`, instead of having the check read the live Redis counter and time the run?"
options:
  - text: "The per-request outcome is transient and order-dependent and the timing varies with the box, so a live read would race a counter that has moved on and timing would grade an accident; capturing each code gives a stable record whose counts are the invariant"
    correct: true
  - text: "assert-evidence is the only tool permitted to read response codes in the sandbox"
    correct: false
  - text: "Reading the live counter would reset it, losing the result"
    correct: false
  - text: "Timing is more accurate than counting, so it is deliberately avoided to make the test harder"
    correct: false
explain: "By the time a check ran, the live counter would already show 25 and tell you nothing about how the 25 requests were split. The split happened per request, as each one was decided, so that is the moment to record it -- one code per line in the evidence file. The counts over that record are the invariant the limiter guarantees and are identical every run, while the timing and the exact interleaving are accidents of the moment. Asserting the stable counts over the capture, never a value read from the live race, is the methodology the whole course uses for transient behaviour."
```
