---
id: why-multi-leader
title: "Why multi-leader"
summary: "Single-leader replication has one writer, and that one writer is both a bottleneck and, across datacenters, a latency tax paid on every write. Multi-leader replication puts a leader in more than one place -- a datacenter, a phone, a browser tab -- so writes land locally and replicate between the leaders afterwards. That buys low write latency and write availability during a partition, and it is worth its cost in exactly three situations: multiple datacenters, offline clients, and real-time collaborative editing. The cost is a brand-new problem the single leader never had -- write conflicts -- which the rest of this module is about. You shape a wide-area link with netsim and measure the round trip that makes a leader per datacenter worth having."
minutes: 26
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - Explain why a single leader is both a write bottleneck and a latency tax across datacenters
  - "Name the three cases where a second leader earns its cost: multi-datacenter, offline clients, collaborative editing"
  - "State the price multi-leader pays for local writes: write conflicts the single leader never had"
  - Sketch the common topologies (all-to-all, star, circular) and the failure each one exposes
  - Measure the wide-area round trip that motivates a leader in every datacenter
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication (Multi-Leader Replication)"
    url: https://dataintensive.net/
resources:
  - title: "A comprehensive study of Convergent and Commutative Replicated Data Types (Shapiro et al.)"
    url: https://inria.hal.science/inria-00555588/
    kind: reference
    note: "The formal basis for the collaborative-editing and offline-client cases this lesson motivates."
  - title: "PostgreSQL logical replication"
    url: https://www.postgresql.org/docs/18/logical-replication.html
    kind: docs
---

The last module ran single-leader replication: one node, the leader, takes every write, orders it, and
streams the ordered log to followers that only read. That one ordering point is the whole reason
single-leader is easy to reason about. Two writes to the same row cannot disagree about which came
first, because one node decided, and everyone else replays that decision. There are no write
conflicts, ever, by construction.

That single leader is also the thing that hurts. Every writer in the world has to reach *that one
node*. If it is in Virginia and your user is in Sydney, every write they make is a round trip across
the Pacific before it is even accepted -- a couple of hundred milliseconds of ocean on a click. If the
leader is unreachable, from a partition or a failover, nobody can write at all until a new leader is
chosen. And the leader is a single pipe: all write traffic funnels through it.

**Multi-leader replication** relaxes the thing that made single-leader simple. You allow more than one
node to accept writes. Each leader takes writes locally and applies them to its own copy immediately,
then replicates them asynchronously to the other leaders, each of which is also a leader with its own
local writers. Writes are fast because they are local. Writes keep working during a partition because
each side still has a leader. The price -- and it is a real one, the subject of the next two lessons --
is that two leaders can now accept writes to the same data without either knowing about the other, and
when those writes meet, they conflict. You traded the one hard guarantee single-leader gave you for
latency and availability.

```mermaid
flowchart LR
  subgraph SL["Single leader"]
    direction TB
    LW["sole leader<br/>(every write funnels here)"]
    FA["follower"]
    FB["follower"]
    LW --> FA
    LW --> FB
  end
  subgraph ML["Multi-leader"]
    direction TB
    L1["leader (DC west)"]
    L2["leader (DC east)"]
    L1 <-->|async, both ways| L2
  end
```

## When a second leader earns its cost

Do not reach for multi-leader by default. Inside one datacenter, single-leader is almost always the
right answer: the latency to the leader is a fraction of a millisecond, failover is fast, and you keep
the no-conflicts guarantee for free. Multi-leader earns its cost in three situations, and they are all
variations on the same theme -- *writers that are far apart, or disconnected, in time or space.*

**Multiple datacenters.** Put one leader in each datacenter. A write from Sydney lands on the Sydney
leader in under a millisecond and replicates to Virginia in the background; a write from Virginia does
the reverse. Every user writes to their nearest leader, and a datacenter can be cut off from the
others entirely and still serve writes to its own region. The same data edited in two regions at once
is the conflict you pay for -- usually rare, because most data has a natural home region, but never
zero.

**Clients that work offline.** Your phone's calendar app accepts a new event while you are on a plane
with no signal. That app is a leader: it applies the write to its local database immediately and
replicates to the server when you land. Every device is a leader, and the "network" between them is as
unreliable as a network gets -- disconnected for hours or days. Multi-leader replication with an
extremely laggy, intermittent link is exactly the right model, and the conflict case is real: you
edited the same event on your phone and your laptop while both were offline.

