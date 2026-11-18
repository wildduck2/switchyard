---
id: the-cost-of-moving-data
title: "The cost of moving data"
summary: "Rebalancing is never free: every partition that changes nodes is shipped byte for byte across the network, and while it is in flight it competes with ordinary reads and writes for the same link. This lesson makes both halves of that bill visible on real containers. You stand up a node holding a dataset, add a second node, and move half the partitions to it over a link you have deliberately rate-limited with netsim so the transfer takes measurable seconds. You capture the bytes moved and you measure a foreground request's latency with the move idle and again with it running, and you assert the invariant that matters -- the rebalance made the foreground slower -- on the captured evidence rather than on a live race."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Trigger a partition move between two container nodes and measure the bytes that cross the wire"
  - "Rate-limit the link with netsim so a bulk move takes measurable time and contends with foreground traffic"
  - "Measure a foreground request's latency with the move idle and with it running, and show the move adds latency"
  - "Capture bytes moved and both latencies as evidence, and assert the invariant on the capture, not a live race"
  - "Explain why rebalancing competes with foreground requests and why that argues for throttling it"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Sharding: Rebalancing Partitions (Chapter 7)"
    url: https://dataintensive.net/
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "Redis cluster live reconfiguration (resharding)"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/scaling/
    kind: reference
    note: "A real system moving hash slots between nodes while serving, one slot at a time to bound the cost."
---

The previous lesson counted the keys a rebalance moves and left the number abstract. This one turns
the number into a bill with two line items, because that is how it is paid in production. The first
item is obvious once you say it: a partition that moves from one node to another is copied across the
network in full, so the data moved is real bytes on a real link, and a big rebalance is a large
transfer. The second item is the one that catches teams out: while that transfer is running it is
using the same network and disk that ordinary requests need, so foreground latency goes up for
everyone, not just the keys being moved. A rebalance is not a background chore that happens off to the
side; it is a heavy tenant that moves into the same link your users are on.

We will make both items measurable on two containers. One holds a dataset split into partitions; a
second joins and takes half of them. To see the transfer as something other than an instantaneous blur
-- the link between two containers on one box is far too fast to teach anything -- we rate-limit it
with `netsim`, exactly as the network-dial lessons did, so the move takes a few honest seconds. Then we
measure a foreground request twice: once with the link quiet, once with the move saturating it.

```mermaid
flowchart LR
  subgraph node2["node2 (the new node)"]
    FG["foreground GET /fg"]
    BULK["bulk pull of 128 partitions"]
  end
  FG --> L
  BULK --> L
  L["rate-limited link<br/>(netsim --rate)"] --> SRC["src (holds the data)"]
  L -. "both flows share the<br/>capped bandwidth" .-> N["foreground request<br/>waits behind the move"]
```

## Stand up a node with data on it

Put two containers on a network of their own. Both are `nicolaka/netshoot`, the image that carries
`tc`, `iptables` and `wget`, and both get `--cap-add NET_ADMIN` so `netsim` can shape the link between
them. `src` holds the data and serves it over the busybox HTTP server; `node2` is the empty node that
will join.

```console runnable
$ docker network create cell
c56c877373c5a9efcc1462db57acbc811897f7766bc29f22bedf9e6880c00983
$ docker run -d --name src   --network cell --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'for i in $(seq 0 255); do head -c 65536 /dev/urandom > p$i; done; \
           echo ok > health; head -c 1048576 /dev/urandom > fg; apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
7ac6f17f6056c9c9df27f97863c92bc77d4b3a4b246ca228e4ca0945b3a1389f
$ docker run -d --name node2 --network cell --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
178d30c551f6590b9b0439921a413b6ca88fcafe7123a54f4f7681c5515ca690
```

The dataset is 256 partitions of 64 KiB each -- 16 MiB in all -- plus a 1 MiB object `fg` that stands
in for a foreground request's payload, and a tiny `health` file to wait on. Do not sleep and hope the
server is up; **wait for readiness** with a bounded poll:

```console runnable
$ wait-for "docker exec node2 wget -q -T 2 -O- http://src/health" --timeout 30
```

## Rate-limit the link so the move is visible

Cap the bandwidth between the two nodes. `netsim link` takes a rate as a bandwidth string, and shapes
the egress toward the named peer on each side, so everything `node2` pulls from `src` now shares this
one narrow pipe:

```console runnable
$ netsim link src node2 --rate 10mbit
netsim: shaped src<->node2 rate 10mbit
$ netsim show
== node2 ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 rate 10Mbit seed 9647222959783652243
== src ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 rate 10Mbit seed 15354203602815767765
```

