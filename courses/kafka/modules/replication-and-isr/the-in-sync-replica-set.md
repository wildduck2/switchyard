---
id: the-in-sync-replica-set
title: The in-sync replica set
summary: "The ISR is the set of replicas that are caught up with the leader, and only its members may become leader. A replica leaves it in three ways: a controlled shutdown, a crash noticed when its heartbeats stop, or falling behind for replica.lag.time.max.ms. Stop a node cleanly and crash one with kill -9, time how fast each leaves the ISR, bring them back, and find the partitions that need attention with the describe filters."
minutes: 40
objectives:
  - Define the ISR and say why Kafka uses it instead of a majority vote
  - Name the three ways a replica leaves the ISR, and the setting behind each (`controlled.shutdown.enable`, `broker.session.timeout.ms`, `replica.lag.time.max.ms`)
  - Time a controlled shutdown and a crash on the three-node cluster, and watch the replica rejoin after `klab start`
  - Explain who changes the ISR in KRaft, the leader with AlterPartition and the controller on fencing
  - Find partitions with `--under-replicated-partitions`, `--under-min-isr-partitions`, `--at-min-isr-partitions` and `--unavailable-partitions`
sources:
  - title: "Design: replicated logs, quorums, ISRs and state machines"
    url: https://kafka.apache.org/44/design/design/#replication
  - title: "Broker configs: replica.lag.time.max.ms, broker.session.timeout.ms"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Basic Kafka operations: graceful shutdown"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Monitoring"
    url: https://kafka.apache.org/44/operations/monitoring/
resources:
  - title: "KIP-841: Fenced replicas should not be allowed to join the ISR in KRaft"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-841%3A+Fenced+replicas+should+not+be+allowed+to+join+the+ISR+in+KRaft
    kind: spec
    note: How the KRaft controller and the leader share the job of changing the ISR.
---

## Caught up, not a majority

