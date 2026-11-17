---
id: detecting-a-dead-node
title: "Detecting a dead node"
summary: "When a node stops answering you have to decide whether it is dead so you can route around it -- and that decision is the one thing the network refuses to let you make reliably. A dead node and a slow node produce the same silence, and no timeout, no faster link, no cleverer protocol can tell them apart from a distance. This lesson reproduces the equivalence directly: you make one service unreachable with a partition and another crushingly slow with injected delay, probe both with the same short timeout, and watch the two return identical results while the service sits there healthy the whole time. Then it draws out what that forces on every real system: a failure detector is a tunable guess, not a measurement, and everything downstream must be built to survive a wrong guess."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "State why a dead node and a slow node produce the same observation: silence until a timeout"
  - "Reproduce both with netsim -- an unreachable node and a very slow node -- and show one timeout cannot separate them"
  - "Explain why a cleanly crashed process that refuses connections is the easy case, and node-level silence is the hard one"
  - "Name what the equivalence forces: a failure detector is a tunable guess, and downstream work must tolerate a wrong guess"
  - "Capture each probe's outcome as evidence and assert that both the dead and slow cases timed out identically"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 8: The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "Unreliable Failure Detectors for Reliable Distributed Systems (Chandra and Toueg, JACM 1996)"
    url: https://www.cs.utexas.edu/~lorenzo/corsi/cs380d/papers/p225-chandra.pdf
resources:
  - title: "The Phi Accrual Failure Detector (Hayashibara et al.)"
    url: https://ieeexplore.ieee.org/document/1353004
    kind: reference
  - title: "SWIM: Scalable Weakly-consistent Infection-style Process Group Membership"
    url: https://www.cs.cornell.edu/projects/Quicksilver/public_pdfs/SWIM.pdf
    kind: reference
---

Every distributed system has to answer one question over and over: is that node still alive? The
answer decides whether a request is retried elsewhere, whether a leader is replaced, whether a
replica is dropped from the set that has to acknowledge a write. Get it right and the system heals
around a failure. Get it wrong and you either leave a dead node in rotation, swallowing traffic, or
you evict a healthy node and lose capacity you needed -- possibly starting a cascade. So the stakes
on this one question are high, which makes it all the more uncomfortable that **the question has no
reliable answer.**

The reason is the subject of the last lesson, turned on a node. When you ask a node something and
hear nothing back, that silence is consistent with several realities, and the two that matter here
are these: the node is **dead** and will never answer, or the node is **slow** and its answer is
still coming. A node paused by a long garbage collection, a node whose replies are stuck behind a
congested switch, a node thrashing its disk -- all of them are alive and about to answer, and all of
them look, from where you stand, exactly like a corpse. Silence is silence. The network does not
annotate it with a cause.

```mermaid
flowchart TB
  P["you probe a node<br/>and hear nothing"] --> Q{"what is true?"}
  Q --> D["node is dead<br/>answer never coming"]
  Q --> S["node is slow<br/>answer still in flight"]
  D --> R["correct action: route around it"]
  S --> R2["correct action: wait, do not add load"]
  R -.same observation.-> R2
```

This is worth stating as bluntly as the course can: **you cannot distinguish a dead node from a slow
one.** Not with a longer timeout -- that only moves the line between "I called it dead too early" and
"I waited too long to notice." Not with a faster network -- a faster network still has a slowest
packet. Not with a smarter protocol -- the distinction is simply not present in the signal you
receive, which is the absence of a signal. The best you can build is a **failure detector** that
*guesses*, and the rest of this lesson is about seeing the equivalence with your own eyes and then
facing what it forces.

## Make the two cases, and probe them the same way

Stand up a small HTTP service and a client on a network of their own, plus a second client that will
stay on a clean path so you can prove the service never actually died.

```console runnable
$ docker network create deadnet
e1bed1c4132e98483a7086d6af6ce6ab5b784d505cbdf498dfa6b401c1f9b5a2
$ docker run -d --name svc --network deadnet --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo "svc alive" > index.html && python3 -m http.server 80'
678120f8a60f2bf6612746d95e94000071d034bc11802f25a1343ba81ed0aa20
$ docker run -d --name client --network deadnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
4d765d8371c4e662252c944a44fbbe93f9b337cd51d59e75b3d4a831c983c94e
$ docker run -d --name probe  --network deadnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
7ed8d99a34d03f6415122d392d76f83a87f70af4b9e5d3ce81d99030449a0b47
```

Wait for the service rather than guessing it is up, and take the baseline: with a clean link the
client gets its answer well inside a two-second deadline.

