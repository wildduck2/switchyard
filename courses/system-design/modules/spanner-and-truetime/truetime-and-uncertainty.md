---
id: truetime-and-uncertainty
title: "TrueTime and uncertainty"
summary: "Every clock you have met so far in this course lies, and the lesson has always been the same: never trust a timestamp to order events across machines. TrueTime does not break that rule, it makes the lie explicit. Its clocks are as imperfect as anyone's, but it knows how imperfect, and so instead of returning an instant it returns an interval that is guaranteed to contain the true absolute time. This lesson reframes a timestamp as an interval with an uncertainty bound epsilon, walks the TT.now, TT.after and TT.before API, shows why two readings whose intervals overlap cannot be ordered while two disjoint intervals can, and models all of it with a tiny helper you run yourself."
minutes: 28
objectives:
  - Reframe a timestamp as an interval guaranteed to contain true time, not an instant
  - Define the uncertainty bound epsilon and say where it comes from and why it grows between syncs
  - Read the TrueTime API as TT.now returning an interval, and TT.after and TT.before as certainty tests
  - Show why overlapping intervals leave two events unordered while disjoint intervals order them
  - Model a TrueTime reading with a helper and capture the ordering decision as evidence
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "Spanner: Google's Globally-Distributed Database (OSDI 2012)"
    url: https://research.google.com/archive/spanner-osdi2012.pdf
resources:
  - title: "The papers behind the labs"
    url: https://dataintensive.net/references.html
    kind: reference
    note: "Spanner and the clock-synchronisation references, collected."
---

Every lesson about clocks so far has ended with the same warning: a wall-clock timestamp is not
safe for ordering events across machines, because two machines never quite agree on what time it is,
and the disagreement is unbounded in the worst case. You learned to reach for logical clocks and
consensus instead, because they order events without trusting any physical clock at all.

TrueTime does something that sounds like it should be impossible after all that: it uses physical
clocks to order events across a planet, correctly. The trick is not a better clock. Google's clocks
drift like everyone's. The trick is that TrueTime **refuses to pretend it knows the exact time**.
Every other clock API returns a single number and lets you believe it is right. TrueTime returns a
small interval and promises only this: the true absolute time, the one a perfect global clock would
show, is somewhere inside that interval. The uncertainty that every other system hides, TrueTime
hands you as data.

That one change is the whole idea, and the rest of the module is consequences of it. Once a
timestamp is an interval instead of a point, "did A happen before B" sometimes has the honest answer
"I cannot tell yet", and a system that knows when it cannot tell can wait until it can. That wait is
the next lesson. This lesson is about the interval itself.

## A timestamp is an interval

Write `TT.now()` and you do not get a time, you get a pair: an earliest and a latest. Call the true
absolute time `t_abs` -- the reading a flawless global clock would give at this instant. TrueTime
guarantees:

```
earliest <= t_abs <= latest
```

always. The width of that interval is the uncertainty, and the half-width is called **epsilon**, so
the interval is `[t_abs_estimate - epsilon, t_abs_estimate + epsilon]` around the daemon's best
estimate. Epsilon is not a fudge factor you hope is big enough; it is a bound TrueTime computes and
stands behind. If TrueTime ever returned an interval that did not contain the true time, every
guarantee built on it would be void, so Google engineered the whole stack -- hardware, daemon,
polling -- to make that never happen.

```mermaid
flowchart LR
  E["earliest<br/>t_abs_estimate - epsilon"] --- T(("true time<br/>t_abs<br/>somewhere in here")) --- L["latest<br/>t_abs_estimate + epsilon"]
```

Where does epsilon come from, and why is it small? Each Google datacenter has a set of **time
masters**: most carry GPS receivers, a few carry atomic clocks, and the two kinds fail in
uncorrelated ways, so a fault in one is caught by the others. A **TrueTime daemon** on every machine
polls several masters, throws out the ones that disagree using Marzullo's algorithm, and keeps a
tight estimate of the true time plus a bound on how far off it could be. Between polls the daemon
cannot know the true time any better, and the local oscillator drifts, so epsilon **grows** with
time since the last sync -- a slow sawtooth that jumps back down at each poll. In Spanner's
production fleet epsilon rode a sawtooth that mostly stayed under a few milliseconds and averaged
around 4, with the daemon polling masters roughly every 30 seconds.

