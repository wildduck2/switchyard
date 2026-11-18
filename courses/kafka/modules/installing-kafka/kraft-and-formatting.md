---
id: kraft-and-formatting
title: KRaft and formatting a node
summary: "Since Kafka 4.0 a cluster keeps its own metadata in a Raft log run by controller nodes, KRaft, and every node's storage must be formatted with a cluster ID before it starts. Write a combined node's config line by line, make a cluster ID, format with --standalone, and see what formatting refuses."
minutes: 40
objectives:
  - Explain KRaft, and the broker and controller roles of `process.roles`
  - Write a combined node's config with `node.id`, `listeners`, `advertised.listeners`, `controller.listener.names`, `controller.quorum.bootstrap.servers` and `log.dirs`
  - Tell a dynamic quorum (`controller.quorum.bootstrap.servers`) from a static one (`controller.quorum.voters`)
  - Make a cluster ID with `kafka-storage.sh random-uuid` and format with `format --standalone`
  - Read what formatting prints, check it with `kafka-storage.sh info`, and know the 4.4 rule that a broker must not be older than the tool that formatted it
sources:
  - title: "KRaft"
    url: https://kafka.apache.org/44/operations/kraft/
  - title: "Apache Kafka quickstart"
    url: https://kafka.apache.org/44/getting-started/quickstart/
  - title: "Upgrading to 4.4.0"
    url: https://kafka.apache.org/44/getting-started/upgrade/
  - title: "KIP-1170: Unify cluster metadata bootstrapping"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1170%3A+Unify+cluster+metadata+bootstrapping
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "config/server.properties in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/config/server.properties
---

## Brokers, controllers and KRaft

A Kafka cluster has two jobs to do.

- **Brokers** hold the data. Producers write records to them, consumers read from them, and each partition of a topic lives on one or more brokers.
- **Controllers** hold the **metadata**: which brokers exist, which topics and partitions there are, which broker leads each partition, the configs, the access rules. When a broker dies, a controller picks new leaders for its partitions.

