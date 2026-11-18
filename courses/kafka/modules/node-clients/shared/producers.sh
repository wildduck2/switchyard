# The producing lesson's place.mts, for task setups.
mkdir -p /home/learner/lab/clients
cat > /home/learner/lab/clients/place.mts <<'EOF'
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
