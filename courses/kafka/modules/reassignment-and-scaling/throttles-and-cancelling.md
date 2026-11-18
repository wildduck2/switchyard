---
id: throttles-and-cancelling
title: Throttles, progress and cancelling
summary: "A reassignment copies whole partitions as fast as the brokers can, beside the clients' own traffic. Slow it down with --throttle, see the four configs the tool sets for it, watch the adding and removing replicas in kafka-topics.sh --describe and --list while the copy runs, follow the copy's size with kafka-log-dirs.sh, change the rate in flight with --additional, stop a move with --cancel, and run --verify at the end because it is what removes the throttle."
minutes: 40
objectives:
  - Say why a reassignment needs a throttle, and what happens when the throttle is below the topic's write rate
  - Start a reassignment with `--throttle` and read the broker configs `leader.replication.throttled.rate` and `follower.replication.throttled.rate` and the topic configs `leader.replication.throttled.replicas` and `follower.replication.throttled.replicas` it sets
  - Read `Adding Replicas` and `Removing Replicas` in `kafka-topics.sh --describe`, and the adding and removing sets in `--list`
  - Change a running reassignment's throttle with `--additional --execute`
  - Cancel a running reassignment with `--cancel`, and say what happens to the partial copy
  - Explain why `--verify` must run after a throttled move, and what `--preserve-throttles` changes
sources:
  - title: "Basic Kafka operations: limiting bandwidth usage during data migration"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Broker configs: leader.replication.throttled.rate, follower.replication.throttled.rate, replica.alter.log.dirs.io.max.bytes.per.second"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Topic configs: leader.replication.throttled.replicas, follower.replication.throttled.replicas"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "kafka-reassign-partitions.sh (4.4 source)"
    url: https://github.com/apache/kafka/blob/4.4/tools/src/main/java/org/apache/kafka/tools/reassign/ReassignPartitionsCommand.java
resources:
  - title: "KIP-73: Replication quotas"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-73+Replication+Quotas
    kind: spec
    note: The design of the throttle, the two rates and the throttled replica lists.
---

## A move is a copy

The last lesson's moves were over before the next command, because there were only a few hundred kilobytes to copy. On a real cluster a partition holds gigabytes, and the copy runs at whatever speed the leader's disk and the network allow. It shares both with the producers and consumers. A large unthrottled reassignment can saturate a broker's network card, push up produce latency, and slow followers of other partitions until they drop out of the ISR.

The operations guide's answer: "Kafka lets you apply a throttle to replication traffic, setting an upper bound on the bandwidth used to move replicas from machine to machine and from disk to disk" ([basic operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)). The throttle limits only the replication traffic of the replicas being moved; ordinary replication and clients are not limited.

## A partition worth throttling

Start the cluster and fill a single-replica-pair topic with 5 MB, enough to watch a 10 kB/s throttle at work:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic bulk --replica-assignment 1:2
Created topic bulk.

$ kafka-producer-perf-test.sh --bootstrap-server localhost:9092 --topic bulk --num-records 10000 --record-size 500 --throughput -1 --command-property acks=all | tail -1
10000 records sent, 7246.376812 records/sec (3.46 MB/sec), 665.36 ms avg latency, 1019.00 ms max latency, 682 ms 50th, 1000 ms 95th, 1016 ms 99th, 1019 ms 99.9th.

$ mkdir -p ~/lab/throttle && cd ~/lab/throttle

$ printf '%s\n' '{"version":1,"partitions":[{"topic":"bulk","partition":0,"replicas":[1,3]}]}' > move.json
```

`bulk-0` is on nodes 1 and 2, led by 1. The plan moves the copy on node 2 to node 3: adding 3, removing 2.

## Starting it with --throttle

`--throttle` takes bytes per second. It "should be at least 1 KB/s", says the help. 10,000 B/s is absurdly low for a real cluster, and right for watching:

```console runnable
$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --execute --throttle 10000
Current partition replica assignment

{"version":1,"partitions":[{"topic":"bulk","partition":0,"replicas":[1,2],"log_dirs":["/var/lib/klab/n1/data","/var/lib/klab/n2/data"]}]}

