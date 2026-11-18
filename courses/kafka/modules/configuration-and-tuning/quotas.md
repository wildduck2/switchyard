---
id: quotas
title: Quotas
summary: "A quota keeps one client from taking a broker away from the others. Set produce and fetch byte-rate quotas per client-id and per user, with defaults and the eight-step order the most specific one is chosen by, see why a short burst passes a quota untouched while a longer run is slowed and shows it in its throttle-time metrics, and meet the request, controller mutation and connection quotas."
minutes: 40
objectives:
  - Explain why a shared cluster needs quotas, and that byte-rate quotas apply per broker
  - Set and remove `producer_byte_rate` and `consumer_byte_rate` for a client-id, a user, a (user, client-id) pair and their defaults with `kafka-configs.sh`
  - Apply the order of precedence to find which quota a connection gets
  - Explain why a short perf test passes a byte-rate quota untouched, catch a produce quota slowing a longer one, and read `produce-throttle-time-*` and `fetch-throttle-time-*`
  - Say what `request_percentage`, `controller_mutation_rate` and `connection_creation_rate` limit, and see a controller mutation quota refuse a topic creation
sources:
  - title: "Design: quotas"
    url: https://kafka.apache.org/44/design/design/#quotas
  - title: "Basic Kafka operations: setting quotas"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Broker configs: quota.window.num, quota.window.size.seconds, controller.quota.window.*"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Monitoring: quota metrics and client throttle-time metrics"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "KIP-599: Throttle create topic, create partition and delete topic operations"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-599%3A+Throttle+Create+Topic%2C+Create+Partition+and+Delete+Topic+Operations
  - title: "Rate.java (windowSize), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/common/metrics/stats/Rate.java
  - title: "TopicCommand.java (retryOnQuotaViolation), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/TopicCommand.java
---

## Why a shared cluster needs them

