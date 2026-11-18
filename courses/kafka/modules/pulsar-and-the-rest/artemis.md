---
id: artemis
title: "Artemis: addresses, routing types and the journal"
summary: "Apache Artemis, long known as ActiveMQ Artemis, is the Java world's queue broker: JMS and Jakarta Messaging over its Core protocol, and AMQP 1.0, MQTT, STOMP and OpenWire on the same port set. Messages are sent to addresses and consumed from queues, an address's routing type decides whether one queue or every queue gets a message, memory overflows into paging, and everything durable goes through an append-only journal. This lesson reads that model from the Artemis manual and does its two routing types on Kafka."
minutes: 30
objectives:
  - Name Artemis's addresses, queues and the anycast and multicast routing types, and map JMS queues and topics onto them
  - Do anycast and multicast on Kafka with one consumer group and with several
  - Explain paging and the four address-full policies, and why Kafka has no equivalent
  - Describe the append-only journal, its types and sync settings, and set it against Kafka's segment files
  - Say how Artemis high availability with primary and backup brokers differs from Kafka's partition replicas
sources:
  - title: "Artemis manual: address model"
    url: https://artemis.apache.org/components/artemis/documentation/latest/address-model.html
  - title: "Artemis manual: paging"
    url: https://artemis.apache.org/components/artemis/documentation/latest/paging.html
  - title: "Artemis manual: persistence (the journal)"
    url: https://artemis.apache.org/components/artemis/documentation/latest/persistence.html
  - title: "Artemis manual: protocols and interoperability"
    url: https://artemis.apache.org/components/artemis/documentation/latest/protocols-interoperability.html
  - title: "Artemis manual: high availability and failover"
    url: https://artemis.apache.org/components/artemis/documentation/latest/ha.html
  - title: "Apache Artemis"
    url: https://artemis.apache.org/
---

## What Artemis is

Artemis is a "multi-protocol message broker" from the Apache Software Foundation, Apache 2.0, written in Java. It grew out of HornetQ and lived under the ActiveMQ project as **ActiveMQ Artemis**; its site and manual now sit at artemis.apache.org under the name **Apache Artemis**, and the old activemq.apache.org manual links redirect there. The manual quoted here is the one for **2.57.0** (9 September 2026). It is not in the sandbox; this lesson teaches from the manual and runs its routing ideas on Kafka.

Where Kafka speaks one protocol, Artemis speaks five:

- **Core**, its own protocol. Its **JMS and Jakarta Messaging** clients are "Implemented on top of the core protocol"; JMS is an API, not a wire format.
- **AMQP 1.0**: "Any client that supports the AMQP 1.0 specification" can use it.
- **MQTT** 3.1, 3.1.1 and 5, and **STOMP** 1.0 to 1.2.
- **OpenWire**, for clients of the older ActiveMQ "Classic" 5.12 and later.

That is the main reason people run it: a Java application written against JMS, or a fleet of MQTT devices, talks to it with the client it already has.

## Addresses, queues and routing types

Artemis's model has three parts:

- **Address**: "Messages are _sent_ to an address." An address has a name, a routing type, and zero or more queues.
- **Queue**: "Messages are _consumed_ from a queue." Each queue is bound to one address.
- **Routing type**: "A routing type determines how messages are routed from an address to the queue(s) bound to that address."

```
              anycast address "orders"                multicast address "prices"
 producer --> [ orders ] --> queue orders          producer --> [ prices ] --+--> queue prices.desk
                               |    |                                        +--> queue prices.risk
                        consumer A  consumer B                               +--> queue prices.audit
                      (each message to one)                          (each queue gets a copy)
```

- **Anycast** routes to "a single queue on the address": point-to-point, for "competing consumer" patterns. A JMS **queue** is an anycast address with one queue of the same name.
- **Multicast** routes to "every queue on the address": publish/subscribe. A JMS **topic** is a multicast address, and each subscription is a queue of its own on it.
- **Fully qualified queue names**, `address::queue`, let a client read one named queue on a multicast address.
- The broker creates addresses and queues automatically "to support the semantics" of the protocol a client uses, unless that is turned off.

A queue is a queue in the RabbitMQ sense: a message consumed and acknowledged is gone. Kafka's model has topics where Artemis has addresses, consumer groups where it has queues, and no routing type: a Kafka topic is always "multicast" between groups and "anycast" inside one.

| Artemis | Kafka |
| --- | --- |
| address | topic |
| anycast: one queue, competing consumers | one consumer group (or one share group) |
| multicast: a queue per subscriber | one consumer group per subscriber |
| a subscription's queue holds its own copy | every group reads the same log at its own offset |
| message deleted on acknowledge | record kept for retention |
| `address::queue` | `--group NAME` |

## Anycast and multicast on Kafka

Four alerts on a one-partition topic, read three ways: two subscribers that each want everything (multicast), and one group of two competing members (anycast):

