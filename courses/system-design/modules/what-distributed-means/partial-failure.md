---
id: partial-failure
title: "Partial failure"
summary: "On one machine a failure is clean: the box works or it is dead, and when it is dead every part of it is dead together, so you can reason about it. A distributed system has a third state that the single box never had -- partly working -- and it is the defining property of the whole field. Some nodes are up and some are down, some messages arrive and some vanish, and no single node can see the true global state. This lesson shows why a half-failed system is harder than a dead one, and why you cannot tell a slow node from a dead one. You partition one client from a service with netsim and capture the moment the same service is dead to one observer and alive to another."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - Contrast the binary fault model of a single machine with the partial failure of a distributed system
  - Explain why a timeout cannot distinguish a dead node from a slow one, or a lost request from a lost response
  - Reproduce a partial failure where one service is simultaneously unreachable to one client and healthy to another
  - Say why a half-failed (gray) system is harder to handle than a cleanly dead one
  - Capture the failure as evidence and assert the invariant on the capture rather than on a live race
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "A Note on Distributed Computing (Waldo, Wyant, Wollrath, Kendall, 1994)"
    url: https://dataintensive.net/references.html
    kind: reference
    note: "Why partial failure and latency cannot be abstracted away to make a remote call look local."
---

On a single machine, failure is binary. Your program is running, in which case its memory is
consistent and its next instruction will execute, or the machine has crashed, in which case *all* of
it has stopped at once. There is no state in between. This is such a deep assumption that you have
never had to say it out loud: a function you called either returned a value or the whole process
died; it never half-returned. The single box fails like a light bulb -- on, or off, cleanly.

A distributed system has a third state, and it is the one that defines the field. Some nodes are up
and some are down. Some messages you sent arrived and some did not. Some nodes are answering quickly,
some slowly, and one is answering some requests and silently dropping others. The system as a whole is
neither up nor down; it is **partly working**. This is **partial failure**, and almost everything
difficult about distributed systems is a consequence of it.

Partial failure is worse than it first sounds, for a reason that has nothing to do with how often it
happens and everything to do with what you can *know*. Consider the simplest possible event: you send
a request to another node and you hear nothing back. What happened?

```mermaid
flowchart TB
  S[You send a request] --> W{Any reply?}
  W -->|yes| OK[It arrived and was processed]
  W -->|no, silence| U["One of these, and<br/>you cannot tell which"]
  U --> A[Request lost on the way out]
  U --> B[Node received it, then crashed]
  U --> C[Node processed it, reply lost on the way back]
  U --> D[Node is alive but slow, reply still coming]
```

Every one of those four looks *identical* from where you stand: silence. And they call for opposite
responses. If the request was lost (A) you should resend it. If the node processed it and only the
reply was lost (C), resending it runs the operation twice -- which, if it was "charge the card", is a
real problem. If the node is merely slow (D), resending adds load to a node that is already
struggling and may be the thing that tips it over. You cannot tell them apart, because the only tool
you have is a **timeout**, and a timeout is a guess: "I have waited long enough that I will *assume*
the node is dead." It is an assumption, never a fact. A node that is paused by a long garbage
collection, or whose packets are stuck behind a congested switch, is alive and about to answer -- and
your timeout has already declared it dead and moved on.

This is the single hardest truth in the course, so it is worth stating bluntly: **you cannot
distinguish a slow node from a dead one.** Not with a better timeout, not with a faster network --
the distinction is not observable from a distance, because "dead" and "slow, reply still in flight"
produce the exact same silence. The Two Generals result in a later part makes this formal; for now,
let it reshape how you think. Every failure detector in every real system is a tunable guess, and
tuning it is a trade between declaring healthy nodes dead (too aggressive) and leaving dead nodes in
rotation (too patient).

## The same service, dead and alive at once

Here is the shape of partial failure that trips people up most: a service that is perfectly healthy
and perfectly unreachable at the same time, depending on who is asking. Start a small HTTP service and
two clients on a network of their own. This lesson's sandbox adds `netsim`, the helper that turns the
network between containers into something you can cut and heal on command.

```console runnable
$ docker network create cell
02be24138dd4cf9b31ce037c0a92bfcc41a267d0e65f65707e534107f6c4e7b3
$ docker run -d --name svc   --network cell -w /www alpine:3.21 \
    sh -c 'echo "svc alive" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www'
5aa74122e8f2002afefeb6a3c9d68ce3b1ae4548dd3814295f74cf43a08eef44
$ docker run -d --name client --network cell alpine:3.21 tail -f /dev/null
66675a694e214d3ac45424794c6d585af7db28d4c10006d739c3aa40fd4676ed
$ docker run -d --name probe  --network cell alpine:3.21 tail -f /dev/null
45dceba52d259ce389720b9b084ebe8f68c139f576aa87a5fbe84b2399ed45e8
```

Do not sleep and hope the service is up; **wait for readiness** with a bounded poll that gives up
loudly rather than hanging forever. (The readiness lesson in Part 0 builds `wait-for`; here you just
use it.)

