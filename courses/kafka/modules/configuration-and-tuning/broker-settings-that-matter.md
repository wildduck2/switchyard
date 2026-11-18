---
id: broker-settings-that-matter
title: The broker settings that matter
summary: "Most broker defaults are right, and the few that are worth changing follow a request through the broker: network threads, the request queue, I/O threads, replica fetchers, socket buffers. Change a thread count on a running node and see the pool resize in its log, see the half-to-double rule, measure what an fsync per message costs and why Kafka relies on replication instead, and set the defaults for topics nobody configured: num.partitions, default.replication.factor and log.dirs."
minutes: 40
objectives:
  - Follow a request through the acceptor, network threads, request queue and I/O threads, and name the setting and the idle metric for each stage
  - Change `num.io.threads` and `num.network.threads` on a running broker, find the resize in `server.log`, and say why each step is limited to half or double the current size
  - Explain `socket.send.buffer.bytes`, `socket.receive.buffer.bytes`, `socket.request.max.bytes`, `queued.max.requests` and `num.replica.fetchers`
  - Measure a topic with `flush.messages=1` against one without, and say why the default is to leave flushing to the OS and to replication
  - Set `num.partitions` and `default.replication.factor` in server.properties, restart, and say which topic creations use them; place data with `log.dirs`
sources:
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Topic configs: flush.messages and flush.ms"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Hardware and OS: flush management, disks and filesystems"
    url: https://kafka.apache.org/44/operations/hardware-and-os/
  - title: "Monitoring: RequestHandlerAvgIdlePercent, NetworkProcessorAvgIdlePercent, RequestQueueSize"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "KafkaRequestHandler.scala (resizeThreadPool), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/core/src/main/scala/kafka/server/KafkaRequestHandler.scala
  - title: "SocketServer.scala (network thread resize), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/core/src/main/scala/kafka/network/SocketServer.scala
  - title: "DynamicBrokerConfig.scala (thread count validation), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/core/src/main/scala/kafka/server/DynamicBrokerConfig.scala
---

## Start by not tuning

Kafka's sample `server.properties` sets about twenty lines, and most are identity and listeners. The defaults behind the rest come from years of production at many companies, and a broker with them handles more than most teams send it. The settings in this lesson are the ones worth knowing because a measurement will one day point at them: a thread pool that is never idle, a queue that is always full, a link to another data centre that never fills. Change one at a time, after a measurement says so ([[monitoring]] reads the metrics named here, [[performance-testing]] makes the load), and measure again.

## A request's path through the broker

Every request, a produce, a fetch, a metadata lookup, takes the same path:

1. An **acceptor** thread per listener accepts the TCP connection and hands it to a network thread.
2. A **network thread** (a "processor") reads the request off the socket and puts it on the shared **request queue**.
3. An **I/O thread** (a "request handler") takes it, does the work, appending to a log, reading from one, answering from metadata, and puts the response on that network thread's response queue.
4. The network thread writes the response back to the socket.

Followers add one more kind of thread: a **replica fetcher** sends fetch requests to each leader it copies from ([[replication-and-isr]]).

| Setting | Default | Mode | What it sizes | The metric that says it is short |
| --- | --- | --- | --- | --- |
| `num.network.threads` | 3 | cluster-wide | network threads, **per listener** | `NetworkProcessorAvgIdlePercent` low |
| `queued.max.requests` | 500 | read-only | the request queue; when it is full, network threads stop reading | `RequestQueueSize` near the limit |
| `num.io.threads` | 8 | cluster-wide | I/O threads, shared by all listeners | `RequestHandlerAvgIdlePercent` low |
| `num.replica.fetchers` | 1 | cluster-wide | fetcher threads per source broker | follower lag, under-replicated partitions |
| `num.recovery.threads.per.data.dir` | 2 | cluster-wide | threads per log directory that load logs at start and flush them at shutdown | slow restarts |
| `background.threads` | 10 | cluster-wide | housekeeping: retention checks, segment deletes | rarely |
| `log.cleaner.threads` | 1 | cluster-wide | the compaction threads of [[compaction-and-tables]] | cleaner falling behind |

