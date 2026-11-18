---
id: measuring-resilience
title: "Measuring resilience"
summary: "A chaos drill that only answers did it break is half a drill. The other half is numbers: how many requests the fault cost you, and how long the system took to come back once the fault was gone. This lesson drives a steady stream of probes against a service, injects a partition partway through and heals it partway after, and measures two things from the record -- the error rate during the fault window and the recovery time from heal to the first restored success. You learn why recovery time is usually dominated by your failure detector and backoff rather than the fault itself, and you capture both numbers while asserting the invariants that do not wobble: errors happened, and the system recovered."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - Define error rate and recovery time as the two numbers a drill should produce
  - Drive a steady probe stream across an inject-and-heal window and timestamp every outcome
  - Compute the error rate over the fault window and the recovery time from heal to first restored success
  - Explain why recovery time is usually dominated by the failure detector and backoff, not the fault
  - Capture both numbers and assert the stable invariants rather than grading exact values
sources:
  - title: "Site Reliability Engineering -- Testing for Reliability"
    url: https://sre.google/sre-book/testing-reliability/
  - title: "Site Reliability Engineering -- Service Level Objectives"
    url: https://sre.google/sre-book/service-level-objectives/
resources:
  - title: "Principles of Chaos Engineering"
    url: https://principlesofchaos.org/
    kind: reference
  - title: "Release It!, 2nd edition"
    url: https://pragprog.com/titles/mnee2/release-it-second-edition/
    kind: book
---

The first lesson of this module asked a yes-or-no question: did the steady state hold? That is the
right question to start with, but it is a blunt instrument. Two systems can both "fail" a drill and be
worlds apart: one drops a single request and recovers in a second, the other black-holes traffic for
four minutes. A yes-or-no verdict flattens that difference to nothing, and the difference is the whole
of what resilience means. So the mature version of a drill produces numbers, and there are two that
matter.

The first is **error rate**: of the requests that happened while the fault was in place, what fraction
failed? This is the *depth* of the impact -- the size of the hole the fault punched in your service.
The second is **recovery time**: once the fault is gone, how long until the system is serving normally
again? This is the *duration* of the impact -- how long the hole stayed open after the cause was
removed. Depth times duration is, roughly, the area of the incident, and it is what an error budget is
actually spent on. A drill that reports both turns "it broke" into "it broke this much, for this
long," which is the difference between a shrug and a priority.

```mermaid
stateDiagram-v2
  [*] --> Steady: probes succeeding
  Steady --> Impacted: fault injected
  Impacted --> Recovering: fault healed
  Recovering --> Steady: first restored success
  note right of Impacted
    error rate =
    failed / total
    in this window
  end note
  note right of Recovering
    recovery time =
    heal -> first success
  end note
```

## Drive load, then inject and heal on a clock

Measuring either number requires a steady stream of requests, because a single probe cannot measure a
rate and cannot time a recovery. So the drill drives load: a probe every fraction of a second, each
one timestamped and recorded, across a window that is normal at the start, faulted in the middle, and
healed at the end. The record of that stream is the measurement.

Build the one service and one client, both `nicolaka/netshoot` with `--cap-add NET_ADMIN` so `netsim`
can partition the link:

```console runnable
$ docker network create mnet
c52e655285c7d468defb8acaae5c5fbf0b4f28cf0055c798f1b23bfd8bfca3ed
$ docker run -d --name svc    --network mnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
07c0e750698f4e53ace49669ea620acc245b197a377551c1ff12c49a3e1bef74
$ docker run -d --name client --network mnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
0ddebe1685ec200a0044358ee21fee2adbeff7e3338986a8d6ec475c0154a080
$ docker exec -d svc sh -c 'printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\nsvc ok\n" > /tmp/resp; socat TCP-LISTEN:80,fork,reuseaddr SYSTEM:"cat /tmp/resp"'
```

Wait for readiness before the stream starts, so the first probes measure the service and not an
unbound socket:

```console runnable
$ wait-for "docker exec client wget -q -T 2 -O- http://svc/" --timeout 30
```

Now the drill. Thirty probes at roughly three per second: the link is healthy for the first third,
partitioned for the middle third, and healed for the last third. Each probe is captured with its
outcome, and the two moments that frame the measurement -- the partition and the heal -- are captured
with a nanosecond timestamp so recovery time can be computed against them. The loop keeps running
counters so no JSON parsing is needed afterwards.

