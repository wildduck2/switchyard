---
id: surviving-a-leader-kill
title: "Surviving a leader kill"
summary: "This is the moment the whole store was built for: the leader -- the one node every write flows through -- dies with writes in flight, and the client must never lose a value it was told was committed, never see two contradictory answers, and be able to write again within seconds. You kill the leader mid-write and prove three things on captured evidence: an acknowledged write survives the death, a new leader is elected for a strictly higher term, and the store serves reads and writes again. The safety rests on two rules you implemented in your Raft -- a committed entry is on a majority, and a new leader's log must already contain every committed entry -- and this lesson is where they finally earn their keep."
minutes: 34
objectives:
  - "Argue from the majority-commit and election-restriction rules why a committed write cannot be lost when the leader dies"
  - "Kill the leader while writes are in flight and show the cluster elects a new leader for a strictly higher term"
  - "Prove an acknowledged write survives the kill and is the unique, consistent answer every survivor returns"
  - "Show the store is available again -- it accepts new reads and writes through the new leader"
  - "Capture the committed value, the term change and the recovery as evidence and assert the invariants, not the live failover"
sources:
  - title: "In Search of an Understandable Consensus Algorithm (Extended Version) -- Ongaro & Ousterhout (Section 5.4: Safety)"
    url: https://raft.github.io/raft.pdf
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Chapter 10)"
    url: https://dataintensive.net/
resources:
  - title: "etcd documentation -- fault tolerance and recovery"
    url: https://etcd.io/docs/
    kind: docs
    note: "endpoint status reports the raft term that climbs at each election, and endpoint health tells you when the cluster can serve again after a failover."
---

Everything so far has been preparation for this one event. A replicated key-value store earns its name
only when the node that owns the writes -- the leader -- can die, abruptly and without warning, and the
client barely notices. On a single machine there is no such thing: the process that holds your data is
the process that crashed, and the data is gone until something restarts it. Your store treats the
leader's death as routine, because the data was never only on the leader. This lesson kills the leader
while writes are in flight and checks the three promises that define the store: no committed write is
lost, no two readers disagree, and writing resumes on its own.

## Why a committed write cannot die with the leader

The argument is short and it is entirely built from rules you already implemented, so it is worth
stating precisely. A write is **committed** only once a majority of nodes have it in their log -- that is
the commit rule from your log-replication lesson. A new leader can be elected only with the votes of a
majority -- that is the election rule. Any two majorities of the same cluster overlap in at least one
node, because two sets each larger than half the whole must share a member. So at least one voter in the
election that produced the new leader is a node that already held the committed entry.

That alone is not quite enough, which is why your Raft had one more rule: the **election restriction**.
A node will not vote for a candidate whose log is less up to date than its own. So the node that holds
the committed entry will refuse to vote for any candidate that lacks it, and a candidate cannot win a
majority without that node's vote. The new leader therefore necessarily has every committed entry in its
own log. The leader died; the entry did not, because committing it put it in enough places, and the
election rules guarantee the survivor in charge is one of those places.

```mermaid
flowchart TB
  W["client write committed:<br/>on a majority (2 of 3)"] --> K["leader dies"]
  K --> E["election: a candidate needs<br/>a majority of votes (2 of 3)"]
  E --> I["the two majorities overlap:<br/>at least one voter has the entry"]
  I --> R["election restriction: that voter<br/>refuses a candidate missing the entry"]
  R --> N["new leader's log already<br/>contains the committed entry"]
  N --> S["the acknowledged write survives"]
```

The flip side is the honest limit. A write that was **not** yet committed when the leader died -- still
on its way to a majority -- may survive or may vanish, and the client, which never received an
acknowledgement for it, does not know which. That is correct behaviour: the client retries, and if the
writes carry idempotency keys (the subject of an earlier part), the retry is safe. The guarantee is
precise: an *acknowledged* write is never lost. An unacknowledged one is a coin the client must flip
again. Mistaking the second for a bug is the most common misreading of this whole mechanism.

