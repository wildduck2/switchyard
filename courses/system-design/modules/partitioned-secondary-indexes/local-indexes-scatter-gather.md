---
id: local-indexes-scatter-gather
title: "Local indexes and scatter-gather"
summary: "A primary key partitions cleanly: the key tells you the one partition to visit. A secondary index does not, because the value you are searching for says nothing about where its documents live. The first answer is a local (document-partitioned) index: every partition indexes only its own documents. Writes stay cheap -- one document touches one partition -- but a query by the indexed value has to ask every partition and merge the answers, a pattern called scatter-gather. This lesson builds three data partitions as real services, routes writes to a single partition each, runs a color query as a scatter-gather across all of them, and then adds latency to one partition to show why the slowest partition sets the whole query's tail."
minutes: 32
sandbox: { profile: linux, addons: [docker, docker-tools, netsim], nodes: 1 }
objectives:
  - "Explain why a secondary index cannot be partitioned by the same key as the primary data"
  - "Describe a local (document-partitioned) index: each partition indexes only the documents it holds"
  - "Route a write to exactly one partition and show the local index update stays on that partition"
  - "Run a secondary-index query as a scatter-gather across every partition and merge the results"
  - "Show why the slowest partition sets the tail latency of a scatter-gather query"
  - "Capture the fan-out as evidence and assert the invariant that a read touched every partition"
sources:
  - title: "Designing Data-Intensive Applications, 2nd edition -- Chapter 7: Sharding (Sharding and Secondary Indexes)"
    url: https://dataintensive.net/
  - title: "The Tail at Scale (Dean and Barroso, 2013)"
    url: https://research.google/pubs/pub40801/
resources:
  - title: "Elasticsearch -- how search scatters across shards"
    url: https://www.elastic.co/guide/en/elasticsearch/reference/current/search-your-data.html
    kind: reference
    note: "A production local-index search: the query runs on every shard and a coordinating node merges the results."
---

Partitioning the primary data is the easy half. You pick a partition key -- a document id, a user id,
a timestamp range -- and that key decides which partition a document lives on. Reading a document by
its key is a single hop, because the key is both the thing you are searching for and the thing that
chose the partition. The previous modules spent their effort on *which* partition the key maps to;
once you know that, the lookup is trivial.

Secondary indexes break this, and they break it for a reason that is worth stating plainly before any
code. A secondary index lets you find documents by some value that is *not* the partition key: all the
red cars, all the orders over $100, all the users in Berlin. The trouble is that the value you are
searching for -- `red` -- tells you nothing about where those documents live. A red car can have any
document id, so it can land on any partition. The partitioning was done by id; the search is by color;
the two have nothing to do with each other. There is no single partition you can go to and be sure you
have found every match.

There are exactly two ways out, and they are the subject of this module. You can keep the index next to
the data, so each partition indexes only its own documents -- a **local** or **document-partitioned**
index, this lesson. Or you can give the index its own partitioning, by the indexed value rather than by
the document -- a **global** or **term-partitioned** index, the next lesson. Each makes one of the two
operations cheap and the other expensive, and the whole art is knowing which operation your workload
does more of.

## The local index: the index lives with its documents

The local index is the obvious design and the default almost everywhere, from Elasticsearch shards to a
sharded relational table with per-shard indexes. Each partition holds some documents, and alongside
them it maintains an index over *only those documents*. Partition 0's color index knows about the red
cars on partition 0 and nothing else. Partition 1's color index knows about the red cars on partition
1. No partition has the whole picture for any color.

```mermaid
flowchart TB
  subgraph P0["partition 0 (ids where id%3==0)"]
    D0["docs: 3=red, 6=blue"]
    I0["local index: red -> 3"]
  end
  subgraph P1["partition 1 (ids where id%3==1)"]
    D1["docs: 1=red, 4=silver, 7=red"]
    I1["local index: red -> 1,7"]
  end
  subgraph P2["partition 2 (ids where id%3==2)"]
    D2["docs: 2=blue, 5=red"]
    I2["local index: red -> 5"]
  end
```