The monitoring page gives the idle ratios as values "between 0 and 1, ideally > 0.3" ([monitoring](https://kafka.apache.org/44/operations/monitoring/)). Below that, the pool is busy most of the time and requests wait for a thread. The num.replica.fetchers description adds the cost: "Increasing this value can increase the degree of I/O parallelism in the follower and leader broker at the cost of higher CPU and memory utilization" ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)).

Read the lab node's values:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all | grep -E '^ *(background\.threads|num\.io\.threads|num\.network\.threads|num\.replica\.fetchers|queued\.max\.requests)='
  background.threads=10 sensitive=false synonyms={DEFAULT_CONFIG:background.threads=10}
  num.io.threads=8 sensitive=false synonyms={DEFAULT_CONFIG:num.io.threads=8}
  num.network.threads=3 sensitive=false synonyms={DEFAULT_CONFIG:num.network.threads=3}
  num.replica.fetchers=1 sensitive=false synonyms={DEFAULT_CONFIG:num.replica.fetchers=1}
  queued.max.requests=500 sensitive=false synonyms={DEFAULT_CONFIG:queued.max.requests=500}
```

All five come from Kafka's code: the lab's file sets none of them.

## Resizing a thread pool while it runs

The thread pools are among the settings the broker configs page lists as updatable "at cluster-default level used by all brokers". Double the I/O threads:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config num.io.threads=16
Completed updating default config for brokers in the cluster.

$ grep 'Resizing request handler' /var/log/kafka/server.log
[2026-11-15 02:54:18,115] INFO [data-plane Kafka Request Handler on Controller 1] Resizing request handler thread pool size from 8 to 16 (kafka.server.KafkaRequestHandlerPool)
[2026-11-15 02:54:18,120] INFO [data-plane Kafka Request Handler on Broker 1] Resizing request handler thread pool size from 8 to 16 (kafka.server.KafkaRequestHandlerPool)
```

- **`--entity-default`** applies it to every broker, the way thread counts should be set; a per-broker value would work, but only for trying it on one.
- **Two log lines**, because the lab's node is broker and controller in one process, and each side has its own request handler pool sized by `num.io.threads`: `on Controller 1` serves the controller's requests, `on Broker 1` the clients'. A broker-only node logs only the second. Each pool started eight more threads; no request was dropped, and clients noticed nothing.

The same works for the network threads, per listener:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config num.network.threads=6
Completed updating default config for brokers in the cluster.

$ grep 'Resizing network thread pool' /var/log/kafka/server.log
[2026-11-15 02:54:19,439] INFO Resizing network thread pool size for CONTROLLER listener from 3 to 6 (kafka.network.DataPlaneAcceptor)
[2026-11-15 02:54:19,446] INFO Resizing network thread pool size for PLAINTEXT listener from 3 to 6 (kafka.network.DataPlaneAcceptor)
```

Two lines again. `PLAINTEXT` is the broker's client listener. `CONTROLLER` is the controller's listener: the broker configs page says "each listener (except for controller listener) creates its own thread pool", which is the broker side, but a node that is also a controller serves that listener from a pool of its own, sized by the same setting. On a broker-only node, only the client listeners resize.

There is a limit on each step. The broker configs page: "Updates are restricted to the range currentSize / 2 to currentSize * 2 to ensure that config updates are handled gracefully." Ask for four times the current I/O threads:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config num.io.threads=64 2>&1 | grep -m1 -o 'InvalidRequestException: .*'
InvalidRequestException: Invalid value org.apache.kafka.common.config.ConfigException: Dynamic thread count update validation failed for num.io.threads=64, value should not be greater than double the current value 16 for configuration Invalid dynamic configuration
```

The client gets the reason, wrapped and in an odd order. The broker's generic "Invalid dynamic configuration" ends the line, and the check that failed sits after `ConfigException:`: "Dynamic thread count update validation failed for num.io.threads=64, value should not be greater than double the current value 16". Read a refused dynamic change for the words after `ConfigException:`. To go from 16 to 64, go to 32 and then 64.

Put both back. Deleting the dynamic value returns to the default, which is within half of the current size:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --delete-config num.io.threads,num.network.threads
Completed updating default config for brokers in the cluster.

$ grep -c 'Resizing' /var/log/kafka/server.log
8
```

Eight lines: each of the four changes resized two pools, the broker's and the controller's request handlers for `num.io.threads`, the `PLAINTEXT` and `CONTROLLER` listeners for `num.network.threads`. The refused 64 left no line.

## Sockets and request sizes

| Setting | Default | Mode | Meaning |
| --- | --- | --- | --- |
| `socket.send.buffer.bytes` | 102400 (100 KiB) | read-only | the broker sockets' `SO_SNDBUF`; `-1` uses the OS default |
| `socket.receive.buffer.bytes` | 102400 (100 KiB) | read-only | `SO_RCVBUF`; `-1` uses the OS default |
| `socket.request.max.bytes` | 104857600 (100 MiB) | read-only | the largest request the broker reads off a socket |
| `replica.socket.receive.buffer.bytes` | 65536 (64 KiB) | read-only | a follower's receive buffer when fetching from a leader |
| `replica.fetch.max.bytes` | 1048576 (1 MiB) | read-only | how much a follower asks for per partition per fetch |
| `message.max.bytes` | 1048588 | cluster-wide | the largest batch, the previous lesson's chain |

Socket buffers matter on links with a long round trip. TCP can have at most one buffer's worth of data in flight, so a 100 KiB buffer on a 50 ms link caps one connection at about 2 MB/s, whatever the bandwidth. The hardware page lists "max socket buffer size" as one of three OS settings worth checking, "to enable high-performance data transfer between data centers" ([hardware and OS](https://kafka.apache.org/44/operations/hardware-and-os/)). Inside a data centre the defaults are fine; for [[geo-replication]], raise the buffers on both sides, and the kernel's limits (`net.core.rmem_max`, `net.core.wmem_max`) with them, or the larger value is silently capped.

`message.max.bytes` and `replica.fetch.max.bytes` go together: a follower must be able to fetch the largest batch a leader accepts. The replica.fetch.max.bytes description says it "is not an absolute maximum": if the first batch of a fetch is larger, it is returned anyway, so a large batch does not stall replication. The producer and consumer limits still need raising for large records ([[producer-basics]]).

## Flushing: why the default is never

[[the-log-on-disk]] showed that Kafka writes to the page cache and does not call fsync after a write: `log.flush.interval.messages` is the largest 64-bit number, `log.flush.interval.ms` is unset, so it falls back to `log.flush.scheduler.interval.ms`, which is the largest 64-bit number too. The hardware page recommends exactly that: "We recommend using the default flush settings which disable application fsync entirely", because "durability in Kafka does not require syncing data to disk, as a failed node will always recover from its replicas." The cost of the alternative is easy to measure. Make one topic that forces an fsync after every message and one that does not, and send the same load to both, one run after the other:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic synced --config flush.messages=1
Created topic synced.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic unsynced
Created topic unsynced.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic unsynced --num-records 20000 --record-size 200 --throughput -1 | tail -1
20000 records sent, 29806.259314 records/sec (5.69 MB/sec), 306.86 ms avg latency, 405.00 ms max latency, 322 ms 50th, 399 ms 95th, 402 ms 99th, 405 ms 99.9th.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic synced --num-records 20000 --record-size 200 --throughput -1 | tail -1
20000 records sent, 22471.910112 records/sec (4.29 MB/sec), 329.51 ms avg latency, 515.00 ms max latency, 338 ms 50th, 489 ms 95th, 508 ms 99th, 514 ms 99.9th.
```

- **`flush.messages=1`** is the topic setting behind `log.flush.interval.messages`: fsync the partition after every append. The producer sends batches, so it is one fsync per batch rather than per record.
- **`--throughput -1`** sends as fast as the broker takes records; **`tail -1`** keeps the final summary.
- The numbers are this machine's, on a shared disk, and yours will differ. Compare the two lines with each other: `synced` sent about a quarter fewer records a second, and its average and maximum latency were higher, because each append now waits for the disk. How large the gap is depends on how fast the disk confirms a flush.

The hardware page also names the less obvious cost: an fsync "in most Linux filesystems blocks writes to the file", and forced flushing gives the kernel less freedom to order its writes. What it buys is survival of a power cut on a single machine. With replication factor 3 and `acks=all`, an acknowledged record is in the page cache of every in-sync replica, and losing it means losing all of them before any writes it out ([[delivery-guarantees]]). Keep the defaults on replicated topics; consider `flush.ms` only for a topic that runs on one broker and must survive power loss, knowing what it costs.

## Defaults for topics nobody configured

A topic created with every setting spelled out ([[topic-design]]) ignores these. A topic created by auto-creation, by Kafka Streams for its internal topics, or by an admin client that passes -1 for partitions or replicas, takes them:

| Setting | Default | Mode | Used by |
| --- | --- | --- | --- |
| `num.partitions` | 1 | read-only | auto-created topics, Streams internal topics, `createTopics` with -1 partitions, and `kafka-topics.sh --create` without `--partitions` |
| `default.replication.factor` | 1 | read-only | the same paths, for the replication factor |
| `auto.create.topics.enable` | true | read-only | whether a produce or fetch to a missing topic creates it; [[topic-design]] turns it off |
| `min.insync.replicas` | 1 | cluster-wide | every topic without its own; [[delivery-guarantees]] |

Both defaults of 1 suit a laptop, not a cluster: a topic created with them has one partition and no copy. On a production cluster of three or more brokers, `default.replication.factor=3` and `min.insync.replicas=2` make the accidental topic as safe as the planned ones. The broker configs page adds a detail for KRaft: for auto-creation, "the value from the broker configuration is used only when it is explicitly set. If it is not explicitly configured on the broker, the value from the controller configuration is used", and for the other paths "the value from the controller configuration is always used". In a cluster with separate controllers, set them on the controllers. The lab's node is both, so one file covers it.

They are read-only, so change the file and restart, the same steps as the previous lesson:

```sh runnable
sed -i '/^num\.partitions=/d' /etc/kafka/server.properties
echo 'num.partitions=3' >> /etc/kafka/server.properties
pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
i=0; while pgrep -f 'kafka\.Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i + 1)); sleep 1; done
/usr/local/lib/sandbox/start.d/kafka
```

`sed -i '/^num\.partitions=/d'` removes the existing line, so the file keeps one value for the key. Now create a topic without a partition count:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic no-count
Created topic no-count.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic no-count | head -1
Topic: no-count	TopicId: txIhOgJ0RdWcYOAo7w9X8g	PartitionCount: 3	ReplicationFactor: 1	Configs: min.insync.replicas=1
```

`PartitionCount: 3` came from the file. `ReplicationFactor: 1` is the default and the only value one broker can hold. `Configs: min.insync.replicas=1` is not an override on the topic: it is the cluster-wide value Kafka keeps while eligible leader replicas are on ([[first-steps]]), and every topic on the node lists it.

## log.dirs

`log.dirs` is a comma-separated list of directories, one per disk. The hardware page: "If you configure multiple data directories partitions will be assigned round-robin to data directories. Each partition will be entirely in one of the data directories." It recommends several drives, not shared with application logs or other activity, and either RAID or one directory per drive (JBOD). With JBOD, replication gives the redundancy RAID would, a failed disk takes only its partitions offline, and since 4.3 `cordoned.log.dirs` (per-broker, dynamic) stops new partitions landing on a directory you are about to retire. [[reassignment-and-scaling]] moves partitions between directories. The KRaft metadata log goes in `metadata.log.dir`, or the first of `log.dirs` when that is unset.

```mistakes
- **Tuning thread counts without a metric.** More threads than cores add contention, not speed; read the idle ratios first.
- **Jumping a thread pool more than double in one step.** The broker refuses it with "Dynamic thread count update validation failed"; go in steps.
- **Forgetting that num.network.threads is per listener.** Three listeners with 8 network threads each is 24 threads.
- **Setting flush.messages to be safe.** On a replicated topic it costs latency and throughput and adds little; acks=all and min.insync.replicas give the durability.
- **Raising socket buffers in Kafka only.** The kernel's net.core.rmem_max and wmem_max cap them silently.
- **Leaving default.replication.factor at 1 on a cluster.** Every auto-created and Streams internal topic is then a single copy.
- **Setting num.partitions on the brokers of a cluster with dedicated controllers.** Most creation paths read the controllers' value.
```

## Practice

```quiz
id: bs-queue
question: "`RequestHandlerAvgIdlePercent` sits at 0.05 on every broker and `RequestQueueSize` is often near 500. Which change is the first to try?"
options:
  - Raise queued.max.requests to 5000
  - text: Raise num.io.threads cluster-wide, if the brokers have idle cores and disks
    correct: true
  - Raise num.network.threads
  - Set flush.messages=1
explain: The I/O threads are busy 95% of the time and requests queue for them. A longer queue only hides the wait.
```

```quiz
id: bs-step
question: A broker runs 8 I/O threads. Which single dynamic update is accepted?
options:
  - num.io.threads=2
  - text: num.io.threads=16
    correct: true
  - num.io.threads=32
  - num.io.threads=0
explain: Each update must stay between half and double the current size, here 4 to 16.
```

```quiz
id: bs-network-per-listener
question: "A broker has three listeners, CLIENT, INTERNAL and REPLICATION, and `num.network.threads=4`. How many network threads does it run for them?"
options:
  - 4, shared by all listeners
  - text: 12, four per listener
    correct: true
  - 4 plus one acceptor
  - It depends on num.io.threads
explain: "The broker configs page: each listener (except for the controller listener) creates its own thread pool."
```

```quiz
id: bs-flush
question: Why does Kafka leave fsync to the operating system by default?
options:
  - Kafka has no way to call fsync
  - text: Durability comes from replicas, and forced fsyncs cost latency and stop the kernel from ordering writes
    correct: true
  - The page cache is written to disk on every write anyway
  - fsync is only needed for compacted topics
explain: "The hardware page: a failed node will always recover from its replicas."
```

```quiz
id: bs-defaults
question: Which topic creations use the broker's num.partitions? Choose all that apply.
options:
  - text: A topic auto-created by a producer
    correct: true
  - text: A Kafka Streams internal topic
    correct: true
  - "`kafka-topics.sh --create --partitions 6`"
  - text: "`kafka-topics.sh --create` without `--partitions`"
    correct: true
explain: An explicit partition count always wins; the default fills in when none is given.
```

```task
id: bs-threads-live
title: Grow two thread pools without a restart
goal: |
  Load tests show busy I/O threads and lagging followers. Without restarting the node, set `num.io.threads` to 12 and `num.replica.fetchers` to 2 for every broker in the cluster.
setup: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --delete-config num.io.threads,num.replica.fetchers >/dev/null 2>&1 || true
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --alter --delete-config num.io.threads,num.replica.fetchers >/dev/null 2>&1 || true
hints:
  - "Every broker means `--entity-type brokers --entity-default`."
  - "Both fit in one command: `--add-config num.io.threads=12,num.replica.fetchers=2`."
checks:
  - name: num.io.threads is 12 for the cluster
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --describe 2>/dev/null | grep -o 'DYNAMIC_DEFAULT_BROKER_CONFIG:num\.io\.threads=[0-9]*'
    expect: "DYNAMIC_DEFAULT_BROKER_CONFIG:num.io.threads=12"
  - name: num.replica.fetchers is 2 for the cluster
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --describe 2>/dev/null | grep -o 'DYNAMIC_DEFAULT_BROKER_CONFIG:num\.replica\.fetchers=[0-9]*'
    expect: "DYNAMIC_DEFAULT_BROKER_CONFIG:num.replica.fetchers=2"
  - name: the broker resized its request handler pool to 12
    run: grep -q 'Resizing request handler thread pool size from [0-9]* to 12' /var/log/kafka/server.log && echo resized
    expect: resized
    within: 20
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config num.io.threads=12,num.replica.fetchers=2
```

```task
id: bs-three-partitions
title: Three partitions when nobody says
goal: |
  Make the node give 3 partitions to any topic created without a partition count. The setting is read-only, so it goes in `/etc/kafka/server.properties` and needs a restart. Then create the topic `defaults-probe` without `--partitions`.
setup: |
  @include shared/setprop.sh
  if [ "$(grep '^num\.partitions=' /etc/kafka/server.properties | tail -1)" != "num.partitions=1" ]; then
    setprop num.partitions 1
    @include shared/restart.sh
  fi
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic defaults-probe >/dev/null 2>&1 || true
  i=0
  while kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -qx defaults-probe && [ $i -lt 30 ]; do i=$((i + 1)); sleep 1; done
hints:
  - "Remove the old line with `sed -i '/^num\\.partitions=/d' /etc/kafka/server.properties`, then append `num.partitions=3`."
  - "Restart: `pkill -f 'kafka\\.Kafka /etc/kafka/server.properties'`, wait until `pgrep` with the same pattern finds nothing, then `/usr/local/lib/sandbox/start.d/kafka`."
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic defaults-probe`"
checks:
  - name: the running broker reads num.partitions=3 from its file
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all 2>/dev/null | grep -E '^ *num\.partitions=' | grep -o 'STATIC_BROKER_CONFIG:num\.partitions=[0-9]*'
    expect: "STATIC_BROKER_CONFIG:num.partitions=3"
  - name: defaults-probe has 3 partitions
    run: "kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic defaults-probe 2>/dev/null | head -1 | grep -o 'PartitionCount: [0-9]*'"
    expect: "PartitionCount: 3"
solution: |
  sed -i '/^num\.partitions=/d' /etc/kafka/server.properties
  echo 'num.partitions=3' >> /etc/kafka/server.properties
  pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
  i=0; while pgrep -f 'kafka\.Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i + 1)); sleep 1; done
  /usr/local/lib/sandbox/start.d/kafka
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic defaults-probe
```
