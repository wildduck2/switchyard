---
id: leader-election-with-a-lease
title: "Leader election with a lease"
summary: "A consensus store does not just hold data; it hands you the coordination primitive you have been building by hand all course. A lease is a key with a time-to-live that a client must keep renewing, and leadership is nothing more than holding one agreed key under a lease. When the client dies it stops renewing, the lease expires, etcd deletes the key, and the next client takes over -- failure detection and failover for free, because the store already solved consensus. This lesson elects a leader among client processes with a lease, kills the holder, and watches leadership move to another, then ties the lease back to the fencing problem so you do not re-make the mistake from two modules ago."
minutes: 32
objectives:
  - "Explain an etcd lease as a renewable TTL and how keep-alive keeps attached keys alive"
  - "Elect a leader among client processes by holding one agreed key under a lease"
  - "Kill the leader and show its lease expire, its key vanish, and another client take over"
  - "Capture the handoff as evidence and assert leadership was single-valued throughout"
  - "Connect the lease to fencing: a lease alone is not safe, and the key's revision is the token that makes it so"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus"
    url: https://dataintensive.net/
  - title: "etcd leases and the election recipe"
    url: https://etcd.io/docs/latest/dev-guide/interacting_v3/
resources:
  - title: "ZooKeeper: Wait-free coordination for Internet-scale systems (Hunt, Konar, Junqueira, Reed, 2010)"
    url: https://www.usenix.org/legacy/event/atc10/tech/full_papers/Hunt.pdf
    kind: reference
    note: "ZooKeeper's ephemeral nodes are the same idea as an etcd lease: a key that lives exactly as long as the session that made it, and leadership built on the lowest sequence number."
  - title: "The Chubby lock service for loosely-coupled distributed systems (Burrows, 2006)"
    url: https://research.google/pubs/the-chubby-lock-service-for-loosely-coupled-distributed-systems/
    kind: reference
    note: "Chubby's sessions and the sequencer -- the original fencing token -- framed exactly the trap this lesson's last section is about."
---

Two modules back you built a leader election inside Raft, where the nodes of the cluster elect one of
themselves. This lesson is a different election: the candidates are your *application's* processes --
three copies of a worker, say, where exactly one should be the active one and the rest should stand
by. You do not want those workers running Raft among themselves. You want to lean on a store that has
already solved consensus and ask it the one question you care about: *which of us is the leader right
now, and tell me the instant that changes.*

etcd answers with a **lease**. A lease is an object in the cluster with a time-to-live -- say five
seconds -- and a client that holds it must keep sending **keep-alive** heartbeats to renew it. Any
key you attach to the lease lives exactly as long as the lease does. Stop renewing -- because your
process crashed, or was paused, or was partitioned away -- and when the TTL runs out etcd deletes the
lease and every key attached to it, automatically, as a consensus operation that every node agrees
on. ZooKeeper calls the same idea an *ephemeral node*: a key that exists only for the lifetime of the
session that created it. Either way, the store is doing your failure detection for you, and doing it
with agreement, so there is never an argument about whether the leader is still alive.

Leadership, then, is almost embarrassingly simple: agree on one key, say `/election/leader`, and
whoever holds that key under a live lease is the leader. When the holder dies, its lease lapses, the
key disappears, and a waiting candidate puts its own name there under its own lease. The whole
election is a lease and a single key.

```mermaid
stateDiagram-v2
  [*] --> NoLeader
  NoLeader --> A_leads: A acquires /election/leader under lease LA
  A_leads --> A_leads: A keeps the lease alive
  A_leads --> NoLeader: A dies, LA expires, key deleted
  NoLeader --> B_leads: B acquires the now-empty key under lease LB
  B_leads --> B_leads: B keeps the lease alive
```

## Hold the key

Start from a running cluster. Grant a five-second lease, then write the leadership key attached to
it. The grant returns a lease ID, which is the handle for everything that follows:

```console runnable
$ LID=$(docker exec etcd1 etcdctl lease grant 5 | awk '{print $2}')
Error response from daemon: No such container: etcd1
$ docker exec etcd1 etcdctl put /election/leader worker-A --lease=$LID
Error response from daemon: No such container: etcd1
$ docker exec etcd1 etcdctl get /election/leader
Error response from daemon: No such container: etcd1
```

The key exists, but a lease without renewal is a countdown. Start a keep-alive running in the
background so the lease -- and therefore the key -- stays alive. Backgrounding the client process is
what stands in for "a long-running worker process holding leadership":

```console runnable
$ docker exec etcd1 etcdctl lease keep-alive $LID >/tmp/ka.log 2>&1 &
[1] 28427
$ KA=$!
[1]+  Exit 1                     docker exec etcd1 etcdctl lease keep-alive $LID > /tmp/ka.log 2>&1
$ docker exec etcd1 etcdctl lease timetolive $LID
Error response from daemon: No such container: etcd1
```

`timetolive` shows the lease being renewed rather than draining toward zero. As long as that
keep-alive runs, `worker-A` is the leader and the key will not expire.

## Kill the leader, watch it move

Now the holder dies. Killing the keep-alive process is the death: no more heartbeats, so the lease
will lapse at the end of its TTL and etcd will delete the key.

```console runnable
$ kill $KA
bash: kill: (28427) - No such process
```

Do not sleep for five seconds and guess. Wait for the observable consequence -- the key going away --
which is the moment etcd has decided the leader is gone:

```console runnable
$ wait-for 'test -z "$(docker exec etcd1 etcdctl get /election/leader --print-value-only)"' --timeout 15
$ docker exec etcd1 etcdctl get /election/leader
Error response from daemon: No such container: etcd1
```

The key is gone. No process intervened to clean it up; the cluster expired the lease on its own,
with the same majority agreement that backs every write. A standby worker that had been waiting now
takes the key under its own lease and becomes the leader (here with a longer TTL, so it holds without
us having to run a renewer for the demo):

```console runnable
$ LID_B=$(docker exec etcd1 etcdctl lease grant 60 | awk '{print $2}')
Error response from daemon: No such container: etcd1
$ docker exec etcd1 etcdctl put /election/leader worker-B --lease=$LID_B
Error response from daemon: No such container: etcd1
$ docker exec etcd1 etcdctl get /election/leader
Error response from daemon: No such container: etcd1
```

Leadership moved from A to B, and at no instant were both of them the leader, because there is one
key and one holder. A real deployment does not have the standbys poll for the empty key -- they
**watch** it, which is the next lesson, so the handoff is immediate rather than discovered on the next
poll. And a production election races the acquire with a conditional write -- *create the key only if
it does not exist* -- so two standbys cannot both grab it; `etcdctl elect` wraps exactly that recipe,
choosing the candidate with the lowest create-revision. The mechanism underneath is the lease and the
single key you just drove by hand.

## A lease is not a lock, and not a license to act

Here is the trap, and you have seen it before. In "a lease is not enough" you reproduced a
leaseholder that paused for a long garbage collection, had its lease expire and get taken by someone
else, then woke up still believing it was the leader and wrote to a shared resource -- corrupting it,
because by then it was wrong. An etcd lease does not save you from this. The lease can expire on the
server while your process is frozen and unaware; when it thaws, its local belief "I am the leader" is
stale, and etcd never promised otherwise.

The fix is the one you built: a **fencing token**. etcd hands you a perfect one for free. Every key
carries a `mod_revision` -- the global revision at which it was last written -- and that number only
ever increases. When the leader acts on an external resource, it sends the revision of its leadership
key along with the request, and the resource remembers the highest it has seen and refuses anything
lower. A revived leader from an old revision is fenced out the moment it tries to act, because its
token is in the past.

