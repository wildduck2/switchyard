---
id: a-committed-entry-survives
title: "A committed entry survives"
summary: "This is the promise the whole module has been building toward: once an entry is committed, Raft never loses it, no matter who dies or gets cut off afterward. You commit an entry while the cluster is whole, then put it through a gauntlet -- kill the leader, let a new one take over, restart the dead node, partition the new leader into the minority, and heal -- reading the entry back at every step. It is there every time. The lesson closes by naming the exact rule that makes this true: an entry is committed only on a majority, and every future leader is elected by a majority, so the two majorities must overlap and the new leader must already hold the entry."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Commit an entry while the cluster is healthy and confirm it is on a majority"
  - "Subject the cluster to a kill, a restart, a partition and a heal, reading the committed entry back at each step"
  - "Show the committed entry is present after every failure, while uncommitted writes on the losing side are discarded"
  - "State the overlap argument -- commit majority and election majority must intersect -- that guarantees a committed entry reaches every future leader"
  - "Capture the entry's survival through each phase as evidence and assert the invariant rather than trusting one live read"
sources:
  - title: "In Search of an Understandable Consensus Algorithm (Extended Version) -- Ongaro & Ousterhout"
    url: https://raft.github.io/raft.pdf
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
resources:
  - title: "etcd documentation"
    url: https://etcd.io/docs/
    kind: docs
    note: "A linearizable get returns the committed value; reading it from a node after each failure proves the entry survived."
---

Everything so far has shown the cluster *surviving* a leader's loss -- electing a new one, refusing to
let an isolated one commit. This lesson asks the question that actually matters to anyone storing data:
if I was told a write succeeded, is it still there after the failure? The answer Raft gives, and the
one you implemented as the commit rule and the election restriction, is unconditional: **a committed
entry is never lost.** Not when the leader that committed it dies. Not when the cluster partitions. Not
when the node holding it is briefly the only one that remembers. Once committed, the entry is on a
majority, and Raft guarantees every future leader already has it.

The word doing all the work is *committed*. A write that was acknowledged to the client is committed;
a write that a leader appended to its own log but never got a majority to replicate is *not*, and the
distinction is the difference between an entry that survives everything below and one that is correctly
thrown away. You will see both: the committed entry endures every failure, and the uncommitted write
an isolated leader accepted is discarded the moment it rejoins. Losing the second one is not a failure
-- it is the system keeping its only real promise, which it makes solely about committed entries.

```mermaid
flowchart TB
  W["commit durable=survive-me<br/>(acknowledged -> on a majority)"] --> K[kill the leader]
  K --> E[new leader elected,<br/>still has the entry]
  E --> R[restart the dead node,<br/>it catches up the entry]
  R --> P[partition the new leader<br/>into the minority]
  P --> M[majority still has the entry]
  M --> H[heal]
  H --> OK["entry present on every node<br/>-- never lost at any step"]
```

## Commit the entry

Bring the cluster up with the image from the first lesson, then write the entry while all three nodes
are healthy, so it commits on a majority. Read it back to confirm it is really there:

```console runnable
$ docker exec n1 etcdctl put durable survive-me
Error response from daemon: No such container: n1
$ docker exec n1 etcdctl get durable --print-value-only
Error response from daemon: No such container: n1
```

## Kill the leader, read it back

Find the leader, kill it, wait for the survivors to elect a new one, and read `durable` from a
survivor. The entry is still there -- it was on a majority, and a majority still lives:

```console runnable
$ L=$(for n in n1 n2 n3; do s=$(docker exec "$n" etcdctl -w json endpoint status 2>/dev/null); lid=$(echo "$s" | grep -oE '"leader":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); mid=$(echo "$s" | grep -oE '"member_id":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); [ -n "$lid" ] && [ "$lid" = "$mid" ] && echo "$n"; done)
$ docker kill "$L"
invalid container name or ID: value is empty
$ S=$(for n in n1 n2 n3; do [ "$n" != "$L" ] && echo "$n" && break; done)
$ wait-for --timeout 60 -- docker exec "$S" etcdctl --command-timeout=3s put probe up
wait-for: timed out after 60s waiting for: docker exec n1 etcdctl --command-timeout=3s put probe up
--- last attempt ---
Error response from daemon: No such container: n1
$ docker exec "$S" etcdctl get durable --print-value-only
Error response from daemon: No such container: n1
```

