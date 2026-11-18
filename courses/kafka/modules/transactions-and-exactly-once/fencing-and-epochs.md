---
id: fencing-and-epochs
title: Fencing, epochs and the 4.0 protocol
summary: "A transactional.id names one logical producer across restarts. Each time a producer registers it, the coordinator bumps the epoch, and every broker refuses the older epoch, so a paused or partitioned old instance, a zombie, cannot commit after its replacement started. See a zombie fenced with two instances of a small Java producer, see how consumer group metadata fences a stale consumer, and see the Kafka 4.0 protocol, KIP-890, bump the epoch on every transaction to close the holes that let a late request slip into the wrong transaction."
minutes: 40
objectives:
  - Explain what a zombie producer is and how the producer epoch fences it
  - Fence a running producer by starting a second one with the same transactional.id
  - Choose transactional.ids for a consumer-group application, using the group metadata fencing of KIP-447
  - Explain what KIP-890 changed in 4.0, read the transaction.version feature, and see the epoch bump in the log
  - Sort the transactional producer's errors into the categories the design page defines
sources:
  - title: "Design: using transactions"
    url: https://kafka.apache.org/44/design/design/#using-transactions
  - title: "Operations: transaction protocol"
    url: https://kafka.apache.org/44/operations/transaction-protocol/
  - title: "KIP-890: Transactions Server-Side Defense"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-890:+Transactions+Server-Side+Defense
  - title: "KIP-447: Producer scalability for exactly once semantics"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-447%3A+Producer+scalability+for+exactly+once+semantics
  - title: "KIP-98: Exactly Once Delivery and Transactional Messaging"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-98+-+Exactly+Once+Delivery+and+Transactional+Messaging
  - title: "KIP-1050: Consistent error handling for Transactions"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1050%3A+Consistent+error+handling+for+Transactions
  - title: "Broker configs: transaction.partition.verification.enable"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "librdkafka configuration: transactional.id"
    url: https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md
resources:
  - title: "Jepsen: Bufstream 0.1.0 (section 5.1, the misleading ProducerFencedException)"
    url: https://jepsen.io/analyses/bufstream-0.1.0
    kind: article
    note: "How a transaction timeout reported itself as a fenced producer in the 3.8 Java client."
---

## Zombies

A **zombie** is an instance of an application that everyone thinks is dead but is not. A long garbage-collection pause, a VM migration or a network partition stops it for longer than the timeouts; the system starts a replacement, which takes over its work; then the old one wakes up and carries on from where it was, in the middle of a transaction. If both could commit, the same input would be processed twice, and exactly-once would be gone.

Kafka's answer is the `transactional.id` plus an **epoch**. KIP-98: the `InitProducerId` request "bumps up the epoch of the PID, so that the any previous zombie instance of the producer is fenced off and cannot move forward with its transaction" ([KIP-98](https://cwiki.apache.org/confluence/display/KAFKA/KIP-98+-+Exactly+Once+Delivery+and+Transactional+Messaging)). The producer ID stays the same for the `transactional.id`; the epoch, a 16-bit number beside it, rises each time a new instance calls `initTransactions()`. The coordinator and every partition leader keep the latest epoch they have seen for the producer ID and refuse a request that carries an older one.

So the replacement does two things when it starts, before it writes anything: it fences the old instance, and it makes the coordinator finish the old instance's open transaction, an abort if it was still open. librdkafka's docs put both in one sentence: the producer can "guarantee that transactions corresponding to earlier instances of the same producer have been finalized prior to starting any new transactions, and that any zombie instances are fenced off" ([librdkafka configuration](https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md)).

## Fence a producer

kcat commits as soon as its records are delivered, so it can never be the instance caught in the middle of a transaction. Build the small Java producer of the second lesson again, since every lesson starts with an empty `~/lab`:

```sh runnable
mkdir -p ~/lab/txn
cat > ~/lab/txn/TxnProducer.java <<'EOF'
@include shared/TxnProducer.java
EOF
javac -cp '/opt/kafka/libs/*' -d ~/lab/txn/out ~/lab/txn/TxnProducer.java
```

Its arguments are `ID TOPIC ACTION SECONDS VALUE...`: it sends the values in one transaction, waits `SECONDS`, then commits, aborts or exits with the transaction open (`hang`). The second lesson reads it line by line.

Start a first instance, `A`, with the ID `ledger-app`. It writes `a1`, then pauses for 20 seconds in the middle of its transaction before it commits, like an instance stuck in a long garbage collection. It runs in the background, with its output in a file:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic ledger --partitions 1
Created topic ledger.

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/txn/out" TxnProducer ledger-app ledger commit 20 a1 > ~/lab/txn/a.out 2>&1 &

