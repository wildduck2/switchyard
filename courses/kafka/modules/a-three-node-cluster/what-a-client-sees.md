---
id: what-a-client-sees
title: What a client sees
summary: "A client knows a cluster only through metadata: the brokers, their advertised addresses, and the leader of every partition. It asks any broker in bootstrap.servers for that map, then talks to each leader directly. Read the map with kcat -L from each of the three brokers, produce through one broker into partitions the others lead, stop a broker and see why a bootstrap list names more than one, and see what advertised.listeners breaks when it is wrong."
minutes: 35
objectives:
  - Explain bootstrapping, the metadata request, and why a client then connects to every leader itself
  - Read brokers, leaders, replicas and ISRs from `kcat -L` on any broker, and match them to `kafka-topics.sh --describe`
  - Say why `bootstrap.servers` lists several brokers, and show a client starting while the first one is down
  - Say when a client refreshes its metadata (`NOT_LEADER_OR_FOLLOWER`, `metadata.max.age.ms`)
  - Explain what a wrong `advertised.listeners` does to a client that bootstrapped fine
sources:
  - title: "Producer configs: bootstrap.servers, metadata.max.age.ms, client.dns.lookup"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "Broker configs: advertised.listeners"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Design: the producer"
    url: https://kafka.apache.org/44/design/design/#the-producer
  - title: "kcat README"
    url: https://raw.githubusercontent.com/edenhill/kcat/master/README.md
resources:
  - title: "Kafka protocol guide: Metadata"
    url: https://kafka.apache.org/44/design/protocol/
    kind: spec
    note: The requests behind every client, including how a client finds the leader of a partition.
---

## A map and a phone book

A Kafka client never asks "the cluster" to store a record. It sends each record to the one broker that leads the record's partition. To know which broker that is, it needs a map: every broker's id and address, and every partition's leader. That map is **metadata**, and any broker can give it, because every broker follows the metadata log the controllers write.

