---
id: a-small-service
title: A small service end to end
summary: "Put the module together: a TypeScript type for an OrderPlaced event, checked at run time because Node erases types, a producer that publishes orders keyed by customer, and a billing worker that charges each order once. The worker commits after each event, skips orders it has already charged, survives a crash between the charge and the commit, and stops cleanly; kafka-consumer-groups.sh confirms it. Then how RabbitMQ, NATS, Pulsar, Redpanda and the cloud services' Node clients do the same job."
minutes: 45
objectives:
  - Share an event type between a producer and a consumer, and validate values at run time
  - Publish events keyed by entity, with an idempotent producer and a header naming the event type
  - Make a consumer's effect idempotent with a key it records, so redeliveries and duplicates are skipped
  - Crash the worker between its effect and its commit, restart it, and show nothing was charged twice
  - Use static membership so a restarted worker gets its partitions back at once
  - Compare the Node clients of RabbitMQ, NATS JetStream, Pulsar, Redpanda, Kinesis, SQS, Pub/Sub and Event Hubs
sources:
  - title: "confluent-kafka-javascript 1.11.0: INTRODUCTION.md"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/INTRODUCTION.md
  - title: "librdkafka 2.16.0: CONFIGURATION.md (group.instance.id)"
    url: https://github.com/confluentinc/librdkafka/blob/v2.16.0/CONFIGURATION.md
  - title: "Node.js: modules, TypeScript"
    url: https://nodejs.org/api/typescript.html
  - title: "amqplib"
    url: https://github.com/amqp-node/amqplib
  - title: "RabbitMQ tutorial: work queues (JavaScript)"
    url: https://www.rabbitmq.com/tutorials/tutorial-two-javascript
  - title: "RabbitMQ: clients and developer tools"
    url: https://www.rabbitmq.com/client-libraries/devtools
  - title: "NATS.js"
    url: https://github.com/nats-io/nats.js
  - title: "NATS: ack responses and redelivery"
    url: https://docs.nats.io/learn/jetstream/acknowledgment
  - title: "NATS: publishing to JetStream, deduplication"
    url: https://docs.nats.io/learn/jetstream/publishing
  - title: "Pulsar: Node.js client"
    url: https://pulsar.apache.org/docs/next/client-libraries-node/
  - title: "Pulsar: Node.js client configurations"
    url: https://pulsar.apache.org/docs/next/client-libraries-node-configs/
  - title: "pulsar-client-node"
    url: https://github.com/apache/pulsar-client-node
  - title: "Redpanda: Kafka clients (a vendor source)"
    url: https://docs.redpanda.com/current/develop/kafka-clients/
  - title: "AWS SDK for JavaScript v3: developer guide"
    url: https://docs.aws.amazon.com/sdk-for-javascript/v3/developer-guide/welcome.html
  - title: "Kinesis: develop a KCL consumer in Node.js"
    url: https://docs.aws.amazon.com/streams/latest/dev/kinesis-record-processor-implementation-app-nodejs.html
  - title: "Amazon SQS: visibility timeout"
    url: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html
  - title: "Google Pub/Sub: pull subscriptions"
    url: https://docs.cloud.google.com/pubsub/docs/pull
  - title: "Google Pub/Sub: exactly-once delivery"
    url: https://docs.cloud.google.com/pubsub/docs/exactly-once-delivery
  - title: "Google Pub/Sub Node.js client"
    url: https://github.com/googleapis/google-cloud-node/tree/main/handwritten/pubsub
  - title: "Azure Event Hubs: send and receive with JavaScript"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/event-hubs-node-get-started-send
  - title: "Azure Event Hubs: Apache Kafka protocol support"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/azure-event-hubs-apache-kafka-overview
resources:
  - title: "rabbitmq-stream-js-client"
    url: https://github.com/coders51/rabbitmq-stream-js-client
    kind: tool
    note: A community Node client for RabbitMQ streams, the log-like queue type the RabbitMQ comparison module runs.
  - title: "node-redis"
    url: https://github.com/redis/node-redis
    kind: tool
    note: The Redis client whose XADD, XREADGROUP and XACK give Redis Streams the same producer and worker shape.
---

## The service

A shop's API publishes an event for every order placed; a billing worker charges each order. Three files:

- **`events.mts`**: the event's type, shared by both programs, and a function that checks a value really is one.
- **`place-orders.mts`**: the producer, standing in for the API.
- **`billing.mts`**: the worker, a consumer in the group `billing`. Charging an order means appending a line to a ledger file, standing in for a payment provider or a database.

The rule the worker must keep: **every order charged exactly once**, though Kafka delivers at least once. The tools are the module's: an idempotent producer, a commit after each event, and a record of what has been done, which the worker checks before it acts.

## The event type

```sh runnable
mkdir -p ~/lab/clients
kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic orders --partitions 3
```

```sh runnable
cat > ~/lab/clients/events.mts <<'EOF'
// events.mts: the OrderPlaced event, shared by the producer and the worker
export type OrderPlaced = {
  type: 'OrderPlaced';
  orderId: string;
  customerId: string;
  amountCents: number;
  placedAt: string; // an ISO 8601 time
};

// Node erases the types when it runs a file, so a value read from Kafka is checked here
export function parseOrderPlaced(bytes: Buffer | null): OrderPlaced {
  const v = JSON.parse(bytes?.toString() ?? 'null');
  if (
    v?.type === 'OrderPlaced' &&
    typeof v.orderId === 'string' &&
    typeof v.customerId === 'string' &&
    Number.isInteger(v.amountCents) &&
    typeof v.placedAt === 'string'
  ) {
    return v;
  }
  throw new Error(`not an OrderPlaced event: ${bytes?.toString()}`);
}
EOF
```

