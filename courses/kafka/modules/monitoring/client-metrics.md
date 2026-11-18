---
id: client-metrics
title: Client metrics and KIP-714
summary: "Producers and consumers measure themselves: send rates, errors, queue time, request latency. Read them with --print-metrics, then meet KIP-714, which lets clients push those metrics to the brokers when the operator subscribes: define subscriptions with kafka-client-metrics.sh, see the broker store them, and see that without a telemetry plugin the broker does not offer the push APIs at all."
minutes: 35
objectives:
  - Read the producer metrics that matter, record-send-rate, record-error-rate, record-retry-rate, request-latency-avg, record-queue-time-avg and buffer-available-bytes, with --print-metrics
  - Explain the problem KIP-714 solves and its pieces, GetTelemetrySubscriptions, PushTelemetry, subscriptions and a broker plugin
  - Turn a Kafka metric name into its telemetry name
  - Create, describe, list and delete subscriptions with kafka-client-metrics.sh, with --metrics, --interval, --match and --generate-name
  - Say what a broker needs to receive pushed metrics, and check with kafka-cluster.sh api-versions whether it offers them
sources:
  - title: "KIP-714: Client metrics and observability"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-714%3A+Client+metrics+and+observability
  - title: "Monitoring: producer and consumer monitoring"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "ClientMetricsCommand.java (4.4.0), the tool behind kafka-client-metrics.sh"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ClientMetricsCommand.java
  - title: "ClientMetricsConfigs.java (4.4.0), subscription settings and their checks"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/server/src/main/java/org/apache/kafka/server/metrics/ClientMetricsConfigs.java
  - title: "ClientTelemetryExporterProvider.java (4.4.0), the broker plugin interface"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/server/telemetry/ClientTelemetryExporterProvider.java
  - title: "ClientTelemetry.java (4.4.0), the deprecated plugin interface"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/server/telemetry/ClientTelemetry.java
  - title: "ApiVersionsResponse.java (4.4.0), where the telemetry APIs are left out"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/common/requests/ApiVersionsResponse.java
  - title: "ProducerPerformance.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ProducerPerformance.java
---

## The client's own numbers

The broker sees requests arrive. It does not see what happened before: a record waiting in the producer's buffer, a send retried three times, a consumer spending most of its time in your code between polls. Those numbers live in the client, in the same Kafka Metrics registry the broker's newer parts use, under the domains `kafka.producer`, `kafka.consumer`, `kafka.admin`, `kafka.connect` and `kafka.streams`, each MBean tagged with the client's `client-id`.

