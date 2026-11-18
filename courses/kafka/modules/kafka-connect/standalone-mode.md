---
id: standalone-mode
title: Standalone mode
summary: "A standalone worker is one process, one properties file and a file of offsets. This lesson writes all three by hand: a worker configuration, a FileStreamSource that reads lines of a file into a topic and a FileStreamSink that writes the topic to another file. It runs them, reads the offsets file byte by byte and the sink's consumer group, stops the worker, adds lines while it is down and starts it again to see it resume exactly where it was. Then it shows what standalone mode forgets."
minutes: 40
objectives:
  - Write a standalone worker configuration and say what each line does
  - Write connector configurations as properties and as JSON, and start a worker with them using connect-standalone.sh
  - Run a FileStreamSource and a FileStreamSink, and follow lines from one file through a topic into another
  - Read source offsets from the offsets file and sink offsets from the connect-<name> consumer group
  - Stop and restart the worker and see both connectors resume, and say what the source does with a rewritten file
  - Say what a standalone worker keeps across a restart and what it forgets
sources:
  - title: "Kafka Connect: user guide, running Kafka Connect"
    url: https://kafka.apache.org/44/kafka-connect/user-guide/
  - title: "Kafka Connect configs"
    url: https://kafka.apache.org/44/configuration/kafka-connect-configs/
  - title: "connect-standalone.properties (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/config/connect-standalone.properties
  - title: "connect-standalone.sh (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/bin/connect-standalone.sh
  - title: "FileStreamSourceTask.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/file/src/main/java/org/apache/kafka/connect/file/FileStreamSourceTask.java
  - title: "FileStreamSinkTask.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/file/src/main/java/org/apache/kafka/connect/file/FileStreamSinkTask.java
  - title: "AbstractWorkerSourceTask.java (4.4.0), the final offset commit"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/runtime/src/main/java/org/apache/kafka/connect/runtime/AbstractWorkerSourceTask.java
---

## The worker file

klab writes its worker configuration for you. This lesson writes one by hand, so every line is yours. Start with an empty lab folder and the topic the pipeline uses:

```console runnable
$ mkdir -p ~/lab

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic lines --partitions 1
Created topic lines.
```

The worker configuration:

```sh runnable
cat > ~/lab/worker.properties <<'EOF'
bootstrap.servers=localhost:9092
key.converter=org.apache.kafka.connect.storage.StringConverter
value.converter=org.apache.kafka.connect.storage.StringConverter
offset.storage.file.filename=/home/learner/lab/connect.offsets
offset.flush.interval.ms=5000
listeners=http://localhost:8083
plugin.path=/opt/kafka/libs/connect-file-4.4.0.jar
EOF
```

- **`bootstrap.servers`**: the cluster. It is the only client setting the worker passes to its connectors' producers and consumers without a prefix; anything else for them is written `producer.*` or `consumer.*` here, or `producer.override.*` and `consumer.override.*` in a connector's config.
- **`key.converter`**, **`value.converter`**: `StringConverter`, so a line of the file is stored as exactly those bytes. Kafka's sample file `config/connect-standalone.properties` uses `JsonConverter` instead; the converters lesson compares them.
- **`offset.storage.file.filename`**: "File to store source connector offsets", the one setting specific to standalone mode.
- **`offset.flush.interval.ms`**: how often to "try committing offsets for tasks". The default is 60000 (a minute); 5 seconds makes the file change while you watch, as the sample file sets 10 seconds.
- **`listeners`**: the REST API on localhost only.
- **`plugin.path`**: the FileStream jar.

Absolute paths, because a relative one resolves against whatever folder the shell was in when the worker started: `connect-standalone.sh` does not change directory.

## Two connectors

A connector configuration is a set of keys, here in properties files. The source reads `in.txt` into `lines`:

```sh runnable
cat > ~/lab/lines-in.properties <<'EOF'
name=lines-in
connector.class=FileStreamSource
tasks.max=1
file=/home/learner/lab/in.txt
topic=lines
EOF
```

The sink writes `lines` to `out.txt`:

```sh runnable
cat > ~/lab/lines-out.properties <<'EOF'
name=lines-out
connector.class=FileStreamSink
tasks.max=1
file=/home/learner/lab/out.txt
topics=lines
EOF
```

