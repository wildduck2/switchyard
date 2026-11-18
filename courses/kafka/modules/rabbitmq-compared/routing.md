---
id: routing
title: Exchanges and routing
summary: "In RabbitMQ the broker decides where a message goes: the publisher names an exchange and a routing key, and the exchange's type and bindings pick the queues, by exact key, by a dotted pattern with wildcards, by copying to every queue, or by header values. In Kafka the producer decides: it names the topic, its key picks the partition, and readers choose topics, by name or by pattern. This lesson builds all four exchange types with rabbitmqadmin, sees unroutable messages dropped, returned and caught by an alternate exchange, and does each job again in Kafka."
minutes: 40
objectives:
  - Route with direct, topic, fanout and headers exchanges built with rabbitmqadmin, and read their bindings
  - "Match routing keys against topic bindings with * and #, and headers with x-match all and any"
  - See an unroutable message dropped, returned to a mandatory publisher, and caught by an alternate exchange
  - Do the same jobs in Kafka with a topic per kind, key-to-partition, several consumer groups and a topic pattern
  - Say where routing logic lives in each system and what that costs
sources:
  - title: "RabbitMQ 4.0: exchanges"
    url: https://www.rabbitmq.com/docs/4.0/exchanges
  - title: "RabbitMQ: AMQP 0-9-1 model explained (exchange types, headers exchange)"
    url: https://www.rabbitmq.com/tutorials/amqp-concepts
  - title: "RabbitMQ 4.0: alternate exchanges"
    url: https://www.rabbitmq.com/docs/4.0/ae
  - title: "RabbitMQ 4.0: publishers (unroutable messages, mandatory)"
    url: https://www.rabbitmq.com/docs/4.0/publishers
  - title: "RabbitMQ tutorial: topics"
    url: https://www.rabbitmq.com/tutorials/tutorial-five-python
  - title: "rabbitmqadmin v1 source, tag v4.0.5"
    url: https://raw.githubusercontent.com/rabbitmq/rabbitmq-server/v4.0.5/deps/rabbitmq_management/bin/rabbitmqadmin
  - title: "Kafka design: the producer (load balancing, semantic partitioning)"
    url: https://kafka.apache.org/44/design/design/
  - title: "Kafka consumer configs"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
resources:
  - title: "RabbitMQ consistent hash exchange"
    url: https://github.com/rabbitmq/rabbitmq-server/tree/main/deps/rabbitmq_consistent_hash_exchange
    kind: reference
    note: The plugin that routes by a hash of the routing key, RabbitMQ's nearest thing to Kafka's key-to-partition.
  - title: "Enterprise Integration Patterns: Content-Based Router"
    url: https://www.enterpriseintegrationpatterns.com/patterns/messaging/ContentBasedRouter.html
    kind: book
    note: The pattern a headers or topic exchange implements in the broker, and a Kafka consumer or Streams app implements in code.
---

## Who decides where a message goes

A RabbitMQ publisher does not name a queue. It names an **exchange** and gives the message a **routing key**; the exchange compares the key, or the headers, with its **bindings** and puts a copy in every queue that matches. Where messages go is a property of the broker's configuration, which can change without touching the publisher.

A Kafka producer names a **topic**. Its key, through the partitioner, picks a **partition** in that topic ([[topics-partitions-and-offsets]]); it never picks a reader. Readers decide what they read by subscribing to topics. There is no routing step on the broker at all.

The four exchange types every RabbitMQ broker has:

| Type | Routes a message to the queues whose binding | Routing key used |
| --- | --- | --- |
| **direct** | key equals the message's routing key | yes, exact match |
| **topic** | pattern matches the routing key, word by word; `*` is one word, `#` zero or more | yes, as dot-separated words |
| **fanout** | exists: every bound queue gets a copy | ignored |
| **headers** | header values match the message's headers, all or any of them | ignored |

Every vhost comes with one of each, named `amq.*`, plus the default exchange:

```console runnable
$ rabbitmqadmin list exchanges
+--------------------+---------+
|        name        |  type   |
+--------------------+---------+
|                    | direct  |
| amq.direct         | direct  |
| amq.fanout         | fanout  |
| amq.headers        | headers |
| amq.match          | headers |
| amq.rabbitmq.trace | topic   |
| amq.topic          | topic   |
+--------------------+---------+
```

The empty name is the default exchange from the last lesson. `amq.match` is a second headers exchange the AMQP spec asks for; `amq.rabbitmq.trace` is the firehose tracer's, internal. A real application declares its own exchanges rather than sharing these.

## Direct: an exact key

Two teams care about orders: billing about paid ones, shipping about paid and packed ones. Declare a direct exchange `orders`, a queue per team, and one binding per key the team wants:

```console runnable
$ rabbitmqadmin declare exchange name=orders type=direct
exchange declared

$ rabbitmqadmin declare queue name=billing
queue declared

$ rabbitmqadmin declare queue name=shipping
queue declared

$ rabbitmqadmin declare binding source=orders destination=billing routing_key=paid
binding declared

$ rabbitmqadmin declare binding source=orders destination=shipping routing_key=paid
binding declared

$ rabbitmqadmin declare binding source=orders destination=shipping routing_key=packed
binding declared
```

- **`declare exchange name=... type=...`**: `type` is required. Optional: `durable` (`true`), `auto_delete` (`false`: "Auto-deleted exchanges are deleted when their last binding is removed"), `internal` (`false`; an internal exchange takes messages only from other exchanges) and `arguments`.
- **`declare binding source=... destination=... routing_key=...`**: `destination_type` is `queue` by default; `exchange` binds an exchange to another exchange, a RabbitMQ extension to AMQP where "Messages are routed once across the combined bindings".

Publish three orders with three keys:

```console runnable
$ rabbitmqadmin publish exchange=orders routing_key=paid payload=o-1
Message published

$ rabbitmqadmin publish exchange=orders routing_key=packed payload=o-2
Message published

$ rabbitmqadmin publish exchange=orders routing_key=refunded payload=o-3
Message published but NOT routed

$ sudo rabbitmqctl -q list_queues name messages_ready
name	messages_ready
shipping	2
billing	1
```

`o-1` was copied into both queues: one publish, two stored messages, each acknowledged and deleted on its own. `o-2` went to shipping only. `o-3` matched no binding and is **gone**. The AMQP model page: an unroutable message is "dropped or returned to the publisher", depending on what the publisher asked for. `rabbitmqadmin` saw the HTTP API's `"routed": false` and said so; an ordinary client hears nothing at all. `rabbitmqctl` lists queues in no fixed order (here `shipping` before `billing`), so scripts match rows by name, as the checks in this module do.

The bindings, including the ones every queue has to the default exchange (source empty):

```console runnable
$ rabbitmqadmin list bindings
+--------+-------------+-------------+
| source | destination | routing_key |
+--------+-------------+-------------+
|        | billing     | billing     |
|        | shipping    | shipping    |
| orders | billing     | paid        |
| orders | shipping    | packed      |
| orders | shipping    | paid        |
+--------+-------------+-------------+
```

### Returned instead of dropped

A publisher that must know sets the **mandatory** flag: "If the message is published as mandatory, the `basic.return` is sent to the client" when no queue takes it. `rabbitmqadmin` cannot set it; the module's client can. Build it (each lesson starts with an empty `~/lab`), and publish `o-4` as refunded again:

```sh runnable
mkdir -p ~/lab/rabbitmq
cat > ~/lab/rabbitmq/amqp.py <<'EOF'
@include shared/amqp.py
EOF
```

```console runnable
$ python3 ~/lab/rabbitmq/amqp.py publish orders refunded o-4 --mandatory
returned 312 NO_ROUTE o-4
```

- **`publish orders refunded o-4`**: exchange, routing key, body.
- **`--mandatory`**: set the flag on `basic.publish`.
- **`returned 312 NO_ROUTE o-4`**: the broker sent `basic.return` with reply code 312 and the message itself back. The client could log it, retry or raise an alarm.

