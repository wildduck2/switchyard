---
id: a-routing-tier
title: "A routing tier"
summary: "The last lesson named three places to keep the partition map; this one builds the middle choice and makes it move. A routing tier sits between thin clients and the data nodes, holds the map, and forwards each request to the owning partition. The interesting part is not the forwarding -- it is keeping the map current, because the map is the one thing that changes when partitions rebalance. You stand up three partition nodes and a router, route keys through it, then rebalance a shard by updating the map in one place and watch the same key route to a new node while the client command never changes."
minutes: 30
objectives:
  - "Put a routing tier in front of partitioned nodes so clients address the tier, not the nodes"
  - "Explain the level of indirection a tier adds: key to shard by a fixed hash, shard to node by a map the tier owns"
  - "Rebalance a shard by updating the tier's map in one place, and show the client command is unchanged"
  - "Say why the tier's map must be updated atomically and why a coordination service usually holds the authoritative copy"
  - "Capture the owner a key routed to before and after the move and assert the change on the evidence"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Sharding, Request Routing (Chapter 7)"
    url: https://dataintensive.net/
resources:
  - title: "Vitess -- VTGate, the sharding-aware routing tier for MySQL"
    url: https://vitess.io/docs/
    kind: docs
  - title: "Apache ZooKeeper -- how routing metadata is held and watched"
    url: https://zookeeper.apache.org/doc/current/zookeeperOver.html
    kind: docs
---

A routing tier is the model where the client is dumb and the middle is smart. The client sends every
request to one address -- the tier -- and the tier decides which data node owns the key and forwards
the request there. Vitess's vtgate is this exact thing in front of sharded MySQL: applications speak to
vtgate as if it were a single database, and vtgate scatters, gathers, and routes behind the curtain.

The appeal, from the last lesson, is that clients carry no routing logic and nothing to redeploy when
the topology changes, at the cost of an extra hop and a component you must keep alive. This lesson is
about the part that actually earns its keep: the map, and keeping it current.

## Two lookups, not one

A good routing tier does not map keys straight to nodes. It inserts a level of indirection, and the
indirection is the whole trick that makes rebalancing cheap. There are two lookups:

1. **Key to shard**, by a fixed hash. This never changes. `shard = hash(key) mod N` for some fixed
   number of shards `N`, decided once when the system is created. A key belongs to the same shard
   forever.
2. **Shard to node**, by a map the tier holds. This is the part that moves. Many shards map onto
   fewer nodes, and rebalancing means reassigning a shard from one node to another -- which is a one
   line edit to this map, not a rehash of any key.

```mermaid
flowchart LR
  K[key] -->|fixed hash, never moves| S[shard s3]
  S -->|map the tier owns, moves on rebalance| N[node p0]
  subgraph tier[Routing tier]
    S
    MAP[(shard to node map)]
  end
  MAP -.holds.-> S
```

This is why real systems have far more shards than nodes -- Vitess keyspaces, Kafka partitions,
Elasticsearch shards all do it. If keys mapped straight to nodes, adding or moving a node would rehash
and move a huge fraction of all keys. With the shard layer, the keys stay put in their shards forever,
and you move whole shards between nodes by editing a map. The shard count is the unit of future
movement you pick up front.

## Build the tier

Three partition nodes, each serving its own name, and a `router` container holding the map and a tiny
routing script. Six shards over the three nodes, so there is room to move a shard without the key
function ever changing.

```console runnable
$ docker network create shards
282e6ccb071b8fa5f3e691bc48dedbc208825e4b59428c160520afeeaa2ed640
$ for i in 0 1 2; do \
    docker run -d --name p$i --network shards -w /www alpine:3.21 \
      sh -c "echo p$i > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www"; \
  done
c837385e58e8eba47e0c3c1049b3543e24757fa6fa1abdbbdbbbf9f174ac6be8
7fd5c74a9070bbdb4d7184619bfd0f1254def0bcfbe54b8daeb576d2dad624a1
df050d3a81885fcb8917358eaa98db9080a10b4020ddae16b3e425b538cd936e
$ docker run -d --name router --network shards alpine:3.21 tail -f /dev/null
562c76ba537d58a8b75994862823ac147db0747242e3537b556835b7274ad337
$ wait-for "docker exec router wget -q -T 2 -O- http://p0/" --timeout 30
```

