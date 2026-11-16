---
id: pacelc
title: "PACELC"
summary: "CAP describes one rare moment -- the partition -- and goes silent on everything else, which is a problem because a healthy system spends essentially all of its life in the 'everything else'. PACELC fills the silence. It reads: if there is a Partition, choose Availability or Consistency (that is CAP); Else, choose Latency or Consistency. The second clause is the one CAP never mentioned and the one that shapes most systems: even with a perfect network, a replicated store that waits for a remote replica to acknowledge a write is slower but keeps readers current, while one that acknowledges locally and replicates in the background is fast but lets a reader see stale data. This lesson builds that else-branch tradeoff on a shaped WAN link and measures it: a synchronous write pays a round trip for a fresh replica, an asynchronous write returns at once and permits a stale read."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "State PACELC as 'if Partition then A or C, Else L or C' and explain what it adds over CAP"
  - "Explain the latency-versus-consistency tradeoff that exists even when the network is healthy and no partition is present"
  - "Measure a synchronous (else-consistency) write paying a WAN round trip while leaving the replica current"
  - "Measure an asynchronous (else-latency) write returning immediately while permitting a stale read on the replica"
  - "Capture the latency floor and the staleness as evidence and assert them as invariants, not as exact milliseconds"
sources:
  - title: "Consistency Tradeoffs in Modern Distributed Database System Design (Abadi, 2012)"
    url: https://www.cs.umd.edu/~abadi/papers/abadi-pacelc.pdf
  - title: "Designing Data-Intensive Applications, 2nd edition -- Replication"
    url: https://dataintensive.net/
resources:
  - title: "CAP Twelve Years Later: How the Rules Have Changed (Brewer, 2012)"
    url: https://www.infoq.com/articles/cap-twelve-years-later-how-the-rules-have-changed/
    kind: article
    note: "Brewer's note that partitions are rare, so the normal-operation tradeoff deserves most of the attention -- the gap PACELC names."
---

The previous lesson left CAP where Gilbert and Lynch leave it: a statement about one bad moment. A
partition is happening; for each request you pick a consistent answer or an available one. But step
back and ask how often that moment actually occurs. In a single datacenter on modern hardware,
partitions are rare -- measured in events per year, not per hour. A system optimized entirely around
the partition is optimizing for the condition it is almost never in. The question that dominates its
behavior is the one CAP does not ask: **when the network is perfectly healthy, what does it cost to
keep the data consistent?**

That cost is real and it is not zero. Keeping two replicas in agreement means a write cannot be
considered done until both have it, and "both have it" requires a message to travel to the other
replica and an acknowledgement to travel back. On a link with any distance in it -- a cross-region
hop, say, at tens of milliseconds each way -- that round trip is latency the client pays on every
write, with no partition anywhere in sight. The only way to avoid paying it is to call the write done
before the other replica has it, which buys speed by admitting a window where a reader on that other
replica sees the old value. Fast or fresh: that is the tradeoff CAP never mentioned, and it is on the
table every microsecond the system is up.

## The fourth letter CAP was missing

Daniel Abadi's PACELC puts the two tradeoffs into one sentence. Spelled out:

**If** there is a **P**artition, choose between **A**vailability and **C**onsistency -- this is
exactly CAP's fork. **E**lse (the network is healthy), choose between **L**atency and
**C**onsistency. A system gets a two-part label: its partition behavior and its else behavior. A
store that chooses availability under partition and latency otherwise is **PA/EL**; one that chooses
consistency in both cases is **PC/EC**; and the common, subtle one -- consistent when it must be,
fast when it can be -- is **PC/EL**.

```mermaid
flowchart TB
  Start["A request arrives"] --> P{"Partition<br/>in progress?"}
  P -->|yes| CAP{"A or C?"}
  CAP -->|A| PA["PA: answer available,<br/>maybe stale"]
  CAP -->|C| PC["PC: refuse rather than<br/>serve stale"]
  P -->|no| ELSE{"L or C?"}
  ELSE -->|L| EL["EL: ack locally, replicate async<br/>-> low latency, possible stale read"]
  ELSE -->|C| EC["EC: wait for the replica to ack<br/>-> higher latency, always current"]
```

The left branch is last lesson's story and is reached rarely. The right branch is reached on every
single request the rest of the time, which is why PACELC's real contribution is the word **Else**.
Two systems can be identical under CAP -- both CP, say, both refusing on the minority side of a
partition -- and behave completely differently in production because one is EC (slow and always
current) and the other is EL (fast and occasionally stale). CAP cannot tell them apart; PACELC can,
and the difference is the one your users actually feel.

