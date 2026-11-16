---
id: quorum-queues-and-dead-letters
title: Quorum queues, confirms and dead letters
summary: "A classic queue lives on one node. A quorum queue is replicated with Raft, always durable, confirms a publish only once a majority of its members have written it, counts every delivery, and since RabbitMQ 4.0 gives up on a message after 20 tries, dropping it or sending it to a dead-letter exchange. This lesson declares quorum queues, reads their Raft state, publishes with confirms and sees a burst overshoot a reject-publish length limit and the next publish nacked, watches the delivery limit dead-letter a poison message with its x-death history, sets up at-least-once dead-lettering, and puts each piece beside Kafka's ISR, acks=all, min.insync.replicas and share-group dead-letter queues."
minutes: 40
objectives:
  - Declare a quorum queue, read its leader and members, and its Raft state with rabbitmq-queues
  - Compare a Raft majority with Kafka's ISR and min.insync.replicas
  - Publish with confirms, and see when a queue with reject-publish nacks and why a burst can overshoot its limit
  - Cap deliveries with x-delivery-limit, dead-letter to an exchange, and read x-death and the x-first-death headers
  - Turn on at-least-once dead-lettering and say what it needs and costs
  - Do the same poison-message flow on Kafka with a share group's delivery limit and dead-letter queue
sources:
  - title: "RabbitMQ 4.0: quorum queues"
    url: https://www.rabbitmq.com/docs/4.0/quorum-queues
  - title: "RabbitMQ 4.0: dead letter exchanges"
    url: https://www.rabbitmq.com/docs/4.0/dlx
  - title: "RabbitMQ 4.0: consumer acknowledgements and publisher confirms"
    url: https://www.rabbitmq.com/docs/4.0/confirms
  - title: "RabbitMQ 4.0: queue length limit"
    url: https://www.rabbitmq.com/docs/4.0/maxlength
  - title: "RabbitMQ 4.0.1 release notes (default delivery limit, x-death)"
    url: https://github.com/rabbitmq/rabbitmq-server/blob/main/release-notes/4.0.1.md
  - title: "rabbitmq-queues quorum_status, tag v4.0.5"
    url: https://raw.githubusercontent.com/rabbitmq/rabbitmq-server/v4.0.5/deps/rabbitmq_cli/lib/rabbitmq/cli/queues/commands/quorum_status_command.ex
  - title: "Kafka design: replication and availability and durability guarantees"
    url: https://kafka.apache.org/44/design/design/
  - title: "Kafka group configs (share.delivery.count.limit, errors.deadletterqueue.*)"
    url: https://kafka.apache.org/44/configuration/group-configs/
resources:
  - title: "RabbitMQ blog: quorum queues and why disks matter"
    url: https://www.rabbitmq.com/blog/2020/04/21/quorum-queues-and-why-disks-matter
    kind: article
    note: The RabbitMQ team on the write-ahead log, fsync and why quorum queues want fast disks.
  - title: "Raft consensus algorithm"
    url: https://raft.github.io/
    kind: spec
    note: The algorithm behind quorum queues, streams, Khepri and Kafka's KRaft controllers.
---

## Why quorum queues

A classic queue lives on the node that created it. If that node's disk dies, so does the queue. RabbitMQ 3.x could mirror classic queues, and 4.0 removed that: the replicated queue is now the **quorum queue**, "a durable, replicated FIFO queue based on the Raft consensus algorithm". It is what the RabbitMQ docs recommend whenever data safety matters.

What changes against a classic queue, from the 4.0 feature matrix:

| | Classic | Quorum |
| --- | --- | --- |
| Replicated | no | yes, Raft; 3 members by default |
| Durable | either | always |
| Exclusive queues | yes | no |
| Message TTL, length limits | yes | yes; overflow `drop-head` or `reject-publish` only |
| Priorities | yes | two levels in 4.0 (normal and high, served 2:1); 32 levels from 4.3 |
| Poison message handling | no | yes: a delivery count, and a delivery limit (20 by default since 4.0) |
| Dead letter exchanges | yes, at most once | yes, at most once or at least once |
| Keeps messages in memory | depends | never; everything goes through a write-ahead log on disk |

The lab's RabbitMQ lowers the write-ahead log's limit (`raft.wal_max_size_bytes`, 512 MiB by default) to 32 MiB, since the docs ask for a node with "at least 3 times the effective WAL limit" in memory.

## A quorum queue and its Raft group

