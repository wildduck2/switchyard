---
id: swim-and-phi-accrual
title: "SWIM and phi-accrual"
summary: "Gossip spreads whatever the membership layer concludes, but concluding that a node has died is a separate job with its own traps -- chief among them the one partial failure named, that you cannot tell a slow node from a dead one. SWIM does the detection with a constant-cost probe and an indirect double-check that rules out a local blip, and it separates suspicion from death so a node can refute a premature report. The phi-accrual detector goes further and refuses the boolean: instead of dead-or-alive it emits a rising suspicion number that adapts to how jittery the network has actually been. This lesson explains both, then builds a phi-accrual detector over real heartbeats and watches phi stay low while beats arrive and climb past the threshold once a partition cuts them off."
minutes: 36
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Describe one SWIM protocol period: direct ping, indirect ping-req, and piggybacked dissemination"
  - "Explain why the indirect probe and the suspect state cut false positives a bare timeout would cause"
  - "Say why a single hard timeout is a lose-lose choice between false positives and slow detection"
  - "Define the phi-accrual suspicion value and how it adapts to the observed inter-arrival distribution"
  - "Build a phi detector over real heartbeats and show phi cross the threshold only after beats stop"
  - "Capture the crossing as evidence and assert the invariant instead of grading a live timeout race"
sources:
  - title: "SWIM: Scalable Weakly-consistent Infection-style Process Group Membership Protocol (Das, Gupta, Motwani, 2002)"
    url: https://www.cs.cornell.edu/projects/Quicksilver/public_pdfs/SWIM.pdf
  - title: "The Phi Accrual Failure Detector (Hayashibara, Defago, Yared, Katayama, 2004)"
    url: https://ieeexplore.ieee.org/document/1353004
resources:
  - title: "Lifeguard: Local Health Awareness for More Accurate Failure Detection (Dadgar, Phillips, Currey, 2018)"
    url: https://arxiv.org/abs/1707.00788
    kind: reference
    note: "HashiCorp's refinements to SWIM that reduce false positives further; shipped in Serf and Consul."
  - title: "Akka: the phi accrual failure detector"
    url: https://doc.akka.io/docs/akka/current/typed/failure-detector.html
    kind: docs
    note: "A production phi-accrual implementation and the threshold guidance it gives operators."
---

In the gossip lesson a crashed node showed up as `failed` in every member's view, and gossip carried
that conclusion around the cluster. This lesson is about where the conclusion comes from. Spreading a
fact is the easy half; deciding that "node 7 is dead" is true -- and being willing to act on it, by
evicting it, failing over, re-sharding its keys -- is the half that runs straight into the hardest truth
in the course. You cannot distinguish a slow node from a dead one. Every failure detector is therefore a
tunable guess, and the quality of a distributed system is largely the quality of that guess.

## What a naive detector gets wrong

The obvious detector is a heartbeat and a timeout: every node sends "I'm alive" on an interval, and if
you have not heard from a node in `T` seconds you call it dead. The entire difficulty is choosing `T`,
and it is a lose-lose. Make `T` short and you detect real deaths fast -- but a node that is merely slow
for a moment (a garbage-collection pause, a congested switch, a CPU-starved VM) blows past the timeout
and you declare a healthy node dead. That is a **false positive**, and it is expensive: you evict a node
that was fine, move its work, and when it answers a beat a second later you move the work back. Make `T`
long and you stop the false positives -- but now a genuinely dead node sits in rotation for `T` seconds,
sinking traffic into a hole, before anyone reacts. There is no value of `T` that is both fast and
accurate, because the thing it measures has no clean boundary. Two refinements attack this from two
different directions.

## SWIM: a cheap probe and a second opinion

SWIM -- Scalable Weakly-consistent Infection-style Membership -- is the first refinement, and it is what
Serf ran under the cluster you just built. It fixes two things: the cost of probing, and the
hair-trigger of a single missed beat.

The cost fix: instead of every node heartbeating every other node (which is the `N`-squared traffic
that killed the naive scheme at scale), each node, once per protocol period, picks **one** random member
and sends it a direct `ping`. If the `ping` is acked, that member is alive and the period is done. One
probe per node per period, regardless of cluster size -- that is the "scalable" in the name.