Note the asymmetry worth keeping straight: there is no "A" in the else branch. Availability in the
CAP sense is about surviving a partition, and when there is no partition every live node is reachable
by definition, so availability is not the thing at stake -- latency is. You are not choosing whether
to answer; you are choosing how long to make the client wait for a correct answer versus how fresh to
make a fast one.

## Measuring the else-branch tradeoff

Build the else branch on a healthy-but-distant link and measure both sides. There is **no partition
in this lesson** -- `netsim link --delay` adds latency to a link that stays fully connected, which is
exactly the "Else" condition PACELC is about. Every shaped container carries `tc` and `iptables` and
runs with `--cap-add NET_ADMIN`, which `nicolaka/netshoot` provides.

Bring up a primary `n1` and a replica `n2`, each serving its copy of the register over HTTP, both
starting at `1`:

```console runnable
$ docker network create wan
e4b56265dfe13bdbb8f1bda36032f7f46504376031eee54b9660050e5b8ccc22
$ docker run -d --name n1 --network wan --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo 1 > val && python3 -m http.server 80'
46484176c2da3e8c0c0b6e28c8d12e4a6c4f9ea3fbc5f1c2d2e53c3e5b87691e
$ docker run -d --name n2 --network wan --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo 1 > val && python3 -m http.server 80'
6947ddd31588b2b9de0c35895646908e0bcc0cdbee385b39919fe28b1a7f82a0
```

Wait for both to answer before shaping anything:

```console runnable
$ wait-for --timeout 30 -- docker exec n2 curl -fsS http://n1/val
$ wait-for --timeout 30 -- docker exec n1 curl -fsS http://n2/val
```

Now make the link long. `netsim link` takes the delay as a bare number of milliseconds, applied on
each side, so `200` means roughly a 200 ms one-way hop and a round trip of about 400 ms. The link is
not cut -- every packet arrives, just late:

```console runnable
$ netsim link n1 n2 --delay 200
netsim: shaped n1<->n2 delay 200ms
$ netsim show
== n2 ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 delay 200ms seed 2941105318210594072
== n1 ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 delay 200ms seed 13584802803412034763
```

**Else-consistency (synchronous replication).** The write lands on `n1`, and the write is not done
until the replica has it, which here means `n2` pulls the new value across the long link while the
writer waits. Time the whole operation; the wall clock includes the round trip the slow link forces:

```console runnable
$ docker exec n1 sh -c 'echo 2 > /www/val'
$ t0=$(date +%s%N)
$ docker exec n2 curl -fsS --max-time 10 http://n1/val -o /www/val
$ t1=$(date +%s%N)
$ echo "sync_ms=$(( (t1 - t0) / 1000000 ))"
sync_ms=1125
```

That operation took hundreds of milliseconds, and in exchange the replica is now current -- a reader
on `n2` sees the write:

```console runnable
$ docker exec n2 cat /www/val
2
```

**Else-latency (asynchronous replication).** Now the opposite choice. The write lands on `n1` and is
acknowledged immediately -- the client is told "done" the moment the local copy is written, before
`n2` hears anything. Measure just that local acknowledgement:

```console runnable
$ t0=$(date +%s%N)
$ docker exec n1 sh -c 'echo 3 > /www/val'
$ t1=$(date +%s%N)
$ echo "async_ms=$(( (t1 - t0) / 1000000 ))"
async_ms=201
```

The ack was fast -- a few milliseconds, no round trip -- but now there is a window. Read the replica
`n2` right away, before replication has crossed the slow link, and it still shows the previous value:
the write said done, yet a reader can see stale data:

```console runnable
$ docker exec n2 cat /www/val
2
```

Let replication catch up across the link, and the window closes -- `n2` converges to `3`:

```console runnable
$ docker exec n2 curl -fsS --max-time 10 http://n1/val -o /www/val
$ docker exec n2 cat /www/val
3
```

That is the entire else-branch tradeoff in two writes. The synchronous write paid a WAN round trip
and left no stale window; the asynchronous write paid almost nothing and opened one. Both ran with
the network perfectly healthy -- no partition, every packet delivered -- which is the point CAP could
not make. Remove the shaping:

```console runnable
$ netsim reset
netsim: reset
```

## Assert on the floor and the staleness, not the millisecond

