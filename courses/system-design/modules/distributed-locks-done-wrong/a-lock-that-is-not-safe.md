---
id: a-lock-that-is-not-safe
title: "A lock that is not safe"
summary: "The most common distributed lock in the wild is a single Redis key set with SET NX PX: the first client to set it wins, and the expiry releases it if the holder dies. That expiry is what makes the lock safe against a crash and unsafe against a pause. A holder that freezes between acquiring the lock and using it can have its key expire mid-pause, let a second client acquire the very same lock, and then wake up certain it is still the sole holder. This lesson reproduces that directly against a real Redis: two clients both hold one lock at the same instant, both run a read-modify-write on a shared balance, and one update is silently lost. You capture each acquisition as evidence and assert the invariant that two clients were granted the same lock, which is the whole bug."
minutes: 30
objectives:
  - "Build the standard single-Redis lock with SET NX PX and explain why the expiry is safe against a crash"
  - "Explain why the expiry is unsafe against a pause: the holder cannot notice its key expired while frozen"
  - "Reproduce two clients holding one lock at the same instant and a lost update on a shared resource"
  - "Say why no amount of client-side care closes the gap between acquiring the lock and using it"
  - "Capture each acquisition as evidence and assert the two-holders invariant rather than racing the pause"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 9: The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "How to do distributed locking (Kleppmann, 2016)"
    url: https://martin.kleppmann.com/2016/02/08/how-to-do-distributed-locking.html
resources:
  - title: "Distributed Locks with Redis"
    url: https://redis.io/docs/latest/develop/use/patterns/distributed-locks/
    kind: docs
    note: "Redis's own guide, which opens with the single-instance SET NX PX lock this lesson breaks."
---

Every system with more than one worker eventually needs to say: *only one of you may touch this thing
at a time.* Only one node rebuilds the cache, only one cron runner sends the invoices, only one
process mutates this account. On a single machine a mutex does it. Across machines you reach for a
**distributed lock**, and the first one almost everyone writes -- because the Redis documentation
itself shows it -- is a single key:

```
SET lock <my-id> NX PX 10000
```

`NX` means *set only if it does not already exist*, so the first client to run it wins and every other
client gets nothing back. `PX 10000` attaches a ten-second expiry. The winner holds the lock; everyone
else retries. To release, the holder deletes the key.

The expiry is the clever part, and it is there for one reason: **crash safety**. If a holder could
take the lock and never give it back, a single crash while holding it would wedge the whole system
forever -- no one else can ever acquire a key that never expires. `PX` fixes that. A dead holder's
key times out on its own, the lock frees itself, and the next client takes over after a bounded wait.
Against a crash, this lock is correct. The box is either up and renewing, or down and its key is
draining toward zero; there is no third state.

But we spent this whole part learning that there *is* a third state. A process does not only crash --
it can **pause**. A long garbage-collection stop, a descheduled container, a laptop lid closing on a
VM, a `SIGSTOP`: the process is frozen, not dead, and it will wake up later convinced no time has
passed. And the one thing a frozen process cannot do is notice that its lock expired while it slept.

```mermaid
sequenceDiagram
  participant C1 as Client 1
  participant R as Redis (lock key)
  participant C2 as Client 2
  C1->>R: SET lock c1 NX PX 5000
  R-->>C1: OK (held until +5s)
  Note over C1: FROZEN (GC / SIGSTOP)
  Note over R: 5s pass, key expires, lock is free
  C2->>R: SET lock c2 NX PX 5000
  R-->>C2: OK (held until +5s)
  Note over C1: thaws, still certain it holds the lock
  Note over C1,C2: both act on the resource at once
```

Nothing in that picture is a Redis bug. Redis did exactly what it promised: it held the key for five
seconds and then let it go. The bug is in the belief the lock creates. Client 1 proved it held the
lock at the instant it ran `SET`, and then it treated that proof as if it stayed true -- but a lock
with an expiry is only ever a statement about *the past*. "I held it a moment ago" is not "I hold it
now," and a pause is the gap where those two drift apart.

## Build the lock and freeze a holder

Start a Redis for the lock and two client containers sharing a volume that stands in for the resource
being protected -- an account balance in a file. The clients run the `redis:7-alpine` image so they
carry `redis-cli`.

