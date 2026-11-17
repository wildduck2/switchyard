---
id: quorums-are-not-linearizable
title: "Quorums are not linearizable"
summary: "A strict quorum satisfies R + W > N and can still be non-linearizable with no concurrency anomaly and no failure in sight. While a write is propagating replica by replica, one reader's quorum catches the new value and a strictly later reader's quorum catches only the old one, so a read returns new and the next read returns old -- which no single-copy register could ever do. This lesson reproduces that history deterministically on real replicas, names why the overlap argument does not rescue it, and then adds synchronous read repair -- the ABD technique -- to close the gap, showing the latency it costs. The takeaway: a quorum buys staleness-bounded reads, not linearizability, unless every read writes back what it saw."
minutes: 34
objectives:
  - "State why a strict quorum is not linearizable even with R + W > N, a completed-in-the-limit write, and no concurrent writers"
  - "Reproduce a history where one read returns the new value and a strictly later read returns the old value"
  - "Explain why that history is non-linearizable but still allowed by the quorum, and why the overlap argument does not cover a write in flight"
  - "Add synchronous read repair (write-back) so a read makes its value durable before returning, and show the later read now sees it"
  - "Say what that costs -- every read becomes a write to the stale replicas -- and capture the before and after as evidence"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 9: Consistency and Consensus (Linearizability and quorums)"
    url: https://dataintensive.net/
  - title: "Sharing Memory Robustly in Message-Passing Systems (Attiya, Bar-Noy, Dolev, 1995)"
    url: https://groups.csail.mit.edu/tds/papers/Attiya/JACM-abd.pdf
resources:
  - title: "Jepsen -- consistency models"
    url: https://jepsen.io/consistency
    kind: reference
  - title: "Peter Bailis -- Linearizability versus Serializability"
    url: https://www.bailis.org/blog/linearizability-versus-serializability/
    kind: article
---

The first lesson proved the overlap is forced for completed writes. The second showed failed and
concurrent writes slipping through the gaps in the word "completed." This lesson closes the harder
claim, the one that catches careful engineers who think they have avoided those gaps: a strict quorum
with `R + W > N`, with no write ever reported failed and no two writes ever concurrent, is *still not
linearizable*. There is nothing left to blame -- no partial write, no conflict, no clock -- and the
store can still return a value and then un-return it on the next read.

Linearizability is the property that the store behaves like a single copy of the data with atomic
operations: once any read observes a new value, every later read -- later in real wall-clock time --
must also observe that value or something newer. A value, once seen, cannot be unseen. That is the bar
a quorum fails to clear, and the reason is the thing the overlap theorem quietly assumed away: a write
does not land on all `W` replicas at the same instant. It propagates. For a window of time the write
is *in flight* -- present on some replicas, absent on others -- and during that window two reads can
form two different, legal quorums and come to opposite conclusions.

## The history that no single copy could produce

Three replicas, `N = 3`, all holding version 1, value `old`. A client begins a write of version 2,
value `new`, with `W = 2`. The write reaches `r1` first; it has not yet reached `r2`. It will, in a
moment, and then the write completes -- but right now it is in flight.

```mermaid
sequenceDiagram
  participant W as writer
  participant R1 as r1
  participant R2 as r2
  participant R3 as r3
  participant A as reader A
  participant B as reader B
  Note over R1,R3: all at version 1 (old)
  W->>R1: W 2 new  (reaches r1 first)
  Note over R1: r1 = 2 new; r2, r3 still old
  A->>R1: read
  A->>R2: read
  Note over A: quorum {r1,r2} = {2 new, 1 old}<br/>returns NEW
  B->>R2: read
  B->>R3: read
  Note over B: quorum {r2,r3} = {1 old, 1 old}<br/>returns OLD  (B is strictly after A)
```

Reader A does a quorum read with `R = 2` over `{r1, r2}`. It sees version 2 on `r1` and version 1 on
`r2`, takes the highest, and returns `new`. Reader B, starting *after* A has finished, does a quorum
read with `R = 2` over `{r2, r3}`. Neither of those replicas has the write yet, so B sees version 1
twice and returns `old`. A read returned `new`; a strictly later read returned `old`. No single copy
of the data could do that, so the history is not linearizable -- and every operation obeyed `R + W > N`
to the letter.