A Java application exposes them over JMX like the broker does (with `JMX_PORT` for Kafka's own tools, or the JVM's options for your application), or in code through `producer.metrics()`. Kafka's perf tools print them at the end with `--print-metrics`. Send a short load and look at the producer's:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic events --partitions 3
Created topic events.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic events --num-records 20000 --record-size 300 --throughput -1 --print-metrics | grep -E '^producer-metrics:(record-send-rate|record-error-total|record-retry-total|request-latency-avg|record-queue-time-avg|batch-size-avg|buffer-available-bytes|records-per-request-avg):'
producer-metrics:batch-size-avg:{client-id=perf-producer-client}                            : 16112.948
producer-metrics:buffer-available-bytes:{client-id=perf-producer-client}                    : 33554432.000
producer-metrics:record-error-total:{client-id=perf-producer-client}                        : 0.000
producer-metrics:record-queue-time-avg:{client-id=perf-producer-client}                     : 238.042
producer-metrics:record-retry-total:{client-id=perf-producer-client}                        : 0.000
producer-metrics:record-send-rate:{client-id=perf-producer-client}                          : 659.652
producer-metrics:records-per-request-avg:{client-id=perf-producer-client}                   : 142.857
producer-metrics:request-latency-avg:{client-id=perf-producer-client}                       : 10.807
```

`--print-metrics` prints the producer's metrics as `GROUP:NAME:{TAGS} : VALUE` before it exits; `grep` keeps eight of `producer-metrics`, the client-wide group. The perf tool names its producer `perf-producer-client` unless `client.id` is set.

Look at `record-send-rate` first: 659.652 records a second, from a test that sent 20,000 records in well under a second. A Kafka Metrics rate is the total over its sample window divided by the window's length, `metrics.sample.window.ms` (30 seconds) times `metrics.num.samples` (2), and while a client has been running for less than one full window, the rate adds a whole 30-second window to the time that has passed: 20,000 records over about 30.3 seconds is 660. A rate metric is an average over the last minute or so, never the speed of the last second, and a client younger than half a minute reports too little. The perf tool's own summary line, which `grep` dropped here, has the real speed. What each tells you, with the monitoring page's descriptions:

| Metric | Page says | Watch for |
| --- | --- | --- |
| `record-send-rate` | "The average number of records sent per second." | the producer's throughput, averaged over the last minute or so |
| `record-error-total`, `record-error-rate` | "record sends that resulted in errors" | anything above 0: records lost unless the application handles the callback |
| `record-retry-total`, `record-retry-rate` | "retried record sends" | retries, often leader changes or timeouts |
| `request-latency-avg`, `-max` | "The average request latency in ms" | the round trip to the brokers |
| `record-queue-time-avg`, `-max` | "The average time in ms record batches spent in the send buffer." | time before sending: `linger.ms` plus waiting for a free connection |
| `batch-size-avg`, `records-per-request-avg` | bytes per partition per request; records per request | batching ([[producer-basics]]) |
| `buffer-available-bytes` | "The total amount of buffer memory that is not being used" | near 0 means `send()` is about to block (`waiting-threads`, `buffer-exhausted-rate`) |

`buffer-available-bytes` is 33554432 once the test is done, all of `buffer.memory`'s 32 MiB free again. `batch-size-avg`, 16,113 bytes, is close to the default `batch.size` of 16,384: a producer writing as fast as it can fills its batches. And `record-queue-time-avg`, 238 ms against a `request-latency-avg` of 11 ms, says the records spent far longer waiting in the producer for their turn than on the round trip. A per-topic group, `producer-topic-metrics` with a `topic` tag, has `record-send-rate`, `record-error-rate` and `byte-rate` per topic, and `producer-node-metrics` has `request-latency-avg` per broker, which finds the one slow broker.

The consumer's counterparts are `records-consumed-rate`, `fetch-latency-avg` and the lag metrics of the last lesson in `consumer-fetch-manager-metrics`, the poll timing in `consumer-metrics` (**`time-between-poll-max`** against `max.poll.interval.ms`, and **`poll-idle-ratio-avg`**, the fraction of time spent waiting in `poll()` rather than in your code), and rebalances in `consumer-coordinator-metrics` (`rebalance-rate-per-hour`, `last-rebalance-seconds-ago`). The page's advice for consumers: "max lag needs to be less than a threshold and min fetch rate needs to be larger than 0."

Clients that are not Java have their own: librdkafka has no JMX and emits a JSON statistics object instead ([[other-clients]]).

## The problem KIP-714 solves

Client metrics are only useful if someone collects them, and that someone is the application's team, not the cluster's. KIP-714's motivation puts it plainly: "The typical Kafka client user is now an application owner with little experience in operating Kafka clients, while the cluster operator has profound Kafka knowledge but little insight in the client application." When a producer misbehaves, the operator sees the requests but not the client's buffer, retries or queue times, and "Enabling metrics after-the-fact may not be possible without code change to the application, or at least a restart".

KIP-714, in Kafka since 3.7, turns that around: clients **push** their metrics to the brokers, and the operator chooses, from the cluster side, which metrics from which clients, without touching the application. Its pieces:

- **`GetTelemetrySubscriptions`**, a new API (key 71). A client asks a broker which metrics it should send. The first answer also gives the client a **client instance id**, a UUID unique to that producer or consumer instance, since a `client.id` "is in no way unique".
- **`PushTelemetry`** (key 72). The client sends the subscribed metrics every push interval, encoded as OpenTelemetry protobuf (OTLP metrics), compressed if the broker accepts it.
- **Subscriptions**, stored in the cluster metadata as a config resource of type `client-metrics`: which metric name prefixes, how often, and which clients.
- **A broker plugin** that receives what clients push and sends it somewhere: an OpenTelemetry collector, a time-series database. Kafka ships none.

It is "opt-in on the broker and opt-out on the client". Java producers and consumers push by default, and `enable.metrics.push=false` turns it off; the admin client is the exception, with `enable.metrics.push` false unless you set it. Nothing is pushed until the broker has a plugin and a subscription matches. The KIP adds that "The default configuration for an Apache Kafka cluster does not include any metrics subscriptions."

## Telemetry metric names

Subscriptions name metrics in a new form, the **telemetry name**, built from the Kafka metric's group and name by the KIP's rule: the prefix `org.apache.kafka.`, then the group "with `-metrics` removed, and every '-' replaced with '.'", then the name with every `-` replaced with `.`. The KIP's examples:

| Kafka metric | Telemetry name |
| --- | --- |
| `connection-creation-rate`, group `producer-metrics` | `org.apache.kafka.producer.connection.creation.rate` |
| `rebalance-latency-max`, group `consumer-coordinator-metrics` | `org.apache.kafka.consumer.coordinator.rebalance.latency.max` |

So `record-queue-time-avg` in `producer-metrics` is `org.apache.kafka.producer.record.queue.time.avg`. A subscription lists **prefixes**: `org.apache.kafka.producer.` means every producer metric, and `*` means every metric.

## Subscriptions with kafka-client-metrics.sh

`kafka-client-metrics.sh` "helps to manipulate and describe client metrics configurations". Every run takes `--bootstrap-server` and exactly one action: `--alter`, `--describe`, `--list` or `--delete`. On the fresh node there are none:

```console runnable
$ kafka-client-metrics.sh --bootstrap-server localhost:9092 --list
```

The list is empty: the tool prints the names one per line, and here there are none.

Create one that asks every producer for its producer metrics once a minute:

```console runnable
$ kafka-client-metrics.sh --bootstrap-server localhost:9092 --alter --name producers --metrics org.apache.kafka.producer. --interval 60000
Altered client metrics config for producers.