- **`name`**: unique in the worker; it names the sink's consumer group and keys the source's offsets.
- **`connector.class`**: the alias of the plugin.
- **`tasks.max`**: at most one task. The FileStream source makes one task whatever you ask, since one file cannot be split; its code says "Only one input stream makes sense".
- **`file`**, **`topic`**: the source's own settings. With no `file` it reads standard input.
- **`topics`**: the sink's input, a comma-separated list; `topics.regex` instead takes a pattern. Every sink sets one of the two. Note the plural: a source writes to one `topic`, a sink reads `topics`.

The same connector can be a JSON file, with the body the REST API takes (the next lesson's `POST /connectors`), or with the config object alone; `connect-standalone.sh` reads a `.json` connector file as well as a properties one:

```json
{"name": "lines-in", "config": {"connector.class": "FileStreamSource", "tasks.max": "1", "file": "/home/learner/lab/in.txt", "topic": "lines"}}
```

## Running it

`connect-standalone.sh` takes the worker file, then any number of connector files. `-daemon` runs it in the background, `LOG_DIR` says where its logs go, and `KAFKA_HEAP_OPTS` caps its heap at the size klab uses (the script's default is 2 GB, too much for the lab):

```console runnable
$ printf 'one\ntwo\nthree\n' > ~/lab/in.txt

$ LOG_DIR=$HOME/lab/logs KAFKA_HEAP_OPTS='-Xms192m -Xmx192m' connect-standalone.sh -daemon ~/lab/worker.properties ~/lab/lines-in.properties ~/lab/lines-out.properties

$ w=0; until curl -fs -o /dev/null localhost:8083/connectors || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ curl -s localhost:8083/connectors | jq -c sort
["lines-in","lines-out"]
```

The `until` loop waits for the REST API, which answers once the worker has started, and gives up after 60 tries so a worker that never comes up cannot hang the terminal; `-f` makes `curl` fail on an error status, `-o /dev/null` throws the body away. The two connectors are running. Their records:

```console runnable
$ w=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic lines | cut -d: -f3)" = 3 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t lines -e -q -f '%o %k|%s\n'
0 |one
1 |two
2 |three

$ w=0; until [ "$(wc -l 2>/dev/null < ~/lab/out.txt)" = 3 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ cat ~/lab/out.txt
one
two
three
```

Each line became one record with no key (`%k` prints nothing), its value the line without the newline. The sink wrote each value back with a newline. The file has gone through Kafka and come out the same.

Add lines while it runs:

```console runnable
$ printf 'four\nfive\n' >> ~/lab/in.txt

$ w=0; until [ "$(wc -l 2>/dev/null < ~/lab/out.txt)" = 5 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ tail -n 2 ~/lab/out.txt
four
five
```

The source task polls the file about once a second when it has nothing to read: it is a `tail -f` with offsets.

The worker's log says what it did. Each line carries the connector or task it is about, in brackets:

```console runnable
$ grep -E 'Kafka Connect started|Starting file source connector' ~/lab/logs/connect.log | cut -c 27-
INFO Kafka Connect started (org.apache.kafka.connect.runtime.Connect:77)
INFO [lines-in|worker] Starting file source connector reading from /home/learner/lab/in.txt (org.apache.kafka.connect.file.FileStreamSourceConnector:70)
```

`Kafka Connect started` comes first: the worker starts, then creates the connectors named on its command line. `[lines-in|worker]` is the connector itself running in the worker; a task's lines say `[lines-in|task-0]`. `cut -c 27-` drops the timestamp.

## The offsets

The source's offsets are in the file the worker names. It is a Java-serialized map, mostly binary, but the keys and values inside are JSON text, so `grep -a` can pull them out:

```console runnable
$ w=0; until grep -aq '{"position":24}' ~/lab/connect.offsets 2>/dev/null || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ grep -aoE '\["lines-in",\{[^]]*\]|\{"position":[0-9]+\}' ~/lab/connect.offsets
["lines-in",{"filename":"/home/learner/lab/in.txt"}]
{"position":24}
```

The `until` loop waits for the next flush, at most 5 seconds away, and gives up after 60 tries. `-a` makes `grep` treat the binary file as text, `-o` prints only the matches, and the pattern matches either JSON piece.

- The key, `["lines-in",{"filename":...}]`, is the connector's name and the **source partition**: for this connector, a file name. A database connector would put a table or a server here.
- The value, `{"position":24}`, is the **source offset**: the byte after the last line read. `one\n` is 4, `two\n` 4, `three\n` 6, `four\n` 5 and `five\n` 5: 24 in all. A restart skips exactly that much.

The sink keeps no file. Its position is the consumer group `connect-lines-out`:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group connect-lines-out 2>/dev/null | awk 'NF {print $1, $2, $3, $4, $5, $6}'
GROUP TOPIC PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG
connect-lines-out lines 0 5 5 0
```

Five records consumed, five in the log, no lag. Sinks commit when the worker flushes them, on the same `offset.flush.interval.ms`.

## Stop, add, restart

Stop the worker. A plain `kill` (SIGTERM) is a clean stop: the worker's shutdown hook stops the tasks, and each commits its offsets one last time. The pattern in brackets keeps `pkill` and `pgrep` from matching their own command line, and the `while` loop waits until the process is gone, giving up after 60 tries:

```console runnable
$ pkill -f '[C]onnectStandalone /home/learner/lab/worker.properties'

$ w=0; while pgrep -f '[C]onnectStandalone /home/learner/lab/worker.properties' >/dev/null && [ $w -lt 60 ]; do w=$((w+1)); sleep 1; done

$ grep -E 'Kafka Connect (stopping|stopped)' ~/lab/logs/connect.log | cut -c 27-
INFO Kafka Connect stopping (org.apache.kafka.connect.runtime.Connect:87)
INFO Kafka Connect stopped (org.apache.kafka.connect.runtime.Connect:92)
```

Now add two lines while nothing reads the file, and start the same worker with the same files:

```console runnable
$ printf 'six\nseven\n' >> ~/lab/in.txt

$ LOG_DIR=$HOME/lab/logs KAFKA_HEAP_OPTS='-Xms192m -Xmx192m' connect-standalone.sh -daemon ~/lab/worker.properties ~/lab/lines-in.properties ~/lab/lines-out.properties

$ w=0; until [ "$(wc -l 2>/dev/null < ~/lab/out.txt)" = 7 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t lines -e -q -f '%o %s\n'
0 one
1 two
2 three
3 four
4 five
5 six
6 seven

$ cat ~/lab/out.txt
one
two
three
four
five
six
seven
```

Seven records, seven lines, each once. The source opened `in.txt`, looked up its offset for that file name, skipped that many bytes, and read on from `six`. The sink's consumer group continued at offset 5. Neither repeated anything, because both committed on the way down.

A crash is different: `kill -9` gives no final commit, so after a restart the source repeats what it read since the last flush (up to `offset.flush.interval.ms` of lines), and the sink rewrites what it had not committed. Connect is at-least-once by default. Exactly once for sources needs distributed mode, the last lesson.

## Rewriting the file

The offset is a byte position in a file *name*. The connector assumes the file only grows. If something rewrites it, the source does not notice:

```console runnable
$ printf 'new-1\nnew-2\n' > ~/lab/in.txt

$ printf 'new-3\nnew-4\nnew-5\nnew-6\nnew-7\n' >> ~/lab/in.txt

$ wc -c < ~/lab/in.txt
42

$ w=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic lines | cut -d: -f3)" = 9 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t lines -o 7 -e -q -f '%o %s\n'
7 6
8 new-7
```

After `seven` the position was 34 (24, plus `six\n` and `seven\n`). The task keeps the file open, and the `>` truncated that same file to 12 bytes, which the task, reading from byte 34, saw as "nothing new"; the append made it 42 bytes, and the task read on from byte 34, which is the `6` of `new-6`. So the topic got a broken record, `6`, then `new-7`, and `new-1` to `new-5` were never read. Log rotation, truncation and editors that rewrite files all do this to a FileStream source, one reason it is an example and not a production connector. Real file connectors track inodes and rotation; the next lesson's offsets API moves the position by hand.

## What standalone forgets

Stop the worker and start it with the worker file alone, no connector files:

```console runnable
$ pkill -f '[C]onnectStandalone /home/learner/lab/worker.properties'

$ w=0; while pgrep -f '[C]onnectStandalone /home/learner/lab/worker.properties' >/dev/null && [ $w -lt 60 ]; do w=$((w+1)); sleep 1; done

$ LOG_DIR=$HOME/lab/logs KAFKA_HEAP_OPTS='-Xms192m -Xmx192m' connect-standalone.sh -daemon ~/lab/worker.properties

$ w=0; until curl -fs -o /dev/null localhost:8083/connectors || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ curl -s localhost:8083/connectors
[]
```

No connectors. A standalone worker keeps its connector configurations in memory: they come from the command line at each start, and a connector created through the REST API is gone after a restart. What it keeps on disk is the offsets file, so naming the same connectors again picks up where they were. Distributed mode keeps both, in Kafka.

| | Standalone | Distributed |
| --- | --- | --- |
| Connector configurations | command-line files, or REST (lost at restart) | the config topic, through REST only |
| Source offsets | a local file | the offsets topic |
| Sink offsets | consumer group `connect-<name>` | the same |
| Statuses | in memory | the status topic |
| Workers | one | any number sharing a `group.id` |
| A dead worker | everything stops | its tasks move to the others |
| Exactly-once sources | no | yes, with `exactly.once.source.support` |

Standalone fits one-machine jobs: shipping a server's log files, a laptop, a test. Everything else runs distributed, even with one worker, since a second can join later.

Stop this worker before you go on:

```console runnable
$ pkill -f '[C]onnectStandalone /home/learner/lab/worker.properties'

$ w=0; while pgrep -f '[C]onnectStandalone /home/learner/lab/worker.properties' >/dev/null && [ $w -lt 60 ]; do w=$((w+1)); sleep 1; done
```

```mistakes
- **Starting a standalone worker without KAFKA_HEAP_OPTS on a small machine.** connect-standalone.sh defaults to -Xmx2G.
- **Using relative paths in file, offset.storage.file.filename or plugin.path.** They resolve against wherever the worker started.
- **Writing topic in a sink or topics in a source.** A source writes to one topic, a sink reads topics or topics.regex.
- **Creating connectors in a standalone worker through REST and expecting them after a restart.** Only the offsets file survives; put the connectors on the command line.
- **Stopping a worker with kill -9.** No final offset commit, so the source and the sink repeat work after the restart.
- **Rotating or rewriting a file a FileStream source reads.** It keeps its byte position and reads the new file from the middle.
```

## Practice

```quiz
id: sm-offset-file
question: What does a standalone worker keep in offset.storage.file.filename?
options:
  - Every connector's configuration
  - Sink connectors' consumer offsets
  - text: Source connectors' offsets, keyed by connector name and source partition
    correct: true
  - The worker's status
explain: Sinks use the consumer group connect-<name>; configurations come from the command line.
```

```quiz
id: sm-restart
question: A standalone worker was stopped with SIGTERM, two lines were appended to the source file, and the worker was started again with the same files. What does the topic get?
options:
  - The whole file again
  - text: The two new lines only
    correct: true
  - Nothing until the next flush interval
  - The last line read before the stop, then the two new lines
explain: The clean stop committed the source's position, and the task skips to it when it reopens the file.
```

```quiz
id: sm-crash
question: Why can a worker killed with kill -9 write some records twice after a restart?
options:
  - text: The offsets were last committed up to offset.flush.interval.ms before the crash, so the source re-reads what it read since
    correct: true
  - The producer is not idempotent
  - The offsets file is deleted on a crash
  - kill -9 resets the consumer group
explain: Offsets are committed periodically and at a clean stop; a crash loses the uncommitted ones, so Connect is at-least-once by default.
```

```quiz
id: sm-forget
question: A connector was created through the REST API of a standalone worker. The worker restarts with only its worker file. What happens to the connector?
options:
  - It comes back from the offsets file
  - text: It is gone; standalone keeps connector configurations in memory
    correct: true
  - It comes back paused
  - It comes back from the config topic
explain: Only distributed mode stores configurations, in its config topic.
```

```task
id: sm-pipeline
title: A file-to-file pipeline
goal: |
  Write a standalone worker file `~/lab/w.properties` (bootstrap `localhost:9092`, `StringConverter` for keys and values, offsets in `/home/learner/lab/w.offsets` flushed every 5 seconds, REST on `http://localhost:8083`, the FileStream jar on the plugin path), a source `notes-in` that reads `/home/learner/lab/notes.txt` into the topic `notes`, and a sink `notes-out` that writes `notes` to `/home/learner/lab/notes-copy.txt`. Start the worker with both connectors (192 MB heap, logs in `~/lab/logs`), wait until `notes-copy.txt` has the three lines of `notes.txt`, then stop the worker cleanly.
setup: |
  @include shared/connect.sh
  stop_hand_workers
  klab stop >/dev/null 2>&1 || true
  fresh_topic notes 1
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group connect-notes-out >/dev/null 2>&1 || true
  mkdir -p /home/learner/lab
  rm -rf /home/learner/lab/w.properties /home/learner/lab/w.offsets /home/learner/lab/notes-copy.txt /home/learner/lab/logs
  printf 'buy milk\ncall the bank\nwater the plants\n' > /home/learner/lab/notes.txt
hints:
  - "The worker keys are `bootstrap.servers`, `key.converter`, `value.converter`, `offset.storage.file.filename`, `offset.flush.interval.ms`, `listeners` and `plugin.path`."
  - "The source takes `file` and `topic`; the sink takes `file` and `topics`."
  - "`LOG_DIR=$HOME/lab/logs KAFKA_HEAP_OPTS='-Xms192m -Xmx192m' connect-standalone.sh -daemon ~/lab/w.properties ~/lab/notes-in.properties ~/lab/notes-out.properties`"
  - "Stop it with `pkill -f '[C]onnectStandalone /home/learner/lab/w.properties'` and wait until `pgrep` finds nothing."
checks:
  - name: The topic notes holds the three lines
    run: kcat -b localhost:9092 -C -t notes -e -q -f '%s\n' 2>/dev/null
    expect: |
      buy milk
      call the bank
      water the plants
  - name: notes-copy.txt holds the three lines once
    run: cat /home/learner/lab/notes-copy.txt
    expect: |
      buy milk
      call the bank
      water the plants
  - name: The offsets file records notes-in at the end of notes.txt
    run: grep -aoE '\{"position":[0-9]+\}' /home/learner/lab/w.offsets | tail -n 1
    expect: '{"position":40}'
  - name: The worker is stopped
    run: pgrep -fc '[C]onnectStandalone /home/learner/lab/w.properties' || true
    expect: "0"
    within: 30
solution: |
  mkdir -p ~/lab
  printf '%s\n' bootstrap.servers=localhost:9092 key.converter=org.apache.kafka.connect.storage.StringConverter value.converter=org.apache.kafka.connect.storage.StringConverter offset.storage.file.filename=/home/learner/lab/w.offsets offset.flush.interval.ms=5000 listeners=http://localhost:8083 plugin.path=/opt/kafka/libs/connect-file-4.4.0.jar > ~/lab/w.properties
  printf '%s\n' name=notes-in connector.class=FileStreamSource tasks.max=1 file=/home/learner/lab/notes.txt topic=notes > ~/lab/notes-in.properties
  printf '%s\n' name=notes-out connector.class=FileStreamSink tasks.max=1 file=/home/learner/lab/notes-copy.txt topics=notes > ~/lab/notes-out.properties
  LOG_DIR=$HOME/lab/logs KAFKA_HEAP_OPTS='-Xms192m -Xmx192m' connect-standalone.sh -daemon ~/lab/w.properties ~/lab/notes-in.properties ~/lab/notes-out.properties
  i=0; until [ "$(wc -l 2>/dev/null < ~/lab/notes-copy.txt)" = 3 ] || [ $i -ge 90 ]; do i=$((i+1)); sleep 1; done
  pkill -f '[C]onnectStandalone /home/learner/lab/w.properties'
  i=0; while pgrep -f '[C]onnectStandalone /home/learner/lab/w.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
```

```task
id: sm-resume
title: Resume after a stop
goal: |
  The setup leaves a worker file `~/lab/r.properties` and two connector files, `~/lab/log-in.properties` (reads `/home/learner/lab/app.log` into the topic `app-log`) and `~/lab/log-out.properties` (writes `app-log` to `/home/learner/lab/app-copy.log`). Start the worker with both connectors and wait until `app-copy.log` has the two lines of `app.log`. Stop the worker cleanly, append the lines `GET /cart` and `POST /pay` to `app.log`, start the worker again, wait until the copy has four lines, and stop it cleanly.
setup: |
  @include shared/connect.sh
  stop_hand_workers
  klab stop >/dev/null 2>&1 || true
  fresh_topic app-log 1
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group connect-log-out >/dev/null 2>&1 || true
  mkdir -p /home/learner/lab
  rm -rf /home/learner/lab/r.offsets /home/learner/lab/app-copy.log /home/learner/lab/logs
  printf '%s\n' bootstrap.servers=localhost:9092 key.converter=org.apache.kafka.connect.storage.StringConverter value.converter=org.apache.kafka.connect.storage.StringConverter offset.storage.file.filename=/home/learner/lab/r.offsets offset.flush.interval.ms=5000 listeners=http://localhost:8083 plugin.path=/opt/kafka/libs/connect-file-4.4.0.jar > /home/learner/lab/r.properties
  printf '%s\n' name=log-in connector.class=FileStreamSource tasks.max=1 file=/home/learner/lab/app.log topic=app-log > /home/learner/lab/log-in.properties
  printf '%s\n' name=log-out connector.class=FileStreamSink tasks.max=1 file=/home/learner/lab/app-copy.log topics=app-log > /home/learner/lab/log-out.properties
  printf 'GET /\nGET /shop\n' > /home/learner/lab/app.log
hints:
  - "`LOG_DIR=$HOME/lab/logs KAFKA_HEAP_OPTS='-Xms192m -Xmx192m' connect-standalone.sh -daemon ~/lab/r.properties ~/lab/log-in.properties ~/lab/log-out.properties`"
  - "A clean stop is `pkill -f` (SIGTERM), then wait until `pgrep -f` finds nothing before you append."
checks:
  - name: app-log holds each of the four lines once
    run: kcat -b localhost:9092 -C -t app-log -e -q -f '%s\n' 2>/dev/null
    expect: |
      GET /
      GET /shop
      GET /cart
      POST /pay
  - name: app-copy.log holds each of the four lines once
    run: cat /home/learner/lab/app-copy.log
    expect: |
      GET /
      GET /shop
      GET /cart
      POST /pay
  - name: The sink's group has committed all four records
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group connect-log-out 2>/dev/null | awk '$1=="connect-log-out" {print $4, $5}'
    expect: "4 4"
    within: 30
  - name: The worker is stopped
    run: pgrep -fc '[C]onnectStandalone /home/learner/lab/r.properties' || true
    expect: "0"
    within: 30
solution: |
  LOG_DIR=$HOME/lab/logs KAFKA_HEAP_OPTS='-Xms192m -Xmx192m' connect-standalone.sh -daemon ~/lab/r.properties ~/lab/log-in.properties ~/lab/log-out.properties
  i=0; until [ "$(wc -l 2>/dev/null < ~/lab/app-copy.log)" = 2 ] || [ $i -ge 90 ]; do i=$((i+1)); sleep 1; done
  pkill -f '[C]onnectStandalone /home/learner/lab/r.properties'
  i=0; while pgrep -f '[C]onnectStandalone /home/learner/lab/r.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
  printf 'GET /cart\nPOST /pay\n' >> ~/lab/app.log
  LOG_DIR=$HOME/lab/logs KAFKA_HEAP_OPTS='-Xms192m -Xmx192m' connect-standalone.sh -daemon ~/lab/r.properties ~/lab/log-in.properties ~/lab/log-out.properties
  i=0; until [ "$(wc -l 2>/dev/null < ~/lab/app-copy.log)" = 4 ] || [ $i -ge 90 ]; do i=$((i+1)); sleep 1; done
  pkill -f '[C]onnectStandalone /home/learner/lab/r.properties'
  i=0; while pgrep -f '[C]onnectStandalone /home/learner/lab/r.properties' >/dev/null && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
```
