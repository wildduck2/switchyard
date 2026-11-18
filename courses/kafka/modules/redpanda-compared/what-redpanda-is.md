---
id: what-redpanda-is
title: What Redpanda is
summary: "Redpanda is a second implementation of the Kafka protocol: one C++ binary built on Seastar's thread-per-core framework, with no JVM, no ZooKeeper and no KRaft, and a Raft group for every partition plus one for the cluster's metadata. This lesson meets the Redpanda 26.2.7 node running beside Kafka, reads its config file and its rpk section, asks it who it is with rpk, reads its licences, and measures what it and the Kafka node take in memory and threads."
minutes: 35
objectives:
  - Describe Redpanda's design (one C++ binary, Seastar's thread-per-core model, Raft per partition, a controller Raft group) against Kafka's JVM brokers, KRaft quorum and ISR
  - Find the lab's Redpanda ports, config file and process, and say what each start flag does
  - Use rpk version, rpk cluster info, rpk cluster health and rpk cluster license info, and read every line they print
  - Tell the Redpanda Business Source License from the Redpanda Community License and say which features need an enterprise key
  - Measure the memory and threads of the Kafka and Redpanda processes with ps, and say what the numbers do and do not mean
sources:
  - title: "Redpanda: architecture (vendor documentation)"
    url: https://docs.redpanda.com/current/get-started/architecture/
  - title: "Redpanda: licensing overview (vendor documentation)"
    url: https://docs.redpanda.com/current/get-started/licensing/overview/
  - title: "Redpanda: rpk cluster info (vendor documentation)"
    url: https://docs.redpanda.com/current/reference/rpk/rpk-cluster/rpk-cluster-info/
  - title: "Redpanda: rpk cluster health (vendor documentation)"
    url: https://docs.redpanda.com/current/reference/rpk/rpk-cluster/rpk-cluster-health/
  - title: "Redpanda: rpk redpanda start (vendor documentation)"
    url: https://docs.redpanda.com/current/reference/rpk/rpk-redpanda/rpk-redpanda-start/
  - title: "Redpanda: hardware and software requirements (vendor documentation)"
    url: https://docs.redpanda.com/current/deploy/redpanda/manual/production/requirements/
  - title: "Redpanda: Kafka compatibility (vendor documentation)"
    url: https://docs.redpanda.com/current/develop/kafka-clients/
  - title: "Kafka 4.4: KRaft operations"
    url: https://kafka.apache.org/44/operations/kraft/
resources:
  - title: "Seastar"
    url: https://seastar.io/
    kind: reference
    note: The open-source C++ framework Redpanda is built on; its shared-nothing, one-thread-per-core model is the reason Redpanda takes its CPU and memory up front.
  - title: "Redpanda source on GitHub"
    url: https://github.com/redpanda-data/redpanda
    kind: tool
    note: The code is public under the BSL; the licence file in the repository says what you may and may not do with it.
  - title: "ps(1)"
    url: https://man7.org/linux/man-pages/man1/ps.1.html
    kind: reference
    note: What rss, nlwp and the other columns this lesson reads mean exactly.
---

## The Kafka protocol without Kafka

Every module so far ran Apache Kafka. A Kafka client, though, does not care what is on the other end of its TCP connection, only that it answers the Kafka protocol: ApiVersions, Metadata, Produce, Fetch, the group and transaction requests. Several products answer it without being Apache Kafka. [[what-event-streaming-is]] named them; Redpanda is the one this module runs, because it fits on the lab's node beside Kafka.

What its documentation (a vendor source, like every Redpanda page in this module) says it is:

- **One binary, in C++, with no JVM.** Redpanda is a single executable. There is no Java runtime to size, no garbage collector to tune and no separate controller process.
- **Thread per core.** "Redpanda implements a thread-per-core programming model through its use of the Seastar library." Seastar pins one thread to each core it is given and splits memory between them; the threads, called **shards**, share nothing and talk by passing messages, so there are no locks between cores. The architecture page lists "Upfront memory allocation, partitioned and pinned to CPU cores". Each partition replica lives on one shard.
- **No ZooKeeper, no KRaft.** Redpanda never used either. Its metadata (topics, configs, users, ACLs) lives in a **controller partition**, and "The controller partition is replicated by a Raft group that includes all cluster brokers." That is the job KRaft's `__cluster_metadata` log does in Kafka 4 ([[kraft-and-the-controller]]).
- **Raft for every partition.** "Every topic partition forms a Raft group consisting of a single elected leader and zero or more followers." Kafka replicates partitions with its own leader-follower protocol and an in-sync replica set ([[replication-and-isr]]); Redpanda runs a Raft consensus group per partition, so "A Raft group can tolerate ƒ failures given 2ƒ+1 nodes." The fourth lesson of this module sets the two side by side.
- **The Kafka API, with listed exceptions.** Redpanda "validates the Apache Kafka Java client and a set of widely used non-Java clients" and lists what it does not do. The third lesson runs the Kafka tools against it and finds where they differ.
- **More in the box.** A schema registry and an HTTP proxy (called pandaproxy) run inside the same process, where Kafka needs separate services ([[serialization-and-schemas]] used Apicurio).

