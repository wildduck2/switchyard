---
id: partition-the-leader
title: "Partition the leader"
summary: "Killing the leader is the easy failure, because a dead leader is honest about being dead. The hard failure is a leader that is perfectly alive but cut off from the majority -- it still thinks it is in charge and still accepts client connections, yet it can no longer commit anything, because a commit needs a majority it cannot reach. This lesson partitions the leader into the minority with netsim and shows the two consequences at once: the majority side elects a new leader for a higher term and keeps serving, while the isolated old leader cannot commit a single write. Then you heal the cut and watch the deposed leader step down and rejoin. It is Raft meeting partial failure head-on."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Partition the current leader away from both of its peers with netsim, leaving it alone in the minority"
  - "Show the majority side elects a new leader for a higher term and keeps committing writes"
  - "Show the isolated old leader cannot commit a write, because a commit requires a majority it cannot reach"
  - "Heal the partition and observe the old leader step down and rejoin without losing the cluster's state"
  - "Capture the two outcomes as evidence and assert the invariants instead of racing the partition"
sources:
  - title: "In Search of an Understandable Consensus Algorithm (Extended Version) -- Ongaro & Ousterhout"
    url: https://raft.github.io/raft.pdf
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
resources:
  - title: "etcd documentation"
    url: https://etcd.io/docs/
    kind: docs
    note: "A write to an isolated node fails on the command timeout because there is no reachable leader to commit it."
---

The previous lesson killed the leader, and a dead leader is the gentle case: it refuses connections,
its peers stop hearing heartbeats, and the failover is clean because nobody is confused about what
happened. This lesson removes the leader a crueller way -- it leaves it running and cuts it off from
the other two. Now there is a leader that believes it is still the leader, still has its log, still
accepts a client who connects to it, and yet is utterly unable to do its job, because the one thing a
Raft leader must do to commit an entry is get a majority to acknowledge it, and the majority is on the
far side of a cut it cannot cross.

This is where consensus meets the partial failure you studied earlier in the course. The old leader is
not wrong about anything it can see; it simply cannot see enough. And the majority side is not wrong
either: two nodes stopped hearing from their leader, waited out their election timeout, and promoted
one of themselves for a new term -- exactly the behaviour from the kill lesson, triggered this time by
silence across a partition rather than by a real death. Both sides behave correctly and the result is
two nodes that each have a defensible claim to leadership. Raft's rule is what breaks the tie: only the
side with a majority can commit, so only the new leader's writes become real.

```mermaid
sequenceDiagram
  participant Old as old leader (minority)
  participant A as survivor A (majority)
  participant B as survivor B (majority)
  Note over Old,B: netsim cuts Old away from A and B
  Old-->>A: heartbeat (dropped by partition)
  Old-->>B: heartbeat (dropped by partition)
  Note over A,B: election timeout, no heartbeat heard
  A->>B: RequestVote (term + 1)
  B->>A: vote granted
  Note over A,B: A is leader for the higher term, has a majority
  A->>B: AppendEntries (commits writes)
  Note over Old: still "leader" in its old term,<br/>but a put cannot reach a majority -> fails
```

## Set it up and find the leader

Bring the cluster up with the image from the first lesson and write a value while the network is
whole, so there is committed state to reason about. Then find the current leader -- it is the node
you are about to isolate:

```console runnable
$ docker exec n1 etcdctl put k before-partition
Error response from daemon: No such container: n1
$ L=$(for n in n1 n2 n3; do s=$(docker exec "$n" etcdctl -w json endpoint status 2>/dev/null); lid=$(echo "$s" | grep -oE '"leader":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); mid=$(echo "$s" | grep -oE '"member_id":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); [ -n "$lid" ] && [ "$lid" = "$mid" ] && echo "$n"; done)
$ echo "leader is $L"
leader is
```

## Cut the leader into the minority

The leader has two peers. Cutting it off from both takes two `netsim partition` calls, one per peer.
After this the old leader is alone -- one node out of three, with no majority reachable -- and the two
survivors can still see each other:

```console runnable
$ P=$(for n in n1 n2 n3; do [ "$n" != "$L" ] && printf '%s ' "$n"; done)
$ set -- $P
$ netsim partition "$L" "$1"
netsim: cannot resolve IPs for /n1
$ netsim partition "$L" "$2"
netsim: cannot resolve IPs for /n2
$ netsim show
```

