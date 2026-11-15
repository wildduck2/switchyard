---
id: what-to-watch
title: What to watch on a broker
summary: "A broker has hundreds of MBeans and a dashboard needs a few dozen. Sort them with the USE and RED methods into health, throughput, latency, saturation, errors, replication and KRaft, read each group in the lab, and watch BytesInPerSec and request times move while a load runs."
minutes: 45
objectives:
  - Use the USE and RED methods to choose broker metrics
  - Read the health gauges, UnderReplicatedPartitions, UnderMinIsrPartitionCount, OfflinePartitionsCount, ActiveControllerCount and OfflineLogDirectoryCount, and say their normal values
  - Watch BytesInPerSec and MessagesInPerSec move under a load and compute a rate from two Counts
  - Read request latency percentiles from TotalTimeMs and its parts, and say which part points where
  - Read RequestHandlerAvgIdlePercent and NetworkProcessorAvgIdlePercent and say when a broker is saturated
  - Name the error, replication, log, quota and KRaft controller and raft metrics worth graphing
sources:
  - title: "Monitoring"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "RequestMetrics.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/server/src/main/java/org/apache/kafka/network/metrics/RequestMetrics.java
  - title: "KafkaRequestHandler.scala (4.4.0), the request handler idle meters"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/core/src/main/scala/kafka/server/KafkaRequestHandler.scala
  - title: "KafkaRaftMetrics.java (4.4.0), the raft-metrics attributes"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/raft/src/main/java/org/apache/kafka/raft/internals/KafkaRaftMetrics.java
  - title: "The USE Method (Brendan Gregg)"
    url: https://www.brendangregg.com/usemethod.html
  - title: "The RED Method: how to instrument your services (Grafana Labs blog, vendor source)"
    url: https://grafana.com/blog/2018/08/02/the-red-method-how-to-instrument-your-services/
---

## Two ways to choose

A broker publishes hundreds of MBeans. Graphing all of them hides the few that matter. Two well-known methods help you choose.

- **USE**, from Brendan Gregg, is for resources: "For every resource, check utilization, saturation, and errors." **Utilization** is how busy it is, **saturation** is work waiting because it is full, **errors** are failures. For a broker the resources are the request handler threads, the network threads, the disks and the network.
- **RED**, from Tom Wilkie, is for services that answer requests: the **rate** of requests, the **errors** among them, and their **duration**. A broker is such a service, for Produce and Fetch above all.

Kafka adds one group neither method names: **health**, the replication and controller state that says whether data is safe at all. This lesson reads each group in that order. The monitoring page's own list, "We do graphing and alerting on the following metrics", is where every name below comes from.

## Turn on JMX

Each lesson starts from the normal node, so restart it with remote JMX as in the first lesson, and make the lab folder:

```sh runnable
pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
i=0; while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
env LOG_DIR=/var/log/kafka KAFKA_HEAP_OPTS='-Xmx256m -Xms256m' JMX_PORT=9999 kafka-server-start.sh -daemon /etc/kafka/server.properties
i=0; until kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null 2>&1 || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
mkdir -p ~/lab/monitoring
J=service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi
```

## Health: is the data safe?

Five gauges answer it, and on a healthy cluster four of them are 0 and one is 1. Read them in one command, giving `--object-name` once per MBean:

```console runnable
$ kafka-jmx.sh --jmx-url $J --one-time true --attributes Value --report-format properties \
    --object-name kafka.server:type=ReplicaManager,name=UnderReplicatedPartitions \
    --object-name kafka.server:type=ReplicaManager,name=UnderMinIsrPartitionCount \
    --object-name kafka.controller:type=KafkaController,name=OfflinePartitionsCount \
    --object-name kafka.controller:type=KafkaController,name=ActiveControllerCount \
    --object-name kafka.log:type=LogManager,name=OfflineLogDirectoryCount 2>/dev/null
time=1794711402414
kafka.controller:type=KafkaController,name=ActiveControllerCount:Value=1
kafka.controller:type=KafkaController,name=OfflinePartitionsCount:Value=0
kafka.log:type=LogManager,name=OfflineLogDirectoryCount:Value=0
kafka.server:type=ReplicaManager,name=UnderMinIsrPartitionCount:Value=0
kafka.server:type=ReplicaManager,name=UnderReplicatedPartitions:Value=0
```