```text
Kafka 4.4 node (this lab)                     Redpanda 26.2.7 node (this lab)
  one JVM process                               one C++ process, --smp 1: one shard
   ├─ broker: partitions, ISR replication        ├─ Kafka API        :19092
   │   :9092                                     ├─ admin API (HTTP) :19644
   └─ controller: KRaft quorum                   ├─ schema registry  :18081
       :9093, __cluster_metadata                 ├─ HTTP proxy       :18082
                                                 ├─ controller Raft group (metadata)
                                                 └─ one Raft group per partition
```

## The add-on

This module's sandbox adds the `redpanda` add-on: Redpanda 26.2.7 from Redpanda's own apt repository, running as the user `redpanda` beside the Kafka node. The Kafka node is exactly the one every lesson has used, on 9092. Every lesson starts with an empty Redpanda too: the reset wipes its data directory.

| | Kafka in this lab | Redpanda in this lab |
| --- | --- | --- |
| Kafka protocol | localhost:9092 | localhost:19092 |
| Controller / admin | KRaft on 9093 (Kafka protocol) | admin API on 19644 (HTTP and JSON) |
| Schema registry | none built in (`klab registry` starts Apicurio on 8081) | built in, localhost:18081 |
| HTTP proxy | none | built in (pandaproxy), localhost:18082 |
| Config | `/etc/kafka/server.properties` | `/etc/redpanda/redpanda.yaml` |
| Data | `/var/lib/kafka/data` | `/var/lib/redpanda/data` (owned by `redpanda`) |
| Command-line tools | `kafka-*.sh` | `rpk`, and every Kafka tool pointed at 19092 |
| Runs as | `learner` | `redpanda` |

The config file is YAML. Its `redpanda` section configures the broker; its `rpk` section tells `rpk` where the broker is:

```console runnable
$ cat /etc/redpanda/redpanda.yaml
# The Kafka course's Redpanda: one node in development mode beside the course's Kafka node, so
# every port moves off Kafka's (Kafka API 19092 instead of 9092).
redpanda:
  data_directory: /var/lib/redpanda/data
  developer_mode: true
  seed_servers: []
  rpc_server: { address: 127.0.0.1, port: 33145 }
  kafka_api:
    - { address: 127.0.0.1, port: 19092 }
  advertised_kafka_api:
    - { address: 127.0.0.1, port: 19092 }
  admin:
    - { address: 127.0.0.1, port: 19644 }
schema_registry:
  schema_registry_api:
    - { address: 127.0.0.1, port: 18081 }
pandaproxy:
  pandaproxy_api:
    - { address: 127.0.0.1, port: 18082 }
rpk:
  kafka_api: { brokers: [127.0.0.1:19092] }
  admin_api: { addresses: [127.0.0.1:19644] }
  overprovisioned: true
  coredump_dir: /var/lib/redpanda/coredump
```

The comment at the top is the course's own: the add-on installs this file. There is no node id in it; a broker without one is given one when it joins, `0` for the first.

