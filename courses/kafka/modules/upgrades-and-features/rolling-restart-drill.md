---
id: rolling-restart-drill
title: A rolling restart drill
summary: "Step 1 of every upgrade is a rolling restart, and it only stays invisible to clients when it is gated: one node at a time, a health check between nodes that looks at partitions and at the KRaft quorum, the quorum's leader last, and a preferred leader election at the end. Write the health gate as a script, roll the three-node cluster under a live idempotent producer, and prove no record was lost."
minutes: 40
objectives:
  - Write a health gate that checks under-replicated, unavailable and at-min-ISR partitions, fenced brokers and the quorum's follower lag
  - Restart every node of a three-node cluster one at a time with `klab kill N` and `klab start N`, waiting on the gate between nodes
  - Restart the KRaft quorum's leader last, and say why
  - Explain what controlled shutdown does for leaders, and put leadership back with a preferred leader election
  - Keep an idempotent producer writing through the whole roll and prove with offsets that nothing was lost or duplicated
sources:
  - title: "Basic Kafka operations: graceful shutdown and balancing leadership"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Upgrading to 4.4.0"
    url: https://kafka.apache.org/44/getting-started/upgrade/
  - title: "KRaft: tools"
    url: https://kafka.apache.org/44/operations/kraft/
  - title: "TopicCommand.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/TopicCommand.java
  - title: "LeaderElectionCommand.java in Kafka 4.4"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/LeaderElectionCommand.java
---

## What changes from the cluster module

[[a-three-node-cluster]] restarted the three nodes one at a time and waited for `--under-replicated-partitions` to be empty between them. That is the core of it. An upgrade adds what an operator does when the roll is the real thing and clients are watching:

- a **gate** that is a script, so the same checks run before every node, written once and read by everyone on the change;
- more than one question in it: no partition with fewer copies than it should have, none with no leader, none one failure away from refusing writes, every broker registered and serving, the controllers caught up;
- an **order**: the KRaft quorum's leader last, so the quorum elects once, not up to three times;
- a **finish**: leaders put back on their preferred replicas, and proof that the producer lost nothing.

The node's software does not change here, since only 4.4 is installed: between `klab kill N` and `klab start N` is where a real upgrade switches `/opt/kafka` to the new release.

## The cluster and a producer

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ B=localhost:9092,localhost:9192,localhost:9292; Q=localhost:9093,localhost:9193,localhost:9293

$ kafka-topics.sh --bootstrap-server $B --create --topic drill --partitions 6 --replication-factor 3 --config min.insync.replicas=2
Created topic drill.

