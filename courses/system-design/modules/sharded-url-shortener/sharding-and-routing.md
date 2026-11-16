---
id: sharding-and-routing
title: "Sharding and routing"
summary: "The storage budget from the design put the store in the terabytes, which is past one disk, so the store is split across several shards and every read and write has to find the shard that owns its code. This lesson stands up three real shard containers, writes a router that turns a short code into exactly one owning shard, and drives a few hundred writes and reads through it. Then it asserts the invariants that make a shard map correct: each code lives on exactly one shard, a read lands on the same shard the write did, and nothing is lost or duplicated across the set. You build the load-bearing wall the cache and the failure drills in the next two lessons lean on."
minutes: 32
objectives:
  - "Explain why the storage budget forces the store to be sharded rather than kept on one node"
  - "Write a router that maps a short code to exactly one owning shard with a deterministic hash"
  - "Stand up real shard containers and route writes and reads to the shard that owns each code"
  - "Capture where each code landed and assert each code lives on exactly one shard"
  - "Assert that a read lands on the same shard as its write and that nothing is lost across the set"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Partitioning (Chapter 7)"
    url: https://dataintensive.net/
  - title: "System Design Interview, vol 1 -- Design a URL Shortener (Chapter 8)"
    url: https://bytebytego.com/
resources:
  - title: "Redis commands -- SET and GET"
    url: https://redis.io/docs/latest/commands/set/
    kind: reference
---

The storage line in the budget was the one that would not fit on a single node: tens of gigabytes a
day growing into terabytes. When the data outgrows one disk you have two moves -- buy a bigger disk,
which runs out again and gives you one machine that, when it dies, takes everything with it, or split
the data across several nodes so each holds a slice. Splitting is sharding, and it is the right move
here for both reasons the budget gives: capacity, because three nodes hold three times the data, and
blast radius, because when one shard dies it takes down its slice of the codes and not the whole
service -- which is the exact property the last lesson of this module proves.

Sharding only works if, given a code, everyone agrees which shard owns it, with no shared lookup
table to consult. The answer is the same pure function the consistent-hashing part of this course
built: hash the code and map the hash to a shard. A read and a write for the same code run the same
hash and reach the same shard, so the write puts the value where the read will look for it, and
neither one asks a coordinator.

```mermaid
flowchart LR
  C["code aZ4k9Qp"] --> H["hash(code)"]
  H --> M["mod number-of-shards"]
  M -->|0| S0["shard0 (redis)"]
  M -->|1| S1["shard1 (redis)"]
  M -->|2| S2["shard2 (redis)"]
```

## The store and the router

Three shard containers, each a plain Redis, and one small client container with `redis-cli` to drive
them. The shards hold the code-to-URL mapping; the router is the two lines of shell that pick the
owning shard from the code. Hashing with `cksum` gives a stable number per code, and `mod 3` turns
that into a shard index -- the same arithmetic the Rust ring did, in the smallest form that still
routes.

```console runnable
$ docker network create shorten
cd82d2d2677ad00ee0cf69d807fb9d356ffd151d4e89657a91c83aba2954fbc8
$ for k in 0 1 2; do docker run -d --name shard$k --network shorten redis:7-alpine; done
a88501fac71474f5d142fc1c38ec433419da40c27a1066cebda9c3b5238e6151
9ae8cb4655e41c3f5e3f8268f92f0680a1a030d2f582e04b5c940f93345ac106
d17b4c0011baaeb342694e474de2074955c9f57fb5a1a3832195bb94edf68935
$ docker run -d --name app --network shorten redis:7-alpine tail -f /dev/null
c9b9955720f411eeaa29626402fb71f5930d27f443d0cd2cb17a4b1050be5229
```

Wait for the shards to answer before you touch them -- a bounded poll, never a blind sleep:

```console runnable
$ for k in 0 1 2; do wait-for --timeout 30 -- docker exec app redis-cli -h shard$k PING; done
```

