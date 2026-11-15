---
id: replicas-leaders-and-followers
title: Replicas, leaders and followers
summary: "Every partition is kept on replication.factor brokers: one leader that takes all reads and writes, and followers that fetch from it the way a consumer does. On the lab's three-node cluster, read the replica list and the leader in kafka-topics.sh --describe, place replicas by hand with --replica-assignment, find the preferred leader, watch a follower start fetching in the broker log, and read the replica.fetch settings that shape how it fetches."
minutes: 35
objectives:
  - Say what a replica, a leader, a follower and the preferred leader are, and how the replication factor sets their number
  - Read `Leader`, `Replicas` and `Isr` for each partition in `kafka-topics.sh --describe` on a three-node cluster
  - Place replicas by hand with `--replica-assignment`, and explain why a replication factor above the broker count is refused
  - Explain how followers replicate by sending fetch requests, and find the replica fetcher in a broker's log
  - Read `num.replica.fetchers` and the `replica.fetch.*` settings with `kafka-configs.sh --describe --all`
sources:
  - title: "Design: replication"
    url: https://kafka.apache.org/44/design/design/#replication
  - title: "Broker configs: replica.fetch.*, num.replica.fetchers, default.replication.factor"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Basic Kafka operations: balancing leadership"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
resources:
  - title: "KIP-392: Allow consumers to fetch from closest replica"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-392%3A+Allow+consumers+to+fetch+from+closest+replica
    kind: spec
    note: Why consumers can read from a follower in the same rack, and what replica.selector.class does.
---

## One leader, some followers

[[delivery-guarantees]] used the three-node cluster to see `acks=all` refused. This module opens the replication underneath it: who holds each copy, how copies stay alike, and what Kafka promises when one of them is lost.

