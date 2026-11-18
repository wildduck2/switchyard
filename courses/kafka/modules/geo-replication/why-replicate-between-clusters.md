---
id: why-replicate-between-clusters
title: Why replicate between clusters
summary: "Replication inside a cluster keeps a partition alive when a broker dies. It cannot keep you running when the whole cluster, its region or its operator fails, and it cannot put data near users on another continent. Name the reasons to copy data between clusters, define RPO and RTO, start a second cluster in the lab, and copy a topic by hand to see everything a naive copier gets wrong."
minutes: 30
objectives:
  - Name the reasons to copy data between Kafka clusters, from the geo-replication page
  - Say what intra-cluster replication cannot survive, and why a stretched cluster is rarely the answer
  - Define RPO and RTO, and say why asynchronous replication means an RPO above zero
  - Start a second cluster with `klab second` and show it is independent of the first
  - Copy a topic with kcat and name what the copy loses or changes
sources:
  - title: "Geo-replication (cross-cluster data mirroring)"
    url: https://kafka.apache.org/44/operations/geo-replication-cross-cluster-data-mirroring/
  - title: "Multiple data centers"
    url: https://kafka.apache.org/44/operations/datacenters/
  - title: "KIP-382: MirrorMaker 2.0"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-382%3A+MirrorMaker+2.0
resources:
  - title: "kcat"
    url: https://github.com/edenhill/kcat
    kind: tool
    note: The format strings (%k, %s, %o, %T) used for the hand copy.
---

## One cluster is one failure domain

[[replication-and-isr]] made each partition survive the loss of brokers: a leader, followers, an ISR, elections. All of that happens inside one cluster, and a cluster shares more than its brokers:

- **One metadata quorum.** Every broker takes its view of topics, leaders and configs from the same KRaft controllers. Lose a majority of them and the whole cluster stops changing.
- **One place.** The brokers usually sit in one data center or one cloud region, and a power, network or region outage takes all of them at once.
- **One set of operators and settings.** A topic deleted by mistake, a bad config rolled out or a broken upgrade is replicated to every replica in milliseconds. Replication copies mistakes as faithfully as data.
- **One distance to the clients.** A producer in Sydney writing to a cluster in Frankfurt pays the round trip on every request.