The router is a function from a code to a shard index. Hash the code, take it modulo the number of
shards, and that is the owner:

```console runnable
$ owner() { echo $(( $(printf '%s' "$1" | cksum | cut -d' ' -f1) % 3 )); }
$ owner aZ4k9Qp
0
$ owner bQ7m2Xt
2
```

## Write to the owner, read from the owner

A write encodes the long URL under its code on the owning shard; a read computes the same owner and
fetches from there. Because `owner` is a pure function of the code, the read always targets the shard
the write chose -- that is the whole contract.

```console runnable
$ put() { k=$(owner "$1"); docker exec app redis-cli -h shard$k SET "$1" "$2" >/dev/null; echo "wrote $1 -> shard$k"; }
$ get() { k=$(owner "$1"); docker exec app redis-cli -h shard$k GET "$1"; }
$ put aZ4k9Qp https://example.com/a/very/long/path
wrote aZ4k9Qp -> shard0
$ get aZ4k9Qp
https://example.com/a/very/long/path
```

The value comes back from the shard the code hashes to, and from no other. You can prove the "no
other" half directly: the code exists on its owner and is missing everywhere else.

```console runnable
$ for k in 0 1 2; do printf 'shard%s has aZ4k9Qp? ' "$k"; docker exec app redis-cli -h shard$k EXISTS aZ4k9Qp; done
shard0 has aZ4k9Qp? 1
shard1 has aZ4k9Qp? 0
shard2 has aZ4k9Qp? 0
```

Exactly one `1` and two `0`s. That is what "each code lives on exactly one shard" looks like on the
wire, and it is the first invariant to assert at scale.

## Route a few hundred and capture where they land

Write three hundred codes, read each one back through the router, and for every code record three
things: which shard owned it, whether the read returned the value the write stored (so the read
reached the right shard), and on how many shards the code actually exists (which must be exactly one).
Each result is transient -- it depends on the containers being up at that instant -- so capture it to
evidence and assert invariants over the records rather than re-routing inside the check.

```console runnable
$ : > /tmp/evidence.jsonl
$ for i in $(seq 0 299); do \
    code="c$i"; url="https://example.com/$i"; \
    k=$(owner "$code"); \
    docker exec app redis-cli -h shard$k SET "$code" "$url" >/dev/null; \
    got=$(docker exec app redis-cli -h shard$k GET "$code"); \
    if [ "$got" = "$url" ]; then hit=1; else hit=0; fi; \
    present=0; for s in 0 1 2; do e=$(docker exec app redis-cli -h shard$s EXISTS "$code"); present=$((present + e)); done; \
    cap placed code="$code" shard="$k" readback="$hit" copies="$present"; \
  done
$ assert-evidence placed --min 300
assert-evidence ok: event=placed matches=300
$ assert-evidence placed --where readback=0 --count 0
assert-evidence ok: event=placed where=readback=0 matches=0
$ assert-evidence placed --where copies=1 --count 300
assert-evidence ok: event=placed where=copies=1 matches=300
```

The first assertion says all three hundred codes were placed. The second says every read returned
what its write stored, which can only happen if the read reached the same shard -- routing is correct.
The third says every code exists on exactly one shard, never zero and never two -- the sharding is a
true partition, not an overlap and not a gap. Those are the invariants; which specific shard `c7`
landed on is a hash accident worth nothing.

```mermaid
sequenceDiagram
  participant W as writer
  participant O as owner(code)
  participant S as shard k
  participant E as evidence
  W->>O: k = hash(code) mod 3
  W->>S: SET code url
  W->>S: GET code
  S-->>W: url (readback=1)
  W->>E: cap placed shard=k readback=1 copies=1
  Note over E: for every code: readback=1, copies=1
```

## The practice: shard, route, and prove the partition

