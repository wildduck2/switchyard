---
id: starting-and-stopping
title: Starting and stopping a node
summary: "kafka-server-start.sh runs a node in the foreground or, with -daemon, in the background; KAFKA_HEAP_OPTS sizes its Java heap and LOG_DIR says where its logs go. Start node 7 with a 192 MB heap, wait for the Kafka Server started line, read the files in its log directory, and stop it, and only it, with kafka-server-stop.sh --node-id."
minutes: 35
objectives:
  - Start a node with `kafka-server-start.sh`, in the foreground and with `-daemon`
  - Size its heap with `KAFKA_HEAP_OPTS`, and say why the lab uses 256 MB where the script defaults to 1 GB
  - Point its logs somewhere with `LOG_DIR`, and read `server.log`, `controller.log`, `kafkaServer.out` and the GC log
  - Wait for the `Kafka Server started` line instead of guessing
  - Stop one node with `kafka-server-stop.sh --node-id`, and know that without it every node on the machine stops
sources:
  - title: "Apache Kafka quickstart"
    url: https://kafka.apache.org/44/getting-started/quickstart/
  - title: "Java version: JVM settings"
    url: https://kafka.apache.org/44/operations/java-version/
  - title: "bin/kafka-server-start.sh in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/bin/kafka-server-start.sh
  - title: "bin/kafka-server-stop.sh in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/bin/kafka-server-stop.sh
  - title: "bin/kafka-run-class.sh in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/bin/kafka-run-class.sh
  - title: "config/log4j2.yaml in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/config/log4j2.yaml
  - title: "Basic Kafka operations: graceful shutdown"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
---

## What kafka-server-start.sh does

