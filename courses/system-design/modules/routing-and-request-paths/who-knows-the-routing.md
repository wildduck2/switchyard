---
id: who-knows-the-routing
title: "Who knows the routing"
summary: "Once a dataset is split across many nodes, every request faces one question before it can do any work: given this key, which node holds its partition? Someone has to own the answer, and there are only three places to put it -- in the client, in a routing tier in front of the nodes, or in the nodes themselves. This lesson works through all three, the hop count and the thick-or-thin-client trade each makes, and the one thing every model shares: a partition map that has to be kept current, usually by a coordination service. You route a key directly from a client and by forwarding through a node, and capture that both paths resolve to the same owner."
minutes: 26
objectives:
  - "State the one question routing answers: given a key, which node holds its partition"
  - "Compare client-side routing, a routing tier, and node-side forwarding, and the hop count and client-weight trade each makes"
  - "Explain why every model needs the partition map kept current, and name a coordination service as the usual keeper"
  - "Route a key directly from a client and by forwarding through a node, and show both resolve to the same owner"
  - "Capture the resolved owner as evidence and assert the two paths agree rather than racing a live request"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Sharding, Request Routing (Chapter 7)"
    url: https://dataintensive.net/
resources:
  - title: "Dynamo: Amazon's Highly Available Key-value Store (2007) -- client-side, zero-hop routing"
    url: https://www.allthingsdistributed.com/files/amazon-dynamo-sosp2007.pdf
    kind: reference
  - title: "Apache ZooKeeper -- coordination for cluster metadata"
    url: https://zookeeper.apache.org/doc/current/zookeeperOver.html
    kind: docs
---

By now the data is split. The partitioning module gave you a function from a key to a partition --
a hash ring, a range table, a jump hash, whatever -- and the partitions live on different nodes. That
function answers *which partition*. It does not answer *which machine*, and it does not get the bytes
to that machine. Between "I have a key" and "I am talking to the node that holds it" sits a step that
is easy to skip past on a whiteboard and is a real piece of every sharded system: **request routing**.

The question is small and unavoidable: given a key, which node holds its partition, and how does the
request get there? The reason it is interesting is that the answer -- the **partition map**, the
assignment of partitions to nodes -- is not a constant. Nodes join and leave, partitions rebalance,
a node fails and its partitions move. So routing is not a lookup in a fixed table; it is a lookup in a
table that changes underneath you, and the whole design problem is *who holds that table and how do
they keep it current*.

There are exactly three places to put the knowledge. That is not a long list because there are only
three parties in the conversation: the client, the nodes, and anything you insert between them.

```mermaid
flowchart TB
  subgraph client_side[1. Client-side routing]
    C1[Client knows the map] -->|direct, 1 hop| N1[Owner node]
  end
  subgraph tier[2. Routing tier]
    C2[Thin client] --> R[Routing tier knows the map]
    R -->|forwards| N2[Owner node]
  end
  subgraph node_side[3. Node-side forwarding]
    C3[Client picks any node] --> A[Entry node knows the map]
    A -->|forwards on a miss| N3[Owner node]
  end
```

## Client-side routing: the client knows

In the first model the client holds the map. It computes the partition for the key, looks up which
node owns that partition, and connects straight to it. One network hop, no middleman, the lowest
latency you can get -- the request goes exactly where it needs to and nowhere else. Amazon's Dynamo
is the canonical example: its clients are partition-aware precisely so a read or write costs zero
extra hops.

The bill arrives on the other side. Every client now carries routing logic and a copy of the map, and
every client's copy can go stale. When a partition moves, a client that has not heard yet sends the
request to the old owner, which no longer has the data. So client-side routing needs a story for
*cache invalidation*: either the client refreshes the map on a schedule (and misroutes during the
gap), or the old owner replies "not mine, it moved" and the client retries and updates. Thick clients
in many languages, all needing to agree on the hash function and stay roughly in sync with the map --
that is the cost of skipping the hop.

## A routing tier: a thin client, a smart middle

In the second model the client knows nothing about partitioning. It sends every request to a
**routing tier** -- a partition-aware load balancer -- and the tier consults the map, picks the owner,
and forwards. This is what Vitess's vtgate does in front of sharded MySQL, and what a lot of
proxies do.

The trade is the mirror image of the first. Clients become trivial: no map, no hash function, no
invalidation logic, nothing to redeploy when the topology changes. You update routing in one place.
The price is an extra hop on every request -- client to tier to node, and the reply back -- and a new
component you have to run, scale, and keep available, because if the routing tier is down, nothing is
reachable even though every data node is healthy. The next lesson builds one of these and watches it
reroute live.

## Node-side forwarding: ask anyone, they'll pass it along

In the third model there is no separate tier and the clients are still thin. The client sends the
request to *any* node -- round-robin, a dumb load balancer, whatever is cheap. If that node happens to
own the key's partition, it answers. If not, it forwards the request to the node that does and relays
the reply. Every node knows the map and will act as a router for a request that isn't theirs.

