---
id: streams-and-replay
title: RabbitMQ streams and replay
summary: "Since 3.9, RabbitMQ has a queue type that does not delete on acknowledge: a stream, an append-only log on disk that any number of consumers read from any point, by offset or by time, with retention by age and size. It is RabbitMQ's answer to Kafka, inside RabbitMQ. This lesson declares a stream over plain AMQP 0-9-1, without the stream plugin, reads it from first, last, next, an offset and a time, watches retention drop whole segments, explains what the stream plugin and super streams add, does the same replays on a Kafka topic, and ends with when you would pick RabbitMQ over Kafka, and the reverse."
minutes: 45
objectives:
  - Declare a RabbitMQ stream with x-queue-type stream, and say what works without the stream plugin
  - Consume a stream from first, last, next, an offset and a timestamp with x-stream-offset, and keep your own position
  - See that streams refuse basic.get and treat a requeue as a plain ack, and why consumers must set a prefetch and ack
  - Bound a stream with x-max-age and x-max-length-bytes, and see retention remove whole segments
  - Explain super streams, single active consumer, offset tracking and deduplication, and which need the stream plugin
  - Do the same replays on Kafka, and choose between RabbitMQ and Kafka for a job
sources:
  - title: "RabbitMQ 4.0: streams and super streams"
    url: https://www.rabbitmq.com/docs/4.0/streams
  - title: "RabbitMQ 4.0: stream core and stream plugin comparison"
    url: https://www.rabbitmq.com/docs/4.0/stream-core-plugin-comparison
  - title: "RabbitMQ 4.0: stream plugin"
    url: https://www.rabbitmq.com/docs/4.0/stream
  - title: "RabbitMQ 4.0: quorum queues (feature matrix)"
    url: https://www.rabbitmq.com/docs/4.0/quorum-queues
  - title: "Kafka: basic operations (consumer offsets)"
    url: https://kafka.apache.org/44/operations/basic-kafka-operations/
  - title: "Kafka design: the consumer (offset tracking)"
    url: https://kafka.apache.org/44/design/design/
resources:
  - title: "RabbitMQ blog: RabbitMQ 3.11 feature preview, super streams"
    url: https://www.rabbitmq.com/blog/2022/07/13/rabbitmq-3-11-feature-preview-super-streams
    kind: article
    note: The RabbitMQ team's walk-through of partitioned streams, with diagrams of the exchange and partition streams (a vendor source).
  - title: "RabbitMQ blog: stream filtering"
    url: https://www.rabbitmq.com/blog/2023/10/16/stream-filtering
    kind: article
    note: Bloom-filter based server-side filtering on streams, which Kafka does not have (a vendor source).
  - title: "RabbitMQ stream Java client: offset tracking and deduplication"
    url: https://rabbitmq.github.io/rabbitmq-stream-java-client/stable/htmlsingle/
    kind: reference
    note: How a stream-protocol client stores offsets on the broker and deduplicates by producer name and publishing id.
---

## A log inside RabbitMQ

The last three lessons kept running into the same wall: a RabbitMQ queue deletes what it delivers, so a second reader, a late reader or a reader who made a mistake cannot go back. RabbitMQ 3.9 added **streams** for that. The streams guide lists the four cases they were built for, which existing queues "either can not provide or provide with downsides": **large fan-outs** (one stream instead of a queue per subscriber), **replay** ("time-travelling": "consumers to attach at any point in the log"), **throughput**, and **large backlogs** (queues "are optimised [towards the empty state] and can perform worse when there are millions of messages").

A stream is "an immutable append-only disk log", replicated with Raft like a quorum queue, and read non-destructively. That is a Kafka partition, so this lesson is mostly about where the two agree and where they still differ.

There are two ways in, and the lab has one of them:

| | Stream core (built in) | Stream plugin (`rabbitmq_stream`) |
| --- | --- | --- |
| Activation | always there | must be enabled; it is **not** in this lab |
| Protocol, port | AMQP 0-9-1 and AMQP 1.0, 5672 | the RabbitMQ Stream binary protocol, 5552 |
| Offset tracking | "Use external store" | built-in, stored in the stream itself, or external |
| Publishing deduplication | not supported | by producer name and publishing id |
| Super streams | not supported | supported |
| Single active consumer | not supported | supported |
| Throughput | "Hundreds of thousands per second" | "Millions messages per second" |

