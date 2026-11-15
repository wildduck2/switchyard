---
id: acknowledgement-and-delivery
title: Acknowledgement and delivery
summary: "A share consumer answers for every record it is given: ACCEPT, RELEASE, REJECT or, since 4.2, RENEW, or it says nothing and its acquisition lock runs out. Each delivery adds one to the record's delivery count, and at share.delivery.count.limit the broker gives up on it. This lesson acknowledges every way with the console tools, watches delivery counts climb and a lock expire, and explains the limits on records in flight and how the share-partition start offset moves."
minutes: 45
objectives:
  - Say what ACCEPT, RELEASE, REJECT and RENEW do, and what happens when a consumer does nothing
  - Tell implicit from explicit acknowledgement with share.acknowledgement.mode
  - Print delivery counts with print.delivery=true, and cap them with share.delivery.count.limit
  - Watch an acquisition lock expire under share.record.lock.duration.ms and the record go to another consumer
  - Explain share.partition.max.record.locks, the acquire modes, read_committed share groups and when the start offset moves
sources:
  - title: "Design: the share consumer"
    url: https://kafka.apache.org/44/design/design/
  - title: "KafkaShareConsumer (4.4.0 source and Javadoc): record delivery and acknowledgement, renewal"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/KafkaShareConsumer.java
  - title: "AcknowledgeType.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/clients/src/main/java/org/apache/kafka/clients/consumer/AcknowledgeType.java
  - title: "ConsoleShareConsumer.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/consumer/ConsoleShareConsumer.java
  - title: "VerifiableShareConsumer.java (4.4.0), the kafka-verifiable-share-consumer.sh tool"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/tools/src/main/java/org/apache/kafka/tools/VerifiableShareConsumer.java
  - title: "Group configs"
    url: https://kafka.apache.org/44/configuration/group-configs/
  - title: "KIP-932: Queues for Kafka"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-932%3A+Queues+for+Kafka
resources:
  - title: "KIP-1222: Acquisition lock timeout renewal in share consumer explicit mode"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1222%3A+Acquisition+lock+timeout+renewal+in+share+consumer+explicit+mode
    kind: spec
    note: The proposal behind RENEW, with the reasons for renewing per record rather than per consumer.
  - title: "KIP-1206: Strict max fetch records in share fetch"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-1206%3A+Strict+max+fetch+records+in+share+fetch
    kind: spec
    note: Where share.acquire.mode and its record_limit mode come from.
---

## Four answers and a silence

When a share consumer polls, the broker moves the records it returns from Available to **Acquired** and starts an **acquisition lock** on each. The KafkaShareConsumer Javadoc: "While a record is acquired, it is not available for another consumer. By default, the lock duration is 30 seconds". The consumer holding the lock answers with an `AcknowledgeType`:

| Type | Id | The 4.4 source says | The record becomes |
| --- | --- | --- | --- |
| `ACCEPT` | 1 | "The record was consumed successfully." | Acknowledged |
| `RELEASE` | 2 | "The record was not consumed successfully. Release it for another delivery attempt." | Available again, or Archived if it has used its last attempt |
| `REJECT` | 3 | "The record was not consumed successfully. Reject it and do not release it for another delivery attempt." | Archived |
| `RENEW` | 4 | "The record is still being processed. Renew the acquisition lock so processing can continue." | still Acquired, with a fresh lock |

And the fifth answer, none: "The consumer can do nothing, in which case the lock is automatically released when the lock duration has elapsed." The record is Available again for anyone in the group.

The Javadoc says when to use which failure: REJECT is for "a permanent error such as a semantic error"; RELEASE for "a transient error which might not affect a subsequent processing attempt". It is the same choice [[consumer-patterns]] made between a dead-letter topic and a retry, made here per record and kept by the broker.

## Implicit and explicit acknowledgement

The consumer config `share.acknowledgement.mode` picks how a program acknowledges:

- **`implicit`** (the default): the program never calls `acknowledge()`. Calling `poll()` again, or `commitSync()` or `commitAsync()`, accepts every record the last poll returned. `close()` "releases any acquired records without acknowledgement". Simple, but every failure is all or nothing.
- **`explicit`**: the program "must acknowledge all records returned from poll(Duration) using acknowledge(ConsumerRecord, AcknowledgeType) before its next call to poll"; otherwise poll throws `IllegalStateException`. The next poll, or a commit, sends the acknowledgements; `close()` "attempts to commit any pending acknowledgements and releases any remaining acquired records".

