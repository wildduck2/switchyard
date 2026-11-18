mkdir -p /home/learner/lab/schemas
cat > /home/learner/lab/schemas/produce.mts <<'EOF'
// produce.mts TOPIC FILE: send each JSON line of FILE to TOPIC as Avro,
// with the latest schema of the topic's value subject
import { readFileSync } from 'node:fs';
import kafka from '@confluentinc/kafka-javascript';
import sr from '@confluentinc/schemaregistry';

const { Kafka } = kafka.KafkaJS;
const { SchemaRegistryClient, AvroSerializer, SerdeType, SubjectNameStrategyType } = sr;

const [topic, file] = process.argv.slice(2);
const records = readFileSync(file, 'utf8').trim().split('\n').map((line) => JSON.parse(line));

const registry = new SchemaRegistryClient({ baseURLs: ['http://localhost:8081/apis/ccompat/v7'] });
const serializer = new AvroSerializer(registry, SerdeType.VALUE, {
  useLatestVersion: true,
  subjectNameStrategyType: SubjectNameStrategyType.TOPIC,
});

const producer = new Kafka({ kafkaJS: { brokers: ['localhost:9092'] } }).producer();
await producer.connect();
for (const record of records) {
  const value: Buffer = await serializer.serialize(topic, record);
  await producer.send({ topic, messages: [{ key: record.id, value }] });
  console.log(`${record.id}: ${value.length} bytes`);
}
await producer.disconnect();
process.exit(0);
EOF
cat > /home/learner/lab/schemas/consume.mts <<'EOF'
// consume.mts TOPIC COUNT [latest]: read COUNT records of TOPIC from the start,
// decode each value with the schema the registry has for it, and print it
import kafka from '@confluentinc/kafka-javascript';
import sr from '@confluentinc/schemaregistry';

const { Kafka } = kafka.KafkaJS;
const { SchemaRegistryClient, AvroDeserializer, SerdeType, SubjectNameStrategyType } = sr;

const [topic, count, mode] = process.argv.slice(2);
const expected = Number(count);

const registry = new SchemaRegistryClient({ baseURLs: ['http://localhost:8081/apis/ccompat/v7'] });
const deserializer = new AvroDeserializer(registry, SerdeType.VALUE, {
  useLatestVersion: mode === 'latest',
  subjectNameStrategyType: SubjectNameStrategyType.TOPIC,
});

const consumer = new Kafka({ kafkaJS: { brokers: ['localhost:9092'] } }).consumer({
  kafkaJS: { groupId: `reader-${Date.now()}`, fromBeginning: true },
});
// give up after 30 seconds, so the program always returns
const deadline = setTimeout(() => {
  console.error(`gave up after ${seen} of ${expected} records`);
  process.exit(1);
}, 30000);

let seen = 0;
let finish = () => {};
const finished = new Promise<void>((resolve) => { finish = resolve; });

await consumer.connect();
await consumer.subscribe({ topic });
await consumer.run({
  eachMessage: async ({ message }) => {
    const value = await deserializer.deserialize(topic, message.value!);
    console.log(`${message.offset} ${JSON.stringify(value)}`);
    if (++seen === expected) finish();
  },
});
await finished;
clearTimeout(deadline);
await consumer.disconnect();
process.exit(0);
EOF
chown -R learner:learner /home/learner/lab 2>/dev/null || true