Build it and watch. The socat replica is the same one-value server from the previous lessons; here
nothing shapes the network, so a plain `nicolaka/netshoot` is enough.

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
$ docker network create lnet
9811f8846c770717a0b6c703b84d9d145778c34884f61c12716bba63df9867d0
$ for r in r1 r2 r3; do \
    docker run -d --name $r --network lnet nicolaka/netshoot:v0.13 sleep infinity; \
    docker cp /tmp/kv.sh $r:/kv.sh; \
    docker exec $r sh -c 'echo "1 old" > /tmp/kv'; \
    docker exec -d $r socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh; \
  done
c8efab4deaf9b4606670e23b1dd6ca54a17ecae085c1f367a8bde029094e5b76
Successfully copied 278B (transferred 2.05kB) to r1:/kv.sh
400e817db22522e7bca065710bbaf628530cdcf4994accb60b687ae4f9f7a376
Successfully copied 278B (transferred 2.05kB) to r2:/kv.sh
a53d49556a6f0ab1009cfeda7f7032cf941fbbbb6bd6b0acdaaedf6eb84f2210
Successfully copied 278B (transferred 2.05kB) to r3:/kv.sh
$ docker run -d --name coord --network lnet nicolaka/netshoot:v0.13 sleep infinity
f199aa0459bbf0ab242fe83232e58376233cc92f6121720f05bdf9c902f4a04d
```

Poll for readiness rather than sleeping:

```console runnable
$ wait-for "docker exec coord sh -c 'echo R | timeout 3 socat -t1 - TCP:r1:9000'" --timeout 30
```

Now put the write in flight: apply version 2 `new` to `r1` only. This is not a failed write and not a
concurrent write -- it is a perfectly ordinary write a few milliseconds into its propagation, caught
mid-step:

```console runnable
$ docker exec coord sh -c "echo 'W 2 new' | timeout 3 socat -t1 - TCP:r1:9000"
ACK 2 new
$ for r in r1 r2 r3; do printf '%s: ' "$r"; docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000"; done
r1: 2 new
r2: 1 old
r3: 1 old
```

Reader A's quorum over `{r1, r2}` catches the new value:

```console runnable
$ a=-1
$ for r in r1 r2; do \
    resp=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null); \
    v=${resp%% *}; [ "$v" -gt "$a" ] && a=$v; \
  done
$ echo "reader A (R=2 over r1,r2): ver=$a"
reader A (R=2 over r1,r2): ver=2
```

Reader B, strictly afterward, forms its quorum over `{r2, r3}` and sees only the old value:

```console runnable
$ b=-1
$ for r in r2 r3; do \
    resp=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null); \
    v=${resp%% *}; [ "$v" -gt "$b" ] && b=$v; \
  done
$ echo "reader B (R=2 over r2,r3): ver=$b  -- A saw $a, B saw $b"
reader B (R=2 over r2,r3): ver=1  -- A saw 2, B saw 1
```

A saw version 2, B saw version 1, and B ran after A finished. That is the non-linearizable history,
reproduced with nothing but a write that had not finished spreading. The overlap theorem does not save
you because its premise was a *completed* write -- one already on `W` replicas. During propagation the
write is on one replica, so there is no `W`-sized write set yet for a read set to be forced to meet.
Each reader's quorum is valid; they simply overlap *different* parts of a cluster that is momentarily
inconsistent with itself.

## Why "highest version wins" is not enough

It is tempting to think the reconciliation rule fixes this -- A took the highest version, so surely
freshness propagates. It does not, and the reason is that reading does not change anything. A's read
discovered version 2 on `r1` and returned it, but it left `r2` and `r3` exactly as it found them. The
knowledge that version 2 exists lived only in A's response and then evaporated. B, reading a different
pair, had no way to learn what A had learned. In a linearizable store the act of observing a value
makes it the established present for everyone who comes later; in a plain quorum read, observing a
value tells only the observer.

```mermaid
stateDiagram-v2
  [*] --> InFlight: write on r1 only
  InFlight --> ReadNew: reader A quorum {r1,r2} returns new
  ReadNew --> ReadOld: reader B quorum {r2,r3} returns old
  ReadOld --> NotLinearizable: new then old,<br/>B strictly after A
  InFlight --> RepairNew: reader A writes back to its read set
  RepairNew --> ReadNew2: reader B quorum {r2,r3} now returns new
  ReadNew2 --> Linearizable: once seen, stays seen
