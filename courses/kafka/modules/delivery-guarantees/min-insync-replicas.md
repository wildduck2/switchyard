---
id: min-insync-replicas
title: min.insync.replicas on a three-node cluster
summary: "acks=all waits for the in-sync replicas that are left, and min.insync.replicas says how few is too few. On a three-node cluster, stop one node and watch a topic that needs two in-sync replicas keep accepting writes while one that needs three refuses them with NOT_ENOUGH_REPLICAS, see an acks=1 write held unreadable, then bring the node back. Choose the replication factor and the minimum together, and know what each pair survives."
minutes: 45
objectives:
  - Start the lab's three-node cluster with `klab cluster`, and stop and start one node with `klab kill` and `klab start`
  - Create topics with three replicas and a `min.insync.replicas`, and read the ISR in `kafka-topics.sh --describe`
  - Show that `acks=all` is refused with `NOT_ENOUGH_REPLICAS` when the ISR is below the minimum, and that `acks=1` is not
  - Show that records written while the ISR is below the minimum stay unreadable until it recovers
  - Choose a replication factor and minimum for a topic, and say how many failures each pair survives for writes and for data
sources:
  - title: "Design: availability and durability guarantees"
    url: https://kafka.apache.org/44/design/design/#availability-and-durability-guarantees
  - title: "Topic configs: min.insync.replicas, unclean.leader.election.enable"
    url: https://kafka.apache.org/44/configuration/topic-configs/
  - title: "Broker configs: min.insync.replicas, replica.lag.time.max.ms, default.replication.factor"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Eligible leader replicas"
    url: https://kafka.apache.org/44/operations/eligible-leader-replicas/
  - title: "Design: replication"
    url: https://kafka.apache.org/44/design/design/#replication
---

## The minimum

The previous lessons left a gap: `acks=all` waits for every replica in the **current** ISR, and the ISR can shrink to the leader alone. **`min.insync.replicas`** closes it. When a producer uses `acks=all`, it is "the minimum number of replicas that must acknowledge a write for the write to be considered successful", and "if this minimum cannot be met, then the producer will raise an exception (either `NotEnoughReplicas` or `NotEnoughReplicasAfterAppend`)" ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)). The count includes the leader.

- It is a **topic** setting, with a broker-wide default of the same name. Both default to **1**, so out of the box it changes nothing.
- It applies to **`acks=all` writes only**. An `acks=1` or `acks=0` producer is never refused for it.
- It is a **floor, not a target**: when the ISR has more members than the minimum, `acks=all` still waits for all of them.
- It is **capped by the replication factor**. The broker uses the smaller of the two, which is why the previous lesson's one-replica `trap` with a minimum of 2 accepted its write.