Save this to use as the --reassignment-json-file option during rollback
Warning: You must run --verify periodically, until the reassignment completes, to ensure the throttle is removed.
The inter-broker throttle limit was set to 10000 B/s
Successfully started partition reassignment for bulk-0
```

Two lines are new, both printed before the move starts. The **warning** is the throttle's catch: the tool sets it, and nothing removes it but `--verify` after the move, or you by hand. **The inter-broker throttle limit was set to 10000 B/s** says the throttle is in place. Where it went is four configs.

## The four throttle configs

The rates are broker configs, set on every broker the move touches: the current replicas 1 and 2, and the new one, 3:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type brokers --entity-name 3
Dynamic configs for broker 3 are:
  follower.replication.throttled.rate=10000 sensitive=false synonyms={DYNAMIC_BROKER_CONFIG:follower.replication.throttled.rate=10000}
  leader.replication.throttled.rate=10000 sensitive=false synonyms={DYNAMIC_BROKER_CONFIG:leader.replication.throttled.rate=10000}
```

`--describe` on one broker without `--all` lists its dynamic configs, the ones set at runtime, in alphabetical order: `DYNAMIC_BROKER_CONFIG` is a per-broker value stored in the metadata log. From the [broker configs](https://kafka.apache.org/44/configuration/broker-configs/):

- **`leader.replication.throttled.rate`**: "A long representing the upper bound (bytes/sec) on replication traffic for leaders", counting only the leader replicas a topic names in `leader.replication.throttled.replicas`. The cap on what this broker sends, as a leader, to the throttled followers.
- **`follower.replication.throttled.rate`**: the same cap on what this broker fetches, as a follower, for its throttled replicas.

Both default to the largest long, no limit, and both are dynamic. `--throttle` sets both to the same value. They limit nothing until a topic names which replicas they apply to:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type topics --entity-name bulk
Dynamic configs for topic bulk are:
  follower.replication.throttled.replicas=0:3 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:follower.replication.throttled.replicas=0:3}
  leader.replication.throttled.replicas=0:1,0:2 sensitive=false synonyms={DYNAMIC_TOPIC_CONFIG:leader.replication.throttled.replicas=0:1,0:2}
```

Each list is "a set of replicas in the form [PartitionId]:[BrokerId]" ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)):

- **`leader.replication.throttled.replicas=0:1,0:2`**: on partition 0, the replicas on brokers 1 and 2, the sources, are throttled as leaders. Whichever of them leads while the move runs sends to throttled followers at no more than its leader rate.
- **`follower.replication.throttled.replicas=0:3`**: on partition 0, the replica on broker 3, the destination, is throttled as a follower.

That split is the tool's default, in the guide's words: it "will apply the leader throttle to all replicas that exist before the rebalance, any one of which might be leader", and the follower throttle to the move destinations. Followers of `bulk-0` that are not moving are not slowed, even on the same brokers. Both topic configs also accept `*`, all replicas of the topic, for throttling by hand outside a reassignment: say, a broker coming back after a day offline, which would otherwise catch up on every partition at full speed.

`--replica-alter-log-dirs-throttle` is the third rate, `replica.alter.log.dirs.io.max.bytes.per.second`, a cap on the disk traffic of moves between directories on one broker; the next lesson uses it. The operations guide's example sets both at once: `--throttle 50000000 --replica-alter-log-dirs-throttle 100000000`, 50 MB/s between brokers and 100 MB/s between disks.

## Watching it run

The controller's steps from the last lesson are visible now. `kafka-topics.sh --describe` shows a partition under reassignment with two extra fields:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic bulk | grep Partition:
	Topic: bulk	Partition: 0	Leader: 1	Replicas: 1,3,2	Isr: 1,2	Adding Replicas: 3	Removing Replicas: 2	Elr: 	LastKnownElr: 
```

- **`Replicas: 1,3,2`**: the target and the removing replicas together, the target `1,3` first and the removing `2` after it, three copies for a partition whose factor is 2.
- **`Isr: 1,2`**: node 3 is not in sync; it is still fetching.
- **`Adding Replicas: 3`** and **`Removing Replicas: 2`**: the two sets the controller keeps for a running reassignment. The fields appear only while one runs.

`--list` shows the same sets for every running reassignment:

```console runnable
$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --list
Current partition reassignments:
bulk-0: replicas: 1,3,2. adding: 3. removing: 2.
```

How far has node 3 got? `kafka-log-dirs.sh` gives the size of its copy. Run it twice, a little apart:

```console runnable
$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --broker-list 3 --topic-list bulk | tail -1
{"brokers":[{"broker":3,"logDirs":[{"partitions":[{"partition":"bulk-0","size":1046336,"offsetLag":0,"isFuture":false}],"error":null,"logDir":"/var/lib/klab/n3/data"}]}],"version":1}

$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --broker-list 3 --topic-list bulk | tail -1
{"brokers":[{"broker":3,"logDirs":[{"partitions":[{"partition":"bulk-0","size":1046336,"offsetLag":0,"isFuture":false}],"error":null,"logDir":"/var/lib/klab/n3/data"}]}],"version":1}
```

Both runs show the same `size`, 1,046,336 bytes, about 1 MiB of the 5 MB. That is node 3's first fetch: a follower asks for up to `replica.fetch.max.bytes` (1 MiB) per partition, and the throttle had measured nothing yet, so the whole first answer came through at once. The throttle is not a speed limit on each byte but an average over the last 11 one-second samples (`replication.quota.window.num` and `replication.quota.window.size.seconds`). A 1 MiB burst puts that average far above 10 kB/s, so the leader sends node 3 nothing more until the burst has aged out of the window, and a second run a few seconds later finds the copy where it was. The copy grows in jumps of up to 1 MiB with pauses between, which is why the broker configs suggest keeping a throttle "above 1MB/s for accurate behaviour"; 10 kB/s is only for watching.

`offsetLag` stays 0 and tells you nothing here. For an ordinary replica the broker reports its high watermark minus its log end, never below 0, so it is 0 on any follower, however far behind; it counts offsets only for a future replica moving between log directories (next lesson). Follow a move between brokers by the copy's `size` against the leader's, or by the follower's lag metric below.

`--verify` says the same in words, and does not touch the throttle while anything is unfinished:

```console runnable
$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --verify
Status of partition reassignment:
Reassignment of partition bulk-0 is still in progress.
```

No "Clearing" lines: the throttle stays until the move is done.

## When the throttle is too low

A throttle has to be faster than the partition grows. The guide: "If the throttle is set too low, in comparison to the incoming write rate, it is possible for replication to not make progress", that is, when `max(BytesInPerSec) > throttle`. The new follower then never catches up, never joins the ISR, and the reassignment never ends. The guide's way to tell is the follower's lag metric, `kafka.server:type=FetcherLagMetrics,name=ConsumerLag` with the fetcher's client id, the topic and the partition: "The lag should constantly decrease during replication." If it does not, raise the throttle. Without metrics, compare the copy's `size` in `kafka-log-dirs.sh` with the leader's over a minute or two.

## Changing the rate in flight: --additional

The rate is changed by resubmitting the running plan with a new `--throttle`. Without `--additional`, `--execute` refuses while a reassignment runs:

```console runnable
$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --execute --throttle 50000000 | tail -1
Cannot execute because there is an existing partition assignment.  Use --additional to override this and create a new partition assignment in addition to the existing one. The --additional flag can also be used to change the throttle by resubmitting the current reassignment.

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --execute --additional --throttle 50000000 | tail -2
The inter-broker throttle limit was set to 50000000 B/s
Successfully started partition reassignment for bulk-0
```

The refusal's last sentence says what to do: resubmit with `--additional`, which sets the new rate. 50 MB/s finishes the rest at once. Resubmitting the same plan does not restart the copy; the controller sees the same target and keeps going. `--additional` with a different plan adds it to the running ones.

## Finishing: --verify clears the throttle

Wait for the move, then verify. A loop with a bound waits without guessing a time:

```console runnable
$ for i in $(seq 30); do kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --list | grep -q '^No partition' && break; sleep 2; done

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --verify
Status of partition reassignment:
Reassignment of partition bulk-0 is completed.

Clearing broker-level throttles on brokers 1,2,3
Clearing topic-level throttles on topic bulk

$ kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type brokers --entity-name 3
Dynamic configs for broker 3 are:

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic bulk | grep Partition:
	Topic: bulk	Partition: 0	Leader: 1	Replicas: 1,3	Isr: 1,3	Elr: 	LastKnownElr: 
```

The loop asks `--list` every 2 seconds and stops as soon as no reassignment runs; it gives up after 30 tries, a minute, so a move that never ends cannot hang the terminal. Then `--verify` finds the plan complete and clears the throttles: the rates on every broker in the cluster, the two lists on `bulk`. Broker 3's describe prints only its header line, no dynamic configs left, and `bulk-0` is on 1 and 3 with no adding or removing sets.

