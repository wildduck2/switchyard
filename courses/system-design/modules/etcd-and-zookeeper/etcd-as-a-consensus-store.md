---
id: etcd-as-a-consensus-store
title: "etcd as a consensus store"
summary: "You spent two modules building a Raft and killing its leader. The lesson of all that work is that you should almost never do it in production: consensus is a solved problem with a few batteries-included implementations, and etcd is the one most of the industry reaches for. Here you run a real three-node etcd cluster, write a key through its linearizable path, lose a node and watch the key survive, then lose a second node and watch writes stop dead. That last part is not a bug -- it is etcd honouring consistency over availability on the minority side, exactly as the CAP lesson predicted."
minutes: 34
objectives:
  - "Say what etcd is and why a consensus store is something you use rather than build"
  - "Bootstrap a three-node etcd cluster and read its membership and current Raft leader"
  - "Write a key on the linearizable path and explain what a quorum write and a quorum read cost"
  - "Lose a minority of nodes and show the key and the cluster survive unchanged"
  - "Lose the majority and show writes block, and explain why that is correct rather than broken"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus"
    url: https://dataintensive.net/
  - title: "etcd documentation"
    url: https://etcd.io/docs/
resources:
  - title: "ZooKeeper: Wait-free coordination for Internet-scale systems (Hunt, Konar, Junqueira, Reed, 2010)"
    url: https://www.usenix.org/legacy/event/atc10/tech/full_papers/Hunt.pdf
    kind: reference
    note: "The other store in this module's name. etcd and ZooKeeper solve the same problem with the same shape of API; ZooKeeper is the elder and the paper is worth reading once."
  - title: "The Chubby lock service for loosely-coupled distributed systems (Burrows, 2006)"
    url: https://research.google/pubs/the-chubby-lock-service-for-loosely-coupled-distributed-systems/
    kind: reference
    note: "Google's internal ancestor of both. The paper that framed coordination-as-a-service and named the lessons everyone learned the hard way."
  - title: "etcd API and etcdctl reference"
    url: https://etcd.io/docs/latest/dev-guide/interacting_v3/
    kind: reference
---

You have, by now, built a Raft from scratch, elected leaders, replicated a log, killed the leader
and watched a new one take over, and partitioned the old leader into the minority and proven it
cannot commit. That was the right way to learn how consensus works. It is almost never the right way
to get consensus into a production system. The algorithm is subtle, the implementation is full of
corners that only a seeded simulation test will ever find, and the failure modes are the kind that
corrupt data silently at three in the morning. This is precisely the sort of thing you use off the
shelf, from people who have been finding those corners for a decade.

**etcd** is that shelf for most of the industry. It is a distributed key-value store that keeps its
data consistent across a cluster of nodes using Raft -- the same Raft you built. It is the store
Kubernetes keeps its entire cluster state in, which means it is quietly holding the world's container
orchestration together. Its sibling in this module's title, **ZooKeeper**, is the elder of the family
and does the same job with the same shape of API; Google's **Chubby** is the internal ancestor that
framed the whole idea of coordination-as-a-service. You will meet the ideas through etcd because it
is the one you are most likely to operate, but everything here transfers.

The thing to be clear about from the start is what etcd is *for*. It is not a database for your
application's data. It is small, it is slow per write compared to anything that does not need
agreement, and every write pays for a majority of nodes to agree on it. What you buy for that price
is a guarantee you cannot get cheaply: **a linearizable key-value store** -- one copy of the truth
that every client sees in the same order, that survives a minority of the cluster dying, and that
would rather stop serving than hand out two different answers. You put the things that must be
correct in there: who is the current leader, what is the current config, which worker owns which
shard. You keep them small and you keep them few.

## What a write actually costs

When you put a key into etcd, the request goes to the Raft leader, which appends it to its log and
sends it to the followers. The write is not acknowledged to you until a **majority** of the cluster
has durably stored it. For a three-node cluster that majority is two: the leader plus one follower.
Only then does the entry commit and the leader answer you.

```mermaid
flowchart TB
  C[Client: put k=v] --> L[Raft leader]
  L --> F1[Follower 1]
  L --> F2[Follower 2]
  F1 -->|ack| L
  L -->|majority of 2 reached| OK[Commit, then reply to client]
  F2 -.->|ack may arrive later| L
```

A read on the default path pays a smaller but real price. A naive read of the leader's local state
could be stale -- the leader might have been deposed a moment ago and not know it yet. So etcd's
default **linearizable read** confirms with a majority that this node is still the leader before it
answers, which is one network round trip to the quorum. You can opt out of that with a
**serializable read**, which reads whatever the contacted node has locally: faster, no round trip,
and possibly stale. That choice -- pay a round trip for the current truth, or read locally and risk
the past -- is the same latency-versus-consistency dial PACELC named, now with a flag you can set per
request.