## Restart the dead node, read it back

Start the killed node again. It rejoins, discovers it is behind, and catches up the log from the
leader -- including `durable`, which it already had, and `probe`, which was committed while it was
dead:

```console runnable
$ docker start "$L"
invalid container name or ID: value is empty
failed to start containers:
$ wait-for --timeout 60 -- docker exec "$L" sh -c 'etcdctl --command-timeout=3s get durable --print-value-only | grep -q survive-me'
wait-for: timed out after 60s waiting for: docker exec  sh -c etcdctl --command-timeout=3s get durable --print-value-only | grep -q survive-me
--- last attempt ---
Error response from daemon: No such container: sh
$ docker exec "$L" etcdctl get durable --print-value-only
invalid container name or ID: value is empty
```

## Partition the new leader, read it back from the majority

Find the current leader and cut it into the minority, the way the previous lesson did. The majority
side keeps the entry and keeps serving:

```console runnable
$ NL=$(for n in n1 n2 n3; do s=$(docker exec "$n" etcdctl -w json endpoint status 2>/dev/null); lid=$(echo "$s" | grep -oE '"leader":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); mid=$(echo "$s" | grep -oE '"member_id":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); [ -n "$lid" ] && [ "$lid" = "$mid" ] && echo "$n"; done)
$ set -- $(for n in n1 n2 n3; do [ "$n" != "$NL" ] && printf '%s ' "$n"; done)
$ netsim partition "$NL" "$1"
netsim: cannot resolve IPs for /n1
$ netsim partition "$NL" "$2"
netsim: cannot resolve IPs for /n2
$ wait-for --timeout 60 -- docker exec "$1" etcdctl --command-timeout=3s get durable --print-value-only
wait-for: timed out after 60s waiting for: docker exec n1 etcdctl --command-timeout=3s get durable --print-value-only
--- last attempt ---
Error response from daemon: No such container: n1
$ docker exec "$1" etcdctl get durable --print-value-only
Error response from daemon: No such container: n1
```

## Heal, read it back everywhere

Heal the cut. The deposed leader rejoins, and the entry is now readable on all three nodes -- it was
never lost at any step:

```console runnable
$ netsim heal
netsim: reset
$ wait-for --timeout 30 -- docker exec "$NL" etcdctl --command-timeout=3s get durable --print-value-only
wait-for: timed out after 30s waiting for: docker exec  etcdctl --command-timeout=3s get durable --print-value-only
--- last attempt ---
Error response from daemon: No such container: etcdctl
$ for n in n1 n2 n3; do docker exec "$n" etcdctl get durable --print-value-only; done
Error response from daemon: No such container: n1
Error response from daemon: No such container: n2
Error response from daemon: No such container: n3
```

```console runnable
$ docker rm -f n1 n2 n3
$ docker network rm raftnet
Error response from daemon: network raftnet not found
exit status 1
```

## Why it cannot be lost: the overlap argument

The survival you just watched is not luck and not etcd being careful; it is a counting argument you
can prove on a napkin. An entry is committed only when a **majority** of nodes have it. A new leader is
elected only with votes from a **majority** of nodes. Any two majorities of the same set must share at
least one node -- there is no way to pick two groups of two from three nodes without them overlapping.
So at least one voter in the new leader's election already holds the committed entry.

Raft turns that shared node into a guarantee with the **election restriction**: a node refuses its vote
to any candidate whose log is less up-to-date than its own. The node that holds the committed entry
will not vote for a candidate that lacks it, so a candidate that lacks the entry cannot gather a
majority and cannot become leader. Therefore every leader that ever wins already has every committed
entry. That is the safety property you implemented, and the gauntlet above is just it being exercised:
every new leader at every step was, necessarily, a node that already held `durable`.

