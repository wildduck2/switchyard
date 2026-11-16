---
id: sloppy-quorums-and-hinted-handoff
title: "Sloppy quorums and hinted handoff"
summary: "A strict quorum writes only to the N home replicas for a key, so a partition that leaves fewer than W of them reachable makes the write fail -- the system chooses to be unavailable rather than wrong. A sloppy quorum makes the other choice: when the home replicas cannot be reached, it accepts the write on W reachable nodes that are not the home replicas at all, each carrying a hint that says which home node the data really belongs to. Hinted handoff delivers those writes back to the home replicas once the partition heals. This keeps writes flowing through a partition, but it quietly breaks the R + W > N guarantee -- a quorum read of the home replicas can miss a write that is sitting on a stand-in -- and it risks losing the write if the stand-in dies before handoff. You reproduce all three: the failed strict write, the accepted sloppy write, and the handoff that heals it."
minutes: 36
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Define the home replicas for a key and when a partition makes a strict quorum unavailable"
  - "Keep accepting writes during a partition with a sloppy quorum stored on reachable non-home nodes"
  - "Use hinted handoff to deliver the stored writes back to the home replicas when the partition heals"
  - "Show the cost: a strict quorum read of the home replicas can miss a sloppy write until handoff completes"
  - "Name the durability risk: a hint lost when its holder dies before handoff loses an acknowledged write"
  - "Capture the failed write, the accepted write, the hint and the post-handoff state and assert the durability invariant"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 6: Replication (Leaderless)"
    url: https://dataintensive.net/
  - title: "Dynamo: Amazon's Highly Available Key-value Store (DeCandia et al., 2007)"
    url: https://www.allthingsdistributed.com/files/amazon-dynamo-sosp2007.pdf
resources:
  - title: "Riak -- Replication Properties and hinted handoff"
    url: https://docs.riak.com/riak/kv/latest/learn/glossary/index.html
    kind: reference
  - title: "Cassandra -- hinted handoff"
    url: https://cassandra.apache.org/doc/latest/cassandra/managing/operating/hints.html
    kind: reference
---

Everything so far assumed a key's `N` replicas are a fixed set of nodes -- its *home* replicas -- and
that writes and reads go to that set. A strict quorum is defined against that set: `W` of *these* `N`
must ack, `R` of *these* `N` must answer. That definition is what makes `R + W > N` mean anything,
because the overlap argument counts replicas within one fixed group.

Now break it with a partition. Suppose a key's home replicas are three nodes, and a network fault
leaves your coordinator able to reach only one of them. A strict `W = 2` write cannot be formed: there
is only one home replica to write to, and one ack is not a quorum. The strict system does the honest
thing and *fails the write*. This is the availability cost of strict quorums -- in the language of the
CAP part, it chooses consistency and gives up availability during the partition. For some data that is
exactly right. For a shopping cart or a sensor feed, failing the write is worse than bending the rules.

A sloppy quorum bends the rules. When it cannot reach `W` of the home replicas, it writes to `W`
reachable nodes that are *not* the home replicas for this key, each one told "hold this, it really
belongs to home node X." The write gets its `W` acknowledgements and succeeds, from nodes that have no
business holding this key, on the promise that they will hand it back later. That later delivery is
hinted handoff. The whole trick keeps writes available through a partition, and it costs you the one
guarantee the last two lessons were built on. Let us watch it happen.

## The cluster: home replicas and stand-ins

Build three home replicas `h1`, `h2`, `h3` for the key, and two extra nodes `s1`, `s2` that are not
home for it but are around to stand in. The key-value handler gains three operations beyond read and
write: `H` to store a hint (which home node a sloppy value belongs to), `G` to read the hint back, and
`C` to clear it after handoff. All nodes run `nicolaka/netshoot` with `--cap-add NET_ADMIN` so
`netsim` can cut the links.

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
  H) tgt=$2; ver=$3; shift 3; val=$*
     echo "$tgt $ver $val" > /tmp/hint
     echo "HINTED $tgt $ver $val" ;;
  G) cat /tmp/hint 2>/dev/null || echo "none" ;;
  C) rm -f /tmp/hint; echo "CLEARED" ;;