The quickstart starts a node with one command, `bin/kafka-server-start.sh config/server.properties`, which runs in the foreground until you press Ctrl-C. The script is short ([kafka-server-start.sh](https://github.com/apache/kafka/blob/4.4/bin/kafka-server-start.sh)):

```sh
if [ -z "$KAFKA_LOG4J_OPTS" ]; then
    export KAFKA_LOG4J_OPTS="-Dlog4j2.configurationFile=$base_dir/../config/log4j2.yaml"
fi
if [ "x$KAFKA_HEAP_OPTS" = "x" ]; then
    export KAFKA_HEAP_OPTS="-Xmx1G -Xms1G"
fi
EXTRA_ARGS=${EXTRA_ARGS-'-name kafkaServer -loggc'}
...
exec $base_dir/kafka-run-class.sh $EXTRA_ARGS kafka.Kafka "$@"
```

It sets three things, each only if you have not set it already, and hands over to `kafka-run-class.sh`, which builds the `java` command line every Kafka tool uses:

- **The logging config**: `config/log4j2.yaml` next to the script, which writes `server.log` and the other files below.
- **The heap**: `-Xmx1G -Xms1G`, a 1 GB Java heap, fixed in size because the minimum `-Xms` equals the maximum `-Xmx`.
- **`-name kafkaServer -loggc`**: name the process `kafkaServer`, which names its console file `kafkaServer.out`, and write a garbage-collection log, `kafkaServer-gc.log`.

Then it runs the main class `kafka.Kafka` with your arguments: the config file, optionally preceded by `-daemon` and followed by any number of `--override property=value`, which sets a property without editing the file.

## The heap: KAFKA_HEAP_OPTS

The Java heap is the memory Java objects live in. Kafka keeps the heap small on purpose: it stores messages in files and relies on the operating system's **page cache**, the RAM Linux uses to cache file contents, so recent messages are read from memory without being in the heap at all. The docs' example for a production broker is `-Xmx6g -Xms6g` on a machine with far more RAM, leaving the rest to the page cache ([java-version](https://kafka.apache.org/44/operations/java-version/)).

The lab is the other extreme. The whole sandbox has about 2 GB, shared by every node and tool. Measured on this node, one combined node with a 256 MB heap uses about 425 MiB of memory in all: the heap plus Java's own code, threads and buffers. That is why the lab's node runs with 256 MB, and why your second node gets 192 MB, so that two nodes fit side by side. A node with a few small topics runs fine on that much with Java's default garbage collector, G1. A heap too small for the work a node is given makes Java fail with `java.lang.OutOfMemoryError: Java heap space`; how small is too small depends on the load and the collector, so size a real broker by watching its heap, not by a rule of thumb.

```console runnable
$ ps -o rss=,args= -C java | grep -o -e '^ *[0-9]*' -e '-Xm[sx][0-9]*[mMgG]'
434524
-Xmx256m
-Xms256m
```

`ps -o rss=` prints a process's resident memory in KiB, here 434524 KiB, about 425 MiB (yours differs a little), and `-C java` selects the processes whose command name is `java`; there is one, the lab's node. The `grep -o` picks the heap flags out of its command line: `-Xmx256m -Xms256m`, which the lab's start script set. Setting `KAFKA_HEAP_OPTS` in front of the command, as you will below, sets it for that one command only.

## Logs: LOG_DIR

`kafka-run-class.sh` writes everything under one directory, `$LOG_DIR`, which defaults to `logs/` inside the Kafka folder, here `/opt/kafka/logs`, and creates it if needed ([kafka-run-class.sh](https://github.com/apache/kafka/blob/4.4/bin/kafka-run-class.sh)). That folder belongs to root, so the learner could not write there, and two nodes writing into one log directory would mix their logs, so a second node needs its own. Set `LOG_DIR` in front of the command, like the heap. The lab's node uses `/var/log/kafka`; yours will use `~/lab/n7/logs`.

Log4j writes these files there ([log4j2.yaml](https://github.com/apache/kafka/blob/4.4/config/log4j2.yaml)), each rolled over to a dated copy every hour:

| File | What goes in it |
| --- | --- |
| `server.log` | everything at INFO and above that has no file of its own: the main log |
| `controller.log` | the controller's work (`org.apache.kafka.controller`) |
| `state-change.log` | changes of partition leaders and replicas |
| `kafka-request.log` | request logging, WARN and above only by default |
| `log-cleaner.log` | log compaction |
| `kafka-authorizer.log` | access-control decisions |
| `kafkaServer.out` | the process's stdout and stderr in `-daemon` mode: the same as `server.log`, plus anything that fails before logging starts |
| `kafkaServer-gc.log` | Java's garbage-collection log, kept as up to 10 files of 100 MB |

## Starting node 7

The sandbox empties `~/lab` when a lesson starts, so first build node 7 again as the last lesson did: its config, and a format with a new cluster ID.

```sh runnable
mkdir -p ~/lab/n7
cat > ~/lab/n7/server.properties <<'EOF'
process.roles=broker,controller
node.id=7
listeners=PLAINTEXT://localhost:9492,CONTROLLER://localhost:9493
advertised.listeners=PLAINTEXT://localhost:9492,CONTROLLER://localhost:9493
listener.security.protocol.map=PLAINTEXT:PLAINTEXT,CONTROLLER:PLAINTEXT
controller.listener.names=CONTROLLER
inter.broker.listener.name=PLAINTEXT
controller.quorum.bootstrap.servers=localhost:9493
log.dirs=/home/learner/lab/n7/data
offsets.topic.replication.factor=1
transaction.state.log.replication.factor=1
transaction.state.log.min.isr=1
share.coordinator.state.topic.replication.factor=1
share.coordinator.state.topic.min.isr=1
EOF
kafka-storage.sh format --standalone -t "$(kafka-storage.sh random-uuid)" -c ~/lab/n7/server.properties
```

Now start it in the background:

```console runnable
$ KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" LOG_DIR=$HOME/lab/n7/logs kafka-server-start.sh -daemon $HOME/lab/n7/server.properties

$ timeout 90 sh -c 'until grep -q "Kafka Server started" $HOME/lab/n7/logs/server.log 2>/dev/null; do sleep 1; done' && echo ready
ready
```

**`-daemon`** makes `kafka-run-class.sh` run Java under `nohup` in the background, with its output in `kafkaServer.out`, and return at once. The node is not ready when the command returns: it still has to open its logs, elect itself controller and register as a broker. The second command waits for it properly: `until ...; do sleep 1; done` checks the log every second for the line every node writes when it is up, and `timeout 90` gives up after 90 seconds instead of waiting forever. Never wait a fixed time; a slow machine takes longer than you guessed.

```console runnable
$ grep -E 'Kafka Server started|Transition from' $HOME/lab/n7/logs/server.log | cut -c1-160
[2026-11-14 15:06:46,245] INFO [BrokerServer id=7] Transition from SHUTDOWN to STARTING (kafka.server.BrokerServer)
[2026-11-14 15:06:46,777] INFO [BrokerServer id=7] Transition from STARTING to STARTED (kafka.server.BrokerServer)
[2026-11-14 15:06:46,779] INFO [KafkaRaftServer nodeId=7] Kafka Server started (kafka.server.KafkaRaftServer)
```

Each log line is a timestamp, a level (`INFO`, `WARN`, `ERROR`), the component in square brackets with the node's id, the message, and the Java class that logged it in parentheses; `cut -c1-160` only keeps long lines from wrapping. `BrokerServer` is the broker half of the node: it moves from `SHUTDOWN` to `STARTING`, and about half a second later from `STARTING` to `STARTED`. In between it registers with the controller, which keeps a new broker **fenced**, not yet allowed to lead partitions, until it has caught up with the metadata log, and then **unfences** it. `KafkaRaftServer` is the whole node, and `Kafka Server started` is its last startup line, the one the wait loop looked for.

The node now answers on its own ports, next to the lab's node:

```console runnable
$ ss -ltn | grep -E ':9(0|4)9[23] '
LISTEN 0      50     [::ffff:127.0.0.1]:9492             *:*   
LISTEN 0      50     [::ffff:127.0.0.1]:9493             *:*   
LISTEN 0      50     [::ffff:127.0.0.1]:9092             *:*   
LISTEN 0      50     [::ffff:127.0.0.1]:9093             *:*   

$ kafka-cluster.sh cluster-id --bootstrap-server localhost:9492
Cluster ID: VJepAk_8Q5eFOJlkehSG5g

$ ls $HOME/lab/n7/logs
controller.log	      kafka-request.log   kafkaServer.out  server.log
kafka-authorizer.log  kafkaServer-gc.log  log-cleaner.log  state-change.log
```

`ss -ltn` lists listening (`-l`) TCP (`-t`) sockets with numeric (`-n`) ports, and the `grep` keeps the four Kafka ports: 9492 and 9493 are node 7, 9092 and 9093 the lab's node. The columns are the state, the receive and send queues (`50` is the backlog of connections waiting to be accepted), the local address and the peer, `*:*` for a socket that waits for anyone. Java listens on IPv6 sockets that also accept IPv4, which is why `127.0.0.1` shows as `[::ffff:127.0.0.1]`. `kafka-cluster.sh cluster-id` asks a node for its cluster ID, the one you formatted with; the last lesson of this module tours that tool. Each node of one machine is its own cluster here: node 7's `VJepAk_8Q5eFOJlkehSG5g` is not the lab's `wZqzTJE7VMObpSxohC4XlA`, and neither node knows about the other. The `ls` shows the eight log files of the table above.

The GC log shows the heap you asked for:

```console runnable
$ grep -m3 -o 'Heap [A-Za-z]* Capacity: .*' $HOME/lab/n7/logs/kafkaServer-gc.log
Heap Min Capacity: 192M
Heap Initial Capacity: 192M
Heap Max Capacity: 192M
```

Java logs its heap sizes at start under the `gc,init` tags: 192 MB minimum, initial and maximum, from `-Xms192m` and `-Xmx192m`.

## Stopping a node

```console runnable
$ kafka-server-stop.sh --node-id=7

$ timeout 60 sh -c 'while pgrep -f "lab/[n]7/server.properties" >/dev/null; do sleep 1; done' && echo stopped
stopped

$ grep -E 'shut down completed|Kafka Server stopped' $HOME/lab/n7/logs/server.log | tail -2 | cut -c1-120
[2026-11-14 15:06:48,534] INFO [BrokerServer id=7] shut down completed (kafka.server.BrokerServer)
```

`kafka-server-stop.sh` prints nothing. The `grep` looks for two shutdown lines and finds one: the broker's `shut down completed`, about two seconds after it started. That line is the one to look for when you want to know a broker stopped cleanly.

`kafka-server-stop.sh` finds Kafka nodes with `ps` (every java process running `kafka.Kafka`) and sends them **SIGTERM**, the polite stop signal ([kafka-server-stop.sh](https://github.com/apache/kafka/blob/4.4/bin/kafka-server-stop.sh)). On SIGTERM a node shuts down gracefully: the broker hands leadership of its partitions to other brokers, if there are any, tells the controller it is leaving, and syncs its logs to disk so the next start need not recover them ([graceful shutdown](https://kafka.apache.org/44/operations/basic-kafka-operations/)). The script returns at once, without waiting, so the second command waits until no process with node 7's config is left. The `[n]` in the pattern is a regex trick: it matches the text `n7` but not the pattern's own command line, so `pgrep` never finds itself.

The important part is **`--node-id=7`**. Without it the script stops *every* Kafka node on the machine, including the lab's. With `--node-id=N` it reads the config file of each node it found and stops only the one whose `node.id` is N; with `--process-role=broker` or `controller`, only nodes of that role. Its `SIGNAL` variable can change the signal: `SIGNAL=KILL` kills at once, with no graceful shutdown, so the next start has to recover the logs. Ctrl-C on a foreground node sends SIGINT, which Kafka handles the same way as SIGTERM.

```warning Leave the lab's node alone
Do not run `kafka-server-stop.sh` with no arguments in this course. It stops the lab's node on 9092 too, and every later command in the lesson fails until the sandbox is reset. Always pass `--node-id`.
```

## Starting in the foreground

Without `-daemon` the node runs in your terminal and prints its log there, which is useful to watch a start that fails. It does not return until you press Ctrl-C, so in this lab use it only when you are ready to stop it by hand; the tasks always use `-daemon`.

```sh
KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" LOG_DIR=$HOME/lab/n7/logs kafka-server-start.sh $HOME/lab/n7/server.properties
```

In production nothing runs `kafka-server-start.sh -daemon` by hand: a service manager such as systemd runs it in the foreground as a service, restarts it when it dies, and stops it with SIGTERM. The lab's node is the exception: the sandbox's start script runs it with `-daemon`, as the learner, with `LOG_DIR=/var/log/kafka` and `KAFKA_HEAP_OPTS="-Xmx256m -Xms256m"`, and waits until it answers on 9092.

```mistakes
- **Running `kafka-server-stop.sh` with no `--node-id`.** It stops every node on the machine.
- **Starting the next command the moment `-daemon` returns.** The node is not up yet; wait for `Kafka Server started`.
- **Waiting with `sleep 10`.** Too long on a fast machine and too short on a slow one; poll for the state with a bound.
- **Two nodes sharing one `LOG_DIR`.** Their logs mix in one `server.log`; give each its own.
- **Giving the broker most of the RAM as heap.** Kafka reads recent data from the page cache; a giant heap takes memory from it and makes GC pauses longer.
- **Stopping with `kill -9`.** No graceful shutdown: leaders do not move first, and the next start recovers the logs.
```

## Practice

```quiz
id: ss-default-heap
question: What heap does `kafka-server-start.sh` give a node when `KAFKA_HEAP_OPTS` is not set?
options:
  - 256 MB
  - text: 1 GB, as `-Xmx1G -Xms1G`
    correct: true
  - Half the machine's RAM
  - 6 GB
explain: The lab sets 256 MB for its node and 192 MB for yours, to fit in about 2 GB.
```

```quiz
id: ss-daemon
question: What does `-daemon` change?
options:
  - text: Java runs in the background under nohup, its output goes to `kafkaServer.out`, and the command returns at once
    correct: true
  - The node waits until it is ready before returning
  - The node runs as a systemd service
  - Logging is turned off
explain: Returning is not the same as ready; wait for the Kafka Server started line.
```

```quiz
id: ss-stop
question: Two Kafka nodes run on one machine. What does `kafka-server-stop.sh` with no arguments do?
options:
  - Stops the newest one
  - Asks which one
  - text: Sends SIGTERM to both
    correct: true
  - Nothing without a config file
explain: "`--node-id=N` or `--process-role=ROLE` narrows it to one."
```

```quiz
id: ss-page-cache
question: Why does Kafka run well with a heap much smaller than the machine's RAM?
options:
  - It compresses everything in the heap
  - text: It keeps messages in files and reads recent ones from the operating system's page cache, outside the heap
    correct: true
  - It does not use Java objects
  - It stores messages in the GC log
explain: The rest of the RAM serves as the page cache.
```

```task
id: ss-run-node7
title: Start node 7, and stop it
goal: |
  Start node 7 (config `/home/learner/lab/n7/server.properties`, already formatted; this time its data lives outside `~/lab`, in `/var/lib/klab/n7/data`) in the background with a 192 MB heap (`-Xmx192m -Xms192m`) and its logs in `/home/learner/lab/n7/logs`. Wait until it has started. While it runs, save what `kafka-cluster.sh cluster-id` says on its broker port to `/home/learner/lab/n7/id.txt`. Then stop node 7, and only node 7, and wait until it has stopped.
setup: |
  @include shared/n7-reset.sh
  @include shared/n7-config.sh
  @include shared/n7-format.sh
hints:
  - "`KAFKA_HEAP_OPTS=\"-Xmx192m -Xms192m\" LOG_DIR=$HOME/lab/n7/logs kafka-server-start.sh -daemon $HOME/lab/n7/server.properties`"
  - Wait with the `timeout 90 sh -c 'until grep -q ...'` loop from the lesson.
  - "`kafka-server-stop.sh --node-id=7`, then the `pgrep` loop."
checks:
  - name: node 7 started
    run: grep -q 'Kafka Server started' /home/learner/lab/n7/logs/server.log && echo started
    expect: started
  - name: it ran with a 192 MB heap
    run: |
      grep -m1 -o 'Heap Max Capacity: [0-9]*[MG]' /home/learner/lab/n7/logs/kafkaServer-gc.log
    expect: "Heap Max Capacity: 192M"
  - name: id.txt has node 7's cluster ID from its meta.properties
    run: |
      a=$(sed -n 's/^cluster.id=//p' /var/lib/klab/n7/data/meta.properties)
      b=$(sed -n 's/^Cluster ID: //p' /home/learner/lab/n7/id.txt)
      [ -n "$a" ] && [ "$a" = "$b" ] && echo same || echo "meta.properties: $a, id.txt: $b"
    expect: same
  - name: node 7 ran and has stopped
    run: |
      grep -q 'Kafka Server started' /home/learner/lab/n7/logs/server.log 2>/dev/null || { echo "node 7 never started"; exit 0; }
      pgrep -f 'lab/[n]7/server.properties' >/dev/null && echo running || echo stopped
    expect: stopped
    within: 60
  - name: the lab's node still answers, as a cluster apart from node 7
    run: |
      a=$(kafka-cluster.sh cluster-id --bootstrap-server localhost:9092 2>/dev/null | sed -n 's/^Cluster ID: //p')
      b=$(sed -n 's/^Cluster ID: //p' /home/learner/lab/n7/id.txt 2>/dev/null)
      [ -n "$a" ] && [ -n "$b" ] && [ "$a" != "$b" ] && echo up || echo "lab node: $a, id.txt: $b"
    expect: up
solution: |
  KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" LOG_DIR=$HOME/lab/n7/logs kafka-server-start.sh -daemon $HOME/lab/n7/server.properties
  timeout 90 sh -c 'until grep -q "Kafka Server started" $HOME/lab/n7/logs/server.log 2>/dev/null; do sleep 1; done'
  kafka-cluster.sh cluster-id --bootstrap-server localhost:9492 > ~/lab/n7/id.txt
  kafka-server-stop.sh --node-id=7
  timeout 60 sh -c 'while pgrep -f "lab/[n]7/server.properties" >/dev/null; do sleep 1; done'
```

```task
id: ss-lab-heap
title: The lab node's heap
goal: |
  Write the maximum heap flag of the lab's running node, exactly as it appears on its command line (for example `-Xmx1G`), to `/home/learner/lab/heap.txt`.
setup: mkdir -p /home/learner/lab && rm -f /home/learner/lab/heap.txt
hints:
  - "`ps -o args= -C java` prints the node's command line."
  - "`grep -o -- '-Xmx[^ ]*'` picks the flag out."
checks:
  - name: heap.txt holds a 256 MB -Xmx
    run: cat /home/learner/lab/heap.txt
    match: '-Xmx256[mM]'
solution: |
  ps -o args= -C java | grep -o -- '-Xmx[^ ]*' | head -1 > ~/lab/heap.txt
```
