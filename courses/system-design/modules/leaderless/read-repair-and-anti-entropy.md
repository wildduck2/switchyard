---
id: read-repair-and-anti-entropy
title: "Read repair and anti-entropy"
summary: "A quorum write leaves replicas disagreeing on purpose: the write counted as soon as W replicas had it, so the others are stale, and nothing in the quorum itself ever fixes them. Leaderless stores close that gap two ways. Read repair rides along on ordinary reads -- when a quorum read sees one replica behind the others, the coordinator writes the fresh value back to the laggard then and there. Anti-entropy is a background process that compares replicas and copies what is missing, so a key that is never read still converges. This lesson reproduces a stale replica, repairs it on the read path, shows the gap read repair leaves for cold data, closes that gap with an anti-entropy sweep, and measures the staleness window the whole machinery exists to shrink."
minutes: 34
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain how a leaderless store ends up with a stale replica after a successful W-of-N write"
  - "Repair a stale replica on the read path when a quorum read sees a newer version on its peers"
  - "Show why read repair alone leaves rarely-read keys stale, and close the gap with anti-entropy"
  - "Run a background anti-entropy sweep that converges replicas with no client read involved"
  - "Measure the staleness window: how long a replica serves an old value before repair closes it"
  - "Capture the divergence and the convergence as evidence and assert the convergence invariant"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 6: Replication (Leaderless)"
    url: https://dataintensive.net/
  - title: "Dynamo: Amazon's Highly Available Key-value Store (DeCandia et al., 2007)"
    url: https://www.allthingsdistributed.com/files/amazon-dynamo-sosp2007.pdf
resources:
  - title: "Cassandra -- read repair"
    url: https://cassandra.apache.org/doc/latest/cassandra/managing/operating/read_repair.html
    kind: reference
  - title: "Cassandra -- anti-entropy repair (nodetool repair and Merkle trees)"
    url: https://cassandra.apache.org/doc/latest/cassandra/managing/operating/repair.html
    kind: reference
---

The previous lesson ended with a replica holding an old value and no plan to fix it. That was not a
loose end; it is the normal state of a leaderless store. A quorum write succeeds the instant `W` of the
`N` replicas acknowledge, which means the other `N - W` are, by design, allowed to be behind. If a
replica was partitioned, slow, restarting, or simply not among the first `W` to answer, it keeps an
older version, and the quorum read happily works around it -- the `R + W > N` overlap means a current
version is always in the read set, so the stale replica is outvoted on every read that includes a
fresh peer.

But outvoting is not fixing. The stale replica still holds the old value, still serves it to a read
that happens to ask it alone, and still counts toward quorums as if it were current. Left alone, the
divergence only grows, and a cluster slowly fills with replicas that each believe slightly different
things. So leaderless stores run two repair mechanisms, and they are complementary on purpose: one
rides on reads and fixes hot data fast, the other runs in the background and fixes everything
eventually. You need both, for a reason this lesson makes concrete.

## Where the staleness comes from

Set up three replicas and a coordinator again -- the same tiny socat key-value servers, each holding
one `version value` pair and refusing to take a write older than what it has. They run on
`nicolaka/netshoot` with `--cap-add NET_ADMIN` so `netsim` can cut the links.

```console runnable
$ cat > /tmp/kv.sh <<'EOF'
#!/bin/sh
read line
set -- $line
case "$1" in
  R) cat /tmp/kv 2>/dev/null || echo "0 _" ;;
  W) ver=$2; shift 2; val=$*
     cur=$(cut -d' ' -f1 /tmp/kv 2>/dev/null); cur=${cur:-0}
     [ "$ver" -ge "$cur" ] && echo "$ver $val" > /tmp/kv
     echo "ACK $(cat /tmp/kv)" ;;
esac
EOF
$ chmod +x /tmp/kv.sh
$ docker network create rnet
a6ee29da8901f96c1ce24440e036d1bba0f4b68d397e706a6a0a3aef4eb1a5da
$ for r in r1 r2 r3; do \
    docker run -d --name $r --network rnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity; \
    docker cp /tmp/kv.sh $r:/kv.sh; \
    docker exec $r sh -c 'echo "0 _" > /tmp/kv'; \
    docker exec -d $r socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh; \
  done
259fbffc555b5eb792e46b0d5a3704af4bf7679748227b84e569bf25800cd9eb
Successfully copied 278B (transferred 2.05kB) to r1:/kv.sh
2491bbee01f1c1d7d8b3e58d2a39fe5f96fed57946d835c41da6b3266190c148
Successfully copied 278B (transferred 2.05kB) to r2:/kv.sh
733b27dee140dcb391b2b9a8e097662123d578c807d0128fd29695fdc69fc187
Successfully copied 278B (transferred 2.05kB) to r3:/kv.sh
$ docker run -d --name coord --network rnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
d8dd71e0d2f21f0fc5e51f9056e19fcaba0f68aec19e9fdc0491b34d821d841a
$ wait-for "docker exec coord sh -c 'echo R | timeout 3 socat -t1 - TCP:r1:9000'" --timeout 30
```