The design page states the problem: producers and consumers can "produce/consume very high volumes of data or generate requests at a very high rate and thus monopolize broker resources, cause network saturation and generally DOS other clients and the brokers themselves" ([design: quotas](https://kafka.apache.org/44/design/design/#quotas)). A batch job that rereads a topic from the start, or a producer stuck in a retry loop, slows every other team on the cluster. A quota caps one group of clients, so the others keep their share. On a cluster run as a service, it is also how a contract is enforced: this team bought 10 MB/s.

By default there is none: "By default, clients receive an unlimited quota" ([basic operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)).

## What can be limited

| Quota | Entity types | Unit | Limits |
| --- | --- | --- | --- |
| `producer_byte_rate` | `users`, `clients` | bytes per second, per broker | data produced |
| `consumer_byte_rate` | `users`, `clients` | bytes per second, per broker | data fetched |
| `request_percentage` | `users`, `clients` | percent of one thread, per broker | time spent in network and I/O threads |
| `controller_mutation_rate` | `users`, `clients` | partitions per second | partitions created or deleted by `CreateTopics`, `CreatePartitions` and `DeleteTopics` |
| `connection_creation_rate` | `ips` | connections per second | new connections from one IP |

Two details change how you size them.

- **Byte rates are per broker.** "Each group of clients can publish/fetch a maximum of X bytes/sec per broker before clients are throttled." A client writing to partitions led by six brokers can move six times its quota in all. The design page explains the choice: a cluster-wide budget "would require a mechanism to share client quota usage among all the brokers".
- **`request_percentage` counts in threads.** "A quota of n% represents n% of one thread, so the quota is out of a total capacity of ((num.io.threads + num.network.threads) * 100)%." On a broker with the defaults, 8 I/O and 3 network threads, the total is 1100%, and `request_percentage=200` lets a client use two threads' worth. It catches clients that send many cheap requests, such as a consumer with `fetch.max.wait.ms=0` polling an empty topic, which a byte rate never would.

Replication has its own throttles, `leader.replication.throttled.rate` and `follower.replication.throttled.rate`, which [[reassignment-and-scaling]] uses to keep a reassignment from starving clients.

## Who a quota applies to

A quota is set on a **user**, the authenticated principal, a **client-id**, the `client.id` a client chooses, or the pair. "All connections of a quota group share the quota configured for the group": ten producer instances started with the same `client.id` share one budget. Each level also has a default, set with `--entity-default`. For a connection, the broker uses the most specific match, in this order ([design: quotas](https://kafka.apache.org/44/design/design/#quotas)):

1. matching user and client-id quotas
2. matching user and default client-id quotas
3. matching user quota
4. default user and matching client-id quotas
5. default user and default client-id quotas
6. default user quota
7. matching client-id quota
8. default client-id quota

The first one that exists applies, and it applies whole: a user quota of 10 MB/s does not add to a client-id quota of 1 MB/s.

The lab's listener has no authentication, so every client is the same user, `ANONYMOUS`. A client-id quota is the only way to tell clients apart here, and it is also the weakest: anyone can choose any `client.id`, including one with a bigger quota. With authentication ([[security]]), quota users, or (user, client-id) pairs, are the dependable kind.

## A produce quota

Give the client-id `bulk-loader` 1 MiB a second of produce:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name bulk-loader --alter --add-config producer_byte_rate=1048576
Completed updating config for client bulk-loader.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name bulk-loader --describe
Quota configs for client-id 'bulk-loader' are producer_byte_rate=1048576.0
```

- **`--entity-type clients --entity-name bulk-loader`** names the client-id. The tool's confirmation says "client", its describe says "client-id"; both are the same entity.
- **`1048576.0`**: quotas are stored as doubles, so they print with a decimal point.

Now send 30 MB as `bulk-loader`, and the same 30 MB as another client, one run after the other. The perf test's own client-id is `perf-producer-client` unless you set one. The first run takes about half a minute and prints a long stream of warnings:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic loads
Created topic loads.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic loads --num-records 30000 --record-size 1000 --throughput -1 --command-property client.id=bulk-loader --print-metrics | grep -E 'records sent,.*50th|^producer-metrics:produce-throttle-time-(avg|max):'
[2026-11-15 13:33:46,175] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 5 ms until timestamp 1794749626171 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:46,185] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 6 ms until timestamp 1794749626190 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:46,186] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749626198 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:46,198] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1013 ms until timestamp 1794749627211 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:47,214] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1012 ms until timestamp 1794749628226 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:48,229] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1013 ms until timestamp 1794749629242 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:49,244] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1013 ms until timestamp 1794749630257 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:50,262] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1013 ms until timestamp 1794749631274 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:51,277] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1012 ms until timestamp 1794749632288 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:52,290] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1014 ms until timestamp 1794749633304 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:53,310] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1011 ms until timestamp 1794749634320 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,323] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749634334 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,343] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 8 ms until timestamp 1794749634351 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,355] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749634365 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,371] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749634382 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,386] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749634397 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,404] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749634414 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,416] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749634428 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,434] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749634444 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,449] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749634458 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,465] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749634475 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,478] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749634490 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,491] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749634505 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,508] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749634521 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,522] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749634536 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,539] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749634552 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,554] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749634568 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,576] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 7 ms until timestamp 1794749634582 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,586] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749634598 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,603] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749634614 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,620] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749634630 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,633] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749634645 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,649] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749634661 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,664] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749634675 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,678] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749634692 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,693] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749634707 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,710] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749634723 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,725] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749634737 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,739] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 15 ms until timestamp 1794749634754 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,756] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749634769 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,771] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749634785 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,787] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749634800 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,803] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749634816 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,819] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749634832 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,833] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749634847 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,849] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749634861 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,863] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 15 ms until timestamp 1794749634878 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,880] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749634892 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,896] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749634909 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,915] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749634926 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,928] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749634941 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,947] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 9 ms until timestamp 1794749634956 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,957] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749634971 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,974] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749634986 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:54,988] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749635001 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,004] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749635017 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,022] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749635033 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,038] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749635049 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,054] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749635065 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,069] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749635079 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,088] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 9 ms until timestamp 1794749635095 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,105] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 6 ms until timestamp 1794749635111 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,116] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749635127 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,131] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749635142 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,147] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749635159 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,161] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749635172 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,174] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 15 ms until timestamp 1794749635189 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,587] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 2 ms until timestamp 1794749635589 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,594] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749635604 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,604] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749635616 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,620] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749635632 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,636] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749635648 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,650] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749635663 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,667] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749635679 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,683] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749635694 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,699] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749635709 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,715] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749635727 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,730] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749635742 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,748] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749635760 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,758] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749635770 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,775] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749635787 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,791] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749635802 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,809] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749635818 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,823] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749635835 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,836] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749635849 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,855] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749635865 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,869] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749635882 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,887] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749635896 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,898] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749635911 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,917] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749635926 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,929] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749635943 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,949] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749635959 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,959] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749635973 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,979] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749635991 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:55,992] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749636004 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:56,007] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749636019 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:56,023] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749636036 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:56,038] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749636051 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:56,056] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749636069 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:56,074] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749636084 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:56,087] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749636100 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:56,102] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749636114 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:56,119] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749636129 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:56,137] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 9 ms until timestamp 1794749636146 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:56,154] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 8 ms until timestamp 1794749636161 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:56,164] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749636174 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:56,179] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749636190 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:56,993] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749637006 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,008] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749637020 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,024] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749637036 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,060] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 8 ms until timestamp 1794749637067 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,070] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749637082 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,093] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 6 ms until timestamp 1794749637098 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,101] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749637112 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,119] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749637129 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,134] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749637145 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,157] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 4 ms until timestamp 1794749637161 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,164] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749637176 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,182] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749637193 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,788] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 2 ms until timestamp 1794749637790 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,791] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749637805 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,809] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749637822 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,823] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749637837 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,841] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749637853 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,855] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749637868 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,871] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749637883 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,886] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749637900 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,902] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749637914 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,917] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749637930 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,932] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749637945 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,947] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749637961 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,964] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749637975 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,980] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749637992 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:57,996] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749638008 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,015] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749638026 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,028] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749638041 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,042] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749638054 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,057] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749638069 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,074] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749638086 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,087] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749638100 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,103] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749638116 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,118] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749638131 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,134] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749638147 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,149] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749638162 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,166] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749638178 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,180] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749638193 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,195] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749638208 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,211] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749638224 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:58,228] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1010 ms until timestamp 1794749639238 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:59,242] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749639254 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:33:59,258] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1012 ms until timestamp 1794749640269 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:00,272] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1014 ms until timestamp 1794749641285 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:01,289] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1014 ms until timestamp 1794749642303 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:02,308] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1008 ms until timestamp 1794749643316 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:03,318] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1017 ms until timestamp 1794749644334 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:04,338] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 1012 ms until timestamp 1794749645350 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,356] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 8 ms until timestamp 1794749645364 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,365] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 15 ms until timestamp 1794749645379 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,381] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749645394 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,398] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749645410 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,413] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749645426 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,428] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749645441 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,444] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749645458 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,462] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749645472 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,474] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749645488 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,491] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749645503 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,508] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749645520 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,527] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 8 ms until timestamp 1794749645535 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,538] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749645551 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,555] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749645566 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,571] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749645582 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,585] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749645597 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,603] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749645613 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,617] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749645627 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,634] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749645643 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,649] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749645659 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,661] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749645674 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,679] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749645690 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,694] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749645706 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,715] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 7 ms until timestamp 1794749645722 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,723] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749645737 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,738] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749645752 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,756] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749645768 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,772] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749645783 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,786] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749645799 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,804] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749645813 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,819] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749645829 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,835] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749645845 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,848] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749645861 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,863] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749645876 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,878] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749645892 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,895] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749645907 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,911] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749645924 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,925] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749645938 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,942] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749645954 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,955] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749645969 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,970] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 15 ms until timestamp 1794749645985 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:05,988] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749646000 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,004] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749646016 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,018] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749646031 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,034] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749646046 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,050] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749646063 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,066] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749646078 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,089] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 5 ms until timestamp 1794749646094 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,095] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749646109 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,115] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749646128 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,127] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 14 ms until timestamp 1794749646140 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,147] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749646157 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,159] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749646171 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,175] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749646186 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,189] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749646202 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,207] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749646218 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,221] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749646234 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,235] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749646248 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,252] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749646265 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,267] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749646279 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,284] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749646295 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,300] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749646310 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,316] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749646327 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,375] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 6 ms until timestamp 1794749646380 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,389] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 7 ms until timestamp 1794749646396 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,399] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749646411 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,421] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 9 ms until timestamp 1794749646430 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,430] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749646442 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,444] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 15 ms until timestamp 1794749646459 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,464] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749646475 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,477] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749646489 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,492] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749646504 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,508] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 13 ms until timestamp 1794749646520 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,525] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749646535 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,539] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749646551 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,556] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 10 ms until timestamp 1794749646566 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,571] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749646582 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,595] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 3 ms until timestamp 1794749646597 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,603] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 11 ms until timestamp 1794749646614 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,616] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 12 ms until timestamp 1794749646628 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:06,630] WARN [Producer clientId=bulk-loader] Connection to node 1 is throttled for 15 ms until timestamp 1794749646645 (org.apache.kafka.clients.NetworkClient)
30000 records sent, 1101.968851 records/sec (1.05 MB/sec), 11441.70 ms avg latency, 25261.00 ms max latency, 12927 ms 50th, 25028 ms 95th, 25235 ms 99th, 25260 ms 99.9th.
producer-metrics:produce-throttle-time-avg:{client-id=bulk-loader}                 : 9.468
producer-metrics:produce-throttle-time-max:{client-id=bulk-loader}                 : 1017.000

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic loads --num-records 30000 --record-size 1000 --throughput -1 --print-metrics | grep -E 'records sent,.*50th|^producer-metrics:produce-throttle-time-(avg|max):'
30000 records sent, 5556.584553 records/sec (5.30 MB/sec), 2358.48 ms avg latency, 3454.00 ms max latency, 2492 ms 50th, 3404 ms 95th, 3448 ms 99th, 3453 ms 99.9th.
producer-metrics:produce-throttle-time-avg:{client-id=perf-producer-client}                 : 0.000
producer-metrics:produce-throttle-time-max:{client-id=perf-producer-client}                 : 0.000
```

- **`--command-property client.id=bulk-loader`** makes the perf test's producer that client; its warnings and its metric lines name it, `clientId=bulk-loader` and `{client-id=bulk-loader}`.
- **The `WARN` lines** are the producer's network client reporting each delay the broker sent back: "Connection to node 1 is throttled for 1013 ms". They are log lines on standard error, which the pipe into `grep` does not filter. Most are a dozen milliseconds, some about a second; together they are the quota at work. The second run prints none.
- **`produce-throttle-time-avg` and `-max`** are the same thing as metrics, the client's side of a quota: "the average time in ms a request was throttled by a broker" and the maximum ([monitoring](https://kafka.apache.org/44/operations/monitoring/)). For `bulk-loader` they are 9.468 ms and 1017 ms; above zero means the quota was hit. For `perf-producer-client`, which has no quota, both are 0.
- **1.05 MB/sec for `bulk-loader`, 5.30 MB/sec for the other**: the perf test's MB is 1,048,576 bytes, so `bulk-loader` averaged just over its 1 MiB a second, while the client without a quota went five times as fast. `bulk-loader`'s latency grew to 25 seconds at most: the perf test hands records to the producer as fast as it can, and they waited in the producer's buffer while the broker held it back.

The start of the run, though, was not throttled at all. The broker measures a client's rate over `quota.window.num` (11) windows of `quota.window.size.seconds` (1 s), and for a client it has only just met, it does not divide by the second or so that has passed. The 4.4 `Rate` class counts ten full windows plus the current one, so that a first burst does not look like an enormous rate: "we assume that the elapsed time is always N-1 complete windows plus whatever fraction of the final window is complete" ([Rate.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/common/metrics/stats/Rate.java)). The first 10 MB or so, sent at full speed, therefore measure as about 10 MB over 10 seconds, just under 1 MiB a second. A new client can send about ten seconds' worth of its quota at full speed before the broker throttles it. The burst then counts against it until it leaves the window, and meanwhile the broker holds the client back about a second at a time: those are the long `WARN` lines right after the first few short ones. Over the whole run the rate settles at about the quota. The allowance is also why these runs send 30 MB: a run of 10 MB at this quota ends inside the allowance, with throttle times of 0, and looks as if the quota did nothing.

Past that allowance the broker holds the client back: records queue in the producer while it waits, the throttle-time metrics rise above 0, and latency grows with the queue, as it did here. That is the right outcome for a bulk loader and the wrong one for a service that answers users: give those their own client-ids and leave them unthrottled, or give them a larger quota. The task at the end of this lesson sends about twice the allowance and catches the throttle.

## How a broker throttles

The design page describes it: the broker "computes the amount of delay needed to bring the violating client under its quota and returns a response with the delay immediately. In case of a fetch request, the response will not contain any data. Then, the broker mutes the channel to the client". The client sees the delay in the response and "will also refrain from sending further requests to the broker during the delay". Nothing is refused and nothing is lost; the client is only slowed. A client that ignores the delay still cannot get around it, because the broker stops reading its socket.

Rates are measured over short windows, `quota.window.num` (11) windows of `quota.window.size.seconds` (1 s), both read-only. Short windows "detect and correct quota violations quickly"; long ones let bursts through followed by long pauses. The window also sets the allowance of the previous section: about `quota.window.num` - 1 seconds of quota before a new client is slowed.

On the broker, the same information is in the metrics `kafka.server:type=Produce`, `type=Fetch` and `type=Request`, tagged with `user` and `client-id`, with a `throttle-time` and a `byte-rate` or `request-time` attribute ([[monitoring]] reads them). A dashboard of throttle time by client-id shows who is at their limit before they open a ticket.

## A fetch quota

Fetch quotas work the same way, on `consumer_byte_rate`. `loads` holds about 60 MB from the two runs, so a consumer has plenty to read. Limit the client-id `reports`, then read 30,000 records as `reports` and as the perf test's default client:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name reports --alter --add-config consumer_byte_rate=1048576
Completed updating config for client reports.

$ kafka-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic loads --num-records 30000 --command-property client.id=reports --print-metrics | grep -E '^[0-9]{4}-|^consumer-fetch-manager-metrics:fetch-throttle-time-max:\{client-id=[^,}]*\}'
[2026-11-15 13:34:32,541] WARN [Consumer clientId=reports, groupId=perf-consumer-2441] Connection to node 1 is throttled for 530 ms until timestamp 1794749673057 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:33,063] WARN [Consumer clientId=reports, groupId=perf-consumer-2441] Connection to node 1 is throttled for 993 ms until timestamp 1794749674055 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:34,058] WARN [Consumer clientId=reports, groupId=perf-consumer-2441] Connection to node 1 is throttled for 997 ms until timestamp 1794749675055 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:35,060] WARN [Consumer clientId=reports, groupId=perf-consumer-2441] Connection to node 1 is throttled for 996 ms until timestamp 1794749676056 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:36,060] WARN [Consumer clientId=reports, groupId=perf-consumer-2441] Connection to node 1 is throttled for 996 ms until timestamp 1794749677056 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:37,059] WARN [Consumer clientId=reports, groupId=perf-consumer-2441] Connection to node 1 is throttled for 996 ms until timestamp 1794749678055 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:38,058] WARN [Consumer clientId=reports, groupId=perf-consumer-2441] Connection to node 1 is throttled for 997 ms until timestamp 1794749679055 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:39,059] WARN [Consumer clientId=reports, groupId=perf-consumer-2441] Connection to node 1 is throttled for 997 ms until timestamp 1794749680056 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:40,060] WARN [Consumer clientId=reports, groupId=perf-consumer-2441] Connection to node 1 is throttled for 996 ms until timestamp 1794749681056 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:41,062] WARN [Consumer clientId=reports, groupId=perf-consumer-2441] Connection to node 1 is throttled for 994 ms until timestamp 1794749682056 (org.apache.kafka.clients.NetworkClient)
[2026-11-15 13:34:42,063] WARN [Consumer clientId=reports, groupId=perf-consumer-2441] Connection to node 1 is throttled for 994 ms until timestamp 1794749683057 (org.apache.kafka.clients.NetworkClient)
2026-11-15 13:34:25:876, 2026-11-15 13:34:42:585, 9.7656, 0.5845, 10240, 612.8434, 5944, 10765, 0.9072, 951.2308
consumer-fetch-manager-metrics:fetch-throttle-time-max:{client-id=reports}                          : 997.000