```mermaid
flowchart TB
  GPS["GPS receivers<br/>(wall-clock truth from satellites)"] --> M["time masters<br/>per datacenter"]
  ATOM["atomic clocks<br/>(drift slowly, no GPS dependency)"] --> M
  M -->|"daemon polls every ~30s,<br/>discards liars (Marzullo)"| D["TrueTime daemon<br/>on every machine"]
  D -->|"estimate + bound"| API["TT.now() = [earliest, latest]<br/>epsilon = half-width"]
```

The two sources matter. GPS gives absolute time from satellites but shares a failure mode -- a bad
antenna, a spoofed signal, a firmware bug can take out every GPS receiver at once. Atomic clocks
drift but do not share that mode, so when GPS lies the atomic clocks notice. Redundancy across
*uncorrelated* failure modes is what lets the daemon keep epsilon small and still trust it.

## The API is three calls

TrueTime is three methods, and once a timestamp is an interval each one reads naturally:

- `TT.now()` returns the interval `[earliest, latest]` around now.
- `TT.after(t)` returns true only if `t` is **certainly in the past** -- that is, if `earliest > t`.
  If the interval still straddles `t`, the answer is false, because the true time might not have
  passed `t` yet.
- `TT.before(t)` returns true only if `t` is **certainly in the future** -- if `latest < t`.

The asymmetry is the point. `TT.after(t)` does not ask "is my estimate past t", it asks "even in the
worst case allowed by epsilon, am I past t". It answers yes only when every point in the interval is
past `t`. That is how a system gets a definite answer out of an uncertain clock: it only acts on the
part of the interval it is sure of.

## Overlap means you cannot tell; disjoint means you can

Here is the whole consequence of intervals in one picture. Two events each get a TrueTime interval.
If the intervals **overlap**, you cannot say which happened first -- there is a true-time assignment
consistent with either order. If the intervals are **disjoint**, you can: whichever interval is
entirely earlier happened first, and no possible true time contradicts it.

```mermaid
flowchart TB
  subgraph overlap["overlapping -- order unknown"]
    A1["A: [----------]"]
    B1["B:       [----------]"]
    U["true time of A could be after true time of B,<br/>or before -- both consistent"]
  end
  subgraph disjoint["disjoint -- order known"]
    A2["A: [------]"]
    B2["B:                [------]"]
    K["every point of A is before every point of B,<br/>so A definitely happened first"]
  end
```

Model it yourself. Write a tiny helper that stands in for the TrueTime daemon: it reads the one
kernel clock this sandbox has and attaches a fixed epsilon on each side. It is a model, not the real
thing -- the real daemon derives epsilon from GPS and atomic masters, while here you declare it with
`EPS_MS` -- but the interval arithmetic is exactly Spanner's.

```console runnable
$ mkdir -p ~/lab/spanner
$ cat > ~/lab/spanner/tt.sh <<'EOF'
#!/bin/sh
# A model of TrueTime. The real daemon reads GPS and atomic masters; this reads
# the kernel clock and attaches a fixed uncertainty EPS_MS (milliseconds) on each
# side. The interval arithmetic matches Spanner's TT.now/TT.after/TT.before.
EPS_MS=${EPS_MS:-5}
now_ns=$(date +%s%N)
eps_ns=$((EPS_MS * 1000000))
case "$1" in
  earliest) echo $((now_ns - eps_ns)) ;;
  latest)   echo $((now_ns + eps_ns)) ;;
  now)      echo "$((now_ns - eps_ns)) $((now_ns + eps_ns))" ;;
  after)    t=$2; [ $((now_ns - eps_ns)) -gt "$t" ] && echo 1 || echo 0 ;;
  before)   t=$2; [ $((now_ns + eps_ns)) -lt "$t" ] && echo 1 || echo 0 ;;
esac
EOF
```

Take two readings back to back. They are microseconds apart in true time, but each carries a
5-millisecond epsilon, so their intervals overlap heavily -- and `TT.after` on the first reading's
latest is false, because the true time has not had a chance to leave the interval:

```console runnable
$ cd ~/lab/spanner
$ a_hi=$(EPS_MS=5 sh tt.sh latest)
$ EPS_MS=5 sh tt.sh after $a_hi
1
```

Now wait until the first reading's latest is certainly in the past -- spin until `TT.after` flips to
1 -- and take a third reading. Its interval is now disjoint from the first, so the two are
unambiguously ordered:

```console runnable
$ cd ~/lab/spanner
$ while [ "$(EPS_MS=5 sh tt.sh after $a_hi)" != 1 ]; do : ; done
$ c_lo=$(EPS_MS=5 sh tt.sh earliest)
$ [ "$c_lo" -gt "$a_hi" ] && echo "C is definitely after A"
C is definitely after A
```

That spin -- do nothing until `TT.after` says the uncertainty has passed -- is the seed of
commit-wait in the next lesson. Spanner never orders two events by comparing their estimates; it
either has disjoint intervals and an answer, or it waits until it does.

## Assert on the capture, not on the clock

The ordering decision each reading produces is transient -- it depends on the exact nanoseconds the
commands ran -- so you do not assert it live. Capture the decision to `/tmp/evidence.jsonl` with
`cap` as it happens, then assert the invariant over the record with `assert-evidence`. The invariant
here is the one that defines interval time: two near-simultaneous readings cannot be ordered
(overlap), and a reading taken after the uncertainty has passed can be (disjoint).

```task
id: tt-interval-ordering
title: "When you can order, and when you cannot"
goal: |
  The setup has written the TrueTime model helper to `~/lab/spanner/tt.sh`. It reads the kernel clock
  and attaches `EPS_MS` milliseconds of uncertainty on each side, and it answers `earliest`,
  `latest`, and `after <ns>` the way Spanner's TrueTime does.

  Show the two cases that define interval time, with epsilon fixed at 5 ms.

  1. Take reading A: record its `earliest` and `latest`.
  2. Immediately take reading B: record its `earliest`. The two readings are microseconds apart in
     real time, so their intervals overlap. Capture event `ab` with `overlap=1` if B's earliest is
     not past A's latest (it will not be), else `overlap=0`.
  3. Spin until `TT.after` on A's latest returns 1 -- the point where A's whole interval is certainly
     in the past -- then take reading C and record its `earliest`. Capture event `ac` with
     `disjoint=1` if C's earliest is strictly greater than A's latest, else `disjoint=0`.

  Each decision is transient, so capture it with `cap` rather than letting a check re-read the clock.
hints:
  - "Take As latest and Bs earliest on one command line -- `a_hi=$(EPS_MS=5 sh tt.sh latest); b_lo=$(EPS_MS=5 sh tt.sh earliest)` -- so the two readings are microseconds apart."
  - "Overlap test: with a sub-millisecond gap and 5 ms epsilon each side, B's earliest is always below A's latest, so overlap is guaranteed."
  - "The spin is `while [ \"$(EPS_MS=5 sh tt.sh after $a_hi)\" != 1 ]; do : ; done`, then read C's earliest."
  - "`cap ab overlap=1`, `cap ac disjoint=1`; assert them with `assert-evidence ab --where overlap=1`."
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/spanner
  cat > /home/learner/lab/spanner/tt.sh <<'EOF'
  #!/bin/sh
  EPS_MS=${EPS_MS:-5}
  now_ns=$(date +%s%N)
  eps_ns=$((EPS_MS * 1000000))
  case "$1" in
    earliest) echo $((now_ns - eps_ns)) ;;
    latest)   echo $((now_ns + eps_ns)) ;;
    after)    t=$2; [ $((now_ns - eps_ns)) -gt "$t" ] && echo 1 || echo 0 ;;
  esac
  EOF
checks:
  - name: "two near-simultaneous readings could not be ordered"
    run: assert-evidence ab --where overlap=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "a reading taken after the uncertainty passed was ordered"
    run: assert-evidence ac --where disjoint=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/spanner
  a_hi=$(EPS_MS=5 sh tt.sh latest); b_lo=$(EPS_MS=5 sh tt.sh earliest)
  cap ab overlap=$([ "$b_lo" -gt "$a_hi" ] && echo 0 || echo 1)
  while [ "$(EPS_MS=5 sh tt.sh after $a_hi)" != 1 ]; do : ; done
  c_lo=$(EPS_MS=5 sh tt.sh earliest)
  cap ac disjoint=$([ "$c_lo" -gt "$a_hi" ] && echo 1 || echo 0)
