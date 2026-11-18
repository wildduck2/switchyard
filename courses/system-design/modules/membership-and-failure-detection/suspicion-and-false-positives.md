---
id: suspicion-and-false-positives
title: "Suspicion and false positives"
summary: "A failure detector has exactly one knob that matters -- how suspicious is suspicious enough to act -- and turning it is a trade with no free side. Set it aggressive and you detect real deaths fast but convict healthy nodes that merely stuttered on a jittery link; set it conservative and you stop convicting the innocent but leave dead nodes in rotation longer. This lesson makes that trade measurable: it runs a phi-accrual detector against a lossy network, counts how often each threshold falsely suspects a node that never actually died, and times how long each threshold takes to catch a real death. You read the false-positive rate straight off the evidence and see the speed you paid for it."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "State the failure-detector trade: an aggressive threshold is fast but false-positives, a conservative one is slow but clean"
  - "Define the false-positive rate and say what each false positive costs a running system"
  - "Explain why the false-positive count falls monotonically as the threshold rises, whatever the trace"
  - "Measure the false positives a threshold produces against a flaky network and the detection time it buys"
  - "Capture both halves of the trade as evidence and assert the invariants rather than a stochastic count"
sources:
  - title: "The Phi Accrual Failure Detector (Hayashibara, Defago, Yared, Katayama, 2004)"
    url: https://ieeexplore.ieee.org/document/1353004
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems (Chapter 8)"
    url: https://dataintensive.net/
resources:
  - title: "Unreliable Failure Detectors for Reliable Distributed Systems (Chandra and Toueg, 1996)"
    url: https://dl.acm.org/doi/10.1145/226643.226647
    kind: reference
    note: "The formal frame: completeness (every dead node is eventually suspected) versus accuracy (a live node is not), which is the trade this lesson measures."
  - title: "Akka: the phi accrual failure detector"
    url: https://doc.akka.io/docs/akka/current/typed/failure-detector.html
    kind: docs
    note: "Threshold guidance from a production detector -- what a given phi threshold means for false positives in practice."
---

The last lesson left you with a number, phi, that rises as a node goes quiet, and the deliberate
refusal to say where to act on it. This lesson is about that line, because choosing it is the whole job
and there is no choice that is simply correct. The theory names the two things you are trading. A
detector is **complete** if it eventually suspects every node that really died, and **accurate** if it
never suspects a node that is actually alive. Chandra and Toueg proved you cannot have both perfectly in
an asynchronous network -- which is just the slow-versus-dead ambiguity from partial failure wearing a
formal hat -- so every real detector gives up some accuracy to get completeness, and the threshold is
exactly how much.

## The knob and its two bad ends

Picture the phi value of one node over time on a network that is healthy but not perfect. Beats mostly
arrive on time, so phi mostly sits near zero, but every so often the network drops a beat or two and phi
jumps -- not because the node died, but because a packet was lost. Now lay a threshold across that
wandering line.

```mermaid
flowchart TB
  subgraph low["aggressive threshold (phi 3)"]
    A["catches a real death quickly"] --> A2["but a jitter spike also crosses 3"]
    A2 --> A3["-> false positive: a healthy node convicted"]
  end
  subgraph high["conservative threshold (phi 12)"]
    B["a jitter spike stays well under 12"] --> B2["-> no false positive"]
    B2 --> B3["but a real death takes longer to cross 12"]
  end
```

Set the line low -- phi 3, say -- and it sits just above the normal noise. A real death crosses it in a
second or two, so detection is fast. But those jitter spikes cross it too, and every crossing of a
healthy node is a **false positive**: the detector declares dead a node that is fine. Set the line high
-- phi 12 -- and the jitter spikes pass harmlessly underneath, so false positives vanish, but a genuinely
dead node now has to go quiet for longer before phi climbs that high, so detection is slower. The knob
does not have a setting that is both fast and clean, because the fast setting is the one close to the
noise and the clean setting is the one far from it. That is the trade in one picture, and the rest of the
lesson measures it.

## What a false positive actually costs

It is worth being concrete about why a false positive is not a harmless over-caution, because it is the
reason anyone tolerates slower detection at all. When a detector falsely declares a healthy node dead,
the system *acts* on it, and the action is expensive and then immediately wrong. A load balancer drains
the node's connections and reroutes its traffic -- then the node beats again and it all reroutes back. A
sharded store begins moving the node's partitions to new owners -- gigabytes on the move -- and then has
to stop and reverse. A consensus group counts the node out and may trigger an election it did not need.
Worse, false positives cluster exactly when you can least afford them: a brief network-wide hiccup makes
many nodes miss beats at once, so an aggressive detector convicts a swathe of healthy nodes
simultaneously and the recovery work -- all of it wasted -- can itself be the overload that turns a blip
into an outage. This is the flapping you saw in the gray-failure lesson, now as a tuning choice rather
than an accident: the cost of a false positive is real work done and undone, and at the worst moment it
compounds.