$ kafka-consumer-perf-test.sh --bootstrap-server localhost:9092 --topic loads --num-records 30000 --print-metrics | grep -E '^[0-9]{4}-|^consumer-fetch-manager-metrics:fetch-throttle-time-max:\{client-id=[^,}]*\}'
2026-11-15 13:34:45:390, 2026-11-15 13:34:49:308, 28.7971, 7.3500, 30196, 7706.9934, 3550, 368, 78.2531, 82054.3478
consumer-fetch-manager-metrics:fetch-throttle-time-max:{client-id=perf-consumer-client}                          : 0.000
```

`fetch-throttle-time-max` is the consumer's counterpart of the producer metric: 997 ms for `reports`, 0 for the default client. The summary line's columns are `start.time`, `end.time`, `data.consumed.in.MB`, `MB.sec`, `data.consumed.in.nMsg`, `nMsg.sec`, `rebalance.time.ms`, `fetch.time.ms`, `fetch.MB.sec` and `fetch.nMsg.sec` ([[performance-testing]] reads them all).

- **The default client** read all it was asked for, 30,196 records (the tool counts every record of its last poll, so it stops a little past `--num-records`), at 78 MB/sec once it had joined the group.
- **`reports`** read 9.7656 MB, 10,240 records, and stopped. That is the allowance again: about ten seconds' worth of its quota came at full speed. After that, the `WARN` lines show the broker throttling every fetch for about a second, and a throttled fetch comes back with no records ("In case of a fetch request, the response will not contain any data"), until the burst has left the 11-second window. `kafka-consumer-perf-test.sh` gives up when no records have come for its `--timeout`, 10 seconds by default, so it ended first, short of 30,000 and with no error. Its `rebalance.time.ms` shows another 5.9 seconds spent joining the group.

A fetch quota bites on a reader that keeps going, which is the case it is for: a batch job that rereads days of history and fills the brokers' network. A consumer that falls behind because of its quota shows lag ([[consumer-groups]]), so set the quota above its normal rate and below what hurts the others.

## Defaults, lists and removal

A default applies to every client-id that has no quota of its own. Give all clients 50 MiB a second of fetch, so that a new job cannot take more until someone decides it should:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-default --alter --add-config consumer_byte_rate=52428800
Completed updating default config for clients in the cluster.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --describe
Quota configs for client-id 'bulk-loader' are producer_byte_rate=1048576.0
Quota configs for the default client-id are consumer_byte_rate=5.24288E7
Quota configs for client-id 'reports' are consumer_byte_rate=1048576.0
```

