---
id: where-kafka-came-from
title: Where Kafka came from
summary: "Kafka was built at LinkedIn around 2010 to move activity data, described in a 2011 paper, given to Apache the same year, and rebuilt over fifteen years into the platform it is today: KRaft instead of ZooKeeper since 4.0, queues since 4.2, and Connect, Streams and clients around the broker. Ask the running node for its version and its KRaft quorum."
minutes: 30
objectives:
  - Tell the short history of Kafka, from LinkedIn and the 2011 NetDB paper to Apache Kafka 4.4
  - Name the design choices of the original paper that still hold, and the ones that changed
  - Say what KRaft replaced and why Kafka 4 runs without ZooKeeper
  - Name the five APIs and the ecosystem around the broker
  - Read the version of the Kafka tools and the state of the KRaft quorum on the running node
sources:
  - title: "Kafka: a Distributed Messaging System for Log Processing (Kreps, Narkhede, Rao, NetDB 2011)"
    url: https://people.csail.mit.edu/matei/courses/2015/6.S897/readings/kafka.pdf
  - title: "Apache Kafka 4.4: Introduction"
    url: https://kafka.apache.org/44/getting-started/introduction/
  - title: "Apache Kafka 4.4: Ecosystem"
    url: https://kafka.apache.org/44/getting-started/ecosystem/
  - title: "Apache Kafka 4.0.0 release announcement"
    url: https://kafka.apache.org/blog/2025/03/18/apache-kafka-4.0.0-release-announcement/
  - title: "Apache Kafka downloads"
    url: https://kafka.apache.org/community/downloads/
  - title: "Apache Kafka 4.4.0 release notes"
    url: https://downloads.apache.org/kafka/4.4.0/RELEASE_NOTES.html
  - title: "Kafka in the Apache Incubator"
    url: https://incubator.apache.org/projects/kafka.html
resources:
  - title: "Kafka Improvement Proposals"
    url: https://cwiki.apache.org/confluence/display/KAFKA/Kafka+Improvement+Proposals
    kind: reference
    note: "Every change to Kafka's protocol, tools or behaviour starts as a KIP; this course names them where they matter."
  - title: "Kafka clients"
    url: https://cwiki.apache.org/confluence/display/KAFKA/Clients
    kind: reference
    note: "The community's list of clients for other languages."
---

## LinkedIn, 2010

By 2010 LinkedIn had a problem every large website has: a flood of **activity data**, page views, searches, clicks and service metrics, that many systems needed. The search team, the recommendation models, the news feed, the monitoring and the data warehouse all wanted the same events, some in seconds and some in a nightly load. Each was fed by its own pipeline.

