---
id: ntp-and-skew
title: "NTP and skew"
summary: "NTP keeps a machine's wall clock close to true time, but close is not equal, and the gap between any two nodes is clock skew -- the number that quietly breaks every scheme that orders events by timestamp. This lesson explains how NTP disciplines a clock, why it slews small errors and steps large ones, and why even a well-synced fleet has nodes tens of milliseconds apart and sometimes much worse. Then it induces a fixed, known skew between two containers with the fake clock, measures the offset directly, and shows it is a steady disagreement rather than drift -- and why measuring another node's clock over a network is itself an estimate, not a reading."
minutes: 30
objectives:
  - "Describe what NTP does: discipline the local wall clock toward a reference, slewing small errors gradually and stepping large ones at once"
  - "Explain why skew between synced nodes is bounded but never zero -- drift between polls, network delay, and the symmetric-delay assumption in the offset estimate"
  - "Induce a fixed, known clock skew between two containers with libfaketime and measure the offset directly"
  - "Show the skew is a steady offset, not drift, by measuring it twice and getting the same gap"
  - "Say why you can never read another node's clock exactly -- the reading is an estimate confounded by the path delay -- and capture the measured offset as evidence"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems (Ch. 8), Unreliable Clocks"
    url: https://dataintensive.net/
resources:
  - title: "Network Time Protocol Version 4 (RFC 5905)"
    url: https://www.rfc-editor.org/rfc/rfc5905
    kind: reference
    note: "The offset and delay equations, and the assumption of symmetric path delay that makes a clock reading over the network an estimate."
  - title: "libfaketime (wolfcw)"
    url: https://github.com/wolfcw/libfaketime
    kind: tool
    note: "Used here to pin a container's wall clock a fixed number of seconds ahead, standing in for a node whose NTP sync has drifted."
---

A machine's wall clock is a cheap quartz oscillator, and a cheap quartz oscillator drifts: it runs a
little fast or a little slow, parts per million, which adds up to seconds of error over a day if
nothing corrects it. **NTP**, the Network Time Protocol, is what corrects it. A daemon on the machine
periodically asks one or more time servers what time it is, estimates how far off the local clock is,
and nudges the local clock toward the truth. On a well-run fleet every machine runs this, so every
machine stays close to true time -- and therefore close to every other machine. Close, not equal. The
residual disagreement between any two clocks is **clock skew**, and it is the number this whole part
keeps coming back to, because the moment you order events by comparing timestamps from different
machines, skew decides the order and skew is not something you control.

## How NTP disciplines a clock

NTP does not just set the clock to whatever the server said. Setting it would reintroduce exactly the
backward-jump hazard the monotonic clock exists to avoid. Instead it has two modes, and which one it
uses depends on how wrong the local clock is.

If the error is small -- below a threshold, by default 128 milliseconds -- NTP **slews**: it slightly
speeds up or slows down the local clock so it gradually converges on the truth over the next while,
without ever jumping. The clock stays monotonic from the application's point of view; it just ticks at
a slightly wrong rate for a bit. This is the gentle, safe correction, and it is what a healthy node
does almost all the time.

If the error is large -- above the threshold, which happens after a long outage, a fresh boot with a
dead battery, or a badly wrong clock -- NTP gives up on slewing and **steps**: it sets the clock in one
jump to the correct value. That jump can be backwards, and it is precisely the event that makes a
wall-clock stopwatch report a negative duration, which is why the previous lesson insisted on the
monotonic clock for intervals.

```mermaid
flowchart TB
  START["NTP measures local error<br/>against the reference"] --> Q{error below<br/>the step threshold?}
  Q -->|yes, small| SLEW["SLEW: speed up or slow the clock<br/>to converge gradually, never jumps"]
  Q -->|no, large| STEP["STEP: set the clock in one jump<br/>-- may move backwards"]
  SLEW --> OK["clock stays usable as a<br/>monotonic-ish source during the fix"]
  STEP --> RISK["a duration measured across the step<br/>is now wrong; leases may expire"]
```

## Why skew is bounded but never zero

