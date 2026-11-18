---
id: commit-wait
title: "Commit-wait"
summary: "Commit-wait is the single mechanism that turns TrueTime's intervals into external consistency, and it is almost embarrassingly simple: when a transaction commits, Spanner picks a commit timestamp at the latest edge of the current TrueTime interval and then deliberately does nothing until that timestamp is certainly in the past for every machine on Earth. The wait lasts about two epsilon. In exchange, any transaction that starts after this one finished is guaranteed a larger timestamp, so timestamp order matches real-time order globally, with no coordination between datacenters. This lesson derives the rule, shows why the wait is roughly two epsilon, and has you reproduce the ordering guarantee with the TrueTime model."
minutes: 32
objectives:
  - State the commit-wait rule and the two steps a committing transaction takes
  - Derive why waiting until TT.after(commit timestamp) makes the timestamp globally safe
  - Explain why the wait is about two epsilon and why that ties write latency to clock uncertainty
  - Show that a transaction starting after another commits always gets a strictly larger timestamp
  - Reproduce commit-wait with the model and assert the ordering invariant on captured evidence
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Consistency and Consensus"
    url: https://dataintensive.net/
  - title: "Spanner: Google's Globally-Distributed Database (OSDI 2012)"
    url: https://research.google.com/archive/spanner-osdi2012.pdf
resources:
  - title: "The papers behind the labs"
    url: https://dataintensive.net/references.html
    kind: reference
    note: "The Spanner paper, where commit-wait and external consistency are defined."
---

The last lesson left a tool on the table: a clock that tells you, honestly, when a given instant is
certainly in the past. `TT.after(t)` goes true only when the whole uncertainty interval has moved
past `t`. Commit-wait is what you build with that tool, and it is the reason Spanner can give a
guarantee no eventually-consistent store and no plain quorum store can: **external consistency**,
also called strict serializability -- if transaction T1 finished before transaction T2 started, in
real wall-clock time, then T1's commit timestamp is smaller than T2's. The order the database
assigns matches the order the outside world saw, across machines that never agreed on a clock.

The surprising part is how little machinery it takes. No extra messages, no global coordinator
handing out timestamps, no clock being set. Just a rule about *when a commit is allowed to return*.

## The rule

A read-write transaction in Spanner holds locks while it runs, the way two-phase locking does. At
commit time, after the coordinator has decided the transaction will commit, it does two things in
this order:

1. Assign the commit timestamp `s = TT.now().latest` -- the **latest** edge of the current interval,
   the largest time the true clock could possibly be right now.
2. **Commit-wait**: do nothing, while still holding the locks, until `TT.after(s)` is true -- that
   is, until `TT.now().earliest > s`. Only then release the locks and report the commit as done.

That is the entire protocol. Step 1 picks a timestamp that is at least as large as the true time at
the moment of commit. Step 2 holds everything until the true time -- everywhere, on every machine,
bounded by the same epsilon guarantee -- has passed `s`.

```mermaid
sequenceDiagram
  participant C as coordinator
  participant TT as TrueTime
  Note over C: transaction decided: commit
  C->>TT: TT.now()
  TT-->>C: [earliest, latest]
  Note over C: s = latest  (commit timestamp)
  loop commit-wait
    C->>TT: TT.after(s)?
    TT-->>C: false (interval still straddles s)
  end
  C->>TT: TT.after(s)?
  TT-->>C: true (earliest > s now)
  Note over C: release locks, return to client
```

## Why the wait makes the timestamp safe

Walk through what the two steps guarantee, because the guarantee is the whole point and it is easy
to wave at.

Because `s` was set to `latest`, we know `s >= t_abs_commit`: the commit timestamp is at least the
true time at the instant of commit. Nothing committed before this transaction, in true time, can
have been assigned a timestamp larger than `s`, because its own `latest` was taken at an earlier true
time. So **s is safely after the past**.

Because we wait until `earliest > s`, when the locks finally release the true time is certainly
past `s` everywhere. So any transaction T2 that *starts after* this commit returned will, when it
takes its own `TT.now()`, get an interval whose every point is above `s` -- its `latest`, which
becomes its commit timestamp, is strictly greater than `s`. So **s is safely before the future**.

Put those together and you have external consistency: T1 finished, then T2 started, so
`s_T1 < s_T2`, and the timestamps order the two transactions the same way the real world did. The
commit-wait is the hinge. Without it, T1 could pick `s` and return immediately while the true time
was still below `s` on some remote machine; T2 could then start on that machine, read a clock that
has not reached `s`, and pick a smaller timestamp than T1 -- inverting the order. The wait closes
exactly that window.

```mermaid
flowchart TB
  S["T1 picks s = latest<br/>(s >= true time at commit)"] --> W["commit-wait until earliest > s<br/>(true time now past s everywhere)"]
  W --> R["T1 releases locks, returns"]
  R --> T2["T2 starts after R<br/>its TT.now().latest > s"]
  T2 --> ORD["s_T1 < s_T2<br/>timestamp order = real-time order"]
```

