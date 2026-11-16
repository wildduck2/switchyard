---
id: fault-injection-beyond-jepsen
title: "Fault injection beyond Jepsen"
summary: "Jepsen taught the field a method: run a real system, have a nemesis inject faults while a workload runs, record the history of what actually happened, and then check that history against a property the system claims to hold. This lesson builds a tiny version of that loop by hand so the parts are visible. You inject the three faults that break distributed systems -- a network partition with netsim, a process pause with docker pause, and clock skew in userspace -- against a hand-rolled replicated register, capture the anomaly each one produces, and assert the property it violated. Then we name the limit that the rest of the module exists to fix: a found violation that you cannot reliably reproduce."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Describe the Jepsen loop -- nemesis, workload, recorded history, property checker -- and what each part is for"
  - "Inject a network partition with netsim and show it produces a stale read against a replicated register"
  - "Inject a process pause with docker pause and show a resumed node serving data it missed"
  - "Inject clock skew in userspace and show a last-write-wins register lose a newer write to a node with a fast clock"
  - "Capture each anomaly as evidence and assert the invariant it violated, rather than racing the live fault"
  - "Explain why a fault found this way is real but not reliably reproducible, and why that is the problem the next lessons solve"
sources:
  - title: "Jepsen: distributed systems safety analysis"
    url: https://jepsen.io/
  - title: "Jepsen analyses"
    url: https://jepsen.io/analyses
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
resources:
  - title: "Elle: finding isolation violations in a recorded history"
    url: https://github.com/jepsen-io/elle
    kind: tool
  - title: "Kyle Kingsbury -- Jepsen talk (strange loop)"
    url: https://www.youtube.com/watch?v=tpHRLq5Ys1w
    kind: video
---

A test that passes on a healthy network tells you almost nothing about a distributed system, because
a healthy network is the one case the system was obviously built to handle. The interesting behaviour
lives in the faults: the partition, the pause, the clock that disagrees. The question is how you test
*those* without waiting for them to happen in production at 3am.

The answer the field settled on is **fault injection**: you cause the fault on purpose, in a
controlled environment, while a workload runs, and you check that the system still kept its promises.
Kyle Kingsbury's Jepsen made this into a discipline and, more importantly, into a shape you can reuse.
Every Jepsen test has four parts, and it is worth learning them as parts because you will build each
one yourself in this module:

- A **generator**: the workload. A stream of operations -- reads, writes, compare-and-sets -- issued
  by several clients at once, so the system is actually under concurrent load when the fault lands.
- A **nemesis**: the fault injector. It partitions the network, pauses processes, skews clocks, kills
  nodes -- and then heals, on a schedule interleaved with the workload.
- A **history**: the recording. Every operation's invocation and completion, in the order they really
  happened, written down as the single source of truth about the run.
- A **checker**: the property. After the run, it reads the history and asks whether it is consistent
  with what the system claimed -- linearizable, or serializable, or just "no write was lost". If not,
  it produces the counterexample.

The deep idea is the separation between the last two. You do not check correctness *while* the system
runs, in the middle of the race. You record what happened and check the record afterwards, against a
property stated independently of the implementation. That is the same capture-then-assert discipline
this whole course uses, and it is why a Jepsen result is a counterexample you can study rather than a
flaky red light.

```mermaid
flowchart LR
  G[Generator<br/>concurrent workload] --> SUT[System under test]
  N[Nemesis<br/>partition / pause / skew] -->|injects faults| SUT
  SUT -->|every op invoke+complete| H[(History)]
  H --> C{Checker<br/>property holds?}
  C -->|yes| OK[No violation found]
  C -->|no| CE[Counterexample]
```

This lesson builds a deliberately small version of that loop. The system under test is a replicated
register we control completely, so there is no mystery about what *should* happen -- which lets us
focus on the three faults that a nemesis injects and the anomaly each one produces. The three are the
three from the trouble-with-distributed-systems part: a network that drops messages, a process that
stops without dying, and a clock that lies.

## The system under test

The register is as simple as a replicated thing can be: two nodes, each holding a value in a file, and
a client that writes to both and can read from either. On a healthy network, a write reaches both, so a
read from either node sees it. That is the property -- **read-your-writes**: after a write completes,
any read returns that write or something newer, never something older. Start the two nodes on a network
of their own.