$ mkdir -p ~/lab/drill
```

`klab cluster` stops the lab's node and starts three combined nodes, each a broker and a controller with a 192 MB heap, in a static quorum. `B` lists all three brokers and `Q` all three controllers, so a tool reaches the cluster whichever node is down. The topic has three copies of each partition and accepts `acks=all` writes while two are in sync.

Start a producer that writes 3000 numbered records, one every 50 ms, for about two and a half minutes, in the background:

```console runnable
$ (for i in $(seq 1 3000); do echo $i; sleep 0.05; done | kcat -P -b $B -t drill -X enable.idempotence=true 2> ~/lab/drill/kcat.err) &
```

- The loop prints the numbers 1 to 3000 and ends; `kcat -P` sends each line as a record and exits when its input ends, after delivering what is left.
- **`-X enable.idempotence=true`**: librdkafka's idempotent producer, which also means `acks=all`. When a leader moves, the producer retries against the new one, and the broker drops any retry it already has, so a retry never writes a record twice ([[delivery-guarantees]]).
- `2> ~/lab/drill/kcat.err` keeps kcat's warnings in a file instead of on the terminal; the brackets and `&` run the whole pipeline in the background.

## The gate

```sh runnable
cat > ~/lab/drill/healthy.sh <<'EOF'
#!/bin/sh
# Prints "healthy" and exits 0 when the cluster may lose a node; otherwise prints why and exits 1.
B=localhost:9092,localhost:9192,localhost:9292
Q=localhost:9093,localhost:9193,localhost:9293
why=""
urp=$(kafka-topics.sh --bootstrap-server $B --describe --under-replicated-partitions 2>/dev/null | grep -c Partition:)
[ "$urp" = 0 ] || why="$why $urp under-replicated;"
off=$(kafka-topics.sh --bootstrap-server $B --describe --unavailable-partitions 2>/dev/null | grep -c Partition:)
[ "$off" = 0 ] || why="$why $off unavailable;"
atmin=$(kafka-topics.sh --bootstrap-server $B --describe --at-min-isr-partitions 2>/dev/null | grep -c Partition:)
[ "$atmin" = 0 ] || why="$why $atmin at min ISR;"
up=$(kafka-cluster.sh list-endpoints --bootstrap-server $B 2>/dev/null | grep -c ' unfenced ')
[ "$up" = 3 ] || why="$why $up of 3 brokers serving;"
lag=$(kafka-metadata-quorum.sh --bootstrap-controller $Q describe --status 2>/dev/null | awk '/^MaxFollowerLag:/ {print $2}')
[ -n "$lag" ] && [ "$lag" -lt 100 ] || why="$why quorum lag ${lag:-unknown};"
if [ -z "$why" ]; then echo healthy; else echo "not healthy:$why"; exit 1; fi
EOF
chmod +x ~/lab/drill/healthy.sh
```

Each check is one question:

- **`--under-replicated-partitions`**: partitions whose ISR is smaller than their replica list. Restarting a node while one exists takes a copy from a partition that is already short.
- **`--unavailable-partitions`**: partitions with no leader at all, offline. There should never be one.
- **`--at-min-isr-partitions`**: partitions whose ISR is exactly `min.insync.replicas`. One more node down and `acks=all` writes to them stop. With a node down this list is full; with all three back it must be empty.
- **`list-endpoints`**: every broker registered and `unfenced`, so serving. A broker that started but has not caught up with the metadata log is still `fenced`.
- **`MaxFollowerLag`**: how many records the slowest voter is behind the quorum's leader ([[kraft-and-the-controller]]). A controller that has just started catches up from the leader in a moment; until then it is a poor candidate to lead, and stopping another controller could leave the quorum without a majority of caught-up voters. 100 records is a generous bound; the idle quorum writes a no-op record every 500 ms.

`grep -c Partition:` counts the partition lines each `describe` prints, and each failure appends its reason to `why`. The script prints `healthy` or the reasons, and its exit status lets a loop wait on it. Each `kafka-topics.sh` run starts a JVM, so one pass takes several seconds.

```console runnable
$ ~/lab/drill/healthy.sh
healthy
```

## The order

```console runnable
$ L=$(kafka-metadata-quorum.sh --bootstrap-controller $Q describe --status | awk '/^LeaderId:/ {print $2}'); echo "quorum leader: $L"
quorum leader: 1