$ kafka-client-metrics.sh --bootstrap-server localhost:9092 --describe --name producers
Client metrics configs for producers are:
  interval.ms=60000
  match=
  metrics=org.apache.kafka.producer.
```

`--describe` lists every setting of the subscription, including those left at their default: `match=` with nothing after it is the default, no selectors, which matches every client.

- **`--alter --name producers`** creates or changes the subscription called `producers`. `--generate-name` instead makes a random UUID the name, for subscriptions created by scripts.
- **`--metrics`** takes a comma-separated list of telemetry name prefixes, stored as the `metrics` config.
- **`--interval`** is the push interval in milliseconds, stored as `interval.ms`. The default is 300000, five minutes, and the broker allows 100 to 3600000.
- **`--describe --name`** lists the subscription's settings; without `--name` it lists all of them.

Narrow it to some clients with **`--match`**, a comma-separated list of `selector=regex`. The selectors are `client_id`, `client_instance_id`, `client_software_name`, `client_software_version`, `client_source_address` and `client_source_port`:

```console runnable
$ kafka-client-metrics.sh --bootstrap-server localhost:9092 --alter --name producers --match 'client_id=perf-.*'
Altered client metrics config for producers.

$ kafka-client-metrics.sh --bootstrap-server localhost:9092 --describe --name producers
Client metrics configs for producers are:
  interval.ms=60000
  match=client_id=perf-.*
  metrics=org.apache.kafka.producer.