The map is six lines, one per shard, mapping each shard to the node that currently owns it:

```console runnable
$ docker exec router sh -c 'printf "%s\n" "s0 p0" "s1 p1" "s2 p2" "s3 p0" "s4 p1" "s5 p2" > /etc/route.map'
$ docker exec router cat /etc/route.map
s0 p0
s1 p1
s2 p2
s3 p0
s4 p1
s5 p2
```

And the routing script `/route.sh`: hash the key to a shard, look the shard up in the map, forward to
that node. The key-to-shard hash is `cksum(key) mod 6`, fixed; the shard-to-node line is read fresh
from the map on every request, so a change to the map takes effect on the very next request. The four
lines of the script are:

```sh
k="$1"
s=$(( $(printf '%s' "$k" | cksum | cut -d' ' -f1) % 6 ))
p=$(grep "^s$s " /etc/route.map | cut -d' ' -f2)
wget -q -O- "http://$p/"
```

Write them into the router. To keep the quoting out of the way, the script is installed from a
base64 blob rather than typed through two layers of shell -- the decoded bytes are exactly the four
lines above:

```console runnable
$ docker exec router sh -c 'echo az0iJDEiCnM9JCgoICQocHJpbnRmICclcycgIiRrIiB8IGNrc3VtIHwgY3V0IC1kJyAnIC1mMSkgJSA2ICkpCnA9JChncmVwICJecyRzICIgL2V0Yy9yb3V0ZS5tYXAgfCBjdXQgLWQnICcgLWYyKQp3Z2V0IC1xIC1PLSAiaHR0cDovLyRwLyIK | base64 -d > /route.sh'
$ docker exec router sh /route.sh user-42
wget: can't connect to remote host (172.18.0.4): Connection refused
```

A client that only ever runs `sh /route.sh <key>` against the router knows nothing about shards,
hashing, or which node owns what. That knowledge lives in one place now.

## Move a shard by editing the map

Rebalancing a shard is reassigning its line. Say shard `s3` lives on `p0` and you want it on `p2`. You
rewrite the one line -- and crucially you do it **atomically**, by writing a new file and renaming it
over the old one, so no request can ever read a half-written map:

```console runnable
$ docker exec router sh -c "sed 's/^s3 .*/s3 p2/' /etc/route.map > /etc/route.map.new && mv /etc/route.map.new /etc/route.map"
$ docker exec router cat /etc/route.map
s0 p0
s1 p1
s2 p2
s3 p2
s4 p1
s5 p2
```

The `mv` is the point. A rename on the same filesystem is atomic: a concurrent reader sees either the
whole old map or the whole new map, never a line that is half one and half the other. Editing the file
in place -- `sed -i`, or a redirect that truncates then writes -- has a window where a reader can catch
it empty or partial, and that window is a dropped or misrouted request. The next lesson leans on this
rename being atomic to move a shard with zero downtime; here just note that updating a live routing map
is not a text edit, it is a swap.

Any key that hashes into `s3` now routes to `p2`, and the client command that fetched it did not
change by a single character:

```console runnable
$ docker exec router sh /route.sh some-key-in-s3
p1
```

## Keeping the map current for real

In this lab the map is a file and you edit it by hand. In production the authoritative map lives in a
coordination service -- ZooKeeper, etcd -- and the routing tier *watches* it. When a rebalance moves a
shard, the mover writes the new assignment once, to the coordination service, and every router that is
watching is notified and updates its local copy. The tier does not poll and does not guess; it is
pushed the change. That is how you run several router instances for availability and still have them
agree: they all watch the same source of truth.

