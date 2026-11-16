---
id: offsets-and-commits
title: "Offsets and commits"
summary: "A consumer's only memory of where it has got to is one number per partition: the committed offset. It is a bookmark the consumer writes back to the broker, and everything about a consumer's delivery guarantee turns on a single question -- do you move the bookmark before you do the work, or after? Commit first and a crash skips messages you never processed: at-most-once. Commit last and a crash re-reads messages you may have half-processed: at-least-once. This lesson runs a real broker and makes the offset the thing you manipulate directly, resetting the committed position to stand in for a crash at each point and watching messages get lost one way and redelivered the other. You finish knowing that the delivery guarantee is not a broker setting you pick from a menu -- it is a consequence of where in your loop the commit lands."
minutes: 34
objectives:
  - "Define the committed offset as the per-partition, per-group bookmark the broker stores for a consumer"
  - "Read CURRENT-OFFSET, LOG-END-OFFSET and LAG and say what each one means about a consumer's progress"
  - "Show that committing before processing gives at-most-once (a crash loses messages) and committing after gives at-least-once (a crash redelivers them)"
  - "Reset a committed offset to reproduce a crash at a chosen point and observe loss versus redelivery"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Stream Processing (consumer offsets and message delivery)"
    url: https://dataintensive.net/
  - title: "Kafka: The Definitive Guide, 2nd ed -- Kafka Consumers: Commits and Offsets"
    url: https://www.confluent.io/resources/kafka-the-definitive-guide/
resources:
  - title: "Apache Kafka documentation -- Offset management and delivery semantics"
    url: https://kafka.apache.org/documentation/#semantics
    kind: docs
    note: "The broker's own account of what at-most-once and at-least-once mean in terms of when the offset is committed."
---

A consumer reading a partition has to remember where it got to, because the whole point of the log is
that it survives restarts and the consumer should pick up where it left off rather than from the
start. That memory is one number: the **offset** of the next message the consumer intends to read.
The consumer periodically writes this number back to the broker, which stores it per group and per
partition, and that stored number is the **committed offset**. When a consumer starts, or when a
rebalance hands it a partition, it asks the broker for the committed offset of that partition for its
group and resumes from there. Lose the consumer process entirely and a replacement reads the same
bookmark and carries on. The offset is the consumer's entire persistent state, and it is tiny.

Three numbers describe a consumer's position in a partition, and you will read all three constantly:

- **CURRENT-OFFSET** is the committed offset -- the bookmark, how far this group has declared it has
  read.
- **LOG-END-OFFSET** is where the partition actually ends -- the offset the next produced message
  will get.
- **LAG** is the difference, `LOG-END-OFFSET - CURRENT-OFFSET`: how many messages have been produced
  that this group has not yet committed reading. Lag is the single most important health number for a
  consumer; a lag that grows without bound means the consumer cannot keep up, which is the whole
  subject of the backpressure module.

The reason the offset deserves a lesson of its own is that *when* the consumer moves the bookmark,
relative to when it does the work the message asks for, decides the consumer's delivery guarantee.
This is the hinge, so slow down for it. Processing a message is two separate actions: doing the work
(charge the card, update the row, send the email) and committing the offset (telling the broker you
are past it). They are not atomic -- there is no way to make "charge the card" and "commit the
offset" happen as one indivisible step, because one is in your database or a third party and the other
is in the broker. So one of them happens first, and a crash in the gap between them has opposite
consequences depending on the order you chose.

```mermaid
sequenceDiagram
  participant C as Consumer
  participant W as Work (DB, card, email)
  participant B as Broker (offset store)
  Note over C,B: At-most-once -- commit first
  C->>B: commit offset (move bookmark past the message)
  C--xW: crash before doing the work
  Note over W: work never happened -- message LOST
  Note over C,B: At-least-once -- commit last
  C->>W: do the work
  C--xB: crash before committing
  Note over B: bookmark still points at the message -- REDELIVERED
```

**Commit first, then process** is **at-most-once**. You move the bookmark past the message and then
do the work. If you crash in between, the restarted consumer reads the committed offset, sees it is
already past that message, and never processes it. The message is delivered zero times in effect. You
will never process a message twice this way, but you can lose one, which is why at-most-once is
acceptable for metrics and sampling and almost nothing else.