Build the client again, then declare a quorum queue. `queue_type=quorum` is `rabbitmqadmin`'s shorthand for the `x-queue-type` argument, which "must be provided by a client at declaration time":

```sh runnable
mkdir -p ~/lab/rabbitmq
cat > ~/lab/rabbitmq/amqp.py <<'EOF'
@include shared/amqp.py
EOF
```

```console runnable
$ rabbitmqadmin declare queue name=payments queue_type=quorum
queue declared

$ sudo rabbitmqctl -q list_queues name type durable leader members online
name	type	durable	leader	members	online
payments	quorum	true	rabbit@node1	[rabbit@node1]	[rabbit@node1]
```

- **`leader`**: the member that takes publishes and serves consumers, `rabbit@node1`, the lab's only node.
- **`members`**: every node with a copy. The default group size is 3 (`x-quorum-initial-group-size`, or `quorum_cluster_size` for the node), capped by the nodes there are, so on one node it is one member, the same as a Kafka topic with replication factor 1.
- **`online`**: the members that are up. A Raft group needs a majority of its members online to accept anything. Both columns are lists, printed in Erlang's brackets.

Raft's own view of it:

```console runnable
$ sudo rabbitmq-queues quorum_status payments --formatter=json | jq -c '.[]'
{"Node Name":"rabbit@node1","Raft State":"leader","Membership":"voter","Last Log Index":2,"Last Written":2,"Last Applied":2,"Commit Index":2,"Snapshot Index":-1,"Term":1,"Machine Version":5}
```

`quorum_status` prints a table by default, and it draws the table's frame with the terminal's line-drawing characters, switched on and off by escape codes, even when the output goes to a pipe or a file. **`--formatter=json`** prints the same fields as a JSON array with one object per member of the queue, and no `Status of ...` banner; **`jq -c '.[]'`** prints each member on one line. This queue has one member, the node itself.

- **`"Raft State":"leader"`**, **`"Membership":"voter"`**: this member leads and votes. A new member joins as a non-voter until it has caught up.
- **`Last Log Index`**, **`Last Written`**, **`Last Applied`**, **`Commit Index`**: positions in the queue's Raft log: the last entry appended, the last written to disk, the last the queue's state machine has applied, the last a majority has. All four are 2 here, the same on an idle single member. On a three-node cluster a lagging follower shows lower numbers, as a Kafka follower shows a lower log end offset.
- **`"Snapshot Index":-1`**: no snapshot of the log has been taken yet; a busy queue snapshots its state so it can drop old log entries.
- **`"Term":1`**: the Raft election term, which goes up with each new leader, like Kafka's leader epoch. This queue has had one election.
- **`"Machine Version":5`**: the version of the quorum-queue state machine code this node runs; it changes between RabbitMQ releases.

### Raft against the ISR

[[replication-and-isr]] and [[a-three-node-cluster]] covered Kafka's side. The two approaches, side by side:

| | RabbitMQ quorum queue (Raft) | Kafka partition (ISR) |
| --- | --- | --- |
| Acknowledged when | a majority of members have it on disk | every in-sync replica has it (in memory, page cache) |
| Copies to survive f failures | 2f + 1 (3 for one, 5 for two) | f + 1 in the ISR, with `min.insync.replicas` as the floor |
| fsync before the ack | yes | no, by default |
| A minority is down | carries on | carries on if the ISR is still at least `min.insync.replicas` |
| A majority is down | stops; "the queue is permanently unavailable" if they never return | the ISR can shrink to one; unclean election can trade data for availability |
| Unit of replication | each queue is its own Raft group | each partition has its own leader and followers |

The quorum guide is explicit about the fsync: "no publisher confirms are issued until at least a quorum of nodes have both written _and_ flushed the data to disk". Kafka replies once the ISR has the record and counts on several copies in several page caches.

## Publisher confirms

AMQP 0-9-1 publishing is fire-and-forget unless the publisher asks for **confirms**. A channel switches with `confirm.select`; from then on the broker answers each publish, numbered from 1 on that channel, with `basic.ack` once it has taken responsibility, or `basic.nack` if it could not. What "responsibility" means depends on the queue: for "persistent messages routed to durable queues, this means persisting to disk", and for a quorum queue, once "a quorum replicas have accepted and confirmed the message to the elected leader". In amqplib it is `conn.createConfirmChannel()` and a callback per `publish`.

