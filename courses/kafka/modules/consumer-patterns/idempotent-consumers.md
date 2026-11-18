---
id: idempotent-consumers
title: Idempotent consumers
summary: "At-least-once means the same record can arrive twice, so the consumer has to make the second time harmless. There are two ways, and Enterprise Integration Patterns names both: remove duplicates explicitly, by remembering the ids of events already applied, or make the effect idempotent by nature, a set or an upsert rather than an add. Both only work when the duplicate check and the effect are one write, which is also how a consumer gets an exactly-once effect: store the offset in the same place as the output."
minutes: 40
objectives:
  - Tell an effect that is idempotent by nature (set, upsert) from one that is not (add, send), and show the difference on a topic with duplicates
  - Deduplicate by an event id carried in a header, and say why the key is often not the event id
  - Keep the record of what was applied in the same write as the effect, and show the gap when it is not
  - Store the offset with the result, so that a restart neither repeats nor skips, and read the next offset from there
  - Say how long a deduplication store must remember, and where the outbox pattern fits
sources:
  - title: "Enterprise Integration Patterns: Idempotent Receiver"
    url: https://www.enterpriseintegrationpatterns.com/patterns/messaging/IdempotentReceiver.html
  - title: "Confluent Event Streaming Patterns: Idempotent Reader (vendor source)"
    url: https://developer.confluent.io/patterns/event-processing/idempotent-reader/
  - title: "Design: message delivery semantics"
    url: https://kafka.apache.org/44/design/design/
  - title: "KafkaConsumer (Javadoc): storing offsets outside Kafka"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/KafkaConsumer.html
  - title: "kcat format.c: %h and %T turn on api.version.request"
    url: https://github.com/edenhill/kcat/blob/master/format.c
resources:
  - title: "Uber Engineering: Building Reliable Reprocessing and Dead Letter Queues with Apache Kafka"
    url: https://www.uber.com/blog/reliable-reprocessing/
    kind: article
    note: "A production write-up that states the rule plainly: \"at-least-once message delivery necessitates consumer dependency idempotency.\""
---

## Where the second copy comes from

A consumer can see the same event twice for reasons on both sides of the log:

- **Its own crash or rebalance**, between processing and committing (the previous lesson). The log holds one copy; the consumer reads it twice.
- **A producer that sent twice**, an application resend after a timeout, or a restarted producer redoing its work ([[delivery-guarantees]]). The log holds two copies at two offsets, and the idempotent producer could not catch them: it drops only its own retries of one send, and a second `send()` of the same event, or a new producer session, is a new record to it.
- **An operator replay**, a `--reset-offsets` back in time after a bug fix ([[consumer-groups]]). Every record since that point arrives again, on purpose.

The first kind has the same offset both times; the other two do not. So deduplicating by offset catches only the first kind. To catch all three, the consumer needs something in the record that says which event it is.

Enterprise Integration Patterns calls the answer an Idempotent Receiver: "Design a receiver to be an Idempotent Receiver--one that can safely receive the same message multiple times." It names two ways to get there: "Explicit "de-duping", i.e. the removal of duplicate messages", and "Defining the message semantics to support idempotency." This lesson does both, then makes them crash-proof.

## Idempotent by nature: set, not add

Some effects are harmless to repeat. "Account `acct-a` has a balance of 40" applied twice leaves 40. "Add 10 to `acct-a`" applied twice adds 20. The first is a **set** (or, in a database, an **upsert**: insert the row, or replace it if the key exists); the second is an **add**, like sending an email or charging a card, where each repeat is another effect.

Two topics carry the same three account changes, one as balances and one as credits, and each has one record written twice, as a producer's resend would:

```console runnable
$ mkdir -p ~/lab/patterns && cd ~/lab/patterns

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic balances --partitions 1
Created topic balances.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic credits --partitions 1
Created topic credits.

$ printf 'acct-a:10\nacct-b:5\nacct-a:30\nacct-a:30\n' | kcat -b localhost:9092 -P -t balances -p 0 -K:

$ printf 'acct-a:10\nacct-b:5\nacct-a:20\nacct-a:20\n' | kcat -b localhost:9092 -P -t credits -p 0 -K:
```

`balances` says what each balance is after each change; `credits` says what each change was. The last record of each is the duplicate. Apply both the naive way, reading every record:

```console runnable
$ kcat -b localhost:9092 -C -t balances -p 0 -o beginning -e -q -f '%k %s\n' | awk '{bal[$1] = $2} END {for (a in bal) print a, bal[a]}' | sort
acct-a 30
acct-b 5

$ kcat -b localhost:9092 -C -t credits -p 0 -o beginning -e -q -f '%k %s\n' | awk '{bal[$1] += $2} END {for (a in bal) print a, bal[a]}' | sort
acct-a 50
acct-b 5
```

- **`-o beginning -e`**: read the whole partition and exit at its end.
- **`awk '{bal[$1] = $2} ...'`**: for each line, set the account's balance to the value; at the end print every account. That is an upsert keyed by account.
- **`awk '{bal[$1] += $2} ...'`**: add the value to the account's balance instead.

The balances are right, 30 and 5. The credits say `acct-a` has 50, when the real credits were 10 and 20. Same events, same duplicate; one design shrugged it off and the other booked it. That is the first lesson of idempotent consumers: **where you can, publish state, or turn the effect into a set**. "Mark order 7 as shipped" is idempotent; "ship one more parcel" is not.

In a database the set is an upsert:

```sql
INSERT INTO balances (account, balance) VALUES ('acct-a', 30)
ON CONFLICT (account) DO UPDATE SET balance = EXCLUDED.balance;
```

A set has one weakness: order. If an older balance arrives after a newer one, a retry topic's doing in the fourth lesson, the set writes the old value back. The usual guard is a version: carry a version or the source's offset in the record, and update only when it is newer, `... DO UPDATE SET balance = EXCLUDED.balance, version = EXCLUDED.version WHERE balances.version < EXCLUDED.version`.

## Explicit deduplication by event id

Not every effect can become a set. A credit is an add; an email is an email. For those, the consumer remembers which events it has applied and skips the ones it has seen.

It needs an **event id**: something the producer gives each event once, and keeps when it sends the event again. The record's **key** is often not that id. Records are keyed by what must stay in order, the account, the order, the device ([[topics-partitions-and-offsets]]), so many events share a key. The event id belongs in the value or in a **header**. Write credits keyed by account, each with an `event-id` header, and one event sent twice:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic credits-v2 --partitions 1
Created topic credits-v2.

$ printf '10\n' | kcat -b localhost:9092 -P -t credits-v2 -p 0 -k acct-a -H event-id=e1

$ printf '5\n' | kcat -b localhost:9092 -P -t credits-v2 -p 0 -k acct-b -H event-id=e2

$ printf '20\n' | kcat -b localhost:9092 -P -t credits-v2 -p 0 -k acct-a -H event-id=e3

$ printf '20\n' | kcat -b localhost:9092 -P -t credits-v2 -p 0 -k acct-a -H event-id=e3

$ kcat -b localhost:9092 -C -t credits-v2 -p 0 -o beginning -e -q -f '%o %k %s %h\n'
%4|1794682010.109|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
0 acct-a 10 event-id=e1
1 acct-b 5 event-id=e2
2 acct-a 20 event-id=e3
3 acct-a 20 event-id=e3
```

- **`-k acct-a`**: every record of this run gets the key `acct-a`.
- **`-H event-id=e1`**: and the header `event-id` with the value `e1`.
- **`%h`**: prints the headers as `name=value` pairs, separated by commas.
- **The `%4|...|CONFWARN|` line** is librdkafka's warning on stderr, which [[first-steps]] explained. It appears here and not in the reads above because kcat turns on `api.version.request` itself when the format has `%h` or `%T`, and this librdkafka marks that setting deprecated. It changes nothing in what is read, and it never reaches a pipe or a file, which carry only stdout.

Offsets 2 and 3 are different records with the same event. A consumer that dedups by offset would apply both. One that dedups by event id applies one:

```console runnable
$ touch applied.txt

$ kcat -b localhost:9092 -C -t credits-v2 -p 0 -o beginning -e -q -f '%h %k %s\n' | sed 's/^event-id=//' | while read -r id acct amount; do grep -q "^$id " applied.txt || echo "$id $acct $amount" >> applied.txt; done
%4|1794682010.699|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.