**Process, then commit** is **at-least-once**. You do the work and only then move the bookmark. If
you crash after doing the work but before committing, the restarted consumer reads the old bookmark,
sees the message as unread, and processes it again. The message is delivered one or more times. You
will never lose a message this way, but you can repeat one, which is why at-least-once is the default
almost everywhere -- combined with idempotent processing, from the delivery-semantics module, it is
how real systems avoid both losing and double-applying.

There is no third option that is both automatic and free. "Exactly-once" exists, but as the
delivery-semantics lessons showed, it is exactly-once *effect*, built by making the processing
idempotent or by tying the offset commit into the same transaction as the work -- not a magic commit
mode. For this lesson the point is sharper and simpler: pick where the commit goes, and you have
picked your failure mode.

## The offset is a number you can set

Normally the consumer library commits offsets for you, on a timer or when you tell it to, and the
timing is buried in your consumer loop. To see the mechanism bare, treat the committed offset as what
it is -- a number stored at the broker that you can read and set directly with the admin tool. Setting
it by hand stands in for "a crash committed here," and lets you reproduce loss and redelivery on
demand without writing a consumer that crashes on cue.

Start a fresh broker and a single-partition topic, so there is exactly one offset to reason about:

```console runnable
$ docker run -d --name kafka apache/kafka:3.8.0
1832c89729b3b8659506c7c3e6eaab6c1fd096bfc175c9a1bbd73d19457445f2
$ wait-for --timeout 90 -- docker exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list
$ docker exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --topic ledger --partitions 1
Created topic ledger.
```

Produce ten messages, `pay-0` through `pay-9`. They land at offsets 0 through 9, so the partition's
end offset is 10:

```console runnable
$ docker exec kafka sh -c 'for i in $(seq 0 9); do echo "pay-$i"; done | /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic ledger'
```

Read the whole topic once in a group called `poster`, with a timeout so the consumer exits on its own
when the stream goes quiet rather than running forever. Auto-commit advances the bookmark as it reads,
so when it finishes the committed offset is 10:

```console runnable
$ docker exec kafka /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --group poster --from-beginning --timeout-ms 8000
pay-0
pay-1
pay-2
pay-3
pay-4
pay-5
pay-6
pay-7
pay-8
pay-9
[2026-11-14 14:56:07,923] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 10 messages
```

Now the bookmark is at the end. Describe the group and read the three numbers -- current 10, end 10,
lag 0, the state of a consumer fully caught up:

```console runnable
$ docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group poster; echo

Consumer group 'poster' has no active members.

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
poster          ledger          0          10              10              0               -               -               -
```

## At-least-once: a crash redelivers

Picture a consumer that had processed and committed through offset 4, then started working on `pay-5`
and crashed before committing. Its durable bookmark is still 4. To reproduce exactly that state, set
the committed offset back to 4. The group has no active members right now (the reader above exited on
its timeout), which is required -- the broker refuses to move an offset out from under a live
consumer:

```console runnable
$ docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group poster --topic ledger --reset-offsets --to-offset 4 --execute; echo

GROUP                          TOPIC                          PARTITION  NEW-OFFSET     poster                         ledger                         0          4
```

Describe again: current 4, end 10, lag 6. The broker is telling you this group has six messages it
has not committed reading:

```console runnable
$ docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group poster; echo

Consumer group 'poster' has no active members.

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
poster          ledger          0          4               10              6               -               -               -
```

Now the restarted consumer reads from its bookmark -- not from the beginning, from wherever the
committed offset points. It gets `pay-4` through `pay-9`, six messages, redelivered. In a real system
`pay-4`'s work may already have been done before the crash, so doing it again is the duplicate that
at-least-once can produce:

```console runnable
$ docker exec kafka /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --group poster --timeout-ms 8000
pay-4
pay-5
pay-6
pay-7
pay-8
pay-9
[2026-11-14 14:56:25,686] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 6 messages
```

Six lines. The crash cost you nothing in lost messages and risked up to six duplicates. That is
at-least-once in one picture: the bookmark trailing the work means a crash rewinds you into messages
you might have already handled.

## At-most-once: a crash loses

