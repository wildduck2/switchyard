---
id: the-same-tools-on-both
title: The same tools on both brokers
summary: "Because Redpanda answers the Kafka protocol, Kafka's own scripts and kcat work against it by changing one port. Run the same jobs on 9092 and 19092: topics and metadata, keyed records and where they land (the client decides, and not every client decides alike), consumer groups, a kcat transaction and compaction. Then find the edges: the KIP-848 consumer protocol, share groups, the KRaft tools and feature versions, by asking each broker which APIs it supports."
minutes: 40
objectives:
  - Run kafka-topics.sh, the console tools, kafka-consumer-groups.sh, kafka-get-offsets.sh and kcat against Redpanda and read where their output differs
  - Show that the client picks the partition, with the Java partitioner, kcat's default and kcat with murmur2_random
  - Run a consumer group, a kcat transaction and a compacted topic on both brokers
  - Find what Redpanda 26.2.7 does not support with kafka-cluster.sh api-versions, kafka-features.sh and the consumer protocol, and say what that means for a Kafka 4.x application
sources:
  - title: "Redpanda: Kafka compatibility (vendor documentation)"
    url: https://docs.redpanda.com/current/develop/kafka-clients/
  - title: "Redpanda: transactions (vendor documentation)"
    url: https://docs.redpanda.com/current/develop/transactions/
  - title: "Redpanda: compaction settings (vendor documentation)"
    url: https://docs.redpanda.com/current/manage/cluster-maintenance/compaction-settings/
  - title: "librdkafka configuration (partitioner)"
    url: https://github.com/confluentinc/librdkafka/blob/master/CONFIGURATION.md
  - title: "Kafka 4.4: consumer rebalance protocol"
    url: https://kafka.apache.org/44/operations/consumer-rebalance-protocol/
  - title: "KIP-848: The Next Generation of the Consumer Rebalance Protocol"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-848%3A+The+Next+Generation+of+the+Consumer+Rebalance+Protocol
  - title: "KIP-932: Queues for Kafka"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-932%3A+Queues+for+Kafka
  - title: "Kafka 4.4: the Kafka protocol guide"
    url: https://kafka.apache.org/44/design/protocol/
resources:
  - title: "kcat"
    url: https://github.com/edenhill/kcat
    kind: tool
    note: The librdkafka command-line client this lesson uses on both brokers; -X passes any librdkafka setting.
  - title: "Jepsen: Redpanda 21.10.1"
    url: https://jepsen.io/analyses/redpanda-21.10.1
    kind: article
    note: An old version, but the clearest account of how the Kafka transaction protocol behaves under faults, on Redpanda and on Kafka.
---

## One port apart

A Kafka client needs a bootstrap address and nothing else. Point Kafka's own tools at 19092 and they talk to Redpanda:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:19092 --create --topic orders --partitions 3
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 3
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:19092 --describe --topic orders
Topic: orders	TopicId: zcsWejlOQsqHjgbyn50T7A	PartitionCount: 3	ReplicationFactor: 1	Configs: 
	Topic: orders	Partition: 0	Leader: 0	Replicas: 0	Isr: 0	Elr: N/A	LastKnownElr: N/A
	Topic: orders	Partition: 1	Leader: 0	Replicas: 0	Isr: 0	Elr: N/A	LastKnownElr: N/A
	Topic: orders	Partition: 2	Leader: 0	Replicas: 0	Isr: 0	Elr: N/A	LastKnownElr: N/A
