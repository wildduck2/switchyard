---
id: what-replication-costs
title: What replication costs in the cloud
summary: "Classic Kafka keeps every partition on several brokers and copies each byte from the leader to the followers over the network. In the cloud the followers sit in other availability zones, and two of the three big clouds bill that traffic. Measure the copies on the three-node cluster with kafka-log-dirs.sh, count which bytes cross a zone for producers, followers and consumers, and see what follower fetching saves and what it cannot."
minutes: 35
objectives:
  - Measure with `kafka-log-dirs.sh` that a topic with replication factor 3 holds three byte-identical copies, and one with replication factor 1 holds one
  - Count the bytes that cross an availability zone for one gigabyte produced, for the producer, the followers and the consumers
  - Read `broker.rack` and `replica.selector.class` on a broker, and say what follower fetching (KIP-392) saves and what it leaves
  - Quote the cross-zone prices KIP-1150 gives, and say why diskless designs start from them
sources:
  - title: "KIP-1150: Diskless Topics"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1150:+Diskless+Topics
  - title: "Broker configs (broker.rack, replica.selector.class)"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "WarpStream: architecture (vendor documentation)"
    url: https://docs.warpstream.com/warpstream/overview/architecture
  - title: "AutoMQ on GitHub (vendor README)"
    url: https://github.com/AutoMQ/automq
resources:
  - title: "Redpanda: Cloud Topics (vendor documentation)"
    url: https://docs.redpanda.com/streaming/current/develop/manage-topics/cloud-topics/
    kind: docs
    note: Another vendor's estimate of how much of the cost replication is, in its own words.
---

## Where the money goes

[[replication-and-isr]] showed what replication buys: a partition survives the loss of a broker because its followers hold every acknowledged record. [[a-three-node-cluster]] ran that on one machine. In a cloud deployment the three brokers are not on one machine, nor in one data centre: they are spread over three **availability zones** (AZs), separate buildings in one region, so that a whole zone can fail and the cluster keeps running. That is what `broker.rack` is for, and it is the reason classic Kafka is safe.

It is also where the bill comes from. KIP-1150, the proposal that brings diskless topics to Apache Kafka, opens its motivation with the prices:

- "Two out of the 3 major clouds charge for cross-availability-zone traffic"
- "AWS charges 0.02$ per GiB"
- "Google Cloud charges 0.01$ per GiB"
- "Azure does not charge cross-AZ traffic"

The vendors put it more strongly. WarpStream's architecture page gives cross-AZ replication "an effective cost of $0.05/GB in AWS at retail prices", "the same cost as storing data in S3 for over 2 months!". AutoMQ's README claims that in traditional Kafka setups "over 80% of costs arise from cross-AZ traffic". Both are vendor claims, from companies that sell the alternative; the KIP's prices are the ones to compute with, and the next sections show where the gigabytes come from.

## The copies, measured

Start the three-node cluster. It stops the default node and uses about 1.1 GB of memory, so run nothing else beside it:

```console runnable
$ klab cluster
cluster up: brokers localhost:9092,localhost:9192,localhost:9292 (nodes 1-3)
```

Create two topics with one partition each, one replicated three times and one not replicated at all, and wait until the replicated one has every replica in sync:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic rf3 --partitions 1 --replication-factor 3 --config min.insync.replicas=2
Created topic rf3.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic rf1 --partitions 1 --replication-factor 1
Created topic rf1.

