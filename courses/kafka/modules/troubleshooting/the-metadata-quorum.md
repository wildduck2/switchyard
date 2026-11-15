---
id: the-metadata-quorum
title: The metadata quorum and the controller
summary: "A node that cannot join its cluster is an incident of the metadata side. Rebuild node 3 of the cluster after a pretend disk replacement with the wrong cluster ID, and work it: the process runs but never reports started, its partitions stay under-replicated, the quorum tool shows its log frozen, its server.log is full of INCONSISTENT_CLUSTER_ID, and meta.properties holds the proof. Fix it with the right format, watch it catch up, and learn the other quorum failures: a wrong controller.quorum.voters, a lost majority, and fencing."
minutes: 40
objectives:
  - "Recognise a node that runs but has not joined: no \"Kafka Server started\", out of every ISR, left out of the metadata clients get"
  - Read a voter's health with `kafka-metadata-quorum.sh describe --status` and `describe --replication`
  - Find a cluster ID mismatch from `meta.properties`, `kafka-storage.sh info` and the node's log, and fix it with `kafka-storage.sh format`
  - See `kafka-storage.sh format` refuse a directory formatted for another cluster with `Invalid cluster.id`
  - Describe what a wrong `controller.quorum.voters`, a lost majority and a fenced broker look like, and where each shows
sources:
  - title: "KRaft: debugging, the metadata quorum tool, provisioning"
    url: https://kafka.apache.org/44/operations/kraft/
  - title: "Monitoring: KRaft monitoring metrics"
    url: https://kafka.apache.org/44/operations/monitoring/
  - title: "Broker configs: controller.quorum.voters, controller.quorum.bootstrap.servers, broker.session.timeout.ms"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "KafkaRaftClient.java in Kafka 4.4 (cluster ID checks on every quorum request)"
    url: https://github.com/apache/kafka/blob/4.4/raft/src/main/java/org/apache/kafka/raft/KafkaRaftClient.java
resources:
  - title: "KIP-853: KRaft controller membership changes"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-853%3A+KRaft+Controller+Membership+Changes
    kind: spec
    note: Why a dynamic quorum tracks each voter's directory ID, and the safe way to replace a controller's disk.
---

## The cluster ID

Every directory a Kafka node uses is formatted with `kafka-storage.sh format`, which writes a `meta.properties` holding the node's id and the **cluster ID**. "This cluster ID must be used when formatting each server in the cluster" ([KRaft](https://kafka.apache.org/44/operations/kraft/)), and every request between controllers carries it: the 4.4 Raft client checks it on every Vote, BeginQuorumEpoch, EndQuorumEpoch, Fetch and FetchSnapshot request, and on the AddVoter, RemoveVoter and UpdateVoter requests of a dynamic quorum, and answers a request from another cluster with **`INCONSISTENT_CLUSTER_ID`**, doing nothing else with it. It is what stops two clusters' nodes from mixing their metadata when someone points one at the other by mistake.

The usual way it goes wrong: a disk is replaced, or a node rebuilt from scratch, and whoever formats it generates a new ID with `kafka-storage.sh random-uuid` instead of reusing the cluster's. Kafka used to format a directory automatically on first start, and stopped doing so because that "can sometimes obscure an error condition"; a wrong format is now an explicit step someone took.

```console runnable
$ mkdir -p ~/lab/quorum
```

## The drill

The three-node cluster and a topic that lives on every node:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 3 --replication-factor 3
Created topic orders.

$ seq 1 30 | kcat -b localhost:9092 -P -t orders
```

Node 3's disk "fails" and is replaced: stop it, wipe its data, and format it again, the wrong way, with a fresh ID:

```console runnable
$ klab kill 3
node 3 stopped

$ rm -rf /var/lib/klab/n3/data

$ kafka-storage.sh format -t "$(kafka-storage.sh random-uuid)" -c /var/lib/klab/n3/server.properties | grep -v '^Bootstrap metadata'
Formatting metadata directory /var/lib/klab/n3/data with metadata.version 4.4-IV2.
```

klab's nodes list their voters in `controller.quorum.voters`, a static quorum, so `format` needs no quorum flag here, and the line says `metadata directory`. Start it the way `klab start` would, but by hand: `klab start` waits for the node to report it started, for two minutes, and this one never will.

```console runnable
$ LOG_DIR=/var/lib/klab/n3/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" kafka-server-start.sh -daemon /var/lib/klab/n3/server.properties

$ date -u +%T
03:22:38
```

## Symptoms

Someone reports that node 3 "is up but does nothing". The process is there:

```console runnable
$ klab status
cluster node 1: localhost:9092
cluster node 2: localhost:9192
cluster node 3: localhost:9292

