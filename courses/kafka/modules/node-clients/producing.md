---
id: producing
title: Producing
summary: "A producer is a configuration and a send() call. Configure acks, idempotence, compression and linger.ms with librdkafka's names, send records with keys, headers, explicit partitions and timestamps, read the delivery reports, and see what awaiting each send costs against batching and flush(). Then the partitioner: librdkafka's default hashes keys with CRC32, the kafkaJS block and the Java client with murmur2, and kcat shows the difference."
minutes: 45
objectives:
  - Configure a producer with `acks`, `enable.idempotence`, `compression.codec`, `linger.ms`, `client.id` and `partitioner`
  - Send records with a key, headers, an explicit partition and a timestamp, and read the delivery reports `send()` returns
  - Explain what awaiting each `send()` costs, and batch with concurrent sends and `flush()`
  - Show that a producer is idempotent with `kafka-transactions.sh describe-producers` and its codec with `kafka-dump-log.sh`
  - Predict where librdkafka's default partitioner, the `kafkaJS` block and the Java client put a key, and make them agree
sources:
  - title: "confluent-kafka-javascript 1.11.0: INTRODUCTION.md, producing"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md
  - title: "confluent-kafka-javascript 1.11.0: MIGRATION.md, producer changes"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/MIGRATION.md
  - title: "confluent-kafka-javascript 1.11.0: lib/kafkajs/_producer.js"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/lib/kafkajs/_producer.js
  - title: "librdkafka 2.16.0: CONFIGURATION.md"
    url: https://github.com/confluentinc/librdkafka/blob/v2.16.0/CONFIGURATION.md
  - title: "librdkafka 2.16.0: INTRODUCTION.md, message reliability and the idempotent producer"
    url: https://github.com/confluentinc/librdkafka/blob/v2.16.0/INTRODUCTION.md
  - title: "Producer configs"
    url: https://kafka.apache.org/44/configuration/producer-configs/
---

## A producer, setting by setting

The last lesson's producer had one setting. A production one says what it needs. Make a topic with three partitions, and write a producer for it:

```sh runnable
mkdir -p ~/lab/clients
kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic payments --partitions 3
```

```sh runnable
cat > ~/lab/clients/send.mts <<'EOF'
// send.mts: one send() with three records for the topic payments: one with headers,
// one for an explicit partition, and one with a timestamp of its own
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;

const producer = new Kafka().producer({
  'bootstrap.servers': 'localhost:9092',
  'client.id': 'payments-api',
  'partitioner': 'murmur2_random',
  'enable.idempotence': true,
  'compression.codec': 'lz4',
  'linger.ms': 10,
  'log_level': 4,
});
await producer.connect();
const reports = await producer.send({
  topic: 'payments',
  messages: [
    {
      key: 'acct-1',
      value: JSON.stringify({ id: 'pay-1', cents: 1250 }),
      headers: { source: 'web', 'trace-id': 'a1b2c3' },
    },
    { key: 'acct-2', value: JSON.stringify({ id: 'pay-2', cents: 99 }), partition: 0 },
    { key: 'acct-1', value: JSON.stringify({ id: 'pay-3', cents: 500 }), timestamp: '1767225600000' },
  ],
});
console.log(JSON.stringify(reports, null, 1));
await producer.disconnect();
EOF
```

The configuration, in librdkafka's names ([CONFIGURATION.md](https://github.com/confluentinc/librdkafka/blob/v2.16.0/CONFIGURATION.md)):

| Property | Here | Default | What it does |
| --- | --- | --- | --- |
| `client.id` | `payments-api` | `rdkafka` | names the client in the broker's logs, quotas and metrics, and in `kafka-consumer-groups.sh` for consumers |
| `partitioner` | `murmur2_random` | `consistent_random` | how a key picks a partition; the last section of this lesson |
| `enable.idempotence` | true | false | the broker drops a retried batch it already has, and keeps order under retries ([[delivery-guarantees]]) |
| `acks` | not set | `-1` (all) | how many replicas must have a batch before the broker answers: `0`, `1`, or `-1`/`all` |
| `compression.codec` | `lz4` | `none` | `none`, `gzip`, `snappy`, `lz4` or `zstd`, per batch ([[producer-basics]]); `compression.type` is an alias |
| `linger.ms` | 10 | 5 | how long a partition's queue waits for more records before a batch is sent |
| `log_level` | 4 | 6 | librdkafka's log threshold, and the built-in logger's level: 4 is warnings |

