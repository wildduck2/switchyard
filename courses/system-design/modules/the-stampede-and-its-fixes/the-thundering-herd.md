---
id: the-thundering-herd
title: "The thundering herd"
summary: "A cache earns its keep by absorbing almost all of the read traffic, so the backend behind it is sized for the trickle of misses, not the flood of requests. The thundering herd is what happens the instant that stops being true: one hot key expires, and every concurrent request that was being served from cache misses at the same moment and falls through to the backend together. This lesson builds a cache-aside read over Redis with a slow backend, warms a hot key, then expires it under concurrency and watches a herd of simultaneous misses hit the backend at once. You capture the size of the herd as evidence and assert the invariant that one expiry turned N cached reads into N backend calls, and you see why the slower the backend, the bigger the herd it invites."
minutes: 32
objectives:
  - "Define the thundering herd (cache stampede) as the simultaneous miss of many concurrent requests on one expired hot key"
  - "Explain why the backend is sized for the miss rate, not the request rate, and why a stampede arrives at the worst moment"
  - "Show that the herd's size is bounded by the concurrency times the backend's recompute latency, and why that forms a cascading-failure loop"
  - "Reproduce a herd by expiring a hot key under concurrent load and counting the backend calls one expiry caused"
  - "Capture the herd size as evidence and assert the invariant rather than racing the live expiry"
sources:
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
  - title: "System Design Interview, Alex Xu -- Design a key-value store and caching the web tier"
    url: https://bytebytego.com/
resources:
  - title: "Redis documentation"
    url: https://redis.io/docs/latest/develop/
    kind: docs
    note: "The commands used here -- GET, SET with EX, DEL, INCR -- and how expiry works."
  - title: "Using locks to prevent dog-piling (Redis patterns)"
    url: https://redis.io/docs/latest/develop/use/patterns/
    kind: reference
    note: "The dog-pile / stampede problem named, and the lock-based fix the next lesson builds."
---

A cache is a bet that most reads repeat, and the whole economic argument for putting one in front of
a backend is leverage: if the cache serves 99 reads out of every 100, the backend behind it only has
to answer the hundredth. So you size that backend for the misses. A database that would fall over at
ten thousand reads a second is perfectly comfortable at a hundred, because the cache is eating the
other nine thousand nine hundred. That leverage is real and it is why caches are everywhere.

The **thundering herd** -- also called a **cache stampede** or **dog-piling** -- is the moment the
leverage inverts. A single key is hot: thousands of requests a second are being served for it,
entirely from the cache, and the backend has not been asked about it in minutes. Then the key
expires. The very next request misses, falls through to the backend, and starts recomputing the
value. But recomputing takes time -- a slow query, a fan-out to three services, a render -- and
during that time the key is still absent, so *every other request for that key also misses*, and
every one of them also falls through to the backend. In the window between the key expiring and the
first recompute finishing, the backend goes from zero traffic for that key to all of it, at once.

```mermaid
sequenceDiagram
  participant Clients as Many concurrent clients
  participant Cache
  participant Backend
  Note over Cache: hot key, TTL about to fire
  Clients->>Cache: GET key (served from cache, backend idle)
  Note over Cache: TTL fires, key gone
  Clients->>Cache: GET key -> miss
  Clients->>Cache: GET key -> miss
  Clients->>Cache: GET key -> miss
  Cache-->>Backend: recompute (slow)
  Cache-->>Backend: recompute (slow)
  Cache-->>Backend: recompute (slow)
  Note over Backend: one expiry, N identical calls, all at once
```

Two things make this worse than a plain spike. First, it arrives at the worst possible moment: a key
is hot precisely because it is popular, so the herd is largest for exactly the keys whose expiry you
can least afford. Second, it feeds itself. The backend was sized for the miss rate, not the request
rate, so the herd can overload it; an overloaded backend recomputes *more slowly*, which widens the
window during which the key is still absent, which lets *more* requests miss and pile on, which
slows the backend further. That is the cascading-failure loop the SRE book warns about -- a cache
expiry is one of the classic triggers for it -- and it is why a system that was serving happily at
99% hit rate can collapse in seconds when one popular entry drops out.

