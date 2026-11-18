---
id: leaders-and-racks
title: Leaders and racks after a move
summary: "A reassignment sets a new preferred leader but rarely moves leadership itself, so leaders pile up where they were. Watch it happen, fix it with kafka-leader-election.sh for one partition or all, and see what auto.leader.rebalance.enable does on its own. Then give the brokers racks with a rolling restart, read them with kafka-cluster.sh list-endpoints, watch the controller spread new topics over racks and pile replicas onto the smaller rack, and learn how consumers read from a replica in their own zone (KIP-392)."
minutes: 40
objectives:
  - Say when a reassignment moves leadership and when it leaves it, and find partitions not led by their preferred replica
  - Run `kafka-leader-election.sh --election-type preferred` for one partition, a JSON list, or all partitions, and read its replies
  - Read `auto.leader.rebalance.enable` and `leader.imbalance.check.interval.seconds`, and say what the controller does with them
  - Set `broker.rack` with a rolling restart, read the racks with `kafka-cluster.sh list-endpoints`, and predict rack-aware placement, uneven racks included
  - Explain `--disable-rack-aware`, and why an explicit `--replica-assignment` can break the rack rule
  - Configure follower fetching with `replica.selector.class` and `client.rack`, and say what it saves and costs
sources:
  - title: "Basic Kafka operations: balancing leadership, balancing replicas across racks"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Broker configs: broker.rack, replica.selector.class, auto.leader.rebalance.enable, leader.imbalance.check.interval.seconds"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "StripedReplicaPlacer, the controller's replica placement (4.4 source)"
    url: https://github.com/apache/kafka/blob/4.4/metadata/src/main/java/org/apache/kafka/metadata/placement/StripedReplicaPlacer.java
  - title: "KIP-392: Allow consumers to fetch from closest replica"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-392%3A+Allow+consumers+to+fetch+from+closest+replica
resources:
  - title: "KIP-881: Rack-aware partition assignment for Kafka consumers"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-881%3A+Rack-aware+Partition+Assignment+for+Kafka+Consumers
    kind: spec
    note: How consumer group assignors use client.rack to give consumers partitions with a replica in their rack.
---

## A move sets the preferred leader, not the leader

The first replica in a partition's list is its **preferred leader**, and Kafka tries to keep leadership there so that leaders stay spread over the brokers ([[replication-and-isr]]). A reassignment writes a new list, and with it, often, a new preferred leader. It does not elect it. The controller changes the leader during a reassignment only when it must: when the current leader is one of the replicas being removed.

Start the cluster with `orders` on nodes 1 and 2:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --replica-assignment 1:2,2:1,1:2
Created topic orders.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic orders --num-records 3000 --record-size 200 --throughput -1 --command-property acks=all | tail -1
3000 records sent, 4366.812227 records/sec (0.83 MB/sec), 326.46 ms avg latency, 491.00 ms max latency, 326 ms 50th, 416 ms 95th, 418 ms 99th, 418 ms 99.9th.

$ mkdir -p ~/lab/leaders && cd ~/lab/leaders
```

Two moves: `orders-2` from `[1,2]` to `[3,1]`, which keeps its leader 1 as a replica, and `orders-0` from `[1,2]` to `[2,3]`, which removes its leader:

```console runnable
$ printf '%s\n' '{"version":1,"partitions":[{"topic":"orders","partition":0,"replicas":[2,3]},{"topic":"orders","partition":2,"replicas":[3,1]}]}' > move.json

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --execute | tail -1
Successfully started partition reassignments for orders-0,orders-2

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --verify | head -3
Status of partition reassignment:
Reassignment of partition orders-0 is completed.
Reassignment of partition orders-2 is completed.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders | grep Partition:
	Topic: orders	Partition: 0	Leader: 2	Replicas: 2,3	Isr: 2,3	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 1	Leader: 2	Replicas: 2,1	Isr: 2,1	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 2	Leader: 1	Replicas: 3,1	Isr: 1,3	Elr: 	LastKnownElr: 
