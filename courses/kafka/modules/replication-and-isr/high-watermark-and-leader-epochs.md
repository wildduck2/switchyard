---
id: high-watermark-and-leader-epochs
title: The high watermark and leader epochs
summary: "Each replica has a log end offset, and the partition has a high watermark: the offset below which every in-sync replica has the records. Consumers read only below it, and acks=all is answered when it passes a write. Hold the high watermark still on the three-node cluster, read it with kafka-get-offsets.sh and the checkpoint files, and see why kafka-log-dirs.sh does not show the gap to the log end. Then change the leader, watch the leader epoch go up in leader-epoch-checkpoint and in the batches, and learn why a returning follower cuts its log by epoch (KIP-101) and not by high watermark."
minutes: 45
objectives:
  - Define the log end offset and the high watermark, and say how the leader computes the high watermark from its followers' fetches
  - Explain why consumers read only below the high watermark and why `acks=all` is answered only when it passes the write
  - Read the high watermark with `kafka-get-offsets.sh` and `replication-offset-checkpoint`, the leader's log end with `kafka-dump-log.sh`, and say why `offsetLag` in `kafka-log-dirs.sh` stays 0
  - Read leader epochs in `leader-epoch-checkpoint`, in `kafka-dump-log.sh` and in a follower's fetch state after a leader change
  - Explain the two failures KIP-101 fixed and how a follower truncates by leader epoch
sources:
  - title: "Design: replication"
    url: https://kafka.apache.org/44/design/design/#replication
  - title: "KIP-101: Alter replication protocol to use leader epoch rather than high watermark for truncation"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-101+-+Alter+Replication+Protocol+to+use+Leader+Epoch+rather+than+High+Watermark+for+Truncation
  - title: "Broker configs: replica.high.watermark.checkpoint.interval.ms"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Topic configs: min.insync.replicas"
    url: https://kafka.apache.org/44/configuration/topic-configs/
resources:
  - title: "KIP-279: Fix log divergence between leader and follower after fast leader fail over"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-279%3A+Fix+log+divergence+between+leader+and+follower+after+fast+leader+fail+over
    kind: spec
    note: The case KIP-101 left open, fixed by asking about the follower's epoch step by step.
  - title: "KIP-595: A Raft protocol for the metadata quorum"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-595%3A+A+Raft+Protocol+for+the+Metadata+Quorum
    kind: spec
    note: Added the diverging-epoch field to fetch responses, which replica fetchers now use too.
---

## Two ends of a partition

[[topics-partitions-and-offsets]] read a partition's end with `kafka-get-offsets.sh` on one node, where there was only one end. With replicas there are two:

- The **log end offset** (LEO) of a replica is the offset the next record appended to *that copy* will get. Each replica has its own: the leader's is the furthest, a follower's is wherever its fetching has got to.
- The **high watermark** (HW) of the partition is the offset up to which every in-sync replica has the records. Records below it are **committed**; records from it up to the leader's log end are written but not committed.

The leader keeps the high watermark. Every follower fetch says "give me records from offset N", which tells the leader that the follower's log end is N. The leader moves the high watermark to the smallest log end in the ISR, and sends it back in every fetch response, so followers learn it one round later. One more rule holds since Kafka 3.7: the high watermark "can't advance if the size of the ISR is smaller than the min ISR" ([eligible leader replicas](https://kafka.apache.org/44/operations/eligible-leader-replicas/)), with `min.insync.replicas` counted at most up to the replication factor. It came with KIP-966's eligible leader replicas, but brokers apply it whether that feature is on or not ([KIP-966](https://cwiki.apache.org/confluence/display/KAFKA/KIP-966%3A+Eligible+Leader+Replicas)); the topic configs page puts it as messages "will not be visible to the consumers until they are replicated to all in-sync replicas" and the minimum is met ([topic configs](https://kafka.apache.org/44/configuration/topic-configs/)).

Two promises rest on it:

- **Consumers read only below the high watermark.** The design page: "Only committed messages are ever given out to the consumer." A record above it could still vanish in a failover, so no consumer sees one. (A `read_committed` consumer stops lower still, at the last stable offset; [[transactions-and-exactly-once]] covers it.)
- **`acks=all` is answered when the high watermark passes the write.** The leader appends the batch, then holds the produce request until every ISR member has fetched past it, and answers. An `acks=all` success means "committed", not "on the leader's disk".

## Holding the high watermark still

The cluster, and a topic that needs all three replicas in sync:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic held --replica-assignment 1:2:3 --config min.insync.replicas=3
Created topic held.

