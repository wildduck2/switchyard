---
id: the-raft-quorum
title: The Raft quorum
summary: "KRaft is Raft spoken in Kafka's terms: offsets and epochs instead of indexes and terms, and followers that fetch from the leader instead of a leader that pushes. Start the lab's three-node cluster, read its three voters with kafka-metadata-quorum.sh, stop the active controller and watch a standby win the next epoch, then bring the old leader back as a follower."
minutes: 40
objectives:
  - Define voters, observers, the leader, leader epochs and the high watermark of the metadata quorum
  - Explain fetch-based replication and why every fetch is also a heartbeat
  - Walk through an election with `controller.quorum.fetch.timeout.ms`, `controller.quorum.election.timeout.ms` and Pre-Vote (KIP-996)
  - Read a three-voter quorum with `describe --status`, `describe --replication --human-readable` and `quorum-state`
  - Stop the active controller with `klab kill`, find the new leader, and bring the old one back with `klab start`
sources:
  - title: "KIP-595: A Raft protocol for the metadata quorum"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-595%3A+A+Raft+Protocol+for+the+Metadata+Quorum
  - title: "KIP-996: Pre-Vote"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-996%3A+Pre-Vote
  - title: "KRaft: controllers and the metadata quorum tool"
    url: https://kafka.apache.org/44/operations/kraft/
  - title: "Broker configs: controller.quorum.*"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "MetadataQuorumCommand.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/MetadataQuorumCommand.java
resources:
  - title: "In Search of an Understandable Consensus Algorithm (the Raft paper)"
    url: https://raft.github.io/raft.pdf
    kind: spec
    note: The algorithm KRaft adapts, with leader election, log matching and the commit rule in twelve pages.
---

## Raft, the Kafka way

