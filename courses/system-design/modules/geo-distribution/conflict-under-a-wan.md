---
id: conflict-under-a-wan
title: "Conflict under a WAN"
summary: "Across regions the link is not a reliable detail -- a cross-region partition is a routine operating condition, and when one happens a geo system that wants to stay available must let both sides keep writing, which guarantees a conflict on any key written on both. This lesson cuts the link between two regions with netsim, takes a write on each side, heals, and resolves the result. It leans on a geo-specific resolution the earlier conflict lesson did not: because clocks disagree more across a WAN than inside a datacenter, last-write-wins by timestamp can keep the wrong write, so you resolve by home region instead -- a deterministic rule that needs no trustworthy clock. You capture both versions and the resolved value and assert the invariant that both regions converge on it."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - Explain why a cross-region partition is a routine operating condition rather than a rare fault
  - "State the choice a partitioned region faces: stay available and take conflicting writes, or stay consistent and refuse them"
  - Induce a conflict by partitioning two regions, writing a different value on each, and healing
  - Show why last-write-wins by timestamp is dangerous across a WAN, where clocks disagree more than inside a datacenter
  - Resolve the conflict deterministically by home region and assert both regions converge on the same value
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication (Handling Write Conflicts)"
    url: https://dataintensive.net/
  - title: "Jepsen -- analyses of distributed systems under partition"
    url: https://jepsen.io/analyses
resources:
  - title: "Perspectives on the CAP Theorem (Gilbert and Lynch)"
    url: https://groups.csail.mit.edu/tds/papers/Gilbert/Brewer2.pdf
    kind: reference
  - title: "There is No Now (Justin Sheehy, ACM Queue)"
    url: https://queue.acm.org/detail.cfm?id=2745385
    kind: article
---

Inside one datacenter a network partition is a rare and alarming event. Across regions it is Tuesday. A
cross-region link runs over submarine cables, exchange points and a dozen providers' routers, any of
which can drop, congest or reroute; the link between two datacenters on different continents fails far
more often and for far longer than the link between two racks in one. A geo-distributed system that
treats a WAN partition as an exceptional case has mis-modelled its own environment. The partition is
part of normal operation, and the design question is not *whether* it happens but *what each region does
while it is happening.*

When the link between two regions is down, each region faces a forced choice on any data the other
region might also be writing. It can **stay available** -- keep accepting writes locally and sort out
any disagreement later -- or it can **stay consistent** -- refuse writes it cannot coordinate, so no
disagreement is possible, at the cost of being unavailable to its own users until the link returns.
This is the CAP trade in its concrete form: under a partition you get availability or consistency, not
both, and most geo systems that front real users choose availability, because telling a whole region
"you cannot write" for the hours a cable is cut is usually worse than reconciling a few conflicts
afterward. Choosing availability is choosing to have conflicts. This lesson is about producing one on
purpose and resolving it well.

```mermaid
flowchart TB
  P["WAN partition<br/>(routine across regions)"]
  P --> A["stay available:<br/>both regions keep writing"]
  P --> C["stay consistent:<br/>refuse uncoordinated writes"]
  A --> AC["conflict on any key<br/>written on both sides"]
  A --> AU["users keep working<br/>through the partition"]
  C --> CU["one region cannot write<br/>until the link heals"]
  C --> CC["no conflict, ever"]
```

## Most keys never conflict -- the ones that do are the job

Before producing a conflict, notice why they are rare even when you have chosen availability. Most data
has a natural home region -- a user's profile is almost always edited from where that user lives -- so
the key is written in only one region and the other region never touches it. A partition over such a
key produces no conflict, because only one side wrote. Conflicts happen on the exceptions: a user who
travels and edits from another region, a key with no clean home (a shared team setting), a piece of data
two regions genuinely co-own. Those exceptions are exactly the cases worth engineering for, and the home
region that made them rare is also, as you will see, the thing that resolves them cleanly.

## Cut the link and write on both sides

