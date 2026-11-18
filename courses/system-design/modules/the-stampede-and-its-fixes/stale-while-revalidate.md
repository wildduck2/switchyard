---
id: stale-while-revalidate
title: "Stale-while-revalidate"
summary: "Request coalescing stops a herd from reaching the backend, but the followers still wait for the recompute. Stale-while-revalidate removes the wait: keep two horizons for a cached value -- fresh and stale -- and once the value is merely stale rather than expired, serve the old value immediately while a single background job refreshes it. The reader never blocks on the backend except on the very first cold miss, so an expiry becomes invisible to latency. This lesson builds the two-horizon read over Redis, times a cold miss against a stale hit to measure the latency it saves, and names the price you pay for it: readers see slightly stale data for the length of the refresh window, which is a deliberate, bounded staleness rather than an accident."
minutes: 34
objectives:
  - "Describe stale-while-revalidate: a fresh horizon and a stale horizon, serving the stale value while refreshing in the background"
  - "Implement the two-horizon read over Redis with a value TTL, a freshness marker, and a coalesced background refresh"
  - "Measure the latency saved by comparing a synchronous cold miss against an immediate stale hit"
  - "State the bounded-staleness price: readers see data up to one refresh window old, by design"
  - "Capture the two latencies as evidence and assert the stale read was fast while the cold read was slow"
sources:
  - title: "RFC 5861 -- HTTP Cache-Control Extensions for Stale Content (stale-while-revalidate)"
    url: https://www.rfc-editor.org/rfc/rfc5861
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "MDN -- Cache-Control stale-while-revalidate"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Cache-Control
    kind: docs
    note: "Where the pattern lives in HTTP, and how a CDN or browser applies the same two-horizon idea to responses."
  - title: "Redis documentation"
    url: https://redis.io/docs/latest/develop/
    kind: docs
    note: "GET, SET with EX, SET NX for the refresh lock, and TTL for reading a key's remaining life."
---

Coalescing fixed the backend's problem: no matter how wide the herd, the backend is called once per
expiry. But it did nothing for the *readers*. On a miss, the leader and all its followers still wait
for the recompute to finish before anyone is served. For a key that expires every thirty seconds and
takes a second to rebuild, one request in thirty pays a full second of latency, and under coalescing a
whole burst of followers pays it together. The expiry is still visible, as a latency spike, to whoever
is unlucky enough to arrive during the rebuild.

**Stale-while-revalidate** removes that wait by refusing the premise. The premise was that an expired
value is useless and you must block until a fresh one exists. But a value that expired a moment ago is
almost always still *good enough* -- a product price, a rendered page, a follower count that is two
seconds out of date harms no one. So instead of one horizon (fresh until T, useless after), keep two:

- A **fresh** horizon. Within it, serve the value and do nothing else.
- A **stale** horizon, past fresh but not yet gone. Within it, serve the value *immediately* -- the
  old one -- and kick off a single background refresh so the next reader gets a newer value.
- Past the stale horizon the value is truly gone, and only then must a reader block on a cold rebuild.

```mermaid
flowchart TB
  R["Read"] --> Q{Value present?}
  Q -->|no, past stale| C["Cold miss:<br/>block on backend, then serve"]
  Q -->|yes| F{Still fresh?}
  F -->|yes| S1["Serve value (no work)"]
  F -->|no, stale| S2["Serve stale value NOW<br/>+ one background refresh"]
```

The effect is that the recompute moves *off the read path*. A reader only ever blocks on the backend
for the very first cold miss, before the value exists at all. Every expiry after that is covered by the
stale value: the reader is served instantly from what is already in the cache, and the refresh happens
behind it, seen by nobody. The name comes from the HTTP `Cache-Control: stale-while-revalidate`
directive (RFC 5861), where a CDN or browser serves a cached response past its freshness lifetime while
revalidating it with the origin in the background; the pattern is identical here, applied to a key in
Redis instead of a response at the edge.

## Two horizons in the cache

The implementation needs to distinguish "fresh" from "stale but present," so it keeps two keys: the
value itself, with a long TTL that is the *stale* horizon, and a short-lived freshness marker whose
presence means "still fresh." When the marker is gone but the value remains, the value is stale.

Build the cache and reader:

```console runnable
$ docker network create herd
fcdbc6ee68d9014094219dfde1e7d502fc7b172520eec7873a3453e3707d7125
$ docker run -d --name redis --network herd redis:7-alpine
6b6ef9c5b29e67c3f94de01535fe51e97eb804dd786411039745e2e2ebb9192a
$ docker run -d --name rc --network herd redis:7-alpine tail -f /dev/null
bcfceb559c5b56fb594c3a41f27326270b54f88070ea6724cb73fb0b53c3f454
```

```console runnable
$ wait-for "docker exec rc redis-cli -h redis PING" --timeout 30
```

The read path has three branches, matching the three regions above. The background refresh is guarded
by the same `SET NX` lock from the coalescing lesson, so even a burst of stale reads kicks off only one
refresh.

```sh runnable
docker exec -i rc sh -c 'cat > /root/read.sh' <<'EOF'
key="$1"
v=$(redis-cli -h redis GET "$key")
if [ -n "$v" ]; then
  fresh=$(redis-cli -h redis GET "$key:fresh")
  if [ -z "$fresh" ]; then
    if [ "$(redis-cli -h redis SET "$key:lock" 1 NX EX 10)" = "OK" ]; then
      ( redis-cli -h redis INCR calls >/dev/null
        sleep 1
        redis-cli -h redis SET "$key" built EX 30 >/dev/null
        redis-cli -h redis SET "$key:fresh" 1 EX 5 >/dev/null
        redis-cli -h redis DEL "$key:lock" >/dev/null ) &
    fi
    echo "stale $v"
  else
    echo "fresh $v"
  fi
else
  redis-cli -h redis INCR calls >/dev/null
  sleep 1
  v=built
  redis-cli -h redis SET "$key" "$v" EX 30 >/dev/null
  redis-cli -h redis SET "$key:fresh" 1 EX 5 >/dev/null
  echo "cold $v"
fi
EOF
```

To time a read without counting the overhead of starting `docker exec`, measure inside the container.
`/proc/uptime`'s first field is a seconds counter with hundredth-of-a-second resolution, which is on
every Linux container and needs no extra tools:

```sh runnable
docker exec -i rc sh -c 'cat > /root/timed.sh' <<'EOF'
s=$(cut -d' ' -f1 /proc/uptime)
sh /root/read.sh "$1" >/dev/null
e=$(cut -d' ' -f1 /proc/uptime)
awk "BEGIN{print int(($e - $s) * 1000)}"
EOF
```

## The cold miss pays full price

Start clean -- no value, no freshness marker -- and time a read. It is a cold miss, so it blocks on
the backend (the one-second sleep) before it can serve:

```console runnable
$ docker exec rc redis-cli -h redis SET calls 0
OK
$ docker exec rc redis-cli -h redis DEL hot hot:fresh hot:lock
0
$ docker exec rc sh /root/timed.sh hot
1009
```

About a thousand milliseconds. That is the only time a reader ever waits for the backend in this
scheme, and it happens once, when the value first comes into existence. The value is now cached and
marked fresh.

## The stale hit is instant

Let the freshness lapse. In production the marker's own short TTL expires; here, force it by deleting
the marker so the timing is deterministic. The value itself is untouched -- still present, now merely
stale:

```console runnable
$ docker exec rc redis-cli -h redis DEL hot:fresh
1
```

Now time a read. The value is present but stale, so the read serves the old value immediately and
spawns the refresh in the background. It does not wait for that refresh:

```console runnable
$ docker exec rc sh /root/timed.sh hot
9
```

A handful of milliseconds instead of a thousand. The reader got an answer -- the slightly old value --
without ever touching the backend, and the refresh is running behind it. That gap, roughly the full
recompute latency, is the latency stale-while-revalidate saves on every expiry after the first. Scaled
to a real workload, it is the difference between a latency graph with a spike on every refresh and a
flat one.

```mermaid
sequenceDiagram
  participant Reader
  participant Cache
  participant Backend
  Reader->>Cache: GET hot -> value present, stale
  Cache-->>Reader: stale value (returns now)
  Note over Cache,Backend: background, reader already gone
  Cache->>Backend: refresh (one, coalesced)
  Backend-->>Cache: new value, mark fresh
```

Give the background refresh its second to finish, then confirm it ran: the backend was called once
more and the value is fresh again.