```task
id: xsr-place-and-route
title: "Place every code on one shard and read it back through the router"
goal: |
  The setup has built a docker network `shorten` with three Redis shards `shard0`, `shard1`, `shard2`
  and a client container `app` that has `redis-cli`. The evidence file `/tmp/evidence.jsonl` has been
  truncated and every shard flushed.

  The router owns a code with the function `owner(code) = cksum(code) mod 3`. Write 300 codes named
  `c0` through `c299`, each mapping to the URL `https://example.com/<i>`, routing each write to its
  owning shard. Then read each code back through the same router.

  For every code capture the event `placed` with fields: the `code`, the `shard` index it owned, a
  flag `readback` that is 1 when the read returned exactly the URL the write stored and 0 otherwise,
  and `copies`, the number of shards the code actually exists on (sum of `EXISTS` across all three).

  Capture each result with `cap` so the checks assert stable invariants, not a live re-route.
folder: /home/learner/lab/shortener/shard
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f shard0 shard1 shard2 app >/dev/null 2>&1 || true
  docker network rm shorten >/dev/null 2>&1 || true
  docker network create shorten >/dev/null
  for k in 0 1 2; do docker run -d --name shard$k --network shorten redis:7-alpine >/dev/null; done
  docker run -d --name app --network shorten redis:7-alpine tail -f /dev/null >/dev/null
  mkdir -p /home/learner/lab/shortener/shard
  for k in 0 1 2; do wait-for --timeout 30 -- docker exec app redis-cli -h shard$k PING; done
  for k in 0 1 2; do docker exec app redis-cli -h shard$k FLUSHALL >/dev/null; done
hints:
  - "The owner of a code: k=$(( $(printf '%s' \"$code\" | cksum | cut -d' ' -f1) % 3 )) -- a pure function, so write and read pick the same shard."
  - "Write: docker exec app redis-cli -h shard$k SET \"$code\" \"$url\"; read: docker exec app redis-cli -h shard$k GET \"$code\"."
  - "Count copies by summing EXISTS across all three shards: present=$((present + e)) in a loop over 0 1 2."
  - "cap placed code=... shard=... readback=... copies=... appends one JSON line; assert-evidence placed --where copies=1 --count 300 asserts every code is on exactly one shard."
checks:
  - name: "All 300 codes were placed"
    run: assert-evidence placed --min 300 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "Every read reached the shard its write used (readback always 1)"
    run: assert-evidence placed --where readback=0 --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "Every code lives on exactly one shard -- a true partition"
    run: assert-evidence placed --where copies=1 --count 300 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  owner() { echo $(( $(printf '%s' "$1" | cksum | cut -d' ' -f1) % 3 )); }
  for i in $(seq 0 299); do
    code="c$i"; url="https://example.com/$i"
    k=$(owner "$code")
    docker exec app redis-cli -h shard$k SET "$code" "$url" >/dev/null
    got=$(docker exec app redis-cli -h shard$k GET "$code")
    if [ "$got" = "$url" ]; then hit=1; else hit=0; fi
    present=0
    for s in 0 1 2; do e=$(docker exec app redis-cli -h shard$s EXISTS "$code"); present=$((present + e)); done
    cap placed code="$code" shard="$k" readback="$hit" copies="$present"
  done
```

Clean up:

```console runnable
$ docker rm -f shard0 shard1 shard2 app
shard0
shard1
shard2
app
$ docker network rm shorten
shorten
```

You now have a store that holds more than one node could and a router that sends every code to its
one owner with no shared lookup. The partition is clean -- one code, one shard, no gaps and no
overlaps -- which is the floor everything else stands on. The next lesson puts a cache and a rate
limiter in front of this and measures how much work each of them takes off the shards; the lesson
after that kills a shard and proves the rest keep serving, which only means anything because the
sharding localised the data in the first place.

```quiz
id: sr-why-shard
question: "The budget showed storage growing into the terabytes. Why shard across nodes rather than move to one bigger disk?"
options:
  - text: "A bigger disk runs out again and leaves one machine whose death takes all the data with it; sharding adds capacity by adding nodes and localises a failure to one shard's slice of the codes"
    correct: true
  - text: "Sharding is faster per lookup than a single large disk, so each read completes sooner"
    correct: false
  - text: "A single disk cannot store base62 codes, which require a distributed index"
    correct: false
  - text: "Sharding removes the need for a cache by spreading reads evenly"
    correct: false
