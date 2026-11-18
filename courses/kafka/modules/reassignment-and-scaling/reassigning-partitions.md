---
id: reassigning-partitions
title: Reassigning partitions end to end
summary: "kafka-reassign-partitions.sh gives partitions new replica lists. Ask it for a candidate plan with --topics-to-move-json-file and --broker-list --generate, write your own plan when the candidate moves too much, start it with --execute and keep the rollback it prints, follow it with --verify and --list, raise a replication factor the same way, and see what the controller does underneath: add the new replicas, wait for them to join the ISR, then drop the old ones."
minutes: 45
objectives:
  - Name the tool's five actions and which options go with each
  - Write a topics-to-move file and read the current and proposed assignments `--generate` prints, and say why the proposal is only a candidate
  - Write a reassignment JSON by hand, start it with `--execute`, and keep the rollback JSON
  - Follow a reassignment with `--verify` and `--list`, and read their output
  - Raise a partition's replication factor with a reassignment, and refuse such a change with `--disallow-replication-factor-change`
  - Describe the steps the controller takes during a reassignment
sources:
  - title: "Basic Kafka operations: expanding your cluster, custom partition assignment, increasing replication factor"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "kafka-reassign-partitions.sh options (4.4 source)"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/reassign/ReassignPartitionsCommandOptions.java
  - title: "kafka-reassign-partitions.sh (4.4 source)"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/reassign/ReassignPartitionsCommand.java
resources:
  - title: "KIP-455: Create an Administrative API for Replica Reassignment"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-455%3A+Create+an+Administrative+API+for+Replica+Reassignment
    kind: spec
    note: The AlterPartitionReassignments and ListPartitionReassignments APIs the tool calls, and the adding and removing replica sets.
  - title: "KIP-860: Add client-provided option to guard against replication factor change during partition reassignments"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-860%3A+Add+client-provided+option+to+guard+against+replication+factor+change+during+partition+reassignments
    kind: spec
    note: Why --disallow-replication-factor-change exists.
---

## The tool

`kafka-reassign-partitions.sh` changes the replica lists of partitions. It does not decide what should move; the operations guide is plain about it: the tool "does not have the capability to automatically study the data distribution in a Kafka cluster and move partitions around to attain an even load distribution" ([basic operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)). You decide, it carries out.

Each run does exactly one action:

| Action | What it does | Takes |
| --- | --- | --- |
| `--generate` | prints a candidate plan that spreads the given topics over the given brokers; changes nothing | `--topics-to-move-json-file`, `--broker-list`, optional `--disable-rack-aware` |
| `--execute` | starts the reassignments in a plan | `--reassignment-json-file`, optional `--throttle`, `--replica-alter-log-dirs-throttle`, `--timeout`, `--additional`, `--disallow-replication-factor-change` |
| `--verify` | prints the state of each partition in a plan; when all are done, clears the throttles | `--reassignment-json-file`, optional `--preserve-throttles` |
| `--cancel` | stops the reassignments in a plan that are still running | `--reassignment-json-file`, optional `--preserve-throttles`, `--timeout` |
| `--list` | lists every reassignment running in the cluster | nothing else |

Every action takes `--bootstrap-server` (a broker) and `--command-config` (a client properties file, for TLS or SASL). `--list` and `--cancel` can talk to the controllers instead with `--bootstrap-controller`, useful when brokers are in trouble. This lesson runs `--generate`, `--execute`, `--verify` and `--list`; the next one adds the throttles, `--additional` and `--cancel`, and the one after adds log directories and `--timeout`.

## A cluster with an empty node

As in the first lesson, node 3 plays the broker that has just joined. Start the cluster, put `orders` on nodes 1 and 2, and write some data:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --replica-assignment 1:2,2:1,1:2
Created topic orders.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic orders --num-records 3000 --record-size 200 --throughput -1 --command-property acks=all | tail -1
3000 records sent, 4398.826979 records/sec (0.84 MB/sec), 327.52 ms avg latency, 485.00 ms max latency, 346 ms 50th, 380 ms 95th, 386 ms 99th, 386 ms 99.9th.

