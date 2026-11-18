---
id: processing-guarantees
title: "Commit before or after: the consumer's guarantee"
summary: "A consumer does three things with every batch: it reads the records, it processes them, and it saves its position. Kafka leaves the order to you. Process then commit is at-least-once, and a crash between the two processes the same records again; commit then process is at-most-once, and the same crash loses them. This lesson builds a small consumer by hand from kcat and kafka-consumer-groups.sh, so each of the three steps is a command you can stop between, and crashes it on purpose both ways."
minutes: 35
objectives:
  - Name the three steps of consuming and say which guarantee each order of them gives
  - Build a bounded consumer from `kcat -C -o N -c N -e` and commit by hand with `--reset-offsets --to-offset --execute`
  - Crash between processing and committing, and find the records that were processed twice
  - Crash between committing and processing, and find the records that were lost
  - Size the window of duplicates by how often a consumer commits, and say what a rebalance adds
sources:
  - title: "Design: the consumer and message delivery semantics"
    url: https://kafka.apache.org/44/design/design/
  - title: "Consumer configs"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "KafkaConsumer (Javadoc): offsets, manual offset control, storing offsets outside Kafka"
    url: https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/KafkaConsumer.html
  - title: "ConsoleConsumer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/ConsoleConsumer.java
resources:
  - title: "Enterprise Integration Patterns: Idempotent Receiver"
    url: https://www.enterpriseintegrationpatterns.com/patterns/messaging/IdempotentReceiver.html
    kind: book
    note: The classic statement of the problem this lesson creates on purpose, and its two cures.
---

## Three steps, and an order

[[consumer-groups]] showed what a commit is: the group's coordinator storing "this group continues at offset N" for a partition. This module is about what a consumer does around that commit, and what goes wrong when it crashes, retries, or meets a record it cannot handle.

The design page reduces every consumer to three steps. It reads records, it processes them (writes a row, sends an email, calls a service), and it saves its position. Kafka does not decide the order; the program does. The page names both choices:

- "It can read the messages, then save its position in the log, and finally process the messages." A crash after saving and before processing means the next owner of the partition starts after records nobody processed: **at-most-once**.
- "It can read the messages, process the messages, and finally save its position." A crash after processing and before saving means the next owner processes them again: **at-least-once**.

And it states the default plainly: "Kafka guarantees at-least-once delivery by default." That is a promise about delivery, and it puts the duplicates on your side of the line. The rest of this module is about living with them.

Why does Kafka put this on the consumer? Because of how it tracks progress. The design page explains that in Kafka "the position of a consumer in each partition is just a single integer, the offset of the next message to consume." A broker that tracks every message instead has to know which ones were acknowledged, and the page lists what that costs: if the broker marks a message consumed as soon as it sends it, a consumer that crashes means "that message will be lost"; if it waits for an acknowledgement, a consumer that "processes the message but fails before it can send an acknowledgement" gets it twice. One integer per partition is cheap, lets a consumer "deliberately rewind back to an old offset and re-consume data", and leaves the window between processing and saving to the program.

## A consumer you can stop between steps

A real consumer runs the three steps inside one program, so you never see the gaps. The lab builds one from two tools you know, so that each step is a separate command and a "crash" is just not typing the next one:

| Step | Tool | What it does here |
| --- | --- | --- |
| find the position | `kafka-consumer-groups.sh --describe` | reads the group's committed offset for the partition |
| read | `kcat -C -o N -c 3 -e` | fetches up to three records starting at that offset, then exits |
| process | `>>` into a file | stands for the real work: a ledger the consumer appends to |
| save the position | `kafka-consumer-groups.sh --reset-offsets --to-offset N --execute` | commits N for the group |

The last row deserves a word. `--reset-offsets --execute` writes the group's offsets through the coordinator, the same commit record a client's `commitSync()` writes. The tool refuses while the group has live members, but kcat without `-G` never joins the group: it reads the partition directly, so the group stays `Empty` and every reset goes through. In a real program the commit is `commitSync()`; here it is a command you can choose not to run.

Set up a topic with five payments and a group `ledger` that starts at offset 0:

```console runnable
$ mkdir -p ~/lab/patterns && cd ~/lab/patterns

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments --partitions 1
Created topic payments.

$ printf 'pay-1:10\npay-2:25\npay-3:7\npay-4:40\npay-5:3\n' | kcat -b localhost:9092 -P -t payments -p 0 -K:

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group ledger --topic payments:0 --to-offset 0 --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
ledger          payments        0          0
```

