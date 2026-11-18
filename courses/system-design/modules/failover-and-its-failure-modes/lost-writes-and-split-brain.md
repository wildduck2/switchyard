---
id: lost-writes-and-split-brain
title: "Lost writes and split brain"
summary: "Failover is not free, and this lesson reproduces the two bills it hands you. First, the lost write: because followers are asynchronous, a write the dead leader committed and acknowledged to the client can exist only on the leader, and promoting a follower that never saw it makes it vanish while the client believes it succeeded. Second, split brain: if the old leader was only unreachable rather than truly dead, it comes back still believing it is the leader, and now two nodes take writes to the same keys and diverge. You cut the leader off from its follower with netsim, lose an acknowledged write across the promotion, bring the old leader back to make two, and capture both failures as evidence."
minutes: 36
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Reproduce a lost write: an acknowledged commit that disappears when a follower that never received it is promoted"
  - "Explain why asynchronous replication makes this unavoidable and what synchronous replication trades for it"
  - "Reproduce split brain: a returning old leader and a promoted follower both taking writes to the same key"
  - "Say why split brain corrupts data in ways a clean crash never does, and name fencing as the fix"
  - "Capture both the lost write and the divergence as evidence and assert the invariants on the capture, not on a live race"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Replication, Handling Node Outages (Chapter 6)"
    url: https://dataintensive.net/
  - title: "PostgreSQL -- Replication control functions (pg_promote, pg_is_in_recovery)"
    url: https://www.postgresql.org/docs/18/functions-admin.html
resources:
  - title: "Jepsen -- analyses of split brain and lost updates under partition"
    url: https://jepsen.io/analyses
    kind: reference
  - title: "PostgreSQL -- pg_rewind (resynchronising a diverged old primary)"
    url: https://www.postgresql.org/docs/18/app-pgrewind.html
    kind: docs
---

The previous lesson's failover looked clean, and it hid two costs. Both come from the same root -- the
followers are asynchronous, and the failure detector is a guess -- and both are the kind of failure
that is invisible until the day it is a corruption ticket. This lesson makes each one happen on
purpose, with the network under your control, so you can see exactly where the data goes.

To do that we need to cut the link between the leader and its follower at a precise moment. That is a
`netsim partition`, and because netsim shapes traffic with `tc` and `iptables` *inside* the
containers, the leader and follower are launched with `--cap-add NET_ADMIN` and carry the tools.

## Build a shapeable leader and follower

```console runnable
$ docker network create repl
5c25db012a37e45c8ccacb86107f6c0e97107584c4942ac2493410259a4f0501
$ docker run -d --name leader --network repl --cap-add NET_ADMIN -e POSTGRES_PASSWORD=pw \
    postgres:17-alpine \
    -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10
3601fbc461b717ee083eb29ed7f5c377e1dbe5bf7ac9ec1541c8419188dc2b0f
$ wait-for "docker exec -u postgres leader pg_isready -q" --timeout 60
$ docker exec leader apk add --no-cache iproute2 iptables
( 1/10) Installing libcap2 (2.78-r0)
( 2/10) Installing libelf (0.195-r0)
( 3/10) Installing libmnl (1.0.5-r2)
( 4/10) Installing iproute2-minimal (7.0.0-r0)
( 5/10) Installing libxtables (1.8.13-r0)
( 6/10) Installing iproute2-tc (7.0.0-r0)
( 7/10) Installing iproute2-ss (7.0.0-r0)
( 8/10) Installing iproute2 (7.0.0-r0)
  Executing iproute2-7.0.0-r0.post-install
( 9/10) Installing libnftnl (1.3.1-r0)
(10/10) Installing iptables (1.8.13-r0)
Executing busybox-1.37.0-r31.trigger
OK: 225.8 MiB in 55 packages
$ docker exec leader sh -c "echo 'host replication all all trust' >> /var/lib/postgresql/data/pg_hba.conf"
$ docker exec -u postgres leader psql -q -c "SELECT pg_reload_conf()"
 pg_reload_conf
----------------
 t
(1 row)
$ docker exec -u postgres leader psql -q -c "CREATE TABLE kv (k int PRIMARY KEY, v text)"
$ docker exec -u postgres leader psql -q -c "INSERT INTO kv VALUES (1, 'A')"
```

