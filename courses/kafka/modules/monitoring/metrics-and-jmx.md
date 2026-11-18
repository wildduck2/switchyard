---
id: metrics-and-jmx
title: Metrics, MBeans and JMX
summary: "Every Kafka process keeps its metrics in memory and publishes them as JMX MBeans. Turn on remote JMX for the lab node with JMX_PORT, read MBeans with kafka-jmx.sh once and as a series, take an MBean name apart, and learn what a gauge, a meter and a histogram look like as attributes."
minutes: 40
objectives:
  - Say where Kafka's metrics live, Yammer on the broker and Kafka Metrics in the clients, and how JMX publishes both
  - Restart the node with remote JMX on port 9999 using `JMX_PORT`, and read the JVM options it adds
  - Read MBeans with `kafka-jmx.sh` using `--object-name`, `--attributes`, `--one-time`, `--reporting-interval`, `--report-format` and `--date-format`
  - Take an MBean name apart into domain, type, name and tags, and query many with a pattern
  - Tell a gauge, a meter and a histogram apart by their attributes
  - Say why remote JMX must be secured in production and how
sources:
  - title: "Monitoring"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "JmxTool.java (4.4.0), the tool behind kafka-jmx.sh"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/JmxTool.java
  - title: "kafka-run-class.sh (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/bin/kafka-run-class.sh
  - title: "KafkaMetricsGroup.java (4.4.0), how broker MBean names are built"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/server-common/src/main/java/org/apache/kafka/server/metrics/KafkaMetricsGroup.java
  - title: "Monitoring and Management Using JMX Technology (Java SE 25)"
    url: https://docs.oracle.com/en/java/javase/25/management/monitoring-and-management-using-jmx-technology.html
resources:
  - title: "ObjectName (Java SE 25 API)"
    url: https://docs.oracle.com/en/java/javase/25/docs/api/java.management/javax/management/ObjectName.html
    kind: reference
    note: The exact rules for MBean names and the patterns kafka-jmx.sh accepts.
---

## Where the numbers live

A Kafka broker counts everything it does: bytes in, requests handled, partitions led, time spent per request. The monitoring page says how: "Kafka uses Yammer Metrics for metrics reporting in the server. The Java clients use Kafka Metrics, a built-in metrics registry that minimizes transitive dependencies pulled into client applications. Both expose metrics via JMX and can be configured to report stats using pluggable stats reporters to hook up to your monitoring system."

So there are two registries in one broker. Most broker metrics (`BytesInPerSec`, `UnderReplicatedPartitions`, request times) are Yammer metrics. Newer parts of the broker, such as the KRaft layer and the group coordinator, use Kafka Metrics, the same library the clients use. You can tell them apart by their names, as below.

**JMX** (Java Management Extensions) is the JVM's built-in way to publish such values. Each value lives in an **MBean** (managed bean), an object registered under a name, with **attributes** that a tool reads. Every JVM has some out of the box, such as `java.lang:type=Memory`; Kafka registers hundreds more. Nothing is sent anywhere: a monitoring tool connects and asks. That is why this module is about reading MBeans first. Dashboards, exporters and alerts all start there.

## Remote JMX is off

The monitoring page again: "Apache Kafka disables remote JMX by default. You can enable remote monitoring using JMX by setting the environment variable JMX_PORT for processes started using the CLI." Look at the JMX options the lab node runs with now:

```console runnable
$ ps -o args= -p "$(pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties')" | tr ' ' '\n' | grep jmxremote
-Dcom.sun.management.jmxremote=true
-Dcom.sun.management.jmxremote.authenticate=false
-Dcom.sun.management.jmxremote.ssl=false
```

- **`ps -o args= -p PID`** prints the process's full command line; **`tr ' ' '\n'`** puts each argument on its own line; **`grep jmxremote`** keeps the JMX ones.
- **`pgrep -f 'kafka[.]Kafka ...'`** finds the node's Java process by its main class and config file. `[.]` matches a dot but not the pattern's own text.

These three come from `kafka-run-class.sh`, which every Kafka script ends in. When `KAFKA_JMX_OPTS` is unset it sets `-Dcom.sun.management.jmxremote=true -Dcom.sun.management.jmxremote.authenticate=false -Dcom.sun.management.jmxremote.ssl=false`. They switch the JVM's management agent on, with no password and no TLS, but give it no port, so only a tool on the same machine, attaching as the same user, could read it. The node has a Java runtime only, not the JDK's `jconsole` or attach tools, so here that means nobody.

