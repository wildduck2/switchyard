---
id: bounding-and-tolerating-pauses
title: "Bounding and tolerating pauses"
summary: "There are exactly two ways to live with process pauses, and they answer different questions. You can bound the pause -- make it reliably shorter than your timeouts by tuning the garbage collector, avoiding swap, giving the process priority, and setting a watchdog that kills a node that overruns its budget so a frozen node becomes a cleanly dead one. Or you can assume the pause and tolerate it -- accept that any node may freeze for an unbounded time and make the resource itself reject a stale actor, with a fencing token that increases on every lease grant so a resumed zombie's old token is refused. Bounding is a bet that keeps the system fast; fencing is a guarantee that keeps it correct, and real systems use both. This lesson builds both: a watchdog that converts an over-long pause into a clean crash, and a fencing token that refuses the zombie leader from the last lesson."
minutes: 36
objectives:
  - "Contrast the two strategies: bound the pause to keep timeouts safe, or assume the pause and fence the work"
  - "Show a watchdog that kills a node whose pause overruns its budget, turning a frozen zombie into a clean crash"
  - "Explain why bounding is a bet about pause duration and can never be a safety guarantee on its own"
  - "Add a monotonically increasing fencing token to a lease and make the resource reject any lower token"
  - "Reproduce the zombie leader and prove the fencing token refuses its stale write while accepting the new leader's"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 8: The Trouble with Distributed Systems (fencing tokens)"
    url: https://dataintensive.net/
  - title: "How to do distributed locking (Martin Kleppmann)"
    url: https://martin.kleppmann.com/2016/02/08/how-to-do-distributed-locking.html
resources:
  - title: "docker pause"
    url: https://docs.docker.com/reference/cli/docker/container/pause/
    kind: docs
    note: "The unbounded pause the fencing token must survive and the watchdog must cut short."
  - title: "Java HotSpot VM garbage collection tuning guide"
    url: https://docs.oracle.com/en/java/javase/17/gctuning/index.html
    kind: guide
    note: "The practical craft of bounding pauses: collector choice, heap sizing, and pause-time goals."
---

The last two lessons established the problem: a node can freeze for an unbounded time, the rest of the
cluster writes it off, and the resumed zombie acts on beliefs that have expired. There is no way to
stop pauses from happening -- the causes are too many and none of them ask permission. So the question
is not "how do I prevent pauses" but "how do I build a system that is still correct when they happen,"
and there are exactly two answers. They are not alternatives you choose between; they answer different
questions, and a serious system uses both.

The first is to **bound** the pause: engineer the system so that pauses are reliably shorter than the
timeouts that depend on them. The second is to **tolerate** the pause: assume any node may freeze for
as long as it likes and make the resource refuse a stale actor, so that a zombie's writes bounce
whatever it believes. Bounding keeps the system fast and makes the common case smooth; it is a bet, and
a bet can be lost. Tolerating keeps the system correct no matter how long the pause; it is a guarantee,
and it is the one you build the safety of the system on.

```mermaid
flowchart TB
  P["a node may pause<br/>for an unbounded time"] --> B["bound it"]
  P --> T["tolerate it"]
  B --> B1["tune GC, avoid swap,<br/>give the process priority"]
  B --> B2["watchdog: kill a node that<br/>overruns its budget"]
  B1 --> BR["pauses stay short<br/>-- a bet on duration"]
  B2 --> BR
  T --> T1["fencing token increases<br/>on every lease grant"]
  T1 --> TR["resource rejects a lower token<br/>-- a guarantee, any duration"]
  BR -.keeps it fast.-> OUT["correct and fast"]
  TR -.keeps it correct.-> OUT
```

## Bounding: turn a long pause into a clean crash

Bounding has a craft side and a structural side. The craft is everything that makes pauses short in
the first place: choosing a low-pause garbage collector and sizing the heap so full collections are
rare, locking memory so the process is never swapped out, giving the process real-time or elevated
scheduling priority so the kernel does not starve it, and keeping the work per request small so a stall
has less to stall. All of it shrinks the distribution of pause lengths, and all of it is a bet: you are
betting that the worst pause you will ever see is shorter than the timeout you set. The bet is usually
good and occasionally lost, and when it is lost you are back in the last lesson.

The structural side of bounding is more interesting, because it changes the kind of failure rather than
its probability. A **watchdog** is a separate, dead-simple process whose only job is to watch a node's
heartbeat and, if the node fails to check in within a hard budget, to *kill* it -- not pause it, not
warn it, kill it. The point is subtle and worth stating plainly: a frozen node is the hard case because
it comes back as a zombie, but a killed node is the easy case, because it refuses connections and the
cluster routes around it cleanly. The watchdog deliberately converts the dangerous failure (a long
pause) into the safe one (a clean crash). A node that oversleeps its budget is shot, and when its host
restarts it, it rejoins fresh with no stale beliefs.

