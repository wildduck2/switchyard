---
id: a-chaos-drill
title: "A chaos drill"
summary: "A chaos drill is an experiment, not an act of vandalism. It starts with a measurable steady state, states a hypothesis that the steady state survives a specific fault, injects that one fault with the smallest blast radius you can manage, and then tries hard to disprove the hypothesis with evidence. This lesson builds the loop end to end: you define steady state for a tiny service, run one drill whose hypothesis the system confirms, and run a second whose hypothesis it refutes -- and you learn that the refuted drill is the valuable one, because it found a weakness before an incident did. Every result is captured to evidence and asserted as an invariant, never raced live."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - Define a steady state as a measurable output a user can see, not an internal metric
  - State a falsifiable hypothesis of the form the steady state survives a named fault
  - Inject a single fault with netsim and keep the blast radius and the abort condition explicit
  - Run one drill the system confirms and one it refutes, and read the refutation as the finding
  - Capture every outcome to evidence and assert the invariant on the record rather than on the live race
sources:
  - title: "Principles of Chaos Engineering"
    url: https://principlesofchaos.org/
  - title: "Site Reliability Engineering -- Testing for Reliability"
    url: https://sre.google/sre-book/testing-reliability/
resources:
  - title: "Chaos Engineering (Rosenthal and Jones, O'Reilly)"
    url: https://www.oreilly.com/library/view/chaos-engineering/9781492043850/
    kind: book
  - title: "Release It!, 2nd edition"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
    kind: book
---

The phrase "chaos engineering" is almost a practical joke on the field, because the one thing a good
chaos drill is not is chaotic. Killing a random process to see what happens is not an experiment; it
is a tantrum with a terminal. A chaos drill is a controlled experiment with the same shape as any
experiment in a lab notebook: you write down what you believe, you set up conditions that would prove
you wrong, you run it once, and you read the result honestly. The discipline is all in the setup, and
the whole point is to learn something you did not already know about a system you thought you
understood.

The loop has four parts, and skipping any one of them turns the drill back into a tantrum.

```mermaid
flowchart TB
  A["1. Define steady state<br/>a measurable output a user sees"] --> B["2. Hypothesize<br/>the steady state survives fault X"]
  B --> C["3. Inject one fault<br/>smallest blast radius, abort ready"]
  C --> D["4. Compare<br/>did the steady state hold?"]
  D -->|held| E["Hypothesis confirmed<br/>evidence of resilience"]
  D -->|broke| F["Hypothesis refuted<br/>a weakness you found on purpose"]
  E --> G["Widen the blast radius<br/>next drill"]
  F --> H["Fix it, then re-run<br/>the drill is the regression test"]
```

## Steady state is an output, not a feeling

The first and most-skipped step is to say, in advance and in numbers, what "working" means. This is
the **steady state**: a measurable property of the system's output that holds when things are normal.
The critical word is *output*. "CPU is under 60 percent" is not a steady state; it is an internal
number that can be perfectly healthy while every user request fails, and perfectly alarming while
every user is served. The steady state is the thing the user actually experiences -- a request
returns a correct answer, and it does so within some budget. If you cannot write it down as something
you could measure from outside the system, you do not yet have a hypothesis, you have a hunch.

Build the smallest possible system to drill: one service and one client on a network of their own.
All containers are `nicolaka/netshoot` with `--cap-add NET_ADMIN`, because the faults are applied
with `netsim`, and `netsim` shapes the link by installing `tc` and `iptables` rules inside the
containers on each side -- which the image carries and the capability allows.

```console runnable
$ docker network create drill
170c338f4e6e841d91ed400aa51403040a03f112ef9a18d3cf52c69a5d5f869a
$ docker run -d --name svc    --network drill --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
f0f6ecda5df75ee6eccd41c4e720038989495af63cd8e7b42fa994bf835c99ad
$ docker run -d --name client --network drill --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
5e9b86126a2b92d7480fae921bb2fc79788ea55e7a3bc51088ed2cda9897429c
```

The service answers a plain request. A tiny `socat` responder is enough to stand in for a real HTTP
backend:

```console runnable
$ docker exec -d svc sh -c 'printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\nsvc ok\n" > /tmp/resp; socat TCP-LISTEN:80,fork,reuseaddr SYSTEM:"cat /tmp/resp"'
```

Do not sleep and hope it is up. **Wait for readiness** with a bounded poll that gives up loudly, so a
responder that has not bound its socket yet is not mistaken for a failed one:

```console runnable
$ wait-for "docker exec client wget -q -T 2 -O- http://svc/" --timeout 30
```

