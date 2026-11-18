---
id: ttl-and-expiry
title: "TTL and expiry"
summary: "Eviction decides what to drop when the cache runs out of room; TTL decides when an entry should stop being trusted regardless of room. A time-to-live is a promise about staleness, not about memory, and it buys freshness with the one currency a cache has -- hit rate. This lesson sets TTLs on real keys, shows the two separate machines that remove an expired entry (lazy expiry on access and an active background sweep), and measures the trade directly: a steady stream of requests for one hot object gives a hit rate of exactly T/(T+1), so halving the TTL doubles the load you send to the backend. It closes on volatile-ttl, the eviction policy that picks its victim by expiry instead of by use."
minutes: 30
objectives:
  - "Distinguish TTL (a staleness bound, time-driven) from eviction (a capacity decision, pressure-driven)"
  - "Describe Redis's two expiry mechanisms -- lazy expiry on access and the active background sampling sweep -- and why both exist"
  - "Set and read TTLs on real keys and watch an entry expire"
  - "Measure the freshness-versus-hit-rate trade and show that a steady stream gives hit rate T/(T+1), so shorter TTL means more backend load"
  - "Explain the volatile-* eviction family and when volatile-ttl is the right victim rule"
sources:
  - title: "Redis -- Key eviction"
    url: https://redis.io/docs/latest/develop/reference/eviction/
  - title: "Redis -- EXPIRE and key expiration"
    url: https://redis.io/docs/latest/commands/expire/
resources:
  - title: "System Design Interview -- An Insider's Guide (Alex Xu)"
    url: https://bytebytego.com/
    kind: book
    note: "The caching chapter treats TTL as the primary knob for staleness in a read-through cache."
  - title: "Site Reliability Engineering -- The caching and load-shedding discussion"
    url: https://sre.google/sre-book/addressing-cascading-failures/
    kind: reference
    note: "Why a cache's miss rate is the load your backend actually feels, and why TTL sets it."
---

The previous lesson answered "what do I drop when I am full?". This lesson answers a different
question that a cache must also answer: "how long is this entry still true?". These are not the same
question, and conflating them is a common and expensive mistake. Eviction is driven by **capacity** --
it fires only when a write would push the cache over its memory ceiling, and it never fires on an idle
cache with free room. TTL is driven by **time** -- an entry with a time-to-live becomes invalid when
its clock runs out, whether the cache is full or empty, whether anyone asked for it or not. One is
about space; the other is about truth.

A TTL is a promise, and it is worth stating precisely what the promise is and is not. "This key has a
TTL of 60 seconds" does **not** promise the value is fresh. It promises the value is **at most 60
seconds stale** -- that you will never serve a copy older than the TTL. The backend might have changed
the underlying data one millisecond after you cached it, and you will happily serve the stale copy for
the next 59.999 seconds. The TTL does not make the data fresh; it bounds how wrong you are willing to
be. Every cache serves stale data -- that is the whole point of a cache, to answer without asking the
source -- and the TTL is the dial that says how stale is acceptable.

## Two machines remove an expired key

When a key's TTL runs out, something has to actually delete it. A cache cannot afford a timer per key
firing at the exact instant of expiry -- millions of timers is millions of wakeups -- so real systems
use two cheaper mechanisms together, and Redis is the clearest example.

**Lazy (passive) expiry.** When a client reads a key, the cache checks the key's expiry *at that
moment*. If it has passed, the key is deleted right then and the read returns a miss, as if the key
were never there. This costs nothing until someone asks, and it is exact for any key anyone actually
reads -- an expired key is never served, no matter when the sweep last ran.

**Active expiry.** Lazy expiry alone has a leak: a key that expires and is then *never read again* sits
in memory forever, holding space it has no right to. So Redis also runs a background cycle, ten times a
second, that samples a batch of keys that carry a TTL, deletes the expired ones, and -- if too large a
fraction of the sample turned out to be expired -- immediately samples again, on the theory that many
expired keys in the sample means many more are waiting. It is a probabilistic sweep, not an exhaustive
scan, so a little expired data always lingers between cycles, but the amount is bounded.

