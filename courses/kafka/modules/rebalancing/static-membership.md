---
id: static-membership
title: Static membership and observing rebalances
summary: "A consumer with a group.instance.id is a static member: it does not leave the group when it closes, and if it comes back with the same id within the session timeout it gets its old partitions with no rebalance at all. Restart a static member and watch the group not notice, see what a duplicate id does under each protocol, gather the ways to observe a rebalance, and compare how RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis Streams, Kinesis, Event Hubs, SQS and Pub/Sub move work between consumers."
minutes: 40
objectives:
  - Make a consumer a static member with `group.instance.id`, and read the `GROUP-INSTANCE-ID` column
  - Restart a static member within the session timeout and show the group did not rebalance
  - Say what happens to a static member that stays away, and pick a session timeout for it under each protocol
  - Say what a duplicate instance id does under the classic and the consumer protocol
  - List where a rebalance shows up, and compare how other systems move work when consumers come and go
sources:
  - title: "Design: static membership"
    url: https://kafka.apache.org/44/design/design/
  - title: "KIP-345: Introduce static membership protocol to reduce consumer rebalances"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-345%3A+Introduce+static+membership+protocol+to+reduce+consumer+rebalances
  - title: "KIP-848: static membership in the consumer protocol"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-848%3A+The+Next+Generation+of+the+Consumer+Rebalance+Protocol
  - title: "Consumer configs: group.instance.id, max.poll.interval.ms"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "Broker configs: group.max.session.timeout.ms, group.consumer.max.session.timeout.ms"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "GroupMetadataManager.java (4.4.0): static member log lines"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/group-coordinator/src/main/java/org/apache/kafka/coordinator/group/GroupMetadataManager.java
  - title: "ConsumerGroupCommand.java (4.4.0): the GROUP-INSTANCE-ID column"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/group/ConsumerGroupCommand.java
---

## A member that keeps its name

Every member so far was **dynamic**: it got a new member id each time it started, so a restart looked to the group like one member leaving and a stranger joining, two changes, one or two rebalances. The design page: the ids the coordinator hands out "are ephemeral and will change when members restart and rejoin", and this "dynamic membership" "can cause a large percentage of tasks re-assigned to different instances during administrative operations such as code deploys, configuration updates and periodic restarts". For an application that keeps state per partition, a cache, a local store, a Kafka Streams state directory, each reassignment means rebuilding that state.

A **static member** gives itself a name. The consumer setting **`group.instance.id`** is "A unique identifier of the consumer instance provided by the end user"; if it is set, "the consumer is treated as a static member, which means that only one instance with this ID is allowed in the consumer group at any time." With persistent ids, the design page says, "Group membership remains unchanged based on those ids, thus no rebalance will be triggered." KIP-345 spells out the two rules that make it work:

- A static member does not leave on close: a "consumer with `group.instance.id` set will not send leave group request when they go offline". The group keeps its partitions for it until its session times out.
- When it comes back with the same instance id within the session timeout, the "broker will return the cached assignment back to the member, without doing any rebalance."

So a rolling restart of static members, each back within the session timeout, costs the group no rebalance at all. The cost moves elsewhere: while a static member is down, its partitions are not read, and if it never comes back, the group notices only after the session timeout. The consumer configs page adds that when a static member runs past `max.poll.interval.ms`, its "partitions will not be immediately reassigned. Instead, the consumer will stop sending heartbeats and partitions will be reassigned after expiration of the session timeout". KIP-345 advises a session timeout "large enough so that broker side will not trigger rebalance too frequently": long enough to cover a restart.

The usual instance id is something that survives a restart and is unique per instance: a Kubernetes StatefulSet's pod name (`orders-0`, `orders-1`), a host name, a slot number. For Kafka Streams, the design page asks for one unique id per `KafkaStreams` instance, however many threads it runs.

## Restart without a rebalance

Two static members of `kiosk`, one with its process id kept:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic sm-orders --partitions 2
Created topic sm-orders.

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic sm-orders --group kiosk --command-property group.instance.id=kiosk-1 --timeout-ms 300000 > /dev/null 2>&1 &

$ k1=$!

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic sm-orders --group kiosk --command-property group.instance.id=kiosk-2 --timeout-ms 300000 > /dev/null 2>&1 &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group kiosk --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group kiosk --members