The comparison page above is the 4.0 one. "An AMQP 0.9.1 client library that can specify optional queue and consumer arguments will be able to use streams as regular AMQP 0.9.1 queues", so this module's client can.

## Declare and publish

"To declare a stream, set the `x-queue-type` queue argument to `stream`." It cannot be set by a policy, "because policy definition or applicable policy can be changed dynamically but queue type cannot".

```sh runnable
mkdir -p ~/lab/rabbitmq
cat > ~/lab/rabbitmq/amqp.py <<'EOF'
@include shared/amqp.py
EOF
```

```console runnable
$ rabbitmqadmin declare queue name=events queue_type=stream arguments='{"x-max-age": "7D"}'
queue declared

$ python3 ~/lab/rabbitmq/amqp.py publish amq.default events e-0 e-1 e-2 e-3 e-4 --confirm
ack 1 e-0
ack 2 e-1
ack 3 e-2
ack 4 e-3
ack 5 e-4

$ sudo rabbitmqctl -q list_queues name type durable messages leader members
name	type	durable	messages	leader	members
events	stream	true	0	rabbit@node1	[rabbit@node1]
```

- **`queue_type=stream`**: the `x-queue-type` argument. A stream is a queue to AMQP: it "can be bound to any exchange after its creation, just as any other RabbitMQ queue", and the default exchange routes to it by name.
- **`x-max-age 7D`**: retention by age; units `Y`, `M`, `D`, `h`, `m`, `s`. Unset, a stream keeps everything until the disk is full.
- **`--confirm`**: a stream confirms once "the data has been replicated to a quorum of stream replicas". Unlike a quorum queue it does not fsync first: streams "do not explicitly flush (fsync) the data", the same choice Kafka makes, and the guide points to quorum queues "If more data safety is required".
- **`messages 0`**, after five confirmed publishes: like the quorum queue `capped` in the last lesson, a stream reports its counts to `rabbitmqctl` on a timer every few seconds, and this one has not reported since it was declared. Once it has, `messages` is how many messages the log holds, read or not; reading never lowers it.
- **`leader`**, **`members`**: one member on the lab's one node, `rabbit@node1`, as for the quorum queue.

Try reading it the way the first lesson read a queue:

```console runnable
$ rabbitmqadmin get queue=events ackmode=ack_requeue_true
Traceback (most recent call last):
  File "/usr/local/bin/rabbitmqadmin", line 1190, in <module>
    main()
    ~~~~^^
  File "/usr/local/bin/rabbitmqadmin", line 527, in main
    method()
    ~~~~~~^^
  File "/usr/local/bin/rabbitmqadmin", line 694, in invoke_get
    result = self.post(uri, json.dumps(upload))
  File "/usr/local/bin/rabbitmqadmin", line 562, in post
    return self.http("POST", "%s/api%s" % (self.options.path_prefix, path), body)
           ~~~~~~~~~^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  File "/usr/local/bin/rabbitmqadmin", line 644, in http
    raise Exception("Received response %d %s for path %s\n%s"
                    % (resp.status, resp.reason, path, resp.read()))
Exception: Received response 500 Internal Server Error for path /api/queues/%2F/events/get
b''
```

The traceback is `rabbitmqadmin`'s own, not the broker's. The HTTP API's get runs `basic.get` on the broker, the stream refused it, and the API answered `500 Internal Server Error` with an empty body (`b''`); `rabbitmqadmin` v1 raises a Python exception for any error status, so the one useful line is the last but one. The `~~~^^` marks under some lines are Python's way of pointing at the failing call.

Streams do not support `basic.get`: a stream has no "next message" to hand out, only positions. They are read with `basic.consume` and two rules from the guide: "Consumption requires QoS prefetch to be set", and consumers use manual acknowledgements, where "The acks works as a credit mechanism to advance the current offset-limit of the consumer". An ack on a stream deletes nothing; it lets the broker send more.

## Reading from a position

The consumer says where to start with the `x-stream-offset` argument of `basic.consume`. The module's client passes `--offset` straight through. From the start:

```console runnable
$ python3 ~/lab/rabbitmq/amqp.py consume events --offset first --idle 2
delivery=1 redelivered=false offset=0 body=e-0
delivery=2 redelivered=false offset=1 body=e-1
delivery=3 redelivered=false offset=2 body=e-2
delivery=4 redelivered=false offset=3 body=e-3
delivery=5 redelivered=false offset=4 body=e-4
5 delivered

$ python3 ~/lab/rabbitmq/amqp.py consume events --offset first --idle 2 2>/dev/null | wc -l
5
```

- **`--offset first`**: "start from the first available message in the log".
- **`offset=N`**: each delivery carries its offset in the `x-stream-offset` header. Offsets start at 0 and only grow, like Kafka's.
- The second read got all five again: acknowledging changed nothing.

The other starting points:

```console runnable
$ python3 ~/lab/rabbitmq/amqp.py consume events --offset 3 --idle 2
delivery=1 redelivered=false offset=3 body=e-3
delivery=2 redelivered=false offset=4 body=e-4
2 delivered

$ python3 ~/lab/rabbitmq/amqp.py consume events --offset 99 --idle 2
0 delivered

$ python3 ~/lab/rabbitmq/amqp.py consume events --offset last --idle 2
delivery=1 redelivered=false offset=1 body=e-1
delivery=2 redelivered=false offset=2 body=e-2
delivery=3 redelivered=false offset=3 body=e-3
delivery=4 redelivered=false offset=4 body=e-4
4 delivered
```

- **A number**: "an exact offset to attach to the log at. If this offset does not exist it will clamp to either the start or end of the log". 99 is past the end, so the consumer waits at the end and gets nothing new.
- **`last`**: "this starts reading from the last written 'chunk' of messages". A **chunk** is "the storage and transportation unit used in streams ... a batch of messages made of several to a few thousands of messages, depending on the ingress". The five messages were published back to back on one connection and stored as one chunk, so `last` means "from offset 0". It is not Kafka's "the last record".

`next`, the default when no offset is given, means "the next offset written after the consumer starts". Run a consumer in the background, publish once it is subscribed, and only the new message comes:

```console runnable
$ rm -f ~/lab/rabbitmq/ready; python3 ~/lab/rabbitmq/amqp.py consume events --offset next --idle 5 --ready ~/lab/rabbitmq/ready > ~/lab/rabbitmq/next.txt 2>/dev/null &

$ i=0; until [ -f ~/lab/rabbitmq/ready ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 0.5; done

$ python3 ~/lab/rabbitmq/amqp.py publish amq.default events e-5

$ wait; cat ~/lab/rabbitmq/next.txt
delivery=1 redelivered=false offset=5 body=e-5
```
One delivery, `e-5` at offset 5: the consumer subscribed at the end of the stream, so only what came after reached it.

- **`--ready FILE`**: the lab client creates FILE as soon as the broker answers its `basic.consume` with `basic.consume-ok`, the moment the subscription exists. The loop waits for that file, and gives up after 30 tries. Waiting on `rabbitmqctl list_queues ... consumers` instead would wait on a count that, for a stream, is refreshed every few seconds.
- **`--idle 5`**: after `e-5` arrives, the consumer waits 5 more seconds for anything else, then prints its count to stderr, here thrown away, and exits; `wait` returns then.

And by time. "a timestamp value specifying the point in the stream to attach at, based on message arrival time", which over AMQP 0-9-1 is seconds since 1970. Note the time, publish two more, and read from it:

```console runnable
$ t=$(date +%s); python3 ~/lab/rabbitmq/amqp.py publish amq.default events e-6 e-7

$ python3 ~/lab/rabbitmq/amqp.py consume events --offset ts:$t --idle 2
delivery=1 redelivered=false offset=6 body=e-6
delivery=2 redelivered=false offset=7 body=e-7
2 delivered
```

- **`ts:$t`**: the client sends an AMQP timestamp (type `T`) rather than a number, so the broker reads it as a time, not an offset.
- **Only `e-6` and `e-7`**: `e-5` was published several seconds before `$t` was taken, in a chunk of its own, so it is not in the result. The guide's caution still holds for a closer call: "Since streams are segmented into chunks that share a single timestamp, consumers attach at a chunk boundary and can receive messages published shortly before the specified timestamp". With one-second precision, a message published in the same second as `$t`, in the same chunk, would come back too.
- An **interval** such as `--offset 10m` means "ten minutes ago", in `x-max-age` units.

