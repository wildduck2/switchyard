---
id: quorum-reads-and-writes
title: "Quorum reads and writes"
summary: "A leaderless store has no leader to serialize writes: the client talks to several replicas directly, declares a write done once W of them acknowledge, and reads from R of them at once. The rule that makes this safe is R + W > N, which forces the read set and the write set to overlap on at least one replica, so a read always touches a replica that saw the latest write. This lesson builds three replicas as real network services, runs a quorum write and a quorum read over them with netsim cutting links, and then breaks the rule to produce a stale read on purpose. You will see why the overlap guarantees a fresh version is present in the response, why that is weaker than it sounds, and why the client still has to pick the newest version itself."
minutes: 36
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Define N, W and R for a leaderless store, and what a quorum write and a quorum read actually do"
  - "Explain why R + W > N forces the read set and the write set to overlap on at least one replica"
  - "Run a quorum over real containers: write to W replicas and read from R, with netsim cutting some links"
  - "Produce a stale read when R + W <= N, where the read set misses every replica that took the write"
  - "Say why the overlap guarantees a fresh version is present but not that the read is linearizable"
  - "Capture each replica's acknowledgement as evidence and assert the overlap invariant, never a timing value"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 6: Replication (Leaderless)"
    url: https://dataintensive.net/
  - title: "Dynamo: Amazon's Highly Available Key-value Store (DeCandia et al., 2007)"
    url: https://www.allthingsdistributed.com/files/amazon-dynamo-sosp2007.pdf
resources:
  - title: "Riak -- Replication Properties (N, R, W)"
    url: https://docs.riak.com/riak/kv/latest/developing/app-guide/replication-properties/index.html
    kind: reference
  - title: "Jepsen -- consistency models"
    url: https://jepsen.io/consistency
    kind: reference
---

The two previous parts had a leader. One node decided the order of writes, and every other node copied
that order. The whole difficulty was keeping the followers close to the leader and surviving the
leader's death. Leaderless replication throws the leader away. There is no node whose job is to put
writes in order; the client sends each write to *several* replicas at once and sends each read to
*several* replicas at once, and the replicas never talk to a boss because there is no boss.

This is the Dynamo design, and it is what Cassandra and Riak and Voldemort are built on. It buys one
thing above all others: there is no leader to fail over, so a write does not stop when any single node
dies. It pays for that with a harder client. The client, or a coordinator node acting for it, now has
to decide how many replicas must answer before a write counts, how many must answer before a read
counts, and what to do when the replicas it reads disagree. Those three decisions are `N`, `W` and
`R`, and getting the arithmetic between them right is the whole of this lesson.

## N, W and R

`N` is how many copies of each key the system keeps -- the replication factor. Say `N = 3`: every key
lives on three replicas. `N` is a property of the data, fixed when you lay the cluster out.

`W` is how many of those `N` replicas must acknowledge a write before the client calls the write
successful. The client sends the write to all `N` (all the ones it can reach), and waits for the first
`W` acknowledgements. If fewer than `W` come back, the write is reported as failed -- even though some
replicas may have stored it.

`R` is the same idea for reads: the client asks all `N` replicas and waits for the first `R` to
respond, then looks at what they returned. Because different replicas can hold different versions of
the same key, the client gets back a *set* of answers and has to reconcile them -- here, by taking the
one with the highest version.

```mermaid
flowchart TB
  C["client / coordinator"]
  C -->|"write v, wait for W acks"| R1["replica 1"]
  C --> R2["replica 2"]
  C --> R3["replica 3"]
  R1 -. "ack" .-> C
  R2 -. "ack" .-> C
  R3 -. "(slow / unreachable)" .-> C
```

The write goes to everyone; the client just does not wait for everyone. With `N = 3` and `W = 2`, a
write is done as soon as two replicas have it, and the third can catch up later or never -- which is
exactly the situation the next two lessons repair. The same holds for reads with `R = 2`: two answers
are enough to return, and the third replica's possibly-fresher or possibly-staler value is simply not
consulted.

## The rule: R + W > N

