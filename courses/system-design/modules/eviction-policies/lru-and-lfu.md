---
id: lru-and-lfu
title: "LRU and LFU"
summary: "A cache is a box that is always too small, so the only question that matters is which entry to throw out when a new one arrives. LRU bets on recency -- the key you touched longest ago is the key you want least -- and LFU bets on frequency -- the key you have asked for fewest times is the one to drop. This lesson runs both against the same access trace, shows the workload where they diverge hardest (a scan that sweeps the cache clean under LRU but leaves the hot set untouched under LFU), and names the flaw each one carries: LRU has no memory of popularity, and LFU has no memory of time."
minutes: 32
objectives:
  - "State the eviction question a bounded cache must answer on every miss, and why Belady's optimal is the unreachable baseline"
  - "Define LRU and LFU precisely and say what each one assumes about the future from the past"
  - "Run LRU and LFU against the same trace and read the hit rate each produces"
  - "Reproduce a scan-heavy workload where LRU collapses and LFU survives, and explain the scan-resistance it shows"
  - "Name the failure mode of each policy: LRU's blindness to popularity, LFU's blindness to time, and the decay that fixes the latter"
sources:
  - title: "Redis -- Key eviction"
    url: https://redis.io/docs/latest/develop/reference/eviction/
  - title: "ARC: A Self-Tuning, Low Overhead Replacement Cache (Megiddo and Modha, FAST 2003)"
    url: https://www.usenix.org/legacy/events/fast03/tech/full_papers/megiddo/megiddo.pdf
resources:
  - title: "System Design Interview -- An Insider's Guide (Alex Xu)"
    url: https://bytebytego.com/
    kind: book
    note: "The cache chapter frames eviction as the core decision of any bounded store."
  - title: "A study of replacement algorithms for a virtual-storage computer (Belady, 1966)"
    url: https://ieeexplore.ieee.org/document/5388441
    kind: reference
    note: "The optimal offline policy -- evict the entry used farthest in the future -- that every real policy approximates."
---

A cache is defined by the thing it does not have: room. If it had room for everything it would be
the database, not a cache. So the entire design of a cache comes down to one decision, made over and
over, on every miss once the cache is full: a new entry needs a slot, every slot is taken, which one
do you throw out? That decision is the **eviction policy**, and it is the only knob that separates a
cache that earns its keep from one that is a slower, lossier copy of your backend.

There is a provably best answer, and you cannot use it. Belady's optimal policy says: evict the
entry whose next use is **farthest in the future**. If you knew the whole future stream of requests
you would always drop the key you will need last, and no policy could beat you. The catch is in the
"if". You do not know the future, so every real policy is a guess about the future built from the
past, and the two guesses that have survived fifty years of practice are the two in this lesson. LRU
guesses that the recent past predicts the near future. LFU guesses that the frequent past does. They
are both right, on different workloads, and the gap between them is where the interesting failures
live.

## The two bets

**LRU -- Least Recently Used.** Order every entry by the last time it was touched. On a miss, evict
the entry at the cold end, the one touched longest ago. The assumption is **temporal locality**: if
you used something recently you will probably use it again soon, and if you have not touched
something in a long time you have probably moved on. This is true of an astonishing range of real
workloads -- a user scrolling a feed, a loop walking an array, a service hitting the same hot rows --
which is why LRU is the default almost everywhere.

**LFU -- Least Frequently Used.** Count how many times each entry has been requested. On a miss,
evict the entry with the lowest count. The assumption is **popularity**: a key asked for a thousand
times is more valuable than a key asked for once, regardless of when either was last touched. LFU
shines when there is a stable hot set that is genuinely more popular than everything around it, even
when that hot set is interrupted by bursts of one-off traffic.

```mermaid A miss needs a victim; the policy is which end you drop from
flowchart TB
  MISS["Miss: new key needs a slot,<br/>cache is full"] --> Q{Which policy?}
  Q -->|LRU| L["Evict the key touched<br/>longest ago<br/>(cold end of recency order)"]
  Q -->|LFU| F["Evict the key with the<br/>lowest request count<br/>(cold end of frequency order)"]
  Q -->|Belady optimal| B["Evict the key used<br/>farthest in the future<br/>(needs the future; unreachable)"]
```

The difference is one word in the ordering -- *recently* versus *frequently* -- and on a steady
workload the two often agree, because a key you ask for often is usually also a key you asked for
recently. The reason both policies exist is the workload where that correlation breaks.