- **`--describe` without a name** lists every client-id with a quota, and the default.
- **`5.24288E7`** is the default's 52428800, printed the way Java prints a double of ten million or more; `1048576.0` is below that and prints plainly.
- **`reports`** keeps its own 1 MiB: the matching client-id quota (step 7) comes before the default (step 8).
- **`bulk-loader`** has a produce quota only, so for fetching it now falls to the default's 50 MiB. Quotas are chosen per kind, produce and fetch separately.

Remove a quota with `--delete-config`:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name bulk-loader --alter --delete-config producer_byte_rate
Completed updating config for client bulk-loader.
```

User and pair quotas take the same commands with `--entity-type users`, or both types on one command line: `--entity-type users --entity-name analytics --entity-type clients --entity-name nightly` sets the quota for the pair (`user-principal 'analytics', client-id 'nightly'` in the describe).

## Controller mutation and connection quotas

Creating and deleting partitions is work for the controllers, and a script that creates thousands of partitions at once can slow the whole cluster's metadata. `controller_mutation_rate` (KIP-599) limits the partitions per second a client may create or delete. It is a token bucket: a request is accepted while the bucket still holds tokens, even one that takes it below zero, and a request after that is rejected with `THROTTLING_QUOTA_EXCEEDED` and the time until the bucket has refilled. What happens then depends on the client. The Java admin client retries such a request by itself by default, honouring the delay, until its `default.api.timeout.ms`. `kafka-topics.sh` turns that retry off, as KIP-599 proposed, "in order to not have the command blocked until the retry period is exhausted", so it reports the refusal at once:

```console runnable
$ mkdir -p ~/lab && printf 'client.id=slow-admin\n' > ~/lab/admin.properties

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name slow-admin --alter --add-config controller_mutation_rate=1
Completed updating config for client slow-admin.

