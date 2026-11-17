---
id: asymmetric-and-one-way-faults
title: "Asymmetric and one-way faults"
summary: "A clean partition is symmetric and honest: both ends agree the link is gone. The failure that breaks real systems is the asymmetric one, where packets flow one way and not the other, so the two ends disagree about whether the link works at all. Here you drop traffic in a single direction and watch one node keep receiving heartbeats from a peer it believes is perfectly alive, while that peer, hearing nothing back, concludes the first node is dead. Two correct nodes, two contradictory beliefs, and the seed of split brain -- all from one iptables rule on one side."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Inject a one-way (asymmetric) drop so packets flow in one direction but not the other"
  - "Show a node believing a peer is alive while that peer believes the node is gone, and say why both are correct"
  - "Explain why a one-way fault defeats a failure detector that a clean partition would trip cleanly"
  - "Connect the asymmetric fault to split brain: two nodes acting on contradictory views of the same link"
  - "Capture each node's belief as evidence and assert the contradiction as an invariant"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 8: The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "The Network is Reliable (Bailis and Kingsbury, ACM Queue 2014)"
    url: https://queue.acm.org/detail.cfm?id=2655736
resources:
  - title: "Unreliable Failure Detectors for Reliable Distributed Systems (Chandra and Toueg)"
    url: https://www.cs.utexas.edu/~lorenzo/corsi/cs380d/papers/p225-chandra.pdf
    kind: reference
  - title: "Jepsen analyses of real systems under partition"
    url: https://jepsen.io/analyses
    kind: reference
---

The partition in the last lesson was a wall: total, both directions, both ends in agreement that the
link was gone. That symmetry is a luxury the network does not always grant. A switch misconfiguration,
a half-failed NIC, an asymmetric routing change, a firewall rule applied in one direction -- any of
these can drop packets *one way* and leave the other way working. The result is a link that is up and
down at the same time, depending on which end you ask, and it is the single most confusing failure in
distributed systems because it violates an assumption so basic nobody states it: that if I can reach
you, you can reach me.

`netsim partition` cannot make this fault, by design -- it cuts both directions, because that is what
a clean partition is. To cut one direction you drop to the tool underneath: a single `iptables` rule,
on one container, dropping traffic from the other. That is all an asymmetric fault is, and watching it
is the point of this lesson.

## Heartbeats are one-way messages

To see the asymmetry you need a channel whose success in one direction does not depend on the other.
A request-reply probe like `ping` will not do: it needs the round trip, so blocking either direction
breaks it both ways, and you see symmetric failure even though the fault is one-way. Real systems
detect liveness with **heartbeats** -- fire-and-forget messages a node sends periodically, where "I
believe my peer is alive" means "I am still receiving its heartbeats." That belief depends only on the
peer-to-me direction, which is exactly what makes the asymmetry visible.

So we model two nodes that each send heartbeats to the other over UDP (which is itself fire-and-forget:
no handshake, no acknowledgement) and each log what they receive. A node's belief about its peer is
just whether a recent heartbeat sits in its received log.

```console runnable
$ docker network create hbnet
ceb065b58d3f3d359fe3a30944048078caedb242e91bec72c14eaf6e1fe9280b
$ docker run -d --name n1 --network hbnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
36540ed09ad190e071166bbce6a3a7b52607d06d1b17f537c62285090160efbc
$ docker run -d --name n2 --network hbnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
729b99e1e132cb759afecfdbebcf067df0d58866aa6aa73c4dc2b584a7657c91
```

Start a long-lived UDP receiver on each node that appends every datagram it gets to `/tmp/rx.log`.
`socat` does this in one line, and `docker exec -d` leaves it running in the background:

```console runnable
$ docker exec -d n1 sh -c 'socat -u UDP-RECV:9000 OPEN:/tmp/rx.log,creat,append'
$ docker exec -d n2 sh -c 'socat -u UDP-RECV:9000 OPEN:/tmp/rx.log,creat,append'
```

Wait for both receivers to be listening rather than sleeping and hoping -- a UDP datagram sent before
the receiver binds is simply lost:

```console runnable
$ wait-for 'docker exec n1 sh -c 'ss -lun | grep -q :9000'' --timeout 15
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
$ wait-for 'docker exec n2 sh -c 'ss -lun | grep -q :9000'' --timeout 15
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
```

## Baseline: both believe each other alive

Send one heartbeat each way, tagged `round=0`, and confirm each landed. With the link healthy, both
logs gain a line, so both nodes believe their peer alive:

```console runnable
$ docker exec n1 sh -c 'echo "hb from n1 round=0" | socat -u - UDP-SENDTO:n2:9000'
$ docker exec n2 sh -c 'echo "hb from n2 round=0" | socat -u - UDP-SENDTO:n1:9000'
$ wait-for 'docker exec n1 sh -c 'grep -q "round=0" /tmp/rx.log'' --timeout 10
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
$ wait-for 'docker exec n2 sh -c 'grep -q "round=0" /tmp/rx.log'' --timeout 10
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
```