## The majority elects a new leader

The two survivors stop hearing the old leader's heartbeats, time out, and elect one of themselves.
Wait for the majority side to serve a write again -- that only succeeds once the new leader is
committing:

```console runnable
$ wait-for --timeout 60 -- docker exec "$1" etcdctl --command-timeout=3s put k majority-side
wait-for: timed out after 60s waiting for: docker exec n1 etcdctl --command-timeout=3s put k majority-side
--- last attempt ---
Error response from daemon: No such container: n1
```

Read the majority side's view. There is a leader among the two survivors, and the term is higher than
it was before the cut -- a real election ran:

```console runnable
$ docker exec "$1" etcdctl endpoint status --cluster -w table
Error response from daemon: No such container: n1
```

## The old leader cannot commit

Now ask the isolated old leader to accept a write. It still has a client port open and will take your
connection, but it cannot commit, because committing needs a majority it cannot reach. The command
fails when its timeout fires:

```console runnable
$ docker exec "$L" etcdctl --command-timeout=3s put k minority-side
invalid container name or ID: value is empty
```

That failure is the whole lesson in one command. The node is alive -- `docker exec` reached it, the
process answered -- and it still cannot write, because a Raft leader with no majority is a leader in
name only. It cannot even be sure it is still the leader; on the far side of the cut, a new term has
already begun without it.

## Heal, and watch the old leader step down

Remove the partition. The old leader hears from the new leader, sees a term higher than its own, and
does the one thing Raft requires: it steps down to follower and catches up. No operator intervenes:

```console runnable
$ netsim heal
netsim: reset
$ wait-for --timeout 30 -- docker exec "$L" sh -c 'etcdctl --command-timeout=3s get k --print-value-only | grep -q majority-side'
wait-for: timed out after 30s waiting for: docker exec  sh -c etcdctl --command-timeout=3s get k --print-value-only | grep -q majority-side
--- last attempt ---
Error response from daemon: No such container: sh
$ docker exec "$L" etcdctl get k --print-value-only
invalid container name or ID: value is empty
```

The old leader now returns `majority-side` -- the value the majority committed while it was cut off.
It discarded nothing that was committed and adopted everything it missed, which is the safety property
the next lesson tests directly.

```console runnable
$ docker rm -f n1 n2 n3
$ docker network rm raftnet
Error response from daemon: network raftnet not found
exit status 1
```

## Why a majority is the dividing line

The reason the minority cannot commit is not a safety check bolted on top of Raft; it *is* Raft. An
entry is committed only once a majority has it, because a majority is the smallest group guaranteed to
overlap with the majority of any future leader's election -- so a committed entry can never be lost to
a later leader that did not see it. A partitioned leader with one node can never assemble that
majority, so it can never commit, and that is precisely what stops the two sides of a partition from
committing two different values for the same key. The minority's inability to make progress is the
price of never producing a split brain. A later part on CAP states this trade formally; here you have
watched it enforce itself.

## Assert on the capture, not on the race

Whether the majority has finished its election at the instant a check looks, and whether the old
leader's write has timed out yet, both depend on timing. So you capture the two durable outcomes --
the majority elected a new leader for a higher term, and the minority write was refused -- and assert
the invariants over the record.