```mermaid
stateDiagram-v2
  [*] --> Serving
  Serving --> LeaderDead: docker kill the leader
  LeaderDead --> Electing: survivors miss heartbeats, time out
  Electing --> Electing: split vote, bump term, retry
  Electing --> Serving: a survivor wins a majority\n(new leader, higher term)
  note right of Serving: committed entries intact throughout
```

## Kill it mid-write

Bring up the cluster with the node image from the earlier lessons, then write a value and read back the
acknowledgement -- that round trip returning `OK` is the cluster telling you the write is committed on a
majority.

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
wait-for --timeout 90 -- docker exec n1 etcdctl endpoint health
```

Record the committed value and the current term, then find the leader:

```console runnable
$ docker exec n1 etcdctl put account 100
OK
$ docker exec n1 etcdctl endpoint status --cluster -w table
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
|    ENDPOINT    |        ID        | VERSION | DB SIZE | IS LEADER | IS LEARNER | RAFT TERM | RAFT INDEX | RAFT APPLIED INDEX | ERRORS |
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
| http://n1:2379 |  eba8d433362de86 |  3.5.17 |   20 kB |     false |      false |         2 |         10 |                 10 |        |
| http://n3:2379 | 45a9ebf63f061353 |  3.5.17 |   20 kB |      true |      false |         2 |         10 |                 10 |        |
| http://n2:2379 | af92a28c2c7ebd3d |  3.5.17 |   20 kB |     false |      false |         2 |         10 |                 10 |        |
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
$ L=$(for n in n1 n2 n3; do s=$(docker exec "$n" etcdctl -w json endpoint status 2>/dev/null); lid=$(echo "$s" | grep -oE '"leader":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); mid=$(echo "$s" | grep -oE '"member_id":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); [ "$lid" = "$mid" ] && echo "$n"; done)
$ echo "leader is $L"
leader is n3
```

Now the mid-write kill. Fire a stream of writes at the leader in the background so the kill lands while
entries are genuinely in flight, and `docker kill` the leader -- SIGKILL, no clean shutdown, the abrupt
loss Raft is built for:

```console runnable
$ ( for i in $(seq 1 500); do docker exec "$L" etcdctl --command-timeout=2s put counter "$i" >/dev/null 2>&1 || break; done ) &
[1] 24698
$ docker kill "$L"
n3
[1]+  Done                       ( for i in $(seq 1 500);
do
    docker exec "$L" etcdctl --command-timeout=2s put counter "$i" > /dev/null 2>&1 || break;
done )
```

Do not sleep and hope the election finished; **wait for** a survivor to accept a write, which only
succeeds once a new leader exists and can commit:

```console runnable
$ S=$(for n in n1 n2 n3; do [ "$n" != "$L" ] && echo "$n" && break; done)
$ wait-for --timeout 60 -- docker exec "$S" etcdctl --command-timeout=3s put probe up
```

## Read the three promises

First, the committed write survived. Read `account` linearizably from a survivor -- the strong read from
the last lesson, so the answer reflects the true committed state after the failover -- and it is still
`100`:

```console runnable
$ docker exec "$S" etcdctl --command-timeout=3s get account --print-value-only
100
```

Second, a real election happened: the term after is strictly higher than the term you recorded before,
and the new leader is one of the survivors, never the node you killed:

```console runnable
$ docker exec "$S" etcdctl endpoint status --cluster -w table
{"level":"warn","ts":"2026-11-14T09:39:52.990418Z","logger":"etcd-client","caller":"v3@v3.5.17/retry_interceptor.go:63","msg":"retrying of unary invoker failed","target":"etcd-endpoints://0x4000102000/127.0.0.1:2379","attempt":0,"error":"rpc error: code = DeadlineExceeded desc = latest balancer error: last connection error: connection error: desc = \"transport: Error while dialing: dial tcp: lookup n3 on 127.0.0.11:53: no such host\""}
Failed to get the status of endpoint http://n3:2379 (context deadline exceeded)
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
|    ENDPOINT    |        ID        | VERSION | DB SIZE | IS LEADER | IS LEARNER | RAFT TERM | RAFT INDEX | RAFT APPLIED INDEX | ERRORS |
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
| http://n1:2379 |  eba8d433362de86 |  3.5.17 |   20 kB |      true |      false |         3 |         17 |                 17 |        |
| http://n2:2379 | af92a28c2c7ebd3d |  3.5.17 |   20 kB |     false |      false |         3 |         17 |                 17 |        |
+----------------+------------------+---------+---------+-----------+------------+-----------+------------+--------------------+--------+
```

Third, the store is available: the new leader takes a fresh write and serves it back. The `put probe up`
in the wait-for already proved it accepts writes; confirm a read-write round trip on the real key:

```console runnable
$ docker exec "$S" etcdctl --command-timeout=3s put account 150
OK
$ docker exec "$S" etcdctl --command-timeout=3s get account --print-value-only
150
```

And every survivor agrees -- there is one answer, not two, which is the consistency promise holding
across the failover:

```console runnable
$ for n in n1 n2 n3; do [ "$n" != "$L" ] && echo "$n: $(docker exec $n etcdctl --command-timeout=3s get account --consistency=s --print-value-only 2>/dev/null)"; done
n1: 150
n2: 150
```

```console runnable
$ docker rm -f n1 n2 n3
n1
n2
n3
$ docker network rm kvraft
kvraft
```

## Assert on the capture, not on the failover

The election is over in about a second, and whether a given check runs before or after it finishes is a
race. So you capture the durable facts -- the committed value before the kill, the term before and after,
that a survivor leads, that the store serves again -- and assert the invariants over them. The record is
stable even though the event that produced it was not. This is the same discipline as every chaos lab in
the course, and here it protects the single most important claim the store makes: an acknowledged write
is still there, and still the only answer, after the node that took it has died.

```quiz
id: slk-why-survive
question: "Why is an acknowledged (committed) write guaranteed to survive the leader's death, even though every write went through that one leader?"
options:
  - text: "Committing put the entry on a majority, and a new leader needs a majority of votes; the two majorities overlap in a node that has the entry, and the election restriction stops any candidate without it from winning, so the new leader already holds it"
    correct: true
  - text: "The leader flushed the entry to a shared disk before acknowledging, and the new leader reads it from there"
    correct: false
  - text: "The client keeps a copy and re-sends it to the new leader automatically"
    correct: false
  - text: "etcd replicates acknowledged writes to a backup cluster that survives the kill"
    correct: false
