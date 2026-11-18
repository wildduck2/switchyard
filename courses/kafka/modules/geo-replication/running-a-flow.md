---
id: running-a-flow
title: Running a replication flow
summary: "A flow is more than copied records: MirrorMaker 2 chooses topics by regular expression, creates remote topics with the source's settings, follows config changes, added partitions and new topics on their own intervals, and copies read access but never write access. Run a filtered flow, change the source and watch the target follow, read the ACL rules, and measure how far behind the flow is from offsets and from MirrorMaker's own metrics."
minutes: 40
objectives:
  - Choose a flow's topics with `topics` and `topics.exclude`, and know what is never replicated
  - Say which topic configs are copied, which `config.properties.exclude` keeps back, and when changes arrive
  - Watch added partitions and new topics follow on `refresh.topics.interval.seconds`
  - State the ACL rules MirrorMaker applies to remote topics
  - Measure a flow's lag with `kafka-get-offsets.sh` on both clusters and with the `kafka.connect.mirror` metrics
  - Say what `--clusters`, `tasks.max` and the exactly-once settings are for
sources:
  - title: "Geo-replication (cross-cluster data mirroring)"
    url: https://kafka.apache.org/44/operations/geo-replication-cross-cluster-data-mirroring/
  - title: "MirrorMaker configs"
    url: https://kafka.apache.org/44/configuration/mirrormaker-configs/
  - title: "KIP-382: MirrorMaker 2.0"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-382%3A+MirrorMaker+2.0
resources:
  - title: "MirrorSourceConnector.java: topics, configs, partitions and ACLs"
    url: https://github.com/apache/kafka/blob/4.4/connect/mirror/src/main/java/org/apache/kafka/connect/mirror/MirrorSourceConnector.java
    kind: reference
    note: shouldReplicateTopic, targetConfig, shouldReplicateAcl and the refresh loop, in a few hundred lines.
  - title: "KIP-710: Full support for distributed mode in dedicated MirrorMaker 2.0 clusters"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-710%3A+Full+support+for+distributed+mode+in+dedicated+MirrorMaker+2.0+clusters
    kind: spec
    note: The internal REST server that exactly-once in dedicated mode needs.
---

## The lab

Start the second cluster, and give the primary four topics: `orders` with two non-default settings, `orders-tmp`, which the flow will leave out, and `payments`, which it will not ask for.

```console runnable
$ klab second
second cluster up: localhost:9392

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 2 --config retention.ms=86400000 --config min.insync.replicas=1
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders-tmp
Created topic orders-tmp.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments
Created topic payments.

$ seq 1 6 | sed 's/^/o/' | kcat -b localhost:9092 -P -t orders
```

The flow's file:

```console runnable
$ mkdir -p ~/lab/mm2
```

```sh runnable
cat > ~/lab/mm2/mm2.properties <<'EOF'
clusters = primary, secondary
primary.bootstrap.servers = localhost:9092
secondary.bootstrap.servers = localhost:9392
primary->secondary.enabled = true
primary->secondary.topics = orders.*
primary->secondary.topics.exclude = .*-tmp
replication.factor = 1
checkpoints.topic.replication.factor = 1
heartbeats.topic.replication.factor = 1
offset-syncs.topic.replication.factor = 1
offset.storage.replication.factor = 1
status.storage.replication.factor = 1
config.storage.replication.factor = 1
refresh.topics.interval.seconds = 10
sync.topic.configs.interval.seconds = 10
EOF
```

Start it with JMX open on port 9999, for the metrics at the end, and wait for the remote topic:

```console runnable
$ JMX_PORT=9999 LOG_DIR=$HOME/lab/mm2/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" connect-mirror-maker.sh -daemon ~/lab/mm2/mm2.properties

$ timeout 180 sh -c 'until kafka-topics.sh --bootstrap-server localhost:9392 --list 2>/dev/null | grep -qx primary.orders; do sleep 2; done'
```

`JMX_PORT` is read by `kafka-run-class.sh`, which every Kafka script runs through: it opens a JMX port, without authentication, for tools to read the process's metrics.

## Which topics