`JMX_PORT` is what opens it to the network. The same script:

```sh
if [  $JMX_PORT ]; then
  KAFKA_JMX_OPTS="$KAFKA_JMX_OPTS -Dcom.sun.management.jmxremote.port=$JMX_PORT "
  if ! echo "$KAFKA_JMX_OPTS" | grep -qF -- '-Dcom.sun.management.jmxremote.rmi.port=' ; then
    # If unset, set the RMI port to address issues with monitoring Kafka running in containers
    KAFKA_JMX_OPTS="$KAFKA_JMX_OPTS -Dcom.sun.management.jmxremote.rmi.port=$JMX_PORT"
  fi
fi
```

Remote JMX runs over Java RMI, which needs two ports: a **registry** port, where a client looks the connector up, and an **RMI server** port, where it then talks to it. Left alone, the second is random, which breaks behind a firewall or in a container that publishes only known ports. The script pins both to `JMX_PORT`.

## Restart the node with JMX on 9999

The lab's start script, `/usr/local/lib/sandbox/start.d/kafka`, waits for the broker by running `kafka-topics.sh` until it answers. Started with `JMX_PORT` in its environment, that `kafka-topics.sh` would inherit it too and try to open port 9999 for itself, which the broker already holds. So start the node by hand, with the same command the start script uses plus `JMX_PORT`:

```sh runnable
pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
i=0; while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
env LOG_DIR=/var/log/kafka KAFKA_HEAP_OPTS='-Xmx256m -Xms256m' JMX_PORT=9999 kafka-server-start.sh -daemon /etc/kafka/server.properties
i=0; until kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null 2>&1 || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
grep 'Kafka Server started' /var/log/kafka/kafkaServer.out
```

- **`pkill -f ...`** sends the node SIGTERM, and it shuts down cleanly. **The first loop** waits, at most 60 seconds, until the process is gone.
- **`env LOG_DIR=... KAFKA_HEAP_OPTS=... JMX_PORT=9999 kafka-server-start.sh`** runs the start script with three variables set for this one command only: the log directory and the 256 MB heap the lab always uses ([[configuration-and-tuning]] explains both), and the JMX port. `-daemon` starts the broker in the background with its console output in `kafkaServer.out`.
- **The second loop** waits, at most 60 seconds, until the broker answers on 9092. This `kafka-topics.sh` has no `JMX_PORT`, because `env` set it only for the start command.
- **`grep 'Kafka Server started'`** finds the line the broker logs when it is up. `-daemon` starts `kafkaServer.out` afresh, so the line is from this start.

```console
[2026-11-14 10:41:12,804] INFO [KafkaRaftServer nodeId=1] Kafka Server started (kafka.server.KafkaRaftServer)
```

Now the JMX options again:

```console runnable
$ ps -o args= -p "$(pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties')" | tr ' ' '\n' | grep jmxremote
-Dcom.sun.management.jmxremote=true
-Dcom.sun.management.jmxremote.authenticate=false
-Dcom.sun.management.jmxremote.ssl=false
-Dcom.sun.management.jmxremote.port=9999
-Dcom.sun.management.jmxremote.rmi.port=9999
```

The two new ones are the registry and RMI ports. Anything that can reach port 9999 can now read every metric, and, since `authenticate=false`, also call MBean operations, which on a JVM include triggering a heap dump or changing log levels. The monitoring page is direct about it: "You must enable security when enabling remote JMX in production scenarios to ensure that unauthorized users cannot monitor or control your broker or application as well as the platform on which these are running." In production, set `KAFKA_JMX_OPTS` yourself with `jmxremote.authenticate=true`, a password and an access file, and `jmxremote.ssl=true`, as the Java JMX guide describes; or bind JMX to localhost and let an agent inside the JVM do the exporting, as the last lesson of this module does.

The sandbox's reset starts the node normally again at the next lesson, so each lesson of this module that needs JMX turns it on with the same block.

## kafka-jmx.sh

`kafka-jmx.sh` runs `org.apache.kafka.tools.JmxTool`, whose help line is "Dump JMX values to standard output." It connects to a JMX URL, finds the MBeans you name, reads their attributes and prints them. Keep the URL in a shell variable, since every command needs it:

```console runnable
$ J=service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi

$ kafka-jmx.sh --jmx-url $J --object-name kafka.server:type=ReplicaManager,name=UnderReplicatedPartitions --one-time true
Trying to connect to JMX url: service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi
"time","kafka.server:type=ReplicaManager,name=UnderReplicatedPartitions:Value"
1794711379252,0
```