```

The same table as on Kafka, with differences that each say something:

- **`TopicId`**: Kafka 4 gives every topic a UUID ([[topics-partitions-and-offsets]]), and Redpanda does too: `zcsWejlOQsqHjgbyn50T7A` is a real id, a new one each time the topic is created, not the all-`A` zero id a broker without topic ids would send. Tools that address a topic by its id, rather than its name, find it.
- **`Configs`**: empty, as it would be on Kafka for this topic. `kafka-topics.sh --describe` lists only the configs set on the topic itself, and `orders` was created without any. The defaults behind them are Redpanda's own (128 MiB segments where Kafka has 1 GiB), which `rpk topic describe orders -c` would list.
- **`Isr: 0`**: the Metadata response has an ISR field, so Redpanda fills it, from its Raft group's view of which replicas are caught up. There is no ISR protocol behind it.
- **`Elr: N/A`**, **`LastKnownElr: N/A`**: eligible leader replicas are a Kafka 4 feature ([[replication-and-isr]]); Redpanda has none, and the tool prints `N/A` where a Kafka 4.4 broker would print a list, empty or not.

kcat sees the same thing through librdkafka:

```console runnable
$ kcat -b localhost:19092 -L -t orders
Metadata for orders (from broker -1: localhost:19092/bootstrap):
 1 brokers:
  broker 0 at 127.0.0.1:19092 (controller)
 1 topics:
  topic "orders" with 3 partitions:
    partition 0, leader 0, replicas: 0, isrs: 0
    partition 1, leader 0, replicas: 0, isrs: 0
    partition 2, leader 0, replicas: 0, isrs: 0
```

kcat asked the bootstrap address (`broker -1: localhost:19092/bootstrap`) and lists the one broker under the address Redpanda advertises, `127.0.0.1:19092`, marked as the controller.

## Keys and partitions: the client decides

Produce five keyed orders to both brokers with the console producer. Its input is a file, not a terminal, so it prints no `>` prompts:

```console runnable
$ mkdir -p ~/lab && printf 'alice:order-1\nbob:order-2\ncarol:order-3\ndave:order-4\nerin:order-5\n' > ~/lab/orders.txt

$ for port in 9092 19092; do kafka-console-producer.sh --bootstrap-server localhost:$port --topic orders --reader-property parse.key=true --reader-property key.separator=: < ~/lab/orders.txt; done

$ for port in 9092 19092; do echo "== $port"; kcat -b localhost:$port -C -t orders -e -q -f '%p %k %s\n' | sort; done
== 9092
0 alice order-1
0 bob order-2
1 dave order-4
2 carol order-3
2 erin order-5
== 19092
0 alice order-1
0 bob order-2
1 dave order-4
2 carol order-3
2 erin order-5
```

- **`--reader-property parse.key=true --reader-property key.separator=:`**: split each line at `:` into key and value ([[first-steps]]).
- **`kcat -C -e -q -f '%p %k %s\n'`**: consume (`-C`), exit at the end of every partition (`-e`), no informational lines (`-q`), and print partition, key and value.

Identical placement on both brokers, and not because the brokers agree: a broker never chooses a partition. The Java producer's partitioner hashed each key with murmur2 and took it modulo 3 ([[producer-basics]]) before sending. The broker stores what it is sent.

Now the same records with kcat as the producer, into two fresh topics:

```console runnable
$ rpk topic create orders-kcat orders-m2 -p 3
TOPIC        STATUS
orders-kcat  OK
orders-m2    OK

$ kcat -b localhost:19092 -P -t orders-kcat -K: < ~/lab/orders.txt

$ kcat -b localhost:19092 -P -t orders-m2 -K: -X partitioner=murmur2_random < ~/lab/orders.txt

$ for t in orders-kcat orders-m2; do echo "== $t"; kcat -b localhost:19092 -C -t $t -e -q -f '%p %k\n' | sort; done
== orders-kcat
0 erin
2 alice
2 bob
2 carol
2 dave
== orders-m2
0 alice
0 bob
1 dave
2 carol
2 erin
```

- **`-K:`**: kcat's key delimiter.
- **librdkafka's default partitioner is `consistent_random`**: a CRC32 hash of the key, so the same key goes to a different partition than from a Java client. Four of the five keys landed on partition 2 here.
- **`-X partitioner=murmur2_random`**: "Java Producer compatible Murmur2 hash of key", the setting librdkafka's configuration page names for mixing clients on one topic. Now the placement matches.

So "the same key goes to the same partition" holds per partitioner, on Kafka and on Redpanda alike. A Go service on franz-go (murmur2 by default) and a Python one on librdkafka (CRC32 by default) writing the same keys to one topic would split each key across partitions and lose its ordering, whichever broker is behind them.

## Consumer groups

Read `orders` as a group on Redpanda, with Kafka's console consumer:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:19092 --topic orders --group billing --from-beginning --max-messages 5 --timeout-ms 15000
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
order-1
order-2
order-4
order-3
order-5
Processed a total of 5 messages
```