```console runnable
$ docker network create reg
1de597658d51d3fc6d4d5e0e925c1c5d0b255092cfada8840aa5c39a72da63c4
$ docker run -d --name n1 --network reg --cap-add NET_ADMIN -w /d nicolaka/netshoot:v0.13 sh -c 'echo init > val; tail -f /dev/null'
ab83f200b72a7886a4c27a78365bf5875105e25add888d8deb4468d7ca116549
$ docker run -d --name n2 --network reg --cap-add NET_ADMIN -w /d nicolaka/netshoot:v0.13 sh -c 'echo init > val; tail -f /dev/null'
7107e8d937fb49671b46fb1d859dc73d4deb1d4eb1c2c915533c23c9f826b9e5
```

Do not sleep and hope; wait for both nodes to be ready with a bounded poll that gives up loudly.

```console runnable
$ wait-for "docker exec n1 cat /d/val" --timeout 30
$ wait-for "docker exec n2 cat /d/val" --timeout 30
```

A write is "set this value on both nodes"; a read is "read it from one node". With the network intact,
a write followed by a read from either node sees the write:

```console runnable
$ docker exec n1 sh -c 'echo v1 > /d/val'
$ docker exec n2 sh -c 'echo v1 > /d/val'
$ docker exec n1 cat /d/val
v1
$ docker exec n2 cat /d/val
v1
```

Both return `v1`. That is the whole system working. Now the nemesis.

## Fault one: a partition drops the write to one replica

The first fault is the one you met in Part 0: `netsim partition` cuts traffic in both directions
between two containers, leaving everything else alone. Partition the client's path to `n2` -- here we
model that by cutting `n2` off and letting the write to it fail -- then write `v2`. The write to `n1`
lands; the write to `n2` cannot be delivered. The nemesis has produced a replica that silently missed
an update.

```console runnable
$ netsim partition n1 n2
netsim: partitioned n1<->n2
$ docker exec n1 sh -c 'echo v2 > /d/val'
$ docker exec n1 cat /d/val
v2
$ docker exec n2 cat /d/val
v1
```

`n1` says `v2`; `n2` says `v1`. A client that wrote `v2`, saw it acknowledged by `n1`, and then read
from `n2` gets `v1` -- an older value than its own completed write. That is a read-your-writes
violation, and it is exactly the stale read a quorum is supposed to prevent and a naive two-replica
scheme does not. Heal the partition when you are done so the next fault starts from a clean network.

```console runnable
$ netsim heal n1 n2
netsim: healed n1<->n2
```

## Fault two: a pause makes a node miss updates without dying

A partition is honest -- the message visibly fails to arrive. The nastier fault is a node that is
neither up nor down. The classic cause is a stop-the-world garbage collection pause, or the kernel
descheduling a process under memory pressure: the process is frozen, its clock does not advance, it
answers nothing, and then -- seconds later -- it wakes up exactly where it left off, with no idea that
time passed. `docker pause` reproduces this precisely, because it freezes the processes in a container
with `SIGSTOP` rather than killing them.

Pause `n2`, write `v3` to the running `n1` while `n2` is frozen, then unpause `n2` and read from it.

```console runnable
$ docker pause n2
n2
$ docker exec n1 sh -c 'echo v3 > /d/val'
$ docker unpause n2
n2
$ docker exec n2 cat /d/val
v1
```

`n2` returns `v3`? No -- it returns `v1`, the value it held when it was frozen. It missed the write
entirely and, on waking, has no record that anything happened. This is why you cannot treat a paused
node as merely slow: when it resumes it will happily serve stale reads and, worse, if it was a leader
it may still believe it holds the lease it lost while frozen. That last case is the lock-without-fencing
bug from the distributed-locks part, and a pause is how you inject it.

## Fault three: a clock skew corrupts last-write-wins

The third fault needs no network at all. Many systems resolve conflicting writes with
**last-write-wins**: each write carries a timestamp, and the one with the larger timestamp survives.
This is only as trustworthy as the clocks, and clocks drift, run fast, and get stepped by NTP. A node
whose clock is ahead stamps every write with a future time, so its writes beat everyone else's -- even
writes that genuinely happened later. The result is a **lost update**: a newer value silently
overwritten by an older one.

