---
id: what-connect-is
title: What Kafka Connect is
summary: "Most data in Kafka comes from somewhere else and goes somewhere else: a database, a log file, a bucket, a search index. Kafka Connect is the framework that moves it, so nobody writes the same producer loop with its offsets, retries and scaling again. This lesson names its parts, follows one record through a source and a sink, finds the connectors Kafka 4.4 ships and why two of them are hidden from the classpath, lists plugins with connect-plugin-path.sh, and starts klab's Connect to ask its REST API what it can run."
minutes: 35
objectives:
  - Name the parts of Connect (worker, connector, task, converter, transform, predicate) and what each does
  - Follow a record through a source connector and through a sink connector, and say where each keeps its position
  - Say what standalone and distributed mode are for
  - List the Connect jars Kafka 4.4 ships, and say why the FileStream connectors need plugin.path
  - Explain plugin.path, class loader isolation, aliases and plugin.discovery, and list plugins with connect-plugin-path.sh
  - Start klab's Connect, read its worker configuration, and ask the REST API for its version, health and plugins
sources:
  - title: "Kafka Connect: overview"
    url: https://kafka.apache.org/44/kafka-connect/overview/
  - title: "Kafka Connect: user guide"
    url: https://kafka.apache.org/44/kafka-connect/user-guide/
  - title: "Kafka Connect configs"
    url: https://kafka.apache.org/44/configuration/kafka-connect-configs/
  - title: "kafka-run-class.sh (4.4.0), the classpath and its exclusions"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/bin/kafka-run-class.sh
  - title: "KAFKA-13748: do not include the FileStream connectors in Connect's CLASSPATH and plugin.path by default"
    url: https://issues.apache.org/jira/browse/KAFKA-13748
  - title: "ConnectPluginPath.java (4.4.0), connect-plugin-path.sh"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/ConnectPluginPath.java
  - title: "RootResource.java (4.4.0), GET / and GET /health"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/runtime/src/main/java/org/apache/kafka/connect/runtime/rest/resources/RootResource.java
  - title: "ConnectorPluginsResource.java (4.4.0), GET /connector-plugins"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/runtime/src/main/java/org/apache/kafka/connect/runtime/rest/resources/ConnectorPluginsResource.java
resources:
  - title: "Kafka Connect: connector development guide"
    url: https://kafka.apache.org/44/kafka-connect/connector-development-guide/
    kind: docs
    note: How a connector and its tasks are written, for when you need one that does not exist.
  - title: "KIP-898: Modernize Connect plugin discovery"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-898%3A+Modernize+Connect+plugin+discovery
    kind: spec
    note: Why plugin.discovery and connect-plugin-path.sh exist, and what ServiceLoader manifests change.
---

## Why a framework

Say orders live in PostgreSQL and the analytics team wants them in Kafka, and from Kafka in a search index. Each half is a loop: read some rows, produce them, remember how far you got; consume some records, write them, commit. Writing that loop well is the hard part. Where is the position kept, so a restart does not start over or skip? What happens when the database is down for a minute? How do four machines share the work, and how does a fifth join? How does someone change the table list without a deploy?

Kafka Connect answers those once. In the docs' words it is "a tool for scalably and reliably streaming data between Apache Kafka and other systems", with "a common framework for Kafka connectors", "distributed and standalone modes", a "REST interface" and "automatic offset management" ([overview](https://kafka.apache.org/44/kafka-connect/overview/)). A connector author writes only the part that talks to the other system. Everything else, the Kafka clients, the offsets, the retries, the scaling, the configuration, is Connect's.

So Connect is the "integration" part of Kafka: [[geo-replication]] already used it without saying so, since MirrorMaker 2 is a set of Connect connectors, and [[change-data-capture]] uses it to run Debezium.

## The parts

