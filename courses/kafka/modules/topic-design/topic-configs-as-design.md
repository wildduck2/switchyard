---
id: topic-configs-as-design
title: Topic configs as part of the design
summary: "A topic's retention, cleanup policy, min.insync.replicas, maximum record size and compression are decided with its name and its key, not left to whatever the cluster defaults to. This lesson gathers them into profiles for the kinds of topics a system has, keeps topics in a reviewed spec applied by an idempotent script (and explains Terraform and Strimzi doing the same), turns off auto.create.topics.enable on the lab's node and watches a typo fail, and ends with how other systems name, partition and create their topics."
minutes: 45
objectives:
  - Choose `retention.ms`, `retention.bytes`, `cleanup.policy`, `min.insync.replicas`, `max.message.bytes` and `compression.type` per topic from what the topic is for, and pin them on the topic
  - Keep topic definitions in a spec file and apply them with an idempotent script, and say what such a script must never do on its own
  - Read a Terraform `kafka_topic` resource and a Strimzi `KafkaTopic`, and know which changes they make by destroying the topic
  - Turn off `auto.create.topics.enable`, restart the node, and see a producer's typo fail instead of creating a topic
  - Compare topic naming, partitioning and creation in Redpanda, RabbitMQ, NATS JetStream, Pulsar, Kinesis, Pub/Sub and Event Hubs
sources:
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Broker configs: auto.create.topics.enable, num.partitions, create.topic.policy.class.name"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Consumer configs: allow.auto.create.topics"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "Multi-tenancy: user spaces and auto topic creation"
    url: https://kafka.apache.org/44/operations/multi-tenancy/
  - title: "Kafka Streams: managing streams application topics"
    url: https://kafka.apache.org/44/streams/developer-guide/manage-topics/
  - title: "terraform-provider-kafka (Mongey): the kafka_topic resource"
    url: https://github.com/Mongey/terraform-provider-kafka
  - title: "Strimzi: the KafkaTopic resource"
    url: https://strimzi.io/docs/operators/latest/deploying
  - title: "RabbitMQ: AMQP 0-9-1 model explained"
    url: https://www.rabbitmq.com/tutorials/amqp-concepts
  - title: "RabbitMQ tutorial five: topic exchanges"
    url: https://www.rabbitmq.com/tutorials/tutorial-five-python
  - title: "RabbitMQ streams and super streams"
    url: https://www.rabbitmq.com/docs/streams
  - title: "NATS subjects"
    url: https://docs.nats.io/nats-concepts/subjects
  - title: "NATS subject mapping and partitioning"
    url: https://docs.nats.io/nats-concepts/subject_mapping
  - title: "Pulsar messaging concepts: topics, namespaces, partitioned topics"
    url: https://pulsar.apache.org/docs/next/concepts-messaging/
  - title: "Pulsar: manage topics (partitioned topics)"
    url: https://pulsar.apache.org/docs/next/admin-api-topics/
  - title: "Redpanda cluster properties (vendor documentation)"
    url: https://docs.redpanda.com/current/reference/properties/cluster-properties/
  - title: "Kinesis Data Streams terminology and concepts"
    url: https://docs.aws.amazon.com/streams/latest/dev/key-concepts.html
  - title: "Kinesis: reshard a stream"
    url: https://docs.aws.amazon.com/streams/latest/dev/kinesis-using-sdk-java-resharding.html
  - title: "Kinesis: after resharding"
    url: https://docs.aws.amazon.com/streams/latest/dev/kinesis-using-sdk-java-after-resharding.html
  - title: "Pub/Sub basics"
    url: https://docs.cloud.google.com/pubsub/docs/pubsub-basics
  - title: "Pub/Sub ordering"
    url: https://docs.cloud.google.com/pubsub/docs/ordering
  - title: "Event Hubs features and terminology"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-features
  - title: "Event Hubs quotas and limits"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-quotas
---

## The settings that belong to the design

"Configurations pertinent to topics have both a server default as well an optional per-topic override" ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)). Most of the page's settings are tuning; six decide what a topic *is*, and they are chosen with its name and its key:

| Setting | Default | What it decides | Where this course shows it |
| --- | --- | --- | --- |
| `cleanup.policy` | `delete` | a log of events (`delete`), a table of latest values (`compact`), or both | [[compaction-and-tables]] |
| `retention.ms` | 604800000 (7 days) | how far back consumers can replay; `-1` keeps everything | [[retention-and-tiered-storage]] |
| `retention.bytes` | -1 (no limit) | a disk cap, **per partition** | the second lesson, [[retention-and-tiered-storage]] |
| `min.insync.replicas` | 1 | how many replicas must have an `acks=all` write before it succeeds | [[delivery-guarantees]] |
| `max.message.bytes` | 1048588 (about 1 MB) | "Largest record batch size allowed", after compression | [[delivery-guarantees]] |
| `compression.type` | `producer` | keep the producer's codec, or recompress on the broker to `zstd`, `lz4`, `snappy`, `gzip` or `uncompressed` | [[the-log-on-disk]] |

Each has a cluster default (`log.cleanup.policy`, `log.retention.ms` or `log.retention.hours`, `log.retention.bytes`, `min.insync.replicas`, `message.max.bytes`, `compression.type` on the broker). A topic without an override follows the cluster, so a change to a cluster default moves every such topic at once, as [[retention-and-tiered-storage]] showed with `log.retention.ms`. **Pin on the topic what the topic's contract depends on**, so that nobody's cluster-wide change breaks it.

## Profiles

Most systems have a handful of kinds of topics. Give each kind a profile and every new topic one of them:

| Kind | Example | `cleanup.policy` | Retention | `min.insync.replicas` (RF 3) | Other |
| --- | --- | --- | --- | --- | --- |
| Domain events | `shop.orders.created` | `delete` | 7 to 30 days, the replay window consumers need | 2 | `compression.type=producer`; producers compress |
| Entity state, a table | `shop.customers.profile` | `compact` | `retention.ms` ignored for compacted data; `delete.retention.ms` for tombstones | 2 | one snapshot per key; key is the entity id |
| Audit, compliance | `shop.payments.audit` | `delete` | years, or `-1`; tiered storage to keep disks small | 2 | `unclean.leader.election.enable=false` (the default) |
| Retry and dead-letter | `shop.orders.retry`, `shop.orders.dlt` | `delete` | a day for retries, longer for dead letters someone will read | 2 | few partitions; [[consumer-patterns]] |
| Metrics, logs, clicks | `web.clicks.raw` | `delete` | hours to days | 1 or 2, if losing a few is acceptable | no key; `compression.type=zstd` if producers send uncompressed |
| Big payloads | `docs.scans.uploaded` | `delete` | short | 2 | raise `max.message.bytes`, or better, send a pointer to object storage |

Why those values:

- **`min.insync.replicas=2` with replication factor 3** is the usual pair for data that must not be lost: an `acks=all` write is on two brokers before it is acknowledged, and one broker can be down without stopping writes. At 3 of 3, any broker restart stops the topic's writes. The node in this lab has one broker, so its topics stay at 1; a higher value would not stop writes here anyway, since the broker caps the minimum at the replication factor ([[delivery-guarantees]]).
- **`max.message.bytes`** applies to a batch after compression, and it is not the only limit: the producer's `max.request.size` (1 MB by default) must allow the record too. A topic that needs 10 MB records is often better as a topic of references: put the file in object storage and send its URL and checksum.
- **`compression.type=producer`** keeps what the producer sent, which is cheapest for the broker. A codec set on the topic makes the broker recompress every batch that arrives in another codec, which costs broker CPU; it is worth it for topics whose producers you do not control and that send uncompressed data.

## Topics as code

A topic made by hand on one cluster is made differently on the next. The fix is the same as for any infrastructure: the definitions live in a repository, changes are reviewed, and a tool makes the cluster match. Here is the idea in its smallest form, a spec file and a script.

