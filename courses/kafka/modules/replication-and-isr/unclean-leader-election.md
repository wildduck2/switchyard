---
id: unclean-leader-election
title: Unclean and preferred leader elections
summary: "When every in-sync replica is gone, Kafka can wait for one to return or elect a replica that is behind and lose what it missed: unclean.leader.election.enable chooses. Take a partition offline on the three-node cluster, set the option per topic, run kafka-leader-election.sh for unclean and preferred elections, put leaders back where they belong, and compare Kafka's ISR with the majority quorums, ack quorums and managed replication of RabbitMQ, Redpanda, Pulsar, NATS JetStream, Redis and the cloud services."
minutes: 40
objectives:
  - Explain the choice when every in-sync replica is lost, and what an unclean election loses
  - "See an offline partition with `Leader: none` and `--unavailable-partitions`"
  - Set `unclean.leader.election.enable` per topic and say how KRaft applies it
  - Run `kafka-leader-election.sh` with `--election-type preferred` and `unclean`, and read its replies
  - Compare Kafka's replication with RabbitMQ quorum queues, Redpanda, Pulsar, NATS JetStream, Redis and the cloud services, and say when you would pick each
sources:
  - title: "Design: unclean leader election, what if they all die?"
    url: https://kafka.apache.org/44/design/design/#unclean-leader-election-what-if-they-all-die
  - title: "Design: availability and durability guarantees"
    url: https://kafka.apache.org/44/design/design/#availability-and-durability-guarantees
  - title: "Basic Kafka operations: balancing leadership"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Broker configs: unclean.leader.election.enable, auto.leader.rebalance.enable"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "RabbitMQ: quorum queues"
    url: https://www.rabbitmq.com/docs/quorum-queues
  - title: "Redpanda: architecture (vendor documentation)"
    url: https://docs.redpanda.com/current/get-started/architecture/
  - title: "Pulsar: architecture overview"
    url: https://pulsar.apache.org/docs/next/concepts-architecture-overview/
  - title: "Pulsar: ZooKeeper and BookKeeper administration (persistence policies)"
    url: https://pulsar.apache.org/docs/next/administration-zk-bk/
  - title: "NATS: JetStream clustering"
    url: https://docs.nats.io/running-a-nats-service/configuration/clustering/jetstream_clustering
  - title: "Redis replication"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/replication/
  - title: "Amazon Kinesis Data Streams FAQs"
    url: https://aws.amazon.com/kinesis/data-streams/faqs/
  - title: "Google Cloud Pub/Sub architecture"
    url: https://docs.cloud.google.com/pubsub/architecture
  - title: "Azure Event Hubs: availability and consistency"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-availability-and-consistency
---

## What if they all die?

Kafka's promise is that "a committed message will not be lost, as long as there is at least one in sync replica alive, at all times". The design page then asks what happens when there is not. Two choices, as it puts them ([design](https://kafka.apache.org/44/design/design/#unclean-leader-election-what-if-they-all-die)):

1. Wait for a replica in the ISR to come back to life and choose it as the leader, "hopefully it still has all its data".
2. Choose the first replica, not necessarily in the ISR, that comes back to life as the leader.

"This is a simple tradeoff between availability and consistency." The first keeps every committed record and leaves the partition down for as long as the in-sync replicas are. The second brings it back with the first replica that answers, and that replica's missing records are lost. "By default from version 0.11.0.0, Kafka chooses the first strategy and favor waiting for a consistent replica. This behavior can be changed using configuration property `unclean.leader.election.enable`, to support use cases where uptime is preferable to consistency."

What an unclean election loses, on two replicas A and B:

| Step | A | B | Committed |
| --- | --- | --- | --- |
| 1 | leader, offsets 0 to 4 | follower, in sync, 0 to 4 | 0 to 4 |
| 2 | takes 5 to 9 alone | down, out of the ISR | 0 to 9 (the ISR is A alone) |
| 3 | dies | comes back, still at 0 to 4 | |
| 4a, unclean off | | waits; the partition is offline | 0 to 9, once A returns |
| 4b, unclean on | | elected leader, takes new writes at offsets 5, 6, ... | |
| 5b | returns as a follower and cuts its log back to where B's history parts from it (the previous lesson's epochs): 5 to 9 are deleted | | 0 to 4 and B's new records |

Records 5 to 9 were acknowledged, maybe read, and now belong to nobody, and offsets 5 onward name different records than before, so a position a consumer saved before the election no longer means what it did.

