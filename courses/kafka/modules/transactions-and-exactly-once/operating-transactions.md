---
id: operating-transactions
title: Operating transactions
summary: "kafka-transactions.sh is the operator's view of transactions: list every transactional.id and its state, describe one, describe the producers a partition leader knows, find hanging transactions, and abort one when a read_committed consumer is stuck. Use each on a crashed producer's open transaction, then set the timeouts and expirations that decide how long transactions, transactional IDs and producer IDs live."
minutes: 35
objectives:
  - List and describe transactions with `kafka-transactions.sh list` and `describe`, and read every column
  - Read a partition's producer state with `describe-producers`, and find the start offset of an open transaction
  - Say what a hanging transaction is and look for one with `find-hanging`
  - Abort an open transaction with `abort` or `forceTerminateTransaction`, and know which one fits
  - Set transaction.timeout.ms, transaction.max.timeout.ms, transactional.id.expiration.ms and producer.id.expiration.ms with their effects in mind
sources:
  - title: "TransactionsCommand.java (4.4.0), kafka-transactions.sh"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/TransactionsCommand.java
  - title: "KIP-664: Provide tooling to detect and abort hanging transactions"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-664%3A+Provide+tooling+to+detect+and+abort+hanging+transactions
  - title: "Broker configs: transaction and producer ID settings"
    url: https://kafka.apache.org/44/configuration/broker-configs/
  - title: "Producer configs: transaction.timeout.ms, transaction.two.phase.commit.enable"
    url: https://kafka.apache.org/44/configuration/producer-configs/
  - title: "KIP-890: Transactions Server-Side Defense"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-890:+Transactions+Server-Side+Defense
---

## The scene

A payments service committed one transaction, then crashed in the middle of its next one, and a plain record arrived after it. kcat commits as soon as its records are delivered, so it plays the first transaction; the crash needs the small Java producer of the second lesson. Build it again, since every lesson starts with an empty `~/lab`:

```sh runnable
mkdir -p ~/lab/txn
cat > ~/lab/txn/TxnProducer.java <<'EOF'
@include shared/TxnProducer.java
EOF
javac -cp '/opt/kafka/libs/*' -d ~/lab/txn/out ~/lab/txn/TxnProducer.java
```

Its arguments are `ID TOPIC ACTION SECONDS VALUE...`: it sends the values in one transaction, waits `SECONDS`, then commits, aborts or exits with the transaction open (`hang`); `-Dtxn.timeout.ms=` before the class name sets its `transaction.timeout.ms`. The second lesson reads it line by line.

Build the scene on the `payments` topic. The crashed producer has a 15-minute transaction timeout, the broker's maximum, so it will not go away on its own during the lesson; it is killed with `SIGKILL` once its records are in the log:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments --partitions 1
Created topic payments.

$ printf 'p1\np2\n' | kcat -b localhost:9092 -P -t payments -X transactional.id=payments-app 2>/dev/null

$ java -Xmx128m -Dtxn.timeout.ms=900000 -cp "/opt/kafka/libs/*:$HOME/lab/txn/out" TxnProducer payments-app payments hang 900 p3 p4 > ~/lab/txn/crash.out 2>&1 &

$ i=0; until grep -qx flushed ~/lab/txn/crash.out || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; cat ~/lab/txn/crash.out
initTransactions done for payments-app
sent p3
sent p4
flushed

$ kill -9 %%; wait
[1]+  Killed                  java -Xmx128m -Dtxn.timeout.ms=900000 -cp "/opt/kafka/libs/*:$HOME/lab/txn/out" TxnProducer payments-app payments hang 900 p3 p4 > ~/lab/txn/crash.out 2>&1