```console runnable
$ python3 ~/lab/rabbitmq/amqp.py publish amq.default payments p-1 p-2 p-3 --confirm --persistent
ack 1 p-1
ack 2 p-2
ack 3 p-3
```

- **`--confirm`**: the client sends `confirm.select` first, then waits for an answer to every message.
- **`--persistent`**: delivery mode 2. A quorum queue writes every message to disk regardless; the flag matters for classic queues and for where a message is dead-lettered to.
- **`ack N`**: the broker's `basic.ack` for publish number N. It may ack several at once with `multiple`; the client prints one line per message.

When does a broker say **nack**? The confirms guide: "basic.nack will only be delivered if an internal error occurs in the Erlang process responsible for a queue", and the length-limit guide adds the useful case. A queue with `x-overflow` set to `reject-publish` refuses new messages when it is full, and "the publisher will be informed of the reject via a `basic.nack` message":

```console runnable
$ rabbitmqadmin declare queue name=capped queue_type=quorum arguments='{"x-max-length": 2, "x-overflow": "reject-publish"}'
queue declared

$ python3 ~/lab/rabbitmq/amqp.py publish amq.default capped c-1 c-2 c-3 c-4 --confirm
ack 1 c-1
ack 2 c-2
ack 3 c-3
ack 4 c-4

$ sudo rabbitmqctl -q list_queues name messages | grep capped
capped	0
```

No nack: the broker acked all four, twice the limit. A quorum queue does not refuse the exact publish that crosses its limit. The four were published back to back, and all of them were accepted before the queue went into its refusing state. The quorum guide warns about exactly this: its overflow handling "does not strictly enforce the limit and allows a quorum queue to overshoot its limit by at least one message". Once the queue is over its limit, a further publish gets `basic.nack`:

```console runnable
$ python3 ~/lab/rabbitmq/amqp.py publish amq.default capped c-5 --confirm
nack 1 c-5
```
`nack 1 c-5`: the queue, now over its limit, refused this one, and the broker said so with `basic.nack` for the publish with sequence number 1 on this channel.

The publisher knows a nacked message was not stored and can retry it later; without confirms, that refused message would be dropped silently. The default overflow, `drop-head`, never refuses: it would have accepted all four and dropped the two oldest.

`messages 0` is not the real length either; nothing has consumed the four. For a quorum queue, `rabbitmqctl list_queues` reads the counts the queue reports on a timer every few seconds, rather than asking the queue, and a queue declared a moment ago has not reported yet. Only a classic queue answers `list_queues` live.

Kafka's version of all this is the producer's `acks` and its callback ([[delivery-guarantees]]): with `acks=all` the broker replies once the ISR has the record, and `kafka-verifiable-producer.sh` prints each reply with its offset:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments --partitions 1 --config min.insync.replicas=1
Created topic payments.

$ kafka-verifiable-producer.sh --bootstrap-server localhost:9092 --topic payments --max-messages 3 --acks -1 | grep -o '"name":"producer_send_success".*'
"name":"producer_send_success","key":null,"value":"0","partition":0,"offset":0,"topic":"payments"}
"name":"producer_send_success","key":null,"value":"1","partition":0,"offset":1,"topic":"payments"}
"name":"producer_send_success","key":null,"value":"2","partition":0,"offset":2,"topic":"payments"}
```

`grep -o` keeps each JSON line from the `"name"` key on, so the lines start mid-object. `--acks -1` is `acks=all`.

A Kafka acknowledgement carries an offset, a permanent address; a RabbitMQ confirm carries only the publish's sequence number on the channel. And a Kafka topic has no "full": it has no length limit that refuses writes. Its refusals are errors such as `NOT_ENOUGH_REPLICAS` (the ISR below `min.insync.replicas`, which needs a cluster to see, [[delivery-guarantees]]), `RECORD_TOO_LARGE`, or a quota that slows the producer down ([[configuration-and-tuning]]).

## The delivery limit

The last lesson requeued a message and saw the redelivered flag. A quorum queue also **counts**: it keeps "the number of unsuccessful (re)delivery attempts and expose[s] it in the "x-delivery-count" header that is included with any redelivered message". When a message has been redelivered more times than the limit, "the message will be dropped (removed) or dead-lettered (if a DLX is configured)".

The default limit is new in 4.0. Before, a consumer that crashed on a message, again and again, looped for ever and grew the queue's Raft log until the disk filled. The 4.0 release notes: "Quorum queues now have a default redelivery limit set to `20`", to "protect nodes from consumers that run into infinite fail-requeue-fail-requeue loops". `-1` turns it off, which the team advises against. In 4.0 to 4.2 the limit counts every time the message was handed out; 4.3 changed it to count only failed deliveries.

Set it low, give the queue a **dead-letter exchange**, and send a message that always fails. The dead-letter exchange is an ordinary exchange; here a fanout into a classic queue `payments-dead`:

```console runnable
$ rabbitmqadmin declare exchange name=payments-dlx type=fanout
exchange declared