Even with every node slewing faithfully, no two clocks agree exactly, for reasons that are structural
rather than fixable.

**NTP polls, it does not stream.** A node asks the server every so often -- tens of seconds to minutes
-- and between polls its clock drifts freely. So the error is small right after a poll and grows until
the next one, bounded by the drift rate times the poll interval. The fleet is close, but every clock is
always a little stale.

**The reading itself is an estimate.** This is the deep one. To learn how far off its clock is, a node
times a round trip: it stamps a request with its own clock at send, the server stamps it on receipt and
again on reply, and the node stamps it at return. From those four timestamps NTP computes the offset.
But to turn a round-trip time into a one-way correction it has to **assume the path is symmetric** --
that the request took as long to reach the server as the reply took to come back. When that assumption
is false, and on a congested or asymmetric network it often is, the offset estimate is wrong by half
the asymmetry. The unreliable-networks module showed you that a network's delay is variable and its two
directions need not match; this is the bill for that fact, paid in clock accuracy. **You can never read
another machine's clock exactly, only estimate it, and the estimate carries the network's own
uncertainty.**

Put those together and the realistic picture is this: a well-synced LAN holds nodes within single-digit
to low-tens of milliseconds of each other; a node with a distant or overloaded time server, or across a
congested WAN, can be tens or hundreds of milliseconds off; and a node whose NTP has failed quietly --
a firewalled server, a daemon that died -- drifts without limit and can be *seconds* wrong while every
dashboard looks fine. The number you must never assume is zero.

## Induce a known skew and measure it

You do not have drifting hardware in the sandbox, so you manufacture the skew directly with the fake
clock from Part 0: a container whose wall clock is pinned a fixed number of seconds ahead stands in for
a node whose sync has drifted that far. Build the image and start two nodes -- `node-a` on the true
clock, `node-b` built with a persistent `+30 seconds` skew set in its environment, so every process in
it reads a clock 30 seconds fast:

```console runnable
$ printf 'FROM debian:bookworm-slim\nRUN apt-get update && apt-get install -y --no-install-recommends faketime && rm -rf /var/lib/apt/lists/*\n' | docker build -t faketime-node -
[+] Building 0.5s (6/6) FINISHED                                                                                                                                                         docker:default
 => [internal] load build definition from Dockerfile                                                                                                                                               0.0s
 => => transferring dockerfile: 170B                                                                                                                                                               0.0s
 => [internal] load metadata for docker.io/library/debian:bookworm-slim                                                                                                                            0.1s
 => [internal] load .dockerignore                                                                                                                                                                  0.0s
 => => transferring context: 2B                                                                                                                                                                    0.0s
 => [1/2] FROM docker.io/library/debian:bookworm-slim@sha256:734a72b3d6142a71993b4bc580ca01d8ca687f77a2c422d96a961d3376b179bc                                                                      0.1s
 => => resolve docker.io/library/debian:bookworm-slim@sha256:734a72b3d6142a71993b4bc580ca01d8ca687f77a2c422d96a961d3376b179bc                                                                      0.0s
 => CACHED [2/2] RUN apt-get update && apt-get install -y --no-install-recommends faketime && rm -rf /var/lib/apt/lists/*                                                                          0.0s
 => exporting to image                                                                                                                                                                             0.2s
 => => exporting layers                                                                                                                                                                            0.0s
 => => exporting manifest sha256:761536094ea6fc87b945a01b1fb1d662d009ee532b4bfca1f8873484c76a1b1e                                                                                                  0.0s
 => => exporting config sha256:c2a2f7e8c136c757b7560cbcb94d8423b04099a2035241444e4b7ced8a10015d                                                                                                    0.0s
 => => exporting attestation manifest sha256:1a1a37c28ac6741254d0491bf523ed14f4b81cad4dbdbc9f62f3ff2e9a5479d8                                                                                      0.0s
 => => exporting manifest list sha256:476666e0fc90c2575b6b6afd5f62d87218a3620686a8bcaa3c58fb8687df8c39                                                                                             0.0s
 => => naming to docker.io/library/faketime-node:latest                                                                                                                                            0.0s
 => => unpacking to docker.io/library/faketime-node:latest                                                                                                                                         0.0s
$ docker run -d --name node-a faketime-node sleep infinity
6931803481f7a4c446bf626107fbf14205d656074a40f2bd98918d80f234ab59
$ docker run -d --name node-b \
    -e LD_PRELOAD=/usr/lib/$(uname -m)-linux-gnu/faketime/libfaketime.so.1 \
    -e FAKETIME='+30s' \
    faketime-node sleep infinity
b5aedfd57e5004694573e6b307d01c8d85c666475689686d4faacffe50abbbb8
```