The safer settings narrow how often the choice comes up at all. With replication factor 3, `min.insync.replicas=2` and `acks=all`, step 2 cannot happen: A alone cannot commit, so writes stop instead. And with eligible leader replicas, B, having left when the ISR fell below the minimum, would be in the ELR and electable cleanly. The unclean choice is left for when every replica that has the committed data is gone.

## An offline partition

Make a partition lose its only replica. The cluster, a topic with one replica on node 3, and one with two:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic lonely --replica-assignment 3
Created topic lonely.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic pair --replica-assignment 3:2
Created topic pair.

$ klab kill 3
node 3 stopped

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic lonely,pair | grep Partition:
	Topic: lonely	Partition: 0	Leader: none	Replicas: 3	Isr: 	Elr: 3	LastKnownElr: 3
	Topic: pair	Partition: 0	Leader: 2	Replicas: 3,2	Isr: 2	Elr: 	LastKnownElr: 

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal --unavailable-partitions
	Topic: lonely	Partition: 0	Leader: none	Replicas: 3	Isr: 	Elr: 3	LastKnownElr: 3
```

`pair` lost a follower and goes on with node 2. `lonely` has nobody: `Leader: none`, and its ISR is empty. With eligible leader replicas on, the controller lets an ISR empty: node 3 left `lonely`'s ISR, which fell below its minimum of 1, and since it stopped cleanly it went to the ELR, `Elr: 3`, still electable without loss. `LastKnownElr: 3` is the partition's last leader, which the controller keeps once a partition has none (the previous lesson). Without the feature, KRaft would keep node 3 in the ISR instead, as the last member. `--unavailable-partitions` lists `lonely`. Producers to `lonely` get errors until their `delivery.timeout.ms` runs out, and consumers get nothing.

`lonely` has no other replica, so no election, clean or unclean, can help it: only node 3 coming back does. That is the replication factor 1 risk from the first lesson, now visible.

## Allowing unclean elections

`unclean.leader.election.enable` is a topic setting with a cluster-wide broker default, both `false`, and both can be changed while the cluster runs. Allow it on `pair` only:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name pair --add-config unclean.leader.election.enable=true
Completed updating config for topic pair.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic pair | head -1
Topic: pair	TopicId: sAxZ8iMXQWOsmspSaVd3Xw	PartitionCount: 1	ReplicationFactor: 2	Configs: min.insync.replicas=1,unclean.leader.election.enable=true
```

How KRaft applies it, from the broker configs: "In KRaft mode, when enabling this config dynamically, it needs to wait for the unclean leader election thread to trigger election periodically (default is 5 minutes). Please run `kafka-leader-election.sh` with `unclean` option to trigger the unclean leader election immediately if needed." So turning it on does not elect anything at once; the controller looks for leaderless partitions it may now fix every few minutes, or when told.

`kafka-leader-election.sh` tells it. Asked for an unclean election on `pair`, which has a live leader, it does nothing:

```console runnable
$ kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type unclean --topic pair --partition 0
Valid replica already elected for partitions pair-0
```

- **`--election-type`**: `preferred` or `unclean`.
- **`--topic`** and **`--partition`**: one partition. **`--all-topic-partitions`** asks for every partition instead, and **`--path-to-json-file`** reads a list of them from a file.

An unclean election only acts on a partition with no leader. Here node 2 leads, so the tool answers that a valid replica is already elected. On a real outage, with the ISR's members gone and an out-of-sync replica alive, the same command makes that replica the leader at once, and the table above happens. [[a-three-node-cluster]] runs an outage drill end to end.

The other topic needs node 3 back, which ends the outage the right way:

```console runnable
$ klab start 3
node 3 started

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic lonely,pair | grep Partition:
	Topic: lonely	Partition: 0	Leader: 3	Replicas: 3	Isr: 3	Elr: 	LastKnownElr: 
	Topic: pair	Partition: 0	Leader: 2	Replicas: 3,2	Isr: 2,3	Elr: 	LastKnownElr: 
```

`lonely` is led by node 3 again, elected from its ELR, and its `Elr` and `LastKnownElr` are empty. Node 3 caught up on `pair` and rejoined its ISR; if `pair` still shows `Isr: 2`, run the describe again.

## Preferred leader elections