```console runnable
$ mkdir -p ~/lab/pulsar

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic alerts --partitions 1
Created topic alerts.

$ printf '%s\n' disk-full cpu-high link-down fan-fail | kcat -b localhost:9092 -P -t alerts

$ for g in pager email; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic alerts --group $g --from-beginning --max-messages 4 --timeout-ms 20000 > ~/lab/pulsar/$g.txt 2>/dev/null & done; wait

$ wc -l < ~/lab/pulsar/pager.txt; wc -l < ~/lab/pulsar/email.txt
4
4

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --all-groups 2>/dev/null | awk '$2=="alerts" {print $1, $3, $4, $5}'
email 0 4 4
pager 0 4 4
```

- **`--max-messages 4 --timeout-ms 20000`**: each consumer stops after four records, or after 20 idle seconds if fewer come. `2>/dev/null` drops what the consumers write to stderr, so the files hold only the alerts.
- **`--all-groups`**: describe every group. The `awk` keeps the `alerts` rows and prints the group, partition, committed offset and log-end offset. The tool printed `email` before `pager` here; the task below pipes the rows through `sort` rather than rely on that order.

Both groups are at offset 4 of 4: each got every alert, as each queue on a multicast address would. The difference is underneath. Artemis put a copy of each message in each subscriber's queue; Kafka stored each record once, and the groups are two positions in the same log. A new subscriber in Artemis sees only what arrives after its queue exists; in Kafka a new group can start at the earliest offset.

Anycast is a single group. With one partition, a classic consumer group gives all four to one member; a share group spreads them, as the subscriptions lesson of this module showed. Artemis's anycast queue, like RabbitMQ's, spreads them over its consumers.

## Paging: when memory fills

Artemis keeps a queue's messages in memory for speed, and when an address holds more than it may, its **address-full policy** decides what happens:

| `address-full-policy` | What happens to further messages |
| --- | --- |
| `PAGE` (the default) | written to page files on disk, read back as consumers catch up |
| `DROP` | "silently dropped" |
| `FAIL` | dropped, and the producer gets an exception |
| `BLOCK` | the producer blocks until memory is freed |

- **`max-size-bytes`**: per address, `-1` (off) by default. **`global-max-size`**: across all addresses, 50% of the JVM's `-Xmx` by default.
- **`page-size-bytes`**: each page file's size, 10 MB by default. A page file is removed once all its messages are acknowledged.
- Paging has costs: a consumer with a restrictive selector scans page files, and on a multicast address "a single slow or lazy subscription" makes the others read through paging too.

Kafka has no paging because it has no in-memory queue to overflow: every record goes to the partition's log on disk, the OS page cache keeps recent data hot, and a slow consumer just reads further back. Kafka's nearest knobs are on the producer side: `buffer.memory` and `max.block.ms`, where a full buffer blocks `send()`, like `BLOCK`, and then throws, like `FAIL`.

## The journal

Durable data in Artemis goes through a journal: "The file journal is an _append-only_ journal."

- Files are "pre-created to a fixed size and initially filled with padding": `journal-file-size`, 10 MiB by default, and `journal-min-files` of them at start.
- Acknowledgements append **delete records**; a file whose records are all deleted is reclaimed, and compaction removes dead space (`journal-compact-min-files` 10, `journal-compact-percentage` 30).
- `journal-type`: `ASYNCIO` (Linux libaio, the default for messages, falling back to `NIO`), `NIO`, or `MAPPED`. A separate **bindings journal**, always NIO, holds queue definitions.
- `journal-sync-transactional` and `journal-sync-non-transactional`, both `true`: "non-transactional message data (sends and acknowledgements) are flushed to disk each time."
- A JDBC store can replace the file journal, slower for paging and large messages.

Set beside [[the-log-on-disk]]: a Kafka segment is append-only too, but it is the data itself, read by consumers, and it is never compacted for acknowledgements: it is deleted whole by retention. Kafka does not fsync each write by default; it relies on replication across brokers. Artemis's journal is a recovery log for messages that live in queues, flushed on every send by default.

## High availability

Artemis pairs brokers: a **primary** serves clients and a **backup** "is passive most of the time", not "accepting remote connections" until the primary fails. With **shared store** both use one data directory on a shared file system; with **replication** the primary copies all durable data to the backup over the network. Only data "written to storage" survives failover, and a replicated pair can use ZooKeeper (three nodes or more) through a pluggable lock manager to avoid split brain. A cluster of several primaries spreads load, but a queue still lives on one broker at a time.

Kafka replicates per partition: every broker leads some partitions and follows others, there are no idle backups, and leadership moves partition by partition ([[replication-and-isr]]).