The design page calls it a trade: the partition "will only accept writes if the size of the ISR is above a certain minimum", which gives better consistency, but "it reduces availability since the partition will be unavailable for writes" while the ISR is short ([design](https://kafka.apache.org/44/design/design/#availability-and-durability-guarantees)). The setup the page recommends: "replication factor 3, this setting at 2, and `acks=all`".

One node cannot show any of this, since every topic there has one replica. So this lesson uses three.

## Three nodes

`klab cluster` stops the course's node and starts three combined nodes, each a broker and a KRaft controller, as three processes on this machine. It waits until all three answer:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ klab status
cluster node 1: localhost:9092
cluster node 2: localhost:9192
cluster node 3: localhost:9292
```

- **Nodes 1, 2 and 3** listen for clients on 9092, 9192 and 9292, and for each other's controller traffic on 9093, 9193 and 9293. Their data is in `/var/lib/klab/n1` to `n3`.
- **Node 1 took over 9092**, the port the course's node used, so commands that name `localhost:9092` now reach the cluster.
- The three controllers form one quorum. A majority, two of three, must be up for the cluster to change its metadata, elect leaders or shrink an ISR. That is why this lesson stops one node at a time, never two.

This cluster needs most of the machine's memory: run nothing else beside it, and run `klab stop` at the end of the lesson to get the single node back.

## Two topics

Create two topics with three replicas each, one with the recommended minimum of 2 and one that demands all three:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic safe --partitions 1 --replication-factor 3 --config min.insync.replicas=2
Created topic safe.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic strict --partitions 1 --replication-factor 3 --config min.insync.replicas=3
Created topic strict.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic safe,strict
Topic: safe	TopicId: roQzQ_6DSxacARD9SyIeMQ	PartitionCount: 1	ReplicationFactor: 3	Configs: min.insync.replicas=2
	Topic: safe	Partition: 0	Leader: 3	Replicas: 3,1,2	Isr: 3,1,2	Elr: 	LastKnownElr: 
Topic: strict	TopicId: X6k3dEgkQfmhVZ1nQNJ0pg	PartitionCount: 1	ReplicationFactor: 3	Configs: min.insync.replicas=3
	Topic: strict	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2,3	Elr: 	LastKnownElr: 
```

`--replication-factor 3` is needed: these nodes' `default.replication.factor` is 1, as it is by default. `--topic safe,strict` describes both. On the partition lines:

- **`Leader`**: the node id of the leader. The controller spreads leaders: here `safe` is led by node 3 and `strict` by node 1. Yours may differ; read the rest of the lesson with your own leaders.
- **`Replicas`**: the nodes that hold the partition, the first being the preferred leader.
- **`Isr`**: the in-sync replicas. All three, since nothing has happened yet.
- **`Elr`** and **`LastKnownElr`**: the eligible leader replicas, empty for now. They are explained below.

`Configs: min.insync.replicas=2` lists the topic's own settings, the ones that differ from the defaults.

Write to both with `acks=all`, the default. Both succeed:

```console runnable
$ printf 's1\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic safe

$ printf 't1\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic strict

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic safe,strict
safe:0:1
strict:0:1
```

## One node down

`klab kill 3` stops node 3 and waits until its process is gone:

```console runnable
$ klab kill 3
node 3 stopped

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic safe,strict | grep Partition:
	Topic: safe	Partition: 0	Leader: 1	Replicas: 3,1,2	Isr: 1,2	Elr: 	LastKnownElr: 
	Topic: strict	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2	Elr: 3	LastKnownElr: 
```

`grep Partition:` keeps the partition lines. Node 3 is still listed in `Replicas`, since it still holds a copy, but it left both ISRs: a node shutting down tells the controller, which removes it at once. Had it crashed instead, the controller would have removed it once its heartbeats stopped for `broker.session.timeout.ms` (9 seconds by default); a node that is alive but falling behind leaves after `replica.lag.time.max.ms`, 30 seconds. `safe` had its leader on node 3, so the controller moved leadership to node 1, a member of the ISR. `strict` was led by node 1 all along and kept it.

The two topics now differ in one column. `strict` lists node 3 in **`Elr`**, `safe` does not. `strict`'s ISR fell from three to two, below its minimum of 3, and a replica removed from an ISR that is below the minimum is kept as an **eligible leader replica**: it had every committed record when it left, since nothing can be committed while the ISR is short. `safe`'s ISR of two still meets its minimum of 2, so node 3 simply left it. The section on eligible leader replicas below says what the list is for.

Each ISR now has two members. For `safe` that meets the minimum of 2; for `strict` it is one short. Write to both again, with a 10-second delivery timeout so the refused write gives up quickly:

```console runnable
$ printf 's2\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic safe

$ printf 't2\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic strict --command-property delivery.timeout.ms=10000 --command-property request.timeout.ms=5000 2>&1 | grep -v WARN
[2026-11-14 15:24:02,908] ERROR Error when sending message to topic strict with key: null, value: 2 bytes with error: (org.apache.kafka.clients.producer.internals.ErrorLoggingCallback)
org.apache.kafka.common.errors.NotEnoughReplicasException: Messages are rejected since there are fewer in-sync replicas than required.

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic safe,strict
safe:0:2
strict:0:1
```

`2>&1 | grep -v WARN` hides the retry lines the previous lesson described and keeps the final error: the `ErrorLoggingCallback` line, with the size of the refused value (`2 bytes`, the text `t2`), and the exception for `NOT_ENOUGH_REPLICAS`. `safe` took `s2`, with two copies. `strict` refused `t2`; the console producer retried it three times, its own default for `retries`, and gave up within a second or two, long before the 10-second delivery timeout. Its offset is still 1: nothing was written.

That refusal is the point of the setting: a producer that asked for three copies gets an error instead of a record with two. The cost is that `strict` cannot take `acks=all` writes at all while one node is down, which for most topics is the wrong trade.

## acks=1 is not refused

The minimum only applies to `acks=all`. Write to `strict` with `acks=1`:

```console runnable
$ printf 't3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic strict --command-property acks=1

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic strict
strict:0:1

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic strict --time -1
strict:0:1
```

The producer printed no error: the leader wrote `t3` and answered. Yet `kafka-get-offsets.sh` still says 1. That tool asks for the **latest** offset as a consumer sees it, which is the high watermark, and `--time -1` asks for the same thing explicitly ([[first-steps]] introduced it). The record is in the leader's log, at offset 1 (offset 0 is `t1`; the refused `t2` took no offset), but not committed.

The topic config page says why: "Regardless of the `acks` setting, the messages will not be visible to the consumers until they are replicated to all in-sync replicas and the `min.insync.replicas` condition is met." That second condition has held since Kafka 3.7 whatever the feature levels (KAFKA-15583), and the eligible leader replicas page states it: "the high watermark for the data partition can't advance if the size of the ISR is smaller than the min ISR" ([eligible leader replicas](https://kafka.apache.org/44/operations/eligible-leader-replicas/)). `t3` is on nodes 1 and 2, every member of the ISR, and still not committed. So `acks=1` got the producer an answer, not a readable record. A consumer will see `t3` only once the ISR is back to three.

## The node comes back

```console runnable
$ klab start 3
node 3 started

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic safe,strict | grep Partition:
	Topic: safe	Partition: 0	Leader: 1	Replicas: 3,1,2	Isr: 1,2,3	Elr: 	LastKnownElr: 
	Topic: strict	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2,3	Elr: 	LastKnownElr: 

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic safe,strict
safe:0:2
strict:0:2
```

Node 3 started, fetched what it missed from each leader (`s2` for `safe`, `t3` for `strict`) and was added back to both ISRs; `strict`'s `Elr` is empty again, since its ISR is full. With three in sync, `strict`'s high watermark moved past `t3`, and consumers can now read it. If the describe shows only two members, node 3 is still catching up; run it again.

Leadership did not move back to node 3: the controller only moves leaders back to the preferred replica after a while, or when asked, which [[reassignment-and-scaling]] covers.

## What each pair survives

With `acks=all`, `RF` replicas and a minimum of `M`, an acknowledged record is on at least `M` replicas. Two different questions follow:

- **How many nodes can be down while writes still succeed?** `RF - M`.
- **How many nodes can be lost for good without losing an acknowledged record?** `M - 1`, since at least one of the `M` copies must survive.

| RF | `min.insync.replicas` | Writes survive | Acknowledged data survives | Use |
| --- | --- | --- | --- | --- |
| 3 | 1 | 2 down | 0 lost, in the worst case | the defaults; `acks=all` can degrade to one copy |
| 3 | 2 | 1 down | 1 lost | the usual choice |
| 3 | 3 | 0 down | 2 lost | rare: every maintenance restart blocks writes |
| 5 | 3 | 2 down | 2 lost | critical topics that must ride out a rolling restart during a failure |
| 1 | 1 | 0 down | 0 lost | a lab or scratch data |

A minimum equal to the replication factor looks safest and is the least available: the first restart of any broker stops writes. And `min.insync.replicas` above the replication factor, the previous lesson's `trap`, does not stop writes at all: the broker caps it at the replication factor, so it acts as "every replica", without a warning.

## When every in-sync replica is gone

The minimum decides when writes stop. A different setting decides what happens when the leader dies and no in-sync replica is left to take over. **`unclean.leader.election.enable`**, false by default, would let a replica outside the ISR become leader "as a last resort, which may cause data loss": the records it missed are gone. With it false, the partition stays offline until an in-sync replica returns; "By default from version 0.11.0.0, Kafka chooses the first strategy and favor waiting for a consistent replica."

**Eligible leader replicas** (ELR), on by default in new clusters since 4.1, narrow the gap. A replica that was in the ISR when the ISR fell below the minimum is remembered as eligible, since it still has every committed record, so the controller can elect it cleanly later even though it is no longer in the ISR. That is why `strict` listed node 3 in `Elr` while it was stopped. `LastKnownElr`, empty throughout this lesson, records ELR members that came back from an unclean shutdown. [[replication-and-isr]] and [[a-three-node-cluster]] go into both.

## Back to one node

```console runnable
$ klab stop
stopped

$ klab status
default node: localhost:9092
```

`klab stop` stops the three nodes, deletes their data, and starts the course's node again. The topics `safe` and `strict` went with the cluster.

```mistakes
- **Using `acks=all` without raising `min.insync.replicas`.** With the default of 1, it degrades to one copy when the followers fall out.
- **Setting the minimum equal to the replication factor.** Any one broker down stops all `acks=all` writes to the topic.
- **Expecting the minimum to refuse `acks=1` writes.** It does not; they are written, though not readable until the ISR recovers.
- **Setting the minimum above the replication factor to be extra safe.** The broker caps it at the replication factor.
- **Forgetting `--replication-factor`.** `default.replication.factor` is 1 unless the brokers set it, so a topic on a three-node cluster gets one replica.
- **Stopping two of three combined nodes.** The controller quorum loses its majority, and nothing in the cluster can change.
```

## Practice

```quiz
id: mi-which-acks
question: Which producers can min.insync.replicas refuse?
options:
  - All producers
  - text: Only those using acks=all (or -1)
    correct: true
  - Only those using acks=1
  - Only idempotent producers
explain: acks=0 and acks=1 writes are never refused for it.
```

```quiz
id: mi-survive
question: A topic has replication factor 3 and min.insync.replicas=2, written with acks=all. How many brokers can be down while writes still succeed?
options:
  - 0
  - text: 1
    correct: true
  - 2
  - 3
explain: RF - M = 1. With two down, the ISR is one, below the minimum.
```

```quiz
id: mi-data
question: With replication factor 3, min.insync.replicas=2 and acks=all, how many brokers can be lost for good without losing an acknowledged record?
options:
  - 0
  - text: 1
    correct: true
  - 2
  - 3
explain: Every acknowledged record has at least 2 copies, so losing one leaves one.
```

```quiz
id: mi-hidden
question: The ISR of a topic with min.insync.replicas=3 has shrunk to two. A producer writes a record with acks=1 and is told it succeeded. When can a consumer read it?
options:
  - At once
  - text: Once the ISR is back to three and the high watermark moves past it
    correct: true
  - Never; it was discarded
  - After unclean leader election
explain: Consumers only see committed records, and the high watermark does not advance while the ISR is below the minimum.
```

```quiz
id: mi-default
question: What is the default min.insync.replicas?
options:
  - text: 1
    correct: true
  - 2
  - The replication factor
  - A majority of the replicas
explain: So acks=all alone does not guarantee more than one copy.
```

```command
id: mi-cmd
question: Set min.insync.replicas to 2 on the existing topic `orders`, on the cluster at localhost:9092.
accept:
  - kafka-configs.sh --bootstrap-server localhost:9092 --alter --entity-type topics --entity-name orders --add-config min.insync.replicas=2
pattern: '^kafka-configs\.sh (?=.*--bootstrap-server localhost:9092)(?=.*--alter)(?=.*--entity-type topics)(?=.*--entity-name orders)(?=.*--add-config min\.insync\.replicas=2)(?:--bootstrap-server localhost:9092|--alter|--entity-type topics|--entity-name orders|--add-config min\.insync\.replicas=2| )+$'
placeholder: kafka-configs.sh …
```

```task
id: mi-payments
title: A topic that keeps two copies
goal: |
  On the three-node cluster, create the topic `payments` with one partition, three replicas, and a `min.insync.replicas` of 2. Start the cluster with `klab cluster` if it is not running.
setup: |
  @include shared/cluster.sh
  cluster_up
  kafka-topics.sh --bootstrap-server $B3 --delete --if-exists --topic payments >/dev/null 2>&1 || true
hints:
  - "`--replication-factor 3 --config min.insync.replicas=2`"
checks:
  - name: payments has three replicas
    run: |
      kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic payments 2>/dev/null | grep -o 'ReplicationFactor: [0-9]*'
    expect: "ReplicationFactor: 3"
    within: 20
  - name: payments needs two in sync
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic payments 2>/dev/null | grep -o 'min.insync.replicas=[0-9]*'
    expect: "min.insync.replicas=2"
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments --partitions 1 --replication-factor 3 --config min.insync.replicas=2
```

```task
id: mi-one-down
title: Keep writing with a node down
goal: |
  The topic `ledger` has three replicas and needs two in sync. Stop node 2, then write three records to `ledger` with `acks=all` while it is down. Leave node 2 stopped.
setup: |
  @include shared/cluster.sh
  cluster_up
  topic3 ledger 2
hints:
  - "`klab kill 2`"
  - "The console producer's default is `acks=all`. Pipe three lines into it."
checks:
  - name: node 2 is stopped
    run: klab status | grep -c '^cluster node 2:'
    expect: "0"
  - name: ledger holds three committed records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --topic ledger 2>/dev/null
    expect: "ledger:0:3"
    within: 20
solution: |
  klab kill 2
  printf 'l1\nl2\nl3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ledger
```

```task
id: mi-strict
title: Unblock a strict topic
goal: |
  The topic `audit` needs all three replicas in sync, and node 3 is down, so `acks=all` writes to it are refused. Without changing the topic, make it writable again, and then write one record to it with `acks=all`.
setup: |
  @include shared/cluster.sh
  cluster_up
  topic3 audit 3
  klab kill 3 >/dev/null
hints:
  - "`klab status` shows which node is missing."
  - "`klab start 3`, then wait until `kafka-topics.sh --describe --topic audit` lists three ISR members."
checks:
  - name: all three replicas are in sync
    run: |
      kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic audit 2>/dev/null | grep -o 'Isr: [0-9,]*' | tr -cd ',' | wc -c | tr -d ' '
    expect: "2"
    within: 60
  - name: audit still needs three
    run: kafka-topics.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic audit 2>/dev/null | grep -o 'min.insync.replicas=[0-9]*'
    expect: "min.insync.replicas=3"
  - name: audit holds one committed record
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --topic audit 2>/dev/null
    expect: "audit:0:1"
    within: 30
solution: |
  klab start 3
  i=0; until kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic audit | grep -Eq 'Isr: [0-9],[0-9],[0-9]' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
  printf 'a1\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic audit
```