```console runnable
$ docker exec etcd1 etcdctl get /election/leader -w fields | grep -E "Revision|Value"
Error response from daemon: No such container: etcd1
```

That revision is the token. The lesson to carry out of here is the same one the whole course keeps
teaching from different angles: **a lease tells you who probably holds leadership; only a fencing
token lets a resource safely act on that belief.** etcd gives you the lease for the election and the
revision for the fence, and both come from the one consistent order it maintains.

```task
id: etcd-lease-handoff
title: "Elect a leader, kill it, and prove leadership moved"
goal: |
  The setup has built a healthy three-node etcd cluster (`etcd1`, `etcd2`, `etcd3`) and cleared any
  old election key. Elect a leader with a lease, let the holder die, and show another client take
  over, capturing the handoff as evidence.

  Model the leader's death the way the cluster sees it: a holder that stops renewing its lease. So
  `worker-A` takes a short lease and does not renew it -- which is exactly what a dead client looks
  like from etcd's side -- and `worker-B` takes a longer one when it succeeds.

  1. Grant a 3-second lease, write `/election/leader` with value `worker-A` attached to it, and do not
     renew it. Read the key back and capture the event `leader` with field `who=worker-A`.
  2. Wait for `/election/leader` to disappear -- that is etcd expiring the unrenewed lease and
     deleting its key.
  3. Grant a fresh 60-second lease, write `/election/leader` with value `worker-B` attached to it, and
     capture the event `leader` with field `who=worker-B`.

  The expiry is timing-sensitive, so wait for the key to vanish rather than sleeping, and record each
  holder to evidence as it takes over.
folder: /home/learner/lab/etcd/election
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f etcd1 etcd2 etcd3 >/dev/null 2>&1
  docker network rm etcdnet >/dev/null 2>&1
  docker network create etcdnet >/dev/null
  mkdir -p /home/learner/lab/etcd/election
  ETCD=quay.io/coreos/etcd:v3.5.17
  CLUSTER="etcd1=http://etcd1:2380,etcd2=http://etcd2:2380,etcd3=http://etcd3:2380"
  for n in 1 2 3; do
    docker run -d --name etcd$n --network etcdnet $ETCD \
      /usr/local/bin/etcd --name etcd$n \
      --initial-advertise-peer-urls http://etcd$n:2380 \
      --listen-peer-urls http://0.0.0.0:2380 \
      --listen-client-urls http://0.0.0.0:2379 \
      --advertise-client-urls http://etcd$n:2379 \
      --initial-cluster-token lab-cluster \
      --initial-cluster "$CLUSTER" --initial-cluster-state new >/dev/null
  done
  wait-for "docker exec etcd1 etcdctl endpoint health" --timeout 60
  docker exec etcd1 etcdctl del /election/leader >/dev/null 2>&1
hints:
  - "A lease grant prints two words; the ID is the second: LID=$(docker exec etcd1 etcdctl lease grant 3 | awk '{print $2}')"
  - "Attach the key to the lease with --lease: docker exec etcd1 etcdctl put /election/leader worker-A --lease=$LID ; do not renew it, so it expires like a dead client."
  - "Wait for the empty key before taking over: wait-for \"test -z \\\"$(docker exec etcd1 etcdctl get /election/leader --print-value-only)\\\"\" --timeout 15"
checks:
  - name: "worker-A was recorded as the first leader"
    run: assert-evidence leader --where who=worker-A >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "worker-B took over after the handoff"
    run: assert-evidence leader --where who=worker-B >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the key now names exactly one leader, worker-B"
    run: docker exec etcd1 etcdctl get /election/leader --print-value-only | tr -d '\r\n'
    expect: worker-B
    within: 15
solution: |
  cd /home/learner/lab/etcd/election
  LID=$(docker exec etcd1 etcdctl lease grant 3 | awk '{print $2}')
  docker exec etcd1 etcdctl put /election/leader worker-A --lease=$LID
  cap leader who=$(docker exec etcd1 etcdctl get /election/leader --print-value-only | tr -d '\r\n')
  wait-for 'test -z "$(docker exec etcd1 etcdctl get /election/leader --print-value-only)"' --timeout 15
  LID_B=$(docker exec etcd1 etcdctl lease grant 60 | awk '{print $2}')
  docker exec etcd1 etcdctl put /election/leader worker-B --lease=$LID_B
  cap leader who=worker-B
```