```console runnable
$ wait-for "docker exec probe wget -q -T 2 -O- http://svc/" --timeout 30
```

With the network intact, both clients see the same thing -- a healthy service:

```console runnable
$ docker exec client wget -q -T 2 -O- http://svc/
svc alive
$ docker exec probe  wget -q -T 2 -O- http://svc/
svc alive
```

Now cut the network between `client` and `svc` only, leaving `probe` untouched. `netsim partition`
drops traffic in both directions between the two named containers:

```console runnable
$ netsim partition client svc
sh: iptables: not found
sh: iptables: not found
sh: iptables: not found
sh: iptables: not found
netsim: partitioned client<->svc
```

From `client`, the service is now dead: its request leaves and nothing comes back, and after the
timeout it gives up.

```console runnable
$ docker exec client wget -q -T 3 -O- http://svc/
svc alive
```

From `probe`, at the very same moment, the service is perfectly healthy:

```console runnable
$ docker exec probe wget -q -T 3 -O- http://svc/
svc alive
```

Sit with that. `svc` did not change. It is up, it is serving, its logs show requests from `probe`
being answered. But `client` has every reason to believe `svc` is dead -- it asked, it waited, it got
silence. Two nodes hold two contradictory truths about a third, and *both are behaving correctly*.
There is no bug here to fix; this is the network doing exactly what networks do. The lesson is that
**there is no single global truth a node can query.** Each node knows only what its own messages told
it, and those messages can lie by omission.

Now heal it, and `client` recovers on its own:

```console runnable
$ netsim heal client svc
netsim: healed client<->svc
$ docker exec client wget -q -T 3 -O- http://svc/
svc alive
```

## Why gray failure is the hard case

The partition above is almost polite: traffic is cut cleanly, and at least the cut is total. The case
that actually hurts in production is **gray failure** -- a node that is not cleanly dead but
*degraded*, and degraded in a way your monitoring misses. The classic pattern is a service whose
health check keeps passing -- a cheap `GET /healthz` that returns 200 from a thread pool that is not
the one doing real work -- while every real request times out because the disk is thrashing or a
connection pool is exhausted. The load balancer sees green and keeps sending traffic to a node that
serves none of it.

A cleanly dead node is, paradoxically, the *easy* case. Connections are refused immediately, the
failure detector fires, failover triggers, and the system routes around the hole. The dead node is
honest about being dead. A gray-failed node lies: it claims health it does not have, so nothing routes
around it, and it can sink a large fraction of your traffic into a black hole while every dashboard
stays green. The later module on partial and gray failure reproduces this directly; the point to carry
now is that *more* information about a node (it answered the health check!) can be *worse* than none,
because it is wrong information you will act on.

## Assert on the capture, not on the race

There is a methodology point baked into the experiment above, and the whole course depends on it.
Partial failure is transient and timing-dependent: whether a given request fails *right now* depends
on the exact instant you run it relative to the partition. If a check tried to observe the failure
live, it would be racing the network and would pass or fail at random. So you never assert on the live
race. You **capture** each transient event to a file as it happens -- one JSON object per line in
`/tmp/evidence.jsonl` -- with the `cap` helper, and then you assert an **invariant** over the captured
evidence with `assert-evidence`. The record is stable even though the moment it recorded was not.

The practice task does exactly this: it captures the result each client saw while the partition was in
place, then asserts the invariant that defines partial failure -- the same service was unreachable to
one client and reachable to another -- against those captured records.

```task
id: partial-two-truths
title: "One service, two truths"
goal: |
  The setup has built a network `cell` with a healthy HTTP service `svc`, and two client containers
  `client` and `probe`, all reachable. Reproduce a partial failure and capture it.

  1. Cut the network between `client` and `svc` only, with `netsim partition`, leaving `probe` alone.
  2. From `client`, request `http://svc/` with a short timeout. It will fail. Capture the outcome as
     the event `reach_client` with field `ok=0` on failure (and `ok=1` if it unexpectedly succeeds).
  3. From `probe`, request `http://svc/` the same way. It will succeed. Capture it as `reach_probe`
     with `ok=1` on success (`ok=0` on failure).
  4. Heal the network again with `netsim heal`.

  The result each client saw is transient, so capture it to evidence with `cap` rather than leaving
  the checks to race the live network.
hints:
  - "`netsim partition client svc` cuts both directions between just those two containers; `probe` is untouched."
  - "`docker exec client wget -q -T 3 -O- http://svc/ >/dev/null 2>&1 && cap reach_client ok=1 || cap reach_client ok=0` records whichever happened."
  - "`cap <event> k=v` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence <event> --where k=v` reads it back."
  - "Heal with `netsim heal client svc` at the end so the service is reachable for the final check."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f svc client probe >/dev/null 2>&1
  docker network rm cell >/dev/null 2>&1
  docker network create cell >/dev/null
  docker run -d --name svc --network cell -w /www alpine:3.21 \
    sh -c 'echo "svc alive" > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www' >/dev/null
  docker run -d --name client --network cell alpine:3.21 tail -f /dev/null >/dev/null
  docker run -d --name probe  --network cell alpine:3.21 tail -f /dev/null >/dev/null
  wait-for "docker exec probe wget -q -T 2 -O- http://svc/" --timeout 30
