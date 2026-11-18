---
id: two-models
title: Two models side by side
summary: "RabbitMQ and Kafka both move messages from producers to consumers, but they keep them in different places for different lengths of time. A RabbitMQ publisher sends to an exchange, bindings copy the message into queues, the broker pushes it to a consumer and deletes it when the consumer acknowledges. A Kafka producer appends to a partition of a topic, consumers pull from it at an offset they keep, and the record stays until retention removes it. This lesson meets the RabbitMQ 4.0.5 node beside Kafka, its three tools, and a small AMQP client the module builds, and runs the same three orders through both brokers."
minutes: 35
objectives:
  - Name RabbitMQ's connections, channels, virtual hosts, exchanges, bindings, routing keys, queues, consumers and acknowledgements, and put each beside its nearest Kafka idea
  - Use rabbitmqadmin, sudo rabbitmqctl and the management HTTP API, and know which needs sudo and which counts are live
  - Build the module's AMQP 0-9-1 client and read what it sends
  - See a RabbitMQ message deleted on acknowledgement and a Kafka record kept for a second reader
  - Tell push with prefetch from pull with long polling
sources:
  - title: "RabbitMQ: AMQP 0-9-1 model explained"
    url: https://www.rabbitmq.com/tutorials/amqp-concepts
  - title: "RabbitMQ 4.0: queues"
    url: https://www.rabbitmq.com/docs/4.0/queues
  - title: "RabbitMQ 4.0: consumers"
    url: https://www.rabbitmq.com/docs/4.0/consumers
  - title: "RabbitMQ 4.0: consumer acknowledgements and publisher confirms"
    url: https://www.rabbitmq.com/docs/4.0/confirms
  - title: "RabbitMQ 4.0: management plugin"
    url: https://www.rabbitmq.com/docs/4.0/management
  - title: "RabbitMQ 4.0: management command line tool (rabbitmqadmin)"
    url: https://www.rabbitmq.com/docs/4.0/management-cli
  - title: "rabbitmqadmin v1 source, tag v4.0.5"
    url: https://raw.githubusercontent.com/rabbitmq/rabbitmq-server/v4.0.5/deps/rabbitmq_management/bin/rabbitmqadmin
  - title: "rabbitmqctl list_queues, tag v4.0.5"
    url: https://raw.githubusercontent.com/rabbitmq/rabbitmq-server/v4.0.5/deps/rabbitmq_cli/lib/rabbitmq/cli/ctl/commands/list_queues_command.ex
  - title: "AMQP 0-9-1 specification (complete reference)"
    url: https://www.rabbitmq.com/resources/specs/amqp0-9-1.pdf
  - title: "Kafka design: the consumer"
    url: https://kafka.apache.org/44/design/design/
resources:
  - title: "RabbitMQ 4.0.1 release notes"
    url: https://github.com/rabbitmq/rabbitmq-server/blob/main/release-notes/4.0.1.md
    kind: reference
    note: The 4.0 series in one page - AMQP 1.0 in the core, Khepri, the quorum-queue delivery limit and classic mirroring gone.
  - title: "RabbitMQ: AMQP 0-9-1 quick reference"
    url: https://www.rabbitmq.com/amqp-0-9-1-quickref
    kind: reference
    note: Every class and method of the protocol on one page, with RabbitMQ's extensions marked; the client in this module uses a dozen of them.
  - title: "amqplib"
    url: https://github.com/amqp-node/amqplib
    kind: tool
    note: The usual Node client for AMQP 0-9-1; its calls map one to one onto the methods the module's client sends.
---

## Two brokers, two ideas of a message

[[what-event-streaming-is]] set a log beside a queue in one table. This part of the course runs the alternatives for real, beside Kafka on the same node, and RabbitMQ comes first because it is the queue most teams know: open source (MPL 2.0), around since 2007, written in Erlang, and the system most "should we use Kafka?" conversations start from.

The short version of the difference, which the rest of the module fills in:

- **In RabbitMQ the broker routes and forgets.** A publisher sends a message to an **exchange**. The exchange copies it into every **queue** whose **binding** matches the message's **routing key**. The broker **pushes** messages from a queue to its consumers, and when a consumer **acknowledges** one, the broker deletes it. A queue is meant to be empty most of the time.
- **In Kafka the broker stores and the reader decides.** A producer appends a record to one **partition** of a **topic**, picked by its key. Consumers **pull** from the partition at an **offset** they keep themselves (through their group), and nothing is deleted when they have read it: **retention** removes old segments by time or size, whoever has read them.

## The add-on

This module's sandbox adds the `rabbitmq` add-on: RabbitMQ 4.0.5 with Erlang 27, from Ubuntu's package, running as the user `rabbitmq` beside the Kafka node. Ubuntu ships 4.0.5, not the newest 4.x, so this module says which features need a later version. Every lesson starts with an empty RabbitMQ, as it starts with an empty Kafka: the reset puts the broker's store back.

| | Kafka in this lab | RabbitMQ in this lab |
| --- | --- | --- |
| Client port | 9092 (Kafka protocol) | 5672 (AMQP 0-9-1 and AMQP 1.0) |
| Admin port | the same 9092 | 15672 (the management plugin's HTTP API and web UI) |
| Command-line tools | `kafka-*.sh`, as the learner | `rabbitmqctl`, `rabbitmq-diagnostics`, `rabbitmq-plugins` with `sudo`; `rabbitmqadmin` as the learner |
| Data | `/var/lib/kafka/data` | `/var/lib/rabbitmq` (owned by `rabbitmq`) |
| Memory | 256 MB heap | `vm_memory_high_watermark` set to 256 MiB |

RabbitMQ has three tools, and they reach the broker in different ways:

- **`rabbitmqctl`** (and its siblings `rabbitmq-diagnostics`, `rabbitmq-plugins`, `rabbitmq-queues`) talks to the Erlang node directly, with the node's shared secret, the Erlang cookie, which only root and `rabbitmq` can read. So the learner runs them with `sudo`. They work even when the management plugin is off, and their counts for a classic queue are live (quorum queues and streams report theirs every few seconds, as the fourth and fifth lessons show).
- **`rabbitmqadmin`** is a Python script served by the management plugin itself, at `/cli/rabbitmqadmin`, so its version matches the server. It calls the HTTP API on port 15672 as the user `guest` (password `guest`) and needs no `sudo`. This is the classic **v1** tool: RabbitMQ's docs say it "is no longer under active development" and point to a rewritten v2 with different syntax; v1 is what a 4.0 server serves.
- **The HTTP API** itself, `http://localhost:15672/api/...`, which `curl` can call. `guest` may log in only from localhost by default; the lab's config allows more, which a production broker should not.

Check the version both ways:

```console runnable
$ sudo rabbitmqctl version
4.0.5

$ rabbitmqadmin show overview
+------------------+--------------+-----------------------+----------------------+
| rabbitmq_version | cluster_name | queue_totals.messages | object_totals.queues |
+------------------+--------------+-----------------------+----------------------+
| 4.0.5            | rabbit@node1 |                       | 0                    |
+------------------+--------------+-----------------------+----------------------+
```

- **`rabbitmq_version 4.0.5`**: the server.
- **`cluster_name rabbit@node1`**: a RabbitMQ node is named `rabbit@<host>`, here the lab's host `node1`, and a lone node is a cluster of one named after itself. Kafka's equivalent is the cluster id `kafka-storage.sh` formatted the node with in [[installing-kafka]].
- **`queue_totals.messages` empty**: with no queues the API has no message total to report, and `rabbitmqadmin` prints a missing field as an empty cell, not as 0.
- **`object_totals.queues 0`**: no queues. The reset left the broker empty.

`rabbitmqadmin` lays out tables with a centred header row and left-aligned values. The plugins that are on:

```console runnable
$ sudo rabbitmq-plugins list --implicitly-enabled
Listing plugins with pattern ".*" ...
 Configured: E = explicitly enabled; e = implicitly enabled
 | Status: * = running on rabbit@node1
 |/
[E*] rabbitmq_management       4.0.5
[e*] rabbitmq_management_agent 4.0.5
[e*] rabbitmq_web_dispatch     4.0.5
```

`--implicitly-enabled` lists the enabled plugins and the ones they pulled in; `--enabled` alone would list only the first.

`E` is a plugin someone enabled, `e` one pulled in as a dependency, `*` running. Only the management plugin and its two helpers. Note one that is *not* there: `rabbitmq_stream`, the binary stream protocol. The last lesson shows that streams themselves work without it.

## The vocabulary

| RabbitMQ (AMQP 0-9-1) | What it is | Nearest Kafka idea |
| --- | --- | --- |
| **connection** | one TCP connection from a client, authenticated as a user | a client's connections to the brokers it talks to |
| **channel** | a lightweight session inside a connection; every operation happens on one, and delivery tags count per channel | none: a Kafka client multiplexes requests itself |
| **virtual host** (vhost) | a namespace of exchanges, queues and permissions; the default is `/` | none; a separate cluster, or topic prefixes and ACLs |
| **exchange** | where publishers send; it routes, stores nothing | none; the producer picks the topic, and its partitioner the partition |
| **binding** | a rule "exchange X sends to queue Q when the key matches K" | none; consumers subscribe to topics |
| **routing key** | a string on each message the exchange matches against bindings | the record key, which picks a partition, not a destination |
| **queue** | an ordered buffer of messages waiting for consumers | a partition, if a partition deleted what was read |
| **consumer** | a subscription on a queue to which the broker pushes deliveries | a consumer in a group, which pulls |
| **delivery tag** | a per-channel number for each delivery, used to acknowledge it | the offset, which is per partition and permanent |
| **ack / nack / reject** | the consumer's answer per message; ack deletes it | a committed offset, one number for everything before it ([[consumer-groups]]); per record only in share groups ([[share-groups]]) |
| **prefetch** (`basic.qos`) | the cap on unacknowledged deliveries a consumer holds | `max.poll.records` and the fetch sizes, though nothing is "held" |
| **durable queue, persistent message** | a queue that survives a restart, a message written to disk | every record is on disk; durability comes from replicas |

The model in one picture:

```text
RabbitMQ
  publisher ──▶ exchange ──binding "orders"──▶ queue orders ──push──▶ consumer
                         └─binding "audit"───▶ queue audit  ──push──▶ consumer
                 (routes, keeps nothing)        (keeps until ack)       (acks: message deleted)

Kafka
  producer ──key → partition──▶ topic orders, partition 0: [0][1][2][3][4] ...
                                                   ▲          ▲
                               group billing reads at 3       group audit reads at 1
                               (pull; each group keeps its own offset; records stay until retention)
```

## The same three orders, in both

### RabbitMQ: deleted when acknowledged

Declare a queue. Every queue is bound to the **default exchange**, a direct exchange whose name is the empty string, with the queue's own name as the routing key, so publishing to "the default exchange with routing key `orders`" puts a message straight into the queue `orders`:

```console runnable
$ rabbitmqadmin declare queue name=orders
queue declared

$ for o in order-1 order-2 order-3; do rabbitmqadmin publish routing_key=orders payload=$o; done
Message published
Message published
Message published
```

- **`declare queue name=orders`**: `rabbitmqadmin` takes `key=value` arguments. The others for a queue are `durable` (`true` by default), `auto_delete` (`false`), `arguments` (JSON) and `queue_type` (`classic`, `quorum` or `stream`; unset means the vhost's default, `classic`). `declare` is idempotent: declaring the same queue with the same settings again changes nothing, and with different settings it fails.
- **`publish routing_key=orders payload=...`**: `exchange` defaults to `amq.default`, the tool's name for the default exchange. `Message published` means the broker routed it to at least one queue; otherwise the tool says `Message published but NOT routed`.

Now look at the queue with `rabbitmqctl`, whose counts are live:

```console runnable
$ sudo rabbitmqctl -q list_queues name type durable messages_ready messages_unacknowledged consumers
name	type	durable	messages_ready	messages_unacknowledged	consumers
orders	classic	true	3	0	0
```

- **`-q`**: drops the banner lines (`Timeout: 60.0 seconds ...`, `Listing queues for vhost / ...`); `--no-table-headers` would drop the header row too, which scripts use.
- **`type classic`**: the default queue type. The fourth lesson of this module uses `quorum`, the fifth `stream`.
- **`messages_ready 3`**: waiting to be delivered. **`messages_unacknowledged 0`**: delivered and not yet acknowledged. A message is always in one of the two, until it is acknowledged and gone.

Take two of them. `rabbitmqadmin get` is a **pull**: the HTTP API fetches messages with AMQP's `basic.get` and answers on the consumer's behalf, as `ackmode` says:

```console runnable
$ rabbitmqadmin get queue=orders ackmode=ack_requeue_false count=2
+-------------+----------+---------------+---------+---------------+------------------+------------+-------------+
| routing_key | exchange | message_count | payload | payload_bytes | payload_encoding | properties | redelivered |
+-------------+----------+---------------+---------+---------------+------------------+------------+-------------+
| orders      |          | 2             | order-1 | 7             | string           |            | False       |
| orders      |          | 1             | order-2 | 7             | string           |            | False       |
+-------------+----------+---------------+---------+---------------+------------------+------------+-------------+

$ sudo rabbitmqctl -q list_queues name messages_ready messages_unacknowledged
name	messages_ready	messages_unacknowledged
orders	1	0
```

- **`ackmode`**: one of four. `ack_requeue_false` acknowledges, so the messages are deleted. `ack_requeue_true` puts them back (a peek that marks them redelivered); `reject_requeue_true` and `reject_requeue_false` answer with a reject, which matters for dead-lettering in the fourth lesson.
- **`exchange` empty**: the default exchange's name.
- **`message_count`**: how many messages were left in the queue after this one was taken: 2, then 1.
- **`properties` empty**: the publish set no message properties, no headers and no delivery mode.
- **`redelivered False`**: the first delivery of each.

`order-1` and `order-2` are gone. No second consumer can read them, and no setting brings them back: that is what "delete on acknowledge" means, and why RabbitMQ queues are built "to converge towards the empty state", as the streams guide puts it.

The management UI and `rabbitmqadmin list queues` show the same counts, a little later. The broker emits statistics "every 5 seconds (`5000` ms)" (`collect_statistics_interval`), so the HTTP API's numbers can be up to that old:

```console runnable
$ curl -s http://guest:guest@localhost:15672/api/queues/%2F/orders | python3 -m json.tool | grep -E '^    "(name|type|durable|state|messages|messages_ready|messages_unacknowledged)":'
    "durable": true,
    "messages": 0,
    "messages_ready": 0,
    "messages_unacknowledged": 0,
    "name": "orders",
    "state": "running",
    "type": "classic",
```

- **`/api/queues/%2F/orders`**: the queue `orders` in the vhost `/`, written `%2F` in a URL.
- **`python3 -m json.tool`**: pretty-prints the JSON, four spaces per level, so `^    "` keeps top-level keys. The keys come out in alphabetical order because the server sent them that way; `json.tool` does not reorder them.
- **`messages 0`, `messages_ready 0`**: stale. `rabbitmqctl` counted 1 ready a moment ago, and the next section consumes that message. The API shows the statistics the queue last emitted, which came before the three publishes; the same `curl` a few seconds later would show the 1.
- **`state running`**: the queue process is up.

### Kafka: kept for the next reader

The same three orders on a topic:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic orders --partitions 1
Created topic orders.

$ printf 'order-1\norder-2\norder-3\n' | kcat -b localhost:9092 -P -t orders

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --from-beginning --timeout-ms 5000 2>/dev/null
order-1
order-2
order-3

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic orders --from-beginning --timeout-ms 5000 2>/dev/null
order-1
order-2
order-3
```

Two readers, the same three records. Reading changed nothing on the broker; each console consumer kept its own position and threw it away. `2>/dev/null` hides the console consumer's log lines on stderr: the notice that the KIP-848 rebalance protocol is production-ready, which means the console consumer still uses the classic group protocol by default ([[rebalancing]]), and the `TimeoutException` it logs when `--timeout-ms` ends it, which is how the tool ends a bounded read, not a failure.

```console runnable
$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders --time earliest
orders:0:0

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders
orders:0:3
```

The partition runs from offset 0 to 3, read or not. Records leave only when `retention.ms` or `retention.bytes` ([[retention-and-tiered-storage]]) removes their segment.

## Push and pull

**RabbitMQ pushes.** A consumer sends `basic.consume` once, and from then on the broker sends `basic.deliver` frames as messages arrive. Without a limit it would send everything at once, so the consumer sets a **prefetch** with `basic.qos`: "the max number of unacknowledged deliveries that are permitted on a channel" (or, in RabbitMQ's reading of the flag, per consumer). The broker stops at that many unacknowledged messages and sends the next one when an ack comes back. `basic.get`, the pull `rabbitmqadmin` uses, is the exception: "Fetching messages one by one is highly discouraged as it is very inefficient compared to regular long-lived consumers", and prefetch "has no effect on messages fetched using the `basic.get`".

**Kafka pulls.** The consumer sends fetch requests, and the broker answers when it has `fetch.min.bytes` of data or `fetch.max.wait.ms` has passed, a long poll. The Kafka design page gives the reason: a pull-based consumer "can catch up when it can", and a broker never has to guess how fast a consumer is; the price is a consumer that asks even when nothing is there, which the long poll keeps cheap.

To push from RabbitMQ you need an AMQP client, and the lab has no AMQP library installed. So this module brings its own: about 300 lines of Python using only the standard library, which speaks just enough AMQP 0-9-1 to consume and publish. Build it:

```sh runnable
mkdir -p ~/lab/rabbitmq
cat > ~/lab/rabbitmq/amqp.py <<'EOF'
@include shared/amqp.py
EOF
```

Every lesson that uses it builds it again the same way, because each lesson starts with an empty `~/lab`. You do not need to read the Python, but it is short, and what it sends is exactly what any AMQP 0-9-1 client sends. A consumer's conversation with the broker:

| Step | Method the client sends | The broker answers | amqplib (Node) |
| --- | --- | --- | --- |
| open the TCP connection, send `AMQP 0 0 9 1` | | `connection.start` | `amqp.connect('amqp://localhost')` |
| log in as guest | `connection.start-ok` (PLAIN) | `connection.tune` | |
| agree on limits, no heartbeats | `connection.tune-ok`, `connection.open` (vhost `/`) | `connection.open-ok` | |
| open channel 1 | `channel.open` | `channel.open-ok` | `conn.createChannel()` |
| set the prefetch | `basic.qos` (prefetch-count, per consumer) | `basic.qos-ok` | `ch.prefetch(10)` |
| subscribe, manual acks | `basic.consume` (queue, arguments) | `basic.consume-ok`, then `basic.deliver` + header + body per message | `ch.consume('orders', fn, {noAck: false})` |
| answer a delivery | `basic.ack`, or `basic.reject` with requeue true or false | | `ch.ack(msg)`, `ch.reject(msg, true)` |
| leave | `connection.close` | `connection.close-ok` | `conn.close()` |

Its command line:

```text
python3 ~/lab/rabbitmq/amqp.py consume QUEUE [--prefetch N] [--max N] [--idle S] [--ack MODE]
                                             [--work S] [--offset SPEC] [--crash-after N] [--name NAME]
python3 ~/lab/rabbitmq/amqp.py publish EXCHANGE ROUTING_KEY BODY... [--confirm] [--mandatory] [--persistent]
```

`--prefetch` (default 10), `--max` (stop after N), `--idle` (stop after S seconds with no delivery, default 5: the `--timeout-ms` of this tool), `--ack` (`ack`, `requeue`, `reject` or `none`), `--work` (sleep S seconds before answering, to play a slow job). The other options come in later lessons. Consume the last order:

```console runnable
$ python3 ~/lab/rabbitmq/amqp.py consume orders --idle 3
delivery=1 redelivered=false body=order-3
1 delivered
```

- **`delivery=1`**: the delivery tag, numbered per channel from 1. It is not an offset: a new channel starts at 1 again, and it says nothing about the message's place in the queue.
- **`redelivered=false`**: the broker had never delivered it before.
- **`body=order-3`**: the message body.
- **`1 delivered`**: the summary, on stderr, after three idle seconds.

The client acknowledged it, and the queue is empty: `orders 0 0` in `rabbitmqctl` now.

## Where the message lives, and for how long

| | RabbitMQ classic queue | Kafka topic |
| --- | --- | --- |
| A message is stored in | each queue it was routed to (one copy per queue) | one partition, once |
| It is removed when | a consumer acknowledges it (or it expires, overflows, or is dead-lettered) | retention removes its segment, read or not |
| A second reader | needs its own queue, bound before the message was published | reads the same partition at its own offset, any time |
| Reading back in time | impossible once acknowledged | `--from-beginning`, `--offset`, `--reset-offsets` |
| Who tracks progress | the broker, per message: ready, unacknowledged, gone | the consumer group, one offset per partition |
| Delivery | push, capped by prefetch | pull, with a long poll |
| Survives a restart | a `durable` queue, and messages published `persistent` | every record; replicas give the durability |
| A full broker | memory and disk alarms block publishers | disk fills; retention and quotas are the levers |

[[consumer-groups]]' comparison table had RabbitMQ's row in prose. The next lessons do each row by hand on both brokers.

## Clean up

Every lesson ends by removing what it made. The reset would do it anyway, but in a real broker nothing does:

```console runnable
$ rabbitmqadmin delete queue name=orders
queue deleted

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic orders
```

`delete queue` drops the queue and any messages still in it, at once. `rabbitmqadmin purge queue name=...` would empty it and keep it.

```mistakes
- **Running rabbitmqctl without sudo.** It cannot read the Erlang cookie and fails to connect to the node; use sudo, or rabbitmqadmin for what the HTTP API can do.
- **Trusting the HTTP API's counts to the second.** Queue statistics are emitted every 5 seconds; rabbitmqctl list_queues is live for classic queues.
- **Using rabbitmqadmin get or basic.get as a consumer.** It is a pull, one message per round trip, and ignores prefetch; long-lived consumers use basic.consume.
- **Expecting a second RabbitMQ consumer to see messages another consumer acknowledged.** They are deleted; a second reader needs its own queue (next lesson) or a stream (last lesson).
- **Reading a delivery tag as an offset.** It counts deliveries on one channel and starts again on the next.
```

## Practice

```quiz
id: tm-where
question: A RabbitMQ consumer acknowledges a message from a classic queue. What happens to the message?
options:
  - It stays in the queue until retention removes it
  - It moves to the end of the queue for the next consumer
  - text: The broker deletes it; no other consumer of that queue can read it
    correct: true
  - It is kept until every consumer of the queue has acknowledged it
explain: Delete on acknowledge is the queue model. Kafka keeps records until retention, whoever has read them.
```

```quiz
id: tm-exchange
question: What does a RabbitMQ exchange store?
options:
  - Every message published to it, until it is routed
  - The last message per routing key
  - text: Nothing; it routes each message to the queues whose bindings match and keeps no copy
    correct: true
  - The offsets of each consumer
explain: Queues hold messages; exchanges only route. A message no binding matches is dropped, or returned to a publisher that asked.
```

```quiz
id: tm-default
question: You publish to the default exchange with routing key `invoices`. Where does the message go?
options:
  - text: To the queue named `invoices`, if it exists, because every queue is bound to the default exchange by its name
    correct: true
  - To every queue
  - To the topic `invoices`
  - Nowhere; the default exchange has no bindings
explain: The default exchange is a direct exchange named "" with an automatic binding per queue.
```

```quiz
id: tm-tools
question: Which of these needs sudo in this lab?
options:
  - "`rabbitmqadmin list queues`"
  - "`curl http://guest:guest@localhost:15672/api/queues`"
  - text: "`rabbitmqctl list_queues`"
    correct: true
  - "`kafka-topics.sh --list`"
explain: rabbitmqctl talks to the Erlang node with its cookie, readable only by root and rabbitmq. rabbitmqadmin and curl use the HTTP API as guest.
```

```quiz
id: tm-prefetch
question: What does a RabbitMQ consumer's prefetch of 10 mean?
options:
  - The consumer fetches 10 messages per poll
  - text: The broker pushes at most 10 unacknowledged messages to it; the 11th waits for an ack
    correct: true
  - Messages are acknowledged in groups of 10
  - Only 10 consumers may share the queue
explain: Prefetch caps unacknowledged deliveries. It has no effect on basic.get.
```

```quiz
id: tm-pull
question: Why does Kafka's consumer pull instead of being pushed to?
options:
  - Because Kafka cannot open connections to clients
  - text: So each consumer reads at its own pace and can catch up, with long polls keeping idle fetches cheap
    correct: true
  - Because pull gives lower latency than push in every case
  - Because records are deleted when pulled
explain: The design page argues a pull consumer "can catch up when it can"; fetch.min.bytes and fetch.max.wait.ms make the poll long.
```

```task
id: tm-both
title: The same receipts in both brokers
goal: |
  In RabbitMQ, declare a classic queue `receipts`, publish `r-1`, `r-2` and `r-3` to it through the default exchange, and take `r-1` off it for good, so that `r-2` and `r-3` are left ready.

  In Kafka, the topic `receipts` exists with one partition. Produce the same three records to it, and read all three with a console consumer in the group `auditors`, so that the group's committed offset is 3.
setup: |
  @include shared/rmq.sh
  stop_consumers
  drop_queues receipts
  drop_group auditors
  fresh_topic receipts 1
hints:
  - "`rabbitmqadmin declare queue name=receipts`, then `rabbitmqadmin publish routing_key=receipts payload=r-1`, and so on."
  - "`rabbitmqadmin get queue=receipts ackmode=ack_requeue_false` takes one message and acknowledges it."
  - "`kafka-console-consumer.sh ... --topic receipts --group auditors --from-beginning --max-messages 3 --timeout-ms 20000` commits when it exits."
checks:
  - name: receipts is a classic queue with 2 messages ready
    run: sudo rabbitmqctl -q list_queues --no-table-headers name type messages_ready messages_unacknowledged | awk '$1=="receipts" {print $2, $3, $4}'
    expect: classic 2 0
    within: 20
  - name: r-2 is at the head of the queue
    run: |
      curl -s -u guest:guest -H 'content-type: application/json' -d '{"count":1,"ackmode":"ack_requeue_true","encoding":"auto"}' http://localhost:15672/api/queues/%2F/receipts/get | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["payload"])'
    expect: r-2
  - name: auditors has read and committed all three records
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group auditors 2>/dev/null | awk '$2=="receipts" && $3==0 {print $4, $5}'
    expect: "3 3"
    within: 30
solution: |
  rabbitmqadmin declare queue name=receipts
  for r in r-1 r-2 r-3; do rabbitmqadmin publish routing_key=receipts payload=$r; done
  rabbitmqadmin get queue=receipts ackmode=ack_requeue_false
  printf 'r-1\nr-2\nr-3\n' | kcat -b localhost:9092 -P -t receipts
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic receipts --group auditors --from-beginning --max-messages 3 --timeout-ms 20000 2>/dev/null
```
