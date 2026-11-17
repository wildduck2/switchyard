---
id: measuring-not-drawing
title: "Measuring, not drawing"
summary: "A whiteboard box labelled cache does not prove a cache helps, and an arrow labelled fan-out does not prove a feed read is cheap. The only defensible design statement is a number measured under load against a stated budget. This lesson takes the feed from the first lesson, states its central claim as a budget -- a feed read touches at most one backend operation -- and then measures it: it drives a read workload against both the push and pull feeds and captures the work each read did. The push feed meets the budget for every reader regardless of how many accounts they follow; the pull feed blows it in proportion to the following count. The grade is the structural invariant, which is identical every run, and the latency is reported as evidence rather than graded, because a stopwatch measures the machine, not the design."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "State a design claim as a budget -- a bound on work per request -- rather than a diagram"
  - "Drive a read workload against the push and pull feeds and capture the backend work each read did"
  - "Assert the invariant that a push feed read touches one backend operation regardless of following count"
  - "Assert that a pull feed read's work grows with the following count and blows the budget for a heavy follower"
  - "Explain why the invariant is graded and the latency is only reported, not asserted"
sources:
  - title: "System Design Interview, vol 1-2 -- Back-of-the-envelope estimation and defending a design"
    url: https://bytebytego.com/
  - title: "Designing Data-Intensive Applications, 2nd ed -- Describing Performance (Chapter 1)"
    url: https://dataintensive.net/
resources:
  - title: "Latency Numbers Every Programmer Should Know"
    url: https://colin-scott.github.io/personal_website/research/interactive_latency.html
    kind: reference
---

Every lesson in this part has ended the same way: with a number, not an adjective. That is the thesis
of the design dojo made explicit here. A system design is a set of claims -- "the cache absorbs the
read load", "the feed read is cheap", "a dead shard costs only its slice" -- and a claim is worth
exactly as much as the measurement behind it. On a whiteboard those claims are boxes and arrows, and a
box labelled *cache* helps nothing; it is a drawing of a thing that might help. The move that turns a
drawing into engineering is to **state the claim as a budget** -- a concrete bound on work or latency
per request -- and then **measure whether the running system meets it under load**.

This lesson does that for the feed you built. The central claim of fan-out on write was that it makes
a feed read cheap. "Cheap" is a drawing. The budget is a number: *a feed read touches at most one
backend operation, no matter how many accounts the reader follows*. That is a falsifiable statement.
You can drive reads at the system and count the backend operations each one does, and the system
either meets the budget or it does not. The push feed will meet it for everyone; the pull feed will
meet it only for readers who follow almost nobody, and will miss it by exactly the following count for
everyone else. Neither of those is an opinion once you have measured it.

```mermaid
flowchart TB
  C["claim: the feed read is cheap"] --> B["budget: <= 1 backend op per read"]
  B --> M["measure: drive reads, count ops"]
  M --> P["push feed: ops = 1 for every reader -> meets budget"]
  M --> U["pull feed: ops = following count -> misses budget for heavy followers"]
  P --> D["defend the design with the number"]
  U --> D
```

## Two readers, two strategies

Set up a store with two readers who are deliberately different. `heavy` follows twenty-five accounts;
`light` follows three. Under push, each reader has a single precomputed feed list. Under pull, a
reader's feed is gathered by reading the outbox of every account they follow. Stand it up and wait for
readiness:

```console runnable
$ docker network create feed
cee200b213b117e2fc026a346162f571e73307a0ad096395f2af17c393f274bf
$ docker run -d --name store --network feed redis:7-alpine
d9cf9968bed7f4e17adc913927fae541c13133b000d6c14b4ccd4eead3a285a2
$ docker run -d --name app --network feed redis:7-alpine tail -f /dev/null
35ecb7e659eda1a943a34f74bdfd8b68e686668386b509427412f4c6348939bf
$ wait-for --timeout 30 -- docker exec app redis-cli -h store PING
```

