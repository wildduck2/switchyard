---
id: the-os-and-the-jvm
title: The OS and the JVM
summary: "A broker is a JVM on Linux, and both need a few settings: a small fixed heap and the rest of memory left to the page cache, G1 with the flags kafka-run-class.sh already passes, a GC log, a file-descriptor limit and vm.max_map_count sized for the partitions, and little or no swapping. Read each on the lab's node, restart it with a different heap, and end with how RabbitMQ, NATS, Pulsar, Redpanda and the managed services keep and change their configuration."
minutes: 40
objectives:
  - Size a broker's heap and leave the rest of memory to the page cache, following the Java version and hardware pages
  - Find the JVM flags a broker runs with, name the variables they come from (`KAFKA_HEAP_OPTS`, `KAFKA_JVM_PERFORMANCE_OPTS`, `KAFKA_GC_LOG_OPTS`, `KAFKA_OPTS`), and read the GC log
  - Check the broker's open-files limit and memory maps against the partitions it holds, and explain `vm.max_map_count`
  - Explain what swapping does to a JVM broker and what `vm.swappiness` changes
  - Compare how RabbitMQ, NATS, Pulsar, Redpanda and managed Kafka services store configuration and change it at runtime
sources:
  - title: "Java version"
    url: https://kafka.apache.org/44/operations/java-version/
  - title: "Hardware and OS"
    url: https://kafka.apache.org/44/operations/hardware-and-os/
  - title: "kafka-run-class.sh, 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/bin/kafka-run-class.sh
  - title: "kafka-server-start.sh, 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/bin/kafka-server-start.sh
  - title: "Linux kernel: /proc/sys/vm (max_map_count, swappiness)"
    url: https://docs.kernel.org/admin-guide/sysctl/vm.html
  - title: "Confluent Platform: running Kafka in production (vendor documentation)"
    url: https://docs.confluent.io/platform/current/kafka/deployment.html
  - title: "RabbitMQ: configuration"
    url: https://www.rabbitmq.com/docs/configure
  - title: "RabbitMQ: policies and operator policies"
    url: https://www.rabbitmq.com/docs/policies
  - title: "NATS: server configuration"
    url: https://docs.nats.io/running-a-nats-service/configuration
  - title: "NATS: config management and live reload"
    url: https://docs.nats.io/running-a-nats-service/nats_admin/signals
  - title: "Pulsar: managing brokers (dynamic configuration)"
    url: https://pulsar.apache.org/docs/next/admin-api-brokers/
  - title: "Pulsar: managing namespaces (policies)"
    url: https://pulsar.apache.org/docs/next/admin-api-namespaces/
  - title: "Redpanda: configure cluster properties (vendor documentation)"
    url: https://docs.redpanda.com/current/manage/cluster-maintenance/cluster-property-configuration/
  - title: "Amazon MSK: custom configurations"
    url: https://docs.aws.amazon.com/msk/latest/developerguide/msk-configuration-properties.html
  - title: "Confluent Cloud: broker and cluster settings (vendor documentation)"
    url: https://docs.confluent.io/cloud/current/clusters/broker-config.html
---

## A small heap and a large page cache

[[the-log-on-disk]] showed why a broker keeps its data in the operating system's page cache rather than in the JVM: no garbage to collect, no cold start after a restart. The consequence for sizing is that a broker needs much less heap than its machine has memory, and the rest should be left free for the cache.

