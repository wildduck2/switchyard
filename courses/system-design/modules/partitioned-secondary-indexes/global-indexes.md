---
id: global-indexes
title: "Global indexes"
summary: "A local index makes writes cheap and reads expensive by forcing every query to scatter across all partitions. A global, or term-partitioned, index flips the trade: the index is partitioned by the indexed value, not by the document, so every document with a given value has its index entry in one place. A query by that value goes to exactly one index partition and returns the full answer in a single hop, no scatter-gather. This lesson builds data partitions and a separate set of term-partitioned index partitions, routes a color term to its one owning index partition, and reads back the complete posting list -- documents that physically live on three different data partitions, assembled from a single index read."
minutes: 30
objectives:
  - "Describe a global (term-partitioned) index: the index is partitioned by the indexed value, not the document"
  - "Explain why a term read on a global index touches one index partition and returns the full answer"
  - "Route a term to its owning index partition and read the complete posting list in a single hop"
  - "Contrast the read cost of a global index (one hop) with a local index (scatter to all partitions)"
  - "Capture the index fan-out as evidence and assert the invariant that exactly one index partition answered"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 7: Sharding (Sharding and Secondary Indexes)"
    url: https://dataintensive.net/
  - title: "Amazon DynamoDB -- Global Secondary Indexes"
    url: https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/GSI.html
resources:
  - title: "Amazon DynamoDB -- general guidelines for secondary indexes"
    url: https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/bp-indexes-general.html
    kind: reference
    note: "A production global index: a GSI is sharded by its own key, so a query on it reads one partition rather than all of them."
---

The previous lesson left you with a design that writes well and reads badly: the local index keeps each
partition's index next to its own documents, so a write stays on one partition, but a query by the
indexed value has to scatter to every partition and merge. The read amplification grows with the
partition count and the latency is set by the slowest partition touched. If your workload queries by
secondary value far more than it writes, that trade is upside down, and you want its mirror image.

The global index is that mirror image. Instead of partitioning the index the way you partitioned the
documents, you partition it by the **indexed value itself** -- the *term*. Every document whose color
is red has its index entry on the one index partition that owns the term `red`, no matter which data
partition the document physically lives on. The index is a cluster-wide structure, cut into partitions
by term rather than by document, which is why it is also called a **term-partitioned** index.

The payoff is immediate: a query for red cars goes to the one index partition that owns `red`, reads one
posting list, and has the complete answer. One hop, not `N`. The scatter-gather is gone. DynamoDB's
Global Secondary Indexes are exactly this -- the GSI is itself a table sharded by its own key -- and it
is why a GSI query reads a single partition while a scan reads them all.

## Two partitionings, side by side

The system now has two independent partition schemes living in the same cluster. The data partitions
are cut by document id, as before. The index partitions are cut by term. A document and its own index
entry usually land on different partitions, and that is the point, not an accident.

```mermaid
flowchart TB
  subgraph DATA["data partitions (by id)"]
    D0["p0: 3=red, 6=blue"]
    D1["p1: 1=red, 4=silver, 7=red"]
    D2["p2: 2=blue, 5=red"]
  end
  subgraph IDX["index partitions (by term)"]
    G1["gi1: terms a-m<br/>blue -> 2,6<br/>black -> ..."]
    G2["gi2: terms n-z<br/>red -> 1,3,5,7<br/>silver -> 4"]
  end
  D0 -. "red 3" .-> G2
  D1 -. "red 1,7 / silver 4" .-> G2
  D2 -. "red 5" .-> G2
```

Follow the term `red`. Its documents are id 3 (on p0), ids 1 and 7 (on p1), and id 5 (on p2) -- three
different data partitions. But every one of those index entries lives on `gi2`, the index partition
that owns terms `n` through `z`, because `red` starts with `r`. The posting list `red -> 1,3,5,7` sits
whole on a single partition. A reader who wants the red cars asks `gi2` once and is done; it never
touches a data partition to *find* the matches, only afterwards to fetch the documents themselves.