Build the graph and the data. `heavy` follows `g0`..`g24`, `light` follows `g0`..`g2`, every followed
account has an outbox with a post in it, and each reader has a precomputed push feed:

```console runnable
$ for i in $(seq 0 24); do \
    docker exec app redis-cli -h store SADD following:heavy "g$i" >/dev/null; \
    docker exec app redis-cli -h store LPUSH "outbox:g$i" "g$i:post" >/dev/null; \
  done
$ for i in $(seq 0 2); do docker exec app redis-cli -h store SADD following:light "g$i" >/dev/null; done
$ docker exec app redis-cli -h store LPUSH feed:heavy "precomputed" >/dev/null
$ docker exec app redis-cli -h store LPUSH feed:light "precomputed" >/dev/null
$ docker exec app redis-cli -h store SCARD following:heavy
25
$ docker exec app redis-cli -h store SCARD following:light
3
```

## Measure the work each read does

The budget is one backend operation per read. For the push feed, a read is a single `LRANGE` of the
precomputed list, so the work is one operation whatever the reader's following count. For the pull
feed, a read loops the reader's following set and reads each outbox, so the work is the following
count. Drive a burst of reads for each reader under each strategy, and for every read capture the
number of backend operations and whether it met the budget. Each read is transient -- it depends on
the store being up at that instant -- so capture it and assert the invariant over the record.

```console runnable
$ : > /tmp/evidence.jsonl
$ B=1
$ push_read() { \
    r="$1"; docker exec app redis-cli -h store LRANGE "feed:$r" 0 9 >/dev/null; \
    ops=1; if [ "$ops" -le "$B" ]; then met=1; else met=0; fi; \
    cap pushread reader="$r" ops="$ops" met="$met"; \
  }
$ pull_read() { \
    r="$1"; ops=0; \
    for g in $(docker exec app redis-cli -h store SMEMBERS following:$r); do \
      docker exec app redis-cli -h store LRANGE "outbox:$g" 0 9 >/dev/null; \
      ops=$((ops + 1)); \
    done; \
    if [ "$ops" -le "$B" ]; then met=1; else met=0; fi; \
    cap pullread reader="$r" ops="$ops" met="$met"; \
  }
$ for n in $(seq 1 10); do push_read heavy; push_read light; done
$ for n in $(seq 1 10); do pull_read heavy; pull_read light; done
$ assert-evidence pushread --where ops=1 --count 20
assert-evidence ok: event=pushread where=ops=1 matches=20
$ assert-evidence pushread --where met=1 --count 20
assert-evidence ok: event=pushread where=met=1 matches=20
$ assert-evidence pullread --where ops=25 --count 10
assert-evidence ok: event=pullread where=ops=25 matches=10
$ assert-evidence pullread --where ops=3 --count 10
assert-evidence ok: event=pullread where=ops=3 matches=10
$ assert-evidence pullread --where met=0 --count 20
assert-evidence ok: event=pullread where=met=0 matches=20
```

Read those assertions as the defense of the design, and note that each matches on a single field,
because that is what `assert-evidence --where` compares. Every one of the twenty push reads did one
backend operation and met the budget -- and since that holds for all twenty, it holds for `heavy`,
who follows twenty-five accounts, because the push feed is precomputed and the read does not care how
many people the reader follows. The pull reads that did twenty-five operations are `heavy`'s (only a
reader following twenty-five accounts produces twenty-five operations), and the ones that did three
are `light`'s; not one of the twenty pull reads met the one-op budget. The claim "the push feed read
is cheap" is now the measured fact "one backend operation per read, independent of following count",
and the claim "pull does not scale" is the measured fact "work equals following count, so no pull read
meets the budget". No diagram asserted any of this; the running system did.

## The latency is reported, not graded

