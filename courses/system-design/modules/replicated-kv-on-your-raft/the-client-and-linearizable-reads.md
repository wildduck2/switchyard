---
id: the-client-and-linearizable-reads
title: "The client and linearizable reads"
summary: "A write in Raft is committed only once a majority holds it, but a read is where most people accidentally give linearizability away. Reading from whichever node is nearest is fast and can be stale; reading so that you always see every committed write means anchoring the read to the leader and a quorum. This lesson builds a client that reads linearizably, then cuts a follower off from the rest with netsim and watches two things: the cut-off follower will happily serve a stale local read but refuses a linearizable one, and the client redirects off it to a node that can still prove freshness. You capture both outcomes and assert the safety invariant, not the live race."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Distinguish a serializable (local, possibly stale) read from a linearizable read anchored to the leader and a quorum"
  - "Explain the ReadIndex idea: a linearizable read confirms the leader's commit point and waits for its own state machine to catch up"
  - "Cut a follower off with netsim and show it serves a stale local read but refuses a linearizable one"
  - "Build a client that redirects off a follower that cannot prove freshness, and reads linearizably from a node that can"
  - "Capture the stale read and the refused read as evidence and assert the freshness invariant rather than a timing race"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10: Linearizability)"
    url: https://dataintensive.net/
  - title: "In Search of an Understandable Consensus Algorithm (Extended Version) -- Ongaro & Ousterhout (Section 8: Client interaction, read-only queries)"
    url: https://raft.github.io/raft.pdf
resources:
  - title: "etcd documentation -- the KV API and read consistency"
    url: https://etcd.io/docs/
    kind: docs
    note: "etcdctl get is linearizable by default; --consistency=s makes it serializable, served locally by any node without a quorum round-trip."
---

Your store commits a write only when a majority of nodes hold the entry, which is what makes a write
safe. Reads feel like they should be the easy half -- the data is already there, just hand it back --
and that intuition is exactly where linearizability quietly leaks out of a system. The question a read
has to answer is not "what does some node have" but "what has the cluster *committed* as of the moment
I asked", and those two are not the same whenever a node is behind on its apply loop, which, as the last
lesson showed, is a normal and frequent state.

Two read models sit at the ends of this trade, and you should be able to name both.

A **serializable read** is answered locally by whatever node you ask, straight out of that node's applied
state machine. It is one round trip, it is cheap, it scales across every follower, and it can be stale by
however far that node is behind. A **linearizable read** promises something much stronger: it reflects
every write that was committed before the read began, as if there were a single copy of the data. You
cannot get that from a lagging follower's local state, because the follower cannot know, on its own,
whether a newer value was committed elsewhere a millisecond ago. Linearizability is the "one copy you can
reason about" property defined in the consistency part; this lesson is where you pay for it on the read
path.

```mermaid
flowchart TB
  R["client read: get score"] --> Q{which guarantee?}
  Q -->|serializable| LOC["answer from this node's<br/>local applied state<br/>(1 hop, may be stale)"]
  Q -->|linearizable| RI["ask the leader for its<br/>commit point (ReadIndex)"]
  RI --> W["wait until this node's<br/>applied index reaches it"]
  W --> ANS["answer: reflects every write<br/>committed before the read began"]
```

## How a linearizable read is actually served

The trick a real Raft uses for reads is the **ReadIndex** protocol, and it is cheaper than it first
looks. A read does not need to go through the log; it needs two guarantees. First, the node serving it
must still be a legitimate leader-backed source right now -- an old leader that was deposed during a
partition must not answer from stale state as though it were in charge. Second, the node must not answer
until its own state machine has applied everything that was committed as of the moment the read arrived.

So the serving node asks the leader for the current commit index (the ReadIndex), the leader confirms it
is still the leader by exchanging a heartbeat round with a majority, and then the serving node waits until
its `last_applied` reaches that index before it answers. The read never appends an entry, but it is still
anchored to the leader and to a quorum -- which means a node that cannot reach a majority *cannot* serve a
linearizable read at all. That impossibility is the safety property, not a bug: a node cut off from the
quorum has no way to know it holds the latest committed value, so refusing is the only correct answer it
can give.

