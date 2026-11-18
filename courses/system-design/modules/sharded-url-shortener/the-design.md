---
id: the-design
title: "The design"
summary: "Before any container starts, a capstone earns its shape on paper: what the thing does, how big it has to be, and which few numbers decide the architecture. This lesson designs a URL shortener end to end -- how a short code is generated, how the store is sharded so no single node holds everything, and where the cache and the rate limiter sit -- and it does the one thing a system design interview actually rewards, which is a back-of-the-envelope budget. You size the read and write load, the storage, and the key space, and you let those numbers pick the code length and the shard count rather than guessing them. The rest of the module builds exactly this design and measures it."
minutes: 34
objectives:
  - "State what a URL shortener does and the one hard requirement hiding in it: a short code that is unique forever"
  - "Compare the three ways to generate a code -- hash, random, counter -- and name the failure each one trades for"
  - "Size the design with a back-of-the-envelope budget: write QPS, read QPS, storage, and the key space over ten years"
  - "Let the budget pick the code length and the shard count instead of guessing them"
  - "Place the cache and the rate limiter in the request path and say what load each one removes"
sources:
  - title: "System Design Interview, vol 1 -- Design a URL Shortener (Chapter 8)"
    url: https://bytebytego.com/
  - title: "Designing Data-Intensive Applications, 2nd ed -- Partitioning (Chapter 7)"
    url: https://dataintensive.net/
resources:
  - title: "System Design Interview, vol 2 -- Alex Xu and Sahn Lam"
    url: https://bytebytego.com/courses/system-design-interview
    kind: book
  - title: "Base62 and short-code schemes"
    url: https://en.wikipedia.org/wiki/Base62
    kind: reference
---

A URL shortener is the smallest system that still has every hard problem in it. The product is one
sentence: take a long URL, hand back a short one, and when someone visits the short one, send them to
the long one. `POST /urls` with a long URL returns `https://sh.rt/aZ4k9Qp`; `GET /aZ4k9Qp` returns a
301 to the original. That is the whole public surface, and it is why this is the canonical interview
question: there is nowhere to hide. Everything you do is key generation, a key-value lookup, and the
operational machinery around them -- which is exactly the machinery the rest of this course was
about.

The hard requirement is hiding in plain sight. The short code must be **unique forever**. Two long
URLs must never be handed the same code, because the second one would silently steal the first one's
redirect, and a code once issued can never be reused even after a URL is deleted, because an old link
in an old email must not suddenly point somewhere new. "Unique forever" is a strong promise, and how
you keep it is the first real decision.

## Three ways to make a code, three failures to choose between

There are exactly three families of answer, and each one trades away a different thing.

```mermaid
flowchart TB
  L["long URL"] --> C{"how to make the code?"}
  C -->|hash of the URL| H["deterministic, dedupes identical URLs<br/>risk: collisions as the space fills"]
  C -->|random code| R["no coordination, unguessable<br/>risk: must check for collision on every write"]
  C -->|counter, base62 encoded| N["dense, no collision ever<br/>risk: needs a shared counter; codes are enumerable"]
```

**Hash the URL.** Run the long URL through a hash, take the first few base62 characters, use that as
the code. It is stateless and it deduplicates for free: the same URL always hashes to the same code,
so you never store it twice. The price is collisions. Two different URLs can hash to the same short
prefix, and as the table fills the chance rises, so you must check for a collision on every write and
re-hash with a salt when you hit one. The more full the space, the more re-hashes, which is the
birthday problem turning into write latency.

**Pick a random code.** Generate seven random base62 characters and use them. No coordinator, nothing
to hand out, and the codes are unguessable, which matters if you do not want people walking your
whole URL space. The price is that you cannot know a random code is free without asking the store, so
every write is a read-then-write against a uniqueness index, and near a full space you retry on
collision just like the hash. Random is hash without the free dedupe and without the determinism.

**Count, and encode the count.** Keep a single monotonically increasing number, hand out the next one
on every write, and encode it in base62 to make it short. This never collides -- each number is used
once -- and it is dense, so a space of a given length holds the maximum number of URLs. The price is
two-fold. You need a number that increases across every node, which is a coordination problem (the
usual answer is to hand each node a *block* of a million IDs at a time, so the coordinator is touched
once per million writes, not once per write). And the codes are **enumerable**: code `aZ4k9Qp` tells
an attacker that `aZ4k9Qq` probably exists, so if the URLs are private you must break the ordering
with a reversible scramble before encoding. This capstone uses the counter with block allocation,
because "never collides" is worth the coordination, and the module later shows the scramble.

