---
id: kinesis-and-event-hubs
title: Kinesis and Event Hubs, the cloud logs
summary: "Amazon Kinesis Data Streams and Azure Event Hubs are partitioned logs, like Kafka. Kinesis calls a partition a shard and gives each one fixed limits; its readers keep their checkpoints in DynamoDB. Event Hubs calls a topic an event hub, sells capacity in units per tier, and speaks the Kafka protocol on its Standard tier and up, with gaps. This lesson maps both onto Kafka, emulates a shard's limits with client quotas, replays like a shard iterator, and checks the one compression codec Event Hubs takes."
minutes: 45
objectives:
  - Map Kinesis streams, shards, partition keys, sequence numbers and shard iterators onto Kafka topics, partitions, keys, offsets and offset resets
  - Quote a shard's write and read limits in provisioned mode, and what on-demand mode changes, region by region
  - Emulate one shard's limits with producer_byte_rate and consumer_byte_rate, and say how throttling differs
  - Tell shared-throughput consumers from enhanced fan-out, and KCL leases in DynamoDB from consumer groups
  - Map Event Hubs namespaces, event hubs, partitions, consumer groups and tiers onto Kafka, and list what its Kafka endpoint does not do
  - Choose a producer's compression codec and read the codec that reached the log with kafka-dump-log.sh
sources:
  - title: "Kinesis Data Streams quotas and limits"
    url: https://docs.aws.amazon.com/streams/latest/dev/service-sizes-and-limits.html
  - title: "Kinesis Data Streams terminology and concepts"
    url: https://docs.aws.amazon.com/streams/latest/dev/key-concepts.html
  - title: "Develop enhanced fan-out consumers with dedicated throughput"
    url: https://docs.aws.amazon.com/streams/latest/dev/enhanced-consumers.html
  - title: "Change the data retention period"
    url: https://docs.aws.amazon.com/streams/latest/dev/kinesis-extended-retention.html
  - title: "DynamoDB metadata tables and load balancing in KCL"
    url: https://docs.aws.amazon.com/streams/latest/dev/kcl-dynamoDB.html
  - title: "Handle duplicate records"
    url: https://docs.aws.amazon.com/streams/latest/dev/kinesis-record-processor-duplicates.html
  - title: "GetShardIterator (Kinesis API reference)"
    url: https://docs.aws.amazon.com/kinesis/latest/APIReference/API_GetShardIterator.html
  - title: "Azure Event Hubs quotas and limits"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-quotas
  - title: "Event Hubs features and terminology"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-features
  - title: "Apache Kafka protocol support in Azure Event Hubs"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/azure-event-hubs-apache-kafka-overview
  - title: "Frequently asked questions: Event Hubs for Apache Kafka"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/apache-kafka-frequently-asked-questions
  - title: "Troubleshoot issues with Event Hubs for Apache Kafka"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/apache-kafka-troubleshooting-guide
  - title: "Kafka design: quotas"
    url: https://kafka.apache.org/44/design/design/#quotas
  - title: "Broker configs (quota.window.num, quota.window.size.seconds)"
    url: https://kafka.apache.org/44/configuration/broker-configs/
resources:
  - title: "Kinesis Data Streams pricing"
    url: https://aws.amazon.com/kinesis/data-streams/pricing/
    kind: reference
    note: Shard hours, extended retention and enhanced fan-out are each billed; read it before sizing a stream.
---

## A Kinesis stream is a topic of shards

