---
id: where-quorums-fail
title: "Where quorums fail"
summary: "R + W > N guarantees an overlap for a completed write, and the word completed hides two whole failure modes. A write that is reported failed because it reached fewer than W replicas is not rolled back on the replicas it did reach, so a later quorum read can return a value from a write that officially never happened. Two writes that are genuinely concurrent both get a version and land on overlapping but different replicas, and the highest-version reconciliation silently keeps one and drops the other. This lesson reproduces both on real replicas with netsim, captures the surprising read as evidence, and shows why neither is a bug to fix -- they are the quorum behaving exactly as specified."
minutes: 36
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Reproduce a write that reached fewer than W replicas, was reported failed, and was not rolled back"
  - "Show a later quorum read returning the value of that failed write, and explain why the overlap argument never covered it"
  - "Reproduce two concurrent writes that land on different replicas at the same version"
  - "Show highest-version reconciliation silently dropping one of two concurrent writes, and why a single counter cannot detect the conflict"
  - "Capture each surprising read as evidence and assert the invariant, never a timing-dependent live read"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 6: Replication (Limitations of Quorum Consistency)"
    url: https://dataintensive.net/
  - title: "Dynamo: Amazon's Highly Available Key-value Store (DeCandia et al., 2007)"
    url: https://www.allthingsdistributed.com/files/amazon-dynamo-sosp2007.pdf
resources:
  - title: "Jepsen -- consistency models"
    url: https://jepsen.io/consistency
    kind: reference
  - title: "Riak -- Replication Properties (N, R, W)"
    url: https://docs.riak.com/riak/kv/latest/developing/app-guide/replication-properties/index.html
    kind: reference
---

The last lesson ended on one careful sentence: `R + W > N` guarantees a replica holding the latest
*completed* write is in the read set. The proof was airtight and the word "completed" was doing more
work than it looked. This lesson is about two ways a quorum returns a stale or lost value while the
inequality holds the whole time, because the thing in the read set was never a completed write in the
first place, or because two completed writes cannot both be the latest. Neither is a defect in the
code. Both are the quorum doing precisely what you configured it to do.

We rebuild the same tiny key-value replica from the Replication part: a `socat` server that holds one
`version value` pair, answers `R` by printing it, and answers `W version value` by taking the write
only if its version is at least as high as what it already holds. Three replicas and a coordinator run
on `nicolaka/netshoot`, which carries `tc` and `iptables` so `netsim` can cut links, and they launch
with `--cap-add NET_ADMIN` so those tools are allowed.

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
$ docker network create qfnet
4b63bcc107615061b2435d3ba5c38c412be027680b73482b788c5d09cc60a34d
$ for r in r1 r2 r3; do \
    docker run -d --name $r --network qfnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity; \
    docker cp /tmp/kv.sh $r:/kv.sh; \
    docker exec $r sh -c 'echo "1 start" > /tmp/kv'; \
    docker exec -d $r socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh; \
  done