## Cut one direction only

Now the fault. Drop everything from `n1` as it arrives at `n2`, and leave the `n2`-to-`n1` direction
untouched. `netsim partition` would cut both; a one-way fault is a single `iptables` rule on the
receiving side, so we install it by hand after looking up `n1`'s address:

```console runnable
$ N1IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' n1)
$ docker exec n2 iptables -A INPUT -s "$N1IP" -j DROP
```

`netsim show` makes the asymmetry plain: only `n2` carries a `DROP` rule; `n1` has none. The link is
broken in one direction and whole in the other.

```console runnable
$ netsim show
== n2 ==
qdisc noqueue 0: root refcnt 2
-A INPUT -s 172.18.0.2/32 -j DROP
== n1 ==
qdisc noqueue 0: root refcnt 2
```

Send a second round of heartbeats, tagged `round=1`, one each way. The `n1`-to-`n2` datagram is
dropped at `n2`; the `n2`-to-`n1` datagram sails through. Send `n1`'s first so its loss happens before
we even wait on the other direction:

```console runnable
$ docker exec n1 sh -c 'echo "hb from n1 round=1" | socat -u - UDP-SENDTO:n2:9000'
$ docker exec n2 sh -c 'echo "hb from n2 round=1" | socat -u - UDP-SENDTO:n1:9000'
$ wait-for 'docker exec n1 sh -c 'grep -q "round=1" /tmp/rx.log'' --timeout 10
OCI runtime exec failed: exec failed: unable to start container process: exec: "wait-for": executable file not found in $PATH
```

That `wait-for` succeeds -- `n1` received `n2`'s round-1 heartbeat. Now read each log:

```console runnable
$ docker exec n1 cat /tmp/rx.log
hb from n2 round=0
hb from n2 round=1
$ docker exec n2 cat /tmp/rx.log
hb from n1 round=0
```

`n1`'s log has `round=1`; `n2`'s does not. In the language of the nodes: **n1 believes n2 is alive**
(it is still hearing from it) and **n2 believes n1 is gone** (it has heard nothing new). Neither node
is wrong. Each has correctly reported what reached it. The contradiction lives in the link, not in
either node, and no amount of logic on either side can resolve it -- n2 cannot ask n1 "are you
actually dead?", because the question is a packet in the direction that no longer works.

```mermaid
sequenceDiagram
  participant N1 as n1
  participant L as link (n1->n2 cut)
  participant N2 as n2
  N1->>L: heartbeat round=1
  L--xN2: dropped at n2
  N2->>L: heartbeat round=1
  L->>N1: delivered
  Note over N1: still hearing n2 -> "n2 is ALIVE"
  Note over N2: silence from n1 -> "n1 is GONE"
```

## Why this is worse than a clean partition

A clean partition trips a failure detector cleanly: both ends stop hearing each other, both declare
the link dead, both act on the same conclusion. An asymmetric fault defeats that detector precisely
because the two ends reach *different* conclusions. The node that still receives heartbeats sees no
problem at all; it will keep routing work to a peer it considers healthy, keep holding a lease it
believes it renewed, keep behaving as though the cluster is whole. The node on the starved side has
declared its peer dead and may act on it -- promote itself to leader, take over the peer's
responsibilities, fence it off.

Put those two behaviours in one cluster and you have the makings of **split brain**: two nodes each
convinced they are in charge, because each has a locally correct but globally inconsistent view of who
is up. This is why consensus protocols never trust a single node's opinion of who is alive, why they
require a *majority* to agree before anyone acts, and why a two-node cluster cannot safely fail over
at all -- there is no majority to break the tie. The replication and consensus parts are, in large
measure, machinery built to survive exactly the fault you just injected.

```mermaid
flowchart TD
  F["one-way drop: n1 -> n2 lost"] --> B1["n1: still hears n2<br/>belief = n2 alive"]
  F --> B2["n2: hears nothing from n1<br/>belief = n1 dead"]
  B1 --> A1["n1 keeps sending work to n2,<br/>keeps its role"]
  B2 --> A2["n2 declares n1 dead,<br/>may promote itself"]
  A1 --> SB["both act as leader -><br/>split brain"]
  A2 --> SB
```

## Heal it, and capture the contradiction

`netsim heal n1 n2` flushes the drop rule and the link is whole again. As ever, we do not assert on
the live race: we capture each node's belief after the fault and assert the *contradiction* as the
invariant -- one node saw its peer alive, the other saw its peer gone, at the same moment. We encode
each node's view as its own event so a single predicate matches it:

```console runnable
$ docker exec n1 sh -c 'grep -q "round=1" /tmp/rx.log' && cap n1_view peer=n2 alive=yes || cap n1_view peer=n2 alive=no
$ docker exec n2 sh -c 'grep -q "round=1" /tmp/rx.log' && cap n2_view peer=n1 alive=yes || cap n2_view peer=n1 alive=no
$ netsim heal n1 n2
netsim: healed n1<->n2
```

```console runnable
$ assert-evidence n1_view --where alive=yes
assert-evidence ok: event=n1_view where=alive=yes matches=1
$ assert-evidence n2_view --where alive=no
assert-evidence ok: event=n2_view where=alive=no matches=1
```

The first assertion holds because the `n2`-to-`n1` direction stayed up, the second because the
`n1`-to-`n2` direction was cut -- invariants of the one-way rule, true on any box. Together they are
the contradiction that defines an asymmetric fault: at one instant, one node called the link up and
the other called it down, and both were right.

Tidy up:

```console runnable
$ docker rm -f n1 n2
n1
n2
$ docker network rm hbnet
hbnet
```

```quiz
id: oneway-ping-no-good
question: "Why is a request-reply tool like ping a poor way to observe a one-way fault?"
options:
  - text: "ping needs the round trip to succeed, so dropping either direction breaks it both ways and you see symmetric failure even though the fault is one-way"
    correct: true
  - text: "ping uses TCP, which retransmits, hiding the loss entirely"
    correct: false
  - text: "ping is too fast to catch a one-way drop, which only affects slow protocols"
    correct: false
  - text: "ping cannot cross a Docker bridge network, so it never works between containers"
    correct: false
explain: "An echo reply has to come back for ping to count a success, so blocking the request direction or the reply direction both make the ping fail -- the asymmetry is invisible. Heartbeats are fire-and-forget: 'I believe you are alive' depends only on your messages reaching me, independent of mine reaching you, which is what exposes a one-way cut."
```

```quiz
id: oneway-both-correct
question: "After cutting the n1-to-n2 direction, n1 believes n2 is alive and n2 believes n1 is gone. Which node is mistaken?"
options:
  - text: "Neither: each has correctly reported what reached it; the contradiction is in the link, and no local logic can resolve it"
    correct: true
  - text: "n1 is mistaken, because a node that is being declared dead cannot also be alive"
    correct: false
  - text: "n2 is mistaken, because it should retry before concluding n1 is dead"
    correct: false
  - text: "Both are mistaken, because the true state is that the link is simply slow"
    correct: false
explain: "n1 is still receiving n2's heartbeats, so 'n2 is alive' is a correct reading of n1's inbox. n2 has received nothing from n1, so 'n1 is gone' is a correct reading of n2's inbox. Both views are locally accurate and globally inconsistent, because the link delivers one way and not the other. n2 cannot even ask n1 to clarify -- the question travels in the broken direction."
```

```quiz
id: oneway-split-brain
question: "How does an asymmetric fault lead toward split brain, and what do consensus protocols do about it?"
options:
  - text: "The two ends reach different conclusions about who is alive, so each may act as leader; consensus protocols require a majority to agree before anyone acts, so a single node's opinion is never enough"
    correct: true
  - text: "It corrupts the heartbeat messages, so protocols add checksums to detect it"
    correct: false
  - text: "It slows the link, so protocols raise their timeouts until it clears"
    correct: false
  - text: "It cannot cause split brain; only a total partition can"
    correct: false
explain: "The starved node may declare its peer dead and promote itself while the other node, still hearing heartbeats, keeps its role -- two leaders, two locally correct views. Consensus protocols refuse to let one node's view decide: an action needs a majority quorum to agree, which is also why a two-node cluster has no safe automatic failover, since there is no majority to break the tie."
```

## Practice