That is the structural difference from the local index. The local index spreads the answer for a term
across every partition, so you must gather it. The global index concentrates the answer for a term on
one partition, so you can read it.

## Build data partitions and term-partitioned index partitions

The data partitions store documents as before. The index partitions are a second, separate set of
services that store postings as `term id` lines and answer a lookup by term. Both are socat servers on
`netshoot`; this lesson shapes no links, so no `netsim`, but the pattern is the same.

```console runnable
$ cat > /tmp/data.sh <<'EOF'
#!/bin/sh
read line
set -- $line
cmd=$1; shift
case "$cmd" in
  PUT) echo "$1 $2" >> /data; echo OK ;;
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

`INDEX term id` adds a posting. `LOOKUP term` returns every id filed under that term on this index
partition -- the whole posting list, because a global index keeps the whole list in one place. Stand up
three data partitions, two index partitions, and a coordinator.

```console runnable
$ docker network create gnet
8042ea3f9a9cfa2ebf4842909e600d0dd62fcf21d98740b31d4417ce70313e0a
$ for p in p0 p1 p2; do \
    docker run -d --name $p --network gnet nicolaka/netshoot:v0.13 sleep infinity; \
    docker cp /tmp/data.sh $p:/srv.sh; \
    docker exec $p sh -c ': > /data'; \
    docker exec -d $p socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/srv.sh; \
  done
Unable to find image 'nicolaka/netshoot:v0.13' locally
v0.13: Pulling from nicolaka/netshoot
c26a20d23015: Pull complete
d950b49d38a3: Pull complete
bca4290a9639: Pull complete
edfc825827eb: Pull complete
a528d9b2b382: Pull complete
bb17b294a212: Pull complete
9c0f7e2b0738: Pull complete
9678a77142b0: Pull complete
eb867cf2ab3b: Pull complete
823e331518c5: Pull complete
d19aa855113d: Pull complete
4f4fb700ef54: Pull complete
d43485a60834: Pull complete
843ab9a83553: Pull complete
80560c29d27f: Pull complete
e16a50657923: Download complete
Digest: sha256:a20c2531bf35436ed3766cd6cfe89d352b050ccc4d7005ce6400adf97503da1b
Status: Downloaded newer image for nicolaka/netshoot:v0.13
bef4d7e84abb99290dd3f3876974e0901c4f16b9f1b5878a8b4c7a81415c56df
Successfully copied 178B (transferred 2.05kB) to p0:/srv.sh
e005e176d1ef3f409c7366a86d6e1989bb6f8749f82a1d952e59a38b8ad76288
Successfully copied 178B (transferred 2.05kB) to p1:/srv.sh
e65c941e08db63b9d3611baf52de59e3ed62b51bc75fd6fa89592d35dd187ff9
Successfully copied 178B (transferred 2.05kB) to p2:/srv.sh
$ for g in gi1 gi2; do \
    docker run -d --name $g --network gnet nicolaka/netshoot:v0.13 sleep infinity; \
    docker cp /tmp/index.sh $g:/srv.sh; \
    docker exec $g sh -c ': > /idx'; \
    docker exec -d $g socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/srv.sh; \
  done