$ s=$(date +%s); kafka-topics.sh --bootstrap-server localhost:9092 --command-config ~/lab/admin.properties --create --topic wide-1 --partitions 20; echo "took $(( $(date +%s) - s )) s"
Created topic wide-1.
took 4 s

$ s=$(date +%s); kafka-topics.sh --bootstrap-server localhost:9092 --command-config ~/lab/admin.properties --create --topic wide-2 --partitions 1; echo "took $(( $(date +%s) - s )) s"
[2026-11-15 13:35:11,970] WARN [AdminClient clientId=slow-admin] Connection to node 1 is throttled for 4987 ms until timestamp 1794749716951 (org.apache.kafka.clients.NetworkClient)
Error while executing topic command : The throttling quota has been exceeded.
[2026-11-15 13:35:11,981] ERROR org.apache.kafka.common.errors.ThrottlingQuotaExceededException: The throttling quota has been exceeded.
 (org.apache.kafka.tools.TopicCommand)
took 4 s
```

- **`mkdir -p ~/lab && printf ...`** makes the lab folder, empty at the start of every lesson, and writes a one-line client config.
- **`--command-config ~/lab/admin.properties`** gives the admin client inside `kafka-topics.sh` the client-id `slow-admin`.
- **`s=$(date +%s)` ... `$(( $(date +%s) - s ))`** times each command in whole seconds.
- **The first create** of 20 partitions went through at once: the bucket holds the rate times the window, `controller.quota.window.num` (11) × `controller.quota.window.size.seconds` (1 s), so 11 partitions' worth, and a request is accepted while any tokens are left. It left the bucket 9 below zero.
- **The second create**, of one partition, was refused at once: "The throttling quota has been exceeded." The `WARN` line from the admin client's network layer gives the delay the broker sent back, 4987 ms here: the 9 seconds the bucket needs to refill at one partition a second, less the 4 seconds or so since the first create, most of them the second command starting up. Both commands took about 4 s, and that is the tool's own start, not a wait for the quota. `wide-2` was not created. Run the same command again ten seconds later and it goes through; a program using the admin client's defaults would have waited out the delay itself, and printed nothing.

`connection_creation_rate` on `--entity-type ips` limits new connections per second from an address, the guard against a client that reconnects in a tight loop. The broker settings `max.connections`, `max.connections.per.ip` and `max.connections.per.ip.overrides` cap the open connections, all cluster-wide and dynamic.

```mistakes
- **Sizing a byte-rate quota for the whole cluster.** It is per broker; a client spread over many brokers gets that much from each.
- **Relying on client-id quotas on an unauthenticated cluster.** Anyone can pick the client-id with the biggest quota.
- **Giving a latency-sensitive service and a batch job the same client.id.** They share one quota, and the service waits behind the job.
- **Expecting a user quota and a client-id quota to add up.** Only the most specific match applies.
- **Reading a byte-rate throttle as an error.** Nothing is refused; the client is slowed. Watch the throttle-time metrics, not the error logs. The controller mutation quota is the exception: it refuses the request, and the admin client retries it unless told not to, as `kafka-topics.sh` does.
- **Testing a byte-rate quota with a short burst.** A new client may send about ten seconds' worth of its quota at full speed before the broker slows it.
- **Setting request_percentage as if 100% were the whole broker.** 100% is one thread; the broker has (num.io.threads + num.network.threads) × 100%.
```

## Practice

```quiz
id: q-order
question: "Quotas exist for the user `analytics` (10 MB/s), the default client-id (2 MB/s) and the pair (user `analytics`, client-id `nightly`) (1 MB/s). A client authenticated as `analytics` with client.id `nightly` produces. Which quota applies?"
options:
  - text: 1 MB/s, the matching user and client-id pair
    correct: true
  - 10 MB/s, the user's
  - 2 MB/s, the default client-id's
  - 13 MB/s, the sum
