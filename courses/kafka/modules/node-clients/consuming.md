---
id: consuming
title: Consuming in a group
summary: "A consumer joins a group, subscribes, and run() calls your function for each record or each batch, while librdkafka fetches, heartbeats and commits in the background. Read records with eachMessage and eachBatch, watch two members split a topic, see what auto.offset.reset, enable.auto.commit and isolation.level default to in librdkafka, and switch a consumer to the KIP-848 protocol with group.protocol."
minutes: 40
objectives:
  - Configure a consumer with `group.id`, `auto.offset.reset`, `group.protocol` and `partition.assignment.strategy`, and know librdkafka's defaults for each
  - Read records with `subscribe()` and `run({ eachMessage })`, and name the fields of a message
  - Read batches with `eachBatch` and `js.consumer.max.batch.size`, and read a batch's offsets and lag
  - Watch two members share a topic, and read their assignment with `kafka-consumer-groups.sh`
  - Join a group with the KIP-848 consumer protocol and tell its type from a classic group's
sources:
  - title: "confluent-kafka-javascript 1.11.0: INTRODUCTION.md, consuming"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md
  - title: "confluent-kafka-javascript 1.11.0: MIGRATION.md, consumer changes"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/MIGRATION.md
  - title: "confluent-kafka-javascript 1.11.0: lib/kafkajs/_consumer.js"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/lib/kafkajs/_consumer.js
  - title: "librdkafka 2.16.0: CONFIGURATION.md"
    url: https://github.com/confluentinc/librdkafka/blob/v2.16.0/CONFIGURATION.md
  - title: "librdkafka 2.16.0: INTRODUCTION.md, the KIP-848 consumer group protocol"
    url: https://github.com/confluentinc/librdkafka/blob/v2.16.0/INTRODUCTION.md
  - title: "Consumer configs"
    url: https://kafka.apache.org/44/configuration/consumer-configs/
  - title: "Consumer rebalance protocol"
    url: https://kafka.apache.org/44/operations/consumer-rebalance-protocol/
---

## The consumer's settings