```console runnable
$ wait-for --timeout 30 -- docker exec probe curl -fsS http://svc/
$ docker exec client curl -fsS -o /dev/null -w 'code=%{http_code} t=%{time_total}s\n' --max-time 2 http://svc/
code=200 t=0.002482s
```

Now the **dead** case. The honest model of a dead node is not a crashed *process* -- a crashed
process leaves a closed port that refuses the connection instantly, which is actually easy to detect.
The hard case, the one that looks like death from a distance, is a node whose whole machine is gone:
no process, no kernel, no RST, just silence. A partition reproduces exactly that -- packets leave and
nothing comes back:

```console runnable
$ netsim partition client svc
netsim: partitioned client<->svc
$ docker exec client curl -fsS -o /dev/null -w 'code=%{http_code}\n' --max-time 2 http://svc/ ; echo "exit=$?"
code=000
curl: (28) Connection timed out after 2001 milliseconds
exit=28
```

`curl` exits non-zero after two seconds with code 28, operation timed out. Heal that, and make the
**slow** case instead: the service is perfectly alive and reachable, but every reply takes far longer
than the client is willing to wait. Five seconds of one-way delay against a two-second deadline does
it:

```console runnable
$ netsim heal client svc
netsim: healed client<->svc
$ netsim link client svc --delay 5000
netsim: shaped client<->svc delay 5000ms
$ docker exec client curl -fsS -o /dev/null -w 'code=%{http_code}\n' --max-time 2 http://svc/ ; echo "exit=$?"
curl: (28) Connection timed out after 2002 milliseconds
code=000
exit=28
```

Read those two outputs side by side. They are the same: `curl` exit 28, timed out, no code, no
answer. One node is unreachable and one node is merely slow, and the client's experience of them is
**byte-for-byte identical**. There is nothing in the second result that the client could have
inspected to say "ah, this one is alive, I should wait" -- because the only thing that distinguishes
them is whether an answer eventually arrives, and the client, having set a deadline, is no longer
listening by the time it would.

Meanwhile the service never died. Prove it from `probe`, which was never shaped:

```console runnable
$ docker exec probe curl -fsS http://svc/
svc alive
```

`svc alive`. The service answered `probe` throughout both experiments. The deadness the client
"detected" was never a property of the service -- it was a property of the client's patience running
out against a path the client could not see into. Heal everything:

```console runnable
$ netsim heal client svc
netsim: healed client<->svc
```

```mermaid
sequenceDiagram
  participant C as client (2s deadline)
  participant S as svc (alive throughout)
  Note over C,S: dead case -- partition
  C->>S: GET / (dropped)
  Note over C: 2s pass, curl exit 28
  Note over C,S: slow case -- 5s delay
  C->>S: GET /
  Note over C: 2s pass, curl exit 28
  S-->>C: 200 OK (arrives at 10s, nobody listening)
  Note over C: both cases look identical: timeout
```

## Why the easy case tricks people

The reason this surprises people is that they are thinking of the easy case. A process that crashes
on a machine that stays up is self-announcing: its port is closed, so the kernel on that machine
sends a TCP reset, and the client's connection is refused *immediately* -- milliseconds, not a
timeout. That is a clean, honest failure, and failure detection for it is trivial: you got an error,
the node is down, route around it. Many outages are this kind, and they lull you into thinking
detection is a solved problem.

It is the other kind that defines the field. When the **machine** is gone -- powered off, kernel
panicked, partitioned away, or the network to it severed -- there is nobody to send the reset. The
packets go into a void. And a node under a long GC pause, or swapping, or with an exhausted thread
pool, produces the same void for seconds at a time while being entirely alive. These are the cases
that have no fast, honest signal, and they are indistinguishable from each other and from true death.
A failure detector tuned to catch them quickly will also catch healthy-but-slow nodes and kill them;
tuned to spare the slow ones, it will leave dead ones in rotation for longer. There is no setting
that is right, only a setting that is wrong in the direction you chose.

## What the equivalence forces

If you cannot know whether a node is dead, you cannot write code that depends on knowing. That single
constraint shapes the whole rest of this part, and it is worth naming the consequences now so the
later lessons land.

First, a **failure detector is a guess with a knob on it**, not a sensor. The academic framing,
from Chandra and Toueg, is that a real network can only give you an *unreliable* failure detector:
one that is eventually mostly right, never instantly certain. Practical detectors -- a heartbeat with
a timeout, or the phi-accrual detector that outputs a suspicion level rising with silence rather than
a yes/no -- are all tunable guesses. The knob trades false positives (healthy nodes declared dead)
against detection latency (dead nodes left in rotation), and you set it knowing you will be wrong
sometimes in whichever direction you leaned.

