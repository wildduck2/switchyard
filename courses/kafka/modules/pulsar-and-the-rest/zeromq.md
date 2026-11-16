---
id: zeromq
title: "ZeroMQ: messaging with no broker"
summary: "ZeroMQ is not a broker but a socket library: applications link it and talk to each other directly with REQ/REP, PUB/SUB and PUSH/PULL sockets that queue in memory, reconnect on their own and route by pattern. It is fast and has nothing to run, and it gives up everything a broker gives: storage, replay, acknowledgements and a late subscriber's history. This lesson reads ZeroMQ's patterns from the libzmq reference and the zguide, shows on Kafka what a broker adds, and closes the module and Part 9's self-hosted tour with when to pick Pulsar, Redis Streams, Artemis or ZeroMQ over Kafka, and the reverse."
minutes: 35
objectives:
  - Describe ZeroMQ as a library with no broker, and its REQ/REP, PUB/SUB and PUSH/PULL patterns
  - Explain high-water marks and what each socket type does when it reaches one, dropping or blocking
  - Explain the slow-joiner problem, and show on Kafka how a broker's log removes it
  - List what an application gives up without a broker, and what it gains
  - Say when you would pick Pulsar, Redis Streams, Artemis or ZeroMQ over Kafka, and Kafka over each
sources:
  - title: "libzmq reference: zmq_socket(3)"
    url: https://raw.githubusercontent.com/zeromq/libzmq/master/doc/zmq_socket.adoc
  - title: "libzmq reference: zmq_setsockopt(3)"
    url: https://raw.githubusercontent.com/zeromq/libzmq/master/doc/zmq_setsockopt.adoc
  - title: "ZeroMQ guide, chapter 1: basics (source)"
    url: https://raw.githubusercontent.com/booksbyus/zguide/master/chapter1.txt
  - title: "Kafka design: the consumer"
    url: https://kafka.apache.org/44/design/design/
resources:
  - title: "ZeroMQ guide (zguide)"
    url: https://zguide.zeromq.org/
    kind: book
    note: The book on ZeroMQ by its authors, from hello world to brokers built on top of it; the rendered form of the source cited above.
  - title: "ZeroMQ socket API"
    url: https://zeromq.org/socket-api/
    kind: docs
    note: The project's own page on socket types and patterns.
---

## A library, not a server

Everything else in this course is a server you send messages to. ZeroMQ (libzmq, MPL 2.0, with bindings for most languages; pyzmq for Python) is a library you link into each program, and the programs talk to each other directly. The zguide's own words: "It's sockets on steroids", "mailboxes with routing", and "a library which you just link, without any other dependencies", so "No additional moving pieces, so no additional risk."

A ZeroMQ socket is not a TCP socket. The reference: "0MQ sockets present an abstraction of an asynchronous _message queue_". One socket can connect to many peers, sends whole messages rather than bytes, reconnects by itself, and "messages may be _queued_ in the event that a peer is unavailable to receive them", in memory, in the sending or receiving process.

There is no ZeroMQ in the sandbox: the node's Python has no `zmq` module and this course installs none. The code below is for your own machine with `pip install pyzmq`; the hands-on part shows on Kafka what the missing broker would have done.

## The patterns

Each socket type belongs to a pattern, and a pattern needs its matching pair:

| Pattern | Sockets | The reference says |
| --- | --- | --- |
| request-reply | REQ, REP | REQ "allows only an alternating sequence of _zmq_send(request)_ and subsequent _zmq_recv(reply)_ calls"; REP sends "each reply ... to the _client_ that issued the last request" |
| publish-subscribe | PUB, SUB | "one-to-many distribution of data from a single _publisher_" |
| pipeline | PUSH, PULL | PUSH: "Messages are round-robined to all connected downstream _nodes_"; PULL: "Messages are fair-queued from among all connected upstream _nodes_" |
| exclusive pair | PAIR | "connect a peer to precisely one other peer" |

The newer client-server and radio-dish patterns, and DEALER and ROUTER, the asynchronous forms of REQ and REP, build on the same ideas.

A publisher and a subscriber, in pyzmq:

```python
import zmq
ctx = zmq.Context()

pub = ctx.socket(zmq.PUB)
pub.bind("tcp://*:5556")
pub.send_string("weather.berlin 12C")

sub = ctx.socket(zmq.SUB)
sub.connect("tcp://192.0.2.10:5556")
sub.setsockopt_string(zmq.SUBSCRIBE, "weather.")
print(sub.recv_string())
```

- **`bind` and `connect`**: one side binds an endpoint, the others connect to it; either side can be the one that binds.
- **`SUBSCRIBE`**: "A non-empty 'option_value' shall subscribe to all messages beginning with the specified prefix", and an empty one subscribes to everything. "Initially a 'ZMQ_SUB' socket is not subscribed to any messages", so a SUB with no subscription receives nothing. Filtering by prefix is the nearest thing to NATS subjects; there are no topics to create.

A pipeline: a **ventilator** PUSHes tasks, workers PULL them and PUSH results, and a **sink** PULLs the results. The zguide calls the spreading "load balancing" and the collecting "fair-queuing". It is the competing-consumers queue of RabbitMQ or a share group, without a queue anywhere but in the processes' memory.

## High-water marks: drop or block

Each socket has a **high-water mark**, a cap on the messages it queues per peer: `ZMQ_SNDHWM` and `ZMQ_RCVHWM`, 1000 messages by default. What a socket does when it hits the mark, its "mute state", depends on its type:

| Socket | At the high-water mark |
| --- | --- |
| PUB | drops: messages to that subscriber "shall instead be dropped until the mute state ends", and send "shall never block" |
| PUSH | blocks: "messages are not discarded" |
| REQ, PULL, PAIR, DEALER | block |

A fast publisher and a slow subscriber therefore lose messages, silently. A Kafka producer and a slow consumer lose nothing: the consumer falls behind and its lag grows ([[monitoring]]) while the records wait on the broker's disk.

## The slow joiner

PUB/SUB has a second way to lose messages. The zguide: "If a publisher has no connected subscribers, then it will simply drop all messages", and, since connecting takes time, "the subscriber will always miss the first messages that the publisher sends". A subscriber that starts after a message was sent never sees it. ZeroMQ's answer is to build a sync step or a store on top; the zguide spends later chapters doing exactly that.

A broker's log is the opposite. Publish first, subscribe later:

```console runnable
$ mkdir -p ~/lab/pulsar

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic weather --partitions 1
Created topic weather.

$ printf '%s\n' 'berlin 12C' 'lisbon 19C' 'oslo 4C' | kcat -b localhost:9092 -P -t weather

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic weather --from-beginning --max-messages 3 --timeout-ms 20000 2>/dev/null
berlin 12C
lisbon 19C
oslo 4C
```

The consumer did not exist when the three records were sent, and it read all three: the records were on the broker, and `--from-beginning` started at offset 0. A ZeroMQ subscriber in its place would have printed nothing. That is the trade in one example: ZeroMQ has no hop through a broker, no broker to run, and no history.

## What you give up, and what you get

| Without a broker (ZeroMQ) | With Kafka |
| --- | --- |
| no storage: a message lives in a sender's or receiver's memory | every record on disk, replicated |
| a crashed process loses what it had queued | the broker keeps it; a consumer resumes from its committed offset |
| no acknowledgements in the library; you add them | offsets, and per-record acks in share groups |
| no replay, no late subscribers | replay from any offset, new groups from earliest |
| peers must find each other (endpoints in config, or a directory you build) | clients find the cluster with `bootstrap.servers` |
| nothing to deploy or operate | brokers, a KRaft quorum, monitoring |
| one hop, microseconds on a LAN, in process with `inproc` | a network hop to the broker and back, and batching ([[producer-basics]]) |

ZeroMQ suits messaging *inside* a system you control: between processes on one host, between services of one application where a lost message is resent or does not matter, market data where only the latest value counts, and as the transport under brokers and tools others build. It is not a place to keep events.

