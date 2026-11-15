---
id: how-configuration-works
title: How Kafka configuration works
summary: "A Kafka setting lives in one of a few places: the broker's server.properties, read once at start, the dynamic configs kafka-configs.sh writes into the metadata log, a topic's own overrides, or the client's properties. Read which source wins from the synonyms, see the whole chain from DYNAMIC_TOPIC_CONFIG down to DEFAULT_CONFIG on one line, tell read-only, per-broker and cluster-wide settings apart, and change a broker's log level while it runs."
minutes: 40
objectives:
  - Name where each kind of setting lives (server.properties, the metadata log, the client) and what applies a change to it
  - Use `kafka-configs.sh` with `--describe`, `--all`, `--alter`, `--add-config` and `--delete-config` on each entity type
  - Read the precedence chain `DYNAMIC_TOPIC_CONFIG`, `DYNAMIC_BROKER_CONFIG`, `DYNAMIC_DEFAULT_BROKER_CONFIG`, `STATIC_BROKER_CONFIG`, `DEFAULT_CONFIG` from a synonyms list
  - Tell read-only, per-broker and cluster-wide broker settings apart, and see a read-only one refused
  - Change a broker logger's level at runtime with `--entity-type broker-loggers`, and say why the change does not survive a restart
sources:
  - title: "Broker configs (Dynamic Update Mode, Updating Broker Configs)"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Topic configs"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Group configs"
    url: https://kafka.apache.org/44/configuration/group-configs/
  - title: "Basic Kafka operations"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "ConfigCommand.java (kafka-configs.sh), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ConfigCommand.java
  - title: "DynamicBrokerConfig.java (validateConfigs), 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/server/src/main/java/org/apache/kafka/server/config/DynamicBrokerConfig.java
resources:
  - title: "Kafka's sample server.properties, 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/config/server.properties
    kind: reference
    note: The file the quickstart starts from, with the handful of settings it bothers to set.
  - title: "Kafka's log4j2.yaml, 4.4.0"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/config/log4j2.yaml
    kind: reference
    note: The loggers and log files a broker starts with, and so the names broker-loggers knows.
---

## Where a setting lives

Earlier modules changed settings in several ways without stopping to ask why there are several. [[the-log-on-disk]] wrote a line into the node's `server.properties` and restarted it; [[retention-and-tiered-storage]] changed `log.retention.ms` for the whole cluster with one command and no restart; [[producer-basics]] passed `linger.ms` to one producer. Those are different places, and each has its own rule for when a change applies:

| Where | Holds | Written with | A change applies |
| --- | --- | --- | --- |
| The broker's `server.properties` | **static** broker settings: identity, listeners, `log.dirs`, thread counts, defaults | an editor, configuration management | at the broker's next start |
| The metadata log, broker entries | **dynamic** broker settings, for one broker or as a cluster-wide default | `kafka-configs.sh --entity-type brokers` | at once, on every broker it targets |
| The metadata log, topic entries | a topic's overrides of the broker defaults | `kafka-configs.sh --entity-type topics`, `kafka-topics.sh --config` | at once |
| The metadata log, other entries | group settings, quotas, client-metrics subscriptions | `kafka-configs.sh` with `groups`, `users`, `clients`, `ips`, `client-metrics` | at once |
| The client's own properties | everything a producer, consumer or admin client does: `acks`, `linger.ms`, `fetch.min.bytes` | the application's code or properties file | when the client is created |

The last row matters more than it looks. Most of what decides latency and durability is set in the client, and the broker never sees it: no `kafka-configs.sh` command can tell you a producer's `linger.ms`. A cluster is tuned on both sides, and the client side is in every application's repository.

The metadata log is the KRaft log the controllers keep ([[kraft-and-the-controller]]). A dynamic setting written there is replicated to every broker and survives restarts, which is why it does not need a file on each machine.

## kafka-configs.sh

One tool reads and writes everything in the metadata log. Its shape is always the same: an **entity** (`--entity-type` and `--entity-name`, or `--entity-default`), then `--describe` or `--alter`. The 4.4 tool knows eight entity types:

| `--entity-type` | `--entity-name` is | Holds | Taught in |
| --- | --- | --- | --- |
| `topics` | a topic name | topic configs | this module, [[retention-and-tiered-storage]], [[compaction-and-tables]] |
| `brokers` | a node id, or `--entity-default` | dynamic broker configs | this module |
| `broker-loggers` | a node id | the broker's Log4j levels, at runtime | this lesson |
| `users` | a user principal, or `--entity-default` | quotas and SCRAM credentials | [[security]], the quotas lesson |
| `clients` | a `client.id`, or `--entity-default` | quotas | the quotas lesson |
| `ips` | an IP address, or `--entity-default` | connection-rate quotas | the quotas lesson |
| `client-metrics` | a subscription name | which client metrics clients push (KIP-714) | [[monitoring]] |
| `groups` | a group id | group configs such as `consumer.session.timeout.ms` and the share-group settings | [[rebalancing]], [[share-groups]] |

`--alter` takes `--add-config k1=v1,k2=v2` (square brackets group a value that has commas in it: `k=[a,b]`), `--add-config-file` with a properties file, and `--delete-config k1,k2`. `--describe` alone lists only what is set dynamically; `--describe --all` lists every setting with its effective value.

## Reading a broker's configuration

Ask the node for its dynamic settings, then for all of them, and keep three lines:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe
Dynamic configs for broker 1 are:

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all | grep -E '^ *(log\.dirs|num\.io\.threads|num\.partitions)='
  log.dirs=/var/lib/kafka/data sensitive=false synonyms={STATIC_BROKER_CONFIG:log.dirs=/var/lib/kafka/data}
  num.io.threads=8 sensitive=false synonyms={DEFAULT_CONFIG:num.io.threads=8}
  num.partitions=1 sensitive=false synonyms={STATIC_BROKER_CONFIG:num.partitions=1, DEFAULT_CONFIG:num.partitions=1}
```

- **`Dynamic configs for broker 1 are:`** with nothing under it: nobody has set anything on this broker with `kafka-configs.sh` yet.
- **`--all`** adds the static and default settings, several hundred lines sorted by name. The `grep -E` with `^ *` and `=` keeps whole names only.
- **`sensitive=false`** says the value is not a secret. For a password, `sensitive=true` and the value is printed as `null`.
- **`synonyms={...}`** lists every place a value for this setting was found, **highest priority first**. The first one is the value in effect.
- **`log.dirs`** comes from the file (`STATIC_BROKER_CONFIG`) only: its built-in default is `null`, and a synonym with no value is left out.
- **`num.io.threads=8`** is not in the lab's file, so the only source is Kafka's code, `DEFAULT_CONFIG`.
- **`num.partitions=1`** is in the file and also has a built-in default of 1. Both are listed; the file comes first.

## Three update modes

Not every setting can be changed while the broker runs. The broker configs page gives each one an **update mode**, its "Dynamic Update Mode" column, and explains the three values ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)):

| Mode | Meaning | Examples |
| --- | --- | --- |
| `read-only` | "Requires a broker restart for update" | `node.id`, `process.roles`, `log.dirs`, `advertised.listeners`, `num.partitions`, `default.replication.factor`, `auto.create.topics.enable`, `socket.send.buffer.bytes`, `queued.max.requests` |
| `per-broker` | "May be updated dynamically for each broker" | `listeners`, `listener.security.protocol.map`, the `ssl.*` and `sasl.*` settings of a listener, `cordoned.log.dirs` |
| `cluster-wide` | "May be updated dynamically as a cluster-wide default. May also be updated as a per-broker value for testing." | `num.io.threads`, `num.network.threads`, `num.replica.fetchers`, `log.cleaner.threads`, `message.max.bytes`, `log.retention.ms`, `min.insync.replicas`, `compression.type` |

The pattern: what names the broker and where its data is stays read-only; what is tied to one machine's network and certificates is per-broker; what should be the same everywhere is cluster-wide. A cluster-wide setting can be set on one broker too, "for testing", because a per-broker value beats the default: try a thread count on one broker before rolling it out. One exception on this node: with eligible leader replicas on, Kafka keeps `min.insync.replicas` as a cluster-wide value and refuses a per-broker one ([[replication-and-isr]]).

Read the column rather than guessing from the pattern. `advertised.listeners` is `read-only` in 4.4, though `listeners` beside it is `per-broker`. The page's "Adding and Removing Listeners" section still lists both as dynamic; the column is the one that matches the 4.4 code.

Ask for a read-only one to change and the broker refuses:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config num.partitions=3 2>&1 | grep -m1 -o 'InvalidRequestException: .*'
InvalidRequestException: Cannot update these configs dynamically: [num.partitions]
```