The first line is the Kafka 4.4 client's own note, a notice and not an error, printed whatever the broker: the console consumer still uses the classic group protocol by default and suggests the new one ([[rebalancing]] covers KIP-848). This module hides it with `2>/dev/null` from here on, and the section after next takes up the suggestion. The values come partition by partition: `order-1` and `order-2` from partition 0, `order-4` from 1, `order-3` and `order-5` from 2. `--max-messages 5` stops after five; `--timeout-ms 15000` is the hard stop if fewer arrive. The group's offsets, by both tools:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:19092 --describe --group billing 2>/dev/null | awk '$2 == "orders" {print $2, $3, $4, $5, $6}'
orders 0 2 2 0
orders 1 1 1 0
orders 2 2 2 0

$ rpk group describe billing | awk '$1 == "orders" {print $1, $2, $3, $5, $6}'
orders 0 2 2 0
orders 1 1 1 0
orders 2 2 2 0
```

Topic, partition, committed offset, log end offset, lag, in partition order from both: the same numbers from either tool, because both read the group coordinator's answer to OffsetFetch and ListOffsets. Redpanda keeps the offsets in its own `__consumer_offsets`, as Kafka does.

## A transaction, from kcat

kcat runs a transactional producer when given a `transactional.id`: it begins a transaction, sends its input, and commits as soon as the records are sent. The first time, it waits several seconds for the transaction coordinator to be ready. On both brokers:

```console runnable
$ for port in 9092 19092; do kafka-topics.sh --bootstrap-server localhost:$port --create --topic ledger --partitions 1; done
Created topic ledger.
Created topic ledger.

$ for port in 9092 19092; do printf 'pay-1\npay-2\n' | kcat -b localhost:$port -P -t ledger -X transactional.id=tx-demo; done
% Using transactional producer
% Committing transaction
% Transaction successfully committed
% Using transactional producer
% Committing transaction
% Transaction successfully committed

