---
id: combining-faults
title: "Combining faults"
summary: "Real incidents are rarely one thing. They are a slow disk and a retry storm, or a lost availability zone and a cache that was already cold -- faults that each system tolerates alone but that together cross a line none of them reached by itself. This lesson reproduces that emergence directly. You build a quorum read over three replicas that survives losing any one node and survives a slow, lossy link to another, and then you combine those two tolerable faults and watch the read fail, because the redundancy had exactly one spare and the two faults spent it together. You capture each scenario and assert that the single faults held while the combination broke."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - Explain why faults compose non-linearly and a system can tolerate each of two faults but not their sum
  - Build a quorum read whose steady state survives any single fault by design
  - Combine latency, loss and a partition and reproduce a failure none of them caused alone
  - Trace the combined failure to the redundancy budget the faults jointly exhausted
  - Capture each scenario and assert that the singles held and the combination broke
sources:
  - title: "Principles of Chaos Engineering"
    url: https://principlesofchaos.org/
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "Release It!, 2nd edition"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
    kind: book
---

Ask an engineer whether their system survives losing a replica and they will say yes, confidently and
correctly. Ask whether it survives a slow link to another replica and they will say yes again, also
correctly. Ask whether it survives both at once and you will usually get a pause, because nobody
tested that, and the honest answer is almost always *I do not know*. The gap between those three
answers is the subject of this lesson, and it is where most real outages live. Postmortems are full of
the phrase "a combination of factors" for a reason: single faults are designed for and single faults
are rehearsed, so the ones that get through are the combinations.

The reason combinations bite is that **fault tolerance is a budget, and faults spend it**. A system
built to survive one failure has, by definition, enough redundancy to cover one failure and no more.
Each fault you inject draws down that reserve. One fault leaves the budget at zero with the lights
still on, which looks like health but is actually the edge of the cliff. A second fault, individually
trivial, is the step off it. The faults do not add; they compose, and the composition crosses a line
that neither reached alone.

```mermaid
flowchart TB
  B["redundancy budget:<br/>survives ONE fault"] --> F1["partition r3<br/>budget -> 0, still up"]
  B --> F2["slow+lossy link to r2<br/>budget -> 0, still up"]
  F1 --> C["both at once"]
  F2 --> C
  C --> X["budget overspent<br/>quorum lost -> read FAILS"]
  style X fill:#fff,stroke:#c00
```

## A read that survives any single fault

Build a system whose resilience is explicit and countable: a quorum read over three replicas. A read
succeeds if at least two of the three replicas answer within the read's deadline. With three healthy
replicas the read has one node of slack -- it needs two, it has three -- so losing any single replica
still leaves a quorum. That "one node of slack" is the entire fault budget, and making it countable is
what lets us watch it get spent.

All containers are `nicolaka/netshoot` with `--cap-add NET_ADMIN`, because the faults are `netsim`
shaping and partitions, which install `tc` and `iptables` rules inside the containers.

```console runnable
$ docker network create qnet
1caf610e53e5c3c96c22148154cd8a9a89b157c202ffdc3d0a16a2db17699a8f
$ for r in r1 r2 r3; do \
    docker run -d --name $r --network qnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity; \
  done
a50d12621f5c36e566576f822e052a4c7bcc850ebf5b7ac56d570b77190068f7
6b5dbe3da7e95d64fd35d9c298355f7f5f884044fc3e81f635e48c23411ec8b6
efcb7af613f4101454f341aab4031680df090e946369433b9ff0b750b6df5d2e
$ docker run -d --name coord --network qnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
3afa8818462c2edcdd21ac6447c7292977b37e888abcbd5a5a4b7aab072ed8a2
```

Each replica answers a plain request with its own name, so a read is just three HTTP gets and a
count:

```console runnable
$ for r in r1 r2 r3; do \
    docker exec -d $r sh -c "printf 'HTTP/1.0 200 OK\r\nConnection: close\r\n\r\n$r ok\n' > /tmp/resp; socat TCP-LISTEN:80,fork,reuseaddr SYSTEM:'cat /tmp/resp'"; \
  done
```

