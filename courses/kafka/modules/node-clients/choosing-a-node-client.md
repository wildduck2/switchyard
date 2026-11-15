---
id: choosing-a-node-client
title: Choosing a Node client
summary: "Node has three Kafka clients worth knowing: Confluent's @confluentinc/kafka-javascript, built on the C library librdkafka; KafkaJS, written in JavaScript, with no release since 2023; and node-rdkafka, the librdkafka binding the Confluent client grew from. Check what the lab installed, send a record with the client's promisified API and with its callback API, see the two ways to configure the promisified one, and learn why librdkafka's settings are not quite the Java client's."
minutes: 35
objectives:
  - Compare `@confluentinc/kafka-javascript`, KafkaJS and node-rdkafka, and say which one to start a project with
  - Say what librdkafka is, what it does on its own threads, and which clients share it
  - Send a record with the promisified API and with the callback API, and read what each prints
  - Configure the promisified API with librdkafka names or with a `kafkaJS` block, and know what the block changes
  - Tell a Java client setting from a librdkafka one, and read the errors a misplaced name gives
sources:
  - title: "confluent-kafka-javascript 1.11.0: README"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/README.md
  - title: "confluent-kafka-javascript 1.11.0: INTRODUCTION.md"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md
  - title: "confluent-kafka-javascript 1.11.0: MIGRATION.md"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/MIGRATION.md
  - title: "librdkafka 2.16.0: CONFIGURATION.md"
    url: https://github.com/confluentinc/librdkafka/blob/v2.16.0/CONFIGURATION.md
  - title: "librdkafka 2.16.0: INTRODUCTION.md"
    url: https://github.com/confluentinc/librdkafka/blob/v2.16.0/INTRODUCTION.md
  - title: "Kafka APIs"
    url: https://kafka.apache.org/44/apis/
  - title: "Apache Kafka wiki: Clients"
    url: https://cwiki.apache.org/confluence/display/KAFKA/Clients
  - title: "KafkaJS"
    url: https://github.com/tulios/kafkajs
  - title: "node-rdkafka"
    url: https://github.com/Blizzard/node-rdkafka
  - title: "Node.js: modules, TypeScript"
    url: https://nodejs.org/api/typescript.html
resources:
  - title: "confluent-kafka-javascript examples"
    url: https://github.com/confluentinc/confluent-kafka-javascript/tree/v1.11.0/examples
    kind: reference
    note: Small programs for every part of both APIs, including the KafkaJS-style ones.
---

## Three clients