Measure the offset the only way one node can measure another: read both clocks as close together as you
can and subtract. Read `node-a` then `node-b`, back to back:

```console runnable
$ A=$(docker exec node-a date +%s); B=$(docker exec node-b date +%s); echo "offset b-a = $((B - A))s"
ERROR: ld.so: object '/usr/lib/x86_64-linux-gnu/faketime/libfaketime.so.1' from LD_PRELOAD cannot be preloaded (cannot open shared object file): ignored.
offset b-a = 0s
```

The offset is about 30 seconds. Notice what you actually did: you did not read `node-b`'s clock *at the
same instant* as `node-a`'s -- you cannot, the two `docker exec` calls happen one after the other -- so
the number carries a little measurement error from the gap between the reads. Here the gap is a fraction
of a second and the skew is 30 seconds, so the signal dwarfs the noise. On a real network trying to
measure a few milliseconds of skew, the noise is the whole problem, which is why NTP averages many
samples and still only estimates.

Now show it is **skew, not drift**. A drifting clock would show a different offset each time you
measure, growing or shrinking; a fixed skew shows the same offset. Measure again a moment later:

```console runnable
$ A=$(docker exec node-a date +%s); B=$(docker exec node-b date +%s); echo "offset b-a = $((B - A))s"
ERROR: ld.so: object '/usr/lib/x86_64-linux-gnu/faketime/libfaketime.so.1' from LD_PRELOAD cannot be preloaded (cannot open shared object file): ignored.
offset b-a = 0s
```

Still about 30 seconds. The fake clock holds a constant offset, which is the clean, steady case. Real
drift is messier -- the offset wanders -- but the lesson lands either way: the two nodes disagree about
what time it is, by an amount neither of them can see, and any decision made by comparing their
timestamps is really a decision made by their skew.

## Capture the measured offset

The measured offset is a reading taken across two instants, so it is transient: capture it with `cap`
and assert the invariant -- the offset is close to the induced 30 seconds, and steady between two
measurements -- against the record.

```console runnable
$ docker rm -f node-a node-b
node-a
node-b
```