And even when the backend survives, the herd is pure waste. A thousand requests that all miss the
same key all compute *the same value*. You did a thousand times the work to produce one answer, threw
nine hundred and ninety-nine of them away, and paid for all of them in load.

## Build the cache and a slow backend

Start a Redis for the cache and a reader container that carries `redis-cli`. There is no separate
backend process: the expensive origin call is modelled by a `sleep` inside the read path -- the stand-in
for a slow query or a fan-out -- and every time the read path invokes it, it bumps a counter in Redis.
That counter is a faithful instrument: it is incremented at exactly the point a real cache-aside read
would call the backend, so its value *is* the number of backend calls.

```console runnable
$ docker network create herd
08c517854e917aa5577d83b7e28c2dc0c605980278a9d876c0baea42e0d4667c
$ docker run -d --name redis --network herd redis:7-alpine
a1612fa4c78ddba61d3eca9019551f736b795d99e210bbca4da0ec22eec80649
$ docker run -d --name rc --network herd redis:7-alpine tail -f /dev/null
7bed6bbd774a4a22f44c3afde470f63f52dc754429b9013ef9cd567ca1206db8
```

Do not sleep and hope Redis is listening; **wait for readiness** with a bounded poll that fails
loudly rather than hanging.

```console runnable
$ wait-for "docker exec rc redis-cli -h redis PING" --timeout 30
```

The read path is ordinary cache-aside. Check the cache; on a hit, return it; on a miss, call the
backend (count it, then sleep to stand in for the slow recompute), populate the key with a short TTL,
and return. The value it computes is fixed -- `built` -- so the cache contents are predictable.

```sh runnable
docker exec -i rc sh -c 'cat > /root/read.sh' <<'EOF'
key="$1"
v=$(redis-cli -h redis GET "$key")
if [ -n "$v" ]; then
  echo "hit $v"
else
  redis-cli -h redis INCR calls >/dev/null
  sleep 1
  v=built
  redis-cli -h redis SET "$key" "$v" EX 30 >/dev/null
  echo "miss $v"
fi
EOF
```

## A hit never touches the backend

Reset the call counter and clear the key, then do one read. It is a miss, so it calls the backend
once and populates the key:

```console runnable
$ docker exec rc redis-cli -h redis SET calls 0
OK
$ docker exec rc redis-cli -h redis DEL hot
0
$ docker exec rc sh /root/read.sh hot
miss built
```

Now the key is warm. Read it five more times and every one is a hit -- served entirely from Redis,
the backend never asked again:

```console runnable
$ docker exec rc sh -c 'for i in $(seq 5); do sh /root/read.sh hot; done'
hit built
hit built
hit built
hit built
hit built
```

The counter proves it. Six reads, exactly one backend call -- the one on the opening miss:

```console runnable
$ docker exec rc redis-cli -h redis GET calls
1
```

That one-to-many ratio is the leverage. The backend answered once and the cache served the next five
for free, and in a real system that ratio is one to thousands. Everything the backend's capacity plan
assumes rests on the key staying warm.

## Expire the key under load

Now take the key away at the moment many requests are in flight. Expiry is what a TTL does when it
fires; here you force it with `DEL` so the timing is yours to control. Reset the counter, clear the
key, and fire twenty readers *concurrently* -- each in its own background subshell inside the
container, so they all reach the cache at essentially the same instant:

```console runnable
$ docker exec rc redis-cli -h redis SET calls 0
OK
$ docker exec rc redis-cli -h redis DEL hot
1
$ docker exec rc sh -c 'for i in $(seq 20); do sh /root/read.sh hot & done; wait'
miss built
miss built
miss built
miss built
miss built
miss built
miss built
miss built
miss built
miss built
miss built
miss built
miss built
miss built
miss built
miss built
miss built
miss built
miss built
miss built
```