esac
EOF
$ chmod +x /tmp/kv.sh
$ docker network create snet
9d71c6d221bd01ef72856bf9486dd5eab38d256fb873092e26603dd4cc828e2f
$ for n in h1 h2 h3 s1 s2; do \
    docker run -d --name $n --network snet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity; \
    docker cp /tmp/kv.sh $n:/kv.sh; \
    docker exec $n sh -c 'echo "0 _" > /tmp/kv'; \
    docker exec -d $n socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh; \
  done
05d27f8d54b2fd177e4ba67b882c072583b5fac433f625bcda7d14ab6a383906
Successfully copied 480B (transferred 2.05kB) to h1:/kv.sh
8a8662f9e605b2a9b0eac30ef5b3bba0e421e438738b12cf63ea0a8bf49953a8
Successfully copied 480B (transferred 2.05kB) to h2:/kv.sh
aab2c0e5d73ffa8b8b7aa17af839cf57886c97e59ee75a020c5ac75c89363ae6
Successfully copied 480B (transferred 2.05kB) to h3:/kv.sh
910087b83deea1af434857da1e358d97fbd92f439018b87b1dcaea08e7dcb385
Successfully copied 480B (transferred 2.05kB) to s1:/kv.sh
3fa1232f96cd67421dfa413bb414adc608b13d40af9898b48150cdd2cdc038af
Successfully copied 480B (transferred 2.05kB) to s2:/kv.sh
$ docker run -d --name coord --network snet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
94a32fa28d54520f4c955aeaf92e96e7859e62e1c064a6b70dfeae32964da16d
$ wait-for "docker exec coord sh -c 'echo R | timeout 3 socat -t1 - TCP:h1:9000'" --timeout 30
```

The key's home replicas are `h1`, `h2`, `h3`; `N = 3`, `W = 2`, `R = 2`. `s1` and `s2` are stand-ins.

## Partition the home replicas away

Cut the coordinator off from `h2` and `h3`, leaving only `h1` reachable among the home replicas. `s1`
and `s2` stay reachable. This is the fault that makes a strict quorum impossible.

```console runnable
$ netsim partition coord h2
netsim: partitioned coord<->h2
$ netsim partition coord h3
netsim: partitioned coord<->h3
```

A strict `W = 2` write to the home replicas can only reach `h1`. One ack is not a quorum, so the strict
write fails -- correctly, it refuses to claim success it did not earn:

```console runnable
$ acks=0
$ for h in h1 h2 h3; do \
    docker exec coord sh -c "echo 'W 6 order42' | timeout 3 socat -t1 - TCP:$h:9000" >/dev/null 2>&1 \
      && acks=$((acks+1)); \
  done
$ if [ "$acks" -ge 2 ]; then echo "strict write OK ($acks acks)"; else echo "strict write FAILED ($acks acks, need 2)"; fi
strict write FAILED (1 acks, need 2)
```

One ack, write failed. The home node `h1` did take the value, but the strict rule does not count a
partial write as success. In a strict system the client now gets an error and the cart update is lost.

## The sloppy quorum: write to stand-ins

A sloppy quorum keeps going. It still wants `W = 2` acknowledgements, but it will take them from any
reachable node, home or not. `h1` is one. For the second, it writes to a stand-in -- `s1` -- and tells
`s1` the value really belongs to a home node it could not reach, say `h2`. That note is the hint.

```console runnable
$ acks=0
$ docker exec coord sh -c "echo 'W 6 order42' | timeout 3 socat -t1 - TCP:h1:9000" >/dev/null 2>&1 && acks=$((acks+1))
$ docker exec coord sh -c "echo 'W 6 order42' | timeout 3 socat -t1 - TCP:s1:9000" >/dev/null 2>&1 && acks=$((acks+1))
$ docker exec coord sh -c "echo 'H h2 6 order42' | timeout 3 socat -t1 - TCP:s1:9000"
HINTED h2 6 order42
$ echo "sloppy write acks: $acks (need W=2)"
sloppy write acks: 2 (need W=2)
```

Two acks, so the sloppy write *succeeds* -- through a partition that made the strict write impossible.
The value lives on `h1` (a home replica) and `s1` (a stand-in that knows it is holding `h2`'s data).
`s1`'s hint records the debt:

```console runnable
$ printf "s1 hint: "; docker exec coord sh -c "echo G | timeout 3 socat -t1 - TCP:s1:9000"
s1 hint: h2 6 order42
```

```mermaid
flowchart TB
  C["coordinator (W=2)"]
  C -->|"W 6 order42"| H1["h1 (home, reachable)"]
  C -.->|"partitioned"| H2["h2 (home)"]
  C -.->|"partitioned"| H3["h3 (home)"]
  C -->|"W 6 order42 + hint for h2"| S1["s1 (stand-in)"]
  H1:::ok
  S1:::hint
  classDef ok fill:#16a34a,color:#fff;
  classDef hint fill:#d97706,color:#fff;