```

`head -3` keeps the status lines; if yours says `is still in progress`, run it again. Then:

- **`orders-0`**: its leader, node 1, was removed, so the controller had to elect one from the target replicas in the ISR. It took the first of them, node 2, which is also the new preferred leader.
- **`orders-2`**: its leader, node 1, is still a replica, so it still leads, although node 3 is now first in the list.

The replicas are balanced, two per broker. The leaders are not: node 2 leads two partitions, node 1 one, node 3, the broker the move was for, none. Every produce request for `orders` goes to nodes 1 and 2.

## Preferred leader elections

[[a-three-node-cluster]] ran preferred elections after a broker restart; after a move they do the same job. `kafka-leader-election.sh` asks the controller to make the preferred replica lead, if it is in the ISR. One partition at a time, with `--topic` and `--partition`:

```console runnable
$ kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --topic orders --partition 2
Successfully completed leader election (PREFERRED) for partitions orders-2
```

For a list of partitions, such as the ones a plan moved, `--path-to-json-file` takes `{"partitions":[{"topic":...,"partition":...}]}`. It may not be combined with `--topic` or `--all-topic-partitions`:

```console runnable
$ printf '%s\n' '{"partitions":[{"topic":"orders","partition":0},{"topic":"orders","partition":2}]}' > elect.json

$ kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --path-to-json-file elect.json
Valid replica already elected for partitions orders-0, orders-2
```

**Valid replica already elected** means those partitions are led by their preferred replica already: `orders-2` since the election above, `orders-0` since the move. A preferred election "is only performed if the current leader is not the preferred leader", says the tool's help, and it never loses data, because it only picks a replica in the ISR. `--all-topic-partitions` does every partition in the cluster:

```console runnable
$ kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --all-topic-partitions

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders | awk '/Partition:/ {print $6}' | sort | uniq -c
      2 2
      1 3
```

The election printed nothing. Asked for every partition, the controller leaves out of its answer the ones whose preferred replica leads already, and here all of them do, so there was nothing to report.

The count shows the catch: node 2 leads two partitions, node 3 one, node 1 none. Every partition is led by its preferred replica, so leadership now follows the plan, and the plan made node 2 first in two lists, `orders-0` `[2,3]` and the untouched `orders-1` `[2,1]`. A preferred election spreads leaders only as evenly as the first replicas are spread. Choose the first replica of each partition when you write the plan: `orders-0` as `[3,2]` and `orders-2` as `[1,3]` would have moved the same two copies and given each broker one leader. Then run a preferred election for the moved partitions after the reassignment, so the leaders follow the plan.

## The controller's own election

You do not always have to. The operations guide: "By default the Kafka cluster will try to restore leadership to the preferred replicas", with `auto.leader.rebalance.enable=true`, the default ([basic operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)). Read the two settings on a node:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type brokers --entity-name 1 --all | grep -E ' (auto\.leader\.rebalance\.enable|leader\.imbalance\.check\.interval\.seconds)='
  auto.leader.rebalance.enable=true sensitive=false synonyms={DEFAULT_CONFIG:auto.leader.rebalance.enable=true}
  leader.imbalance.check.interval.seconds=300 sensitive=false synonyms={DEFAULT_CONFIG:leader.imbalance.check.interval.seconds=300}
```

`--all` lists every config of the broker with its source, here `DEFAULT_CONFIG` for both, and `grep -E` keeps the two lines.

- **`auto.leader.rebalance.enable`**: "Enables auto leader balancing. A background thread checks the distribution of partition leaders at regular intervals, configurable by leader.imbalance.check.interval.seconds. If the leader is imbalanced, leader rebalance to the preferred leader for partitions is triggered." In KRaft, the active controller runs that check.
- **`leader.imbalance.check.interval.seconds`**: "The frequency with which the partition rebalance check is triggered by the controller", 300 seconds.

Both are read-only: changing them needs a restart. So after a move, leadership comes back on its own within about five minutes; `kafka-leader-election.sh` does it now. Some operators turn the automatic one off, for control over when leadership moves on a busy cluster: the guide says "you will then need to manually restore leadership" with `--election-type preferred --all-topic-partitions`.

## Racks