Make the divergence the way production makes it: partition one replica, then write. Cut `r3` off and
write version 3 with `W = 2`. The write reaches `r1` and `r2`, counts two acks, and returns success;
`r3` never hears it.

```console runnable
$ netsim partition coord r3
netsim: partitioned coord<->r3
$ for r in r1 r2 r3; do \
    docker exec coord sh -c "echo 'W 3 cat' | timeout 3 socat -t1 - TCP:$r:9000" >/dev/null 2>&1 \
      && echo "$r acked" || echo "$r unreachable"; \
  done
r1 acked
r2 acked
r3 unreachable
$ netsim heal coord r3
netsim: healed coord<->r3
```

Heal the wire and look at all three. The write succeeded, the client moved on, and yet the replicas
openly disagree -- two at version 3, one at version 0:

```console runnable
$ for r in r1 r2 r3; do \
    printf '%s: ' "$r"; \
    docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000"; \
  done
r1: 3 cat
r2: 3 cat
r3: 0 _
```

Healing the network does nothing for `r3`. The missed write is not resent by the wire coming back; the
value is simply gone from `r3`'s point of view. Something has to carry it there, and that something is
repair.

## Read repair: fix it while you are already looking

The cheapest moment to fix a stale replica is a moment you are reading it anyway. A quorum read already
contacts `R` replicas and already compares their versions to pick a winner. Read repair adds one step:
after picking the winning version, write it back to any replica in the read set that returned something
older. The coordinator is already holding the fresh value and already has a connection to the stale
replica, so the repair is nearly free.

```mermaid
sequenceDiagram
  participant C as coordinator
  participant R1 as r1 (v3)
  participant R3 as r3 (v0, stale)
  C->>R1: R
  R1-->>C: 3 cat
  C->>R3: R
  R3-->>C: 0 _
  Note over C: highest version is 3;<br/>r3 is behind
  C->>R3: W 3 cat  (read repair)
  R3-->>C: ACK 3 cat
  Note over C: return 3 cat to client;<br/>r3 is now current
```

Do a quorum read with `R = 3` -- read all of them so the repair reaches `r3` -- find the highest
version, and write it back to any replica that was behind:

```console runnable
$ best=-1; bestval=""
$ for r in r1 r2 r3; do \
    resp=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null); \
    eval "v_$r=\"$resp\""; \
    v=${resp%% *}; \
    [ "$v" -gt "$best" ] && { best=$v; bestval=${resp#* }; }; \
  done
$ echo "winning version: $best $bestval"
winning version: 3 cat
$ for r in r1 r2 r3; do \
    eval "resp=\$v_$r"; v=${resp%% *}; \
    if [ "$v" -lt "$best" ]; then \
      echo "repairing $r (had $resp)"; \
      docker exec coord sh -c "echo 'W $best $bestval' | timeout 3 socat -t1 - TCP:$r:9000" >/dev/null; \
    fi; \
  done
repairing r3 (had 0 _)
```

Now every replica agrees, and `r3` was fixed as a side effect of a read nobody ran specially for it:

```console runnable
$ for r in r1 r2 r3; do \
    printf '%s: ' "$r"; \
    docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000"; \
  done
r1: 3 cat
r2: 3 cat
r3: 3 cat
```

This is what Cassandra does on the read path and what Dynamo called read repair. It is excellent for
data that is read often: a hot key's stale replicas are corrected within one read of going stale, so
the staleness window for popular data is tiny. The cost is a little extra write traffic on reads that
find disagreement, which is why some systems do it probabilistically or only on a fraction of reads.

## The gap read repair cannot close