A warning before you inject this one: **do not set the real clock.** The sandbox shares the Docker
VM's kernel clock, and a `date -s` through a privileged path moves time for the whole machine, which
breaks far more than this lesson. The right way to inject clock skew -- and the way real test harnesses
do it -- is in userspace: intercept the call that reads the clock and add an offset, so only the
program under test sees the skew. Here the register's "clock" is a shell function, and the nemesis
skews it by passing an offset.

```console runnable
$ cd ~/lab && rm -f reg
$ put() { v=$1; skew=$2; ts=$(( $(date +%s) + skew )); cur=$(cut -d'|' -f2 reg 2>/dev/null || echo -1); if [ "$ts" -ge "${cur:--1}" ]; then printf '%s|%s\n' "$v" "$ts" > reg; fi; }
$ put new 0
$ put old 100000
$ cut -d'|' -f1 reg
old
```

The register ends holding `old`. The write of `new` happened first and the write of `old` happened
second, but the node writing `old` had a clock 100000 seconds fast, so `old` carries the larger
timestamp and last-write-wins keeps it. The genuinely newer `new` is gone, and nothing anywhere
recorded that a write was lost -- which is what makes clock-skew corruption so hard to find in the
field and so important to inject deliberately in a test.

## Capture the anomaly, assert the invariant

Each fault above was transient -- its effect depended on the exact interleaving of write, fault and
read. If a check tried to observe the stale read live, it would race the nemesis and grade at random.
So, exactly as in Part 0, you **capture** each anomaly as one JSON line with `cap` while it is
happening, and then **assert the invariant** over the captured evidence with `assert-evidence`. The
history is stable even though the moments it records were not; the checker reads the history, not the
live system.

The practice task runs the full loop: it injects the partition, records what each replica held, and
asserts the read-your-writes violation against the captured evidence -- a checker finding a
counterexample, in miniature.

```task
id: fi-stale-read
title: "A nemesis, a history, and a violated property"
goal: |
  The setup has built a two-node replicated register on a network `reg`: containers `n1` and `n2`,
  each holding the value `v1` in `/d/val`, with the network intact. You are the nemesis and the
  checker.

  1. Partition `n1` from `n2` with `netsim partition`.
  2. Write `v2` to `n1` only (the partition is standing in for the write to `n2` being dropped).
  3. Read the value each node now holds. Capture `n1`'s value as event `read_n1` with field
     `val=<value>`, and `n2`'s as `read_n2` with `val=<value>`.
  4. Heal the network with `netsim heal` so the final check can reach both nodes.

  The values are transient and depend on when you read relative to the partition, so capture them to
  evidence with `cap` rather than letting the checks race the live nodes.
hints:
  - "`netsim partition n1 n2` cuts both directions between just those two containers."
  - "Write with `docker exec n1 sh -c 'echo v2 > /d/val'`; read with `docker exec n2 cat /d/val`."
  - "`cap read_n2 val=$(docker exec n2 cat /d/val)` records whatever n2 held into /tmp/evidence.jsonl."
  - "`assert-evidence read_n1 --where val=v2` reads the history back and succeeds only if that line is there."
  - "Heal with `netsim heal n1 n2` at the end."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f n1 n2 >/dev/null 2>&1
  docker network rm reg >/dev/null 2>&1
  docker network create reg >/dev/null
  docker run -d --name n1 --network reg --cap-add NET_ADMIN -w /d nicolaka/netshoot:v0.13 sh -c 'echo v1 > val; tail -f /dev/null' >/dev/null
  docker run -d --name n2 --network reg --cap-add NET_ADMIN -w /d nicolaka/netshoot:v0.13 sh -c 'echo v1 > val; tail -f /dev/null' >/dev/null
  wait-for "docker exec n1 cat /d/val" --timeout 30
  wait-for "docker exec n2 cat /d/val" --timeout 30
checks:
  - name: "n1 took the write while partitioned"
    run: assert-evidence read_n1 --where val=v2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "n2 missed it and held the older value -- the read-your-writes violation"
    run: assert-evidence read_n2 --where val=v1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the network is healed and both nodes are reachable again"
    run: docker exec n2 cat /d/val
    expect: v1
    within: 15
solution: |
  netsim partition n1 n2
  docker exec n1 sh -c 'echo v2 > /d/val'
  cap read_n1 val=$(docker exec n1 cat /d/val)
  cap read_n2 val=$(docker exec n2 cat /d/val)
  netsim heal n1 n2
```

