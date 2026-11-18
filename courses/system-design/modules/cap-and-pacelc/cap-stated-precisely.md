---
id: cap-stated-precisely
title: "CAP, stated precisely"
summary: "CAP is the most quoted and least understood result in the field, mostly because of the slogan it got reduced to -- 'consistency, availability, partition tolerance: pick two.' That framing is wrong in a way that matters. P is not a thing you choose; the network partitions whether you like it or not, so partition tolerance is a requirement, not an option. The real theorem says something narrower and sharper: when a partition is happening, a system must choose, for each operation, between a consistent answer and an available one. This lesson gives CAP its precise definitions (Gilbert and Lynch's linearizability, total availability, and partition), shows why 'pick two' is a caricature, and then reproduces the actual fork -- the same partitioned register answering stale-but-available on one policy and refusing-but-consistent on another."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "State the three CAP properties in Gilbert and Lynch's precise terms: C as linearizability, A as total availability, P as tolerance of arbitrary message loss"
  - "Explain why 'pick two of three' is a caricature, and why P is a requirement rather than a choice"
  - "Show that the only real choice CAP forces is C versus A, and only while a partition is in progress"
  - "Reproduce a single partitioned register answering available-but-stale under one read policy and consistent-but-unavailable under another"
  - "Capture each read as evidence and assert the CAP fork as an invariant rather than racing the live partition"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Consistency and Consensus"
    url: https://dataintensive.net/
  - title: "Brewer's Conjecture and the Feasibility of Consistent, Available, Partition-Tolerant Web Services (Gilbert and Lynch, 2002)"
    url: https://groups.csail.mit.edu/tds/papers/Gilbert/Brewer2.pdf
resources:
  - title: "CAP Twelve Years Later: How the Rules Have Changed (Brewer, 2012)"
    url: https://www.infoq.com/articles/cap-twelve-years-later-how-the-rules-have-changed/
    kind: article
    note: "Brewer's own correction of the slogan: the choice is per-operation and only during a partition."
---

Almost everyone has heard CAP as three words and an instruction: *consistency, availability,
partition tolerance -- pick two.* It is a good slogan and a bad theorem. The slogan invites you to
imagine a menu where you trade one of three equal dishes for the other two, as if you could build a
"CA" system by declining partition tolerance the way you decline dessert. You cannot. The network
between two machines will drop, delay and reorder packets no matter what your architecture says, and
a long enough delay is indistinguishable from a cut. Partitions happen to you; they are not a design
choice you opt out of. So the first correction is blunt: **there is no CA system**, because there is
no system immune to partitions, and the moment one occurs a system that pretended it was CA has to
do *something*, and whatever it does is either C or A.

Once you accept that P is a given, the "three-way" shape collapses into a much smaller and more
useful statement. The real content of CAP is about one bad moment -- the moment a partition is in
progress -- and it says: during that moment, for each request, you may return a consistent answer or
you may return an available answer, but you cannot guarantee both. That is the whole theorem. Not a
menu of three, a fork of two, and only when the network is broken.

## The words, said precisely

The slogan is vague because its three words are vague. Gilbert and Lynch's 2002 proof is not; it
pins each one down, and the precision is where the intuition lives.

**Consistency** in CAP means **linearizability**, the strongest single-object guarantee. It is not
the C of ACID, which is a different idea about invariants inside a transaction. Linearizability says
the system behaves as if there is exactly one copy of the data and every operation takes effect at a
single instant between its call and its return, so that once a write completes, every later read --
from any client, on any node -- returns that write or a newer one. No read ever goes backwards in
time. A system is *not* linearizable the instant one client can read a value that an earlier,
already-completed write replaced.

**Availability** in CAP is **total availability**: every request that reaches a non-failed node must
eventually return a non-error response. Not "returns within an SLA", not "usually answers" -- every
request to a live node gets a real answer, never a "try again later" and never a timeout-by-design.
This definition is deliberately extreme, which is why very few real systems are *CAP-available* in
the strict sense even though they are highly available in the everyday sense.

**Partition tolerance** means the system keeps running when the network **loses arbitrarily many
messages** between nodes. Not that it keeps running *well*, just that a dropped-message storm does
not take the whole system off the table. This is the property you do not get to decline, because the
real network already behaves this way and your code runs on the real network.

```mermaid
flowchart TB
  P{"Is a partition<br/>happening right now?"}
  P -->|no| E["No CAP tension:<br/>serve consistent AND available"]
  P -->|yes| F{"For this request,<br/>return which?"}
  F -->|consistent answer| CP["Refuse / block the request<br/>rather than risk a stale read<br/>(sacrifice availability)"]
  F -->|available answer| AP["Answer from the local replica<br/>even if it may be stale<br/>(sacrifice consistency)"]
```