```console runnable
$ timeout 60 sh -c 'until kafka-topics.sh --bootstrap-server localhost:9392 --list 2>/dev/null | grep -qx primary.heartbeats; do sleep 2; done'

$ kafka-topics.sh --bootstrap-server localhost:9392 --list | grep '^primary\.'
primary.checkpoints.internal
primary.heartbeats
primary.orders
```

Two of the three are replicated topics, `primary.orders` and `primary.heartbeats`. The third, `primary.checkpoints.internal`, is the checkpoint connector's own topic from the last lesson, which also starts with the alias. `primary.orders-tmp` and `primary.payments` are not there. The flow asked for `orders.*` and excluded `.*-tmp`:

- **`topics`** is a list of names or regular expressions, each matched against the whole topic name. `orders.*` matches `orders` and `orders-tmp`, not `payments`. Default `.*`.
- **`topics.exclude`** is applied after it, and "excludes take precedence over includes": `orders-tmp` is out. Its default is `mm2.*\.internal,.*\.replica,__.*`, and setting it replaces that default, which is fine here because of the next rule. In a properties file a backslash is an escape character, so to write `\.` in a pattern you write `\\.`.
- **Internal topics are never replicated**, whatever the filters say: names starting with `__` or `.`, MirrorMaker's own `mm2-...internal` and `....checkpoints.internal` topics.
- **Heartbeats are replicated by default**, so `primary.heartbeats` appears although the flow did not ask for it: `heartbeats.replication.enabled`, true by default, decides "Whether to replicate the heartbeats topics even when the topic filter does not include them."
- **A topic already on the target is never sent back**: the cycle rule of the last lesson.

The same pair exists for groups: `groups` (default `.*`) and `groups.exclude`, whose default `console-consumer-.*,connect-.*,__.*` leaves out the groups the console consumer makes up for itself. The docs warn about this for testing: "By default, MirrorMaker does not replicate consumer groups created by the kafka-console-consumer.sh tool", and suggest changing `groups.exclude` while you test, then changing it back. This module gives the console consumer a group of its own with `--group` instead, which the default lets through.

## Configs

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9392 --describe --topic primary.orders | head -1
Topic: primary.orders	TopicId: Gz9e4merSei8gJKTPdbp1w	PartitionCount: 2	ReplicationFactor: 1	Configs: min.insync.replicas=1,retention.ms=86400000
```

The remote topic was created with the source's partition count, `replication.factor` from the MirrorMaker file, and the source's `retention.ms`. `min.insync.replicas=1` is not the source's setting: it is the secondary's own cluster-wide value, which every topic on these nodes lists, as [[first-steps]] explained, and here it happens to equal the source's 1. MirrorMaker never copies `min.insync.replicas`: `config.properties.exclude` lists the topic settings never copied, by default:

```
follower.replication.throttled.replicas, leader.replication.throttled.replicas,
message.timestamp.difference.max.ms, log.message.timestamp.before.max.ms,
log.message.timestamp.after.max.ms, message.timestamp.type,
unclean.leader.election.enable, min.insync.replicas
```

They describe the target cluster's own replication and durability, which may differ from the source's: a two-broker standby cannot honour `min.insync.replicas=2`, throttles are per broker, and `message.timestamp.type` would change how the copied timestamps are treated. Only settings set on the source topic are copied; for the ones left at their defaults, the target's defaults apply (`use.defaults.from`, default `target`).

Change the source and watch the copy follow:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name orders --add-config retention.ms=172800000
Completed updating config for topic orders.

$ timeout 60 sh -c 'until kafka-topics.sh --bootstrap-server localhost:9392 --describe --topic primary.orders | grep -q retention.ms=172800000; do sleep 2; done'

$ kafka-topics.sh --bootstrap-server localhost:9392 --describe --topic primary.orders | head -1
Topic: primary.orders	TopicId: Gz9e4merSei8gJKTPdbp1w	PartitionCount: 2	ReplicationFactor: 1	Configs: min.insync.replicas=1,retention.ms=172800000
```

`sync.topic.configs.enabled` (default true) runs that sync every `sync.topic.configs.interval.seconds`: 600 by default, 10 here. In production a changed setting can take ten minutes to reach the copy.