The other thing a placement should respect is failure domains. A rack, a power feed, a cloud availability zone: anything that can take several brokers down at once. If both replicas of a partition sit in one zone, losing the zone loses the partition. `broker.rack` names a broker's domain: "Rack of the broker. This will be used in rack aware replication assignment for fault tolerance" ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)). The operations guide: "When a topic is created, modified or replicas are redistributed, the rack constraint will be honoured, ensuring replicas span as many racks as they can (a partition will span min(#racks, replication-factor) different racks)."

`broker.rack` is read-only, so it is set in each broker's config and takes effect at a restart: a **rolling restart**, one broker at a time, each back up before the next goes down, as in [[a-three-node-cluster]]. The lab's three nodes are all controllers, so one at a time is also what keeps the quorum. Give nodes 1 and 2 the rack `east` and node 3 `west`, starting with node 1:

```console runnable
$ klab kill 1
node 1 stopped

$ echo broker.rack=east >> /var/lib/klab/n1/server.properties

$ klab start 1
node 1 started
```

`echo ... >>` appends the line to node 1's config; `klab start 1` waits until the node has logged "Kafka Server started". Halfway through a rolling restart, some brokers have a rack and some do not. The reassignment tool refuses to generate a rack-aware plan over such a mix:

```console runnable
$ printf '%s\n' '{"topics":[{"topic":"orders"}],"version":1}' > topics.json

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --topics-to-move-json-file topics.json --broker-list 1,2,3 --generate | head -1
Error: Not all brokers have rack information. Add --disable-rack-aware in command line to make replica assignment without rack information.
```

`--disable-rack-aware` makes `--generate` ignore racks altogether. Finish the restart:

```console runnable
$ klab kill 2
node 2 stopped

$ echo broker.rack=east >> /var/lib/klab/n2/server.properties

$ klab start 2
node 2 started

$ klab kill 3
node 3 stopped

$ echo broker.rack=west >> /var/lib/klab/n3/server.properties

$ klab start 3
node 3 started

$ kafka-cluster.sh list-endpoints --bootstrap-server localhost:9092
ID         HOST      PORT       RACK STATE      ENDPOINT_TYPE  
1          localhost 9092       east unfenced   broker         
2          localhost 9192       east unfenced   broker         
3          localhost 9292       west unfenced   broker         
```

`list-endpoints` shows each broker's `RACK` from its registration; the column is as wide as the longest rack name, four characters here, against ten when no broker has a rack, as in the first lesson. A real cluster sets racks before the first start; restarting brokers to add them later is the slow way, and the existing partitions keep their old placement until moved.

## How the controller places replicas over racks

New topics are where racks act at once. The controller's placer, `StripedReplicaPlacer`, puts "replicas on to racks in a round-robin fashion", from a random starting rack, and "each partition we generate advances the starting offset by one"; within a rack it goes round-robin too ([source](https://github.com/apache/kafka/blob/4.4/metadata/src/main/java/org/apache/kafka/metadata/placement/StripedReplicaPlacer.java)). After as many partitions as there are unfenced brokers, it shuffles the racks and the brokers in them, so the pattern does not repeat exactly. Spreading over racks comes first; spreading over brokers second. Create a topic with four partitions and two replicas:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic zoned --partitions 4 --replication-factor 2
Created topic zoned.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic zoned | grep Partition:
	Topic: zoned	Partition: 0	Leader: 3	Replicas: 3,1	Isr: 3,1	Elr: 	LastKnownElr: 
	Topic: zoned	Partition: 1	Leader: 2	Replicas: 2,3	Isr: 2,3	Elr: 	LastKnownElr: 
	Topic: zoned	Partition: 2	Leader: 3	Replicas: 3,1	Isr: 3,1	Elr: 	LastKnownElr: 
	Topic: zoned	Partition: 3	Leader: 1	Replicas: 1,3	Isr: 1,3	Elr: 	LastKnownElr: 