Turning on idempotence changes others. CONFIGURATION.md: "The following configuration properties are adjusted automatically (if not modified by the user) when idempotence is enabled: `max.in.flight.requests.per.connection=5` (must be less than or equal to 5), `retries=INT32_MAX` (must be greater than 0), `acks=all`, `queuing.strategy=fifo`." The defaults already have `acks` at all, as Java's do; idempotence makes it a requirement.

A send takes a topic and an array of **messages**, each with:

- **`value`**: a string or a `Buffer`. Required, though `null` is allowed, and a null value is a tombstone on a compacted topic ([[compaction-and-tables]]).
- **`key`**: a string, a `Buffer` or `null`. Records with the same key go to the same partition.
- **`partition`**: a number, to skip the partitioner and choose the partition yourself. `pay-2` goes to partition 0 whatever its key hashes to.
- **`headers`**: an object of names to strings or `Buffer`s, or arrays of them for a name that repeats. Metadata travels here: a trace id, a content type, an event type.
- **`timestamp`**: milliseconds since 1970, as a string. Without one the client stamps the record with the current time; the broker keeps that time unless the topic's `message.timestamp.type` is `LogAppendTime`.

`JSON.stringify(reports, null, 1)` prints the reports indented by one space. Run it:

```console runnable
$ node ~/lab/clients/send.mts
{
  message: '[thrd:main]: Failed to acquire idempotence PID from broker localhost:9092/1: Broker: Coordinator load in progress: retrying',
  fac: 'GETPID',
  timestamp: 1794710532543,
  name: 'payments-api#producer-1'
}
[
 {
  "topicName": "payments",
  "partition": 2,
  "errorCode": 0,
  "baseOffset": "0",
  "logAppendTime": "-1",
  "logStartOffset": "0"
 },
 {
  "topicName": "payments",
  "partition": 0,
  "errorCode": 0,
  "baseOffset": "0",
  "logAppendTime": "-1",
  "logStartOffset": "0"
 }
]
```

The first object is a warning from librdkafka, passed on by the built-in logger, which writes warnings to standard error. An idempotent producer asks the broker for a producer id when it starts, and this broker answered `COORDINATOR_LOAD_IN_PROGRESS`: it hands out ids in blocks it gets from the controller, and on a node this new it had no block yet. The error is retriable, so librdkafka retried, as the message says, got its id, and the send went through. Later idempotent producers on the same node do not see it.

Three messages, two reports: **`send()` returns one report per partition it wrote to**, with the lowest offset written there as **`baseOffset`** ([_producer.js](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/lib/kafkajs/_producer.js), `send`). `acct-1` hashes to partition 2, where its two records took offsets 0 and 1; `pay-2` was sent to partition 0. To know each record's offset, send each in its own `send()`, as the next program does.

kcat shows the records, with `%p` the partition, `%o` the offset, `%T` the timestamp, `%h` the headers as `name=value` pairs and `%s` the value:

```console runnable
$ kcat -b localhost:9092 -C -t payments -o beginning -e -q -f '%p %o %k %T [%h] %s\n' | sort
%4|1794710533.101|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
0 0 acct-2 1794710532542 [] {"id":"pay-2","cents":99}
2 0 acct-1 1794710532542 [source=web,trace-id=a1b2c3] {"id":"pay-1","cents":1250}
2 1 acct-1 1767225600000 [] {"id":"pay-3","cents":500}
```

The first line is not a record: it is librdkafka's `CONFWARN` warning, which [[first-steps]] explained. kcat turns on the deprecated `api.version.request` when its format prints timestamps or headers (`%T`, `%h`), and the warning goes to standard error, so `sort` never sees it and it prints first.

`pay-3` carries the timestamp the program gave it, 1767225600000, midnight UTC on 1 January 2026; the others carry the time the client stamped on them when they were sent. Only `pay-1` has headers; for a record without any, `%h` prints nothing, so its brackets are empty.

## What the producer did on the broker

Idempotence gave the producer a **producer id**, and the partition leader tracks its sequence numbers. `kafka-transactions.sh describe-producers` lists the producers a partition knows ([[delivery-guarantees]]):

```console runnable
$ kafka-transactions.sh --bootstrap-server localhost:9092 describe-producers --topic payments --partition 2
ProducerId	ProducerEpoch	LatestCoordinatorEpoch	LastSequence	LastTimestamp	CurrentTransactionStartOffset	
0         	0            	-1                    	1           	1794710532542	None                         	
```