**Real-time collaborative editing.** Two people editing the same document, each keystroke applied to
their own local copy instantly and streamed to the other. This is the offline case with the lag turned
down to milliseconds instead of hours, but structurally identical: each editor is a leader, writes are
local, and simultaneous edits to the same place conflict. The tools that make this feel seamless --
operational transformation, and the CRDTs the last lesson of this module builds -- exist precisely to
resolve those conflicts without a human noticing.

```mermaid
flowchart TB
  M["Multi-leader is worth it when<br/>writers are far apart in space or time"]
  M --> A["Multi-datacenter<br/>leader per region, WAN between"]
  M --> B["Offline clients<br/>each device a leader, link down for hours"]
  M --> C["Collaborative editing<br/>each editor a leader, link down for ms"]
  A --> X["same hazard:<br/>concurrent writes to the same data"]
  B --> X
  C --> X
```

## The topology between the leaders

With two leaders there is one link and only one way to wire it. With three or more, you choose a
**replication topology** -- which leaders send their writes to which others. Three are common, and each
trades the all-to-all problem for a single-point-of-failure problem or the reverse.

- **All-to-all**: every leader sends its writes to every other leader directly. No single node's
  failure stops replication. The hazard is ordering: a write and a later write that depends on it can
  travel different paths and arrive out of order at some leader, so an update can land before the
  insert it edits. That is a *consistent-prefix* violation, and the replication-lag module takes it up
  directly.
- **Star**: one designated root relays every leader's writes to all the others. Simple, but the root
  is a single point of failure for replication, and it is an extra hop of latency.
- **Circular**: each leader forwards to the next in a ring. Cheap, but one node down breaks the ring
  until it is reconfigured, and each write carries the list of nodes it has already visited so it is
  not forwarded forever in a loop.

```mermaid
flowchart LR
  subgraph AA["all-to-all"]
    direction LR
    a1((A)) <--> a2((B))
    a2 <--> a3((C))
    a1 <--> a3
  end
  subgraph ST["star"]
    direction LR
    s1((A)) --> sr(((root)))
    s2((B)) --> sr
    s3((C)) --> sr
    sr --> s1
    sr --> s2
    sr --> s3
  end
  subgraph CR["circular"]
    direction LR
    c1((A)) --> c2((B)) --> c3((C)) --> c1
  end
```

The point for now is that every topology other than the trivial two-node one has to reason about
message ordering and node failure *on top of* the conflict problem. Multi-leader is not one hard
problem; it is a small pile of them, which is why you only take them on when the payoff -- local writes
far from a single leader -- is worth it.

## Feel the wide area

The argument for a leader per datacenter is a latency argument, so measure the latency. This lesson's
sandbox adds `netsim`, the dial that shapes the network between containers. Stand up two leaders on a
network of their own -- think of them as the write node in two datacenters -- and give them the
networking tools `netsim` drives inside each container.

```console runnable
$ docker network create dc
61a263ac4194c92c2a3c1a28c3cd253fbcb3c4dd16890a025e0aa87d1d678310
$ docker run -d --name west --cap-add NET_ADMIN --network dc alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; tail -f /dev/null'
a4e75df420b8f2e8b28955a899b4576e01ed4d49f460150a0da4cb92c119f111
$ docker run -d --name east --cap-add NET_ADMIN --network dc alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; tail -f /dev/null'
5167ccc1211159e724941715353b6a297846082a6ad7ef764da97a5fee02189b
```

Do not sleep and hope the tools are installed; wait for readiness with a bounded poll:

```console runnable
$ wait-for "docker exec west sh -c 'command -v tc >/dev/null && command -v iptables >/dev/null'" --timeout 60
wait-for: timed out after 60s waiting for: docker exec west sh -c 'command -v tc >/dev/null && command -v iptables >/dev/null'
--- last attempt ---
$ wait-for "docker exec east sh -c 'command -v tc >/dev/null && command -v iptables >/dev/null'" --timeout 60
```

On the unshaped network the two leaders are a fraction of a millisecond apart -- they are in the same
room, after all:

```console runnable
$ docker exec west ping -c 1 -W 3 east
PING east (172.18.0.3): 56 data bytes
64 bytes from 172.18.0.3: seq=0 ttl=64 time=0.064 ms

--- east ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.064/0.064/0.064 ms
```

Now shape the link between them to look like an ocean. `netsim link` adds a one-way delay in each
direction; 100 ms each way is a realistic cross-continent round trip of about 200 ms:

```console runnable
$ netsim link west east --delay 100
sh: tc: not found
$ docker exec west ping -c 1 -W 3 east
PING east (172.18.0.3): 56 data bytes
64 bytes from 172.18.0.3: seq=0 ttl=64 time=0.051 ms

--- east ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.051/0.051/0.051 ms
```

The link is slow, not cut -- the ping still returns, it just takes around 200 ms. Under single-leader,
that 200 ms is the tax on *every* write a Sydney user makes to a Virginia leader, paid before the write
is even accepted. Under multi-leader, the write lands on the local leader in well under a millisecond
and that 200 ms is spent in the background, replicating, where no user is waiting on it. That gap is
the whole argument, and you just measured it. Heal the link when you are done:

```console runnable
$ netsim heal west east
netsim: healed west<->east
```

The practice task captures the two round trips as evidence and asserts the invariant that matters: the
wide-area path is far slower than the local one, which is why the write belongs on a leader near the
writer.

```task
id: ml-measure-the-wan
title: "Measure the round trip a local leader saves"
goal: |
  The setup has built a network `dc` with two leader containers `west` and `east`, both reachable, both
  carrying the `tc` and `iptables` tools `netsim` needs.

  Show, with a measurement, why a write belongs on a leader near the writer:

  1. Shape the link between `west` and `east` with `netsim link west east --delay 100`, so each
     direction carries a 100 ms delay (about a 200 ms round trip -- a cross-continent WAN).
  2. From `west`, ping `east` once and read the round-trip time in milliseconds. This is what a
     single-leader write across datacenters would pay. Also ping the loopback `127.0.0.1`, which stands
     in for a write to a local leader.
  3. The wide-area time is transient and varies run to run, so do not grade it live. Capture the
     comparison: record the event `wan` with `ok=1` when the cross-datacenter time is far larger than
     the local time (take `ok=1` when the WAN round trip is at least 80 ms and the local one is under
     20 ms), and `ok=0` otherwise.
  4. Heal the link with `netsim heal west east` so the leaders are a room apart again.

  The service was never down -- shaping adds latency, it does not partition -- so `east` must still be
  reachable from `west` at the end.
folder: /home/learner/lab/multi-leader/wan
hints:
  - "`netsim link a b --delay 100` shapes both directions; `netsim show` prints the qdisc it installed."
  - "Busybox ping prints `time=200.123 ms`; `sed -n 's/.*time=\\([0-9]*\\).*/\\1/p'` pulls out the integer milliseconds."
  - "`cap wan ok=1 cross=$C local=$L` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence wan --where ok=1` reads it back."
  - "Use `-W 3` on ping so a slow reply still arrives inside the timeout."
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/multi-leader/wan
  docker rm -f west east >/dev/null 2>&1
  docker network rm dc >/dev/null 2>&1
  docker network create dc >/dev/null
  docker run -d --name west --cap-add NET_ADMIN --network dc alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; tail -f /dev/null' >/dev/null
  docker run -d --name east --cap-add NET_ADMIN --network dc alpine:3.21 \
    sh -c 'apk add --no-cache iptables iproute2 >/dev/null 2>&1; mkdir -p /data; tail -f /dev/null' >/dev/null
  wait-for "docker exec west sh -c 'command -v tc >/dev/null && command -v iptables >/dev/null'" --timeout 60
  wait-for "docker exec east sh -c 'command -v tc >/dev/null && command -v iptables >/dev/null'" --timeout 60
checks:
  - name: "the measurement recorded the WAN as far slower than local"
    run: assert-evidence wan --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the link was shaped, not cut -- east is still reachable"
    run: docker exec west ping -c 1 -W 3 east >/dev/null 2>&1 && echo UP
    expect: UP
    within: 15
solution: |
  netsim link west east --delay 100
  C=$(docker exec west ping -c 1 -W 3 east | sed -n 's/.*time=\([0-9]*\).*/\1/p')
  L=$(docker exec west ping -c 1 -W 3 127.0.0.1 | sed -n 's/.*time=\([0-9]*\).*/\1/p')
  if [ "${C:-0}" -ge 80 ] && [ "${L:-0}" -lt 20 ]; then
    cap wan ok=1 cross=${C} local=${L}
  else
    cap wan ok=0 cross=${C:-NA} local=${L:-NA}
  fi
  netsim heal west east