| Part | What it is |
| --- | --- |
| **Worker** | A JVM process that runs connectors and tasks, and serves the REST API. One or many. |
| **Connector** | A plugin plus a configuration, such as "read `/var/log/app.log` into the topic `app-log`". It does not copy data itself: it decides how to split the job and hands out task configurations. |
| **Task** | The thread that copies data. A connector asks for up to `tasks.max` of them; one table, file or partition range each. |
| **Converter** | Turns Connect's in-memory records into the bytes stored in Kafka, and back: JSON, plain strings, Avro with a schema registry. Set per worker, overridable per connector. |
| **Transform (SMT)** | A single message transform: a small, per-record change, such as adding a field, masking one or renaming the topic. A chain of them per connector. |
| **Predicate** | A condition that decides whether a transform applies to a record. |

Two kinds of connector, by direction:

- A **source connector** reads from another system and writes to Kafka. Its tasks return records from `poll()`, each carrying a *source partition* and *source offset* in the other system's terms: for a file, its name and a byte position; for a database, a table and a log position. Connect stores those offsets for it.
- A **sink connector** reads from Kafka and writes to another system. Its tasks get records in `put()`. Its position is an ordinary consumer group, named `connect-<connector name>`, so [[consumer-groups]]' tools work on it.

A record on its way through a source connector goes:

1. the task's `poll()` returns a `SourceRecord` (value, optional key and schema, topic, source partition and offset);
2. the transform chain runs, record by record; a transform may change it or drop it;
3. the key and value converters turn it into bytes;
4. Connect's producer writes it to the topic;
5. after the write is acknowledged, Connect commits the source offset, every `offset.flush.interval.ms` (60 s by default).

And through a sink connector, the same in reverse: Connect's consumer reads bytes, the converters turn them into Connect data, the transforms run, the task's `put()` writes them out, and the consumer group's offset is committed when the task flushes.

