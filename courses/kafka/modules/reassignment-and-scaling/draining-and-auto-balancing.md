---
id: draining-and-auto-balancing
title: Draining a broker, and tools that balance for you
summary: "Retiring a broker is the expansion in reverse: cordon it, write a plan that moves every replica off it with as few copies as possible, run it, and unregister the broker once it is gone. Do the first three steps on node 3, then meet the tools that decide moves for you, Cruise Control with its goals and self-healing, and see how Redpanda, Pulsar, RabbitMQ, NATS JetStream, Kinesis, Event Hubs and managed Kafka handle adding and removing nodes."
minutes: 45
objectives:
  - Follow the operations guide's four steps to decommission a broker, and say why the lab stops after the third
  - Build a minimal plan that moves every replica off one broker from `kafka-topics.sh --describe` output, and run it
  - Say what `kafka-cluster.sh unregister --id` does, and why a stopped broker stays registered until it runs
  - Describe Cruise Control's parts (metrics reporter, load monitor, goals, anomaly detector, executor) and its REST actions with their dry-run default
  - Compare how Redpanda, Pulsar, RabbitMQ quorum queues, NATS JetStream, Kinesis, Event Hubs and managed Kafka add capacity and rebalance, and say when you would pick each
sources:
  - title: "Basic Kafka operations: decommissioning brokers"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "kafka-cluster.sh (4.4 source)"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/ClusterTool.java
  - title: "Cruise Control"
    url: https://github.com/linkedin/cruise-control
  - title: "Cruise Control REST APIs"
    url: https://github.com/linkedin/cruise-control/wiki/REST-APIs
  - title: "Redpanda: cluster balancing (vendor documentation)"
    url: https://docs.redpanda.com/current/manage/cluster-maintenance/cluster-balancing/
  - title: "Redpanda: continuous data balancing (vendor documentation)"
    url: https://docs.redpanda.com/current/manage/cluster-maintenance/continuous-data-balancing/
  - title: "Pulsar: architecture overview"
    url: https://pulsar.apache.org/docs/next/concepts-architecture-overview/
  - title: "Pulsar: load balance across brokers"
    url: https://pulsar.apache.org/docs/next/administration-load-balance/
  - title: "RabbitMQ: quorum queues, membership management"
    url: https://www.rabbitmq.com/docs/quorum-queues
  - title: "NATS: scaling and peer management"
    url: https://docs.nats.io/learn/clustering/scaling-and-peers
  - title: "Amazon Kinesis Data Streams: reshard a stream"
    url: https://docs.aws.amazon.com/streams/latest/dev/kinesis-using-sdk-java-resharding.html
  - title: "Azure Event Hubs: dynamically add partitions"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/dynamically-add-partitions
  - title: "Amazon MSK: intelligent rebalancing"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/intelligent-rebalancing.html
  - title: "Confluent Platform: Self-Balancing Clusters (vendor documentation)"
    url: https://docs.confluent.io/platform/current/clusters/sbc/overview.html
resources:
  - title: "Strimzi: rebalancing clusters with Cruise Control"
    url: https://strimzi.io/docs/operators/latest/deploying#cruise-control-concepts-str
    kind: docs
    note: How the Kubernetes operator drives Cruise Control with KafkaRebalance resources.
---

## Retiring a broker, step by step

The operations guide's procedure for decommissioning a broker in 4.4 has four steps ([basic operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)):

1. **Cordon it**, so no new replicas land on it while you work: `cordoned.log.dirs="*"` on the broker, from lesson four.
2. **Reassign every partition off it.** The guide notes that the reassignment tool does not generate this plan for you; you write it.
3. **Shut it down.**
4. **Unregister it** with `kafka-cluster.sh unregister --bootstrap-server localhost:9092 --id 1`.

The lab does the first three on node 3 and explains the fourth: node 3 is also one of the three controllers of a static quorum, and a combined node cannot leave as a broker alone.