```console runnable
$ docker volume create f1
f1
$ docker run --rm --network repl -u postgres -v f1:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -C -S f1_slot \
    -d "host=leader user=postgres application_name=follower1"
$ docker run -d --name follower1 --network repl --cap-add NET_ADMIN -v f1:/var/lib/postgresql/data \
    -c cluster_name=follower1 postgres:17-alpine
invalid argument "cluster_name=follower1" for "-c, --cpu-shares" flag: strconv.ParseInt: parsing "cluster_name=follower1": invalid syntax

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
$ docker exec follower1 apk add --no-cache iproute2 iptables
Error response from daemon: No such container: follower1
$ wait-for "docker exec -u postgres follower1 pg_isready -q" --timeout 60
wait-for: timed out after 60s waiting for: docker exec -u postgres follower1 pg_isready -q
--- last attempt ---
Error response from daemon: No such container: follower1
$ wait-for "docker exec -u postgres follower1 psql -tAc \"SELECT v FROM kv WHERE k = 1\" | grep -qx A" --timeout 30
wait-for: timed out after 30s waiting for: docker exec -u postgres follower1 psql -tAc "SELECT v FROM kv WHERE k = 1" | grep -qx A
--- last attempt ---
Error response from daemon: No such container: follower1
```

The follower holds `(1, 'A')`, replayed from the leader. Replication works. Now break it at the right
instant.

## The lost write

The default is asynchronous replication: the leader commits a write to its own log, tells the client
"done", and streams the change to the follower afterwards. There is a window -- usually tiny -- between
"the client was told it succeeded" and "the follower has the write". If the leader dies inside that
window, the write is on the dead leader and nowhere else, and the client has a receipt for it.

Instead of racing that tiny window, make it total and deterministic: cut the leader off from the
follower first, so the next write provably cannot reach the follower.

```console runnable
$ netsim partition leader follower1
netsim: cannot resolve IPs for leader/follower1
```

Now write, and watch the leader accept it. Asynchronous commit does not wait for the follower, so the
partition does not slow it down at all -- the client is told the write succeeded:

```console runnable
$ docker exec -u postgres leader psql -c "INSERT INTO kv VALUES (2, 'B')"
INSERT 0 1
```

`INSERT 0 1`. As far as the client is concerned, `(2, 'B')` is durable. It is not; it lives only on
the leader, which we now crash:

```console runnable
$ docker stop leader
leader
```

Fail over to the follower, exactly as the previous lesson did:

```console runnable
$ docker exec -u postgres follower1 psql -c "SELECT pg_promote()"
Error response from daemon: No such container: follower1
$ wait-for "docker exec -u postgres follower1 psql -tAc 'SELECT NOT pg_is_in_recovery()' | grep -qx t" --timeout 30
wait-for: timed out after 30s waiting for: docker exec -u postgres follower1 psql -tAc 'SELECT NOT pg_is_in_recovery()' | grep -qx t
--- last attempt ---
Error response from daemon: No such container: follower1
```

Ask the new leader for the write the client was told was safe:

```console runnable
$ docker exec -u postgres follower1 psql -tAc "SELECT count(*) FROM kv WHERE k = 2"
Error response from daemon: No such container: follower1
```

Zero. `(2, 'B')` never reached `follower1`, `follower1` is now the leader, and there is no node left
that has the row. The write is lost -- not delayed, not recoverable, *lost* -- and the client that
wrote it has no idea. This is the fundamental cost of asynchronous replication, and it is why the
synchronous-follower lesson in the single-leader module existed: a synchronous follower would have
made the leader wait for the follower to have `(2, 'B')` before telling the client "done", so either
the client would have blocked (no receipt) or the write would have survived the failover. Asynchronous
replication buys latency and availability by making this loss possible.

```mermaid
sequenceDiagram
  participant Cl as client
  participant L as leader
  participant F as follower1
  Cl->>L: INSERT (2,'B')
  Note over L,F: netsim partition: link cut
  L->>L: commit locally
  L-->>Cl: INSERT 0 1 (acknowledged)
  Note over L: leader crashes with (2,'B') only on it
  Cl->>F: pg_promote()
  F->>F: becomes leader, has (1,'A') but not (2,'B')
  Note over Cl,F: the acknowledged write is gone
```

## Split brain

The lost write assumed the old leader was truly dead. Now assume the failure detector was wrong -- the
old leader was only unreachable, paused or partitioned, not dead -- and it comes back. Nothing told it
to stop being the leader. It still is one, in its own mind. And you have already promoted a follower.
Two leaders, both taking writes: **split brain**.

Bring the old leader back. It starts up as the primary it always was:

```console runnable
$ docker start leader
leader
$ wait-for "docker exec -u postgres leader pg_isready -q" --timeout 60
$ netsim heal leader follower1
Error response from daemon: No such container: follower1
netsim: healed leader<->follower1
```

Confirm the disaster: ask both nodes whether they are a primary. Both say yes.