- **`-K:`**: split each line at the first `:` into key and value, so `pay-1` is the key and `10` the value.
- **`--reset-offsets --group ledger --topic payments:0 --to-offset 0 --execute`**: a group that does not exist yet is created by its first commit. `ledger` now has a committed offset of 0 on partition 0, and no members.

### One batch, done right

Step one, find where the group is:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group ledger 2>/dev/null | awk '$1=="ledger" && $3==0 {print $4}'
0
```

`--describe` prints one row per partition with `GROUP TOPIC PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG ...`; the `awk` keeps the `ledger` row for partition 0 and prints its fourth column, the committed offset. `2>/dev/null` hides the "has no active members" line the tool prints for a group without members.

Step two, read a batch of three from there:

```console runnable
$ kcat -b localhost:9092 -C -t payments -p 0 -o 0 -c 3 -e -q -f '%o %k %s\n' > batch.txt

$ cat batch.txt
0 pay-1 10
1 pay-2 25
2 pay-3 7
```

- **`-C -t payments -p 0`**: consume partition 0 of `payments`.
- **`-o 0`**: start at offset 0, the committed position. kcat takes the offset as a number here; it does not read the group's commit itself, which is exactly why step one exists.
- **`-c 3`**: stop after three records, the stand-in for one `poll()` returning a batch, the way `max.poll.records` caps one.
- **`-e`**: exit at the end of the partition if it comes first. Every kcat read in this module has `-e` or `-c`, so none of them can wait for ever.
- **`-q`**: no "Reached end of topic" messages.
- **`-f '%o %k %s\n'`**: print offset, key and value, one record per line, so the next steps can read the offset back.

Step three, process: append the payments to the ledger.

```console runnable
$ cut -d' ' -f2,3 batch.txt >> ledger.txt

$ cat ledger.txt
pay-1 10
pay-2 25
pay-3 7
```

Step four, save the position. The rule from [[consumer-groups]] holds: "The committed offset should always be the offset of the next message that your application will read", so the last offset in the batch plus one:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group ledger --topic payments:0 --to-offset $(( $(tail -n 1 batch.txt | cut -d' ' -f1) + 1 )) --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
ledger          payments        0          3
```

`tail -n 1 batch.txt | cut -d' ' -f1` is the last offset read, 2, and `$(( ... + 1 ))` makes it 3. That order, read, process, commit, is at-least-once.

## Crash between processing and committing

Now the second batch, but the "consumer" dies after processing and before its commit:

```console runnable
$ kcat -b localhost:9092 -C -t payments -p 0 -o 3 -c 3 -e -q -f '%o %k %s\n' > batch.txt

$ cut -d' ' -f2,3 batch.txt >> ledger.txt
```

Only two records were left, so `-e` ended the read after offsets 3 and 4. The ledger has them. The commit never ran: that is the crash. The group still says 3:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group ledger 2>/dev/null | awk '$1=="ledger" {print $3, $4, $5, $6}'
0 3 5 2
```

Partition 0, committed 3, log end 5, lag 2. Whoever takes over, a restart of the same program or another member after a rebalance, does what the consumer always does: starts at the commit.

```console runnable
$ kcat -b localhost:9092 -C -t payments -p 0 -o 3 -c 3 -e -q -f '%o %k %s\n' > batch.txt

$ cut -d' ' -f2,3 batch.txt >> ledger.txt

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group ledger --topic payments:0 --to-offset 5 --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
ledger          payments        0          5

$ sort ledger.txt | uniq -d
pay-4 40
pay-5 3
```

`sort | uniq -d` prints every line that appears more than once. Two payments were booked twice. Nothing was lost, and nothing in Kafka misbehaved: the log holds each payment once, and the consumer read two of them twice because it had not said it was done. The cure is not a better commit; it is a consumer for which the second time does no harm, the next lesson.

## Crash between committing and processing

Turn the order round. A second group, `fast-ledger`, commits as soon as it has read, and dies before processing:

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group fast-ledger --topic payments:0 --to-offset 0 --execute > /dev/null

$ kcat -b localhost:9092 -C -t payments -p 0 -o 0 -c 3 -e -q -f '%o %k %s\n' > batch.txt

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group fast-ledger --topic payments:0 --to-offset 3 --execute > /dev/null
```

The batch was read and committed, and the processing step never ran. On restart the group starts at 3:

```console runnable
$ kcat -b localhost:9092 -C -t payments -p 0 -o 3 -c 3 -e -q -f '%o %k %s\n' | cut -d' ' -f2,3 > fast-ledger.txt

$ cat fast-ledger.txt
pay-4 40
pay-5 3
```