explain: "Vertical growth hits a ceiling and concentrates risk: one node holds everything, so when it fails the whole service is down. Sharding solves both -- three nodes hold three times the data, and a dead shard removes only its slice of codes while the others keep serving. A single lookup is not inherently faster on a shard, and sharding does not replace the cache; the read-to-write ratio is what forces the cache, which is the next lesson."
```

```quiz
id: sr-pure-function
question: "A read and a write for the same code both reach the same shard with no shared lookup table. How?"
options:
  - text: "The owner is a pure function of the code -- hash(code) mod shards -- so any process that holds the code and the shard count computes the same owner, write and read alike"
    correct: true
  - text: "The write records which shard it used in a central map that the read consults first"
    correct: false
  - text: "Redis replicates every key to all shards, so any shard can answer any read"
    correct: false
  - text: "The router keeps the last write's shard in memory and reuses it for the matching read"
    correct: false
explain: "Placement is a pure function: the same code and the same shard count always yield the same index, so the write puts the value where the read will look without either consulting a coordinator or a replicated map. That is the quiet power of hash routing -- no routing database, no per-key state. If keys were replicated to all shards there would be no partition and no capacity win; the point is exactly that each code lives on one shard."
```

```quiz
id: sr-invariant-copies
question: "The lab asserts `copies=1` for all 300 codes rather than checking that `c7` is on `shard2`. Why that invariant?"
options:
  - text: "A correct partition puts each code on exactly one shard -- never zero (lost) and never two (overlap); which specific shard a code hashes to is a meaningless hash accident, so the stable property to assert is the count of copies"
    correct: true
  - text: "assert-evidence cannot compare a code to a shard name, only count numeric fields"
    correct: false
  - text: "The shard a code lands on changes randomly each run, so only counts are stable"
    correct: false
  - text: "copies=1 is faster to assert than a specific placement"
    correct: false
explain: "Sharding is correct when it is a true partition: every code exists on exactly one shard. copies=0 means a code was lost, copies=2 means the partition overlaps and a read could hit the wrong one -- both are bugs, and copies=1 for every code rules them out. The exact shard for c7 is a deterministic but arbitrary hash output that proves nothing about correctness, which is why the check asserts the count, not the assignment. The hash is deterministic, not random."
```

```mistakes
- mistake: "Keeping the store on one node because the data fits today"
  fix: "The storage budget grows into the terabytes, and a single node is both a capacity ceiling and a single point of total loss. Shard across nodes so capacity scales with node count and a failure is confined to one shard's codes -- the property the graceful-shard-down lesson depends on."
- mistake: "Routing through a central map from code to shard"
  fix: "A shared lookup table is extra state to keep consistent and a bottleneck on every request. Make the owner a pure function of the code -- hash(code) mod shards -- so write and read compute the same shard independently, with nothing to coordinate until the shard count itself changes."
- mistake: "Asserting that a specific code lands on a specific shard"
  fix: "That pins a hash accident that proves nothing. Assert the partition invariants instead: every read returns what its write stored (routing is correct) and every code exists on exactly one shard (no gaps, no overlaps). Those hold for any correct router regardless of which shard a given code hashes to."
- mistake: "Sleeping a few seconds and assuming the shards are up"
  fix: "A fixed sleep is a bet on startup time that loses under load. Poll each shard with wait-for --timeout until PING answers, so the lab proceeds the moment the shards are ready and fails loudly if one never comes up, instead of racing a half-started container."
```
