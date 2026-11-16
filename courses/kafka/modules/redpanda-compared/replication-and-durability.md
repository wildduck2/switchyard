---
id: replication-and-durability
title: Raft, acks and fsync
summary: "Kafka replicates a partition to an in-sync replica set and acknowledges acks=all when every member of it has the record; Redpanda runs a Raft group per partition and acknowledges when a majority has it. See what min.insync.replicas does on one node of each (Kafka keeps it and caps it at the replication factor, Redpanda accepts it and drops it) and where the two really differ, read a partition's Raft group from the admin API, then follow each system's fsync story: Kafka's page cache and recovery, Redpanda's fsync on a majority, its write caching, and what this lab's development mode switches off. Finish with Redpanda's Tiered Storage and Cloud Topics, explained."
minutes: 35
objectives:
  - Compare Kafka's ISR replication with Redpanda's Raft groups (who may lead, what acks=all waits for, how many copies survive how many failures)
  - Read a partition's Raft group, leader and term from rpk and the admin API
  - Show what min.insync.replicas does on one broker of each (capped at the replication factor on Kafka, accepted and dropped on Redpanda), say where Kafka refuses a write that Redpanda takes, and name the other topic configs Redpanda accepts and ignores
  - Explain fsync on both systems, Redpanda's write caching and flush settings, and what --unsafe-bypass-fsync and development mode change, and name the production steps (rpk redpanda mode production, rpk redpanda tune, rpk iotune)
  - Describe Redpanda's Tiered Storage and Cloud Topics, their licence, and how they compare with Kafka's tiered storage
sources:
  - title: "Redpanda: architecture (vendor documentation)"
    url: https://docs.redpanda.com/current/get-started/architecture/
  - title: "Redpanda: manage topics, write caching (vendor documentation)"
    url: https://docs.redpanda.com/current/develop/manage-topics/config-topics/
  - title: "Redpanda: Kafka compatibility, topic configurations with no effect (vendor documentation)"
    url: https://docs.redpanda.com/current/develop/kafka-clients/
  - title: "Redpanda: deploy for production (vendor documentation)"
    url: https://docs.redpanda.com/current/deploy/redpanda/manual/production/production-deployment/
  - title: "Redpanda: rpk redpanda tune list (vendor documentation)"
    url: https://docs.redpanda.com/current/reference/rpk/rpk-redpanda/rpk-redpanda-tune-list/
  - title: "Redpanda: Tiered Storage (vendor documentation)"
    url: https://docs.redpanda.com/current/manage/tiered-storage/
  - title: "Redpanda: Cloud Topics (vendor documentation)"
    url: https://docs.redpanda.com/current/develop/manage-topics/cloud-topics/
  - title: "Jepsen: Redpanda 21.10.1"
    url: https://jepsen.io/analyses/redpanda-21.10.1
  - title: "Kafka 4.4 design: replication"
    url: https://kafka.apache.org/44/design/design/
resources:
  - title: "In Search of an Understandable Consensus Algorithm (the Raft paper)"
    url: https://raft.github.io/raft.pdf
    kind: spec
    note: Leader election by terms and votes, and log replication by majority, in eighteen readable pages.
  - title: "Jack Vanlightly: Kafka vs Redpanda performance, part on fsyncs"
    url: https://jack-vanlightly.com/blog/2023/5/15/kafka-vs-redpanda-performance-do-the-claims-add-up
    kind: article
    note: A Confluent employee's argument that Kafka's replication protocol makes per-write fsync unnecessary; read with the Redpanda side.
---

## Two ways to keep copies

[[replication-and-isr]] built Kafka's replication: a leader per partition, followers that fetch from it, and an **in-sync replica set** (ISR) of followers that are caught up. Redpanda keeps the same shape (leader, followers, replication factor) and changes the rule behind it to **Raft**: "Every topic partition forms a Raft group consisting of a single elected leader and zero or more followers."

