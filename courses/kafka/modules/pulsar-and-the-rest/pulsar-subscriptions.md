---
id: pulsar-subscriptions
title: Pulsar subscriptions, rebuilt on Kafka
summary: "A Pulsar subscription is a named cursor on a topic with one of four types: exclusive, failover, shared and key_shared. One topic can serve a strict ordered reader, a hot standby, a work queue and a per-key worker pool at once. Kafka covers the same ground with consumer groups and share groups, but splits it differently: a group's parallelism is the partition count. This lesson reads each type from Pulsar's docs and builds the nearest Kafka form, key_shared with a keyed topic and a consumer group, shared with a share group."
minutes: 40
objectives:
  - Describe Pulsar's exclusive, failover, shared and key_shared subscription types and their ordering guarantees
  - Name the Kafka form of each, and the one Kafka lacks, a per-key worker pool wider than the partition count
  - Reproduce a key_shared guarantee with a keyed topic and a consumer group, and check that no key reached two consumers
  - Reproduce a shared subscription with a share group on a one-partition topic
  - Set Pulsar's individual and cumulative acks, negative acks, retry and dead-letter topics against offsets and share-group acknowledgements
sources:
  - title: "Pulsar docs: messaging concepts (subscriptions, acknowledgement, retry and dead-letter topics)"
    url: https://pulsar.apache.org/docs/next/concepts-messaging/
  - title: "Kafka design: the consumer and the share consumer"
    url: https://kafka.apache.org/44/design/design/
resources:
  - title: "KIP-932: Queues for Kafka"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-932%3A+Queues+for+Kafka
    kind: spec
    note: Why Kafka added share groups, with the queue semantics of other brokers as the comparison.
---

## A subscription is a cursor with a type

In Kafka a consumer group is a named set of members with one committed offset per partition. In Pulsar a **subscription** is a named, durable cursor on a topic, and every consumer attaches to a subscription. Several subscriptions on one topic each get every message, like several Kafka groups on one topic. What differs is the **subscription type**, which says how a subscription's messages are spread over the consumers attached to it.

Durable is the default mode: the cursor survives a broker restart. A **NonDurable** subscription loses its cursor when the broker stops, and Pulsar's Reader API uses one: it is how Pulsar reads from a position without a subscription to manage, like a Kafka consumer with `assign()` and no group.

## The four types

```
topic: m1 m2 m3 m4 m5 m6   (keys: A B A C B A)

exclusive    C1: m1 m2 m3 m4 m5 m6      a second consumer is refused
failover     C1: m1 m2 m3 m4 m5 m6      C2 waits, and takes over if C1 goes
shared       C1: m1 m3 m5   C2: m2 m4 m6          round robin, no order
key_shared   C1: m1(A) m3(A) m6(A) m4(C)   C2: m2(B) m5(B)   same key, same consumer
```

The docs, type by type:

- **Exclusive** (the default): "only allows a single consumer to attach to the subscription." A second consumer on the same subscription gets an error.
- **Failover**: several consumers attach, one is the active consumer for each topic or partition, and "If it disconnects, the next consumer in line takes over." The docs warn that a switchover can bring duplicates or out-of-order delivery.
- **Shared**: messages go round robin, each to one consumer. "Shared subscriptions do not guarantee message ordering or support cumulative acknowledgment."
- **Key_Shared**: "messages with the same key or same ordering key are delivered to only one consumer." In the default **AUTO_SPLIT** mode the broker splits the key hash range over the consumers; in **STICKY** mode each consumer declares its own ranges. Since Pulsar 4.0.0, AUTO_SPLIT keeps per-key order when consumers join and leave: a key moves to a new consumer only after its unacknowledged messages are acknowledged or the old consumer disconnects. Producers must turn batching off or use key-based batching, because "The default batching strategy may pack messages with different keys into the same batch."

The point of key_shared is that one **non-partitioned** topic can feed twenty consumers with per-key order. A Kafka consumer group can never have more busy members than the topic has partitions ([[consumer-groups]]).

## The Kafka form of each

