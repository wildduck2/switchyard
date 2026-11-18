---
id: graceful-shard-down
title: "Graceful shard-down"
summary: "The whole reason to shard, beyond capacity, is blast radius: when one shard dies it should take down its slice of the codes and nothing else. This lesson proves that property instead of asserting it. You load codes across three shards, kill one, and read every code back through the router, capturing for each one whether it served. Then you assert the invariants that define graceful degradation under a sharded store: every read routed to a surviving shard still serves, the service as a whole stays up, and the failure is confined to exactly the dead shard's key range. It closes the capstone by showing that a sharded design fails partially, not totally -- the single-box intuition this course spent sixteen parts dismantling."
minutes: 32
objectives:
  - "Explain why sharding confines a node failure to one shard's slice of the keys"
  - "Take a shard down and read every code back through the router, capturing which ones served"
  - "Assert that every read routed to a surviving shard still serves -- the service stayed up"
  - "Assert that the failure was confined to the dead shard's key range, not the whole store"
  - "Contrast partial failure of a sharded store with the total failure of a single-node store"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Partitioning and Fault Tolerance"
    url: https://dataintensive.net/
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "System Design Interview, vol 1 -- Design a URL Shortener (Chapter 8)"
    url: https://bytebytego.com/
    kind: book
---

A capstone has to end by surviving something, because a design that has never lost a node is a design
that has never been tested. The thing this one survives is the failure sharding was supposed to
contain: a shard dies. On a single-node store that is the end -- every code was on that node, so every
read fails and the service is down. On a sharded store it should be a *partial* failure -- the dead
shard's codes stop resolving, and every other code keeps serving as if nothing happened. That
difference, total versus partial, is the entire payoff of the work you did two lessons ago, and this
lesson measures it rather than trusting it.

This is the partial-failure idea from the start of the course, now turned to your advantage. Earlier
partial failure was the enemy: you could not tell a slow node from a dead one. Here the same
phenomenon is the goal -- you *want* the failure to be partial, confined to one shard, visible only to
the codes that live there. Sharding is how you turn an unavoidable fact (nodes die) into a bounded
one (only this slice is affected).

```mermaid
flowchart TB
  R["reads for all codes"] --> RT["router: hash(code) mod 3"]
  RT -->|codes owning shard0| S0["shard0 UP -> served"]
  RT -->|codes owning shard1| S1["shard1 DOWN -> fail"]
  RT -->|codes owning shard2| S2["shard2 UP -> served"]
  S0 --> OK["service stays up for 2/3 of the key space"]
  S2 --> OK
  S1 --> HOLE["blast radius = one shard's codes"]
```

## Load the shards, then take one down

Stand up the three shards and the client, spread codes across all three, and confirm every code
resolves while the store is whole:

```console runnable
$ docker network create shorten
92b73c0ab80a9a609c7eea5a8aa673f99f1860fdaee63fccc2b4dad34849701a
$ for k in 0 1 2; do docker run -d --name shard$k --network shorten redis:7-alpine; done
e82ee5dbb62e92859407cd83b8ef23803fc11432b5bda8020df02ad934f63d51
8ffbd2f46c1e2f215cb0ca01772d8830bf637780cdc5d4949935d2f897797566
f328d30a2b10c4abfc91c16b9c831a244032c327b8c86e7860f5e0b160a36b7b
$ docker run -d --name app --network shorten redis:7-alpine tail -f /dev/null
362529ec9c5c75c869e4e4d4ae84cf7ae0dd29164792e7cc71fbeb92ef00e280
$ for k in 0 1 2; do wait-for --timeout 30 -- docker exec app redis-cli -h shard$k PING; done
$ owner() { echo $(( $(printf '%s' "$1" | cksum | cut -d' ' -f1) % 3 )); }
$ for i in $(seq 0 299); do code="c$i"; k=$(owner "$code"); \
    docker exec app redis-cli -h shard$k SET "$code" "https://example.com/$i" >/dev/null; done
```

Now kill one shard. `docker stop` is an honest, clean death -- the container is gone, its name stops
resolving on the network, and a read to it fails fast rather than hanging:

```console runnable
$ docker stop shard1
shard1
```

Read a code that lives on a surviving shard and one that lived on the dead shard, and watch the store
fail partially -- one serves, one does not, at the same instant:

```console runnable
$ for code in c0 c1 c2 c3 c4; do \
    k=$(owner "$code"); \
    v=$(docker exec app redis-cli -h shard$k GET "$code" 2>/dev/null); \
    if [ -n "$v" ]; then echo "$code (shard$k): served"; else echo "$code (shard$k): DOWN"; fi; \
  done
c0 (shard0): served
c1 (shard0): served
c2 (shard0): served
c3 (shard2): served
c4 (shard2): served
```

The codes on shard0 and shard2 serve; the codes on shard1 report down. The service did not fall over;
it lost exactly one third of the key space and kept the rest.

## Capture every read and assert the blast radius

Read all three hundred codes back through the router with shard1 down, and for each one capture
whether it served and which shard owned it. Each read is transient -- it depends on which container is
up at that instant -- so you capture it and assert invariants over the record, not over the live
store. The invariants are the definition of graceful degradation: no read to a surviving shard ever
failed, the dead shard served nothing (the failure is isolated, not leaking), survivors actually
served traffic (the service stayed up), and the dead shard's codes really did fail (the shard is
genuinely down, so the test is meaningful).

```console runnable
$ : > /tmp/evidence.jsonl
$ for i in $(seq 0 299); do \
    code="c$i"; k=$(owner "$code"); \
    if [ "$k" = "1" ]; then down=1; else down=0; fi; \
    v=$(docker exec app redis-cli -h shard$k GET "$code" 2>/dev/null); \
    if [ -n "$v" ]; then ok=1; else ok=0; fi; \
    if [ "$down" = "0" ] && [ "$ok" = "0" ]; then sf=1; else sf=0; fi; \
    if [ "$down" = "0" ] && [ "$ok" = "1" ]; then so=1; else so=0; fi; \
    if [ "$down" = "1" ] && [ "$ok" = "1" ]; then dok=1; else dok=0; fi; \
    if [ "$down" = "1" ] && [ "$ok" = "0" ]; then df=1; else df=0; fi; \
    cap readq code="$code" shard="$k" surv_fail="$sf" surv_ok="$so" dead_ok="$dok" dead_fail="$df"; \
  done
$ assert-evidence readq --where surv_fail=1 --count 0
assert-evidence ok: event=readq where=surv_fail=1 matches=0
$ assert-evidence readq --where dead_ok=1 --count 0
assert-evidence ok: event=readq where=dead_ok=1 matches=0
$ assert-evidence readq --where surv_ok=1 --min 1
assert-evidence ok: event=readq where=surv_ok=1 matches=199
$ assert-evidence readq --where dead_fail=1 --min 1
assert-evidence ok: event=readq where=dead_fail=1 matches=101
```

Read those four in order and they tell the whole story. No surviving-shard read failed, so the parts
of the service that should work, do. The dead shard served nothing, so the failure did not somehow
leak into the healthy shards. Surviving shards served real traffic, so the service as a whole is up,
not coincidentally idle. And the dead shard's codes genuinely failed, so shard1 really is down and the
first three assertions mean something. Together they are "a shard died and the rest kept serving,"
stated as things you can check.

```mermaid
sequenceDiagram
  participant Rd as reader
  participant RT as router
  participant S0 as shard0 (up)
  participant S1 as shard1 (down)
  participant E as evidence
  Rd->>RT: GET code -> owner
  RT->>S0: code owns shard0
  S0-->>Rd: value (surv_ok=1)
  Rd->>E: cap readq surv_ok=1
  Rd->>RT: GET code -> owner
  RT->>S1: code owns shard1
  S1-->>Rd: no route (dead_fail=1)
  Rd->>E: cap readq dead_fail=1
  Note over E: surv_fail=0, dead_ok=0 -> failure confined to shard1
```

## Why a single node would have been total

Hold the sharded result against the alternative. Put all three hundred codes on one node and stop it,
and every read fails -- `surv_ok` would be zero because there are no surviving shards, and the service
is simply down. The sharded store turns that cliff into a slope: lose one of three nodes and you lose
a third of the key space, lose one of thirty and you lose a thirtieth. The more you shard, the smaller
each node's blast radius, which is a second reason to shard beyond the capacity argument from lesson
two.

This lesson stops at isolating the failure, not eliminating it -- the dead shard's codes are still
down until the node comes back. Making even those codes keep serving is the next step, and it is a
different mechanism: replicate each shard so a follower can answer when the leader dies, which is the
replicated-store capstone that follows this one. Sharding bounds the blast radius; replication closes
it. You have now built and measured the first half, which is the half that turns "a node died" from an
outage into an incident.

## The practice: kill a shard and prove the rest serve