This lesson's sandbox adds `netsim`. Stand up two regions, `west` and `east`, each a leader with an
append-only log at `/data/log` whose lines are `ts|origin|key|value`. The `ts` is each region's own
wall-clock stamp for the write -- and the point of the lesson is that those clocks do not agree. Give
the containers `--cap-add NET_ADMIN` and the `tc`/`iptables` tools `netsim` drives.

```console runnable
$ docker network create wan
f43af99fc3598810bf4e1b3ca459e0e67970806c2002e64759b782892f34d9b0
$ docker run -d --name west --cap-add NET_ADMIN --network wan alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; : > /data/log; tail -f /dev/null'
7b4bfacc108aa623001cd85df892abb6366a16bc5a7e82a60d9d00b2662e36df
$ docker run -d --name east --cap-add NET_ADMIN --network wan alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; : > /data/log; tail -f /dev/null'
7a8c4cf392f7477cd1b9374ee12608e506486b9b5f2b45a2142bab18d8996cfb
$ wait-for "docker exec west sh -c 'command -v iptables >/dev/null && test -f /data/log'" --timeout 60
$ wait-for "docker exec east sh -c 'command -v iptables >/dev/null && test -f /data/log'" --timeout 60
```

The key is `display_name` for a user whose **home region is `west`** -- remember that, it is what
resolves the conflict later. Now cut the link. `netsim partition` drops traffic both ways, so neither
region can see the other:

```console runnable
$ netsim partition west east
netsim: partitioned west<->east
```

The user is normally in `west`, but today they are travelling and editing from `east`. Both regions
take a write to `display_name`, each unaware of the other because the partition guarantees it. Crucially,
`east`'s clock is running ahead of `west`'s, so `east`'s write carries the *larger* timestamp even
though, by the clock that matters, it did not happen meaningfully later:

```console runnable
$ docker exec west sh -c 'echo "100|west|display_name|Alexandra" >> /data/log'
$ docker exec east sh -c 'echo "200|east|display_name|Alex on the road" >> /data/log'
```

Each region applied its own write locally and immediately -- that is the availability you chose. The two
writes are concurrent by construction: neither writer could possibly have seen the other.

## Heal, and converge on the conflict

Heal the link and replicate both ways by unioning the logs, so each region holds every write:

```console runnable
$ netsim heal west east
netsim: healed west<->east
$ docker exec west cat /data/log > /tmp/w.log
$ docker exec east cat /data/log > /tmp/e.log
$ cat /tmp/w.log /tmp/e.log | sort -u | docker exec -i west sh -c 'cat > /data/log'
$ cat /tmp/w.log /tmp/e.log | sort -u | docker exec -i east sh -c 'cat > /data/log'
$ docker exec west sh -c "grep '|display_name|' /data/log | cut -d'|' -f4 | sort -u"
Alex on the road
Alexandra
```

Both values for `display_name` are present on both regions. Replication has done its whole job: the
regions agree completely, and what they agree on is that there are two concurrent writes to this key.
Choosing one is a separate step, and the WAN makes the obvious choice a trap.

## Why last-write-wins is a trap across a WAN

The simplest resolution is last-write-wins: keep the write with the largest timestamp, drop the rest.
Apply it:

```console runnable
$ cat /tmp/w.log /tmp/e.log | sort -u | grep '|display_name|' | sort -t'|' -k1,1n | tail -1
200|east|display_name|Alex on the road
```

It prints the `east` write, `Alex on the road`, because `200 > 100`. But that ordering is a lie told by
a clock. `east`'s clock was simply running ahead; nothing about the user's intent made the `east` edit
the later or more authoritative one. Inside a single datacenter, clocks are disciplined by the same NTP
servers to within a millisecond or two and last-write-wins is merely risky. Across regions the skew is
larger and the correction is slower, so "largest timestamp" can confidently pick the write that a
truthful clock would have ordered *first*. Last-write-wins across a WAN converges -- every region picks
the same maximum -- but it converges on a value chosen by whichever region's clock happened to be
fastest, which is no basis for a decision about a user's data. (The clocks module shows just how far a
timestamp can be from the truth.)