$ mkdir -p ~/lab/reassign && cd ~/lab/reassign
```

Three partitions, two replicas each, three on node 1, three on node 2, none on node 3. The plan files go in `~/lab/reassign`.

## Asking for a candidate: --generate

`--generate` takes the topics to move in a small JSON file and the brokers to spread them over. The format, from the tool's help: a `topics` array of `{"topic": name}` objects and `"version": 1`:

```console runnable
$ printf '%s\n' '{"topics":[{"topic":"orders"}],"version":1}' > topics.json

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --topics-to-move-json-file topics.json --broker-list 1,2,3 --generate
Current partition replica assignment
{"version":1,"partitions":[{"topic":"orders","partition":0,"replicas":[1,2],"log_dirs":["/var/lib/klab/n1/data","/var/lib/klab/n2/data"]},{"topic":"orders","partition":1,"replicas":[2,1],"log_dirs":["/var/lib/klab/n2/data","/var/lib/klab/n1/data"]},{"topic":"orders","partition":2,"replicas":[1,2],"log_dirs":["/var/lib/klab/n1/data","/var/lib/klab/n2/data"]}]}

Proposed partition reassignment configuration
{"version":1,"partitions":[{"topic":"orders","partition":0,"replicas":[2,3],"log_dirs":["any","any"]},{"topic":"orders","partition":1,"replicas":[3,1],"log_dirs":["any","any"]},{"topic":"orders","partition":2,"replicas":[1,2],"log_dirs":["any","any"]}]}
```

`printf '%s\n' '...'` writes the JSON and a newline to `topics.json`; the single quotes keep the shell off the double quotes. `--broker-list 1,2,3` names the brokers the topics may use, here all three. The tool printed two plans in the same format, the reassignment JSON:

- **`version`**: 1, the only version.
- **`partitions`**: one object per partition, with its **`topic`**, **`partition`** number, **`replicas`** (the new list, first the preferred leader) and **`log_dirs`**, one entry per replica: the directory on that broker, or `any` to let the broker choose.
- **Current partition replica assignment** is where `orders` is now, with the directory each replica is in now, which the tool asked the brokers for. Keep it: it is the way back.
- **Proposed partition reassignment configuration** is the candidate: six replicas over three brokers, two each, a different preferred leader per partition, and `any` for every directory.

Nothing has moved. "Note that this only generates a candidate assignment, it does not execute it," says the tool's help. And the candidate has a cost the output does not show: the tool computed it with the same striped placer the controller uses for new topics, from a random start, without looking at where the replicas are now. Compare the two lists partition by partition. In the run above, partition 2 stays `[1,2]`; partition 0 goes from `[1,2]` to `[2,3]`, a copy to node 3 with node 1 dropped and node 2 the new preferred leader; partition 1 goes from `[2,1]` to `[3,1]`, a copy to node 3 with node 2 dropped. Two copies is as cheap as it gets here, but that was luck: run `--generate` again and you get another candidate, perhaps one that moves every partition. On a real cluster each copy is a full partition. The operations guide's procedure uses `--generate`, but read the proposal before running it, and prefer a plan that moves as little as possible.

## Writing the plan by hand

The cheapest plan that gives node 3 its share here moves two replicas. Six replicas over three brokers is two each, and three partitions is one leader each:

| Partition | Now | Planned | Data copied |
| --- | --- | --- | --- |
| orders-0 | 1,2 | 1,2 (unchanged) | none |
| orders-1 | 2,1 | 2,3 | one replica, 1 to 3 |
| orders-2 | 1,2 | 3,1 | one replica, 2 to 3; node 3 becomes preferred leader |

A plan lists only the partitions that change, and `log_dirs` is optional ("When it is specified, its length must equal the length of the replicas list", says the help):

```console runnable
$ printf '%s\n' '{"version":1,"partitions":[{"topic":"orders","partition":1,"replicas":[2,3]},{"topic":"orders","partition":2,"replicas":[3,1]}]}' > move.json
```

The tool checks a plan's broker ids against the cluster before it starts anything. A typo is caught:

```console runnable
$ printf '%s\n' '{"version":1,"partitions":[{"topic":"orders","partition":1,"replicas":[2,4]}]}' > typo.json

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file typo.json --execute | head -1
Error: Unknown broker id 4
```

`head -1` keeps the first line; the tool prints a stack trace after it, on standard output too. Nothing started.

## Starting it: --execute

Save the way back first. The first JSON line `--generate` prints, the second line of its output, is the current assignment of the topics in `topics.json`; `sed -n 2p` keeps it:

```console runnable
$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --topics-to-move-json-file topics.json --broker-list 1,2,3 --generate | sed -n 2p > rollback.json
```

`rollback.json` now holds all three `orders` partitions as they are. Then start the plan:

```console runnable
$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --execute
Current partition replica assignment

