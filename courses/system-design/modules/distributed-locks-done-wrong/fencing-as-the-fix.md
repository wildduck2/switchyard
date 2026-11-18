---
id: fencing-as-the-fix
title: "Fencing as the fix"
summary: "The Redlock debate ends on one point both sides concede: if an overlap corrupts the resource, the resource itself must refuse a superseded holder's write, and the only way it can is a monotonically increasing fencing token checked on every write. This lesson takes the exact unsafe Redis lock from the first lesson of the module, bolts a fencing token onto it with INCR, and adds a highest-token guard at the resource. Rerun the identical pause: the thawed ghost presents its old token to a resource that has already accepted a newer one, and the write bounces. The lesson closes on the part of the debate that decides which lock to build on -- a single Redis INCR is not a trustworthy monotonic source across failover, which is why correctness-critical fencing tokens come from a consensus store, and why the lock algorithm matters far less than where the number comes from."
minutes: 30
objectives:
  - "Add a fencing token to the Redis lock with INCR and a highest-token guard at the resource"
  - "Rerun the first lesson's pause and prove the thawed ghost's write is refused while the legitimate one stands"
  - "Explain why the fence lives at the resource and no lock algorithm removes that requirement"
  - "Explain why a single Redis INCR is not a safe monotonic source across failover, and what is"
  - "Capture each write's accept-or-refuse result as evidence and assert the fencing invariant"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 9: The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "How to do distributed locking (Kleppmann, 2016)"
    url: https://martin.kleppmann.com/2016/02/08/how-to-do-distributed-locking.html
resources:
  - title: "Is Redlock safe? (antirez's reply, 2016)"
    url: https://antirez.com/news/101
    kind: article
    note: "The reply that agrees the resource must do the real safety work once correctness is on the line."
  - title: "etcd learning: data model and revisions"
    url: https://etcd.io/docs/latest/learning/data_model/
    kind: reference
    note: "etcd's revision is a consensus-backed monotonic counter -- a production fencing token that survives failover."
---

The debate settled nothing about which lock to use and everything about what a lock cannot do. If an
overlap corrupts the resource, no lock -- single key, Redlock, or ZooKeeper -- can be trusted on its
own, because every one of them frees the lock on a timeout, and a holder that pauses past the timeout
resumes believing a lie. The fix both authors end up pointing at is the one the previous module reached
from the lease: the **resource** must be able to refuse a write from a holder whose lock has been
superseded, and the only thing that lets it is a **fencing token** -- a number the lock service hands
out that only ever increases, carried on every write, and checked at the resource against the highest
it has ever accepted.

This lesson does exactly that to the unsafe Redis lock from the first lesson of the module. The lock
barely changes. All the new safety lives in one comparison at the resource.

## The token and the guard

The lock service gains one move: after a client acquires the key, it also fetches a token by running
`INCR` on a counter in Redis, which returns a strictly larger integer to every caller. The client
carries that token on every write. The resource gains one piece of state: the highest token it has
accepted. On each write it compares -- strictly higher is accepted and becomes the new high, anything
equal or lower is refused, because a lower token can only come from a holder the lock service has
already moved past.

```mermaid
flowchart TB
  W["Write arrives with token T"] --> C{"T > highest<br/>token the resource<br/>has accepted?"}
  C -->|yes| A["Accept, set highest = T"]
  C -->|"no (T <= highest)"| R["Refuse: a newer holder exists"]
```

This works for the same reason the previous module's fence did, and it is worth restating in the Redis
lock's terms. A paused client cannot bump its token -- the `INCR` happened at acquire time, before the
freeze, and a frozen process acquires nothing. So however long it sleeps it wakes holding the *same*
token. Meanwhile the lock's key expired, a second client acquired the lock and ran `INCR` to get a
*larger* token, wrote to the resource, and raised the resource's high-water mark. When the ghost thaws
and writes with its old, now-smaller number, that number is the evidence of its staleness and the
resource bounces it. The ghost does not need to know it is a ghost, does not need a correct clock, does
not need to recheck anything. The resource catches it from the number alone.