$ echo refund-1 | kcat -b localhost:9092 -P -t payments

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic payments --from-beginning --isolation-level read_committed --timeout-ms 5000 2>/dev/null
p1
p2
```

The line after `kill -9 %%; wait` is the shell reporting the killed job, as in the last lesson. Offsets: p1 0, p2 1, COMMIT 2, p3 3, p4 4, refund-1 5. The `read_committed` reader stops before p3, the first offset of the open transaction, and `refund-1` is stuck behind it, as the last lesson showed. Every command below is a subcommand of `kafka-transactions.sh`, which takes `--bootstrap-server` (and `--command-config` for an admin client's security settings) before the subcommand ([TransactionsCommand.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/TransactionsCommand.java)). KIP-664 added the tool, for exactly this situation ([KIP-664](https://cwiki.apache.org/confluence/display/KAFKA/KIP-664%3A+Provide+tooling+to+detect+and+abort+hanging+transactions)).

## list

```console runnable
$ kafka-transactions.sh --bootstrap-server localhost:9092 list
TransactionalId	Coordinator	ProducerId	TransactionState	
payments-app   	1          	0         	Ongoing         	
```

One row per `transactional.id` every coordinator knows, finished ones too, until they expire. The tool pads each column to the width of its longest entry and ends each cell with a tab, the trailing tab included, so the columns line up in a terminal and `awk` splits them cleanly:

- **`TransactionalId`**: the producer's `transactional.id`.
- **`Coordinator`**: the node ID of the broker that coordinates it, the leader of its `__transaction_state` partition.
- **`ProducerId`**: the producer ID the ID maps to.
- **`TransactionState`**: one of the states of the second lesson, `Empty`, `Ongoing`, `PrepareCommit`, `PrepareAbort`, `CompleteCommit`, `CompleteAbort`, plus `PrepareEpochFence` while a new instance is fencing the old.

Two filters narrow it: **`--transactional-id-pattern`**, a regular expression on the ID, and **`--duration-filter`**, which keeps only "transactions running longer than this duration" in milliseconds. `list --duration-filter 600000` is a quick search for anything open more than ten minutes.

## describe

```console runnable
$ kafka-transactions.sh --bootstrap-server localhost:9092 describe --transactional-id payments-app
CoordinatorId	TransactionalId	ProducerId	ProducerEpoch	TransactionState	TransactionTimeoutMs	CurrentTransactionStartTimeMs	TransactionDurationMs	TopicPartitions	
1            	payments-app   	0         	1            	Ongoing         	900000              	1794680637029                	12376                	payments-0     	
```

- **`ProducerEpoch`**: the epoch the current instance registered with. The Java producer's `initTransactions()` raised it from kcat's 0.
- **`TransactionTimeoutMs`**: the producer's `transaction.timeout.ms`, 900000 here.
- **`CurrentTransactionStartTimeMs`**: when the current transaction started, the time its first partition was added. After a commit or an abort the coordinator keeps the last transaction's start, so a `CompleteCommit` row still shows a time; it is `None` only for an ID with no transaction since it registered (`Empty`).
- **`TransactionDurationMs`**: now minus that start time, computed by the tool, or `None` with it. On an `Ongoing` row, when it nears the timeout, the coordinator is about to abort; on a finished one it only says how long ago the last transaction began.
- **`TopicPartitions`**: every partition in the transaction, the partitions the coordinator will write markers to. Offsets sent with `sendOffsetsToTransaction` show up here as a `__consumer_offsets` partition.

## describe-producers

`describe` is the coordinator's view. A partition leader has its own: the producer state it keeps per partition, the same data the `.snapshot` files of [[the-log-on-disk]] store:

```console runnable
$ kafka-transactions.sh --bootstrap-server localhost:9092 describe-producers --topic payments --partition 0
ProducerId	ProducerEpoch	LatestCoordinatorEpoch	LastSequence	LastTimestamp	CurrentTransactionStartOffset	
0         	1            	0                     	1           	1794680637017	3                            	
```

One row per producer ID that has written to the partition and not expired. kcat's transaction and the crashed Java producer share the row: both used `payments-app`, which maps to producer ID 0, and the row shows the later of the two. kcat's plain `refund-1` has no row: kcat is not idempotent without a transactional ID, so it has no producer ID.

- **`ProducerId`**, **`ProducerEpoch`**: the producer and the epoch of its last write here.
- **`LatestCoordinatorEpoch`**: the coordinator epoch of the last marker written for it, `-1` if none. kcat's COMMIT marker carried coordinator epoch 0, so it is 0 here, not `-1`.
- **`LastSequence`**: the sequence number of its last record; p4 was the second record of the Java producer's session, sequence 1.
- **`LastTimestamp`**: the time of its last write.
- **`CurrentTransactionStartOffset`**: the first offset of its open transaction on this partition, or `None`. Here 3, p3's offset: this is the LSO. **`--broker-id N`** asks one replica instead of the leader.

## find-hanging

A **hanging transaction** is an open transaction on a partition that the coordinator does not know about: "Hanging transactions are the result of an inconsistent state between the replicas and the transaction coordinator" ([KIP-664](https://cwiki.apache.org/confluence/display/KAFKA/KIP-664%3A+Provide+tooling+to+detect+and+abort+hanging+transactions)). The coordinator will never write its marker, so it would hold the LSO back for ever. A late produce request after an abort used to cause them, which the third lesson's KIP-890 defenses now prevent.

```console runnable
$ kafka-transactions.sh --bootstrap-server localhost:9092 find-hanging --topic payments --max-transaction-timeout 0
Topic	Partition	ProducerId	ProducerEpoch	CoordinatorEpoch	StartOffset	LastTimestamp	Duration(min)	
```

The output is the header alone: no hanging transaction. The tool takes the open transactions from `describe-producers` on every partition it searches, keeps those older than **`--max-transaction-timeout`** in minutes (15 by default, the largest timeout a transaction can have, so it skips anything that may still be running normally), and asks each coordinator about them. `0` here makes it check every open transaction, however young. It reports one only if the coordinator does not list that partition in that transaction. `payments-app`'s transaction is open but not hanging: the coordinator knows it and will abort it at its timeout. A scope is required: **`--topic`** (with **`--partition`** for one), or **`--broker-id`** for every partition a broker leads.

## Abort it now

Fifteen minutes of stalled `read_committed` consumers may be too long. Two subcommands end an open transaction, from the two sides:

- **`abort --topic T --partition P --start-offset N`**, "abort a hanging transaction (requires administrative privileges)". It finds the producer whose open transaction starts at offset N on that partition with `describe-producers`, then has the partition leader write an ABORT marker for it. It works on the partition alone, which is what a hanging transaction needs, since its coordinator has no record of it.
- **`forceTerminateTransaction --transactionalId ID`**, "Force abort an ongoing transaction on transactionalId (requires administrative privileges)". It goes through the coordinator, which bumps the epoch, fencing whatever instance is left, and aborts the transaction everywhere, as a new instance's `initTransactions()` would.

For a transaction the coordinator knows, like this one, the coordinator-side command is the better fit:

```console runnable
$ kafka-transactions.sh --bootstrap-server localhost:9092 forceTerminateTransaction --transactionalId payments-app

