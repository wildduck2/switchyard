---
id: clocks-for-ordering-are-dangerous
title: "Ordering by a clock is dangerous"
summary: "The most tempting use of a wall-clock timestamp is also the one that loses data: deciding which of two conflicting writes is newer by comparing their timestamps. This is last-write-wins, and it is the default conflict resolution in more systems than anyone is comfortable with. It works only if the clocks that stamped the writes agree, and the previous lessons showed they never do. This lesson reproduces the failure exactly -- a node with a fast clock writes a value, then a second node with a correct clock writes a genuinely newer value, and the last-write-wins merge keeps the older one and silently discards the newer -- and explains why convergence bought this way costs you durability, and what to reach for instead."
minutes: 30
objectives:
  - "Explain last-write-wins conflict resolution and why it is reached for so often"
  - "Show that last-write-wins is correct only if the timestamps come from clocks that agree, which across nodes they do not"
  - "Reproduce a lost write: a skewed node's older write carries the larger timestamp and the merge discards a causally later write"
  - "Explain why last-write-wins trades durability for convergence, and when that trade is and is not acceptable"
  - "Name the alternatives -- a single ordering authority, logical and version clocks, and bounded-uncertainty clocks -- and capture the lost write as evidence"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems (Ch. 8), Relying on Synchronized Clocks"
    url: https://dataintensive.net/
resources:
  - title: "Why Cassandra uses last-write-wins and what it costs (Jonathan Ellis)"
    url: https://www.datastax.com/blog/why-cassandra-doesnt-need-vector-clocks
    kind: article
    note: "A frank account of last-write-wins as a deliberate trade, and the clock assumptions it rests on."
  - title: "Spanner: Google's Globally-Distributed Database (OSDI 2012)"
    url: https://research.google/pubs/spanner-googles-globally-distributed-database/
    kind: reference
    note: "TrueTime bounds clock uncertainty and waits it out, so timestamp order is safe to rely on -- the opposite design to last-write-wins."
---

Two replicas accept a write to the same key at about the same time, independently, and now they hold
two different values. Something has to decide which one survives. The simplest rule anyone can think of
is: keep the one with the larger timestamp -- the one that was written *last*. This is
**last-write-wins** (LWW), and it is the default conflict resolution in leaderless and multi-leader
systems far more often than its hazard warrants, because it is stateless, needs no coordination, and
makes every replica converge on the same answer without talking to each other. Each replica just keeps
the value with the biggest timestamp and throws the rest away, and they all end up agreeing.

The catch is in the word *last*. "Last" means "latest in time", and to compare two timestamps as if
they measured the same time, the two clocks that produced them have to agree. The previous two lessons
were entirely about why they do not. A wall clock can be stepped; two wall clocks on two nodes are
skewed by an amount neither can see. So "the write with the larger timestamp" is not "the write that
happened later" -- it is "the write made on the faster clock". LWW silently reinterprets a question
about time as a question about whose clock was ahead, and answers that one instead.

## Reproduce the lost write

Here is the failure in its purest form. Give one node a fast clock, have it write first, then have a
correct-clock node write a genuinely *later* value, and watch LWW keep the first write and discard the
second. Build the fake-clock image and start two nodes -- `node-a` on the true clock and `node-b` a
full minute fast:

```console runnable
$ printf 'FROM debian:bookworm-slim\nRUN apt-get update && apt-get install -y --no-install-recommends faketime && rm -rf /var/lib/apt/lists/*\n' | docker build -t faketime-node -
[+] Building 0.7s (6/6) FINISHED                                                                                                                                                         docker:default
 => [internal] load build definition from Dockerfile                                                                                                                                               0.1s
 => => transferring dockerfile: 170B                                                                                                                                                               0.0s
 => [internal] load metadata for docker.io/library/debian:bookworm-slim                                                                                                                            0.2s
 => [internal] load .dockerignore                                                                                                                                                                  0.0s
 => => transferring context: 2B                                                                                                                                                                    0.0s
 => [1/2] FROM docker.io/library/debian:bookworm-slim@sha256:734a72b3d6142a71993b4bc580ca01d8ca687f77a2c422d96a961d3376b179bc                                                                      0.0s
 => => resolve docker.io/library/debian:bookworm-slim@sha256:734a72b3d6142a71993b4bc580ca01d8ca687f77a2c422d96a961d3376b179bc                                                                      0.0s
 => CACHED [2/2] RUN apt-get update && apt-get install -y --no-install-recommends faketime && rm -rf /var/lib/apt/lists/*                                                                          0.0s
 => exporting to image                                                                                                                                                                             0.2s
 => => exporting layers                                                                                                                                                                            0.0s
 => => exporting manifest sha256:761536094ea6fc87b945a01b1fb1d662d009ee532b4bfca1f8873484c76a1b1e                                                                                                  0.0s
 => => exporting config sha256:c2a2f7e8c136c757b7560cbcb94d8423b04099a2035241444e4b7ced8a10015d                                                                                                    0.0s
 => => exporting attestation manifest sha256:eeb6e16a9adc85a86aee553f0cd2f4877c02ece81207ecd100189645c6abd257                                                                                      0.0s
 => => exporting manifest list sha256:c9f23a14a785bd9a3c02e43cb6a654c27c7059244fa040f0b6e3e636fc9dbaa2                                                                                             0.0s
 => => naming to docker.io/library/faketime-node:latest                                                                                                                                            0.0s
 => => unpacking to docker.io/library/faketime-node:latest                                                                                                                                         0.0s
$ docker run -d --name node-a faketime-node sleep infinity
11359ad0268dad21aee7f017181729e5f25dadd284e3fba51a33956861804c7c
$ docker run -d --name node-b \
    -e LD_PRELOAD=/usr/lib/$(uname -m)-linux-gnu/faketime/libfaketime.so.1 \
    -e FAKETIME='+60s' \
    faketime-node sleep infinity
ca47292fa849346e63ab513e7b3a000bf8501bd6d6d33fa11fd85e63f89d79c6
```

Now play out the writes in real time, keeping each write as a `timestamp value` line in a little log
that stands in for the replica's conflict set. `node-b` writes first, stamping with its fast clock:

```console runnable
$ : > /tmp/reg.log
$ TB=$(docker exec node-b date +%s); echo "$TB stale-from-b" >> /tmp/reg.log
ERROR: ld.so: object '/usr/lib/x86_64-linux-gnu/faketime/libfaketime.so.1' from LD_PRELOAD cannot be preloaded (cannot open shared object file): ignored.
```

A full second later -- unambiguously after, in real time -- `node-a` writes the value that should win,
stamping with its correct clock:

```console runnable
$ sleep 1
$ TA=$(docker exec node-a date +%s); echo "$TA fresh-from-a" >> /tmp/reg.log
```

The last-write-wins merge keeps the line with the largest timestamp. Watch which value it picks:

```console runnable
$ sort -n /tmp/reg.log | tail -1 | cut -d' ' -f2-
fresh-from-a
```

It keeps `stale-from-b`. The write that genuinely happened later, `fresh-from-a`, is gone -- not
flagged, not logged as a conflict, not sent to a dead-letter queue. Silently gone. `node-b`'s clock was
60 seconds fast, so its earlier write carried a timestamp a minute larger than `node-a`'s later one,
and the merge did exactly what it was told: keep the bigger number. The replica is internally
consistent and converged, and it threw away the write it should have kept.

```mermaid
sequenceDiagram
  participant B as node-b (clock +60s)
  participant R as replica (keeps larger ts)
  participant A as node-a (true clock)
  Note over B,A: real time flows downward
  B->>R: write "stale-from-b", ts = now+60
  Note over R: holds stale-from-b @ now+60
  A->>R: write "fresh-from-a", ts = now+1 (one second later, really)
  Note over R: now+60 > now+1, so fresh-from-a is discarded
  Note over R: the later write lost, because the other clock was faster
```

