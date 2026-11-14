---
id: moving-and-deleting-offsets
title: Moving and deleting offsets
summary: "Because a group's progress is just one committed offset per partition, an operator can move it: back to replay after a bug, forward to skip a flood, to a time, or from a file. kafka-consumer-groups.sh --reset-offsets plans the move with --dry-run and makes it with --execute, only while the group has no members. --delete-offsets and --delete remove offsets and groups. Then the comparison: how RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis Streams, Kinesis, SQS and Pub/Sub share work among consumers and remember progress."
minutes: 45
objectives:
  - Plan an offset reset with `--dry-run` and apply it with `--execute`, and say why the group must be inactive
  - Move offsets with `--to-earliest`, `--to-latest`, `--to-offset`, `--shift-by`, `--to-current`, `--to-datetime` and `--by-duration`, for all topics or chosen partitions
  - Save a plan with `--export` and apply it with `--from-file`
  - Delete a group's offsets for a topic with `--delete-offsets`, and a whole group with `--delete`
  - Compare consumer groups with RabbitMQ competing consumers and prefetch, NATS JetStream durable pull consumers, Redpanda, Pulsar subscriptions, Redis Streams groups, the Kinesis Client Library's leases, SQS visibility timeouts and Pub/Sub subscriptions
sources:
  - title: "Basic Kafka operations: managing consumer groups"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "ConsumerGroupCommandOptions.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/group/ConsumerGroupCommandOptions.java
  - title: "GroupOffsetsResetter.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/GroupOffsetsResetter.java
  - title: "RabbitMQ: consumers"
    url: https://www.rabbitmq.com/docs/consumers
  - title: "RabbitMQ: consumer prefetch"
    url: https://www.rabbitmq.com/docs/consumer-prefetch
  - title: "RabbitMQ: consumer acknowledgements and publisher confirms"
    url: https://www.rabbitmq.com/docs/confirms
  - title: "NATS JetStream: scaling a consumer (worker pool)"
    url: https://docs.nats.io/learn/jetstream/worker-pool
  - title: "NATS JetStream: reading back the stream (durable consumers)"
    url: https://docs.nats.io/learn/jetstream/reading-back
  - title: "NATS JetStream: stream and consumer policies"
    url: https://docs.nats.io/learn/jetstream/policies
  - title: "NATS JetStream: pull consumers in depth"
    url: https://docs.nats.io/learn/jetstream/pull-consumers
  - title: "Redpanda: consumer offsets (vendor docs)"
    url: https://docs.redpanda.com/current/develop/consume-data/consumer-offsets/
  - title: "Redpanda: rpk group (vendor docs)"
    url: https://docs.redpanda.com/current/reference/rpk/rpk-group/rpk-group/
  - title: "Pulsar: messaging concepts (subscriptions)"
    url: https://pulsar.apache.org/docs/next/concepts-messaging/
  - title: "Redis: XREADGROUP"
    url: https://redis.io/docs/latest/commands/xreadgroup/
  - title: "Amazon Kinesis Data Streams: KCL concepts"
    url: https://docs.aws.amazon.com/streams/latest/dev/kcl-concepts.html
  - title: "Amazon SQS: visibility timeout"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html
  - title: "Google Cloud Pub/Sub: subscription overview"
    url: https://docs.cloud.google.com/pubsub/docs/subscription-overview
  - title: "Google Cloud Pub/Sub: lease management"
    url: https://docs.cloud.google.com/pubsub/docs/lease-management
---

## Why move offsets

The design page calls rewinding "an essential feature for many consumers. For example, if the consumer code has a bug and is discovered after some messages are consumed, the consumer can re-consume those messages once the bug is fixed." Since the records are still in the log and the group's progress is one number per partition, replaying is just setting those numbers back. Other reasons: skipping forward past a flood of bad records, starting a new group at a point in time, or copying one group's position to another.

A topic and a group that has read all of it:

```console runnable
$ mkdir -p ~/lab/consumer-groups

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic events --partitions 2
Created topic events.

$ seq 1 10 | sed 's/^/a/' | kcat -b localhost:9092 -P -t events -p 0

$ seq 1 10 | sed 's/^/b/' | kcat -b localhost:9092 -P -t events -p 1

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group replayer --from-beginning --timeout-ms 10000 2>/dev/null | wc -l
20
```

`replayer` has committed 10 on both partitions.

## Plan first: --dry-run

`--reset-offsets` "supports one consumer group at a time", needs a **scope** (`--all-topics`, or `--topic` with a topic name), and exactly one **scenario** saying where to move. Without `--execute` it only plans:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --topic events --to-earliest
WARN: No action will be performed as the --execute option is missing. In version 5.0, this command will require either --dry-run or --execute to be specified. You should add the --dry-run option explicitly if you are scripting this command and want to keep the current default behavior without prompting.

GROUP           TOPIC           PARTITION  NEW-OFFSET
replayer        events          0          0
replayer        events          1          0
```


The table is the plan: the offset each partition would get, after a blank line the tool prints first. Nothing changed yet, and the `WARN` line says so: the default is a dry run, and from Kafka 5.0 the tool will make you choose. So always write one of the two:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --topic events --to-earliest --dry-run

GROUP           TOPIC           PARTITION  NEW-OFFSET
replayer        events          0          0
replayer        events          1          0

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group replayer 2>/dev/null | awk '$1=="replayer" {print $3, $4}'
0 10
1 10
```

Still 10 and 10. Now apply it, and replay:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --topic events --to-earliest --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
replayer        events          0          0
replayer        events          1          0

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group replayer --timeout-ms 10000 2>/dev/null | wc -l
20
```

The same table, but this time it was written as the group's commits. The next member of `replayer`, with no `--from-beginning`, read all 20 again.

## Only while the group is inactive

The tool's help says "instances should be inactive", and it enforces it: a reset is refused unless the group is `Empty` or does not exist. A running member would overwrite the new offsets with its own next commit. Try it with a member running:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group replayer --timeout-ms 15000 > /dev/null 2>&1 &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group replayer --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --topic events --to-earliest --execute

Error: Assignments can only be reset if the group 'replayer' is inactive, but the current state is Stable.

GROUP           TOPIC           PARTITION  NEW-OFFSET

$ wait
```


The tool prints the error and then the table's header with no rows under it: nothing was planned or written, and the member read on undisturbed until its timeout.

So the order for a replay in production is: stop every instance of the consumer, check the group is `Empty` with `--describe --state`, reset with `--dry-run`, then `--execute`, then start the instances again.

## The scenarios

Each scenario computes the new offsets a different way. The tool's help lists eight:

| Scenario | New offset |
| --- | --- |
| `--to-earliest` | the partition's earliest offset |
| `--to-latest` | the partition's end: skip everything not yet read |
| `--to-offset N` | N on every partition in scope |
| `--shift-by N` | the current committed offset plus N, "where 'n' can be positive or negative" |
| `--to-current` | the current committed offset (useful with `--export`) |
| `--to-datetime 'YYYY-MM-DDThh:mm:ss.sss'` | the first record at or after that time |
| `--by-duration PnDTnHnMnS` | the first record at or after now minus the duration |
| `--from-file plan.csv` | per partition, from a file |

Try the arithmetic ones, with `--dry-run` so the group stays at 20 read:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --topic events --shift-by -3 --dry-run

GROUP           TOPIC           PARTITION  NEW-OFFSET
replayer        events          0          7
replayer        events          1          7

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --topic events:1 --to-offset 4 --dry-run

GROUP           TOPIC           PARTITION  NEW-OFFSET
replayer        events          1          4

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --topic events --to-offset 50 --dry-run
[2026-11-14 16:58:43,889] WARN New offset (50) is higher than latest offset for topic partition events-0. Value will be set to 10. (org.apache.kafka.tools.GroupOffsetsResetter)
[2026-11-14 16:58:43,891] WARN New offset (50) is higher than latest offset for topic partition events-1. Value will be set to 10. (org.apache.kafka.tools.GroupOffsetsResetter)

