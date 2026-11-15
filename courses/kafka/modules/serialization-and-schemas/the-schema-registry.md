---
id: the-schema-registry
title: The schema registry
summary: "A schema registry is a small REST service that stores schemas under subjects, numbers their versions and gives each schema an id that records can carry. Start Apicurio Registry, register Avro, JSON Schema and Protobuf schemas with curl against the Confluent-compatible API, fetch them back by subject, version and id, see how subject names come from topics, and compare Apicurio, Confluent Schema Registry and Karapace, including their licences."
minutes: 40
objectives:
  - Start the lab's registry and say what it stores and where
  - Explain subjects, versions and schema ids, and how the TopicNameStrategy names a topic's key and value subjects
  - Register a schema with curl, and see that registering it again changes nothing
  - Fetch subjects, versions, the latest version and a schema by id
  - Register JSON Schema and Protobuf schemas with an explicit `schemaType`
  - Compare Apicurio Registry, Confluent Schema Registry and Karapace, and their licences
sources:
  - title: "Apicurio Registry: Confluent Schema Registry compatibility API"
    url: https://github.com/Apicurio/apicurio-registry/blob/3.3.4/docs/modules/ROOT/pages/getting-started/assembly-confluent-schema-registry-compatibility.adoc
  - title: "Apicurio Registry: configuration reference"
    url: https://github.com/Apicurio/apicurio-registry/blob/3.3.4/docs/modules/ROOT/partials/getting-started/ref-registry-all-configs.adoc
  - title: "Confluent Schema Registry API reference"
    url: https://docs.confluent.io/platform/current/schema-registry/develop/api.html
  - title: "Confluent: formats, serializers and deserializers (subject name strategies)"
    url: https://docs.confluent.io/platform/current/schema-registry/fundamentals/serdes-develop/index.html
  - title: "Confluent Schema Registry configuration (kafkastore.topic)"
    url: https://docs.confluent.io/platform/current/schema-registry/installation/config.html
  - title: "Confluent Schema Registry on GitHub (licence)"
    url: https://github.com/confluentinc/schema-registry
  - title: "Karapace"
    url: https://github.com/Aiven-Open/karapace
resources:
  - title: "Apicurio Registry documentation"
    url: https://www.apicur.io/registry/docs/
    kind: docs
    note: The registry's own v3 API, storage options and rules, beyond the Confluent-compatible layer used here.
---

## What a registry stores