- **`--jmx-url`** is a JMX service URL: connect over RMI, look the connector up in the registry at `localhost:9999` under the name `jmxrmi`. The default is `service:jmx:rmi:///jndi/rmi://:9999/jmxrmi`, port 9999 on the local host, so on this node the option could be left out; it is spelled out here because on a real broker the host differs.
- **`--object-name`** names the MBean. It may be given several times, and may be a pattern (below). Without it the tool reads every MBean in the JVM.
- **`--one-time true`** reads once and exits. Without it the tool reads every `--reporting-interval` milliseconds, 2000 by default, until it is stopped.
- **`Trying to connect to JMX url: ...`** goes to **stderr**: the source says it prints there "because system tests parse the output". If the port is closed, more lines follow on stderr, with stack traces, for 10 seconds of retries, then `Could not connect to JMX url ... after 10000 ms.` and exit status 1.
- **The header** lists the columns, quoted: `time`, then one column per attribute, named `MBEAN:ATTRIBUTE`. A gauge MBean has one attribute, `Value`.
- **The row**: `1794711379252` is the time of the read in milliseconds since 1970, then the value. Zero partitions are under-replicated, as you would hope on a single node.

From here on, `2>/dev/null` drops the connection line.

## Taking an MBean name apart

An MBean name is a **domain**, a colon, and **key properties** as `key=value` pairs:

```
kafka.server:type=BrokerTopicMetrics,name=BytesInPerSec,topic=orders
```

- **`kafka.server`** is the domain.
- **`type=BrokerTopicMetrics`** is the class that owns the metric.
- **`name=BytesInPerSec`** is the metric.
- **`topic=orders`** is a tag.

For the broker's Yammer metrics, Kafka builds the name in `KafkaMetricsGroup` as `group:type=TypeName,name=MetricName` followed by any tags. The domain is the area of the broker (`kafka.server`, `kafka.network`, `kafka.controller`, `kafka.log`), the type is the class that owns the metric, `name` is the metric, and tags such as `topic=orders` or `request=Produce` split it further. The monitoring page writes tags as `topic=([-.\w]+)`, a regex for any topic name, and adds "Omitting 'topic=(…)' will yield the all-topic rate": the same metric without the tag is the broker-wide total.

Kafka Metrics, the other registry, names MBeans `domain:type=GROUP,tag=value` and has one attribute per metric, named with dashes: `kafka.server:type=raft-metrics` has attributes `current-state`, `current-leader`, `commit-latency-avg` and more. The clients use the same form, such as `kafka.producer:type=producer-metrics,client-id=...` with the attribute `record-send-rate`. Lowercase, dashed names mean Kafka Metrics; CamelCase names with a `name=` property mean Yammer.

A **pattern** ends in `,*` (or uses `*` and `?` in a value) and matches every MBean that has at least the properties given. Quote it, so the shell does not expand the `*`:

```console runnable
$ kafka-jmx.sh --jmx-url $J --object-name 'kafka.server:type=ReplicaManager,*' --attributes Value --one-time true --report-format properties 2>/dev/null
time=1794711380035
kafka.server:type=ReplicaManager,name=AtMinIsrPartitionCount:Value=0
kafka.server:type=ReplicaManager,name=LeaderCount:Value=0
kafka.server:type=ReplicaManager,name=OfflineReplicaCount:Value=0
kafka.server:type=ReplicaManager,name=PartitionCount:Value=0
kafka.server:type=ReplicaManager,name=PartitionsWithLateTransactionsCount:Value=0
kafka.server:type=ReplicaManager,name=ProducerIdCount:Value=0
kafka.server:type=ReplicaManager,name=ReassigningPartitions:Value=0
kafka.server:type=ReplicaManager,name=UnderMinIsrPartitionCount:Value=0
kafka.server:type=ReplicaManager,name=UnderReplicatedPartitions:Value=0
```

- **`--attributes Value`** keeps only the attributes named, here `Value`, so only the gauges are listed. `ReplicaManager` also has meters, such as `IsrShrinksPerSec`, which have no `Value` and drop out.
- **`--report-format properties`** prints one `key=value` per line instead of one wide row, easier to read and to `grep`. The others are `original` (the default, a header and rows), `csv` (`key,"value"` per line) and `tsv` (key, tab, value).
- The keys are sorted, with `time` first.