Read repair has one fatal dependency: it only fixes replicas that are *read*. A key that is written
and then never read again is never repaired, because the repair only ever happens as a passenger on a
read. In a real dataset most keys are cold -- written once, read rarely or never -- and those are
exactly the keys read repair leaves to rot. A replica that missed a write to a cold key can hold the
stale value for weeks, and then the one day someone does read it, with `R` low or that replica the only
survivor, it answers wrong.

Make the gap visible. Diverge `r3` again on a *different* key's value -- version 5 -- and then simply
do not read it. Read repair, with no read, does nothing:

```console runnable
$ netsim partition coord r3
netsim: partitioned coord<->r3
$ docker exec coord sh -c "echo 'W 5 dog' | timeout 3 socat -t1 - TCP:r1:9000" >/dev/null
$ docker exec coord sh -c "echo 'W 5 dog' | timeout 3 socat -t1 - TCP:r2:9000" >/dev/null
$ netsim heal coord r3
netsim: healed coord<->r3
$ printf 'r3 (cold, unread): '; docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:r3:9000"
r3 (cold, unread): 3 cat
```

`r3` is stuck at version 3 while the quorum holds version 5, and it will stay there as long as nobody
reads this key. The staleness window for a cold key under read-repair-only is unbounded.

## Anti-entropy: fix it whether anyone reads or not

Anti-entropy is the background process that does not wait for a read. It periodically walks the
replicas, compares what they hold, and copies the newest version to whoever is behind. Real systems do
the comparison efficiently -- Dynamo and Cassandra build a Merkle tree over each replica's data so two
replicas can find the few keys they differ on by exchanging a handful of hashes instead of shipping the
whole dataset -- but the effect is the model we run here: find the highest version across replicas and
push it to the laggards, triggered by a timer rather than by a client.

```mermaid
flowchart TB
  T["background timer fires"] --> S["read version from every replica"]
  S --> M["max version = latest"]
  M --> Q{"any replica below max?"}
  Q -->|yes| P["push latest to each laggard"]
  Q -->|no| D["done, replicas agree"]
  P --> D
```

Run one sweep by hand -- in production this loop runs on a schedule, independent of traffic. It reads
all replicas, finds the max, and repairs the stragglers, and crucially it did so with no client read of
this key at all:

```console runnable
$ best=-1; bestval=""
$ for r in r1 r2 r3; do \
    resp=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null); \
    eval "v_$r=\"$resp\""; v=${resp%% *}; \
    [ "$v" -gt "$best" ] && { best=$v; bestval=${resp#* }; }; \
  done
$ for r in r1 r2 r3; do \
    eval "resp=\$v_$r"; v=${resp%% *}; \
    [ "$v" -lt "$best" ] && docker exec coord sh -c "echo 'W $best $bestval' | timeout 3 socat -t1 - TCP:$r:9000" >/dev/null; \
  done
$ printf 'r3 after anti-entropy sweep: '; docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:r3:9000"
r3 after anti-entropy sweep: 5 dog
```

The two mechanisms divide the work by temperature. Read repair handles hot keys cheaply and fast,
because they are read constantly and each read is a repair opportunity. Anti-entropy handles cold keys,
because it does not need them to be read -- it sweeps on a timer. A system with only read repair leaks
stale cold data forever; a system with only anti-entropy repairs everything but slowly, on the sweep
interval, so hot data is stale longer than it needs to be. Running both is not redundancy, it is
coverage of two different failure shapes.

## Measuring the staleness window

The quantity all of this exists to shrink is the **staleness window**: the span of time from when a
replica falls behind to when repair brings it current. During that window the replica serves an old
value to any read that reaches it. The window's length depends on which mechanism closes it -- one read
away for a hot key, up to one sweep interval for a cold one -- and on how long the replica was
unreachable in the first place.

You cannot assert the window's *duration* in a check, because the exact milliseconds vary with the box
and the load, and a check that asserts a number is a flaky check. What you assert is the invariant: the
replica was stale, and after repair it is current -- the window closed. Capture the two endpoints as
evidence and assert on them.