## What a stream will not do

The feature matrix lists what streams give up "due to their non-destructive read semantics": no TTL and no length limits (retention instead), no priorities, no dead-letter exchanges, no poison-message handling, no exclusive or non-durable streams, no global QoS. And no requeue, because a log has no "back of the queue". Asking for one is not an error, though:

```console runnable
$ python3 ~/lab/rabbitmq/amqp.py consume events --offset first --ack requeue --max 1
delivery=1 redelivered=false offset=0 body=e-0
1 delivered
```

The client answered `basic.reject` with `requeue=true`, and the stream took it like an ack: no error, and nothing put back. On a stream every answer only gives the consumer credit for more, the "credit mechanism" quoted above, so `requeue` has nothing to act on. `e-0` stays at offset 0, and the stream does not grow: the read in the next section still ends at offset 7. A failed message on a stream is the application's problem, as it is for a Kafka consumer group: skip it, retry it in place, or copy it somewhere.

### Keeping your place

Over AMQP the broker keeps no position for you: offset tracking is "Use external store". The consumer stores the last offset it processed, anywhere it likes, and comes back with `--offset` one past it:

```console runnable
$ python3 ~/lab/rabbitmq/amqp.py consume events --offset first --max 3 2>/dev/null | tail -n 1 | sed 's/.*offset=\([0-9]*\).*/\1/' > ~/lab/rabbitmq/position

$ cat ~/lab/rabbitmq/position
2

$ python3 ~/lab/rabbitmq/amqp.py consume events --offset $(( $(cat ~/lab/rabbitmq/position) + 1 )) --idle 2 2>/dev/null
delivery=1 redelivered=false offset=3 body=e-3
delivery=2 redelivered=false offset=4 body=e-4
delivery=3 redelivered=false offset=5 body=e-5
delivery=4 redelivered=false offset=6 body=e-6
delivery=5 redelivered=false offset=7 body=e-7
```

This is a Kafka consumer group's job done by hand. The stream plugin's clients can store the offset on the broker, "persisted in the stream itself as non-message data", so "the stream will grow on disk by some small amount per offset persistence request", much like a Kafka group's commits in `__consumer_offsets`. Storing it with the results, in the same database transaction, is the exactly-once trick of [[consumer-patterns]], and works with both.

## Retention, a segment at a time

"A stream is divided up into fixed size segment files on disk", 500,000,000 bytes by default (`x-stream-max-segment-size-bytes`), and "retention is evaluated on per segment basis": whole segments go, and "The stream will always leave at least one segment in place as long as the segment contains at least one message". Exactly Kafka's rule ([[the-log-on-disk]]). Make a stream with tiny segments and a 2 KB limit, and overfill it:

```console runnable
$ rabbitmqadmin declare queue name=metrics queue_type=stream arguments='{"x-max-length-bytes": 2000, "x-stream-max-segment-size-bytes": 500}'
queue declared

$ for i in $(seq 1 10); do python3 ~/lab/rabbitmq/amqp.py publish amq.default metrics $(seq -f "cpu-$i-%02g=0.42" 1 10) --confirm >/dev/null; done

$ python3 ~/lab/rabbitmq/amqp.py consume metrics --offset first --max 1 2>/dev/null
delivery=1 redelivered=false offset=102 body=cpu-10-01=0.42
```

- **`x-max-length-bytes 2000`**: keep at most about 2,000 bytes, counted over whole segments.
- **`x-stream-max-segment-size-bytes 500`**: roll a new segment file after about 500 bytes; a chunk is never split, so segments can be bigger.
- **The loop**: ten publishes of ten messages each, so at least ten chunks.
- **`offset=98`**: the first offset still in the stream, holding `cpu-9-07`. The older segments were deleted whole, and their offsets are never reused. The exact number depends on how the messages fell into chunks and segments, so it varies from run to run.

Note the numbers: 100 messages went in, yet `cpu-9-07` sits at offset 98 and the files below go up to 109. Stream offsets are positions in the log, not a message count: with segments this small they ran ahead of the messages, while `events`, in one segment of the default size, numbered its eight messages 0 to 7 without a gap. As with a Kafka topic's transaction markers, never compute a message count from offsets.

