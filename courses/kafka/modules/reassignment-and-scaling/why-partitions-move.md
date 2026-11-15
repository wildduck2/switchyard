---
id: why-partitions-move
title: Why partitions move
summary: "A partition stays on the brokers it was created on until someone moves it. A new broker gets no data, a broker you want to retire keeps its data, and a hot or full broker stays hot or full. On the three-node cluster, put topics on nodes 1 and 2 only, see node 3 hold nothing, see new topics use it while old ones do not, and learn how a real new broker joins a KRaft cluster."
minutes: 30
objectives:
  - Name the reasons to move partitions (a new broker, a broker to retire, a hot broker, a full disk, a new replication factor or rack layout)
  - Say why a new broker gets no existing partitions, quoting the operations guide
  - Count replicas and leaders per broker with `kafka-topics.sh --describe` and awk, and read per-broker sizes with `kafka-log-dirs.sh`
  - Write the configuration of a broker-only node that joins an existing KRaft cluster, and format its storage with the cluster's ID
sources:
  - title: "Basic Kafka operations: expanding your cluster"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Operations: KRaft"
    url: https://kafka.apache.org/44/operations/kraft/
  - title: "Broker configs: process.roles, node.id, controller.quorum.bootstrap.servers, log.dirs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
resources:
  - title: "kafka-log-dirs.sh source (4.4)"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/LogDirsCommand.java
    kind: reference
    note: The options and the JSON the tool prints, field by field.
---

## Partitions do not move by themselves

[[replication-and-isr]] placed replicas with `--replica-assignment` and watched leadership move when a broker stopped. Leadership moves on its own; replicas do not. Once the controller has put a partition's replicas on some brokers, they stay on exactly those brokers until an operator changes the list.

The operations guide says it of a new broker: "new servers will not automatically be assigned any data partitions, so unless partitions are moved to them they won't be doing any work until new topics are created" ([basic operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)). The cluster gets bigger, and nothing it already stores moves.

That is a choice, not a missing feature. Moving a partition means copying all of it, every retained byte, over the network to another broker. A partition with a week of retention may hold hundreds of gigabytes. Kafka leaves the decision of what to move, and when, to you or to a tool you run (the last lesson).

## When you move partitions

- **A new broker.** You added capacity. Until partitions move onto it, it serves only topics created after it joined.
- **A broker to retire.** Hardware is old, a machine is being replaced, or the cluster is shrinking. Its replicas must move to other brokers before it stops for good, or every partition on it loses a copy.
- **A hot broker.** One broker leads more partitions, or busier ones, than the others. It takes more of the produce and fetch traffic, its CPU and network run hotter, and its clients see higher latency. Moving leadership helps for a while; moving replicas fixes it.
- **A full disk.** Partitions of different topics grow at different rates. One broker's disk fills while the others have room. A full log directory goes offline, and the broker stops serving every partition in it.
- **A new replication factor.** `kafka-topics.sh --alter` can add partitions but cannot change the replication factor. Adding or removing replicas is a reassignment (the next lesson).
- **A new rack layout.** After you set `broker.rack` on brokers, existing topics keep their old placement, which may put two copies in one rack (lesson five).

Each of these is the same operation: give a partition a new replica list. The tool is `kafka-reassign-partitions.sh`, the subject of the next two lessons. This lesson sets up the situation it fixes.

## Node 3 as the new broker