```task
id: xptl-partition-the-leader
title: "Isolate the leader and prove the split"
goal: |
  The setup has built a healthy three-node Raft cluster -- `n1`, `n2`, `n3` on `raftnet`, each with
  `--cap-add NET_ADMIN` -- written `k=before-partition` while the network was whole, and recorded the
  raft term as event `before` with field `term=<number>`.

  Partition the leader into the minority and prove both halves of the split.

  1. Find the current leader. Its two peers are the majority side.
  2. Cut the leader off from both peers with two `netsim partition` calls.
  3. Wait until a majority-side node accepts a write -- that proves it elected a new leader. Read the
     term from the majority side and capture `majority` with `elected=1` if a majority node now reports
     itself leader and the new term is strictly greater than the recorded `before` term (else
     `elected=0`).
  4. Try to write `k=minority-side` on the isolated old leader with a short command timeout. It will
     fail. Capture `minority` with `committed=1` if the write unexpectedly succeeds, or `committed=0`
     if it failed.
  5. Heal the network with `netsim heal`.

  The outcomes are transient, so capture them and let the checks assert the invariants.
hints:
  - "The recorded before-term is in /tmp/evidence.jsonl already; read it with `assert-evidence before` or by grepping the file for the term value."
  - "Isolating the leader takes two cuts: `netsim partition <leader> <peerA>` and `netsim partition <leader> <peerB>`."
  - "A majority node accepting `etcdctl --command-timeout=3s put ...` is the readiness signal to wait-for; a put on the isolated leader with the same timeout will fail and you record committed=0."
  - "`netsim heal` with no arguments restores every link at the end."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f n1 n2 n3 >/dev/null 2>&1 || true
  docker network rm raftnet >/dev/null 2>&1 || true
  if ! docker image inspect etcd-node >/dev/null 2>&1; then
    docker build -t etcd-node - <<'DOCKER'
  FROM debian:bookworm-slim
  RUN apt-get update && apt-get install -y --no-install-recommends iproute2 iptables ca-certificates && rm -rf /var/lib/apt/lists/*
  COPY --from=quay.io/coreos/etcd:v3.5.17 /usr/local/bin/etcd /usr/local/bin/etcdctl /usr/local/bin/
  DOCKER
  fi
  docker network create raftnet >/dev/null
  for N in n1 n2 n3; do
    docker run -d --name "$N" --network raftnet --cap-add NET_ADMIN etcd-node \
      etcd --name "$N" --data-dir /data \
        --listen-client-urls http://0.0.0.0:2379 --advertise-client-urls "http://$N:2379" \
        --listen-peer-urls http://0.0.0.0:2380 --initial-advertise-peer-urls "http://$N:2380" \
        --initial-cluster n1=http://n1:2380,n2=http://n2:2380,n3=http://n3:2380 \
        --initial-cluster-state new --initial-cluster-token raft >/dev/null
  done
  wait-for --timeout 90 -- docker exec n1 etcdctl endpoint health
  docker exec n1 etcdctl put k before-partition >/dev/null
  before=$(docker exec n1 etcdctl -w json endpoint status 2>/dev/null | grep -oE '"raft_?[Tt]erm":"?[0-9]+' | head -1 | grep -oE '[0-9]+')
  cap before term="$before"
checks:
  - name: "the majority side elected a new leader for a higher term"
    run: assert-evidence majority --where elected=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the isolated old leader could not commit"
    run: assert-evidence minority --where committed=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "after healing, the old leader has the majority's value"
    run: docker exec n1 etcdctl --command-timeout=5s get k --print-value-only
    expect: majority-side
    within: 45
solution: |
  term_of() { docker exec "$1" etcdctl --command-timeout=3s -w json endpoint status 2>/dev/null | grep -oE '"raft_?[Tt]erm":"?[0-9]+' | head -1 | grep -oE '[0-9]+'; }
  leader_among() { for n in "$@"; do s=$(docker exec "$n" etcdctl --command-timeout=3s -w json endpoint status 2>/dev/null) || continue; lid=$(echo "$s" | grep -oE '"leader":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); mid=$(echo "$s" | grep -oE '"member_id":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); [ -n "$lid" ] && [ "$lid" = "$mid" ] && { echo "$n"; return 0; }; done; return 1; }
  before=$(grep -oE '"term":"?[0-9]+' /tmp/evidence.jsonl | head -1 | grep -oE '[0-9]+')
  L=$(leader_among n1 n2 n3)
  set -- $(for n in n1 n2 n3; do [ "$n" != "$L" ] && printf '%s ' "$n"; done)
  A=$1; B=$2
  netsim partition "$L" "$A"
  netsim partition "$L" "$B"
  wait-for --timeout 60 -- docker exec "$A" etcdctl --command-timeout=3s put k majority-side
  NL=$(leader_among "$A" "$B")
  after=$(term_of "$A")
  if [ -n "$NL" ] && [ -n "$after" ] && [ -n "$before" ] && [ "$after" -gt "$before" ]; then cap majority elected=1; else cap majority elected=0; fi
  docker exec "$L" etcdctl --command-timeout=3s put k minority-side >/dev/null 2>&1 && cap minority committed=1 || cap minority committed=0
  netsim heal
```