Now write the steady state down as a measurement, and take a baseline so you know the normal reading
before you touch anything. Steady state for this system: *a request to `svc` returns `svc ok` within
one second.* The baseline confirms it:

```console runnable
$ docker exec client wget -q -T 1 -O- http://svc/
svc ok
$ docker exec client wget -q -T 1 -O- http://svc/ | grep -q "svc ok" && cap baseline ok=1 || cap baseline ok=0
```

## Drill one: a hypothesis the system confirms

The first drill injects a fault the system should shrug off, so you can see what a confirmed
hypothesis looks like. The fault is packet loss on the client-to-service link, and the hypothesis is
that TCP's own retransmission hides it from the user.

> **Hypothesis.** With 15 percent packet loss on the `client`-`svc` link, the steady state holds: a
> request still returns `svc ok` within the budget, because TCP retransmits the packets the network
> drops.

`netsim link` shapes the path between two named containers; here it drops roughly one packet in seven
in each direction. `netsim show` prints what is currently shaped:

```console runnable
$ netsim link client svc --loss 15
netsim: shaped client<->svc loss 15%
$ netsim show
== client ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 loss 15% seed 111828555181416094
== svc ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 loss 15% seed 2513006144996357746
```

Now try to *disprove* the hypothesis, which is the part people skip -- they inject the fault, see
green, and declare victory. The honest move is to fire several requests and look hard for a failure,
because a single lucky success proves nothing. Capture each outcome; the record is what you assert on.

```console runnable
$ i=1; while [ "$i" -le 5 ]; do \
    docker exec client wget -q -T 5 -O- http://svc/ | grep -q "svc ok" \
      && cap drill_loss ok=1 || cap drill_loss ok=0; \
    i=$((i+1)); done
```

Every request returned the right answer within the five-second budget. The loss was real -- each
request was a little slower as TCP noticed the gaps and resent -- but the *output* never changed, and
the output is the steady state. The hypothesis is confirmed: at 15 percent loss, this path is
resilient. Heal the link and the system is exactly as it was:

```console runnable
$ netsim heal client svc
netsim: healed client<->svc
$ assert-evidence drill_loss --where ok=1 --min 1 && echo CONFIRMED
assert-evidence ok: event=drill_loss where=ok=1 matches=5
CONFIRMED
```

A confirmed hypothesis is not a boring result. It is evidence -- evidence you can show a sceptic -- 
that a specific failure mode is handled. But a drill that only ever confirms is a drill whose faults
are too timid. The drills worth running are the ones that might hurt.

## Drill two: a hypothesis the system refutes

The second drill targets something you believe but have never checked: the client's timeout. Someone
set it to one second long ago, and everyone assumes it has comfortable headroom. A drill is how you
find out.

> **Hypothesis.** An 800 millisecond one-way delay on the link stays within the client's one-second
> timeout, so the steady state holds.

Eight hundred milliseconds each way is a round trip of 1.6 seconds -- which is already larger than the
one-second budget, though nobody did that arithmetic when they set the timeout. Inject the single
fault:

```console runnable
$ netsim link client svc --delay 800
netsim: shaped client<->svc delay 800ms
$ netsim show
== client ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 delay 800ms seed 8436109991722411209
== svc ==
qdisc prio 1: root refcnt 5 bands 3 priomap 1 2 2 2 1 2 0 0 1 1 1 1 1 1 1 1
qdisc netem 30: parent 1:3 limit 1000 delay 800ms seed 10711658917281291347
```

Probe it with the same one-second budget the real client uses, and capture what happens:

```console runnable
$ docker exec client wget -q -T 1 -O- http://svc/ | grep -q "svc ok" \
    && cap drill_delay ok=1 || cap drill_delay ok=0
wget: download timed out
```

The request did not return within the budget. The service is perfectly healthy -- it would answer in
a few milliseconds on an intact link -- but the round trip across the shaped path exceeds the timeout,
so from the user's side the request failed. The steady state broke. **The hypothesis is refuted**,
and that is the most useful thing the drill could have told you: the one-second timeout has no
headroom for ordinary network latency, and the day a real path slows to 800 milliseconds -- a
congested switch, a cross-region hop, a noisy neighbour -- every request will fail exactly like this
one, except in production and without warning.

```console runnable
$ netsim heal client svc
netsim: healed client<->svc
$ assert-evidence drill_delay --where ok=0 --min 1 && echo REFUTED
assert-evidence ok: event=drill_delay where=ok=0 matches=1
REFUTED
```

The refutation is not a failure of the drill; it is the drill succeeding. You went looking for a
weakness and you found one, in a controlled window, with nobody watching but you. The fix -- a timeout
sized from measured latency with headroom, which an earlier part of this course builds -- now has a
test that proves it: re-run this exact drill after the fix and the hypothesis should flip to
confirmed. A chaos drill that found a bug becomes the regression test that it stays fixed.