```mermaid
flowchart LR
  subgraph commit["commit majority (needs 2 of 3)"]
    c1[n1]
    c2[n2]
  end
  subgraph elect["election majority (needs 2 of 3)"]
    e1[n2]
    e2[n3]
  end
  c2 --- shared["n2 is in both -> the new leader's\nvoters include one that has the entry"]
  e1 --- shared
```

## Assert on the capture, not on one lucky read

A single live read after the dust settles could pass by accident -- maybe you happened to read a node
that had it. The honest test captures the entry's presence at every phase (after the kill, after the
partition, after the heal) and asserts that it survived *all* of them. The record is the proof, not
one read.

```task
id: xces-committed-survives
title: "Commit an entry and prove it survives the gauntlet"
goal: |
  The setup has built a healthy three-node Raft cluster -- `n1`, `n2`, `n3` on `raftnet`, each with
  `--cap-add NET_ADMIN` -- and committed `durable=survive-me` while the network was whole.

  Put the cluster through three failures and prove the committed entry survives each one. After each
  phase, capture event `survive` with field `ok=1` if `durable` still reads back as `survive-me` (and
  `ok=0` if it does not).

  1. Kill the current leader. Wait for a survivor to serve a write (a new leader exists). Read
     `durable` from a survivor and capture the survive event for this phase.
  2. Restart the killed node and wait until it has caught up and returns `durable`. (This heals the
     node loss before the next failure.)
  3. Partition the current leader into the minority with two `netsim partition` calls. Read `durable`
     from a majority node and capture the survive event.
  4. Heal with `netsim heal`, wait until the formerly isolated node returns `durable` again, read it,
     and capture the survive event.

  Three survive events with ok=1 are the proof. Capture them and let the checks assert the invariant.
hints:
  - "Reuse the leader-finding loop: a node leads when its own status's leader id equals its member id."
  - "After docker kill, `docker start <name>` brings the same node back with its data; wait-for it to return survive-me before moving on."
  - "Isolate the leader with `netsim partition <leader> <peerA>` and `netsim partition <leader> <peerB>`; read durable from a peer, which is on the majority side."
  - "`cap survive ok=1` after each successful read; `assert-evidence survive --where ok=1 --min 3` checks all three phases held."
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
  docker exec n1 etcdctl put durable survive-me >/dev/null
checks:
  - name: "the committed entry survived all three phases"
    run: assert-evidence survive --where ok=1 --min 3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "no phase ever lost the entry"
    run: assert-evidence survive --where ok=0 --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the entry is readable on the cluster now"
    run: docker exec n2 etcdctl --command-timeout=5s get durable --print-value-only
    expect: survive-me
    within: 45
solution: |
  leader_among() { for n in "$@"; do s=$(docker exec "$n" etcdctl --command-timeout=3s -w json endpoint status 2>/dev/null) || continue; lid=$(echo "$s" | grep -oE '"leader":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); mid=$(echo "$s" | grep -oE '"member_id":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); [ -n "$lid" ] && [ "$lid" = "$mid" ] && { echo "$n"; return 0; }; done; return 1; }
  reads_it() { [ "$(docker exec "$1" etcdctl --command-timeout=3s get durable --print-value-only 2>/dev/null)" = "survive-me" ]; }
  # Phase 1: kill the leader
  L=$(leader_among n1 n2 n3)
  docker kill "$L" >/dev/null
  S=$(for n in n1 n2 n3; do [ "$n" != "$L" ] && echo "$n" && break; done)
  wait-for --timeout 60 -- docker exec "$S" etcdctl --command-timeout=3s put probe up
  reads_it "$S" && cap survive ok=1 || cap survive ok=0
  # Phase 2: restart the dead node and let it catch up
  docker start "$L" >/dev/null
  wait-for --timeout 60 -- docker exec "$L" sh -c 'etcdctl --command-timeout=3s get durable --print-value-only | grep -q survive-me'
  # Phase 3: partition the current leader into the minority
  NL=$(leader_among n1 n2 n3)
  set -- $(for n in n1 n2 n3; do [ "$n" != "$NL" ] && printf '%s ' "$n"; done)
  A=$1; B=$2
  netsim partition "$NL" "$A"
  netsim partition "$NL" "$B"
  wait-for --timeout 60 -- docker exec "$A" etcdctl --command-timeout=3s get durable --print-value-only
  reads_it "$A" && cap survive ok=1 || cap survive ok=0
  # Phase 4: heal and read from the formerly isolated node
  netsim heal
  wait-for --timeout 30 -- docker exec "$NL" sh -c 'etcdctl --command-timeout=3s get durable --print-value-only | grep -q survive-me'
  reads_it "$NL" && cap survive ok=1 || cap survive ok=0
```