There is a second number here, and how you treat it is the methodology point. The assertions above are
on **operation counts**, which are a structural property of the design: a push read is one operation
and a pull read is the following count, on any machine, every run, forever. That is why they are safe
to grade -- they are invariants, not measurements of the box. Latency is different. You can time the
burst and report reads per second, and you should, because it is how you communicate the design's
real-world cost. But you must never assert a latency threshold in a check, because it varies with the
machine, the scheduler, the noise of a shared host, and the phase of the moon. A check that asserts
"p99 under 5 ms" grades the sandbox, not the design, and it will flake.

So time the two strategies for the heavy reader and report the numbers as evidence, with no assertion
on them:

```console runnable
$ t0=$(date +%s%N); for n in $(seq 1 10); do docker exec app redis-cli -h store LRANGE feed:heavy 0 9 >/dev/null; done; t1=$(date +%s%N); \
    echo "push: $(( (t1 - t0) / 10000000 )) ms per read (approx)"
push: 49 ms per read (approx)
$ t0=$(date +%s%N); for n in $(seq 1 10); do for g in $(docker exec app redis-cli -h store SMEMBERS following:heavy); do docker exec app redis-cli -h store LRANGE outbox:$g 0 9 >/dev/null; done; done; t1=$(date +%s%N); \
    echo "pull: $(( (t1 - t0) / 10000000 )) ms per read (approx)"
pull: 1507 ms per read (approx)
```

The push read is one round trip; the pull read for `heavy` is twenty-five, so it is slower by roughly
that factor, and the printed numbers will show it. But the thing you defend the design with is the
operation-count invariant, which is identical on every machine, and the latency is the evidence you
present to say what that invariant costs in milliseconds here. Grade the invariant, report the
latency.

```mermaid
sequenceDiagram
  participant R as reader (heavy, follows 25)
  participant S as store
  participant E as evidence
  Note over R,S: push -- precomputed feed
  R->>S: LRANGE feed:heavy (1 op)
  S-->>R: feed
  R->>E: cap pushread ops=1 met=1
  Note over R,S: pull -- gather 25 outboxes
  R->>S: LRANGE outbox:g0 .. outbox:g24 (25 ops)
  S-->>R: 25 lists to merge
  R->>E: cap pullread ops=25 met=0
  Note over E: grade ops (invariant), report latency (evidence)
```

## The practice: state the budget, measure, defend

