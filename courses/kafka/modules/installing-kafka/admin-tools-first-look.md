---
id: admin-tools-first-look
title: A first look with the admin tools
summary: "A running node answers questions over the network: its cluster ID and endpoints from kafka-cluster.sh, the state of its KRaft quorum from kafka-metadata-quorum.sh, its feature levels from kafka-features.sh, and the protocol versions it speaks from kafka-cluster.sh api-versions, which replaces the deprecated kafka-broker-api-versions.sh in 4.4. Ask the lab's node each, through the broker port and through the controller port."
minutes: 30
objectives:
  - Tell `--bootstrap-server` (a broker) from `--bootstrap-controller` (a controller) and use each
  - Read the cluster ID and the endpoints with `kafka-cluster.sh cluster-id` and `list-endpoints`
  - Read every line of `kafka-metadata-quorum.sh describe --status` and `--replication`
  - Read `kafka-features.sh describe` and say what `metadata.version` and the other features are
  - List API versions with `kafka-cluster.sh api-versions` (4.4, KIP-1220) in place of `kafka-broker-api-versions.sh`
sources:
  - title: "KRaft: tools"
    url: https://kafka.apache.org/44/operations/kraft/
  - title: "Upgrading to 4.4.0"
    url: https://kafka.apache.org/44/getting-started/upgrade/
  - title: "ClusterTool.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/ClusterTool.java
  - title: "MetadataQuorumCommand.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/MetadataQuorumCommand.java
  - title: "FeatureCommand.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/FeatureCommand.java
---

## Broker port or controller port

Every admin tool is a small Java program that connects to the cluster with Kafka's admin client and asks it something. You tell it where to connect in one of two ways:

- **`--bootstrap-server localhost:9092`**: a broker. This is what clients and most tools use. The broker answers metadata questions from its own copy of the metadata log, and forwards changes to the controller.
- **`--bootstrap-controller localhost:9093`**: a controller, directly. Some questions only controllers can answer well, such as the state of the quorum while brokers are down, and some operations, such as removing a controller, need it.

Since 4.2 (KIP-1147) the tools name their options consistently, and every one that talks to brokers takes `--bootstrap-server`. The lab's node is combined, so 9092 and 9093 reach the same process through different doors. Tools also take `--command-config file`, a properties file of client settings such as TLS and passwords, which the security module uses.

## kafka-cluster.sh

```console runnable
$ kafka-cluster.sh cluster-id --bootstrap-server localhost:9092
Cluster ID: wZqzTJE7VMObpSxohC4XlA

$ kafka-cluster.sh list-endpoints --bootstrap-server localhost:9092
ID         HOST      PORT       RACK       STATE      ENDPOINT_TYPE  
1          localhost 9092       null       unfenced   broker         

$ kafka-cluster.sh list-endpoints --bootstrap-controller localhost:9093
ID         HOST      PORT       RACK       ENDPOINT_TYPE  
1          localhost 9093       null       controller     
```

`cluster-id` prints the ID formatting stamped on the disks, the same as `cluster.id` in `meta.properties`. `wZqzTJE7VMObpSxohC4XlA` is the lab's fixed ID: the add-on formats the node with it, so every learner sees the same one. `list-endpoints` lists the nodes a connection reaches:

- Through a broker, the **brokers**: `ID` is the `node.id`, `HOST` and `PORT` the advertised address, `RACK` the `broker.rack` setting, `null` because none is set, and `STATE` is `unfenced`, allowed to serve. A broker that has lost touch with the controller, or has just started and not caught up, is `fenced`, and `--include-fenced-brokers` lists those too.
- Through a controller, the **controllers** and their controller endpoints. That table has no `STATE` column: fencing applies to brokers only.

`kafka-cluster.sh` also has `unregister --id N`, which removes a dead broker's registration, and since 4.4 `unregister-controller --id N` for a controller; the cluster modules use them.

## kafka-metadata-quorum.sh

```console runnable
$ kafka-metadata-quorum.sh --bootstrap-server localhost:9092 describe --status
ClusterId:              wZqzTJE7VMObpSxohC4XlA
LeaderId:               1
LeaderEpoch:            1
HighWatermark:          31
MaxFollowerLag:         0
MaxFollowerLagTimeMs:   0
CurrentVoters:          [{"id": 1, "directoryId": "fXB_1R2MRNiqRvymy_2M5w", "endpoints": ["CONTROLLER://localhost:9093"]}]
CurrentObservers:       []
```