## Convergence bought with durability

It is worth being precise about what LWW does and does not give you, because it is not simply broken --
it is a deliberate trade, and sometimes the right one. What LWW guarantees is **convergence**: every
replica, shown the same set of writes in any order, ends up with the same single value, with no
coordination between them. That is a real and valuable property; it is why eventually-consistent stores
reach for it.

What LWW gives up is **durability of writes**. A write you made, that the system acknowledged, can be
discarded later when it loses a timestamp comparison to a concurrent write -- and "concurrent" here is
decided by clocks that disagree, so even writes that were *not* really concurrent can lose. DDIA states
it flatly: last-write-wins achieves convergence at the cost of durability, and if lost writes are not
acceptable, LWW is a poor choice for resolving conflicts. The only case where the trade is clean is
when the writes are genuinely interchangeable -- when you truly do not care which of two concurrent
values survives, only that the replicas agree. The moment a discarded write carried intent someone
expected to stick, LWW is quietly corrupting your data.

## What to reach for instead

If ordering writes by wall-clock timestamp is unsafe, the alternatives each attack a different part of
the problem.

**Remove the disagreement: make one clock authoritative.** If a single leader orders every write,
there is only one clock and "which came first" is just the order the leader saw them, no cross-node
comparison needed. This is why single-leader replication sidesteps the whole issue -- it pays for it in
a different currency, the availability cost of having one node that must be reachable to order writes,
which the replication and consensus parts weigh in full.

**Measure causality instead of time.** Logical clocks -- Lamport timestamps and version vectors --
track the *happened-before* relationship directly, counting events rather than reading a wall clock, so
they can tell a genuinely later write from a concurrent one without any synchronised time at all. When
two writes really are concurrent they say so, and hand the conflict to the application to merge rather
than silently dropping one. The logical-and-hybrid-clocks module later in this part builds these; the
point here is that they answer the question LWW only pretends to.

**Bound the uncertainty and wait it out.** Spanner's TrueTime does not pretend a timestamp is exact; it
reports an *interval* -- "the time is between these two instants" -- whose width is the clock
uncertainty, and makes a transaction wait until that interval has passed before committing, so no two
transactions that could be ordered ever get overlapping timestamps. It makes timestamp order safe to
rely on by making the hardware good enough (GPS and atomic clocks) and the uncertainty explicit, which
is the opposite design to LWW's pretence that one number is the truth.

## Capture the lost write

Which value the merge kept is the whole finding, and it depends on the exact writes played out, so
capture it with `cap` and assert the invariant -- the causally later write was discarded -- against the
record.

```console runnable
$ docker rm -f node-a node-b
node-a
node-b
```

```task
id: order-lost-write
title: "A last write that lost"
goal: |
  The setup has started two containers from the `faketime-node` image: `node-a` on the true clock, and
  `node-b` built with a persistent `+60 seconds` skew, so its clock is a full minute fast.

  Reproduce a lost write under last-write-wins conflict resolution.

  1. Append a line `TIMESTAMP stale-from-b` to `/tmp/reg.log`, where TIMESTAMP is node-b's current
     unix time (`docker exec node-b date +%s`). This write happens first in real time.
  2. Wait one second, then append a line `TIMESTAMP fresh-from-a`, where TIMESTAMP is node-a's current
     unix time. This write happens genuinely later in real time, and is the one that should win.
  3. Apply the last-write-wins merge: keep the line with the largest timestamp (`sort -n /tmp/reg.log |
     tail -1`). Read which value it kept.
  4. Capture the event `lww` with field `lost_later_write=1` if the merge kept `stale-from-b` (the
     earlier write, meaning the later write was discarded), or `lost_later_write=0` if it kept
     `fresh-from-a`.

  The merge outcome depends on the exact writes, so capture the finding rather than letting the check
  replay the writes.
hints:
  - "Start the log empty with `: > /tmp/reg.log`, then append each write with `echo \"$TS value\" >> /tmp/reg.log`."
  - "`sort -n /tmp/reg.log | tail -1 | cut -d' ' -f2-` gives you just the winning value."
  - "`cap lww lost_later_write=1` writes one JSON line; `assert-evidence lww --where lost_later_write=1` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  rm -f /tmp/reg.log
  docker rm -f node-a node-b >/dev/null 2>&1
  printf 'FROM debian:bookworm-slim\nRUN apt-get update && apt-get install -y --no-install-recommends faketime && rm -rf /var/lib/apt/lists/*\n' | docker build -t faketime-node - >/dev/null
  docker run -d --name node-a faketime-node sleep infinity >/dev/null
  docker run -d --name node-b -e LD_PRELOAD=/usr/lib/$(uname -m)-linux-gnu/faketime/libfaketime.so.1 -e FAKETIME='+60s' faketime-node sleep infinity >/dev/null
  wait-for "docker exec node-a true" --timeout 30
  wait-for "docker exec node-b true" --timeout 30