Second, because the guess is sometimes wrong, **everything downstream of it must tolerate a wrong
guess.** If you might declare a live node dead and fail its work over to another node, then the
"dead" node might wake up and finish the work too -- so the work must be **idempotent** (safe to do
twice) or **fenced** (the late worker is refused). If you might retry a request whose reply was only
delayed, the operation on the far side must survive being asked twice. This is why retries, idempotency
keys, and fencing tokens -- all later in this part -- are not optional niceties. They are the price of
the fact you just watched: the detector can be wrong, so correctness cannot rest on it being right.

Third, **a majority, not a timeout, decides truth.** Since no single node can know another is dead, a
cluster does not let one node make the call. It requires a quorum to agree a node is gone before
acting, which is most of what the consensus part is about. One node's suspicion is an opinion; a
majority's agreement is as close to truth as a distributed system gets.

## Assert the equivalence, not the timing

The point of the experiment is an invariant: the dead case and the slow case produced the *same*
outcome. That is what you assert. How long each took, down to the millisecond, varies with the box
and is never asserted. Capture each probe's outcome -- did it time out or answer -- guarding the
capture with the actual exit status, then assert that both the dead and the slow probe timed out,
while the service stayed reachable from the clean path.

```console runnable
$ netsim partition client svc
netsim: partitioned client<->svc
$ docker exec client curl -fsS -o /dev/null --max-time 2 http://svc/ && cap probe scenario=dead obs=answer || cap probe scenario=dead obs=timeout
curl: (28) Connection timed out after 2002 milliseconds
$ netsim heal client svc
netsim: healed client<->svc
$ netsim link client svc --delay 5000
netsim: shaped client<->svc delay 5000ms
$ docker exec client curl -fsS -o /dev/null --max-time 2 http://svc/ && cap probe scenario=slow obs=answer || cap probe scenario=slow obs=timeout
curl: (28) Connection timed out after 2003 milliseconds
$ netsim heal client svc
netsim: healed client<->svc
```

```console runnable
$ assert-evidence probe --where scenario=dead
assert-evidence ok: event=probe where=scenario=dead matches=1
$ assert-evidence probe --where scenario=slow
assert-evidence ok: event=probe where=scenario=slow matches=1
$ assert-evidence probe --where obs=timeout --min 2
assert-evidence ok: event=probe where=obs=timeout matches=2
```

The last assertion is the lesson in one line: at least two probes observed a timeout, one of a dead
node and one of a live one, and the evidence cannot tell you which was which from the `obs` field
alone -- exactly as the client could not. Tidy up:

```console runnable
$ docker rm -f svc client probe
svc
client
probe
$ docker network rm deadnet
deadnet
```

```quiz
id: dd-silence-equivalence
question: "A client probes a node with a 2-second timeout and gets silence. Which statement is true?"
options:
  - text: "The silence is equally consistent with the node being dead and with it being alive but slow, and no timeout value can separate the two"
    correct: true
  - text: "A longer timeout would eventually reveal whether the node is dead or slow"
    correct: false
  - text: "A faster network would make the distinction observable"
    correct: false
  - text: "The node is dead, because a live node always answers within a reasonable timeout"
    correct: false
explain: "Dead and slow produce the same signal -- the absence of one -- so the distinction is not present in what the client receives. A longer timeout only shifts where you draw the line between calling a slow node dead too early and noticing a dead node too late; it never resolves the ambiguity. A faster network still has a slowest packet, and a GC pause or a congested switch still produces seconds of silence from a living node. This is why detection can only ever be a guess."
```

```quiz
id: dd-easy-case
question: "Why is a process that crashes on a machine that stays up the *easy* case for failure detection?"
options:
  - text: "Its port is closed, so the machine's kernel sends a TCP reset and the client's connection is refused immediately -- an honest, fast signal, not silence"
    correct: true
  - text: "A crashed process restarts itself, so the client never notices"
    correct: false
  - text: "A crashed process keeps answering health checks from a cached response"
    correct: false
  - text: "There is no easy case; all failures produce identical silence"
    correct: false
explain: "When the process is gone but the machine lives, there is still a kernel to refuse the connection with a reset, so the client gets an immediate error rather than a timeout -- a clean, self-announcing failure. The hard case is when the whole machine is gone or partitioned away: nobody sends the reset, the packets vanish, and that silence is identical to a living node that is merely slow. Those are the cases with no honest fast signal, and they are what makes detection unsolvable in general."
```