GROUP           TOPIC           PARTITION  NEW-OFFSET
replayer        events          0          10
replayer        events          1          10
```


- **`--shift-by -3`**: 10 minus 3 on each partition: replay the last three records of each.
- **`--topic events:1`**: the scope can name partitions, as `topic:0,1,2`. Only partition 1 is in the plan; partition 0 keeps its offset.
- **`--to-offset 50`**: beyond the end. "Out of range offsets will be adjusted to available offset end", so it became 10, and the tool logs a `WARN` line per partition saying so (`New offset (50) is higher than latest offset for topic partition events-0. Value will be set to 10.`). The same clamp applies at the start: shifting below the earliest offset gives the earliest.

`--topic` can be given several times for several topics, and `--all-topics` takes every topic the group has offsets for.

### By time

`--to-datetime` and `--by-duration` ask the broker for the first offset whose timestamp is at or after a time, the same lookup as `kafka-get-offsets.sh --time` in [[first-steps]]:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --topic events --to-datetime 2020-01-01T00:00:00.000 --dry-run

GROUP           TOPIC           PARTITION  NEW-OFFSET
replayer        events          0          0
replayer        events          1          0

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --topic events --by-duration PT1H --dry-run

GROUP           TOPIC           PARTITION  NEW-OFFSET
replayer        events          0          0
replayer        events          1          0

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --topic events --to-datetime 2099-01-01T00:00:00.000 --dry-run

Warn: Partition 0 from topic events is empty. Falling back to latest known offset.

Warn: Partition 1 from topic events is empty. Falling back to latest known offset.

GROUP           TOPIC           PARTITION  NEW-OFFSET
replayer        events          0          10
replayer        events          1          10
```


- **A date before every record** gives the earliest offset; **`PT1H`**, one hour back, does too here, since every record is minutes old.
- **A date after every record** finds no record, and the tool falls back to the end. Its warning says the partition "is empty", which only means no record is that new.

Timestamps are the records' own (`CreateTime` unless the topic uses `LogAppendTime`, [[first-steps]]), so a producer with a wrong clock moves these answers.

### A plan in a file

`--export` prints the plan as CSV in place of the table, and `--from-file` applies such a file, partition by partition. Together they save a group's position before a risky change, or copy it to another group:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --all-topics --to-current --dry-run --export > ~/lab/consumer-groups/replayer.csv

$ cat ~/lab/consumer-groups/replayer.csv
events,0,10
events,1,10

$ printf 'events,0,2\nevents,1,8\n' > ~/lab/consumer-groups/plan.csv

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group replayer --from-file ~/lab/consumer-groups/plan.csv --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
replayer        events          0          2
replayer        events          1          8
```


Each line of the export is `topic,partition,offset` for one group, here `events,0,10` and `events,1,10`, the group's commits at that moment (with several `--group`s, the group comes first). `--from-file` needs no scope: the file is the scope. Restoring the saved position later is `--from-file ~/lab/consumer-groups/replayer.csv --execute`.

## Deleting offsets and groups

Two ways to forget:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete-offsets --group replayer --topic events
Request succeeded for deleting offsets from group replayer.

TOPIC           PARTITION  STATUS         
events          0          Successful     
events          1          Successful     

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group replayer
Deletion of requested consumer groups ('replayer') was successful.

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list
```


`--delete-offsets` reports one `STATUS` row per partition it removed. The final `--list` prints nothing: `replayer` was the only group in this lesson, and it is gone.