Ten megabits is about 1.25 MB/s, so the 8 MiB we are about to move will take a handful of seconds
rather than vanishing in a millisecond. That is the whole reason to cap it: a rebalance in production
*is* bandwidth-bound, and shrinking the link here reproduces that property faithfully on a box whose
real network is far too fast to behave like a WAN.

## Measure the foreground request at rest

Before moving anything, measure how long a single foreground request takes with the link quiet. Time
the fetch of `fg` from the outside, in milliseconds, so the number is the real round trip including
transfer:

```console runnable
$ start=$(date +%s.%N)
$ docker exec node2 wget -q -O /dev/null http://src/fg
$ end=$(date +%s.%N)
$ awk "BEGIN{printf \"baseline %.0f ms\n\", ($end-$start)*1000}"
baseline 1130 ms
```

At 1.25 MB/s a 1 MiB object is a bit under a second all to itself. Hold that number; it is the "before"
against which the move's cost is read.

## Trigger the rebalance and measure during it

Now the join. `node2` takes half the partitions -- 128 of the 256 -- which is the balanced share for a
cluster going from one node to two. Start the bulk pull **detached** so it runs in the background, then
immediately time the same foreground request while the move is in flight and the link is saturated:

```console runnable
$ docker exec node2 mkdir -p /tmp/pulled
$ docker exec -d node2 sh -c 'for i in $(seq 0 127); do wget -q -O /tmp/pulled/p$i http://src/p$i; done'
$ start=$(date +%s.%N)
$ docker exec node2 wget -q -O /dev/null http://src/fg
$ end=$(date +%s.%N)
$ awk "BEGIN{printf \"during %.0f ms\n\", ($end-$start)*1000}"
during 1373 ms
```

The foreground request is slower now -- often roughly double -- because its bytes and the move's bytes
are queued through the same capped link, and TCP shares the bandwidth between the two flows. Nothing
about `src` changed: it is the same server, answering the same request, over a link that is simply busy
with the rebalance. That is the second line item on the bill, and it is the one no capacity plan for
the steady state ever shows.

Wait for the move to finish, then weigh it. The bytes moved are exactly the 128 partitions of 64 KiB:

```console runnable
$ wait-for 'test "$(docker exec node2 ls /tmp/pulled | wc -l)" -eq 128' --timeout 120
$ docker exec node2 sh -c 'cat /tmp/pulled/p* | wc -c'
8388608
```

That is 8,388,608 bytes -- 8 MiB -- shipped to add one node, and in a real cluster the partitions are
gigabytes, not kilobytes. This is why you move no more than you must, and why the strategies in the
last lesson are judged first on how few partitions a join disturbs.

## Assert on the capture, not the race

Whether the foreground request is slow *right now* depends on catching it while the move is in flight,
which is a race. So we do not assert on a live request. We **capture** the two latencies and the bytes
moved as evidence while they are true, derive the verdict -- did the move add latency? -- and assert
that invariant against the record. The exact milliseconds vary with the box; the direction does not,
because a move sharing the link cannot make the foreground faster.

```mermaid
sequenceDiagram
  participant Exp as Experiment
  participant Cap as cap
  participant Ev as /tmp/evidence.jsonl
  participant Chk as check (later)
  Exp->>Cap: cap latency phase=baseline ms=820
  Exp->>Cap: cap latency phase=during ms=1680
  Exp->>Cap: cap move bytes=8388608
  Cap->>Ev: one JSON line each
  Exp->>Exp: during > baseline ? cap rebalance added=yes
  Chk->>Ev: assert-evidence rebalance --where added=yes
  Note over Chk: invariant on the record,<br/>not a live request
```

Tidy up when you are done, so the next lesson starts from nothing:

```console runnable
$ netsim heal src node2
netsim: healed src<->node2
$ docker rm -f src node2
src
node2
$ docker network rm cell
cell
```

```quiz
id: cm-two-costs
question: "What are the two distinct costs a rebalance imposes, as this lesson measures them?"
options:
  - text: "The bytes of the moved partitions crossing the network, and the extra latency those bytes add to foreground requests sharing the same link"
    correct: true
  - text: "The CPU to rehash every key, and the disk to rewrite the key-to-partition map"
    correct: false
  - text: "The downtime while the store is offline, and the time to bring it back up"
    correct: false
  - text: "The cost of the new node's hardware, and the cost of the network switch"
    correct: false
explain: "A rebalance copies each moved partition across the network in full, which is the first, obvious cost -- real bytes on a real link. The second is that while that transfer runs it competes with ordinary reads and writes for the same network and disk, so foreground latency rises for traffic that has nothing to do with the move. The store never goes offline, so there is no downtime cost; the costs are the transfer itself and the contention it creates."
```

