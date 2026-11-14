---
id: committing-offsets
title: Committing offsets
summary: "A commit stores a group's position for a partition with the group's coordinator, which writes it as a record to the compacted internal topic __consumer_offsets. The consumer commits by itself every auto.commit.interval.ms and on close, or the program commits with commitSync and commitAsync after it has done its work. When to commit decides whether a crash loses records or reads them twice, and auto.offset.reset decides where a group with no commit starts."
minutes: 40
objectives:
  - Say what a commit is, where it is stored, and which broker stores it
  - Explain `enable.auto.commit` and `auto.commit.interval.ms`, and show a crash before a commit reading records again
  - Read a commit loop with `commitSync` and `commitAsync`, and place the commit for at-most-once and at-least-once
  - Read commit records in `__consumer_offsets` with the offsets formatter
  - Predict where a group starts with `auto.offset.reset` set to `latest`, `earliest`, `by_duration` or `none`, and how long its offsets are kept
sources:
  - title: "KafkaConsumer (Javadoc): offsets, automatic commits, manual offset control"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/KafkaConsumer.html
  - title: "Design: message delivery semantics"
    url: https://kafka.apache.org/44/design/design/
  - title: "Consumer configs"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "Broker configs (offsets.retention.minutes, offsets.topic.num.partitions)"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Basic Kafka operations: modifying topics (auto.offset.reset and new partitions)"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "OffsetsMessageFormatter.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/OffsetsMessageFormatter.java
---

## What a commit is

A commit is the consumer telling its group's coordinator "for this group, partition 0 of `shipments` continues at offset 3". The coordinator stores it, and from then on any member of the group that is given partition 0, after a restart or a rebalance, starts at 3. That is the only thing a commit does. It does not delete records, and it does not tell the producer anything.

Where it is stored: the design page says it plainly, "The consumer's position is stored as a message in an internal topic". The topic is `__consumer_offsets`, which the broker creates the first time a client looks for a group's coordinator. Every commit is a record in it, keyed by group, topic and partition, with the offset as the value.

Two broker settings shape the topic: `offsets.topic.num.partitions` (50), which "should not change after deployment", and `offsets.topic.replication.factor` (3). It is compacted, and you will look inside it below.

Each group lives in one of the 50 partitions, picked by hashing the group id, and **the leader of that partition is the group's coordinator**. That is how load spreads: different groups' commits and heartbeats go to different brokers. Never add partitions to `__consumer_offsets`; the operations guide warns that doing so "can break coordinator mapping logic".

## Automatic commits

By default the consumer commits for you:

| Setting | Default | Meaning |
| --- | --- | --- |
| `enable.auto.commit` | true | "If true the consumer's offset will be periodically committed in the background." |
| `auto.commit.interval.ms` | 5000 | "The frequency in milliseconds that the consumer offsets are auto-committed to Kafka" |

The consumer commits its position, the next offset after what `poll()` returned, at most every five seconds, during calls to `poll()`, and once more on `close()`. So a consumer that crashes loses up to five seconds of commits, and whoever takes over reads those records again.

See it happen. One partition, a consumer whose interval is a minute, killed with `kill -9` before that minute is up, so it never gets to commit or close:

```console runnable
$ mkdir -p ~/lab/consumer-groups

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic shipments --partitions 1
Created topic shipments.

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shipments --group shipper --command-property auto.commit.interval.ms=60000 --timeout-ms 60000 > ~/lab/consumer-groups/shipped.txt 2>/dev/null &

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group shipper --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ printf 'box-1\nbox-2\nbox-3\n' | kcat -b localhost:9092 -P -t shipments

$ w=0; until [ "$(wc -l < ~/lab/consumer-groups/shipped.txt)" -eq 3 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done; cat ~/lab/consumer-groups/shipped.txt
box-1
box-2
box-3

$ kill -9 $!
```


The consumer joined, the three records arrived and it printed them (the console consumer flushes after every record, so the file shows them at once), and then it died. `$!` is the process id of the last command started with `&`; `kill -9` sends SIGKILL, which no program can catch, the nearest thing to pulling the plug.

It never committed, and it never said goodbye either. A consumer that closes leaves the group at once; one that is killed stays a member, holding partition 0, until its heartbeats have been missing for `session.timeout.ms`, 45 seconds. Watch the coordinator give up on it:

```console runnable
$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group shipper --state 2>/dev/null | grep -Eq 'Empty +0$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done; echo gone
gone
/home/learner/.redcap.sh: line 35:   599 Killed                     kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shipments --group shipper --command-property auto.commit.interval.ms=60000 --timeout-ms 60000 > ~/lab/consumer-groups/shipped.txt 2> /dev/null
```


The loop ends when the group is `Empty` with 0 members, about 45 seconds after the kill. The line after `gone` is the shell reporting, at its next chance, that the background job was killed: process 599, with the command it ran. In your terminal it reads like `[1]+  Killed  kafka-console-consumer.sh ...`, and it may show up at a later prompt instead. Now start a new member of the same group, with `--from-beginning` so that a group without a commit starts at the first record:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shipments --group shipper --from-beginning --timeout-ms 10000 2>/dev/null
box-1
box-2
box-3
```

All three again. If `box-1` had been "ship a parcel", it would have shipped twice. This run stopped normally, closed, and committed offset 3; a third run would read nothing.

Two lessons in that. First, automatic commits give **at-least-once** delivery, but only on a condition the Javadoc spells out: "you must consume all data returned from each call to poll(Duration) before any subsequent calls, or before closing the consumer", since the next `poll()` may commit everything the last one returned. Second, the window of duplicates is the commit interval: shorter means fewer duplicates after a crash and more commit records.

## Committing by hand

With `enable.auto.commit=false`, nothing is committed unless the program asks. The Java client has two calls:

- **`commitSync()`**: "a synchronous commit and will block until either the commit succeeds, an unrecoverable error is encountered (in which case it is thrown to the caller), or the timeout specified by default.api.timeout.ms expires". It retries what can be retried. Simple and safe, but each call waits a round trip.
- **`commitAsync(callback)`**: "an asynchronous call and will not block. Any errors encountered are either passed to the callback (if provided) or discarded." Commits are sent in order, and they are "guaranteed to complete before a subsequent call to commitSync() ... returns".

Both commit what the last `poll()` returned, or take a map of exact offsets. A common shape uses both: async in the loop, where a failed commit will be covered by the next one, and sync once at the end, where there is no next one:

```java
props.setProperty("enable.auto.commit", "false");
KafkaConsumer<String, String> consumer = new KafkaConsumer<>(props);
consumer.subscribe(List.of("shipments"));
try {
    while (running) {
        ConsumerRecords<String, String> records = consumer.poll(Duration.ofMillis(100));
        for (ConsumerRecord<String, String> record : records) {
            ship(record.value());
        }
        consumer.commitAsync((offsets, error) -> {
            if (error != null) log.warn("commit failed for {}", offsets, error);
        });
    }
} finally {
    try {
        consumer.commitSync();
    } finally {
        consumer.close();
    }
}
```

- **`enable.auto.commit=false`**: the program owns every commit.
- **`ship(...)` before the commit**: the records are handled first, then their offsets are committed. A crash between the two reads them again: at-least-once.
- **`commitAsync` with a callback**: does not slow the loop; the callback logs a failure rather than hiding it.
- **`commitSync()` in `finally`**: the last commit before leaving must not be lost, so it waits for it.
- **`close()`**: leaves the group.

To commit finer than "everything the poll returned", pass offsets. The Javadoc's example commits partition by partition with `consumer.commitSync(Collections.singletonMap(partition, records.nextOffsets().get(partition)))`, and adds a rule worth learning by heart: "The committed offset should always be the offset of the next message that your application will read." Committing `record.offset()` rather than `record.offset() + 1` reads the last record again after every restart.

## Where the commit goes decides the guarantee

The design page lays out the choices for a consumer that reads, processes and saves its position:

- **Commit, then process**: "there is a possibility that the consumer process crashes after saving its position but before saving the output of its message processing". The next owner skips those records: **at-most-once**. Records may be lost, never repeated.
- **Process, then commit**: "there is a possibility that the consumer process crashes after processing messages but before saving its position". The next owner repeats them: **at-least-once**. Records are never lost, but may be repeated.

Kafka's default is at-least-once, and the usual way to live with repeats is to make processing idempotent: "In many cases messages have a primary key and so the updates are idempotent (receiving the same message twice just overwrites a record with another copy of itself)." [[consumer-patterns]] builds idempotent consumers. Exactly-once, where the commit and the output happen together or not at all, needs the output to go to Kafka in a transaction ([[transactions-and-exactly-once]]) or the offset to be stored with the output in the same database.

## Reading the commits

The groups above have committed, so `__consumer_offsets` exists now:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic __consumer_offsets | head -1
Topic: __consumer_offsets	TopicId: Tr4ef3BGSOmYGG6WluTALg	PartitionCount: 50	ReplicationFactor: 1	Configs: compression.type=producer,min.insync.replicas=1,cleanup.policy=compact,segment.bytes=104857600
```