explain: "The durability is purely a consequence of the two Raft rules. A write is acknowledged only once a majority holds it, and a leader is elected only by a majority, and any two majorities of the same set share at least one member -- so some voter in the winning election already had the entry. The election restriction then forbids that voter from supporting a candidate whose log lacks the entry, so the winner necessarily has it. No shared disk, no client-held copy, no backup cluster is involved; overlap plus the restriction is the whole proof, and it is exactly what you implemented."
```

```quiz
id: slk-term-bump
question: "After the kill you assert that the raft term is strictly higher than before, rather than that a specific node is now leader. Why?"
options:
  - text: "A strictly higher term is the fingerprint of a real election won by a majority -- the event that actually protects committed data -- while which survivor wins is a timer race that differs run to run"
    correct: true
  - text: "The term is a wall-clock value, so a higher term just records that time passed during the kill"
    correct: false
  - text: "The term counts writes, so it rises because of the counter loop, not because of an election"
    correct: false
  - text: "Asserting a specific leader is fine; the term check is redundant"
    correct: false
explain: "A term increments only when a candidate starts an election and it wins only with a majority, so a strictly higher term proves a genuine failover rather than the old leader pausing and resuming. Which of the two survivors wins depends on whose randomized election timer fires first, an accident of the run, so asserting a particular node would grade a value and flake. The term is a logical leadership clock, not wall-clock time and not a write counter. The stable invariant is: the term climbed, and the new leader is some survivor."
```

```quiz
id: slk-unacked
question: "During the kill, a write was in flight that the client never got an acknowledgement for. After failover the key is missing. Is that a bug?"
options:
  - text: "No: only acknowledged (committed) writes are guaranteed to survive; an unacknowledged write may or may not have committed, and the client must retry -- ideally with an idempotency key so the retry is safe"
    correct: true
  - text: "Yes: every write sent to the leader must survive a failover, acknowledged or not"
    correct: false
  - text: "Yes: the store should have blocked the kill until all in-flight writes committed"
    correct: false
  - text: "No, but only because etcd silently re-sends in-flight writes to the new leader"
    correct: false