```mermaid Two paths delete an expired key: on read, and on a background sweep
flowchart TB
  SET["SET key val EX 60<br/>(expiry stamped on the key)"] --> WAIT["TTL counts down"]
  WAIT --> READ{"A client reads it?"}
  READ -->|yes, after expiry| LAZY["Lazy expiry:<br/>checked on access,<br/>deleted now, read returns miss"]
  READ -->|never read again| SWEEP["Active expiry:<br/>background cycle samples<br/>TTL keys 10x/sec,<br/>deletes the expired ones"]
  LAZY --> GONE["Key gone, memory reclaimed"]
  SWEEP --> GONE
```

Together they give a useful guarantee with a cheap implementation: no client ever sees an expired value
(lazy expiry catches it on the way out), and memory from expired keys nobody reads is still reclaimed
within a bounded lag (active expiry sweeps it). Watch both on a real key.

```console runnable
$ docker run -d --name cache redis:7-alpine redis-server
48db2611ac28f4732f22f6120872bdeac32273cd5ef8289f10ead0f3c9f2a07a
$ wait-for "docker exec cache redis-cli ping" --timeout 20
```

Set a key with a two-second TTL and read the clock off it. `SET ... EX 2` stamps the expiry; `TTL`
reports whole seconds remaining and `PTTL` milliseconds:

```console runnable
$ docker exec cache redis-cli set page "<html>" EX 2
OK
$ docker exec cache redis-cli ttl page
2
$ docker exec cache redis-cli pttl page
1602
$ docker exec cache redis-cli get page
<html>
```

Now wait for it to expire and read it again. Do not sleep and hope -- **wait for the condition**: poll
until the key is gone, so the lesson does not race the clock. A `GET` of an expired key returns the
empty string here (Redis returns nil), and `TTL` returns `-2`, Redis's code for "no such key":

```console runnable
$ wait-for 'test -z "$(docker exec cache redis-cli get page)"' --timeout 10
$ docker exec cache redis-cli ttl page
-2
$ docker exec cache redis-cli exists page
0
```

`TTL` of `-2` means the key does not exist; `-1` would mean the key exists but has no expiry set. A key
with no TTL lives until something evicts it under memory pressure or deletes it by hand -- time will
never remove it. You can also take a TTL back off a key with `PERSIST`, turning a time-bounded entry
into a permanent one.

## The trade, measured

Here is the decision a TTL really makes, stripped to its core. Take the simplest workload: a single
hot object -- a home page, a config blob, a popular product -- requested at a steady rate. Every
request either finds a fresh cached copy (a hit) or finds the copy expired and must refetch from the
backend (a miss, and a unit of backend load). With a TTL of `T` ticks and one request per tick, the
pattern is a metronome: one miss to refetch, then `T` hits while the copy stays fresh, then it expires
and the cycle repeats. So the hit rate is exactly:

```
hit rate = T / (T + 1)
```

and the miss rate -- which *is* the fraction of requests that hit your backend -- is `1 / (T + 1)`.
That little formula is the whole trade. Build the simulator and read it off. It stamps each key with an
expiry `T` ticks ahead on a miss, and counts a hit only when the entry is still within its TTL.

```sh runnable
mkdir -p ~/lab/eviction/ttl && cd ~/lab/eviction/ttl
cat > ttlsim.awk <<'EOF'
# usage: awk -v ttl=T -f ttlsim.awk trace.txt   (one key per line = one tick)
{
  t++; key = $0
  if (key in expiry && t <= expiry[key]) { hits++ }
  else { misses++; expiry[key] = t + ttl }     # miss: refetch, stamp a fresh TTL
}
END {
  total = hits + misses
  printf "ttl=%d hits=%d misses=%d total=%d hitrate=%.4f refetch=%d\n", \
    ttl, hits, misses, total, (total ? hits/total : 0), misses
}
EOF
# a steady stream of requests for one hot object, 100 ticks
for i in $(seq 1 100); do echo home; done > steady.txt
wc -l steady.txt
```