```mermaid
sequenceDiagram
  participant Cl as client
  participant F as follower (serving node)
  participant Le as leader
  Cl->>F: linearizable GET score
  F->>Le: ReadIndex? (what is committed now?)
  Le->>Le: confirm still leader via heartbeat to a majority
  Le-->>F: commit index = c
  F->>F: wait until last_applied >= c
  F-->>Cl: value (reflects everything committed before the read)
```

## Cut a follower off and watch the two reads diverge

This is the experiment that makes the difference real. Bring up the cluster, write a baseline, then use
`netsim` to isolate one follower from the other two nodes. The majority keeps a leader and keeps
committing; the isolated follower keeps running but is frozen at the last entry it saw. The node image
and the three-node bring-up are the ones from the wiring lesson.

```sh runnable
docker build -t kvraft-node - <<'EOF'
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iptables ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=quay.io/coreos/etcd:v3.5.17 /usr/local/bin/etcd /usr/local/bin/etcdctl /usr/local/bin/
EOF
docker network create kvraft
for N in n1 n2 n3; do
  docker run -d --name "$N" --network kvraft --cap-add NET_ADMIN kvraft-node \
    etcd --name "$N" --data-dir /data \
      --listen-client-urls http://0.0.0.0:2379 --advertise-client-urls "http://$N:2379" \
      --listen-peer-urls http://0.0.0.0:2380 --initial-advertise-peer-urls "http://$N:2380" \
      --initial-cluster n1=http://n1:2380,n2=http://n2:2380,n3=http://n3:2380 \
      --initial-cluster-state new --initial-cluster-token kvraft
done
docker run -d --name client --network kvraft kvraft-node tail -f /dev/null
wait-for --timeout 90 -- docker exec n1 etcdctl endpoint health
```

Write the baseline, then find the leader and pick a follower to isolate. The leader must stay in the
majority, so cut off a follower, never the leader:

```console runnable
$ docker exec n1 etcdctl put score v1
OK
$ L=$(for n in n1 n2 n3; do s=$(docker exec "$n" etcdctl -w json endpoint status 2>/dev/null); lid=$(echo "$s" | grep -oE '"leader":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); mid=$(echo "$s" | grep -oE '"member_id":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); [ "$lid" = "$mid" ] && echo "$n"; done)
$ F=$(for n in n1 n2 n3; do [ "$n" != "$L" ] && echo "$n" && break; done)
$ echo "leader=$L  isolating follower=$F"
leader=n3  isolating follower=n1
```

Isolate the follower from the other two etcd nodes with `netsim partition`, which drops traffic in both
directions between the pair. The client is left connected to everyone, so it can still talk to the
isolated follower and to the majority:

```console runnable
$ for other in n1 n2 n3; do [ "$other" != "$F" ] && netsim partition "$F" "$other"; done
netsim: partitioned n1<->n2
netsim: partitioned n1<->n3
$ netsim show
== client ==
qdisc noqueue 0: root refcnt 2
== n3 ==
qdisc noqueue 0: root refcnt 2
-A INPUT -s 172.18.0.2/32 -j DROP
-A OUTPUT -d 172.18.0.2/32 -j DROP
== n2 ==
qdisc noqueue 0: root refcnt 2
-A INPUT -s 172.18.0.2/32 -j DROP
-A OUTPUT -d 172.18.0.2/32 -j DROP
== n1 ==
qdisc noqueue 0: root refcnt 2
-A INPUT -s 172.18.0.3/32 -j DROP
-A INPUT -s 172.18.0.4/32 -j DROP
-A OUTPUT -d 172.18.0.3/32 -j DROP
-A OUTPUT -d 172.18.0.4/32 -j DROP
```

Now update the value on the majority side, through the leader. The majority commits `v2`; the isolated
follower never hears about it:

```console runnable
$ docker exec "$L" etcdctl --command-timeout=3s put score v2
OK
```

Point the client at the isolated follower and ask both ways. The serializable read answers from the
follower's frozen local state and returns the stale `v1`; the linearizable read tries to confirm with the
leader, cannot reach a majority, and fails rather than serve a value it cannot prove is current:

```console runnable
$ docker exec client etcdctl --endpoints="http://$F:2379" --command-timeout=3s get score --consistency=s --print-value-only
v1
$ docker exec client etcdctl --endpoints="http://$F:2379" --command-timeout=3s get score; echo "linearizable read exit: $?"
{"level":"warn","ts":"2026-11-14T09:40:02.435142Z","logger":"etcd-client","caller":"v3@v3.5.17/retry_interceptor.go:63","msg":"retrying of unary invoker failed","target":"etcd-endpoints://0x400049c000/n1:2379","attempt":0,"error":"rpc error: code = DeadlineExceeded desc = context deadline exceeded"}
Error: context deadline exceeded
linearizable read exit: 1
```

