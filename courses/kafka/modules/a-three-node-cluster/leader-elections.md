---
id: leader-elections
title: Leader elections
summary: "Every change of a partition's leader is an election run by the active controller, and there are four kinds: after a failure, during a controlled shutdown, back to the preferred replica, and unclean. Leave a cluster unbalanced after a restart and count the leaders per broker, read the auto-rebalance settings, then move leadership back at once with kafka-leader-election.sh, for one partition, a list in a JSON file, or everything."
minutes: 40
objectives:
  - Name the four kinds of leader election and which replicas each may choose from
  - Define the preferred replica and see why a restarted broker leads nothing
  - Read `auto.leader.rebalance.enable` and `leader.imbalance.check.interval.seconds`, and say what the controller does every interval
  - Run a preferred election with `kafka-leader-election.sh` for a partition, a JSON list and all partitions, and read its three kinds of answer
  - Explain what a controlled shutdown does to leadership, and why it is an election too
sources:
  - title: "Basic Kafka operations: balancing leadership, graceful shutdown"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Broker configs: auto.leader.rebalance.enable, leader.imbalance.check.interval.seconds"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Design: replica management"
    url: https://kafka.apache.org/44/design/design/#replication
  - title: "Eligible leader replicas"
    url: https://kafka.apache.org/44/operations/eligible-leader-replicas/
resources:
  - title: "KIP-460: Admin Leader Election RPC"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-460%3A+Admin+Leader+Election+RPC
    kind: spec
    note: Where kafka-leader-election.sh and the preferred and unclean election types come from.
  - title: "Cruise Control"
    url: https://github.com/linkedin/cruise-control
    kind: tool
    note: The usual tool for balancing leaders and replicas by load on large clusters, beyond the preferred-leader rule.
---

## Who leads, and who decides

A partition's leader takes every write and, by default, every read, so the leaders are where a cluster's work is. The **active controller** alone chooses leaders. Each time it picks a new one it writes a record to the metadata log with the new leader and a higher **leader epoch**, every broker applies it, and the old leader, if it is alive, becomes a follower ([[replication-and-isr]] followed the epoch). There are four reasons it does so:

| Election | Happens when | The controller may choose |
| --- | --- | --- |
| **After a failure** | the leader is fenced: its heartbeats stopped for `broker.session.timeout.ms` | a live member of the ISR; if the ISR has none, an unfenced eligible leader replica (ELR) |
| **Controlled shutdown** | the leader asks to stop (SIGTERM) | another live member of the ISR, before the old leader exits |
| **Preferred** | the auto-rebalance check runs, or an operator runs `kafka-leader-election.sh --election-type preferred` | only the preferred replica, and only if it is alive and in the ISR |
| **Unclean** | allowed by `unclean.leader.election.enable`, or forced with `--election-type unclean`, when no ISR or ELR member can lead | any live replica, even one missing committed records |

The first three never lose a committed record, because they only choose replicas that have all of them. The fourth trades that for availability; the next lesson is about it. A fifth trigger, changing a partition's replica list with `kafka-reassign-partitions.sh`, is [[reassignment-and-scaling]]'s.

## The preferred replica

