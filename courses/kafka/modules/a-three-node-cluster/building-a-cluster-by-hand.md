---
id: building-a-cluster-by-hand
title: Building a cluster by hand
summary: "`klab cluster` has done this for you so far. Now do it yourself: write three server.properties files for combined nodes, give them one cluster ID and a static list of voters, format each data directory, start the three with a small heap and their own log folders, check that they formed one cluster, and stop them again. Every production cluster is built from the same steps, one node per machine."
minutes: 45
objectives:
  - Write the configuration of a combined node in a three-node cluster, and say what each line does
  - Format three nodes with one cluster ID and a static quorum (`controller.quorum.voters`), and read meta.properties
  - Start the nodes with `KAFKA_HEAP_OPTS` and `LOG_DIR`, wait for them, and name the files in a node's log folder
  - Check the result with `kafka-metadata-quorum.sh`, `kcat -L` and a topic that takes its replication factor from the brokers
  - Stop one node or all of them with `kafka-server-stop.sh --node-id`, and bring the course's node back
sources:
  - title: "KRaft operations: configuration, provisioning nodes and formatting"
    url: https://kafka.apache.org/44/operations/kraft/
  - title: "Quickstart"
    url: https://kafka.apache.org/44/getting-started/quickstart/
  - title: "Broker configs"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Basic Kafka operations: graceful shutdown"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
resources:
  - title: "Hardware and OS"
    url: https://kafka.apache.org/44/operations/hardware-and-os/
    kind: docs
    note: What a real node needs in memory, disks and file handles, which the lab's 192 MB heaps ignore.
---

## What klab was doing

Earlier modules started three nodes with one command, `klab cluster`. That is a shell script, and what it does is what you would do on three machines: write a configuration file per node, format each node's data directory with the same cluster ID, start each node, and wait. This lesson does those steps by hand, so that nothing about a cluster is hidden behind a helper.

Your cluster gets its own ports and folders, so it cannot be confused with klab's:

| Node | `node.id` | Clients (broker) | Controller | Folder |
| --- | --- | --- | --- | --- |
| first | 1 | localhost:9692 | localhost:9693 | `~/lab/cluster/n1` |
| second | 2 | localhost:9792 | localhost:9793 | `~/lab/cluster/n2` |
| third | 3 | localhost:9892 | localhost:9893 | `~/lab/cluster/n3` |

Each node is **combined**: one process that is both a broker, which holds partitions and serves clients, and a KRaft controller, which votes on the cluster's metadata. The KRaft page says "Combined mode is not recommended in critical deployment environments" ([KRaft](https://kafka.apache.org/44/operations/kraft/)), because the controller is less isolated from the rest of the system (a busy broker in the same JVM slows it down), and the controllers cannot be rolled or scaled apart from the brokers. It saves two machines, which is why labs and small clusters use it. [[kraft-and-the-controller]] covered dedicated controllers.

## Room for three

The lab measured three nodes with 192 MB heaps at about 1.1 GB of memory, which leaves no room for the course's own node beside them. Stop it first. It runs as you, from `/etc/kafka/server.properties`:

```console runnable
$ pkill -f 'kafka\.Kafka /etc/kafka/server.properties'

$ w=0; while pgrep -f 'kafka\.Kafka /etc/kafka/server.properties' >/dev/null && [ $w -lt 60 ]; do w=$((w+1)); sleep 1; done; echo stopped
stopped
```

`pkill -f` matches the pattern against the whole command line, not just the program name. A Kafka node's command line is a long `java ...` ending in `kafka.Kafka` and the config file, so the pattern picks this node and no other; `\.` is a literal dot. `pkill` sends SIGTERM, so the node shuts down cleanly. The loop waits until `pgrep` (the same match, printing instead of signalling) finds nothing, and gives up after 60 tries, so a node that will not stop cannot hang the terminal. The last section of this lesson starts the node again.

## One node's configuration

This is node 1's file. The other two differ only in `node.id`, the two ports and the folder:

```properties
process.roles=broker,controller
node.id=1
controller.quorum.voters=1@localhost:9693,2@localhost:9793,3@localhost:9893
listeners=PLAINTEXT://localhost:9692,CONTROLLER://localhost:9693
advertised.listeners=PLAINTEXT://localhost:9692
controller.listener.names=CONTROLLER
listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT
inter.broker.listener.name=PLAINTEXT
log.dirs=/home/learner/lab/cluster/n1/data
default.replication.factor=3
min.insync.replicas=2
```

- **`process.roles=broker,controller`**: both roles in one process. `broker` alone or `controller` alone makes a dedicated node.
- **`node.id=1`**: the node's number, unique in the cluster. Brokers and controllers share one id space, and a combined node has one id for both roles.
- **`controller.quorum.voters`**: the controllers that vote, as `id@host:port`, the same line on every node. This is a **static** quorum: the voter set is fixed by configuration, and changing it means editing every file and restarting. The broker config page calls it "the old way of defining membership for controller quorums and should NOT be set if using dynamic quorums" ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)). A dynamic quorum sets `controller.quorum.bootstrap.servers` instead and changes its voters with `kafka-metadata-quorum.sh add-controller`, as [[kraft-and-the-controller]] showed. The KRaft page adds that "KRaft version 1 deprecated the `controller.quorum.voters` property", but static quorums still work, and a static one is simpler to read when the three nodes are known in advance, which is why klab uses it.
- **`listeners`**: the sockets this process opens, by listener name. `PLAINTEXT` on 9692 for clients and other brokers, `CONTROLLER` on 9693 for the quorum.
- **`advertised.listeners`**: the address the broker tells clients to use, in its metadata. Only the client listener is advertised; the controller listener is not for clients.
- **`controller.listener.names=CONTROLLER`**: which listener speaks the controller protocol. A broker uses the first name here to reach the controllers in `controller.quorum.voters`.
- **`listener.security.protocol.map`**: the security protocol of each listener name. Both are plaintext here; the security module changes that.
- **`inter.broker.listener.name=PLAINTEXT`**: the listener followers use to fetch from leaders.
- **`log.dirs`**: where the partitions and the metadata log live. Each node needs its own.
- **`default.replication.factor=3`** and **`min.insync.replicas=2`**: defaults for new topics, so a topic created without `--replication-factor` gets three copies and needs two in sync for `acks=all`. Both defaults are 1 out of the box, which is right for one node and wrong for three.

The internal topics need nothing: `offsets.topic.replication.factor` and `transaction.state.log.replication.factor` default to 3, and `transaction.state.log.min.isr` to 2. The course's single node lowers them to 1 because it has one broker; a three-node cluster takes the defaults.

Write the three files with one loop. For node `n` the client port is 9592 + 100 n, so 9692, 9792, 9892, and the controller port is one more:

```sh runnable
for n in 1 2 3; do
  p=$((9592 + n * 100))
  mkdir -p ~/lab/cluster/n$n/data ~/lab/cluster/n$n/logs
  printf '%s\n' "process.roles=broker,controller" "node.id=$n" \
    "controller.quorum.voters=1@localhost:9693,2@localhost:9793,3@localhost:9893" \
    "listeners=PLAINTEXT://localhost:$p,CONTROLLER://localhost:$((p + 1))" \
    "advertised.listeners=PLAINTEXT://localhost:$p" "controller.listener.names=CONTROLLER" \
    "listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT" \
    "inter.broker.listener.name=PLAINTEXT" "log.dirs=$HOME/lab/cluster/n$n/data" \
    "default.replication.factor=3" "min.insync.replicas=2" > ~/lab/cluster/n$n/server.properties
done
```

`printf '%s\n'` prints each of its arguments on a line of its own, so each quoted string becomes one line of the file. `$((...))` is shell arithmetic. Check one of them:

```console runnable
$ cat ~/lab/cluster/n3/server.properties
process.roles=broker,controller
node.id=3
controller.quorum.voters=1@localhost:9693,2@localhost:9793,3@localhost:9893
listeners=PLAINTEXT://localhost:9892,CONTROLLER://localhost:9893
advertised.listeners=PLAINTEXT://localhost:9892
controller.listener.names=CONTROLLER
listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT
inter.broker.listener.name=PLAINTEXT
log.dirs=/home/learner/lab/cluster/n3/data
default.replication.factor=3
min.insync.replicas=2
```

