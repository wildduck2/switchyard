---
id: wire-format-and-serializers
title: The wire format and the serializers
summary: "A registry-aware serializer writes five bytes before every value: a zero, then the schema id in four big-endian bytes. Write a TypeScript producer and consumer with @confluentinc/kafka-javascript and @confluentinc/schemaregistry, send Avro orders through the lab registry, take a record apart byte by byte with kcat and od, watch the serializer refuse a bad value, and do the same with JSON Schema. Then the Protobuf message indexes, the newer schema-id-in-a-header format, and why production producers do not register schemas themselves."
minutes: 45
objectives:
  - "Lay out the Confluent wire format: magic byte, schema id, Protobuf message indexes, payload"
  - Write a producer that serializes with the subject's latest schema, and a consumer that decodes by schema id
  - Read a record's schema id from its bytes and look the schema up
  - See the serializer validate a value before it is sent, in Avro and in JSON Schema
  - Choose between auto-registering schemas and registering them ahead, and say what the clients cache
sources:
  - title: "Confluent: formats, serializers and deserializers (wire format)"
    url: https://docs.confluent.io/platform/current/schema-registry/fundamentals/serdes-develop/index.html
  - title: "@confluentinc/schemaregistry 1.11.0 README"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/schemaregistry/README.md
  - title: "@confluentinc/schemaregistry 1.11.0: serde.ts (wire format, subject name strategies)"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/schemaregistry/serde/serde.ts
  - title: "@confluentinc/schemaregistry 1.11.0: avro.ts"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/schemaregistry/serde/avro.ts
  - title: "@confluentinc/schemaregistry 1.11.0: json.ts"
    url: https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/schemaregistry/serde/json.ts
  - title: "Apicurio Registry: Confluent Schema Registry compatibility API"
    url: https://github.com/Apicurio/apicurio-registry/blob/3.3.4/docs/modules/ROOT/pages/getting-started/assembly-confluent-schema-registry-compatibility.adoc
resources:
  - title: "confluent-kafka-javascript"
    url: https://github.com/confluentinc/confluent-kafka-javascript
    kind: reference
    note: The Node client and its KafkaJS-style API, which the Node clients module covers in full.
---

## Five bytes in front