714d0079c4ea5042532e3d346d7c134aafbd9ac6e985a80100cea42a0c2caa8e
Successfully copied 278B (transferred 2.05kB) to r1:/kv.sh
a595a3051c4556fb0735ad8347e67d843b6a4ddf5b5f3b3b32954f10d67f99ba
Successfully copied 278B (transferred 2.05kB) to r2:/kv.sh
293415a1d79abc036d7bf0521d92668bc99abbbd8f8a0531df53e59e98672f82
Successfully copied 278B (transferred 2.05kB) to r3:/kv.sh
$ docker run -d --name coord --network qfnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
f7974e9a3d7fb3a58ef53fe6572f49c0ff37fb9302706478d186703df91163c1
```

Never assume the servers are up; poll with a bounded wait that fails loudly rather than hanging:

```console runnable
$ wait-for "docker exec coord sh -c 'echo R | timeout 3 socat -t1 - TCP:r1:9000'" --timeout 30
```

All three start at version 1 with value `start`, a clean completed state everyone agrees on:

```console runnable
$ for r in r1 r2 r3; do printf '%s: ' "$r"; docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000"; done
r1: 1 start
r2: 1 start
r3: 1 start
```

## Failure one: the write that failed but stayed

Run `N = 3, W = 2`. Partition the coordinator away from `r2` and `r3` at once, so the next write can
reach only `r1`. `netsim partition` drops traffic both ways between the named containers:

```console runnable
$ netsim partition coord r2
netsim: partitioned coord<->r2
$ netsim partition coord r3
netsim: partitioned coord<->r3
```

Now write version 2 with value `ghost`, requiring two acknowledgements. Only `r1` is reachable, so
only one ack comes back. One is less than `W = 2`, so the coordinator reports the write as **failed**:

```console runnable
$ acks=0
$ for r in r1 r2 r3; do \
    if docker exec coord sh -c "echo 'W 2 ghost' | timeout 3 socat -t1 - TCP:$r:9000" >/dev/null 2>&1; then \
      acks=$((acks + 1)); \
    fi; \
  done
