---
id: measuring-hit-rate
title: "Measuring hit rate"
summary: "Hit rate is the one number that says whether a cache is earning its keep, because the miss rate is exactly the load that reaches your backend. But a hit rate measured on the wrong workload is worse than no number at all. This lesson defines hit rate and its economic meaning, then shows why the access pattern decides everything: a uniform-random workload is the pessimal case and a Zipfian (power-law) workload is what real traffic looks like, and the same cache gives wildly different hit rates on each. It measures the hit-rate curve against cache size to find the working set, frames why going from 90 to 99 percent cuts backend load tenfold, and captures the measured hit rate as evidence to assert an invariant rather than a fragile number."
minutes: 32
objectives:
  - "Define hit rate and miss rate and explain why the miss rate is the backend load the cache was built to cut"
  - "Show that the access pattern dominates: a uniform workload is pessimal, a Zipfian workload is realistic, and the same cache scores very differently on each"
  - "Measure the hit-rate curve against cache size and read the working set off its knee"
  - "Explain why a small hit-rate gain near the top (90 to 99 percent) is a large cut in backend load"
  - "Capture a measured hit rate as evidence and assert an invariant over it rather than a value that drifts with the run"
sources:
  - title: "Redis -- INFO and the keyspace hit/miss counters"
    url: https://redis.io/docs/latest/commands/info/
  - title: "Site Reliability Engineering -- Addressing cascading failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "System Design Interview -- An Insider's Guide (Alex Xu)"
    url: https://bytebytego.com/
    kind: book
    note: "Frames cache sizing and hit rate as the first capacity question for a read-heavy service."
  - title: "Zipf's law and the power-law distribution of real access patterns"
    url: https://en.wikipedia.org/wiki/Zipf%27s_law
    kind: reference
    note: "Why a handful of keys take the bulk of the traffic, and why uniform-random benchmarks mislead."
---

Two lessons in, you can pick an eviction policy and set a TTL. This lesson is about the number that
tells you whether any of it worked. A cache has exactly one job -- answer a request without troubling
the backend -- and the fraction of requests it answers is the **hit rate**:

```
hit rate = hits / (hits + misses)
```

The complement, the **miss rate**, is not just "the times the cache failed". It is the fraction of
requests that fell through to your database, your object store, your upstream service -- the load that
actually arrives at the thing the cache exists to protect. If you serve a million requests a second at
a 90% hit rate, the backend feels a hundred thousand a second. Push the hit rate to 99% and the backend
feels ten thousand. The cache's value is measured entirely in the misses it prevented, which is why hit
rate is the first number anyone asks for and the last one you should quote without saying what workload
produced it.

```mermaid The miss rate is the backend's load, spelled backwards
flowchart LR
  REQ["requests in"] --> C{in cache?}
  C -->|hit| H["served locally<br/>backend untouched"]
  C -->|miss| M["fetch from backend<br/>+1 unit of backend load"]
  H --> R["hit rate = hits / total"]
  M --> R
  M --> B["backend load = miss rate x request rate"]
```

## The access pattern decides everything

Here is the trap that makes most cache benchmarks worthless: the hit rate of a cache is not a property
of the cache. It is a property of the cache **and the workload together**, and the workload matters
more. The same cache, same size, same policy, will post a fabulous hit rate on one access pattern and a
dismal one on another. So before you measure, you have to know what you are measuring against, and there
are two patterns worth burning into memory.

**Uniform random** -- every key equally likely -- is the **pessimal** pattern, the worst realistic case
for a cache. If a request is as likely to ask for any one of a million keys as any other, then a cache
holding a thousand of them is holding a thousandth of the universe, and it will hit about a thousandth
of the time no matter how cleverly it evicts. There is no hot set to keep, because nothing is hotter
than anything else. Benchmarks love uniform random because it is easy to generate; it is also almost
never what your traffic looks like, and a cache sized by a uniform benchmark will be sized wrong.

