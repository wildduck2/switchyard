---
id: cache-and-rate-limit
title: "Cache and rate limit"
summary: "The budget said reads outnumber writes a hundred to one and arrive at a rate no single store node can serve, so a cache sits in front of the shards and a rate limiter guards the write path. This lesson puts both in the request path for real and then does the thing that matters: it measures the load each one removes. A repeated read workload goes through a cache-aside layer and you prove on captured evidence that the backend was touched once per distinct code and never again while it was cached; a burst of writes goes through a fixed-window limiter and you prove exactly the limit's worth got through and the rest got 429. Numbers, not adjectives."
minutes: 34
objectives:
  - "Put a cache-aside layer in front of the sharded store and serve reads from it on a hit"
  - "Measure the backend load the cache removes: one backend read per distinct code, the rest served from cache"
  - "Put a fixed-window rate limiter on the write path and return 429 past the limit"
  - "Measure the write load the limiter removes: exactly the limit is served, everything over is refused"
  - "Capture each read source and each write code as evidence and assert the split as an invariant"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Caching and Derived Data"
    url: https://dataintensive.net/
  - title: "System Design Interview, vol 2 -- Design a Rate Limiter"
    url: https://bytebytego.com/
resources:
  - title: "RFC 6585 -- 429 Too Many Requests"
    url: https://www.rfc-editor.org/rfc/rfc6585
    kind: spec
  - title: "Redis commands -- INCR"
    url: https://redis.io/docs/latest/commands/incr/
    kind: reference
---

Two numbers from the design drive this lesson. The first is the read-to-write ratio: a hundred reads
for every write, at roughly 115,000 reads a second, which is far past what one store node serves. The
fix is a cache that holds the hot codes, so the overwhelming majority of reads never reach a shard at
all. The second number is that the write path mints a code from a shared ID space, so an abusive
client can burn that space and your write capacity in a tight loop; the fix is a rate limiter that
says no cheaply, with a 429, before the write does any work.

Both are standard pieces you have built elsewhere in this course. What makes this a capstone lesson is
not wiring them up -- it is *measuring* them. A cache you cannot quantify is faith; the number that
matters is how many reads it kept off the shards. A limiter you cannot quantify is a hope; the number
that matters is how many writes it refused. So you build each one and then drive a known workload
through it and count.

## Cache-aside: one backend read per distinct code

The pattern is cache-aside, the one the caching part of this course built. On a read, look in the
cache first. On a hit, you are done -- the shard is never touched. On a miss, read the owning shard,
put the value in the cache, and return it. The next read of that code is a hit. So for a workload that
reads the same codes over and over, the backend is touched exactly once per *distinct* code, and every
repeat is served from cache -- no matter the order the reads arrive in.

```mermaid
flowchart TB
  R["GET /code"] --> Q{"in cache?"}
  Q -->|hit| CH["serve from cache<br/>(shard untouched)"]
  Q -->|miss| B["read owning shard"]
  B --> F["fill cache"]
  F --> RET["serve the value"]
```

Stand up the cache, the shards, and a client, and preload twenty codes across the shards so there is
something to read:

```console runnable
$ docker network create shorten
aba71d0dcfc16fa376b29f7359e5f06708e07a8fe15b12b27294aa2882f83413
$ docker run -d --name cache --network shorten redis:7-alpine
ef0b5197c8f60c5a4486ee5012de703a52f795aa0b353f6efa9b35a3a543b83c
$ for k in 0 1 2; do docker run -d --name shard$k --network shorten redis:7-alpine; done
753f784a781f4f8058e1f223eeb042e6c1c883204de3dffd63225bace9fb0242
adcd89743c9a2e6da73958297ae35c0dc33a91ac02498948c5016d1f4feade6c
432664b0acd0b75e100025aba9d08601c9ee07e1eb310c18125966c6d2689900
$ docker run -d --name app --network shorten redis:7-alpine tail -f /dev/null
2d86286861b4383aade61ac20f4a9a69ea74cb5b27981fe35800f0439d16c8c5
$ for k in 0 1 2; do wait-for --timeout 30 -- docker exec app redis-cli -h shard$k PING; done
$ wait-for --timeout 30 -- docker exec app redis-cli -h cache PING
```

```console runnable
$ owner() { echo $(( $(printf '%s' "$1" | cksum | cut -d' ' -f1) % 3 )); }
$ for i in $(seq 0 19); do code="c$i"; k=$(owner "$code"); \
    docker exec app redis-cli -h shard$k SET "$code" "https://example.com/$i" >/dev/null; done
```

