---
id: the-rest-api
title: The REST API
summary: "Every Connect worker, standalone or distributed, is run through its REST API on port 8083: it is how connectors are created, inspected, changed, paused, stopped, restarted and deleted, and since KIP-875 how their offsets are read, moved and reset. This lesson drives klab's worker with curl through every endpoint a connector has, replays part of a file by moving a source's offset, and starts a sink at a chosen offset before it ever runs."
minutes: 45
objectives:
  - Create connectors with POST /connectors and PUT /connectors/{name}/config, and read the 201, 200, 400, 404 and 409 answers
  - Inspect connectors with GET /connectors (and ?expand), /config, /status, /tasks, /tasks/{id}/status and /topics
  - Validate a configuration with PUT /connector-plugins/{plugin}/config/validate, and change one with PUT and PATCH
  - Pause, resume, stop and restart connectors and tasks, and say how PAUSED and STOPPED differ
  - Read, alter and reset source and sink offsets with GET, PATCH and DELETE /connectors/{name}/offsets, and create a connector STOPPED with initial_state
  - Delete a connector, and say what happens to its offsets; change log levels with /admin/loggers
sources:
  - title: "Kafka Connect: user guide, REST API"
    url: https://kafka.apache.org/44/kafka-connect/user-guide/
  - title: "Kafka Connect: administration"
    url: https://kafka.apache.org/44/kafka-connect/administration/
  - title: "KIP-875: First-class offsets support in Kafka Connect"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-875%3A+First-class+offsets+support+in+Kafka+Connect
  - title: "ConnectorsResource.java (4.4.0), every /connectors endpoint"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/runtime/src/main/java/org/apache/kafka/connect/runtime/rest/resources/ConnectorsResource.java
  - title: "StandaloneHerder.java (4.4.0), the STOPPED check for offsets"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/runtime/src/main/java/org/apache/kafka/connect/runtime/standalone/StandaloneHerder.java
  - title: "Worker.java (4.4.0), altering and resetting offsets"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/runtime/src/main/java/org/apache/kafka/connect/runtime/Worker.java
  - title: "FileStreamSourceConnector.java (4.4.0), alterOffsets"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/file/src/main/java/org/apache/kafka/connect/file/FileStreamSourceConnector.java
resources:
  - title: "Kafka Connect REST API, OpenAPI specification"
    url: https://kafka.apache.org/44/generated/connect_rest.yaml
    kind: reference
    note: The machine-readable list of every endpoint, its parameters and its bodies.
  - title: "KIP-980: Allow creating connectors in a stopped state"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-980%3A+Allow+creating+connectors+in+a+stopped+state
    kind: spec
    note: Why initial_state exists, and the migration it was written for.
---

## Setting up

A topic, a file and klab's standalone worker. klab's worker uses `JsonConverter` for keys and values, so the records will come out wrapped in JSON; the next lesson explains the wrapping.

```console runnable
$ mkdir -p ~/lab

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic lines --partitions 1
Created topic lines.

$ printf 'one\ntwo\nthree\n' > ~/lab/in.txt

$ klab connect standalone
Connect (standalone) up: http://localhost:8083

$ curl -s localhost:8083/connectors
[]
```

The API takes and returns JSON. Bodies go with `--data` and need the header `Content-Type: application/json`; without it the worker answers 415.

## Creating a connector

`POST /connectors` takes a name and a config:

```console runnable
$ curl -s -X POST -H 'Content-Type: application/json' localhost:8083/connectors --data '{"name":"file-in","config":{"connector.class":"FileStreamSource","tasks.max":"1","file":"/home/learner/lab/in.txt","topic":"lines"}}' | jq
{
  "name": "file-in",
  "config": {
    "connector.class": "FileStreamSource",
    "tasks.max": "1",
    "file": "/home/learner/lab/in.txt",
    "topic": "lines",
    "name": "file-in"
  },
  "tasks": [
    {
      "connector": "file-in",
      "task": 0
    }
  ],
  "type": "source"
}
```

