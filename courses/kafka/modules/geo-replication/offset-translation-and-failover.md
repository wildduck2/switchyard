---
id: offset-translation-and-failover
title: Offset translation and failover
summary: "A consumer group that moves to the other cluster must start at the record it would have read next, but the same record has a different offset there. MirrorMaker 2 records offset syncs while it copies and turns each group's committed offsets into checkpoints on the target. Make the two clusters' offsets differ, read the syncs and checkpoints, see why translation errs on the side of reading a few records again, let MirrorMaker write the translated offsets into the groups, fail a group over by hand and with sync, and plan the way back."
minutes: 45
objectives:
  - Make source and target offsets differ, and read the offset syncs that map them
  - Read checkpoints with the checkpoint formatter, and explain each field
  - Explain why translation is conservative, when a group gets no checkpoint, and what `offset.lag.max` changes
  - Write translated offsets into the target's groups with `sync.group.offsets.enabled`, and say when it refuses
  - Fail a group over with `kafka-consumer-groups.sh --reset-offsets`, and know what `RemoteClusterUtils.translateOffsets` does
  - Plan a failback to the original cluster
sources:
  - title: "MirrorMaker configs"
    url: https://kafka.apache.org/44/configuration/mirrormaker-configs/
  - title: "Geo-replication (cross-cluster data mirroring)"
    url: https://kafka.apache.org/44/operations/geo-replication-cross-cluster-data-mirroring/
  - title: "KIP-382: MirrorMaker 2.0"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-382%3A+MirrorMaker+2.0
  - title: "KIP-545: support automated consumer offset sync across clusters in MM 2.0"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-545%3A+support+automated+consumer+offset+sync+across+clusters+in+MM+2.0
resources:
  - title: "OffsetSyncStore.java: how syncs are kept and offsets translated"
    url: https://github.com/apache/kafka/blob/4.4/connect/mirror/src/main/java/org/apache/kafka/connect/mirror/OffsetSyncStore.java
    kind: reference
    note: The comment at translateDownstream draws why a group ahead of a sync is translated to one past it.
  - title: "MirrorCheckpointTask.java: checkpoints and group offset sync"
    url: https://github.com/apache/kafka/blob/4.4/connect/mirror/src/main/java/org/apache/kafka/connect/mirror/MirrorCheckpointTask.java
    kind: reference
    note: Which groups get synced, and why an active group is left alone.
  - title: "RemoteClusterUtils.java"
    url: https://github.com/apache/kafka/blob/4.4/connect/mirror-client/src/main/java/org/apache/kafka/connect/mirror/RemoteClusterUtils.java
    kind: reference
    note: translateOffsets, upstreamClusters and replicationHops, for clients that fail over themselves.
---

## The problem, again

The first lesson's hand copy put the same record at offset 0 on one cluster and offset 3 on the other. MirrorMaker keeps partitions apart, so a remote topic never gets records from anyone else, but offsets still differ whenever the source partition does not start at 0 or has gaps:

- retention or `kafka-delete-records.sh` moved the source's log start offset before replication began, and the remote topic starts at 0;
- the source has transaction markers, which take an offset each and are not copied as records;
- the source is compacted, so offsets have holes the copy does not have;
- MirrorMaker copied a few records twice after a crash, so the target has extra ones.

A consumer group's committed offset is a position in the source log. Moving the group needs that position in the target log.

## The lab

Start the second cluster, write ten orders, and let three groups read different amounts: `billing` six, `audit` all ten, `slow` two.

```console runnable
$ klab second
second cluster up: localhost:9392

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders
Created topic orders.

$ seq 1 10 | sed 's/^/o/' | kcat -b localhost:9092 -P -t orders

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --group billing --from-beginning --max-messages 6 --timeout-ms 10000 2>/dev/null | tr '\n' ' '
o1 o2 o3 o4 o5 o6 

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --group audit --from-beginning --max-messages 10 --timeout-ms 10000 2>/dev/null | wc -l
10

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --group slow --from-beginning --max-messages 2 --timeout-ms 10000 2>/dev/null | wc -l
2
```

