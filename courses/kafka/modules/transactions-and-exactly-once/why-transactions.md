---
id: why-transactions
title: Why transactions
summary: "Idempotence stops a retry from writing a record twice, but it covers one producer session and one partition at a time. An application that reads a record, works on it and writes the result has two writes to make, the output and its own position, and a crash between them repeats the work. See the duplicate happen with the console tools, then see what Kafka's transactions promise: several partitions and the consumer's offsets, all written or none."
minutes: 30
objectives:
  - Say what idempotence covers and what it leaves open
  - Produce a duplicate from a read-process-write loop that crashes before it saves its position
  - Name the three things a Kafka transaction makes atomic, and what it does not
  - Explain why committing offsets inside the transaction is what gives exactly-once processing
sources:
  - title: "Design: message delivery semantics"
    url: https://kafka.apache.org/44/design/design/#message-delivery-semantics
  - title: "Design: using transactions"
    url: https://kafka.apache.org/44/design/design/#using-transactions
  - title: "KIP-98: Exactly Once Delivery and Transactional Messaging"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-98+-+Exactly+Once+Delivery+and+Transactional+Messaging
  - title: "Consumer configs: isolation.level, enable.auto.commit"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
---

## What idempotence already gives you

[[delivery-guarantees]] turned on the idempotent producer, and since Kafka 3.0 it is on by default. The design docs say what it does: "the broker assigns each producer an ID and deduplicates messages using a sequence number that is sent by the producer along with every message" ([design](https://kafka.apache.org/44/design/design/#message-delivery-semantics)). A retry after a lost acknowledgement no longer writes a second copy.

That promise has two edges:

- **One partition at a time.** Sequence numbers are kept per partition. If one `send()` to partition 0 succeeds and the next to partition 1 fails for good, partition 0 keeps its record. Nothing ties the two together.
- **One producer session.** The producer ID belongs to one running producer. Restart the program and it gets a new ID with fresh sequence numbers, so the broker cannot recognise a record the old instance already wrote.

Most applications do not just produce. They read a record, do something with it, and write a result, then save how far they have read. That is two writes to two different places, and idempotence makes neither of them atomic with the other.

## The read-process-write loop

The design page walks through the three orders a consumer can do its work in ([message delivery semantics](https://kafka.apache.org/44/design/design/#message-delivery-semantics)):

| Order | If it crashes in the middle | Called |
| --- | --- | --- |
| save the position, then process | records after the saved position were never processed | at-most-once |
| process, then save the position | records processed since the last save are processed again | at-least-once |
| process and save the position in one atomic step | neither | exactly-once |

The position is the consumer's **committed offset**, a record in the internal topic `__consumer_offsets` ([[consumer-groups]] reads it). When "process" means "write a record to another Kafka topic", both writes go to Kafka topics, and that is what makes the third row possible: "The consumer's position is stored as a message in an internal topic, so we can write the offset to Kafka in the same transaction as the output topics receiving the processed data."

## Make a duplicate

Build the second row with the console tools: a consumer reads `orders`, a pipe stands in for the processing, and a producer writes `orders-out`. The consumer has a group, `enricher`, but never commits, which is what a crash between the write and the commit leaves behind.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 1
Created topic orders.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders-out --partitions 1
Created topic orders-out.

$ printf 'o1\no2\no3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --group enricher --command-property enable.auto.commit=false --command-property auto.offset.reset=earliest --max-messages 3 --timeout-ms 10000 2>/dev/null | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders-out
```

The consumer's options, each one:

- **`--group enricher`**: join the consumer group `enricher`, the name its committed offsets would be stored under.
- **`--command-property enable.auto.commit=false`**: turn off the background commit that a consumer otherwise does every 5 seconds, so this run commits nothing at all. A real application with auto-commit off commits by hand after it has written its output, and a crash before that line is the case shown here.
- **`--command-property auto.offset.reset=earliest`**: with no committed offset, start at the beginning of the partition instead of its end. `--from-beginning` does the same, but the property makes the reason visible.
- **`--command-property`** sets a client config of the consumer. It is the name Kafka 4.2 gave the old `--consumer-property`, which still works until 5.0 but prints a deprecation notice on standard output ([[first-steps]]). In a pipe like this one that notice would travel into the producer and become a record of `orders-out`, so use the new name.
- **`--max-messages 3`**: stop after three records, so the command returns.
- **`--timeout-ms 10000`**: a hard stop in case fewer than three records arrive, so the pipe can never wait for ever.
- **`2>/dev/null`**: drop what the consumer writes to standard error, a notice about the newer group protocol, the `TimeoutException` lines if the timeout ends it, and its `Processed a total of 3 messages` line, so only the values flow into the producer. The console producer reads the pipe and prints nothing.

The group has no committed offset after that run, so the next run starts from the beginning again, as a restarted application would:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group enricher

Consumer group 'enricher' has no active members.

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --group enricher --command-property enable.auto.commit=false --command-property auto.offset.reset=earliest --max-messages 3 --timeout-ms 10000 2>/dev/null | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic orders-out

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders-out --from-beginning --timeout-ms 5000 2>/dev/null
o1
o2
o3
o1
o2
o3
```

`describe` prints one line and no table: the group exists, nobody is in it, and it has no committed offset for any partition, so there is no row to show. The second run therefore started at the beginning of `orders` again, as a restarted application with nothing committed would.

`orders-out` holds six records for three orders: each order went out twice, once per run, in the same order.

Each producer was idempotent, and still the output has duplicates, because the duplicate is not a retry of one send: it is a second, separate send by a second producer. Idempotence cannot help here, and committing more often only makes the window smaller. To close it, the output records and the consumer's offset have to be written together.

## What a transaction makes atomic

KIP-98, which added transactions in Kafka 0.11, states the goal: "a set of messages may be considered consumed only if the entire 'consume-transform-produce' executed in its entirety" ([KIP-98](https://cwiki.apache.org/confluence/display/KAFKA/KIP-98+-+Exactly+Once+Delivery+and+Transactional+Messaging)). A Kafka transaction groups three kinds of write into one unit:

1. **Records to several partitions**, of one topic or of several: "the producer supports the ability to send messages atomically to multiple topic partitions using transactions, so that either all messages are successfully written or none of them are" ([design](https://kafka.apache.org/44/design/design/#message-delivery-semantics)).
2. **The consumer's offsets**, sent through the producer into `__consumer_offsets` as part of the same transaction.
3. **A guarantee across restarts**: a stable name, the `transactional.id`, lets a restarted instance finish or abort whatever the previous instance left open, and fences the old one off if it is still running. The third lesson covers it.

The design page is careful about who is transactional: "In Kafka, the consumer and producer are separate, and it is only the producer which is transactional. It is however able to make transactional updates to the consumer's position (confusingly called the 'committed offset'), and it is this which gives the overall exactly-once behavior" ([using transactions](https://kafka.apache.org/44/design/design/#using-transactions)).

So the loop becomes: poll a batch of records, begin a transaction, send the outputs, send the consumer's new offsets to the transaction, commit. If anything fails, abort: the outputs are marked aborted and the offsets do not move, so the next attempt starts from the same records.

## What a transaction does not do

Three limits shape the rest of this module:

- **Records are written at once, not at commit.** A transaction's records go into the partitions as they are sent, with the others' records around them. Commit and abort are decided later by small **marker** records. A consumer that wants only committed data must ask for it with `isolation.level=read_committed`; the default, `read_uncommitted`, returns everything ([consumer configs](https://kafka.apache.org/44/configuration/consumer-configs/)). The fourth lesson shows both.
- **Only Kafka writes are inside it.** An email sent, a row written to PostgreSQL or a call to a payment API in the middle of the loop happens once per attempt, committed or aborted. "Exactly-once delivery for other destination systems generally requires cooperation with such systems" ([design](https://kafka.apache.org/44/design/design/#message-delivery-semantics)). The last lesson covers what to do instead.
- **An abort does not rewind the consumer.** The offsets in `__consumer_offsets` stay where they were, but the consumer object in memory has already moved past the records it polled. "In the event of a transaction abort, the application's state and in particular the current position of the consumer must be reset explicitly" ([using transactions](https://kafka.apache.org/44/design/design/#using-transactions)). The second lesson's Java loop does it.

```note Exactly once, the name
Kafka calls the result **exactly-once semantics** (EOS). It means the effect of each input record appears once in Kafka's output and offsets, even though the processing may run more than once. Other systems call that "effectively once", which says the same more honestly.
```

```mistakes
- **Thinking idempotence removes the duplicates of a restart.** It covers retries of one producer session; a new session, or a second send of the same data, is a new record.
- **Committing offsets more often to fix duplicates.** It shrinks the window but cannot close it; the output and the offset need one atomic write.
- **Expecting a transaction to hide its records from every consumer.** Only `read_committed` consumers skip uncommitted and aborted records.
- **Expecting a transaction to undo an external side effect.** Only writes to Kafka are in it.
```

## Practice

```quiz
id: wt-idem-limit
question: An idempotent producer writes a record, and the application then crashes and restarts. The restarted application sends the same record again. What does the broker do?
options:
  - It drops the second copy, because idempotence deduplicates it
  - text: It writes the second copy; the new session has a new producer ID and fresh sequence numbers
    correct: true
  - It rejects the producer with an error
  - It waits for a transaction marker
explain: Idempotence deduplicates retries within one producer session and one partition.
```

```quiz
id: wt-order
question: A consumer processes a batch, writes its output, and then crashes before it commits its offset. Which delivery semantics does that order give?
options:
  - At-most-once
  - text: At-least-once
    correct: true
  - Exactly-once
  - None; the records are lost
explain: The restarted consumer starts from the last committed offset and processes the batch again.
```

```quiz
id: wt-atomic
question: Which of these can one Kafka transaction make atomic? Choose all that apply.
options:
  - text: Records written to two partitions of different topics
    correct: true
  - text: The consumer group's committed offsets for the input partitions
    correct: true
  - A row inserted into PostgreSQL by the same program
  - An HTTP call to a payment service
explain: Only writes to Kafka, the output records and the offsets in __consumer_offsets, are in the transaction.
```

```quiz
id: wt-who
question: According to the design docs, which client is transactional?
options:
  - The consumer
  - Both, coordinated by the group coordinator
  - text: Only the producer, which also writes the consumer's offsets into the transaction
    correct: true
  - Neither; the broker is
explain: The consumer reads; the producer writes outputs and offsets in one transaction.
```

```task
id: wt-duplicate
title: Make the duplicate
goal: |
  The topic `wt-in` holds three orders, `a1`, `a2` and `a3`. Copy them into `wt-out` with a console consumer in the group `wt-copier` piped into a console producer, with auto-commit off so the group commits nothing, and run the same copy a second time. `wt-out` should end up with every order twice.
setup: |
  @include shared/txn.sh
  fresh_topic wt-in --partitions 1
  fresh_topic wt-out --partitions 1
  printf 'a1\na2\na3\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic wt-in
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group wt-copier >/dev/null 2>&1 || true
hints:
  - "`--command-property enable.auto.commit=false --command-property auto.offset.reset=earliest --max-messages 3 --timeout-ms 10000`; use `--command-property`, not the deprecated `--consumer-property`, whose notice goes to standard output and would end up in `wt-out` too."
  - "Pipe the consumer's standard output into `kafka-console-producer.sh --topic wt-out`, and send its standard error to `/dev/null`."
checks:
  - name: wt-out has every order twice
    run: kcat -b localhost:9092 -C -t wt-out -o beginning -e -q | sort | uniq -c | awk '{print $2, $1}'
    expect: |
      a1 2
      a2 2
      a3 2
    within: 20
solution: |
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic wt-in --group wt-copier --command-property enable.auto.commit=false --command-property auto.offset.reset=earliest --max-messages 3 --timeout-ms 10000 2>/dev/null | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic wt-out
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic wt-in --group wt-copier --command-property enable.auto.commit=false --command-property auto.offset.reset=earliest --max-messages 3 --timeout-ms 10000 2>/dev/null | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic wt-out
```