## Where they diverge: the scan

The classic workload that splits them is a **scan**: a burst of accesses to many keys, each touched
once, that has nothing to do with the hot set you actually care about. A batch job walks a million
rows. A crawler sweeps every page. A `SELECT *` with no `WHERE` reads the whole table into the cache.
The scan keys are useless -- you will never ask for them again -- but to LRU they look exactly like
the hottest thing in the world, because they are the most *recent* thing. LRU dutifully evicts your
hot set to make room for garbage it will never serve again. This is **cache pollution**, and it is
the single most common way a cache's hit rate falls off a cliff in production.

LFU is immune to this, and the reason is the whole point. A scan key has been requested exactly once,
so its frequency count is 1. Your hot keys have counts in the hundreds. When the scan needs a slot,
LFU evicts another count-1 scan key, never a hot key -- the hot set is protected by its own history.
This property has a name: **scan resistance**. LFU has it; plain LRU does not.

```mermaid The scan sweeps LRU clean and leaves LFU's hot set standing
flowchart LR
  subgraph before["Cache before the scan"]
    H["hot set<br/>h1..h20, used 100x each"]
  end
  before --> SCAN["Scan: c1..c500,<br/>each used once"]
  SCAN --> LRU["LRU after:<br/>only recent scan keys<br/>hot set evicted"]
  SCAN --> LFU["LFU after:<br/>hot set survives<br/>(count 100 >> count 1),<br/>scan keys churn in one slot"]
  LRU --> R1["Replay hot set:<br/>all misses"]
  LFU --> R2["Replay hot set:<br/>all hits"]
```

We will not argue about this on a whiteboard. We will run both policies over the exact same trace and
read the hit rates off.

## Two policies, one trace

Build a tiny but exact cache simulator. It reads a trace of one key per line, keeps at most `cap`
entries, and on a miss evicts a victim chosen by the policy: for LRU the entry with the smallest
last-use time, for LFU the entry with the smallest request count (ties broken by least-recently-used,
which is what real LFU implementations do). It also tracks the hit rate over the **tail** of the
trace -- the last `tail` accesses -- so we can look at the replay phase on its own, where the two
policies disagree most.

```sh runnable
mkdir -p ~/lab/eviction && cd ~/lab/eviction
cat > sim.awk <<'EOF'
# usage: awk -v cap=N -v policy=lru|lfu -v tail=K -f sim.awk trace.txt
{
  t++; key = $0
  if (key in present) { hits++; hit = 1 }
  else {
    misses++; hit = 0
    if (size >= cap) {
      victim = ""
      if (policy == "lru") {
        for (k in present) if (victim == "" || lastuse[k] < bl) { victim = k; bl = lastuse[k] }
      } else {                                  # lfu, tie-break on least-recently-used
        for (k in present)
          if (victim == "" || freq[k] < bf || (freq[k] == bf && lastuse[k] < bl)) {
            victim = k; bf = freq[k]; bl = lastuse[k]
          }
      }
      delete present[victim]; delete freq[victim]; delete lastuse[victim]; size--
    }
    present[key] = 1; size++
  }
  freq[key]++; lastuse[key] = t
  hm[t] = hit
}
END {
  total = hits + misses
  start = total - tail + 1; if (start < 1) start = 1
  th = 0; tc = 0
  for (i = start; i <= total; i++) { tc++; th += hm[i] }
  printf "policy=%s cap=%d hits=%d misses=%d total=%d hitrate=%.4f tail_hitrate=%.4f\n", \
    policy, cap, hits, misses, total, (total ? hits/total : 0), (tc ? th/tc : 0)
}
EOF
cat > gen.sh <<'EOF'
#!/bin/sh
# warm the hot set, run a long scan, then replay the hot set
for r in $(seq 1 10); do for h in $(seq 1 20); do echo "h$h"; done; done
for c in $(seq 1 500); do echo "c$c"; done
for r in $(seq 1 10); do for h in $(seq 1 20); do echo "h$h"; done; done
EOF
sh gen.sh > trace.txt
wc -l trace.txt
```

The trace is 900 accesses: 200 to warm a hot set of 20 keys, 500 one-shot scan keys, then 200 more to
the same hot set. The cache holds 50 entries -- big enough for the whole hot set with room to spare,
far too small for the scan. Run LRU first:

```console runnable
$ cd ~/lab/eviction
$ awk -v cap=50 -v policy=lru -v tail=200 -f sim.awk trace.txt
policy=lru cap=50 hits=360 misses=540 total=900 hitrate=0.4000 tail_hitrate=0.9000
```

Now LFU, same cache size, same trace, same tail window:

```console runnable
$ cd ~/lab/eviction
$ awk -v cap=50 -v policy=lfu -v tail=200 -f sim.awk trace.txt
policy=lfu cap=50 hits=380 misses=520 total=900 hitrate=0.4222 tail_hitrate=1.0000
```

The overall hit rates are close -- both policies breeze through the warm phase and both miss every
one-shot scan key, because a key seen for the first time is a miss under any policy. The story is in
the **tail**, the 200-access replay of the hot set after the scan. Under LRU the scan evicted all 20
hot keys, so the first round of the replay is 20 straight misses and the tail hit rate lands near
0.90. Under LFU the hot keys carried counts near 100 while every scan key sat at 1, so not one hot key
was evicted -- the replay is a clean sweep of hits and the tail hit rate is 1.00. Same cache, same
trace, and LFU kept serving the thing you cared about straight through a scan that wiped LRU out.

## The flaw each one carries

Neither policy is the answer, and knowing why is the difference between picking one and worshipping
it.

**LRU is blind to popularity.** It cannot tell your hottest key from a one-shot scan key once the
scan key is more recent, because recency is the only thing it records. The scan above is exactly this
blindness made visible. Real systems blunt it with tricks -- segmented LRU, a small "probationary"
list that new keys must prove themselves in before they reach the protected list, which is most of
what makes LRU variants scan-resistant -- but plain LRU walks straight into the scan every time.

**LFU is blind to time**, and its failure is subtler and nastier. A frequency count never forgets.
A key that was blisteringly hot last week -- say a news story that got a million hits on launch day --
carries a count of a million forever. Today nobody wants it, but its count towers over every genuinely
hot key of the moment, so LFU refuses to evict it and instead throws out the keys people actually need
now. Yesterday's hot set becomes a permanent squatter. This is **cache pollution by stale frequency**,
and it is why naive LFU is rare in production.

```mermaid The life of an LFU counter, and why it needs decay
stateDiagram-v2
  [*] --> Rising: key gets hot, count climbs
  Rising --> Squatting: traffic moves on,<br/>count stays sky-high
  Squatting --> Squatting: never evicted<br/>(count still highest),<br/>pollutes the cache
  Squatting --> Falling: decay halves idle counts<br/>over time
  Falling --> [*]: count drops below<br/>the live hot set, evicted
```

The fix is **decay** (also called aging): periodically halve, or otherwise shrink, the counts of keys
that have not been touched, so an old hot key fades and the current hot set can overtake it. This turns
pure LFU into something that respects both frequency *and* recency -- which, not coincidentally, is the
direction every good modern policy has converged on. Redis's LFU does exactly this with its
`lfu-decay-time`, and the cache world's current favourites, like W-TinyLFU, are explicitly a blend of a
frequency estimate and a recency admission filter. The two bets in this lesson are not rivals so much
as the two ingredients every real policy mixes.

## How a real cache spells this

Redis is a cache you can hold in your hand, and its eviction is one config line. `maxmemory` sets the
ceiling and `maxmemory-policy` picks the rule applied when a write would cross it. The `allkeys-*`
policies consider every key; the `volatile-*` policies only consider keys that carry a TTL, which the
next lesson is about.

```console runnable
$ docker run -d --name cache redis:7-alpine \
    redis-server --maxmemory 3mb --maxmemory-policy allkeys-lru
3feed3eda666a814dd8768405bc467b8c3407162e3f9ec91ff796bd44430c758
$ wait-for "docker exec cache redis-cli ping" --timeout 20
```

```console runnable
$ docker exec cache redis-cli config get maxmemory-policy
maxmemory-policy
allkeys-lru
$ docker exec cache redis-cli config set maxmemory-policy allkeys-lfu
OK
$ docker exec cache redis-cli config get maxmemory-policy
maxmemory-policy
allkeys-lfu
```