The keys come back sorted, not in the order the command named them.

| Metric | Means | Normal |
| --- | --- | --- |
| `UnderReplicatedPartitions` | partitions this broker leads whose ISR is smaller than their replica list | 0 |
| `UnderMinIsrPartitionCount` | partitions whose ISR is below `min.insync.replicas`: `acks=all` producers to them fail now | 0 |
| `OfflinePartitionsCount` | partitions with no leader at all, as this controller sees them (non-internal) | 0 |
| `ActiveControllerCount` | 1 on the node that is the active controller, 0 elsewhere | the sum over the cluster is exactly 1 |
| `OfflineLogDirectoryCount` | log directories this broker took offline after a disk error | 0 |

[[replication-and-isr]] showed what makes the first three move, with `kafka-topics.sh --describe --under-replicated-partitions` and its siblings; these gauges are the same facts for a dashboard. Two points about reading them across a cluster. `UnderReplicatedPartitions` is counted by each partition's leader, so sum it over brokers. `OfflinePartitionsCount` and `ActiveControllerCount` are controller metrics, published by every controller node. `ActiveControllerCount` is 1 only on the active one, so alert on its sum not being 1. `OfflinePartitionsCount` is different in KRaft: every controller, active or standby, counts it from its own copy of the metadata, so they all report the same number, and a sum would count each offline partition once per controller. Take the maximum. (Under ZooKeeper only the active controller counted it, which is why older guides say to read that one.) `AtMinIsrPartitionCount`, partitions exactly at the minimum, is the early warning: one more replica lost and producers fail.

## Throughput: rate, and a load to watch

The throughput meters, all under `kafka.server:type=BrokerTopicMetrics`, each per topic with `topic=NAME` or broker-wide without it:

- **`MessagesInPerSec`**: records appended, from producers.
- **`BytesInPerSec`** and **`BytesOutPerSec`**: bytes from producers and to consumers. Replication is separate: **`ReplicationBytesInPerSec`** and **`ReplicationBytesOutPerSec`**, between brokers, and **`ReassignmentBytesInPerSec`**/**`OutPerSec`** while partitions move.
- **`TotalProduceRequestsPerSec`** and **`TotalFetchRequestsPerSec`**: requests, not records. Many records per request is efficient; a request rate close to the record rate means the producers are not batching ([[producer-basics]]).

Per request type, `kafka.network:type=RequestMetrics,name=RequestsPerSec,request=Produce,version=N` counts requests by API and version, which is how you find old clients still on an old protocol version.

Now put a load on the broker and watch. Make a topic and start a producer in the background that sends 40,000 records of 500 bytes at 2,000 records a second, about 20 seconds, then read `BytesInPerSec` for that topic every 2 seconds while it runs:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic load --partitions 3
Created topic load.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic load --num-records 40000 --record-size 500 --throughput 2000 > ~/lab/monitoring/perf.txt 2>&1 &

$ timeout 13 kafka-jmx.sh --jmx-url $J --object-name kafka.server:type=BrokerTopicMetrics,name=BytesInPerSec,topic=load --wait --attributes Count,OneMinuteRate --reporting-interval 2000 --date-format HH:mm:ss 2>/dev/null
"time","kafka.server:type=BrokerTopicMetrics,name=BytesInPerSec,topic=load:Count","kafka.server:type=BrokerTopicMetrics,name=BytesInPerSec,topic=load:OneMinuteRate"
02:56:46,147141,0.0
02:56:48,2843417,0.0
02:56:50,4898167,0.0
02:56:52,6951777,1167452.4
02:56:54,9003677,1167452.4
02:56:56,11055638,1156185.6985542472
```

- **`kafka-producer-perf-test.sh`** sends `--num-records` records of `--record-size` bytes, at most `--throughput` per second. Its progress lines and summary go to `perf.txt`; `&` runs it in the background.
- **`--wait`** makes `kafka-jmx.sh` wait, up to 10 seconds, for the per-topic MBean, which appears with the topic's first record.
- **`timeout 13`** stops the reads after 13 seconds, about six of them.

Read the rate from **`Count`**: after the first step it grows by about 2.05 MB every 2 seconds, roughly 1 MB a second, which is 2,000 records of 500 bytes plus the batch and record headers. The first step is bigger, 2.7 MB, because the perf test aims at 2,000 records a second on average since it started, so it sends the records it could not send while it was still connecting in one burst at the start.

**`OneMinuteRate`** behaves differently. It is 0.0 until the meter's first tick, 5 seconds after the meter appeared, then jumps straight to the rate of those first 5 seconds: the moving average starts from its first sample, not from zero. Here that sample held the start-up burst, so the rate starts at 1,167,452 bytes a second, above the real rate of about 1,026,000, and stays the same between ticks (`02:56:52` and `02:56:54`). At the next tick it moves only 8% of the way toward the new rate, to 1,156,186. A one-minute average follows a change slowly and remembers a burst for a minute or more, which is why monitoring systems take the difference of `Count` over time instead.

Let the producer finish, and read its own view:

```console runnable
$ wait

$ tail -1 ~/lab/monitoring/perf.txt
40000 records sent, 1998.700844 records/sec (0.95 MB/sec), 11.76 ms avg latency, 760.00 ms max latency, 4 ms 50th, 9 ms 95th, 203 ms 99th, 266 ms 99.9th.
```

Its `0.95 MB/sec` is the payload alone, 2,000 records of 500 bytes, counted in units of 1,048,576 bytes; the broker's `Count` above includes the headers and is in plain bytes. The client measures latency end to end, from `send()` to the acknowledgement, so its 760 ms maximum and 203 ms 99th percentile include the wait for the first metadata and the start-up burst. The broker measures its part, next.

## Duration: request latency

Every request the broker handles is timed in parts, each a histogram under `kafka.network:type=RequestMetrics` with `request=Produce`, `FetchConsumer`, `FetchFollower` or any other API name:

| Histogram | The time a request spent | High means |
| --- | --- | --- |
| `RequestQueueTimeMs` | waiting in the request queue for a handler thread | handler threads are busy (saturation) |
| `LocalTimeMs` | being processed by the leader: appending, reading | slow disk, or large requests |
| `RemoteTimeMs` | waiting for others: followers for `acks=all`, or a fetch waiting for data | slow followers; for consumers, `fetch.max.wait.ms` and idle topics |
| `ThrottleTimeMs` | held back by a quota | a client at its quota ([[configuration-and-tuning]]) |
| `ResponseQueueTimeMs` | waiting for a network thread to take the response | network threads are busy |
| `ResponseSendTimeMs` | being sent | a slow network or client |
| `TotalTimeMs` | all of it | the RED "duration" |

The page notes that `RemoteTimeMs` is "non-zero for produce requests when ack=-1", and the fetch purgatory size "depends on fetch.wait.max.ms in the consumer": consumers that wait for data make `FetchConsumer` times long by design, so judge fetch latency against the consumers' settings, not against zero.

Read the produce times after the load, all parts at once with a pattern:

```console runnable
$ kafka-jmx.sh --jmx-url $J --object-name 'kafka.network:type=RequestMetrics,request=Produce,*' --attributes 99thPercentile --one-time true --report-format properties 2>/dev/null | grep TimeMs
kafka.network:type=RequestMetrics,name=LocalTimeMs,request=Produce:99thPercentile=1.0
kafka.network:type=RequestMetrics,name=MessageConversionsTimeMs,request=Produce:99thPercentile=0.0
kafka.network:type=RequestMetrics,name=RemoteTimeMs,request=Produce:99thPercentile=0.0
kafka.network:type=RequestMetrics,name=RequestQueueTimeMs,request=Produce:99thPercentile=0.0
kafka.network:type=RequestMetrics,name=ResponseQueueTimeMs,request=Produce:99thPercentile=0.0
kafka.network:type=RequestMetrics,name=ResponseSendTimeMs,request=Produce:99thPercentile=0.0
kafka.network:type=RequestMetrics,name=ThrottleTimeMs,request=Produce:99thPercentile=0.0
kafka.network:type=RequestMetrics,name=TotalTimeMs,request=Produce:99thPercentile=2.0
```

`--attributes 99thPercentile` keeps only histograms; `RequestsPerSec` for Produce is a meter and drops out, and `grep TimeMs` leaves out the size histograms such as `RequestBytes` and `TemporaryMemoryBytes`. One histogram the table does not list is there too: **`MessageConversionsTimeMs`**, the time the broker spent rewriting batches, for example into a topic's own `compression.type` when the producer compressed differently; nothing here needed it, so it is 0. On one node with no followers, `RemoteTimeMs` is 0 even with `acks=all`, and the only part above 0 is `LocalTimeMs`, the append. Each histogram takes its own percentiles, so the parts' 99th percentiles do not add up to the total's (1 ms against 2 ms here). Compare the total with the producer's own 203 ms 99th percentile: the broker answered nearly every request within 2 ms, so the rest of the client's time was spent before its requests reached the broker. On a real cluster under trouble, the part that grows tells you where to look.

Graph the 99th percentile, not the mean: a broker whose mean is 2 ms and whose 99th is 800 ms has a problem the mean hides. The percentiles come from a sample weighted toward the last few minutes, per broker, and percentiles from several brokers cannot be averaged into a cluster percentile; graph them per broker.

## Saturation: idle threads

A broker has two thread pools that do the work. **Network threads** (`num.network.threads`, 3 by default) read requests from sockets and write responses; **request handler threads** (`num.io.threads`, 8 by default) process them. Each pool publishes how idle it is, and the page gives the same normal value for both: "between 0 and 1, ideally > 0.3".

```console runnable
$ kafka-jmx.sh --jmx-url $J --object-name kafka.server:type=KafkaRequestHandlerPool,name=RequestHandlerAvgIdlePercent --attributes OneMinuteRate --one-time true 2>/dev/null | tail -1
1794711427315,0.9730678028743871

$ kafka-jmx.sh --jmx-url $J --object-name kafka.network:type=SocketServer,name=NetworkProcessorAvgIdlePercent --attributes Value --one-time true 2>/dev/null | tail -1
1794711428053,0.4783614868402939

$ kafka-jmx.sh --jmx-url $J --object-name kafka.network:type=RequestChannel,name=RequestQueueSize --attributes Value --one-time true 2>/dev/null | tail -1
1794711428800,0
```

- **`RequestHandlerAvgIdlePercent`** is a **meter**, not a gauge: each handler thread marks the nanoseconds it spends idle, divided by the number of threads, so its **`OneMinuteRate`** is the idle fraction over the last minute or so. `0.97` means the handlers are idle 97% of the time. In 4.4 the pool also has a meter per role, **`BrokerRequestHandlerAvgIdlePercent`** and **`ControllerRequestHandlerAvgIdlePercent`**, which a combined node like this one has both of; the one without a prefix averages over both pools.
- **`NetworkProcessorAvgIdlePercent`** is a gauge, the network threads' idle fraction. It reads only 0.48 on this idle node because the node had restarted only half a minute before this read. The gauge averages each network thread's `io-wait-ratio`, a Kafka Metrics rate, and such a rate assumes a full 30-second sample window (`metrics.sample.window.ms`) has passed: in the first 30 seconds after a start it divides the idle time by the time that has gone by plus 30 seconds. About 27 seconds after the start that is 27 / 57, close to the 0.48 here. Read it again a minute later and it is close to 1.
- **`RequestQueueSize`** is how many requests wait for a handler right now.

Below 0.3 idle, the pool is the bottleneck: requests wait in the queue (`RequestQueueTimeMs` grows) or responses wait for a network thread (`ResponseQueueTimeMs` grows). Adding threads helps only if the CPU has room; otherwise the broker needs more cores or less load. One query cannot mix a meter and gauges with `--attributes`: kafka-jmx.sh expects every named attribute on every named MBean and prints nothing if one is missing, which is why these are three commands.

Two more saturation gauges are the purgatories, where requests wait for something to happen: `kafka.server:type=DelayedOperationPurgatory,name=PurgatorySize,delayedOperation=Produce` ("non-zero if ack=-1 is used") and `delayedOperation=Fetch`. A produce purgatory that grows without bound means followers are not keeping up.

## Errors

- **`FailedProduceRequestsPerSec`** and **`FailedFetchRequestsPerSec`**, per topic, in `BrokerTopicMetrics`.
- **`kafka.network:type=RequestMetrics,name=ErrorsPerSec,request=X,error=Y`**: every error code returned, per request type. The page notes "error=NONE indicates successful responses", so this one meter gives both the error rate and the success rate.
- **`BytesRejectedPerSec`**, per topic: bytes refused because a batch was larger than the topic's `max.message.bytes`.
- **`NoKeyCompactedTopicRecordsPerSec`**, **`InvalidMagicNumberRecordsPerSec`**, **`InvalidMessageCrcRecordsPerSec`**, **`InvalidOffsetOrSequenceRecordsPerSec`**: records that failed validation, normally 0. The first is a producer writing records without keys to a compacted topic ([[compaction-and-tables]]).
- **`OfflineLogDirectoryCount`**, already in the health group, is the disk error.

## Replication, log and the rest

- **`IsrShrinksPerSec`** and **`IsrExpandsPerSec`** (`kafka.server:type=ReplicaManager`). The page: "If a broker goes down, ISR for some of the partitions will shrink. When that broker is up again, ISR will be expanded once the replicas are fully caught up. Other than that, the expected value for both ISR shrink rate and expansion rate is 0." Shrinks and expands that keep alternating with no broker down mean a follower that keeps falling behind and catching up: a slow disk, a slow network, or `replica.lag.time.max.ms` too tight. **`FailedIsrUpdatesPerSec`** should be 0.
- **`kafka.server:type=ReplicaFetcherManager,name=MaxLag,clientId=Replica`**: the most records any follower on this broker is behind its leader; the page says lag "should be proportional to the maximum batch size of a produce request".
- **`kafka.log:type=LogFlushStats,name=LogFlushRateAndTimeMs`**: explicit flushes to disk and how long they took. Kafka leaves flushing to the operating system by default, so this is near zero unless `flush.messages` or `flush.ms` are set; its time histogram is a direct look at the disk when they are.
- **`kafka.log:type=Log,name=Size,topic=T,partition=P`**, and `NumLogSegments`, `LogStartOffset`, `LogEndOffset`: per-partition size and offsets, for disk planning. `RetentionSizeInPercent` says how close a partition is to its `retention.bytes`.
- **Quotas**: `kafka.server:type=Produce`, `type=Fetch` and `type=Request`, tagged `user` and `client-id`, with `throttle-time` ("Ideally = 0") and `byte-rate` or `request-time`. A client at its quota shows here before it complains.
- **The group coordinator**: `kafka.server:type=group-coordinator-metrics` with `group-count`, `consumer-group-rebalance-rate`, `offset-commit-rate` and more, and share groups under their own names ([[share-groups]]).
- **Under the broker**: the page's last section asks for "GC time and other stats and various server stats such as CPU utilization, I/O service time, etc." The JVM publishes `java.lang:type=GarbageCollector,name=*`; disks and CPU come from the operating system, through an agent such as Prometheus's node exporter.

## KRaft: the controller and the metadata log

A KRaft cluster has its own health: the quorum of controllers and the metadata log ([[kraft-and-the-controller]]). Two sets of metrics cover it.

**The Raft layer**, on every node, in one Kafka Metrics MBean, `kafka.server:type=raft-metrics`:

```console runnable
$ kafka-jmx.sh --jmx-url $J --object-name kafka.server:type=raft-metrics --attributes current-state,current-leader,current-epoch,high-watermark,commit-latency-avg --one-time true --report-format properties 2>/dev/null
time=1794711429528
kafka.server:type=raft-metrics:commit-latency-avg=0.0
kafka.server:type=raft-metrics:current-epoch=2
kafka.server:type=raft-metrics:current-leader=1
kafka.server:type=raft-metrics:current-state=leader
kafka.server:type=raft-metrics:high-watermark=94
```

- **`current-state`**: this node's role in the quorum. In 4.4 it is one of `leader`, `follower`, `observer`, `candidate`, `prospective`, `prospective-voted`, `unattached` and `unattached-voted`; the metric's own description still gives the older list with `voted`. The lab's only controller is the `leader`; a broker-only node is an `observer`.
- **`current-leader`**: the node id of the quorum leader, the active controller; `-1` is unknown, which for more than a moment means no controller.
- **`current-epoch`**: the leader epoch of the metadata log. It rises by one each election, here once per node start: 1 when the reset node started, 2 after this lesson's restart. An epoch that climbs on a running cluster means elections, and that the quorum is unstable.
- **`high-watermark`**: the committed end of the metadata log on this node.
- **`commit-latency-avg`** and **`-max`**: how long a metadata record takes to commit, in ms; 0.0 on one voter, which has no followers to wait for. Also `election-latency-avg`/`-max`, `append-records-rate`, `fetch-records-rate`, `poll-idle-ratio-avg`, `number-of-voters` and `uncommitted-voter-change`.

**The active controller's view of the cluster**, gauges under `kafka.controller:type=KafkaController`:

```console runnable
$ kafka-jmx.sh --jmx-url $J --object-name 'kafka.controller:type=KafkaController,*' --attributes Value --one-time true --report-format properties 2>/dev/null | grep -E 'Active|Fenced|Global|Offline|MetadataError|LastAppliedRecordLagMs'
kafka.controller:type=KafkaController,name=ActiveBrokerCount:Value=1
kafka.controller:type=KafkaController,name=ActiveControllerCount:Value=1
kafka.controller:type=KafkaController,name=FencedBrokerCount:Value=0
kafka.controller:type=KafkaController,name=GlobalPartitionCount:Value=3
kafka.controller:type=KafkaController,name=GlobalTopicCount:Value=1
kafka.controller:type=KafkaController,name=LastAppliedRecordLagMs:Value=361
kafka.controller:type=KafkaController,name=MetadataErrorCount:Value=0
kafka.controller:type=KafkaController,name=NewActiveControllersCount:Value=1
kafka.controller:type=KafkaController,name=OfflinePartitionsCount:Value=0
```

`NewActiveControllersCount` is in the list because its name contains `Active`.

- **`ActiveBrokerCount`** and **`FencedBrokerCount`**: brokers that heartbeat and brokers the controller has fenced. A fenced broker is out of service: alert on `FencedBrokerCount > 0`, and on `ActiveBrokerCount` below the cluster size.
- **`GlobalTopicCount`** and **`GlobalPartitionCount`**: the cluster's size as metadata sees it; `load` and its three partitions here, since nothing has used a consumer group yet and so `__consumer_offsets` does not exist.
- **`MetadataErrorCount`**: errors while processing the metadata log; anything above 0 needs a look at the controller log.
- **`LastAppliedRecordLagMs`**: now minus the timestamp of the last metadata record this controller applied. The monitoring page says "For active Controllers the value of this lag is always zero", but this active controller shows 361. In 4.4 the active controller stamps its records with the time it writes them, and when nothing changes it writes a no-op record every `metadata.max.idle.interval.ms`, 500 ms by default, so on a healthy active controller it stays between 0 and about 500. On a standby controller it shows how far behind it is. Brokers have the same in `kafka.server:type=broker-metadata-metrics`, attribute `last-applied-record-lag-ms`, plus `metadata-load-error-count` and `metadata-apply-error-count`.
- Also under the same type: `TimedOutBrokerHeartbeatCount` (heartbeats that timed out, seen by the active controller), `NewActiveControllersCount` (controller changes this node has seen) and `PreferredReplicaImbalanceCount` (partitions not led by their preferred leader).

`kafka.server:type=MetadataLoader,name=CurrentMetadataVersion` holds the cluster's metadata version as a feature level, which [[upgrades-and-features]] changes.

## The short list

| Group | Watch | Alert when |
| --- | --- | --- |
| Health | `UnderReplicatedPartitions`, `UnderMinIsrPartitionCount`, `OfflinePartitionsCount`, `ActiveControllerCount`, `OfflineLogDirectoryCount`, `FencedBrokerCount` | any above 0 for minutes; under-min-ISR or offline at once; active controllers not exactly 1 |
| Rate | `MessagesInPerSec`, `BytesInPerSec`, `BytesOutPerSec`, request rates | a sudden drop to 0, or far above the usual |
| Errors | `FailedProduceRequestsPerSec`, `ErrorsPerSec` (not `NONE`), `BytesRejectedPerSec` | a sustained rise |
| Duration | `TotalTimeMs` 99th percentile for Produce and FetchConsumer, and its parts | above your latency target |
| Saturation | `RequestHandlerAvgIdlePercent`, `NetworkProcessorAvgIdlePercent`, `RequestQueueSize` | idle below 0.3 |
| Replication | `IsrShrinksPerSec`, `IsrExpandsPerSec`, `MaxLag` | shrinks with no broker down |
| KRaft | `current-leader`, `current-epoch`, `MetadataErrorCount`, `last-applied-record-lag-ms` | no leader; epoch climbing; errors |

Consumer lag is missing from the broker's list on purpose: the broker does not publish it. The next lesson covers where it comes from.

```mistakes
- **Graphing every MBean.** Hundreds of lines hide the five that matter; start from the health gauges and USE/RED.
- **Summing OfflinePartitionsCount over the controllers.** In KRaft every controller counts the same offline partitions from its own copy of the metadata; take the maximum.
- **Reading RequestHandlerAvgIdlePercent's Count or MeanRate.** It is a meter of idle nanoseconds; the idle fraction is its OneMinuteRate.
- **Averaging percentiles across brokers.** The average of 99th percentiles is not the cluster's 99th; graph per broker.
- **Treating a long FetchConsumer time as a problem.** Consumers wait for data on purpose, up to fetch.max.wait.ms.
- **Mixing meters and gauges, by name, in one kafka-jmx.sh call with --attributes.** It prints nothing; use one call per kind.
```

## Practice

```quiz
id: ww-use
question: Which pair applies the USE method's "saturation" to a broker?
options:
  - BytesInPerSec and BytesOutPerSec
  - text: RequestHandlerAvgIdlePercent falling, and RequestQueueSize and RequestQueueTimeMs rising
    correct: true
  - UnderReplicatedPartitions and OfflinePartitionsCount
  - The 99th percentile of TotalTimeMs alone
explain: Saturation is work waiting because a resource is full; the request queue is where it waits.
```

```quiz
id: ww-under-min-isr
question: UnderMinIsrPartitionCount is 2 on one broker. What does it mean for producers?
options:
  - Nothing until a second broker fails
  - text: Producers with acks=all to those two partitions are failing now with not-enough-replicas errors
    correct: true
  - The two partitions have no leader
  - Consumers cannot read the two partitions
explain: Below min.insync.replicas the leader refuses acks=all writes; reads still work.
```

```quiz
id: ww-active-controller
question: On a cluster of three controllers, how do you alert on the controller correctly?
options:
  - Alert if any node has ActiveControllerCount 0
  - text: Alert if the sum of ActiveControllerCount over all controllers is not exactly 1
    correct: true
  - Alert if ActiveControllerCount is above 0
  - Alert on OfflinePartitionsCount from every node
explain: Exactly one node is the active controller; zero means none, two means something is badly wrong.
```

```quiz
id: ww-remote-time
question: On a three-broker cluster, Produce TotalTimeMs at the 99th percentile jumped, and almost all of it is RemoteTimeMs. Where do you look?
options:
  - The producer's batch.size
  - text: At the followers, which acks=all produce requests are waiting for
    correct: true
  - At the request handler threads
  - At the network threads
explain: RemoteTimeMs is time spent waiting for others; for produce with acks=all, the followers.
```

```quiz
id: ww-isr-flap
question: IsrShrinksPerSec and IsrExpandsPerSec both keep showing activity, and no broker has restarted. What is likely?
options:
  - Normal operation
  - text: A follower keeps falling out of the ISR and catching up, for example on a slow disk or network
    correct: true
  - A partition reassignment finished
  - The controller moved
explain: Outside broker restarts, both rates should be zero.
```

```quiz
id: ww-epoch
question: "On a running KRaft cluster, raft-metrics current-epoch goes from 14 to 31 in an hour. What does it tell you?"
options:
  - The metadata log grew by 17 records
  - text: There were 17 elections of the metadata quorum's leader, so the controllers are unstable
    correct: true
  - 17 brokers joined
  - Nothing; the epoch rises with every record
explain: The epoch rises once per leader election; it should be flat between restarts.
```

```task
id: ww-rejected
title: Find the topic whose records are refused
goal: |
  A producer complains that some of its records never arrive, and the broker has a lot of topics. The node already runs with remote JMX on port 9999. Use the broker's `BytesRejectedPerSec` meters to find the topic that is refusing records: write its name to `~/lab/monitoring/culprit.txt` and its rejected-byte `Count` as a bare number to `~/lab/monitoring/rejected.txt`.
setup: |
  @include shared/monitoring.sh
  mkdir -p /home/learner/lab/monitoring
  rm -f /home/learner/lab/monitoring/culprit.txt /home/learner/lab/monitoring/rejected.txt
  jmx_on
  fresh_topic orders-in 3
  fresh_topic clicks-in 3
  fresh_topic invoices-raw 1
  $kbin/kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name invoices-raw --add-config max.message.bytes=200 >/dev/null 2>&1
  seq 1 50 | kcat -b localhost:9092 -P -t orders-in
  seq 1 50 | kcat -b localhost:9092 -P -t clicks-in
  seq 1 5 | kcat -b localhost:9092 -P -t invoices-raw
  printf '%01000d\n' 0 | kcat -b localhost:9092 -P -t invoices-raw >/dev/null 2>&1 || true
folder: /home/learner/lab/monitoring
hints:
  - "A pattern matches every per-topic meter at once: `--object-name 'kafka.server:type=BrokerTopicMetrics,name=BytesRejectedPerSec,*' --attributes Count --report-format properties`."
  - "The line without `topic=` is the broker-wide total; the culprit is the topic with a Count above 0."
checks:
  - name: culprit.txt names the topic
    run: cat /home/learner/lab/monitoring/culprit.txt
    expect: invoices-raw
  - name: rejected.txt holds that topic's rejected bytes, and they are more than 0
    run: |
      v=$(kafka-jmx.sh --jmx-url service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi --object-name kafka.server:type=BrokerTopicMetrics,name=BytesRejectedPerSec,topic=invoices-raw --attributes Count --one-time true 2>/dev/null | tail -1 | cut -d, -f2)
      f=$(cat /home/learner/lab/monitoring/rejected.txt 2>/dev/null)
      [ -n "$v" ] && [ "$v" = "$f" ] && [ "$v" -gt 0 ] && echo same
    expect: same
solution: |
  J=service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi
  kafka-jmx.sh --jmx-url $J --object-name 'kafka.server:type=BrokerTopicMetrics,name=BytesRejectedPerSec,*' --attributes Count --one-time true --report-format properties 2>/dev/null | grep 'topic='
  echo invoices-raw > ~/lab/monitoring/culprit.txt
  kafka-jmx.sh --jmx-url $J --object-name kafka.server:type=BrokerTopicMetrics,name=BytesRejectedPerSec,topic=invoices-raw --attributes Count --one-time true 2>/dev/null | tail -1 | cut -d, -f2 > ~/lab/monitoring/rejected.txt
```
