---
id: choosing-a-client
title: Choosing a client
summary: "Clients and brokers agree on a version of every request with ApiVersions. Read a broker's ranges with kafka-cluster.sh api-versions, see what KIP-896 removed in 4.0 and which clients that cut off, weigh KafkaJS's status and the migration to the Confluent JavaScript client, compare features across clients, and see how RabbitMQ, NATS, Pulsar, Redpanda and the cloud services organise their client libraries."
minutes: 40
objectives:
  - Explain how a client and a broker agree on API versions, and read a broker's ranges with `kafka-cluster.sh api-versions`
  - Say what KIP-896 removed in Kafka 4.0 and which client versions it leaves behind
  - Describe KafkaJS's status and the migration path to `@confluentinc/kafka-javascript`
  - Compare idempotence, transactions and KIP-848 support across the main clients
  - Choose a client for a language and a job, and say how other messaging systems handle their client libraries
sources:
  - title: "Upgrading to 4.0 (KIP-896 notes)"
    url: https://kafka.apache.org/44/getting-started/upgrade/
  - title: "Compatibility"
    url: https://kafka.apache.org/44/getting-started/compatibility/
  - title: "KIP-896: Remove old client protocol API versions in Kafka 4.0"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-896%3A+Remove+old+client+protocol+API+versions+in+Kafka+4.0
  - title: "Kafka protocol guide"
    url: https://kafka.apache.org/44/design/protocol/
  - title: "KafkaJS releases"
    url: https://github.com/tulios/kafkajs/releases
  - title: "KafkaJS commit history"
    url: https://github.com/tulios/kafkajs/commits/master
  - title: "confluent-kafka-javascript README"
    url: https://raw.githubusercontent.com/confluentinc/confluent-kafka-javascript/master/README.md
  - title: "confluent-kafka-javascript migration guide"
    url: https://raw.githubusercontent.com/confluentinc/confluent-kafka-javascript/master/MIGRATION.md
  - title: "confluent-kafka-javascript changelog"
    url: https://raw.githubusercontent.com/confluentinc/confluent-kafka-javascript/master/CHANGELOG.md
  - title: "KafkaJS: transactions"
    url: https://kafka.js.org/docs/transactions
  - title: "Kafka clients (wiki)"
    url: https://cwiki.apache.org/confluence/display/KAFKA/Clients
  - title: "RabbitMQ client libraries"
    url: https://www.rabbitmq.com/client-libraries
  - title: "RabbitMQ AMQP 1.0 client libraries"
    url: https://www.rabbitmq.com/client-libraries/amqp-client-libraries
  - title: "RabbitMQ streams (stream clients)"
    url: https://www.rabbitmq.com/docs/stream
  - title: "NATS downloads and clients"
    url: https://nats.io/download/
  - title: "Pulsar client libraries"
    url: https://pulsar.apache.org/docs/next/client-libraries/
  - title: "Redpanda: Kafka clients (vendor docs)"
    url: https://docs.redpanda.com/current/develop/kafka-clients/
  - title: "Amazon Kinesis Client Library"
    url: https://docs.aws.amazon.com/streams/latest/dev/kcl.html
  - title: "Pub/Sub client libraries"
    url: https://docs.cloud.google.com/pubsub/docs/reference/libraries
  - title: "Apache Kafka protocol support in Azure Event Hubs"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/azure-event-hubs-apache-kafka-overview
---

## How a client and a broker agree