explain: "The guarantee is defined against the acknowledgement. Once the client is told OK, the write was committed on a majority and will survive, as the overlap argument shows. A write still in flight when the leader died was not yet acknowledged, so it may have reached a majority or may not have -- and the client, having no OK, knows it must retry. That is correct, not a defect: demanding that unacknowledged writes also survive would require the client to have been lied to about what committed. Idempotency keys make the retry safe against the case where the write actually did commit before the crash."
```

```mistakes
- mistake: "Expecting an in-flight, unacknowledged write to survive a leader kill the same way a committed one does"
  fix: "Only acknowledged writes are durable. An unacknowledged write may or may not have committed before the crash, so the client must retry. Attach an idempotency key so a retry of a write that actually did commit does not apply it twice. Treat the ambiguity as designed, not as a loss."
- mistake: "Detecting the failover by watching the leader's name change instead of the term"
  fix: "A paused leader can return in the same term without any real failover, and a name change in a controlled test is cosmetic. A strictly higher term is the only sign that a majority elected a new leader, which is the event that protects committed data. Assert the term climbed."
- mistake: "Reading the surviving value with a stale local read and concluding the write was lost"
  fix: "A survivor that is briefly behind on applying can return a stale local value right after failover. Read the committed key linearizably so the answer reflects the true post-failover state before you conclude anything about survival. A missing value from a serializable read may just be apply lag, not loss."
- mistake: "Sleeping a fixed few seconds after the kill and then checking, instead of waiting for readiness"
  fix: "Election timeouts are randomized, so the time from kill to a working new leader varies. A fixed sleep either races the election and flakes or pays the worst case every run. wait-for a survivor accepting a write, which is true exactly when a new leader can commit, and give up loudly if it never happens."
```

## Practice

```task
id: xslk-committed-survives
title: "Kill the leader mid-write and prove the store held"
goal: |
  The setup has built the `kvraft-node` image and brought up a healthy three-node cluster -- `n1`, `n2`,
  `n3` on the network `kvraft`, each with `--cap-add NET_ADMIN`. It has truncated `/tmp/evidence.jsonl`.

  Commit a write, kill the leader while writes are in flight, and prove the store survived.

  1. Through any node, write `account 100` and confirm the `OK` -- that is the committed, acknowledged
     value. Capture event `committed` with field `v=100`.
  2. Read the current raft term from any node and capture it as event `before` with field
     `term=<number>`.
  3. Find the leader. Start a background loop writing `counter 1..500` to it so entries are in flight,
     then `docker kill` the leader.
  4. Wait until a survivor accepts a write again -- that only works once a new leader exists.
  5. Read `account` linearizably from a survivor. Capture event `survived` with field `v=<value>` (it
     must be 100).
  6. Read the term from a survivor; capture event `elected` with `bumped=1` if it is strictly greater
     than the term you recorded before (`bumped=0` otherwise).
  7. Write `account 150` through a survivor and read it back linearizably; capture event `available`
     with `ok=1` if the round trip returns 150 (`ok=0` otherwise).

  The failover is transient, so capture the durable facts and let the checks assert the invariants.