```

## The cost: a strict read can miss the write

Here is the price. Heal the partition so the home replicas are reachable again, but *before* handoff
runs. The sloppy write was acknowledged -- the client believes it is durable. Now do a strict quorum
read of the home replicas, the normal read path, which asks `h1`, `h2`, `h3` and takes the highest
version from the first `R = 2` answers.

```console runnable
$ netsim heal coord h2
netsim: healed coord<->h2
$ netsim heal coord h3
netsim: healed coord<->h3
$ got=0; best=-1
$ for h in h2 h3 h1; do \
    [ "$got" -ge 2 ] && break; \
    resp=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$h:9000" 2>/dev/null) || continue; \
    got=$((got+1)); v=${resp%% *}; \
    [ "$v" -gt "$best" ] && best=$v; \
  done
$ echo "strict read of home replicas: ver=$best"
strict read of home replicas: ver=0
```

If that read asked `h2` and `h3` -- two home replicas that never received the write -- it returns
version 0, as if the write never happened, even though the client was told it succeeded. The sloppy
write is sitting on `s1`, which the home-replica read never consults, because `s1` is not a home
replica for this key. `R + W > N` gave no protection here, and the reason is exact: the overlap
argument counts replicas within the home set, and a sloppy write deliberately places copies *outside*
that set. The moment you write outside the `N` the read quorum covers, the guarantee lapses. This is
the defining caveat of sloppy quorums, and it is why DDIA warns that a sloppy quorum is "not a quorum
at all" in the guarantee sense -- it is a durability-and-availability trick, not a consistency one.

## Hinted handoff: pay the debt

The hint on `s1` is a promise to deliver. Hinted handoff is the process that keeps it: for each
stand-in holding a hint, once the named home node is reachable, send it the value and clear the hint.

```mermaid
sequenceDiagram
  participant S1 as s1 (holds hint for h2)
  participant H2 as h2 (home, back online)
  Note over S1: hint: h2 wants "6 order42"
  S1->>H2: W 6 order42  (handoff)
  H2-->>S1: ACK 6 order42
  Note over S1: clear hint -- debt paid
```

Run the sweep. For the stand-in `s1`, read its hint, and if the target home node answers, write the
value there and clear the hint:

```console runnable
$ hint=$(docker exec coord sh -c "echo G | timeout 3 socat -t1 - TCP:s1:9000" 2>/dev/null)
$ echo "s1 hint says: $hint"
s1 hint says: h2 6 order42
$ if [ "$hint" != "none" ]; then \
    set -- $hint; tgt=$1; ver=$2; shift 2; val=$*; \
    if docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$tgt:9000" >/dev/null 2>&1; then \
      docker exec coord sh -c "echo 'W $ver $val' | timeout 3 socat -t1 - TCP:$tgt:9000" >/dev/null; \
      docker exec coord sh -c "echo C | timeout 3 socat -t1 - TCP:s1:9000" >/dev/null; \
      echo "handed off to $tgt and cleared s1's hint"; \
    fi; \
  fi