The other election type is the everyday one. After a broker restarts, its partitions are led by others, and the cluster is unbalanced until leadership moves back to the **preferred** replicas, the first in each list. `pair` shows it already: its preferred leader is node 3, and node 2 leads. A topic with three partitions makes it plainer:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic pref --replica-assignment 1:2:3,2:3:1,3:1:2
Created topic pref.

$ klab kill 1
node 1 stopped

$ klab start 1
node 1 started

$ kafka-topics.sh --bootstrap-server localhost:9192 --describe --topic pref | grep Partition:
	Topic: pref	Partition: 0	Leader: 2	Replicas: 1,2,3	Isr: 1,2,3	Elr: 	LastKnownElr: 
	Topic: pref	Partition: 1	Leader: 2	Replicas: 2,3,1	Isr: 1,2,3	Elr: 	LastKnownElr: 
	Topic: pref	Partition: 2	Leader: 3	Replicas: 3,1,2	Isr: 1,2,3	Elr: 	LastKnownElr: 
```

Node 2 leads two partitions and node 1 none, though node 1 is back in every ISR (if it is not yet, run the describe again). Move leadership back:

```console runnable
$ kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --all-topic-partitions
Successfully completed leader election (PREFERRED) for partitions pref-0, pair-0

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic pref | grep Partition:
	Topic: pref	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2,3	Elr: 	LastKnownElr: 
	Topic: pref	Partition: 1	Leader: 2	Replicas: 2,3,1	Isr: 1,2,3	Elr: 	LastKnownElr: 
	Topic: pref	Partition: 2	Leader: 3	Replicas: 3,1,2	Isr: 1,2,3	Elr: 	LastKnownElr: 