$ ORDER="$(for n in 1 2 3; do [ $n = $L ] || printf '%s ' $n; done)$L"; echo "order: $ORDER"
order: 2 3 1
```

Here node 1 leads the quorum, so the order is 2, 3, then 1; on another run the leader may be another node, and the order follows it.

Stopping a controller that is a follower changes nothing for the quorum: the leader keeps leading and the stopped node catches up when it returns. Stopping the leader forces an election, a short pause in metadata changes. Restart the leader first and the new leader may be a node you restart next, a second election; restart it last and there is one. NATS gives the same advice for its JetStream meta-leader, and Redpanda's maintenance mode moves leadership off a node before it stops (see the last lesson). `ORDER` lists the followers in id order, then the leader.

## The roll

For each node: stop it, start it, wait on the gate, for at most two minutes:

```console runnable
$ for n in $ORDER; do klab kill $n; klab start $n; i=0; until ~/lab/drill/healthy.sh >/dev/null || [ $i -ge 40 ]; do i=$((i + 1)); sleep 3; done; echo "node $n: $(~/lab/drill/healthy.sh)"; done
node 2 stopped
node 2 started
node 2: healthy
node 3 stopped
node 3 started
node 3: healthy
node 1 stopped
node 1 started
node 1: healthy
```

Each node came back healthy before the next was stopped. `klab kill N` sends the node SIGTERM and waits until the process is gone; `klab start N` starts it and waits for `Kafka Server started`. That line comes **before** the node is back in sync, which is why the gate runs after it. If a node never comes back healthy the loop gives up after 40 tries and prints why; on a real upgrade you would stop there.

While a node is down, the gate is not healthy, and says why. Run it in another terminal during the roll to see a line such as `not healthy: 4 at min ISR; 2 of 3 brokers serving;`.

### What a clean stop does

SIGTERM starts a **controlled shutdown**: the broker tells the active controller it wants to stop, the controller moves the leadership of every partition the broker leads to another in-sync replica and takes the broker out of the ISRs, and only then does the broker flush its logs and exit. The operations page says this makes "the leadership transfer faster and minimize the time each partition is unavailable to a few milliseconds" ([basic operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)). The producer sees `NOT_LEADER_OR_FOLLOWER` for a moment, refreshes its metadata and retries against the new leader. A `kill -9` would skip all that: the controller would wait `broker.session.timeout.ms` before it noticed. So an upgrade script stops brokers with SIGTERM and waits for the process to end, as `klab kill` and `kafka-server-stop.sh` do.

## After the roll: leaders

Each controlled shutdown moved the stopped node's leaderships to the others, and a returning node leads nothing. After a full roll the leaders are wherever the last shutdowns put them:

```console runnable
$ kafka-topics.sh --bootstrap-server $B --describe --topic drill | awk '/Partition:/ {split($8, r, ","); print $4, "leader", $6, "preferred", r[1]}'
0 leader 2 preferred 2
1 leader 3 preferred 3
2 leader 2 preferred 1
3 leader 2 preferred 3
4 leader 2 preferred 2
5 leader 3 preferred 1
```

The **preferred** leader of a partition is the first broker in its replica list, `r[1]` after splitting the `Replicas:` field; the awk prints the partition number (`$4`), its current leader (`$6`) and that first replica. Node 1, restarted last, leads nothing: partitions 2 and 5 prefer it but are led by nodes 2 and 3, and partition 3 prefers node 3 but is led by node 2. Which partitions end up away from home depends on the order of the roll. The controller puts leadership back on its own within `leader.imbalance.check.interval.seconds` (300 s) while `auto.leader.rebalance.enable=true`, as [[a-three-node-cluster]] read. An upgrade does not wait five minutes:

```console runnable
$ kafka-leader-election.sh --bootstrap-server $B --election-type preferred --all-topic-partitions
Successfully completed leader election (PREFERRED) for partitions drill-5, drill-2, drill-3
```

- **`--election-type preferred`**: move each partition's leadership to its preferred replica if that replica is in the ISR.
- **`--all-topic-partitions`**: every partition of every topic. `--topic T --partition P` names one partition instead, and `--path-to-json-file` a list.
- `Successfully completed` lists the partitions that moved: exactly the three the table showed away from their preferred replica. With `--all-topic-partitions` the controller leaves out the partitions whose preferred replica already leads; name partitions with `--topic` or a JSON file and those come back on a second line, `Valid replica already elected for partitions ...`. No group has run on this cluster, so there is no `__consumer_offsets` topic to list.

Run the gate once more; electing leaders does not change any ISR, so it should still say `healthy`.

## Did the producer lose anything?

```console runnable
$ wait; cat ~/lab/drill/kcat.err | head -3
%4|1794711908.822|GETPID|rdkafka#producer-1| [thrd:main]: Failed to acquire idempotence PID from broker localhost:9192/2: Broker: Coordinator load in progress: retrying
%6|1794711918.759|FAIL|rdkafka#producer-1| [thrd:localhost:9192/2]: localhost:9192/2: Disconnected: connection closed by peer: receive 0 after POLLIN (after 10401ms in state UP)
%6|1794711945.332|FAIL|rdkafka#producer-1| [thrd:localhost:9292/3]: localhost:9292/3: Disconnected: connection closed by peer: receive 0 after POLLIN (after 22249ms in state UP)

$ kafka-get-offsets.sh --bootstrap-server $B --topic drill | awk -F: '{s += $3} END {print s}'
3000

$ kcat -b $B -C -t drill -e -q | sort -n | uniq | wc -l
3000
```

`wait` blocks until the background producer finishes, which is when its loop has printed all 3000 numbers. `kcat.err` holds what librdkafka logged, one line each: `%` and a syslog level (4 a warning, 6 information), a Unix timestamp, a tag and the message. The `GETPID` warning came as the producer started: it asked broker 2 for its idempotent producer id, and the broker, which had not yet been handed a block of ids by the controller, answered `Coordinator load in progress`; librdkafka retried. The `FAIL ... Disconnected` lines are the connections to nodes 2 and 3 closing as the roll stopped them, and the producer reconnected. Retries and disconnects are not losses; only a delivery error would be. `kafka-get-offsets.sh` prints one `topic:partition:offset` line per partition, and the sum of the end offsets is the number of records written: 3000, none missing and, thanks to idempotence, none twice. The second count reads every record back (`-C` consume, `-e` exit at the end, `-q` quiet) and counts the distinct numbers: 3000 again.

Stop the cluster, which brings the lab's node back:

```console runnable
$ klab stop
stopped
```

```mistakes
- **Taking "Kafka Server started" as healthy.** It comes before the node has caught up; wait on the gate.
- **Gating on under-replicated partitions alone.** A fenced broker or a lagging controller also make the next stop dangerous.
- **Restarting the quorum leader first.** Restart it last, and the quorum elects once.
- **Stopping with `kill -9`.** Without controlled shutdown, producers wait out the session timeout instead of a few milliseconds.
- **Leaving leaders where the roll put them.** Run a preferred election, or the last node restarted leads nothing until the controller rebalances.
- **Reading producer retry warnings as data loss.** Count the records.
```

## Practice

```quiz
id: rr-at-min
question: "What does `--at-min-isr-partitions` list?"
options:
  - Partitions with no leader
  - text: Partitions whose ISR is exactly min.insync.replicas, one failure away from refusing acks=all writes
    correct: true
  - Partitions below min.insync.replicas
  - Partitions whose leader is not preferred