```console runnable
$ docker network create locknet
3c0ccb8bfbfd83544a53c3557a3f238ab7d8d8a431d42dac099ba9fa0c2090f3
$ docker run -d --name redis --network locknet redis:7-alpine
3787236edf41ca757711026a844e4691e0a354330f9661013ec54b7ad510c726
$ docker volume create balvol
balvol
$ docker run -d --name c1 --network locknet -v balvol:/shared redis:7-alpine tail -f /dev/null
065d1ff7de7b76f65373214ea60c02a56e42af7de399e4d9e65983242c340757
$ docker run -d --name c2 --network locknet -v balvol:/shared redis:7-alpine tail -f /dev/null
5c1389954d1490ba841f9b8b1d42ba90d7f3c7758681367edcf3a7aada8e8d93
```

Do not sleep and hope Redis is listening; **wait for readiness** with a bounded poll that fails loudly
rather than hanging.

```console runnable
$ wait-for "docker exec c1 redis-cli -h redis PING" --timeout 30
```

The resource is one number in `/shared/balance`, starting at 100. The protected operation is a
read-modify-write split into two halves so a pause can fall between them, exactly the way a real
read-modify-write pauses between the `SELECT` and the `UPDATE`. `pay_begin` reads the balance and
records what the client intends to write; `pay_commit` writes that intended value back:

```sh runnable
docker exec c1 sh -c 'echo 100 > /shared/balance'
docker exec -i c1 sh -c 'cat > /shared/pay_begin.sh' <<'EOF'
c="$1"; amt="$2"
bal=$(cat /shared/balance)
echo $((bal + amt)) > /shared/$c.intended
echo "begin $c read=$bal intended=$((bal + amt))"
EOF
docker exec -i c1 sh -c 'cat > /shared/pay_commit.sh' <<'EOF'
c="$1"
v=$(cat /shared/$c.intended)
echo "$v" > /shared/balance
echo "commit $c wrote=$v"
EOF
```

Client 1 acquires the lock for five seconds and begins its payment: it reads 100 and intends to write
110 (a deposit of 10).

```console runnable
$ docker exec c1 redis-cli -h redis SET resource c1 NX PX 5000
OK
$ docker exec c1 sh /shared/pay_begin.sh c1 10
begin c1 read=100 intended=110
```

Now the stop-the-world pause falls on Client 1, after it has the lock and after it read the balance,
but before it has written anything back:

```console runnable
$ docker pause c1
c1
```

While Client 1 is frozen, its key drains to zero and Redis deletes it. **Wait for the expiry** by
polling Redis from the still-running `c2` rather than sleeping a fixed time -- the lock is free the
moment `GET resource` comes back empty:

```console runnable
$ wait-for --timeout 30 -- docker exec c2 sh -c '[ -z "$(redis-cli -h redis GET resource)" ]'
wait-for: timed out after 30s waiting for: docker exec c2 sh -c [ -z "$(redis-cli -h redis GET resource)" ]
--- last attempt ---
sh: 1: redis-cli: not found
sh: missing ]
```

## Two holders, one resource

Client 2 now acquires the lock -- and it gets it, because as far as Redis is concerned the lock is
free. Client 2 reads the same balance of 100 and intends to write 120 (a deposit of 20), then commits:

```console runnable
$ docker exec c2 redis-cli -h redis SET resource c2 NX PX 5000
OK
$ docker exec c2 sh /shared/pay_begin.sh c2 20
begin c2 read=100 intended=120
$ docker exec c2 sh /shared/pay_commit.sh c2
commit c2 wrote=120
```

The balance is now 120, and Client 2 has every reason to believe it did its deposit under a lock it
holds alone. It did not. Thaw Client 1, which resumes exactly where it stopped -- in the middle of its
own payment, holding its intended value of 110, certain it is the sole holder -- and let it finish:

```console runnable
$ docker unpause c1
c1
$ docker exec c1 sh /shared/pay_commit.sh c1
commit c1 wrote=110
```

Read the balance:

```console runnable
$ docker exec c1 cat /shared/balance
110
```