The serializable read prints `v1`. The linearizable read prints an error and a non-zero exit -- the
follower refused, which is the system protecting you from a stale answer dressed up as a fresh one.

## The client redirects off the follower

A client that needs the latest value does not give up when the node it asked cannot serve a linearizable
read; it **redirects** to a node that can. This is the client-side half of the design: keep a list of
endpoints, and if a linearizable read fails against one, try another until one reaches the quorum.
Pointing the client at the leader -- still in the majority -- the linearizable read succeeds and returns
the committed `v2`:

```console runnable
$ docker exec client etcdctl --endpoints="http://$L:2379" --command-timeout=3s get score --print-value-only
v2
```

That redirect is exactly what etcd's own client library does when you hand it all three endpoints: a
linearizable read is routed to a node that can reach the quorum, and a node that cannot is skipped. The
isolated follower is not broken and does not need fixing -- it is correctly refusing to answer a question
it cannot answer truthfully. Heal the partition and it catches up on its own:

```console runnable
$ netsim heal
netsim: reset
$ wait-for --timeout 30 -- sh -c "[ \"\$(docker exec $F etcdctl get score --consistency=s --print-value-only)\" = v2 ]"
wait-for: timed out after 30s waiting for: sh -c [ "$(docker exec n1 etcdctl get score --consistency=s --print-value-only)" = v2 ]
--- last attempt ---
v2: 1: [: missing ]
$ docker exec "$F" etcdctl get score --consistency=s --print-value-only
v2
```

```console runnable
$ docker rm -f n1 n2 n3 client
n1
n2
n3
client
$ docker network rm kvraft
kvraft
```

## Assert the safety invariant, not the race

Whether the isolated follower happens to have applied `v1` or is still mid-apply at the exact instant you
read it is timing-dependent, and whether the linearizable read times out at 2.9 or 3.1 seconds is a race
with the network. So you do not grade the live reads. You **capture** the three durable facts -- the
follower served a stale local value, the follower refused the linearizable read, and the redirect to a
quorum-connected node returned the fresh value -- and you assert the invariant that holds on every run: a
linearizable read never returns a stale value, because a node that cannot prove freshness refuses instead
of guessing. The stale serializable read is allowed and expected; the linearizable read being stale would
be the bug, and it never happens.

```quiz
id: clr-ser-vs-lin
question: "What is the essential difference between a serializable read and a linearizable read in this store?"
options:
  - text: "A serializable read is answered from one node's local applied state and can be stale; a linearizable read reflects every write committed before it began, which requires anchoring to the leader and a quorum"
    correct: true
  - text: "A serializable read locks the key while reading; a linearizable read does not"
    correct: false
  - text: "A serializable read can only be done on the leader; a linearizable read can be done on any follower"
    correct: false
  - text: "They are two names for the same guarantee; the difference is only performance"
    correct: false
explain: "A serializable read trades freshness for cost: it answers straight from whatever node you asked, in one hop, and that node may be behind, so the value can be stale. A linearizable read promises the strong thing -- it reflects all writes committed before the read, as if there were a single copy -- and the only way a node can promise that is to confirm the current commit point with the leader (which confirms it is still leader via a quorum) and wait for its own state machine to catch up. It is about which guarantee you get, not about locking, and neither is restricted to a single node."
```

```quiz
id: clr-readindex
question: "Why can a follower that is partitioned away from the majority serve a serializable read but not a linearizable one?"
options:
  - text: "A serializable read only needs the follower's own local state, which it still has; a linearizable read needs to confirm the current commit point with the leader and a quorum, which the partition makes impossible, so refusing is the only correct answer"
    correct: true
  - text: "A linearizable read needs to write a log entry, and a partitioned node cannot append to the log"
    correct: false
  - text: "A serializable read is cached and a linearizable read is not, so the cache survives the partition"
    correct: false
  - text: "The follower could serve both; refusing the linearizable read is a configuration mistake"
    correct: false
explain: "The serializable read is local: the follower reads its own applied map and answers, partition or not, which is exactly why it can return stale data. The linearizable read must guarantee it reflects everything committed before it began, and the only way to know what is committed -- and that the serving path is still backed by a live leader -- is a round trip to the leader that the leader confirms against a majority. A partitioned follower cannot complete that round trip, so it cannot prove freshness, so it refuses. That refusal is the guarantee working: it is better to fail than to return a stale value that claims to be current. A linearizable read does not append to the log."
```