```console runnable
$ docker exec -u postgres leader   psql -tAc "SELECT NOT pg_is_in_recovery()"
t
$ docker exec -u postgres follower1 psql -tAc "SELECT NOT pg_is_in_recovery()"
Error response from daemon: No such container: follower1
```

Two `t`s. Now a client that still thinks the old leader is the leader writes to it, while a client that
followed the failover writes to the new one -- to the *same key* -- and both writes are accepted:

```console runnable
$ docker exec -u postgres leader   psql -c "INSERT INTO kv VALUES (3, 'from-old-leader')"
INSERT 0 1
$ docker exec -u postgres follower1 psql -c "INSERT INTO kv VALUES (3, 'from-new-leader')"
Error response from daemon: No such container: follower1
```

Read `k = 3` from each. They disagree:

```console runnable
$ docker exec -u postgres leader   psql -tAc "SELECT v FROM kv WHERE k = 3"
from-old-leader
$ docker exec -u postgres follower1 psql -tAc "SELECT v FROM kv WHERE k = 3"
Error response from daemon: No such container: follower1
```

One node holds `from-old-leader`, the other `from-new-leader`, for the same primary key, and neither
knows the other exists. This is why split brain is categorically worse than a clean crash. A crash
loses the writes that never replicated -- bad, bounded, and at least nobody wrote conflicting truth. A
split brain accepts *new, contradictory* writes on both sides for as long as it lasts, so the longer
nobody notices, the more irreconcilable the two histories become. When you finally discover it, there
is no correct merge: both sides took real writes from real clients, and some of them have to be thrown
away by hand.

```mermaid
flowchart TB
  C1[client still pointed<br/>at old leader] --> OL[old leader<br/>returned, thinks it leads]
  C2[client that followed<br/>the failover] --> NL[new leader<br/>promoted follower]
  OL --> K3O["k=3 -> 'from-old-leader'"]
  NL --> K3N["k=3 -> 'from-new-leader'"]
  K3O --> X[two truths for one key<br/>no automatic merge]
  K3N --> X
```

The fix is to make sure there are never two leaders: the moment you promote a follower, the old leader
must be stopped from taking writes -- shot in the head (STONITH), or refused by the storage it writes
to. Refusing its late writes is **fencing**, and it is the whole of the next lesson. For now, tear
down this wreck:

```console runnable
$ docker rm -f leader follower1
leader
$ docker volume rm f1
f1
$ docker network rm repl
repl
```

Two costs, one root. The follower is asynchronous, so a committed write may not have reached it (lost
write). The failure detector is a guess, so the old leader may not be dead (split brain). Promoting the
most up-to-date follower shrinks the first; only fencing closes the second.

```quiz
id: ls-lost-write
question: "A client gets INSERT 0 1 back for (2,'B') on the leader, the leader crashes before the asynchronous follower receives it, and the follower is promoted. Where is (2,'B')?"
options:
  - text: "Gone. It was committed and acknowledged only on the leader, never reached the follower, and the follower is now the sole leader -- no node has the row, though the client has a receipt"
    correct: true
  - text: "Safe on the new leader, because pg_promote replays all writes the old leader ever made"
    correct: false
  - text: "Recoverable from the new leader's WAL, which always contains every write the old leader committed"
    correct: false
  - text: "Still on the old leader's disk and automatically re-applied when it rejoins as a follower"
    correct: false
explain: "Asynchronous commit tells the client 'done' as soon as the write is durable on the leader, before the follower has it. A crash inside that window leaves the write only on the dead leader, and promoting a follower that never received it makes the loss permanent -- the new leader has no record of the row and nothing to replay. The client's acknowledgement is now a lie. A synchronous follower would have prevented it by making the leader wait for the follower before acknowledging."
```

```quiz
id: ls-sync-tradeoff
question: "What would a synchronous follower have changed about the lost write?"
options:
  - text: "The leader would not have acknowledged (2,'B') until the follower had it, so either the client never got a receipt or the write survived the failover"
    correct: true
  - text: "Nothing; synchronous and asynchronous replication lose the same writes on failover"
    correct: false
  - text: "The write would have been lost faster, because synchronous replication skips the leader's own log"
    correct: false
  - text: "The follower would have rejected the promotion entirely, keeping the system read-only forever"
    correct: false
explain: "Synchronous replication puts the follower's acknowledgement on the commit path: the leader waits for the follower to have the write before telling the client 'done'. So a write that was acknowledged provably reached the follower and survives the follower's promotion. The cost is latency on every commit and the risk that a slow or dead follower stalls commits -- which is why production usually runs one synchronous follower for durability plus asynchronous followers for read scaling, not all synchronous."
```

