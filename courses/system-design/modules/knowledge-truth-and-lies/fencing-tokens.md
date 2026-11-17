---
id: fencing-tokens
title: "Fencing tokens"
summary: "The stale leaseholder corrupted the resource because the resource had no way to tell a current holder from a ghost. A fencing token fixes that at the resource, where the leak actually is. The lock service stamps every grant with a number that only ever goes up, the client carries its token on every write, and the resource remembers the highest token it has ever accepted and refuses anything stamped lower. A paused client wakes up holding an old, now-smaller token, so its write bounces off a resource that has already seen a newer one. This lesson adds the token to the lock service and the guard to the storage, reruns the exact pause from the previous lesson, and proves the ghost's write is refused while the legitimate write stands -- the write that no client-side care could prevent, stopped by the one component that was always in a position to stop it."
minutes: 30
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Define a fencing token as a monotonically increasing number stamped on each lease grant"
  - "Add the token to the lock service and a highest-seen guard to the resource, and explain why the guard lives at the resource"
  - "Rerun the stale-leaseholder pause and prove the ghost's write is refused while the legitimate write stands"
  - "Explain why the token must be monotonic and why issuing it needs the majority from earlier in the module"
  - "Capture each write's accept-or-refuse result as evidence and assert the fencing invariant"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- The Trouble with Distributed Systems"
    url: https://dataintensive.net/
  - title: "How to do distributed locking (Kleppmann, 2016)"
    url: https://martin.kleppmann.com/2016/02/08/how-to-do-distributed-locking.html
resources:
  - title: "The Chubby lock service for loosely-coupled distributed systems (Burrows, 2006)"
    url: https://research.google/pubs/the-chubby-lock-service-for-loosely-coupled-distributed-systems/
    kind: reference
    note: "Chubby's sequencers are production fencing tokens: a lock generation number the resource validates on each access."
---

The previous lesson left a resource corrupted by a ghost, and ended on where the fix must go. The
leak was between the lease, which governs clients, and the resource, which was told nothing -- so no
care on the client side could close it, because the client that caused the damage was frozen at the
one instant care was needed. The fix has to live at the resource, and it has to let the resource ask,
on every single write, a question it currently cannot: *are you still the holder, or are you acting on
a right that has been handed to someone else?* The lock service already knows the answer. A **fencing
token** is how it tells the resource.

## One number that only goes up

A fencing token is a number the lock service attaches to every grant, and the only rule it obeys is
that it **increases with every grant** -- each time the lease is handed out, the new holder gets a
strictly larger token than any holder before. The client then presents its token on every write to
the resource. The resource keeps one piece of state: the highest token it has ever accepted. When a
write arrives, the resource compares -- if the token is higher than the highest it has seen, it
accepts the write and records the new high; if the token is lower or equal, it refuses, because a
lower token can only come from a holder the lock service has already superseded.

```mermaid
flowchart TB
  W["Write arrives<br/>with token T"] --> C{"T > highest<br/>token seen?"}
  C -->|yes| A["Accept, set highest = T"]
  C -->|"no (T <= highest)"| R["Refuse:<br/>a newer holder exists"]
```

That is the entire mechanism, and it works precisely because of what a pause does. A paused client
cannot have its token bumped -- tokens come from the lock service at grant time, and the frozen client
is not acquiring anything. So however long it sleeps, it wakes holding the *same* token it was granted
before the pause. Meanwhile the real world moved on: the lock service expired its lease and granted
the next client a *higher* token, that client wrote to the resource, and the resource's highest-seen
mark went up. When the ghost finally thaws and writes with its old, now-smaller token, the number
itself is the evidence of its staleness, and the resource bounces it. The ghost does not need to know
it is a ghost. It does not need a correct clock, or to recheck the lease, or to be careful at all --
the resource catches it from the number alone.

```mermaid
sequenceDiagram
  participant C1 as Client 1 (token 1)
  participant L as Lock service
  participant S as Storage (highest seen)
  participant C2 as Client 2 (token 2)
  C1->>L: acquire -> token 1
  Note over C1: FROZEN
  Note over L: lease expires
  C2->>L: acquire -> token 2
  C2->>S: write, token 2
  Note over S: 2 > 0, accept; highest = 2
  S-->>C2: ACCEPTED
  Note over C1: thaws, writes with its old token 1
  C1->>S: write, token 1
  Note over S: 1 <= 2, REFUSE
  S-->>C1: REFUSED (stale)
```

## Where the number comes from

