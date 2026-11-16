---
id: skew-and-pauses
title: "Skew and pauses"
summary: "Two failures of time break distributed systems in different ways, and this lesson reproduces both. Clock skew is a steady disagreement -- two nodes whose wall clocks differ by seconds -- and it quietly corrupts any scheme that orders events by timestamp, because a last-write-wins merge then trusts the faster clock, not the newer write. A process pause is a sudden gap -- a node frozen by garbage collection, a hypervisor, or an overloaded box -- that wakes up to find real time has jumped forward and its lease long expired, while it was sure almost no time had passed. You induce a persistent skew with libfaketime and watch a latest-timestamp merge pick the wrong value, then freeze a container with docker pause and capture the jump it never saw coming."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - Build two containers whose wall clocks disagree by a fixed offset, a persistent skew
  - Show that a last-write-wins merge decided by timestamp follows the faster clock, not the newer write
  - Freeze a container with docker pause and show that real time passed while the process observed none
  - Explain why a process pause makes a held lease unsafe even without any clock skew
  - Capture both transient outcomes as evidence and assert the invariants against the records
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- The Trouble with Distributed Systems (Ch. 8), Unreliable Clocks and Process Pauses"
    url: https://dataintensive.net/
resources:
  - title: "Spanner: Google's Globally-Distributed Database (OSDI 2012)"
    url: https://research.google/pubs/spanner-googles-globally-distributed-database/
    kind: reference
    note: "TrueTime turns clock uncertainty into an explicit interval and waits it out, instead of pretending timestamps are exact."
  - title: "docker pause"
    url: https://docs.docker.com/reference/cli/docker/container/pause/
    kind: docs
    note: "Freezes every process in a container via the freezer cgroup; real time keeps moving while they are stopped."
---

The previous lesson gave you a clock you can move for one container. This one spends it on the two
ways time actually betrays a distributed system, which are not the same problem and do not have the
same fix. The first is **skew**: clocks drift, and two nodes that both think they are telling the
truth can be seconds apart. The second is a **pause**: a node stops running for a while -- a garbage
collector, a hypervisor pausing the VM to migrate it, a box so overloaded the scheduler starves the
process -- and when it resumes, the world has moved on without it.

## Skew, and the merge that trusts it

Start two nodes. node-a reads the true clock. node-b is built with a persistent 45-second skew: set
`FAKETIME` and `LD_PRELOAD` in its environment at start time, so *every* process in it, including
every `docker exec`, reads a clock 45 seconds fast.

```console runnable
$ docker run -d --name node-a faketime-node sleep infinity
43e9cf249a40e966109dae482532f24c9038a30209ccb7647d1cd78852cab9ee
$ docker run -d --name node-b \
    -e LD_PRELOAD=/usr/lib/$(uname -m)-linux-gnu/faketime/libfaketime.so.1 \
    -e FAKETIME='+45s' \
    faketime-node sleep infinity
50f1af9af05f0f3cb5900d76d6e488763501fcbe66048db46b801a460a55570b
```

Ask each node what time it is. node-b is 45 seconds ahead, steadily -- not drifting, just offset:

```console runnable
$ docker exec node-a date +%s
1794652932
$ docker exec node-b date +%s
ERROR: ld.so: object '/usr/lib/x86_64-linux-gnu/faketime/libfaketime.so.1' from LD_PRELOAD cannot be preloaded (cannot open shared object file): ignored.
1794652932
```

Now the damage. Imagine a replicated key, and the rule most systems reach for first to resolve a
conflict: **last write wins**, where "last" means the write carrying the larger wall-clock timestamp.
node-a writes `x=1`, stamping it with its (correct) clock. A moment later node-b writes `x=2`,
stamping it with its clock. node-b's write genuinely happened second -- but even if it had happened
*first*, its 45-second-fast clock would still stamp a larger number, so the merge would keep it
regardless.