```

`--alter` changes only the settings you give and keeps the rest. Each value is a Java regular expression that must match the whole field (the broker uses `matches()`, not a search), and a client matches if every selector does. A regex cannot contain a comma, since the tool splits the list on commas. A client that matches several subscriptions gets the union of their metrics and the shortest interval. The KIP's troubleshooting example is the use case: a team reports a slow consumer, the operator subscribes `org.apache.kafka.consumer.` for that `client_id` and source address at a short interval, and removes it after.

The broker checks what you store:

```console runnable
$ kafka-client-metrics.sh --bootstrap-server localhost:9092 --alter --name producers --interval 50
Error while executing client metrics command : Invalid value 50 for interval.ms, interval must be between 100 and 3600000 (1 hour)
[2026-11-15 02:57:56,659] ERROR org.apache.kafka.common.errors.InvalidRequestException: Invalid value 50 for interval.ms, interval must be between 100 and 3600000 (1 hour)
 (org.apache.kafka.tools.ClientMetricsCommand)

$ kafka-client-metrics.sh --bootstrap-server localhost:9092 --alter --name producers --match 'clientid=perf-.*'
Error while executing client metrics command : Illegal client matching pattern: clientid=perf-.*
[2026-11-15 02:57:57,927] ERROR org.apache.kafka.common.errors.InvalidConfigurationException: Illegal client matching pattern: clientid=perf-.*
 (org.apache.kafka.tools.ClientMetricsCommand)
```

The tool prints each error on stdout, as `Error while executing client metrics command : ...`, and exits 1. It also logs the error at `ERROR` on stderr: the timestamped line is the exception's stack trace, which for an error sent back by the broker is only its first line, so the logger's name, `(org.apache.kafka.tools.ClientMetricsCommand)`, lands on a line of its own. The first is an `InvalidRequestException` from the interval check, the second an `InvalidConfigurationException`: `clientid` is not one of the six selectors. An empty value resets a setting, as in `--interval ''`.

Subscriptions are an ordinary config resource, so `kafka-configs.sh` reads them too:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type client-metrics --entity-name producers
Dynamic configs for client-metric producers are:
  interval.ms=60000 sensitive=false synonyms={DYNAMIC_CLIENT_METRICS_CONFIG:interval.ms=60000}
  match=client_id=perf-.* sensitive=false synonyms={DYNAMIC_CLIENT_METRICS_CONFIG:match=client_id=perf-.*}
  metrics=org.apache.kafka.producer. sensitive=false synonyms={DYNAMIC_CLIENT_METRICS_CONFIG:metrics=org.apache.kafka.producer.}
```

Unlike `kafka-client-metrics.sh --describe`, `kafka-configs.sh` shows only the settings stored for this resource, each with its source, `DYNAMIC_CLIENT_METRICS_CONFIG`.

[[configuration-and-tuning]] listed `client-metrics` among the entity types; this is what it holds. To remove a subscription, delete it:

```console runnable
$ kafka-client-metrics.sh --bootstrap-server localhost:9092 --delete --name producers
Deleted client metrics config for producers.
```

## What the broker needs, and what the lab can show

The broker accepted the subscription and stored it. Would a producer now push? Ask the broker which APIs it offers. `kafka-cluster.sh api-versions` (which replaces the deprecated `kafka-broker-api-versions.sh` in 4.4) prints every API the client knows, with the versions the broker supports, or `UNSUPPORTED`:

```console runnable
$ kafka-cluster.sh api-versions --bootstrap-server localhost:9092 | grep -o '[A-Za-z]*Telemetry[A-Za-z]*([0-9]*): [A-Z]*'
GetTelemetrySubscriptions(71): UNSUPPORTED
PushTelemetry(72): UNSUPPORTED
```

`grep -o` keeps only the API name, its key and the first word after the colon. Both telemetry APIs are `UNSUPPORTED`. The broker leaves them out of its API versions on purpose: in `ApiVersionsResponse`, "Skip telemetry APIs if client telemetry is disabled", and telemetry counts as enabled only when a receiving plugin is configured. A client that sees the APIs missing does not try, so the subscription has no effect. That is the "opt-in on the broker".