Start the cluster with two topics that use node 3:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop --replica-assignment 1:3,3:2,2:1
Created topic shop.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic clicks --replica-assignment 3:1,2:3
Created topic clicks.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic shop --num-records 3000 --record-size 200 --throughput -1 --command-property acks=all | tail -1
3000 records sent, 2177.068215 records/sec (0.42 MB/sec), 527.54 ms avg latency, 1016.00 ms max latency, 565 ms 50th, 637 ms 95th, 656 ms 99th, 657 ms 99.9th.
```

Node 3 holds four replicas and is the preferred leader of two partitions.

## Cordon

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type brokers --entity-name 3 --add-config 'cordoned.log.dirs=*'
Completed updating config for broker 3.
```

From now on, the controller places no new replica on node 3, whether a new topic, new partitions, or a reassignment onto it. Its existing replicas keep serving.

## A plan that moves as little as possible

`--generate --broker-list 1,2` would work, and the operations guide's expansion example is built on it, but it proposes a fresh placement for every partition of the listed topics, moving replicas that were never on node 3. The smallest plan replaces node 3 in each list where it appears, by whichever remaining broker the partition does not use yet, and leaves every other partition alone. That is mechanical, so let awk write it from `--describe`:

```sh runnable
cd ~ && mkdir -p ~/lab/drain && cd ~/lab/drain
kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal | awk -v gone=3 -v spare=1,2 '
  BEGIN { ns = split(spare, s, ","); printf "{\"version\":1,\"partitions\":[" }
  /Partition:/ && ("," $8 ",") ~ ("," gone ",") {
    n = split($8, r, ",")
    for (i = 1; i <= n; i++) if (r[i] == gone) {
      for (j = 1; j <= ns; j++) if (("," $8 ",") !~ ("," s[j] ",")) { r[i] = s[j]; break }
    }
    out = r[1]; for (i = 2; i <= n; i++) out = out "," r[i]
    printf "%s{\"topic\":\"%s\",\"partition\":%s,\"replicas\":[%s]}", sep, $2, $4, out; sep = ","
  }
  END { print "]}" }' > drain.json
cat drain.json
```

```text
{"version":1,"partitions":[{"topic":"clicks","partition":0,"replicas":[2,1]},{"topic":"clicks","partition":1,"replicas":[2,1]},{"topic":"shop","partition":0,"replicas":[1,2]},{"topic":"shop","partition":1,"replicas":[1,2]}]}
```

`clicks` comes first because `--describe` lists topics in name order. How the awk program works, part by part:

- **`-v gone=3 -v spare=1,2`**: the broker to empty and the brokers that may take its replicas, as awk variables.
- **`BEGIN`** splits the spares into the array `s` and prints the start of the JSON.
- **`/Partition:/ && ("," $8 ",") ~ ("," gone ",")`** picks the partition lines whose replica list (`$8`) contains broker 3. The commas around both sides make `3` match the id 3 and not, say, 13.
- For each such line, **`split`** turns `$8` into the array `r`, and the replica equal to `gone` is replaced by the first spare not already in the list. The position is kept, so where node 3 was the preferred leader, its replacement is.
- **`printf`** writes one partition object, `$2` the topic and `$4` the partition number, with a comma before every object but the first (`sep`).
- **`END`** closes the JSON.

Four partitions change, one replica each, four copies in all; partition `shop-2` (`2,1`) is not in the plan. On a real cluster, add `--throttle`, and with many partitions move them in batches.

## Run it

```console runnable
$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file drain.json --execute | tail -1
Successfully started partition reassignments for clicks-0,clicks-1,shop-0,shop-1

$ for i in $(seq 30); do kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --list | grep -q '^No partition' && break; sleep 2; done

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file drain.json --verify | head -5
Status of partition reassignment:
Reassignment of partition clicks-0 is completed.
Reassignment of partition clicks-1 is completed.
Reassignment of partition shop-0 is completed.
Reassignment of partition shop-1 is completed.

$ kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --all-topic-partitions
```

The loop asks `--list` every 2 seconds and gives up after 30 tries, a minute, so a stuck move cannot hang the terminal. The plan ran, and the preferred election printed nothing, because it had nothing to do. Where node 3 led, `shop-1` and `clicks-0`, the controller had to elect a new leader when it removed node 3, and it took the first replica of the new list that was in sync: the new preferred leader. Where node 3 was a follower, the leader stayed. Asked for every partition, the controller does not report the ones already led by their preferred replica. Running the election after a drain still costs nothing, and it catches any partition whose leadership moved for another reason while the plan ran. Is node 3 empty?

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal | awk '/Partition:/ {print $8}' | tr , '\n' | sort | uniq -c
      5 1
      5 2