handed off to h2 and cleared s1's hint
```

Now `h2` holds the write it missed, and a strict read of the home replicas finds it -- two home
replicas (`h1` and `h2`) hold version 6:

```console runnable
$ for h in h1 h2 h3; do \
    printf '%s: ' "$h"; \
    docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$h:9000"; \
  done
h1: 6 order42
h2: 6 order42
h3: 0 _
```

The consistency gap was real but temporary: it lasted from the sloppy write until handoff completed.
During that window the write was durable (it existed on `h1` and `s1`) but not reliably *findable* by a
home-replica read. After handoff it is both.

## The risk handoff does not remove

Hinted handoff heals the gap only if the stand-in survives to deliver. The sloppy write counted `s1` as
one of its two acknowledgements, but `s1` is not a home replica -- it is a temporary custodian. If `s1`
crashes and loses its disk before it hands off, the copy it held is gone, and the write now exists on
fewer replicas than the client was promised. In the worst case a sloppy write is acknowledged entirely
by stand-ins, all of which die before handoff, and an acknowledged write is lost outright.

Show the shape of it: write a fresh value to a stand-in with a hint, then destroy the stand-in before
handoff. The hint and the only stand-in copy vanish together.

```console runnable
$ docker exec coord sh -c "echo 'W 8 order99' | timeout 3 socat -t1 - TCP:s2:9000" >/dev/null
$ docker exec coord sh -c "echo 'H h3 8 order99' | timeout 3 socat -t1 - TCP:s2:9000" >/dev/null
$ docker rm -f s2
s2
$ docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:h3:9000"
0 _
```

`h3` never received version 8, and `s2` -- which held the only pending copy and the hint that would
have delivered it -- is gone. The write was acknowledged and is now unrecoverable. This is the honest
bottom of the trade: a sloppy quorum raises write availability during a partition and lowers the
durability floor, because some of your acknowledgements came from nodes that were never supposed to be
responsible for the data. Whether that trade is right depends entirely on what the data is worth, which
is the judgement the CAP and consistency parts exist to inform.

```console runnable
$ docker rm -f h1 h2 h3 s1 coord
h1
h2
h3
s1
coord
$ docker network rm snet
snet
```

```quiz
id: sq-strict-fails
question: "A key's home replicas are three nodes, with W = 2. A partition leaves the coordinator able to reach only one home replica. What does a strict quorum do with a write?"
options:
  - text: "It fails the write, because only one home replica is reachable and one ack is not a W = 2 quorum -- it chooses unavailability over an unsafe success"
    correct: true
  - text: "It succeeds, because one ack from a home replica is enough to count as a majority during a partition"
    correct: false
  - text: "It writes to any reachable node, home or not, to reach two acks"
    correct: false
  - text: "It promotes the reachable home replica to leader and writes only to it"
    correct: false
explain: "A strict quorum is defined against the fixed set of home replicas: W of those N must acknowledge. With only one home replica reachable, a W = 2 write cannot be formed, so the strict system refuses it rather than report a success that does not meet the quorum. That is the availability cost of a strict quorum during a partition -- it stays consistent by becoming unavailable for that key. Writing to non-home nodes to reach two acks is precisely what a sloppy quorum does instead, and that is a different guarantee."
```

```quiz
id: sq-read-misses
question: "A sloppy quorum stored a write on one home replica and one stand-in during a partition. The partition heals. Before hinted handoff runs, a strict quorum read of the home replicas returns the old value. Why?"
options:
  - text: "The overlap guarantee counts only replicas in the home set, and the sloppy write placed a copy on a stand-in outside that set, so a home-replica read can miss it until handoff delivers it"
    correct: true
  - text: "The read used the wrong R value; a larger R would always find a sloppy write"
    correct: false
  - text: "The healed network corrupted the home replicas, resetting them to the old value"
    correct: false
  - text: "Sloppy writes are never durable, so the read correctly shows the write never happened"
    correct: false