```quiz
id: cm-rate-limit
question: "Why does the lesson rate-limit the link with `netsim link src node2 --rate 10mbit` before moving the data?"
options:
  - text: "So the transfer takes measurable seconds and visibly contends with foreground traffic, reproducing a real bandwidth-bound rebalance that a too-fast local link would hide"
    correct: true
  - text: "To make the move more reliable, because an uncapped link drops packets"
    correct: false
  - text: "Because netsim can only move data over a rate-limited link"
    correct: false
  - text: "To reduce the total bytes moved, so the experiment finishes sooner"
    correct: false
explain: "Two containers on one box share an in-kernel link that moves 8 MiB in a blink, which teaches nothing about a rebalance -- the contention and the duration are both invisible. Capping the link to 10 mbit makes the move take a few seconds and forces the foreground request to share the narrow pipe, which is exactly how a real rebalance behaves on a real network. The rate cap does not change the bytes moved; it makes their cost observable."
```

```quiz
id: cm-assert-capture
question: "Why capture the baseline and during-move latencies with `cap` and assert the verdict with `assert-evidence`, rather than having a check time a live request during the move?"
options:
  - text: "Whether a request is slow depends on catching it while the move is in flight, which is a race that grades at random; the captured latencies make a stable record to assert the invariant against"
    correct: true
  - text: "assert-evidence measures latency more precisely than timing a request does"
    correct: false
  - text: "Checks may not run docker commands, so they can only read the evidence file"
    correct: false
  - text: "cap throttles the move so the check has time to observe it"
    correct: false
explain: "The move lasts only a few seconds, and whether a live check lands inside that window depends on scheduling you do not control, so the same check would pass and fail at random. Capturing both latencies the instant they are measured writes down facts that stay true, and the assertion then reads a stable record: during exceeds baseline, so the rebalance added latency. You assert the direction, which is an invariant, not the millisecond, which is not."
```

```quiz
id: cm-why-throttle
question: "Given that a rebalance competes with foreground requests for the link, what does that argue for in a production system?"
options:
  - text: "Throttling the rebalance so it uses only spare bandwidth, trading a slower move for protected foreground latency"
    correct: true
  - text: "Running the rebalance as fast as possible so the contention window is as short as possible"
    correct: false
  - text: "Taking the store offline during the rebalance so there is no foreground traffic to compete with"
    correct: false
  - text: "Never rebalancing, since any move hurts foreground latency"
    correct: false
explain: "Because the move and the foreground traffic share the link, an unthrottled rebalance can saturate it and spike user-facing latency. Real systems cap the rebalance rate -- move one slot or one partition at a time, limit its bandwidth -- so it uses mostly spare capacity and the foreground is protected, accepting that the move takes longer. Running flat out shortens the window but makes the spike worse while it lasts, and taking the store offline defeats the point of rebalancing live; never rebalancing is not an option when a node has to join or leave."
```

## Practice

```task
id: cm-measure-the-bill
title: "Weigh a rebalance: bytes moved and latency added"
goal: |
  The setup has built a network `cell` with a node `src` holding 256 partitions of 64 KiB each (plus a
  1 MiB object `fg` and a `health` file), and an empty node `node2`. Both carry `--cap-add NET_ADMIN`.
  The link between them is already rate-limited to 10 mbit with `netsim`, and `/tmp/evidence.jsonl` has
  been truncated.

  Weigh a rebalance that moves half the data to the new node, and prove it added foreground latency:

  1. Measure a baseline: time `docker exec node2 wget -q -O /dev/null http://src/fg` in milliseconds
     with the link quiet, and `cap latency phase=baseline ms=<n>`.
  2. Start the move detached -- pull partitions `p0` through `p127` into `/tmp/pulled` on `node2` -- and
     while it runs, time the same `fg` request again and `cap latency phase=during ms=<n>`.
  3. Wait for the move to finish (128 files in `/tmp/pulled`), count the bytes moved with
     `cat /tmp/pulled/p* | wc -c`, and `cap move bytes=<n>`.
  4. If the during latency is greater than the baseline, `cap rebalance added=yes`, otherwise
     `cap rebalance added=no`. Then write `verdict.txt` with the single line `added_latency=yes`,
     derived by asserting the evidence so the file is written only when the invariant held.

  The milliseconds vary with the box, so you never assert them -- you assert that the move made the
  foreground slower, which holds on any machine because a move sharing the link cannot speed it up.