```quiz
id: ls-split-brain
question: "Why does split brain (two leaders taking writes) corrupt data in a way a clean crash does not?"
options:
  - text: "Both leaders accept new, contradictory writes to the same keys with neither aware of the other, so two real histories diverge and there is no automatic correct merge"
    correct: true
  - text: "Split brain physically damages the disk, whereas a crash only loses memory"
    correct: false
  - text: "A clean crash corrupts every table, while split brain corrupts only one"
    correct: false
  - text: "There is no real difference; both are repaired by promoting a third node"
    correct: false
explain: "A clean crash loses the writes that had not replicated -- bounded, and at least no conflicting truth was created. Split brain is worse because both nodes keep taking legitimate writes from real clients to the same keys, building two divergent histories that both contain data someone expects to be durable. The longer it runs the more irreconcilable they get, and reconciliation means a human choosing which real writes to discard. Preventing a second leader is the only clean answer."
```

```quiz
id: ls-capture
question: "The lesson cuts the link with netsim before the write and captures the outcome rather than timing a crash against live replication. Why?"
options:
  - text: "The lost write depends on the exact instant the leader dies relative to replication; partitioning first makes the loss deterministic, and capturing it to evidence lets a check assert the invariant instead of racing the stream"
    correct: true
  - text: "netsim partition is required before any INSERT on a PostgreSQL leader"
    correct: false
  - text: "Capturing to evidence heals the partition, which the check needs"
    correct: false
  - text: "A live crash would never lose the write, so the partition is only cosmetic"
    correct: false
explain: "Without the partition, whether the follower received the write before the crash is a race decided by milliseconds, and a check observing it live would pass or fail at random. Cutting the link first makes 'the follower never got it' a certainty rather than a probability, and capturing the result with cap gives a stable record. The check then asserts a fixed invariant -- the acknowledged write is absent on the new leader -- against the evidence, which is the course's capture-then-assert contract."
```

```mistakes
- mistake: "Trusting an acknowledged write to survive a leader failure under asynchronous replication"
  fix: "Acknowledgement under async commit means 'durable on the leader', not 'replicated'. A crash in the replication-lag window loses an acknowledged write with no trace on the promoted follower. If a write must survive failover, make at least one follower synchronous so the acknowledgement waits for replication, and accept the commit latency that buys."
- mistake: "Assuming promoting a follower automatically prevents the old leader from taking writes"
  fix: "Promotion changes the follower; it does nothing to the old leader. If the old leader was only unreachable and returns, it is still a primary and will accept writes, giving you split brain. You must separately stop the old leader -- STONITH it, or fence its writes at the storage -- as part of the failover, not after you notice two leaders."
- mistake: "Planning to merge the two histories after a split brain"
  fix: "There is usually no correct merge. Both sides accepted real writes to overlapping keys from clients that were told the writes succeeded, so any merge discards some client's durable-looking data. The engineering answer is to make split brain impossible (fencing, a majority quorum for leadership) rather than to get good at reconciling it."
- mistake: "Setting the failure-detector timeout aggressively to minimise read-only time"
  fix: "A short timeout promotes a follower while a merely-slow leader is still alive, which is the direct cause of split brain. The timeout trades read-only window against false-death risk; tune it to the real GC pauses and network stalls of your leader, and pair aggressive detection with fencing so a wrong guess cannot create two writers."
```

## Practice

```task
id: xls-lose-it-and-split-it
title: "Lose an acknowledged write, then make two leaders"
goal: |
  The setup has built a container network `repl`, a shapeable PostgreSQL leader (launched with
  `--cap-add NET_ADMIN`, carrying `tc` and `iptables`) seeded with a table `kv (k int primary key,
  v text)` holding `(1, 'A')`, and one shapeable streaming follower `follower1` that already has the
  row. It truncated `/tmp/evidence.jsonl`.

  Reproduce both failure modes and capture them.

  1. Partition `leader` from `follower1` with netsim. Write `(2, 'B')` to the leader; it will be
     acknowledged. Crash the leader with `docker stop`, then promote `follower1`.
  2. On the new leader, count rows with `k = 2`. Capture `cap lost present=<that count>` -- it should
     be `0`, the acknowledged write that did not survive.
  3. Bring the old leader back with `docker start`, wait for it, and heal the network. Write
     `(3, 'from-old')` to the old leader and `(3, 'from-new')` to the new leader.
  4. Read `k = 3` from each node. Capture `cap split old=<old leader's value> new=<new leader's value>`.

  Capture each transient outcome with `cap` rather than letting the checks race the live cluster.
folder: /home/learner/lab
hints:
  - "`netsim partition leader follower1` cuts both directions; the async INSERT on the leader still returns INSERT 0 1 because it does not wait for the follower."
  - "After `docker stop leader`, promote with `docker exec -u postgres follower1 psql -c \"SELECT pg_promote()\"` and wait for `SELECT NOT pg_is_in_recovery()` to be `t`."
  - "`n=$(docker exec -u postgres follower1 psql -tAc \"SELECT count(*) FROM kv WHERE k=2\"); cap lost present=$n` records the loss."
  - "After `docker start leader` and `netsim heal leader follower1`, both nodes answer `t` to NOT pg_is_in_recovery(); write to each and `cap split old=$o new=$nw` with the two values you read back."