### Caught by an alternate exchange

Or the broker can keep unroutable messages for you. An **alternate exchange** is an exchange argument: when the exchange "was unable to route a message because there were no suitable bindings", it hands it to the alternate, which routes it as usual. Recreate `orders` with one, a fanout into a `lost-and-found` queue:

```console runnable
$ rabbitmqadmin declare exchange name=unrouted type=fanout
exchange declared

$ rabbitmqadmin declare queue name=lost-and-found
queue declared

$ rabbitmqadmin declare binding source=unrouted destination=lost-and-found
binding declared

$ rabbitmqadmin declare exchange name=orders type=direct arguments='{"alternate-exchange": "unrouted"}'
*** inequivalent arg 'alternate-exchange' for exchange 'orders' in vhost '/': received the value 'unrouted' of type 'longstr' but current is none
```

Declaring an existing exchange with different arguments fails, as for queues. `rabbitmqadmin` prints the broker's reason after `***`: the exchange `orders` exists with no `alternate-exchange` (`current is none`), and the declare asked for the string (`longstr`) `unrouted`. An AMQP client gets the same text as a `406 PRECONDITION_FAILED` channel error, and loses the channel. The broker never changes an exchange's type or arguments in place. Delete it (which drops its bindings) and declare it again:

```console runnable
$ rabbitmqadmin delete exchange name=orders
exchange deleted

$ rabbitmqadmin declare exchange name=orders type=direct arguments='{"alternate-exchange": "unrouted"}'
exchange declared

$ rabbitmqadmin publish exchange=orders routing_key=refunded payload=o-5
Message published

$ rabbitmqadmin get queue=lost-and-found ackmode=ack_requeue_false
+-------------+----------+---------------+---------+---------------+------------------+------------+-------------+
| routing_key | exchange | message_count | payload | payload_bytes | payload_encoding | properties | redelivered |
+-------------+----------+---------------+---------+---------------+------------------+------------+-------------+
| refunded    | orders   | 0             | o-5     | 3             | string           |            | False       |
+-------------+----------+---------------+---------+---------------+------------------+------------+-------------+
```

The message kept its exchange and routing key, so whoever empties `lost-and-found` can see where it was headed. A fanout as the alternate exchange is the usual choice: it takes everything. The docs recommend setting it by policy (`alternate-exchange` key) rather than by argument, so it can be changed later without deleting the exchange.

## Topic: patterns over dotted keys

A **topic** exchange treats the routing key as words separated by dots and binding keys as patterns: "`*` for exactly one segment and `#` for zero or more (including multiple) segments". So `regions.na.cities.*` does not match `regions.na.cities`, and a binding of `#` alone is a fanout.

```console runnable
$ rabbitmqadmin declare exchange name=events type=topic
exchange declared

$ for q in eu-orders all-orders audit; do rabbitmqadmin declare queue name=$q; done
queue declared
queue declared
queue declared

$ rabbitmqadmin declare binding source=events destination=eu-orders routing_key='orders.*.eu'
binding declared

$ rabbitmqadmin declare binding source=events destination=all-orders routing_key='orders.#'
binding declared

$ rabbitmqadmin declare binding source=events destination=audit routing_key='#'
binding declared

$ for k in orders.created.eu orders.created.us orders.refund.issued.eu payments.failed.us; do rabbitmqadmin publish exchange=events routing_key=$k payload=$k; done
Message published
Message published
Message published
Message published

$ sudo rabbitmqctl -q list_queues name messages_ready | grep -E 'orders|audit'
all-orders	3
audit	4
eu-orders	1
```

Quote the patterns, or the shell expands `*` and treats `#` as a comment. The results, key by key:

| Routing key | `orders.*.eu` | `orders.#` | `#` |
| --- | --- | --- | --- |
| `orders.created.eu` | yes | yes | yes |
| `orders.created.us` | no: `us` is not `eu` | yes | yes |
| `orders.refund.issued.eu` | no: `*` is one word, and this has two between | yes | yes |
| `payments.failed.us` | no | no | yes |

This is RabbitMQ's best-known feature: one stream of events, and each consumer team binds the slice it wants, at runtime, without asking the publisher.

## Fanout: a copy for everyone

A **fanout** exchange copies every message to every bound queue and ignores the key:

```console runnable
$ rabbitmqadmin declare exchange name=prices type=fanout
exchange declared

$ for q in cache-a cache-b; do rabbitmqadmin declare queue name=$q && rabbitmqadmin declare binding source=prices destination=$q; done
queue declared
binding declared
queue declared
binding declared

$ rabbitmqadmin publish exchange=prices routing_key=ignored payload='apple=3'
Message published

$ sudo rabbitmqctl -q list_queues name messages_ready | grep cache
cache-b	1
cache-a	1
```

Two queues, two copies on the broker. With a hundred subscribers, a hundred copies, each kept until its own consumer acks it. A subscriber that binds its queue after the publish gets nothing of what came before. Both points are why RabbitMQ added streams, the last lesson.

## Headers: match on header values

A **headers** exchange ignores the routing key and compares the message's headers with the binding's arguments. The binding's `x-match` says how: `all` means "all the values must match", `any` that one is enough; `all-with-x` and `any-with-x` also compare headers whose names start with `x-`, which the plain forms skip.

```console runnable
$ rabbitmqadmin declare exchange name=jobs type=headers
exchange declared

$ for q in gpu-eu any-eu; do rabbitmqadmin declare queue name=$q; done
queue declared
queue declared

$ rabbitmqadmin declare binding source=jobs destination=gpu-eu arguments='{"x-match": "all", "gpu": "yes", "region": "eu"}'
binding declared

$ rabbitmqadmin declare binding source=jobs destination=any-eu arguments='{"x-match": "any", "region": "eu", "urgent": "yes"}'
binding declared

$ rabbitmqadmin publish exchange=jobs routing_key= payload=train properties='{"headers": {"gpu": "yes", "region": "eu"}}'
Message published

$ rabbitmqadmin publish exchange=jobs routing_key= payload=page properties='{"headers": {"urgent": "yes"}}'
Message published

$ rabbitmqadmin publish exchange=jobs routing_key= payload=render properties='{"headers": {"gpu": "yes", "region": "us"}}'
Message published but NOT routed

$ sudo rabbitmqctl -q list_queues name messages_ready | grep eu
any-eu	2
eu-orders	1
gpu-eu	1
```

- **`routing_key=`**: required by `rabbitmqadmin`, empty here, and ignored by the exchange.
- **`eu-orders 1`**: the topic section's queue, which `grep eu` matches too; it is not part of this exchange.
- **`properties='{"headers": {...}}'`**: AMQP message properties as JSON; `headers` is a table of name-value pairs. Others are `delivery_mode` (2 for persistent), `content_type`, `message_id`, `priority`, `expiration` and more.
- `train` has both headers: both queues. `page` has `urgent=yes`: `any-eu` only. `render` has `gpu=yes` but `region=us`: neither binding matches, and the message is dropped.

Headers exchanges are the least used of the four: a topic key does most of the same work faster, and the matching is equality only.

## The same jobs in Kafka

Kafka has no exchanges, and it does all four jobs another way.

**Direct, as a topic per kind.** The producer writes paid orders to `orders-paid` and packed ones to `orders-packed`; billing reads one topic, shipping two. The choice moved from the broker's bindings into the producer's code:

```console runnable
$ for t in orders-paid orders-packed; do kafka-topics.sh --bootstrap-server localhost:9092 --create --topic $t --partitions 1; done
Created topic orders-paid.
Created topic orders-packed.

$ echo o-1 | kcat -b localhost:9092 -P -t orders-paid

$ echo o-2 | kcat -b localhost:9092 -P -t orders-packed

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --include 'orders-(paid|packed)' --from-beginning --timeout-ms 5000 2>/dev/null | sort
o-1
o-2
```