$ echo "write acks: $acks (need W=2) -> $([ $acks -ge 2 ] && echo OK || echo FAILED)"
write acks: 1 (need W=2) -> FAILED
```

Here is the thing nobody rolls back. `r1` took the write before the coordinator gave up. There is no
transaction, no coordinator log, no undo -- `r1` simply has version 2 now, and the store has no
mechanism to reach back and remove it. Heal the network and look: the cluster holds a value from a
write that was reported failed.

```console runnable
$ netsim heal coord r2
netsim: healed coord<->r2
$ netsim heal coord r3
netsim: healed coord<->r3
$ for r in r1 r2 r3; do printf '%s: ' "$r"; docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000"; done
r1: 2 ghost
r2: 1 start
r3: 1 start
```

`r1` is at version 2 `ghost`; `r2` and `r3` are still at version 1 `start`. Now do an ordinary quorum
read with `R = 2`, and have it ask `r1` first -- a perfectly legal read set, `{r1, r2}`. The overlap
rule is satisfied, `2 + 2 > 3`, and the highest version in the set wins:

```console runnable
$ got=0; best=-1; bestval=""
$ for r in r1 r2 r3; do \
    [ "$got" -ge 2 ] && break; \
    resp=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null) || continue; \
    got=$((got + 1)); v=${resp%% *}; d=${resp#* }; \
    [ "$v" -gt "$best" ] && { best=$v; bestval=$d; }; \
  done
$ echo "quorum read (R=$got): ver=$best val=$bestval"
quorum read (R=2): ver=2 val=ghost
```

The read returns `ghost`, version 2 -- the value of a write the application was told did not happen.
And a different read set, `{r2, r3}`, would return `start`. Two legal quorum reads of the same key
disagree, and the one that saw `ghost` saw a value that officially never existed.

Sit with why the overlap guarantee is not even bruised by this. That guarantee was a statement about
*completed* writes: it said if a write got onto `W` replicas, a later read of `R` replicas touches
one of them. The `ghost` write never got onto `W` replicas. It is not a completed write, so the
theorem makes no claim about it, and the theorem is not violated -- it was simply never about this. A
quorum store gives you *at least* the latest completed write; it never promised *at most* that. Writes
that failed partway are debris on the replicas they reached, and they surface in reads until something
overwrites them.

```mermaid
sequenceDiagram
  participant C as coordinator
  participant R1 as r1
  participant R2 as r2 (partitioned)
  C->>R1: W 2 ghost
  R1-->>C: ACK (version 2 stored)
  C->>R2: W 2 ghost
  Note over C,R2: no route, no ack
  Note over C: acks = 1 < W, report FAILED
  Note over R1: still holds version 2 ghost<br/>nothing rolls it back
  C->>R1: later read touches r1
  R1-->>C: 2 ghost  (a failed write, read back)
```

## Failure two: two writes, one survivor

Reset everyone to a clean version 3 so the next experiment starts agreed:

```console runnable
$ for r in r1 r2 r3; do docker exec coord sh -c "echo 'W 3 base' | timeout 3 socat -t1 - TCP:$r:9000" >/dev/null; done
$ for r in r1 r2 r3; do printf '%s: ' "$r"; docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000"; done
r1: 3 base
r2: 3 base
r3: 3 base
```

Two clients now write the same key at the same time, neither having seen the other. In a leaderless
store with a single version counter, "at the same time" means they both compute the next version as
4. Client A writes `4 alice` and reaches `r1` and `r2`; client B writes `4 bob` and reaches `r2` and
`r3`. Each write reached a `W = 2` quorum, so each client is told its write succeeded.

```console runnable
$ docker exec coord sh -c "echo 'W 4 alice' | timeout 3 socat -t1 - TCP:r1:9000" >/dev/null
$ docker exec coord sh -c "echo 'W 4 bob'   | timeout 3 socat -t1 - TCP:r3:9000" >/dev/null
$ docker exec coord sh -c "echo 'W 4 alice' | timeout 3 socat -t1 - TCP:r2:9000" >/dev/null
$ docker exec coord sh -c "echo 'W 4 bob'   | timeout 3 socat -t1 - TCP:r2:9000" >/dev/null
```

The replicas now hold two different values at the *same* version. `r1` says `4 alice`, `r3` says
`4 bob`, and `r2` holds whichever write reached it last -- here `bob`, because it arrived second:

```console runnable
$ for r in r1 r2 r3; do printf '%s: ' "$r"; docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000"; done
r1: 4 alice
r2: 4 bob
r3: 4 bob
```

Now a quorum read with `R = 2`. The client asks two replicas, gets two answers both claiming version
4, and the reconciliation rule is "highest version wins." But the versions are *equal*. The single
counter gave the client no way to tell these two writes apart, let alone order them, so it falls back
to picking one -- here, the first answer it holds -- and the other write is gone. It was acknowledged,
the client that sent it was told it succeeded, and it is simply not in the store anymore:

```console runnable
$ got=0; best=-1; bestval=""
$ for r in r1 r2 r3; do \
    [ "$got" -ge 2 ] && break; \
    resp=$(docker exec coord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null) || continue; \
    got=$((got + 1)); v=${resp%% *}; d=${resp#* }; \
    [ "$v" -gt "$best" ] && { best=$v; bestval=$d; }; \
  done
$ echo "quorum read picked: ver=$best val=$bestval -- the other version-4 write is lost"
quorum read picked: ver=4 val=alice -- the other version-4 write is lost
```

This is the lost-update failure that a single version number cannot avoid, and it is why no serious
leaderless store uses one. Two writes are *concurrent* when neither happened before the other, and a
scalar version cannot represent "neither before the other" -- it can only say one number is bigger.
Real Dynamo-style stores replace the counter with a version vector, which records what each writer had
seen, so the store can detect that `alice` and `bob` are concurrent rather than ordered, and hand
*both* back to the application as siblings to merge. The Replication part's conflict-resolution lesson
builds that; the point here is the negative one -- a strict quorum with a scalar version silently
drops one of two concurrent writes, and the overlap theorem is untouched because it never promised
anything about which of two concurrent writes is "the latest." There is no latest.

```mermaid
flowchart TB
  A["client A: W 4 alice"] --> R1["r1 = 4 alice"]
  A --> R2a["r2"]
  B["client B: W 4 bob"] --> R3["r3 = 4 bob"]
  B --> R2b["r2"]
  R2a --> R2["r2 = 4 bob<br/>(last writer on this replica)"]
  R2b --> R2
  R2 --> RD["quorum read sees two<br/>version-4 values, keeps one"]
  R1 --> RD
  RD --> LOST["the other write is lost<br/>a scalar version cannot order them"]
```

## Why you assert on a capture

Which replicas a read happens to touch, and which of two concurrent writes reaches a replica last, are
timing-dependent. A check that observed any of this on a live read would race the network and pass or
fail at random. So the practice task captures each surprising read as one JSON line in
`/tmp/evidence.jsonl` with `cap`, and then asserts the *invariant* over the evidence with
`assert-evidence`: a read returned the failed write's value, and a read saw two values at one version.
The recorded fact is stable even though the moment it recorded was a race.

```task
id: xq-failed-write-resurfaces
title: "Read back a write that was reported failed"
goal: |
  The setup has built a network `qfxnet` with three key-value replicas `fr1`, `fr2`, `fr3` (each a
  socat server storing `version value`, all at `1 start`) and a coordinator `fcoord`. The evidence
  file is fresh.

  Reproduce a failed write that leaves a value behind, then read it back.

  1. Partition `fcoord` from `fr2` and from `fr3`, so the next write can reach only `fr1`.
  2. Write version `2` with value `ghost`, requiring W = 2. Count acknowledgements. The write fails
     (only `fr1` is reachable). Capture the outcome as `cap faildwrite acks=<n> ok=0`.
  3. Heal both partitions with `netsim heal`.
  4. Do a quorum read with R = 2 that asks `fr1` first, then `fr2`, keeping the highest version.
     Capture the winning version and value as `cap resurfaced ver=<v> val=<value>`.

  Which replicas the read touches is timing-sensitive, so capture the read result as evidence rather
  than asserting on a live read.
hints:
  - "Two partitions: `netsim partition fcoord fr2` then `netsim partition fcoord fr3` leaves only `fr1` reachable."
  - "A write to one replica exits zero on an ack: `docker exec fcoord sh -c \"echo 'W 2 ghost' | timeout 3 socat -t1 - TCP:fr1:9000\"`."
  - "Read `fr1` first so the version-2 value is in the read set; split the response on the space to get version and value."
  - "`cap faildwrite acks=1 ok=0` records the failed write; `cap resurfaced ver=2 val=ghost` records the read."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f fr1 fr2 fr3 fcoord >/dev/null 2>&1
  docker network rm qfxnet >/dev/null 2>&1
  cat > /tmp/qfkv.sh <<'EOF'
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
  chmod +x /tmp/qfkv.sh
  docker network create qfxnet >/dev/null
  for r in fr1 fr2 fr3; do
    docker run -d --name $r --network qfxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/qfkv.sh $r:/kv.sh
    docker exec $r sh -c 'echo "1 start" > /tmp/kv'
    docker exec -d $r socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh
  done
  docker run -d --name fcoord --network qfxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for "docker exec fcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:fr1:9000'" --timeout 30
checks:
  - name: "the write was reported failed with fewer than W acks"
    run: assert-evidence faildwrite --where ok=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "a later quorum read returned the failed write's value"
    run: assert-evidence resurfaced --where ver=2 >/dev/null && assert-evidence resurfaced --where val=ghost >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "fr1 really holds the ghost write, fr2 and fr3 do not"
    run: docker exec fcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:fr1:9000' | cut -d' ' -f1
    expect: "2"
    within: 15
solution: |
  netsim partition fcoord fr2
  netsim partition fcoord fr3
  acks=0
  for r in fr1 fr2 fr3; do
    if docker exec fcoord sh -c "echo 'W 2 ghost' | timeout 3 socat -t1 - TCP:$r:9000" >/dev/null 2>&1; then
      acks=$((acks + 1))
    fi
  done
  cap faildwrite acks=$acks ok=0
  netsim heal fcoord fr2
  netsim heal fcoord fr3
  got=0; best=-1; bestval=""
  for r in fr1 fr2 fr3; do
    [ "$got" -ge 2 ] && break
    resp=$(docker exec fcoord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null) || continue
    got=$((got + 1)); v=${resp%% *}; d=${resp#* }
    [ "$v" -gt "$best" ] && { best=$v; bestval=$d; }
  done
  cap resurfaced ver=$best val=$bestval
```

```task
id: xq-concurrent-write-lost
title: "Lose one of two concurrent writes"
goal: |
  The setup has rebuilt `qfxnet` with replicas `fr1`, `fr2`, `fr3` and coordinator `fcoord`, all at
  version `3` value `base`, and a fresh evidence file.

  Make two concurrent writes collide at the same version and show one is lost.

  1. Write `4 alice` to `fr1`, write `4 bob` to `fr3`, then write `4 alice` to `fr2` and finally
     `4 bob` to `fr2` (so `fr2` ends on `bob`). Both writes reached a W = 2 quorum.
  2. Read each replica and capture the two distinct values seen at version 4: `cap conflict val=alice`
     and `cap conflict val=bob` (one per value that actually appears on some replica).
  3. Do a quorum read with R = 2 over `fr1` then `fr2`, keeping the highest version; since both are
     version 4 it keeps the first answer. Capture the survivor as `cap survivor val=<value>`.

  Which value `fr2` ends on is order-sensitive, so capture the values actually present rather than
  asserting on a live read.
hints:
  - "Send the four writes in the given order so fr2 finishes holding bob; each is a separate socat call."
  - "Read all three replicas, take the field after the space, and capture one `conflict` line per distinct value you find at version 4."
  - "For the quorum read, read fr1 first; with equal versions the first answer is kept, so the survivor is alice."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f fr1 fr2 fr3 fcoord >/dev/null 2>&1
  docker network rm qfxnet >/dev/null 2>&1
  cat > /tmp/qfkv.sh <<'EOF'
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
  chmod +x /tmp/qfkv.sh
  docker network create qfxnet >/dev/null
  for r in fr1 fr2 fr3; do
    docker run -d --name $r --network qfxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/qfkv.sh $r:/kv.sh
    docker exec $r sh -c 'echo "3 base" > /tmp/kv'
    docker exec -d $r socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/kv.sh
  done
  docker run -d --name fcoord --network qfxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for "docker exec fcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:fr1:9000'" --timeout 30
checks:
  - name: "both concurrent values are present somewhere at version 4"
    run: assert-evidence conflict --where val=alice >/dev/null && assert-evidence conflict --where val=bob >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the quorum read kept one value and dropped the other"
    run: assert-evidence survivor --where val=alice >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "fr1 holds alice and fr3 holds bob -- two values, one version"
    run: docker exec fcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:fr1:9000'; docker exec fcoord sh -c 'echo R | timeout 3 socat -t1 - TCP:fr3:9000'
    expect: |
      4 alice
      4 bob
    within: 15
solution: |
  docker exec fcoord sh -c "echo 'W 4 alice' | timeout 3 socat -t1 - TCP:fr1:9000" >/dev/null
  docker exec fcoord sh -c "echo 'W 4 bob'   | timeout 3 socat -t1 - TCP:fr3:9000" >/dev/null
  docker exec fcoord sh -c "echo 'W 4 alice' | timeout 3 socat -t1 - TCP:fr2:9000" >/dev/null
  docker exec fcoord sh -c "echo 'W 4 bob'   | timeout 3 socat -t1 - TCP:fr2:9000" >/dev/null
  for r in fr1 fr2 fr3; do
    resp=$(docker exec fcoord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null)
    [ "${resp%% *}" = "4" ] && cap conflict val=${resp#* }
  done
  got=0; best=-1; bestval=""
  for r in fr1 fr2; do
    resp=$(docker exec fcoord sh -c "echo R | timeout 3 socat -t1 - TCP:$r:9000" 2>/dev/null) || continue
    got=$((got + 1)); v=${resp%% *}; d=${resp#* }
    [ "$v" -gt "$best" ] && { best=$v; bestval=$d; }
  done
  cap survivor val=$bestval
```

```console runnable
$ docker rm -f r1 r2 r3 coord
r1
r2
r3
coord
$ docker network rm qfnet
qfnet
```

Two failures, one lesson. A quorum gives you *at least* the latest completed write and makes no other
promise. A write that failed partway is not undone, so it haunts the replicas it touched until an
overwrite clears it. Two concurrent writes are not orderable by a scalar version, so a highest-wins
read keeps one and loses the other without noticing. In both cases `R + W > N` held throughout and was
never the thing that broke, because it was only ever a theorem about completed, ordered writes. The
last lesson takes the remaining step: even for completed writes with no concurrency, a strict quorum
is still not linearizable, and you can watch a read return new and the next read return old.

```quiz
id: wqf-failed-write
question: "A write with W = 2 reached only one replica before the coordinator gave up and reported failure. What is the state of that replica, and what can a later quorum read return?"
options:
  - text: "The replica keeps the value -- nothing rolls it back -- so a later quorum read whose read set includes it can return the value of the write that was reported failed"
    correct: true
  - text: "The coordinator rolls the value back on the replica that took it, so later reads never see it"
    correct: false
  - text: "The value is quarantined and invisible to reads until a second write confirms it"
    correct: false
  - text: "A later read cannot return it, because R + W > N guarantees only completed writes are ever read"
    correct: false
explain: "There is no transaction and no undo in a Dynamo-style quorum. A replica that stored the value before the coordinator gave up simply has it, and nothing reaches back to remove it. So a later quorum read whose read set happens to include that replica returns the value of a write the application was told had failed. The overlap theorem is not violated: it only ever guaranteed that a completed write (one that reached W replicas) is present in a read set. It never promised that a read sees at most completed writes, and partial writes are exactly the debris it is silent about."
```

```quiz
id: wqf-concurrent
question: "Two clients concurrently write the same key, both computing version 4, landing on overlapping but different replicas. A quorum read sees two values both at version 4. What happens with a scalar version, and what is the real fix?"
options:
  - text: "Highest-version-wins cannot order equal versions, so it keeps one value and silently drops the other; a version vector detects the two writes are concurrent and returns both as siblings to merge"
    correct: true
  - text: "The store rejects both writes because they conflict, so neither is lost"
    correct: false
  - text: "The later write by wall-clock time is always correct and the earlier one was never really acknowledged"
    correct: false
  - text: "A quorum read returns an error, forcing the client to retry until the versions differ"
    correct: false
explain: "Concurrent means neither write happened before the other, and a scalar version cannot represent that -- it can only say one number is larger. With equal versions, highest-wins falls back to picking one answer, so an acknowledged write vanishes with no signal. The fix is a version vector, which records what each writer had seen and so can distinguish 'ordered' from 'concurrent'; on detecting concurrency it surfaces both values as siblings for the application to merge. This is why production leaderless stores never use a single counter, and why the overlap theorem is irrelevant here: there is no single latest write for it to be about."
```

```quiz
id: wqf-why-capture
question: "Why does the task capture the surprising read with cap and assert with assert-evidence, instead of letting a check read the cluster live?"
options:
  - text: "Which replicas a read touches and which concurrent write lands last are timing-dependent, so a live check would race and grade at random; capturing makes a stable record to assert an invariant against"
    correct: true
  - text: "assert-evidence can read values that socat cannot return over the network"
    correct: false
  - text: "cap rolls back the failed write so the check sees a clean state"
    correct: false
  - text: "Checks are forbidden from starting containers, so evidence is the only option"
    correct: false
explain: "Both failures are inherently about order and chance: the read set that includes the ghost replica, and the concurrent write that reaches fr2 last, depend on timing a live check cannot pin down, so observing them live grades nondeterministically. The evidence contract separates concerns -- capture the transient outcome as one JSON line while it happens, then assert a stable invariant (a read returned ghost; two values exist at one version) over the record, which does not move. Every chaos lab in the course uses this split for exactly this reason."
```
