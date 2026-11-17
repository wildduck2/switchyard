---
id: distributed-rate-limiting
title: "Distributed rate limiting"
summary: "A token bucket in one process limits that one process. Run ten copies of your service behind a load balancer and each one has its own bucket, so the limit a caller actually faces is ten times the one you set. Fixing that means moving the counter out of the process and into a store every instance shares, and the obvious way to do it -- read the count, add one, write it back -- has a race that lets two instances both think they were under the limit at the same instant. This lesson reproduces that race deterministically against a real Redis, then replaces the read-modify-write with a single atomic INCR that cannot be interleaved, and captures each decision as evidence to assert the limit held."
minutes: 34
objectives:
  - "Explain why a per-process limiter multiplies the real limit by the number of instances"
  - "Move the counter into a shared store so all instances count against one limit"
  - "Reproduce the read-modify-write race where two instances both pass a limit of one"
  - "Replace the race with an atomic INCR that serialises the increment in the store"
  - "Capture each instance's decision and assert on the evidence that the shared limit held"
sources:
  - title: "Release It! 2nd ed -- Stability Patterns"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
  - title: "Redis INCR"
    url: https://redis.io/docs/latest/commands/incr/
resources:
  - title: "How to use Redis for rate limiting"
    url: https://redis.io/glossary/rate-limiting/
    kind: reference
    note: "The fixed-window and sliding-window counter patterns built on INCR and EXPIRE, the shared-store limiter this lesson uses."
---

Everything built so far limits one process. The token bucket in the first lesson keeps its tokens in
a field on a struct, which means it keeps them in the memory of exactly one running program. That is
fine when there is one program. Real services do not run as one program -- they run as a fleet of
identical instances behind a load balancer, precisely so that no single instance is a bottleneck or a
single point of failure. And the moment there are two instances, a per-process limiter is wrong.

Suppose you set the limit to a hundred requests a second and run ten instances. The load balancer
spreads a caller's requests across all ten, so each instance sees about ten requests a second, each
instance's bucket says "well under my limit of a hundred," and the caller sails through at a thousand
requests a second -- ten times the limit you thought you set. Nobody broke a rule. Each limiter did
its job perfectly against the only state it could see, which was its own. The limit was global and the
enforcement was local, and that mismatch is the whole problem.

```mermaid
flowchart TB
  C["caller: 1000 req/s"] --> LB[load balancer]
  LB --> I1["instance 1<br/>bucket: 100/s, sees 100 -> ok"]
  LB --> I2["instance 2<br/>bucket: 100/s, sees 100 -> ok"]
  LB --> I3["instance ...<br/>bucket: 100/s, sees 100 -> ok"]
  I1 --> X["all pass<br/>real limit = 10 x 100 = 1000/s"]
  I2 --> X
  I3 --> X
```

## Move the counter where everyone can see it

The fix is to stop keeping the count in each process and keep it in one place all the instances share
-- a small, fast data store every instance can reach. Redis is the usual choice, because the whole
decision is one round trip to a store that holds a number in memory, and the limiter is on the hot
path of every request so it has to be cheap. The count lives under a key; each instance, on each
request, updates that one shared count and reads back whether it is over the limit. Now the limit is
enforced against the global number, not ten private ones.

Stand up a Redis and two instances of a "service" on a network of their own. The instances run the
`redis:7-alpine` image so they carry `redis-cli`; in a real system these would be your service talking
to Redis over a client library, but the commands are the same.