$ i=0; until grep -qx flushed ~/lab/txn/a.out || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; cat ~/lab/txn/a.out
initTransactions done for ledger-app
sent a1
flushed

$ kafka-transactions.sh --bootstrap-server localhost:9092 describe --transactional-id ledger-app
CoordinatorId	TransactionalId	ProducerId	ProducerEpoch	TransactionState	TransactionTimeoutMs	CurrentTransactionStartTimeMs	TransactionDurationMs	TopicPartitions	
1            	ledger-app     	0         	0            	Ongoing         	60000               	1794680470914                	2521                 	ledger-0       	
```

- **`> ~/lab/txn/a.out 2>&1 &`**: run `A` in the background, its output and errors in a file. An interactive shell may also print a job number and a process id, such as `[1] 4242`; the capture above has none, and the numbers vary.
- **The `until` loop** checks once a second whether `A` has printed `flushed`, the line it prints once `a1` is in the partition, so the next step does not race it. It gives up after 60 seconds, enough for the coordinator load of a fresh node, and `cat` then shows how far `A` got.
- **`kafka-transactions.sh describe`** asks the coordinator about one `transactional.id`. The fifth lesson reads every column; here, `ProducerId` 0, the first producer ID this node handed out, `ProducerEpoch` 0, a new ID's first epoch, and `TransactionState` `Ongoing`, with `ledger-0` in the transaction. `TransactionDurationMs` is how long the transaction has been open, about 2.5 seconds at this point; it varies with how fast the loop saw `flushed`.

Now start `B` with the same ID, as a replacement would. It writes `b1` and commits at once:

```console runnable
$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/txn/out" TxnProducer ledger-app ledger commit 0 b1
initTransactions done for ledger-app
sent b1
flushed
committed