`pay-1`, `pay-2` and `pay-3` are in the log and in nobody's ledger. That is at-most-once: never twice, sometimes never. It suits data where a gap costs less than a repeat, such as metrics samples or a live position on a map, and almost nothing that involves money.

| Order | Crash in the gap | Guarantee | Fits |
| --- | --- | --- | --- |
| read, process, commit | records processed again | at-least-once | almost everything, with idempotent processing |
| read, commit, process | records never processed | at-most-once | data where a loss is cheaper than a repeat |
| process and commit as one write | nothing to repeat or lose | exactly-once effect | output and offset in the same store, or Kafka transactions |

The third row is the design page's way out: "letting the consumer store its offset in the same place as its output." The next lesson builds it in a file; for output that goes to Kafka, transactions do it ([[transactions-and-exactly-once]]).

## How big the window is

A crash repeats everything processed since the last commit. So the window of duplicates is set by how often the consumer commits:

- **Automatic commits**: `enable.auto.commit` defaults to true, and `auto.commit.interval.ms` to 5000: "The frequency in milliseconds that the consumer offsets are auto-committed to Kafka". The commit happens inside `poll()`, for what the previous `poll()` returned, so it is at-least-once on the condition the Javadoc states: "you must consume all data returned from each call to poll(Duration) before any subsequent calls, or before closing the consumer". [[consumer-groups]] showed a consumer killed with `kill -9` before its first automatic commit, and the next member of its group reading every record again.
- **A commit per batch**: `enable.auto.commit=false` and `commitSync()` after the loop over one `poll()`'s records. At most one batch, up to `max.poll.records` (500), repeats.
- **A commit per record**: `commitSync(Map.of(partition, new OffsetAndMetadata(record.offset() + 1)))` after each one. At most one record repeats, and every record costs a round trip to the coordinator.

None of them makes the window zero. A smaller window means fewer duplicates after a crash; it never means none, which is why the cure is on the processing side.

The console consumer you have used all along is careful in its own way. When it stops, it looks at the records it fetched but did not print and seeks back to the first of them before closing, the source says, to "avoid auto-committing offsets which haven't been consumed". That is why [[consumer-groups]] could say `--max-messages 4` commits exactly four.

### Rebalances widen it

A crash is not the only way to lose a partition between processing and committing. In a rebalance ([[rebalancing]]) the group takes partitions away from a live member and gives them to another, and the new owner starts at the last commit. A member whose batch is half done when its partition is revoked hands over records it has processed but not committed. Two things keep that window small: committing in the rebalance listener's `onPartitionsRevoked` callback, which runs before the partition leaves, and keeping each `poll()`'s work short, so that the consumer does not exceed `max.poll.interval.ms` (5 minutes), after which "the consumer is considered failed" and the group rebalances without it. A consumer that is slow because it is retrying is the subject of the third lesson.

```mistakes
- **Committing before the work is done because it is simpler.** It is at-most-once; a crash in the gap loses the batch.
- **Trusting a short auto-commit interval to remove duplicates.** It narrows the window; a crash still repeats what was processed since the last commit.
- **Committing record.offset() instead of record.offset() + 1.** The committed offset is the next one to read; the last record would repeat after every restart.
- **Forgetting rebalances.** A partition revoked mid-batch is read again by its new owner from the last commit; commit in onPartitionsRevoked.
- **Reading "at-least-once by default" as "no duplicates".** It promises the opposite: duplicates, never gaps, as long as you commit after processing.
```

## Practice

```quiz
id: pg-order
question: A consumer reads a batch, commits its offsets, then writes the batch to a database. It crashes after the commit and before the write. What does the next owner of the partition do?
options:
  - It writes the batch again
  - text: It starts after the batch, so those records are never written
    correct: true
  - It waits for the old consumer's session to time out, then writes the batch
  - Kafka redelivers the batch because it was not acknowledged
explain: Commit then process is at-most-once. The commit is the only acknowledgement Kafka has.
```

```quiz
id: pg-default
question: The design page says "Kafka guarantees at-least-once delivery by default". What does a consumer author have to accept with it?
options:
  - That some records may be lost after a crash
  - text: That some records may be processed more than once after a crash or a rebalance
    correct: true
  - That records may arrive out of order within a partition
  - Nothing; the consumer sees every record exactly once
explain: Records are never skipped, so the ones in the gap between processing and committing are read again.
```