explain: The matching (user, client-id) pair is first in the order, and only one quota applies.
```

```quiz
id: q-order-2
question: "The same cluster: user `analytics` (10 MB/s) and default client-id (2 MB/s). A client authenticated as `analytics` with client.id `adhoc` produces. Which applies?"
options:
  - 2 MB/s
  - text: 10 MB/s, the matching user quota, which comes before any client-id quota
    correct: true
  - Unlimited
  - 12 MB/s
explain: Matching user (step 3) comes before the client-id steps (7 and 8).
```

```quiz
id: q-per-broker
question: "A client-id has `producer_byte_rate=5242880` (5 MiB/s) and writes to a topic whose partitions are led by four brokers, evenly. About how fast can it produce in all?"
options:
  - 5 MiB/s
  - text: About 20 MiB/s, 5 MiB/s to each broker
    correct: true
  - 1.25 MiB/s
  - It depends on the replication factor
explain: Byte-rate quotas are enforced per broker.
```

```quiz
id: q-request-pct
question: "A broker runs num.io.threads=8 and num.network.threads=3. What share of its request-handling capacity does `request_percentage=110` allow one client group?"
options:
  - 110%, more than the broker has
  - text: About a tenth, 110% of a total of 1100%
    correct: true
  - Half
  - All of it
