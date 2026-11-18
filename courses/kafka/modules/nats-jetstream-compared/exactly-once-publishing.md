---
id: exactly-once-publishing
title: Exactly-once publishing and deduplication
summary: "A producer that times out and retries can store the same message twice. JetStream drops the copy when both carry the same Nats-Msg-Id inside the stream's duplicate window; Kafka's idempotent producer drops only its own retries within one session. Publish duplicates on both systems and count what is stored, watch the window expire, reject a write with an expected-sequence header, publish an atomic batch to a stream that allows them and see a stream that does not refuse one, and set double acks and atomic batches against Kafka's transactions."
minutes: 35
objectives:
  - Publish with a Nats-Msg-Id header through nats pub -H, read Duplicate true in the PubAck, and size the duplicate window
  - Show that the same retry stores two records in Kafka, and say exactly which duplicates the idempotent producer removes
  - Reject a publish with Nats-Expected-Last-Subject-Sequence and explain why Kafka has no conditional append
  - Allow atomic batches on a stream, publish one with nats pub --atomic from standard input, see a stream without --allow-batch refuse it, and compare a batch with a Kafka transaction
  - Explain JetStream's exactly-once as deduplication plus double acks, against Kafka's read-process-write transactions
sources:
  - title: "NATS docs: JetStream model deep dive (deduplication, acknowledgement models, exactly once)"
    url: https://docs.nats.io/using-nats/jetstream/model_deep_dive
  - title: "NATS docs: JetStream headers"
    url: https://docs.nats.io/nats-concepts/jetstream/headers
  - title: "NATS docs: streams"
    url: https://docs.nats.io/nats-concepts/jetstream/streams
  - title: "ADR-50: JetStream batch publishing"
    url: https://github.com/nats-io/nats-architecture-and-design/blob/main/adr/ADR-50.md
  - title: "natscli v0.5.1 source: pub command"
    url: https://github.com/nats-io/natscli/blob/v0.5.1/cli/pub_command.go
  - title: "Kafka design: message delivery semantics and transactions"
    url: https://kafka.apache.org/44/design/design/
  - title: "Kafka producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
resources:
  - title: "Jepsen: NATS 2.12.1"
    url: https://jepsen.io/analyses/nats-2.12.1
    kind: article
    note: "An independent test of JetStream 2.12.1 under faults: it found lost writes when data files were truncated or corrupted on a minority of nodes and under coordinated power failures, caused at least in part by the default fsync policy."
---

## The duplicate a retry makes

[[delivery-guarantees]] traced the problem: a producer sends a record, the broker stores it, the acknowledgement is lost, the producer times out and sends it again. Without help, the log now holds it twice. Both systems have help, and they draw the line in different places.

- **Kafka's idempotent producer** (on by default since 3.0, `enable.idempotence=true`) gives each producer a **producer id** and numbers its batches per partition. The broker drops a batch whose sequence it has already stored. That covers the client's *own internal retries* while the producer instance lives. An application that catches a timeout and calls `send()` again, or a process that restarts and replays, makes a new record with a new sequence, and the broker stores both.
- **JetStream** deduplicates on an identifier the **application** chooses: the `Nats-Msg-Id` header. The stream remembers every id it stored for its **duplicate window** (two minutes by default) and drops any message whose id it has already seen, from any client, from any process. "We only consult the message ID not the body."

## Deduplication on a stream

```console runnable
$ nats stream add PAYMENTS --subjects 'payments.>' --dupe-window 1m --defaults | grep 'Duplicate Window'
             Duplicate Window: 1m0s

$ nats pub -J payments.card "pay 40 EUR" -H Nats-Msg-Id:pay-1001
00:04:16 Published 10 bytes to "payments.card"
00:04:16 Stored in Stream: PAYMENTS Sequence: 1

$ nats pub -J payments.card "pay 40 EUR" -H Nats-Msg-Id:pay-1001
00:04:16 Published 10 bytes to "payments.card"
00:04:16 Stored in Stream: PAYMENTS Sequence: 1 Duplicate: true

$ nats pub -J payments.card "pay 40 EUR (retry from another process)" -H Nats-Msg-Id:pay-1001
00:04:16 Published 39 bytes to "payments.card"
00:04:16 Stored in Stream: PAYMENTS Sequence: 1 Duplicate: true

$ nats pub -J payments.card "pay 12 EUR" -H Nats-Msg-Id:pay-1002
00:04:16 Published 10 bytes to "payments.card"
00:04:16 Stored in Stream: PAYMENTS Sequence: 2
```