## Partitions and new topics

Add a partition on the source:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --alter --topic orders --partitions 3

$ timeout 60 sh -c 'until kafka-topics.sh --bootstrap-server localhost:9392 --describe --topic primary.orders | grep -q "PartitionCount: 3"; do sleep 2; done'

$ grep -o 'Increased size of primary.orders to [0-9]* partitions' ~/lab/mm2/logs/connect.log
Increased size of primary.orders to 3 partitions
```

And a new topic that matches the flow:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders-eu
Created topic orders-eu.

$ timeout 60 sh -c 'until kafka-topics.sh --bootstrap-server localhost:9392 --list 2>/dev/null | grep -qx primary.orders-eu; do sleep 2; done'

$ grep -o 'Created remote topic primary.orders-eu with [0-9]* partitions' ~/lab/mm2/logs/connect.log
Created remote topic primary.orders-eu with 1 partitions
```

Both come from the same loop. Every `refresh.topics.interval.seconds` (default 600, `refresh.topics.enabled` default true), the source connector lists the source's topics and partitions, compares them with what it knows and what the target has, creates what is missing, and reconfigures its tasks to read the new partitions. The log line before each says what it found, like `Found 1 new topic-partitions on primary`. Two things the loop never does: shrink a topic (Kafka cannot remove partitions) and delete a remote topic whose source was deleted. The copy of a deleted topic stays until someone deletes it.

The same check runs for groups every `refresh.groups.interval.seconds` (default 600), the next lesson's subject.

## ACLs

The lab clusters have no authorizer, so the ACL sync has nothing to read, and says so once:

```console runnable
$ grep -o 'No ACL authorizer is configured on the source Kafka cluster[^.]*' ~/lab/mm2/logs/connect.log | head -1
No ACL authorizer is configured on the source Kafka cluster, so no topic ACL syncing will take place
```

The message goes on: "Consider disabling topic ACL syncing by setting `sync.topic.acls.enabled` to 'false'." With an authorizer, every `sync.topic.acls.interval.seconds` (default 600) MirrorMaker reads the source's topic ACLs for the replicated topics and creates them on the remote topics, by the rule of KIP-382: "Principals that can READ the source topic can READ the remote topic. No one can WRITE to the remote topic except MM2." In the code that means:

- only ACLs on a literal topic name are read; prefixed ACLs are not synced;
- an `ALLOW` for `WRITE` is never copied;
- an `ALLOW` for `ALL` is copied as an `ALLOW` for `READ`;
- every other one, `DENY` rules included, is copied as it is, onto the remote topic's literal name.

Remote topics are meant to be read-only: "Remote topics should never be written to, except by the source or sink connector." Group ACLs are not copied, and neither are the principals: the users must exist on the target, and MirrorMaker's own principal needs the rights to create topics, alter configs and write there. The security settings themselves go per cluster, `<alias>.security.protocol` and the rest, which the security module of Part 8 covers.

## How far behind

MirrorMaker's consumer on the source belongs to no consumer group, since Connect keeps its position, so `kafka-consumer-groups.sh` cannot show its lag. Two ways remain. The first is to compare the ends of the partitions on both sides. Produce a burst and look:

```console runnable
$ seq 1 20000 | sed 's/^/burst-/' | kcat -b localhost:9092 -P -t orders -p 0

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders --partitions 0; kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic primary.orders --partitions 0
orders:0:20004
primary.orders:0:20004
```

`--partitions 0` limits `kafka-get-offsets.sh` to partition 0, which holds the 20,000 records of the burst and, in this run, 4 of the first six (kcat spreads records without a key over the partitions at random). The difference between the two numbers is how many records the copy is behind on that partition at that moment. Here there is none: by the time the second tool had started, MirrorMaker had copied the whole burst. Run the command straight after a larger burst and the second number can trail; run it again and it catches up. The comparison is exact only because both logs started empty: in general source and target offsets differ, which is the next lesson's subject.

The second is MirrorMaker's metrics, in the `kafka.connect.mirror` domain, one MBean per remote partition. The docs' monitoring section gives the name as tagged with the target, the remote topic and the partition. Ask for that name:

```console runnable
$ kafka-jmx.sh --jmx-url service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi --object-name 'kafka.connect.mirror:type=MirrorSourceConnector,target=secondary,topic=primary.orders,partition=0' --attributes record-count,replication-latency-ms-max,record-age-ms-max --one-time true --report-format tsv
Trying to connect to JMX url: service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi
No matched attributes for the queried objects [kafka.connect.mirror:type=MirrorSourceConnector,target=secondary,topic=primary.orders,partition=0].

$ kafka-jmx.sh --jmx-url service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi --object-name 'kafka.connect.mirror:type=MirrorSourceConnector,source=primary,target=secondary,topic=primary.orders,partition=0' --attributes record-count,replication-latency-ms-max,record-age-ms-max --one-time true --report-format tsv
Trying to connect to JMX url: service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi
time	1794732152952
kafka.connect.mirror:type=MirrorSourceConnector,source=primary,target=secondary,topic=primary.orders,partition=0:record-age-ms-max	391.0
kafka.connect.mirror:type=MirrorSourceConnector,source=primary,target=secondary,topic=primary.orders,partition=0:record-count	19500.0
kafka.connect.mirror:type=MirrorSourceConnector,source=primary,target=secondary,topic=primary.orders,partition=0:replication-latency-ms-max	397.0
```

- **`kafka-jmx.sh`** connects to a JMX port and prints MBean attributes: **`--jmx-url`** is the port opened with `JMX_PORT`, **`--object-name`** the MBean (wildcards allowed), **`--attributes`** a comma-separated list, **`--one-time true`** prints once instead of every two seconds, and **`--report-format tsv`** puts one attribute per line, name and value, after a `time` line with the moment of the reading in milliseconds since 1970.

The first command connected, and found nothing. A JMX name without a wildcard matches only an MBean with exactly those keys, and in 4.4 each of these MBeans carries a fourth tag, `source`, the source alias: the code tags every partition's metrics with `source`, `target`, `topic` and `partition`, ahead of the docs' pattern. The second command adds `source=primary` and gets all three attributes, printed in name order. A pattern such as `kafka.connect.mirror:type=MirrorSourceConnector,*` with `--attributes` finds every partition's MBean whatever its tags. When a tool finds no MBean, ask for the domain with a wildcard and read the names it really has. The attributes:

- **`record-count`**: records the target acknowledged, counted by the running task since it started. MirrorMaker restarts its tasks whenever it reconfigures them, as it did for the new partition and `orders-eu` above, and each new task counts from 0. So read it as the current task's work, not as a position: here it is 19500, while partition 0 holds 20,004 records on both clusters.
- **`record-age-ms`** (`-min`, `-max`, `-avg`): how old records were when they were read from the source, against their timestamps.
- **`replication-latency-ms`** (`-min`, `-max`, `-avg`): the time from a record's timestamp until the target acknowledged it, the end-to-end delay of the flow.
- **`byte-count`** and **`byte-rate`**, **`record-rate`**: volume.

The maximums and minimums cover the last minute or so, not the whole run. Here the slowest record of the burst took 397 ms from its timestamp to the target's acknowledgement, and the oldest was 391 ms old when it was read. The two are close: nearly all of the delay came before MirrorMaker read the records, and writing them to the target added only a few milliseconds.

The checkpoint connector adds **`checkpoint-latency-ms`**, tagged with source, target, group, topic and partition. The docs note the timestamps used may be create times or log-append times, which the metrics "do not differentiate between". MirrorMaker is a Connect worker, so it also has all of Connect's metrics, such as `source-record-poll-rate`. In production these go to the same monitoring as the brokers, and `replication-latency-ms-max` is the number your RPO depends on.

## Where to run it, and how many