explain: A quota of n% is n% of one thread; the total is (8 + 3) x 100%.
```

```quiz
id: q-throttle
question: A producer hits its quota. What does it see?
options:
  - A QuotaExceededException on send()
  - Records rejected and lost
  - text: Responses that carry a throttle time, a wait before its next request, and a rising produce-throttle-time metric
    correct: true
  - The broker closes the connection
explain: Throttling slows a client; it refuses nothing.
```

```command
id: q-cmd-default
question: Set a fetch quota of 10485760 bytes per second for every client-id that has no quota of its own, on the cluster at localhost:9092.
accept:
  - kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-default --alter --add-config consumer_byte_rate=10485760
  - kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type clients --entity-default --add-config consumer_byte_rate=10485760
  - kafka-configs.sh --bootstrap-server localhost:9092 --alter --add-config consumer_byte_rate=10485760 --entity-type clients --entity-default
placeholder: kafka-configs.sh …
```

```task
id: q-etl-quotas
title: Quotas for an ETL job
goal: |
  The client-id `etl` may produce at most 512 KiB a second (`producer_byte_rate` = 524288) and fetch at most 1 MiB a second (`consumer_byte_rate` = 1048576). Every other client-id without a quota of its own may fetch at most 10 MiB a second (10485760).
setup: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name etl --alter --delete-config producer_byte_rate,consumer_byte_rate >/dev/null 2>&1 || true
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-default --alter --delete-config consumer_byte_rate >/dev/null 2>&1 || true
hints:
  - "Both of etl's quotas fit in one command: `--add-config producer_byte_rate=524288,consumer_byte_rate=1048576`."
  - "Every other client-id is `--entity-type clients --entity-default`."
