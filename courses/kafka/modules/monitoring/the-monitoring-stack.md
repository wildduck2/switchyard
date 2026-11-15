---
id: the-monitoring-stack
title: The monitoring stack
summary: "JMX is where metrics live, not where you watch them. Put the Prometheus JMX exporter in the broker as a Java agent, write its rules, scrape it with Prometheus, add a lag exporter, graph it in Grafana and alert on the few things that matter, with thresholds. Then compare how RabbitMQ, NATS, Pulsar, Redpanda, Redis and the cloud services publish their metrics."
minutes: 40
objectives:
  - Describe the path from an MBean to a dashboard and an alert, through an exporter, Prometheus, Grafana and Alertmanager
  - Attach the Prometheus JMX exporter to a broker with KAFKA_OPTS, and say where version 1.0.1 moved its metrics and what 1.6 made configurable
  - Write exporter rules that turn gauges, meters and histograms into Prometheus gauges and counters
  - Write a Prometheus scrape config and alert rules for the broker health, saturation and lag, with thresholds
  - Say what kafka-ui, AKHQ, Burrow, kafka_exporter and KMinion add
  - Compare Kafka's metrics with RabbitMQ, NATS, Pulsar, Redpanda, Redis and the cloud services
sources:
  - title: "Monitoring"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "JMX Exporter: Java agent"
    url: https://prometheus.github.io/jmx_exporter/deployment/java-agent
  - title: "JMX Exporter: rules"
    url: https://prometheus.github.io/jmx_exporter/configuration/rules
  - title: "JMX Exporter: HTTP server configuration"
    url: https://prometheus.github.io/jmx_exporter/configuration/http-server
  - title: "JMX Exporter: object names and attribute filters"
    url: https://prometheus.github.io/jmx_exporter/configuration/object-names
  - title: "JMX Exporter releases (1.0.1 moved metrics to /metrics; 1.6.0 customizable path)"
    url: https://github.com/prometheus/jmx_exporter/releases
  - title: "JMX Exporter example: kafka-kraft-3_0_0.yml"
    url: https://github.com/prometheus/jmx_exporter/blob/main/examples/kafka-kraft-3_0_0.yml
  - title: "Prometheus: configuration"
    url: https://prometheus.io/docs/prometheus/latest/configuration/configuration/
  - title: "Prometheus: alerting rules"
    url: https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/
  - title: "RabbitMQ: monitoring with Prometheus and Grafana"
    url: https://www.rabbitmq.com/docs/prometheus
  - title: "NATS: monitoring"
    url: https://docs.nats.io/running-a-nats-service/nats_admin/monitoring
  - title: "NATS Surveyor"
    url: https://github.com/nats-io/nats-surveyor
  - title: "Pulsar: metrics reference"
    url: https://pulsar.apache.org/docs/next/reference-metrics/
  - title: "Redpanda: monitor Redpanda (vendor documentation)"
    url: https://docs.redpanda.com/current/manage/monitoring/
  - title: "Amazon MSK: metrics details"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/metrics-details.html
  - title: "Amazon MSK: monitor with Prometheus"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/open-monitoring.html
  - title: "Kinesis Data Streams: monitoring with CloudWatch"
    url: https://docs.aws.amazon.com/streams/latest/dev/monitoring-with-cloudwatch.html
  - title: "Pub/Sub: monitor in Cloud Monitoring"
    url: https://cloud.google.com/pubsub/docs/monitoring
  - title: "Event Hubs: monitoring data reference"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/monitor-event-hubs-reference
resources:
  - title: "kafbat/kafka-ui"
    url: https://github.com/kafbat/kafka-ui
    kind: tool
    note: An open-source web UI for topics, groups, lag and Connect.
  - title: "AKHQ"
    url: https://akhq.io/
    kind: tool
    note: Another open-source Kafka web UI, with groups, lag and schema registry views.
  - title: "kafka_exporter"
    url: https://github.com/danielqsj/kafka_exporter
    kind: tool
    note: Publishes consumer group lag and offsets to Prometheus.