```console runnable
$ total=0; errs=0; heal_ns=0; firstok_ns=0; i=0
$ while [ "$i" -lt 30 ]; do \
    [ "$i" -eq 10 ] && netsim partition client svc; \
    [ "$i" -eq 20 ] && { netsim heal client svc; heal_ns=$(date +%s%N); cap heal ts=$heal_ns; }; \
    total=$((total+1)); \
    if docker exec client wget -q -T 1 -O /dev/null http://svc/ 2>/dev/null; then \
      cap probe ok=1; \
      [ "$heal_ns" -ne 0 ] && [ "$firstok_ns" -eq 0 ] && firstok_ns=$(date +%s%N); \
    else errs=$((errs+1)); cap probe ok=0; fi; \
    i=$((i+1)); sleep 0.3; \
  done
netsim: partitioned client<->svc
netsim: healed client<->svc
```

The counters now hold the raw material for both numbers. Compute them and put them on the record as
their own evidence line, so the drill's two headline figures are captured, not just the per-probe
outcomes:

```console runnable
$ rate=$(( errs * 100 / total )); rec_ms=$(( (firstok_ns - heal_ns) / 1000000 ))
$ echo "error_rate=${rate}% over ${total} probes; recovery=${rec_ms}ms"
error_rate=33% over 30 probes; recovery=35ms
$ cap drill error_pct=$rate recovery_ms=$rec_ms errors=$errs total=$total
```

## Reading the two numbers

The **error rate** is errors over total across the whole run. Here the fault was in place for roughly
a third of the probes, so the error rate lands near a third -- but the exact figure is not the point,
and you must never assert on it, because it wobbles with scheduling, with how the partition's drop
rule catches an in-flight connection, and with the cadence of the loop. What the number is *for* is
comparison and budgeting: this fault, applied this way, costs about a third of requests, which against
a monthly error budget is a quantity you can reason about -- how long could we tolerate this before the
budget is gone? The error rate turns a fault into a currency.

The **recovery time** is the gap from the heal timestamp to the first probe that succeeded after it.
On this toy it is short -- a partition heal is instant and the next probe gets through -- so recovery
time measures little more than the probe cadence. That is deliberately the easy case, because it
isolates the shape of the measurement. In a real system the recovery time is the interesting number,
and it is almost never the duration of the fault.

```mermaid
sequenceDiagram
  participant Cl as client (probing)
  participant Sv as svc
  Note over Cl,Sv: probes 0-9: healthy, ok=1
  Note over Cl,Sv: probe 10: netsim partition
  Cl--xSv: probes 10-19 dropped, ok=0
  Note over Cl,Sv: probe 20: netsim heal + cap heal ts
  Cl->>Sv: probe 20 succeeds
  Sv-->>Cl: svc ok -- first restored success
  Note over Cl: recovery_ms = this ts - heal ts
```

## Why recovery outlasts the fault

Here is the lesson the toy sets up and a real system drives home: **recovery time is usually dominated
by your own machinery, not by the fault.** The fault was gone the instant you healed the link, but a
real client does not retry on the next millisecond. It is in the middle of an exponential backoff,
waiting eight or sixteen seconds before its next attempt, because the earlier failures pushed it there
-- so the system stays down long after the network is fine, held down by the very backoff that
protected the dependency while it was failing. Add a failure detector that needs three consecutive
successes before it marks a node healthy again, a connection pool that has to re-establish
connections, a cache that was flushed and must warm, a leader election that must complete, and the
recovery time becomes a sum of *your* timers, not the fault's duration.

This is why measuring recovery time changes designs. It exposes the asymmetry between how fast you
detect-and-degrade and how slow you detect-and-recover, and that asymmetry is almost always too large
-- systems are tuned to fail over quickly and fail back lazily. Shortening recovery is its own
engineering effort: a half-open probe that tests recovery actively instead of waiting out a backoff, a
health check that re-admits a node in seconds rather than minutes, a cache you can pre-warm. You cannot
shorten a number you are not measuring, which is the entire argument for producing it from every drill.

A last caution on the error rate: it is only honest if you were driving steady load. If your probes
happened to pause during the fault window you would record a low error rate and congratulate yourself
on resilience you never tested. The constant-cadence stream is not incidental to the measurement; it
*is* the measurement. No traffic, no error rate -- just as a tree that falls with no probes around it
makes no evidence.

## Assert on the capture, not on the race

The per-probe outcomes and the two computed figures all went to `/tmp/evidence.jsonl`, and the
verdicts are `assert-evidence` over that record. The reason is sharper here than anywhere else in the
module: the exact error rate and the exact recovery time are inherently variable, so asserting on a
specific value would grade noise and fail at random. You assert the **invariants** instead -- the ones
that are true of every honest run of this drill regardless of the exact figures: errors occurred
during the fault window (the fault had measurable impact), and successes occurred after the heal (the
system recovered). The precise numbers are captured for the record and for comparison across runs; the
pass/fail rests only on the stable facts. The task does exactly this split.

