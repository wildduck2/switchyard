---
id: what-is-installed
title: What is installed and where
summary: "Kafka ships as one tarball of shell scripts, config files and Java jars, and runs on any Java 17, 21 or 25. Walk the tarball's bin, config, libs and licenses folders, check the Java version, and find where the lab keeps the program, the running node's config, its data and its logs."
minutes: 30
objectives:
  - Name what is in each folder of the Kafka tarball, and what the `2.13` in its name means
  - Check the Java version with `java -version` and say which versions Kafka 4.4 supports
  - Print Kafka's own version with `--version`
  - Find the lab node's program in `/opt/kafka`, its config in `/etc/kafka`, its data in `/var/lib/kafka/data` and its logs in `/var/log/kafka`
sources:
  - title: "Apache Kafka quickstart"
    url: https://kafka.apache.org/44/getting-started/quickstart/
  - title: "Java version"
    url: https://kafka.apache.org/44/operations/java-version/
  - title: "Apache Kafka downloads"
    url: https://kafka.apache.org/community/downloads/
  - title: "Kafka 4.4.0 release notes"
    url: https://downloads.apache.org/kafka/4.4.0/RELEASE_NOTES.html
resources:
  - title: "Docker image for Apache Kafka"
    url: https://kafka.apache.org/44/getting-started/docker/
    kind: docs
    note: The official apache/kafka and apache/kafka-native images, for when you want Kafka in a container instead.
---

## One tarball, no installer