Read the diagram top to bottom and the caricature falls apart. When there is no partition -- which
is almost all the time -- a correct system gives you both consistency and availability at once; there
is nothing to trade. The trade exists only inside the "yes" branch, and inside it the choice is
binary: C or A, this request. A "CP system" is one that resolves the fork toward consistency (it
would rather error than serve a stale value); an "AP system" resolves it toward availability (it
would rather serve a possibly-stale value than error). Neither is "two out of three". Both tolerate
partitions -- that is the P they share -- and each picks one side of the one real fork.

## Why "pick two" misleads in practice

The menu framing does real damage because it makes people reason about the wrong thing. Three
examples of the damage:

It suggests "CA" is a sensible target, so teams build single-leader systems, call them CA because
"we don't partition", and are then astonished when a network blip makes the leader unreachable and
the system has to either stop accepting writes (it was CP all along) or let a second leader take over
and diverge (it was AP all along). The partition did not ask permission.

It suggests the choice is made once, for the whole system, at design time. In reality the choice is
**per operation**. The same store can answer one request with a linearizable read (pay the
coordination, risk unavailability under partition) and the next with a fast local read (stay
available, risk staleness), and mature systems expose exactly that knob -- which is the subject of
the next lesson and the one after it.

It suggests C and A are the only axes worth discussing, which hides the fact that the *interesting*
tradeoff for most systems is not what happens during the rare partition but what they pay for
consistency during normal operation. CAP is silent on that; PACELC, next, is not.

## The same register, stale-and-available or consistent-and-refused

Enough words. Reproduce the fork with a single logical register and watch one partition produce both
answers depending only on the read policy you choose. This lesson's sandbox adds `netsim`, the
helper that cuts and heals the network between named containers; every container it partitions must
carry `tc` and `iptables` and run with `--cap-add NET_ADMIN`, which the `nicolaka/netshoot` image
provides.

Bring up a primary `n1`, a replica `n2`, and a `client`, all on one network. The register's value
lives in a file each node serves over HTTP, and both start holding the same value, `1`:

```console runnable
$ docker network create capnet
52f092332ad5b921517da7a5e8c2f645ba2a601857714c7852cb18170a39cbe4
$ docker run -d --name n1 --network capnet --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo 1 > val && python3 -m http.server 80'
58651d8842227e71e32838bd04794ebc3269ad82af790552caacc9066a87074e
$ docker run -d --name n2 --network capnet --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo 1 > val && python3 -m http.server 80'
3d9ac8c8d47eb093cc0bde86ff9cfc206f3591aed27ee99896dd5107618afb7a
$ docker run -d --name client --network capnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
5266c04c245b36e7dffcc5e318749b9249f77e6b67ed429341daef71835ad47f
```

Do not sleep and hope the servers are up; **wait for readiness** with a bounded poll that gives up
loudly rather than hanging:

```console runnable
$ wait-for --timeout 30 -- docker exec client curl -fsS http://n1/val
$ wait-for --timeout 30 -- docker exec client curl -fsS http://n2/val
```

With the network whole, the register is consistent and available at once -- both nodes agree, and
the client can read either:

```console runnable
$ docker exec client curl -fsS --max-time 2 http://n1/val
1
$ docker exec client curl -fsS --max-time 2 http://n2/val
1
```

Now the partition. Cut `n1` away from both `n2` and the `client`, so the new write that is about to
land on `n1` has no way to reach the side the client reads from:

```console runnable
$ netsim partition n1 n2
netsim: partitioned n1<->n2
$ netsim partition n1 client
netsim: partitioned n1<->client
```

A write arrives and lands on `n1` -- the register's new value is `2`. Because `n1` is partitioned
from `n2`, the replica never hears about it and stays on `1`:

```console runnable
$ docker exec n1 sh -c 'echo 2 > /www/val'
```

Here is the whole lesson in two reads. Under an **availability-first (AP)** policy, the client reads
its reachable replica `n2` and gets an answer -- but the answer is `1`, which is stale, because the
last completed write was `2`:

```console runnable
$ docker exec client curl -fsS --max-time 3 http://n2/val
1
```

Under a **consistency-first (CP)** policy, the client must confirm it is reading the latest value,
which means reaching the side that took the write, `n1`. Partitioned from it, the read cannot be
confirmed, so the policy refuses rather than risk returning a stale value -- the request errors and
exits non-zero:

```console runnable
$ docker exec client curl -fsS --max-time 3 -o /dev/null http://n1/val ; echo "exit=$?"
curl: (28) Connection timed out after 3004 milliseconds
exit=28
```

Sit with that. One partition, one register, two answers. The AP read stayed available and told a
small lie -- it returned `1` after `2` was written, which is exactly a non-linearizable history. The
CP read refused to lie and paid for it in availability -- the client got no value at all while the
partition held. Nothing here is a bug. The network dropped some packets and delivered others, and
each policy made a principled, opposite choice about what to do with the resulting uncertainty. That
choice is CAP, and it exists only because the partition does.

Heal the network and the replica catches up, so the fork closes and both properties return together:

```console runnable
$ netsim reset
netsim: reset
$ docker exec n2 curl -fsS --max-time 3 http://n1/val -o /www/val
$ docker exec client curl -fsS --max-time 3 http://n2/val
2
```

## Assert on the capture, not on the race

Whether the client's read fails *right now* depends on the exact instant it runs relative to the
partition, so a check that observed it live would race the network and grade at random. You never
assert on the live race. Each read's outcome is captured to `/tmp/evidence.jsonl` with `cap` as it
happens, and the check asserts the **invariant** over the record with `assert-evidence`: the AP read
was available and stale, the CP read was unavailable. The record is stable even though the moment it
recorded was not.

```task
id: cap-the-fork
title: "One partition, two answers"
goal: |
  The setup has built a network `capnet` with a primary `n1`, a replica `n2`, and a `client`, all
  reachable, with the register holding `1` everywhere.

  Reproduce the CAP fork and capture each read.

  1. Cut `n1` away from `n2` and from `client` with `netsim partition`.
  2. Write the new value `2` into `n1`'s register (`/www/val`) so only `n1` has it.
  3. Do the AP read: from `client`, read `http://n2/val`. It will return the stale `1`. Capture it as
     event `ap_read` with `available=1`, and `stale=1` if the value it returned is not `2` (else
     `stale=0`).
  4. Do the CP read: from `client`, request `http://n1/val` with a short timeout. It will fail.
     Capture it as event `cp_read` with `available=0` on failure (`available=1` if it unexpectedly
     succeeds).
  5. Heal everything with `netsim reset` and let `n2` pull the current value from `n1`.

  Each read is transient, so capture it with `cap` rather than leaving the checks to race the network.
hints:
  - "`netsim partition n1 n2` then `netsim partition n1 client` isolates n1 from the side the client reads."
  - "Read the replica into a variable: `v=$(docker exec client curl -fsS --max-time 3 http://n2/val)` then `cap ap_read available=1 stale=$([ \"$v\" = 2 ] && echo 0 || echo 1)`."
  - "For the CP read: `docker exec client curl -fsS -o /dev/null --max-time 3 http://n1/val && cap cp_read available=1 || cap cp_read available=0`."
  - "`assert-evidence ap_read --where stale=1` asserts the available read was stale; `assert-evidence cp_read --where available=0` asserts the consistent read refused."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f n1 n2 client >/dev/null 2>&1 || true
  docker network rm capnet >/dev/null 2>&1 || true
  docker network create capnet >/dev/null
  docker run -d --name n1 --network capnet --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo 1 > val && python3 -m http.server 80' >/dev/null
  docker run -d --name n2 --network capnet --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo 1 > val && python3 -m http.server 80' >/dev/null
  docker run -d --name client --network capnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for --timeout 30 -- docker exec client curl -fsS http://n1/val
  wait-for --timeout 30 -- docker exec client curl -fsS http://n2/val
checks:
  - name: "the availability-first read stayed available"
    run: assert-evidence ap_read --where available=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the availability-first read returned a stale value"
    run: assert-evidence ap_read --where stale=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the consistency-first read refused rather than serve stale"
    run: assert-evidence cp_read --where available=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the fresh write was real -- n1 holds 2 once healed"
    run: docker exec client curl -fsS --max-time 3 http://n1/val
    expect: "2"
    within: 15