Look at what this does to a write and to a read, because they are opposites. A write -- store car 7,
colour red -- goes to exactly one partition, the one that owns id 7, and that partition updates both
the document and its own local index in the same place. One document, one partition, one index update.
Nothing else in the cluster has to hear about it. That is the whole appeal: writes do not fan out.

A read by color is the opposite. "Find all the red cars" cannot be answered by any single partition,
because the red cars are spread across all of them and no partition knows about the others'. So the
query has to go to *every* partition, ask each for its local matches, and merge the replies. This is
**scatter-gather**, also called fan-out: scatter the question to all partitions, gather the answers.
With three partitions a color query is three queries; with a thousand partitions it is a thousand.

## Build three partitions you can query

Each partition is a small service that stores documents as `id color` lines and can do two things:
accept a write, and answer a local lookup by color. The server is `socat`, which turns one line on a
TCP port into a call to a shell handler and forks a fresh handler per connection. The containers run
the `nicolaka/netshoot` image, which carries `tc` and `iptables` so `netsim` can shape the links later,
and they launch with `--cap-add NET_ADMIN` so those tools are allowed to run.

```console runnable
$ cat > /tmp/part.sh <<'EOF'
#!/bin/sh
read line
set -- $line
cmd=$1; shift
case "$cmd" in
  PUT)       echo "$1 $2" >> /data; echo OK ;;
  FINDLOCAL) awk -v c="$1" '$2==c{print $1}' /data | sort -n | tr '\n' ' '; echo ;;
  GET)       grep "^$1 " /data | head -1 || echo MISS ;;
  *)         echo ERR ;;
esac
EOF
$ chmod +x /tmp/part.sh
```

`PUT id color` appends a document. `FINDLOCAL color` is the local index lookup: it returns the ids of
*this partition's* documents with that color, and nothing about any other partition. Stand up three
partitions and a coordinator -- the process that routes writes and runs the scatter-gather on the
client's behalf -- on a network of their own.

```console runnable
$ docker network create pnet
29bf7aace614e50131c5ad9424aaafe59dc0fec41dfac08134ebb2ecfc726bcd
$ for p in p0 p1 p2; do \
    docker run -d --name $p --network pnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity; \
    docker cp /tmp/part.sh $p:/part.sh; \
    docker exec $p sh -c ': > /data'; \
    docker exec -d $p socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/part.sh; \
  done
7080ca0e9fc40f86ced72aaef96aa21e73b59fd21ec5034d41b1814bb5528130
Successfully copied 280B (transferred 2.05kB) to p0:/part.sh
00d803509903b0b5fcd0507a4b140492852065f273bf5c8c626fd6a2ff1f7063
Successfully copied 280B (transferred 2.05kB) to p1:/part.sh
a92f1c2b86837ded1771dc11d74d03133fd38b5f2e966fbf814cdc2385e2502a
Successfully copied 280B (transferred 2.05kB) to p2:/part.sh
$ docker run -d --name coord --network pnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity
3753c83e5d6b3f7bf0a9f982f5f781002725e9aead29ef5f3724033a3e99bc90
```

Never assume a service is up. Poll for it with a bounded wait that fails loudly instead of hanging:

```console runnable
$ wait-for "docker exec coord sh -c 'echo GET 0 | timeout 3 socat -t1 - TCP:p0:9000'" --timeout 30
```

## A write goes to one partition

The coordinator partitions by id: partition number is `id mod 3`. Store a handful of used cars. Watch
each `PUT` go to a single partition -- the one its id maps to -- and nowhere else:

```console runnable
$ for doc in "1 red" "2 blue" "3 red" "4 silver" "5 red" "6 blue" "7 red"; do \
    set -- $doc; id=$1; color=$2; p=$(( id % 3 )); \
    docker exec coord sh -c "echo 'PUT $id $color' | timeout 3 socat -t1 - TCP:p$p:9000"; \
    echo "car $id ($color) -> p$p"; \
  done
OK
car 1 (red) -> p1
OK
car 2 (blue) -> p2
OK
car 3 (red) -> p0
OK
car 4 (silver) -> p1
OK
car 5 (red) -> p2
OK
car 6 (blue) -> p0
OK
car 7 (red) -> p1
```