- **`--dupe-window 1m`**: **`Duplicate Window: 1m0s`**. The window is a stream setting and can be edited later; the docs "caution against large windows", because the server keeps every id of the window in memory.
- **`-H Nats-Msg-Id:pay-1001`**: a header, `KEY:VALUE`. `-H` may be repeated. Headers whose name starts with `Nats-` are reserved for the server's meaning.
- **`Sequence: 1 Duplicate: true`**: the PubAck of a duplicate. It is a *success* for the publisher, with the sequence of the copy already stored, so a retrying producer can treat both answers the same way.
- **The third publish** has a different body and the same id: also a duplicate. The id is the identity.

```console runnable
$ nats stream info PAYMENTS --json | python3 -c 'import json,sys; s=json.load(sys.stdin)["state"]; print(s["messages"], s["last_seq"])'
2 2
```

Four publishes, two messages. What a good id is: something the application already has and that names the *intent*, not the attempt: an order number, a payment id, the source system's event id. A random id per attempt dedups nothing.

The CLI's templates work in headers too, so a batch can be retried as a batch:

```console runnable
$ nats pub -J payments.card "pay {{Count}} EUR" -H "Nats-Msg-Id:import-7-{{Count}}" --count 3 2>&1 | grep Stored
00:04:16 Stored in Stream: PAYMENTS Sequence: 3
00:04:16 Stored in Stream: PAYMENTS Sequence: 4
00:04:16 Stored in Stream: PAYMENTS Sequence: 5

$ nats pub -J payments.card "pay {{Count}} EUR" -H "Nats-Msg-Id:import-7-{{Count}}" --count 3 2>&1 | grep Stored
00:04:16 Stored in Stream: PAYMENTS Sequence: 3 Duplicate: true
00:04:16 Stored in Stream: PAYMENTS Sequence: 4 Duplicate: true
00:04:16 Stored in Stream: PAYMENTS Sequence: 5 Duplicate: true
```

Re-running a whole import inside the window stores nothing new: each retried message gets the sequence its first copy was stored at, 3 to 5, marked `Duplicate: true`.

### The window is the limit

Outside the window the stream has forgotten the id:

```console runnable
$ nats stream add BRIEF --subjects 'brief.>' --dupe-window 3s --defaults > /dev/null

$ nats pub -J brief.x "hello" -H Nats-Msg-Id:a 2>&1 | grep Stored
00:04:16 Stored in Stream: BRIEF Sequence: 1

$ sleep 4

$ nats pub -J brief.x "hello" -H Nats-Msg-Id:a 2>&1 | grep Stored
00:04:20 Stored in Stream: BRIEF Sequence: 2
```

Four seconds later, with a three-second window, the same id was stored again as sequence 2, with no `Duplicate` mark. So deduplication is exactly once *within the window*. A producer that can retry hours later (a mobile client offline overnight, a batch job re-run the next day) needs the consumer to be idempotent as well, as [[consumer-patterns]] built for Kafka. The same is true of Kafka's idempotent producer, whose window is the producer session.

## The same retry on Kafka

The application retry, in Kafka: two `send()` calls for the same payment. Two producer processes stand in for them:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments --partitions 1
Created topic payments.

$ echo "pay-1001:pay 40 EUR" | kcat -b localhost:9092 -P -t payments -K: -H Msg-Id=pay-1001 -X enable.idempotence=true
%4|1794787463.369|GETPID|rdkafka#producer-1| [thrd:main]: Failed to acquire idempotence PID from broker localhost:9092/1: Broker: Coordinator load in progress: retrying

$ echo "pay-1001:pay 40 EUR" | kcat -b localhost:9092 -P -t payments -K: -H Msg-Id=pay-1001 -X enable.idempotence=true