That is the guarantee stated plainly and then earned under fire. A committed entry rides out a killed
leader, a restarted node, a partition and a heal, because the majority that committed it and the
majority that elects every later leader cannot help but overlap, and the election restriction turns
that overlap into a promise. This is the end of the Raft you built -- from leader election in one
process to a cluster that keeps your data through the worst the network can do. The next module hands
the same job to a production consensus store, etcd and ZooKeeper, for the coordination you should use
rather than build.

```quiz
id: ces-committed-only
question: "The isolated old leader accepted a write that never reached a majority, and after healing that write is gone, while durable=survive-me remains. Is losing the first write a bug?"
options:
  - text: "No -- that write was never committed (never on a majority), so Raft made no promise about it; the guarantee is only that committed entries survive, and durable was committed"
    correct: true
  - text: "Yes -- any write a leader accepted must be preserved"
    correct: false
  - text: "Yes -- Raft should have merged both writes on heal"
    correct: false
  - text: "No -- because the write was committed but simply overwritten by a newer one"
    correct: false
explain: "Raft's durability promise is scoped precisely to committed entries -- those replicated to a majority and acknowledged to the client. A write an isolated leader appended to its own log but could not get a majority to accept was never committed, so discarding it on heal is correct, not a loss. durable was committed on a majority while the cluster was whole, so it is covered and survives. Confusing an accepted write with a committed one is the mistake that makes people think Raft lost data when it did exactly what it promised."
```

```quiz
id: ces-overlap
question: "What guarantees that a newly elected leader already holds every committed entry?"
options:
  - text: "A commit needs a majority and an election needs a majority, and any two majorities of the same node set overlap, so at least one voter holds the entry; the election restriction stops a node without it from winning"
    correct: true
  - text: "The new leader downloads all committed entries from a central registry before taking over"
    correct: false
  - text: "Committed entries are broadcast to every node instantly, so all nodes always have them"
    correct: false
  - text: "The old leader hands its log to the new leader as part of stepping down"
    correct: false
explain: "The argument is pure counting. A committed entry is on a majority; a winning candidate collected votes from a majority; two majorities of the same set must share at least one member, so some voter in the election already has the entry. Raft's election restriction makes that decisive: a node will not vote for a candidate whose log is less up-to-date than its own, so a candidate missing a committed entry cannot get that voter's vote and cannot reach a majority. There is no central registry and no handoff from the old leader -- which is essential, because the old leader may be dead."
```

```quiz
id: ces-why-phases
question: "Why does the task capture durable's presence after each phase and assert survive ok=1 at least three times, instead of reading it once at the end?"
options:
  - text: "A single final read could pass by luck on a node that happened to have it; capturing survival at each failure and asserting all phases held proves the entry was never lost at any step, which is the actual invariant"
    correct: true
  - text: "assert-evidence can only count to three, so three reads are required"
    correct: false
  - text: "Each phase writes durable again, so the reads are really testing three different entries"
    correct: false
  - text: "A single read is impossible while any node is restarting"
    correct: false
explain: "The guarantee is that the committed entry survives every failure, not merely that it exists once the system is calm again. One read at the end cannot distinguish an entry that was present throughout from one that vanished mid-gauntlet and was rewritten, and it could read a node that happens to hold it by chance. Capturing the entry's presence immediately after the kill, after the partition, and after the heal, then asserting every captured phase read ok=1, turns the module's promise into evidence that holds across all three failures rather than at one convenient moment."
```