$ kafka-transactions.sh --bootstrap-server localhost:9092 describe --transactional-id payments-app
CoordinatorId	TransactionalId	ProducerId	ProducerEpoch	TransactionState	TransactionTimeoutMs	CurrentTransactionStartTimeMs	TransactionDurationMs	TopicPartitions	
1            	payments-app   	0         	3            	Empty           	30000               	None                         	None                 	               	

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic payments --from-beginning --isolation-level read_committed --timeout-ms 5000 2>/dev/null
p1
p2
refund-1
```

The command printed nothing: success is silent. It works on a 4.4 broker with the defaults, no two-phase-commit setting needed. Under the hood it is the admin client's `fenceProducers`: it sends the coordinator the same `InitProducerId` request a new producer instance sends. The coordinator aborts the open transaction, writes its ABORT marker, bumps the epoch, and leaves the ID `Empty`, registered and with no transaction open, so `refund-1` reaches the consumer. Two columns show who registered it last: `ProducerEpoch` went from 1 to 3, two steps, the same as a replacement instance's registration in the third lesson: one to fence the crashed instance and abort its transaction, one for the registration itself. `TransactionTimeoutMs` is now 30000, the admin client's own request timeout, which it sends as the transaction timeout of that request. A copy of the payments service that comes back from a long pause is fenced, and the service's next real instance registers its own timeout again.

The partition-side `abort` is the one for a real hanging transaction. Its offset comes from `describe-producers`' last column. Here is the whole sequence on another crashed producer, `ledger-app`:

```console runnable
$ java -Xmx128m -Dtxn.timeout.ms=900000 -cp "/opt/kafka/libs/*:$HOME/lab/txn/out" TxnProducer ledger-app payments hang 900 l1 > ~/lab/txn/ledger.out 2>&1 &