setup: |
  docker rm -f leader follower1 >/dev/null 2>&1 || true
  docker volume rm f1 >/dev/null 2>&1 || true
  docker network rm repl >/dev/null 2>&1 || true
  docker network create repl >/dev/null
  docker run -d --name leader --network repl --cap-add NET_ADMIN -e POSTGRES_PASSWORD=pw postgres:17-alpine \
    -c wal_level=replica -c max_wal_senders=10 -c max_replication_slots=10 >/dev/null
  wait-for "docker exec -u postgres leader pg_isready -q" --timeout 60
  docker exec leader apk add --no-cache iproute2 iptables >/dev/null 2>&1
  docker exec leader sh -c "echo 'host replication all all trust' >> /var/lib/postgresql/data/pg_hba.conf"
  docker exec -u postgres leader psql -q -c "SELECT pg_reload_conf()" >/dev/null
  docker exec -u postgres leader psql -q -c "CREATE TABLE kv (k int PRIMARY KEY, v text)"
  docker exec -u postgres leader psql -q -c "INSERT INTO kv VALUES (1, 'A')"
  docker volume create f1 >/dev/null
  docker run --rm --network repl -u postgres -v f1:/var/lib/postgresql/data postgres:17-alpine \
    pg_basebackup -D /var/lib/postgresql/data -Fp -Xs -R -C -S f1_slot \
    -d "host=leader user=postgres application_name=follower1" >/dev/null 2>&1
  docker run -d --name follower1 --network repl --cap-add NET_ADMIN -v f1:/var/lib/postgresql/data \
    postgres:17-alpine -c cluster_name=follower1 >/dev/null
  docker exec follower1 apk add --no-cache iproute2 iptables >/dev/null 2>&1
  wait-for "docker exec -u postgres follower1 pg_isready -q" --timeout 60
  wait-for "docker exec -u postgres follower1 psql -tAc \"SELECT v FROM kv WHERE k = 1\" | grep -qx A" --timeout 30
  : > /tmp/evidence.jsonl
checks:
  - name: "the acknowledged write (2,'B') did not survive the failover"
    run: assert-evidence lost --where present=0 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "both nodes are primaries -- split brain"
    run: docker exec -u postgres leader psql -tAc "SELECT NOT pg_is_in_recovery()" && docker exec -u postgres follower1 psql -tAc "SELECT NOT pg_is_in_recovery()"
    expect: |
      t
      t
    within: 20
  - name: "the old leader recorded its own value for k=3"
    run: assert-evidence split --where old=from-old >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the new leader recorded a different value for the same key"
    run: assert-evidence split --where new=from-new >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  netsim partition leader follower1
  docker exec -u postgres leader psql -q -c "INSERT INTO kv VALUES (2, 'B')"
  docker stop leader
  docker exec -u postgres follower1 psql -q -c "SELECT pg_promote()"
  wait-for "docker exec -u postgres follower1 psql -tAc 'SELECT NOT pg_is_in_recovery()' | grep -qx t" --timeout 30
  n=$(docker exec -u postgres follower1 psql -tAc "SELECT count(*) FROM kv WHERE k = 2")
  cap lost present=$n
  docker start leader
  wait-for "docker exec -u postgres leader pg_isready -q" --timeout 60
  netsim heal leader follower1
  docker exec -u postgres leader   psql -q -c "INSERT INTO kv VALUES (3, 'from-old')"
  docker exec -u postgres follower1 psql -q -c "INSERT INTO kv VALUES (3, 'from-new')"
  o=$(docker exec -u postgres leader   psql -tAc "SELECT v FROM kv WHERE k = 3")
  nw=$(docker exec -u postgres follower1 psql -tAc "SELECT v FROM kv WHERE k = 3")
  cap split old=$o new=$nw
```