A short TTL of 1 tick keeps the copy fresh for only one tick after each fetch, so half the requests
refetch:

```console runnable
$ cd ~/lab/eviction/ttl
$ awk -v ttl=1 -f ttlsim.awk steady.txt
ttl=1 hits=50 misses=50 total=100 hitrate=0.5000 refetch=50
```

A TTL of 9 keeps it fresh for nine ticks per fetch, so only one request in ten refetches:

```console runnable
$ cd ~/lab/eviction/ttl
$ awk -v ttl=9 -f ttlsim.awk steady.txt
ttl=9 hits=90 misses=10 total=100 hitrate=0.9000 refetch=10
```

The hit rate climbed from 0.50 to 0.90 and the refetch count -- the load your backend feels -- fell
from 50 to 10 over the same 100 requests. That is a five-fold reduction in backend load bought purely
with a longer TTL. And the cost is written in the same number: with `T = 9` you may serve data up to
nine ticks stale, against at most one tick with `T = 1`. There is no free freshness. Every tick you
shave off the TTL is a tick fresher and a measurable slug of extra load on the thing you were trying to
protect.

```mermaid The TTL dial: freshness and backend load move together, against hit rate
flowchart LR
  SHORT["Short TTL<br/>(T small)"] --> F1["fresher: staleness <= T"]
  SHORT --> L1["lower hit rate = T/(T+1)"]
  L1 --> B1["more refetches = more backend load"]
  LONG["Long TTL<br/>(T large)"] --> F2["staler: up to T old"]
  LONG --> L2["higher hit rate -> 1"]
  L2 --> B2["fewer refetches = less backend load"]
```

This is also why a TTL interacts with the thundering herd: when a hot key's TTL expires, every request
that arrives before the first refetch completes becomes a miss, and they all stampede the backend at
once. Short TTLs make that moment arrive more often. The module on the stampede and its fixes handles
that directly; for now, hold the core trade: TTL trades hit rate for freshness, and hit rate is
backend load spelled backwards.

## When expiry drives eviction: volatile-ttl

The two axes meet in one of Redis's eviction policies. Recall the `allkeys-*` policies from the last
lesson consider every key as an eviction candidate. The `volatile-*` family considers **only keys that
carry a TTL**, leaving keys with no expiry untouched under memory pressure -- a way to say "these
cached entries are disposable, but these other keys are durable state, never evict them". Within that
family, `volatile-ttl` picks its victim not by recency or frequency but by **nearest expiry**: when it
must drop something, it drops the key that was going to expire soonest anyway. The reasoning is neat --
if a key is about to die of old age in a moment, evicting it now costs you almost nothing, because you
were about to lose it regardless.

```console runnable
$ docker exec cache redis-cli config set maxmemory-policy volatile-ttl
OK
$ docker exec cache redis-cli config get maxmemory-policy
maxmemory-policy
volatile-ttl
```

There is a trap in the `volatile-*` family worth stating plainly: if memory fills and **no** key
carries a TTL, there is nothing for a `volatile-*` policy to evict, so Redis falls back to behaving
like `noeviction` -- it starts refusing writes with an error. A cache configured `volatile-lru` whose
keys were all set without a TTL is a cache that will one day stop accepting writes and look, from the
outside, completely broken. Match the policy to how you actually set keys.

```console runnable
$ docker rm -f cache
cache
```