- **`--include 'regex'`**: subscribe to every topic whose name matches a Java regular expression, now and later. A topic created after the consumer starts is picked up at the next metadata refresh (`metadata.max.age.ms`, 5 minutes by default).
- A record to `orders-refunded` has no "unroutable" outcome: the broker creates the topic on first write (`auto.create.topics.enable` is on by default, [[topic-design]] turns it off) and keeps it, read or not. A typo becomes a new topic, not a lost message.

The names use dashes on purpose. Kafka allows `.` and `_` in topic names but warns when you use them, because the two collide in metric names, so a RabbitMQ-style dotted key does not map onto Kafka names one for one.

**Topic patterns, as topic names and a regex.** The closest thing to `orders.*.eu` is a set of topics named by the same scheme and a consumer with a pattern. It works, but each name is a topic with its partitions, files and leaders, so it fits a handful of kinds, not one topic per customer.

```console runnable
$ for t in orders-created-eu orders-created-us payments-failed-us; do kafka-topics.sh --bootstrap-server localhost:9092 --create --topic $t --partitions 1 >/dev/null && echo $t | kcat -b localhost:9092 -P -t $t; done

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --include 'orders-[a-z]+-eu' --from-beginning --timeout-ms 5000 2>/dev/null
orders-created-eu
```

The usual Kafka design is the other way round: **one topic** `events`, every record keyed and carrying its type in a header or field, and consumers that read it all and skip what they do not need ([[topic-design]] covers the trade-off). Filtering moved from the broker into every consumer, and a consumer that wants 1% of the events still fetches 100%.

**Fanout, as consumer groups.** One copy on the broker, read by as many groups as there are subscribers, including ones that start next week and read from the beginning:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic prices --partitions 1
Created topic prices.

$ echo 'apple=3' | kcat -b localhost:9092 -P -t prices

$ for g in cache-a cache-b; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic prices --group $g --from-beginning --max-messages 1 --timeout-ms 10000 2>/dev/null; done
apple=3
apple=3
```

Where RabbitMQ stores a copy per subscriber, Kafka stores one and keeps one offset per group.

**Key to partition, not to destination.** A routing key picks queues; a Kafka key picks a partition, so that all records of one key stay in order ([[topics-partitions-and-offsets]]):

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic carts --partitions 3
Created topic carts.

$ printf 'alice:add-tea\nbob:add-milk\nalice:checkout\nbob:checkout\n' | kcat -b localhost:9092 -P -t carts -K:

$ kcat -b localhost:9092 -C -t carts -e -q -f 'partition=%p key=%k value=%s\n' | sort
partition=2 key=alice value=add-tea
partition=2 key=alice value=checkout
partition=2 key=bob value=add-milk
partition=2 key=bob value=checkout
```

- **`-K:`**: kcat splits each input line at the first `:` into key and value.
- **`-f 'partition=%p key=%k value=%s\n'`**: print partition, key and value; `sort` groups them by partition.

Each key sticks to one partition, here the same one: `alice` and `bob` both hash to partition 2, and partitions 0 and 1 got nothing. A key picks a partition; it does not reserve one, and with a few keys over a few partitions, sharing is common. kcat uses librdkafka's partitioner, which hashes differently from the Java client's, so the same key can land elsewhere from a Java producer: [[producer-basics]] covers it. RabbitMQ's nearest thing is the **consistent hash exchange** plugin, which spreads messages over bound queues by a hash of the routing key; it is not enabled in this lab, and it gives no ordering across a rebind. RabbitMQ's partitioned streams, super streams, are in the last lesson.

**Headers, in the consumer.** Kafka records have headers too ([[producer-basics]]), but no broker reads them. Matching on them is consumer code, or a Kafka Streams `filter` and `split` ([[kafka-streams-basics]]) writing to new topics: a router you deploy and run.