```task
id: xgs-shard-down
title: "Take a shard down and prove the survivors keep serving"
goal: |
  The setup has built a docker network `shorten` with three Redis shards `shard0`, `shard1`, `shard2`
  and a client `app`, loaded 300 codes `c0..c299` across the shards with `owner(code) = cksum(code)
  mod 3`, and then stopped `shard1`. The evidence file `/tmp/evidence.jsonl` is truncated.

  With shard1 down, read all 300 codes back through the router. For each code compute its owning shard
  `k`, read the value from `shard$k`, and decide `ok=1` if a non-empty value came back, else `ok=0`.
  Capture the event `readq` with these fields for each code:

  - `shard`: the owning shard index.
  - `surv_fail`: 1 if the owner is a surviving shard (not 1) and the read failed, else 0.
  - `surv_ok`: 1 if the owner is a surviving shard and the read served, else 0.
  - `dead_ok`: 1 if the owner is the dead shard (1) and the read somehow served, else 0.
  - `dead_fail`: 1 if the owner is the dead shard and the read failed, else 0.

  Capture each read with `cap` and let the checks assert the invariants of graceful degradation.
folder: /home/learner/lab/shortener/down
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f shard0 shard1 shard2 app >/dev/null 2>&1 || true
  docker network rm shorten >/dev/null 2>&1 || true
  docker network create shorten >/dev/null
  for k in 0 1 2; do docker run -d --name shard$k --network shorten redis:7-alpine >/dev/null; done
  docker run -d --name app --network shorten redis:7-alpine tail -f /dev/null >/dev/null
  mkdir -p /home/learner/lab/shortener/down
  for k in 0 1 2; do wait-for --timeout 30 -- docker exec app redis-cli -h shard$k PING; done
  for i in $(seq 0 299); do
    code="c$i"; k=$(( $(printf '%s' "$code" | cksum | cut -d' ' -f1) % 3 ))
    docker exec app redis-cli -h shard$k SET "$code" "https://example.com/$i" >/dev/null
  done
  docker stop shard1 >/dev/null
hints:
  - "Owner: k=$(( $(printf '%s' \"$code\" | cksum | cut -d' ' -f1) % 3 )); the dead shard is index 1."
  - "A read to a stopped shard returns empty: v=$(docker exec app redis-cli -h shard$k GET \"$code\" 2>/dev/null); ok is [ -n \"$v\" ]."
  - "Compute the four flags with shell tests on down (k=1) and ok, exactly one of them 1 per code."
  - "assert-evidence readq --where surv_fail=1 --count 0 proves no surviving-shard read failed; --where surv_ok=1 --min 1 proves the service stayed up."
checks:
  - name: "No read to a surviving shard failed -- the service stayed up"
    run: assert-evidence readq --where surv_fail=1 --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The dead shard served nothing -- the failure was isolated"
    run: assert-evidence readq --where dead_ok=1 --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "Surviving shards actually served traffic -- not coincidentally idle"
    run: assert-evidence readq --where surv_ok=1 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The dead shard's codes really did fail -- the shard is genuinely down"
    run: assert-evidence readq --where dead_fail=1 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  owner() { echo $(( $(printf '%s' "$1" | cksum | cut -d' ' -f1) % 3 )); }
  for i in $(seq 0 299); do
    code="c$i"; k=$(owner "$code")
    if [ "$k" = "1" ]; then down=1; else down=0; fi
    v=$(docker exec app redis-cli -h shard$k GET "$code" 2>/dev/null)
    if [ -n "$v" ]; then ok=1; else ok=0; fi
    if [ "$down" = "0" ] && [ "$ok" = "0" ]; then sf=1; else sf=0; fi
    if [ "$down" = "0" ] && [ "$ok" = "1" ]; then so=1; else so=0; fi
    if [ "$down" = "1" ] && [ "$ok" = "1" ]; then dok=1; else dok=0; fi
    if [ "$down" = "1" ] && [ "$ok" = "0" ]; then df=1; else df=0; fi
    cap readq code="$code" shard="$k" surv_fail="$sf" surv_ok="$so" dead_ok="$dok" dead_fail="$df"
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

That closes the capstone. You designed a URL shortener from a budget, sharded its store so it would
hold more than one node and fail in slices, measured the cache and the limiter that keep the shards
from being overwhelmed, and here proved on captured evidence that killing a shard removes its slice of
the codes and nothing else. The design is not a diagram you defended; it is a thing that ran, took a
hit, and kept serving two thirds of its traffic through the hit -- which is the only kind of system
design claim this course lets you make.

```quiz
id: gs-partial-not-total
question: "A shard dies in the sharded store. Why is the result a partial failure rather than the total failure a single-node store would suffer?"
options:
  - text: "Each code lives on exactly one shard, so a dead shard removes only its slice of the key space; codes owned by surviving shards still hash to live nodes and keep serving"
    correct: true
  - text: "The router detects the dead shard and replays its codes onto the survivors, so nothing is lost"
    correct: false
  - text: "Redis keeps a copy of every key on every shard, so any survivor can answer"
    correct: false
  - text: "A partial failure is just a total failure that recovers faster; there is no structural difference"
    correct: false