- **`export type OrderPlaced`** describes the event: a `type` that is always the string `'OrderPlaced'`, the ids, the amount in cents as an integer (never floating-point money), and the time as an ISO 8601 string, because JSON has no date type.
- Both programs import it, so a field renamed in one place is renamed in both, when the code is type-checked. But **Node does not check types**: it erases them and runs the rest ([Node.js TypeScript](https://nodejs.org/api/typescript.html)). And a value read from Kafka was written by some other program, perhaps an older version or a different team's. So the consumer checks at run time.
- **`parseOrderPlaced`** parses the bytes and checks every field, returning the value as an `OrderPlaced` or throwing. In a bigger system this is what a schema does, checked by the registry's serializers ([[serialization-and-schemas]]), or a validation library such as Zod.

## The producer

```sh runnable
cat > ~/lab/clients/place-orders.mts <<'EOF'
// place-orders.mts COUNT: publish COUNT OrderPlaced events to orders, keyed by customer,
// then publish the last one a second time, as a client that retries a request would
import kafka from '@confluentinc/kafka-javascript';
import type { OrderPlaced } from './events.mts';

const { Kafka } = kafka.KafkaJS;
const count = Number(process.argv[2]);

const producer = new Kafka().producer({
  'bootstrap.servers': 'localhost:9092',
  'client.id': 'shop-api',
  'partitioner': 'murmur2_random',
  'enable.idempotence': true,
  'compression.codec': 'lz4',
  'log_level': 4,
});

const orders: OrderPlaced[] = [];
for (let i = 1; i <= count; i++) {
  orders.push({
    type: 'OrderPlaced',
    orderId: `o-${String(i).padStart(4, '0')}`,
    customerId: `c-${((i - 1) % 6) + 1}`,
    amountCents: 100 * i + 99,
    placedAt: new Date().toISOString(),
  });
}
orders.push(orders[orders.length - 1]); // the retry: the same event again

const toMessage = (o: OrderPlaced) => ({
  key: o.customerId,
  value: JSON.stringify(o),
  headers: { 'event-type': o.type },
});

await producer.connect();
const reports = await Promise.all(
  orders.map((o) => producer.send({ topic: 'orders', messages: [toMessage(o)] })),
);
const perPartition = new Map<number, number>();
for (const [r] of reports) perPartition.set(r.partition, (perPartition.get(r.partition) ?? 0) + 1);
const summary = [...perPartition].sort((a, b) => a[0] - b[0]).map(([p, n]) => `p${p}=${n}`);
console.log(`sent ${orders.length} events: ${summary.join(' ')}`);
await producer.disconnect();
EOF
```

- **`import type { OrderPlaced } from './events.mts'`**: a type-only import, erased entirely when Node runs the file. Node's type stripping needs the `type` keyword here, or it treats the import as a value and fails at run time, and it needs the file's real extension in the import, `.mts`.
- The configuration is the second lesson's: **`murmur2_random`** so the keys land where any Java service would put them, **idempotence** so librdkafka's retries cannot duplicate or reorder, **lz4**, and a `client.id` that names the service.
- **`key: o.customerId`**: every event of one customer goes to one partition, in order. Keying by customer rather than by order keeps a customer's orders in sequence, which billing may need (a refund after its order).
- **`headers: { 'event-type': o.type }`** lets a consumer, or a tool, route or skip an event without parsing its value.
- **`orders.push(orders[orders.length - 1])`** sends the last order a second time. This is the duplicate idempotence does **not** catch: the producer's idempotence drops retries of one send inside librdkafka, but here the application itself sent the event again, as an API does when a client retries a request that timed out. To Kafka they are two records ([[delivery-guarantees]]).
- The program sends all the events concurrently, waits for every report, and counts the events per partition.

```console runnable
$ node ~/lab/clients/place-orders.mts 12
{
  message: '[thrd:main]: Failed to acquire idempotence PID from broker localhost:9092/1: Broker: Coordinator load in progress: retrying',
  fac: 'GETPID',
  timestamp: 1794710664982,
  name: 'shop-api#producer-1'
}
sent 13 events: p0=3 p1=8 p2=2
```

The warning first is the one the second lesson met: the broker had no producer ids ready yet on this new node, and librdkafka retried until it got one. Then the summary: twelve orders for customers `c-1` to `c-6`, twice round, plus the repeat: 13 events. The partitions follow the keys: `c-6` hashes to partition 0 (orders 6 and 12, and 12 again), `c-2` to `c-5` to partition 1, `c-1` to partition 2. A skewed spread, as a handful of keys gives ([[topic-design]]).

```console runnable
$ kcat -b localhost:9092 -C -t orders -p 0 -o beginning -e -q -f '%o %k [%h] %s\n'
%4|1794710665.568|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
0 c-6 [event-type=OrderPlaced] {"type":"OrderPlaced","orderId":"o-0006","customerId":"c-6","amountCents":699,"placedAt":"2026-11-15T02:44:24.923Z"}
1 c-6 [event-type=OrderPlaced] {"type":"OrderPlaced","orderId":"o-0012","customerId":"c-6","amountCents":1299,"placedAt":"2026-11-15T02:44:24.923Z"}
2 c-6 [event-type=OrderPlaced] {"type":"OrderPlaced","orderId":"o-0012","customerId":"c-6","amountCents":1299,"placedAt":"2026-11-15T02:44:24.923Z"}
```

The first line is librdkafka's `CONFWARN` warning on standard error, which kcat prints when its format asks for headers ([[first-steps]]). Offsets 1 and 2 are the same event: same order id, same content, the same `placedAt` to the millisecond. Only the consumer can tell they are one order.

## The worker

```sh runnable
cat > ~/lab/clients/billing.mts <<'EOF'
// billing.mts [CRASH_AFTER]: the billing worker. It reads OrderPlaced events from orders
// in the group billing, charges each order once by appending a line to the ledger
// ~/lab/clients/billing/ledger.txt, and commits after each event. An order already in the
// ledger is skipped, so a redelivered or duplicated event is never charged twice.
// With CRASH_AFTER, it dies after that many charges, before committing the last one.
// It stops on SIGINT or SIGTERM, after 10 seconds with no events, or after 120 seconds.
import { appendFileSync, existsSync, mkdirSync, readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import kafka from '@confluentinc/kafka-javascript';
import { parseOrderPlaced } from './events.mts';

const { Kafka } = kafka.KafkaJS;
const crashAfter = Number(process.argv[2] ?? Infinity);
const dir = `${homedir()}/lab/clients/billing`;
const ledger = `${dir}/ledger.txt`;
mkdirSync(dir, { recursive: true });

// the orders charged already, read back from the ledger: the idempotency keys
const charged = new Set<string>(
  existsSync(ledger)
    ? readFileSync(ledger, 'utf8').split('\n').filter(Boolean).map((l) => l.split(' ')[0])
    : [],
);

const consumer = new Kafka().consumer({
  'bootstrap.servers': 'localhost:9092',
  'group.id': 'billing',
  'group.instance.id': 'billing-1',
  'session.timeout.ms': 10000,
  'client.id': 'billing-worker',
  'auto.offset.reset': 'earliest',
  'enable.auto.commit': false,
  'log_level': 4,
});

let charges = 0;
let stopping = false;
let idle: ReturnType<typeof setTimeout> | undefined;
async function stop(reason: string) {
  if (stopping) return;
  stopping = true;
  console.log(`stopping (${reason}): ${charges} charged in this run, ${charged.size} in the ledger`);
  await consumer.disconnect();
  process.exit(0);
}
const stillBusy = () => {
  clearTimeout(idle);
  idle = setTimeout(() => stop('idle'), 10000);
};
process.on('SIGINT', () => stop('SIGINT'));
process.on('SIGTERM', () => stop('SIGTERM'));
setTimeout(() => stop('time limit'), 120000);

await consumer.connect();
await consumer.subscribe({ topics: ['orders'] });
stillBusy();
await consumer.run({
  eachMessage: async ({ topic, partition, message }) => {
    stillBusy();
    const where = `p${partition} offset ${message.offset}`;
    try {
      const order = parseOrderPlaced(message.value);
      if (charged.has(order.orderId)) {
        console.log(`${where}: ${order.orderId} already charged, skipped`);
      } else {
        appendFileSync(ledger, `${order.orderId} ${order.customerId} ${order.amountCents}\n`);
        charged.add(order.orderId);
        charges++;
        console.log(`${where}: charged ${order.orderId}, ${order.amountCents} cents`);
        if (charges === crashAfter) {
          console.log('crash: charged but not committed');
          process.exit(1);
        }
      }
    } catch (e) {
      // a value that is not an OrderPlaced: log it and move on, or it would block the partition
      console.log(`${where}: skipped, ${(e as Error).message}`);
    }
    await consumer.commitOffsets([{ topic, partition, offset: String(Number(message.offset) + 1) }]);
  },
});
EOF
```

What makes it safe:

- **`charged`**, the idempotency keys: the order ids already in the ledger, read back at start. Before charging, the worker checks the set; after charging, it adds to it. An event for an order already charged is skipped, whether it is a redelivery after a crash or the application's duplicate. In production the ledger is a database table with a unique constraint on the order id, and the check and the charge are one insert that fails on a duplicate; the shape is the same.
- **`'enable.auto.commit': false`** and **`commitOffsets(offset + 1)` after the charge**: the fourth lesson's at-least-once order, work then commit. Whatever is redelivered, the ledger check absorbs.
- **`'group.instance.id': 'billing-1'`** makes the worker a **static member** ([[rebalancing]]): a restarted worker with the same instance id takes its partitions back at once, without a rebalance and without waiting for the dead member's session to expire. With **`'session.timeout.ms': 10000`**, a worker that dies and does not come back loses its partitions after 10 seconds. A static member does not leave the group when it disconnects, which is the point: a restart is not a rebalance.
- **`parseOrderPlaced`** in a `try`: a value that is not an order is logged and committed past. Throwing instead would redeliver it for ever and stop the partition; [[consumer-patterns]] sends such records to a dead-letter topic instead of only logging them.
- **`stop`** on SIGINT, SIGTERM, after 10 seconds without events, or after 2 minutes, so the program always ends. `stillBusy()` restarts the idle timer on each event.
- **`CRASH_AFTER`** ends the process right after the n-th charge, before its commit: the worst moment.

## Run it

The events are already there. Run the worker; it charges, then stops after 10 idle seconds:

```console runnable
$ node ~/lab/clients/billing.mts | sort -t' ' -k1,1 -k3n
p0 offset 0: charged o-0006, 699 cents
p0 offset 1: charged o-0012, 1299 cents
p0 offset 2: o-0012 already charged, skipped
p1 offset 0: charged o-0002, 299 cents
p1 offset 1: charged o-0003, 399 cents
p1 offset 2: charged o-0004, 499 cents
p1 offset 3: charged o-0005, 599 cents
p1 offset 4: charged o-0008, 899 cents
p1 offset 5: charged o-0009, 999 cents
p1 offset 6: charged o-0010, 1099 cents
p1 offset 7: charged o-0011, 1199 cents
p2 offset 0: charged o-0001, 199 cents
p2 offset 1: charged o-0007, 799 cents
stopping (idle): 12 charged in this run, 12 in the ledger
```

`sort -t' ' -k1,1 -k3n` orders the lines by partition, then offset, since the worker reads its three partitions interleaved; the `stopping` line sorts after every `p` line, so it comes last. Twelve charges, one skip: the duplicate of `o-0012`. The ledger and the group agree:

```console runnable
$ wc -l < ~/lab/clients/billing/ledger.txt; cut -d' ' -f1 ~/lab/clients/billing/ledger.txt | sort | uniq -d | wc -l
12
0

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null

GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID                                    HOST            CLIENT-ID
billing         orders          0          3               3               0               billing-1-856b4b31-cf06-4cd8-b421-4e4c25f5f111 /127.0.0.1      billing-worker
billing         orders          1          8               8               0               billing-1-856b4b31-cf06-4cd8-b421-4e4c25f5f111 /127.0.0.1      billing-worker
billing         orders          2          2               2               0               billing-1-856b4b31-cf06-4cd8-b421-4e4c25f5f111 /127.0.0.1      billing-worker
```

`uniq -d` prints only repeated lines, so 0 means no order id is in the ledger twice. Lag 0 on every partition: the committed offsets are the ends. The member still shows after the worker stopped, its `CONSUMER-ID` starting with the instance id `billing-1`: a static member does not leave on disconnect, and the coordinator drops it when its 10-second session expires.

## Crash it

New orders, and a worker that crashes after its third charge, between the charge and the commit:

```console runnable
$ node ~/lab/clients/place-orders.mts 18
sent 19 events: p0=4 p1=12 p2=3

$ node ~/lab/clients/billing.mts 3 > ~/lab/clients/run1.log; tail -1 ~/lab/clients/run1.log
crash: charged but not committed
```

`place-orders.mts 18` publishes orders `o-0001` to `o-0018` again, plus a repeat of `o-0018`: twelve of them already charged, six new, spread as before by customer. No warning this time: the broker has its producer ids now. The crashing worker skipped old orders as it met them, committing past each, and charged three new ones. Each event before the third charge was followed by its commit; the third is charged but its commit never ran, so Kafka will deliver it again. Restart the worker, the same instance id coming back:

```console runnable
$ node ~/lab/clients/billing.mts > ~/lab/clients/run2.log; tail -1 ~/lab/clients/run2.log
stopping (idle): 3 charged in this run, 18 in the ledger

$ cat ~/lab/clients/run1.log ~/lab/clients/run2.log | grep -c 'already charged'
19

$ wc -l < ~/lab/clients/billing/ledger.txt; cut -d' ' -f1 ~/lab/clients/billing/ledger.txt | sort | uniq -d | wc -l
18
0

$ kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk '$1=="billing" {print $3, $4, $5, $6}'
0 7 7 0
1 20 20 0
2 5 5 0
```

The second run charged the last three new orders. Nineteen skips over the two runs. Fourteen are the ones the design predicts: the twelve orders charged before, repeated by the second batch of events; the one the crashed worker charged but did not commit, delivered again; and the repeat of `o-0018`. The other five are redeliveries too, events the worker had already handled once coming round again across the crash and the restart. How many there are, and how the skips split between the runs, depends on timing around the crash and the restart, and can differ when you run it; what does not change is that every one was skipped, because its order id was already in the ledger. Eighteen orders in the ledger, none twice, every partition at its end. The crash cost redeliveries and nothing else, and the restarted worker got its partitions at once, because it came back with the same `group.instance.id`.

What this design does not cover: two workers sharing the group would each read the ledger at start, and after a rebalance one could take over a partition whose recent charges it has not seen. A shared store with the uniqueness check inside it, a database table, closes that; a file read at start-up does not. And the charge and the commit are still two steps; only when the effect is itself a Kafka write can a transaction make the pair atomic ([[transactions-and-exactly-once]]).

```mistakes
- **Trusting TypeScript types on data read from Kafka.** Node erases them; validate every value.
- **Relying on the idempotent producer for application retries.** It drops librdkafka's resends, not a second `send()` of the same event.
- **Keeping the idempotency record only in memory.** A restart forgets it; keep it with the effect, ideally in the same transaction.
- **Throwing on a bad record.** It is redelivered for ever; log it, park it on a dead-letter topic, and commit past it.
- **Static membership with two processes on one `group.instance.id`.** One fences the other; give each instance its own id.
```

## How others do it

Every messaging system has a Node client, and the shape of this service, a producer with an idempotency key and a worker that acknowledges after the work, carries over. What changes is who keeps the position and how a message is acknowledged.

| System | Node client | How the worker acknowledges | Redelivery and duplicates |
| --- | --- | --- | --- |
| Kafka | `@confluentinc/kafka-javascript` (librdkafka) | commits an offset per partition | from the last commit; the consumer deduplicates |
| Redpanda | the same Kafka clients | the same | the same |
| RabbitMQ | `amqplib` (AMQP 0-9-1) | `channel.ack(msg)` per message | unacked messages are requeued when the channel closes |
| NATS JetStream | `@nats-io/transport-node` with `@nats-io/jetstream` | `m.ack()` per message | redelivered after the consumer's ack wait; `Nats-Msg-Id` dedup window on publish |
| Pulsar | `pulsar-client` (a C++ addon) | `consumer.acknowledge(msg)`, per message or cumulative | negative acks and ack timeouts redeliver; dead-letter policy |
| Kinesis | AWS SDK v3 `@aws-sdk/client-kinesis`; the KCL for Node | `checkpointer.checkpoint()` per shard | from the last checkpoint, kept in DynamoDB |
| SQS | AWS SDK v3 `@aws-sdk/client-sqs` | `DeleteMessage` per message | reappears after the visibility timeout; FIFO queues deduplicate for 5 minutes |
| Google Pub/Sub | `@google-cloud/pubsub` | `message.ack()` | redelivered after the ack deadline; exactly-once delivery is an option on pull subscriptions |
| Azure Event Hubs | `@azure/event-hubs`, or a Kafka client | `context.updateCheckpoint(event)` per partition | from the last checkpoint, kept in a blob store |

What the rows say:

- **Redpanda** speaks the Kafka protocol, so this module's programs run against it unchanged with `bootstrap.servers` pointed at it. Its documentation lists KafkaJS and confluent-kafka-javascript among the validated clients for Node.js, and says clients it has not validated "remain compatible", "particularly those based on librdkafka", within its stated limitations, such as no server-side part of KIP-890, the newer transaction protocol, so Kafka 4 clients fall back to the original one ([Redpanda, a vendor source](https://docs.redpanda.com/current/develop/kafka-clients/)). [[redpanda-compared]] runs it.
- **RabbitMQ** in Node is usually **`amqplib`**, "an AMQP 0-9-1 client for Node.JS v18+", with a promise API and a callback API like this client's two ([amqplib](https://github.com/amqp-node/amqplib)); only 0.10.7 and later work with RabbitMQ 4.1 and newer. The work-queue tutorial's worker is this module's worker in AMQP terms: `channel.prefetch(1)` to take one message at a time, a durable queue, and `channel.ack(msg)` after the work, so a worker that dies has its message requeued for another ([tutorial](https://www.rabbitmq.com/tutorials/tutorial-two-javascript)). The broker tracks every message, so there are no offsets to commit, and no replay once acknowledged. RabbitMQ's streams, its log-like queues, have a separate client, rabbitmq-stream-js-client; RabbitMQ lists both Node clients among its community tools, not among the clients its team supports ([developer tools](https://www.rabbitmq.com/client-libraries/devtools)).
- **NATS** has rebuilt its JavaScript clients as modules: a transport (`@nats-io/transport-node` for Node) and feature modules such as `@nats-io/jetstream` ([NATS.js](https://github.com/nats-io/nats.js)). A JetStream consumer is a server-side object with its own position and an ack policy; a worker pulls messages and acks each, and one not answered within `AckWait`, 30 seconds by default, is delivered again ([ack responses and redelivery](https://docs.nats.io/learn/jetstream/acknowledgment)). Publishers set a `Nats-Msg-Id` header and the stream refuses a repeated id within its duplicate window, two minutes by default ([publishing](https://docs.nats.io/learn/jetstream/publishing)), which would have caught this lesson's repeated order on the way in.
- **Pulsar**'s Node client is "a C++ addon that depends on the Pulsar C++ client" ([pulsar-client-node](https://github.com/apache/pulsar-client-node)), the same design as librdkafka under this client. Subscriptions decide the sharing: exclusive, failover, shared or key-shared, and acknowledgement is per message or cumulative, with negative acknowledgements, an ack timeout and a dead-letter policy built in ([Node.js client configurations](https://pulsar.apache.org/docs/next/client-libraries-node-configs/)).
- **Kinesis** is written to with the AWS SDK v3 (`PutRecords`), and read best with the Kinesis Client Library, which is Java: "if you install the KCL for Node.js and write your consumer app entirely in Node.js, you still need Java installed on your system because of the MultiLangDaemon" ([KCL for Node.js](https://docs.aws.amazon.com/streams/latest/dev/kinesis-record-processor-implementation-app-nodejs.html)). Its checkpoints play the part of commits, and the guide warns the same way: "your consumer should account for the possibility that a data record might be processed more than one time".
- **SQS** has no consumer groups or offsets. A worker calls `ReceiveMessage`, the message becomes invisible for the visibility timeout, and the worker deletes it when done; if it does not, "the message becomes visible again in the queue and can be retrieved by another consumer" ([visibility timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)). Standard queues deliver at least once, so the ledger check is still needed.
- **Google Pub/Sub**'s Node client streams messages to a `'message'` handler, and the handler calls `message.ack()`; a message not acked before its deadline is delivered again. Pull subscriptions, and only they, can turn on exactly-once delivery, under which "no redelivery occurs after the message is successfully acknowledged" ([exactly-once delivery](https://docs.cloud.google.com/pubsub/docs/exactly-once-delivery)).
- **Azure Event Hubs** is a partitioned log, like Kafka. Its own SDK's consumer reads partitions and stores checkpoints in a blob container; and on the Standard, Premium and Dedicated tiers it also offers a Kafka endpoint, so "you can often use an event hub's Kafka endpoint from your applications without any code changes", with Kafka features such as compression and transactions limited to some tiers ([Event Hubs for Kafka](https://learn.microsoft.com/en-us/azure/event-hubs/azure-event-hubs-apache-kafka-overview)). This module's client works against it with SASL settings.
- **Redis Streams**, through a client such as node-redis, has the same worker: `XREADGROUP` to take entries, `XACK` after the work, and pending entries to claim when a worker dies ([[pulsar-and-the-rest]]).

When you would pick each, for a Node service like this one:

- **Kafka or Redpanda** when the events are a log several services read at their own pace and replay, and per-key order matters.
- **RabbitMQ** when the job is a work queue, each message done once by one worker, with per-message acknowledgement and routing.
- **NATS JetStream** when you want a light server, per-message acks and publish-side deduplication, and a client that also runs in browsers.
- **Pulsar** when you want both queue and log subscriptions on one topic, and per-message acknowledgement on a log.
- **SQS** when a managed queue is enough and you are on AWS; **Kinesis** for a managed log on AWS, accepting the Java-based KCL.
- **Pub/Sub** on Google Cloud, when exactly-once delivery to a pull subscriber saves the deduplication step.
- **Event Hubs** on Azure, especially with existing Kafka clients pointed at its Kafka endpoint.

## Practice

```quiz
id: ss-types
question: Why does the worker check each event with `parseOrderPlaced` although both programs share the `OrderPlaced` type?
options:
  - TypeScript requires it
  - text: Node erases types when it runs a file, and the bytes in Kafka may come from any producer
    correct: true
  - JSON.parse cannot read integers
  - The client returns values as strings
explain: Types check your code, not other programs' data.
```

```quiz
id: ss-idem-producer
question: "The API sends the same OrderPlaced event twice, because a client retried a request. Does `enable.idempotence` stop the second copy?"
options:
  - Yes, the broker drops it
  - text: No; idempotence drops librdkafka's own resends of a batch, not a second `send()` by the application
    correct: true
  - Yes, if the key is the same
  - Only with acks=all
explain: The consumer must recognise the duplicate by its order id.
```

```quiz
id: ss-crash
question: "The worker charges an order and crashes before committing. What happens after the restart?"
options:
  - The order is lost
  - text: The event is delivered again and skipped, because the order id is already in the ledger
    correct: true
  - The order is charged twice
  - The group skips to the end of the partition
explain: At-least-once delivery plus an idempotent effect gives each order one charge.
```

```quiz
id: ss-static
question: What does `group.instance.id` give the billing worker?
options:
  - Exactly-once processing
  - text: A restarted worker with the same id gets its partitions back at once, without a rebalance
    correct: true
  - Several workers can share one id
  - Its commits become transactional
explain: That is static membership; the member does not leave the group on disconnect.
```

```quiz
id: ss-sqs
question: In SQS, what plays the part of a Kafka commit?
options:
  - text: Deleting the message after processing it
    correct: true
  - Changing the visibility timeout to zero
  - A checkpoint in DynamoDB
  - Nothing; SQS deletes messages on delivery
explain: A message not deleted within its visibility timeout becomes visible again.
```

```task
id: ss-run
title: Run the billing service
goal: |
  Publish 9 orders with `~/lab/clients/place-orders.mts`, then run `~/lab/clients/billing.mts` until it stops on its own, so that every order is charged once and the group `billing` has nothing left to read.
folder: /home/learner/lab/clients
setup: |
  @include shared/kafka.sh
  @include shared/service.sh
  stop_programs
  drop_group billing
  fresh_topic orders 3
  rm -rf /home/learner/lab/clients/billing
hints:
  - "`node ~/lab/clients/place-orders.mts 9` publishes 10 events: 9 orders and a repeat."
  - "`node ~/lab/clients/billing.mts` stops after 10 seconds without events."
checks:
  - name: the ledger holds 9 orders, none twice
    run: f=/home/learner/lab/clients/billing/ledger.txt; echo "$(wc -l < $f) $(cut -d' ' -f1 $f | sort | uniq -d | wc -l)"
    expect: "9 0"
  - name: billing has committed every event, 10 in all
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk '$1=="billing" {c+=$4; l+=$6} END {print c, l}'
    expect: "10 0"
    within: 30
solution: |
  node ~/lab/clients/place-orders.mts 9
  node ~/lab/clients/billing.mts
```

```task
id: ss-crash-recover
title: Crash and recover
goal: |
  Publish 8 orders, run `~/lab/clients/billing.mts 3` so it crashes after its third charge, then run `~/lab/clients/billing.mts` again until it stops on its own, saving the second run's output to `~/lab/clients/run2.log`. Every order must end up charged once.
folder: /home/learner/lab/clients
setup: |
  @include shared/kafka.sh
  @include shared/service.sh
  stop_programs
  drop_group billing
  fresh_topic orders 3
  rm -rf /home/learner/lab/clients/billing
  rm -f /home/learner/lab/clients/run2.log
hints:
  - "`node ~/lab/clients/place-orders.mts 8`, then `node ~/lab/clients/billing.mts 3`."
  - "`node ~/lab/clients/billing.mts > ~/lab/clients/run2.log`"
checks:
  - name: the ledger holds 8 orders, none twice
    run: f=/home/learner/lab/clients/billing/ledger.txt; echo "$(wc -l < $f) $(cut -d' ' -f1 $f | sort | uniq -d | wc -l)"
    expect: "8 0"
  - name: the second run charged the other five orders and ended idle
    run: tail -1 /home/learner/lab/clients/run2.log
    expect: "stopping (idle): 5 charged in this run, 8 in the ledger"
  - name: the second run skipped at least the redelivered event and the repeat
    run: n=$(grep -c 'already charged, skipped' /home/learner/lab/clients/run2.log); [ "$n" -ge 2 ] && echo "at least 2"
    expect: at least 2
  - name: billing has committed every event, 9 in all
    run: kafka-consumer-groups.sh --bootstrap-server localhost:9092 --describe --group billing 2>/dev/null | awk '$1=="billing" {c+=$4; l+=$6} END {print c, l}'
    expect: "9 0"
    within: 30
solution: |
  node ~/lab/clients/place-orders.mts 8
  node ~/lab/clients/billing.mts 3
  node ~/lab/clients/billing.mts > ~/lab/clients/run2.log
```