$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --broker-list 3 | tail -1
{"brokers":[{"broker":3,"logDirs":[{"partitions":[],"error":null,"logDir":"/var/lib/klab/n3/data"}]}],"version":1}
```

The replica count is five each for nodes 1 and 2, none for node 3, and `kafka-log-dirs.sh` without `--topic-list` finds node 3's directory empty. Node 3 holds no replica of any topic. Internal topics count too: `__consumer_offsets`, `__transaction_state` and `__share_group_state` are partitions like any other, and a drain that forgets them leaves the broker holding group offsets. This cluster has none, since no group has run; on a real cluster, drop `--exclude-internal` from the plan's `--describe`.

## Stop and unregister

On a real cluster, step 3 stops the broker, and step 4 removes it:

```sh
kafka-server-stop.sh
kafka-cluster.sh unregister --bootstrap-server broker1.example.com:9092 --id 3
```

A stopped broker does not leave the cluster's metadata. The controller keeps its registration, **fenced**, so that a broker that is only restarting comes back as itself with its replicas. `kafka-cluster.sh list-endpoints --include-fenced-brokers` lists such brokers. For a broker that is gone for good, `unregister --id 3` removes the registration, and prints `Broker 3 is no longer registered.` Unregister a broker only after it is stopped and holds no replicas: any partition that still lists it keeps a dead replica in its list.

The lab stops here because node 3 is combined. Stopping it for good would take a controller out of a static three-voter quorum, which then runs on two with no failure to spare; a controller leaves only a dynamic quorum, with `kafka-metadata-quorum.sh remove-controller` ([[kraft-and-the-controller]]), and 4.4 adds `kafka-cluster.sh unregister-controller` for its registration. In a cluster with dedicated controllers, brokers come and go with the four steps above and the quorum never notices. Uncordon node 3 to end the drill:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type brokers --entity-name 3 --delete-config cordoned.log.dirs
Completed updating config for broker 3.
```

## Tools that decide for you: Cruise Control

