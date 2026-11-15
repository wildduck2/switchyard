---
id: killing-a-broker
title: Killing a broker
summary: "A broker going down is a normal day for a Kafka cluster, and the clients are built for it. Stop a node while a producer writes three thousand acknowledged records, read the warnings it logs as it chases the moved leaders, and count every record afterwards with none lost and none twice. Then stop the node that coordinates a consumer group, watch the coordinator move, and let the group carry on from its committed offset. Bring nodes back, watch them catch up, and do a rolling restart the safe way."
minutes: 40
objectives:
  - Stop a broker while a producer runs, and read the producer's disconnect and `NOT_LEADER_OR_FOLLOWER` warnings
  - Prove with the verifiable producer and a full read that no acknowledged record was lost or written twice
  - Find a consumer group's coordinator, stop it, and see the group move to another broker and resume from its commit
  - Bring a broker back with `klab start` and wait until it is back in every ISR
  - Do a rolling restart one node at a time, and say what to wait for between nodes
sources:
  - title: "Basic Kafka operations: graceful shutdown"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Design: replication"
    url: https://kafka.apache.org/44/design/design/#replication
  - title: "Producer configs: retries, delivery.timeout.ms, enable.idempotence"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "Consumer configs: session.timeout.ms"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
resources:
  - title: "Monitoring"
    url: https://kafka.apache.org/44/operations/monitoring/
    kind: docs
    note: The broker and client metrics to watch during a restart, such as UnderReplicatedPartitions.
---

## Failure is routine

The operations page starts from the fact that brokers stop: "The Kafka cluster will automatically detect any broker shutdown or failure and elect new leaders for the partitions on that machine. This will occur whether a server fails or it is brought down intentionally for maintenance or configuration changes" ([operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)). [[replication-and-isr]] watched that from inside: how fast a stopped node leaves the ISR, cleanly or by a crash. This lesson watches it from the clients' side, which is what an application owner sees: does the producer lose anything, does the consumer stop, and what has to happen before the next node can go.

Start the cluster and a topic that keeps three copies and needs two:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ B=localhost:9092,localhost:9192,localhost:9292

$ kafka-topics.sh --bootstrap-server $B --create --topic pay --partitions 3 --replication-factor 3 --config min.insync.replicas=2
Created topic pay.

$ mkdir -p ~/lab/kill
```

`B` holds the three brokers, so every command below has a bootstrap list that survives any one node being down.

## A producer through a failure

`kafka-verifiable-producer.sh` writes the numbers 0, 1, 2, ... as values and prints one JSON line per acknowledgement, which makes it easy to count what the cluster promised to keep ([[delivery-guarantees]] read its output). Start it in the background, at 100 records a second for 3,000 records, so it runs about 30 seconds:

```console runnable
$ kafka-verifiable-producer.sh --bootstrap-server $B --topic pay --max-messages 3000 --throughput 100 --acks -1 > ~/lab/kill/produced.json 2> ~/lab/kill/producer.log &

$ w=0; until grep -q producer_send_success ~/lab/kill/produced.json 2>/dev/null || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done; echo writing
writing
```

- **`--throughput 100`**: at most 100 records a second, so the run lasts long enough to stop a node in the middle.
- **`--acks -1`**: `acks=all`, the default; each acknowledgement means two or three in-sync replicas have the record.
- **`> produced.json`**: the JSON lines; **`2> producer.log`**: the producer's own log, where its warnings go.
- **`&`**: run in the background, so the terminal is free. In your terminal the shell prints the job number and process id, such as `[1] 2210`.

The `until` loop waits for the first acknowledgement, and gives up after 60 tries so a producer that never writes cannot hang the terminal. Now look at who leads, stop node 2, the leader of partition 1, and look again. kcat starts in milliseconds and uses no Java, which matters with four JVMs on the machine:

```console runnable
$ kcat -b $B -L -t pay | grep 'partition '
    partition 0, leader 1, replicas: 1,2,3, isrs: 1,2,3
    partition 1, leader 2, replicas: 2,3,1, isrs: 2,3,1
    partition 2, leader 3, replicas: 3,1,2, isrs: 3,1,2

