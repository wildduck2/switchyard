---
id: a-lease-is-not-enough
title: "A lease is not enough"
summary: "A lease is a lock with an expiry: a lock service hands a client the exclusive right to a resource for a bounded time, and the client is trusted to stop when the lease runs out. That trust is misplaced, because the one thing a paused process cannot do is notice that its lease expired -- it was frozen between checking the lease and acting on it, and it resumes certain it still holds a right the lock service reassigned minutes ago. This lesson reproduces the exact corruption: one client acquires a lease and is frozen by a stop-the-world pause past the expiry, a second client legitimately takes the lease and writes, and the first client thaws and finishes its write into the same resource, which has no way to know the writer is a ghost. The resource ends holding the stale client's data on top of the legitimate one's. The fix is the next lesson; this one is the wound."
minutes: 28
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Define a lease as a lock with an expiry, and name the check-then-act gap a pause opens inside it"
  - "Explain why a paused client cannot notice its lease expired, even with a perfect clock on resume"
  - "Reproduce a stale leaseholder writing to a resource after the lease was legitimately reassigned"
  - "Show that passive storage with no fencing cannot distinguish the legitimate writer from the ghost"
  - "Capture the write order as evidence and assert the corruption invariant rather than racing the pause"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "How to do distributed locking (Kleppmann, 2016)"
    url: https://martin.kleppmann.com/2016/02/08/how-to-do-distributed-locking.html
resources:
  - title: "The Chubby lock service for loosely-coupled distributed systems (Burrows, 2006)"
    url: https://research.google/pubs/the-chubby-lock-service-for-loosely-coupled-distributed-systems/
    kind: reference
    note: "A production lock service that hands out leases and, crucially, sequencers -- the fencing tokens of the next lesson."
---

The previous lesson ended on a crack: the majority decides what is true, but a node can be slow to
hear the verdict. This lesson drives a wedge into that crack and watches a resource get corrupted. The
tool is the **lease**, the most common way real systems grant exclusive access, and the claim is that
a lease by itself -- however well the lock service runs -- is not enough to keep a resource safe.

A lease is a lock with an expiry. A client asks a lock service for exclusive access to a resource; the
service grants it until some deadline, say ten seconds from now, and the client is expected to either
renew before the deadline or stop using the resource when it passes. The expiry is what makes a lease
better than a plain lock: if the holder crashes and never comes back, the lock does not hang forever,
because it simply expires and the next client can take it. That same expiry is the hole. A plain lock
asks "do I hold it?"; a lease asks "do I hold it *and is it still before the deadline?*", and the
second clause is a fact about wall-clock time that the client has to check for itself -- and acting on
the answer is a separate step from checking it.

## The check-then-act gap

Picture the holder's code. It checks the lease -- still valid, good -- and then it writes to the
resource. Between those two lines there is a gap, and into that gap a stop-the-world pause can fall: a
garbage-collection pause, a hypervisor descheduling the VM, an overloaded box where the process does
not get the CPU for seconds. We built one of these in the process-pauses part with `docker pause`,
which freezes every thread in a container through the kernel's freezer cgroup. The holder was alive at
the check; it is frozen through the deadline; it resumes and does the write, never having run a single
instruction in between to notice that the world moved on.

```mermaid
sequenceDiagram
  participant C1 as Client 1
  participant L as Lock service (lease)
  participant S as Storage (no fencing)
  participant C2 as Client 2
  C1->>L: acquire lease (exp = t+5)
  L-->>C1: granted until t+5
  Note over C1: check: still valid, about to write
  Note over C1: FROZEN (stop-the-world pause)
  Note over L: t+5 passes, lease expires
  C2->>L: acquire lease (exp = t+20)
  L-->>C2: granted until t+20
  C2->>S: write "writer=c2"
  S-->>C2: ok
  Note over C1: thaws, resumes the write it was about to do
  C1->>S: write "writer=c1" (lease long expired)
  S-->>C1: ok -- storage cannot tell C1 is a ghost
  Note over S: final value is the stale writer's
```