- **`data_directory`**: the log segments, the controller log and every other on-disk state. The reset empties it.
- **`developer_mode: true`**: the setting `rpk redpanda mode development` writes. It turns off the start-up checks that refuse an unsuitable machine; the fourth lesson shows what else it changes and why production turns it off.
- **`seed_servers: []`**: the other brokers to contact when this one starts. None: a cluster of one, which bootstraps itself. A three-broker cluster lists the others here, as Kafka lists `controller.quorum.bootstrap.servers`.
- **`rpc_server`**: the port brokers use among themselves for Raft and internal calls, Redpanda's own protocol, on 33145, Redpanda's usual port for it. Kafka brokers talk to each other over the Kafka protocol.
- **`kafka_api`**: the Kafka listener, 19092 here so that it does not clash with the Kafka node's 9092. Redpanda's usual port is 9092 as well. **`advertised_kafka_api`** is the address the broker gives clients in its Metadata answer, the one they then connect to, as Kafka's `advertised.listeners` is. Here both are the same.
- **`admin`**: the admin API, an HTTP API that `rpk` uses for cluster operations Kafka's protocol has no request for (cluster config, health, licences, maintenance mode). Kafka has no such HTTP API: its admin requests travel over the Kafka protocol.
- **`schema_registry`**, **`pandaproxy`**: the listeners of the built-in schema registry and HTTP proxy, on 18081 and 18082.
- **`rpk:`**: settings for the `rpk` tool, not the broker. `kafka_api` and `admin_api` tell it where the broker's two APIs are; `rpk` reads this file when nothing else tells it where to go, which is why every `rpk` command in this module needs no `-X brokers=...` flag. `overprovisioned` and `coredump_dir` are for `rpk redpanda start` and `rpk redpanda tune`. This lab does not start the broker with `rpk`: its add-on runs the `redpanda` binary itself, with the flags below.

Only **broker properties** live in this file: addresses, the data directory, the node's identity. **Cluster properties** (retention defaults, topic auto-creation, write caching) are kept by the cluster itself, in the controller log, and set with `rpk cluster config`; the next lesson does that. Kafka keeps most of its settings per broker in `server.properties`.

## How the node was started

```console runnable
$ ps -ww -o user=,args= -C redpanda
redpanda /opt/redpanda/bin/redpanda --redpanda-cfg /etc/redpanda/redpanda.yaml --smp 1 --memory 512M --reserve-memory 0M --overprovisioned --unsafe-bypass-fsync=true --default-log-level=warn
```

`-C redpanda` selects processes by command name; `user=` and `args=` print those columns with no header, and `-ww` lets the line run as long as it is, instead of cutting it at the terminal's width. The flags:

- **`--redpanda-cfg`**: the YAML file above.
- **`--smp 1`**: Seastar's word for how many cores, so how many shards: one. Without it, Redpanda takes every core it sees, one shard each.
- **`--memory 512M`**: the memory Seastar may hand out to its shards. Without it, Redpanda takes most of the machine's memory, minus a reserve for the operating system, because it manages memory itself and does not want to share. The production requirement is "at least 2 GB of memory per core".
- **`--reserve-memory 0M`**: the size of that reserve, the memory Seastar leaves to the operating system when it works out its own share: none here, since `--memory` already sets Redpanda's budget. It is the same value `rpk redpanda start --mode dev-container`, Redpanda's mode for development containers, passes.
- **`--overprovisioned`**: says the cores are shared with other programs, so Seastar does not pin its thread to a core or spin waiting for work. A lab, a laptop or a container needs it; a production broker owns its cores.
- **`--unsafe-bypass-fsync=true`**: every fsync becomes a no-op. Acknowledged writes may sit in the operating system's page cache and be lost if the machine crashes. **This changes durability.** It is here to keep the lab's shared disk quiet; a production broker runs in production mode, without this flag, after `rpk redpanda tune` has tuned the machine. The fourth lesson comes back to it.
- **`--default-log-level=warn`**: the log level of every one of Redpanda's loggers. Only warnings and errors reach its log, where the default, `info`, writes a line for most of what the broker does. It keeps the lab's log short and changes nothing about how the broker behaves.

Kafka's node, for comparison, is a JVM started by `kafka-server-start.sh` with a 256 MB heap ([[installing-kafka]]).

## Asking it who it is

`rpk` is Redpanda's command-line tool: one Go binary for everything the `kafka-*.sh` scripts do and more. Start with the version:

```console runnable
$ rpk version
rpk version: v26.2.7
Git ref:     92dc5b02e1b49a23aaa3fd63612fc9cdf42a8199
Build date:  2026 Nov 12 20 56 33 Thu
OS/Arch:     linux/arm64
Go version:  go1.27.3

Redpanda Cluster
  node-0  v26.2.7 - 92dc5b02e1b49a23aaa3fd63612fc9cdf42a8199
```