A partition is a log. With replication, that log is kept on several brokers at once, and each copy is a **replica**. The design page puts the unit plainly: "The unit of replication is the topic partition. Under non-failure conditions, each partition in Kafka has a single leader and zero or more followers" ([design](https://kafka.apache.org/44/design/design/#replication)).

- The **replication factor** is the number of replicas, leader included. A factor of 3 means one leader and two followers.
- The **leader** handles every write, and by default every read, for that partition.
- A **follower** does nothing for clients. It copies the leader's log and is ready to take over.
- The **preferred leader** is the first broker in the partition's replica list. Kafka tries to keep leadership there, so that leaders stay spread over the brokers.

Each broker is the leader for some partitions and a follower for others. The design page: "Typically, there are many more partitions than brokers and the leaders are evenly distributed among brokers."

## The cluster

The reset leaves one node. Start the lab's three:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)
```

Three combined nodes, each a broker and a KRaft controller, with node ids 1, 2 and 3 and client ports 9092, 9192 and 9292. Node 1 has the port the single node had. They use most of the machine's memory, so run nothing else beside them, and the last section of this lesson stops them. The three controllers form one quorum that needs two of three to work, so stop at most one node at a time ([[kraft-and-the-controller]]).

## Topics with replicas

Create a topic with three partitions and three replicas each:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 3 --replication-factor 3
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders
Topic: orders	TopicId: OsZ5yEK5Sfq7Igx6VTDIGA	PartitionCount: 3	ReplicationFactor: 3	Configs: min.insync.replicas=1
	Topic: orders	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2,3	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 1	Leader: 2	Replicas: 2,3,1	Isr: 2,3,1	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 2	Leader: 3	Replicas: 3,1,2	Isr: 3,1,2	Elr: 	LastKnownElr: 
```

The first line is the topic: its ID, 3 partitions and a factor of 3. `orders` overrides nothing; `Configs:` shows `min.insync.replicas=1` because, with eligible leader replicas on, Kafka keeps that setting as a cluster-wide value, and every topic lists it ([[first-steps]] read the same line on one node). Then one line per partition:

- **`Leader`**: the node id of the leader now.
- **`Replicas`**: every broker that holds a copy, in a fixed order. The first is the preferred leader. The order is chosen when the topic is created and changes only with a reassignment ([[reassignment-and-scaling]]).
- **`Isr`**: the **in-sync replicas**, the replicas that are caught up with the leader. All three, since nothing has failed. The next lesson is about this set.
- **`Elr`** and **`LastKnownElr`**: the **eligible leader replicas** and the last known leader, both empty while the ISR is full. The fourth lesson is about them.

The controller spread the work: each node leads one partition, and each partition's leader is its preferred leader. The replica lists are rotations of one another. The controller places replicas round-robin over the brokers from a random start, so your lists may begin elsewhere, but every node still leads one partition.

Without `--replication-factor`, a topic gets `default.replication.factor`, which is 1 unless the brokers set it. The lab's nodes do not:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic single --partitions 1
Created topic single.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic single | grep Partition:
	Topic: single	Partition: 0	Leader: 2	Replicas: 2	Isr: 2	Elr: 	LastKnownElr: 
```

One replica on one node: if that node goes, the partition goes with it. On a real cluster set `default.replication.factor=3` on the brokers so a topic created without the flag is not quietly unprotected.

A factor above the broker count cannot be met:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic toomany --partitions 1 --replication-factor 4 2>&1 | head -1
Error while executing topic command : Unable to replicate the partition 4 time(s): The target replication factor of 4 cannot be reached because only 3 broker(s) are registered or some brokers have all their log directories cordoned.
```

Two replicas of one partition on one broker would add nothing, so Kafka never places them together. `2>&1 | head -1` keeps the first line, the error; a stack trace follows it. The message's second reason, cordoned log directories, is a Kafka 4 feature (KIP-1066) that lets an operator keep new partitions off a broker's directories; nothing is cordoned here.

## Placing replicas by hand

`--replica-assignment` names the brokers for each partition, partitions separated by commas and replicas by colons. It replaces `--partitions` and `--replication-factor`, which it implies:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic placed --replica-assignment 3:1,2:3
Created topic placed.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic placed
Topic: placed	TopicId: AZC5XRoiRmWphnQiqppMzQ	PartitionCount: 2	ReplicationFactor: 2	Configs: min.insync.replicas=1
	Topic: placed	Partition: 0	Leader: 3	Replicas: 3,1	Isr: 3,1	Elr: 	LastKnownElr: 
	Topic: placed	Partition: 1	Leader: 2	Replicas: 2,3	Isr: 2,3	Elr: 	LastKnownElr: 
```

`3:1,2:3` is two partitions: partition 0 on nodes 3 and 1, partition 1 on nodes 2 and 3. The first node of each is its preferred leader, and it became the leader. Node 1 leads nothing here and holds only one follower; node 3 holds both partitions. You rarely place replicas by hand on a real cluster, but it is how this module puts a partition exactly where an experiment needs it.

## Followers fetch like consumers

How does a follower get the leader's records? The same way a consumer does. The design page: "Followers consume messages from the leader just as a normal Kafka consumer would and apply them to their own log." A follower sends **fetch requests** to the leader, with its own broker id as the replica id, and writes what comes back to its own copy of the log. The leader does not push.

Each broker runs **replica fetcher threads**, one set per broker it follows. When a broker becomes a follower of a partition, its fetcher manager logs it:

```console runnable
$ grep 'Added fetcher' /var/lib/klab/n1/logs/server.log | grep placed
[2026-11-15 01:09:48,292] INFO [ReplicaFetcherManager on broker 1] Added fetcher to broker 3 for partitions HashMap(placed-0 -> InitialFetchState(Some(AZC5XRoiRmWphnQiqppMzQ),BrokerEndPoint[id=3, host=localhost, port=9292],0,0)) (kafka.server.ReplicaFetcherManager)
```

Each cluster node writes its log to `/var/lib/klab/nN/logs/server.log`. Node 1 is a follower of `placed-0` and of nothing else in `placed`, so its **ReplicaFetcherManager** added `placed-0` alone to the fetcher that reads from broker 3, the leader, at `localhost:9292`. The `InitialFetchState` holds the topic ID, the leader, the leader epoch and the offset to fetch from: epoch 0 and offset 0 for a new partition. The third lesson comes back to the epoch.

The fetcher is a loop. Each fetch asks for every partition this broker follows on that leader, from each partition's next offset, and its reply carries the new records and the leader's **high watermark**. The offset a follower asks for also tells the leader how far that follower has got. That is how the leader learns which records are on every in-sync replica without a separate acknowledgement: the next fetch is the acknowledgement.

Follower fetches are not consumer fetches in every way. They belong to no consumer group and commit no offsets, they read past the high watermark up to the end of the leader's log, and they come over the brokers' listener (`inter.broker.listener.name`, here `PLAINTEXT`).

## The fetcher's settings

The fetchers are tuned with broker settings. Read node 1's with `--all`, which lists every setting with its value and where the value came from:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type brokers --entity-name 1 --all | grep -E ' (num\.replica\.fetchers|replica\.fetch\.[a-z.]+)='
  num.replica.fetchers=1 sensitive=false synonyms={DEFAULT_CONFIG:num.replica.fetchers=1}
  replica.fetch.backoff.ms=1000 sensitive=false synonyms={DEFAULT_CONFIG:replica.fetch.backoff.ms=1000}
  replica.fetch.max.bytes=1048576 sensitive=false synonyms={DEFAULT_CONFIG:replica.fetch.max.bytes=1048576}
  replica.fetch.min.bytes=1 sensitive=false synonyms={DEFAULT_CONFIG:replica.fetch.min.bytes=1}
  replica.fetch.response.max.bytes=10485760 sensitive=false synonyms={DEFAULT_CONFIG:replica.fetch.response.max.bytes=10485760}
  replica.fetch.wait.max.ms=500 sensitive=false synonyms={DEFAULT_CONFIG:replica.fetch.wait.max.ms=500}
```

`--entity-type brokers --entity-name 1` is node 1; `--all` includes defaults, which a plain `--describe` leaves out. Each line is `name=value`, `sensitive` (whether the value is a secret and hidden), and `synonyms`, the places the value could come from, highest first: here only `DEFAULT_CONFIG`, the built-in default. From the [broker configs](https://kafka.apache.org/44/configuration/broker-configs/):

| Setting | Default | What it does |
| --- | --- | --- |
| `num.replica.fetchers` | 1 | fetcher threads per leader broker this broker follows; more threads "can increase the degree of I/O parallelism in the follower and leader broker", at the cost of more CPU and memory |
| `replica.fetch.min.bytes` | 1 | the leader holds a fetch until this many bytes are ready... |
| `replica.fetch.wait.max.ms` | 500 | ...or this long has passed. It "should always be less than the replica.lag.time.max.ms at all times to prevent frequent shrinking of ISR for low throughput topics" |
| `replica.fetch.max.bytes` | 1 MiB | the target per partition in one fetch; not a hard limit, a bigger first batch still comes back whole |
| `replica.fetch.response.max.bytes` | 10 MiB | the target for a whole fetch response |
| `replica.fetch.backoff.ms` | 1000 | how long the fetcher sleeps after an error on a partition |

These are the consumer's `fetch.min.bytes`, `fetch.max.wait.ms`, `max.partition.fetch.bytes` and `fetch.max.bytes` again, for brokers. With the defaults, an idle follower's fetch waits at the leader for up to half a second and comes back the moment there is one byte to send, so a new record reaches the followers within milliseconds. Most are read-only (they change with a broker restart); `num.replica.fetchers` can be changed cluster-wide while the brokers run.

```note Reading from followers
By default consumers read from the leader too. Since Kafka 2.4 (KIP-392) a broker can set `replica.selector.class` to `org.apache.kafka.common.replica.RackAwareReplicaSelector` and a consumer can set `client.rack`, so that a consumer reads from a replica in its own rack or availability zone, saving cross-zone traffic. A follower still serves only records below the high watermark. [[reassignment-and-scaling]] sets up racks.
```

## Where leadership goes

Leadership moves when a leader stops. Stop node 3, which leads `placed-0`:

```console runnable
$ klab kill 3
node 3 stopped

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic placed | grep Partition:
	Topic: placed	Partition: 0	Leader: 1	Replicas: 3,1	Isr: 1	Elr: 	LastKnownElr: 
	Topic: placed	Partition: 1	Leader: 2	Replicas: 2,3	Isr: 2	Elr: 	LastKnownElr: 

$ klab start 3
node 3 started

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic placed | grep Partition:
	Topic: placed	Partition: 0	Leader: 1	Replicas: 3,1	Isr: 1,3	Elr: 	LastKnownElr: 
	Topic: placed	Partition: 1	Leader: 2	Replicas: 2,3	Isr: 2,3	Elr: 	LastKnownElr: 
```

When node 3 stopped, the controller made node 1, the other replica, the leader of `placed-0`, and dropped node 3 from both ISRs. `Elr` stays empty: `placed` needs only one replica in sync, and the fourth lesson shows when it fills. `Replicas` did not change: node 3 still holds its copies. When node 3 came back, it became a follower of both partitions, caught up, and rejoined the ISRs, at the end of each list. If the second describe still shows a single ISR member, node 3 is still catching up; run it again. It did not get its leadership back: `placed-0`'s leader is node 1, not its preferred leader 3.

The operations page explains: a restarted broker "will only be a follower for all its partitions, meaning it will not be used for client reads and writes" until leadership is restored. With `auto.leader.rebalance.enable=true`, the default, the controller checks every `leader.imbalance.check.interval.seconds` (300 seconds) and moves leaders back to the preferred replicas ([operations](https://kafka.apache.org/44/operations/basic-kafka-operations/), [broker configs](https://kafka.apache.org/44/configuration/broker-configs/)). The last lesson of this module does it at once with `kafka-leader-election.sh`.

```mistakes
- **Leaving `--replication-factor` off on a cluster.** `default.replication.factor` is 1, so the topic has one copy and no failover.
- **Reading `Replicas` as "the replicas that are up".** It lists every assigned replica, up or down; `Isr` is the live, caught-up set.
- **Expecting a returning broker to lead again at once.** It comes back as a follower; leadership returns at the next preferred election.
- **Raising `replica.fetch.wait.max.ms` past `replica.lag.time.max.ms`.** On a quiet topic the followers then look stuck and keep leaving the ISR.
```

## Practice

```quiz
id: rl-rf
question: A topic has replication factor 3. How many followers does each partition have?
options:
  - 3
  - text: 2
    correct: true
  - 1
  - It depends on the number of brokers
explain: The replication factor counts the leader too.
```

```quiz
id: rl-preferred
question: "A partition shows `Replicas: 2,3,1`. Which broker is its preferred leader?"
options:
  - text: 2
    correct: true
  - 1, the lowest id
  - Whichever broker is the leader now
  - 3
explain: The first replica in the list is the preferred leader.
```

```quiz
id: rl-fetch
question: How does a follower get new records from the leader?
options:
  - The leader pushes each record to it as it is written
  - text: It sends fetch requests to the leader, as a consumer does, and appends what comes back
    correct: true
  - The controller copies the records
  - It reads the leader's files over the network
explain: The offset each fetch asks for also tells the leader how far the follower has got.
```

```quiz
id: rl-toomany
question: On a three-broker cluster, what happens to `--replication-factor 4`?
options:
  - Two replicas go on one broker
  - The topic gets 3 replicas and a warning
  - text: The create is refused, because only 3 brokers are registered
    correct: true
  - The fourth replica waits for a fourth broker
explain: Two copies on one broker would protect nothing.
```

```quiz
id: rl-return
question: The leader of a partition stops and comes back a minute later. What is it now?
options:
  - The leader again, at once
  - text: A follower, until a preferred leader election moves leadership back
    correct: true
  - Out of the replica list
  - The controller
explain: With auto.leader.rebalance.enable the controller does that election itself every 300 seconds.
```

```command
id: rl-cmd-assign
question: "Create the topic `audit` on the cluster at localhost:9092 with one partition on nodes 2, 1 and 3, node 2 first."
accept:
  - kafka-topics.sh --bootstrap-server localhost:9092 --create --topic audit --replica-assignment 2:1:3
pattern: '^kafka-topics\.sh (?=.*--bootstrap-server localhost:9092)(?=.*--create)(?=.*--topic audit)(?=.*--replica-assignment 2:1:3)(?:--bootstrap-server localhost:9092|--create|--topic audit|--replica-assignment 2:1:3| )+$'
placeholder: kafka-topics.sh …
```

```task
id: rl-placed
title: Put the replicas where they belong
goal: |
  On the three-node cluster, create the topic `invoices` with two partitions: partition 0 on nodes 1 and 2 with node 1 preferred, and partition 1 on nodes 3 and 1 with node 3 preferred. Start the cluster with `klab cluster` if it is not running.
setup: |
  @include shared/cluster.sh
  cluster_up
  kafka-topics.sh --bootstrap-server $B3 --delete --if-exists --topic invoices >/dev/null 2>&1 || true
hints:
  - "`--replica-assignment` takes the partitions in order, separated by commas, and each partition's nodes separated by colons."
  - "`--replica-assignment 1:2,3:1`"
checks:
  - name: invoices has the two replica lists
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic invoices 2>/dev/null | awk '/Partition:/ {for (i = 1; i <= NF; i++) if ($i == "Replicas:") print $(i + 1)}'
    expect: |
      1,2
      3,1
    within: 20
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic invoices --replica-assignment 1:2,3:1
```

```task
id: rl-leaders
title: Write down who leads
goal: |
  The topic `spread` has three partitions with three replicas each. Write each partition's number and its leader's node id, separated by a space, one partition per line in partition order, to `~/lab/replicas/leaders.txt`. For example `0 2` if node 2 leads partition 0.
setup: |
  @include shared/cluster.sh
  cluster_up
  labdir replicas
  ctopic spread --partitions 3 --replication-factor 3
folder: /home/learner/lab/replicas
hints:
  - "On a partition line of `--describe`, the fourth field is the partition number and the sixth is the leader."
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic spread | awk '/Partition:/ {print $4, $6}'`"
checks:
  - name: leaders.txt has three lines
    run: wc -l < /home/learner/lab/replicas/leaders.txt | tr -d ' '
    expect: "3"
  - name: leaders.txt matches the cluster
    run: |
      now=$(kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic spread 2>/dev/null | awk '/Partition:/ {print $4, $6}')
      [ "$now" = "$(cat /home/learner/lab/replicas/leaders.txt)" ] && echo same
    expect: same
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic spread | awk '/Partition:/ {print $4, $6}' > ~/lab/replicas/leaders.txt
```

## Back to one node

```console runnable
$ klab stop
stopped
```

`klab stop` stops the three nodes, deletes their data and starts the single node again. The topics went with the cluster.