$ kafka-transactions.sh --bootstrap-server localhost:9092 describe --transactional-id ledger-app
CoordinatorId	TransactionalId	ProducerId	ProducerEpoch	TransactionState	TransactionTimeoutMs	CurrentTransactionStartTimeMs	TransactionDurationMs	TopicPartitions	
1            	ledger-app     	0         	3            	CompleteCommit  	60000               	1794680474863                	1066                 	               	
```

`B` printed the same lines as `A`, then `committed`. Its `initTransactions()` returned only after the coordinator had aborted `A`'s open transaction, so `B` began from a clean state. The producer ID is still 0, because the ID still names the same logical producer, but the epoch went from 0 to 3. With the 4.0 protocol, described below, every end of a transaction raises the epoch by one, so `B`'s commit made the last step, from 2 to 3, and `b1` was written under epoch 2. The other two steps came from `B`'s registration: one to fence `A` and abort its transaction, one to hand `B` an epoch of its own. Every one of them is higher than `A`'s 0. The state is `CompleteCommit`, and `TopicPartitions` is empty: the transaction is over and no partition is waiting for a marker.

When `A` wakes up, it tries to commit with its old epoch. `wait` waits for the background job to end:

```console runnable
$ wait; cat ~/lab/txn/a.out
initTransactions done for ledger-app
sent a1
flushed
failed: ProducerFencedException: There is a newer producer with the same transactionalId which fences the current one.
```

`A`'s `commitTransaction()` was refused with **`ProducerFencedException`**, and its message names the reason; `TxnProducer` printed it after `failed:`, closed the producer and exited with status 1. An interactive shell may also report the finished job, as `[1]+  Exit 1` and the command. In the log, its record was settled by the abort that `B`'s registration caused:

```console runnable
$ kafka-dump-log.sh --files /var/lib/kafka/data/ledger-0/00000000000000000000.log --print-data-log | grep '^|'
| offset: 0 CreateTime: 1794680470854 keySize: -1 valueSize: 2 sequence: 0 headerKeys: [] payload: a1
| offset: 1 CreateTime: 1794680474740 keySize: 4 valueSize: 6 sequence: -1 headerKeys: [] endTxnMarker: ABORT coordinatorEpoch: 0
| offset: 2 CreateTime: 1794680474842 keySize: -1 valueSize: 2 sequence: 0 headerKeys: [] payload: b1
| offset: 3 CreateTime: 1794680474875 keySize: 4 valueSize: 6 sequence: -1 headerKeys: [] endTxnMarker: COMMIT coordinatorEpoch: 0

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --from-beginning --isolation-level read_committed --timeout-ms 5000 2>/dev/null
b1
```

`a1`, then an ABORT marker for it, then `b1` and its COMMIT. A `read_committed` reader sees only `b1`. The zombie wrote a record, but it never became visible, and it could not commit.

In the Java client the refusal is a **`ProducerFencedException`**, from `commitTransaction()`, `send()` or any transactional call. It is fatal for that producer object: the only thing left to do is `close()` it, which is what `TxnProducer` does, and what the copier of the last lesson does when it throws. Jepsen found that the 3.8 Java client also raised it when a transaction simply timed out, with a message claiming a newer producer existed when none did ([Jepsen, Bufstream 0.1.0, section 5.1](https://jepsen.io/analyses/bufstream-0.1.0)), so read it as "this producer may no longer commit", not always as "a second instance is running". librdkafka clients report the same case as a fatal error, "This instance has been fenced by a newer instance".

## Choosing transactional.ids

The epoch fences an older instance with the **same** `transactional.id`. Two instances with different IDs do not fence each other at all. Before Kafka 2.5, that made the choice of ID subtle: a consumer group moves partitions between members during a rebalance, so the member that took over partition 3 could have a different `transactional.id` from the zombie that used to own it, and both could commit output for the same input. Kafka Streams worked around it with one producer, and one `transactional.id`, per input partition, which "does not scale well as the number of input partitions increases" ([KIP-447](https://cwiki.apache.org/confluence/display/KAFKA/KIP-447%3A+Producer+scalability+for+exactly+once+semantics)).

KIP-447 moved the check to the consumer group. `sendOffsetsToTransaction(offsets, consumer.groupMetadata())` sends the group's generation and member ID with the offsets, and the group coordinator refuses offsets from a member of an older generation: a zombie that lost its partitions in a rebalance is fenced by the group, whatever its `transactional.id`. Since then the rule is simpler:

- **Give each consumer instance one stable `transactional.id`**, such as the application name plus the instance's number, the same after a restart. The design page: "it is advisable to use one producer instance for each consumer instance" ([using transactions](https://kafka.apache.org/44/design/design/#using-transactions)).
- **Always pass `consumer.groupMetadata()`**, not only the group ID string, so the group fencing applies. That is the copier's `--use-group-metadata`.
- **Never let two live instances share an ID on purpose.** They fence each other in turn, and each loses its open transaction.

Kafka Streams does this for you with `processing.guarantee=exactly_once_v2`, the mode built on KIP-447 ([[streams-state-and-windows]]).

## Kafka 4.0: an epoch per transaction (KIP-890)

The epoch used to change only when a producer registered. Within one producer session, every transaction ran under the same producer ID and epoch, and KIP-890 lists what could go wrong because of that ([KIP-890](https://cwiki.apache.org/confluence/display/KAFKA/KIP-890:+Transactions+Server-Side+Defense)):

- **Hanging transactions**: "We have seen hanging transactions in Kafka where the last stable offset (LSO) does not update, we can't clean the log (if the topic is compacted), and read_committed consumers get stuck." A produce request delayed by the network arrives after its transaction was aborted, opens a transaction on that partition that the coordinator knows nothing about, and nothing ever writes its marker.
- **A late record joining the next transaction**: "Effectively we may see a message from a previous (aborted) transaction become part of the next transaction." The same can happen with a delayed `EndTxn`, which then commits or aborts whatever transaction is open at the time.

The fix has two parts, both on by default from Kafka 4.0 with 4.0 or newer clients:

1. **"Uniquely identify transactions by bumping the producer epoch after every commit/abort marker."** The coordinator writes the markers and its `Prepare` state with epoch + 1 and returns the new epoch to the producer, so each transaction is a distinct (producer ID, epoch) pair, and a request from the previous transaction carries an epoch every broker refuses.
2. **No more client-side `AddPartitionsToTxn`**: the partition leader adds the partition to the transaction itself on the first produce request, so a produce can never write into a transaction the coordinator does not know.

Older clients cannot bump epochs, so for them the broker verifies instead: before it writes a transactional batch it asks the coordinator whether the partition is in an ongoing transaction. That is `transaction.partition.verification.enable`, "Enable verification that checks that the partition has been added to the transaction before writing transactional records to the partition", true by default ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)). It closes the hanging-transaction case but not the late-record case: "for older clients, we may include a record from the previous transaction if the new transaction has started and we receive a late message. This issue can only be avoided with the new clients through the epoch bump."

The protocol is a cluster **feature**, `transaction.version`. "The protocol is automatically enabled on the server since Apache Kafka 4.0", and "To enable the new protocol on the server, set transaction.version=2. The producer clients do not need to be restarted" ([transaction protocol](https://kafka.apache.org/44/operations/transaction-protocol/)). Read it with the features tool ([[kraft-and-the-controller]] covers features):

```console runnable
$ kafka-features.sh --bootstrap-server localhost:9092 describe | grep transaction.version
Feature: transaction.version                       SupportedMinVersion: 0                SupportedMaxVersion: 2                FinalizedVersionLevel: 2                Epoch: 212
```

- **`SupportedMinVersion: 0`**, **`SupportedMaxVersion: 2`**: the levels this broker's software can run; 2 is the highest level in Kafka 4.4.
- **`FinalizedVersionLevel: 2`**: the level the cluster runs: the KIP-890 protocol. The storage tool set it when the node was formatted, because a 4.4 format picks the latest levels.
- **`Epoch`**: the metadata offset at which the finalized levels were last read, as in [[installing-kafka]]; it is not a producer epoch, and it grows as the metadata log does.

A downgrade with `kafka-features.sh downgrade --feature transaction.version=1` is safe: "The older protocol will be used by the clients on the first transaction after the producer becomes aware of the downgraded protocol."

## See the epoch move

The Java client in Kafka 4.4 uses the new protocol. Copy 30 records in three transactions with the copier, then read the producer epochs of the data and the markers:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 1
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders-copy --partitions 1
Created topic orders-copy.

$ seq 1 30 | sed 's/^/order-/' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders

$ kafka-run-class.sh org.apache.kafka.tools.TransactionalMessageCopier --broker-list localhost:9092 --input-topic orders --input-partition 0 --output-topic orders-copy --transactional-id orders-copier --consumer-group orders-copier --transaction-size 10 --use-group-metadata 2>/dev/null | tail -n 1
{"transactionalId":"orders-copier","stage":"ShutdownComplete","time":"2026/11/14 18:21:48:889","totalProcessed":30,"consumed":30,"remaining":0}

$ kafka-dump-log.sh --files /var/lib/kafka/data/orders-copy-0/00000000000000000000.log | grep '^baseOffset' | awk '{print "offsets", $2 "-" $4, "epoch", $14, "control", $20}'
offsets 0-9 epoch 0 control false
offsets 10-10 epoch 1 control true
offsets 11-20 epoch 1 control false
offsets 21-21 epoch 2 control true
offsets 22-31 epoch 2 control false
offsets 32-32 epoch 3 control true
```

