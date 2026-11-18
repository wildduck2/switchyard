# The last lesson's service: the event type, the producer and the billing worker.
mkdir -p /home/learner/lab/clients
cat > /home/learner/lab/clients/events.mts <<'EOF'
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
cat > /home/learner/lab/clients/place-orders.mts <<'EOF'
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
cat > /home/learner/lab/clients/billing.mts <<'EOF'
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