$ printf 'h1\nh2\nh3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic held
```

`--replica-assignment 1:2:3` puts the one partition on all three nodes with node 1 as leader, so the commands below know where to look. Three records with `acks=all`, committed. Now stop node 3, which leaves the ISR at two, below the minimum, and write two more with `acks=1`, which the minimum does not refuse:

```console runnable
$ klab kill 3
node 3 stopped

$ printf 'u1\nu2\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic held --command-property acks=1

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic held
held:0:3
```

The producer prints nothing: the `acks=1` write succeeded. `kafka-get-offsets.sh` asks for the latest offset a consumer could read: the high watermark. It is 3. The two new records are on the leader, and on node 2, which still fetches, but the ISR is below the minimum, so the high watermark stays where it was.

## What kafka-log-dirs.sh shows

`kafka-log-dirs.sh` reports each replica's log, with an `offsetLag` that sounds like the gap between that copy's log end and the high watermark ([[topics-partitions-and-offsets]] read its other fields):

```console runnable
$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list held 2>/dev/null | tail -1 | grep -o '"broker":[0-9]*\|"offsetLag":[0-9]*' | paste -d' ' - -
"broker":1 "offsetLag":0
"broker":2 "offsetLag":0

$ kafka-dump-log.sh --files /var/lib/klab/n1/data/held-0/00000000000000000000.log | grep -o 'lastOffset: [0-9]*'
lastOffset: 2
lastOffset: 4
```

`tail -1` keeps the JSON line, `grep -o` pulls out each broker id and each partition's `offsetLag`, and `paste -d' ' - -` joins them in pairs. Node 3 is down, so it does not answer.

The second command reads the leader's own segment. `kafka-dump-log.sh` prints a line per batch, and `grep -o` keeps each batch's `lastOffset`, the offset of its last record. The first batch, `h1` to `h3`, ends at 2; the second, `u1` and `u2`, at 4. The next record goes one past the last, so node 1's log end is 5. Node 2 still fetches, so its log end is 5 as well.

Both `offsetLag`s say 0, although the log end is 5 and the high watermark 3. `offsetLag` is not that gap. For an ordinary replica the broker reports the high watermark minus the log end, floored at 0 (`getLogEndOffsetLag` in the broker's `ReplicaManager`), and since the log end is never below the high watermark, that is always 0. The field is meant for a **future** replica, a copy being moved to another log directory, where it counts how far the copy is behind the current one ([[reassignment-and-scaling]] moves one). So to see a replica's log end, read its segment, as the second command does: one past the last batch's `lastOffset`. The leader epochs section below reads batches the same way.

What a consumer sees is the committed part. The console consumer here reads partition 0 directly with `--partition` and `--offset earliest`, which needs no consumer group:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic held --partition 0 --offset earliest --timeout-ms 5000
h1
h2
h3
[2026-11-15 08:38:43,384] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 3 messages
```

Three records, not five. With `--partition` the console consumer joins no group, so it prints no notice about the consumer group protocol. `--timeout-ms 5000` stops the consumer after five seconds with nothing new, which it reports as the `ERROR` and `TimeoutException` lines, and then the count. `u1` and `u2` are in the log, at offsets 3 and 4, and the consumer will not get them until they are committed.

## The high watermark on disk

Every broker writes the high watermark of each partition it holds to `replication-offset-checkpoint` in its data directory, every `replica.high.watermark.checkpoint.interval.ms` (5 seconds):

```console runnable
$ grep -H '^held ' /var/lib/klab/n1/data/replication-offset-checkpoint /var/lib/klab/n2/data/replication-offset-checkpoint /var/lib/klab/n3/data/replication-offset-checkpoint
/var/lib/klab/n1/data/replication-offset-checkpoint:held 0 3
/var/lib/klab/n2/data/replication-offset-checkpoint:held 0 3
/var/lib/klab/n3/data/replication-offset-checkpoint:held 0 0
```

`-H` prefixes each line with its file. Each line is `topic partition high-watermark`. Nodes 1 and 2 say 3. Node 3's file was written when it stopped, and here it says 0, although node 3 had all three records: the `acks=all` write waited for it. A follower learns the high watermark from the leader's fetch responses, one round late, and node 3 stopped before a response told it the high watermark was 3. Had it fetched once more first, its file would say 3. A broker reads this file on start as its first idea of where the committed part of each log ends, and node 3's idea is already behind. That one-round lag is why a returning follower no longer cuts its log to this value, as the section on epochs below explains.

Bring node 3 back. It fetches `u1` and `u2`, rejoins the ISR, the ISR is at the minimum again, and the high watermark moves:

```console runnable
$ klab start 3
node 3 started

$ i=0; until kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic held | grep -qx 'held:0:5' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic held
held:0:5

$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list held 2>/dev/null | tail -1 | grep -o '"broker":[0-9]*\|"offsetLag":[0-9]*' | paste -d' ' - -
"broker":1 "offsetLag":0
"broker":2 "offsetLag":0
"broker":3 "offsetLag":0
```

The loop waits until the high watermark is 5, and gives up after 60 tries so a node that never catches up cannot hang the lab. Now `u1` and `u2` are committed and readable. Node 3 answers `kafka-log-dirs.sh` again, and its `offsetLag` is 0 like the others, as it always is for an ordinary replica.

## Leader epochs

Every time a partition gets a new leader, its **leader epoch** goes up by one. The epoch names a leader's term: "the records written while node 1 led, the first time", then "while node 2 led". The leader stamps its epoch on every batch it appends, and each replica keeps, per partition, the list of epochs and the offset each started at, in `leader-epoch-checkpoint` ([[the-log-on-disk]] saw it on one node, with one entry).

A topic whose leader you control:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic epochs --replica-assignment 1:2:3 --config min.insync.replicas=2
Created topic epochs.

$ printf 'e1\ne2\ne3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic epochs

$ cat /var/lib/klab/n1/data/epochs-0/leader-epoch-checkpoint
0
1
0 0
```

The checkpoint layout: a format version (`0`), the number of entries (`1`), then one `epoch start-offset` line per entry: epoch 0 began at offset 0. Stop node 1, the leader, and write two more records under the new one:

```console runnable
$ klab kill 1
node 1 stopped

$ kafka-topics.sh --bootstrap-server localhost:9192 --describe --topic epochs | grep Partition:
	Topic: epochs	Partition: 0	Leader: 2	Replicas: 1,2,3	Isr: 2,3	Elr: 	LastKnownElr: 

$ printf 'e4\ne5\n' | kafka-console-producer.sh --bootstrap-server localhost:9192 --topic epochs

$ cat /var/lib/klab/n2/data/epochs-0/leader-epoch-checkpoint
0
2
0 0
1 3
```

Node 1 is down, so these commands use node 2's port, 9192. The controller picked node 2, the next replica in the list that is in the ISR. Node 2's checkpoint now has two entries: epoch 0 from offset 0, epoch 1 from offset 3. The batches say the same:

```console runnable
$ kafka-dump-log.sh --files /var/lib/klab/n2/data/epochs-0/00000000000000000000.log | sed -n 's/^baseOffset: \([0-9]*\) lastOffset: \([0-9]*\).*partitionLeaderEpoch: \([0-9]*\).*/offsets \1-\2 written in epoch \3/p'
offsets 0-2 written in epoch 0
offsets 3-4 written in epoch 1
```

The `sed` keeps three fields of each batch line: its first and last offset and its `partitionLeaderEpoch`. Each producer run wrote one batch. Now start node 1 again. It comes back as a follower of node 2, and its fetcher starts from what its log says:

```console runnable
$ klab start 1
node 1 started

$ grep 'Added fetcher' /var/lib/klab/n1/logs/server.log | grep 'epochs-0' | tail -1
[2026-11-15 08:39:01,285] INFO [ReplicaFetcherManager on broker 1] Added fetcher to broker 2 for partitions HashMap(held-0 -> InitialFetchState(Some(JoZxlJ4yQjaQdKXlVT4wHg),BrokerEndPoint[id=2, host=localhost, port=9192],1,5), epochs-0 -> InitialFetchState(Some(IbTkC3M3QpqU7iv58zS8Mg),BrokerEndPoint[id=2, host=localhost, port=9192],1,3)) (kafka.server.ReplicaFetcherManager)