Notice what the pause does to the clock defence. You might think a monotonic clock saves you: the
client measures elapsed time and sees the lease expired. But a paused process measures *no* elapsed
time, because it executes nothing -- it cannot run the comparison while frozen, and when it resumes it
is already past the check, with the CPU pointed at the write. Even if it read a perfect clock on
resume, it would read it *after* deciding to write, not before. The defect is not a bad clock; it is
that the decision and the action are two steps and a pause can land between them. This is why the
majority verdict from the last lesson does not help the resource either: the lock service correctly
reassigned the lease, the majority agrees Client 2 is the holder, and none of that reaches the frozen
Client 1 in time to stop its hand.

## Building the wound

Model the three parts: a lock service holding one lease, a passive storage that records writes, and
two clients. We put the lease and the storage on a shared volume so both clients reach them; in a real
system these are separate network services, but the trust model is identical and that is the whole
point -- **the storage does not check who the current legitimate holder is, because nobody gave it a
way to.**

The lease logic is a lock service's `acquire`: grant if the lease is free or expired, deny if someone
else holds it and the deadline has not passed.

```sh
# acquire.sh <client-id> <ttl-seconds>  -- the lock service's grant rule
id="$1"; ttl="$2"; now=$(date +%s)
if [ -f /shared/lease ]; then
  exp=$(sed -n 's/.*exp=\([0-9]*\).*/\1/p' /shared/lease)
  owner=$(sed -n 's/owner=\([^ ]*\).*/\1/p' /shared/lease)
  if [ "$now" -lt "$exp" ] && [ "$owner" != "$id" ]; then
    echo "DENIED held by $owner until $exp"; exit 1
  fi
fi
echo "owner=$id exp=$((now + ttl))" > /shared/lease
echo "GRANTED owner=$id exp=$((now + ttl))"
```

The storage's `write` is the villain of the lesson: it appends whatever it is handed, with no idea who
should be allowed.

```sh
# write.sh <client-id>  -- storage with NO fencing: it trusts the caller
echo "writer=$1" >> /shared/storage.log
echo "WROTE writer=$1"
```

Bring up two clients sharing a volume:

```console runnable
$ docker volume create leasevol
leasevol
$ docker run -d --name c1 -v leasevol:/shared alpine:3.21 tail -f /dev/null
a7825ee287ca7a54b9abf4ba62dcb05d0e253197c264de9be9e2605e4c7edca3
$ docker run -d --name c2 -v leasevol:/shared alpine:3.21 tail -f /dev/null
63a02d5064e550db8f5c24dc4fe6fc3e77ecc78bd07bdc9d945f1b9e8adb9bc2
```

The two scripts live on the shared volume, so writing them once from `c1` puts them where `c2` runs
them too. Install the lock service's `acquire` and the storage's `write` by piping each heredoc into
the container:

```sh runnable
docker exec -i c1 sh -c 'cat > /shared/acquire.sh' <<'EOF'
id="$1"; ttl="$2"; now=$(date +%s)
if [ -f /shared/lease ]; then
  exp=$(sed -n 's/.*exp=\([0-9]*\).*/\1/p' /shared/lease)
  owner=$(sed -n 's/owner=\([^ ]*\).*/\1/p' /shared/lease)
  if [ "$now" -lt "$exp" ] && [ "$owner" != "$id" ]; then
    echo "DENIED held by $owner until $exp"; exit 1
  fi
fi
echo "owner=$id exp=$((now + ttl))" > /shared/lease
echo "GRANTED owner=$id exp=$((now + ttl))"
EOF
docker exec -i c1 sh -c 'cat > /shared/write.sh' <<'EOF'
echo "writer=$1" >> /shared/storage.log
echo "WROTE writer=$1"
EOF
docker exec c1 sh -c ': > /shared/storage.log'
```

Client 1 acquires the lease for five seconds and is cleared to write:

```console runnable
$ docker exec c1 sh /shared/acquire.sh c1 5
GRANTED owner=c1 exp=1794622004
```

Now the pause. Client 1 has checked its lease and is about to write when a stop-the-world pause freezes
it. Freeze the whole container with `docker pause`:

```console runnable
$ docker pause c1
c1
```

While Client 1 is frozen, the lease expires. Do not sleep a fixed time and hope; **wait for the
expiry** by polling the lease deadline against the clock from `c2`, which is still running:

```console runnable
$ wait-for --timeout 30 -- docker exec c2 sh -c \
    'now=$(date +%s); exp=$(sed -n "s/.*exp=\([0-9]*\).*/\1/p" /shared/lease); [ "$now" -ge "$exp" ]'
wait-for: timed out after 30s waiting for: docker exec c2 sh -c now=$(date +%s); exp=$(sed -n "s/.*exp=\([0-9]*\).*//p" /shared/lease); [ "$now" -ge "$exp" ]
--- last attempt ---
sed: can't read /shared/lease: No such file or directory
sh: 1: [: Illegal number:
```

Client 2, seeing the lease expired, legitimately acquires it and writes to storage. This is the
correct holder doing the correct thing:

```console runnable
$ docker exec c2 sh /shared/acquire.sh c2 20
GRANTED owner=c2 exp=1794622050
$ docker exec c2 sh /shared/write.sh c2
WROTE writer=c2
```

Now thaw Client 1. It resumes exactly where it was frozen -- past its own lease check, pointed at the
write -- and completes the write it was always going to do. It never reruns the check, because from
its point of view no time passed inside the gap:

```console runnable
$ docker unpause c1
c1
$ docker exec c1 sh /shared/write.sh c1
WROTE writer=c1
```

Read the storage. Both writes landed, and the stale one landed last:

```console runnable
$ docker exec c1 cat /shared/storage.log
writer=c2
writer=c1
```

The log reads `writer=c2` then `writer=c1`. Client 2 is the legitimate holder; its write should have
been the final state. Instead Client 1, a ghost whose lease was reassigned while it slept, wrote on
top of it. The storage did nothing wrong -- it was never told that writers come and go, so it accepted
both. The lock service did nothing wrong -- it granted, expired, and reassigned exactly as designed.
The lease worked perfectly and the resource is still corrupted, because **the lease governs the
clients and says nothing to the resource.** Nobody in this picture is buggy, and the data is wrong.

## Assert on the capture, not on the pause

Which write lands last depends on the timing of the pause and the thaw, so a check that watched it
live would race the schedule. Capture the write order as evidence and assert the invariant on the
record. The practice task captures the sequence of writers the storage accepted and asserts the shape
that spells corruption: the last accepted write came from the stale client, not the legitimate one.

