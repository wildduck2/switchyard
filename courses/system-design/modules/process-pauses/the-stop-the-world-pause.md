---
id: the-stop-the-world-pause
title: "The stop-the-world pause"
summary: "A process does not have to crash to disappear. A garbage collector, a hypervisor migrating the VM, an overloaded scheduler, a page fault into swapped-out memory -- any of them can freeze every thread in a process for seconds while real time keeps moving, and the process runs no code the whole time. From inside the freeze no time passed; from outside it looks exactly like a dead node. This lesson induces a long pause in one node with docker pause, which uses the same kernel freezer a hypervisor does, and shows the rest of the cluster declare the node dead and reorganize without it. When the node resumes it is a zombie: it still believes the role it had before the freeze, while the world has moved on. You capture the stall and the takeover as evidence and assert the invariants, because the timing is a race you must never grade live."
minutes: 32
objectives:
  - "Name the real causes of a stop-the-world pause: garbage collection, hypervisor steal, scheduler starvation, swap, and a stopped process"
  - "Induce a long pause in one node with docker pause and show the process ran no code while real time moved on"
  - "Show the rest of the cluster declare the paused node dead and reorganize without it"
  - "Explain why the resumed node is a zombie that still believes its pre-pause role"
  - "Capture the stall and the takeover as evidence and assert the invariants rather than racing the live timing"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 8: The Trouble with Distributed Systems (Process Pauses)"
    url: https://dataintensive.net/
  - title: "Site Reliability Engineering -- Addressing Cascading Failures"
    url: https://sre.google/sre-book/addressing-cascading-failures/
resources:
  - title: "docker pause"
    url: https://docs.docker.com/reference/cli/docker/container/pause/
    kind: docs
    note: "Freezes every process in a container through the freezer cgroup, the same mechanism a hypervisor uses to deschedule a VM."
  - title: "Java HotSpot VM garbage collection tuning guide"
    url: https://docs.oracle.com/en/java/javase/17/gctuning/index.html
    kind: guide
    note: "Where multi-second stop-the-world pauses come from in practice, and why bounding them is a whole discipline."
---

A node can leave the cluster without dying. This is the fact that the single-box world never had to
teach you, and it is the one that process pauses are about. On your laptop a function that is running
is running: it holds the CPU, it makes progress, and the only way it stops is if the whole process
dies. A distributed node has a third behaviour between running and dead, and it is the dangerous one:
**frozen**. Every thread stopped, no instruction executing, memory intact, and the wall clock outside
ticking on without it.

The causes are mundane and everywhere. A **garbage collector** doing a full collection stops every
application thread -- "stop the world" -- while it walks the heap; on a large heap under an old
collector that is routinely hundreds of milliseconds and occasionally many seconds. A **hypervisor**
pausing your VM to live-migrate it, or simply because a noisy neighbour is stealing the physical CPU,
freezes the whole guest. The **OS scheduler** on an overloaded box can starve a process of the CPU for
a long time. A **page fault** into memory that was swapped to disk blocks the faulting thread on IO
that can take seconds if the disk is thrashing. A laptop lid closing, a `SIGSTOP` from a debugger, a
`kill -STOP` from a careless operator -- all of them do the same thing. The process is not told. It
does not get a callback saying "you were frozen for four seconds." It simply resumes mid-instruction,
and its next line of code runs as if the gap never happened.

```mermaid
stateDiagram-v2
  [*] --> Running
  Running --> Frozen: GC / hypervisor / scheduler / swap / SIGSTOP
  Frozen --> Running: resumed
  note right of Frozen
    every thread stopped
    runs zero instructions
    wall clock keeps moving
    no notification on either edge
  end note
  note left of Running
    on resume: continues the exact
    instruction it was on, unaware
    that any time has passed
  end note
```

Here is why this belongs in the chapter on the trouble with distributed systems and not in a chapter
on performance. A pause is indistinguishable, from any other node, from a crash. You already know, from
detecting a dead node, that a dead node and a slow node produce the same silence. A frozen node is the
sharpest form of that: it is maximally slow -- it will answer in four seconds, or ten, or never, and
nothing it or you can do narrows the range. So the rest of the cluster, which cannot wait forever,
does the only thing it can: it starts a timer, and when the timer expires it assumes the node is dead
and reorganizes around the hole. That reorganization is correct and necessary. The problem is the node
that was only frozen, which wakes up into a cluster that has already written it off.