d2f5372dd02088211af0b0b8e965ee386088422e80d6a9b38713a3b0dc9f794b
Successfully copied 212B (transferred 2.05kB) to gi1:/srv.sh
8a22c4f82599eae9f2dac871fb720d6c51a301286b478e9bfa902bbbfd08017c
Successfully copied 212B (transferred 2.05kB) to gi2:/srv.sh
$ docker run -d --name coord --network gnet nicolaka/netshoot:v0.13 sleep infinity
5bfa831b6c0e2e46e59f19797522b45bafd01a8c429b51a07a2e7c1913fff7a2
```

Poll for readiness on both tiers before using them:

```console runnable
$ wait-for "docker exec coord sh -c 'echo GET 0 | timeout 3 socat -t1 - TCP:p0:9000'" --timeout 30
$ wait-for "docker exec coord sh -c 'echo LOOKUP x | timeout 3 socat -t1 - TCP:gi1:9000'" --timeout 30
```

## Writing: the document and the index entry part ways

The coordinator owns both routing rules. A document is routed to its data partition by `id mod 3`. A
term is routed to its index partition by its first letter: `a` through `m` go to `gi1`, `n` through `z`
go to `gi2`. On every write the coordinator does both -- stores the document on its data partition and
files the index entry on the term's index partition -- and the two usually go to different nodes.

```console runnable
$ for doc in "1 red" "2 blue" "3 red" "4 silver" "5 red" "6 blue" "7 red"; do \
    set -- $doc; id=$1; color=$2; \
    p=$(( id % 3 )); \
    case "$color" in [a-m]*) g=gi1 ;; *) g=gi2 ;; esac; \
    docker exec coord sh -c "echo 'PUT $id $color'   | timeout 3 socat -t1 - TCP:p$p:9000" >/dev/null; \
    docker exec coord sh -c "echo 'INDEX $color $id' | timeout 3 socat -t1 - TCP:$g:9000"  >/dev/null; \
    echo "car $id ($color) -> data p$p, index $g"; \
  done
car 1 (red) -> data p1, index gi2
car 2 (blue) -> data p2, index gi1
car 3 (red) -> data p0, index gi2
car 4 (silver) -> data p1, index gi2
car 5 (red) -> data p2, index gi2
car 6 (blue) -> data p0, index gi1
car 7 (red) -> data p1, index gi2
```

Notice the index routing ignores the data partition entirely. Every red car's index entry went to
`gi2`; every blue car's went to `gi1`; the data partition each document sits on had no bearing on it.
The write did more work than in the local design -- it touched a data partition *and* an index partition
-- and that extra work is the subject of the next lesson. For now, look at what it bought.

## Reading: one hop, full answer

A query for red cars routes the term `red` to its owner, `gi2`, and reads the posting list. One request,
one partition, and the complete set comes back -- ids that live on p0, p1 and p2, assembled by a single
index read:

```console runnable
$ color=red
$ case "$color" in [a-m]*) g=gi1 ;; *) g=gi2 ;; esac
$ echo "term '$color' is owned by $g"
term 'red' is owned by gi2
$ docker exec coord sh -c "echo 'LOOKUP $color' | timeout 3 socat -t1 - TCP:$g:9000"
1 3 5 7
```

That returns `1 3 5 7` from `gi2` alone. Compare it, line for line, with the local-index read in the
previous lesson: there you asked p0, p1 and p2 and merged three fragments; here you ask `gi2` and it
hands you the whole list. The posting list is a cross-partition fact -- its four ids live on three data
partitions -- but it is *stored* in one place, so it is *read* in one place.

```mermaid
sequenceDiagram
  participant C as coordinator
  participant G as gi2 (owns 'red')
  C->>G: LOOKUP red
  G-->>C: 1 3 5 7
  Note over C,G: one hop, complete posting list -- no scatter
```

A different term lands on a different single partition. `blue` starts with `b`, so it is owned by
`gi1`, and a blue query reads `gi1` and nobody else:

```console runnable
$ color=blue
$ case "$color" in [a-m]*) g=gi1 ;; *) g=gi2 ;; esac
$ echo "term '$color' is owned by $g"
term 'blue' is owned by gi1
$ docker exec coord sh -c "echo 'LOOKUP $color' | timeout 3 socat -t1 - TCP:$g:9000"
2 6
```

The read fan-out of a global index is one, independent of how many data partitions you have. Grow from
three data partitions to three thousand and a red query still reads exactly one index partition. That is
the property a read-heavy, query-by-value workload is paying for, and it is the exact opposite of the
local index, whose read fan-out is the partition count.

```quiz
id: gi-term-partitioned
question: "What does it mean for a global secondary index to be term-partitioned?"
options:
  - text: "The index is partitioned by the indexed value, so all entries for a given value live on one index partition regardless of which data partition holds the documents"
    correct: true
  - text: "The index is partitioned the same way as the data, so each document's index entry sits on the document's own partition"
    correct: false
  - text: "The index is stored on every partition in full, so any partition can answer a query"
    correct: false
  - text: "The index is split by document id ranges, with one range per index partition"
    correct: false