## Resolve by home region instead

You already have a better tiebreaker, and it needs no clock at all: the key's **home region**. This
user's `display_name` is homed in `west`, so the rule is *the home region's write wins*. It is
deterministic -- every region computes the same answer from the data alone -- and it is defensible,
because the home region is where this user's data lives and is maintained, the same placement residency
and read-local already gave you. Apply it by selecting the write whose origin is the home region, with no
reference to the timestamp:

```console runnable
$ cat /tmp/w.log /tmp/e.log | sort -u | grep '|display_name|' | awk -F'|' '$2=="west"'
100|west|display_name|Alexandra
```

It prints the `west` write, `Alexandra`, regardless of the fact that `east`'s timestamp was larger.
Write that resolved value back to both regions so they converge on one value again:

```console runnable
$ WIN=$(cat /tmp/w.log /tmp/e.log | sort -u | grep '|display_name|' | awk -F'|' '$2=="west"' | cut -d'|' -f4)
$ docker exec west sh -c "echo \"resolved|display_name|$WIN\" >> /data/log"
$ docker exec east sh -c "echo \"resolved|display_name|$WIN\" >> /data/log"
$ docker exec east sh -c "grep '^resolved|display_name|' /data/log | cut -d'|' -f3"
Alexandra
```

Both regions now resolve `display_name` to `Alexandra`, deterministically, without trusting a single
timestamp. Home-region-wins is not free -- it still drops the `east` write, so the travelling user's edit
is lost unless you also surface it to them -- but it loses the write *by a rule you chose and can
explain*, not by an accident of clock skew. For data that genuinely co-exists you would reach instead
for the application merge or the CRDT the multi-leader module built; home-region-wins is the right tool
when one region is legitimately the authority for the key, which in a geo system homed by residency and
locality is most keys most of the time.

```mermaid
sequenceDiagram
    participant W as west (home)
    participant E as east (travelling user)
    Note over W,E: WAN partition -- link cut
    W->>W: ts=100 display_name=Alexandra
    E->>E: ts=200 display_name="Alex on the road"
    Note over W,E: heal + replicate -> both hold both writes
    Note over W,E: LWW picks ts=200 (east) -- a fast clock, not intent
    Note over W,E: home-region rule picks west -- deterministic, clock-free
    W->>W: resolved = Alexandra
    E->>E: resolved = Alexandra
```

Heal (already done) and tidy up:

```console runnable
$ docker rm -f west east
west
east
$ docker network rm wan
wan
```

## Capture both versions and the resolution

The partition and the moment of conflict are transient; the merged log and the resolved value are
stable once the regions replicate. So capture both concurrent versions as evidence, capture which value
the home-region rule chose, and assert the invariant that defines a well-resolved geo conflict: both
versions survived the partition, and both regions converge on the home region's value. The task does
exactly that, and it is how you would test a real multi-region store -- partition, write on each side,
heal, and check that resolution is deterministic rather than clock-dependent.