$ cat applied.txt
e1 acct-a 10
e2 acct-b 5
e3 acct-a 20
```

- **`-f '%h %k %s\n'`** and **`sed 's/^event-id=//'`**: each line becomes `e1 acct-a 10`: event id, account, amount.
- **`while read -r id acct amount`**: one loop turn per record, with the three fields in three variables.
- **`grep -q "^$id " applied.txt || echo ... >> applied.txt`**: if a line starting with this event id is already in the file, do nothing; otherwise apply the event by appending it.

Run the same command again, a full replay, and `applied.txt` does not change: every id is already there. Sum the amounts and `acct-a` has 30, as it should.

```console runnable
$ awk '{bal[$2] += $3} END {for (a in bal) print a, bal[a]}' applied.txt | sort
acct-a 30
acct-b 5
```

### The check and the effect must be one write

Look at what made that safe. The file `applied.txt` is both the effect (the credits booked) and the record of which events were booked. Appending one line does both at once. Split them, and the gap from the previous lesson comes back in a new place:

```text
apply the credit          <- crash here: credited, not marked
mark e3 as seen
```

A crash between the two lines books the credit, forgets that it did, and books it again on the replay. So the rule for explicit deduplication is: **the seen-ids store and the effect live in the same transaction**. In a database, the event id is a column with a unique constraint in the table the effect writes to, or a `processed_events` table written in the same transaction:

```sql
BEGIN;
INSERT INTO processed_events (event_id) VALUES ('e3');   -- fails on a duplicate, so the transaction rolls back
UPDATE accounts SET balance = balance + 20 WHERE account = 'acct-a';
COMMIT;
```

An email cannot join a database transaction. For effects like that, the best a consumer can do is ask the other side to deduplicate: send the event id as an idempotency key, which many payment and email APIs accept, so a repeat with the same key is recognised there.

### How long to remember

The seen-ids store grows with every event. It must remember an id for as long as a duplicate can still arrive: through the longest replay you would do (often the topic's retention), and through a producer's resends, which come within minutes. Common choices are a table with a time-to-live on each row, or a compacted Kafka topic keyed by event id, which keeps one record per id ([[compaction-and-tables]]). Forgetting too early turns a late duplicate into a double effect; remembering for ever is a storage bill.

## Storing the offset with the result

Deduplication handles repeats. There is a second way to avoid them altogether, for consumers whose output lives in one store: write the offset into that store, in the same write as the result. The design page calls it the simpler and more general way: "letting the consumer store its offset in the same place as its output." The Javadoc's section on it says the consumer "need not use Kafka's built-in offset storage, it can store offsets in a store of its own choosing". When the result and the offset are written together, a crash loses either both or neither, so there is nothing to repeat and nothing to skip.

The lab's version: a consumer that keeps a running total of amounts. Its whole state is one line, `next total`, the next offset to read and the sum so far. Each batch reads from `next`, adds, and replaces the line in one atomic step:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic amounts --partitions 1
Created topic amounts.

$ printf '5\n10\n15\n20\n25\n30\n' | kcat -b localhost:9092 -P -t amounts -p 0

$ echo '0 0' > sum.state
```

One batch:

```console runnable
$ read next total < sum.state; kcat -b localhost:9092 -C -t amounts -p 0 -o "$next" -c 3 -e -q -f '%o %s\n' | awk -v n="$next" -v t="$total" '{t += $2; n = $1 + 1} END {print n, t}' > sum.tmp && mv sum.tmp sum.state

$ cat sum.state
3 30
```

- **`read next total < sum.state`**: load the state: next offset 0, total 0.
- **`kcat ... -o "$next" -c 3 -e`**: read up to three records from there. This consumer never asks Kafka for a committed offset; its position is in its own file. In the Java client the same thing is `seek(partition, next)` after the partition is assigned.
- **`awk -v n="$next" -v t="$total" '{t += $2; n = $1 + 1} END {print n, t}'`**: add each amount and remember the offset after it; print the new state. Starting from `n` and `t` means an empty batch prints the old state unchanged.
- **`> sum.tmp && mv sum.tmp sum.state`**: write the new state to a temporary file, then rename it over the old one. A rename within one file system is atomic: a reader sees the old line or the new one, never half of each.

Whatever stops this consumer, the state is consistent. Kill it before the `mv`, and `sum.state` still says `0 0`: the next run reads offsets 0 to 2 again and adds them to 0, which is not a duplicate because the first try left no trace. Kill it after, and it says `3 30`: the next run starts at 3. Run it once more:

```console runnable
$ read next total < sum.state; kcat -b localhost:9092 -C -t amounts -p 0 -o "$next" -c 3 -e -q -f '%o %s\n' | awk -v n="$next" -v t="$total" '{t += $2; n = $1 + 1} END {print n, t}' > sum.tmp && mv sum.tmp sum.state

$ cat sum.state
6 105
```