Acknowledging only updates the consumer's memory; "It is only once commitSync() is called that the acknowledgements are committed by sending the new state information to Kafka", or the next poll does it in the background. "For each topic-partition, Kafka guarantees that acknowledgements for the records in a batch are performed atomically."

The console share consumer uses explicit mode and acknowledges each record right after printing it: ACCEPT, or REJECT with `--reject`, or RELEASE with `--release`. That is enough to see every state from the shell.

## Delivery counts

Every time a record is acquired, its delivery count goes up by one. KIP-932 says it counts acquisitions, not releases, and that it is "maintained approximately": it exists to catch poison records, not to be an exact tally. The broker stops at `share.delivery.count.limit`, 5 by default: a record whose last allowed delivery ends in RELEASE or a lock expiry is Archived instead of made Available.

See it with a consumer that releases everything. The group `retry` starts at the beginning and gives up after 3 deliveries:

```console runnable
$ mkdir -p ~/lab/share-groups

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic charges --partitions 1
Created topic charges.

$ printf 'charge-1\ncharge-2\ncharge-3\n' | kcat -b localhost:9092 -P -t charges

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name retry --alter --add-config share.auto.offset.reset=earliest,share.delivery.count.limit=3
Completed updating config for group retry.

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic charges --group retry --release --formatter-property print.offset=true --formatter-property print.delivery=true --timeout-ms 10000 2>/dev/null
Offset:0	Delivery:1	charge-1
Offset:1	Delivery:1	charge-2
Offset:2	Delivery:1	charge-3
Offset:0	Delivery:2	charge-1
Offset:1	Delivery:2	charge-2
Offset:2	Delivery:2	charge-3
Offset:0	Delivery:3	charge-1
Offset:1	Delivery:3	charge-2
Offset:2	Delivery:3	charge-3
```

The three came back together, round by round: each poll handed the consumer all three, it released them, and the next poll got them again with the count one higher.

- **`--add-config a=x,b=y`**: two group configs at once, comma-separated.
- **`--release`**: the tool answers RELEASE for every record, so each comes straight back.
- **`print.delivery=true`**: `Delivery:N`, the record's delivery count, after the offset.

Each record came three times, then stopped. After the third RELEASE the broker archived it. Archived counts as done, so nothing is left:

```console runnable
$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group retry

GROUP           TOPIC           PARTITION  START-OFFSET  LAG
retry           charges         0          2             0
```

**`LAG 0`**: all three are finished. **`START-OFFSET 2`**, not 3, for the reason the first lesson gave: the tool shows the start offset as last written to `__share_group_state`, and the broker moves it past finished records only after each write, so the last write here still carried 2. LAG is the column that tells you the group is done.

Nothing went anywhere: the three charges were never processed, and without a dead-letter queue (the last lesson of this module) the only trace is the group's own state, which counts them as finished. The limit is bounded by the broker: 2 to 10 by default (`group.share.min.delivery.count.limit`, `group.share.max.delivery.count.limit`).

REJECT does not wait for the limit. In a new group `strict`:

```console runnable
$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name strict --alter --add-config share.auto.offset.reset=earliest
Completed updating config for group strict.

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic charges --group strict --reject --formatter-property print.delivery=true --timeout-ms 10000 2>/dev/null
Delivery:1	charge-1
Delivery:1	charge-2
Delivery:1	charge-3

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic charges --group strict --timeout-ms 5000 2>&1 | tail -n 1
Processed a total of 0 messages
```

One delivery each, then Archived: a second consumer in `strict` finds nothing. `retry` and `strict` read the same topic and kept separate state, as any two groups do.

## A delivery that ends in a close

A delivery counts when the record is acquired, whether or not the consumer gets to it. The console tool with `--max-messages 1` takes a batch, handles one record and closes, and `close()` releases the rest:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic parcels --partitions 1
Created topic parcels.

