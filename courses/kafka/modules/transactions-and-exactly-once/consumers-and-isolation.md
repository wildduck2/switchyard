---
id: consumers-and-isolation
title: Consumers and isolation.level
summary: "Transactional records sit in the log from the moment they are sent, so it is the consumer that decides what it sees. read_uncommitted, the Java default, returns everything; read_committed returns committed and non-transactional records only, and stops at the last stable offset, the start of the oldest open transaction. Read one partition both ways, watch an open transaction hold back records written after it, and see the aborted attempts of a transactional copier that only read_committed hides."
minutes: 35
objectives:
  - Read a topic with `--isolation-level read_uncommitted` and `read_committed` and explain the difference
  - Know that librdkafka clients, kcat among them, default to read_committed and Java to read_uncommitted
  - Define the last stable offset and show an open transaction holding back later records
  - Show a transaction timing out and the held-back records appearing
  - Explain why exactly-once output is only exactly-once for read_committed readers
sources:
  - title: "Consumer configs: isolation.level"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "Design: message delivery semantics"
    url: https://kafka.apache.org/44/design/design/#message-delivery-semantics
  - title: "KIP-98: Exactly Once Delivery and Transactional Messaging (fetch changes)"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-98+-+Exactly+Once+Delivery+and+Transactional+Messaging
  - title: "ConsoleConsumerOptions.java (4.4.0): --isolation-level"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/ConsoleConsumerOptions.java
  - title: "librdkafka configuration: isolation.level"
    url: https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md
  - title: "Broker configs: transaction.abort.timed.out.transaction.cleanup.interval.ms"
    url: https://kafka.apache.org/44/configuration/broker-configs/
---

## The two levels