Two facts about the real thing that the simulator glosses over. First, production LRU and LFU are
**approximate**, not exact. Keeping a perfectly ordered recency list or an exact count for millions of
keys costs memory the cache would rather spend on data, so Redis samples a handful of keys
(`maxmemory-samples`, default 5) and evicts the best victim among the sample. It is a good-enough LRU,
not a true one, and the same for LFU. Second, Redis's LFU counter is not a raw count at all but a
logarithmic, probabilistic counter (`lfu-log-factor`) that saturates, precisely so that a key with a
billion hits does not become an un-evictable immortal -- the decay and the log scale together are the
real-world fix for LFU's blindness to time.

```console runnable
$ docker rm -f cache
cache
```

```quiz
id: ll-eviction-question
question: "What single decision defines an eviction policy, and what is the unreachable ideal it approximates?"
options:
  - text: "Which entry to evict when a full cache takes a miss; the ideal is Belady's optimal -- evict the entry used farthest in the future -- which needs the future and so cannot be run online"
    correct: true
  - text: "How large to make the cache; the ideal is a cache big enough to hold the whole dataset"
    correct: false
  - text: "How long to keep an entry before it expires; the ideal is never expiring anything"
    correct: false
  - text: "Which backend to read from on a miss; the ideal is the fastest backend"
    correct: false
explain: "A cache is bounded by definition, so on every miss against a full cache it must choose a victim, and that choice is the policy. The provably optimal choice is to evict whatever will be used farthest in the future (Belady), which would beat every other policy -- but it requires knowing the future request stream, so it exists only as an offline benchmark. Every real policy, LRU and LFU included, is a guess about the future built from the past; sizing and TTL are separate decisions."
```

```quiz
id: ll-recency-vs-frequency
question: "LRU and LFU both order entries and evict from the cold end. What does each one order by, and what does each assume?"
options:
  - text: "LRU orders by last-use time and assumes temporal locality (recent implies soon again); LFU orders by request count and assumes popularity (frequent implies valuable)"
    correct: true
  - text: "LRU orders by request count and LFU by last-use time; the names are historical and reversed"
    correct: false
  - text: "Both order by last-use time; LFU just uses a longer window"
    correct: false
  - text: "LRU orders by insertion time and LFU by size; neither looks at access history"
    correct: false
explain: "LRU keeps a recency order and drops the entry touched longest ago, betting that what you used recently you will use again soon. LFU keeps a frequency count and drops the least-requested entry, betting that a key asked for often is worth more than one asked for rarely regardless of when. The bets are different and each is right on a different workload, which is exactly why both policies survive."
```

```quiz
id: ll-scan
question: "A batch job scans a million one-shot keys through a cache holding a hot set of a few hundred keys. What happens under plain LRU versus LFU, and why?"
options:
  - text: "LRU evicts the hot set because the scan keys are the most recent thing it sees (cache pollution); LFU keeps the hot set because each scan key has count 1 while hot keys have high counts (scan resistance)"
    correct: true
  - text: "Both evict the hot set, because a scan always wins against any policy"
    correct: false
  - text: "LRU keeps the hot set because it was there first; LFU evicts it because the scan keys are newer"
    correct: false
  - text: "Neither is affected, because a scan touches each key only once so nothing is evicted"
    correct: false
explain: "To LRU a scan key looks like the hottest thing alive -- it is the most recently touched -- so LRU evicts the genuine hot set to cache garbage it will never serve again. That is cache pollution, and it is the most common way a hit rate collapses in production. LFU sees each scan key as a count of 1, far below the hot set's counts, so it evicts scan keys against each other and leaves the hot set standing. That protection is scan resistance, the single biggest practical difference between the two."
```

```quiz
id: ll-lfu-stale
question: "What is LFU's characteristic failure, the one that keeps naive LFU out of production, and how is it fixed?"
options:
  - text: "A once-hot key keeps a towering count forever, so LFU refuses to evict it long after traffic moved on; decay (aging) periodically shrinks idle counts so the current hot set can overtake the squatter"
    correct: true
  - text: "LFU evicts the hot set on every scan; the fix is a probationary list"
    correct: false
  - text: "LFU counts overflow and wrap to zero; the fix is a larger integer type"
    correct: false
  - text: "LFU cannot handle more than a few thousand keys; the fix is sharding"
    correct: false
explain: "A plain frequency count never forgets, so yesterday's viral key carries a count that dwarfs today's genuinely hot keys and becomes an un-evictable squatter that pollutes the cache. The fix is decay: periodically halve or shrink the counts of untouched keys so stale popularity fades. This makes LFU respect recency as well as frequency -- Redis does it with lfu-decay-time plus a logarithmic saturating counter, and modern policies like W-TinyLFU blend a decayed frequency estimate with a recency filter for the same reason."
```