## Where the routing lives

| Job | RabbitMQ | Kafka |
| --- | --- | --- |
| Send kind A to team X | binding with key A | producer writes to topic A; team X reads it |
| Subscribe to a slice by pattern | topic binding `orders.*.eu`, changed at runtime | `--include` / `subscribe(Pattern)` over topic names, or read all and filter |
| Everyone gets a copy | fanout exchange, a copy per queue | consumer groups on one topic, one copy |
| A late subscriber gets the past | no: a new queue starts empty | yes: a new group can start at the earliest offset |
| Route by header | headers exchange | consumer code or a Streams app |
| Unroutable message | dropped, returned (`mandatory`) or sent to an alternate exchange | not a thing: the topic is created, or the write fails if auto-creation is off |
| Keep per-key order across consumers | no built-in; one queue per key, or the consistent hash exchange | the key picks the partition |
| Change who gets what | declare or delete a binding | change consumers' subscriptions, or the producer's code |

RabbitMQ's routing is flexible and cheap to change, and it keeps the publisher ignorant of its readers. Kafka's lack of routing is deliberate: the broker does one simple thing, append and serve by offset, and that is what lets it keep everything and serve every reader from one copy.

## Clean up

```console runnable
$ for q in billing shipping lost-and-found eu-orders all-orders audit cache-a cache-b gpu-eu any-eu; do rabbitmqadmin -q delete queue name=$q; done

$ for x in orders unrouted events prices jobs; do rabbitmqadmin -q delete exchange name=$x; done

$ rabbitmqadmin list queues
No items

$ for t in orders-paid orders-packed orders-created-eu orders-created-us payments-failed-us prices carts; do kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic $t; done
```

`-q` silences `queue deleted` and `exchange deleted`. `list queues` on a broker with no queues prints `No items` instead of an empty table. Deleting an exchange removes its bindings; deleting a queue removes its bindings and its messages.

```mistakes
- **Expecting an error for an unroutable message.** It is dropped silently unless the publisher sets mandatory or the exchange has an alternate exchange.
- **Leaving * and # unquoted in the shell.** The shell expands * and treats # as the start of a comment.
- **Reading `orders.*` as "orders and anything after".** * is exactly one word; use `orders.#` for any number.
- **Redeclaring an exchange or queue with new arguments.** It fails with `inequivalent arg` (PRECONDITION_FAILED to an AMQP client); delete and recreate, or use a policy.
- **Mapping each RabbitMQ routing key to a Kafka topic.** Topics are heavy; use a few topics with keys and a type field, and filter in the consumer.
- **Expecting a new RabbitMQ queue to receive messages published before its binding existed.** A queue starts empty; only a Kafka topic or a RabbitMQ stream keeps the past.
```

## Practice

```quiz
id: rt-star
question: Which routing keys match the topic binding `logs.*.error`?
options:
  - text: "`logs.web.error`"
    correct: true
  - "`logs.error`"
  - "`logs.web.db.error`"
  - text: "`logs.db.error`"
    correct: true
explain: "* is exactly one word. `logs.#.error` would match all three that start with logs and end with error."
```

```quiz
id: rt-hash
question: A topic exchange has one queue bound with `#`. What does it behave like?
options:
  - A direct exchange
  - text: 'A fanout exchange; # matches every key, including the empty one'
    correct: true
  - A headers exchange
  - Nothing reaches the queue
explain: "# matches zero or more words, so every routing key."
```

```quiz
id: rt-unroutable
question: A message published to a direct exchange matches no binding, the publisher did not set mandatory and the exchange has no alternate exchange. What happens?
options:
  - The publisher gets an error
  - The message waits on the exchange for a binding
  - text: It is dropped, and the publisher is not told
    correct: true
  - It goes to the default exchange
