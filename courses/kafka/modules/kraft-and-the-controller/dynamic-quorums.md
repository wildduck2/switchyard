---
id: dynamic-quorums
title: Dynamic quorums
summary: "Since KIP-853 the voters of a KRaft quorum live in the metadata log, not in every node's config, so controllers can be added and removed while the cluster runs. Start a controller-only node next to the lab's node, watch it follow the log as an observer, make it a voter with add-controller, take it out again with remove-controller, and unregister it. Then see why klab's three-node cluster still uses the older static form."
minutes: 40
objectives:
  - Tell a dynamic quorum (`kraft.version` 1, `controller.quorum.bootstrap.servers`) from a static one (`kraft.version` 0, `controller.quorum.voters`)
  - Format a new controller with `--no-initial-controllers` and start it as an observer
  - Add it with `kafka-metadata-quorum.sh add-controller` and find the new `KRaftVoters` record in the log
  - Remove it with `remove-controller` before stopping it, and unregister it with `kafka-cluster.sh unregister-controller`
  - Explain why a voter is identified by id and directory ID, and how a static quorum is upgraded to a dynamic one
sources:
  - title: "KRaft: controller membership changes"
    url: https://kafka.apache.org/44/operations/kraft/
  - title: "KIP-853: KRaft controller membership changes"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-853%3A+KRaft+Controller+Membership+Changes
  - title: "MetadataQuorumCommand.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/MetadataQuorumCommand.java
  - title: "ClusterTool.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/ClusterTool.java
  - title: "Broker configs: controller.quorum.voters and controller.quorum.bootstrap.servers"
    url: https://kafka.apache.org/44/configuration/broker-configs/
---

## Why the voters moved into the log

In a static quorum every node's config lists every controller, `controller.quorum.voters=1@host1:9093,2@host2:9093,3@host3:9093`. KIP-853 describes what changing that meant: the operator "would have to shutdown all of the controllers nodes and manually make changes to the on-disk state" ([KIP-853](https://cwiki.apache.org/confluence/display/KAFKA/KIP-853%3A+KRaft+Controller+Membership+Changes)). Replacing one controller with a dead disk was a cluster-wide outage.

KIP-853, in Kafka since 3.9, stores the set of voters in the metadata log instead, as `KRaftVoters` control records, the ones [[installing-kafka]] decoded from the zero checkpoint. A change of voters is a record like any other: the leader appends it, a majority commits it, everyone follows. Nodes no longer need the full list; they need a way in:

- **`controller.quorum.bootstrap.servers`**: `host:port` entries of some controllers, like a client's `bootstrap.servers`. A node contacts one, learns who leads and who the voters are from the log, and carries on from there. The docs say it "need not contain all the controllers, but it should contain as many as possible" ([KRaft](https://kafka.apache.org/44/operations/kraft/)).
- **`controller.quorum.voters`** must *not* be set. The broker configs page calls it "the old way of defining membership for controller quorums".

The quorum is dynamic when the node was formatted with `--standalone`, `--initial-controllers` or `--no-initial-controllers` and without `controller.quorum.voters`. You can tell by the `kraft.version` feature: 1 is dynamic, 0 (or absent) is static.

```console runnable
$ kafka-features.sh --bootstrap-controller localhost:9093 describe | grep kraft.version
Feature: kraft.version                             SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 1                Epoch: 11
```

The lab's node is dynamic: it was formatted with `--standalone`, as the only voter.

### Voters have two ids