$ klab kill 2
node 2 stopped

$ kcat -b $B -L -t pay 2>/dev/null | grep 'partition '
    partition 0, leader 1, replicas: 1,2,3, isrs: 1,3
    partition 1, leader 3, replicas: 2,3,1, isrs: 3,1
    partition 2, leader 3, replicas: 3,1,2, isrs: 3,1
```

Partition 1 moved to node 3, the next replica in its list (`2,3,1`) that was in sync, and node 2 left all three ISRs. Each ISR still has two members, `min.insync.replicas=2`, so `acks=all` writes go on. Wait for the producer to finish:

```console runnable
$ wait; tail -1 ~/lab/kill/produced.json
{"timestamp":1794705417963,"name":"tool_data","sent":3000,"acked":3000,"target_throughput":100,"avg_throughput":99.88346928583319}

$ grep -c producer_send_error ~/lab/kill/produced.json
0
```

`wait` returns when the background job ends. The last line is the tool's summary: 3,000 sent, 3,000 acknowledged, at an average of just under the 100 a second asked for, and not one `producer_send_error`. The node went away in the middle of the run, and the application saw nothing. What it did see is in its log:

```console runnable
$ grep WARN ~/lab/kill/producer.log
[2026-11-15 01:16:33,125] WARN [Producer clientId=producer-1] Connection to node 2 (localhost/127.0.0.1:9192) could not be established. Node may not be available. (org.apache.kafka.clients.NetworkClient)
```

One warning, and it is only a warning. When node 2 exited, the producer's connection to it closed; a closed connection makes the producer ask a live broker for new metadata, as an error would, and that told it node 3 now leads `pay-1`. Its attempt to connect to node 2 again was refused, which is this line. No send failed, so nothing else was logged.

A batch can also reach node 2 in the moment between giving up `pay-1` and exiting. Node 2 then refuses it, and the producer logs two more warnings:

1. **`Got error produce response with correlation id ... on topic-partition pay-1, retrying (2147483646 attempts left). Error: NOT_LEADER_OR_FOLLOWER`**: the batch will be retried; `retries` defaults to the largest int, and `delivery.timeout.ms` (2 minutes) is what really bounds the retrying ([[delivery-guarantees]]).
2. **`Received invalid metadata error in produce request on partition pay-1 due to ... Going to request metadata update now`**: the error means the producer's map is stale, so it asks for new metadata, learns that node 3 leads `pay-1`, and sends the retry there.

This run had no such batch. Either way the application sees no error.

With idempotence on (the default, since `acks=all`), a retried batch that node 2 had in fact written before it stepped down cannot be written twice: the new leader has the producer's sequence numbers from the replicated log. Count it. The topic should hold exactly the numbers 0 to 2999, once each:

```console runnable
$ timeout 60 kcat -b $B -C -t pay -o beginning -e -q -f '%s\n' > ~/lab/kill/read.txt; wc -l < ~/lab/kill/read.txt
3000

$ sort -n ~/lab/kill/read.txt | uniq -d | wc -l
0
```

`-C -o beginning -e` reads every partition from the start and exits at the end, `-q` drops kcat's own messages, and `-f '%s\n'` prints only each value. `timeout 60` stops it if a partition were stuck without a leader. `uniq -d` prints lines that occur more than once, after `sort -n` has put equal ones next to each other: none. 3,000 lines, no duplicates: nothing acknowledged was lost, and nothing was written twice.

A crash instead of a clean stop gives the same count, with a longer gap: for the 9 seconds of `broker.session.timeout.ms`, the controller still thinks the dead node leads its partitions, and the producer retries into nothing until it is fenced and new leaders are elected. Retries and `delivery.timeout.ms` cover that gap. A producer with `acks=1` is another story, which [[delivery-guarantees]] told: a leader that crashes can take acknowledged records with it.

## The node comes back

```console runnable
$ klab start 2
node 2 started

