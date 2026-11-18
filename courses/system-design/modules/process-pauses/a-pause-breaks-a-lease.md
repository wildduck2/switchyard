---
id: a-pause-breaks-a-lease
title: "A pause breaks a lease"
summary: "A lease is a lock with an expiry, and the expiry is exactly what makes it safe against a crashed holder and unsafe against a paused one. A leader checks that its lease is still valid, then acts on the strength of that check -- and if it pauses in the gap between the check and the act, the lease can expire mid-pause, a new leader can be granted the same lease, and the old leader resumes and acts anyway. This lesson reproduces that split brain directly: a leader checks its lease, freezes with docker pause, the lease expires and a second leader is granted it and writes, and the first leader thaws and writes too, on permission that is already gone. You capture the stale write as evidence and assert that two owners wrote inside one lease, which is corruption no amount of careful renewing could have prevented."
minutes: 34
objectives:
  - "Define a lease as a time-bounded lock and explain why the timeout is safe against a crash and unsafe against a pause"
  - "Reproduce a leader that checks its lease, pauses, and acts after the lease has expired"
  - "Show a second leader granted the same lease during the pause, producing two writers and a split brain"
  - "Explain why renewing carefully and using a monotonic deadline do not close the check-to-act gap"
  - "Capture the stale write as evidence and assert that an expired holder still wrote"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 8: The Trouble with Distributed Systems (Process Pauses, leader leases)"
    url: https://dataintensive.net/
  - title: "How to do distributed locking (Martin Kleppmann)"
    url: https://martin.kleppmann.com/2016/02/08/how-to-do-distributed-locking.html
resources:
  - title: "docker pause"
    url: https://docs.docker.com/reference/cli/docker/container/pause/
    kind: docs
    note: "Freezes the leader in the gap between checking its lease and acting on it -- the gap this lesson is about."
---

Many systems let exactly one node act as leader at a time: one node applies writes, or holds a lock on
a resource, or owns a shard. The mechanism that grants that right is almost always a **lease** -- a
lock that comes with an expiry. The leader is told "you are leader until time T," and it must renew the
lease before T or lose it. The expiry is not an accident; it is the whole point. If leadership were a
lock with no timeout and the leader crashed while holding it, no one could ever take over and the
system would wedge forever. The timeout guarantees that a dead leader's grip is automatically pried
loose after a bounded wait. Leases are how distributed systems survive a crash of the node in charge.

And the timeout is exactly what a pause turns into a weapon. Here is the shape of every leader loop
that uses a lease, stripped to its bones:

```
while (true) {
    lease = renew_lease();          // "you are leader until T"
    if (lease.valid_until > now())  // the check
        do_leader_work();           // the act
}
```

Read those last two lines as an adversary would. The leader checks that the lease is valid, and *then*
does the work. Between the check and the work there is a gap -- a few instructions, normally
microseconds. If the leader pauses in that gap, for a garbage collection or a hypervisor stall or any
of the causes from the last lesson, the pause can be seconds long. During those seconds the lease
expires. The grantor, seeing no renewal, gives the lease to another node, which becomes leader and
starts doing leader work. Then the first leader resumes, finishes the instruction it was frozen on,
and does leader work too -- because *its check already passed*, before the freeze, and it never reruns
it. Two leaders, each certain, both acting. This is the classic figure in the distributed-systems
literature, and it is a correctness bug that no amount of renewing on time can fix, because the failure
is not a late renewal -- it is a pause after a check that was honest when it was made.

```mermaid
sequenceDiagram
  participant A as leader A
  participant C as coordinator (lease)
  participant B as leader B
  participant R as resource
  A->>C: renew -> valid until T
  Note over A: check passes: now < T
  Note over A: PAUSE (GC) begins, before the write
  Note over C: T passes, no renewal -> lease free
  C->>B: grant lease -> valid until T2
  B->>R: write (B holds the lease)
  Note over A: resume -- finishes the same instruction
  A->>R: write (A's check passed before the pause)
  Note over R: two writers inside overlapping leases: split brain
```