A schema-aware serializer does three things for each value: it finds the id of the schema it writes with, encodes the value with that schema, and puts the id in front. The layout is the **Confluent wire format** ([Confluent serdes](https://docs.confluent.io/platform/current/schema-registry/fundamentals/serdes-develop/index.html)), which every registry in the last lesson's table and every Confluent serializer, in any language, uses:

| Bytes | Content |
| --- | --- |
| 0 | the **magic byte** (Confluent's table calls it the version byte), "Confluent serialization format version number, which is `0` when using the schema ID, the default" |
| 1 to 4 | the **schema id**, "4-byte schema ID as returned by Schema Registry"; "the schema ID uses big-endian ordering" |
| 5 to x | for Protobuf only, the **message indexes**: which message in the `.proto` this is; empty for Avro and JSON Schema |
| the rest | the value, encoded with that schema |

So an Avro value costs 5 bytes more than the last lesson's hand-made 18: 23 bytes for the order. This lesson writes the programs that produce and read it.

## The lab

Each lesson starts without the registry, so start it, register the order schema again, and make a topic:

```sh runnable
klab registry
mkdir -p ~/lab/schemas
cat > ~/lab/schemas/order-v1.avsc <<'EOF'
{
  "type": "record",
  "name": "Order",
  "namespace": "shop",
  "fields": [
    {"name": "id", "type": "string"},
    {"name": "customer", "type": "string"},
    {"name": "amount_cents", "type": "long"},
    {"name": "currency", "type": "string"}
  ]
}
EOF
kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic orders --partitions 1
```

Three orders to send, one JSON object per line (the JSON Lines format), the same fields the schema declares:

```sh runnable
cat > ~/lab/schemas/orders-v1.jsonl <<'EOF'
{"id":"o-1001","customer":"c-42","amount_cents":1999,"currency":"EUR"}
{"id":"o-1002","customer":"c-7","amount_cents":250,"currency":"EUR"}
{"id":"o-1003","customer":"c-42","amount_cents":120000,"currency":"USD"}
EOF
```

## A producer

The `typescript-kafka` add-on installs two packages, both linked into `~/node_modules` so any file under your home can import them: `@confluentinc/kafka-javascript` 1.11.0, Confluent's Node client for Kafka, and `@confluentinc/schemaregistry` 1.11.0, its registry client with Avro, Protobuf and JSON Schema serializers. Node 24 runs TypeScript files directly, stripping the types.

```sh runnable
cat > ~/lab/schemas/produce.mts <<'EOF'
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
```

Line by line:

- **`.mts`** tells Node the file is an ES module whatever any `package.json` says, so `import` and top-level `await` work. Both packages are CommonJS, so they are imported whole (`import kafka from ...`) and their parts taken out with destructuring.
- **`kafka.KafkaJS`** is the client's KafkaJS-style API: `Kafka`, `producer()`, `send()`. The client underneath is librdkafka.
- **`process.argv.slice(2)`** is the command line after `node produce.mts`: the topic and the file. The file is read, split into lines, and each line parsed into an object.
- **`SchemaRegistryClient`** talks to the registry. **`baseURLs`** is the API's root, here Apicurio's Confluent-compatible path; on Confluent Schema Registry it would be `http://host:8081`. The client caches what it fetches.
- **`AvroSerializer(registry, SerdeType.VALUE, ...)`** serializes values; `SerdeType.KEY` would make a key serializer, which uses the `-key` subject.
- **`useLatestVersion: true`**: write with the newest schema of the subject, `GET /subjects/orders-value/versions/latest`. This producer never registers anything.
- **`subjectNameStrategyType: SubjectNameStrategyType.TOPIC`**: the TopicNameStrategy, so the subject is `orders-value`. Version 1.11 of this client defaults to an `ASSOCIATED` strategy that first asks the registry which subject is associated with the topic, a newer Confluent API that Apicurio does not have; on a 404 it falls back to the topic name ([serde.ts](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/schemaregistry/serde/serde.ts)). Naming the strategy skips that lookup and says what the program does.
- **`serializer.serialize(topic, record)`** returns a `Buffer`: the five header bytes and the Avro encoding. It checks the record against the schema first and throws if it does not fit.
- **`producer.send({ topic, messages: [{ key, value }] })`** sends one record; the key is the order id as a plain string, with no schema. Awaiting each send keeps the program simple; a real producer would pass many messages to one `send()` and let them batch ([[producer-basics]]).
- **`process.exit(0)`** ends the program at once, rather than wait for the registry client's idle HTTP connections to close.

Run it before the schema is registered:

```console runnable
$ node ~/lab/schemas/produce.mts orders ~/lab/schemas/orders-v1.jsonl 2>&1 | grep -m1 -o "Subject 'orders-value' not found.*"
Subject 'orders-value' not found.; Error code: 40401
```

The program died with an uncaught `RestError`, and `grep -o` keeps just its message: Apicurio's own text, `Subject 'orders-value' not found.`, with `; Error code: 40401` added by the client. The serializer asked for the latest version of `orders-value` and the registry answered 404 with error code 40401, "Subject not found". Nothing was sent: a producer configured this way cannot write to a topic whose schema nobody registered. Register it and run again:

```console runnable
$ jq -n --rawfile schema ~/lab/schemas/order-v1.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/orders-value/versions
{"id":1}

$ node ~/lab/schemas/produce.mts orders ~/lab/schemas/orders-v1.jsonl
{
  message: 'Producer connected',
  name: 'rdkafka#producer-1',
  fac: 'BINDING',
  timestamp: 1794714820521
}
o-1001: 23 bytes
o-1002: 22 bytes
o-1003: 24 bytes
{
  message: 'Producer disconnected',
  name: 'rdkafka#producer-1',
  fac: 'BINDING',
  timestamp: 1794714820607
}
```

The objects in braces are the client's own log lines, not the program's. Its KafkaJS-style API logs a connect, a disconnect and each rebalance at info level, as an object with the `message`, the client's `name`, `fac` and a `timestamp` in milliseconds. They go to standard output with `console.info`, mixed with the program's own lines; `kafkaJS: { logLevel: logLevel.NOTHING }` in the client's config would silence them, and this lesson leaves them on. Node runs the `.mts` file with no warning about type stripping.

23 bytes for the first order: the 18 bytes of the last lesson plus the 5-byte header. The others differ by their values: `c-7` is one character shorter, and 120000 takes three varint bytes where 1999 took two.

## Take a record apart

kcat prints the value's raw bytes with `-f '%s'`, and `od` shows them:

```console runnable
$ kcat -b localhost:9092 -C -t orders -o 0 -c 1 -e -q -f '%s' | od -An -tx1
 00 00 00 00 01 0c 6f 2d 31 30 30 31 08 63 2d 34
 32 9e 1f 06 45 55 52
```

- **`-o 0 -c 1`**: start at offset 0 and read one record; **`-f '%s'`** prints only the value, with no newline after it.
- **`00`**: the magic byte.
- **`00 00 00 01`**: the schema id, 1, big-endian.
- **`0c 6f 2d 31 30 30 31 ...`**: the Avro encoding, byte for byte what the last lesson wrote with `printf`.

Check that claim, and turn the id into a number:

```console runnable
$ kcat -b localhost:9092 -C -t orders -o 0 -c 1 -e -q -f '%s' | tail -c +6 > ~/lab/schemas/o-1001.payload

$ printf '\014o-1001\010c-42\236\037\006EUR' | cmp - ~/lab/schemas/o-1001.payload && echo same
same

$ id=$(( 0x$(kcat -b localhost:9092 -C -t orders -o 0 -c 1 -e -q -f '%s' | head -c 5 | tail -c 4 | od -An -tx1 | tr -d ' \n') )); echo $id
1

$ curl -s http://localhost:8081/apis/ccompat/v7/schemas/ids/$id | jq -r .schema | jq -r '.namespace + "." + .name'
shop.Order
```

- **`tail -c +6`** keeps everything from the sixth byte on: the payload without its header. `cmp -` compares standard input with the file and prints nothing when they match, so `&& echo same` runs.
- **`head -c 5 | tail -c 4`** keeps bytes 1 to 4, the id; `od -An -tx1 | tr -d ' \n'` turns them into the hex digits `00000001`, and the shell's `$(( 0x... ))` reads them as a number.
- **`GET /schemas/ids/1`** is exactly what a deserializer calls, once, before it caches the answer.

This is how to debug a topic when a consumer fails with "unknown magic byte": the first byte is not `00`, so the value was not written by a registry-aware serializer at all, typically a console producer or an old service writing plain JSON. A plain-JSON value starts with `7b`, the `{`.

## A consumer

```sh runnable
cat > ~/lab/schemas/consume.mts <<'EOF'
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
```

- **`AvroDeserializer`** reads the magic byte and the id, fetches the schema by id (`GET /schemas/ids/1`), and decodes with it. It needs no schema of its own: by default the writer's schema is the reader's schema.
- **`useLatestVersion: mode === 'latest'`**: with `latest` on the command line, the deserializer also fetches the subject's latest version and uses it as the **reader's schema**, resolving each record's writer schema against it by Avro's rules. The next lesson uses that.
- **`groupId: reader-<time>`**: a new consumer group on every run, so **`fromBeginning: true`**, which applies to a group with no committed offset (or one that is out of range), always starts at offset 0. The client wants it in the consumer's config; passed to `subscribe()` it is an error. [[consumer-groups]] explains groups and offsets.
- **`eachMessage`** is called for each record. **`message.value!`** is the value's bytes (`!` tells TypeScript it is not null), **`message.offset`** its offset, as a string.
- **`deadline`**: a timer that ends the program after 30 seconds if fewer than `COUNT` records arrive, the same job `--timeout-ms` does for the console consumer. The timer is cleared once all records are in.
- **`finished`** is a promise that `eachMessage` resolves after the last expected record; the program waits for it, then leaves the group and exits.

```console runnable
$ node ~/lab/schemas/consume.mts orders 3
{
  message: 'Consumer connected',
  name: 'rdkafka#consumer-1',
  fac: 'BINDING',
  timestamp: 1794714821599
}
{
  message: "Received rebalance event with message: 'Local: Assign partitions' and 1 partition(s), isLost: false",
  name: 'rdkafka#consumer-1',
  fac: 'BINDING',
  timestamp: 1794714827466
}
0 {"id":"o-1001","customer":"c-42","amount_cents":1999,"currency":"EUR"}
1 {"id":"o-1002","customer":"c-7","amount_cents":250,"currency":"EUR"}
2 {"id":"o-1003","customer":"c-42","amount_cents":120000,"currency":"USD"}
{
  message: "Received rebalance event with message: 'Local: Revoke partitions' and 1 partition(s), isLost: false",
  name: 'rdkafka#consumer-1',
  fac: 'BINDING',
  timestamp: 1794714827665
}
{
  message: 'Consumer disconnected',
  name: 'rdkafka#consumer-1',
  fac: 'BINDING',
  timestamp: 1794714827681
}
```

The client logs as the producer did: `Consumer connected`, then a rebalance event once the group has given this consumer its one partition (`Local: Assign partitions`, `isLost: false`), a few seconds later because joining a group takes that long. After the last record it logs `Consumer disconnected`. Each record line is its offset and the decoded value as JSON, so a script that wants only the records keeps the lines that start with a number.

The values come back as the objects that went in. Avro `long` arrives as a JavaScript number, exact up to 2^53; larger values need the decoder's `long` type replaced, which avsc, the Avro library underneath, supports.

## The serializer refuses bad values

Validation happens in the producer, before anything is sent:

```console runnable
$ printf '%s\n' '{"id":"o-1004","customer":"c-9","amount_cents":"45.00","currency":"EUR"}' > ~/lab/schemas/bad.jsonl

$ node ~/lab/schemas/produce.mts orders ~/lab/schemas/bad.jsonl 2>&1 | grep -m1 -o 'Invalid message at [^$].*'
Invalid message at amount_cents, expected "long", got "45.00"

$ kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic orders
orders:0:3
```

The amount is a string, the schema says `long`, and `serialize()` threw a `SerializationError` before `send()` was called. **`Invalid message at amount_cents, expected "long", got "45.00"`** names the field that failed, the type the schema wants there and the value it got. When a Node program dies of an uncaught error, Node first prints the file and the source line that threw, which here is the template of this same message (`Invalid message at ${path.join('.')}, ...`); the pattern `[^$]` after `at ` skips that line, since the template has a `$` where the field name goes, and `grep -m1` stops at the filled-in message. The topic still ends at offset 3. Compare the first lesson, where the broker took anything.

## The same with JSON Schema

JSON Schema works the same way, with the JSON text as the payload. Register a schema under `orders-json-value`, then send one good and one bad value with `JsonSerializer` and `validate: true`:

```sh runnable
cat > ~/lab/schemas/order.schema.json <<'EOF'
{
  "$schema": "http://json-schema.org/draft-07/schema#",
  "title": "Order",
  "type": "object",
  "properties": {
    "id": {"type": "string"},
    "amount_cents": {"type": "integer"}
  },
  "required": ["id", "amount_cents"]
}
EOF
cat > ~/lab/schemas/send-json.mts <<'EOF'
// send-json.mts: send one good and one bad order to orders-json as JSON Schema
import kafka from '@confluentinc/kafka-javascript';
import sr from '@confluentinc/schemaregistry';

const { Kafka } = kafka.KafkaJS;
const { SchemaRegistryClient, JsonSerializer, SerdeType, SubjectNameStrategyType } = sr;

const registry = new SchemaRegistryClient({ baseURLs: ['http://localhost:8081/apis/ccompat/v7'] });
const serializer = new JsonSerializer(registry, SerdeType.VALUE, {
  useLatestVersion: true,
  validate: true,
  subjectNameStrategyType: SubjectNameStrategyType.TOPIC,
});
const producer = new Kafka({ kafkaJS: { brokers: ['localhost:9092'] } }).producer();
await producer.connect();
for (const order of [{ id: 'o-2001', amount_cents: 700 }, { id: 'o-2002' }]) {
  try {
    const value = await serializer.serialize('orders-json', order);
    await producer.send({ topic: 'orders-json', messages: [{ value }] });
    console.log(`${order.id}: sent`);
  } catch (e) {
    console.log(`${order.id}: ${(e as Error).message}`);
  }
}
await producer.disconnect();
process.exit(0);
EOF
kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic orders-json --partitions 1
```

```console runnable
$ jq -n --rawfile schema ~/lab/schemas/order.schema.json '{schemaType: "JSON", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/orders-json-value/versions
{"id":2}

$ node ~/lab/schemas/send-json.mts
{
  message: 'Producer connected',
  name: 'rdkafka#producer-1',
  fac: 'BINDING',
  timestamp: 1794714832308
}
o-2001: sent
o-2002: Invalid message: [{"instancePath":"","schemaPath":"#/required","keyword":"required","params":{"missingProperty":"amount_cents"},"message":"must have required property 'amount_cents'"}]
{
  message: 'Producer disconnected',
  name: 'rdkafka#producer-1',
  fac: 'BINDING',
  timestamp: 1794714832383
}

$ kcat -b localhost:9092 -C -t orders-json -o 0 -c 1 -e -q -f '%s' | od -An -c
  \0  \0  \0  \0 002   {   "   i   d   "   :   "   o   -   2   0
   0   1   "   ,   "   a   m   o   u   n   t   _   c   e   n   t
   s   "   :   7   0   0   }
```

- **`JsonSerializer`** takes the same options as the Avro one, plus **`validate: true`**, which checks each value against the schema with the Ajv validator before encoding. Without it, the JSON Schema serializer only prefixes the id.
- **`(e as Error).message`**: `as` is a TypeScript cast, erased at run time. The message is `Invalid message: ` followed by Ajv's list of errors as JSON; the error's own `message` field reads `must have required property 'amount_cents'`.
- The client logs `Producer connected` and `Producer disconnected` around the program's two lines, as before.
- The dump shows the same five-byte header, `\0 \0 \0 \0 002` (magic byte and id 2, `od -c` printing byte 2 in octal), then plain JSON text. A JSON Schema topic is readable in any tool that skips five bytes.

## Protobuf's message indexes

A `.proto` file can define several messages, nested ones too, so a Protobuf value carries, after the id, which message it is: "an array of indexes that correspond to the message type" ([Confluent serdes](https://docs.confluent.io/platform/current/schema-registry/fundamentals/serdes-develop/index.html)). The array is a count followed by the indexes, each a zig-zag varint as in Avro, and the common case, the first message in the file, is written as the single byte `00` ([serde.ts](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/schemaregistry/serde/serde.ts), `writeMessageIndexes`). So the last lesson's 22-byte Protobuf order travels as `00`, the four id bytes, `00`, and the 22 bytes: 28 in all. The Protobuf serializer works from generated message classes (`@bufbuild/protobuf` in Node), which is why this lesson's programs use Avro and JSON Schema.

## Ids in headers

The format above puts the id in the value. "As of Confluent Platform 8.1.1, you can change the wire format so the serializer doesn't write the schema ID in the payload prefix" ([Confluent serdes](https://docs.confluent.io/platform/current/schema-registry/fundamentals/serdes-develop/index.html)):

- The id goes in a record header, `__value_schema_id` for values or `__key_schema_id` for keys, and the value is the bare payload.
- The header holds the byte `01`, the version that means "schema GUID", then a 16-byte schema **GUID** in place of the 4-byte id, then the message indexes for Protobuf.
- Deserializers "look for the schema GUID in the header first. If the header doesn't have the GUID, the deserializer looks for the schema ID in the payload prefix."

This client does the same ([serde.ts](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/schemaregistry/serde/serde.ts)): its deserializer checks the header first and falls back to the prefix, and accepts either version byte there, `00` with an id or `01` with a GUID. Its serializer writes the prefix unless you set `schemaIdSerializer: HeaderSchemaIdSerializer`.

Headers keep the value untouched, which helps tools that read values as plain Avro or JSON. The 5-byte prefix stays the default and is what you will meet in almost every existing topic.

## Who registers schemas

Two ways to get a schema into the registry:

- **The producer registers it** (`autoRegisterSchemas: true`, off unless set in this client; in the Java serializer, `auto.register.schemas`, on by default there). Each producer registers its schema on first use. Convenient in development; in production any service can create a new version, and a typo becomes version 7 of a subject other teams read.
- **A pipeline registers it, producers only look it up** (`useLatestVersion: true`, or a fixed `useSchemaId`). Confluent's guide says `use.latest.version` "applies only when `auto.register.schemas` is `false`" and recommends that pair for topics that combine several event types ([Confluent serdes](https://docs.confluent.io/platform/current/schema-registry/fundamentals/serdes-develop/index.html)). The schema lives in the repository, CI tests it against the registry's compatibility check (next lesson), and the deploy step registers it.

This lesson's producer is the second kind, which is also the only reliable kind in this Node client. Its Avro serializer takes no schema of its own: with none of `useLatestVersion`, `useSchemaId` and `useLatestWithMetadata` set, it infers one from the JavaScript object ([avro.ts](https://github.com/confluentinc/confluent-kafka-javascript/blob/v1.11.0/schemaregistry/serde/avro.ts)), with made-up record names such as `Record0` and types guessed from the values. `autoRegisterSchemas: true` registers that guess; without it, the serializer looks the guess up in the subject and fails with a 404 when it is not there.

On caching: the registry client keeps what it fetches, schemas by id among them, in LRU caches of 1000 entries each (`cacheCapacity`); an id's content never changes, so a schema stays usable as long as it stays in the cache. The latest version is cached the same way, with no expiry unless `cacheLatestTtlSecs` is set in the registry client's config, `new SchemaRegistryClient({ baseURLs, cacheLatestTtlSecs: 60 })`, which puts that expiry on every cache. The serializer's config accepts the same key and ignores it. So a running producer keeps writing with the version it first saw until it restarts. If the registry goes down, running producers and consumers carry on with their caches; new instances, and records with an id not yet seen, fail until it is back.

```mistakes
- **Reading a registry-encoded topic as plain Avro or JSON.** The first five bytes are the header; tools fail with "unknown magic byte" or show five stray characters.
- **Writing to a schema topic with the console producer.** Its values have no header, and every registry-aware consumer fails on them.
- **Relying on the Node Avro serializer's schema inference.** Register the schema and use `useLatestVersion` or `useSchemaId`.
- **Expecting a running producer to pick up a new schema version.** It caches the latest version; restart it or set `cacheLatestTtlSecs` on the registry client.
- **Reusing one consumer group for a "read from the start" script.** `fromBeginning` only applies when the group has no committed offsets.
```

## Practice

```quiz
id: wf-magic
question: What are the first five bytes of an Avro value written with schema id 258 in the Confluent wire format?
options:
  - "`01 02 00 00 00`"
  - text: "`00 00 00 01 02`"
    correct: true
  - "`00 02 01 00 00`"
  - "`00 00 00 02 58`"
explain: A zero magic byte, then 258 = 0x102 as four big-endian bytes.
```

```quiz
id: wf-deser
question: What does a registry-aware Avro deserializer need to decode a record?
options:
  - The producer's code
  - text: The schema id from the record's first bytes, which it looks up in the registry
    correct: true
  - The topic's schema, from the broker
  - Nothing; Avro is self-describing
explain: Avro bytes need the writer's schema, and the id says which one it was.
```

```quiz
id: wf-validate
question: A value does not match the schema the serializer uses. Where is it stopped?
options:
  - The broker rejects the batch
  - The registry rejects the record
  - text: The serializer throws in the producer, before the record is sent
    correct: true
  - The consumer skips it
explain: Apache Kafka brokers never look inside values; validation is the serializer's job.
```

```quiz
id: wf-proto
question: How long is the header of a Protobuf value for the first message of its .proto file?
options:
  - 5 bytes
  - text: 6 bytes
    correct: true
  - 4 bytes
  - 21 bytes
explain: The magic byte, four id bytes, and the message index array 00.
```

```task
id: wf-send
title: Send deliveries as Avro
goal: |
  `/home/learner/lab/schemas/delivery.avsc` is the value schema of the topic `deliveries`, and `/home/learner/lab/schemas/deliveries.jsonl` holds three deliveries. Register the schema under the topic's value subject, then send the three deliveries with `~/lab/schemas/produce.mts`.
folder: /home/learner/lab/schemas
setup: |
  @include shared/fresh-topic.sh
  @include shared/registry.sh
  @include shared/programs.sh
  fresh_registry
  fresh_topic deliveries --partitions 1
  cat > /home/learner/lab/schemas/delivery.avsc <<'EOF'
  {"type": "record", "name": "Delivery", "namespace": "shop",
   "fields": [{"name": "id", "type": "string"}, {"name": "order_id", "type": "string"}, {"name": "parcels", "type": "int"}]}
  EOF
  printf '%s\n' '{"id":"d-1","order_id":"o-1001","parcels":1}' '{"id":"d-2","order_id":"o-1002","parcels":2}' '{"id":"d-3","order_id":"o-1003","parcels":1}' > /home/learner/lab/schemas/deliveries.jsonl
hints:
  - "The subject is `deliveries-value`; register with `jq -n --rawfile ... | curl ... /subjects/deliveries-value/versions`."
  - "`node ~/lab/schemas/produce.mts deliveries ~/lab/schemas/deliveries.jsonl`"
checks:
  - name: deliveries holds three records
    run: kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic deliveries
    expect: "deliveries:0:3"
    within: 20
  - name: the first record starts with magic byte 0 and the subject's schema id
    run: id=$(curl -s http://localhost:8081/apis/ccompat/v7/subjects/deliveries-value/versions/latest | jq .id); want=$(printf '00%08x' "$id"); got=$(kcat -b localhost:9092 -C -t deliveries -o 0 -c 1 -e -q -f '%s' | head -c 5 | od -An -tx1 | tr -d ' \n'); [ "$got" = "$want" ] && echo match
    expect: match
  - name: the last record decodes as delivery d-3
    run: cd /home/learner && node lab/schemas/consume.mts deliveries 3 2>/dev/null | grep -E '^[0-9]+ [{]' | tail -1 | cut -d' ' -f2- | jq -r .id
    expect: d-3
solution: |
  jq -n --rawfile schema ~/lab/schemas/delivery.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/deliveries-value/versions
  node ~/lab/schemas/produce.mts deliveries ~/lab/schemas/deliveries.jsonl
```

```task
id: wf-which-version
title: Which version wrote it?
goal: |
  The topic `legacy` holds two Avro orders, written at different times with different versions of the subject `legacy-value`. Find the schema id in the bytes of the record at offset 1, look it up, and write the subject version it belongs to (just the number) to `/home/learner/lab/schemas/version.txt`.
folder: /home/learner/lab/schemas
setup: |
  @include shared/fresh-topic.sh
  @include shared/registry.sh
  @include shared/programs.sh
  fresh_registry
  fresh_topic legacy --partitions 1
  rm -f /home/learner/lab/schemas/version.txt
  cd /home/learner/lab/schemas
  printf '%s' '{"type":"record","name":"Order","namespace":"shop","fields":[{"name":"id","type":"string"},{"name":"amount_cents","type":"long"}]}' > legacy-v1.avsc
  printf '%s' '{"type":"record","name":"Order","namespace":"shop","fields":[{"name":"id","type":"string"},{"name":"amount_cents","type":"long"},{"name":"note","type":["null","string"],"default":null}]}' > legacy-v2.avsc
  register legacy-value legacy-v1.avsc >/dev/null
  printf '%s\n' '{"id":"o-1","amount_cents":100}' > legacy-1.jsonl
  node produce.mts legacy legacy-1.jsonl >/dev/null 2>&1
  register legacy-value legacy-v2.avsc >/dev/null
  printf '%s\n' '{"id":"o-2","amount_cents":200,"note":"late"}' > legacy-2.jsonl
  node produce.mts legacy legacy-2.jsonl >/dev/null 2>&1
  rm -f legacy-1.jsonl legacy-2.jsonl legacy-v1.avsc legacy-v2.avsc
hints:
  - "Bytes 1 to 4 of the value are the id: `kcat -b localhost:9092 -C -t legacy -o 1 -c 1 -e -q -f '%s' | head -c 5 | od -An -tx1`"
  - "`GET /schemas/ids/{id}/versions` lists the subject and version that use an id."
checks:
  - name: version.txt says 2
    run: tr -d ' \n' < /home/learner/lab/schemas/version.txt
    expect: "2"
solution: |
  id=$(( 0x$(kcat -b localhost:9092 -C -t legacy -o 1 -c 1 -e -q -f '%s' | head -c 5 | tail -c 4 | od -An -tx1 | tr -d ' \n') ))
  curl -s http://localhost:8081/apis/ccompat/v7/schemas/ids/$id/versions | jq '.[] | select(.subject == "legacy-value") | .version' > ~/lab/schemas/version.txt
```