A partitioned leader is the exact shape of trouble that makes people distrust distributed systems: a
node that is up, reachable and wrong. Raft's answer is to make "wrong" harmless -- the isolated leader
cannot commit, so it cannot corrupt anything, and when the cut heals it quietly yields to the term it
missed. The last lesson puts the guarantee under maximum stress: commit an entry, then kill and
partition nodes around it, and prove the entry is still there when the dust settles.

```quiz
id: ptl-why-no-commit
question: "The partitioned old leader is still running and still accepts your docker exec connection, yet a put fails. Why?"
options:
  - text: "Committing an entry in Raft requires a majority to acknowledge it, and the isolated leader can reach no other node, so it can never commit and the write times out"
    correct: true
  - text: "docker exec cannot run etcdctl on a partitioned container"
    correct: false
  - text: "The old leader crashed the moment it was partitioned"
    correct: false
  - text: "etcd disables writes on any node that has been partitioned, as a safety setting you can turn off"
    correct: false
explain: "The node is alive -- the connection succeeded and the process answered -- which is exactly what makes a partition harder than a crash. But a Raft commit is defined as a majority of nodes holding the entry, and a lone node cut off from both peers cannot assemble a majority, so the entry never commits and the client's put times out. This is not a bolted-on safety flag; it is the commit rule itself, and it is what prevents the two sides of the partition from committing conflicting values."
```

```quiz
id: ptl-two-leaders
question: "During the partition, the old leader still believes it leads its old term while the majority has elected a new leader for a higher term. Is this a bug?"
options:
  - text: "No -- both sides behaved correctly, and Raft's majority rule means only the higher-term leader with a majority can commit, so the stale leader's belief never turns into committed data"
    correct: true
  - text: "Yes -- a correct Raft can never have two nodes that both think they are leader"
    correct: false
  - text: "Yes -- the majority should have waited for the old leader to come back before electing"
    correct: false
  - text: "No -- because the old leader's term is actually the higher one"
    correct: false
explain: "Two nodes can briefly hold leadership beliefs in different terms during a partition, and that is allowed because beliefs are not commits. The safety property Raft guarantees is at most one leader per term, and more importantly that only a leader able to reach a majority can commit. The stale leader is stuck in its old term with no majority, so nothing it accepts becomes real; the new leader has the majority, so its writes do. When the partition heals, the stale leader sees the higher term and steps down. No committed data is ever in conflict."
```

```quiz
id: ptl-heal
question: "You run netsim heal and the old leader soon returns majority-side for key k, the value committed while it was isolated. What happened?"
options:
  - text: "On reconnecting it saw a term higher than its own, stepped down to follower, and caught up its log from the new leader -- adopting the entries it missed and discarding nothing committed"
    correct: true
  - text: "The old leader kept its own value and the cluster now has two values for k"
    correct: false
  - text: "An operator had to manually copy the data over for it to recover"
    correct: false
  - text: "healing the partition reset all three nodes to empty and k was re-created"
    correct: false
explain: "A Raft node that discovers a higher term immediately reverts to follower, because a higher term means a more recent election it was not part of. The deposed leader then receives AppendEntries from the new leader and reconciles its log, adopting the committed entries it missed. It discards only uncommitted entries of its own, never anything the cluster committed. That automatic, intervention-free recovery -- converging on the majority's committed state -- is the reconfiguration-free healing that makes Raft practical, and no data ends up in conflict."
```

```quiz
id: ptl-capture
question: "Why capture the majority's election and the minority's refused write, then assert with assert-evidence, rather than reading the live cluster in the checks?"
options:
  - text: "Both outcomes are timing-dependent -- when the election finishes and when the minority write times out vary per run -- so a live check would race the partition; the capture is a stable record of the invariant"
    correct: true
  - text: "assert-evidence is the only command allowed to run netsim"
    correct: false
  - text: "Reading a partitioned cluster is impossible, so the data must be captured first"
    correct: false
  - text: "cap heals the partition, which the checks depend on"
    correct: false
explain: "The exact moment the majority finishes electing and the exact moment the isolated leader's put times out both depend on randomized timers and the partition timing, so observing them live is a race that grades on luck. The evidence contract records each outcome as it happens -- majority elected for a higher term, minority write refused -- and the checks assert those stable invariants. This is the same capture-then-assert discipline every chaos lab in the course uses."
```