| | Kafka (ISR) | Redpanda (Raft per partition) |
| --- | --- | --- |
| Who replicates | followers fetch from the leader | the leader sends entries to followers |
| `acks=all` waits for | every replica in the ISR | a majority of the replicas: "a majority of its replicas must have written that event to their copy of the log" |
| The floor | `min.insync.replicas`, capped at the replication factor: below it, writes with acks=all are refused | the majority is the floor; `min.insync.replicas` is accepted and has no effect |
| Copies to survive f failures | f+1 replicas, with `min.insync.replicas` set to keep a second copy | 2f+1 replicas ("A Raft group can tolerate ƒ failures given 2ƒ+1 nodes") |
| A new leader comes from | the ISR (or ELR), chosen by the KRaft controller | a vote among the replicas; only one with the newest log can win |
| Losing every up-to-date copy | wait, or `unclean.leader.election.enable` | wait; `unclean.leader.election.enable` has no effect, and recovery is a manual, unsafe tool ([[a-three-node-cluster]]) |
| Who tracks it | the controller, in the metadata log | each partition's Raft group; the controller Raft group holds the assignments |

Two consequences follow. With replication factor 3, both survive one broker down while still accepting `acks=all` writes (Kafka with `min.insync.replicas=2`, Redpanda by majority). With two brokers down, Kafka with `min.insync.replicas=1` would keep accepting writes on the last copy, and Redpanda would stop: one of three is not a majority. Raft takes the "stop rather than risk it" side by construction. And a Raft replication factor should be odd: four replicas tolerate one failure, like three.

## A Raft group on one node

The lab has one Redpanda broker, so every Raft group here has one member, which is a majority of itself. You can still see the groups. Create a topic and look at it from rpk and from the admin API:

```console runnable
$ rpk topic create journal -p 2
TOPIC    STATUS
journal  OK

$ rpk topic describe journal -p
PARTITION  LEADER  EPOCH  REPLICAS  LOG-START-OFFSET  HIGH-WATERMARK
0          0       1      [0]       0                 0
1          0       1      [0]       0                 0

$ curl -s localhost:19644/v1/partitions/kafka/journal/0 | python3 -m json.tool
{
    "ns": "kafka",
    "topic": "journal",
    "partition_id": 0,
    "status": "done",
    "leader_id": 0,
    "raft_group_id": 1,
    "replicas": [
        {
            "node_id": 0,
            "core": 0
        }
    ],
    "disabled": false
}
```

- **`/v1/partitions/kafka/journal/0`**: the admin API's view of one partition. **`ns: kafka`** is the namespace of user topics; Redpanda's own partitions live in other namespaces, such as `redpanda` for the controller.
- **`status: done`**: no move or reconfiguration of the partition is in progress.
- **`leader_id: 0`**: broker 0 leads it, as rpk's `LEADER` column said.
- **`raft_group_id`**: the Raft group behind this partition. Group 0 is the controller; every partition, internal topics included, gets the next number. Here it is 1: on a node that has just been reset no other partition exists yet, so `journal`'s partition 0 got the first number after the controller's.
- **`replicas`**: each with its **`node_id`** and the **`core`** (shard) that owns it. On a multi-core broker the partitions are spread over shards, and a request for this partition is handled on core 0.
- **`disabled: false`**: an operator can disable a partition through the admin API, which takes it offline without deleting it; this one is not.
- **`EPOCH 1`** in rpk's table is the Raft term: one election so far.

Kafka has no per-partition consensus group to show; its equivalent facts are in the metadata log, as `kafka-topics.sh --describe` prints them (leader, ISR, ELR).

## min.insync.replicas: kept by one, dropped by the other

Kafka's floor for `acks=all` is `min.insync.replicas`, and [[delivery-guarantees]] found its catch: the broker holds a partition to the smaller of that setting and the replication factor. Give a one-replica topic a minimum of two on each broker and see what each does with it:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic strict --partitions 1 --config min.insync.replicas=2
Created topic strict.