The number that governs everything is the quorum: for a cluster of `N` nodes the quorum is
`floor(N/2) + 1`. Three nodes tolerate one failure. Five tolerate two. Four tolerate only one, the
same as three, while costing an extra machine and slowing every write -- which is why etcd clusters
are almost always odd-sized.

## Bring up a three-node cluster

The cluster members find each other through a static initial configuration: every node is told the
full list of peers and a shared token, and from there they run an election and start replicating.
Put them on a Docker network so the names resolve.

```console runnable
$ docker network create etcdnet
e30176818d091ed88e05439cc95e702a29d5649cc0b26ed99d9ef648e60a7550
$ ETCD=quay.io/coreos/etcd:v3.5.17
$ CLUSTER="etcd1=http://etcd1:2380,etcd2=http://etcd2:2380,etcd3=http://etcd3:2380"
$ for n in 1 2 3; do \
    docker run -d --name etcd$n --network etcdnet $ETCD \
      /usr/local/bin/etcd \
      --name etcd$n \
      --initial-advertise-peer-urls http://etcd$n:2380 \
      --listen-peer-urls http://0.0.0.0:2380 \
      --listen-client-urls http://0.0.0.0:2379 \
      --advertise-client-urls http://etcd$n:2379 \
      --initial-cluster-token lab-cluster \
      --initial-cluster "$CLUSTER" \
      --initial-cluster-state new ; \
  done
Unable to find image 'quay.io/coreos/etcd:v3.5.17' locally
v3.5.17: Pulling from coreos/etcd
d10f96ed9607: Pull complete
40dfea047437: Pull complete
1fdd6ad695b0: Pull complete
57bac19fa7fa: Pull complete
2ae710cd8bfe: Pull complete
e95ac2e89317: Pull complete
d462aa345367: Pull complete
0f8b424aa0b9: Pull complete
d557676654e5: Pull complete
c8022d07192e: Pull complete
d858cbc252ad: Pull complete
1069fc2daed1: Pull complete
b40161cd83fc: Pull complete
5318d93a3a65: Pull complete
307c1adadb60: Pull complete
74e2623d2d1b: Pull complete
Digest: sha256:a055da833a7c013b836ed0822e8ec1f99b059658be255ad8d0fcd31b635ae3d6
Status: Downloaded newer image for quay.io/coreos/etcd:v3.5.17
c1764fda7b5ff9a54880b46ff8faaafe1a9ef9abcdd8414acc95b0fd78cef724
4b0741b0ffb7bf45d705ea5783605cb8f2746dd9de0af00340e9b66d5f2d7424
2a04df5eaf2ce9c53f7fa1b58d2001ff146734d369fd2ca68abed071f91b4f83
```

Do not sleep and hope the cluster has elected a leader. Wait for one node to report healthy, which
it only does once it is part of a working quorum:

```console runnable
$ wait-for "docker exec etcd1 etcdctl endpoint health" --timeout 60
```

Now ask the cluster who its members are and which one is the leader. The `--cluster` flag fans the
status request out to every endpoint, and the `IS LEADER` column is the one to read:

```console runnable
$ docker exec etcd1 etcdctl member list -w table
+------------------+---------+-------+-------------------+-------------------+------------+
|        ID        | STATUS  | NAME  |    PEER ADDRS     |   CLIENT ADDRS    | IS LEARNER |
+------------------+---------+-------+-------------------+-------------------+------------+
|  4b3b90a6fc2e282 | started | etcd3 | http://etcd3:2380 | http://etcd3:2379 |      false |
|  b29e4d2f5d09364 | started | etcd2 | http://etcd2:2380 | http://etcd2:2379 |      false |
| 2bcf5e7e29724927 | started | etcd1 | http://etcd1:2380 | http://etcd1:2379 |      false |
+------------------+---------+-------+-------------------+-------------------+------------+
$ docker exec etcd1 etcdctl endpoint status --cluster -w table
+-------------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
|     ENDPOINT      |        ID        | VERSION | DB SIZE | IS LEADER | IS LEARNER | RAFT TERM | RAFT INDEX | RAFT APPLIED INDEX | ERRORS |
+-------------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
| http://etcd3:2379 |  4b3b90a6fc2e282 |  3.5.17 |   20 kB |     false |      false |         2 |          9 |                  9 |        |
| http://etcd2:2379 |  b29e4d2f5d09364 |  3.5.17 |   20 kB |     false |      false |         2 |          9 |                  9 |        |
| http://etcd1:2379 | 2bcf5e7e29724927 |  3.5.17 |   20 kB |      true |      false |         2 |          9 |                  9 |        |
+-------------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
```

Exactly one row says `true` under `IS LEADER`. That is the Raft leader you elected by hand in the
last module, now elected for you in the time it took the containers to start.