This is the KRaft quorum, the controllers agreeing on the metadata log:

- **`LeaderId`**: the controller that leads the quorum and appends to the metadata log. With one controller, it is node 1.
- **`LeaderEpoch`**: the number of the current leadership term. It rises by one at every election, so a node that sees a higher epoch knows a newer leader exists. It is 1 here: the node elected itself once, at its first start.
- **`HighWatermark`**: the offset in the metadata log up to which records are committed, copied to a majority of voters. It grows all the time, even on an idle cluster, because the active controller appends a small no-op record every `metadata.max.idle.interval.ms` (500 ms by default), so followers can tell a live leader from a dead one. Run the command twice and the number is higher the second time.
- **`MaxFollowerLag`** and **`MaxFollowerLagTimeMs`**: how far, in records and in milliseconds, the slowest voter is behind the leader. With one voter there is no follower, so 0.
- **`CurrentVoters`**: the controllers that vote, each with its id, its directory ID from `meta.properties`, and its controller endpoint.
- **`CurrentObservers`**: nodes that follow the log without voting, the brokers. On a combined node the broker is the voter itself, so it is not listed again.

```console runnable
$ kafka-metadata-quorum.sh --bootstrap-controller localhost:9093 describe --replication
NodeId	DirectoryId           	LogEndOffset	Lag	LastFetchTimestamp	LastCaughtUpTimestamp	Status	
1     	fXB_1R2MRNiqRvymy_2M5w	34          	0  	1794668834796     	1794668834796        	Leader	
```

`--replication` is the same quorum as one row per node, here asked through the controller port. Each row has its `NodeId`, its `DirectoryId`, how far its copy of the metadata log goes (`LogEndOffset`, already past the `HighWatermark` of the command before, since a few seconds went by), its `Lag` behind the leader, the last time it fetched and the last time it was caught up, in Unix milliseconds, and its `Status`: `Leader`, `Follower` or `Observer`. The leader's own row has both timestamps equal to now, and a lag of 0. `--human-readable` prints the times as "N ms ago". On a three-node cluster this table is where you see a slow controller; the KRaft module does that.

## kafka-features.sh

