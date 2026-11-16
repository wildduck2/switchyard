---
id: the-write-amplification-of-global
title: "The write amplification of global"
summary: "A global index buys a one-hop read by charging the write side. One logical insert of a document with two indexed fields becomes three physical writes -- the document on its data partition, and one posting on each indexed field's term partition -- usually on three different nodes. Keeping all three consistent at once would need a distributed transaction, so real systems update the global index asynchronously and accept a window where a freshly written document is not yet findable by its indexed value. This lesson counts the write amplification directly, shows the staleness window an asynchronous index update opens, and turns the read-to-write ratio into the rule that decides between a local and a global index."
minutes: 32
objectives:
  - "Count the physical writes one document insert costs under a global index: one per data partition plus one per indexed field"
  - "Explain why keeping the data write and the index writes consistent at once needs a distributed transaction"
  - "Show the staleness window an asynchronous global-index update opens, where a written document is not yet findable by value"
  - "Turn the read-to-write ratio into a rule for choosing a local or a global index"
  - "Capture each physical write as evidence and assert the write-amplification factor as an invariant"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 7: Sharding (Sharding and Secondary Indexes)"
    url: https://dataintensive.net/
  - title: "Amazon DynamoDB -- Global Secondary Indexes"
    url: https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/GSI.html
resources:
  - title: "Amazon DynamoDB -- read/write capacity mode"
    url: https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/HowItWorks.ReadWriteCapacityMode.html
    kind: reference
    note: "A production global index: writes to a GSI are charged separately and the index is updated asynchronously, so a GSI read is only eventually consistent."
---

The global index earned its single-hop read by concentrating every term's postings on one index
partition. That concentration is not free, and this lesson is about who pays for it and when the bill is
worth it. The short version: a global index moves the cost from the read path, where the local index put
it, onto the write path. Every design in this module is one trade dressed three ways, and this is the
far side of it.

Here is the cost, stated exactly. Under a local index, writing a document is one physical write: the
document and all its index entries live on the same partition and are updated together. Under a global
index, writing the *same* document is one write for the document plus one write for each indexed field,
because each field's posting has to go to the index partition that owns that field's value -- and those
partitions are, by design, somewhere else. A document with a color index and a make index costs three
physical writes for one logical insert. That multiplier is **write amplification**.

## One insert, three writes, three nodes

Follow a single car through a global-index write. The document is id 42, color green, make honda. The
coordinator routes three things independently: the document by `id mod 3`, the color term `green` by its
first letter, the make term `honda` by its first letter. They land in three different places.

```mermaid
flowchart TB
  INS["insert: id=42, color=green, make=honda"]
  INS -->|"PUT 42 ... (by id%3)"| D["data partition dp0"]
  INS -->|"INDEX green 42 (by term)"| C["color index ci1"]
  INS -->|"INDEX honda 42 (by term)"| M["make index mi1"]
  D -.-> N["3 physical writes,<br/>3 separate nodes,<br/>for 1 logical insert"]
  C -.-> N
  M -.-> N
```

The document chose its partition by id; the two terms chose theirs by value; nothing lined them up, so
in general the three writes hit three distinct nodes. That is the amplification: the factor is `1 + K`
where `K` is the number of global-indexed fields. Two indexed fields give `1 + 2 = 3`. Five indexed
fields give six writes for every document you store. A local index, for comparison, stays at one write
no matter how many fields it indexes, because they are all on the document's own partition.

Build the three tiers -- data partitions, a term-partitioned color index, a term-partitioned make index
-- and a coordinator. All are socat servers on `netshoot`; nothing is shaped here.

```console runnable
$ cat > /tmp/data.sh <<'EOF'
#!/bin/sh
read line
set -- $line
cmd=$1; shift
case "$cmd" in
  PUT) echo "$1 $2 $3" >> /data; echo OK ;;
  GET) grep "^$1 " /data | head -1 || echo MISS ;;
  *)   echo ERR ;;
esac
EOF
$ cat > /tmp/index.sh <<'EOF'
#!/bin/sh
read line
set -- $line
cmd=$1; shift
case "$cmd" in
  INDEX)  echo "$1 $2" >> /idx; echo OK ;;
  LOOKUP) awk -v t="$1" '$1==t{print $2}' /idx | sort -n | tr '\n' ' '; echo ;;
  *)      echo ERR ;;
esac
EOF
$ chmod +x /tmp/data.sh /tmp/index.sh
```