Retention can also come from a policy, which "takes precedence over queue arguments" and can be changed later; the segment size only applies if it is set when the stream is declared. The files, which belong to `rabbitmq`:

```console runnable
$ sudo sh -c 'ls /var/lib/rabbitmq/mnesia/*/stream/'
__events_1794784728742246841  __metrics_1794784750022623642

$ sudo sh -c 'ls /var/lib/rabbitmq/mnesia/*/stream/__metrics_*/'
00000000000000000184.index    00000000000000000185.segment
00000000000000000184.segment  00000000000000000186.index
00000000000000000185.index    00000000000000000186.segment
```

One directory per stream, named from the vhost (`/`, written `_`), the stream's name and the time it was declared, in nanoseconds, so a stream deleted and declared again gets a new directory. Per segment there is a `.segment` file of chunks and an `.index` file, each named by the first offset it holds: the same layout as Kafka's `.log` and `.index` files named by base offset. Three segments are left in `metrics`, the oldest starting at 98, the offset the consumer read first.

## Super streams

A single stream is one log on one leader, like a Kafka topic with one partition. To scale out, RabbitMQ 3.11 added **super streams**: "a logical stream made of individual, regular streams". Its shape is ordinary AMQP: a direct exchange, one stream per partition (`invoices-0`, `invoices-1`, `invoices-2`), and bindings from the exchange to each partition. The stream-protocol client hashes each message's routing key to pick a partition, and consumers use **single active consumer**, where "only one of these instances will be active at a time", per partition, "to preserve message order within a partition".

That is a Kafka topic with partitions and a consumer group, built from RabbitMQ parts:

| Kafka | RabbitMQ super stream |
| --- | --- |
| topic | super stream (a direct exchange) |
| partition | partition stream, `invoices-0` ... |
| the partitioner hashes the key | the stream client hashes the routing key (or routes by key) |
| consumer group, one member per partition | single active consumer per partition, with the same name |
| `kafka-topics.sh --create --partitions 3` | `rabbitmq-streams add_super_stream invoices --partitions 3` |

All of it needs the stream plugin and a stream client, so the lab explains it rather than runs it. The guide's advice: "Consider using super streams only if you are sure you reached the limits of individual streams." Two more stream-plugin features have no Kafka equivalent or a different one: **deduplication** by producer name and a strictly increasing publishing id ("not activated by default" in the clients), close to Kafka's idempotent producer, and **filtering** by a Bloom filter on an `x-stream-filter-value` header, which saves bandwidth on the broker where a Kafka consumer must fetch everything and drop what it does not want.

## The same replays on Kafka

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic events --partitions 1 --config retention.ms=604800000
Created topic events.

$ printf 'e-0\ne-1\ne-2\ne-3\ne-4\n' | kcat -b localhost:9092 -P -t events

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --from-beginning --timeout-ms 5000 2>/dev/null | wc -l
5

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --partition 0 --offset 3 --timeout-ms 5000 2>/dev/null
e-3
e-4

$ kcat -b localhost:9092 -C -t events -o -1 -e -q
e-4
```

- **`retention.ms=604800000`**: seven days, the `7D` of the stream.
- **`--from-beginning`**: `first`.
- **`--partition 0 --offset 3`**: an exact offset, which needs a partition; a RabbitMQ stream is one partition.
- **`kcat -o -1`**: one record back from the end: the last **record**, where RabbitMQ's `last` is the last chunk.

By time, Kafka looks up the offset in each partition's time index ([[the-log-on-disk]]), in milliseconds:

```console runnable
$ t=$(date +%s%3N); printf 'e-5\ne-6\n' | kcat -b localhost:9092 -P -t events

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic events --time $t
events:0:5