explain: "R + W > N forces an overlap only within the N home replicas, because that is the set both the read quorum and a strict write quorum draw from. A sloppy write deliberately puts a copy outside that set, on a stand-in that the home-replica read never consults. So the read can touch only home replicas that missed the write and return the old value, even though the write was acknowledged. The write is durable (it exists on the stand-in) but not reliably findable by a quorum read until hinted handoff moves it onto a home replica. This is why a sloppy quorum is not a quorum in the consistency sense."
```

```quiz
id: sq-handoff-risk
question: "A sloppy write was acknowledged by one home replica and one stand-in. The stand-in crashes and loses its data before hinted handoff runs. What is the consequence?"
options:
  - text: "The stand-in's copy and its hint are lost together, so the write now survives on fewer replicas than promised -- and if every acknowledging node was a stand-in that died, the acknowledged write is lost entirely"
    correct: true
  - text: "Nothing: hinted handoff reconstructs the lost copy from the home replicas automatically"
    correct: false
  - text: "The home replica detects the crash and refuses all future writes until the stand-in returns"
    correct: false
  - text: "The client is automatically notified and the write is retried against a new stand-in"
    correct: false
explain: "A stand-in is a temporary custodian, not a home replica, and hinted handoff heals the gap only if the custodian lives long enough to deliver. If it crashes first, the pending copy and the hint that would have delivered it are gone, and the write is now on fewer replicas than the client was told. In the extreme where all W acknowledgements came from stand-ins that then died, the acknowledged write is lost outright. This is the durability cost that pairs with the availability a sloppy quorum buys: some acknowledgements came from nodes never meant to be responsible for the data."
```

## Practice

```task
id: sx-write-through-a-partition
title: "Keep writing through a partition, then hand off"
goal: |
  The setup has built a network `sxnet` with three home replicas `sh1`, `sh2`, `sh3` for a key
  (N = 3, W = 2), two stand-in nodes `ss1`, `ss2`, and a coordinator `scoord`. Every node is a
  key-value server that also stores a hint with `H target ver val`, returns it with `G`, and clears it
  with `C`. The evidence file is fresh.

  A partition has cut `scoord` from `sh2` and `sh3`; only `sh1` is reachable among the home replicas.
  Keep the write available with a sloppy quorum, then heal it with hinted handoff.

  1. Try a strict W = 2 write of version `6` value `cart` to the home replicas `sh1 sh2 sh3`. It can
     only reach `sh1`. Capture the outcome as `cap strict acks=<n> ok=0` (it fails, so `ok=0`).
  2. Do a sloppy write: write `6 cart` to `sh1` (reachable home) and to stand-in `ss1`, and store a
     hint on `ss1` with `H sh2 6 cart`. Capture `cap sloppy acks=2 ok=1` once two nodes acked.
  3. Heal the partition (`netsim heal scoord sh2` and `netsim heal scoord sh3`).
  4. Run hinted handoff from `ss1`: read its hint with `G`, write the value to the named home node
     (`sh2`), and clear the hint with `C`. Capture `cap handoff target=sh2 ver=6`.

  The sloppy write and the handoff both travel over the container network, and the check cares that
  the write ended up on a home replica, so capture the outcomes rather than any timing.
hints:
  - "The strict write reaches only `sh1`; count the acks and you will get 1, which is below W = 2."
  - "Store the hint with `docker exec scoord sh -c \"echo 'H sh2 6 cart' | timeout 3 socat -t1 - TCP:ss1:9000\"`."
  - "Read the hint back with `echo G | ... TCP:ss1:9000`; it returns `sh2 6 cart`. Split it to get the target, version and value."
  - "Handoff is an ordinary write to the target home node followed by `echo C | ... TCP:ss1:9000` to clear the hint."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f sh1 sh2 sh3 ss1 ss2 scoord >/dev/null 2>&1
  docker network rm sxnet >/dev/null 2>&1
  cat > /tmp/skv.sh <<'EOF'
  #!/bin/sh
  read line
  set -- $line
  case "$1" in
    R) cat /tmp/kv 2>/dev/null || echo "0 _" ;;
    W) ver=$2; shift 2; val=$*
       cur=$(cut -d' ' -f1 /tmp/kv 2>/dev/null); cur=${cur:-0}
       [ "$ver" -ge "$cur" ] && echo "$ver $val" > /tmp/kv
       echo "ACK $(cat /tmp/kv)" ;;
    H) tgt=$2; ver=$3; shift 3; val=$*
       echo "$tgt $ver $val" > /tmp/hint
       echo "HINTED $tgt $ver $val" ;;
    G) cat /tmp/hint 2>/dev/null || echo "none" ;;
    C) rm -f /tmp/hint; echo "CLEARED" ;;
  esac
  EOF
  chmod +x /tmp/skv.sh
  docker network create sxnet >/dev/null
  for n in sh1 sh2 sh3 ss1 ss2; do
    docker run -d --name $n --network sxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/skv.sh $n:/kv.sh
    docker exec $n sh -c 'echo "0 _" > /tmp/kv'
    docker exec -d $n socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh
  done
  docker run -d --name scoord --network sxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for "docker exec scoord sh -c 'echo R | timeout 3 socat -t1 - TCP:sh1:9000'" --timeout 30
  netsim partition scoord sh2
  netsim partition scoord sh3