A **schema registry** is a REST service with a small data model ([Confluent API](https://docs.confluent.io/platform/current/schema-registry/develop/api.html)):

- A **subject** is a name under which a schema evolves, such as `orders-value`. It is the unit compatibility rules apply to.
- Each subject has **versions** 1, 2, 3, ... in the order they were registered.
- Each distinct schema gets an **id**, a number unique across the registry. Records carry this id, not the subject or the version.

A producer's serializer asks "what is the id of this schema under this subject?", a consumer's deserializer asks "what is the schema with id 7?", and both cache the answers, so the registry sees a few requests per client, not one per record.

The registry is not part of Kafka. Confluent Schema Registry stores its data in a compacted Kafka topic, `_schemas` by default ([configuration](https://docs.confluent.io/platform/current/schema-registry/installation/config.html)), Karapace does the same, and Apicurio Registry stores it in a database, Kafka, or Git. The lab's Apicurio keeps everything in memory, so a restart empties it, which is how each task here starts clean.

## Start the registry

```console runnable
$ klab registry
registry up: http://localhost:8081/apis/ccompat/v7

$ klab status
default node: localhost:9092
registry: http://localhost:8081/apis/ccompat/v7
```

`klab registry` starts Apicurio Registry 3.3.4 on port 8081 with a 192 MB heap and waits until it answers. Apicurio has its own API under `/apis/registry/v3`; the one this module uses is its **Confluent-compatible API**, under `/apis/ccompat/v7`, which "implements the Confluent Schema Registry REST API to provide drop-in compatibility for applications and tools designed for Confluent Schema Registry" ([Apicurio ccompat](https://github.com/Apicurio/apicurio-registry/blob/3.3.4/docs/modules/ROOT/pages/getting-started/assembly-confluent-schema-registry-compatibility.adoc)). Every path below is the same on Confluent Schema Registry, with `http://host:8081` as the base instead.

```console runnable
$ curl -s http://localhost:8081/apis/ccompat/v7/subjects
[]

$ curl -s http://localhost:8081/apis/ccompat/v7/schemas/types
["JSON","PROTOBUF","AVRO"]
```

`curl -s` makes a GET request and prints the body without a progress meter. `GET /subjects` lists the subjects, none yet, and `GET /schemas/types` the formats this registry understands.

## Subjects come from topics

Which subject does a topic's schema go under? The serializer decides, with a **subject name strategy** ([Confluent serdes](https://docs.confluent.io/platform/current/schema-registry/fundamentals/serdes-develop/index.html)):

| Strategy | Subject for topic `orders` and record `shop.Order` | Means |
| --- | --- | --- |
| `TopicNameStrategy`, the default | `orders-key` and `orders-value` | one schema line per topic and side; every value in the topic evolves under one set of rules |
| `RecordNameStrategy` | `shop.Order` | one schema line per record type, shared by every topic that carries it |
| `TopicRecordNameStrategy` | `orders-shop.Order` | one line per topic and record type |

With the default, the subject is the topic name plus `-key` or `-value`, because a record's key and value are serialized separately and can have different schemas. The other two strategies exist for topics that carry several event types, which [[topic-design]] discusses; this module uses the default. Keys are often plain strings written with a `StringSerializer` and have no subject at all.

## Register a schema

Save the order schema from the last lesson:

```sh runnable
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
```

The API wants the schema as a JSON **string** inside a JSON object, `{"schemaType": "AVRO", "schema": "{\"type\": \"record\", ...}"}`, which is tedious to escape by hand. `jq` does it:

```console runnable
$ jq -n --rawfile schema ~/lab/schemas/order-v1.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/orders-value/versions
{"id":1}
```

- **`jq -n`** builds JSON from nothing, **`--rawfile schema FILE`** puts the file's whole text in the variable `$schema` as one string, and the filter makes the object, escaping every quote and newline.
- **`curl -X POST`** sends it, **`-H`** sets the content type the API documents, `application/vnd.schemaregistry.v1+json`, and **`--data @-`** reads the body from standard input.
- **`POST /subjects/orders-value/versions`** registers the schema as the next version of the subject, creating the subject if it is new.
- **`schemaType`** is `AVRO`, `JSON` or `PROTOBUF`. Confluent treats a missing `schemaType` as Avro. Apicurio works the type out from the content on every registration; when `schemaType` is sent, it refuses a schema whose content is of another type ("Given schema is not from type"), and when it is missing, Apicurio's guess is used unchecked. Always send it.

The answer is the schema's id, 1 for the first schema on an empty registry. Register the same schema again:

```console runnable
$ jq -n --rawfile schema ~/lab/schemas/order-v1.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/orders-value/versions
{"id":1}
```

Same id, and no new version: registering is idempotent. That is what lets every producer instance register its schema on start without creating versions.

## Read it back

```console runnable
$ curl -s http://localhost:8081/apis/ccompat/v7/subjects
["orders-value"]

$ curl -s http://localhost:8081/apis/ccompat/v7/subjects/orders-value/versions
[1]

$ curl -s http://localhost:8081/apis/ccompat/v7/subjects/orders-value/versions/latest
{"subject":"orders-value","version":1,"id":1,"schema":"{\"type\":\"record\",\"name\":\"Order\",\"namespace\":\"shop\",\"fields\":[{\"name\":\"id\",\"type\":\"string\"},{\"name\":\"customer\",\"type\":\"string\"},{\"name\":\"amount_cents\",\"type\":\"long\"},{\"name\":\"currency\",\"type\":\"string\"}]}"}
```

- **`GET /subjects/{subject}/versions`** lists the version numbers.
- **`GET /subjects/{subject}/versions/{version}`** returns one version: the subject, the version, the id and the schema. `latest` is a version name that always means the newest; a serializer configured with "use the latest version" calls exactly this.
- The schema comes back compacted onto one line. Apicurio "normalizes returned Avro schemas to compact single-line JSON, matching the Confluent behavior", so compare schemas by parsing them, not as strings.
- For Avro, the object has no `schemaType`: Avro is the default, and the field appears only for the other formats. It has no `references` list either, since this schema refers to no other schema.

To read the schema itself, pipe it through `jq` twice: once to take the string out, once to pretty-print it.

```console runnable
$ curl -s http://localhost:8081/apis/ccompat/v7/subjects/orders-value/versions/1 | jq -r .schema | jq -c '.fields[] | {name, type}'
{"name":"id","type":"string"}
{"name":"customer","type":"string"}
{"name":"amount_cents","type":"long"}
{"name":"currency","type":"string"}
```

A consumer has only an id. It asks by id:

```console runnable
$ curl -s http://localhost:8081/apis/ccompat/v7/schemas/ids/1 | jq -r .schema | jq -r .name
Order

$ curl -s http://localhost:8081/apis/ccompat/v7/schemas/ids/1/versions
[{"subject":"orders-value","version":1}]
```

- **`GET /schemas/ids/{id}`** returns `{"schema": "..."}`, plus `schemaType` for JSON Schema and Protobuf. That is all a deserializer needs.
- **`GET /schemas/ids/{id}/versions`** lists every subject and version that use this schema.

## One schema, several subjects

Register the same file under a second subject, as a topic `orders-archive` holding copies of orders would:

```console runnable
$ jq -n --rawfile schema ~/lab/schemas/order-v1.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/orders-archive-value/versions
{"id":1}

$ curl -s http://localhost:8081/apis/ccompat/v7/schemas/ids/1/versions
[{"subject":"orders-archive-value","version":1},{"subject":"orders-value","version":1}]
```

`orders-archive-value` comes first although it was registered second: Apicurio returns these lists "in sorted order (alphabetical for subjects, numerical for versions)" ([Apicurio ccompat](https://github.com/Apicurio/apicurio-registry/blob/3.3.4/docs/modules/ROOT/pages/getting-started/assembly-confluent-schema-registry-compatibility.adoc)). Confluent's API reference documents no order for this list, so code that reads it should not depend on one.

The id is the same, because an id names a schema's **content**, not a subject's version. Apicurio has two ids internally, a `globalId` per registered version and a `contentId` per distinct content, and by default its compatible API answers with the content id: "Registering the same schema content under different subjects returns the same ID, matching the Confluent behavior" ([Apicurio ccompat](https://github.com/Apicurio/apicurio-registry/blob/3.3.4/docs/modules/ROOT/pages/getting-started/assembly-confluent-schema-registry-compatibility.adoc)). The setting `apicurio.ccompat.legacy-id-mode.enabled=true` switches to one id per registration, for clients that depend on Apicurio's old behaviour.

## JSON Schema and Protobuf

The same call registers the other formats; only `schemaType` and the text change. A Protobuf schema:

```sh runnable
cat > ~/lab/schemas/order.proto <<'EOF'
syntax = "proto3";
package shop;

message Order {
  string id = 1;
  string customer = 2;
  int64 amount_cents = 3;
  string currency = 4;
}
EOF
```

```console runnable
$ jq -n --rawfile schema ~/lab/schemas/order.proto '{schemaType: "PROTOBUF", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/orders-proto-value/versions
{"id":3}

$ curl -s http://localhost:8081/apis/ccompat/v7/subjects/orders-proto-value/versions/latest | jq -c '{subject, version, id, schemaType}'
{"subject":"orders-proto-value","version":1,"id":3,"schemaType":"PROTOBUF"}
```

`jq -c '{subject, version, id, schemaType}'` keeps four fields on one line, and `schemaType` is there because the schema is not Avro. The id is 3, although this is only the second distinct schema in the registry: ids are unique, not consecutive, so take an id from the registry's answer and never predict it. A Protobuf schema stays in `.proto` syntax; a `.proto` file can define several messages, which is why Protobuf records carry message indexes after the id, as the next lesson shows.

A schema that does not parse is refused with error code 42201 and HTTP 422:

```console runnable
$ jq -n '{schemaType: "AVRO", schema: "{\"type\": \"record\", \"name\": \"Bad\"}"}' | curl -s -w ' HTTP %{http_code}\n' -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/bad-value/versions
{"message":"Failed to discover artifact type from content.","error_code":42201} HTTP 422
```

A record with no `fields` is not valid Avro. `-w ' HTTP %{http_code}\n'` makes curl print the status code after the body. Both registries use 42201 for this; [Confluent's API reference](https://docs.confluent.io/platform/current/schema-registry/develop/api.html) gives it as the code for "Invalid schema". The message is Apicurio's own: it works out each schema's type from the content before it looks at `schemaType`, this text fits none of the formats it knows, so it says it could not discover the type. Confluent Schema Registry answers with the same code and its own wording. Both error bodies have the same two fields, `error_code` and `message`; clients read `error_code`, which the registries share, rather than the message text, which differs.

```note Deleting
`DELETE /subjects/{subject}` soft-deletes a subject: its versions are hidden but their ids still resolve, so records already written stay readable. `DELETE /subjects/{subject}?permanent=true` then removes them for good; both Confluent and Apicurio refuse it until the soft delete is done. Deleting a schema that records in a topic still use makes those records unreadable, so in practice teams almost never hard-delete. The lab registry is reset by restarting it instead.
```

## Three registries

| | Confluent Schema Registry | Apicurio Registry | Karapace |
| --- | --- | --- | --- |
| Made by | Confluent | the Apicurio project (Red Hat sponsored) | Aiven |
| Licence | Confluent Community License for the server; the client, serializer, converter and related modules Apache 2.0 | Apache 2.0 | Apache 2.0 |
| Written in | Java | Java (Quarkus) | Python |
| Storage | the compacted topic `_schemas` | a SQL database (in-memory H2 by default), Kafka, or Git | a Kafka topic, `_schemas` |
| API | its own, the reference | its own v3 API, plus the Confluent API at `/apis/ccompat/v7` and `/v8` | the Confluent API: "Karapace is compatible with Schema Registry 6.1.1 on API level"; also a Kafka REST proxy |
| Formats | Avro, Protobuf, JSON Schema | the same three, plus OpenAPI, AsyncAPI, GraphQL and others in its own API | Avro, Protobuf, JSON Schema |
| Default compatibility | `BACKWARD` | none enforced until you set one (last lesson) | `BACKWARD` |

Sources: [Schema Registry's licence section](https://github.com/confluentinc/schema-registry) ("licensed under the Confluent Community License, except for the modules listed below, which are under the Apache 2.0 license"), [Apicurio's configuration reference](https://github.com/Apicurio/apicurio-registry/blob/3.3.4/docs/modules/ROOT/partials/getting-started/ref-registry-all-configs.adoc) (`apicurio.storage.kind` defaults to `sql`, `apicurio.storage.sql.kind` to `h2`), and [Karapace's README](https://github.com/Aiven-Open/karapace).

The Confluent Community License lets you run the registry for your own applications but forbids offering it as a competing hosted service; it is source-available, not open source. That is why cloud providers and Aiven ship Karapace or Apicurio, and why this course runs Apicurio. Apicurio's documentation lists what its compatible API lacks: schema exporters (Schema Linking), the encryption key endpoints, the cluster metadata endpoints, and Confluent's data-contract rules, whose `metadata` and `ruleSet` fields it accepts but neither stores nor enforces. None of them matter for the serializers in this module.

```mistakes
- **Leaving out `schemaType`.** Confluent then assumes Avro and refuses a Protobuf or JSON Schema text as invalid Avro; Apicurio uses its guess from the content with nothing to check it against.
- **Sending the schema as a JSON object instead of a string.** The `schema` field is a string containing the schema; let `jq --rawfile` escape it.
- **Comparing schema strings.** Registries return Avro compacted; parse both sides.
- **Expecting a new id per subject.** An id names content; the same schema under two subjects has one id.
- **Hard-deleting schemas still in use.** Records that carry the id can no longer be read.
```

## Practice

```quiz
id: sr-subject
question: With the default subject name strategy, under which subject does the value schema of topic `payments` go?
options:
  - "`payments`"
  - text: "`payments-value`"
    correct: true
  - The record's full name, such as `shop.Payment`
  - "`value-payments`"
explain: TopicNameStrategy appends -key or -value to the topic name.
```

```quiz
id: sr-again
question: A producer registers a schema that is already the latest version of the subject. What does the registry do?
options:
  - Adds a new version with a new id
  - Refuses it as a duplicate
  - text: Returns the existing id and adds no version
    correct: true
  - Adds a new version with the same id
explain: Registering is idempotent, so every producer instance can register on start.
```

```quiz
id: sr-id
question: What does a schema id identify?
options:
  - A subject
  - A version of a subject
  - text: A schema's content, wherever it is registered
    correct: true
  - A topic
explain: The same schema under two subjects has one id; GET /schemas/ids/{id}/versions lists where it is used.
```

```quiz
id: sr-licence
question: Which of these registries is not open source?
options:
  - Apicurio Registry
  - Karapace
  - text: Confluent Schema Registry's server
    correct: true
  - All three are Apache 2.0
explain: The server is under the Confluent Community License; its client and serializer modules are Apache 2.0.
```

```command
id: sr-latest
question: Fetch the newest version of the subject `orders-value` from the lab registry with curl (use `-s`).
accept:
  - curl -s http://localhost:8081/apis/ccompat/v7/subjects/orders-value/versions/latest
pattern: '^curl -s http://localhost:8081/apis/ccompat/v7/subjects/orders-value/versions/latest$'
placeholder: curl -s http://localhost:8081/…
```

```task
id: sr-register
title: Register a customer schema twice
goal: |
  The file `/home/learner/lab/schemas/customer.avsc` holds an Avro schema. Register it as the value schema of the topic `customers` and of the topic `customers-archive`, using the default subject names. Both subjects must end with exactly one version, and the same id.
folder: /home/learner/lab/schemas
setup: |
  @include shared/registry.sh
  fresh_registry
  cat > /home/learner/lab/schemas/customer.avsc <<'EOF'
  {"type": "record", "name": "Customer", "namespace": "shop",
   "fields": [{"name": "id", "type": "string"}, {"name": "email", "type": "string"}]}
  EOF
hints:
  - "The subjects are `customers-value` and `customers-archive-value`."
  - "`jq -n --rawfile schema FILE '{schemaType: \"AVRO\", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/SUBJECT/versions`"
checks:
  - name: customers-value has one version
    run: curl -s http://localhost:8081/apis/ccompat/v7/subjects/customers-value/versions
    expect: "[1]"
  - name: customers-archive-value has one version
    run: curl -s http://localhost:8081/apis/ccompat/v7/subjects/customers-archive-value/versions
    expect: "[1]"
  - name: both use the same schema id, the Customer record
    run: a=$(curl -s http://localhost:8081/apis/ccompat/v7/subjects/customers-value/versions/1 | jq .id); b=$(curl -s http://localhost:8081/apis/ccompat/v7/subjects/customers-archive-value/versions/1 | jq .id); [ "$a" = "$b" ] && curl -s http://localhost:8081/apis/ccompat/v7/schemas/ids/$a | jq -r .schema | jq -r .name
    expect: Customer
solution: |
  jq -n --rawfile schema ~/lab/schemas/customer.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/customers-value/versions
  jq -n --rawfile schema ~/lab/schemas/customer.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/customers-archive-value/versions
```

```task
id: sr-protobuf
title: Register a Protobuf schema
goal: |
  `/home/learner/lab/schemas/shipment.proto` defines the Protobuf message of the topic `shipments`. Register it as that topic's value schema, as Protobuf.
folder: /home/learner/lab/schemas
setup: |
  @include shared/registry.sh
  fresh_registry
  cat > /home/learner/lab/schemas/shipment.proto <<'EOF'
  syntax = "proto3";
  package shop;

  message Shipment {
    string order_id = 1;
    string carrier = 2;
    int32 parcels = 3;
  }
  EOF
hints:
  - "The subject is `shipments-value` and the type `PROTOBUF`."
checks:
  - name: shipments-value's latest version is Protobuf, version 1
    run: curl -s http://localhost:8081/apis/ccompat/v7/subjects/shipments-value/versions/latest | jq -r '"\(.version) \(.schemaType)"'
    expect: "1 PROTOBUF"
  - name: it defines the message Shipment
    run: curl -s http://localhost:8081/apis/ccompat/v7/subjects/shipments-value/versions/latest | jq -r .schema | grep -c '^ *message Shipment'
    expect: "1"
solution: |
  jq -n --rawfile schema ~/lab/schemas/shipment.proto '{schemaType: "PROTOBUF", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/shipments-value/versions
```