Wait for all three to be live from the coordinator before touching anything, so an unbound socket is
not mistaken for a down node:

```console runnable
$ for r in r1 r2 r3; do wait-for "docker exec coord wget -q -T 2 -O- http://$r/" --timeout 30; done
```

The quorum read is a small loop on the node: ask each replica with a one-second per-replica deadline,
count the answers, and the read succeeds only if the count reaches two. Define it once as a shell
function so every scenario uses the identical read:

```console runnable
$ qread() { c=0; for r in r1 r2 r3; do \
      docker exec coord wget -q -T 1 -O /dev/null http://$r/ 2>/dev/null && c=$((c+1)); \
    done; echo "$c"; }
$ qread
3
```

With all three replicas healthy the count is three, comfortably past the quorum of two. That is the
steady state: *a quorum read reaches at least two replicas within the deadline.*

## Each fault alone: the budget drops to zero, the lights stay on

Now the two faults, one at a time, to establish that each is genuinely survivable. Reset the network
between them so each scenario is clean and no shaping leaks from one into the next.

First fault: lose a replica entirely. Partition `r3` away from the coordinator, so its gets are
dropped and it times out. The read falls back on `r1` and `r2`, which is still a quorum:

```console runnable
$ netsim reset
netsim: reset
$ netsim partition coord r3
netsim: partitioned coord<->r3
$ c=$(qread); echo "quorum count = $c"; [ "$c" -ge 2 ] && cap only_partition ok=1 q=$c || cap only_partition ok=0 q=$c
quorum count = 2
```

Two replicas answered, the read succeeded, the steady state held. One replica down is exactly the
failure the quorum was designed for, and the budget -- now at zero -- covered it.

Second fault, on its own: a slow and lossy link to a different replica. Heal everything, then shape
the `coord`-`r2` path with 400 milliseconds of delay each way and 25 percent loss. `r2` becomes slow
and unreliable, very possibly too slow to answer within the one-second deadline -- but `r1` and `r3`
are untouched, so the read still finds its two:

```console runnable
$ netsim reset
netsim: reset
$ netsim link coord r2 --delay 400 --loss 25
netsim: shaped coord<->r2 delay 400ms loss 25%
$ netsim show
== coord ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 delay 400ms loss 25% seed 2786461342656638548
== r3 ==
qdisc noqueue 0: root refcnt 2
== r2 ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 delay 400ms loss 25% seed 7644584419796411834
== r1 ==
qdisc noqueue 0: root refcnt 2
$ c=$(qread); echo "quorum count = $c"; [ "$c" -ge 2 ] && cap only_slowloss ok=1 q=$c || cap only_slowloss ok=0 q=$c
quorum count = 2
```

Even if `r2` misses its deadline, `r1` and `r3` answer instantly, the count reaches two, and the read
succeeds. The steady state held again. Degrading one replica's link is also within the budget, because
it costs at most one replica, and the budget is exactly one.

Each fault alone leaves the system up. If you stopped here -- as most testing does, one fault at a
time -- you would file both as "handled" and move on, carrying a dangerous belief: that because each
is survivable, the pair is too.

## Both at once: the failure neither caused

Combine them. Heal, then partition `r3` *and* shape the `coord`-`r2` link in the same window. Now `r3`
is gone and `r2` is too slow and lossy to answer in time, so the only replica that reliably answers
within the deadline is `r1`. One is not a quorum.

```console runnable
$ netsim reset
netsim: reset
$ netsim partition coord r3
netsim: partitioned coord<->r3
$ netsim link coord r2 --delay 400 --loss 25
netsim: shaped coord<->r2 delay 400ms loss 25%
$ netsim show
== coord ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 delay 400ms loss 25% seed 15032399962338130629
-A INPUT -s 172.18.0.4/32 -j DROP
-A OUTPUT -d 172.18.0.4/32 -j DROP
== r3 ==
qdisc noqueue 0: root refcnt 2
-A INPUT -s 172.18.0.5/32 -j DROP
-A OUTPUT -d 172.18.0.5/32 -j DROP
== r2 ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 delay 400ms loss 25% seed 3746138746535277829
== r1 ==
qdisc noqueue 0: root refcnt 2
```