Producer id 0, epoch 0, and **`LastSequence` 1**: the partition has seen sequence numbers 0 and 1 from it, the two records of `acct-1`. `LastTimestamp` is the largest timestamp in the producer's last batch: `pay-1`'s send time, not the older timestamp the program set on `pay-3`. `LatestCoordinatorEpoch` -1 and `CurrentTransactionStartOffset` `None` say no transaction is involved. A producer without idempotence has no id, and would not be listed.

The batch on disk shows the codec:

```console runnable
$ kafka-dump-log.sh --files /var/lib/kafka/data/payments-2/00000000000000000000.log | grep '^baseOffset' | grep -o 'count: [0-9]*\|producerId: [-0-9]*\|compresscodec: [a-z0-9]*'
count: 2
producerId: 0
compresscodec: lz4
```

Both `acct-1` records went in one batch, compressed with lz4 and stamped with the producer id. They were in the same `send()` and the same partition, within the 10 ms `linger.ms`.

## The configuration librdkafka refuses

librdkafka checks combinations when the client is created. Idempotence needs `acks` at all, so asking for both fails at `connect()`:

```sh runnable
cat > ~/lab/clients/strict.mts <<'EOF'
// strict.mts: an idempotent producer that also asks for acks=1
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;

const producer = new Kafka().producer({
  'bootstrap.servers': 'localhost:9092',
  'enable.idempotence': true,
  'acks': 1,
  'log_level': 4,
});
try {
  await producer.connect();
  console.log('connected');
  await producer.disconnect();
} catch (e) {
  console.log((e as Error).message);
}
EOF
```

```console runnable
$ node ~/lab/clients/strict.mts
`acks` must be set to `all` when `enable.idempotence` is true
```

The message is librdkafka's, with no prefix. The same check stops `max.in.flight` above 5 and `retries` at 0 with idempotence on. A failed `connect()` leaves the producer unconnected and nothing is sent: misconfiguration shows up at start, not at the first record.

## Awaiting each send