- **`--delete-offsets --group G --topic T`**: removes the group's commits for one topic (or `T:partitions`), keeping the group and its other topics. Useful when a group stops reading a topic: otherwise its old offsets would linger, and so would its lag in every dashboard. The broker refuses it for a topic the group's live members are still subscribed to.
- **`--delete --group G`**: removes the group and all its offsets at once, without waiting for `offsets.retention.minutes`. "Manual deletion works only if the group does not have any active members"; with members it fails with `GroupNotEmptyException`. `--group` can be repeated, and `--all-groups` deletes every group.

After a delete, the next consumer in that group is a stranger and starts from `auto.offset.reset`.

```mistakes
- **Running --reset-offsets without --dry-run or --execute in a script.** It plans only, prints a WARN, and from 5.0 will refuse.
- **Resetting while instances run.** The tool refuses; stop them all and check the state is Empty first.
- **Forgetting the scope.** --reset-offsets needs --topic or --all-topics, except with --from-file.
- **Expecting --to-offset to apply per partition.** It sets the same offset on every partition in scope; name partitions with topic:0,1 or use --from-file.
- **Reading the time-reset warning as an empty topic.** It means no record is as new as the time asked for.
- **Leaving offsets for a topic a group no longer reads.** They linger and show as lag; remove them with --delete-offsets.
```

## How others do it

Every messaging system has to answer three questions this module answered for Kafka: how several consumers share the work, how the system knows what has been handled, and whether a consumer can go back. Kafka's answers are whole partitions per member, one committed offset per partition, and rewind at will. The others choose differently. Every source quoted below is the project's or the vendor's own documentation: RabbitMQ's, NATS's, Redpanda's, Pulsar's, Redis's, AWS's and Google Cloud's.

| System | How consumers share the work | How progress is tracked | Going back |
| --- | --- | --- | --- |
| Kafka | consumer group: each partition to one member; parallelism capped by partition count | one committed offset per partition, in `__consumer_offsets` | any time, with `--reset-offsets` or `seek()` |
| Redpanda | the same Kafka consumer groups, with the same clients | `__consumer_offsets`, as Kafka | `rpk group seek`, or the Kafka tools |
| RabbitMQ queues | competing consumers on one queue, "in a round-robin fashion"; prefetch caps unacked messages per consumer | per message: acked messages are removed | no; an acked message is gone (RabbitMQ streams can, [[rabbitmq-compared]]) |
| NATS JetStream | many workers on one durable pull consumer; "one order to one worker" | the consumer's ack floor and redelivery per message | yes: a new consumer from any sequence or time (`DeliverPolicy`) |
| Pulsar | subscription types: exclusive, failover, shared, key_shared | a durable cursor per subscription; individual or cumulative acks | yes: reset the cursor (retention permitting) |
| Redis Streams | consumer group: each entry to one consumer, any consumer | last-delivered ID plus a pending entries list per consumer | yes: `XGROUP SETID` |
| Kinesis (KCL) | one lease per shard, held by one worker; leases in a DynamoDB table | a checkpoint per shard in the lease table | yes, within the stream's retention |
| Amazon SQS | any number of consumers receive from one queue | per message: invisible for the visibility timeout, deleted when done | no |
| Google Pub/Sub | subscribers share one subscription; each subscription gets every message | per message: ack within the ack deadline | yes: seek to a time or snapshot |

What the rows say:

- **Redpanda** implements the Kafka group protocol, so everything in this module, the tools included, works against it unchanged. Its docs, a vendor source, describe the same design: offsets in "a private Redpanda topic" named `__consumer_offsets`, compacted, with a group coordinator that "appends commit requests" to it, and assignment that "is entirely client driven", the classic protocol. Its own CLI has `rpk group list`, `describe` (members and lag), `seek` (the equivalent of `--reset-offsets`), `delete` and `offset-delete`. The docs read for this lesson do not say whether it supports the KIP-848 consumer protocol; [[redpanda-compared]] checks it hands-on.
- **RabbitMQ** queues share work per message, not per partition. Several consumers on one queue get messages "in a round-robin fashion" ([consumers](https://www.rabbitmq.com/docs/consumers)), so adding a consumer always adds capacity, with no partition count to outgrow, but also no order between consumers. Instead of a fetch size, **prefetch** limits how many unacknowledged messages each consumer holds; it is "applied separately to each new consumer on the channel", 0 means unlimited, and "values in the 100 through 300 range usually offer optimal throughput" ([prefetch](https://www.rabbitmq.com/docs/consumer-prefetch), [confirms](https://www.rabbitmq.com/docs/confirms)). Progress is the acks themselves: an acked message is deleted, and when a channel closes "any delivery (message) that was not acked is automatically requeued", the per-message cousin of Kafka reading from the last commit. To get Kafka's one-reader-per-partition behaviour, RabbitMQ has single active consumer: "If the active consumer is cancelled or disconnects, another registered consumer takes its place." The sandbox runs RabbitMQ 4.0.5; the docs also describe 4.3 changes (global prefetch disabled by default, an acknowledgement timeout per quorum queue) that it does not have.
- **NATS JetStream** separates the stream from its consumers. A **durable** consumer has a name, and "the server keeps its position on disk under that name, so a reader resumes where it left off" ([reading back](https://docs.nats.io/learn/jetstream/reading-back)). To share work, several processes bind to the same pull consumer and "the server hands each stored order to exactly one worker" ([worker pool](https://docs.nats.io/learn/jetstream/worker-pool)): no partitions, so no cap on workers. Each message is acked on its own; one left unacked comes back to another worker after `AckWait` (30 s by default), and `MaxAckPending` (1000 by default) caps unacked messages across the whole pool ([pull consumers](https://docs.nats.io/learn/jetstream/pull-consumers)). Where to start is the consumer's deliver policy (`all`, `new`, `last`, `by_start_sequence`, `by_start_time`, ...), fixed at creation ([policies](https://docs.nats.io/learn/jetstream/policies)): to replay, you create another consumer rather than reset one.
- **Pulsar** makes the sharing mode a choice, the subscription type ([concepts](https://pulsar.apache.org/docs/next/concepts-messaging/)). **Exclusive**, the default, "only allows a single consumer to attach". **Failover** picks one active consumer per partition with the rest on standby, the closest to a Kafka group. **Shared** spreads messages over all consumers, with no ordering guarantee. **Key_Shared** spreads them while keeping each key on one consumer. Progress is a durable cursor per subscription, moved by individual acks or, in exclusive and failover, by a cumulative ack, which is Kafka's commit.
- **Redis Streams** consumer groups hand each entry to one consumer, like a queue, while keeping the stream like a log. The group remembers its last delivered ID, and each consumer has a pending entries list of what it was given but has not acknowledged with `XACK` ([XREADGROUP](https://redis.io/docs/latest/commands/xreadgroup/)). A crashed consumer's entries wait there until it or another claims them. The Redis course covers this in its consumer groups module.
- **Kinesis Data Streams** with the Kinesis Client Library works much like a Kafka group with a different coordinator. A **lease** binds a shard to a worker: "Each shard is bound to only one worker by a lease at any given time", and a worker can hold several. Leases and **checkpoints**, "the position of the last successfully processed record in a shard", live in a DynamoDB **lease table**, one per application ([KCL concepts](https://docs.aws.amazon.com/streams/latest/dev/kcl-concepts.html)). As in Kafka, the shard count caps parallelism, and a restarted worker resumes from the checkpoint.
- **Amazon SQS** has no consumer groups at all. Any number of consumers receive from a queue; a received message "remains in the queue but becomes temporarily invisible to other consumers" for the **visibility timeout**, 30 seconds by default, at most 12 hours. The consumer deletes it when done; if it does not, "the message becomes visible again in the queue and can be retrieved by another consumer" ([visibility timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)). Progress is per message and nothing can be replayed. For several independent readers, SNS fans out to one queue each, the equivalent of several Kafka groups.
- **Google Pub/Sub** gets the same two behaviours from subscriptions. A topic "can have multiple subscriptions", each gets the topic's messages, and within one subscription "Pub/Sub tries not to deliver an outstanding message to any other subscriber on the same subscription" ([subscriptions](https://docs.cloud.google.com/pubsub/docs/subscription-overview)). Each message must be acked within the ack deadline, 10 seconds by default, which the client libraries extend automatically ([lease management](https://docs.cloud.google.com/pubsub/docs/lease-management)). Seeking a subscription to a time or a snapshot replays, as far as the subscription keeps messages.

The pattern: Kafka, Redpanda, Kinesis and Pulsar's failover mode give each partition or shard to one reader and track one position per partition, which is cheap and keeps order, but caps parallelism and lets one slow record hold up its partition. RabbitMQ, SQS, NATS JetStream's worker pools, Pulsar's shared mode, Redis groups and Pub/Sub track every message, so any consumer can take any message and a slow one holds up nothing else, at the cost of per-message state and no order across consumers. Kafka 4.2 made share groups, that second style on Kafka itself, production-ready ([[share-groups]]).

When you would pick each, for this problem:

- **Kafka or Redpanda** when order per key matters, several independent groups read the same data, and you want to replay at will.
- **Kinesis** for the same partition-and-checkpoint model as a managed service, accepting the shard limits and DynamoDB beside it.
- **RabbitMQ queues or SQS** for a work queue where each task is independent, the number of workers should follow the load, and nothing needs replaying.
- **NATS JetStream** for a light work queue or a replayable stream in one small server, with per-message acks.
- **Pulsar** when one system must offer both styles, picked per subscription.
- **Pub/Sub** for managed fan-out with per-message acks and seek, on Google Cloud.

## Practice

```quiz
id: mo-dry
question: You run kafka-consumer-groups.sh --reset-offsets --group g --topic t --to-earliest. What happens to the group's offsets?
options:
  - They are set to the earliest offsets
  - text: Nothing; without --execute it is a dry run that prints the plan and a WARN
    correct: true
  - The group is deleted
  - The tool asks for confirmation
explain: Add --dry-run or --execute explicitly; 5.0 will require one.
```

```quiz
id: mo-active
question: Why does --reset-offsets refuse a group whose state is Stable?
options:
  - Stable groups have no offsets
  - text: Its running members would overwrite the new offsets with their own commits
    correct: true
  - The coordinator is busy
  - Only the group leader can reset offsets
explain: Stop every instance, check the group is Empty, then reset.
```

```quiz
id: mo-shift
question: A group is at offset 500 on each partition. You run --shift-by -200 --execute. Where does it continue?
options:
  - text: At 300 on each partition
    correct: true
  - At 200
  - At 700
  - At the earliest offset
explain: --shift-by moves from the current committed offset; below the earliest it is clamped.
```

```quiz
id: mo-delete
question: A group stopped reading the topic legacy months ago but still reads others. Its lag on legacy shows in every dashboard. What removes it without touching the other topics?
options:
  - --delete --group g
  - --reset-offsets --to-latest --all-topics
  - text: --delete-offsets --group g --topic legacy
    correct: true
  - Deleting the topic legacy
explain: --delete removes the whole group; --delete-offsets removes one topic's commits.
```

```quiz
id: mo-others-sqs
question: In Amazon SQS, a consumer receives a message and crashes before deleting it. What happens?
options:
  - The message is lost
  - text: After the visibility timeout it becomes visible again and another consumer can receive it
    correct: true
  - SQS replays the whole queue
  - The message moves to the next consumer at once
explain: SQS tracks each message; Kafka would replay from the group's last commit.
```

```quiz
id: mo-others-closest
question: Which of these behaves most like a Kafka consumer group, with one reader per partition or shard and a checkpoint per partition?
options:
  - A RabbitMQ classic queue with three consumers
  - A Pulsar shared subscription
  - text: The Kinesis Client Library, with a lease and a checkpoint per shard in DynamoDB
    correct: true
  - An SQS queue
explain: Pulsar's failover subscription is the other close match.
```

```task
id: mo-replay
title: Replay the last three records of each partition
goal: |
  The group `auditor` has read all of the topic `trades` (three partitions). A bug was fixed, and the last three records of every partition must be processed again. Move the group back by three on every partition, then run one member of `auditor` that reads exactly those records into `~/lab/consumer-groups/replayed.txt` and stops by itself.
setup: |
  mkdir -p /home/learner/lab/consumer-groups
  rm -f /home/learner/lab/consumer-groups/replayed.txt
  @include shared/reset.sh
  stop_consumers
  drop_group auditor
  fresh_topic trades 3
  seq 1 6 | sed 's/^/x/' | kcat -b localhost:9092 -P -t trades -p 0
  seq 1 6 | sed 's/^/y/' | kcat -b localhost:9092 -P -t trades -p 1
  seq 1 6 | sed 's/^/z/' | kcat -b localhost:9092 -P -t trades -p 2
  /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group auditor --reset-offsets --topic trades --to-latest --execute >/dev/null 2>&1
hints:
  - "`kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group auditor --topic trades --shift-by -3 --execute`"
  - "Then `kafka-console-consumer.sh ... --group auditor --timeout-ms 10000 2>/dev/null > ~/lab/consumer-groups/replayed.txt`"
checks:
  - name: replayed.txt holds the last three records of each partition
    run: sort /home/learner/lab/consumer-groups/replayed.txt | tr '\n' ' '
    expect: "x4 x5 x6 y4 y5 y6 z4 z5 z6"
  - name: auditor is back at the end of every partition
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group auditor 2>/dev/null | awk '$1=="auditor" {print $3, $4, $6}' | sort
    expect: |
      0 6 0
      1 6 0
      2 6 0
    within: 30
solution: |
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group auditor --topic trades --shift-by -3 --execute
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic trades --group auditor --timeout-ms 10000 2>/dev/null > ~/lab/consumer-groups/replayed.txt
```

```task
id: mo-clean
title: Forget one topic, then the whole group
goal: |
  The group `migrator` has offsets on two topics, `old-orders` and `new-orders`, and no members. Remove its offsets for `old-orders` only and check that it still has its `new-orders` offsets. Then save the output of `kafka-consumer-groups.sh --list` to `~/lab/consumer-groups/before.txt`, delete the group `migrator`, and save the list again to `~/lab/consumer-groups/after.txt`.
optional: true
setup: |
  mkdir -p /home/learner/lab/consumer-groups
  rm -f /home/learner/lab/consumer-groups/before.txt /home/learner/lab/consumer-groups/after.txt
  @include shared/reset.sh
  stop_consumers
  drop_group migrator
  fresh_topic old-orders 1
  fresh_topic new-orders 1
  printf 'o1\no2\n' | kcat -b localhost:9092 -P -t old-orders -p 0
  printf 'n1\nn2\n' | kcat -b localhost:9092 -P -t new-orders -p 0
  /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group migrator --reset-offsets --topic old-orders --to-latest --execute >/dev/null 2>&1
  /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group migrator --reset-offsets --topic new-orders --to-latest --execute >/dev/null 2>&1
hints:
  - "`--delete-offsets --group migrator --topic old-orders`"
  - "`--list > ~/lab/consumer-groups/before.txt`, then `--delete --group migrator`, then `--list` again."
checks:
  - name: before.txt lists migrator
    run: grep -cx migrator /home/learner/lab/consumer-groups/before.txt
    expect: "1"
  - name: after.txt does not list migrator
    run: grep -cx migrator /home/learner/lab/consumer-groups/after.txt
    expect: "0"
  - name: the group is gone from the cluster
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list | grep -cx migrator
    expect: "0"
solution: |
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete-offsets --group migrator --topic old-orders
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group migrator
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list > ~/lab/consumer-groups/before.txt
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group migrator
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --list > ~/lab/consumer-groups/after.txt
```