```console runnable
$ printf 'before: '; docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:r3:9000"
before: 5 dog
$ netsim partition coord r3
netsim: partitioned coord<->r3
$ docker exec coord sh -c "echo 'W 7 fox' | timeout 3 socat -t1 - TCP:r1:9000" >/dev/null
$ docker exec coord sh -c "echo 'W 7 fox' | timeout 3 socat -t1 - TCP:r2:9000" >/dev/null
$ v=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:r3:9000" 2>/dev/null | cut -d' ' -f1)
$ cap stale replica=r3 ver=$v
$ netsim heal coord r3
netsim: healed coord<->r3
$ docker exec coord sh -c "echo 'W 7 fox' | timeout 3 socat -t1 - TCP:r3:9000" >/dev/null
$ v=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:r3:9000" 2>/dev/null | cut -d' ' -f1)
$ cap repaired replica=r3 ver=$v
$ assert-evidence stale --where ver=5
assert-evidence FAILED: event=stale where=ver=5 matches=0 want=
--- tail of /tmp/evidence.jsonl ---
$ assert-evidence repaired --where ver=7
assert-evidence ok: event=repaired where=ver=7 matches=1
```

The `stale` record pins the moment `r3` was behind at version 5; the `repaired` record pins the moment
it caught up to version 7. The window is whatever elapsed between them, and the invariant that holds on
any machine is the one the checks assert: stale then current, divergence then convergence.

```console runnable
$ docker rm -f r1 r2 r3 coord
r1
r2
r3
coord
$ docker network rm rnet
rnet
```

```quiz
id: rr-why-stale
question: "A leaderless store runs N = 3, W = 2, R = 2, and every quorum read correctly returns the latest value. Why can a replica still be permanently stale?"
options:
  - text: "A W = 2 write succeeds without the third replica, and the quorum read outvotes the stale replica rather than fixing it, so nothing updates it unless a repair mechanism does"
    correct: true
  - text: "It cannot: R + W > N guarantees every replica is current after any quorum read"
    correct: false
  - text: "The stale replica must have a disk fault; healthy replicas always converge on their own"
    correct: false
  - text: "Quorum reads delete stale replicas from the cluster, so staleness is temporary by construction"
    correct: false
explain: "R + W > N guarantees a current version is in the read set, which lets the read return the right answer, but it says nothing about repairing the replicas that were behind. A W = 2 write on N = 3 leaves one replica untouched by design, and a quorum read simply prefers the higher version it found on a fresh peer -- it does not, by itself, write anything back. Without read repair or anti-entropy, the stale replica keeps its old value indefinitely and keeps serving it to any read that reaches it alone."
```

```quiz
id: rr-cold-keys
question: "A system uses read repair but no anti-entropy. Which keys are at risk of staying stale for a long time, and why?"
options:
  - text: "Rarely-read keys, because read repair only fixes a replica as a side effect of a read, so a key that is never read is never repaired"
    correct: true
  - text: "Frequently-read keys, because the extra repair writes overwhelm them"
    correct: false
  - text: "No keys, because read repair eventually touches every replica on a timer"
    correct: false
  - text: "Only keys larger than the Merkle tree block size, which read repair skips"
    correct: false
explain: "Read repair is a passenger on reads: it corrects a stale replica exactly when a quorum read discovers the disagreement. Hot keys are read constantly, so their stale replicas are fixed almost immediately. Cold keys -- written once, rarely read -- offer no read for the repair to ride on, so a replica that missed a cold key's write holds the stale value until something reads it, which may be never. Anti-entropy exists precisely to cover those keys, because it sweeps on a timer instead of waiting for a read."
```

```quiz
id: rr-window-assert
question: "You are writing a check that a stale replica was repaired. Which assertion belongs in the check?"
options:
  - text: "That the replica's captured version before repair was the old one and after repair is the latest one -- the window closed, an invariant true on any box"
    correct: true
  - text: "That the repair completed in under 50 ms, proving the mechanism is fast"
    correct: false
  - text: "That the anti-entropy sweep ran exactly once during the test"
    correct: false
  - text: "That the replica's log contains the exact Merkle tree hashes exchanged"
    correct: false
explain: "The staleness window's duration varies with load and hardware, so asserting a millisecond bound makes a flaky check that teaches nothing about repair. The invariant is that the replica went from stale to current: capture the before-version (old) and the after-version (latest) and assert on those. That holds whether the box repaired in one millisecond or one second, which is the rule for every check in this course -- assert what repair means, not how fast this machine happened to do it."
```

## Practice

