---
id: configuring-tiered-storage
title: Configuring tiered storage
summary: "Tiered storage is switched on in two places: the broker, which needs remote.log.storage.system.enable, a RemoteStorageManager plugin and a listener for the metadata manager, and each topic, with remote.storage.enable and its two retentions. Read the broker's settings line by line and turn them on with Kafka's LocalTieredStorage, see what the broker creates at start, read the topic settings and the rules the broker enforces, follow the upload events in __remote_log_metadata, switch tiering off for a topic in KIP-950's two modes, and delay uploads with remote.copy.lag.*."
minutes: 45
objectives:
  - Read the broker's tiered-storage settings before and after switching it on, and explain each line of the LocalTieredStorage configuration
  - Say what the broker creates at start with tiering on, from the plugin's folder to `__remote_log_metadata` and its configs
  - Explain the topic configuration of a tiered topic, and the rules the broker enforces on local and total retention
  - Read a segment's `COPY_SEGMENT_STARTED` and `COPY_SEGMENT_FINISHED` events in `__remote_log_metadata` with its formatter
  - Switch tiering off for a topic in KIP-950's two modes, read-only and delete, and name the errors the broker gives for the wrong combinations
  - Delay uploads with `remote.copy.lag.ms` and `remote.copy.lag.bytes`, within the limit local retention sets
sources:
  - title: "Operations: tiered storage (quick start, disabling, delay upload)"
    url: https://kafka.apache.org/44/operations/tiered-storage/
  - title: "Tiered storage configs"
    url: https://kafka.apache.org/44/configuration/tiered-storage-configs/
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "KIP-950: Tiered Storage Disablement"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-950%3A++Tiered+Storage+Disablement
  - title: "LocalTieredStorage.java (in the storage test fixtures)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/storage/src/testFixtures/java/org/apache/kafka/server/log/remote/storage/LocalTieredStorage.java
  - title: "LogConfig.java (the tiered-storage validation rules)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/storage/src/main/java/org/apache/kafka/storage/internals/log/LogConfig.java
  - title: "TopicBasedRemoteLogMetadataManager.java (the metadata topic)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/storage/src/main/java/org/apache/kafka/server/log/remote/metadata/storage/TopicBasedRemoteLogMetadataManager.java
  - title: "RemoteLogMetadataSerde.java (RemoteLogMetadataFormatter)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/storage/src/main/java/org/apache/kafka/server/log/remote/metadata/storage/serialization/RemoteLogMetadataSerde.java
  - title: "RemoteLogSegmentMetadata.java (the fields of a metadata event)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/storage/api/src/main/java/org/apache/kafka/server/log/remote/storage/RemoteLogSegmentMetadata.java
resources:
  - title: "kafka-storage 4.4.0 on Maven Central (the test-fixtures jar)"
    url: https://repo1.maven.org/maven2/org/apache/kafka/kafka-storage/4.4.0/
    kind: reference
    note: Where Apache publishes kafka-storage-4.4.0-test-fixtures.jar, the jar that holds LocalTieredStorage.
---

## What the lab's broker has

Every lesson starts from a reset node, with tiered storage off. Ask it for the settings the previous lesson named:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all | grep -E '^ *remote\.log\.(storage\.system\.enable|storage\.manager\.class\.(name|path)|metadata\.manager\.class\.name|metadata\.manager\.listener\.name|manager\.task\.interval\.ms)=' | awk '{print $1}'
remote.log.manager.task.interval.ms=30000
remote.log.metadata.manager.class.name=org.apache.kafka.server.log.remote.metadata.storage.TopicBasedRemoteLogMetadataManager
remote.log.metadata.manager.listener.name=null
remote.log.storage.manager.class.name=null
remote.log.storage.manager.class.path=null
remote.log.storage.system.enable=false
```

- **`--describe --all`** on a broker lists every broker setting with its value, in name order; **`grep -E`** keeps six of them, and **`awk '{print $1}'`** keeps the first field of each line, `name=value`, dropping `sensitive=` and the synonyms. A setting with no value prints as `null`.
- **`remote.log.storage.system.enable=false`**: the switch, off by default. It is read-only, so turning it on means the config file and a restart.
- **`remote.log.storage.manager.class.name=null`** and **`.class.path=null`**: no RemoteStorageManager. Kafka has no default to offer.
- **`remote.log.metadata.manager.class.name`** already names Kafka's topic-based metadata manager, the default; its **`listener.name`** is unset, and is required once tiering is on.
- **`remote.log.manager.task.interval.ms=30000`**: the RLM's copy and expiry tasks run every 30 seconds by default.

## The broker side, line by line

The operations page's quick start gives these lines for a single KRaft broker listening on `PLAINTEXT://:9092` ([tiered storage](https://kafka.apache.org/44/operations/tiered-storage/)). The lab uses them with its own paths, and one more line to make the RLM's tasks fast:

```properties
remote.log.storage.system.enable=true
remote.log.metadata.manager.listener.name=PLAINTEXT
remote.log.storage.manager.class.name=org.apache.kafka.server.log.remote.storage.LocalTieredStorage
remote.log.storage.manager.class.path=/opt/kafka/libs-test/*
remote.log.storage.manager.impl.prefix=rsm.config.
remote.log.metadata.manager.impl.prefix=rlmm.config.
rsm.config.dir=/var/lib/klab/remote
rlmm.config.remote.log.metadata.topic.replication.factor=1
rlmm.config.remote.log.metadata.topic.min.isr=1
log.retention.check.interval.ms=1000
remote.log.manager.task.interval.ms=1000
```

- **`remote.log.storage.system.enable=true`** enables tiered storage on the broker and starts the RemoteLogManager and its thread pools. Without it nothing else here is read.
- **`remote.log.metadata.manager.listener.name=PLAINTEXT`**: the default metadata manager is a Kafka client of its own broker, producing to and consuming from `__remote_log_metadata`; this names the listener it connects to. It must be one of `listeners`; the lab's is `PLAINTEXT`.
- **`remote.log.storage.manager.class.name`** is the plugin's class, and **`.class.path`** where to load it from, with a classloader of its own, so a plugin's own dependencies do not clash with the broker's. Several entries are separated by `:`, and a folder with `/*` loads every jar in it. The quick start points it at the one jar, `/PATH/TO/kafka-storage-4.4.0-test-fixtures.jar`; the lab's folder holds only that jar.
- **The two `impl.prefix` lines** are the defaults, written out: settings that start with `rsm.config.` go to the RemoteStorageManager and those with `rlmm.config.` to the metadata manager, prefix removed.
- **`rsm.config.dir`** reaches `LocalTieredStorage` as `dir`, "The root directory of this storage". It creates `kafka-tiered-storage` inside it. The docs' sample uses `/tmp/kafka-remote-storage`; the lab uses `/var/lib/klab/remote`, which the learner owns and the reset empties. With no `dir` at all the plugin makes a temporary directory, so always set it. Its other settings, `delete.on.close`, `delete.enable` (to simulate a store that never deletes) and `transferer.class` (to simulate failed copies), are for Kafka's own tests.
- **The two `rlmm.config.remote.log.metadata.topic.*` lines** make `__remote_log_metadata` fit one broker: replication factor 1 instead of 3, and `min.insync.replicas` 1 instead of 2. A cluster of three or more keeps the defaults.
- **`log.retention.check.interval.ms=1000`** and **`remote.log.manager.task.interval.ms=1000`** run the local retention check and the RLM's tasks every second, for the lab. The quick start has the first; the second is the lab's, so uploads follow within a second rather than half a minute. Production keeps the defaults.

## Switch it on

The same steps as in the previous lesson: stop the node, append the lines, make the plugin's folder, start the node, wait for the metadata topic. Each wait gives up after 60 tries.

```sh runnable
kafka-server-stop.sh --node-id=1
w=0; until ! pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
cat >> /etc/kafka/server.properties <<'EOF'
remote.log.storage.system.enable=true
remote.log.metadata.manager.listener.name=PLAINTEXT
remote.log.storage.manager.class.name=org.apache.kafka.server.log.remote.storage.LocalTieredStorage
remote.log.storage.manager.class.path=/opt/kafka/libs-test/*
remote.log.storage.manager.impl.prefix=rsm.config.
remote.log.metadata.manager.impl.prefix=rlmm.config.
rsm.config.dir=/var/lib/klab/remote
rlmm.config.remote.log.metadata.topic.replication.factor=1
rlmm.config.remote.log.metadata.topic.min.isr=1
log.retention.check.interval.ms=1000
remote.log.manager.task.interval.ms=1000
EOF
mkdir -p /var/lib/klab/remote
/usr/local/lib/sandbox/start.d/kafka
w=0; until kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -qx __remote_log_metadata || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
```