The lab's memory fits three Kafka nodes, not four. So this module treats node 3 as the broker that has just joined: the topics are put on nodes 1 and 2 only, as they would be on a cluster that had two brokers, and node 3 starts empty. Start the cluster:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)
```

Three combined nodes, each a broker and a KRaft controller, ids 1, 2 and 3, client ports 9092, 9192 and 9292. All three are controllers, so stop at most one at a time, and run nothing else beside them. The last section of the lesson stops them.

Create two topics with `--replica-assignment`, which names the brokers of each partition: partitions separated by commas, replicas by colons, the first replica of each the preferred leader. Only 1 and 2 appear:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --replica-assignment 1:2,2:1,1:2
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments --replica-assignment 2:1,1:2
Created topic payments.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders,payments
Topic: orders	TopicId: dHT5CRmKSaeiXtPqFWD61g	PartitionCount: 3	ReplicationFactor: 2	Configs: min.insync.replicas=1
	Topic: orders	Partition: 0	Leader: 1	Replicas: 1,2	Isr: 1,2	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 1	Leader: 2	Replicas: 2,1	Isr: 2,1	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 2	Leader: 1	Replicas: 1,2	Isr: 1,2	Elr: 	LastKnownElr: 
Topic: payments	TopicId: Q6WxdKKZSLCGiLbOhb07pQ	PartitionCount: 2	ReplicationFactor: 2	Configs: min.insync.replicas=1
	Topic: payments	Partition: 0	Leader: 2	Replicas: 2,1	Isr: 2,1	Elr: 	LastKnownElr: 
	Topic: payments	Partition: 1	Leader: 1	Replicas: 1,2	Isr: 1,2	Elr: 	LastKnownElr: 
```

Five partitions, ten replicas, all on nodes 1 and 2. `--topic orders,payments` describes both topics at once. `Configs: min.insync.replicas=1` on each topic's first line is the cluster-wide value Kafka keeps while eligible leader replicas are on ([[replication-and-isr]]); the topics set nothing themselves. Each partition line is the topic, the partition number, the current `Leader`, the `Replicas` list in its fixed order, the in-sync replicas `Isr`, and the eligible leader replicas `Elr` and `LastKnownElr`, empty while every replica is in sync ([[replication-and-isr]]). The leaders are the first replicas, so node 1 leads three partitions and node 2 two.

Write some records, so the replicas hold data to move later:

```console runnable
$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic orders --num-records 3000 --record-size 200 --throughput -1 --command-property acks=all | tail -1
3000 records sent, 5747.126437 records/sec (1.10 MB/sec), 244.64 ms avg latency, 399.00 ms max latency, 255 ms 50th, 280 ms 95th, 286 ms 99th, 286 ms 99.9th.
```

`kafka-producer-perf-test.sh` sends `--num-records` records of `--record-size` bytes each, as fast as it can (`--throughput -1`), with the producer setting `acks=all` passed by `--command-property`. `tail -1` keeps the summary: records sent, the rate, and latency percentiles; the numbers differ on every run. 3,000 records of 200 bytes is about 600 KB, spread over the three `orders` partitions by the default partitioner.

## Counting per broker

Who holds what? Every partition line lists its replicas in the eighth field, so awk can count them per broker:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal | awk '/Partition:/ {print $8}' | tr , '\n' | sort | uniq -c
      5 1
      5 2

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal | awk '/Partition:/ {print $6}' | sort | uniq -c
      3 1
      2 2
```

The first pipeline takes each partition's `Replicas` field (`$8`, the value after `Replicas:`), splits the comma list onto lines with `tr`, and counts each broker id: nodes 1 and 2 hold five replicas each, node 3 none. The second takes the `Leader` field (`$6`): node 1 leads three partitions, node 2 two, node 3 none. `--exclude-internal` leaves out internal topics such as `__consumer_offsets`, which a consumer group would create. These two numbers, replicas and leaders per broker, are the first thing to look at when a cluster feels unbalanced.

Counts are not bytes. A broker with few partitions of a busy topic can hold more than one with many idle ones. `kafka-log-dirs.sh` asks each broker what its log directories hold:

```console runnable
$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --broker-list 3 --topic-list orders,payments
Querying brokers for log directories information
Received log directory information from brokers 3
{"brokers":[{"broker":3,"logDirs":[{"partitions":[],"error":null,"logDir":"/var/lib/klab/n3/data"}]}],"version":1}