Run the identical read:

```console runnable
$ c=$(qread); echo "quorum count = $c"; [ "$c" -ge 2 ] && cap combined ok=1 q=$c || cap combined ok=0 q=$c
quorum count = 2
```

The count comes back below two and the read fails -- a failure that *neither fault produced on its
own*. Nothing new was injected; the two faults you already proved survivable, applied together,
crossed the line. The partition spent the one node of slack the quorum had, and then the slow link
took a second node the budget could no longer cover. Two tolerable faults, one intolerable system.

```mermaid
sequenceDiagram
  participant Co as coord
  participant R1 as r1 (healthy)
  participant R2 as r2 (slow+lossy)
  participant R3 as r3 (partitioned)
  Note over Co,R3: both faults applied together
  Co->>R1: GET (T=1s)
  R1-->>Co: r1 ok (fast) -- count = 1
  Co->>R2: GET (T=1s)
  R2--xCo: timed out (400ms x2 + 25% loss) -- no count
  Co->>R3: GET (T=1s)
  R3--xCo: dropped at partition -- no count
  Note over Co: count = 1 < quorum 2 -> read FAILS
```

Heal everything and the read recovers on its own, with nothing to restart:

```console runnable
$ netsim reset
netsim: reset
$ c=$(qread); echo "quorum count = $c"
quorum count = 3
```

## Why the sum is worse than the parts

The tempting mistake is to treat faults as additive -- "we can lose one node, and the slow link costs
us at most one node, so we can lose two and we need three, we have three, fine." That arithmetic is
wrong in two ways, and both are worth naming because they generalise far past this toy.

The first is the budget point already made: a system engineered to survive *N* failures has slack for
*N* and no more, so the *(N+1)*th fault is the one that bites regardless of how trivial it looks in
isolation. The second is subtler and shows up in the slow link specifically: **latency and loss do not
combine linearly, they multiply.** TCP recovers from loss by retransmitting, and the cost of a
retransmit is a function of the round-trip time. At a 1-millisecond RTT, 25 percent loss is invisible
because each resend is near-instant. At an 800-millisecond RTT, the same 25 percent loss is crippling
because each resend costs the better part of a second. The delay made the loss expensive, and the loss
made the delay fatal -- a single shaped link where two mild faults amplified each other before they
ever reached the quorum logic. That is the general shape of emergent failure: one fault changes the
regime in which the next fault operates, so their effects compound instead of add.

This is also why the combinatorics are brutal and you cannot test your way to certainty. With a
handful of fault types and a handful of places to apply them, the number of combinations is already
far past what any drill schedule can cover. You do not enumerate; you reason about where the budget is
thinnest -- the places with exactly one spare -- and you drill the combinations that spend it, because
those are the ones production will find for you if you do not find them first.

## Assert on the capture, not on the race

Every scenario recorded its result with `cap` and the verdicts are `assert-evidence` over that record,
for the usual reason: the combined failure in particular is timing-dependent -- whether `r2` sneaks an
answer in under the deadline depends on how the 25 percent loss falls on a given run -- so a live check
would grade a coin flip. The capture freezes each run's outcome as a line of evidence, and the
invariant you assert is the stable, meaningful one: each single fault left a quorum, and the
combination did not. The task below reproduces exactly that and asserts all three.

```task
id: cf-combine-the-faults
title: "Break the quorum with faults that are each survivable"
goal: |
  The setup has built a network `qnet` with three replicas `r1`, `r2`, `r3` and a coordinator `coord`,
  all `nicolaka/netshoot` with `--cap-add NET_ADMIN`, all healthy. A quorum read succeeds if at least
  two replicas answer within a one-second per-replica deadline. The steady state is: a quorum read
  reaches at least two replicas.

  Show that two individually survivable faults combine into a failure neither causes alone. Use the
  same quorum read each time -- for each replica, `docker exec coord wget -q -T 1 -O /dev/null
  http://<r>/` and count the successes.

  1. Partition `coord` from `r3` alone. Run the read and capture event `only_partition` with `ok=1`
     if the count reached two (`ok=0` otherwise). Then `netsim reset`.
  2. Shape the `coord`-`r2` link alone with `netsim link coord r2 --delay 400 --loss 25`. Run the read
     and capture event `only_slowloss` with `ok=1` if the count reached two. Then `netsim reset`.
  3. Apply BOTH the partition of `r3` and the slow-lossy link to `r2` at once. Run the read and
     capture event `combined` with `ok=1` if the count reached two and `ok=0` if it did not. Then
     `netsim reset`.

  The two singles hold; the combination leaves only `r1` answering in time, which is not a quorum, so
  it fails. The combined outcome is timing-dependent, so record it with `cap` and let the checks
  assert over the evidence.