The answer is `201 Created`, with the connector's info: the config (with `name` added), the tasks it has so far, and its `type`. Task 0 is already there because a standalone worker generates the task configs before it answers; a distributed worker answers before its tasks exist, so there the list is often still empty. Every value is a string, `"1"` and not `1`: a connector config is a map of strings. The body may also carry `"initial_state"`, which comes up below.

The same name again is refused, and the status code says why. `-o /dev/null -w '%{http_code}\n'` prints only the code; drop them to see the body:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X POST -H 'Content-Type: application/json' localhost:8083/connectors --data '{"name":"file-in","config":{"connector.class":"FileStreamSource","topic":"lines"}}'
409

$ curl -s -X POST -H 'Content-Type: application/json' localhost:8083/connectors --data '{"name":"file-in","config":{"connector.class":"FileStreamSource","topic":"lines"}}'
{"error_code":409,"message":"Connector file-in already exists"}

$ curl -s localhost:8083/connectors/nope
{"error_code":404,"message":"Connector nope not found"}
```

Errors always have that shape, `error_code` and `message`. 404 for a name that does not exist, 409 for a conflict (an existing name, or a request during a rebalance in distributed mode), 400 for a request that is wrong, 500 when the worker failed.

`PUT /connectors/{name}/config` is the other way to create one: the body is the config alone, and it creates the connector if it does not exist (201) or replaces its config if it does (200). Because it does both, it is the idempotent choice for scripts and deploy tools. A sink, writing the topic to a file (the `until` loop waits for its three lines and gives up after 60 tries):

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/file-out/config --data '{"connector.class":"FileStreamSink","tasks.max":"1","file":"/home/learner/lab/out.txt","topics":"lines"}'
201

$ w=0; until [ "$(wc -l 2>/dev/null < ~/lab/out.txt)" = 3 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ cat ~/lab/out.txt
one
two
three

$ kcat -b localhost:9092 -C -t lines -e -q
{"schema":{"type":"string","optional":false},"payload":"one"}
{"schema":{"type":"string","optional":false},"payload":"two"}
{"schema":{"type":"string","optional":false},"payload":"three"}
```

In the topic each line is a JSON envelope, a schema and a payload, because klab's worker uses `JsonConverter` with schemas on. The sink's converter unwrapped it again, so `out.txt` is the plain lines.

## Looking at connectors

```console runnable
$ curl -s localhost:8083/connectors | jq -c sort
["file-in","file-out"]

$ curl -s 'localhost:8083/connectors?expand=status' | jq -c 'to_entries[] | {name: .key, state: .value.status.connector.state, type: .value.status.type}'
{"name":"file-out","state":"RUNNING","type":"sink"}
{"name":"file-in","state":"RUNNING","type":"source"}
```

`GET /connectors` is the list of names. `?expand=status` and `?expand=info` (both can be given) turn it into a map from name to status and info, one request for a dashboard instead of one per connector. A map has no fixed order, which is why `file-out` came first here.

The status of one connector:

```console runnable
$ curl -s localhost:8083/connectors/file-in/status | jq
{
  "name": "file-in",
  "connector": {
    "state": "RUNNING",
    "worker_id": "localhost:8083",
    "version": "4.4.0"
  },
  "tasks": [
    {
      "id": 0,
      "state": "RUNNING",
      "worker_id": "localhost:8083",
      "version": "4.4.0"
    }
  ],
  "type": "source"
}
```

- **`connector.state`**: the connector object's state. One of `UNASSIGNED` (not on a worker yet), `RUNNING`, `PAUSED`, `STOPPED`, `FAILED` and `RESTARTING`.
- **`worker_id`**: the worker it runs on, as `host:port` of its REST API. In a cluster, the connector and each task can be on different workers.
- **`version`**: the plugin version running.
- **`tasks`**: each task's id, state and worker. A `FAILED` one also has a **`trace`**: the Java stack trace of what killed it, the first thing to read when something breaks.