$ for port in 9092 19092; do echo "== $port"; kcat -b localhost:$port -C -t ledger -e -q -X isolation.level=read_committed -f '%o %s\n'; kafka-get-offsets.sh --bootstrap-server localhost:$port --topic ledger; done
== 9092
0 pay-1
1 pay-2
ledger:0:3
== 19092
1 pay-1
2 pay-2
ledger:0:4
```

kcat returns on both, and each prints the three `%` lines of its transaction: started, committing, committed.

- **`-X transactional.id=tx-demo`**: librdkafka's transactional producer, with idempotence on, as [[transactions-and-exactly-once]] described.
- **`isolation.level=read_committed`**: read only committed records. `%o` prints each record's offset.
- **`ledger:0:3` on Kafka**: two records at offsets 0 and 1, and offset 2 taken by the **commit marker**, a control record consumers skip.
- **`ledger:0:4` on Redpanda**: the same two records sit at offsets 1 and 2, and the end offset is 4. Redpanda's log has the commit marker after the records too, and one more entry of its own ahead of them, at offset 0, which the consumer skipped as it skips the marker. The records, the markers and the batch format a consumer reads are Kafka's; how many offsets a transaction takes is not.

So never count records by subtracting offsets: markers take offsets on both brokers, and Redpanda took one more for this transaction. Read the records, or let the consumer's position and the end offset decide lag, as the group tools do.

The protocols behind the transaction differ too. Kafka 4 runs version 2 of the transaction protocol, KIP-890's server-side defence ([[transactions-and-exactly-once]]); Redpanda "does not implement the server-side portion of KIP-890", so a Kafka 4.x client "falls back" to the original protocol against it. Redpanda's docs also list limits of its own: a cap on concurrent transactions (`max_transactions_per_coordinator` times the coordinator partitions; "When the limit is exceeded, Redpanda terminates old sessions") and "Atomicity of transactions is not guaranteed when remote recovery is used". And "`enable_transactions`" is on by default.

## Compaction

A compacted topic keeps the last record per key, in segments the cleaner has reached ([[compaction-and-tables]]). Both brokers take Kafka's topic configs. Create `prices` on both with 1 MiB segments, so that a few megabytes make several closed segments:

```console runnable
$ rpk topic create prices -p 1 -c cleanup.policy=compact -c segment.bytes=1048576
TOPIC   STATUS
prices  OK

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic prices --partitions 1 --config cleanup.policy=compact --config segment.bytes=1048576 --config min.cleanable.dirty.ratio=0.01
Created topic prices.
```

Redpanda accepts the 1 MiB `segment.bytes` (`OK`). The Kafka topic also gets `min.cleanable.dirty.ratio=0.01`, so that its cleaner starts as soon as there is anything to clean; the Redpanda topic gets no ratio. How each broker decides when to compact is below.

Write 20,000 records of 200 bytes over ten keys to each, with Kafka's producer perf test ([[performance-testing]]):

```console runnable
$ for port in 9092 19092; do kafka-producer-perf-test.sh --bootstrap-server localhost:$port --topic prices --num-records 20000 --record-size 200 --throughput -1 --key-distribution range --record-key-range 10 | tail -1; done
20000 records sent, 21074.815595 records/sec (4.02 MB/sec), 255.58 ms avg latency, 413.00 ms max latency, 286 ms 50th, 398 ms 95th, 411 ms 99th, 413 ms 99.9th.
20000 records sent, 38910.505837 records/sec (7.42 MB/sec), 25.64 ms avg latency, 267.00 ms max latency, 30 ms 50th, 62 ms 95th, 64 ms 99th, 64 ms 99.9th.
```

The first line is Kafka's run, the second Redpanda's. The numbers are not the point here, and no comparison should be read into them (the last lesson is about why). `--key-distribution range --record-key-range 10` cycles through the keys `0` to `9`. Now wait, at most 90 seconds per broker, until compaction has removed records, and count what is left and how many distinct keys:

```console runnable
$ for port in 9092 19092; do i=0; until [ "$(kcat -b localhost:$port -C -t prices -e -q -f '%k\n' | wc -l)" -lt 20000 ] || [ $i -ge 90 ]; do i=$((i+1)); sleep 1; done; echo "== $port: $(kcat -b localhost:$port -C -t prices -e -q -f '%k\n' | wc -l) records, $(kcat -b localhost:$port -C -t prices -e -q -f '%k\n' | sort -u | wc -l) keys"; done
== 9092: 298 records, 10 keys
== 19092: 4307 records, 10 keys
```

Both compacted within the bound. What is left is the active segment, which neither broker compacts, plus what compaction kept of the closed segments. The ten keys are all still there. The record counts differ between the brokers and from run to run: they depend on how full each active segment was and on how far compaction had got when the loop saw the first drop. The ten keys are the part that does not change. How each gets there differs: Kafka's cleaner threads pick the dirtiest log once `min.cleanable.dirty.ratio` is passed, after `log.cleaner.backoff.ms` (15 s); Redpanda runs compaction on a schedule, every `log_compaction_interval_ms` (10 s by default), and uses `min.cleanable.dirty.ratio` as an override of its cluster property `min_cleanable_dirty_ratio`.

## Where the protocol stops

The Kafka protocol is versioned per request ([[installing-kafka]]): a broker advertises which requests, and which versions of each, it supports, in its ApiVersions answer. A Kafka 4.4 broker advertises requests Redpanda may not have. Ask both for a few that matter:

```console runnable
$ for port in 9092 19092; do echo "== $port"; kafka-cluster.sh api-versions --bootstrap-server localhost:$port | grep -oE '\b(Produce|Fetch|InitProducerId|ConsumerGroupHeartbeat|DescribeTopicPartitions|ShareGroupHeartbeat|DescribeQuorum)\([0-9]+\): [^,]*'; done
== 9092
Produce(0): 0 to 13 [usable: 13]
Fetch(1): 4 to 18 [usable: 18]
InitProducerId(22): 0 to 5 [usable: 5]
DescribeQuorum(55): 0 to 2 [usable: 2]
ConsumerGroupHeartbeat(68): 0 to 1 [usable: 1]
DescribeTopicPartitions(75): 0 [usable: 0]
ShareGroupHeartbeat(76): 1 [usable: 1]
== 19092
Produce(0): 0 to 7 [usable: 7]
Fetch(1): 4 to 13 [usable: 13]
InitProducerId(22): 0 to 3 [usable: 3]
DescribeQuorum(55): UNSUPPORTED
ConsumerGroupHeartbeat(68): UNSUPPORTED
DescribeTopicPartitions(75): UNSUPPORTED
ShareGroupHeartbeat(76): UNSUPPORTED
```

- **`grep -oE '\b(...)\([0-9]+\): [^,]*'`**: each named API with its key and the text up to the next comma: a version range with the version this 4.4 tool would use, or `UNSUPPORTED`. **`\b`** is a word boundary: without it, `Fetch` would also match the end of `OffsetFetch(9)` and `ShareFetch(78)`. So each broker prints one line per request named, seven each, in the tool's order (by API key), not the pattern's.
- **Produce, Fetch, InitProducerId**: supported on both, with lower highest versions on Redpanda (7 against 13, 13 against 18, 3 against 5). A client uses the highest version both sides know, so older versions are what it sends to Redpanda, and features that came with the newer ones are not there. Fetch 13, Redpanda's highest, already fetches by topic id; what Redpanda lacks is later, such as KIP-951's leader hints (Produce 10, Fetch 16), with which a broker tells the client where a moved partition's new leader is. For transactions, Redpanda's own docs say it lacks KIP-890's server side, as the transaction section above quoted.
- **DescribeQuorum**: KRaft's quorum request. Redpanda has no KRaft, so `kafka-metadata-quorum.sh` has nothing to ask.
- **ConsumerGroupHeartbeat**: the request of the KIP-848 consumer protocol. Without it, a consumer set to `group.protocol=consumer` cannot join a group.
- **DescribeTopicPartitions**: the 3.8+ request `kafka-topics.sh --describe` uses for large topics; without it the tool falls back to Metadata, which is why the describe above still worked.
- **ShareGroupHeartbeat**: the request of share groups, KIP-932's queues ([[share-groups]]). Without it there are no share groups.

Take the KIP-848 note at its word and try the consumer protocol against each broker:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:19092 --topic orders --group modern --from-beginning --command-property group.protocol=consumer --max-messages 5 --timeout-ms 15000 2>&1 | grep -E 'UnsupportedVersion|does not support|Processed'
[2026-11-16 00:30:25,481] ERROR [Consumer clientId=console-consumer, groupId=modern] ConsumerGroupHeartbeatRequest failed due to unsupported version while sending request: The node does not support CONSUMER_GROUP_HEARTBEAT (org.apache.kafka.clients.consumer.internals.ConsumerHeartbeatRequestManager)
org.apache.kafka.common.errors.UnsupportedVersionException: The cluster does not support the new CONSUMER group protocol. Set group.protocol=classic on the consumer configs to revert to the CLASSIC protocol until the cluster is upgraded.
Caused by: org.apache.kafka.common.errors.UnsupportedVersionException: The node does not support CONSUMER_GROUP_HEARTBEAT
Processed a total of 0 messages

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --group modern --from-beginning --command-property group.protocol=consumer --max-messages 5 --timeout-ms 15000 2>/dev/null | wc -l
5
```