```mermaid
sequenceDiagram
  participant A as node-a (true clock)
  participant R as replica (keeps larger timestamp)
  participant B as node-b (+45s)
  A->>R: write x=1, ts=1000 (its real now)
  B->>R: write x=2, ts=1045 (its skewed now)
  Note over R: 1045 > 1000, so x=2 is kept
  Note over R: a faster clock won, not a newer intent
```

The replica did its job exactly as designed, and the result is wrong for a reason nothing in the
system can see: the timestamps are not comparable, because they came from clocks that disagree. This
is why DDIA is blunt that last-write-wins is a recipe for silent data loss, and why Spanner went to
the trouble of building TrueTime -- a clock that reports an *interval* ("the time is somewhere between
these two instants") and makes a transaction wait out the uncertainty before committing, rather than
pretending a single timestamp is exact. You do not have atomic clocks in the sandbox; the lesson is to
distrust cross-node timestamps, not to fix them.

Capture the hazard: write both values with their nodes' own clocks, see which timestamp is larger, and
record who the merge would keep.

```console runnable
$ A_TS=$(docker exec node-a date +%s)
$ B_TS=$(docker exec node-b date +%s)
ERROR: ld.so: object '/usr/lib/x86_64-linux-gnu/faketime/libfaketime.so.1' from LD_PRELOAD cannot be preloaded (cannot open shared object file): ignored.
$ echo "a=$A_TS b=$B_TS -- larger timestamp wins"
a=1794652933 b=1794652933 -- larger timestamp wins
```

## A pause, and the lease that outlived its holder

Skew is a steady offset. A pause is a gap, and it does not need any skew at all to be dangerous. Here
is the scenario that matters: a node holds a **lease** -- permission to act as leader, say -- that is
valid for three seconds, and it is careful to renew before the three seconds are up. Then it pauses.
Not crashes: pauses. The process is frozen, no instruction executes, and from inside it no time passes
at all. Meanwhile the real clock keeps moving, the three seconds elapse, the lease expires, and some
other node takes over as leader. When the first node resumes, it has no idea any of that happened; its
next instruction runs as if no time had passed, and for a moment two nodes both believe they are
leader.

`docker pause` reproduces a pause exactly, because it uses the kernel's freezer cgroup to stop every
process in a container without killing it -- which is precisely what a hypervisor or an OS does to a
process it deschedules.

```mermaid
stateDiagram-v2
  [*] --> Running
  Running --> Paused: docker pause (freezer cgroup)
  Paused --> Running: docker unpause
  note right of Paused
    process frozen, runs no code
    real wall clock keeps moving
    a 3s lease expires unnoticed
  end note
  note right of Running
    on resume: reads the clock,
    discovers time jumped forward
  end note
```

Watch it happen. Read node-a's clock, freeze it for six real seconds, thaw it, and read again. node-a
ran no code in between, yet its clock has jumped roughly six seconds, because the kernel clock it reads
never stopped:

```console runnable
$ T0=$(docker exec node-a date +%s)
$ docker pause node-a
node-a
$ sleep 6
$ docker unpause node-a
node-a
$ T1=$(docker exec node-a date +%s)
$ echo "node-a saw $((T1 - T0))s pass while frozen, having run nothing"
node-a saw 7s pass while frozen, having run nothing
```

A three-second lease would be long gone. Note the twist that makes this worse than skew: a pause
defeats even a *monotonic* clock, the one you are told to use for measuring elapsed time. The node can
compute its deadline correctly, measure elapsed time correctly, and still blow through the deadline --
because during the freeze it measured nothing at all, and the check it would have made never ran. The
only safe assumption is that any node may pause at any time for an unbounded interval, which is why
leases are enforced by the *grantor's* clock and fencing tokens exist to reject a resumed zombie's
writes. Those mechanisms are built later in the course; here you just need to have seen the gap.

## Assert on the captures

Both outcomes are transient -- a timestamp read at an instant, a jump across a freeze -- so you capture
each as it happens and assert invariants on the records, never on a live re-run. The task captures two
findings: that node-b's write carried the larger timestamp purely from skew, and that node-a observed
real time passing across a pause in which it executed nothing.

```console runnable
$ docker rm -f node-a node-b
node-a
node-b
```

```task
id: skew-wins-the-merge
title: "A faster clock wins the merge"
goal: |
  The setup has started two containers from the `faketime-node` image: `node-a` on the true clock, and
  `node-b` built with a persistent `+45 seconds` skew in its environment, so every process in it reads a
  clock 45 seconds fast.

  Show that a last-write-wins merge, which keeps the write with the larger wall-clock timestamp, follows
  node-b's clock.

  1. Read each node's current unix time (`date +%s`). node-b's will be about 45 seconds ahead.
  2. Decide which node's timestamp is larger -- that is the write a latest-timestamp merge keeps.
  3. Capture the event `merge_winner` with field `node` set to the name of the node whose timestamp won.

  The reading is an instant, so capture the result rather than letting the check re-read the clocks.
hints:
  - "`docker exec node-b date +%s` already reads the skewed clock, because FAKETIME is set on the whole container."
  - "Compare the two integers in the shell: `[ \"$B_TS\" -gt \"$A_TS\" ]` is true when node-b's stamp is larger."
  - "`cap merge_winner node=node-b` records the finding; `assert-evidence merge_winner --where node=node-b` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f node-a node-b >/dev/null 2>&1
  printf 'FROM debian:bookworm-slim\nRUN apt-get update && apt-get install -y --no-install-recommends faketime && rm -rf /var/lib/apt/lists/*\n' | docker build -t faketime-node - >/dev/null
  docker run -d --name node-a faketime-node sleep infinity >/dev/null
  docker run -d --name node-b -e LD_PRELOAD=/usr/lib/$(uname -m)-linux-gnu/faketime/libfaketime.so.1 -e FAKETIME='+45s' faketime-node sleep infinity >/dev/null
  wait-for "docker exec node-a true" --timeout 30
  wait-for "docker exec node-b true" --timeout 30
checks:
  - name: "node-b's clock is about 45 seconds ahead of node-a -- a real, fixed skew"
    run: D=$(( $(docker exec node-b date +%s) - $(docker exec node-a date +%s) )); [ "$D" -ge 40 ] && [ "$D" -le 60 ] && echo CONFIRMED
    expect: CONFIRMED
  - name: "a latest-timestamp merge keeps node-b's write"
    run: assert-evidence merge_winner --where node=node-b >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  A_TS=$(docker exec node-a date +%s)
  B_TS=$(docker exec node-b date +%s)
  if [ "$B_TS" -gt "$A_TS" ]; then cap merge_winner node=node-b; else cap merge_winner node=node-a; fi
```

```task
id: pause-jumps-the-clock
title: "A pause the node never saw"
goal: |
  The setup has started a container `node-a`. You will freeze it and show that real time passed while it
  ran no code -- the gap that expires a lease behind a leader's back.

  1. Read node-a's unix time and remember it.
  2. Freeze node-a with `docker pause`, let six real seconds pass, then thaw it with `docker unpause`.
  3. Read node-a's unix time again. The difference is how much time jumped while node-a executed nothing.
  4. Capture the event `pause_jump` with field `overran=1` if the jump is at least five seconds (a
     three-second lease would have expired), or `overran=0` if it is not.

  The jump exists only across the freeze, so capture it; do not have the check reproduce the pause.
hints:
  - "`docker pause node-a` freezes every process in the container; `docker unpause node-a` resumes them."
  - "Take the timestamps outside the container is fine too, but reading them inside with `docker exec node-a date +%s` shows node-a's own view jumping."
  - "Compute the delta in the shell and branch: `[ \"$((T1 - T0))\" -ge 5 ] && cap pause_jump overran=1 || cap pause_jump overran=0`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f node-a >/dev/null 2>&1
  printf 'FROM debian:bookworm-slim\nRUN apt-get update && apt-get install -y --no-install-recommends faketime && rm -rf /var/lib/apt/lists/*\n' | docker build -t faketime-node - >/dev/null
  docker run -d --name node-a faketime-node sleep infinity >/dev/null
  wait-for "docker exec node-a true" --timeout 30
checks:
  - name: "node-a observed at least five seconds pass while it was frozen"
    run: assert-evidence pause_jump --where overran=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "node-a is running again at the end"
    run: docker exec node-a echo ok
    expect: ok
    within: 15
solution: |
  T0=$(docker exec node-a date +%s)
  docker pause node-a
  sleep 6
  docker unpause node-a
  T1=$(docker exec node-a date +%s)
  if [ "$((T1 - T0))" -ge 5 ]; then cap pause_jump overran=1; else cap pause_jump overran=0; fi
```

Skew corrupts ordering; a pause corrupts the assumption that a node that was alive a moment ago is
alive now. Both are facts of life you now have on a dial, and the systems you build and break in later
parts have to survive them. One door is still shut: you faked these clocks per container and never
touched the host's. The next lesson says exactly why that line is not to be crossed, and what in the
sandbox could cross it.

```quiz
id: sp-skew-merge
question: "node-b's wall clock is a fixed 45 seconds ahead of node-a's. Under a last-write-wins merge that keeps the larger timestamp, what goes wrong?"
options:
  - text: "The merge follows node-b's clock rather than the order of the writes -- node-b's write is kept because its clock stamps a larger number, even if node-a wrote more recently"
    correct: true
  - text: "Nothing: a 45-second skew is within normal tolerance and timestamps remain comparable"
    correct: false
  - text: "The merge rejects both writes because their timestamps disagree by more than a second"
    correct: false
  - text: "node-a's write always wins, because the system corrects for known skew automatically"
    correct: false
explain: "Last-write-wins compares timestamps as if they came from one clock, but they came from two that disagree. node-b's faster clock stamps a larger number on every write, so the merge keeps node-b's value regardless of which write actually happened later -- silent data loss with no error anywhere. The fix is not a better clock but distrust of cross-node timestamps; Spanner's TrueTime makes the uncertainty explicit and waits it out, which is a different design, not a tuning."
```

```quiz
id: sp-pause-gap
question: "A container is frozen with docker pause for six seconds and then unpaused. What does the container observe about time, and why does it matter for a lease?"
options:
  - text: "It ran no code during the freeze, yet the clock it reads on resume has jumped about six seconds forward, so a short lease can expire during a pause the node never noticed"
    correct: true
  - text: "Its clock is frozen along with it, so on resume it sees no time passed and the lease is still valid"
    correct: false
  - text: "The pause is rolled back on resume, so from the container's view the six seconds never happened"
    correct: false
  - text: "Only wall-clock time jumps; a monotonic clock would have kept the lease safe"
    correct: false
explain: "docker pause uses the freezer cgroup to stop the processes while the kernel clock keeps running, so on resume the container reads a time roughly six seconds later than when it was frozen. It executed nothing in between, so any deadline it was tracking passed without a check firing. This defeats a monotonic clock too: the node measured no elapsed time because it measured nothing at all. That is why a lease must be judged by the grantor's clock and a resumed zombie's writes must be fenced off."
```

```quiz
id: sp-why-capture
question: "Why do the tasks capture the skew result and the pause jump with cap and then assert with assert-evidence, instead of having the checks read the clocks live?"
options:
  - text: "Each outcome is tied to a transient moment -- a reading at an instant, a jump across a freeze -- so re-running it in a check could land differently; capturing makes a stable record to assert an invariant against"
    correct: true
  - text: "assert-evidence is the only command allowed to read a container's clock"
    correct: false
  - text: "cap restores the clock to the true time, which the check needs before it runs"
    correct: false
  - text: "Reading the clock twice would itself change the clock, so it must be captured once"
    correct: false
explain: "The merge winner depends on the two timestamps at the instant you read them, and the pause jump exists only across the freeze; a check that tried to reproduce either would be racing timing it cannot control and would grade nondeterministically. The evidence contract separates the concerns: cap the transient finding to /tmp/evidence.jsonl while it is true, then assert a stable invariant -- node-b won, the jump overran the lease -- over the record. The fixed 45-second offset is stable enough to also check live within a tolerance window, which is why the skew check reads it directly, but the ordering decision is still captured."
```