$ echo one | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic strict --command-property acks=all --command-property retries=0 2>&1 | grep -o 'NotEnoughReplicasException: [^.]*'

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic strict
strict:0:1
```

- **`--command-property acks=all`**: the default in Kafka 4 anyway, written out.
- **`--command-property retries=0`**: `NOT_ENOUGH_REPLICAS` is a retriable error, so a default producer would retry it for `delivery.timeout.ms`, two minutes, before giving up. With no retries a refusal would show at once. Setting `retries=0` also switches idempotence off, as [[delivery-guarantees]] explained: fine for a demonstration, not for a real producer.
- **The `grep` prints nothing**: no `NotEnoughReplicasException`. **`strict:0:1`**: the record `one` was written. The topic has one replica, so the minimum the leader applies is one, and the leader alone meets it.

Kafka still keeps the setting: `kafka-configs.sh --describe` shows `min.insync.replicas=2` on the topic, and it takes full effect once the topic has replicas to meet it. [[delivery-guarantees]] showed it refusing a write on three nodes, with replication factor 3 and the ISR below the minimum.

The same on Redpanda:

```console runnable
$ rpk topic create strict -c min.insync.replicas=2
TOPIC   STATUS
strict  OK

$ echo one | rpk topic produce strict --acks -1
Produced to partition 0 at offset 0 with timestamp 1794776739053.

$ rpk topic describe strict -c | awk '$1 == "min.insync.replicas"'
```

Accepted, and not even kept. `rpk topic create` says `OK`, the write with `acks=-1` (all) succeeded on one replica, and the last command prints nothing: the topic's configs have no `min.insync.replicas` line at all. Redpanda's compatibility page lists the topic configs it "accepts ... so that Kafka tools and clients work unchanged, but they have no effect": `min.insync.replicas`, `unclean.leader.election.enable`, `message.downconversion.enable`, `message.format.version`, `message.timestamp.difference.max.ms`, `segment.index.bytes`, `segment.jitter.ms`, `index.interval.bytes`, `flush.messages`, `file.delete.delay.ms`, `preallocate`, and the two replication throttle lists. It also says "Setting one when you create or alter a topic succeeds without changing the topic." A migration that carries Kafka topic configs across gets no error for them, and the topics come out without them.

So on one node both brokers took the write, for different reasons: Kafka kept the minimum and capped it at the replication factor, Redpanda dropped it. Where they part is a minimum above the majority. With replication factor 3 and `min.insync.replicas=3`, one broker down leaves Kafka's ISR at two, below the minimum, and Kafka refuses `acks=all` writes until the broker is back. Redpanda's floor is the majority whatever the setting says, so with two of three replicas up it keeps accepting them.

The point is not that Redpanda is less safe. With three replicas, its majority is two, which is what `min.insync.replicas=2` gives Kafka. It is that the knob means nothing there, so a check that reads `min.insync.replicas` to prove a topic's durability finds nothing to read on Redpanda: read the replication factor instead. On Kafka, read both, and remember that the broker uses the smaller.

## fsync: where the two disagree

Getting a record into a replica's log and getting it onto that replica's disk are two steps. A write goes into the operating system's page cache first; `fsync` forces it to the device. The systems differ on when they call it.

**Kafka does not fsync per write by default.** A broker appends to its log in the page cache and acknowledges `acks=all` when the ISR has the record, in memory on each. `flush.messages` and `flush.ms` exist (per topic, `log.flush.interval.*` per broker) and default to never; the operating system writes back on its own schedule. Kafka's durability argument is replication: a record acknowledged by several brokers survives any one of them crashing, and a broker that restarts after a crash truncates its log back to what the leader and its own checkpoint agree on, then catches up from the leader. Jepsen's Redpanda report says it plainly: "Kafka's default configuration may acknowledge writes before `fsync`". What it does not survive is every replica losing power before writing back, for example a whole rack or zone at once.

**Redpanda fsyncs on a majority before it acknowledges**, unless told otherwise: without write caching, "Redpanda fsyncs each `acks=all` batch to disk on a majority of replicas before it acknowledges the write." This is the vendor's "zero data loss by default" claim, which Jepsen also quotes. It costs an fsync per batch on each replica (Vanlightly measured Redpanda's fsync rate at about 200,000 a second in a high-partition test), which is why Redpanda wants NVMe drives and is tuned for them.

**Write caching** is Redpanda's way to choose Kafka's trade: "Write caching is a relaxed mode of acks=all that provides better performance at the expense of durability." With it on, a majority has the batch in memory when the producer is acknowledged, and "Redpanda fsyncs to disk according to `flush.ms` and `flush.bytes`, whichever is reached first" (100 ms and 256 KiB unless changed). The docs: "Only enable write caching on workloads that can tolerate some data loss", and "data written in the context of a transaction and consumer offset commits is always written to disk and fsynced before being acknowledged to the client." It is set per cluster with `write_caching_default` and per topic with `write.caching`. On this node:

```console runnable
$ rpk cluster config get write_caching_default
"false"