```quiz
id: te-ttl-vs-eviction
question: "How does TTL-driven expiry differ from capacity-driven eviction?"
options:
  - text: "Expiry is time-driven and fires when an entry's TTL runs out regardless of memory; eviction is capacity-driven and fires only when a write would exceed the memory ceiling"
    correct: true
  - text: "They are the same mechanism; TTL is just the name Redis uses for LRU"
    correct: false
  - text: "Expiry runs only when the cache is full; eviction runs on a timer"
    correct: false
  - text: "Expiry removes the least recently used key; eviction removes the oldest key"
    correct: false
explain: "A TTL bounds how stale an entry may be, so expiry is about truth over time and happens whether the cache is full or empty, read or idle. Eviction is about space: it fires only under memory pressure, when a new write needs a slot. An idle cache with free room never evicts but still expires its timed-out keys, and a full cache with no TTLs anywhere never expires but still evicts. They are independent dials, and the volatile-* policies are where they interact."
```

```quiz
id: te-two-machines
question: "Redis uses both lazy expiry (on access) and an active background sweep. Why is neither enough on its own?"
options:
  - text: "Lazy expiry alone never reclaims a key that expires and is never read again, leaking memory; active expiry alone is a probabilistic sample that can briefly leave an expired key readable, so lazy expiry guarantees no client is ever served an expired value"
    correct: true
  - text: "Lazy expiry is too slow and active expiry is too fast; combining them averages the speed"
    correct: false
  - text: "Lazy expiry handles strings and active expiry handles other types; both are needed for coverage"
    correct: false
  - text: "They are redundant; Redis uses both only for backward compatibility"
    correct: false
explain: "If Redis relied only on lazy expiry, a key that timed out and was never read again would sit in memory forever, because nothing would trigger the check. If it relied only on the active sweep, which samples rather than scans, an expired key could linger between cycles and be read in that gap. Running both means memory is reclaimed within a bounded lag by the sweep, and no read ever returns an expired value because lazy expiry checks at the moment of access. A per-key timer would be exact but far too expensive at scale."
```

```quiz
id: te-promise
question: "A key has a 60-second TTL. What does that actually guarantee about the value you serve?"
options:
  - text: "That you never serve a copy more than 60 seconds old; it does not guarantee the value is fresh, since the backend may have changed the instant after it was cached"
    correct: true
  - text: "That the value is always fresh for 60 seconds, because the cache re-reads the backend to confirm"
    correct: false
  - text: "That the key is deleted exactly 60 seconds after it is written, to the millisecond"
    correct: false
  - text: "That the value will not change for 60 seconds, because the TTL locks the backend row"
    correct: false
explain: "A TTL is a staleness bound, not a freshness guarantee. The cached copy can become wrong the moment after you store it, and the TTL simply caps how long you are willing to keep serving that possibly-wrong copy -- at most the TTL. It does not re-check the backend, lock anything, or delete at an exact instant (lazy and active expiry remove it at or shortly after the deadline). Choosing a TTL is choosing the maximum staleness your application can tolerate."
```

```quiz
id: te-trade
question: "For a single hot object requested once per tick with a TTL of T ticks, the hit rate is T/(T+1). What happens to backend load when you halve the TTL?"
options:
  - text: "Backend load roughly doubles, because the miss rate 1/(T+1) is the fraction of requests that refetch, and a shorter TTL refetches more often -- the price of fresher data"
    correct: true
  - text: "Backend load is unchanged, because the hit rate depends only on the access pattern, not the TTL"
    correct: false
  - text: "Backend load halves, because a shorter TTL means less data is cached"
    correct: false
  - text: "Backend load drops to zero, because expired reads are served from the cache anyway"
    correct: false
explain: "The miss rate is 1/(T+1), and every miss is one refetch against the backend, so the miss rate is exactly the load the backend feels. Going from T=9 (hit rate 0.90, miss rate 0.10) to T=4 (hit rate 0.80, miss rate 0.20) roughly doubles the refetch rate. That is the trade stated as a cost: every tick you cut off the TTL makes the data fresher and sends measurably more traffic to the source. Freshness and backend load move together, against the hit rate."
```