**Zipfian (power-law)** is what real traffic looks like. The frequency of the *k*-th most popular key
is proportional to 1/*k*: the most popular key gets a huge share, the second a half of that, and a long
thin tail of keys get asked for almost never. Web pages, video views, product lookups, DNS names,
words in a language -- all roughly Zipfian. The practical consequence is wonderful for caching: a small
cache that holds just the head of the distribution serves the large majority of requests, because the
large majority of requests are for that same small head. This is why caching works at all in the real
world, and why it barely works in a uniform benchmark.

Generate both over the same key universe and measure the same LRU cache against each. First the tools:
a Zipf generator, a uniform generator, and the exact LRU simulator from the first lesson.

```sh runnable
mkdir -p ~/lab/eviction/measure && cd ~/lab/eviction/measure
cat > zipf.awk <<'EOF'
# emit `count` keys drawn from a Zipf(s) distribution over n keys (k1..kn)
BEGIN {
  srand(seed)
  Z = 0
  for (i = 1; i <= n; i++) { w[i] = 1.0 / (i ^ s); Z += w[i] }
  c[0] = 0
  for (i = 1; i <= n; i++) c[i] = c[i-1] + w[i]
  for (j = 1; j <= count; j++) {
    r = rand() * Z
    lo = 1; hi = n
    while (lo < hi) { mid = int((lo + hi) / 2); if (c[mid] < r) lo = mid + 1; else hi = mid }
    print "k" lo
  }
}
EOF
cat > uniform.awk <<'EOF'
BEGIN { srand(seed); for (j = 1; j <= count; j++) print "k" (int(rand() * n) + 1) }
EOF
cat > sim.awk <<'EOF'
# LRU hit rate: usage awk -v cap=N -f sim.awk trace.txt
{
  key = $0; t++
  if (key in present) hits++
  else {
    misses++
    if (size >= cap) {
      victim = ""
      for (k in present) if (victim == "" || lastuse[k] < bl) { victim = k; bl = lastuse[k] }
      delete present[victim]; delete lastuse[victim]; size--
    }
    present[key] = 1; size++
  }
  lastuse[key] = t
}
END { total = hits + misses; printf "cap=%d hitrate=%.4f\n", cap, (total ? hits/total : 0) }
EOF
awk -v n=200 -v s=1.2 -v count=5000 -v seed=1 -f zipf.awk    > zipf.txt
awk -v n=200             -v count=5000 -v seed=1 -f uniform.awk > uniform.txt
echo "the head of the Zipf trace carries most of the traffic:"
sort zipf.txt | uniq -c | sort -rn | head -5
```

The five most popular keys already account for a large slice of the five thousand requests, exactly the
head-heavy shape caching feeds on. Now run the same LRU cache, holding 40 of the 200 keys, against each
trace:

```console runnable
$ cd ~/lab/eviction/measure
$ awk -v cap=40 -f sim.awk zipf.txt
cap=40 hitrate=0.7526
$ awk -v cap=40 -f sim.awk uniform.txt
cap=40 hitrate=0.2048
```

Same cache, same size, same policy. On the Zipfian trace the hit rate is high -- the cache holds the
hot head that most requests want. On the uniform trace it is roughly the cache's share of the key space,
around 40/200, because nothing is hot and holding a fifth of the keys hits about a fifth of the time.
The cache did not change. The workload did, and the workload is most of the answer. Quote a hit rate
without naming the workload and you have quoted a number that means nothing.

## The hit-rate curve and the working set

A cache's hit rate rises as you give it more room, but not evenly, and the shape of that rise tells you
how big the cache should be. Measure the Zipfian trace at a small cache and a large one:

```console runnable
$ cd ~/lab/eviction/measure
$ awk -v cap=20 -f sim.awk zipf.txt
cap=20 hitrate=0.6284
$ awk -v cap=120 -f sim.awk zipf.txt
cap=120 hitrate=0.9136
```

The hit rate climbs as the cache grows, because a bigger cache reaches further down the popularity
distribution and catches more of the tail. But the climb is steep at first and then flattens: the first
slots buy you the blazing-hot head and pay for themselves many times over, while later slots buy ever
colder keys that are asked for ever less often. Plot hit rate against cache size and you get a curve
that rises fast and then bends -- the **miss-ratio curve** -- and the bend, the **knee**, is the size of
your **working set**: the set of keys hot enough to be worth holding. Size the cache to the knee and you
have bought almost all the hit rate there is to buy; spend past it and you are paying for RAM to hold
cold keys that barely move the number.

```mermaid The hit-rate curve: steep to the working set, flat past it
flowchart LR
  S0["tiny cache<br/>holds nothing hot"] --> S1["cache ~ working set<br/>(the knee)"]
  S1 --> S2["cache >> working set<br/>holding cold keys"]
  S0 -. "hit rate rises fast" .-> S1
  S1 -. "hit rate barely moves" .-> S2
  S1 --> NOTE["size the cache to the knee:<br/>almost all the hit rate,<br/>none of the waste"]
```

This is also why the top of the curve is where the money is, counter-intuitively. Going from a 50% to a
60% hit rate sounds like the same win as going from 90% to 99%, but it is not. The number that matters
is the miss rate, and that is the backend load. 50% to 60% cuts the miss rate from 0.50 to 0.40 -- a
20% reduction in backend load. 90% to 99% cuts the miss rate from 0.10 to 0.01 -- a **tenfold**
reduction. Each nine you add to the hit rate near the top divides your backend load by ten. That is why
teams fight so hard for the last few points of hit rate on a hot cache: the points are cheap to state
and enormous in what they remove from the backend.

```mermaid A point of hit rate near the top is worth ten near the middle
flowchart TB
  A["50% -> 60% hit rate"] --> A2["miss rate 0.50 -> 0.40<br/>backend load -20%"]
  B["90% -> 99% hit rate"] --> B2["miss rate 0.10 -> 0.01<br/>backend load /10"]
```

## What a real cache counts

Redis keeps the two counters for you, over the whole server, in `INFO stats`: `keyspace_hits` and
`keyspace_misses`. The hit rate is one divided by their sum. Drive a few hits and misses and read it
off:

```console runnable
$ docker run -d --name cache redis:7-alpine redis-server
f3beecf6f89a0d5a10b15867b98fcb7a727bfd0b9449dbaab9fb345624c2a89f
$ wait-for "docker exec cache redis-cli ping" --timeout 20
```

```console runnable
$ docker exec cache redis-cli mset a 1 b 2 c 3
OK
$ for k in a b c a b missing1 missing2; do docker exec cache redis-cli get $k >/dev/null; done
$ docker exec cache redis-cli info stats | grep -E 'keyspace_(hits|misses)'
keyspace_hits:5
keyspace_misses:2
```

Two cautions about that number, and they are the methodology of this whole lesson. First, those
counters are **cumulative since the server started**, so the hit rate they give is the all-time
average, dominated by whatever the traffic was doing hours ago. To measure the hit rate *now*, you read
the counters, wait a window, read them again, and divide the deltas -- the rate over the window, not the
lifetime. Second, a **cold cache** -- just started, or just flushed -- hits nothing, because every first
request for a key is necessarily a miss (a **compulsory miss**, the one kind no policy and no size can
prevent). Measuring a cache's hit rate in its first seconds tells you about the warm-up, not the
steady state. Warm the cache, then measure over a window, then quote the number with the workload it
came from.

```console runnable
$ docker rm -f cache
cache
```

A last honesty check, because hit rate is so often quoted as if it were the whole story. Hit rate
weights every miss equally, and misses are not equal. If your cheap, fast keys miss often and your one
ruinously expensive query always hits, a mediocre hit rate can hide a great outcome; if it is the other
way round, a great hit rate can hide a disaster. Hit rate is the right first number and a dangerous last
one -- when a miss's cost varies a lot, measure the backend load or the latency the misses actually
caused, not just how many there were.

```quiz
id: mh-why-hitrate
question: "Why is the miss rate, not just the hit rate, the number that describes a cache's effect on the rest of the system?"
options:
  - text: "The miss rate times the request rate is exactly the load that falls through to the backend, so the miss rate is the backend load the cache was built to cut"
    correct: true
  - text: "The miss rate counts errors, so it measures the cache's reliability"
    correct: false
  - text: "The miss rate is easier to compute than the hit rate"
    correct: false
  - text: "The miss rate measures memory usage, which is the cache's real cost"
    correct: false
explain: "A cache exists to keep requests off the backend, and every miss is one request that reached the backend anyway. So the miss rate -- one minus the hit rate -- multiplied by the request rate is the load the backend actually feels. That is why a jump from a 90% to a 99% hit rate matters so much: it does not add 9 points of anything, it divides the backend load by ten. Hit rate and miss rate are the same measurement, but the miss rate is the one denominated in the units the backend cares about."
```

```quiz
id: mh-pattern
question: "You measure an LRU cache holding 40 of 200 keys and get a 75% hit rate on one trace and a 20% hit rate on another. The cache is identical. What explains the gap?"
options:
  - text: "The access pattern: a Zipfian trace concentrates requests on a hot head the cache can hold (high hit rate), while a uniform-random trace spreads requests evenly so the cache hits about its share of the key space, 40/200 (low hit rate)"
    correct: true
  - text: "One trace triggered a bug in the eviction policy"
    correct: false
  - text: "The 20% run must have had a smaller cache that was misconfigured"
    correct: false
  - text: "Hit rate is random, so two runs naturally differ this much"
    correct: false
explain: "Hit rate is a property of the cache and the workload together, and the workload dominates. Under a Zipfian pattern a few keys take most of the traffic, so a small cache holding that head serves the majority -- the realistic, caching-friendly case. Under uniform random nothing is hot, so a cache holding 40 of 200 keys hits roughly 40/200 of the time no matter how it evicts -- the pessimal case. This is why a hit rate quoted without its workload is meaningless, and why a cache sized on a uniform benchmark is sized for a workload you do not have."
```

```quiz
id: mh-curve
question: "You plot hit rate against cache size for a Zipfian workload and the curve rises steeply, then bends and flattens. What is the bend, and what should you do with it?"
options:
  - text: "The knee marks the working set -- the keys hot enough to be worth holding; size the cache near the knee to capture almost all the hit rate without paying RAM for cold keys past it"
    correct: true
  - text: "The bend is a measurement artifact; the true curve is a straight line"
    correct: false
  - text: "The bend means the cache is full; you must always size above it"
    correct: false
  - text: "The bend is where the eviction policy switches from LRU to LFU automatically"
    correct: false
explain: "The first cache slots buy the hottest keys and pay off enormously; each later slot buys a colder key asked for less often, so the hit rate's climb slows and the curve flattens. The knee is the working-set size -- the point past which extra memory holds keys too cold to move the number. Sizing to the knee captures nearly all the achievable hit rate at the least memory, and the flat region past it is money spent caching things nobody asks for. The curve, not a single number, is what tells you how big the cache should be."
```

```quiz
id: mh-nines
question: "Why do teams fight for the jump from a 90% to a 99% hit rate harder than for 50% to 60%, when both are a 10-point gain?"
options:
  - text: "Because the miss rate is the backend load: 50 to 60 percent cuts it from 0.50 to 0.40 (a fifth less), while 90 to 99 percent cuts it from 0.10 to 0.01 (a tenth of what it was) -- each nine near the top divides backend load by ten"
    correct: true
  - text: "Because 99% is a round number that looks good on a dashboard"
    correct: false
  - text: "Because hit rate above 90% is free, while below it costs memory"
    correct: false
  - text: "They are equal gains; the preference is irrational"
    correct: false
explain: "The ten points are equal only in the hit-rate column, which is not the column that matters. Backend load is the miss rate, and 90 to 99 percent takes the miss rate from 0.10 to 0.01 -- a tenfold reduction in the traffic reaching the backend -- while 50 to 60 percent takes it from 0.50 to 0.40, barely a fifth off. Near the top, each additional nine of hit rate removes an order of magnitude of backend load, which is why the last few points on a hot cache are worth the fight."
```

```quiz
id: mh-measure-window
question: "You read Redis's keyspace_hits and keyspace_misses right after the server started and compute a 30% hit rate. Why is that number misleading, and how should you measure?"
options:
  - text: "The counters are cumulative from startup and the cache is still cold (every first touch is a compulsory miss), so the number reflects warm-up, not steady state; read the counters, wait a window, read again, and divide the deltas after the cache has warmed"
    correct: true
  - text: "The number is fine; a hit rate is a hit rate regardless of when you read it"
    correct: false
  - text: "Redis resets the counters every second, so you caught them mid-reset"
    correct: false
  - text: "You must restart Redis to get an accurate hit rate"
    correct: false
explain: "keyspace_hits and keyspace_misses accumulate from server start, so dividing them gives the all-time average, heavily weighted by a cold cache's unavoidable compulsory misses -- every key's first request must miss. Measured in the first seconds, that is a warm-up number, not the steady state. To get the current hit rate, snapshot the counters, let a window elapse with the cache warm, snapshot again, and divide the differences. And always say which workload produced it."
```

## Prove it with a check

Grade the invariants, not the numbers. The exact hit rates depend on the generator and the machine, but
two relationships hold anywhere: a Zipfian workload beats a uniform one at the same cache size, and a
larger cache beats a smaller one on the same workload. Measure both and record verdicts.

```task
id: mh-measure-and-capture
title: "Measure hit rate under a realistic pattern and capture it"
goal: |
  Work in `/home/learner/lab/eviction/measure-task`. The setup writes the Zipf generator `zipf.awk`,
  the uniform generator `uniform.awk`, and the LRU simulator `sim.awk` into the folder, and truncates
  `/tmp/evidence.jsonl`.

  Measure the hit rate two ways and show what drives it:

  1. Generate a Zipfian trace: 5000 keys over a 200-key universe, `s=1.2`, `seed=1`, into `zipf.txt`.
     Generate a uniform trace with the same `n`, `count` and `seed` into `uniform.txt`.
  2. Run `sim.awk` with `cap=40` over each. Record the Zipf hit rate with `cap zipf hitrate=<v>` and the
     uniform hit rate with `cap uniform hitrate=<v>`.
  3. Run `sim.awk` over `zipf.txt` at `cap=20` and at `cap=120`. Record them with
     `cap curve small=<v> large=<v>`.
  4. Compute two booleans and record them with `cap verdict pattern_wins=<t|f> size_helps=<t|f>`:
     - `pattern_wins` is true when the Zipf hit rate at cap 40 is greater than the uniform hit rate at cap 40.
     - `size_helps` is true when the cap-120 hit rate is greater than the cap-20 hit rate on the Zipf trace.

  Both are true on any machine: the Zipf head is cacheable where a uniform spread is not, and a bigger
  cache reaches further down the distribution.
folder: /home/learner/lab/eviction/measure-task
setup: |
  mkdir -p /home/learner/lab/eviction/measure-task
  cd /home/learner/lab/eviction/measure-task
  cat > zipf.awk <<'EOF'
  BEGIN {
    srand(seed)
    Z = 0
    for (i = 1; i <= n; i++) { w[i] = 1.0 / (i ^ s); Z += w[i] }
    c[0] = 0
    for (i = 1; i <= n; i++) c[i] = c[i-1] + w[i]
    for (j = 1; j <= count; j++) {
      r = rand() * Z
      lo = 1; hi = n
      while (lo < hi) { mid = int((lo + hi) / 2); if (c[mid] < r) lo = mid + 1; else hi = mid }
      print "k" lo
    }
  }
  EOF
  cat > uniform.awk <<'EOF'
  BEGIN { srand(seed); for (j = 1; j <= count; j++) print "k" (int(rand() * n) + 1) }
  EOF
  cat > sim.awk <<'EOF'
  {
    key = $0; t++
    if (key in present) hits++
    else {
      misses++
      if (size >= cap) {
        victim = ""
        for (k in present) if (victim == "" || lastuse[k] < bl) { victim = k; bl = lastuse[k] }
        delete present[victim]; delete lastuse[victim]; size--
      }
      present[key] = 1; size++
    }
    lastuse[key] = t
  }
  END { total = hits + misses; printf "cap=%d hitrate=%.4f\n", cap, (total ? hits/total : 0) }
  EOF
  : > /tmp/evidence.jsonl
hints:
  - "Generate: awk -v n=200 -v s=1.2 -v count=5000 -v seed=1 -f zipf.awk > zipf.txt and the uniform one without s."
  - "Pull the hit rate off a run with: z=$(awk -v cap=40 -f sim.awk zipf.txt | sed 's/.*hitrate=//')."
  - "Compute each verdict with awk 'BEGIN{print (a>b)?\"true\":\"false\"}' and cap verdict pattern_wins=... size_helps=..."
checks:
  - name: "The Zipf hit rate was captured"
    run: assert-evidence zipf >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The uniform hit rate was captured"
    run: assert-evidence uniform >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The cache-size curve was captured"
    run: assert-evidence curve >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The Zipfian workload beat the uniform one at the same size"
    run: assert-evidence verdict --where pattern_wins=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "A larger cache beat a smaller one on the same workload"
    run: assert-evidence verdict --where size_helps=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/eviction/measure-task
  awk -v n=200 -v s=1.2 -v count=5000 -v seed=1 -f zipf.awk > zipf.txt
  awk -v n=200 -v count=5000 -v seed=1 -f uniform.awk > uniform.txt
  z=$(awk -v cap=40 -f sim.awk zipf.txt | sed 's/.*hitrate=//')
  u=$(awk -v cap=40 -f sim.awk uniform.txt | sed 's/.*hitrate=//')
  sm=$(awk -v cap=20 -f sim.awk zipf.txt | sed 's/.*hitrate=//')
  lg=$(awk -v cap=120 -f sim.awk zipf.txt | sed 's/.*hitrate=//')
  cap zipf hitrate="$z" >/dev/null 2>&1
  cap uniform hitrate="$u" >/dev/null 2>&1
  cap curve small="$sm" large="$lg" >/dev/null 2>&1
  pw=$(awk -v a="$z" -v b="$u" 'BEGIN{print (a>b)?"true":"false"}')
  sh=$(awk -v a="$lg" -v b="$sm" 'BEGIN{print (a>b)?"true":"false"}')
  cap verdict pattern_wins="$pw" size_helps="$sh" >/dev/null 2>&1
```

## What to carry away

Hit rate is the scoreboard for a cache, and the miss rate behind it is the load the backend feels, so a
point of hit rate near the top is worth ten near the middle -- each nine divides the backend load by
ten. But the hit rate is never the cache's number alone: it belongs to the cache and the workload
together, and the workload wins. A uniform-random pattern is the pessimal case that makes any cache look
useless; a Zipfian pattern, which is what real traffic is, concentrates the load on a small hot head
that a small cache can hold, which is the whole reason caching works. Measure the hit rate against cache
size and the curve's knee is your working set -- the right size to build. And measure honestly: over a
window rather than cumulatively, on a warm cache rather than a cold one, with the workload named, and
with an eye on the cost of a miss and not only the count, because a hit rate that weights a cheap miss
the same as a ruinous one can flatter or betray you. That closes the eviction-policies module: you can
choose what to drop, decide when an entry stops being true, and now measure whether the whole
arrangement earned its keep.

```mistakes
- mistake: "Benchmarking a cache with a uniform-random access pattern"
  fix: "Uniform random is the pessimal, unrealistic case -- it has no hot set, so the hit rate collapses to roughly the cache's share of the key space and the cache looks useless. Real traffic is Zipfian, with a small hot head that a small cache serves. Benchmark with a power-law trace that matches your actual popularity distribution, or you will size the cache for a workload you do not have."
- mistake: "Quoting a hit rate without saying what workload produced it"
  fix: "Hit rate is a property of the cache and the workload together, and the same cache scores wildly differently on different patterns. A hit rate with no workload attached is not a measurement, it is a number. Always state the access pattern, the cache size and the measurement window alongside it."
- mistake: "Chasing a bigger cache past the knee of the hit-rate curve"
  fix: "The curve rises steeply to the working set and then flattens, so memory spent past the knee holds cold keys that barely move the hit rate. Plot hit rate against size, find the knee, and size to it. Past that point you are buying RAM to cache things almost nobody asks for; spend the budget on a second cache tier or a different problem."
- mistake: "Reading Redis's cumulative keyspace_hits/misses as the current hit rate"
  fix: "Those counters accumulate from server start, so dividing them gives the all-time average, dominated by old traffic and cold-start compulsory misses. Snapshot the counters, wait a window with the cache warm, snapshot again, and divide the deltas to get the hit rate now. Measuring in the first seconds reports the warm-up, not the steady state."
- mistake: "Treating hit rate as the whole story when misses cost very different amounts"
  fix: "Hit rate weights every miss equally, but a miss on a cheap key and a miss on a ruinous query are not equal load. A healthy hit rate can hide a disaster if the expensive keys are the ones missing. When miss cost varies a lot, measure the backend load or the latency the misses actually caused, and use hit rate as the first number, not the last."
```