- **`PartitionCount: 50`**: from the broker setting `offsets.topic.num.partitions` (50), which "should not change after deployment".
- **`ReplicationFactor: 1`**: one broker here. In a cluster it is `offsets.topic.replication.factor`, 3 by default; the lab's single node lowers it, since a topic cannot have more replicas than brokers.
- **`compression.type=producer`** and **`segment.bytes=104857600`**: set by the broker when it created the topic, from `offsets.topic.compression.codec` (none) and `offsets.topic.segment.bytes` (100 MiB), smaller segments than the 1 GiB default so compaction can work on them sooner. `min.insync.replicas=1` is the cluster-wide setting every topic on this node shows.
- **`cleanup.policy=compact`**: the log keeps only the newest record for each key ([[compaction-and-tables]]). A group that commits every five seconds for a year adds millions of records, but only the latest offset per group, topic and partition survives, which is all anyone needs.

`__consumer_offsets` is a topic, so the console consumer can read it. Its records are binary; the offsets formatter decodes the commit records. Read the topic from the beginning:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic __consumer_offsets --from-beginning --formatter org.apache.kafka.tools.consumer.OffsetsMessageFormatter --command-property exclude.internal.topics=false --timeout-ms 5000 2>/dev/null | grep -o '"group":"shipper"[^}]*}}[^}]*}'
"group":"shipper","topic":"shipments","partition":0}},"value":{"version":4,"data":{"offset":3,"leaderEpoch":0,"metadata":"","commitTimestamp":1794672102292,"topicId":"EeEDmSROQRO3HmPNXnRZ1g"}
"group":"shipper","topic":"shipments","partition":0}},"value":{"version":4,"data":{"offset":3,"leaderEpoch":0,"metadata":"","commitTimestamp":1794672107272,"topicId":"EeEDmSROQRO3HmPNXnRZ1g"}
"group":"shipper","topic":"shipments","partition":0}},"value":{"version":4,"data":{"offset":3,"leaderEpoch":0,"metadata":"","commitTimestamp":1794672107706,"topicId":"EeEDmSROQRO3HmPNXnRZ1g"}
```


- **`--formatter org.apache.kafka.tools.consumer.OffsetsMessageFormatter`**: replaces the default formatter with one that decodes commit records into JSON and skips everything else in the topic (group membership records, for example).
- **`--command-property exclude.internal.topics=false`**: the formatter's documentation asks for it; it lets a consumer subscribe to internal topics by pattern too.
- **No `--group`**: the console consumer makes up a group of its own and does not commit, so reading the commits adds none.
- **`grep -o`**: keeps only the `shipper` record, from its group to the end of its value.

The key holds `group`, `topic` and `partition`; the value, in its format `version` 4, holds the `offset` (3, the next to read), the `leaderEpoch` of the partition at the time, any `metadata` string the program passed with the commit (empty here), `commitTimestamp` in Unix milliseconds, and the `topicId` of `shipments`, so a commit can be told from one for an older topic of the same name.

There are three records, all for offset 3, and none from the consumer that was killed. They all come from the second run, which waited 10 seconds for more records: the auto-commit fired during its `poll()` calls 5 seconds in and again 10 seconds in (the timestamps are 4980 ms apart), and `close()` committed once more 434 ms later. The classic consumer commits on every interval even when the offset has not moved. One record per commit; compaction will eventually leave only the newest per key.

Reading this topic is for learning and for debugging. To look at a group's offsets day to day, `kafka-consumer-groups.sh --describe` (the next lesson) asks the coordinator directly.

## Where a group starts: auto.offset.reset

A commit answers "where was I?" when there is one. When there is not, a brand-new group or a partition it never committed for, the consumer uses `auto.offset.reset`. It also applies when "the current offset does not exist any more on the server (e.g. because that data has been deleted)", such as a commit older than the topic's retention.

| Value | Where it starts |
| --- | --- |
| `latest` (default) | "automatically reset the offset to the latest offset": only records written from now on |
| `earliest` | "automatically reset the offset to the earliest offset": everything the topic still holds |
| `by_duration:<duration>` | the first record at or after now minus the duration, written in ISO 8601 such as `PT1H` |
| `none` | "throw exception to the consumer if no previous offset is found for the consumer's group" |

The console consumer's `--from-beginning` is just `auto.offset.reset=earliest`, and it refuses to be combined with a different value. Try `none` on a group that has never committed:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shipments --group strict --command-property auto.offset.reset=none --timeout-ms 10000
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
[2026-11-14 16:02:15,725] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.clients.consumer.NoOffsetForPartitionException: Undefined offset with no reset policy for partitions: [shipments-0]
	at org.apache.kafka.clients.consumer.internals.SubscriptionState.resetInitializingPositions(SubscriptionState.java:893)
	at org.apache.kafka.clients.consumer.internals.SubscriptionState.resetInitializingPositions(SubscriptionState.java:897)
	at org.apache.kafka.clients.consumer.internals.ClassicKafkaConsumer.updateFetchPositions(ClassicKafkaConsumer.java:1222)
	at org.apache.kafka.clients.consumer.internals.ClassicKafkaConsumer.updateAssignmentMetadataIfNeeded(ClassicKafkaConsumer.java:700)
	at org.apache.kafka.clients.consumer.internals.ClassicKafkaConsumer.poll(ClassicKafkaConsumer.java:660)
	at org.apache.kafka.clients.consumer.internals.ClassicKafkaConsumer.poll(ClassicKafkaConsumer.java:641)
	at org.apache.kafka.clients.consumer.KafkaConsumer.poll(KafkaConsumer.java:920)
	at org.apache.kafka.tools.consumer.ConsoleConsumer$ConsumerWrapper.receive(ConsoleConsumer.java:214)
	at org.apache.kafka.tools.consumer.ConsoleConsumer.process(ConsoleConsumer.java:109)
	at org.apache.kafka.tools.consumer.ConsoleConsumer.run(ConsoleConsumer.java:81)
	at org.apache.kafka.tools.consumer.ConsoleConsumer.main(ConsoleConsumer.java:62)
Processed a total of 0 messages
```


Without `2>/dev/null` everything the tool writes to standard error shows. First the KIP-848 notice every console consumer prints. Then the failure: `poll()` threw `NoOffsetForPartitionException: Undefined offset with no reset policy for partitions: [shipments-0]`, the console consumer logged it as `ERROR Error processing message, terminating consumer process`, printed the Java stack trace (`ClassicKafkaConsumer` in it confirms the classic protocol), and exited after `Processed a total of 0 messages`. It did not wait for `--timeout-ms`: the error came on the first `poll()` after the group assigned `shipments-0`.

`none` makes a missing commit an error, for consumers that must never silently start somewhere: the program catches `NoOffsetForPartitionException` and decides. And `by_duration`, for a group that should start with the last hour:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic shipments --group recent --command-property auto.offset.reset=by_duration:PT1H --timeout-ms 10000 2>/dev/null
box-1
box-2
box-3
```

All three were written in the last hour. A group with a commit ignores `auto.offset.reset` completely; only a group without one uses it, which is the mistake [[first-steps]] warned about with `--from-beginning`.

One case catches `latest` out: adding partitions to a topic. The consumer config page warns that "increasing a topic's partition count while this config is set to latest may cause silent message loss": a producer can write to a new partition before the group notices it, and `latest` then starts after those records. The page recommends `by_duration` sized to how long discovery takes: about the heartbeat interval with the consumer protocol (`by_duration:PT5S`), or `metadata.max.age.ms` (5 minutes) with the classic one.

## How long commits are kept

Committed offsets do not last for ever. The broker's `offsets.retention.minutes` is 10080, seven days, and it runs from when "the consumer group loses all its consumers (i.e. becomes empty)". A group that stops for more than a week loses its offsets, and when it comes back it starts from `auto.offset.reset`. Deleting a group, or a topic, removes its offsets at once.

```mistakes
- **Committing before the work is done and calling it safe.** That is at-most-once; a crash loses the records.
- **Committing record.offset() instead of record.offset() + 1.** The committed offset is the next one to read.
- **Starting the next poll() before handling everything the last one returned, with auto-commit on.** The next poll may commit records you never handled.
- **Ignoring commitAsync failures.** Without a callback they are discarded silently.
- **Expecting auto.offset.reset to apply to a group that has committed.** It applies only when there is no valid commit.
- **Leaving a group stopped for over a week.** Its offsets expire after offsets.retention.minutes and it restarts from auto.offset.reset.
- **Adding partitions to __consumer_offsets.** It breaks which broker coordinates which group.
```

## Practice

```quiz
id: co-where
question: Where does Kafka keep a consumer group's committed offsets?
options:
  - In a file in the consumer's working directory
  - In ZooKeeper
  - text: As records in the compacted internal topic __consumer_offsets, written by the group's coordinator
    correct: true
  - In the partition's index file
explain: The coordinator is the leader of the __consumer_offsets partition the group id hashes to.
```

```quiz
id: co-auto-window
question: With enable.auto.commit=true and auto.commit.interval.ms=5000, a consumer is killed with SIGKILL. What can the next owner of its partitions see?
options:
  - Nothing is lost and nothing repeats
  - text: Up to about five seconds of records it had already handled, read again
    correct: true
  - The records since the last commit are lost
  - Every record from the beginning
explain: The commit lags the position by up to the interval; a crash reads that gap again.
```

```quiz
id: co-order
question: A consumer commits offsets right after poll() returns, then processes the records. Which guarantee does it give?
options:
  - At-least-once
  - Exactly-once
  - text: At-most-once
    correct: true
  - None at all
explain: A crash after the commit but before processing skips those records.
```

```quiz
id: co-reset
question: A group committed offset 120 on a partition a month ago and has not run since. Its consumer has auto.offset.reset=earliest. Where does it start today?
options:
  - At 120
  - text: At the earliest offset the partition holds, since the commit expired after offsets.retention.minutes
    correct: true
  - At the latest offset
  - It throws an exception
explain: Offsets of an empty group are kept seven days by default; without a commit, auto.offset.reset applies.
```

```quiz
id: co-commitsync
question: Why does the common loop use commitAsync inside the loop and commitSync before close()?
options:
  - commitAsync is the only call allowed inside poll loops
  - text: Async commits keep the loop fast, and a lost one is covered by the next; the last commit has no next one, so it waits
    correct: true
  - commitSync is faster
  - commitAsync does not work after the last poll()
explain: commitSync blocks and retries; commitAsync reports errors only to its callback.
```

```task
id: co-two-runs
title: Pick up where the last run stopped
goal: |
  The topic `invoices` has one partition holding `i1` to `i10`. Using the group `invoicer` both times, read the first four records into `~/lab/consumer-groups/part1.txt`, then, in a second run that starts from the group's commit (not from a partition and offset you name), read the rest into `~/lab/consumer-groups/part2.txt`. Both runs must stop by themselves.
setup: |
  mkdir -p /home/learner/lab/consumer-groups
  rm -f /home/learner/lab/consumer-groups/part1.txt /home/learner/lab/consumer-groups/part2.txt
  @include shared/reset.sh
  stop_consumers
  drop_group invoicer
  fresh_topic invoices 1
  seq 1 10 | sed 's/^/i/' | kcat -b localhost:9092 -P -t invoices -p 0
hints:
  - "First run: `--group invoicer --from-beginning --max-messages 4`. The console consumer commits exactly what it printed."
  - "Second run: the same group with `--timeout-ms 10000`; the commit, not `--from-beginning`, decides where it starts."
checks:
  - name: part1.txt holds i1 to i4
    run: tr '\n' ' ' < /home/learner/lab/consumer-groups/part1.txt
    expect: "i1 i2 i3 i4"
  - name: part2.txt holds i5 to i10
    run: tr '\n' ' ' < /home/learner/lab/consumer-groups/part2.txt
    expect: "i5 i6 i7 i8 i9 i10"
  - name: invoicer has committed offset 10
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group invoicer 2>/dev/null | awk '$1=="invoicer" {print $2, $3, $4}'
    expect: "invoices 0 10"
    within: 30
solution: |
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic invoices --group invoicer --from-beginning --max-messages 4 --timeout-ms 10000 2>/dev/null > ~/lab/consumer-groups/part1.txt
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic invoices --group invoicer --timeout-ms 10000 2>/dev/null > ~/lab/consumer-groups/part2.txt
```