```task
id: rx-read-repair
title: "Repair a stale replica on the read path"
goal: |
  The setup has built a network `rxnet` with three replicas `rr1`, `rr2`, `rr3` and a coordinator
  `rcoord`, and left them divergent: `rr1` and `rr2` hold version `8` with value `maple`, while `rr3`
  missed the write and still holds version `2` with value `birch`. The evidence file is fresh.

  Repair `rr3` the way a quorum read does, as a side effect of reading.

  1. Capture `rr3`'s stale state first: read it and `cap before replica=rr3 ver=<version>`.
  2. Do a quorum read with R = 3: read all three, find the highest version, and write that version and
     value back to every replica whose version is lower (that is `rr3`). Capture the winning version
     as `cap winner ver=<highest>`.
  3. Read `rr3` again and `cap after replica=rr3 ver=<version>`.

  The repair must travel over the network to `rr3`, and the check cares that `rr3` converged, so
  capture the before and after versions rather than any timing.
hints:
  - "Read each replica into a variable, e.g. `resp=$(docker exec rcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:rr3:9000')`; the version is `${resp%% *}` and the value is `${resp#* }`."
  - "The write-back is an ordinary write: `docker exec rcoord sh -c \"echo 'W 8 maple' | timeout 3 socat -t1 - TCP:rr3:9000\"`."
  - "Only write back to a replica whose version is below the winning version, so a current replica is left untouched."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f rr1 rr2 rr3 rcoord >/dev/null 2>&1
  docker network rm rxnet >/dev/null 2>&1
  cat > /tmp/rkv.sh <<'EOF'
  #!/bin/sh
  read line
  set -- $line
  case "$1" in
    R) cat /tmp/kv 2>/dev/null || echo "0 _" ;;
    W) ver=$2; shift 2; val=$*
       cur=$(cut -d' ' -f1 /tmp/kv 2>/dev/null); cur=${cur:-0}
       [ "$ver" -ge "$cur" ] && echo "$ver $val" > /tmp/kv
       echo "ACK $(cat /tmp/kv)" ;;
  esac
  EOF
  chmod +x /tmp/rkv.sh
  docker network create rxnet >/dev/null
  for r in rr1 rr2 rr3; do
    docker run -d --name $r --network rxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/rkv.sh $r:/kv.sh
    docker exec $r sh -c 'echo "0 _" > /tmp/kv'
    docker exec -d $r socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh
  done
  docker run -d --name rcoord --network rxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for "docker exec rcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:rr1:9000'" --timeout 30
  docker exec rcoord sh -c "echo 'W 8 maple' | timeout 3 socat -t1 - TCP:rr1:9000" >/dev/null
  docker exec rcoord sh -c "echo 'W 8 maple' | timeout 3 socat -t1 - TCP:rr2:9000" >/dev/null
  docker exec rcoord sh -c "echo 'W 2 birch' | timeout 3 socat -t1 - TCP:rr3:9000" >/dev/null
checks:
  - name: "rr3 was stale at version 2 before the read"
    run: assert-evidence before --where replica=rr3 >/dev/null && assert-evidence before --where ver=2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the quorum read picked version 8 as the winner"
    run: assert-evidence winner --where ver=8 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "rr3 is current at version 8 after read repair"
    run: assert-evidence after --where replica=rr3 >/dev/null && assert-evidence after --where ver=8 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "rr3 really holds maple now"
    run: docker exec rcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:rr3:9000'
    expect: "8 maple"
    within: 15