Features are how a cluster moves to new behaviour safely. Each node supports a range of levels for each feature, and the cluster as a whole is set to one **finalized** level that every node supports. A new release adds levels, and the operator raises the finalized level with `kafka-features.sh upgrade` once every node runs the new release.

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9092 describe
Feature: eligible.leader.replicas.version          SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 37
Feature: group.version                             SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 37
Feature: kraft.version                             SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 37
Feature: metadata.version                          SupportedMinVersion: 3.3-IV3          SupportedMaxVersion: 4.4-IV2          FinalizedVersionLevel: 4.4-IV2          Epoch: 37
Feature: share.version                             SupportedMinVersion: 0                SupportedMaxVersion: 2                FinalizedVersionLevel: 2                Epoch: 37
Feature: streams.version                           SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 37
Feature: transaction.version                       SupportedMinVersion: 0                SupportedMaxVersion: 2                FinalizedVersionLevel: 2                Epoch: 37
```

Each line is one feature: the lowest and highest level this node supports, the level the cluster is finalized at, and the `Epoch`, the metadata offset at which the finalized levels were last read. `metadata.version` is printed as a release name, `4.4-IV2`; the others as plain numbers. Every feature here is finalized at the highest level the node supports, because a freshly formatted cluster starts at the newest levels of the tool that formatted it.

- **`metadata.version`**: the format of the metadata log, and with it most of what a release adds. The 4.4 upgrade notes say controller unregistration needs `4.4-IV2`.
- **`kraft.version`**: 1 is a dynamic quorum, 0 a static one (the second lesson of this module).
- **`group.version`**: 1 turns on the new consumer group protocol of KIP-848 (Part 3).
- **`share.version`**: share groups, queues for Kafka; level 2 adds 4.4's share-group dead-letter queues (KIP-1191).
- **`streams.version`**: the Kafka Streams rebalance protocol (KIP-1071).
- **`transaction.version`**: level 2 is the stronger transaction protocol of KIP-890 (Part 2).
- **`eligible.leader.replicas.version`**: eligible leader replicas, KIP-966 (Part 5).

`kafka-features.sh` also has `upgrade`, `downgrade` and `disable`, each with `--dry-run`, and `version-mapping --release-version 4.2`, which prints the levels a release implies. This course raises a feature where a module needs it.

## kafka-cluster.sh api-versions

Every request in Kafka's protocol (Produce, Fetch, Metadata, CreateTopics...) has an **API key** and a range of versions. A client and a broker each know a range, and they use the highest version both know; that is how old clients keep working against new brokers. `api-versions` lists what each node supports:

```console runnable
$ kafka-cluster.sh api-versions --bootstrap-server localhost:9092 | cut -c1-200
localhost:9092 (id: 1 rack: null isFenced: false) -> (
	Produce(0): 0 to 13 [usable: 13],
	Fetch(1): 4 to 18 [usable: 18],
	ListOffsets(2): 1 to 11 [usable: 11],
	Metadata(3): 0 to 13 [usable: 13],
	OffsetCommit(8): 2 to 10 [usable: 10],
	OffsetFetch(9): 1 to 10 [usable: 10],
	FindCoordinator(10): 0 to 6 [usable: 6],
	JoinGroup(11): 0 to 9 [usable: 9],
	Heartbeat(12): 0 to 4 [usable: 4],
	LeaveGroup(13): 0 to 5 [usable: 5],
	SyncGroup(14): 0 to 5 [usable: 5],
	DescribeGroups(15): 0 to 6 [usable: 6],
	ListGroups(16): 0 to 5 [usable: 5],
	SaslHandshake(17): 0 to 1 [usable: 1],
	ApiVersions(18): 0 to 5 [usable: 5],
	CreateTopics(19): 2 to 7 [usable: 7],
	DeleteTopics(20): 1 to 6 [usable: 6],
	DeleteRecords(21): 0 to 2 [usable: 2],
	InitProducerId(22): 0 to 5 [usable: 5],
	OffsetForLeaderEpoch(23): 2 to 4 [usable: 4],
	AddPartitionsToTxn(24): 0 to 5 [usable: 5],
	AddOffsetsToTxn(25): 0 to 4 [usable: 4],
	EndTxn(26): 0 to 5 [usable: 5],
	WriteTxnMarkers(27): 1 to 2 [usable: 2],
	TxnOffsetCommit(28): 0 to 6 [usable: 6],
	DescribeAcls(29): 1 to 3 [usable: 3],
	CreateAcls(30): 1 to 3 [usable: 3],
	DeleteAcls(31): 1 to 3 [usable: 3],
	DescribeConfigs(32): 1 to 4 [usable: 4],
	AlterConfigs(33): 0 to 2 [usable: 2],
	AlterReplicaLogDirs(34): 1 to 2 [usable: 2],
	DescribeLogDirs(35): 1 to 5 [usable: 5],
	SaslAuthenticate(36): 0 to 2 [usable: 2],
	CreatePartitions(37): 0 to 3 [usable: 3],
	CreateDelegationToken(38): 1 to 3 [usable: 3],
	RenewDelegationToken(39): 1 to 2 [usable: 2],
	ExpireDelegationToken(40): 1 to 2 [usable: 2],
	DescribeDelegationToken(41): 1 to 3 [usable: 3],
	DeleteGroups(42): 0 to 3 [usable: 3],
	ElectLeaders(43): 0 to 2 [usable: 2],
	IncrementalAlterConfigs(44): 0 to 1 [usable: 1],
	AlterPartitionReassignments(45): 0 to 1 [usable: 1],
	ListPartitionReassignments(46): 0 [usable: 0],
	OffsetDelete(47): 0 [usable: 0],
	DescribeClientQuotas(48): 0 to 1 [usable: 1],
	AlterClientQuotas(49): 0 to 1 [usable: 1],
	DescribeUserScramCredentials(50): 0 [usable: 0],
	AlterUserScramCredentials(51): 0 [usable: 0],
	DescribeQuorum(55): 0 to 2 [usable: 2],
	UpdateFeatures(57): 0 to 2 [usable: 2],
	DescribeCluster(60): 0 to 2 [usable: 2],
	DescribeProducers(61): 0 [usable: 0],
	UnregisterBroker(64): 0 [usable: 0],
	DescribeTransactions(65): 0 [usable: 0],
	ListTransactions(66): 0 to 2 [usable: 2],
	ConsumerGroupHeartbeat(68): 0 to 1 [usable: 1],
	ConsumerGroupDescribe(69): 0 to 1 [usable: 1],
	GetTelemetrySubscriptions(71): UNSUPPORTED,
	PushTelemetry(72): UNSUPPORTED,
	ListConfigResources(74): 0 to 1 [usable: 1],
	DescribeTopicPartitions(75): 0 [usable: 0],
	ShareGroupHeartbeat(76): 1 [usable: 1],
	ShareGroupDescribe(77): 1 [usable: 1],
	ShareFetch(78): 1 to 2 [usable: 2],
	ShareAcknowledge(79): 1 to 2 [usable: 2],
	AddRaftVoter(80): 0 to 1 [usable: 1],
	RemoveRaftVoter(81): 0 [usable: 0],
	InitializeShareGroupState(83): 0 [usable: 0],
	ReadShareGroupState(84): 0 [usable: 0],
	WriteShareGroupState(85): 0 to 1 [usable: 1],
	DeleteShareGroupState(86): 0 [usable: 0],
	ReadShareGroupStateSummary(87): 0 to 1 [usable: 1],
	StreamsGroupHeartbeat(88): 0 to 1 [usable: 1],
	StreamsGroupDescribe(89): 0 to 1 [usable: 1],
	DescribeShareGroupOffsets(90): 0 to 1 [usable: 1],
	AlterShareGroupOffsets(91): 0 [usable: 0],
	DeleteShareGroupOffsets(92): 0 [usable: 0],
	StreamsGroupTopologyDescriptionUpdate(93): 0 [usable: 0],
	UnregisterController(94): 0 [usable: 0]
)