```sh runnable
mkdir -p ~/lab/topics
cat > ~/lab/topics/topics.txt <<'EOF'
# name                  partitions  configs (comma-separated, no spaces)
shop.orders.created     6           retention.ms=604800000,min.insync.replicas=1
shop.customers.profile  3           cleanup.policy=compact
shop.orders.retry       2           retention.ms=86400000
EOF
cat > ~/lab/topics/apply.sh <<'EOF'
#!/bin/sh
# apply.sh SPEC: make the cluster's topics match SPEC, one topic per line:
#   name  partitions  [configs, comma-separated, no spaces]
# Creates missing topics and sets the listed configs. Never deletes a topic, never removes a
# config, never changes a partition count: those are decisions for a person.
set -u
b=localhost:9092
grep -v '^ *#' "$1" | while read -r name parts configs; do
  [ -n "$name" ] || continue
  kafka-topics.sh --bootstrap-server $b --create --if-not-exists --topic "$name" --partitions "$parts" </dev/null >/dev/null
  have=$(kafka-topics.sh --bootstrap-server $b --describe --topic "$name" </dev/null 2>/dev/null | sed -n 's/.*PartitionCount: \([0-9]*\).*/\1/p')
  if [ "$have" != "$parts" ]; then
    echo "$name: has $have partitions, the spec says $parts; not changed" >&2
  fi
  if [ -n "$configs" ]; then
    kafka-configs.sh --bootstrap-server $b --entity-type topics --entity-name "$name" --alter --add-config "$configs" </dev/null >/dev/null
  fi
  echo "$name ok"
done
EOF
chmod +x ~/lab/topics/apply.sh
```

The spec has one topic per line: name, partition count, and the configs to pin. The script, line by line:

- **`grep -v '^ *#' "$1" | while read -r name parts configs`**: drop comment lines, then read each line into three variables; `configs` takes the rest of the line, or nothing.
- **`--create --if-not-exists`**: create the topic if it is missing, and do nothing, without an error, if it exists. That is what makes the script safe to run again. `>/dev/null` drops `Created topic` and the dot warning; `</dev/null` keeps the Java tools away from the loop's input.
- **`have=$(... --describe ... | sed -n ...)`** reads the actual partition count from the describe line, `PartitionCount: N`. If it differs from the spec, the script says so on stderr and **changes nothing**: lowering is impossible, and raising moves keys ([[topics-partitions-and-offsets]]), so a person decides.
- **`kafka-configs.sh ... --alter --add-config "$configs"`** sets each listed config, whatever it was. Setting a config to the value it already has is harmless, so this too can run any number of times. A list value would need brackets, `cleanup.policy=[compact,delete]`, because commas separate configs.

Someone already made the retry topic by hand, with one hour of retention. Apply the spec, and look:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shop.orders.retry --partitions 2 --config retention.ms=3600000 2>/dev/null | tail -1
Created topic shop.orders.retry.

$ ~/lab/topics/apply.sh ~/lab/topics/topics.txt
shop.orders.created ok
shop.customers.profile ok
shop.orders.retry ok

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic shop.orders.retry | head -1
Topic: shop.orders.retry	TopicId: Z7yECOVMQKG5A12IcaGhQw	PartitionCount: 2	ReplicationFactor: 1	Configs: min.insync.replicas=1,retention.ms=86400000

