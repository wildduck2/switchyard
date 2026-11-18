---
id: the-dynamo-design
title: "The Dynamo design"
summary: "Dynamo is the paper that made leaderless, quorum-based, eventually consistent storage a mainstream design, and it is really a bag of five techniques fitted together to one goal: a shopping cart that always accepts a write, even during a failure. This lesson lays the whole design out as one data path -- consistent hashing picks a preference list of N replicas for a key, a sloppy quorum of W writers and R readers with R + W > N keeps reads correct while staying available, and everything that cannot be kept consistent synchronously is pushed to versioning, read repair and anti-entropy. You walk a key to its preference list on a real ring and drive one quorum write and read, capturing the R + W > N overlap as evidence rather than asserting on a race."
minutes: 32
objectives:
  - "Name the five techniques in Dynamo's design and the single problem each one solves"
  - "Walk a key to its preference list of N replicas on a consistent-hashing ring, and say what the preference list is for"
  - "State the quorum condition R + W > N and explain why Dynamo tunes N, R and W per workload rather than fixing them"
  - "Explain why Dynamo is always writeable, and what it defers to versioning, read repair and anti-entropy to pay for that"
  - "Drive a quorum write and a quorum read against a real preference list and capture the overlap invariant as evidence"
sources:
  - title: "Dynamo: Amazon's Highly Available Key-value Store (DeCandia et al., 2007)"
    url: https://www.allthingsdistributed.com/files/amazon-dynamo-sosp2007.pdf
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 6: Replication (Leaderless)"
    url: https://dataintensive.net/
resources:
  - title: "Cassandra architecture (a Dynamo descendant)"
    url: https://cassandra.apache.org/doc/latest/cassandra/architecture/overview.html
    kind: reference
  - title: "Riak KV (a direct Dynamo implementation)"
    url: https://docs.riak.com/riak/kv/latest/learn/dynamo/index.html
    kind: reference
---

The Dynamo paper is short and every piece of it is a concession. Amazon had one requirement that the
relational databases of the day could not meet: the shopping cart must accept an *add to cart* even
when a data centre is on fire, a switch is flapping, or a replica is rebuilding. A customer who cannot
add an item is a lost sale, and a lost sale at Amazon's scale, aggregated over the long tail of
failures that are always happening somewhere, is a lot of money. So the design starts from the one
non-negotiable property -- **writes must always succeed** -- and then spends the rest of the paper
buying back as much consistency as it can without ever giving that property up.

That is the lens to read Dynamo through. It is not a database that happens to be available; it is an
availability requirement that happens to store data, and every technique in it exists to make a
value readable later without ever having blocked a write earlier. The sibling modules in this course
took each technique apart on its own -- the consistent-hashing ring, quorum reads and writes, sloppy
quorums and hinted handoff, read repair and anti-entropy. This lesson puts them back together as the
one data path the paper describes, so you can see why each concession is the price of the one before
it.

## Five techniques, five problems

The paper's own summary is a table, and it is worth memorising because every Dynamo-style store since
is some rearrangement of these rows.

```mermaid
flowchart LR
  subgraph Problem
    P1[Partition the keyspace,<br/>scale incrementally]
    P2[Keep writes available<br/>under failure]
    P3[Recover from<br/>temporary failures]
    P4[Recover from<br/>permanent failures]
    P5[Track membership<br/>and detect failures]
  end
  subgraph Technique
    T1[Consistent hashing]
    T2[Vector-clock versioning,<br/>reconcile on read]
    T3[Sloppy quorum +<br/>hinted handoff]
    T4[Merkle-tree<br/>anti-entropy]
    T5[Gossip membership +<br/>failure detection]
  end
  P1 --- T1
  P2 --- T2
  P3 --- T3
  P4 --- T4
  P5 --- T5
```

Read the techniques in order and the design tells itself. Consistent hashing spreads keys over a ring
so a node can join or leave and only its neighbours' keys move, which is how the cluster grows one
machine at a time without a global reshuffle. Versioning with vector clocks lets a write proceed
without checking anyone else's copy first, because conflicting versions can be kept side by side and
sorted out later instead of being prevented up front. A sloppy quorum with hinted handoff lets a
write land on a healthy stand-in when its real home is unreachable, so a few node failures never stop
a write. Merkle-tree anti-entropy repairs replicas that drifted apart while a node was gone for good.
Gossip keeps every node's picture of the ring roughly current without a central registry. Each one is
a concession that makes the next one necessary: because writes never block, versions diverge, so you
need versioning; because versions diverge, replicas disagree, so you need repair.