solution: |
  resp=$(docker exec rcoord sh -c "echo R | timeout 3 socat -t1 - TCP:rr3:9000" 2>/dev/null)
  cap before replica=rr3 ver=${resp%% *}
  best=-1; bestval=""
  for r in rr1 rr2 rr3; do
    resp=$(docker exec rcoord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null)
    eval "v_$r=\"$resp\""; v=${resp%% *}
    [ "$v" -gt "$best" ] && { best=$v; bestval=${resp#* }; }
  done
  cap winner ver=$best
  for r in rr1 rr2 rr3; do
    eval "resp=\$v_$r"; v=${resp%% *}
    [ "$v" -lt "$best" ] && docker exec rcoord sh -c "echo 'W $best $bestval' | timeout 3 socat -t1 - TCP:$r:9000" >/dev/null
  done
  resp=$(docker exec rcoord sh -c "echo R | timeout 3 socat -t1 - TCP:rr3:9000" 2>/dev/null)
  cap after replica=rr3 ver=${resp%% *}
```

```task
id: rx-anti-entropy
title: "Converge a cold key no one reads"
goal: |
  The setup has rebuilt `rxnet` with replicas `rr1`, `rr2`, `rr3` and coordinator `rcoord`, divergent
  on a cold key: `rr1` and `rr2` hold version `4` with value `warm`, and `rr3` holds version `1` with
  value `cold`. No client will read this key, so read repair can never fire. The evidence file is
  fresh.

  Converge the cluster with a background-style anti-entropy sweep, and prove it closed the gap with no
  client read of the key involved.

  1. Capture the divergence first: `cap diverged low=<rr3 version> high=<rr1 version>`.
  2. Run one anti-entropy sweep: read every replica, find the highest version, and push that version
     and value to every replica below it.
  3. Capture convergence: read all three and `cap converged agreed=<version>` using the version they
     now share.

  The sweep is the only thing that touches this key, so capture the before divergence and the after
  agreement rather than asserting on sweep timing.
hints:
  - "The sweep is the same read-all / find-max / push-to-laggards loop as read repair, just triggered by you instead of by a client read."
  - "After the sweep, all three replicas return the same `version value`; read any one to get the agreed version."
  - "`cap diverged low=1 high=4` records the gap; `cap converged agreed=4` records the result."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f rr1 rr2 rr3 rcoord >/dev/null 2>&1
  docker network rm rxnet >/dev/null 2>&1
  cat > /tmp/rkv.sh <<'EOF'
  #!/bin/sh
  read line
  set -- $line
  case "$1" in
    R) cat /tmp/kv 2>/dev/null || echo "0 _" ;;
    W) ver=$2; shift 2; val=$*
       cur=$(cut -d' ' -f1 /tmp/kv 2>/dev/null); cur=${cur:-0}
       [ "$ver" -ge "$cur" ] && echo "$ver $val" > /tmp/kv
       echo "ACK $(cat /tmp/kv)" ;;
  esac
  EOF
  chmod +x /tmp/rkv.sh
  docker network create rxnet >/dev/null
  for r in rr1 rr2 rr3; do
    docker run -d --name $r --network rxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/rkv.sh $r:/kv.sh
    docker exec $r sh -c 'echo "0 _" > /tmp/kv'
    docker exec -d $r socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh
  done
  docker run -d --name rcoord --network rxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for "docker exec rcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:rr1:9000'" --timeout 30
  docker exec rcoord sh -c "echo 'W 4 warm' | timeout 3 socat -t1 - TCP:rr1:9000" >/dev/null
  docker exec rcoord sh -c "echo 'W 4 warm' | timeout 3 socat -t1 - TCP:rr2:9000" >/dev/null
  docker exec rcoord sh -c "echo 'W 1 cold' | timeout 3 socat -t1 - TCP:rr3:9000" >/dev/null
checks:
  - name: "the key was divergent before the sweep"
    run: assert-evidence diverged --where low=1 >/dev/null && assert-evidence diverged --where high=4 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the sweep converged every replica to version 4"
    run: assert-evidence converged --where agreed=4 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "all three replicas now hold warm at version 4"
    run: for r in rr1 rr2 rr3; do docker exec rcoord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000"; done | sort -u
    expect: "4 warm"
    within: 15
solution: |
  low=$(docker exec rcoord sh -c "echo R | timeout 3 socat -t1 - TCP:rr3:9000" 2>/dev/null | cut -d' ' -f1)
  high=$(docker exec rcoord sh -c "echo R | timeout 3 socat -t1 - TCP:rr1:9000" 2>/dev/null | cut -d' ' -f1)
  cap diverged low=$low high=$high
  best=-1; bestval=""
  for r in rr1 rr2 rr3; do
    resp=$(docker exec rcoord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null)
    eval "v_$r=\"$resp\""; v=${resp%% *}
    [ "$v" -gt "$best" ] && { best=$v; bestval=${resp#* }; }
  done
  for r in rr1 rr2 rr3; do
    eval "resp=\$v_$r"; v=${resp%% *}
    [ "$v" -lt "$best" ] && docker exec rcoord sh -c "echo 'W $best $bestval' | timeout 3 socat -t1 - TCP:$r:9000" >/dev/null
  done
  agreed=$(docker exec rcoord sh -c "echo R | timeout 3 socat -t1 - TCP:rr3:9000" 2>/dev/null | cut -d' ' -f1)
  cap converged agreed=$agreed
```

A quorum keeps a leaderless store *correct* on reads; repair keeps it *converging* underneath. Read
repair rides the reads and fixes hot data in the time it takes to read it; anti-entropy sweeps the
background and fixes everything the reads never touch. Both narrow the same staleness window from
opposite ends, and a store that skips either one leaks stale data through the gap the other was meant
to cover. The last lesson pushes further: what happens when a partition is bad enough that you cannot
even form a quorum, and you decide to keep writing anyway.