```quiz
id: te-volatile
question: "You configure Redis with maxmemory-policy volatile-lru but set all your keys without a TTL. What happens when memory fills?"
options:
  - text: "Redis has no eviction candidates (volatile-* only considers keys with a TTL), so it falls back to refusing writes with an error, as if noeviction were set"
    correct: true
  - text: "Redis evicts the least recently used key anyway, ignoring the volatile restriction"
    correct: false
  - text: "Redis automatically assigns a default TTL to every key so it has something to evict"
    correct: false
  - text: "Redis deletes the whole keyspace to make room"
    correct: false
explain: "The volatile-* family restricts eviction to keys that carry a TTL, so that durable keys set without an expiry are protected from being dropped under pressure. The flip side is that if no key has a TTL, the candidate set is empty and there is nothing to evict, so Redis behaves like noeviction and starts returning errors on writes. A cache that silently stops accepting writes is a nasty outage, and the cause is a policy that does not match how keys are actually set. Use allkeys-* if your keys have no TTLs, or make sure the disposable ones do."
```

## Prove it with a check

Grade the invariant, not the numbers. The exact hit rates depend on the trace, but the direction is
fixed: a longer TTL gives a higher hit rate and fewer refetches than a shorter one on the same steady
stream. Measure both and record a verdict.

```task
id: te-freshness-costs
title: "Measure the TTL trade: hit rate against backend load"
goal: |
  Work in `/home/learner/lab/eviction/ttl-task`. The setup writes the TTL simulator `ttlsim.awk` from
  the walkthrough into the folder, generates `steady.txt` (100 requests for one hot object), and
  truncates `/tmp/evidence.jsonl`.

  Run the simulator at a short TTL and a long TTL and show the trade:

  1. Run `ttlsim.awk` with `ttl=1` over `steady.txt`. Read `hitrate` and `refetch` off the output and
     record them with `cap short hitrate=<v> refetch=<v>`.
  2. Run it again with `ttl=9`. Record its numbers with `cap long hitrate=<v> refetch=<v>`.
  3. Compute two booleans and record them with `cap verdict fresher_costs=<t|f> load_drops=<t|f>`:
     - `fresher_costs` is true when the long TTL's hit rate is greater than the short TTL's.
     - `load_drops` is true when the short TTL's refetch count is greater than the long TTL's.

  Both are true on any machine: a longer TTL keeps each fetched copy valid for more requests, so it
  hits more often and refetches less, at the cost of serving staler data.
folder: /home/learner/lab/eviction/ttl-task
setup: |
  mkdir -p /home/learner/lab/eviction/ttl-task
  cd /home/learner/lab/eviction/ttl-task
  cat > ttlsim.awk <<'EOF'
  {
    t++; key = $0
    if (key in expiry && t <= expiry[key]) { hits++ }
    else { misses++; expiry[key] = t + ttl }
  }
  END {
    total = hits + misses
    printf "ttl=%d hits=%d misses=%d total=%d hitrate=%.4f refetch=%d\n", \
      ttl, hits, misses, total, (total ? hits/total : 0), misses
  }
  EOF
  for i in $(seq 1 100); do echo home; done > steady.txt
  : > /tmp/evidence.jsonl
hints:
  - "Parse two fields from one run with awk: set s=$(awk -v ttl=1 -f ttlsim.awk steady.txt) then echo \"$s\" | sed to pull hitrate= and refetch=."
  - "Simpler: sh=$(awk -v ttl=1 -f ttlsim.awk steady.txt | sed 's/.*hitrate=//;s/ refetch=/ /') gives you 'HITRATE REFETCH' in two fields; read them with set -- $sh."
  - "Compute each verdict with awk 'BEGIN{print (a>b)?\"true\":\"false\"}' and cap verdict fresher_costs=... load_drops=..."
checks:
  - name: "The short-TTL numbers were captured"
    run: assert-evidence short >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The long-TTL numbers were captured"
    run: assert-evidence long >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "A longer TTL raised the hit rate"
    run: assert-evidence verdict --where fresher_costs=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "A shorter TTL sent more load to the backend"
    run: assert-evidence verdict --where load_drops=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/eviction/ttl-task
  sh=$(awk -v ttl=1 -f ttlsim.awk steady.txt | sed 's/.*hitrate=//;s/ refetch=/ /')
  lo=$(awk -v ttl=9 -f ttlsim.awk steady.txt | sed 's/.*hitrate=//;s/ refetch=/ /')
  set -- $sh; shr=$1; sref=$2
  set -- $lo; lhr=$1; lref=$2
  cap short hitrate="$shr" refetch="$sref" >/dev/null 2>&1
  cap long  hitrate="$lhr" refetch="$lref" >/dev/null 2>&1
  fc=$(awk -v a="$lhr" -v b="$shr" 'BEGIN{print (a>b)?"true":"false"}')
  ld=$(awk -v a="$sref" -v b="$lref" 'BEGIN{print (a>b)?"true":"false"}')
  cap verdict fresher_costs="$fc" load_drops="$ld" >/dev/null 2>&1
```