All six amounts, each counted once: 5 + 10 + 15 + 20 + 25 + 30 = 105. The result is exactly-once even though delivery is at-least-once, because the effect and the position cannot disagree. A database does the same with the offset in a table updated in the same transaction as the rows; a consumer that restarts reads its position from there, not from `__consumer_offsets`.

Two costs come with it. The group's committed offsets no longer say where the consumer is, so lag in `kafka-consumer-groups.sh` is wrong unless the consumer also commits to Kafka (only for monitoring). And on every assignment, after a rebalance too, the consumer must `seek()` each new partition to its stored position.

## Where the outbox fits

The same problem appears the other way round in a consumer that writes to its database and then publishes an event: the row is written, the publish fails, or the publish succeeds and the row is rolled back. The **transactional outbox** solves it by writing the event as a row in an outbox table in the same database transaction, and letting change data capture publish the outbox to Kafka ([[change-data-capture]]). The publish then happens at least once, so the consumers downstream are idempotent consumers, and the circle closes.

For consumers that read Kafka and write only Kafka, a transaction can commit the output records and the consumer's offsets together ([[transactions-and-exactly-once]]). Confluent's Idempotent Reader pattern, a vendor source, points there: "EOS allows Event Streaming Applications to process data without loss or duplication", with the condition that "A solution that requires EOS guarantees must enable EOS at all stages of the pipeline, not just on the reader." Outside Kafka, the tools are the ones in this lesson.

```mistakes
- **Deduplicating by offset.** It catches a consumer's own repeats, not a producer's resend or a replay, which arrive at new offsets.
- **Using the record key as the event id.** Keys group events for ordering; many events share one. Carry an event id in a header or the value.
- **Marking an event as seen in a separate write from its effect.** A crash between the two applies it twice. Make them one transaction.
- **Publishing adds where a set would do.** "balance is 40" survives a duplicate; "add 10" does not.
- **Forgetting seen ids too early.** A duplicate that arrives after the id expired is applied again; keep ids for the longest replay you would do.
- **Storing offsets in your database but monitoring lag from Kafka.** The group's commits are stale unless you also commit there.
```

## Practice

```quiz
id: ic-nature
question: Which of these effects is idempotent by nature?
options:
  - Sending a "your order shipped" email
  - Adding the amount of a deposit to an account balance
  - text: Setting order 7's status to shipped
    correct: true
  - Appending the record to a log file
explain: A set leaves the same state however many times it runs; the others repeat their effect.
```

```quiz
id: ic-offset-dedup
question: A producer timed out, resent an event, and both copies were written. Why does a consumer that skips offsets it has already processed still apply the event twice?
options:
  - text: The two copies are at different offsets, so neither looks processed
    correct: true
  - The consumer's commit was lost
  - The idempotent producer gave both copies the same offset
  - Kafka redelivers the first copy after the second
explain: Only an id that the producer keeps across resends identifies the event.
```

```quiz
id: ic-one-write
question: A consumer inserts the event id into processed_events, then, in a separate transaction, updates the account. It crashes between the two. What happens on replay?
options:
  - The event is applied twice
  - text: The event is never applied, because its id is already marked as processed
    correct: true
  - The database rolls back the first transaction
  - Kafka skips the event
explain: Split the other way round it would apply twice. Either order of two separate writes leaves a gap; the id and the effect belong in one transaction.
```

```quiz
id: ic-store-offset
question: A consumer writes its results and the next offset to a database in one transaction and seeks to that offset on startup. What guarantee does its effect have?
options:
  - At-most-once
  - At-least-once, with duplicates after a crash
  - text: Exactly-once for the effect in that database, even though records may be read more than once
    correct: true
  - None, because it does not commit to Kafka
explain: The design page says to "store its offset in the same place as its output"; the result and the position cannot disagree.
```

```quiz
id: ic-remember
question: How long should a consumer remember the event ids it has applied?
options:
  - Until the next commit
  - Five seconds, the auto-commit interval
  - text: As long as a duplicate can still arrive, through producer resends and the longest replay you would do
    correct: true
  - For ever, always
explain: An id forgotten too early lets a late duplicate through; for ever only costs storage you may not need.
```