## A heartbeat, and the detector that gives up on it

Build the smallest cluster that can show this: a worker that proves it is alive by advancing a
heartbeat once a second, and a standby that is ready to take over. Both share a volume so the standby
(and you) can read the worker's heartbeat without having to talk to the worker over the network.

```console runnable
$ docker volume create beat
beat
$ docker run -d --name worker  -v beat:/beat alpine:3.21 \
    sh -c 'i=0; while true; do i=$((i+1)); echo $i > /beat/hb; sleep 1; done'
03326d40a3f567751f9fb07687ca347a43f00a4a21bf7c1b2b40b8b5d2056c51
$ docker run -d --name standby -v beat:/beat alpine:3.21 tail -f /dev/null
6fa7fcebb8f28910bd4e07577d75e7835314bdb99c22630c95fee8428418c963
```

Wait for the first heartbeat to land rather than sleeping and hoping. The standby is not frozen, so it
can read the shared file for you:

```console runnable
$ wait-for "docker exec standby test -s /beat/hb" --timeout 30
```

With the worker healthy, the counter climbs once a second. Read it, wait, read it again, and it has
moved:

```console runnable
$ docker exec standby cat /beat/hb
1
$ sleep 2
$ docker exec standby cat /beat/hb
3
```

That advancing number is the entire failure detector. The standby's rule is simple and is the rule
every real heartbeat scheme uses: *if the heartbeat has not advanced in more than three seconds,
assume the worker is dead.* Three seconds is a guess, exactly the tunable guess the dead-node lesson
warned you about -- too short and a healthy-but-busy worker gets evicted, too long and a truly dead
worker keeps its job. Pick three for now.

## Freeze it, and watch the number stop

`docker pause` is the honest way to reproduce a stop-the-world pause, because it does not kill the
process or signal it -- it uses the kernel freezer cgroup to stop every thread in the container, which
is precisely what a hypervisor does to a descheduled VM. The process keeps its memory, its open files,
its place in the code. It just stops running.

Freeze the worker, then read the heartbeat on either side of five real seconds:

```console runnable
$ docker pause worker
worker
$ B0=$(docker exec standby cat /beat/hb)
$ sleep 5
$ B1=$(docker exec standby cat /beat/hb)
$ echo "heartbeat before=$B0 after=$B1 -- advanced by $((B1 - B0)) across 5 real seconds"
heartbeat before=3 after=3 -- advanced by 0 across 5 real seconds
```

The number did not move. The worker's loop would have incremented it four or five times in five
seconds; it incremented it zero times, because the worker executed nothing. From the standby's side
this is identical to the worker having crashed: the heartbeat simply stopped. The three-second rule
has been broken by a wide margin, so the detector fires and the cluster moves on -- the standby takes
over as the active node:

```console runnable
$ echo "heartbeat stalled > 3s: worker declared dead, standby promoted to active"
heartbeat stalled > 3s: worker declared dead, standby promoted to active
$ docker exec standby sh -c 'echo active > /beat/role'
```

Nothing here is wrong. The standby did exactly what it should: a node that misses its heartbeats by
that much is, for all practical purposes, gone, and leaving its work undone would be the real bug. The
cluster has healed around a hole.

## The zombie wakes up

Now thaw the worker. It resumes the instruction it was frozen on, finishes its `sleep`, and increments
the heartbeat -- continuing from the exact value it had before the freeze, because it kept all its
state:

```console runnable
$ docker unpause worker
worker
$ sleep 2
$ docker exec standby cat /beat/hb
7
```

Look at what the worker believes. It was the active node when it froze; it ran no code that told it
otherwise; so as far as it is concerned it is *still* the active node, and it will carry on doing
active-node work. But the cluster promoted the standby while it slept. For a window there are two nodes
that each believe they are the one in charge -- a split brain -- and the worker is a **zombie**: alive,
confident, and wrong about its own role.