## Why the wait is about two epsilon

Count the time. At commit, `latest = estimate + epsilon`, so `s` sits one epsilon above the current
estimate. Commit-wait ends when `earliest > s`, and `earliest = estimate + (time waited) - epsilon`
once the estimate has advanced with the real clock. Setting that above `s = estimate + epsilon` and
solving, the wait is about `2 * epsilon`. The intuition is clean: you added epsilon to get to
`latest`, and you have to burn another epsilon to be sure `earliest` has climbed past it.

So the cost of a read-write commit is roughly `2 * epsilon` of extra latency, with the locks held
the whole time, which also means the contention those locks cause is stretched by `2 * epsilon`.
**This is the price of external consistency, and it is proportional to clock uncertainty.** Halve
epsilon and you halve the commit-wait. That single fact is why Spanner spent so much engineering on
GPS and atomic masters to keep epsilon in the single-digit milliseconds, and it is the whole subject
of the next lesson. A system whose clocks were uncertain to a full second would have to commit-wait
two seconds per write -- correct, and unusable.

Note what commit-wait does *not* cost: no extra round trips, no coordinator chatter, no clock being
written. It is latency a node spends sitting still. On a busy system you can often overlap the wait
with the two-phase-commit messaging that was happening anyway, so the marginal cost is smaller than
`2 * epsilon` in practice -- but the guarantee rests on the wait being at least that long.

## Reproduce the ordering guarantee

Use the TrueTime model from the last lesson. Commit-wait is the spin you already met: pick `s` at
`latest`, then loop until `TT.after(s)`. The claim to reproduce is the external-consistency
invariant -- a transaction that starts only after another has committed gets a strictly larger
timestamp.

```console runnable
$ mkdir -p ~/lab/spanner
$ cat > ~/lab/spanner/tt.sh <<'EOF'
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
```

Commit T1: pick its timestamp at `latest`, then commit-wait until that timestamp is certainly in the
past:

```console runnable
$ cd ~/lab/spanner
$ s1=$(EPS_MS=5 sh tt.sh latest)
$ while [ "$(EPS_MS=5 sh tt.sh after $s1)" != 1 ]; do : ; done
$ echo "T1 committed at $s1"
T1 committed at 1794611847035197208
```

Only now does T2 start. Its commit timestamp, taken at `latest`, is strictly larger than `s1` --
because commit-wait guaranteed the true time had already passed `s1` before T1 returned:

```console runnable
$ cd ~/lab/spanner
$ s2=$(EPS_MS=5 sh tt.sh latest)
$ [ "$s2" -gt "$s1" ] && echo "s2 > s1: real-time order preserved"
s2 > s1: real-time order preserved
```

Contrast it with the broken version: if T1 skipped the wait and returned the instant it picked `s1`,
T2 could start while the true clock was still below `s1` and pick a smaller timestamp. The wait is
the only thing standing between you and that inversion.