```console runnable
$ docker rm -f n1 n2
n1
n2
$ docker network rm reg
reg
```

## What this method can and cannot do

What you just built is real and valuable: a nemesis that injects the three faults, a history that
records the damage, and a checker that finds the property violation. Scale it up with a real workload
generator, several concurrent clients, and a proper linearizability checker, and you have Jepsen,
which has found serious bugs in nearly every distributed database by exactly this loop.

But sit with how the faults landed. Each one worked because of *timing* -- the pause had to overlap
the write, the skewed write had to arrive in a particular order. In a real Jepsen run those timings
come from a scheduler you do not control: real threads, real network delays, a nemesis firing on a
wall-clock timer. That is the strength -- it exercises schedules you would never think to write by
hand -- and it is the weakness. When a run finds a violation, the schedule that produced it is gone.
You can rerun the test a thousand times and the exact interleaving may never recur. The bug is real;
the reproduction is a lottery.

```mermaid
flowchart TB
  R[Run the test] --> F{Violation?}
  F -->|rarely| BUG[Real bug, but on a schedule you cannot replay]
  F -->|usually| PASS[Green -- which proves nothing, the bad schedule did not recur]
  BUG --> D[Debugging means guessing which timing caused it]
```

This is the gap the rest of the module closes. If the entire world the system runs in -- every message
delivery, every pause, every clock reading, every random choice the nemesis makes -- were driven by a
single seeded pseudo-random number generator, then a run would be a pure function of its seed. A seed
that found a bug would find it again, identically, every time, and you could replay it step by step to
the exact line that broke. That is **deterministic simulation testing**, and it is the next lesson.

```quiz
id: fi-four-parts
question: "In the Jepsen-style loop, what is the role of the history, and why is it separate from the checker?"
options:
  - text: "The history is the recorded sequence of every operation's invocation and completion; the checker reads it afterwards and tests it against a property, so correctness is judged on a stable record rather than in the middle of the live race"
    correct: true
  - text: "The history is a log for humans to read later; the checker ignores it and watches the system live"
    correct: false
  - text: "The history is the list of faults the nemesis injected, and the checker replays them"
    correct: false
  - text: "There is no real separation; the history is just the checker's internal state"
    correct: false
explain: "The point of recording the history and checking it afterwards is to separate two concerns that must not be mixed: observing what happened, and deciding whether it was correct. Checking live would race the system and grade nondeterministically. The history is the single source of truth about the run, written as operations happen, and the checker is a pure function from that history to a verdict and a counterexample. This is the capture-then-assert discipline the whole course uses."
```

```quiz
id: fi-pause-vs-partition
question: "Why is injecting a pause with `docker pause` a different and often nastier fault than a network partition?"
options:
  - text: "A partition visibly drops messages, but a paused node is frozen and then resumes exactly where it left off with no knowledge that time passed, so it can serve stale data or still believe it holds a lease it lost"
    correct: true
  - text: "A pause deletes the container's data, while a partition leaves it intact"
    correct: false
  - text: "A partition is permanent and a pause is temporary, so a pause is always easier to recover from"
    correct: false
  - text: "There is no difference; docker pause is just a slower way to partition a node"
    correct: false
explain: "docker pause freezes the processes with SIGSTOP, modelling a stop-the-world GC pause or the kernel descheduling a process. The node does not die and nothing is refused -- it simply stops, and on waking it has no idea it was gone. That is why a paused node is dangerous: it resumes mid-operation, serves whatever it last held, and if it was a leader it may act on a lease that expired while it slept. A partition at least fails messages visibly; a pause fails silently and then lies by omission."
```

