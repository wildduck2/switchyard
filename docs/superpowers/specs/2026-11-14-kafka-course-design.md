# Kafka course: design

**Status:** approved 2026-11-14
**Date:** 2026-11-14
**Kind:** a new Switchyard course, `courses/kafka`
**Research notes:** `~/switchyard-backups/helpers/kafka/research.md` (five passes over the official docs and the
best outside sources, with URLs)

## Intent and why

The user asked for a Kafka course that does more than teach Kafka: all along it shows how other messaging and
streaming products solve the same problem, so a learner knows what Kafka is good at, where something else fits
better, and why. It is a Kafka course first. About 80% is Kafka; the rest is the comparison thread.

Someone who finishes it can run Kafka, write producers and consumers that do not lose or duplicate data by
accident, operate a cluster, build pipelines with Connect and Streams, and choose between Kafka, RabbitMQ, NATS,
Redpanda, Pulsar and the cloud services for a given job, with reasons.

## Goals

- Cover 100% of the Apache Kafka 4.4 documentation at kafka.apache.org/44: getting started, APIs, every
  configuration page, design, implementation, operations, security, Connect and Streams. A coverage file maps each
  docs page and each of the 44 `bin/` tools to the lesson that owns it, and the plan is not done while one is
  unmapped.
- Teach Kafka as it is in 4.x: KRaft only, the new consumer protocol (KIP-848), share groups (queues for Kafka,
  GA in 4.2, dead-letter queues in 4.4), eligible leader replicas, tiered storage.
- **The comparison thread.** Every module from Part 2 on ends with a "How others do it" section: the same problem
  in RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis Streams and the cloud services, with a short table and a
  "when you would pick it" line. Part 9 then runs the alternatives hands-on, side by side with Kafka.
- Run real comparisons: the same scenario (a work queue, a fan-out, a replay, a poison message, a broker failure)
  on Kafka, RabbitMQ, NATS JetStream and Redpanda in the sandbox, with captured output from each.
- The house standard: every command, field and output explained with real captured output; every task verified in
  a node; every module an exam; checks that assert invariants and wait for readiness.

## Non-goals

- Not ZooKeeper. Kafka 4 removed it. One lesson explains what it did and how clusters migrated (zk2kraft), so a
  learner can read older material.
- Not Confluent Platform's paid features. Confluent Cloud, Kora and Tableflow are covered in the cloud lesson as
  what a managed service adds.
- Not Pulsar, Kinesis, SQS, Pub/Sub, Event Hubs or Service Bus hands-on. Pulsar standalone does not fit a 2 GB node,
  and the cloud services need accounts (LocalStack now needs an auth token too). They are taught from their docs,
  with the limits and semantics a learner needs to compare.
- Not a Java course. Streams lessons write small Java programs compiled with `javac` against the jars Kafka ships,
  and explain every line; the client lessons use TypeScript.
- Not System Design's theory (event sourcing and CQRS as ideas, consistency models). Where System Design covers an
  idea, the Kafka lesson links to it and teaches the Kafka mechanics.

## Anti-goals

- Vendor talk taken at face value. Benchmarks and "X vs Kafka" pages from Redpanda, Confluent, StreamNative or
  Synadia are named as vendor sources wherever cited. Claims we can show, we show.
- A config reference read aloud. Each setting appears where its behaviour is shown.
- Flaky grading. Rebalances, elections, lag and retention are timing-sensitive; checks wait for state, never sleep.
- Freezing the user's Mac (see Resource limits).

## Decisions (my calls, for review)

- **Version: Apache Kafka 4.4.0** (2026-10-22), from the official binary tarball `kafka_2.13-4.4.0.tgz` (129 MB,
  pure JVM, amd64 and arm64), verified by its SHA-512. Java: OpenJDK 21 headless from Ubuntu (17, 21 and 25 are
  supported; 25 is recommended but 21 is the safer Ubuntu package; the spike decides).