$ cat /var/lib/klab/n1/data/epochs-0/leader-epoch-checkpoint
0
2
0 0
1 3
```

Node 1 led `held` too, so the same line adds `held-0`, from offset 5 under node 2's epoch 1. For `epochs-0`, node 1's fetcher started at offset 3, its own log end, under the current leader epoch 1. Its first fetch also says that its last batch was from epoch 0. The leader checks that against its own list: epoch 0 on the leader ended at offset 3, where node 1's log ends too, so the two logs agree and nothing is cut. Node 1 fetched `e4` and `e5`, and when it appended their batch, from epoch 1, it added `1 3` to its own checkpoint. Every replica's list is the same now. If `cat` still shows one entry, node 1 has not fetched yet; run it again.

## Why epochs and not the high watermark

Before Kafka 0.11, a returning follower did something simpler: it cut its log back to its own last known high watermark and fetched from there. KIP-101 describes two ways that lost committed data or let copies split ([KIP-101](https://cwiki.apache.org/confluence/display/KAFKA/KIP-101+-+Alter+Replication+Protocol+to+use+Leader+Epoch+rather+than+High+Watermark+for+Truncation)).

**The high watermark arrives one round late.** Two replicas, A leading and B following:

| Step | A (leader) | B (follower) |
| --- | --- | --- |
| 1 | appends m2 at offset 1 | fetches m2; its log end is 2, but its high watermark is still 1 |
| 2 | sees B at 2, moves the HW to 2: m2 is committed, the producer is told | has not fetched again, so it does not know the HW is 2 |
| 3 | | restarts, cuts its log to its HW, 1: m2 is gone from B |
| 4 | crashes | becomes leader, without m2 |
| 5 | comes back as a follower of B; B's log ends at 1, so A cuts its own log back to 1 to match: m2 is gone from A too | |

m2 was acknowledged and is gone from both. Neither replica did anything wrong except trust a high watermark that "the follower takes an extra round of RPC to update".

**Copies can split after crashes.** Flushes to disk are asynchronous, so after a power loss replicas can come back with different amounts of their logs, "an arbitrary number of messages behind one another". If both lose their tails and the follower comes back first, becomes leader and takes new writes at offsets the old leader also used, the two logs then hold different records at the same offsets, and truncating to a high watermark does not notice.

**The fix** is the epoch list. A follower that becomes a follower asks the leader where its own last epoch ended, and cuts its log to that offset, which is exactly the point where the two copies stop sharing history:

1. The follower takes the latest epoch in its `leader-epoch-checkpoint`.
2. It asks the leader for the end offset of that epoch: the start of the next epoch the leader knows, or the leader's log end if it is still the current one. KIP-101 added the **OffsetsForLeaderEpoch** request for this.
3. It cuts its log to that offset if its own log goes further, and drops checkpoint entries past it.
4. It fetches from there, adding epoch entries as it appends batches with new epochs.

In the first case B asks "where did epoch 0 end?", A says "at 2", and B keeps m2. In the second the leader's answer points at the offset where the new epoch began, so the old leader cuts the records only it has and takes the new ones: the copies agree again. The records it cut were never committed.

Since Kafka 2.8 the question rides on the fetch itself: a fetch says which epoch its last record came from, and when the leader sees that the follower's log goes past where that epoch ended, it answers with a **diverging epoch** and the end offset instead of records, and the follower cuts and fetches again. Same rule, one round trip fewer. Before that, KIP-279, in Kafka 2.0, had fixed a case of fast leader changes in a row that the first version missed.

The KIP also names its limit: it "does not protect against log divergence for clusters that use the setting unclean.leader.election.enable=true". A replica that was not in sync has no committed history to keep; the last lesson of this module goes there.

```mistakes
- **Reading `kafka-get-offsets.sh` as the leader's log end.** It returns the high watermark, what consumers can read; records above it are written but not committed.
- **Taking an `acks=1` success as "committed".** The leader answered after its own append; the high watermark may not move for a long time.
- **Expecting a follower's high watermark to be current.** It learns the value one fetch later, which is exactly why truncation stopped using it.
- **Thinking a leader epoch counts writes.** It counts leaders: it changes only when leadership moves.
```

## Practice

```quiz
id: hw-what
question: What is the high watermark of a partition?
options:
  - The leader's log end offset
  - The largest offset any replica has
  - text: The offset up to which every in-sync replica has the records
    correct: true
  - The offset of the last record a consumer committed
explain: The leader sets it to the smallest log end offset in the ISR.
```

```quiz
id: hw-consumers
question: A record sits above the high watermark on the leader. Who can read it?
options:
  - Every consumer
  - Only consumers with isolation.level=read_uncommitted
  - text: No consumer; only followers fetch it
    correct: true
  - Only the producer that wrote it
explain: Followers fetch up to the leader's log end; consumers stop at the high watermark.
```

```quiz
id: hw-offsetlag
question: "Node 3 is down. The leader of a partition holds 5 records and its high watermark is 3. What `offsetLag` does `kafka-log-dirs.sh` show for the leader's copy?"
options:
  - text: "0"
    correct: true
  - "2"
  - "3"
  - "5"
explain: For an ordinary replica the broker reports the high watermark minus the log end, floored at 0, so it is always 0; the field measures a future copy moving between log directories. The leader's log end is in its segment, one past the last batch's lastOffset.
```

```quiz
id: hw-epoch
question: When does a partition's leader epoch go up?
options:
  - On every write
  - text: When the partition gets a new leader
    correct: true
  - When a segment rolls
  - Every replica.high.watermark.checkpoint.interval.ms