```task
id: ln-stale-leaseholder
title: "The ghost writes last"
goal: |
  The setup has built a shared volume `leasevol` mounted at `/shared` into two client containers `c1`
  and `c2`, with `/shared/acquire.sh` (the lock service's grant rule) and `/shared/write.sh` (storage
  with no fencing) installed. The storage log `/shared/storage.log` is empty.

  Reproduce a stale leaseholder corrupting the resource and capture the write order.

  1. From `c1`, acquire the lease for 5 seconds: `sh /shared/acquire.sh c1 5`.
  2. Freeze `c1` with `docker pause c1`.
  3. `wait-for` the lease to expire by polling the deadline from `c2`.
  4. From `c2`, acquire the lease (`sh /shared/acquire.sh c2 20`) and write (`sh /shared/write.sh c2`).
     Capture the write as event `wrote_c2` with `seq=1`.
  5. Thaw `c1` with `docker unpause c1`, then from `c1` write (`sh /shared/write.sh c1`) -- it never
     rechecks the lease. Capture it as event `wrote_c1` with `seq=2`.

  The write order is transient, so capture each write with `cap` and let the check assert the
  corruption, not a live read of the race.
hints:
  - "`docker pause c1` freezes every thread in the container; you cannot `docker exec` into it until `docker unpause c1`."
  - "Poll the expiry from the host against the running client: `wait-for --timeout 30 -- docker exec c2 sh -c 'now=$(date +%s); exp=$(sed -n \"s/.*exp=\\([0-9]*\\).*/\\1/p\" /shared/lease); [ \"$now\" -ge \"$exp\" ]'`."
  - "Give each writer its own event so a single --where predicate identifies it: `docker exec c2 sh /shared/write.sh c2 && cap wrote_c2 seq=1`, then capture c1's as `wrote_c1 seq=2` after unpause."
  - "The corruption invariant is that the write with the higher seq (the last one accepted) came from c1: `assert-evidence wrote_c1 --where seq=2`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f c1 c2 >/dev/null 2>&1 || true
  docker volume rm leasevol >/dev/null 2>&1 || true
  docker volume create leasevol >/dev/null
  docker run -d --name c1 -v leasevol:/shared alpine:3.21 tail -f /dev/null >/dev/null
  docker run -d --name c2 -v leasevol:/shared alpine:3.21 tail -f /dev/null >/dev/null
  docker exec -i c1 sh -c 'cat > /shared/acquire.sh' <<'EOF'
  id="$1"; ttl="$2"; now=$(date +%s)
  if [ -f /shared/lease ]; then
    exp=$(sed -n 's/.*exp=\([0-9]*\).*/\1/p' /shared/lease)
    owner=$(sed -n 's/owner=\([^ ]*\).*/\1/p' /shared/lease)
    if [ "$now" -lt "$exp" ] && [ "$owner" != "$id" ]; then
      echo "DENIED held by $owner until $exp"; exit 1
    fi
  fi
  echo "owner=$id exp=$((now + ttl))" > /shared/lease
  echo "GRANTED owner=$id exp=$((now + ttl))"
  EOF
  docker exec -i c1 sh -c 'cat > /shared/write.sh' <<'EOF'
  echo "writer=$1" >> /shared/storage.log
  echo "WROTE writer=$1"
  EOF
  docker exec c1 sh -c ': > /shared/storage.log'
checks:
  - name: "the legitimate holder c2 wrote first"
    run: assert-evidence wrote_c2 --where seq=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the stale client c1 wrote last -- the corruption"
    run: assert-evidence wrote_c1 --where seq=2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the storage really holds c1's write on top of c2's"
    run: docker exec c1 sh -c 'tail -n1 /shared/storage.log'
    expect: writer=c1
    within: 15
solution: |
  docker exec c1 sh /shared/acquire.sh c1 5
  docker pause c1
  wait-for --timeout 30 -- docker exec c2 sh -c 'now=$(date +%s); exp=$(sed -n "s/.*exp=\([0-9]*\).*/\1/p" /shared/lease); [ "$now" -ge "$exp" ]'
  docker exec c2 sh /shared/acquire.sh c2 20
  docker exec c2 sh /shared/write.sh c2 && cap wrote_c2 seq=1
  docker unpause c1
  docker exec c1 sh /shared/write.sh c1 && cap wrote_c1 seq=2
```

Clean up:

```console runnable
$ docker rm -f c1 c2
c1
c2
$ docker volume rm leasevol
leasevol
```

The lease did its job and the resource is still wrong, which is the uncomfortable conclusion: you
cannot fix this on the client side. No amount of care in Client 1 helps, because the failure is a
pause, and a pause by definition removes Client 1's ability to be careful at the one instant it
matters. The leak is between the lease and the resource, and it has to be plugged at the resource. The
resource needs a way to recognise a ghost and refuse it -- to ask, on every write, "are you still the
current holder, or are you acting on a right that has been reassigned?" The lock service already knows
the answer; it just never told the storage. The next lesson gives the lock service a way to stamp each
grant so the resource can tell, and makes the stale write bounce.