## What to carry away

TTL is the cache's second dial, independent of eviction: eviction decides what to drop when you run
out of room, TTL decides when an entry stops being trustworthy regardless of room. A TTL does not make
data fresh -- it bounds how stale you are willing to serve, at most the TTL and not a millisecond less.
A real cache removes expired keys with two cooperating machines, lazy expiry that catches a key on read
so no client is ever served something expired, and an active background sweep that reclaims the memory
of keys nobody reads. And the TTL you pick is a direct trade you can measure: on a steady stream the hit
rate is T/(T+1), so a shorter TTL is fresher data bought with a higher miss rate, and the miss rate is
exactly the load your backend feels. Finally, when space and time meet, volatile-ttl evicts the key
that was about to expire anyway -- sensible, as long as some of your keys actually carry a TTL, because
a volatile-* policy with no timed keys quietly turns into a cache that refuses to write. The last lesson
of the module puts a number on all of this: how to measure a hit rate under a realistic access pattern
and know whether the cache is earning its keep.

```mistakes
- mistake: "Treating a TTL as a guarantee that the cached value is fresh"
  fix: "A TTL only bounds staleness: it caps how old a served copy may be, at most the TTL. The backend can change the instant after you cache, and you will serve the stale copy until expiry. Pick the TTL as the maximum staleness your application tolerates, and if you need stronger freshness, invalidate on write instead of relying on time alone."
- mistake: "Setting a very short TTL to keep data fresh, without pricing the backend load"
  fix: "The miss rate is 1/(T+1) and every miss is a refetch, so halving the TTL roughly doubles the traffic you send to the source -- the exact thing the cache exists to protect. Measure the hit rate at the TTL you are considering and multiply the miss rate by your request rate to see the real backend load before you shorten it."
- mistake: "Configuring a volatile-* eviction policy while setting keys without any TTL"
  fix: "volatile-* only evicts keys that carry a TTL, so with none set there are no candidates and Redis falls back to refusing writes with an error when memory fills -- an outage that looks like a total failure. Use an allkeys-* policy if your keys have no expiry, or ensure the disposable keys carry a TTL so the policy has something to drop."
- mistake: "Relying on the active expiry sweep to remove keys at the exact expiry instant"
  fix: "The active sweep is a probabilistic sample run ten times a second, not an exhaustive scan, so expired keys can linger briefly and the memory they hold is reclaimed only within a bounded lag. Correctness is still fine because lazy expiry deletes an expired key the moment it is read, so no client is served stale -- but do not assume memory frees the instant a TTL passes."
- mistake: "Giving every hot key the same TTL so they all expire together"
  fix: "Synchronised expiry means a fleet of hot keys all miss at the same instant and stampede the backend as one herd. Jitter the TTLs (add a small random spread) so expiries are staggered, and read the stampede module for coalescing and stale-while-revalidate, which fix the moment of expiry rather than just spreading it."
```
