---
id: admin-and-errors
title: The admin client, errors and logs
summary: "The admin client does from code what kafka-topics.sh and kafka-consumer-groups.sh do from a shell: create, describe and delete topics, list and describe groups, fetch their offsets. Then what goes wrong: KafkaJSError and its code, type, retriable and fatal fields, librdkafka's error codes, negative for the client's own and positive for the broker's, which errors librdkafka retries for you, and how to see inside with a custom logger and the debug contexts."
minutes: 40
objectives:
  - Create topics with partitions, replication and configs, list them, read their metadata and offsets, and delete them from code
  - List and describe groups, read members and assignments, and fetch committed offsets with the admin client
  - Read a `KafkaJSError`'s `code`, `type`, `retriable` and `fatal`, and compare codes with `ErrorCodes`
  - Tell librdkafka's local errors from broker errors, and say which errors reach the program at all
  - Turn on librdkafka's debug contexts, such as `broker,topic`, and route the logs through a custom logger
sources:
  - title: "confluent-kafka-javascript 1.11.0: INTRODUCTION.md, admin client, error handling and logging"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md
  - title: "confluent-kafka-javascript 1.11.0: MIGRATION.md, admin client and error handling"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/MIGRATION.md
  - title: "confluent-kafka-javascript 1.11.0: lib/kafkajs/_admin.js"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/lib/kafkajs/_admin.js
  - title: "confluent-kafka-javascript 1.11.0: lib/kafkajs/_error.js"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/lib/kafkajs/_error.js
  - title: "librdkafka 2.16.0: INTRODUCTION.md, logging and debug contexts"
    url: https://github.com/confluentinc/librdkafka/blob/v2.16.0/INTRODUCTION.md
  - title: "librdkafka 2.16.0: CONFIGURATION.md"
    url: https://github.com/confluentinc/librdkafka/blob/v2.16.0/CONFIGURATION.md
---

## The admin client