```mermaid
sequenceDiagram
  participant C1 as Client 1 (token 1)
  participant R as Redis (lock + INCR)
  participant S as Resource (highest seen)
  participant C2 as Client 2 (token 2)
  C1->>R: SET resource c1 NX PX 5000 -> OK
  C1->>R: INCR fence -> 1
  Note over C1: FROZEN
  Note over R: lock key expires
  C2->>R: SET resource c2 NX PX 5000 -> OK
  C2->>R: INCR fence -> 2
  C2->>S: write, token 2
  Note over S: 2 > 0, accept; highest = 2
  S-->>C2: ACCEPTED
  Note over C1: thaws, writes with old token 1
  C1->>S: write, token 1
  Note over S: 1 <= 2, REFUSE
  S-->>C1: REFUSED (stale)
```

## Bolt it onto the lock

Bring up the same shape as the first lesson -- a Redis for the lock, two clients on a shared volume for
the resource:

```console runnable
$ docker network create locknet
f4309b694190d3c75bc8b90502bc5da44726c60d60642f043b5d5206c4a9d47a
$ docker run -d --name redis --network locknet redis:7-alpine
f2a943b6abc7ffae2822634e51ab6fff19848df95933ead9c5f3146f8c31613f
$ docker volume create fencevol
fencevol
$ docker run -d --name c1 --network locknet -v fencevol:/shared redis:7-alpine tail -f /dev/null
802b209db5f5461f202be5cf0e96b10366f443f57034134374408129fbff1783
$ docker run -d --name c2 --network locknet -v fencevol:/shared redis:7-alpine tail -f /dev/null
40563978e88eac76d8ea42254b490705b13b16c0d94199234d2a944d79b9a14e
```

```console runnable
$ wait-for "docker exec c1 redis-cli -h redis PING" --timeout 30
```

`acquire.sh` takes the lock with `SET NX PX` and, on success, fetches a fencing token with `INCR fence`
and prints it. `write.sh` is the resource guard: it keeps its highest accepted token in
`/shared/storage_max_token` and refuses anything not strictly higher.

```sh runnable
docker exec -i c1 sh -c 'cat > /shared/acquire.sh' <<'EOF'
id="$1"; ttl="$2"
r=$(redis-cli -h redis SET resource "$id" NX PX "$ttl")
if [ "$r" != "OK" ]; then echo "DENIED owner=$id"; exit 1; fi
tok=$(redis-cli -h redis INCR fence)
echo "GRANTED owner=$id token=$tok"
EOF
docker exec -i c1 sh -c 'cat > /shared/write.sh' <<'EOF'
id="$1"; tok="$2"
max=$(cat /shared/storage_max_token 2>/dev/null); [ -z "$max" ] && max=0
if [ "$tok" -le "$max" ]; then
  echo "REFUSED writer=$id token=$tok <= max=$max"; exit 1
fi
echo "$tok" > /shared/storage_max_token
echo "writer=$id token=$tok" >> /shared/storage.log
echo "ACCEPTED writer=$id token=$tok"
EOF
docker exec c1 sh -c ': > /shared/storage.log'
```

Client 1 acquires the lock and is granted token 1. The token is the number it must carry on every
write:

```console runnable
$ docker exec c1 sh /shared/acquire.sh c1 5000
GRANTED owner=c1 token=1
```

The same pause from the first lesson falls on Client 1, after it has its token and before it writes:

```console runnable
$ docker pause c1
c1
```

While Client 1 is frozen, the lock key expires. **Wait for the expiry** by polling Redis from the
running `c2` rather than sleeping:

```console runnable
$ wait-for --timeout 30 -- docker exec c2 sh -c '[ -z "$(redis-cli -h redis GET resource)" ]'
wait-for: timed out after 30s waiting for: docker exec c2 sh -c [ -z "$(redis-cli -h redis GET resource)" ]
--- last attempt ---
sh: 1: redis-cli: not found
sh: missing ]
```