The operations page: "If the list of replicas for a partition is 1,5,9 then node 1 is preferred as the leader to either node 5 or 9 because it is earlier in the replica list" ([operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)). When a topic is created, the controller rotates the first replica across the brokers, "we attempt to balance partitions within a cluster in a round-robin fashion" ([design](https://kafka.apache.org/44/design/design/#replication)), so if every partition is led by its preferred replica, leadership is spread evenly.

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ B=localhost:9092,localhost:9192,localhost:9292

$ kafka-topics.sh --bootstrap-server $B --create --topic balance --partitions 6 --replication-factor 3
Created topic balance.

$ kafka-topics.sh --bootstrap-server $B --describe --topic balance | awk '/Partition:/ {split($8, r, ","); print $4, "leader", $6, "preferred", r[1]}'
0 leader 1 preferred 1
1 leader 2 preferred 2
2 leader 3 preferred 3
3 leader 3 preferred 3
4 leader 2 preferred 2
5 leader 1 preferred 1
```

The `awk` program reads each partition line of `--describe`, whose whitespace-separated fields are `Topic:` `balance` `Partition:` `0` `Leader:` `1` `Replicas:` `1,2,3` and so on. `$4` is the partition, `$6` the leader, and `split($8, r, ",")` cuts the replica list at the commas into `r`, so `r[1]` is the preferred replica. Every partition is led by its preferred replica, two per broker.

## Unbalanced after a restart

Restart node 1 and wait until it is back in sync. The loop asks once a second for under-replicated partitions of `balance` until there are none, and gives up after 60 tries:

```console runnable
$ klab kill 1
node 1 stopped

$ klab start 1
node 1 started

$ w=0; until [ -z "$(kafka-topics.sh --bootstrap-server $B --describe --topic balance --under-replicated-partitions)" ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-topics.sh --bootstrap-server $B --describe --topic balance | awk '/Partition:/ {split($8, r, ","); print $4, "leader", $6, "preferred", r[1]}'
0 leader 2 preferred 1
1 leader 2 preferred 2
2 leader 3 preferred 3
3 leader 3 preferred 3
4 leader 2 preferred 2
5 leader 3 preferred 1

$ kafka-topics.sh --bootstrap-server $B --describe --topic balance | awk '/Partition:/ {print $6}' | sort | uniq -c
      3 2
      3 3
```

When node 1 stopped, its controlled shutdown handed its partitions 0 and 5 to other in-sync replicas, node 2 and node 3. When it came back, it caught up and rejoined the ISRs, but, as the operations page says, "When the broker is restarted it will only be a follower for all its partitions, meaning it will not be used for client reads and writes." `sort | uniq -c` counts the leaders per broker: node 1 leads none, and nodes 2 and 3 do half again as much work. After a rolling restart of every node, the last one restarted leads nothing and the first ones lead most.

## The automatic fix

```console runnable
$ kafka-configs.sh --bootstrap-server $B --describe --entity-type brokers --entity-name 2 --all | grep -E ' (auto\.leader\.rebalance\.enable|leader\.imbalance\.check\.interval\.seconds)='
  auto.leader.rebalance.enable=true sensitive=false synonyms={DEFAULT_CONFIG:auto.leader.rebalance.enable=true}
  leader.imbalance.check.interval.seconds=300 sensitive=false synonyms={DEFAULT_CONFIG:leader.imbalance.check.interval.seconds=300}
```

`--all` lists every config of broker 2 with its value, and `synonyms={DEFAULT_CONFIG:...}` says both come from Kafka's built-in defaults.

- **`auto.leader.rebalance.enable=true`**: "A background thread checks the distribution of partition leaders at regular intervals, configurable by leader.imbalance.check.interval.seconds. If the leader is imbalanced, leader rebalance to the preferred leader for partitions is triggered" ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)). In KRaft that thread runs in the active controller.
- **`leader.imbalance.check.interval.seconds=300`**: "The frequency with which the partition rebalance check is triggered by the controller", 5 minutes. Both are read-only: a change needs a restart of the controllers.

So within five minutes of node 1's return, the controller would have moved partitions 0 and 5 back on its own. If you waited that long before the last command, it already has. Older Kafka versions also had `leader.imbalance.per.broker.percentage`, a share of non-preferred leaders a broker could have before the check acted; it is not in the 4.4 broker configs.

Some operators turn the automatic check off, because moving leaders makes every client of those partitions refresh its metadata and reconnect, and they would rather choose the moment, or because a tool such as Cruise Control places leaders by load and the preferred-leader rule would undo its work. They then run the election by hand: "You can also set this to false, but you will then need to manually restore leadership to the restored replicas" ([operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)).

## kafka-leader-election.sh

One partition first:

```console runnable
$ kafka-leader-election.sh --bootstrap-server $B --election-type preferred --topic balance --partition 2
Valid replica already elected for partitions balance-2
```

- **`--election-type preferred`**: move leadership to the preferred replica. The other type is `unclean`.
- **`--topic balance --partition 2`**: one partition. Both are needed together.

Partition 2 is still led by node 3, its preferred replica, so there was nothing to do.

Now every partition of every topic, which is the command the operations page gives:

```console runnable
$ kafka-leader-election.sh --bootstrap-server $B --election-type preferred --all-topic-partitions
Successfully completed leader election (PREFERRED) for partitions balance-5, balance-0
```

With `--all-topic-partitions` the answer names only the partitions whose leader moved, `balance-5` and `balance-0`, the two node 1 had lost; the four already led by their preferred replicas are left out. The tool sorts the answers into kinds:

- **`Successfully completed leader election`**: the leader moved to the preferred replica.
- **`Valid replica already elected`**: the preferred replica already leads; nothing to do. The admin API calls this `ELECTION_NOT_NEEDED`.
- **`Error completing leader election (PREFERRED) for partition: ...`**: it could not, usually because the preferred replica is down or out of the ISR. The tool then prints how many replicas could not be elected, with a stack trace, on stderr, and exits with status 1.

The leaders are back where they started:

```console runnable
$ kafka-topics.sh --bootstrap-server $B --describe --topic balance | awk '/Partition:/ {print $6}' | sort | uniq -c
      2 1
      2 2
      2 3
```

A preferred election is cheap and safe: the preferred replica is in the ISR, so it has every committed record, and the old leader steps down to a follower. Clients see a `NOT_LEADER_OR_FOLLOWER`, refresh, and carry on, as in the previous lesson.

A list of partitions can come from a file instead, `--path-to-json-file`, in this shape:

```json
{"partitions": [
  {"topic": "balance", "partition": 0},
  {"topic": "balance", "partition": 5}
]}
```

That is how a runbook elects exactly the partitions an alert named.

## Preferred is not available

Stop node 1 again and ask for partition 0, whose preferred replica is node 1:

```console runnable
$ klab kill 1
node 1 stopped

$ kafka-leader-election.sh --bootstrap-server $B --election-type preferred --topic balance --partition 0; echo "exit $?"
[2026-11-15 08:40:31,956] WARN [AdminClient clientId=adminclient-1] Connection to node -1 (localhost/127.0.0.1:9092) could not be established. Node may not be available. (org.apache.kafka.clients.NetworkClient)
Error completing leader election (PREFERRED) for partition: balance-0: org.apache.kafka.common.errors.PreferredLeaderNotAvailableException: The preferred leader was not available.
1 replica(s) could not be elected
org.apache.kafka.tools.AdminCommandFailedException: 1 replica(s) could not be elected
	at org.apache.kafka.tools.LeaderElectionCommand.electLeaders(LeaderElectionCommand.java:181)
	at org.apache.kafka.tools.LeaderElectionCommand.run(LeaderElectionCommand.java:122)
	at org.apache.kafka.tools.LeaderElectionCommand.mainNoExit(LeaderElectionCommand.java:71)
	at org.apache.kafka.tools.LeaderElectionCommand.main(LeaderElectionCommand.java:66)
	Suppressed: org.apache.kafka.common.errors.PreferredLeaderNotAvailableException: The preferred leader was not available.

exit 1

$ klab start 1
node 1 started
```

The `WARN` line comes first because `$B` starts with node 1's address, 9092. The admin client tried it, could not connect, and went on to the next address; `node -1` is the name the client gives the first bootstrap address before it knows which broker is behind it.

Then the refusal. Node 1's shutdown moved partition 0's leader away again, and a preferred election may only choose node 1, which is down. The first line, on stdout, names the partition and the reason, `PreferredLeaderNotAvailableException`. The tool then counts the partitions that failed, `1 replica(s) could not be elected`, and prints that count again as an `AdminCommandFailedException` with its stack trace. The trace ends with the partition's own exception, listed as `Suppressed:`. The count and the trace go to stderr, and the exit status is 1. Partition 2, whose preferred replica is node 3, would still answer `Valid replica already elected`, with exit status 0: node 1 being down changes nothing for it. The next lesson shows the same refusal on a real offline partition.

The preferred replica must be alive and in the ISR. The tool never chooses a replacement; that is what the failure election already did.

## A controlled shutdown is an election

When a broker gets SIGTERM with `controlled.shutdown.enable=true`, the default, it tells the active controller in its next heartbeat that it wants to shut down. The controller elects a new leader, from the rest of the ISR, for every partition the broker leads, removes it from the ISRs, and only when it leads nothing tells it to go ahead; then it flushes its logs and exits. That is what makes a clean stop cost a few milliseconds per partition instead of the session timeout.

The operations page adds the condition: controlled shutdown "will only succeed if all the partitions hosted on the broker have replicas (i.e. the replication factor is greater than 1 and at least one of these replicas is alive)". A partition with one replica, or whose other replicas are all down, has no one to hand over to; it goes offline when the broker stops, and the next lesson starts from that.

```mistakes
- **Expecting a restarted broker to take its leaderships back at once.** It comes back as a follower; leadership returns at the next check, or when you run a preferred election.
- **Running a preferred election while the preferred replicas are still catching up.** Those partitions fail with `PreferredLeaderNotAvailableException`; wait for the ISRs first.
- **Turning off `auto.leader.rebalance.enable` and forgetting the manual step.** Every restart then leaves the cluster more unbalanced.
- **Using `--election-type unclean` to fix an imbalance.** It is for partitions with no leader at all, and it can lose records.
```

## Practice

```quiz
id: le-preferred
question: A partition's replicas are 3,1,2. Which broker is its preferred leader?
options:
  - "1"
  - "2"
  - text: "3"
    correct: true
  - Whichever broker has the most data
explain: The first replica in the list.
```

```quiz
id: le-auto
question: auto.leader.rebalance.enable is true and a broker has just rejoined every ISR. What happens with the defaults?
options:
  - Nothing until an operator runs kafka-leader-election.sh
  - It leads its preferred partitions at once
  - text: Within leader.imbalance.check.interval.seconds (300 s), the controller moves leadership back to it
    correct: true
  - An unclean election
explain: The check runs in the active controller every interval.
```

```quiz
id: le-noop
question: What does "Valid replica already elected" mean in kafka-leader-election.sh's output for a preferred election?
options:
  - The election failed
  - text: The preferred replica already leads that partition, so nothing changed
    correct: true
  - The partition has no leader
  - An unclean election happened
explain: The admin API's ELECTION_NOT_NEEDED.
```

```quiz
id: le-safe
question: Which kinds of election can lose committed records?
options:
  - After a failure
  - Controlled shutdown
  - Preferred
  - text: Unclean
    correct: true
explain: The others only choose replicas that are in the ISR, or eligible leader replicas, which have every committed record.
```

```command
id: le-cmd-all
question: Move leadership of every partition on the cluster at localhost:9092 back to its preferred replica.
accept:
  - kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --all-topic-partitions
  - kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type PREFERRED --all-topic-partitions
pattern: '^kafka-leader-election\.sh (?=.*--bootstrap-server localhost:9092)(?=.*--election-type (preferred|PREFERRED))(?=.*--all-topic-partitions)(--bootstrap-server localhost:9092|--election-type (preferred|PREFERRED)|--all-topic-partitions| )+$'
placeholder: kafka-leader-election.sh …
```

```task
id: le-restore
title: Restore the leaders
goal: |
  Node 3 was restarted and leads nothing. Move leadership of every partition of `shelf` back to its preferred replica now, without waiting for the controller's check.
setup: |
  @include shared/cluster.sh
  cluster_up
  ctopic shelf --partitions 6 --replication-factor 3
  klab kill 3 >/dev/null
  klab start 3 >/dev/null
  i=0
  while [ "$i" -lt 60 ] && [ -n "$(kafka-topics.sh --bootstrap-server $B3 --describe --topic shelf --under-replicated-partitions 2>/dev/null)" ]; do i=$((i + 1)); sleep 1; done
folder: /home/learner
hints:
  - "`kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred ...`"
  - "`--all-topic-partitions` covers every topic; `--topic shelf --partition N` one partition at a time."
checks:
  - name: every partition of shelf is led by its preferred replica
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic shelf 2>/dev/null | awk '/Partition:/ {split($8, r, ","); if ($6 != r[1]) bad++; n++} END {print n, bad + 0}'
    expect: "6 0"
    within: 30
  - name: node 3 leads two partitions
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic shelf 2>/dev/null | awk '/Partition:/ && $6 == 3' | wc -l
    expect: "2"
    within: 30
solution: |
  kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --all-topic-partitions
```

```task
id: le-json
title: Elect from a list
goal: |
  Partitions 0 and 1 of `stock` are not led by their preferred replicas; partition 2 is. Write a JSON file `~/lab/elect/elect.json` that lists `stock` partitions 0 and 1, and run a preferred election with it.
setup: |
  @include shared/cluster.sh
  cluster_up
  labdir elect
  rm -f /home/learner/lab/elect/elect.json
  ctopic stock --replica-assignment 1:2:3,2:3:1,3:1:2
  # node 2 first: its partition 1 moves to 3; then node 1: its partition 0 moves to 2 (the next in-sync
  # replica in the list), and neither comes back by itself until the controller's check
  for n in 2 1; do
    klab kill $n >/dev/null
    klab start $n >/dev/null
    i=0
    while [ "$i" -lt 60 ] && [ -n "$(kafka-topics.sh --bootstrap-server $B3 --describe --topic stock --under-replicated-partitions 2>/dev/null)" ]; do i=$((i + 1)); sleep 1; done
  done
folder: /home/learner/lab/elect
hints:
  - "`{\"partitions\": [{\"topic\": \"stock\", \"partition\": 0}, {\"topic\": \"stock\", \"partition\": 1}]}`"
  - "`kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --path-to-json-file ~/lab/elect/elect.json`"
checks:
  - name: elect.json lists partitions 0 and 1 of stock
    run: tr -d ' \n\t' < /home/learner/lab/elect/elect.json | grep -o '"topic":"stock","partition":[0-9]*\|"partition":[0-9]*,"topic":"stock"' | grep -o '[0-9]*' | sort -n
    expect: |
      0
      1
  - name: partitions 0, 1 and 2 are led by nodes 1, 2 and 3
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic stock 2>/dev/null | awk '/Partition:/ {print $4, $6}'
    expect: |
      0 1
      1 2
      2 3
    within: 30
solution: |
  echo '{"partitions": [{"topic": "stock", "partition": 0}, {"topic": "stock", "partition": 1}]}' > ~/lab/elect/elect.json
  kafka-leader-election.sh --bootstrap-server localhost:9092 --election-type preferred --path-to-json-file ~/lab/elect/elect.json
```

## Back to one node

```console runnable
$ klab stop
stopped
```