Everything so far, you decided: which partitions, to where, at what rate. On a cluster of dozens of brokers and thousands of partitions, people stop doing that by hand. **Cruise Control**, open-sourced by LinkedIn, "is designed to address this operational scalability issue" ([Cruise Control](https://github.com/linkedin/cruise-control)). It runs beside the cluster, as its own service:

- A **metrics reporter** runs inside each broker and "generates performance metrics to a Kafka metrics topic", `__CruiseControlMetrics` by default.
- A **load monitor** reads that topic and builds a model of the cluster: CPU, disk, network in and out, per broker and per partition replica.
- An **analyzer** turns the model into a **proposal**, a set of replica and leadership moves, by optimising **goals** in priority order. Among them: `RackAwareGoal` ("all replicas of each partition are assigned in a rack aware manner"), `ReplicaCapacityGoal`, `DiskCapacityGoal`, `NetworkInboundCapacityGoal`, `NetworkOutboundCapacityGoal`, `CpuCapacityGoal`, `ReplicaDistributionGoal`, `LeaderReplicaDistributionGoal`. A higher goal is never given up for a lower one.
- An **anomaly detector** watches for broker failures, goal violations, disk failures, metric anomalies and topic anomalies. With **self-healing** turned on per anomaly type, it fixes them itself: a broker that stays dead has its replicas moved elsewhere.
- An **executor** carries out a proposal through the same reassignment API `kafka-reassign-partitions.sh` uses, in batches, with limits on how many moves run at once.

It is driven over REST ([REST APIs](https://github.com/linkedin/cruise-control/wiki/REST-APIs)), on port 9090 under `/kafkacruisecontrol/`:

```sh
curl 'http://cruise-control.example.com:9090/kafkacruisecontrol/state'
curl -X POST 'http://cruise-control.example.com:9090/kafkacruisecontrol/rebalance'
curl -X POST 'http://cruise-control.example.com:9090/kafkacruisecontrol/add_broker?brokerid=4&dryrun=false'
curl -X POST 'http://cruise-control.example.com:9090/kafkacruisecontrol/remove_broker?brokerid=3&dryrun=false'
```

`state`, `load`, `partition_load`, `proposals` and `kafka_cluster_state` are GETs that read. `rebalance`, `add_broker`, `remove_broker`, `demote_broker` (move leadership off a broker), `fix_offline_replicas` and `topic_configuration` (change a replication factor) are POSTs, and each has `dryrun` defaulting to **true**: without `dryrun=false`, it only returns the proposal. `add_broker` is this module's first lesson done by a tool, `remove_broker` this lesson's drain. `goals` picks which goals a run optimises. Strimzi, the Kubernetes operator, deploys Cruise Control and drives it with `KafkaRebalance` resources.

Two cautions. Cruise Control is a separate project with its own release line: check that the release you run supports your Kafka version (its metrics reporter runs inside the brokers). And a tool that moves partitions on its own needs the same care as you: throttles, batch sizes, and goals that match what you care about.

Vendors build the same into their platforms. Confluent Platform's **Self-Balancing Clusters** rebalance partitions across brokers automatically, for broker additions and removals and for ongoing imbalance, toggled with `confluent.balancer.enable` ([Confluent docs, vendor documentation](https://docs.confluent.io/platform/current/clusters/sbc/overview.html)). It is a commercial feature of Confluent Platform, not in Apache Kafka.

## How others do it

Adding a node to a Kafka cluster is cheap; making it useful is a data copy you plan. The alternatives differ mostly in two things: whether data is tied to the node that serves it, and who decides the moves.

- **Redpanda** speaks the Kafka API, with Raft per partition, and balances by itself. `partition_autobalancing_mode` has three values: `off`, "not recommended for production clusters"; `node_add`, the default without an enterprise license, which moves some replicas onto a broker when it joins ("Rebalancing after a broker is added works with or without an enterprise license"); and `continuous`, which also moves replicas off a node unreachable for `partition_autobalancing_node_availability_timeout_sec` (900 s) or above `partition_autobalancing_max_disk_usage_percent` (80%), and needs an enterprise license. Leadership balancing (`enable_leader_balancer`) is on by default, and `rpk cluster partitions balancer-status` shows what it is doing ([Redpanda docs, vendor documentation](https://docs.redpanda.com/current/manage/cluster-maintenance/cluster-balancing/)).
- **Pulsar** separates serving from storage. "The Pulsar message broker is a stateless component", and data lives in BookKeeper ledgers on bookies ([Pulsar](https://pulsar.apache.org/docs/next/concepts-architecture-overview/)). Topics are assigned to brokers in **bundles**, hash ranges of a namespace, and the leader broker "periodically compares the load of the brokers" and unloads bundles from overloaded ones; unloading means "closing topics, releasing ownership, and reassigning topics to a new broker", with no data copied ([load balance](https://pulsar.apache.org/docs/next/administration-load-balance/)). A new broker takes traffic within minutes. For storage, "Capacity can be immediately increased by adding more bookies": new ledgers spread over them, while existing ledgers stay on the bookies that hold them.
- **RabbitMQ quorum queues** place members explicitly. A new node hosts no members until an operator adds them: `rabbitmq-queues add_member <queue> <node>`, `delete_member`, `grow <node> all|even` to add members on a node across many queues, `shrink <node>` to remove a node's members before it leaves, and `rebalance quorum` to redistribute leaders, which "does not change the nodes which the quorum queues span" ([RabbitMQ](https://www.rabbitmq.com/docs/quorum-queues)). Continuous membership reconciliation (`quorum_queue.continuous_membership_reconciliation.enabled`, off by default) grows queues to a target size on its own when nodes join. Membership changes need a quorum of the queue's members up.
- **NATS JetStream** places each stream's replicas by its placement (cluster and tags) and moves them only on command: `nats stream edit ORDERS --replicas=3` adds or removes replicas, chosen by the meta leader; `nats stream cluster evacuate` moves a replica off a server, keeping the count; `nats server cluster peer-remove` removes a server that "is gone and isn't coming back" from the meta group, after you stop it ([NATS](https://docs.nats.io/learn/clustering/scaling-and-peers)). A new server takes new streams and nothing else until you act, as in Kafka.
- **Kinesis Data Streams** scales by **resharding**: a shard **split** divides one shard into two, a **merge** joins two, "always pairwise", or `UpdateShardCount` resizes a stream uniformly. The old shards become parents, readable until they expire, and consumers read parents before children to keep key order ([Kinesis](https://docs.aws.amazon.com/streams/latest/dev/kinesis-using-sdk-java-resharding.html)). On-demand mode does it for you. There are no brokers to balance; capacity is the shard count.
- **Azure Event Hubs** fixes a hub's partitions at creation, except that "Dynamic additions of partitions is available only in premium and dedicated tiers". Adding partitions breaks key-to-partition hashing for new events, so "if you care about ordering, ensure that your application consumes all events from existing partitions before you increase the partition count" ([Event Hubs](https://learn.microsoft.com/en-us/azure/event-hubs/dynamically-add-partitions)), the same trap as adding partitions to a Kafka topic ([[topic-design]]). The service places partitions itself.
- **Managed Kafka** takes the reassignment off your hands to varying degrees. Amazon MSK's **Express** brokers have **intelligent rebalancing**: MSK distributes partitions to new brokers and moves them off brokers being removed, and while it is active it blocks the reassignment APIs and third-party rebalancing tools until you pause it ([MSK](https://docs.aws.amazon.com/msk/latest/developerguide/intelligent-rebalancing.html)). MSK Standard brokers are plain Kafka: you run `kafka-reassign-partitions.sh` or Cruise Control. Confluent Platform has Self-Balancing Clusters, above; in Confluent Cloud, a fully managed service, you size the cluster and the service places the partitions.

| | What a new node gets | Who moves data | What moves cost |
| --- | --- | --- | --- |
| Kafka | new topics only | you, or Cruise Control | a full copy per replica, throttled |
| Redpanda | some replicas at once (`node_add`) | the cluster; `continuous` needs a license | a Raft replica copy |
| Pulsar | bundles within minutes | the load manager | none for brokers; old ledgers stay on their bookies |
| RabbitMQ quorum queues | nothing until `grow` or reconciliation | you, or reconciliation | a Raft member catch-up |
| NATS JetStream | new streams only | you (`--replicas`, `evacuate`) | a Raft replica copy |
| Kinesis | no nodes; shards | you or on-demand mode | none; split and merge are metadata |
| Event Hubs | no nodes; partitions | the service | adding partitions breaks key order |
| MSK Express, Confluent | partitions, automatically | the provider | hidden, within the service |

**When you would pick it:**

- **Kafka with the CLI** when moves are rare and you want to choose every one, with a throttle and a rollback.
- **Kafka with Cruise Control** (or Strimzi) when the cluster is big enough that balancing by hand is a job, and you want goals and self-healing without leaving Apache Kafka.
- **Redpanda** when you want balancing built in and keep Kafka clients; the continuous mode is a paid feature.
- **Pulsar** when brokers must scale up and down fast, since adding one copies nothing.
- **RabbitMQ or NATS JetStream** when the data per queue or stream is modest and explicit placement commands are fine.
- **Kinesis or Event Hubs** when you want throughput units, not brokers, and accept their limits on partitions and ordering.
- **MSK Express or Confluent Cloud** when you would rather not plan moves at all and the service's limits fit.

```mistakes
- **Draining with a `--generate` plan.** It reshuffles every partition of the listed topics; a hand-made plan moves only what is on the broker.
- **Forgetting internal topics.** `__consumer_offsets` and the other internal topics have replicas on the broker too.
- **Unregistering before the broker is empty.** Partitions that still list it keep a dead replica.
- **Letting a tool loose without limits.** Cruise Control and its kin move data like you do; give them throttles and batch limits.
- **Assuming a dry run executed.** Cruise Control's POST actions are dry runs unless `dryrun=false`.
```

## Practice

```quiz
id: dr-steps
question: In what order does the operations guide decommission a broker?
options:
  - text: Cordon it, reassign its partitions off, shut it down, unregister it
    correct: true
  - Shut it down, unregister it, reassign its partitions
  - Unregister it, then reassign its partitions while it runs
  - Reassign its partitions, unregister it, then cordon it
explain: Cordoning first keeps new replicas from landing on it while you move the old ones.
```

```quiz
id: dr-generate
question: "Why is `--generate --broker-list 1,2` a poor way to drain broker 3?"
options:
  - It cannot exclude a broker
  - text: It proposes a new placement for every partition of the topics, moving replicas that were never on broker 3
    correct: true
  - It moves only leaders, never replicas
  - It only works on internal topics
explain: A minimal plan replaces broker 3 and leaves the rest alone.
```

```quiz
id: dr-unregister
question: What does `kafka-cluster.sh unregister --id 3` do?
options:
  - It stops broker 3
  - It moves broker 3's replicas
  - text: It removes broker 3's registration from the cluster metadata, for a broker that is gone for good
    correct: true
  - It removes broker 3 from the controller quorum
explain: A stopped broker stays registered and fenced, so that a restart brings it back as itself.
```

```quiz
id: dr-cc-dryrun
question: "You POST to Cruise Control's `remove_broker?brokerid=3`. What happens?"
options:
  - Broker 3's replicas start moving
  - Broker 3 is stopped
  - text: Cruise Control returns a proposal and moves nothing, because dryrun defaults to true
    correct: true
  - It is refused without a goals list
explain: Add dryrun=false to execute.
```

```quiz
id: dr-pulsar
question: Why does adding a Pulsar broker copy no data?
options:
  - Pulsar compresses data before moving it
  - text: Brokers are stateless; data lives in BookKeeper, so moving a bundle only changes which broker serves it
    correct: true
  - Pulsar has no replication
  - New brokers only take new topics
explain: Storage capacity grows by adding bookies, which take new ledgers.
```

```quiz
id: dr-eventhubs
question: What does adding partitions to an Event Hub, or a Kafka topic, risk?
options:
  - Losing the existing events
  - text: Events with the same key landing in a different partition than before, so per-key order breaks across the change
    correct: true
  - A full copy of every partition
  - Nothing, the key hashing adapts
explain: Event Hubs' docs suggest draining existing partitions first if order matters.
```

```task
id: dr-drain
title: Empty node 3
goal: |
  Retire node 3 as far as the lab allows: cordon it entirely (`cordoned.log.dirs` set to `*`), and move every replica of the topics `shop` and `clicks` off it, keeping two replicas per partition. Let the moves finish. Plans can go in `~/lab/drain`.
setup: |
  @include shared/cluster.sh
  cluster_up
  uncordon
  labdir drain
  ctopic shop --replica-assignment 1:3,3:2,2:1
  ctopic clicks --replica-assignment 3:1,2:3
  fill shop 2000 200
  settled
folder: /home/learner/lab/drain
hints:
  - "Cordon first: `kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type brokers --entity-name 3 --add-config 'cordoned.log.dirs=*'`."
  - "Then a plan that replaces 3 in each list by the broker the partition lacks: `shop` 0 `[1,2]`, 1 `[1,2]`; `clicks` 0 `[2,1]`, 1 `[2,1]`. Write it with printf and `--execute` it."
checks:
  - name: broker 3 is cordoned
    run: kafka-configs.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --entity-type brokers --entity-name 3 2>/dev/null | grep -o 'cordoned.log.dirs=[^ ]*' | head -1
    expect: cordoned.log.dirs=*
  - name: no replica of shop or clicks is on node 3
    run: |
      for t in shop clicks; do
        kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic $t 2>/dev/null | awk '/Partition:/ {print $8}'
      done | tr , '\n' | grep -c '^3$' || true
    expect: "0"
    within: 60
  - name: every partition still has two replicas
    run: |
      for t in shop clicks; do
        kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic $t 2>/dev/null | awk '/Partition:/ {print split($8, r, ",")}'
      done | sort -u
    expect: "2"
solution: |
  cd ~/lab/drain
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type brokers --entity-name 3 --add-config 'cordoned.log.dirs=*'
  printf '%s\n' '{"version":1,"partitions":[{"topic":"shop","partition":0,"replicas":[1,2]},{"topic":"shop","partition":1,"replicas":[1,2]},{"topic":"clicks","partition":0,"replicas":[2,1]},{"topic":"clicks","partition":1,"replicas":[2,1]}]}' > drain.json
  kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file drain.json --execute
```

## Back to one node

```console runnable
$ cd && klab stop
stopped
```

That ends the module: the single node is back, with no cluster and no topics of its own.