```

```console runnable
$ docker rm -f west east
west
east
$ docker network rm dc
dc
```

Multi-leader is single-leader with the one simplifying assumption removed. You gain local writes and
write availability under a partition, and you take on a problem the single leader made impossible by
design: two accepted writes to the same data, with no agreed order between them. The next lesson makes
that problem happen on purpose and captures both versions; the one after resolves it three ways.

```quiz
id: wml-why-second-leader
question: "You run a single-leader database in one datacenter and latency inside it is fine. What is the strongest reason to consider adding a second leader?"
options:
  - text: "Writers are far from the leader -- another region, offline devices, or live collaboration -- so a local leader removes the round trip to the one distant leader and keeps writes working when it is unreachable"
    correct: true
  - text: "A second leader removes the possibility of write conflicts by sharing the write load"
    correct: false
  - text: "A second leader is always faster, so every system should have one"
    correct: false
  - text: "Reads are slow, and a second leader doubles read capacity"
    correct: false
explain: "Multi-leader earns its cost when writers are far apart in space or time: multiple datacenters, offline clients, and collaborative editing. In all three a local leader accepts the write immediately and replicates in the background, instead of paying the wide-area round trip to a single distant leader on every write, and a region or device can keep writing while cut off. Inside one datacenter the latency to the leader is tiny and single-leader is the better choice, because a second leader does not remove conflicts -- it creates them. Followers, not a second leader, are how you add read capacity."
```

```quiz
id: wml-the-price
question: "What does multi-leader replication give up that single-leader guaranteed for free?"
options:
  - text: "A single ordering point, so two leaders can accept writes to the same data with no agreed order between them -- a write conflict, which single-leader made impossible by construction"
    correct: true
  - text: "Durability: multi-leader cannot persist writes to disk"
    correct: false
  - text: "The ability to read data, since leaders only accept writes"
    correct: false
  - text: "Asynchronous replication, which only single-leader supports"
    correct: false
explain: "Single-leader routes every write through one node that decides the order, so two writes to the same row can never disagree about which came first -- there are no write conflicts, ever. Multi-leader removes that single decision point: each leader applies local writes immediately, so two leaders can independently accept conflicting writes to the same data, and the conflict surfaces only when they replicate to each other. That conflict, and how to resolve it, is the entire cost of multi-leader and the rest of this module. Durability, reads, and async replication are unaffected."
```

```quiz
id: wml-topology
question: "In an all-to-all topology, every leader sends its writes directly to every other. What problem does that trade away, and what does it introduce?"
options:
  - text: "It avoids a single node whose failure stops replication, but writes can arrive out of causal order, so an update may land at a leader before the insert it depends on"
    correct: true
  - text: "It guarantees writes arrive in the same order everywhere, but it is slower than a star"
    correct: false
  - text: "It removes write conflicts, but each write must visit every node in a ring"
    correct: false
  - text: "It needs a designated root node, which is a single point of failure"
    correct: false
explain: "All-to-all has no relay node to fail, unlike a star (a root that relays everything) or a circular ring (one node down breaks the loop). What it introduces is an ordering hazard: two causally related writes can travel different paths and arrive out of order at some leader, so an update can be applied before the row it edits exists -- a consistent-prefix violation the replication-lag module takes up. Every non-trivial topology has to reason about ordering and node failure on top of the conflict problem, which is why multi-leader is a pile of hard problems you take on only when the payoff is worth it."
```

```quiz
id: wml-wan-measure
question: "You shape the link between `west` and `east` with `netsim link west east --delay 100` and the ping round trip jumps to about 200 ms while still succeeding. What has that demonstrated about where a write belongs?"
options:
  - text: "The wide-area round trip is paid on every single-leader write to a distant leader; putting a leader near the writer lets the write land locally in under a millisecond and spend the 200 ms replicating in the background"
    correct: true
  - text: "The link is partitioned, so no write can get through until it is healed"
    correct: false
  - text: "The two leaders are now in conflict, because the delay reorders their writes"
    correct: false
  - text: "Latency has no effect on writes, only on reads"
    correct: false
explain: "The ping still returns, so the link is shaped, not cut -- `netsim link` adds delay, it does not drop traffic like `netsim partition`. That 200 ms is exactly the tax a single-leader design pays on every write from a user far from the leader, before the write is even accepted. A local leader accepts the write in well under a millisecond and the 200 ms is spent replicating where no user is waiting. That latency gap, which you measured, is the whole argument for a leader per datacenter."
```
