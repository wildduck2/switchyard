---
id: unclean-leader-election
title: Unclean leader election
summary: "When every replica that has all the committed records is gone, Kafka must choose: wait, with the partition offline, or elect a replica that is missing records and lose them. unclean.leader.election.enable makes that choice, false by default. On the three-node cluster, leave a partition with one live replica that is behind, see Kafka refuse to elect it, force the election with kafka-leader-election.sh --election-type unclean, and count what was lost when the old leader returns. Then see how eligible leader replicas narrow the cases, and how other systems face the same choice."
minutes: 45
objectives:
  - Explain the choice between consistency and availability when no in-sync replica is left, in the design page's terms
  - Leave a partition offline with a live replica outside the ISR, without ever stopping two of the three combined nodes
  - See the refusal (no leader, failed sends, a failed preferred election) and force an unclean election with `kafka-leader-election.sh`
  - Count the lost records, and see the old leader truncate its log to the new leader's when it returns
  - Set `unclean.leader.election.enable` per topic and for the cluster, and say how eligible leader replicas change when it is needed
  - Compare how Redpanda, RabbitMQ, NATS JetStream, Pulsar, Redis, Kinesis, Pub/Sub, Event Hubs and Amazon MSK handle the loss of every up-to-date copy
sources:
  - title: "Design: unclean leader election, what if they all die?"
    url: https://kafka.apache.org/44/design/design/#unclean-leader-election-what-if-they-all-die
  - title: "Design: availability and durability guarantees"
    url: https://kafka.apache.org/44/design/design/#availability-and-durability-guarantees
  - title: "Broker configs: unclean.leader.election.enable"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Topic configs: unclean.leader.election.enable"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Eligible leader replicas"
    url: https://kafka.apache.org/44/operations/eligible-leader-replicas/
  - title: "Redpanda: node-wise partition recovery (vendor documentation)"
    url: https://docs.redpanda.com/current/manage/cluster-maintenance/nodewise-partition-recovery/
  - title: "RabbitMQ: quorum queues"
    url: https://www.rabbitmq.com/docs/quorum-queues
  - title: "NATS: JetStream clustering"
    url: https://docs.nats.io/running-a-nats-service/configuration/clustering/jetstream_clustering
  - title: "Pulsar: architecture overview"
    url: https://pulsar.apache.org/docs/next/concepts-architecture-overview/
  - title: "Amazon MSK: default configuration"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/msk-default-configuration.html
  - title: "Amazon Kinesis Data Streams FAQs"
    url: https://aws.amazon.com/kinesis/data-streams/faqs/
  - title: "Google Cloud Pub/Sub: architectural overview"
    url: https://docs.cloud.google.com/pubsub/architecture
  - title: "Azure: reliability in Event Hubs"
    url: https://learn.microsoft.com/en-us/azure/reliability/reliability-event-hubs
resources:
  - title: "KIP-966: Eligible Leader Replicas"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-966%3A+Eligible+Leader+Replicas
    kind: spec
    note: The design behind ELR and LastKnownElr, and how it changes what unclean.leader.election.enable does.
  - title: "Redis: replication"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/replication/
    kind: docs
    note: Asynchronous replication, and why a Redis failover can drop acknowledged writes.
---

## What if they all die?

The ISR promise is that a committed record is on every in-sync replica, so any of them can lead without losing it. The design page names the case where that runs out: "If all the nodes replicating a partition die, this guarantee no longer holds" ([design](https://kafka.apache.org/44/design/design/#unclean-leader-election-what-if-they-all-die)). The leader is gone, and the only replicas left, if any, are ones that had fallen out of the ISR and are missing records. There are two things Kafka can do:

1. **Wait** for a replica that was in sync to come back, and keep the partition offline until then. Nothing committed is lost, but nobody can read or write, maybe for hours, and if that replica's disk is gone, for ever.
2. **Elect** the first replica that is alive, in sync or not. The partition is back at once, but every record the new leader did not have is gone, and the old leader throws them away when it returns.

"This is a simple tradeoff between availability and consistency." "By default from version 0.11.0.0, Kafka chooses the first strategy and favor waiting for a consistent replica"; **`unclean.leader.election.enable=true`** allows the second: "Indicates whether to enable replicas not in the ISR set to be elected as leader as a last resort, even though doing so may result in data loss" ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)). It is a broker default and a topic config, so one topic can choose differently from the rest ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)).