## The one thing that is always true

Before measuring, pin down the one invariant that does not depend on the particular network or trace:
**the number of false positives can only fall, never rise, as you raise the threshold.** The reason is
simple and worth seeing clearly. A false positive at threshold `T` is a moment when a healthy node's phi
reached `T` or above. Any moment whose phi reached 8 also reached 3, so every false positive you would
count at 8 is also counted at 3 -- but not the other way round. The set of over-threshold moments at a
higher line is a subset of the set at a lower line. So whatever the trace, whatever the loss pattern,
`falsepos(3) >= falsepos(5) >= falsepos(8) >= falsepos(12)`. The curve is monotonic. What the specific
network decides is only *how steep* the fall is and *where* it reaches zero -- and that is what you
measure to choose a threshold for a given link.

```mermaid
flowchart LR
  T2["phi 2"] --> C2["many false positives"]
  T3["phi 3"] --> C3["fewer"]
  T5["phi 5"] --> C5["fewer still"]
  T8["phi 8"] --> C8["near zero"]
  T12["phi 12"] --> C12["zero (but slowest to detect real deaths)"]
```

## See it live on a lossy link

First, watch the thing you are about to measure. Put a `target` and a `probe` on their own network and
degrade the link between them with loss, so a healthy node's heartbeats arrive raggedly -- some late,
some dropped -- exactly the condition that produces false positives:

```console runnable
$ docker network create fpnet
11fc6b1edf0c58de8b45d9abaf9b6a44c38ed3d41d837d40e21a2cc0ba0a04bd
$ docker run -d --name target --network fpnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
5b2bfae214cd966c730a40909f88a14f3d31e8be486cdd5230d5b94a16046c62
$ docker run -d --name probe  --network fpnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
cf8e1eb25db9db609787f014fd092fd08506c2d8227bb4c8c249a25e55ef743f
$ wait-for --timeout 30 -- docker exec probe ping -c1 -W1 target
$ netsim link probe target --loss 40
netsim: shaped probe<->target loss 40%
```

The node behind that link never dies. But drive a one-second heartbeat across it and read phi, and you
will see phi spike well above an aggressive threshold whenever loss swallows a couple of beats in a row,
then fall back when beats resume. Each of those spikes is a false positive waiting to happen -- a moment
an aggressive detector would have convicted a node that was alive the whole time:

```console runnable
$ : > /tmp/live.trace
$ for i in $(seq 1 20); do docker exec probe ping -c1 -W1 target >/dev/null 2>&1 && date +%s.%N >> /tmp/live.trace; sleep 1; done
$ awk -v now="$(date +%s.%N)" -f /tmp/phi.awk /tmp/live.trace
awk: cannot open "/tmp/phi.awk" (No such file or directory)
```

(The `/tmp/phi.awk` detector is the one from the previous lesson.) Heal the link and clean up; the
measured version below works from recorded traces so the grading is deterministic, but what it analyses
is exactly this -- a node that stayed alive while the network made it look intermittently dead:

```console runnable
$ netsim heal
netsim: reset
$ docker rm -f target probe
target
probe
$ docker network rm fpnet
fpnet
```

## Measure the trade

Two small tools turn a trace into the two halves of the trade. The first counts false positives: given a
trace of a node that was **alive the whole time** and a threshold, it walks the trace and counts the
moments -- just before each beat, where the gap is largest -- at which phi would have reached the
threshold. Every such moment is a healthy node the detector would have convicted:

```console runnable
$ cat > /tmp/fp.awk <<'AWK'
{ a[NR] = $1 }
END {
  n = NR; warm = 5; cnt = 0
  for (k = warm + 1; k <= n; k++) {
    m = 0; s = 0; q = 0
    for (i = 2; i <= k - 1; i++) { d = a[i] - a[i-1]; s += d; q += d*d; m++ }
    if (m < 1) continue
    mean = s / m; var = q/m - mean*mean; if (var < 0) var = 0
    sd = sqrt(var); if (sd < 0.1) sd = 0.1
    gap = (a[k] - 0.001) - a[k-1]
    z = (gap - mean) / sd; y = 1.702 * z
    if (y > 100) phi = y / log(10); else phi = log(1 + exp(y)) / log(10)
    if (phi >= thr) cnt++
  }
  print cnt
}
AWK
```