Apache Kafka is not packaged by most Linux distributions. The project publishes a **binary tarball** on its downloads page, and an install is that tarball unpacked somewhere, plus a Java runtime to run it ([quickstart](https://kafka.apache.org/44/getting-started/quickstart/)). The lab did this for you when the `kafka` add-on was installed. On your own machine the steps are these (do not run them here, the node already has Kafka):

```sh
curl -fLO https://downloads.apache.org/kafka/4.4.0/kafka_2.13-4.4.0.tgz
curl -fLO https://downloads.apache.org/kafka/4.4.0/kafka_2.13-4.4.0.tgz.sha512
sha512sum kafka_2.13-4.4.0.tgz
cat kafka_2.13-4.4.0.tgz.sha512
sudo tar -xzf kafka_2.13-4.4.0.tgz -C /opt
sudo ln -s /opt/kafka_2.13-4.4.0 /opt/kafka
```

- **`kafka_2.13-4.4.0.tgz`** is the release. `4.4.0` is the Kafka version. `2.13` is the version of Scala the broker's core was compiled with; it matters only if you load Kafka's Scala classes into your own program, and 2.13 is the only Scala build Kafka 4 ships. The file is about 129 MB and contains no native code, so the same tarball runs on amd64 and arm64.
- **`.sha512`** is the published checksum. `sha512sum` prints the file's hash; it must match the one in the `.sha512` file, or the download is damaged. The downloads page also publishes a `.asc` signature to check with `gpg` against the project's `KEYS` file, which proves who built it.
- **`tar -xzf ... -C /opt`** unpacks it into `/opt/kafka_2.13-4.4.0`, and the symlink gives it a name that does not change when you upgrade.

There is also an official container image, `apache/kafka:4.4.0`, and a GraalVM native build, `apache/kafka-native:4.4.0`, which starts faster and is meant for tests. This course runs the tarball directly on the node, as most servers do.

## The tarball's folders

```console runnable
$ ls -l /opt/kafka
lrwxrwxrwx 1 root root 21 Nov 14 14:40 /opt/kafka -> /opt/kafka_2.13-4.4.0

$ ls /opt/kafka/
LICENSE  NOTICE  bin  config  libs  licenses  site-docs
```

`ls -l` on the symlink itself shows where it points: `/opt/kafka` is the link (the `l` at the start of the mode, owned by root because root unpacked it), and its target is the unpacked tarball. Inside:

- **`bin/`**: the shell scripts you run. Every tool in this course is one of them.
- **`config/`**: example config files for a broker, a controller, Connect, the console clients and logging.
- **`libs/`**: the jar files, the Java code itself. Every script in `bin/` ends by starting `java` with these jars on the class path.
- **`licenses/`**, **`LICENSE`**, **`NOTICE`**: Kafka is Apache 2.0, and `licenses/` holds the licence of each bundled third-party library.
- **`site-docs/`**: a tarball of the documentation website for this version, for reading offline.

### bin

```console runnable
$ ls /opt/kafka/bin | head -12
connect-distributed.sh
connect-internal-topics.sh
connect-mirror-maker.sh
connect-plugin-path.sh
connect-standalone.sh
kafka-acls.sh
kafka-broker-api-versions.sh
kafka-client-metrics.sh
kafka-cluster.sh
kafka-configs.sh
kafka-console-consumer.sh
kafka-console-producer.sh

$ ls /opt/kafka/bin/*.sh | wc -l
44

$ ls -d /opt/kafka/bin/windows
/opt/kafka/bin/windows
```

There are 44 scripts. Names starting `connect-` run Kafka Connect, `kafka-server-start.sh` and `kafka-server-stop.sh` run a node, `kafka-storage.sh` prepares its disk, and most of the others are admin tools that talk to a running cluster over the network. `bin/windows/` has the same tools as `.bat` files. On this node you type `kafka-topics.sh`, not `/opt/kafka/bin/kafka-topics.sh`, because the lab put a small wrapper for every script in `/usr/local/bin`, which is on every `PATH`:

```console runnable
$ command -v kafka-topics.sh
/usr/local/bin/kafka-topics.sh

$ kafka-topics.sh --version
4.4.0
```

`command -v` prints where the shell finds a command: `/usr/local/bin/kafka-topics.sh` is the wrapper, a two-line script that runs `exec /opt/kafka/bin/kafka-topics.sh "$@"`. A plain symlink would not do, because each script finds the jars relative to the directory it was started from, and from `/usr/local/bin` it would look for `/usr/local/libs`. The admin tools take `--version` and print the version of the jars they run, here `4.4.0` alone, so it is the quickest way to know what you have.

### config

```console runnable
$ ls /opt/kafka/config
broker.properties		   connect-standalone.properties
connect-console-sink.properties    consumer.properties
connect-console-source.properties  controller.properties
connect-distributed.properties	   log4j2.yaml
connect-file-sink.properties	   producer.properties
connect-file-source.properties	   server.properties
connect-log4j2.yaml		   tools-log4j2.yaml
connect-mirror-maker.properties    trogdor.conf
```

- **`server.properties`**: a **combined** node, broker and controller in one process. The quickstart starts this one, and so does the lab.
- **`broker.properties`** and **`controller.properties`**: the same split into a broker-only and a controller-only node, the layout for production.
- **`log4j2.yaml`**: where the server writes its logs, and **`tools-log4j2.yaml`**: the same for the command-line tools, which log warnings to the terminal.
- **`producer.properties`** and **`consumer.properties`**: client settings for the console tools.
- **`connect-*`**: Kafka Connect workers and example connectors. **`trogdor.conf`**: the test framework.

These are examples. A real install keeps its own copies elsewhere, so an upgrade, which replaces the tarball, does not overwrite them.

### libs

```console runnable
$ ls /opt/kafka/libs | wc -l
110

$ ls /opt/kafka/libs | grep -E '^kafka'
kafka-clients-4.4.0.jar
kafka-coordinator-common-4.4.0.jar
kafka-group-coordinator-4.4.0.jar
kafka-group-coordinator-api-4.4.0.jar
kafka-metadata-4.4.0.jar
kafka-raft-4.4.0.jar
kafka-server-4.4.0.jar
kafka-server-common-4.4.0.jar
kafka-share-coordinator-4.4.0.jar
kafka-shell-4.4.0.jar
kafka-storage-4.4.0.jar
kafka-storage-api-4.4.0.jar
kafka-streams-4.4.0.jar
kafka-streams-examples-4.4.0.jar
kafka-streams-scala_2.13-4.4.0.jar
kafka-streams-test-utils-4.4.0.jar
kafka-tools-4.4.0.jar
kafka-tools-api-4.4.0.jar
kafka-transaction-coordinator-4.4.0.jar
kafka_2.13-4.4.0.jar
```
There are 110 jars; the 20 whose names start with `kafka` are shown, and Kafka Connect's jars start with `connect-`. Kafka's own code is split by job: `kafka-clients` is the producer, consumer and admin client every application uses; `kafka-raft` and `kafka-metadata` are KRaft, the consensus layer the next lesson formats; `kafka-storage` is the log on disk; `kafka-tools` is the command-line tools; `kafka_2.13-4.4.0.jar` is the Scala part of the broker. Most of the rest are third-party libraries: Log4j for logging, Jackson for JSON, compression codecs (`lz4`, `snappy`, `zstd`), Jetty for Connect's REST API, RocksDB for Streams.

## Java

Kafka is a Java program, so the node needs a Java runtime. The quickstart says only "Java 17+"; the Java version page is precise ([java-version](https://kafka.apache.org/44/operations/java-version/)):

- **Java 17, 21 and 25** are supported for everything: brokers, controllers, Connect and the tools.
- **Java 11** still runs the clients and Kafka Streams, so an old application can talk to a new cluster, but not a broker. Kafka 4.0 raised the broker's floor to 17.
- The **recommended** version is the newest LTS, Java 25, and always its latest patch release, because old patch releases have published security holes.

```console runnable
$ java -version
openjdk version "25.0.4.1" 2026-08-18
OpenJDK Runtime Environment (build 25.0.4.1+1-1-26.04.4-Ubuntu)
OpenJDK 64-Bit Server VM (build 25.0.4.1+1-1-26.04.4-Ubuntu, mixed mode, sharing)

$ java -version 2>/dev/null | wc -l
0
```

The first line is the version and its release date. Java numbers its versions feature, interim, update, patch: `25.0.4.1` is Java 25, the fourth update, with one emergency patch on top. The second names the runtime build, where `-1-26.04.4-Ubuntu` is Ubuntu's own package revision, and the third the virtual machine: `64-Bit Server VM` is HotSpot, `mixed mode` means it interprets and compiles code to machine code as it runs, and `sharing` means it loads the JDK's classes from a shared archive to start faster. The second command shows a trap: `java -version` writes to **stderr**, not stdout, so `java -version | grep ...` finds nothing. Use `java -version 2>&1 | ...`.

The lab installed `openjdk-25-jre-headless` from Ubuntu: a runtime (JRE, not the full JDK with its compiler) without graphics libraries, which a server does not need. Kafka's scripts use `$JAVA_HOME/bin/java` when `JAVA_HOME` is set, and the first `java` on `PATH` otherwise:

```console runnable
$ readlink -f "$(command -v java)"
/usr/lib/jvm/java-25-openjdk-arm64/bin/java
```

`readlink -f` follows the chain of symlinks Ubuntu's `update-alternatives` puts in front of `java` to the real binary. The folder ends in `-amd64` or `-arm64` depending on the machine.

## The lab's layout

The tarball says where the program lives. Where the config, the data and the logs live is up to whoever installs it, and the lab uses the common Linux layout:

| Path | What is there |
| --- | --- |
| `/opt/kafka` | the program: the unpacked tarball, read only |
| `/etc/kafka/server.properties` | the config of the node already running |
| `/var/lib/kafka/data` | its data: every topic's partitions and the cluster metadata |
| `/var/log/kafka` | its logs: `server.log` and friends |

```console runnable
$ ls /etc/kafka /var/lib/kafka/data /var/log/kafka
/etc/kafka:
server.properties

/var/lib/kafka/data:
__cluster_metadata-0	     meta.properties
cleaner-offset-checkpoint    recovery-point-offset-checkpoint
log-start-offset-checkpoint  replication-offset-checkpoint

/var/log/kafka:
controller.log	      kafka-request.log   kafkaServer.out  server.log
kafka-authorizer.log  kafkaServer-gc.log  log-cleaner.log  state-change.log
```
`/etc/kafka` holds only the node's config. The data directory holds `meta.properties`, the metadata log `__cluster_metadata-0` and four checkpoint files, and the log directory holds eight log files. The node runs as the learner, the user you are, and these three folders belong to the learner, so you can read everything in them, and stop and start the node, without `sudo`. On a real server they belong to a service user such as `kafka`, and reading them takes `sudo`. The rest of this module explains each of these files. The config is short; here it is without its comments:

```console runnable
$ grep -v '^#' /etc/kafka/server.properties | grep .
process.roles=broker,controller
node.id=1
controller.quorum.bootstrap.servers=localhost:9093
listeners=PLAINTEXT://localhost:9092,CONTROLLER://localhost:9093
advertised.listeners=PLAINTEXT://localhost:9092
controller.listener.names=CONTROLLER
listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT
inter.broker.listener.name=PLAINTEXT
log.dirs=/var/lib/kafka/data
num.partitions=1
offsets.topic.replication.factor=1
transaction.state.log.replication.factor=1
transaction.state.log.min.isr=1
share.coordinator.state.topic.replication.factor=1
share.coordinator.state.topic.min.isr=1
```

`grep -v '^#'` drops comment lines and `grep .` drops empty ones. It is close to the quickstart's `server.properties`, with `log.dirs` moved from `/tmp`, where a reboot would wipe it, to `/var/lib/kafka/data`. One more check shows which config the running node was started with:

```console runnable
$ ps -o pid=,args= -C java | grep -o 'kafka\.Kafka .*'
kafka.Kafka /etc/kafka/server.properties
```

`ps -C java` lists processes whose command is `java`, `-o pid=,args=` prints their id and full command line with no header, and `grep -o` keeps the end of the line: the main class every node runs, `kafka.Kafka`, followed by its config file. One line means one Kafka node runs at the start of each lesson: the lab's.

```mistakes
- **Piping `java -version` into grep.** It prints to stderr; add `2>&1`.
- **Reading `2.13` as a Kafka version.** It is the Scala version; `4.4.0` is Kafka's.
- **Editing the files in `/opt/kafka/config`.** They are examples and an upgrade replaces them; keep your own config elsewhere, as the lab does in `/etc/kafka`.
- **Leaving `log.dirs` in `/tmp`.** The quickstart does it for a quick try; a reboot can delete every message.
- **Running a broker on Java 11.** Kafka 4 brokers need 17 or newer; 11 is for clients and Streams only.
```

## Practice

```quiz
id: wi-scala
question: In `kafka_2.13-4.4.0.tgz`, what is `2.13`?
options:
  - The Kafka version
  - text: The Scala version the broker was compiled with
    correct: true
  - The Java version
  - The protocol version
explain: 4.4.0 is the Kafka version; Kafka 4 ships only the Scala 2.13 build.
```

```quiz
id: wi-java
question: Which Java versions can run a Kafka 4.4 broker?
options:
  - text: "17"
    correct: true
  - text: "21"
    correct: true
  - text: "25"
    correct: true
  - text: "11"
    why: Java 11 runs only the clients and Kafka Streams.
explain: The newest LTS, 25, is the recommended one.
```

```quiz
id: wi-stderr
question: "`java -version | grep openjdk` prints nothing. Why?"
options:
  - Java is not installed
  - text: "`java -version` writes to stderr, and the pipe carries only stdout"
    correct: true
  - grep needs -i
  - The version line says OpenJDK in capitals
explain: Use `java -version 2>&1 | grep openjdk`.
```

```quiz
id: wi-libs
question: What does `libs/` in the Kafka tarball hold?
options:
  - Native libraries for each CPU
  - text: The jar files with Kafka's code and its third-party libraries
    correct: true
  - The data of each topic
  - Log files
explain: Every script in bin/ starts java with these jars on the class path.
```

```task
id: wi-versions
title: Write down the versions
goal: |
  Write two lines to `/home/learner/lab/versions.txt`: Kafka's version as `kafka-topics.sh --version` prints it, and on the second line only the major version of Java (the number before the first dot in `java -version`).
setup: mkdir -p /home/learner/lab && rm -f /home/learner/lab/versions.txt
hints:
  - "`kafka-topics.sh --version > ~/lab/versions.txt`"
  - "`java -version 2>&1 | head -1 | sed -E 's/.*version \"([0-9]+).*/\\1/'` prints the major version."
checks:
  - name: versions.txt has 4.4.0 and 25
    run: cat /home/learner/lab/versions.txt
    expect: |
      4.4.0
      25
solution: |
  kafka-topics.sh --version > ~/lab/versions.txt
  java -version 2>&1 | head -1 | sed -E 's/.*version "([0-9]+).*/\1/' >> ~/lab/versions.txt
```

```task
id: wi-node-config
title: Which config is running
goal: |
  Write the path of the config file the running Kafka node was started with, and nothing else, to `/home/learner/lab/node-config.txt`. Read it from the node's command line, not from this lesson.
setup: mkdir -p /home/learner/lab && rm -f /home/learner/lab/node-config.txt
hints:
  - "`ps -o args= -C java` prints the full command line of each java process."
  - The config file is the last word after `kafka.Kafka`.
checks:
  - name: node-config.txt names /etc/kafka/server.properties
    run: cat /home/learner/lab/node-config.txt
    expect: /etc/kafka/server.properties
solution: |
  ps -o args= -C java | grep -o 'kafka\.Kafka .*' | awk '{print $2}' > ~/lab/node-config.txt
```