Now the other order. Picture a consumer that committed the offset *before* doing the work: it moved
the bookmark to 10, then crashed before processing `pay-4` through `pay-9`. The read above already
left the committed offset back at 10 (auto-commit advanced it as it consumed the six messages), which
is exactly the at-most-once post-crash state -- bookmark at the end, but pretend the work for the last
batch never ran.

The restarted consumer reads from the bookmark. The bookmark says 10, the log ends at 10, so there is
nothing to read. The messages whose work never happened are gone as far as this group is concerned:

```console runnable
$ docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group poster; echo

Consumer group 'poster' has no active members.

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
poster          ledger          0          10              10              0               -               -               -
$ docker exec kafka /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ledger --group poster --timeout-ms 8000
[2026-11-14 14:56:36,259] ERROR Error processing message, terminating consumer process:  (org.apache.kafka.tools.consumer.ConsoleConsumer)
org.apache.kafka.common.errors.TimeoutException
Processed a total of 0 messages
```

Zero lines read, lag zero. If the consumer had committed to 10 before processing and died, those six
messages are delivered zero times in effect -- lost. The log still physically holds `pay-4` through
`pay-9`; the broker did not delete them. But this group's bookmark is past them and no ordinary read
will ever return them again. The messages exist and are unreachable, which is the precise shape of an
at-most-once loss.

```mermaid
flowchart TB
  M["Message to process"] --> Q{"Commit before<br/>or after the work?"}
  Q -->|before| A["At-most-once<br/>crash in the gap skips it<br/>LOST, never redelivered"]
  Q -->|after| L["At-least-once<br/>crash in the gap re-reads it<br/>REDELIVERED, maybe twice"]
  A --> N["Fine for metrics,<br/>sampling, best-effort"]
  L --> I["Default everywhere;<br/>pair with idempotency"]
```

Put the broker away:

```console runnable
$ docker rm -f kafka
kafka
```

The committed offset is the whole of a consumer's durable memory, and the delivery guarantee is not
something you configure so much as something you cause: move the bookmark before the work and you
trade duplicates for losses; move it after and you trade losses for duplicates. Real consumers choose
at-least-once and then make the work idempotent so the duplicates do no harm. The last lesson of this
module looks at what happens to these offsets when the group's membership changes underneath them --
when a consumer joins or dies and the broker has to move partitions, and someone else inherits a
bookmark they did not write.

```quiz
id: oc-what-is-committed
question: "What exactly is the committed offset, and what does a consumer do with it when it starts or inherits a partition?"
options:
  - text: "A per-group, per-partition number stored at the broker marking the next message the group intends to read; on start or reassignment the consumer fetches it and resumes from there"
    correct: true
  - text: "A global counter of all messages the broker has ever delivered, shared by every group"
    correct: false
  - text: "A timestamp of the last message read, which the consumer compares against the clock to decide where to resume"
    correct: false
  - text: "A copy of the last message's contents, kept so the consumer can retry it after a crash"
    correct: false
explain: "The committed offset is a bookmark -- one small number per partition, scoped to a group -- that records how far that group has declared it has read. It is the consumer's entire durable state, which is why a restarted or replacement consumer needs nothing but that number to carry on: it asks the broker for the committed offset of each partition it owns and resumes from exactly there. Because it is scoped per group, two groups reading the same partition keep independent bookmarks."
```

```quiz
id: oc-lag
question: "A consumer group shows CURRENT-OFFSET 4, LOG-END-OFFSET 10 on a partition. What is the LAG, and what does it mean?"
options:
  - text: "Lag is 6: six messages have been produced past the group's committed position that it has not yet committed reading"
    correct: true
  - text: "Lag is 4: the group has committed four messages behind the latest"
    correct: false
  - text: "Lag is 10: the total number of messages the group will ever read"
    correct: false
  - text: "Lag is 0: current and end offsets are always kept equal by the broker"
    correct: false
explain: "Lag is LOG-END-OFFSET minus CURRENT-OFFSET, here 10 minus 4 equals 6 -- the backlog of produced-but-not-committed messages for this group on this partition. It is the key health signal for a consumer: steady lag means the consumer keeps pace, growing lag means it is falling behind and will eventually matter for freshness or memory, and zero lag means fully caught up. The backpressure module is entirely about what to do when lag grows without bound."
```