$ seq 1 5 | sed 's/^/parcel-/' | kcat -b localhost:9092 -P -t parcels

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name partial --alter --add-config share.auto.offset.reset=earliest
Completed updating config for group partial.

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic parcels --group partial --max-messages 1 --timeout-ms 10000 2>/dev/null
parcel-1

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic parcels --group partial --formatter-property print.offset=true --formatter-property print.delivery=true --timeout-ms 10000 2>/dev/null
Offset:1	Delivery:2	parcel-2
Offset:2	Delivery:2	parcel-3
Offset:3	Delivery:2	parcel-4
Offset:4	Delivery:2	parcel-5
```

`kcat` wrote the five records in one batch, and the default acquire mode, `batch_optimized`, acquired the whole batch. The first consumer accepted `parcel-1` and released the other four on close; they came back on their second delivery. A consumer that crashes instead of closing does not release anything: its records wait for their locks to expire.

## A lock that runs out

`share.record.lock.duration.ms` is the lock's length: 30000 by default, bounded by `group.share.min.record.lock.duration.ms` (15000) and `group.share.max.record.lock.duration.ms` (60000). To see one expire, a consumer has to acquire records and then stall before answering.

The trick here: three records of 200,000 bytes each, and a first consumer whose output goes to `sleep 45`, which never reads. A pipe holds 64 KiB, so the consumer blocks while printing the first record, before it can acknowledge anything, holding the locks on what it acquired. Set the lock to the minimum, 15 seconds:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic big --partitions 1
Created topic big.

$ for i in 1 2 3; do head -c 200000 /dev/zero | tr '\0' x; echo; done | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic big

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name slow --alter --add-config share.auto.offset.reset=earliest,share.record.lock.duration.ms=15000
Completed updating config for group slow.

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic big --group slow --timeout-ms 60000 2>/dev/null | sleep 45 &

$ i=0; until kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group slow --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
```

- **`head -c 200000 /dev/zero | tr '\0' x; echo`**: 200,000 `x` characters and a newline, one record per line. Each is bigger than the producer's `batch.size` (16384), so each goes in a batch of its own, and all three still fit in one fetch.
- **`| sleep 45 &`**: the consumer's stdout is a pipe nobody reads, in the background.
- **The `until` loop**: waits until the first consumer is a member of `slow`, and gives up after 60 tries, so a missing state cannot hang the lab.

Now a second consumer in the same group. It prints only offsets and delivery counts, since the values are 200,000 characters long:

```console runnable
$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic big --group slow --formatter-property print.value=false --formatter-property print.offset=true --formatter-property print.delivery=true --timeout-ms 30000 2>/dev/null
Offset:0	Delivery:2
Offset:1	Delivery:2
Offset:2	Delivery:2

$ wait
```

Until the 15-second locks ran out, the second consumer got nothing: all three records were Acquired by the first. Then the records went back to Available with one delivery behind them, and the second consumer acquired them as delivery 2 and accepted them. When `sleep` ended, the first consumer's blocked write failed. The tool still marked that record ACCEPT, then saw its output was gone, printed `Unable to write to standard out, closing consumer.` (to stderr, hidden here) and closed. Closing sent the ACCEPT, and the broker refused it: the lock was long gone and the record already done. In a real program this is the case to design for: work that outlives its lock may be done twice, so a share consumer, like any at-least-once consumer, should be idempotent.

## Renewing a lock

Since 4.2 (KIP-1222), a consumer that needs longer than the lock can **renew** it, record by record, instead of raising the lock for the whole group. The Javadoc: the application "must be using explicit acknowledgement. It must call poll(Duration) regularly and also call acknowledge(ConsumerRecord, AcknowledgeType) specifying AcknowledgeType#RENEW on each iteration of its poll loop. When a record is renewed successfully, it is returned again by the poll(Duration) call." The consumer's `acquisitionLockTimeoutMs()` tells it the lock length, so it can renew at half of it. The group config `share.renew.acknowledge.enable` (default `true`) allows it.

The console share consumer cannot renew. Kafka's test tool for share groups can: `kafka-verifiable-share-consumer.sh` prints what it does as JSON, and `--ack-pattern` cycles through acknowledgement types by offset (offset modulo the pattern's length picks the entry). With `renew,accept`, even offsets are renewed first and accepted on their next delivery:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic renewals --partitions 1
Created topic renewals.

$ seq 1 4 | sed 's/^/report-/' | kcat -b localhost:9092 -P -t renewals