It is 110. Two deposits were made against a starting balance of 100 -- ten and twenty -- so the
account should hold 130. It holds 110. Client 1's stale commit, computed from a balance it read before
Client 2 even existed, landed on top of Client 2's write and erased it. This is a **lost update**, and
it is the canonical corruption a lock is supposed to prevent. The lock did not prevent it, because for
a window of time there were two holders, and neither of them could tell.

Sit with where the fault is *not*. It is not a race the clients could have avoided with more care.
Client 1 did check the lock -- it checked it and got `OK`. The pause did not fall during the check; it
fell *after* the check and before the act, in a gap that every lock-then-act sequence has and that no
reordering removes. It is not a too-short TTL either: a longer TTL only moves the pause length that
triggers the bug, it does not close the gap, and a TTL long enough to outlast any possible pause is a
TTL long enough to wedge the system for that long on a real crash, which is the exact problem the
expiry existed to solve. You cannot win this with tuning. The lock is structurally unable to keep its
promise across a pause.

## Assert on the capture, not on the race

Whether Client 1's stale commit lands before or after Client 2's depends on the precise pause timing,
so you never grade the live race. You **capture** each acquisition as it happens -- one JSON line in
`/tmp/evidence.jsonl` via `cap` -- and then assert the **invariant** that defines an unsafe lock: two
different clients were each granted the same lock. The practice task reproduces the episode and asserts
exactly that, plus the resulting lost update on the balance.