Forget `--verify` and the rates stay. Nothing breaks at once, since a replica in the ISR is never throttled. But the topic lists still name replicas, so the next time one of those replicas drops out of the ISR, say after a broker restart, it catches up at 10 kB/s and may stay out of the ISR for a long time. The guide's first rule of safe throttled replication: "The throttle should be removed in a timely manner once reassignment completes", by running `--verify`. `--preserve-throttles` keeps them on purpose, for when another move with the same throttle follows.

## Stopping a move: --cancel

Sometimes a move has to stop: it was the wrong plan, or it is hurting clients at any rate. Start one back to node 2 at 10 kB/s, and cancel it:

```console runnable
$ printf '%s\n' '{"version":1,"partitions":[{"topic":"bulk","partition":0,"replicas":[1,2]}]}' > back.json

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file back.json --execute --throttle 10000 | tail -1
Successfully started partition reassignment for bulk-0

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic bulk | grep Partition:
	Topic: bulk	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,3	Adding Replicas: 2	Removing Replicas: 3	Elr: 	LastKnownElr: 

$ kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file back.json --cancel
Successfully cancelled partition reassignment for: bulk-0
None of the specified partition moves are active.Clearing broker-level throttles on brokers 1,2,3
Clearing topic-level throttles on topic bulk

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic bulk | grep Partition:
	Topic: bulk	Partition: 0	Leader: 1	Replicas: 1,3	Isr: 1,3	Elr: 	LastKnownElr: 
```

`--cancel` takes the plan and cancels each of its partitions that still has adding or removing replicas:

- **Successfully cancelled partition reassignment for: bulk-0**: the controller set `bulk-0` back to its replicas before the move, `1,3`, and dropped the adding replica. Node 2 deletes the part it had copied.
- **None of the specified partition moves are active.** is about moves between log directories, which this plan has none of. The tool prints it without a line break, so the next message runs into it.
- Then it **clears the throttles**, as `--verify` does, unless `--preserve-throttles` is given.

A cancel is not a rollback: it stops a move in progress and returns to the start. A move that has completed cannot be cancelled; you run the rollback plan instead. `--cancel` and `--list` also work with `--bootstrap-controller localhost:9093`, straight to the controllers.

```mistakes
- **No throttle on a big move.** It can saturate the network and push followers of other partitions out of the ISR.
- **A throttle below the write rate.** The copy never catches up and the move never ends. Watch the lag; raise the rate with `--additional`.
- **Never running `--verify`.** The throttle stays on the brokers and topics and slows the next recovery.
- **Thinking `--additional` restarts the copy.** Resubmitting the same plan only changes the rate.
- **Using `--cancel` to undo a finished move.** It only stops running ones; a finished move is undone with the rollback plan.
```

## Practice

```quiz
id: th-four
question: Which configs does `--throttle 10000` set? Choose all that apply.
options:
  - text: "`leader.replication.throttled.rate` and `follower.replication.throttled.rate` on the brokers the move touches"
    correct: true
  - text: "`leader.replication.throttled.replicas` and `follower.replication.throttled.replicas` on the moving topics"
    correct: true
  - "`replica.fetch.max.bytes` on the new broker"
  - "`quota.producer.default` on every broker"
explain: The rates say how fast; the replica lists say which replicas the rates apply to.
```

```quiz
id: th-lists
question: "A plan moves partition 0 from `[1,2]` to `[1,3]`. What goes in `follower.replication.throttled.replicas`?"
options:
  - "0:1,0:2"
  - text: "0:3"
    correct: true
  - "0:1,0:2,0:3"
  - "*"
explain: The follower throttle applies to the move destinations; the leader throttle to the replicas before the move.
```

```quiz
id: th-too-low
question: "A partition takes 30 MB/s of writes, and a move of it runs with `--throttle 20000000`. What happens?"
options:
  - The move finishes, more slowly
  - The producers are slowed to 20 MB/s
  - text: The new replica falls further behind and never joins the ISR, so the move never completes
    correct: true
  - The controller raises the throttle
explain: The throttle must be above the partition's peak write rate.
```