$ kcat -b localhost:9092 -C -t events -o s@$t -e -q
%4|1794784772.628|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
e-5
e-6
```

- **`date +%s%3N`**: milliseconds since 1970; Kafka record timestamps are in milliseconds, RabbitMQ's stream timestamps in seconds.
- **`--time $t`**: the earliest offset in each partition whose timestamp is at or after `$t`, here 5: exactly `e-5`, with nothing from before, since the lookup is per record and in milliseconds.
- **`kcat -o s@$t`**: start each partition at that time.
- **The `%4|...|CONFWARN|` line**: not a record, but a librdkafka configuration warning on standard error, which [[first-steps]] explained. It is about how this kcat build sets up its client for this read, changes nothing in what is read, and `2>/dev/null` would hide it.

And the place-keeping that RabbitMQ leaves to the application is the group coordinator's job here: commit, then later move the group's offset back to replay ([[consumer-groups]]):

```console runnable
$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group replayer --from-beginning --max-messages 7 --timeout-ms 10000 2>/dev/null | tail -n 1
e-6

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group replayer --topic events --reset-offsets --to-offset 3 --execute

GROUP           TOPIC           PARTITION  NEW-OFFSET
replayer        events          0          3

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic events --group replayer --max-messages 4 --timeout-ms 10000 2>/dev/null
e-3
e-4
e-5
e-6
```

- **`--max-messages 7 | tail -n 1`**: the group read `e-0` to `e-6` and committed offset 7; `tail` shows the last of them.
- **`--reset-offsets --to-offset 3 --execute`**: the tool prints a blank line, then the group's new offset per partition. Without `--execute` it would only print the plan.
- **The second read** starts at the committed 3, with no `--from-beginning`, and gets `e-3` to `e-6` again.

## Where they converge, and where they do not

| | RabbitMQ stream | Kafka topic |
| --- | --- | --- |
| Storage | append-only log, segment files with an index | the same |
| Read | non-destructive, from any offset or time | the same |
| Retention | `max-age`, `max-length-bytes`, per segment | `retention.ms`, `retention.bytes`, per segment |
| Compaction | no | yes ([[compaction-and-tables]]) |
| fsync before the ack | no; replicated to a quorum | no; replicated to the ISR |
| Replication | Raft per stream | ISR per partition |
| Partitions | one per stream; super streams for more (plugin) | many per topic |
| Consumer positions | kept by the application over AMQP; on the broker with the plugin | committed per group on the broker |
| Consumer groups | single active consumer per partition (plugin) | consumer groups, share groups |
| Time lookups | seconds, at chunk boundaries | milliseconds, per record, with a time index |
| `last` | the last chunk | `-o -1` is the last record |
| Server-side filtering | Bloom filter (plugin and AMQP) | none |
| Routing in front | any exchange can feed a stream | none |
| Transactions, exactly-once | no | yes, Kafka to Kafka ([[transactions-and-exactly-once]]) |
| Processing and integration | none built in | Kafka Streams, Connect, a large ecosystem |

The storage converged: a RabbitMQ stream is a Kafka partition in all but name. What did not converge is everything around it. Kafka is a log platform first, with partitioned topics, group-managed offsets, transactions, compaction and an ecosystem built on them. RabbitMQ is a router first, and a stream is one more place an exchange can send to, so a single broker can hold a work queue, a fan-out and a replayable log of the same events.

## Clean up

```console runnable
$ for q in events metrics; do rabbitmqadmin -q delete queue name=$q; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group replayer
Deletion of requested consumer groups ('replayer') was successful.

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic events
```

Deleting a stream deletes its directory and segments at once.

## When you would pick RabbitMQ over Kafka, and the reverse

The five lessons ran the same jobs on both. What each did better, from what you saw and from each project's own docs:

| Job | RabbitMQ 4.x | Kafka 4.x |
| --- | --- | --- |
| Route by key, pattern or header, changed at runtime | exchanges and bindings, the core of the product | the producer chooses the topic; filtering is consumer code |
| A work queue of independent jobs | competing consumers, prefetch, per-message ack, requeue, reject | share groups (4.2+) do it; consumer groups cap workers at the partition count |
| Poison messages | delivery limit 20 by default, dead-letter exchanges, `x-death` | share-group DLQs (4.4); retry and dead-letter topics you build |
| Replay, late subscribers, rebuilding state | streams, one partition each over AMQP; more with the plugin | topics, every reader at its own offset, the core of the product |
| Many partitions, high sustained throughput | super streams (plugin), "millions" per second claimed by its docs for the stream protocol | partitions per topic, scaled by adding brokers |
| Latest value per key | no compaction | compacted topics |
| Exactly-once between topics | no | transactions |
| Stream processing and connectors | none built in; Shovel and Federation move messages | Kafka Streams, Connect, Debezium, and every engine of [[stream-processing-landscape]] |
| Protocols | AMQP 0-9-1 and 1.0, MQTT, STOMP, the stream protocol | the Kafka protocol, which Redpanda, Event Hubs and others also speak |
| Request and reply, RPC | reply-to queues and direct reply-to | possible, and it fights the log ([[event-driven-patterns]]) |
| Per-message TTL, priorities, delayed retries | yes (priorities two levels on 4.0 quorum queues, 32 from 4.3) | no |
| Operations | one small Erlang node runs many queue types; quorum queues need fast disks | a JVM per broker and a KRaft quorum; more to run, more to tune |

**Pick RabbitMQ** when messages are commands and tasks that someone must do once and then forget: a job queue for workers that scale with the load, per-message retries, delays and dead-lettering, routing rules that change without redeploying producers, many small queues, request and reply, or clients that speak AMQP, MQTT or STOMP. Add a stream when the same broker also needs a replayable log, and the stream plugin when that log needs offsets on the broker or partitions.

**Pick Kafka** when messages are events that many systems read, now and later: the log is the product, readers come and go and replay, order per key matters, volumes are high and sustained, state is rebuilt from history or compacted topics, and the pipeline needs Connect, Streams, transactions or the wider ecosystem. With share groups, a Kafka shop no longer needs a second broker just for a work queue, if per-key order and delayed retries are not required.

**Pick both** when a system has both kinds of traffic, which is common: events in Kafka, tasks derived from them in RabbitMQ. The cost is two systems to run and a bridge between them (Connect's RabbitMQ connectors, or a small consumer that republishes), so the second broker should earn its place.

Comparison posts from the companies that sell one of them, Confluent for Kafka, CloudAMQP and Broadcom for RabbitMQ, are vendor sources and argue their side. The scenarios in this module are small enough to re-run on your own workload before you believe any of them.

```mistakes
- **Reading a stream with rabbitmqadmin get or basic.get.** Streams only support basic.consume, with a prefetch and manual acks.
- **Expecting `last` to mean the last message.** It is the last chunk, which may hold thousands.
- **Requeueing or rejecting on a stream.** It raises no error and does no more than an ack: nothing is put back. Handle failures in the application.
- **Expecting the broker to remember a consumer's offset over AMQP.** Store it yourself, or use the stream plugin's offset tracking.
- **Treating a stream as a quorum queue for safety.** Streams confirm without fsync; use a quorum queue when each message must be flushed on a majority.
- **Reaching for super streams first.** A single stream is simpler; partition only when one is not enough.
```

## Practice

```quiz
id: st-declare
question: How do you create a RabbitMQ stream over AMQP 0-9-1?
options:
  - Enable the rabbitmq_stream plugin and use port 5552
  - text: Declare a queue with the argument x-queue-type set to stream
    correct: true
  - Apply a policy with queue-type stream to an existing queue
  - Declare an exchange of type stream