$ rpk topic alter-config journal --set write.caching=false
TOPIC    STATUS
journal  OK

$ rpk topic describe journal -c | grep -E '^(write.caching|flush.ms|flush.bytes) '
flush.bytes                           262144         DEFAULT_CONFIG
flush.ms                              100            DEFAULT_CONFIG
write.caching                         false          DYNAMIC_TOPIC_CONFIG
```

- **`write_caching_default "false"`**: write caching is off for the cluster, so every topic fsyncs on a majority before each ack unless it opts in (the next section shows why, in this lab, even that fsync does nothing). rpk prints the value in quotes because the property is a string, unlike the boolean `auto_create_topics_enabled` of the rpk lesson. The docs say "For clusters in development mode, write caching is enabled by default", and off in production mode; this node runs with `developer_mode: true` in its `redpanda.yaml` and still reads `"false"`. Read the property rather than infer it from the mode.
- **`write.caching=false`**: the topic's own setting, `DYNAMIC_TOPIC_CONFIG`. It matches the cluster default here, so it changes nothing today; set on the topic, it keeps `journal` at fsync before each ack even if someone turns the cluster default on.
- **`flush.ms`**, **`flush.bytes`**: when a write-caching topic fsyncs, inherited from the cluster (`DEFAULT_CONFIG`): 100 ms and 262144 bytes, 256 KiB.

## And this lab fsyncs nothing

Look at the flags again:

```console runnable
$ ps -o args= -C redpanda | tr ' ' '\n' | grep -E '^--(smp|memory|overprovisioned|unsafe)'
--smp
--memory
--overprovisioned
--unsafe-bypass-fsync=true
```

`tr ' ' '\n'` puts each word on its own line, and `grep` keeps the flags. `--smp` and `--memory` come without their values because those are separate words (`--smp 1`, `--memory 512M`); `--unsafe-bypass-fsync=true` is one word, so it shows whole. **`--unsafe-bypass-fsync=true`** turns every fsync into a no-op. So in this lab, even `journal` with `write.caching=false` and even transactions and offset commits are acknowledged from the page cache. Redpanda's durability claims do not hold here, and nothing in this module tests them. The lab does it to keep a disk shared by many sandboxes quiet. A durability test, on either broker, needs real disks, real fsync and real crashes ([[testing-kafka-apps]]).

A production Redpanda goes the other way, in three steps the docs give:

- **`sudo rpk redpanda mode production`**: turns development mode off. In development mode Redpanda "turns off hardware optimization"; production mode restores the start-up checks and drops `overprovisioned`, so Seastar pins its threads to their cores.
- **`sudo rpk redpanda tune all`**: the autotuner "optimizes the Linux kernel to give you the best performance": interrupt affinity for disks and network cards, the disk scheduler, transparent huge pages, swappiness, the clock source, AIO limits and more. "Changes to the Linux kernel are not persisted", so production enables the `redpanda-tuner` service that runs it at boot.
- **`sudo rpk iotune`**: about ten minutes of disk benchmarks whose results go to `io-config.yaml`, which Seastar's I/O scheduler reads at start.

Do not run them here: they change the kernel of the machine the sandbox shares. `rpk redpanda tune list` only reads, and shows which tuners exist and whether this machine supports them:

```console runnable
$ rpk redpanda tune list
TUNER                  ENABLED  SUPPORTED  UNSUPPORTED-REASON
aio_events             false    true       
ballast_file           false    true       
clocksource            false    true       
coredump               false    true       
cpu                    false    true       
disk_irq               false    true       
disk_nomerges          false    false      readlink /sys/dev/block/0:73: no such file or directory
disk_scheduler         false    false      readlink /sys/dev/block/0:73: no such file or directory
disk_write_cache       false    false      readlink /sys/dev/block/0:73: no such file or directory
fstrim                 false    false      dial unix /var/run/dbus/system_bus_socket: connect: no such file or directory
net                    false    true       
swappiness             false    true       
transparent_hugepages  false    true       
```

It needs no root, since it only reads.

- **`ENABLED`**: whether the `rpk` section of `redpanda.yaml` turns the tuner on for `rpk redpanda tune all`. This file turns none on.
- **`SUPPORTED`**: whether the tuner could run on this machine. Most could.
- **`UNSUPPORTED-REASON`**: why not, which here is a list of why a sandbox is not a production machine. The three disk tuners look up the block device under the data directory, and there is none: device `0:73` is a virtual file system, as a container's root is, with no disk in `/sys/dev/block` to tune. `fstrim` asks systemd, over the system D-Bus socket, to schedule a timer, and the sandbox has no such socket.

Kafka has no tuner of its own; its production guide ([[configuration-and-tuning]]) leaves file systems, swappiness and file limits to the operator.

## Tiered Storage and Cloud Topics

Both products can put older log segments in object storage ([[retention-and-tiered-storage]]):

- **Kafka's tiered storage** (KIP-405) is part of Apache Kafka; it needs a `RemoteStorageManager` plugin for the object store (Kafka ships none for S3; Aiven's is a common one).
- **Redpanda's Tiered Storage** is built in and "lowers storage costs by offloading log segments to object storage" (S3, Google Cloud Storage, Azure Blob Storage and ADLS). The cluster turns it on with `cloud_storage_enabled`; a topic with `redpanda.storage.mode=tiered` (or the older `redpanda.remote.write` and `redpanda.remote.read`) offloads, and `retention.local.target.ms` and `.bytes` say how much stays on local disk, the role of Kafka's `local.retention.*`. Version 1 compacts only local data; a v2 that compacts in object storage is "a beta feature" in 26.2. "This feature requires an enterprise license."
- **Redpanda's Cloud Topics** go further: "diskless" topics that "store data directly to object storage", where "Local storage is used only as a write buffer" and "data from the client is not acknowledged until it is uploaded to object storage". The price is latency: "500 ms to as high as a few seconds", about one to two seconds on public cloud stores. They are "optimized for latency-tolerant, high-throughput workloads" (observability, analytics, ML feeds), are chosen at creation with `redpanda.storage.mode=cloud`, cannot be converted back to a standard topic, and also need an enterprise licence. Kafka's own diskless proposal, KIP-1150, is accepted and not released; [[diskless-kafka]] compares the designs.

This lab has no object store, and the features are enterprise ones, so it only reads the switch:

```console runnable
$ rpk cluster config get cloud_storage_enabled
false
```

## Clean up

```console runnable
$ rpk topic delete journal strict
TOPIC    STATUS
journal  OK
strict   OK

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic strict
```

```mistakes
- **Proving durability with min.insync.replicas on Redpanda.** It is accepted and dropped, so a describe does not even show it; Raft's majority of the replication factor is the floor.
- **Reading Kafka's min.insync.replicas without the replication factor.** The broker uses the smaller of the two; a minimum of 2 on one replica refuses nothing.
- **Using an even replication factor with Raft.** Four replicas tolerate one failure, as three do; use odd numbers.
- **Trusting "fsync before ack" on a dev-mode or write-caching cluster.** Write caching acknowledges from memory, the docs say development mode turns it on (read write_caching_default to know), and --unsafe-bypass-fsync removes fsync entirely.
- **Running rpk redpanda tune on a shared machine.** It changes kernel settings for everything on it; production nodes run it, at boot, on hardware they own.
- **Expecting Tiered Storage or Cloud Topics on the Community Edition.** Both need an enterprise licence; Kafka's tiered storage needs a plugin instead.
```

## Practice

```quiz
id: rd-acks
question: On a Redpanda topic with replication factor 3, when is an acks=all write acknowledged (write caching off, production mode)?
options:
  - When the leader has it in memory
  - When all three replicas have fsynced it
  - text: When a majority, two of the three, have written and fsynced it
    correct: true
  - When min.insync.replicas replicas have it
