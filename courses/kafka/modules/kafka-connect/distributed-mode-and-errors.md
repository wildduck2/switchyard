---
id: distributed-mode-and-errors
title: Distributed mode and error handling
summary: "Production Connect runs distributed: workers that share a group.id form a cluster, keep everything in three compacted topics, and share the tasks, moving them when a worker comes or goes. This lesson starts klab's distributed worker and reads its config, offsets and status topics record by record, creates another cluster's topics ahead of time with connect-internal-topics.sh, and explains how work is balanced. Then it breaks a sink on purpose with a record it cannot read and repairs it with errors.tolerance, a dead-letter queue and error logging, explains exactly-once source connectors, and ends with how other platforms move data in and out."
minutes: 45
objectives:
  - Configure a distributed worker (group.id and the three storage topics) and say what each internal topic holds, with its partitions and compaction
  - Read the config, offsets and status topics with kcat, and name their record keys
  - Create a Connect cluster's internal topics in advance with connect-internal-topics.sh
  - Explain group membership, the leader, incremental cooperative rebalancing, scheduled.rebalance.max.delay.ms and REST forwarding
  - Handle bad records with errors.tolerance, errors.log.enable, errors.deadletterqueue.topic.name and its context headers, and read a failed task's trace
  - Explain exactly-once sinks and exactly-once source connectors (KIP-618) and the settings they need
  - Compare Connect with Redpanda Connect, RabbitMQ shovels and plugins, NATS bridges, Pulsar IO, Firehose, EventBridge Pipes, Event Hubs Capture, Confluent Cloud's managed connectors and Debezium Server
sources:
  - title: "Kafka Connect: user guide, distributed mode, error reporting, exactly-once support"
    url: https://kafka.apache.org/44/kafka-connect/user-guide/
  - title: "Kafka Connect: administration, rebalancing and states"
    url: https://kafka.apache.org/44/kafka-connect/administration/
  - title: "Kafka Connect configs"
    url: https://kafka.apache.org/44/configuration/kafka-connect-configs/
  - title: "ConnectInternalTopics.java (4.4.0), connect-internal-topics.sh"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ConnectInternalTopics.java
  - title: "KafkaConfigBackingStore.java (4.4.0), the config topic's keys"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/runtime/src/main/java/org/apache/kafka/connect/storage/KafkaConfigBackingStore.java
  - title: "KafkaStatusBackingStore.java (4.4.0), the status topic's keys"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/runtime/src/main/java/org/apache/kafka/connect/storage/KafkaStatusBackingStore.java
  - title: "DeadLetterQueueReporter.java (4.4.0), the __connect.errors headers"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/runtime/src/main/java/org/apache/kafka/connect/runtime/errors/DeadLetterQueueReporter.java
  - title: "LogReporter.java (4.4.0), errors.log.enable"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/runtime/src/main/java/org/apache/kafka/connect/runtime/errors/LogReporter.java
  - title: "DistributedHerder.java (4.4.0), exactly-once validation"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/runtime/src/main/java/org/apache/kafka/connect/runtime/distributed/DistributedHerder.java
  - title: "KIP-618: Exactly-once support for source connectors"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-618%3A+Exactly-Once+Support+for+Source+Connectors
  - title: "Redpanda Connect documentation (vendor source)"
    url: https://docs.redpanda.com/redpanda-connect/get-started/about/
  - title: "Redpanda Connect on GitHub (vendor source)"
    url: https://github.com/redpanda-data/connect
  - title: "RabbitMQ: Shovel plugin"
    url: https://www.rabbitmq.com/docs/shovel
  - title: "NATS-Kafka bridge"
    url: https://github.com/nats-io/nats-kafka
  - title: "Apache Pulsar: Pulsar IO overview"
    url: https://pulsar.apache.org/docs/next/io-overview/
  - title: "What is Amazon Data Firehose?"
    url: https://docs.aws.amazon.com/firehose/latest/dev/what-is-this-service.html
  - title: "Amazon EventBridge Pipes"
    url: https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-pipes.html
  - title: "Amazon EventBridge Pipes sources"
    url: https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-pipes-event-source.html
  - title: "Azure Event Hubs Capture"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-capture-overview
  - title: "Confluent Cloud: managed connectors (vendor source)"
    url: https://docs.confluent.io/cloud/current/connectors/overview.html
  - title: "Debezium Server"
    url: https://debezium.io/documentation/reference/stable/operations/debezium-server.html
resources:
  - title: "KIP-415: Incremental cooperative rebalancing in Kafka Connect"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-415%3A+Incremental+Cooperative+Rebalancing+in+Kafka+Connect
    kind: spec
    note: The design of the rebalance protocol Connect uses by default, with the scheduled delay.
  - title: "KIP-298: Error handling in Connect"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-298%3A+Error+Handling+in+Connect
    kind: spec
    note: Where errors.tolerance, the error log and the dead-letter queue came from.
---

## A distributed worker

`klab connect distributed` starts one distributed worker, with Kafka's `connect-distributed.sh` and the worker file it writes. Its configuration has the same first five lines as the standalone one (`plugin.path` gains `/opt/kafka-plugins` only where that folder exists, as the first lesson explained); in place of the offsets file it has four lines of its own, plus replication factors for a one-broker lab:

```console runnable
$ mkdir -p ~/lab

$ klab connect distributed
Connect (distributed) up: http://localhost:8083

$ cat /var/lib/klab/connect/worker.properties
bootstrap.servers=localhost:9092
key.converter=org.apache.kafka.connect.json.JsonConverter
value.converter=org.apache.kafka.connect.json.JsonConverter
listeners=http://localhost:8083
plugin.path=/opt/kafka/libs/connect-file-4.4.0.jar
group.id=klab-connect
config.storage.topic=connect-configs
offset.storage.topic=connect-offsets
status.storage.topic=connect-status
config.storage.replication.factor=1
offset.storage.replication.factor=1
status.storage.replication.factor=1
```