explain: The type is fixed at declaration and cannot come from a policy. The plugin adds the binary protocol, not the queue type.
```

```quiz
id: st-ack
question: What does acknowledging a message on a RabbitMQ stream do?
options:
  - Deletes it from the stream
  - Stores the consumer's offset on the broker
  - text: Gives the broker credit to send more; the message stays in the stream
    correct: true
  - Moves it to the end of the stream
explain: Acks on streams are flow control. Offsets are stored by the application, or by the stream plugin.
```

```quiz
id: st-last
question: "A consumer attaches to a stream with `x-stream-offset: last`. Where does it start?"
options:
  - At the last message
  - After the last message, with only new ones
  - text: At the start of the last chunk written, which may hold many messages
    correct: true
  - At offset 0
explain: next starts after the end; kcat -o -1 is Kafka's last record.
```

```quiz
id: st-retention
question: A stream has x-max-length-bytes set. When is old data removed?
options:
  - One message at a time as soon as the limit is passed
  - text: A whole segment at a time, never the last one with messages, as Kafka removes segments
    correct: true
  - When a consumer acknowledges it
  - Never; the limit only blocks publishers
explain: Retention is evaluated per segment.
```

```quiz
id: st-plugin
question: Which of these need the rabbitmq_stream plugin on RabbitMQ 4.0?
options:
  - text: Super streams
    correct: true
  - text: Offsets stored on the broker
    correct: true
  - text: Publishing deduplication
    correct: true
  - Reading a stream from an offset over AMQP 0-9-1