| Pulsar subscription | Nearest Kafka form | What is different |
| --- | --- | --- |
| exclusive | a consumer group with one member | Kafka does not refuse a second member; it gets no partitions, or some of them |
| failover | a consumer group on a one-partition topic with a spare member | the spare takes the partition in a rebalance, after a leave or `session.timeout.ms` |
| shared | a share group ([[share-groups]]) | close: per-record acquisition, any number of members per partition, no order |
| key_shared | a keyed topic read by a consumer group | the number of busy members is capped at the partition count, and keys move with whole partitions |
| several subscriptions on one topic | several consumer groups on one topic | the same |

Kafka's design docs give the two rules this table rests on: a partition is "consumed by exactly one consumer within each subscribing consumer group at any given time", and in a share group "The number of consumers in a share group can exceed the number of partitions in a topic."

## key_shared on Kafka: a keyed topic and a group

Keys decide the partition ([[topics-partitions-and-offsets]]), and a group gives each partition to one member, so a key reaches one member and stays in order. Build it: a three-partition topic, two consumers in one group, then keyed records.

```console runnable
$ mkdir -p ~/lab/pulsar

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic carts --partitions 3
Created topic carts.

$ for w in 1 2; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic carts --group pool --from-beginning --formatter-property print.key=true --timeout-ms 15000 > ~/lab/pulsar/c$w.txt 2>/dev/null & done

$ w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pool --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ for n in 1 2 3; do for k in A B C D E F; do echo "$k:$k-$n"; done; done | kcat -b localhost:9092 -P -t carts -K:

$ wait

$ cat ~/lab/pulsar/c1.txt
A	A-1
C	C-1
D	D-1
F	F-1
A	A-2
C	C-2
D	D-2
F	F-2
A	A-3
C	C-3
D	D-3
F	F-3

$ cat ~/lab/pulsar/c2.txt
B	B-1
E	E-1
B	B-2
E	E-2
B	B-3
E	E-3
```

- **The consumers start first**, with `--from-beginning` so a new group reads from offset 0, and `--timeout-ms 15000` so each stops after 15 idle seconds. The console consumer's KIP-848 notice goes to stderr, which `2>/dev/null` drops: it says the console consumer still uses the classic rebalance protocol unless told `group.protocol=consumer`. The timeout's exit message goes to stderr too, so the files hold only records.
- **The bounded `until`** waits for the group to be `Stable` with 2 members, so the partitions are assigned before the records arrive. It gives up after 60 tries, a second apart, so a group that never settles cannot hang the lab.
- **`kcat -P -K:`**: produce, splitting each line at the first `:` into key and value. kcat hashes keys with librdkafka's default partitioner, not the Java client's murmur2, so the same key may land on another partition than a Java producer would put it; each client is consistent with itself.
- **`print.key=true`**: the consumer prints the key, a tab, then the value.

Every key is in one file, and in each file a key's values run 1, 2, 3: Pulsar's key_shared promise. Check it rather than trust the eye:

```console runnable
$ cut -f1 ~/lab/pulsar/c1.txt | sort -u > ~/lab/pulsar/k1; cut -f1 ~/lab/pulsar/c2.txt | sort -u > ~/lab/pulsar/k2; comm -12 ~/lab/pulsar/k1 ~/lab/pulsar/k2 | wc -l
0
```

`comm -12` prints the lines both sorted key lists share: none. The two members' split is uneven, four keys in `c1.txt` and two in `c2.txt`, because the keys follow partitions: with 3 partitions and 2 members, the range assignor gives one member two partitions. The two partitions go to the member whose random member id sorts first, so on another run `c1.txt` and `c2.txt` can swap. A Pulsar key_shared subscription splits the key hash range over the consumers themselves. To give each of six workers its own share of keys in Kafka, the topic needs at least six partitions.

## shared on Kafka: a share group

A Pulsar shared subscription is a work queue: any consumer takes any message. A Kafka share group does the same, on a single partition:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic tickets --partitions 1
Created topic tickets.