## The data path: key to preference list to quorum

A `get` or `put` in Dynamo is three steps, and the first two are pure arithmetic. Hash the key to a
point on the ring. Walk clockwise to the first node, and keep walking to collect `N` distinct nodes:
that ordered list is the key's **preference list**, the `N` replicas responsible for it. The third
step is the quorum: a `put` is sent to the first `N` nodes in the list and returns as soon as `W` of
them acknowledge; a `get` is sent to the first `N` and returns as soon as `R` of them answer.

```mermaid
flowchart TB
  K["key = cart:42"] --> H["hash(key) -> point on ring"]
  H --> W["walk clockwise:<br/>collect N distinct nodes"]
  W --> PL["preference list<br/>[n2, n3, n4]  (N = 3)"]
  PL --> PUT["put: wait for W acks"]
  PL --> GET["get: wait for R replies"]
```

Dynamo is a **zero-hop** distributed hash table: every node knows the whole ring from gossip, so the
node a client talks to can compute the preference list itself and forward the request straight to the
replicas, with no routing hops in between. The first node in the preference list is the coordinator
for that request, though any node can coordinate if the first is down -- which is already the
availability instinct showing up in the routing layer.

Set up a small ring and watch a key land on its preference list. These are the same tiny key-value
replicas the leaderless module used -- a `socat` server per node holding one `version value` pair --
on a network of their own.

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
$ docker network create dnet
c3813a3cf275dadfe55dea5d034b9ea2e33d11e089fb921e28e0e9d329d2143c
$ for n in n1 n2 n3 n4; do \
    docker run -d --name $n --network dnet nicolaka/netshoot:v0.13 sleep infinity; \
    docker cp /tmp/kv.sh $n:/kv.sh; \
    docker exec $n sh -c 'echo "0 _" > /tmp/kv'; \
    docker exec -d $n socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh; \
  done
3d8d4057508d1b777d1fbe2d0c275258cb445cf9eaa0ae05ccb750621cb49e0e
Successfully copied 278B (transferred 2.05kB) to n1:/kv.sh
4199857f12bc68433aa46d9e7d4168c04237389365b0b1c1b15fe2931abf4b2c
Successfully copied 278B (transferred 2.05kB) to n2:/kv.sh
811cb912dfb13949d6df0f21fba232bbb7518f1ce25332d223327a01122060ee
Successfully copied 278B (transferred 2.05kB) to n3:/kv.sh
437fa83d03fde6af48a33f017f9a3731d7ba7d25a8ccd637fd551d9a9f19f22d
Successfully copied 278B (transferred 2.05kB) to n4:/kv.sh
$ docker run -d --name coord --network dnet nicolaka/netshoot:v0.13 sleep infinity
a960e865d3493634e85d754bcec2d813ab90dfc47381b373c45ca24ccbe9a00a
$ wait-for "docker exec coord sh -c 'echo R | timeout 3 socat -t1 - TCP:n1:9000'" --timeout 30
```

The ring position of a node is a hash of its name, and the preference list for a key is the `N` nodes
whose positions come next, clockwise, after the key's own hash. Compute it the way a real coordinator
does, with a stable hash truncated to a token and a sorted walk:

```console runnable
$ tok() { printf '%s' "$1" | sha256sum | cut -c1-8; }
$ for n in n1 n2 n3 n4; do echo "$(tok $n) $n"; done | sort > /tmp/ring.txt
$ cat /tmp/ring.txt
0480a93d n2
676b8bb8 n1
8721d664 n3
88450b08 n4
$ key="cart:42"; kh=$(tok "$key"); echo "key $key hashes to $kh"
key cart:42 hashes to 8786e579
$ { cat /tmp/ring.txt; cat /tmp/ring.txt; } \
    | awk -v kh="$kh" 'NR<=4 && $1>=kh {print $2} NR>4 {print $2}' \
    | awk '!seen[$0]++' | head -3 > /tmp/pref.txt
