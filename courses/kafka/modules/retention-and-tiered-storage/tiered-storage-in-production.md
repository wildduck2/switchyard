---
id: tiered-storage-in-production
title: Tiered storage in production
summary: "In production the RemoteStorageManager is a real plugin, such as Aiven's open-source tiered-storage-for-apache-kafka (Apache 2.0), with backends for S3, Google Cloud Storage and Azure Blob Storage. See what it does that the lab's LocalTieredStorage does not, read its configuration, watch a tiered topic through the broker's remote-storage metrics, decide how much stays local, cap uploads and remote reads with KIP-956's quotas, and compare how other systems keep, delete and offload old data."
minutes: 40
objectives:
  - Say what a production RemoteStorageManager does that LocalTieredStorage does not, and read Aiven's plugin's configuration, from the backend to chunking, compression, encryption and the chunk cache
  - Watch a tiered topic through the broker's remote-storage metrics over JMX, and say which of them to alert on
  - Choose `local.retention.*` for a tiered topic from what local reads and recovery need
  - Cap upload and remote-read throughput cluster-wide with `remote.log.manager.copy.max.bytes.per.second` and `remote.log.manager.fetch.max.bytes.per.second`
  - Name the operational checks for a tiered cluster, from the version to the metadata topic
  - Compare retention, deletion and offloading in RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis Streams and the cloud services
sources:
  - title: "Aiven tiered-storage-for-apache-kafka (README)"
    url: https://github.com/Aiven-Open/tiered-storage-for-apache-kafka
  - title: "Tiered storage configs"
    url: https://kafka.apache.org/44/configuration/tiered-storage-configs/
  - title: "Monitoring: tiered storage monitoring"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "Kafka 4.4.0 release notes (KAFKA-20732, KAFKA-20977, KAFKA-21098)"
    url: https://downloads.apache.org/kafka/4.4.0/RELEASE_NOTES.html
  - title: "LocalTieredStorage.java (in the storage test fixtures)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/storage/src/testFixtures/java/org/apache/kafka/server/log/remote/storage/LocalTieredStorage.java
  - title: "KIP-956: Tiered Storage Quotas"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-956+Tiered+Storage+Quotas
  - title: "DynamicBrokerConfig.scala (DynamicRemoteLogConfig)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/core/src/main/scala/kafka/server/DynamicBrokerConfig.scala
  - title: "RabbitMQ streams"
    url: https://www.rabbitmq.com/docs/streams
  - title: "NATS JetStream streams"
    url: https://docs.nats.io/nats-concepts/jetstream/streams
  - title: "Redpanda Tiered Storage (vendor documentation)"
    url: https://docs.redpanda.com/current/manage/tiered-storage/
  - title: "Pulsar messaging concepts: retention and expiry"
    url: https://pulsar.apache.org/docs/next/concepts-messaging/
  - title: "Pulsar tiered storage overview"
    url: https://pulsar.apache.org/docs/next/tiered-storage-overview/
  - title: "Redis XTRIM"
    url: https://redis.io/docs/latest/commands/xtrim/
  - title: "Kinesis Data Streams: changing the retention period"
    url: https://docs.aws.amazon.com/streams/latest/dev/kinesis-extended-retention.html
  - title: "Amazon SQS message quotas"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/quotas-messages.html
  - title: "Google Pub/Sub subscription properties"
    url: https://docs.cloud.google.com/pubsub/docs/subscription-properties
  - title: "Google Pub/Sub replay overview"
    url: https://docs.cloud.google.com/pubsub/docs/replay-overview
  - title: "Azure Event Hubs features: event retention"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-features
---

## From a folder to an object store

The lab's `LocalTieredStorage` proves the mechanism: segments upload, local copies go, offset 0 comes back. It is also a list of what a production plugin has to do better. Its own source limits it to "a test or well-defined self-contained use-case" ([LocalTieredStorage.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/storage/src/testFixtures/java/org/apache/kafka/server/log/remote/storage/LocalTieredStorage.java)).