A `send()` resolves when the broker has acknowledged its messages, and only messages in the same `send()`, or in sends running at the same time, can share a batch. The INTRODUCTION puts it plainly: "if `send` is awaited on, *only* the messages included within that `send` can be batched together" ([INTRODUCTION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md#message-batching-async-sends-and-flushing)). A loop that awaits each send pays `linger.ms` and a round trip per record. Time four ways of sending 200 records:

```sh runnable
cat > ~/lab/clients/pace.mts <<'EOF'
// pace.mts TOPIC COUNT MODE: send COUNT records to TOPIC and time it. MODE is
//   await  wait for each send() before the next
//   all    start every send() at once, then wait for them all
//   lazy   as all, with linger.ms at 1000
//   flush  as lazy, but call flush() before waiting
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;
const [topic, count, mode] = process.argv.slice(2);
const n = Number(count);

const producer = new Kafka().producer({
  'bootstrap.servers': 'localhost:9092',
  'partitioner': 'murmur2_random',
  'linger.ms': mode === 'lazy' || mode === 'flush' ? 1000 : 5,
  'log_level': 4,
});
await producer.connect();

const start = performance.now();
if (mode === 'await') {
  for (let i = 0; i < n; i++) {
    await producer.send({ topic, messages: [{ key: `k${i}`, value: `record ${i}` }] });
  }
} else {
  const sends = [];
  for (let i = 0; i < n; i++) {
    sends.push(producer.send({ topic, messages: [{ key: `k${i}`, value: `record ${i}` }] }));
  }
  if (mode === 'flush') await producer.flush({ timeout: 5000 });
  await Promise.all(sends);
}
console.log(`${mode}: ${n} records in ${Math.round(performance.now() - start)} ms`);
await producer.disconnect();
EOF
```

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic paced --partitions 3
Created topic paced.

$ for mode in await all lazy flush; do node ~/lab/clients/pace.mts paced 200 $mode; done
await: 200 records in 1449 ms
all: 200 records in 10 ms
lazy: 200 records in 1006 ms
flush: 200 records in 15 ms
```

- **`await`**: each send waits for the one before. Every record waits up to `linger.ms` (5) for company that never comes, then a round trip: about 7 ms each, and 200 of them take well over a second.
- **`all`**: the 200 promises are made in a loop that never waits, so librdkafka has all the records at once, batches them per partition, and `Promise.all` waits for every report. Many times faster.
- **`lazy`**: the same with `linger.ms` at 1000: the batches wait the full second for more records. A large `linger.ms` buys bigger batches with latency.
- **`flush`**: the same, but **`producer.flush({ timeout: 5000 })`** tells librdkafka to send everything queued now, and resolves when it is all delivered, or rejects if 5 seconds pass first.

The documentation's advice follows: for throughput, start many sends and await them together, or flush; for the lowest latency per record, await each with `linger.ms` at 0 or 1. And keep the promises: a send whose promise nobody awaits still rejects when it fails, and Node ends the program on an unhandled rejection.

## When a send fails

Most failures never reach the program. librdkafka retries what it can, a broker that is briefly down, a leader that moved, a timeout, for as long as `message.timeout.ms` allows (300000, five minutes, also called `delivery.timeout.ms`), and with idempotence on, retries keep order and add no duplicates. What reaches `send()` as a rejection is a permanent error, such as a record larger than `message.max.bytes`, or a record that ran out of time, `ERR__MSG_TIMED_OUT` ([librdkafka INTRODUCTION.md](https://github.com/confluentinc/librdkafka/blob/v2.16.0/INTRODUCTION.md#message-reliability)). A rejected send means the record is not in Kafka: log it, retry it in the application or put it aside, but do not drop it silently. The fifth lesson takes errors apart.

One difference from KafkaJS: `acks`, `compression` and `timeout` belong to the producer's configuration, not to each `send()`. Passing them to `send()` throws, with a message pointing to the configuration ([MIGRATION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/MIGRATION.md#producer)).

## Where keys land

[[producer-basics]] showed that kcat, being librdkafka, hashes keys differently from the Java client. This client is librdkafka too, with a twist: the `kafkaJS` block sets the partitioner to `murmur2_random`, the Java-compatible hash, and librdkafka properties alone leave `consistent_random`, "CRC32 hash of key (Empty and NULL keys are randomly partitioned)" ([CONFIGURATION.md](https://github.com/confluentinc/librdkafka/blob/v2.16.0/CONFIGURATION.md)). The source is one line, in the function that turns a `kafkaJS` block into librdkafka properties: `rdKafkaConfig['partitioner'] = 'murmur2_random';` ([_producer.js](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/lib/kafkajs/_producer.js)).

A program that sends each line of its input as its own `send()`, so it can print each record's partition and offset, configured three ways:

```sh runnable
cat > ~/lab/clients/place.mts <<'EOF'
// place.mts TOPIC MODE: send each "key:value" line of standard input to TOPIC and
// print the partition and offset each record got. MODE chooses the configuration:
//   librdkafka      librdkafka's defaults, so its consistent_random partitioner
//   murmur2_random  librdkafka's names, with the Java-compatible partitioner
//   kafkajs         the KafkaJS-style kafkaJS block
import { readFileSync } from 'node:fs';
import kafka from '@confluentinc/kafka-javascript';

const { Kafka, logLevel } = kafka.KafkaJS;
const [topic, mode] = process.argv.slice(2);
const lines = readFileSync(0, 'utf8').trim().split('\n');

let producer;
if (mode === 'kafkajs') {
  producer = new Kafka({ kafkaJS: { brokers: ['localhost:9092'], logLevel: logLevel.WARN } }).producer();
} else {
  const config: Record<string, string | number> = { 'bootstrap.servers': 'localhost:9092', 'log_level': 4 };
  if (mode === 'murmur2_random') config['partitioner'] = 'murmur2_random';
  producer = new Kafka().producer(config);
}

await producer.connect();
const sends = lines.map((line) => {
  const [key, value] = line.split(':');
  return producer.send({ topic, messages: [{ key, value }] });
});
const reports = await Promise.all(sends);
reports.forEach(([report], i) => {
  console.log(`${lines[i].split(':')[0]} -> partition ${report.partition}, offset ${report.baseOffset}`);
});
await producer.disconnect();
EOF
```

- **`readFileSync(0, 'utf8')`** reads standard input, file descriptor 0, so the records come from a pipe.
- **`lines.map(...)`** starts one `send()` per line without waiting, and **`Promise.all`** waits for all of them; each resolves to an array of one report.
- The three modes differ only in the configuration.

Four topics of three partitions, the same five keys into each: first with the Java console producer, then with the program in each mode:

```console runnable
$ for t in placed-java placed-crc placed-murmur placed-kafkajs; do kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic $t --partitions 3; done
Created topic placed-java.
Created topic placed-crc.
Created topic placed-murmur.
Created topic placed-kafkajs.

$ printf '0:x\n1:x\n2:x\n3:x\n4:x\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic placed-java --reader-property parse.key=true --reader-property key.separator=:

$ printf '0:x\n1:x\n2:x\n3:x\n4:x\n' | node ~/lab/clients/place.mts placed-crc librdkafka
0 -> partition 2, offset 0
1 -> partition 2, offset 1
2 -> partition 1, offset 0
3 -> partition 1, offset 1
4 -> partition 1, offset 2

$ printf '0:x\n1:x\n2:x\n3:x\n4:x\n' | node ~/lab/clients/place.mts placed-murmur murmur2_random
0 -> partition 2, offset 0
1 -> partition 0, offset 0
2 -> partition 2, offset 1
3 -> partition 2, offset 2
4 -> partition 1, offset 0

$ printf '0:x\n1:x\n2:x\n3:x\n4:x\n' | node ~/lab/clients/place.mts placed-kafkajs kafkajs
0 -> partition 2, offset 0
1 -> partition 0, offset 0
2 -> partition 2, offset 1
3 -> partition 2, offset 2
4 -> partition 1, offset 0

$ kcat -b localhost:9092 -C -t placed-java -o beginning -e -q -f '%k -> partition %p, offset %o\n' | sort
0 -> partition 2, offset 0
1 -> partition 0, offset 0
2 -> partition 2, offset 1
3 -> partition 2, offset 2
4 -> partition 1, offset 0
```

The Java producer, `murmur2_random` and the `kafkaJS` block agree key for key. librdkafka's default put keys `1`, `2` and `3` elsewhere. Two services writing the same customer ids to one topic, one in Java and one in Node with default settings, would split each customer's events over two partitions, and a consumer could read them out of order.

The rule for any topic written by more than one program: set `partitioner` explicitly in every librdkafka-based producer, to `murmur2_random` when a Java client also writes. Do not rely on the presence or absence of a `kafkaJS` block to choose it for you.

```mistakes
- **Awaiting every `send()` in a loop.** Each record pays `linger.ms` and a round trip; start the sends together, or flush.
- **Leaving send promises unhandled.** A failed send rejects, and an unhandled rejection ends the program.
- **Passing `acks` or `compression` to `send()`.** In this client they are producer settings.
- **Reading `baseOffset` as each record's offset.** A report covers a partition; it is the first offset written there.
- **Relying on the default partitioner next to Java producers.** librdkafka's default is CRC32; set `partitioner: 'murmur2_random'`.
- **Setting `acks: 1` with `enable.idempotence`.** librdkafka refuses it at connect.
```

## Practice

```quiz
id: pr-reports
question: "One `send()` call sends five records: three land in partition 0 and two in partition 1. How many delivery reports does it resolve with?"
options:
  - Five, one per record
  - text: Two, one per partition, each with the first offset written there
    correct: true
  - One for the whole call
  - None; reports come as events
explain: The client groups the results by topic and partition.
```

```quiz
id: pr-await
question: Why is a loop that awaits each `send()` slow?
options:
  - Each send opens a new connection
  - text: Records in different awaited sends cannot share a batch, so each pays `linger.ms` and a round trip
    correct: true
  - Awaiting disables compression
  - librdkafka sends awaited records with `acks=all`
explain: Start the sends together and await them with `Promise.all`, or call `flush()`.
```

```quiz
id: pr-idem
question: "What does `enable.idempotence: true` set when you leave the related settings alone? Choose all that apply."
options:
  - text: "`acks` to all"
    correct: true
  - text: "`max.in.flight` to 5"
    correct: true
  - text: "`retries` to INT32_MAX"
    correct: true
  - "`linger.ms` to 0"
  - "`compression.codec` to zstd"
explain: Setting any of them incompatibly, such as acks=1, fails at connect.
```

```quiz
id: pr-partition-field
question: "A message has `key: 'acct-2'` and `partition: 0`. Where does it go?"
options:
  - Where acct-2 hashes
  - text: Partition 0; an explicit partition skips the partitioner
    correct: true
  - It is rejected for having both
  - To a random partition
explain: The key is still stored with the record.
```

```quiz
id: pr-flush
question: "A producer has `linger.ms` at 1000. The program starts 50 sends and wants them delivered now. What should it call?"
options:
  - "`disconnect()` and reconnect"
  - text: "`producer.flush({ timeout: 5000 })`, then await the sends"
    correct: true
  - "`send()` with `acks: 0`"
  - Nothing; awaiting the sends is enough to speed them up
explain: flush() sends everything queued without waiting for the linger to expire.
```

```task
id: pr-match-java
title: Land where Java puts them
goal: |
  The topic `accounts-java` was written by the Java console producer with the keys `alice`, `bob`, `carol`, `dave` and `erin`. Send the same five keys, each with the value `opened`, to the topic `accounts` (3 partitions) with `~/lab/clients/place.mts`, so that every key lands in the same partition number as in `accounts-java`.
folder: /home/learner/lab/clients
setup: |
  @include shared/kafka.sh
  @include shared/producers.sh
  stop_programs
  fresh_topic accounts-java 3
  fresh_topic accounts 3
  printf 'alice:opened\nbob:opened\ncarol:opened\ndave:opened\nerin:opened\n' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic accounts-java --reader-property parse.key=true --reader-property key.separator=: >/dev/null 2>&1
hints:
  - "`place.mts` reads `key:value` lines from standard input; its second argument picks the partitioner."
  - "The Java producer hashes keys with murmur2."
checks:
  - name: accounts holds the five keys, once each
    run: kcat -b localhost:9092 -C -t accounts -o beginning -e -q -f '%k\n' | sort | tr '\n' ' '
    expect: "alice bob carol dave erin"
    within: 20
  - name: every key is in the same partition as in accounts-java
    run: a=$(kcat -b localhost:9092 -C -t accounts -o beginning -e -q -f '%k %p\n' | sort); b=$(kcat -b localhost:9092 -C -t accounts-java -o beginning -e -q -f '%k %p\n' | sort); [ -n "$a" ] && [ "$a" = "$b" ] && echo same
    expect: same
solution: |
  printf 'alice:opened\nbob:opened\ncarol:opened\ndave:opened\nerin:opened\n' | node ~/lab/clients/place.mts accounts murmur2_random
```

```task
id: pr-audit
title: An idempotent, compressed producer
goal: |
  Write and run `/home/learner/lab/clients/audit.mts`: an idempotent producer (librdkafka properties, `log_level` 4) with `zstd` compression that sends five records, `event 1` to `event 5`, with no key, to partition 0 of the topic `audit`, each with the header `source` set to `audit-job`, in a single `send()`.
folder: /home/learner/lab/clients
setup: |
  @include shared/kafka.sh
  stop_programs
  fresh_topic audit 1
  mkdir -p /home/learner/lab/clients
  rm -f /home/learner/lab/clients/audit.mts
hints:
  - "`'enable.idempotence': true` and `'compression.codec': 'zstd'` in the producer's configuration."
  - "Each message: `{ value: 'event 1', partition: 0, headers: { source: 'audit-job' } }`."
checks:
  - name: audit holds five records, each with source=audit-job
    run: kcat -b localhost:9092 -C -t audit -o beginning -e -q -f '%h %s\n'
    expect: |
      source=audit-job event 1
      source=audit-job event 2
      source=audit-job event 3
      source=audit-job event 4
      source=audit-job event 5
    within: 20
  - name: the batch is compressed with zstd
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/audit-0/00000000000000000000.log | grep '^baseOffset' | grep -o 'compresscodec: [a-z0-9]*' | sort -u
    expect: "compresscodec: zstd"
  - name: the records carry a producer id, so the producer was idempotent
    run: |
      kafka-dump-log.sh --files /var/lib/kafka/data/audit-0/00000000000000000000.log | grep '^baseOffset' | grep -o 'producerId: [-0-9]*' | sort -u | grep -vq 'producerId: -1' && echo idempotent
    expect: idempotent
solution: |
  mkdir -p ~/lab/clients
  cat > ~/lab/clients/audit.mts <<'EOF'
  import kafka from '@confluentinc/kafka-javascript';

  const { Kafka } = kafka.KafkaJS;

  const producer = new Kafka().producer({
    'bootstrap.servers': 'localhost:9092',
    'enable.idempotence': true,
    'compression.codec': 'zstd',
    'log_level': 4,
  });
  await producer.connect();
  const messages = [1, 2, 3, 4, 5].map((i) => ({ value: `event ${i}`, partition: 0, headers: { source: 'audit-job' } }));
  await producer.send({ topic: 'audit', messages });
  await producer.disconnect();
  EOF
  node ~/lab/clients/audit.mts
```