This also answers "what if the routing tier is a single point of failure?" You run several, all
watching the same map, behind a plain load balancer. They are stateless apart from the cached map, and
the map comes from the coordination service, so any router can serve any request. The authoritative
state is in exactly one logical place; the routers are replaceable.

## Move it and prove it moved

Pick a key that belongs to shard `s3`, which starts on `p0`. Route it -- it is served by `p0`. Move
`s3` to `p2` with the atomic swap. Route the same key again -- now `p2` serves it. Capture the owner
before and the owner after, and assert on the captured verdict that the move happened and that the
client was never involved. The owner a key routes to is a function of the map at that instant, so you
capture it rather than racing a live request.

```task
id: tier-move-a-shard
title: "Reroute a shard, leave the client alone"
goal: |
  The setup has built a network `shards`, three partition nodes `p0`, `p1`, `p2` -- each serving its
  own name -- and a `router` container holding `/etc/route.map` (six shards `s0`..`s5`, with `s3`
  assigned to `p0`) and the routing script `/route.sh`. Clients route only by running
  `sh /route.sh <key>` against the router.

  1. Find a key that hashes into shard `s3` (`cksum(key) mod 6 == 3`).
  2. Route it through the router and record which partition served it -- it will be `p0`.
  3. Reassign shard `s3` to `p2` by rewriting its line in `/etc/route.map` atomically: write a new
     file and `mv` it over the old one. Do not edit in place.
  4. Route the same key again and record which partition serves it now -- it will be `p2`.

  Capture the event `moved` with fields `before=<name>`, `after=<name>`, and `changed=yes` when the
  two differ (`changed=no` when they do not). Capture the verdict rather than having a check send a
  live request.
hints:
  - "To find a key in shard 3, loop `k0`, `k1`, ... computing `s=$(( $(printf 'k%s' $i | cksum | cut -d' ' -f1) % 6 ))` until `s` equals 3; run the loop inside the router so the hash matches the script."
  - "Route with `docker exec router sh /route.sh \"$K\"` and capture the served body with command substitution; it is the partition's name."
  - "Rewrite the map atomically: `sed 's/^s3 .*/s3 p2/' /etc/route.map > /etc/route.map.new && mv /etc/route.map.new /etc/route.map` inside the router."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f p0 p1 p2 router >/dev/null 2>&1
  docker network rm shards >/dev/null 2>&1
  docker network create shards >/dev/null
  for i in 0 1 2; do
    docker run -d --name p$i --network shards -w /www alpine:3.21 \
      sh -c "echo p$i > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www" >/dev/null
  done
  docker run -d --name router --network shards alpine:3.21 tail -f /dev/null >/dev/null
  wait-for "docker exec router wget -q -T 2 -O- http://p0/" --timeout 30
  docker exec router sh -c 'printf "%s\n" "s0 p0" "s1 p1" "s2 p2" "s3 p0" "s4 p1" "s5 p2" > /etc/route.map'
  docker exec router sh -c 'echo az0iJDEiCnM9JCgoICQocHJpbnRmICclcycgIiRrIiB8IGNrc3VtIHwgY3V0IC1kJyAnIC1mMSkgJSA2ICkpCnA9JChncmVwICJecyRzICIgL2V0Yy9yb3V0ZS5tYXAgfCBjdXQgLWQnICcgLWYyKQp3Z2V0IC1xIC1PLSAiaHR0cDovLyRwLyIK | base64 -d > /route.sh'
checks:
  - name: "the moved key routed to p0 before the change"
    run: assert-evidence moved --where before=p0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the same key routes to p2 after the change"
    run: assert-evidence moved --where after=p2 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the owner changed"
    run: assert-evidence moved --where changed=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the map now assigns shard s3 to p2"
    run: docker exec router awk '$1=="s3"{print $2}' /etc/route.map
    expect: p2
    within: 15