```quiz
id: oc-order
question: "Your consumer commits the offset and then does the work the message describes. It crashes in the gap between the two. What happens on restart, and what guarantee is this?"
options:
  - text: "The bookmark is already past the message, so the restart skips it and the work never happens -- the message is lost; this is at-most-once"
    correct: true
  - text: "The restart re-reads the message and does the work again -- a duplicate; this is at-least-once"
    correct: false
  - text: "The broker detects the crash and automatically re-runs the work; this is exactly-once"
    correct: false
  - text: "The restart resumes from the beginning of the partition and reprocesses everything"
    correct: false
explain: "Commit-first means the durable bookmark moves past the message before the work is done, so a crash in the gap leaves a committed offset that says 'already read this' for a message whose work never ran. The restart resumes past it and the message is delivered zero times in effect -- at-most-once. You never get a duplicate this way, but you can lose, which is why at-most-once is reserved for data where a missed item does not matter, like sampled metrics."
```

```quiz
id: oc-reset-loss
question: "In the lab, after resetting the offset to 10 on a 10-message partition, a fresh consume returns zero messages even though the log still physically contains pay-4 through pay-9. Why, and what does it model?"
options:
  - text: "The group's committed offset points at the end, so an ordinary read starts past those messages; they still exist on disk but are unreachable to this group -- the exact shape of an at-most-once loss"
    correct: true
  - text: "Resetting the offset deleted pay-4 through pay-9 from the log, so there is nothing to read"
    correct: false
  - text: "The consumer timed out before the broker could deliver them; a longer timeout would return all six"
    correct: false
  - text: "The messages expired because their retention elapsed during the reset"
    correct: false
explain: "Offset reset moves only the bookmark, not the data -- the log still holds every message. But an ordinary group consume resumes from the committed offset, and with it at 10 on a log that ends at 10 there is nothing ahead to read. The messages are present and unreachable, which is precisely what an at-most-once loss looks like: the work never ran, the bookmark advanced past them anyway, and no normal read will ever hand them back to this group. Recovering them would mean deliberately rewinding the offset."
```

## Practice

