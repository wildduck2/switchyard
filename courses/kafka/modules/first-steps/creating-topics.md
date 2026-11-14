---
id: creating-topics
title: Creating and inspecting topics
summary: "A topic is a named log split into partitions. Create topics with kafka-topics.sh, choose how many partitions they have and how many copies of each one, read every field of the describe output, add partitions, set a config at creation, and delete topics, all on the one broker the sandbox runs."
minutes: 35
objectives:
  - Create, list, describe and delete topics with `kafka-topics.sh`
  - Choose `--partitions` and `--replication-factor`, and say why a replication factor above 1 fails on one broker
  - Read every field of `--describe`, from `TopicId` to `LastKnownElr`
  - Add partitions with `--alter`, and say why they can never be taken away
  - Set a topic config with `--config`, and follow the rules for topic names
sources:
  - title: "Quickstart"
    url: https://kafka.apache.org/44/getting-started/quickstart/
  - title: "Introduction"
    url: https://kafka.apache.org/44/getting-started/introduction/
  - title: "Basic Kafka operations"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "TopicCommand.java (the source of kafka-topics.sh)"
    url: https://raw.githubusercontent.com/apache/kafka/trunk/tools/src/main/java/org/apache/kafka/tools/TopicCommand.java
---

## Topics and partitions

