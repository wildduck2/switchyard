# The consumer programs of the consuming and offsets lessons, for task setups.
mkdir -p /home/learner/lab/clients
cat > /home/learner/lab/clients/read.mts <<'EOF'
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
cat > /home/learner/lab/clients/careful.mts <<'EOF'
// careful.mts TOPIC GROUP COUNT [CRASH_AT]: read COUNT records of TOPIC in GROUP with
// automatic commits off. Each record is processed (appended to ~/lab/clients/processed.txt)
// and then committed. With CRASH_AT, the program dies right after processing the record at
// that offset, before committing it.
import { appendFileSync } from 'node:fs';
import { homedir } from 'node:os';
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;
const [topic, group, count, crashAt] = process.argv.slice(2);
const want = Number(count);
const out = `${homedir()}/lab/clients/processed.txt`;

const consumer = new Kafka().consumer({
  'bootstrap.servers': 'localhost:9092',
  'group.id': group,
  'auto.offset.reset': 'earliest',
  'enable.auto.commit': false,
  // short, so that a member that died is dropped from the group after 6 seconds, not 45
  'session.timeout.ms': 6000,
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
  eachMessage: async ({ topic, partition, message }) => {
    appendFileSync(out, `${message.value?.toString()}\n`);
    console.log(`processed p${partition} offset ${message.offset}`);
    if (message.offset === crashAt) {
      console.log('crash before the commit');
      process.exit(1);
    }
    // commit the next offset to read, not the one just processed
    await consumer.commitOffsets([{ topic, partition, offset: String(Number(message.offset) + 1) }]);
    seen++;
    if (seen === want) finish();
  },
});
await finished;
clearTimeout(deadline);
await consumer.disconnect();
EOF
cat > /home/learner/lab/clients/worker.mts <<'EOF'
// worker.mts TOPIC GROUP: print the records of TOPIC as a member of GROUP until SIGINT or
// SIGTERM, then leave the group cleanly. A record whose value is "pause" pauses its
// partition for 3 seconds. The worker also stops by itself after 120 seconds.
import kafka from '@confluentinc/kafka-javascript';

const { Kafka } = kafka.KafkaJS;
const [topic, group] = process.argv.slice(2);
const t0 = Date.now();
const at = () => `${((Date.now() - t0) / 1000).toFixed(1)}s`;

const consumer = new Kafka().consumer({
  'bootstrap.servers': 'localhost:9092',
  'group.id': group,
  'auto.offset.reset': 'earliest',
  'log_level': 4,
});

let stopping = false;
async function shutdown(reason: string) {
  if (stopping) return;
  stopping = true;
  console.log(`${at()} ${reason}: leaving the group`);
  await consumer.disconnect();
  console.log(`${at()} disconnected`);
  process.exit(0);
}
process.on('SIGINT', () => shutdown('SIGINT'));
process.on('SIGTERM', () => shutdown('SIGTERM'));
setTimeout(() => shutdown('time limit'), 120000);

await consumer.connect();
await consumer.subscribe({ topics: [topic] });
await consumer.run({
  eachMessage: async ({ partition, message, pause }) => {
    const value = message.value?.toString();
    console.log(`${at()} p${partition} offset ${message.offset}: ${value}`);
    if (value === 'pause') {
      const resume = pause();
      console.log(`${at()} paused p${partition}`);
      setTimeout(() => {
        console.log(`${at()} resuming p${partition}`);
        resume();
      }, 3000);
    }
  },
});
console.log(`${at()} running`);
EOF