Watch a watchdog do exactly that. A worker heartbeats once a second into a shared file; a watchdog
container reads that heartbeat and kills the worker if it ever goes more than three seconds stale.
Freeze the worker past the budget and the watchdog ends it:

```console runnable
$ docker volume create wd
wd
$ docker run -d --name wkr -v wd:/wd alpine:3.21 \
    sh -c 'while true; do date +%s > /wd/hb; sleep 1; done'
be576a84d02f3306374d98d576e6751e62e91c14b2aad6aa98ee0b114f12d52e
$ wait-for "docker run --rm -v wd:/wd alpine:3.21 test -s /wd/hb" --timeout 30
```

```console runnable
$ docker pause wkr
wkr
$ sleep 5
$ AGE=$(( $(date +%s) - $(docker run --rm -v wd:/wd alpine:3.21 cat /wd/hb) ))
$ echo "heartbeat is ${AGE}s stale, past the 3s budget -- watchdog kills the worker"
heartbeat is 5s stale, past the 3s budget -- watchdog kills the worker
$ docker kill wkr
wkr
```

The worker is now cleanly dead, not frozen. Had it thawed on its own it would have been a zombie; the
watchdog made sure it never got the chance. That is all bounding can ever buy you -- it does not make
the pause safe, it makes the paused node honest by killing it before it can lie. And it is still a bet,
because the watchdog's budget is itself a guess, and a node can do damage in the window between pausing
and being killed. Which is why bounding is never the whole answer.

```console runnable
$ docker rm -f wkr
wkr
$ docker volume rm wd
wd
```

## Tolerating: fence the resource so the zombie is refused

The guarantee comes from giving up on the node entirely and moving the enforcement to the resource. The
idea is a **fencing token**: every time the lock service grants the lease, it also hands out a number
that only ever goes up. The leader must present that token with every write, and the resource remembers
the highest token it has ever accepted and refuses any write carrying a token less than or equal to it.

Follow what that does to the zombie from the last lesson. Leader A is granted the lease with token 33.
A pauses. The lease expires, and the lock service grants it to B with token 34 -- higher, because the
token always increases. B writes to the resource with token 34; the resource records 34 as the highest
it has seen. A thaws and writes with token 33, exactly as before -- but now the resource checks the
token, sees 33 is not greater than 34, and refuses the write. The zombie is turned away at the door. It
does not matter how long A paused, whether its clock was right, or what A believed about its lease: the
only thing that decides the write is the token, and A's token is stale.

```mermaid
sequenceDiagram
  participant A as leader A (token 33)
  participant S as lock service
  participant B as leader B (token 34)
  participant R as resource (remembers max token)
  S->>A: lease, token=33
  Note over A: PAUSE
  Note over S: lease expires
  S->>B: lease, token=34
  B->>R: write, token=34
  Note over R: 34 > 33 seen -> ACCEPT, max=34
  Note over A: resume
  A->>R: write, token=33
  Note over R: 33 <= 34 -> REJECT
```

Build the resource with that guard. The resource keeps its highest-seen token in `/res/token`; a write
presents a token and a value, and is accepted only if the token is strictly greater than the stored
one. (A real storage service does this compare-and-set atomically on its side; here the check is a
short shell guard standing in for it.)

```console runnable
$ docker volume create fence
fence
$ docker run -d --name la -v fence:/res alpine:3.21 tail -f /dev/null
fcdb607706476d5065e4e5be3e35ae24f3d56cde270630ada713381586877a2d
$ docker run -d --name lb -v fence:/res alpine:3.21 tail -f /dev/null
d253bf6aa4848be161fd4e5f480f5ce7e80ad02ea6c6811ef94c2e14d827ed9b
$ wait-for "docker exec la true" --timeout 30
$ docker exec la sh -c 'echo 0 > /res/token'
```

A holds token 33 and is about to write when it freezes:

```console runnable
$ docker pause la
la
```

The lease expires; B is granted token 34 and writes. The resource accepts it, because 34 is higher than
anything seen:

```console runnable
$ docker exec lb sh -c 't=34; v=valB; last=$(cat /res/token 2>/dev/null || echo 0); if [ "$t" -gt "$last" ]; then echo "$t" > /res/token; echo "$v" > /res/value; echo ACCEPTED; else echo "REJECTED $t<=$last"; fi'
ACCEPTED
```

A thaws and writes with its stale token 33. The resource refuses it:

```console runnable
$ docker unpause la
la
$ docker exec la sh -c 't=33; v=valA; last=$(cat /res/token 2>/dev/null || echo 0); if [ "$t" -gt "$last" ]; then echo "$t" > /res/token; echo "$v" > /res/value; echo ACCEPTED; else echo "REJECTED $t<=$last"; fi'
REJECTED 33<=34
```

Read the resource, and it holds B's value. The zombie's write never landed:

```console runnable
$ docker exec lb cat /res/value
valB
```

That is the guarantee the lease alone could not give. Notice what the fencing token does *not* require:
it does not require A to notice its pause, it does not require clocks to agree, it does not require the
pause to be short. It only requires that the token increases on every grant and that the resource
checks it. The authority to write no longer lives in the leader's belief, where a pause can corrupt it;
it lives in a number the resource can compare, where a pause cannot. This is why fencing is the
structural answer and bounding is the performance one: fencing makes the wrong write *impossible*,
while bounding only makes the wrong write *unlikely*.

The token has to come from the same place that grants the lease, and it has to increase even across
failures of that service -- which is to say the lock service itself has to be a consistent, fault
tolerant thing, and that is consensus, the subject of the next part. For now the shape to carry forward
is this: do both. Bound your pauses so the system is fast and the common case never hits the fence, and
fence your resources so that the day a pause beats the bound, the worst that happens is a rejected
write instead of a corrupted one.

## Assert on the capture, not on the race

The accept and the reject each happen at one instant against a shared token, and whether A's write
lands depends on the exact ordering. So capture each write's outcome as it happens and assert the
invariant over the record: the new leader's higher token was accepted and the zombie's stale token was
refused.

```console runnable
$ docker rm -f la lb
la
lb
$ docker volume rm fence
fence
```