The console consumer commits what it read when it stops, so `billing` has committed 6, meaning "next read offset 6, `o7`"; `audit` 10, the end; `slow` 2.

Now move the log start, as retention would: delete everything before offset 4.

```console runnable
$ mkdir -p ~/lab/mm2

$ echo '{"partitions":[{"topic":"orders","partition":0,"offset":4}],"version":1}' > ~/lab/mm2/delete.json

$ kafka-delete-records.sh --bootstrap-server localhost:9092 --offset-json-file ~/lab/mm2/delete.json
Executing records delete operation
Records delete operation completed:
partition: orders-0	low_watermark: 4

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders --time earliest; kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders
orders:0:4
orders:0:10
```

`kafka-delete-records.sh` ([[retention-and-tiered-storage]]) prints one line per partition it changed: `orders-0` now has a `low_watermark` of 4, meaning its log start offset moved to 4. `--time earliest` asks `kafka-get-offsets.sh` for the first offset instead of the end. The source now holds `o5` to `o10` at offsets 4 to 9.

## Checkpoints and group offset sync

The flow's file adds three settings to the usual ones:

```sh runnable
cat > ~/lab/mm2/mm2.properties <<'EOF'
clusters = primary, secondary
primary.bootstrap.servers = localhost:9092
secondary.bootstrap.servers = localhost:9392
primary->secondary.enabled = true
primary->secondary.topics = orders
primary->secondary.sync.group.offsets.enabled = true
replication.factor = 1
checkpoints.topic.replication.factor = 1
heartbeats.topic.replication.factor = 1
offset-syncs.topic.replication.factor = 1
offset.storage.replication.factor = 1
status.storage.replication.factor = 1
config.storage.replication.factor = 1
emit.checkpoints.interval.seconds = 5
sync.group.offsets.interval.seconds = 5
EOF
```

- **`emit.checkpoints.enabled`** (default true) has the checkpoint connector read the source groups' committed offsets every **`emit.checkpoints.interval.seconds`** (default 60, here 5), translate them, and write **checkpoints** to `primary.checkpoints.internal` on the target.
- **`sync.group.offsets.enabled`** (default false) also writes the translated offsets into the target's own groups, in its `__consumer_offsets`, every **`sync.group.offsets.interval.seconds`** (default 60). Without it, the checkpoints are there but the groups are not; KIP-545 added the sync so failover needs no code.

Which groups: every group on the source that `groups` and `groups.exclude` allow and that has committed offsets for at least one replicated topic, looked up again every `refresh.groups.interval.seconds` (default 600). The three groups here existed before MirrorMaker started, so the first lookup finds them.

Start it and wait for the copy:

```console runnable
$ LOG_DIR=$HOME/lab/mm2/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" connect-mirror-maker.sh -daemon ~/lab/mm2/mm2.properties

$ timeout 180 sh -c 'until kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic primary.orders 2>/dev/null | grep -qx primary.orders:0:6; do sleep 2; done'

$ kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic primary.orders --time earliest; kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic primary.orders
primary.orders:0:0
primary.orders:0:6
```

The remote partition holds the six records at offsets 0 to 5. Source offset 4 (`o5`) is target offset 0, and every source offset is four more than its target offset.