folder: /home/learner/lab/chaos/combine
setup: |
  mkdir -p /home/learner/lab/chaos/combine
  : > /tmp/evidence.jsonl
  docker rm -f r1 r2 r3 coord >/dev/null 2>&1
  docker network rm qnet >/dev/null 2>&1
  netsim reset >/dev/null 2>&1 || true
  docker network create qnet >/dev/null
  for r in r1 r2 r3; do
    docker run -d --name $r --network qnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker exec -d $r sh -c "printf 'HTTP/1.0 200 OK\r\nConnection: close\r\n\r\n$r ok\n' > /tmp/resp; socat TCP-LISTEN:80,fork,reuseaddr SYSTEM:'cat /tmp/resp'"
  done
  docker run -d --name coord --network qnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  for r in r1 r2 r3; do wait-for "docker exec coord wget -q -T 2 -O- http://$r/" --timeout 30; done
hints:
  - "Define the read once: `qread() { c=0; for r in r1 r2 r3; do docker exec coord wget -q -T 1 -O /dev/null http://$r/ 2>/dev/null && c=$((c+1)); done; echo $c; }`."
  - "After each scenario, `c=$(qread); [ \"$c\" -ge 2 ] && cap <event> ok=1 q=$c || cap <event> ok=0 q=$c`, then `netsim reset` before the next."
  - "The combined scenario applies both faults in the same window: `netsim partition coord r3` AND `netsim link coord r2 --delay 400 --loss 25` before the read."
  - "`netsim reset` clears every partition and shaped link at once, which is the clean way to separate the scenarios."