checks:
  - name: "the strict write failed with only one ack"
    run: assert-evidence strict --where ok=0 >/dev/null && assert-evidence strict --where acks=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the sloppy write succeeded with two acks"
    run: assert-evidence sloppy --where ok=1 >/dev/null && assert-evidence sloppy --where acks=2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "hinted handoff delivered the write to home replica sh2"
    run: assert-evidence handoff --where target=sh2 >/dev/null && assert-evidence handoff --where ver=6 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "sh2 now holds the handed-off write"
    run: docker exec scoord sh -c 'echo R | timeout 3 socat -t1 - TCP:sh2:9000'
    expect: "6 cart"
    within: 15
  - name: "ss1's hint was cleared after handoff"
    run: docker exec scoord sh -c 'echo G | timeout 3 socat -t1 - TCP:ss1:9000'
    expect: "none"
    within: 15
solution: |
  acks=0
  for h in sh1 sh2 sh3; do
    docker exec scoord sh -c "echo 'W 6 cart' | timeout 3 socat -t1 - TCP:$h:9000" >/dev/null 2>&1 && acks=$((acks+1))
  done
  cap strict acks=$acks ok=0
  acks=0
  docker exec scoord sh -c "echo 'W 6 cart' | timeout 3 socat -t1 - TCP:sh1:9000" >/dev/null 2>&1 && acks=$((acks+1))
  docker exec scoord sh -c "echo 'W 6 cart' | timeout 3 socat -t1 - TCP:ss1:9000" >/dev/null 2>&1 && acks=$((acks+1))
  docker exec scoord sh -c "echo 'H sh2 6 cart' | timeout 3 socat -t1 - TCP:ss1:9000" >/dev/null
  cap sloppy acks=$acks ok=1
  netsim heal scoord sh2
  netsim heal scoord sh3
  hint=$(docker exec scoord sh -c "echo G | timeout 3 socat -t1 - TCP:ss1:9000" 2>/dev/null)
  set -- $hint; tgt=$1; ver=$2; shift 2; val=$*
  docker exec scoord sh -c "echo 'W $ver $val' | timeout 3 socat -t1 - TCP:$tgt:9000" >/dev/null
  docker exec scoord sh -c "echo C | timeout 3 socat -t1 - TCP:ss1:9000" >/dev/null
  cap handoff target=$tgt ver=$ver
```

```task
id: sx-lost-before-handoff
title: "Lose an acknowledged write when the stand-in dies"
goal: |
  The setup has rebuilt `sxnet` with home replicas `sh1`, `sh2`, `sh3`, stand-ins `ss1`, `ss2`, and
  coordinator `scoord`, with `scoord` partitioned from `sh2` and `sh3` again. The evidence file is
  fresh. This task shows the durability risk hinted handoff cannot remove.

  1. Do a sloppy write of version `7` value `invoice`: write it to the reachable home replica `sh1`
     and to stand-in `ss2`, and store a hint on `ss2` with `H sh3 7 invoice`. Capture
     `cap accepted acks=2`.
  2. Before any handoff, destroy the stand-in that holds the pending copy: `docker rm -f ss2`.
  3. Heal the partition (`netsim heal scoord sh3`).
  4. Read home replica `sh3` and capture what it holds as `cap home_sh3 ver=<version>`. It never
     received version 7, and the stand-in that would have delivered it is gone.

  The point is the invariant that the acknowledged write did not reach its home replica `sh3`, so
  capture `sh3`'s version rather than any timing.