```quiz
id: pg-window
question: Which change makes the duplicates after a crash fewer, without making them impossible?
options:
  - text: Committing after every record instead of every five seconds
    correct: true
  - Turning off enable.auto.commit and never committing
  - Raising max.poll.records
  - Reading with isolation.level=read_committed
explain: The window is everything processed since the last commit; a commit per record makes it one record.
```

```quiz
id: pg-position
question: Why can a Kafka broker leave the choice of guarantee to the consumer, where a per-message queue cannot?
options:
  - Kafka brokers keep a copy of every message for each consumer
  - text: Progress is one offset per partition that the consumer saves when it chooses, not a per-message acknowledgement the broker acts on
    correct: true
  - Kafka deletes a message once one consumer has read it
  - The controller tracks which records each consumer processed
explain: In the design page's words, "the position of a consumer in each partition is just a single integer, the offset of the next message to consume."
```

```quiz
id: pg-revoke
question: Where does a consumer commit to avoid handing processed but uncommitted records to another member during a rebalance?
options:
  - In a shutdown hook
  - text: In the rebalance listener's onPartitionsRevoked callback, before the partitions leave
    correct: true
  - In onPartitionsAssigned on the new owner
  - Nowhere; the coordinator commits for it
explain: The callback runs before the partitions are reassigned, so the new owner starts after the work already done.
```

```task
id: pg-two-batches
title: An at-least-once consumer, by hand
goal: |
  The topic `refunds` has one partition holding `r1` to `r6`, and the group `refunder` has committed offset 0 and has no members. Act as the group's consumer, in two batches of three: read three records from the group's committed offset with kcat (bounded with `-c` and `-e`), append their values, one per line, to `~/lab/patterns/refunds.txt`, and only then commit the offset after the last record you read with `kafka-consumer-groups.sh --reset-offsets ... --execute`. When you are done, the file holds each refund once and the group has no lag.
setup: |
  @include shared/reset.sh
  clean_lab refunds.txt batch.txt
  drop_group refunder
  fresh_topic refunds 1
  seq 1 6 | sed 's/^/r/' | kcat -b localhost:9092 -P -t refunds -p 0
  set_offset refunder refunds:0 0
hints:
  - "Read: `kcat -b localhost:9092 -C -t refunds -p 0 -o 0 -c 3 -e -q -f '%s\\n' >> ~/lab/patterns/refunds.txt`."
  - "Commit: `kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group refunder --topic refunds:0 --to-offset 3 --execute`. Then the same from offset 3, committing 6."
checks:
  - name: refunds.txt holds r1 to r6, once each, in order
    run: tr '\n' ' ' < /home/learner/lab/patterns/refunds.txt
    expect: "r1 r2 r3 r4 r5 r6"
  - name: refunder has committed 6 and has no lag
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group refunder 2>/dev/null | awk '$1=="refunder" {print $3, $4, $5, $6}'
    expect: "0 6 6 0"
    within: 30
solution: |
  kcat -b localhost:9092 -C -t refunds -p 0 -o 0 -c 3 -e -q -f '%s\n' >> ~/lab/patterns/refunds.txt
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group refunder --topic refunds:0 --to-offset 3 --execute
  kcat -b localhost:9092 -C -t refunds -p 0 -o 3 -c 3 -e -q -f '%s\n' >> ~/lab/patterns/refunds.txt
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --reset-offsets --group refunder --topic refunds:0 --to-offset 6 --execute
```

```task
id: pg-find-repeats
title: Find what a crash processed twice
optional: true
goal: |
  The group `biller` crashed after processing a batch and before committing it, then a restart processed the batch again. Its output, `~/lab/patterns/bills.txt`, holds one line per bill processed. Write the bills that were processed more than once, one per line, sorted, to `~/lab/patterns/repeats.txt`, and leave `bills.txt` as it is.
setup: |
  @include shared/reset.sh
  clean_lab bills.txt repeats.txt
  printf 'b-1 30\nb-2 12\nb-3 8\nb-4 50\nb-5 6\nb-4 50\nb-5 6\nb-6 9\n' > /home/learner/lab/patterns/bills.txt
hints:
  - "`sort` brings equal lines together; `uniq -d` prints each repeated line once."
checks:
  - name: repeats.txt lists b-4 and b-5
    run: cat /home/learner/lab/patterns/repeats.txt
    expect: |
      b-4 50
      b-5 6
  - name: bills.txt is unchanged
    run: wc -l < /home/learner/lab/patterns/bills.txt
    expect: "8"
solution: |
  sort ~/lab/patterns/bills.txt | uniq -d > ~/lab/patterns/repeats.txt
```