$ timeout 30 kafka-verifiable-share-consumer.sh --bootstrap-server localhost:9092 --topic renewals --group-id renewer --offset-reset-strategy earliest --acknowledgement-mode sync --ack-pattern renew,accept 2>/dev/null | grep -o '"name":"offsets_acknowledged".*'
"name":"offsets_acknowledged","count":4,"partitions":[{"topic":"renewals","partition":0,"count":4,"offsets":[3,2,1,0]}],"success":true,"ackTypeCounts":{"ACCEPT":2,"RENEW":2}}
"name":"offsets_acknowledged","count":2,"partitions":[{"topic":"renewals","partition":0,"count":2,"offsets":[0,2]}],"success":true,"ackTypeCounts":{"ACCEPT":2}}
Terminated                 timeout 30 kafka-verifiable-share-consumer.sh --bootstrap-server localhost:9092 --topic renewals --group-id renewer --offset-reset-strategy earliest --acknowledgement-mode sync --ack-pattern renew,accept 2> /dev/null | grep -o '"name":"offsets_acknowledged".*'
```

- **`timeout 30`**: the tool runs until killed or until `--max-messages` records are acknowledged; `timeout` stops it after 30 seconds with SIGTERM, and its shutdown hook closes the consumer. The last line, `Terminated ...`, is the shell's, not the tool's: it reports that the job ended on that signal, with its command line.
- **`--group-id`**, **`--offset-reset-strategy earliest`**: the group, and the tool sets its `share.auto.offset.reset` group config for you.
- **`--acknowledgement-mode sync`**: commit each poll's acknowledgements with `commitSync()`; `--ack-pattern` needs `sync` or `async`.
- **`offsets_acknowledged`**: the result of each commit: `ackTypeCounts` shows offsets 0 and 2 renewed and 1 and 3 accepted, then 0 and 2, returned again by poll, accepted.

## How many records can be in flight

The broker limits how many records of one share-partition may be in flight at once, for the whole group: `share.partition.max.record.locks`, 2000 by default (broker bounds 100 to 4000). In flight means the window from the start offset to the last record handed out, whatever state each record in it is in; KIP-932: "The share-partition leader limits the distance between the SPSO and the SPEO." The Javadoc: "Once the limit is reached, fetching records will temporarily yield no further records until the number of acquired records reduces, as naturally happens when the locks time out." (The 4.4 Javadoc still calls the broker setting by an older name, `group.share.record.lock.partition.limit`; the configs page and the source use `group.share.partition.max.record.locks`.)

So a share group's parallelism per partition is bounded too, at 2000 records in flight rather than one member. It is the share-group counterpart of RabbitMQ's prefetch or NATS JetStream's `MaxAckPending`.

The acquire mode decides how many records one poll takes. `batch_optimized` (default) acquires the record batches as they were written and may prefetch; `record_limit` takes at most `max.poll.records` and no more. KIP-1206 added `record_limit` in 4.2.

## When the start offset moves

The start offset moves only over a run of finished records. KIP-1226 defines the LAG that `--describe` prints as the partition's end offset minus the start offset, minus the in-flight records already finished. An example on a partition with offsets 0 to 9:

| What happened | START-OFFSET | LAG |
| --- | --- | --- |
| Offsets 1 to 9 accepted; offset 0 still Acquired by a slow consumer | 0 | 10 - 0 - 9 = 1 |
| Offset 0 accepted too | 10 | 0 |
| Offset 0 rejected instead | 10 | 0 |

The table is the broker's view. `--describe` can show an older START-OFFSET for a while, because it reads the state as last written: right after offset 0 is accepted it may still say 0, with LAG 0, as `retry` did above. LAG is right either way.

One slow record holds the start offset back but nothing else: the other consumers went on to offsets 1 to 9. They can go on up to `share.partition.max.record.locks` records past it; at that limit the share-partition hands out nothing new until the slow record is finished or its lock runs out. Within that window, the head-of-line blocking of the first lesson is gone.

## Transactions

A share group reads transactional records ([[transactions-and-exactly-once]]) under the group config `share.isolation.level`, "read_uncommitted" by default. The Javadoc: "In a share group, the isolation level applies to the entire share group, not just individual consumers." With `read_committed`, "an open transaction blocks the progress of the share group". There is no share-group version of `sendOffsetsToTransaction`: a share consumer's acknowledgements are not part of a producer's transaction, so a share group gives at-least-once processing, never exactly-once.

```mistakes
- **Using REJECT for a failure that a retry could fix.** REJECT archives at once; RELEASE leaves the record for another attempt, up to the delivery limit.
- **Setting a long lock to fit the slowest job.** A crashed consumer's records then wait that long; renew per record with RENEW instead.
- **Treating the delivery count as exact.** KIP-932 calls it approximate; use it to stop poison records, not to bill.
- **Assuming a closed consumer's unprocessed records keep their count.** They come back with it raised by one, since acquiring them counted as a delivery.
- **Expecting exactly-once from a share group.** Acknowledgements are not transactional; make the processing idempotent.
```

## Practice

```quiz
id: ack-release
question: A share consumer hits a timeout calling a payment service and wants another consumer to try the record later. Which acknowledgement fits?
options:
  - ACCEPT
  - text: RELEASE
    correct: true
  - REJECT
  - RENEW