$ w=0; until [ -z "$(kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic rf3 --under-replicated-partitions)" ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic rf3 | grep Partition:
	Topic: rf3	Partition: 0	Leader: 1	Replicas: 1,2,3	Isr: 1,2,3	Elr: 	LastKnownElr: 
```

- **`--under-replicated-partitions`** lists only partitions whose ISR is smaller than their replica list; empty output means all three replicas are in sync. The loop gives up after 60 tries, so a partition that never catches up cannot hang the lab.
- **`Replicas: 1,2,3`**: the partition lives on all three brokers, the leader, node 1, first. Your leader and order may differ.
- **`Isr: 1,2,3`**: all three are in sync. **`Elr`** and **`LastKnownElr`** are empty: no replica has left the ISR, so there are no eligible leader replicas to list ([[replication-and-isr]]).

Write the same load to both: 10000 records of 1000 bytes, as fast as the cluster takes them, `acks=all`:

```console runnable
$ for t in rf1 rf3; do kafka-producer-perf-test.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --topic $t --num-records 10000 --record-size 1000 --throughput -1 --command-property acks=all | tail -1; done
10000 records sent, 3081.664099 records/sec (2.94 MB/sec), 1528.54 ms avg latency, 2103.00 ms max latency, 1572 ms 50th, 2059 ms 95th, 2095 ms 99th, 2103 ms 99.9th.
10000 records sent, 1028.277635 records/sec (0.98 MB/sec), 4357.94 ms avg latency, 8135.00 ms max latency, 4036 ms 50th, 7432 ms 95th, 8033 ms 99th, 8135 ms 99.9th.
```

- **`--throughput -1`**: no rate cap; the point here is bytes, not speed.
- **`acks=all`**: the default since 3.0, written out because the next step depends on every replica having the records.

Now ask each broker what it holds. `kafka-log-dirs.sh` (read in [[reassignment-and-scaling]]) prints two progress lines and one line of JSON; the pipeline keeps each replica's `size`, then counts and adds them per topic:

```console runnable
$ for t in rf1 rf3; do kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list $t | tail -1 | grep -o '"size":[0-9]*' | cut -d: -f2 | awk -v t=$t '{n++; s+=$1} END {print t, n " replicas", s " bytes"}'; done
rf1 1 replicas 10128131 bytes
rf3 3 replicas 30384375 bytes
```

- **`--topic-list $t`** keeps only that topic's partitions; brokers that hold none appear with an empty `partitions` list and add no `size`.
- **`grep -o '"size":[0-9]*'`** prints one `"size":N` per replica, **`cut -d: -f2`** keeps the number, and **`awk`** counts the lines (`n`) and sums them (`s`), printing once at the `END`.

The same ten megabytes became one copy on one topic and three on the other: `rf3` holds 30384375 bytes, exactly three times 10128125. `rf1`'s one copy is 10128131 bytes, 6 bytes more, because the two runs batched their records a little differently. The replicas of `rf3` are not merely the same size on average; they are the same bytes:

```console runnable
$ kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list rf3 | tail -1 | grep -o '"broker":[0-9]*\|"size":[0-9]*' | paste -d' ' - -
"broker":1 "size":10128125
"broker":2 "size":10128125
"broker":3 "size":10128125
```

- **`grep -o '"broker":[0-9]*\|"size":[0-9]*'`** prints, in the JSON's order, each broker's id and then the size of its replica; **`paste -d' ' - -`** joins every two lines into one.

Three brokers, one size. A follower does not rebuild batches; it fetches the leader's batches and appends them as they are, so every copy is byte for byte the leader's log. Each of those copies on brokers 2 and 3 (or whichever are followers) arrived **over the network** from the leader. In the lab that network is the loopback interface. In a cloud cluster with `broker.rack` set to three zones, each of those two copies crossed a zone boundary.

```tip Why rf3 was slower
The `rf3` run had the lower rate and the higher latency: with `acks=all` the leader answered only after both followers had fetched each batch, and the three brokers shared one machine's CPU and disk. That cost is the subject of [[performance-testing]]; here only the bytes matter.
```

## Which bytes cross a zone

Take a cluster of three brokers in three zones, a topic with replication factor 3 (one replica per zone, which is what rack-aware placement does), producers and consumers spread evenly over the zones. Follow **one gigabyte produced**:

| Traffic | Crosses a zone | Why |
| --- | --- | --- |
| Producer to leader | 2/3 GB | a producer writes to the partition's leader, which is in its own zone only a third of the time |
| Leader to followers | 2 GB | each byte is fetched by two followers, both in other zones |
| Consumer group from the leader | 2/3 GB per group | by default a consumer fetches from the leader, so the same third-in-zone rule applies |
| Consumer group with follower fetching | about 0 | each consumer fetches from the replica in its own zone (below) |

One consumer group reading from leaders makes 2/3 + 2 + 2/3, about 3.3 GB crossing zones for every gigabyte written. At the KIP's AWS price that is roughly seven cents per gigabyte produced, before storage, instances or disks. A cluster that takes 100 MB/s writes about 8.6 TB a day.

The replication line is the one that cannot be argued away: it is what replication factor 3 across zones **is**. The other two lines can be shrunk inside classic Kafka:

- **Consumers** can read from a follower in their own zone. KIP-392, in Kafka since 2.4, lets the broker tell a consumer to fetch from a "preferred read replica". It needs `broker.rack` on each broker, `client.rack` on each consumer, and `replica.selector.class=org.apache.kafka.common.replica.RackAwareReplicaSelector` on the brokers.
- **Producers** have no such option in classic Kafka: a partition has one leader, and every write goes to it. Producers can be made zone-local only by giving each zone its own partitions and leaders, which ties the application to the topology.

The lab's brokers have neither setting, which you can read from any of them:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type brokers --entity-name 1 --describe --all | grep -E '^ *(broker\.rack|replica\.selector\.class)=' | awk '{print $1}'
broker.rack=null
replica.selector.class=null
```

- **`--all`** lists every broker config, set or not, and an unset one prints as `null`; the `grep` keeps the two lines and `awk '{print $1}'` drops the `sensitive=` and `synonyms=` fields after each.
- **`broker.rack=null`**: the broker's rack (its zone), "used in rack aware replication assignment for fault tolerance" ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)). Unset, the controller places replicas without regard to zones.
- **`replica.selector.class=null`**: "This is used by the broker to find the preferred read replica. By default, we use an implementation that returns the leader." So consumers read from leaders.

## The idea behind diskless

Look at the table again from the cloud's side. AWS, Google Cloud and Azure all already run a store that keeps data in several zones, at a price per gigabyte stored and per request, with no charge for the traffic between a virtual machine and the store in the same region: object storage (S3, GCS, Azure Blob). WarpStream's page states the move plainly: its agents use "free networking between EC2 and S3" instead of replication between brokers.

So the diskless designs ask: what if the broker did not replicate at all, but wrote each batch straight to object storage, and acknowledged once the object store had it? Then:

- **Leader to followers** becomes 0 GB: the object store keeps the copies, inside its own price.
- **Producer to broker** can become about 0 GB: if any broker can accept a write for any partition, the producer writes to one in its own zone.
- **Consumers** read from a broker in their own zone, which reads from the object store or its cache.

What it costs is the subject of the next two lessons: object stores answer in tens to hundreds of milliseconds, not the fraction of a millisecond of a local disk, and they bill every request, so writes have to be batched. KIP-1150 says it up front: "Diskless Topics will incur higher produce latency."

## Stopping the cluster

```console runnable
$ klab stop
stopped
```

`klab stop` stops the three nodes, starts the default node again on localhost:9092, and prints `stopped`.

```mistakes
- **Counting only the replication traffic.** Producers writing to a leader in another zone, and consumers reading from one, cross zones too.
- **Expecting follower fetching to remove the replication bill.** It moves consumer reads into the zone; the followers still fetch every byte from the leader.
- **Setting `client.rack` without `replica.selector.class` on the brokers.** The default selector returns the leader; nothing changes.
- **Quoting a vendor's share of the bill as a measurement.** "Over 80%" and "$0.05/GB" are vendor claims; compute your own from your cloud's prices and your traffic.
- **Thinking replication factor 1 is the fix.** It removes the copies and the durability with them; diskless designs keep the durability by moving it into the object store.
```

## Practice

```quiz
id: wr-copies
question: "A topic with one partition, replication factor 3 and `acks=all` receives 10 MB. What does `kafka-log-dirs.sh` show once the followers have caught up?"
options:
  - One replica of about 10 MB, the leader's
  - Three replicas of about 3.3 MB each
  - text: Three replicas of the same size, about 10 MB each, about 30 MB in all
    correct: true
  - Three replicas of different sizes, because followers recompress
explain: Followers append the leader's batches unchanged, so every copy is the same bytes.
```

```quiz
id: wr-cross
question: "Three brokers in three zones, replication factor 3, producers and one consumer group spread over the zones, consumers reading from leaders. About how many GB cross a zone per GB produced?"
options:
  - "1"
  - "2"
  - text: "About 3.3: 2/3 from producers, 2 from replication, 2/3 from consumers"
    correct: true
  - "6"
explain: Each byte goes to two followers in other zones, and producers and consumers reach a leader outside their zone two times in three.
```

```quiz
id: wr-fff
question: What does follower fetching (KIP-392) remove from the cross-zone traffic?
options:
  - The replication traffic
  - The producer traffic
  - text: Most of the consumer traffic, when consumers set `client.rack` and the brokers use the rack-aware replica selector
    correct: true
  - All of it
explain: The followers still fetch every byte from the leader, and producers still write to the leader.
```

```quiz
id: wr-prices
question: Which cross-zone prices does KIP-1150 quote?
options:
  - text: "AWS 0.02$ per GiB, Google Cloud 0.01$ per GiB, and Azure does not charge cross-AZ traffic"
    correct: true
  - All three clouds charge 0.01$ per GiB
  - Only Azure charges
  - None; the KIP is about disks only
explain: The KIP's motivation starts from those numbers.
```

```quiz
id: wr-selector
question: "A broker shows `replica.selector.class=null`. Where do consumers fetch from?"
options:
  - The nearest replica
  - A random in-sync replica
  - text: The leader
    correct: true
  - The controller
explain: "\"By default, we use an implementation that returns the leader.\""
```

```task
id: wr-measure
title: Count the copies
goal: |
  On the three-node cluster (start it with `klab cluster` if it is not running), create the topic `copies` with 1 partition and replication factor 3, and write 5000 records of 1000 bytes to it with `kafka-producer-perf-test.sh` and `acks=all`. Then write one line to `~/lab/diskless/copies.txt`, built from `kafka-log-dirs.sh`, in the form `copies 3 replicas N bytes`, where N is the sum of the replicas' sizes. Leave the cluster running.
folder: /home/learner/lab/diskless
setup: |
  @include shared/diskless.sh
  labdir diskless
  rm -f /home/learner/lab/diskless/copies.txt
  cluster_up
  kafka-topics.sh --bootstrap-server $B3 --delete --if-exists --topic copies >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && kafka-topics.sh --bootstrap-server $B3 --list 2>/dev/null | grep -qx copies; do i=$((i + 1)); sleep 1; done
hints:
  - "`kafka-topics.sh --bootstrap-server localhost:9092 --create --topic copies --partitions 1 --replication-factor 3`"
  - "`kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list copies | tail -1 | grep -o '\"size\":[0-9]*' | cut -d: -f2 | awk '{n++; s+=$1} END {print \"copies\", n \" replicas\", s \" bytes\"}'`"
checks:
  - name: copies holds 5000 records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --topic copies 2>/dev/null
    expect: "copies:0:5000"
  - name: three replicas of the same size
    run: "kafka-log-dirs.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic-list copies 2>/dev/null | tail -1 | grep -o '\"size\":[0-9]*' | sort | uniq -c | awk '{print $1}'"
    expect: "3"
    within: 30
  - name: copies.txt has the line, and its sum matches the brokers
    run: |
      s=$(kafka-log-dirs.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --describe --topic-list copies 2>/dev/null | tail -1 | grep -o '"size":[0-9]*' | cut -d: -f2 | awk '{s+=$1} END {print s}')
      if [ "$(cat /home/learner/lab/diskless/copies.txt)" = "copies 3 replicas $s bytes" ]; then echo match; else echo differs; fi
    expect: match
solution: |
  mkdir -p ~/lab/diskless
  klab status | grep -q '^cluster node' || klab cluster
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic copies --partitions 1 --replication-factor 3
  kafka-producer-perf-test.sh --bootstrap-server localhost:9092,localhost:9192,localhost:9292 --topic copies --num-records 5000 --record-size 1000 --throughput -1 --command-property acks=all | tail -1
  w=0; until [ "$(kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list copies | tail -1 | grep -o '"size":[0-9]*' | sort -u | wc -l)" -eq 1 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  kafka-log-dirs.sh --bootstrap-server localhost:9092 --describe --topic-list copies | tail -1 | grep -o '"size":[0-9]*' | cut -d: -f2 | awk '{n++; s+=$1} END {print "copies", n " replicas", s " bytes"}' > ~/lab/diskless/copies.txt
```

```task
id: wr-bill
title: Count the gigabytes that cross a zone
goal: |
  A cluster has three brokers in three zones, a topic with replication factor 3 (one replica per zone), producers spread evenly over the zones, and one consumer group, also spread evenly. In one hour the producers write **3 GB**. Write `~/lab/diskless/bill.txt` with five lines, in this order, each `name=GB` as a whole number:

  - `producer=` the GB producers send to a leader in another zone
  - `replication=` the GB followers fetch across zones
  - `consumer=` the GB the group reads across zones, fetching from leaders
  - `total=` the sum of the three
  - `follower_fetch_total=` the total when the consumers fetch from a replica in their own zone instead
folder: /home/learner/lab/diskless
setup: |
  mkdir -p /home/learner/lab/diskless
  rm -f /home/learner/lab/diskless/bill.txt
hints:
  - "A leader is in the producer's zone one time in three."
  - "Each byte goes to two followers, both in other zones."
checks:
  - name: bill.txt has the five numbers
    run: cat /home/learner/lab/diskless/bill.txt
    expect: |
      producer=2
      replication=6
      consumer=2
      total=10
      follower_fetch_total=8
solution: |
  mkdir -p ~/lab/diskless
  printf '%s\n' producer=2 replication=6 consumer=2 total=10 follower_fetch_total=8 > ~/lab/diskless/bill.txt
```