## Write once, read everywhere

Write a key. It does not matter which node you send it to -- a follower forwards the write to the
leader -- but the acknowledgement you get back means a majority has it:

```console runnable
$ docker exec etcd1 etcdctl put /config/leader etcd1
OK
$ docker exec etcd3 etcdctl get /config/leader
/config/leader
etcd1
```

You wrote through `etcd1` and read through `etcd3`, and you got the value back, because there is one
log and all three nodes are replaying it. Every key also carries the cluster's global revision
number -- a single monotonically increasing counter that orders every modification the cluster has
ever made. That revision is the backbone of the next two lessons; hold the thought that etcd gives
every change a place in one total order.

## Lose a node, keep the key

Kill a node. One out of three is a minority, so the remaining two still form a quorum and the cluster
does not miss a beat:

```console runnable
$ docker stop etcd3
etcd3
$ wait-for "docker exec etcd1 etcdctl --endpoints=http://etcd1:2379,http://etcd2:2379 endpoint health" --timeout 30
$ docker exec etcd1 etcdctl get /config/leader
/config/leader
etcd1
```

The key is still there with the same value, and writes still go through:

```console runnable
$ docker exec etcd1 etcdctl put /config/leader etcd1-still-here
OK
$ docker exec etcd2 etcdctl get /config/leader
/config/leader
etcd1-still-here
```

If the node you stopped happened to be the leader, the other two would have noticed the missing
heartbeats, run an election, and promoted a new leader -- the exact behaviour you built and tested in
"Kill the leader", happening here without you watching. The cluster degraded from three nodes to two
and kept its promise.

## Lose the majority, lose the writes

Now stop a second node. Two out of three gone leaves one node, which cannot form a majority of three
by itself. Watch what the survivor does with a write:

```console runnable
$ docker stop etcd2
etcd2
$ docker exec etcd1 etcdctl --command-timeout=3s put /config/leader nobody-home
{"level":"warn","ts":"2026-11-14T01:44:09.467897Z","logger":"etcd-client","caller":"v3@v3.5.17/retry_interceptor.go:63","msg":"retrying of unary invoker failed","target":"etcd-endpoints://0x40003be000/127.0.0.1:2379","attempt":0,"error":"rpc error: code = DeadlineExceeded desc = context deadline exceeded"}
Error: context deadline exceeded
```

The write does not succeed. It times out, because the one remaining node cannot get a second node to
agree, and etcd will not commit an entry that only one node has seen. This is the single most
important thing to understand about every consensus store: **when it cannot reach a majority, it
stops accepting writes rather than risk two sides of a split both thinking they are in charge.** It
chooses consistency and gives up availability on the minority side, which is the CP corner of CAP,
not a slogan now but a container refusing your request.

A serializable read, which needs no quorum, can still answer from the survivor's local state -- stale
though it might be -- which is the other half of the same trade:

```console runnable
$ docker exec etcd1 etcdctl --command-timeout=3s get /config/leader --consistency=s
/config/leader
etcd1-still-here
```

Bring the two nodes back and the cluster re-forms its quorum, the backlog replicates, and writes
resume on their own:

```console runnable
$ docker start etcd2 etcd3
etcd2
etcd3
$ wait-for "docker exec etcd1 etcdctl endpoint health" --timeout 30
$ docker exec etcd1 etcdctl put /config/leader recovered
OK
$ docker exec etcd1 etcdctl get /config/leader
/config/leader
recovered
```

That is the whole shape of a consensus store: one consistent key space, writes that cost a majority,
survival of a minority failure, and a flat refusal to serve writes when the majority is gone. You
could have built all of it -- you did build the hard part. The point of this lesson is that you have
better things to do with your time than operate it.