Every one of those twenty readers found the key absent, because the first reader's recompute takes a
second and the key is not repopulated until that second is up -- long after all twenty have already
checked the cache and missed. So all twenty call the backend. Count them:

```console runnable
$ docker exec rc redis-cli -h redis GET calls
20
```

Twenty. One expiry turned twenty cached reads into twenty identical backend calls, delivered in a
single burst. That is the thundering herd, reproduced. Scale the numbers to a real hot key -- ten
thousand requests a second, a backend query that takes two hundred milliseconds -- and the single
expiry releases two thousand simultaneous queries at a backend that normally sees none.

## The herd's size is concurrency times latency

The reason the herd was exactly twenty is worth stating as a rule, because it tells you both how big
your stampedes will be and how to shrink them. Every request that arrives *while the key is absent*
misses and calls the backend. The key is absent from the moment it expires until the first recompute
writes it back. So the herd is bounded by:

> (requests per second for the key) times (backend recompute latency)

```mermaid
flowchart TB
  E["Key expires"] --> W["Window: key absent<br/>= backend recompute latency"]
  W --> M["Every request in the window misses"]
  M --> H["Herd size = request rate x window"]
  H --> O["Backend overload"]
  O --> S["Recompute slows down"]
  S --> W2["Window grows"]
  W2 -.feeds back.-> M
```

Both factors are levers. A faster backend shrinks the window and the herd with it -- which is the
cruel part, because the stampede is precisely what makes the backend slow, so the herd actively
widens its own window. And a higher request rate means a bigger herd, which is why the hottest keys
stampede hardest. The two fixes in the rest of this module attack the two ends of this: the next
lesson collapses the many simultaneous misses into *one* backend call no matter how wide the window
(request coalescing), and the one after serves the old value during the window so there is no herd at
all (stale-while-revalidate). Everything in [[eviction-policies]] about hit rate assumes the misses
it causes are harmless; a stampede is the case where they are not.

## Assert on the capture, not on the race

Whether a given reader misses depends on the exact instant it checks the cache relative to the
expiry and the recompute, so you never grade the live burst -- it would pass or fail on scheduling
luck. You **capture** the herd size once, while it is fixed, as one JSON line in `/tmp/evidence.jsonl`
via `cap`, then assert the **invariant** that defines the stampede: one expiry under concurrency
produced as many backend calls as there were concurrent readers. The practice task reproduces the
herd and asserts exactly that.