The two can differ. The administration guide: "States will also diverge when tasks fail since Connect does not automatically restart failed tasks." A connector `RUNNING` with a task `FAILED` is copying nothing. Monitor tasks, not only connectors.

The rest of a connector's read-only endpoints:

```console runnable
$ curl -s localhost:8083/connectors/file-in | jq -c '{name, type, tasks}'
{"name":"file-in","type":"source","tasks":[{"connector":"file-in","task":0}]}

$ curl -s localhost:8083/connectors/file-in/config | jq -c
{"connector.class":"FileStreamSource","tasks.max":"1","file":"/home/learner/lab/in.txt","topic":"lines","name":"file-in"}

$ curl -s localhost:8083/connectors/file-in/tasks | jq -c '.[] | {id, class: .config["task.class"]}'
{"id":{"connector":"file-in","task":0},"class":"org.apache.kafka.connect.file.FileStreamSourceTask"}

$ curl -s localhost:8083/connectors/file-in/tasks/0/status | jq -c
{"id":0,"state":"RUNNING","worker_id":"localhost:8083","version":"4.4.0"}

$ curl -s localhost:8083/connectors/file-in/topics | jq -c
{"file-in":{"topics":["lines"]}}
```

- **`GET /connectors/{name}`**: the info the create returned, now with its task ids.
- **`/config`**: the configuration as stored.
- **`/tasks`**: each task's id and the configuration the connector generated for it, which includes `task.class`. This is where a connector's split of the work shows: a JDBC source with three tables and `tasks.max=3` gives three task configs with one table each.
- **`/tasks/{id}/status`**: one task's status.
- **`/topics`**: the topics the connector has used since it was created (or since `PUT /connectors/{name}/topics/reset` emptied the set). Useful for a source that picks its topics at run time, such as one topic per table. `topic.tracking.enable=false` on the worker turns tracking off.

## Validating and changing a config

Before creating a connector, a worker can check its config against the plugin's definition. The body must include `connector.class`:

```console runnable
$ curl -s -X PUT -H 'Content-Type: application/json' localhost:8083/connector-plugins/FileStreamSource/config/validate --data '{"connector.class":"FileStreamSource","name":"check","file":"/home/learner/lab/in.txt"}' | jq -c '.error_count, (.configs[] | select(.value.errors != []) | .value | {name, errors})'
1
{"name":"topic","errors":["Missing required configuration \"topic\" which has no default value."]}
```

`error_count` is the number of settings in error, and `configs` holds one entry per setting with its definition and its `value`, whose `errors` lists what is wrong. Deploy pipelines run this before a `PUT`, so a typo fails the pipeline and not the connector.

To change a running connector, `PUT /connectors/{name}/config` replaces the whole config: keys you leave out are gone. The worker validates the new config first, so a body that lacks `connector.class` or a required key is refused with 400 and changes nothing. `PATCH` merges instead: keys in the body are set, and a key set to `null` is removed:

```console runnable
$ curl -s -X PATCH -H 'Content-Type: application/json' localhost:8083/connectors/file-in/config --data '{"batch.size":"100"}' | jq -c .config
{"connector.class":"FileStreamSource","name":"file-in","topic":"lines","file":"/home/learner/lab/in.txt","tasks.max":"1","batch.size":"100"}

$ curl -s -X PATCH -H 'Content-Type: application/json' localhost:8083/connectors/file-in/config --data '{"batch.size":null}' | jq -c .config
{"connector.class":"FileStreamSource","name":"file-in","topic":"lines","file":"/home/learner/lab/in.txt","tasks.max":"1"}
```

The worker stores the merged config as a new map, so the keys come back in another order; the order means nothing. A new config restarts the connector and its tasks with it. In a cluster it also triggers a rebalance, since the tasks may change.

## Pause, resume, restart