```console runnable
$ docker network create wnet
fd930aef6fe212f1e069f1a343ab3860c739c5d35a522c63f7bfe9e0be780d41
$ for p in dp0 dp1 dp2; do \
    docker run -d --name $p --network wnet nicolaka/netshoot:v0.13 sleep infinity; \
    docker cp /tmp/data.sh $p:/srv.sh; \
    docker exec $p sh -c ': > /data'; \
    docker exec -d $p socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/srv.sh; \
  done
dfd9e992e7a73b5503db9c2dae54632bc84da8477310e91e4325bbc295fe38d5
Successfully copied 181B (transferred 2.05kB) to dp0:/srv.sh
cfb55e3607513ba56a3808cb3791b545b3e7cf241b21892b8293f8d3c5c661e0
Successfully copied 181B (transferred 2.05kB) to dp1:/srv.sh
cc4782d8c34028ca473152019f9033b91cba74c3694517af787cafc848ebdf8c
Successfully copied 181B (transferred 2.05kB) to dp2:/srv.sh
$ for g in ci1 ci2 mi1 mi2; do \
    docker run -d --name $g --network wnet nicolaka/netshoot:v0.13 sleep infinity; \
    docker cp /tmp/index.sh $g:/srv.sh; \
    docker exec $g sh -c ': > /idx'; \
    docker exec -d $g socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/srv.sh; \
  done
2b99240dcdf275d26ee568ab7203cd578947f8189a0c1802103111112aa98bb4
Successfully copied 212B (transferred 2.05kB) to ci1:/srv.sh
0607b754e1eea63597fcfad6166780eb1e9ac84d61adacfe0a7acf4b24d8d1c0
Successfully copied 212B (transferred 2.05kB) to ci2:/srv.sh
d4742622f4a973da86dc34c0224d25da301e720fd6bf074822aad3f545986554
Successfully copied 212B (transferred 2.05kB) to mi1:/srv.sh
e66113bd173cfba36fa76a27beac8c47cb9d9d791b779637f296d3783c0e7bc4
Successfully copied 212B (transferred 2.05kB) to mi2:/srv.sh
$ docker run -d --name coord --network wnet nicolaka/netshoot:v0.13 sleep infinity
047a1f9e12923af07597e741973b2529cb5d14a3fc76825b93282ef583a4fef0
```

```console runnable
$ wait-for "docker exec coord sh -c 'echo GET 0 | timeout 3 socat -t1 - TCP:dp0:9000'" --timeout 30
$ wait-for "docker exec coord sh -c 'echo LOOKUP x | timeout 3 socat -t1 - TCP:ci1:9000'" --timeout 30
```

Now write the one document and watch all three writes leave the coordinator. `ci1`/`ci2` split color
terms at `m`; `mi1`/`mi2` split make terms the same way. `green` and `honda` both start in the first
half, so they go to `ci1` and `mi1`:

```console runnable
$ id=42; color=green; make=honda
$ p=$(( id % 3 ))
$ case "$color" in [a-m]*) ci=ci1 ;; *) ci=ci2 ;; esac
$ case "$make"  in [a-m]*) mi=mi1 ;; *) mi=mi2 ;; esac
$ docker exec coord sh -c "echo 'PUT $id $color $make' | timeout 3 socat -t1 - TCP:dp$p:9000"
OK
$ docker exec coord sh -c "echo 'INDEX $color $id'     | timeout 3 socat -t1 - TCP:$ci:9000"
OK
$ docker exec coord sh -c "echo 'INDEX $make $id'      | timeout 3 socat -t1 - TCP:$mi:9000"
OK
$ echo "1 insert -> writes to dp$p, $ci, $mi"
1 insert -> writes to dp0, ci1, mi1
```

