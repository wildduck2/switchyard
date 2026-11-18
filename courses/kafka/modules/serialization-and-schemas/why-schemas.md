---
id: why-schemas
title: Why schemas
summary: "A broker stores bytes and checks nothing about them, so the shape of a record is an agreement between teams that nothing enforces. Watch a field rename turn a sum silently wrong, see why Kafka makes the problem worse (data outlives the code that wrote it), and meet the idea that fixes it: a schema, written down, checked when data is written, and used with a second schema when data is read."
minutes: 30
objectives:
  - Explain why a Kafka broker cannot protect consumers from a changed record shape
  - Show a silent failure caused by a renamed field in JSON records
  - Say what a schema adds to a record format, and where it is checked
  - Name the writer's schema and the reader's schema, and why Kafka needs both
  - Say why long retention, replay and many independent consumers make evolution rules necessary
sources:
  - title: "Introduction (events)"
    url: https://kafka.apache.org/44/getting-started/introduction/
  - title: "Design: the consumer"
    url: https://kafka.apache.org/44/design/design/
  - title: "Apache Avro specification (schema resolution)"
    url: https://avro.apache.org/docs/1.12.0/specification/
  - title: "Confluent: schema evolution and compatibility"
    url: https://docs.confluent.io/platform/current/schema-registry/fundamentals/schema-evolution.html
---

## Bytes nobody checks

[[producer-basics]] ended on a contract: the producer's serializer turns objects into bytes, the consumer's deserializer turns them back, and "nothing in Kafka checks that they do". A broker never parses a value. It appends bytes to a partition, replicates them, and hands them to whoever asks. That is part of why it is fast, and it is why the shape of a record is only an agreement between people.

Most teams start with JSON, which looks safe because it carries its field names. Here is what happens when one team renames a field.

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments --partitions 1
Created topic payments.

$ printf '%s\n' '{"id":"p-1","amount":19.99}' '{"id":"p-2","amount":5.00}' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic payments

$ printf '%s\n' '{"id":"p-3","amount_cents":1999}' | kafka-console-producer.sh --bootstrap-server localhost:9092 --topic payments