---

## From MBean to alert

The first lessons read MBeans by hand. In production nobody does: a pipeline reads them all the time and keeps the history.

1. **An exporter** turns MBeans into the Prometheus text format and serves it over HTTP. For Kafka that is the **Prometheus JMX exporter**, one per broker, controller and Connect worker.
2. **Prometheus** scrapes every exporter on a timer, often every 15 to 60 seconds, and stores each value as a time series.
3. **Grafana** draws dashboards from Prometheus queries.
4. **Alertmanager** receives the alerts Prometheus rules raise, groups them and sends them to people.

Consumer lag needs a second kind of exporter, since the broker does not publish it (last lesson). Other stacks replace pieces: an OpenTelemetry collector instead of Prometheus scraping, or a vendor agent, or a managed service's own metrics. The JMX exporter can also push to an OpenTelemetry endpoint since 1.1.0. The ideas below carry over.

## The JMX exporter

The exporter comes in two forms. The **Java agent** "runs inside the target JVM. It is the recommended deployment mode for most users": it reads MBeans directly, with no remote JMX, so the broker's JMX port can stay closed. The **standalone** exporter is a separate process that connects over remote JMX, the port opened in the first lesson; it is for JVMs you cannot add an agent to. The current release is 1.7.0 (October 2026).

A Java agent is a jar named on the JVM's command line with `-javaagent:JAR=ARGUMENT`. Kafka's scripts pass `KAFKA_OPTS` to the JVM ([[configuration-and-tuning]]), so the agent goes there:

```sh
KAFKA_OPTS="-javaagent:/opt/jmx-exporter/jmx_prometheus_javaagent-1.7.0.jar=9404:/etc/kafka/jmx-exporter.yml" \
  kafka-server-start.sh -daemon /etc/kafka/server.properties
```

The argument is `PORT:CONFIG` (HTTP on all interfaces), `HOST:PORT:CONFIG` (one interface), or `CONFIG` alone (no HTTP, for OpenTelemetry only). Here the broker serves its metrics on port 9404, the port the exporter's own docs use, at **`/metrics`**. Two version notes matter when you read older guides:

- **1.0.1** (May 2024): "Metrics are no longer served on the root (`/`) path. You will be required to change the scrape URL to `/metrics`". A `curl http://broker:9404/` that worked with 0.20 finds nothing with 1.x. Prometheus scrapes `/metrics` by default, so a scrape config that never set a path keeps working.
- **1.6.0** (June 2026) added a "Customizable metrics path": `httpServer.metrics.path` in the exporter's YAML, default `/metrics`.

In production the variable goes in the broker's service unit, such as a systemd `Environment=` line. The lab does not have the exporter jar (the sandbox has no internet when lessons are checked), so this lesson writes its configuration and reads what it would turn into, without running it.

## Exporter rules

The exporter's YAML says which MBean attributes become which Prometheus series. Without rules, every attribute is exported under a default name; with rules, "Rules are evaluated in order and processing stops at the first matching rule. Attributes that do not match any configured rule are not collected." Each attribute is matched as one line of text:

```
domain<beanPropertyName1=beanPropertyValue1, beanPropertyName2=beanPropertyValue2, ...><key1, key2, ...>attrName: value
```

So `BytesInPerSec` for topic `orders` is matched as `kafka.server<type=BrokerTopicMetrics, name=BytesInPerSec, topic=orders><>Count: 12345` (the `<>` is empty because the attribute is a plain number). Write a compact rules file for the broker, based on the exporter's own KRaft example:

```sh runnable
mkdir -p ~/lab/monitoring
cat > ~/lab/monitoring/jmx-exporter.yml <<'EOF'
lowercaseOutputName: true
rules:
  # KRaft: the node's role in the quorum, as a label on a constant 1
  - pattern: "kafka.server<type=raft-metrics><>current-state: ([a-z]+)"
    name: kafka_server_raft_metrics_current_state_info
    type: GAUGE
    value: 1
    labels:
      state: "$1"
  # Other Kafka Metrics MBeans: raft-metrics, broker-metadata-metrics
  - pattern: kafka.server<type=([^,]+)><>([a-z-]+)-total
    name: kafka_server_$1_$2_total
    type: COUNTER
  - pattern: kafka.server<type=([^,]+)><>([a-z-]+)
    name: kafka_server_$1_$2
    type: GAUGE
  # The handler idle meter: its one-minute rate is the idle fraction
  - pattern: kafka.server<type=KafkaRequestHandlerPool, name=RequestHandlerAvgIdlePercent><>OneMinuteRate
    name: kafka_server_request_handler_idle_ratio
    type: GAUGE
  # Meters: the Count becomes a counter, with the topic as a label when there is one
  - pattern: kafka.(\w+)<type=(.+), name=(.+)PerSec\w*, topic=(.+)><>Count
    name: kafka_$1_$2_$3_total
    type: COUNTER
    labels:
      topic: "$4"
  - pattern: kafka.(\w+)<type=(.+), name=(.+)PerSec\w*><>Count
    name: kafka_$1_$2_$3_total
    type: COUNTER
  # Gauges without tags
  - pattern: kafka.(\w+)<type=(.+), name=([^,]+)><>Value
    name: kafka_$1_$2_$3
    type: GAUGE
  # Request time histograms: one gauge per percentile
  - pattern: kafka.network<type=RequestMetrics, name=(.+)TimeMs, request=(.+)><>(\d+)thPercentile
    name: kafka_network_requestmetrics_$1_time_ms
    type: GAUGE
    labels:
      request: "$2"
      quantile: "0.$3"
EOF
```

- **`lowercaseOutputName: true`** lowercases every name, so `kafka_server_ReplicaManager_UnderReplicatedPartitions` becomes `kafka_server_replicamanager_underreplicatedpartitions`.
- **`pattern`** is a regex over the line above; **`$1`, `$2`...** in `name`, `labels` and `value` are its groups.
- **The `current-state` rule** turns a text value into a label: `kafka_server_raft_metrics_current_state_info{state="leader"} 1`. Prometheus stores numbers only, so this is how a string reaches a graph.
- **The idle rule comes before the gauge rules** and is specific, because the first match wins. The exporter's own example takes `MeanRate` for this meter, which is the average since start; the one-minute rate is the current idle fraction.
- **Meters keep only `Count`**, as a `COUNTER` named `..._total`. Prometheus computes rates from it with `rate()`, which is more exact than the meter's moving averages. The `PerSec` is cut from the name: `kafka_server_brokertopicmetrics_bytesin_total{topic="orders"}`.
- **`Value`** of every gauge without tags becomes a `GAUGE`. `name=([^,]+)` stops at the first comma: with `(.+)`, a tagged gauge such as `kafka.log<type=Log, name=Size, topic=orders, partition=0>` would match too and fold its tags into the metric name. The exporter's example file has separate rules for gauges with one and two tags, turning them into labels. The two Kafka Metrics rules use `type=([^,]+)` for the same reason; the example file's `type=(.+)` there also catches tagged MBeans such as the quota ones, `kafka.server<type=Produce, user=..., client-id=...>`, before its own quota rules can.
- **Histograms** become one gauge per percentile with a `quantile` label: `kafka_network_requestmetrics_total_time_ms{request="Produce",quantile="0.99"}`. `999thPercentile` becomes `quantile="0.999"`.

Anything no rule matches is dropped, which keeps the series count down: a broker with thousands of partitions has per-partition MBeans (`kafka.log:type=Log,name=Size,...`) that multiply fast. Two more settings limit work before rules run: `includeObjectNames` and `excludeObjectNames`, lists of MBean name patterns to query or skip. The exporter's examples folder has complete files for brokers (`kafka-kraft-3_0_0.yml`), Connect and Streams.

What a scrape returns is plain text, one line per series, with `# HELP` and `# TYPE` lines:

```
# TYPE kafka_server_replicamanager_underreplicatedpartitions gauge
kafka_server_replicamanager_underreplicatedpartitions 0.0
# TYPE kafka_server_brokertopicmetrics_bytesin_total counter
kafka_server_brokertopicmetrics_bytesin_total{topic="orders"} 1.2582912E7
```

The task at the end builds a tiny version of this by hand.

## Prometheus: scraping and asking

A minimal `prometheus.yml` that scrapes three brokers and a lag exporter:

```yaml
global:
  scrape_interval: 30s
scrape_configs:
  - job_name: kafka-brokers
    static_configs:
      - targets: ['192.0.2.11:9404', '192.0.2.12:9404', '192.0.2.13:9404']
  - job_name: kafka-lag
    static_configs:
      - targets: ['192.0.2.20:9308']
rule_files:
  - kafka-alerts.yml
```

- **`scrape_interval`** is how often each target is read. Shorter catches spikes but costs storage.
- **`targets`** are `host:port` of each exporter; Prometheus adds an `instance` label with it, so every series is per broker. `metrics_path` is `/metrics` unless set.
- **`9308`** is the default port of **kafka_exporter**, which reads group offsets with the admin API and publishes `kafka_consumergroup_lag{consumergroup, topic, partition}` and `kafka_consumergroup_lag_sum`. **KMinion** (from Redpanda Data) and **Burrow** are the other common lag sources.

A few queries in PromQL, Prometheus's query language, show the shape of a dashboard:

| Panel | Query |
| --- | --- |
| Bytes in per broker | `sum by (instance) (rate(kafka_server_brokertopicmetrics_bytesin_total{topic=""}[5m]))` |
| Top topics by bytes in | `topk(5, sum by (topic) (rate(kafka_server_brokertopicmetrics_bytesin_total{topic!=""}[5m])))` |
| Produce latency, 99th, per broker | `kafka_network_requestmetrics_total_time_ms{request="Produce",quantile="0.99"}` |
| Handler idle | `kafka_server_request_handler_idle_ratio` |
| Under-replicated, cluster | `sum(kafka_server_replicamanager_underreplicatedpartitions)` |
| Lag per group | `sum by (consumergroup) (kafka_consumergroup_lag_sum)` |

`rate(x[5m])` is the per-second increase of a counter over the last 5 minutes, the computation the second lesson did by hand from two `Count`s. The rules give the broker-wide meter and the per-topic ones the same name, so `{topic=""}` picks the broker-wide series, the one without a `topic` label; summing them all would count every byte twice, once in the total and once in its topic. Grafana panels are these queries with a time axis. Community dashboards for the exporter's metric names exist, and Strimzi ships a set for Kubernetes clusters; a dashboard is only as good as the names in its queries, which must match your rules.

## Alerts worth having

Alerts wake people up, so each should mean "someone must act". A Prometheus alerting rule file:

```yaml
groups:
  - name: kafka
    rules:
      - alert: KafkaUnderMinIsr
        expr: sum(kafka_server_replicamanager_underminisrpartitioncount) > 0
        for: 1m
        labels:
          severity: page
        annotations:
          summary: "Partitions below min.insync.replicas: acks=all producers are failing"
      - alert: KafkaOfflinePartitions
        expr: max(kafka_controller_kafkacontroller_offlinepartitionscount) > 0
        for: 1m
        labels:
          severity: page
      - alert: KafkaActiveControllerCount
        expr: sum(kafka_controller_kafkacontroller_activecontrollercount) != 1
        for: 1m
        labels:
          severity: page
      - alert: KafkaUnderReplicated
        expr: sum(kafka_server_replicamanager_underreplicatedpartitions) > 0
        for: 10m
        labels:
          severity: ticket
      - alert: KafkaRequestHandlersBusy
        expr: kafka_server_request_handler_idle_ratio < 0.3
        for: 15m
        labels:
          severity: ticket
      - alert: KafkaConsumerLagGrowing
        expr: deriv(kafka_consumergroup_lag_sum[15m]) > 0 and kafka_consumergroup_lag_sum > 1000
        for: 30m
        labels:
          severity: ticket
```