In a dynamic quorum a voter is the pair **(node id, directory ID)**, the `directory.id` that formatting wrote into `meta.properties`. The pair matters when a disk dies: the controller comes back with the same node id on a new, freshly formatted disk, so a new directory ID, and with an empty log. If it were let in as the old voter, it could vote as though it had records it has lost, and a committed record could vanish. As a new pair it is just a new replica, an observer, until an operator adds it and removes the old pair ([KIP-853](https://cwiki.apache.org/confluence/display/KAFKA/KIP-853%3A+KRaft+Controller+Membership+Changes)). That is also why `remove-controller` asks for both.

### One change at a time

A voter change moves the quorum from one set to another, and the two sets' majorities must overlap, or two leaders could be elected, one by each. KIP-853 keeps that safe by allowing one voter added or removed at a time: any majority of the new set then shares a voter with any majority of the old one. To go from one controller to three, add one, then the next.

## Adding a controller to the lab's quorum

You will start **node 2**, a controller and nothing else, beside the lab's node 1, on port 9593. Its config:

```sh runnable
mkdir -p ~/lab/c2
cat > ~/lab/c2/controller.properties <<'EOF'
process.roles=controller
node.id=2
listeners=CONTROLLER://localhost:9593
controller.listener.names=CONTROLLER
listener.security.protocol.map=CONTROLLER:PLAINTEXT
controller.quorum.bootstrap.servers=localhost:9093
log.dirs=/home/learner/lab/c2/data
EOF
```

- **`process.roles=controller`**: a dedicated controller, no broker. It has no client listener at all.
- **`node.id=2`**: unique in the cluster, which uses one numbering for brokers and controllers.
- **`listeners=CONTROLLER://localhost:9593`** and **`controller.listener.names=CONTROLLER`**: its only listener, for Raft traffic and for tools that use `--bootstrap-controller`. The **`listener.security.protocol.map`** line says that listener is plaintext.
- **`controller.quorum.bootstrap.servers=localhost:9093`**: the lab node's controller, the way into the quorum.
- **`log.dirs`**: where its metadata log goes.

It must join the lab's cluster, so it is formatted with the lab's cluster ID, and as a controller that is not one of the initial voters:

```console runnable
$ CID=$(kafka-cluster.sh cluster-id --bootstrap-server localhost:9092 | sed -n 's/^Cluster ID: //p')

$ kafka-storage.sh format --no-initial-controllers -t $CID -c ~/lab/c2/controller.properties
Bootstrap metadata: BootstrapMetadata(records=[ApiMessageAndVersion(FeatureLevelRecord(name='metadata.version', featureLevel=33) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='eligible.leader.replicas.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='group.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='share.version', featureLevel=2) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='streams.version', featureLevel=1) at version 0), ApiMessageAndVersion(FeatureLevelRecord(name='transaction.version', featureLevel=2) at version 0)], metadataVersionLevel=33, source=format command)
Formatting metadata directory /home/learner/lab/c2/data with metadata.version 4.4-IV2.
```

`sed -n 's/^Cluster ID: //p'` keeps the ID from `kafka-cluster.sh cluster-id`'s line. `--no-initial-controllers` is the third dynamic-quorum flag of [[installing-kafka]]: it writes `meta.properties` with a new directory ID and no voter set, so the node learns the voters from the leader.

The `Bootstrap metadata` line lists the records the format prepared: the levels of `metadata.version` (33, which is 4.4-IV2) and of the five other features, the same six the first lesson found in the lab node's log. Only the first controller of a brand-new cluster ever applies them; node 2 joins a cluster that already has its levels in the log. The last line says `metadata directory`, without `voter`: node 2 is not a voter yet.

Start it with a small heap and wait for its start line. The `timeout 90` gives up after a minute and a half, so a node that never starts cannot hang the terminal:

```sh runnable
KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" LOG_DIR=$HOME/lab/c2/logs kafka-server-start.sh -daemon $HOME/lab/c2/controller.properties
timeout 90 sh -c 'until grep -q "Kafka Server started" $HOME/lab/c2/logs/server.log 2>/dev/null; do sleep 1; done' && echo ready
```

It found the leader through 9093 and fetched the log. It is a member of the cluster but not of the quorum:

```console runnable
$ kafka-metadata-quorum.sh --bootstrap-controller localhost:9093 describe --replication
NodeId	DirectoryId           	LogEndOffset	Lag	LastFetchTimestamp	LastCaughtUpTimestamp	Status  	
1     	32v5z0ITSK6SjkK6bzEi7Q	40          	0  	1794704940708     	1794704940708        	Leader  	
2     	9z6BUe1C4Ju5YLwvFh7-bg	39          	1  	1794704940697     	1794704940222        	Observer	

$ kafka-cluster.sh list-endpoints --bootstrap-controller localhost:9093
ID         HOST      PORT       RACK       ENDPOINT_TYPE  
1          localhost 9093       null       controller     
2          localhost 9593       null       controller     
```

Node 2 is an **observer**: it fetches, but it does not vote. Its `Lag` of 1 means it was one record behind at that instant: the leader writes a NoOp twice a second, and a replica trails each new record until its next fetch. Ask again and it is often 0; caught up means a lag that stays at 0 or near it. Without `--human-readable` the two timestamps are plain milliseconds since 1970. Node 2 has registered as a controller, so `list-endpoints` through the controller port shows it. The docs' order is exactly this: start the new controller, watch `describe --replication` until it has caught up, then add it.

### add-controller

```console runnable
$ kafka-metadata-quorum.sh --command-config ~/lab/c2/controller.properties --bootstrap-controller localhost:9093 add-controller
Added controller 2 with directory id 9z6BUe1C4Ju5YLwvFh7-bg and endpoints: CONTROLLER://localhost:9593
```

- **`--command-config ~/lab/c2/controller.properties`**: here it is not only the admin client's settings. `add-controller` reads the *new* controller's config from it: its `node.id`, its controller listeners, and the directory ID from the `meta.properties` in its metadata directory, `metadata.log.dir` or else the first `log.dirs` entry. The docs: "The `--command-config` needs to point to the to-be-added controller's configuration file." That is why the tool runs on the new controller's machine. Any client settings the cluster needs, such as TLS, go in the same file.
- **`--bootstrap-controller localhost:9093`**: a controller already in the quorum. `--bootstrap-server` with a broker works too.
- **`--dry-run`** would print what it would do and stop.

The answer names the pair that was added and its endpoint. The quorum now has two voters:

```console runnable
$ kafka-metadata-quorum.sh --bootstrap-controller localhost:9093 describe --status | grep -E '^(LeaderId|CurrentVoters|CurrentObservers)'
LeaderId:               1
CurrentVoters:          [{"id": 1, "directoryId": "32v5z0ITSK6SjkK6bzEi7Q", "endpoints": ["CONTROLLER://localhost:9093"]}, {"id": 2, "directoryId": "9z6BUe1C4Ju5YLwvFh7-bg", "endpoints": ["CONTROLLER://localhost:9593"]}]
CurrentObservers:       []

$ kafka-dump-log.sh --cluster-metadata-decoder --files /var/lib/kafka/data/__cluster_metadata-0/00000000000000000000.log | grep -o 'KRaftVoters {.*' | tail -1
KRaftVoters {"version":0,"voters":[{"voterId":1,"voterDirectoryId":"32v5z0ITSK6SjkK6bzEi7Q","endpoints":[{"name":"CONTROLLER","host":"localhost","port":9093}],"kRaftVersionFeature":{"minSupportedVersion":0,"maxSupportedVersion":1}},{"voterId":2,"voterDirectoryId":"9z6BUe1C4Ju5YLwvFh7-bg","endpoints":[{"name":"CONTROLLER","host":"localhost","port":9593}],"kRaftVersionFeature":{"minSupportedVersion":0,"maxSupportedVersion":1}}]}
```

The change is a `KRaftVoters` control record in the live log, the full new set, both pairs with their endpoints and the `kraft.version` range each supports. Every node that follows the log, broker or controller, now knows node 2 is a voter, and none of their configs changed.

**Two voters is worse than one.** A majority of two is two: if either node stops now, the quorum cannot commit anything, and the lab's node stops accepting topic changes. Real clusters go from one to three, adding the second and third back to back, and never stay at an even number. Here, take node 2 out again before it is ever stopped.

### remove-controller, then stop, then unregister

`remove-controller` takes the pair: the id and the directory ID, which is in node 2's `meta.properties`:

```console runnable
$ D=$(sed -n 's/^directory.id=//p' ~/lab/c2/data/meta.properties)

$ kafka-metadata-quorum.sh --bootstrap-controller localhost:9093 remove-controller --controller-id 2 --controller-directory-id $D
Removed KRaft controller 2 with directory id 9z6BUe1C4Ju5YLwvFh7-bg

$ kafka-metadata-quorum.sh --bootstrap-controller localhost:9093 describe --replication
NodeId	DirectoryId           	LogEndOffset	Lag	LastFetchTimestamp	LastCaughtUpTimestamp	Status  	
1     	32v5z0ITSK6SjkK6bzEi7Q	57          	0  	1794704948494     	1794704948494        	Leader  	
2     	9z6BUe1C4Ju5YLwvFh7-bg	57          	0  	1794704948213     	1794704948213        	Observer	
```

`--controller-id` (`-i`) and `--controller-directory-id` (`-d`) name the voter; `--dry-run` would only print. Node 2 is an observer again, still fetching. The docs' rule: "Use the remove-controller command before shutting down the controller to have it removed from the quorum first", so the quorum never counts a dead voter. Now it is safe to stop it. `kafka-server-stop.sh` prints nothing when it finds the process, and the `timeout 60` loop waits for it to go, giving up after a minute:

```console runnable
$ kafka-server-stop.sh --node-id=2

$ timeout 60 sh -c 'while pgrep -f "lab/[c]2/controller.properties" >/dev/null; do sleep 1; done' && echo stopped
stopped

$ kafka-cluster.sh unregister-controller --bootstrap-controller localhost:9093 --id 2
Controller 2 is no longer registered.

$ kafka-cluster.sh list-endpoints --bootstrap-controller localhost:9093
ID         HOST      PORT       RACK       ENDPOINT_TYPE  
1          localhost 9093       null       controller     
```

Leaving the quorum and leaving the cluster are two steps. `remove-controller` took node 2 out of the voters; its **registration**, the `REGISTER_CONTROLLER_RECORD` it wrote at start, stays until `unregister-controller` (new in 4.4) writes an `UNREGISTER_CONTROLLER_RECORD`. The docs: "The controller must be removed from the voter set (and should be shut down) first", because "a running controller will re-register itself". `remove-controller --unregister` does both steps in one command, printing an `Unregistered KRaft controller` line after the removal. A controller that still runs registers itself again, so the unregistration only sticks for one that is already stopped; for a running one, the three steps above are the safe order.

`kafka-server-stop.sh --node-id=2` stopped only node 2. `--process-role=controller` would also have found it, and only it: the lab's node has the roles `broker,controller`, and the script compares the whole value.

### Controllers that join on their own

`controller.quorum.auto.join.enable` (default `false`) lets a controller that starts as an observer add itself to the voters, without `add-controller` ([KIP-853](https://cwiki.apache.org/confluence/display/KAFKA/KIP-853%3A+KRaft+Controller+Membership+Changes)). KIP-853's example: format controller 1 with `--standalone` and the other two as non-voters (in 4.4 that takes `--no-initial-controllers`), set auto-join on all three, and start them; controllers 2 and 3 join one after the other. It saves a step at cluster creation and in automated replacements, at the cost of membership changing without an operator deciding. It also turns the removal order around: a removed controller that still runs would add itself back, so with auto-join on, KIP-853 says "the controller must be stopped before removing the controller with `kafka-metadata-quorum remove-controller`."

## Static quorums, and klab's choice

The static form still works in 4.4 and is what `klab cluster` uses: `controller.quorum.voters=1@localhost:9093,2@localhost:9193,3@localhost:9293` in all three configs, and `kafka-storage.sh format` with no quorum flag, which the previous lesson read as `kraft.version` 0. Why not dynamic?

- **Three voters at once, from one script.** A dynamic cluster of three starts either from one `--standalone` voter plus two `add-controller` calls, one at a time, each after the newcomer has caught up, or from `--initial-controllers 1@localhost:9093:<dir-id>,2@...,3@...`, which needs a directory ID generated up front for each node and the same list on all three. The static list is one line, and every lesson's cluster comes up in one step.
- **The cluster is thrown away.** `klab stop` deletes it; no lesson changes its controllers, which is the one thing a dynamic quorum is for. This lesson did that on the lab's node instead.
- **It is the form older clusters run.** Clusters created before 3.9 started static, and so did those migrated from ZooKeeper on 3.8 or earlier. Meeting one is part of the job.

Upgrading a static cluster to dynamic has been possible since 4.1, in two steps ([KRaft](https://kafka.apache.org/44/operations/kraft/)):

```text
bin/kafka-features.sh --bootstrap-server localhost:9092 upgrade --feature kraft.version=1
```

Raise `kraft.version` to 1, which writes the current voters into the log, then on every node, controllers and brokers, replace `controller.quorum.voters` with `controller.quorum.bootstrap.servers`, restarting them one at a time. `upgrade --release-version 4.1` (or later) raises every feature at once, `kraft.version` among them. Before 4.1 a static cluster stayed static. The docs describe no way back from 1 to 0, so treat the upgrade as one-way.

```mistakes
- **Setting both controller.quorum.voters and controller.quorum.bootstrap.servers.** The voters line makes the quorum static; for a dynamic one leave it out.
- **Stopping a voter before remove-controller.** The quorum keeps counting it; with two voters left, one stopped node blocks every change.
- **Leaving a quorum at two or four voters.** An even count adds a node to lose without adding a failure it survives.
- **Running add-controller with the wrong --command-config.** It reads the new controller's id, listeners and directory from that file; point it at the new node's own config.
- **Reformatting a failed controller and expecting it back as the same voter.** It has a new directory ID; add the new pair, then remove the old one.
- **Unregistering a controller that still runs.** It registers again; remove it, stop it, then unregister.
```

## Practice

```quiz
id: dq-tell
question: How do you tell whether a cluster's quorum is dynamic?
options:
  - "`process.roles` contains controller"
  - text: "`kafka-features.sh describe` shows kraft.version finalized at 1 or higher"
    correct: true
  - The cluster has three controllers
  - "`describe --status` shows a leader"
explain: 0, or no kraft.version line, means static.
```

```quiz
id: dq-pair
question: Why does `remove-controller` need the directory ID as well as the controller id?
options:
  - For logging only
  - text: A voter is the pair of node id and directory ID, so a controller reformatted on a new disk is a different replica from the voter it replaces
    correct: true
  - Directory IDs are shorter
  - Because static quorums need it
explain: The old pair might have records the new disk lost.
```

```quiz
id: dq-order
question: You are retiring controller 3 of a dynamic quorum of three. In which order?
options:
  - Stop it, then remove-controller, then unregister-controller
  - text: remove-controller, then stop it, then unregister-controller
    correct: true
  - unregister-controller, then remove-controller, then stop it
  - Stop it; the quorum removes it after a timeout
explain: Removed before it is stopped, and unregistered once it can no longer register again.
```

```quiz
id: dq-format
question: How is a new controller that will join an existing dynamic quorum formatted?
options:
  - "`--standalone`"
  - "`--initial-controllers` with the current voters"
  - text: "`--no-initial-controllers`"
    correct: true
  - With no flags and `controller.quorum.voters`
explain: It starts as an observer and is added with add-controller.
```

```quiz
id: dq-two
question: A dynamic quorum has just gone from one voter to two. What is true right now?
options:
  - It survives one failure
  - text: It survives none; a majority of two is two, so either voter stopping blocks every metadata change
    correct: true
  - It survives two
  - It no longer needs a majority
explain: Add the third voter next, or remove the second.
```

```task
id: dq-add-remove
title: In and out of the quorum
goal: |
  Node 2, a controller-only node configured in `/home/learner/lab/c2/controller.properties`, runs as an observer of the lab's quorum. Add it as a voter and save what `add-controller` prints (stdout) to `/home/learner/lab/c2/added.txt`. Then remove it from the voters and save what `remove-controller` prints to `/home/learner/lab/c2/removed.txt`. Leave node 2 running as an observer.
setup: |
  @include shared/c2.sh
  c2_observer
  rm -f /home/learner/lab/c2/added.txt /home/learner/lab/c2/removed.txt
folder: /home/learner/lab/c2
hints:
  - "`kafka-metadata-quorum.sh --command-config ~/lab/c2/controller.properties --bootstrap-controller localhost:9093 add-controller`"
  - "Node 2's directory ID is `directory.id` in `~/lab/c2/data/meta.properties`."
  - "`remove-controller --controller-id 2 --controller-directory-id <id>`"
checks:
  - name: added.txt says controller 2 was added
    run: grep -o 'Added controller 2 with directory id [A-Za-z0-9_-]*' /home/learner/lab/c2/added.txt | wc -l | tr -d ' '
    expect: "1"
  - name: removed.txt says controller 2 was removed, with the same directory id
    run: |
      a=$(grep -o 'Added controller 2 with directory id [A-Za-z0-9_-]*' /home/learner/lab/c2/added.txt | awk '{print $NF}')
      r=$(grep -o 'Removed KRaft controller 2 with directory id [A-Za-z0-9_-]*' /home/learner/lab/c2/removed.txt | awk '{print $NF}')
      [ -n "$a" ] && [ "$a" = "$r" ] && echo same || echo "added: $a, removed: $r"
    expect: same
  - name: node 1 is the only voter again
    run: |
      kafka-metadata-quorum.sh --bootstrap-controller localhost:9093 describe --status 2>/dev/null | grep '^CurrentVoters:' | grep -o '"id": [0-9]*'
    expect: '"id": 1'
  - name: node 2 still runs, as an observer
    run: kafka-metadata-quorum.sh --bootstrap-controller localhost:9093 describe --replication 2>/dev/null | awk '$1 == 2 {print $NF}'
    expect: Observer
    within: 30
solution: |
  kafka-metadata-quorum.sh --command-config ~/lab/c2/controller.properties --bootstrap-controller localhost:9093 add-controller > ~/lab/c2/added.txt
  kafka-metadata-quorum.sh --bootstrap-controller localhost:9093 remove-controller --controller-id 2 --controller-directory-id $(sed -n 's/^directory.id=//p' ~/lab/c2/data/meta.properties) > ~/lab/c2/removed.txt
```