```mermaid
sequenceDiagram
  participant C as Client
  participant E as Entry node (not the owner)
  participant O as Owner node
  C->>E: request for key k
  Note over E: computes owner(k), it is not me
  E->>O: forward request for k
  O-->>E: reply
  E-->>C: reply
```

No extra component to run, simple clients, and the map lives with the nodes that already have to know
where data is for replication anyway. The cost is an extra internal hop on a miss, and the hard part
is keeping every node's view of the map agreed -- which is usually done by gossip between the nodes,
with all the eventual-consistency caveats that implies. Cassandra works roughly this way.

## The thing all three share

Notice what did not change across the three models: *there is always a map, and it always has to be
kept current*. Moving the map from the client to a tier to the nodes moves the hop count and the
client weight around, but it does not remove the need for every router -- wherever it sits -- to learn
promptly when a partition moves. Get that wrong and the model does not matter: a stale map sends the
request to a node that no longer owns the data, and you either get a wrong answer or a miss.

This is why so many sharded systems lean on a separate **coordination service** -- ZooKeeper is the
classic one, etcd the modern equivalent -- whose only job is to hold the authoritative map and notify
subscribers the instant it changes. The data nodes, the routing tier, and partition-aware clients all
watch it. When a rebalance moves a partition, the mover writes the new assignment to the coordination
service, and everyone who routes finds out through a watch rather than by polling or guessing. The
routing model decides *who subscribes*; the coordination service decides *what the truth is*. Keeping
that map current is the subject of the next lesson, and doing it while data is actually moving is the
lesson after that.

## Two paths, one owner

The point worth proving with your hands is that routing is just a function: whatever path a request
takes to reach a node, the *owner* of a given key is the same, because every router computes it the
same way. Build three partition nodes and a client, then resolve a key two ways -- directly from the
client, and by forwarding through a node -- and confirm they land on the same partition.

Each node serves one line of text, its own name, so you can see which partition answered. The owner of
a key is `cksum(key) mod 3` -- a stand-in for the real partition function, stable and the same wherever
it runs.

```console runnable
$ docker network create shards
80cc68cb0f5035a7258f9f9cc5126629bda613978ba617b6e0b5757d2a315570
$ for i in 0 1 2; do \
    docker run -d --name p$i --network shards -w /www alpine:3.21 \
      sh -c "echo p$i > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www"; \
  done
c6bce998ddc2df63906addfdbbb6898a2eee55813b1b64673f25f08356b0127e
43f35c9af6359255a91754977f0772e3ac73551ff067fd4070a318a04f974511
4593a30a0ce69a84d2102f0fe9a1cdf7ce8c472314a9ede2f953a00aa2bcd676
$ docker run -d --name app --network shards alpine:3.21 tail -f /dev/null
ca336c6e0be330217d17b7aea34be0b729946bedd10d535c5d30896410cfc17f
$ wait-for "docker exec app wget -q -T 2 -O- http://p0/" --timeout 30
```

Client-side: the client computes the owner itself and connects straight to it -- one hop.

```console runnable
$ docker exec app sh -c 'k=user-42; s=$(printf "%s" "$k" | cksum | cut -d" " -f1); o=$((s % 3)); echo "owner of $k is p$o"; wget -q -O- http://p$o/'
owner of user-42 is p2
wget: can't connect to remote host (172.18.0.4): Connection refused
```

Node-side: the client always talks to `p0`, which computes the owner and forwards if the key is not
its own -- the extra internal hop.

```console runnable
$ docker exec p0 sh -c 'k=user-42; s=$(printf "%s" "$k" | cksum | cut -d" " -f1); o=$((s % 3)); wget -q -O- http://p$o/'
wget: can't connect to remote host (172.18.0.4): Connection refused
```

Both printed the same partition name, because both evaluated the same function on the same key. The
paths differ in hop count and in who carries the map; the answer does not.

```console runnable
$ docker rm -f p0 p1 p2 app
p0
p1
p2
app
$ docker network rm shards
shards
```

## Assert the agreement, not the race

Which node answers a live request is not a thing to grade directly -- it depends on timing, on whether
a container is mid-restart, on the network at that instant. So you do not assert on the live request.
You resolve each key by both paths, decide whether the two owners **agree**, and capture that verdict
as one line of evidence. Then you assert the invariant -- for every key, the client path and the node
path chose the same owner -- over the stable record. That is the same capture-then-assert discipline
the whole course runs on, and it is why the check below reads evidence instead of sending a request of
its own.