GROUP           CONSUMER-ID                                  GROUP-INSTANCE-ID HOST            CLIENT-ID        #PARTITIONS     
kiosk           kiosk-2-952a42dc-3cd8-4cdb-90aa-633e61d9768d kiosk-2           /127.0.0.1      console-consumer 1               
kiosk           kiosk-1-28d27e49-38be-411a-998d-ee1582290db3 kiosk-1           /127.0.0.1      console-consumer 1               

$ grep -c 'Stabilized group kiosk generation' /var/log/kafka/server.log
1
```

`--members` prints a **`GROUP-INSTANCE-ID`** column, third, after `CONSUMER-ID`, only when at least one member has an instance id. The **`CONSUMER-ID`** is still made fresh at each start, here from the instance id and a UUID, `kiosk-1-28d27e49-...`; the instance id is what persists. The group has stabilized once: both members joined inside the first rebalance's initial delay.

Stop `kiosk-1` with `SIGTERM`, a clean close, and look at once:

```console runnable
$ kill $k1; wait $k1

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group kiosk --members

GROUP           CONSUMER-ID                                  GROUP-INSTANCE-ID HOST            CLIENT-ID        #PARTITIONS     
kiosk           kiosk-2-952a42dc-3cd8-4cdb-90aa-633e61d9768d kiosk-2           /127.0.0.1      console-consumer 1               
kiosk           kiosk-1-28d27e49-38be-411a-998d-ee1582290db3 kiosk-1           /127.0.0.1      console-consumer 1               
```

`kill $k1; wait $k1` sends the signal and waits for that one process to end. The consumer closed and sent no `LeaveGroup`: the group still lists `kiosk-1` with its partition. Start it again, within the 45-second session timeout:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic sm-orders --group kiosk --command-property group.instance.id=kiosk-1 --timeout-ms 300000 > /dev/null 2>&1 &

$ k1=$!

$ w=0; until grep -q 'groupInstanceId=kiosk-1 and unknown member id joins group kiosk in Stable state' /var/log/kafka/server.log || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ grep -E 'group kiosk|Static member' /var/log/kafka/server.log | grep -E 'Static|Stabilized|Preparing'
[2026-11-14 18:45:15,253] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=45] Static member with groupInstanceId=kiosk-2 and unknown member id joins group kiosk in Empty state. Created a new member id kiosk-2-952a42dc-3cd8-4cdb-90aa-633e61d9768d for this member and added to the group. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:45:15,254] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=45] Preparing to rebalance group kiosk in state PreparingRebalance with old generation 0 (reason: Adding new member kiosk-2-952a42dc-3cd8-4cdb-90aa-633e61d9768d with group instance id kiosk-2; client reason: rebalance failed due to NotCoordinatorException). (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:45:15,260] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=45] Static member with groupInstanceId=kiosk-1 and unknown member id joins group kiosk in PreparingRebalance state. Created a new member id kiosk-1-28d27e49-38be-411a-998d-ee1582290db3 for this member and added to the group. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:45:21,261] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=45] Stabilized group kiosk generation 1 with 2 members. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:45:26,163] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=45] Static member with groupInstanceId=kiosk-1 and unknown member id joins group kiosk in Stable state. Replacing previously mapped member kiosk-1-28d27e49-38be-411a-998d-ee1582290db3 with this groupInstanceId. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:45:26,164] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=45] Static member which joins during Stable stage and doesn't affect the selected protocol will not trigger a rebalance. (org.apache.kafka.coordinator.group.GroupMetadataManager)

$ grep -c 'Stabilized group kiosk generation' /var/log/kafka/server.log
1
```

The `until` loop waits for the broker to log the comeback, giving up after 60 tries. The first four lines are the group's start. A static member's first join is added at once, **`Created a new member id ... and added to the group`**, without the round trip a dynamic member makes for its id. The client reason, **`rebalance failed due to NotCoordinatorException`**, is `kiosk-2` retrying after its first try reached the coordinator before this freshly reset node's `__consumer_offsets` had loaded, as in the second lesson's log. The rebalance took six seconds, not three: `kiosk-1` joined during the initial delay, so the coordinator waited one more delay for anyone else.

Then the restart. The coordinator found `kiosk-1` in its table, **replaced the previously mapped member** id with the new one, handed back the cached assignment, and logged that it **will not trigger a rebalance**. That last line names no group, which is why the `grep` looks for `Static member` as well as `group kiosk`. Still one "Stabilized" line: generation 1 throughout. `kiosk-2` never heard about any of it.

Now stop `kiosk-1` and stay away:

```console runnable
$ kill $k1; wait $k1

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group kiosk --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ grep -w kiosk /var/log/kafka/server.log | grep -E 'failed|Stabilized' | tail -n 2
[2026-11-14 18:46:12,167] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=45] Member kiosk-1-b2aeea8d-e207-46c9-a580-9cc08ce1f629 in group kiosk has failed, removing it from the group. (org.apache.kafka.coordinator.group.GroupMetadataManager)
[2026-11-14 18:46:12,312] INFO [GroupCoordinator id=1 topic=__consumer_offsets partition=45] Stabilized group kiosk generation 2 with 1 members. (org.apache.kafka.coordinator.group.GroupMetadataManager)
```

The loop takes about 45 seconds, inside its 60 tries: a static member that does not come back is removed only when its session expires, and only then does `kiosk-2` get its partition, in **generation 2** with 1 member. The failed member's id, `kiosk-1-b2aeea8d-...`, is the one it was given when it came back. That is the bargain. Stop the last one:

```console runnable
$ pkill -f 'group.instance.id=kiosk-2'

$ wait
```

`pkill -f` matches against each process's full command line, so it finds the consumer started with `group.instance.id=kiosk-2`.

## Choosing the session timeout

A static member's session timeout is the longest restart the group can absorb without a rebalance, and also the longest its partitions go unread if it dies. Under the two protocols the room differs:

- **Classic**: the member sets `session.timeout.ms`, which the broker allows up to `group.max.session.timeout.ms`, 1800000 (30 minutes) by default. A minute or two covers most restarts.
- **Consumer protocol**: the broker sets it, `group.consumer.session.timeout.ms` (45000), and a per-group `consumer.session.timeout.ms` may raise it only up to `group.consumer.max.session.timeout.ms`, 60000 by default. A restart that takes longer than a minute costs a rebalance unless the broker's limit is raised.

In the consumer protocol a static member's close is not silent, either: KIP-848 has it send its heartbeat with member epoch **-2**, a temporary leave, which "signals to the group coordinator that the member left but will rejoin within the session timeout. When the member rejoins with the same instance ID, the group coordinator replaces the old member by the new member and gives back its current assignment." The broker logs both halves: "Static member ... with instance id ... temporarily left the consumer group" and "Static member with instance id ... re-joins the consumer group using the consumer protocol. Created a new member ... to replace the existing member ...". A dynamic member leaves with epoch -1, for good.

## Two instances, one id

Instance ids must be unique. Run two processes with the same one and the protocols differ:

- **Classic**: the newcomer takes the id over, as in the restart above, and the old process is fenced. Its next heartbeat or commit fails with `FENCED_INSTANCE_ID`, the consumer throws `FencedInstanceIdException`, and it stops. The design page: "If you accidentally configure duplicate ids for different instances, a fencing mechanism on broker side will inform your duplicate client to shutdown immediately", and KIP-345 has the client "immediately fail itself to inform end user that there is a configuration bug". If both keep restarting, they take turns fencing each other.
- **Consumer protocol**: the newcomer is refused while the old member is alive, with `UNRELEASED_INSTANCE_ID`, "as long as the previous member is still present". The broker logs "Static member ... with instance id ... cannot join the group because the instance id is owned by member ...".

Either way, a duplicate is a deployment bug: two replicas configured with the same name.

## Observing rebalances

Everything this module looked at, in one place:

| Where | What it shows |
| --- | --- |
| `kafka-consumer-groups.sh --describe --state` | the state: `Stable`, or `PreparingRebalance` / `CompletingRebalance` (classic), `Assigning` / `Reconciling` (consumer); the assignor; the member count |
| `--state --verbose` | the group epoch and target assignment epoch (consumer protocol) |
| `--members --verbose` | each member's partitions, current and target epochs and assignments, `GROUP-INSTANCE-ID`, and `UPGRADED` in a mixed group |
| `--describe` with stderr | "Warning: Consumer group 'g' is rebalancing." while it is |
| the broker's `server.log` | classic: "Preparing to rebalance ... (reason: ...)", "Stabilized group ... generation N", members failing and leaving; consumer protocol: joins, "Computed a new target assignment for epoch N", fencing, conversions |
| the consumer's log at INFO | classic: joins and syncs with their generation, "Revoke previously assigned partitions", "Adding newly assigned partitions", "Updating assignment with"; consumer protocol: member state transitions and "Reconciling assignment with local epoch N" |