explain: Stream core gives declaring, publishing and reading by x-stream-offset over AMQP; the plugin adds the rest.
```

```quiz
id: st-pick
question: A team needs a job queue whose jobs are retried with a delay and dead-lettered after a few failures, and routing rules that change each week. Nothing needs replaying. Which fits better?
options:
  - text: RabbitMQ quorum queues with exchanges, a delivery limit and a dead-letter exchange
    correct: true
  - Kafka consumer groups with one partition per job type
  - A RabbitMQ stream
  - A compacted Kafka topic
explain: That is RabbitMQ's home ground. Replay, many readers or order per key would tip it to Kafka.
```

```task
id: st-replay
title: Replay from offset 2, in both
goal: |
  In RabbitMQ, declare a **stream** `audit` with a retention of one day (`x-max-age` `1D`), publish six messages `a-0` to `a-5` to it with confirms using `~/lab/rabbitmq/amqp.py` (already built), and read it from **offset 2**, writing the consumer's output to `~/lab/rabbitmq/replay.txt`.

  In Kafka, the topic `audit` (one partition) holds the same six records. Write the records from offset 2 on, one value per line, to `~/lab/rabbitmq/kafka-replay.txt`.
setup: |
  @include shared/rmq.sh
  stop_consumers
  install_amqp
  rm -f /home/learner/lab/rabbitmq/replay.txt /home/learner/lab/rabbitmq/kafka-replay.txt
  drop_queues audit
  fresh_topic audit 1
  printf 'a-0\na-1\na-2\na-3\na-4\na-5\n' | kcat -b localhost:9092 -P -t audit
hints:
  - "`rabbitmqadmin declare queue name=audit queue_type=stream arguments='{\"x-max-age\": \"1D\"}'`"
  - "`python3 ~/lab/rabbitmq/amqp.py publish amq.default audit a-0 a-1 a-2 a-3 a-4 a-5 --confirm`, then `python3 ~/lab/rabbitmq/amqp.py consume audit --offset 2 --idle 3 > ~/lab/rabbitmq/replay.txt`"
  - "`kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic audit --partition 0 --offset 2 --max-messages 4 --timeout-ms 10000 > ~/lab/rabbitmq/kafka-replay.txt`"
checks:
  - name: audit is a stream with a one-day retention
    run: curl -s http://guest:guest@localhost:15672/api/queues/%2F/audit | python3 -c 'import json,sys; q=json.load(sys.stdin); print(q["type"], q["arguments"].get("x-max-age"))'
    expect: stream 1D
  - name: replay.txt holds a-2 to a-5 at offsets 2 to 5
    run: grep -o 'offset=[0-9]* body=a-[0-9]' /home/learner/lab/rabbitmq/replay.txt | tr '\n' ' '
    expect: offset=2 body=a-2 offset=3 body=a-3 offset=4 body=a-4 offset=5 body=a-5
  - name: the stream still holds all six
    run: python3 /home/learner/lab/rabbitmq/amqp.py consume audit --offset first --idle 2 2>/dev/null | grep -c 'body=a-'
    expect: "6"
  - name: kafka-replay.txt holds a-2 to a-5
    run: cat /home/learner/lab/rabbitmq/kafka-replay.txt
    expect: |
      a-2
      a-3
      a-4
      a-5
solution: |
  rabbitmqadmin declare queue name=audit queue_type=stream arguments='{"x-max-age": "1D"}'
  python3 ~/lab/rabbitmq/amqp.py publish amq.default audit a-0 a-1 a-2 a-3 a-4 a-5 --confirm
  python3 ~/lab/rabbitmq/amqp.py consume audit --offset 2 --idle 3 > ~/lab/rabbitmq/replay.txt
  kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic audit --partition 0 --offset 2 --max-messages 4 --timeout-ms 10000 2>/dev/null > ~/lab/rabbitmq/kafka-replay.txt
```