## Clean up

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic weather
```

```mistakes
- **Expecting a SUB socket to receive without a subscription.** It starts subscribed to nothing; set SUBSCRIBE, empty for everything.
- **Expecting a late subscriber to see earlier messages.** PUB drops what no subscriber is connected for.
- **Assuming a fast PUB blocks for a slow SUB.** It drops at the high-water mark; PUSH is the one that blocks.
- **Sending two requests in a row on a REQ socket.** REQ allows only send, receive, send, receive.
- **Calling ZeroMQ a message queue.** It is a library with in-memory queues in each process; durability is yours to build.
```

## When you would pick each over Kafka, and the reverse

The module's four, from what their own docs say and what the tasks showed:

| | Pulsar 5.0 | Redis Streams 8.10 | Artemis 2.57 | ZeroMQ | Kafka 4.4 |
| --- | --- | --- | --- | --- | --- |
| What it is | log platform, brokers + BookKeeper | a data type in an in-memory server | queue broker, JMS and five protocols | a socket library | log platform |
| Storage | ledgers on bookies, tiered offload | memory, RDB or AOF | journal, paging to disk | none | segments on each replica, tiered |
| Delete on read | yes, unless retention is set | no, trimmed by MAXLEN or MINID | yes | nothing stored | no, kept for retention |
| Work queue | shared subscription | consumer group, any number of consumers | anycast queue | PUSH/PULL | share group, or a group capped at partitions |
| Per-key order across many workers | key_shared, wider than partitions | no; one stream per shard | message groups (not covered here) | no | keyed partitions and a consumer group |
| Retries and dead letters | retry and DLQ topics in the client | delivery count; you move the entry | redelivery and a dead-letter address (not covered here) | none | share-group DLQs (4.4), or topics you build |
| Multi-tenancy | tenants and namespaces | databases and ACLs | addresses, security settings | none | prefixes and ACLs |
| Geo-replication | in the brokers | none in open source | broker federation and mirroring (not covered here) | none | MirrorMaker 2 |
| Processing and connectors | Functions, IO | none | none | none | Streams, Connect, and every engine |
| To run | brokers, bookies, a metadata store | one Redis | a primary and backup per broker pair | nothing | brokers and a KRaft quorum |

**Pick Pulsar** when tenants and namespaces with their own policies matter, when many consumers of one topic need per-key order without adding partitions (key_shared), when queue and log semantics must live in one platform, when brokers must scale apart from storage and hand topics off in milliseconds, or when geo-replication should be a namespace setting. **Pick Kafka over it** for its ecosystem, Connect, Streams, every client and every managed service, for one kind of server to run instead of three, and for the many more engineers who know it.

**Pick Redis Streams** when the system already runs Redis, the stream fits in memory, the workers are few and want per-entry acks and claims, and losing the last moment of writes on a failover is acceptable. **Pick Kafka over it** when the log must outlive a server and grow past memory, when order per key must hold across many workers, or when the stream feeds other systems.

**Pick Artemis** when applications speak JMS or Jakarta Messaging, AMQP, MQTT, STOMP or OpenWire and you want one broker for them, when messages are commands that should vanish once handled, or when an ActiveMQ Classic estate is being moved forward. **Pick Kafka over it** when events must be kept and replayed, when many independent readers need the same data, or when throughput must grow by adding brokers.

**Pick ZeroMQ** when processes you control need the fastest possible path between them and no broker in the way: in-process pipelines, a fan-out of prices where only the newest matters, a transport inside your own tools. **Pick Kafka over it** the moment a message must not be lost, must be read by someone who was not listening, or must be read again.

Comparison posts from StreamNative (Pulsar), Redis Inc., the companies selling Artemis support, and Confluent (Kafka) are vendor sources and argue for their product. Each task in this module is small enough to rerun on your own workload first.

## Practice

```quiz
id: zm-broker
question: Where does a ZeroMQ PUB/SUB message wait if the subscriber is slow?
options:
  - On the ZeroMQ broker's disk
  - text: In memory, in the sending or receiving process, up to the high-water mark; past it the PUB drops
    correct: true
  - In a queue on a server you run
  - Nowhere; PUB blocks until the subscriber reads
explain: There is no broker; PUB drops at the high-water mark, PUSH blocks.
```

```quiz
id: zm-slow
question: A ZeroMQ subscriber connects one second after the publisher sent its first ten messages. What does it receive?
options:
  - All ten, then new ones
  - text: Only messages sent after it connected and subscribed
    correct: true
  - The last message only
  - Nothing until the publisher restarts