## Set up one resource and two would-be leaders

Model it concretely. A shared volume holds two files: `lease`, which records who holds the lease and
when it expires, and `resource`, the protected state that only the leader may write. Two containers,
`leaderA` and `leaderB`, are the candidates; you play the coordinator, granting and reassigning the
lease the way a real lock service (etcd, ZooKeeper, a database row) would.

```console runnable
$ docker volume create cluster
cluster
$ docker run -d --name leaderA -v cluster:/c alpine:3.21 tail -f /dev/null
c67dcbd3c4cc7380e151f2d2afec78844e97a95e86d2d62364eee9b602727791
$ docker run -d --name leaderB -v cluster:/c alpine:3.21 tail -f /dev/null
4829c0ff81e0828fa2c388563cfd313c532e79bfd39ce50cbce996de4c1189f7
$ wait-for "docker exec leaderA true" --timeout 30
```

Grant the lease to A, valid for three seconds. A then checks the lease and finds it valid, and is about
to write:

```console runnable
$ EXP=$(( $(date +%s) + 3 ))
$ docker exec leaderA sh -c "echo 'A $EXP' > /c/lease"
$ docker exec leaderA sh -c 'read owner exp < /c/lease; echo "A: lease owner=$owner expiry=$exp, now=$(date +%s) -- valid, about to write"'
A: lease owner=A expiry=1794647572, now=1794647569 -- valid, about to write
```

## Freeze A in the gap, and let the lease expire

Now the pause lands in the worst possible place: after A's check, before A's write. Freeze A:

```console runnable
$ docker pause leaderA
leaderA
```

While A is frozen, real time passes and the three-second lease expires. The coordinator, seeing no
renewal from A, does the correct thing and grants the lease to B. B is now the legitimate leader, and
it writes to the resource:

```console runnable
$ sleep 4
$ EXP2=$(( $(date +%s) + 3 ))
$ docker exec leaderB sh -c "echo 'B $EXP2' > /c/lease"
$ docker exec leaderB sh -c 'echo "write by B" >> /c/resource; echo "B wrote, holding a valid lease"'
B wrote, holding a valid lease
```

Everything so far is correct behaviour. A's lease expired because A stopped renewing it; the
coordinator handed leadership to B because that is what an expiry is for; B wrote because B is the
leader. No component has a bug.

## Thaw A, and watch the zombie write

Thaw A. It resumes the instruction it was frozen on -- the write -- which it had already decided to do,
because its check passed four seconds ago. It does not recheck; real leader loops do not recheck
between the check and the act, because in the normal case that gap is microseconds. So A writes to the
resource on the strength of a lease that is long gone:

```console runnable
$ docker unpause leaderA
leaderA
$ docker exec leaderA sh -c 'echo "write by A (lease expired while paused)" >> /c/resource; echo "A wrote, believing it still held the lease"'
A wrote, believing it still held the lease
```

Read the resource. Both wrote, and A's write landed last, clobbering the legitimate leader's:

```console runnable
$ docker exec leaderB cat /c/resource
write by B
write by A (lease expired while paused)
```

That is the whole disaster, and it is worth being precise about where it came from. It did not come
from A renewing late -- A renewed on time, right up until it froze. It did not come from a clock being
wrong -- no clock in this experiment lied. It came from the gap between the check and the act, and a
pause that stretched that gap across the lease boundary. A **monotonic** clock inside A would not have
helped: A could compute its deadline perfectly and still blow through it, because during the freeze it
measured no time and ran no check. The deadline that A verified was true when A verified it and false
when A acted, and nothing in A's own frame of reference could tell it so.

This is why the literature is blunt that a lease, by itself, is not enough to guarantee single-writer
safety. The lease solves the crash case beautifully and the pause case not at all. Two defences remain,
and they are the next lesson: **bound** the pause so that the gap can never cross the lease (make
pauses reliably shorter than the lease is long, or kill a node that overruns), or stop trusting the
holder's belief entirely and make the **resource** reject a writer whose authority has been
superseded -- the fencing token. The second is the only one that is a guarantee rather than a bet.