$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --broker-list 1 --topic-list orders
Querying brokers for log directories information
Received log directory information from brokers 1
{"brokers":[{"broker":1,"logDirs":[{"partitions":[{"partition":"orders-0","size":196524,"offsetLag":0,"isFuture":false},{"partition":"orders-1","size":163770,"offsetLag":0,"isFuture":false},{"partition":"orders-2","size":269617,"offsetLag":0,"isFuture":false}],"error":null,"logDir":"/var/lib/klab/n1/data"}]}],"version":1}
```

The tool prints two progress lines, then one line of JSON, built from hash maps, so its keys come out in no particular order (`partitions` before `logDir` here):

- **`--describe`**, the one action; **`--broker-list`** limits the answer to those brokers (all brokers without it); **`--topic-list`** limits the partitions to those topics.
- **`brokers`**: one entry per broker, with its id and its **`logDirs`**.
- Each log directory has its path in **`logDir`**, an **`error`** (`null` while the directory is healthy, the exception's class name when it is offline), and its **`partitions`**.
- Each partition replica has its name, **`size`** in bytes on disk, **`offsetLag`** and **`isFuture`**. `isFuture` is true for a copy being built by a move between directories (lesson four), and only for such a copy does `offsetLag` mean something: how many offsets it is behind the current replica. For an ordinary replica the broker reports its high watermark minus its log end, never below 0, so it is always 0, even on a follower that is far behind.

Node 3's directory holds nothing of either topic. Node 1, which has a replica of every `orders` partition, holds about 630 KB of it, and not a third in each: the perf test's records have no key, so the producer sends them to one partition a batch at a time, and the batches do not come out even. The JSON is one long line; pipe it to `python3 -m json.tool` or `jq` on a machine that has them to read it indented.

## New topics do use node 3

The controller places a new topic over all the registered, unfenced brokers. Without `--replica-assignment`, it spreads the replicas round-robin from a random start:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic fresh --partitions 3 --replication-factor 2
Created topic fresh.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic fresh | grep Partition:
	Topic: fresh	Partition: 0	Leader: 3	Replicas: 3,1	Isr: 3,1	Elr: 	LastKnownElr: 
	Topic: fresh	Partition: 1	Leader: 1	Replicas: 1,2	Isr: 1,2	Elr: 	LastKnownElr: 
	Topic: fresh	Partition: 2	Leader: 2	Replicas: 2,3	Isr: 2,3	Elr: 	LastKnownElr: 
```

Node 3 got two replicas and one leader of `fresh`, as many as each other node. The start is random, so your lists may differ, but each node gets two replicas and one leader. That is the operations guide's "until new topics are created": the new broker takes its share of new work at once, and none of the old. On a cluster whose traffic is mostly old topics, it sits nearly idle.

## How a real broker joins

On a real cluster the new broker is a new machine with a new `node.id`. Kafka 4 runs in KRaft mode only, and in a cluster of any size the controllers usually run on their own nodes, so the new node is a broker and nothing else. Its `server.properties` holds, at least:

```properties
process.roles=broker
node.id=4
controller.quorum.bootstrap.servers=controller1.example.com:9093,controller2.example.com:9093,controller3.example.com:9093
controller.listener.names=CONTROLLER
listeners=PLAINTEXT://:9092
advertised.listeners=PLAINTEXT://broker4.example.com:9092
listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT
inter.broker.listener.name=PLAINTEXT
log.dirs=/var/lib/kafka/data
broker.rack=zone-b
```