$ seq 1 6 | sed 's/^/ticket-/' | kcat -b localhost:9092 -P -t tickets

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name desk --alter --add-config share.auto.offset.reset=earliest
Completed updating config for group desk.

$ for w in 1 2; do kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic tickets --group desk --command-property share.acquire.mode=record_limit --command-property max.poll.records=1 --timeout-ms 15000 > ~/lab/pulsar/s$w.txt 2>/dev/null & done

$ wait

$ wc -l ~/lab/pulsar/s1.txt ~/lab/pulsar/s2.txt
 3 /home/learner/lab/pulsar/s1.txt
 3 /home/learner/lab/pulsar/s2.txt
 6 total

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group desk

GROUP           TOPIC           PARTITION  START-OFFSET  LAG
desk            tickets         0          4             0
```

- **`share.auto.offset.reset=earliest`**: a group config, set before the group first reads, so it starts at offset 0. A new share group starts at the end otherwise.
- **`share.acquire.mode=record_limit`** and **`max.poll.records=1`**: one record per fetch, so the two members share the six; the default `batch_optimized` mode can hand a whole batch to whichever asks first. Here the split came out three and three; it varies, and a member that starts first can take more.
- **`LAG 0`**: nothing is left; all six records are acknowledged. The describe prints a blank line before its table, as the group tools do.
- **`START-OFFSET 4`**, not 6: the tool shows the share-partition's state as last written to `__share_group_state`, and the broker moves the start offset past finished records only after a write, so the last write here still carried 4 ([[share-groups]]). LAG is the column that says a group is done.

Two members read one partition, each ticket went to one of them, in no promised order: a Pulsar shared subscription.

## Acknowledgement, retries and dead letters

| Pulsar | Kafka consumer group | Kafka share group |
| --- | --- | --- |
| individual ack, one message | no: one offset per partition | ACCEPT, per record |
| cumulative ack, "this and everything before" (not in shared or key_shared) | committing an offset | none |
| negative ack, redelivered after a backoff (1 s to 60 s) | seek back, or a retry topic ([[consumer-patterns]]) | RELEASE |
| ack timeout (off by default) | `max.poll.interval.ms` | the acquisition lock, 30 s by default |
| retry letter topic `<topic>-<subscription>-RETRY` (shared only) | retry topics you build | delivery count, RELEASE |
| dead letter topic `<topic>-<subscription>-DLQ`, after `maxRedeliverCount` (shared, key_shared) | a dead-letter topic you build | REJECT, or the group's DLQ (4.4) |
| delayed delivery (shared, key_shared) | none | none |

Two details from Pulsar's docs that a Kafka user would not guess:

- The redelivery counter behind `maxRedeliverCount` "exists only in memory" and resets on a broker restart, a bundle or topic unload, or a consumer disconnect, so a message can loop without reaching the dead-letter topic. The docs recommend `reconsumeLater` with `enableRetry(true)`, which counts through the retry topic.
- A dead-letter topic with no subscription can lose its messages; set `initialSubscriptionName` on the policy.

Pulsar's `RETRY` and `DLQ` topics are the pattern from [[consumer-patterns]], built into the client. Kafka 4.4's share-group dead-letter queues ([[share-groups]]) are the first such built-in in Kafka.

```mistakes
- **Assuming exclusive is a Kafka group.** A Kafka group accepts any number of members; exclusive refuses the second.
- **Adding consumers to a Kafka group to widen a key_shared-style pool.** Past the partition count they sit idle; add partitions.
- **Using a share group where per-key order matters.** Share groups promise no order; a keyed topic and a consumer group do.
- **Cumulative acks on a shared subscription.** Pulsar refuses them; acknowledge each message.
- **Batching with a key_shared producer.** Default batches mix keys; turn batching off or use key-based batching.
- **Trusting maxRedeliverCount alone.** Its counter lives in memory; use the retry topic for a reliable limit.
```

## Practice

```quiz
id: ps-default
question: What is Pulsar's default subscription type?
options:
  - shared
  - failover
  - text: exclusive
    correct: true
  - key_shared