The consumer setting is `isolation.level` ([consumer configs](https://kafka.apache.org/44/configuration/consumer-configs/)):

- **`read_uncommitted`**, the default in the Java client: "consumer.poll() will return all messages, even transactional messages which have been aborted."
- **`read_committed`**: "consumer.poll() will only return transactional messages which have been committed."
- Either way, "Non-transactional messages will be returned unconditionally."

The console consumer sets it with `--isolation-level`: "Set to read_committed in order to filter out transactional messages which are not committed. Set to read_uncommitted to read all messages" ([ConsoleConsumerOptions.java](https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/ConsoleConsumerOptions.java)). It is the same as `--command-property isolation.level=...`.

## One partition, read both ways

kcat can commit a transaction but not abort one: it commits as soon as its records are delivered. Build the small Java producer of the second lesson again for the aborted and the open transactions, since every lesson starts with an empty `~/lab`:

```sh runnable
mkdir -p ~/lab/txn
cat > ~/lab/txn/TxnProducer.java <<'EOF'
@include shared/TxnProducer.java
EOF
javac -cp '/opt/kafka/libs/*' -d ~/lab/txn/out ~/lab/txn/TxnProducer.java
```

Its arguments are `ID TOPIC ACTION SECONDS VALUE...`: it sends the values in one transaction, waits `SECONDS`, then commits, aborts or exits with the transaction open (`hang`). The second lesson reads it line by line.

Write three kinds of record to one partition: a committed transaction, an aborted one, and a plain record from a producer with no transaction:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic ledger --partitions 1
Created topic ledger.

$ printf 'c1\nc2\n' | kcat -b localhost:9092 -P -t ledger -X transactional.id=ledger-app 2>/dev/null

$ java -Xmx128m -cp "/opt/kafka/libs/*:$HOME/lab/txn/out" TxnProducer ledger-app ledger abort 0 a1 a2
initTransactions done for ledger-app
sent a1
sent a2
flushed
aborted

$ echo n1 | kcat -b localhost:9092 -P -t ledger
```

- **`2>/dev/null`** on kcat: hide its `% Using transactional producer` lines, which go to standard error. On a node where no transactional producer has run yet, kcat also waits about 8 seconds here for the coordinator to load `__transaction_state`.
- **`TxnProducer ... abort 0 a1 a2`**: send `a1` and `a2` in a transaction of the same ID, wait 0 seconds, abort.
- **`echo n1 | kcat ...`**: no `transactional.id`, so a plain record.

The offsets are c1 0, c2 1, a COMMIT marker 2, a1 3, a2 4, an ABORT marker 5, n1 6. Read the partition at the default level, then with `read_committed`:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --from-beginning --timeout-ms 5000
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
c1
c2
a1
a2
n1
[2026-11-14 18:22:13,247] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 5 messages

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --from-beginning --isolation-level read_committed --timeout-ms 5000
The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out. See https://kafka.apache.org/documentation/#consumer_rebalance_protocol
c1
c2
n1
[2026-11-14 18:22:22,834] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 3 messages
```

- **The first line** is a notice every console consumer prints in Kafka 4.4: the console consumer still uses the classic consumer group protocol by default, and the new one of KIP-848 is ready to try with `group.protocol=consumer`. [[rebalancing]] covers it; it has nothing to do with transactions, and later blocks hide it with `2>/dev/null`.
- **`--timeout-ms 5000`**: exit when no record has arrived for 5 seconds, so the command returns. The tool ends the read by throwing a `TimeoutException`, which it logs as `ERROR Error processing message, terminating consumer process` with the exception's name on the next line; then it prints `Processed a total of N messages`. That is how a bounded read ends, not a failure. All three lines and the notice go to standard error.
- **Default**: all five records, the aborted `a1` and `a2` among them. Neither output shows the markers; no consumer ever returns a control record.
- **`read_committed`**: the aborted records are gone, `n1` stays. The broker sent the consumer the aborted range with the fetched data, read from the partition's `.txnindex`, and the consumer dropped those records.

Print the offsets to see the gaps:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --from-beginning --isolation-level read_committed --timeout-ms 5000 --formatter-property print.offset=true 2>/dev/null
Offset:0	c1
Offset:1	c2
Offset:6	n1
```

**`--formatter-property print.offset=true`** puts each record's offset before it, as `Offset:` and the number, then a tab. `--formatter-property` is the 4.2 name of the old `--property` ([[first-steps]]); the old name would also print a deprecation notice on standard output, mixed in with the records. A `read_committed` consumer sees offsets 0, 1, then 6: offsets 2 and 5 are markers, 3 and 4 are aborted. A consumer that checks "each offset is the last plus one" will raise false alarms on any topic that has had transactions.

## kcat reads committed by default

The default differs between clients. librdkafka, the C client under kcat, `confluent-kafka-python`, `confluent-kafka-go` and the `@confluentinc/kafka-javascript` client of [[node-clients]], has `isolation.level` default `read_committed` ([librdkafka configuration](https://raw.githubusercontent.com/confluentinc/librdkafka/master/CONFIGURATION.md)):

```console runnable
$ kcat -b localhost:9092 -C -t ledger -o beginning -e -q
c1
c2
n1

$ kcat -b localhost:9092 -C -t ledger -o beginning -e -q -X isolation.level=read_uncommitted
c1
c2
a1
a2
n1
```

- **`-C -o beginning -e -q`**: consume from the first offset, exit at the end of the partition, and print nothing but the records.
- **`-X isolation.level=read_uncommitted`**: the librdkafka property, to see what a Java consumer sees by default.

Two applications reading the same topic, one in Java with the defaults and one in Python or Node with theirs, see different records. Set `isolation.level` explicitly in every consumer of a topic that transactions write to.

## The last stable offset

`read_committed` has a second effect, on where a consumer can read up to. The config page says it: "in read_committed mode, consumer.poll() will only return messages up to the last stable offset (LSO), which is the one less than the offset of the first open transaction. In particular any messages appearing after messages belonging to ongoing transactions will be withheld until the relevant transaction has been completed. As a result, read_committed consumers will not be able to read up to the high watermark when there are in flight transactions."

The log keeps records in offset order, and a consumer returns them in offset order, so a record written after an open transaction's first record cannot be returned before the transaction ends, even a non-transactional one. Make an open transaction: a producer writes two records and is killed with `SIGKILL`, which it cannot catch, so it neither commits nor aborts. Its transaction timeout is 15 seconds:

```console runnable
$ java -Xmx128m -Dtxn.timeout.ms=15000 -cp "/opt/kafka/libs/*:$HOME/lab/txn/out" TxnProducer stuck-app ledger hang 600 o1 o2 > ~/lab/txn/stuck.out 2>&1 &

$ i=0; until grep -qx flushed ~/lab/txn/stuck.out || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; cat ~/lab/txn/stuck.out
initTransactions done for stuck-app
sent o1
sent o2
flushed

$ kill -9 %%; wait
[1]+  Killed                  java -Xmx128m -Dtxn.timeout.ms=15000 -cp "/opt/kafka/libs/*:$HOME/lab/txn/out" TxnProducer stuck-app ledger hang 600 o1 o2 > ~/lab/txn/stuck.out 2>&1

$ echo n2 | kcat -b localhost:9092 -P -t ledger
```

- **`-Dtxn.timeout.ms=15000`**: the program's `transaction.timeout.ms`, so the coordinator aborts the transaction 15 seconds after it started if the producer has not ended it. A Java option goes before the class name.
- **`hang 600 o1 o2`**: send `o1` and `o2`, then sleep ten minutes with the transaction open. The output goes to a file, and `&` runs it in the background.
- **The `until` loop** waits, once a second and for at most 60 seconds, for the `flushed` line that says both records are in the log, then `cat` shows how far the program got.
- **`kill -9 %%; wait`**: send `SIGKILL` to the current job, the one `&` just started, as a crash would, and wait until it is gone. Nothing is left running. The line after it is the shell reporting the killed job: its job number, `[1]+`, `Killed`, and the command.
- **`echo n2 | kcat ...`**: a plain record after the open transaction, at offset 9.

Now the two levels part company on more than aborted records:

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --from-beginning --isolation-level read_committed --timeout-ms 5000 2>/dev/null
c1
c2
n1

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --from-beginning --isolation-level read_uncommitted --timeout-ms 5000 2>/dev/null
c1
c2
a1
a2
n1
o1
o2
n2
```

The `read_committed` reader stops at `n1`: the LSO is 7, the first offset of the open transaction, and `n2`, which no transaction wrote, is withheld behind it. For this consumer the partition looks like it has nothing new, and its lag, which a `read_committed` consumer computes against the LSO, says 0. In `read_committed` mode "the seekToEnd method will return the LSO", too ([consumer configs](https://kafka.apache.org/44/configuration/consumer-configs/)).

The coordinator ends it. Every `transaction.abort.timed.out.transaction.cleanup.interval.ms`, 10 seconds by default, it aborts the transactions older than their timeout ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)), so within about 25 seconds of the start the state turns to `CompleteAbort`. The loop asks once a second, gives up after 60 tries, and then prints the ID and its state, whatever they are; `awk` keeps the second and fifth columns of the table the fifth lesson reads in full:

```console runnable
$ i=0; until kafka-transactions.sh --bootstrap-server localhost:9092 describe --transactional-id stuck-app 2>/dev/null | grep -q CompleteAbort || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; kafka-transactions.sh --bootstrap-server localhost:9092 describe --transactional-id stuck-app | awk '{print $2, $5}'
TransactionalId TransactionState
stuck-app CompleteAbort

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --from-beginning --isolation-level read_committed --timeout-ms 5000 2>/dev/null
c1
c2
n1
n2
```

The coordinator wrote an ABORT marker for `stuck-app`, the LSO moved to the end, `n2` came through, and `o1` and `o2` were dropped. A transaction timeout is the longest time one crashed producer can stall every `read_committed` reader of the partitions it touched, which is why the broker caps it with `transaction.max.timeout.ms`, 15 minutes by default: it "prevents a client from too large of a timeout, which can stall consumers reading from topics included in the transaction" ([broker configs](https://kafka.apache.org/44/configuration/broker-configs/)). The next lesson shows what to do when that is not soon enough.

## Exactly once needs read_committed downstream

A transactional application writes every attempt to the log, the aborted ones too. Run the copier of the second lesson with `--enable-random-aborts`, which aborts about one transaction in three on purpose, then rewinds and copies those records again:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 1
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders-copy --partitions 1
Created topic orders-copy.

$ seq 1 30 | sed 's/^/order-/' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders

$ kafka-run-class.sh org.apache.kafka.tools.TransactionalMessageCopier --broker-list localhost:9092 --input-topic orders --input-partition 0 --output-topic orders-copy --transactional-id orders-copier --consumer-group orders-copier --transaction-size 5 --use-group-metadata --enable-random-aborts 2>/dev/null | tail -n 1
{"transactionalId":"orders-copier","stage":"ShutdownComplete","time":"2026/11/14 18:23:15:339","totalProcessed":30,"consumed":30,"remaining":0}

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders-copy --from-beginning --isolation-level read_uncommitted --timeout-ms 5000 2>/dev/null | wc -l
30

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders-copy --from-beginning --isolation-level read_committed --timeout-ms 5000 2>/dev/null | wc -l
30

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders-copy --from-beginning --isolation-level read_committed --timeout-ms 5000 2>/dev/null | sort | uniq -d | wc -l
0
```

The `read_uncommitted` count changes from run to run: 30, plus five for every transaction the copier aborted, since each aborted attempt leaves its five records in the log. Each transaction has a one-in-three chance of being aborted, so a run of six or more transactions usually aborts at least one, but not always: in the run above the dice aborted none, and both counts are 30. Run the copier again on fresh topics and the `read_uncommitted` count is most often 35, 40 or more. The `read_committed` count is always 30, and `uniq -d`, which prints each line that appears more than once, prints nothing. The copier's exactly-once output exists only for readers that ask for it. A downstream consumer left at the Java default sees every attempt, duplicates included.

```mistakes
- **Leaving a consumer of transactional output at the Java default.** It returns aborted records, so the duplicates come back.
- **Assuming every client has the same default.** librdkafka clients read committed; Java reads uncommitted.
- **Expecting non-transactional records to pass an open transaction.** read_committed returns records in offset order and stops at the LSO.
- **Reading zero lag as "caught up" during a stuck transaction.** A read_committed consumer's lag is measured to the LSO.
- **Checking that offsets are consecutive.** Markers and aborted records leave gaps.
```

## Practice

```quiz
id: ci-default
question: A Java consumer with default settings reads a topic that has an aborted transaction. What does it return?
options:
  - Only committed records
  - text: All records, the aborted ones included
    correct: true
  - Nothing until the transaction markers are compacted
  - An error
explain: isolation.level defaults to read_uncommitted in the Java client.
```

```quiz
id: ci-kcat
question: kcat -C reads a topic with an aborted transaction, with no -X options. What does it return?
options:
  - text: Only committed and non-transactional records
    correct: true
  - Every record
  - Only the markers
  - Nothing
explain: librdkafka's isolation.level default is read_committed.
```

```quiz
id: ci-lso
question: Offsets 10 and 11 belong to an open transaction, and offset 12 is a plain record from another producer. Up to where can a read_committed consumer read?
options:
  - Offset 12, because it is not transactional
  - text: Offset 9; the LSO is 10, and offset 12 is withheld until the transaction ends
    correct: true
  - Offset 11
  - The high watermark
explain: Records are returned in offset order, so everything from the open transaction's first offset waits.
```

```quiz
id: ci-timeout
question: A producer crashes in a transaction with transaction.timeout.ms=60000. What eventually releases the read_committed consumers?
options:
  - The partition leader, after replica.lag.time.max.ms
  - text: The transaction coordinator aborting the timed-out transaction and writing ABORT markers
    correct: true
  - The consumer skipping the transaction after max.poll.interval.ms
  - Nothing; an operator must abort it
explain: The coordinator checks for timed-out transactions every transaction.abort.timed.out.transaction.cleanup.interval.ms.
```

```task
id: ci-two-views
title: Two views of one partition
goal: |
  The topic `ci-ledger` has a committed transaction, an aborted one and a plain record. Save what a `read_committed` reader returns to `~/lab/txn/committed.txt` with the console consumer, and everything in the partition to `~/lab/txn/everything.txt` with kcat, one value per line.
setup: |
  @include shared/txn.sh
  mkdir -p /home/learner/lab/txn
  rm -f /home/learner/lab/txn/committed.txt /home/learner/lab/txn/everything.txt
  fresh_topic ci-ledger --partitions 1
  printf 'c1\nc2\n' | kcat -b localhost:9092 -P -t ci-ledger -X transactional.id=ci-app >/dev/null 2>&1
  txn ci-app ci-ledger abort 0 a1 a2 >/dev/null 2>&1
  echo n1 | kcat -b localhost:9092 -P -t ci-ledger
hints:
  - "`kafka-console-consumer.sh ... --from-beginning --isolation-level read_committed --timeout-ms 15000 2>/dev/null > ~/lab/txn/committed.txt`"
  - "kcat reads committed by default; `-X isolation.level=read_uncommitted` changes it."
checks:
  - name: committed.txt has c1, c2, n1
    run: cat /home/learner/lab/txn/committed.txt
    expect: |
      c1
      c2
      n1
  - name: everything.txt has all five values
    run: cat /home/learner/lab/txn/everything.txt
    expect: |
      c1
      c2
      a1
      a2
      n1
solution: |
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ci-ledger --from-beginning --isolation-level read_committed --timeout-ms 15000 2>/dev/null > ~/lab/txn/committed.txt
  kcat -b localhost:9092 -C -t ci-ledger -o beginning -e -q -X isolation.level=read_uncommitted > ~/lab/txn/everything.txt
```