The `awk` picks fields out of each batch line: `baseOffset`'s value, `lastOffset`'s, `producerEpoch`'s and `isControl`'s. Each transaction's 10 short records fit in one batch, well under the copier's 512-byte `batch.size`, so there are six batches: three of data and three markers. Each transaction's data has one epoch and its marker the next, which is the epoch the following transaction then uses. A late produce request from the first transaction would carry epoch 0 and be refused, whatever transaction is open when it arrives. The epoch is 16 bits; when it would pass its maximum, the coordinator hands the producer a new producer ID with epoch 0 in the `EndTxn` response, which is why KIP-890 added `ProducerId` to that response.

## The errors, sorted

The design page defines the categories every transactional producer error falls into ([using transactions](https://kafka.apache.org/44/design/design/#using-transactions)):

| Category | Example | What the application does |
| --- | --- | --- |
| `RetriableException` | `CoordinatorLoadInProgressException`, `ConcurrentTransactionsException` | nothing: "handled internally and don't bubble up to the application" |
| `RefreshRetriableException` | `NotLeaderOrFollowerException`: a leader moved | nothing: retried after a metadata refresh |
| `AbortableException` | `TransactionAbortableException` (KIP-890) | abort the transaction and reset the consumer position: "which must handle them by aborting the transaction and resetting the consumer position" |
| `ApplicationRecoverableException` | `ProducerFencedException` | its own recovery, which "must include restarting the producer" |
| `InvalidConfigurationException` | `TopicAuthorizationException`: the producer may not write to a topic | fix the configuration or the permissions; "The producer doesn't need to restart" |
| `KafkaException` | anything else | the application decides |

"A simple policy for handling exceptions and aborted transactions is to discard and recreate the Kafka producer and consumer objects and start afresh": the new consumer rejoins the group, which hands it the last committed offsets, and the new producer's `initTransactions()` fences the old one and finishes its transaction.

```mistakes
- **A new random transactional.id on every start.** The new instance fences nothing, and the old instance's open transaction stays open until it times out.
- **Two live instances with one transactional.id.** They fence each other.
- **Passing only the group ID string to sendOffsetsToTransaction.** The group coordinator cannot fence a stale member without the generation; pass `consumer.groupMetadata()`.
- **Retrying after ProducerFencedException.** That producer object is finished; close it.
- **Assuming transaction.version=2 protects old clients fully.** Verification stops hanging transactions; only the per-transaction epoch bump of 4.0 clients stops a late record joining the next transaction.
```

## Practice

```quiz
id: fe-epoch
question: What fences a zombie producer that comes back after its replacement started?
options:
  - The replacement uses a new transactional.id
  - text: The replacement's initTransactions() bumped the producer epoch, and brokers refuse requests with the older epoch
    correct: true
  - The consumer group rebalances
  - The zombie's records are deleted from the log
explain: Same transactional.id, same producer ID, higher epoch.
```

```quiz
id: fe-open
question: A's transaction is open when B starts with the same transactional.id. What happens to A's open transaction?
options:
  - B continues it and commits it
  - It stays open until transaction.timeout.ms
  - text: The coordinator aborts it during B's initTransactions(), before B can begin
    correct: true
  - It is committed, because A's records were written
explain: The replacement always starts from a clean state; A's records get an ABORT marker.
```

```quiz
id: fe-447
question: A consumer-group application uses one transactional.id per instance. What stops a stale instance from committing output for a partition that a rebalance gave to another instance?
options:
  - The transaction coordinator compares input partitions
  - text: The group coordinator refuses offsets sent with consumer.groupMetadata() from an older generation
    correct: true
  - Nothing; it needs one transactional.id per partition
  - The partition leader checks the consumer's member ID
explain: KIP-447 fences by group generation.
```

```quiz
id: fe-890
question: What does KIP-890's protocol, transaction.version=2, change for a 4.x Java producer?
options:
  - Transactions no longer need a coordinator
  - text: The producer epoch is bumped at the end of every transaction, and partitions are added to the transaction on the first produce
    correct: true
  - Records are buffered by the broker until commit
  - read_committed becomes the consumer default
explain: Each transaction becomes a distinct producer ID and epoch, so late requests are refused.
```

```quiz
id: fe-errors
question: commitTransaction() throws ProducerFencedException. What should the application do?
options:
  - Call abortTransaction() and retry the commit
  - Retry the commit with backoff
  - text: Close this producer; recover by creating a new producer (and consumer) and starting again
    correct: true
  - Ignore it; the transaction is committed
explain: It is an ApplicationRecoverableException, and recovery must include restarting the producer.
```

```task
id: fe-fence
title: Fence a zombie
goal: |
  A producer with the transactional.id `fe-app` crashed in the middle of a transaction on the topic `fe-ledger`, leaving `z1` uncommitted, and a `read_committed` reader is stuck behind it. Start the replacement: write `r1` to `fe-ledger` with kcat and the same transactional.id, committed. Its registration must abort the zombie's transaction. Any client fences by ID: kcat, which commits at once, is enough for a replacement.
setup: |
  @include shared/txn.sh
  end_txn fe-app
  fresh_topic fe-ledger --partitions 1
  open_txn fe-ledger fe-app z1
hints:
  - "`kafka-transactions.sh --bootstrap-server localhost:9092 describe --transactional-id fe-app` shows the open transaction."
  - "`printf 'r1\\n' | kcat -b localhost:9092 -P -t fe-ledger -X transactional.id=fe-app`"
checks:
  - name: z1 is followed by an ABORT marker and r1 by a COMMIT
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/fe-ledger-0/00000000000000000000.log --print-data-log 2>/dev/null | grep -oE 'payload: [a-z0-9]+|endTxnMarker: [A-Z]+'
    expect: |
      payload: z1
      endTxnMarker: ABORT
      payload: r1
      endTxnMarker: COMMIT
    within: 30
  - name: a read_committed reader sees only r1
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic fe-ledger --from-beginning --isolation-level read_committed --timeout-ms 8000 2>/dev/null
    expect: r1
  - name: the coordinator has no open transaction for fe-app
    run: kafka-transactions.sh --bootstrap-server localhost:9092 describe --transactional-id fe-app 2>/dev/null | awk 'NR == 2 {print $5}'
    expect: CompleteCommit
solution: |
  printf 'r1\n' | kcat -b localhost:9092 -P -t fe-ledger -X transactional.id=fe-app
```