$ echo "preference list (N=3):"; cat /tmp/pref.txt
preference list (N=3):
n4
n2
n1
```

The preference list is deterministic: the same key and the same ring always produce the same `N`
nodes in the same order, on every node, with no coordination. That determinism is what lets a
zero-hop store route without a lookup table.

## The quorum condition, and why it is a dial

Send the write to the three nodes in the preference list and count acknowledgements. With `W = 2`, the
write returns the instant two of them have it; the third may still be catching up, and Dynamo does not
wait for it.

```console runnable
$ acks=0
$ for n in $(cat /tmp/pref.txt); do \
    r=$(docker exec coord sh -c "echo 'W 5 socks' | timeout 3 socat -t1 - TCP:$n:9000" 2>/dev/null); \
    echo "$n -> $r"; \
    [ -n "$r" ] && acks=$((acks+1)); \
  done
n4 -> ACK 5 socks
n2 -> ACK 5 socks
n1 -> ACK 5 socks
$ echo "acks=$acks (W=2 needed)"
acks=3 (W=2 needed)
```

A read sends to the same preference list and waits for `R` replies, then keeps the highest version
among them. The guarantee that a read sees the latest write is not magic; it is counting. If a write
landed on `W` nodes and a read asks `R` nodes out of the same `N`, then as long as

```
R + W > N
```

the read set and the write set must share at least one node, so at least one node in every read holds
the latest value. That overlap is the whole correctness argument, and it is why `R + W > N` appears in
every quorum store.

What Dynamo added to the textbook quorum is that `N`, `R` and `W` are **knobs you turn per workload**,
not constants. A write-heavy, must-never-block workload sets `W = 1`: a write needs only one node, so
it almost never blocks, and the read side carries the cost with `R = N`. A read-heavy workload that
wants fast reads sets `R = 1` and pays on the write side with `W = N`. The common balanced choice is
`N = 3, R = 2, W = 2`, which tolerates one node being down on either path while keeping `R + W > N`.
And a store that wants raw availability over the overlap guarantee can even set `R + W <= N` and
accept that reads may miss the latest write -- which is a legitimate choice Dynamo supports and the
quorum-limits module takes apart.

Do a quorum read with `R = 2` and confirm the overlap did its job -- the read sees the value the write
wrote. The exact timing of which nodes answer first is a race, so capture the result as evidence and
assert the invariant on the capture, not on the live read.

```console runnable
$ best=-1; bestval=""
$ got=0
$ for n in $(cat /tmp/pref.txt); do \
    [ "$got" -ge 2 ] && break; \
    resp=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$n:9000" 2>/dev/null); \
    [ -z "$resp" ] && continue; \
    got=$((got+1)); v=${resp%% *}; \
    [ "$v" -gt "$best" ] && { best=$v; bestval=${resp#* }; }; \
  done
$ echo "quorum read (R=2) -> $best $bestval"
quorum read (R=2) -> 5 socks
$ cap qread ver=$best val=$bestval
$ assert-evidence qread --where ver=5
assert-evidence ok: event=qread where=ver=5 matches=1
```

## What availability costs, and where the bill is paid

Everything in Dynamo that is not the ring and the quorum is there to pay for the promise that a write
never blocks. Because a write can succeed on `W` nodes without the other `N - W`, those nodes are
allowed to be stale -- so the store needs **versioning** to keep concurrent values apart instead of
silently overwriting one with another, which is the next lesson. Because a write can be redirected to
a healthy stand-in when its real home is down -- a **sloppy quorum** with **hinted handoff** -- the
stand-in must later hand the data back, and until it does the replicas disagree. Because replicas
disagree, the store needs **read repair** to fix the ones it reads and **Merkle anti-entropy** to fix
the ones it does not, which is the last lesson. And because all of this assumes every node knows who
is in the cluster, Dynamo runs **gossip** to spread membership and a failure detector so nodes stop
sending to a peer that has gone quiet.

The one word for the sum of these concessions is **eventual consistency**: if writes stop, the
replicas converge, and a read far enough after the last write sees it everywhere. Dynamo does not
promise you read your own write immediately, or that two readers see the same thing at the same
instant. It promises the write was accepted and will not be lost, and that the copies will agree
once the dust settles. For a shopping cart that is exactly the right trade -- a briefly stale cart
that always takes an item beats a consistent cart that sometimes refuses one. For a bank ledger it is
the wrong trade, which is why the consensus modules exist alongside this one.

```console runnable
$ docker rm -f n1 n2 n3 n4 coord
n1
n2
n3
n4
coord
$ docker network rm dnet
dnet
```

```quiz
id: dd-five-techniques
question: "Dynamo pairs each design technique with one problem. Which pairing is correct?"
options:
  - text: "Consistent hashing solves incremental scalability and partitioning; sloppy quorums with hinted handoff keep writes available under temporary failure; Merkle-tree anti-entropy recovers replicas that drifted apart"
    correct: true
  - text: "Consistent hashing provides strong consistency; vector clocks detect network partitions; gossip stores the authoritative key index"
    correct: false
  - text: "Sloppy quorums partition the keyspace; Merkle trees elect a leader; read repair spreads membership"
    correct: false
  - text: "Gossip serialises writes into a total order; consistent hashing reconciles concurrent versions; hinted handoff rebalances the ring"
    correct: false