```mermaid
sequenceDiagram
  participant W as worker (active)
  participant H as heartbeat
  participant S as standby (detector)
  W->>H: tick, tick, tick
  Note over W: docker pause -- frozen, runs nothing
  H--xS: heartbeat stops advancing
  Note over S: 3s with no tick -> worker is dead
  S->>S: promote self to active
  Note over W: docker unpause -- resumes mid-loop
  W->>H: tick (continues its old count)
  Note over W,S: both now believe they are active
```

This is the engine behind the next two lessons. A pause does not corrupt anything by itself; the
damage comes from what the zombie does next, while it still holds beliefs the cluster has retired. The
most dangerous of those beliefs is "I hold the lease," and that is the next lesson exactly. The defence
is never "make sure nodes do not pause" -- you cannot, the causes are too many and the durations
unbounded -- but either to bound the pause so the detector's timer is safe, or to make the resource the
zombie writes to reject it. Both come later in the module.

Note what did *not* save anyone here. A monotonic clock, the one you are told to use for measuring
elapsed time, would not have helped the worker notice the gap: during the freeze it measured nothing,
because it ran nothing, and the check it would have made about elapsed time never executed. You cannot
detect your own pause from inside it. Only an outside observer with its own clock -- the detector --
saw the time pass.

## Assert on the capture, not on the race

Whether the heartbeat is stalled "right now," and whether the takeover has happened "yet," both depend
on the exact instant you look relative to the five-second freeze. A check that read the live heartbeat
would be racing the pause and would pass or fail at random. So you follow the evidence contract: as the
experiment runs, capture each transient fact as one JSON line with `cap`, and afterwards assert a
stable invariant over the record with `assert-evidence`. The record does not move even though the
moment it captured did.

```console runnable
$ docker rm -f worker standby
worker
standby
$ docker volume rm beat
beat
```