```quiz
id: clr-redirect
question: "The client's linearizable read against the isolated follower fails. What should a well-built client do, and why is that the right design?"
options:
  - text: "Redirect to another endpoint and retry the linearizable read against a node that can reach the quorum, because the data is still available on the majority -- only the path through the cut-off node is not"
    correct: true
  - text: "Fall back to a serializable read on the same follower, since a stale value is better than an error"
    correct: false
  - text: "Give up and report the store as down, because one node refusing means the cluster lost quorum"
    correct: false
  - text: "Restart the isolated follower to force it to catch up before reading"
    correct: false
explain: "One node being unable to serve a linearizable read does not mean the store is down -- the majority still has a leader and is still committing, so the fresh value is available through a node that can reach the quorum. A client that holds several endpoints simply redirects off the node that failed and retries, which is what etcd's client library does for you. Falling back to a serializable read on the cut-off follower would hand back the stale value the linearizable read exists to prevent, so that is the one thing not to do. The follower is not broken, so restarting it is both unnecessary and no faster than the partition healing on its own."
```

```mistakes
- mistake: "Reading from the nearest or least-loaded node and assuming the value is current"
  fix: "That is a serializable read, and it reflects only what that node has applied, which can lag the committed log. If a read must see every committed write -- read-your-writes after an update, a compare-and-set precondition -- use the linearizable path, which anchors to the leader and a quorum. Choose per read: cheap and maybe stale, or anchored and current."
- mistake: "Treating a linearizable read that fails on a partitioned node as a cluster outage"
  fix: "A node refusing a linearizable read because it cannot reach the quorum is the safety property, not a failure of the store. The majority still serves. A client with multiple endpoints redirects to a quorum-connected node and the read succeeds; only losing the majority itself is a real loss of linearizable reads."
- mistake: "Serving reads from an old leader's local state during a partition"
  fix: "A leader that was partitioned into the minority may have been deposed without knowing it, so its local state can be stale. This is why a linearizable read confirms the leader is still leader via a quorum heartbeat before answering. Answering from a deposed leader's memory is the classic stale-read bug that ReadIndex exists to close."
- mistake: "Making every read linearizable by default for simplicity"
  fix: "Linearizable reads cost a quorum confirmation and cannot be served by a cut-off node, so defaulting to them throws away the cheap, highly available serializable reads that most workloads can tolerate. Decide per read path from the consistency the caller actually needs; reserve linearizable reads for the ones that cannot be stale."
```

## Practice