Here is the question the whole design turns on. If a write only needs `W` replicas and a read only
needs `R` replicas, how can a read be sure it saw the latest write? It cannot read every replica -- it
stopped at `R`. The write did not reach every replica -- it stopped at `W`. So the read set and the
write set are each a subset of the `N` replicas, and the danger is that they are *disjoint*: the read
happens to ask exactly the replicas that never took the write.

The defence is pure counting. If `W` replicas took the write and `R` replicas answer the read, and

```
R + W > N
```

then the two sets cannot be disjoint. There are only `N` replicas to go around, and `R + W` of them
have been claimed; if that total is more than `N`, at least one replica was claimed by *both* -- it
took the write and it answered the read. That replica carries the latest version into the read's
response. The client still has to notice it is the latest, by comparing versions, but it is *there*.

```mermaid
flowchart LR
  subgraph N["N = 3 replicas"]
    A["replica 1"]
    B["replica 2"]
    D["replica 3"]
  end
  W["write set W=2:<br/>replicas 1,2"] --- A
  W --- B
  Rd["read set R=2:<br/>replicas 2,3"] --- B
  Rd --- D
  B:::overlap
  classDef overlap fill:#2563eb,color:#fff;
```

Replica 2 is in both sets. With `N = 3`, `W = 2`, `R = 2`, the totals are `2 + 2 = 4 > 3`, so an
overlap is forced no matter *which* two replicas the write landed on and *which* two the read asks.
That is the canonical Dynamo-style quorum, and it is the default worth memorising: three copies, a
majority to write, a majority to read.

The pigeonhole works for any split. `W = N` and `R = 1` overlaps (every write is everywhere, so one
read finds it). `W = 1` and `R = N` overlaps the other way. `W = 2, R = 2, N = 3` is the balanced
middle. What does *not* overlap is `W = 1, R = 1, N = 3`: `1 + 1 = 2`, which is not greater than `3`,
so the one replica you wrote and the one replica you read can easily be different replicas, and the
read sees nothing of your write. We will do exactly that on purpose at the end.

## Build three replicas you can actually cut off

Everything in this part runs on real containers, because the point of leaderless replication is what
happens when the network between a client and some replicas fails, and you cannot cut a network you do
not have. Each replica is a tiny key-value server: it holds one value and a version number, it answers
`R` by printing `version value`, and it answers `W version value` by storing that value if its
version is at least as high as what it already has. That last rule -- take the write only if it is not
older than mine -- is how a replica refuses to go backwards.

The server is `socat`, which turns a line of input on a TCP port into a call to a small shell handler,
forking a fresh handler per connection. The replicas and the coordinator all run the
`nicolaka/netshoot` image, which carries `tc` and `iptables` so `netsim` can shape and cut the links
between them, and they launch with `--cap-add NET_ADMIN` so those tools are allowed to run. This is
the handler, written to the host once and copied into each replica:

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
```

Now stand up three replicas and a coordinator on a network of their own. The coordinator holds no data;
it is the process that talks to replicas on the client's behalf, which in a real Dynamo cluster is any
node the client happened to contact.

```console runnable
$ docker network create qnet
c3c69b892be0451f14005c6dc2822de27ad604809fd56a6c22786f52f42e3440
$ for r in r1 r2 r3; do \
    docker run -d --name $r --network qnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity; \
    docker cp /tmp/kv.sh $r:/kv.sh; \
    docker exec $r sh -c 'echo "0 _" > /tmp/kv'; \
    docker exec -d $r socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh; \
  done
8031d1bd9124dd521bc7329a8a4f3110ef1739c366545fc0f2acadc77e61dba8
Successfully copied 278B (transferred 2.05kB) to r1:/kv.sh
f7023f3e7a8c86db86fd20c1e74cd694e88aebd066d384888bbe3ec2900d1d62
Successfully copied 278B (transferred 2.05kB) to r2:/kv.sh
589ff1eb4fc8be641d67574b27642af6b79a1c404cad3415805d554b85e36d5a
Successfully copied 278B (transferred 2.05kB) to r3:/kv.sh
$ docker run -d --name coord --network qnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
b9240ccf1b53a5f932b67ae702bc0a235434a81970318044e17268a457529549
```

Never assume a service is up. Poll for it with a bounded wait that fails loudly instead of hanging:

```console runnable
$ wait-for "docker exec coord sh -c 'echo R | timeout 3 socat -t1 - TCP:r1:9000'" --timeout 30
```

A read from the coordinator to one replica is one line in and one line out. All three start empty, at
version 0:

```console runnable
$ for r in r1 r2 r3; do \
    printf '%s: ' "$r"; \
    docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000"; \
  done