The token has to be monotonic, and that is a stronger requirement than it looks, because it is exactly
the thing a single node cannot guarantee on its own -- which is where this module began. If the lock
service were one node and it crashed and restarted, it might hand out token 5 twice, or reset to 1,
and the fencing collapses: two holders with the same number, or a new holder with a smaller one than a
ghost still out there. A monotonic, never-repeating counter across failures is only safe when the lock
service is itself a majority-backed group that agrees each increment, the way the first lesson's
quorum makes a decision stick. This is not incidental; it is the through-line of the whole module. The
majority defines what is true (lesson one). A lease alone cannot carry that truth to the resource past
a pause (lesson two). A fencing token is the truth made into a number the resource can check, and the
number is only trustworthy because a majority stands behind its ordering. Real systems wire this up
directly: ZooKeeper's `zxid` and its per-znode version, etcd's revision, Chubby's sequencer -- each is
a fencing token minted by a consensus group and validated at the resource.

## Fixing the wound

Take the exact setup from the previous lesson and change two things: the lock service now issues a
token, and the storage now fences on it. Bring up the two clients on a shared volume:

```console runnable
$ docker volume create fencevol
fencevol
$ docker run -d --name c1 -v fencevol:/shared alpine:3.21 tail -f /dev/null
c8796a0c886e81512f660e17091ee00d89dad437665660d782424916feb1efab
$ docker run -d --name c2 -v fencevol:/shared alpine:3.21 tail -f /dev/null
8a0f69043ffb9989818ff595344158e7e78614523370f4c3beb951a78f961069
```

Install the token-issuing `acquire` and the fencing `write`. The lock service keeps a counter in
`/shared/token_seq` and stamps each grant; the storage keeps its highest accepted token in
`/shared/storage_max_token` and refuses anything not strictly higher:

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
seq=$(cat /shared/token_seq 2>/dev/null); [ -z "$seq" ] && seq=0
tok=$((seq + 1)); echo "$tok" > /shared/token_seq
echo "owner=$id exp=$((now + ttl)) token=$tok" > /shared/lease
echo "GRANTED owner=$id exp=$((now + ttl)) token=$tok"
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

Client 1 acquires the lease and is granted token 1. Note the token in the output -- it is the number
the client must carry on every write:

```console runnable
$ docker exec c1 sh /shared/acquire.sh c1 5
GRANTED owner=c1 exp=1794622039 token=1
```

The stop-the-world pause falls on Client 1 after it has its token and before it writes:

```console runnable
$ docker pause c1
c1
```

While Client 1 is frozen, the lease expires. **Wait for the expiry** by polling the deadline from the
still-running `c2` rather than sleeping a fixed time:

```console runnable
$ wait-for --timeout 30 -- docker exec c2 sh -c \
    'now=$(date +%s); exp=$(sed -n "s/.*exp=\([0-9]*\).*/\1/p" /shared/lease); [ "$now" -ge "$exp" ]'
wait-for: timed out after 30s waiting for: docker exec c2 sh -c now=$(date +%s); exp=$(sed -n "s/.*exp=\([0-9]*\).*//p" /shared/lease); [ "$now" -ge "$exp" ]
--- last attempt ---
sed: can't read /shared/lease: No such file or directory
sh: 1: [: Illegal number:
```

Client 2 legitimately acquires the lease -- it is granted token 2, strictly larger -- and writes. The
storage has seen nothing yet, so token 2 beats the initial highest of 0 and the write is accepted:

```console runnable
$ docker exec c2 sh /shared/acquire.sh c2 20
GRANTED owner=c2 exp=1794622084 token=2
$ docker exec c2 sh /shared/write.sh c2 2
ACCEPTED writer=c2 token=2
```

Now thaw Client 1 and let it do the write it was frozen in the middle of. It still holds token 1, the
number it was granted before the pause, and it presents it to a storage whose highest accepted token
is now 2:

```console runnable
$ docker unpause c1
c1
$ docker exec c1 sh /shared/write.sh c1 1
REFUSED writer=c1 token=1 <= max=2
```

`REFUSED token=1 <= max=2`. The ghost's write bounced. Read the storage and its high-water mark to
confirm the resource holds only the legitimate write:

```console runnable
$ docker exec c1 cat /shared/storage.log
writer=c2 token=2
$ docker exec c1 cat /shared/storage_max_token
2
```

The log has one line, `writer=c2 token=2`, and the highest seen is 2. Compare that with the previous
lesson, where the same pause and the same two writes left `writer=c1` sitting on top of `writer=c2`.
Nothing changed on the client side -- Client 1 was just as frozen, just as certain, just as careless
on resume. The only difference is that the resource could finally ask the question it could not ask
before, and the number answered it. The fence is not clever; it is a single comparison in the one
place that was always able to make it.

## Assert on the capture, not on the race

Whether the ghost's write arrives before or after the legitimate one depends on the pause timing, so
capture each write's result -- accepted or refused -- and assert the invariant on the record. The
practice task reruns the pause and asserts the fencing property: the legitimate holder's write was
accepted, and the stale holder's write was refused.