The second measures speed: given a trace of a node that beat steadily and then **died** (the beats
simply stop), it reports how many seconds after the last beat phi first reaches the threshold -- the
detection time that threshold buys:

```console runnable
$ cat > /tmp/detect.awk <<'AWK'
{ a[NR] = $1 }
END {
  n = NR
  for (i = 2; i <= n; i++) { d = a[i] - a[i-1]; s += d; q += d*d; m++ }
  mean = s / m; var = q/m - mean*mean; if (var < 0) var = 0
  sd = sqrt(var); if (sd < 0.1) sd = 0.1
  for (g = 0.1; g <= 60; g += 0.1) {
    z = (g - mean) / sd; y = 1.702 * z
    if (y > 100) phi = y / log(10); else phi = log(1 + exp(y)) / log(10)
    if (phi >= thr) { printf "%.1f\n", g; exit }
  }
  print "999"
}
AWK
```

Run the false-positive counter across a range of thresholds on a trace from a node that was alive under
loss, and you read the monotonic curve directly -- high at a low threshold, falling to zero as the line
rises:

```console runnable
$ printf '0\n1\n2\n3\n4\n5\n6.8\n7.8\n8.8\n9.8\n11.6\n12.6\n13.6\n14.6\n16.4\n17.4\n18.4\n' > /tmp/alive.trace
$ for T in 2 3 5 8 12; do printf 'phi>=%s\tfalse positives: ' "$T"; awk -v thr=$T -f /tmp/fp.awk /tmp/alive.trace; done
phi>=2	false positives: 2
phi>=3	false positives: 1
phi>=5	false positives: 1
phi>=8	false positives: 0
phi>=12	false positives: 0
```

And run the detection timer on a trace that beat cleanly and then stopped, at an aggressive and a
conservative threshold, to read the speed each costs:

```console runnable
$ printf '0\n1.0\n1.9\n3.0\n4.0\n4.9\n6.0\n7.0\n8.0\n9.0\n' > /tmp/death.trace
$ printf 'phi>=3 detects in: '; awk -v thr=3 -f /tmp/detect.awk /tmp/death.trace
phi>=3 detects in: 1.5
$ printf 'phi>=8 detects in: '; awk -v thr=8 -f /tmp/detect.awk /tmp/death.trace
phi>=8 detects in: 2.1
```

The aggressive line convicts healthy nodes on the alive trace and catches the real death sooner on the
death trace; the conservative line convicts nobody and catches the death later. That is the whole trade,
now in numbers you can put next to each other.

## Assert the trade, not the tally

The exact phi a live lossy run produces is a property of which packets dropped, so you never grade a live
count. The measured task works from fixed traces representative of a flaky link, which makes the numbers
deterministic, and it asserts the invariants that define the trade: the aggressive threshold produces at
least one false positive where the conservative one produces none, and the aggressive threshold detects
the real death no later than the conservative one.