- **`group.id`**: the name of the Connect cluster. Every worker with the same `group.id` (and the same three topics) is a member of it. It "must not conflict with consumer group IDs", since it is a group on the same coordinator.
- **`config.storage.topic`**: connector and task configurations, and target states. One partition, so that every worker reads every change in the same order.
- **`offset.storage.topic`**: source connectors' offsets, what the standalone worker kept in a file.
- **`status.storage.topic`**: the state of every connector and task, which the status endpoint reads.
- **`*.replication.factor`**: 3 by default, which a one-broker cluster cannot give; klab sets 1, or 3 on its three-node cluster.

The worker created the three topics when it started:

```console runnable
$ for t in connect-configs connect-offsets connect-status; do kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic $t | head -n 1 | cut -f 1,3,4,5; done
Topic: connect-configs	PartitionCount: 1	ReplicationFactor: 1	Configs: min.insync.replicas=1,cleanup.policy=compact
Topic: connect-offsets	PartitionCount: 25	ReplicationFactor: 1	Configs: min.insync.replicas=1,cleanup.policy=compact
Topic: connect-status	PartitionCount: 5	ReplicationFactor: 1	Configs: min.insync.replicas=1,cleanup.policy=compact
```

All three are compacted ([[compaction-and-tables]]): each is a table, latest value per key, and a worker that starts reads it from the beginning to rebuild its state. `cleanup.policy=compact` is the worker's setting; `min.insync.replicas=1` is the cluster-wide setting every topic on this node shows. The partition counts are the defaults `offset.storage.partitions` (25) and `status.storage.partitions` (5); the config topic always has one. The user guide recommends creating the topics by hand with the partitions and replication you want, since automatic creation takes whatever the defaults give.

The cluster is a group on the broker, of a kind of its own:

```console runnable
$ kafka-groups.sh --bootstrap-server localhost:9092 --list
GROUP                TYPE                 PROTOCOL            
klab-connect         Classic              connect              
```

The type is `Classic` and the protocol `connect`: workers join with the classic group protocol, as consumers did before KIP-848, but they are not consumers, so `kafka-consumer-groups.sh` has nothing to say about this group.

## What the topics hold

A source and a sink, created as before (in distributed mode, through REST only):

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic lines --partitions 1
Created topic lines.

$ printf 'one\ntwo\nthree\n' > ~/lab/in.txt

$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/file-in/config --data '{"connector.class":"FileStreamSource","file":"/home/learner/lab/in.txt","topic":"lines"}'
201

$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/file-out/config --data '{"connector.class":"FileStreamSink","file":"/home/learner/lab/out.txt","topics":"lines"}'
201