Here is base62 itself, which all three schemes end in -- encoding a number into the 62 digits
`0-9A-Za-z` so it is as short as text can make it:

```sh runnable
# base62 of a few counter values -- the code is just the count, written compactly
for n in 0 61 62 3843 125000000; do
  code=$(awk -v n="$n" 'BEGIN{
    a="0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
    if(n==0){print "0"; exit}
    s=""; while(n>0){d=n%62; s=substr(a,d+1,1) s; n=int(n/62)} print s}')
  echo "$n -> $code"
done
```

## The budget decides the size

Now the part an interview actually grades: numbers before boxes. You do not pick seven characters
because seven looks right; you pick it because the budget forces it. Take a plausible scale -- 100
million new URLs a day, a read-to-write ratio of 100 to 1 because a shortener is read far more than
written -- and work it out.

```mermaid
flowchart LR
  W["100M writes/day"] --> WQ["write QPS<br/>100M / 86,400 = ~1,157/s"]
  W --> RD["reads = 100x writes<br/>10B/day"]
  RD --> RQ["read QPS<br/>10B / 86,400 = ~115,740/s"]
  W --> ST["storage<br/>~0.5 KB/record x 100M/day<br/>= ~50 GB/day"]
  W --> KS["key space over 10y<br/>100M x 365 x 10 = 365B codes"]
```

Writes are about 1,157 a second, which one database node handles without noticing. Reads are about
115,740 a second, which one node absolutely does not, and that single ratio -- the reads -- is the
reason a cache exists in this design at all. Storage grows by roughly fifty gigabytes a day if each
record (the code, the long URL, a little metadata) is about half a kilobyte; over years that is
terabytes, which is the reason the store is sharded rather than kept on one disk.

The key space is the cleanest piece of arithmetic. Over ten years at this rate you issue 365 billion
codes. Base62 at six characters gives 62^6, about 56.8 billion -- not enough, you would run out in
under two years. Seven characters gives 62^7, about 3.5 trillion -- comfortably more than ten years'
worth. So the code is **seven characters**, and you did not guess that; the budget handed it to you.
This is the move to practise: every number in the design should be forced by an earlier number, so
that when an interviewer pushes on "why seven?" the answer is arithmetic, not taste.

## The shape the numbers imply

Put the budget together and the architecture draws itself. Reads dominate by a hundred to one, so a
read-through cache sits in front and absorbs the hot codes; the storage is in the terabytes, so the
store is sharded across several nodes by the code; writes need a unique code forever, so a counter
with block allocation feeds a base62 encoder; and because any public endpoint can be abused, a rate
limiter guards the write path so one client cannot burn your ID space or your write capacity.

```mermaid
flowchart TB
  CL["client"] --> RL["rate limiter<br/>(guards writes: 429 over the limit)"]
  RL --> API["shortener service"]
  API -->|"read: GET /code"| CA["cache (hot codes)"]
  CA -->|miss| RT["router<br/>(hash the code -> shard)"]
  API -->|"write: POST /urls"| IDG["id gen<br/>(counter block -> base62)"]
  IDG --> RT
  RT --> S0["shard 0"]
  RT --> S1["shard 1"]
  RT --> S2["shard 2"]
```

Every box in that picture is a lesson you have already done somewhere in this course, which is the
point of a capstone: the router is the consistent-hash routing you built, the cache is the cache-aside
pattern, the limiter is the token bucket returning 429, and the shards are partitioning by key. The
remaining three lessons wire them together and, far more importantly, **measure** them -- the load the
cache removes, the split the limiter enforces, and the reads that keep serving when a shard dies. A
capstone in this course is graded by building and measuring, never by the neatness of this diagram.

## The practice: size it yourself