- **`--command-property group.protocol=consumer`**: the 4.2+ option name for a consumer setting; it picks the KIP-848 protocol.
- Against Redpanda, the client asks for a heartbeat API the broker does not have: the `ERROR` line says `The node does not support CONSUMER_GROUP_HEARTBEAT`, and the client stops with `UnsupportedVersionException`, whose message names the way back: "Set group.protocol=classic on the consumer configs to revert to the CLASSIC protocol". The console consumer then ends with `Processed a total of 0 messages`. Against Kafka the same command reads all five.

Feature versions are a KRaft idea too: `kafka-features.sh describe` reads the finalized levels the controllers keep:

```console runnable
$ kafka-features.sh --bootstrap-server localhost:19092 describe

$ kafka-features.sh --bootstrap-server localhost:9092 describe | awk '{print $2, $8}'
eligible.leader.replicas.version 1
group.version 1
kraft.version 1
metadata.version 4.4-IV2
share.version 2
streams.version 1
transaction.version 2
```

Nothing from Redpanda: it reports no finalized Kafka features, because its feature flags are its own, kept by its controller and activated by its own upgrade process, not by `kafka-features.sh upgrade`. Kafka's seven lines are the levels [[upgrades-and-features]] moved: each feature's name, then its finalized level, the version the cluster runs it at now. The tool prints more per feature (`Feature: NAME  SupportedMinVersion: ...  SupportedMaxVersion: ...  FinalizedVersionLevel: ...  Epoch: ...`, padded with spaces), and `awk '{print $2, $8}'` keeps the second and eighth fields, the name and the value after `FinalizedVersionLevel:`.