Kafka stores events in **topics**. The introduction compares a topic to a folder and its events to the files in it: "Events are organized and durably stored in topics" ([introduction](https://kafka.apache.org/44/getting-started/introduction/)). Unlike a queue, reading an event does not remove it. Events stay until the topic's retention removes them, and any number of readers can read them again.

A topic is split into **partitions**. Each partition is its own ordered log on a broker, and the records in it are numbered 0, 1, 2 and on. That number is the record's **offset**, the subject of this module's fourth lesson. Partitions are how a topic grows past one machine: different partitions can live on different brokers and be read by different consumers at once. Order is kept inside one partition, not across them.

Each partition can also be **replicated**: the **replication factor** is how many brokers keep a copy. "A common production setting is a replication factor of 3", so a partition survives two broker failures. The sandbox runs one broker, so every topic here has a replication factor of 1. [[a-three-node-cluster]] builds a cluster where replicas mean something.

## kafka-topics.sh

`kafka-topics.sh` creates, lists, describes, alters and deletes topics. It is in Kafka's `bin/`, which is on the `PATH`. Every Kafka command-line tool needs `--bootstrap-server`, the address of at least one broker to connect to; from there the tool learns the rest of the cluster. The sandbox's broker listens on `localhost:9092`.

The broker starts with no topics of yours:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list
```

`--list` prints one topic name per line, sorted. It printed nothing, not even an internal topic: `__consumer_offsets` only appears once a consumer group first stores its position, later in this module.

## Creating a topic

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 3 --replication-factor 1
Created topic orders.
```

- **`--create --topic orders`** asks the controller to create the topic `orders`.
- **`--partitions 3`** gives it three partitions, numbered 0, 1 and 2.
- **`--replication-factor 1`** keeps one copy of each partition.

Both numbers are optional. Without them the broker uses its own defaults, `num.partitions` and `default.replication.factor`. Both are 1 here: the lab's `/etc/kafka/server.properties` sets `num.partitions=1`, which is also Kafka's default, and leaves `default.replication.factor` at its default of 1:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic events
Created topic events.
```

Creating a topic that exists is an error, and `--if-not-exists` turns it into a quiet no-op, which is what a setup script that may run twice wants:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 3
Error while executing topic command : Topic 'orders' already exists.
[2026-11-14 16:07:14,761] ERROR org.apache.kafka.common.errors.TopicExistsException: Topic 'orders' already exists.
 (org.apache.kafka.tools.TopicCommand)

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic orders --partitions 3
```

The first printed the error twice: once as the tool's own message, `Error while executing topic command : ...`, and once as a log line at `ERROR` with the exception the broker sent back, `TopicExistsException`. The logger's class, `(org.apache.kafka.tools.TopicCommand)`, lands on a line of its own because the message ends with a newline; every error of this tool looks like this. It exited with status 1. The second printed nothing and exited with 0. It does not compare partition counts: an existing `orders` with any number of partitions satisfies it.

## Replication factor on one broker

A replication factor cannot be larger than the number of brokers, since each copy must be on a different one:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic safe --partitions 1 --replication-factor 3
Error while executing topic command : Unable to replicate the partition 3 time(s): The target replication factor of 3 cannot be reached because only 1 broker(s) are registered or some brokers have all their log directories cordoned.
[2026-11-14 16:07:21,780] ERROR org.apache.kafka.common.errors.InvalidReplicationFactorException: Unable to replicate the partition 3 time(s): The target replication factor of 3 cannot be reached because only 1 broker(s) are registered or some brokers have all their log directories cordoned.
 (org.apache.kafka.tools.TopicCommand)
```

The tool itself only checks that the number is between 1 and 32767; it is the controller that counts the registered brokers and refuses, with `InvalidReplicationFactorException`. "Only 1 broker(s) are registered" is the sandbox's one broker. The second reason it gives, cordoned log directories, is a Kafka 4 feature that lets an operator mark a broker's directories so no new partitions are placed there; nothing is cordoned here. No topic `safe` was created.

## Describing a topic

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders
Topic: orders	TopicId: TdXd5pApQSWRruYMuelneg	PartitionCount: 3	ReplicationFactor: 1	Configs: min.insync.replicas=1
	Topic: orders	Partition: 0	Leader: 1	Replicas: 1	Isr: 1	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 1	Leader: 1	Replicas: 1	Isr: 1	Elr: 	LastKnownElr: 
	Topic: orders	Partition: 2	Leader: 1	Replicas: 1	Isr: 1	Elr: 	LastKnownElr: 
```

The fields are separated by tabs. The first line describes the topic:

- **`Topic`**: the name.
- **`TopicId`**: a random 16-byte id, printed in base64, that the cluster gives the topic when it is created. A name can be reused after a delete; the id never is, so a broker or client can tell the new `orders` from an old one. Yours differs from the one above.
- **`PartitionCount`**: how many partitions.
- **`ReplicationFactor`**: how many copies of each.
- **`Configs`**: every setting of this topic that is not at Kafka's built-in default: its own overrides, and settings made for the whole cluster. `orders` has no overrides; `min.insync.replicas=1` is a cluster-wide setting. With eligible leader replicas turned on (`eligible.leader.replicas.version=1`, one of the features formatting set), Kafka stores `min.insync.replicas` as a cluster-level config with the broker's value, 1 by default ([KIP-966](https://cwiki.apache.org/confluence/display/KAFKA/KIP-966%3A+Eligible+Leader+Replicas)), so every topic shows it. [[delivery-guarantees]] explains what it does.

Then one line per partition:

- **`Partition`**: its number.
- **`Leader`**: the id of the broker that serves reads and writes for it. Here it is node 1, the only broker. When a partition has no leader the field says `none`, and the partition cannot be used.
- **`Replicas`**: the brokers that hold a copy, the preferred leader first.
- **`Isr`**: the in-sync replicas, the copies that are caught up with the leader. A copy that falls behind drops out of this list.
- **`Elr`** and **`LastKnownElr`**: eligible leader replicas, a Kafka 4 feature that tracks which replicas may safely become leader after the ISR shrinks. They stay empty while every replica is in sync. [[replication-and-isr]] explains all four lists on a cluster.

During a partition move the line also shows `Adding Replicas` and `Removing Replicas`. Without `--topic`, `--describe` describes every topic.

## Setting a config at creation

`--config name=value` sets a topic config when the topic is created, and can be given more than once. `retention.ms` is how long records are kept; one day is 86400000 milliseconds:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic logs --partitions 1 --config retention.ms=86400000
Created topic logs.

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic logs
Topic: logs	TopicId: xQ14_aiJTaWHKOCqSIVYUA	PartitionCount: 1	ReplicationFactor: 1	Configs: min.insync.replicas=1,retention.ms=86400000
	Topic: logs	Partition: 0	Leader: 1	Replicas: 1	Isr: 1	Elr: 	LastKnownElr: 
```

`Configs` now lists the override, `retention.ms=86400000`, after the cluster-wide `min.insync.replicas=1`. Configs set later, on a live topic, are changed with `kafka-configs.sh`, and [[retention-and-tiered-storage]] covers retention in full.

## Adding partitions

`--alter --partitions N` raises the partition count to N:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --alter --topic orders --partitions 6

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic orders | head -1
Topic: orders	TopicId: TdXd5pApQSWRruYMuelneg	PartitionCount: 6	ReplicationFactor: 1	Configs: min.insync.replicas=1

$ kafka-topics.sh --bootstrap-server localhost:9092 --alter --topic orders --partitions 2
Error while executing topic command : The topic orders currently has 6 partition(s); 2 would not be an increase.
[2026-11-14 16:07:46,047] ERROR org.apache.kafka.common.errors.InvalidPartitionsException: The topic orders currently has 6 partition(s); 2 would not be an increase.
 (org.apache.kafka.tools.TopicCommand)
```

The alter prints nothing when it succeeds, and the topic id stays the same. Lowering the count is refused by the controller with `InvalidPartitionsException`: "Kafka does not currently support reducing the number of partitions for a topic" ([basic operations](https://kafka.apache.org/44/operations/basic-kafka-operations/)). The records already written stay where they are, and Kafka "will not attempt to automatically redistribute existing data". Since a record's key picks its partition, adding partitions sends some keys to a different partition from then on, which breaks per-key order for consumers that rely on it. Pick the count with that in mind; [[topic-design]] goes into how.

## Names

A topic name is at most 249 characters of ASCII letters, digits, `.`, `_` and `-`. The limit comes from the files on disk: each partition is a directory named after its topic, a directory name cannot be over 255 characters, and the partition number and a suffix need the rest.

Kafka's metric names turn `.` into `_`, so `user.events` and `user_events` would report under the same name. The tool warns when a name has either:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic user.events --partitions 1
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic user.events.
```

The topic was still created. A team that uses dots should never use underscores, and the other way round. This course uses dashes.

## The topics on disk

Each partition is a directory in the broker's data directory, named `<topic>-<partition>`:

```console runnable
$ ls /var/lib/kafka/data
__cluster_metadata-0	     meta.properties  orders-4
cleaner-offset-checkpoint    orders-0	      orders-5
events-0		     orders-1	      recovery-point-offset-checkpoint
log-start-offset-checkpoint  orders-2	      replication-offset-checkpoint
logs-0			     orders-3	      user.events-0
```

On a real server the data directory belongs to a service user such as `kafka`, and reading it takes `sudo`. On this lab the node runs as the learner, so a plain `ls` reads it. The six `orders-N` directories are its six partitions, and `events-0`, `logs-0` and `user.events-0` are the one partition of each of the others. `__cluster_metadata-0` is the KRaft metadata log, where the controller recorded each topic you created; the checkpoint files are the broker's bookkeeping. [[the-log-on-disk]] opens these directories.

## Listing and deleting

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list
events
logs
orders
user.events

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic user.events

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic user.events
Error while executing topic command : Topic 'user.events' does not exist as expected
[2026-11-14 16:08:00,937] ERROR java.lang.IllegalArgumentException: Topic 'user.events' does not exist as expected
	at org.apache.kafka.tools.TopicCommand.ensureTopicExists(TopicCommand.java:207)
	at org.apache.kafka.tools.TopicCommand$TopicService.deleteTopic(TopicCommand.java:626)
	at org.apache.kafka.tools.TopicCommand.execute(TopicCommand.java:113)
	at org.apache.kafka.tools.TopicCommand.mainNoExit(TopicCommand.java:90)
	at org.apache.kafka.tools.TopicCommand.main(TopicCommand.java:85)
 (org.apache.kafka.tools.TopicCommand)

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic user.events
```

`--delete` prints nothing when it works. Deleting the topic a second time is an error, and `--if-exists` makes it a no-op, the twin of `--if-not-exists`. This error comes with a Java stack trace, the `at ...` lines, because it is the tool's own check that failed (`ensureTopicExists`, an `IllegalArgumentException`) before anything was sent to the broker; the stack trace says where in the tool it was thrown and can be ignored. The topic disappears from the metadata at once. Its directories are renamed with a `-delete` suffix and removed in the background after `file.delete.delay.ms`, one minute by default, so the disk space comes back shortly after.

Deleting a topic deletes its records for every consumer, with no undo.

Kafka also has **internal topics**, whose names start with `__`. The first one you will meet is `__consumer_offsets`, which the broker creates the first time a consumer group stores its position (the third lesson does that). `--list` shows internal topics too, and `--exclude-internal` hides them.

## Topics that create themselves

With the broker setting `auto.create.topics.enable=true`, the Kafka default, a producer that writes to a topic that does not exist creates it, with the default partition count and replication factor. That is handy in a lab and dangerous in production, where a typo in a topic name quietly makes a new topic. Many clusters turn it off and create every topic on purpose. The lab's `server.properties` does not set it, so it is on here, but this course still creates every topic on purpose.

```mistakes
- **Leaving out `--bootstrap-server`.** Every tool needs it; there is no default broker.
- **Asking for a replication factor above the number of brokers.** The controller refuses; on one broker it is always 1.
- **Planning to lower the partition count later.** It can only go up. Delete and recreate is the only way down, and it loses the records.
- **Adding partitions to a keyed topic without thinking.** Keys move to other partitions, and per-key order breaks across the change.
- **Mixing `.` and `_` in topic names.** Their metric names collide.
- **Treating `--delete` as safe.** It removes every record for every reader.
```

## Practice

```quiz
id: ct-partition
question: What is a partition?
options:
  - A copy of a topic on another broker
  - text: One of the ordered logs a topic is split into, with its own offsets
    correct: true
  - A group of topics
  - A range of time in a topic
explain: Copies of a partition are replicas; the replication factor counts them.
```

```quiz
id: ct-rf
question: On the sandbox's one broker, you create a topic with --replication-factor 2. What happens?
options:
  - It is created with one replica and a warning
  - text: The controller refuses it, since only one broker is registered
    correct: true
  - It is created and the second copy waits for a second broker
  - The tool rounds it down to 1
explain: Each replica must be on a different broker.
```

```quiz
id: ct-isr
question: In the describe output, what does Isr list?
options:
  - Every broker in the cluster
  - text: The replicas that are caught up with the leader
    correct: true
  - The brokers that have read the partition
  - The replicas being added
explain: A replica that falls behind drops out of the ISR.
```

```quiz
id: ct-shrink
question: A topic has 6 partitions. How do you make it 3?
options:
  - kafka-topics.sh --alter --partitions 3
  - kafka-configs.sh --alter --add-config partitions=3
  - text: You cannot; delete it and create it again with 3, losing its records
    correct: true
  - Wait for retention to merge them
explain: Kafka does not support reducing the number of partitions.
```

```quiz
id: ct-topicid
question: Why does a topic have a TopicId as well as a name?
options:
  - text: A name can be reused after a delete, and the id tells the new topic from the old one
    correct: true
  - The id is shorter to type
  - The name is only for the console tools
  - The id is the topic's partition count encoded
explain: The id is random and never reused.
```

```task
id: ct-create
title: A topic for payments
goal: |
  Create the topic `payments` with 4 partitions, a replication factor of 1, and `retention.ms` set to 604800000 (seven days).
setup: |
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic payments >/dev/null 2>&1
hints:
  - "`--create --topic payments --partitions 4 --replication-factor 1`"
  - "`--config retention.ms=604800000`"
checks:
  - name: payments has 4 partitions
    run: kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic payments 2>/dev/null | grep -c 'Partition:[ ]'
    expect: "4"
  - name: its replication factor is 1
    run: kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic payments 2>/dev/null | head -1 | grep -o 'ReplicationFactor:[ ][0-9]*'
    expect: "ReplicationFactor: 1"
  - name: it keeps records for seven days
    run: kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic payments 2>/dev/null | head -1 | grep -o 'retention.ms=[0-9]*'
    expect: "retention.ms=604800000"
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments --partitions 4 --replication-factor 1 --config retention.ms=604800000
```

```task
id: ct-alter
title: Grow one, remove another
goal: |
  The topic `clicks` has 2 partitions and is too small: give it 5. The topic `scratch` is not needed: delete it.
setup: |
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic clicks >/dev/null 2>&1
  kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic clicks --partitions 2 >/dev/null 2>&1
  kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic scratch --partitions 1 >/dev/null 2>&1
hints:
  - "`--alter --topic clicks --partitions 5`"
  - "`--delete --topic scratch`"
checks:
  - name: clicks has 5 partitions
    run: kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic clicks 2>/dev/null | grep -c 'Partition:[ ]'
    expect: "5"
  - name: scratch is gone
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null | grep -cx scratch
    expect: "0"
    within: 30
solution: |
  kafka-topics.sh --bootstrap-server localhost:9092 --alter --topic clicks --partitions 5
  kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic scratch
```