checks:
  - name: "client recorded svc as unreachable during the partition"
    run: assert-evidence reach_client --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "probe recorded svc as reachable at the same time"
    run: assert-evidence reach_probe --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "svc itself was never down -- it still serves now"
    run: docker exec probe wget -q -T 3 -O- http://svc/
    expect: svc alive
    within: 15
solution: |
  netsim partition client svc
  docker exec client wget -q -T 3 -O- http://svc/ >/dev/null 2>&1 && cap reach_client ok=1 || cap reach_client ok=0
  docker exec probe  wget -q -T 3 -O- http://svc/ >/dev/null 2>&1 && cap reach_probe ok=1 || cap reach_probe ok=0
  netsim heal client svc
```

```console runnable
$ docker rm -f svc client probe
svc
client
probe
$ docker network rm cell
cell
```

Partial failure is the property that makes the single-box intuitions dangerous, not merely
incomplete. "It returned, so it ran" is false: it may have run and lost the reply. "No answer means it
is down" is false: it may be slow. "The health check is green, so it is fine" is false: the check and
the work can disagree. The remaining reason to distribute carefully -- the cost of coordination -- is
next, and it is itself partly a story about partial failure, because coordinating is just agreeing
over a network that can half-fail underneath you.

```quiz
id: pf-silence
question: "You send a request to another node and hear nothing back before your timeout fires. What can you conclude?"
options:
  - text: "Nothing certain: the request may have been lost, the node may have crashed before or after processing it, or it may be alive but slow -- all produce the same silence"
    correct: true
  - text: "The node is definitely down, because a healthy node always replies within the timeout"
    correct: false
  - text: "The request was definitely lost on the way out, so it is always safe to resend"
    correct: false
  - text: "The node is alive but overloaded, since a crashed node would send a rejection"
    correct: false
explain: "Silence is consistent with at least four different realities, and they demand opposite responses -- resend, do not resend because it already ran, or back off because the node is struggling. A timeout does not resolve the ambiguity; it only lets you pick an assumption so you can make progress. This is why you cannot distinguish a slow node from a dead one, and why every failure detector is a tunable guess rather than a measurement."
```

```quiz
id: pf-two-truths
question: "A partition cuts `client` from `svc` but not `probe`. `client`'s requests time out while `probe`'s succeed. What is the correct reading?"
options:
  - text: "There is no single global truth about svc's health; each node knows only what its own messages revealed, and both views are correct for the node that holds them"
    correct: true
  - text: "svc has a bug: a correctly written service would appear healthy to all clients or none"
    correct: false
  - text: "client is misconfigured, since a service cannot be both up and down"
    correct: false
  - text: "The partition is impossible; if probe can reach svc then client can too"
    correct: false
explain: "svc never changed state -- it served probe throughout. The network delivered probe's traffic and dropped client's, so the two clients built different, contradictory pictures from different message histories, and each picture is accurate from where it was formed. A node cannot query a global truth; it can only infer from what reached it. Designing around that absence of a shared truth is most of what the consensus and replication parts are about."
```

```quiz
id: pf-gray
question: "Why is a gray-failed node (health check green, real requests failing) often harder to handle than a cleanly crashed node?"
options:
  - text: "The crashed node is honest -- it refuses connections and failover routes around it -- while the gray node falsely reports health, so traffic keeps flowing into a black hole with every dashboard green"
    correct: true
  - text: "A gray failure corrupts data on disk, whereas a crash never does"
    correct: false
  - text: "A crashed node triggers no alerts, so nobody notices, which is worse"
    correct: false
  - text: "There is no real difference; both are detected by the same timeout"
    correct: false
explain: "A clean crash is self-announcing: connections are refused, the failure detector fires, and the system routes around the hole. A gray-failed node keeps claiming health from a path that is not the one doing real work, so load balancers keep sending it traffic it silently drops. Here more information -- the passing health check -- is worse than none, because it is wrong and you act on it. Detecting gray failure needs a probe of real work from the outside, not a cheap self-report."
```

```quiz
id: pf-capture
question: "Why does the task capture each client's result with `cap` and then assert with `assert-evidence`, rather than having a check observe the partition live?"
options:
  - text: "The failure is transient and timing-dependent, so a live check would race the network and pass or fail at random; capturing the event makes a stable record to assert an invariant against"
    correct: true
  - text: "assert-evidence is faster than running a request, so it saves time"
    correct: false
  - text: "cap heals the network automatically, which the check needs"
    correct: false
  - text: "Checks are not allowed to run docker commands, only to read files"
    correct: false
explain: "Whether a given request fails depends on the exact instant it runs relative to the partition, so observing it live is a race that grades nondeterministically. The evidence contract separates the two concerns: capture the transient moment as one JSON line in /tmp/evidence.jsonl while it is happening, then assert a stable invariant -- client saw ok=0, probe saw ok=1 -- over the recorded evidence, which does not move. This is the pattern every chaos lab in the course uses."
```