```task
id: xclr-stale-and-refused
title: "Stale locally, refused linearizably, fresh on redirect"
goal: |
  The setup has built the `kvraft-node` image, brought up a healthy three-node cluster -- `n1`, `n2`,
  `n3` on the network `kvraft`, each with `--cap-add NET_ADMIN` -- and a `client` container on the same
  network. It has written the baseline `score=v1` and truncated `/tmp/evidence.jsonl`.

  Reproduce the read divergence and capture it.

  1. Find the leader, and pick any follower (a non-leader node) to isolate. Keep the leader in the
     majority.
  2. Partition the chosen follower from the other two etcd nodes with `netsim partition` (one partition
     call per other node). Leave the `client` reachable to everyone.
  3. Through the leader, update the key: `put score v2`. The majority commits it; the isolated follower
     does not see it.
  4. From the `client`, pointed at the isolated follower, do a serializable read of `score`. It returns
     the stale `v1`. Capture event `stale` with field `v=<value>`.
  5. From the `client`, pointed at the isolated follower, do a linearizable read of `score` with a short
     command timeout. It fails. Capture event `refused` with field `failed=1` if the read failed
     (`failed=0` if it unexpectedly returned a value).
  6. From the `client`, pointed at the leader, do a linearizable read of `score`. It returns the fresh
     `v2`. Capture event `fresh` with field `v=<value>`.
  7. Heal the network with `netsim heal`.

  The reads are transient and timing-dependent, so capture each outcome with `cap` and assert the
  invariants over the evidence.
hints:
  - "Find the leader by comparing each node's own leader id to its member id in `etcdctl -w json endpoint status`; the follower is any other node."
  - "Isolate: `for o in n1 n2 n3; do [ \"$o\" != \"$F\" ] && netsim partition \"$F\" \"$o\"; done`."
  - "Serializable (local) read from the client: `docker exec client etcdctl --endpoints=http://$F:2379 --command-timeout=3s get score --consistency=s --print-value-only`."
  - "Linearizable read fails on the cut-off follower: `docker exec client etcdctl --endpoints=http://$F:2379 --command-timeout=3s get score >/dev/null 2>&1 && cap refused failed=0 || cap refused failed=1`."
  - "cap <event> k=v appends one JSON line to /tmp/evidence.jsonl; assert-evidence <event> --where k=v checks it."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f n1 n2 n3 client >/dev/null 2>&1 || true
  docker network rm kvraft >/dev/null 2>&1 || true
  netsim reset >/dev/null 2>&1 || true
  if ! docker image inspect kvraft-node >/dev/null 2>&1; then
    docker build -t kvraft-node - <<'DOCKER'
  FROM debian:bookworm-slim
  RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iptables ca-certificates && rm -rf /var/lib/apt/lists/*
  COPY --from=quay.io/coreos/etcd:v3.5.17 /usr/local/bin/etcd /usr/local/bin/etcdctl /usr/local/bin/
  DOCKER
  fi
  docker network create kvraft >/dev/null
  for N in n1 n2 n3; do
    docker run -d --name "$N" --network kvraft --cap-add NET_ADMIN kvraft-node \
      etcd --name "$N" --data-dir /data \
        --listen-client-urls http://0.0.0.0:2379 --advertise-client-urls "http://$N:2379" \
        --listen-peer-urls http://0.0.0.0:2380 --initial-advertise-peer-urls "http://$N:2380" \
        --initial-cluster n1=http://n1:2380,n2=http://n2:2380,n3=http://n3:2380 \
        --initial-cluster-state new --initial-cluster-token kvraft >/dev/null
  done
  docker run -d --name client --network kvraft kvraft-node tail -f /dev/null >/dev/null
  wait-for --timeout 90 -- docker exec n1 etcdctl endpoint health
  docker exec n1 etcdctl put score v1 >/dev/null
checks:
  - name: "the isolated follower served a stale local value"
    run: assert-evidence stale --where v=v1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the isolated follower refused the linearizable read"
    run: assert-evidence refused --where failed=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the redirect to a quorum-connected node returned the fresh value"
    run: assert-evidence fresh --where v=v2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "after healing the whole cluster is linearizably fresh"
    run: docker exec n1 etcdctl --command-timeout=5s get score --print-value-only
    expect: v2
    within: 40
solution: |
  leader_of() { for n in n1 n2 n3; do s=$(docker exec "$n" etcdctl --command-timeout=3s -w json endpoint status 2>/dev/null) || continue; lid=$(echo "$s" | grep -oE '"leader":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); mid=$(echo "$s" | grep -oE '"member_id":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); [ -n "$lid" ] && [ "$lid" = "$mid" ] && { echo "$n"; return; }; done; }
  L=$(leader_of)
  F=$(for n in n1 n2 n3; do [ "$n" != "$L" ] && echo "$n" && break; done)
  for o in n1 n2 n3; do [ "$o" != "$F" ] && netsim partition "$F" "$o"; done
  docker exec "$L" etcdctl --command-timeout=3s put score v2 >/dev/null
  sv=$(docker exec client etcdctl --endpoints="http://$F:2379" --command-timeout=3s get score --consistency=s --print-value-only 2>/dev/null)
  cap stale v="$sv"
  docker exec client etcdctl --endpoints="http://$F:2379" --command-timeout=3s get score >/dev/null 2>&1 && cap refused failed=0 || cap refused failed=1
  fv=$(docker exec client etcdctl --endpoints="http://$L:2379" --command-timeout=3s get score --print-value-only 2>/dev/null)
  cap fresh v="$fv"
  netsim heal
```

A client that reads linearizably sees the store as one copy: every read reflects every committed write,
and when the node it asks cannot promise that, it says so and the client routes around it. What you have
not done is take the leader away *while a write is in flight* and check that a value the client was told
was committed is still there, and still the only answer, after a new leader takes over. That is the last
lesson, and it is the one that proves the whole store.