- **Consume from remote, produce to local.** "Kafka producers typically struggle more with unreliable or high-latency network connections than Kafka consumers", so the docs place MirrorMaker next to its target cluster and read across the WAN. `connect-mirror-maker.sh mm2.properties --clusters secondary` tells a process that only `secondary` is nearby: it runs only the herders whose target is in the list, so one shared file can run in every data center, each process writing only locally.
- **`tasks.max`.** A connector's tasks split its partitions. Connect's default is one task; the docs recommend "at least 2 (preferably higher)" so the work spreads over MirrorMaker processes.
- **Exactly-once.** Since 3.5, a dedicated cluster can write each record exactly once with `<target>.exactly.once.source.support = enabled` (or `preparing` first, for an existing cluster upgraded in two rolling steps) and `dedicated.mode.enable.internal.rest = true` with a `listeners` address, for the internal REST server the nodes use to talk to each other (KIP-710). The docs also recommend `<source>.consumer.isolation.level = read_committed`, so aborted transactions on the source are not copied. Client settings take the alias and the client as a prefix: `<source>.consumer.*`, `<target>.producer.*`, `<cluster>.admin.*`.

Stop the flow and look at nothing else running:

```console runnable
$ pkill -f 'MirrorMaker /home/learner/lab/mm2'; timeout 60 sh -c 'while pgrep -f "[M]irrorMaker /home/learner/lab/mm2" >/dev/null; do sleep 1; done'
```

```mistakes
- **Testing with the console consumer's own group names.** `groups.exclude` drops `console-consumer-.*`; give `--group`.
- **Expecting a config change on the source to show at once.** It arrives on the next `sync.topic.configs.interval.seconds`, ten minutes by default.
- **Waiting for a new topic for ten minutes and calling it broken.** `refresh.topics.interval.seconds` is 600 by default.
- **Writing to a remote topic.** It breaks the one-source rule and the offset mapping; MirrorMaker does not copy WRITE access for that reason.
- **Assuming `min.insync.replicas` or throttles come across.** `config.properties.exclude` keeps them back; set them on the target.
- **Writing `\.` in a properties file.** It is read as `.`; write `\\.`.
- **Measuring lag with `kafka-consumer-groups.sh`.** MirrorMaker's consumer has no group; compare offsets or read `replication-latency-ms`.
```

## Practice

```quiz
id: rf-exclude
question: A flow has topics = sales.* and topics.exclude = .*-test. Which topics are replicated from sales, sales-eu, sales-test, __consumer_offsets and salesforce?
options:
  - sales and sales-eu
  - text: sales, sales-eu and salesforce
    correct: true
  - All of them except __consumer_offsets
  - sales-eu only
explain: "sales.* matches the whole name of sales, sales-eu, sales-test and salesforce; the exclude removes sales-test; internal topics never go."
```

```quiz
id: rf-mir
question: A source topic has min.insync.replicas=2 and retention.ms=604800000. What does its remote topic get?
options:
  - Both settings
  - text: retention.ms only; min.insync.replicas is in config.properties.exclude
    correct: true
  - Neither; remote topics use the target's defaults
  - min.insync.replicas only
explain: Durability and throttling settings belong to the target cluster.
```

```quiz
id: rf-acl
question: On the source, the principal User:app has ALLOW ALL on the topic orders. What does MirrorMaker create on primary.orders?
options:
  - ALLOW ALL for User:app
  - text: ALLOW READ for User:app
    correct: true
  - ALLOW WRITE for User:app
  - Nothing; ACLs are not replicated
explain: ALL is downgraded to READ, and ALLOW WRITE is never copied, so only MirrorMaker writes remote topics.
```

```quiz
id: rf-partitions
question: Someone deletes the topic clicks on the source. What happens to primary.clicks on the target?
options:
  - It is deleted on the next refresh
  - text: It stays; MirrorMaker never deletes remote topics
    correct: true
  - It is emptied
  - Its partitions are reduced to zero
explain: The refresh loop only creates topics and adds partitions.
```

```quiz
id: rf-local
question: Why do the docs place MirrorMaker next to the target cluster?
options:
  - The target stores MirrorMaker's offsets
  - text: Producers cope worse with slow or unreliable links than consumers, so MirrorMaker reads across the WAN and writes locally
    correct: true
  - The source must not know MirrorMaker exists
  - Heartbeats only work locally
explain: --clusters <target> limits a process to the herders writing to nearby clusters.
```

