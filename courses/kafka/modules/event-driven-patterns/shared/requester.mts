// requester.mts INSTANCE TIMEOUT_MS SKU...: a client of the price service. It reads replies
// from its own topic, price-replies-INSTANCE, in the group requester-INSTANCE, and waits until
// that topic is assigned to it. Then it sends one request per SKU to price-requests, each
// with a new correlation id and the headers correlation-id, reply-to and deadline, and waits
// up to TIMEOUT_MS for each reply. It prints one line per SKU, in the order given: the price,
// the error, or "timeout". A reply whose correlation id it is not waiting for, late or from
// an earlier run, is logged and dropped. It waits 2 seconds more for late replies, then exits.
import { randomUUID } from 'node:crypto';
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;
const [instance, timeoutArg, ...skus] = process.argv.slice(2);
const timeoutMs = Number(timeoutArg);
const replyTopic = `price-replies-${instance}`;

const header = (message: any, name: string): string | undefined => {
  const v = message.headers?.[name];
  return (Array.isArray(v) ? v[0] : v)?.toString();
};

const client = new Kafka();
const producer = client.producer({
  'bootstrap.servers': 'localhost:9092',
  'linger.ms': 0,
  'log_level': 4,
});
const consumer = client.consumer({
  'bootstrap.servers': 'localhost:9092',
  'group.id': `requester-${instance}`,
  'auto.offset.reset': 'earliest',
  'log_level': 4,
});

// the requests in flight: correlation id -> the function that ends the wait with a reply
const pending = new Map<string, (reply: string) => void>();

await producer.connect();
await consumer.connect();
await consumer.subscribe({ topics: [replyTopic] });
await consumer.run({
  eachMessage: async ({ message }) => {
    const cid = header(message, 'correlation-id') ?? '';
    const done = pending.get(cid);
    if (done) {
      pending.delete(cid);
      done(message.value?.toString() ?? '');
    } else {
      console.log(`dropped a reply nobody is waiting for: cid=${cid}`);
    }
  },
});

// a reply that arrives before the consumer has its partition is read late, so wait, at most
// 30 seconds, until the reply topic is assigned before sending anything
for (let i = 0; i < 300 && consumer.assignment().length === 0; i++) {
  await new Promise((r) => setTimeout(r, 100));
}
if (consumer.assignment().length === 0) {
  console.error(`${replyTopic} was not assigned within 30 seconds`);
  process.exit(1);
}

const ask = async (sku: string): Promise<string> => {
  const cid = randomUUID();
  const started = Date.now();
  const reply = new Promise<string>((resolve) => {
    pending.set(cid, resolve);
    setTimeout(() => {
      if (pending.delete(cid)) resolve('timeout');
    }, timeoutMs);
  });
  await producer.send({
    topic: 'price-requests',
    messages: [{
      key: sku,
      value: sku,
      headers: { 'correlation-id': cid, 'reply-to': replyTopic, deadline: String(started + timeoutMs) },
    }],
  });
  const r = await reply;
  const ms = Date.now() - started;
  if (r === 'timeout') return `${sku} timeout cid=${cid} after ${ms}ms`;
  const body = JSON.parse(r);
  return body.error
    ? `${sku} error=${body.error.replace(/ /g, '-')} cid=${cid} ${ms}ms`
    : `${sku} ${body.price} cid=${cid} ${ms}ms`;
};

const lines = await Promise.all(skus.map(ask));
for (const line of lines) console.log(line);
await new Promise((r) => setTimeout(r, 2000)); // late replies arrive now, and are dropped
await consumer.disconnect();
await producer.disconnect();
process.exit(0);