```task
id: ic-dedup
title: Apply each deposit once
goal: |
  The topic `deposits` (one partition) holds six deposits keyed by account, each with an `event-id` header. Two events were sent twice. Write `~/lab/patterns/deposits.txt` with one line per event, `EVENT-ID ACCOUNT AMOUNT` separated by single spaces, in the order the events first appear, each event once. Your command must be safe to run again: a second run must leave the file unchanged.
setup: |
  @include shared/reset.sh
  clean_lab deposits.txt
  fresh_topic deposits 1
  printf '10\n' | kcat -b localhost:9092 -P -t deposits -p 0 -k acct-a -H event-id=d1
  printf '5\n' | kcat -b localhost:9092 -P -t deposits -p 0 -k acct-b -H event-id=d2
  printf '10\n' | kcat -b localhost:9092 -P -t deposits -p 0 -k acct-a -H event-id=d1
  printf '20\n' | kcat -b localhost:9092 -P -t deposits -p 0 -k acct-a -H event-id=d3
  printf '5\n' | kcat -b localhost:9092 -P -t deposits -p 0 -k acct-b -H event-id=d2
  printf '1\n' | kcat -b localhost:9092 -P -t deposits -p 0 -k acct-b -H event-id=d4
hints:
  - "`kcat -b localhost:9092 -C -t deposits -p 0 -o beginning -e -q -f '%h %k %s\\n'` prints `event-id=d1 acct-a 10`; `sed 's/^event-id=//'` strips the header name."
  - "In a `while read -r id acct amount` loop, append only when `grep -q \"^$id \" ~/lab/patterns/deposits.txt` finds nothing. `touch` the file first."
checks:
  - name: deposits.txt holds each event once, in order
    run: cat /home/learner/lab/patterns/deposits.txt
    expect: |
      d1 acct-a 10
      d2 acct-b 5
      d3 acct-a 20
      d4 acct-b 1
solution: |
  touch ~/lab/patterns/deposits.txt
  kcat -b localhost:9092 -C -t deposits -p 0 -o beginning -e -q -f '%h %k %s\n' | sed 's/^event-id=//' | while read -r id acct amount; do grep -q "^$id " ~/lab/patterns/deposits.txt || echo "$id $acct $amount" >> ~/lab/patterns/deposits.txt; done
  kcat -b localhost:9092 -C -t deposits -p 0 -o beginning -e -q -f '%h %k %s\n' | sed 's/^event-id=//' | while read -r id acct amount; do grep -q "^$id " ~/lab/patterns/deposits.txt || echo "$id $acct $amount" >> ~/lab/patterns/deposits.txt; done
```

```task
id: ic-state
title: Keep the offset with the result
optional: true
goal: |
  The topic `meter` (one partition) holds six readings. `~/lab/patterns/meter.state` holds `0 0`: the next offset to read and the total so far. Consume the topic in two batches of three, each time reading from the offset stored in `meter.state` and replacing the file, atomically, with the new next offset and total. Do not commit anything to Kafka.
setup: |
  @include shared/reset.sh
  clean_lab meter.state meter.tmp
  fresh_topic meter 1
  printf '4\n8\n15\n16\n23\n42\n' | kcat -b localhost:9092 -P -t meter -p 0
  echo '0 0' > /home/learner/lab/patterns/meter.state
hints:
  - "`read next total < ~/lab/patterns/meter.state` loads the state; `kcat ... -o \"$next\" -c 3 -e -q -f '%o %s\\n'` reads the batch."
  - "`awk -v n=\"$next\" -v t=\"$total\" '{t += $2; n = $1 + 1} END {print n, t}' > meter.tmp && mv meter.tmp meter.state` writes the new state in one step."
checks:
  - name: meter.state says next offset 6, total 108
    run: cat /home/learner/lab/patterns/meter.state
    expect: "6 108"
solution: |
  cd ~/lab/patterns
  read next total < meter.state; kcat -b localhost:9092 -C -t meter -p 0 -o "$next" -c 3 -e -q -f '%o %s\n' | awk -v n="$next" -v t="$total" '{t += $2; n = $1 + 1} END {print n, t}' > meter.tmp && mv meter.tmp meter.state
  read next total < meter.state; kcat -b localhost:9092 -C -t meter -p 0 -o "$next" -c 3 -e -q -f '%o %s\n' | awk -v n="$next" -v t="$total" '{t += $2; n = $1 + 1} END {print n, t}' > meter.tmp && mv meter.tmp meter.state
```