explain: Raft commits on a majority; min.insync.replicas has no effect on Redpanda.
```

```quiz
id: rd-minisr
question: A Kafka topic and a Redpanda topic, each with replication factor 3, both set min.insync.replicas=3. One broker of each cluster is down. What happens to an acks=all write?
options:
  - Both refuse it
  - Both accept it
  - text: Kafka refuses it with NOT_ENOUGH_REPLICAS, since its ISR of two is below the minimum; Redpanda accepts it, since two of three is a majority and the setting has no effect there
    correct: true
  - Redpanda refuses it; Kafka accepts it
explain: With one replica each, both would accept it, Kafka because it caps the minimum at the replication factor. Redpanda accepts the config so Kafka tools work, and drops it.
```

```quiz
id: rd-kafka-fsync
question: How does Apache Kafka, by default, protect an acknowledged acks=all write against a broker crash?
options:
  - It fsyncs every batch before acknowledging
  - text: By replication; the ISR has the record, a crashed broker truncates and catches up from the leader, and fsync is left to the operating system
    correct: true
  - It writes to ZooKeeper
  - It cannot; acks=all is not durable
explain: flush.messages and flush.ms default to never; a correlated loss of power on every replica is the case this does not cover.
```

```quiz
id: rd-writecache
question: What does Redpanda's write caching change?
options:
  - It caches reads for consumers
  - text: acks=all is acknowledged when a majority holds the batch in memory, and fsync follows flush.ms or flush.bytes
    correct: true
  - It turns replication off
  - It applies to transactions and offset commits too