## Offset syncs

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic mm2-offset-syncs.secondary.internal --from-beginning --timeout-ms 10000 --formatter org.apache.kafka.connect.mirror.formatters.OffsetSyncFormatter 2>/dev/null | grep orders
OffsetSync{topicPartition=orders-0, upstreamOffset=4, downstreamOffset=0}
```

An **offset sync** says "source offset 4 of `orders-0` became target offset 0". The source connector does not write one per record. It writes one for the first record it copies, and after that only when the mapping would otherwise drift: when an upstream offset is skipped (a gap), when the target's offsets go backwards, or when the target has moved **`offset.lag.max`** records (default 100) past the last sync. Between those, it remembers the latest mapping and sends it at Connect's periodic offset commit, `offset.flush.interval.ms`, 60 seconds by default, so that a quiet topic is not left without a recent sync. Wait a minute and run the command again, and a second line, `upstreamOffset=9, downstreamOffset=5`, joins the first.

## Reading the checkpoints

```console runnable
$ timeout 60 sh -c 'until kafka-topics.sh --bootstrap-server localhost:9392 --list 2>/dev/null | grep -qx primary.checkpoints.internal; do sleep 2; done'

$ kafka-console-consumer.sh --bootstrap-server localhost:9392 --topic primary.checkpoints.internal --from-beginning --timeout-ms 10000 --formatter org.apache.kafka.connect.mirror.formatters.CheckpointFormatter 2>/dev/null
Checkpoint{consumerGroupId=audit, topicPartition=primary.orders-0, upstreamOffset=10, downstreamOffset=1, metadata=}
Checkpoint{consumerGroupId=billing, topicPartition=primary.orders-0, upstreamOffset=6, downstreamOffset=1, metadata=}
```

The lines come in the order they were written, not by group. Run the command once the `9 → 5` sync has arrived and a third line follows, a newer checkpoint for `audit` with `downstreamOffset=6`; the next section explains it.

Each **checkpoint** is keyed by group, topic and partition, in a compacted topic, so the latest per key is what counts:

- **`consumerGroupId`**: the source group.
- **`topicPartition`**: the partition on the target, `primary.orders-0`, already renamed by the replication policy.
- **`upstreamOffset`**: the group's committed offset on the source.
- **`downstreamOffset`**: that offset translated to the target, where the group should start there.
- **`metadata`**: the commit's metadata string, copied as it was; the console consumer sets none.

`slow` is missing. Its committed offset, 2, is before the first sync (4): those records were never copied, and there is no target offset that means "offset 2". The store declines rather than guess, and a group without a checkpoint cannot be moved by MirrorMaker. The source code lists the other cases where translation is unavailable: before MirrorMaker has read the whole syncs topic once after starting, and for a partition with no syncs at all.

## Why translation is conservative

`billing` committed 6, which is `o7`, target offset 2. Its checkpoint says 1, which is `o6`, a record `billing` already read. The rule, from `OffsetSyncStore`:

1. Find the latest sync at or before the group's offset: for 6, that is `4 → 0` (the `9 → 5` sync, if it has arrived, is after 6).
2. If the group's offset equals the sync's upstream offset, use the sync's downstream offset exactly.
3. Otherwise use **one past** the sync's downstream offset: 0 + 1 = 1.

Why not 0 + (6 − 4) = 2? Because MirrorMaker does not know that every source offset between the sync and the group became exactly one target offset. Transaction markers, compaction holes or a duplicate would break the arithmetic, and guessing too far ahead would skip records a group never read: data loss. One past the sync is the furthest point known to be safe. The cost is re-reading the records between the sync and the group's real position: here one, `o6`; with the default `offset.lag.max` of 100, up to about 100 per partition on a busy topic.

`audit` shows the other half. Before the `9 → 5` sync arrived, its offset 10 was translated from `4 → 0` to 1, and the group would re-read everything. Once the sync arrives, the next checkpoint is relative to it, one past 5: 6, the end. Checkpoints only ever move a group forward (or follow a reset on the source), so the later, better translation replaces the earlier one. Wait for it:

```console runnable
$ timeout 150 sh -c 'until kafka-consumer-groups.sh --bootstrap-server localhost:9392 --describe --group audit 2>/dev/null | grep -Eq "^audit +primary.orders +0 +6 "; do sleep 3; done'