```quiz
id: ll-approximate
question: "Why does a production cache like Redis use approximate LRU/LFU (sampling a few keys) rather than an exact recency list or exact counts?"
options:
  - text: "An exact global ordering or exact per-key count costs memory and bookkeeping the cache would rather spend on cached data; sampling a handful of keys and evicting the best victim among them is almost as good for a fraction of the cost"
    correct: true
  - text: "Exact LRU gives wrong answers, so approximation is more correct"
    correct: false
  - text: "Sampling is required to make eviction thread-safe; exact ordering cannot be locked"
    correct: false
  - text: "Approximation lets the cache hold more keys than exact policies, which cap the key count"
    correct: false
explain: "Maintaining a perfectly ordered recency list or an exact count for millions of keys burns memory and CPU on metadata instead of on the data the cache exists to hold. Redis samples maxmemory-samples keys (default 5) and evicts the best candidate in the sample -- a good-enough LRU or LFU that tracks the exact policy closely while costing a few bytes per key. It is the same engineering trade as a histogram versus a full sorted sample: give up exactness you do not need for a cost you cannot afford."
```

## Prove it with a check

Grade the invariant, not the numbers. The absolute hit rates depend on the trace, but one
relationship holds on any machine for this scan-heavy workload: after the scan, LFU has protected the
hot set and LRU has not, so **LFU's tail (replay) hit rate is strictly higher than LRU's**. Compute
both from the same trace, record a verdict, and assert on the verdict.

```task
id: ll-scan-resistance
title: "Run LRU and LFU against one trace and show scan resistance"
goal: |
  Work in `/home/learner/lab/eviction/scan`. The setup writes the exact cache simulator `sim.awk` and
  the trace generator `gen.sh` from the walkthrough into the folder, generates `trace.txt`, and
  truncates `/tmp/evidence.jsonl`.

  The trace warms a hot set of 20 keys, runs a 500-key one-shot scan, then replays the same 20 hot
  keys. The cache holds 50 entries. Run both policies over it and show that LFU survives the scan:

  1. Run `sim.awk` with `policy=lru`, `cap=50`, `tail=200` over `trace.txt`. Read the `tail_hitrate`
     off the output and record it with `cap lru tail_hitrate=<v>`.
  2. Run it again with `policy=lfu`, same `cap` and `tail`. Record its tail hit rate with
     `cap lfu tail_hitrate=<v>`.
  3. Compute one boolean and record it with `cap verdict scan_resistant=<true|false>`: true when
     LFU's tail hit rate is greater than LRU's.

  `scan_resistant` is true on any machine: the scan evicts the hot set under LRU so the replay misses,
  while LFU's counts protect the hot set so the replay hits.
folder: /home/learner/lab/eviction/scan
setup: |
  mkdir -p /home/learner/lab/eviction/scan
  cd /home/learner/lab/eviction/scan
  cat > sim.awk <<'EOF'
  {
    t++; key = $0
    if (key in present) { hits++; hit = 1 }
    else {
      misses++; hit = 0
      if (size >= cap) {
        victim = ""
        if (policy == "lru") {
          for (k in present) if (victim == "" || lastuse[k] < bl) { victim = k; bl = lastuse[k] }
        } else {
          for (k in present)
            if (victim == "" || freq[k] < bf || (freq[k] == bf && lastuse[k] < bl)) {
              victim = k; bf = freq[k]; bl = lastuse[k]
            }
        }
        delete present[victim]; delete freq[victim]; delete lastuse[victim]; size--
      }
      present[key] = 1; size++
    }
    freq[key]++; lastuse[key] = t
    hm[t] = hit
  }
  END {
    total = hits + misses
    start = total - tail + 1; if (start < 1) start = 1
    th = 0; tc = 0
    for (i = start; i <= total; i++) { tc++; th += hm[i] }
    printf "policy=%s cap=%d hits=%d misses=%d total=%d hitrate=%.4f tail_hitrate=%.4f\n", \
      policy, cap, hits, misses, total, (total ? hits/total : 0), (tc ? th/tc : 0)
  }
  EOF
  cat > gen.sh <<'EOF'
  #!/bin/sh
  for r in $(seq 1 10); do for h in $(seq 1 20); do echo "h$h"; done; done
  for c in $(seq 1 500); do echo "c$c"; done
  for r in $(seq 1 10); do for h in $(seq 1 20); do echo "h$h"; done; done
  EOF
  sh gen.sh > trace.txt
  : > /tmp/evidence.jsonl
hints:
  - "Capture one field off each run: lru=$(awk -v cap=50 -v policy=lru -v tail=200 -f sim.awk trace.txt | sed 's/.*tail_hitrate=//')"
  - "Do the same for lfu, then cap lru tail_hitrate=\"$lru\" and cap lfu tail_hitrate=\"$lfu\"."
  - "Compute the verdict with awk: better=$(awk -v a=\"$lfu\" -v b=\"$lru\" 'BEGIN{print (a>b)?\"true\":\"false\"}') then cap verdict scan_resistant=\"$better\"."
checks:
  - name: "The LRU tail hit rate was captured"
    run: assert-evidence lru >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "The LFU tail hit rate was captured"
    run: assert-evidence lfu >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "LFU's replay hit rate beat LRU's -- scan resistance"
    run: assert-evidence verdict --where scan_resistant=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/eviction/scan
  lru=$(awk -v cap=50 -v policy=lru -v tail=200 -f sim.awk trace.txt | sed 's/.*tail_hitrate=//')
  lfu=$(awk -v cap=50 -v policy=lfu -v tail=200 -f sim.awk trace.txt | sed 's/.*tail_hitrate=//')
  cap lru tail_hitrate="$lru" >/dev/null 2>&1
  cap lfu tail_hitrate="$lfu" >/dev/null 2>&1
  better=$(awk -v a="$lfu" -v b="$lru" 'BEGIN{print (a>b)?"true":"false"}')
  cap verdict scan_resistant="$better" >/dev/null 2>&1
```