```console runnable
$ docker network create rlnet
b058d2fa5e76318aa3437ada4006491898f4f67e7bd26d7b465727fddab00a27
$ docker run -d --name redis --network rlnet redis:7-alpine
Unable to find image 'redis:7-alpine' locally
7-alpine: Pulling from library/redis
16cda2556898: Pull complete
54abef31ddd9: Pull complete
e8978eba2bb2: Pull complete
fb602ba0b128: Pull complete
fea5b91588ca: Pull complete
4f4fb700ef54: Pull complete
8fe75981dbac: Pull complete
4704a97c8705: Download complete
a99ab7f50347: Download complete
Digest: sha256:7f7d30b7fdd09467bac58198a1f166dd69789d348d4fe859cccb20e0cf287fbe
Status: Downloaded newer image for redis:7-alpine
a326fe403a6e2d3d9d0472d0f1c04cc1c27d49f36dfddd82f6dc04d4ebfc32f9
$ docker run -d --name inst1 --network rlnet redis:7-alpine tail -f /dev/null
99d15b16c1cf6aceb60740beb563c32fd8e12f68a0123de3c2ea90b1f3593564
$ docker run -d --name inst2 --network rlnet redis:7-alpine tail -f /dev/null
5f5f413d8eb56491037039e80c3ac6e28e6ce6116b418ae570ce835e3b29e3ed
```

Wait for Redis to answer before leaning on it -- do not sleep and hope:

```console runnable
$ wait-for --timeout 30 -- docker exec inst1 redis-cli -h redis PING
```

## The obvious way, and why it races

The natural way to enforce a limit with a shared counter is the one everybody writes first: read the
current count, check it against the limit, add one, write it back. In Redis commands that is `GET` the
key, compare, then `SET` it to the value plus one. Read it out loud and it sounds airtight. It is not,
and the reason is that it is three operations with gaps between them, and in those gaps another
instance is doing the same three operations.

Set the limit to one and walk two instances through the read-modify-write by hand, interleaved the way
the network would interleave them if both requests arrived at once. Start the counter at zero:

```console runnable
$ docker exec inst1 redis-cli -h redis SET count 0
OK
```

Instance 1 reads the count. It sees zero, which is under the limit of one, so instance 1 has decided
it may proceed:

```console runnable
$ docker exec inst1 redis-cli -h redis GET count
0
```

Now -- before instance 1 has written anything back -- instance 2 reads the count. It also sees zero,
also under the limit, so instance 2 also decides it may proceed:

```console runnable
$ docker exec inst2 redis-cli -h redis GET count
0
```

Both instances now believe they are the one request allowed under a limit of one. They each write
their increment back -- instance 1 sets the count to one, then instance 2 sets it to one as well,
because instance 2 also read zero and added one:

```console runnable
$ docker exec inst1 redis-cli -h redis SET count 1
OK
$ docker exec inst2 redis-cli -h redis SET count 1
OK
```

The final count is one, which looks correct, and it is a lie: two requests were allowed under a limit
of one, and the counter says one because the second write clobbered the first. This is a lost update,
the same race the transactions part named, and it is not a Redis flaw -- it is inherent in splitting a
decision across a read and a later write with no coordination between them. A shared counter updated
by read-modify-write enforces nothing under concurrency.

```mermaid
sequenceDiagram
  participant I1 as instance 1
  participant R as Redis (count)
  participant I2 as instance 2
  I1->>R: GET count -> 0 (under limit, proceed)
  I2->>R: GET count -> 0 (under limit, proceed)
  Note over I1,I2: both decided yes on the same value
  I1->>R: SET count 1
  I2->>R: SET count 1
  Note over R: count = 1, but two requests were allowed
```

## The fix is one atomic step

The race exists because the read and the write are separate. Close the gap and it vanishes. Redis's
`INCR` reads, adds one, and writes back as a single indivisible operation that the server runs to
completion before it starts the next command -- Redis executes commands one at a time, so two `INCR`s
can never interleave. Crucially, `INCR` *returns the new value*, so each instance learns its own place
in line from the same atomic step that advanced the count. The instance that gets back a value within
the limit is allowed; the one that gets back a value over it is refused.

Reset and run the same two instances through `INCR` instead, limit still one:

```console runnable
$ docker exec inst1 redis-cli -h redis SET count 0
OK
$ docker exec inst1 redis-cli -h redis INCR count
1
```

Instance 1's `INCR` returned one, which is within the limit, so instance 1 is allowed. Now instance 2:

```console runnable
$ docker exec inst2 redis-cli -h redis INCR count
2
```