One `INSERT` in the application's mind, three writes on the wire, to `dp0`, `ci1` and `mi1`. On a busy
system that factor is not a curiosity -- it is three times the write traffic, three times the capacity
you provision, and three independent places a write can be slow or fail. DynamoDB makes this visible in
the bill: a Global Secondary Index has its own write capacity, charged on top of the base table's.

## Why the index update is asynchronous

Three writes to three nodes raise a consistency question immediately. If the document write succeeds and
the color-index write fails, the car is stored but not findable by color, and the index is now lying by
omission. The clean fix would be to make all three writes one atomic unit -- a distributed transaction
across the data partition and both index partitions, so either all of them happen or none do. That is
possible, and it is exactly what the atomic-commit part of this course is about, but it is expensive:
every write now pays the latency of a two-phase commit across several nodes, and it stalls if any one of
them is unreachable.

Almost no production global index pays that price on the write path. Instead the data write is done
synchronously and the index updates are applied **asynchronously** -- the document lands first, and the
postings catch up a moment later. DynamoDB states this plainly: its Global Secondary Indexes are updated
asynchronously, so a GSI read is only eventually consistent with the base table. The write is fast
because it does not wait for the index; the price is a window.

```console runnable
$ id=100; color=teal; make=audi
$ p=$(( id % 3 ))
$ case "$color" in [a-m]*) ci=ci1 ;; *) ci=ci2 ;; esac
$ docker exec coord sh -c "echo 'PUT $id $color $make' | timeout 3 socat -t1 - TCP:dp$p:9000"
OK
$ echo "document stored; index not updated yet"
document stored; index not updated yet
$ docker exec coord sh -c "echo 'GET 100'      | timeout 3 socat -t1 - TCP:dp$p:9000"
100 teal audi
$ docker exec coord sh -c "echo 'LOOKUP teal'  | timeout 3 socat -t1 - TCP:$ci:9000"
```

The document is there -- `GET 100` returns it -- but `LOOKUP teal` comes back empty, because the index
write has not been applied yet. For that window the car exists and is not findable by its color. Now let
the asynchronous update land, and the index catches up:

```console runnable
$ docker exec coord sh -c "echo 'INDEX teal 100' | timeout 3 socat -t1 - TCP:$ci:9000"
OK
$ docker exec coord sh -c "echo 'LOOKUP teal'    | timeout 3 socat -t1 - TCP:$ci:9000"
100
```

This is not a bug to fix; it is the trade stated honestly. A global index that was always perfectly
consistent would cost a distributed transaction on every write. The async design keeps writes cheap and
accepts that "I just wrote it" and "I can find it by value" are separated by a short, usually
imperceptible, but occasionally awkward gap.

```mermaid
stateDiagram-v2
  [*] --> Written: data write committed
  Written --> Stale: index update not yet applied<br/>(findable by id, not by value)
  Stale --> Indexed: async index write lands
  Indexed --> Indexed: findable by value
```

## When the amplification is worth it

The whole module reduces to one question: for the field you want to index, do you read by it far more
than you write it? That ratio picks the design.

```mermaid
flowchart TB
  Q{"read-by-value rate vs<br/>write rate on indexed fields"}
  Q -->|"reads dominate"| G["global / term-partitioned:<br/>one-hop reads pay back<br/>the 1+K write amplification"]
  Q -->|"writes dominate,<br/>or many indexed fields"| L["local / document-partitioned:<br/>one-write inserts, accept<br/>scatter-gather on the rare read"]
```

A global index wins when the secondary-index query is your hot path and writes are comparatively rare: a
catalog searched constantly and restocked occasionally, a user directory queried on every request and
edited now and then. The one-hop read happens millions of times; the `1 + K` write happens seldom, so
the amplification is cheap in aggregate.

A local index wins when writes dominate, when a document has many indexed fields (so `K` is large and
the amplification is severe), or when the secondary-index query is rare enough that paying a
scatter-gather occasionally is fine. A high-throughput event store that is written constantly and
queried by secondary value only for the odd investigation is the textbook case: keep every write on one
partition and tolerate the fan-out on the rare read.

There is no universally right answer, which is the point. The local index and the global index are the
two ends of one trade -- cheap writes with expensive reads, or cheap reads with expensive writes -- and
the correct choice is a fact about your workload, not about the database.