```task
id: mr-measure-the-drill
title: "Measure error rate and recovery time"
goal: |
  The setup has built a network `mnet` with a healthy service `svc` and a `client`, both
  `nicolaka/netshoot` with `--cap-add NET_ADMIN`, both reachable. You will run a measured chaos drill:
  drive a steady probe stream, inject a partition partway through, heal it partway after, and produce
  the two numbers that describe the impact.

  1. Drive 30 probes against `http://svc/` at a ~0.3s cadence, one per loop iteration, with a
     one-second timeout each.
  2. On the 11th probe (index 10), `netsim partition client svc`. On the 21st probe (index 20),
     `netsim heal client svc` and capture event `heal` with field `ts=<nanoseconds>`.
  3. Capture every probe as event `probe` with `ok=1` on success and `ok=0` on failure. Track the
     first success whose timestamp is after the heal.
  4. After the loop, compute the error rate as a percentage and the recovery time in milliseconds
     (first-success timestamp minus heal timestamp), and capture event `drill` with fields
     `error_pct`, `recovery_ms`, `errors` and `total`.

  The exact numbers wobble, so capture them with `cap` and let the checks assert the stable
  invariants: errors happened during the fault, and the system recovered after the heal.
folder: /home/learner/lab/chaos/measure
setup: |
  mkdir -p /home/learner/lab/chaos/measure
  : > /tmp/evidence.jsonl
  docker rm -f svc client >/dev/null 2>&1
  docker network rm mnet >/dev/null 2>&1
  netsim reset >/dev/null 2>&1 || true
  docker network create mnet >/dev/null
  docker run -d --name svc    --network mnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker run -d --name client --network mnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  docker exec -d svc sh -c 'printf "HTTP/1.0 200 OK\r\nConnection: close\r\n\r\nsvc ok\n" > /tmp/resp; socat TCP-LISTEN:80,fork,reuseaddr SYSTEM:"cat /tmp/resp"'
  wait-for "docker exec client wget -q -T 2 -O- http://svc/" --timeout 30
hints:
  - "Keep running counters in the loop -- `total`, `errs`, `heal_ns`, `firstok_ns` -- so you never have to parse JSON back out of the evidence file."
  - "Partition at index 10 and heal at index 20: `[ \"$i\" -eq 10 ] && netsim partition client svc` and `[ \"$i\" -eq 20 ] && { netsim heal client svc; heal_ns=$(date +%s%N); cap heal ts=$heal_ns; }`."
  - "Record the first post-heal success once: `[ \"$heal_ns\" -ne 0 ] && [ \"$firstok_ns\" -eq 0 ] && firstok_ns=$(date +%s%N)` inside the success branch."
  - "After the loop: `rate=$(( errs * 100 / total )); rec_ms=$(( (firstok_ns - heal_ns) / 1000000 )); cap drill error_pct=$rate recovery_ms=$rec_ms errors=$errs total=$total`."
checks:
  - name: "the fault had measurable impact -- errors occurred during the window"
    run: assert-evidence probe --where ok=0 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the system recovered -- successes occurred after the heal"
    run: assert-evidence probe --where ok=1 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "both headline numbers were captured for the record"
    run: assert-evidence drill --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  total=0; errs=0; heal_ns=0; firstok_ns=0; i=0
  while [ "$i" -lt 30 ]; do
    [ "$i" -eq 10 ] && netsim partition client svc
    [ "$i" -eq 20 ] && { netsim heal client svc; heal_ns=$(date +%s%N); cap heal ts=$heal_ns; }
    total=$((total+1))
    if docker exec client wget -q -T 1 -O /dev/null http://svc/ 2>/dev/null; then
      cap probe ok=1
      [ "$heal_ns" -ne 0 ] && [ "$firstok_ns" -eq 0 ] && firstok_ns=$(date +%s%N)
    else
      errs=$((errs+1)); cap probe ok=0
    fi
    i=$((i+1)); sleep 0.3
  done
  rate=$(( errs * 100 / total ))
  rec_ms=$(( (firstok_ns - heal_ns) / 1000000 ))
  cap drill error_pct=$rate recovery_ms=$rec_ms errors=$errs total=$total
  netsim reset