Up to Kafka 3.x the metadata lived in a separate system, Apache ZooKeeper. Kafka 4.0 removed ZooKeeper: the controllers now keep the metadata in a log of their own, a topic named `__cluster_metadata`, and agree on its contents with the Raft consensus protocol. This is **KRaft**, Kafka Raft. One controller is the **leader** and appends every change to the log; the others copy it and vote, and brokers follow the log to learn the current state. A cluster needs 2N+1 controllers to survive N of them failing: three survive one failure, five survive two ([KRaft](https://kafka.apache.org/44/operations/kraft/)).

A node can be a broker, a controller, or both in one process. Both in one is a **combined** node. It is the simplest setup and the lab uses it, but the docs say it "should be avoided in critical deployment environments": the controller is less isolated from the rest of the system, so you cannot restart or scale the controllers separately from the brokers, and a busy broker can slow its controller. Production runs dedicated controllers.

## A combined node's config, line by line

You will build your own node next to the lab's, in `~/lab/n7`, on ports 9492 and 9493 so it does not collide with the running node on 9092 and 9093. This is the whole config:

```properties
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
```

- **`process.roles=broker,controller`**: this process is both. `broker` alone or `controller` alone makes a dedicated node. KRaft is the only mode in Kafka 4, so the setting is required.
- **`node.id=7`**: the node's number, unique in its cluster. Brokers and controllers share one numbering. The old name `broker.id` is deprecated in 4.4 (KIP-1232) and goes away in 5.0; write `node.id`.
- **`listeners`**: the sockets the node opens, each `NAME://host:port`. Here two: `PLAINTEXT` on 9492 for clients and other brokers, and `CONTROLLER` on 9493 for the Raft traffic. `localhost` means only this machine can connect; `:9492` with no host would listen on every interface.
- **`advertised.listeners`**: the addresses the node tells others to use. A client connects to whatever `--bootstrap-server` you give it, asks for the cluster's metadata, and then connects to the addresses brokers advertise, so on a real network this must be a name other machines can resolve, not `localhost`.
- **`listener.security.protocol.map`**: what each listener name speaks. Both are `PLAINTEXT`, no TLS and no login; the security module changes that.
- **`controller.listener.names=CONTROLLER`**: which listener is the controller's. Required in KRaft mode.
- **`inter.broker.listener.name=PLAINTEXT`**: which listener brokers use to copy data from each other.
- **`controller.quorum.bootstrap.servers=localhost:9493`**: where to find the controllers. Like a client's bootstrap servers, it need not list every controller, only enough to reach one, which then tells the node about the rest.
- **`log.dirs`**: where the data goes, one or more directories separated by commas. With no `metadata.log.dir` set, the first of them also holds the metadata log.
- **The five `*.replication.factor` and `*.min.isr` lines**: Kafka's internal topics (`__consumer_offsets` for consumer groups, `__transaction_state` for transactions, `__share_group_state` for share groups) default to three copies, which a one-node cluster cannot make. Setting them to 1 is what the quickstart's `server.properties` does.

### Dynamic and static quorums

There are two ways to tell nodes who the controllers are, and the choice is made when the storage is formatted ([KRaft](https://kafka.apache.org/44/operations/kraft/)):

- **Dynamic quorum**: set `controller.quorum.bootstrap.servers` and *not* `controller.quorum.voters`, and format with `--standalone`, `--initial-controllers` or `--no-initial-controllers`. The set of voting controllers is itself stored in the metadata log, so controllers can be added and removed later with `kafka-metadata-quorum.sh add-controller` and `remove-controller`. This needs the feature `kraft.version=1`, which a cluster formatted this way has from the start; the last lesson of this module reads it on the lab's node.
- **Static quorum**: every node lists every controller in `controller.quorum.voters`, as `id@host:port`, for example `controller.quorum.voters=1@localhost:9093,2@localhost:9193,3@localhost:9293`. The voters are fixed in the config; changing them means editing every node. This is the older form, `kraft.version=0`, and the docs note that KRaft version 1 deprecated the `controller.quorum.voters` property.

`klab cluster`, which later modules use for a three-node cluster, uses a static quorum; the lab's default node and your node 7 use a dynamic one. The KRaft module in Part 5 adds and removes controllers.

## Formatting

A KRaft node does not start on an empty directory. Its storage must first be **formatted**: stamped with the cluster's ID and the node's ID, and, on a controller, seeded with the first records of the metadata log. Kafka used to format automatically and stopped, because creating a fresh empty cluster on a disk that should have held data "can sometimes obscure an error condition": a mistyped path would have silently started a new cluster.

First, a cluster ID:

```console runnable
$ kafka-storage.sh random-uuid
irUOWA1zTOGDbAvHwa15CQ
```

`random-uuid` prints a random 128-bit UUID in Kafka's short form, 22 characters of URL-safe base64. It is different every time. Every node of one cluster must be formatted with the same ID, and a node refuses to join a cluster whose ID does not match its disk.

Now write the config and format. The config goes in with a heredoc: everything up to the line `EOF` is written to the file, and the quotes around `'EOF'` stop the shell from expanding anything inside.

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
```

```console runnable
$ CID=$(kafka-storage.sh random-uuid)

$ echo $CID
k56BC0cCTjCVaMf1eEG7ig

$ kafka-storage.sh format --standalone -t $CID -c ~/lab/n7/server.properties
Bootstrap metadata: BootstrapMetadata(records=[ApiMessageAndVersion(FeatureLevelRecord(name='metadata.version', featureLevel=33) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='eligible.leader.replicas.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='group.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='share.version', featureLevel=2) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='streams.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='transaction.version', featureLevel=2) at version 0)], metadataVersionLevel=33, source=format command)
Formatting dynamic metadata voter directory /home/learner/lab/n7/data with metadata.version 4.4-IV2.
```

`CID=$(...)` keeps the ID in a shell variable for this terminal only, and `echo $CID` shows it. Then `format`:

- **`--standalone`**: make this node the only voter of a new dynamic quorum. Use it on the first controller of a cluster, or on a lone combined node like this one.
- **`-t`** (`--cluster-id`): the cluster ID.
- **`-c`** (`--config`): the node's config, from which the tool reads `node.id`, `log.dirs` and the controller settings.

It prints two lines.

- **`Bootstrap metadata: BootstrapMetadata(records=[...])`** lists the records formatting seeds the metadata log with, one `FeatureLevelRecord` per feature: `metadata.version` at level 33, `eligible.leader.replicas.version` 1, `group.version` 1, `share.version` 2, `streams.version` 1 and `transaction.version` 2. `source=format command` says where they came from. The last lesson of this module reads these features on a running node.
- **`Formatting dynamic metadata voter directory ... with metadata.version 4.4-IV2.`** comes once per directory. `metadata` says this directory also holds the metadata log, `voter` that this node is a voting controller, and `dynamic` that the voter set lives in the log, which is what `--standalone` asked for. `4.4-IV2` is the **metadata version** the new cluster starts at, the name of feature level 33: the format of the records in its metadata log, which sets which features the cluster may use. `IV2` is an "internal version", a step within the 4.4 release. A cluster formatted at a version keeps it until an operator upgrades it with `kafka-features.sh`, which the last lesson of this module reads.

The other ways to format:

- **`--initial-controllers 1@host1:9093:<dir-id>,2@host2:9093:<dir-id>,...`**: start a dynamic quorum of several controllers at once. Each entry names a controller's id, its controller address and its directory ID, and every controller must be formatted with the same list.
- **`--no-initial-controllers`**: a controller that will join an existing dynamic quorum later.
- **No quorum flag at all**: a broker-only node, or any node of a static quorum.
- **`--release-version 4.2`** (`-r`): start the cluster at an older metadata version, so nodes of that older release can still run it. **`--feature kraft.version=1`** (`-f`) sets one feature's level instead.
- **`--add-scram`** (`-S`): seed a SCRAM user, so a cluster with passwords turned on can be logged into the first time; the security module uses it.
- **`--ignore-formatted`** (`-g`): skip directories already formatted instead of failing, for scripts that run on every boot.

### Formatting twice

```console runnable
$ kafka-storage.sh format --standalone -t $CID -c ~/lab/n7/server.properties
Log directory /home/learner/lab/n7/data is already formatted. Use --ignore-formatted to ignore this directory and format the others.

$ echo $?
1

$ kafka-storage.sh format --standalone -t $CID -c ~/lab/n7/server.properties --ignore-formatted
All of the log directories are already formatted.

$ echo $?
0
```

The tool will not format over a formatted directory, even with the same ID: formatting writes a fresh metadata log, and on a live node that would throw away the cluster. `$?` is the last command's exit status: 1 for the refusal, 0 when `--ignore-formatted` skipped it. To really start again, stop the node and delete its directory.

### Checking a formatted directory

```console runnable
$ kafka-storage.sh info -c ~/lab/n7/server.properties
Found log directory:
  /home/learner/lab/n7/data

Found metadata: {cluster.id=k56BC0cCTjCVaMf1eEG7ig, directory.id=TiFh9l1TSAaRf59_70upsw, node.id=7, version=1}
```

`info` reads the same config and reports what is on disk without changing it: which log directories it found and the **meta.properties** each holds. `cluster.id` and `node.id` are what you formatted with. `directory.id` is a random ID for this one directory, so a controller can tell a disk that was wiped and reformatted from the one it knew, and `version=1` is the KRaft format of the file. A problem, such as a directory that is missing or not formatted, or two directories with different cluster IDs, is listed under `Found problem:` and makes `info` exit 1.

### The 4.4 rule: never older than the formatter

Formatting used to write two files on a controller: `bootstrap.checkpoint` with the starting feature levels and SCRAM users, and a "zero checkpoint" with the Raft voters. **KIP-1170** (4.4) merged them: format now writes only the zero checkpoint, `__cluster_metadata-0/00000000000000000000-0000000000.checkpoint`, with all the bootstrap records in it ([KIP-1170](https://cwiki.apache.org/confluence/display/KAFKA/KIP-1170%3A+Unify+cluster+metadata+bootstrapping)). An older broker does not know to look there, so the 4.4 upgrade notes add a rule ([upgrade](https://kafka.apache.org/44/getting-started/upgrade/)):

> A Kafka broker must be the same version as, or newer than, the `kafka-storage` tool that formatted its directory, regardless of the `--release-version` chosen at format time.

Before 4.4 you could format with a new tool and `--release-version 3.9` and start a 3.9 broker on it. Now you format with the tool of the oldest version you will run. In practice: format each node with the `kafka-storage.sh` from the tarball that node will run.

The next lesson starts the node you formatted. The lesson after it reads every file formatting and starting left behind.

```mistakes
- **Formatting each node of a cluster with its own `random-uuid`.** They are then separate clusters and refuse to talk; generate the ID once.
- **Setting both `controller.quorum.voters` and formatting with `--standalone`.** `--standalone` is for a dynamic quorum and fails when the voters are set statically.
- **Leaving `advertised.listeners` at `localhost` on a real network.** Clients connect to the bootstrap address, then to `localhost`, which is their own machine.
- **Formatting with a newer tool than the broker you run (4.4).** The broker must be the same version as the formatter or newer.
- **Deleting a data directory to "fix" a start error.** It reformats a node with all its data gone; read the error first.
- **Writing `broker.id`.** It is deprecated in 4.4; use `node.id`.
```

## Practice

```quiz
id: kf-roles
question: What does `process.roles=broker,controller` make a node?
options:
  - Two processes, one per role
  - text: A combined node, broker and controller in one process
    correct: true
  - A broker that can be promoted to controller
  - A ZooKeeper node
explain: Fine for development; production runs dedicated controllers.
```

```quiz
id: kf-dynamic
question: How is a dynamic quorum set up?
options:
  - text: "`controller.quorum.bootstrap.servers` set, `controller.quorum.voters` not set, and format with `--standalone`, `--initial-controllers` or `--no-initial-controllers`"
    correct: true
  - "`controller.quorum.voters` listing every controller"
  - It is the default whatever the config says
  - "`process.roles=controller` on every node"
explain: The voter set then lives in the metadata log and can change.
```

```quiz
id: kf-twice
question: What happens when you run `kafka-storage.sh format` on a directory that is already formatted, with the same cluster ID?
options:
  - It reformats and keeps the data
  - text: It refuses with "is already formatted" and exits 1, unless `--ignore-formatted` is given
    correct: true
  - It formats only the metadata
  - It succeeds because the ID matches
explain: Formatting writes a new metadata log, which would throw away a live cluster.
```

```quiz
id: kf-1170
question: "Kafka 4.4 changed a rule about formatting. Which?"
options:
  - text: A broker must be the same version as, or newer than, the kafka-storage tool that formatted its directory
    correct: true
  - Formatting is automatic again
  - "`--release-version` is required"
  - Brokers can no longer be formatted
explain: KIP-1170 moved the bootstrap records into the zero checkpoint, which older brokers do not read.
```

```task
id: kf-format
title: Format node 7
goal: |
  Write the config of a combined node to `/home/learner/lab/n7/server.properties`: node id `7`, broker listener `PLAINTEXT://localhost:9492`, controller listener `CONTROLLER://localhost:9493` (the same two as `advertised.listeners`), a dynamic quorum bootstrapped from `localhost:9493`, data in `/home/learner/lab/n7/data`, and the five internal-topic settings at 1, as in this lesson. Then format it as a standalone controller with a new cluster ID. Do not start it.
setup: |
  @include shared/n7-reset.sh
hints:
  - Copy the heredoc from the lesson.
  - "`kafka-storage.sh format --standalone -t \"$(kafka-storage.sh random-uuid)\" -c ~/lab/n7/server.properties`"
checks:
  - name: the config is a combined node 7 with a dynamic quorum
    run: |
      f=/home/learner/lab/n7/server.properties
      grep -x 'process.roles=broker,controller' $f; grep -x 'node.id=7' $f
      grep -x 'controller.quorum.bootstrap.servers=localhost:9493' $f; grep -c '^controller.quorum.voters=' $f
    expect: |
      process.roles=broker,controller
      node.id=7
      controller.quorum.bootstrap.servers=localhost:9493
      0
  - name: meta.properties says node 7 with a 22-character cluster ID
    run: |
      m=/home/learner/lab/n7/data/meta.properties
      grep -x 'node.id=7' $m; grep -Ec '^cluster.id=[A-Za-z0-9_-]{22}$' $m
    expect: |
      node.id=7
      1
  - name: the zero checkpoint exists
    run: ls /home/learner/lab/n7/data/__cluster_metadata-0/ | grep -x '00000000000000000000-0000000000.checkpoint'
    expect: 00000000000000000000-0000000000.checkpoint
  - name: node 7 is formatted but not running
    run: |
      [ -f /home/learner/lab/n7/data/meta.properties ] || { echo "not formatted"; exit 0; }
      pgrep -f 'lab/[n]7/server.properties' >/dev/null && echo running || echo stopped
    expect: stopped
solution: |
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

```task
id: kf-refused
title: See formatting refuse
goal: |
  Node 7 is formatted. Its config is `/home/learner/lab/n7/server.properties` as before, but this time its data lives outside `~/lab`, in `/var/lib/klab/n7/data` (its `log.dirs`). Run the same `format --standalone` on it again with its own cluster ID (the one in its `meta.properties`), and save everything it prints, stdout and stderr, to `/home/learner/lab/n7/reformat.txt`. (With a different ID the tool refuses too, but with an `Invalid cluster.id` exception instead of the plain message.) Then save the output of `kafka-storage.sh info` for node 7 to `/home/learner/lab/n7/info.txt`.
setup: |
  @include shared/n7-reset.sh
  @include shared/n7-config.sh
  @include shared/n7-format.sh
hints:
  - "`sed -n 's/^cluster.id=//p' /var/lib/klab/n7/data/meta.properties` prints the node's cluster ID."
  - "`... > ~/lab/n7/reformat.txt 2>&1` sends both streams to the file."
  - "`kafka-storage.sh info -c ~/lab/n7/server.properties`"
checks:
  - name: reformat.txt holds the refusal
    run: grep -m1 -o -F 'Log directory /var/lib/klab/n7/data is already formatted. Use --ignore-formatted to ignore this directory and format the others.' /home/learner/lab/n7/reformat.txt
    expect: |
      Log directory /var/lib/klab/n7/data is already formatted. Use --ignore-formatted to ignore this directory and format the others.
  - name: info.txt shows node 7 and no problem
    run: |
      f=/home/learner/lab/n7/info.txt
      grep -o 'node.id=7' $f; grep -c -F '/var/lib/klab/n7/data' $f; grep -c 'Found problem' $f
    expect: |
      node.id=7
      1
      0
solution: |
  kafka-storage.sh format --standalone -t "$(sed -n 's/^cluster.id=//p' /var/lib/klab/n7/data/meta.properties)" -c ~/lab/n7/server.properties > ~/lab/n7/reformat.txt 2>&1
  kafka-storage.sh info -c ~/lab/n7/server.properties > ~/lab/n7/info.txt
```