$ rabbitmqadmin declare queue name=payments-dead
queue declared

$ rabbitmqadmin declare binding source=payments-dlx destination=payments-dead
binding declared

$ rabbitmqadmin declare queue name=charges queue_type=quorum arguments='{"x-delivery-limit": 3, "x-dead-letter-exchange": "payments-dlx"}'
queue declared

$ python3 ~/lab/rabbitmq/amqp.py publish amq.default charges card-declined

$ python3 ~/lab/rabbitmq/amqp.py consume charges --prefetch 1 --ack requeue --idle 3
delivery=1 redelivered=false body=card-declined
delivery=2 redelivered=true x-delivery-count=1 body=card-declined
delivery=3 redelivered=true x-delivery-count=2 body=card-declined
delivery=4 redelivered=true x-delivery-count=3 body=card-declined
4 delivered
```

- **`x-delivery-limit 3`**: a queue argument; the policy key is `delivery-limit`. Policies are the better place for it in production, since they can change without redeclaring.
- **`x-dead-letter-exchange payments-dlx`**: where dead messages go; `x-dead-letter-routing-key` would replace their routing key, and without it "the message's own routing keys are used".
- **`--ack requeue`**: the consumer that always fails.
- **`x-delivery-count`**: absent on the first delivery, then 1, 2, 3: the number of earlier attempts that came back.
- **Four deliveries for a limit of 3**: the first, then three redeliveries. The fourth requeue took the count to 4, more than the limit, so the queue dead-lettered the message instead of handing it out again, and the consumer stopped after its three idle seconds.

It went to the dead-letter exchange, and from there to `payments-dead`. Read it with its headers: `-f pretty_json` prints the whole HTTP API reply, properties included:

```console runnable
$ rabbitmqadmin -f pretty_json get queue=payments-dead ackmode=ack_requeue_true
[
  {
    "exchange": "payments-dlx",
    "message_count": 0,
    "payload": "card-declined",
    "payload_bytes": 13,
    "payload_encoding": "string",
    "properties": {
      "headers": {
        "x-death": [
          {
            "count": 1,
            "exchange": "",
            "queue": "charges",
            "reason": "delivery_limit",
            "routing-keys": [
              "charges"
            ],
            "time": 1794785983
          }
        ],
        "x-first-death-exchange": "",
        "x-first-death-queue": "charges",
        "x-first-death-reason": "delivery_limit",
        "x-last-death-exchange": "",
        "x-last-death-queue": "charges",
        "x-last-death-reason": "delivery_limit"
      }
    },
    "redelivered": false,
    "routing_key": "charges"
  }
]
```

The broker wrote the message's history into its headers:

- **`x-death`**: one entry per (queue, reason): `queue` it died in, `reason` (`rejected`, `expired`, `maxlen` or `delivery_limit`), `count` of times for that pair, `time` of the first, in seconds since 1970, and the `exchange` and `routing-keys` it had been published with, here the default exchange `""` and `charges`. "The array is ordered by recency", so a message that bounces through several queues builds a trail. 4.x writes it but "will not interpret this `x-death` header anymore when clients (re-)publish a message", so an application cannot fake or reset it.
- **`x-first-death-*`**: set at the first dead-lettering and "never modified". **`x-last-death-*`**: updated at each one. After one dead-lettering the two sets agree.
- **No `x-delivery-count`**: the count stayed with `charges`; the reason `delivery_limit` is what the dead letter carries.
- **`redelivered false`**: `payments-dead` has never delivered this copy before.
- **`routing_key charges`**: the original key, kept because the DLX has no `x-dead-letter-routing-key`.

The other ways into a dead-letter exchange: a consumer's reject or nack with `requeue=false` (reason `rejected`), a message's TTL running out (`expired`), and a length limit with `drop-head` dropping it off the front (`maxlen`). "If an entire queue expires, its messages are **not** dead-lettered."

## At most once, or at least once

By default the move to the dead-letter exchange is **at most once**: dead-lettered messages "are re-published without publisher confirms", so if the target is unavailable the message is lost. Quorum queues can do better: "Quorum queues support at-least-once dead-lettering", where an internal consumer publishes to the targets with confirms and "the source quorum queue will retain the dead-lettered messages until they have been acknowledged". It needs three settings:

- `dead-letter-strategy` `at-least-once` (default `at-most-once`),
- `overflow` `reject-publish` (default `drop-head`): "`at-least-once` dead lettering does not work with the default `drop-head` overflow strategy", and falls back to at most once,
- a `dead-letter-exchange`, and the `stream_queue` feature flag, on by default on a new 4.0 node.

```console runnable
$ rabbitmqadmin declare queue name=refunds queue_type=quorum arguments='{"x-delivery-limit": 3, "x-dead-letter-exchange": "payments-dlx", "x-dead-letter-strategy": "at-least-once", "x-overflow": "reject-publish", "x-max-length": 10000}'
queue declared