$ kafka-consumer-groups.sh --bootstrap-server localhost:9392 --describe --group billing --group audit

Consumer group 'audit' has no active members.

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
audit           primary.orders  0          6               6               0               -               -               -

Consumer group 'billing' has no active members.

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
billing         primary.orders  0          1               6               5               -               -               -
```

The wait loop polls the group's description every three seconds until `audit` shows 6, and gives up after 150 seconds so a missing sync cannot hang the lab. The description then has one block per group, not necessarily in the order given: a blank line, `Consumer group '...' has no active members.`, and the usual table. The groups now exist on the secondary, with no members, at the translated offsets: `audit` at 6, the end, and `billing` at 1, five behind. That is `sync.group.offsets.enabled` at work. `kafka-consumer-groups.sh` takes `--group` more than once.

**`offset.lag.max`** is the dial between precision and overhead. Its documentation: "Setting this value to 0 forces an offset-sync for every replicated record. While this maximizes precision, it may incur performance and storage overhead for high-throughput topics. A higher value can reduce the footprint of the offset-sync topic, but may result in excessive record duplication (consumer reprocessing) during a failover." It also warns that precision is best "for low-lag consumers reading from the end of a topic": the store keeps only a limited number of syncs per partition, spaced further apart the further back they go, so a group far behind is translated less precisely whatever the setting.

## Failing over

The primary is lost. Stop MirrorMaker, as a region outage would, and move the consumers:

```console runnable
$ pkill -f 'MirrorMaker /home/learner/lab/mm2'; timeout 60 sh -c 'while pgrep -f "[M]irrorMaker /home/learner/lab/mm2" >/dev/null; do sleep 1; done'

$ kafka-console-consumer.sh --bootstrap-server localhost:9392 --topic primary.orders --group billing --timeout-ms 10000 2>/dev/null | tr '\n' ' '
o6 o7 o8 o9 o10 

$ kafka-console-consumer.sh --bootstrap-server localhost:9392 --topic primary.orders --group audit --timeout-ms 10000 2>/dev/null | wc -l
0
```

`billing` continued from its translated offset, not from the start: it read `o6` again, then the four it had never seen. `audit` was at the end and read nothing. Nothing was lost and almost nothing was repeated, which is the promise: at-least-once across a failover. The consumer still has to tolerate the duplicate, by the techniques of [[consumer-patterns]]: idempotent processing or deduplication by key.

Two details of the move:

- The consumers now read **`primary.orders`**, the remote topic. With `DefaultReplicationPolicy`, an application that should survive a failover subscribes to both names from the start, `orders` and `primary.orders`, or to a pattern; MSK Replicator's documentation (AWS) gives the same advice for its prefixed mode, a wildcard such as `.*topic1` ([MSK Replicator: topic naming](https://docs.aws.amazon.com/msk/latest/developerguide/msk-replicator-topic-naming.html)). With `IdentityReplicationPolicy` the name does not change.
- The producers move too, and write to the secondary's local `orders`, not to `primary.orders`: remote topics have one writer, MirrorMaker.

Sync writes a group's offsets only while it has **no active members on the target**: the checkpoint task syncs a group that is empty or does not yet exist there, and only moves its offset forward. With consumers already running on the target in the same group, it logs "Unable to sync offsets for consumer group ... This is likely caused by consumers currently using this group in the target cluster" and leaves them alone. So run standby consumers in another group, or not at all, until the failover.

## Without sync: by hand, or in code

With `sync.group.offsets.enabled` false, the checkpoints are still written, and the move is a reset with the downstream offset. For `billing`, its checkpoint said 1:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9392 --group billing --topic primary.orders:0 --reset-offsets --to-offset 1 --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
billing         primary.orders  0          1
```

`--topic primary.orders:0` limits the reset to that partition; without `--execute` it only plans ([[consumer-groups]]). A topic with many partitions needs one value each, which `--from-file` takes as a CSV of topic, partition and offset.