```task
id: cuw-resolve-by-home
title: "Resolve a cross-region conflict by home region"
goal: |
  The setup has built a network `wan` with two regions `west` and `east`, each an append-only log at
  `/data/log` with lines `ts|origin|key|value`, both reachable, both carrying the tools `netsim` needs.
  The key `display_name` is homed in `west`. `east`'s clock runs ahead of `west`'s.

  Produce a cross-region conflict and resolve it deterministically:

  1. Partition the regions with `netsim partition west east`.
  2. On `west` append `100|west|display_name|Alexandra`. On `east` append
     `200|east|display_name|Alex on the road`. (Note `east`'s larger timestamp.)
  3. Heal with `netsim heal west east` and replicate both ways by making each log the sorted union of
     both, so each region holds both writes.
  4. Capture that both versions survived: record `version origin=west` and `version origin=east`.
  5. Resolve by **home region**, not by timestamp: select the write whose origin is `west` and append
     `resolved|display_name|<that value>` to both regions. Capture `resolved winner=west`.

  At the end both regions must resolve `display_name` to `Alexandra` -- the home region's value, not the
  one with the larger timestamp.
folder: /home/learner/lab/geo/wan-conflict
hints:
  - "`netsim partition west east` cuts both directions; each region then writes locally with no round trip."
  - "Union the logs: `cat w.log e.log | sort -u` written back into each region's /data/log."
  - "Pick the home write with awk on the origin field, ignoring the timestamp: `awk -F'|' '$2==\"west\"'`."
  - "`cap version origin=west` and `cap resolved winner=west` append JSON lines to /tmp/evidence.jsonl; `assert-evidence resolved --where winner=west` reads them back."
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/geo/wan-conflict
  docker rm -f west east >/dev/null 2>&1
  docker network rm wan >/dev/null 2>&1
  docker network create wan >/dev/null
  docker run -d --name west --cap-add NET_ADMIN --network wan alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; : > /data/log; tail -f /dev/null' >/dev/null
  docker run -d --name east --cap-add NET_ADMIN --network wan alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; : > /data/log; tail -f /dev/null' >/dev/null
  wait-for "docker exec west sh -c 'command -v iptables >/dev/null && test -f /data/log'" --timeout 60
  wait-for "docker exec east sh -c 'command -v iptables >/dev/null && test -f /data/log'" --timeout 60
checks:
  - name: "the west version survived the merge"
    run: assert-evidence version --where origin=west >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the east version survived the merge"
    run: assert-evidence version --where origin=east >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "resolution chose the home region, not the larger timestamp"
    run: assert-evidence resolved --where winner=west >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "both regions converge on the home region's value"
    run: W=$(docker exec west sh -c "grep '^resolved|display_name|' /data/log | cut -d'|' -f3"); E=$(docker exec east sh -c "grep '^resolved|display_name|' /data/log | cut -d'|' -f3"); test "$W" = "Alexandra" && test "$E" = "Alexandra" && echo CONVERGED
    expect: CONVERGED
    within: 20
solution: |
  netsim partition west east
  docker exec west sh -c 'echo "100|west|display_name|Alexandra" >> /data/log'
  docker exec east sh -c 'echo "200|east|display_name|Alex on the road" >> /data/log'
  netsim heal west east
  docker exec west cat /data/log > /tmp/w.log
  docker exec east cat /data/log > /tmp/e.log
  cat /tmp/w.log /tmp/e.log | sort -u | docker exec -i west sh -c 'cat > /data/log'
  cat /tmp/w.log /tmp/e.log | sort -u | docker exec -i east sh -c 'cat > /data/log'
  cap version origin=west
  cap version origin=east
  WIN=$(cat /tmp/w.log /tmp/e.log | sort -u | grep '|display_name|' | awk -F'|' '$2=="west"' | cut -d'|' -f4)
  docker exec west sh -c "echo \"resolved|display_name|$WIN\" >> /data/log"
  docker exec east sh -c "echo \"resolved|display_name|$WIN\" >> /data/log"
  cap resolved winner=west
```

A cross-region partition is not a fault to be surprised by; it is the weather a geo system lives in. If
you want your regions available through it -- and for real users you usually do -- you are choosing to
accept conflicts on co-written keys, and the only question left is how you resolve them. Last-write-wins
is the obvious answer and the wrong one across a WAN, because it hands the decision to whichever clock ran
fastest. Resolving by home region hands it instead to a rule you chose, that needs no clock, and that
agrees with the placement residency and locality already gave your data. That closes the geo-distribution
module: you can now reason about where data lives, what reads and writes each placement costs, what the
law forbids, and how to put two regions back together after the link between them fails.