$ kcat -b localhost:9092 -C -t payments -o beginning -e -q
{"id":"p-1","amount":19.99}
{"id":"p-2","amount":5.00}
{"id":"p-3","amount_cents":1999}
```

The first producer sends amounts in euros as decimals. A later release, rightly, switches to whole cents in a new field `amount_cents`. Both sends succeed: `printf '%s\n'` prints each argument on its own line, the console producer sends each line as one record, and the broker accepts any bytes. kcat's `-C` consumes, `-o beginning` starts at the first offset, `-e` exits at the end of the partition and `-q` drops kcat's own messages, so only the three values are printed.

Now a consumer that adds up the amounts, the way a quick report script would:

```console runnable
$ kcat -b localhost:9092 -C -t payments -o beginning -e -q | jq -s 'map(.amount) | add'
24.99
```

`jq -s` reads every line into one array, `map(.amount)` takes each record's `amount`, and `add` sums them. The third record has no `amount`, so `.amount` is `null`, and in jq `null` added to a number is that number. The real total is 44.98; the script prints 24.99 and no error. A typed consumer in Java or TypeScript fails in the same quiet way: the missing field becomes `null`, `undefined` or `0`.

Nothing went wrong in Kafka. Every component did its job. The failure is that the producer's idea of the record changed and nobody, and nothing, told the consumer.

## What a schema adds

A **schema** is the shape of a record written down in a form a program can check: the fields, their names, their types, which are required, and what to use when one is missing. The same payment as an Avro schema, the format the rest of this module uses most:

```json
{
  "type": "record",
  "name": "Payment",
  "fields": [
    {"name": "id", "type": "string"},
    {"name": "amount_cents", "type": "long"}
  ]
}
```

`type: record` is a structure with named fields, `name` names the type, and each field has a `name` and a `type`: `string` is UTF-8 text and `long` a 64-bit integer. The next lesson goes through the formats in detail. What matters here is what a schema makes possible, at three moments:

| When | What is checked | Who checks |
| --- | --- | --- |
| A record is written | the value matches the schema: `amount_cents` is present and an integer | the producer's serializer, before `send()` |
| A schema changes | the new schema can still read, or be read by, the old one | a **schema registry**, when the new version is registered |
| A record is read | the bytes are decoded with the schema they were written with | the consumer's deserializer |

With a schema, the release that renamed `amount` would have failed at the second step, before any record was written, with a message saying the new schema cannot read old records. That is the point of the whole module: move the failure from a wrong report weeks later to a refused deploy.

## Two schemas, not one

Avro's specification names the two schemas involved in every read ([schema resolution](https://avro.apache.org/docs/1.12.0/specification/)):

- The **writer's schema** is the one the producer used when it encoded the record.
- The **reader's schema** is the one the consumer's code expects.

They do not have to be the same. When they differ, Avro resolves one against the other by rules: fields are matched by name, a field the writer had and the reader does not is ignored, and a field the reader has and the writer did not takes the reader's **default**; with no default, "an error is signalled". Protobuf has similar rules built on field numbers. Those rules are what let a producer and a consumer change on different days.

```note Why Kafka needs evolution rules more than most
- **Data outlives code.** A queue deletes a message once it is consumed. In Kafka "events are not deleted after consumption": a topic keeps records for its retention, days or for ever on a compacted topic ([[compaction-and-tables]]), so records written by last year's producer sit beside this morning's.
- **Replay.** A consumer can reset its offsets and read everything again ([[consumer-groups]]). Its current code must decode every record still in the log, whatever schema wrote it.
- **Many independent readers.** Events are "organized and durably stored in topics", and topics are "always multi-producer and multi-subscriber" ([introduction](https://kafka.apache.org/44/getting-started/introduction/)), so any number of consumer groups read them. The producer team cannot upgrade every consumer at the moment it deploys, and may not know who they all are.
```

So in a topic, several schema versions are live at once, and each reader must cope with all of them. The rules that say which changes are safe are **compatibility modes**, the subject of the last lesson.

## Where the schema travels

A reader needs the writer's schema. There are three ways to get it there:

- **In every record.** JSON does this partly, by repeating each field name in every value. It costs bytes and still says nothing about types or which fields are required. An Avro data file puts the full schema once in the file's header, which is fine for a file of a million rows and far too much for one small Kafka record.
- **Agreed out of band.** Both sides compile the same `.proto` or `.avsc` file into their code. It works until the files drift apart, and a reader cannot decode a record written with a version it has never seen.
- **By reference.** The schema is stored once in a **schema registry**, which gives it a number, and each record carries only that number. The reader looks the number up, caches the answer, and decodes. This is how Kafka is used almost everywhere: a 5-byte prefix on each value, the Confluent wire format of the fourth lesson.

Apache Kafka itself has no schema registry and no setting that makes a broker validate values. Registries are separate services that producers and consumers call; this module runs Apicurio Registry, and the third lesson compares it with Confluent Schema Registry and Karapace.

```mistakes
- **Trusting JSON's field names as a contract.** They tell you what a record has, not what it must have; a missing or renamed field reads as null.
- **Assuming the broker will refuse a bad record.** Apache Kafka stores any bytes. Validation happens in the clients and, for schema changes, in a registry.
- **Changing the producer and the consumer in one deploy.** Old records stay in the topic, and some consumers always upgrade later.
- **Thinking one schema is enough.** Every read involves the writer's schema and the reader's; evolution rules exist because they differ.
```

## Practice

```quiz
id: ws-broker
question: A producer starts sending values with a field renamed. What does the broker do?
options:
  - Rejects the records, because they no longer match the topic
  - Logs a warning and stores them
  - text: Stores them like any other bytes
    correct: true
  - Converts them to the old shape
explain: An Apache Kafka broker never parses values, so it cannot tell that the shape changed.
```

```quiz
id: ws-writer-reader
question: In Avro's terms, which schema is the "writer's schema" when a consumer decodes a record?
options:
  - The schema the consumer's code was compiled against
  - text: The schema the producer used to encode that record
    correct: true
  - The newest schema in the registry
  - The topic's schema, set on the broker
explain: The reader's schema is the consumer's own; the writer's schema belongs to the record.
```

```quiz
id: ws-default
question: A reader's schema has a field the writer's schema did not have. What does Avro do when it reads such a record?
options:
  - Ignores the field
  - text: Uses the reader's default for that field, or signals an error if there is none
    correct: true
  - Reads the next field's bytes into it
  - Always fills it with null
explain: Fields are matched by name; a missing one takes the reader's default.
```

```quiz
id: ws-why-kafka
question: Why do schema evolution rules matter more for a Kafka topic than for a classic work queue?
options:
  - text: Records stay in the log after they are read, so old and new versions are read side by side, also on replay
    correct: true
  - Kafka compresses records, which breaks old schemas
  - Kafka brokers check schemas and refuse old ones
  - Queues do not carry binary data
explain: Retention, compaction and replay keep records written by old producers in front of new consumers.
```

```task
id: ws-drift
title: Find the drifted records
goal: |
  The topic `refunds` holds JSON refunds. Most have the field `amount_cents`; some were sent by an old release that wrote `amount` instead. Write the `id` of every record that has no `amount_cents`, one per line in topic order, to `/home/learner/lab/schemas/drift.txt`.
folder: /home/learner/lab/schemas
setup: |
  @include shared/fresh-topic.sh
  mkdir -p /home/learner/lab/schemas
  rm -f /home/learner/lab/schemas/drift.txt
  fresh_topic refunds --partitions 1
  printf '%s\n' '{"id":"r-1","amount_cents":500}' '{"id":"r-2","amount":12.5}' '{"id":"r-3","amount_cents":990}' '{"id":"r-4","amount_cents":120}' '{"id":"r-5","amount":3}' | kcat -b localhost:9092 -P -t refunds
hints:
  - "`kcat -b localhost:9092 -C -t refunds -o beginning -e -q` prints every value."
  - "In jq, `has(\"amount_cents\") | not` is true for records without the field; `-r` prints strings without quotes."
checks:
  - name: drift.txt lists r-2 and r-5
    run: cat /home/learner/lab/schemas/drift.txt
    expect: |
      r-2
      r-5
solution: |
  kcat -b localhost:9092 -C -t refunds -o beginning -e -q | jq -r 'select(has("amount_cents") | not) | .id' > ~/lab/schemas/drift.txt
```