$ ~/lab/topics/apply.sh ~/lab/topics/topics.txt
shop.orders.created ok
shop.customers.profile ok
shop.orders.retry ok
```

The first run created two topics and **fixed the drift** on the third: its retention is now the spec's day, `retention.ms=86400000`, not the hand-made hour. The `min.insync.replicas=1` beside it is not from the spec: it is the cluster-wide default that every topic on this node lists, as the second lesson showed. The second run changed nothing and said the same, with nothing on stderr, which is what idempotent means.

What this little script does not do, and real tools have to decide:

- **Removed configs.** Deleting `retention.ms=...` from the spec leaves the override on the topic; removing it is `--delete-config`. A tool that removes every config not in the spec also removes overrides someone added in an emergency.
- **Removed topics.** Deleting a line does not delete the topic, and it should not without a second look: deleting a topic deletes its data.
- **Partition counts and replication factors.** Reported, not changed.
- **Review.** The point of the file is a pull request a second person reads, with the naming convention and the profiles checked before anything reaches the cluster.

### Terraform and Strimzi

The same idea, done by real tools. The `kafka_topic` resource of the community Terraform provider (Mongey's) declares a topic:

```hcl
resource "kafka_topic" "orders_created" {
  name               = "shop.orders.created"
  replication_factor = 3
  partitions         = 24

  config = {
    "retention.ms"        = "604800000"
    "min.insync.replicas" = "2"
    "cleanup.policy"      = "delete"
  }
}
```

`terraform plan` shows the difference between this and the cluster, and `terraform apply` makes it. Its README says it "Increases partition count without destroying the topic" ([provider](https://github.com/Mongey/terraform-provider-kafka)). Its source marks `name` as forcing a new resource, and so does a **lower** partition count: Terraform then plans to destroy the topic and create a new one, which deletes every record in it. Read every plan that says "must be replaced", and protect important topics with Terraform's `lifecycle { prevent_destroy = true }`. Confluent's own provider has a `confluent_kafka_topic` resource of the same shape for Confluent's clusters.

On Kubernetes, the Strimzi operator's Topic Operator watches `KafkaTopic` resources and creates the topics they describe ([Strimzi](https://strimzi.io/docs/operators/latest/deploying)):

```yaml
apiVersion: kafka.strimzi.io/v1
kind: KafkaTopic
metadata:
  name: shop.orders.created
  labels:
    strimzi.io/cluster: my-cluster
spec:
  partitions: 24
  replicas: 3
  config:
    retention.ms: 604800000
    min.insync.replicas: 2
```

The `strimzi.io/cluster` label names the Kafka cluster the topic belongs to. Either way, the spec file is the source of truth, and nobody creates topics by hand on production.

## Turning off auto-creation

With the broker default `auto.create.topics.enable=true`, a producer that names a missing topic creates it, with `num.partitions` partitions (1 on this node) and `default.replication.factor` replicas (1 by default). A typo becomes a topic:

```console runnable
$ echo hello | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic shop.ordrs.created 2>/dev/null

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic shop.ordrs.created | head -1
Topic: shop.ordrs.created	TopicId: tGVJoyAuSii6VcQgj5yahA	PartitionCount: 1	ReplicationFactor: 1	Configs: min.insync.replicas=1
```

The producer printed nothing on stdout; anything it logs while the new topic gets its first leader goes to stderr, dropped here. The record went to a new one-partition topic with no override of its own (`min.insync.replicas=1` is again the cluster-wide default), none of the profile's settings, and a name that will confuse whoever finds it. Consumers can do it too: the consumer setting `allow.auto.create.topics` (default `true`) lets a subscribe create a topic, "only if the broker allows for it" ([consumer configs](https://kafka.apache.org/44/configuration/consumer-configs/)). Kafka Streams warns against relying on it for its output topics: they "must be created and manually managed ahead of time" ([Streams topics](https://kafka.apache.org/44/streams/developer-guide/manage-topics/)).

The broker setting is **read-only**: only a restart applies it ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)). Stop the node, add the line, start it, as [[the-log-on-disk]] did for another read-only setting:

```sh runnable
kafka-server-stop.sh --node-id=1
timeout 60 sh -c 'while pgrep -f "kafka[.]Kafka /etc/kafka/server.properties" >/dev/null; do sleep 1; done'
echo 'auto.create.topics.enable=false' >> /etc/kafka/server.properties
/usr/local/lib/sandbox/start.d/kafka
```

- **`kafka-server-stop.sh --node-id=1`** stops only the node with id 1; the `timeout` line waits, at most a minute, until its process is gone.
- **`echo ... >>`** appends the setting to the node's configuration; the last value in a properties file wins.
- **`/usr/local/lib/sandbox/start.d/kafka`** starts the node as the sandbox does and returns when it answers. The sandbox puts the original configuration back at the next lesson.

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all | grep '^ *auto\.create\.topics\.enable='
  auto.create.topics.enable=false sensitive=false synonyms={STATIC_BROKER_CONFIG:auto.create.topics.enable=false, DEFAULT_CONFIG:auto.create.topics.enable=true}

$ echo hello | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic shop.ordrs.shipped --command-property max.block.ms=5000 2>&1 | grep -o 'Topic shop.ordrs.shipped not present in metadata after [0-9]* ms'
Topic shop.ordrs.shipped not present in metadata after 5000 ms

$ kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -c 'ordrs\.shipped'
0
```