The first block is `rpk` itself: its version, the Git commit it was built from, its build date, the platform (`linux/arm64`, this sandbox's) and the Go release that compiled it. **`Redpanda Cluster`** is what it asked the admin API for: each broker by node id (`node-0`) with the version and commit it runs. The two commits are the same, because `rpk` and the broker come from the same release here; in general, any recent `rpk` works with any recent cluster.

The cluster's metadata, as a Kafka client sees it:

```console runnable
$ rpk cluster info
CLUSTER
=======
redpanda.aaa1ec9a-9ab0-4a6a-99cc-9ae872b7170b

BROKERS
=======
ID    HOST       PORT
0*    127.0.0.1  19092
```

- **`CLUSTER`**: the cluster id, from the Metadata response, the same field `kafka-cluster.sh cluster-id` reads on Kafka. Redpanda's is `redpanda.` followed by a UUID, and it is a new one after every reset, since the reset makes a new cluster.
- **`BROKERS`**: one broker, id `0`, at the address it advertises, `127.0.0.1:19092` from `advertised_kafka_api`. **`*`** marks the controller, the leader of the controller Raft group: on a cluster of one, the broker itself.
- **No `TOPICS` section.** `rpk cluster info` prints its cluster, brokers and topics sections by default, but a reset node has no topic to list, and rpk leaves the section out. The built-in schema registry keeps its schemas in a compacted topic `_schemas`, as Confluent's registry does, and Redpanda creates it when the registry is first used. `-i` adds internal topics, such as `__consumer_offsets`, which Redpanda keeps with the same name and role as Kafka once a group needs it ([[consumer-groups]]).

Kafka's tools ask the same question the same way, because this is just a Metadata request:

```console runnable
$ kafka-cluster.sh cluster-id --bootstrap-server localhost:19092
Cluster ID: redpanda.aaa1ec9a-9ab0-4a6a-99cc-9ae872b7170b

$ kafka-cluster.sh cluster-id --bootstrap-server localhost:9092
Cluster ID: wZqzTJE7VMObpSxohC4XlA
```

Kafka's tool prints Redpanda's id as it is, prefix and all. Kafka's own id, `wZqzTJE7VMObpSxohC4XlA` on this node, is a UUID written in 22 characters of base64.

Health comes from the admin API, which Kafka has no equivalent for:

```console runnable
$ rpk cluster health
CLUSTER HEALTH OVERVIEW
=======================
Healthy:                          true
Unhealthy reasons:                []
Controller ID:                    0
All nodes:                        [0]
Nodes down:                       []
Nodes in recovery mode:           []
Nodes with high disk usage:       []
Leaderless partitions (0):        []
Under-replicated partitions (0):  []
Cluster UUID:                     df03fd40-57f1-45b0-811e-b7a65234374d
```

- **`Healthy: true`** and **`Unhealthy reasons: []`**: the summary. A down node or a leaderless partition would make it `false` and name the reason.
- **`Controller ID`**, **`All nodes`**, **`Nodes down`**: the controller's view of the brokers.
- **`Nodes in recovery mode`**, **`Nodes with high disk usage`**: brokers started in recovery mode, a troubleshooting start that leaves the partitions unloaded, and brokers whose disk has passed its low-space alert. Empty lists here.
- **`Leaderless partitions (0)`**, **`Under-replicated partitions (0)`**: the count in brackets, then the partitions. They are the two numbers [[monitoring]] watched on Kafka through JMX (`OfflinePartitionsCount`, `UnderReplicatedPartitions`). Here one command reports them.
- **`Cluster UUID`**: the controller's own identifier for the cluster. It is a different value from the Kafka cluster id `rpk cluster info` printed, and it too is new after every reset.

`rpk cluster health --exit-when-healthy` waits until the cluster is healthy and returns, a ready-made readiness check; this module's task setups use it, inside `timeout 60` so it cannot wait for ever.

## The licences

Kafka is Apache 2.0: anyone may run, change, sell or host it. Redpanda's code is public but it is **source-available**, not open source, under two licences:

- **Redpanda Community Edition** is "licensed with the Redpanda Business Source License (BSL)". You may run it, in production too, for free; the restrictions are about offering Redpanda itself to others as a service, and the licence file in Redpanda's repository is the text to read before you build a hosted product on it. "The BSL code converts to Apache 2.0 licensing four years after each code merge." This lab runs the Community Edition.
- **Enterprise features** are under the **Redpanda Community License (RCL)** and need a licence key. The list is long: among others Tiered Storage, Cloud Topics, Continuous Data Balancing, Shadowing, Remote Read Replicas, Leader Pinning, Audit Logging, RBAC, Kerberos and OIDC authentication, Server-Side Schema ID Validation, FIPS compliance and Iceberg Topics. Several of them have a counterpart in Apache Kafka at no cost (tiered storage, [[retention-and-tiered-storage]]; OAUTHBEARER, [[security]]), and some have none (continuous balancing; Kafka needs Cruise Control, [[reassignment-and-scaling]]).

Redpanda also gives every new cluster a trial: "All new Redpanda clusters automatically receive a trial license valid for 30 days." After it, "inactive enterprise features are disabled, and active features enter a restricted state", "You cannot enable enterprise features without a valid license", and "Redpanda blocks upgrades to new feature releases if enterprise features are active without a valid license". Read what this node says:

```console runnable
$ rpk cluster license info
LICENSE INFORMATION
===================
License status:              valid
License violation:           false
Enterprise features in use:  [core_balancing_continuous partition_auto_balancing_continuous]
Organization:                Redpanda Built-In Evaluation Period
Type:                        free_trial
Expires:                     Dec 16 2026
```

A built-in trial on a brand-new node, because the reset made it brand new: type `free_trial`, issued to `Redpanda Built-In Evaluation Period`, and expiring 30 days after the cluster formed.

**`Enterprise features in use`** is not empty, although nothing in this lab turned anything on. The licensing page says "Continuous Data Balancing is enabled by default for all new clusters with valid licenses", and so is Continuous Intra-Broker Partition Balancing; the trial is a valid licence, so a new cluster starts with both. `partition_auto_balancing_continuous` is the first, which moves partitions between brokers, and `core_balancing_continuous` the second, which moves them between the cores of one broker. When the licence expires, continuous balancing is "disabled, reverting to `node_add`" (it balances only after a broker is added), and intra-broker balancing is disabled. On one broker with one core neither has anything to move.

Apart from those two defaults, this course uses only Community Edition features, so nothing it teaches stops working when a trial ends. When a lesson mentions an enterprise feature, it says so.

The difference matters when you choose: a Kafka cluster's features are yours for ever; a Redpanda cluster's enterprise features last as long as the contract. [[choosing-a-platform]] weighs that against what Redpanda gives in exchange.

## What it takes on this node

A C++ process with a fixed memory budget against a JVM with a heap. `ps` reads both:

```console runnable
$ ps -o user,pid,rss,vsz,nlwp,comm -C java,redpanda
USER       PID   RSS    VSZ NLWP COMMAND
learner   4723 404496 4136672 107 java
redpanda  5206 103188 17180080052 3 redpanda
```

- **`-C java,redpanda`**: processes whose command name is `java` or `redpanda`. The only Java process running is the Kafka node; with Connect or a console tool running there would be more.
- **`RSS`**: resident set size, in KiB: the memory the process has in RAM right now. Kafka's node about 395 MiB here (a 256 MB heap plus the JVM's code, threads, metaspace and buffers); Redpanda about 100 MiB. The exact figures change from run to run.
- **`VSZ`**: the address space mapped, in KiB, used or not. Kafka's is about 4 GiB, most of it reserved by the JVM and never touched. Redpanda's is about 16 TiB, far more than the machine has, because Seastar reserves a huge range of address space for its memory at start; that is address space, not RAM.
- **`NLWP`**: threads. Kafka runs about a hundred: network threads, I/O threads, the log cleaner, the controller, the JVM's GC and compiler threads. Redpanda runs three: the reactor thread of its one shard and two helpers for work that would otherwise block it, such as blocking system calls.