```console runnable
$ wait-for 'test "$(docker exec rc redis-cli -h redis GET hot:fresh)" = 1' --timeout 10
$ docker exec rc redis-cli -h redis GET calls
2
```

Two backend calls total: the cold miss, and the one background refresh. Every read in between was
served from the cache, and only one of them paid any latency at all.

## The price: bounded staleness, on purpose

Nothing is free, and the thing you spend here is freshness. A stale read returns a value that is, by
definition, past its fresh horizon -- up to one refresh window out of date. That is the same
cache-and-database disagreement from the cache-aside lesson, but now it is a *deliberate, bounded*
choice rather than an accident: you have decided that serving a value up to N seconds old with no
latency spike beats serving a perfectly fresh value after a one-second stall. For a price, a count, a
rendered page, that is almost always the right trade. For a value that must be exactly current -- a
bank balance shown before a transfer, a stock level at the moment of sale -- it is the wrong one, and
you want the synchronous path that blocks until fresh.

The second subtlety is that stale-while-revalidate only helps a key that is *read often enough to stay
warm*. The background refresh is triggered by a read landing in the stale window. If a key is read once
an hour, by the time the second read arrives the value is past the stale horizon too, gone entirely,
and that reader pays the full cold miss. Stale-while-revalidate smooths the latency of *hot* keys, the
same keys that stampede; it does nothing for cold ones, which never had a herd to worry about anyway.
The three tools stack: coalescing caps the backend, stale-while-revalidate hides the refresh latency,
and a stale horizon long enough to cover the gaps between reads keeps a hot key from ever going fully
cold. The [[cache-patterns]] lesson's staleness window and this one's are the same window; the
difference is that here you are setting it on purpose.

## Assert on the capture, not on the race

The exact millisecond count depends on scheduling, so you never grade a raw latency. You **capture**
each read's latency and a boolean saying whether it met its bound -- one JSON line in
`/tmp/evidence.jsonl` via `cap` -- then assert the **invariant** that defines the win: the stale read
was fast and the cold read was slow. The practice task times both and asserts exactly that.

```task
id: swr-measure-saved
title: "Measure the latency stale-while-revalidate saves"
goal: |
  The setup has built a Redis cache `redis` and a reader container `rc` carrying `read.sh` and
  `timed.sh`. `read.sh` is a two-horizon read of key `hot`: a cold miss blocks one second on the
  backend (incrementing the Redis counter `calls`) then serves and marks the value fresh; a stale hit
  (value present, freshness marker `hot:fresh` gone) serves the old value immediately and spawns one
  background refresh; a fresh hit just serves. `timed.sh KEY` runs a read and prints how many
  milliseconds it took. The counter `calls` starts at 0 and `hot` is cold.

  Measure the cold miss and a stale hit and prove the stale hit was far faster.

  1. Time a read of `hot` with `timed.sh`. It is a cold miss and takes about a second. Call this `cold`.
  2. Delete the freshness marker `hot:fresh` so the value is stale but still present.
  3. Time another read of `hot`. It serves the stale value immediately. Call this `stale`.
  4. Capture event `cold_read` with `ms=<cold>` and `slow=1` if `cold` is at least 500, else `slow=0`.
  5. Capture event `stale_read` with `ms=<stale>` and `fast=1` if `stale` is under 300, else `fast=0`.

  The millisecond counts depend on scheduling, so capture them with `cap` and let the checks assert the
  invariant (stale fast, cold slow) rather than grading a raw number.
hints:
  - "Capture a timing into a variable: `cold=$(docker exec rc sh /root/timed.sh hot)`."
  - "Force staleness deterministically with `docker exec rc redis-cli -h redis DEL hot:fresh` between the two reads."
  - "Turn a latency into a boolean with test: `test \"$cold\" -ge 500 && slow=1 || slow=0`."
  - "Capture both fields at once: `cap cold_read ms=$cold slow=$slow` and `cap stale_read ms=$stale fast=$fast`."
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
    fresh=$(redis-cli -h redis GET "$key:fresh")
    if [ -z "$fresh" ]; then
      if [ "$(redis-cli -h redis SET "$key:lock" 1 NX EX 10)" = "OK" ]; then
        ( redis-cli -h redis INCR calls >/dev/null
          sleep 1
          redis-cli -h redis SET "$key" built EX 30 >/dev/null
          redis-cli -h redis SET "$key:fresh" 1 EX 5 >/dev/null
          redis-cli -h redis DEL "$key:lock" >/dev/null ) &
      fi
      echo "stale $v"
    else
      echo "fresh $v"
    fi
  else
    redis-cli -h redis INCR calls >/dev/null
    sleep 1
    v=built
    redis-cli -h redis SET "$key" "$v" EX 30 >/dev/null
    redis-cli -h redis SET "$key:fresh" 1 EX 5 >/dev/null
    echo "cold $v"
  fi
  EOF
  docker exec -i rc sh -c 'cat > /root/timed.sh' <<'EOF'
  s=$(cut -d' ' -f1 /proc/uptime)
  sh /root/read.sh "$1" >/dev/null
  e=$(cut -d' ' -f1 /proc/uptime)
  awk "BEGIN{print int(($e - $s) * 1000)}"
  EOF
  docker exec rc redis-cli -h redis SET calls 0 >/dev/null
  docker exec rc redis-cli -h redis DEL hot hot:fresh hot:lock >/dev/null