**Pause** stops the work and keeps everything allocated: "While a source connector is paused, Connect will stop polling it for additional records. While a sink connector is paused, Connect will stop pushing new messages to it." And: "The pause state is persistent", in distributed mode even across a restart of the cluster.

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT localhost:8083/connectors/file-in/pause
202

$ w=0; until curl -s localhost:8083/connectors/file-in/status | jq -e '.tasks[0].state == "PAUSED"' >/dev/null || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ curl -s localhost:8083/connectors/file-in/status | jq -r '.connector.state, .tasks[].state'
PAUSED
PAUSED

$ printf 'four\n' >> ~/lab/in.txt

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic lines
lines:0:3
```

`202 Accepted`: the request is taken, and the tasks get there when they finish what they were doing, hence the loop, which gives up after 60 tries. `jq -e` sets its exit status from the result, so `until` can test it. The new line waits in the file; the topic stays at 3.

**Resume** picks up where it stopped:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT localhost:8083/connectors/file-in/resume
202

$ w=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic lines | cut -d: -f3)" = 4 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ tail -n 1 ~/lab/out.txt
four
```

**Restart** stops and starts the connector instance, its tasks, or both. That is the cure for a `FAILED` task, since Connect never restarts one on its own:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X POST localhost:8083/connectors/file-in/restart
204

$ curl -s -X POST 'localhost:8083/connectors/file-in/restart?includeTasks=true&onlyFailed=false' | jq -c '[.connector.state, .tasks[].state]'
["RESTARTING","RESTARTING"]

$ curl -s -o /dev/null -w '%{http_code}\n' -X POST localhost:8083/connectors/file-in/tasks/0/restart
204
```

- With no parameters, the restart is the old one: the connector object only, not its tasks, answered with `204 No Content`.
- **`includeTasks=true`** restarts the tasks as well; **`onlyFailed=true`** restarts only the instances that are `FAILED`. With either, the answer is `202` and the status as the restart begins, with `RESTARTING` for each instance being restarted. `?includeTasks=true&onlyFailed=true` is the one to run after an incident: everything broken, nothing healthy.
- **`POST /connectors/{name}/tasks/{id}/restart`** restarts one task.

In distributed mode a restart during a rebalance is refused with 409; retry when it settles.

## Stop and the offsets

**Stop** (since 3.5) goes further than pause: in the user guide's words it will "stop the connector and shut down its tasks, deallocating any resources claimed by its tasks". The connector's config stays, its state is `STOPPED`, and it has no tasks:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT localhost:8083/connectors/file-in/stop
204

$ curl -s localhost:8083/connectors/file-in/status | jq -c '{state: .connector.state, tasks}'
{"state":"STOPPED","tasks":[]}
```

`PAUSED` is for a short break (the remote system is down for maintenance): the tasks stay, and resume is instant. `STOPPED` is for longer, and it is the state the offsets endpoints require. `resume` starts a stopped connector too.

KIP-875 (3.5 and 3.6) made source and sink offsets something you can read and change through the API, instead of writing to internal topics or consumer groups by hand. The offsets of the stopped source:

```console runnable
$ curl -s localhost:8083/connectors/file-in/offsets | jq -c
{"offsets":[{"partition":{"filename":"/home/learner/lab/in.txt"},"offset":{"position":19}}]}
```

`GET /connectors/{name}/offsets` works in any state. For a source, each entry is a source partition and its offset, in the connector's own terms: the FileStream source's partition is `{"filename": ...}` and its offset `{"position": N}`, here 19 (`one\n` 4, `two\n` 4, `three\n` 6, `four\n` 5). The stop committed it, so it is exact.

To replay from `three`, at position 8, **`PATCH`** the offset. It works only on a stopped connector. Try it on the running sink first:

```console runnable
$ curl -s -X PATCH -H 'Content-Type: application/json' localhost:8083/connectors/file-out/offsets --data '{"offsets":[{"partition":{"kafka_topic":"lines","kafka_partition":0},"offset":{"kafka_offset":0}}]}' | jq -c
{"error_code":400,"message":"Connectors must be in the STOPPED state before their offsets can be modified. This can be done for the specified connector by issuing a 'PUT' request to the '/connectors/file-out/stop' endpoint"}
```

Refused with 400, and the message says what to do. On the stopped source it works:

```console runnable
$ curl -s -X PATCH -H 'Content-Type: application/json' localhost:8083/connectors/file-in/offsets --data '{"offsets":[{"partition":{"filename":"/home/learner/lab/in.txt"},"offset":{"position":8}}]}' | jq -c
{"message":"The offsets for this connector have been altered successfully"}

$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT localhost:8083/connectors/file-in/resume
202

$ w=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic lines | cut -d: -f3)" = 6 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t lines -o 4 -e -q -f '%o %s\n'
4 {"schema":{"type":"string","optional":false},"payload":"three"}
5 {"schema":{"type":"string","optional":false},"payload":"four"}
```

The task reopened the file, skipped 8 bytes and read `three` and `four` again: offsets 4 and 5 are a replay of 2 and 3. The connector checked the new offset before accepting it: the FileStream source's `alterOffsets` refuses a partition without `filename`, an offset without `position`, or a negative one, and a connector that cannot check returns the longer message "The Connect framework-managed offsets for this connector have been altered successfully. However, if this connector manages offsets externally, they will need to be manually altered in the system that the connector uses." `PATCH` only adds or changes the partitions in the body; an `"offset": null` removes one.

**`DELETE`** resets all of them, again only when stopped:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT localhost:8083/connectors/file-in/stop
204

$ curl -s -X DELETE localhost:8083/connectors/file-in/offsets | jq -c
{"message":"The offsets for this connector have been reset successfully"}

$ curl -s localhost:8083/connectors/file-in/offsets | jq -c
{"offsets":[]}

$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT localhost:8083/connectors/file-in/resume
202