- **`expr`** is a PromQL condition; an alert is pending while it is true and **fires** once it has stayed true for **`for`**. The `for` is what keeps a rolling restart from paging anyone.
- **`labels`** are added to the alert; Alertmanager routes on them, here `severity: page` to a phone and `ticket` to a queue.
- **`annotations`** are text for the people who receive it.

The thresholds, and why:

| Alert | Threshold | Why |
| --- | --- | --- |
| Under min ISR | above 0 for 1 minute | producers with `acks=all` fail now |
| Offline partitions | above 0 for 1 minute | no leader: no reads, no writes |
| Active controllers | not exactly 1 for 1 minute | none means no metadata changes and no failover |
| Under-replicated | above 0 for 10 minutes | expected during restarts; a problem if it stays |
| Fenced brokers | above 0 for 5 minutes | a broker is out of service |
| Handler or network idle | below 0.3 for 15 minutes | the monitoring page's "ideally > 0.3"; latency will follow |
| Produce 99th percentile | above your target for 10 minutes | the producers' SLO |
| Lag growing | rising over 15 minutes, above a floor, for 30 minutes | a consumer slower than its input (last lesson) |
| Disk | log directories above 80% full | Kafka stops a log directory when its disk is full |

Disk comes from the operating system, through the node exporter, not from JMX. And one alert that is not about Kafka at all: the exporter's target being down (`up == 0`), because a broker that cannot be scraped reports every other alert as fine.

## Web UIs

Dashboards show trends; a web UI answers "what is in this topic, who reads it". **kafbat/kafka-ui** (the community fork of Provectus kafka-ui, 1.5.0 in April 2026) and **AKHQ** (0.28.0, August 2026) are open-source UIs that browse topics and messages, list groups with their lag per partition, reset offsets, and manage Connect and schema registries. They connect as admin clients and keep no history, so they complement Prometheus rather than replace it, and an exposed UI with admin rights is a security risk: put it behind authentication.

```mistakes
- **Scraping / on JMX exporter 1.x.** Metrics moved to /metrics in 1.0.1; set httpServer.metrics.path in 1.6+ only if you need another path.
- **Exporting every MBean with one catch-all rule.** Per-partition MBeans on a big broker make series counts explode; write rules and use includeObjectNames.
- **Graphing a meter's OneMinuteRate instead of rate() over its Count.** Prometheus computes the rate better from the counter.
- **Alerts without for:.** Every rolling restart pages someone.
- **No alert on the exporter itself.** A broker that is not scraped looks healthy.
- **Leaving remote JMX open because the exporter is in.** The Java agent needs no JMX port; close it.
```

## How others do it

Every system answers the same question, "how do I see inside it", in one of three ways: a protocol to query (JMX), an HTTP endpoint in the metrics format of the day (Prometheus), or the cloud's monitoring service.

| Platform | Where the metrics come from | Prometheus | Backlog or lag metric |
| --- | --- | --- | --- |
| Kafka | JMX MBeans in every JVM | through the JMX exporter agent; lag from a separate exporter | none on the broker; computed from commits |
| RabbitMQ | built in; management UI for a live view | `rabbitmq_prometheus` plugin on port 15692, `/metrics`, `/metrics/per-object`, `/metrics/detailed` | messages ready and unacknowledged per queue |
| NATS | HTTP monitoring port (8222 by convention): `/varz`, `/connz`, `/routez`, `/jsz`, `/healthz`, JSON on demand | NATS Surveyor, or the Prometheus NATS exporter | pending and unacknowledged per JetStream consumer, in `/jsz` |
| Pulsar | broker serves Prometheus format natively at `/metrics/` on port 8080 | native | `pulsar_storage_backlog_size`, `pulsar_broker_msg_backlog` |
| Redpanda | admin API port 9644: `/public_metrics` and `/metrics` | native | `redpanda_kafka_consumer_group_lag_max` and `_sum`, when enabled |
| Redis Streams | `INFO`, `XINFO` | through a Redis exporter | `XINFO GROUPS` per group |
| MSK | CloudWatch, at four monitoring levels; open monitoring | open monitoring: the JMX and node exporters on the brokers | `MaxOffsetLag`, `SumOffsetLag`, `EstimatedMaxTimeLag` |
| Kinesis | CloudWatch | no | `GetRecords.IteratorAgeMilliseconds` |
| Pub/Sub | Cloud Monitoring | no | unacknowledged messages, oldest unacknowledged message age |
| Event Hubs | Azure Monitor | no | message and request counts; consumer group lag only in the premium and dedicated tiers' application metrics logs |