$ i=0; until grep -qx flushed ~/lab/txn/ledger.out || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; cat ~/lab/txn/ledger.out
initTransactions done for ledger-app
sent l1
flushed

$ kill -9 %%; wait
[1]+  Killed                  java -Xmx128m -Dtxn.timeout.ms=900000 -cp "/opt/kafka/libs/*:$HOME/lab/txn/out" TxnProducer ledger-app payments hang 900 l1 > ~/lab/txn/ledger.out 2>&1

$ kafka-transactions.sh --bootstrap-server localhost:9092 describe-producers --topic payments --partition 0 | awk 'NR == 1 || $6 != "None"'
ProducerId	ProducerEpoch	LatestCoordinatorEpoch	LastSequence	LastTimestamp	CurrentTransactionStartOffset	
1         	0            	-1                    	0           	1794680668035	7                            	

$ kafka-transactions.sh --bootstrap-server localhost:9092 abort --topic payments --partition 0 --start-offset 7

$ kafka-transactions.sh --bootstrap-server localhost:9092 describe-producers --topic payments --partition 0 | awk 'NR == 1 || $6 != "None"'
ProducerId	ProducerEpoch	LatestCoordinatorEpoch	LastSequence	LastTimestamp	CurrentTransactionStartOffset	
```

The `awk` keeps the header and every row with an open transaction, so `payments-app`'s row, with `None` since its transaction was terminated, is left out. `ledger-app` is a new `transactional.id`, so it got a new producer ID, 1, at epoch 0. `LatestCoordinatorEpoch` is `-1` because no marker has been written for it yet, `LastSequence` 0 is `l1`, its only record, and `CurrentTransactionStartOffset` 7 is `l1`'s offset, right after the ABORT marker that `forceTerminateTransaction` wrote at 6. `abort` printed nothing: like `forceTerminateTransaction`, it is silent when it works. After `abort`, none is left on the partition and the LSO is free. The coordinator, though, still lists `ledger-app` as `Ongoing`, because nothing told it otherwise; at its timeout, 15 minutes after the start, it would abort the transaction again, harmlessly. That gap is why `abort` is the tool for transactions the coordinator has lost, and `forceTerminateTransaction` for the ones it has. See the gap, then close it on the coordinator's side too, so nothing of this lesson is left open:

```console runnable
$ kafka-transactions.sh --bootstrap-server localhost:9092 describe --transactional-id ledger-app | awk '{print $2, $5}'
TransactionalId TransactionState
ledger-app Ongoing

$ kafka-transactions.sh --bootstrap-server localhost:9092 forceTerminateTransaction --transactionalId ledger-app