explain: With mandatory the broker sends basic.return; with an alternate exchange it is routed there.
```

```quiz
id: rt-headers
question: "A headers binding has `x-match: any`, `region: eu`, `urgent: yes`. Which message is routed to its queue?"
options:
  - text: "One with only `urgent: yes`"
    correct: true
  - "One with `region: us`"
  - One with no headers but routing key `eu`
  - "One with `gpu: yes`"
explain: any needs one matching pair; the routing key is ignored.
```

```quiz
id: rt-fanout-kafka
question: Ten services need every price update, and two of them start next month and need the history. How does Kafka do this?
options:
  - Ten topics, one per service
  - text: One topic and ten consumer groups; the late ones start at the earliest offset
    correct: true
  - A fanout exchange in front of the topic
  - One consumer group with ten members
explain: One stored copy, one offset per group. A RabbitMQ fanout keeps a copy per queue and gives a new queue nothing from before.
```

```quiz
id: rt-key
question: What does a Kafka record key decide that a RabbitMQ routing key does not?
options:
  - Which consumers receive the record
  - text: The partition, and so the order the record is read in relative to others with the same key
    correct: true
  - Whether the record is persisted
  - Which topic the record goes to
explain: A routing key picks queues; a Kafka key picks a partition within the topic the producer named.
```

```task
id: rt-alerts
title: Alerts by severity, in both brokers
goal: |
  In RabbitMQ, declare a **topic** exchange `alerts`, a queue `pager` bound to it with `*.critical`, and a queue `archive` bound with `#`. Publish three alerts to `alerts` with the routing keys `db.critical`, `web.warning` and `web.cache.critical` (any body).

  In Kafka, the topic `alerts` holds three records. Read it with two consumer groups, `pager` and `archive`, so that each group has read and committed all three: the fan-out, done the Kafka way.
setup: |
  @include shared/rmq.sh
  stop_consumers
  drop_queues pager archive
  drop_exchanges alerts
  drop_group pager
  drop_group archive
  fresh_topic alerts 1
  printf 'db down\ndisk 80%%\ncache cold\n' | kcat -b localhost:9092 -P -t alerts
hints:
  - "`rabbitmqadmin declare exchange name=alerts type=topic`, two `declare queue`, two `declare binding source=alerts destination=... routing_key='...'`. Quote the patterns."
  - "`web.cache.critical` has three words, so `*.critical` does not match it; `#` does."
  - "For Kafka: `kafka-console-consumer.sh ... --topic alerts --group pager --from-beginning --max-messages 3 --timeout-ms 20000`, then the same with `--group archive`."
checks:
  - name: alerts is a topic exchange
    run: rabbitmqadmin -q -f tsv list exchanges name type | awk -F'\t' '$1=="alerts" {print $2}'
    expect: topic
  - name: pager and archive are bound as asked
    run: rabbitmqadmin -q -f tsv list bindings source destination routing_key | awk -F'\t' '$1=="alerts" {print $2, $3}' | sort
    expect: |
      archive #
      pager *.critical
  - name: pager holds 1 alert and archive 3
    run: sudo rabbitmqctl -q list_queues --no-table-headers name messages_ready | awk '$1=="pager" || $1=="archive" {print $1, $2}' | sort
    expect: |
      archive 3
      pager 1
    within: 20
  - name: both Kafka groups have read all three records
    run: for g in pager archive; do kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group $g 2>/dev/null | awk -v g=$g '$2=="alerts" && $3==0 {print g, $4}'; done
    expect: |
      pager 3
      archive 3
    within: 30
solution: |
  rabbitmqadmin declare exchange name=alerts type=topic
  rabbitmqadmin declare queue name=pager
  rabbitmqadmin declare queue name=archive
  rabbitmqadmin declare binding source=alerts destination=pager routing_key='*.critical'
  rabbitmqadmin declare binding source=alerts destination=archive routing_key='#'
  for k in db.critical web.warning web.cache.critical; do rabbitmqadmin publish exchange=alerts routing_key=$k payload=$k; done
  for g in pager archive; do kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic alerts --group $g --from-beginning --max-messages 3 --timeout-ms 20000 2>/dev/null; done
```