Client 2 legitimately acquires the lock -- it runs `INCR` and is granted token 2, strictly larger --
and writes. The resource has seen nothing, so token 2 beats the initial highest of 0 and the write is
accepted:

```console runnable
$ docker exec c2 sh /shared/acquire.sh c2 20000
GRANTED owner=c2 token=2
$ docker exec c2 sh /shared/write.sh c2 2
ACCEPTED writer=c2 token=2
```

Now thaw Client 1 and let it do the write it was frozen in the middle of. It still holds token 1, and
it presents it to a resource whose highest accepted token is now 2:

```console runnable
$ docker unpause c1
c1
$ docker exec c1 sh /shared/write.sh c1 1
REFUSED writer=c1 token=1 <= max=2
```

`REFUSED writer=c1 token=1 <= max=2`. The ghost's write bounced. Read the resource log and its
high-water mark to confirm only the legitimate write stands:

```console runnable
$ docker exec c1 cat /shared/storage.log
writer=c2 token=2
$ docker exec c1 cat /shared/storage_max_token
2
```

The log holds one line, `writer=c2 token=2`, and the highest seen is 2. Compare with the first lesson,
where the identical pause left Client 1's stale write sitting on top of Client 2's and the balance
wrong. Nothing changed on the client side -- Client 1 was just as frozen, just as certain, just as
careless on resume. The only new thing is a single comparison at the resource, and it is enough. The
fence is not clever; it is the one check in the one place that was always able to make it.

## Which lock to put underneath

The fence fixes the corruption regardless of which lock issued the token, and that is exactly the
resolution of the debate: once correctness rests on the resource validating a monotonic token, the lock
is an optimization and the token is the thing you trust. Which throws the real question into relief --
**can you trust this token?**

Here the token comes from a single Redis `INCR`, and a single Redis `INCR` is not a safe monotonic
source across failures. Redis replication is asynchronous: a master can acknowledge an `INCR`, hand the
new value to a client, and crash before that write reaches its replica. The replica is promoted, its
counter is behind, and the next `INCR` returns a number already handed out -- two clients holding the
same token, which is the fence defeated. This is not a flaw in the fencing idea; it is the same
single-node-cannot-guarantee-monotonicity problem the whole part keeps circling, now in the counter
rather than the lock. A monotonic, never-repeating counter that survives a crash is precisely what a
single node cannot promise and a **majority-backed consensus group can**. That is why production
fencing tokens are minted by consensus stores: ZooKeeper's `zxid` and per-znode version, etcd's
`revision`, Chubby's sequencer. Each is a number a majority agreed to increment, so it survives the loss
of any minority of nodes and never goes backward.

So the Redis `INCR` fence in this lesson is correct in its mechanics and honest about its limit: it
demonstrates the guard, and it would protect you right up until a Redis failover reused a number. For a
resource where an overlap merely wastes work, that risk is fine and the whole stack is simpler than
consensus. For a resource where an overlap corrupts data, the token must come from something that
guarantees monotonicity across failover, and the lock in front of it -- single key, Redlock, or the
same consensus store -- is chosen for availability and latency, not for safety. The lock keeps the
common case efficient; the fence keeps the rare case correct; and the fence is only as trustworthy as
the monotonicity of the number behind it.

## Assert on the capture, not on the race

Whether the ghost's write lands before or after the legitimate one depends on the pause timing, so
capture each write's result -- accepted or refused -- and assert the invariant on the record. The
practice task reruns the pause and asserts the fencing property: the legitimate holder's write was
accepted, the stale holder's write was refused.