```quiz
id: wa-factor
question: "A document has three fields indexed by a global (term-partitioned) index. How many physical writes does one insert of that document cost, and why?"
options:
  - text: "Four: one for the document on its data partition, plus one posting on each of the three indexed fields' term partitions, which are generally on different nodes"
    correct: true
  - text: "One: the document and all its index entries are written together on the document's partition"
    correct: false
  - text: "Three: one per indexed field, with the document write folded into the first"
    correct: false
  - text: "Seven: each field is written to two index partitions for redundancy"
    correct: false
explain: "The write amplification of a global index is 1 + K, where K is the number of global-indexed fields: one write for the document on the partition its primary key chose, plus one posting per field on the index partition that field's value maps to. Three indexed fields give four writes, usually to four different nodes. A local index stays at one write because every index entry lives on the document's own partition -- which is exactly why it pays on the read side instead."
```

```quiz
id: wa-async
question: "Why do production global indexes (for example DynamoDB GSIs) update the index asynchronously rather than keeping it in lockstep with the document write?"
options:
  - text: "Keeping the document write and the remote index writes atomic would require a distributed transaction on every write, which is slow and stalls if any index partition is unreachable; async writes stay cheap at the cost of a brief window where a new document is not yet findable by value"
    correct: true
  - text: "Asynchronous updates make the index strongly consistent, which synchronous ones cannot"
    correct: false
  - text: "The index partitions have no way to accept writes while the data partition is being written"
    correct: false
  - text: "It is a historical accident with no real trade-off behind it"
    correct: false
explain: "The document and its postings live on different nodes, so making them consistent at once means a multi-node atomic commit -- a distributed transaction -- on the write path, paying two-phase-commit latency every time and blocking when a participant is down. Async index updates avoid that: the document commits immediately and the postings catch up shortly after. The cost is eventual consistency on the index -- a short window where you can fetch the document by id but not yet find it by its indexed value."
```

```quiz
id: wa-choose
question: "You index a field that is written constantly and queried by value only rarely. Which design fits, and why?"
options:
  - text: "A local (document-partitioned) index: writes stay one-per-document, and the rare query can afford to scatter-gather across partitions"
    correct: true
  - text: "A global index, because single-hop reads are always better regardless of workload"
    correct: false
  - text: "A global index, because write amplification only matters for reads"
    correct: false
  - text: "Neither; a field written constantly cannot be indexed"
    correct: false
explain: "The choice follows the read-to-write ratio. Here writes dominate, so the global index's 1 + K write amplification would multiply the heaviest part of the workload, while its one-hop read advantage would almost never be used. The local index keeps every write on one partition and pays a scatter-gather only on the rare query -- the cheap side of the trade for this workload. A global index earns its keep when reads by value dominate and writes are comparatively infrequent."
```

## Practice