folder: /home/learner/lab/rebal/cost
setup: |
  mkdir -p /home/learner/lab/rebal/cost
  rm -f /home/learner/lab/rebal/cost/*.txt
  : > /tmp/evidence.jsonl
  docker rm -f src node2 >/dev/null 2>&1 || true
  docker network rm cell >/dev/null 2>&1 || true
  docker network create cell >/dev/null
  docker run -d --name src --network cell --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'for i in $(seq 0 255); do head -c 65536 /dev/urandom > p$i; done; echo ok > health; head -c 1048576 /dev/urandom > fg; apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name node2 --network cell --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker exec node2 mkdir -p /tmp/pulled
  wait-for "docker exec node2 wget -q -T 2 -O- http://src/health" --timeout 30
  netsim link src node2 --rate 10mbit
hints:
  - "Time a request from the node with the host clock: `start=$(date +%s.%N); docker exec node2 wget -q -O /dev/null http://src/fg; end=$(date +%s.%N)`, then `awk \"BEGIN{printf \\\"%.0f\\\", ($end-$start)*1000}\"`."
  - "Run the move in the background with `docker exec -d node2 sh -c 'for i in $(seq 0 127); do wget -q -O /tmp/pulled/p$i http://src/p$i; done'`, then measure `fg` immediately so the two overlap."
  - "Wait for the move with `wait-for 'test \"$(docker exec node2 ls /tmp/pulled | wc -l)\" -eq 128' --timeout 120` before counting bytes."
  - "Compare the two latencies with awk: `awk \"BEGIN{exit !($during > $baseline)}\"` exits zero when during is larger."
checks:
  - name: "The bytes moved are the 128 partitions of 64 KiB"
    run: assert-evidence move --where bytes=8388608 && echo INVARIANT_HELD
    expect: "INVARIANT_HELD"
  - name: "The rebalance added foreground latency"
    run: assert-evidence rebalance --where added=yes && echo INVARIANT_HELD
    expect: "INVARIANT_HELD"
  - name: "A baseline latency was recorded"
    run: assert-evidence latency --where phase=baseline && echo INVARIANT_HELD
    expect: "INVARIANT_HELD"
  - name: "The verdict file records the invariant"
    run: cd /home/learner/lab/rebal/cost && test -s verdict.txt && cat verdict.txt
    expect: "added_latency=yes"
solution: |
  cd /home/learner/lab/rebal/cost
  start=$(date +%s.%N); docker exec node2 wget -q -O /dev/null http://src/fg; end=$(date +%s.%N)
  baseline=$(awk "BEGIN{printf \"%.0f\", ($end-$start)*1000}")
  cap latency phase=baseline ms=$baseline
  docker exec -d node2 sh -c 'for i in $(seq 0 127); do wget -q -O /tmp/pulled/p$i http://src/p$i; done'
  start=$(date +%s.%N); docker exec node2 wget -q -O /dev/null http://src/fg; end=$(date +%s.%N)
  during=$(awk "BEGIN{printf \"%.0f\", ($end-$start)*1000}")
  cap latency phase=during ms=$during
  wait-for 'test "$(docker exec node2 ls /tmp/pulled | wc -l)" -eq 128' --timeout 120
  bytes=$(docker exec node2 sh -c 'cat /tmp/pulled/p* | wc -c' | tr -dc 0-9)
  cap move bytes=$bytes
  if awk "BEGIN{exit !($during > $baseline)}"; then cap rebalance added=yes; else cap rebalance added=no; fi
  : > verdict.txt
  assert-evidence rebalance --where added=yes && echo "added_latency=yes" >> verdict.txt
```

```command
id: cm-count-bytes
question: "Write the command that counts the exact number of bytes in all the pulled partition files on node2 (files /tmp/pulled/p* ), printing only the number."
accept:
  - "docker exec node2 sh -c 'cat /tmp/pulled/p* | wc -c'"
  - "docker exec node2 sh -c 'cat /tmp/pulled/p* | wc -c' | tr -dc 0-9"
placeholder: "docker exec node2 sh -c '...'"
explain: "Concatenating the files and counting with `wc -c` gives the exact byte total -- the real size of the data the rebalance moved -- rather than the block-rounded figure `du` would report. Here that is 8,388,608 bytes: 128 partitions of 65,536 bytes each."
```

## What to carry away

A rebalance is paid twice: once in the bytes it ships, which you can read off the data moved, and once
in the latency it adds to everything else using the link while it runs, which you have to catch in the
act. The first cost is why the last lesson judged strategies by how few partitions a change disturbs;
the second is why production systems throttle the move, trickling partitions across so the rebalance
lives on spare bandwidth instead of the bandwidth your users are on. You measured both on two
containers and asserted the one invariant that survives a noisy box: the move made the foreground
slower. The rest of this part takes the routing problem the other way -- not how a partition moves, but
how a request finds the partition it wants once the map keeps changing underneath it.