explain: Below it is --under-min-isr-partitions.
```

```quiz
id: rr-leader-last
question: Why restart the KRaft quorum's leader last?
options:
  - It holds the data
  - text: Stopping it forces an election; restarting it last means one election instead of possibly several
    correct: true
  - Followers cannot start while it runs
  - Its log must be flushed first
explain: Stopping a follower controller does not change the leader.
```

```quiz
id: rr-controlled
question: What does a broker do on SIGTERM, with the defaults?
options:
  - Exits at once
  - text: Asks the controller to move its leaderships to other in-sync replicas, then flushes and exits
    correct: true
  - Waits for every consumer to disconnect
  - Copies its data to another broker
explain: Controlled shutdown makes the leadership move take milliseconds.
```

```quiz
id: rr-preferred
question: After a full rolling restart, what does `kafka-leader-election.sh --election-type preferred --all-topic-partitions` do?
options:
  - Elects new controllers
  - text: Moves each partition's leadership back to the first replica in its list, where that replica is in the ISR
    correct: true
  - Rebuilds the ISRs
  - Moves replicas between brokers
explain: Replicas stay where they are; only leadership moves.
```

```quiz
id: rr-started
question: A node's log says "Kafka Server started". Can you stop the next node?
options:
  - Yes, it is up
  - text: Not yet; wait until nothing is under-replicated and every broker is unfenced
    correct: true
  - Only if it is the quorum leader
  - Only after five minutes
explain: The line comes before the node has caught up.
```

```task
id: rr-drill
title: Roll the cluster, leader last
goal: |
  A three-node cluster runs with a topic `drill` (6 partitions, 3 replicas, `min.insync.replicas=2`). Restart all three nodes, one at a time, with `klab kill N` and `klab start N`, the KRaft quorum's leader **last**. Before stopping each next node, wait until no partition is under-replicated and all three brokers are unfenced. Then move every partition's leadership back to its preferred replica. Leave all three nodes running.
setup: |
  @include shared/old.sh
  @include shared/cluster.sh
  fresh_cluster
  ctopic drill --partitions 6 --replication-factor 3 --config min.insync.replicas=2
  mkdir -p /home/learner/lab/drill
  i=0; until [ -n "$(qleader)" ] || [ $i -ge 30 ]; do i=$((i + 1)); sleep 1; done
  qleader > /home/learner/lab/drill/.leader
folder: /home/learner/lab/drill
hints:
  - "The leader: `kafka-metadata-quorum.sh --bootstrap-controller localhost:9093,localhost:9193,localhost:9293 describe --status`, the `LeaderId` line."
  - "The lesson's loop does the roll; write the healthy.sh script first, or wait on `--under-replicated-partitions` being empty."
  - "`kafka-leader-election.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --election-type preferred --all-topic-partitions`"
checks:
  - name: every node has started twice
    run: for n in 1 2 3; do cat /var/lib/klab/n$n/logs/server.log* 2>/dev/null | grep -c 'Kafka Server started'; done
    match: '[2-9]\n[2-9]\n[2-9]'
  - name: the quorum's leader was restarted last
    run: |
      L=$(cat /home/learner/lab/drill/.leader)
      [ -n "$L" ] || { echo "no leader recorded"; exit 0; }
      t() { cat /var/lib/klab/n$1/logs/server.log* 2>/dev/null | grep 'Kafka Server started' | sort | tail -1 | cut -c2-24; }
      tl=$(t $L)
      for n in 1 2 3; do
        [ "$n" = "$L" ] && continue
        awk -v a="$(t $n)" -v b="$tl" 'BEGIN { exit !(a < b) }' || { echo "node $n started after the leader, node $L"; exit 0; }
      done
      echo "leader last"
    expect: leader last
  - name: all three run
    run: klab status | grep -c '^cluster node'
    expect: "3"
  - name: nothing is under-replicated
    run: |
      kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --under-replicated-partitions 2>/dev/null | grep -c Partition:
    expect: "0"
    within: 60
  - name: every partition of drill is led by its preferred replica
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic drill 2>/dev/null | awk '/Partition:/ {n++; split($8, r, ","); if ($6 != r[1]) bad++} END {print n + 0, bad + 0}'
    expect: "6 0"
    within: 60