```

The reply names the partitions it moved: `pref-0`, back to node 1, and `pair-0`, back to node 3, its preferred replica since the first section. With `--all-topic-partitions` the controller leaves out the partitions already led by their preferred replica; asked about one partition by name, as with `--topic pair --partition 0` above, the tool answers "Valid replica already elected" for it instead. A preferred election only moves leadership to the preferred replica if it is in the ISR; it never loses data. Each node leads one `pref` partition again.

You rarely need to run it. With `auto.leader.rebalance.enable=true`, the default, the controller does the same every `leader.imbalance.check.interval.seconds`, 300, so if you were slow it may have done it already, and the reply lists fewer partitions or none. Operators run it by hand after a rolling restart, so as not to wait, or set the option to false and do it themselves at a quiet time.

```mistakes
- **Turning on `unclean.leader.election.enable` cluster-wide to make an outage go away.** Every partition that elects uncleanly loses what its in-sync replicas had and the new leader did not; set it per topic, on data you can lose.
- **Expecting the setting to act at once in KRaft.** The controller applies it on its periodic pass; `kafka-leader-election.sh --election-type unclean` applies it now.
- **Fearing a preferred election.** It only moves leadership to an in-sync replica, so it loses nothing; clients see a short leader change.
- **Hoping an election can save a replication-factor-1 topic.** There is nothing to elect; only the broker coming back helps.
```

## How others do it

Kafka's replication is an ISR per partition: the leader waits for every caught-up replica, and the set shrinks around slow or dead ones. Most systems built since use a **majority quorum** (Raft) instead, and the cloud services replicate for you.

- **RabbitMQ quorum queues** are "a durable, replicated queue based on the Raft consensus algorithm". A publisher confirm is sent "once a published message has been successfully replicated to a quorum of members", and "a quorum queue requires a quorum of the declared nodes to be available to function"; the default is 3 members ([RabbitMQ](https://www.rabbitmq.com/docs/quorum-queues)). Rejoining members "resume log replication at the point they left off". If a majority is lost for good, the queue must be force-deleted and recreated. Classic mirrored queues, which behaved more like an ISR, were removed in 4.0.
- **Redpanda** speaks the Kafka protocol but replicates with Raft: "every topic partition forms a Raft group", and with `acks=all` a write is acknowledged once "a majority of its replicas" have it ([Redpanda docs, vendor documentation](https://docs.redpanda.com/current/get-started/architecture/)). There is no ISR, and Redpanda's topic properties have no `min.insync.replicas`: the majority is the minimum. Three replicas survive one failure without losing acknowledged data and stay writable, where Kafka with RF 3 and min ISR 2 does the same. Losing two of three stops a Redpanda partition until a majority returns, or until an operator runs a forced partition recovery, which promotes the best remaining replica and, like Kafka's unclean election, "allows some potential data loss" ([Redpanda forced partition recovery](https://docs.redpanda.com/current/manage/cluster-maintenance/partition-recovery/)).
- **Pulsar** splits serving from storage. Brokers are stateless, and each topic's data is a series of BookKeeper **ledgers** written to storage nodes called bookies ([Pulsar](https://pulsar.apache.org/docs/next/concepts-architecture-overview/)). Three numbers per namespace set it: the **ensemble** size E, the bookies a ledger is spread over; the **write quorum** Qw, the copies of each entry; and the **ack quorum** Qa, "acks to wait for before a write is considered completed" (`pulsar-admin namespaces set-persistence my-tenant/my-ns -e 3 -w 3 -a 2`, [persistence policies](https://pulsar.apache.org/docs/next/administration-zk-bk/)). When a broker fails, the ledger it was writing goes through a recovery that settles its last entry and is then read-only, and the topic's new owner writes to a new ledger, so no copy of the data is elected leader.
- **NATS JetStream** gives each stream its own Raft group, with one to five replicas (`R1` to `R5`, three being the production floor); "the write is acknowledged only once a majority hold it", and without a majority "the stream stops accepting new messages until a server comes back" ([NATS](https://docs.nats.io/running-a-nats-service/configuration/clustering/jetstream_clustering)). `R1`, the default, has no failover.
- **Redis** replicates asynchronously. `WAIT n` blocks a client until n replicas have its writes, but "acknowledged writes can still be lost during a failover", and `min-replicas-to-write` only bounds the window ([Redis](https://redis.io/docs/latest/operate/oss_and_stack/management/replication/)). Redis Streams inherit that.
- **The cloud services** decide for you. Kinesis Data Streams "synchronously replicates data across three Availability Zones" ([Kinesis FAQ](https://aws.amazon.com/kinesis/data-streams/faqs/)). Pub/Sub acknowledges a publish once it is on at least ⌈N/2⌉ of N clusters, on ⌈M/2⌉ of M disks in each ([Pub/Sub architecture](https://docs.cloud.google.com/pubsub/architecture)). Event Hubs spreads a namespace over failure domains, and over three availability zones in regions that have them ([Event Hubs](https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-availability-and-consistency)). None has a replication factor or an unclean election to set.

| | Model | A write is acknowledged when | Copies to survive f losses | When the copies are lost |
| --- | --- | --- | --- | --- |
| Kafka | leader + ISR per partition | every ISR member has it, and the ISR is at least `min.insync.replicas` | f+1 (with min ISR to keep the ISR from shrinking to one) | offline; elect from the ELR; or an unclean election if allowed |
| RabbitMQ quorum queue | Raft per queue | a majority of members have it | 2f+1 | unavailable; force-delete and recreate |
| Redpanda | Raft per partition | a majority (with `acks=all`) | 2f+1 | unavailable until a majority returns, or a forced recovery that may lose data |
| Pulsar | BookKeeper ledgers, stateless brokers | Qa of the Qw bookies have it | Qa ≥ f+1 | new ledgers go to live bookies; old entries need a bookie that has them |
| NATS JetStream | Raft per stream, R1 to R5 | a majority of replicas | 2f+1, at most R5 | the stream stops taking writes |
| Redis | async primary-replica | the primary has it (`WAIT` to wait for replicas) | no guarantee | failover may drop acknowledged writes |
| Kinesis, Pub/Sub, Event Hubs | managed, across zones | the service has it in several zones | not yours to set | the provider's problem, within its SLA |

**When you would pick it:**

- **Kafka** when you want to choose, per topic, between availability and durability (RF, `min.insync.replicas`, `acks`, unclean election), and to survive f losses with f+1 copies rather than 2f+1.
- **RabbitMQ quorum queues, NATS JetStream or Redpanda** when you want the simpler majority rule with no setting to get wrong, and accept 2f+1 copies; Redpanda keeps your Kafka clients.
- **Pulsar** when you want storage to scale apart from brokers and to tune copies and acks per namespace.
- **Redis** when speed matters more than every write surviving a failover.
- **A cloud service** when you would rather not run replication at all and the provider's zones and limits fit.

## Practice

```quiz
id: ue-tradeoff
question: What does unclean.leader.election.enable=true trade?
options:
  - Throughput for latency
  - text: Consistency for availability; a replica that is behind may lead, and what it missed is lost
    correct: true
  - Disk for memory
  - Nothing; it only speeds up elections