$ sleep 20; kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders --under-replicated-partitions
	Topic: orders	Partition: 0	Leader: 1	Replicas: 3,1,2	Isr: 1,2	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 1	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 2	Leader: 2	Replicas: 2,3,1	Isr: 2,1	Elr: 	LastKnownElr: 
```

`klab status` only looks for the process. Twenty seconds is far longer than an empty node needs to rejoin, and every partition is still missing replica 3. A restart would not change it, which is the point to stop and gather evidence.

## Evidence

**Is the node running as a broker?** A broker that has joined logs `Kafka Server started` in its `server.log`. Count the ones since the last start (the logs directory survived the wipe, so earlier starts are in it too):

```console runnable
$ awk '/Kafka Server started/ {n++} /KafkaServer id=3\] starting|Starting controller/ {n=0} END {print n+0}' /var/lib/klab/n3/logs/server.log
0

$ kcat -b localhost:9092 -L -m 5 | sed -n '2,5p'
 2 brokers:
  broker 1 at localhost:9092
  broker 2 at localhost:9192 (controller)
 1 topics:
```

The `awk` program counts `Kafka Server started` lines and resets the count at each line that marks the start of a startup, so it prints the starts since the last one: none. And the cluster does not list broker 3 to clients: it never registered, or registered and was never unfenced. kcat marks broker 2 `(controller)` though the quorum's leader is node 1, as the next command shows: in KRaft the metadata answer names a random live broker as its controller, since clients send their admin requests to any broker, which forwards them.

**What does the quorum see?** Ask the controllers, through the two that work:

```console runnable
$ kafka-metadata-quorum.sh --bootstrap-controller localhost:9093,localhost:9193 describe --status
ClusterId:              osq8spVvTQyHIRc97fls3g
LeaderId:               1
LeaderEpoch:            1
HighWatermark:          94
MaxFollowerLag:         53
MaxFollowerLagTimeMs:   26141
CurrentVoters:          [{"id": 1, "endpoints": ["CONTROLLER://localhost:9093"]}, {"id": 2, "endpoints": ["CONTROLLER://localhost:9193"]}, {"id": 3, "endpoints": ["CONTROLLER://localhost:9293"]}]
CurrentObservers:       []

$ kafka-metadata-quorum.sh --bootstrap-controller localhost:9093,localhost:9193 describe --replication --human-readable
NodeId	DirectoryId           	LogEndOffset	Lag	LastFetchTimestamp	LastCaughtUpTimestamp	Status  	
1     	AAAAAAAAAAAAAAAAAAAAAA	96          	0  	4 ms ago          	4 ms ago             	Leader  	
2     	AAAAAAAAAAAAAAAAAAAAAA	96          	0  	419 ms ago        	419 ms ago           	Follower	
3     	AAAAAAAAAAAAAAAAAAAAAA	41          	55 	27021 ms ago      	27474 ms ago         	Follower	
```

- **`describe --status`**: the quorum has a leader and a high watermark that moves, so the cluster works. **`MaxFollowerLag`** and **`MaxFollowerLagTimeMs`**, how far and how long the slowest voter is behind, are not small: someone is not keeping up. Node 3 is still listed in **`CurrentVoters`**: a static quorum (`controller.quorum.voters`) never forgets a voter.
- **`describe --replication`**: node 3's row stopped when it was killed: its `LogEndOffset`, 41, is the one it had then, its `Lag`, 55, grows with every record the leader writes, and its last fetch, 27 seconds ago, dates from before `klab kill 3`. The leader has not accepted a single Fetch from it since the restart. `DirectoryId` is all `A`s, the zero ID: a static quorum does not track directories.

So node 3 runs, and its fetches are not getting through. **What does node 3 say?**

```console runnable
$ grep -c 'INCONSISTENT_CLUSTER_ID' /var/lib/klab/n3/logs/server.log
2045