## Blast radius and the abort condition

Two disciplines separate a drill from an outage you caused yourself, and both are about limiting
damage.

The **blast radius** is how much of the system a drill can affect. Here it is one link between two
throwaway containers, which is as small as it gets. In a real system you start just as small: one
instance out of many, one availability zone, one percent of traffic shadowed to a canary. You widen
the radius only after the narrow drill confirms, because a hypothesis that holds for one instance may
not hold for half the fleet, and you want to learn that on the second instance, not the five
hundredth.

The **abort condition** is the tripwire that ends the drill early. Before you inject anything, you
decide the signal that means *stop now* -- real user error rate crossing a line, a dependency you did
not mean to touch going red -- and you make stopping a single command: `netsim heal`, or in
production, pull the fault and route around it. A drill you cannot abort instantly is not a drill, it
is a gamble, and the whole ethic of chaos engineering is that you never gamble with something you
cannot immediately take back.

```mermaid
stateDiagram-v2
  [*] --> SteadyState
  SteadyState --> FaultInjected: inject one fault
  FaultInjected --> Observing: watch the output
  Observing --> Confirmed: steady state held
  Observing --> Refuted: steady state broke
  Observing --> Aborted: abort condition tripped
  Confirmed --> SteadyState: heal, widen radius
  Refuted --> SteadyState: heal, fix, re-run
  Aborted --> SteadyState: heal immediately
  SteadyState --> [*]
```

## Assert on the capture, not on the race

Each outcome above went to `/tmp/evidence.jsonl` through `cap`, and every verdict was an
`assert-evidence` over that record, for the reason the whole course is built on: a fault is transient
and timing-dependent, so whether a given request fails *right now* depends on the exact instant it
runs relative to the shaped link. A check that observed the drill live would be racing the network and
would pass or fail at random. So you capture the transient moment as a stable line -- this request saw
`ok=0`, that one saw `ok=1` -- and you assert an invariant over the record that does not move. The
practice task runs a complete one-fault drill and asserts both halves of its finding against the
evidence.

```task
id: cd-run-a-drill
title: "Run a one-fault drill with a stated hypothesis"
goal: |
  The setup has built a network `drill` with a healthy service `svc` and a `client`, both reachable,
  both `nicolaka/netshoot` with `--cap-add NET_ADMIN`. The client's timeout is one second, and the
  steady state is: a request to `svc` returns `svc ok` within that second.

  Run a chaos drill on this hypothesis: "an 800ms one-way delay on the client-svc link stays within
  the one-second timeout, so the steady state holds."

  1. Inject the single fault with `netsim link client svc --delay 800`.
  2. Probe `http://svc/` from the client with a one-second timeout. Capture the outcome as event
     `drill` with `ok=1` if it returned `svc ok` within the second and `ok=0` if it did not.
  3. Heal the link with `netsim heal client svc`.

  The round trip is 1.6 seconds against a one-second budget, so the hypothesis is refuted -- the
  finding is that the timeout has no headroom. The outcome is transient, so record it with `cap` and
  let the checks assert over the evidence.
folder: /home/learner/lab/chaos/drill
setup: |
  mkdir -p /home/learner/lab/chaos/drill
  : > /tmp/evidence.jsonl
  docker rm -f svc client >/dev/null 2>&1
  docker network rm drill >/dev/null 2>&1
  netsim reset >/dev/null 2>&1 || true
  docker network create drill >/dev/null
  docker run -d --name svc    --network drill --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker run -d --name client --network drill --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker exec -d svc sh -c 'printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\nsvc ok\n" > /tmp/resp; socat TCP-LISTEN:80,fork,reuseaddr SYSTEM:"cat /tmp/resp"'
  wait-for "docker exec client wget -q -T 2 -O- http://svc/" --timeout 30
hints:
  - "`netsim link client svc --delay 800` adds 800ms each way; `netsim show` prints what is shaped."
  - "`docker exec client wget -q -T 1 -O- http://svc/ | grep -q 'svc ok' && cap drill ok=1 || cap drill ok=0` records whichever happened within the one-second budget."
  - "The refutation is the finding: the delayed round trip of 1.6s exceeds the one-second timeout, so `ok=0`."
  - "Heal with `netsim heal client svc` at the end so the service is reachable for the final check."
checks:
  - name: "the drill captured a budget violation -- the hypothesis is refuted"
    run: assert-evidence drill --where ok=0 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "svc itself was never down -- it serves again once healed"
    run: docker exec client wget -q -T 3 -O- http://svc/
    expect: svc ok
    within: 15