```

```console runnable
$ rm -rf ~/lab/spanner
```

TrueTime is the first clock in this course you are allowed to trust for ordering, and it earns that
trust by telling you exactly how much it does not know. A timestamp is an interval; the width is
epsilon; overlapping intervals cannot be ordered and disjoint ones can; and a tight epsilon is what
keeps the intervals narrow enough to be disjoint often. The next lesson spends that property: if you
want a commit to be ordered after everything that finished before it, assign it a timestamp and then
wait out epsilon, so that by the time you release the write, its interval is in the past for everyone.

```quiz
id: tt-interval
question: "What does TT.now() return, and what does TrueTime guarantee about it?"
options:
  - text: "An interval [earliest, latest] guaranteed to contain the true absolute time; the half-width is epsilon, the uncertainty TrueTime stands behind"
    correct: true
  - text: "A single timestamp that is exact, because GPS and atomic clocks remove all error"
    correct: false
  - text: "A single timestamp plus a confidence percentage, which may still be wrong"
    correct: false
  - text: "The local kernel clock reading, identical to what gettimeofday would return"
    correct: false
explain: "The defining move of TrueTime is to return an interval rather than an instant and to promise that the true time lies inside it. The clocks themselves are no better than anyone's -- they drift, GPS can fail -- but the daemon computes a bound epsilon on its own error and exposes it, so a timestamp becomes [estimate - epsilon, estimate + epsilon]. Every guarantee Spanner builds depends on that interval always containing the true time, which is why the hardware and polling are engineered to make epsilon both small and trustworthy."
```

```quiz
id: tt-epsilon-source
question: "Why does Spanner use both GPS receivers and atomic clocks as time masters, rather than just the more accurate GPS?"
options:
  - text: "GPS gives absolute time but all receivers share failure modes (antenna, spoofing, firmware); atomic clocks fail independently, so together they keep epsilon small and trustworthy even when one source lies"
    correct: true
  - text: "Atomic clocks are more accurate than GPS, so GPS is only a cheap backup"
    correct: false
  - text: "GPS only works outdoors, so atomic clocks cover machines inside the datacenter"
    correct: false
  - text: "Using two sources halves epsilon by averaging the two readings"
    correct: false
explain: "The value of a second source is uncorrelated failure, not extra precision. GPS receivers can all go wrong at once -- a bad antenna, a spoofed signal, a firmware bug -- and if TrueTime trusted GPS alone, such a fault would silently widen the real error past epsilon while epsilon stayed small, breaking the guarantee. Atomic clocks drift slowly but do not share GPS's failure mode, so when GPS lies the atomic clocks disagree and the daemon's Marzullo filter catches it. Redundancy across independent failure modes is what lets the daemon keep epsilon tight and still believe it."
```

```quiz
id: tt-after
question: "TT.after(t) returns true only when earliest > t, not when the estimate is past t. Why the stricter test?"
options:
  - text: "So the answer is certain: if every point of the interval is past t, then the true time is past t no matter where in the interval it actually lies"
    correct: true
  - text: "Because earliest is the most accurate field, so comparisons should always use it"
    correct: false
  - text: "To make TT.after pessimistic enough that it never returns true, which is safe"
    correct: false
  - text: "Because the estimate is only updated every 30 seconds while earliest updates continuously"
    correct: false
explain: "TT.after(t) is a certainty test, not a best-guess. The true time could be anywhere in [earliest, latest], so the only way to be sure it has passed t is for the whole interval to be past t, which is exactly earliest > t. Testing the estimate would say true half the time the true time is still before t. This asymmetry -- act only on the part of the interval you are sure of -- is how a definite answer comes out of an uncertain clock, and it is the mechanism commit-wait uses to make a commit safe to release."
```

```quiz
id: tt-overlap
question: "Two events A and B each get a TrueTime interval, and the intervals overlap. What can you conclude about their order?"
options:
  - text: "Nothing -- there is a valid assignment of true times inside the intervals that puts A first and another that puts B first, so neither order is forced"
    correct: true
  - text: "A happened before B, because its interval started first"
    correct: false
  - text: "They happened at exactly the same instant"
    correct: false
  - text: "B happened before A, because overlapping intervals always resolve to the later reading"
    correct: false
explain: "Overlap is precisely the condition under which order is undecidable: because each event's true time could be anywhere in its interval, an overlap means there exist consistent true times with A before B and others with B before A. Comparing the estimates, or the interval starts, would invent an order the clock cannot justify. Only disjoint intervals -- where every point of one is earlier than every point of the other -- force an order. That is why Spanner, to guarantee ordering, makes intervals disjoint by waiting rather than by comparing."
```