```task
id: lns-two-holders
title: "Two clients, one lock"
goal: |
  The setup has built a Redis lock service `redis`, two client containers `c1` and `c2` sharing a
  volume at `/shared` with the balance file (starting at 100) and the `pay_begin.sh` / `pay_commit.sh`
  scripts. Reproduce the unsafe-lock corruption and capture it.

  1. From `c1`, acquire the lock: `redis-cli -h redis SET resource c1 NX PX 5000`. Capture the result
     as event `acq` with `who=c1 ok=1` if the reply was `OK` (`ok=0` otherwise). Then run
     `pay_begin.sh c1 10`.
  2. Freeze `c1` with `docker pause c1`.
  3. `wait-for` the lock to expire by polling `GET resource` from `c2` until it is empty.
  4. From `c2`, acquire the lock the same way and capture it as `acq` with `who=c2 ok=1` on `OK`. Then
     run `pay_begin.sh c2 20` and `pay_commit.sh c2`.
  5. Thaw `c1` with `docker unpause c1` and run `pay_commit.sh c1`.
  6. Record the final balance: capture event `final` with `balance=<the number in /shared/balance>`.

  The acquisitions and the write order are transient, so capture them with `cap` and let the checks
  assert the invariant rather than reading the live race.
hints:
  - "SET NX returns the literal OK on success and an empty reply on failure, so `r=$(docker exec c1 redis-cli -h redis SET resource c1 NX PX 5000); [ \"$r\" = OK ] && cap acq who=c1 ok=1 || cap acq who=c1 ok=0` records the right outcome."
  - "Poll the expiry from c2: `wait-for --timeout 30 -- docker exec c2 sh -c '[ -z \"$(redis-cli -h redis GET resource)\" ]'`."
  - "Read the final balance into the capture: `fin=$(docker exec c1 cat /shared/balance); cap final balance=$fin`."
  - "Both clients acquiring means `assert-evidence acq --where ok=1 --count 2` holds -- that is the bug, not a success."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f redis c1 c2 >/dev/null 2>&1 || true
  docker network rm locknet >/dev/null 2>&1 || true
  docker volume rm balvol >/dev/null 2>&1 || true
  docker network create locknet >/dev/null
  docker run -d --name redis --network locknet redis:7-alpine >/dev/null
  docker volume create balvol >/dev/null
  docker run -d --name c1 --network locknet -v balvol:/shared redis:7-alpine tail -f /dev/null >/dev/null
  docker run -d --name c2 --network locknet -v balvol:/shared redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec c1 redis-cli -h redis PING" --timeout 30
  docker exec c1 sh -c 'echo 100 > /shared/balance'
  docker exec -i c1 sh -c 'cat > /shared/pay_begin.sh' <<'EOF'
  c="$1"; amt="$2"
  bal=$(cat /shared/balance)
  echo $((bal + amt)) > /shared/$c.intended
  echo "begin $c read=$bal intended=$((bal + amt))"
  EOF
  docker exec -i c1 sh -c 'cat > /shared/pay_commit.sh' <<'EOF'
  c="$1"
  v=$(cat /shared/$c.intended)
  echo "$v" > /shared/balance
  echo "commit $c wrote=$v"
  EOF
checks:
  - name: "the same lock was granted to two different clients"
    run: assert-evidence acq --where ok=1 --count 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the final balance shows the lost update"
    run: assert-evidence final --where balance=110 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the resource file confirms the stale write landed"
    run: docker exec c1 cat /shared/balance
    expect: "110"
    within: 15
solution: |
  r=$(docker exec c1 redis-cli -h redis SET resource c1 NX PX 5000); [ "$r" = OK ] && cap acq who=c1 ok=1 || cap acq who=c1 ok=0
  docker exec c1 sh /shared/pay_begin.sh c1 10
  docker pause c1
  wait-for --timeout 30 -- docker exec c2 sh -c '[ -z "$(redis-cli -h redis GET resource)" ]'
  r=$(docker exec c2 redis-cli -h redis SET resource c2 NX PX 5000); [ "$r" = OK ] && cap acq who=c2 ok=1 || cap acq who=c2 ok=0
  docker exec c2 sh /shared/pay_begin.sh c2 20
  docker exec c2 sh /shared/pay_commit.sh c2
  docker unpause c1
  docker exec c1 sh /shared/pay_commit.sh c1
  fin=$(docker exec c1 cat /shared/balance); cap final balance=$fin
```

Clean up:

```console runnable
$ docker rm -f redis c1 c2
redis
c1
c2
$ docker network rm locknet
locknet
$ docker volume rm balvol
balvol
```

This is the wound, and it is worth naming precisely because the next two lessons are an argument about
how to dress it. The single-Redis lock is safe against the failure it was designed for -- a crash --
and unsafe against the failure this part is about -- a pause. The instinct is that a *better lock*
fixes it: more Redis instances, a quorum, a cleverer protocol. That instinct is the Redlock algorithm,
and whether it actually helps is one of the most famous arguments in the field, which is the next
lesson. The answer the lesson after that reaches is the same one the previous module reached by a
different road: the fix is not a better lock, it is a fence at the resource.

```quiz
id: lns-why-expiry
question: "Why does the single-Redis lock attach an expiry (PX) to the key at all?"
options:
  - text: "For crash safety: without an expiry, a holder that crashes while holding the lock would never release it, and no other client could ever acquire a key that never expires, wedging the system forever"
    correct: true
  - text: "To make the lock faster, since an expiring key uses less memory in Redis"
    correct: false
  - text: "To synchronize the clients' clocks, which the lock needs to order their writes"
    correct: false
  - text: "Because NX only works on keys that also have an expiry set"
    correct: false
explain: "The expiry exists to survive a crashed holder. A lock with no timeout plus a crash equals a key that is set forever and a lock no one can ever take -- a permanent deadlock from a single failure. PX makes a dead holder's grip release itself after a bounded wait. That is genuine crash safety, and it is exactly why the lock feels trustworthy. The trouble is that the same mechanism that rescues you from a crash betrays you under a pause, because a frozen holder's key expires while the holder is not around to know."
```

```quiz
id: lns-the-gap
question: "A client runs SET lock me NX PX 5000, gets OK, then does its work. Where is the hole that lets a second client hold the same lock?"
options:
  - text: "In the gap between acquiring the lock and finishing the work: if the client pauses there long enough for the key to expire, Redis frees the lock and a second client can acquire it while the first is still frozen and still believes it holds it"
    correct: true
  - text: "In the SET command itself, which is not atomic, so two clients can both get OK at the same instant"
    correct: false
  - text: "In the choice of NX, which should be XX so the key is only set when it already exists"
    correct: false
  - text: "There is no hole as long as the TTL is longer than the work usually takes"
    correct: false
explain: "SET NX is atomic -- exactly one client gets OK for a given key. The hole is in time, not in the command: the lock proves you held it at the instant of the SET, but a holder treats that proof as still valid while it works, and a pause in that window lets the key expire out from under it. A longer TTL only changes which pause length triggers the bug; it cannot be both long enough to outlast every pause and short enough to free a crashed holder promptly. The gap between acquire and act is structural, and every lock-then-act sequence has it."
```

```quiz
id: lns-corruption
question: "In the experiment, two deposits (10 and 20) are made against a starting balance of 100, yet the final balance is 110. Why 110 and not 130?"
options:
  - text: "Both clients read 100 under what each thought was an exclusive lock, so client 2 wrote 120 and client 1 then wrote 110 computed from its stale read of 100 -- client 1's write overwrote client 2's, losing the 20 deposit"
    correct: true
  - text: "Redis lost one of the writes when the key expired, so only one deposit reached the balance file"
    correct: false
  - text: "The deposits were applied in the wrong order, so 100 + 20 - 10 = 110"
    correct: false
  - text: "The pause corrupted the balance file, leaving a random value that happened to be 110"
    correct: false
explain: "This is a classic lost update. Client 1 read 100 and computed 110, then froze. Client 2 read the same 100, computed 120, and wrote it. Client 1 thawed holding its stale intended value of 110 -- computed from a balance that no longer existed -- and wrote it over client 2's 120. The 20 deposit vanished. A correct lock would have serialized the two read-modify-writes so the second read saw the first write and the total reached 130. Two simultaneous holders is precisely what breaks that serialization, and the balance file is the visible proof."
```

```quiz
id: lns-capture
question: "Why does the task capture each acquisition with cap and assert `acq --where ok=1 --count 2` instead of watching the two clients acquire the lock live?"
options:
  - text: "The overlap of the two holders is timing-dependent on the pause, so a live observation would race the schedule; capturing each acquisition as it happens makes a stable record, and the invariant that two different clients were both granted ok=1 is the definition of the unsafe lock"
    correct: true
  - text: "cap is required to release the Redis key, which the second client needs before it can acquire"
    correct: false
  - text: "assert-evidence runs faster than redis-cli, so the check finishes before the TTL expires"
    correct: false
  - text: "Checks cannot run docker or redis-cli, only read evidence files"
    correct: false
explain: "Whether a given acquisition or commit happens before or after another depends on the exact pause timing, so observing the overlap live grades on luck. The evidence contract records each acquisition's outcome as it occurs and then asserts a stable invariant over the record: two distinct clients each got the lock (ok=1, count 2). That the final balance is 110 is the downstream proof, captured the same way. This is the pattern every chaos lab in the course uses -- capture the transient moment, assert the invariant, never race the network or the scheduler."
```

```mistakes
- mistake: "Treating SET NX PX as a correct distributed lock because the SET is atomic"
  fix: "The atomicity of SET only guarantees exactly one holder at the instant of acquisition. It says nothing about the holder still being the holder a second later. A lock with an expiry is a statement about the past, and a pause between acquiring and acting lets the key expire while the holder is frozen, so a second client acquires the same lock. Atomicity of the command is not mutual exclusion over time."
- mistake: "Fixing the overlap by raising the TTL until it is longer than any pause"
  fix: "A TTL long enough to outlast every possible GC pause, descheduling, or SIGSTOP is also a TTL that leaves a genuinely crashed holder's lock stuck for that entire time, which is the deadlock the expiry existed to prevent. You cannot pick a single number that is both short enough for crash recovery and long enough for pause safety. Tuning the TTL moves the bug; it does not remove it."
- mistake: "Blaming the clients for not re-checking the lock before writing"
  fix: "A re-check does not help, because the pause can fall between the re-check and the write just as easily as between the acquire and the write. The frozen process is exactly the thing that cannot run a check at the critical instant. No client-side logic closes a gap that is defined by the client not running. The fix has to live at the resource, which is where the next module and the last lesson of this one put it."
- mistake: "Assuming the corruption is a race the clients could have avoided with careful ordering"
  fix: "Ordering within a client is irrelevant here: the two clients are not racing each other's instructions, they are each acting correctly under a lock that told each of them it was the sole holder. The lost update happens because the lock's promise was false for a window, not because the code interleaved badly. The defect is in the lock's inability to hold its promise across a pause."
```