```task
id: th-reproduce-herd
title: "Expire a hot key and count the herd"
goal: |
  The setup has built a Redis cache `redis` and a reader container `rc` carrying `read.sh`, a
  cache-aside read whose miss path increments the Redis counter `calls`, sleeps one second to stand in
  for a slow backend, and populates key `hot` with a 30-second TTL. Reproduce a thundering herd and
  capture its size.

  1. Reset the counter: set `calls` to 0 and `DEL hot` so the next reads are genuine misses.
  2. Fire twenty readers concurrently against `hot`, each in its own background subshell inside `rc`,
     and wait for them all to finish.
  3. Read the counter and capture event `herd` with field `calls=<the value of GET calls>`.

  Whether any single reader misses depends on timing, so capture the final count with `cap` and let
  the checks assert the invariant rather than watching the live burst.
hints:
  - "Reset with `docker exec rc redis-cli -h redis SET calls 0` and `docker exec rc redis-cli -h redis DEL hot`."
  - "Fire the herd with `docker exec rc sh -c 'for i in $(seq 20); do sh /root/read.sh hot & done; wait'` so all twenty check the cache before the first recompute finishes."
  - "Read the count into a variable and capture it: `c=$(docker exec rc redis-cli -h redis GET calls); cap herd calls=$c`."
  - "The invariant is that one expiry under 20-way concurrency caused 20 backend calls: `assert-evidence herd --where calls=20`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f redis rc >/dev/null 2>&1 || true
  docker network rm herd >/dev/null 2>&1 || true
  docker network create herd >/dev/null
  docker run -d --name redis --network herd redis:7-alpine >/dev/null
  docker run -d --name rc --network herd redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec rc redis-cli -h redis PING" --timeout 30
  docker exec -i rc sh -c 'cat > /root/read.sh' <<'EOF'
  key="$1"
  v=$(redis-cli -h redis GET "$key")
  if [ -n "$v" ]; then
    echo "hit $v"
  else
    redis-cli -h redis INCR calls >/dev/null
    sleep 1
    v=built
    redis-cli -h redis SET "$key" "$v" EX 30 >/dev/null
    echo "miss $v"
  fi
  EOF
checks:
  - name: "one expiry under concurrency produced a herd of twenty backend calls"
    run: assert-evidence herd --where calls=20 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the counter really recorded the whole herd"
    run: docker exec rc redis-cli -h redis GET calls
    expect: "20"
    within: 15
solution: |
  docker exec rc redis-cli -h redis SET calls 0
  docker exec rc redis-cli -h redis DEL hot
  docker exec rc sh -c 'for i in $(seq 20); do sh /root/read.sh hot & done; wait'
  c=$(docker exec rc redis-cli -h redis GET calls)
  cap herd calls=$c
```

Clean up:

```console runnable
$ docker rm -f redis rc
redis
rc
$ docker network rm herd
herd
```

The thundering herd is the failure that caching's own success sets up. The better the hit rate, the
more traffic the cache is hiding from the backend, and the more there is to release in a single burst
the moment a hot key drops out. Nothing here is an argument against caching; it is an argument for
expecting the expiry and handling it, because a cache that stampedes on its hottest key is worse than
no cache at all -- it lulls the backend into being under-provisioned and then hands it a flood. The
next two lessons are the two standard ways to make an expiry quiet.

```quiz
id: th-what-is-herd
question: "What is a thundering herd (cache stampede)?"
options:
  - text: "A single hot key expires, and every concurrent request for it misses at the same moment and falls through to the backend together, turning one expiry into a burst of identical backend calls"
    correct: true
  - text: "The cache runs out of memory and evicts every key at once, so all traffic hits the backend"
    correct: false
  - text: "The backend crashes and all requests retry simultaneously, overwhelming the cache"
    correct: false
  - text: "Many different keys expire at slightly different times, spreading load evenly over the backend"
    correct: false
explain: "The stampede is about one key, not the whole cache. While a hot key is cached the backend is idle for it; the instant it expires, every request that would have been a hit becomes a miss, and because the recompute takes time the key stays absent long enough for many concurrent requests to miss and all call the backend. One expiry becomes N simultaneous, identical backend calls. Memory eviction and backend crashes are different failures; the defining feature here is that popularity and expiry combine to release a burst at the worst moment."
```

```quiz
id: th-worst-moment
question: "Why is a stampede especially dangerous, beyond being a simple traffic spike?"
options:
  - text: "The backend is sized for the miss rate, not the request rate, so the herd can overload it; an overloaded backend recomputes more slowly, which keeps the key absent longer and lets even more requests pile on -- a self-feeding loop"
    correct: true
  - text: "The cache permanently loses the key after a stampede, so the backend is hit forever"
    correct: false
  - text: "Stampedes only happen to cold keys that nobody wants, so the work is always wasted"
    correct: false
  - text: "The backend returns errors that poison the cache with bad values"
    correct: false
explain: "A cache's whole point is to let you provision the backend for the trickle of misses rather than the flood of requests. A stampede violates that assumption all at once, and the overload it causes is self-reinforcing: slower recomputes mean a longer window in which the key is absent, which means more requests miss and add load, which slows recomputes further. That feedback is exactly the cascading-failure pattern the SRE book describes, and a hot-key expiry is one of its classic triggers. It also wastes work: every request in the herd computes the same value."
```