The Kafka docs call copying data between clusters **geo-replication**, and say plainly that it is "different from Kafka's intra-cluster replication, which replicates data within the same Kafka cluster" ([geo-replication](https://kafka.apache.org/44/operations/geo-replication-cross-cluster-data-mirroring/)).

## Why copy between clusters

The geo-replication page lists the common reasons:

| Reason | What it means |
| --- | --- |
| Geo-replication | Keep a copy in each region so consumers read nearby |
| Disaster recovery | A standby cluster to switch to when the primary is lost |
| Feeding edge clusters into a central, aggregate cluster | Shops, factories or regions each run a small cluster; one central cluster sees them all |
| Physical isolation of clusters | Production data copied into a test or analytics cluster that cannot hurt production |
| Cloud migration or hybrid cloud deployments | Move from one cluster to another, on premises to cloud or between providers, without stopping |
| Legal and compliance requirements | Keep certain data in a country, or a copy in a second jurisdiction |

Each needs two or more clusters that are fully independent: their own controllers, their own brokers, their own topics and their own consumer groups, joined only by something that reads from one and writes to the other. In Kafka that something is **MirrorMaker 2**, "a tool to replicate data between different Kafka environments in a streaming manner", the subject of the rest of this module.

## Why not one cluster across regions?

You could spread one cluster over three regions: brokers in each, the controllers split 1-1-1, rack awareness ([[reassignment-and-scaling]]) putting one replica of each partition in each region. That is a **stretched cluster**, and the multi-datacenter page advises against it over long distances: "It is generally not advisable to run a single Kafka cluster that spans multiple datacenters over a high-latency link." Its recommended approach is "to deploy a local Kafka cluster in each datacenter", with applications talking only to their local cluster and data mirrored between clusters ([datacenters](https://kafka.apache.org/44/operations/datacenters/)). The costs come from the same mechanisms you already know:

- With `acks=all`, a write waits for every in-sync replica, so every produce request pays the round trip to the farthest region in the ISR.
- The controllers need a majority. With two regions you cannot place them so that losing either region leaves a majority, so a stretched cluster really needs three.
- It is still one cluster: one metadata log, one set of configs, one deleted topic gone everywhere.

A stretched cluster gives zero data loss across regions when the regions are close, around a few milliseconds apart. Between distant regions, and for every reason in the table that is not disaster recovery, separate clusters with asynchronous replication between them are the usual answer.

## RPO and RTO

Two numbers frame every disaster-recovery plan:

- **RPO**, the recovery point objective: how much recent data you can afford to lose, measured in time. "Up to 5 seconds of orders."
- **RTO**, the recovery time objective: how long you can be down while you switch. "Back within 15 minutes."

Replication between clusters is **asynchronous**. A producer gets its acknowledgement from its own cluster, and the copy to the other cluster happens afterwards. Whatever was acknowledged but not yet copied when the primary is lost is lost with it, so the RPO is the replication lag at that moment, never zero. The RTO is how long it takes to notice, decide and move producers and consumers, which is mostly a matter of preparation: the offset translation of the fourth lesson exists to shorten it.

## Two clusters in the lab

The default node on localhost:9092 is the **primary**. `klab second` starts a second, separate cluster on the same machine:

```console runnable
$ klab second
second cluster up: localhost:9392

$ klab status
default node: localhost:9092
second cluster: localhost:9392
```

The second cluster is one combined broker and controller on port 9392, its controller on 9393, with its data under `/var/lib/klab/second`. `klab second` formats it with a fresh cluster id each time and waits until it answers.

The two do not know about each other. Each has its own cluster id, the id `kafka-storage.sh format` wrote into its data directory:

```console runnable
$ kafka-cluster.sh cluster-id --bootstrap-server localhost:9092
Cluster ID: wZqzTJE7VMObpSxohC4XlA

$ kafka-cluster.sh cluster-id --bootstrap-server localhost:9392
Cluster ID: iUZOHOsLTvWrORz4tsB0sA
```

`kafka-cluster.sh cluster-id` asks a broker for the id of the cluster it belongs to. The default node's is fixed by the course so every capture matches; the second's is random and new each time you run `klab second`, so yours differs from the one above.

Create a topic with the same name on both:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9392 --create --topic orders
Created topic orders.
```

They share a name and nothing else: two topic ids, two logs, two sets of offsets. Give the secondary's `orders` some records of its own, written by a local producer there, and the primary five keyed orders:

```console runnable
$ printf 'local-1:new\nlocal-2:new\nlocal-3:new\n' | kcat -b localhost:9392 -P -t orders -K:

$ printf 'a1:paid\na2:paid\na3:paid\na4:paid\na5:paid\n' | kcat -b localhost:9092 -P -t orders -K:

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders
orders:0:5

$ kafka-get-offsets.sh --bootstrap-server localhost:9392 --topic orders
orders:0:3
```

`kcat -P` produces one record per input line; `-K:` splits each line at the first `:` into the key and the value. `kafka-get-offsets.sh` prints `topic:partition:offset` with the latest offset, the log end, so the primary's partition 0 holds offsets 0 to 4 and the secondary's 0 to 2.

## Copying by hand

The simplest copier is a consumer on one cluster piped into a producer on the other:

```console runnable
$ kcat -b localhost:9092 -C -t orders -e -q -f '%k:%s\n' | kcat -b localhost:9392 -P -t orders -K:

$ kcat -b localhost:9392 -C -t orders -e -q -f '%o %k:%s\n'
0 local-1:new
1 local-2:new
2 local-3:new
3 a1:paid
4 a2:paid
5 a3:paid
6 a4:paid
7 a5:paid
```

- **`-C`** consumes; **`-e`** exits at the end of the partition instead of waiting; **`-q`** drops kcat's own messages such as "Reached end of topic".
- **`-f '%k:%s\n'`** prints each record as its key, a colon and its value, the shape the producer's `-K:` reads back. In the second command, `%o` adds the offset.

The five orders arrived, with their keys. Now look at what the copy got wrong.

**The offsets are different.** Order `a1` is offset 0 on the primary and offset 3 on the secondary, because the secondary's topic already had records. A consumer group that had committed offset 2 on the primary, meaning "next read `a3`", would read `local-3` if it used the same number on the secondary. Offsets are positions in one log, and the same record has a different position in each copy. Moving a consumer between clusters needs a map from one cluster's offsets to the other's: **offset translation**.

**The timestamps are new.** Compare them:

```console runnable
$ kcat -b localhost:9092 -C -t orders -e -q -o 0 -c 1 -f '%T %k\n'
%4|1794705989.254|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
1794705985408 a1

$ kcat -b localhost:9392 -C -t orders -e -q -o 3 -c 1 -f '%T %k\n'
%4|1794705989.323|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
1794705988646 a1
```

The first line of each is not a record: it is librdkafka's `CONFWARN` warning on standard error, which [[first-steps]] explained. kcat turns on `api.version.request` when the format asks for `%T`, which is why the warning shows here and not in the reads above; `2>/dev/null` hides it.

`-o 0` starts at offset 0, `-c 1` stops after one record, and `%T` prints the record's timestamp in milliseconds. Here the two differ by about three seconds, the time between producing `a1` on the primary and copying it; yours differ by however long you took. The copy carries the time it was copied, not the time the order was placed, so anything that reads time from records (retention by time, `--to-datetime` resets, windows in a stream processor) sees the copy as newer than it is.

And the rest of the list, which this small copy did not even try:

- **Partitions.** A topic with more partitions would land wherever the target's partitioner puts each key, and if the two topics have different partition counts, records that were in partition 2 are in partition 0. Ordering per partition survives only if partition i always goes to partition i.
- **Configs and new topics.** The target topic had to exist, with whatever settings it was created with. A new topic on the primary, a changed `retention.ms` or an added partition are not followed.
- **Restarts.** This copier remembered nothing. Run it again and every record is copied twice. A real copier must store where it got to, and even then a crash between producing and storing duplicates a few.
- **Consumer groups.** No group's position was copied.
- **Loops.** Copy `orders` both ways and every record goes back and forth for ever.

These are the problems MirrorMaker 2 was written to solve. Its design document lists the faults of the original MirrorMaker in the same terms: topics "created with default configuration", "ACL and configuration changes are not synced", "Semantic partitioning may be lost", "no mechanism to migrate producers or consumers between mirrored clusters", and "Clusters can't be made mirrors of each other, i.e. no support for active/active pairs" ([KIP-382](https://cwiki.apache.org/confluence/display/KAFKA/KIP-382%3A+MirrorMaker+2.0)).

```mistakes
- **Treating intra-cluster replication as disaster recovery.** RF 3 survives brokers, not a region, a lost controller majority or a deleted topic.
- **Reusing a committed offset on another cluster.** The same record has a different offset in each copy; offsets must be translated.
- **Expecting zero data loss from asynchronous replication.** The RPO is the replication lag at the moment of the failure.
- **Stretching one cluster over two distant regions.** Every `acks=all` write pays the round trip, and two regions cannot hold a controller majority through the loss of either.
- **Copying with a plain consumer and producer.** Timestamps, partitions, configs, positions and loop protection are all lost.
```

## Practice

```quiz
id: wr-intra
question: A cluster has RF 3 on every topic, with its brokers in one region. Which event does its replication not protect against?
options:
  - One broker's disk failing
  - A broker restarting for an upgrade
  - text: An operator deleting a topic by mistake
    correct: true
  - A follower falling out of the ISR
explain: The deletion is applied to every replica. Only a separate cluster, with its own copy, keeps the data.
```

```quiz
id: wr-rpo
question: Replication between two clusters runs about 2 seconds behind when the primary region is lost. What is the RPO in practice?
options:
  - Zero, because the producer used acks=all
  - text: About 2 seconds of acknowledged writes may be lost
    correct: true
  - The time it takes to move the consumers
  - Whatever retention.ms is on the target
explain: acks=all is acknowledged by the primary's own ISR. What had not yet been copied is lost with the primary.
```

```quiz
id: wr-rto
question: What does the RTO measure?
options:
  - How much data can be lost
  - text: How long the system may be down while it switches to the other cluster
    correct: true
  - The replication lag
  - The time between two checkpoints
explain: RPO is data lost, RTO is time down.
```

```quiz
id: wr-offsets
question: A group committed offset 2 on the primary's orders. The secondary's orders had 3 local records before the primary's were copied. What does offset 2 point to on the secondary?
options:
  - The same record, a3
  - text: A different record, local-3, so the number cannot be reused
    correct: true
  - Nothing; offset 2 does not exist
  - The record a1
explain: Offsets are positions in one log. Moving a group between clusters needs offset translation.
```

```quiz
id: wr-stretch
question: Why does a stretched cluster need three regions rather than two?
options:
  - Kafka needs three brokers per region
  - text: The KRaft controllers need a majority, and with two regions one of them holds the majority, so losing that region leaves the cluster without one
    correct: true
  - Replication factor must equal the number of regions
  - Rack awareness only works with three racks
explain: With controllers split 1-1-1 over three regions, losing any one leaves two of three.
```

```task
id: wr-copy
title: Copy a topic by hand
goal: |
  The primary (localhost:9092) has the topic `events` with six keyed records. Start the second cluster if it is not running, create `events` on it, and copy all six records into it with their keys and values. Then write the offset that the record with key `e4` has on the secondary to `/home/learner/lab/copy/e4.txt`.
setup: |
  @include shared/mm2.sh
  labdir copy
  rm -f /home/learner/lab/copy/e4.txt
  klab status | grep -q '^second cluster' || klab second >/dev/null
  kafka-topics.sh --bootstrap-server $S --delete --if-exists --topic events >/dev/null 2>&1 || true
  i=0
  while [ "$i" -lt 30 ] && kafka-topics.sh --bootstrap-server $S --list 2>/dev/null | grep -qx events; do i=$((i + 1)); sleep 1; done
  ptopic events
  printf 'e1:open\ne2:open\ne3:close\ne4:open\ne5:close\ne6:open\n' | kcat -b $P -P -t events -K:
hints:
  - "`kafka-topics.sh --bootstrap-server localhost:9392 --create --topic events`"
  - "`kcat -b localhost:9092 -C -t events -e -q -f '%k:%s\\n'` piped into `kcat -b localhost:9392 -P -t events -K:`"
  - "`-f '%o %k\\n'` prints each record's offset and key."
checks:
  - name: the secondary's events holds the six records, keys and values in order
    run: kcat -b localhost:9392 -C -t events -e -q -f '%k:%s\n' 2>/dev/null
    expect: |
      e1:open
      e2:open
      e3:close
      e4:open
      e5:close
      e6:open
  - name: e4.txt holds e4's offset on the secondary
    run: cat /home/learner/lab/copy/e4.txt
    expect: "3"
solution: |
  klab status | grep -q '^second cluster' || klab second
  kafka-topics.sh --bootstrap-server localhost:9392 --create --topic events
  kcat -b localhost:9092 -C -t events -e -q -f '%k:%s\n' | kcat -b localhost:9392 -P -t events -K:
  kcat -b localhost:9392 -C -t events -e -q -f '%o %k\n' | awk '$2 == "e4" {print $1}' > ~/lab/copy/e4.txt
```

## Back to one node

`klab stop` stops the second cluster and deletes its data:

```console runnable
$ klab stop
stopped
```

The next lesson puts MirrorMaker 2 between the two clusters and sees how it answers each problem on the list.