$ kcat -b localhost:9092 -C -t payments -e -f 'offset %o key %k headers %h value %s\n'
%4|1794787464.426|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
offset 0 key pay-1001 headers Msg-Id=pay-1001 value pay 40 EUR
offset 1 key pay-1001 headers Msg-Id=pay-1001 value pay 40 EUR
% Reached end of topic payments [0] at offset 2: exiting
```

- **`-X enable.idempotence=true`**: librdkafka's idempotent producer, the same protocol as the Java client's.
- **The `GETPID` line**: a warning from librdkafka on stderr (`%4` is its level, a warning). An idempotent producer first asks the broker for a producer id. On a freshly reset node the first such request can reach a broker that has not yet been handed a block of ids by the controller; it answered `Coordinator load in progress`, librdkafka retried, and the record went through. The second producer got its id at once. The line may not appear at all on your run.
- **`-H Msg-Id=pay-1001`**: a record header, so the record carries the same id JetStream used. Kafka brokers do not read it. In the read, `%h` prints the headers as `key=value`.
- **The `CONFWARN` line**: librdkafka's warning that `api.version.request` is deprecated, which kcat turns on when its format prints headers (`%h`); [[first-steps]] explained it. It changes nothing in what is read.
- **`% Reached end of topic payments [0] at offset 2: exiting`**: kcat's own message on stderr when `-e` reaches the end. The end offset is 2: two records.
- **Two records**: each kcat process got its own producer id, so the broker saw two different producers and stored both. The key and the header are identical and change nothing.

Kafka's answers to this duplicate are on the consumer side: an idempotent consumer that records processed ids ([[consumer-patterns]]), or a compacted topic keyed by the id, where the second copy eventually replaces the first ([[compaction-and-tables]]), or a single transactional producer whose `transactional.id` fences its earlier incarnations ([[transactions-and-exactly-once]]). None of them stops the second record from being written.

| | JetStream `Nats-Msg-Id` | Kafka idempotent producer |
| --- | --- | --- |
| Who picks the identity | the application | the client library (producer id and sequence) |
| What it catches | any copy with the same id, from any client | the same producer's internal retries |
| How long | the stream's duplicate window (2 min default) | the producer session; a restart gets a new id |
| Scope | one stream | one partition |
| The duplicate's answer | a PubAck with `Duplicate: true` | an ordinary success |
| Cost | memory for the ids in the window | a few bytes per batch |

## Conditional writes

JetStream can refuse a publish unless the stream is in the state the publisher expects. The headers, from the docs' table:

- **`Nats-Expected-Stream`**: the message must land in this stream.
- **`Nats-Expected-Last-Sequence`**: the stream's last sequence must be this.
- **`Nats-Expected-Last-Subject-Sequence`**: the last message *on this subject* must have this sequence (0: no message on the subject yet).
- **`Nats-Expected-Last-Msg-Id`**: the stream's last `Nats-Msg-Id` must be this.

This is optimistic concurrency, the way event-sourced systems append to one entity's history: read the entity's last sequence, decide, append "if nothing changed":

```console runnable
$ nats stream add ACCOUNTS --subjects 'acct.>' --defaults > /dev/null

$ nats pub -J acct.42 "opened" -H Nats-Expected-Last-Subject-Sequence:0 2>&1 | tail -n 1
00:04:25 Stored in Stream: ACCOUNTS Sequence: 1

$ nats pub -J acct.42 "deposit 100" -H Nats-Expected-Last-Subject-Sequence:1 2>&1 | tail -n 1
00:04:25 Stored in Stream: ACCOUNTS Sequence: 2

$ nats pub -J acct.42 "withdraw 80 (stale writer)" -H Nats-Expected-Last-Subject-Sequence:1 2>&1 | tail -n 1
nats: error: wrong last sequence: 2 (10071)
```

- **`tail -n 1`**: keeps the last line of the CLI's log, the PubAck or the error.
- **`wrong last sequence: 2 (10071)`**: the server names the subject's real last sequence, 2, and JetStream's error code; nothing was stored.

The third writer read the account at sequence 1, someone else appended sequence 2 meanwhile, and the server refused the stale write. The writer must re-read and decide again.

Kafka has no conditional append. A record cannot say "only if the partition ends at offset N". The Kafka ways to get one writer per entity are structural: key by the entity so all its events go to one partition, and let a single consumer instance (or a Kafka Streams task, [[kafka-streams-basics]]) own that partition and decide; transactions with a `transactional.id` fence zombie instances of that owner. It works, and it puts the concurrency control in the application's topology instead of in the write.

## Atomic batches

Since 2.12 a stream can accept an **atomic batch**: several messages that are stored all together or not at all. It must be allowed on the stream (`--allow-batch`), and the CLI publishes one with `--atomic`, taking the messages from standard input, one per line:

```console runnable
$ nats stream add CARTS --subjects 'carts.>' --allow-batch --defaults | grep 'Atomic'
  Allows Atomic Batch Publish: true