```quiz
id: dd-what-it-forces
question: "Given that a failure detector can declare a live node dead, what must be true of work that gets failed over to another node?"
options:
  - text: "It must be idempotent or fenced, because the 'dead' node may wake up and complete the same work, so doing it twice must be safe or the late worker must be refused"
    correct: true
  - text: "Nothing special; the detector guarantees the first node is truly dead before failover"
    correct: false
  - text: "It must be faster than the timeout so it finishes before being declared dead"
    correct: false
  - text: "It must run on a third node that both others can see"
    correct: false
explain: "The detector is a guess and can be wrong, so a node declared dead might be alive and still finishing its work while the replacement starts the same work. If both can run, the operation must be safe to perform twice (idempotent) or the resource must refuse the stale worker (fencing). This is why retries, idempotency keys, and fencing tokens appear throughout this part: they are the cost of not being able to know a node is dead, not optional extras."
```

## Practice

```task
id: dd-two-silences
title: "One timeout, two silences"
goal: |
  Work in `/home/learner/lab/unreliable/detect`. The setup has created a bridge network `dnet`, an
  HTTP service `dsvc` serving a page on port 80, a client `dclient`, and a second client `dprobe` on
  a clean path. All are launched with `--cap-add NET_ADMIN`.

  Show that a dead node and a slow node are indistinguishable to one timeout, and that the service was
  never actually dead. Capture each probe's outcome to `/tmp/evidence.jsonl` with `cap`, guarded by
  the probe's real exit status.

  1. Dead case: `netsim partition dclient dsvc`, then from `dclient` request `http://dsvc/` with a
     2-second timeout. On success `cap probe scenario=dead obs=answer`, on failure
     `cap probe scenario=dead obs=timeout`. Heal.
  2. Slow case: `netsim link dclient dsvc --delay 5000`, then make the same 2-second request from
     `dclient`. On success `cap probe scenario=slow obs=answer`, on failure
     `cap probe scenario=slow obs=timeout`. Heal.
  3. Leave `dsvc` reachable from `dprobe` so the final check can confirm it was alive the whole time.
hints:
  - "The dead node is modelled by a partition, not by stopping the container, because a partition gives the silence of a gone machine rather than a refused connection."
  - "`docker exec dclient curl -fsS -o /dev/null --max-time 2 http://dsvc/ && cap probe scenario=dead obs=answer || cap probe scenario=dead obs=timeout` records whichever happened."
  - "Both scenarios should end in obs=timeout -- that identical result is the whole point."
  - "Heal each fault with `netsim heal dclient dsvc` before setting up the next, and leave the link healed at the end."
setup: |
  mkdir -p /home/learner/lab/unreliable/detect
  rm -f /tmp/evidence.jsonl
  docker rm -f dsvc dclient dprobe 2>/dev/null || true
  docker network rm dnet 2>/dev/null || true
  docker network create dnet
  docker run -d --name dsvc --network dnet --cap-add NET_ADMIN -w /www nicolaka/netshoot:v0.13 \
    sh -c 'echo "dsvc alive" > index.html && python3 -m http.server 80'
  docker run -d --name dclient --network dnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
  docker run -d --name dprobe  --network dnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
  wait-for --timeout 30 -- docker exec dprobe curl -fsS http://dsvc/
checks:
  - name: "The unreachable node timed out"
    run: assert-evidence probe --where scenario=dead >/dev/null && echo OK
    expect: "OK"
  - name: "The merely slow node timed out the same way"
    run: assert-evidence probe --where scenario=slow >/dev/null && echo OK
    expect: "OK"
  - name: "Both silences were a timeout, and one timeout cannot tell them apart"
    run: assert-evidence probe --where obs=timeout --min 2 >/dev/null && echo OK
    expect: "OK"
  - name: "The service was alive throughout -- it still serves"
    run: docker exec dprobe curl -fsS http://dsvc/
    expect: "dsvc alive"
    within: 15
solution: |
  netsim partition dclient dsvc
  docker exec dclient curl -fsS -o /dev/null --max-time 2 http://dsvc/ && cap probe scenario=dead obs=answer || cap probe scenario=dead obs=timeout
  netsim heal dclient dsvc
  netsim link dclient dsvc --delay 5000
  docker exec dclient curl -fsS -o /dev/null --max-time 2 http://dsvc/ && cap probe scenario=slow obs=answer || cap probe scenario=slow obs=timeout
  netsim heal dclient dsvc
```

You have now watched the one fact the whole field is organised around: a node that is dead and a node
that is slow are, from any distance, the same node. Detection is a guess. The only control you have
over that guess is the timeout -- how long you wait before you commit to an assumption -- and the next
lesson is about setting it: short enough to notice a real failure, long enough not to execute the
healthy, and the measurement that tells you where that line even is.