```task
id: etcd-quorum-survives-and-stops
title: "A key through a node loss, and a write through a quorum loss"
goal: |
  The setup has built a three-node etcd cluster (`etcd1`, `etcd2`, `etcd3`) on the `etcdnet` network
  and waited for it to be healthy. Show that a minority loss is survivable and a majority loss is not.

  1. Write the key `/config/owner` with the value `alpha`.
  2. Stop `etcd3` (a minority of one). Wait until the remaining two report healthy, then read
     `/config/owner` back. It must still be `alpha`. Capture the read as the event `after_minority`
     with field `val=<the value you read>`.
  3. Stop `etcd2` as well. The cluster has now lost its majority. Attempt a write of `/config/owner`
     with value `beta`, using a short command timeout so it does not hang forever. It will fail.
     Capture the outcome as the event `majority_write` with `ok=1` if the write somehow succeeded and
     `ok=0` if it failed or timed out.

  The write failure is a timing-sensitive moment, so capture it to evidence rather than letting a
  check race it.
folder: /home/learner/lab/etcd/quorum
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f etcd1 etcd2 etcd3 >/dev/null 2>&1
  docker network rm etcdnet >/dev/null 2>&1
  docker network create etcdnet >/dev/null
  mkdir -p /home/learner/lab/etcd/quorum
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
hints:
  - "etcdctl put and get run inside any surviving container: docker exec etcd1 etcdctl put /config/owner alpha"
  - "After stopping etcd3, wait-for health against the two live endpoints with --endpoints=http://etcd1:2379,http://etcd2:2379 before reading."
  - "Give the losing write a short budget: etcdctl --command-timeout=3s put ... ; append cap majority_write ok=1 on success and ok=0 on failure with the shell's && / || ."
checks:
  - name: "the key survived the minority loss with its value intact"
    run: assert-evidence after_minority --where val=alpha >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the write was refused once the majority was gone"
    run: assert-evidence majority_write --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/etcd/quorum
  docker exec etcd1 etcdctl put /config/owner alpha
  docker stop etcd3
  wait-for "docker exec etcd1 etcdctl --endpoints=http://etcd1:2379,http://etcd2:2379 endpoint health" --timeout 30
  VAL=$(docker exec etcd1 etcdctl --endpoints=http://etcd1:2379,http://etcd2:2379 get /config/owner --print-value-only | tr -d '\r\n')
  cap after_minority val=$VAL
  docker stop etcd2
  docker exec etcd1 etcdctl --command-timeout=3s put /config/owner beta && cap majority_write ok=1 || cap majority_write ok=0
```

```console runnable
$ docker rm -f etcd1 etcd2 etcd3
etcd1
etcd2
etcd3
$ docker network rm etcdnet
etcdnet
```

```quiz
id: etcd-why-not-build
question: "You need leader election and config distribution for a new service. Why reach for etcd rather than the Raft you built in the previous modules?"
options:
  - text: "A consensus implementation is subtle and its failure modes corrupt data silently; etcd is a hardened implementation that has had a decade of those corners found and fixed, so the sensible move is to use it, not re-derive it"
    correct: true
  - text: "The Raft you built is wrong, and a correct Raft is impossible to write outside a large company"
    correct: false
  - text: "etcd does not use Raft, so it avoids the problems your Raft has"
    correct: false
  - text: "etcd is faster per write than any hand-written consensus, because consensus adds no overhead in a mature system"
    correct: false
explain: "Building the Raft taught you how consensus works, which is exactly why you now know not to operate your own: the algorithm is correct in principle and merciless in the corners, and those corners fail by corrupting data quietly. etcd runs the same Raft, hardened by years of production and simulation testing. It is not faster -- every write still pays for a majority -- it is correct, operable, and someone else's problem to debug at 3am."
```

```quiz
id: etcd-quorum-size
question: "You run a five-node etcd cluster. How many node failures can it tolerate while still serving writes, and why not run four nodes instead of three?"
options:
  - text: "Five nodes tolerate two failures (quorum is three). Four nodes tolerate only one, the same as three, while costing an extra machine and slowing every write, so even sizes are wasteful"
    correct: true
  - text: "Five nodes tolerate four failures, since only one node is needed to serve reads"
    correct: false
  - text: "Four nodes tolerate two failures, which is why even sizes are preferred"
    correct: false
  - text: "Any cluster tolerates failures up to one less than its size, so five tolerates four and four tolerates three"
    correct: false
explain: "Quorum is floor(N/2)+1: three for a five-node cluster, three for a four-node cluster. So four nodes survive only one failure, exactly what three survive, but with an extra machine to run and an extra ack to wait for on every commit. The tolerance only increases on the step from odd to the next odd, which is why consensus clusters are sized 3, 5, or 7."
```

```quiz
id: etcd-majority-gone
question: "A three-node etcd cluster loses two nodes. A client sends a write to the survivor and it times out. Is this a bug?"
options:
  - text: "No. The survivor cannot reach a majority, so it refuses to commit a write only it has seen, choosing consistency over availability on the minority side exactly as a CP store must"
    correct: false
  - text: "No, and a serializable read can still be answered from the survivor's local state, possibly stale, because a read needs no quorum while a commit does"
    correct: true
  - text: "Yes. A healthy node should always accept writes and reconcile them with the others when they return"
    correct: false
  - text: "Yes. The survivor should promote itself to a single-node cluster and keep serving writes"
    correct: false
explain: "Both no-answers are right that it is not a bug, but the fuller picture is the second: a commit needs a majority to agree, which one node cannot assemble, so writes are refused -- the CP trade in the flesh. Reads are different. A linearizable read also needs a quorum round trip, but a serializable read is answered locally with no quorum, so the survivor can still return a possibly-stale value. Promoting the survivor to a one-node cluster is exactly the split-brain that consensus exists to prevent."
```