The Kinesis concepts page defines the parts ([concepts](https://docs.aws.amazon.com/streams/latest/dev/key-concepts.html)):

- **Data stream**: "a set of shards. Each shard has a sequence of data records."
- **Shard**: "a uniquely identified sequence of data records in a stream", each "a fixed unit of capacity".
- **Data record**: "a sequence number, a partition key, and a data blob, which is an immutable sequence of bytes." Kinesis "does not inspect, interpret, or change the data in the blob".
- **Partition key**: Unicode strings up to 256 characters. "An MD5 hash function is used to map partition keys to 128-bit integer values and to map associated data records to shards using the hash key ranges of the shards."
- **Sequence number**: "unique per partition-key within its shard", assigned by Kinesis on write. They "generally increase over time" but "cannot be used as indexes to sets of data".

Every part has a Kafka counterpart, with one real difference in each pair:

| Kinesis | Kafka | The difference |
| --- | --- | --- |
| data stream | topic | none worth naming |
| shard | partition | a shard has fixed limits (below); a partition has whatever its broker can give |
| partition key, MD5 into hash key ranges | key, murmur2 modulo the partition count (Java client) | Kinesis assigns each shard a range of the hash space, so a split divides a range; Kafka's modulo moves keys when you add partitions |
| sequence number | offset | an offset is dense (0, 1, 2 ...) and can be used as an index; a sequence number cannot |
| retention period, 24 h to 8760 h | `retention.ms`, 7 days by default, `-1` for none | Kinesis charges more above 24 hours |
| application (KCL) | consumer group | the KCL keeps its state in DynamoDB, Kafka in the broker |

Ordering is the same in both: within one shard or partition, for the records of one key in the order they were written.

**Resharding** is where the hash ranges matter. A Kinesis shard is split or merged, and the old shard becomes a **parent** of the new ones. The KCL lease table has a `parentShardId` field that "Makes sure that the parent shard is fully processed before processing starts on the child shards, maintaining the correct record processing order" ([KCL and DynamoDB](https://docs.aws.amazon.com/streams/latest/dev/kcl-dynamoDB.html)). Kafka has no such lineage. Adding partitions to a topic changes `hash(key) % partitions` for most keys, and a key's new records can be read before its old ones in the old partition, which is why [[topic-design]] says to choose the count up front.

## A shard's limits

In **provisioned mode** you pick the number of shards, and "Each shard can support up to 1 MB/sec or 1,000 records/sec write throughput or up to 2 MB/sec or 2,000 records/sec read throughput" ([quotas](https://docs.aws.amazon.com/streams/latest/dev/service-sizes-and-limits.html)). Reads are also counted in calls: "Each shard can support up to five read transactions per second", each `GetRecords` returning at most 10,000 records and 10 MB, and "If a call to GetRecords returns 10 MB, subsequent calls made within the next 5 seconds throw an exception."

In **on-demand mode** Kinesis manages the shards. A new on-demand stream has 4 MB/s of write and 8 MB/s of read throughput, and it scales "up to 10 GB/s of write and 20 GB/s read throughput" in US East (N. Virginia), US West (Oregon) and Europe (Ireland), but "up to 200 MB/s of write and 400 MB/s read throughput" in other Regions unless support raises it. The default account limit for provisioned shards varies the same way: 20,000 in those three Regions, "1,000 or 6,000 shards per AWS account" elsewhere.

The largest record is not stated the same way on every page. The quotas page says "The maximum size of the data payload of a record before base64-encoding is up to 10 MiB", with records of 1 to 10 MiB handled "using burst capacity"; the concepts page still says "A data blob can be up to 1 MB". Read the quotas page for your Region before you rely on records above 1 MB, and note that the write limit per shard is 1 MB a second either way.

### One shard on the node

Kafka has no shards, but it has a way to cap a client at a fixed rate: a client-id quota ([[configuration-and-tuning]]). Give the client-id `shard-writer` one shard's write rate, 1 MiB a second, and `shard-reader` one shard's read rate, 2 MiB a second:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name shard-writer --alter --add-config producer_byte_rate=1048576
Completed updating config for client shard-writer.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name shard-reader --alter --add-config consumer_byte_rate=2097152
Completed updating config for client shard-reader.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --describe
Quota configs for client-id 'shard-reader' are consumer_byte_rate=2097152.0
Quota configs for client-id 'shard-writer' are producer_byte_rate=1048576.0
```

- **`--entity-type clients --entity-name shard-writer`**: the quota applies to every connection whose `client.id` is `shard-writer`.
- **`producer_byte_rate`**, **`consumer_byte_rate`**: bytes a second, per broker; the describe prints them as doubles.

Write 3 MB as `shard-writer`:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic clicks --partitions 1
Created topic clicks.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic clicks --num-records 3000 --record-size 1000 --throughput -1 --command-property client.id=shard-writer --print-metrics | grep -E 'records sent,.*50th|^producer-metrics:produce-throttle-time-max:'
3000 records sent, 5681.818182 records/sec (5.42 MB/sec), 212.78 ms avg latency, 334.00 ms max latency, 204 ms 50th, 294 ms 95th, 298 ms 99th, 300 ms 99.9th.
producer-metrics:produce-throttle-time-max:{client-id=shard-writer}                 : 0.000
```

- **`--command-property client.id=shard-writer`**: the perf test's producer takes the quota's client-id; the metric line's `{client-id=shard-writer}` shows it did.
- **`3.27 MB/sec`**: the rate the run reached, in the tool's MB of 1024 × 1024 bytes. That is more than three times the 1 MiB a second of the quota.
- **`produce-throttle-time-max ... : 0.000`**: the longest throttle the broker asked for, in milliseconds. None: the broker never held this producer back.

The quota was set and the client-id matched, yet nothing was throttled. The reason is how Kafka measures a rate. The broker keeps `quota.window.num` samples (11 by default) of `quota.window.size.seconds` (1 second) each, and while fewer than that have passed it still divides by about ten seconds. The run sent 3 MB in under a second, which the broker counted as roughly 0.3 MB a second, under the quota. A producer that kept writing for longer than the window would be slowed to about 1 MiB a second, and `produce-throttle-time-max` would then be above 0.

Kinesis states its shard limits per second, and this burst, about 3,430 records and 3.27 MB a second, is over both of a shard's write limits. The two limits differ in other ways too, and the differences matter when you port an application:

| | Kinesis shard | Kafka client-id quota |
| --- | --- | --- |
| What it caps | one shard, whoever writes to it | one client-id, on each broker, across all its partitions |
| How it is measured | stated per second | an average over about 11 one-second samples, so a short burst passes |
| Over the limit | the call fails; `ProvisionedThroughputExceededException` means "The request rate for the stream is too high, or the requested data is too large for the available throughput" ([GetShardIterator](https://docs.aws.amazon.com/kinesis/latest/APIReference/API_GetShardIterator.html)), and the client retries | the broker delays the response and mutes the connection; nothing fails ([Kafka design: quotas](https://kafka.apache.org/44/design/design/#quotas)) |
| Records a second | 1,000 a shard for writes | no record-rate quota; `request_percentage` caps request handling time instead |
| Raising it | add shards (provisioned) or let on-demand scale | change one config |

A Kinesis producer needs retry code for throttling; a Kafka producer sees only higher latency.

## Shared throughput and enhanced fan-out

All the readers of one shard **share** its 2 MB a second: "If there are multiple consumers reading from the same shard, they all share this throughput." The docs give the cost in latency: "An average of around 200 ms if you have one consumer reading from the stream. This average goes up to around 1000 ms if you have five consumers" ([enhanced fan-out](https://docs.aws.amazon.com/streams/latest/dev/enhanced-consumers.html)).

**Enhanced fan-out** gives each registered consumer its own pipe: "Each consumer registered to use enhanced fan-out receives its own read throughput per shard, up to 2 MB/sec, independently of other consumers." Kinesis pushes records over HTTP/2 (`SubscribeToShard`), "Typically an average of 70 ms whether you have one consumer or five consumers", for an extra charge per consumer-shard hour and per GB. You can register up to 20 such consumers per stream, or up to 50 in On-demand Advantage mode in the Regions the page lists.

In Kafka, the counterpart is how you hand out client-ids. A quota is shared by everything in its group: "All connections of a quota group share the quota configured for the group." Applications that use the same `client.id` share one budget, like shared-throughput consumers; an application with a client-id of its own gets a budget of its own, like an enhanced fan-out consumer. With no quotas at all, every group reads at whatever the broker can serve, and adding a reader costs only broker resources, not a registration.

## Shard iterators and resets

A Kinesis reader starts with a **shard iterator**, and its type says where ([GetShardIterator](https://docs.aws.amazon.com/kinesis/latest/APIReference/API_GetShardIterator.html)). Each has a Kafka reset that does the same:

| Shard iterator type | The API reference says | Kafka |
| --- | --- | --- |
| `TRIM_HORIZON` | "the oldest data record in the shard" | `--to-earliest` |
| `LATEST` | "just after the most recent record in the shard" | `--to-latest` |
| `AT_SEQUENCE_NUMBER` | "from the position denoted by a specific sequence number" | `--to-offset N` |
| `AFTER_SEQUENCE_NUMBER` | "right after the position denoted by a specific sequence number" | `--to-offset N+1` |
| `AT_TIMESTAMP` | "If a record with this exact time stamp does not exist, the iterator returned is for the next (later) record" | `--to-datetime`, the first record at or after the time |

An iterator "expires 5 minutes after it is returned"; a Kafka group's committed offset lasts as long as the group's offsets are retained. The next lesson but one uses `--to-datetime` to emulate a Pub/Sub seek.

## Retention

"A Kinesis data stream stores records from 24 hours by default, up to 8760 hours (365 days)", and "Additional charges apply for streams with a retention period set above 24 hours" ([retention](https://docs.aws.amazon.com/streams/latest/dev/kinesis-extended-retention.html)). The page warns about shortening it: Kinesis "almost immediately makes records older than the new retention period inaccessible upon decreasing the retention period."

Kafka's `retention.ms` does the same job with a different default, 7 days. To give `clicks` the Kinesis default and then the Kinesis maximum:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name clicks --alter --add-config retention.ms=86400000
Completed updating config for topic clicks.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name clicks --alter --add-config retention.ms=31536000000
Completed updating config for topic clicks.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name clicks --describe
Dynamic configs for topic clicks are:
  retention.ms=31536000000 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:retention.ms=31536000000}
```

- **`86400000`**: 24 × 3600 × 1000 milliseconds, one day.
- **`31536000000`**: 365 days. Kafka has no upper bound below `-1`, which keeps records with no time limit, and tiered storage ([[retention-and-tiered-storage]]) moves old segments off the broker's disk.

Shortening `retention.ms` in Kafka has the same sharp edge as in Kinesis: the next retention check deletes every segment that is now too old.

## KCL leases and consumer groups

The Kinesis Client Library (KCL) is how most Kinesis applications share shards among workers. KCL 3.x "creates three DynamoDB tables by default": a **lease table**, a **worker metrics** table and a **coordinator state** table (from KCL 3.5 they can be one table). Each row of the lease table "represents a shard that is being processed by the schedulers of your consumer application" ([KCL and DynamoDB](https://docs.aws.amazon.com/streams/latest/dev/kcl-dynamoDB.html)). Its fields line up with what Kafka's group coordinator keeps:

| Lease table field | The KCL page says | Kafka |
| --- | --- | --- |
| `leaseKey` | "the shard ID" | the topic-partition |
| `checkpoint` | "The most recent checkpoint sequence number for the shard" | the committed offset, `CURRENT-OFFSET` |
| `leaseOwner` | "The current worker that is holding this lease" | the member the partition is assigned to, `CONSUMER-ID` |
| `leaseCounter` | increases "if the lease ownership is transferred to another worker" | the group's generation, or member epoch with KIP-848 |
| `parentShardId` | parent fully processed before its children | no counterpart |

KCL 3.x balances leases by the workers' **CPU use**, reassigning leases "to lower the load on highly used workers"; Kafka's assignors balance partitions by count. See the Kafka side: start a consumer in the background and describe the group's members while it runs:

```console runnable
$ printf 'c-1:x\nc-2:y\nc-3:z\n' | kcat -b localhost:9092 -P -t clicks -K:

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic clicks --group dashboard --timeout-ms 20000 > /dev/null 2>&1 &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group dashboard --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group dashboard --members 2>/dev/null

GROUP           CONSUMER-ID                                           HOST            CLIENT-ID        #PARTITIONS     
dashboard       console-consumer-9f74ce98-c1af-4181-a605-87c26764d78c /127.0.0.1      console-consumer 1               

$ wait
```

- **`&`** runs the consumer in the background for up to 20 seconds; the loop waits, at most 60 tries, until the group is `Stable` with 1 member.
- **`--members`**: one row per member: its id (the lease owner), host, client-id and how many partitions it holds (its leases). Here one console consumer holds the one partition of `clicks`.
- **`wait`** returns when the consumer's timeout ends it.

The practical difference: a KCL application needs DynamoDB, IAM rights to create and write its tables, and their bill ("KCL consumer application does not automatically remove these three DynamoDB metadata tables"); a Kafka group needs nothing outside the cluster.

## Duplicates

Kinesis is at-least-once in both directions. Its docs name "two primary reasons why records may be delivered more than one time to your Amazon Kinesis Data Streams application: producer retries and consumer retries" ([duplicates](https://docs.aws.amazon.com/streams/latest/dev/kinesis-record-processor-duplicates.html)). A retried `PutRecord` gives two records with "unique sequence numbers", so "Applications that need strict guarantees should embed a primary key within the record to remove duplicates later". A worker that restarts begins "from the last checkpoint" and processes some records again.

Kafka removes the first kind for you: the idempotent producer, on by default, drops a retried batch the broker already has ([[delivery-guarantees]]). The second kind is the same in both: a consumer that crashes between processing and committing processes again, so consumers should be idempotent ([[consumer-patterns]]).

## Azure Event Hubs

Event Hubs maps onto Kafka almost word for word. Its Kafka page gives the table itself ([Kafka protocol support](https://learn.microsoft.com/en-us/azure/event-hubs/azure-event-hubs-apache-kafka-overview)):

| Apache Kafka | Event Hubs |
| --- | --- |
| Cluster | Namespace |
| Topic | An event hub |
| Partition | Partition |
| Consumer group | Consumer group |
| Offset | Offset |

Events keep their order within a partition, and "If you don't specify a partition key when publishing an event, a round-robin assignment is used" ([features](https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-features)). Consumers pull. "The number of partitions equals the maximum number of parallel consumers per consumer group", as in Kafka; AMQP readers may also attach up to 5 non-epoch receivers to one partition, each seeing the same events.

Capacity is bought per namespace in units, and the limits depend on the tier ([quotas](https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-quotas)):

| Limit | Basic | Standard | Premium | Dedicated |
| --- | --- | --- | --- | --- |
| Largest publication | 256 KB | 1 MB | 1 MB | 20 MB |
| Consumer groups per event hub | 1 | 20 | 100 | 1,000 |
| Longest retention | 1 day | 7 days | 90 days | 90 days |
| Partitions per event hub | 32 | 32 | 100 (200 per PU in the namespace) | 1,024 (2,000 per CU) |
| Throughput per unit | in: 1 MB/s or 1,000 events/s; out: 2 MB/s or 4,096 events/s | the same | "No limits per PU" | "No limits per CU" |
| Kafka endpoint | no | yes | yes | yes |

Retention is "time-based", with a default of 1 hour on Standard, Premium and Dedicated; "Events can't be explicitly deleted"; Capture archives events to Blob Storage or Data Lake in Avro. Log compaction exists too, with a compacted event hub of up to 1 GB a partition on Standard. On Basic and Standard the partition count is fixed at creation; Premium and Dedicated can increase it, never decrease it, and the page warns that "The distribution of streams across partitions will change", the same key movement as adding Kafka partitions.

### The Kafka endpoint, and its gaps

"Azure Event Hubs provides an Apache Kafka endpoint on an event hub, which enables users to connect to the event hub using the Kafka protocol", "supported only in the standard, premium, and dedicated tiers", for clients of "Apache Kafka version 1.0 and later". It is not Kafka: "Azure Event Hubs is a cloud-native multi-tier broker with support for multiple protocols that is developed and maintained by Microsoft and doesn't use any Apache Kafka code" ([Kafka FAQ](https://learn.microsoft.com/en-us/azure/event-hubs/apache-kafka-frequently-asked-questions)). A client changes only its configuration, and TLS is required. With a shared access signature, the docs' example looks like this, a template with names to fill in, not a command for the lab:

```properties
bootstrap.servers=NAMESPACENAME.servicebus.windows.net:9093
security.protocol=SASL_SSL
sasl.mechanism=PLAIN
sasl.jaas.config=org.apache.kafka.common.security.plain.PlainLoginModule required username="$ConnectionString" password="{YOUR.EVENTHUBS.CONNECTION.STRING}";
```

- **Port 9093** on the namespace's host name, one endpoint for every partition.
- **`username="$ConnectionString"`** is literal; the password is the namespace's connection string. Microsoft Entra ID with `OAUTHBEARER` is the other option, which the docs say gives "superior security and ease of use over SAS".

What a Kafka application finds different, from Microsoft's pages:

- **Compression**: "Kafka compression for Event Hubs is currently supported only in Premium and Dedicated tiers", and "Azure Event Hubs currently supports gzip compression." Any other codec fails with a message-format error such as `The message format version on the broker does not support the request.` ([troubleshooting](https://learn.microsoft.com/en-us/azure/event-hubs/apache-kafka-troubleshooting-guide)).
- **Kafka Streams and transactions**: each "is currently in public preview in Premium and Dedicated tier".
- **Consumer groups span the namespace**: using one group name for several applications on several topics means "all applications and their Kafka clients are rebalanced whenever only a single application needs rebalancing". Kafka groups are auto-created, and are separate from the Event Hubs consumer groups AMQP readers use.
- **Limits Kafka does not have**: `group.id` up to 256 characters, `offset.metadata.max.bytes` up to 1,024 bytes, and "Offset commits are throttled to 2 calls/second per partition".
- **Throttling** looks like a Kafka quota: produce and fetch responses are delayed and carry `throttle_time_ms`. If a produce's delay exceeds `request.timeout.ms`, Event Hubs returns a Policy Violation error.
- **Idempotent producers** are supported.

No broker settings, no `kafka-configs.sh --entity-type brokers`, no ACLs on the Kafka side (access is by Entra ID roles or SAS): there are no brokers to configure.

### The one codec, on the node

A producer moving to an Event Hubs Premium namespace must send gzip or nothing. Check what a client really sends by reading the batches on disk. Ask the console producer for gzip on one topic and lz4 on another, three records each, first with a producer setting and then with the tool's own option:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic gz --partitions 1
Created topic gz.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic lz --partitions 1
Created topic lz.

$ printf 'reading-1\nreading-2\nreading-3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic gz --command-property compression.type=gzip

$ printf 'reading-1\nreading-2\nreading-3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic lz --command-property compression.type=lz4

$ kafka-dump-log.sh --files /var/lib/kafka/data/gz-0/00000000000000000000.log | grep -o 'compresscodec: [a-z0-9]*' | sort -u
compresscodec: none

$ kafka-dump-log.sh --files /var/lib/kafka/data/lz-0/00000000000000000000.log | grep -o 'compresscodec: [a-z0-9]*' | sort -u
compresscodec: none

$ printf 'reading-1\nreading-2\nreading-3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic gz --compression-codec gzip

$ printf 'reading-1\nreading-2\nreading-3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic lz --compression-codec lz4
WARNING: A restricted method in java.lang.System has been called
WARNING: java.lang.System::loadLibrary has been called by net.jpountz.util.Native in an unnamed module (file:/opt/kafka_2.13-4.4.0/libs/lz4-java-1.11.2.jar)
WARNING: Use --enable-native-access=ALL-UNNAMED to avoid a warning for callers in this module
WARNING: Restricted methods will be blocked in a future release unless native access is enabled

$ kafka-dump-log.sh --files /var/lib/kafka/data/gz-0/00000000000000000000.log | grep -o 'compresscodec: [a-z0-9]*' | sort -u
compresscodec: gzip
compresscodec: none

$ kafka-dump-log.sh --files /var/lib/kafka/data/lz-0/00000000000000000000.log | grep -o 'compresscodec: [a-z0-9]*' | sort -u
compresscodec: lz4
compresscodec: none
```

- **`printf ... | kafka-console-producer.sh`**: with its input from a pipe the console producer prints no `>` prompts, so it prints nothing at all, apart from the JVM's warnings on the second lz4 run (below).
- **`--command-property compression.type=gzip`**: a producer setting passed to the console producer, or so it seems.
- **`kafka-dump-log.sh --files ...`**: reads the segment and prints one line per batch, with `compresscodec:` among its fields ([[the-log-on-disk]]).
- **`grep -o ... | sort -u`**: keeps only the codec, once. `[a-z0-9]*` takes the digit too, so `lz4` is not cut to `lz`.

The first two dumps say `none`: no batch was compressed. The console producer has its own `--compression-codec` option, and it sets `compression.type` from that option after it has read `--command-property`, which overwrites what you passed. Without `--compression-codec` it sets `none`. So neither gzip nor lz4 reached the producer, and only reading the log showed it.

The second pair asks with `--compression-codec`, and now each segment holds both kinds: the first run's uncompressed records and the second run's compressed ones. `gz` shows `gzip` and `lz` shows `lz4`. The four `WARNING` lines come from the JVM, not from Kafka: the lz4 library loads its native code with `System.loadLibrary` the first time it compresses, and recent JDKs warn about that kind of native access. They are harmless, and the first lz4 run printed none because it never compressed anything. So with the console producer, pick the codec with `--compression-codec gzip` (or `lz4`); kcat takes `-z gzip`; a Java or librdkafka client takes `compression.type` as usual.


Kafka itself takes any codec and, with the topic's default `compression.type=producer`, stores each batch as the producer sent it: uncompressed from the first runs, gzip and lz4 from the second. A producer that really sends lz4 is the one an Event Hubs namespace would refuse.

```mistakes
- **Sizing Kinesis by data only.** A shard also caps records (1,000 a second for writes) and read calls (5 a second); small records hit the record limit first.
- **Porting a Kafka producer to Kinesis without retry code.** Kinesis refuses over-limit calls; Kafka only slows them.
- **Adding readers to a Kinesis stream and expecting the same latency.** Shared-throughput consumers split 2 MB a second per shard; register enhanced fan-out consumers, at extra cost.
- **Shortening retention in a hurry.** In Kinesis and in Kafka, older records go almost at once.
- **Reusing one Kafka group name across applications on Event Hubs.** Groups span the namespace; one application's rebalance stops them all.
- **Leaving lz4, snappy or zstd on a producer bound for Event Hubs.** Only gzip, and only on Premium and Dedicated.
- **Setting compression.type on the console producer.** It overwrites the setting with its own `--compression-codec`, `none` by default; read the codec back with kafka-dump-log.sh.
- **Testing a Kafka quota with a short burst.** The broker averages over about 11 seconds, so a burst of a few seconds can pass unthrottled; measure over a longer run.
```

## Practice

```quiz
id: kh-shard
question: In provisioned mode, what can one Kinesis shard take in writes?
options:
  - 10 MB a second
  - text: Up to 1 MB a second or 1,000 records a second
    correct: true
  - 2 MB a second or 2,000 records a second
  - Whatever its broker can handle
explain: 2 MB or 2,000 records a second is the read side, shared by every shared-throughput consumer.
```

```quiz
id: kh-throttle
question: A producer goes over its limit. What does each system do?
options:
  - Both drop the records
  - text: Kinesis fails the call with ProvisionedThroughputExceededException and the client retries; Kafka delays the response and mutes the connection, and nothing fails
    correct: true
  - Kafka fails the call; Kinesis delays it
  - Both delay the response
explain: Kafka's broker computes a delay and returns it with the response; the client waits.
```

```quiz
id: kh-efo
question: Which Kafka setup behaves most like five enhanced fan-out consumers on a stream with fetch quotas?
options:
  - Five consumers in one consumer group
  - Five consumer groups sharing one client.id
  - text: Five consumer groups, each with a client.id of its own and its own consumer_byte_rate
    correct: true
  - One consumer with five threads
explain: Connections with the same client-id share one quota, like shared-throughput consumers sharing a shard's 2 MB a second.
```

```quiz
id: kh-kcl
question: Which field of the KCL lease table has no counterpart in a Kafka consumer group?
options:
  - checkpoint
  - leaseOwner
  - text: parentShardId
    correct: true
  - leaseKey
explain: Kafka has no shard lineage; added partitions start empty and keys move to them.
```

```quiz
id: kh-eh-kafka
question: A team moves a Kafka application to an Event Hubs Standard namespace. Which of these must they change?
options:
  - text: A producer with compression.type=lz4
    correct: true
  - text: A Kafka Streams application with exactly-once
    correct: true
  - The bootstrap.servers setting only, nothing else ever
  - An idempotent producer
explain: Compression and Kafka Streams and transactions need Premium or Dedicated (Streams and transactions are in preview there); idempotent producers are supported.
```

```task
id: kh-one-shard
title: One shard's limits
goal: |
  Emulate one provisioned Kinesis shard for the client-id `shard-0`: a produce quota of 1 MiB a second (1048576 bytes) and a fetch quota of 2 MiB a second (2097152 bytes). Then create the topic `stream-0` with 1 partition and Kinesis's default retention, 24 hours, as `retention.ms`.
setup: |
  @include shared/cloud.sh
  drop_client_quota shard-0
  drop_topic stream-0
hints:
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name shard-0 --alter --add-config producer_byte_rate=1048576,consumer_byte_rate=2097152`"
  - "24 hours is 86400000 ms: `kafka-topics.sh ... --create --topic stream-0 --partitions 1 --config retention.ms=86400000`"
checks:
  - name: shard-0 has a produce quota of 1 MiB a second
    run: |
      kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name shard-0 --describe | grep -o 'producer_byte_rate=[0-9.]*'
    expect: producer_byte_rate=1048576.0
  - name: shard-0 has a fetch quota of 2 MiB a second
    run: |
      kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name shard-0 --describe | grep -o 'consumer_byte_rate=[0-9.]*'
    expect: consumer_byte_rate=2097152.0
  - name: stream-0 has 1 partition
    run: |
      kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic stream-0 2>/dev/null | grep -c '^stream-0:'
    expect: "1"
  - name: stream-0 keeps records for 24 hours
    run: |
      kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name stream-0 --describe | grep -o 'retention.ms=[0-9]*' | head -n 1
    expect: retention.ms=86400000
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name shard-0 --alter --add-config producer_byte_rate=1048576,consumer_byte_rate=2097152
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic stream-0 --partitions 1 --config retention.ms=86400000
```

```task
id: kh-gzip
title: Ready for the Event Hubs endpoint
goal: |
  Create the topic `telemetry` with 1 partition and send it the four lines `t1`, `t2`, `t3` and `t4` with a producer that compresses with the only codec the Event Hubs Kafka endpoint accepts. Every batch in the partition's first segment must use that codec.
setup: |
  @include shared/cloud.sh
  drop_topic telemetry
hints:
  - "The console producer ignores `compression.type` in `--command-property`; use its own option: `printf 't1\\nt2\\nt3\\nt4\\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic telemetry --compression-codec gzip`"
  - "Check with `kafka-dump-log.sh --files /var/lib/kafka/data/telemetry-0/00000000000000000000.log`."
checks:
  - name: telemetry holds 4 records
    run: |
      kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic telemetry 2>/dev/null | awk -F: '{s += $3} END {print s}'
    expect: "4"
    within: 20
  - name: every batch is gzip
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/telemetry-0/00000000000000000000.log 2>/dev/null | grep -o 'compresscodec: [a-z]*' | sort -u
    expect: "compresscodec: gzip"
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic telemetry --partitions 1
  printf 't1\nt2\nt3\nt4\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic telemetry --compression-codec gzip
```