```task
id: xmd-measure-the-budget
title: "Measure the feed read against its budget and assert the invariant"
goal: |
  The setup has built a docker network `feed` with a Redis `store` and a client `app`. Reader `heavy`
  follows 25 accounts (`g0`..`g24`) and reader `light` follows 3 (`g0`..`g2`); every followed account
  has an outbox with a post, and each reader has a precomputed push feed `feed:<reader>`. The evidence
  file is truncated.

  The design's budget is one backend operation per feed read. Measure both strategies against it.

  1. Push read. For a reader, read `feed:<reader>` once with `LRANGE`. The work is 1 operation. Capture
     `pushread reader=<r> ops=1 met=1` (it meets the budget of 1). Do 10 push reads each for `heavy`
     and `light`, 20 in all.
  2. Pull read. For a reader, loop their `following:<r>` set and read each account's outbox with
     `LRANGE`, counting operations. The work equals the following count. Capture `pullread reader=<r>
     ops=<n> met=<0 or 1>` where `met=1` only if `ops <= 1`. Do 10 pull reads each for `heavy` and
     `light`.

  The invariants: all 20 push reads did exactly 1 operation and met the budget regardless of following
  count; the pull reads that did 25 operations are `heavy`'s and the ones that did 3 are `light`'s; and
  no pull read met the one-op budget. Capture each read with `cap` and let the checks assert the counts
  on a single field each -- `assert-evidence --where` matches one field -- and do not assert any
  latency.
folder: /home/learner/lab/feed/measure
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f store app >/dev/null 2>&1 || true
  docker network rm feed >/dev/null 2>&1 || true
  docker network create feed >/dev/null
  docker run -d --name store --network feed redis:7-alpine >/dev/null
  docker run -d --name app --network feed redis:7-alpine tail -f /dev/null >/dev/null
  mkdir -p /home/learner/lab/feed/measure
  wait-for --timeout 30 -- docker exec app redis-cli -h store PING
  docker exec app redis-cli -h store FLUSHALL >/dev/null
  for i in $(seq 0 24); do
    docker exec app redis-cli -h store SADD following:heavy "g$i" >/dev/null
    docker exec app redis-cli -h store LPUSH "outbox:g$i" "g$i:post" >/dev/null
  done
  for i in $(seq 0 2); do docker exec app redis-cli -h store SADD following:light "g$i" >/dev/null; done
  docker exec app redis-cli -h store LPUSH feed:heavy "precomputed" >/dev/null
  docker exec app redis-cli -h store LPUSH feed:light "precomputed" >/dev/null
hints:
  - "A push read is one LRANGE of feed:$r, so ops is always 1; cap pushread reader=\"$r\" ops=1 met=1."
  - "A pull read loops SMEMBERS following:$r and does one LRANGE per followed account; count with ops=$((ops + 1))."
  - "Decide met in the shell: if [ \"$ops\" -le 1 ]; then met=1; else met=0; fi -- so heavy (25) gives met=0 and light (3) gives met=0, push (1) gives met=1."
  - "assert-evidence pushread --where ops=1 --count 20 is the headline: the push read cost does not grow with following count. Match one field per assertion -- --where takes a single k=v."
checks:
  - name: "every push read did one backend operation, both readers, 20 total"
    run: assert-evidence pushread --where ops=1 --count 20 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "every push read met the one-op budget"
    run: assert-evidence pushread --where met=1 --count 20 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the pull reads that did 25 operations are heavy's -- work grows with following count"
    run: assert-evidence pullread --where ops=25 --count 10 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the pull reads that did 3 operations are light's"
    run: assert-evidence pullread --where ops=3 --count 10 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "no pull read met the one-op budget -- all 20 missed it"
    run: assert-evidence pullread --where met=0 --count 20 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  B=1
  for n in $(seq 1 10); do
    for r in heavy light; do
      docker exec app redis-cli -h store LRANGE "feed:$r" 0 9 >/dev/null
      cap pushread reader="$r" ops=1 met=1
    done
  done
  for n in $(seq 1 10); do
    for r in heavy light; do
      ops=0
      for g in $(docker exec app redis-cli -h store SMEMBERS following:$r); do
        docker exec app redis-cli -h store LRANGE "outbox:$g" 0 9 >/dev/null
        ops=$((ops + 1))
      done
      if [ "$ops" -le "$B" ]; then met=1; else met=0; fi
      cap pullread reader="$r" ops="$ops" met="$met"
    done
  done
```

Clean up:

```console runnable
$ docker rm -f store app
store
app
$ docker network rm feed
feed
```

That closes the design dojo. You built a feed and a typeahead, and for each one you refused to defend a
drawing. The feed's "cheap read" became one backend operation per read, measured, independent of
following count; the typeahead's "fast lookup" became a latency and a memory number for two real index
structures that return the same answer. The habit is the lesson: state the claim as a budget, drive the
system under load, grade the invariant that holds on every machine, and report the latency that holds
on this one. A design you can measure is a design you can defend, and a design you can only draw is a
hope with good handwriting.

```quiz
id: md-budget
question: "What does it mean to state a design claim as a budget, and why is that better than a diagram?"
options:
  - text: "A budget is a concrete, falsifiable bound on work or latency per request -- like 'a feed read touches at most one backend operation' -- that a running system can be measured against, whereas a diagram only names components without proving any of them meet a bound"
    correct: true
  - text: "A budget is a cost estimate in dollars, which a diagram cannot express"
    correct: false
  - text: "A budget is a diagram with numbers written next to the boxes, so it is the same thing with more detail"
    correct: false
  - text: "A budget is the maximum number of services allowed in the design, enforced at review time"
    correct: false
explain: "A diagram asserts that a component exists, not that it meets any requirement -- a box labelled cache is a drawing of a thing that might help. A budget turns the claim into a number you can test: bound the work or latency per request, then drive load and measure whether the system stays under the bound. 'The feed read is cheap' is an adjective; 'the feed read touches at most one backend operation regardless of following count' is a budget you can confirm or falsify by counting operations, which is what makes the design defensible rather than merely drawn."
```