$ kafka-transactions.sh --bootstrap-server localhost:9092 describe --transactional-id ledger-app | awk '{print $2, $5}'
TransactionalId TransactionState
ledger-app Empty
```

`awk '{print $2, $5}'` keeps two columns of the `describe` table, the ID and the state. After `forceTerminateTransaction` the state is `Empty`, as for `payments-app`. The command does not check that the ID exists: in a run where `ledger-app` was never registered, `describe` first fails with "the ID could not be found", and `forceTerminateTransaction` then registers it, silently, and leaves it `Empty`. A mistyped ID therefore reports success and creates a new entry in `__transaction_state`; check the ID with `list` first. Both need administrative rights in a secured cluster ([[security]]). Against brokers older than 3.0, `abort` cannot look the producer up and takes `--producer-id`, `--producer-epoch` and `--coordinator-epoch` instead of `--start-offset`.

## The settings that bound a transaction's life

| Setting | Where | Default | What it bounds |
| --- | --- | --- | --- |
| `transaction.timeout.ms` | producer | 60000 (1 min) | how long a transaction may stay open "before the coordinator proactively aborts it. The start of the transaction is set at the time that the first partition is added to it" |
| `transaction.max.timeout.ms` | broker | 900000 (15 min) | the largest `transaction.timeout.ms` a producer may ask for; `initTransactions()` fails above it |
| `transaction.abort.timed.out.transaction.cleanup.interval.ms` | broker | 10000 (10 s) | how often the coordinator looks for timed-out transactions |
| `transactional.id.expiration.ms` | broker | 604800000 (7 days) | how long the coordinator remembers an ID with no transaction activity; "Transactional IDs will not expire while a the transaction is still ongoing" |
| `transaction.remove.expired.transaction.cleanup.interval.ms` | broker | 3600000 (1 h) | how often expired IDs are removed |
| `producer.id.expiration.ms` | broker | 86400000 (1 day) | how long a partition leader keeps a producer's state after its last write; "Producer IDs will not expire while a transaction associated to them is still ongoing" |
| `transaction.state.log.replication.factor`, `transaction.state.log.min.isr` | broker | 3, 2 | the durability of `__transaction_state`; this lab sets 1 and 1 |
| `transaction.state.log.num.partitions`, `transaction.state.log.segment.bytes` | broker | 50, 104857600 | how the transaction log is split, and its segment size, kept small "to facilitate faster log compaction and cache loads" |

Each setting, in practice ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/), [producer configs](https://kafka.apache.org/44/configuration/producer-configs/)):

- **`transaction.timeout.ms`** is a trade. Too short and a slow batch of processing is aborted under the application, which then sees its next transactional call fail. Too long and one crashed instance stalls every `read_committed` reader for that long. Keep it a little above the longest a transaction should take; the default minute suits a loop that commits every few seconds.
- **`transactional.id.expiration.ms`**: once an ID expires, the next `initTransactions()` with it gets a new producer ID, so a zombie older than the expiry is no longer fenced by epoch. With IDs that are stable per instance and in daily use, it never matters; with IDs that come and go, expiry is what stops `__transaction_state` growing for ever.
- **`producer.id.expiration.ms`** applies to idempotent producers too: a producer silent for longer than a day loses its sequence state on the partition, so a retry after that is not recognised as a duplicate.
- **`transaction.two.phase.commit.enable`**, on the producer and on the broker, is new in 4.x: "the broker is informed that the client is participating in two phase commit protocol and transactions that this client starts never expire", so an external transaction coordinator can prepare a Kafka transaction and commit it later together with a database (KIP-939). It is off by default, and a transaction that never expires is exactly what `forceTerminateTransaction` exists for.

```mistakes
- **Using abort for a transaction the coordinator still lists.** It clears the partition, but the coordinator still holds the ID as Ongoing until its timeout; forceTerminateTransaction ends it on both sides.
- **Expecting find-hanging to list every stuck consumer's cause.** It lists only transactions the coordinator does not know; an Ongoing one shows in list and describe.
- **Running find-hanging without a scope.** It needs --topic or --broker-id.
- **Trusting forceTerminateTransaction's silence.** It succeeds on an ID that never existed too, and registers it; take the ID from list.
- **Setting transaction.timeout.ms to the maximum "to be safe".** A crashed producer then stalls read_committed readers for 15 minutes.
- **Reading TransactionDurationMs as the broker's figure.** The tool computes it from its own clock.
```

## Practice

```quiz
id: op-lso-source
question: Which command shows the first offset of an open transaction on a partition, the offset abort --start-offset needs?
options:
  - kafka-transactions.sh list
  - kafka-transactions.sh describe --transactional-id ID
  - text: kafka-transactions.sh describe-producers --topic T --partition P
    correct: true
  - kafka-get-offsets.sh --time latest