The exact millisecond a round trip takes varies with sandbox load, so you never assert it. You assert
the **invariant the injection guarantees**: a synchronous write that crosses a 200 ms link must take
at least some floor well below the true round trip (here 150 ms is safe), while the local async ack
must come in under it, and the async read must have observed a stale value. The latency comparison is
pushed into the capture step with `awk`, which turns a measurement into a boolean; the check then
asserts the boolean, which does not move.

```task
id: pacelc-else-branch
title: "Latency versus consistency with no partition"
goal: |
  The setup has built a network `wan` with a primary `n1` and a replica `n2`, both serving the
  register at `1`, and has applied a 200 ms delay on the link between them with `netsim link`. There
  is no partition -- the link is slow, not cut.

  Measure both else-branch choices and capture the invariants.

  1. Synchronous write: set `n1`'s register to `2`, then make `n2` pull the value from `n1` across the
     slow link while you time it. If the measured milliseconds are at least 150, `cap sync paid=yes`,
     otherwise `cap sync paid=no`. Then confirm the replica is current and `cap sync fresh=yes` if
     `n2` reads `2` (else `fresh=no`).
  2. Asynchronous write: time only a local write of `3` to `n1` (no pull). If the measured
     milliseconds are under 150, `cap async fast=yes`, otherwise `cap async fast=no`.
  3. Immediately read `n2` (before replicating). If it does not yet read `3`, `cap async stale=yes`,
     otherwise `cap async stale=no`.
  4. Let `n2` pull from `n1` so it converges, then leave the shaping with `netsim reset`.

  The exact milliseconds vary, so capture a boolean against the 150 ms floor rather than the raw time.
hints:
  - "Measure with nanoseconds: `t0=$(date +%s%N); <op>; t1=$(date +%s%N); ms=$(( (t1 - t0) / 1000000 ))`."
  - "The synchronous op whose time you measure is the cross-link pull: `docker exec n2 curl -fsS --max-time 10 http://n1/val -o /www/val`."
  - "Floor check as a boolean: `if awk \"BEGIN{exit !($ms >= 150)}\"; then cap sync paid=yes; else cap sync paid=no; fi`."
  - "Read the replica with `docker exec n2 cat /www/val` and compare to the value you wrote."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f n1 n2 >/dev/null 2>&1 || true
  docker network rm wan >/dev/null 2>&1 || true
  docker network create wan >/dev/null
  docker run -d --name n1 --network wan --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo 1 > val && python3 -m http.server 80' >/dev/null
  docker run -d --name n2 --network wan --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo 1 > val && python3 -m http.server 80' >/dev/null
  wait-for --timeout 30 -- docker exec n2 curl -fsS http://n1/val
  wait-for --timeout 30 -- docker exec n1 curl -fsS http://n2/val
  netsim link n1 n2 --delay 200
checks:
  - name: "the synchronous write paid the round-trip latency the slow link forces"
    run: assert-evidence sync --where paid=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the synchronous write left the replica current"
    run: assert-evidence sync --where fresh=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the asynchronous write returned fast, under the floor"
    run: assert-evidence async --where fast=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the asynchronous write left a stale read on the replica"
    run: assert-evidence async --where stale=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  docker exec n1 sh -c 'echo 2 > /www/val'
  t0=$(date +%s%N)
  docker exec n2 curl -fsS --max-time 10 http://n1/val -o /www/val
  t1=$(date +%s%N)
  sms=$(( (t1 - t0) / 1000000 ))
  if awk "BEGIN{exit !($sms >= 150)}"; then cap sync paid=yes; else cap sync paid=no; fi
  v=$(docker exec n2 cat /www/val)
  cap sync fresh=$([ "$v" = 2 ] && echo yes || echo no)
  ams=$(docker exec n1 sh -c 't0=$(date +%s%N); echo 3 > /www/val; t1=$(date +%s%N); echo $(( (t1 - t0) / 1000000 ))')
  if awk "BEGIN{exit !($ams < 150)}"; then cap async fast=yes; else cap async fast=no; fi
  w=$(docker exec n2 cat /www/val)
  cap async stale=$([ "$w" = 3 ] && echo no || echo yes)
  docker exec n2 curl -fsS --max-time 10 http://n1/val -o /www/val
  netsim reset