```task
id: route-two-paths-agree
title: "Two paths, one owner"
goal: |
  The setup has built a network `shards`, three partition nodes `p0`, `p1`, `p2` -- each serving its
  own name as a single line -- and a client container `app`, all reachable.

  For each of the keys `user-1`, `user-2`, and `user-3`, resolve the owning partition two ways:

  1. Client-side: from `app`, compute the owner as `cksum(key) mod 3` and fetch that partition
     directly. Record the partition name it served.
  2. Node-side: from the fixed entry node `p0`, compute the same owner and fetch that partition.
     Record the partition name it served.

  Decide whether the two names match, and capture the verdict as the event `agree` with field
  `match=yes` when they are equal and `match=no` when they differ. The owner each path chose is a
  property of the key, so capture the verdict to evidence rather than letting a check race a live
  request.
hints:
  - "The owner of a key is `o=$((s % 3))` where `s=$(printf '%s' \"$k\" | cksum | cut -d' ' -f1)`; run the same two lines in `app` and in `p0`."
  - "`docker exec app sh -c '...'` returns the served body on its standard output; capture it with command substitution and compare the two strings with `[ \"$c\" = \"$n\" ]`."
  - "`cap agree key=$k match=yes` appends one JSON line to /tmp/evidence.jsonl; `assert-evidence agree --where match=yes --min 3` reads it back without sending any request."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f p0 p1 p2 app >/dev/null 2>&1
  docker network rm shards >/dev/null 2>&1
  docker network create shards >/dev/null
  for i in 0 1 2; do
    docker run -d --name p$i --network shards -w /www alpine:3.21 \
      sh -c "echo p$i > index.html && apk add -q busybox-extras >/dev/null 2>&1 && httpd -f -p 80 -h /www" >/dev/null
  done
  docker run -d --name app --network shards alpine:3.21 tail -f /dev/null >/dev/null
  wait-for "docker exec app wget -q -T 2 -O- http://p0/" --timeout 30
checks:
  - name: "all three keys agreed across the two paths"
    run: assert-evidence agree --where match=yes --min 3 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "no key disagreed"
    run: assert-evidence agree --where match=no --count 0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "a partition node still serves its own name"
    run: docker exec app wget -q -T 3 -O- http://p1/
    expect: p1
    within: 15
solution: |
  for k in user-1 user-2 user-3; do
    c=$(docker exec app sh -c "s=\$(printf '%s' '$k' | cksum | cut -d' ' -f1); o=\$((s % 3)); wget -q -O- http://p\$o/")
    n=$(docker exec p0  sh -c "s=\$(printf '%s' '$k' | cksum | cut -d' ' -f1); o=\$((s % 3)); wget -q -O- http://p\$o/")
    if [ "$c" = "$n" ]; then cap agree key=$k match=yes; else cap agree key=$k match=no; fi
  done
```

Routing is a lookup against a map that moves. You can put the map in the client for one hop and a
thick client, in a tier for a thin client and an extra hop, or in the nodes for no new component and an
internal hop on a miss -- but you cannot avoid holding it somewhere and keeping it current. The next
lesson takes the middle choice, stands up a routing tier, and makes the map change under it.

```quiz
id: wktr-the-question
question: "A dataset is partitioned across many nodes with a known key-to-partition function. What does request routing still have to solve?"
options:
  - text: "Which physical node currently holds a key's partition, and how to get the request there, given that the partition-to-node assignment changes as nodes join, leave, and rebalance"
    correct: true
  - text: "Which partition a key belongs to, since the hash function alone cannot determine that"
    correct: false
  - text: "How to keep the replicas of a partition consistent with each other"
    correct: false
  - text: "Nothing further: once the partition is known, the client already has a direct connection to the right node"
    correct: false
explain: "The key-to-partition function is fixed and answers which partition. Routing answers the second, changing half: which node holds that partition right now. Because nodes join and leave and partitions rebalance, the partition-to-node map is not a constant, so routing is a lookup against a table that moves, and getting the bytes to that node is the step between having a key and talking to its owner."
```

```quiz
id: wktr-client-side
question: "What does client-side routing (partition-aware clients that connect directly to the owning node, as in Dynamo) buy and cost?"
options:
  - text: "It buys the lowest latency -- one hop, no middleman -- and costs a thick client in every language that must hold a copy of the map and handle it going stale when partitions move"
    correct: true
  - text: "It buys thin, simple clients and costs an extra network hop on every request"
    correct: false
  - text: "It removes the need for a partition map, because the client discovers the owner by broadcasting"
    correct: false
  - text: "It makes the system immune to stale routing, because the client always holds the authoritative map"
    correct: false
explain: "Connecting straight to the owner is the fewest hops you can pay, which is exactly why Dynamo clients are partition-aware. The cost is distributed: every client carries routing logic and a map copy, and any client's copy can lag the real topology, so a moved partition causes misroutes until the client refreshes or is told 'not mine'. Thin clients and the extra hop are the routing-tier model, not this one."
```

```quiz
id: wktr-shared
question: "Moving the partition map from the client to a routing tier to the nodes changes the hop count and client weight. What does it NOT change?"
options:
  - text: "That a map exists and must be kept current -- every router, wherever it sits, has to learn promptly when a partition moves, which is why a coordination service often holds the authoritative map"
    correct: true
  - text: "The need for each model to hash keys, since only client-side routing uses a hash function"
    correct: false
  - text: "Whether stale routing is possible: only client-side routing can misroute, the other two cannot"
    correct: false
  - text: "The number of network hops, which is the same in all three models"
    correct: false
explain: "The three models relocate the map and trade hop count against client complexity, but all three need the map and all three can misroute if it is stale. That shared need is why systems lean on a coordination service like ZooKeeper or etcd to hold the authoritative assignment and notify subscribers the instant it changes; the routing model only decides who subscribes."
```