The broker that receives the request checks it before it goes to the controller; nothing is written. `2>&1` is there because the tool prints errors with a stack trace on stderr, and `grep -m1 -o` keeps the first exception line. The same check refuses a per-broker setting sent as a cluster default, with "Cannot update these configs at default cluster level, broker id must be specified".

## Changing a log level while the broker runs

`broker-loggers` is the odd entity type: it does not touch the metadata log. It asks one broker to change a Log4j level in its own process, at once. The 4.4 `log4j2.yaml` sets the request logger, which logs every request the broker handles, to `WARN`, so its file stays empty:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type broker-loggers --entity-name 1 --describe | grep -E '^ *kafka\.request\.logger='
  kafka.request.logger=WARN sensitive=false synonyms={}

$ wc -c < /var/log/kafka/kafka-request.log
0

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type broker-loggers --entity-name 1 --alter --add-config kafka.request.logger=DEBUG
Completed updating config for broker-logger 1.

$ kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null

$ grep -c 'Completed request' /var/log/kafka/kafka-request.log
6
```

- **`--entity-name 1`** is required: a logger lives in one broker's process, so there is no `--entity-default` for it.
- **`kafka.request.logger=DEBUG`** turned on one line per completed request in `kafka-request.log`. The `kafka-topics.sh --list` produced a few: the API version check, metadata, the topic listing. Your count may differ.
- **`synonyms={}`**: a logger level has no other sources to list.

This is how you debug a live broker without a restart, which would make the problem go away for a while and teach you nothing. The request logger at `DEBUG` writes a line for every request from every client, so turn it back as soon as you have what you need:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type broker-loggers --entity-name 1 --alter --add-config kafka.request.logger=WARN
Completed updating config for broker-logger 1.
```

The change was never stored anywhere; a restart reads `log4j2.yaml` again. The next section restarts the node, and shows it.

## Five sources on one line