$ curl -s http://guest:guest@localhost:15672/api/queues/%2F/refunds | python3 -c 'import json,sys; q=json.load(sys.stdin); print(q["type"]); print(json.dumps(q["arguments"], sort_keys=True))'
quorum
{"x-dead-letter-exchange": "payments-dlx", "x-dead-letter-strategy": "at-least-once", "x-delivery-limit": 3, "x-max-length": 10000, "x-overflow": "reject-publish", "x-queue-type": "quorum"}
```

The guide recommends the `x-max-length` too: with at-least-once, unconfirmed dead letters "contribute to the queue resource limits", so a queue whose dead-letter target is down fills with dead letters and then refuses publishes. The cost is memory and CPU on the leader, which keeps dead-lettered bodies in memory, and possible duplicates in the target if its confirm is lost and the internal consumer retries.

## The same poison message on Kafka

A Kafka consumer group does not count deliveries ([[consumer-patterns]]): the dead-letter topic is code you write. Since 4.4, a **share group** counts like a quorum queue and dead-letters like a DLX ([[share-groups]]): `share.delivery.count.limit` (5 by default, 2 to 10) is the delivery limit, and `errors.deadletterqueue.topic.name` the dead-letter exchange. Run the same failing charge:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic charges --partitions 1
Created topic charges.

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic dlq.charges --partitions 1 --config errors.deadletterqueue.group.enable=true
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic dlq.charges.

$ kafka-configs.sh --bootstrap-server localhost:9092 --entity-type groups --entity-name billing --alter --add-config share.auto.offset.reset=earliest,share.delivery.count.limit=3,errors.deadletterqueue.topic.name=dlq.charges
Completed updating config for group billing.

$ echo card-declined | kcat -b localhost:9092 -P -t charges

$ kafka-console-share-consumer.sh --bootstrap-server localhost:9092 --topic charges --group billing --release --formatter-property print.delivery=true --timeout-ms 10000 2>/dev/null
Delivery:1	card-declined
Delivery:2	card-declined
Delivery:3	card-declined

$ i=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic dlq.charges | cut -d: -f3)" = 1 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t dlq.charges -e -q -f 'value=%s\n  headers: %h\n'
%4|1794786013.281|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
value=
  headers: __dlq.errors.topic=charges,__dlq.errors.partition=0,__dlq.errors.offset=0,__dlq.errors.group=billing,__dlq.errors.delivery.count=3,__dlq.errors.message=Offset delivery count exceeded the threshold.
```