The accuracy fix is the clever part. If the direct `ping` is *not* acked within a short timeout, SWIM
does not declare the node dead. A single missed ack is exactly the ambiguous silence partial failure
warned about -- maybe the target is down, maybe the one link between you and it hiccuped, maybe your own
ack got lost. So the prober asks `k` other random members to ping the target **on its behalf**: the
**indirect probe**, or `ping-req`. If any of those `k` nodes gets an ack and relays it back, the target
is alive -- the problem was the path between the original prober and the target, not the target itself.
Only if the direct probe *and* all `k` indirect probes fail does the prober conclude something is wrong.
This single step removes the most common false positive -- a bad link to one observer -- because it takes
several independent observers failing to reach the node before anyone acts.

```mermaid
sequenceDiagram
  participant P as prober
  participant T as target
  participant K1 as helper 1
  participant K2 as helper 2
  P->>T: ping
  Note over P,T: no ack within the timeout -- ambiguous
  P->>K1: ping-req(target)
  P->>K2: ping-req(target)
  K1->>T: ping
  K2->>T: ping
  T-->>K2: ack
  K2-->>P: ack relayed
  Note over P: a helper reached it -- target is alive, the direct path was the problem
```

Even after all probes fail, SWIM still does not jump to "dead." It marks the node **suspect** and
gossips *that* -- "I suspect node 7" -- rather than a death. Suspicion is a timed state: if nobody
refutes it before a timeout, it is promoted to `failed`; but the suspected node, when it hears the
rumour (gossip carries it, the same mechanism as last lesson), can **refute** it by broadcasting an
"alive" at a higher incarnation number, which overrides the suspicion everywhere. This is the
incarnation tiebreak from the gossip lesson doing real work: it gives a wrongly-suspected node a chance
to say "I'm right here" before it is evicted, turning a single detector's mistake into a recoverable
event instead of an immediate eviction. Dissemination costs nothing extra because SWIM **piggybacks** the
membership updates on the ping and ack messages it was already sending -- there is no separate gossip
traffic, the failure-detection packets carry the news.

```mermaid
stateDiagram-v2
  [*] --> Alive
  Alive --> Suspect: direct ping and all k indirect pings fail
  Suspect --> Alive: refuted (node gossips alive at a higher incarnation)
  Suspect --> Failed: suspicion timeout elapses with no refutation
  Failed --> [*]
```

HashiCorp's Lifeguard refinements (shipped in Serf and Consul) push the false-positive rate down
further by having a node that is itself unhealthy -- missing its own probes, a sign its local scheduler
is starved -- be more cautious about accusing others. The theme is constant: add evidence and add a
grace period before you act, because the cost of being wrong is real work undone and redone.

## Phi-accrual: suspicion as a number, not a verdict

SWIM still ends in a boolean -- suspect, then failed -- and still has timeouts to tune. The phi-accrual
detector attacks the problem from the other side: it refuses to output a verdict at all. Instead it
outputs a continuous, rising number, **phi**, that represents *how strongly the evidence currently
suggests the node is dead*. The application picks the threshold at which it chooses to act, and -- the
key move -- different consumers of the same detector can pick different thresholds for the same node.

Phi is defined so that it has a clean meaning. The detector remembers the recent **inter-arrival times**
between heartbeats and fits a distribution to them (a normal distribution, in the original paper). When
asked "how suspicious is this node *now*," it measures the time since the last heartbeat and computes
the probability that a heartbeat is still this late *given the distribution it has seen* -- and reports:

```
phi = -log10( P(a beat is at least this overdue) )
```

Read that probability off the curve of normal inter-arrivals. If the node has been beating every second
with little jitter and it has now been 1.1 seconds, a beat being 1.1 seconds late is extremely likely --
`P` is near 1, so phi is near 0: no suspicion. As the gap grows, that probability shrinks toward 0, and
because phi is its negative log, phi climbs: a gap so long that `P` is one in a hundred gives phi 2, one
in `10^8` gives phi 8. A threshold of phi 8 thus means "act when the delay is as surprising as a
one-in-a-hundred-million event under the recent pattern."

```mermaid
flowchart TB
  H["recent inter-arrival times<br/>(mean, spread)"] --> D["fit a distribution"]
  G["time since last heartbeat"] --> P["P(a beat is at least this overdue)"]
  D --> P
  P --> PHI["phi = -log10(P)"]
  PHI --> T{"phi >= threshold?"}
  T -->|no| OK["not suspected -- keep waiting"]
  T -->|yes| S["suspected -- the app acts"]
```