The controllers must agree on one order of metadata records even when some of them crash. That is a consensus problem, and KRaft solves it with a dialect of **Raft**. KIP-595 describes it as "Kafka log replication and adding Raft leader election" ([KIP-595](https://cwiki.apache.org/confluence/display/KAFKA/KIP-595%3A+A+Raft+Protocol+for+the+Metadata+Quorum)). The words:

- **Voter**: a replica that may vote in elections and may become leader. The controllers are the voters.
- **Leader**: the one voter that appends to the log in an epoch: the active controller.
- **Follower**: a voter that copies the leader's log.
- **Observer**: a replica that copies the log but never votes. Dedicated brokers are observers; they follow the metadata log to build their metadata image.
- **Leader epoch** (Raft's "term"): a number that goes up by one at every election. Every record is identified by its offset and the epoch it was written in, and a message from an older epoch is refused, which fences a deposed leader that has not noticed yet.
- **High watermark**: "the largest offset which is replicated to a majority of the voters". Records up to it are **committed** and can never be lost while a majority survives; the controller acts on a change only once it is committed.

With N voters, a majority is N/2 + 1, rounded down: 2 of 3, 3 of 5. That is where "2N + 1 controllers survive N failures" comes from.

### Fetching, not pushing

Classic Raft has the leader push entries to followers. KRaft turns it around, the way Kafka partitions already worked: **followers and observers send `Fetch` requests to the leader**, asking for records from their next offset. Each fetch tells the leader how far that replica has got, so the leader can move the high watermark once a majority have fetched past an offset, and each response carries the new high watermark back.

A fetch is also a heartbeat in both directions:

- A follower that has had no successful fetch for **`controller.quorum.fetch.timeout.ms`** (2 seconds by default) decides the leader is gone and starts an election.
- A leader that has had no fetch from a majority for a little longer, one and a half times that timeout (3 seconds by default), resigns: it may be the one cut off, and it should not keep acting as leader. The broker configs page ties this to the same setting; the extra half is the code's allowance for slow networks and disks.

Records in this log are synced to disk before they count, unlike ordinary partitions: KIP-595 says "we should always enforce fsync upon appending to local log to guarantee Raft algorithm correctness".

### An election

Raft's four requests, with Kafka's names ([KIP-595](https://cwiki.apache.org/confluence/display/KAFKA/KIP-595%3A+A+Raft+Protocol+for+the+Metadata+Quorum)): **Vote**, to ask for votes; **BeginQuorumEpoch**, the new leader telling the voters it won; **EndQuorumEpoch**, a leader stepping down on purpose; and **Fetch**. An election, as 4.x runs it:

1. A follower's fetch timeout runs out, or the leader sends `EndQuorumEpoch` because it is shutting down.
2. **Pre-Vote** (KIP-996, in Kafka since 4.0). The follower becomes a **prospective** candidate and asks the others whether they *would* vote for it, without raising its epoch. A voter that is still fetching happily from a live leader says no. Only with a majority of yeses does it go on ([KIP-996](https://cwiki.apache.org/confluence/display/KAFKA/KIP-996%3A+Pre-Vote)).
3. **Vote.** It becomes a **candidate**: it raises its epoch by one, votes for itself, saves that vote in its `quorum-state` file, and sends `Vote` requests. A voter grants at most one vote per epoch, and only to a candidate whose log is at least as up to date as its own: the last record's epoch higher, or the same epoch and a log at least as long. That rule is what keeps committed records: any majority contains a voter that has them.
4. With a majority of votes it becomes **leader**, writes a `LeaderChange` control record, and sends `BeginQuorumEpoch` to the voters. Observers learn of it from their next fetch.
5. If no one wins within **`controller.quorum.election.timeout.ms`** (1 second), they back off for a random time up to **`controller.quorum.election.backoff.max.ms`** (1 second) and try again, so two candidates do not keep splitting the vote.

Why Pre-Vote: without it, a controller cut off from the rest keeps starting elections, raising its epoch each time. When the network heals, its high epoch forces everyone into a needless election and deposes a healthy leader. KIP-996's motivating case is exactly that "disruptive server". With Pre-Vote, the isolated controller asks first, hears no, and leaves its epoch alone.

## Three voters

`klab cluster` stops the course's node and starts three combined nodes, broker and controller each, as [[delivery-guarantees]] did. It waits until all three answer:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)
```

Nodes 1, 2 and 3 have their controller listeners on 9093, 9193 and 9293. The three nodes use most of the machine's memory: run nothing else beside them, and finish the lesson with `klab stop`.

Ask the quorum how it stands. `Q` keeps the three controller addresses for this terminal, so a tool can reach the quorum whichever node is down:

```console runnable
$ Q=localhost:9093,localhost:9193,localhost:9293

$ kafka-metadata-quorum.sh --bootstrap-controller $Q describe --status
ClusterId:              Y9lHU_29RPGrIkjiLxsAaw
LeaderId:               1
LeaderEpoch:            1
HighWatermark:          27
MaxFollowerLag:         0
MaxFollowerLagTimeMs:   0
CurrentVoters:          [{"id": 1, "endpoints": ["CONTROLLER://localhost:9093"]}, {"id": 2, "endpoints": ["CONTROLLER://localhost:9193"]}, {"id": 3, "endpoints": ["CONTROLLER://localhost:9293"]}]
CurrentObservers:       []
```

The fields are the ones [[installing-kafka]] read on one node, now with something to show:

- **`ClusterId`** is new: `klab cluster` formats its nodes with a fresh `random-uuid` each time, not the lab node's fixed ID.
- **`LeaderId`**: the active controller, here node 1. Which node wins the first election varies; yours may differ.
- **`LeaderEpoch`**: 1 here, the first election won at the first try. The three nodes start at the same moment, and the first elections can split the vote before one wins; each try uses up an epoch, so yours may be higher.
- **`HighWatermark`**: the committed end of the metadata log.
- **`MaxFollowerLag`** and **`MaxFollowerLagTimeMs`**: how many records, and how many milliseconds, the slowest voter is behind the leader. Both near 0 on a healthy quorum.
- **`CurrentVoters`**: three, from `controller.quorum.voters` in each node's config, `1@localhost:9093,2@localhost:9193,3@localhost:9293`. This cluster's quorum is **static**, so the voters have no directory IDs and the tool prints none; the next lesson explains.
- **`CurrentObservers`**: empty. Each broker here lives in the same process as a voter, so there is no separate observer. A cluster with dedicated brokers lists each of them here.

```console runnable
$ kafka-metadata-quorum.sh --bootstrap-controller $Q describe --replication --human-readable
NodeId	DirectoryId           	LogEndOffset	Lag	LastFetchTimestamp	LastCaughtUpTimestamp	Status  	
1     	AAAAAAAAAAAAAAAAAAAAAA	30          	0  	5 ms ago          	6 ms ago             	Leader  	
2     	AAAAAAAAAAAAAAAAAAAAAA	30          	0  	294 ms ago        	294 ms ago           	Follower	
3     	AAAAAAAAAAAAAAAAAAAAAA	30          	0  	294 ms ago        	294 ms ago           	Follower	
```

One row per replica, the leader first, then the followers, then observers. `DirectoryId` is all zeros, printed as a row of `A`s, because a static quorum does not track directories. `LogEndOffset` is how far each copy of the log goes and `Lag` how far it is behind the leader's. `--human-readable` turns `LastFetchTimestamp` (the replica's last fetch) and `LastCaughtUpTimestamp` (the last time it had everything the leader had) into "ms ago". Followers fetch all the time, so both stay under a second.

Each voter keeps its view of the election on disk:

```console runnable
$ for n in 1 2 3; do printf 'node %s: ' $n; cat /var/lib/klab/n$n/data/__cluster_metadata-0/quorum-state; echo; done
node 1: {"clusterId":"","leaderId":1,"leaderEpoch":1,"votedId":-1,"appliedOffset":0,"currentVoters":[{"voterId":1},{"voterId":2},{"voterId":3}],"data_version":0}
node 2: {"clusterId":"","leaderId":1,"leaderEpoch":1,"votedId":1,"appliedOffset":0,"currentVoters":[{"voterId":1},{"voterId":2},{"voterId":3}],"data_version":0}
node 3: {"clusterId":"","leaderId":1,"leaderEpoch":1,"votedId":-1,"appliedOffset":0,"currentVoters":[{"voterId":1},{"voterId":2},{"voterId":3}],"data_version":0}
```

The loop prints each node's `quorum-state`. All three agree that node 1 leads epoch 1. `votedId` is whom the node voted for in that epoch, -1 for none. Node 2 voted for node 1, and with node 1's own vote that was a majority of three. Node 1's own file names it as the leader and keeps no vote (-1): a leader's state records only who leads. Node 3 cast no vote in this epoch: node 1 had its majority without it, and node 3 learned of the leader afterwards. A vote is saved before it is sent, because "voters, including candidates, are not allowed to change their vote once cast in a given epoch", even across a restart ([KIP-595](https://cwiki.apache.org/confluence/display/KAFKA/KIP-595%3A+A+Raft+Protocol+for+the+Metadata+Quorum)).

### A static quorum

How the voters were set is one line in each node's config, and one feature level:

```console runnable
$ grep '^controller.quorum' /var/lib/klab/n1/server.properties
controller.quorum.voters=1@localhost:9093,2@localhost:9193,3@localhost:9293

$ kafka-features.sh --bootstrap-controller $Q describe | grep kraft.version
Feature: kraft.version                             SupportedMinVersion: 0                SupportedMaxVersion: 1                FinalizedVersionLevel: 0                Epoch: 10
```

`controller.quorum.voters` lists every voter as `id@host:port`, and `kraft.version` is finalized at 0, though these 4.4 nodes support up to 1: a **static** quorum, whose members are fixed in the configs. The lab's single node is the other kind, `kraft.version` 1, a **dynamic** quorum whose members live in the log. The next lesson changes the members of one, and explains why klab's cluster uses the static form.

## Stopping the active controller

Keep the leader's id in `L` and stop that node:

```console runnable
$ L=$(kafka-metadata-quorum.sh --bootstrap-controller $Q describe --status | awk '/^LeaderId:/ {print $2}')

$ echo $L
1

$ klab kill $L
node 1 stopped
```

`awk '/^LeaderId:/ {print $2}'` prints the second word of the `LeaderId:` line. `klab kill` sends the node a SIGTERM, a clean stop, and waits until the process is gone. On the way down the leader sends `EndQuorumEpoch`, so the others start an election at once instead of waiting out the 2-second fetch timeout.

```console runnable
$ kafka-metadata-quorum.sh --bootstrap-controller $Q describe --status 2>/dev/null | grep -E '^Leader'
LeaderId:               2
LeaderEpoch:            2

$ kafka-metadata-quorum.sh --bootstrap-controller $Q describe --replication --human-readable 2>/dev/null
NodeId	DirectoryId           	LogEndOffset	Lag	LastFetchTimestamp	LastCaughtUpTimestamp	Status  	
2     	AAAAAAAAAAAAAAAAAAAAAA	44          	0  	5 ms ago          	5 ms ago             	Leader  	
1     	AAAAAAAAAAAAAAAAAAAAAA	-1          	45 	-1                	-1                   	Follower	
3     	AAAAAAAAAAAAAAAAAAAAAA	44          	0  	438 ms ago        	438 ms ago           	Follower	
```

`2>/dev/null` hides the warnings the admin client prints each time it tries the stopped node's address in `Q`. A new leader, node 2 here, in a new epoch, 2: one more than before. Node 1 is still a voter, a static quorum does not forget its members, but the new leader has never had a fetch from it. A leader starts each epoch knowing nothing of its followers, so node 1's row shows no log end offset and no fetch times (`-1`), and its `Lag` of 45 is counted from the start of the log, the leader's 44 plus one. It grows with every NoOp record while node 1 is down. Two voters of three are a majority, so the quorum carries on, and the cluster can still create topics and move leaders. With a second node down it could not: the remaining voter would have no majority, and every metadata change would wait.

Each node logs its Raft state changes to `server.log`. Node 3 is the survivor that did not lead:

```console runnable
$ grep -o 'Completed transition to [A-Za-z]*' /var/lib/klab/n3/logs/server.log | uniq | tail -4
Completed transition to UnattachedState
Completed transition to FollowerState
Completed transition to UnattachedState
Completed transition to FollowerState
```

`grep -o` prints only the matching words, `uniq` folds repeats, and `tail -4` keeps the last four. **Unattached** is a voter that knows no leader in its current epoch. Node 3 was unattached, then the **follower** of node 1. When node 1 stepped down a new epoch began, and node 3 was unattached again until node 2 won it, then a follower again, of node 2. The winner's log goes another way: its last states are **candidate**, the one that raised the epoch and asked for votes, then **leader**.

### The old leader comes back

```console runnable
$ klab start $L
node 1 started

$ kafka-metadata-quorum.sh --bootstrap-controller $Q describe --replication --human-readable
NodeId	DirectoryId           	LogEndOffset	Lag	LastFetchTimestamp	LastCaughtUpTimestamp	Status  	
2     	AAAAAAAAAAAAAAAAAAAAAA	56          	0  	4 ms ago          	5 ms ago             	Leader  	
1     	AAAAAAAAAAAAAAAAAAAAAA	56          	0  	417 ms ago        	417 ms ago           	Follower	
3     	AAAAAAAAAAAAAAAAAAAAAA	56          	0  	417 ms ago        	417 ms ago           	Follower	
```

Node 1 did not take its leadership back. It started, found a leader with a higher epoch, and became its follower; it fetched what it had missed and its lag is 0 again. Leadership in KRaft does not move back on its own, and it does not need to: any voter can lead.

None of this touches your data. A controller election moves the *metadata* leader; the brokers on nodes 2 and 3 keep serving their partitions the whole time. Stopping node 1 also stopped its broker, so the partitions it led, had this cluster any topics, get new leaders, which is [[replication-and-isr]], and that is the new active controller's first job.

```task
id: rq-failover
title: Kill the active controller
goal: |
  On the three-node cluster, find the active controller and stop that node with `klab kill`. Wait until the quorum has a new leader, and write the new leader's id, and nothing else, to `/home/learner/lab/new-leader.txt`. Leave the old leader stopped, and check this task before you run `klab stop`.
setup: |
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/new-leader.txt
  @include shared/cluster.sh
  cluster_up
hints:
  - "`kafka-metadata-quorum.sh --bootstrap-controller localhost:9093,localhost:9193,localhost:9293 describe --status`, line `LeaderId:`."
  - "`klab kill N` stops node N; `klab status` shows which nodes run."
  - "Ask again until `LeaderId` names a different node."
checks:
  - name: two of the three nodes run
    run: klab status | grep -c '^cluster node'
    expect: "2"
  - name: new-leader.txt names the quorum's current leader
    run: |
      @include shared/cluster.sh
      a=$(cat /home/learner/lab/new-leader.txt 2>/dev/null); b=$(leader)
      [ -n "$a" ] && [ "$a" = "$b" ] && echo same || echo "file: $a, quorum: $b"
    expect: same
    within: 30
  - name: the stopped node is not the leader
    run: |
      @include shared/cluster.sh
      b=$(leader)
      for n in 1 2 3; do klab status | grep -q "^cluster node $n:" || s=$n; done
      [ -n "$b" ] && [ "$s" != "$b" ] && echo "node $s is down and node $b leads" || echo "leader: $b, stopped: $s"
    match: 'node [123] is down and node [123] leads'
    within: 30
solution: |
  Q=localhost:9093,localhost:9193,localhost:9293
  L=$(kafka-metadata-quorum.sh --bootstrap-controller $Q describe --status 2>/dev/null | awk '/^LeaderId:/ {print $2}')
  klab kill $L
  timeout 60 sh -c "until kafka-metadata-quorum.sh --bootstrap-controller $Q describe --status 2>/dev/null | awk '/^LeaderId:/ {print \$2}' | grep -qvx -e $L -e -1; do sleep 1; done"
  kafka-metadata-quorum.sh --bootstrap-controller $Q describe --status 2>/dev/null | awk '/^LeaderId:/ {print $2}' > ~/lab/new-leader.txt
```

When the task is checked, put the single node back:

```console runnable
$ klab stop
stopped
```

`klab stop` stops the three nodes, deletes their data, and starts the course's node again, so the next lesson finds the usual single node on 9092.

```mistakes
- **Running four controllers "to be safe".** A majority of four is three, so four survive one failure, the same as three; use an odd number.
- **Stopping two of three controllers for maintenance.** The last one has no majority, and no metadata change can commit until another returns.
- **Expecting leadership to move back after a restart.** The returning node follows whoever leads the newer epoch.
- **Reading a controller election as an outage.** Produce and fetch go on; only metadata changes wait the second or two an election takes.
- **Lowering controller.quorum.fetch.timeout.ms to fail over faster.** A short pause, a GC or a slow disk then looks like a dead leader, and the quorum keeps electing; Pre-Vote limits the damage but not the cause.
```

## Practice

```quiz
id: rq-hw
question: What is the metadata quorum's high watermark?
options:
  - The leader's last offset
  - text: The largest offset replicated to a majority of the voters; records up to it are committed
    correct: true
  - The last offset every voter has
  - The offset of the newest snapshot
explain: Committed records survive as long as a majority does.
```

```quiz
id: rq-observer
question: What is an observer in the KRaft quorum?
options:
  - A controller that is not yet formatted
  - text: A replica that fetches the metadata log but never votes or leads, such as a dedicated broker
    correct: true
  - The voter that lost the last election
  - A monitoring client
explain: Observers build their metadata image from the log.
```

```quiz
id: rq-prevote
question: What does Pre-Vote (KIP-996) prevent?
options:
  - Two leaders in one epoch
  - text: A controller cut off from the others raising its epoch over and over and then forcing a needless election when it reconnects
    correct: true
  - Lost committed records
  - Brokers voting
explain: The prospective candidate asks whether it would win before it raises its epoch.
```

```quiz
id: rq-vote-rule
question: When does a voter grant its vote to a candidate?
options:
  - Always, to the first that asks
  - To the candidate with the lowest id
  - text: At most once per epoch, and only if the candidate's log is at least as up to date as its own
    correct: true
  - Only if the old leader agrees
explain: The up-to-date rule is what keeps committed records through an election.
```

```quiz
id: rq-five
question: How many controllers can fail at once in a cluster with five, while metadata changes still commit?
options:
  - One
  - text: Two
    correct: true
  - Three
  - Four
explain: A majority of five is three.
```

```quiz
id: rq-fetch
question: In KRaft, how do followers get new metadata records?
options:
  - The leader pushes them with AppendEntries
  - text: They send Fetch requests to the leader, which double as heartbeats
    correct: true
  - From ZooKeeper
  - From the brokers
explain: Pull-based, as Kafka partitions replicate.
```
