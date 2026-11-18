# What of Kafka this course covers

Every page of the Apache Kafka 4.4 documentation under `https://kafka.apache.org/44/` (written here without that
prefix), and every script in Kafka 4.4.0's `bin/`, goes to the lesson that teaches it, or says why the course leaves
it out. A row ending in `*` answers for every page under it. The last table lists each product the course compares
with Kafka and every lesson that names it. `bun tools/coverage.ts check <module>` lists the pages and scripts a
module's lessons never mention, `pages` and `tools` refuse a page or a script with no row, and `lint <module>`
refuses a console consumer or a wait loop with no bound, a check that sleeps instead of polling, and a typed solution
that would hang the terminal.

## Docs pages

| Page | Lesson or exclusion |
| --- | --- |
| `apis` | `other-clients/java-producer-and-consumer` |
| `apis/internal-api-checker` | out of scope: a build tool that scans an application's compiled classes for Kafka's non-public APIs |
| `configuration` | out of scope: the section's index, a list of its pages |
| `configuration/admin-configs` | `other-clients/java-admin-and-config` |
| `configuration/broker-configs` | `configuration-and-tuning/broker-settings-that-matter` |
| `configuration/configuration-providers` | `configuration-and-tuning/config-providers-and-secrets` |
| `configuration/consumer-configs` | `consumer-groups/how-a-consumer-reads` |
| `configuration/group-configs` | `share-groups/running-share-groups` |
| `configuration/kafka-connect-configs` | `kafka-connect/what-connect-is` |
| `configuration/kafka-streams-configs` | `consumer-patterns/poison-messages` |
| `configuration/mirrormaker-configs` | `geo-replication/mirrormaker-2-architecture` |
| `configuration/producer-configs` | `producer-basics/how-a-producer-sends` |
| `configuration/system-properties` | `configuration-and-tuning/config-providers-and-secrets` |
| `configuration/tiered-storage-configs` | `retention-and-tiered-storage/configuring-tiered-storage` |
| `configuration/topic-configs` | `topic-design/topic-configs-as-design` |
| `design` | out of scope: the section's index, a list of its pages |
| `design/design` | `the-log-on-disk/why-kafka-is-fast` |
| `design/protocol` | `other-clients/choosing-a-client` |
| `getting-started` | out of scope: the section's index, a list of its pages |
| `getting-started/compatibility` | `upgrades-and-features/the-upgrade-procedure` |
| `getting-started/docker` | `testing-kafka-apps/integration-tests-against-a-broker` |
| `getting-started/ecosystem` | `what-event-streaming-is/where-kafka-came-from` |
| `getting-started/introduction` | `what-event-streaming-is/events-and-logs` |
| `getting-started/quickstart` | `installing-kafka/what-is-installed` |
| `getting-started/upgrade` | `upgrades-and-features/the-upgrade-procedure` |
| `getting-started/uses` | `what-event-streaming-is/when-to-use-kafka` |
| `getting-started/zk2kraft` | `kraft-and-the-controller/controllers-and-zookeeper` |
| `implementation` | out of scope: the section's index, a list of its pages |
| `implementation/distribution` | `consumer-groups/committing-offsets` |
| `implementation/log` | `the-log-on-disk/segments-and-rolling` |
| `implementation/message-format` | `the-log-on-disk/reading-segments` |
| `implementation/messages` | `producer-basics/serializers-and-record-shape` |
| `implementation/network-layer` | `the-log-on-disk/why-kafka-is-fast` |
| `kafka-connect` | out of scope: the section's index, a list of its pages |
| `kafka-connect/administration` | `kafka-connect/distributed-mode-and-errors` |
| `kafka-connect/connector-development-guide` | `kafka-connect/what-connect-is` |
| `kafka-connect/overview` | `kafka-connect/what-connect-is` |
| `kafka-connect/user-guide` | `kafka-connect/standalone-mode` |
| `operations` | out of scope: the section's index, a list of its pages |
| `operations/basic-kafka-operations` | `reassignment-and-scaling/reassigning-partitions` |
| `operations/consumer-rebalance-protocol` | `rebalancing/the-consumer-protocol` |
| `operations/datacenters` | `geo-replication/why-replicate-between-clusters` |
| `operations/eligible-leader-replicas` | `replication-and-isr/eligible-leader-replicas` |
| `operations/geo-replication-cross-cluster-data-mirroring` | `geo-replication/mirrormaker-2-architecture` |
| `operations/hardware-and-os` | `configuration-and-tuning/the-os-and-the-jvm` |
| `operations/java-version` | `configuration-and-tuning/the-os-and-the-jvm` |
| `operations/kraft` | `kraft-and-the-controller/dynamic-quorums` |
| `operations/monitoring` | `monitoring/metrics-and-jmx` |
| `operations/multi-tenancy` | `topic-design/naming-topics` |
| `operations/tiered-storage` | `retention-and-tiered-storage/how-tiered-storage-works` |
| `operations/transaction-protocol` | `transactions-and-exactly-once/fencing-and-epochs` |
| `security` | out of scope: the section's index, a list of its pages |
| `security/authentication-using-sasl` | `security/sasl-scram` |
| `security/authorization-and-acls` | `security/acls` |
| `security/encryption-and-authentication-using-ssl` | `security/tls-encryption` |
| `security/incorporating-security-features-in-a-running-cluster` | `security/delegation-tokens-and-the-security-model` |
| `security/listener-configuration` | `security/listeners-and-protocols` |
| `security/security-model` | `security/delegation-tokens-and-the-security-model` |
| `security/security-model-connect` | `security/delegation-tokens-and-the-security-model` |
| `security/security-model-streams` | `security/delegation-tokens-and-the-security-model` |
| `security/security-overview` | `security/listeners-and-protocols` |
| `streams` | out of scope: the section's index, a list of its pages |
| `streams/architecture` | `kafka-streams-basics/topology-and-operations` |
| `streams/core-concepts` | `kafka-streams-basics/what-kafka-streams-is` |
| `streams/developer-guide` | out of scope: the section's index, a list of its pages |
| `streams/developer-guide/app-reset-tool` | `kafka-streams-basics/topology-and-operations` |
| `streams/developer-guide/config-streams` | `kafka-streams-basics/the-first-application` |
| `streams/developer-guide/datatypes` | `kafka-streams-basics/stateless-operations` |
| `streams/developer-guide/dsl-api` | `kafka-streams-basics/stateless-operations` |
| `streams/developer-guide/dsl-topology-naming` | `kafka-streams-basics/topology-and-operations` |
| `streams/developer-guide/interactive-queries` | `streams-state-and-windows/interactive-queries` |
| `streams/developer-guide/kafka-streams-group-sh` | `kafka-streams-basics/topology-and-operations` |
| `streams/developer-guide/manage-topics` | `kafka-streams-basics/the-first-application` |
| `streams/developer-guide/memory-mgmt` | `streams-state-and-windows/state-stores` |
| `streams/developer-guide/processor-api` | out of scope: writing processors by hand; the course builds topologies with the DSL, what-kafka-streams-is names the Processor API and stateless-operations its process() hooks |
| `streams/developer-guide/running-app` | `kafka-streams-basics/topology-and-operations` |
| `streams/developer-guide/scala-migration` | out of scope: moving off the Scala DSL, deprecated in 4.3; what-kafka-streams-is names it |
| `streams/developer-guide/security` | `security/delegation-tokens-and-the-security-model` |
| `streams/developer-guide/streams-rebalance-protocol` | `kafka-streams-basics/topology-and-operations` |
| `streams/developer-guide/testing` | `testing-kafka-apps/testing-streams-topologies` |
| `streams/developer-guide/topology-description-plugin` | `kafka-streams-basics/topology-and-operations` |
| `streams/developer-guide/write-streams-app` | `kafka-streams-basics/what-kafka-streams-is` |
| `streams/introduction` | `kafka-streams-basics/what-kafka-streams-is` |
| `streams/quickstart` | `kafka-streams-basics/the-first-application` |
| `streams/tutorial` | `kafka-streams-basics/the-first-application` |
| `streams/upgrade-guide` | `kafka-streams-basics/topology-and-operations` |