What this means for an application:

- **The classic protocols work.** Producers, classic consumer groups with any assignor ([[rebalancing]]), the transaction protocol in its first version, Kafka Streams with its classic group protocol, Connect and MirrorMaker 2 use requests Redpanda answers.
- **The newest Kafka features may not.** Anything built on the consumer protocol, share groups, KIP-890's transaction defence or the newest versions of Produce and Fetch needs a broker that has the requests, so check `api-versions` (and Redpanda's release notes) before relying on one.
- **Some configs are accepted and ignored.** The next lesson meets the list.

## Clean up

```console runnable
$ for port in 9092 19092; do for t in orders ledger prices; do kafka-topics.sh --bootstrap-server localhost:$port --delete --topic $t; done; done

$ rpk topic delete orders-kcat orders-m2
TOPIC        STATUS
orders-kcat  OK
orders-m2    OK

$ rpk group delete billing
GROUP    STATUS
billing  GROUP_ID_NOT_FOUND: The group id does not exist.

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group modern 2>/dev/null
Deletion of requested consumer groups ('modern') was successful.

$ rm ~/lab/orders.txt
```

`billing` read only Redpanda and `modern` joined only Kafka, so each is deleted where it was. `billing` was already gone: deleting `orders` removed its committed offsets, and Redpanda dropped the group, which then had no members and no offsets, so `rpk group delete` answers `GROUP_ID_NOT_FOUND`. Harmless, since the point of the clean-up is that nothing is left. Kafka still had `modern`, and deleted it.

```mistakes
- **Assuming the broker chooses the partition.** The client's partitioner does; mix librdkafka's default consistent_random with Java or franz-go clients and the same key lands on different partitions. Set partitioner=murmur2_random.
- **Turning on group.protocol=consumer against Redpanda without checking.** Check kafka-cluster.sh api-versions for ConsumerGroupHeartbeat first; the client stops with UnsupportedVersionException.
- **Reading Isr in Redpanda's metadata as Kafka's ISR.** It is filled in from Raft's view of caught-up replicas; there is no ISR protocol behind it.
- **Expecting KRaft tools to work.** kafka-metadata-quorum.sh and kafka-features.sh ask about KRaft, which Redpanda does not have.
- **Assuming Kafka 4's transaction protocol.** Redpanda does not implement KIP-890's server side; clients fall back to the original protocol.
- **Counting records by subtracting offsets.** Transaction markers take offsets on both brokers, and Redpanda's transaction took one more than Kafka's; read the records instead.
```

## Practice

```quiz
id: rp-partition
question: A Python service on librdkafka (defaults) and a Java service write the key `alice` to the same 3-partition Redpanda topic. Where do the records go?
options:
  - Always to the same partition, because Redpanda hashes the key
  - text: Possibly to different partitions; librdkafka's default hashes with CRC32 and Java's with murmur2
    correct: true
  - To partition 0, the default
  - Redpanda rejects the second client
explain: Partitioning is client-side; set partitioner=murmur2_random on librdkafka to match.
```

```quiz
id: rp-848
question: What happens when a Kafka 4.4 consumer with group.protocol=consumer joins a group on the lab's Redpanda?
options:
  - It joins with the consumer protocol
  - text: It fails with UnsupportedVersionException, because the broker does not offer ConsumerGroupHeartbeat
    correct: true
  - It silently uses the classic protocol
  - Redpanda converts it into a share group
explain: kafka-cluster.sh api-versions shows ConsumerGroupHeartbeat(68) as UNSUPPORTED on this Redpanda; group.protocol=classic works.
```

```quiz
id: rp-marker
question: A kcat transaction writes two records to an empty one-partition topic on Redpanda. What is the end offset afterwards, and why?
options:
  - 2, the two records
  - 3, because the commit marker takes an offset, as on Kafka
  - text: 4; the records sit at offsets 1 and 2, the commit marker after them, and Redpanda's log has one more entry of its own ahead of them
    correct: true
  - 0, until a consumer commits
explain: On Kafka the same transaction ends at 3 (records at 0 and 1, the marker at 2). read_committed consumers skip the marker on both, and on Redpanda the extra entry too, so count records by reading them, not from offsets.
```