- **`process.roles=broker`**: this process is a broker only. The lab's nodes say `broker,controller`, combined.
- **`node.id=4`**: unique in the cluster, brokers and controllers together. `broker.id` is the old name, deprecated in 4.4 (KIP-1232) and to be removed in 5.0.
- **`controller.quorum.bootstrap.servers`**: where to find the controllers. The KRaft guide: "Every broker and controller must set the `controller.quorum.bootstrap.servers` property" ([KRaft](https://kafka.apache.org/44/operations/kraft/)). The lab's static quorum uses the older `controller.quorum.voters` instead ([[kraft-and-the-controller]]); either works for a broker.
- **`controller.listener.names`**: the listener name the controllers use, so the broker knows which security protocol to speak to them, even though it opens no controller listener itself.
- **`listeners`** and **`advertised.listeners`**: where it listens, and the address it gives clients and other brokers.
- **`log.dirs`**: its data directories.
- **`broker.rack`**: its rack or zone, if the cluster uses racks (lesson five).

Before the first start, its storage is formatted with the cluster's ID, so it cannot join the wrong cluster by mistake:

```sh
kafka-cluster.sh cluster-id --bootstrap-server broker1.example.com:9092
kafka-storage.sh format --cluster-id <CLUSTER_ID> --config /etc/kafka/server.properties
kafka-server-start.sh -daemon /etc/kafka/server.properties
```

`kafka-cluster.sh cluster-id` prints the ID of the running cluster. `kafka-storage.sh format` writes `meta.properties` into each log directory with that cluster ID, the node ID and a new directory ID; a broker needs no other flags (the `--standalone`, `--initial-controllers` and `--no-initial-controllers` flags are for controllers). Format with the same Kafka version as the broker runs, or an older one. 4.4 changed what format writes (KIP-1170 moved the starting metadata into the controllers' first snapshot), and its help warns that formatted directories are not forward-compatible: "the broker version must be greater than or equal to the kafka-storage tool that formatted the directory". Then the broker starts, registers with the controller, catches up on the metadata log, and is **unfenced**: ready to serve. It now appears in the cluster's broker list, takes a share of new topics, and holds nothing else.

The lab's nodes show the same view a new broker would get. Read the cluster ID and the registered brokers:

```console runnable
$ kafka-cluster.sh cluster-id --bootstrap-server localhost:9092
Cluster ID: 1uQwItjKQLqeu4UZge4P2w

$ kafka-cluster.sh list-endpoints --bootstrap-server localhost:9092
ID         HOST      PORT       RACK       STATE      ENDPOINT_TYPE  
1          localhost 9092       null       unfenced   broker         
2          localhost 9192       null       unfenced   broker         
3          localhost 9292       null       unfenced   broker         
```

`klab cluster` formats its nodes with a random cluster ID each time, so yours differs from this one and from the single node's. `list-endpoints` lists every broker the cluster knows: its node id, advertised host and port, `RACK` (`null`, none set), `STATE`, and `ENDPOINT_TYPE`, `broker` because the tool asked a broker (with `--bootstrap-controller` it lists the controllers instead). Node 3 is registered and unfenced like the others. Registered is all a broker needs to receive new partitions; to receive old ones, it needs a reassignment.

```mistakes
- **Expecting a new broker to fill up.** It gets new topics' replicas only. Existing partitions stay where they are until you reassign them.
- **Reusing a node ID.** Two nodes with one `node.id` fight over one registration. A new broker gets an ID no broker or controller has used.
- **Formatting a new broker with `random-uuid`.** A new cluster ID means a different cluster; the controllers refuse it. Format with the running cluster's ID.
- **Judging balance by partition counts only.** Count leaders too, and read sizes with `kafka-log-dirs.sh`: one busy partition can outweigh ten idle ones.
- **Using `kafka-topics.sh --alter` to change the replication factor.** It only adds partitions. Replicas change with a reassignment.
```

## Practice

```quiz
id: wm-new-broker
question: A broker joins a cluster that has 200 partitions. What does it hold an hour later, if nobody acts?
options:
  - About a fair share of the 200, copied in the background
  - text: Only replicas of topics created after it joined
    correct: true
  - Followers of every partition, but no leaders
  - Nothing at all, until it is restarted
explain: Kafka never moves existing partitions by itself; new topics are placed over all registered brokers.
```

```quiz
id: wm-why-not-auto
question: Why does Kafka leave moving partitions to the operator?
options:
  - Moves are not possible while a partition takes writes
  - text: A move copies the whole partition over the network, which can be very large and compete with clients
    correct: true
  - The controller does not know which brokers exist
  - Moving a partition always changes its leader epoch, which clients cannot handle
explain: The next lessons throttle exactly that copy.
```

```quiz
id: wm-reasons
question: Which of these call for moving replicas, not just leaders? Choose all that apply.
options:
  - text: Retiring a broker
    correct: true
  - text: One broker's disk is nearly full
    correct: true
  - text: Raising a topic's replication factor from 2 to 3
    correct: true
  - A broker restarted and now leads nothing
explain: A restarted broker still holds its replicas; a preferred leader election gives it its leaders back.
```

```quiz
id: wm-log-dirs
question: "In `kafka-log-dirs.sh` output, what does `\"isFuture\": true` on a partition mean?"
options:
  - The replica is ahead of the leader
  - text: It is a copy being built by a move between log directories on that broker
    correct: true
  - The partition was created with a future timestamp
  - The replica is scheduled for deletion
explain: When the copy catches up, it replaces the current one.
```

```quiz
id: wm-join
question: Which settings does a broker-only node need to join an existing KRaft cluster? Choose all that apply.
options:
  - text: "`process.roles=broker` and a `node.id` no other node uses"
    correct: true
  - text: "`controller.quorum.bootstrap.servers` and `controller.listener.names`"
    correct: true
  - "`--initial-controllers` when its storage is formatted"
  - "A `zookeeper.connect` string"
explain: Formatting flags for the quorum apply to controllers only, and Kafka 4 has no ZooKeeper.
```

```command
id: wm-cmd-log-dirs
question: "Ask broker 3 of the cluster at localhost:9092 what its log directories hold of the topic `orders`."
accept:
  - kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --broker-list 3 --topic-list orders
pattern: '^kafka-log-dirs\.sh (?=.*--bootstrap-server localhost:9092)(?=.*--describe)(?=.*--broker-list 3)(?=.*--topic-list orders)(?:--bootstrap-server localhost:9092|--describe|--broker-list 3|--topic-list orders| )+$'
placeholder: kafka-log-dirs.sh …
```

```task
id: wm-two-brokers
title: A topic that ignores node 3
goal: |
  On the three-node cluster, create the topic `ledger` with four partitions and two replicas each, all on nodes 1 and 2, with the leaders alternating: partitions 0 and 2 preferring node 1, partitions 1 and 3 preferring node 2. Start the cluster with `klab cluster` if it is not running.
setup: |
  @include shared/cluster.sh
  cluster_up
  kafka-topics.sh --bootstrap-server $B3 --delete --if-exists --topic ledger >/dev/null 2>&1 || true
hints:
  - "`--replica-assignment` lists the partitions in order, separated by commas; each partition's brokers are separated by colons, preferred leader first."
  - "`--replica-assignment 1:2,2:1,1:2,2:1`"
checks:
  - name: ledger has the four replica lists
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic ledger 2>/dev/null | awk '/Partition:/ {print $4, $8}'
    expect: |
      0 1,2
      1 2,1
      2 1,2
      3 2,1
    within: 20
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic ledger --replica-assignment 1:2,2:1,1:2,2:1
```

```task
id: wm-broker4
title: Write the new broker's configuration
goal: |
  Write, without starting it, the configuration a fourth node would need to join this lab's cluster as a broker only: `~/lab/scale/broker4.properties` with `process.roles=broker`, `node.id=4`, `controller.quorum.bootstrap.servers=localhost:9093,localhost:9193,localhost:9293`, `controller.listener.names=CONTROLLER`, `listeners=PLAINTEXT://localhost:9392` and `log.dirs=/var/lib/klab/n4/data`, one setting per line.
setup: |
  mkdir -p /home/learner/lab/scale
  rm -f /home/learner/lab/scale/broker4.properties
folder: /home/learner/lab/scale
hints:
  - "`printf '%s\\n' 'line one' 'line two' > file` writes each argument on its own line."
  - "Six arguments to printf, each a `name=value`."
checks:
  - name: the file has the six settings
    run: |
      f=/home/learner/lab/scale/broker4.properties
      for l in process.roles=broker node.id=4 controller.quorum.bootstrap.servers=localhost:9093,localhost:9193,localhost:9293 controller.listener.names=CONTROLLER listeners=PLAINTEXT://localhost:9392 log.dirs=/var/lib/klab/n4/data; do
        grep -qx "$l" "$f" 2>/dev/null && echo ok || echo "missing $l"
      done | sort -u
    expect: ok
  - name: it is a broker, not a controller
    run: grep -c '^process.roles=.*controller' /home/learner/lab/scale/broker4.properties 2>/dev/null || true
    expect: "0"
solution: |
  printf '%s\n' process.roles=broker node.id=4 controller.quorum.bootstrap.servers=localhost:9093,localhost:9193,localhost:9293 controller.listener.names=CONTROLLER listeners=PLAINTEXT://localhost:9392 log.dirs=/var/lib/klab/n4/data > ~/lab/scale/broker4.properties
```

## Back to one node

```console runnable
$ klab stop
stopped
```

`klab stop` stops the three nodes, deletes their data and starts the single node again. The topics went with the cluster, which is why every lesson in this module starts it anew.