```

## The fix, and what it costs

The repair is to make a read *leave its value behind*. Before returning, a read writes the newest
version it found back to every replica in its read set that was behind -- and, in the full technique,
waits for a write quorum to acknowledge that write-back before it returns to the caller. This is the
read phase of the ABD algorithm, the classic construction that turns a quorum register into a
linearizable one. The effect is exactly the property we were missing: once a read has observed a new
value, it has planted that value on a quorum, so any later read is forced to see it.

Rebuild the in-flight state and let reader A repair as it reads. A reads `{r1, r2}`, finds version 2
on `r1`, and writes version 2 back to `r2` before it returns:

```console runnable
$ docker exec coord sh -c "echo 'W 1 old' | timeout 3 socat -t1 - TCP:r2:9000" >/dev/null
$ docker exec coord sh -c "echo 'W 1 old' | timeout 3 socat -t1 - TCP:r3:9000" >/dev/null
$ a=-1; aval=""
$ for r in r1 r2; do \
    resp=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null); \
    v=${resp%% *}; d=${resp#* }; [ "$v" -gt "$a" ] && { a=$v; aval=$d; }; \
  done
$ for r in r1 r2; do docker exec coord sh -c "echo 'W $a $aval' | timeout 3 socat -t1 - TCP:$r:9000" >/dev/null; done
$ echo "reader A returned ver=$a and wrote it back to its read set"
reader A returned ver=2 and wrote it back to its read set
```

Now reader B forms the same `{r2, r3}` quorum it formed before. Last time it saw only `old`; this time
`r2` carries the value A planted, so B sees `new`:

```console runnable
$ b=-1
$ for r in r2 r3; do \
    resp=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null); \
    v=${resp%% *}; [ "$v" -gt "$b" ] && b=$v; \
  done
$ echo "reader B (R=2 over r2,r3) after read repair: ver=$b"
reader B (R=2 over r2,r3) after read repair: ver=2
```

B now returns version 2. Once A observed `new`, A made `new` durable on a quorum, so B could not go
back to `old`. The history is linearizable for this interleaving, and the mechanism that bought it is
visible in the extra writes A had to perform.

That is the cost, and it is not small. Every read is now also a write to the replicas that were behind
-- extra round trips, extra load, and a read that can be as slow as a write. Reads were supposed to be
the cheap path; linearizability makes them pay the write tax. Dynamo-style stores therefore do read
repair *asynchronously* by default: the read returns immediately and the write-back happens in the
background, which keeps reads fast and leaves the store non-linearizable, exactly the behaviour you
saw first. You get to choose, per workload, whether a read waits to make its value stick. There is no
setting that gives you linearizable reads for free, because the thing you are buying is precisely the
work of propagating what you read.

And even synchronous read repair only makes a single-key register linearizable. It does nothing for a
read that spans two keys, or a read-modify-write that must exclude other writers -- those need the
total-order broadcast and consensus of the lessons ahead. A linearizable register is the floor of
strong consistency, not the whole building, and a quorum does not reach even that floor on its own.

```console runnable
$ docker rm -f r1 r2 r3 coord
r1
r2
r3
coord
$ docker network rm lnet
lnet
```

```quiz
id: qnl-why-not
question: "A store runs a strict quorum, R + W > N, with no failed writes and no concurrent writers. Why can it still be non-linearizable?"
options:
  - text: "A write propagates replica by replica, and during that window two reads can form different valid quorums -- one catching the new value, a strictly later one catching only the old -- which no single copy could do"
    correct: true
  - text: "It cannot: R + W > N with no concurrency and no failures is exactly the definition of linearizability"
    correct: false
  - text: "Because the version counter overflows after enough writes and wraps to an older value"
    correct: false
  - text: "Because reads are always served from a cache that lags the replicas"
    correct: false
explain: "The overlap theorem assumes a completed write -- one already on W replicas. A write does not reach all W replicas instantaneously; for a propagation window it sits on fewer, and there is no W-sized write set yet to force an overlap with. Two reads during that window can pick different valid quorums and legitimately disagree, so a read returns new and a strictly later read returns old. Linearizability forbids exactly that: once a value is observed, it cannot be unobserved. The quorum never promised this; it promised a completed write is present in a read set, which is a weaker and different thing."
```

```quiz
id: qnl-read-repair
question: "What does synchronous read repair (the ABD read phase) change, and why does it restore linearizability for a single key?"
options:
  - text: "A read writes the newest value it found back to a quorum before returning, so once any read observes the new value it is durable on a quorum and every later read is forced to see it"
    correct: true
  - text: "It makes writes faster by skipping the slow replicas, so propagation finishes before any read runs"
    correct: false
  - text: "It adds a lock on the key so only one reader at a time can run, serialising all access"
    correct: false
  - text: "It caches the read result on the coordinator so repeated reads return the same value"
    correct: false
