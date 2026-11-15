---
id: what-the-controller-does
title: What the controller does
summary: "Brokers move records; the controller decides everything else. It registers brokers and fences the ones that stop heartbeating, creates topics and places their partitions, picks partition leaders and records every ISR change, and stores configs, ACLs, quotas and feature levels. One controller is active at a time and the others stand by. Create a topic and change a config on the lab's node, follow the request from the broker to the controller, and find the records the controller wrote."
minutes: 30
objectives:
  - List the controller's jobs and say which requests a broker forwards to it
  - Tell the active controller from its standby voters
  - Explain broker registration, broker epochs, heartbeats and fencing, with `broker.heartbeat.interval.ms` and `broker.session.timeout.ms`
  - Say who decides a partition's leader and ISR, and how a leader asks for an ISR change
  - Find the `TOPIC_RECORD`, `PARTITION_RECORD`, `CONFIG_RECORD`, `REGISTER_BROKER_RECORD` and `BROKER_REGISTRATION_CHANGE_RECORD` the controller wrote, with `kafka-dump-log.sh`
sources:
  - title: "KRaft"
    url: https://kafka.apache.org/44/operations/kraft/
  - title: "Design: replication"
    url: https://kafka.apache.org/44/design/design/
  - title: "KIP-500: Replace ZooKeeper with a self-managed metadata quorum"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-500%3A+Replace+ZooKeeper+with+a+Self-Managed+Metadata+Quorum
  - title: "KIP-631: The quorum-based Kafka controller"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-631%3A+The+Quorum-based+Kafka+Controller
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
resources:
  - title: "Metadata record schemas in Kafka 4.4"
    url: https://github.com/apache/kafka/tree/4.4/metadata/src/main/resources/common/metadata
    kind: reference
    note: One JSON file per record type the controller writes, with every field and what it means.
---

## Two kinds of work

[[installing-kafka]] split a Kafka cluster into brokers, which hold the data, and controllers, which hold the metadata. This module is about the second half. A broker can append a record to a partition it leads without asking anyone, but almost every other decision in a cluster is the controller's:

- **Cluster membership.** Every broker **registers** with the controller when it starts, and the controller hands it a **broker epoch**, a number that grows with each registration, so a broker that restarts is told apart from its old self. The broker then sends a heartbeat every `broker.heartbeat.interval.ms` (2 seconds by default). A broker the controller has not heard from for `broker.session.timeout.ms` (9 seconds) is **fenced**: it stays registered, but clients are no longer sent to it and it may not lead partitions. When it catches up again, the controller **unfences** it.
- **Topics and partitions.** Creating a topic is a controller decision: it gives the topic an ID, decides which brokers hold each partition's replicas, and picks each partition's first leader.
- **Leaders and ISRs.** When a broker is fenced or shuts down, the controller picks a new leader for each partition it led, from the in-sync replicas. When a leader sees a follower fall behind or catch up, it does not change the ISR itself: it sends an `AlterPartition` request, and the controller records the change. The design page puts it plainly: the controller "is responsible for electing one of the remaining members of the ISR to serve as the new leader", and doing that for many partitions at once is what makes elections cheap ([design](https://kafka.apache.org/44/design/design/)).
- **Configs.** Topic overrides, dynamic broker settings and cluster-wide defaults set with `kafka-configs.sh`.
- **Security and limits.** ACLs (with the standard authorizer), SCRAM credentials, delegation tokens and client quotas.
- **Features.** The finalized levels of `metadata.version` and the other features that `kafka-features.sh` reads and raises.
- **Producer ID blocks.** Brokers ask the controller for ranges of producer IDs to hand to idempotent and transactional producers.

All of it is stored as records in one log, `__cluster_metadata`, which the next lesson reads in full.

### The active controller and its standbys

A production cluster usually has three or five controllers, but only one of them does all of this at any moment: the **active controller**, the leader of the KRaft quorum. The others are **standby** voters. The KRaft page says "each controller is either an active or a hot standby for the current active controller" ([KRaft](https://kafka.apache.org/44/operations/kraft/)): they copy every record the active controller writes and keep the whole metadata in memory, so when the active one fails, a standby takes over without first loading anything. How that election works is the third lesson.

### Requests go through a broker

Clients and tools talk to brokers, not to controllers. When a request needs a controller decision, such as `CreateTopics`, `IncrementalAlterConfigs` or `CreateAcls`, the broker that received it **forwards** it to the active controller and relays the answer. KIP-500 planned it that way so old clients keep working: "the brokers will forward these requests to the active controller" ([KIP-500](https://cwiki.apache.org/confluence/display/KAFKA/KIP-500%3A+Replace+ZooKeeper+with+a+Self-Managed+Metadata+Quorum)).

The changes travel back the other way by **pull**. Every broker follows the metadata log, fetching new records from the active controller the way a follower fetches a partition, and applies them to its own copy, its **metadata image**. Nothing is pushed. A broker that falls behind catches up from its last offset, and a broker that cannot reach the controller is fenced rather than left serving stale metadata.

KIP-631 adds a rule worth remembering: the active controller "must not make this future state 'visible' to the rest of the cluster until it has been made persistent" ([KIP-631](https://cwiki.apache.org/confluence/display/KAFKA/KIP-631%3A+The+Quorum-based+Kafka+Controller)). Persistent here means **committed** to the metadata log, which in KRaft's Raft means copied to a majority of the controllers. A `Created topic` reply means the topic is on a majority of controllers' disks.

## Watching it on the lab's node

The lab's node is combined: one process with a broker and a controller in it, so it is also the active controller. Create a topic and change one of its configs:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 3
Created topic orders.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name orders --alter --add-config retention.ms=86400000
Completed updating config for topic orders.
```

Both tools connected to the broker on 9092. The broker forwarded each request to the controller, the controller wrote the records, and the broker answered once they were committed. The controller logs what it did to its own file, `controller.log`, next to `server.log`:

```console runnable
$ grep -E 'active controller|CreateTopics|orders' /var/log/kafka/controller.log | cut -c1-180
[2026-11-15 01:07:19,536] INFO [QuorumController id=1] Becoming the active controller at epoch 1, next write offset 3. (org.apache.kafka.controller.QuorumController)
[2026-11-15 01:07:25,400] INFO [QuorumController id=1] CreateTopics result(s): CreatableTopic(name='orders', numPartitions=3, replicationFactor=-1, assignments=[], configs=[]): SUC
[2026-11-15 01:07:25,400] INFO [QuorumController id=1] Replayed TopicRecord for topic orders with topic ID vKPx2cjJSda9RowqAB5PoA. (org.apache.kafka.controller.ReplicationControlMa
[2026-11-15 01:07:25,401] INFO [QuorumController id=1] Replayed PartitionRecord for new partition orders-0 with topic ID vKPx2cjJSda9RowqAB5PoA and PartitionRegistration(replicas=[
[2026-11-15 01:07:25,403] INFO [QuorumController id=1] Replayed PartitionRecord for new partition orders-1 with topic ID vKPx2cjJSda9RowqAB5PoA and PartitionRegistration(replicas=[
[2026-11-15 01:07:25,403] INFO [QuorumController id=1] Replayed PartitionRecord for new partition orders-2 with topic ID vKPx2cjJSda9RowqAB5PoA and PartitionRegistration(replicas=[
[2026-11-15 01:07:26,786] INFO [QuorumController id=1] Replayed ConfigRecord for ConfigResource(type=TOPIC, name='orders') which set configuration retention.ms to 86400000 (org.apa
```

`QuorumController id=1` is the controller half of node 1. `Becoming the active controller at epoch 1` is the moment it won the quorum's first election; `next write offset 3` is where in the metadata log its first record would go, after the three Raft records of that election at offsets 0 to 2, which the next lesson reads. `CreateTopics result(s)` is the forwarded request and its outcome: `replicationFactor=-1` means the tool asked for the default, which on this node is 1. **Replayed** means the controller applied a record to its in-memory state after writing it, which is the only way its state ever changes: the log first, then the memory.

`cut -c1-180` only keeps long lines from wrapping.

### The records it wrote

`kafka-dump-log.sh` with `--cluster-metadata-decoder`, which [[installing-kafka]] used on the zero checkpoint, also reads the live log segment. Count the record types in it:

```console runnable
$ kafka-dump-log.sh --cluster-metadata-decoder --files /var/lib/kafka/data/__cluster_metadata-0/00000000000000000000.log | grep -o '"type":"[A-Z_]*"' | sort | uniq -c
      1 "type":"BEGIN_TRANSACTION_RECORD"
      2 "type":"BROKER_REGISTRATION_CHANGE_RECORD"
      2 "type":"CONFIG_RECORD"
      1 "type":"END_TRANSACTION_RECORD"
      6 "type":"FEATURE_LEVEL_RECORD"
     15 "type":"NO_OP_RECORD"
      3 "type":"PARTITION_RECORD"
      1 "type":"REGISTER_BROKER_RECORD"
      1 "type":"REGISTER_CONTROLLER_RECORD"
      1 "type":"TOPIC_RECORD"
```

`grep -o` pulls out each record's `"type"`, and `sort | uniq -c` counts them, in alphabetical order. The node reads the same file it is writing to, and that is safe: the tool only reads. What each type is, starting with the first records the node wrote:

- **`BEGIN_TRANSACTION_RECORD`**, six **`FEATURE_LEVEL_RECORD`**s, a **`CONFIG_RECORD`** and **`END_TRANSACTION_RECORD`**: on its first election the controller copied the bootstrap records that formatting wrote, the finalized level of `metadata.version` and of five other features, into the log. Because the eligible leader replicas feature is on, it added one more record: the cluster-wide default of `min.insync.replicas`. The begin and end records wrap them in a metadata transaction, so a reader applies all of them or none.
- **`REGISTER_CONTROLLER_RECORD`**: the controller half registered its endpoint, so tools that ask with `--bootstrap-controller` can find it.
- **`REGISTER_BROKER_RECORD`**: the broker half registered: its id, its new broker epoch, its listeners, the feature levels it supports, its rack, and `fenced: true`. Every broker starts fenced.
- **`BROKER_REGISTRATION_CHANGE_RECORD`**, two here: changes to that registration. One of them is the controller unfencing the broker once it had caught up with the metadata log. Its `fenced` field is `-1` for unfence, `1` for fence and `0` for no change; the same record type also carries controlled shutdown and changes to the broker's log directories. Older releases wrote separate `FenceBrokerRecord` and `UnfenceBrokerRecord` types; 4.4 uses this one.
- **`TOPIC_RECORD`**: the topic `orders` and its ID.
- **`PARTITION_RECORD`**, three of them: one per partition, with its replicas, ISR and leader.
- **`CONFIG_RECORD`**: `retention.ms` on the topic. With the cluster default above, that makes two.
- **`NO_OP_RECORD`**, 15 here: the active controller appends one every `metadata.max.idle.interval.ms` (500 ms), so standbys and brokers can tell an idle leader from a dead one and the high watermark keeps moving. The count grows by two every second the node is up, so yours will be different.

Look at the records of the topic and the configs. `sed 's/.*payload: //'` drops everything before the JSON:

```console runnable
$ kafka-dump-log.sh --cluster-metadata-decoder --files /var/lib/kafka/data/__cluster_metadata-0/00000000000000000000.log | grep -E '"type":"(TOPIC|PARTITION|CONFIG)_RECORD"' | sed 's/.*payload: //'
{"type":"CONFIG_RECORD","version":0,"data":{"resourceType":4,"resourceName":"","name":"min.insync.replicas","value":"1"}}
{"type":"TOPIC_RECORD","version":0,"data":{"name":"orders","topicId":"vKPx2cjJSda9RowqAB5PoA"}}
{"type":"PARTITION_RECORD","version":2,"data":{"partitionId":0,"topicId":"vKPx2cjJSda9RowqAB5PoA","replicas":[1],"isr":[1],"removingReplicas":[],"addingReplicas":[],"leader":1,"leaderEpoch":0,"partitionEpoch":0,"directories":["32v5z0ITSK6SjkK6bzEi7Q"]}}
{"type":"PARTITION_RECORD","version":2,"data":{"partitionId":1,"topicId":"vKPx2cjJSda9RowqAB5PoA","replicas":[1],"isr":[1],"removingReplicas":[],"addingReplicas":[],"leader":1,"leaderEpoch":0,"partitionEpoch":0,"directories":["32v5z0ITSK6SjkK6bzEi7Q"]}}
{"type":"PARTITION_RECORD","version":2,"data":{"partitionId":2,"topicId":"vKPx2cjJSda9RowqAB5PoA","replicas":[1],"isr":[1],"removingReplicas":[],"addingReplicas":[],"leader":1,"leaderEpoch":0,"partitionEpoch":0,"directories":["32v5z0ITSK6SjkK6bzEi7Q"]}}
{"type":"CONFIG_RECORD","version":0,"data":{"resourceType":2,"resourceName":"orders","name":"retention.ms","value":"86400000"}}
```

Each payload has a `type`, a `version` of that record's schema, and the `data`. The first line is the cluster-wide `min.insync.replicas` from the bootstrap transaction; the other five are the topic's:

- **`TOPIC_RECORD`**: `name` and `topicId`. The ID is what every later record uses; the name appears only here.
- **`PARTITION_RECORD`**: `partitionId` and the `topicId` it belongs to. `replicas` lists the brokers that hold it, the first being the preferred leader; `isr` the in-sync ones; `removingReplicas` and `addingReplicas` are filled during a reassignment ([[reassignment-and-scaling]]). `leader` is the broker that leads it. `leaderEpoch` counts leader changes of this partition and `partitionEpoch` counts every change to its record; both start at 0. `directories` names the log directory on each replica, by the `directory.id` from `meta.properties`. The record has two more fields, `eligibleLeaderReplicas` and `lastKnownElr`, for eligible leader replicas ([[replication-and-isr]]); they are optional fields, left out of the dump while they are empty.
- **`CONFIG_RECORD`**: `resourceType` 2 is a topic and 4 a broker, then the resource's name, the setting and its value, always as a string. A broker resource with an empty name, as in the first line, is the default for every broker in the cluster. Deleting an override writes a `CONFIG_RECORD` with a `null` value.

Later changes to a partition are written as **`PARTITION_CHANGE_RECORD`**s, which carry only the fields that changed: a new `leader`, a new `isr`. A partition's state is its `PARTITION_RECORD` with every later change applied in order. On one node nothing ever moves, so this log has none.

### Where clients think the controller is

Ask kcat for the cluster's metadata:

```console runnable
$ kcat -b localhost:9092 -L | head -3
Metadata for all topics (from broker 1: localhost:9092/1):
 1 brokers:
  broker 1 at localhost:9092 (controller)
```

The metadata response has a `ControllerId` field, a leftover from the ZooKeeper days when clients sent admin requests straight to the controller broker. In KRaft the controllers are not brokers and do not appear in the metadata clients get, so a broker fills the field with the id of a live broker, which then forwards. On this node it is node 1 either way; on a cluster with dedicated controllers the "controller" kcat names is a broker, not the active controller. To find the real one, ask the quorum, which the third lesson does.

```mistakes
- **Thinking brokers vote on leaders.** The active controller picks every partition leader and records every ISR change; brokers only ask.
- **Expecting a fenced broker to vanish.** It stays registered with its partitions; it is only kept away from clients and from leadership until it heartbeats again.
- **Taking kcat's "(controller)" for the active controller.** In KRaft that field names a broker that forwards; the quorum's leader is the active controller.
- **Reading the NO_OP_RECORD flood as a problem.** It is the active controller's heartbeat in the log, two a second.
- **Looking for topic names in PARTITION_RECORDs.** Partitions refer to their topic by ID; only the TOPIC_RECORD has the name.
```

## Practice

```quiz
id: wc-isr
question: A partition leader sees a follower fall behind. Who removes the follower from the ISR?
options:
  - The leader, by writing the new ISR itself
  - text: The active controller, after the leader sends it an AlterPartition request
    correct: true
  - The follower, by leaving
  - Every broker votes
explain: The controller records the change in the metadata log, and every broker learns it from there.
```

```quiz
id: wc-fence
question: The controller has not heard a heartbeat from broker 3 for longer than `broker.session.timeout.ms`. What happens to broker 3?
options:
  - It is unregistered and its partitions are deleted
  - text: It is fenced, kept registered but away from clients and leadership, and leaders of its partitions are moved
    correct: true
  - Nothing until it restarts
  - Its broker epoch is reset to 0
explain: Fencing is temporary; registration is the cluster's long-term memory of the broker.
```

```quiz
id: wc-forward
question: "`kafka-topics.sh --create` connects to a broker on 9092. How does the topic get created?"
options:
  - The broker creates it and tells the controller afterwards
  - text: The broker forwards the request to the active controller, which writes the records; the broker replies once they are committed
    correct: true
  - The tool connects to the controller port on its own
  - The broker writes it to ZooKeeper
explain: Brokers forward every request that needs a controller decision.
```

```quiz
id: wc-noop
question: Why does an idle cluster's metadata log keep growing?
options:
  - It logs every produce request
  - text: The active controller appends a NoOp record every metadata.max.idle.interval.ms, 500 ms by default
    correct: true
  - Brokers write their heartbeats to it
  - Snapshots are appended to it
explain: Followers can tell a live leader from a dead one, and the high watermark keeps advancing.
```

```quiz
id: wc-unfence
question: Which record does Kafka 4.4 write when it unfences a broker?
options:
  - UNFENCE_BROKER_RECORD
  - text: "BROKER_REGISTRATION_CHANGE_RECORD with fenced -1"
    correct: true
  - REGISTER_BROKER_RECORD
  - PARTITION_CHANGE_RECORD
explain: 1 fences, -1 unfences, 0 leaves it as it was.
```

```task
id: wc-records
title: The records behind a topic
goal: |
  Create the topic `audit` on the lab's node with 2 partitions and `retention.ms` set to `604800000`. Then decode the node's metadata log segment, `/var/lib/kafka/data/__cluster_metadata-0/00000000000000000000.log`, and save only its `TOPIC_RECORD`, `PARTITION_RECORD` and `CONFIG_RECORD` lines to `/home/learner/lab/controller-records.txt`.
setup: |
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/controller-records.txt
hints:
  - "`--config retention.ms=604800000` on `kafka-topics.sh --create` sets it in the same request."
  - "`grep -E '\"type\":\"(TOPIC|PARTITION|CONFIG)_RECORD\"'` keeps the three types."
checks:
  - name: audit has 2 partitions and the retention override
    run: |
      kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic audit 2>/dev/null | head -1 | grep -o -e 'PartitionCount: [0-9]*' -e 'retention.ms=[0-9]*'
    expect: |
      PartitionCount: 2
      retention.ms=604800000
  - name: the file has audit's TOPIC_RECORD and no NoOp records
    run: |
      f=/home/learner/lab/controller-records.txt
      id=$(kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic audit 2>/dev/null | head -1 | sed -n 's/.*TopicId: \([^[:space:]]*\).*/\1/p')
      [ -n "$id" ] && grep -c "\"type\":\"TOPIC_RECORD\".*\"name\":\"audit\",\"topicId\":\"$id\"" $f; grep -c NO_OP_RECORD $f
    expect: |
      1
      0
  - name: it has one PARTITION_RECORD per partition of audit
    run: |
      id=$(kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic audit 2>/dev/null | head -1 | sed -n 's/.*TopicId: \([^[:space:]]*\).*/\1/p')
      [ -n "$id" ] && grep '"type":"PARTITION_RECORD"' /home/learner/lab/controller-records.txt | grep -c "\"topicId\":\"$id\""
    expect: "2"
  - name: it has the retention CONFIG_RECORD
    run: grep -q '"resourceName":"audit","name":"retention.ms","value":"604800000"' /home/learner/lab/controller-records.txt && echo found
    expect: found
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic audit --partitions 2 --config retention.ms=604800000
  kafka-dump-log.sh --cluster-metadata-decoder --files /var/lib/kafka/data/__cluster_metadata-0/00000000000000000000.log | grep -E '"type":"(TOPIC|PARTITION|CONFIG)_RECORD"' > ~/lab/controller-records.txt
```