- **`--release`**: the console share consumer answers RELEASE, the share group's requeue.
- **`Delivery:N`**: the delivery count, from 1, where RabbitMQ's header starts at the second delivery.
- **Three deliveries for a limit of 3**, where the quorum queue's limit of 3 allowed four: Kafka's limit counts deliveries, RabbitMQ 4.0's counts the returns after the first.
- **`errors.deadletterqueue.group.enable=true`** on the DLQ topic, and the `dlq.` name prefix: Kafka's guard against pointing a group at an ordinary topic. The prefix's dot is why `kafka-topics.sh` printed its warning about periods and underscores in topic names.
- **The `until` loop**: waits until the broker has written the dead letter (the DLQ's end offset is 1), and gives up after 60 tries so a missing record cannot hang the lab.
- **The `%4|...|CONFWARN|` line**: not a record, but librdkafka's warning on standard error, which [[first-steps]] explained. kcat turns on `api.version.request` when its format prints headers (`%h`), and librdkafka warns that the property is deprecated; `2>/dev/null` would hide it.
- **`value=` empty**: by default the DLQ record holds only the metadata headers; `errors.deadletterqueue.copy.record.enable=true` copies the record itself. RabbitMQ always moves the message.

The `__dlq.errors.*` headers are Kafka's `x-death`, and the original record is still in `charges` at offset 0, for any other group to read.

## Side by side

| | RabbitMQ quorum queue | Kafka consumer group | Kafka share group (4.4) |
| --- | --- | --- | --- |
| Replication | Raft, majority | ISR, `min.insync.replicas` | the topic's ISR |
| Publisher told "safe" | publisher confirm, after a majority fsync | `acks=all` reply with an offset | the same |
| Publisher told "no" | `basic.nack` (`reject-publish` when full) | an error: `NOT_ENOUGH_REPLICAS`, `RECORD_TOO_LARGE`, ... | the same |
| Counts deliveries | yes, `x-delivery-count` | no | yes, delivery count |
| Default limit | 20 (since 4.0) | none | 5 |
| Where failures go | a dead-letter exchange, then any queue | a dead-letter topic you produce to | the group's `dlq.` topic |
| History on the dead letter | `x-death`, `x-first-death-*`, `x-last-death-*` | the headers you write | `__dlq.errors.*` |
| Guarantee of the move | at most once, or at least once with `reject-publish` | whatever your code does | written with `acks=all` by the broker |
| The original | gone from the source queue | still in the topic | still in the topic |

## Clean up

```console runnable
$ for q in payments capped charges payments-dead refunds; do rabbitmqadmin -q delete queue name=$q; done

$ rabbitmqadmin -q delete exchange name=payments-dlx

$ kafka-share-groups.sh --bootstrap-server localhost:9092 --delete --group billing
Deletion of requested share groups ('billing') was successful.

$ for t in payments charges dlq.charges; do kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic $t; done
```

```mistakes
- **Leaving a quorum queue without a dead-letter exchange.** At the delivery limit the message is dropped; the docs recommend a dead-letter configuration on every quorum queue.
- **Turning the delivery limit off with -1 to "fix" lost messages.** The fail-requeue loop it protects against grows the Raft log until the disk fills; add a DLX instead.
- **Publishing without confirms and trusting reject-publish.** A refused message is dropped silently unless the channel is in confirm mode.
- **Reading a quorum queue's x-max-length as exact.** A burst can overshoot it; the lab's limit of 2 accepted four.
- **Trusting rabbitmqctl's message count for a quorum queue to the second.** It is reported on a timer; a fresh queue shows 0 until its first report.
- **Expecting at-least-once dead-lettering with drop-head.** It falls back to at-most-once; set overflow to reject-publish.
- **Reading a confirm as "a consumer has it".** It means the broker has it; delivery to consumers is a separate step.
- **Running a three-member quorum queue to survive two node failures.** A majority must stay up; surviving two needs five members.
```

## Practice

```quiz
id: qq-majority
question: A quorum queue has 3 members, and 2 nodes fail. What happens?
options:
  - It keeps working on the last member
  - text: It stops accepting publishes and deliveries until a majority is back
    correct: true
  - It elects the last member leader by unclean election
  - It converts to a classic queue
explain: Raft needs a majority. A Kafka partition with an ISR of one could keep going if min.insync.replicas allowed it.
```

```quiz
id: qq-confirm
question: When does RabbitMQ send a publisher confirm for a message to a quorum queue?
options:
  - When the message reaches the exchange
  - When a consumer acknowledges it
  - text: When a majority of the queue's members have written and flushed it to disk
    correct: true
  - Immediately, unless the queue is full
explain: Quorum queues fsync before confirming; Kafka's acks=all waits for the ISR without fsync.
```

```quiz
id: qq-nack
question: A quorum queue has x-max-length 100 and x-overflow reject-publish, and is full. A publisher in confirm mode publishes one more. What does it get?
options:
  - basic.ack, and the oldest message is dropped
  - text: basic.nack; the message is not stored
    correct: true
  - basic.return
  - A connection error
explain: Once the queue is over its limit it nacks; a burst published while it fills can still overshoot, as capped did. drop-head, the default, would have accepted it and dropped the oldest instead.
```

```quiz
id: qq-limit
question: What is the default delivery limit of a RabbitMQ 4.0 quorum queue, and what happens at it?
options:
  - No limit; the message is redelivered for ever
  - text: 20; the message is dropped, or dead-lettered if the queue has a dead-letter exchange
    correct: true
  - 5; the message is returned to the publisher
  - 10; the queue is blocked
explain: The limit came with 4.0 to stop fail-requeue loops; -1 turns it off.
```

```quiz
id: qq-reasons
question: Which are reasons RabbitMQ writes in x-death?
options:
  - text: rejected
    correct: true
  - text: expired
    correct: true
  - text: delivery_limit
    correct: true
  - acked
explain: maxlen is the fourth. An acked message is simply deleted.
```

```quiz
id: qq-alo
question: Which settings does at-least-once dead-lettering on a quorum queue need?
options:
  - text: dead-letter-strategy at-least-once, overflow reject-publish, and a dead-letter exchange
    correct: true
  - publisher confirms on the consumer's channel
  - a stream as the dead-letter target
  - a classic queue as the source
explain: With drop-head it falls back to at most once.
```

```task
id: qq-poison
title: A poison payment to the dead letters
goal: |
  Build a poison-message path in RabbitMQ: a fanout exchange `checkout-dlx` bound to a classic queue `checkout-dead`, and a **quorum** queue `checkout` with a delivery limit of **2** and `checkout-dlx` as its dead-letter exchange. Publish one message `bad-card` to `checkout`, then consume it with `~/lab/rabbitmq/amqp.py` (already built), requeueing every delivery, until it is dead-lettered. It must end in `checkout-dead`, with `delivery_limit` as the reason.
setup: |
  @include shared/rmq.sh
  stop_consumers
  install_amqp
  drop_queues checkout checkout-dead
  drop_exchanges checkout-dlx
hints:
  - "`rabbitmqadmin declare queue name=checkout queue_type=quorum arguments='{\"x-delivery-limit\": 2, \"x-dead-letter-exchange\": \"checkout-dlx\"}'`"
  - "`python3 ~/lab/rabbitmq/amqp.py publish amq.default checkout bad-card`"
  - "`python3 ~/lab/rabbitmq/amqp.py consume checkout --prefetch 1 --ack requeue --idle 3` stops by itself once the message is gone."
checks:
  - name: checkout is a quorum queue with limit 2 and the DLX
    run: curl -s http://guest:guest@localhost:15672/api/queues/%2F/checkout | python3 -c 'import json,sys; q=json.load(sys.stdin); a=q["arguments"]; print(q["type"], a.get("x-delivery-limit"), a.get("x-dead-letter-exchange"))'
    expect: quorum 2 checkout-dlx
  - name: checkout-dlx is a fanout bound to checkout-dead
    run: rabbitmqadmin -q -f tsv list bindings source destination | awk -F'\t' '$1=="checkout-dlx" {print $2}'; rabbitmqadmin -q -f tsv list exchanges name type | awk -F'\t' '$1=="checkout-dlx" {print $2}'
    expect: |
      checkout-dead
      fanout
  - name: checkout is empty
    run: sudo rabbitmqctl -q list_queues --no-table-headers name messages | awk '$1=="checkout" {print $2}'
    expect: "0"
    within: 20
  - name: bad-card is in checkout-dead, dead-lettered by the delivery limit
    run: |
      curl -s -u guest:guest -H 'content-type: application/json' -d '{"count":1,"ackmode":"ack_requeue_true","encoding":"auto"}' http://localhost:15672/api/queues/%2F/checkout-dead/get | python3 -c 'import json,sys; m=json.load(sys.stdin)[0]; print(m["payload"], m["properties"]["headers"]["x-death"][0]["reason"], m["properties"]["headers"]["x-death"][0]["queue"])'
    expect: bad-card delivery_limit checkout
    within: 20
solution: |
  rabbitmqadmin declare exchange name=checkout-dlx type=fanout
  rabbitmqadmin declare queue name=checkout-dead
  rabbitmqadmin declare binding source=checkout-dlx destination=checkout-dead
  rabbitmqadmin declare queue name=checkout queue_type=quorum arguments='{"x-delivery-limit": 2, "x-dead-letter-exchange": "checkout-dlx"}'
  python3 ~/lab/rabbitmq/amqp.py publish amq.default checkout bad-card
  python3 ~/lab/rabbitmq/amqp.py consume checkout --prefetch 1 --ack requeue --idle 3
```