```task
id: oc-loss-and-redelivery
title: "Lose one way, redeliver the other"
goal: |
  The setup has started a Kafka broker in a container named `kafka` and created a single-partition
  topic `events` holding exactly ten messages, `m-0` through `m-9`, at offsets 0 through 9. No
  consumer group has read it yet.

  Work in `/home/learner/lab/oc/delivery`. You will drive the committed offset of a group named
  `proc` by hand to reproduce both failure modes, writing five single-line files.

  1. First read the whole topic once in group `proc` with `--from-beginning --timeout-ms 8000` so the
     group exists and its committed offset reaches the end. Then write `caught.txt`: the
     `CURRENT-OFFSET|LOG-END-OFFSET|LAG` for the partition, read from `--describe`. Fully caught up,
     this is `10|10|0`.
  2. Reproduce an at-least-once crash: reset `proc`'s offset to 4 (a consumer that committed through 4
     and died mid-batch), then consume again with `--timeout-ms 8000` and write `redelivered.txt`: the
     number of messages the consume returned. The bookmark at 4 on a 10-message log redelivers six, so
     this is `6`.
  3. That consume advanced the committed offset back to 10 via auto-commit. Write `after.txt`: the
     `CURRENT-OFFSET|LOG-END-OFFSET|LAG` now, which is `10|10|0` again.
  4. Reproduce an at-most-once crash: with the offset at 10 (a consumer that committed ahead and died
     before doing the work), consume once more with `--timeout-ms 8000` and write `lost.txt`: the
     number of messages returned. Nothing is ahead of the bookmark, so this is `0`.
  5. Write `present.txt`: prove the lost messages still physically exist by reading the partition from
     offset 4 with a throwaway group `audit` (`--from-beginning` after resetting `audit` to 4, or a
     one-off consume), and record how many messages that returns. The data is intact, so this is `6`.

  Assert the invariant that the delivery mode follows from where the bookmark sits, not from any value
  that drifts with broker state. Resets require the target group to have no active members, so let each
  `--timeout-ms` consume exit before the next reset.
folder: /home/learner/lab/oc/delivery
setup: |
  mkdir -p /home/learner/lab/oc/delivery
  rm -f /home/learner/lab/oc/delivery/*.txt
  docker rm -f kafka >/dev/null 2>&1
  docker run -d --name kafka apache/kafka:3.8.0 >/dev/null
  wait-for --timeout 90 -- docker exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list
  docker exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --create --topic events --partitions 1 >/dev/null 2>&1
  docker exec kafka sh -c 'for i in $(seq 0 9); do echo "m-$i"; done | /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic events'
hints:
  - "A bounded consume that exits on quiet: `docker exec kafka /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group proc --timeout-ms 8000`. Count messages by piping stdout to `grep -c .` (stderr carries the timeout notice, so redirect it with 2>/dev/null)."
  - "Describe three numbers as one line: `kafka-consumer-groups.sh ... --describe --group proc` then `awk '$1==\"proc\"{print $4\"|\"$5\"|\"$6}'` picks CURRENT|END|LAG from the data row."
  - "Reset the bookmark with `kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group proc --topic events --reset-offsets --to-offset 4 --execute`; it refuses while a consumer in that group is live, so run it only after a timed consume has exited."
  - "For present.txt, read with a brand-new group so its fresh bookmark starts at the beginning, or reset that group to 4 first; either way the six messages are still on disk."
checks:
  - name: "The group starts fully caught up at the end of the log"
    run: cd /home/learner/lab/oc/delivery && test -s caught.txt && cat caught.txt
    expect: "10|10|0"
  - name: "Rewinding the bookmark to 4 redelivers six messages (at-least-once)"
    run: cd /home/learner/lab/oc/delivery && test -s redelivered.txt && cat redelivered.txt
    expect: "6"
  - name: "Reading the backlog advanced the committed offset back to the end"
    run: cd /home/learner/lab/oc/delivery && test -s after.txt && cat after.txt
    expect: "10|10|0"
  - name: "With the bookmark at the end, a crash-ahead consume loses the batch (at-most-once)"
    run: cd /home/learner/lab/oc/delivery && test -s lost.txt && cat lost.txt
    expect: "0"
  - name: "The lost messages still physically exist in the log"
    run: cd /home/learner/lab/oc/delivery && test -s present.txt && cat present.txt
    expect: "6"
solution: |
  cd /home/learner/lab/oc/delivery
  BS="--bootstrap-server localhost:9092"
  CONS="docker exec kafka /opt/kafka/bin/kafka-console-consumer.sh $BS --topic events"
  GRP="docker exec kafka /opt/kafka/bin/kafka-consumer-groups.sh $BS"
  # 1. read it all once so the group exists and catches up
  $CONS --group proc --from-beginning --timeout-ms 8000 >/dev/null 2>&1
  $GRP --describe --group proc | awk '$1=="proc"{print $4"|"$5"|"$6}' > caught.txt
  # 2. at-least-once: rewind to 4, consume, count redelivered
  $GRP --group proc --topic events --reset-offsets --to-offset 4 --execute >/dev/null 2>&1
  $CONS --group proc --timeout-ms 8000 2>/dev/null | grep -c . > redelivered.txt
  # 3. the consume auto-committed back to the end
  $GRP --describe --group proc | awk '$1=="proc"{print $4"|"$5"|"$6}' > after.txt
  # 4. at-most-once: bookmark already at end, consume loses the batch
  $CONS --group proc --timeout-ms 8000 2>/dev/null | grep -c . > lost.txt
  # 5. prove the data is still there via a fresh group from offset 4
  $CONS --group audit --from-beginning --timeout-ms 8000 >/dev/null 2>&1
  $GRP --group audit --topic events --reset-offsets --to-offset 4 --execute >/dev/null 2>&1
  $CONS --group audit --timeout-ms 8000 2>/dev/null | grep -c . > present.txt
```

A consumer remembers one number, and that number is the fulcrum the whole delivery guarantee balances
on. Commit before the work and you cannot double-process but you can lose; commit after and you cannot
lose but you can double-process. Nothing makes both go away for free. The next lesson disturbs these
offsets from the outside, by changing who is in the group while messages are flowing.