## One cluster ID, three formats

A node does not start on an empty directory: it must be **formatted** first. The KRaft page: the cluster ID "must be used when formatting each server in the cluster with the `bin/kafka-storage.sh format` command", and one reason Kafka stopped formatting by itself is that "auto-formatting can sometimes obscure an error condition" ([KRaft](https://kafka.apache.org/44/operations/kraft/)). A node with another cluster's ID, or a disk that came back empty, should refuse to start, not quietly join as a new member with no data.

```console runnable
$ CID=$(kafka-storage.sh random-uuid); echo $CID
NliiYQPnTl27XHR9kYHiMw

$ for n in 1 2 3; do kafka-storage.sh format -t $CID -c ~/lab/cluster/n$n/server.properties; done
Bootstrap metadata: BootstrapMetadata(records=[ApiMessageAndVersion(FeatureLevelRecord(name='metadata.version', featureLevel=33) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='eligible.leader.replicas.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='group.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='share.version', featureLevel=2) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='streams.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='transaction.version', featureLevel=2) at version 0)], metadataVersionLevel=33, source=format command)
Formatting metadata directory /home/learner/lab/cluster/n1/data with metadata.version 4.4-IV2.
Bootstrap metadata: BootstrapMetadata(records=[ApiMessageAndVersion(FeatureLevelRecord(name='metadata.version', featureLevel=33) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='eligible.leader.replicas.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='group.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='share.version', featureLevel=2) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='streams.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='transaction.version', featureLevel=2) at version 0)], metadataVersionLevel=33, source=format command)
Formatting metadata directory /home/learner/lab/cluster/n2/data with metadata.version 4.4-IV2.
Bootstrap metadata: BootstrapMetadata(records=[ApiMessageAndVersion(FeatureLevelRecord(name='metadata.version', featureLevel=33) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='eligible.leader.replicas.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='group.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='share.version', featureLevel=2) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='streams.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='transaction.version', featureLevel=2) at version 0)], metadataVersionLevel=33, source=format command)
Formatting metadata directory /home/learner/lab/cluster/n3/data with metadata.version 4.4-IV2.
```

`random-uuid` prints a new 22-character ID, yours will differ, and `CID=$(...)` keeps it in a shell variable for this terminal. `format` takes it with `-t` and the node's file with `-c`, from which it reads `node.id`, `log.dirs` and the quorum settings. Each of the three formats prints the same two lines. The `Bootstrap metadata` line lists the feature levels the new cluster starts with: `metadata.version` at level 33, which the next line names `4.4-IV2`, and the levels of the group, share, streams and transaction protocols. `eligible.leader.replicas.version` at 1 means this cluster tracks eligible leader replicas, which the last lesson of this module meets. The `Formatting metadata directory` line names the one directory in `log.dirs`, which also holds the metadata log.

There is no `--standalone` and no `--initial-controllers`. Those flags write the first voter set of a **dynamic** quorum into the metadata log. With `controller.quorum.voters` in the file, the voter set comes from the file: the KRaft page says "the quorum will be formatted as dynamic if `controller.quorum.voters` is **not** present", and then only when one of those flags is set. All three nodes get the same ID and no other flags.

Each data directory now has a `meta.properties`:

```console runnable
$ cat ~/lab/cluster/n2/data/meta.properties
#
#Sun Nov 15 08:41:02 UTC 2026
cluster.id=NliiYQPnTl27XHR9kYHiMw
directory.id=Tqe75CsX7hllu9_zvGmh5A
node.id=2
version=1

$ grep -h '^cluster.id=' ~/lab/cluster/n*/data/meta.properties | sort -u
cluster.id=NliiYQPnTl27XHR9kYHiMw
```

The first two lines are comments Java writes at the top of every properties file it saves: an empty one and the time of the format.

- **`cluster.id`**: the cluster this directory belongs to. A node whose directories disagree stops at startup, and the controllers refuse requests that carry another cluster's ID.
- **`directory.id`**: a random ID for this one log directory, different on every node and every disk. Dynamic quorums and JBOD use it to tell disks apart.
- **`node.id`**: copied from the config. Starting the directory with another `node.id` fails.
- **`version=1`**: the format of this file in KRaft.

`grep -h` drops the file names, and `sort -u` folds equal lines into one: one line means all three nodes have the same ID.

## Starting three nodes

`kafka-server-start.sh` reads two environment variables you need here. **`KAFKA_HEAP_OPTS`** sets the Java heap, 1 GB by default, which three nodes could not have on this machine; 192 MB is the smallest the lab found to start. **`LOG_DIR`** is where the node writes its own log files (not the partitions, which go to `log.dirs`); without it, all three would write into `/opt/kafka/logs` and mix their lines. `-daemon` starts the node in the background and returns at once:

```console runnable
$ for n in 1 2 3; do KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" LOG_DIR=$HOME/lab/cluster/n$n/logs kafka-server-start.sh -daemon ~/lab/cluster/n$n/server.properties; done

$ for n in 1 2 3; do timeout 120 sh -c "until grep -q 'Kafka Server started' $HOME/lab/cluster/n$n/logs/server.log 2>/dev/null; do sleep 1; done" && echo "node $n started"; done
node 1 started
node 2 started
node 3 started
```

Start all three before waiting for any. A controller cannot finish starting alone: the quorum needs two of its three voters to elect a leader, and a broker needs an active controller to register with. Started one at a time with a wait in between, the first node would wait for ever for the second.

The second loop waits, for each node, until its `server.log` has the line `Kafka Server started`, for at most 120 seconds. `timeout 120 sh -c "..."` runs the inner loop in a shell of its own and kills it when the time is up, so a node that never starts cannot hang the terminal; `&&` prints the message only if the wait succeeded.

A node's log folder:

```console runnable
$ ls ~/lab/cluster/n1/logs
controller.log	      kafka-request.log   kafkaServer.out  server.log
kafka-authorizer.log  kafkaServer-gc.log  log-cleaner.log  state-change.log
```

- **`server.log`**: the main log, where `Kafka Server started` and most errors go.
- **`controller.log`**: the controller's decisions: elections, fencing, partition changes.
- **`state-change.log`**: every change of a partition's leader and ISR, as each broker applies it.
- **`kafkaServer.out`**: what the process wrote to standard output and error, useful when it dies before logging starts.
- **`kafkaServer-gc.log`**: the JVM's garbage collection log, for pauses.
- **`kafka-request.log`**, **`kafka-authorizer.log`** and **`log-cleaner.log`**: the request log (warnings only by default), the authorizer's decisions (there is no authorizer here) and the log cleaner's work. They stay small in this lab.

All but `kafkaServer.out` and the GC log roll over every hour, as Kafka's `log4j2.yaml` sets them up: the old content moves to a file named for its hour, such as `server.log.2026-11-15-01`, and a new `server.log` starts. To find a line from earlier in the day, read `server.log*`, not only `server.log`.

## Is it one cluster?

The controllers first. `kafka-metadata-quorum.sh` can reach the quorum through any broker:

```console runnable
$ kafka-metadata-quorum.sh --bootstrap-server localhost:9792 describe --status
ClusterId:              NliiYQPnTl27XHR9kYHiMw
LeaderId:               1
LeaderEpoch:            1
HighWatermark:          26
MaxFollowerLag:         0
MaxFollowerLagTimeMs:   0
CurrentVoters:          [{"id": 1, "endpoints": ["CONTROLLER://localhost:9693"]}, {"id": 2, "endpoints": ["CONTROLLER://localhost:9793"]}, {"id": 3, "endpoints": ["CONTROLLER://localhost:9893"]}]
CurrentObservers:       []
```

`ClusterId` is your `$CID`. Three voters, the three from `controller.quorum.voters`, and one of them, node 1 here, is the leader (the active controller) in `LeaderEpoch` 1, the first election; which node wins it varies from run to run. The voters show no `directoryId`, unlike the course's node in [[kraft-and-the-controller]]: a static quorum knows its voters only by id and endpoint. `CurrentObservers` is empty because every node is a voter; a broker-only node would be listed there. [[kraft-and-the-controller]] read every field.

Then the brokers, as a client sees them:

```console runnable
$ kcat -b localhost:9892 -L
Metadata for all topics (from broker 3: localhost:9892/3):
 3 brokers:
  broker 1 at localhost:9692 (controller)
  broker 2 at localhost:9792
  broker 3 at localhost:9892
 0 topics:
```

Three brokers, each at the address from its `advertised.listeners`. kcat was given node 3's address, and node 3 answered: `from broker 3: localhost:9892/3` is the broker's id, then the address kcat reached it at and the id again. Any of the three could have answered, since every broker holds the whole cluster's metadata. `(controller)` marks the broker the metadata names as controller. In KRaft clients never talk to the real controllers, so a broker fills that field with a random live broker, for older clients; here it happens to be node 1, the active controller too, but that is chance.

Now a topic, with no `--replication-factor` and no `--config`:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9692 --create --topic ledger --partitions 3
Created topic ledger.

$ kafka-topics.sh --bootstrap-server localhost:9692 --describe --topic ledger
Topic: ledger	TopicId: KXxwz2TPQZSXN15Jsfwc1g	PartitionCount: 3	ReplicationFactor: 3	Configs: min.insync.replicas=2
	Topic: ledger	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2,3	Elr: 	LastKnownElr: 
	Topic: ledger	Partition: 1	Leader: 2	Replicas: 2,3,1	Isr: 2,3,1	Elr: 	LastKnownElr: 
	Topic: ledger	Partition: 2	Leader: 3	Replicas: 3,1,2	Isr: 3,1,2	Elr: 	LastKnownElr: 

$ ls -d ~/lab/cluster/n*/data/ledger-*
/home/learner/lab/cluster/n1/data/ledger-0
/home/learner/lab/cluster/n1/data/ledger-1
/home/learner/lab/cluster/n1/data/ledger-2
/home/learner/lab/cluster/n2/data/ledger-0
/home/learner/lab/cluster/n2/data/ledger-1
/home/learner/lab/cluster/n2/data/ledger-2
/home/learner/lab/cluster/n3/data/ledger-0
/home/learner/lab/cluster/n3/data/ledger-1
/home/learner/lab/cluster/n3/data/ledger-2
```

`ReplicationFactor: 3` came from `default.replication.factor`. The leaders are spread one per node, each partition led by the first broker in its replica list, and each node's data folder holds a copy of all three partitions: three partitions times three replicas is nine folders.

`Configs: min.insync.replicas=2` shows although the topic set nothing: `--describe` lists every config that does not come from Kafka's built-in default, and this one comes from the brokers. `min.insync.replicas` is a special case in a cluster that tracks eligible leader replicas. The ELR page says that when the feature is on, "The cluster-level `min.insync.replicas` config will be added if there is not any", with the value in the active controller's own file, and "The alteration of `min.insync.replicas` config at the broker-level is not allowed" ([ELR](https://kafka.apache.org/44/operations/eligible-leader-replicas/)). Set it the same in every node's file, as here, and change it later for the cluster or per topic, never for one broker.

## Stopping them

`kafka-server-stop.sh` with no arguments sends SIGTERM to every Kafka node on the machine. `--node-id=N` picks one by the `node.id` in its config file. Write it with `=`: the script looks only for `--node-id=`, so `--node-id 2` with a space is not seen, and the script stops every node instead:

```console runnable
$ for n in 1 2 3; do kafka-server-stop.sh --node-id=$n; done

$ timeout 60 sh -c 'while pgrep -f "kafka[.]Kafka $HOME/lab/cluster/" >/dev/null; do sleep 1; done' || pkill -KILL -f 'kafka[.]Kafka /home/learner/lab/cluster/'

$ pgrep -fc 'kafka[.]Kafka /home/learner/lab/cluster/'
0
```

SIGTERM starts a **controlled shutdown**: each node asks the active controller to move its leaderships away, flushes its logs, and exits. The last node standing has nowhere to move anything and no quorum left to approve its shutdown. Sometimes it exits within seconds anyway; sometimes it waits five minutes for an approval that never comes, logs `Timed out waiting for the controller to approve controlled shutdown`, and only then exits. The wait gives the three nodes 60 seconds. `timeout` exits with 124 when the time runs out, so only then does `||` run `pkill -KILL`, which ends what is left at once. A lab cluster about to be thrown away loses nothing by it, and a node killed this way recovers its log the next time it starts. `[.]` in the pattern matches a dot but not itself, so `pgrep` does not find its own `sh -c` command line. `pgrep -c` then prints how many processes match: 0, all three are gone.

Bring the course's node back. Its start script starts it as at boot and waits until it answers:

```console runnable
$ /usr/local/lib/sandbox/start.d/kafka

$ kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null && echo up
up
```

The script prints nothing; it returns once the node answers. The check asks the course's node at localhost:9092 for its topic list, throws the list away with `>/dev/null`, and prints `up` only if `kafka-topics.sh` succeeded, which it does only when the node answers. That list holds the course's own topics and none of your cluster's: `ledger` lives in `~/lab/cluster`, on another cluster.

Your cluster's files stay in `~/lab/cluster`: start the same three commands again and it comes back with `ledger` and its data. The reset at the next lesson deletes them.

```mistakes
- **Formatting each node with its own `random-uuid`.** Three cluster IDs make three clusters that refuse to talk to each other. Generate the ID once and pass it to every format.
- **Starting the nodes one by one and waiting for each.** The first waits for a quorum that does not exist yet. Start them all, then wait.
- **Leaving out `LOG_DIR` on a shared machine.** Every node writes into `/opt/kafka/logs`, and their lines are mixed.
- **Copying one config to three nodes and forgetting to change `node.id` or the ports.** The second node fails to bind or is refused for a duplicate id.
- **`kafka-server-stop.sh --node-id 2`, with a space.** The script does not see the option and stops every Kafka node on the machine. Write `--node-id=2`.
- **Mixing `controller.quorum.voters` and `controller.quorum.bootstrap.servers` with `--standalone`.** Pick one kind of quorum; a static one needs neither format flag.
- **Keeping `default.replication.factor=1` on a cluster.** Every topic created without the flag has one copy, and a broker failure loses it.
```

## Practice

```quiz
id: bh-same-id
question: You format three nodes of one cluster. What must be the same on all three?
options:
  - text: The cluster ID given with -t
    correct: true
  - The node.id
  - The directory.id in meta.properties
  - The listeners line
explain: node.id, directory.id and the ports differ per node; the cluster ID is what makes them one cluster.
```

```quiz
id: bh-static
question: The configs set controller.quorum.voters. Which format flag do the nodes need?
options:
  - --standalone on the first node
  - --initial-controllers on every node
  - text: Neither; the voters come from the configuration
    correct: true
  - --no-initial-controllers on every node
explain: The flags seed a dynamic quorum. A static quorum is formatted with -t and -c only.
```

```quiz
id: bh-order
question: Why start all three nodes before waiting for any of them?
options:
  - Kafka refuses to start nodes one minute apart
  - text: A controller needs a majority of the voters to elect a leader, and a broker needs a leader to register with
    correct: true
  - The cluster ID is assigned at the first start
  - LOG_DIR is shared until all three run
explain: One node alone cannot form a quorum of three.
```

```quiz
id: bh-logdir
question: What does LOG_DIR change?
options:
  - Where partitions are stored
  - Where the metadata log is stored
  - text: Where the node writes server.log, controller.log and its other log files
    correct: true
  - Where kafka-storage.sh writes meta.properties
explain: Partitions and the metadata log go to log.dirs.
```

```quiz
id: bh-default-rf
question: A topic is created on this cluster with --partitions 3 and nothing else. How many replicas does each partition get?
options:
  - "1"
  - text: "3"
    correct: true
  - "2"
  - It depends on how many nodes are up
explain: default.replication.factor=3 in the brokers' files. Out of the box it is 1.
```

```command
id: bh-cmd-stop
question: Stop only the node whose node.id is 2, with Kafka's stop script.
accept:
  - kafka-server-stop.sh --node-id=2
pattern: '^kafka-server-stop\.sh --node-id=2$'
placeholder: kafka-server-stop.sh …
```

```task
id: bh-build
title: Build and stop the cluster
goal: |
  Build the cluster of this lesson in `~/lab/cluster`: stop the course's node, write the three configs (nodes 1 to 3, brokers 9692, 9792, 9892, controllers 9693, 9793, 9893, the static quorum, `default.replication.factor=3`, `min.insync.replicas=2`), format all three with one new cluster ID, start them with a 192 MB heap and `LOG_DIR` set to each node's `logs` folder, and wait until all three have started. While they run, save `kafka-metadata-quorum.sh ... describe --status` to `~/lab/cluster/quorum.txt` and create the topic `ledger` with 3 partitions. Then stop the three nodes and start the course's node again.
setup: |
  @include shared/cluster.sh
  hand_down
  rm -rf /home/learner/lab/cluster
  labdir cluster
  default_up
folder: /home/learner/lab/cluster
hints:
  - "The lesson's `for` loop writes all three configs. Format with one `CID=$(kafka-storage.sh random-uuid)` and three `kafka-storage.sh format -t $CID -c ...`."
  - "Start all three with `-daemon` before waiting for `Kafka Server started` in each `server.log`."
  - "Stop with `kafka-server-stop.sh --node-id=N`, wait until `pgrep` finds none, ending what is left after 60 seconds with `pkill -KILL`, then run `/usr/local/lib/sandbox/start.d/kafka`."
checks:
  - name: three configs for nodes 1 to 3 on the right ports
    run: |
      for n in 1 2 3; do grep -x "node.id=$n" ~/lab/cluster/n$n/server.properties; grep '^listeners=' ~/lab/cluster/n$n/server.properties; done
    expect: |
      node.id=1
      listeners=PLAINTEXT://localhost:9692,CONTROLLER://localhost:9693
      node.id=2
      listeners=PLAINTEXT://localhost:9792,CONTROLLER://localhost:9793
      node.id=3
      listeners=PLAINTEXT://localhost:9892,CONTROLLER://localhost:9893
  - name: all three formatted with one cluster ID
    run: grep -h '^cluster.id=' ~/lab/cluster/n1/data/meta.properties ~/lab/cluster/n2/data/meta.properties ~/lab/cluster/n3/data/meta.properties | sort -u | wc -l
    expect: "1"
  - name: every node started
    run: for n in 1 2 3; do cat ~/lab/cluster/n$n/logs/server.log* 2>/dev/null | grep -q 'Kafka Server started' && echo started; done
    expect: |
      started
      started
      started
  - name: quorum.txt shows the three voters
    run: grep -o 'CONTROLLER://localhost:9[0-9]93' ~/lab/cluster/quorum.txt | sort
    expect: |
      CONTROLLER://localhost:9693
      CONTROLLER://localhost:9793
      CONTROLLER://localhost:9893
  - name: every node holds the three ledger partitions
    run: ls -d ~/lab/cluster/n*/data/ledger-* | wc -l
    expect: "9"
  - name: the hand-built nodes are stopped
    run: pgrep -fc 'kafka[.]Kafka /home/learner/lab/cluster/'
    expect: "0"
  - name: the course's node answers again
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null 2>&1 && echo up
    expect: up
    within: 60
solution: |
  pkill -f 'kafka\.Kafka /etc/kafka/server.properties'
  w=0; while pgrep -f 'kafka\.Kafka /etc/kafka/server.properties' >/dev/null && [ $w -lt 60 ]; do w=$((w+1)); sleep 1; done
  for n in 1 2 3; do p=$((9592 + n * 100)); mkdir -p ~/lab/cluster/n$n/data ~/lab/cluster/n$n/logs; printf '%s\n' "process.roles=broker,controller" "node.id=$n" "controller.quorum.voters=1@localhost:9693,2@localhost:9793,3@localhost:9893" "listeners=PLAINTEXT://localhost:$p,CONTROLLER://localhost:$((p + 1))" "advertised.listeners=PLAINTEXT://localhost:$p" "controller.listener.names=CONTROLLER" "listener.security.protocol.map=CONTROLLER:PLAINTEXT,PLAINTEXT:PLAINTEXT" "inter.broker.listener.name=PLAINTEXT" "log.dirs=$HOME/lab/cluster/n$n/data" "default.replication.factor=3" "min.insync.replicas=2" > ~/lab/cluster/n$n/server.properties; done
  CID=$(kafka-storage.sh random-uuid)
  for n in 1 2 3; do kafka-storage.sh format -t $CID -c ~/lab/cluster/n$n/server.properties >/dev/null; done
  for n in 1 2 3; do KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" LOG_DIR=$HOME/lab/cluster/n$n/logs kafka-server-start.sh -daemon ~/lab/cluster/n$n/server.properties; done
  for n in 1 2 3; do timeout 120 sh -c "until grep -q 'Kafka Server started' $HOME/lab/cluster/n$n/logs/server.log 2>/dev/null; do sleep 1; done"; done
  kafka-metadata-quorum.sh --bootstrap-server localhost:9692 describe --status > ~/lab/cluster/quorum.txt
  kafka-topics.sh --bootstrap-server localhost:9692 --create --topic ledger --partitions 3
  timeout 60 sh -c 'until [ "$(ls -d $HOME/lab/cluster/n*/data/ledger-* 2>/dev/null | wc -l)" -eq 9 ]; do sleep 1; done'
  for n in 1 2 3; do kafka-server-stop.sh --node-id=$n; done
  timeout 60 sh -c 'while pgrep -f "kafka[.]Kafka $HOME/lab/cluster/" >/dev/null; do sleep 1; done' || pkill -KILL -f 'kafka[.]Kafka /home/learner/lab/cluster/'
  /usr/local/lib/sandbox/start.d/kafka
```

```task
id: bh-stray
title: A node from another cluster
goal: |
  Someone formatted the three nodes in `~/lab/fix` (the same configs as this lesson's, in `~/lab/fix/n1` to `n3`), but node 3 with a cluster ID of its own, so it would refuse to join. Find the ID nodes 1 and 2 share, and format node 3 again with it. Do not start the nodes, and do not touch nodes 1 and 2.
setup: |
  @include shared/cluster.sh
  hand_down
  rm -rf /home/learner/lab/fix
  hand_configs /home/learner/lab/fix
  a=$(kafka-storage.sh random-uuid)
  kafka-storage.sh format -t "$a" -c /home/learner/lab/fix/n1/server.properties >/dev/null
  kafka-storage.sh format -t "$a" -c /home/learner/lab/fix/n2/server.properties >/dev/null
  kafka-storage.sh format -t "$(kafka-storage.sh random-uuid)" -c /home/learner/lab/fix/n3/server.properties >/dev/null
  cp /home/learner/lab/fix/n1/data/meta.properties /home/learner/lab/fix/.n1-before
folder: /home/learner/lab/fix
hints:
  - "`grep cluster.id ~/lab/fix/n*/data/meta.properties` shows the three IDs."
  - "`format` refuses a directory that is already formatted. Empty node 3's `data` folder first: `rm -rf ~/lab/fix/n3/data/*`."
  - "`kafka-storage.sh format -t <the shared ID> -c ~/lab/fix/n3/server.properties`"
checks:
  - name: all three have one cluster ID
    run: grep -h '^cluster.id=' /home/learner/lab/fix/n1/data/meta.properties /home/learner/lab/fix/n2/data/meta.properties /home/learner/lab/fix/n3/data/meta.properties | sort -u | wc -l
    expect: "1"
  - name: node 3's directory says node.id=3
    run: grep -x 'node.id=3' /home/learner/lab/fix/n3/data/meta.properties
    expect: node.id=3
  - name: node 1 was not reformatted
    run: grep -h -e '^cluster.id=' -e '^directory.id=' /home/learner/lab/fix/.n1-before /home/learner/lab/fix/n1/data/meta.properties | sort | uniq -u | wc -l
    expect: "0"
  - name: no node in ~/lab/fix runs
    run: pgrep -fc 'kafka[.]Kafka /home/learner/lab/fix/'
    expect: "0"
solution: |
  grep -h '^cluster.id=' ~/lab/fix/n*/data/meta.properties
  CID=$(sed -n 's/^cluster.id=//p' ~/lab/fix/n1/data/meta.properties)
  rm -rf ~/lab/fix/n3/data/*
  kafka-storage.sh format -t $CID -c ~/lab/fix/n3/server.properties
```