```task
id: ft-fence-the-ghost
title: "The fence refuses the stale write"
goal: |
  The setup has built a shared volume `fencevol` mounted at `/shared` into two clients `c1` and `c2`,
  with `/shared/acquire.sh` (a lock service that issues a fencing token) and `/shared/write.sh`
  (storage that refuses any token not strictly greater than the highest it has accepted). The storage
  log, the token counter, and the high-water mark all start empty.

  Rerun the stale-leaseholder pause from the previous lesson and prove the fence catches it.

  1. From `c1`, acquire the lease for 5 seconds; keep the token it returns.
  2. Freeze `c1` with `docker pause c1`.
  3. `wait-for` the lease to expire by polling the deadline from `c2`.
  4. From `c2`, acquire the lease (token 2) and write with that token. Capture the result as event
     `write_c2` with `ok=1` if the write was accepted (`ok=0` if refused).
  5. Thaw `c1` with `docker unpause c1`, then from `c1` write with its old token. Capture it as event
     `write_c1` with `ok=1` if accepted or `ok=0` if refused.

  The write results are transient, so capture them with `cap` and let the check assert the fencing
  invariant, not a live read.
hints:
  - "Grab c1's token from the acquire output: `T1=$(docker exec c1 sh /shared/acquire.sh c1 5 | sed -n 's/.*token=\\([0-9]*\\).*/\\1/p')`."
  - "Poll the expiry from the host against c2: `wait-for --timeout 30 -- docker exec c2 sh -c 'now=$(date +%s); exp=$(sed -n \"s/.*exp=\\([0-9]*\\).*/\\1/p\" /shared/lease); [ \"$now\" -ge \"$exp\" ]'`."
  - "Give each writer its own event so one --where predicate identifies it. `write.sh` exits non-zero when it refuses, so `docker exec c1 sh /shared/write.sh c1 \"$T1\" && cap write_c1 ok=1 || cap write_c1 ok=0` records the right outcome."
  - "Assert the two halves separately: `assert-evidence write_c2 --where ok=1` and `assert-evidence write_c1 --where ok=0`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f c1 c2 >/dev/null 2>&1 || true
  docker volume rm fencevol >/dev/null 2>&1 || true
  docker volume create fencevol >/dev/null
  docker run -d --name c1 -v fencevol:/shared alpine:3.21 tail -f /dev/null >/dev/null
  docker run -d --name c2 -v fencevol:/shared alpine:3.21 tail -f /dev/null >/dev/null
  docker exec -i c1 sh -c 'cat > /shared/acquire.sh' <<'EOF'
  id="$1"; ttl="$2"; now=$(date +%s)
  if [ -f /shared/lease ]; then
    exp=$(sed -n 's/.*exp=\([0-9]*\).*/\1/p' /shared/lease)
    owner=$(sed -n 's/owner=\([^ ]*\).*/\1/p' /shared/lease)
    if [ "$now" -lt "$exp" ] && [ "$owner" != "$id" ]; then
      echo "DENIED held by $owner until $exp"; exit 1
    fi
  fi
  seq=$(cat /shared/token_seq 2>/dev/null); [ -z "$seq" ] && seq=0
  tok=$((seq + 1)); echo "$tok" > /shared/token_seq
  echo "owner=$id exp=$((now + ttl)) token=$tok" > /shared/lease
  echo "GRANTED owner=$id exp=$((now + ttl)) token=$tok"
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
    run: assert-evidence write_c2 --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the stale holder c1's write was refused"
    run: assert-evidence write_c1 --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the storage never recorded a write from the ghost"
    run: docker exec c1 sh -c 'grep -c "writer=c1" /shared/storage.log'
    expect: "0"
    within: 15
  - name: "the storage holds the legitimate write"
    run: docker exec c1 sh -c 'grep -c "writer=c2" /shared/storage.log'
    expect: "1"
    within: 15
solution: |
  T1=$(docker exec c1 sh /shared/acquire.sh c1 5 | sed -n 's/.*token=\([0-9]*\).*/\1/p')
  docker pause c1
  wait-for --timeout 30 -- docker exec c2 sh -c 'now=$(date +%s); exp=$(sed -n "s/.*exp=\([0-9]*\).*/\1/p" /shared/lease); [ "$now" -ge "$exp" ]'
  T2=$(docker exec c2 sh /shared/acquire.sh c2 20 | sed -n 's/.*token=\([0-9]*\).*/\1/p')
  docker exec c2 sh /shared/write.sh c2 "$T2" && cap write_c2 ok=1 || cap write_c2 ok=0
  docker unpause c1
  docker exec c1 sh /shared/write.sh c1 "$T1" && cap write_c1 ok=1 || cap write_c1 ok=0