The converter sits between the connector and the bytes. That is the point of the design: the docs say the converter "is independent of connectors" and "allows any connector to work with any serialization format" ([user guide](https://kafka.apache.org/44/kafka-connect/user-guide/)). A database connector does not know about JSON or Avro; it produces records with a schema, and the worker's converter decides what lands in the topic. The fourth lesson of this module is about that layer.

## Two modes

- **Standalone**: one worker, its source offsets in a local file, connectors given as files on its command line (or created through REST, and forgotten at a restart). The docs: "simpler to setup", "useful in situations where only one worker makes sense (e.g. collecting log files)", but no fault tolerance.
- **Distributed**: workers that share a `group.id` form a Connect cluster. They keep configurations, offsets and statuses in three Kafka topics, share the tasks among themselves and move them when a worker joins or dies. Connectors are created only through REST.

The next lesson runs standalone, the last one distributed.

## What Kafka 4.4 ships

Connect is part of the Apache Kafka download; nothing else to install. Its jars are in `libs/`:

```console runnable
$ ls /opt/kafka/libs | grep '^connect-'
connect-api-4.4.0.jar
connect-basic-auth-extension-4.4.0.jar
connect-file-4.4.0.jar
connect-json-4.4.0.jar
connect-mirror-4.4.0.jar
connect-mirror-client-4.4.0.jar
connect-runtime-4.4.0.jar
connect-transforms-4.4.0.jar
```

| Jar | What is in it |
| --- | --- |
| `connect-api` | the interfaces plugins implement: `SourceConnector`, `SinkTask`, `Converter`, `Transformation`, `Predicate` |
| `connect-runtime` | the worker itself, standalone and distributed, the REST server, and the converters for plain types (`StringConverter`, `ByteArrayConverter`, `LongConverter` and friends) |
| `connect-json` | `JsonConverter` |
| `connect-transforms` | the built-in SMTs and predicates |
| `connect-file` | `FileStreamSourceConnector` and `FileStreamSinkConnector`, example connectors that read and write lines of a file |
| `connect-mirror`, `connect-mirror-client` | the MirrorMaker 2 connectors of [[geo-replication]] |
| `connect-basic-auth-extension` | a REST extension that puts HTTP basic authentication in front of the API |

So out of the box a worker can run two kinds of connector: the FileStream pair and MirrorMaker 2. Real connectors (JDBC, S3, Elasticsearch, Debezium) are separate downloads from their projects.

The FileStream connectors are special. The user guide says they "are not included by default to the CLASSPATH or the plugin.path of the Connect worker", and the start script proves it:

```console runnable
$ grep -o 'connect-file[^)]*' /opt/kafka/bin/kafka-run-class.sh
connect-file.*\.jar
```

That is the end of the regular expression `kafka-run-class.sh` uses to leave jars off the classpath, next to test and source jars. The FileStream connectors are toys: they read a file with no rotation or locking, and they reach the worker's local disk, so anyone who can call the REST API could use them to read or write files on that machine. Kafka 3.2 took them off the default classpath for that reason (KAFKA-13748): they were only ever meant for the quickstart. To use them, a worker lists the jar in `plugin.path`, as klab's worker does.

## plugin.path and isolation

`plugin.path` is the worker setting that says where plugins live: "List of paths separated by commas (,) that contain plugins (connectors, converters, transformations). A path may be a plugin archive (JAR or ZIP), or a directory containing plugins" ([configs](https://kafka.apache.org/44/configuration/kafka-connect-configs/)). The default is null: only the classpath.

Each entry in a plugin directory is loaded with **its own class loader**. The docs: "Multiple plugins placed under the same direct child directory share the same class loader. For class loading isolation, place each plugin and its dependencies in its own direct child directory". So with `plugin.path=/opt/connectors`:

```
/opt/connectors/
  jdbc/            one plugin, its own class loader
    kafka-connect-jdbc.jar
    postgresql.jar
  s3/              another, another class loader
    kafka-connect-s3.jar
    jackson-databind-2.15.jar
  debezium.jar     an uber-jar is a plugin too
```

Isolation is what lets two connectors depend on different versions of the same library. The Connect API and the Kafka clients come from the worker; everything else a plugin needs comes from its own folder. A jar dropped on the worker's classpath instead gets no isolation and can break other plugins, so the classpath is for nothing but Kafka.

A plugin is named by its class or an **alias**: the simple class name, or the simple name without its type suffix. `org.apache.kafka.connect.file.FileStreamSourceConnector` can be written `FileStreamSourceConnector` or `FileStreamSource` in `connector.class`, as long as no other plugin has the same short name.

How a worker finds plugins is `plugin.discovery`. The old way scans every class in every jar by reflection, which is slow on a big plugin path. The new way reads ServiceLoader manifests (`META-INF/services/...` files that list a jar's plugins). The values:

| Value | Meaning |
| --- | --- |
| `only_scan` | reflection only, as before 3.6 |
| `hybrid_warn` (default) | both, and a warning for plugins with no manifest |
| `hybrid_fail` | both, and the worker refuses to start if a plugin has no manifest |
| `service_load` | manifests only: the fastest start, and plugins without a manifest are invisible |

## connect-plugin-path.sh

`connect-plugin-path.sh` reads a plugin path the way a worker would, without starting one. Its `list` command prints a table of what it finds; its `sync-manifests` command writes the missing ServiceLoader manifests, so that a path can move to `plugin.discovery=service_load`. It takes the plugins from `--plugin-location` (one jar or folder), `--plugin-path` (a comma-separated path) or `--worker-config` (the `plugin.path` of a worker file), each repeatable:

```console runnable
$ KAFKA_HEAP_OPTS=-Xmx256m connect-plugin-path.sh list --plugin-location /opt/kafka/libs/connect-file-4.4.0.jar 2>/dev/null
pluginName	firstAlias	secondAlias	pluginVersion	pluginType	isLoadable	hasManifest	pluginLocation
org.apache.kafka.connect.file.FileStreamSourceConnector	FileStreamSourceConnector	FileStreamSource	4.4.0	source	true	true	/opt/kafka/libs/connect-file-4.4.0.jar
org.apache.kafka.connect.file.FileStreamSinkConnector	FileStreamSinkConnector	FileStreamSink	4.4.0	sink	true	true	/opt/kafka/libs/connect-file-4.4.0.jar

Total plugins:      	2
Loadable plugins:   	2
Compatible plugins: 	2
```

`KAFKA_HEAP_OPTS=-Xmx256m` in front of the command sets that variable for this one command, and caps the tool's Java heap at 256 MB. Without it, the script asks for a heap of up to 2 GB (`-Xmx2G`), more than this lab machine can spare beside its broker: the kernel kills the tool after the header line, and the shell reports exit status 137. The other `connect-*` tools in this module take the same prefix; klab starts its own workers with a small heap already.

The table is tab-separated, one row per plugin class and type:

- **`pluginName`**: the full class name.
- **`firstAlias`**, **`secondAlias`**: the two short names `connector.class` accepts (`N/A` when there is none).
- **`pluginVersion`**: what the plugin reports; the Kafka ones report the Kafka version.
- **`pluginType`**: `source`, `sink`, `converter`, `header_converter`, `transformation`, `predicate`, `config_provider`, `rest_extension` or `connector_client_config_override_policy`.
- **`isLoadable`**: the class can be loaded and instantiated.
- **`hasManifest`**: it is listed in a ServiceLoader manifest, so `service_load` would find it.
- **`pluginLocation`**: the jar or folder it came from, the unit of isolation.

After a blank line, the summary: plugins found, loadable, and **compatible** (loadable and with a manifest). When "Compatible" is lower than "Loadable", `sync-manifests --dry-run` shows what it would add. `2>/dev/null` drops the tool's log lines on stderr; the table and the summary are on stdout. The tool scans the classpath too, but prints only the locations you name, so the MirrorMaker 2 connectors, which come from `libs/` on the classpath, are not in this list. The order of the rows is not fixed.

## klab's Connect

`klab connect standalone` writes a worker configuration, starts a standalone worker with a 192 MB heap, and waits until its REST API answers:

```console runnable
$ klab connect standalone
Connect (standalone) up: http://localhost:8083

$ cat /var/lib/klab/connect/worker.properties
bootstrap.servers=localhost:9092
key.converter=org.apache.kafka.connect.json.JsonConverter
value.converter=org.apache.kafka.connect.json.JsonConverter
listeners=http://localhost:8083
plugin.path=/opt/kafka/libs/connect-file-4.4.0.jar
offset.storage.file.filename=/var/lib/klab/connect/offsets
```

Six lines are a whole worker:

- **`bootstrap.servers`**: the Kafka cluster the worker's own clients connect to.
- **`key.converter`**, **`value.converter`**: the default converters, here JSON for both; every connector can override them.
- **`listeners`**: where the REST API listens. The default is `http://:8083`, every interface; klab binds it to `localhost` only, because the API has no authentication by default.
- **`plugin.path`**: the FileStream jar, so the worker can load it. klab adds `/opt/kafka-plugins` to the list when that folder exists, which happens only in the [[change-data-capture]] module: its lab unpacks Debezium's PostgreSQL connector there. In this module the folder does not exist, so the line ends at the jar.
- **`offset.storage.file.filename`**: standalone only, the file where source offsets are kept.

The worker's log is in `/var/lib/klab/connect/logs/connect.log`.

## Asking the worker

The REST API answers JSON; `jq` prints it readably. `GET /` says which worker this is:

```console runnable
$ curl -s localhost:8083/ | jq
{
  "version": "4.4.0",
  "commit": "1156b2752aaa28ea",
  "kafka_cluster_id": "wZqzTJE7VMObpSxohC4XlA"
}

$ curl -s localhost:8083/health | jq
{
  "status": "healthy",
  "message": "Worker has completed startup and is ready to handle requests."
}
```

`version` and `commit` are the worker's build; `kafka_cluster_id` is the cluster it is connected to, the lab node's fixed id. `GET /health` is for load balancers and Kubernetes probes: 200 with `healthy` once the worker is ready, 503 with `starting` while it is still starting, 500 with `unhealthy` when it cannot answer in time.

`GET /connector-plugins` lists the connectors this worker can run:

```console runnable
$ curl -s localhost:8083/connector-plugins | jq -c '.[]'
{"class":"org.apache.kafka.connect.file.FileStreamSinkConnector","type":"sink","version":"4.4.0"}
{"class":"org.apache.kafka.connect.file.FileStreamSourceConnector","type":"source","version":"4.4.0"}
{"class":"org.apache.kafka.connect.mirror.MirrorCheckpointConnector","type":"source","version":"4.4.0"}
{"class":"org.apache.kafka.connect.mirror.MirrorHeartbeatConnector","type":"source","version":"4.4.0"}
{"class":"org.apache.kafka.connect.mirror.MirrorSourceConnector","type":"source","version":"4.4.0"}
```

Five: the FileStream pair from the connect-file jar and the three MirrorMaker 2 connectors from the classpath, all with Kafka's version. A worker with more on its plugin path lists those too, each with its own version. `-c` prints each object on one line; `.[]` takes the array apart. The docs warn that the list is that of "the worker that handles the request": in a cluster whose workers have different plugins installed, two requests can disagree.

With `connectorsOnly=false` it lists every plugin, converters and transforms too:

```console runnable
$ curl -s 'localhost:8083/connector-plugins?connectorsOnly=false' | jq -r '.[].type' | sort | uniq -c
      9 converter
     10 header_converter
      3 predicate
      1 sink
      4 source
     26 transformation

$ curl -s 'localhost:8083/connector-plugins?connectorsOnly=false' | jq -r '.[] | select(.type=="converter") | .class'
org.apache.kafka.connect.converters.BooleanConverter
org.apache.kafka.connect.converters.ByteArrayConverter
org.apache.kafka.connect.converters.DoubleConverter
org.apache.kafka.connect.converters.FloatConverter
org.apache.kafka.connect.converters.IntegerConverter
org.apache.kafka.connect.converters.LongConverter
org.apache.kafka.connect.converters.ShortConverter
org.apache.kafka.connect.json.JsonConverter
org.apache.kafka.connect.storage.StringConverter
```

The query is in quotes because `?` and `&` mean something to the shell. A converter that can also convert headers is listed under both types, and `SimpleHeaderConverter`, the default header converter, only under `header_converter`. Most transformations come in pairs, `$Key` and `$Value`, one for each half of the record: Kafka's 16 transforms are 26 classes. Everything counted here is Kafka's own: the nine converters are all `org.apache.kafka` classes, and the one sink and four sources are the five connectors of the list above.

Each plugin describes its own settings. For `FileStreamSource`:

```console runnable
$ curl -s localhost:8083/connector-plugins/FileStreamSource/config | jq -c '.[] | {name, type, required, default_value}'
{"name":"file","type":"STRING","required":false,"default_value":null}
{"name":"topic","type":"STRING","required":true,"default_value":null}
{"name":"batch.size","type":"INT","required":false,"default_value":"2000"}
{"name":"name","type":"STRING","required":true,"default_value":null}
{"name":"connector.class","type":"STRING","required":true,"default_value":null}
{"name":"connector.plugin.version","type":"STRING","required":false,"default_value":"4.4.0"}
{"name":"tasks.max","type":"INT","required":false,"default_value":"1"}
{"name":"tasks.max.enforce","type":"BOOLEAN","required":false,"default_value":"true"}
{"name":"key.converter","type":"CLASS","required":false,"default_value":null}
{"name":"key.converter.plugin.version","type":"STRING","required":false,"default_value":null}
{"name":"value.converter","type":"CLASS","required":false,"default_value":null}
{"name":"value.converter.plugin.version","type":"STRING","required":false,"default_value":null}
{"name":"header.converter","type":"CLASS","required":false,"default_value":null}
{"name":"header.converter.plugin.version","type":"STRING","required":false,"default_value":null}
{"name":"transforms","type":"LIST","required":false,"default_value":""}
{"name":"predicates","type":"LIST","required":false,"default_value":""}
{"name":"config.action.reload","type":"STRING","required":false,"default_value":"restart"}
{"name":"errors.retry.timeout","type":"LONG","required":false,"default_value":"0"}
{"name":"errors.retry.delay.max.ms","type":"LONG","required":false,"default_value":"60000"}
{"name":"errors.tolerance","type":"STRING","required":false,"default_value":"none"}
{"name":"errors.log.enable","type":"BOOLEAN","required":false,"default_value":"false"}
{"name":"errors.log.include.messages","type":"BOOLEAN","required":false,"default_value":"false"}
{"name":"topic.creation.groups","type":"LIST","required":false,"default_value":""}
{"name":"exactly.once.support","type":"STRING","required":false,"default_value":"requested"}
{"name":"transaction.boundary","type":"STRING","required":false,"default_value":"poll"}
{"name":"transaction.boundary.interval.ms","type":"LONG","required":false,"default_value":null}
{"name":"offsets.storage.topic","type":"STRING","required":false,"default_value":null}
```

So the source connector takes three settings of its own: `file` (no file means standard input), `topic` (required) and `batch.size` (at most 2,000 lines per poll). The alias works in the URL as it does in `connector.class`. The rest are the framework's settings every connector takes, and the configs page lists them: `name`, `connector.class`, `tasks.max`, the converters and the transforms; the `errors.*` settings of the last lesson; `exactly.once.support`, `transaction.boundary` and `offsets.storage.topic` for exactly-once sources, also in the last lesson; `topic.creation.groups` for topics a source creates. The `*.plugin.version` keys (KIP-891, Kafka 4.1) pin a plugin version when a worker has several installed; with none set, the newest is used.

When you are done, `klab stop` stops the worker and brings the default node back if it had to stop it (it did not here):

```console runnable
$ klab stop
stopped
```

```mistakes
- **Putting a connector's jars on the worker's classpath.** It loses isolation and can break other plugins. Give it its own folder under a plugin.path entry.
- **Putting several connectors in one plugin folder.** They then share one class loader, and their dependencies can clash.
- **Expecting the FileStream connectors to load without plugin.path.** kafka-run-class.sh leaves connect-file-*.jar off the classpath on purpose.
- **Switching to plugin.discovery=service_load without checking.** Plugins without a ServiceLoader manifest disappear. Run connect-plugin-path.sh list and look at hasManifest first.
- **Leaving the REST API open on every interface.** Anyone who reaches it can start connectors, which means running code on the worker.
```

## Practice

```quiz
id: wc-task
question: Which part of Kafka Connect actually copies records?
options:
  - The connector
  - text: The task
    correct: true
  - The converter
  - The worker's REST server
explain: The connector splits the job and hands out task configurations; tasks do the copying, up to tasks.max of them.
```

```quiz
id: wc-converter
question: A JDBC source connector writes its rows to Kafka as JSON. Where is the choice of JSON made?
options:
  - In the JDBC connector's code
  - text: In the key and value converters, set on the worker and optionally per connector
    correct: true
  - In the topic's configuration
  - In the producer's serializer, set in the connector's code
explain: Connectors produce Connect records with schemas; converters turn them into bytes, so any connector works with any format.
```

```quiz
id: wc-sink-offsets
question: Where does a sink connector named orders-to-s3 keep its position?
options:
  - In the offsets file or offsets topic of the worker
  - text: In the consumer group connect-orders-to-s3
    correct: true
  - In the S3 bucket
  - In the status topic
explain: A sink reads with an ordinary consumer group named connect-<name>; source offsets are what the offsets file or topic holds.
```

```quiz
id: wc-classpath
question: Why do the FileStream connectors not load on a worker with no plugin.path?
options:
  - They need a licence key
  - text: kafka-run-class.sh leaves connect-file-*.jar off the classpath on purpose
    correct: true
  - They were removed in Kafka 4.0
  - They only run in distributed mode
explain: The user guide says they are not on the classpath or the plugin path by default; a worker lists the jar in plugin.path to use them.
```

```quiz
id: wc-isolation
question: Two connectors need different versions of the same JSON library. How do you install them?
options:
  - On the worker's classpath, newest version first
  - text: Each in its own direct child folder under a plugin.path entry
    correct: true
  - Both in one folder under plugin.path
  - In two different workers only
explain: Each direct child of a plugin.path directory gets its own class loader; plugins in one folder share one.
```

```quiz
id: wc-alias
question: Which of these can go in connector.class for org.apache.kafka.connect.file.FileStreamSinkConnector? Choose all that apply.
options:
  - text: FileStreamSink
    correct: true
  - text: FileStreamSinkConnector
    correct: true
  - text: org.apache.kafka.connect.file.FileStreamSinkConnector
    correct: true
  - file.FileStreamSink
explain: The full name, the simple class name, or the simple name without its type suffix.
```

```task
id: wc-plugin-table
title: List the FileStream plugins
goal: |
  Run `connect-plugin-path.sh list` on the FileStream jar, `/opt/kafka/libs/connect-file-4.4.0.jar`, and save its standard output (only) to `~/lab/file-plugins.tsv`.
setup: |
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/file-plugins.tsv
hints:
  - "`--plugin-location` takes one jar or folder."
  - "`2>` sends the log lines on standard error somewhere else, such as `/dev/null`."
  - "The tool asks for a 2 GB heap by default, more than the lab machine has: put `KAFKA_HEAP_OPTS=-Xmx256m` in front of it, as the lesson does."
checks:
  - name: The table lists both FileStream connectors, loadable
    run: awk -F'\t' 'NR>1 && $5!="" {print $3, $5, $6}' /home/learner/lab/file-plugins.tsv | sort
    expect: |
      FileStreamSink sink true
      FileStreamSource source true
  - name: The summary counts two plugins
    run: grep '^Total plugins' /home/learner/lab/file-plugins.tsv | awk -F'\t' '{print $2}'
    expect: "2"
solution: |
  mkdir -p ~/lab
  KAFKA_HEAP_OPTS=-Xmx256m connect-plugin-path.sh list --plugin-location /opt/kafka/libs/connect-file-4.4.0.jar 2>/dev/null > ~/lab/file-plugins.tsv
```

```task
id: wc-sources
title: Ask a worker what it can run
goal: |
  Start klab's Connect in standalone mode. Then save the class names of the **source** connectors it can run, one per line and sorted, to `~/lab/sources.txt`, from its REST API.
setup: |
  @include shared/connect.sh
  stop_hand_workers
  klab stop >/dev/null 2>&1 || true
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/sources.txt
hints:
  - "`klab connect standalone` waits until the API answers on port 8083."
  - "`curl -s localhost:8083/connector-plugins | jq -r '.[] | select(.type==\"source\") | .class'`"
checks:
  - name: Connect answers on port 8083
    run: curl -s localhost:8083/ | jq -r .version
    expect: "4.4.0"
    within: 30
  - name: sources.txt is the worker's list of source connectors, sorted
    run: curl -s localhost:8083/connector-plugins | jq -r '.[] | select(.type=="source") | .class' | sort | cmp -s - /home/learner/lab/sources.txt && echo same
    expect: same
  - name: It has Kafka's four source connectors
    run: grep '^org\.apache\.kafka\.' /home/learner/lab/sources.txt
    expect: |
      org.apache.kafka.connect.file.FileStreamSourceConnector
      org.apache.kafka.connect.mirror.MirrorCheckpointConnector
      org.apache.kafka.connect.mirror.MirrorHeartbeatConnector
      org.apache.kafka.connect.mirror.MirrorSourceConnector
solution: |
  klab connect standalone
  mkdir -p ~/lab
  curl -s localhost:8083/connector-plugins | jq -r '.[] | select(.type=="source") | .class' | sort > ~/lab/sources.txt
```