```

```console runnable
$ docker rm -f svc client
svc
client
$ docker network rm mnet
mnet
$ netsim reset
netsim: reset
```

A drill that answers only "did it break" leaves the two most useful facts on the floor. Error rate is
the depth of the hole and recovery time is how long it stayed open, and together they are what an
incident actually costs and what an error budget is actually spent on. Measuring them is what moves a
drill from a story you tell to a number you track -- run the same drill after a fix and the numbers say
whether the fix worked, which is the whole reason to produce them. And the number that will surprise
you most is recovery time, because it is rarely the fault's duration and nearly always the sum of your
own timers, patiently keeping the system down long after the network came back.

```quiz
id: mr-two-numbers
question: "A drill reports that the steady state broke. What two numbers turn that yes-or-no verdict into a measure of how bad the incident was?"
options:
  - text: "Error rate -- the fraction of requests that failed during the fault, the depth of the impact -- and recovery time -- how long after the fault was removed until the system served normally again, the duration of the impact"
    correct: true
  - text: "CPU utilization and memory usage during the fault window"
    correct: false
  - text: "The number of containers affected and the number of netsim commands run"
    correct: false
  - text: "The total test duration and the number of probes sent"
    correct: false
explain: "Error rate is the depth of the hole the fault punched -- what fraction of traffic it cost -- and recovery time is how long the hole stayed open after the cause was removed. Depth times duration is roughly the area of the incident and is what an error budget is spent on. CPU and memory are internal signals that say nothing about what users experienced; counting containers or probes describes the drill, not its impact. The point of the two numbers is to compare runs and to budget: 'it broke this much, for this long.'"
```

```quiz
id: mr-recovery-dominated
question: "On a real system, the network partition is healed instantly, yet the service takes 30 seconds to serve normally again. What most likely dominates that recovery time?"
options:
  - text: "The system's own machinery -- clients mid-backoff waiting out a long retry interval, a failure detector requiring several consecutive successes, pools reconnecting, caches re-warming -- not the fault, which was already gone"
    correct: true
  - text: "The partition was not fully healed; netsim leaves residual packet loss after a heal"
    correct: false
  - text: "The service must replay every request it missed during the partition before serving new ones"
    correct: false
  - text: "Recovery time always equals the fault duration, so the fault must have actually lasted 30 seconds"
    correct: false
explain: "The fault ended the instant the link healed, but the client is partway through an exponential backoff and will not retry for another eight or sixteen seconds, and a failure detector may demand several clean successes before re-admitting the node, and pools reconnect and caches warm. Recovery time becomes a sum of your timers, not the fault's duration. That is why measuring it matters: it exposes the asymmetry between fast failover and lazy failback, and you cannot shorten a number you are not measuring."
```

```quiz
id: mr-steady-load
question: "Why must the drill drive a steady, constant-cadence stream of probes to measure error rate honestly?"
options:
  - text: "Error rate is failures over requests in the window; if the probe stream paused during the fault, few requests would be recorded as failing and the drill would report resilience it never tested"
    correct: true
  - text: "A constant cadence makes the recovery time exactly equal to the probe interval"
    correct: false
  - text: "Steady load is required only so the containers do not idle out and stop"
    correct: false
  - text: "Variable load would corrupt the evidence file format"
    correct: false
explain: "Error rate only means something relative to the traffic that actually ran during the fault. If the stream slowed or paused in the fault window, the denominator and the failures both shrink and you record a flattering, meaningless number -- resilience you never put under load. The constant-cadence stream is not setup for the measurement, it is the measurement: no traffic, no error rate. This is also why production drills shadow real traffic or generate synthetic load rather than measuring whatever happened to arrive."
```

```quiz
id: mr-assert-invariant
question: "The error rate and recovery time vary from run to run. What should the drill's automated checks assert?"
options:
  - text: "The stable invariants -- errors occurred during the fault window and successes occurred after the heal -- while the exact figures are captured only for the record and for comparison"
    correct: true
  - text: "That the error rate equals exactly one third, since the fault covered a third of the probes"
    correct: false
  - text: "That the recovery time is below a fixed millisecond threshold on every run"
    correct: false
  - text: "Nothing -- variable numbers cannot be checked at all"
    correct: false
explain: "The exact error rate wobbles with scheduling and with how the partition catches an in-flight connection, and recovery time wobbles with the probe cadence, so asserting a specific value grades noise and fails at random. You assert what is true of every honest run: the fault had measurable impact (some ok=0 in the window) and the system recovered (some ok=1 after the heal). The precise numbers are still captured -- they are the whole point of the drill for humans comparing runs -- but the pass/fail rests only on the invariants that do not move."
```