```task
id: ff-fence-the-redis-lock
title: "The fence refuses the thawed Redis-lock holder"
goal: |
  The setup has built a Redis `redis`, two clients `c1` and `c2` sharing a volume at `/shared`, with
  `/shared/acquire.sh` (takes the Redis lock and issues a fencing token via INCR) and
  `/shared/write.sh` (resource that refuses any token not strictly greater than the highest it has
  accepted). The storage log, the INCR counter, and the high-water mark all start empty.

  Rerun the first lesson's pause and prove the fence catches it.

  1. From `c1`, acquire the lock for 5000 ms with `acquire.sh c1 5000`; keep the token it returns
     (it will be 1).
  2. Freeze `c1` with `docker pause c1`.
  3. `wait-for` the lock to expire by polling `GET resource` from `c2` until it is empty.
  4. From `c2`, acquire the lock with `acquire.sh c2 20000` (token 2) and write with that token via
     `write.sh c2 2`. Capture the result as event `w2` with `ok=1` if accepted (`ok=0` if refused).
  5. Thaw `c1` with `docker unpause c1`, then from `c1` write with its old token 1 via
     `write.sh c1 1`. Capture it as event `w1` with `ok=1` if accepted or `ok=0` if refused.

  The write results are transient, so capture them with `cap` and let the checks assert the fencing
  invariant, not a live read.
hints:
  - "Pull c1's token from the acquire output if you want it: `docker exec c1 sh /shared/acquire.sh c1 5000 | sed -n 's/.*token=\\([0-9]*\\).*/\\1/p'` -- but you can also just use the literal 1 and 2 since INCR starts at 1."
  - "Poll the expiry from c2: `wait-for --timeout 30 -- docker exec c2 sh -c '[ -z \"$(redis-cli -h redis GET resource)\" ]'`."
  - "write.sh exits non-zero when it refuses, so `docker exec c1 sh /shared/write.sh c1 1 && cap w1 ok=1 || cap w1 ok=0` records the right outcome; give each writer its own event."
  - "Assert the two halves separately: `assert-evidence w2 --where ok=1` and `assert-evidence w1 --where ok=0`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f redis c1 c2 >/dev/null 2>&1 || true
  docker network rm locknet >/dev/null 2>&1 || true
  docker volume rm fencevol >/dev/null 2>&1 || true
  docker network create locknet >/dev/null
  docker run -d --name redis --network locknet redis:7-alpine >/dev/null
  docker volume create fencevol >/dev/null
  docker run -d --name c1 --network locknet -v fencevol:/shared redis:7-alpine tail -f /dev/null >/dev/null
  docker run -d --name c2 --network locknet -v fencevol:/shared redis:7-alpine tail -f /dev/null >/dev/null
  wait-for "docker exec c1 redis-cli -h redis PING" --timeout 30
  docker exec -i c1 sh -c 'cat > /shared/acquire.sh' <<'EOF'
  id="$1"; ttl="$2"
  r=$(redis-cli -h redis SET resource "$id" NX PX "$ttl")
  if [ "$r" != "OK" ]; then echo "DENIED owner=$id"; exit 1; fi
  tok=$(redis-cli -h redis INCR fence)
  echo "GRANTED owner=$id token=$tok"
  EOF
  docker exec -i c1 sh -c 'cat > /shared/write.sh' <<'EOF'
  id="$1"; tok="$2"
  max=$(cat /shared/storage_max_token 2>/dev/null); [ -z "$max" ] && max=0
  if [ "$tok" -le "$max" ]; then
    echo "REFUSED writer=$id token=$tok <= max=$max"; exit 1
  fi
  echo "$tok" > /shared/storage_max_token
  echo "writer=$id token=$tok" >> /shared/storage.log
  echo "ACCEPTED writer=$id token=$tok"
  EOF
  docker exec c1 sh -c ': > /shared/storage.log'
checks:
  - name: "the legitimate holder c2's write was accepted"
    run: assert-evidence w2 --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the thawed ghost c1's write was refused"
    run: assert-evidence w1 --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the resource never recorded a write from the ghost"
    run: docker exec c1 sh -c 'grep -c "writer=c1" /shared/storage.log'
    expect: "0"
    within: 15
  - name: "the resource holds the legitimate write"
    run: docker exec c1 sh -c 'grep -c "writer=c2" /shared/storage.log'
    expect: "1"
    within: 15
solution: |
  docker exec c1 sh /shared/acquire.sh c1 5000
  docker pause c1
  wait-for --timeout 30 -- docker exec c2 sh -c '[ -z "$(redis-cli -h redis GET resource)" ]'
  docker exec c2 sh /shared/acquire.sh c2 20000
  docker exec c2 sh /shared/write.sh c2 2 && cap w2 ok=1 || cap w2 ok=0
  docker unpause c1
  docker exec c1 sh /shared/write.sh c1 1 && cap w1 ok=1 || cap w1 ok=0
```