```quiz
id: th-herd-size
question: "A key receives 5,000 requests per second, and recomputing its value takes 200 ms. Roughly how big is the herd when it expires, and what are the two levers on that size?"
options:
  - text: "About 1,000 requests (5,000/s times 0.2 s); the levers are the request rate for the key and the backend's recompute latency, since every request arriving while the key is absent misses"
    correct: true
  - text: "Exactly 5,000, because the herd is always one second of traffic regardless of recompute time"
    correct: false
  - text: "About 200, because the herd size equals the recompute latency in milliseconds"
    correct: false
  - text: "Unbounded, because once a stampede starts the key can never be repopulated"
    correct: false
explain: "The key is absent from the moment it expires until the first recompute writes it back, a window equal to the recompute latency, and every request arriving in that window misses and calls the backend. So the herd is about the request rate times the window: 5,000/s times 0.2 s is roughly 1,000. Both factors are levers -- a faster backend shrinks the window, a lower request rate shrinks the herd -- and the cruel part is that the stampede itself slows the backend, widening its own window. The two fixes in this module attack the window (coalesce the misses into one call) and the absence (serve stale during the window)."
```

```quiz
id: th-capture
question: "Why does the task capture the counter with cap and assert with assert-evidence rather than having a check watch the burst live?"
options:
  - text: "Whether any individual reader misses depends on the exact timing of its cache check relative to the expiry and recompute, so a live check would grade on scheduling luck; capturing the final count makes a stable record of the invariant that one expiry caused N calls"
    correct: true
  - text: "assert-evidence is the only command permitted to read a Redis counter"
    correct: false
  - text: "cap slows the readers down so the herd is easier to observe"
    correct: false
  - text: "Checks cannot run docker, so the count must be captured first"
    correct: false
explain: "The burst is transient and timing-dependent: observing it live would race the schedule and pass or fail nondeterministically. The evidence contract separates reproducing the race from asserting its result -- fire the herd, let it settle, capture the final count as one JSON line while it is fixed, then assert the stable invariant that twenty concurrent readers produced twenty backend calls. This is the same capture-then-assert pattern every chaos lab in the course uses, and it is why the practice grades reproducibly instead of flaking."
```

```mistakes
- mistake: "Sizing the backend for the observed request rate and assuming the cache will always absorb the rest"
  fix: "The cache absorbs the rest only while keys are warm. The moment a hot key expires, the backend sees the full request rate for that key until the first recompute repopulates it. Size for the worst-case herd, which is the key's request rate times the recompute latency, or -- better -- use coalescing or stale-while-revalidate so the herd never reaches the backend at all."
- mistake: "Giving every cached value the same TTL, so many hot keys expire together"
  fix: "Identical TTLs set at the same time (for example, warming a cache at deploy) make keys expire in lockstep, turning many small herds into one giant synchronized stampede. Add jitter -- a random spread of a few percent on each TTL -- so expiries scatter in time instead of firing together. This does not fix a single hot key's herd, but it stops independent keys from stampeding as a group."
- mistake: "Treating a high hit rate as proof the backend is safe"
  fix: "A 99.9% hit rate means the backend is hidden from 99.9% of traffic, which is exactly how much load is waiting to be released when a hot key drops out. The better the hit rate, the more there is to release in one burst. A high hit rate makes the common case cheap and the stampede case worse; it is a reason to handle expiry deliberately, not a reason to stop worrying about it."
- mistake: "Assuming the herd is harmless because the backend eventually answers"
  fix: "Even when the backend survives, every request in the herd computes the same value, so you do N times the necessary work to produce one answer and discard N-1 of the results. That wasted work is load, and load is what tips a backend into the cascading slowdown. The herd is a correctness-neutral but capacity-destroying event; the fix is to make one request do the work and the rest wait for or reuse its result."
```