```task
id: xsfp-measure-trade
title: "Count the false positives, time the detection"
goal: |
  The setup has written two heartbeat traces and the two analysis tools:

  - `/tmp/alive.trace` -- a node that stayed alive the whole time behind a lossy link, so some beats
    arrive late. `/tmp/fp.awk` counts, for a threshold passed as `-v thr=`, how many moments in the
    trace phi would have reached that threshold (each is a false positive -- a healthy node convicted).
  - `/tmp/death.trace` -- a node that beat steadily and then died. `/tmp/detect.awk` reports, for a
    threshold, how many seconds after the last beat phi first reaches it (the detection time).

  Measure both halves of the trade and record them.

  1. Count false positives on `/tmp/alive.trace` at the aggressive threshold 3 and the conservative
     threshold 8. Capture `fp_aggressive` with `hit=1` if the count is at least 1 (and `hit=0`
     otherwise), and `fp_conservative` with `zero=1` if its count is exactly 0 (and `zero=0`
     otherwise).
  2. Time detection on `/tmp/death.trace` at thresholds 3 and 8. Capture `detect` with
     `faster_aggressive=1` if the threshold-3 time is strictly less than the threshold-8 time (and
     `faster_aggressive=0` otherwise).

  These are deterministic over the fixed traces, so compute them and capture the results.
hints:
  - "`awk -v thr=3 -f /tmp/fp.awk /tmp/alive.trace` prints the false-positive count at phi 3; the count at 8 is the same command with `thr=8`."
  - "Shell integer tests work on the counts: `[ \"$fp3\" -ge 1 ]` and `[ \"$fp8\" -eq 0 ]`."
  - "Detection times are decimals, so compare them with awk: `awk -v a=\"$g3\" -v b=\"$g8\" 'BEGIN{exit !(a<b)}'` succeeds when the phi-3 time is smaller."
  - "Capture with `cap <event> k=v ...`; the checks read it back with `assert-evidence <event> --where k=v`."
setup: |
  : > /tmp/evidence.jsonl
  printf '0\n1\n2\n3\n4\n5\n6.8\n7.8\n8.8\n9.8\n11.6\n12.6\n13.6\n14.6\n16.4\n17.4\n18.4\n' > /tmp/alive.trace
  printf '0\n1.0\n1.9\n3.0\n4.0\n4.9\n6.0\n7.0\n8.0\n9.0\n' > /tmp/death.trace
  cat > /tmp/fp.awk <<'AWK'
  { a[NR] = $1 }
  END {
    n = NR; warm = 5; cnt = 0
    for (k = warm + 1; k <= n; k++) {
      m = 0; s = 0; q = 0
      for (i = 2; i <= k - 1; i++) { d = a[i] - a[i-1]; s += d; q += d*d; m++ }
      if (m < 1) continue
      mean = s / m; var = q/m - mean*mean; if (var < 0) var = 0
      sd = sqrt(var); if (sd < 0.1) sd = 0.1
      gap = (a[k] - 0.001) - a[k-1]
      z = (gap - mean) / sd; y = 1.702 * z
      if (y > 100) phi = y / log(10); else phi = log(1 + exp(y)) / log(10)
      if (phi >= thr) cnt++
    }
    print cnt
  }
  AWK
  cat > /tmp/detect.awk <<'AWK'
  { a[NR] = $1 }
  END {
    n = NR
    for (i = 2; i <= n; i++) { d = a[i] - a[i-1]; s += d; q += d*d; m++ }
    mean = s / m; var = q/m - mean*mean; if (var < 0) var = 0
    sd = sqrt(var); if (sd < 0.1) sd = 0.1
    for (g = 0.1; g <= 60; g += 0.1) {
      z = (g - mean) / sd; y = 1.702 * z
      if (y > 100) phi = y / log(10); else phi = log(1 + exp(y)) / log(10)
      if (phi >= thr) { printf "%.1f\n", g; exit }
    }
    print "999"
  }
  AWK
checks:
  - name: "the aggressive threshold false-positives on the alive-under-loss trace"
    run: assert-evidence fp_aggressive --where hit=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the conservative threshold produces no false positives on the same trace"
    run: assert-evidence fp_conservative --where zero=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the aggressive threshold detects the real death sooner"
    run: assert-evidence detect --where faster_aggressive=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the conservative threshold still detects the death -- slower, not never"
    run: g=$(awk -v thr=8 -f /tmp/detect.awk /tmp/death.trace); awk -v g="$g" 'BEGIN{exit !(g+0>0 && g+0<60)}' && echo CONFIRMED
    expect: CONFIRMED
solution: |
  fp3=$(awk -v thr=3 -f /tmp/fp.awk /tmp/alive.trace)
  fp8=$(awk -v thr=8 -f /tmp/fp.awk /tmp/alive.trace)
  [ "$fp3" -ge 1 ] && cap fp_aggressive count="$fp3" hit=1 || cap fp_aggressive count="$fp3" hit=0
  [ "$fp8" -eq 0 ] && cap fp_conservative count="$fp8" zero=1 || cap fp_conservative count="$fp8" zero=0
  g3=$(awk -v thr=3 -f /tmp/detect.awk /tmp/death.trace)
  g8=$(awk -v thr=8 -f /tmp/detect.awk /tmp/death.trace)
  awk -v a="$g3" -v b="$g8" 'BEGIN{exit !(a < b)}' && cap detect g3="$g3" g8="$g8" faster_aggressive=1 || cap detect g3="$g3" g8="$g8" faster_aggressive=0
```

There is no answer to "what threshold should I use" that is not really an answer to "what does a false
positive cost me here, and how long can I afford to carry a dead node." On a link between two machines in
the same rack, jitter is small, so a low threshold is both fast and clean and you take it. Across a WAN,
jitter is large and a low threshold would flap constantly, so you raise it and accept slower detection as
the price of not convicting the innocent every time a transatlantic packet is late. The phi-accrual
detector is good precisely because it turns that decision into a single, meaningful number you can set
per consumer -- but it never makes the decision for you, because the decision is about your costs, not
the detector's maths. That is the last piece of membership and failure detection: gossip to spread what
you conclude, SWIM and phi-accrual to conclude it, and a threshold you chose on purpose, knowing exactly
what you traded.

```quiz
id: sfp-trade
question: "You lower a phi-accrual detector's threshold from 12 to 3. What happens to detection speed and to false positives, and why?"
options:
  - text: "Detection gets faster -- phi reaches 3 sooner than 12 -- but false positives rise, because normal jitter spikes that stayed under 12 now cross 3 and convict healthy nodes"
    correct: true
  - text: "Both detection speed and false positives improve, since a lower threshold is strictly better"
    correct: false
  - text: "Detection gets slower and false positives fall, because a lower threshold is more cautious"
    correct: false
  - text: "Nothing changes; the threshold only affects logging, not when the detector acts"
    correct: false
explain: "A lower line is closer to the normal noise floor. A real death's phi reaches a low line sooner than a high one, so detection is faster -- that is the benefit. But the same low line is now also crossed by the jitter spikes of a perfectly healthy node, and each crossing is a false positive. You cannot get the speed without the spikes, because the spikes live just above the noise and so does the fast threshold. That is the trade with no free side."
```

```quiz
id: sfp-cost
question: "Why is a false positive -- declaring a healthy node dead -- treated as an expensive event rather than harmless caution?"
options:
  - text: "The system acts on it -- draining connections, moving shards, triggering elections -- and must then reverse all of it when the node proves alive; worse, a network blip makes many nodes false-positive at once, so the wasted recovery work can itself cause an outage"
    correct: true
  - text: "It is not expensive; declaring a healthy node dead is always safe because the node will simply rejoin"
    correct: false
  - text: "It corrupts the node's on-disk data, which must be restored from backup"
    correct: false
  - text: "It permanently removes the node from the cluster, requiring a manual re-add"
    correct: false
explain: "Detection is only useful because the system reacts to it, and the reaction to a death is heavy: rerouting traffic, relocating partitions, re-electing leaders. When the death was false, every bit of that work was wasted and has to be undone the moment the node beats again. The failure mode that makes it dangerous is correlation: a brief network-wide hiccup makes many healthy nodes miss beats together, so an aggressive detector convicts a swathe of them at once and the simultaneous, pointless recovery can be the overload that turns a blip into a real outage. That is why slower, cleaner detection is often worth paying for."
```

```quiz
id: sfp-monotonic
question: "Why does the false-positive count never increase as you raise the threshold, no matter what the network did?"
options:
  - text: "A false positive is a moment a healthy node's phi reached the threshold; every moment that reaches a higher threshold also reached a lower one, so the over-threshold moments at a higher line are a subset of those at a lower line"
    correct: true
  - text: "Because raising the threshold makes the network less lossy, so fewer beats are dropped"
    correct: false
  - text: "It can increase; the count depends on the trace, so a higher threshold sometimes gives more false positives"
    correct: false
  - text: "Because phi is capped at the threshold value, so a higher cap allows fewer crossings"
    correct: false
explain: "The claim is purely about the inequality phi >= T. If phi reached 8 at some moment, it also reached 3 at that moment, so that moment is counted as a false positive at both thresholds; but a moment that reached only 5 is counted at 3 and not at 8. So the set of over-threshold moments at a higher line is always a subset of the set at a lower line, which means the count can only fall or stay equal as the line rises. This holds for every trace and every loss pattern -- the network decides how steep the fall is and where it hits zero, not whether the curve is monotonic."
```

```quiz
id: sfp-fixed-trace
question: "Why does the graded task count false positives over fixed recorded traces rather than over a freshly generated live lossy run?"
options:
  - text: "The exact phi a live lossy run produces depends on which packets dropped that time, so the count would vary run to run and grade nondeterministically; a fixed trace makes the numbers deterministic while still representing a flaky link"
    correct: true
  - text: "Live runs are not allowed to use netsim, so a trace is the only option"
    correct: false
  - text: "A fixed trace produces more false positives than a live run, which makes the test stricter"
    correct: false
  - text: "Recorded traces run faster than live pings, which is the only reason"
    correct: false
explain: "Loss is random, so the phi peaks on any given live run are an accident of which packets the link dropped in that window -- grading a count off that would pass or fail on luck, the same reason the earlier labs assert invariants over captured evidence rather than live races. A trace representative of a lossy link fixes the input, so the false-positive counts and detection times are the same every run, and the invariants the task asserts -- aggressive false-positives where conservative does not, aggressive detects sooner -- hold deterministically. The live lossy link in the prose shows the real phenomenon; the trace makes the measurement reproducible."
```