checks:
  - name: "the cold miss blocked on the backend (slow)"
    run: assert-evidence cold_read --where slow=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the stale hit served immediately (fast)"
    run: assert-evidence stale_read --where fast=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the value is still served after the episode"
    run: docker exec rc redis-cli -h redis GET hot
    expect: built
    within: 15
solution: |
  cold=$(docker exec rc sh /root/timed.sh hot)
  docker exec rc redis-cli -h redis DEL hot:fresh
  stale=$(docker exec rc sh /root/timed.sh hot)
  test "$cold" -ge 500 && slow=1 || slow=0
  test "$stale" -lt 300 && fast=1 || fast=0
  cap cold_read ms=$cold slow=$slow
  cap stale_read ms=$stale fast=$fast
```

Clean up:

```console runnable
$ docker rm -f redis rc
redis
rc
$ docker network rm herd
herd
```

Stale-while-revalidate is the last move in this module and the one that makes an expiry truly
invisible. Coalescing protected the backend; this protects the reader, by serving what is already in
the cache and refreshing behind the answer instead of in front of it. The price is honest and bounded:
data that is up to one refresh window old, which you choose deliberately because a flat latency curve
is worth more than perfect freshness for the kind of value a cache holds. Put the three together -- a
good hit rate from the eviction policy, coalescing so the misses that remain hit the backend once, and
stale-while-revalidate so even that one miss is hidden from the reader -- and the thundering herd stops
being a thing that happens to you.

```quiz
id: swr-two-horizons
question: "What are the two horizons in stale-while-revalidate, and what happens in each region?"
options:
  - text: "Fresh (serve and do nothing) and stale (serve the old value immediately while refreshing in the background); only past the stale horizon, when the value is truly gone, must a reader block on a cold rebuild"
    correct: true
  - text: "Read and write; reads serve the value and writes trigger a refresh"
    correct: false
  - text: "Hot and cold; hot keys are served from memory and cold keys from disk"
    correct: false
  - text: "Local and remote; local caches serve stale and remote caches serve fresh"
    correct: false
explain: "The scheme splits a single expiry into two. Within the fresh horizon the value is served with no extra work. Between fresh and the stale horizon the value is still good enough to serve, so the reader gets it immediately and a background refresh is kicked off for the next reader. Only past the stale horizon, when nothing is cached at all, does a reader have to wait for a synchronous rebuild. That is why only the very first cold miss ever pays backend latency; every later expiry is covered by the stale value."
```

```quiz
id: swr-latency
question: "In the lesson, the cold miss took about 1000 ms and the stale hit a few milliseconds. Why is the stale hit so much faster?"
options:
  - text: "The stale hit serves the value already in the cache and returns before the refresh runs; the recompute happens in a background job the reader does not wait for, so only the cold miss blocks on the backend"
    correct: true
  - text: "The stale value is stored in a faster Redis data type than the fresh value"
    correct: false
  - text: "The background refresh is cancelled, so no recompute ever happens on a stale hit"
    correct: false
  - text: "The stale hit skips Redis entirely and reads from the reader's local memory"
    correct: false