```task
id: pause-cluster-moves-on
title: "The cluster moves on without the frozen node"
goal: |
  The setup has created a volume `beat` and two containers that share it: `worker`, which advances a
  heartbeat counter in `/beat/hb` once a second, and `standby`, an idle node that can read that file.
  The standby is the failure detector: if the heartbeat does not advance for more than three seconds, it
  must treat the worker as dead and take over.

  Reproduce a stop-the-world pause and show the cluster reorganize without the worker.

  1. Freeze the worker with `docker pause`.
  2. Read the heartbeat counter, let five real seconds pass, then read it again. It will not have
     advanced, because the worker ran no code while it was frozen.
  3. Because the heartbeat stalled past the three-second threshold, capture the event `hb_stall` with
     field `frozen=1` if the counter did not advance across the freeze (`frozen=0` if it somehow did),
     and capture `takeover` with field `node=standby` to record the standby stepping up.
  4. Thaw the worker again with `docker unpause` so it is running at the end.

  The stall is transient, so capture it with `cap` rather than letting a check read the live counter.
hints:
  - "`docker exec standby cat /beat/hb` reads the worker's heartbeat without touching the worker, which matters once the worker is frozen."
  - "`docker pause worker` freezes every thread; `docker unpause worker` resumes them exactly where they were."
  - "Compute the delta and branch: `[ \"$((B1 - B0))\" -eq 0 ] && cap hb_stall frozen=1 || cap hb_stall frozen=0`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f worker standby >/dev/null 2>&1
  docker volume rm beat >/dev/null 2>&1
  docker volume create beat >/dev/null
  docker run -d --name worker -v beat:/beat alpine:3.21 sh -c 'i=0; while true; do i=$((i+1)); echo $i > /beat/hb; sleep 1; done' >/dev/null
  docker run -d --name standby -v beat:/beat alpine:3.21 tail -f /dev/null >/dev/null
  wait-for "docker exec standby test -s /beat/hb" --timeout 30
checks:
  - name: "the heartbeat was frozen across the pause"
    run: assert-evidence hb_stall --where frozen=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the standby took over while the worker was frozen"
    run: assert-evidence takeover --where node=standby >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the worker is running again at the end"
    run: docker exec worker true && echo CONFIRMED
    expect: CONFIRMED
    within: 15
solution: |
  docker pause worker
  B0=$(docker exec standby cat /beat/hb)
  sleep 5
  B1=$(docker exec standby cat /beat/hb)
  if [ "$((B1 - B0))" -eq 0 ]; then cap hb_stall frozen=1; else cap hb_stall frozen=0; fi
  cap takeover node=standby
  docker unpause worker
```

A node that is frozen is not slow and not dead; it is both and neither, and it is the single intuition
the single machine could never give you. The worker came back whole, kept every byte of its state, and
was wrong about the one thing that mattered -- whether it was still in charge. The next lesson takes
that exact zombie and hands it a lease, and watches it act on permission that expired while it slept.

```quiz
id: stw-cause
question: "Which of these can freeze a running process for several seconds without killing it or telling it afterwards?"
options:
  - text: "A full stop-the-world garbage collection, a hypervisor pausing the VM, the scheduler starving the process on an overloaded box, or a page fault into swapped-out memory -- any of them, and the process is not notified of the gap"
    correct: true
  - text: "Only a garbage collector, since that is the one pause a well-written program creates deliberately"
    correct: false
  - text: "Only an explicit SIGSTOP from an operator; the kernel never freezes a process on its own"
    correct: false
  - text: "None of them freeze a whole process; modern runtimes pause at most one thread at a time"
    correct: false
explain: "Stop-the-world pauses come from many sources and they stop every thread, not one. GC walking a large heap, a hypervisor descheduling or live-migrating the guest, the OS scheduler under CPU pressure, a blocking page fault into swap, or a SIGSTOP all freeze the process whole. The defining property is that the process runs no code during the gap and gets no callback on either edge, so it resumes mid-instruction believing no time passed. That is what makes a pause indistinguishable from a crash to everyone else and dangerous to the paused node itself."
```

```quiz
id: stw-detector
question: "During a five-second docker pause, the worker's heartbeat counter stops advancing and the standby, whose rule is `dead after 3s of no heartbeat`, promotes itself. Is the standby wrong?"
options:
  - text: "No -- a node that misses its heartbeats by that margin is indistinguishable from a dead one, and leaving its work undone would be the real failure; the standby did the correct and necessary thing"
    correct: true
  - text: "Yes -- the standby should have waited longer, because a frozen node always resumes eventually"
    correct: false
  - text: "Yes -- the standby should have queried the worker directly to confirm it was dead before promoting"
    correct: false
  - text: "No, but only because three seconds happens to be the correct threshold for every workload"
    correct: false
explain: "The detector cannot tell a frozen worker from a dead one -- both produce a heartbeat that stops advancing -- and it cannot wait forever, so it must act on a timeout. Promoting the standby is correct: a node silent that long has to be treated as gone or its work never gets done. There is nothing to query, because a frozen worker would not answer a query either. The threshold is a tunable guess, not a right answer; three seconds is safe only if pauses are reliably shorter, which is the whole subject of the bounding lesson."
```

```quiz
id: stw-zombie
question: "When the worker is unpaused, why is it a `zombie`, and why would a monotonic clock not have warned it?"
options:
  - text: "It resumes still believing the active role it held before the freeze, unaware the standby was promoted; and a monotonic clock cannot reveal the gap because the worker executed nothing during the freeze, so no elapsed-time check ever ran"
    correct: true
  - text: "It lost all its state in the freeze and must rebuild it, which a monotonic clock would have preserved"
    correct: false
  - text: "Its wall clock rolled backward on resume, and a monotonic clock would have stayed correct and flagged the role change"
    correct: false
  - text: "It is a zombie only because docker pause corrupts memory; a real GC pause leaves no zombie"
    correct: false
explain: "The worker keeps all of its state across the freeze -- that is why the counter continued rather than resetting -- including its belief that it is the active node. Nothing ran to tell it the standby took over, so on resume there are two nodes that each think they are in charge. A monotonic clock measures elapsed time correctly only while code runs to read it; during the freeze the worker read nothing and the check it would have made never fired. You cannot detect your own pause from inside it -- only an outside observer with its own clock saw the time pass."
```