The plugin is a class on `metric.reporters`, a `MetricsReporter` that also implements **`ClientTelemetryExporterProvider`**. Its `clientTelemetryExporter()` returns a `ClientTelemetryExporter`, whose `exportMetrics(context, payload)` the broker calls with each push. Since 4.2 this is the interface; the original KIP-714 one, `ClientTelemetry` with a `ClientTelemetryReceiver`, is deprecated: "Since 4.2.0, use ClientTelemetryExporterProvider instead. This interface will be removed in Kafka 5.0.0." A broker started with such a plugin on the classpath and:

```properties
metric.reporters=com.example.telemetry.OtlpForwarder
telemetry.max.bytes=1048576
```

advertises both APIs, hands matching clients their subscription, and passes every push to the plugin. **`telemetry.max.bytes`** caps one push, "after compression if compression is used", 1 MB by default. The KIP's recommendation for the plugin: keep "broker-side processing ... to a minimum for scalability and performance reasons", and forward to a collector. Kafka ships no plugin; managed services and vendors provide one, and open-source ones forward OTLP to an OpenTelemetry collector. The lab has none, so it can show the subscriptions and the broker refusing the push APIs, which is the state most clusters are in.

Kafka Streams applications take part too: the 4.0 upgrade notes say "KIP-714 is now enabled for Kafka Streams via KIP-1076", which collects "the metric of the internally used clients of a Kafka Streams application via a broker-side plugin", and the metrics of the Streams runtime itself.

```mistakes
- **Expecting a subscription alone to collect anything.** Without a ClientTelemetryExporterProvider on metric.reporters, the broker does not even offer the push APIs.
- **Writing Kafka metric names in --metrics.** Subscriptions use telemetry names: `org.apache.kafka.producer.record.queue.time.avg`, not `record-queue-time-avg`.
- **Matching on client_id and expecting one instance.** client.id is often shared; match `client_instance_id` for a single client.
- **A very short --interval on many clients.** Every matched client pushes that often to the brokers; shorten it for troubleshooting only.
- **Implementing the deprecated ClientTelemetry interface.** It goes away in 5.0; implement ClientTelemetryExporterProvider.
```

## Practice

```quiz
id: cm-queue-time
question: A producer's record-queue-time-avg is 900 ms while request-latency-avg is 8 ms. Where is the time going?
options:
  - In the network to the brokers
  - text: In the producer, before sending, with records waiting in the buffer for a batch or a connection
    correct: true
  - In the broker's request queue
  - In the consumer
explain: Queue time is spent in the client's send buffer; request latency is the round trip.
```

```quiz
id: cm-why
question: What is the main point of KIP-714?
options:
  - It replaces JMX in the broker
  - text: The cluster operator can collect chosen client metrics, pushed by the clients to the brokers, without changing or restarting the applications
    correct: true
  - It makes clients send their logs to Kafka
  - It adds lag metrics to the broker
explain: Clients push by default; the operator decides what to collect with subscriptions.
```

```quiz
id: cm-name
question: "What is the telemetry name of fetch-latency-avg in the group consumer-fetch-manager-metrics?"
options:
  - org.apache.kafka.consumer-fetch-manager-metrics.fetch-latency-avg
  - text: org.apache.kafka.consumer.fetch.manager.fetch.latency.avg
    correct: true
  - kafka.consumer.fetch.latency.avg
  - org.apache.kafka.fetch.latency.avg
explain: Prefix org.apache.kafka., the group without -metrics and with dots, then the name with dots.
```

```quiz
id: cm-unsupported
question: "kafka-cluster.sh api-versions shows PushTelemetry(72): UNSUPPORTED although subscriptions exist. Why?"
options:
  - The clients are too old
  - text: The broker has no telemetry plugin on metric.reporters, so it does not advertise the telemetry APIs
    correct: true
  - The subscriptions have no --match
  - enable.metrics.push is false on the broker
explain: The broker skips the telemetry APIs in its API versions when no exporter is configured.
```