$ w=0; until [ "$(wc -l 2>/dev/null < ~/lab/out.txt)" = 3 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
```

The loop waits for the sink's three lines and gives up after 60 tries, so a sink that never writes cannot hang the lab. The sink creates `out.txt` only when its task starts, and in distributed mode the task starts only after the worker has rebalanced, so the first tries may find no file: `2>/dev/null` comes before `< ~/lab/out.txt`, so the shell's complaint about the missing file goes nowhere, and the loop just tries again.

The config topic's keys:

```console runnable
$ kcat -b localhost:9092 -C -t connect-configs -e -q -f '%k\n'
session-key
connector-file-in
task-file-in-0
commit-file-in
connector-file-out
task-file-out-0
commit-file-out

$ kcat -b localhost:9092 -C -t connect-configs -e -q -f '%k %s\n' | grep '^connector-file-in '
connector-file-in {"properties":{"connector.class":"FileStreamSource","file":"/home/learner/lab/in.txt","topic":"lines","name":"file-in"}}
```

| Key | Holds |
| --- | --- |
| `connector-<name>` | the connector's config, as given to the REST API |
| `target-state-<name>` | `STARTED`, `PAUSED` or `STOPPED`: what the connector should be doing |
| `task-<name>-<n>` | the config the connector generated for task `n` |
| `commit-<name>` | how many task configs belong together, written after them, so that a worker never applies half a set |
| `session-key` | the key workers sign their internal REST requests with (`connect.protocol=sessioned`) |
| `tasks-fencing-<name>` | with exactly-once sources, how many task producers to fence before new ones start |
| `restart-connector-<name>` | a restart request, for whichever worker runs the connector |
| `logger-cluster-<namespace>` | a log level set with `?scope=cluster` |

There is no `target-state-` record yet: a connector created without `initial_state` gets one only when it is first paused or stopped, and until then it is `STARTED`. A deleted connector gets tombstones for its `connector-` and `target-state-` keys, so compaction clears them away later.

The status topic:

```console runnable
$ kcat -b localhost:9092 -C -t connect-status -e -q -f '%k %s\n' | grep '^status-' | sort | cut -c 1-140
status-connector-file-in {"state":"RUNNING","trace":null,"worker_id":"localhost:8083","generation":2,"version":"4.4.0"}
status-connector-file-out {"state":"RUNNING","trace":null,"worker_id":"localhost:8083","generation":4,"version":"4.4.0"}
status-task-file-in-0 {"state":"RUNNING","trace":null,"worker_id":"localhost:8083","generation":3,"version":"4.4.0"}
status-task-file-out-0 {"state":"RUNNING","trace":null,"worker_id":"localhost:8083","generation":5,"version":"4.4.0"}
status-topic-lines:connector-file-in {"topic":{"name":"lines","connector":"file-in","task":0,"discoverTimestamp":1794746746931}}
status-topic-lines:connector-file-in {"topic":{"name":"lines","connector":"file-in","task":0,"discoverTimestamp":1794746746938}}
status-topic-lines:connector-file-in {"topic":{"name":"lines","connector":"file-in","task":0,"discoverTimestamp":1794746746939}}
status-topic-lines:connector-file-out {"topic":{"name":"lines","connector":"file-out","task":0,"discoverTimestamp":1794746750212}}
status-topic-lines:connector-file-out {"topic":{"name":"lines","connector":"file-out","task":0,"discoverTimestamp":1794746750213}}
status-topic-lines:connector-file-out {"topic":{"name":"lines","connector":"file-out","task":0,"discoverTimestamp":1794746750213}}
```

`status-connector-*` and `status-task-*` hold the state, the trace of a failure, the worker and the **generation**, the number of the rebalance in which the worker took it on; a worker does not overwrite a status that another worker wrote in a newer generation, so a slow former owner cannot overwrite the current one. `status-topic-*` is the topic tracking behind `GET /connectors/{name}/topics`, keyed by topic and connector. There are three of each here because a worker records a topic as active for every record until it has read its own first topic record back from this topic, and each connector handled three records before that; compaction keeps one. Every worker consumes this topic, so any of them can answer a status request: the docs warn that "there is typically a (short) delay before a state change is visible through the status API".

The offsets topic fills when the source commits, every `offset.flush.interval.ms` (60 s here) or when it stops. Stopping the connector makes its task commit as it shuts down, a moment after the 204:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT localhost:8083/connectors/file-in/stop
204

$ w=0; until kcat -b localhost:9092 -C -t connect-offsets -e -q 2>/dev/null | grep -q position || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t connect-offsets -e -q -f '%k %s\n'
["file-in",{"filename":"/home/learner/lab/in.txt"}] {"position":14}

$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT localhost:8083/connectors/file-in/resume
202
```

The same key and value as in the standalone offsets file, now as a record (position 14, just after `three`). The key is the connector and the source partition, so a connector's offsets for one partition always land in the same partition of `connect-offsets`, and compaction keeps the last.

## Creating the topics ahead

Kafka 4.4 adds `connect-internal-topics.sh` (KIP-1209), which reads a worker's configuration and creates its three topics, compacted, with the partitions and replication factors the file asks for, without starting a worker. It is for clusters where workers may not create topics (the new worker setting `internal.topics.automatic.creation.enable=false`, or no `CREATE` ACL), and for getting the counts right before the first start. A second Connect cluster, `team-b`:

```sh runnable
cat > ~/lab/team-b.properties <<'EOF'
bootstrap.servers=localhost:9092
group.id=team-b
config.storage.topic=team-b-configs
offset.storage.topic=team-b-offsets
status.storage.topic=team-b-status
config.storage.replication.factor=1
offset.storage.replication.factor=1
status.storage.replication.factor=1
offset.storage.partitions=10
status.storage.partitions=2
EOF
```

```console runnable
$ KAFKA_HEAP_OPTS=-Xmx256m connect-internal-topics.sh create --worker-config ~/lab/team-b.properties 2>/dev/null
Parsed arguments and loaded worker properties
Subcommand: create
Running create command for internal topics
Admin properties loaded for topic admin
Created internal topic: team-b-offsets
Created internal topic: team-b-configs
Created internal topic: team-b-status
Command executed successfully

$ KAFKA_HEAP_OPTS=-Xmx256m connect-internal-topics.sh create --worker-config ~/lab/team-b.properties 2>/dev/null | grep topic:

$ for t in team-b-configs team-b-offsets team-b-status; do kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic $t | head -n 1 | cut -f 1,3,5; done
Topic: team-b-configs	PartitionCount: 1	Configs: min.insync.replicas=1,cleanup.policy=compact
Topic: team-b-offsets	PartitionCount: 10	Configs: min.insync.replicas=1,cleanup.policy=compact
Topic: team-b-status	PartitionCount: 2	Configs: min.insync.replicas=1,cleanup.policy=compact
```

`KAFKA_HEAP_OPTS=-Xmx256m` is the prefix of the first lesson: like every `connect-*` script, this one asks for a heap of up to 2 GB unless the variable says otherwise, more than the lab machine can spare beside its broker. `2>/dev/null` drops the tool's log lines; what is left is its own report on stdout, a topic per line, offsets first. The second run printed nothing through the `grep`: it found the three topics and said `Internal topic already exists:` for each, and only a `Created internal topic:` line contains `topic:`.

- **`create --worker-config FILE`** is its one command. It reads the topic names (required), partitions and replication factors, and passes the file's settings to its admin client, so a secured cluster's `security.protocol` and `sasl.*` lines work as they do for the worker.
- The config topic gets one partition whatever the file says (it prints a line saying it ignored `config.storage.partitions`), and compaction whatever `*.cleanup.policy` says.
- Other topic settings pass through with the topic's prefix: `offset.storage.min.insync.replicas=2` becomes `min.insync.replicas=2` on the offsets topic.
- Run twice, it changes nothing: existing topics are left alone, even with other partition counts. Fixing those is a job for `kafka-topics.sh --alter`.
- It creates the topics whatever `internal.topics.automatic.creation.enable` says, since that setting is about the workers.

A replication factor larger than the cluster fails, as it would for the worker; that is why every lab file says 1.

## How work is shared

klab runs one worker, because a second JVM does not fit beside the broker in the lab's memory. With several, this is what happens:

- **Membership.** Each worker joins the group `group.id` on the group coordinator, heartbeats (`heartbeat.interval.ms`, 3 s) and is dropped after `session.timeout.ms` (10 s) of silence. Joining starts a rebalance; each worker must rejoin within `rebalance.timeout.ms` (60 s).
- **The leader.** One member is elected leader. It reads the config topic and assigns every connector and every task to the workers, so that each has about the same number. It is also the only worker that writes task configs to the config topic.
- **REST forwarding.** Any worker answers reads. Requests that change things (create, reconfigure, restart) are forwarded to the leader when another worker receives them, over the REST API, using the advertised address (`rest.advertised.host.name`, `rest.advertised.port`, `rest.advertised.listener` when the listener's address is not reachable from other workers). The workers' own internal requests, such as a worker sending the leader the task configs its connector generated, are signed with the session key.
- **Incremental cooperative rebalancing** (since 2.3, `connect.protocol=compatible` or the default `sessioned`): a rebalance moves only what must move. "Other tasks are not stopped and restarted during the rebalance", in the administration guide's words. `eager`, the protocol before 2.3, stops every task in the cluster at each rebalance.
- **The scheduled delay.** When a worker leaves, its tasks are not moved at once: "Connect waits for scheduled.rebalance.max.delay.ms before triggering a rebalance", five minutes by default, so a worker restarted for an upgrade gets its own tasks back instead of having them moved away and back again. The cost: for up to five minutes, that worker's tasks run nowhere. Lower it where a pause costs more than a move.
- **Parallelism is tasks.** A connector runs on as many workers as it has tasks. A sink of a 12-partition topic with `tasks.max=4` gets four tasks, three partitions each; a FileStream source never gets more than one.

What a cluster rebalances for, from the guide: a new connector, a connector whose task count or config changes, and a worker joining or leaving. A `409 Conflict` from the REST API during one means "retry later".

## When a record cannot be read

A topic with one record that is not JSON:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic events --partitions 1
Created topic events.

$ printf '%s\n' '{"id":1}' 'not json' '{"id":3}' | kcat -b localhost:9092 -P -t events

$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/events-out/config --data '{"connector.class":"FileStreamSink","file":"/home/learner/lab/events.txt","topics":"events","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false"}'
201

$ w=0; until curl -s localhost:8083/connectors/events-out/status | jq -e '.tasks[0].state == "FAILED"' >/dev/null || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ curl -s localhost:8083/connectors/events-out/status | jq -r '.connector.state, .tasks[0].state'
RUNNING
FAILED

$ curl -s localhost:8083/connectors/events-out/status | jq -r '.tasks[0].trace' | grep -E '^(org|Caused by)' | cut -c 1-150
org.apache.kafka.connect.errors.ConnectException: Tolerance exceeded in error handler
Caused by: org.apache.kafka.connect.errors.DataException: Converting byte[] to Kafka Connect data failed due to serialization error: 
Caused by: org.apache.kafka.common.errors.SerializationException: com.fasterxml.jackson.core.JsonParseException: Unrecognized token 'not': was expecti
Caused by: com.fasterxml.jackson.core.JsonParseException: Unrecognized token 'not': was expecting (JSON String, Number, Array, Object or token 'null',

$ wc -l < ~/lab/events.txt
0
```

The loop waits for the task to fail, giving up after 60 tries. This is the default, **fail fast**: the docs say "any error encountered during conversion or within transformations will cause the connector to fail", which is what `errors.tolerance=none` means. The connector is `RUNNING`, its task `FAILED`, and the trace says what broke: `Tolerance exceeded in error handler` (none is tolerated), caused by converting the bytes to Connect data, because Jackson could not parse `not json`. Nothing was written, not even `{"id":1}`, because the whole batch is converted before `put()`. The task stays failed until someone restarts it, and restarting alone fails again on the same record: the consumer group's position has not moved.

The choices are to fix the data, skip the record by moving the sink's offset (the offsets endpoints of the REST API lesson), or tell Connect which errors it may tolerate and where to put them:

| Setting | Default | Does |
| --- | --- | --- |
| `errors.tolerance` | `none` | `none` fails the task on the first error; `all` skips the record and goes on |
| `errors.retry.timeout` | `0` | how long to retry a failed operation that may succeed later (a timeout, a retriable exception), `-1` for ever |
| `errors.retry.delay.max.ms` | `60000` | the longest wait between retries, with jitter |
| `errors.log.enable` | `false` | log each error: the task, the stage and class that failed, and the exception |
| `errors.log.include.messages` | `false` | also log the record: for a sink its topic, partition, offset and timestamp; for a source the whole record, key, value and headers included (sensitive data ends up in logs) |
| `errors.deadletterqueue.topic.name` | empty | sinks only: write each failed record, as its original bytes, to this topic |
| `errors.deadletterqueue.topic.replication.factor` | `3` | the DLQ topic's replication if Connect creates it |
| `errors.deadletterqueue.context.headers.enable` | `false` | add `__connect.errors.*` headers saying where the record came from and what failed |

Retries are for errors that may pass, such as a database that is briefly down; a record that is not JSON fails every time, so retrying it only delays the skip. The errors these settings cover are those in the converters, the transforms, a sink's `put()` when the connector reports the record through the errant record reporter (KIP-610), and a source record the producer fails to write (KIP-779; never with exactly-once sources). An exception a task throws by itself still fails it.

Patch the connector to tolerate errors, log them, and dead-letter the bad records, then restart the failed task (the loop waits for the two good lines and gives up after 60 tries):

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X PATCH -H 'Content-Type: application/json' localhost:8083/connectors/events-out/config --data '{"errors.tolerance":"all","errors.log.enable":"true","errors.deadletterqueue.topic.name":"dlq.events","errors.deadletterqueue.topic.replication.factor":"1","errors.deadletterqueue.context.headers.enable":"true"}'
200

$ curl -s -o /dev/null -w '%{http_code}\n' -X POST 'localhost:8083/connectors/events-out/restart?includeTasks=true&onlyFailed=true'
202

$ w=0; until [ "$(wc -l 2>/dev/null < ~/lab/events.txt)" = 2 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ cat ~/lab/events.txt
{id=1}
{id=3}

$ curl -s localhost:8083/connectors/events-out/status | jq -r '.tasks[0].state'
RUNNING
```

The task skipped `not json` and wrote the other two. The PATCH alone would have restarted it: the FileStream sink hands each task the whole connector config, so the new `errors.*` keys change the task config, and a worker restarts tasks whose configs change. The restart with `onlyFailed=true` makes sure, and it is the call for a failed task whose config did not change. The bad record went to `dlq.events`, which Connect created with one partition and the replication factor given:

```console runnable
$ w=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic dlq.events 2>/dev/null | cut -d: -f3)" = 1 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t dlq.events -e -q -f '%s\n'
not json

$ kcat -b localhost:9092 -C -t dlq.events -e -q -f '%h\n' | tr ',' '\n' | grep -E '^__connect\.errors\.(topic|partition|offset|connector\.name|task\.id|stage|class\.name|exception\.class\.name)='
%4|1794746785.317|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
__connect.errors.topic=events
__connect.errors.partition=0
__connect.errors.offset=1
__connect.errors.connector.name=events-out
__connect.errors.task.id=0
__connect.errors.stage=VALUE_CONVERTER
__connect.errors.class.name=org.apache.kafka.connect.json.JsonConverter
__connect.errors.exception.class.name=org.apache.kafka.connect.errors.DataException
```

The `CONFWARN` line before the headers is kcat's librdkafka warning again, as in the converters lesson: it comes with every format that prints headers, and changes nothing. The DLQ record is the **original** record, the bytes `not json`, not something derived from it, so it can be produced back to `events` after a fix. With context headers on, it says where it came from (`topic`, `partition`, `offset`), who failed (`connector.name`, `task.id`), at which **stage** (`KEY_CONVERTER`, `VALUE_CONVERTER`, `HEADER_CONVERTER`, `TRANSFORMATION`, `TASK_PUT`, and on the source side `TASK_POLL` and `KAFKA_PRODUCE`) in which class, and with what exception; `__connect.errors.exception.message` and `__connect.errors.exception.stacktrace` follow, left out here because they are long. `tr` puts each header on its own line, and `grep` keeps the short ones.

`errors.log.enable` wrote it to the worker's log as well, an `ERROR` line for each bad record, followed by the stack trace:

```console runnable
$ grep -o "Error encountered in task events-out-0\. Executing stage '[A-Z_]*' with class '[a-zA-Z.]*'" /var/lib/klab/connect/logs/connect.log | head -n 1
Error encountered in task events-out-0. Executing stage 'VALUE_CONVERTER' with class 'org.apache.kafka.connect.json.JsonConverter'
```

The line names the task, the stage and the class, as the DLQ headers do. It does not name the record: only `errors.log.include.messages=true` adds `, where consumed record is {topic='events', partition=0, offset=1, ...}` for a sink, and for a source the whole record, keys and values included. Keeping record contents out of the logs is why that setting is off by default.

Three things to know about tolerating errors:

- **The DLQ is for sinks.** The configs page describes `errors.deadletterqueue.topic.name` as the DLQ "for messages that result in an error when processed by this sink connector". A source connector with `errors.tolerance=all` skips a record its converter or a transform cannot handle and logs it if asked, and the record is gone.
- **Skipping is silent without the log or the DLQ.** `errors.tolerance=all` alone drops records with no trace. Always pair it with one of them, and watch the DLQ topic's end offset.
- **The DLQ is an ordinary topic.** Its retention, replication and readers are yours to set. [[consumer-patterns]] built a dead-letter flow by hand; this is the same thing, done by the framework.

## Exactly once

Connect is at-least-once by default: a crash between writing records and committing offsets means the records are written again after the restart. Two cases can do better.

**Sinks.** Exactly-once is up to the connector: one that writes the records and the offsets to the destination in one transaction (a JDBC sink storing offsets in a table), or that writes idempotently (upserts by key), gives exactly-once results. The framework's part is to not hand it records of aborted transactions: the user guide says to set `consumer.isolation.level=read_committed` on the worker, or allow `consumer.override.isolation.level` per connector.

**Sources** (KIP-618, Kafka 3.3). Connect can write a source task's records and its offsets in one Kafka transaction, so that after a crash either both are there or neither is ([[transactions-and-exactly-once]] has the transaction mechanics):

- On every worker, `exactly.once.source.support=enabled`. A new cluster sets it at once; an existing one goes through two rolling restarts, first `preparing`, then `enabled`.
- **Distributed mode only**: "standalone Connect workers cannot provide exactly-once semantics", since the offsets must be in a Kafka topic to be in the transaction.
- Each task gets a transactional producer with the id `${groupId}-${connector}-${taskId}`. Before a new generation of tasks starts, the leader **fences** the old producers, using the `tasks-fencing-<name>` record in the config topic to know how many there were, so a zombie task on a worker that lost its session cannot commit.
- Per connector: `exactly.once.support` (`requested`, the default, or `required`, which refuses to create the connector unless it declares support), `transaction.boundary` (`poll`, one transaction per batch the task returns, the default; `interval`, every `transaction.boundary.interval.ms`; or `connector`, where the connector decides) and `offsets.storage.topic` (a separate offsets topic for this connector).
- On a secured cluster, the worker needs ACLs for those transactional ids.

The connector must also be able to read its source again from an offset; the FileStream source says it can as long as it reads a real file (its `exactlyOnceSupport` returns `SUPPORTED` when `file` is set). klab's worker runs with exactly-once support off, so a connector that requires it is refused at validation:

```console runnable
$ curl -s -X PUT -H 'Content-Type: application/json' localhost:8083/connector-plugins/FileStreamSource/config/validate --data '{"connector.class":"FileStreamSource","name":"eos-check","file":"/home/learner/lab/in.txt","topic":"lines","exactly.once.support":"required"}' | jq -c '.error_count, (.configs[] | select(.value.errors != []) | .value | {name, errors})'
1
{"name":"exactly.once.support","errors":["This worker does not have exactly-once source support enabled."]}
```

Stop klab's worker:

```console runnable
$ klab stop
stopped
```

```mistakes
- **Leaving the internal topics to automatic creation in production.** They get the defaults; create them with the partitions and replication you want, with connect-internal-topics.sh or kafka-topics.sh.
- **Giving two Connect clusters the same group.id or the same storage topics.** They become one cluster, or overwrite each other's configs.
- **Reusing a consumer group's name as group.id.** The docs say it "must not conflict with consumer group IDs".
- **Setting errors.tolerance=all with no log and no DLQ.** Bad records disappear without a trace.
- **Expecting a DLQ for a source connector.** Dead-letter queues are for sinks; a source skips and, at most, logs.
- **Retrying a malformed record with errors.retry.timeout.** It fails every time; retries are for errors that may pass.
- **Forgetting errors.deadletterqueue.topic.replication.factor on a small cluster.** Connect creates the DLQ topic when the task starts, and with the default 3 on fewer brokers it cannot, so the task fails at once.
- **Expecting exactly-once from a standalone worker.** Exactly-once sources need distributed mode and exactly.once.source.support=enabled on every worker.
```

## How others do it

Every platform needs a way to move data in and out without writing the loop yourself. They differ in where the integration runs, whether it keeps state, and how much it can change the data on the way.

| Tool | What it is | Runs where | Changes data with | Delivery |
| --- | --- | --- | --- | --- |
| Kafka Connect | a framework for source and sink connectors, offsets in Kafka | your workers (or a managed service) | SMTs and predicates, one record at a time | at-least-once; exactly-once sources since 3.3 |
| Redpanda Connect (formerly Benthos) | one binary that runs a YAML pipeline: input, processors, output | anywhere, as a process or container | processors and the Bloblang mapping language | at-least-once, no disk state |
| RabbitMQ Shovel | a plugin that moves messages from a source to a destination | inside the RabbitMQ node | nothing to speak of | acks and publisher confirms |
| NATS-Kafka bridge | a separate program that maps subjects to topics and back | beside both | subject and topic mapping | as each side's clients give |
| Pulsar IO | source and sink connectors that run on Pulsar Functions workers | the Pulsar cluster's function workers | Pulsar Functions | at-most-once, at-least-once or effectively-once |
| Amazon Data Firehose | a managed delivery stream to storage and analytics | AWS | an optional Lambda | managed, buffered |
| Amazon EventBridge Pipes | a managed point-to-point pipe: source, filter, enrichment, target | AWS | filters, an enrichment call, input transformers | order kept when the source keeps it |
| Azure Event Hubs Capture | built-in copying of an event hub into storage | Azure, in the service | none: Avro (or Parquet through the no-code editor) | managed, windowed |
| Confluent Cloud connectors | Kafka Connect connectors run for you | Confluent Cloud | SMTs | as Connect |
| Debezium Server | Debezium's CDC connectors without Kafka, writing to another system | a standalone application | Debezium's SMTs | at-least-once, offsets in a file, Redis or a database |

What the rows say:

- **Redpanda Connect** is the closest rival to Connect itself, from the Benthos project Redpanda took over. Redpanda's docs call it "a declarative connector framework"; its README says it "moves data between a wide range of sources and sinks" with "hydration, enrichment, transformation, and filtering along the way", "uses Bloblang for mapping, runs as a single static binary or container image", and processes messages "using an in-process transaction model with no disk-persisted state". So no cluster, no internal topics, and no offsets of its own: it acknowledges the input only after the output has the message, which is at-least-once as long as the input can redeliver. It talks to Kafka, NATS, RabbitMQ, the clouds and much more, and some components need an enterprise licence. All of that is from Redpanda's own pages, a vendor source. Pick it for pipelines with real mapping logic between any two systems, without running a Connect cluster.
- **RabbitMQ** has no connector framework; it has plugins. The Shovel is "a core RabbitMQ plugin that unidirectionally moves messages from a source to a destination", between AMQP 0-9-1 and AMQP 1.0 endpoints, which may be another broker product (and, since 4.2, `local` shovels within one cluster), with acknowledgements and publisher confirms "to ensure data safety in case of connection and node failures". Dynamic shovels are runtime parameters, the modern kind. Federation links brokers too: a federated exchange replays what is published upstream, and a federated queue fetches messages from upstream only for its own consumers. Protocol plugins (MQTT, STOMP) let other clients in. To reach a database or a bucket, you write a consumer or run a tool like Redpanda Connect. [[rabbitmq-compared]] runs RabbitMQ beside Kafka.
- **NATS** has no connector framework in the server either. The NATS-Kafka bridge "implements a multi-connector bridge between NATS, NATS Streaming, JetStream and Kafka topics", each connector one direction, configured in one file. Beyond Kafka, NATS users reach for Redpanda Connect's NATS inputs and outputs or Debezium Server's NATS JetStream sink. [[nats-jetstream-compared]] covers NATS itself.
- **Pulsar IO** is the most Connect-like: "connectors that interact with external systems", sources into Pulsar and sinks out of it, which "all run on Functions workers", created with `pulsar-admin sources create` and `pulsar-admin sinks create`, with a chosen processing guarantee (at-least-once by default). [[pulsar-and-the-rest]] has Pulsar's architecture.
- **Amazon Data Firehose** (formerly Kinesis Data Firehose) is a sink with nothing to run: "a fully managed service for delivering real-time streaming data to destinations such as Amazon S3, Amazon Redshift, Amazon OpenSearch Service", Splunk, Apache Iceberg tables and HTTP endpoints. It buffers by size and interval before writing and can transform through Lambda; it reads from direct puts, a Kinesis data stream or Amazon MSK. **EventBridge Pipes** "connects sources to targets" point to point, with optional filtering and enrichment; its sources include Kinesis, DynamoDB streams, SQS, Amazon MQ, Amazon MSK and self-managed Kafka, and "If a source enforces order to the events sent to EventBridge Pipes, that order is maintained". [[cloud-services-compared]] has the rest of AWS.
- **Azure Event Hubs Capture** is a single built-in sink: it "automatically captures streaming data that flows through Event Hubs to an Azure Blob Storage or Azure Data Lake Storage account" in Avro, in windows of a time or a size, whichever comes first, on the Standard, Premium and Dedicated tiers ("The Basic tier doesn't support Capture"). No code and no transforms, and only one destination kind; for anything else, Event Hubs' Kafka endpoint lets Kafka Connect itself read it.
- **Confluent Cloud** runs Connect for you: "100+ fully managed Apache Kafka connectors" set up in a console or CLI, with SMTs and custom connectors you upload, and limits documented per connector (a vendor source). Amazon MSK Connect does the same for MSK. You keep the Connect model and lose the workers to run.
- **Debezium Server** takes Debezium's change-data-capture source connectors out of Kafka: "a ready-to-use application that streams change events from a source database" to Kinesis, Pub/Sub, Event Hubs, Pulsar, RabbitMQ streams, NATS JetStream, Redis streams, HTTP and more. It is Connect's engine embedded in one process, its offsets in a file by default (`FileOffsetBackingStore`) or in Redis or a database, configured with `debezium.source.*` and `debezium.sink.*` properties. [[change-data-capture]] runs Debezium the Connect way.

The pattern: Kafka Connect is a cluster of its own, which costs operating but gives offsets, scaling and restarts in one model, and works with any Kafka-compatible broker (Redpanda, Event Hubs' Kafka endpoint, MSK). The managed services trade flexibility for nothing to run, each for its own cloud's destinations. Redpanda Connect trades Connect's stored offsets and cluster for one stateless binary. RabbitMQ and NATS leave integration to separate tools.

When you would pick each:

- **Kafka Connect** when Kafka is the hub, the connectors you need exist for it, and you want restarts, offsets and scaling handled the same way for all of them.
- **Redpanda Connect** for a pipeline with mapping, enrichment or fan-out logic between any two systems, as one process, or to integrate RabbitMQ or NATS with anything.
- **RabbitMQ Shovel** to move messages between RabbitMQ brokers, queues or other AMQP brokers, not into databases.
- **The NATS-Kafka bridge** to join a NATS system and a Kafka one, subject to topic.
- **Pulsar IO** when Pulsar is the hub.
- **Firehose** to land a stream in S3, Redshift, OpenSearch or Iceberg with nothing to run; **EventBridge Pipes** for one AWS source to one AWS target with a filter and an enrichment call.
- **Event Hubs Capture** to archive every event of an event hub to storage, at no extra charge on Premium and Dedicated.
- **Confluent Cloud's or MSK's managed connectors** to keep Connect and stop running workers.
- **Debezium Server** for change data capture into something that is not Kafka.

## Practice

```quiz
id: dm-topics
question: What does the config.storage.topic of a distributed Connect cluster hold?
options:
  - Source connectors' offsets
  - text: Connector configs, task configs, commit records and target states
    correct: true
  - Each task's RUNNING or FAILED state
  - The records that failed
explain: Offsets are in offset.storage.topic, states in status.storage.topic; the config topic has one partition so every worker sees changes in the same order.
```

```quiz
id: dm-compact
question: Why are all three internal topics compacted?
options:
  - To save broker CPU
  - text: Each is a table of latest values per key, which a starting worker reads from the beginning
    correct: true
  - Compaction makes them transactional
  - Connect cannot read deleted segments
explain: Only the latest config, offset and status per key matter; compaction keeps those and drops the history.
```

```quiz
id: dm-delay
question: A worker of a three-worker cluster is restarted for an upgrade and is back after two minutes. What happens to its tasks with the defaults?
options:
  - They move to the other workers at once, and back when it returns
  - text: They wait unassigned, and the worker gets them back when it rejoins within scheduled.rebalance.max.delay.ms (5 minutes)
    correct: true
  - Every task in the cluster restarts twice
  - They fail and must be restarted by hand
explain: Incremental cooperative rebalancing waits for a departed worker; the cost is that its tasks run nowhere meanwhile.
```

```quiz
id: dm-tolerance
question: A sink connector has errors.tolerance=all and nothing else set. A record cannot be converted. What happens?
options:
  - The task fails
  - text: The record is skipped with no log line and no copy anywhere
    correct: true
  - The record goes to a topic named dlq.<connector>
  - The task retries the record for 60 seconds
explain: Pair tolerance with errors.log.enable or errors.deadletterqueue.topic.name, or skipped records leave no trace.
```

```quiz
id: dm-dlq-source
question: Which connectors can write failed records to errors.deadletterqueue.topic.name?
options:
  - Every connector
  - Only source connectors
  - text: Only sink connectors
    correct: true
  - Only connectors in standalone mode
explain: The DLQ is for records a sink, its transforms or its converters could not process.
```

```quiz
id: dm-stage
question: A DLQ record has the header __connect.errors.stage=VALUE_CONVERTER. What failed?
options:
  - text: Turning the record's value bytes into Connect data
    correct: true
  - The sink's put()
  - A transform
  - Producing to the destination
explain: TRANSFORMATION and TASK_PUT are the stages for a transform and the sink's write.
```

```quiz
id: dm-eos
question: What do exactly-once source connectors (KIP-618) need?
options:
  - text: Distributed mode, exactly.once.source.support=enabled on every worker, and a connector that can resume from its offsets
    correct: true
  - Standalone mode with a transactional offsets file
  - Only exactly.once.support=required in the connector config
  - consumer.isolation.level=read_committed on the worker
explain: Records and offsets are written in one transaction per task; read_committed is the sink side.
```

```quiz
id: dm-others
question: Which of these keeps no offsets of its own and gives at-least-once by acknowledging its input only after its output has the message?
options:
  - Kafka Connect
  - text: Redpanda Connect
    correct: true
  - Debezium Server
  - Pulsar IO
explain: Redpanda's docs describe an in-process transaction model with no disk-persisted state. Connect and Debezium Server store offsets, and a Pulsar IO sink reads through a Pulsar subscription, whose cursor is its stored position.
```

```command
id: dm-internal-cmd
question: Create the internal topics of the Connect cluster described in /etc/connect/worker.properties, without starting a worker.
accept:
  - connect-internal-topics.sh create --worker-config /etc/connect/worker.properties
pattern: '^connect-internal-topics\.sh create --worker-config /etc/connect/worker\.properties$'
placeholder: connect-internal-topics.sh …
```

```task
id: dm-internal-topics
title: Create a Connect cluster's topics ahead
goal: |
  Write a worker file `~/lab/ops.properties` for a Connect cluster with the group `ops`, the storage topics `ops-configs`, `ops-offsets` and `ops-status`, replication factor 1 for all three, 6 partitions for the offsets topic and 3 for the status topic, on `localhost:9092`. Create its internal topics with `connect-internal-topics.sh`, without starting a worker.
setup: |
  @include shared/connect.sh
  for t in ops-configs ops-offsets ops-status; do drop_topic $t; done
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/ops.properties
hints:
  - "The keys are `group.id`, `config.storage.topic`, `offset.storage.topic`, `status.storage.topic`, `*.replication.factor`, `offset.storage.partitions` and `status.storage.partitions`."
  - "`KAFKA_HEAP_OPTS=-Xmx256m connect-internal-topics.sh create --worker-config ~/lab/ops.properties`: without the heap setting the tool asks for 2 GB and is killed."
checks:
  - name: The three topics have 1, 6 and 3 partitions
    run: |
      for t in ops-configs ops-offsets ops-status; do
        kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic "$t" 2>/dev/null | head -n 1 | grep -o 'PartitionCount: [0-9]*' | sed "s/^/$t /"
      done
    expect: |
      ops-configs PartitionCount: 1
      ops-offsets PartitionCount: 6
      ops-status PartitionCount: 3
  - name: All three are compacted
    run: |
      for t in ops-configs ops-offsets ops-status; do
        kafka-configs.sh --bootstrap-server localhost:9092 --entity-type topics --entity-name "$t" --describe 2>/dev/null | grep -o 'cleanup\.policy=compact' | head -n 1 | sed "s/^/$t /"
      done
    expect: |
      ops-configs cleanup.policy=compact
      ops-offsets cleanup.policy=compact
      ops-status cleanup.policy=compact
  - name: No Connect worker was started for it
    run: pgrep -fc '[C]onnectDistributed /home/learner/lab/ops.properties' || true
    expect: "0"
solution: |
  mkdir -p ~/lab
  printf '%s\n' bootstrap.servers=localhost:9092 group.id=ops config.storage.topic=ops-configs offset.storage.topic=ops-offsets status.storage.topic=ops-status config.storage.replication.factor=1 offset.storage.replication.factor=1 status.storage.replication.factor=1 offset.storage.partitions=6 status.storage.partitions=3 > ~/lab/ops.properties
  KAFKA_HEAP_OPTS=-Xmx256m connect-internal-topics.sh create --worker-config ~/lab/ops.properties
```

```task
id: dm-dlq
title: Keep a sink running past bad records
goal: |
  klab's distributed worker is running, and the topic `signals` holds four records, one of which is not JSON. Create a sink connector `signals-out` that writes `signals` to `/home/learner/lab/signals.txt`, reading the values as plain JSON (no schema envelope), which skips records it cannot read, logs them, and writes them to the dead-letter topic `dlq.signals` (replication factor 1) with the error context headers.
setup: |
  @include shared/connect.sh
  fresh_connect distributed
  fresh_topic signals 1
  drop_topic dlq.signals
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group connect-signals-out >/dev/null 2>&1 || true
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/signals.txt
  printf '%s\n' '{"s":"a"}' '{"s":"b"}' '<html>' '{"s":"d"}' | kcat -b localhost:9092 -P -t signals
hints:
  - "`value.converter=org.apache.kafka.connect.json.JsonConverter` with `value.converter.schemas.enable=false`."
  - "`errors.tolerance`, `errors.log.enable`, `errors.deadletterqueue.topic.name`, `errors.deadletterqueue.topic.replication.factor` and `errors.deadletterqueue.context.headers.enable`."
checks:
  - name: signals-out and its task are running
    run: curl -s localhost:8083/connectors/signals-out/status | jq -r '.connector.state, .tasks[].state'
    expect: |
      RUNNING
      RUNNING
    within: 60
  - name: signals.txt has the three good records
    run: grep -o 's=[a-z]' /home/learner/lab/signals.txt
    expect: |
      s=a
      s=b
      s=d
    within: 60
  - name: dlq.signals holds the bad record
    run: kcat -b localhost:9092 -C -t dlq.signals -e -q -f '%s\n' 2>/dev/null
    expect: "<html>"
    within: 60
  - name: Its headers say it came from offset 2 of signals and failed in the value converter
    run: kcat -b localhost:9092 -C -t dlq.signals -e -q -f '%h\n' 2>/dev/null | tr ',' '\n' | grep -E '^__connect\.errors\.(topic|offset|stage)=' | sort
    expect: |
      __connect.errors.offset=2
      __connect.errors.stage=VALUE_CONVERTER
      __connect.errors.topic=signals
    within: 60
solution: |
  curl -s -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/signals-out/config --data '{"connector.class":"FileStreamSink","file":"/home/learner/lab/signals.txt","topics":"signals","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false","errors.tolerance":"all","errors.log.enable":"true","errors.deadletterqueue.topic.name":"dlq.signals","errors.deadletterqueue.topic.replication.factor":"1","errors.deadletterqueue.context.headers.enable":"true"}'
```