Clean up:

```console runnable
$ docker rm -f redis c1 c2
redis
c1
c2
$ docker network rm locknet
locknet
$ docker volume rm fencevol
fencevol
```

That closes the module and, with it, the arc that runs through this whole part. A single-Redis lock is
safe against a crash and unsafe against a pause. Spreading it across a majority of masters, as Redlock
does, buys availability for the lock service but not safety for the critical section, which is the heart
of the Kleppmann-antirez debate. And the thing that actually makes an overlap-corrupting resource safe
is not a better lock at all but a fence at the resource: a monotonic token on every write, checked
against the highest the resource has seen, refusing the ghost by the number alone. The lock decides how
available and how fast; the fence decides whether it is correct; and the fence is only as sound as the
monotonicity of the number behind it, which is why a correctness-critical token comes from a majority
that agreed to increment it and not from a single node that can only promise to try.

```quiz
id: ff-mechanism
question: "How does the fencing token added to the Redis lock stop the thawed client's stale write?"
options:
  - text: "After acquiring the lock, the client runs INCR to get a strictly increasing token; the resource remembers the highest token it has accepted and refuses any write whose token is less than or equal to it, so the thawed client presenting its old, smaller token is rejected"
    correct: true
  - text: "The token is the TTL in milliseconds, and the resource refuses any write whose token has already elapsed"
    correct: false
  - text: "The resource calls back to Redis on every write to confirm the client still holds the lock key"
    correct: false
  - text: "INCR deletes the old client's token so its write has no token to present"
    correct: false
explain: "The token is just a counter bumped by INCR at acquire time. The resource keeps one number -- the highest token it has accepted -- and compares each write: higher is accepted and becomes the new high, equal-or-lower is refused. A frozen client cannot bump its token, so it wakes holding the same number; by then a newer holder has written with a larger token and raised the high-water mark, and the ghost's smaller token is the evidence that bounces it. No clock, re-check, or round trip to Redis is needed at write time -- the comparison is local to the resource."
```

```quiz
id: ff-at-resource
question: "Why must the fence live at the resource, and why does no lock algorithm remove that requirement?"
options:
  - text: "The failure is a pause that freezes the client at the critical instant, so no client-side check can be trusted to run; every lock frees itself on a timeout and can be fooled by a holder that pauses past it, so only a check at the resource -- which sees every write as it arrives -- can catch the superseded writer"
    correct: true
  - text: "The resource is faster than the lock, so the check belongs there for performance"
    correct: false
  - text: "Only the resource can read the Redis counter, so the comparison has to happen there"
    correct: false
  - text: "A better lock algorithm like Redlock does remove the requirement, which is why it uses a majority"
    correct: false
explain: "The pause removes the client's ability to act exactly when care is needed, so a client-side recheck is the thing the pause defeats. And this is not specific to Redis: single key, Redlock, and ZooKeeper all free a lock on a timeout, so all of them can be fooled by a holder that pauses past the timeout. The common factor is that the resource is the one component that sees every write at the moment it is applied, so it is the only place a token comparison can reliably run. That is the shared conclusion of the whole debate."
```