solution: |
  netsim link client svc --delay 800
  docker exec client wget -q -T 1 -O- http://svc/ | grep -q "svc ok" && cap drill ok=1 || cap drill ok=0
  netsim heal client svc
```

```console runnable
$ docker rm -f svc client
svc
client
$ docker network rm drill
drill
$ netsim reset
netsim: reset
```

A chaos drill is the scientific method aimed at a running system. You define the steady state as an
output a user can see, you state a hypothesis specific enough to be wrong, you inject one fault with
the blast radius turned down and the abort ready, and you read the result off captured evidence rather
than off a live race. A confirmed hypothesis is proof a failure mode is handled; a refuted one is a
weakness found on your terms instead of the incident's. The next lesson takes the same loop and asks a
harder question: what happens when the faults are not one at a time.

```quiz
id: cd-steady-state
question: "Which of these is a sound definition of steady state for a chaos drill?"
options:
  - text: "A request returns a correct answer within one second -- a measurable output the user experiences"
    correct: true
  - text: "CPU utilization stays under 60 percent across the fleet"
    correct: false
  - text: "No alerts are firing in the monitoring system"
    correct: false
  - text: "The service process is running and its health check returns 200"
    correct: false
explain: "Steady state must be a property of the system's output that a user actually experiences, stated so you could measure it from outside. CPU, alerts, and a shallow health check are all internal signals that can be green while every real request fails, and red while every request succeeds -- the gray-failure lesson showed exactly that gap. If you cannot write the steady state as an external measurement, you have a hunch, not a hypothesis, and the drill has nothing to confirm or refute."
```

```quiz
id: cd-refuted
question: "A drill's hypothesis is refuted: the steady state broke when the single fault was injected. What is the right reading?"
options:
  - text: "The drill succeeded -- it found a real weakness in a controlled window, which is exactly what a drill is for, and the drill now becomes the regression test for the fix"
    correct: true
  - text: "The drill failed and should be discarded, since a good system confirms every hypothesis"
    correct: false
  - text: "The fault was too aggressive and should be softened until the hypothesis confirms"
    correct: false
  - text: "Nothing -- a refuted hypothesis means the measurement was wrong"
    correct: false
explain: "A refutation is the valuable result. You went looking for a weakness and found one on your own terms, with the blast radius small and the abort ready, instead of discovering it during an incident. Softening the fault until it confirms is how you fool yourself. The honest move is to fix the weakness and re-run the identical drill -- the hypothesis should flip to confirmed, and that drill is now a test that it stays fixed."
```

```quiz
id: cd-blast-radius
question: "Why does a chaos drill start with the smallest possible blast radius -- one instance, one link, one percent of traffic -- and widen only after it confirms?"
options:
  - text: "A hypothesis that holds for one instance may not hold for the whole fleet, and you want to learn that on the second instance, not the five hundredth, while the damage is still tiny and reversible"
    correct: true
  - text: "A small blast radius makes the drill run faster"
    correct: false
  - text: "Small drills do not need an abort condition"
    correct: false
  - text: "Widening the radius is unnecessary because one instance represents the whole system exactly"
    correct: false
  - text: "A narrow drill cannot refute a hypothesis, only confirm it"
    correct: false
explain: "The point of a small blast radius is to bound the cost of being wrong. You inject into one instance because if your hypothesis is mistaken, one instance is all you lose, and you learn the lesson cheaply before scaling the drill up. Every real drill also carries an abort condition regardless of size -- a tripwire that ends it instantly -- because the ethic of chaos engineering is that you never run an experiment you cannot immediately take back."
```

```quiz
id: cd-capture
question: "Why does the drill capture each probe's outcome with `cap` and assert with `assert-evidence`, rather than having a check run the request itself and grade the result live?"
options:
  - text: "The fault is transient, so whether a given request fails depends on the exact instant it runs relative to the shaped link; capturing each outcome makes a stable record to assert an invariant against, instead of racing the network"
    correct: true
  - text: "assert-evidence applies the netsim fault automatically, which the check needs"
    correct: false
  - text: "Checks are forbidden from running docker or netsim commands"
    correct: false
  - text: "cap is faster than running a real request, so it saves time in grading"
    correct: false
explain: "Shaped-network faults are timing-dependent: a request might slip through between dropped packets or fail depending on the instant it runs. A live check grading that directly would pass or fail at random. The evidence contract splits the two concerns -- capture the transient moment as one JSON line in /tmp/evidence.jsonl while it happens, then assert a stable invariant over the record, which does not move. Every chaos lab in the course is built on that split."
```