The property that makes this better than a fixed timeout is that it **adapts to the observed network**.
On a steady link where beats arrive like clockwork, the spread of inter-arrivals is tiny, so even a
small delay is very surprising and phi shoots up fast -- you get quick detection *for free* on good
networks. On a jittery link where beats already arrive raggedly, the spread is wide, so a moderate delay
is unremarkable and phi rises slowly -- you get patience *for free* exactly where a fixed timeout would
have false-positived. The single number encodes "surprise relative to how this node has actually been
behaving," which is a far better signal than "more than `T` seconds," and it is why Cassandra, Akka and
many others detect failures this way. "Accrual" is the name because suspicion accrues continuously as
evidence mounts, rather than flipping at a line.

## Build one over real heartbeats

A phi detector is small enough to read in full. This one lives in an `awk` program: feed it a file of
heartbeat arrival timestamps and the current time, and it prints phi. It computes the mean and standard
deviation of the recent inter-arrivals, turns the current gap into a standard score, and maps that to
phi through the normal tail (with a floor on the spread so a perfectly regular trace does not divide by
zero, and a guard so a huge gap does not overflow the exponential):

```console runnable
$ cat > /tmp/phi.awk <<'AWK'
{ t[NR] = $1 }
END {
  n = NR
  if (n < 2) { print "0.00"; exit }
  for (i = 2; i <= n; i++) { d = t[i] - t[i-1]; s += d; q += d*d; m++ }
  mean = s / m
  var = q/m - mean*mean; if (var < 0) var = 0
  sd = sqrt(var); if (sd < 0.1) sd = 0.1
  gap = now - t[n]
  z = (gap - mean) / sd
  y = 1.702 * z
  if (y > 100) phi = y / log(10); else phi = log(1 + exp(y)) / log(10)
  printf "%.2f\n", phi
}
AWK
```

Give it a trace of a node that beat every second for five seconds, and ask for phi a hair after the
last beat (barely overdue) and then well past it (very overdue). The first is unremarkable and phi is
near zero; the second is far outside the pattern and phi is high:

```console runnable
$ printf '0\n1\n2\n3\n4\n5\n' > /tmp/beats.trace
$ awk -v now=5.2 -f /tmp/phi.awk /tmp/beats.trace
0.00
$ awk -v now=8.0 -f /tmp/phi.awk /tmp/beats.trace
14.78
```

The detector never said "dead." It said a number, and left the line to whoever reads it. Now wire it to
a real heartbeat over a real network you can cut.

## Watch phi cross the line when a partition hits

Two containers on their own network: a `target` and a `probe` that pings it once a second as its
heartbeat. Launch both with `--cap-add NET_ADMIN` so `netsim` can cut the link, and wait for the first
real reply before trusting anything:

```console runnable
$ docker network create hbnet
98ba80073f7ef0b663a8660178ea1fe805767aa5353ba71d22eb9d80737fa85a
$ docker run -d --name target --network hbnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
03cf46e85e824052fe1f1fba530fc99a1df1cd9d6fb6749bcb0200ab6c096e54
$ docker run -d --name probe  --network hbnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
539479e7f0c93e2c5ef31a909237dc7828635c2eab4e25a9991e87cf3a9cde9e
$ wait-for --timeout 30 -- docker exec probe ping -c1 -W1 target
```

Record a heartbeat each second by timestamping every successful ping into a trace file, then read phi
against the clock. While the beats arrive, the gap stays near one second and phi stays low. The task
below drives the full loop and captures the crossing; the shape to hold in your head is this:

```mermaid
flowchart LR
  A["beats arriving ~1s apart"] --> B["gap ~ mean, phi near 0"]
  C["netsim partition probe target"] --> D["beats stop, gap grows each second"]
  D --> E["phi climbs: 2, 4, 8, 15 ..."]
  E --> F["phi >= threshold -> capture suspect"]
```

```console runnable
$ docker rm -f target probe
target
probe
$ docker network rm hbnet
hbnet
```

## Assert the crossing, not the timeout

Whether phi is above or below the threshold at the exact instant a check looks depends on scheduling
jitter in the probe loop, so grading it live would flake. The durable facts are the ones the detector
is *for*: the node was genuinely beating before the cut, and once the cut stopped the beats, phi did
rise past the threshold. You capture those and assert them.