Be careful what this proves. It shows an idle broker with an empty log on one core. Redpanda's RSS grows towards its `--memory` 512 MB as it caches data and builds partitions (it budgets memory per partition replica: the production guide says "at least 2 MB of memory for each topic partition replica"), and Kafka's heap is capped by `-Xmx`, with the rest of its data cached by the operating system's page cache, which `ps` does not count against any process. Under load, both use the memory you give them. The fair statement is narrower: a Redpanda node needs no JVM and starts small, which is why teams use it as a throwaway broker in tests ([[testing-kafka-apps]]).

## Clean up

This lesson created nothing on either broker. The next lessons do, and each ends by deleting it.

```mistakes
- **Calling Redpanda "Kafka".** It is a separate implementation of the Kafka protocol; Kafka's behaviour, defaults and bugs are not its, and its documented exceptions apply.
- **Calling it open source.** The Community Edition is under the BSL (source-available, Apache 2.0 four years after each merge); enterprise features need a key under the RCL.
- **Reading VSZ as memory use.** Seastar maps its memory area up front; RSS is what is in RAM.
- **Copying the lab's start flags to production.** --overprovisioned and --unsafe-bypass-fsync are for shared machines and labs; production runs in production mode on tuned machines.
- **Looking for cluster settings in redpanda.yaml.** It holds broker properties; cluster properties live in the controller and are set with rpk cluster config.
```