## Tools

| Script | Lesson or exclusion |
| --- | --- |
| `connect-distributed.sh` | `kafka-connect/distributed-mode-and-errors` |
| `connect-internal-topics.sh` | `kafka-connect/distributed-mode-and-errors` |
| `connect-mirror-maker.sh` | `geo-replication/mirrormaker-2-architecture` |
| `connect-plugin-path.sh` | `kafka-connect/what-connect-is` |
| `connect-standalone.sh` | `kafka-connect/standalone-mode` |
| `kafka-acls.sh` | `security/acls` |
| `kafka-broker-api-versions.sh` | `installing-kafka/admin-tools-first-look` |
| `kafka-client-metrics.sh` | `monitoring/client-metrics` |
| `kafka-cluster.sh` | `installing-kafka/admin-tools-first-look` |
| `kafka-configs.sh` | `configuration-and-tuning/how-configuration-works` |
| `kafka-console-consumer.sh` | `first-steps/consuming-from-the-console` |
| `kafka-console-producer.sh` | `first-steps/producing-from-the-console` |
| `kafka-console-share-consumer.sh` | `share-groups/running-share-groups` |
| `kafka-consumer-groups.sh` | `consumer-groups/reading-lag` |
| `kafka-consumer-perf-test.sh` | `performance-testing/consumer-perf-tests` |
| `kafka-delegation-tokens.sh` | `security/delegation-tokens-and-the-security-model` |
| `kafka-delete-records.sh` | `retention-and-tiered-storage/deleting-records` |
| `kafka-dump-log.sh` | `the-log-on-disk/reading-segments` |
| `kafka-e2e-latency.sh` | `performance-testing/end-to-end-latency` |
| `kafka-features.sh` | `upgrades-and-features/kafka-features-in-depth` |
| `kafka-get-offsets.sh` | `first-steps/offsets` |
| `kafka-groups.sh` | `consumer-groups/reading-lag` |
| `kafka-jmx.sh` | `monitoring/metrics-and-jmx` |
| `kafka-leader-election.sh` | `a-three-node-cluster/leader-elections` |
| `kafka-log-dirs.sh` | `troubleshooting/disks-and-log-directories` |
| `kafka-metadata-quorum.sh` | `kraft-and-the-controller/the-raft-quorum` |
| `kafka-metadata-shell.sh` | `kraft-and-the-controller/the-metadata-log` |
| `kafka-producer-perf-test.sh` | `performance-testing/producer-perf-test` |
| `kafka-reassign-partitions.sh` | `reassignment-and-scaling/reassigning-partitions` |
| `kafka-replica-verification.sh` | out of scope: deprecated (it says so when run) and may be removed; replication-and-isr compares replicas with kafka-log-dirs.sh and the ISR |
| `kafka-run-class.sh` | `installing-kafka/starting-and-stopping` |
| `kafka-server-start.sh` | `installing-kafka/starting-and-stopping` |
| `kafka-server-stop.sh` | `installing-kafka/starting-and-stopping` |
| `kafka-share-consumer-perf-test.sh` | `performance-testing/consumer-perf-tests` |
| `kafka-share-groups.sh` | `share-groups/operating-share-groups` |
| `kafka-storage.sh` | `installing-kafka/kraft-and-formatting` |
| `kafka-streams-application-reset.sh` | `kafka-streams-basics/topology-and-operations` |
| `kafka-streams-groups.sh` | `kafka-streams-basics/topology-and-operations` |
| `kafka-topics.sh` | `first-steps/creating-topics` |
| `kafka-transactions.sh` | `transactions-and-exactly-once/operating-transactions` |
| `kafka-verifiable-consumer.sh` | `testing-kafka-apps/system-checks-with-kafka-tools` |
| `kafka-verifiable-producer.sh` | `testing-kafka-apps/system-checks-with-kafka-tools` |
| `kafka-verifiable-share-consumer.sh` | `share-groups/acknowledgement-and-delivery` |
| `trogdor.sh` | `performance-testing/trogdor` |