```mistakes
- **Calling JMS a protocol.** It is a Java API; Artemis's JMS client speaks Core.
- **Expecting a late multicast subscriber to see old messages.** Its queue only receives what arrives after it exists; a new Kafka group can read from earliest.
- **Mapping a JMS topic subscription to one Kafka partition.** It maps to a consumer group.
- **Leaving the default PAGE policy on a disk that can fill.** Paging moves the problem from memory to disk; size `max-size-bytes` and watch slow subscriptions.
- **Counting an Artemis backup as capacity.** It is passive until its primary fails.
```

## Practice

```quiz
id: ar-anycast
question: Three consumers read a JMS queue on Artemis. How is each message delivered?
options:
  - To all three
  - text: To one of them; a JMS queue is an anycast address with one queue
    correct: true
  - To the first consumer only
  - To one consumer per partition
explain: Multicast addresses, JMS topics, give each subscription's queue a copy.
```

```quiz
id: ar-multicast
question: What is the Kafka equivalent of three subscriptions on an Artemis multicast address?
options:
  - One consumer group with three members
  - text: Three consumer groups on one topic
    correct: true
  - Three partitions
  - A share group
explain: Each group reads every record, as each queue on the address gets every message.
```

```quiz
id: ar-fail
question: Which address-full-policy drops further messages and gives the producer an exception?
options:
  - PAGE
  - DROP
  - text: FAIL
    correct: true
  - BLOCK
explain: DROP drops silently, BLOCK makes the producer wait, PAGE (the default) writes to disk.
```

```quiz
id: ar-journal
question: What happens in the Artemis journal when a message is acknowledged?
options:
  - The record is overwritten in place
  - text: A delete record is appended; files whose records are all deleted are reclaimed, and compaction removes dead space
    correct: true
  - Nothing; messages stay for retention
  - The journal file is truncated
explain: The journal is append-only. A Kafka segment is deleted whole by retention, whoever read it.
```

```quiz
id: ar-paging
question: Why does Kafka need nothing like Artemis paging?
options:
  - Kafka drops messages when memory fills
  - text: Every record is written to the partition log on disk, so there is no in-memory queue to overflow
    correct: true
  - Kafka keeps all messages in the JVM heap
  - Kafka producers always block
explain: A slow Kafka consumer reads older data from disk or the page cache.
```

```task
id: ar-fanout
title: A multicast address on Kafka
goal: |
  The topic `quotes` has one partition with five records. Three subscribers, the groups `desk`, `risk` and `archive`, must each receive **every** record, as three queues on an Artemis multicast address would. Read the topic once with a console consumer in each group, from the beginning, each stopped with `--max-messages 5` and `--timeout-ms`, so that every group ends with all five records committed.
setup: |
  @include shared/pr.sh
  stop_consumers
  for g in desk risk archive; do drop_group $g; done
  fresh_topic quotes 1
  printf '%s\n' q1 q2 q3 q4 q5 | kcat -b localhost:9092 -P -t quotes
hints:
  - "`kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic quotes --group desk --from-beginning --max-messages 5 --timeout-ms 20000`"
  - "Run it once for each group, or in a `for g in desk risk archive` loop."
checks:
  - name: every group has committed offset 5 on quotes
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --all-groups 2>/dev/null | awk '$2=="quotes" {print $1, $4}' | sort
    expect: |
      archive 5
      desk 5
      risk 5
    within: 30
solution: |
  for g in desk risk archive; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic quotes --group $g --from-beginning --max-messages 5 --timeout-ms 20000 > /dev/null 2>&1; done
```

```task
id: ar-policies
title: Artemis settings in a file
goal: |
  Write `~/lab/pulsar/artemis.txt` with exactly four lines, `jmsqueue=`, `jmstopic=`, `default=` and `exception=` in that order, each followed by one lowercase word:

  - `jmsqueue=`: the routing type of a JMS queue (`anycast` or `multicast`).
  - `jmstopic=`: the routing type of a JMS topic.
  - `default=`: the default address-full policy (`page`, `drop`, `fail` or `block`).
  - `exception=`: the address-full policy under which a producer gets an exception.
setup: |
  mkdir -p /home/learner/lab/pulsar
  rm -f /home/learner/lab/pulsar/artemis.txt
hints:
  - "`printf '%s\\n' jmsqueue=... jmstopic=... default=... exception=... > ~/lab/pulsar/artemis.txt`"
checks:
  - name: artemis.txt has the four answers
    run: tr -d ' \r' < /home/learner/lab/pulsar/artemis.txt | tr 'A-Z' 'a-z' | grep -v '^$'
    expect: |
      jmsqueue=anycast
      jmstopic=multicast
      default=page
      exception=fail
solution: |
  mkdir -p ~/lab/pulsar
  printf '%s\n' jmsqueue=anycast jmstopic=multicast default=page exception=fail > ~/lab/pulsar/artemis.txt
```

## Clean up

```console runnable
$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group pager --group email
Deletion of requested consumer groups ('pager', 'email') was successful.

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic alerts
```

The group tool names the deleted groups in the order you gave them. The topic delete prints nothing when it succeeds.