$ printf 'line 1\nline 2\nline 3\n' | nats pub carts.c7 --atomic --send-on newline
00:04:25 Reading payload from STDIN
00:04:25 Adding 6 bytes to batch on subject "carts.c7"
00:04:25 Adding 6 bytes to batch on subject "carts.c7"
00:04:25 Adding 6 bytes to batch on subject "carts.c7"
00:04:25 Wrote batch ID: PGDBJmDuKx4OC5Knuu6wtj Messages: 3 Sequence: 3

$ nats stream info CARTS --json | python3 -c 'import json,sys; s=json.load(sys.stdin)["state"]; print(s["messages"], s["last_seq"])'
3 3
```

- **`Allows Atomic Batch Publish: true`**: `--allow-batch` turned the stream setting on. Without it the stream refuses batches, as the next block shows.
- **`printf ... |`** and **`--send-on newline`**: the batch, one message per line of standard input. natscli 0.5.1 builds a batch only this way. With no body on the command line, the CLI first logs `Reading payload from STDIN`. Given a body on the command line instead, `--atomic` stops at once with `atomic batch publishing requires JetStream and STDIN with --send-on=newline` and sends nothing. `--atomic` implies `--jetstream`.
- **`Adding 6 bytes to batch on subject "carts.c7"`**: one line per message as the CLI reads it, `line 1` being six bytes: the CLI strips the newline. It sends nothing until the input ends.
- **`Wrote batch ID: ... Messages: 3 Sequence: 3`**: the CLI sent the first two lines with batch headers and the third as the commit, and this is the server's answer to the commit: the batch's id (random, different on every run), the number of messages stored, and the stream sequence of the last one.
- **`3 3`**: three messages, the last at sequence 3. The batch was stored whole.
- **What the server does, from ADR-50**: it stores none of a batch's messages until the commit arrives, then all of them at once, so consumers never see part of a batch. One stream per batch, and up to 1,000 messages in a batch.

On a stream that does not allow batches, the CLI refuses the batch itself:

```console runnable
$ printf 'x\n' | nats pub payments.card --atomic --send-on newline
00:04:25 Reading payload from STDIN
00:04:25 Adding 1 bytes to batch on subject "payments.card"
nats: error: atomic publishing is not allowed for stream PAYMENTS with subject payments.card

$ nats stream info PAYMENTS --json | python3 -c 'import json,sys; s=json.load(sys.stdin)["state"]; print(s["messages"], s["last_seq"])'
5 5
```

The CLI read its input, then looked up the stream that captures `payments.card`, saw that PAYMENTS does not allow atomic publishing, and stopped with `atomic publishing is not allowed for stream PAYMENTS with subject payments.card` before sending a message. `Adding 1 bytes` is the single `x`. PAYMENTS still holds its five messages, the last at sequence 5.

### Against a Kafka transaction

| | JetStream atomic batch | Kafka transaction |
| --- | --- | --- |
| Scope | one stream | any partitions of any topics in the cluster |
| Size | up to 1,000 messages | no fixed limit; bounded by `transaction.timeout.ms` (60 s) |
| Includes consumer progress | no | yes: `sendOffsetsToTransaction` commits a group's offsets atomically with the output |
| What readers see before the commit | nothing | `read_committed` readers see nothing; `read_uncommitted` readers see the records |
| Zombie fencing | none; batches have ids | the `transactional.id` and its epoch |
| Exactly-once read-process-write | deduplication plus double acks, application-built | built in (Kafka Streams `exactly_once_v2`) |

So "exactly once" means two things. JetStream's docs define it as "combining Message Deduplication and double acks": the publisher's id stops duplicate writes, and a consumer that calls `AckSync()` (a **double ack**: the server acknowledges the acknowledgement) knows its ack was recorded and the message will not come back. That is exactly-once *delivery to the application*, as long as the application's own side effects are idempotent. Kafka's transactions give exactly-once *processing* from Kafka topics to Kafka topics: consume, transform, produce and commit the input offsets in one atomic step ([[transactions-and-exactly-once]]). Neither reaches into an external database for you.

## Sync and async publishing

How a producer waits for acknowledgements decides its throughput on both systems. `nats bench` can show it; numbers depend on the machine, so compare two runs made one after the other and read only the ratio:

```console runnable
$ nats bench js pub sync bench.sync --msgs 2000 --size 128 --create --no-progress 2>/dev/null | grep 'aggregated\|stats:'
NATS JetStream synchronous publisher stats: 9,073 msgs/sec ~ 1.1 MiB/sec ~ min: 27.87us ~ avg: 109.97us ~ max: 806.04us ~ P50: 102.62us ~ P90: 153.37us ~ P99: 228.16us ~ P99.9: 697.16us