explain: Transactions and offset commits are still fsynced before the ack. write_caching_default sets it for the cluster; on this lab's node it reads "false".
```

```quiz
id: rd-cloud
question: What do Redpanda Cloud Topics trade for lower storage cost?
options:
  - Durability; data is kept only in memory
  - text: Latency; a write is acknowledged only once it is in object storage, typically one to two seconds end to end on public clouds
    correct: true
  - Ordering within a partition
  - The Kafka API
explain: They suit latency-tolerant, high-throughput data and need an enterprise licence.
```

```task
id: rd-floors
title: One minimum, kept by one broker and dropped by the other
goal: |
  On both brokers, create the topic `strict` with 1 partition and `min.insync.replicas=2`. Then:

  1. On Kafka, write the record `accepted` to it with `acks=all` and no retries. The topic has one replica, so the broker's minimum is one and the write goes through.
  2. On Redpanda, write the record `accepted` to it with `acks=-1`.
  3. On Redpanda, create the topic `journal` with write caching turned off for that topic.
setup: |
  @include shared/rp.sh
  stop_clients
  rp_ready
  rpk topic delete strict journal >/dev/null 2>&1 || true
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic strict >/dev/null 2>&1 || true
hints:
  - "`kafka-topics.sh ... --create --topic strict --partitions 1 --config min.insync.replicas=2`, and `rpk topic create strict -c min.insync.replicas=2`."
  - "`echo accepted | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic strict --command-property acks=all --command-property retries=0`, then `echo accepted | rpk topic produce strict --acks -1`."
  - "`rpk topic create journal -c write.caching=false`"
checks:
  - name: Kafka's strict keeps min.insync.replicas=2 and holds the record
    run: |
      kafka-configs.sh --bootstrap-server localhost:9092 --describe --entity-type topics --entity-name strict 2>/dev/null | grep -o 'min.insync.replicas=2' | head -1
      kcat -b localhost:9092 -C -t strict -e -q -f '%s\n' 2>/dev/null
    expect: |
      min.insync.replicas=2
      accepted
  - name: Redpanda's strict holds the record
    run: rpk topic consume strict -o :end -f '%v\n' 2>/dev/null
    expect: accepted
  - name: journal has write caching off
    run: rpk topic describe journal -c 2>/dev/null | awk '$1 == "write.caching" {print $2, $3}'
    expect: false DYNAMIC_TOPIC_CONFIG
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic strict --partitions 1 --config min.insync.replicas=2
  echo accepted | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic strict --command-property acks=all --command-property retries=0
  rpk topic create strict -c min.insync.replicas=2
  echo accepted | rpk topic produce strict --acks -1
  rpk topic create journal -c write.caching=false
```
