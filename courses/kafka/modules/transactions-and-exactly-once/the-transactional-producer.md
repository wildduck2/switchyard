---
id: the-transactional-producer
title: The transactional producer
summary: "A transactional producer has a transactional.id and five calls: initTransactions, beginTransaction, send, sendOffsetsToTransaction, and commitTransaction or abortTransaction. Behind them a transaction coordinator keeps each transaction's state in __transaction_state and finishes it by writing COMMIT or ABORT markers into every partition it touched. Commit a transaction with kcat, abort one with a short Java producer you build in the lab, read the markers with kafka-dump-log.sh, decode the coordinator's own log, and run Kafka's transactional copier, a real consume-transform-produce loop in Java."
minutes: 45
objectives:
  - Read a transactional consume-transform-produce loop in Java and say what each call does
  - Follow a transaction through the coordinator from FindCoordinator to the final state
  - Find the `__transaction_state` partition and coordinator for a transactional.id
  - Commit a transaction with kcat, build and run a small Java producer that commits, aborts or leaves a transaction open, and read the data and control batches in the log
  - Decode the coordinator's states with `kafka-dump-log.sh --transaction-log-decoder`
  - Copy a topic exactly once with Kafka's TransactionalMessageCopier
sources:
  - title: "Design: using transactions"
    url: https://kafka.apache.org/44/design/design/#using-transactions
  - title: "KIP-98: Exactly Once Delivery and Transactional Messaging"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-98+-+Exactly+Once+Delivery+and+Transactional+Messaging
  - title: "TransactionalMessageCopier.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/TransactionalMessageCopier.java
  - title: "DumpLogSegments.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/DumpLogSegments.java
  - title: "Broker configs: transaction.state.log.*"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Producer configs: transactional.id, transaction.timeout.ms"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "kcat: transactional producer (changelog)"
    url: https://raw.githubusercontent.com/edenhill/kcat/master/CHANGELOG.md
resources:
  - title: "librdkafka configuration"
    url: https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md
    kind: reference
    note: "The client kcat is built on; its transactional.id and transaction.timeout.ms entries."
---

## The loop in Java