explain: Its CurrentTransactionStartOffset column comes from the partition leader's producer state.
```

```quiz
id: op-hanging
question: What makes an open transaction hanging?
options:
  - It has been open longer than one minute
  - Its producer has crashed
  - text: A partition holds it open while its coordinator has no record of that partition in the transaction
    correct: true
  - Its transaction.timeout.ms is above transaction.max.timeout.ms
explain: The coordinator will never write its marker, so only an operator's abort releases the LSO.
```

```quiz
id: op-force
question: A producer crashed with a transaction open, and the coordinator lists it as Ongoing. Which command ends it on the coordinator and the partitions, fencing any surviving instance?
options:
  - text: kafka-transactions.sh forceTerminateTransaction --transactionalId ID
    correct: true
  - kafka-transactions.sh find-hanging --topic T
  - kafka-transactions.sh abort --topic T --partition P --start-offset N
  - kafka-consumer-groups.sh --reset-offsets
explain: abort writes a marker on one partition and leaves the coordinator's state alone.
```

```quiz
id: op-timeout
question: A producer asks for transaction.timeout.ms=1200000 on a broker with the defaults. What happens?
options:
  - The broker lowers it to 900000
  - text: initTransactions() fails, because it is above transaction.max.timeout.ms
    correct: true
  - The transaction never times out
  - It is accepted, and the coordinator aborts after 20 minutes
explain: The broker rejects a timeout above its maximum.
```

```quiz
id: op-expiry
question: What does transactional.id.expiration.ms control?
options:
  - How long a transaction can stay open
  - text: How long the coordinator keeps a transactional.id with no transaction activity before forgetting it
    correct: true
  - How long a partition leader keeps a producer's sequence numbers
  - How long markers stay in the log
explain: The partition leader's side is producer.id.expiration.ms.
```

```command
id: op-describe-cmd
question: Show the coordinator's state for the transactional.id `orders-app` on localhost:9092.
accept:
  - kafka-transactions.sh --bootstrap-server localhost:9092 describe --transactional-id orders-app
pattern: '^kafka-transactions\.sh --bootstrap-server localhost:9092 describe --transactional-id orders-app$'
placeholder: kafka-transactions.sh …
```

```task
id: op-unblock
title: Unblock the readers
goal: |
  A producer crashed in the middle of a transaction on `op-payments`, and the `read_committed` readers are stuck before `refund-7`, a plain record written after it. Find the open transaction with `kafka-transactions.sh` and end it, without waiting for its timeout and without restarting anything, so that a `read_committed` reader gets `pay-1` and `refund-7`, and never the crashed producer's `pay-2`.
setup: |
  @include shared/txn.sh
  end_txn op-crashed
  fresh_topic op-payments --partitions 1
  printf 'pay-1\n' | kcat -b localhost:9092 -P -t op-payments -X transactional.id=op-ok >/dev/null 2>&1
  open_txn op-payments op-crashed pay-2
  echo refund-7 | kcat -b localhost:9092 -P -t op-payments
hints:
  - "`kafka-transactions.sh --bootstrap-server localhost:9092 list` names the ID with an Ongoing transaction."
  - "`forceTerminateTransaction --transactionalId ID` ends it through the coordinator; `describe-producers` and `abort --start-offset` end it on the partition."
checks:
  - name: a read_committed reader gets pay-1 and refund-7
    run: kafka-console-consumer.sh --command-property allow.auto.create.topics=false --bootstrap-server localhost:9092 --topic op-payments --from-beginning --isolation-level read_committed --timeout-ms 8000 2>/dev/null
    expect: |
      pay-1
      refund-7
    within: 30
  - name: no transaction is open on op-payments-0
    run: kafka-transactions.sh --bootstrap-server localhost:9092 describe-producers --topic op-payments --partition 0 2>/dev/null | awk 'NR > 1 && $6 != "None"' | wc -l | tr -d ' '
    expect: "0"
solution: |
  kafka-transactions.sh --bootstrap-server localhost:9092 forceTerminateTransaction --transactionalId op-crashed
```