```task
id: xspa-phi-crosses
title: "Phi rises when the heartbeats stop"
goal: |
  The setup has built a network `hbnet` with two `nicolaka/netshoot` containers -- a `target` and a
  `probe`, both with `--cap-add NET_ADMIN` -- and has confirmed `probe` can ping `target`. It has also
  written the phi detector to `/tmp/phi.awk`.

  Drive a one-second heartbeat, then cut it, and prove phi stays low while beats arrive and crosses the
  threshold 8 once they stop.

  1. Empty the trace file `/tmp/hb.trace`. For about 10 seconds, once a second, ping `target` from
     `probe`; on each success append the current time (`date +%s.%N`) to the trace. The node is alive
     this whole phase -- capture event `alive_before` with `ok=1` once at least one beat has been
     recorded.
  2. Cut the link with `netsim partition probe target`.
  3. For up to about 20 more seconds, once a second, compute phi with
     `awk -v now="$(date +%s.%N)" -f /tmp/phi.awk /tmp/hb.trace`. As soon as phi is 8 or greater,
     capture event `suspect` with `crossed=1` and that phi value, and stop. If it never crosses,
     capture `suspect` with `crossed=0`.
  4. Heal the link with `netsim heal` at the end.

  The crossing is timing-dependent, so capture it to evidence and let the checks assert the invariant.
hints:
  - "Record a beat only on success: `docker exec probe ping -c1 -W1 target >/dev/null 2>&1 && date +%s.%N >> /tmp/hb.trace`."
  - "A one-second cadence with `sleep 1` between ticks is the heartbeat interval, not a readiness wait -- that is fine here."
  - "Compare phi (a decimal) with awk, not the shell: `awk -v p=\"$phi\" 'BEGIN{exit !(p>=8)}'` succeeds when phi is at least 8."
  - "`netsim partition probe target` cuts both directions; `netsim heal` restores the link for the final check."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f target probe >/dev/null 2>&1 || true
  docker network rm hbnet >/dev/null 2>&1 || true
  docker network create hbnet >/dev/null
  docker run -d --name target --network hbnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker run -d --name probe  --network hbnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for --timeout 30 -- docker exec probe ping -c1 -W1 target
  cat > /tmp/phi.awk <<'AWK'
  { t[NR] = $1 }
  END {
    n = NR
    if (n < 2) { print "0.00"; exit }
    for (i = 2; i <= n; i++) { d = t[i] - t[i-1]; s += d; q += d*d; m++ }
    mean = s / m
    var = q/m - mean*mean; if (var < 0) var = 0
    sd = sqrt(var); if (sd < 0.1) sd = 0.1
    gap = now - t[n]
    z = (gap - mean) / sd
    y = 1.702 * z
    if (y > 100) phi = y / log(10); else phi = log(1 + exp(y)) / log(10)
    printf "%.2f\n", phi
  }
  AWK
checks:
  - name: "the node was genuinely beating before the cut"
    run: assert-evidence alive_before --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "phi crossed the threshold after the beats stopped"
    run: assert-evidence suspect --where crossed=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the target was healthy throughout -- it answers again on the healed link"
    run: docker exec probe ping -c1 -W2 target >/dev/null 2>&1 && echo CONFIRMED
    expect: CONFIRMED
    within: 20
solution: |
  : > /tmp/hb.trace
  for i in $(seq 1 10); do
    docker exec probe ping -c1 -W1 target >/dev/null 2>&1 && date +%s.%N >> /tmp/hb.trace
    sleep 1
  done
  [ -s /tmp/hb.trace ] && cap alive_before ok=1 || cap alive_before ok=0
  netsim partition probe target
  crossed=0
  for i in $(seq 1 20); do
    docker exec probe ping -c1 -W1 target >/dev/null 2>&1 && date +%s.%N >> /tmp/hb.trace
    phi=$(awk -v now="$(date +%s.%N)" -f /tmp/phi.awk /tmp/hb.trace)
    if awk -v p="$phi" 'BEGIN{exit !(p>=8)}'; then cap suspect crossed=1 phi="$phi"; crossed=1; break; fi
    sleep 1
  done
  [ "$crossed" = 1 ] || cap suspect crossed=0
  netsim heal
```

The two refinements answer different questions and real systems use both. SWIM answers "who do I probe,
and how do I avoid acting on one bad link" -- a cheap, indirect, gossip-disseminated protocol with a
suspect state and refutation. Phi-accrual answers "given how this node has been behaving, how surprised
should I be that it is quiet right now" -- a single adaptive number that lets each consumer choose its
own line. What neither does is tell you *where* to draw that line. Draw it aggressively and you catch
deaths fast and false-positive on jitter; draw it conservatively and you never false-positive but you
react slowly. Measuring that exact trade against a flaky network is the next lesson.

```quiz
id: spa-indirect
question: "In SWIM, a node's direct ping to a target goes unacked. Why does it then ask k other members to ping the target before concluding anything?"
options:
  - text: "A single unacked ping is the ambiguous silence that could be a dead target or just a bad link between these two nodes; if any of the k helpers gets an ack, the target is alive and the direct path was the problem"
    correct: true
  - text: "The k helpers vote on whether the target is dead, and the majority decides, which is more reliable than one opinion"
    correct: false
  - text: "One ping is not enough load to wake a sleeping node, so k extra pings are sent to rouse it"
    correct: false
  - text: "The helpers are needed to relay the eviction order once the target is declared dead"
    correct: false