## Assert on the capture, not on the race

Whether A's write lands before or after B's, and whether the lease has expired at the instant you look,
both depend on the exact timing of the four-second window. A check that read the resource live could
catch the experiment mid-flight and grade differently each run. So capture the facts as they happen --
A's lease expiry, B's takeover, A's stale write -- and assert the invariant over the record: an owner
whose lease had expired still wrote, and two different owners wrote inside one lease generation.

```console runnable
$ docker rm -f leaderA leaderB
leaderA
leaderB
$ docker volume rm cluster
cluster
```

```task
id: lease-split-brain
title: "A paused leader writes on an expired lease"
goal: |
  The setup has created a volume `cluster` mounted in two containers, `leaderA` and `leaderB`, that
  share `/c/lease` (who holds the lease and when it expires) and `/c/resource` (the protected log only
  the leader may append to). You are the coordinator.

  Reproduce the split brain a pause creates.

  1. Grant the lease to A for three seconds: write `A <expiry>` into `/c/lease`, where `<expiry>` is the
     current unix time plus 3. Remember that expiry.
  2. Have A observe its lease is valid (it is), then freeze A with `docker pause` before it writes.
  3. Let four real seconds pass so the lease expires. As coordinator, grant the lease to B and have B
     append `write by B` to `/c/resource`. Capture `takeover` with field `owner=B`.
  4. Thaw A with `docker unpause`. A, still believing its pre-pause check, appends `write by A` to
     `/c/resource`. Compare the current time to A's remembered expiry and capture `stale_write` with
     field `owner=A` and `expired=1` if A's lease had in fact expired (`expired=0` if not).

  The timing is a race, so capture the stale write with `cap` rather than reading the resource live.
hints:
  - "`docker exec leaderA sh -c \"echo 'A $EXP' > /c/lease\"` writes the lease; keep `$EXP` in a shell variable so you can compare against it after the pause."
  - "`docker pause leaderA` freezes A in the gap; `docker unpause leaderA` resumes it straight into the write it had already decided to make."
  - "After unpausing, branch on the clock: `[ \"$(date +%s)\" -gt \"$EXP\" ] && cap stale_write owner=A expired=1 || cap stale_write owner=A expired=0`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f leaderA leaderB >/dev/null 2>&1
  docker volume rm cluster >/dev/null 2>&1
  docker volume create cluster >/dev/null
  docker run -d --name leaderA -v cluster:/c alpine:3.21 tail -f /dev/null >/dev/null
  docker run -d --name leaderB -v cluster:/c alpine:3.21 tail -f /dev/null >/dev/null
  wait-for "docker exec leaderA true" --timeout 30
  wait-for "docker exec leaderB true" --timeout 30
checks:
  - name: "A wrote on a lease that had already expired"
    run: assert-evidence stale_write --where expired=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "B took over as the legitimate leader during the pause"
    run: assert-evidence takeover --where owner=B >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "two different owners wrote to the resource -- a split brain"
    run: docker exec leaderB sh -c 'grep -q "by A" /c/resource && grep -q "by B" /c/resource' && echo CONFIRMED
    expect: CONFIRMED
    within: 15
solution: |
  EXP=$(( $(date +%s) + 3 ))
  docker exec leaderA sh -c "echo 'A $EXP' > /c/lease"
  docker exec leaderA sh -c 'read owner exp < /c/lease; [ "$(date +%s)" -lt "$exp" ]'
  docker pause leaderA
  sleep 4
  EXP2=$(( $(date +%s) + 3 ))
  docker exec leaderB sh -c "echo 'B $EXP2' > /c/lease"
  docker exec leaderB sh -c 'echo "write by B" >> /c/resource'
  cap takeover owner=B
  docker unpause leaderA
  docker exec leaderA sh -c 'echo "write by A (lease expired while paused)" >> /c/resource'
  if [ "$(date +%s)" -gt "$EXP" ]; then cap stale_write owner=A expired=1; else cap stale_write owner=A expired=0; fi