[[consumer-groups]] read the Java consumer's loop: `subscribe`, then `poll` forever. This client has no `poll` for the program to call. librdkafka fetches on its own threads into a local queue, and `run()` takes your function and calls it with each record. The settings that shape a consumer, with librdkafka's defaults ([CONFIGURATION.md](https://github.com/confluentinc/librdkafka/blob/v2.16.0/CONFIGURATION.md)):

| Property | Default | What it does | Java's default |
| --- | --- | --- | --- |
| `group.id` | none; required | the consumer group | none |
| `auto.offset.reset` | `largest` (= `latest`) | where a group with no committed offset starts: `earliest`/`smallest`/`beginning`, `latest`/`largest`/`end`, or `error` | `latest` |
| `enable.auto.commit` | true | commit processed offsets in the background | true |
| `auto.commit.interval.ms` | 5000 | how often | 5000 |
| `group.protocol` | `classic` | `classic`, or `consumer` for KIP-848 | `classic` |
| `partition.assignment.strategy` | `range,roundrobin` | the classic protocol's assignors, in order of preference: `range`, `roundrobin`, `cooperative-sticky` | `range, cooperative-sticky` |
| `session.timeout.ms` | 45000 | how long the coordinator waits for a heartbeat before removing a member (classic only) | 45000 |
| `max.poll.interval.ms` | 300000 | the longest a member may go without taking records before it is thrown out | 300000 |
| `isolation.level` | `read_committed` | skip records of open and aborted transactions | `read_uncommitted` |

Two rows differ from Java in ways that matter. librdkafka reads **`read_committed`** by default, so a Node consumer never sees aborted transactional records unless told to, where a Java consumer does ([[transactions-and-exactly-once]]). And the default assignors differ, which matters only when Java and Node members share one group: the group can only use an assignor every member supports.

Two things the promisified API does itself. It manages the offset store: it marks a record as processed only once your function for it has returned, and it refuses `enable.auto.offset.store` ("Changing 'enable.auto.offset.store' is unsupported while using the promisified API", [_consumer.js](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/lib/kafkajs/_consumer.js)). And it passes librdkafka twice your `max.poll.interval.ms`, so that a record already taken from librdkafka's queue can still be processed within the interval you set.

## A consumer

A topic of three partitions with six records, keyed with the Java-compatible hash, so their partitions are the ones the last lesson predicts:

```console runnable
$ mkdir -p ~/lab/clients

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic shipments --partitions 3
Created topic shipments.

$ printf 'alice:box-1\nbob:box-2\ncarol:box-3\ndave:box-4\nerin:box-5\nfrank:box-6\n' | kcat -b localhost:9092 -P -t shipments -K: -X partitioner=murmur2_random
```

A consumer that reads a given number of records and stops:

```sh runnable
cat > ~/lab/clients/read.mts <<'EOF'
// read.mts TOPIC GROUP COUNT [PROTOCOL]: read COUNT records of TOPIC as a member of the
// consumer group GROUP, from the start when the group has no committed offset, and print
// each one. PROTOCOL is classic (the default), consumer (KIP-848), or kafkajs for the
// KafkaJS-style kafkaJS block.
import kafka from '@confluentinc/kafka-javascript';

const { Kafka, logLevel } = kafka.KafkaJS;
const [topic, group, count, protocol = 'classic'] = process.argv.slice(2);
const want = Number(count);

let consumer;
if (protocol === 'kafkajs') {
  consumer = new Kafka({ kafkaJS: { brokers: ['localhost:9092'], logLevel: logLevel.WARN } })
    .consumer({ kafkaJS: { groupId: group, fromBeginning: true } });
} else {
  consumer = new Kafka().consumer({
    'bootstrap.servers': 'localhost:9092',
    'group.id': group,
    'group.protocol': protocol,
    'auto.offset.reset': 'earliest',
    'log_level': 4,
  });
}

let seen = 0;
let finish = () => {};
const finished = new Promise<void>((resolve) => { finish = resolve; });
// give up after 30 seconds, so the program always ends
const deadline = setTimeout(() => {
  console.error(`gave up after ${seen} of ${want} records`);
  process.exit(1);
}, 30000);

await consumer.connect();
await consumer.subscribe({ topics: [topic] });
await consumer.run({
  eachMessage: async ({ partition, message }) => {
    console.log(`p${partition} offset ${message.offset} ${message.key?.toString()}=${message.value?.toString()}`);
    seen++;
    if (seen === want) finish();
  },
});
await finished;
clearTimeout(deadline);
await consumer.disconnect();
EOF
```

- **`new Kafka().consumer({...})`** with librdkafka properties. **`'group.protocol': protocol`** is `classic` unless the fourth argument says otherwise; the `kafkajs` mode builds the consumer from a `kafkaJS` block instead, with KafkaJS's names: `groupId` for `group.id`, and **`fromBeginning: true`** for `auto.offset.reset` `earliest`. In this client `fromBeginning` belongs to the consumer's configuration, not to `subscribe()`, which throws if given it ([MIGRATION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/MIGRATION.md#consumer)).
- **`'auto.offset.reset': 'earliest'`**: a new group starts at the beginning. A group with committed offsets starts from them whatever this says.
- **`connect()`** creates the client. **`subscribe({ topics: [topic] })`** sets the subscription; a topic may also be a regular expression starting with `^`. The consumer **does not join the group until `run()`**.
- **`run({ eachMessage })`** joins the group and starts the loop, then resolves; the loop runs in the background. **`eachMessage`** is called once per record with **`topic`**, **`partition`** and **`message`**, and with `heartbeat()` (a no-op kept for KafkaJS code: librdkafka heartbeats on its own) and `pause()`, used in the next lesson.
- A **`message`** has `key` and `value` as `Buffer`s (or `null`), **`offset`** and **`timestamp`** as strings, **`headers`**, **`size`** in bytes and **`leaderEpoch`**. `?.toString()` turns a buffer into text and leaves `null` alone.
- **"A message is considered to be processed successfully when `eachMessage` for that message runs to completion without throwing an error. In case an error is thrown, the message is marked unprocessed, and `eachMessage` will be called with the same message again"** ([INTRODUCTION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md#consuming)). A function that always throws for one record stops its partition there; [[consumer-patterns]] handles such poison records.
- Records of one partition arrive in order, one call at a time. `run({ partitionsConsumedConcurrently: 3, ... })` lets calls for different partitions overlap, which pays when the function waits on I/O.
- **`deadline`** ends the program after 30 seconds if fewer records come, as `--timeout-ms` does for the console consumer. **`finished`** is a promise resolved by the last expected record; the program waits for it, then **`disconnect()`**s, which commits and leaves the group. `disconnect()` cannot be called from inside `eachMessage`.

```console runnable
$ node ~/lab/clients/read.mts shipments packers 6 | sort
p0 offset 0 alice=box-1
p0 offset 1 bob=box-2
p1 offset 0 dave=box-4
p1 offset 1 frank=box-6
p2 offset 0 carol=box-3
p2 offset 1 erin=box-5

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group packers

Consumer group 'packers' has no active members.

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID     HOST            CLIENT-ID
packers         shipments       0          2               2               0               -               -               -
packers         shipments       1          2               2               0               -               -               -
packers         shipments       2          2               2               0               -               -               -
```

The program read the three partitions in whatever order they came, so the output is sorted; within each partition the offsets are in order. Then the group: no members, since the program left, and every partition committed at its end, `CURRENT-OFFSET` equal to `LOG-END-OFFSET`. The commits were automatic: the client stored each offset as `eachMessage` returned, and `disconnect()` committed what was stored. Run the same command again and it waits 30 seconds and gives up, because the group starts from its commits and there is nothing new.

## Two members

Start two members of one group in the background, each asking for more records than exist so that both stay running, and look at the group:

```console runnable
$ node ~/lab/clients/read.mts shipments pair 99 > /dev/null 2>&1 &

$ node ~/lab/clients/read.mts shipments pair 99 > /dev/null 2>&1 &

$ i=0; until kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pair --state 2>/dev/null | grep -Eq 'Stable +2$' || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pair --state

GROUP           COORDINATOR (ID)          ASSIGNMENT-STRATEGY  STATE                #MEMBERS
pair            localhost:9092  (1)       range                Stable               2

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group pair --members

GROUP           CONSUMER-ID                                  HOST            CLIENT-ID       #PARTITIONS     
pair            rdkafka-942e21ae-c9de-43e3-8b48-4d105ee10ff3 /127.0.0.1      rdkafka         1               
pair            rdkafka-269a8d2c-1ce9-42e2-a1a1-27df47bb95fb /127.0.0.1      rdkafka         2               
```

- The `until` loop polls the group's state once a second until it reads `Stable` with 2 members, and gives up after 60 tries, so it cannot hang.
- **`ASSIGNMENT-STRATEGY` is `range`**: both members offered `range,roundrobin`, and the group took the first one all of them support. `range` sorts the members by id and gives the first one partitions 0 and 1, the other partition 2: so one member shows 2 partitions and the other 1. `--members` lists them in no particular order, and says only how many partitions each has; `--verbose` would name them.
- **`CLIENT-ID` is `rdkafka`**, librdkafka's default `client.id`, and each member's id starts with it. Setting `client.id` per service makes these tables readable.

Stop both. They have no signal handler, so they die without leaving the group, and the coordinator drops them after `session.timeout.ms`; the next lesson does this properly:

```console runnable
$ pkill -f '^node .*read.mts'
```

A consumer built with a `kafkaJS` block would have offered only `roundrobin`, and its session timeout would be 30 seconds: the block changes consumer defaults as it changes the producer's partitioner. The client's `PartitionAssigners` object names the choices, `range`, `roundRobin` and `cooperativeSticky`, for the block's `partitionAssigners` list.

## Batches

`eachBatch` is the other callback: it receives a batch of records from one partition. The batches are the client's, not the broker's: "The batches passed to the method do not correspond to the actual batches of messages on the broker, but logical batches which the library creates by accumulating messages from the broker", at most `js.consumer.max.batch.size` records, 32 by default ([INTRODUCTION.md](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md#advanced-consumer-options)). Ten records, read in batches of at most four:

```sh runnable
cat > ~/lab/clients/batches.mts <<'EOF'
// batches.mts TOPIC GROUP COUNT: read COUNT records of TOPIC in GROUP with eachBatch,
// in batches of at most 4 records, and print each batch
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;
const [topic, group, count] = process.argv.slice(2);
const want = Number(count);

const consumer = new Kafka().consumer({
  'bootstrap.servers': 'localhost:9092',
  'group.id': group,
  'auto.offset.reset': 'earliest',
  'js.consumer.max.batch.size': 4,
  'log_level': 4,
});

let seen = 0;
let finish = () => {};
const finished = new Promise<void>((resolve) => { finish = resolve; });
const deadline = setTimeout(() => {
  console.error(`gave up after ${seen} of ${want} records`);
  process.exit(1);
}, 30000);

await consumer.connect();
await consumer.subscribe({ topics: [topic] });
await consumer.run({
  eachBatch: async ({ batch }) => {
    const values = batch.messages.map((m) => m.value?.toString()).join(' ');
    console.log(`p${batch.partition} offsets ${batch.firstOffset()}-${batch.lastOffset()}, ${batch.messages.length} records: ${values}; high watermark ${batch.highWatermark}, lag ${batch.offsetLag()}`);
    seen += batch.messages.length;
    if (seen >= want) finish();
  },
});
await finished;
clearTimeout(deadline);
await consumer.disconnect();
EOF
```

- **`'js.consumer.max.batch.size': 4`**: properties starting with `js.` belong to the JavaScript layer and are not passed to librdkafka. `-1` means no limit.
- **`batch.messages`** is the array of messages, each as in `eachMessage`. **`batch.firstOffset()`** and **`lastOffset()`** are the first and last offsets, **`batch.highWatermark`** the partition's end when the batch was made, and **`batch.offsetLag()`** how far the last record is from it.
- When the function returns, the whole batch counts as processed. If it throws, none of it does and the batch comes again.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic parcels --partitions 1
Created topic parcels.

$ seq 1 10 | sed 's/^/p-/' | kcat -b localhost:9092 -P -t parcels

$ node ~/lab/clients/batches.mts parcels batchers 10
p0 offsets 0-0, 1 records: p-1; high watermark 10, lag 9
p0 offsets 1-1, 1 records: p-2; high watermark 10, lag 8
p0 offsets 2-5, 4 records: p-3 p-4 p-5 p-6; high watermark 10, lag 4
p0 offsets 6-9, 4 records: p-7 p-8 p-9 p-10; high watermark 10, lag 0
```

`seq 1 10 | sed 's/^/p-/'` makes the values `p-1` to `p-10`. The first two batches hold one record each: the client starts its message cache at one record and then sizes it from how fast your function gets through records, so the batches reach the limit of 4 only once it has measured that. The lag is the KafkaJS one: the high watermark minus one, minus the last offset, so 10 - 1 - 0 = 9 records after the first batch, and 0 after the last. Use `eachBatch` when records are cheaper to handle together, such as one database insert for many rows; for finer control, `run({ eachBatchAutoResolve: false, ... })` and the batch's `resolveOffset(offset)` mark records processed one by one, so a failure part way through does not repeat the ones already done.

## The consumer protocol

[[rebalancing]] ran KIP-848's consumer protocol with the Java console consumer. librdkafka supports it as of 2.12.0: "the next generation consumer group rebalance protocol defined in KIP-848 is production-ready", not enabled by default, and needing a 4.0 broker ([librdkafka INTRODUCTION.md](https://github.com/confluentinc/librdkafka/blob/v2.16.0/INTRODUCTION.md#next-generation-consumer-group-protocol-kip-848)). The switch is one property, which `read.mts` takes as its fourth argument:

```console runnable
$ node ~/lab/clients/read.mts shipments kp-node 6 consumer | sort
p0 offset 0 alice=box-1
p0 offset 1 bob=box-2
p1 offset 0 dave=box-4
p1 offset 1 frank=box-6
p2 offset 0 carol=box-3
p2 offset 1 erin=box-5

$ kafka-groups.sh --bootstrap-server localhost:9092 --list | sort
GROUP                TYPE                 PROTOCOL            
batchers             Classic              consumer             
kp-node              Consumer             consumer             
packers              Classic              consumer             
pair                 Classic              consumer             
```

`kp-node` is a **`Consumer`** group: the broker computed the assignment, and the member got it in heartbeats; the others are `Classic`. The `PROTOCOL` column is the protocol type, `consumer` for every consumer group, whatever its rebalance protocol. With `group.protocol` at `consumer`, the classic settings no longer apply ([librdkafka INTRODUCTION.md](https://github.com/confluentinc/librdkafka/blob/v2.16.0/INTRODUCTION.md#client-configuration-changes)):

| Classic setting | Under `group.protocol=consumer` |
| --- | --- |
| `partition.assignment.strategy` | `group.remote.assignor`: `uniform` or `range`, chosen by the broker if unset |
| `session.timeout.ms`, `heartbeat.interval.ms` | broker settings `group.consumer.session.timeout.ms`, `group.consumer.heartbeat.interval.ms` |

All its assignors are sticky and every rebalance is incremental, so a member keeps its partitions while others join. Regex subscriptions are matched by the broker, which needs the whole topic name to match: `^ship` matches nothing, `^ship.*` matches `shipments`. With a `kafkaJS` block, the block's `partitionAssigners` and `sessionTimeout` throw under the consumer protocol rather than being ignored.

```mistakes
- **Forgetting `auto.offset.reset` on a new group.** librdkafka's default is `latest`: the first run reads nothing that was already there.
- **Passing `fromBeginning` to `subscribe()`.** In this client it is a consumer setting, `fromBeginning` in the `kafkaJS` block or `auto.offset.reset`.
- **Expecting to see aborted transactional records.** librdkafka defaults to `read_committed`.
- **Mixing Java and Node members with no common assignor.** The group fails to rebalance; give them a strategy in common.
- **Calling `disconnect()` inside `eachMessage`.** It must be called from outside the callback.
- **Throwing from `eachMessage` for a record that can never succeed.** It is redelivered for ever and the partition stops.
```

## Practice

```quiz
id: cn-join
question: When does a consumer join its group?
options:
  - On `connect()`
  - On `subscribe()`
  - text: On `run()`
    correct: true
  - On the first commit
explain: connect() creates the client, subscribe() records the topics, and run() joins and starts the loop.
```

```quiz
id: cn-throw
question: "`eachMessage` throws for the record at offset 7. What happens?"
options:
  - The record is skipped and its offset committed
  - text: The record is not marked processed, and `eachMessage` is called with it again
    correct: true
  - The consumer disconnects
  - The partition is unassigned
explain: Processing succeeds only when the function returns without throwing.
```

```quiz
id: cn-isolation
question: How does librdkafka's default `isolation.level` differ from the Java consumer's?
options:
  - They are the same
  - text: librdkafka defaults to `read_committed`; Java to `read_uncommitted`
    correct: true
  - librdkafka defaults to `read_uncommitted`; Java to `read_committed`
  - librdkafka has no isolation level
explain: A Node consumer skips aborted transactional records unless told otherwise.
```

```quiz
id: cn-batch
question: "What is a batch passed to `eachBatch`?"
options:
  - The producer's batch as stored on the broker
  - text: Up to `js.consumer.max.batch.size` records of one partition, collected by the client
    correct: true
  - Every record fetched in one request, from all partitions
  - A transaction
explain: The client builds them from what librdkafka fetched; 32 records at most by default.
```

```quiz
id: cn-848
question: "A consumer sets `group.protocol: 'consumer'`. Which of these no longer applies to it? Choose all that apply."
options:
  - text: "`partition.assignment.strategy`"
    correct: true
  - text: "`session.timeout.ms`"
    correct: true
  - "`group.id`"
  - "`auto.offset.reset`"
explain: The broker assigns partitions and owns the session timeout; group.remote.assignor picks its assignor.
```

```task
id: cn-kip848
title: Join with the consumer protocol
goal: |
  The topic `kp-orders` holds four records. Read all four with `~/lab/clients/read.mts` as a member of the group `kp-node`, using the KIP-848 consumer protocol, so that the group ends up a `Consumer` group with every partition committed at its end.
folder: /home/learner/lab/clients
setup: |
  @include shared/kafka.sh
  @include shared/consumers.sh
  stop_programs
  drop_group kp-node
  fresh_topic kp-orders 2
  printf 'k1:o-1\nk2:o-2\nk3:o-3\nk4:o-4\n' | kcat -b localhost:9092 -P -t kp-orders -K: -X partitioner=murmur2_random
hints:
  - "`read.mts TOPIC GROUP COUNT PROTOCOL`; the protocol for KIP-848 is `consumer`."
checks:
  - name: kp-node is a Consumer group
    run: kafka-groups.sh --bootstrap-server localhost:9092 --list 2>/dev/null | awk '$1=="kp-node" {print $2}'
    expect: Consumer
    within: 30
  - name: kp-node has committed all four records
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group kp-node 2>/dev/null | awk '$1=="kp-node" && $2=="kp-orders" {c+=$4; l+=$6} END {print c, l}'
    expect: "4 0"
    within: 30
solution: |
  node ~/lab/clients/read.mts kp-orders kp-node 4 consumer
```

```task
id: cn-tally
title: A consumer of your own
goal: |
  The topic `votes` holds six records whose keys are the names voted for. Write and run `/home/learner/lab/clients/tally.mts`, a consumer in the group `tally` that reads the six records from the beginning, counts the votes per key, and writes one line per key to `/home/learner/lab/clients/votes.txt`, `NAME COUNT`, sorted by name, before it disconnects.
folder: /home/learner/lab/clients
setup: |
  @include shared/kafka.sh
  stop_programs
  drop_group tally
  fresh_topic votes 3
  mkdir -p /home/learner/lab/clients
  rm -f /home/learner/lab/clients/tally.mts /home/learner/lab/clients/votes.txt
  printf 'ada:v\ngrace:v\nada:v\nlinus:v\nada:v\ngrace:v\n' | kcat -b localhost:9092 -P -t votes -K: -X partitioner=murmur2_random
hints:
  - "Start from `read.mts`: `group.id` `tally`, `auto.offset.reset` `earliest`, and a deadline so it always ends."
  - "Count in a `Map` inside `eachMessage`; after `await finished`, write the sorted lines with `writeFileSync` from `node:fs`."
checks:
  - name: votes.txt has the tally
    run: cat /home/learner/lab/clients/votes.txt
    expect: |
      ada 3
      grace 2
      linus 1
  - name: the group tally committed all six records
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group tally 2>/dev/null | awk '$1=="tally" {c+=$4; l+=$6} END {print c, l}'
    expect: "6 0"
    within: 30
solution: |
  mkdir -p ~/lab/clients
  cat > ~/lab/clients/tally.mts <<'EOF'
  import { writeFileSync } from 'node:fs';
  import kafka from '@confluentinc/kafka-javascript';

  const { Kafka } = kafka.KafkaJS;

  const consumer = new Kafka().consumer({
    'bootstrap.servers': 'localhost:9092',
    'group.id': 'tally',
    'auto.offset.reset': 'earliest',
    'log_level': 4,
  });
  const counts = new Map<string, number>();
  let seen = 0;
  let finish = () => {};
  const finished = new Promise<void>((resolve) => { finish = resolve; });
  const deadline = setTimeout(() => process.exit(1), 30000);

  await consumer.connect();
  await consumer.subscribe({ topics: ['votes'] });
  await consumer.run({
    eachMessage: async ({ message }) => {
      const name = message.key?.toString() ?? '?';
      counts.set(name, (counts.get(name) ?? 0) + 1);
      seen++;
      if (seen === 6) finish();
    },
  });
  await finished;
  clearTimeout(deadline);
  const lines = [...counts].sort((a, b) => a[0].localeCompare(b[0])).map(([n, c]) => `${n} ${c}\n`);
  writeFileSync(`${process.env.HOME}/lab/clients/votes.txt`, lines.join(''));
  await consumer.disconnect();
  EOF
  node ~/lab/clients/tally.mts
```