explain: "A missed ack is exactly the silence that cannot distinguish a dead node from a hiccup on the one path between the prober and the target. The indirect probe routes around that path: if even one of k independent helpers reaches the target, the target is alive and the original prober simply had a bad link, which removes the single most common false positive. It is not a vote and it is not about load -- it is about getting independent observations before acting, the same add-evidence-before-you-act theme as the suspect state and refutation."
```

```quiz
id: spa-suspect
question: "Why does SWIM mark a node suspect and gossip the suspicion, rather than immediately marking it failed, when all its probes fail?"
options:
  - text: "Suspicion is a timed, refutable state: the suspected node, hearing the rumour, can broadcast an alive at a higher incarnation and override it, so a single detector's mistake is recoverable instead of an instant eviction"
    correct: true
  - text: "Marking it failed immediately would be too slow, and suspect is a faster state transition"
    correct: false
  - text: "Suspect uses less network than failed because it carries no incarnation number"
    correct: false
  - text: "The suspect state exists only for logging; it has no effect on whether the node is evicted"
    correct: false
explain: "Even after direct and indirect probes fail, the prober might still be wrong -- the target could be briefly unreachable from everyone yet perfectly alive. Suspicion gives it a window to defend itself: the gossiped rumour reaches the suspected node, which refutes it with an alive at a higher incarnation number, and because higher incarnations win that refutation overrides the suspicion across the cluster. Only if no refutation arrives before the timeout is suspicion promoted to failed. This grace period is what turns a detector error into a recoverable event rather than an immediate, costly eviction."
```

```quiz
id: spa-phi-adapts
question: "What makes the phi-accrual value a better signal than a fixed timeout T, and what does a threshold of phi 8 actually mean?"
options:
  - text: "Phi is the negative log of the probability that a beat is this overdue given the recent inter-arrival distribution, so it adapts to the node's observed jitter; phi 8 means the delay is as surprising as a one-in-10^8 event under that pattern"
    correct: true
  - text: "Phi is the number of seconds since the last beat, so phi 8 means 8 seconds have passed, which is just a timeout with a different name"
    correct: false
  - text: "Phi counts consecutive missed beats, so phi 8 means 8 beats were missed in a row"
    correct: false
  - text: "Phi is the standard deviation of the inter-arrival times, so phi 8 means the network is highly variable"
    correct: false
explain: "Phi maps the current gap to the probability that a beat is still at least this late, read off the distribution of inter-arrivals the detector has actually observed, and takes the negative base-10 log so unlikely delays give large numbers. That makes it adaptive: on a steady link a small delay is very surprising and phi rises fast (quick detection), while on a jittery link the same delay is unremarkable and phi rises slowly (patience), all without retuning. A threshold of 8 is the choice to act when a delay is about a one-in-a-hundred-million event under the recent pattern -- a probability, not a fixed number of seconds or missed beats."
```

```quiz
id: spa-why-capture
question: "The lab records heartbeat times, cuts the link, and captures the moment phi first reaches 8, then asserts on that capture. Why not have a check read phi live right after the partition?"
options:
  - text: "Whether phi is above 8 at the instant a check looks depends on scheduling jitter in the probe loop, so a live read would flake; capturing the crossing records a stable fact -- beats arrived, then stopped, then phi rose past the line -- to assert against"
    correct: true
  - text: "awk cannot be run inside a check, so phi must be captured in the solution first"
    correct: false
  - text: "Reading phi live would heal the partition, which the check needs to stay cut"
    correct: false
  - text: "The capture is faster to evaluate than recomputing phi, which saves grading time"
    correct: false
explain: "Phi is a function of time since the last beat, and both the probe cadence and when a check happens to run carry scheduling jitter, so a live comparison races that timing and grades nondeterministically. The evidence contract separates concerns: drive the real heartbeat and the real partition, capture the durable facts (the node was beating, then the beats stopped and phi climbed past the threshold), and assert those invariants over the recording, which does not move even though the exact crossing instant did."
```