The red cars landed on three different partitions -- 3 on p0, 1 and 7 on p1, 5 on p2 -- because the id
chose the partition and the id has nothing to do with the color. That spread is not bad luck; it is the
normal state of a local index and the exact reason the read has to fan out. Each partition's local
index now covers only its own reds:

```console runnable
$ for p in p0 p1 p2; do \
    printf '%s local reds: ' "$p"; \
    docker exec coord sh -c "echo 'FINDLOCAL red' | timeout 3 socat -t1 - TCP:$p:9000"; \
  done
p0 local reds: 3
p1 local reds: 1 7
p2 local reds: 5
```

No partition can answer "all red cars" by itself. p0 would say `3`, p1 would say `1 7`, p2 would say
`5`, and each would be telling the truth about its own documents and missing three quarters of the
answer.

## A read scatters to all of them

To get the full set, the coordinator asks every partition and merges. This is the scatter-gather: three
requests for one logical query, and the result is the union of the three local answers.

```console runnable
$ reds=""
$ for p in p0 p1 p2; do \
    local=$(docker exec coord sh -c "echo 'FINDLOCAL red' | timeout 3 socat -t1 - TCP:$p:9000"); \
    reds="$reds $local"; \
  done
$ echo "all red cars:" $(echo $reds | tr ' ' '\n' | sort -n | tr '\n' ' ')
all red cars: 1 3 5 7
```

That returns `1 3 5 7`, assembled from three partitions that each knew a fragment. The cost is baked
into the shape: the query did `N` partition reads to answer one question, where the primary-key lookup
did one. This is **read amplification**, and it grows with the number of partitions. A system that
partitions a thousand ways to spread its writes has turned every secondary-index query into a
thousand-way fan-out, which is why local-index search clusters watch their partition count as carefully
as their data size.

## The slowest partition sets the tail

Scatter-gather has a second cost that read amplification alone does not capture, and it is the one that
hurts in production. A scatter-gather query is not done until *every* partition has answered, because a
partition you have not heard from might be holding matches you need. That means the query's latency is
the latency of the **slowest** partition, not the average one. Add latency to just one link and the
whole query inherits it. `netsim link` shapes both directions between two containers; the delay is in
milliseconds.

```console runnable
$ netsim link coord p2 --delay 300
netsim: shaped coord<->p2 delay 300ms
```

Now p0 and p1 answer immediately and p2 answers 300 ms late, and the merged result cannot be returned
until p2 is in. Time the fan-out and you are timing p2:

```console runnable
$ for p in p0 p1 p2; do \
    docker exec coord sh -c "echo 'FINDLOCAL red' | timeout 3 socat -t1 - TCP:$p:9000" >/dev/null; \
  done
```

This is **tail latency amplification**, the subject of *The Tail at Scale*: the more partitions you
scatter to, the more likely it is that *at least one* of them is having a slow moment -- a garbage
collection pause, a disk hiccup, a busy neighbour -- and the slow one drags the whole query with it. A
query that touches one partition is slow only when that partition is slow; a query that touches a
thousand is slow whenever *any* of the thousand is slow, which is almost always. Fanning out trades a
rare bad case for a common one. Heal the link before moving on:

```console runnable
$ netsim reset
netsim: reset
```

```quiz
id: lsg-why-scatter
question: "Why must a query on a local (document-partitioned) secondary index visit every partition?"
options:
  - text: "Because the documents matching the indexed value were placed by the primary key, which is unrelated to the value, so matches can sit on any partition and no partition knows about the others' documents"
    correct: true
  - text: "Because the index itself is stored on only one partition and every query must route through it"
    correct: false
  - text: "Because local indexes are not sorted, so each partition must be rescanned on every query"
    correct: false
  - text: "Because the coordinator does not know which partition owns the indexed value until it asks all of them once"
    correct: false
explain: "A local index indexes only the documents on its own partition, and those documents were partitioned by the primary key. The value you are searching for -- a color, a city -- had no say in where its documents landed, so matching documents are scattered across all partitions and each partition's index sees only its own slice. There is no single partition that holds, or even knows about, the full answer, so the query has to ask everyone and merge, which is scatter-gather."
```