explain: The slow-joiner problem. A Kafka consumer can start at the earliest offset instead.
```

```quiz
id: zm-push
question: Which pair spreads tasks over several workers, each task to one?
options:
  - PUB and SUB
  - text: PUSH and PULL
    correct: true
  - REQ and REP
  - PAIR and PAIR
explain: PUSH round-robins to its downstream PULL sockets; PUB gives every subscriber a copy.
```

```quiz
id: zm-pick
question: Which job fits ZeroMQ better than Kafka?
options:
  - An audit log kept for seven years
  - Order events read by billing, search and a data lake
  - text: Price updates between processes on one host, where only the latest value matters
    correct: true
  - Change data capture from PostgreSQL
explain: No broker hop and no storage are a gain only when losing or skipping a message is fine.
```

```quiz
id: zm-pulsar-pick
question: Which need points to Pulsar rather than Kafka?
options:
  - Kafka Streams applications
  - text: Twenty consumers of one topic with per-key order, without adding partitions
    correct: true
  - The widest choice of managed services
  - A single kind of server to operate
explain: key_shared spreads keys over consumers; a Kafka group is capped at the partition count.
```

```task
id: zm-late
title: A late subscriber on Kafka
goal: |
  The topic `ticks` has one partition with four records, sent before any consumer existed. As a subscriber that joins late, read every one of them with a console consumer in the group `latecomer`, from the beginning, stopped with `--max-messages 4` and `--timeout-ms`, writing them to `~/lab/pulsar/ticks.txt`. A ZeroMQ SUB socket would have missed them all.
setup: |
  @include shared/pr.sh
  stop_consumers
  lab_dir
  rm -f /home/learner/lab/pulsar/ticks.txt
  drop_group latecomer
  fresh_topic ticks 1
  printf '%s\n' t1 t2 t3 t4 | kcat -b localhost:9092 -P -t ticks
hints:
  - "`--from-beginning` makes a new group start at offset 0."
  - "`kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ticks --group latecomer --from-beginning --max-messages 4 --timeout-ms 20000 > ~/lab/pulsar/ticks.txt 2>/dev/null`"
checks:
  - name: ticks.txt holds the four records in order
    run: cat /home/learner/lab/pulsar/ticks.txt | tr '\n' ' '
    expect: t1 t2 t3 t4
  - name: latecomer has committed offset 4
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group latecomer 2>/dev/null | awk '$2=="ticks" {print $4}'
    expect: "4"
    within: 30
solution: |
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic ticks --group latecomer --from-beginning --max-messages 4 --timeout-ms 20000 > ~/lab/pulsar/ticks.txt 2>/dev/null
```

```task
id: zm-sockets
title: ZeroMQ sockets in a file
goal: |
  Write `~/lab/pulsar/zmq.txt` with exactly four lines, `fanout=`, `tasks=`, `pubfull=` and `pushfull=` in that order, each followed by one lowercase word:

  - `fanout=`: the socket that sends every subscriber a copy (`pub`, `push` or `req`).
  - `tasks=`: the socket that spreads tasks round robin over workers (`pub`, `push` or `req`).
  - `pubfull=`: what a PUB socket does at its high-water mark (`drop` or `block`).
  - `pushfull=`: what a PUSH socket does at its high-water mark (`drop` or `block`).
setup: |
  mkdir -p /home/learner/lab/pulsar
  rm -f /home/learner/lab/pulsar/zmq.txt
hints:
  - "`printf '%s\\n' fanout=... tasks=... pubfull=... pushfull=... > ~/lab/pulsar/zmq.txt`"
checks:
  - name: zmq.txt has the four answers
    run: tr -d ' \r' < /home/learner/lab/pulsar/zmq.txt | tr 'A-Z' 'a-z' | grep -v '^$'
    expect: |
      fanout=pub
      tasks=push
      pubfull=drop
      pushfull=block
solution: |
  mkdir -p ~/lab/pulsar
  printf '%s\n' fanout=pub tasks=push pubfull=drop pushfull=block > ~/lab/pulsar/zmq.txt
```