Applications in Java can do it themselves with `RemoteClusterUtils`, from the `connect-mirror-client` jar, which reads the checkpoints topic of the cluster it is given:

```java
Map<String, Object> props = Map.of("bootstrap.servers", "localhost:9392");
Map<TopicPartition, OffsetAndMetadata> offsets =
    RemoteClusterUtils.translateOffsets(props, "primary", "billing", Duration.ofSeconds(10));
consumer.assign(offsets.keySet());
offsets.forEach(consumer::seek);
```

`translateOffsets(properties, remoteClusterAlias, consumerGroupId, timeout)` returns, for each partition, the latest checkpoint's downstream offset: KIP-382's "high water marks that consumers can seek() to". A second form takes a regular expression of group ids. The same class answers `upstreamClusters()`, `heartbeatTopics()`, `checkpointTopics()` and `replicationHops(properties, upstreamClusterAlias)`, from the heartbeat topics, so a client can ask which clusters feed the one it is on and how many hops away they are.

## Failing back

When the primary returns, it holds `orders` as it was at the outage, possibly with a few records the secondary never got, and the secondary holds what was written since: in its local `orders`. Going back is a second failover in the other direction:

1. Enable `secondary->primary` with the same file (and stop or keep `primary->secondary`, depending on whether the primary's unreplicated tail matters). The primary receives `secondary.orders`.
2. Checkpoints from the secondary translate the groups' positions in the secondary's local `orders` to `secondary.orders` on the primary. Their positions in `primary.orders` are not translated back to `orders`: MirrorMaker 2 translates only from a topic to its remote copy, using the syncs of the flow that copies it, and no flow copies `primary.orders` back to the primary, so there are no syncs to translate with. [KIP-1098](https://cwiki.apache.org/confluence/display/KAFKA/KIP-1098%3A+Reverse+Checkpointing+in+MirrorMaker), still under discussion, proposes such reverse checkpoints. Until then, a group's position in `orders` on the primary is its last commit there before the outage; set it yourself, for example with `--reset-offsets --to-datetime` at the time of the last record it read on the secondary (the copies keep their timestamps), or accept re-reading what it read on the secondary.
3. When the primary has caught up, stop producers on the secondary, let the last records and checkpoints replicate, move consumers and producers to the primary, and leave the reverse flow running until nothing reads `secondary.orders`.

Records written to the primary after MirrorMaker's last copy and before the outage are the RPO from the first lesson: they are on the primary, but the consumers moved past that point on the secondary. Deciding what to do with them, replay, compare or discard, is part of the plan, not something MirrorMaker decides.

```mistakes
- **Expecting exact offsets after a failover.** Translation is conservative by design; expect up to `offset.lag.max` records per partition to be read again, and make consumers idempotent.
- **Turning on sync while standby consumers use the same group on the target.** Sync skips groups with active members.
- **Testing with groups the console consumer names itself.** `groups.exclude` drops `console-consumer-.*`, so they get no checkpoints.
- **Forgetting that checkpoints need syncs.** A group whose position is older than the first copied record gets no checkpoint.
- **Failing over producers to the remote topic.** Producers write local topics; `primary.orders` belongs to MirrorMaker.
- **Treating failback as "start the old flow again".** It is a reverse flow, groups set back by hand where MirrorMaker cannot translate (positions in remote topics), and a planned cut-over.
```

## Practice

```quiz
id: ot-why
question: Why do a record's offsets differ between a source topic and its remote topic, even with MirrorMaker?
options:
  - MirrorMaker renumbers records at random
  - text: The source may start above 0 or have gaps from transactions, compaction or deletes, and the copy starts at 0 with no gaps
    correct: true
  - The target has more partitions
  - They do not differ; offsets are copied
explain: Only Cluster Linking-style byte copies keep offsets; MirrorMaker produces new records.
```

```quiz
id: ot-rule
question: The latest sync at or before a group's offset 50 is 40 → 12. What checkpoint does the group get?
options:
  - "22"
  - "12"
  - text: "13"
    correct: true
  - None
explain: The group is ahead of the sync, so it is translated to one past the sync's downstream offset.
```

```quiz
id: ot-equal
question: The same sync, 40 → 12, and a group at exactly 40. What is its checkpoint?
options:
  - "13"
  - text: "12"
    correct: true
  - "40"
  - "28"
explain: At the sync itself, the mapping is exact.
```

```quiz
id: ot-lag
question: What does lowering offset.lag.max from 100 to 10 change?
options:
  - Records are replicated faster
  - text: Offset syncs are written more often, so translations are closer and fewer records are re-read after a failover
    correct: true
  - Checkpoints are emitted every 10 seconds
  - Consumers on the source lag less
explain: 0 writes a sync for every record, at a cost in the syncs topic.
```

```quiz
id: ot-active
question: sync.group.offsets.enabled is true, and three consumers in group reports already run on the target. What does MirrorMaker do with reports' offsets there?
options:
  - Overwrites them every interval
  - text: Leaves them alone, since the group has active members on the target
    correct: true
  - Stops the consumers
  - Deletes the group
explain: It only syncs groups that are empty or do not exist on the target.
```

```quiz
id: ot-missing
question: A source group's committed offset is older than the first record MirrorMaker copied. What happens to it?
options:
  - It is translated to 0
  - text: It gets no checkpoint, because no target offset corresponds to it
    correct: true
  - It is translated to the end
  - MirrorMaker copies the missing records
explain: The store returns "cannot translate" rather than guess.
```

```task
id: ot-sync
title: A group that follows itself
goal: |
  The primary's topic `payments` has 12 records, and the group `settle` has read them all. Run a flow to the secondary, file at `~/lab/mm2/mm2.properties`, that writes `settle`'s translated offset into the secondary's group `settle` and translates it exactly, so that `settle` stands at the end of `primary.payments` there. Then stop MirrorMaker.
setup: |
  @include shared/mm2.sh
  mm2_fresh
  ptopic payments
  seq 1 12 | sed 's/^/pay-/' | kcat -b $P -P -t payments
  pread settle payments 12
  rm -rf /home/learner/lab/mm2
  labdir mm2
hints:
  - "`primary->secondary.sync.group.offsets.enabled = true`, with `sync.group.offsets.interval.seconds` and `emit.checkpoints.interval.seconds` set low."
  - "`offset.lag.max = 0` writes a sync for every record, so a group at the end is translated exactly."
  - "Wait until `kafka-consumer-groups.sh --bootstrap-server localhost:9392 --describe --group settle` shows 12 for `primary.payments`."
checks:
  - name: settle stands at 12 on primary.payments, on the secondary
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9392 --describe --group settle 2>/dev/null | awk '$2 == "primary.payments" {print $3, $4, $5}'
    expect: "0 12 12"
    within: 30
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
  primary->secondary.topics = payments
  primary->secondary.sync.group.offsets.enabled = true
  offset.lag.max = 0
  replication.factor = 1
  checkpoints.topic.replication.factor = 1
  heartbeats.topic.replication.factor = 1
  offset-syncs.topic.replication.factor = 1
  offset.storage.replication.factor = 1
  status.storage.replication.factor = 1
  config.storage.replication.factor = 1
  emit.checkpoints.interval.seconds = 5
  sync.group.offsets.interval.seconds = 5
  EOF
  LOG_DIR=$HOME/lab/mm2/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" connect-mirror-maker.sh -daemon ~/lab/mm2/mm2.properties
  timeout 240 sh -c 'until kafka-consumer-groups.sh --bootstrap-server localhost:9392 --describe --group settle 2>/dev/null | grep -Eq "^settle +primary.payments +0 +12 "; do sleep 3; done'
  pkill -f 'MirrorMaker /home/learner/lab/mm2'
  timeout 60 sh -c 'while pgrep -f "[M]irrorMaker /home/learner/lab/mm2" >/dev/null; do sleep 1; done'
```

```task
id: ot-manual
title: Fail over by hand
goal: |
  The primary's topic `refunds` has 8 records, and the group `returns` has read them all. Run a flow to the secondary, file at `~/lab/mm2/mm2.properties`, that checkpoints `returns` but does not write group offsets, and wait until its checkpoint on the secondary has a downstream offset of 8. Stop MirrorMaker. Then set the secondary's group `returns` to that offset on `primary.refunds` yourself.
setup: |
  @include shared/mm2.sh
  mm2_fresh
  ptopic refunds
  seq 1 8 | sed 's/^/ref-/' | kcat -b $P -P -t refunds
  pread returns refunds 8
  rm -rf /home/learner/lab/mm2
  labdir mm2
hints:
  - "Leave `sync.group.offsets.enabled` at its default, false; set `offset.lag.max = 0` and `emit.checkpoints.interval.seconds = 5`."
  - "Read `primary.checkpoints.internal` on localhost:9392 with `--formatter org.apache.kafka.connect.mirror.formatters.CheckpointFormatter` and a `--timeout-ms`."
  - "`kafka-consumer-groups.sh --bootstrap-server localhost:9392 --group returns --topic primary.refunds:0 --reset-offsets --to-offset 8 --execute`"
checks:
  - name: the secondary has a checkpoint for returns at 8
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9392 --topic primary.checkpoints.internal --from-beginning --timeout-ms 8000 --formatter org.apache.kafka.connect.mirror.formatters.CheckpointFormatter 2>/dev/null | grep -c 'consumerGroupId=returns, topicPartition=primary.refunds-0, upstreamOffset=8, downstreamOffset=8'
    match: '[1-9][0-9]*'
  - name: returns stands at 8 on primary.refunds, on the secondary
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9392 --describe --group returns 2>/dev/null | awk '$2 == "primary.refunds" {print $3, $4}'
    expect: "0 8"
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
  primary->secondary.topics = refunds
  offset.lag.max = 0
  replication.factor = 1
  checkpoints.topic.replication.factor = 1
  heartbeats.topic.replication.factor = 1
  offset-syncs.topic.replication.factor = 1
  offset.storage.replication.factor = 1
  status.storage.replication.factor = 1
  config.storage.replication.factor = 1
  emit.checkpoints.interval.seconds = 5
  EOF
  LOG_DIR=$HOME/lab/mm2/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" connect-mirror-maker.sh -daemon ~/lab/mm2/mm2.properties
  timeout 240 sh -c 'until kafka-console-consumer.sh --bootstrap-server localhost:9392 --topic primary.checkpoints.internal --from-beginning --timeout-ms 8000 --formatter org.apache.kafka.connect.mirror.formatters.CheckpointFormatter 2>/dev/null | grep -q "consumerGroupId=returns, topicPartition=primary.refunds-0, upstreamOffset=8, downstreamOffset=8"; do sleep 3; done'
  pkill -f 'MirrorMaker /home/learner/lab/mm2'
  timeout 60 sh -c 'while pgrep -f "[M]irrorMaker /home/learner/lab/mm2" >/dev/null; do sleep 1; done'
  kafka-consumer-groups.sh --bootstrap-server localhost:9392 --group returns --topic primary.refunds:0 --reset-offsets --to-offset 8 --execute
```

## Back to one node

```console runnable
$ pkill -f 'MirrorMaker /home/learner/lab/mm2'; timeout 60 sh -c 'while pgrep -f "[M]irrorMaker /home/learner/lab/mm2" >/dev/null; do sleep 1; done'

$ klab stop
stopped
```

The next lesson runs replication both ways at once, and sets MirrorMaker beside the tools that do the same job.