explain: "The paper's summary table pairs consistent hashing with partitioning and incremental scaling, vector-clock versioning with high write availability, sloppy quorum plus hinted handoff with handling temporary failures, Merkle-tree anti-entropy with recovering from permanent failures, and gossip with membership and failure detection. The common theme is that the first technique (never block a write) forces every technique after it (keep divergent versions, redirect writes, repair the drift), which is why the rows are not independent features but a chain of consequences."
```

```quiz
id: dd-preference-list
question: "What is a key's preference list in Dynamo, and how is it computed?"
options:
  - text: "The ordered list of the N nodes responsible for the key, found by hashing the key onto the ring and walking clockwise to the next N distinct nodes -- deterministic, so every node computes the same list without coordination"
    correct: true
  - text: "The N nodes with the most free disk, chosen by the coordinator at write time and recorded in a central table"
    correct: false
  - text: "A ranking of nodes by latency that the client refreshes on every request"
    correct: false
  - text: "The single node that owns the key's hash range, plus N - 1 random backups"
    correct: false
explain: "Hashing the key gives a point on the ring; the preference list is the next N distinct nodes clockwise from that point. Because the ring and the hash are the same on every node (kept current by gossip), any node can compute the identical preference list with no lookup -- this is what makes Dynamo a zero-hop DHT, where the contacted node routes straight to the replicas. The list is ordered, and the first reachable node coordinates the request."
```

```quiz
id: dd-rwn
question: "A Dynamo-style store runs N = 3. The team wants a write to almost never block, accepting slower reads. Which R and W fits, and what does R + W > N buy?"
options:
  - text: "W = 1, R = 3: a write needs only one node so it rarely blocks, and R + W > N keeps the read set overlapping the write set so a read still sees the latest value"
    correct: true
  - text: "W = 3, R = 1: a write must reach every node, which is the opposite of never blocking"
    correct: false
  - text: "W = 1, R = 1: fast on both sides, and R + W > N still holds at N = 3"
    correct: false
  - text: "R and W do not matter once N is fixed; availability depends only on the number of nodes"
    correct: false
explain: "N, R and W are per-workload dials. To make writes almost never block, set W low (W = 1); the cost moves to reads, so R rises to keep the overlap R + W > N, here R = 3. The overlap is a counting argument: a write touches W of N nodes and a read asks R of the same N, so if R + W > N the two sets must share a node and the read is guaranteed to see at least one copy of the latest write. W = 1, R = 1 at N = 3 gives R + W = 2, which is not greater than 3, so reads can miss the latest write -- a legitimate but weaker setting."
```

## Practice

```task
id: dx-preference-and-quorum
title: "Route a key and read your write back"
goal: |
  The setup has built a network `dxnet` with four replica containers `d1`, `d2`, `d3`, `d4` (each a
  tiny key-value server on port 9000) and a coordinator `dcoord`, all reachable, and a fresh evidence
  file. Your job is the Dynamo data path for the key `order:77` with `N = 3`, `W = 2`, `R = 2`.

  1. Compute the preference list: hash each node name and the key with `sha256sum` cut to 8 hex
     characters, sort the nodes by their hash, and take the first three distinct nodes whose hash is
     at or after the key's hash, wrapping around the ring. Write them, one per line, to
     `/home/learner/pref.txt`.
  2. Do a quorum write of version `9` value `blue` to the preference list, stopping once `W = 2`
     nodes have acknowledged. Capture `cap wrote ver=9 acks=<number of acks>`.
  3. Do a quorum read of `R = 2` nodes from the same preference list, keep the highest version and its
     value, and capture `cap readback ver=<version> val=<value>`.

  The order nodes answer in is a race, so assert on the captured evidence, not on a live read.