Now drive two hundred reads over those twenty codes -- each code read ten times -- through the
cache-aside layer, capturing whether each read was served from the backend or the cache:

```console runnable
$ : > /tmp/evidence.jsonl
$ for pass in $(seq 1 10); do for i in $(seq 0 19); do \
    code="c$i"; \
    if [ "$(docker exec app redis-cli -h cache EXISTS "$code")" = "1" ]; then \
      src=cache; \
    else \
      k=$(owner "$code"); \
      v=$(docker exec app redis-cli -h shard$k GET "$code"); \
      docker exec app redis-cli -h cache SET "$code" "$v" >/dev/null; \
      src=backend; \
    fi; \
    cap read code="$code" src="$src"; \
  done; done
$ assert-evidence read --count 200
assert-evidence ok: event=read matches=200
$ assert-evidence read --where src=backend --count 20
assert-evidence ok: event=read where=src=backend matches=20
$ assert-evidence read --where src=cache --count 180
assert-evidence ok: event=read where=src=cache matches=180
```

Two hundred reads, twenty of them backend and a hundred and eighty from cache. The backend count is
the number of distinct codes and nothing more, because the first read of each code filled the cache
and the other nine were hits. That is the load the cache removed: ninety percent of the reads never
reached a shard. The order the reads came in does not change the count -- whichever read touches a
code first pays the backend cost, and every later one is free -- which is exactly why the count is a
sound thing to assert and the timing is not.

## The limiter: exactly the limit gets through

The write path is guarded by a fixed-window limiter: a shared counter is incremented on every create,
and once the count passes the limit the request is refused with 429 before it mints a code. Hold the
window open and drive a known burst, and the split is exact -- the limit's worth are served, the rest
are refused.

```mermaid
sequenceDiagram
  participant C as client
  participant L as limiter (INCR window)
  participant S as shortener
  C->>L: create request
  L-->>C: count <= limit -> 200 (mint code)
  C->>L: create request (over limit)
  L-->>C: count > limit -> 429 (no code minted)
  Note over L: limit served, remainder refused
```

```console runnable
$ docker exec app redis-cli -h cache DEL window >/dev/null
$ : > /tmp/evidence.jsonl
$ for i in $(seq 1 25); do \
    n=$(docker exec app redis-cli -h cache INCR window); \
    if [ "$n" -le 10 ]; then code=200; else code=429; fi; \
    cap create http="$code"; \
  done
$ assert-evidence create --where http=200 --count 10
assert-evidence ok: event=create where=http=200 matches=10
$ assert-evidence create --where http=429 --count 15
assert-evidence ok: event=create where=http=429 matches=15
```

Ten served, fifteen refused, out of twenty-five, every run. The atomic `INCR` serialises the burst
into one order regardless of how many clients raced, so the first ten to arrive are served and
everything past the limit is turned away -- which is the fifteen writes the limiter kept off the ID
space and the store.

## The practice: measure the load the cache removes