## Comparison products

A lesson is listed when it names the product, in course order.

| Product | Lessons that compare it |
| --- | --- |
| RabbitMQ | `what-event-streaming-is/queues-and-logs`, `what-event-streaming-is/the-landscape`, `what-event-streaming-is/when-to-use-kafka`, `producer-basics/the-producer-in-code`, `delivery-guarantees/delivery-semantics`, `transactions-and-exactly-once/what-exactly-once-covers`, `consumer-groups/moving-and-deleting-offsets`, `rebalancing/static-membership`, `consumer-patterns/poison-messages`, `share-groups/acknowledgement-and-delivery`, `share-groups/share-group-dead-letter-queues`, `serialization-and-schemas/compatibility-and-evolution`, `compaction-and-tables/designing-compacted-topics`, `retention-and-tiered-storage/tiered-storage-in-production`, `topic-design/topic-configs-as-design`, `kraft-and-the-controller/controllers-and-zookeeper`, `replication-and-isr/unclean-leader-election`, `a-three-node-cluster/unclean-leader-election`, `reassignment-and-scaling/draining-and-auto-balancing`, `geo-replication/topologies-and-alternatives`, `kafka-connect/distributed-mode-and-errors`, `change-data-capture/cdc-design`, `kafka-streams-basics/topology-and-operations`, `streams-state-and-windows/interactive-queries`, `node-clients/a-small-service`, `other-clients/choosing-a-client`, `testing-kafka-apps/integration-tests-against-a-broker`, `testing-kafka-apps/testing-failure-modes`, `security/delegation-tokens-and-the-security-model`, `configuration-and-tuning/the-os-and-the-jvm`, `monitoring/the-monitoring-stack`, `performance-testing/benchmarking-method`, `performance-testing/trogdor`, `upgrades-and-features/planning-upgrades`, `troubleshooting/an-incident-checklist`, `rabbitmq-compared/two-models`, `rabbitmq-compared/routing`, `rabbitmq-compared/work-queues`, `rabbitmq-compared/quorum-queues-and-dead-letters`, `rabbitmq-compared/streams-and-replay`, `nats-jetstream-compared/jetstream-streams`, `nats-jetstream-compared/consumers-and-acknowledgement`, `nats-jetstream-compared/kv-and-object-store`, `pulsar-and-the-rest/artemis`, `pulsar-and-the-rest/zeromq`, `diskless-kafka/products-and-proposals`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/a-decision-flow`, `choosing-a-platform/cases-queues-history-and-the-edge`, `choosing-a-platform/cases-money-clouds-and-bridges`, `event-driven-patterns/request-reply`, `capstone/the-failure-drill` |
| NATS JetStream | `what-event-streaming-is/the-landscape`, `producer-basics/the-producer-in-code`, `delivery-guarantees/delivery-semantics`, `transactions-and-exactly-once/what-exactly-once-covers`, `consumer-groups/moving-and-deleting-offsets`, `rebalancing/static-membership`, `consumer-patterns/poison-messages`, `share-groups/acknowledgement-and-delivery`, `share-groups/share-group-dead-letter-queues`, `serialization-and-schemas/compatibility-and-evolution`, `compaction-and-tables/designing-compacted-topics`, `retention-and-tiered-storage/tiered-storage-in-production`, `topic-design/topic-configs-as-design`, `kraft-and-the-controller/controllers-and-zookeeper`, `replication-and-isr/unclean-leader-election`, `a-three-node-cluster/unclean-leader-election`, `reassignment-and-scaling/draining-and-auto-balancing`, `geo-replication/topologies-and-alternatives`, `kafka-connect/distributed-mode-and-errors`, `change-data-capture/cdc-design`, `kafka-streams-basics/topology-and-operations`, `streams-state-and-windows/interactive-queries`, `node-clients/a-small-service`, `other-clients/choosing-a-client`, `testing-kafka-apps/testing-failure-modes`, `configuration-and-tuning/the-os-and-the-jvm`, `monitoring/the-monitoring-stack`, `performance-testing/trogdor`, `upgrades-and-features/rolling-restart-drill`, `upgrades-and-features/planning-upgrades`, `troubleshooting/an-incident-checklist`, `nats-jetstream-compared/core-nats-and-subjects`, `nats-jetstream-compared/jetstream-streams`, `nats-jetstream-compared/consumers-and-acknowledgement`, `nats-jetstream-compared/exactly-once-publishing`, `nats-jetstream-compared/kv-and-object-store`, `diskless-kafka/products-and-proposals`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/a-decision-flow`, `choosing-a-platform/cases-queues-history-and-the-edge`, `choosing-a-platform/cases-money-clouds-and-bridges`, `event-driven-patterns/request-reply`, `capstone/the-failure-drill` |
| Redpanda | `what-event-streaming-is/the-landscape`, `producer-basics/the-producer-in-code`, `delivery-guarantees/acks`, `delivery-guarantees/delivery-semantics`, `transactions-and-exactly-once/what-exactly-once-covers`, `consumer-groups/moving-and-deleting-offsets`, `rebalancing/static-membership`, `consumer-patterns/poison-messages`, `serialization-and-schemas/compatibility-and-evolution`, `compaction-and-tables/designing-compacted-topics`, `retention-and-tiered-storage/tiered-storage-in-production`, `topic-design/naming-topics`, `topic-design/topic-configs-as-design`, `kraft-and-the-controller/controllers-and-zookeeper`, `replication-and-isr/unclean-leader-election`, `a-three-node-cluster/unclean-leader-election`, `reassignment-and-scaling/draining-and-auto-balancing`, `geo-replication/topologies-and-alternatives`, `kafka-connect/distributed-mode-and-errors`, `kafka-streams-basics/topology-and-operations`, `streams-state-and-windows/interactive-queries`, `stream-processing-landscape/choosing-an-engine`, `node-clients/a-small-service`, `other-clients/choosing-a-client`, `testing-kafka-apps/integration-tests-against-a-broker`, `testing-kafka-apps/testing-failure-modes`, `security/delegation-tokens-and-the-security-model`, `configuration-and-tuning/the-os-and-the-jvm`, `monitoring/consumer-lag-in-depth`, `monitoring/the-monitoring-stack`, `performance-testing/benchmarking-method`, `performance-testing/trogdor`, `upgrades-and-features/rolling-restart-drill`, `upgrades-and-features/planning-upgrades`, `troubleshooting/an-incident-checklist`, `rabbitmq-compared/streams-and-replay`, `nats-jetstream-compared/kv-and-object-store`, `redpanda-compared/what-redpanda-is`, `redpanda-compared/rpk`, `redpanda-compared/the-same-tools-on-both`, `redpanda-compared/replication-and-durability`, `redpanda-compared/the-benchmark-argument`, `cloud-services-compared/managed-kafka-and-choosing`, `diskless-kafka/what-replication-costs`, `diskless-kafka/the-latency-trade`, `diskless-kafka/products-and-proposals`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/a-decision-flow`, `choosing-a-platform/cases-queues-history-and-the-edge`, `choosing-a-platform/cases-money-clouds-and-bridges`, `event-driven-patterns/request-reply`, `capstone/the-failure-drill` |
| Apache Pulsar | `what-event-streaming-is/the-landscape`, `producer-basics/the-producer-in-code`, `delivery-guarantees/delivery-semantics`, `transactions-and-exactly-once/what-exactly-once-covers`, `consumer-groups/moving-and-deleting-offsets`, `rebalancing/static-membership`, `consumer-patterns/poison-messages`, `share-groups/share-group-dead-letter-queues`, `serialization-and-schemas/compatibility-and-evolution`, `compaction-and-tables/designing-compacted-topics`, `retention-and-tiered-storage/tiered-storage-in-production`, `topic-design/topic-configs-as-design`, `kraft-and-the-controller/controllers-and-zookeeper`, `replication-and-isr/unclean-leader-election`, `a-three-node-cluster/unclean-leader-election`, `reassignment-and-scaling/draining-and-auto-balancing`, `geo-replication/topologies-and-alternatives`, `kafka-connect/distributed-mode-and-errors`, `change-data-capture/cdc-design`, `kafka-streams-basics/topology-and-operations`, `streams-state-and-windows/interactive-queries`, `stream-processing-landscape/apache-flink`, `stream-processing-landscape/choosing-an-engine`, `node-clients/a-small-service`, `other-clients/choosing-a-client`, `testing-kafka-apps/testing-failure-modes`, `security/delegation-tokens-and-the-security-model`, `configuration-and-tuning/the-os-and-the-jvm`, `monitoring/the-monitoring-stack`, `performance-testing/trogdor`, `upgrades-and-features/planning-upgrades`, `troubleshooting/an-incident-checklist`, `nats-jetstream-compared/kv-and-object-store`, `pulsar-and-the-rest/pulsar-architecture`, `pulsar-and-the-rest/pulsar-subscriptions`, `pulsar-and-the-rest/redis-streams`, `pulsar-and-the-rest/zeromq`, `diskless-kafka/products-and-proposals`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/a-decision-flow`, `choosing-a-platform/cases-queues-history-and-the-edge`, `choosing-a-platform/cases-money-clouds-and-bridges`, `capstone/the-failure-drill` |
| Redis Streams | `what-event-streaming-is/the-landscape`, `producer-basics/the-producer-in-code`, `delivery-guarantees/delivery-semantics`, `transactions-and-exactly-once/what-exactly-once-covers`, `consumer-groups/moving-and-deleting-offsets`, `rebalancing/static-membership`, `consumer-patterns/poison-messages`, `share-groups/share-group-dead-letter-queues`, `serialization-and-schemas/compatibility-and-evolution`, `compaction-and-tables/designing-compacted-topics`, `retention-and-tiered-storage/tiered-storage-in-production`, `replication-and-isr/unclean-leader-election`, `change-data-capture/cdc-design`, `kafka-streams-basics/topology-and-operations`, `node-clients/a-small-service`, `other-clients/choosing-a-client`, `testing-kafka-apps/testing-failure-modes`, `monitoring/the-monitoring-stack`, `performance-testing/trogdor`, `troubleshooting/an-incident-checklist`, `nats-jetstream-compared/kv-and-object-store`, `pulsar-and-the-rest/redis-streams`, `pulsar-and-the-rest/zeromq`, `diskless-kafka/products-and-proposals`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/a-decision-flow` |
| ActiveMQ Artemis | `pulsar-and-the-rest/artemis`, `pulsar-and-the-rest/zeromq` |
| ZeroMQ | `pulsar-and-the-rest/zeromq` |
| Amazon Kinesis Data Streams | `what-event-streaming-is/queues-and-logs`, `what-event-streaming-is/the-landscape`, `producer-basics/the-producer-in-code`, `delivery-guarantees/delivery-semantics`, `transactions-and-exactly-once/what-exactly-once-covers`, `consumer-groups/moving-and-deleting-offsets`, `rebalancing/static-membership`, `consumer-patterns/poison-messages`, `serialization-and-schemas/compatibility-and-evolution`, `compaction-and-tables/designing-compacted-topics`, `retention-and-tiered-storage/tiered-storage-in-production`, `topic-design/topic-configs-as-design`, `kraft-and-the-controller/controllers-and-zookeeper`, `replication-and-isr/unclean-leader-election`, `a-three-node-cluster/unclean-leader-election`, `reassignment-and-scaling/draining-and-auto-balancing`, `geo-replication/topologies-and-alternatives`, `kafka-connect/distributed-mode-and-errors`, `change-data-capture/cdc-design`, `kafka-streams-basics/topology-and-operations`, `streams-state-and-windows/interactive-queries`, `stream-processing-landscape/apache-flink`, `node-clients/a-small-service`, `other-clients/choosing-a-client`, `testing-kafka-apps/testing-failure-modes`, `security/delegation-tokens-and-the-security-model`, `monitoring/the-monitoring-stack`, `performance-testing/trogdor`, `upgrades-and-features/planning-upgrades`, `cloud-services-compared/the-cloud-landscape`, `cloud-services-compared/kinesis-and-event-hubs`, `cloud-services-compared/pubsub-and-eventbridge`, `cloud-services-compared/managed-kafka-and-choosing`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/a-decision-flow`, `choosing-a-platform/cases-queues-history-and-the-edge`, `choosing-a-platform/cases-money-clouds-and-bridges`, `capstone/the-failure-drill` |
| Amazon SQS | `what-event-streaming-is/queues-and-logs`, `what-event-streaming-is/the-landscape`, `what-event-streaming-is/when-to-use-kafka`, `producer-basics/the-producer-in-code`, `delivery-guarantees/delivery-semantics`, `transactions-and-exactly-once/what-exactly-once-covers`, `consumer-groups/moving-and-deleting-offsets`, `rebalancing/static-membership`, `consumer-patterns/poison-messages`, `share-groups/share-group-dead-letter-queues`, `retention-and-tiered-storage/tiered-storage-in-production`, `a-three-node-cluster/unclean-leader-election`, `kafka-connect/distributed-mode-and-errors`, `change-data-capture/cdc-design`, `node-clients/a-small-service`, `testing-kafka-apps/testing-failure-modes`, `upgrades-and-features/planning-upgrades`, `nats-jetstream-compared/kv-and-object-store`, `cloud-services-compared/the-cloud-landscape`, `cloud-services-compared/queues-and-fan-out`, `cloud-services-compared/pubsub-and-eventbridge`, `cloud-services-compared/managed-kafka-and-choosing`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/a-decision-flow`, `choosing-a-platform/cases-queues-history-and-the-edge`, `choosing-a-platform/cases-money-clouds-and-bridges`, `capstone/the-failure-drill` |
| Amazon SNS | `what-event-streaming-is/the-landscape`, `consumer-groups/moving-and-deleting-offsets`, `consumer-patterns/poison-messages`, `testing-kafka-apps/testing-failure-modes`, `nats-jetstream-compared/kv-and-object-store`, `cloud-services-compared/the-cloud-landscape`, `cloud-services-compared/queues-and-fan-out`, `cloud-services-compared/managed-kafka-and-choosing`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/cases-money-clouds-and-bridges` |
| Amazon EventBridge | `kafka-connect/distributed-mode-and-errors`, `cloud-services-compared/the-cloud-landscape`, `cloud-services-compared/pubsub-and-eventbridge`, `cloud-services-compared/managed-kafka-and-choosing`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/cases-money-clouds-and-bridges` |
| Google Cloud Pub/Sub | `what-event-streaming-is/the-landscape`, `what-event-streaming-is/when-to-use-kafka`, `transactions-and-exactly-once/what-exactly-once-covers`, `consumer-groups/moving-and-deleting-offsets`, `rebalancing/static-membership`, `consumer-patterns/poison-messages`, `share-groups/share-group-dead-letter-queues`, `serialization-and-schemas/compatibility-and-evolution`, `retention-and-tiered-storage/tiered-storage-in-production`, `topic-design/topic-configs-as-design`, `kraft-and-the-controller/controllers-and-zookeeper`, `replication-and-isr/unclean-leader-election`, `a-three-node-cluster/unclean-leader-election`, `geo-replication/topologies-and-alternatives`, `kafka-connect/distributed-mode-and-errors`, `change-data-capture/cdc-design`, `kafka-streams-basics/topology-and-operations`, `node-clients/a-small-service`, `other-clients/choosing-a-client`, `testing-kafka-apps/testing-failure-modes`, `security/delegation-tokens-and-the-security-model`, `monitoring/the-monitoring-stack`, `performance-testing/trogdor`, `upgrades-and-features/planning-upgrades`, `nats-jetstream-compared/kv-and-object-store`, `cloud-services-compared/the-cloud-landscape`, `cloud-services-compared/kinesis-and-event-hubs`, `cloud-services-compared/pubsub-and-eventbridge`, `cloud-services-compared/managed-kafka-and-choosing`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/a-decision-flow`, `choosing-a-platform/cases-queues-history-and-the-edge`, `capstone/the-failure-drill` |
| Azure Event Hubs | `what-event-streaming-is/the-landscape`, `what-event-streaming-is/when-to-use-kafka`, `transactions-and-exactly-once/what-exactly-once-covers`, `rebalancing/static-membership`, `serialization-and-schemas/compatibility-and-evolution`, `compaction-and-tables/designing-compacted-topics`, `retention-and-tiered-storage/tiered-storage-in-production`, `topic-design/keys-and-skew`, `topic-design/topic-configs-as-design`, `replication-and-isr/unclean-leader-election`, `a-three-node-cluster/unclean-leader-election`, `reassignment-and-scaling/draining-and-auto-balancing`, `geo-replication/topologies-and-alternatives`, `kafka-connect/distributed-mode-and-errors`, `change-data-capture/cdc-design`, `kafka-streams-basics/topology-and-operations`, `node-clients/a-small-service`, `other-clients/choosing-a-client`, `testing-kafka-apps/testing-failure-modes`, `security/delegation-tokens-and-the-security-model`, `monitoring/the-monitoring-stack`, `performance-testing/trogdor`, `upgrades-and-features/planning-upgrades`, `rabbitmq-compared/streams-and-replay`, `nats-jetstream-compared/kv-and-object-store`, `redpanda-compared/the-benchmark-argument`, `cloud-services-compared/the-cloud-landscape`, `cloud-services-compared/kinesis-and-event-hubs`, `cloud-services-compared/managed-kafka-and-choosing`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/a-decision-flow`, `choosing-a-platform/cases-queues-history-and-the-edge`, `choosing-a-platform/cases-money-clouds-and-bridges` |
| Azure Service Bus | `what-event-streaming-is/the-landscape`, `what-event-streaming-is/when-to-use-kafka`, `delivery-guarantees/delivery-semantics`, `transactions-and-exactly-once/what-exactly-once-covers`, `consumer-patterns/poison-messages`, `share-groups/share-group-dead-letter-queues`, `a-three-node-cluster/unclean-leader-election`, `nats-jetstream-compared/kv-and-object-store`, `cloud-services-compared/the-cloud-landscape`, `cloud-services-compared/queues-and-fan-out`, `cloud-services-compared/pubsub-and-eventbridge`, `cloud-services-compared/managed-kafka-and-choosing`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/a-decision-flow` |
| Amazon MSK | `what-event-streaming-is/the-landscape`, `serialization-and-schemas/compatibility-and-evolution`, `a-three-node-cluster/unclean-leader-election`, `reassignment-and-scaling/draining-and-auto-balancing`, `geo-replication/offset-translation-and-failover`, `geo-replication/topologies-and-alternatives`, `kafka-connect/distributed-mode-and-errors`, `change-data-capture/cdc-design`, `stream-processing-landscape/choosing-an-engine`, `other-clients/choosing-a-client`, `security/delegation-tokens-and-the-security-model`, `configuration-and-tuning/the-os-and-the-jvm`, `monitoring/consumer-lag-in-depth`, `monitoring/the-monitoring-stack`, `performance-testing/trogdor`, `upgrades-and-features/planning-upgrades`, `troubleshooting/an-incident-checklist`, `redpanda-compared/the-benchmark-argument`, `cloud-services-compared/the-cloud-landscape`, `cloud-services-compared/managed-kafka-and-choosing`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/a-decision-flow`, `choosing-a-platform/cases-money-clouds-and-bridges`, `capstone/the-failure-drill` |
| Confluent Cloud | `what-event-streaming-is/where-kafka-came-from`, `what-event-streaming-is/the-landscape`, `reassignment-and-scaling/draining-and-auto-balancing`, `geo-replication/topologies-and-alternatives`, `kafka-connect/distributed-mode-and-errors`, `change-data-capture/cdc-design`, `stream-processing-landscape/ksqldb-and-streaming-sql`, `stream-processing-landscape/choosing-an-engine`, `other-clients/choosing-a-client`, `configuration-and-tuning/the-os-and-the-jvm`, `upgrades-and-features/planning-upgrades`, `redpanda-compared/the-benchmark-argument`, `cloud-services-compared/the-cloud-landscape`, `cloud-services-compared/managed-kafka-and-choosing`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/a-decision-flow`, `choosing-a-platform/cases-money-clouds-and-bridges` |
| Aiven | `what-event-streaming-is/the-landscape`, `serialization-and-schemas/the-schema-registry`, `retention-and-tiered-storage/tiered-storage-in-production`, `redpanda-compared/replication-and-durability`, `redpanda-compared/the-benchmark-argument`, `cloud-services-compared/the-cloud-landscape`, `cloud-services-compared/queues-and-fan-out`, `cloud-services-compared/managed-kafka-and-choosing`, `diskless-kafka/writing-to-object-storage`, `diskless-kafka/the-latency-trade`, `diskless-kafka/products-and-proposals`, `choosing-a-platform/the-questions-that-decide`, `choosing-a-platform/a-decision-flow`, `choosing-a-platform/cases-money-clouds-and-bridges` |
| WarpStream | `what-event-streaming-is/the-landscape`, `redpanda-compared/the-benchmark-argument`, `diskless-kafka/what-replication-costs`, `diskless-kafka/writing-to-object-storage`, `diskless-kafka/the-latency-trade`, `diskless-kafka/products-and-proposals` |
| AutoMQ | `what-event-streaming-is/the-landscape`, `redpanda-compared/the-benchmark-argument`, `diskless-kafka/what-replication-costs`, `diskless-kafka/writing-to-object-storage`, `diskless-kafka/the-latency-trade`, `diskless-kafka/products-and-proposals` |
| Bufstream | `what-event-streaming-is/the-landscape`, `transactions-and-exactly-once/fencing-and-epochs`, `transactions-and-exactly-once/what-exactly-once-covers`, `redpanda-compared/the-benchmark-argument`, `diskless-kafka/products-and-proposals` |