explain: "A plain read observes a value and leaves the replicas untouched, so its knowledge evaporates when it returns and a later read of a different quorum can go backward. Read repair makes the read plant what it saw: it writes the newest version back to the stale replicas in its read set and waits for a write quorum before returning. That is the missing step -- observing a value now establishes it for everyone later, which is exactly what linearizability requires. It works for a single-key register; multi-key or read-modify-write operations still need consensus."
```

```quiz
id: qnl-cost
question: "Why do Dynamo-style stores perform read repair asynchronously by default, and what is the consequence?"
options:
  - text: "Synchronous repair turns every read into a write to the stale replicas, so reads pay the write cost; doing it in the background keeps reads fast but leaves the store non-linearizable"
    correct: true
  - text: "Asynchronous repair is strictly better -- it is both faster and linearizable, so there is no trade-off"
    correct: false
  - text: "Synchronous repair corrupts data under concurrency, so it must be deferred to a quiet period"
    correct: false
  - text: "Asynchronous repair is required because replicas cannot accept writes during a read"
    correct: false
explain: "Linearizability from a quorum costs the write-back: the read must propagate what it saw to a quorum and wait for it, so a read becomes as expensive as a write. That defeats the usual reason reads are the cheap, high-volume path, so stores default to repairing in the background -- the read returns immediately and the stale replicas catch up later. The consequence is the non-linearizable behaviour reproduced at the start of the lesson: fast reads that can go backward during a propagation window. The choice is a genuine trade, not an oversight; there is no free linearizable read."
```

## Practice

```task
id: xq-new-then-old
title: "Make a read return new, then old"
goal: |
  The setup has built a network `lxnet` with three socat replicas `lr1`, `lr2`, `lr3`, all at version
  `1` value `old`, and a coordinator `lcoord`. The evidence file is fresh. No network shaping is
  involved; you control the state by choosing which replicas a write touches.

  Produce a non-linearizable history by hand.

  1. Put a write in flight: apply `W 2 new` to `lr1` only, leaving `lr2` and `lr3` at `1 old`.
  2. Reader A: quorum read with R = 2 over `lr1` then `lr2`, keep the highest version. Capture it as
     `cap reader who=A ver=<v>`.
  3. Reader B: quorum read with R = 2 over `lr2` then `lr3`, keep the highest version. Capture it as
     `cap reader who=B ver=<v>`.

  Reader A must return the new version and reader B the old one, which is the history no single copy
  could produce. Capture each reader's result rather than asserting on a live read.
hints:
  - "Apply the in-flight write to just one replica: `docker exec lcoord sh -c \"echo 'W 2 new' | timeout 3 socat -t1 - TCP:lr1:9000\"`."
  - "A quorum read: read each replica in the set, split the response on the space, keep the larger version."
  - "`cap reader who=A ver=2` and `cap reader who=B ver=1` record the two reads."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f lr1 lr2 lr3 lcoord >/dev/null 2>&1
  docker network rm lxnet >/dev/null 2>&1
  cat > /tmp/lkv.sh <<'EOF'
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
  chmod +x /tmp/lkv.sh
  docker network create lxnet >/dev/null
  for r in lr1 lr2 lr3; do
    docker run -d --name $r --network lxnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/lkv.sh $r:/kv.sh
    docker exec $r sh -c 'echo "1 old" > /tmp/kv'
    docker exec -d $r socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh
  done
  docker run -d --name lcoord --network lxnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for "docker exec lcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:lr1:9000'" --timeout 30
checks:
  - name: "reader A caught the new value (version 2)"
    run: assert-evidence reader --where who=A >/dev/null && assert-evidence reader --where ver=2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "reader B, strictly later, saw only the old value (version 1)"
    run: assert-evidence reader --where who=B >/dev/null && assert-evidence reader --where ver=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the write really reached only lr1"
    run: docker exec lcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:lr2:9000' | cut -d' ' -f1
    expect: "1"
    within: 15