```quiz
id: lsg-write-cost
question: "In a local-index design, how many partitions does a single document write touch, and why is that the design's main attraction?"
options:
  - text: "One: the document and its index entry live on the same partition, so the write and the index update happen together and nothing else in the cluster is involved"
    correct: true
  - text: "All of them, because every partition's index must be kept consistent with every write"
    correct: false
  - text: "Two: one for the document and one for a shared index partition"
    correct: false
  - text: "It depends on the indexed value, which selects the index partition to update"
    correct: false
explain: "Because the index is local, the partition that owns the document also owns that document's index entries. Writing the document and updating its color and make indexes is all one partition's work, done in one place, with no coordination. That is the whole appeal of local indexing: writes do not fan out. The price is paid on the read side, where a secondary-index query must scatter to every partition. The global index in the next lesson makes the opposite trade."
```

```quiz
id: lsg-tail
question: "A scatter-gather query fans out to 100 partitions. Ninety-nine answer in 5 ms and one answers in 400 ms. How long does the query take, and what does this illustrate?"
options:
  - text: "About 400 ms: the query cannot return until the slowest partition answers, so the tail of the slowest partition becomes the latency of the whole query -- tail latency amplification"
    correct: true
  - text: "About 5 ms: the coordinator returns as soon as a majority of partitions answer"
    correct: false
  - text: "About 9 ms: the average of the partition latencies"
    correct: false
  - text: "About 40 ms: the coordinator times out the slow partition and returns the rest"
    correct: false
explain: "A scatter-gather result is incomplete until every partition has reported, because an unanswered partition might hold matches. So the query waits for the slowest, and its latency is the maximum over partitions, not the average. The more partitions you fan out to, the greater the chance that at least one is momentarily slow, so wide fan-out makes a rare per-partition slowdown into a common whole-query slowdown. Returning early on a timeout trades completeness for latency, which is a real option but changes the answer's meaning."
```

## Practice