```

Your lists will differ, since the start is random, but not in this: every partition has one replica in `east` (node 1 or 2) and one in `west`. `west` has one broker, so node 3 holds a replica of **every** partition: four, against four between nodes 1 and 2 together (three and one in the run above). That is the guide's warning: "However if racks are assigned different numbers of brokers, the assignment of replicas will not be even. Racks with fewer brokers will get more replicas, meaning they will use more storage and put more resources into replication." The placer's own comment says of unequal racks "this is a user error". Use the same number of brokers in every rack.

Leaders are the first replicas, and the first rack alternates from partition to partition until the shuffle, so in the run above node 3 leads two partitions and nodes 1 and 2 one each; another run may give node 3 one or three. The guide says the algorithm keeps "the number of leaders per broker" constant regardless of racks; with even racks it does, with uneven ones count them.

The rule binds the controller's placement and `--generate`, not you. An explicit assignment can still put both copies in one rack:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic onerack --replica-assignment 1:2
Created topic onerack.
```

Both replicas of `onerack` are in `east`. Kafka takes `--replica-assignment` and reassignment plans as written. So do `orders` and everything created before the racks: they keep their old placement, and `orders-1` on nodes 2 and 1 has both copies in `east` too. After setting racks on a running cluster, generate a rack-aware plan for the old topics (`--generate` without `--disable-rack-aware`) and move them.

## Reading from the nearest replica

Racks matter to consumers too. By default a consumer reads from the leader, wherever it is. In a cloud, traffic between zones is billed and slower, and with three zones, two thirds of the reads cross one. KIP-392, in Kafka 2.4, lets a consumer read from a follower in its own rack:

```properties
# on every broker
broker.rack=eu-west-1a
replica.selector.class=org.apache.kafka.common.replica.RackAwareReplicaSelector

# in the consumer
client.rack=eu-west-1a
```

- **`replica.selector.class`**: "The fully qualified class name that implements ReplicaSelector"; the default "returns the leader". `RackAwareReplicaSelector` picks a replica whose `broker.rack` equals the consumer's `client.rack`: the leader itself if it is in that rack, else the most caught up of them, and the leader when none matches. It is read-only, set at a broker restart.
- **`client.rack`**: a consumer setting, the rack or zone the consumer runs in. Producers always write to the leader.