hints:
  - "Read the term: `docker exec <node> etcdctl -w json endpoint status | grep -oE '\"raft_?[Tt]erm\":\"?[0-9]+' | head -1 | grep -oE '[0-9]+'`."
  - "Find the leader by comparing its own leader id to its member id in `etcdctl -w json endpoint status`."
  - "In-flight writes then kill: `( for i in $(seq 1 500); do docker exec \"$L\" etcdctl --command-timeout=2s put counter \"$i\" >/dev/null 2>&1 || break; done ) &` then `docker kill \"$L\"`."
  - "After the kill, `wait-for --timeout 60 -- docker exec <survivor> etcdctl --command-timeout=3s put probe up` blocks until a new leader can commit."
  - "Read the survived value linearizably (default): `docker exec <survivor> etcdctl --command-timeout=3s get account --print-value-only`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f n1 n2 n3 >/dev/null 2>&1 || true
  docker network rm kvraft >/dev/null 2>&1 || true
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
  wait-for --timeout 90 -- docker exec n1 etcdctl endpoint health
checks:
  - name: "the committed value was recorded before the kill"
    run: assert-evidence committed --where v=100 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the acknowledged write survived the leader's death"
    run: assert-evidence survived --where v=100 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "a new leader was elected for a higher term"
    run: assert-evidence elected --where bumped=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the store is available again for reads and writes"
    run: assert-evidence available --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the surviving cluster really holds the latest value now"
    run: docker exec n2 etcdctl --command-timeout=5s get account --print-value-only >/dev/null 2>&1; docker exec n3 etcdctl --command-timeout=5s get account --print-value-only
    expect: "150"
    within: 40
solution: |
  term_of() { docker exec "$1" etcdctl --command-timeout=3s -w json endpoint status 2>/dev/null | grep -oE '"raft_?[Tt]erm":"?[0-9]+' | head -1 | grep -oE '[0-9]+'; }
  leader_of() { for n in n1 n2 n3; do s=$(docker exec "$n" etcdctl --command-timeout=3s -w json endpoint status 2>/dev/null) || continue; lid=$(echo "$s" | grep -oE '"leader":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); mid=$(echo "$s" | grep -oE '"member_id":"?[0-9]+' | head -1 | grep -oE '[0-9]+'); [ -n "$lid" ] && [ "$lid" = "$mid" ] && { echo "$n"; return; }; done; }
  docker exec n1 etcdctl put account 100 >/dev/null
  cap committed v=100
  before=$(term_of n1)
  cap before term="$before"
  L=$(leader_of)
  ( for i in $(seq 1 500); do docker exec "$L" etcdctl --command-timeout=2s put counter "$i" >/dev/null 2>&1 || break; done ) &
  docker kill "$L" >/dev/null
  S=$(for n in n1 n2 n3; do [ "$n" != "$L" ] && echo "$n" && break; done)
  wait-for --timeout 60 -- docker exec "$S" etcdctl --command-timeout=3s put probe up
  sv=$(docker exec "$S" etcdctl --command-timeout=3s get account --print-value-only 2>/dev/null)
  cap survived v="$sv"
  after=$(term_of "$S")
  [ -n "$after" ] && [ -n "$before" ] && [ "$after" -gt "$before" ] && cap elected bumped=1 || cap elected bumped=0
  docker exec "$S" etcdctl --command-timeout=3s put account 150 >/dev/null
  rv=$(docker exec "$S" etcdctl --command-timeout=3s get account --print-value-only 2>/dev/null)
  [ "$rv" = "150" ] && cap available ok=1 || cap available ok=0
```

The leader died with writes in flight and the store did exactly what it promised: the value you were told
was committed was still there and still the only answer, a survivor won a fresh election for a higher
term, and writes resumed within a second or two -- all without a client doing anything but retrying. That
is the capstone. You built a Raft from terms and votes and a commit index, you put a key-value state
machine behind its log, you served reads strong enough to see the store as one copy, and you killed the
node every write depends on and lost nothing. The design that started as a single box with a binary
failure model is now a cluster that treats the death of its most important node as a Tuesday.