```task
id: xcr-cache-load-removed
title: "Prove the cache touches the backend once per distinct code"
goal: |
  The setup has built a docker network `shorten` with a cache `cache`, three shards `shard0..shard2`,
  and a client `app`, and has preloaded twenty codes `c0` through `c19` across the shards. The cache
  starts empty and `/tmp/evidence.jsonl` is truncated.

  Serve a read workload through a cache-aside layer and measure the backend load it removes. Do ten
  passes over the twenty codes, 200 reads in all. For each read:

  1. If the code is in the cache (`EXISTS` returns 1), serve it from cache and capture `read src=cache`.
  2. Otherwise it is a miss: read the owning shard (`owner(code) = cksum(code) mod 3`), set the value
     into the cache, and capture `read src=backend`.

  The invariant is that the backend is touched exactly once per distinct code -- twenty times -- and
  every other read is served from the cache, whatever order the reads arrive in. Capture each read's
  source with `cap` and assert the split.
folder: /home/learner/lab/shortener/cache
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f cache shard0 shard1 shard2 app >/dev/null 2>&1 || true
  docker network rm shorten >/dev/null 2>&1 || true
  docker network create shorten >/dev/null
  docker run -d --name cache --network shorten redis:7-alpine >/dev/null
  for k in 0 1 2; do docker run -d --name shard$k --network shorten redis:7-alpine >/dev/null; done
  docker run -d --name app --network shorten redis:7-alpine tail -f /dev/null >/dev/null
  mkdir -p /home/learner/lab/shortener/cache
  for k in 0 1 2; do wait-for --timeout 30 -- docker exec app redis-cli -h shard$k PING; done
  wait-for --timeout 30 -- docker exec app redis-cli -h cache PING
  docker exec app redis-cli -h cache FLUSHALL >/dev/null
  for i in $(seq 0 19); do
    code="c$i"; k=$(( $(printf '%s' "$code" | cksum | cut -d' ' -f1) % 3 ))
    docker exec app redis-cli -h shard$k SET "$code" "https://example.com/$i" >/dev/null
  done
hints:
  - "Check the cache first: [ \"$(docker exec app redis-cli -h cache EXISTS \"$code\")\" = \"1\" ] is a hit."
  - "On a miss, owner is k=$(( $(printf '%s' \"$code\" | cksum | cut -d' ' -f1) % 3 )); GET from shard$k and SET into cache."
  - "Two nested loops -- 10 passes over codes c0..c19 -- give 200 reads; the first touch of each code is the only backend read."
  - "cap read src=cache or cap read src=backend; assert-evidence read --where src=backend --count 20 is the load-removed invariant."
checks:
  - name: "All 200 reads were served"
    run: assert-evidence read --count 200 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The backend was touched exactly once per distinct code -- 20 reads"
    run: assert-evidence read --where src=backend --count 20 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The cache served the other 180 reads -- the load it removed"
    run: assert-evidence read --where src=cache --count 180 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  owner() { echo $(( $(printf '%s' "$1" | cksum | cut -d' ' -f1) % 3 )); }
  for pass in $(seq 1 10); do
    for i in $(seq 0 19); do
      code="c$i"
      if [ "$(docker exec app redis-cli -h cache EXISTS "$code")" = "1" ]; then
        src=cache
      else
        k=$(owner "$code")
        v=$(docker exec app redis-cli -h shard$k GET "$code")
        docker exec app redis-cli -h cache SET "$code" "$v" >/dev/null
        src=backend
      fi
      cap read code="$code" src="$src"
    done
  done
```

```task
id: xcr-limit-the-writes
title: "Drive writes past the limit and count what the limiter refused"
goal: |
  The same network is up with the client `app` and a Redis at `cache` holding the limiter's window
  counter. The window key has been deleted and `/tmp/evidence.jsonl` truncated.

  The create limit is 10 requests for this window. Drive 25 create requests at it. Each request is the
  limiter's decision: `INCR window`, and if the returned value is 10 or less the create is served, so
  capture `create http=200`; otherwise it is refused before minting a code, so capture `create
  http=429`.

  With the window held open the split is fixed: exactly 10 served, exactly 15 refused. Capture each
  outcome with `cap` and assert the split -- the 15 refusals are the write load the limiter removed.
folder: /home/learner/lab/shortener/cache
setup: |
  : > /tmp/evidence.jsonl
  docker exec app redis-cli -h cache DEL window >/dev/null 2>&1 || true
hints:
  - "INCR returns the new value: n=$(docker exec app redis-cli -h cache INCR window)."
  - "Decide in the shell: if [ \"$n\" -le 10 ]; then cap create http=200; else cap create http=429; fi."
  - "The window is held open (no EXPIRE), so the first 10 increments are within the limit and the next 15 go over -- a fixed 10/15 split."
checks:
  - name: "Exactly 10 creates were served -- the limit's worth"
    run: assert-evidence create --where http=200 --count 10 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "Exactly 15 creates were refused with 429 -- the load removed"
    run: assert-evidence create --where http=429 --count 15 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "All 25 create requests were accounted for"
    run: assert-evidence create --count 25 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  for i in $(seq 1 25); do
    n=$(docker exec app redis-cli -h cache INCR window)
    if [ "$n" -le 10 ]; then cap create http=200; else cap create http=429; fi
  done
```

Clean up:

```console runnable
$ docker rm -f cache shard0 shard1 shard2 app
cache
shard0
shard1
shard2
app
$ docker network rm shorten
shorten
```

You measured both guards instead of trusting them. The cache removed ninety percent of the read load
by touching each shard once per distinct code, and the limiter removed fifteen of twenty-five writes
by refusing everything over the line. Those numbers are what an interviewer means by "the cache helps"
-- a measured fraction, not an adjective. One thing the cache and the limiter cannot do is keep the
store up when a shard dies; that is the last lesson, and it is the whole reason you sharded.