explain: Exclusive allows one consumer; a second is refused.
```

```quiz
id: ps-keyshared
question: A non-partitioned Pulsar topic has a key_shared subscription with eight consumers. What is the nearest Kafka setup that keeps per-key order with eight busy workers?
options:
  - A one-partition topic with an eight-member consumer group
  - A one-partition topic with an eight-member share group
  - text: A keyed topic with at least eight partitions and an eight-member consumer group
    correct: true
  - Eight consumer groups on one topic
explain: Only one group member reads a partition, so the partition count caps the workers. A share group would not keep key order.
```

```quiz
id: ps-shared
question: Which Kafka feature is closest to a Pulsar shared subscription?
options:
  - text: A share group
    correct: true
  - A consumer group with cooperative rebalancing
  - A compacted topic
  - Static membership
explain: Both hand each message to one of any number of consumers, with no order across them.
```

```quiz
id: ps-failover
question: What does a second consumer on a Pulsar failover subscription of a one-partition topic do?
options:
  - It gets every other message
  - It is refused
  - text: It waits, and becomes the active consumer if the first disconnects
    correct: true
  - It gets a copy of every message
explain: A Kafka group on a one-partition topic behaves the same way; the spare member owns nothing until a rebalance gives it the partition.
```

```quiz
id: ps-cumulative
question: Why can a shared subscription not acknowledge cumulatively?
options:
  - Shared subscriptions do not acknowledge at all
  - text: Consumers get messages in no particular order, so "everything before this one" would cover messages other consumers still hold
    correct: true
  - Cumulative acks need a partitioned topic
  - Cumulative acks are only for readers
explain: A Kafka offset commit is cumulative for the same reason, since one consumer owns the partition.
```

```quiz
id: ps-subs
question: A Pulsar topic has two subscriptions, billing (shared) and audit (exclusive). Who gets each message?
options:
  - Either billing or audit
  - text: Both subscriptions get every message; inside billing, one consumer gets it
    correct: true
  - Only audit, since exclusive wins
  - Only billing's consumers
explain: Like two Kafka consumer groups on one topic, where each group gets everything.
```

```task
id: ps-keyed
title: key_shared on Kafka
goal: |
  The topic `sessions` has 3 partitions and is empty, and `~/lab/pulsar/sessions.txt` holds 12 records as `key:value` lines. Reproduce a Pulsar key_shared subscription: start **two** console consumers in the group `stickers`, in the background, each printing keys (`print.key=true`), reading from the beginning and stopped with `--timeout-ms`, writing to `~/lab/pulsar/m1.txt` and `~/lab/pulsar/m2.txt`. Wait until the group is Stable with both members, then produce the file to `sessions` with each line's key, and wait for both consumers to stop.
setup: |
  @include shared/pr.sh
  stop_consumers
  lab_dir
  rm -f /home/learner/lab/pulsar/m1.txt /home/learner/lab/pulsar/m2.txt
  drop_group stickers
  fresh_topic sessions 3
  for n in 1 2 3; do for k in u1 u2 u3 u4; do echo "$k:$k-$n"; done; done > /home/learner/lab/pulsar/sessions.txt
hints:
  - "`kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic sessions --group stickers --from-beginning --formatter-property print.key=true --timeout-ms 15000 > ~/lab/pulsar/m1.txt 2>/dev/null &`, then the same into m2.txt."
  - "Wait with the bounded `until` loop on `kafka-consumer-groups.sh --describe --group stickers --state` from the lesson."
  - "`kcat -b localhost:9092 -P -t sessions -K: < ~/lab/pulsar/sessions.txt`, then `wait`."