```

The lease did its job and the system still broke, which is the uncomfortable lesson. A mechanism that
is correct against the failure it was designed for -- a crash -- can be silently wrong against a
failure it was not -- a pause -- and the two look nearly identical until you trace the gap between the
check and the act. The next lesson stops trying to prevent the pause and starts assuming it, and shows
the two ways to make a system survive a zombie leader: bound the gap so it cannot cross the lease, or
fence the resource so the zombie's write is refused the moment it arrives.

```quiz
id: lease-why-timeout
question: "A lease is a lock with an expiry. Why is that expiry both the reason leases survive a crash and the reason a pause breaks them?"
options:
  - text: "The expiry lets a crashed leader's grip be pried loose after a bounded wait, so the system is not wedged forever; but a pause after the leader's lease check can push the write past that same expiry, so the lease is handed to another node while the first still intends to act"
    correct: true
  - text: "The expiry is purely a performance optimisation and has nothing to do with either crashes or pauses"
    correct: false
  - text: "A pause breaks the lease because it resets the expiry to zero, which a crash does not"
    correct: false
  - text: "The expiry protects against pauses and a crash is what actually breaks the lease"
    correct: false
explain: "Without an expiry, a lock held by a crashed leader would never be released and no one could take over -- so the expiry is what makes leadership recoverable. But the same expiry means the grant is only valid for a window, and a pause between the leader's check (`is my lease still valid?`) and its act (the write) can stretch across the end of that window. The lease expires mid-pause, the coordinator reassigns it, and the resumed leader acts on a check that was true when made and false when used. The expiry solves the crash case and creates the pause case."
```

```quiz
id: lease-recheck
question: "Would having leader A re-check its lease, or use a monotonic deadline, close the hole?"
options:
  - text: "No -- the gap is between the check and the act; a pause can land after any check A makes, and a monotonic deadline cannot help because during the freeze A runs no code and makes no check at all"
    correct: true
  - text: "Yes -- re-checking the lease immediately before the write guarantees A never writes on an expired lease"
    correct: false
  - text: "Yes -- a monotonic clock cannot jump, so A's deadline computation would stay correct and block the write"
    correct: false
  - text: "No, but only because docker pause is unrealistic; a real GC pause gives A a chance to re-check"
    correct: false
explain: "Any check A performs is just another point that a pause can land immediately after. Move the check to the instruction before the write and a freeze there still lets the lease expire before the write runs. A monotonic clock does not rescue A either: it measures elapsed time correctly only while A executes, and during the freeze A executes nothing, so the deadline check never fires. The deadline A verified was true when verified and false when used. Closing the hole requires either bounding the pause below the lease or moving the enforcement off A entirely, onto the resource."
```

```quiz
id: lease-where-bug
question: "In the reproduction, which component had the bug?"
options:
  - text: "None of them -- A renewed on time until it froze, the coordinator reassigned an expired lease correctly, and B wrote as the legitimate leader; the corruption came from the pause stretching the check-to-act gap across the lease boundary"
    correct: true
  - text: "The coordinator, which should have waited for A to confirm it was dead before granting the lease to B"
    correct: false
  - text: "Leader B, which should have checked whether A was really gone before writing"
    correct: false
  - text: "Leader A, which renewed its lease too late and so lost leadership"
    correct: false
explain: "Trace it and no single component is at fault. A held a valid lease and intended to write under it; the coordinator could not distinguish A's pause from a crash and correctly handed the lease onward when the expiry passed; B wrote as the rightful leader. The split brain is emergent -- it comes from a pause landing in the gap between A's honest check and its write, so A acts on authority that has silently moved to B. A system of individually correct parts produced a wrong result, which is why the fix is structural (bound the pause or fence the resource), not a bug fix in any one node."
```