$ grep -m 1 'INCONSISTENT_CLUSTER_ID' /var/lib/klab/n3/logs/server.log | cut -c1-220
[2026-11-15 03:22:39,506] ERROR [RaftManager id=3] Unexpected error INCONSISTENT_CLUSTER_ID in FETCH response: InboundResponse(correlationId=0, data=FetchResponseData(throttleTimeMs=0, errorCode=104, sessionId=0, respons
```

Node 3 logs an ERROR from its `RaftManager` for every Fetch the leader turns down, `Unexpected error INCONSISTENT_CLUSTER_ID in FETCH response`, with error code 104, that error's number. It keeps trying, so the count passed 2,000 within half a minute, and it keeps growing. The other controllers recognise it as a member of another cluster. The leader's own log stays quiet, since the side that refuses a request does not log it. The proof is on disk:

```console runnable
$ grep -h '^cluster.id' /var/lib/klab/n*/data/meta.properties
cluster.id=osq8spVvTQyHIRc97fls3g
cluster.id=osq8spVvTQyHIRc97fls3g
cluster.id=M59KJ4_VRwiCQlWgoZUB8g

$ kafka-storage.sh info -c /var/lib/klab/n3/server.properties
Found log directory:
  /var/lib/klab/n3/data

Found metadata: {cluster.id=M59KJ4_VRwiCQlWgoZUB8g, directory.id=e9itA8ND_A6nwpC74v82ag, node.id=3, version=1}
```

`grep -h` prints the matching lines without file names, in the order of the files: nodes 1, 2, 3. `kafka-storage.sh info` reads the directories a config names and prints what their `meta.properties` say, the cluster ID, the directory's own ID and the node ID, which is how to check a node before starting it. **Cause**: node 3 was formatted with a cluster ID that is not the cluster's, the one `describe --status` printed.

```console runnable
$ echo "18:40 node 3 rebuilt with wrong cluster.id (not the quorum's); every quorum request refused with INCONSISTENT_CLUSTER_ID" >> ~/lab/quorum/notes.txt
```

## Fix

Stop node 3 and format it with the right ID. First, see `format` refuse to change the ID of a directory that already has one:

```console runnable
$ klab kill 3
node 3 stopped

$ C=$(sed -n 's/^cluster.id=//p' /var/lib/klab/n1/data/meta.properties); echo $C
osq8spVvTQyHIRc97fls3g

$ kafka-storage.sh format -t "$C" -c /var/lib/klab/n3/server.properties 2>&1 | grep -v '^Bootstrap metadata' | head -n 2
Exception in thread "main" java.lang.RuntimeException: Invalid cluster.id in: /var/lib/klab/n3/data/meta.properties. Expected osq8spVvTQyHIRc97fls3g, but read M59KJ4_VRwiCQlWgoZUB8g
	at org.apache.kafka.metadata.properties.MetaPropertiesEnsemble.verify(MetaPropertiesEnsemble.java:503)
```

The refusal is an uncaught `RuntimeException` with a stack trace, of which `head -n 2` keeps the message and the first frame. **`Invalid cluster.id`**: the tool will not turn a directory of one cluster into another's, because that would make a node forget it ever belonged somewhere. A broker with several log directories that disagree refuses to start with the same message, so this text also turns up in a `server.log` when one disk of a JBOD broker was formatted separately. Here the directory holds nothing worth keeping, so delete it and format it right:

```console runnable
$ rm -rf /var/lib/klab/n3/data

$ kafka-storage.sh format -t "$C" -c /var/lib/klab/n3/server.properties | grep -v '^Bootstrap metadata'
Formatting metadata directory /var/lib/klab/n3/data with metadata.version 4.4-IV2.

$ klab start 3
node 3 started
```

`klab start 3` returns once node 3 logs `Kafka Server started`, which it now can: its fetches are accepted, it copies the metadata log from the leader, registers as a broker, is unfenced, and becomes a follower of its partitions, which it copies from the leaders since its data directory is empty.

```warning Replacing a controller's disk safely
Wiping a voter of a **static** quorum and letting it rejoin empty, as here, is what static quorums allow, and it is not entirely safe: a voter that loses its log also forgets how it voted, and in rare timing that can let two leaders be elected for one epoch. A **dynamic** quorum tracks each voter's directory ID, so a reformatted controller comes back as a new directory: you add it with `kafka-metadata-quorum.sh add-controller` and remove the old one with `remove-controller` ([[kraft-and-the-controller]] did both), and the quorum is never unsure who voted.
```

## Verification

```console runnable
$ i=0; while kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders --under-replicated-partitions | grep -q . && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done; echo "in sync after $i s"
in sync after 0 s

$ kafka-metadata-quorum.sh --bootstrap-controller localhost:9093,localhost:9193,localhost:9293 describe --replication --human-readable | awk '{print $1, $4, $NF}'
NodeId Lag Status
1 0 Leader
2 0 Follower
3 0 Follower

$ kcat -b localhost:9292 -C -t orders -p 2 -e -q | wc -l
5
```

Node 3 is back in every ISR at the first look of the loop, which gives up after 60 tries so a missing state cannot hang the lab, and its quorum lag is 0. It answers clients again too: kcat's first contact was node 3's own port, `localhost:9292`. The five records are partition 2's share of the thirty, read from that partition's leader.

## Other quorum incidents

The same tools tell apart the other ways the metadata side fails.

**A wrong `controller.quorum.voters` or `controller.quorum.bootstrap.servers`.** A typo in a port or host makes a node send its quorum requests to the wrong place. It never finds the leader, never logs `Kafka Server started`, and its `server.log` repeats `WARN ... Connection to node 2 (localhost/127.0.0.1:9194) could not be established` for the address it has. The list must be the same on every node, and in a static quorum it must name every voter with its id: `1@localhost:9093,2@localhost:9193,3@localhost:9293`. `kafka-features.sh describe` shows which kind of quorum the cluster has: `kraft.version` 0 is static, 1 or more dynamic.

**A lost majority.** With two of three controllers down, the one left cannot be elected or stay leader: "A majority of the controllers must be alive in order to maintain availability." No metadata change can be committed: topic creation, config changes, ISR changes, leader elections and broker fencing all wait. Brokers keep serving the partitions they lead with the metadata they have, so traffic may carry on for a while, and then any failure that needs the controller is not handled. `describe --status` times out or shows no leader; the `kafka.server:type=raft-metrics` `current-state` of the survivor is `candidate` or `unattached`, not `leader` or `follower`; `ActiveControllerCount` is 0 everywhere. The fix is to bring a controller back; there is nothing to force. This is the reason for three or five dedicated controllers on separate machines in production.

**Fencing.** A broker the controller has fenced still runs but leads nothing and is in no ISR. The first lesson of this module read the active controller's `Fencing broker 3 at epoch 16 because its session has timed out.` line after a crash. A broker that is fenced while its process is alive, over and over, has a problem reaching the controller or a pause longer than `broker.session.timeout.ms` (9 seconds): look in its `server.log` for heartbeat errors and in its GC log for long pauses. `FencedBrokerCount` on the active controller counts them.

| What you see | Look at | Likely cause |
| --- | --- | --- |
| process runs, no `Kafka Server started`, `INCONSISTENT_CLUSTER_ID` in its log | `meta.properties` on every node | formatted with another cluster ID |
| process runs, no `Kafka Server started`, connection warnings to a controller address | `controller.quorum.voters` / `bootstrap.servers` | wrong address or port |
| `describe --status` hangs or has no leader | how many controllers run | lost majority |
| broker leads nothing and is in no ISR, process alive | active controller's `controller.log`, broker's GC log | fenced: missed heartbeats |
| broker refuses to start with `Invalid cluster.id` | each log directory's `meta.properties` | directories formatted for different clusters |

```mistakes
- **Restarting a node that has not joined, again and again.** Its logs say why it cannot; a restart changes nothing when its format is wrong.
- **Generating a new cluster ID for a replacement node.** Use the cluster's: read it from a healthy node's `meta.properties` or `describe --status`.
- **Reading `klab status` or a running process as healthy.** A broker that never logged `Kafka Server started` is not serving.
- **Looking for the refusal on the leader.** The side that refuses an `INCONSISTENT_CLUSTER_ID` request does not log it; the node that is refused does.
- **Running a production cluster with combined nodes or two controllers.** Two controllers survive no failure; combined nodes lose a controller with every broker crash.
```

## Practice

```quiz
id: mq-symptom
question: A rebuilt broker's process runs, but it has been out of every ISR for ten minutes and its server.log has no "Kafka Server started". What do you check first?
options:
  - The topics' retention
  - text: Its server.log for the reason, and its meta.properties cluster.id against the cluster's
    correct: true
  - The consumers' lag
  - Nothing; it is still copying data
explain: A node that never reports started has not joined; its own log and its format usually say why.
```

```quiz
id: mq-replication
question: In `describe --replication`, a voter's LogEndOffset has not moved for a minute and its Lag grows. What does it mean?
options:
  - The voter is the leader
  - text: The leader has not accepted a fetch from it in that time; it is down, unreachable or refused
    correct: true
  - The metadata log is compacting
  - The voter has been removed from the quorum
explain: A healthy follower fetches all the time and its lag stays near 0.
```

```quiz
id: mq-invalid
question: 'When does `Invalid cluster.id in: .../meta.properties` appear?'
options:
  - When a client connects to the wrong cluster
  - text: When a directory already formatted for one cluster meets another cluster ID, at format time or when a broker's directories disagree at startup
    correct: true
  - When the controller quorum has no leader
  - When the cluster ID is not a UUID
explain: Kafka will not quietly move a directory from one cluster to another.
```

```quiz
id: mq-majority
question: Two of a cluster's three controllers are down. What still works?
options:
  - Creating topics
  - Leader elections after a broker failure
  - text: Brokers keep serving the partitions they lead, with the metadata they have
    correct: true
  - Changing topic configs
explain: Every metadata change needs a committed record, which needs a majority of voters.
```

```command
id: mq-cmd-status
question: Show the status of the metadata quorum, asking the controller at localhost:9093.
accept:
  - kafka-metadata-quorum.sh --bootstrap-controller localhost:9093 describe --status
pattern: '^kafka-metadata-quorum\.sh --bootstrap-(controller localhost:9093|server localhost:9092) describe --status$'
placeholder: kafka-metadata-quorum.sh …
```

```task
id: mq-rejoin
title: Let the rebuilt node join
goal: |
  One node of the three-node cluster was rebuilt after a disk replacement and has not joined the cluster since: its process runs, but the topic `orders` is under-replicated. Find which node it is and write its id to `~/lab/quorum/bad-node.txt`. Then make it join, with its data in `/var/lib/klab/nN/data` as before, so that nothing is under-replicated.
setup: |
  @include shared/cluster.sh
  # a node left with another cluster's ID by an earlier run would make the topic below fail to
  # create: start again from a fresh cluster then
  a=$(sed -n 's/^cluster.id=//p' /var/lib/klab/n1/data/meta.properties 2>/dev/null)
  b=$(sed -n 's/^cluster.id=//p' /var/lib/klab/n2/data/meta.properties 2>/dev/null)
  [ -n "$a" ] && [ "$a" != "$b" ] && klab stop >/dev/null 2>&1; true
  cluster_up
  labdir quorum
  rm -f /home/learner/lab/quorum/bad-node.txt
  ctopic orders --partitions 3 --replication-factor 3
  seq 1 30 | kcat -b $B3 -P -t orders
  klab kill 2 >/dev/null 2>&1 || true
  pkill -9 -f 'kafka[.]Kafka /var/lib/klab/n2/server.properties' 2>/dev/null || true
  rm -rf /var/lib/klab/n2/data
  kafka-storage.sh format -t "$(kafka-storage.sh random-uuid)" -c /var/lib/klab/n2/server.properties >/dev/null 2>&1
  LOG_DIR=/var/lib/klab/n2/logs KAFKA_HEAP_OPTS="-Xmx192m -Xms192m" kafka-server-start.sh -daemon /var/lib/klab/n2/server.properties
  i=0
  until pgrep -f 'kafka[.]Kafka /var/lib/klab/n2/server.properties' >/dev/null || [ "$i" -ge 30 ]; do i=$((i + 1)); sleep 1; done
folder: /home/learner/lab/quorum
hints:
  - "`--under-replicated-partitions` shows which replica is missing from every ISR; `grep -h '^cluster.id' /var/lib/klab/n*/data/meta.properties` compares the nodes."
  - "`klab kill N`, delete its data directory, `kafka-storage.sh format -t <the cluster's id> -c /var/lib/klab/nN/server.properties`, then `klab start N`."
checks:
  - name: bad-node.txt says 2
    run: cat /home/learner/lab/quorum/bad-node.txt
    expect: "2"
  - name: node 2 has the cluster's ID
    run: a=$(sed -n 's/^cluster.id=//p' /var/lib/klab/n1/data/meta.properties); b=$(sed -n 's/^cluster.id=//p' /var/lib/klab/n2/data/meta.properties); [ -n "$a" ] && [ "$a" = "$b" ] && echo same
    expect: same
  - name: all three nodes run
    run: klab status | grep -c '^cluster node'
    expect: "3"
  - name: nothing is under-replicated
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic orders 2>/dev/null | grep -c 'Partition:'; kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic orders --under-replicated-partitions 2>/dev/null | grep -c Partition
    expect: |
      3
      0
    within: 90
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders --under-replicated-partitions
  grep -h '^cluster.id' /var/lib/klab/n*/data/meta.properties
  echo 2 > ~/lab/quorum/bad-node.txt
  klab kill 2
  rm -rf /var/lib/klab/n2/data
  kafka-storage.sh format -t "$(sed -n 's/^cluster.id=//p' /var/lib/klab/n1/data/meta.properties)" -c /var/lib/klab/n2/server.properties
  klab start 2
  i=0; while kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders --under-replicated-partitions | grep -q . && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
```

## Back to one node

```console runnable
$ klab stop
stopped
```