`new Kafka().admin({...})` makes an admin client, configured like the others; `producer.dependentAdmin()` makes one that shares a producer's or consumer's connections instead of opening its own ([INTRODUCTION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md#admin-client)). Applications use it to create the topics they need at start-up, to check a topic's partition count, or to report a group's lag. A tour of the topic calls:

```sh runnable
mkdir -p ~/lab/clients
```

```sh runnable
cat > ~/lab/clients/topics.mts <<'EOF'
// topics.mts: create, list, describe and delete topics with the admin client
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;

const admin = new Kafka().admin({ 'bootstrap.servers': 'localhost:9092', 'log_level': 4 });
await admin.connect();

const created = await admin.createTopics({
  topics: [
    {
      topic: 'stock',
      numPartitions: 3,
      replicationFactor: 1,
      configEntries: [{ name: 'retention.ms', value: '86400000' }],
    },
    { topic: 'stock-audit', numPartitions: 1 },
  ],
});
console.log(`created: ${created}`);
console.log(`created again: ${await admin.createTopics({ topics: [{ topic: 'stock', numPartitions: 3 }] })}`);

const names = await admin.listTopics();
console.log(`topics: ${names.filter((t) => t.startsWith('stock')).sort().join(' ')}`);

const [meta] = await admin.fetchTopicMetadata({ topics: ['stock'] });
for (const p of meta.partitions) {
  console.log(`stock-${p.partitionId}: leader ${p.leader}, replicas ${p.replicas.join(',')}, isr ${p.isr.join(',')}`);
}

const offsets = await admin.fetchTopicOffsets('stock');
console.log(`offsets: ${offsets.map((o) => `${o.partition}:${o.low}-${o.high}`).join(' ')}`);

await admin.deleteTopics({ topics: ['stock-audit'] });
console.log('deleted stock-audit');
await admin.disconnect();
EOF
```

- **`createTopics({ topics })`** takes, per topic, **`topic`**, **`numPartitions`**, **`replicationFactor`** (both default to the broker's `num.partitions` and `default.replication.factor` when left out, as `-1`) and **`configEntries`**, a list of `{ name, value }` topic configs with string values. It resolves **`true`** if it created them all and **`false`** if any already existed; any other failure rejects. `validateOnly`, `waitForLeaders` and `replicaAssignment` are not supported yet ([MIGRATION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/MIGRATION.md#admin-client)).
- **`listTopics()`** resolves with every topic name, internal ones included, hence the filter.
- **`fetchTopicMetadata({ topics })`** resolves with each topic's `name`, `topicId`, `isInternal` and `partitions`, each with **`partitionId`**, **`leader`**, **`replicas`** and **`isr`** as broker ids, and `leaderNode`, `replicaNodes` and `isrNodes` with hosts and ports. Without `topics` it lists every topic and describes them all, which the migration guide calls not advisable.
- **`fetchTopicOffsets(topic)`** resolves with each partition's **`low`** (the first offset still stored) and **`high`** (the next offset to be written), and `offset`, equal to `high`.
- **`deleteTopics({ topics })`** deletes and resolves when the controller has accepted it.

```console runnable
$ node ~/lab/clients/topics.mts
created: true
created again: false
topics: stock
stock-0: leader 1, replicas 1, isr 1
stock-1: leader 1, replicas 1, isr 1
stock-2: leader 1, replicas 1, isr 1
offsets: 0:0-0 1:0-0 2:0-0
deleted stock-audit

$ kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic stock | head -1
Topic: stock	TopicId: eJ4JfW5uTe2SRWFQSSXHKg	PartitionCount: 3	ReplicationFactor: 1	Configs: min.insync.replicas=1,retention.ms=86400000
```

The second `createTopics` for `stock` resolved `false` rather than throwing: creating what exists is not an error here, which makes start-up code that creates its topics safe to run on every start. `stock-audit` is still in the list because the program deletes it only after listing. Every partition is led by broker 1, the only one, and the topic carries the `retention.ms` given in `configEntries`: one day. `min.insync.replicas=1` is the cluster-wide setting every topic on this node shows.

## Groups from code

Four records on `stock`, a console consumer that reads them in the group `restockers` and exits, and then a second one left running in the background, so the group has a live member to describe:

```console runnable
$ printf 'alice:5\nbob:2\ncarol:7\ndave:1\n' | kcat -b localhost:9092 -P -t stock -K: -X partitioner=murmur2_random

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic stock --group restockers --from-beginning --max-messages 4 --timeout-ms 30000 2>/dev/null | sort
1
2
5
7

$ kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic stock --group restockers --timeout-ms 30000 > /dev/null 2>&1 &

$ i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group restockers --state 2>/dev/null | grep -Eq 'Stable +1$' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done
```

The console consumer's `2>/dev/null` hides, among other things, the notice every console consumer prints first, that "The consumer rebalance protocol (KIP-848) is production-ready! Set group.protocol=consumer to try it out": the console consumer still uses the classic protocol by default ([[rebalancing]]). It also hides the `TimeoutException` the tool logs when `--timeout-ms` ends a read, which is how it stops, not a failure. The `until` loop gives up after 60 tries, so a member that never joins cannot hang the lab. Now the group calls:

```sh runnable
cat > ~/lab/clients/groups.mts <<'EOF'
// groups.mts GROUP: list the cluster's groups, describe GROUP, and fetch its committed offsets
import kafka from '@confluentinc/kafka-javascript';

const { Kafka, ConsumerGroupStates, ConsumerGroupTypes } = kafka.KafkaJS;
const [group] = process.argv.slice(2);
// the client returns states and types as numbers; this turns one back into its name
const nameOf = (names: Record<string, number>, value: number) =>
  Object.keys(names).find((k) => names[k] === value);

const admin = new Kafka().admin({ 'bootstrap.servers': 'localhost:9092', 'log_level': 4 });
await admin.connect();

const { groups } = await admin.listGroups();
for (const g of groups) {
  console.log(`listed ${g.groupId}: ${nameOf(ConsumerGroupStates, g.state)}, ${nameOf(ConsumerGroupTypes, g.type)}`);
}

const { groups: [d] } = await admin.describeGroups([group]);
console.log(`${d.groupId}: ${nameOf(ConsumerGroupStates, d.state)}, assignor ${d.partitionAssignor || '-'}, coordinator ${d.coordinator.host}:${d.coordinator.port} (node ${d.coordinator.id})`);
for (const m of d.members) {
  const owned = m.assignment.topicPartitions.map((tp) => `${tp.topic}-${tp.partition}`).join(' ');
  console.log(`  member ${m.clientId} on ${m.clientHost}: ${owned}`);
}

for (const t of await admin.fetchOffsets({ groupId: group })) {
  console.log(`committed ${t.topic}: ${t.partitions.map((p) => `${p.partition}=${p.offset}`).join(' ')}`);
}
await admin.disconnect();
EOF
```

- **`listGroups()`** resolves with `{ groups, errors }`; each group has `groupId`, `protocolType`, `isSimpleConsumerGroup`, and **`state`** and **`type`** as numbers. `ConsumerGroupStates` (`STABLE` is 3, `EMPTY` 5, and so on) and `ConsumerGroupTypes` (`CONSUMER` 1, `CLASSIC` 2) map them, and `nameOf` maps them back. `listGroups({ matchConsumerGroupStates: [...] })` filters on the broker.
- **`describeGroups([group])`** resolves with `{ groups }`, each with its **`state`**, **`partitionAssignor`**, **`coordinator`** (the broker that runs the group, `id`, `host` and `port`) and **`members`**, each with `memberId`, `clientId`, `clientHost` and an **`assignment`** whose `topicPartitions` list what it owns.
- **`fetchOffsets({ groupId })`** resolves with the committed offsets, per topic, each partition with its `offset` as a string. Without `topics` it returns every partition the group has a commit for, in the order the broker sends them; `topics: ['stock']` would narrow it.

```console runnable
$ node ~/lab/clients/groups.mts restockers
listed restockers: STABLE, CLASSIC
restockers: STABLE, assignor range, coordinator localhost:9092 (node 1)
  member console-consumer on /127.0.0.1: stock-0 stock-1 stock-2
committed stock: 2=1 0=2 1=1
```

`restockers` is the only group on this node, so `listGroups` lists just it. The same facts as `kafka-consumer-groups.sh --describe --group restockers --members` and `--offsets`: one member, the console consumer, on `/127.0.0.1`, holding all three partitions by the `range` assignor; and the commits, listed in the broker's order, 2 for partition 0, 1 for partition 1 and 1 for partition 2, which are the ends of the partitions: `alice` and `bob` in partition 0, `dave` in 1, `carol` in 2. Lag is what remains: `fetchTopicOffsets` gives the ends, `fetchOffsets` the commits, and the difference per partition is the lag that [[monitoring]] alerts on.

The admin client also has **`deleteGroups([ids])`**, which fails for a group that still has members, **`deleteTopicRecords({ topic, partitions })`**, the `kafka-delete-records.sh` of code ([[retention-and-tiered-storage]]), and **`fetchTopicOffsetsByTimestamp(topic, ms)`**. Let the background consumer finish on its own; it stops after 30 seconds without records.

## What an error carries

Methods of the promisified API reject with a **`KafkaJSError`**, or one of its subclasses. Its fields ([_error.js](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/lib/kafkajs/_error.js)):

| Field | Meaning |
| --- | --- |
| `name` | the class: `KafkaJSError`, `KafkaJSProtocolError`, `KafkaJSConnectionError`, `KafkaJSTimeout`, `KafkaJSCreateTopicError`, ... |
| `message` | librdkafka's or the broker's text |
| `code` | a number from `ErrorCodes`, librdkafka's error codes |
| `type` | the name of that code, such as `ERR_INVALID_REPLICATION_FACTOR` |
| `fatal` | the client is unusable and must be replaced; rare, with idempotent or transactional producers and static membership |
| `retriable` | for a transactional producer, the operation may be retried |
| `abortable` | for a transactional producer, the transaction must be aborted |

The guide's advice is to branch on **`code`**, compared with `ErrorCodes`, rather than on the class: "Methods from the library throw `KafkaJSError`s when they encounter a problem. Each error object contains a `code` property, which should be compared against the `ErrorCodes` object exported by the library" ([INTRODUCTION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md#error-handling)). Many of KafkaJS's error classes were removed, because librdkafka handles the situations they described ([MIGRATION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/MIGRATION.md#error-handling)).

The codes have two ranges. **Negative codes**, written with two underscores, are **local**: librdkafka's own, such as `ERR__TRANSPORT` (-195, a connection failed), `ERR__MSG_TIMED_OUT` (-192, a record ran out of `message.timeout.ms`), `ERR__ALL_BROKERS_DOWN` (-187), `ERR__TIMED_OUT` (-185) and `ERR__QUEUE_FULL` (-184, the producer's queue is full). **Positive codes** are the **broker's**, the Kafka protocol's error codes: `ERR_UNKNOWN_TOPIC_OR_PART` (3), `ERR_MSG_SIZE_TOO_LARGE` (10), `ERR_NOT_ENOUGH_REPLICAS` (19), `ERR_TOPIC_ALREADY_EXISTS` (36), `ERR_INVALID_REPLICATION_FACTOR` (38), `ERR_NON_EMPTY_GROUP` (68), `ERR_GROUP_ID_NOT_FOUND` (69). When the client wraps an error, a positive code becomes a `KafkaJSProtocolError` or one of its subclasses, such as `KafkaJSCreateTopicError`.

Three failures, and what each throws:

```sh runnable
cat > ~/lab/clients/errors.mts <<'EOF'
// errors.mts: three failures, and the fields of what each one throws
import kafka from '@confluentinc/kafka-javascript';

const { Kafka, isKafkaJSError, ErrorCodes, logLevel } = kafka.KafkaJS;

function show(label: string, e: any) {
  console.log(`${label}: ${e.constructor.name}, isKafkaJSError ${isKafkaJSError(e)}`);
  console.log(`   code ${e.code}, type ${e.type}, retriable ${e.retriable}, fatal ${e.fatal}`);
  console.log(`   message: ${e.message}`);
}

// 1. a request the broker refuses
const admin = new Kafka().admin({ 'bootstrap.servers': 'localhost:9092', 'log_level': 4 });
await admin.connect();
try {
  await admin.createTopics({ topics: [{ topic: 'tripled', numPartitions: 1, replicationFactor: 3 }] });
} catch (e: any) {
  console.log(`1: ${e.name} with ${e.errors.length} error`);
  show(`1, topic ${e.errors[0].topic}`, e.errors[0]);
}
await admin.disconnect();

// 2. a record the client refuses before sending it
const producer = new Kafka().producer({ 'bootstrap.servers': 'localhost:9092', 'log_level': 4 });
await producer.connect();
try {
  await producer.send({ topic: 'hello', messages: [{ value: Buffer.alloc(2_000_000) }] });
} catch (e: any) {
  show('2', e);
  console.log(`   ErrorCodes.ERR_MSG_SIZE_TOO_LARGE is ${ErrorCodes.ERR_MSG_SIZE_TOO_LARGE}`);
}
await producer.disconnect();

// 3. a broker that is not there: one attempt, one second
const lost = new Kafka({
  kafkaJS: {
    brokers: ['localhost:9999'],
    connectionTimeout: 1000,
    authenticationTimeout: 0,
    retry: { retries: 0 },
    logLevel: logLevel.NOTHING,
  },
}).producer();
try {
  await lost.connect();
} catch (e: any) {
  show('3', e);
}
EOF
```

```console runnable
$ node ~/lab/clients/errors.mts
1: KafkaJSAggregateError with 1 error
1, topic tripled: KafkaJSCreateTopicError, isKafkaJSError true
   code 38, type ERR_INVALID_REPLICATION_FACTOR, retriable false, fatal false
   message: Unable to replicate the partition 3 time(s): The target replication factor of 3 cannot be reached because only 1 broker(s) are registered or some brokers have all their log directories cordoned.
2: LibrdKafkaError, isKafkaJSError false
   code 10, type undefined, retriable undefined, fatal undefined
   message: Broker: Message size too large
   ErrorCodes.ERR_MSG_SIZE_TOO_LARGE is 10
3: KafkaJSConnectionError, isKafkaJSError true
   code -195, type ERR__TRANSPORT, retriable false, fatal false
   message: broker transport failure
```

1. **The broker refused**: three replicas on a one-broker cluster. `createTopics` collects per-topic failures into a **`KafkaJSAggregateError`**, which is a plain `Error` with an **`errors`** array, so check `.errors` for the codes. Each is a `KafkaJSCreateTopicError` with the `topic` it was about and the broker's message, which on Kafka 4.4 also allows for brokers with all their log directories cordoned: a cordoned log directory takes no new partitions.
2. **The client refused**: a 2 MB value is over librdkafka's `message.max.bytes`, 1000000 by default, so it never left the process. librdkafka reports its own size check with the broker's code for the same problem, 10, which is why the message starts with `Broker:` though no broker was asked; a positive code does not always mean the broker answered. In 1.11.0 this one comes back as the native layer's **`LibrdKafkaError`**, not wrapped in a `KafkaJSError`, so `isKafkaJSError` is false and `type`, `retriable` and `fatal` are missing; its `code` still matches `ErrorCodes.ERR_MSG_SIZE_TOO_LARGE`. Comparing codes works for both kinds, which is one more reason to compare codes.
3. **No broker**: nothing listens on port 9999, so the connection fails at once with a transport error, `ERR__TRANSPORT`. With `retry: { retries: 0 }`, `connect()` makes one attempt and rejects; each attempt is bounded by `connectionTimeout` plus `authenticationTimeout` (10 seconds by default), which is why the program sets the second to 0. Without them it retries, by default 5 times with a growing backoff, for "transport failures, all brokers down, name resolution failures and timeouts", and fails at once on anything else, such as bad credentials ([CHANGELOG.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/CHANGELOG.md)).

## Which errors reach you

Once connected, most trouble never becomes an exception. librdkafka reconnects to brokers that went away, refreshes metadata when a leader moves, and retries failed produce requests within `message.timeout.ms`. The guide: "After the client has successfully connected, the client stays useable despite any errors that it throws. ... It is not recommended to terminate clients on errors indiscriminately, rather, it's better to check the error and take specific action" ([INTRODUCTION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md#error-handling)).

So `retriable` is not something to check on every error: "Retriable errors are automatically retried by librdkafka", and the field "is applicable only for transactional producer, where users are expected to retry an action themselves" ([MIGRATION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/MIGRATION.md#error-handling)). What a program does handle:

| What reaches the program | What to do |
| --- | --- |
| a send rejected with `ERR__MSG_TIMED_OUT` | the record is not in Kafka: retry it, store it, or fail the request that made it |
| a send rejected with a broker code such as `ERR_MSG_SIZE_TOO_LARGE` or `ERR_TOPIC_AUTHORIZATION_FAILED` | permanent for this record or this client: fix the data or the configuration |
| `ERR__QUEUE_FULL` from a send | the producer is outrunning the brokers: slow down, or raise `queue.buffering.max.messages` |
| an error with `fatal` true | disconnect and create a new client |
| an admin call rejected | branch on `code`, as with `ERR_TOPIC_ALREADY_EXISTS`, which `createTopics` already turns into `false` |

## Logs and debug contexts

The built-in logger writes INFO and above to the console. Three ways to change that ([INTRODUCTION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md#logging)):

- **`log_level`** in the configuration, or `logLevel` in a `kafkaJS` block: the threshold, as this module's programs set it to 4, warnings.
- **`producer.logger().setLogLevel(logLevel.DEBUG)`** at run time, to go up or down. Going down is useful; going up shows little, because librdkafka only produces debug logs for what `debug` asked for before connecting.
- **A custom logger**, an object with `info`, `warn`, `error`, `debug` and `setLogLevel`, given as `logger` in a `kafkaJS` block: to send the client's logs to the application's own logging, one JSON line per message.

**`debug`** is librdkafka's: "A comma-separated list of debug contexts to enable" ([CONFIGURATION.md](https://github.com/confluentinc/librdkafka/blob/v2.16.0/CONFIGURATION.md)). Setting it also sets the built-in logger to DEBUG. The contexts include `generic`, `broker`, `topic`, `metadata`, `msg`, `protocol`, `cgrp`, `fetch`, `consumer`, `eos`, `security`, `conf`, `admin`, `assignor` and `all`, and librdkafka suggests starting points: `broker,topic,msg` for a producer that does not deliver, `consumer` or `cgrp,fetch` for a consumer that does not fetch or starts at the wrong offset, `topic,metadata` for leaders and partition state ([librdkafka INTRODUCTION.md](https://github.com/confluentinc/librdkafka/blob/v2.16.0/INTRODUCTION.md#debug-contexts)).

A producer with a one-line-per-message logger:

```sh runnable
cat > ~/lab/clients/traced.mts <<'EOF'
// traced.mts CONTEXTS: send one record to hello with librdkafka's debug contexts CONTEXTS
// turned on, through a logger that prints one line per log message
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;
const [contexts] = process.argv.slice(2);

const line = (level: string) => (message: string, extra: { fac?: string } = {}) =>
  console.log(`${level} ${extra.fac ?? '-'} ${message}`);
const logger = {
  setLogLevel: () => {},
  info: line('INFO'),
  warn: line('WARN'),
  error: line('ERROR'),
  debug: line('DEBUG'),
};

const producer = new Kafka({ kafkaJS: { logger } }).producer({
  'bootstrap.servers': 'localhost:9092',
  'debug': contexts,
});
await producer.connect();
await producer.send({ topic: 'hello', messages: [{ key: 'k9', value: 'traced' }] });
await producer.disconnect();
EOF
```

- **`logger`** is the custom logger, inside a `kafkaJS` block because only the block takes one. `line(level)` makes a function that prints the level, the facility and the message on one line.
- **`'debug': contexts`** comes from the command line.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic hello --partitions 1

$ node ~/lab/clients/traced.mts broker,topic | grep -E ' (BROKER|TOPIC|PARTCNT|BRKDELGT) ' | cut -c1-110 | head -8
DEBUG BROKER [thrd:app]: localhost:9092/bootstrap: Added new broker with NodeId -1
DEBUG BROKER [thrd:main]: localhost:9092/1: Added new broker with NodeId 1
DEBUG TOPIC [thrd:app]: New local topic: hello
DEBUG PARTCNT [thrd:app]: Topic hello (id AAAAAAAAAAAAAAAAAAAAAA) partition count changed from 0 to 1
DEBUG BROKER [thrd:app]: hello [0]: leader -1 epoch -1 -> leader 1 epoch 0
DEBUG BRKDELGT [thrd:app]: hello [0]: delegate to broker localhost:9092/1 (rktp 0x36a97c50, term 0, ref 3)
DEBUG BRKDELGT [thrd:app]: hello [0]: delegating to broker localhost:9092/1 for partition with 0 messages (0 b
DEBUG PARTCNT [thrd:app]: Partitioning 0 unassigned messages in topic hello to 1 partitions
```

`kafka-topics.sh` printed nothing: `hello` exists already. The producer in `errors.mts` asked the broker about it, and a broker with the default `auto.create.topics.enable=true` creates a topic a producer asks for, so `--if-not-exists` had nothing to do.

The start of a first send, in librdkafka's words:

- **`BROKER`**: the bootstrap broker is added with an unknown id (`-1`). The metadata it answers with names the broker node 1, so librdkafka adds `localhost:9092/1` with `NodeId 1`; from here on the client talks to the broker by its id.
- **`TOPIC`**: the `send()` to `hello` makes the producer's local view of the topic.
- **`PARTCNT`**: metadata gives the topic one partition. The id is all `A`s, an all-zero topic id in base64: librdkafka had not recorded `hello`'s real id when it wrote this line.
- **`BROKER`** again: partition 0's leader goes from unknown (`-1`, epoch `-1`) to node 1, at leader epoch 0.
- **`BRKDELGT`**: partition 0 is handed to node 1's broker thread, the one that sends its records. `cut -c1-110` cuts the long lines short, which is why the second one ends at `(0 b`.
- **`PARTCNT`** again: records sent before the partition count was known wait unassigned and are placed now; there were none.

The grep leaves out the `STATE` lines, the many steps of each broker connection (`INIT`, `TRY_CONNECT`, `CONNECT`, `APIVERSION_QUERY`, `UP`), and `head -8` keeps the first eight lines of what is left. A producer that never delivers usually stops somewhere in this story, at a connection refused, a DNS failure, a topic that does not exist, which is why `broker,topic` comes first.

`conf` prints, as the client starts, every property that was set, by the program or by the client library on its behalf, under librdkafka's own names; defaults nobody touched are left out. That settles what a setting really is:

```console runnable
$ node ~/lab/clients/traced.mts conf | grep -E ' (partitioner|message.send.max.retries|socket.timeout.ms) = '
DEBUG CONF [thrd:app]:   socket.timeout.ms = 30000
DEBUG CONF [thrd:app]:   message.send.max.retries = 5
DEBUG CONF [thrd:app]:   partitioner = murmur2_random
DEBUG CONF [thrd:app]:   partitioner = murmur2_random
```

`traced.mts` set none of the three: a 30-second socket timeout, 5 retries and `murmur2_random` are the `kafkaJS` defaults from the first lesson, there because `traced.mts` has a `kafkaJS` block for its logger. The retries appear under librdkafka's own name, `message.send.max.retries`, which `retries` is an alias for. `partitioner` is a topic property, so it shows twice, in the default topic configuration and again when the producer makes its handle for `hello`. The block changed the partitioner of a program that only wanted a logger. Another reason to set `partitioner` explicitly.

Debug logs are verbose, `all` especially, and slow the client. Turn them on to find a problem, not in normal running.

```mistakes
- **Branching on an error's class or message.** Compare `code` with `ErrorCodes`; some errors are not even `KafkaJSError`s.
- **Treating `KafkaJSAggregateError` as a single error.** Its codes are in `.errors`.
- **Retrying everything that fails.** librdkafka already retried what it could; what reaches you is mostly permanent.
- **Recreating clients after every error.** Only `fatal` errors need a new client.
- **Turning on `debug: 'all'` in production.** It floods the logs and slows the client.
- **Describing every topic of a large cluster.** Pass `topics` to `fetchTopicMetadata`.
```

## Practice

```quiz
id: ae-create-false
question: "`admin.createTopics()` is called for a topic that already exists. What happens?"
options:
  - It throws ERR_TOPIC_ALREADY_EXISTS
  - text: It resolves `false`
    correct: true
  - It resolves `true`
  - It recreates the topic
explain: Any other failure rejects, with the per-topic errors in a KafkaJSAggregateError.
```

```quiz
id: ae-sign
question: "An error has `code` -192. What kind of error is it?"
options:
  - text: A local librdkafka error, here `ERR__MSG_TIMED_OUT`
    correct: true
  - A broker error
  - A Node.js system error
  - A schema registry error
explain: Negative codes are librdkafka's own; positive codes come from the broker.
```

```quiz
id: ae-retriable
question: "When should a program look at `error.retriable`?"
options:
  - On every error, retrying when it is true
  - text: With a transactional producer, where the program retries the operation itself
    correct: true
  - Never; it is always false
  - Only on admin errors
explain: Other retriable errors are retried by librdkafka before they reach the program.
```

```quiz
id: ae-fatal
question: "An error arrives with `fatal: true`. What should the program do?"
options:
  - Retry the call
  - text: Disconnect the client and create a new one
    correct: true
  - Ignore it; librdkafka recovers
  - Restart the broker
explain: A fatal error leaves the client unusable.
```

```quiz
id: ae-debug
question: Which `debug` setting does librdkafka suggest first for a producer whose records are not delivered?
options:
  - "`cgrp,fetch`"
  - text: "`broker,topic,msg`"
    correct: true
  - "`all`"
  - "`assignor`"
explain: cgrp and fetch are for consumers; all is too much to start with.
```

```command
id: ae-dump-config
question: "Write the value of the `debug` property that prints, on start-up, the configuration properties that were set."
accept: [conf]
pattern: '^conf$'
placeholder: …
```

```task
id: ae-inventory
title: Topics from code
goal: |
  Write and run `/home/learner/lab/clients/inventory.mts`, which uses the admin client to create the topic `inventory` with 4 partitions, replication factor 1 and `cleanup.policy` set to `compact`, and to delete the topic `inventory-old`.
folder: /home/learner/lab/clients
setup: |
  @include shared/kafka.sh
  stop_programs
  delete_topic inventory
  fresh_topic inventory-old 1
  mkdir -p /home/learner/lab/clients
  rm -f /home/learner/lab/clients/inventory.mts
hints:
  - "`configEntries: [{ name: 'cleanup.policy', value: 'compact' }]` in the topic's entry for `createTopics`."
  - "`admin.deleteTopics({ topics: ['inventory-old'] })`."
checks:
  - name: inventory has 4 partitions and is compacted
    run: |
      kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic inventory 2>/dev/null | head -1 | grep -o 'PartitionCount: [0-9]*\|cleanup.policy=[a-z]*' | tr '\n' ' '
    expect: "PartitionCount: 4 cleanup.policy=compact"
    within: 20
  - name: inventory-old is gone
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -cx inventory-old
    expect: "0"
    within: 30
solution: |
  mkdir -p ~/lab/clients
  cat > ~/lab/clients/inventory.mts <<'EOF'
  import kafka from '@confluentinc/kafka-javascript';

  const { Kafka } = kafka.KafkaJS;

  const admin = new Kafka().admin({ 'bootstrap.servers': 'localhost:9092', 'log_level': 4 });
  await admin.connect();
  await admin.createTopics({
    topics: [{ topic: 'inventory', numPartitions: 4, replicationFactor: 1, configEntries: [{ name: 'cleanup.policy', value: 'compact' }] }],
  });
  await admin.deleteTopics({ topics: ['inventory-old'] });
  await admin.disconnect();
  EOF
  node ~/lab/clients/inventory.mts
```

```task
id: ae-classify
title: Name the error
goal: |
  Write and run `/home/learner/lab/clients/classify.mts`: it tries to create the topic `wide` with 1 partition and replication factor 2 on this one-broker cluster, catches the failure, and writes the `type` of the error inside it (just the type, such as `ERR_SOMETHING`) to `/home/learner/lab/clients/error.txt`.
folder: /home/learner/lab/clients
setup: |
  @include shared/kafka.sh
  stop_programs
  delete_topic wide
  mkdir -p /home/learner/lab/clients
  rm -f /home/learner/lab/clients/classify.mts /home/learner/lab/clients/error.txt
hints:
  - "`createTopics` rejects with a `KafkaJSAggregateError`; the topic's error is in `e.errors[0]`."
  - "`writeFileSync` from `node:fs` writes the file."
checks:
  - name: error.txt names the error type
    run: tr -d ' \n' < /home/learner/lab/clients/error.txt
    expect: ERR_INVALID_REPLICATION_FACTOR
  - name: the topic wide was not created
    run: kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -cx wide
    expect: "0"
solution: |
  mkdir -p ~/lab/clients
  cat > ~/lab/clients/classify.mts <<'EOF'
  import { writeFileSync } from 'node:fs';
  import kafka from '@confluentinc/kafka-javascript';

  const { Kafka } = kafka.KafkaJS;

  const admin = new Kafka().admin({ 'bootstrap.servers': 'localhost:9092', 'log_level': 4 });
  await admin.connect();
  try {
    await admin.createTopics({ topics: [{ topic: 'wide', numPartitions: 1, replicationFactor: 2 }] });
  } catch (e: any) {
    writeFileSync(`${process.env.HOME}/lab/clients/error.txt`, `${e.errors[0].type}\n`);
  }
  await admin.disconnect();
  EOF
  node ~/lab/clients/classify.mts
```