`message.max.bytes`, the largest batch the broker accepts, is a good setting to watch the whole chain on: it is cluster-wide on the broker and has a topic override with a different name, `max.message.bytes` ([[producer-basics]] raised the topic one, with the producer's `max.request.size`, to send a large record). Put a value in each of the five places, from the bottom up.

The static value needs the file and a restart. `pkill -f` matches its pattern against each process's whole command line; the node's ends in `kafka.Kafka /etc/kafka/server.properties`, and `\.` is a literal dot. The loop waits, for at most a minute, until the process is gone; the start script starts the node as the sandbox does and returns once it answers:

```sh runnable
echo 'message.max.bytes=2097152' >> /etc/kafka/server.properties
pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
i=0; while pgrep -f 'kafka\.Kafka /etc/kafka/server.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i + 1)); sleep 1; done
/usr/local/lib/sandbox/start.d/kafka
```

The file is the learner's in this sandbox, so no `sudo`; the sandbox puts the original back at the next lesson. A properties file can name a key twice, and the last line wins, so appending is enough.

Did the logger change survive?

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type broker-loggers --entity-name 1 --describe | grep -E '^ *kafka\.request\.logger='
  kafka.request.logger=WARN sensitive=false synonyms={}
```

It is `WARN` because the restart read `log4j2.yaml` again; set it to `DEBUG`, restart, and it would be `WARN` too. Now the three dynamic levels and a topic:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config message.max.bytes=3145728
Completed updating default config for brokers in the cluster.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --alter --add-config message.max.bytes=4194304
Completed updating config for broker 1.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic uploads --config max.message.bytes=5242880
Created topic uploads.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name uploads --describe --all | grep -E '^ *max\.message\.bytes='
  max.message.bytes=5242880 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:max.message.bytes=5242880, DYNAMIC_BROKER_CONFIG:message.max.bytes=4194304, DYNAMIC_DEFAULT_BROKER_CONFIG:message.max.bytes=3145728, STATIC_BROKER_CONFIG:message.max.bytes=2097152, DEFAULT_CONFIG:message.max.bytes=1048588}
```

Read the synonyms left to right, highest priority first:

| Synonym | Value | Set by |
| --- | --- | --- |
| `DYNAMIC_TOPIC_CONFIG:max.message.bytes` | 5 MiB | the topic's own override |
| `DYNAMIC_BROKER_CONFIG:message.max.bytes` | 4 MiB | `--entity-name 1`, this broker only |
| `DYNAMIC_DEFAULT_BROKER_CONFIG:message.max.bytes` | 3 MiB | `--entity-default`, every broker |
| `STATIC_BROKER_CONFIG:message.max.bytes` | 2 MiB | the line in `server.properties` |
| `DEFAULT_CONFIG:message.max.bytes` | 1048588 | Kafka's code: 1 MiB plus 12 bytes of batch overhead |

The broker configs page states the broker part of this order: "Dynamic per-broker config stored in the metadata log", then "Dynamic cluster-wide default config stored in the metadata log", then "Static broker config from server.properties", then "Kafka default". A topic override sits above all four. The topic's name for the setting differs (`max.message.bytes`), and its synonyms show the broker's name, which is how you find the broker setting behind any topic config.

Peel the chain back with `--delete-config`, one level at a time, and each time the next one takes over:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name uploads --alter --delete-config max.message.bytes
Completed updating config for topic uploads.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --alter --delete-config message.max.bytes
Completed updating config for broker 1.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name uploads --describe --all | grep -E '^ *max\.message\.bytes='
  max.message.bytes=3145728 sensitive=false synonyms={DYNAMIC_DEFAULT_BROKER_CONFIG:message.max.bytes=3145728, STATIC_BROKER_CONFIG:message.max.bytes=2097152, DEFAULT_CONFIG:message.max.bytes=1048588}
```

The topic now gets the cluster default, 3 MiB. Two lessons from the order:

- **A dynamic value hides the file.** Someone who edits `server.properties` on every broker and restarts them all will see no change while a dynamic default for the same setting exists. Look at the synonyms before blaming the restart.
- **A per-broker value makes brokers differ.** In a cluster, a per-broker override applies only to the partitions that broker leads, so the same topic behaves differently by leader. Use one to test, then move the value to `--entity-default` or remove it.

The controllers have settings too. In the lab's combined node they come from the same file; on a dedicated controller, `kafka-configs.sh --bootstrap-controller localhost:9093` asks a controller directly.

```mistakes
- **Editing server.properties for a setting that is also set dynamically.** The dynamic value wins; check the first synonym.
- **Using the topic name of a setting on a broker, or the broker name on a topic.** `max.message.bytes` is the topic's, `message.max.bytes` the broker's; the synonyms show both.
- **Expecting `--describe` without `--all` to show the effective value.** It lists only dynamic settings.
- **Leaving a per-broker override behind after a test.** One broker then behaves differently from the rest.
- **Leaving the request logger at DEBUG.** It logs every request; turn it back when done rather than waiting for a restart.
- **Trying to change `num.partitions`, `log.dirs` or `auto.create.topics.enable` with kafka-configs.sh.** They are read-only: edit the file and restart.
```

## Practice

```quiz
id: hc-wins
question: "A topic's describe prints `synonyms={DYNAMIC_BROKER_CONFIG:message.max.bytes=4194304, DYNAMIC_DEFAULT_BROKER_CONFIG:message.max.bytes=3145728, STATIC_BROKER_CONFIG:message.max.bytes=2097152, DEFAULT_CONFIG:message.max.bytes=1048588}`. What is the largest batch it accepts on this broker?"
options:
  - text: 4194304 bytes, from the per-broker dynamic value
    correct: true
  - 3145728 bytes, the cluster default
  - 2097152 bytes, from server.properties
  - The largest of the four
explain: The first synonym is the one in effect. The topic has no override of its own, so the per-broker value leads.
```

```quiz
id: hc-modes
question: Which of these can you change on a running cluster with `kafka-configs.sh --entity-default`, with no restart? Choose all that apply.
options:
  - text: "`num.io.threads`"
    correct: true
  - text: "`log.retention.ms`"
    correct: true
  - "`log.dirs`"
  - "`num.partitions`"
  - "`listeners`"
explain: "The first two are cluster-wide. `log.dirs` and `num.partitions` are read-only; `listeners` is per-broker, set with `--entity-name`."
```

```quiz
id: hc-file-ignored
question: "You add `log.cleaner.threads=4` to every broker's server.properties and restart them all, but the brokers still run 2 cleaner threads. What is the likely cause?"
options:
  - The file is read only at install time
  - text: A dynamic value for log.cleaner.threads exists in the metadata log and beats the static one
    correct: true
  - log.cleaner.threads is read-only
  - Restarts do not read the file
explain: Dynamic per-broker and cluster-default values come before STATIC_BROKER_CONFIG. Delete the dynamic value or change it instead.
```

```quiz
id: hc-loggers
question: "You set `kafka.request.logger=DEBUG` on broker 1 with `--entity-type broker-loggers`. What happens when broker 1 restarts?"
options:
  - The level stays DEBUG, as it is stored in the metadata log
  - Every broker switches to DEBUG
  - text: The level goes back to what log4j2.yaml says, because the change was only made in the running process
    correct: true
  - The broker refuses to start
explain: Broker logger changes are not stored; they last until the process ends.
```

```quiz
id: hc-client-side
question: Which of these settings can no kafka-configs.sh command show you?
options:
  - text: A producer's linger.ms
    correct: true
  - A topic's retention.ms
  - A client-id's produce quota
  - A broker's num.io.threads
explain: Client settings live in the client process. The broker only sees what the client sends.
```

```task
id: hc-cluster-default
title: A cluster default and one exception
goal: |
  Every broker should accept batches up to 2 MiB (`message.max.bytes` = 2097152), set once for the whole cluster and not per broker. The topic `media` needs 8 MiB (`max.message.bytes` = 8388608) on the topic itself. The topic exists.
setup: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --delete-config message.max.bytes >/dev/null 2>&1 || true
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --alter --delete-config message.max.bytes >/dev/null 2>&1 || true
  t=media
  opts="--partitions 1"
  @include shared/fresh-topic.sh
hints:
  - "The cluster default is `--entity-type brokers --entity-default`; a broker's name for the setting is `message.max.bytes`."
  - "The topic's name for it is `max.message.bytes`: `kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name media --alter --add-config max.message.bytes=8388608`"
checks:
  - name: the cluster default is 2 MiB
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --describe 2>/dev/null | grep -o 'DYNAMIC_DEFAULT_BROKER_CONFIG:message\.max\.bytes=[0-9]*'
    expect: "DYNAMIC_DEFAULT_BROKER_CONFIG:message.max.bytes=2097152"
  - name: broker 1 has no per-broker value for it
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe 2>/dev/null | grep -c 'DYNAMIC_BROKER_CONFIG:message\.max\.bytes'
    expect: "0"
  - name: media takes 8 MiB from its own override, ahead of the cluster default
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name media --describe --all 2>/dev/null | grep -E '^ *max\.message\.bytes=' | grep -o 'synonyms={[A-Z_]*:[a-z.]*=[0-9]*, [A-Z_]*:[a-z.]*=[0-9]*'
    expect: "synonyms={DYNAMIC_TOPIC_CONFIG:max.message.bytes=8388608, DYNAMIC_DEFAULT_BROKER_CONFIG:message.max.bytes=2097152"
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-default --alter --add-config message.max.bytes=2097152
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name media --alter --add-config max.message.bytes=8388608
```

```task
id: hc-controller-logger
title: Debug the controller without a restart
goal: |
  Turn the logger `org.apache.kafka.controller` on broker 1 up to `DEBUG` while the node runs, without restarting it.
setup: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type broker-loggers --entity-name 1 --alter --add-config org.apache.kafka.controller=INFO >/dev/null 2>&1 || true
hints:
  - "Loggers are the entity type `broker-loggers`, named by the node id."
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type broker-loggers --entity-name 1 --alter --add-config org.apache.kafka.controller=DEBUG`"
checks:
  - name: the controller logger is at DEBUG
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type broker-loggers --entity-name 1 --describe 2>/dev/null | grep -E '^ *org\.apache\.kafka\.controller=' | cut -d' ' -f3 | cut -d= -f2
    expect: "DEBUG"
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type broker-loggers --entity-name 1 --alter --add-config org.apache.kafka.controller=DEBUG
```