The Java version page gives the arguments it calls typical for a production broker ([Java version](https://kafka.apache.org/44/operations/java-version/)):

```text
-Xmx6g -Xms6g -XX:MetaspaceSize=96m -XX:+UseG1GC
-XX:MaxGCPauseMillis=20 -XX:InitiatingHeapOccupancyPercent=35 -XX:G1HeapRegionSize=16M
-XX:MinMetaspaceFreeRatio=50 -XX:MaxMetaspaceFreeRatio=80 -XX:+ExplicitGCInvokesConcurrent
```

and the cluster they ran on, one of LinkedIn's busiest: 60 brokers, 50,000 partitions, 300 MB/s in and over 1 GB/s out, with "a 90% GC pause time of about 21ms". Six gigabytes of heap for that much traffic. Confluent's production guide, a vendor's document, says the same in other words: Kafka "does not require setting heap sizes more than 6 GB", which leaves "a file system cache of up to 28-30 GB on a 32 GB machine" ([Confluent deployment](https://docs.confluent.io/platform/current/kafka/deployment.html)).

For the cache, the hardware page offers a rule of thumb: buffer about 30 seconds of writes, so "compute your memory need as write_throughput*30" ([hardware and OS](https://kafka.apache.org/44/operations/hardware-and-os/)). A broker taking 100 MB/s wants about 3 GB of page cache just to serve consumers that are a little behind from memory rather than from disk.

- **`-Xms` equal to `-Xmx`** gives the JVM its whole heap at start, so it never pauses to grow it.
- **G1** (`-XX:+UseG1GC`) is the collector Kafka's scripts choose, with a 20 ms pause target.
- **Too large a heap** is not harmless: it takes memory from the page cache and makes each collection scan more.

## The flags the lab's broker runs with

Ask the running process:

```console runnable
$ ps -o args= -p "$(pgrep -f 'kafka\.Kafka /etc/kafka/server.properties')" | tr ' ' '\n' | grep -E '^-X'
-Xmx256m
-Xms256m
-XX:+UseG1GC
-XX:MaxGCPauseMillis=20
-XX:InitiatingHeapOccupancyPercent=35
-XX:+ExplicitGCInvokesConcurrent
-XX:MaxInlineLevel=15
-Xlog:gc*:file=/var/log/kafka/kafkaServer-gc.log:time,tags:filecount=10,filesize=100M
```

- **`ps -o args= -p PID`** prints the process's full command line with no header; **`tr ' ' '\n'`** puts each argument on its own line, and **`grep -E '^-X'`** keeps the JVM's own options.
- **`-Xmx256m -Xms256m`** is the lab's heap, set by the sandbox's start script because the default would not fit beside the rest of the lab.
- **The four `-XX` G1 flags and `MaxInlineLevel=15`** are `kafka-run-class.sh`'s defaults.
- **`-Xlog:gc*:file=...`** writes the GC log: every collection event, with the time and tags, into `kafkaServer-gc.log`, rotated over 10 files of 100 MB.

Each group comes from an environment variable that `kafka-run-class.sh` reads, with a default when it is unset:

| Variable | Default in the 4.4 scripts | Holds |
| --- | --- | --- |
| `KAFKA_HEAP_OPTS` | `-Xmx1G -Xms1G` from `kafka-server-start.sh`; `-Xmx256M` for other tools | heap size |
| `KAFKA_JVM_PERFORMANCE_OPTS` | `-server -XX:+UseG1GC -XX:MaxGCPauseMillis=20 -XX:InitiatingHeapOccupancyPercent=35 -XX:+ExplicitGCInvokesConcurrent -XX:MaxInlineLevel=15` | collector and JIT flags |
| `KAFKA_GC_LOG_OPTS` | the `-Xlog:gc*` line, when started with `-loggc` (which `kafka-server-start.sh` does) | GC logging |
| `KAFKA_OPTS` | empty | anything else: system properties, agents such as the JMX exporter of [[monitoring]] |
| `KAFKA_JMX_OPTS` | `-Dcom.sun.management.jmxremote=true` with authentication and SSL off; `JMX_PORT` adds the port for remote access | JMX |
| `LOG_DIR` | `logs/` under the install | where `server.log`, `kafkaServer.out` and the GC log go |

Setting one of them **replaces** its default, it does not add to it. `KAFKA_JVM_PERFORMANCE_OPTS=-XX:MaxGCPauseMillis=50` alone would drop `-XX:+UseG1GC` and the rest; to change one flag, pass the whole string, or add the flag through `KAFKA_OPTS`, which comes later on the command line, and HotSpot takes the last value of a repeated flag. In production these go in the service unit, such as a systemd `Environment=` line, not in a shell.

## Reading the GC log

```console runnable
$ grep -c '\]\[gc *\] GC([0-9]*) Pause' /var/log/kafka/kafkaServer-gc.log
16

$ grep '\]\[gc *\] GC([0-9]*) Pause' /var/log/kafka/kafkaServer-gc.log | tail -2
[2026-11-15T02:55:56.951+0000][gc          ] GC(13) Pause Remark 173M->173M(256M) 1.526ms
[2026-11-15T02:55:56.956+0000][gc          ] GC(13) Pause Cleanup 173M->173M(256M) 0.012ms
```

The `gc*` in the logging flag logs every GC tag set, so each pause appears on several lines: `[gc,start]` when it begins, `[gc,phases]` and others with details, and one `[gc]` line with the summary. The grep keeps the summary lines, one per pause. The last two here belong to one concurrent marking cycle:

- **`GC(13)`** numbers the collections since start. A concurrent cycle takes one number, and the pauses inside it share it, so two lines say `GC(13)`.
- **`Pause Remark`** and **`Pause Cleanup`** are the two short stops that finish a concurrent marking cycle. G1 starts that marking, beside the application, when the heap fills past a threshold, which `-XX:InitiatingHeapOccupancyPercent=35` sets at 35% to begin with; the marking tells it which old regions are worth collecting later.
- **`173M->173M(256M)`** is heap in use before and after, and the heap's size: these two pauses freed nothing. The copying happens in the young pauses, and in the mixed ones that follow a marking.
- **`1.526ms`** and **`0.012ms`** are how long the application threads were stopped.

The line you will see most is the young pause, `Pause Young (Normal) (G1 Evacuation Pause)`: G1 copied the live objects out of the young regions, and its before and after figures show what it freed. Your count and lines differ; what to watch on a real broker is the pause times against `MaxGCPauseMillis` and how often `Pause Full` appears, which should be never. Frequent young pauses with little freed mean the heap is too small; long pauses on a large heap mean it is too large or something holds too much.

## Changing the heap

The lab's start script always uses 256 MB, so to try another heap, start the node yourself with the variables in front of the command:

```sh runnable
pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
i=0; while pgrep -f 'kafka\.Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i + 1)); sleep 1; done
LOG_DIR=/var/log/kafka KAFKA_HEAP_OPTS='-Xmx320m -Xms320m' kafka-server-start.sh -daemon /etc/kafka/server.properties
i=0; until kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null 2>&1 || [ $i -ge 60 ]; do i=$((i + 1)); sleep 1; done
```

- **`LOG_DIR=... KAFKA_HEAP_OPTS=... kafka-server-start.sh`** sets the two variables for this one command. Without `LOG_DIR`, the logs would go to `/opt/kafka/logs`.
- **`-daemon`** starts the broker in the background, its console output in `kafkaServer.out`.
- **The last loop** waits, at most a minute, until the broker answers.

```console runnable
$ ps -o args= -p "$(pgrep -f 'kafka\.Kafka /etc/kafka/server.properties')" | tr ' ' '\n' | grep -E '^-Xm[sx]'
-Xmx320m
-Xms320m
```

The sandbox restarts the node with its own heap at the next lesson.

## File descriptors

A broker keeps a file open for every segment file it holds and a socket for every connection. The hardware page sizes it: at least `(number_of_partitions)*(partition_size/segment_size)` for the segments, plus connections, and "We recommend at least 100000 allowed file descriptors for the broker processes as a starting point." Read the limit the process actually has, and how many it uses:

```console runnable
$ p=$(pgrep -f 'kafka\.Kafka /etc/kafka/server.properties')

$ grep 'Max open files' /proc/$p/limits
Max open files            1048576              1048576              files     

$ ls /proc/$p/fd | wc -l
169
```

- **`/proc/PID/limits`** shows the soft and hard limits the process runs under; the soft one, the first number, is the one that bites.
- **`/proc/PID/fd`** has one entry per open descriptor.

A broker that reaches its limit fails with `Too many open files`, on new connections first and then on new segments. Set the limit where the service starts, such as `LimitNOFILE=` in a systemd unit; a `ulimit` in someone's shell does not reach a service.

## Memory maps and vm.max_map_count

Each segment's offset index and time index are memory-mapped, and every map counts against `vm.max_map_count`, "the maximum number of memory map areas a process may have", 65530 by default ([kernel docs](https://docs.kernel.org/admin-guide/sysctl/vm.html)). The hardware page does the arithmetic: "each log segment uses 2 map areas", so "creating 50000 partitions on a broker will result allocation of 100000 map areas and likely cause broker crash with OutOfMemoryError (Map failed) on a system with default vm.max_map_count." See it grow:

```console runnable
$ cat /proc/sys/vm/max_map_count
262144

$ wc -l < /proc/$p/maps
523

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic many --partitions 50
Created topic many.

$ wc -l < /proc/$p/maps
625
```

Fifty partitions, one segment each, about a hundred more maps: the index and time index of each. The sandbox's 262144 is set by the machine it runs on, the Docker VM's kernel, four times the stock default; on a stock Linux host with 65530, a broker with a few tens of thousands of segments is close to it. Raise it with `sysctl -w vm.max_map_count=262144`, the value this sandbox has, and make it permanent in `/etc/sysctl.d/`; the Confluent guide uses that value as its example. The sandbox shares its kernel with other machines, so this lesson only reads it.

## Swap

If the kernel swaps out part of the broker's heap, the next collection has to read it back from disk, and a 20 ms pause becomes seconds: long enough for the controller to fence the broker or for its followers to drop out of the ISR. The kernel's `vm.swappiness` sets how willing it is to swap compared with dropping page cache: "a value between 0 and 200. At 100, the VM assumes equal IO cost" for both, and "lower values signify more expensive swap IO" ([kernel docs](https://docs.kernel.org/admin-guide/sysctl/vm.html)).

```console runnable
$ cat /proc/sys/vm/swappiness
60
```

This sandbox has the kernel's default, 60. The Apache Kafka docs do not give a value. Operators commonly set brokers to 1, so the kernel gives up page cache long before it swaps the heap, while keeping swap as a last resort; others run brokers with no swap at all. Either way, the heap small and fixed with `-Xms` equal to `-Xmx`, and memory left for the cache, does more than the knob.

The hardware page's other OS advice in one place: XFS or ext4 for the data directories (its tests found XFS gave better append times than the best ext4 setup), mount them `noatime`, keep application logs off the data disks, and look at the kernel's dirty-page settings only if writes stall ([hardware and OS](https://kafka.apache.org/44/operations/hardware-and-os/)).

```mistakes
- **Giving a broker most of the machine's memory as heap.** The page cache is Kafka's cache; a large heap takes it away and lengthens collections.
- **Setting -Xmx without -Xms.** The heap then grows in pauses at the worst moments.
- **Setting KAFKA_JVM_PERFORMANCE_OPTS to one flag.** It replaces the whole default string, collector included.
- **Raising the open-files limit in a shell.** The broker's service manager sets its limits; check /proc/PID/limits.
- **Forgetting vm.max_map_count when adding partitions.** Each segment costs two maps; the default 65530 runs out at a few tens of thousands.
- **Letting a broker swap.** GC pauses become seconds, and the broker drops out of the ISR or is fenced.
```

## How others do it

Kafka splits configuration between a file per broker, read at start, and dynamic settings in the metadata log, applied at once, with topic configs and quotas on top. The others draw the lines in different places.

| System | Where configuration lives | Changed at runtime | Per-resource settings | Limits on clients |
| --- | --- | --- | --- | --- |
| **Kafka** | `server.properties` on each broker, plus dynamic configs in the metadata log | cluster-wide and per-broker settings, topic configs, quotas, with `kafka-configs.sh` | topic configs override broker defaults | byte-rate, request, mutation and connection quotas |
| **RabbitMQ** | `rabbitmq.conf` (an ini-like format) and `advanced.config` (Erlang terms) on each node | the files: "take effect after a node restart"; **policies** and **operator policies** at runtime | a policy matches queues, streams or exchanges by name pattern; "at most one policy matches", the highest priority | operator policies cap queue arguments: the "lesser value" of policy and operator policy wins for `max-length` and others |
| **NATS** | one server config file per server, which may `include` others | **live reload**: edit, then SIGHUP, after a dry-run validates it; the docs mark each key reloadable or not | each JetStream stream's own config, set through the API | account limits, in the config or, in operator mode, in account JWTs pushed live |
| **Pulsar** | `broker.conf` on each broker; dynamic broker settings in the metadata store | `pulsar-admin brokers update-dynamic-config`, for the settings `list-dynamic-config` names | **namespace policies**: retention, backlog quotas, dispatch rates, auto topic creation, set with `pulsar-admin namespaces` | `set-dispatch-rate`, `set-backlog-quota` per namespace |
| **Redpanda** | **cluster properties** "stored internally and automatically replicated across all nodes"; broker properties in `redpanda.yaml` | `rpk cluster config edit` or `set`, validated by the Admin API; `rpk cluster config status` shows `NEEDS-RESTART` for the few that need one | topic properties override cluster properties | not compared here |
| **Managed Kafka** (MSK, Confluent Cloud) | the provider's API and console | what the provider exposes: MSK takes a custom configuration from its list of properties; Confluent Cloud: "You cannot edit cluster settings on Basic, Standard, Enterprise, and Freight clusters", and Dedicated clusters have a short editable list | topic configs, mostly as in Kafka | the provider's own limits per cluster type |

Notes on each, with the docs behind them:

- **RabbitMQ** keeps the Kafka-like split between files read at boot ([configuration](https://www.rabbitmq.com/docs/configure)) and runtime objects, but its runtime objects are **policies**, matched to queues and exchanges by a regular expression, which "are designed for parameters that can change at runtime". **Operator policies** are its version of a platform team's guardrail: "merged with regular policy definitions", limited to a few arguments, taking the stricter value, so an application cannot declare its way past a cap ([policies](https://www.rabbitmq.com/docs/policies)). Kafka has no equivalent of a pattern-matched topic config; a `CreateTopicPolicy` plugin or topics-as-code ([[topic-design]]) is the nearest.
- **NATS** has no store for server settings: the file is the truth, and a reload applies it to the running server "without dropping a connection" ([config management](https://docs.nats.io/running-a-nats-service/nats_admin/signals)). Accounts are the exception in operator mode, where they live as JWTs in a resolver and are pushed live, "not through a config include". The configuration reference has a "Reloadable" column, the counterpart of Kafka's update modes ([configuration](https://docs.nats.io/running-a-nats-service/configuration)).
- **Pulsar** is the closest to Kafka for brokers: a file per broker and a set of settings that can be updated dynamically, which "will override any existing configuration values" ([brokers](https://pulsar.apache.org/docs/next/admin-api-brokers/)). Its namespaces add a level Kafka lacks, between the cluster and the topic: one namespace's retention, backlog quota and dispatch rate apply to all its topics ([namespaces](https://pulsar.apache.org/docs/next/admin-api-namespaces/)).
- **Redpanda** is the deliberate contrast. It speaks Kafka's protocol, but "Most Redpanda configuration properties are cluster properties", kept in one replicated store rather than in a file per broker, so there is nothing to keep in sync across machines and a change is versioned ([cluster properties](https://docs.redpanda.com/current/manage/cluster-maintenance/cluster-property-configuration/), a vendor source). Broker properties, such as the node's identity and addresses, stay in each broker's `redpanda.yaml`. Kafka has moved the same way since dynamic configs arrived in 1.1, but its file still carries thread counts, listeners and defaults.
- **Managed services** decide for you. Amazon MSK lets you set a listed subset of broker properties in a custom configuration, and everything else keeps the defaults it has chosen ([MSK configurations](https://docs.aws.amazon.com/msk/latest/developerguide/msk-configuration-properties.html)). Confluent Cloud goes further: most cluster types allow no broker settings at all, and `auto.create.topics.enable` is off by default "to help prevent unexpected costs" ([Confluent Cloud](https://docs.confluent.io/cloud/current/clusters/broker-config.html), a vendor source). The OS and JVM half of this lesson disappears; the client half does not.

When you would pick each, for this concern:

- **Kafka** when you want both a file under configuration management and runtime changes, with topic-level overrides and quotas built in.
- **RabbitMQ** when per-queue settings should follow naming patterns, and a platform team needs operator policies as hard caps.
- **NATS** when one small file per server, reloaded in place, is all the configuration you want to run.
- **Pulsar** when many tenants each need their own retention and rate limits by namespace.
- **Redpanda** when you want Kafka's API with one replicated cluster configuration instead of a file per broker.
- **A managed service** when you would rather give up most broker settings than tune and patch the machines; client tuning stays yours.

## Practice

```quiz
id: oj-heap
question: A broker machine has 64 GB of memory. Following the Kafka docs' guidance, roughly how should it be used?
options:
  - A 56 GB heap so the broker can cache records
  - text: A heap of a few GB (around 6), the rest left to the OS page cache
    correct: true
  - A 32 GB heap and 32 GB of page cache
  - No heap limit; let the JVM decide
explain: Kafka serves reads from the page cache; the heap needs only a few gigabytes even on very busy clusters.
```

```quiz
id: oj-perf-opts
question: "A broker is started with `KAFKA_JVM_PERFORMANCE_OPTS=-XX:MaxGCPauseMillis=50`. What happens to `-XX:+UseG1GC`?"
options:
  - It stays, since only MaxGCPauseMillis changed
  - text: It is gone, because the variable replaces the whole default string; the JVM uses its own default collector
    correct: true
  - The broker refuses to start
  - It moves to KAFKA_OPTS
explain: Each KAFKA_* variable replaces its default. Pass the whole string, or add one flag through KAFKA_OPTS.
```

```quiz
id: oj-maps
question: Why does a broker with many partitions need a higher vm.max_map_count?
options:
  - Each connection is a memory map
  - text: Each segment's offset index and time index are memory-mapped, two maps per segment
    correct: true
  - The page cache counts as maps
  - The JVM heap is split into one map per partition
explain: The hardware page counts 2 map areas per segment, so 50,000 single-segment partitions need 100,000.
```

```quiz
id: oj-swap
question: What happens when the kernel swaps out part of a broker's heap?
options:
  - Nothing; the heap is mostly empty
  - text: The next garbage collection reads it back from disk, pauses grow to seconds, and the broker may be fenced or fall out of the ISR
    correct: true
  - The broker uses less page cache, which is faster
  - Kafka detects it and restarts
explain: Keep the heap small and fixed and swappiness low, so the kernel drops page cache before it swaps the heap.
```

```quiz
id: oj-others
question: Which system keeps almost all of its broker configuration in one replicated cluster store instead of a file on each broker?
options:
  - RabbitMQ
  - NATS
  - text: Redpanda
    correct: true
  - Pulsar
explain: Redpanda's cluster properties are replicated to every node; only broker properties, such as the node's identity and addresses, stay in each broker's redpanda.yaml.
```

```command
id: oj-cmd-limits
question: Print the limits of the process whose PID is in the shell variable `p`, from /proc.
accept:
  - cat /proc/$p/limits
  - cat "/proc/$p/limits"
placeholder: cat …
```

```task
id: oj-smaller-heap
title: Run the node on a smaller heap
goal: |
  Restart the course's node with a 192 MB heap, minimum and maximum both (`-Xmx192m -Xms192m`), its logs still in `/var/log/kafka`, and leave it answering on localhost:9092.
hints:
  - "Stop it with `pkill -f 'kafka\\.Kafka /etc/kafka/server.properties'` and wait until `pgrep` with the same pattern finds nothing."
  - "Start it with the variables in front: `LOG_DIR=/var/log/kafka KAFKA_HEAP_OPTS='-Xmx192m -Xms192m' kafka-server-start.sh -daemon /etc/kafka/server.properties`"
  - "Wait with a bounded loop until `kafka-topics.sh --bootstrap-server localhost:9092 --list` succeeds."
checks:
  - name: the node runs with -Xmx192m and -Xms192m
    run: "ps -o args= -p \"$(pgrep -f 'kafka\\.Kafka /etc/kafka/server.properties' | head -1)\" | tr ' ' '\\n' | grep -E '^-Xm[sx]' | sort | tr '\\n' ' '"
    expect: "-Xms192m -Xmx192m"
    within: 60
  - name: it answers on localhost:9092
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null 2>&1 && echo up
    expect: up
    within: 60
  - name: it logs to /var/log/kafka
    run: "ps -o args= -p \"$(pgrep -f 'kafka\\.Kafka /etc/kafka/server.properties' | head -1)\" | tr ' ' '\\n' | grep -c '^-Xlog:gc.*:file=/var/log/kafka/kafkaServer-gc\\.log'"
    expect: "1"
    within: 60
solution: |
  pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
  i=0; while pgrep -f 'kafka\.Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i + 1)); sleep 1; done
  LOG_DIR=/var/log/kafka KAFKA_HEAP_OPTS='-Xmx192m -Xms192m' kafka-server-start.sh -daemon /etc/kafka/server.properties
  i=0; until kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null 2>&1 || [ $i -ge 60 ]; do i=$((i + 1)); sleep 1; done
```

```task
id: oj-limits-file
title: Write down the broker's limits
goal: |
  Write `~/lab/limits.txt` with two lines: first the running broker's soft limit on open files (the first number on its `Max open files` line in `/proc`), then the machine's `vm.max_map_count`.
setup: |
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/limits.txt
hints:
  - "`p=$(pgrep -f 'kafka\\.Kafka /etc/kafka/server.properties')` finds the broker's PID."
  - "`awk '/Max open files/ {print $4}' /proc/$p/limits` prints the soft limit; `cat /proc/sys/vm/max_map_count` the map limit."
checks:
  - name: line 1 is the broker's open-files soft limit
    run: "p=$(pgrep -f 'kafka\\.Kafka /etc/kafka/server.properties' | head -1); [ \"$(sed -n 1p /home/learner/lab/limits.txt)\" = \"$(awk '/Max open files/ {print $4}' /proc/$p/limits)\" ] && echo match"
    expect: match
  - name: line 2 is vm.max_map_count
    run: "[ \"$(sed -n 2p /home/learner/lab/limits.txt)\" = \"$(cat /proc/sys/vm/max_map_count)\" ] && echo match"
    expect: match
solution: |
  p=$(pgrep -f 'kafka\.Kafka /etc/kafka/server.properties')
  awk '/Max open files/ {print $4}' /proc/$p/limits > ~/lab/limits.txt
  cat /proc/sys/vm/max_map_count >> ~/lab/limits.txt
```