```task
id: fencing-refuses-the-zombie
title: "A fencing token refuses the paused leader"
goal: |
  The setup has created a volume `fence` mounted in two containers, `la` and `lb`, sharing a resource
  whose highest-accepted fencing token is kept in `/res/token` (initialised to 0) and whose value is in
  `/res/value`. A write presents a token and a value and is accepted only if the token is strictly
  greater than the stored one, in which case the stored token and value are updated.

  Reproduce the zombie leader from the previous lesson and prove the token fences it off.

  1. Leader `la` holds token 33 and is about to write value `valA`. Freeze it with `docker pause`
     before it writes.
  2. The lease expires; leader `lb` is granted token 34 and writes value `valB`. Perform that write
     against the resource guard. It must be accepted. Capture the event `write_new` with field
     `accepted=1` (or `accepted=0` if the guard somehow refused it).
  3. Thaw `la` with `docker unpause` and have it write `valA` with its stale token 33 against the same
     guard. It must be refused. Capture the event `write_stale` with field `accepted=0` (or `accepted=1`
     if it was wrongly accepted).

  The outcome of each write is transient, so capture it with `cap` rather than reading the resource live.
hints:
  - "The guard is: `last=$(cat /res/token 2>/dev/null || echo 0); if [ \"$t\" -gt \"$last\" ]; then echo \"$t\" > /res/token; echo \"$v\" > /res/value; echo ACCEPTED; else echo REJECTED; fi` run inside the container with `t` and `v` set."
  - "Capture the branch the guard took: `echo \"$OUT\" | grep -q ACCEPTED && cap write_new accepted=1 || cap write_new accepted=0`."
  - "`docker pause la` freezes A before its write; `docker unpause la` lets it resume straight into the stale-token write, which the guard then refuses."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f la lb >/dev/null 2>&1
  docker volume rm fence >/dev/null 2>&1
  docker volume create fence >/dev/null
  docker run -d --name la -v fence:/res alpine:3.21 tail -f /dev/null >/dev/null
  docker run -d --name lb -v fence:/res alpine:3.21 tail -f /dev/null >/dev/null
  wait-for "docker exec la true" --timeout 30
  wait-for "docker exec lb true" --timeout 30
  docker exec la sh -c 'echo 0 > /res/token'
checks:
  - name: "the new leader's higher token was accepted"
    run: assert-evidence write_new --where accepted=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the paused leader's stale token was refused"
    run: assert-evidence write_stale --where accepted=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the resource holds the new leader's value, not the zombie's"
    run: docker exec lb cat /res/value
    expect: valB
    within: 15
solution: |
  docker pause la
  OUTB=$(docker exec lb sh -c 't=34; v=valB; last=$(cat /res/token 2>/dev/null || echo 0); if [ "$t" -gt "$last" ]; then echo "$t" > /res/token; echo "$v" > /res/value; echo ACCEPTED; else echo REJECTED; fi')
  echo "$OUTB" | grep -q ACCEPTED && cap write_new accepted=1 || cap write_new accepted=0
  docker unpause la
  OUTA=$(docker exec la sh -c 't=33; v=valA; last=$(cat /res/token 2>/dev/null || echo 0); if [ "$t" -gt "$last" ]; then echo "$t" > /res/token; echo "$v" > /res/value; echo ACCEPTED; else echo REJECTED; fi')
  echo "$OUTA" | grep -q ACCEPTED && cap write_stale accepted=1 || cap write_stale accepted=0
```

Process pauses close the trouble-with-distributed-systems story on a hopeful note: the problems are
real and unavoidable, and they are survivable. You cannot stop a node from freezing, you cannot tell a
frozen node from a dead one, and you cannot trust a resumed node's beliefs -- but you can bound the
freeze to keep the system fast and fence the resource to keep it correct, and together those make a
system that degrades instead of corrupting. The one piece still taken on faith is where the
ever-increasing token comes from, and that it survives the failure of the service that issues it. That
is a consistent, fault-tolerant counter, and building one is the whole of the next part: consensus.

```quiz
id: bt-two-strategies
question: "How do bounding a pause and tolerating a pause differ in what they promise?"
options:
  - text: "Bounding makes pauses reliably short so timeouts are safe -- a bet on duration that keeps the system fast but can be lost; tolerating assumes any pause length and makes the resource reject a stale actor -- a guarantee of correctness regardless of duration"
    correct: true
  - text: "They are two names for the same technique; both prevent pauses from occurring"
    correct: false
  - text: "Bounding guarantees correctness and tolerating only improves performance"
    correct: false
  - text: "Tolerating eliminates pauses at the source, while bounding merely hides them"
    correct: false
explain: "Neither prevents pauses -- nothing can. Bounding shrinks the distribution of pause lengths (GC tuning, no swap, priority, a watchdog that kills an overrunner) so that a chosen timeout is very likely longer than any real pause; that keeps the common case fast but is a probabilistic bet that a bad enough pause can still beat. Tolerating moves enforcement onto the resource with a fencing token, so a stale write is refused no matter how long the pause was or what the node believed; that is a correctness guarantee. Serious systems do both: bound for speed, fence for safety."
```

```quiz
id: bt-watchdog
question: "A watchdog kills a node whose heartbeat goes stale past a hard budget instead of letting it resume. Why kill it rather than wait for it to recover?"
options:
  - text: "A frozen node that resumes is a zombie with stale beliefs -- the hard case -- whereas a killed node refuses connections and the cluster routes around it cleanly; the watchdog deliberately converts the dangerous failure into the safe one"
    correct: true
  - text: "Killing the node recovers its memory faster than waiting, which improves throughput"
    correct: false
  - text: "A watchdog cannot tell the node is paused, so killing is a random guess with no particular benefit"
    correct: false
  - text: "Resuming a paused node always corrupts its local disk, so it must be killed first"
    correct: false
explain: "The whole trouble with a pause is the resumed zombie: it wakes believing a role or a lease it no longer holds. A clean crash has none of that danger -- connections are refused, the failure detector fires, failover routes around the hole, and when the host restarts the node it comes back fresh with no stale state. The watchdog turns the long pause (dangerous) into a clean crash (safe) on purpose. It is still a bet, because the budget is a guess and the node can act in the window before it is killed, which is why a watchdog complements fencing rather than replacing it."
```

```quiz
id: bt-fencing
question: "With fencing, leader A holds token 33 and pauses; B is granted token 34 and writes; A resumes and writes with token 33. What does the resource do, and why is this a guarantee rather than a bet?"
options:
  - text: "The resource accepted B's 34 and recorded it as the highest seen, so it refuses A's 33 (not greater than 34); the write is rejected regardless of how long A paused, whether clocks agreed, or what A believed -- authority lives in the token the resource checks, not in A's belief"
    correct: true
  - text: "The resource accepts A's write because A still believes it holds the lease, so fencing does not actually help"
    correct: false
  - text: "The resource accepts whichever write arrives last, so A's 33 overwrites B's 34"
    correct: false
  - text: "The resource rejects both writes because their tokens differ, wedging the system"
    correct: false
explain: "The token only ever increases on each grant, and the resource keeps the maximum it has accepted and refuses anything not strictly greater. B's 34 is accepted and becomes the floor; A's 33 is then below the floor and bounces. Crucially this needs no assumption about pause length, clock accuracy, or the node noticing anything -- the decision is a comparison of two integers at the resource. That is why fencing makes the wrong write impossible (a guarantee), while bounding only makes it unlikely (a bet). The catch is that the ever-increasing, failure-surviving token must come from a consistent lock service, which is consensus -- the next part."
```