r1: 0 _
r2: 0 _
r3: 0 _
```

## A quorum write, then a quorum read

Write version 1 of the key with value `apple`, and require `W = 2` acknowledgements. The coordinator
sends the write to all three replicas and counts the acks. With the network intact, all three ack, and
two would have been enough:

```console runnable
$ acks=0
$ for r in r1 r2 r3; do \
    if docker exec coord sh -c "echo 'W 1 apple' | timeout 3 socat -t1 - TCP:$r:9000" >/dev/null 2>&1; then \
      acks=$((acks+1)); \
    fi; \
  done
$ echo "write acks: $acks (need W=2)"
write acks: 3 (need W=2)
```

A quorum read with `R = 2` asks all three and stops caring once two have answered, then keeps the
answer with the highest version. Here every replica has version 1, so there is nothing to reconcile:

```console runnable
$ got=0; best=-1; bestval=""
$ for r in r1 r2 r3; do \
    [ "$got" -ge 2 ] && break; \
    resp=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null) || continue; \
    got=$((got+1)); v=${resp%% *}; d=${resp#* }; \
    [ "$v" -gt "$best" ] && { best=$v; bestval=$d; }; \
  done
$ echo "read (R=$got): ver=$best val=$bestval"
read (R=2): ver=1 val=apple
```

## Now cut a replica out of the write

This is where the leader's absence starts to show. Partition the coordinator away from `r3` only, so
`r3` cannot hear the next write. `netsim partition` drops traffic in both directions between the two
named containers and leaves every other link alone:

```console runnable
$ netsim partition coord r3
netsim: partitioned coord<->r3
```

Write version 2 with value `banana`, still requiring `W = 2`. The coordinator reaches `r1` and `r2`
but not `r3`; two acks is a quorum, so the write *succeeds* even though a third of the replicas never
heard it:

```console runnable
$ acks=0
$ for r in r1 r2 r3; do \
    if docker exec coord sh -c "echo 'W 2 banana' | timeout 3 socat -t1 - TCP:$r:9000" >/dev/null 2>&1; then \
      acks=$((acks+1)); \
    fi; \
  done
$ echo "write acks: $acks (need W=2)"
write acks: 2 (need W=2)
```

The replicas now disagree. `r1` and `r2` hold version 2; `r3`, still partitioned, holds version 1. A
leaderless store lives with this disagreement rather than preventing it:

```console runnable
$ netsim heal coord r3
netsim: healed coord<->r3
$ for r in r1 r2 r3; do \
    printf '%s: ' "$r"; \
    docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000"; \
  done
r1: 2 banana
r2: 2 banana
r3: 1 apple
```

Even after healing, `r3` is stale -- healing the wire does not carry the write it missed. But a quorum
read with `R = 2` still returns the latest value, because `2 + 2 = 4 > 3` forces the read to touch at
least one of `r1`/`r2`. Read it, and the highest version wins:

```console runnable
$ got=0; best=-1; bestval=""
$ for r in r1 r2 r3; do \
    [ "$got" -ge 2 ] && break; \
    resp=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null) || continue; \
    got=$((got+1)); v=${resp%% *}; d=${resp#* }; \
    [ "$v" -gt "$best" ] && { best=$v; bestval=$d; }; \
  done
$ echo "quorum read (R=$got): ver=$best val=$bestval"
quorum read (R=2): ver=2 val=banana
```

Sit with what just happened. One replica holds an old value and will keep serving it to anyone who
asks it alone. The quorum read is correct not because every replica is correct, but because the read
set and the write set were forced to share a replica, and the client knew to prefer the higher version.
The freshness lives in the *arithmetic and the reconciliation*, not in any one node.

## Break the rule and read something stale

To see the rule earn its keep, drop below it. Set `R = 1`: ask a single replica and trust it. Now
`R + W = 1 + 2 = 3`, which is not greater than `N = 3`, so there is no guarantee of overlap. Ask the
one replica that missed the write:

```console runnable
$ resp=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:r3:9000" 2>/dev/null)
$ echo "R=1 read from r3: $resp"
R=1 read from r3: 1 apple
```

That is a stale read, and nothing is broken -- the system is behaving exactly as `R = 1` asks it to.
`r3` honestly reports the newest value *it* knows. The client chose to believe one replica, and that
replica was behind. The same read against `r1` would have returned version 2. Which replica you happen
to ask is now the difference between fresh and stale, and that is precisely the coin-flip `R + W > N`
exists to remove.

```mermaid
stateDiagram-v2
  [*] --> Fresh: R + W > N
  Fresh --> Fresh: read set overlaps write set,<br/>highest version wins
  [*] --> Maybe: R + W <= N
  Maybe --> Stale: read set missed every<br/>replica that took the write
  Maybe --> Lucky: happened to ask a<br/>replica that had it
```

## What the overlap does and does not promise

It is tempting to read `R + W > N` as "quorum reads are consistent," and that is a trap worth naming
before the next lessons build on it. The overlap guarantees that a replica holding the latest
*completed* write is in your read set. It does not make the store linearizable, and three ordinary
situations show the gap.

A read concurrent with a write can catch some replicas updated and some not; the overlap guarantees the
new version is *present* in the response, but two reads racing the same write can still disagree about
whether the write has happened, which is not what "the latest value, consistently" means. Two writes
that are genuinely concurrent -- neither saw the other -- both get versions, and the "highest version
wins" rule here silently drops one of them; a real store detects the conflict with version vectors and
hands both values back, which is the subject of conflict resolution in the multi-leader part and the
reason production systems do not use a single counter. And the sloppy quorums of the third lesson let a
write count `W` acknowledgements from replicas that are not even the home replicas for the key, at
which point the overlap argument no longer refers to the same `N` and the guarantee lapses by design.

So the rule is a floor, not a ceiling. `R + W > N` buys you "a current version is in the read set,"
which is a great deal more than nothing and a good deal less than consistency. The rest of this module
is about closing the distance: getting the stale replica fixed, and staying available when a strict
quorum cannot be formed at all.

```console runnable
$ docker rm -f r1 r2 r3 coord
r1
r2
r3
coord
$ docker network rm qnet
qnet
```

```quiz
id: qrw-rule
question: "A leaderless store has N = 5. You want every quorum read to be guaranteed to see the latest completed write. Which setting of W and R achieves that with the smallest read fan-out?"
options:
  - text: "W = 3, R = 3, because 3 + 3 = 6 > 5 forces the read set and the write set to share a replica"
    correct: true
  - text: "W = 1, R = 1, because a single replica is enough when writes are fast"
    correct: false
  - text: "W = 5, R = 5, because reading and writing every replica is the only safe choice"
    correct: false
  - text: "W = 2, R = 3, because the read is what matters and 3 is a majority"
    correct: false
explain: "The guarantee is R + W > N, and the overlap is forced only when the totals exceed N. With N = 5 you need R + W >= 6. W = 3, R = 3 meets it (6 > 5) and keeps the read fan-out at the minimum that still overlaps. W = 2, R = 3 gives 5, which is not greater than 5, so the write set (2 replicas) and the read set (3 replicas) can be disjoint and the read misses the write. W = 5, R = 5 overlaps but reads far more than necessary."
```

```quiz
id: qrw-overlap-meaning
question: "With N = 3, W = 2, R = 2, a quorum read returns answers from two replicas: one at version 7 and one at version 5. What does the client do, and why is this correct?"
options:
  - text: "It returns version 7, because the overlap guarantees a replica with the latest completed write is in the read set, and the client reconciles by taking the highest version"
    correct: true
  - text: "It returns version 5, because the older value is the one more replicas agree on"
    correct: false
  - text: "It reports an error, because two replicas disagreeing means the write failed"
    correct: false
  - text: "It averages the two versions, since neither can be trusted alone"
    correct: false
explain: "R + W > N puts a replica that saw the latest write into every read set, but that replica sits next to others that may be behind, so the read returns a set of versions, not a single agreed one. The client's job is reconciliation: here, highest version wins. Disagreement between replicas is normal in a leaderless store, not an error -- it is the expected consequence of writing to only W of N and reading only R of N, and the version number is what lets the client resolve it."
```

```quiz
id: qrw-stale
question: "A system runs N = 3, W = 2, R = 1. A write reached two replicas and was reported successful. A later read asks one replica and gets an old value. Who is at fault?"
options:
  - text: "No one: with R = 1, R + W = 3 is not greater than N = 3, so the read set and write set can be disjoint and a stale read is allowed by the configuration"
    correct: true
  - text: "The replica, which returned a value it should have known was out of date"
    correct: false
  - text: "The write, which should not have been reported successful with only two acks"
    correct: false
  - text: "The network, which must have dropped the read's request to the fresh replicas"
    correct: false
explain: "R = 1 means the read consults a single replica and believes it. R + W = 1 + 2 = 3, which does not exceed N = 3, so there is no forced overlap: the one replica read can easily be a replica the write never reached. The replica answered honestly with the newest value it held; the write was correctly acknowledged by a W = 2 quorum. The stale read is the configuration behaving as specified -- lowering R below the overlap threshold trades freshness for a cheaper, faster read."
```

## Practice

```task
id: qx-quorum-overlap
title: "Force the overlap, then prove it held"
goal: |
  The setup has built a network `qxnet` with three key-value replicas `qr1`, `qr2`, `qr3` (each a
  socat server storing `version value`, all at `0 _`) and a coordinator `qcoord`. It also wrote the
  evidence file fresh.

  Run a Dynamo-style quorum with N = 3, W = 2, R = 2, and capture enough to prove the overlap did its
  job.

  1. Partition `qcoord` away from `qr3` with `netsim partition`, so `qr3` will miss the write.
  2. Write version `5` with value `pear` to all three replicas, requiring W = 2. For each replica,
     capture `cap wack r=<name> ok=1` when it acknowledges and `cap wack r=<name> ok=0` when it does
     not. The write is a success only if at least two replicas acked.
  3. Heal the partition with `netsim heal`.
  4. Do a quorum read with R = 2: ask the replicas in the order `qr1 qr2 qr3`, stop after two answer,
     and keep the highest version seen. Capture the result as `cap qread ver=<highest> n=<answers>`.

  The write quorum, not any one replica, is what makes the read correct, so capture each replica's
  acknowledgement and the read's winning version rather than asserting on timing.
hints:
  - "`netsim partition qcoord qr3` cuts just that one link; `qr1` and `qr2` stay reachable."
  - "A write to one replica: `docker exec qcoord sh -c \"echo 'W 5 pear' | timeout 3 socat -t1 - TCP:qr1:9000\"` exits zero on an ack."
  - "A read from one replica: `docker exec qcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:qr1:9000'` prints `version value`; split on the space to get the version."
  - "Capture the write quorum with `cap wack r=qr3 ok=0` for the partitioned replica, and the read with `cap qread ver=5 n=2`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f qr1 qr2 qr3 qcoord >/dev/null 2>&1
  docker network rm qxnet >/dev/null 2>&1
  cat > /tmp/qkv.sh <<'EOF'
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
  chmod +x /tmp/qkv.sh
  docker network create qxnet >/dev/null
  for r in qr1 qr2 qr3; do
    docker run -d --name $r --network qxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/qkv.sh $r:/kv.sh
    docker exec $r sh -c 'echo "0 _" > /tmp/kv'
    docker exec -d $r socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh
  done
  docker run -d --name qcoord --network qxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for "docker exec qcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:qr1:9000'" --timeout 30
checks:
  - name: "the write reached a W = 2 quorum: qr1 and qr2 acked"
    run: assert-evidence wack --where r=qr1 >/dev/null && assert-evidence wack --where ok=1 --min 2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the partitioned replica qr3 did not ack the write"
    run: assert-evidence wack --where r=qr3 && assert-evidence wack --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the quorum read returned the latest version despite a stale replica"
    run: assert-evidence qread --where ver=5 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "qr1 and qr2 really hold version 5 now"
    run: docker exec qcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:qr1:9000' | cut -d' ' -f1
    expect: "5"
    within: 15
solution: |
  netsim partition qcoord qr3
  for r in qr1 qr2 qr3; do
    if docker exec qcoord sh -c "echo 'W 5 pear' | timeout 3 socat -t1 - TCP:$r:9000" >/dev/null 2>&1; then
      cap wack r=$r ok=1
    else
      cap wack r=$r ok=0
    fi
  done
  netsim heal qcoord qr3
  got=0; best=-1
  for r in qr1 qr2 qr3; do
    [ "$got" -ge 2 ] && break
    resp=$(docker exec qcoord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null) || continue
    got=$((got+1)); v=${resp%% *}
    [ "$v" -gt "$best" ] && best=$v
  done
  cap qread ver=$best n=$got
```

```task
id: qx-break-the-rule
title: "Drop below the rule and catch a stale read"
goal: |
  The setup has rebuilt `qxnet` with replicas `qr1`, `qr2`, `qr3` and coordinator `qcoord`, and this
  time it has already put the cluster into a divergent state: `qr1` and `qr2` hold version `9` with
  value `fresh`, while `qr3` holds version `4` with value `old`. The evidence file is fresh.

  Show that the same cluster gives a fresh read or a stale read depending only on R.

  1. Do a read with R = 1 that asks only `qr3`. Capture what it returns as
     `cap r1read ver=<version> fresh=0` (it is stale, so `fresh=0`).
  2. Do a read with R = 2 that asks `qr3` first and then `qr1`, keeping the highest version. Capture
     the winning version as `cap r2read ver=<version> fresh=1`.

  Both reads touch `qr3`. The difference is whether the configuration forced an overlap with the
  replicas that hold the latest write, so capture each read's version rather than any duration.
hints:
  - "With N = 3, R = 1 gives R + W no chance to exceed N, so a single-replica read can land on the stale copy."
  - "`docker exec qcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:qr3:9000'` returns `4 old`; the first field is the version."
  - "For R = 2, read qr3 then qr1 and keep the larger version with a simple comparison before you capture it."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f qr1 qr2 qr3 qcoord >/dev/null 2>&1
  docker network rm qxnet >/dev/null 2>&1
  cat > /tmp/qkv.sh <<'EOF'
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
  chmod +x /tmp/qkv.sh
  docker network create qxnet >/dev/null
  for r in qr1 qr2 qr3; do
    docker run -d --name $r --network qxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/qkv.sh $r:/kv.sh
    docker exec $r sh -c 'echo "0 _" > /tmp/kv'
    docker exec -d $r socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh
  done
  docker run -d --name qcoord --network qxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for "docker exec qcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:qr1:9000'" --timeout 30
  docker exec qcoord sh -c "echo 'W 9 fresh' | timeout 3 socat -t1 - TCP:qr1:9000" >/dev/null
  docker exec qcoord sh -c "echo 'W 9 fresh' | timeout 3 socat -t1 - TCP:qr2:9000" >/dev/null
  docker exec qcoord sh -c "echo 'W 4 old' | timeout 3 socat -t1 - TCP:qr3:9000" >/dev/null
checks:
  - name: "the R = 1 read from qr3 was stale (version 4)"
    run: assert-evidence r1read --where ver=4 >/dev/null && assert-evidence r1read --where fresh=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the R = 2 read returned the latest version 9"
    run: assert-evidence r2read --where ver=9 >/dev/null && assert-evidence r2read --where fresh=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  resp=$(docker exec qcoord sh -c "echo R | timeout 3 socat -t1 - TCP:qr3:9000" 2>/dev/null)
  cap r1read ver=${resp%% *} fresh=0
  best=-1
  for r in qr3 qr1; do
    resp=$(docker exec qcoord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null) || continue
    v=${resp%% *}
    [ "$v" -gt "$best" ] && best=$v
  done
  cap r2read ver=$best fresh=1
```

A quorum is counting, not coordination. `N` copies, `W` to write, `R` to read, and one inequality that
forces the write set and the read set to touch. When it holds, a current version is always in your
read's hands and the version number tells you which one it is. When it does not, you have chosen speed
over freshness, knowingly. What the quorum does not do is fix the replica that fell behind -- `r3` is
still stale at the end of every run above. Dragging that replica back up to date, on the read path and
in the background, is the next lesson.