[[delivery-guarantees]] gave the other half of the same trade. With `min.insync.replicas` the partition "will only accept writes if the size of the ISR is above a certain minimum" ([design](https://kafka.apache.org/44/design/design/#availability-and-durability-guarantees)), so fewer acknowledged records ever depend on a single copy. Disabling unclean election and raising the minimum are the two settings that favour durability.

## Eligible leader replicas narrow it

"ELR is enabled by default on new clusters starting 4.1": Kafka tracks **eligible leader replicas** (ELR), and the lab's clusters have them (`eligible.leader.replicas.version=1` was in the format output). When the ISR shrinks below `min.insync.replicas`, the replicas that leave it are not forgotten: the controller keeps them in the partition's `Elr` list, because the high watermark cannot move while the ISR is that small, so they still have every committed record. The ELR page gives the order the controller now elects in ([ELR](https://kafka.apache.org/44/operations/eligible-leader-replicas/)):

1. If the ISR is not empty, one of its members.
2. If the ELR is not empty, one of its members that is not fenced.
3. The last known leader, once it is unfenced, which is the old behaviour of waiting.

So with ELR, a partition whose last in-sync replica dies can still elect cleanly a replica that left the ISR earlier, as long as the ISR had dropped below the minimum when it left. KIP-966 also says what the unclean setting does in this design: when only fenced ELR members are left, `true` starts an unclean election and `false` waits for the first of them to return; with no ELR members, `true` elects any unfenced replica and `false` waits for the last known leader. A replica that crashes (an unclean shutdown) is removed from the ELR, since its log may have lost its unflushed tail ([KIP-966](https://cwiki.apache.org/confluence/display/KAFKA/KIP-966%3A+Eligible+Leader+Replicas)). The 4.4 controller also uses the `LastKnownElr` column for the last known leader: when a partition loses its leader with an empty ISR, it records that leader there, and with no ELR member left, that is the replica a `false` setting waits for.

The case ELR cannot help is the one in the scene below: a replica that fell out of the ISR while the ISR was still at or above the minimum. It is behind, it was never eligible, and only an unclean election can make it leader.

## Building the scene without losing the quorum

The textbook way to get there is to stop a follower, write to the leader, stop the leader, and start the follower. On this lab that would mean two nodes down at once, and every node is also a controller: with two of three gone, the quorum has no majority, nothing in the cluster can change, and no election of any kind can run. So the scene keeps two nodes up at every moment, and makes the follower unable to catch up instead, with a **replication throttle**, the limit that `kafka-reassign-partitions.sh` uses to keep moving replicas from flooding the network:

- **`leader.replication.throttled.rate`** and **`follower.replication.throttled.rate`**, broker configs: the bytes per second that throttled replicas may send as leaders and fetch as followers.
- **`leader.replication.throttled.replicas`** and **`follower.replication.throttled.replicas`**, topic configs: which replicas are throttled, `*` for all of them.

The throttle applies only to a follower that is not in sync, so it does nothing while node 3 keeps up, and everything once node 3 is behind. Set it to 1 KB a second for every broker, and create the topic with exactly two replicas, on nodes 2 and 3, so node 1 holds none and can stay up throughout:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ B=localhost:9092,localhost:9192,localhost:9292

$ kafka-configs.sh --bootstrap-server $B --alter --entity-type brokers --entity-default --add-config leader.replication.throttled.rate=1024,follower.replication.throttled.rate=1024
Completed updating default config for brokers in the cluster.

$ kafka-topics.sh --bootstrap-server $B --create --topic fragile --replica-assignment 2:3 --config min.insync.replicas=1 --config 'leader.replication.throttled.replicas=*' --config 'follower.replication.throttled.replicas=*'
Created topic fragile.

$ kafka-topics.sh --bootstrap-server $B --describe --topic fragile | grep Partition:
	Topic: fragile	Partition: 0	Leader: 2	Replicas: 2,3	Isr: 2,3	Elr: 	LastKnownElr: 
```

- **`--entity-type brokers --entity-default`**: a dynamic default for every broker, applied at once without a restart.
- **`--replica-assignment 2:3`**: one partition, replicas on node 2 then node 3, so node 2 is the preferred leader. It replaces `--partitions` and `--replication-factor`.
- **`min.insync.replicas=1`**: a single in-sync copy is enough to accept writes, the default, and what makes this loss possible. With 2, the writes below would have been refused.
- The two `throttled.replicas` configs are quoted so the shell does not expand `*` into file names.

Now stop node 3, so it falls out of the ISR, and write 20,000 records of 1,000 bytes, about 20 MB, that only node 2 has. `printf '%01000d' 0` prints 0 padded with zeros to 1,000 characters, `yes` repeats that line, and `head` takes 20,000 of them:

```console runnable
$ klab kill 3
node 3 stopped

$ yes "$(printf '%01000d' 0)" | head -n 20000 | kcat -b $B -P -t fragile 2>/dev/null

$ kafka-get-offsets.sh --bootstrap-server $B --topic fragile
fragile:0:20000

$ klab start 3
node 3 started

$ kafka-topics.sh --bootstrap-server $B --describe --topic fragile | grep Partition:; du -sk /var/lib/klab/n2/data/fragile-0 /var/lib/klab/n3/data/fragile-0
	Topic: fragile	Partition: 0	Leader: 2	Replicas: 2,3	Isr: 2	Elr: 	LastKnownElr: 
19748	/var/lib/klab/n2/data/fragile-0
992	/var/lib/klab/n3/data/fragile-0
```

Node 3 is back and fetching, but at 1 KB a second it would need hours to fetch 20 MB, so it stays out of the ISR. `du -sk` prints each folder's size in KB: node 2 has about 20 MB, node 3 just under 1 MB, about what one fetch brings (`replica.fetch.max.bytes` is 1 MB by default) before the throttle holds the follower back. `Elr` is empty: the ISR, one replica, never fell below the minimum of one, so node 3 was never eligible.

Stop node 2, the only in-sync replica. Nodes 1 and 3 still run, so the quorum keeps its majority:

```console runnable
$ klab kill 2
node 2 stopped

$ kafka-topics.sh --bootstrap-server $B --describe --topic fragile | grep Partition:
	Topic: fragile	Partition: 0	Leader: none	Replicas: 2,3	Isr: 	Elr: 2	LastKnownElr: 2
```

`Leader: none`, and the ISR is empty. Node 2 left the ISR in a controlled shutdown while it was its last member, so the ISR dropped below the minimum and the controller kept node 2 as eligible, `Elr: 2`: it has every committed record. `LastKnownElr: 2` is node 2 again, recorded as the last known leader. Node 3 is alive and has a copy, but not a complete one, and `unclean.leader.election.enable` is false, so the controller waits for node 2.

## The refusal

The partition is offline. It is in the list of partitions nobody can use:

```console runnable
$ kafka-topics.sh --bootstrap-server $B --describe --topic fragile --unavailable-partitions
	Topic: fragile	Partition: 0	Leader: none	Replicas: 2,3	Isr: 	Elr: 2	LastKnownElr: 2
```

A producer cannot write to it. `message.timeout.ms=5000` makes kcat give up after 5 seconds instead of the default 5 minutes:

```console runnable
$ echo late | kcat -b $B -P -t fragile -X message.timeout.ms=5000; echo "exit $?"
% Delivery failed for message: Local: Message timed out
exit 1
```

kcat kept the message for 5 seconds, found no leader to send it to, and reported it failed: exit status 1.

And the preferred leader, node 2, is down, so a preferred election fails:

```console runnable
$ kafka-leader-election.sh --bootstrap-server $B --election-type preferred --topic fragile --partition 0 2>&1 | head -1
Error completing leader election (PREFERRED) for partition: fragile-0: org.apache.kafka.common.errors.PreferredLeaderNotAvailableException: The preferred leader was not available.
```

`2>&1 | head -1` keeps the first line only; the tool then prints `1 replica(s) could not be elected` and a stack trace, and exits with status 1.

This is Kafka keeping its promise. Every one of the 20,000 acknowledged records is still on node 2's disk, and the partition will come back with all of them the moment node 2 does. Now suppose node 2 does not come back: its disk is gone, or it will take a day to repair. An operator, not Kafka, decides that losing whatever node 3 lacks is better than the partition staying down.

## Forcing it

Two ways, the same result. Setting the topic config allows the controller to do it on its own, but the broker config page warns that "In KRaft mode, when enabling this config dynamically, it needs to wait for the unclean leader election thread to trigger election periodically (default is 5 minutes). Please run `kafka-leader-election.sh` with `unclean` option to trigger the unclean leader election immediately if needed." The tool does it now, for this one partition, without changing any config:

```console runnable
$ kafka-leader-election.sh --bootstrap-server $B --election-type unclean --topic fragile --partition 0
Successfully completed leader election (UNCLEAN) for partitions fragile-0

$ kafka-topics.sh --bootstrap-server $B --describe --topic fragile | grep Partition:
[2026-11-15 01:20:02,524] WARN [AdminClient clientId=adminclient-1] Connection to node -2 (localhost/127.0.0.1:9192) could not be established. Node may not be available. (org.apache.kafka.clients.NetworkClient)
	Topic: fragile	Partition: 0	Leader: 3	Replicas: 2,3	Isr: 3	Elr: 	LastKnownElr: 

$ kafka-get-offsets.sh --bootstrap-server $B --topic fragile
fragile:0:990
```

The tool elected node 3 although the topic's setting is still false and node 2 was still listed as eligible: an operator's unclean election overrides both, for this one partition. The `WARN` line comes from the admin client inside `kafka-topics.sh`: node 2's address, 9192, is in `$B`, so the client tried it (bootstrap addresses get negative ids, here `-2`) and was refused before it used another; the answer is unaffected.

Node 3 leads, the only member of a new ISR, and the partition is writable again. `Elr` and `LastKnownElr` are empty now that it has a leader. Its end offset is the number of records node 3 had: 990 of the 20,000. The other 19,010, each acknowledged to the producer, exist only on node 2's disk, and not for long.

## The old leader returns

```console runnable
$ klab start 2
node 2 started

$ grep -i 'truncat' /var/lib/klab/n2/logs/server.log | grep fragile | tail -1
[2026-11-15 01:20:06,593] INFO [UnifiedLog partition=fragile-0, dir=/var/lib/klab/n2/data] Truncating to offset 990 (org.apache.kafka.storage.internals.log.UnifiedLog)

$ kafka-get-offsets.sh --bootstrap-server $B --topic fragile; du -sk /var/lib/klab/n2/data/fragile-0
fragile:0:990
1004	/var/lib/klab/n2/data/fragile-0
```

Node 2 came back as a follower of node 3 and compared its log with the new leader's by leader epoch ([[replication-and-isr]] showed why epochs and not the high watermark): it asked node 3 where its own last epoch ends in node 3's log, learned offset 990, where node 3's new epoch begins, and cut off everything after it. `UnifiedLog` is the class that manages a partition's log, and `Truncating to offset 990` is that cut. The end offset stays at node 3's 990, and node 2's copy shrank from about 20 MB to about 1 MB. The 19,010 records are now gone from every disk. Had node 2 kept them, the two copies of one partition would disagree for ever.

The damage does not stop at the missing records:

- **Offsets are reused.** The next record written gets offset 990, an offset that some consumer may already have read with other content. A consumer that had read past 990 is now beyond the end of the log; when it fetches again it is moved back, to 990 or to wherever `auto.offset.reset` sends it, and the offsets it already saw will be given to new records.
- **Downstream systems disagree.** Anything that consumed the lost records (a database, another topic, an email sent) still has them, and the topic does not.
- **Nothing tells the producer.** It was told the records were written. That is why the setting is off by default and turned on per topic, for data whose loss is cheaper than downtime: metrics, logs, a cache feed.

Remove the throttle; `--delete-config` drops the two dynamic defaults:

```console runnable
$ kafka-configs.sh --bootstrap-server $B --alter --entity-type brokers --entity-default --delete-config leader.replication.throttled.rate,follower.replication.throttled.rate
Completed updating default config for brokers in the cluster.
```

## Choosing, per topic

The topic config and the cluster default:

```console runnable
$ kafka-configs.sh --bootstrap-server $B --alter --entity-type topics --entity-name fragile --add-config unclean.leader.election.enable=true
Completed updating config for topic fragile.

$ kafka-configs.sh --bootstrap-server $B --describe --entity-type topics --entity-name fragile | grep unclean
  unclean.leader.election.enable=true sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:unclean.leader.election.enable=true, DEFAULT_CONFIG:unclean.leader.election.enable=false}
```

`synonyms` lists where each value could come from, highest first: the topic's own setting, then the built-in default. A cluster-wide default would be set with `--entity-type brokers --entity-default` and show up as `DYNAMIC_DEFAULT_BROKER_CONFIG` in between.

| Topic holds | `unclean.leader.election.enable` | `min.insync.replicas` with RF 3 |
| --- | --- | --- |
| Payments, orders, anything a business must not lose | false | 2 |
| Event sourcing, changelogs, `__consumer_offsets`-like state | false | 2 |
| Metrics, logs, click streams, where a gap is cheaper than an outage | true may be fine | 1 or 2 |

Check what a managed service sets for you. Amazon MSK's default configuration lists `unclean.leader.election.enable` as **true** for clusters without tiered storage, and false with it ([MSK](https://docs.aws.amazon.com/msk/latest/developerguide/msk-default-configuration.html)): the opposite of Apache Kafka's default, chosen for availability.

```mistakes
- **Turning `unclean.leader.election.enable` on cluster-wide to fix one offline partition.** Every topic is then allowed to lose data in the next failure. Use `kafka-leader-election.sh --election-type unclean` for the one partition, or a topic config.
- **Running an unclean election while the in-sync replica can still come back.** If it returns within the hour, waiting loses nothing.
- **Testing failure by stopping two of three combined nodes.** The quorum loses its majority and no election can run; the lab keeps two up.
- **Expecting the lost records on the old leader's disk.** It truncates them as soon as it rejoins.
- **Assuming a managed cluster has Kafka's defaults.** MSK enables unclean election by default on clusters without tiered storage.
```

## How others do it

Every replicated log meets the same moment: the copies that have everything are gone, and one that does not is still up. The design page: "This dilemma is not specific to Kafka. For example in a majority voting scheme, if a majority of servers suffer a permanent failure, then you must either choose to lose 100% of your data or violate consistency by taking what remains on an existing server as your new source of truth." What differs is who decides and how loudly.

| System | How a write is kept | When the up-to-date copies are gone |
| --- | --- | --- |
| **Kafka** | the ISR, f+1 replicas for f failures; `min.insync.replicas` for `acks=all` | waits by default; `unclean.leader.election.enable` or `--election-type unclean` elects a behind replica; ELR keeps more clean options |
| **Redpanda** | Raft per partition, a majority of replicas | a partition without a majority cannot elect a leader; `rpk cluster partitions unsafe-recover --from-nodes ...` is "a last-resort measure", where "some data loss may be unavoidable" (vendor docs) |
| **RabbitMQ quorum queues** | Raft; a confirm only after "a quorum of members" has the message | "If a quorum of nodes cannot be recovered (say if 2 out of 3 RabbitMQ nodes are permanently lost) the queue is permanently unavailable and will need to be force deleted and recreated" |
| **NATS JetStream** | each stream its own Raft group, `R3` or `R5` when replicated (`R1` by default); a majority confirms a write | with no majority "the stream stops accepting new messages until a server comes back" |
| **Pulsar** | BookKeeper ledgers, each with a single writer, entries replicated to several bookies; brokers are stateless | "After a failure, a ledger is no longer writable and a new one needs to be created"; recovery "will finalize the state of the ledger" and establishes the last committed entry, so there is no leader replica to elect |
| **Redis (streams included)** | asynchronous replication by default | a failover promotes a replica, and "acknowledged writes can still be lost during a failover", even with `WAIT`, which narrows the window (the Redis course covers it) |
| **Kinesis, Pub/Sub, Event Hubs** | replicated by the provider before the write is acknowledged: Kinesis "synchronously replicates data across three Availability Zones", Pub/Sub once a majority of its clusters have the message, Event Hubs to "replicas in multiple zones" | no election setting: failover inside a region is the provider's. Event Hubs' cross-region geo-replication lets you force a promotion, which with asynchronous replication can lose recent events |
| **Amazon MSK** | Apache Kafka | unclean election **on** by default without tiered storage |

Amazon SQS and Azure Service Bus, queues rather than logs, also leave this choice to the provider; [[cloud-services-compared]] compares the cloud services in depth.

The majority-quorum systems (Redpanda, RabbitMQ, NATS) need 2f+1 copies to survive f failures where Kafka's ISR needs f+1; the design page puts it as "To tolerate one failure requires three copies of the data, and to tolerate two failures requires five copies of the data". In exchange they never elect a behind replica on their own: losing a majority stops the partition, and the way out is a manual, explicitly unsafe recovery. Kafka puts the same choice behind a config flag and a command.

**When you would pick it:** Kafka when you want to choose per topic between waiting and losing a little, with ELR making the clean choice available more often; a Raft-majority system (Redpanda, RabbitMQ quorum queues, NATS JetStream) when you would rather keep more copies, five to survive two failures, than ever face the flag; a managed service when you would rather not make the choice at all, after reading what it chose for you.

## Practice

```quiz
id: ue-what
question: What does unclean.leader.election.enable=true allow?
options:
  - Electing the preferred replica while it catches up
  - text: Electing a replica outside the ISR as leader when no in-sync replica can lead, losing the records it lacks
    correct: true
  - Writing with fewer than min.insync.replicas
  - Skipping the controlled shutdown
explain: The design page calls it the choice of availability over consistency.
```

```quiz
id: ue-default
question: What is the default in Apache Kafka 4.4, and since when?
options:
  - true, since 0.8
  - text: false, since 0.11.0.0
    correct: true
  - false, since 4.0 only
  - It has no default; each topic must set it
explain: Kafka waits for a replica that was in sync unless told otherwise.
```

```quiz
id: ue-elr
question: A partition with RF 3 and min.insync.replicas=2 loses its followers, then its leader. Its ISR had dropped to one when the second follower left. Which replica can the controller still elect cleanly?
options:
  - None; only an unclean election helps
  - text: The follower that left when the ISR went below the minimum, from the ELR, once it is unfenced
    correct: true
  - Any replica
  - Only the preferred replica
explain: A replica that leaves while the ISR is below the minimum still has every committed record, so it is kept as eligible.
```

```quiz
id: ue-truncate
question: After an unclean election, the old leader returns with records the new leader never had. What happens to them?
options:
  - They are copied to the new leader
  - text: The old leader truncates its log to match the new leader, and they are gone
    correct: true
  - They are moved to a dead-letter topic
  - The two replicas keep different logs
explain: A partition has one history, the current leader's.
```

```quiz
id: ue-quorum
question: Why does the lab never stop two of its three nodes, even to force an unclean election?
options:
  - kafka-leader-election.sh needs three brokers
  - text: Every node is a controller, and with two down the quorum has no majority, so no election of any kind can run
    correct: true
  - The default node would start
  - The data would be deleted
explain: Elections are metadata changes, and the metadata log needs a majority of the voters.
```

```quiz
id: ue-kraft-wait
question: You set unclean.leader.election.enable=true on an offline partition's topic. With the defaults in KRaft, when may the controller elect the behind replica by itself?
options:
  - At once
  - text: At the unclean election thread's next run, up to 5 minutes later; the tool does it at once
    correct: true
  - Only after a restart
  - Never; only the tool can
explain: The broker config page says to run kafka-leader-election.sh --election-type unclean for an immediate election.
```

```command
id: ue-cmd
question: Force an unclean election for partition 0 of the topic metrics, on the cluster at localhost:9092.
accept:
  - kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type unclean --topic metrics --partition 0
pattern: '^kafka-leader-election\.sh (?=.*--bootstrap-server localhost:9092)(?=.*--election-type (unclean|UNCLEAN))(?=.*--topic metrics)(?=.*--partition 0)(--bootstrap-server localhost:9092|--election-type (unclean|UNCLEAN)|--topic metrics|--partition 0| )+$'
placeholder: kafka-leader-election.sh …
```

```task
id: ue-accept
title: Accept the loss
goal: |
  `fragile-0` has no leader. Its only in-sync replica, node 2, is lost for good: do not start it. Node 3 is up but behind. The owners accept losing what node 3 lacks. Make node 3 the leader now, then write the partition's new end offset (just the number) to `~/lab/unclean/end.txt`.
setup: |
  @include shared/cluster.sh
  labdir unclean
  rm -f /home/learner/lab/unclean/end.txt
  fragile_offline
folder: /home/learner/lab/unclean
hints:
  - "`kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type unclean --topic fragile --partition 0`"
  - "`kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic fragile` prints `fragile:0:N`; `cut -d: -f3` keeps N."
checks:
  - name: node 3 leads fragile-0
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9292 --describe --topic fragile 2>/dev/null | awk '/Partition:/ && $4 == 0 {print $6}'
    expect: "3"
  - name: node 2 is still down
    run: klab status | grep -c '^cluster node 2:'
    expect: "0"
  - name: end.txt is the end offset, and records were lost
    run: |
      f=$(cat /home/learner/lab/unclean/end.txt 2>/dev/null)
      case "$f" in
        ''|*[!0-9]*) echo "end.txt holds no number: $f" ;;
        *)
          # with no leader the admin client retries for 60 s; timeout keeps one run well inside 30
          e=$(timeout 20 kafka-get-offsets.sh --bootstrap-server localhost:9092,localhost:9292 --topic fragile 2>/dev/null | cut -d: -f3)
          [ -n "$e" ] && [ "$e" = "$f" ] && [ "$e" -lt 20000 ] && echo lost || echo "end offset ${e:-unknown}, end.txt $f"
          ;;
      esac
    expect: lost
    within: 30
solution: |
  kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type unclean --topic fragile --partition 0
  kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic fragile | cut -d: -f3 > ~/lab/unclean/end.txt
```

```task
id: ue-lockdown
title: Choose per topic
goal: |
  Someone turned on unclean elections for the whole cluster with a dynamic broker default. Remove that default. Then make the choice per topic: `ledger` must say `unclean.leader.election.enable=false` as a topic config of its own, and `clicks` keeps the `true` it already has.
setup: |
  @include shared/cluster.sh
  cluster_up
  ctopic ledger --partitions 1 --replication-factor 3
  ctopic clicks --partitions 1 --replication-factor 3 --config unclean.leader.election.enable=true
  kafka-configs.sh --bootstrap-server $B3 --alter --entity-type brokers --entity-default --add-config unclean.leader.election.enable=true >/dev/null
folder: /home/learner
hints:
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type brokers --entity-default` shows the cluster default."
  - "`--alter --entity-type brokers --entity-default --delete-config unclean.leader.election.enable`, then `--alter --entity-type topics --entity-name ledger --add-config unclean.leader.election.enable=false`."
checks:
  - name: no cluster-wide unclean default
    run: kafka-configs.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --entity-type brokers --entity-default 2>/dev/null | grep -c 'unclean.leader.election.enable='
    expect: "0"
  - name: ledger sets false itself
    run: kafka-configs.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --entity-type topics --entity-name ledger 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:unclean.leader.election.enable=[a-z]*'
    expect: DYNAMIC_TOPIC_CONFIG:unclean.leader.election.enable=false
  - name: clicks keeps true
    run: kafka-configs.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --entity-type topics --entity-name clicks 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:unclean.leader.election.enable=[a-z]*'
    expect: DYNAMIC_TOPIC_CONFIG:unclean.leader.election.enable=true
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type brokers --entity-default --delete-config unclean.leader.election.enable
  kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name ledger --add-config unclean.leader.election.enable=false
```

## Back to one node

```console runnable
$ klab stop
stopped
```

The cluster, its throttles and the half-lost topic are gone, and the course's node is back.