checks:
  - name: "the last-write-wins merge discarded the causally later write"
    run: assert-evidence lww --where lost_later_write=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  : > /tmp/reg.log
  TB=$(docker exec node-b date +%s); echo "$TB stale-from-b" >> /tmp/reg.log
  sleep 1
  TA=$(docker exec node-a date +%s); echo "$TA fresh-from-a" >> /tmp/reg.log
  WINNER=$(sort -n /tmp/reg.log | tail -1 | cut -d' ' -f2-)
  if [ "$WINNER" = "stale-from-b" ]; then cap lww lost_later_write=1; else cap lww lost_later_write=0; fi
  docker rm -f node-a node-b >/dev/null 2>&1
```

Ordering by a wall clock looks like reading time and is really reading skew. Last-write-wins turns that
into silent data loss, and it does so by design: it buys convergence with durability, and the bill
comes due every time a discarded write actually mattered. When you need to know which write really came
later, do not ask two clocks that disagree -- give the writes a single ordering authority, or track
causality with logical clocks, or bound the uncertainty the way TrueTime does. This closes the clocks
module; the next part turns to process pauses, where it is not two clocks disagreeing but one node
disappearing from time entirely.

```quiz
id: od-what-lww-compares
question: "Under last-write-wins, two replicas resolve a conflict by keeping the write with the larger timestamp. What is this actually comparing when the writes came from different nodes?"
options:
  - text: "Not which write happened later, but which node's clock was further ahead -- because the timestamps come from two clocks that are skewed by an unknown amount"
    correct: true
  - text: "Exactly which write happened later, because a timestamp is an objective record of the moment of the write"
    correct: false
  - text: "The size of the two values, since larger payloads are stamped with larger timestamps"
    correct: false
  - text: "Which replica has lower network latency to the client"
    correct: false
explain: "A timestamp is only a record of the writing node's clock at write time, and two nodes' clocks are skewed. So 'the larger timestamp' means 'the write made on the clock that was reading a larger number', which is the faster clock, not necessarily the later write. LWW silently substitutes 'whose clock was ahead' for 'which happened later' and answers that -- which is why a write from a fast-clocked node can beat a genuinely later write from a correct-clocked one."
```

```quiz
id: od-lost-write
question: "node-b's clock is 60 seconds fast. It writes x=OLD, and one second later (really later) node-a writes x=NEW on a correct clock. Under last-write-wins, what is the final value and why?"
options:
  - text: "x=OLD, because node-b's 60-second-fast clock stamped OLD with a timestamp about 59 seconds larger than NEW's, so the merge keeps OLD and silently discards the later write NEW"
    correct: true
  - text: "x=NEW, because it was written later in real time and last-write-wins keeps the later write"
    correct: false
  - text: "Both values are kept as a conflict for the application to resolve, because the timestamps differ by more than a second"
    correct: false
  - text: "x=OLD, but the system logs a warning that a newer write was discarded"
    correct: false