explain: The design page calls it a tradeoff between availability and consistency.
```

```quiz
id: ue-default
question: What is the default of unclean.leader.election.enable since Kafka 0.11?
options:
  - 'true'
  - text: 'false'
    correct: true
  - It depends on the replication factor
  - It is not a setting in KRaft
explain: Kafka waits for an in-sync replica by default.
```

```quiz
id: ue-kraft
question: In KRaft, you turn unclean.leader.election.enable on for a topic whose partition has no leader. When is a leader elected?
options:
  - At once
  - text: On the controller's periodic pass, or at once with kafka-leader-election.sh --election-type unclean
    correct: true
  - Only after a broker restart
  - Never; it only applies to new topics
explain: The broker configs page says the periodic thread runs every 5 minutes by default.
```

```quiz
id: ue-preferred
question: What can a preferred leader election lose?
options:
  - The records the old leader had not replicated
  - text: Nothing; it only moves leadership to the preferred replica if it is in the ISR
    correct: true
  - Consumer offsets
  - The records above the high watermark on the preferred replica
explain: Every ISR member has every committed record.
```

```quiz
id: ue-raft
question: How many replicas does a Raft-based system such as Redpanda or a RabbitMQ quorum queue need to survive two failures and keep accepting writes?
options:
  - 3
  - text: 5
    correct: true
  - 2
  - 4
explain: A majority of the replicas must remain, so 2f+1 = 5.
```

```quiz
id: ue-pulsar
question: In Pulsar, which number says how many copies must acknowledge an entry before the write completes?
options:
  - The ensemble size E
  - The write quorum Qw
  - text: The ack quorum Qa
    correct: true
  - The replication factor
explain: E ≥ Qw ≥ Qa; Qa must be at least 2 to tolerate one bookie failure safely.
```

```task
id: ue-rebalance
title: Put the leaders back
goal: |
  Node 1 was restarted, and the topic `pref` is no longer led by its preferred replicas. Move the leadership of every partition of `pref` back to its preferred replica, without changing the replica lists.
setup: |
  @include shared/cluster.sh
  cluster_up
  ctopic pref --replica-assignment 1:2:3,2:3:1,3:1:2
  klab kill 1 >/dev/null
  klab start 1 >/dev/null
  i=0
  while [ "$i" -lt 60 ] && [ -n "$(kafka-topics.sh --bootstrap-server $B3 --describe --topic pref --under-replicated-partitions 2>/dev/null)" ]; do
    i=$((i + 1)); sleep 1
  done
hints:
  - "`kafka-leader-election.sh` with `--election-type preferred`."
  - "`--all-topic-partitions`, or `--topic pref --partition N` for each partition."
checks:
  - name: the replica lists are unchanged
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic pref 2>/dev/null | awk '/Partition:/ {print $8}'
    expect: |
      1,2,3
      2,3,1
      3,1,2
  - name: every partition is led by its first replica
    run: 'kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic pref 2>/dev/null | awk ''/Partition:/ {split($8, r, ","); if ($6 != r[1]) bad = 1} END {print bad ? "no" : "yes"}'''
    expect: "yes"
    within: 30
solution: |
  kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --all-topic-partitions
```

```task
id: ue-allow
title: Unclean for one topic only
goal: |
  The topic `scratch` holds data the team can afford to lose and must come back fast after an outage. Allow unclean leader elections for `scratch` alone, leaving the cluster-wide default as it is.
setup: |
  @include shared/cluster.sh
  cluster_up
  ctopic scratch --partitions 1 --replication-factor 3
  kafka-configs.sh --bootstrap-server $B3 --alter --entity-type brokers --entity-default --delete-config unclean.leader.election.enable >/dev/null 2>&1 || true
hints:
  - "`kafka-configs.sh --alter --entity-type topics --entity-name scratch --add-config ...`"
checks:
  - name: scratch allows unclean elections
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic scratch 2>/dev/null | grep -o 'unclean.leader.election.enable=[a-z]*'
    expect: unclean.leader.election.enable=true
  - name: the cluster-wide default is not set
    run: kafka-configs.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --entity-type brokers --entity-default 2>/dev/null | grep -c unclean
    expect: "0"
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name scratch --add-config unclean.leader.election.enable=true
```

## Back to one node

```console runnable
$ klab stop
stopped
```

This was the last lesson on the cluster's replication. [[a-three-node-cluster]] builds a cluster by hand and runs the failures end to end.