solution: |
  B=localhost:9092,localhost:9192,localhost:9292; Q=localhost:9093,localhost:9193,localhost:9293
  L=$(kafka-metadata-quorum.sh --bootstrap-controller $Q describe --status | awk '/^LeaderId:/ {print $2}')
  ORDER="$(for n in 1 2 3; do [ $n = $L ] || printf '%s ' $n; done)$L"
  for n in $ORDER; do klab kill $n; klab start $n; i=0; until [ -z "$(kafka-topics.sh --bootstrap-server $B --describe --under-replicated-partitions)" ] && [ "$(kafka-cluster.sh list-endpoints --bootstrap-server $B | grep -c ' unfenced ')" = 3 ] || [ $i -ge 60 ]; do i=$((i + 1)); sleep 2; done; done
  kafka-leader-election.sh --bootstrap-server $B --election-type preferred --all-topic-partitions
```

```task
id: rr-gate
title: Write the health gate
goal: |
  Write an executable script `/home/learner/lab/drill/healthy.sh` that prints exactly `healthy` when the three-node cluster has no under-replicated, unavailable or at-min-ISR partition, all three brokers unfenced and a quorum follower lag under 100, and otherwise prints a line starting `not healthy` and exits 1. The lesson's script does it.
setup: |
  @include shared/old.sh
  @include shared/cluster.sh
  cluster_up
  ctopic gate --partitions 3 --replication-factor 3 --config min.insync.replicas=2
  mkdir -p /home/learner/lab/drill
optional: true
folder: /home/learner/lab/drill
hints:
  - "Copy the heredoc from the lesson, then `chmod +x ~/lab/drill/healthy.sh`."
checks:
  - name: the script is executable
    run: "[ -x /home/learner/lab/drill/healthy.sh ] && echo executable || echo missing"
    expect: executable
  - name: it says healthy on a healthy cluster
    run: /home/learner/lab/drill/healthy.sh 2>/dev/null; echo "exit $?"
    expect: |
      healthy
      exit 0
    within: 60
  - name: it asks about at-min-ISR partitions and the quorum
    run: grep -c -e '--at-min-isr-partitions' -e 'MaxFollowerLag' /home/learner/lab/drill/healthy.sh
    match: '[2-9]'
solution: |
  cat > ~/lab/drill/healthy.sh <<'EOF'
  #!/bin/sh
  B=localhost:9092,localhost:9192,localhost:9292
  Q=localhost:9093,localhost:9193,localhost:9293
  why=""
  urp=$(kafka-topics.sh --bootstrap-server $B --describe --under-replicated-partitions 2>/dev/null | grep -c Partition:)
  [ "$urp" = 0 ] || why="$why $urp under-replicated;"
  off=$(kafka-topics.sh --bootstrap-server $B --describe --unavailable-partitions 2>/dev/null | grep -c Partition:)
  [ "$off" = 0 ] || why="$why $off unavailable;"
  atmin=$(kafka-topics.sh --bootstrap-server $B --describe --at-min-isr-partitions 2>/dev/null | grep -c Partition:)
  [ "$atmin" = 0 ] || why="$why $atmin at min ISR;"
  up=$(kafka-cluster.sh list-endpoints --bootstrap-server $B 2>/dev/null | grep -c ' unfenced ')
  [ "$up" = 3 ] || why="$why $up of 3 brokers serving;"
  lag=$(kafka-metadata-quorum.sh --bootstrap-controller $Q describe --status 2>/dev/null | awk '/^MaxFollowerLag:/ {print $2}')
  [ -n "$lag" ] && [ "$lag" -lt 100 ] || why="$why quorum lag ${lag:-unknown};"
  if [ -z "$why" ]; then echo healthy; else echo "not healthy:$why"; exit 1; fi
  EOF
  chmod +x ~/lab/drill/healthy.sh
```