```quiz
id: rp-quorum
question: Why does kafka-metadata-quorum.sh have nothing to report against Redpanda?
options:
  - It needs a password
  - text: It asks with DescribeQuorum about the KRaft quorum, and Redpanda has no KRaft; its controller is a Raft group of its own
    correct: true
  - Redpanda has no controller
  - It only works on port 9093
explain: rpk cluster info and rpk cluster health show Redpanda's controller.
```

```quiz
id: rp-classic
question: Which of these work against the lab's Redpanda unchanged?
options:
  - text: A classic consumer group with the cooperative-sticky assignor
    correct: true
  - text: kafka-consumer-groups.sh --describe and --reset-offsets
    correct: true
  - A share group with kafka-console-share-consumer.sh
  - text: An idempotent producer
    correct: true
explain: Share groups need ShareGroupHeartbeat, which this Redpanda does not advertise.
```

```task
id: rp-payments
title: The same keyed payments on both brokers
goal: |
  The setup writes `~/lab/same/payments.txt`, one `key:value` per line, and creates the topic `payments` with 3 partitions on both Kafka (9092) and Redpanda (19092).

  1. Produce the file to `payments` on both brokers so that every key lands on the same partition on both, as a Java client would put it.
  2. Read all of it as the group `ledger` on both brokers, so that each group's lag is 0.
setup: |
  @include shared/rp.sh
  stop_clients
  labdir same
  printf '%s\n' 'card-1:12.00' 'card-2:7.50' 'card-3:99.99' 'card-1:3.25' 'card-4:18.00' 'card-2:1.10' 'card-5:42.00' > /home/learner/lab/same/payments.txt
  drop_groups ledger
  ktopic payments 3
  rtopic payments 3
hints:
  - "The console producer with `--reader-property parse.key=true --reader-property key.separator=:` hashes like Java; so does kcat with `-K: -X partitioner=murmur2_random`."
  - "`kafka-console-consumer.sh --bootstrap-server localhost:PORT --topic payments --group ledger --from-beginning --max-messages 7 --timeout-ms 20000`, once per port."
checks:
  - name: Kafka holds the seven payments
    run: |
      kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic payments 2>/dev/null | awk -F: '{s += $3} END {print s}'
    expect: "7"
  - name: Redpanda holds the seven payments
    run: |
      kafka-get-offsets.sh --bootstrap-server localhost:19092 --topic payments 2>/dev/null | awk -F: '{s += $3} END {print s}'
    expect: "7"
  - name: every key is where the Java partitioner puts it, on Kafka
    run: kcat -b localhost:9092 -C -t payments -e -q -f '%k %p\n' 2>/dev/null | sort -u
    expect: |
      card-1 2
      card-2 1
      card-3 1
      card-4 2
      card-5 2
  - name: and on Redpanda
    run: kcat -b localhost:19092 -C -t payments -e -q -f '%k %p\n' 2>/dev/null | sort -u
    expect: |
      card-1 2
      card-2 1
      card-3 1
      card-4 2
      card-5 2
  - name: ledger has no lag on Kafka
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group ledger 2>/dev/null | awk '$2 == "payments" {c += $4; l += $6} END {print c, l}'
    expect: 7 0
    within: 30
  - name: ledger has no lag on Redpanda
    run: kafka-consumer-groups.sh --bootstrap-server localhost:19092 --describe --group ledger 2>/dev/null | awk '$2 == "payments" {c += $4; l += $6} END {print c, l}'
    expect: 7 0
    within: 30
solution: |
  for port in 9092 19092; do kafka-console-producer.sh --bootstrap-server localhost:$port --topic payments --reader-property parse.key=true --reader-property key.separator=: < ~/lab/same/payments.txt; done
  for port in 9092 19092; do kafka-console-consumer.sh --bootstrap-server localhost:$port --topic payments --group ledger --from-beginning --max-messages 7 --timeout-ms 20000 2>/dev/null; done
```