`LeaderCount` and `PartitionCount` count the partitions this broker leads and holds, internal topics included. Both are 0 here because the fresh node has no topics at all: `__consumer_offsets` appears only when a group first uses it, and the metadata log, `__cluster_metadata`, is not a partition the ReplicaManager holds. `ProducerIdCount` and `PartitionsWithLateTransactionsCount` belong to idempotent and transactional producers ([[transactions-and-exactly-once]]), and `ReassigningPartitions` to moves between brokers ([[reassignment-and-scaling]]).

## Gauges, meters and histograms

The attributes an MBean has tell you what kind of metric it is. Read one of each, without `--attributes`, to see them all:

```console runnable
$ kafka-jmx.sh --jmx-url $J --object-name kafka.server:type=BrokerTopicMetrics,name=BytesInPerSec --one-time true --report-format properties 2>/dev/null
time=1794711380829
kafka.server:type=BrokerTopicMetrics,name=BytesInPerSec:Count=0
kafka.server:type=BrokerTopicMetrics,name=BytesInPerSec:EventType=bytes
kafka.server:type=BrokerTopicMetrics,name=BytesInPerSec:FifteenMinuteRate=0.0
kafka.server:type=BrokerTopicMetrics,name=BytesInPerSec:FiveMinuteRate=0.0
kafka.server:type=BrokerTopicMetrics,name=BytesInPerSec:MeanRate=0.0
kafka.server:type=BrokerTopicMetrics,name=BytesInPerSec:OneMinuteRate=0.0
kafka.server:type=BrokerTopicMetrics,name=BytesInPerSec:RateUnit=SECONDS

$ kafka-jmx.sh --jmx-url $J --object-name kafka.network:type=RequestMetrics,name=TotalTimeMs,request=Metadata --one-time true --report-format properties 2>/dev/null
time=1794711381556
kafka.network:type=RequestMetrics,name=TotalTimeMs,request=Metadata:50thPercentile=1.5
kafka.network:type=RequestMetrics,name=TotalTimeMs,request=Metadata:75thPercentile=5.0
kafka.network:type=RequestMetrics,name=TotalTimeMs,request=Metadata:95thPercentile=6.0
kafka.network:type=RequestMetrics,name=TotalTimeMs,request=Metadata:98thPercentile=6.0
kafka.network:type=RequestMetrics,name=TotalTimeMs,request=Metadata:999thPercentile=6.0
kafka.network:type=RequestMetrics,name=TotalTimeMs,request=Metadata:99thPercentile=6.0
kafka.network:type=RequestMetrics,name=TotalTimeMs,request=Metadata:Count=4
kafka.network:type=RequestMetrics,name=TotalTimeMs,request=Metadata:Max=6.0
kafka.network:type=RequestMetrics,name=TotalTimeMs,request=Metadata:Mean=2.5
kafka.network:type=RequestMetrics,name=TotalTimeMs,request=Metadata:Min=1.0
kafka.network:type=RequestMetrics,name=TotalTimeMs,request=Metadata:StdDev=2.380476142847616
```

| Kind | Attributes | What to read |
| --- | --- | --- |
| **Gauge** | `Value` | a level right now: partitions under-replicated, queue size, an idle fraction |
| **Meter** | `Count`, `MeanRate`, `OneMinuteRate`, `FiveMinuteRate`, `FifteenMinuteRate`, `EventType`, `RateUnit` | `Count` is the total since the broker started; the rates are per second |
| **Histogram** | `Count`, `Min`, `Max`, `Mean`, `StdDev`, `50thPercentile` to `999thPercentile` | a distribution, such as request times in ms |

- A **meter**'s **`Count`** only goes up, from 0 at start. **`MeanRate`** is `Count` divided by the uptime, useless after the first hour. **`OneMinuteRate`**, **`FiveMinuteRate`** and **`FifteenMinuteRate`** are exponentially weighted moving averages: they follow the real rate but lag behind it, the one-minute least. **`EventType`** (`bytes`) and **`RateUnit`** (`SECONDS`) say what is counted per what.
- A **histogram** keeps a sample, weighted toward the last few minutes, and reports its percentiles: `99thPercentile=6.0` means 99% of `Metadata` requests in the sample took 6 ms or less. **`999thPercentile`** is the 99.9th, which sorts before `99th` because the keys are sorted as text. `Count` is how many requests were measured since start, only 4 on a node that has just restarted. With so few, every percentile from the 95th up is simply the slowest request, the `Max` of 6 ms.

Rates are best computed from `Count`: two reads a known time apart, subtracted. Prometheus does exactly that with `rate()`, which is why exporters publish `Count` as a counter (last lesson).