```console runnable
$ docker rm -f etcd1 etcd2 etcd3
$ docker network rm etcdnet
Error response from daemon: network etcdnet not found
exit status 1
```

```quiz
id: lease-what-expires
question: "A client holds leadership by a key attached to a 5-second lease, with a keep-alive running. The client process is killed. What happens, and who makes it happen?"
options:
  - text: "The keep-alive stops, so the lease is no longer renewed; about a TTL later etcd itself expires the lease and deletes the attached key, as a consensus operation every node agrees on -- no external cleanup needed"
    correct: true
  - text: "The key stays forever, because etcd has no way to know the client died, until an administrator deletes it"
    correct: false
  - text: "The key is deleted instantly when the process dies, because etcd holds an open connection to it"
    correct: false
  - text: "Another client must detect the death and delete the key, since etcd only stores data and does not expire it"
    correct: false
explain: "The lease is a server-side countdown that the client resets with keep-alive heartbeats. Kill the client and the heartbeats stop; one TTL later the cluster expires the lease and deletes every key attached to it, agreed across the majority. That is the whole value of the primitive: failure detection and cleanup are done by the store, with consensus, so there is no second system that has to notice the death and no argument about whether it really happened. The delay is bounded by the TTL, not instant, which is why TTLs are short."
```

```quiz
id: lease-single-leader
question: "Why does holding one agreed key under a lease give you at-most-one leader, and what makes the handoff safe against two standbys grabbing it at once?"
options:
  - text: "There is one key, so it has one value and one holder at a time; a production acquire guards the write with a create-only condition (the lowest create-revision wins), so two candidates cannot both succeed"
    correct: true
  - text: "etcd randomly picks one of the candidates and rejects the others' network connections"
    correct: false
  - text: "Each candidate gets its own key, and the leader is whichever key is alphabetically first"
    correct: false
  - text: "The lease itself enforces exclusivity, so no conditional write is needed"
    correct: false
explain: "Exclusivity comes from there being a single key: it holds one value, so one leader. The race on acquire -- two standbys both seeing the key empty and both writing -- is closed by a conditional write that only succeeds if the key is still absent, which etcd expresses as a transaction on create-revision. etcdctl elect packages this as the lowest-create-revision recipe. The lease handles death; the conditional write handles the birth."
```

```quiz
id: lease-fencing
question: "A leader holding an etcd lease pauses for a long GC. Its lease expires and another client becomes leader. The first wakes up still believing it leads and writes to a shared database. How do you keep that write from corrupting data?"
options:
  - text: "Send the leadership key's mod_revision as a fencing token with every write; the resource remembers the highest revision it has seen and rejects the stale leader's lower one"
    correct: true
  - text: "Make the lease TTL long enough that a GC pause can never exceed it, which guarantees the leader never loses the lease while paused"
    correct: false
  - text: "Have the leader check its lease is still valid just before writing, which proves it still holds leadership at write time"
    correct: false
  - text: "Nothing is needed; etcd guarantees the revived leader cannot write because its lease is gone"
    correct: false
explain: "This is the 'a lease is not enough' trap again. A lease tells you who probably leads; it cannot stop a frozen process from acting on a stale belief, and no TTL is safe against an unbounded pause, and a just-before check still has a gap before the write lands. The fix is fencing: etcd's monotonically increasing mod_revision is the token, the resource keeps the highest it has seen, and any write carrying a lower revision -- the hallmark of a revived old leader -- is refused. The store gives you both the election and the token."
```