- **`grep '^ *auto\.create\.topics\.enable='`** picks this setting's line and not `errors.deadletterqueue.auto.create.topics.enable`, the share groups' own switch for their dead-letter topics ([[share-groups]]). `STATIC_BROKER_CONFIG` is the value from the properties file, ahead of the built-in default.
- **`--command-property max.block.ms=5000`** lets the producer wait 5 seconds for the topic's metadata instead of the default 60. It never appears, so the send fails with `TimeoutException`, whose message the `grep -o` picks out of the producer's error log (`2>&1` brings stderr into the pipe). The producer then reaches the end of its input and exits, and no topic was made.

The multi-tenancy guide recommends it, with a caveat: "Note that you should not rely solely on this option" ([multi-tenancy](https://kafka.apache.org/44/operations/multi-tenancy/)), since anyone with the right to create topics can still create any name. The rest is ACLs and a `CreateTopicPolicy`, from the first lesson.

## How others do it

Every system in this course has to answer the questions of this module: what is the thing you name, how are names structured, how is it split for parallelism, can the split change, and does it appear on first use.

| System | You name | Name structure | Split for parallelism | Changing the split | Created on first use |
| --- | --- | --- | --- | --- | --- |
| Kafka | topics | flat; `.`, `_`, `-`; 249 characters; hierarchy only by convention and prefixed ACLs | partitions, by key hash in the client | up only; keys move | yes by default (`auto.create.topics.enable`) |
| Redpanda | topics (the Kafka API) | the same as Kafka | partitions, the same | the same | **no** by default: `auto_create_topics_enabled` is `false` |
| RabbitMQ | exchanges, queues, bindings | routing keys are "a list of words, delimited by dots", up to 255 bytes; bindings match with `*` and `#` | queues have none; a super stream (3.11+) is partitioned | a queue or stream is not split; a super stream gets its partitions when it is created (`--partitions`) | clients declare queues and exchanges; a declare creates them if missing |
| NATS JetStream | subjects, and streams that store a set of subjects | `.` makes a hierarchy; `*` one token, `>` the rest; about 16 tokens and under 256 characters advised | none built in; subject mapping's `partition(n, ...)` adds a bucket token | edit the mapping | publishing to a subject needs no setup; streams are created explicitly |
| Pulsar | `persistent://tenant/namespace/topic` | three levels, built in; policies such as retention mostly on the namespace | partitioned topics: N internal topics `...-partition-N` | up only | yes by default for non-partitioned topics |
| Kinesis Data Streams | streams of shards | a stream name | shards: 1 MB/s or 1,000 records/s in, 2 MB/s out each; MD5 of the partition key to a 128-bit hash range | split and merge, two shards at a time; or on-demand mode manages shards | no |
| Google Pub/Sub | topics and subscriptions | resource names per project | none to manage; ordering keys, each limited to 1 MBps | nothing to change | no |
| Azure Event Hubs | namespaces, event hubs (= Kafka topics) | namespace, then event hub, up to 256 characters | partitions, by partition key hash | fixed on Basic and Standard (max 32); Premium and Dedicated can add, never remove | created as Azure resources (portal, CLI, templates) |

What the rows say:

- **Redpanda** speaks the Kafka API, so everything in this module applies unchanged: the same names, keys, partitions and growing rules. The one visible difference is the default: its cluster property `auto_create_topics_enabled` is `false` ("Allow automatic topic creation"), the setting this lesson had to restart Kafka for ([Redpanda, a vendor source](https://docs.redpanda.com/current/reference/properties/cluster-properties/)). [[redpanda-compared]] runs it.
- **RabbitMQ** splits naming in two. Publishers send to an **exchange** with a **routing key**, and **bindings** route to **queues**. In a topic exchange the routing key "must be a list of words, delimited by dots", up to 255 bytes, and a binding matches with `*` (exactly one word) and `#` (zero or more words), so `shop.orders.*` gets every order event ([tutorial five](https://www.rabbitmq.com/tutorials/tutorial-five-python)). Queue names are up to 255 bytes, and names starting with `amq.` "are reserved for internal use by the broker" ([AMQP concepts](https://www.rabbitmq.com/tutorials/amqp-concepts)). Where Kafka needs a naming convention for hierarchy, RabbitMQ routes on it. A queue is not partitioned; for a partitioned log, a **super stream** "is a logical stream made of individual, regular streams", created with `rabbitmq-streams add_super_stream invoices --partitions 3`, since 3.11 ([streams](https://www.rabbitmq.com/docs/streams)). [[rabbitmq-compared]] runs both.
- **NATS** makes the hierarchy the address: "The `.` (dot) character creates a subject hierarchy", `*` "matches exactly one token" and `>` "matches one or more tokens and can only appear at the end", with advice to "limit to ~16 tokens and under 256 characters total" ([subjects](https://docs.nats.io/nats-concepts/subjects)). A JetStream stream stores the subjects it is told to (`orders.>`), and a consumer can filter by subject on the server, which Kafka cannot do without a topic per type. There are no partitions; when one consumer cannot keep up, a subject mapping such as `"orders.created.*": "orders.created.{{partition(3, 1)}}.{{wildcard(1)}}"` inserts a bucket number hashed from a token, so each order id always lands in the same bucket ([subject mapping](https://docs.nats.io/nats-concepts/subject_mapping)): the key-hash idea, written in the subject. [[nats-jetstream-compared]] runs it.
- **Pulsar** builds the hierarchy in: `{persistent|non-persistent}://tenant/namespace/topic`, where the namespace is "the administrative unit of the topic", carrying most of the configuration that Kafka sets per topic ([messaging concepts](https://pulsar.apache.org/docs/next/concepts-messaging/)). A partitioned topic "is implemented as N internal topics", named `my-topic-partition-0` and so on; the count "can only increase", and decreasing it "is not supported" ([manage topics](https://pulsar.apache.org/docs/next/admin-api-topics/)), the same rule as Kafka. Topics are created on first use by default, but partitioned ones "need to be explicitly created". Its default key hash is Java's `String.hashCode`; the docs suggest `Murmur3_32Hash` for mixed-language producers, the same agreement problem as kcat and Java here.
- **Kinesis Data Streams** sizes in **shards**, each "up to 1,000 records per second for writes, up to a maximum total data write rate of 1 MB per second" and 2 MB/s of reads. "An MD5 hash function is used to map partition keys to 128-bit integer values", and each shard owns a range of them ([concepts](https://docs.aws.amazon.com/streams/latest/dev/key-concepts.html)). Unlike Kafka, the count can go down as well as up: a shard can be split or two merged, "pairwise" ([resharding](https://docs.aws.amazon.com/streams/latest/dev/kinesis-using-sdk-java-resharding.html)). The parent shard is then closed but keeps its records, and to keep per-key order a consumer must "continue to read data from the parent shards until it is exhausted" before the children ([after resharding](https://docs.aws.amazon.com/streams/latest/dev/kinesis-using-sdk-java-after-resharding.html)): the second lesson's cut-over, built into the service. On-demand mode does the resharding for you.
- **Google Pub/Sub** has topics and **subscriptions**: a topic is "a named entity that represents a feed of messages", each subscription gets every message, and subscribers sharing one subscription split them ([basics](https://docs.cloud.google.com/pubsub/docs/pubsub-basics)). There are no partitions to size at all. Order is per **ordering key**, delivered in order if the subscription enables it, and "the publishing throughput on each ordering key is limited to 1 MBps" ([ordering](https://docs.cloud.google.com/pubsub/docs/ordering)): the hot-key limit, stated as a quota.
- **Azure Event Hubs** maps one to one: a namespace holds event hubs, each "equivalent to a Kafka topic", split into partitions by a partition key hash. "The number of partitions is specified at the time of creating an event hub", and on tiers other than Premium and Dedicated "you can't change the partition count"; on those two you can increase it, never decrease, and the key mapping changes when you do ([features](https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-features)). Basic and Standard allow 32 partitions per event hub, Premium 100, Dedicated 1,024 ([quotas](https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-quotas)). Partitions do not change the price; the namespace's pricing units do: throughput units on Standard, processing units on Premium, capacity units on Dedicated ([features](https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-features)).

When you would pick each, for topic design:

- **Kafka or Redpanda** when you want full control of keys, partitions and per-topic configs, and can own the naming convention and the sizing; Redpanda if you want auto-creation off out of the box.
- **RabbitMQ** when routing on a hierarchy of keys, with wildcards, is the main need and per-key replay is not; super streams when you need a partitioned log beside it.
- **NATS JetStream** when subject hierarchies and server-side filtering by subject matter more than partitioned throughput.
- **Pulsar** when tenants and namespaces with policies per namespace are what a multi-team platform needs.
- **Kinesis** when you are on AWS, want capacity that can shrink as well as grow, and can live with per-shard limits or let on-demand mode manage them.
- **Pub/Sub** when you would rather not size partitions at all and can live with ordering per key at 1 MBps.
- **Event Hubs** when you are on Azure and want the Kafka API; pick Premium or Dedicated if the partition count may need to grow.

```mistakes
- **Leaving a topic's contract to cluster defaults.** A cluster-wide change then moves it; pin retention, cleanup policy and min.insync.replicas on the topic.
- **min.insync.replicas equal to the replication factor.** Any broker restart stops acks=all writes; use RF 3 with 2.
- **Raising max.message.bytes and nothing else.** The producer's max.request.size must allow the record too; often a pointer to object storage is better.
- **A topics-as-code tool that deletes what is not in the spec.** A removed line becomes deleted data; make deletion a separate, reviewed step.
- **Applying a Terraform plan that replaces a topic.** A lower partition count or a new name destroys the topic and its records.
- **Leaving auto.create.topics.enable on in production.** A typo in a producer becomes a topic with default settings.
```

## Practice

```quiz
id: tc-pin
question: A topic's consumers rely on 7 days of replay. Why set retention.ms=604800000 on the topic when it is already the default?
options:
  - The default only applies to compacted topics
  - text: So that a later change to the cluster default does not change this topic's retention
    correct: true
  - Kafka ignores defaults for topics with more than one partition
  - It makes the broker check retention more often
explain: A topic without an override follows the cluster default, whatever it becomes.
```

```quiz
id: tc-misr
question: A topic has replication factor 3. Which min.insync.replicas lets one broker be down while acks=all writes still succeed and every acknowledged write is on two brokers?
options:
  - "1"
  - text: "2"
    correct: true
  - "3"
  - "0"
explain: With 3, any broker restart stops writes; with 1, a write may be on one broker only.
```

```quiz
id: tc-idempotent
question: Why must a topics-as-code script be safe to run twice?
options:
  - Kafka rejects a second create
  - text: It runs on every change and in every environment; a second run must change nothing and fail on nothing
    correct: true
  - Scripts are always run twice by convention
  - To delete topics that are not in the spec
explain: --if-not-exists and --add-config with the same values make re-runs harmless.
```

```quiz
id: tc-terraform
question: A Terraform plan for a kafka_topic says the topic "must be replaced" because partitions went from 12 to 6. What would apply do?
options:
  - Lower the count in place
  - text: Destroy the topic, with its records, and create a new one with 6 partitions
    correct: true
  - Refuse, since Kafka cannot lower partitions
  - Add 6 more partitions
explain: Kafka cannot lower a count, so the provider forces a new resource.
```

```quiz
id: tc-autocreate
question: auto.create.topics.enable is false. A producer sends to a topic that does not exist. What happens?
options:
  - The topic is created with num.partitions partitions
  - text: The producer waits up to max.block.ms for metadata and the send fails with a TimeoutException
    correct: true
  - The record goes to a dead-letter topic
  - The broker stores it until the topic is created
explain: No topic appears, so the producer never learns a leader for it.
```

```quiz
id: tc-others-change
question: Which of these can lower a stream's partition or shard count?
options:
  - Kafka with kafka-topics.sh --alter
  - Pulsar partitioned topics
  - text: Kinesis Data Streams, by merging shards
    correct: true
  - Event Hubs on the Standard tier
explain: Kafka and Pulsar only grow; Event Hubs Standard is fixed; Kinesis splits and merges shards.
```

```task
id: tc-spec
title: Add a topic to the spec
goal: |
  `~/lab/topics/topics.txt` is the shop's topic spec and `~/lab/topics/apply.sh` applies it. Someone changed `shop.payments.captured` by hand since the last apply. Add the topic `shop.refunds.issued` to the spec, with 3 partitions and 14 days of retention (`retention.ms=1209600000`), and apply the spec, so the cluster matches every line of it.
setup: |
  @include shared/reset.sh
  for t in shop.orders.created shop.payments.captured shop.refunds.issued; do reset_topic $t; done
  mkdir -p /home/learner/lab/topics
  cat > /home/learner/lab/topics/apply.sh <<'EOF'
  @include shared/apply.sh
  EOF
  chmod 755 /home/learner/lab/topics/apply.sh
  printf '%s\n' '# name partitions configs' 'shop.orders.created 6 retention.ms=604800000' 'shop.payments.captured 3 retention.ms=604800000' > /home/learner/lab/topics/topics.txt
  /home/learner/lab/topics/apply.sh /home/learner/lab/topics/topics.txt >/dev/null 2>&1
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name shop.payments.captured --alter --add-config retention.ms=3600000 >/dev/null 2>&1
folder: /home/learner/lab/topics
hints:
  - "`echo 'shop.refunds.issued 3 retention.ms=1209600000' >> ~/lab/topics/topics.txt`"
  - "`~/lab/topics/apply.sh ~/lab/topics/topics.txt` fixes the drift as it goes."
checks:
  - name: the spec lists shop.refunds.issued
    run: grep -cE '^shop\.refunds\.issued[[:space:]]+3[[:space:]]+retention\.ms=1209600000[[:space:]]*$' /home/learner/lab/topics/topics.txt
    expect: "1"
  - name: shop.refunds.issued has 3 partitions
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic shop.refunds.issued 2>/dev/null | grep -c '^shop\.refunds\.issued:'
    expect: "3"
    within: 20
  - name: it keeps 14 days
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name shop.refunds.issued --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:retention\.ms=[0-9-]*'
    expect: "DYNAMIC_TOPIC_CONFIG:retention.ms=1209600000"
  - name: shop.payments.captured is back to 7 days
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name shop.payments.captured --describe 2>/dev/null | grep -o 'DYNAMIC_TOPIC_CONFIG:retention\.ms=[0-9-]*'
    expect: "DYNAMIC_TOPIC_CONFIG:retention.ms=604800000"
solution: |
  echo 'shop.refunds.issued 3 retention.ms=1209600000' >> ~/lab/topics/topics.txt
  ~/lab/topics/apply.sh ~/lab/topics/topics.txt
```

```task
id: tc-noauto
title: No more typo topics
goal: |
  Turn off automatic topic creation on the lab's node, so that a producer naming a missing topic fails instead of creating it. The setting is read-only: the node must restart to pick it up.
hints:
  - "Stop with `kafka-server-stop.sh --node-id=1`, wait until the process is gone, append `auto.create.topics.enable=false` to `/etc/kafka/server.properties`, start with `/usr/local/lib/sandbox/start.d/kafka`."
  - "Check with `kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all | grep '^ *auto\\.create'`."
checks:
  - name: the node runs with auto.create.topics.enable=false
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all 2>/dev/null | grep -o '^ *auto\.create\.topics\.enable=[a-z]*' | tr -d ' '
    expect: auto.create.topics.enable=false
    within: 60
solution: |
  kafka-server-stop.sh --node-id=1
  timeout 60 sh -c 'while pgrep -f "kafka[.]Kafka /etc/kafka/server.properties" >/dev/null; do sleep 1; done'
  echo 'auto.create.topics.enable=false' >> /etc/kafka/server.properties
  /usr/local/lib/sandbox/start.d/kafka
```