Kafka Metrics MBeans are simpler: each attribute is one number, already a rate, an average, a maximum or a total, as its name says (`-rate`, `-avg`, `-max`, `-total`). The page: "All Kafka rate metrics have a corresponding cumulative count metric with suffix -total."

## A series over time

Without `--one-time`, the tool keeps reading. Bound it with `timeout`, so it stops by itself:

```console runnable
$ timeout 7 kafka-jmx.sh --jmx-url $J --object-name kafka.server:type=BrokerTopicMetrics,name=MessagesInPerSec --attributes Count,OneMinuteRate --reporting-interval 2000 --date-format HH:mm:ss 2>/dev/null
"time","kafka.server:type=BrokerTopicMetrics,name=MessagesInPerSec:Count","kafka.server:type=BrokerTopicMetrics,name=MessagesInPerSec:OneMinuteRate"
02:56:22,0,0.0
02:56:24,0,0.0
02:56:26,0,0.0
02:56:28,0,0.0
```

- **`timeout 7`** sends the tool SIGTERM after 7 seconds; its exit status is then 124. The tool reads once as soon as it has connected and then every 2 seconds, so how many reads fit depends on how fast the JVM starts: four here, three on a slower start.
- **`--attributes Count,OneMinuteRate`** is a comma-separated list.
- **`--reporting-interval 2000`** reads every 2000 ms. `-1` means once, like `--one-time`.
- **`--date-format HH:mm:ss`** prints the time with a Java `SimpleDateFormat` pattern instead of milliseconds.

Nothing is being produced, so the counts stay at 0. The next lesson runs a load and watches them move.

Two quirks from the source. `--one-time` is a flag that takes an optional value, and the tool only checks that it is present, so `--one-time false` also reads once. And with `--attributes` and MBean names (not patterns), a row prints only if every MBean named has every attribute named: a misspelled attribute prints neither header nor rows, and the tool exits 0. If a command prints nothing, check the spelling first. A pattern is more forgiving, as the `ReplicaManager` read showed: an MBean without the attribute is left out, and only if none has it does the tool stop with `No matched attributes for the queried objects` and exit 1. The same message and exit 1 come from a name that matches no MBean at all. `--wait` makes the tool wait up to 10 seconds for MBeans that do not exist yet, such as a per-topic metric before the topic's first record; it works only with names, not patterns.

```mistakes
- **Exporting JMX_PORT in your shell.** Every Kafka script you run afterwards tries to open the same port and fails with `Port already in use`. Set it for the one start command with `env`, as here, or in the broker's service unit.
- **Opening remote JMX without authentication.** Anyone who reaches the port can read everything and call operations. Secure it with KAFKA_JMX_OPTS or keep it on localhost.
- **Forgetting the RMI port behind a firewall.** Without `jmxremote.rmi.port` the second connection goes to a random port; Kafka's script sets it to JMX_PORT for you.
- **Reading MeanRate as the current rate.** It is the average since start; use OneMinuteRate, or better, the difference between two Counts.
- **Expecting output from a misspelled attribute.** On a named MBean, kafka-jmx.sh prints nothing at all and exits 0.
- **Leaving the pattern unquoted.** The shell may expand the `*` against files in the current directory.
```

## Practice

```quiz
id: mj-registries
question: Which statement about Kafka's metrics is right?
options:
  - The broker sends its metrics to a monitoring server every minute
  - text: The broker keeps metrics in Yammer and Kafka Metrics registries and publishes them as JMX MBeans that tools read
    correct: true
  - Metrics are written to the __metrics topic
  - Only the clients have metrics; the broker has logs
explain: JMX is pull-based; nothing leaves the broker until something asks.
```

```quiz
id: mj-jmx-port
question: What does setting JMX_PORT=9999 before kafka-server-start.sh change?
options:
  - It turns on the JVM's management agent, which is off otherwise
  - text: It adds -Dcom.sun.management.jmxremote.port=9999 and the same rmi.port, so tools can connect over the network
    correct: true
  - It turns on JMX authentication
  - It makes the broker push metrics to port 9999
explain: The agent is already on for local use; JMX_PORT opens a registry and RMI port, both 9999.
```

```quiz
id: mj-meter
question: "kafka-jmx.sh shows a meter with Count=480000 and OneMinuteRate=0.0. What happened?"
options:
  - The metric is broken
  - text: The broker counted 480000 events since it started, but none in the last minute or so
    correct: true
  - 480000 events arrived in the last minute
  - The counter was reset a minute ago
explain: Count is cumulative since start; the one-minute rate decays to zero when traffic stops.
```