explain: RELEASE makes the record Available again, unless that was its last allowed delivery.
```

```quiz
id: ack-limit
question: A group has share.delivery.count.limit=3. A record is released on each of its first three deliveries. What happens after the third release?
options:
  - It is delivered a fourth time
  - It stays Acquired by the last consumer
  - text: It is archived and not delivered again
    correct: true
  - The partition stops until an operator steps in
explain: At the limit a release or a lock expiry archives the record; with a DLQ configured it is also copied there.
```

```quiz
id: ack-silence
question: A consumer acquires a record and then hangs without acknowledging it. What happens?
options:
  - The record stays with that consumer until it is restarted
  - text: When share.record.lock.duration.ms passes, the lock expires and the record becomes Available for another delivery, its count raised by the next acquisition
    correct: true
  - The record is archived at once
  - The whole partition is reassigned
explain: The lock is what lets a share group survive a stuck consumer.
```

```quiz
id: ack-implicit
question: In implicit acknowledgement mode, what does the next call to poll() do with the records the last poll returned?
options:
  - Releases them
  - text: Accepts all of them and commits the acknowledgements in the background
    correct: true
  - Throws IllegalStateException
  - Renews their locks
explain: Explicit mode is needed to answer record by record; it throws if records are left unacknowledged.
```

```quiz
id: ack-renew
question: What must a consumer do to use RENEW?
options:
  - Nothing; the client renews automatically in the background
  - Raise share.record.lock.duration.ms
  - text: Use explicit acknowledgement, keep calling poll, and acknowledge the record with RENEW on each pass; the record is returned again by poll
    correct: true
  - Call commitSync with a longer timeout
explain: RENEW came with KIP-1222 in 4.2, and share.renew.acknowledge.enable allows it per group.
```

```task
id: ack-three-tries
title: Give up after three tries
goal: |
  The topic `payments` (one partition) holds four records. Make the share group `billing` start at the beginning and give up on a record after 3 deliveries. Then read `payments` once in `billing` with a console share consumer that releases every record, prints each record's delivery count, stops by itself, and writes what it prints to `~/lab/share-groups/tries.txt`.
setup: |
  mkdir -p /home/learner/lab/share-groups
  rm -f /home/learner/lab/share-groups/tries.txt
  @include shared/reset.sh
  stop_share_consumers
  drop_share_group billing share.auto.offset.reset share.delivery.count.limit
  fresh_topic payments 1
  seq 1 4 | sed 's/^/pay-/' | kcat -b localhost:9092 -P -t payments
hints:
  - "Two group configs in one call: `--add-config share.auto.offset.reset=earliest,share.delivery.count.limit=3`."
  - "`--release` answers RELEASE for every record; `--formatter-property print.delivery=true` prints `Delivery:N`."
  - "Bound it with `--timeout-ms 10000` and redirect stdout to the file."
checks:
  - name: billing gives up after 3 deliveries
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name billing --describe 2>/dev/null | grep -o 'share.delivery.count.limit=3' | head -n 1
    expect: share.delivery.count.limit=3
  - name: each record was delivered exactly 3 times
    run: grep -o 'Delivery:[0-9]*' /home/learner/lab/share-groups/tries.txt | sort | uniq -c | awk '{print $2, $1}'
    expect: |
      Delivery:1 4
      Delivery:2 4
      Delivery:3 4
    within: 30
  - name: all four records are archived, so the group has nothing left (LAG 0 on partition 0)
    run: kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk '$1=="billing" {print $3, $5}'
    expect: "0 0"
    within: 30
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name billing --alter --add-config share.auto.offset.reset=earliest,share.delivery.count.limit=3
  kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic payments --group billing --release --formatter-property print.delivery=true --timeout-ms 20000 > ~/lab/share-groups/tries.txt 2>/dev/null
```