explain: It names a leader's term, and every batch carries the epoch it was written in.
```

```quiz
id: hw-kip101
question: Why does a returning follower no longer cut its log to its own high watermark?
options:
  - The high watermark is not stored on disk
  - text: A follower learns the high watermark one round late, so cutting to it can remove committed records
    correct: true
  - It would be too slow
  - The controller forbids it
explain: It asks the leader where its last epoch ended and cuts there instead.
```

```task
id: hw-ends
title: Read both ends
goal: |
  On the topic `held`, node 3 is down and some records are written but not committed. Write the partition's high watermark to `~/lab/hw/hw.txt` and the leader's log end offset to `~/lab/hw/leo.txt`, each as a bare number.
setup: |
  @include shared/cluster.sh
  cluster_up
  labdir hw
  ctopic held --replica-assignment 1:2:3 --config min.insync.replicas=3
  printf 'h1\nh2\nh3\n' | kafka-console-producer.sh --bootstrap-server $B3 --topic held 2>/dev/null
  klab kill 3 >/dev/null
  printf 'u1\nu2\n' | kafka-console-producer.sh --bootstrap-server $B3 --topic held --command-property acks=1 2>/dev/null
folder: /home/learner/lab/hw
hints:
  - "`kafka-get-offsets.sh` prints `topic:partition:high-watermark`."
  - "Node 1 leads. Its log end is one past the `lastOffset` of the last batch that `kafka-dump-log.sh --files /var/lib/klab/n1/data/held-0/00000000000000000000.log` prints; `offsetLag` in `kafka-log-dirs.sh` stays 0 and does not help."
checks:
  - name: hw.txt says 3
    run: cat /home/learner/lab/hw/hw.txt
    expect: "3"
  - name: leo.txt says 5
    run: cat /home/learner/lab/hw/leo.txt
    expect: "5"
solution: |
  kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic held | cut -d: -f3 > ~/lab/hw/hw.txt
  last=$(kafka-dump-log.sh --files /var/lib/klab/n1/data/held-0/00000000000000000000.log | grep -o 'lastOffset: [0-9]*' | tail -1 | cut -d' ' -f2)
  echo $((last + 1)) > ~/lab/hw/leo.txt
```

```task
id: hw-epochs
title: Copy a follower's epoch list
goal: |
  The topic `epochs` was led by node 1, then by node 2 while node 1 was down, and node 1 is back as a follower. Copy the epoch entries of node 1's `leader-epoch-checkpoint` for `epochs-0`, without the two header lines, to `~/lab/hw/epochs.txt`.
setup: |
  @include shared/cluster.sh
  cluster_up
  labdir hw
  ctopic epochs --replica-assignment 1:2:3 --config min.insync.replicas=2
  printf 'e1\ne2\ne3\n' | kafka-console-producer.sh --bootstrap-server $B3 --topic epochs 2>/dev/null
  klab kill 1 >/dev/null
  printf 'e4\ne5\n' | kafka-console-producer.sh --bootstrap-server localhost:9192,localhost:9292 --topic epochs 2>/dev/null
  klab start 1 >/dev/null
  i=0
  while [ "$i" -lt 60 ] && [ -n "$(kafka-topics.sh --bootstrap-server $B3 --describe --topic epochs --under-replicated-partitions 2>/dev/null)" ]; do
    i=$((i + 1)); sleep 1
  done
folder: /home/learner/lab/hw
hints:
  - "The file is `/var/lib/klab/n1/data/epochs-0/leader-epoch-checkpoint`."
  - "`tail -n +3` prints a file from its third line."
checks:
  - name: epochs.txt starts with epoch 0 at 0 and has an epoch starting at 3
    run: cat /home/learner/lab/hw/epochs.txt
    match: '0 0\n[0-9]+ 3(\n[0-9]+ [0-9]+)*'
  - name: epochs.txt is the start of node 1's list
    run: |
      n=$(wc -l < /home/learner/lab/hw/epochs.txt)
      tail -n +3 /var/lib/klab/n1/data/epochs-0/leader-epoch-checkpoint | head -n "$n" | cmp -s - /home/learner/lab/hw/epochs.txt && echo same
    expect: same
solution: |
  tail -n +3 /var/lib/klab/n1/data/epochs-0/leader-epoch-checkpoint > ~/lab/hw/epochs.txt
```

## Back to one node

```console runnable
$ klab stop
stopped
```