$ w=0; until [ -z "$(kafka-topics.sh --bootstrap-server $B --describe --topic pay --under-replicated-partitions)" ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done; kcat -b $B -L -t pay | grep 'partition '
    partition 0, leader 1, replicas: 1,2,3, isrs: 1,2,3
    partition 1, leader 3, replicas: 2,3,1, isrs: 1,2,3
    partition 2, leader 3, replicas: 3,1,2, isrs: 1,2,3
```

The loop asks once a second for under-replicated partitions of `pay` until there are none, and gives up after 60 tries. Node 2 fetched the records written while it was down, from each partition's leader, and was added back to each ISR when it had caught up. It leads nothing: `pay-1` stays with node 3. The next lesson moves leadership back.

## The group's coordinator

A consumer group needs a broker too. Its **group coordinator** is the broker that leads the partition of `__consumer_offsets` the group's id hashes to; it tracks the members, runs rebalances and stores the commits ([[consumer-groups]]). Read half of `pay` in a group, which also creates `__consumer_offsets` with three replicas:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server $B --topic pay --group audit --from-beginning --max-messages 1500 --timeout-ms 30000 > ~/lab/kill/first.txt 2>/dev/null; wc -l < ~/lab/kill/first.txt
1500

$ kafka-consumer-groups.sh --bootstrap-server $B --describe --group audit --state

Consumer group 'audit' has no active members.

GROUP           COORDINATOR (ID)          ASSIGNMENT-STRATEGY  STATE                #MEMBERS
audit           localhost:9092  (1)       -                    Empty                0
```

`--max-messages 1500` stops after 1,500 records and `--timeout-ms 30000` is the hard stop if fewer came; on exit the consumer commits the offsets of what it printed. `2>/dev/null` hides the tool's stderr, including the KIP-848 notice every console consumer prints first (it uses the classic group protocol unless told otherwise; [[rebalancing]] compared the two). The group is `Empty` now that its only member left. The line `Consumer group 'audit' has no active members.` says the same; the tool writes it to stderr, and prints a blank line before the table either way. `COORDINATOR (ID)` says node 1 holds the group. Stop that node:

```console runnable
$ C=$(kafka-consumer-groups.sh --bootstrap-server $B --describe --group audit --state 2>/dev/null | sed -n 's/.*(\([0-9]*\)).*/\1/p'); echo $C
1

$ klab kill $C
node 1 stopped

$ kafka-consumer-groups.sh --bootstrap-server $B --describe --group audit --state 2>/dev/null

GROUP           COORDINATOR (ID)          ASSIGNMENT-STRATEGY  STATE                #MEMBERS
audit           localhost:9192  (2)       -                    Empty                0
```

`sed -n 's/.*(\([0-9]*\)).*/\1/p'` prints the digits between parentheses, here `1`, on the one line that has them. With `2>/dev/null` the `no active members` line is gone too. Node 1 stopped cleanly, the leader of the group's `__consumer_offsets` partition moved to another replica, node 2, and that broker loaded the group's commits from the partition and became its coordinator. Nothing about the group was lost, because the commits are records in a replicated topic like any other. Read the rest:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server $B --topic pay --group audit --max-messages 1500 --timeout-ms 30000 > ~/lab/kill/second.txt 2>/dev/null; wc -l < ~/lab/kill/second.txt
269

$ cat ~/lab/kill/first.txt ~/lab/kill/second.txt | sort -n | uniq | wc -l
1769
```

The second run had no `--from-beginning` and did not need one: the group has commits, and it went on from them. `sort -n | uniq` counts 1,769 distinct values, the first run's 1,500 plus the second's 269, so not one record was read twice. This run ended at 269, not 1,500, because 30 seconds passed with no record (`--timeout-ms`), and the group has not read the rest of `pay`: `kafka-consumer-groups.sh --bootstrap-server $B --describe --group audit` shows, per partition, where the group is (`CURRENT-OFFSET`) and how much is left (`LAG`). A consumer that was running when its coordinator stopped would see a short pause and a log line about the coordinator being unavailable, find the new one, and rejoin; with `session.timeout.ms` (45 seconds) on the classic protocol, it is not thrown out of the group for a pause that short.

```console runnable
$ klab start $C
node 1 started
```

## A rolling restart

Upgrades and config changes restart every broker, and the cluster keeps serving if they go one at a time and each is back in sync before the next goes. For each node:

1. Stop it cleanly (SIGTERM, `kafka-server-stop.sh`, or here `klab kill N`), so it hands its leaderships over and flushes its logs; the operations page says controlled shutdown makes "the leadership transfer faster and minimize the time each partition is unavailable to a few milliseconds".
2. Start it.
3. Wait until `--under-replicated-partitions` prints nothing for the whole cluster. Until then some partitions have one copy fewer, and stopping the next node could take them under `min.insync.replicas`, or offline.
4. Then the next node. On combined nodes, never two at once: the quorum needs two of the three controllers.

After the last node, the leaders are wherever the shutdowns pushed them; the next lesson puts them back.

```mistakes
- **Restarting the next broker before the ISRs are full.** A partition at its minimum goes under it, and `acks=all` writes stop.
- **One broker in a client's bootstrap list during a restart.** The client cannot start while that broker is down.
- **Reading producer warnings as failures.** `NOT_LEADER_OR_FOLLOWER` and disconnects during a broker stop are retried; only `producer_send_error` or an exception in the callback is a lost send.
- **Setting `delivery.timeout.ms` shorter than a failover.** The producer gives up before new leaders are elected.
- **Thinking the coordinator holds the group in memory only.** Its state is in `__consumer_offsets`, replicated, and another broker takes it over.
```

## Practice

```quiz
id: kb-warn
question: 'During a broker stop, the producer logs "Got error produce response ... retrying ... Error: NOT_LEADER_OR_FOLLOWER". What happens to the batch?'
options:
  - It is lost
  - It is written twice
  - text: The producer refreshes its metadata and retries it against the new leader
    correct: true
  - It waits until the old leader returns
explain: The error is retriable; with idempotence a retry is not duplicated.
```

```quiz
id: kb-coordinator
question: Which broker is a consumer group's coordinator?
options:
  - The active controller
  - The first broker in the consumer's bootstrap list
  - text: The leader of the __consumer_offsets partition that the group id maps to
    correct: true
  - Every broker, in turn
explain: When that leader changes, the coordinator moves with it.
```

```quiz
id: kb-rolling
question: In a rolling restart, what do you wait for before stopping the next broker?
options:
  - Five minutes, for the leader rebalance
  - text: No partition under-replicated anywhere in the cluster
    correct: true
  - The node's server.log to say "Kafka Server started"
  - Every consumer group to be Stable
explain: The node logs "Kafka Server started" before it has caught up.
```

```quiz
id: kb-crash-gap
question: A broker crashes instead of stopping cleanly. What do producers to the partitions it led notice?
options:
  - Nothing; the switch is instant
  - text: Retries for several seconds, until the controller fences it after broker.session.timeout.ms and elects new leaders
    correct: true
  - Immediate errors in the application
  - Duplicates
explain: A clean stop hands leadership over first; a crash waits for the session timeout.
```

```task
id: kb-rolling-restart
title: A rolling restart
goal: |
  Restart all three nodes of the cluster, one at a time, with `klab kill N` and `klab start N`. Before stopping each next node, wait until no partition is under-replicated. End with all three running and nothing under-replicated.
setup: |
  @include shared/cluster.sh
  fresh_cluster
  ctopic orders --partitions 3 --replication-factor 3 --config min.insync.replicas=2
folder: /home/learner
hints:
  - "For node 1: `klab kill 1`, `klab start 1`, then repeat `kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --under-replicated-partitions` until it prints nothing."
  - "A loop does the wait: `w=0; until [ -z \"$(kafka-topics.sh ... --under-replicated-partitions)\" ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done`"
checks:
  - name: every node has started twice
    run: for n in 1 2 3; do cat /var/lib/klab/n$n/logs/server.log* 2>/dev/null | grep -c 'Kafka Server started'; done
    match: '([2-9]|[1-9][0-9])\n([2-9]|[1-9][0-9])\n([2-9]|[1-9][0-9])'
  - name: all three run
    run: klab status | grep -c '^cluster node'
    expect: "3"
  - name: nothing is under-replicated
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --under-replicated-partitions 2>/dev/null | grep -c Partition
    expect: "0"
    within: 60
solution: |
  B=localhost:9092,localhost:9192,localhost:9292
  for n in 1 2 3; do klab kill $n; klab start $n; i=0; until [ -z "$(kafka-topics.sh --bootstrap-server $B --describe --under-replicated-partitions)" ] || [ $i -ge 90 ]; do i=$((i + 1)); sleep 1; done; done
```

```task
id: kb-coordinator-move
title: Move a group's coordinator
goal: |
  The group `billing` has read the topic `invoices` and committed. Find the node that coordinates it, stop that node with `klab kill`, and write the id of the node that coordinates `billing` afterwards to `~/lab/kill/coordinator.txt`.
setup: |
  @include shared/cluster.sh
  cluster_up
  labdir kill
  rm -f /home/learner/lab/kill/coordinator.txt
  ctopic invoices --partitions 3 --replication-factor 3
  seq 1 30 | kcat -b $B3 -P -t invoices
  kafka-console-consumer.sh --bootstrap-server $B3 --topic invoices --group billing --from-beginning --max-messages 30 --timeout-ms 30000 >/dev/null 2>&1
  kafka-consumer-groups.sh --bootstrap-server $B3 --describe --group billing --state 2>/dev/null | sed -n 's/.*(\([0-9]*\)).*/\1/p' > /home/learner/lab/kill/.before
folder: /home/learner/lab/kill
hints:
  - "`kafka-consumer-groups.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --group billing --state` shows `COORDINATOR (ID)`."
  - "After `klab kill N`, run the same command again; it may take a few seconds to name the new one."
checks:
  - name: the old coordinator is stopped
    run: klab status | grep -c "^cluster node $(cat /home/learner/lab/kill/.before):"
    expect: "0"
  - name: two nodes run
    run: klab status | grep -c '^cluster node'
    expect: "2"
  - name: coordinator.txt names the coordinator now
    run: |
      now=$(kafka-consumer-groups.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --group billing --state 2>/dev/null | sed -n 's/.*(\([0-9]*\)).*/\1/p')
      [ -n "$now" ] && [ "$now" = "$(cat /home/learner/lab/kill/coordinator.txt)" ] && [ "$now" != "$(cat /home/learner/lab/kill/.before)" ] && echo moved
    expect: moved
    within: 30
solution: |
  B=localhost:9092,localhost:9192,localhost:9292
  C=$(kafka-consumer-groups.sh --bootstrap-server $B --describe --group billing --state 2>/dev/null | sed -n 's/.*(\([0-9]*\)).*/\1/p')
  klab kill $C
  for i in $(seq 1 60); do N=$(kafka-consumer-groups.sh --bootstrap-server $B --describe --group billing --state 2>/dev/null | sed -n 's/.*(\([0-9]*\)).*/\1/p'); [ -n "$N" ] && [ "$N" != "$C" ] && break; sleep 1; done
  echo $N > ~/lab/kill/coordinator.txt
```

## Back to one node

```console runnable
$ klab stop
stopped
```