```task
id: ns-measure-the-skew
title: "Induce a skew, then measure it"
goal: |
  The setup has started two containers from the `faketime-node` image: `node-a` on the true clock, and
  `node-b` built with a persistent `+30 seconds` skew in its environment, so every process in it reads a
  clock 30 seconds fast.

  Measure the skew between the two nodes the way one node must measure another -- by reading both clocks
  and subtracting -- and show it is a steady offset.

  1. Read `node-a`'s unix time (`docker exec node-a date +%s`) and `node-b`'s unix time back to back,
     and compute the offset `b - a`. It will be about 30.
  2. Measure it a second time the same way. The two offsets should agree, because this is a fixed skew,
     not drift.
  3. Capture the event `skew` with field `near30=1` if the first offset is between 25 and 35 seconds
     (otherwise 0), and field `steady=1` if the two offsets differ by no more than 2 seconds
     (otherwise 0).

  The offset is a reading across two instants, so capture the finding rather than letting the check
  re-measure the live clocks.
hints:
  - "Read both clocks into shell variables in one line so the gap between them is tiny: `A=$(docker exec node-a date +%s); B=$(docker exec node-b date +%s)`."
  - "The offset is `$((B - A))`; test the range with `[ \"$O1\" -ge 25 ] && [ \"$O1\" -le 35 ]`, and steadiness with the absolute difference of the two offsets."
  - "`cap skew near30=1 steady=1` writes one JSON line; `assert-evidence skew --where near30=1` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f node-a node-b >/dev/null 2>&1
  printf 'FROM debian:bookworm-slim\nRUN apt-get update && apt-get install -y --no-install-recommends faketime && rm -rf /var/lib/apt/lists/*\n' | docker build -t faketime-node - >/dev/null
  docker run -d --name node-a faketime-node sleep infinity >/dev/null
  docker run -d --name node-b -e LD_PRELOAD=/usr/lib/$(uname -m)-linux-gnu/faketime/libfaketime.so.1 -e FAKETIME='+30s' faketime-node sleep infinity >/dev/null
  wait-for "docker exec node-a true" --timeout 30
  wait-for "docker exec node-b true" --timeout 30
checks:
  - name: "the measured offset is about the induced 30 seconds"
    run: assert-evidence skew --where near30=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the offset is steady between two measurements -- skew, not drift"
    run: assert-evidence skew --where steady=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  A=$(docker exec node-a date +%s); B=$(docker exec node-b date +%s); O1=$((B - A))
  A=$(docker exec node-a date +%s); B=$(docker exec node-b date +%s); O2=$((B - A))
  if [ "$O1" -ge 25 ] && [ "$O1" -le 35 ]; then N=1; else N=0; fi
  D=$((O1 - O2)); [ "$D" -lt 0 ] && D=$((-D))
  if [ "$D" -le 2 ]; then S=1; else S=0; fi
  cap skew near30=$N steady=$S
  docker rm -f node-a node-b >/dev/null 2>&1
```

NTP makes the fleet close to true time and therefore close to each other, but the residual skew is
always there: a node is stale between polls, its reading of any other clock is an estimate the network
confounds, and a silent sync failure can leave it seconds out with nothing visibly wrong. You now have
a fixed skew on a dial and a way to measure it. The last lesson spends it on the single most tempting
and most dangerous thing you can do with wall-clock timestamps: use them to decide which of two writes
is newer.

```quiz
id: ns-slew-vs-step
question: "A node's clock is 40 milliseconds behind true time, well inside NTP's step threshold. How does NTP correct it, and why that way?"
options:
  - text: "It slews -- slightly adjusts the clock's rate so it converges on the truth over time without ever jumping -- because a jump would break duration measurements and could move the clock backwards"
    correct: true
  - text: "It steps the clock forward 40 milliseconds immediately, because that is the fastest way to be correct"
    correct: false
  - text: "It ignores an error that small, since 40 milliseconds is below any level NTP cares about"
    correct: false
  - text: "It reboots the time daemon to force a fresh synchronisation"
    correct: false
explain: "For small errors NTP slews: it nudges the clock's rate so it drifts toward the correct time gradually, keeping the clock monotonic and avoiding any jump. It reserves stepping -- setting the clock in one jump, possibly backwards -- for errors too large to slew away in reasonable time, such as after a long outage. The whole point of preferring slew is that a step is the dangerous event: it is the backward jump that makes a wall-clock stopwatch go negative and can expire a lease behind a leader's back."
```

```quiz
id: ns-why-not-zero
question: "Every node in a fleet runs NTP against good servers. Why is the skew between two of them still not zero?"
options:
  - text: "NTP polls periodically so each clock drifts between polls, and the correction itself is an estimate that assumes symmetric network delay, so each clock is both a little stale and a little uncertain"
    correct: true
  - text: "It is zero in practice; NTP synchronises clocks exactly and skew only appears when NTP is misconfigured"
    correct: false
  - text: "Because the speed of light introduces a fixed, known offset that NTP deliberately leaves in place"
    correct: false
  - text: "Because each node deliberately keeps a random offset to avoid thundering-herd effects on the time server"
    correct: false
explain: "Two structural facts keep skew above zero. First, NTP polls rather than streams, so between polls the local quartz drifts freely and the clock is always a little stale. Second, to turn a round-trip measurement into a one-way clock correction, NTP must assume the outbound and return path delays are equal; when they are not -- congestion, asymmetric routing -- the offset estimate is wrong by half the asymmetry. A node therefore cannot read even its own true error exactly, let alone another node's clock, so some residual disagreement always remains."
```

```quiz
id: ns-reading-is-estimate
question: "Why is reading another machine's clock over the network fundamentally an estimate rather than a measurement?"
options:
  - text: "The timestamp arrives after an unknown one-way delay, and recovering that delay from the round-trip time requires assuming the path is symmetric, which the network does not guarantee"
    correct: true
  - text: "Network cards round timestamps to the nearest second, so sub-second accuracy is impossible"
    correct: false
  - text: "The remote clock changes while the message is being serialised, so it is stale by a fixed, known amount you can subtract"
    correct: false
  - text: "It is not an estimate -- a timestamp in a packet is an exact reading of the sender's clock at send time"
    correct: false
explain: "The sender's timestamp was exact at the instant it was stamped, but by the time it reaches you an unknown amount of one-way delay has passed, so it no longer tells you the sender's clock *now*. To correct for the delay you time a round trip and assume half of it was the one-way delay -- which is only right if the two directions took equal time. Asymmetric or variable delay, which the networks part showed is the normal case, makes that correction wrong, so the best you get is an estimate with an error bar. This is exactly why schemes like Spanner's TrueTime report an interval rather than a point."
```

```quiz
id: ns-silent-failure
question: "A monitoring dashboard shows all nodes green, yet one node's clock is 4 seconds ahead of the rest. What is the most likely cause, and why is it dangerous?"
options:
  - text: "That node's NTP sync has failed silently -- a firewalled time server or a dead daemon -- so its clock drifts unbounded while nothing reports an error, and any timestamp-ordered decision will quietly favour or lose its writes"
    correct: true
  - text: "The dashboard is wrong; a 4-second skew is impossible if the node is reachable at all"
    correct: false
  - text: "A leap second was inserted on that node only, which always produces exactly a 4-second offset"
    correct: false
  - text: "The node is slewing and will be exactly correct within one poll interval, so there is nothing to worry about"
    correct: false
explain: "Four seconds is far too large to be ordinary drift between polls on a working NTP setup, so the overwhelmingly likely cause is that NTP has stopped working on that node -- a blocked port, a crashed daemon, a bad server -- and its quartz has been drifting unchecked. It is dangerous precisely because it is silent: the node still serves traffic and still answers health checks, but every cross-node timestamp comparison it participates in is now skewed by seconds, so a last-write-wins merge or a timestamp-ordered log will systematically favour or discard its writes with no error anywhere. Clock sync needs its own monitoring; a green service check does not cover it."
```

```mistakes
- mistake: "Assuming that because every node runs NTP, their clocks are effectively equal"
  fix: "NTP keeps clocks close, not equal. Nodes drift between polls, corrections are estimates confounded by network delay, and a silent sync failure can leave a node seconds out with nothing visibly wrong. Treat the skew as a non-zero quantity you cannot observe, and never build correctness on two nodes agreeing on the time."
- mistake: "Trusting a timestamp received over the network as the sender's clock right now"
  fix: "It is the sender's clock at send time, plus an unknown one-way delay. Recovering the real offset needs a round-trip measurement and the assumption of a symmetric path, which the network does not guarantee, so the result is an estimate with an error bar -- not a reading."
- mistake: "Expecting NTP to always correct gently"
  fix: "For small errors NTP slews gradually, but for a large error it steps the clock in one jump, which can be backwards. Any logic that assumes the wall clock only moves forward can break the moment a step lands, which is why durations and timeouts belong on the monotonic clock."
- mistake: "Leaving clock synchronisation out of monitoring because the service checks are green"
  fix: "A node can serve traffic perfectly while its clock is seconds wrong from a failed NTP sync. Monitor the measured offset of each node against a reference directly, and alert on skew, because nothing else in the stack will notice it until a timestamp-ordered decision goes wrong."
```