hints:
  - "The sloppy write is two writes plus one hint, exactly as in the previous task but to `ss2` and targeting `sh3`."
  - "`docker rm -f ss2` removes the only node holding the pending copy and its hint."
  - "After healing, read `sh3` with `echo R | ... TCP:sh3:9000`; its version is still 0 because the write never reached it."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f sh1 sh2 sh3 ss1 ss2 scoord >/dev/null 2>&1
  docker network rm sxnet >/dev/null 2>&1
  cat > /tmp/skv.sh <<'EOF'
  #!/bin/sh
  read line
  set -- $line
  case "$1" in
    R) cat /tmp/kv 2>/dev/null || echo "0 _" ;;
    W) ver=$2; shift 2; val=$*
       cur=$(cut -d' ' -f1 /tmp/kv 2>/dev/null); cur=${cur:-0}
       [ "$ver" -ge "$cur" ] && echo "$ver $val" > /tmp/kv
       echo "ACK $(cat /tmp/kv)" ;;
    H) tgt=$2; ver=$3; shift 3; val=$*
       echo "$tgt $ver $val" > /tmp/hint
       echo "HINTED $tgt $ver $val" ;;
    G) cat /tmp/hint 2>/dev/null || echo "none" ;;
    C) rm -f /tmp/hint; echo "CLEARED" ;;
  esac
  EOF
  chmod +x /tmp/skv.sh
  docker network create sxnet >/dev/null
  for n in sh1 sh2 sh3 ss1 ss2; do
    docker run -d --name $n --network sxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/skv.sh $n:/kv.sh
    docker exec $n sh -c 'echo "0 _" > /tmp/kv'
    docker exec -d $n socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh
  done
  docker run -d --name scoord --network sxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for "docker exec scoord sh -c 'echo R | timeout 3 socat -t1 - TCP:sh1:9000'" --timeout 30
  netsim partition scoord sh2
  netsim partition scoord sh3
checks:
  - name: "the sloppy write was accepted with two acks"
    run: assert-evidence accepted --where acks=2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "home replica sh3 never received the acknowledged write"
    run: assert-evidence home_sh3 --where ver=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "sh3 still holds the initial empty value, not invoice"
    run: docker exec scoord sh -c 'echo R | timeout 3 socat -t1 - TCP:sh3:9000'
    expect: "0 _"
    within: 15
solution: |
  acks=0
  docker exec scoord sh -c "echo 'W 7 invoice' | timeout 3 socat -t1 - TCP:sh1:9000" >/dev/null 2>&1 && acks=$((acks+1))
  docker exec scoord sh -c "echo 'W 7 invoice' | timeout 3 socat -t1 - TCP:ss2:9000" >/dev/null 2>&1 && acks=$((acks+1))
  docker exec scoord sh -c "echo 'H sh3 7 invoice' | timeout 3 socat -t1 - TCP:ss2:9000" >/dev/null
  cap accepted acks=$acks
  docker rm -f ss2
  netsim heal scoord sh3
  resp=$(docker exec scoord sh -c "echo R | timeout 3 socat -t1 - TCP:sh3:9000" 2>/dev/null)
  cap home_sh3 ver=${resp%% *}
```

A sloppy quorum is the moment a leaderless store stops being a quorum system and becomes an
availability system wearing a quorum's clothes. It keeps writes flowing when a strict quorum would
refuse, by borrowing nodes that were never responsible for the data, and it leans on hinted handoff to
make that borrowing temporary. The price is paid twice: a quorum read can miss the write until handoff
lands it on a home replica, and the write can be lost if its custodian dies first. Those are not bugs
to fix; they are the terms of the trade, and a system picks them on purpose for data where a dropped
write is worse than a stale read. That judgement -- which data can bend which way -- is what the
consistency and consensus parts turn into a discipline.