{"version":1,"partitions":[{"topic":"orders","partition":1,"replicas":[2,1],"log_dirs":["/var/lib/klab/n2/data","/var/lib/klab/n1/data"]},{"topic":"orders","partition":2,"replicas":[1,2],"log_dirs":["/var/lib/klab/n1/data","/var/lib/klab/n2/data"]}]}

Save this to use as the --reassignment-json-file option during rollback
Successfully started partition reassignments for orders-1,orders-2
```

- **Current partition replica assignment**, an empty line, then the JSON: the partitions in the plan as they were a moment before, with their directories. This is the **rollback** too: run `--execute` with it to put them back. The tool prints it once and keeps no copy, which is why you saved one first.
- **Successfully started partition reassignments for orders-1,orders-2**: the controller accepted both. "Started" is the word: the tool returns as soon as the controller has recorded the new targets, not when the data has moved.

A rollback with real paths in `log_dirs` also puts each replica back in that directory, and waits up to `--timeout` (10 seconds by default) for a replica to arrive on a broker before it can place it; replace the paths with `any` if you do not care where they land.

## What the controller does

A reassignment is a record in the metadata log, and the controller carries it out in steps ([basic operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)):

1. It sets the partition's replica list to the old and the new replicas together, and records which are **adding** (in the target, not now) and which are **removing** (now, not in the target). For `orders-2`, `[1,2]` to `[3,1]`: adding 3, removing 2.
2. Each adding replica becomes a follower. It starts empty and fetches the whole partition from the leader, like any follower that is far behind.
3. When every adding replica has caught up and joined the ISR, the controller sets the replica list to the target, and the removing replicas leave. A removing broker deletes its copy.
4. If the leader was a removing replica, the controller elects a new leader from the target replicas in the ISR. Otherwise leadership stays where it is.

Clients keep producing and consuming the whole time; the replication factor is effectively higher while it runs, and back to the target after. With a few hundred kilobytes to copy, it is over before the next command:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders | grep Partition:
	Topic: orders	Partition: 0	Leader: 1	Replicas: 1,2	Isr: 1,2	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 1	Leader: 2	Replicas: 2,3	Isr: 2,3	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 2	Leader: 1	Replicas: 3,1	Isr: 1,3	Elr: 	LastKnownElr: 
```

Each broker holds two replicas. `orders-2`'s leader is still node 1, which stayed a replica; its preferred leader is now node 3, the first in its new list. Its `Isr` reads `1,3`, not in the replica order: the ISR keeps an order of its own, and a replica that joins it, node 3 here, is added at the end. Leadership follows at the next preferred election, the controller's own every few minutes or one you run (lesson five). The next lesson slows a move down to watch steps 1 to 3 in `--describe`.

## Following it: --verify and --list

`--verify` takes the same plan and reports each partition in it:

```console runnable
$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --verify
Status of partition reassignment:
Reassignment of partition orders-1 is completed.
Reassignment of partition orders-2 is completed.

Clearing broker-level throttles on brokers 1,2,3
Clearing topic-level throttles on topic orders
```

- **Status of partition reassignment**, then one line per partition: `is completed` when its replica list equals the plan, `is still in progress` while the controller is working on it, and `There is no active reassignment of partition ..., but replica set is ... rather than ...` when nothing is running and the replicas are not what the plan says (someone else changed them, or it was cancelled).
- The empty line is where moves between log directories would be reported; this plan has none.
- **Clearing broker-level throttles** and **topic-level throttles**: once every partition in the plan is done, `--verify` removes the replication throttles from every broker and from the plan's topics, whether or not any were set. That is its second job, and the next lesson's reason to run it. `--preserve-throttles` skips it.

`--list` needs no plan. It asks the controller for every reassignment in the cluster:

```console runnable
$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --list
No partition reassignments found.
```

While one runs, it prints `Current partition reassignments:` and a line per partition with its replicas and its adding and removing sets; the next lesson shows one. Use `--list` to find reassignments someone else started, since `--verify` only knows the plan you give it.

## Raising the replication factor

A reassignment may change the length of a replica list. That is how the replication factor changes, since `kafka-topics.sh --alter` cannot. The operations guide raises one partition from one replica to three the same way. Create a topic with a single copy on node 1:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic audit --replica-assignment 1
Created topic audit.

$ printf '%s\n' '{"version":1,"partitions":[{"topic":"audit","partition":0,"replicas":[1,2,3]}]}' > rf3.json

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file rf3.json --execute --disallow-replication-factor-change | tail -2
Error reassigning partition(s):
audit-0: The replication factor is changed from 1 to 3
```

`--disallow-replication-factor-change` (KIP-860) makes the controller refuse any partition in the plan whose replica count would change. `tail -2` keeps the tool's last two lines: the header, and one line per refused partition with the controller's reason, here `The replication factor is changed from 1 to 3`. It is a guard for plans that are meant to move replicas, not add them: a hand-edited plan with one broker too many is refused instead of quietly adding a copy. Without it, the same plan runs:

```console runnable
$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file rf3.json --execute | tail -1
Successfully started partition reassignment for audit-0

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file rf3.json --verify | head -2
Status of partition reassignment:
Reassignment of partition audit-0 is completed.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic audit
Topic: audit	TopicId: GIBKIqQjRRmP88UoV_nzoQ	PartitionCount: 1	ReplicationFactor: 3	Configs: min.insync.replicas=1
	Topic: audit	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2,3	Elr: 	LastKnownElr: 
```

With one partition in the plan the tool says `reassignment` in the singular. `ReplicationFactor: 3`, three replicas, all in sync. Lowering a factor is the same with a shorter list. The topic's `ReplicationFactor` is simply the length of its first partition's list; nothing stops partitions of one topic from having different factors, so change them all together.

## One reassignment at a time

`--execute` refuses to start while any reassignment runs in the cluster, even one for other partitions, with "Cannot execute because there is an existing partition assignment. Use --additional to override this and create a new partition assignment in addition to the existing one. The --additional flag can also be used to change the throttle by resubmitting the current reassignment." `--additional` adds a plan to the running ones, or resubmits a running plan to change its throttle, which the next lesson does. Starting many moves at once multiplies the copy traffic; on a real cluster, move a few partitions at a time.

```mistakes
- **Running a `--generate` proposal unread.** It is a fresh random placement that ignores where data is now; it can move every partition. Diff it against the current assignment, or write a smaller plan.
- **Not saving the rollback.** `--execute` prints the old assignment once. Copy it to a file before you need it.
- **Reading "Successfully started" as "done".** The copy runs in the background; `--verify` says when it is done.
- **Forgetting `--verify` after a throttled move.** It is what removes the throttles (next lesson).
- **Changing one partition's replication factor.** Do every partition of the topic, or the topic's `ReplicationFactor` stops meaning anything.
```

## Practice

```quiz
id: rp-generate
question: What does `--generate` do?
options:
  - It starts moving the topics onto the listed brokers
  - text: It prints the current assignment and a candidate plan over the listed brokers, and changes nothing
    correct: true
  - It moves only the partitions that are unbalanced
  - It prints the plan Cruise Control would choose
explain: The candidate comes from the striped placer with a random start, not from the current placement.
```

```quiz
id: rp-rollback
question: Where does the rollback plan for a reassignment come from?
options:
  - "`--verify` writes it to a file"
  - The controller keeps it, and `--cancel` uses it
  - text: "`--execute` prints the current assignment of the plan's partitions before it starts; you save it"
    correct: true
  - "`--list` prints it"
explain: Running --execute with it puts the replicas back.
```

```quiz
id: rp-steps
question: "During `[1,2]` to `[3,1]`, in what order does the controller act?"
options:
  - It removes 2, then adds 3
  - text: It adds 3 as a follower, waits for it to join the ISR, then removes 2
    correct: true
  - It copies the files from 2 to 3 and switches over
  - It makes 3 the leader at once and lets 2 catch up