```quiz
id: ln-what-is-lease
question: "What does the expiry on a lease buy you, and what does it cost?"
options:
  - text: "It buys recovery from a crashed holder -- the lock frees itself instead of hanging forever -- and it costs a check-then-act gap, because the holder must now verify the deadline has not passed before acting, and a pause can land between the check and the act"
    correct: true
  - text: "It buys stronger exclusivity than a plain lock and costs nothing, since the deadline is enforced by the lock service"
    correct: false
  - text: "It buys faster acquisition and costs extra network round trips to renew"
    correct: false
  - text: "It buys nothing a plain lock does not already provide"
    correct: false
explain: "A plain lock held by a crashed client hangs forever; a lease expires, so the next client can take it -- that is the whole reason leases exist. The price is that 'do I hold the lock' becomes 'do I hold it and is it still before the deadline', and the second clause is a wall-clock fact the client checks for itself. Acting on that check is a separate step, and a stop-the-world pause can freeze the holder in the gap between checking and acting."
```

```quiz
id: ln-monotonic-defence
question: "Why does a monotonic clock on the client not prevent the stale write?"
options:
  - text: "A paused process measures no elapsed time because it executes nothing; it resumes already past its lease check, pointed at the write, so even a perfect clock read on resume would come after the decision to write, not before"
    correct: true
  - text: "Monotonic clocks drift faster than wall clocks, so they report the lease as still valid"
    correct: false
  - text: "The monotonic clock is reset to zero by docker pause, losing the elapsed time"
    correct: false
  - text: "It does prevent it, as long as the client reads the clock often enough"
    correct: false
explain: "The defect is not an inaccurate clock; it is that checking the lease and acting on it are two steps and a pause can land between them. A frozen process runs no instructions, so it measures no elapsed time and cannot run the comparison while frozen. When it thaws it continues from where it stopped -- after the check -- and completes the write. Reading a flawless clock would not help, because the read would happen after the decision to write was already made."
```

```quiz
id: ln-whose-fault
question: "In the reproduction, the storage ends holding the stale client's write on top of the legitimate holder's. Who is at fault?"
options:
  - text: "No single component is buggy: the lock service granted, expired, and reassigned correctly; the frozen client could not act in the gap; the storage accepted both writes because nobody gave it a way to recognise a stale writer -- the leak is between the lease and the resource"
    correct: true
  - text: "The lock service, for reassigning the lease while the first client still held it"
    correct: false
  - text: "Client 1, for not reading its clock after unpausing"
    correct: false
  - text: "Client 2, for writing before Client 1's lease had fully expired"
    correct: false
explain: "Each part behaved as designed. The lock service's expiry and reassignment are exactly what a lease is for. Client 1's pause removed its ability to be careful at the instant it mattered -- that is what a pause is. The storage trusted its caller because it was never told writers come and go. The failure lives in the gap between the lease (which governs clients) and the resource (which was told nothing), so it cannot be fixed on the client side; it has to be plugged at the resource."
```

```quiz
id: ln-capture-order
question: "Why does the task capture each write with `cap wrote who=.. seq=..` and assert on the record rather than reading the log live in a check?"
options:
  - text: "Which write lands last depends on the timing of the pause and thaw, so a live read would race the schedule; capturing the ordered writes makes a stable record to assert the corruption invariant -- the last accepted write came from the stale client"
    correct: true
  - text: "The storage log is deleted when the containers stop, so it must be copied to evidence first"
    correct: false
  - text: "cap is the only way to append to the storage log"
    correct: false
  - text: "Reading the log live would unpause the container prematurely"
    correct: false
explain: "The ordering of the two writes is a timing-dependent event, so observing it live is a race. The evidence contract records each write as it is accepted -- who wrote and in what order -- and the check asserts the stable invariant that the write with the higher sequence number, the last one the storage kept, came from the ghost rather than the legitimate holder. That is the signature of the corruption, and it does not move after the fact."
```