explain: "A term-partitioned (global) index is cut by the indexed value -- the term -- not by the document. Every entry for the term red is on the one index partition that owns red, even though the red documents themselves are scattered across many data partitions by their primary key. That concentration is what lets a query for red read a single index partition and get the whole posting list. Partitioning the index the same way as the data is the local index from the previous lesson, which spreads each term across all partitions."
```

```quiz
id: gi-read-hops
question: "A cluster has 50 data partitions and a global index on color. How many index partitions does a query for all red cars read, and why?"
options:
  - text: "One: the term red is owned by a single index partition, which holds the complete posting list, so the query reads it and is done -- independent of the number of data partitions"
    correct: true
  - text: "Fifty: the query must still check each data partition for red documents"
    correct: false
  - text: "Twenty-five: a quorum of the index partitions"
    correct: false
  - text: "It depends on how many red cars there are, one index partition per match"
    correct: false
explain: "A global index concentrates each term's entries on the one index partition that owns that term, so the full posting list for red is in one place and the query reads exactly that one index partition. The data partition count is irrelevant to the read: 50 or 5000 data partitions, a red query still reads a single index partition. This single-hop read is the whole reason to choose a global index, and it is the mirror image of the local index, whose read fan-out equals the partition count."
```

```quiz
id: gi-vs-local
question: "Compared with a local index, a global index changes the cost of reads and writes in which direction?"
options:
  - text: "Reads get cheaper (one index partition instead of scattering to all) and writes get more expensive (a document write must also update a remote index partition)"
    correct: true
  - text: "Both reads and writes get cheaper, which is why global indexes are always preferred"
    correct: false
  - text: "Reads get more expensive and writes get cheaper"
    correct: false
  - text: "Neither changes; only the storage layout differs"
    correct: false
explain: "The two designs are opposite trades. A local index keeps writes on one partition but forces reads to scatter to all. A global index makes reads a single hop to the term's index partition, but a document write now has to update an index partition that usually lives on a different node from the document, so the write fans out. Whether that is a good deal depends entirely on your read-to-write ratio by secondary value, and the extra write cost is exactly what the next lesson measures."
```

## Practice

```task
id: gx-one-hop-read
title: "Read a term from one index partition"
goal: |
  The setup has built a network `gxnet` with three data partitions `gp0`, `gp1`, `gp2`, two
  term-partitioned index partitions `gg1` (terms a-m) and `gg2` (terms n-z), and a coordinator
  `gcoord`. It seeded seven cars and populated the global color index, so the red postings already
  sit on `gg2` and the blue postings on `gg1`. The evidence file is fresh.

  Show that a global-index read is a single hop that returns the full answer.

  1. Route the term `red` to its owning index partition by first letter (`a`-`m` -> `gg1`, else
     `gg2`), and do one `LOOKUP red` against that partition only. Capture the partition you asked as
     `cap idxhit p=<partition>` -- exactly one capture, because a global read touches one index
     partition.
  2. Capture the size of the posting list that came back as `cap termfound n=<count>`.

  A single index partition holding the complete cross-partition answer is the invariant that defines a
  global index, so capture the one hit and the full count rather than timing the read.