Most replicated systems commit a write once a **majority** of replicas has it, so that any later majority overlaps the one that took the write. That needs 2f+1 replicas to survive f failures. Kafka does something else. The design page: "Instead of majority vote, Kafka dynamically maintains a set of in-sync replicas (ISR) that are caught-up to the leader. Only members of this set are eligible for election as leader. A write to a Kafka partition is not considered committed until *all* in-sync replicas have received the write" ([design](https://kafka.apache.org/44/design/design/#replication)).

Because every in-sync replica has every committed record, any of them can take over without losing one: "With this ISR model and f+1 replicas, a Kafka topic can tolerate f failures without losing committed messages." Three replicas survive two losses, where a majority quorum of three survives one. The price is that a slow replica would slow every write, so the ISR drops replicas that fall behind and takes them back when they catch up. "This ISR set is persisted in the cluster metadata whenever it changes", in the KRaft metadata log.

What "caught up" means is one setting, `replica.lag.time.max.ms`. From the broker configs: "If a follower hasn't sent any fetch requests or hasn't consumed up to the leader's log end offset for at least this time, the leader will remove the follower from isr." The default is 30 seconds.

## Three ways out

| How | Who removes it | How fast |
| --- | --- | --- |
| **Controlled shutdown**: the broker is stopped with SIGTERM, `kafka-server-stop.sh` or `klab kill` | the controller, which the stopping broker asks to move its leaderships and take it out of every ISR first | at once, before the process exits |
| **Crash**: the process dies, the machine loses power, the network drops | the controller, when the broker's heartbeats stop for `broker.session.timeout.ms` (9 seconds) and it **fences** the broker | about 9 seconds, a little more if the dead node was the active controller |
| **Lag**: the broker is alive and heartbeating, but a follower has not caught up to the leader's log end for `replica.lag.time.max.ms` (30 seconds): a slow disk, a long GC pause, a saturated network | the leader, which sends an **AlterPartition** request to the controller with the smaller ISR | 30 seconds of lag |

In KRaft both the leader and the controller change the ISR, and both changes end as a record in the metadata log. The leader proposes shrinks and expansions for its partitions with AlterPartition; the controller removes fenced and shutting-down brokers itself, and refuses to let a fenced broker back in (KIP-841). [[kraft-and-the-controller]] shows those records in the metadata log.

The lab can show the first two. The third needs a follower that is alive but slow, which is hard to make on one machine and is what the 30 seconds guard against in production.

## The cluster and two topics

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic stock --partitions 3 --replication-factor 3 --config min.insync.replicas=2
Created topic stock.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic ledger --partitions 1 --replication-factor 3 --config min.insync.replicas=3
Created topic ledger.
```

`stock` keeps three copies and needs two in sync; `ledger` needs all three ([[delivery-guarantees]] explained `min.insync.replicas`). Read the timeouts that govern the ISR on node 1:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type brokers --entity-name 1 --all | grep -E ' (replica\.lag\.time\.max\.ms|broker\.session\.timeout\.ms|broker\.heartbeat\.interval\.ms|controlled\.shutdown\.enable)='
  broker.heartbeat.interval.ms=2000 sensitive=false synonyms={DEFAULT_CONFIG:broker.heartbeat.interval.ms=2000}
  broker.session.timeout.ms=9000 sensitive=false synonyms={DEFAULT_CONFIG:broker.session.timeout.ms=9000}
  controlled.shutdown.enable=true sensitive=false synonyms={DEFAULT_CONFIG:controlled.shutdown.enable=true}
  replica.lag.time.max.ms=30000 sensitive=false synonyms={DEFAULT_CONFIG:replica.lag.time.max.ms=30000}
```

- **`broker.heartbeat.interval.ms`**: each broker sends the controller a heartbeat every 2 seconds.
- **`broker.session.timeout.ms`**: "the length of time in milliseconds that a broker lease lasts if no heartbeats are made". After 9 seconds without one the controller fences the broker.
- **`controlled.shutdown.enable`**: on, so a broker asked to stop hands its leaderships over before it exits.
- **`replica.lag.time.max.ms`**: the leader's 30-second limit for a lagging follower.

## A controlled shutdown

Time how long node 3 takes to leave the ISRs when it is stopped cleanly. `date +%s` is the time in seconds; the loop runs `--describe` once a second until no ISR of `stock` names node 3, and gives up after 60 tries so a stuck state cannot hang the lab:

```console runnable
$ t=$(date +%s); klab kill 3; i=0; while kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic stock | grep -q 'Isr: .*3' && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done; echo "out of the ISR after $(( $(date +%s) - t )) s"
node 3 stopped
out of the ISR after 4 s

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic stock,ledger | grep Partition:
	Topic: ledger	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 3	LastKnownElr: 
	Topic: stock	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 	LastKnownElr: 
	Topic: stock	Partition: 1	Leader: 2	Replicas: 2,3,1	Isr: 2,1	Elr: 	LastKnownElr: 
	Topic: stock	Partition: 2	Leader: 1	Replicas: 3,1,2	Isr: 1,2	Elr: 	LastKnownElr: 
```

`grep -q 'Isr: .*3'` is true while some line has a 3 after `Isr:`. The 4 seconds are about how long `klab kill` takes to return: by the time the process has exited, the controller has already taken node 3 out of every ISR and moved the partition it led. That is the controlled shutdown: the broker tells the controller it wants to stop, the controller moves leadership and shrinks the ISRs, and only then does the broker close its logs. `stock-2`, which node 3 led, is now led by node 1, the next replica in its list that is still in sync.

`ledger` shows `Elr: 3`. Its ISR, two, is below its minimum of three, and node 3 was in sync when it left, so the controller keeps it as an **eligible leader replica**: it still has every committed record. `stock` meets its minimum with two, so nothing is kept there. The fourth lesson is about this column.

Bring node 3 back and time its return:

```console runnable
$ t=$(date +%s); klab start 3; i=0; while kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic stock,ledger --under-replicated-partitions | grep -q . && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done; echo "back in every ISR after $(( $(date +%s) - t )) s"
node 3 started
back in every ISR after 7 s
```

`--under-replicated-partitions` prints only the partitions whose ISR is smaller than their replica list, so `grep -q .` is true while any line is left; the loop gives up after 60 tries, so a replica that never returns cannot hang the lab. Here it took 7 seconds, most of them node 3 starting. The rejoin is the opposite path: node 3 starts, registers with the controller, becomes a follower of each partition, fetches what it missed, and once a follower has caught up to the leader's log end, the leader adds it back with an AlterPartition. The design page adds that a returning replica "must fully re-sync again even if it lost unflushed data in its crash", which the next lesson shows.

## A crash

Now kill node 2 the hard way. `pkill -9` sends SIGKILL, which no process can catch, so the broker gets no chance to tell anyone. The pattern matches node 2's process only, as `klab` itself does:

```console runnable
$ t=$(date +%s); pkill -9 -f 'kafka\.Kafka /var/lib/klab/n2/server.properties'; i=0; while kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic stock | grep -q 'Isr: .*2' && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done; echo "out of the ISR after $(( $(date +%s) - t )) s"
[2026-11-15 01:10:57,275] WARN [AdminClient clientId=adminclient-1] Connection to node 2 (localhost/127.0.0.1:9192) could not be established. Node may not be available. (org.apache.kafka.clients.NetworkClient)
[2026-11-15 01:10:57,333] WARN [AdminClient clientId=adminclient-1] Connection to node 2 (localhost/127.0.0.1:9192) could not be established. Node may not be available. (org.apache.kafka.clients.NetworkClient)
[2026-11-15 01:11:00,441] WARN [AdminClient clientId=adminclient-1] Connection to node 2 (localhost/127.0.0.1:9192) could not be established. Node may not be available. (org.apache.kafka.clients.NetworkClient)
[2026-11-15 01:11:02,734] WARN [AdminClient clientId=adminclient-1] Connection to node 2 (localhost/127.0.0.1:9192) could not be established. Node may not be available. (org.apache.kafka.clients.NetworkClient)
[2026-11-15 01:11:05,039] WARN [AdminClient clientId=adminclient-1] Connection to node 2 (localhost/127.0.0.1:9192) could not be established. Node may not be available. (org.apache.kafka.clients.NetworkClient)
[2026-11-15 01:11:05,082] WARN [AdminClient clientId=adminclient-1] Connection to node 2 (localhost/127.0.0.1:9192) could not be established. Node may not be available. (org.apache.kafka.clients.NetworkClient)
[2026-11-15 01:11:05,166] WARN [AdminClient clientId=adminclient-1] Connection to node 2 (localhost/127.0.0.1:9192) could not be established. Node may not be available. (org.apache.kafka.clients.NetworkClient)
out of the ISR after 12 s

$ klab status
cluster node 1: localhost:9092
cluster node 3: localhost:9292
```

The `WARN` lines come from the admin client inside `kafka-topics.sh`: the cluster metadata still lists node 2 as a live broker, so the client tries to connect to it, fails, logs the warning and asks another node. They stop once the controller has fenced node 2 and dropped it from the metadata.

This took 12 seconds: the 9-second session timeout, plus the few seconds each `--describe` in the loop takes to start. For those seconds the controller still counted node 2 as alive: any partition node 2 led had no working leader, and producers to it got errors and retried, while `acks=all` writes to partitions where node 2 was a follower waited for it. Then the controller fenced node 2, took it out of every ISR and elected new leaders. A crash costs seconds of unavailability on the partitions involved; a controlled shutdown costs almost none. That is why rolling restarts stop brokers cleanly, one at a time.

`klab start` works after a crash too, since it checks for the process, not for a clean stop:

```console runnable
$ klab start 2
node 2 started

$ grep -c 'Recovering unflushed segment\|recovering segment' /var/lib/klab/n2/logs/server.log
5
```

After an unclean shutdown the broker cannot trust the end of its logs, so it rescans the segments written since its last flush before serving them, and logs a line for each. `grep -c` counts the lines that match, 5 here; the number depends on how many partitions and segments node 2 holds, so yours may differ. A clean shutdown leaves a marker that lets the next start skip that; the fourth lesson reads it.

## Finding the partitions that need you

On a cluster with thousands of partitions, `--describe` of everything is too much to read. Four filters print only the partition lines that match, and no topic lines. Stop node 3 cleanly again, and try them:

```console runnable
$ klab kill 3
node 3 stopped

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal --under-replicated-partitions
	Topic: ledger	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 3	LastKnownElr: 
	Topic: stock	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 	LastKnownElr: 
	Topic: stock	Partition: 1	Leader: 2	Replicas: 2,3,1	Isr: 1,2	Elr: 	LastKnownElr: 
	Topic: stock	Partition: 2	Leader: 1	Replicas: 3,1,2	Isr: 1,2	Elr: 	LastKnownElr: 

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal --under-min-isr-partitions
	Topic: ledger	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 3	LastKnownElr: 

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal --at-min-isr-partitions
	Topic: stock	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 	LastKnownElr: 
	Topic: stock	Partition: 1	Leader: 2	Replicas: 2,3,1	Isr: 1,2	Elr: 	LastKnownElr: 
	Topic: stock	Partition: 2	Leader: 1	Replicas: 3,1,2	Isr: 1,2	Elr: 	LastKnownElr: 

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal --unavailable-partitions
```

Without `--topic` the filters cover every topic, in name order; `--exclude-internal` leaves out `__consumer_offsets` and the other internal topics, which klab's cluster creates with three replicas once something needs them. The last filter prints nothing: every partition has a leader. The ISR orders moved since the start (`stock-1` now reads `1,2`) as replicas left and rejoined, and `stock-1` is led by node 2 again: each time its leader stopped, the controller picked the first replica in its list that was still in sync.

| Filter | Prints a partition when | Means |
| --- | --- | --- |
| `--under-replicated-partitions` | ISR smaller than the replica list | a copy is missing or behind; the first alarm to watch |
| `--under-min-isr-partitions` | ISR smaller than `min.insync.replicas` | `acks=all` writes are refused right now |
| `--at-min-isr-partitions` | ISR equal to `min.insync.replicas` | one more loss and writes stop |
| `--unavailable-partitions` | no leader, or the leader is not live | nobody can read or write it |

The monitoring page has the same four as broker metrics, which a dashboard watches instead of a script: `UnderReplicatedPartitions`, `UnderMinIsrPartitionCount`, `AtMinIsrPartitionCount` under `kafka.server:type=ReplicaManager`, and `OfflinePartitionsCount` under `kafka.controller:type=KafkaController` ([monitoring](https://kafka.apache.org/44/operations/monitoring/)). On a healthy cluster all are zero; a broker going down raises the first at once; the second at any value above zero means some producer is failing now.

```console runnable
$ klab start 3
node 3 started
```

```mistakes
- **Believing the ISR is a majority.** It is every caught-up replica; a write is committed when all of them have it, however many that is.
- **Killing brokers with SIGKILL for restarts.** It skips the controlled shutdown: partitions stall for the session timeout, and the broker recovers its logs on start.
- **Raising `replica.lag.time.max.ms` to stop ISR flapping.** It hides a slow follower; a lagging replica in the ISR slows every `acks=all` write. Find out why it lags.
- **Stopping the next broker of a rolling restart before the ISRs are full again.** Wait until `--under-replicated-partitions` prints nothing.
```

## Practice

```quiz
id: isr-commit
question: When is a write to a Kafka partition committed?
options:
  - When a majority of the replicas have it
  - When the leader has written it to disk
  - text: When every replica in the ISR has it
    correct: true
  - When every replica in the replica list has it
explain: That is why any ISR member can become leader without losing a committed record.
```

```quiz
id: isr-crash
question: A broker loses power. Roughly how long until the controller takes it out of the ISRs, with the defaults?
options:
  - At once
  - text: About 9 seconds, the broker session timeout
    correct: true
  - 30 seconds, replica.lag.time.max.ms
  - 5 minutes
explain: The controller fences a broker whose heartbeats stop for broker.session.timeout.ms.
```

```quiz
id: isr-lag
question: Which setting removes a follower that is alive but has not caught up to the leader's log end?
options:
  - broker.session.timeout.ms
  - text: replica.lag.time.max.ms
    correct: true
  - replica.fetch.wait.max.ms
  - controlled.shutdown.enable
explain: The leader shrinks the ISR with an AlterPartition request after 30 seconds by default.
```

```quiz
id: isr-filters
question: Which describe filter lists the partitions where acks=all writes are being refused now?
options:
  - --under-replicated-partitions
  - text: --under-min-isr-partitions
    correct: true
  - --at-min-isr-partitions
  - --unavailable-partitions
explain: Under the minimum, acks=all fails with NOT_ENOUGH_REPLICAS.
```

```quiz
id: isr-f1
question: With the ISR model, how many replicas does a topic need to survive two failures without losing a committed record?
options:
  - 5
  - text: 3
    correct: true
  - 2
  - 4
explain: f+1 replicas tolerate f failures, as long as the ISR keeps every caught-up replica. A majority quorum would need 2f+1 = 5.
```

```command
id: isr-cmd-under
question: List the under-replicated partitions of every topic except the internal ones, on the cluster at localhost:9092.
accept:
  - kafka-topics.sh --bootstrap-server localhost:9092 --describe --exclude-internal --under-replicated-partitions
pattern: '^kafka-topics\.sh (?=.*--bootstrap-server localhost:9092)(?=.*--describe)(?=.*--exclude-internal)(?=.*--under-replicated-partitions)(?:--bootstrap-server localhost:9092|--describe|--exclude-internal|--under-replicated-partitions| )+$'
placeholder: kafka-topics.sh …
```

```task
id: isr-blocked
title: Which topics are refusing writes
goal: |
  Node 3 is down. Of the topics `alpha`, `beta` and `gamma`, find the ones whose ISR is now below their `min.insync.replicas`, and write their names, one per line, sorted, to `~/lab/isr/blocked.txt`. Leave node 3 stopped.
setup: |
  @include shared/cluster.sh
  cluster_up
  labdir isr
  ctopic alpha --partitions 2 --replication-factor 3 --config min.insync.replicas=2
  ctopic beta --partitions 1 --replication-factor 3 --config min.insync.replicas=3
  ctopic gamma --partitions 1 --replication-factor 3 --config min.insync.replicas=1
  klab kill 3 >/dev/null
folder: /home/learner/lab/isr
hints:
  - "`--under-min-isr-partitions` prints one line per partition, with the topic name in the second field. Name the three topics with `--topic alpha,beta,gamma`, or the lesson's `ledger` shows up too."
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic alpha,beta,gamma --under-min-isr-partitions | awk '{print $2}' | sort -u`"
checks:
  - name: node 3 is still stopped
    run: klab status | grep -c '^cluster node 3:'
    expect: "0"
  - name: blocked.txt names beta alone
    run: cat /home/learner/lab/isr/blocked.txt
    expect: beta
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic alpha,beta,gamma --under-min-isr-partitions | awk '{print $2}' | sort -u > ~/lab/isr/blocked.txt
```

```task
id: isr-heal
title: Heal the cluster
goal: |
  A node of the cluster is down and some partitions are under-replicated. Find which node it is, write its id to `~/lab/isr/down.txt`, then start it again and wait until no partition of any topic is under-replicated.
setup: |
  @include shared/cluster.sh
  cluster_up
  labdir isr
  rm -f /home/learner/lab/isr/down.txt
  ctopic stock --partitions 3 --replication-factor 3 --config min.insync.replicas=2
  klab kill 2 >/dev/null
folder: /home/learner/lab/isr
hints:
  - "`klab status` lists the nodes that run; `Replicas` lists one that `Isr` does not."
  - "`klab start N`, then repeat `kafka-topics.sh --bootstrap-server localhost:9092 --describe --under-replicated-partitions` until it prints nothing."
checks:
  - name: down.txt says 2
    run: cat /home/learner/lab/isr/down.txt
    expect: "2"
  - name: all three nodes run
    run: klab status | grep -c '^cluster node'
    expect: "3"
  - name: nothing is under-replicated
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --under-replicated-partitions 2>/dev/null | grep -c Partition
    expect: "0"
    within: 60
solution: |
  klab status
  echo 2 > ~/lab/isr/down.txt
  klab start 2
  i=0; while kafka-topics.sh --bootstrap-server localhost:9092 --describe --under-replicated-partitions | grep -q . && [ $i -lt 60 ]; do i=$((i+1)); sleep 1; done
```

## Back to one node

```console runnable
$ klab stop
stopped
```

Every node, crashed or not, is stopped and its data deleted, and the single node is back.