$ w=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic lines | cut -d: -f3)" = 10 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
```

No offset means the beginning: the whole file again, records 6 to 9.

### Sink offsets

A sink's offsets are its consumer group's, in a format common to all sinks:

```console runnable
$ w=0; until [ "$(wc -l 2>/dev/null < ~/lab/out.txt)" = 10 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT localhost:8083/connectors/file-out/stop
204

$ curl -s localhost:8083/connectors/file-out/offsets | jq -c
{"offsets":[{"partition":{"kafka_partition":0,"kafka_topic":"lines"},"offset":{"kafka_offset":10}}]}

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list | grep '^connect-'
connect-file-out
```

`kafka_topic`, `kafka_partition` and `kafka_offset`: the next offset to read in each partition. Altering them moves the group's committed offsets; resetting them, KIP-875 says, is "satisfied by deleting the consumer group for that sink connector", which fails while the group has members, one more reason it needs a stopped connector.

### Starting a sink at an offset

A new connector can start stopped, with `"initial_state": "STOPPED"` (KIP-980, Kafka 3.7; the other values are `PAUSED` and `RUNNING`, the default). That allows setting its offsets before it reads anything: here, a sink that should write only the last two records of `lines`, offsets 8 and 9:

```console runnable
$ curl -s -X POST -H 'Content-Type: application/json' localhost:8083/connectors --data '{"name":"late-out","config":{"connector.class":"FileStreamSink","file":"/home/learner/lab/late.txt","topics":"lines"},"initial_state":"STOPPED"}' | jq -c '{name, tasks}'
{"name":"late-out","tasks":[]}

$ curl -s -X PATCH -H 'Content-Type: application/json' localhost:8083/connectors/late-out/offsets --data '{"offsets":[{"partition":{"kafka_topic":"lines","kafka_partition":0},"offset":{"kafka_offset":8}}]}' | jq -r .message
The offsets for this connector have been altered successfully

$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT localhost:8083/connectors/late-out/resume
202

$ w=0; until [ -s ~/lab/late.txt ] && [ "$(wc -l 2>/dev/null < ~/lab/late.txt)" = 2 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ cat ~/lab/late.txt
three
four
```

It never wrote `one` or `two`. The same trick migrates a sink from another system: create it stopped, set the offsets where the old one left off, resume.

## Deleting

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X DELETE localhost:8083/connectors/late-out
204

$ curl -s localhost:8083/connectors | jq -c sort
["file-in","file-out"]
```

`DELETE /connectors/{name}` stops the connector and its tasks and deletes its config. It does **not** delete its offsets: a source's offsets stay in the offsets store and a sink's consumer group stays, so a new connector with the same name resumes where the old one was. To start clean, stop it, `DELETE /connectors/{name}/offsets`, then delete it.

## Log levels

The worker's log levels can change while it runs, under `/admin/loggers`:

```console runnable
$ curl -s -X PUT -H 'Content-Type: application/json' localhost:8083/admin/loggers/org.apache.kafka.connect.file --data '{"level":"DEBUG"}' | jq -c
["org.apache.kafka.connect.file","org.apache.kafka.connect.file.FileStreamSinkConnector","org.apache.kafka.connect.file.FileStreamSinkTask","org.apache.kafka.connect.file.FileStreamSourceConnector","org.apache.kafka.connect.file.FileStreamSourceTask"]

$ curl -s localhost:8083/admin/loggers/org.apache.kafka.connect.file | jq -c
{"level":"DEBUG","last_modified":1794730039396}
```

`GET /admin/loggers` lists the loggers set explicitly, and `PUT` with a level sets one and its children (KIP-495), answering with the loggers it changed: the package and its four classes here. `last_modified` is when the API last set it, in milliseconds since 1970, and `null` for a logger not changed since the worker started. It came with KIP-976 (3.7), which also added `?scope=cluster`: on a distributed worker that sets the level on every worker through a record in the config topic, and answers 204 with no body. Either way the change lasts until the worker restarts. `admin.listeners` can move these endpoints to another port, so that the admin part can be firewalled separately; by default they are on the regular listener.

That is all of a connector's endpoints:

| Endpoint | Does |
| --- | --- |
| `GET /`, `GET /health` | worker version, cluster id; readiness |
| `GET /connector-plugins[?connectorsOnly=false]` | plugins on this worker |
| `GET /connector-plugins/{plugin}/config` | a plugin's settings |
| `PUT /connector-plugins/{plugin}/config/validate` | check a config |
| `GET /connectors[?expand=status&expand=info]` | list |
| `POST /connectors` | create (name, config, initial_state) |
| `GET /connectors/{name}`, `/config`, `/status`, `/tasks`, `/tasks/{id}/status`, `/topics` | inspect |
| `PUT /connectors/{name}/config` | create or replace the config |
| `PATCH /connectors/{name}/config` | merge into the config, null removes |
| `PUT /connectors/{name}/pause`, `/resume`, `/stop` | change the target state |
| `POST /connectors/{name}/restart[?includeTasks&onlyFailed]` | restart instances |
| `POST /connectors/{name}/tasks/{id}/restart` | restart one task |
| `PUT /connectors/{name}/topics/reset` | forget the active topics |
| `GET`, `PATCH`, `DELETE /connectors/{name}/offsets` | read, alter, reset offsets (the last two when stopped) |
| `DELETE /connectors/{name}` | delete the connector, not its offsets |
| `GET`, `PUT /admin/loggers[/{name}]` | log levels |

Stop klab's worker:

```console runnable
$ klab stop
stopped
```

```mistakes
- **Leaving out Content-Type: application/json.** The worker answers 415 Unsupported Media Type.
- **Using PUT /config to change one setting.** PUT replaces the whole config: every key you left out is removed, and a body without connector.class is refused with 400. Use PATCH.
- **Watching only the connector's state.** A RUNNING connector can have FAILED tasks; Connect does not restart them. Alert on task states and read the trace.
- **Altering offsets on a running or paused connector.** They must be STOPPED: PUT /stop first, resume after.
- **Deleting a connector to start it over.** Its offsets survive and a new connector with the same name resumes. Reset the offsets first.
- **Restarting with a bare POST /restart after a task failed.** That restarts only the connector object; add includeTasks=true&onlyFailed=true.
```

## Practice

```quiz
id: ra-put-post
question: Why do deploy scripts usually create connectors with PUT /connectors/{name}/config rather than POST /connectors?
options:
  - POST cannot set tasks.max
  - text: PUT creates the connector if it is missing and replaces its config if it exists, so the same call works every time
    correct: true
  - POST works only in standalone mode
  - PUT validates the config and POST does not
explain: POST with an existing name answers 409; PUT is an upsert, answering 201 or 200.
```

```quiz
id: ra-patch
question: A FileStreamSource connector's config sets connector.class, tasks.max, file, topic and batch.size=100. You send PUT /connectors/c/config with connector.class, tasks.max, file and topic only. What is batch.size afterwards?
options:
  - Still 100, because PUT keeps the keys it is not given
  - text: Gone, so the connector reads with the default of 2000
    correct: true
  - The PUT is refused because batch.size is missing
  - null, until a PATCH sets it again
explain: PUT replaces the whole config, so every key left out is removed; batch.size is optional, so the config is still valid. PATCH /config merges, and a null value removes a key.
```

```quiz
id: ra-pause-stop
question: How does a STOPPED connector differ from a PAUSED one?
options:
  - text: A stopped connector has no tasks and has released their resources; a paused one keeps its tasks idle
    correct: true
  - A paused connector loses its offsets
  - A stopped connector's config is deleted
  - There is no difference since 4.0
explain: Pause is quick to resume; stop is cheaper while idle, and it is the state the offsets endpoints require.
```

```quiz
id: ra-offsets-state
question: PATCH /connectors/c/offsets answers 400. What is the likely reason?
options:
  - The connector is a sink
  - text: The connector is not in the STOPPED state
    correct: true
  - Offsets can only be reset, not altered
  - The worker is in standalone mode
explain: Altering and resetting offsets need a stopped connector; the message says to PUT /connectors/c/stop.
```

```quiz
id: ra-delete
question: A source connector is deleted and created again with the same name and config. Where does it start reading?
options:
  - From the beginning, since its offsets were deleted
  - text: Where the old one stopped, since DELETE /connectors/{name} keeps the offsets
    correct: true
  - From the end of the source
  - It fails because the name is still reserved
explain: To start clean, stop it and DELETE /connectors/{name}/offsets before deleting it.
```

```quiz
id: ra-restart
question: After an incident, two tasks of a connector are FAILED and three are RUNNING. Which call restarts only the failed ones?
options:
  - POST /connectors/c/restart
  - text: POST /connectors/c/restart?includeTasks=true&onlyFailed=true
    correct: true
  - PUT /connectors/c/resume
  - DELETE /connectors/c/offsets
explain: A bare restart restarts only the connector object; resume does not restart failed tasks.
```

```command
id: ra-status-cmd
question: With curl, print the status of the connector orders-in on the worker at localhost:8083.
accept:
  - curl localhost:8083/connectors/orders-in/status
  - curl -s localhost:8083/connectors/orders-in/status
  - curl http://localhost:8083/connectors/orders-in/status
  - curl -s http://localhost:8083/connectors/orders-in/status
pattern: '^curl( -s)? (http://)?localhost:8083/connectors/orders-in/status$'
placeholder: curl …
```

```task
id: ra-create
title: Build a pipeline through the API
goal: |
  klab's standalone worker is running, and `/home/learner/lab/orders.txt` holds three orders. Through the REST API only: create a source connector `orders-in` with `POST /connectors` that reads `orders.txt` into the topic `orders`, and a sink connector `orders-out` with `PUT /connectors/orders-out/config` that writes `orders` to `/home/learner/lab/orders-copy.txt`. Both must be running.
setup: |
  @include shared/connect.sh
  fresh_connect standalone
  fresh_topic orders 1
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group connect-orders-out >/dev/null 2>&1 || true
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/orders-copy.txt
  printf 'o-1 apple\no-2 pear\no-3 plum\n' > /home/learner/lab/orders.txt
hints:
  - "Every body needs `-H 'Content-Type: application/json'`."
  - "POST takes `{\"name\":...,\"config\":{...}}`; PUT /config takes the config object alone."
  - "The source sets `file` and `topic`, the sink `file` and `topics`."
checks:
  - name: Both connectors exist
    run: curl -s localhost:8083/connectors | jq -r '.[]' | sort
    expect: |
      orders-in
      orders-out
  - name: orders-in and its task are running
    run: curl -s localhost:8083/connectors/orders-in/status | jq -r '.type, .connector.state, .tasks[].state'
    expect: |
      source
      RUNNING
      RUNNING
    within: 30
  - name: orders-out and its task are running
    run: curl -s localhost:8083/connectors/orders-out/status | jq -r '.type, .connector.state, .tasks[].state'
    expect: |
      sink
      RUNNING
      RUNNING
    within: 30
  - name: orders-copy.txt holds the three orders
    run: cat /home/learner/lab/orders-copy.txt
    expect: |
      o-1 apple
      o-2 pear
      o-3 plum
    within: 60
solution: |
  curl -s -X POST -H 'Content-Type: application/json' localhost:8083/connectors --data '{"name":"orders-in","config":{"connector.class":"FileStreamSource","tasks.max":"1","file":"/home/learner/lab/orders.txt","topic":"orders"}}'
  curl -s -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/orders-out/config --data '{"connector.class":"FileStreamSink","tasks.max":"1","file":"/home/learner/lab/orders-copy.txt","topics":"orders"}'
```

```task
id: ra-rewind
title: Replay the end of a file
goal: |
  The source connector `events-in` has read the four lines of `/home/learner/lab/events.txt` (`e1` to `e4`, three characters each with the newline) into the topic `events`. Make it read `e3` and `e4` once more, by moving its offset through the API, and leave it running.
setup: |
  @include shared/connect.sh
  fresh_connect standalone
  fresh_topic events 1
  mkdir -p /home/learner/lab
  printf 'e1\ne2\ne3\ne4\n' > /home/learner/lab/events.txt
  curl -s -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/events-in/config --data '{"connector.class":"FileStreamSource","tasks.max":"1","file":"/home/learner/lab/events.txt","topic":"events"}' >/dev/null
  wait_running events-in
  wait_end_offset events 4
hints:
  - "Offsets can be changed only on a connector in the STOPPED state: `PUT /connectors/events-in/stop`."
  - "`GET /connectors/events-in/offsets` shows the shape to send back with `PATCH`."
  - "`e3` starts at position 6."
checks:
  - name: events holds six records, the last two a replay of e3 and e4
    run: kcat -b localhost:9092 -C -t events -e -q -f '%s\n' 2>/dev/null | jq -r .payload
    expect: |
      e1
      e2
      e3
      e4
      e3
      e4
    within: 60
  - name: events-in and its task are running again
    run: curl -s localhost:8083/connectors/events-in/status | jq -r '.connector.state, .tasks[].state'
    expect: |
      RUNNING
      RUNNING
    within: 30
solution: |
  curl -s -X PUT localhost:8083/connectors/events-in/stop
  curl -s -X PATCH -H 'Content-Type: application/json' localhost:8083/connectors/events-in/offsets --data '{"offsets":[{"partition":{"filename":"/home/learner/lab/events.txt"},"offset":{"position":6}}]}'
  curl -s -X PUT localhost:8083/connectors/events-in/resume
```