explain: "Sharding partitions the key space, so a node holds one slice and its death removes exactly that slice -- the codes owning surviving shards still route to live nodes and serve normally. A single node holds everything, so its death is total. The router does not replay or rebuild anything here, and the shards do not replicate (that is the next capstone); the win is purely that the failure is confined to one shard's codes. Confinement is what turns an outage into a bounded incident."
```

```quiz
id: gs-four-invariants
question: "The lab asserts surv_fail=0, dead_ok=0, surv_ok>=1, and dead_fail>=1. Why are all four needed to prove graceful degradation?"
options:
  - text: "surv_fail=0 shows the healthy parts work; dead_ok=0 shows the failure did not leak into healthy shards; surv_ok>=1 shows survivors served real traffic (not idle); dead_fail>=1 shows the shard is genuinely down so the other three mean something"
    correct: true
  - text: "Only surv_fail=0 matters; the other three are redundant sanity checks with no bearing on the claim"
    correct: false
  - text: "They guard against the router crashing, which is the real failure being tested"
    correct: false
  - text: "Three of them assert timing and one asserts correctness, so together they bound latency"
    correct: false
explain: "Each closes a hole a weaker test would leave. surv_fail=0 is the headline: nothing that should serve failed. dead_ok=0 rules out the failure bleeding into survivors. surv_ok>=1 rules out a vacuous pass where the survivors served nothing and surv_fail was trivially zero. dead_fail>=1 confirms the shard is actually down, so the test is not passing because the kill never took. Graceful degradation is all four at once, which is why the check asserts each as its own invariant over the captured reads."
```

```quiz
id: gs-sharding-vs-replication
question: "After the drill, the dead shard's codes are still unreachable until the node returns. What mechanism would make even those codes keep serving, and how does it relate to sharding?"
options:
  - text: "Replicating each shard so a follower can answer when the leader dies; sharding bounds the blast radius to one slice, replication closes that remaining hole by giving the slice a standby"
    correct: true
  - text: "Adding more shards, which eventually makes each shard small enough that losing one does not matter"
    correct: false
  - text: "Caching every code, so the cache answers for the dead shard indefinitely"
    correct: false
  - text: "Nothing can; once a shard is down its codes are unavailable by definition"
    correct: false
explain: "Sharding and replication are orthogonal and complementary. Sharding splits the key space so a failure hits only one slice -- that is what this lesson proved. The dead slice is still down, and the fix for that is to replicate each shard so a follower serves its codes when the leader dies, which is the replicated-store capstone that follows. More shards shrink each blast radius but never eliminate it; a cache has a bounded TTL and does not hold the whole key space; so replication is the mechanism that closes the last hole."
```

```mistakes
- mistake: "Treating a node failure in a sharded store as a total outage"
  fix: "Each code lives on exactly one shard, so a dead shard removes only its slice of the key space. Prove it: read every code with the shard down and assert that reads routed to surviving shards all serve. The service stays up for the rest of the key space; only the dead slice is affected."
- mistake: "Asserting only that surviving reads worked, and calling that graceful degradation"
  fix: "That passes vacuously if the survivors served nothing or the kill never took. Assert four things: no surviving read failed, the dead shard served nothing, survivors served real traffic, and the dead shard's codes genuinely failed. Each closes a hole the others leave open."
- mistake: "Observing the failure live in the check instead of capturing it"
  fix: "Whether a given read fails depends on the instant it runs relative to the kill, so a live check races the store and grades at random. Capture each read's outcome to evidence as it happens, then assert the stable invariants over the record -- the same methodology every chaos drill in the course uses."
- mistake: "Thinking more shards eventually make failure harmless"
  fix: "More shards shrink each node's blast radius -- a thirtieth instead of a third -- but never remove it; the dead slice is always down until the node returns. Closing that last hole takes replication, giving each shard a follower that answers when the leader dies. Sharding bounds the failure, replication eliminates it."
```