```task
id: commit-wait-preserves-order
title: "Commit-wait preserves real-time order"
goal: |
  The setup has written the TrueTime model to `~/lab/spanner/tt.sh` (answering `earliest`, `latest`,
  and `after <ns>`), with epsilon fixed at 5 ms.

  Run two transactions, T1 then T2, where T2 starts only after T1 has committed, and show the
  timestamps come out in real-time order.

  1. T1: assign its commit timestamp `s1 = latest`. Then commit-wait -- spin until `TT.after(s1)`
     returns 1. Capture event `txn1` with `committed=1`.
  2. After the wait, confirm the wait really crossed the uncertainty window: read `earliest` again and
     capture event `wait_done` with `crossed=1` if that earliest is strictly greater than `s1`, else
     `crossed=0`.
  3. T2 starts now: assign `s2 = latest`. Capture event `txn2` with `ordered=1` if `s2` is strictly
     greater than `s1`, else `ordered=0`.

  Each timestamp is transient, so capture the decisions with `cap` rather than re-running the clock in
  a check.
hints:
  - "Commit-wait is `while [ \"$(EPS_MS=5 sh tt.sh after $s1)\" != 1 ]; do : ; done` -- the same spin as TT.after going true."
  - "Take s1 and s2 both from `EPS_MS=5 sh tt.sh latest`; they are the commit timestamps."
  - "`cap txn2 ordered=$([ \"$s2\" -gt \"$s1\" ] && echo 1 || echo 0)` records the order test."
  - "Assert with `assert-evidence txn2 --where ordered=1` and `assert-evidence wait_done --where crossed=1`."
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
  - name: "T1 committed"
    run: assert-evidence txn1 --where committed=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "commit-wait held until the commit timestamp was certainly in the past"
    run: assert-evidence wait_done --where crossed=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "T2 (started after T1 committed) got a strictly larger timestamp"
    run: assert-evidence txn2 --where ordered=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/spanner
  s1=$(EPS_MS=5 sh tt.sh latest)
  while [ "$(EPS_MS=5 sh tt.sh after $s1)" != 1 ]; do : ; done
  cap txn1 committed=1
  e=$(EPS_MS=5 sh tt.sh earliest)
  cap wait_done crossed=$([ "$e" -gt "$s1" ] && echo 1 || echo 0)
  s2=$(EPS_MS=5 sh tt.sh latest)
  cap txn2 ordered=$([ "$s2" -gt "$s1" ] && echo 1 || echo 0)
```

```console runnable
$ rm -rf ~/lab/spanner
```

Commit-wait is the smallest idea in this module and the one that does all the work. It converts
TrueTime's honesty about uncertainty into a hard ordering guarantee by spending uncertainty as
latency: pick the latest possible time, then wait out the interval so the timestamp is unambiguously
in everyone's past. The guarantee is free of coordination and the cost is exactly `2 * epsilon`,
which is why the last lesson of the module asks the obvious follow-up -- what, precisely, does buying
a tight epsilon get you, and what would a loose one take away.

```quiz
id: cw-rule
question: "What are the two steps a Spanner transaction takes at commit, in order?"
options:
  - text: "Assign commit timestamp s = TT.now().latest, then hold the locks and wait until TT.after(s) is true before releasing and returning"
    correct: true
  - text: "Wait one epsilon, then assign s = TT.now().earliest and return immediately"
    correct: false
  - text: "Assign s = TT.now().earliest, then broadcast s to every other datacenter and wait for acknowledgements"
    correct: false
  - text: "Set the local clock to s, then release locks as soon as the write is durable"
    correct: false
explain: "The commit timestamp is taken at latest, the largest the true time could be, so it is at least the true time at commit. Then commit-wait holds the locks until TT.after(s) -- until earliest has climbed past s -- which means the true time is certainly past s everywhere before the commit is reported done. No messages are sent and no clock is set; the whole protocol is a rule about when the commit is allowed to return. Those two steps, latest then wait, are what produce external consistency."
```

```quiz
id: cw-why-safe
question: "Why does waiting until TT.after(s) before returning guarantee that a later transaction gets a larger timestamp?"
options:
  - text: "When the wait ends, the true time is certainly past s everywhere, so any transaction that starts afterward reads a TrueTime interval entirely above s and its own latest exceeds s"
    correct: true
  - text: "Because TT.after(s) resets every other node's clock to s, forcing later timestamps to be larger"
    correct: false
  - text: "Because the wait sends s to the next transaction, which adds one to it"
    correct: false
  - text: "It does not guarantee that; later transactions can still pick a smaller timestamp if their clock is behind"
    correct: false
explain: "The guarantee is purely about true time. Setting s = latest makes s at least the true time at commit; waiting until earliest > s makes the true time certainly past s before the locks release. So a transaction that starts after the commit returned is starting at a true time above s, and its TT.now() interval -- bounded by the same epsilon -- lies entirely above s, so the latest it picks as its own commit timestamp is strictly greater. No clocks are set and no messages flow; the ordering falls out of the interval guarantee plus the wait."
```

```quiz
id: cw-two-epsilon
question: "Commit-wait lasts about 2 * epsilon. What does that imply for Spanner?"
options:
  - text: "Write latency and lock-hold time are proportional to clock uncertainty, so keeping epsilon small (single-digit milliseconds) is what makes external-consistency writes affordable"
    correct: true
  - text: "Writes always take exactly 2 ms regardless of the clocks"
    correct: false
  - text: "The wait is dominated by network round trips, so epsilon barely matters"
    correct: false
  - text: "Reducing epsilon has no effect on latency; it only improves read consistency"
    correct: false
explain: "You add epsilon to reach latest and burn another epsilon waiting for earliest to pass it, so the wait is about 2 * epsilon, and the locks are held the whole time, which stretches contention too. That makes the commit cost of external consistency directly proportional to how uncertain the clocks are. A fleet with second-scale uncertainty would commit-wait two seconds per write -- correct but unusable -- which is exactly why Spanner invested in GPS and atomic time masters to pin epsilon into the low milliseconds. The next lesson is this trade-off in full."
```

```quiz
id: cw-no-wait
question: "Suppose a transaction skipped commit-wait and returned the instant it picked s = latest. What could go wrong?"
options:
  - text: "A transaction starting on a remote machine whose true clock had not yet reached s could pick a smaller timestamp, inverting the real-time order and breaking external consistency"
    correct: true
  - text: "Nothing -- s was taken at latest, so it is already safe without waiting"
    correct: false
  - text: "The write would be lost, because locks were released too early"
    correct: false
  - text: "Reads would deadlock, because no timestamp is ever certainly in the past"
    correct: false
explain: "Taking s = latest makes s at least the true time at commit, but returning immediately leaves a window up to 2 * epsilon wide during which the true time on some machine is still below s. A transaction that starts in that window reads a clock that has not reached s and can pick a commit timestamp below s, even though it started in real time after the first transaction finished -- a direct inversion of real-time order. Commit-wait exists precisely to close that window: by the time the first transaction returns, no machine's true time is still below s."
```