Apache Kafka maintains one client, the Java one: "only the Java clients are maintained as part of the main Kafka project, the others are available as independent open source projects" ([APIs](https://kafka.apache.org/44/apis/)). Every other language has clients written by someone else, and Node has three that matter:

| | `@confluentinc/kafka-javascript` | `kafkajs` | `node-rdkafka` |
| --- | --- | --- | --- |
| Written in | JavaScript over librdkafka (C), a native module | JavaScript only | JavaScript over librdkafka, a native module |
| Who | Confluent, with commercial support | its community, started by one author | Blizzard, open source |
| API | promisified, KafkaJS-compatible; and callback-based | promisified | callback- and stream-based |
| Latest | 1.11.0 (October 2026), librdkafka 2.16.0 | 2.2.4 (February 2023) | 3.6.1 on npm (December 2025) |
| New protocol features | as librdkafka adds them: the KIP-848 consumer protocol, for one | none since 2023 | as librdkafka adds them |

- **`@confluentinc/kafka-javascript`** is the one this course uses. Its README puts it as "based on node-rdkafka yet also API compatible with KafkaJS": the core is node-rdkafka's binding to librdkafka, and on top sits "a promisified API and a more idiomatic interface, similar to the one in KafkaJS, making it easy for developers to migrate" ([README](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/README.md)). Prebuilt binaries cover Linux (glibc and musl, on x64, arm64 and, since 1.11.0, s390x), macOS on Apple silicon and Windows x64, for Node 18 and 20 to 24, so `npm install` compiles nothing there.
- **KafkaJS** is pure JavaScript, needs no native code, and was for years the default choice for Node. Its last release, 2.2.4, came out in February 2023 and nothing has been pushed to its repository since August 2024 ([KafkaJS](https://github.com/tulios/kafkajs)). It is not deprecated or archived, and it still works for what it implemented, but it does not get Kafka's newer protocol features: no KIP-848 consumer protocol, no share groups. Existing KafkaJS code is what the Confluent client's `kafkaJS` mode is for.
- **node-rdkafka** binds librdkafka with an event-emitter API. It is still released, and the Confluent client keeps its API as the "callback-based API": code written for node-rdkafka 2.18.0 or earlier moves over by changing the import, while later node-rdkafka releases have diverged from it ([MIGRATION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/MIGRATION.md#node-rdkafka)).

For a new project on Node, start with `@confluentinc/kafka-javascript` and its promisified API: maintained, current with the protocol, and fast, because the hard parts run in C. The price is a native module, which matters only where prebuilt binaries do not exist. [[other-clients]] tours the Java, Python and Go clients and kcat.

## librdkafka

**librdkafka** is "the Apache Kafka C/C++ client library" ([librdkafka INTRODUCTION.md](https://github.com/confluentinc/librdkafka/blob/v2.16.0/INTRODUCTION.md)), maintained by Confluent. It is underneath Confluent's Python, Go and .NET clients, this Node client, and kcat, which this course has used since [[first-steps]]. So everything in this module about settings and their defaults is also true of kcat, and of a Python or Go service on the same cluster.

What it does for a Node program, on threads of its own outside the JavaScript event loop:

- keeps one connection per broker, with a thread for each, and a main thread for timers and the consumer group;
- queues produced records per partition, batches them by `linger.ms` and `batch.size`, compresses them, sends them, and retries what failed;
- fetches records ahead of the consumer and keeps them in a local queue;
- runs the group protocol: joining, heartbeats, assignment, commits.

The JavaScript side hands records to librdkafka and is told what happened through events. A `send()` that resolves means librdkafka got the broker's acknowledgement; until then the record waits in librdkafka's memory, not Node's.

## What the lab has

Each lesson starts with an empty `~/lab`. The `typescript` add-on installs Node 24, and `typescript-kafka` installs the client and links it into `~/node_modules`, so a file anywhere under your home can import it:

```console runnable
$ node --version
v24.22.2

$ ls -l ~/node_modules/@confluentinc
total 8
lrwxrwxrwx 1 learner learner 69 Nov 14 23:53 kafka-javascript -> /usr/local/lib/kafka-apps/node_modules/@confluentinc/kafka-javascript
lrwxrwxrwx 1 learner learner 67 Nov 14 23:53 schemaregistry -> /usr/local/lib/kafka-apps/node_modules/@confluentinc/schemaregistry

$ cd ~ && node -e "const k = require('@confluentinc/kafka-javascript'); console.log(k.librdkafkaVersion); console.log(k.features.join(' '))"
2.16.0
gzip snappy ssl sasl regex lz4 sasl_plain sasl_scram plugins zstd sasl_oauthbearer http oidc
```

- **`node -e`** runs the quoted JavaScript. `require` finds the package by walking up from the current directory to `~/node_modules`, which is why it runs from `~`.
- **`librdkafkaVersion`** is the C library inside the prebuilt binary: 2.16.0, as the README's version table says for 1.11.0.
- **`features`** is what that build of librdkafka can do: the compression codecs (`gzip`, `snappy`, `lz4`, `zstd`), TLS (`ssl`) and the SASL mechanisms for [[security]], plus regex subscriptions (`regex`), plugin loading (`plugins`), and the HTTP client and OIDC support (`http`, `oidc`) that fetch OAUTHBEARER tokens from an identity provider. These are the strings to include in a bug report.
- **`ls -l`** shows the two links the add-on made in `~/node_modules`, to the client and to Confluent's schema registry package, which [[serialization-and-schemas]] uses.

Node runs TypeScript files directly: it strips the types and runs what is left ([Node.js TypeScript](https://nodejs.org/api/typescript.html)). That works for types, interfaces and `as` casts, which are all this module uses; features that need code generated, such as `enum`, fail unless Node runs with `--experimental-transform-types` or a compiler builds the file first. Node checks no types at all. The programs are `.mts` files, which Node always treats as ES modules, so `import` and top-level `await` work, as in [[serialization-and-schemas]].

## The promisified API

A topic, and a folder for this module's programs:

```sh runnable
mkdir -p ~/lab/clients
kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic hello --partitions 1
```

The smallest producer:

```sh runnable
cat > ~/lab/clients/hello.mts <<'EOF'
// hello.mts: send one record to the topic hello with the promisified API
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;

const producer = new Kafka().producer({ 'bootstrap.servers': 'localhost:9092' });
await producer.connect();
const reports = await producer.send({
  topic: 'hello',
  messages: [{ key: 'k1', value: 'hello from the promisified API' }],
});
console.log(reports);
await producer.disconnect();
EOF
```

- **`import kafka from '@confluentinc/kafka-javascript'`**: the package is CommonJS, so an ES module imports it whole. **`kafka.KafkaJS`** holds the promisified API: `Kafka`, the error classes, `ErrorCodes`, `logLevel` and more.
- **`new Kafka()`** makes a factory; **`.producer({...})`** a producer. The configuration is an object of **librdkafka properties**, named as in librdkafka's [CONFIGURATION.md](https://github.com/confluentinc/librdkafka/blob/v2.16.0/CONFIGURATION.md): `'bootstrap.servers'` is the list of brokers to start from, the same name and meaning as in Java.
- **`await producer.connect()`** creates the librdkafka client and waits until it has reached a broker and read the cluster's metadata. Nothing can be sent before it resolves.
- **`producer.send({ topic, messages })`** queues the messages and returns a promise that resolves with the **delivery reports**, once the broker has acknowledged every message in the call. A message is an object with a `value`, a string or a `Buffer`, and optionally a `key`, `partition`, `headers` and `timestamp`; [the next lesson](producing) covers each.
- **`await producer.disconnect()`** flushes whatever is still queued, then closes the connections. A program that ends without it can lose queued records.

```console runnable
$ node ~/lab/clients/hello.mts
{
  message: 'Producer connected',
  name: 'rdkafka#producer-1',
  fac: 'BINDING',
  timestamp: 1794710522660
}
[
  {
    topicName: 'hello',
    partition: 0,
    errorCode: 0,
    baseOffset: '0',
    logAppendTime: '-1',
    logStartOffset: '0'
  }
]
{
  message: 'Producer disconnected',
  name: 'rdkafka#producer-1',
  fac: 'BINDING',
  timestamp: 1794710522685
}
```

The array in the middle is what `send()` returned. **`topicName`** and **`partition`** say where the record went, **`baseOffset`** the offset it got: 0, the first record of the partition. `errorCode` is always 0 in a report, since a failed message rejects the promise instead; `logAppendTime` and `logStartOffset` exist for compatibility with KafkaJS and are fixed at `-1` and `0` in this client.

The two objects around it, each printed over several lines, come from the client's **built-in logger**, which prints to the console at level INFO by default: `message` is the text, **`name`** the librdkafka client's name (its `client.id`, `rdkafka` by default, then the client type and a number), **`fac`** the facility that logged it (`BINDING` is the JavaScript layer; librdkafka's own messages have facilities such as `BROKER` or `CGRP`), and `timestamp` the time in milliseconds. The rest of this module's programs set `'log_level': 4`, librdkafka's syslog level for warnings, which also sets the built-in logger to WARN, so a program prints only what it prints itself and anything that goes wrong. The fifth lesson of this module comes back to logging.

## The callback API

The same package also exports node-rdkafka's API, at its top level:

```sh runnable
cat > ~/lab/clients/hello-callback.mts <<'EOF'
// hello-callback.mts: send one record to the topic hello with the callback API
import kafka from '@confluentinc/kafka-javascript';

const producer = new kafka.Producer({
  'bootstrap.servers': 'localhost:9092',
  'dr_cb': true,
});

producer.on('ready', () => {
  producer.produce('hello', null, Buffer.from('hello from the callback API'), 'k2');
});
producer.on('delivery-report', (err, report) => {
  if (err) console.error(`failed: ${err.message}`);
  else console.log(`delivered to ${report.topic} partition ${report.partition} offset ${report.offset}`);
  producer.disconnect();
});
producer.on('event.error', (err) => {
  console.error(`error: ${err.message}`);
  process.exit(1);
});
producer.setPollInterval(100);
producer.connect();
EOF
```

- **`new kafka.Producer({...})`**: the callback API's producer, configured with the same librdkafka properties. **`'dr_cb': true`** asks for delivery reports, which this API delivers as events.
- **`producer.on('ready', ...)`** runs once `connect()` has reached the cluster. **`produce(topic, partition, value, key)`** hands one record to librdkafka and returns at once: `null` for the partition means "let the partitioner choose", the value must be a `Buffer`, the key may be a string.
- **`'delivery-report'`** fires for each record when the broker acknowledges it, or when librdkafka gives up on it; `err` is set in the second case.
- **`setPollInterval(100)`**: delivery reports and other events wait in a librdkafka queue until someone polls it. This polls every 100 ms. Without it the program would never hear back.
- **`'event.error'`** carries errors that are not tied to one record, such as a broker that cannot be reached.

```console runnable
$ node ~/lab/clients/hello-callback.mts
delivered to hello partition 0 offset 1

$ kcat -b localhost:9092 -C -t hello -o beginning -e -q -f '%o %k %s\n'
0 k1 hello from the promisified API
1 k2 hello from the callback API
```

Both programs wrote to the same partition; kcat's `-f '%o %k %s\n'` prints each record's offset, key and value. The program ends by itself once `disconnect()` has closed the client, and prints no log lines: the callback API has no built-in logger, and emits librdkafka's logs as `event.log` events, which print nothing unless the program listens for them.

Which to use: the promisified API for new code. The callback API exists so node-rdkafka programs keep working, and for the few things only it offers, such as a producer as a writable stream ([INTRODUCTION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md#callback-based-api)). The rest of this module is the promisified API.

## The kafkaJS block

The promisified API takes its configuration two ways. The first is the one above: librdkafka properties. The second is a **`kafkaJS` block** with KafkaJS's names, so that KafkaJS code moves over by wrapping its configuration and changing the import ([MIGRATION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/MIGRATION.md#kafkajs)):

```sh runnable
cat > ~/lab/clients/hello-kafkajs.mts <<'EOF'
// hello-kafkajs.mts: hello.mts with the KafkaJS-style configuration block
import kafka from '@confluentinc/kafka-javascript';

const { Kafka, logLevel } = kafka.KafkaJS;

const producer = new Kafka({
  kafkaJS: { brokers: ['localhost:9092'], clientId: 'hello-app', logLevel: logLevel.WARN },
}).producer();
await producer.connect();
const [report] = await producer.send({
  topic: 'hello',
  messages: [{ key: 'k3', value: 'hello from the kafkaJS block' }],
});
console.log(`partition ${report.partition}, offset ${report.baseOffset}`);
await producer.disconnect();
EOF
```

```console runnable
$ node ~/lab/clients/hello-kafkajs.mts
partition 0, offset 2
```

- **`brokers`** is KafkaJS's name for `bootstrap.servers`, **`clientId`** for `client.id`, **`logLevel`** sets both the logger and librdkafka's `log_level`; `logLevel.WARN` hides the INFO lines.
- The block can sit on `new Kafka({ kafkaJS: ... })`, where it applies to every client the factory makes, or on `.producer({ kafkaJS: ... })`, which adds to it. librdkafka properties may sit beside it, outside the block.

The block does more than rename. The INTRODUCTION says it "should only be used if you're migrating from KafkaJS", because with it the client switches to **KafkaJS's defaults** where they differ from librdkafka's. From the producer and consumer source ([_producer.js](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/lib/kafkajs/_producer.js), [_consumer.js](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/lib/kafkajs/_consumer.js)):

| Setting | librdkafka properties only | with a `kafkaJS` block |
| --- | --- | --- |
| `partitioner` | `consistent_random` (CRC32 of the key) | `murmur2_random`, the Java client's hash |
| `retries` (producer) | 2147483647 | 5 |
| `socket.timeout.ms` | 60000 | 30000 |
| `partition.assignment.strategy` (consumer) | `range,roundrobin` | `roundrobin` |
| `session.timeout.ms` (consumer) | 45000 | 30000 |
| built-in logger | INFO | INFO, or `logLevel` |

The partitioner row is the one that changes where data goes: the same key lands in a different partition depending on whether the program has a `kafkaJS` block. The next lesson shows it with kcat.

## Names in the wrong place

Mixing the two styles has rules: KafkaJS names go inside the block, librdkafka names outside. And librdkafka's names are its own, not the Java client's. Both mistakes fail loudly:

```sh runnable
cat > ~/lab/clients/mixed.mts <<'EOF'
// mixed.mts: two configurations that put a name in the wrong place
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;

// a KafkaJS name outside the kafkaJS block
try {
  new Kafka({ brokers: ['localhost:9092'] });
} catch (e) {
  console.log(`1: ${(e as Error).message.split('\n')[0]}`);
}

// a Java client name that librdkafka does not have
const producer = new Kafka().producer({
  'bootstrap.servers': 'localhost:9092',
  'max.request.size': 2097152,
});
try {
  await producer.connect();
  console.log('2: connected');
  await producer.disconnect();
} catch (e) {
  console.log(`2: ${(e as Error).message}`);
}
EOF
```

```console runnable
$ node ~/lab/clients/mixed.mts
1: The 'brokers' property seems to be a KafkaJS property in the main config block.It must be moved to the kafkaJS block.
2: No such configuration property: "max.request.size"
```

- **1**: `new Kafka()` checks its keys at once and throws, with a before-and-after example in the rest of the message (the program prints only the first line; the missing space is the library's).
- **2**: `max.request.size` is the Java producer's limit on a request. librdkafka has no such property; its nearest is `message.max.bytes`. librdkafka checks the configuration when the client is created, during `connect()`, and refuses any name it does not know. The message is librdkafka's own, with no prefix added.

Most names are shared, because librdkafka copied Java's where it could: `bootstrap.servers`, `client.id`, `acks`, `linger.ms`, `batch.size`, `enable.idempotence`, `group.id`, `auto.offset.reset`, `enable.auto.commit`, `session.timeout.ms`, `isolation.level`. Several are **aliases** of librdkafka's older names, listed as "Alias for" in CONFIGURATION.md: `linger.ms` for `queue.buffering.max.ms`, `acks` for `request.required.acks`, `retries` for `message.send.max.retries`, `compression.type` for `compression.codec`. And some are librdkafka's alone, such as `batch.num.messages`, `queue.buffering.max.messages`, `debug` and `partitioner`. Java's `key.serializer` and `value.serializer` have no counterpart at all: librdkafka moves bytes, and a Node program turns its values into strings or `Buffer`s itself, or uses the registry serializers of [[serialization-and-schemas]].

```mistakes
- **Starting a new project on KafkaJS.** It works, but it has had no release since 2023 and lacks the KIP-848 protocol and share groups.
- **Using the `kafkaJS` block in new code.** It exists for migrations and changes defaults, the partitioner among them. Use librdkafka properties.
- **Copying Java client settings into a librdkafka configuration.** Names such as `max.request.size` or `buffer.memory` do not exist there, and `max.poll.records` exists only for share consumers; check CONFIGURATION.md.
- **Ending a program without `disconnect()`.** Records still queued in librdkafka are lost.
- **Using the callback API without polling.** Delivery reports never arrive; set a poll interval.
```

## Practice

```quiz
id: nc-which
question: You start a new Node service that uses Kafka. Which client and API does this module recommend?
options:
  - KafkaJS, because it needs no native code
  - node-rdkafka with its stream API
  - text: "`@confluentinc/kafka-javascript` with its promisified API and librdkafka properties"
    correct: true
  - "`@confluentinc/kafka-javascript` with a `kafkaJS` block"
explain: The kafkaJS block is for migrating KafkaJS code; it changes defaults such as the partitioner.
```

```quiz
id: nc-librdkafka
question: Which of these use librdkafka underneath? Choose all that apply.
options:
  - text: kcat
    correct: true
  - text: "`@confluentinc/kafka-javascript`"
    correct: true
  - text: confluent-kafka-python
    correct: true
  - KafkaJS
  - The Java client
explain: KafkaJS is pure JavaScript, and the Java client is Kafka's own implementation.
```

```quiz
id: nc-send-resolves
question: When does the promise returned by `producer.send()` resolve?
options:
  - As soon as the record is in librdkafka's queue
  - text: When the broker has acknowledged every message in that call
    correct: true
  - When a consumer has read the record
  - When `disconnect()` is called
explain: It resolves with the delivery reports, and rejects if a message fails.
```

```quiz
id: nc-kafkajs-partitioner
question: Two producers send the same keys. One has a `kafkaJS` block, the other only librdkafka properties. Why can their records land in different partitions?
options:
  - The kafkaJS block disables keys
  - text: The kafkaJS block sets the partitioner to `murmur2_random`; without it librdkafka uses `consistent_random`, a CRC32 hash
    correct: true
  - The broker hashes the keys differently per client
  - They cannot; keys always land in the same partition
explain: Set `partitioner` explicitly so every program on a topic agrees.
```

```quiz
id: nc-max-request
question: "A program passes `'max.request.size': 2097152` to the producer. What happens?"
options:
  - The producer sends requests of up to 2 MiB
  - The setting is ignored
  - text: "`connect()` fails: librdkafka has no property of that name"
    correct: true
  - The broker rejects the first request
explain: That is a Java client setting; librdkafka's nearest is `message.max.bytes`.
```

```task
id: nc-first-record
title: A first record from TypeScript
goal: |
  Write a program `/home/learner/lab/clients/greet.mts` that uses the promisified API with librdkafka properties to send one record with the key `ada` and the value `hello, kafka` to the topic `greetings`, prints the delivery report's `baseOffset`, and disconnects. Run it once.
folder: /home/learner/lab/clients
setup: |
  @include shared/kafka.sh
  stop_programs
  fresh_topic greetings 1
  mkdir -p /home/learner/lab/clients
  rm -f /home/learner/lab/clients/greet.mts
hints:
  - "Start from `hello.mts` in this lesson: `new Kafka().producer({ 'bootstrap.servers': 'localhost:9092' })`."
  - "`send()` resolves with an array; the first report's `baseOffset` is the offset."
checks:
  - name: greet.mts exists and uses the promisified API
    run: grep -c 'KafkaJS' /home/learner/lab/clients/greet.mts | grep -q '[1-9]' && echo yes
    expect: "yes"
  - name: greetings holds one record, ada = hello, kafka
    run: kcat -b localhost:9092 -C -t greetings -o beginning -e -q -f '%k=%s\n'
    expect: "ada=hello, kafka"
    within: 20
solution: |
  mkdir -p ~/lab/clients
  cat > ~/lab/clients/greet.mts <<'EOF'
  import kafka from '@confluentinc/kafka-javascript';

  const { Kafka } = kafka.KafkaJS;

  const producer = new Kafka().producer({ 'bootstrap.servers': 'localhost:9092', 'log_level': 4 });
  await producer.connect();
  const [report] = await producer.send({ topic: 'greetings', messages: [{ key: 'ada', value: 'hello, kafka' }] });
  console.log(report.baseOffset);
  await producer.disconnect();
  EOF
  node ~/lab/clients/greet.mts
```

```task
id: nc-migrate
title: Move a KafkaJS configuration
goal: |
  `/home/learner/lab/clients/legacy.mts` was written for KafkaJS and fails with this client: it passes `brokers` and `clientId` at the top level of `new Kafka()`. Fix it so it runs, keeping the KafkaJS-style names, then run it. It sends one record to the topic `legacy` and prints its partition.
folder: /home/learner/lab/clients
setup: |
  @include shared/kafka.sh
  stop_programs
  fresh_topic legacy 1
  mkdir -p /home/learner/lab/clients
  cat > /home/learner/lab/clients/legacy.mts <<'EOF'
  import kafka from '@confluentinc/kafka-javascript';

  const { Kafka, logLevel } = kafka.KafkaJS;

  const client = new Kafka({ brokers: ['localhost:9092'], clientId: 'legacy-app', logLevel: logLevel.WARN });
  const producer = client.producer();
  await producer.connect();
  const [report] = await producer.send({ topic: 'legacy', messages: [{ key: 'old', value: 'still works' }] });
  console.log(`partition ${report.partition}`);
  await producer.disconnect();
  EOF
hints:
  - "The names go inside a `kafkaJS` block: `new Kafka({ kafkaJS: { brokers: [...], ... } })`."
checks:
  - name: legacy.mts uses a kafkaJS block
    run: |
      grep -c 'kafkaJS: *{' /home/learner/lab/clients/legacy.mts | grep -q '[1-9]' && echo yes
    expect: "yes"
  - name: legacy holds the record old = still works
    run: kcat -b localhost:9092 -C -t legacy -o beginning -e -q -f '%k=%s\n' | tail -1
    expect: "old=still works"
    within: 20
solution: |
  cat > ~/lab/clients/legacy.mts <<'EOF'
  import kafka from '@confluentinc/kafka-javascript';

  const { Kafka, logLevel } = kafka.KafkaJS;

  const client = new Kafka({ kafkaJS: { brokers: ['localhost:9092'], clientId: 'legacy-app', logLevel: logLevel.WARN } });
  const producer = client.producer();
  await producer.connect();
  const [report] = await producer.send({ topic: 'legacy', messages: [{ key: 'old', value: 'still works' }] });
  console.log(`partition ${report.partition}`);
  await producer.disconnect();
  EOF
  node ~/lab/clients/legacy.mts
```