The design page puts it in two sentences: "The producer sends data directly to the broker that is the leader for the partition without any intervening routing tier. To help the producer do this all Kafka nodes can answer a request for metadata about which servers are alive and where the leaders for the partitions of a topic are at any given time to allow the producer to appropriately direct its requests" ([design](https://kafka.apache.org/44/design/design/#the-producer)). Consumers do the same to find the leaders they fetch from.

So a client starts with **`bootstrap.servers`**, a short list of brokers it uses only to get in: "Clients use this list to bootstrap and discover the full set of Kafka brokers", and "This list does not need to contain the entire set of brokers" ([producer configs](https://kafka.apache.org/44/configuration/producer-configs/)). It connects to one of them, asks for metadata, and from then on connects to the addresses the metadata gives.

## The map, from three brokers

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic catalog --partitions 6 --replication-factor 3
Created topic catalog.

$ kcat -b localhost:9292 -L -t catalog
Metadata for catalog (from broker 2: localhost:9192/2):
 3 brokers:
  broker 1 at localhost:9092
  broker 2 at localhost:9192 (controller)
  broker 3 at localhost:9292
 1 topics:
  topic "catalog" with 6 partitions:
    partition 0, leader 1, replicas: 1,2,3, isrs: 1,2,3
    partition 1, leader 2, replicas: 2,3,1, isrs: 2,3,1
    partition 2, leader 3, replicas: 3,1,2, isrs: 3,1,2
    partition 3, leader 3, replicas: 3,2,1, isrs: 3,2,1
    partition 4, leader 2, replicas: 2,1,3, isrs: 2,1,3
    partition 5, leader 1, replicas: 1,3,2, isrs: 1,3,2
```

`-b localhost:9292` is kcat's bootstrap list, here only node 3. Yet the answer came from node 2 (`from broker 2: localhost:9192/2`): node 3 was only the way in, and once kcat knew the three brokers it sent its request to one of them. The answer describes the whole cluster: three brokers with their advertised addresses, and for each partition its leader, its replicas in order, and the replicas in sync. Each broker leads two of the six partitions: the controller spreads leaders by putting a different broker first in each replica list, and the first replica leads. `(controller)` is a random live broker the answering broker names for older clients, not necessarily the active controller.

Ask node 1 and node 2 the same question and compare. `grep partition` keeps only the partition lines:

```console runnable
$ for p in 9092 9192 9292; do kcat -b localhost:$p -L -t catalog | grep 'partition ' | md5sum; done
5cc8578e294bd80395bea2d6f7e2f6a6  -
5cc8578e294bd80395bea2d6f7e2f6a6  -
5cc8578e294bd80395bea2d6f7e2f6a6  -
```

`md5sum` prints a fingerprint of its input; three equal fingerprints mean three identical maps. Every broker applies the same metadata log, so they agree within milliseconds of each change. This is the client's view of what `kafka-topics.sh --describe` prints from the admin side:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9192 --describe --topic catalog | grep 'Partition: 0'
	Topic: catalog	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2,3	Elr: 	LastKnownElr: 
```

The same leader, replicas and ISR. `Elr` and `LastKnownElr` exist only on the admin side; clients have no use for them.

## Through one broker, to all of them

Produce six keyed records with a bootstrap list of node 3 only, then see where they landed:

```console runnable
$ printf 'k1:a\nk2:b\nk3:c\nk4:d\nk5:e\nk6:f\n' | kcat -b localhost:9292 -P -t catalog -K:

$ kafka-get-offsets.sh --bootstrap-server localhost:9292 --topic catalog
catalog:0:1
catalog:1:1
catalog:2:1
catalog:3:1
catalog:4:1
catalog:5:1
```

`-K:` makes kcat split each line at the first `:` into a key and a value, so the partitioner chooses a partition by key. The six keys happened to land on six different partitions, one record each, so the four partitions led by nodes 1 and 2 got one each, though the client was told only about node 3. It asked node 3 for metadata, then opened connections to nodes 1 and 2 and sent each batch straight to its leader. Node 3 never forwarded anything: a broker that receives a produce request for a partition it does not lead refuses it with `NOT_LEADER_OR_FOLLOWER`.

That makes the advertised address part of every client's path, not just the first contact.

## When a bootstrap broker is down

Stop node 1, the one at the port the course's single node had:

```console runnable
$ klab kill 1
node 1 stopped

$ timeout 15 kcat -b localhost:9092 -L -t catalog -m 5
%3|1794705343.335|FAIL|rdkafka#producer-1| [thrd:localhost:9092/bootstrap]: localhost:9092/bootstrap: Connect to ipv4#127.0.0.1:9092 failed: Connection refused (after 0ms in state CONNECT)
%3|1794705343.388|FAIL|rdkafka#producer-1| [thrd:localhost:9092/bootstrap]: localhost:9092/bootstrap: Connect to ipv4#127.0.0.1:9092 failed: Connection refused (after 0ms in state CONNECT, 1 identical error(s) suppressed)
% ERROR: Failed to acquire metadata: Local: Broker transport failure (Are the brokers reachable? Also try increasing the metadata timeout with -m <timeout>?)

$ kcat -b localhost:9092,localhost:9192 -L -t catalog 2>/dev/null
Metadata for catalog (from broker 2: localhost:9192/2):
 2 brokers:
  broker 2 at localhost:9192
  broker 3 at localhost:9292 (controller)
 1 topics:
  topic "catalog" with 6 partitions:
    partition 0, leader 2, replicas: 1,2,3, isrs: 2,3
    partition 1, leader 2, replicas: 2,3,1, isrs: 2,3
    partition 2, leader 3, replicas: 3,1,2, isrs: 3,2
    partition 3, leader 3, replicas: 3,2,1, isrs: 3,2
    partition 4, leader 2, replicas: 2,1,3, isrs: 2,3
    partition 5, leader 3, replicas: 1,3,2, isrs: 3,2
```

With only the dead broker in its list, kcat cannot get in at all. Each `%3|...|FAIL|` line is librdkafka's own log: level 3 (an error), the Unix time, the facility, the client and the message, here a refused connection to 9092; `1 identical error(s) suppressed` means it folded a repeat into the line. `-m 5` gave up on metadata after 5 seconds with no broker reachable, `Broker transport failure`, and `timeout 15` is a second stop in case it had not. With two brokers in the list, it tried the next one and carried on; `2>/dev/null` hides the lines librdkafka logs about the refused connection to 9092. The map has changed too: two brokers, node 1 missing from every ISR, and partitions 0 and 5, which node 1 led, now led by their next replicas, node 2 and node 3. `replicas` still lists node 1, because it is still assigned; the [[replication-and-isr]] module read those columns. `(controller)` has moved to node 3, another random pick.

So `bootstrap.servers` should name more than one broker, as the producer configs page says, "we recommend including more than one server to ensure resilience if any servers are down": two or three are enough, or one DNS name that resolves to several. With **`client.dns.lookup=use_all_dns_ips`**, the default, the client tries every address a name resolves to before giving up.

## When the map changes

A running client does not learn about the new leaders by magic. It keeps its metadata and refreshes it in two cases:

- **An error that says the map is stale.** A produce or fetch sent to a broker that is no longer the leader comes back with `NOT_LEADER_OR_FOLLOWER`, and a connection to a broker that died fails. The client asks for new metadata at once and retries against the new leader. The next lesson watches a producer do this.
- **Age.** **`metadata.max.age.ms`**, 300000 (5 minutes) by default, is "the period of time in milliseconds after which we force a refresh of metadata even if we haven't seen any partition leadership changes to proactively discover any new brokers or partitions" ([producer configs](https://kafka.apache.org/44/configuration/producer-configs/)). That is how a producer notices partitions added to a topic.

Bring node 1 back; it rejoins as a follower:

```console runnable
$ klab start 1
node 1 started

$ kcat -b localhost:9092 -L -t catalog | grep -c 'broker [123] at'
3
```

The `grep -c` counts the broker lines: three brokers in the map again.

## advertised.listeners, the usual culprit

The addresses in the map are not the addresses the client used to bootstrap. They are what each broker puts in **`advertised.listeners`**, the "listener addresses that the Kafka brokers will advertise to clients and other brokers", useful "where the actual listener configuration `listeners` does not represent the addresses that clients should use to connect". "If this is not set, the value for `listeners` will be used" ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)). In this lab every broker advertises `localhost:<port>`, which is right because every client runs on the same machine.

On a real network, picture brokers at 192.0.2.11, .12 and .13 that still advertise `localhost:9092`. A client on another machine sets `bootstrap.servers=192.0.2.11:9092`, connects, and gets a map that says broker 1 is at `localhost:9092`. It then tries to connect to its own machine, where no broker runs, and every send times out. The bootstrap worked; the advertised address did not. `kcat -L` from the client's machine shows it in one line, which is why it is the first thing to run when "the client connects but nothing works". The same goes for Docker and Kubernetes, where the address inside a container is not the one outside, and a broker needs one listener per network, each advertising the address that network can reach.

## Reading from a follower

By default consumers fetch from the leader too. Since Kafka 2.4 a consumer can fetch from a nearer follower: the brokers set `broker.rack` and `replica.selector.class` to the rack-aware selector, and the consumer sets `client.rack` to its own rack or zone. In a cloud cluster that keeps reads inside one zone and avoids cross-zone traffic costs; a follower only serves records below the high watermark, so the consumer sees the same records it would from the leader, a little later. [[reassignment-and-scaling]] covers racks.

```mistakes
- **One broker in `bootstrap.servers`.** If it is down when the client starts, the client cannot start, even though the cluster is fine.
- **Believing the bootstrap broker proxies the traffic.** Clients connect to every leader they need, so every broker's advertised address must be reachable from every client.
- **Advertising `localhost` or a container's internal address to clients elsewhere.** Bootstrap succeeds, then every send to a leader fails.
- **Expecting a client to notice new partitions at once.** It sees them at its next metadata refresh, within `metadata.max.age.ms`.
```

## Practice

```quiz
id: cl-bootstrap
question: A producer's bootstrap.servers is localhost:9292. Which brokers can it send records to?
options:
  - Only localhost:9292
  - text: Every broker that leads a partition it writes to, at the address that broker advertises
    correct: true
  - Only the controller
  - Whichever broker the bootstrap broker forwards to
explain: The bootstrap list is only for the first metadata request.
```

```quiz
id: cl-any
question: Which brokers can answer a client's metadata request?
options:
  - Only the active controller
  - Only the leader of __consumer_offsets
  - text: Any broker, since every broker follows the metadata log
    correct: true
  - Only brokers in the bootstrap list
explain: That is why kcat -L gave the same map from all three.
```

```quiz
id: cl-advertised
question: A remote client bootstraps from 192.0.2.11:9092 but every send times out. kcat -L from its machine shows "broker 1 at localhost:9092". What is wrong?
options:
  - The client's bootstrap list is too short
  - text: The brokers advertise localhost, which the client resolves to its own machine
    correct: true
  - The topic has no leader
  - metadata.max.age.ms is too long
explain: Fix advertised.listeners so it names an address the client can reach.
```

```quiz
id: cl-refresh
question: A partition's leader moves. When does a producer that was sending to it find out?
options:
  - Only after metadata.max.age.ms
  - text: At once, when the old leader answers NOT_LEADER_OR_FOLLOWER or the connection fails, which makes it refresh its metadata
    correct: true
  - Never; it must be restarted
  - When the bootstrap broker tells it
explain: The age-based refresh is for changes no error reveals, such as new partitions.
```

```task
id: cl-leaders
title: Write down the map
goal: |
  The topic `inventory` has 6 partitions on the cluster. Using `kcat -L`, write one line per partition to `~/lab/client/leaders.txt`: the partition number, a space, and the id of the broker that leads it, in partition order (`0 2`, `1 3`, and so on).
setup: |
  @include shared/cluster.sh
  cluster_up
  labdir client
  rm -f /home/learner/lab/client/leaders.txt
  ctopic inventory --partitions 6 --replication-factor 3
folder: /home/learner/lab/client
hints:
  - "`kcat -b localhost:9092 -L -t inventory` prints lines like `partition 0, leader 2, replicas: ...`."
  - "`awk '/partition [0-9]+,/ {print $2, $4}'` prints `0, 2,`; `tr -d ,` removes the commas."
checks:
  - name: leaders.txt matches the cluster's metadata
    run: |
      t=$(mktemp)
      kcat -b localhost:9092,localhost:9192,localhost:9292 -L -t inventory 2>/dev/null | awk '/partition [0-9]+,/ {print $2, $4}' | tr -d , > $t
      [ -s $t ] && cmp -s $t /home/learner/lab/client/leaders.txt && echo same
      rm -f $t
    expect: same
solution: |
  kcat -b localhost:9092 -L -t inventory | awk '/partition [0-9]+,/ {print $2, $4}' | tr -d , > ~/lab/client/leaders.txt
  cat ~/lab/client/leaders.txt
```

```task
id: cl-down
title: A client that starts with a broker down
goal: |
  Node 1 (localhost:9092) is down. Write a client config `~/lab/client/client.properties` whose `bootstrap.servers` lists all three brokers, node 1 first, and use it with `kcat -F` to write five records, `a` to `e`, to the topic `notes`. Leave node 1 stopped.
setup: |
  @include shared/cluster.sh
  cluster_up
  labdir client
  rm -f /home/learner/lab/client/client.properties
  ctopic notes --partitions 3 --replication-factor 3
  klab kill 1 >/dev/null
folder: /home/learner/lab/client
hints:
  - "The file is one line: `bootstrap.servers=localhost:9092,localhost:9192,localhost:9292`."
  - "`printf 'a\\nb\\nc\\nd\\ne\\n' | kcat -F ~/lab/client/client.properties -P -t notes`"
checks:
  - name: the config lists the three brokers, node 1 first
    run: grep -x 'bootstrap.servers=localhost:9092,localhost:9192,localhost:9292' /home/learner/lab/client/client.properties
    expect: bootstrap.servers=localhost:9092,localhost:9192,localhost:9292
  - name: node 1 is still stopped
    run: klab status | grep -c '^cluster node 1:'
    expect: "0"
  - name: notes holds five records
    run: |
      kafka-get-offsets.sh --bootstrap-server localhost:9192,localhost:9292 --topic notes 2>/dev/null | awk -F: '{s += $3} END {print s}'
    expect: "5"
    within: 30
solution: |
  echo 'bootstrap.servers=localhost:9092,localhost:9192,localhost:9292' > ~/lab/client/client.properties
  printf 'a\nb\nc\nd\ne\n' | kcat -F ~/lab/client/client.properties -P -t notes
```

## Back to one node

```console runnable
$ klab stop
stopped
```

The three nodes and their data are gone, and the course's node is back on localhost:9092.