Every Kafka request (Produce, Fetch, Metadata, OffsetCommit, ...) has an **API key** and a range of **versions**; each version adds or changes fields. When a client connects, its first request is **ApiVersions**: the broker answers with the range it supports for every API key, and from then on the client uses, for each request, the highest version both sides know ([protocol guide](https://kafka.apache.org/44/design/protocol/)). That is how a 4.4 Java client talks to a 3.x broker, and an old librdkafka to a 4.4 broker: neither has to match the other's release.

The broker's side of that answer is one command away:

```console runnable
$ kafka-cluster.sh api-versions --bootstrap-server localhost:9092 | head -4
localhost:9092 (id: 1 rack: null isFenced: false) -> (
	Produce(0): 0 to 13 [usable: 13],
	Fetch(1): 4 to 18 [usable: 18],
	ListOffsets(2): 1 to 11 [usable: 11],
```

- **`kafka-cluster.sh api-versions`** is new in 4.4: it asks every broker (or with `--bootstrap-controller`, every controller) for its ApiVersions answer. The older `kafka-broker-api-versions.sh` does the same and now starts with "WARNING: kafka-broker-api-versions.sh is deprecated and will be removed in the next major release. Use 'kafka-cluster.sh api-versions' instead."
- **`localhost:9092 (id: 1 rack: null isFenced: false)`** is the node that answered: node 1, no rack, not fenced. Its list follows inside the parentheses after `->`.
- **`Produce(0): 0 to 13`**: API key 0, Produce; this broker advertises versions 0 to 13 (the next section says why it still lists 0 to 2). **`[usable: 13]`** is the version the tool's own client (4.4) would use with it, the highest both know.
- The list goes on, one line per API the tool knows, 79 on this node; an API the broker does not serve shows as `UNSUPPORTED`.

A client that knows only versions below a broker's minimum cannot send that request at all. Before 4.0 that never happened: brokers kept every version back to 0.8.

## What 4.0 removed: KIP-896

Kafka 4.0 dropped the oldest versions of many requests. The 4.0 notes: "Old protocol API versions have been removed. Users should ensure brokers are version 2.1 or higher before upgrading Java clients", and "Clients (including Streams and Connect) must be on version 2.1 or higher before upgrading to 4.0" ([upgrade notes](https://kafka.apache.org/44/getting-started/upgrade/)). Fetch 0 to 3 are gone, which is why Fetch starts at 4 above, and ListOffsets 0, which is why it starts at 1. Produce 0 to 2 are gone too, yet the range above reads `0 to 13`: librdkafka decides whether it may use gzip, snappy or lz4 by checking that ApiVersions lists Produce version 0, so without it many non-Java clients could not produce compressed records. The broker therefore keeps advertising 0 to 2 and rejects a request that uses them with `UNSUPPORTED_VERSION` ([KAFKA-18659](https://issues.apache.org/jira/browse/KAFKA-18659)).

[KIP-896](https://cwiki.apache.org/confluence/display/KAFKA/KIP-896%3A+Remove+old+client+protocol+API+versions+in+Kafka+4.0) set the baseline: for each API, brokers keep the newest version Kafka 2.1 supported plus everything later, and a few older ones where common clients still need them. An old client gets the error `UNSUPPORTED_VERSION`; a Java client throws `UnsupportedVersionException`. The KIP checked the main non-Java clients and asked users to run at least the versions it analysed:

| Client | Version the KIP analysed |
| --- | --- |
| librdkafka (and the Confluent Python, Go and .NET clients, node-rdkafka, rdkafka-ruby) | 1.8.2 (October 2021) |
| KafkaJS | 1.15.0 (November 2020) |
| Sarama | 1.29.1 (June 2021) |
| kafka-python | 2.0.2 (September 2020) |

The [compatibility](https://kafka.apache.org/44/getting-started/compatibility/) page sums it up for Kafka's own clients against a 4.0 broker: 0.x, 1.x and 2.0 clients are not compatible; 2.1 to 2.8 are partly compatible; 3.x are fully compatible. The practical rule: before moving brokers to 4.x, find every client in the estate, Java or not, and check its version. A forgotten 2018 service that still runs an old client stops producing on the day of the upgrade.

## KafkaJS's status

KafkaJS was for years the usual pure-JavaScript client. Its state today, from its own repository:

- The last release is **2.2.4**, of 27 February 2023 ([releases](https://github.com/tulios/kafkajs/releases)).
- The last commits, in May 2024, removed the sponsorship links; there has been no code change since ([commit history](https://github.com/tulios/kafkajs/commits/master)).
- It is **not deprecated**: no notice says so, and it still works against current brokers within the protocol versions it knows. It supports transactions ("KafkaJS provides a simple interface to support Kafka transactions", [docs](https://kafka.js.org/docs/transactions)) and an idempotent producer, which its producer options mark "Experimental" and leave off by default ([producing](https://kafka.js.org/docs/producing)), but not the KIP-848 protocol, which arrived after its last release.

So a KafkaJS application keeps running, but it gets no fixes and no new protocol features. The usual way off it is Confluent's `@confluentinc/kafka-javascript`, the client [[node-clients]] used, which is "API compatible with KafkaJS to provide flexibility to users and streamline migrations from other clients" ([README](https://raw.githubusercontent.com/confluentinc/confluent-kafka-javascript/master/README.md)). The [migration guide](https://raw.githubusercontent.com/confluentinc/confluent-kafka-javascript/master/MIGRATION.md) starts with two changes:

```javascript
const { Kafka } = require('@confluentinc/kafka-javascript').KafkaJS;

const kafka = new Kafka({ kafkaJS: { brokers: ['kafka1:9092', 'kafka2:9092'] } });
const producer = kafka.producer({ kafkaJS: { /* the KafkaJS producer options */ } });
```

- **`.KafkaJS`** is the KafkaJS-shaped API inside the package; the rest of the program keeps its `producer.send`, `consumer.run` and `eachMessage`.
- **`kafkaJS: { ... }`** wraps the old KafkaJS options, so the client knows to read them with KafkaJS meanings. Plain librdkafka settings may sit beside the block.

What changes underneath, from the guide: the default partitioner is "DefaultPartioner (murmur2_random) - Java client compatible", as KafkaJS's was; "Custom partitioner support is not yet provided", nor custom assignors; `acks`, `compression` and `timeout` move from each `send()` to the producer's config; "Retries are handled by librdkafka"; and a consumer must be disconnected because "`stop` is not yet supported". The program throws an informative error where something more needs changing. Being librdkafka underneath, it gains librdkafka's protocol support, KIP-848 included; its changelog notes KIP-848 group support in its admin API from 1.4.0 ([changelog](https://raw.githubusercontent.com/confluentinc/confluent-kafka-javascript/master/CHANGELOG.md)).

## Features across clients

| Client | Language | Built on | Idempotent producer | Transactions | KIP-848 consumer protocol |
| --- | --- | --- | --- | --- | --- |
| Apache Kafka clients | Java (JVM) | itself | yes, default on | yes | yes, GA in 4.0, opt in with `group.protocol=consumer` |
| librdkafka | C/C++ | itself | yes, default off | yes | production-ready in 2.12.0, opt in |
| confluent-kafka-python, -go, -dotnet | Python, Go, .NET | librdkafka | as librdkafka | as librdkafka | as librdkafka |
| @confluentinc/kafka-javascript | Node.js | librdkafka | as librdkafka | yes, with `producer.transaction()` | as librdkafka |
| franz-go | Go | pure Go | yes, default on | yes, full EOS | yes, opt in |
| IBM/sarama | Go | pure Go | yes | yes | not mentioned in its README; 1.61.0 added the `ConsumerGroupDescribe` API |
| segmentio/kafka-go | Go | pure Go | not documented | not documented | not mentioned |
| KafkaJS 2.2.4 | Node.js | pure JS | yes, marked experimental, default off | yes | no |

"Not mentioned" means the client's own README does not say; check its changelog before relying on either answer. The Kafka wiki's client list carries the same warning about all of them: "We haven't tried all these clients and can't vouch for them. The normal rules of open source apply" ([Clients](https://cwiki.apache.org/confluence/display/KAFKA/Clients)).

## Choosing

For most teams the choice follows the language, and then one question: the project's own client, a librdkafka wrapper, or a native one.

- **On the JVM** (Java, Kotlin, Scala): the Apache Kafka client. It is the reference, it gets every feature first, and Kafka Streams and Connect are built on it.
- **Python, .NET, and most other languages**: the Confluent librdkafka wrapper. One well-tested protocol implementation, Confluent support, and the configuration of the last two lessons. The cost is a native library in your build and librdkafka's defaults, which are not Java's.
- **Go**: confluent-kafka-go if cgo is fine and you want librdkafka's behaviour; franz-go for a pure Go client that covers the whole protocol; Sarama in code that already uses it. Whichever it is, set its partitioner to match the other producers on the same topics.
- **Node.js**: `@confluentinc/kafka-javascript` for new code and as KafkaJS's replacement ([[node-clients]]).
- **A shell or a test**: kcat for librdkafka behaviour, the console tools for Java behaviour.

And three checks for any client before production: that its version is at or above what KIP-896 needs for your brokers; that its partitioner matches every other producer on your keyed topics; and that its defaults for idempotence, acks and offset commits are the ones you want, written out in its configuration rather than assumed.

```mistakes
- **Upgrading brokers to 4.x without an inventory of clients.** Pre-2.1 Java clients, and librdkafka, KafkaJS, Sarama or kafka-python releases older than the ones KIP-896 analysed, can fail with UNSUPPORTED_VERSION.
- **Reading KafkaJS as deprecated, or as maintained.** It is neither: it still works, and it is not getting fixes or new protocol features.
- **Migrating from KafkaJS by changing only the require line.** Options move into a `kafkaJS` block, per-send settings move to the config, and some features (custom partitioners, `stop`) are missing.
- **Assuming a feature works because the protocol has it.** Each client implements the protocol on its own; check its docs for transactions and KIP-848.
- **Using kafka-broker-api-versions.sh in new scripts.** It is deprecated in 4.4; use `kafka-cluster.sh api-versions`.
```

## How others do it

Kafka's client story is one reference client in Java and a library, librdkafka, behind most of the rest. Other systems organise their clients in other ways, and that shapes what a team has to check.

| System | Who writes the clients | Protocol | What to check |
| --- | --- | --- | --- |
| Kafka | the project (Java); Confluent (librdkafka and its wrappers); independent projects | Kafka's own binary protocol, versioned per request | client version against the broker's minimums; defaults per client |
| RabbitMQ | the RabbitMQ team: AMQP 1.0 clients for Java, .NET, Go, Python, JavaScript; AMQP 0-9-1 clients for Java and .NET; stream clients for Java, Go, .NET, Rust, Python | AMQP 0-9-1, AMQP 1.0 (core since 4.0), MQTT, STOMP, the stream protocol | which protocol, since features differ between them |
| NATS | the NATS authors: Go, Java, .NET, Rust, C, Python, Node.js and Deno, Ruby, Elixir and more, in the `nats-io` organisation | one text protocol for core NATS; JetStream as an API on top | that the client version has the JetStream features you use |
| Pulsar | the project: Java, C++, Python, Go, Node.js, C# (DotPulsar) | Pulsar's binary protocol; REST and WebSocket | the project's client feature matrix |
| Redpanda | no clients of its own: the Kafka clients | the Kafka protocol | Redpanda's list of validated clients and its exceptions |
| Redis Streams | the Redis client of each language | RESP, the Redis protocol | that the client has the stream commands (Redis course) |
| Cloud services | the provider's SDK in each language, plus helper libraries | HTTPS APIs, AMQP 1.0 for Azure; Event Hubs also speaks Kafka | the SDK; for a Kafka endpoint, which Kafka features it supports |

What the rows say:

- **RabbitMQ** maintains its main clients itself, and the choice is first a protocol. AMQP 0-9-1 is its original protocol, with exchanges, queues and bindings in the protocol itself; AMQP 1.0 is an OASIS and ISO standard that RabbitMQ 4.0 made a core protocol and now calls the "recommended protocol for new applications" ([client libraries](https://www.rabbitmq.com/client-libraries)). "The RabbitMQ team supports the following libraries" for AMQP 1.0 in Java, .NET, Go, Python and JavaScript, for RabbitMQ 4.0 or later ([AMQP 1.0 clients](https://www.rabbitmq.com/client-libraries/amqp-client-libraries)). Streams, RabbitMQ's log, have their own protocol and clients, "officially supported by the RabbitMQ Core Team" for Java, Go, .NET, Rust and Python (rstream) ([streams](https://www.rabbitmq.com/docs/stream)). The course's RabbitMQ add-on is 4.0.5, so its AMQP 1.0 clients apply there.
- **NATS** has many clients the project maintains: "Starred clients are maintained by the NATS authors in the `nats-io` GitHub organization" ([downloads](https://nats.io/download/)), plus a long tail of community ones. The core protocol is simple text, so clients are small; JetStream (streams, consumers, KV) is a request API on top, so a client's JetStream support is the thing to check.
- **Pulsar** ships official clients for Java (and Reactive Streams Java), C++, Python, Go, Node.js and C# (DotPulsar), and a REST and a WebSocket interface; a Client Feature Matrix "provides an overview of the latest feature supportability on language-specific clients" ([client libraries](https://pulsar.apache.org/docs/next/client-libraries/)), much like this lesson's table.
- **Redpanda** writes no clients: it speaks the Kafka protocol, and its docs, a vendor source, say it "validates the Apache Kafka Java client and a set of widely used non-Java clients", among them librdkafka, franz-go, confluent-kafka-go, Sarama, kafka-python, confluent-kafka-python and KafkaJS ([Redpanda docs](https://docs.redpanda.com/current/develop/kafka-clients/)). It lists its exceptions: for example, it "does not implement the server-side portion of KIP-890", so Kafka 4.x clients fall back to the original transaction protocol. Everything in this module applies to it; [[redpanda-compared]] runs it.
- **Redis Streams** need no Kafka-style client: any Redis client sends `XADD` and `XREADGROUP`, so the stream code lives next to the rest of an application's Redis use.
- **The cloud services** come with the provider's SDK. Kinesis has the AWS SDKs plus the Kinesis Client Library, "a standalone Java software library" that does for Kinesis what a consumer group does for Kafka, balancing shards over workers and checkpointing; other languages use it through the "MultiLangDaemon" ([KCL](https://docs.aws.amazon.com/streams/latest/dev/kcl.html)). Pub/Sub has Google Cloud client libraries for C++, C#, Go, Java, Node.js, PHP, Python, Ruby and Rust ([Pub/Sub](https://docs.cloud.google.com/pubsub/docs/reference/libraries)). Azure Event Hubs has the Azure SDK over AMQP and also "an Apache Kafka endpoint", in the standard, premium and dedicated tiers, for "Apache Kafka version 1.0 and later" clients, with Kafka Streams and transactions in preview on premium and dedicated, and Kafka compression only on premium and dedicated, with `gzip` the one codec ([Event Hubs](https://learn.microsoft.com/en-us/azure/event-hubs/azure-event-hubs-apache-kafka-overview)). Amazon MSK and Confluent Cloud run Kafka itself, so they use Kafka clients unchanged.

When you would pick each, for this problem:

- **Kafka or Redpanda** when you want one protocol with clients in every language and accept checking each client's version and defaults.
- **RabbitMQ** when you want clients maintained by the broker's own team and a standard protocol (AMQP 1.0) that other brokers speak too.
- **NATS** when small, project-maintained clients in many languages matter, including embedded and edge targets.
- **Pulsar** when its official clients cover your languages and you want one feature matrix to check against.
- **A cloud service** when the provider's SDK is already in your stack; **Event Hubs' Kafka endpoint** when you want to keep Kafka clients without running Kafka, within its feature limits.

## Practice

```quiz
id: cc-apiversions
question: A 4.4 Java client connects to a 3.7 broker. How do they agree on which version of Produce to use?
options:
  - The client refuses; versions must match
  - The broker upgrades the client
  - text: The client sends ApiVersions first and then uses the highest Produce version both support
    correct: true
  - They always use version 0
explain: Every request is versioned, and ApiVersions tells the client each range the broker accepts.
```

```quiz
id: cc-kip896
question: What did KIP-896 change in Kafka 4.0?
options:
  - It removed the Java client's old APIs
  - text: It removed old protocol API versions, so clients older than 2.1 (and old non-Java clients) can no longer talk to the broker
    correct: true
  - It removed ZooKeeper
  - It made KIP-848 the default
explain: For each API, brokers keep the newest version Kafka 2.1 supported and every later one, plus a few older ones clients still need; a removed version fails with UNSUPPORTED_VERSION.
```

```quiz
id: cc-kafkajs
question: Which statement about KafkaJS is true today?
options:
  - It is deprecated and no longer works with Kafka 4
  - It is actively developed and supports KIP-848
  - text: Its last release is 2.2.4 (February 2023) with little activity since; it is not deprecated and still works within the protocol versions it knows
    correct: true
  - It was merged into the Apache Kafka project
explain: The usual migration path is @confluentinc/kafka-javascript and its KafkaJS-compatible API.
```

```quiz
id: cc-migrate
question: What does a KafkaJS program change first to run on @confluentinc/kafka-javascript?
options:
  - It rewrites every send() call
  - text: It imports Kafka from the package's KafkaJS export and wraps its KafkaJS options in a kafkaJS block
    correct: true
  - It switches to the librdkafka-style API only
  - Nothing; the packages are the same
explain: Further changes, such as moving acks and compression to the config, are reported by informative errors.
```

```quiz
id: cc-redpanda
question: How do applications talk to Redpanda?
options:
  - With Redpanda's own client libraries
  - Over AMQP 1.0
  - text: With ordinary Kafka clients, since Redpanda speaks the Kafka protocol
    correct: true
  - Only through its HTTP proxy
explain: Redpanda validates a set of Kafka clients and lists the features it handles differently.
```

```task
id: cc-compat
title: Write down what your clients and broker speak
goal: |
  Write `~/lab/clients/compat.txt` with two lines:

  - line 1: `librdkafka ` followed by the librdkafka version kcat on this node is built on, as `kcat -V` reports it, for example `librdkafka 2.6.1`;
  - line 2: `Produce ` followed by the lowest and highest Produce version the broker on `localhost:9092` advertises, separated by a space, for example `Produce 1 9`, read with `kafka-cluster.sh api-versions`.

  Take both from the commands, not from this lesson's text.
folder: /home/learner/lab/clients
setup: |
  mkdir -p /home/learner/lab/clients
  rm -f /home/learner/lab/clients/compat.txt
hints:
  - "`kcat -V | grep -o 'librdkafka [0-9.]*'` prints the first line as it should be written."
  - "`kafka-cluster.sh api-versions --bootstrap-server localhost:9092 | grep 'Produce(0)'` shows the range as `Produce(0): MIN to MAX`."
checks:
  - name: line 1 is the librdkafka version kcat uses
    run: |
      v=$(kcat -V 2>&1 | grep -o 'librdkafka [0-9][0-9.]*' | head -1)
      [ -n "$v" ] && [ "$(sed -n 1p /home/learner/lab/clients/compat.txt)" = "$v" ] && echo ok || echo wrong
    expect: "ok"
  - name: line 2 is the broker's Produce version range
    run: |
      r=$(kafka-cluster.sh api-versions --bootstrap-server localhost:9092 2>/dev/null | sed -n 's/.*Produce(0): \([0-9]*\) to \([0-9]*\).*/\1 \2/p' | head -1)
      [ -n "$r" ] && [ "$(sed -n 2p /home/learner/lab/clients/compat.txt)" = "Produce $r" ] && echo ok || echo wrong
    expect: "ok"
solution: |
  mkdir -p ~/lab/clients
  v=$(kcat -V | grep -o 'librdkafka [0-9][0-9.]*' | head -1)
  r=$(kafka-cluster.sh api-versions --bootstrap-server localhost:9092 | sed -n 's/.*Produce(0): \([0-9]*\) to \([0-9]*\).*/\1 \2/p' | head -1)
  printf '%s\nProduce %s\n' "$v" "$r" > ~/lab/clients/compat.txt
  cat ~/lab/clients/compat.txt
```