```task
id: wx-count-amplification
title: "Count the write amplification of one insert"
goal: |
  The setup has built a network `wxnet` with three data partitions `wd0`, `wd1`, `wd2`, a
  term-partitioned color index (`wc1` for terms a-m, `wc2` for n-z), a term-partitioned make index
  (`wm1` for a-m, `wm2` for n-z), and a coordinator `wcoord`. The evidence file is fresh.

  Insert one document -- id 42, color green, make honda -- the way a global index must, and capture
  every physical write it costs.

  1. Route the document by `id mod 3` and write it with `PUT 42 green honda` to that data partition.
     Capture `cap pwrite kind=data`.
  2. Route the color term `green` by first letter (`a`-`m` -> `wc1`, else `wc2`) and write
     `INDEX green 42` to it. Capture `cap pwrite kind=color`.
  3. Route the make term `honda` by first letter (`wm1`/`wm2`) and write `INDEX honda 42` to it.
     Capture `cap pwrite kind=make`.

  One logical insert costing three physical writes is the amplification invariant, so capture each
  write by kind rather than timing anything.
hints:
  - "`p=$(( 42 % 3 ))` is 0, so the document goes to `wd0`; `green` and `honda` both start in a-m, so they go to `wc1` and `wm1`."
  - "Three captures, one per write: `cap pwrite kind=data`, `cap pwrite kind=color`, `cap pwrite kind=make`."
  - "`assert-evidence pwrite --count 3` is the amplification factor 1 + K with K = 2; a local index would have captured one write."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f wd0 wd1 wd2 wc1 wc2 wm1 wm2 wcoord >/dev/null 2>&1
  docker network rm wxnet >/dev/null 2>&1
  cat > /tmp/wdata.sh <<'EOF'
  #!/bin/sh
  read line
  set -- $line
  cmd=$1; shift
  case "$cmd" in
    PUT) echo "$1 $2 $3" >> /data; echo OK ;;
    GET) grep "^$1 " /data | head -1 || echo MISS ;;
    *)   echo ERR ;;
  esac
  EOF
  cat > /tmp/windex.sh <<'EOF'
  #!/bin/sh
  read line
  set -- $line
  cmd=$1; shift
  case "$cmd" in
    INDEX)  echo "$1 $2" >> /idx; echo OK ;;
    LOOKUP) awk -v t="$1" '$1==t{print $2}' /idx | sort -n | tr '\n' ' '; echo ;;
    *)      echo ERR ;;
  esac
  EOF
  chmod +x /tmp/wdata.sh /tmp/windex.sh
  docker network create wxnet >/dev/null
  for p in wd0 wd1 wd2; do
    docker run -d --name $p --network wxnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/wdata.sh $p:/srv.sh
    docker exec $p sh -c ': > /data'
    docker exec -d $p socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/srv.sh
  done
  for g in wc1 wc2 wm1 wm2; do
    docker run -d --name $g --network wxnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/windex.sh $g:/srv.sh
    docker exec $g sh -c ': > /idx'
    docker exec -d $g socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/srv.sh
  done
  docker run -d --name wcoord --network wxnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for "docker exec wcoord sh -c 'echo GET 0 | timeout 3 socat -t1 - TCP:wd0:9000'" --timeout 30
  wait-for "docker exec wcoord sh -c 'echo LOOKUP x | timeout 3 socat -t1 - TCP:wc1:9000'" --timeout 30
checks:
  - name: "one insert cost three physical writes"
    run: assert-evidence pwrite --count 3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "one of them was the document itself"
    run: assert-evidence pwrite --where kind=data --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "one was the color index posting"
    run: assert-evidence pwrite --where kind=color --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "one was the make index posting"
    run: assert-evidence pwrite --where kind=make --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the make index partition wm1 really holds the honda posting"
    run: docker exec wcoord sh -c "echo 'LOOKUP honda' | timeout 3 socat -t1 - TCP:wm1:9000"
    expect: "42"
    within: 15
solution: |
  id=42; color=green; make=honda
  p=$(( id % 3 ))
  case "$color" in [a-m]*) ci=wc1 ;; *) ci=wc2 ;; esac
  case "$make"  in [a-m]*) mi=wm1 ;; *) mi=wm2 ;; esac
  docker exec wcoord sh -c "echo 'PUT $id $color $make' | timeout 3 socat -t1 - TCP:wd$p:9000" >/dev/null
  cap pwrite kind=data
  docker exec wcoord sh -c "echo 'INDEX $color $id' | timeout 3 socat -t1 - TCP:$ci:9000" >/dev/null
  cap pwrite kind=color
  docker exec wcoord sh -c "echo 'INDEX $make $id' | timeout 3 socat -t1 - TCP:$mi:9000" >/dev/null
  cap pwrite kind=make
```

```console runnable
$ docker rm -f dp0 dp1 dp2 ci1 ci2 mi1 mi2 coord
dp0
dp1
dp2
ci1
ci2
mi1
mi2
coord
$ docker network rm wnet
wnet
```

That is the ledger for the whole module. A local index charges the read -- a scatter-gather whose cost
is the partition count and whose latency is the slowest partition. A global index charges the write -- a
`1 + K` amplification across nodes, and an asynchronous update that leaves a brief window where a new
document is not yet findable by value. Neither is free and neither is wrong; each is the right answer to
a different read-to-write ratio. Knowing which number is larger for the field you want to index is the
entire decision, and it is the kind of back-of-the-envelope the first part of this course taught you to
make before you write a line of schema.