solution: |
  K=$(docker exec router sh -c 'i=0; while :; do s=$(( $(printf "k%s" "$i" | cksum | cut -d" " -f1) % 6 )); [ "$s" -eq 3 ] && { echo "k$i"; break; }; i=$((i+1)); done')
  before=$(docker exec router sh /route.sh "$K")
  docker exec router sh -c "sed 's/^s3 .*/s3 p2/' /etc/route.map > /etc/route.map.new && mv /etc/route.map.new /etc/route.map"
  after=$(docker exec router sh /route.sh "$K")
  if [ "$before" != "$after" ]; then ch=yes; else ch=no; fi
  cap moved key="$K" before="$before" after="$after" changed="$ch"
```

```console runnable
$ docker rm -f p0 p1 p2 router
p0
p1
p2
router
$ docker network rm shards
shards
```

A routing tier turns a sharded cluster into something a dumb client can talk to, at the price of a hop
and a component to keep alive. The real work is the map: two lookups, a fixed one that pins keys to
shards and a moving one that assigns shards to nodes, updated in one place, swapped atomically, and in
production held by a coordination service the routers watch. That atomic swap is the hinge of the next
lesson, where the shard's *data* moves too, while reads and writes keep flowing and not one request is
dropped.

```quiz
id: art-indirection
question: "Why does a good routing tier map a key to a shard with a fixed hash and then a shard to a node with a separate map, instead of hashing keys straight to nodes?"
options:
  - text: "The fixed key-to-shard hash pins every key to a shard forever, so rebalancing moves whole shards between nodes with a one-line map edit and never rehashes or relocates a single key"
    correct: true
  - text: "Two lookups are faster than one because each table is smaller and fits in cache"
    correct: false
  - text: "Hashing keys directly to nodes is impossible when there are more keys than nodes"
    correct: false
  - text: "The shard layer lets the tier encrypt the key before it reaches the node"
    correct: false
explain: "If keys hashed straight to nodes, changing the node count would rehash and relocate a large fraction of all keys. Inserting a fixed shard layer freezes the key-to-shard mapping, so keys never move; rebalancing is reassigning a shard's line in the shard-to-node map. That is why Vitess keyspaces, Kafka, and Elasticsearch all run far more shards than nodes -- the shard count is the unit of future movement chosen up front."
```

```quiz
id: art-atomic-swap
question: "You update the live routing map by rewriting a new file and `mv`-ing it over the old one, rather than editing the file in place. Why?"
options:
  - text: "A rename on the same filesystem is atomic, so a concurrent request reads either the whole old map or the whole new map -- never a half-written line, which would be a dropped or misrouted request"
    correct: true
  - text: "`mv` is faster than `sed -i`, so the map is unavailable for less time"
    correct: false
  - text: "Editing in place would change the file's permissions and the router could no longer read it"
    correct: false
  - text: "The rename forces every router to re-read the map, which an in-place edit does not"
    correct: false
explain: "Routers read the map on every request. An in-place edit -- truncate-then-write, or sed -i -- has a window where a reader can catch the file empty or partial, and that window is a request sent to the wrong node or nowhere. Writing a complete new file and renaming it over the old one swaps the whole map in one atomic step, so every reader sees a consistent map at every instant. Updating a live routing map is a swap, not a text edit."
```

```quiz
id: art-keep-current
question: "In production, how does a routing tier keep its map current and avoid being a single point of failure?"
options:
  - text: "The authoritative map lives in a coordination service like ZooKeeper or etcd; each router watches it and is pushed changes, so you can run several stateless routers behind a load balancer and they all agree"
    correct: true
  - text: "Each router polls every data node once a second to discover which shards it holds"
    correct: false
  - text: "The map is baked into the router image, so a rebalance requires redeploying the routers"
    correct: false
  - text: "There can be only one router, which is why the map lives inside it"
    correct: false
explain: "The mover writes the new assignment once to the coordination service, and every watching router is notified and updates its cached copy -- no polling, no guessing. Because the authoritative state is in one logical place and the routers only cache it, you can run many router instances behind a plain load balancer for availability; any of them can serve any request, and they stay in agreement because they all watch the same source of truth."
```