```quiz
id: md-invariant-vs-latency
question: "The lab asserts the operation count per read but only prints the latency without asserting it. Why the difference?"
options:
  - text: "The operation count is a structural invariant of the design -- one op for a push read, following-count for a pull read -- identical on every machine and every run, so it is safe to grade; latency varies with the host, scheduler and load, so asserting a latency threshold grades the sandbox, not the design, and will flake"
    correct: true
  - text: "Latency is too hard to measure accurately, so it is left out of the checks entirely"
    correct: false
  - text: "Operation counts are only an approximation, while latency is exact, so latency is reported for reference"
    correct: false
  - text: "The grader cannot read timing values, only counts, so latency can never be asserted"
    correct: false
explain: "A push read does one backend operation and a pull read does one per followed account by construction, so those counts are the same everywhere -- they are invariants of the design and exactly what a check should assert. Latency is a measurement of the machine the code happens to run on: it moves with CPU, the scheduler, a noisy neighbour, and the run's luck. Asserting a latency bound grades those accidents and flakes, so you report the latency as evidence of what the invariant costs here and grade the invariant that holds anywhere. Grade the invariant, report the latency."
```

```quiz
id: md-push-independent
question: "Reader `heavy` follows 25 accounts and reader `light` follows 3. Under the push feed, both reads do exactly one backend operation. What does that measured fact establish about the design?"
options:
  - text: "A push feed read's cost is independent of how many accounts the reader follows, because the feed is precomputed into a single list -- so the read scales to any following count, which is the whole payoff of paying the fan-out cost at write time"
    correct: true
  - text: "The push feed is broken, because a reader who follows more accounts should do more work to read them"
    correct: false
  - text: "heavy and light must follow the same accounts, since their read cost is equal"
    correct: false
  - text: "The one operation is a measurement error; a real push read scales with following count like pull does"
    correct: false
explain: "Fan-out on write precomputes each reader's feed into one list, so a read is a single LRANGE whether the reader follows three accounts or three thousand -- the measured one-operation cost holds for both heavy and light. That independence is exactly what buying the fan-out cost at write time purchases: the read no longer walks the follower graph. It is the opposite of pull, whose read work equals the following count, which is why heavy's pull read did 25 operations and missed the budget while its push read did one and met it."
```

```mistakes
- mistake: "Defending a design with a diagram instead of a measured budget"
  fix: "A box labelled cache or an arrow labelled fan-out asserts a component exists, not that it meets any requirement. State the claim as a bound on work or latency per request, drive the system under load, and measure whether it stays under the bound. The number is the defense; the drawing is a hope."
- mistake: "Asserting a latency threshold in a grading check"
  fix: "Latency varies with the machine, the scheduler and the noise of a shared host, so a check that asserts p99 under some millisecond bound grades the sandbox and flakes. Assert the structural invariant -- operation counts, which are identical on every run -- and report the latency as evidence of what that invariant costs on this machine."
- mistake: "Claiming the push feed read is cheap without measuring its independence from following count"
  fix: "The real claim is not that it is cheap but that its cost does not grow with the reader's following count. Measure it: drive reads for a heavy and a light follower and confirm both do one backend operation. That independence is the property that makes push scale, and it is only a fact once the operation count is counted, not drawn."
- mistake: "Measuring work live in the check instead of capturing it"
  fix: "Whether a given read lands depends on the store being up at that instant, so a live re-measure races the system. Capture each read's operation count and budget outcome to evidence with cap as it happens, then assert the stable invariant over the record -- the same methodology every measured lab in the course uses."
```