checks:
  - name: "losing r3 alone still left a quorum"
    run: assert-evidence only_partition --where ok=1 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the slow-lossy link to r2 alone still left a quorum"
    run: assert-evidence only_slowloss --where ok=1 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "both faults at once broke the quorum -- the failure neither caused alone"
    run: assert-evidence combined --where ok=0 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  qread() { c=0; for r in r1 r2 r3; do docker exec coord wget -q -T 1 -O /dev/null http://$r/ 2>/dev/null && c=$((c+1)); done; echo "$c"; }
  netsim reset
  netsim partition coord r3
  c=$(qread); [ "$c" -ge 2 ] && cap only_partition ok=1 q=$c || cap only_partition ok=0 q=$c
  netsim reset
  netsim link coord r2 --delay 400 --loss 25
  c=$(qread); [ "$c" -ge 2 ] && cap only_slowloss ok=1 q=$c || cap only_slowloss ok=0 q=$c
  netsim reset
  netsim partition coord r3
  netsim link coord r2 --delay 400 --loss 25
  c=$(qread); [ "$c" -ge 2 ] && cap combined ok=1 q=$c || cap combined ok=0 q=$c
  netsim reset
```

```console runnable
$ docker rm -f r1 r2 r3 coord
r1
r2
r3
coord
$ docker network rm qnet
qnet
$ netsim reset
netsim: reset
```

The faults you test one at a time are the faults you survive; the faults that take you down are the
ones you never combined on purpose. A quorum with one node of slack survives any single failure and
fails the moment two failures land together, because the slack was one and the faults were two -- and
a slow, lossy link does not even cost a whole node by itself until some other fault has spent the
budget that was hiding it. You cannot enumerate the combinations, so you drill where the budget is
thinnest. The last lesson of the module stops asking whether the system breaks and starts measuring
how badly and for how long.

```quiz
id: cf-nonlinear
question: "A system is built to survive one replica failure. It tolerates losing r3, and separately it tolerates a slow link to r2. Why can it still fail when both happen together?"
options:
  - text: "Fault tolerance is a budget sized for exactly one failure; the partition spends that one node of slack, and the slow link then costs a second node the budget can no longer cover"
    correct: true
  - text: "Running two netsim commands at once corrupts the tc rules, which is a tooling bug not a system property"
    correct: false
  - text: "The two faults cancel out and should actually make the system more stable, so a failure means a misconfiguration"
    correct: false
  - text: "Each fault doubles the load, and two faults quadruple it past capacity"
    correct: false
explain: "A system engineered to survive N failures has slack for N and no more, so the (N+1)th fault is the one that bites however trivial it looks alone. Here the budget is one node: the quorum needs two of three and has three, so one spare. Partitioning r3 spends that spare with the lights still on -- the dangerous state that looks like health. The slow, lossy link to r2 then removes a second usable replica, leaving only r1, which is below the quorum of two. The faults did not add; they composed past a line neither reached alone."
```

```quiz
id: cf-latency-loss
question: "Why is 25 percent packet loss nearly invisible on a fast link but crippling on one with 400ms of delay each way?"
options:
  - text: "TCP recovers from loss by retransmitting, and the cost of a retransmit scales with the round-trip time, so delay and loss multiply rather than add -- the delay makes each resend expensive"
    correct: true
  - text: "Packet loss only occurs on slow links; a fast link never drops packets"
    correct: false
  - text: "The delay increases the loss percentage from 25 to a much higher number"
    correct: false
  - text: "A slow link disables TCP retransmission entirely, so lost packets are never recovered"
    correct: false
explain: "Loss is handled by resending, and a resend costs roughly a round trip. At a 1ms RTT, 25 percent loss is cheap because each recovery is near-instant; at an 800ms RTT, the same loss is ruinous because each recovery costs most of a second and the deadline runs out. This is emergent failure in miniature on a single link: one fault changes the regime the other operates in, so their effects compound. It is why you cannot reason about combined faults by adding their individual costs."
```

```quiz
id: cf-combinatorics
question: "Given how faults combine, what is the right strategy, since you cannot drill every combination?"
options:
  - text: "Reason about where the redundancy budget is thinnest -- the places with exactly one spare -- and drill the combinations that spend it, because those are the ones production will find otherwise"
    correct: true
  - text: "Drill every pair of faults exhaustively; the combinations are few enough to enumerate"
    correct: false
  - text: "Only ever drill single faults, since combinations are too rare to matter in practice"
    correct: false
  - text: "Add more redundancy everywhere until no combination can break anything"
    correct: false
explain: "With a handful of fault types and a handful of injection points the number of combinations is already far past any drill schedule, so exhaustive testing is out and single-fault testing misses the very class that causes outages. Infinite redundancy is not affordable. The tractable move is targeted: find where the system has the least slack -- one spare replica, one backup path, one connection pool with no headroom -- and deliberately drill the fault pairs that overspend it, because that thin budget is exactly where a real incident's combination will land."
```

```quiz
id: cf-single-fault-trap
question: "Both single-fault drills passed and were filed as 'handled'. Why is that a dangerous conclusion to stop on?"
options:
  - text: "A fault that passes alone can leave the system at the edge of its budget -- up, but with zero slack -- so filing it as handled hides that a second trivial fault is now enough to tip it over"
    correct: true
  - text: "Single-fault drills are never valid and should not be run"
    correct: false
  - text: "A passing drill always means the fault had no effect at all"
    correct: false
  - text: "Combinations are just single faults repeated, so passing singles proves the combinations pass"
    correct: false
explain: "A single fault passing means the system absorbed it, but absorbing a fault often means spending slack -- the partition left the quorum with no spare while every signal read green. That zero-budget state is the edge of the cliff dressed as health. The second fault, individually trivial, is the step off it. This is why postmortems say 'a combination of factors': the singles were designed for and rehearsed, so the failures that get through are the pairs nobody combined on purpose."
```