$ nats bench js pub async bench.sync --msgs 2000 --size 128 --purge --no-progress 2>/dev/null | grep 'aggregated\|stats:'
NATS JetStream asynchronous publisher stats: 172,278 msgs/sec ~ 21 MiB/sec ~ min: 1,819.66us ~ avg: 2,879.50us ~ max: 3,506.16us ~ P50: 2,822.04us ~ P90: 3,506.16us ~ P99: 3,506.16us ~ P99.9: 3,506.16us

$ nats stream rm -f benchstream
```

- **`js pub sync`**: publish, wait for the PubAck, publish the next: one round trip per message.
- **`js pub async`**: keep up to `--batch` (500) publishes in flight and collect the acks as they come.
- **`--create`**: create the stream `benchstream` on the subject first; **`--purge`**: empty it before the second run.
- **The latency figures** after the rate measure different things. In the sync run each is one message's round trip. In the async run each is one batch of 500, from its first publish to its last ack, which is why they are larger; 2,000 messages make only four batches, so its P90, P99 and maximum are the same number.

The async run is faster by a large factor on any machine, for the same reason a Kafka producer batches with `linger.ms` and keeps up to five requests in flight (`max.in.flight.requests.per.connection`, [[producer-basics]]): waiting for each acknowledgement makes the round trip the limit. With async publishing, a NATS publisher must match each late PubAck to its message itself, and deduplication ids are what make its retries safe.

## Clean up

```console runnable
$ for s in PAYMENTS BRIEF ACCOUNTS CARTS; do nats stream rm -f $s; done

$ kafka-topics.sh --bootstrap-server localhost:9092 --delete --topic payments
```

```mistakes
- **Generating a new Nats-Msg-Id for each attempt.** The retry then has a new id and is stored; the id must name the message, not the try.
- **Trusting deduplication beyond the window.** After the duplicate window the id is forgotten; late retries need an idempotent consumer.
- **Raising the duplicate window to days.** The ids are kept in memory; the docs warn against large windows.
- **Expecting Kafka's idempotent producer to drop an application retry.** It drops only the same producer session's internal retries; a second send() is a second record.
- **Calling an atomic batch a transaction.** It covers one stream and no consumer progress; Kafka's transactions span partitions and commit offsets.
- **Publishing --atomic to a stream without --allow-batch.** The stream must allow atomic batches; the CLI checks the stream's settings and refuses before it sends a message.
- **Leaving out --send-on newline.** nats pub --atomic takes its batch from standard input, one message per line; a body on the command line is refused before anything is sent.
```

## Practice

```quiz
id: eo-dup
question: "A stream has a 2-minute duplicate window. A publisher sends `Nats-Msg-Id: order-9` three times within ten seconds, with different bodies. How many messages are stored?"
options:
  - Three, because the bodies differ
  - text: One; the second and third get a PubAck with Duplicate true
    correct: true
  - None, because duplicates are rejected with an error
  - Two
explain: The server consults only the id.
```

```quiz
id: eo-kafka-idem
question: An application using Kafka's idempotent producer gets a timeout, and calls send() again for the same record. The first send had actually been stored. What is in the partition?
options:
  - One record; idempotence removed the second
  - text: Two records; idempotence covers only the producer's internal retries of a batch, not a new send()
    correct: true
  - One record, if the key is the same
  - The send fails with a DuplicateSequenceException