- **RabbitMQ** builds Prometheus support in: `rabbitmq-plugins enable rabbitmq_prometheus` exposes "the metrics on a dedicated TCP port, 15692 by default". `/metrics` returns aggregated metrics by default, because per-queue metrics on a big broker are "very computationally expensive"; `/metrics/per-object` returns them all and `/metrics/detailed` only the groups asked for. The management UI on 15672 also shows metrics, but "by design doesn't try to be a long term metric collection solution". Queue depth plays the part of lag: a queue whose ready count grows has slow consumers ([RabbitMQ Prometheus](https://www.rabbitmq.com/docs/prometheus)).
- **NATS** serves JSON from a monitoring port that is "off until you turn it on: set http_port: 8222 in the node's config, or pass -m 8222". `/varz` is the server, `/connz` its clients, `/routez` its cluster routes, `/jsz` its JetStream state; nothing is pushed, a GET returns a snapshot ([NATS monitoring](https://docs.nats.io/running-a-nats-service/nats_admin/monitoring)). **NATS Surveyor** "polls the NATS server for Statz messages to generate data for Prometheus", one exporter for a whole deployment through the system account, serving on port 7777; it needs the system account enabled ([Surveyor](https://github.com/nats-io/nats-surveyor), a nats-io project that its README says "has been used extensively by Synadia", the company behind NATS).
- **Pulsar** brokers expose "metrics ... under /metrics/ at port 8080" in Prometheus format, with no agent; BookKeeper and ZooKeeper serve theirs on port 8000. Backlog is first-class: `pulsar_storage_backlog_size` is "The total backlog size of this topic (in bytes)", what its subscriptions have not acknowledged yet (per namespace instead when topic-level metrics are turned off), and `pulsar_broker_msg_backlog` counts the backlog in entries for the whole broker ([Pulsar metrics](https://pulsar.apache.org/docs/next/reference-metrics/)).
- **Redpanda** speaks the Kafka protocol but not JMX: it "exports metrics through two endpoints on the Admin API port (default: 9644)". `/public_metrics` has low-cardinality `redpanda_` metrics for dashboards; `/metrics` has the internal `vectorized_` ones for debugging. Unlike Kafka, the broker can compute group lag itself, `redpanda_kafka_consumer_group_lag_max` and `_sum`, after `rpk cluster config set enable_consumer_group_metrics '["group", "partition", "consumer_lag"]'`, at some cost in broker work ([Redpanda monitoring](https://docs.redpanda.com/current/manage/monitoring/), vendor documentation).
- **Redis Streams** report per-group state in `XINFO GROUPS`, including pending entries and, since Redis 7, the group's lag; the Redis course reads them.
- **Amazon MSK** publishes CloudWatch metrics at four levels, `DEFAULT`, `PER_BROKER`, `PER_TOPIC_PER_BROKER` and `PER_TOPIC_PER_PARTITION`; "DEFAULT-level metrics are free". Its lag metrics include `EstimatedMaxTimeLag`, a "Time estimate (in seconds) to drain MaxOffsetLag". **Open monitoring** runs the same JMX exporter this lesson configured, plus a node exporter, on the brokers for your Prometheus to scrape ([MSK metrics](https://docs.aws.amazon.com/msk/latest/developerguide/metrics-details.html), [open monitoring](https://docs.aws.amazon.com/msk/latest/developerguide/open-monitoring.html)).
- **Kinesis Data Streams** measures lag in time directly: `GetRecords.IteratorAgeMilliseconds` is "the difference between the current time and when the last record of the GetRecords call was written to the stream", and "A value of zero indicates that the records being read are completely caught up" ([Kinesis CloudWatch](https://docs.aws.amazon.com/streams/latest/dev/monitoring-with-cloudwatch.html)).
- **Pub/Sub** offers the count of unacknowledged messages and the **oldest unacknowledged message age** per subscription in Cloud Monitoring, and warns, as the last lesson did, that "the absolute number of unacknowledged messages is not necessarily meaningful. A backlog of a million messages might be acceptable for a million message-per-second subscription, but unacceptable for a one message-per-second subscription" ([Pub/Sub monitoring](https://cloud.google.com/pubsub/docs/monitoring)).
- **Event Hubs** "creates monitoring data using Azure Monitor": `IncomingMessages`, `OutgoingMessages`, `ThrottledRequests`, `ServerErrors` and more, per hub with the `EntityName` dimension. Its metric list has no consumer group lag; the premium and dedicated tiers log one instead, `ConsumerLag` "per partition and per consumer group" in their application metrics logs, for Kafka consumers the distance from the last committed offset to the end of the partition ([Event Hubs monitoring](https://learn.microsoft.com/en-us/azure/event-hubs/monitor-event-hubs-reference)).

**When you would pick it:** Kafka's JMX plus the exporter when you run the cluster and already have Prometheus, accepting an agent per JVM and a separate lag exporter; Pulsar or Redpanda when you want Prometheus metrics, and with Redpanda group lag, from the broker with no agent; RabbitMQ's plugin when queue depth is the number you need; NATS when a JSON snapshot per server is enough and one Surveyor covers the fleet; a managed service's CloudWatch, Cloud Monitoring or Azure Monitor metrics when the rest of your alerting already lives there, with Kinesis and Pub/Sub giving lag in time out of the box, which Kafka makes you compute.

## Practice

```quiz
id: ms-agent
question: Why does the JMX exporter's documentation recommend the Java agent over the standalone exporter?
options:
  - The agent supports more metrics
  - text: It runs inside the broker's JVM and reads MBeans directly, so no remote JMX port has to be opened
    correct: true
  - The standalone exporter is deprecated
  - Prometheus cannot scrape the standalone exporter
explain: The agent avoids remote JMX and RMI entirely.
```

```quiz
id: ms-path
question: "After upgrading the JMX exporter from 0.20 to 1.7, curl http://broker:9404/ returns no metrics. Why?"
options:
  - The agent failed to start
  - text: Since 1.0.1 metrics are served on /metrics, not on the root path
    correct: true
  - 1.7 serves metrics only over OpenTelemetry
  - Port 9404 changed to 9090
explain: Change the URL to /metrics; 1.6 added httpServer.metrics.path to choose another path.
```

```quiz
id: ms-first-match
question: "A rules file has a generic rule for kafka.(\\w+)<type=(.+), name=(.+)><>Value first, and a specific rule for NetworkProcessorAvgIdlePercent after it. What does the specific rule do?"
options:
  - It overrides the generic rule
  - text: Nothing for that gauge, because rules stop at the first match and the generic one matches it first
    correct: true
  - Both rules export a series
  - The exporter refuses the file
explain: Put specific rules before generic ones.
```

```quiz
id: ms-counter
question: Why does a good rules file export a meter's Count as a COUNTER and not its OneMinuteRate?
options:
  - OneMinuteRate is always 0
  - text: Prometheus computes exact rates over any window from a counter with rate(); the moving average lags and cannot be re-aggregated
    correct: true
  - Counters use less memory in the broker
  - Grafana cannot draw gauges
explain: Keep the raw counter and let the query decide the window.
```

```quiz
id: ms-for
question: What does for 10m on the under-replicated alert achieve?
options:
  - It checks every 10 minutes
  - text: The alert fires only if the condition stays true for 10 minutes, so a rolling restart does not page
    correct: true
  - It silences the alert for 10 minutes after it fires
  - It keeps 10 minutes of history
explain: A partition is briefly under-replicated during every broker restart.
```

```quiz
id: ms-compare
question: Which platform publishes the consumer's lag as a time, out of the box?
options:
  - Apache Kafka
  - RabbitMQ
  - text: Kinesis Data Streams, with GetRecords.IteratorAgeMilliseconds
    correct: true
  - NATS, with /varz
explain: Kafka needs record timestamps or an estimate; Kinesis and Pub/Sub give the age of the data directly.
```

```task
id: ms-scrape
title: A tiny exporter by hand
goal: |
  The node already runs with remote JMX on port 9999, and the topic `signups` has 400 records. Write a script `~/lab/monitoring/scrape.sh` that reads three values from the broker with `kafka-jmx.sh` and prints them in the Prometheus text format, exactly these six lines with the live values:

      # TYPE kafka_under_replicated_partitions gauge
      kafka_under_replicated_partitions 0
      # TYPE kafka_active_controller_count gauge
      kafka_active_controller_count 1
      # TYPE kafka_messages_in_total counter
      kafka_messages_in_total{topic="signups"} 400

  The last value is the `Count` of `MessagesInPerSec` for `signups`. Do not restart the node: its counters would start again from 0.
setup: |
  @include shared/monitoring.sh
  mkdir -p /home/learner/lab/monitoring
  rm -f /home/learner/lab/monitoring/scrape.sh
  jmx_on
  have=$($kbin/kafka-jmx.sh --jmx-url $J --object-name kafka.server:type=BrokerTopicMetrics,name=MessagesInPerSec,topic=signups --attributes Count --one-time true 2>/dev/null | tail -1 | cut -d, -f2)
  if [ "$have" != "400" ]; then
    fresh_topic signups 2
    seq 1 400 | sed 's/^/user-/' | kcat -b localhost:9092 -P -t signups
  fi
folder: /home/learner/lab/monitoring
hints:
  - "One function does each read: `v() { kafka-jmx.sh --jmx-url \"$J\" --object-name \"$1\" --attributes \"$2\" --one-time true 2>/dev/null | tail -1 | cut -d, -f2; }`, then `echo \"kafka_active_controller_count $(v kafka.controller:type=KafkaController,name=ActiveControllerCount Value)\"`."
  - "Write the file with `cat > ~/lab/monitoring/scrape.sh <<'EOF'` ... `EOF`; the quotes around EOF keep `$` as it is."
checks:
  - name: scrape.sh prints the six lines with the live values
    run: sh /home/learner/lab/monitoring/scrape.sh 2>/dev/null
    expect: |
      # TYPE kafka_under_replicated_partitions gauge
      kafka_under_replicated_partitions 0
      # TYPE kafka_active_controller_count gauge
      kafka_active_controller_count 1
      # TYPE kafka_messages_in_total counter
      kafka_messages_in_total{topic="signups"} 400
  - name: the script reads the broker with kafka-jmx.sh
    run: grep -c 'kafka-jmx' /home/learner/lab/monitoring/scrape.sh
    match: '[1-9][0-9]*'
solution: |
  cat > ~/lab/monitoring/scrape.sh <<'EOF'
  J=service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi
  v() { kafka-jmx.sh --jmx-url "$J" --object-name "$1" --attributes "$2" --one-time true 2>/dev/null | tail -1 | cut -d, -f2; }
  echo '# TYPE kafka_under_replicated_partitions gauge'
  echo "kafka_under_replicated_partitions $(v kafka.server:type=ReplicaManager,name=UnderReplicatedPartitions Value)"
  echo '# TYPE kafka_active_controller_count gauge'
  echo "kafka_active_controller_count $(v kafka.controller:type=KafkaController,name=ActiveControllerCount Value)"
  echo '# TYPE kafka_messages_in_total counter'
  echo "kafka_messages_in_total{topic=\"signups\"} $(v kafka.server:type=BrokerTopicMetrics,name=MessagesInPerSec,topic=signups Count)"
  EOF
  sh ~/lab/monitoring/scrape.sh
```