Instance 2's `INCR` returned two, which is over the limit of one, so instance 2 is refused. There was
no window to interleave: even if both `INCR`s arrived at the same instant, Redis would run one fully
and then the other, so exactly one of them gets the value one and the other gets two. The atomic
read-modify-write in the store is what turns a shared number into a correct shared limit. A real
limiter adds `EXPIRE` on the key so the window resets -- `INCR` then `EXPIRE` for a fixed window of
requests per second -- but the heart of it is that the increment and the read are one step, not two.

```console runnable
$ docker exec inst1 redis-cli -h redis DEL count
1
```

## Assert on the capture, not the live counter

Whether a given instance's `INCR` happens to return the lower or the higher value depends on which one
the network delivered to Redis first, and that order is not something to grade on -- what matters is the
invariant: under a limit of one, across both instances, exactly one request is allowed and exactly one
is refused, whichever instance ends up on which side. So each instance captures its own decision as
evidence as it makes it, and the check asserts the invariant over the record rather than re-reading a
live counter that has already moved on.

The task runs both instances through `INCR` against a shared limit and, for each, captures whether it
was allowed. Then it asserts that the shared limit held: exactly one allowed, exactly one refused, out
of the two attempts.

```task
id: xr-shared-limit
title: "Hold one limit across two instances"
goal: |
  The setup has built a docker network `rlnet` with a Redis service `redis` and two service instances
  `inst1` and `inst2`, all on the `redis:7-alpine` image so they carry `redis-cli`. The evidence file
  `/tmp/evidence.jsonl` has been truncated and the counter key `count` has been deleted so the window
  starts empty.

  The shared limit is 1: across both instances combined, only one request may be allowed. Enforce it
  with the atomic increment, not a read-modify-write.

  1. From `inst1`, run `redis-cli -h redis INCR count` and read the returned value. If it is less than
     or equal to the limit of 1, the request is allowed, so capture `decided who=inst1 allowed=1`;
     otherwise capture `decided who=inst1 allowed=0`.
  2. From `inst2`, do the same: `INCR count`, and capture `decided who=inst2` with `allowed=1` if the
     returned value is within the limit, `allowed=0` if it is over.

  Each instance's decision is transient and order-dependent, so capture it with `cap` rather than
  leaving the checks to re-read the live counter.
folder: /home/learner/lab/resilience/rl
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f redis inst1 inst2 >/dev/null 2>&1 || true
  docker network rm rlnet >/dev/null 2>&1 || true
  docker network create rlnet >/dev/null
  docker run -d --name redis --network rlnet redis:7-alpine >/dev/null
  docker run -d --name inst1 --network rlnet redis:7-alpine tail -f /dev/null >/dev/null
  docker run -d --name inst2 --network rlnet redis:7-alpine tail -f /dev/null >/dev/null
  mkdir -p /home/learner/lab/resilience/rl
  wait-for --timeout 30 -- docker exec inst1 redis-cli -h redis PING
  docker exec inst1 redis-cli -h redis DEL count >/dev/null
hints:
  - "INCR returns the new value on stdout, so `n=$(docker exec inst1 redis-cli -h redis INCR count)` captures it."
  - "Compare with the limit in the shell: `if [ \"$n\" -le 1 ]; then cap decided who=inst1 allowed=1; else cap decided who=inst1 allowed=0; fi`."
  - "Do not GET then SET -- that is the race. One INCR per instance is the whole enforcement."
  - "`assert-evidence decided --where allowed=1 --count 1` is the invariant: exactly one of the two attempts was allowed."
checks:
  - name: "Exactly one request was allowed under the shared limit of 1"
    run: assert-evidence decided --where allowed=1 --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "Exactly one request was refused"
    run: assert-evidence decided --where allowed=0 --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "Both instances recorded a decision"
    run: assert-evidence decided --count 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The shared counter ended at 2 -- both increments were serialised, none lost"
    run: docker exec inst1 redis-cli -h redis GET count
    expect: "2"
    within: 15
solution: |
  n1=$(docker exec inst1 redis-cli -h redis INCR count)
  if [ "$n1" -le 1 ]; then cap decided who=inst1 allowed=1; else cap decided who=inst1 allowed=0; fi
  n2=$(docker exec inst2 redis-cli -h redis INCR count)
  if [ "$n2" -le 1 ]; then cap decided who=inst2 allowed=1; else cap decided who=inst2 allowed=0; fi
```

Clean up the containers and the network:

```console runnable
$ docker rm -f redis inst1 inst2
redis
inst1
inst2
$ docker network rm rlnet
rlnet
```

A distributed rate limiter is a local algorithm with its counter moved into a shared store, and the
only genuinely hard part is that the move introduces concurrency the single-process version never had.
Read-modify-write loses updates and under-counts, so two instances can both pass a limit meant for one;
an atomic `INCR` serialises the increment in the store and hands each instance its own position in a
single step, which is what makes the shared limit real. The last lesson puts this under actual load --
many requests across containers, driven hard past the limit -- and asserts the number that gets a 429.

```quiz
id: dr-per-process
question: "You set a token-bucket limit of 100 req/s and deploy 10 identical instances behind a load balancer, each with its own in-process bucket. What limit does a caller actually face?"
options:
  - text: "About 1000 req/s, because each instance enforces 100 against only the traffic it sees, and the load balancer spreads the caller across all 10"
    correct: true
  - text: "100 req/s, because the instances are identical and share the same configured limit"
    correct: false
  - text: "10 req/s, because the limit is divided evenly among the instances"
    correct: false
  - text: "It is undefined, because load balancers do not distribute requests predictably"
    correct: false
explain: "Each instance's bucket counts only the requests routed to that instance, and it has no idea the other nine exist. The load balancer spreads the caller's 1000 req/s to roughly 100 per instance, every instance sees itself comfortably at its limit, and all 1000 are allowed. The configured number is a per-instance limit, and the real global limit is that number times the instance count. Making the limit mean what you set requires the count to live somewhere all instances share, not in each process."
```

```quiz
id: dr-race
question: "Two instances enforce a shared limit of 1 using GET count, check against the limit, then SET count to value+1. Both requests arrive at the same instant. What goes wrong?"
options:
  - text: "Both GET the same value (0), both see it under the limit and decide to proceed, and both SET 1 -- so two requests are allowed under a limit of 1 and one increment is lost to the clobbering write"
    correct: true
  - text: "Nothing: Redis locks the key between the GET and the SET, so the second instance waits"
    correct: false
  - text: "The second SET fails with an error because the key already exists"
    correct: false
  - text: "Both requests are refused, because the limit of 1 is too low for two instances"
    correct: false
explain: "The decision is split across a read and a later write with a gap between them, and in that gap the other instance reads the same stale value. Both see 0, both judge themselves under the limit, both proceed, and both write 1 -- the second write overwrites the first rather than adding to it, so the counter ends at 1 while two requests were actually allowed. This is a lost update, and it is inherent in read-modify-write under concurrency, not specific to Redis. Any shared counter updated this way enforces nothing when more than one updater runs at once."
```

```quiz
id: dr-incr
question: "Why does replacing GET-check-SET with a single INCR that returns the new value fix the race?"
options:
  - text: "INCR reads, adds one and writes back as one indivisible operation, and Redis runs commands one at a time, so two INCRs cannot interleave -- each gets a distinct returned value, and the instance learns its position in the same atomic step that advanced the count"
    correct: true
  - text: "INCR is faster than GET and SET, so the second instance's request has already finished before the first begins"
    correct: false
  - text: "INCR refuses to run if another client is mid-increment, returning an error the instance retries"
    correct: false
  - text: "INCR does not actually fix it; you still need an external lock around the call"
    correct: false
explain: "The race came from the gap between reading and writing. INCR removes the gap: the increment and the read of the new value are a single atomic step the server completes before running any other command. Because Redis executes commands serially, two concurrent INCRs are ordered -- one returns 1, the other returns 2 -- and each instance decides from the value its own INCR returned. There is no stale read to act on and no write to clobber, so the count is exact and the limit holds. Moving the atomicity into the store is the point; an external lock would work too but adds a round trip the single INCR already includes."
```