explain: The second send() is a new record with a new sequence number. Dedup at that level needs an idempotent consumer, compaction or transactions.
```

```quiz
id: eo-window
question: What limits how long JetStream can detect a duplicate?
options:
  - The stream's max-age
  - text: The stream's duplicate window
    correct: true
  - The consumer's ack wait
  - The producer's session
explain: The ids of the window are kept in memory; outside it the same id is stored again.
```

```quiz
id: eo-expected
question: "A publish carries `Nats-Expected-Last-Subject-Sequence: 5`, but the last message on its subject is sequence 7. What happens?"
options:
  - It is stored as sequence 8
  - It replaces sequence 7
  - text: It is refused with a wrong-last-sequence error
    correct: true
  - It is stored with Duplicate true
explain: Optimistic concurrency per subject. Kafka has no conditional append.
```

```quiz
id: eo-batch
question: Which is true of a JetStream atomic batch and not of a Kafka transaction?
options:
  - It can include a consumer group's offsets
  - It can span several topics
  - text: It is limited to one stream and up to 1,000 messages
    correct: true
  - It fences zombie producers by epoch
explain: The other three describe Kafka transactions.
```

```quiz
id: eo-double
question: In JetStream, what does a double ack (AckSync) give a consumer?
options:
  - Two deliveries of every message
  - text: A reply from the server confirming the ack was recorded, so the message will not be redelivered
    correct: true
  - An acknowledgement to the publisher
  - A Kafka-style committed offset
explain: Deduplication on publish plus double acks on consume is how the NATS docs define exactly once.
```

```task
id: eo-dedup-both
title: The same retries on both systems
goal: |
  Create a stream `REFUNDS` on `refunds.>` with a duplicate window of 10 minutes. Publish these refunds to `refunds.card` with JetStream acknowledgements, each with a `Nats-Msg-Id` header equal to its id: `rf-1`, `rf-2`, `rf-2` again (a retry), and `rf-3`. The stream must hold three messages.

  On Kafka, create the topic `refunds` with one partition and produce the same four records (key `rf-1`, `rf-2`, `rf-2`, `rf-3`) with kcat, so that it holds four.
setup: |
  @include shared/nats.sh
  drop_streams REFUNDS
  $kbin/kafka-topics.sh --bootstrap-server localhost:9092 --delete --if-exists --topic refunds >/dev/null 2>&1 || true
hints:
  - "`nats stream add REFUNDS --subjects 'refunds.>' --dupe-window 10m --defaults`"
  - "`nats pub -J refunds.card \"refund rf-2\" -H Nats-Msg-Id:rf-2`, once per refund."
  - "`printf 'rf-1:refund\\nrf-2:refund\\nrf-2:refund\\nrf-3:refund\\n' | kcat -b localhost:9092 -P -t refunds -K:` after creating the topic."
checks:
  - name: REFUNDS has a 10-minute duplicate window
    run: nats stream info REFUNDS --json 2>/dev/null | python3 -c 'import json,sys; c=json.load(sys.stdin)["config"]; print(c["duplicate_window"]//1000000000, c["subjects"])'
    expect: "600 ['refunds.>']"
  - name: REFUNDS stored three refunds
    run: nats stream info REFUNDS --json 2>/dev/null | python3 -c 'import json,sys; s=json.load(sys.stdin)["state"]; print(s["messages"], s["last_seq"])'
    expect: "3 3"
    within: 20
  - name: rf-2 is still a duplicate
    run: |
      nats pub -J refunds.card "probe" -H Nats-Msg-Id:rf-2 2>&1 | grep -o 'Duplicate: true'
    expect: "Duplicate: true"
  - name: The Kafka topic refunds holds all four records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic refunds 2>/dev/null
    expect: "refunds:0:4"
    within: 30
solution: |
  nats stream add REFUNDS --subjects 'refunds.>' --dupe-window 10m --defaults
  for id in rf-1 rf-2 rf-2 rf-3; do nats pub -J refunds.card "refund $id" -H Nats-Msg-Id:$id; done
  kafka-topics.sh --bootstrap-server localhost:9092 --create --topic refunds --partitions 1
  printf 'rf-1:refund\nrf-2:refund\nrf-2:refund\nrf-3:refund\n' | kcat -b localhost:9092 -P -t refunds -K:
```