## What to carry away

A cache's whole personality is its eviction policy, because a cache is nothing but a box too small and
a rule for what to drop. The best possible rule needs the future, so every real rule is a guess: LRU
guesses from recency and LFU from frequency, and they agree on steady workloads and part ways on the
awkward ones. LRU is simple, cheap, and the right default for workloads with temporal locality, but it
is blind to popularity and a scan walks straight through it, evicting the hot set to cache garbage.
LFU protects a stable hot set through exactly that scan, but it is blind to time and a once-hot key
becomes an immortal squatter unless you decay the counts. Neither wins outright, which is why modern
caches blend them -- a decayed frequency estimate with a recency filter -- and why Redis gives you
both as a config line over an approximate, sampled, saturating implementation. The next lesson adds the
other axis entirely: not which entry to drop under pressure, but when an entry should simply stop being
trusted.

```mistakes
- mistake: "Reaching for LFU to be safe, assuming more history always helps"
  fix: "Plain LFU's counts never forget, so a key that was hot last week outranks every key that is hot today and squats in the cache un-evictable. Use LFU only with decay/aging (Redis's lfu-decay-time, or a policy like W-TinyLFU that blends decayed frequency with recency); otherwise LRU's blindness to the past is often the lesser evil."
- mistake: "Trusting LRU to protect a hot set through a batch job or full-table scan"
  fix: "A scan is the most recent thing LRU sees, so it evicts your entire hot set to cache keys it will serve exactly once. If scans share the cache with a hot set, use a scan-resistant policy (segmented LRU with a probationary list, or LFU with decay), or route the scan around the cache entirely so it never pollutes it."
- mistake: "Believing a production cache keeps an exact recency order or exact counts"
  fix: "Exact metadata for millions of keys costs memory the cache wants for data. Redis samples maxmemory-samples keys (default 5) and evicts the best victim in the sample -- an approximate LRU/LFU. Raise the sample count if eviction quality matters more than the CPU, but do not reason as if the ordering is perfect."
- mistake: "Comparing two policies by their overall hit rate on a scan-heavy trace and concluding they are about the same"
  fix: "Both policies miss every one-shot scan key, so the scan drowns the overall number and hides the difference. Look at the hit rate over the phase that matters -- the replay of the hot set after the scan -- where LRU collapses and LFU holds. Measure the window you care about, not the whole mixed trace."
- mistake: "Treating eviction policy as the only lever for hit rate"
  fix: "Policy matters most when the cache is close to the right size for the working set. If the cache is far too small no policy saves you, and if it is far too large every policy looks identical. Size the cache to the working set first (the measuring-hit-rate lesson shows the curve), then tune the policy for the access pattern."
```