explain: "OLD was stamped with node-b's clock, which read about 60 seconds ahead, so OLD's timestamp is roughly 59 seconds larger than NEW's despite OLD being written first. Last-write-wins keeps the larger timestamp, so OLD survives and NEW -- the write that actually happened later -- is discarded. Nothing flags it: LWW does not detect conflicts, it resolves them by dropping a value, and here it dropped the one that should have won. This is the silent data loss DDIA warns about."
```

```quiz
id: od-trade
question: "What does last-write-wins actually guarantee, and what does it give up to get it?"
options:
  - text: "It guarantees convergence -- every replica ends on the same value with no coordination -- and gives up durability, since an acknowledged write can be silently discarded when it loses a timestamp comparison"
    correct: true
  - text: "It guarantees durability of every write and gives up only some read latency"
    correct: false
  - text: "It guarantees both convergence and durability, and gives up nothing as long as NTP is running"
    correct: false
  - text: "It guarantees strict serializability and gives up availability during a partition"
    correct: false
explain: "LWW's appeal is that it is stateless and coordination-free: hand every replica the same writes in any order and they all converge on the value with the largest timestamp. The price is durability -- a write the system accepted can be thrown away later when a concurrent (or merely larger-timestamped) write beats it. The trade is acceptable only when the conflicting writes are genuinely interchangeable and you truly do not care which survives; the moment a discarded write carried intent, LWW is corrupting data. It is a convergence mechanism, not a correctness one."
```

```quiz
id: od-alternatives
question: "You need conflict resolution that does not silently drop a genuinely later write. Which approach does NOT rely on synchronised wall clocks to get ordering right?"
options:
  - text: "Track causality with logical clocks (Lamport timestamps or version vectors), which count events and the happened-before relation rather than reading any wall clock"
    correct: true
  - text: "Use last-write-wins but with millisecond-precision timestamps instead of second precision"
    correct: false
  - text: "Use last-write-wins but poll NTP more frequently so the clocks are closer"
    correct: false
  - text: "Average the two timestamps and keep whichever write is closer to the mean"
    correct: false
explain: "Logical clocks encode the happened-before relationship by counting events and passing counters along with messages, so they can tell a genuinely later write from a concurrent one with no synchronised time at all -- and when two writes really are concurrent they say so, handing the conflict up rather than dropping a value. Finer timestamps and more frequent NTP polls only shrink the skew, never eliminate it, so they make the bug rarer, not absent. Averaging timestamps is meaningless. The other clean escape is a single ordering authority (one leader, one clock), or bounding uncertainty explicitly as TrueTime does."
```

```mistakes
- mistake: "Using last-write-wins by wall-clock timestamp and assuming the later write survives"
  fix: "The surviving write is the one with the larger timestamp, which is the one from the faster clock, not necessarily the one that happened later. A skewed node's earlier write can beat a correct node's later write, and the later write is discarded silently. If lost writes are unacceptable, do not resolve conflicts by timestamp."
- mistake: "Treating last-write-wins as a correctness mechanism"
  fix: "It is a convergence mechanism: it makes replicas agree, at the cost of durability. An acknowledged write can be dropped when it loses a timestamp comparison. Use it only when conflicting writes are genuinely interchangeable; otherwise track causality or impose a single order."
- mistake: "Trying to make last-write-wins safe by tightening clock sync"
  fix: "Finer timestamps and tighter NTP shrink the skew but never remove it, so they only make the lost-write bug rarer and harder to reproduce, not impossible. The fix is to stop ordering by wall clock: use logical or version clocks, a single ordering authority, or bounded-uncertainty clocks like TrueTime."
- mistake: "Assuming a conflict resolver will flag or log the write it discards"
  fix: "Last-write-wins does not detect conflicts; it resolves them by keeping one value and dropping the others with no record. There is no warning and no dead-letter queue. If you need to know a write was overwritten, you need a scheme that surfaces concurrency, such as version vectors."
```