explain: The partition never has fewer in-sync copies than before.
```

```quiz
id: rp-verify-clears
question: What does `--verify` do when every partition in the plan is done?
options:
  - Nothing more; it only reports
  - text: It removes the replication throttles from the brokers and the plan's topics
    correct: true
  - It runs a preferred leader election
  - It deletes the plan file
explain: --preserve-throttles skips that step.
```

```quiz
id: rp-rf
question: How do you raise a topic's replication factor from 2 to 3?
options:
  - "`kafka-topics.sh --alter --replication-factor 3`"
  - "`kafka-configs.sh --alter --add-config replication.factor=3`"
  - text: A reassignment whose plan gives every partition three replicas
    correct: true
  - Restart the brokers with default.replication.factor=3
explain: --alter on kafka-topics.sh can only add partitions.
```

```command
id: rp-cmd-list
question: "List every partition reassignment running in the cluster at localhost:9092."
accept:
  - kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --list
  - kafka-reassign-partitions.sh --list --bootstrap-server localhost:9092
placeholder: kafka-reassign-partitions.sh …
```

```task
id: rp-onto-3
title: Give the new broker its share
goal: |
  `orders` has three partitions with two replicas each, all on nodes 1 and 2. Reassign it so that every broker holds exactly two replicas of `orders`, with two replicas per partition still, and let the reassignment finish. Plan files can go in `~/lab/reassign`.
setup: |
  @include shared/cluster.sh
  cluster_up
  labdir reassign
  ctopic orders --replica-assignment 1:2,2:1,1:2
  fill orders 3000 200
  settled
folder: /home/learner/lab/reassign
hints:
  - "Two moves are enough: one replica of partition 1 and one of partition 2 onto node 3."
  - "`printf '%s\\n' '{\"version\":1,\"partitions\":[{\"topic\":\"orders\",\"partition\":1,\"replicas\":[2,3]},{\"topic\":\"orders\",\"partition\":2,\"replicas\":[3,1]}]}' > move.json`, then `--execute` it."
checks:
  - name: every broker holds two replicas of orders
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic orders 2>/dev/null | awk '/Partition:/ {print $8}' | tr , '\n' | sort | uniq -c | awk '{print $2, $1}'
    expect: |
      1 2
      2 2
      3 2
    within: 30
  - name: no reassignment is still running
    run: kafka-reassign-partitions.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --list 2>/dev/null | tail -1
    expect: No partition reassignments found.
    within: 30
solution: |
  cd ~/lab/reassign
  printf '%s\n' '{"version":1,"partitions":[{"topic":"orders","partition":1,"replicas":[2,3]},{"topic":"orders","partition":2,"replicas":[3,1]}]}' > move.json
  kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --execute
```

```task
id: rp-rf3
title: Three copies of audit
goal: |
  The topic `audit` has one partition with a single replica on node 1. Give it three replicas, on nodes 1, 2 and 3 with node 1 first, and let the copies catch up.
setup: |
  @include shared/cluster.sh
  cluster_up
  labdir reassign
  ctopic audit --replica-assignment 1
  fill audit 1000 200
  settled
folder: /home/learner/lab/reassign
hints:
  - "A reassignment plan with `\"replicas\":[1,2,3]` for `audit` partition 0."
  - "Do not pass `--disallow-replication-factor-change`: this change is the point."
checks:
  - name: audit-0 has replicas 1,2,3
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic audit 2>/dev/null | awk '/Partition:/ {print $8}'
    expect: 1,2,3
    within: 30
  - name: all three are in sync
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic audit 2>/dev/null | awk '/Partition:/ {print $10}' | tr , '\n' | sort | tr '\n' ' '
    expect: 1 2 3
    within: 30
solution: |
  cd ~/lab/reassign
  printf '%s\n' '{"version":1,"partitions":[{"topic":"audit","partition":0,"replicas":[1,2,3]}]}' > rf3.json
  kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file rf3.json --execute
```

## Back to one node

```console runnable
$ cd && klab stop
stopped
```

`cd` first, so the shell is not left in a directory under `~/lab` while it changes; `klab stop` stops the cluster, deletes its data and starts the single node again.