$ kafka-cluster.sh api-versions --bootstrap-controller localhost:9093 | head -3
localhost:9093 (id: 1 rack: null isFenced: false) -> (
	Produce(0): UNSUPPORTED,
	Fetch(1): 4 to 18 [usable: 18],
```

Each node is one entry: its address, then `(id: 1 rack: null isFenced: false)`, its node id, rack and fencing state, and in the parentheses after `->` one line per API: its name, its key in parentheses, the range of versions the node supports (`0` alone when it supports one version), and `usable`, the highest version both the node and this tool know. Some keys are missing from the list: 4 to 7 were ZooKeeper-era requests that 4.0 removed, and others, such as `BrokerHeartbeat` (63), go only from brokers to controllers, so a broker does not list them. `UNSUPPORTED` means the node does not serve that API: the broker has no telemetry plugin for `GetTelemetrySubscriptions` and `PushTelemetry`, and a controller does not take produce requests, as the second command shows.

The lowest versions show what 4.0 removed (KIP-896): Fetch starts at 4, ListOffsets at 1, OffsetCommit at 2 and CreateTopics at 2, so very old clients can no longer connect. Produce still reads `0 to 13`: the broker keeps advertising the old Produce versions because some librdkafka releases refuse to produce at all without them, but it rejects a request at versions 0 to 2.

```console runnable
$ kafka-broker-api-versions.sh --bootstrap-server localhost:9092 2>&1 | head -2
WARNING: kafka-broker-api-versions.sh is deprecated and will be removed in the next major release. Use 'kafka-cluster.sh api-versions' instead.
localhost:9092 (id: 1 rack: null isFenced: false) -> (
```

Before 4.4 this was `kafka-broker-api-versions.sh`. It still works and prints the same list, after a `WARNING:` line on stderr (the `2>&1` brings it into the pipe), but it is deprecated (KIP-1220) and goes in the next major release; scripts should move to `kafka-cluster.sh api-versions`, which also reaches controllers.

## No topics yet

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list
```

It prints nothing: the node holds no topics. Internal topics such as `__consumer_offsets` appear only when they are first needed, when a consumer group commits for the first time, and `__cluster_metadata` is never listed: it belongs to KRaft, not to the brokers. The next module creates the first topic.

```mistakes
- **Pointing `--bootstrap-controller` at a broker port, or `--bootstrap-server` at a controller port.** The tool fails or times out; match the option to the port.
- **Reading `HighWatermark` as data in your topics.** It is the metadata log's offset, and it grows on its own every half second.
- **Upgrading `metadata.version` before every node runs the new release.** A node that does not support the level cannot follow the log.
- **Keeping `kafka-broker-api-versions.sh` in scripts.** It is deprecated in 4.4; use `kafka-cluster.sh api-versions`.
- **Expecting `__cluster_metadata` in `kafka-topics.sh --list`.** It is KRaft's log, not a topic you manage.
```

## Practice

```quiz
id: at-controller
question: Which option makes a tool talk to a controller directly?
options:
  - "`--bootstrap-server localhost:9093`"
  - text: "`--bootstrap-controller localhost:9093`"
    correct: true
  - "`--controller localhost:9093`"
  - "`--zookeeper localhost:2181`"
explain: There is no ZooKeeper in Kafka 4.
```

```quiz
id: at-leader-epoch
question: In `describe --status`, what does `LeaderEpoch` count?
options:
  - Seconds since the leader started
  - text: Leadership terms; it rises by one at every election
    correct: true
  - Records in the metadata log
  - Voters
explain: A node that sees a higher epoch knows a newer leader exists.
```

```quiz
id: at-finalized
question: "What is a feature's `FinalizedVersionLevel`?"
options:
  - The highest level this node supports
  - text: The level the whole cluster runs at, which every node must support
    correct: true
  - The level the next release will set
  - The release of the formatting tool
explain: An operator raises it with kafka-features.sh upgrade after every node is upgraded.
```

```quiz
id: at-api
question: Which command replaces `kafka-broker-api-versions.sh` in 4.4?
options:
  - "`kafka-features.sh describe`"
  - text: "`kafka-cluster.sh api-versions`"
    correct: true
  - "`kafka-metadata-quorum.sh describe --status`"
  - "`kafka-configs.sh --describe`"
explain: It also works with --bootstrap-controller.
```

```task
id: at-metadata-version
title: Record the metadata version
goal: |
  Write the lab node's finalized `metadata.version`, as `kafka-features.sh` prints it (for example `4.2-IV1`), and nothing else, to `/home/learner/lab/metadata-version.txt`.
setup: mkdir -p /home/learner/lab && rm -f /home/learner/lab/metadata-version.txt
hints:
  - "`kafka-features.sh --bootstrap-server localhost:9092 describe`"
  - "The value is the word after `FinalizedVersionLevel:` on the `Feature: metadata.version` line; awk can loop over the words of a line."
checks:
  - name: the file holds a 4.4 metadata version
    run: cat /home/learner/lab/metadata-version.txt
    match: '4\.4-IV[0-9]+'
  - name: it is the finalized one
    run: |
      a=$(cat /home/learner/lab/metadata-version.txt 2>/dev/null)
      [ -n "$a" ] || { echo "metadata-version.txt is missing or empty"; exit 0; }
      kafka-features.sh --bootstrap-server localhost:9092 describe 2>/dev/null | grep 'Feature: metadata.version' | grep -q "FinalizedVersionLevel: *$a[[:space:]]" && echo finalized || echo "not the finalized level: $a"
    expect: finalized
solution: |
  kafka-features.sh --bootstrap-server localhost:9092 describe | awk '$2 == "metadata.version" { for (i = 1; i < NF; i++) if ($i == "FinalizedVersionLevel:") print $(i + 1) }' > ~/lab/metadata-version.txt
```

```task
id: at-quorum
title: Save the quorum's state
goal: |
  Ask the lab node's controller port, directly, for the status of the KRaft quorum, and save the whole output to `/home/learner/lab/quorum.txt`.
setup: mkdir -p /home/learner/lab && rm -f /home/learner/lab/quorum.txt
hints:
  - "`kafka-metadata-quorum.sh --bootstrap-controller localhost:9093 describe --status`"
checks:
  - name: quorum.txt shows node 1 leading
    run: awk '/^LeaderId:/{print $2}' /home/learner/lab/quorum.txt
    expect: "1"
  - name: it has the lab's cluster ID
    run: |
      a=$(awk '/^ClusterId:/{print $2}' /home/learner/lab/quorum.txt)
      b=$(kafka-cluster.sh cluster-id --bootstrap-server localhost:9092 2>/dev/null | sed -n 's/^Cluster ID: //p')
      [ -n "$a" ] && [ "$a" = "$b" ] && echo same || echo "file: $a, node: $b"
    expect: same
solution: |
  kafka-metadata-quorum.sh --bootstrap-controller localhost:9093 describe --status > ~/lab/quorum.txt
```