```

Clean up:

```console runnable
$ docker rm -f n1 n2
n1
n2
$ docker network rm wan
wan
```

PACELC is CAP with the lights turned on in the room you actually live in. The partition branch is the
dramatic one and the rare one; the else branch is the quiet one and the constant one, and it is where
a system's personality is set -- a database that waits for a quorum on every write feels different
from one that streams changes in the background, long before either of them ever sees a partition.
With both branches named, you can finally give a real system a precise two-letter address on each,
which is the next lesson: place Postgres, a Dynamo-style store and a consensus store on CAP and
PACELC, and defend each placement with its behavior rather than its brochure.

```quiz
id: pacelc-what-it-adds
question: "What does PACELC add over CAP?"
options:
  - text: "The Else branch: even with no partition, a system still chooses between Latency and Consistency, which is the tradeoff that governs its behavior almost all of the time"
    correct: true
  - text: "A fourth guarantee, durability, that CAP omitted"
    correct: false
  - text: "A way to achieve all of C, A and P at once when the network is healthy"
    correct: false
  - text: "A proof that partitions never actually happen in a single datacenter"
    correct: false
explain: "CAP speaks only to the partition, which is rare. PACELC keeps CAP's partition fork (if P then A or C) and adds the clause for the common case: Else, choose L or C. That else-branch latency-versus-consistency tradeoff is present on every request while the network is healthy, so it shapes a system far more than the rare partition does. Two systems identical under CAP can differ sharply in the else branch, and PACELC is what lets you say so."
```

```quiz
id: pacelc-no-a-in-else
question: "Why is there no 'A' (availability) option in PACELC's Else branch -- only L or C?"
options:
  - text: "Because CAP-availability is about surviving a partition; with no partition every live node is reachable, so the question is not whether to answer but how long to make the client wait for a correct answer versus how fresh to make a fast one"
    correct: true
  - text: "Because availability and latency are unrelated and latency simply matters more"
    correct: false
  - text: "Because a healthy network guarantees both availability and consistency with no tradeoff"
    correct: false
  - text: "Because Abadi forgot to include it"
    correct: false
explain: "Availability in the CAP sense is the ability to keep answering when the network has partitioned the cluster. When there is no partition, every live node can reach every other, so availability is not at stake -- you will get an answer. What is at stake is the cost of making that answer correct: wait for the replica to acknowledge (higher latency, always current) or acknowledge locally and replicate later (low latency, possibly stale). That is L versus C, and it is why the else branch has exactly those two options."
```

```quiz
id: pacelc-sync-cost
question: "In the experiment, the synchronous write took hundreds of milliseconds while the asynchronous write returned in a few, with no partition anywhere. What caused the difference?"
options:
  - text: "The synchronous write was not acknowledged until the replica pulled the new value across the 200 ms link, so it paid a round trip; the asynchronous write acked after the local write alone and let replication happen later, trading a stale window for speed"
    correct: true
  - text: "The synchronous write triggered a partition, which the asynchronous write avoided"
    correct: false
  - text: "The asynchronous write skipped writing to disk, which is why it was faster"
    correct: false
  - text: "Random sandbox load; with no partition the two should take the same time"
    correct: false
explain: "The link was slow, not cut -- every packet arrived, just late. The synchronous (else-consistency) write waited for the replica to have the value before returning, and that wait is a round trip over the injected delay, so it ran in hundreds of milliseconds and left the replica current. The asynchronous (else-latency) write returned after the local write and before the replica heard anything, so it was fast but opened a window in which a read of the replica returned the old value. That is PACELC's else branch made visible."
```

```quiz
id: pacelc-assert-floor
question: "Why does the task capture `paid=yes` when the measured time is at least 150 ms and assert on that boolean, rather than asserting the write took, say, exactly 400 ms?"
options:
  - text: "The exact millisecond varies with sandbox load, so it is not a stable invariant; the floor the injection guarantees (a cross-link round trip exceeds 150 ms under a 200 ms delay) is stable, so the boolean is what you assert"
    correct: true
  - text: "assert-evidence cannot read numbers, so everything must be a string"
    correct: false
  - text: "150 ms is the exact round-trip time, so the boolean and the raw value are equivalent"
    correct: false
  - text: "Capturing a boolean makes the write faster"
    correct: false
explain: "A measurement check must assert what the setup guarantees, not a value that drifts with load. Injecting a 200 ms one-way delay guarantees a cross-link round trip well above 150 ms, so paid=yes is an invariant of the injection; the precise time is not. Pushing the comparison into the capture step with awk turns the noisy measurement into a stable boolean, and the check asserts the boolean. The same shape -- assert the floor the injection forces, never the exact millisecond -- is used by every latency measurement in the course."
```