```quiz
id: th-verify
question: A throttled move finished an hour ago and nobody ran `--verify`. What is the state?
options:
  - The throttle expired with the move
  - text: The throttle rates and replica lists are still set, and will slow replication of those replicas next time they fall behind
    correct: true
  - The topic is read-only
  - The controller cleared them when the move completed
explain: Only --verify, --cancel or a manual kafka-configs.sh --delete-config removes them.
```

```quiz
id: th-cancel
question: What does `--cancel` do to a running move from `[1,2]` to `[1,3]`?
options:
  - It finishes the move without a throttle
  - text: It returns the partition to `[1,2]`; broker 3 deletes its partial copy
    correct: true
  - It leaves the partition on `[1,2,3]`
  - It deletes the partition
explain: Cancelling restores the replicas from before the reassignment.
```

```command
id: th-cmd-additional
question: "A move started from `move.json` on the cluster at localhost:9092 is running at 10 kB/s. Raise its throttle to 100000000 bytes per second."
accept:
  - kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --execute --additional --throttle 100000000
pattern: '^kafka-reassign-partitions\.sh (?=.*--bootstrap-server localhost:9092)(?=.*--reassignment-json-file move\.json)(?=.*--execute)(?=.*--additional)(?=.*--throttle 100000000)(?:--bootstrap-server localhost:9092|--reassignment-json-file move\.json|--execute|--additional|--throttle 100000000| )+$'
placeholder: kafka-reassign-partitions.sh …
```

```task
id: th-cancel-it
title: Stop the slow move
goal: |
  A reassignment of `bulk-0` from nodes 1 and 2 to nodes 1 and 3 is running at 10 kB/s; its plan is `~/lab/throttle/move.json`. Stop it, so that `bulk-0` stays on nodes 1 and 2, and leave no throttle on any broker.
setup: |
  @include shared/cluster.sh
  cluster_up
  throttled_move
folder: /home/learner/lab/throttle
hints:
  - "`--cancel` with the same plan file."
  - "`kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --cancel`; without `--preserve-throttles` it also clears the throttles."
checks:
  - name: no reassignment is running
    run: kafka-reassign-partitions.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --list 2>/dev/null | tail -1
    expect: No partition reassignments found.
    within: 30
  - name: bulk-0 is on nodes 1 and 2
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic bulk 2>/dev/null | awk '/Partition:/ {print $8}'
    expect: 1,2
    within: 30
  - name: no broker has a replication throttle
    run: |
      for b in 1 2 3; do
        kafka-configs.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --entity-type brokers --entity-name $b 2>/dev/null
      done | grep -c 'replication.throttled.rate' || true
    expect: "0"
solution: |
  cd ~/lab/throttle
  kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --cancel
```

```task
id: th-finish-it
title: Finish the slow move and clean up
goal: |
  A reassignment of `bulk-0` from nodes 1 and 2 to nodes 1 and 3 is running at 10 kB/s; its plan is `~/lab/throttle/move.json`. Let it finish quickly by raising its throttle to 50000000 bytes per second, and when it is done, remove every throttle it set, on the brokers and on the topic.
setup: |
  @include shared/cluster.sh
  cluster_up
  throttled_move
folder: /home/learner/lab/throttle
hints:
  - "`--execute --additional --throttle 50000000` with the same plan changes the rate."
  - "Then run `--verify` with the plan until it says completed; that run clears the throttles."
checks:
  - name: bulk-0 is on nodes 1 and 3
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic bulk 2>/dev/null | awk '/Partition:/ {print $8}'
    expect: 1,3
    within: 60
  - name: no broker has a replication throttle
    run: |
      for b in 1 2 3; do
        kafka-configs.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --entity-type brokers --entity-name $b 2>/dev/null
      done | grep -c 'replication.throttled.rate' || true
    expect: "0"
    within: 30
  - name: bulk has no throttled replica lists
    run: kafka-configs.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --entity-type topics --entity-name bulk 2>/dev/null | grep -c 'throttled.replicas' || true
    expect: "0"
solution: |
  cd ~/lab/throttle
  kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --execute --additional --throttle 50000000
  for i in $(seq 30); do kafka-reassign-partitions.sh --bootstrap-server localhost:9092 --reassignment-json-file move.json --verify | grep -q '^Clearing broker-level' && break; sleep 2; done
```

## Back to one node

```console runnable
$ cd && klab stop
stopped
```

The cluster, its topics and their configs are gone; the single node is back.