```task
id: lx-scatter-gather
title: "Measure the fan-out of a local-index query"
goal: |
  The setup has built a network `lxnet` with three data partitions `lp0`, `lp1`, `lp2` (each a socat
  server storing `id color` documents) and a coordinator `lcoord`. It seeded three red cars, one on
  each partition: id 3 on `lp0`, id 1 on `lp1`, id 5 on `lp2`, plus some non-red cars. The evidence
  file is fresh.

  Show the asymmetry between a write and a read on a local index, and capture the fan-out.

  1. Insert one more red car, id 10. Route it by `id mod 3` to the single partition that owns it, and
     capture that write as `cap writehit p=<partition>` -- exactly one capture, because a write touches
     one partition.
  2. Run the color query for `red` as a scatter-gather: ask `lp0`, `lp1`, `lp2` in turn with
     `FINDLOCAL red`, and for each partition you ask, capture `cap qhit p=<partition>`.
  3. Merge the local answers into the full set of red ids, and capture its size as
     `cap redfound n=<count>`.

  The write hitting one partition and the read hitting all three is the invariant that defines a local
  index, so capture each hit rather than timing the query.
hints:
  - "`p=$(( 10 % 3 ))` is 1, so car 10 is a `PUT` to `lp1` only: `docker exec lcoord sh -c \"echo 'PUT 10 red' | timeout 3 socat -t1 - TCP:lp1:9000\"`."
  - "`cap writehit p=lp1` once for the write; then loop over `lp0 lp1 lp2` doing `FINDLOCAL red` and `cap qhit p=$p` on each, which is three captures."
  - "Collect every partition's ids into one variable, then `echo $ids | tr ' ' '\\n' | sort -nu | grep -c .` counts the distinct ids; capture it as `cap redfound n=$count` (it is 4: ids 1, 3, 5, 10)."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f lp0 lp1 lp2 lcoord >/dev/null 2>&1
  docker network rm lxnet >/dev/null 2>&1
  cat > /tmp/lpart.sh <<'EOF'
  #!/bin/sh
  read line
  set -- $line
  cmd=$1; shift
  case "$cmd" in
    PUT)       echo "$1 $2" >> /data; echo OK ;;
    FINDLOCAL) awk -v c="$1" '$2==c{print $1}' /data | sort -n | tr '\n' ' '; echo ;;
    GET)       grep "^$1 " /data | head -1 || echo MISS ;;
    *)         echo ERR ;;
  esac
  EOF
  chmod +x /tmp/lpart.sh
  docker network create lxnet >/dev/null
  for p in lp0 lp1 lp2; do
    docker run -d --name $p --network lxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
    docker cp /tmp/lpart.sh $p:/part.sh
    docker exec $p sh -c ': > /data'
    docker exec -d $p socat TCP-LISTEN:9000,reuseaddr,fork EXEC:/part.sh
  done
  docker run -d --name lcoord --network lxnet --cap-add NET_ADMIN nicolaka/netshoot:v0.13 sleep infinity >/dev/null
  wait-for "docker exec lcoord sh -c 'echo GET 0 | timeout 3 socat -t1 - TCP:lp0:9000'" --timeout 30
  docker exec lcoord sh -c "echo 'PUT 3 red'    | timeout 3 socat -t1 - TCP:lp0:9000" >/dev/null
  docker exec lcoord sh -c "echo 'PUT 6 blue'   | timeout 3 socat -t1 - TCP:lp0:9000" >/dev/null
  docker exec lcoord sh -c "echo 'PUT 1 red'    | timeout 3 socat -t1 - TCP:lp1:9000" >/dev/null
  docker exec lcoord sh -c "echo 'PUT 4 silver' | timeout 3 socat -t1 - TCP:lp1:9000" >/dev/null
  docker exec lcoord sh -c "echo 'PUT 5 red'    | timeout 3 socat -t1 - TCP:lp2:9000" >/dev/null
  docker exec lcoord sh -c "echo 'PUT 2 blue'   | timeout 3 socat -t1 - TCP:lp2:9000" >/dev/null
checks:
  - name: "the write touched exactly one partition"
    run: assert-evidence writehit --count 1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the color query scattered to all three partitions"
    run: assert-evidence qhit --count 3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the merged result holds every red car across the partitions"
    run: assert-evidence redfound --where n=4 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "partition lp1 really stored the new red car"
    run: docker exec lcoord sh -c "echo 'FINDLOCAL red' | timeout 3 socat -t1 - TCP:lp1:9000"
    expect: "1 10"
    within: 15
solution: |
  p=$(( 10 % 3 ))
  docker exec lcoord sh -c "echo 'PUT 10 red' | timeout 3 socat -t1 - TCP:lp$p:9000" >/dev/null
  cap writehit p=lp$p
  ids=""
  for p in lp0 lp1 lp2; do
    local=$(docker exec lcoord sh -c "echo 'FINDLOCAL red' | timeout 3 socat -t1 - TCP:$p:9000" 2>/dev/null)
    cap qhit p=$p
    ids="$ids $local"
  done
  count=$(echo $ids | tr ' ' '\n' | sort -nu | grep -c .)
  cap redfound n=$count
```

```console runnable
$ docker rm -f p0 p1 p2 coord
p0
p1
p2
coord
$ docker network rm pnet
pnet
$ netsim reset
netsim: reset
```

A local index is the design that keeps writes honest: one document, one partition, one index update, no
coordination. It pays for that at read time, where every secondary-index query becomes a scatter-gather
whose cost grows with the partition count and whose latency is set by the slowest partition it touches.
That is the right trade when you write far more than you query by secondary value, or when your
partition count is small. When the reverse is true -- when the secondary-index query is your hot path
and you cannot afford to ask every partition -- you want the index partitioned by the value itself, so a
query goes to exactly one place. That is the global index, and it is next.