explain: "Stale-while-revalidate moves the recompute off the read path. On a stale hit the reader finds the value present, returns it at once, and spawns the refresh as a background job it never waits on -- so the read costs a GET and a lock attempt, a few milliseconds, instead of the full recompute. The cold miss is the one case where nothing is cached, so the reader has no choice but to block on the backend. The refresh is not cancelled; it runs behind the answer and updates the cache for the next reader, which is what keeps the value from going fully cold."
```

```quiz
id: swr-price
question: "What is the price of stale-while-revalidate, and when is it the wrong trade?"
options:
  - text: "Readers see data up to one refresh window out of date -- a deliberate, bounded staleness -- which is wrong for a value that must be exactly current, like a balance shown before a transfer or a stock level at the moment of sale"
    correct: true
  - text: "It doubles the backend load, which is wrong for any expensive query"
    correct: false
  - text: "It can lose writes on a crash, which is wrong for durable data"
    correct: false
  - text: "It requires twice the cache memory, which is wrong for large values"
    correct: false
explain: "The thing you spend is freshness: a stale hit returns a value past its fresh horizon, up to one refresh window old. Unlike the accidental staleness of plain cache-aside, this is chosen and bounded -- you have decided a flat latency curve beats perfect freshness. For a price, a count, or a rendered page that is almost always right. It is the wrong trade when the value must be exactly current at read time, where you want the synchronous path that blocks until fresh. Stale-while-revalidate also only helps keys read often enough to stay warm; a rarely-read key goes fully cold between reads and pays the miss anyway."
```

```quiz
id: swr-capture
question: "Why does the task capture each latency with cap and a boolean (slow/fast) and assert with assert-evidence, rather than checking the raw millisecond count?"
options:
  - text: "The exact millisecond count depends on scheduling, so grading a raw number would flake; capturing the latency plus a boolean for whether it met its bound makes a stable record, and the invariant (stale fast, cold slow) is what defines the win"
    correct: true
  - text: "assert-evidence can compare numbers but cap cannot, so the boolean is required"
    correct: false
  - text: "The millisecond count is secret and must not be written to evidence"
    correct: false
  - text: "cap converts milliseconds to a fixed value so every run records the same number"
    correct: false
explain: "A raw latency varies run to run with scheduling and load, so asserting an exact number would grade nondeterministically. The evidence contract wants a stable invariant, so the task records the measured millisecond count (for honesty and debugging) alongside a boolean that answers the yes/no question the invariant needs: was the stale read under its bound, was the cold read over its bound. The checks assert those booleans -- stale fast, cold slow -- which is the definition of the latency being saved, and holds across runs even though the exact numbers do not."
```

```mistakes
- mistake: "Using stale-while-revalidate for data that must be exactly current at read time"
  fix: "The scheme serves a value up to one refresh window old, on purpose. That is fine for a price, a count, or a page, and wrong for a balance checked before a transfer or a stock level at the point of sale, where a stale read causes a real error. For those values, use the synchronous path that blocks until fresh, and accept the latency spike as the cost of correctness. Stale-while-revalidate is a freshness-for-latency trade, so only apply it where you can afford to lose a little freshness."
- mistake: "Expecting stale-while-revalidate to help a rarely-read key"
  fix: "The background refresh only fires when a read lands in the stale window. If a key is read less often than its stale horizon is long, the second read arrives after the value has gone fully cold, and that reader pays the synchronous miss. Stale-while-revalidate smooths the latency of hot keys -- the same ones that stampede. For cold keys it does nothing, which is fine, because a cold key has no herd to begin with."
- mistake: "Firing a background refresh from every stale read without coalescing it"
  fix: "If every reader that sees a stale value kicks off its own refresh, you have reinvented the thundering herd in the background -- N concurrent refreshes of the same key. Guard the refresh with the same SET NX lock from the coalescing lesson so exactly one background refresh runs per stale window, while every reader is still served the stale value immediately. Stale-while-revalidate and coalescing are complementary, not alternatives."
- mistake: "Setting the stale horizon equal to the fresh horizon, leaving no stale window"
  fix: "If the value disappears the instant it stops being fresh, there is nothing to serve while it refreshes, and every expiry is a cold miss again. The stale horizon must be meaningfully longer than the fresh one -- long enough to cover a refresh plus the gap until the next read -- so that a reader arriving after freshness lapses still finds the old value to serve. The fresh horizon controls how stale your data can be; the stale horizon controls whether the refresh is ever hidden."
```