The design page points to "an example of a transactional message copier" ([using transactions](https://kafka.apache.org/44/design/design/#using-transactions)). It ships with Kafka as the class `org.apache.kafka.tools.TransactionalMessageCopier`, used by Kafka's own system tests, and it is the clearest real example of the loop. Here are its two configurations and its loop, shortened from the [4.4.0 source](https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/TransactionalMessageCopier.java) (status printing and option parsing left out). Read it; you run it at the end of the lesson.

```java
// the producer
props.put(ProducerConfig.BOOTSTRAP_SERVERS_CONFIG, brokerList);
props.put(ProducerConfig.TRANSACTIONAL_ID_CONFIG, transactionalId);
props.put(ProducerConfig.KEY_SERIALIZER_CLASS_CONFIG, "org.apache.kafka.common.serialization.StringSerializer");
props.put(ProducerConfig.VALUE_SERIALIZER_CLASS_CONFIG, "org.apache.kafka.common.serialization.StringSerializer");
props.put(ProducerConfig.BATCH_SIZE_CONFIG, "512");
props.put(ProducerConfig.MAX_IN_FLIGHT_REQUESTS_PER_CONNECTION, "5");
props.put(ProducerConfig.TRANSACTION_TIMEOUT_CONFIG, transactionTimeout);
KafkaProducer<String, String> producer = new KafkaProducer<>(props);

// the consumer
props.put(ConsumerConfig.GROUP_ID_CONFIG, consumerGroup);
props.put(ConsumerConfig.ISOLATION_LEVEL_CONFIG, "read_committed");
props.put(ConsumerConfig.MAX_POLL_RECORDS_CONFIG, numMessagesPerTransaction.toString());
props.put(ConsumerConfig.ENABLE_AUTO_COMMIT_CONFIG, "false");
props.put(ConsumerConfig.AUTO_OFFSET_RESET_CONFIG, "earliest");
KafkaConsumer<String, String> consumer = new KafkaConsumer<>(props);

consumer.assign(Set.of(inputPartition));
producer.initTransactions();

while (remainingMessages.get() > 0) {
    ConsumerRecords<String, String> records = consumer.poll(Duration.ofMillis(200));
    if (records.count() > 0) {
        try {
            producer.beginTransaction();
            for (ConsumerRecord<String, String> record : records) {
                producer.send(new ProducerRecord<>(outputTopic, record.partition(), record.key(), record.value()));
            }
            producer.sendOffsetsToTransaction(consumerPositions(consumer), consumer.groupMetadata());
            producer.commitTransaction();
            remainingMessages.getAndAdd(-records.count());
        } catch (ProducerFencedException e) {
            throw new KafkaException("The transactional.id " + transactionalId + " has been claimed by another process", e);
        } catch (KafkaException e) {
            producer.abortTransaction();
            resetToLastCommittedPositions(consumer);
        }
    }
}
```

The producer's settings:

- **`transactional.id`**: the one setting that makes a producer transactional. "The TransactionalId to use for transactional delivery. This enables reliability semantics which span multiple producer sessions" ([producer configs](https://kafka.apache.org/44/configuration/producer-configs/)). It also needs idempotence, which is on by default: a transactional producer is always idempotent, and setting `enable.idempotence=false` beside a `transactional.id` is a configuration error.
- **The serializers**, as in [[producer-basics]].
- **`batch.size=512`** and **`max.in.flight.requests.per.connection=5`**: small batches and five requests in flight, so each transaction spans several produce requests. The source says why: with the default, "each transaction will have only one batch per partition, hence not testing the case with multiple inflights". A copier of your own would keep the defaults.
- **`transaction.timeout.ms`**: how long the coordinator lets a transaction stay open before it aborts it, 60000 (one minute) by default. The fifth lesson uses it.

The consumer's settings are the two the design page requires, "`isolation.level=read_committed` and `enable.auto.commit=false`": the consumer must not read other producers' uncommitted data, and it must not commit offsets on its own, because the producer commits them inside the transaction. `max.poll.records` caps each poll at one transaction's worth, and `auto.offset.reset=earliest` starts a new group at the beginning.

The calls, in order:

- **`consumer.assign(...)`**: read one fixed partition, without group rebalancing. The copier's `--group-mode` uses `subscribe()` instead.
- **`producer.initTransactions()`**: called once, before the first transaction. It finds the coordinator, registers the `transactional.id`, gets a producer ID and epoch, and makes the coordinator finish any transaction a previous instance with the same ID left open. It blocks until that is done.
- **`consumer.poll(...)`**: read up to `max.poll.records` records.
- **`producer.beginTransaction()`**: marks the start of a transaction in the producer only; "the transaction won't begin from the coordinator's perspective until the first record is sent" ([KIP-98](https://cwiki.apache.org/confluence/display/KAFKA/KIP-98+-+Exactly+Once+Delivery+and+Transactional+Messaging)).
- **`producer.send(...)`**: the output records, to the same partition number as the input. They are written to the log at once, marked as transactional.
- **`producer.sendOffsetsToTransaction(offsets, groupMetadata)`**: the consumer's new positions, for its group, written into `__consumer_offsets` as part of this transaction. `consumerPositions()` builds a map from each assigned partition to `consumer.position()`, the offset of the next record to read, which is what a committed offset means. `groupMetadata()` passes the group's ID and generation so the group coordinator can refuse a stale member (the third lesson).
- **`producer.commitTransaction()`**: ends the transaction. It flushes every record not yet sent, then asks the coordinator to commit, and returns when the commit is decided.
- **`ProducerFencedException`**: another producer with the same `transactional.id` has started, so this one must stop. The copier gives up.
- **Any other `KafkaException`**: `abortTransaction()`, then `resetToLastCommittedPositions()`, which reads the group's committed offsets and `seek()`s the consumer back to them, so the aborted records are polled again. This is the explicit reset the design page asks for.

## What the calls do on the wire

KIP-98 lays the protocol out in five steps ([data flow](https://cwiki.apache.org/confluence/display/KAFKA/KIP-98+-+Exactly+Once+Delivery+and+Transactional+Messaging)):

| Step | Request | What happens |
| --- | --- | --- |
| 1 | `FindCoordinator` | any broker tells the producer which broker is the **transaction coordinator** for its `transactional.id` |
| 2 | `InitProducerId` | the coordinator maps the `transactional.id` to a producer ID, bumps its epoch to fence older instances, finishes any open transaction of the ID, and logs it all in `__transaction_state` |
| 3 | `AddPartitionsToTxn` | before the first write to a partition, the partition is added to the transaction, so the coordinator knows where to write markers. The first one starts the transaction's timer |
| 4 | `Produce`, `AddOffsetsToTxn`, `TxnOffsetCommit` | records go to the partition leaders with the producer ID, epoch and sequence numbers; offsets go to the group coordinator, invisible until commit |
| 5 | `EndTxn`, then `WriteTxnMarkers` | the coordinator logs `PrepareCommit` (or `PrepareAbort`), writes a COMMIT (or ABORT) marker into every partition of the transaction, `__consumer_offsets` included, then logs `CompleteCommit` (or `CompleteAbort`) |

Kafka 4.0 changed step 3 for new clients: with the transaction protocol version 2, the broker adds a partition to the transaction itself on the first produce request, so the client no longer sends `AddPartitionsToTxn` ([transaction protocol](https://kafka.apache.org/44/operations/transaction-protocol/)). The third lesson covers that change.

Once the coordinator has logged `PrepareCommit`, the transaction will commit: the markers are written even if the producer dies, and the coordinator retries them until every partition has its marker.

## The coordinator and __transaction_state

The transaction coordinator is not a separate server. Every broker runs one, and each owns some partitions of the internal topic **`__transaction_state`**, the transaction log. A `transactional.id` belongs to partition `abs(hashCode(transactional.id)) % 50`, with Java's `String.hashCode`, and the coordinator for that ID is the leader of that partition. 50 is `transaction.state.log.num.partitions`, which "should not change after deployment" ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)): changing it would move every ID to another partition.

The topic does not exist until a producer first asks for a transaction coordinator:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --list
```

It prints nothing at all. A fresh lesson node has no topics, not even `__consumer_offsets`, which the broker likewise creates the first time a client looks for a group coordinator.

## A transaction from kcat

The console producer has no transaction options, but kcat does: with `-X transactional.id=...`, "messages can now be produced in a single transaction" ([kcat changelog](https://raw.githubusercontent.com/edenhill/kcat/master/CHANGELOG.md)). Any `-X` setting goes to librdkafka, the C client kcat is built on, the same client as the TypeScript client of [[node-clients]].

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments --partitions 1
Created topic payments.

$ printf 'p1\np2\np3\n' | kcat -b localhost:9092 -P -t payments -X transactional.id=payments-app
% Using transactional producer
%4|1794680433.373|GETPID|rdkafka#producer-1| [thrd:main]: Failed to acquire transactional PID from broker TxnCoordinator/1: Broker: Coordinator load in progress: retrying
% Committing transaction
% Transaction successfully committed
```

Each line, all on standard error:

- **`% Using transactional producer`**: kcat saw `transactional.id` and called librdkafka's `init_transactions()`.
- **`%4|1794680433.373|GETPID|rdkafka#producer-1| [thrd:main]: ...`**: a librdkafka log line: level 4 (a warning), the time in seconds since 1970, the facility (`GETPID`, getting a producer ID), the client instance and its thread. `TxnCoordinator/1` is broker 1 in its role as transaction coordinator, and it answered `Coordinator load in progress`. No transactional producer had run on this node, so the broker created `__transaction_state` on this first request, and until it had loaded the topic's partitions it asked the client to retry. librdkafka retried, for about 8 seconds on a fresh node, then got its producer ID. Only the first transactional producer on a node waits; the Java client retries the same way inside `initTransactions()`.
- **`% Committing transaction`**, **`% Transaction successfully committed`**: kcat called `commit_transaction()`, and the coordinator committed.

kcat's changelog says it commits when its input ends and aborts when a signal stops it. The kcat on this node does less: it commits as soon as the records it has read are delivered, even while its input is still open. Feed it `{ printf 'a1\n'; sleep 20; }` and the partition's end offset goes from 0 to 2, `a1` and its COMMIT marker, within a few seconds, while `sleep` still holds the pipe open. So kcat can never hold a transaction open, abort one or be a zombie. It is fine for a transaction that commits at once, which is how this module uses it; for the rest, the next sections build a small Java producer.

The coordinator's topic now exists:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic __transaction_state | head -3
Topic: __transaction_state	TopicId: dIpNthRiSN6tL3epuUJ8EQ	PartitionCount: 50	ReplicationFactor: 1	Configs: compression.type=uncompressed,min.insync.replicas=1,cleanup.policy=compact,segment.bytes=104857600,unclean.leader.election.enable=false
	Topic: __transaction_state	Partition: 0	Leader: 1	Replicas: 1	Isr: 1	Elr: 	LastKnownElr: 
	Topic: __transaction_state	Partition: 1	Leader: 1	Replicas: 1	Isr: 1	Elr: 	LastKnownElr: 
```

`head -3` keeps the topic line and the first two of the 50 partition lines.

- **`PartitionCount: 50`**: `transaction.state.log.num.partitions`.
- **`ReplicationFactor: 1`**: this node's `transaction.state.log.replication.factor=1` in `/etc/kafka/server.properties`. The default is 3, which a one-broker cluster cannot meet; production clusters keep 3 and `transaction.state.log.min.isr=2`, so a transaction's state survives a broker loss.
- **`Configs`**: the settings the broker gave the topic when it created it. **`cleanup.policy=compact`**: only the latest state of each `transactional.id` matters, so old states are compacted away ([[compaction-and-tables]]). **`min.insync.replicas=1`** is this node's `transaction.state.log.min.isr`, **`segment.bytes=104857600`** (100 MiB) is `transaction.state.log.segment.bytes`, **`compression.type=uncompressed`** keeps the records as written, and **`unclean.leader.election.enable=false`** never lets an out-of-sync replica lead, which could lose a decided transaction.
- **`Leader: 1`** on every partition: this node is the coordinator for every transactional ID. `Elr` and `LastKnownElr` are empty, as on every healthy topic ([[first-steps]]).

## Markers in the log

The partition holds the three records and one more:

```console runnable
$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic payments
payments:0:4

$ kafka-dump-log.sh --files /var/lib/kafka/data/payments-0/00000000000000000000.log --print-data-log
Dumping /var/lib/kafka/data/payments-0/00000000000000000000.log
Log starting offset: 0
baseOffset: 0 lastOffset: 2 count: 3 baseSequence: 0 lastSequence: 2 producerId: 0 producerEpoch: 0 partitionLeaderEpoch: 0 isTransactional: true isControl: false deleteHorizonMs: OptionalLong.empty position: 0 CreateTime: 1794680433897 size: 88 magic: 2 compresscodec: none crc: 3916945201 isvalid: true
| offset: 0 CreateTime: 1794680433897 keySize: -1 valueSize: 2 sequence: 0 headerKeys: [] payload: p1
| offset: 1 CreateTime: 1794680433897 keySize: -1 valueSize: 2 sequence: 1 headerKeys: [] payload: p2
| offset: 2 CreateTime: 1794680433897 keySize: -1 valueSize: 2 sequence: 2 headerKeys: [] payload: p3
baseOffset: 3 lastOffset: 3 count: 1 baseSequence: -1 lastSequence: -1 producerId: 0 producerEpoch: 0 partitionLeaderEpoch: 0 isTransactional: true isControl: true deleteHorizonMs: OptionalLong.empty position: 88 CreateTime: 1794680433940 size: 78 magic: 2 compresscodec: none crc: 3363064964 isvalid: true
| offset: 3 CreateTime: 1794680433940 keySize: 4 valueSize: 6 sequence: -1 headerKeys: [] endTxnMarker: COMMIT coordinatorEpoch: 0
```

The end offset is 4 for three records: the fourth offset is the marker. Offsets in a transactional topic have gaps that no consumer ever sees, so "count the offsets" is not "count the records". What the two batches say, beyond the fields [[the-log-on-disk]] covered:

- **The data batch**: `isTransactional: true`, `isControl: false`. It has the producer ID and epoch the coordinator handed out, and sequence numbers, because a transactional producer is idempotent.
- **The control batch**: `isTransactional: true`, `isControl: true`, one record, with sequence `-1` because the broker, not the producer, numbered it. Kafka wrote it, not kcat: the coordinator sent `WriteTxnMarkers` to this partition's leader. It carries the same producer ID, which is how a consumer knows which records it settles. Its `producerEpoch` is 0, the same as the data's: the librdkafka in kcat does not take part in the 4.0 protocol's epoch bump, so its transactions keep one epoch from start to marker. A 4.4 Java producer gets a marker one epoch higher than its data, as the third lesson shows.
- **`endTxnMarker: COMMIT`**: the marker's type, `COMMIT` or `ABORT`. The tool decodes the control record's 4-byte key (`keySize: 4`, a 2-byte version and a 2-byte type) and its 6-byte value (a 2-byte version and the 4-byte coordinator epoch).
- **`coordinatorEpoch: 0`**: the epoch of the coordinator that wrote it. It rises when another broker takes over the `__transaction_state` partition, so a partition leader can refuse markers from a coordinator that has been replaced.

`kafka-dump-log.sh` prints no `payload` for a control record: it is not application data, and no consumer returns it.

## A producer you control

To abort a transaction, hold one open or play a zombie, you need a producer that does what you say when you say it. The `kafka-dev` add-on of this module gives the node `javac`, the Java compiler, so build one. It is the transactional half of the copier's loop, driven from the command line:

```sh runnable
mkdir -p ~/lab/txn
cat > ~/lab/txn/TxnProducer.java <<'EOF'
@include shared/TxnProducer.java
EOF
javac -cp '/opt/kafka/libs/*' -d ~/lab/txn/out ~/lab/txn/TxnProducer.java
```

The block writes the source with a quoted heredoc (`<<'EOF'`, so the shell changes nothing in it) and compiles it:

- **`javac -cp '/opt/kafka/libs/*'`**: compile against every jar in Kafka's `libs` directory, the Kafka client among them. The quotes keep the shell from expanding `*`; Java expands it itself, to every `.jar` in the directory.
- **`-d ~/lab/txn/out`**: write the class file, `TxnProducer.class`, under this directory, which `javac` creates.

The program, line by line:

- **The arguments**: `ID TOPIC ACTION SECONDS VALUE...`. It sends each `VALUE` to `TOPIC` in one transaction of the `transactional.id` `ID`, waits `SECONDS`, then does `ACTION`: `commit`, `abort`, or `hang`.
- **`bootstrap.servers`**, **`transactional.id`** and the two **serializers**: the settings the copier's producer has, without its small batches.
- **`transaction.timeout.ms`**: taken from the Java system property `txn.timeout.ms`, which `java -Dtxn.timeout.ms=15000` sets; 60000, the client's default, without it.
- **`initTransactions()`**: register the ID, get the producer ID and epoch, and finish any transaction an earlier instance left open. It blocks; on a fresh node it waits out the coordinator load, as kcat did. The client has no public call that returns the producer ID or epoch, so the program does not print them; `kafka-transactions.sh describe`, from the third lesson on, does.
- **`beginTransaction()`**, then **`send()`** per value: `send()` only hands the record to the client's buffer and returns, so `sent v` means queued, not written.
- **`flush()`**: block until every record sent so far is acknowledged by the partition leader. After `flushed`, the records are in the log, inside the open transaction.
- **`Thread.sleep(seconds * 1000)`**: the transaction stays open for that long. `0` ends it at once.
- **`commitTransaction()`** or **`abortTransaction()`**: end it, and print what happened.
- **`hang`**: `Runtime.getRuntime().halt(0)` stops the JVM at once, without `close()`, which would abort the open transaction on its way out. The transaction is left open, as a crash leaves it, until `transaction.timeout.ms` or a new instance with the same ID ends it. A `kill -9` while it sleeps does the same.
- **`catch (KafkaException e)`**: a transactional call that fails, a fenced producer in the third lesson, prints `failed:` with the exception's class and message, and the program exits with status 1.

Run it with the jars and the new class on the class path:

- **`java -Xmx128m`**: cap the heap at 128 MB, so the JVM does not size itself to a quarter of the node's memory beside the broker.
- **`-cp "/opt/kafka/libs/*:$HOME/lab/txn/out"`**: Kafka's jars, then the directory with `TxnProducer.class`. Double quotes let the shell put in `$HOME` and still leave `*` to Java.

## An aborted transaction

Write `p4` and `p5` with the same `transactional.id` kcat used, and abort:

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/txn/out" TxnProducer payments-app payments abort 0 p4 p5
initTransactions done for payments-app
sent p4
sent p5
flushed
aborted
```

Those five lines are the program's own `println`s, and the client logged nothing beside them. `initTransactions()` found `payments-app` registered by kcat, with no transaction open, and gave this new instance the same producer ID with a higher epoch. The records went into the log, then the abort:

```console runnable
$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic payments
payments:0:7

$ kafka-dump-log.sh --files /var/lib/kafka/data/payments-0/00000000000000000000.log --print-data-log | grep -E '^\| offset: [3-6] '
| offset: 3 CreateTime: 1794680433940 keySize: 4 valueSize: 6 sequence: -1 headerKeys: [] endTxnMarker: COMMIT coordinatorEpoch: 0
| offset: 4 CreateTime: 1794680439511 keySize: -1 valueSize: 2 sequence: 0 headerKeys: [] payload: p4
| offset: 5 CreateTime: 1794680439520 keySize: -1 valueSize: 2 sequence: 1 headerKeys: [] payload: p5
| offset: 6 CreateTime: 1794680439547 keySize: 4 valueSize: 6 sequence: -1 headerKeys: [] endTxnMarker: ABORT coordinatorEpoch: 0
```

`p4` and `p5` are in the log, at offsets 4 and 5, and stay there until retention removes them: an abort deletes nothing. Their sequence numbers start again at 0, because they belong to a new producer session. The ABORT marker at offset 6 tells every `read_committed` consumer to skip them. A new file appeared beside the segment too:

```console runnable
$ ls /var/lib/kafka/data/payments-0/
00000000000000000000.index	00000000000000000000.txnindex
00000000000000000000.log	leader-epoch-checkpoint
00000000000000000000.timeindex	partition.metadata

$ kafka-dump-log.sh --files /var/lib/kafka/data/payments-0/00000000000000000000.txnindex
Dumping /var/lib/kafka/data/payments-0/00000000000000000000.txnindex
version: 0 producerId: 0 firstOffset: 4 lastOffset: 6 lastStableOffset: 7
```

The **transaction index**, `.txnindex`, lists each aborted transaction in the segment: **`producerId`**, the producer it belongs to; **`firstOffset`**, its first record; **`lastOffset`**, its ABORT marker; and **`lastStableOffset`**, the last stable offset when the abort was written, a term the fourth lesson defines. A broker serving a `read_committed` fetch sends the consumer the aborted ranges in the fetched data, read from this index, so the consumer can drop those records without buffering them ([KIP-98](https://cwiki.apache.org/confluence/display/KAFKA/KIP-98+-+Exactly+Once+Delivery+and+Transactional+Messaging)). The fourth lesson reads the topic both ways.

## The coordinator's log

Each state change of `payments-app` is a record in its partition of `__transaction_state`. Java's `"payments-app".hashCode()` is -480600191, and 480600191 % 50 is 41, so it lives in partition 41. `--transaction-log-decoder` turns the records into JSON:

```console runnable
$ kafka-dump-log.sh --files /var/lib/kafka/data/__transaction_state-41/00000000000000000000.log --transaction-log-decoder | grep -o '"transactionStatus":"[A-Za-z]*"'
"transactionStatus":"Empty"
"transactionStatus":"Ongoing"
"transactionStatus":"PrepareCommit"
"transactionStatus":"CompleteCommit"
"transactionStatus":"Empty"
"transactionStatus":"Ongoing"
"transactionStatus":"PrepareAbort"
"transactionStatus":"CompleteAbort"
```

The first four are kcat's committed transaction, the last four the Java producer's: its registration, its open transaction, and the abort.

The states, in the order a transaction goes through them:

| State | Meaning |
| --- | --- |
| `Empty` | the ID is registered and has a producer ID, with no transaction open: what `InitProducerId` logs |
| `Ongoing` | a transaction is open; logged when its first partition is added, with the partition list |
| `PrepareCommit`, `PrepareAbort` | the outcome is decided and the markers are being written |
| `CompleteCommit`, `CompleteAbort` | every marker is written; the transaction is over |

The value's fields: **`producerId`** and **`producerEpoch`**, the producer the ID maps to; **`transactionTimeoutMs`**, the producer's `transaction.timeout.ms` (librdkafka's default is 60000, as Java's); **`transactionPartitions`**, the partitions to write markers to; and the two timestamps, of the last change and of the transaction's start. The key is the `transactional.id`, which is why compaction keeps only the latest state of each.

## A real consume-transform-produce loop

Kafka ships the copier in its tools jar, so `kafka-run-class.sh` runs it like any other tool. Load 30 orders, then copy them in transactions of 10:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 1
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders-copy --partitions 1
Created topic orders-copy.

$ seq 1 30 | sed 's/^/order-/' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders

$ kafka-run-class.sh org.apache.kafka.tools.TransactionalMessageCopier --broker-list localhost:9092 --input-topic orders --input-partition 0 --output-topic orders-copy --transactional-id orders-copier --consumer-group orders-copier --transaction-size 10 --use-group-metadata 2>/dev/null | tail -n 1
{"transactionalId":"orders-copier","stage":"ShutdownComplete","time":"2026/11/14 18:20:50:609","totalProcessed":30,"consumed":30,"remaining":0}
```

`2>/dev/null` drops the client's log lines, which the tool writes to standard error; the status lines go to standard output.

Its options:

- **`--broker-list`**: the bootstrap servers; this test tool kept the old option name.
- **`--input-topic`**, **`--input-partition`**: the one partition it `assign()`s.
- **`--output-topic`**: where the copies go, to the same partition number.
- **`--transactional-id`**: the producer's `transactional.id`.
- **`--consumer-group`**: the group its offsets are committed under.
- **`--transaction-size 10`**: `max.poll.records`, so at most 10 records per transaction.
- **`--use-group-metadata`**: pass `consumer.groupMetadata()` to `sendOffsetsToTransaction`, the form the design page says to use.

The copier prints a JSON status line on every loop; `tail -n 1` keeps the last, `ShutdownComplete`, with **`totalProcessed`** 30: three committed transactions. Without `--max-messages`, it copies up to the end offset it found at start and exits. The offsets were committed by the transactions:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group orders-copier 2>/dev/null | grep -E 'GROUP|orders'
GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
orders-copier   orders          0          30              30              0               -               -               -

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders-copy
orders-copy:0:33
```

`grep -E 'GROUP|orders'` keeps the header and the group's row, without the blank line `describe` prints first. `CURRENT-OFFSET` 30 came from `sendOffsetsToTransaction`, written with the COMMIT markers; `LOG-END-OFFSET` is 30 too, so `LAG` is 0. `CONSUMER-ID`, `HOST` and `CLIENT-ID` are `-`: the copier has exited, and with `assign()` it never joined the group as a member anyway; the group only stores its offsets. `orders-copy` ends at 33: 30 copies and three COMMIT markers, one per transaction. Run the copier again and it finds nothing left, because its position comes from the committed offset:

```console runnable
$ kafka-run-class.sh org.apache.kafka.tools.TransactionalMessageCopier --broker-list localhost:9092 --input-topic orders --input-partition 0 --output-topic orders-copy --transactional-id orders-copier --consumer-group orders-copier --transaction-size 10 --use-group-metadata 2>/dev/null | tail -n 1
{"transactionalId":"orders-copier","stage":"ShutdownComplete","time":"2026/11/14 18:20:56:089","totalProcessed":0,"consumed":0,"remaining":0}
```

Compare the first lesson's pipe of console tools: the same rerun copied everything twice.

```mistakes
- **Calling `initTransactions()` before every transaction.** It is called once per producer; each call bumps the epoch and finishes the previous transaction.
- **Committing the consumer's offsets with `consumer.commitSync()` in a transactional loop.** They must go through `sendOffsetsToTransaction`, or they are not part of the transaction.
- **Counting records by offsets in a transactional topic.** Every commit or abort adds a marker that takes an offset.
- **Thinking an abort removes the records.** They stay in the log, marked aborted, until retention deletes them.
- **Forgetting to rewind the consumer after an abort.** Its in-memory position has moved on; seek it back to the committed offsets.
```

## Practice

```quiz
id: tp-init
question: What does initTransactions() do when an earlier instance with the same transactional.id left a transaction open?
options:
  - It fails with an error until an operator aborts the transaction
  - It joins the open transaction and continues it
  - text: It bumps the producer epoch and makes the coordinator finish the open transaction before returning
    correct: true
  - Nothing; the open transaction times out on its own
explain: KIP-98 - InitPid bumps the epoch to fence zombies and recovers any incomplete transaction.
```

```quiz
id: tp-coordinator
question: Which broker is the transaction coordinator for transactional.id payments-app?
options:
  - The controller
  - The broker the producer bootstrapped from
  - text: The leader of the __transaction_state partition the ID hashes to
    correct: true
  - The leader of the first partition the transaction writes to
explain: The partition is abs(hashCode(transactional.id)) % transaction.state.log.num.partitions.
```

```quiz
id: tp-offsets
question: A transaction writes 3 records to an empty partition and commits. What is the partition's end offset?
options:
  - "3"
  - text: "4"
    correct: true
  - "6"
  - "2"
explain: The COMMIT marker takes offset 3.
```

```quiz
id: tp-prepare
question: The coordinator has logged PrepareCommit, and the producer then crashes. What happens to the transaction?
options:
  - It is aborted, because the producer did not confirm
  - It stays open until transaction.timeout.ms
  - text: "It commits; the coordinator writes the COMMIT markers without the producer"
    correct: true
  - "It is torn: some partitions commit, some abort"
explain: Once the decision is logged, the coordinator completes it.
```

```task
id: tp-commit-abort
title: One commit, one abort
goal: |
  With kcat and the transactional.id `tp-app`, write `c1`, `c2` and `c3` to the topic `tp-pay` in one committed transaction. Then, with the lesson's `TxnProducer` and the same ID, write `x1` and `x2` in a second transaction and abort it. The setup writes `~/lab/txn/TxnProducer.java` and compiles it into `~/lab/txn/out`, as the lesson did.
setup: |
  @include shared/txn.sh
  build_txn /home/learner/lab/txn
  fresh_topic tp-pay --partitions 1
hints:
  - "`printf 'c1\\nc2\\nc3\\n' | kcat -b localhost:9092 -P -t tp-pay -X transactional.id=tp-app` commits as soon as the records are delivered."
  - "`java -Xmx128m -cp \"/opt/kafka/libs/*:$HOME/lab/txn/out\" TxnProducer tp-app tp-pay abort 0 x1 x2`"
checks:
  - name: the log has a COMMIT marker, then an ABORT marker
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/tp-pay-0/00000000000000000000.log --print-data-log 2>/dev/null | grep -o 'endTxnMarker: [A-Z]*' | uniq
    expect: |
      endTxnMarker: COMMIT
      endTxnMarker: ABORT
    within: 30
  - name: x1 and x2 are in the log, in a transactional batch
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/tp-pay-0/00000000000000000000.log --print-data-log 2>/dev/null | grep -oE 'payload: x[12]$'
    expect: |
      payload: x1
      payload: x2
  - name: a read_committed consumer sees only c1, c2, c3
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic tp-pay --from-beginning --isolation-level read_committed --timeout-ms 8000 2>/dev/null
    expect: |
      c1
      c2
      c3
solution: |
  printf 'c1\nc2\nc3\n' | kcat -b localhost:9092 -P -t tp-pay -X transactional.id=tp-app
  java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/txn/out" TxnProducer tp-app tp-pay abort 0 x1 x2
```

```task
id: tp-copy
title: Copy a topic exactly once
goal: |
  The topic `tp-orders` holds 20 records. Copy them into `tp-orders-copy` with Kafka's `TransactionalMessageCopier`, in transactions of 5, with the transactional.id `tp-copier` and the consumer group `tp-copier`, so that the group's committed offset is 20 when it is done.
setup: |
  @include shared/txn.sh
  fresh_topic tp-orders --partitions 1
  fresh_topic tp-orders-copy --partitions 1
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group tp-copier >/dev/null 2>&1 || true
  seq 1 20 | sed 's/^/order-/' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic tp-orders
hints:
  - "`kafka-run-class.sh org.apache.kafka.tools.TransactionalMessageCopier --broker-list localhost:9092 --input-topic tp-orders --input-partition 0 ...`"
  - "`--transaction-size 5 --use-group-metadata`, and pipe it to `tail -n 1` to see only its last status line."
checks:
  - name: the group tp-copier committed offset 20 on tp-orders
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group tp-copier 2>/dev/null | awk '$2 == "tp-orders" {print $4}'
    expect: "20"
    within: 30
  - name: tp-orders-copy has 20 orders for a read_committed reader, each once
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic tp-orders-copy --from-beginning --isolation-level read_committed --timeout-ms 8000 2>/dev/null | sort | uniq -c | awk '{print $1}' | sort | uniq -c | awk '{print $2 "x" $1}'
    expect: "1x20"
  - name: tp-orders-copy holds commit markers
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/tp-orders-copy-0/00000000000000000000.log --print-data-log 2>/dev/null | grep -c 'endTxnMarker: COMMIT'
    match: '[1-9][0-9]*'
solution: |
  kafka-run-class.sh org.apache.kafka.tools.TransactionalMessageCopier --broker-list localhost:9092 --input-topic tp-orders --input-partition 0 --output-topic tp-orders-copy --transactional-id tp-copier --consumer-group tp-copier --transaction-size 5 --use-group-metadata 2>/dev/null | tail -n 1
```