The consumer still fetches its first request from the leader, which answers with the replica to use, and then fetches from that follower. A follower serves only records below the high watermark, so "the replication protocol will guarantee that only committed data is returned to the consumer" ([KIP-392](https://cwiki.apache.org/confluence/display/KAFKA/KIP-392%3A+Allow+consumers+to+fetch+from+closest+replica)). The cost is latency: a follower learns the high watermark a fetch round later than the leader, so "follower fetching may have higher latency". `client.rack` also feeds rack-aware partition assignment in consumer groups (KIP-881), which prefers to give a consumer the partitions that have a replica in its rack.

```mistakes
- **Not electing leaders after a move.** The new first replica is only preferred; until an election, the old leaders keep the traffic.
- **Turning off `auto.leader.rebalance.enable` and forgetting the manual elections.** After every restart, the restarted broker leads nothing until someone runs one.
- **Restarting all brokers at once to add racks.** Roll them, one at a time; on combined nodes, more than one down loses the controller quorum.
- **Uneven racks.** The smaller rack gets a replica of almost every partition, and its disks and network fill first.
- **Expecting racks to fix old topics.** Only new placements follow them; move old topics with a rack-aware plan.
- **Setting `client.rack` without `replica.selector.class` on the brokers.** The default selector always answers "the leader".
```

## Practice

```quiz
id: lr-move-leader
question: "A reassignment changes a partition from `[1,2]` to `[3,1]` while node 1 leads. Who leads when it is done?"
options:
  - text: Node 1, until a preferred leader election moves leadership to node 3
    correct: true
  - Node 3, at once, since it is first
  - Node 2, the removed replica
  - Nobody until the controller's next check
explain: The controller only changes the leader during a reassignment when the leader is removed.
```

```quiz
id: lr-already
question: "`kafka-leader-election.sh --election-type preferred` prints `Valid replica already elected for partitions orders-1`. What does that mean?"
options:
  - The election failed
  - text: orders-1 is already led by its preferred replica, so nothing was done
    correct: true
  - orders-1 has no leader
  - orders-1 is being reassigned
explain: A preferred election only acts where the leader is not the first replica.
```

```quiz
id: lr-auto
question: What does `auto.leader.rebalance.enable=true` do?
options:
  - It moves replicas to balance disk use
  - text: The controller checks every leader.imbalance.check.interval.seconds and moves leaders back to their preferred replicas
    correct: true
  - It runs a reassignment when a broker joins
  - It balances consumer group partitions
explain: It moves leadership only, never data.
```

```quiz
id: lr-span
question: A cluster has racks a, b and c with two brokers each. How many racks does a new topic with replication factor 2 span per partition?
options:
  - 1
  - text: 2
    correct: true
  - 3
  - It depends on the partition count
explain: min(#racks, replication-factor) = min(3, 2).
```

```quiz
id: lr-uneven
question: "Racks: east has brokers 1 and 2, west has broker 3. A new topic has 10 partitions, factor 2. How many replicas does broker 3 get?"
options:
  - About 7, a third of 20
  - 5
  - text: 10, one of every partition
    correct: true
  - None, it is alone in its rack
explain: Each partition needs a replica in west, and west has one broker.
```

```quiz
id: lr-follower
question: Which settings make a consumer read from a follower in its own zone? Choose all that apply.
options:
  - text: "`replica.selector.class=org.apache.kafka.common.replica.RackAwareReplicaSelector` on the brokers"
    correct: true
  - text: "`client.rack` on the consumer, matching a broker's `broker.rack`"
    correct: true
  - "`acks=1` on the producer"
  - "`fetch.from.follower=true` on the consumer"
explain: Without the broker-side selector, every consumer is sent to the leader.
```

```task
id: lr-preferred
title: Give node 3 its leadership back
goal: |
  `ledger-0` has the replicas 3 and 1, with node 3 preferred, but node 3 was restarted and node 1 leads it now. Make node 3 the leader again, without changing the replica list.
setup: |
  @include shared/cluster.sh
  cluster_up
  ctopic ledger --replica-assignment 3:1
  fill ledger 1000 200
  klab kill 3 >/dev/null 2>&1 || true
  klab start 3 >/dev/null
  i=0
  until kafka-topics.sh --bootstrap-server $B3 --describe --topic ledger 2>/dev/null | awk '/Partition:/ {print $10}' | grep -q 3; do
    i=$((i + 1)); [ $i -ge 60 ] && break; sleep 1
  done
hints:
  - "A preferred leader election, for one partition."
  - "`kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --topic ledger --partition 0`"
checks:
  - name: node 3 leads ledger-0
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic ledger 2>/dev/null | awk '/Partition:/ {print $6}'
    expect: "3"
    within: 20
  - name: the replica list is unchanged
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic ledger 2>/dev/null | awk '/Partition:/ {print $8}'
    expect: 3,1
solution: |
  kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --topic ledger --partition 0
```

```task
id: lr-racks
title: Put the brokers in racks
goal: |
  Give the brokers racks with a rolling restart: nodes 1 and 2 in the rack `east`, node 3 in `west`. Each node's config is `/var/lib/klab/nN/server.properties`; restart one node at a time with `klab kill N` and `klab start N`.
setup: |
  @include shared/cluster.sh
  cluster_up
  unracked
hints:
  - "`broker.rack` is read at start: append it to the node's config while the node is stopped."
  - "`klab kill 1`, `echo broker.rack=east >> /var/lib/klab/n1/server.properties`, `klab start 1`, then the same for nodes 2 and 3."
checks:
  - name: the brokers report their racks
    run: kafka-cluster.sh list-endpoints --bootstrap-server localhost:9092,localhost:9192,localhost:9292 2>/dev/null | awk 'NR > 1 {print $1, $4}' | sort
    expect: |
      1 east
      2 east
      3 west
    within: 30
solution: |
  klab kill 1
  echo broker.rack=east >> /var/lib/klab/n1/server.properties
  klab start 1
  klab kill 2
  echo broker.rack=east >> /var/lib/klab/n2/server.properties
  klab start 2
  klab kill 3
  echo broker.rack=west >> /var/lib/klab/n3/server.properties
  klab start 3
```

## Back to one node

```console runnable
$ cd && klab stop
stopped
```

The racks went with the nodes' configs; the next `klab cluster` starts without them.
