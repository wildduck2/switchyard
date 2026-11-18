// responder.mts [DELAY_MS] [MODE]: the price service. It reads requests (a SKU as the value)
// from price-requests in the group price-service, and answers each on the topic named in its
// reply-to header, copying its correlation-id header onto the reply. DELAY_MS (default 0)
// makes every answer that slow. MODE is all (answer every request, the default) or fresh
// (skip a request whose deadline header has passed). It stops on SIGINT or SIGTERM, or
// after 300 seconds.
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;
const delay = Number(process.argv[2] ?? 0);
const mode = process.argv[3] ?? 'all';
const prices: Record<string, number> = { tea: 450, coffee: 600, milk: 120 };

// a header's value as text: the client gives a Buffer, or an array for a repeated name
const header = (message: any, name: string): string | undefined => {
  const v = message.headers?.[name];
  return (Array.isArray(v) ? v[0] : v)?.toString();
};

const client = new Kafka();
const consumer = client.consumer({
  'bootstrap.servers': 'localhost:9092',
  'group.id': 'price-service',
  'auto.offset.reset': 'earliest',
  'log_level': 4,
});
const producer = client.producer({
  'bootstrap.servers': 'localhost:9092',
  'linger.ms': 0,
  'log_level': 4,
});

let stopping = false;
const stop = async (why: string) => {
  if (stopping) return;
  stopping = true;
  console.log(`stopping: ${why}`);
  await consumer.disconnect();
  await producer.disconnect();
  process.exit(0);
};
process.on('SIGINT', () => stop('SIGINT'));
process.on('SIGTERM', () => stop('SIGTERM'));
setTimeout(() => stop('300 seconds are up'), 300000);

await producer.connect();
await consumer.connect();
await consumer.subscribe({ topics: ['price-requests'] });
await consumer.run({
  eachMessage: async ({ message }) => {
    const sku = message.value?.toString() ?? '';
    const cid = header(message, 'correlation-id');
    const replyTo = header(message, 'reply-to');
    const deadline = Number(header(message, 'deadline') ?? Infinity);
    // compared with === rather than negated: this file is typed into bash, where an
    // exclamation mark starts history expansion
    if (cid === undefined || cid === '' || replyTo === undefined || replyTo === '') {
      console.log(`no correlation-id or reply-to, skipped: ${sku}`);
      return;
    }
    if (mode === 'fresh' && Date.now() > deadline) {
      console.log(`${cid} ${sku}: past its deadline, skipped`);
      return;
    }
    if (delay > 0) await new Promise((r) => setTimeout(r, delay));
    const price = prices[sku];
    const body = price === undefined ? { sku, error: 'unknown sku' } : { sku, price };
    await producer.send({
      topic: replyTo,
      messages: [{ key: sku, value: JSON.stringify(body), headers: { 'correlation-id': cid } }],
    });
    console.log(`${cid} ${sku}: answered on ${replyTo}`);
  },
});
console.log(`price service running, delay ${delay} ms, mode ${mode}`);