```task
id: xsd-budget
title: "Do the back-of-the-envelope and let it pick the code length"
goal: |
  Work in `/home/learner/lab/shortener/design`. You are sizing the shortener for 100 million new URLs
  a day, a read-to-write ratio of 100 to 1, and a ten-year horizon. Compute the budget and let it
  decide the code length. Write four files, each one line, no trailing text:

  1. `writeqps.txt`: the write QPS, as an integer (floor), from 100,000,000 writes over 86,400 seconds.
  2. `readqps.txt`: the read QPS, as an integer (floor): reads are 100x writes, over 86,400 seconds.
  3. `codelen.txt`: the smallest base62 code length L such that 62^L is at least the total number of
     codes issued over ten years (100,000,000 x 365 x 10).
  4. `six-enough.txt`: the word `yes` if a six-character base62 code is enough for that ten-year total,
     or `no` if it is not.

  Use integer floor for the QPS values. The point is that every number is forced by the inputs, not
  chosen by taste.
folder: /home/learner/lab/shortener/design
setup: |
  mkdir -p /home/learner/lab/shortener/design
  rm -f /home/learner/lab/shortener/design/*.txt
hints:
  - "Write QPS: awk 'BEGIN{print int(100000000/86400)}' gives the floor."
  - "Read QPS: reads per day are 100 x 100,000,000; divide by 86,400 and take int()."
  - "Smallest length: start a product at 1, multiply by 62 and count, stop when the product reaches the ten-year total of 365,000,000,000."
  - "Six is enough only if 62^6 (about 56.8 billion) is at least 365,000,000,000, which it is not."
checks:
  - name: "Write QPS is the floor of 100M over a day"
    run: cd /home/learner/lab/shortener/design && test -s writeqps.txt && cat writeqps.txt
    expect: "1157"
  - name: "Read QPS is the floor of 10B over a day"
    run: cd /home/learner/lab/shortener/design && test -s readqps.txt && cat readqps.txt
    expect: "115740"
  - name: "The budget forces a seven-character code"
    run: cd /home/learner/lab/shortener/design && test -s codelen.txt && cat codelen.txt
    expect: "7"
  - name: "Six characters is not enough for ten years"
    run: cd /home/learner/lab/shortener/design && test -s six-enough.txt && cat six-enough.txt
    expect: "no"
solution: |
  cd /home/learner/lab/shortener/design
  awk 'BEGIN{print int(100000000/86400)}' > writeqps.txt
  awk 'BEGIN{print int(100000000*100/86400)}' > readqps.txt
  awk 'BEGIN{t=365000000000; L=0; p=1; while(p<t){p=p*62; L++} print L}' > codelen.txt
  awk 'BEGIN{if(62^6 >= 365000000000) print "yes"; else print "no"}' > six-enough.txt
```

The design is now a set of numbers and a diagram the numbers justify. The next lesson stops drawing
and starts building: it shards the store across real nodes and routes a read and a write to the
shard that owns the code, which is the load-bearing wall everything else leans on.

```quiz
id: sd-unique-forever
question: "Why is 'the short code is unique forever' a stronger requirement than 'no two codes collide right now'?"
options:
  - text: "A code once issued can never be reused even after its URL is deleted, because an old link in an old email must keep pointing where it always did; uniqueness has to hold across all of time, not just among live records"
    correct: true
  - text: "It is the same requirement stated twice; forever just means the current table has no duplicates"
    correct: false
  - text: "It means codes must be globally unique across every URL shortener on the internet, not just yours"
    correct: false
  - text: "It only matters for the first year, after which old links expire and codes can be recycled"
    correct: false
explain: "Collision-free right now is about the set of codes that exist at this instant. Unique forever adds the time axis: a code you issued and later freed must not be handed out again, or a stale link that still carries it will silently redirect somewhere new. That is why a counter that only ever moves forward is attractive -- it cannot reissue a value -- and why schemes that recycle freed codes are a quiet way to corrupt old links."
```