- **Sandbox: a `kafka` add-on on the Linux profile**, running on the node, no Docker. It carries the JRE, Kafka
  under `/opt/kafka`, `kcat`, and a lab helper `klab` (like the Redis course's `rlab`) that starts a single combined
  node, a three-node KRaft cluster as processes on one node, Connect, and a schema registry, each with a small heap,
  and stops and resets them.
- **Comparison add-ons:** `rabbitmq` (RabbitMQ 4.x from Team RabbitMQ's apt repo, quorum WAL lowered), `nats`
  (nats-server and the `nats` CLI, single binaries), `redpanda` (dev mode, `--smp 1 --memory 512M`). Each module
  that needs one lists it, and only one runs beside Kafka at a time.
- **Schema registry: Apicurio Registry or Karapace** (Apache 2.0), whichever the spike finds lighter offline;
  Confluent Schema Registry is explained, not run, because of its licence and size.
- **CDC: Debezium 3.6** on Connect against PostgreSQL from the existing `sql` add-on.
- **Application language: TypeScript with `@confluentinc/kafka-javascript`**, the maintained Node client, in a
  `typescript-kafka` add-on that sorts after `typescript` (add-ons install in name order). One lesson tours the Java,
  Python and Go clients and KafkaJS's status.
- **Where the course stands:** a draft until the whole-course verify is green, then published once.

## Resource limits (from the user)

The Mac is slow, has 16 GB of RAM and about 18 GB free, the Docker VM has about 2 GB, and the user works on other
things at the same time. So:

- Writing agents (at most 3 at once, by the user's request) only write lesson files. They never run Docker.
- Only the lead runs captures, one node at a time. No second Docker daemon, ever.
- Every broker runs with `KAFKA_HEAP_OPTS="-Xmx256m -Xms256m"` or less; the spike measures a single node, a
  three-node cluster, and Kafka plus one comparison broker, and the plan fixes the heaps from those numbers.
- Before each capture batch: Mac free disk must be over 8 GB and memory pressure normal, or work pauses.

## The module map

About 44 modules in 10 parts, about 200 lessons. Counts are estimates; the plan fixes them.

**Part 1 – Foundations**
1. what-event-streaming-is: logs versus queues, Kafka's origin at LinkedIn, the landscape at a glance (the first
   comparison map, which later modules fill in)
2. installing-kafka: the tarball, Java, KRaft formatting, a single combined node, the files on disk
3. first-steps: topics, the console producer and consumer, offsets, `--from-beginning`
4. topics-partitions-and-offsets: keys, partitions, ordering per partition, partition count
5. the-log-on-disk: segments, indexes, `kafka-dump-log.sh`, retention by time and size

**Part 2 – Producers**
6. producer-basics: serializers, the partitioner, batching, `linger.ms`, compression
7. delivery-guarantees: acks, retries, `min.insync.replicas`, idempotence, ordering under retries
8. transactions-and-exactly-once: transactional producers, read_committed, the scope of EOS, Jepsen's findings

**Part 3 – Consumers**
9. consumer-groups: assignment, committing offsets, lag, `kafka-consumer-groups.sh`
10. rebalancing: the classic protocol, cooperative rebalancing, KIP-848, static membership
11. consumer-patterns: at-least-once, idempotent consumers, retries, retry and dead-letter topics, poison messages
12. share-groups: queues for Kafka, per-message acks, delivery counts, share-group DLQs (4.4), set against
    RabbitMQ and SQS

**Part 4 – Data**
13. serialization-and-schemas: Avro, Protobuf, JSON Schema, a schema registry, compatibility modes
14. compaction-and-tables: log compaction, tombstones, changelog topics
15. retention-and-tiered-storage: retention settings, `kafka-delete-records.sh`, tiered storage and its plugin
16. topic-design: naming, partition counts, keys and skew, several event types per topic

**Part 5 – The cluster**
17. kraft-and-the-controller: controllers, the metadata log, `kafka-metadata-quorum.sh`, the metadata shell,
    dynamic quorums, what ZooKeeper did
18. replication-and-isr: leaders, followers, ISR, high watermark, leader epochs, eligible leader replicas
19. a-three-node-cluster: building one, killing a broker, elections, unclean election
20. reassignment-and-scaling: adding brokers, `kafka-reassign-partitions.sh`, leader election, rack awareness
21. geo-replication: MirrorMaker 2, offset translation, active-passive and active-active

**Part 6 – Integration**
22. kafka-connect: workers, connectors, tasks, converters, SMTs, standalone and distributed, the REST API
23. change-data-capture: Debezium on PostgreSQL, the outbox pattern
24. kafka-streams-basics: KStream, KTable, the DSL, a topology in Java
25. streams-state-and-windows: state stores, windows, joins, exactly_once_v2, interactive queries
26. stream-processing-landscape: Flink, Spark Structured Streaming, ksqlDB, compared

**Part 7 – Applications**
27. node-clients: `@confluentinc/kafka-javascript` producer, consumer, admin, errors
28. other-clients: the Java client, librdkafka, Python and Go, KafkaJS's status, kcat
29. testing-kafka-apps: test containers vs an embedded broker, verifiable producer and consumer

**Part 8 – Operations**
30. security: listeners, TLS, SASL/SCRAM, ACLs, delegation tokens
31. configuration-and-tuning: broker, topic, producer and consumer settings that matter, quotas
32. monitoring: JMX metrics, lag, client metrics (KIP-714), the JMX exporter
33. performance-testing: the perf-test tools, end-to-end latency, Trogdor
34. upgrades-and-features: `kafka-features.sh`, metadata versions, rolling upgrades
35. troubleshooting: under-replicated partitions, stuck consumers, full disks, the tools that find them

**Part 9 – The landscape (hands-on comparisons)**
36. rabbitmq-compared: exchanges and queues, quorum queues, RabbitMQ streams, the same scenarios on both
37. nats-jetstream-compared: subjects, streams, consumers, KV, the same scenarios
38. redpanda-compared: the Kafka API without the JVM, `rpk`, Raft per partition, the benchmark argument
39. pulsar-and-the-rest: Pulsar's broker/BookKeeper split and subscriptions, Redis Streams (link to Redis), Artemis,
    ZeroMQ
40. cloud-services-compared: Kinesis, SQS and SNS, EventBridge, Pub/Sub, Event Hubs, Service Bus, MSK, Confluent
    Cloud, Aiven
41. diskless-kafka: object storage designs, WarpStream, AutoMQ, Bufstream, Redpanda Cloud Topics, KIP-1150
42. choosing-a-platform: a decision guide across everything, with worked cases

**Part 10 – Patterns and capstone**
43. event-driven-patterns: event notification, event-carried state, event sourcing, CQRS, choreography, request-reply
    and why it fights the log
44. capstone: an order pipeline end to end (CDC in, Streams in the middle, a share-group worker, a sink out), then
    a broker failure drill

## Coverage

`courses/kafka/coverage.md` maps every page under kafka.apache.org/44 and every `bin/` script to its owner lesson,
and every comparison product to the lessons that compare it. The existing `tools/coverage.ts` is extended if needed.

## Constraints from the house rules

- The sandbox is shared with other sessions; long verify runs are asked about first.
- Checks need no internet, assert invariants, wait for readiness, never grep values that vary.
- Typed solutions never open an editor or pager, never `export`, never wait at a prompt.
- No real usernames, paths, tokens, or Docker 172.x addresses in lessons; 192.0.2.x in examples.
- No Claude attribution in commits or PRs.

## Settled after the builder check (my calls)

- **Comparison sections are written from the products' docs** in Parts 2 to 8: prose and a table with links, no
  second broker. Captured side-by-side output belongs to Part 9, where the comparison add-on runs. A Part 2 to 8
  section may reuse a Part 9 capture by linking to it.
- **No Docker in the node.** Testing lessons use a `klab` single node instead of Testcontainers, which is explained.
  Tiered storage runs with the local-filesystem remote storage Kafka's own tests use, and production plugins
  (Aiven's S3 plugin) are explained. Trogdor's agent and coordinator are Kafka classes and run from `bin/`.
- **Assumed level:** the Linux course's shell basics; Part 7 assumes the TypeScript course's level and teaches only
  the client.
- **System Design is not on main yet**, so the course links to no System Design module. Where an idea needs
  background (event sourcing, CQRS), the lesson gives a short explainer of its own.
- **Redpanda** is installed at add-on install time from Redpanda's own apt repository, not shipped in the repo, and
  used under its Community Edition licence, which the Redpanda lesson explains. The schema-registry choice is about
  size and an open licence, not a rule against source-available software.
- **Topologies that might not fit in the Docker VM's 2 GB** (two clusters for MirrorMaker 2, the capstone, Kafka
  beside a comparison broker): the spike measures them. If one does not fit, the order is: smaller heaps, then
  spreading over the sandbox's extra nodes (up to 3), then a smaller scenario. The Docker VM's memory is not raised
  (the user approved the design without asking for more).

## Left to the builder

- The exact lesson split and names inside each module.
- How `klab` starts the topologies, as long as a reset returns every lesson to one clean node.
- Which schema registry and which Java version, decided by the spike.

## Calls I made (for review)

1. Kafka 4.4.0 from the official tarball, on the node, no Docker.
2. Hands-on comparisons with RabbitMQ, NATS JetStream and Redpanda; Pulsar and the cloud services from their docs.
3. A "How others do it" section in every module from Part 2 on, plus Part 9.
4. TypeScript with `@confluentinc/kafka-javascript`; Streams in small Java programs.
5. Apicurio or Karapace as the schema registry; Debezium on the `sql` add-on's PostgreSQL.
6. About 44 modules in 10 parts.
7. At most 3 writing agents at once, no Docker in agents, heaps capped, resource checks before captures.

## Findings (spike, 2026-11-14)

- **Java: OpenJDK 25.0.4.1** (`openjdk-25-jre-headless` from Ubuntu 26.04), the version Kafka recommends.
- **Kafka 4.4.0** tarball: SHA-512 matches the published `.sha512`; 135 MB unpacked under `/opt/kafka_2.13-4.4.0`.
- **Memory, measured in a 2 GB node on the shared Docker VM** (about 1.2 GB available at the start):
  - one combined node, 256 MB heap, 20,000 records: 423 MB RSS;
  - three combined nodes (static voters `controller.quorum.voters`), 192 MB heap each, a 6-partition RF-3 topic:
    1,125 MB RSS in all, 354 MB left;
  - 192 MB heap with `-XX:+UseSerialGC` fails at start with `OutOfMemoryError: Java heap space` in LogManager, so
    the default collector stays and 192 MB is the floor.
- **Heaps fixed:** single node 256 MB; cluster nodes 192 MB; Connect, MirrorMaker 2 and Streams apps 192 MB or less.
  A three-node cluster runs alone, with no comparison broker or Connect beside it. MirrorMaker 2 uses two single-node
  clusters at 192 MB plus a 192 MB MirrorMaker. The capstone uses one Kafka node, not a cluster, and its failure
  drill stops Connect and the worker, not a broker. Each of these is re-measured when its module is captured.
- **Capture nodes** run from `sy-kafka-base:758d`, an unlabelled export of the current sandbox image.