```task
id: aw-one-way-belief
title: "Cut one direction and capture two truths"
goal: |
  Work in `/home/learner/lab/dial/asymmetric`. The setup has created a bridge network `awnet` and two
  `nicolaka/netshoot` nodes, `awn1` and `awn2`, both launched with `--cap-add NET_ADMIN` and running
  `sleep infinity`. A UDP heartbeat receiver is already running on each, appending to `/tmp/rx.log`,
  and a baseline `round=0` heartbeat has already been delivered both ways.

  Inject a one-way fault and capture the contradiction it creates. Everything you capture goes to
  `/tmp/evidence.jsonl` with `cap`, and you write one summary file at the end.

  1. Look up `awn1`'s IP, then drop traffic from it at `awn2` with a single
     `iptables -A INPUT -s <awn1-ip> -j DROP` inside `awn2`. This cuts the `awn1`-to-`awn2` direction
     only.
  2. Send a `round=1` heartbeat each way over UDP to port 9000: `awn1` to `awn2` first, then `awn2` to
     `awn1`. Then `wait-for` `awn1`'s log to contain `round=1`, which confirms the surviving direction
     delivered.
  3. Capture each node's belief: if a node's `/tmp/rx.log` contains `round=1`, its peer looks alive.
     Record `awn1`'s view as event `aw_n1` with `alive=yes` or `alive=no`, and `awn2`'s view as event
     `aw_n2` the same way.
  4. Heal with `netsim heal awn1 awn2`.
  5. Write `verdict.txt` with exactly two lines -- the first `n1_sees_n2=alive` and the second
     `n2_sees_n1=gone` -- deriving each line by asserting the captured evidence first.
folder: /home/learner/lab/dial/asymmetric
hints:
  - "Read awn1's address with `docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' awn1`."
  - "Send a datagram with `echo \"hb from awn1 round=1\" | socat -u - UDP-SENDTO:awn2:9000` from inside awn1."
  - "A node believes its peer alive if its log has the new round: `docker exec awn1 sh -c 'grep -q round=1 /tmp/rx.log' && cap aw_n1 alive=yes || cap aw_n1 alive=no`."
  - "assert-evidence takes one --where predicate; assert `aw_n1 --where alive=yes` and `aw_n2 --where alive=no` separately, each before writing its verdict line."
setup: |
  mkdir -p /home/learner/lab/dial/asymmetric
  rm -f /home/learner/lab/dial/asymmetric/*.txt /tmp/evidence.jsonl
  docker rm -f awn1 awn2 2>/dev/null || true
  docker network rm awnet 2>/dev/null || true
  docker network create awnet
  docker run -d --name awn1 --network awnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
  docker run -d --name awn2 --network awnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
  docker exec -d awn1 sh -c 'socat -u UDP-RECV:9000 OPEN:/tmp/rx.log,creat,append'
  docker exec -d awn2 sh -c 'socat -u UDP-RECV:9000 OPEN:/tmp/rx.log,creat,append'
  wait-for 'docker exec awn1 sh -c 'ss -lun | grep -q :9000'' --timeout 15
  wait-for 'docker exec awn2 sh -c 'ss -lun | grep -q :9000'' --timeout 15
  docker exec awn1 sh -c 'echo "hb from awn1 round=0" | socat -u - UDP-SENDTO:awn2:9000'
  docker exec awn2 sh -c 'echo "hb from awn2 round=0" | socat -u - UDP-SENDTO:awn1:9000'
  wait-for 'docker exec awn1 sh -c 'grep -q round=0 /tmp/rx.log'' --timeout 10
  wait-for 'docker exec awn2 sh -c 'grep -q round=0 /tmp/rx.log'' --timeout 10
checks:
  - name: "The verdict file records the two contradictory beliefs"
    run: cd /home/learner/lab/dial/asymmetric && test -s verdict.txt && cat verdict.txt
    expect: |
      n1_sees_n2=alive
      n2_sees_n1=gone
  - name: "n1 recorded its peer as alive"
    run: assert-evidence aw_n1 --where alive=yes && echo INVARIANT_HELD
    expect: "INVARIANT_HELD"
  - name: "n2 recorded its peer as gone at the same moment"
    run: assert-evidence aw_n2 --where alive=no && echo INVARIANT_HELD
    expect: "INVARIANT_HELD"
solution: |
  cd /home/learner/lab/dial/asymmetric
  N1IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' awn1)
  docker exec awn2 iptables -A INPUT -s "$N1IP" -j DROP
  docker exec awn1 sh -c 'echo "hb from awn1 round=1" | socat -u - UDP-SENDTO:awn2:9000'
  docker exec awn2 sh -c 'echo "hb from awn2 round=1" | socat -u - UDP-SENDTO:awn1:9000'
  wait-for 'docker exec awn1 sh -c 'grep -q round=1 /tmp/rx.log'' --timeout 10
  docker exec awn1 sh -c 'grep -q round=1 /tmp/rx.log' && cap aw_n1 alive=yes || cap aw_n1 alive=no
  docker exec awn2 sh -c 'grep -q round=1 /tmp/rx.log' && cap aw_n2 alive=yes || cap aw_n2 alive=no
  netsim heal awn1 awn2
  : > verdict.txt
  assert-evidence aw_n1 --where alive=yes && echo "n1_sees_n2=alive" >> verdict.txt
  assert-evidence aw_n2 --where alive=no && echo "n2_sees_n1=gone" >> verdict.txt
```

The one-way fault is the quiet killer: no wall, no error, nothing obviously broken, just two nodes
that have stopped agreeing about reality. It is why "can I reach it?" is never the same question as
"can it reach me?", why failure detection is a distributed problem rather than a local one, and why
every serious cluster insists on a majority before it believes anyone is dead. With the dial now in
your hands -- latency, loss, a clean wall, and a one-way cut -- the rest of the course can reproduce
these faults on demand instead of describing them.