hints:
  - "`case red in [a-m]*) g=gg1 ;; *) g=gg2 ;; esac` sends `red` to `gg2`; capture it with `cap idxhit p=gg2`."
  - "`docker exec gcoord sh -c \"echo 'LOOKUP red' | timeout 3 socat -t1 - TCP:gg2:9000\"` returns the ids space-separated; the posting list is `1 3 5 7`."
  - "Count the ids with `echo $list | tr ' ' '\\n' | grep -c .` and capture `cap termfound n=$count` (it is 4)."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f gp0 gp1 gp2 gg1 gg2 gcoord >/dev/null 2>&1
  docker network rm gxnet >/dev/null 2>&1
  cat > /tmp/gdata.sh <<'EOF'
  #!/bin/sh
  read line
  set -- $line
  cmd=$1; shift
  case "$cmd" in
    PUT) echo "$1 $2" >> /data; echo OK ;;
    GET) grep "^$1 " /data | head -1 || echo MISS ;;
    *)   echo ERR ;;
  esac
  EOF
  cat > /tmp/gindex.sh <<'EOF'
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
  chmod +x /tmp/gdata.sh /tmp/gindex.sh
  docker network create gxnet >/dev/null
  for p in gp0 gp1 gp2; do
    docker run -d --name $p --network gxnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/gdata.sh $p:/srv.sh
    docker exec $p sh -c ': > /data'
    docker exec -d $p socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/srv.sh
  done
  for g in gg1 gg2; do
    docker run -d --name $g --network gxnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/gindex.sh $g:/srv.sh
    docker exec $g sh -c ': > /idx'
    docker exec -d $g socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/srv.sh
  done
  docker run -d --name gcoord --network gxnet nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for "docker exec gcoord sh -c 'echo GET 0 | timeout 3 socat -t1 - TCP:gp0:9000'" --timeout 30
  wait-for "docker exec gcoord sh -c 'echo LOOKUP x | timeout 3 socat -t1 - TCP:gg1:9000'" --timeout 30
  for doc in "1 red" "2 blue" "3 red" "4 silver" "5 red" "6 blue" "7 red"; do
    set -- $doc; id=$1; color=$2
    p=$(( id % 3 ))
    case "$color" in [a-m]*) g=gg1 ;; *) g=gg2 ;; esac
    docker exec gcoord sh -c "echo 'PUT $id $color'   | timeout 3 socat -t1 - TCP:gp$p:9000" >/dev/null
    docker exec gcoord sh -c "echo 'INDEX $color $id' | timeout 3 socat -t1 - TCP:$g:9000"  >/dev/null
  done
checks:
  - name: "the read touched exactly one index partition"
    run: assert-evidence idxhit --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "it was gg2, the partition that owns the term red"
    run: assert-evidence idxhit --where p=gg2 --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the single index partition returned the complete posting list"
    run: assert-evidence termfound --where n=4 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "gg2 really holds the full red posting list across data partitions"
    run: docker exec gcoord sh -c "echo 'LOOKUP red' | timeout 3 socat -t1 - TCP:gg2:9000"
    expect: "1 3 5 7"
    within: 15
solution: |
  color=red
  case "$color" in [a-m]*) g=gg1 ;; *) g=gg2 ;; esac
  list=$(docker exec gcoord sh -c "echo 'LOOKUP $color' | timeout 3 socat -t1 - TCP:$g:9000" 2>/dev/null)
  cap idxhit p=$g
  count=$(echo $list | tr ' ' '\n' | grep -c .)
  cap termfound n=$count
```

```console runnable
$ docker rm -f p0 p1 p2 gi1 gi2 coord
p0
p1
p2
gi1
gi2
coord
$ docker network rm gnet
gnet
```

A global index is the design that answers a query-by-value in one hop. Partition the index by the term
rather than the document, and every term's postings gather on a single partition, so a read goes to one
place no matter how wide the data is spread. The cost did not vanish; it moved. Every write now has to
reach out to the index partition that owns each of its values, and when a document has several indexed
fields those index partitions are on several different nodes. The next lesson counts that cost exactly
and asks the only question that decides between the two designs: how often do you read, and how often do
you write?