Two patterns are worth recognising. A group whose generation or epoch climbs every few minutes with no deploy has a member that keeps losing its session or its poll deadline: the broker's reason text names it. And a group stuck in `PreparingRebalance` is waiting for a classic member to rejoin, which a member can do only from `poll()`: one busy member holds up all the others for up to its `max.poll.interval.ms`. The consumer also reports rebalance metrics, which [[monitoring]] collects.

```mistakes
- **Giving every replica the same group.instance.id.** They fence each other; the id must be unique per instance.
- **Using a random or per-start group.instance.id.** It must survive the restart, or the member is a stranger each time.
- **Expecting a static member's partitions to move at once when it dies.** They wait for the session timeout.
- **Planning five-minute restarts under the consumer protocol.** The broker caps the session timeout at 60 s by default.
- **Reading a climbing generation as normal.** Outside deploys, it means a member keeps dropping out.
```

## How others do it

Every system that spreads work over consumers has to decide what happens when a consumer joins or disappears. Kafka's answer is a group-wide assignment of whole partitions, recomputed on every change, which is why it needs rebalances, and why so much of this module is about making them cheaper. Systems that hand out messages one at a time have little to rebalance; systems that hand out partitions or shards face the same problem with other machinery.

| System | Who decides who reads what | When a consumer joins or leaves | Keeping a reader across restarts |
| --- | --- | --- | --- |
| Kafka, classic | a member (the leader) with a client-side assignor, via the coordinator | a rebalance of the whole group; eager stops everyone, cooperative only what moves | static membership, `group.instance.id` |
| Kafka, consumer protocol | the coordinator, with `uniform` or `range` | each member reconciles on its own; only moved partitions pause | static membership, epoch -2 on leave |
| Redpanda | the same Kafka protocol, client-driven assignment | as Kafka classic | as Kafka |
| RabbitMQ queues | nobody: each message goes to some attached consumer | nothing to rebalance; unacked messages are requeued | single active consumer: one reads, the next takes over |
| NATS JetStream | nobody for a shared pull consumer; the server hands each message to one waiting pull | nothing to rebalance; unacked messages come back after the ack wait | priority groups: one pinned client, standbys take over |
| Pulsar | the broker: per partition (failover) or per key hash range (Key_Shared) | the broker reassigns partitions or hash ranges | consumer priority and name order (failover) |
| Redis Streams | nobody: each entry goes to the consumer that asked | nothing to rebalance; a dead consumer's pending entries are claimed | consumer names are the client's own |
| Kinesis (KCL) | workers taking leases in a DynamoDB table | another worker takes the lease; KCL 3 moves leases by CPU load | the checkpoint in the lease |
| Event Hubs | event processors claiming ownership in a checkpoint store | others claim the partitions of a processor that stopped updating | the checkpoint per partition |
| SQS, Pub/Sub | nobody: any consumer receives | nothing to rebalance | not needed |

What the rows say:

- **Redpanda** speaks Kafka's group protocol, so everything in this module, the assignors, cooperative rebalancing and static membership included, applies unchanged. Its docs, a vendor source, describe assignment as "entirely client driven", the classic protocol ([[consumer-groups]] quoted them). The docs read for this module do not say whether it supports KIP-848's consumer protocol; [[redpanda-compared]] checks it hands-on.
- **RabbitMQ** queues have no assignment to recompute: consumers attach to a queue and each message goes to one of them, round-robin among those of the same priority ([consumers](https://www.rabbitmq.com/docs/consumers)). A consumer joining or leaving changes nothing for the others, and a disconnected consumer's unacked messages are requeued. When order matters, **single active consumer**, "enabled when declaring a queue, with the `x-single-active-consumer` argument set to `true`", lets only one consumer read, and when it goes "another consumer is selected as the active one". On a quorum queue a newly attached consumer with a higher priority takes over, and only "when all messages are acknowledged", so the handover never splits in-flight work. That is Kafka's one-reader-per-partition, per queue.
- **NATS JetStream** has many workers bound to one pull consumer, "a pool of workers sharing one cursor" ([consumers](https://docs.nats.io/nats-concepts/jetstream/consumers)): any worker can take any message, so a worker joining or leaving rebalances nothing. For one active reader with standbys, **priority groups** pin one client: "The server picks one waiting pull and pins it", and "if the pinned client stops pulling ... the server pins a standby instead" ([priority groups](https://docs.nats.io/learn/jetstream/priority-groups)). The overflow policy lets standbys help only once a backlog builds up.
- **Pulsar** decides on the broker, like KIP-848. In a **failover** subscription, "a master consumer is picked for ... each partition of a partitioned topic", with consumers sorted "by priority and lexicographical order of consumer name", so naming consumers is Pulsar's static membership. When the master disconnects, its unacknowledged and later messages go to the next consumer, which "may lead to message duplication or out-of-order". In **Key_Shared**, keys are hashed onto consumers; when consumers join, a key's consumer can change, but "only after all unacknowledged messages for a particular key are acknowledged", which keeps per-key order: the same revoke-before-assign rule as KIP-848's reconciliation, per key ([subscriptions](https://pulsar.apache.org/docs/next/concepts-messaging/)).
- **Redis Streams** consumer groups never assign anything: each `XREADGROUP` takes the next entries for whichever consumer asked, so there is nothing to rebalance. The cost is the other way round: a consumer that dies leaves its pending entries behind until another claims them, which the Redis course's consumer groups module covers.
- **Kinesis Data Streams** with the KCL is the closest relative. A **lease** binds a shard to a worker, "Each shard is bound to only one worker by a lease at any given time", and "When a worker stops holding a lease due to stopping or failing, KCL assigns another worker to take the lease" ([KCL concepts](https://docs.aws.amazon.com/streams/latest/dev/kcl-concepts.html)). The leases live in a DynamoDB table with a **`leaseOwner`** and a **`leaseCounter`** that "increases if the lease ownership is transferred to another worker". KCL 3 balances by load rather than by count: if "some workers are showing higher CPU utilization rates compared to others, it will reassign leases among workers" ([lease tables](https://docs.aws.amazon.com/streams/latest/dev/kcl-dynamoDB.html)).
- **Azure Event Hubs** puts the group's state in a **checkpoint store** instead of a coordinator. Each event processor "claims ownership of partitions by adding or updating an entry in a checkpoint store", and others "detect the failure by looking at the last modified time" and take its partitions over; the store "guarantees that only one of the instances succeeds in claiming ownership of a partition" ([load balancing](https://learn.microsoft.com/en-us/azure/event-hubs/event-processor-balance-partition-load)). Event Hubs also speaks the Kafka protocol, and a Kafka client on that endpoint uses Kafka's groups.
- **SQS and Pub/Sub** have no partitions to assign: any consumer receives any message, with a visibility timeout or an ack deadline doing the work a session timeout does in Kafka ([[consumer-groups]] covered both).

The pattern: rebalancing is the price of partitioned consumption. Kafka, Redpanda, Pulsar's failover mode, Kinesis and Event Hubs give whole partitions or shards to one reader each, which keeps order and makes progress one number per partition, so they must move partitions when readers come and go, carefully, so that no partition has two readers. RabbitMQ, NATS JetStream, Redis Streams, SQS and Pub/Sub track each message, so a reader joining or leaving moves nothing, at the cost of per-message state and no order across readers. Kafka's share groups ([[share-groups]]) bring that second style to Kafka.

When you would pick each, for this problem:

- **Kafka with the consumer protocol and static members** when you need per-partition order and state, and want deploys that do not stop the group.
- **Pulsar** when the broker should place readers, by partition or by key, and you want key order without fixed partitions per consumer.
- **Kinesis with the KCL** or **Event Hubs** for the same partition-per-reader model as a managed service, with leases or ownership records you can inspect.
- **RabbitMQ, NATS JetStream, SQS or Pub/Sub** when tasks are independent and workers come and go all the time: nothing to rebalance.
- **RabbitMQ single active consumer or NATS pinned clients** when one queue needs exactly one reader at a time with a warm standby.

## Practice

```quiz
id: sm-what
question: What does setting group.instance.id change when the consumer restarts within the session timeout?
options:
  - It keeps the same member id
  - text: The coordinator gives it back its cached assignment, with no rebalance
    correct: true
  - It commits its offsets before closing
  - It gets the partitions of every other member
explain: The member id is new; the instance id is what the coordinator matches.
```

```quiz
id: sm-leave
question: A static member is shut down cleanly and does not come back. When does the group give its partitions to another member?
options:
  - At once, when it sends LeaveGroup
  - text: When its session times out, since a static member sends no leave request on close
    correct: true
  - After max.poll.interval.ms
  - Never
explain: The partitions wait for it; that is the point and the cost.
```

```quiz
id: sm-cap
question: A group uses the consumer protocol with static members, and a restart takes 90 seconds. Brokers have default settings. What happens?
options:
  - text: The session (45 s, at most 60 s by default) expires first, so the group rebalances anyway
    correct: true
  - Nothing, static members never cause rebalances
  - The member is refused when it comes back
  - The member's session.timeout.ms of 120000 covers it
explain: Under the consumer protocol the broker's group.consumer.max.session.timeout.ms caps the session; a consumer-protocol client cannot even set session.timeout.ms, it refuses to start with it.
```

```quiz
id: sm-dup-classic
question: Under the classic protocol, two running processes use group.instance.id=web-1 in the same group. What happens?
options:
  - They share its partitions
  - The second is refused at join
  - text: The newest takes the id over, and the older one is fenced with FencedInstanceIdException
    correct: true
  - The group splits in two
explain: Under the consumer protocol the newcomer is the one refused, with UNRELEASED_INSTANCE_ID.
```

```quiz
id: sm-others-pulsar
question: Which system decides on the broker which consumer reads each partition, much as KIP-848 does?
options:
  - RabbitMQ classic queues
  - text: Pulsar, with failover subscriptions
    correct: true
  - Amazon SQS
  - Redis Streams
explain: Pulsar picks a master consumer per partition, by priority and consumer name.
```

```quiz
id: sm-others-kcl
question: In the Kinesis Client Library, what plays the role of Kafka's group coordinator and its assignment?
options:
  - text: A lease table in DynamoDB, with one lease per shard held by one worker
    correct: true
  - The Kinesis service pushes shards to workers
  - Each worker reads every shard
  - A ZooKeeper ensemble
explain: Workers take over leases that are no longer held; KCL 3 also moves them by CPU load.
```

```task
id: sm-restart
title: Restart a member without a rebalance
goal: |
  The topic `sm-tills` has 2 partitions. Start two console consumers in the group `tills` as static members `till-1` and `till-2`, in the background and bounded with `--timeout-ms`. Once the group is `Stable` with 2 members, stop `till-1` cleanly and start it again, well within the session timeout, so that the group does not rebalance. Then save `kafka-consumer-groups.sh --describe --group tills --members` to `~/lab/rebalancing/tills.txt`.
setup: |
  @include shared/reset.sh
  stop_consumers
  mkdir -p /home/learner/lab/rebalancing
  rm -f /home/learner/lab/rebalancing/tills.txt
  drop_group tills
  fresh_topic sm-tills 2
hints:
  - "`--command-property group.instance.id=till-1`, and keep its process id with `t=$!`."
  - "`kill $t; wait $t` stops it cleanly; then start the same command again."
  - "Before saving, wait until the broker's log has `groupInstanceId=till-1 and unknown member id joins group tills in Stable state`."
checks:
  - name: tills.txt lists both instance ids
    run: grep -o 'till-[12] ' /home/learner/lab/rebalancing/tills.txt | sort -u | tr -d ' ' | tr '\n' ' '
    expect: "till-1 till-2"
  - name: both members own a partition
    run: awk '$1=="tills" {print $NF}' /home/learner/lab/rebalancing/tills.txt
    expect: |
      1
      1
  - name: till-1 came back after the group's last rebalance, and none followed
    run: cat /var/log/kafka/server.log.* /var/log/kafka/server.log 2>/dev/null | awk '/Stabilized group tills generation/ {s=NR} /groupInstanceId=till-1 and unknown member id joins group tills in Stable state/ {r=NR} END {if (s > 0 && r > s) print "no rebalance"; else print "rebalanced"}'
    expect: no rebalance
solution: |
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic sm-tills --group tills --command-property group.instance.id=till-1 --timeout-ms 120000 > /dev/null 2>&1 &
  t=$!
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic sm-tills --group tills --command-property group.instance.id=till-2 --timeout-ms 120000 > /dev/null 2>&1 &
  w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group tills --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  n=$(cat /var/log/kafka/server.log* 2>/dev/null | grep -c 'groupInstanceId=till-1 and unknown member id joins group tills in Stable state')
  kill $t; wait $t
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic sm-tills --group tills --command-property group.instance.id=till-1 --timeout-ms 120000 > /dev/null 2>&1 &
  w=0; until [ "$(cat /var/log/kafka/server.log* 2>/dev/null | grep -c 'groupInstanceId=till-1 and unknown member id joins group tills in Stable state')" -gt "$n" ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group tills --members > ~/lab/rebalancing/tills.txt
```