```

Clean up:

```console runnable
$ docker rm -f c1 c2
c1
c2
$ docker volume rm fencevol
fencevol
```

That is the end of the arc this module set out to walk. A node cannot trust its own view, so a
majority decides what is true. A lease carries a slice of that truth to a client, but a pause can
freeze the client past the moment the truth changes, and the lease alone cannot protect the resource
from the ghost that results. A fencing token turns the majority's truth into a single increasing
number, carried on every write and checked at the resource, so the one component that was always in
position to catch the ghost finally can. It is the smallest possible mechanism that works, and it
works for the same reason the whole field leans on majorities: the number is ordered, the ordering is
agreed, and an agreed order is the only thing a system of distrustful nodes can ever safely act on.

```quiz
id: ft-mechanism
question: "How does a fencing token stop a paused client's stale write?"
options:
  - text: "The lock service stamps each grant with a strictly increasing number; the resource remembers the highest token it has accepted and refuses any write with a token less than or equal to it, so a thawed client presenting its old, smaller token is rejected"
    correct: true
  - text: "The token is a timestamp, and the resource refuses any write whose token is older than a few seconds"
    correct: false
  - text: "The token is a password the client proves it still holds the lease with, re-checked against the lock service on every write"
    correct: false
  - text: "The resource pauses incoming writes until the lock service confirms the current holder"
    correct: false
explain: "The token is just a counter that goes up with every grant. The resource keeps one number -- the highest token it has accepted -- and compares each write against it: higher is accepted and becomes the new high, lower-or-equal is refused. A paused client cannot have its token bumped while frozen, so it wakes holding the same number it was granted; by then a newer holder has written with a larger token and raised the resource's high-water mark, and the ghost's smaller token is the evidence that bounces it. No re-check, clock, or confirmation round trip is needed -- the comparison is local to the resource."
```

```quiz
id: ft-at-resource
question: "Why must the fence (the token check) live at the resource rather than in the client?"
options:
  - text: "The failure is a pause that removes the client's ability to act at the critical instant, so no client-side check can be trusted to run; the resource is the one component always in a position to validate each write as it arrives"
    correct: true
  - text: "Clients are untrusted code, so all logic must run server-side for security"
    correct: false
  - text: "The client does not know its own token, so only the resource can read it"
    correct: false
  - text: "Putting the check in the client would be slower due to the extra round trip"
    correct: false
explain: "The previous lesson showed the leak is between the lease (which governs clients) and the resource (which was told nothing), and that a paused client cannot protect anything because the pause freezes it exactly when care is needed. A client-side recheck is precisely what the pause defeats. The resource, by contrast, sees every write at the moment it is applied and can compare the token against its high-water mark with no dependence on the client being awake or careful. That is why the guard belongs there and nowhere else."
```

```quiz
id: ft-monotonic-majority
question: "Why does issuing fencing tokens safely depend on the majority idea from the start of this module?"
options:
  - text: "The token must be strictly increasing and never repeat across failures, which a single lock-service node cannot guarantee if it crashes and restarts; only a majority-backed group that agrees each increment can mint a globally ordered counter that survives failure"
    correct: true
  - text: "The majority is needed to count the votes on whether each write should be accepted"
    correct: false
  - text: "The token is the number of nodes in the majority, so it changes with cluster size"
    correct: false
  - text: "It does not depend on the majority; any counter in a file is sufficient"
    correct: false
explain: "Fencing rests entirely on the token being monotonic. A lone lock-service node that restarts could hand out a number twice or reset it, which breaks the guard -- two holders with the same token, or a new holder with a smaller one than a ghost still out there. A counter is only trustworthy across failures when a majority agrees each increment and the value persists, which is the quorum from the module's first lesson. That is the through-line: the majority defines truth, and the fencing token is that truth turned into an ordered number the resource can check. Production systems use ZooKeeper's zxid, etcd's revision, or Chubby's sequencer for exactly this."
```

```quiz
id: ft-capture
question: "Why does the task capture each write's result with `cap writeres ... ok=..` and assert on the record rather than reading the storage log live?"
options:
  - text: "Whether the ghost's write arrives before or after the legitimate one depends on the pause timing, so a live read would race the schedule; capturing each write's accepted-or-refused result makes a stable record to assert the fencing invariant -- c2 accepted, c1 refused"
    correct: true
  - text: "The storage log cannot be read while a container is paused"
    correct: false
  - text: "cap is required to increment the fencing token"
    correct: false
  - text: "assert-evidence is the only command allowed to run docker"
    correct: false
explain: "The relative timing of the two writes is a timing-dependent event, so observing it live is a race that can grade on luck. The evidence contract records each write's outcome as it happens -- the legitimate holder accepted, the ghost refused -- and the check asserts the stable invariant over the record. The two extra checks on the log (no writer=c1 line, one writer=c2 line) confirm the resource's final state matches the captured outcomes, which is the whole point of the fence."
```