checks:
  - name: etl produces at most 512 KiB/s
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name etl --describe 2>/dev/null | grep -o 'producer_byte_rate=[0-9.E]*'
    match: 'producer_byte_rate=524288(\.0)?'
  - name: etl fetches at most 1 MiB/s
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name etl --describe 2>/dev/null | grep -o 'consumer_byte_rate=[0-9.E]*'
    match: 'consumer_byte_rate=(1048576(\.0)?|1\.048576E6)'
  - name: the default client-id fetches at most 10 MiB/s
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-default --describe 2>/dev/null | grep -o 'consumer_byte_rate=[0-9.E]*'
    match: 'consumer_byte_rate=(10485760(\.0)?|1\.048576E7)'
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name etl --alter --add-config producer_byte_rate=524288,consumer_byte_rate=1048576
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-default --alter --add-config consumer_byte_rate=10485760
```

```task
id: q-see-throttle
title: Catch a quota in the act
goal: |
  The client-id `etl` has a produce quota of 512 KiB a second. Send 10000 records of 1000 bytes to the topic `etl-out` as `etl` with `kafka-producer-perf-test.sh`, flat out, with `--print-metrics`, and save everything it prints to `~/lab/etl.txt`. The file must show that the producer was throttled. About 10 MB is twice the ten seconds' allowance a new client gets at this quota, so the run takes some seconds.
setup: |
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/etl.txt
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type clients --entity-name etl --alter --add-config producer_byte_rate=524288 >/dev/null
  t=etl-out
  opts="--partitions 1"
  @include shared/fresh-topic.sh
hints:
  - "`--command-property client.id=etl` makes the perf test's producer that client."
  - "`kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic etl-out --num-records 10000 --record-size 1000 --throughput -1 --command-property client.id=etl --print-metrics > ~/lab/etl.txt`"
checks:
  - name: the run finished all 10000 records
    run: grep -o '^10000 records sent' /home/learner/lab/etl.txt | tail -1
    expect: 10000 records sent
  - name: the producer ran as etl
    run: grep -c '^producer-metrics:produce-throttle-time-max:{client-id=etl}' /home/learner/lab/etl.txt
    expect: "1"
  - name: it was throttled
    run: "grep '^producer-metrics:produce-throttle-time-max:{client-id=etl}' /home/learner/lab/etl.txt | awk '{print ($NF > 0) ? \"throttled\" : \"not throttled\"}'"
    expect: throttled
solution: |
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic etl-out --num-records 10000 --record-size 1000 --throughput -1 --command-property client.id=etl --print-metrics > ~/lab/etl.txt
```