solution: |
  docker exec lcoord sh -c "echo 'W 2 new' | timeout 3 socat -t1 - TCP:lr1:9000" >/dev/null
  a=-1
  for r in lr1 lr2; do
    resp=$(docker exec lcoord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null)
    v=${resp%% *}; [ "$v" -gt "$a" ] && a=$v
  done
  cap reader who=A ver=$a
  b=-1
  for r in lr2 lr3; do
    resp=$(docker exec lcoord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null)
    v=${resp%% *}; [ "$v" -gt "$b" ] && b=$v
  done
  cap reader who=B ver=$b
```

```task
id: xq-read-repair-fixes-it
title: "Add read repair and close the gap"
goal: |
  The setup has rebuilt `lxnet` with replicas `lr1`, `lr2`, `lr3` and coordinator `lcoord`, and has
  already put a write in flight: `lr1` holds version `2` value `new`, while `lr2` and `lr3` hold
  version `1` value `old`. The evidence file is fresh.

  Repeat reader A's quorum, but this time repair as you read, and show reader B then sees the new
  value.

  1. Reader A: quorum read with R = 2 over `lr1` then `lr2`, keeping the highest version and its value.
     Then write that version and value back to both replicas in the read set (`lr1` and `lr2`) before
     finishing. Capture the result as `cap repaired who=A ver=<v>`.
  2. Reader B: quorum read with R = 2 over `lr2` then `lr3`, keep the highest version. Capture it as
     `cap repaired who=B ver=<v>`.

  After A's write-back, reader B must return the new version -- once seen, it stays seen. Capture each
  read rather than asserting live.
hints:
  - "Capture A's winning version into one variable and its value into another, then loop over `lr1 lr2` writing `W <ver> <val>` to each."
  - "The write-back uses the same socat write the server already understands: `echo 'W 2 new' | socat ... TCP:lr2:9000`."
  - "`cap repaired who=A ver=2` then `cap repaired who=B ver=2` once B sees the planted value."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f lr1 lr2 lr3 lcoord >/dev/null 2>&1
  docker network rm lxnet >/dev/null 2>&1
  cat > /tmp/lkv.sh <<'EOF'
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
  chmod +x /tmp/lkv.sh
  docker network create lxnet >/dev/null
  for r in lr1 lr2 lr3; do
    docker run -d --name $r --network lxnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/lkv.sh $r:/kv.sh
    docker exec $r sh -c 'echo "1 old" > /tmp/kv'
    docker exec -d $r socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh
  done
  docker run -d --name lcoord --network lxnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for "docker exec lcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:lr1:9000'" --timeout 30
  docker exec lcoord sh -c "echo 'W 2 new' | timeout 3 socat -t1 - TCP:lr1:9000" >/dev/null
checks:
  - name: "reader A returned the new value"
    run: assert-evidence repaired --where who=A >/dev/null && assert-evidence repaired --where ver=2 --min 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "reader B, after read repair, also sees the new value"
    run: assert-evidence repaired --where who=B >/dev/null && assert-evidence repaired --where ver=2 --min 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "read repair planted the new value on lr2"
    run: docker exec lcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:lr2:9000' | cut -d' ' -f1
    expect: "2"
    within: 15
solution: |
  a=-1; aval=""
  for r in lr1 lr2; do
    resp=$(docker exec lcoord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null)
    v=${resp%% *}; d=${resp#* }; [ "$v" -gt "$a" ] && { a=$v; aval=$d; }
  done
  for r in lr1 lr2; do
    docker exec lcoord sh -c "echo 'W $a $aval' | timeout 3 socat -t1 - TCP:$r:9000" >/dev/null
  done
  cap repaired who=A ver=$a
  b=-1
  for r in lr2 lr3; do
    resp=$(docker exec lcoord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null)
    v=${resp%% *}; [ "$v" -gt "$b" ] && b=$v
  done
  cap repaired who=B ver=$b
```

A strict quorum gives you a read that is never *too* stale -- bounded by the slowest replica your read
set can reach -- but it does not give you a read that cannot go backward, which is what linearizability
demands. The gap is the propagation window, and the only way to close it is to make reads do the work
of writes, planting what they see on a quorum before they return. That costs you the cheap read, and
it still only buys a single-key register. To get strong consistency across keys and operations, you
need something that orders every operation the same way for everyone, which is total-order broadcast
and the consensus it rests on -- the next part of the course.