```quiz
id: cm-optout
question: How does an application turn off pushing its metrics?
options:
  - It cannot
  - text: With enable.metrics.push=false in its client config
    correct: true
  - By deleting the subscription
  - By setting metrics.recording.level=off
explain: Pushing is on by default in the Java producer and consumer and can be turned off per client.
```

```command
id: cm-create
question: Create a client metrics subscription named `rebalances` that collects the prefix org.apache.kafka.consumer.coordinator. every 30 seconds, on localhost:9092.
accept:
  - kafka-client-metrics.sh --bootstrap-server localhost:9092 --alter --name rebalances --metrics org.apache.kafka.consumer.coordinator. --interval 30000
  - kafka-client-metrics.sh --bootstrap-server localhost:9092 --alter --name rebalances --interval 30000 --metrics org.apache.kafka.consumer.coordinator.
pattern: '^kafka-client-metrics\.sh (?=.*--bootstrap-server localhost:9092)(?=.*--alter)(?=.*--name rebalances)(?=.*--metrics org\.apache\.kafka\.consumer\.coordinator\.(?: |$))(?=.*--interval 30000)(?:--bootstrap-server localhost:9092|--alter|--name rebalances|--metrics org\.apache\.kafka\.consumer\.coordinator\.|--interval 30000| )+$'
placeholder: kafka-client-metrics.sh …
```

```task
id: cm-subscribe
title: Subscribe to the perf producers
goal: |
  Create a client metrics subscription named `perf-watch` that collects every producer metric (the prefix `org.apache.kafka.producer.`) every 10 seconds, only from clients whose `client_id` starts with `perf-`. Then write the line the broker's API versions give for `PushTelemetry`, such as `PushTelemetry(72): ...`, to `~/lab/monitoring/telemetry.txt`.
setup: |
  mkdir -p /home/learner/lab/monitoring
  rm -f /home/learner/lab/monitoring/telemetry.txt
  /opt/kafka/bin/kafka-client-metrics.sh --bootstrap-server localhost:9092 --delete --name perf-watch >/dev/null 2>&1 || true
folder: /home/learner/lab/monitoring
hints:
  - "`kafka-client-metrics.sh --bootstrap-server localhost:9092 --alter --name perf-watch --metrics ... --interval ... --match 'client_id=perf-.*'`"
  - "`kafka-cluster.sh api-versions --bootstrap-server localhost:9092 | grep -o 'PushTelemetry([0-9]*): [A-Z]*'`"
checks:
  - name: perf-watch collects the producer metrics
    run: kafka-client-metrics.sh --bootstrap-server localhost:9092 --describe --name perf-watch | sed 's/^ *//' | grep -x 'metrics=org.apache.kafka.producer.'
    expect: metrics=org.apache.kafka.producer.
  - name: every 10 seconds
    run: kafka-client-metrics.sh --bootstrap-server localhost:9092 --describe --name perf-watch | sed 's/^ *//' | grep '^interval.ms='
    expect: interval.ms=10000
  - name: only from clients whose client_id starts with perf-
    run: kafka-client-metrics.sh --bootstrap-server localhost:9092 --describe --name perf-watch | sed 's/^ *//' | grep '^match='
    match: 'match=client_id=\^?perf-\.[*+]\$?'
  - name: telemetry.txt has the broker's PushTelemetry line
    run: cat /home/learner/lab/monitoring/telemetry.txt
    expect: "PushTelemetry(72): UNSUPPORTED"
solution: |
  kafka-client-metrics.sh --bootstrap-server localhost:9092 --alter --name perf-watch --metrics org.apache.kafka.producer. --interval 10000 --match 'client_id=perf-.*'
  kafka-cluster.sh api-versions --bootstrap-server localhost:9092 | grep -o 'PushTelemetry([0-9]*): [A-Z]*' > ~/lab/monitoring/telemetry.txt
```