```quiz
id: rf-latency
question: Which metric tells you how long records take to get from the source to the target?
options:
  - record-count
  - text: replication-latency-ms
    correct: true
  - checkpoint-latency-ms
  - byte-rate
explain: It runs from the record's timestamp to the target's acknowledgement.
```

```task
id: rf-sales
title: The sales topics, and the new one
goal: |
  The primary has `sales-eu` (with `retention.ms` set), `sales-us`, `sales-test` and `stock`. Run a flow to the secondary, with its file at `~/lab/mm2/mm2.properties`, that replicates every topic whose name starts with `sales-` except `sales-test`. While it runs, create `sales-apac` on the primary and wait until it is replicated too. Then stop MirrorMaker.
setup: |
  @include shared/mm2.sh
  mm2_fresh
  ptopic sales-eu --config retention.ms=604800000
  ptopic sales-us
  ptopic sales-test
  ptopic stock
  kafka-topics.sh --bootstrap-server $P --delete --if-exists --topic sales-apac >/dev/null 2>&1 || true
  for t in sales-eu sales-us sales-test; do seq 1 3 | sed "s/^/$t-/" | kcat -b $P -P -t $t; done
  rm -rf /home/learner/lab/mm2
  labdir mm2
hints:
  - "`primary->secondary.topics = sales-.*` and `primary->secondary.topics.exclude = sales-test`"
  - "Without `refresh.topics.interval.seconds = 10`, the new topic is found within ten minutes, not seconds."
  - "Wait for `primary.sales-apac` in `kafka-topics.sh --bootstrap-server localhost:9392 --list`, with `timeout`."
checks:
  - name: the three sales topics, and no other, were replicated
    run: kafka-topics.sh --bootstrap-server localhost:9392 --list 2>/dev/null | grep -E '^primary\.(sales|stock)' | sort
    expect: |
      primary.sales-apac
      primary.sales-eu
      primary.sales-us
    within: 30
  - name: primary.sales-eu kept its retention
    run: kafka-topics.sh --bootstrap-server localhost:9392 --describe --topic primary.sales-eu 2>/dev/null | head -1 | grep -o 'retention.ms=[0-9]*'
    expect: retention.ms=604800000
  - name: primary.sales-us holds its three records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic primary.sales-us 2>/dev/null
    expect: "primary.sales-us:0:3"
  - name: MirrorMaker has stopped
    run: pgrep -fc '[M]irrorMaker /home/learner/lab/'
    expect: "0"
    within: 60
solution: |
  cat > ~/lab/mm2/mm2.properties <<'EOF'
  clusters = primary, secondary
  primary.bootstrap.servers = localhost:9092
  secondary.bootstrap.servers = localhost:9392
  primary->secondary.enabled = true
  primary->secondary.topics = sales-.*
  primary->secondary.topics.exclude = sales-test
  replication.factor = 1
  checkpoints.topic.replication.factor = 1
  heartbeats.topic.replication.factor = 1
  offset-syncs.topic.replication.factor = 1
  offset.storage.replication.factor = 1
  status.storage.replication.factor = 1
  config.storage.replication.factor = 1
  refresh.topics.interval.seconds = 10
  EOF
  LOG_DIR=$HOME/lab/mm2/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" connect-mirror-maker.sh -daemon ~/lab/mm2/mm2.properties
  timeout 180 sh -c 'until kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic primary.sales-us 2>/dev/null | grep -qx primary.sales-us:0:3; do sleep 2; done'
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic sales-apac
  timeout 120 sh -c 'until kafka-topics.sh --bootstrap-server localhost:9392 --list 2>/dev/null | grep -qx primary.sales-apac; do sleep 2; done'
  pkill -f 'MirrorMaker /home/learner/lab/mm2'
  timeout 60 sh -c 'while pgrep -f "[M]irrorMaker /home/learner/lab/mm2" >/dev/null; do sleep 1; done'
```

## Back to one node

```console runnable
$ klab stop
stopped
```

The flow copied records, configs and partitions. What it has not been asked yet is where a consumer group should continue when it moves to the other cluster: the next lesson.