```quiz
id: ff-redis-incr-limit
question: "The lesson's token comes from a single Redis INCR. Why is that not a safe monotonic source for a correctness-critical fence, and what is?"
options:
  - text: "Redis replication is asynchronous, so a master can acknowledge an INCR and crash before the replica sees it; the promoted replica's counter is behind and reissues a number already handed out. A monotonic counter that survives failover needs a majority-backed consensus store -- ZooKeeper's zxid, etcd's revision, Chubby's sequencer"
    correct: true
  - text: "INCR is too slow under load, so it falls behind and skips numbers; a faster counter in application memory is the fix"
    correct: false
  - text: "INCR wraps around at a 32-bit limit and resets to zero; a 64-bit counter fixes it"
    correct: false
  - text: "There is no problem; a single Redis INCR is a perfectly safe fencing source in all cases"
    correct: false
explain: "The fence rests entirely on the token never repeating and never going backward across failures. A single Redis cannot promise that: asynchronous replication means an acknowledged INCR can be lost on failover, and the promoted node then hands out a duplicate -- two holders with the same token, the fence defeated. This is the same single-node-cannot-guarantee-monotonicity problem as the lock itself. A value is only trustworthy across failure when a majority agreed each increment and it persists, which is why production fencing tokens come from consensus stores. The Redis INCR fence is correct in mechanics and fine where an overlap only wastes work, but not where it corrupts data."
```

```quiz
id: ff-capture
question: "Why does the task capture each write's result with cap and assert on the record rather than reading the storage log live?"
options:
  - text: "Whether the ghost's write arrives before or after the legitimate one depends on the pause timing, so a live read would race the schedule; capturing each write's accepted-or-refused result makes a stable record to assert the fencing invariant -- c2 accepted, c1 refused"
    correct: true
  - text: "The storage log cannot be read while a container is paused"
    correct: false
  - text: "cap is required to run INCR and issue the token"
    correct: false
  - text: "assert-evidence is the only command permitted to run docker"
    correct: false
explain: "The relative timing of the two writes is timing-dependent on the pause, so observing it live grades on luck. The evidence contract records each write's outcome as it happens -- the legitimate holder accepted, the ghost refused -- and the check asserts the stable invariant over the record. The two extra checks on the log (no writer=c1 line, one writer=c2 line) confirm the resource's final state matches the captured outcomes, which is the whole point of the fence."
```

```mistakes
- mistake: "Thinking a majority lock like Redlock removes the need for a fence"
  fix: "A majority protects the availability of the lock service, not the safety of the critical section. A holder that pauses after acquiring a Redlock lock has its keys expire on every master just as on a single key, and a second holder acquires a fresh majority. The only thing that stops the resulting overlap from corrupting the resource is a fencing token checked at the resource, which Redlock does not issue. The lock and the fence solve different problems."
- mistake: "Treating a single Redis INCR as a trustworthy monotonic token for correctness"
  fix: "Redis replicates asynchronously, so an acknowledged INCR can be lost if the master crashes before the replica catches up, and the promoted replica then reissues a number already given out -- two holders, one token, fence defeated. Where an overlap corrupts data, source the token from a consensus store that agrees each increment across a majority (etcd revision, ZooKeeper zxid, Chubby sequencer). Where an overlap only wastes work, the Redis INCR is fine and simpler."
- mistake: "Putting the token check in the client to avoid changing the resource"
  fix: "A client-side check is exactly what a pause defeats: the frozen client cannot run any check at the critical instant, and it resumes certain it is still the holder. The resource is the only component that sees every write as it is applied and can compare the token with no dependence on the client being awake. The guard belongs at the resource and nowhere else."
- mistake: "Assuming the fence needs the client to know it has been superseded"
  fix: "It does not, and that is the point. The thawed ghost believes it still holds the lock, has no idea a newer holder exists, and writes with full confidence. The resource refuses it purely by comparing the token to its high-water mark. No clock, no recheck, no cooperation from the ghost is required -- the ordering of the numbers carries all the information the resource needs."
```