checks:
  - name: the group read all 12 records
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group stickers 2>/dev/null | awk '$2=="sessions" {s+=$4} END {print s}'
    expect: "12"
    within: 60
  - name: the two files hold the 12 records between them
    run: cat /home/learner/lab/pulsar/m1.txt /home/learner/lab/pulsar/m2.txt | cut -f2 | sort | tr '\n' ' '
    expect: u1-1 u1-2 u1-3 u2-1 u2-2 u2-3 u3-1 u3-2 u3-3 u4-1 u4-2 u4-3
    within: 60
  - name: no key reached both consumers
    run: cut -f1 /home/learner/lab/pulsar/m1.txt | sort -u > /tmp/pr-k1; cut -f1 /home/learner/lab/pulsar/m2.txt | sort -u > /tmp/pr-k2; comm -12 /tmp/pr-k1 /tmp/pr-k2 | wc -l
    expect: "0"
  - name: each consumer saw each key's values in order
    run: cat /home/learner/lab/pulsar/m1.txt /home/learner/lab/pulsar/m2.txt | awk -F'\t' '{split($2, a, "-"); if (a[2] <= last[$1]) bad++; last[$1] = a[2]} END {print bad + 0}'
    expect: "0"
solution: |
  for w in 1 2; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic sessions --group stickers --from-beginning --formatter-property print.key=true --timeout-ms 15000 > ~/lab/pulsar/m$w.txt 2>/dev/null & done
  w=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group stickers --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done
  kcat -b localhost:9092 -P -t sessions -K: < ~/lab/pulsar/sessions.txt
  wait
```

```task
id: ps-shared-task
title: A shared subscription on Kafka
goal: |
  The topic `orders-q` has one partition holding eight records. Reproduce a Pulsar shared subscription: set the share group `packers` to start at the earliest offset, then read the topic with **two** console share consumers in `packers`, running at the same time in the background, each taking one record per fetch and stopped with `--timeout-ms`, writing to `~/lab/pulsar/p1.txt` and `~/lab/pulsar/p2.txt`. Every record must end acknowledged.
setup: |
  @include shared/pr.sh
  stop_consumers
  lab_dir
  rm -f /home/learner/lab/pulsar/p1.txt /home/learner/lab/pulsar/p2.txt
  drop_group packers
  # a group's dynamic config can outlive the group, so a second try starts without it too
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name packers --alter --delete-config share.auto.offset.reset >/dev/null 2>&1 || true
  fresh_topic orders-q 1
  seq 1 8 | sed 's/^/order-/' | kcat -b localhost:9092 -P -t orders-q
hints:
  - "`kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name packers --alter --add-config share.auto.offset.reset=earliest`"
  - "`kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic orders-q --group packers --command-property share.acquire.mode=record_limit --command-property max.poll.records=1 --timeout-ms 15000 > ~/lab/pulsar/p1.txt 2>/dev/null &`, the same into p2.txt, then `wait`."
  - "`kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group packers` shows `LAG 0` once every record is acknowledged; read LAG, not START-OFFSET, which can stay behind."
checks:
  - name: packers starts at the earliest offset
    run: kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name packers --describe 2>/dev/null | grep -o '^ *share.auto.offset.reset=[a-z]*' | tr -d ' '
    expect: share.auto.offset.reset=earliest
  - name: packers has nothing left to acknowledge on partition 0
    run: kafka-share-groups.sh --bootstrap-server localhost:9092 --describe --group packers 2>/dev/null | awk '$1=="packers" && $2=="orders-q" {print $3, $5}'
    expect: "0 0"
    within: 60
  - name: the two files hold the eight orders between them, each once
    run: cat /home/learner/lab/pulsar/p1.txt /home/learner/lab/pulsar/p2.txt | sort -V | tr '\n' ' '
    expect: order-1 order-2 order-3 order-4 order-5 order-6 order-7 order-8
    within: 60
solution: |
  kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name packers --alter --add-config share.auto.offset.reset=earliest
  for w in 1 2; do kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic orders-q --group packers --command-property share.acquire.mode=record_limit --command-property max.poll.records=1 --timeout-ms 15000 > ~/lab/pulsar/p$w.txt 2>/dev/null & done
  wait
```

## Clean up

```console runnable
$ kafka-share-groups.sh --bootstrap-server localhost:9092 --delete --group desk
Deletion of requested share groups ('desk') was successful.

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group pool
Deletion of requested consumer groups ('pool') was successful.

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic carts

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic tickets
```