```quiz
id: cuw-partition-routine
question: "How should a geo-distributed system treat a partition of the link between two regions?"
options:
  - text: "As a routine operating condition, because cross-region links fail far more often and for longer than links inside a datacenter, so the design must define what each region does during one"
    correct: true
  - text: "As a rare fault that can be ignored, since modern networks almost never partition"
    correct: false
  - text: "As a signal to shut both regions down until the link is restored"
    correct: false
  - text: "As identical to a single-datacenter partition, with the same likelihood and handling"
    correct: false
explain: "A cross-region link runs over submarine cables, exchange points and many providers' routers, and it fails far more frequently and for longer than a link between two racks. A geo system that models a WAN partition as exceptional has mis-modelled its environment: the partition is part of normal operation. The real design decision is what each region does while partitioned -- stay available and reconcile later, or stay consistent and refuse uncoordinated writes -- not whether the partition will ever occur."
```

```quiz
id: cuw-cap-choice
question: "During a WAN partition, a region must choose between staying available and staying consistent for data the other region might also write. What does choosing availability commit you to?"
options:
  - text: "Both regions keep accepting writes, so any key written on both sides will conflict and must be reconciled after the link heals"
    correct: true
  - text: "Both regions keep accepting writes with no possibility of conflict, because the link will heal"
    correct: false
  - text: "Neither region accepts writes until a quorum is restored, avoiding all conflicts"
    correct: false
  - text: "Reads are refused but writes are allowed, which prevents conflicts"
    correct: false
explain: "Under a partition you cannot have both availability and consistency. Choosing availability means each region keeps accepting local writes while cut off from the other, which is exactly the condition for concurrent writes: if a key is written on both sides, neither writer saw the other, and the two writes conflict. That is the price of keeping users working through the partition, and it is usually worth paying for user-facing data, where refusing a whole region's writes for hours is worse than reconciling a few conflicts. Choosing availability is choosing to have conflicts."
```

```quiz
id: cuw-lww-trap
question: "After a WAN conflict you resolve with last-write-wins and it keeps the east write because its timestamp was 200 against west's 100. Why is that dangerous?"
options:
  - text: "The timestamps come from each region's own clock, and clocks disagree more across a WAN, so the larger timestamp can belong to the write a truthful clock would have ordered first"
    correct: true
  - text: "Last-write-wins does not converge, so the regions will never agree on a value"
    correct: false
  - text: "The east write is always correct because 200 is larger, so there is no danger"
    correct: false
  - text: "Last-write-wins keeps both writes, which wastes storage"
    correct: false
explain: "Last-write-wins does converge -- every region picks the same maximum -- but 'largest timestamp' is only as trustworthy as the clocks that produced it. Across regions, clock skew is larger and NTP correction slower than inside one datacenter, so the write with the bigger timestamp may simply have come from a region whose clock was running fast, not from the edit that genuinely happened later. You converge on a value chosen by the fastest clock, which is no basis for a decision about a user's data. That is why a geo conflict wants a resolution rule that does not depend on a timestamp."
```

```quiz
id: cuw-home-region
question: "You resolve the display_name conflict by home region -- west wins because the key is homed there -- ignoring that east had the larger timestamp. What are the properties of this rule?"
options:
  - text: "It is deterministic and needs no clock: every region computes the same winner from the data alone, and it drops the non-home write by a policy you can explain rather than by clock skew"
    correct: true
  - text: "It keeps both writes, so nothing is lost and no explanation is needed"
    correct: false
  - text: "It is non-deterministic, because different regions may disagree on which is home"
    correct: false
  - text: "It requires synchronized clocks across regions to decide the home region"
    correct: false
explain: "Home-region-wins selects the write whose origin is the key's home region, with no reference to any timestamp, so every region computes the same answer from the merged data alone -- it is deterministic and clock-free. It is not lossless: the travelling user's east edit is still dropped unless you surface it to them. But it drops that write by a rule you chose and can defend -- the home region is where the data lives and is maintained, the same placement residency and locality already gave you -- rather than by whichever clock ran fastest. For genuinely co-owned data you would use an application merge or a CRDT instead; home-region-wins fits the common case where one region is legitimately the authority."
```