```quiz
id: crl-cache-count
question: "A workload reads 20 distinct codes 10 times each, 200 reads in all, through a cache-aside layer starting empty. How many reads reach the backend, and why is that count stable regardless of order?"
options:
  - text: "Exactly 20 -- one per distinct code. Whichever read touches a code first is the only miss; it fills the cache and every later read of that code is a hit, so the backend count equals the number of distinct codes no matter the interleaving"
    correct: true
  - text: "200, because cache-aside checks the backend on every read to stay consistent"
    correct: false
  - text: "Somewhere between 20 and 200, depending on how the reads interleave"
    correct: false
  - text: "10, because each code is read 10 times and the cache batches them"
    correct: false
explain: "Cache-aside only reads the backend on a miss, and a code can miss at most once before it is cached, so the backend is touched exactly once per distinct code -- 20 times here -- and the other 180 reads are hits. The order changes which particular read of a code pays the backend cost, never how many do, which is why the count is the invariant to assert and the timing is not. The cache removed 90% of the read load, and that fraction is the measured answer to 'does the cache help'."
```

```quiz
id: crl-write-split
question: "Writes are rate-limited to 10 per fixed window and 25 creates are driven at it with the window held open. Why is the result exactly 10 served and 15 refused on every run?"
options:
  - text: "Atomic INCR serialises the 25 requests into values 1..25 in one order however they race; the first 10 are within the limit and served, the other 15 are over and refused -- the counts do not depend on timing"
    correct: true
  - text: "The limiter serves requests round-robin, giving each client an equal share of the 10 slots"
    correct: false
  - text: "Redis drops the 11th through 25th requests before they reach the limiter"
    correct: false
  - text: "The split varies run to run; the test tolerates anything near 10 and 15"
    correct: false
explain: "An atomic increment turns concurrent requests into a single serialised sequence of return values, so exactly ten requests get values 1 through 10 and are served while fifteen get 11 through 25 and are refused, independent of which client won each race or when. The window is held open so the limit stays at 10 for the whole burst. The 15 refusals are the write load the limiter removed, and because the split is an invariant of the counter, the check asserts the counts rather than the timing."
```

```quiz
id: crl-why-both
question: "Why does the design put a cache on the read path and a rate limiter on the write path, rather than one mechanism on both?"
options:
  - text: "They solve different problems: the cache absorbs the 100x read load so shards are not overwhelmed, and the limiter refuses abusive writes so one client cannot burn the shared ID space and write capacity -- a cache does not protect writes and a limiter does not serve reads"
    correct: true
  - text: "A rate limiter on reads would be faster, but caches are cheaper, so cost decides the placement"
    correct: false
  - text: "The cache and limiter are the same component configured two ways, placed once per path by convention"
    correct: false
  - text: "Writes cannot be cached and reads cannot be limited, by a property of HTTP"
    correct: false
explain: "The read path's problem is volume -- 115k reads/s past any single store node -- and a cache that serves hot codes is the direct fix. The write path's problem is abuse and a shared, exhaustible ID space -- the fix is to refuse excess writes cheaply with 429 before they do work. A cache would not stop a write flood, and a limiter would not reduce read load; each guard matches the pressure on its own path, which is why the budget placed them separately."
```

```mistakes
- mistake: "Claiming the cache helps without measuring how much load it removes"
  fix: "A cache's value is a number, not an adjective. Drive a known workload and count backend reads versus cache hits: cache-aside touches the backend once per distinct code, so the hit fraction is the load removed. Ninety percent off the shards is an answer; 'it helps' is not."
- mistake: "Reading the backend on every request to keep the cache fresh"
  fix: "That defeats the cache -- it serves no load if the shard is touched anyway. Cache-aside reads the backend only on a miss and fills the cache, so repeats are free. Freshness is handled by expiry or invalidation on write, not by bypassing the cache on reads."
- mistake: "Putting the rate limiter after the create does its work"
  fix: "The point of the limiter is to refuse before any work, so an abusive client cannot burn the ID space and write capacity. Increment and check the window first, return 429 on the over-limit path, and only mint a code when the request is within the limit."
- mistake: "Grading the cache or the limiter by timing the run"
  fix: "Timing moves with the box and the scheduler and grades an accident. The invariants are counts -- backend reads equal distinct codes, served writes equal the limit -- and they are identical every run. Capture each read's source and each write's code to evidence and assert the counts, never a stopwatch."
```