```quiz
id: sd-counter-tradeoff
question: "The design generates codes from a monotonic counter encoded in base62. What are the two costs of that choice, versus hashing the URL?"
options:
  - text: "It needs a counter that increases across all nodes (a coordination problem, usually solved by handing each node a block of IDs), and the codes are enumerable, so private URLs need the counter scrambled before encoding"
    correct: true
  - text: "It collides more often than a hash and cannot deduplicate identical URLs, so every write costs a re-hash"
    correct: false
  - text: "It makes codes longer than a hash would, wasting key space"
    correct: false
  - text: "It requires a full table scan on every write to find the next free number"
    correct: false
explain: "A counter never collides and is dense, which is its whole appeal, but it must advance across every node, so you allocate blocks (a million IDs at a time) to touch the coordinator rarely rather than per write. And consecutive counts encode to near-consecutive codes, so aZ4k9Qp hints that aZ4k9Qq exists -- fine for public links, a leak for private ones, which is why you scramble the number reversibly before base62. Hashing is the scheme that collides and dedupes; the counter is the one that coordinates and enumerates."
```

```quiz
id: sd-why-seven
question: "The design uses a seven-character base62 code. In an interview, what is the right justification?"
options:
  - text: "The ten-year total is about 365 billion codes; 62^6 is only ~56.8 billion (too few) and 62^7 is ~3.5 trillion (plenty), so the budget forces seven -- the length is derived, not chosen"
    correct: true
  - text: "Seven characters is the industry standard length that all shorteners use"
    correct: false
  - text: "Seven is short enough to type and odd numbers hash more evenly than even ones"
    correct: false
  - text: "Seven leaves room for a checksum character, which is why it is not six"
    correct: false
explain: "The move that scores is deriving the length from an earlier number. Issue 100M/day for ten years and you need room for 365 billion codes; six base62 characters give ~56.8 billion and run out in under two years, seven give ~3.5 trillion and last comfortably. When the interviewer pushes on 'why seven', the answer is the arithmetic, and the same discipline chooses the shard count from the storage number and the cache from the read-to-write ratio."
```

```quiz
id: sd-reads-drive-cache
question: "The budget shows ~1,157 write QPS and ~115,740 read QPS. Which number drives which architectural choice?"
options:
  - text: "The 100x read load is why a read-through cache fronts the store (one node cannot serve 115k reads/s), while the modest write load is why writes can go straight to a sharded store without their own cache"
    correct: true
  - text: "The write QPS drives the cache and the read QPS drives the sharding, because writes are the expensive operation"
    correct: false
  - text: "Both numbers are too small to matter; the architecture is driven entirely by storage"
    correct: false
  - text: "The read QPS drives the rate limiter, since reads are what must be throttled"
    correct: false
explain: "Reads outnumber writes 100 to 1, and 115k reads a second is far past a single store node, so a cache that absorbs the hot codes is not optional -- it is the direct consequence of that ratio, and the next-to-last lesson measures exactly how much read load it removes. Writes at ~1,157/s are comfortable for a sharded store, so they need no cache of their own; they need a rate limiter instead, to stop one client from burning the shared ID space and write capacity. Storage in the terabytes is the separate number that forces sharding."
```

```mistakes
- mistake: "Jumping straight to boxes and arrows without a back-of-the-envelope budget"
  fix: "An interview grades the numbers, not the diagram. Size write QPS, read QPS, storage and key space first, then let those numbers pick the code length, the shard count and whether a cache is needed. A box you cannot justify with an earlier number is a box you guessed."
- mistake: "Choosing the code length because it looks about right"
  fix: "Derive it. The ten-year code total is writes/day x 365 x 10; find the smallest base62 length whose space exceeds it. At 100M/day that total is 365 billion, 62^6 is too few and 62^7 is plenty, so the length is seven -- forced by arithmetic, defensible under pushback."
- mistake: "Reusing a short code after its URL is deleted to save space"
  fix: "Unique forever means across all time, not just among live rows. An old link carrying a recycled code will silently redirect to the new owner's URL. Never reissue a code; a forward-only counter cannot, which is one reason to prefer it."
- mistake: "Hashing the URL for codes and ignoring collisions because they are rare"
  fix: "Rare is not never, and the rate rises as the space fills -- the birthday problem. If you hash, you must check for a collision on every write and re-hash with a salt on a hit, which turns a full space into write latency. A counter sidesteps collisions entirely at the cost of coordination."
- mistake: "Using a raw counter for codes when the URLs are private"
  fix: "Consecutive counts encode to near-consecutive codes, so the space is walkable: given one code an attacker can guess its neighbours. For private links, scramble the counter reversibly (a small Feistel or a fixed permutation) before base62, so the codes are dense and unguessable at once."
```