| | `LocalTieredStorage` (Kafka's test fixture) | A production RemoteStorageManager |
| --- | --- | --- |
| Where segments go | a folder on the broker's machine | an object store: S3, GCS, Azure Blob Storage |
| Survives the broker's disk | no | yes; the store keeps its own copies |
| Frees local disk | no, on the same disk | yes |
| Reads | whole files from the folder | ranged reads of chunks, with a cache |
| Compression, encryption | none | per chunk, optional |
| Upload rate limit | none of its own | its own, beside Kafka's quota |
| Shipped with Kafka | in a test jar, outside `libs/` | no; a plugin you install on every broker |

Managed Kafka services run storage layers of their own; [[cloud-services-compared]] covers them. On your own brokers you install a plugin.

## A real RemoteStorageManager

One open-source plugin is **Aiven's [tiered-storage-for-apache-kafka](https://github.com/Aiven-Open/tiered-storage-for-apache-kafka)**, a "RemoteStorageManager for Apache Kafka® Tiered Storage": "The project is licensed under the Apache license, version 2.0." Aiven is a vendor that sells managed Kafka, and the project is theirs; it is used here because it is open source and implements KIP-405's interface as Kafka defines it, not because it is the only choice.

It has one RemoteStorageManager class, `io.aiven.kafka.tieredstorage.RemoteStorageManager`, a core library, and one library per backend: **AWS S3**, **Google Cloud Storage** and **Azure Blob Storage**. Installing it is unpacking two archives, the core (`core-<version>.tgz`) and one backend (`s3-<version>.tgz`, `gcs-...` or `azure-...`), on every broker, and pointing the broker at them. Its README gives this example for Google Cloud Storage, after the broker-side lines of the previous lesson (`remote.log.storage.system.enable=true` and the metadata manager's listener):

```properties
remote.log.storage.manager.class.path=/path/to/core/*:/path/to/storage/*
remote.log.storage.manager.class.name=io.aiven.kafka.tieredstorage.RemoteStorageManager
rsm.config.chunk.size=4194304
rsm.config.storage.backend.class=io.aiven.kafka.tieredstorage.storage.gcs.GcsStorage
rsm.config.storage.gcs.bucket.name=my-bucket
rsm.config.storage.gcs.credentials.default=true
rsm.config.fetch.chunk.cache.class=io.aiven.kafka.tieredstorage.fetch.cache.DiskChunkCache
rsm.config.fetch.chunk.cache.path=/cache/root/directory
rsm.config.fetch.chunk.cache.size=17179869184
rsm.config.fetch.chunk.cache.prefetch.max.size=16777216
rsm.config.fetch.chunk.cache.retention.ms=600000
rsm.config.upload.rate.limit.bytes.per.second=104857600
```

- **`class.path=/path/to/core/*:/path/to/storage/*`**: every jar in the two unpacked directories, separated by `:`, loaded in the plugin's own class loader, as the lab loads `/opt/kafka/libs-test/*`.
- **`rsm.config.storage.backend.class`** picks the backend; the S3 and Azure backends have classes of their own, with their bucket, region and credential settings under `rsm.config.storage.`. The README names, for S3, the multipart upload part size, `rsm.config.storage.s3.multipart.upload.part.size`, 25 MiB by default, and recommends a bucket lifecycle rule that aborts incomplete multipart uploads a crash can leave behind. The other keys are in the plugin's docs, per version.
- **`rsm.config.storage.gcs.credentials.default=true`**: use the machine's default Google credentials, so no key goes in the file.
- **`rsm.config.chunk.size=4194304`**: the plugin cuts each segment into chunks, 4 MiB recommended. Each chunk is transformed on its own, so a reader fetches only the chunks it needs, not the whole segment.
- **Transformations**: optional **Zstandard compression**, always or only when the segment's first batch is not already compressed, and optional **client-side encryption** with an envelope scheme: an AES-256 data key per segment, itself encrypted with an RSA key from a key ring. With encryption, the object store never sees plaintext, and access to the bucket alone does not give access to the data.
- **`rsm.config.fetch.chunk.cache.*`**: a cache of fetched chunks, here on disk (`DiskChunkCache`) at a path, 16 GiB (`17179869184`), with read-ahead up to 16 MiB and entries kept 10 minutes. A backfill that reads a segment from start to end hits the store once per chunk, not once per fetch. The README calls the in-memory cache generally unsuitable for production.
- **`rsm.config.upload.rate.limit.bytes.per.second=104857600`**: the plugin's own upload cap, 100 MiB/s. Kafka's own quota, below, caps the RemoteLogManager instead.

Match the plugin's version to your Kafka version with the project's `RELEASES.md`; the README says it follows KIP-405's API. Some newer parts are marked experimental in the README itself, an Iceberg mode as alpha and a SOCKS5 proxy as experimental; read the README of the version you install.

## Watching a tiered topic

The broker publishes the remote tier's health as metrics, over JMX. [[monitoring]] covers JMX in full; here it takes one environment variable. Turn tiering on as in the earlier lessons, but start the node with `JMX_PORT=9999`, then write the same data:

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
JMX_PORT=9999 /usr/local/lib/sandbox/start.d/kafka
w=0; until kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -qx __remote_log_metadata || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
J=service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi
kafka-topics.sh --bootstrap-server localhost:9092 --create --topic tiered --partitions 1 --config remote.storage.enable=true --config local.retention.ms=1000 --config segment.bytes=1048576 --config file.delete.delay.ms=1000
echo 'first record' | kcat -b localhost:9092 -P -t tiered
kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic tiered --num-records 4000 --record-size 1000 --throughput -1
w=0; until kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic tiered --time earliest-local | grep -qv ':0$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
```

- **`JMX_PORT=9999`** before the start script is read by `kafka-run-class.sh`, which every Kafka script runs through: the node opens JMX on port 9999, without authentication. Set this way, it applies to that one command, not to the shell.
- **`J=...`** keeps the JMX URL in a shell variable for the commands below; open a new terminal and you set it again.
- The rest is the previous lessons' topic and data, and the wait, up to 60 tries, until segment 0 has left the broker's disk. The node has just restarted, so the first local delete comes about half a minute after the start, when the broker runs its first retention check.

The per-topic remote-storage metrics are MBeans `kafka.server:type=BrokerTopicMetrics,name=Remote...,topic=T`; only the follower-side `BuildRemoteLogAuxState...` pair is named otherwise. A pattern reads them all:

```console runnable
$ kafka-jmx.sh --jmx-url $J --object-name 'kafka.server:type=BrokerTopicMetrics,name=Remote*,topic=tiered' --attributes Count,Value --one-time true --report-format properties 2>/dev/null
time=1794715237467
kafka.server:type=BrokerTopicMetrics,name=RemoteCopyBytesPerSec,topic=tiered:Count=4051330
kafka.server:type=BrokerTopicMetrics,name=RemoteCopyLagBytes,topic=tiered:Value=0
kafka.server:type=BrokerTopicMetrics,name=RemoteCopyLagSegments,topic=tiered:Value=0
kafka.server:type=BrokerTopicMetrics,name=RemoteCopyRequestsPerSec,topic=tiered:Count=4
kafka.server:type=BrokerTopicMetrics,name=RemoteDeleteLagBytes,topic=tiered:Value=0
kafka.server:type=BrokerTopicMetrics,name=RemoteDeleteLagSegments,topic=tiered:Value=0
kafka.server:type=BrokerTopicMetrics,name=RemoteLogMetadataCount,topic=tiered:Value=4
kafka.server:type=BrokerTopicMetrics,name=RemoteLogSizeBytes,topic=tiered:Value=4051330
kafka.server:type=BrokerTopicMetrics,name=RemoteLogSizeComputationTime,topic=tiered:Value=0
```

- **`--object-name '...name=Remote*,topic=tiered'`** is a pattern: `*` in a value matches every metric whose name starts with `Remote` for this topic. The quotes keep the shell off the `*`.
- **`--attributes Count,Value`** reads `Count` from the meters (the ones named `...PerSec`, which also have rates) and `Value` from the gauges; each MBean reports the one it has. **`--report-format properties`** prints one `MBEAN:ATTRIBUTE=value` per line after the read's `time`.
- **`RemoteCopyBytesPerSec` `Count`** and **`RemoteCopyRequestsPerSec` `Count`**: bytes and segments uploaded since the node started, the whole topic in four uploads.
- **`RemoteLogSizeBytes`**, "The total size of a remote log in bytes", 4051330 as in the previous lessons, and **`RemoteLogMetadataCount`**, "The total number of metadata entries for remote storage": 4, one per remote segment, although each segment has two events in `__remote_log_metadata`.
- **`RemoteCopyLagBytes`** and **`RemoteCopyLagSegments`**: "Bytes which are eligible for tiering, but are not in remote storage yet", and segments. Zero: nothing waits.
- **`RemoteDeleteLag*`**: remote segments past `retention.*` and not yet deleted. **`RemoteLogSizeComputationTime`**: how long the broker took to add up the remote log's size.
- **Meters appear on first use.** The gauges are all here, but of the meters only the two that have counted something. No remote read, delete or error has happened yet, so `RemoteFetch...PerSec`, `RemoteDeleteRequestsPerSec` and the `...ErrorsPerSec` meters (failed copies, fetches and deletes) are not listed. The next read makes the fetch ones appear.

Now read from the remote tier, and the fetch meters move:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic tiered --partition 0 --offset 0 --max-messages 1 --timeout-ms 20000 2>/dev/null
first record

$ kafka-jmx.sh --jmx-url $J --object-name 'kafka.server:type=BrokerTopicMetrics,name=RemoteFetch*,topic=tiered' --attributes Count --one-time true --report-format properties 2>/dev/null
time=1794715239596
kafka.server:type=BrokerTopicMetrics,name=RemoteFetchBytesPerSec,topic=tiered:Count=1037200
kafka.server:type=BrokerTopicMetrics,name=RemoteFetchRequestsPerSec,topic=tiered:Count=1
```

One consumer read one record, and the broker fetched from the remote tier for it: one remote fetch request. `RemoteFetchBytesPerSec` counts the bytes of records the broker read from the store for it, 1037200, far more than the one record. A fetch takes batches up to the consumer's limit for a partition, `max.partition.fetch.bytes`, 1 MiB by default, and stops at the end of the remote segment: here that was all of segment 0, whose size the previous lesson's metadata gave as `segmentSizeInBytes=1037200`. The console consumer printed one record and dropped the rest. No `RemoteFetchErrorsPerSec` appears, since nothing failed.

The ones to graph and alert on, from the monitoring page's "Tiered Storage Monitoring" list ([monitoring](https://kafka.apache.org/44/operations/monitoring/)):

| Metric | Why it matters | Alert when |
| --- | --- | --- |
| `RemoteCopyLagBytes`, `RemoteCopyLagSegments` | segments waiting to upload stay on local disk | it grows for longer than an upload takes |
| `RemoteCopyErrorsPerSec`, `RemoteFetchErrorsPerSec`, `RemoteDeleteErrorsPerSec` | the plugin or the store is failing | above zero for minutes |
| `RemoteDeleteLagBytes`, `RemoteDeleteLagSegments` | expired data still in the bucket, still billed | it grows |
| `RemoteLogReaderTaskQueueSize`, `RemoteLogReaderAvgIdlePercent` (`org.apache.kafka.storage.internals.log:type=RemoteStorageThreadPool`) | remote reads queue up behind the reader threads | the queue nears `remote.log.reader.max.pending.tasks`, idle near 0 |
| `RemoteLogManagerTasksAvgIdlePercent` (`kafka.log.remote:type=RemoteLogManager`) | the copy threads are busy | idle near 0 |
| `remote-copy-throttle-time-avg`, `remote-fetch-throttle-time-avg` and their `-max` (`kafka.server:type=RemoteLogManager`) | the quotas below are holding traffic back | often above zero |
| `LocalRetentionSizeInPercent`, `RetentionSizeInPercent` (`kafka.log.remote:type=RemoteLogManager`, per partition) | local and total size against `local.retention.bytes` and `retention.bytes` | well above 100 |

`kafka-log-dirs.sh` stays useful beside them: it reports only the local tier, so a partition whose local size keeps growing on a tiered topic is one whose uploads are stuck.

## How much to keep local

Local retention is what the broker's disk must hold; total retention is what the bucket holds. Questions that size `local.retention.ms` and `local.retention.bytes`:

- **How far behind do healthy consumers run?** Reads within local retention come from the page cache or local disk; reads beyond it go to the store, through the plugin and its cache. Keep local retention well above the normal lag of every consumer group, so that only backfills and replays read remotely. `RemoteFetchRequestsPerSec` rising without a backfill means it is too short.
- **How long may an upload be stuck?** A segment is deleted locally only once uploaded, so a store outage fills local disks with segments waiting, which `RemoteCopyLagBytes` shows. The disk must hold local retention plus the longest outage you plan for.
- **What does a broker restart or a new replica cost?** A new replica copies only the local tier from the leader. Smaller local retention means faster recovery and reassignment; that is half the point of tiering.

A common start is hours to a day locally and the business's retention in total, then adjusted from the lag and remote-read metrics.

## Quotas: KIP-956

Turning tiering on for an existing topic makes every closed segment eligible at once, and a backfill can read terabytes from the store. KIP-956 added broker-wide caps for both directions:

| Setting | Default | Update mode |
| --- | --- | --- |
| `remote.log.manager.copy.max.bytes.per.second` | `9223372036854775807`, unlimited | cluster-wide |
| `remote.log.manager.fetch.max.bytes.per.second` | `9223372036854775807`, unlimited | cluster-wide |
| `remote.log.manager.copy.quota.window.num`, `.window.size.seconds` | 11 samples of 1 second | read-only |
| `remote.log.manager.fetch.quota.window.num`, `.window.size.seconds` | 11 samples of 1 second | read-only |

When the **copy** quota is used up, the RLM task "waits until the write rate falls below the specified quota" (KIP-956) before uploading its next segment; the expiration of remote segments runs in its own thread pool, so throttled uploads do not stop deletes. When the **fetch** quota is used up, the broker answers that partition's remote read with an empty result, while other partitions in the same fetch still get data. KIP-956 recommends client fetch quotas below the broker's limit, so one client cannot use it all. The throttle shows in the throttle-time metrics in the table above.

Both caps are cluster-wide dynamic settings, set like the cluster default retention in the "Retention in depth" lesson, and a running RemoteLogManager picks them up without a restart (`DynamicRemoteLogConfig` in the 4.4 source):

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config remote.log.manager.copy.max.bytes.per.second=52428800,remote.log.manager.fetch.max.bytes.per.second=104857600
Completed updating default config for brokers in the cluster.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --describe
Default configs for brokers in the cluster are:
  min.insync.replicas=1 sensitive=false synonyms={DYNAMIC_DEFAULT_BROKER_CONFIG:min.insync.replicas=1}
  remote.log.manager.copy.max.bytes.per.second=52428800 sensitive=false synonyms={DYNAMIC_DEFAULT_BROKER_CONFIG:remote.log.manager.copy.max.bytes.per.second=52428800}
  remote.log.manager.fetch.max.bytes.per.second=104857600 sensitive=false synonyms={DYNAMIC_DEFAULT_BROKER_CONFIG:remote.log.manager.fetch.max.bytes.per.second=104857600}

$ kafka-jmx.sh --jmx-url $J --object-name kafka.server:type=RemoteLogManager --one-time true --report-format properties 2>/dev/null
```

- **50 MiB/s up and 100 MiB/s down for each broker.** The values must be at least 1. `min.insync.replicas=1` in the cluster defaults is the node's own, kept by the controller with eligible leader replicas ([[replication-and-isr]]).
- **The `kafka-jmx.sh` read prints nothing.** `kafka.server:type=RemoteLogManager` is where the throttle-time metrics will live, as attributes named with dashes, `remote-copy-throttle-time-avg` and `-max`, `remote-fetch-throttle-time-avg` and `-max` (the monitoring page writes them as `name=...`). But the MBean does not exist yet: in the 4.4 source the broker creates these sensors the first time a quota holds traffic back, and nothing has been throttled on this node. So the tool finds nothing to read and reports "No matched attributes for the queried objects" on standard error, which `2>/dev/null` drops. After a throttled upload the two copy attributes are there, and after a throttled remote read the two fetch ones.
- The thread pools, `remote.log.manager.copier.thread.pool.size`, `remote.log.manager.expiration.thread.pool.size` and `remote.log.reader.threads` (10 each), are dynamic too, but each change may at most halve or double the current value.

## Running it

- **Version.** Run 4.3.2 or later on 4.3, or 4.4.0: both fix KAFKA-20732, which could delete in-retention data from both tiers after a leader election.
- **The metadata topic.** `__remote_log_metadata` is as important as the data: without it the broker cannot find a remote segment. Keep its replication factor 3 and `min.isr` 2, the defaults, and its retention unlimited.
- **Lag in both directions.** 4.3.2 and 4.4.0 fixed a phantom lag of one in the copy-lag metrics, `RemoteCopyLagSegments` and `RemoteCopyLagBytes`, on low-throughput partitions (KAFKA-20977), and 4.4.0 a phantom delete lag that never drained after a leader became a follower (KAFKA-21098). On a fixed release, growing copy lag means segments wait locally and disks fill, and growing delete lag means expired data is still in the bucket.
- **Plugin credentials** live in `rsm.config.*` settings in `server.properties` or come from the machine's identity; prefer the second, and Kafka's configuration providers, which read secrets from files or vaults, for the first.
- **Deletes are asynchronous.** Deleting a tiered topic or disabling it with `remote.log.delete.on.disable` removes remote objects in the background, as the previous lesson showed; a bucket lifecycle rule is a safety net, never the only mechanism, because the metadata topic would still list the segments.
- **Test with `LocalTieredStorage`, run with a real plugin.** The test plugin is fine for a laptop or a CI job that checks your topic settings; production gets the plugin for your store, at the version that matches your Kafka.

```mistakes
- **Running `LocalTieredStorage` beyond a test.** Its remote tier is a local folder: no durability, no disk saved.
- **Turning tiering on for a large existing topic without a copy quota.** Every closed segment uploads at once.
- **Setting local retention below normal consumer lag.** Every read goes to the object store.
- **Sizing local disks for local retention only.** A store outage stops local deletes; size for the outage too.
- **Not alerting on `RemoteCopyLagBytes`.** Stuck uploads fill local disks silently until they are full.
- **Putting cloud keys in plain text in `server.properties`.** Use machine identity or a configuration provider.
- **Treating `__remote_log_metadata` as disposable.** Without it, remote segments cannot be found.
```

## How others do it

Kafka keeps a log for a time or a size, deletes it a segment at a time, lets an operator cut a prefix, and, production-ready since 3.9, can move old segments to object storage behind the same offsets. The others draw the lines differently:

| System | Retention | Deleting on purpose | Offloading to object storage |
| --- | --- | --- | --- |
| **Kafka** | `retention.ms`, `retention.bytes` per partition; whole segments | `kafka-delete-records.sh` (a prefix); tombstones on compacted topics | tiered storage, production-ready since 3.9, with a RemoteStorageManager plugin |
| **Redpanda** (vendor docs) | Kafka's topic properties | `rpk topic trim-prefix`, which moves the log start offset | Tiered Storage; "This feature requires an enterprise license" |
| **RabbitMQ streams** | `x-max-age`, `x-max-length-bytes`; per segment | none described on the streams page | none described |
| **NATS JetStream** | maximum age, bytes and messages; discard `Old` or `New`; `Limits`, `Interest` or `WorkQueue` retention | messages leave under `Interest` and `WorkQueue` once consumed | none described |
| **Pulsar** | retention for acknowledged messages, TTL for unacknowledged ones, per namespace | acknowledged messages are deleted by default | tiered storage with S3, GCS, Azure, Aliyun OSS and filesystem offloaders |
| **Redis Streams** | none built in; trimmed by the application | `XTRIM` by `MAXLEN` or `MINID`, `XDEL` by ID | none; memory |
| **Kinesis Data Streams** | 24 hours by default, up to 8760 hours (365 days) | none described on the retention page | no; history beyond 365 days goes elsewhere |
| **Amazon SQS** | 4 days by default, 1 minute to 14 days | consumers delete each message | no |
| **Google Pub/Sub** | subscription retention 7 days by default, 10 minutes to 31 days; topic retention | acknowledging; seek back needs retention | no |
| **Azure Event Hubs** | Standard 1 hour by default, up to 7 days; Premium and Dedicated up to 90 days; or log compaction by key | "Events can't be explicitly deleted" | Capture, which archives to Azure Storage or Data Lake |

What the rows say:

- **Redpanda** speaks the Kafka API and takes Kafka's topic properties, `retention.ms` and `retention.bytes`, so retention works as in this module. Its `rpk topic trim-prefix` cuts a prefix as `kafka-delete-records.sh` does: Redpanda "sets the LogStartOffset for partitions to the requested offset" ([rpk topic trim-prefix](https://docs.redpanda.com/current/reference/rpk/rpk-topic/rpk-topic-trim-prefix/)). Its Tiered Storage offloads "log segments to object storage" (S3, Google Cloud Storage, Azure), with `cloud_storage_enabled` on the cluster, `redpanda.storage.mode=tiered` per topic (the recommended way since v26.1; before it, `redpanda.remote.write` and `redpanda.remote.read`), and `retention.local.target.ms` and `.bytes` in the role of Kafka's `local.retention.*`. Its docs say "This feature requires an enterprise license", so the sandbox's Community Edition does not run it ([Redpanda docs](https://docs.redpanda.com/current/manage/tiered-storage/), vendor documentation; [[redpanda-compared]]).
- **RabbitMQ streams** keep a log with `x-max-age` and `x-max-length-bytes`, and, as in Kafka, "retention is evaluated on per segment basis", with segments of 500,000,000 bytes by default (`x-stream-max-segment-size-bytes`). The streams page describes neither deleting single messages nor tiering ([streams](https://www.rabbitmq.com/docs/streams); [[rabbitmq-compared]]).
- **NATS JetStream** limits a stream by age, bytes and message count, all unlimited by default: "On a real cluster you'd always set at least one of these." At a limit, discard `Old` deletes "the oldest messages ... to make room" and `New` "turns away new messages when the stream is full". `Interest` and `WorkQueue` retention "delete messages once a consumer has read them", which Kafka never does ([streams](https://docs.nats.io/nats-concepts/jetstream/streams); [[nats-jetstream-compared]]).
- **Pulsar** separates the two cases Kafka merges: by default it will "immediately delete all messages that have been acknowledged by a consumer" and "persistently store all unacknowledged messages in a message backlog"; retention keeps acknowledged messages and a TTL expires unacknowledged ones, per namespace ([messaging](https://pulsar.apache.org/docs/next/concepts-messaging/)). Its tiered storage moves "older backlog data" from BookKeeper to cheaper storage "while still allowing clients to access the backlog as if nothing has changed": offloaders for S3, GCS, Azure and Aliyun OSS through jclouds, and filesystems through Hadoop, shipped as a separate binary distribution ([tiered storage](https://pulsar.apache.org/docs/next/tiered-storage-overview/)).
- **Redis Streams** live in memory, so retention is trimming: `XTRIM` "evicts older entries" by count (`MAXLEN`) or by ID (`MINID`); with `~` it trims only whole nodes, "possibly slightly more" than asked, the same whole-unit rule as Kafka's segments. `XDEL` removes single entries by ID, which Kafka cannot ([XTRIM](https://redis.io/docs/latest/commands/xtrim/), [XDEL](https://redis.io/docs/latest/commands/xdel/)).
- **Kinesis Data Streams** keeps "24 hours by default, up to 8760 hours (365 days)"; "Additional charges apply for streams with a retention period set above 24 hours", and decreasing it makes older records inaccessible "almost immediately" ([retention](https://docs.aws.amazon.com/streams/latest/dev/kinesis-extended-retention.html)).
- **Amazon SQS** is a queue: "By default, a message is retained for 4 days. The minimum is 60 seconds (1 minute). The maximum is 1,209,600 seconds (14 days)", and a consumer deletes each message it has processed, with `DeleteMessage` or through an SDK that does it on success ([quotas](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/quotas-messages.html), [visibility timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)).
- **Google Pub/Sub** keeps unacknowledged messages per subscription, "Default value = 7 days", from 10 minutes to 31 days, and can "retain acknowledged messages" for that time; seeking back to a time needs that retention, while snapshots last at most seven days ([properties](https://docs.cloud.google.com/pubsub/docs/subscription-properties), [replay](https://docs.cloud.google.com/pubsub/docs/replay-overview)).
- **Azure Event Hubs** retains by time: Standard defaults to 1 hour and allows 7 days, Premium and Dedicated 90 days. Its other option is log compaction, which "retains only the latest event for each unique key", like a compacted Kafka topic. "Events can't be explicitly deleted", and "Event Hubs is a real-time streaming engine, not a database. For long-term storage, use Event Hubs Capture", which writes Avro or Parquet to Azure Storage, a pipeline beside the log rather than a tier behind it ([features](https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-features); [[cloud-services-compared]]).

The pattern: the logs (Kafka, Redpanda, RabbitMQ streams, Kinesis, Event Hubs) keep data for a time or a size whether it was read or not, and delete in whole units; the queues (SQS, Pub/Sub subscriptions, Pulsar by default, NATS `WorkQueue`) delete what was consumed. Only Kafka, Redpanda and Pulsar put a second, cheaper tier behind the same offsets; the cloud logs cap retention and offer an export instead. [[diskless-kafka]] takes the idea to its end, with no local tier at all.

When you would pick each, for keeping history:

- **Kafka with tiered storage** when you want weeks to years of replayable history behind the same offsets and clients, and can run a RemoteStorageManager plugin.
- **Redpanda** when you want the same on the Kafka API and have, or will buy, its enterprise licence.
- **Pulsar** when you want acknowledged and unacknowledged data handled separately, with offloading built in.
- **RabbitMQ streams or NATS JetStream** for history that fits on the brokers' disks, beside their queue features.
- **Redis Streams** for short, memory-sized history trimmed by count or ID.
- **Kinesis or Event Hubs** for managed logs up to their caps (365 days, 90 days), with an export (Capture, or a consumer writing to S3) for anything older.
- **SQS or Pub/Sub** when history is not the point: work is consumed and gone, with days of retention as a buffer.

## Practice

```quiz
id: tp-local-vs-real
question: Why is `LocalTieredStorage` not a production RemoteStorageManager?
options:
  - It cannot upload segments larger than 1 MiB
  - text: Its remote tier is a local folder, so it frees no disk and is lost with the machine
    correct: true
  - It does not write to `__remote_log_metadata`
  - It only works with ZooKeeper
explain: Its source limits it to tests and self-contained use; production needs an object store behind the plugin.
```

```quiz
id: tp-plugin
question: What does Aiven's tiered-storage-for-apache-kafka provide?
options:
  - A fork of Kafka with tiering
  - text: A RemoteStorageManager plugin, Apache 2.0, with S3, Google Cloud Storage and Azure Blob Storage backends
    correct: true
  - A RemoteLogMetadataManager that replaces `__remote_log_metadata`
  - A managed Kafka service
explain: "Its class is `io.aiven.kafka.tieredstorage.RemoteStorageManager`, loaded through `remote.log.storage.manager.class.path`."
```

```quiz
id: tp-chunks
question: Why does the plugin split each segment into chunks?
options:
  - Object stores cannot hold files over 4 MiB
  - text: Each chunk is compressed and encrypted on its own, so a reader fetches only the chunks it needs
    correct: true
  - To spread a segment over several buckets
  - Kafka requires it
explain: An index maps original positions to transformed ones.
```

```quiz
id: tp-copy-lag
question: "`RemoteCopyLagBytes` for a topic has grown for an hour. What is happening?"
options:
  - Consumers are reading slowly from the remote tier
  - text: Segments eligible for upload are not reaching the remote tier, so they stay on local disk
    correct: true
  - Remote segments are not being deleted after retention
  - The topic's local retention is too long
explain: Check the plugin, the store and RemoteCopyErrorsPerSec before the local disks fill.
```

```quiz
id: tp-local
question: Which is the best reason to keep local retention above the normal lag of every consumer group?
options:
  - Remote data cannot be read
  - text: Reads within local retention avoid the object store; only backfills and replays read remotely
    correct: true
  - Local retention limits the total retention
  - Consumers cannot cross the local log start offset
explain: Remote reads work, but are slower and cost requests.
```

```quiz
id: tp-copy-quota
question: "The copy quota `remote.log.manager.copy.max.bytes.per.second` is used up. What happens?"
options:
  - Producers are throttled
  - Segments are deleted locally without upload
  - text: The RemoteLogManager waits before uploading its next segment; remote expiration goes on in its own pool
    correct: true
  - The broker returns an error to consumers
explain: KIP-956; local disks hold the waiting segments meanwhile.
```

```quiz
id: tp-fetch-quota
question: A consumer's fetch covers two partitions, one served from the remote tier, and the fetch quota is used up. What does it get?
options:
  - An error for the whole fetch
  - text: Data for the local partition, and an empty result for the remote one until the rate falls
    correct: true
  - Both partitions' data, late
  - Nothing until the quota window ends
explain: Only the remote part is throttled.
```

```quiz
id: tp-others
question: Which of these systems put a second, cheaper storage tier behind the same offsets or positions, as Kafka's tiered storage does? Choose all that apply.
options:
  - text: Pulsar
    correct: true
  - text: Redpanda, with an enterprise licence
    correct: true
  - Azure Event Hubs
  - Amazon SQS
explain: Pulsar offloads sealed segments and Redpanda log segments, both still readable by clients. Event Hubs exports with Capture instead; SQS keeps at most 14 days.
```

```task
id: tp-remote-bytes
title: What the remote tier holds
goal: |
  The setup has turned tiered storage on with remote JMX on port 9999 (`service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi`) and filled the tiered topic `sensor-history`. Read from the broker's metrics how many bytes of `sensor-history` its remote tier holds, and write that number alone to `~/lab/tiered/remote-bytes.txt`.
folder: /home/learner/lab/tiered
setup: |
  jmx=9999
  @include shared/tiered-on.sh
  t=sensor-history
  first='sensor 0'
  opts=""
  @include shared/tiered-topic.sh
  # let the last uploads land, so the remote size stays put while the task is done: once every
  # record is uploaded and gone from the broker's disk, the local log starts at the log end offset
  # (earliest-pending-upload cannot be used, since it prints nothing once everything is uploaded)
  w=0
  until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sensor-history --time earliest-local 2>/dev/null)" = "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic sensor-history --time latest 2>/dev/null)" ] || [ $w -ge 30 ]; do
    w=$((w+1)); sleep 1
  done
  # and the size gauge catch up with them: it equals the remote .log files of this topic id
  id=$(kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic sensor-history 2>/dev/null | head -1 | sed 's/.*TopicId: \([^[:space:]]*\).*/\1/')
  w=0
  until [ "$(kafka-jmx.sh --jmx-url service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi --object-name 'kafka.server:type=BrokerTopicMetrics,name=RemoteLogSizeBytes,topic=sensor-history' --attributes Value --one-time true --report-format properties 2>/dev/null | grep -o 'Value=[0-9]*' | cut -d= -f2)" = "$(find /var/lib/klab/remote/kafka-tiered-storage -path "*/sensor-history-0-$id/*.log" -exec stat -c %s {} + 2>/dev/null | awk '{s+=$1} END {print s+0}')" ] || [ $w -ge 30 ]; do
    w=$((w+1)); sleep 1
  done
  mkdir -p /home/learner/lab/tiered
  rm -f /home/learner/lab/tiered/remote-bytes.txt
hints:
  - "The metric is the gauge `kafka.server:type=BrokerTopicMetrics,name=RemoteLogSizeBytes,topic=sensor-history`, attribute `Value`."
  - "`kafka-jmx.sh --jmx-url service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi --object-name 'kafka.server:type=BrokerTopicMetrics,name=RemoteLogSizeBytes,topic=sensor-history' --attributes Value --one-time true --report-format properties 2>/dev/null`, then keep the digits after `Value=`."
checks:
  - name: remote-bytes.txt holds one number
    run: cat /home/learner/lab/tiered/remote-bytes.txt
    match: '[1-9][0-9]*'
  - name: it is the broker's RemoteLogSizeBytes for sensor-history
    run: |
      m=$(kafka-jmx.sh --jmx-url service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi --object-name 'kafka.server:type=BrokerTopicMetrics,name=RemoteLogSizeBytes,topic=sensor-history' --attributes Value --one-time true --report-format properties 2>/dev/null | grep -o 'Value=[0-9]*' | cut -d= -f2)
      f=$(cat /home/learner/lab/tiered/remote-bytes.txt 2>/dev/null)
      [ -n "$m" ] && [ "$m" = "$f" ] && echo same || echo "the file says ${f:-nothing}, the broker ${m:-nothing}"
    expect: same
solution: |
  kafka-jmx.sh --jmx-url service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi --object-name 'kafka.server:type=BrokerTopicMetrics,name=RemoteLogSizeBytes,topic=sensor-history' --attributes Value --one-time true --report-format properties 2>/dev/null | grep -o 'Value=[0-9]*' | cut -d= -f2 > ~/lab/tiered/remote-bytes.txt
```

```task
id: tp-quotas
title: Cap the remote traffic
goal: |
  The setup has turned tiered storage on. Cap every broker's uploads to the remote tier at 50 MiB/s (52428800 bytes) and its remote reads at 100 MiB/s (104857600 bytes), cluster-wide, without restarting anything.
setup: |
  @include shared/tiered-on.sh
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --delete-config remote.log.manager.copy.max.bytes.per.second >/dev/null 2>&1 || true
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --delete-config remote.log.manager.fetch.max.bytes.per.second >/dev/null 2>&1 || true
hints:
  - "Both are cluster-wide settings: `--entity-type brokers --entity-default`."
  - "`--add-config remote.log.manager.copy.max.bytes.per.second=52428800,remote.log.manager.fetch.max.bytes.per.second=104857600`"
checks:
  - name: uploads are capped at 50 MiB/s for every broker
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --describe 2>/dev/null | grep -o 'DYNAMIC_DEFAULT_BROKER_CONFIG:remote\.log\.manager\.copy\.max\.bytes\.per\.second=[0-9]*'
    expect: "DYNAMIC_DEFAULT_BROKER_CONFIG:remote.log.manager.copy.max.bytes.per.second=52428800"
  - name: remote reads are capped at 100 MiB/s for every broker
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --describe 2>/dev/null | grep -o 'DYNAMIC_DEFAULT_BROKER_CONFIG:remote\.log\.manager\.fetch\.max\.bytes\.per\.second=[0-9]*'
    expect: "DYNAMIC_DEFAULT_BROKER_CONFIG:remote.log.manager.fetch.max.bytes.per.second=104857600"
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config remote.log.manager.copy.max.bytes.per.second=52428800,remote.log.manager.fetch.max.bytes.per.second=104857600
```