```quiz
id: fi-clock-skew
question: "You want to inject clock skew to test a last-write-wins register. Why must you skew the clock in userspace rather than with `date -s`, and what anomaly are you looking for?"
options:
  - text: "date -s moves the shared kernel clock for the whole machine; skewing in userspace affects only the program under test. The anomaly is a lost update, where a node with a fast clock stamps an older write with a larger timestamp and it overwrites a genuinely newer one"
    correct: true
  - text: "date -s is slower; the anomaly you want is a partition"
    correct: false
  - text: "Userspace skew is only for display; the anomaly is a crash of the register"
    correct: false
  - text: "There is no reason to prefer userspace; the anomaly is a stale read caused by the network"
    correct: false
explain: "The sandbox shares the Docker VM's kernel clock, so date -s moves time for everything and breaks the host, not just the test. Real harnesses skew in userspace -- intercepting the clock read -- so only the system under test sees the lie. The failure last-write-wins exhibits under skew is a lost update: a fast clock makes an older write carry the larger timestamp, so it wins the conflict and the newer write disappears with nothing recording that it was lost. That silence is exactly why clock skew must be injected on purpose."
```

```quiz
id: fi-repro-gap
question: "Your fault-injection run found a real read-your-writes violation. Why can't you count on reproducing it, and what fixes that?"
options:
  - text: "The violation depended on the exact timing of write, fault and read, and that interleaving came from real threads and wall-clock timers you do not control, so rerunning rarely recreates it. Driving the whole world -- deliveries, pauses, clocks, random choices -- from one seeded RNG makes a run a pure function of its seed, so a failing seed reproduces exactly"
    correct: true
  - text: "The violation was not real; a second run proving green shows it was a false positive"
    correct: false
  - text: "You can always reproduce it by running the test more times; there is nothing to fix"
    correct: false
  - text: "Reproduction requires faster hardware so the timings line up"
    correct: false
explain: "A fault found by a real-timing nemesis is genuine, but the schedule that produced it is gone the moment the run ends, because real thread scheduling and wall-clock timers are not under your control. Rerunning samples a different schedule and usually passes -- which proves nothing, since the bad schedule simply did not recur. The fix is to remove real time and real concurrency from the picture: make every nondeterministic choice -- message order, delays, pauses, clock values, the nemesis's own decisions -- a draw from a single seeded PRNG. Then the run is a deterministic function of the seed, and a failing seed replays the identical schedule every time."
```

```mistakes
- mistake: "Testing only on a healthy network and calling the system tested"
  fix: "A healthy network is the one case the system was obviously built for. The behaviour that matters -- stale reads, lost updates, split brain -- only appears under faults. Inject the partition, the pause and the clock skew on purpose; a green run without a nemesis tells you almost nothing about how the system fails."
- mistake: "Checking correctness live, in the middle of the fault"
  fix: "Whether a given read is stale depends on the exact instant it runs relative to the fault, so a live check races the nemesis and grades at random. Capture each operation's result to a history as it happens, then run the checker over the recorded history afterwards. Observing and judging are separate concerns and must not be mixed."
- mistake: "Treating a paused node as merely slow"
  fix: "A pause is not a slowdown. A frozen node answers nothing, its clock stops, and when it resumes it has no idea time passed -- so it serves stale reads and may still act on a lease it lost. docker pause injects exactly this. Design and test for the resumed-from-the-dead case, not just for latency."
- mistake: "Injecting clock skew with date -s"
  fix: "The sandbox shares the Docker VM kernel clock, so date -s moves time for the whole machine and breaks far more than your test. Skew in userspace so only the program under test sees the wrong time, which is also how real harnesses do it and how you keep the fault contained."
- mistake: "Believing a passing fault-injection run means the bug is gone"
  fix: "A real-timing nemesis samples a different schedule every run, so a green run usually just means the bad interleaving did not recur, not that it was fixed. Until the schedule is deterministic, absence of a violation is weak evidence. Deterministic simulation, in the next lessons, turns a found bug into one you can reproduce on demand and prove fixed."
```

With the loop in your hands and its one real weakness named, the fix is a change of world: stop
running against real time and real threads, and run against a simulated world whose every event is a
draw from a seed. That is where we go next.