Ask again:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all | grep -E '^ *remote\.log\.(storage\.system\.enable|storage\.manager\.class\.(name|path)|metadata\.manager\.class\.name|metadata\.manager\.listener\.name|manager\.task\.interval\.ms)=' | awk '{print $1}'
remote.log.manager.task.interval.ms=1000
remote.log.metadata.manager.class.name=org.apache.kafka.server.log.remote.metadata.storage.TopicBasedRemoteLogMetadataManager
remote.log.metadata.manager.listener.name=PLAINTEXT
remote.log.storage.manager.class.name=org.apache.kafka.server.log.remote.storage.LocalTieredStorage
remote.log.storage.manager.class.path=/opt/kafka/libs-test/*
remote.log.storage.system.enable=true

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all | grep -E '^ *remote\.log\.storage\.system\.enable='
  remote.log.storage.system.enable=true sensitive=false synonyms={STATIC_BROKER_CONFIG:remote.log.storage.system.enable=true, DEFAULT_CONFIG:remote.log.storage.system.enable=false}
```

Five of the six changed. The synonyms say where the new value comes from: **`STATIC_BROKER_CONFIG`**, the broker's file, ahead of the built-in `DEFAULT_CONFIG` of `false`. The `rsm.config.` and `rlmm.config.` lines are not broker settings at all; they are passed to the plugins as they start. `kafka-configs.sh` never shows their values: in the 4.4 source the broker treats a name it does not define as possibly secret (`maybeSensitive`), and reports its value as `null`.

## What the broker made at start

Three things appeared when the node started with tiering on: the plugin's folder, the metadata manager, and its topic.

```console runnable
$ ls /var/lib/klab/remote
kafka-tiered-storage

$ grep -o 'Successfully configured topic-based RLMM' /var/log/kafka/server.log
Successfully configured topic-based RLMM

$ grep -o 'Topic __remote_log_metadata created. TopicId: [^,]*, numPartitions: [0-9]*, replicationFactor: [0-9]*' /var/log/kafka/server.log
Topic __remote_log_metadata created. TopicId: Xbe6hyHdQJi9TXjQbO0pAQ, numPartitions: 50, replicationFactor: 1

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic __remote_log_metadata | head -1
Topic: __remote_log_metadata	TopicId: Xbe6hyHdQJi9TXjQbO0pAQ	PartitionCount: 50	ReplicationFactor: 1	Configs: remote.storage.enable=false,min.insync.replicas=1,cleanup.policy=delete,retention.ms=-1
```

- **`kafka-tiered-storage`**: `LocalTieredStorage`'s root, made inside `rsm.config.dir` when the plugin is configured, so it is there before any tiered topic exists. It holds nothing until the first upload.
- **`Successfully configured topic-based RLMM`**: the metadata manager's line once it has its settings; the full line goes on `with config:` and every `rlmm.config.` setting it received.
- **`Topic __remote_log_metadata created`**: the metadata manager created its own topic on first start, with **50 partitions** (`remote.log.metadata.topic.num.partitions`) and the **replication factor 1** of the lab's line. The full line goes on with the topic's `config:`. On a later start it finds the topic and logs that it exists.
- **`--describe | head -1`** keeps the summary line of the 50-partition description. The **`Configs:`** are the ones the metadata manager sets on its topic in the 4.4 source: `remote.storage.enable=false` (the metadata of the remote tier is never itself tiered), `min.insync.replicas` from its `min.isr` setting, `cleanup.policy=delete`, and `retention.ms=-1`, unlimited, from `remote.log.metadata.topic.retention.ms`.

## The topic side, line by line

The quick start's topic, with its five settings:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic tiered --partitions 1 --config remote.storage.enable=true --config local.retention.ms=1000 --config retention.ms=3600000 --config segment.bytes=1048576 --config file.delete.delay.ms=1000
Created topic tiered.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name tiered --describe
Dynamic configs for topic tiered are:
  file.delete.delay.ms=1000 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:file.delete.delay.ms=1000, DEFAULT_CONFIG:log.segment.delete.delay.ms=60000}
  local.retention.ms=1000 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:local.retention.ms=1000, DEFAULT_CONFIG:log.local.retention.ms=-2}
  remote.storage.enable=true sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:remote.storage.enable=true}
  retention.ms=3600000 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:retention.ms=3600000}
  segment.bytes=1048576 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:segment.bytes=1048576, DEFAULT_CONFIG:log.segment.bytes=1073741824}
```

- **`remote.storage.enable=true`**: "To enable tiered storage for a topic, set this configuration to true." It has no broker default (its only synonym is the topic's own): every tiered topic says so itself.
- **`local.retention.ms=1000`**: keep a local segment one second past its newest record, once it is uploaded. Its broker default is `log.local.retention.ms`, `-2`, which means "use `retention.ms`".
- **`retention.ms=3600000`**: keep an hour in all; after that, remote segments are deleted too. Its only synonym is the topic's own: describe lists the broker's seven-day default, set in hours, only when a `log.retention.ms` is set somewhere, as the "Retention in depth" lesson showed.
- **`segment.bytes=1048576`** and **`file.delete.delay.ms=1000`**: the [[the-log-on-disk]] settings that make segments roll and go quickly, for the demo.

The broker checks two rules on a tiered topic, both in the 4.4 source's `LogConfig`. Local retention must not be longer than the whole:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic tiered-wrong --config remote.storage.enable=true --config retention.ms=3600000 --config local.retention.ms=7200000
Error while executing topic command : Invalid value 7200000 for configuration local.retention.ms: Value must not be more than retention.ms property value: 3600000
[2026-11-15 03:56:30,195] ERROR org.apache.kafka.common.errors.InvalidConfigurationException: Invalid value 7200000 for configuration local.retention.ms: Value must not be more than retention.ms property value: 3600000
 (org.apache.kafka.tools.TopicCommand)
```

The same check refuses `local.retention.ms=-1` (unlimited) beside a limited `retention.ms`, with "Value must not be -1 as retention.ms value is set as 3600000.", and runs for `local.retention.bytes` against `retention.bytes`. The other rule, `cleanup.policy=delete`, the previous lesson showed. Neither rule runs for an ordinary topic, which is why the broker accepts any `local.retention.ms` there and ignores it.

## What the metadata topic records

Write the same data as in the previous lesson, wait until segment 0 has left the broker's disk, then read `__remote_log_metadata`. Its records are binary; Kafka ships a formatter for them, `RemoteLogMetadataFormatter`, in the `kafka-storage` jar the console consumer already loads:

```console runnable
$ echo 'first record' | kcat -b localhost:9092 -P -t tiered

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic tiered --num-records 4000 --record-size 1000 --throughput -1 >/dev/null

$ w=0; until kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic tiered --time earliest-local | grep -qv ':0$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic __remote_log_metadata --from-beginning --timeout-ms 10000 --formatter 'org.apache.kafka.server.log.remote.metadata.storage.serialization.RemoteLogMetadataSerde$RemoteLogMetadataFormatter' 2>/dev/null | head -1
partition: 38, offset: 0, value: RemoteLogSegmentMetadata{remoteLogSegmentId=RemoteLogSegmentId{topicIdPartition=2GRGK8CET86JoyK1FAusPg:tiered-0, id=C85DbZAyS5q5bnmkpgRoLw}, startOffset=0, endOffset=1024, brokerId=1, maxTimestampMs=1794714991525, eventTimestampMs=1794714992634, segmentLeaderEpochs={0=0}, segmentSizeInBytes=1037200, customMetadata=Optional.empty, state=COPY_SEGMENT_STARTED, txnIdxEmpty=true}

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic __remote_log_metadata --from-beginning --timeout-ms 10000 --formatter 'org.apache.kafka.server.log.remote.metadata.storage.serialization.RemoteLogMetadataSerde$RemoteLogMetadataFormatter' 2>/dev/null | grep -o 'startOffset=[0-9]*, endOffset=[0-9]*\|state=[A-Z_]*'
startOffset=0, endOffset=1024
state=COPY_SEGMENT_STARTED
state=COPY_SEGMENT_FINISHED
startOffset=1025, endOffset=2048
state=COPY_SEGMENT_STARTED
state=COPY_SEGMENT_FINISHED
startOffset=2049, endOffset=3072
state=COPY_SEGMENT_STARTED
state=COPY_SEGMENT_FINISHED
startOffset=3073, endOffset=4000
state=COPY_SEGMENT_STARTED
state=COPY_SEGMENT_FINISHED
```

- **`--formatter '...RemoteLogMetadataSerde$RemoteLogMetadataFormatter'`** names the class that decodes each record; the single quotes keep the shell off the `$`. **`--from-beginning`** reads every metadata partition from its start, and **`--timeout-ms 10000`** ends the read ten seconds after the last record. **`2>/dev/null`** drops the consumer's notices from standard error.
- **`partition: 38, offset: 0`**: the formatter's own prefix. All the events of `tiered-0` go to one metadata partition, picked by a hash of its topic id and partition number, so they are in order. The topic id is new for every topic, so your partition number differs.
- **`RemoteLogSegmentMetadata{...}`**: one remote segment. **`remoteLogSegmentId`** is the topic id and partition, then the segment id you saw in the file names. **`startOffset`** and **`endOffset`** are its first and last offsets, **`brokerId=1`** the leader that copied it, **`maxTimestampMs`** the newest record's timestamp in it, **`eventTimestampMs`** when this event was written, **`segmentLeaderEpochs={0=0}`** the leader epochs it covers (epoch 0 from offset 0), **`segmentSizeInBytes`** the size of its `.log`, **`customMetadata`** whatever the plugin chose to return (`LocalTieredStorage` returns none), **`state=COPY_SEGMENT_STARTED`** the event: the RLM is about to call the plugin, and **`txnIdxEmpty=true`** that the segment's transaction index is empty: no aborted transactions in it.
- **`state=COPY_SEGMENT_FINISHED`** comes from the next record, a **`RemoteLogSegmentMetadataUpdate`**, which carries no offsets, so the `grep` shows only its state: the copy succeeded, and only now is the segment readable from the remote tier and may its local copy go. A segment that expires later gets `DELETE_SEGMENT_STARTED` and `DELETE_SEGMENT_FINISHED` in the same way.
- **Four segments**, the same offsets as in the previous lesson: 0 to 1024, 1025 to 2048, 2049 to 3072, and 3073 to 4000, the last one uploaded once the broker had rolled it.

## Switching it off for a topic

KIP-950, in KRaft clusters since 3.9, gives two ways out, read-only and delete, and the broker refuses anything in between. Both are `kafka-configs.sh --alter` on the topic. First, the obvious one:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name tiered --alter --add-config remote.storage.enable=false 2>&1 | grep '^Caused by'
Caused by: org.apache.kafka.common.errors.InvalidConfigurationException: It is invalid to disable remote storage without deleting remote data. If you want to keep the remote data and turn to read only, please set `remote.storage.enable=true,remote.log.copy.disable=true`. If you want to disable remote storage and delete all remote data, please set `remote.storage.enable=false,remote.log.delete.on.disable=true`.
```

`2>&1 | grep '^Caused by'` keeps the one line of the tool's stack trace that matters, the broker's reason. The message names both ways.

**Read-only** keeps the remote data and stops uploads. `remote.log.copy.disable` "Determines whether tiered data for a topic should become read only, and no more data uploading on a topic." Alone it is refused too:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name tiered --alter --add-config remote.log.copy.disable=true 2>&1 | grep '^Caused by'
Caused by: org.apache.kafka.common.errors.InvalidConfigurationException: When `remote.log.copy.disable` is set to true, the `local.retention.ms` and `retention.ms` must be set to the identical value because there will be no more logs copied to the remote storage.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name tiered --alter --add-config remote.log.copy.disable=true,local.retention.ms=-2
Completed updating config for topic tiered.

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic tiered --partition 0 --offset 0 --max-messages 1 --timeout-ms 20000 --formatter-property print.offset=true 2>/dev/null
Offset:0	first record
```

- With uploads stopped, local retention no longer applies: "the local retention configuration (i.e. local.retention.ms/bytes) becomes irrelevant, and all data expiration follows the topic-wide retention configuration" (the topic configs page), so local segments now stay for `retention.ms`. A one-second `local.retention.ms` would promise a small disk that the broker no longer keeps; the operations page warns this "might confuse users and cause unexpected disk full". So the broker asks for `local.retention.ms` and `local.retention.bytes` equal to `retention.ms` and `retention.bytes`, or **`-2`**, which means the same, and refuses anything else (the check is skipped for `-2`).
- **Offset 0 still comes back**: "Clients can fetch the archived log, but no new data will be archived to the remote storage" (KIP-950). Retention still applies to all of it: remote segments still expire after `retention.ms`.

**Delete** turns tiering off and deletes the remote data. `remote.log.delete.on.disable` "Determines whether tiered data for a topic should be deleted after tiered storage is disabled on a topic." It goes with `remote.storage.enable=false`:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name tiered --alter --add-config remote.storage.enable=false,remote.log.delete.on.disable=true
Completed updating config for topic tiered.

$ w=0; until [ -z "$(find /var/lib/klab/remote -name '*.log')" ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ find /var/lib/klab/remote
/var/lib/klab/remote
/var/lib/klab/remote/kafka-tiered-storage
/var/lib/klab/remote/kafka-tiered-storage/tiered-0-2GRGK8CET86JoyK1FAusPg

$ for t in earliest earliest-local latest; do printf '%s: ' $t; kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic tiered --time $t | tr '\n' ' '; echo; done
earliest: tiered:0:4001 
earliest-local: tiered:0:4001 
latest: tiered:0:4001 

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic tiered --partition 0 --offset 0 --max-messages 1 --timeout-ms 5000 --formatter-property print.offset=true
[2026-11-15 03:57:28,068] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 0 messages
```

- **The `until` loop** waits, up to 60 tries, until `find` lists no `.log` file in the remote tier. The deletes are asynchronous: KIP-950 says the remote segments "will be deleted asynchronously as part of the disablement process".
- **The partition folder stays**, empty. `LocalTieredStorage` deletes a segment's files and leaves folders alone; its source notes that the RSM interface has no call to delete a partition yet (KAFKA-15166).
- **`earliest` is now 4001**, where the broker's disk starts: "Log start offset (LSO) is updated to match the Local Log Start Offset". Offsets 0 to 4000 are gone for good. The topic is an ordinary local topic again, with `retention.ms` as its only retention.
- **The read from offset 0 finds nothing.** Offset 0 is below the log start offset now, so the consumer is reset to the end of the partition (the console consumer's default reset is `latest` without `--from-beginning`), waits five seconds, and stops: `ERROR Error processing message, terminating consumer process` with `TimeoutException`, then `Processed a total of 0 messages`. That is how the tool ends a bounded read, not a failure. No KIP-848 notice prints, since `--partition` uses no consumer group.

Tiering can be switched back on for the topic later, with `remote.storage.enable=true`, and offsets carry on without a gap. Switching it off for the **broker** is a different matter: delete or disable the tiered topics first, then set `remote.log.storage.system.enable=false` and restart, or the broker refuses to start.

## Delaying uploads

By default a segment is uploaded as soon as it is eligible, so the newest closed segments exist in both tiers until local retention removes them. Two topic settings in 4.4 (KIP-1241) delay the upload, with broker defaults `log.remote.copy.lag.ms` and `log.remote.copy.lag.bytes`:

| Setting | Default | A segment may be uploaded when |
| --- | --- | --- |
| `remote.copy.lag.ms` | `0`: at once | its newest record is at least this old; `-1` takes the effective `local.retention.ms` |
| `remote.copy.lag.bytes` | `-1`: take the effective `local.retention.bytes`, no check if that is unlimited | at least this many bytes of newer local data follow it |

"A segment becomes eligible when either the size lag or the time lag is met." The docs' example: seven days in all, three days locally, and `remote.copy.lag.ms=86400000` keeps the newest day out of the remote tier, so the object store holds one day less of duplicates. The lag cannot exceed local retention, since a segment must be uploaded before local retention may delete it. See both:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic tiered-later --partitions 1 --config remote.storage.enable=true --config local.retention.ms=120000 --config remote.copy.lag.ms=60000 --config segment.bytes=1048576
Created topic tiered-later.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic tiered-later --num-records 3000 --record-size 1000 --throughput -1 >/dev/null

$ for t in latest-tiered earliest-pending-upload latest; do printf '%s: ' $t; kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic tiered-later --time $t | tr '\n' ' '; echo; done
latest-tiered: 
earliest-pending-upload: tiered-later:0:0 
latest: tiered-later:0:3000 

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name tiered-later --alter --add-config remote.copy.lag.ms=600000 2>&1 | grep '^Caused by'
Caused by: org.apache.kafka.common.errors.InvalidConfigurationException: Invalid value 600000 for configuration remote.copy.lag.ms: Value must not exceed local.retention.ms (effective value: 120000)
```

- **`remote.copy.lag.ms=60000`** beside **`local.retention.ms=120000`**: upload a segment once its newest record is a minute old; keep it locally two minutes.
- **`latest-tiered` prints nothing**: nothing is uploaded yet, the broker answers `-1`, and the tool skips it. **`earliest-pending-upload` is 0**: everything waits. Ask again after a minute and the two closed segments are in the remote tier.
- **`remote.copy.lag.ms=600000` is refused**: ten minutes of lag beside two minutes of local retention would let local retention want a segment gone before it may be uploaded.

The trade-off is what a lost broker costs: a segment not yet uploaded exists only on the replicas.

```mistakes
- **Forgetting `remote.log.metadata.manager.listener.name`.** The default metadata manager needs it to reach its own broker.
- **Leaving `rlmm.config.remote.log.metadata.topic.replication.factor` at 3 on a smaller cluster.** The metadata topic cannot be created.
- **Looking for the values of `rsm.config.*` in `kafka-configs.sh --describe`.** They are the plugins' settings, not the broker's; read them in `server.properties`.
- **Running `LocalTieredStorage` in production.** It is a test class that copies files to a local directory: no durability beyond that disk.
- **Setting `local.retention.ms` above `retention.ms` on a tiered topic.** Refused; local is part of the whole.
- **Turning off `remote.storage.enable` without `remote.log.delete.on.disable=true`.** Refused; choose read-only or delete.
- **Leaving local retention short after `remote.log.copy.disable=true`.** Refused; set it to `-2` or to the total.
- **Expecting delete mode to keep old offsets readable.** The log start offset moves to the local log start offset; the remote data is gone.
- **Disabling tiering on the broker with tiered topics left.** The broker will not start.
```

## Practice

```quiz
id: ct-prefix
question: "What does the broker do with the line `rsm.config.dir=/var/lib/klab/remote`?"
options:
  - Sets a broker directory called rsm.config.dir
  - text: Passes `dir=/var/lib/klab/remote` to the RemoteStorageManager plugin
    correct: true
  - Passes it to the metadata manager
  - Ignores it; it is not a broker config
explain: "`remote.log.storage.manager.impl.prefix` is `rsm.config.` by default; the prefix is removed."
```

```quiz
id: ct-listener
question: Why does the default RemoteLogMetadataManager need `remote.log.metadata.manager.listener.name`?
options:
  - To expose a REST API
  - text: It is a Kafka client of its own broker, reading and writing `__remote_log_metadata` through that listener
    correct: true
  - To connect to the object store
  - To talk to the KRaft controller
explain: Its producer and consumer connect to the broker on the named listener.
```

```quiz
id: ct-metadata-configs
question: "`__remote_log_metadata` shows `Configs: remote.storage.enable=false,min.insync.replicas=1,cleanup.policy=delete,retention.ms=-1`. Who set them?"
options:
  - The operator, with kafka-configs.sh
  - text: The metadata manager, when it created its topic, from its `remote.log.metadata.topic.*` settings
    correct: true
  - The controller, for every internal topic
  - The plugin, LocalTieredStorage
explain: The metadata of the remote tier is never tiered itself, and is kept for ever.
```

```quiz
id: ct-events
question: "In `__remote_log_metadata`, a segment has `COPY_SEGMENT_STARTED` and no `COPY_SEGMENT_FINISHED`. What is true?"
options:
  - The segment is readable from the remote tier
  - text: The copy is under way or failed; the local copy must stay
    correct: true
  - The segment has expired
  - The plugin deleted it
explain: Only a finished copy makes a segment remote; local deletion waits for it.
```

```quiz
id: ct-readonly
question: You want a tiered topic to stop uploading but keep its remote data readable. Which configs?
options:
  - "`remote.storage.enable=false`"
  - "`remote.storage.enable=false,remote.log.delete.on.disable=true`"
  - text: "`remote.storage.enable=true,remote.log.copy.disable=true`, with `local.retention.*` at -2 or equal to `retention.*`"
    correct: true
  - "`local.retention.ms=-1`"
explain: KIP-950's read-only mode; the broker checks the local retention.
```

```quiz
id: ct-delete-mode
question: "A tiered topic has `earliest` 0 and `earliest-local` 4001. You set `remote.storage.enable=false,remote.log.delete.on.disable=true`. What does `earliest` give once the deletes are done?"
options:
  - "0"
  - text: "4001"
    correct: true
  - Nothing; the topic is deleted
  - "-1"
explain: The log start offset moves to the local log start offset; the remote offsets are gone.
```

```quiz
id: ct-lag
question: "A tiered topic has `local.retention.ms=120000`. What happens to `remote.copy.lag.ms=600000`?"
options:
  - Segments are uploaded ten minutes after they close
  - Local retention becomes ten minutes
  - text: The broker refuses it, since it exceeds the effective local retention
    correct: true
  - It is accepted and ignored
explain: A segment must be uploaded before local retention may delete it.
```

```task
id: ct-broker-on
title: Switch tiered storage on
goal: |
  Turn tiered storage on for the lab's node with Kafka's `LocalTieredStorage`: the switch on, the metadata manager on the listener `PLAINTEXT`, the plugin loaded from `/opt/kafka/libs-test/*`, its folder `/var/lib/klab/remote`, the metadata topic at replication factor 1 and min ISR 1, and the lab's one-second retention check and RLM tasks. Restart the node so that it takes the settings. If you ran the block in "Switch it on", it is already done.
hints:
  - "Stop the node with `kafka-server-stop.sh --node-id=1` and wait until `pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties'` finds nothing."
  - "Append the lines from \"The broker side, line by line\" to `/etc/kafka/server.properties`, `mkdir -p /var/lib/klab/remote`, then start the node with `/usr/local/lib/sandbox/start.d/kafka`."
checks:
  - name: the running broker has tiering on, from its file
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all 2>/dev/null | grep -o 'STATIC_BROKER_CONFIG:remote\.log\.storage\.system\.enable=[a-z]*'
    expect: "STATIC_BROKER_CONFIG:remote.log.storage.system.enable=true"
    within: 60
  - name: the plugin is LocalTieredStorage
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all 2>/dev/null | grep -E '^ *remote\.log\.storage\.manager\.class\.name=' | awk '{print $1}'
    expect: "remote.log.storage.manager.class.name=org.apache.kafka.server.log.remote.storage.LocalTieredStorage"
  - name: the plugin keeps the remote tier in /var/lib/klab/remote
    run: grep '^rsm[.]config[.]dir=' /etc/kafka/server.properties | tail -1
    expect: "rsm.config.dir=/var/lib/klab/remote"
  - name: the metadata manager created its topic, with one replica
    run: |
      kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic __remote_log_metadata 2>/dev/null | head -1 | grep -o 'ReplicationFactor: [0-9]*'
    expect: "ReplicationFactor: 1"
    within: 60
solution: |
  kafka-server-stop.sh --node-id=1
  w=0; until ! pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  printf '%s\n' 'remote.log.storage.system.enable=true' 'remote.log.metadata.manager.listener.name=PLAINTEXT' 'remote.log.storage.manager.class.name=org.apache.kafka.server.log.remote.storage.LocalTieredStorage' 'remote.log.storage.manager.class.path=/opt/kafka/libs-test/*' 'remote.log.storage.manager.impl.prefix=rsm.config.' 'remote.log.metadata.manager.impl.prefix=rlmm.config.' 'rsm.config.dir=/var/lib/klab/remote' 'rlmm.config.remote.log.metadata.topic.replication.factor=1' 'rlmm.config.remote.log.metadata.topic.min.isr=1' 'log.retention.check.interval.ms=1000' 'remote.log.manager.task.interval.ms=1000' >> /etc/kafka/server.properties
  mkdir -p /var/lib/klab/remote
  /usr/local/lib/sandbox/start.d/kafka
  w=0; until kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -qx __remote_log_metadata || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
```

```task
id: ct-read-only
title: Freeze the audit trail's remote tier
goal: |
  The topic `audit-trail` is tiered, keeps a day in all (`retention.ms` = 86400000) and has already moved its oldest segments to the remote tier. Stop it uploading, keep its remote data readable, and set its local retention so the broker accepts the change. Offset 0, the record `first audit`, must still be readable.
setup: |
  @include shared/tiered-on.sh
  t=audit-trail
  first='first audit'
  opts="--config retention.ms=86400000"
  @include shared/tiered-topic.sh
hints:
  - "KIP-950's read-only mode is `remote.log.copy.disable=true`, with `remote.storage.enable` left at `true`."
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name audit-trail --alter --add-config remote.log.copy.disable=true,local.retention.ms=-2`"
checks:
  - name: uploads are off for audit-trail
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name audit-trail --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:remote\.log\.copy\.disable=[a-z]*'
    expect: "DYNAMIC_TOPIC_CONFIG:remote.log.copy.disable=true"
  - name: the topic is still tiered
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name audit-trail --describe --all 2>/dev/null | grep -E '^ *remote\.storage\.enable=' | awk '{print $1}'
    expect: "remote.storage.enable=true"
  - name: local retention is -2 or the same as retention.ms
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name audit-trail --describe --all 2>/dev/null | grep -E '^ *local\.retention\.ms=' | awk '{print $1}'
    match: 'local\.retention\.ms=(-2|86400000)'
  - name: offset 0 is still read from the remote tier
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic audit-trail --partition 0 --offset 0 --max-messages 1 --timeout-ms 8000 2>/dev/null
    expect: first audit
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name audit-trail --alter --add-config remote.log.copy.disable=true,local.retention.ms=-2
```

```task
id: ct-delete-on-disable
title: Turn tiering off and drop the remote copy
goal: |
  The topic `scratch-tiered` is tiered and its oldest segments are only in the remote tier. Switch tiered storage off for this topic and have the broker delete its remote data. Once the deletes are done, the topic starts where the broker's disk does.
setup: |
  @include shared/tiered-on.sh
  t=scratch-tiered
  first='scratch 0'
  opts=""
  @include shared/tiered-topic.sh
hints:
  - "`remote.storage.enable=false` alone is refused; it needs `remote.log.delete.on.disable=true` beside it."
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name scratch-tiered --alter --add-config remote.storage.enable=false,remote.log.delete.on.disable=true`"
checks:
  - name: tiering is off for scratch-tiered
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name scratch-tiered --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:remote\.storage\.enable=[a-z]*'
    expect: "DYNAMIC_TOPIC_CONFIG:remote.storage.enable=false"
  - name: the remote data is to be deleted
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name scratch-tiered --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:remote\.log\.delete\.on\.disable=[a-z]*'
    expect: "DYNAMIC_TOPIC_CONFIG:remote.log.delete.on.disable=true"
  - name: no remote segment of this topic is left
    run: |
      id=$(kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic scratch-tiered 2>/dev/null | head -1 | sed 's/.*TopicId: \([^[:space:]]*\).*/\1/')
      if [ -z "$id" ]; then echo "no topic scratch-tiered"; else n=$(find /var/lib/klab/remote/kafka-tiered-storage -path "*/scratch-tiered-0-$id/*.log" 2>/dev/null | wc -l | tr -d ' '); echo "$n remote segments"; fi
    expect: 0 remote segments
    within: 60
  - name: the topic no longer starts at offset 0
    run: |
      e=$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic scratch-tiered --time earliest 2>/dev/null | cut -d: -f3)
      [ "${e:-0}" -gt 0 ] && echo "starts past 0" || echo "earliest is ${e:-unknown}"
    expect: starts past 0
    within: 60
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name scratch-tiered --alter --add-config remote.storage.enable=false,remote.log.delete.on.disable=true
```