## Practice

```quiz
id: wr-design
question: Which statement describes Redpanda's design?
options:
  - A JVM broker that uses KRaft for metadata
  - text: A C++ binary on Seastar's thread-per-core model, with a Raft group per partition and a controller Raft group for metadata
    correct: true
  - A fork of Apache Kafka with ZooKeeper replaced by etcd
  - A proxy that stores data in Apache Kafka
explain: Redpanda reimplements the Kafka protocol; it shares no code with Kafka and never used ZooKeeper or KRaft.
```

```quiz
id: wr-controller
question: Where does Redpanda keep its topics, configs and ACLs?
options:
  - In ZooKeeper
  - text: In the controller partition, replicated by a Raft group of all the brokers
    correct: true
  - In redpanda.yaml on every broker
  - In the __consumer_offsets topic
explain: The controller Raft group does the job KRaft's __cluster_metadata log does in Kafka 4.
```

```quiz
id: wr-raft-f
question: A Redpanda partition has 5 replicas. How many can fail while it keeps accepting writes?
options:
  - 4
  - 3
  - text: 2
    correct: true
  - 1
explain: A Raft group tolerates f failures with 2f+1 replicas, because a majority must remain.
```

```quiz
id: wr-bypass
question: What does --unsafe-bypass-fsync=true change?
options:
  - It makes Redpanda faster with no other effect
  - text: Fsyncs become no-ops, so acknowledged writes can be lost if the machine crashes; it changes durability and is not for production
    correct: true
  - It turns off replication
  - It disables the write-ahead log
explain: Production runs in production mode, without the flag, on a machine tuned with rpk redpanda tune.
```

```quiz
id: wr-licence
question: Under which licence does the lab's Redpanda Community Edition run?
options:
  - Apache 2.0
  - text: The Redpanda Business Source License, whose code converts to Apache 2.0 four years after each merge
    correct: true
  - The Redpanda Community License, with a key
  - GPL v3
explain: Enterprise features are under the Redpanda Community License and need a key; new clusters get a 30-day trial.
```

```quiz
id: wr-rss
question: The idle Redpanda process shows a far smaller RSS than the Kafka node. What can you conclude?
options:
  - Redpanda always needs a quarter of Kafka's memory
  - text: Only that an idle Redpanda without a JVM starts small; under load both grow into the memory they are given
    correct: true
  - Kafka leaks memory
  - Redpanda keeps no data in memory
explain: Redpanda grows towards its --memory budget and plans 2 MB per partition replica; Kafka's data sits in the page cache, which ps does not count.
```

```task
id: wr-footprint
title: Record the footprint and meet both brokers
goal: |
  Save the resident memory of both brokers to `~/lab/redpanda/footprint.txt`: two lines, `java RSS` and `redpanda RSS`, each with the process's command name and its RSS in KiB, nothing else.

  Then create a topic `hello` with 2 partitions on Redpanda with `rpk`, and the same topic, also 2 partitions, on Kafka with `kafka-topics.sh`.
setup: |
  @include shared/rp.sh
  labdir redpanda
  rp_ready
  rpk topic delete hello >/dev/null 2>&1 || true
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic hello >/dev/null 2>&1 || true
hints:
  - "`ps -o comm=,rss= -C java,redpanda` prints the two columns with no header; pass it through `awk '{print $1, $2}'` to drop the padding."
  - "`rpk topic create hello -p 2`, then `kafka-topics.sh --bootstrap-server localhost:9092 --create --topic hello --partitions 2`."
checks:
  - name: footprint.txt has a java line and a redpanda line with numbers
    run: sort /home/learner/lab/redpanda/footprint.txt | sed -E 's/ [0-9]+$/ N/'
    expect: |
      java N
      redpanda N
  - name: hello has 2 partitions on Redpanda
    run: kafka-get-offsets.sh --bootstrap-server localhost:19092 --topic hello 2>/dev/null | grep -c '^hello:'
    expect: "2"
    within: 20
  - name: hello has 2 partitions on Kafka
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic hello 2>/dev/null | grep -c '^hello:'
    expect: "2"
    within: 20
solution: |
  mkdir -p ~/lab/redpanda
  ps -o comm=,rss= -C java,redpanda | awk '{print $1, $2}' > ~/lab/redpanda/footprint.txt
  rpk topic create hello -p 2
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic hello --partitions 2
```