folder: /home/learner
hints:
  - "Build the ring once: `for n in d1 d2 d3 d4; do echo \"$(printf '%s' $n | sha256sum | cut -c1-8) $n\"; done | sort > /tmp/ring.txt`."
  - "Walk with wraparound by listing the ring twice and taking distinct nodes: `{ cat /tmp/ring.txt; cat /tmp/ring.txt; } | awk -v kh=$kh 'NR<=4 && $1>=kh {print $2} NR>4 {print $2}' | awk '!seen[$0]++' | head -3`."
  - "A write is `docker exec dcoord sh -c \"echo 'W 9 blue' | timeout 3 socat -t1 - TCP:$n:9000\"`; count a non-empty reply as an ack and stop the loop at 2."
  - "`cap wrote ver=9 acks=2` and `cap readback ver=9 val=blue` write the evidence the checks read back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f d1 d2 d3 d4 dcoord >/dev/null 2>&1
  docker network rm dxnet >/dev/null 2>&1
  cat > /tmp/dkv.sh <<'EOF'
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
  chmod +x /tmp/dkv.sh
  docker network create dxnet >/dev/null
  for n in d1 d2 d3 d4; do
    docker run -d --name $n --network dxnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/dkv.sh $n:/kv.sh
    docker exec $n sh -c 'echo "0 _" > /tmp/kv'
    docker exec -d $n socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh
  done
  docker run -d --name dcoord --network dxnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for "docker exec dcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:d1:9000'" --timeout 30
checks:
  - name: "the preference list has exactly three distinct nodes"
    run: cd /home/learner && test -s pref.txt && sort -u pref.txt | wc -l | tr -d ' '
    expect: "3"
  - name: "the preference list nodes are all real replicas"
    run: cd /home/learner && grep -vxE 'd1|d2|d3|d4' pref.txt | wc -l | tr -d ' '
    expect: "0"
  - name: "the write reached a quorum of two"
    run: assert-evidence wrote --where acks=2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the quorum read saw the version it wrote"
    run: assert-evidence readback --where ver=9 >/dev/null && assert-evidence readback --where val=blue >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner
  tok() { printf '%s' "$1" | sha256sum | cut -c1-8; }
  for n in d1 d2 d3 d4; do echo "$(tok $n) $n"; done | sort > /tmp/ring.txt
  kh=$(tok "order:77")
  { cat /tmp/ring.txt; cat /tmp/ring.txt; } \
    | awk -v kh="$kh" 'NR<=4 && $1>=kh {print $2} NR>4 {print $2}' \
    | awk '!seen[$0]++' | head -3 > pref.txt
  acks=0
  for n in $(cat pref.txt); do
    [ "$acks" -ge 2 ] && break
    r=$(docker exec dcoord sh -c "echo 'W 9 blue' | timeout 3 socat -t1 - TCP:$n:9000" 2>/dev/null)
    [ -n "$r" ] && acks=$((acks+1))
  done
  cap wrote ver=9 acks=$acks
  best=-1; bestval=""; got=0
  for n in $(cat pref.txt); do
    [ "$got" -ge 2 ] && break
    resp=$(docker exec dcoord sh -c "echo R | timeout 3 socat -t1 - TCP:$n:9000" 2>/dev/null)
    [ -z "$resp" ] && continue
    got=$((got+1)); v=${resp%% *}
    [ "$v" -gt "$best" ] && { best=$v; bestval=${resp#* }; }
  done
  cap readback ver=$best val=$bestval
```

Dynamo is a design you can hold in your head: hash to a preference list, quorum over it, and defer
every consistency problem you created by never blocking a write. The two lessons that follow are the
deferral made concrete -- how divergent versions are kept apart and surfaced, and how replicas that
drifted are reconciled without shipping the whole dataset.