```quiz
id: mj-pattern
question: "What does --object-name 'kafka.server:type=BrokerTopicMetrics,name=BytesInPerSec,*' match?"
options:
  - Only the all-topic meter
  - text: The all-topic BytesInPerSec meter and every per-topic one
    correct: true
  - Every BrokerTopicMetrics MBean
  - Nothing; patterns need --wait
explain: A ,* pattern matches every name with at least those properties, with or without more tags.
```

```quiz
id: mj-histogram
question: Which attributes tell you a request-time MBean is a histogram?
options:
  - Value
  - text: Percentiles such as 50thPercentile and 99thPercentile, with Min, Max, Mean and Count
    correct: true
  - OneMinuteRate and RateUnit
  - records-lag-max
explain: Gauges have Value, meters have rates, histograms have percentiles.
```

```command
id: mj-one-time
question: Read the Value of kafka.controller:type=KafkaController,name=ActiveControllerCount once, over JMX at service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi.
accept:
  - kafka-jmx.sh --jmx-url service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi --object-name kafka.controller:type=KafkaController,name=ActiveControllerCount --attributes Value --one-time true
  - kafka-jmx.sh --jmx-url service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi --object-name kafka.controller:type=KafkaController,name=ActiveControllerCount --one-time true
pattern: '^kafka-jmx\.sh (?=.*--jmx-url service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi)(?=.*--object-name kafka\.controller:type=KafkaController,name=ActiveControllerCount)(?=.*--one-time)(?:--jmx-url service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi|--object-name kafka\.controller:type=KafkaController,name=ActiveControllerCount|--attributes Value|--one-time true|--one-time| )+$'
placeholder: kafka-jmx.sh …
```

```task
id: mj-count-records
title: Count a topic's records from JMX
goal: |
  Restart the node with remote JMX on port 9999. Then send exactly 300 records to the topic `pageviews` (for example `seq 1 300 | kcat -b localhost:9092 -P -t pageviews`), and write the broker's count of messages appended to `pageviews`, read from its `MessagesInPerSec` meter for that topic, as a bare number to `~/lab/monitoring/pageviews.txt`.
setup: |
  @include shared/monitoring.sh
  mkdir -p /home/learner/lab/monitoring
  rm -f /home/learner/lab/monitoring/pageviews.txt
  fresh_topic pageviews 3
folder: /home/learner/lab/monitoring
hints:
  - "Stop the node with `pkill`, wait, then `env LOG_DIR=/var/log/kafka KAFKA_HEAP_OPTS='-Xmx256m -Xms256m' JMX_PORT=9999 kafka-server-start.sh -daemon /etc/kafka/server.properties`, and wait until `kafka-topics.sh --list` answers."
  - "The MBean is `kafka.server:type=BrokerTopicMetrics,name=MessagesInPerSec,topic=pageviews`; its attribute is `Count`."
  - "`... --one-time true 2>/dev/null | tail -1 | cut -d, -f2` leaves only the number."
checks:
  - name: The node runs with remote JMX on 9999
    run: ps -o args= -p "$(pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' | head -1)" | tr ' ' '\n' | grep -c 'jmxremote[.]port=9999'
    expect: "1"
  - name: The broker counted 300 messages for pageviews
    run: kafka-jmx.sh --jmx-url service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi --object-name kafka.server:type=BrokerTopicMetrics,name=MessagesInPerSec,topic=pageviews --attributes Count --one-time true 2>/dev/null | tail -1 | cut -d, -f2
    expect: "300"
    within: 30
  - name: pageviews.txt holds that count
    run: cat /home/learner/lab/monitoring/pageviews.txt
    expect: "300"
solution: |
  pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
  i=0; while pgrep -f 'kafka[.]Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
  env LOG_DIR=/var/log/kafka KAFKA_HEAP_OPTS='-Xmx256m -Xms256m' JMX_PORT=9999 kafka-server-start.sh -daemon /etc/kafka/server.properties
  i=0; until kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null 2>&1 || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
  seq 1 300 | kcat -b localhost:9092 -P -t pageviews
  kafka-jmx.sh --jmx-url service:jmx:rmi:///jndi/rmi://localhost:9999/jmxrmi --object-name kafka.server:type=BrokerTopicMetrics,name=MessagesInPerSec,topic=pageviews --attributes Count --one-time true 2>/dev/null | tail -1 | cut -d, -f2 > ~/lab/monitoring/pageviews.txt
```