Jay Kreps, Neha Narkhede and Jun Rao built Kafka to be the one place those events went. Their paper, "Kafka: a Distributed Messaging System for Log Processing", was presented at the NetDB workshop in Athens in June 2011, when Kafka had been in production at LinkedIn for over six months and was "processing hundreds of gigabytes of new data each day" ([NetDB 2011](https://people.csail.mit.edu/matei/courses/2015/6.S897/readings/kafka.pdf)).

The paper explains why the existing systems did not fit. Enterprise message brokers offered rich delivery guarantees that log data did not need, were not built for throughput (one cited API could not batch several messages into one request), were "weak in distributed support", and assumed "near immediate consumption of messages", so their performance fell when messages piled up for an offline consumer such as a warehouse load. Log aggregators such as Facebook's Scribe and Cloudera's Flume moved data into Hadoop in bulk but were built for offline consumption. Kafka was to do both: a messaging API for real-time consumers, and the throughput and retention of a log aggregator.

## The ideas in the 2011 paper

Most of what makes Kafka Kafka was in that first paper:

- **Topics split into partitions, spread over brokers**, so a topic grows past one machine.
- **Each partition is a log** stored as a set of segment files of about the same size, and a producer's message is simply appended to the last one.
- **No message ids.** "Each message is addressed by its logical offset in the log", so the broker needs no index from ids to locations.
- **Pull.** Consumers fetch at their own rate, so none is "flooded by messages pushed faster than it can handle", and the pull model "makes it easy to rewind a consumer".
- **A stateless broker.** The broker does not record what each consumer read. Messages are deleted by "a simple time-based SLA for the retention policy", typically 7 days, which is still Kafka's default retention today.
- **Consumer groups.** Each message goes to one consumer in a group, and every group gets every message.
- **The page cache and `sendfile`.** Kafka leaves caching to the operating system and sends file data to the network without copying it through the application, which [[the-log-on-disk]] and the design document come back to.
- **At-least-once delivery.** "Kafka only guarantees at-least-once delivery." Exactly-once was not offered, and applications that cared about duplicates had to remove them.

Some of that changed. The paper's brokers did not replicate data, and ZooKeeper held the list of brokers and each group's offsets. Replication came in Kafka 0.8; offsets moved into a Kafka topic, `__consumer_offsets`; idempotent and transactional producers made exactly-once processing possible within Kafka (the [[transactions-and-exactly-once]] module); and Kafka 4 removed ZooKeeper altogether.

## Apache, and fifteen years

Kafka was open-sourced in early 2011 and entered the Apache Incubator in July 2011; it became a top-level Apache project in October 2012 ([Apache Incubator](https://incubator.apache.org/projects/kafka.html)). It is developed in the open under the Apache License 2.0, and every change to its protocol, configuration or tools is proposed and voted on as a **KIP**, a Kafka Improvement Proposal. KIPs have numbers, and this course names the ones behind the features it teaches: KIP-500 for KRaft, KIP-848 for the new consumer rebalance protocol, KIP-932 for share groups.

In 2014 the three authors left LinkedIn and founded Confluent, which sells a managed Kafka service and its own platform around it, and employs many of Kafka's committers. IBM completed its purchase of Confluent in March 2026. Apache Kafka itself is the open-source project this course teaches; where a feature is Confluent's and not Apache's, the course says so.

## Kafka 4: KRaft, and queues

For most of its life a Kafka cluster needed a second distributed system beside it: **Apache ZooKeeper**, which stored the cluster's metadata (brokers, topics, partition leaders, configuration) and elected the **controller**, the broker that manages the cluster. ZooKeeper had to be deployed, secured, monitored and upgraded separately, and the controller had to load all metadata from it after a failover, which was slow on large clusters.

**KRaft** (Kafka Raft, KIP-500) moves the metadata into Kafka itself: a set of **controller** nodes keep it in an internal log, `__cluster_metadata`, replicated between them with the Raft consensus protocol, and brokers follow that log. Kafka 4.0, released on 18 March 2025, was "the first major release to operate entirely without Apache ZooKeeper" ([4.0 announcement](https://kafka.apache.org/blog/2025/03/18/apache-kafka-4.0.0-release-announcement/)). The same release made the KIP-848 consumer protocol generally available, gave early access to share groups ("Queues for Kafka"), and set Java 17 as the minimum for brokers, Connect and tools (Java 11 for clients and Streams).

The 4.x releases since ([downloads](https://kafka.apache.org/community/downloads/)):

| Release | Date | What it brought, among others |
| --- | --- | --- |
| 4.0.0 | 2025-03-18 | No ZooKeeper; KIP-848 GA; share groups in early access |
| 4.1.0 | 2025-09-02 | Share groups in preview |
| 4.2.0 | 2026-02-17 | Share groups production-ready; Java 25 supported |
| 4.3.0 | 2026-05-22 | A warning for consumers still on the classic group protocol |
| 4.4.0 | 2026-10-22 | Dead-letter topics for share groups (KIP-1191); `broker.id` deprecated |

This course is built on **Apache Kafka 4.4.0** with Java 25. ZooKeeper appears once more, in [[kraft-and-the-controller]], so that you can read older material and know how clusters migrated.

## The platform around the broker

The broker stores and serves events. Around it, Apache Kafka ships five APIs ([Introduction](https://kafka.apache.org/44/getting-started/introduction/)):

- **Admin API**: manage and inspect topics, brokers and other Kafka objects. Most of the `kafka-*.sh` tools in this course are built on it or on the two below; a few, such as `kafka-storage.sh`, work on files directly.
- **Producer API**: write streams of events to topics.
- **Consumer API**: read streams of events from topics.
- **Kafka Streams API**: a Java library for stream processing applications, with transformations, aggregations, joins and windows over topics ([[kafka-streams-basics]]).
- **Kafka Connect API**: a framework for **connectors** that import data from other systems into Kafka and export it out, such as a database's changes or files in object storage ([[kafka-connect]]).

These are Java libraries. Other languages use other clients: most, including the Node client this course uses, are built on **librdkafka**, a C library maintained by Confluent; [[other-clients]] tours them. Beyond the distribution, "there are a plethora of tools that integrate with Kafka" ([Ecosystem](https://kafka.apache.org/44/getting-started/ecosystem/)): schema registries, stream processors such as Apache Flink, user interfaces and operators for Kubernetes, each in the module that needs it.

## Ask the node

Every Kafka tool prints the version it belongs to, and nothing else:

```console runnable
$ kafka-topics.sh --version
4.4.0
```

The node in the sandbox runs in KRaft mode as a broker and a controller in one process. `kafka-metadata-quorum.sh` asks about the controller quorum:

```console runnable
$ kafka-metadata-quorum.sh --bootstrap-server localhost:9092 describe --status
ClusterId:              wZqzTJE7VMObpSxohC4XlA
LeaderId:               1
LeaderEpoch:            1
HighWatermark:          24
MaxFollowerLag:         0
MaxFollowerLagTimeMs:   0
CurrentVoters:          [{"id": 1, "directoryId": "fXB_1R2MRNiqRvymy_2M5w", "endpoints": ["CONTROLLER://localhost:9093"]}]
CurrentObservers:       []
```

- **`describe --status`** prints the state of the metadata quorum.
- **`ClusterId`** is the id the storage was formatted with. Every node of a cluster carries the same one, and a node formatted for another cluster refuses to join.
- **`LeaderId`** is the controller that leads the quorum and writes the metadata log, here node 1, the only one.
- **`LeaderEpoch`** counts leader elections: it rises each time a new leader is chosen.
- **`HighWatermark`** is how far the metadata log is committed. It grows as the cluster changes and with the controllers' regular heartbeat records, so yours will differ.
- **`MaxFollowerLag`** and **`MaxFollowerLagTimeMs`** say how far the slowest follower trails the leader, 0 with no followers.
- **`CurrentVoters`** are the controllers that vote in elections. Each is a small JSON object: its node `id`, 1 here; a `directoryId`, a random id given to the controller's metadata log directory when the storage was formatted, so that a disk replaced under the same node id is not mistaken for the old one; and its `endpoints`, the controller listener on port 9093.
- **`CurrentObservers`** are nodes that follow the metadata log without voting: brokers that are not controllers. The list is empty here, because the only node is itself a voter.

There is no ZooKeeper anywhere in this output, or on the machine. [[kraft-and-the-controller]] reads the metadata log itself.

```mistakes
- **Following a tutorial that starts ZooKeeper.** Anything written for Kafka 3.x or older may; Kafka 4 cannot run with it.
- **Calling Kafka a queue that deletes on read.** It never did; the 2011 paper already deleted by time, not by consumption.
- **Taking a Confluent feature for an Apache Kafka one.** Confluent Platform and Confluent Cloud add their own components; the course names them as such.
- **Assuming every client is the Java one.** Most other languages use librdkafka, with its own configuration names and defaults.
```

## Practice

```quiz
id: kh-origin
question: What problem was Kafka first built to solve at LinkedIn?
options:
  - Replacing the relational database
  - text: Moving large volumes of activity and log data to many systems, both real-time and offline
    correct: true
  - Sending email
  - Running batch jobs on Hadoop
explain: Page views, searches, clicks and metrics, for search, recommendations, monitoring and the warehouse.
```

```quiz
id: kh-paper
question: Which of these design choices were already in the 2011 paper?
options:
  - text: Consumers pull and track their own offset
    correct: true
  - text: Messages are deleted by a time-based retention, not on consumption
    correct: true
  - Exactly-once delivery
  - Replication of partitions between brokers
  - KRaft
explain: Pull, offsets and time-based retention were there from the start. Replication came in 0.8, exactly-once and KRaft much later.
```

```quiz
id: kh-kraft
question: What does KRaft replace?
options:
  - The consumer protocol
  - text: ZooKeeper, as the store of cluster metadata and the way the controller is chosen
    correct: true
  - The log segment format
  - Kafka Connect
explain: Controllers keep the metadata in the `__cluster_metadata` log, replicated with Raft.
```

```quiz
id: kh-apis
question: Which of these are among Kafka's five core APIs?
options:
  - text: Producer API
    correct: true
  - text: Kafka Streams API
    correct: true
  - text: Kafka Connect API
    correct: true
  - text: Admin API
    correct: true
  - SQL API
explain: Admin, Producer, Consumer, Streams and Connect.
```

```task
id: kh-version
title: Name the node
goal: |
  Save two facts about the running node, each on its own in a file under `/home/learner/lab/history/`:

  - `version.txt`: the version the Kafka tools print with `--version`.
  - `leader.txt`: the `LeaderId` of the KRaft quorum, as a bare number.
setup: |
  mkdir -p /home/learner/lab/history
  rm -f /home/learner/lab/history/version.txt /home/learner/lab/history/leader.txt
folder: /home/learner/lab/history
hints:
  - "`kafka-topics.sh --version > ~/lab/history/version.txt`"
  - "`kafka-metadata-quorum.sh --bootstrap-server localhost:9092 describe --status | awk '/^LeaderId:/ { print $2 }'`"
checks:
  - name: version.txt names Kafka 4.4.0
    run: cat /home/learner/lab/history/version.txt
    match: '4\.4\.0[\s\S]*'
  - name: leader.txt holds the quorum's LeaderId
    run: |
      l=$(cat /home/learner/lab/history/leader.txt)
      q=$(/opt/kafka/bin/kafka-metadata-quorum.sh --bootstrap-server localhost:9092 describe --status 2>/dev/null | awk '/^LeaderId:/ { print $2 }')
      [ -n "$q" ] && [ "$l" = "$q" ] && echo same
    expect: same
solution: |
  kafka-topics.sh --version > ~/lab/history/version.txt
  kafka-metadata-quorum.sh --bootstrap-server localhost:9092 describe --status | awk '/^LeaderId:/ { print $2 }' > ~/lab/history/leader.txt
```