solution: |
  netsim partition n1 n2
  netsim partition n1 client
  docker exec n1 sh -c 'echo 2 > /www/val'
  v=$(docker exec client curl -fsS --max-time 3 http://n2/val)
  cap ap_read available=1 stale=$([ "$v" = 2 ] && echo 0 || echo 1)
  docker exec client curl -fsS -o /dev/null --max-time 3 http://n1/val && cap cp_read available=1 || cap cp_read available=0
  netsim reset
  docker exec n2 curl -fsS --max-time 3 http://n1/val -o /www/val
```

Clean up:

```console runnable
$ docker rm -f n1 n2 client
n1
n2
client
$ docker network rm capnet
capnet
```

CAP, said precisely, is a small theorem with a big reputation. It names one unavoidable condition --
the partition -- and one unavoidable choice inside it -- consistent or available, per request. It
does not offer a third option called "no partitions", and it says nothing at all about the cost of
consistency when the network is fine. That silence is the gap the next lesson fills: most systems
spend virtually all their life in the no-partition branch, and the choice they make *there* --
latency or consistency -- shapes them far more than the rare moment CAP is about.

```quiz
id: cap-pick-two
question: "Why is 'consistency, availability, partition tolerance -- pick two' a caricature of CAP?"
options:
  - text: "Because P is not a choice -- the real network loses and delays messages regardless of your design -- so there is no CA system, and the only real choice is C versus A, made per request and only while a partition is in progress"
    correct: true
  - text: "Because you can actually have all three at once if you use a fast enough network"
    correct: false
  - text: "Because the theorem is about three independent dials you can set anywhere, not a binary pick"
    correct: false
  - text: "Because consistency and availability are the same property under different names"
    correct: false
explain: "Partition tolerance is a property of the world, not a setting: a long enough network delay is indistinguishable from a cut, and your code runs on a network that does this. So you never get to decline P, and a system billed as CA is simply one that has not yet met its first partition. Once P is a given, CAP collapses to a fork -- during a partition, each request returns a consistent answer or an available one, never guaranteed both -- and when there is no partition there is no tension at all."
```

```quiz
id: cap-consistency-meaning
question: "What does the C in CAP mean precisely, as Gilbert and Lynch defined it?"
options:
  - text: "Linearizability: the system behaves as if there is one copy of the data, and once a write completes, every later read from any node returns that write or a newer one"
    correct: true
  - text: "The C of ACID: every transaction preserves the database's declared invariants"
    correct: false
  - text: "Eventual consistency: all replicas converge to the same value if you stop writing"
    correct: false
  - text: "That every node holds a byte-for-byte identical copy at all times"
    correct: false
explain: "CAP's C is linearizability, the strongest single-object guarantee: one apparent copy, each operation taking effect at a single instant between its call and return, and no read ever going backwards in time. It is a different idea from ACID consistency, which is about invariants within a transaction, and much stronger than eventual consistency, which only promises convergence once writes stop. The experiment's AP read returned 1 after 2 was written, which is precisely a violation of linearizability."
```

```quiz
id: cap-availability-meaning
question: "In the experiment, the CP read errored while the partition held. Which CAP property did that sacrifice, and why is that the correct reading?"
options:
  - text: "Availability -- total availability requires every request to a live node to return a non-error response, and refusing to answer rather than risk a stale value breaks exactly that, in exchange for keeping consistency"
    correct: true
  - text: "Partition tolerance, because a CP system cannot survive partitions at all"
    correct: false
  - text: "Consistency, because an error is itself an inconsistent answer"
    correct: false
  - text: "None -- an error does not count as unavailability under CAP"
    correct: false
explain: "CAP availability is total: every request reaching a non-failed node must eventually return a real, non-error answer. The CP read refused -- it returned no value and exited non-zero -- precisely to avoid returning the stale 1, so it traded availability for consistency. That is the consistency-first side of the one real CAP fork. The AP read took the other side: it stayed available and returned the stale value, trading consistency for availability. Same partition, same register, opposite choices."
```

```quiz
id: cap-ca-system
question: "A team builds a single-leader database, never configures failover, and calls it 'CA because our datacenter network never partitions.' What actually happens the first time the leader becomes unreachable?"
options:
  - text: "The partition occurs anyway, and the system reveals it was CP or AP all along -- it either stops accepting writes (chose consistency) or lets another node take over and diverge (chose availability); 'CA' was never an operating point"
    correct: true
  - text: "Nothing changes, because declining partition tolerance at design time actually prevents partitions"
    correct: false
  - text: "The system keeps all three properties, proving CA systems are real on reliable networks"
    correct: false
  - text: "The database automatically becomes eventually consistent and loses no data"
    correct: false
explain: "Calling a system CA does not make partitions stop happening; it just means nobody decided what to do when one arrives. When the leader is cut off, the system is forced onto one side of the CAP fork whether it planned for it or not -- block writes and stay consistent, or promote a new leader and risk divergence. 'We don't partition' is a bet against physics, and CAP is the bill that comes due when the bet loses."
```
