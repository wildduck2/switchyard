---
id: compatibility-and-evolution
title: Compatibility modes and evolution
summary: "A compatibility mode is the rule a registry applies before it accepts a new version of a subject: BACKWARD, FORWARD, FULL, their _TRANSITIVE variants, or NONE. Set the global and per-subject levels, test candidate schemas with the compatibility endpoint before registering, watch an incompatible version refused, see why a field needs a default, read old records with a new schema from TypeScript, and learn the upgrade order each mode implies. It ends with how RabbitMQ, NATS, Redpanda, Pulsar, Redis Streams and the cloud services handle schemas."
minutes: 45
objectives:
  - Define BACKWARD, FORWARD, FULL, their transitive variants and NONE, and the upgrade order each implies
  - Set the registry's global and per-subject compatibility levels, and read them back
  - Test a candidate schema with the compatibility endpoint before registering it
  - "Predict which Avro changes each mode accepts: adding a field with or without a default, removing one, promoting a type"
  - Read records written with an old schema through a new reader schema
  - Compare schema support in RabbitMQ, NATS JetStream, Redpanda, Pulsar, Redis Streams, AWS Glue, Azure Event Hubs and Google Pub/Sub
sources:
  - title: "Confluent: schema evolution and compatibility"
    url: https://docs.confluent.io/platform/current/schema-registry/fundamentals/schema-evolution.html
  - title: "Confluent Schema Registry API reference (compatibility, config)"
    url: https://docs.confluent.io/platform/current/schema-registry/develop/api.html
  - title: "Apache Avro 1.12 specification (schema resolution)"
    url: https://avro.apache.org/docs/1.12.0/specification/
  - title: "Apicurio Registry: Confluent Schema Registry compatibility API"
    url: https://github.com/Apicurio/apicurio-registry/blob/3.3.4/docs/modules/ROOT/pages/getting-started/assembly-confluent-schema-registry-compatibility.adoc
  - title: "Apicurio Registry 3.3.4: ConfigResourceImpl.java (ccompat config)"
    url: https://github.com/Apicurio/apicurio-registry/blob/3.3.4/app/src/main/java/io/apicurio/registry/ccompat/rest/v7/impl/ConfigResourceImpl.java
  - title: "RabbitMQ: publishers (message properties)"
    url: https://www.rabbitmq.com/docs/publishers
  - title: "NATS client protocol (HPUB headers)"
    url: https://docs.nats.io/reference/reference-protocols/nats-protocol
  - title: "Pulsar: understand schema"
    url: https://pulsar.apache.org/docs/next/schema-understand/
  - title: "Redpanda: Schema Registry overview"
    url: https://docs.redpanda.com/current/manage/schema-reg/schema-reg-overview/
  - title: "Redpanda: Schema Registry API"
    url: https://docs.redpanda.com/current/manage/schema-reg/schema-reg-api/
  - title: "Redpanda: server-side schema ID validation"
    url: https://docs.redpanda.com/current/manage/schema-reg/schema-id-validation/
  - title: "Confluent: broker-side schema ID validation"
    url: https://docs.confluent.io/platform/current/schema-registry/schema-validation.html
  - title: "Redis streams"
    url: https://redis.io/docs/latest/develop/data-types/streams/
  - title: "AWS Glue Schema Registry"
    url: https://docs.aws.amazon.com/glue/latest/dg/schema-registry.html
  - title: "AWS Glue: how the schema registry works"
    url: https://docs.aws.amazon.com/glue/latest/dg/schema-registry-works.html
  - title: "Azure Event Hubs: Schema Registry concepts"
    url: https://learn.microsoft.com/en-us/azure/event-hubs/schema-registry-concepts
  - title: "Google Cloud Pub/Sub: schemas"
    url: https://docs.cloud.google.com/pubsub/docs/schemas
---

## The modes

A **compatibility mode** (or level) is set globally and, optionally, per subject. When a new version is registered, the registry checks it against earlier versions of the subject and refuses it if the check fails. The modes, from Confluent's guide ([schema evolution](https://docs.confluent.io/platform/current/schema-registry/fundamentals/schema-evolution.html)), which every registry here follows:

| Mode | The new schema must... | Allowed changes (Avro) | Checked against | Upgrade first |
| --- | --- | --- | --- | --- |
| `BACKWARD`, Confluent's default | read data written with the previous schema | add optional fields, remove fields | the latest version | consumers |
| `BACKWARD_TRANSITIVE` | read data written with every earlier schema | the same | all versions | consumers |
| `FORWARD` | be readable by the previous schema | add fields, remove optional fields | the latest version | producers |
| `FORWARD_TRANSITIVE` | be readable by every earlier schema | the same | all versions | producers |
| `FULL` | both of the above, with the previous schema | add or remove optional fields | the latest version | either, in any order |
| `FULL_TRANSITIVE` | both, with every earlier schema | the same | all versions | either |
| `NONE` | nothing | anything | nothing | all at once, carefully |

"BACKWARD compatibility means that consumers using the new schema can read data produced with the last schema." The direction is about the **reader**: backward means the new reader handles old data, forward means old readers handle new data. An "optional" field, in Avro, is one with a default.

The upgrade order follows from that:

- Under **BACKWARD**, a consumer on the new schema can read everything, old and new, so you upgrade consumers first, then producers. Until the producers move, nothing new is written.
- Under **FORWARD**, consumers on the old schema can read new data, so producers go first and consumers follow at their own pace.
- Under **FULL**, either order works.

## Levels on Apicurio

Start the registry and register version 1 of the order again:

```sh runnable
klab registry
mkdir -p ~/lab/schemas
cat > ~/lab/schemas/order-v1.avsc <<'EOF'
{"type": "record", "name": "Order", "namespace": "shop", "fields": [
  {"name": "id", "type": "string"},
  {"name": "customer", "type": "string"},
  {"name": "amount_cents", "type": "long"},
  {"name": "currency", "type": "string"}
]}
EOF
jq -n --rawfile schema ~/lab/schemas/order-v1.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/orders-value/versions
```

Read the global level:

```console runnable
$ curl -s http://localhost:8081/apis/ccompat/v7/config
{"compatibilityLevel":"NONE"}
```

Here Apicurio and Confluent differ. Confluent Schema Registry's `schema.compatibility.level` defaults to `backward`. Apicurio has no compatibility rule until one is created, and its `GET /config` falls back to `NONE` ([ConfigResourceImpl.java](https://github.com/Apicurio/apicurio-registry/blob/3.3.4/app/src/main/java/io/apicurio/registry/ccompat/rest/v7/impl/ConfigResourceImpl.java)). Its documentation is explicit about the consequence: the compatibility *check* endpoint "defaults to `BACKWARD` compatibility", but "schema registration does not enforce this default unless you explicitly configure a compatibility rule by using `PUT /config` or `PUT /config/{subject}`" ([Apicurio ccompat](https://github.com/Apicurio/apicurio-registry/blob/3.3.4/docs/modules/ROOT/pages/getting-started/assembly-confluent-schema-registry-compatibility.adoc)). So on Apicurio, set the level first:

```console runnable
$ curl -s -X PUT -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data '{"compatibility": "BACKWARD"}' http://localhost:8081/apis/ccompat/v7/config
{"compatibility":"BACKWARD","normalize":false}

$ curl -s http://localhost:8081/apis/ccompat/v7/config
{"compatibilityLevel":"BACKWARD"}
```

- **`PUT /config`** sets the global level; the body's field is `compatibility`.
- The answer to a `PUT` names it `compatibility`, the answer to a `GET` `compatibilityLevel`. That asymmetry is Confluent's, copied on purpose.
- `normalize` is whether schemas are normalized before comparing. Apicurio echoes the request's value, `false` when it is not sent, and does not store it.

## Test before you register

The **compatibility endpoint** runs the check without registering anything: `POST /compatibility/subjects/{subject}/versions/{version}` with the candidate schema, the same body as a registration. Version 2 of the order adds an optional `note`:

```sh runnable
cat > ~/lab/schemas/order-v2.avsc <<'EOF'
{"type": "record", "name": "Order", "namespace": "shop", "fields": [
  {"name": "id", "type": "string"},
  {"name": "customer", "type": "string"},
  {"name": "amount_cents", "type": "long"},
  {"name": "currency", "type": "string"},
  {"name": "note", "type": ["null", "string"], "default": null}
]}
EOF
```

```console runnable
$ jq -n --rawfile schema ~/lab/schemas/order-v2.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/compatibility/subjects/orders-value/versions/latest
{"is_compatible":true}

$ jq -n --rawfile schema ~/lab/schemas/order-v2.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/orders-value/versions
{"id":2}
```

`is_compatible` is the whole answer. A new reader with v2 reading a v1 record finds no `note` and takes the default `null`, so BACKWARD holds, and the registration succeeds as version 2. On Confluent, `?verbose=true` adds a `messages` list explaining a failure; Apicurio accepts the parameter and returns only the boolean.

Now a change that breaks old data: a required `channel` with no default.

```sh runnable
cat > ~/lab/schemas/order-v3.avsc <<'EOF'
{"type": "record", "name": "Order", "namespace": "shop", "fields": [
  {"name": "id", "type": "string"},
  {"name": "customer", "type": "string"},
  {"name": "amount_cents", "type": "long"},
  {"name": "currency", "type": "string"},
  {"name": "note", "type": ["null", "string"], "default": null},
  {"name": "channel", "type": "string"}
]}
EOF
```

```console runnable
$ jq -n --rawfile schema ~/lab/schemas/order-v3.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/compatibility/subjects/orders-value/versions/latest
{"is_compatible":false}
```

Registering it anyway is refused. `-w '\nHTTP %{http_code}\n'` makes curl print the status code on a line after the body:

```console runnable
$ jq -n --rawfile schema ~/lab/schemas/order-v3.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -w '\nHTTP %{http_code}\n' -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/orders-value/versions
{"message":"io.apicurio.registry.rules.violation.RuleViolationException: Incompatible artifact: orders-value [AVRO], num of incompatible diffs: {1}, list of diff types: [channel at /fields/5]","error_code":409}
HTTP 409

$ curl -s http://localhost:8081/apis/ccompat/v7/subjects/orders-value/versions
[1,2]
```

The check failed and the registration was refused with HTTP 409; the subject still has two versions. The reason is the Avro rule from the first lesson: a v3 reader reading a v1 or v2 record finds no `channel` and has no default, so "an error is signalled".

Apicurio's message starts with the name of the Java exception behind it, `RuleViolationException`, then counts the differences it found, one, and lists each as a field and its place in the new schema: `channel at /fields/5`, a JSON pointer to entry 5 of `fields`, counting from 0, the sixth field. Its `error_code` is 409, the same number as the HTTP status. Confluent Schema Registry answers an incompatible schema the same way: its [API reference](https://docs.confluent.io/platform/current/schema-registry/develop/api.html) lists "409 Conflict" for "Incompatible schema", and the body's `error_code` is 409 too. Only the message differs: Confluent's starts "Schema being registered is incompatible with an earlier schema" and names each difference by its Avro type, here `READER_FIELD_MISSING_DEFAULT_VALUE`, which Apicurio's message leaves out. Clients should go by the status and the `error_code`, not the text.

Give `channel` a default and it passes:

```console runnable
$ sed 's/{"name": "channel", "type": "string"}/{"name": "channel", "type": "string", "default": "web"}/' ~/lab/schemas/order-v3.avsc > ~/lab/schemas/order-v3b.avsc

$ jq -n --rawfile schema ~/lab/schemas/order-v3b.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/compatibility/subjects/orders-value/versions/latest
{"is_compatible":true}
```

`sed 's/OLD/NEW/'` writes a copy with the `channel` field replaced. Old records now read with `channel` = `web`. That is the rule to remember for Avro: **every field you add needs a default**.

## FORWARD: the other direction

Set a level on one subject, overriding the global one:

```console runnable
$ curl -s -X PUT -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data '{"compatibility": "FORWARD"}' http://localhost:8081/apis/ccompat/v7/config/orders-value
{"compatibility":"FORWARD","normalize":false}

$ curl -s http://localhost:8081/apis/ccompat/v7/config/orders-value
{"compatibilityLevel":"FORWARD"}
```

`PUT /config/{subject}` sets the subject's level. On Apicurio the subject must exist already; Confluent also accepts a level for a subject not yet registered. For a subject with no level of its own, ask with `?defaultToGlobal=true` to see the level that applies; without it, Confluent answers error 40408, "Subject 'orders-value' does not have subject-level compatibility configured", and Apicurio answers `NONE`.

Now the earlier v3, `channel` without a default, against v2:

```console runnable
$ jq -n --rawfile schema ~/lab/schemas/order-v3.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/compatibility/subjects/orders-value/versions/latest
{"is_compatible":true}
```

Under FORWARD the question is whether the **old** reader, v2, can read v3 data. It can: it skips `channel`, a field only the writer has. And a version that removes `currency`, which has no default:

```console runnable
$ jq 'del(.fields[] | select(.name == "currency"))' ~/lab/schemas/order-v2.avsc > ~/lab/schemas/order-nocur.avsc

$ jq -n --rawfile schema ~/lab/schemas/order-nocur.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/compatibility/subjects/orders-value/versions/latest
{"is_compatible":false}
```

`jq 'del(...)'` removes the field from the schema. A v2 reader needs `currency`, the new data lacks it, and v2 has no default for it, so FORWARD fails. Under BACKWARD the same change passes, since a new reader ignores the old data's `currency`. Every change sits in one of four boxes:

| Avro change | BACKWARD | FORWARD | FULL |
| --- | --- | --- | --- |
| add a field with a default | yes | yes | yes |
| add a field without a default | no | yes | no |
| remove a field that had a default | yes | yes | yes |
| remove a field without a default | yes | no | no |
| `int` to `long` (promotion) | yes | no | no |
| rename a field | no | no | no |

A rename is a removal plus an addition. Avro's reader schema can list `"aliases": ["old_name"]` on a field so it matches the writer's old name, but registries' checks treat renames cautiously; in practice, add the new field, write both, and remove the old one later.

## Transitive: all of history

The non-transitive modes compare with the latest version only, which lets a chain of individually safe steps add up to an unsafe one. A subject `gifts-value`:

1. v1: `{id}`.
2. v2: adds `wrapped`, a boolean with default `false`. BACKWARD with v1: yes.
3. v3: `wrapped` without a default. BACKWARD with v2: yes, since v2 data always has `wrapped`. With v1: no, v1 data has no `wrapped` and v3 has no default.

```sh runnable
cd ~/lab/schemas
printf '%s' '{"type":"record","name":"Gift","fields":[{"name":"id","type":"string"}]}' > gift-v1.avsc
printf '%s' '{"type":"record","name":"Gift","fields":[{"name":"id","type":"string"},{"name":"wrapped","type":"boolean","default":false}]}' > gift-v2.avsc
printf '%s' '{"type":"record","name":"Gift","fields":[{"name":"id","type":"string"},{"name":"wrapped","type":"boolean"}]}' > gift-v3.avsc
for v in 1 2; do jq -n --rawfile schema gift-v$v.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/gifts-value/versions; echo; done
cd
```

The global level is BACKWARD, so both registered. Test v3 against each version explicitly, then make the subject transitive and try to register it:

```console runnable
$ for v in 1 2; do jq -n --rawfile schema ~/lab/schemas/gift-v3.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/compatibility/subjects/gifts-value/versions/$v; echo " against v$v"; done
{"is_compatible":false} against v1
{"is_compatible":true} against v2

$ curl -s -X PUT -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data '{"compatibility": "BACKWARD_TRANSITIVE"}' http://localhost:8081/apis/ccompat/v7/config/gifts-value
{"compatibility":"BACKWARD_TRANSITIVE","normalize":false}

$ jq -n --rawfile schema ~/lab/schemas/gift-v3.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/gifts-value/versions | jq -r .error_code
409
```

The two checks ran while the subject had no level of its own, so they used the global BACKWARD, each between the candidate and the one version named in the path: v3 fails against v1 and passes against v2. The refused registration's `error_code` is 409, as for the refused `channel` above. Under plain BACKWARD, v3 would have been accepted, and a consumer replaying the topic from the start would fail on the first v1 record. A Kafka topic keeps old records and consumers do replay, so for long-lived topics the transitive modes are the safe choice: **BACKWARD_TRANSITIVE** if consumers upgrade first, **FULL_TRANSITIVE** if nobody wants to coordinate. Confluent calls BACKWARD_TRANSITIVE "best practice" for Protobuf, where adding new message types is not forward compatible.

**NONE** turns checking off. It has two honest uses: development, and a deliberate breaking change, where the safer route is usually a new topic (`orders.v2`), producers writing both for a while, and consumers moving over.

## Evolution, seen from a consumer

This needs the last lesson's two programs, `produce.mts` and `consume.mts`. Every lesson starts with an empty `~/lab`, so write them again; they are the same files, explained in the last lesson's sections "A producer" and "A consumer":

```sh runnable
@include shared/programs.sh
```

Play the evolution in the order a real system goes through it: v1 records, then v2 registered, then v2 records, on a fresh registry and a new topic:

```sh runnable
klab stop
klab registry
kafka-topics.sh --bootstrap-server localhost:9092 --create --if-not-exists --topic orders-evolved --partitions 1
cd ~/lab/schemas
jq -n --rawfile schema order-v1.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/orders-evolved-value/versions; echo
printf '%s\n' '{"id":"o-1001","customer":"c-42","amount_cents":1999,"currency":"EUR"}' '{"id":"o-1002","customer":"c-7","amount_cents":250,"currency":"EUR"}' > old.jsonl
node produce.mts orders-evolved old.jsonl
jq -n --rawfile schema order-v2.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/orders-evolved-value/versions; echo
printf '%s\n' '{"id":"o-1004","customer":"c-9","amount_cents":4500,"currency":"EUR","note":"gift wrap"}' > new.jsonl
node produce.mts orders-evolved new.jsonl
cd
```

`klab stop` and `klab registry` restart the registry, empty. The producer always writes with the subject's latest schema, so between the client's connect and disconnect log lines it prints `o-1001: 23 bytes`, `o-1002: 22 bytes`, then, after v2 is registered, `o-1004: 33 bytes`: the v2 encoding adds the union index `02`, the length and `gift wrap`. Now read the topic two ways:

```console runnable
$ node ~/lab/schemas/consume.mts orders-evolved 3
{
  message: 'Consumer connected',
  name: 'rdkafka#consumer-1',
  fac: 'BINDING',
  timestamp: 1794702164442
}
{
  message: "Received rebalance event with message: 'Local: Assign partitions' and 1 partition(s), isLost: false",
  name: 'rdkafka#consumer-1',
  fac: 'BINDING',
  timestamp: 1794702170389
}
0 {"id":"o-1001","customer":"c-42","amount_cents":1999,"currency":"EUR"}
1 {"id":"o-1002","customer":"c-7","amount_cents":250,"currency":"EUR"}
2 {"id":"o-1004","customer":"c-9","amount_cents":4500,"currency":"EUR","note":"gift wrap"}
{
  message: "Received rebalance event with message: 'Local: Revoke partitions' and 1 partition(s), isLost: false",
  name: 'rdkafka#consumer-1',
  fac: 'BINDING',
  timestamp: 1794702170768
}
{
  message: 'Consumer disconnected',
  name: 'rdkafka#consumer-1',
  fac: 'BINDING',
  timestamp: 1794702170831
}

$ node ~/lab/schemas/consume.mts orders-evolved 3 latest
{
  message: 'Consumer connected',
  name: 'rdkafka#consumer-1',
  fac: 'BINDING',
  timestamp: 1794702173021
}
{
  message: "Received rebalance event with message: 'Local: Assign partitions' and 1 partition(s), isLost: false",
  name: 'rdkafka#consumer-1',
  fac: 'BINDING',
  timestamp: 1794702176053
}
0 {"id":"o-1001","customer":"c-42","amount_cents":1999,"currency":"EUR","note":null}
1 {"id":"o-1002","customer":"c-7","amount_cents":250,"currency":"EUR","note":null}
2 {"id":"o-1004","customer":"c-9","amount_cents":4500,"currency":"EUR","note":"gift wrap"}
{
  message: "Received rebalance event with message: 'Local: Revoke partitions' and 1 partition(s), isLost: false",
  name: 'rdkafka#consumer-1',
  fac: 'BINDING',
  timestamp: 1794702176438
}
{
  message: 'Consumer disconnected',
  name: 'rdkafka#consumer-1',
  fac: 'BINDING',
  timestamp: 1794702176454
}
```

- Without `latest`, each record is decoded with its own writer's schema, v1 or v2 according to the id in its header, so the old records simply have no `note`. Code reading them has to cope with the field being absent.
- With `latest`, the deserializer uses v2 as the **reader's schema** and resolves each record against it: the v1 records get the default `null`. Every record has the same shape, the shape the consumer's code was written for. This is BACKWARD compatibility at work: the new reader reads old data.

## How others do it

Kafka's answer is a separate registry, ids in the payload, and checks in the clients. Here is the same problem elsewhere.

| System | Where schemas live | Checked when | Formats | Evolution rules |
| --- | --- | --- | --- | --- |
| Kafka with a registry | a separate service (Confluent, Apicurio, Karapace) | serializer on write; registry on new versions; Confluent Server can check ids on the broker (Enterprise) | Avro, Protobuf, JSON Schema | the seven modes above |
| RabbitMQ | nowhere; `content_type` and `type` properties are labels | never by the broker | anything | none |
| NATS JetStream | nowhere; headers carry what the application puts there | never by the server | anything | none |
| Redpanda | built into the broker, on port 8081; Confluent's serializers use it | serializer, registry; brokers can check ids (Enterprise licence) | Avro, Protobuf, JSON Schema | the same modes |
| Pulsar | built in, per topic, stored by the brokers | on producer and consumer connect; enforcement optional | primitives, Avro, JSON, Protobuf, KeyValue | the same modes, plus `ALWAYS_COMPATIBLE` and `ALWAYS_INCOMPATIBLE` |
| Redis Streams | nowhere; entries are field-value pairs | never | strings | none |
| AWS Glue Schema Registry (MSK, Kinesis) | a managed registry; serdes libraries | serializer; registry on new versions | Avro, JSON Schema, Protobuf | `NONE`, `DISABLED`, `BACKWARD`, `BACKWARD_ALL`, `FORWARD`, `FORWARD_ALL`, `FULL`, `FULL_ALL` |
| Azure Event Hubs Schema Registry | schema groups in the Event Hubs namespace | serializer; registry on new versions | Avro, JSON Schema, Protobuf | Backward, Forward, None; evolution for Avro only |
| Google Pub/Sub | a schema resource attached to a topic | **the service, on publish** | Avro, Protocol Buffers | revisions of a schema, at most 20 |

What the rows say:

- **RabbitMQ** has message properties for the job, content type (such as `application/json`), content encoding and type. Of the first two its guide says "RabbitMQ does not validate or use these fields, it exists for applications and plugins to use and interpret", and the same of type ([publishers](https://www.rabbitmq.com/docs/publishers)). Teams that want schemas use a registry from the Kafka world from their own code, or agree on JSON Schema files in a repository.
- **NATS** gives every message optional headers (`HPUB` in place of `PUB`), "similar, in structure and semantics, to HTTP headers as `name: value` pairs", after a `NATS/1.0` version line ([protocol](https://docs.nats.io/reference/reference-protocols/nats-protocol)). A content type or schema id is a header the application defines; the server neither reads nor checks it.
- **Redpanda**'s registry "is built directly into the Redpanda binary", keeps its data in an internal `_schemas` topic, listens on port 8081 and supports "Avro, Protobuf, and JSON" ([Redpanda, a vendor source](https://docs.redpanda.com/current/manage/schema-reg/schema-reg-overview/)). Its API guide sets up "Confluent serializers" against it with `auto.register.schemas=false`, the pairing of the last lesson ([Schema Registry API](https://docs.redpanda.com/current/manage/schema-reg/schema-reg-api/)). With an Enterprise licence its brokers can drop records whose schema id is not registered; the check "only checks that the schema ID encoded in the record is registered in the Schema Registry", not the payload ([schema ID validation](https://docs.redpanda.com/current/manage/schema-reg/schema-id-validation/)). Confluent Server's broker-side validation, which "requires a Confluent Enterprise license", is the same idea: the broker "returns an error to the producer and discards the message", and the whole batch if one message in it fails ([Confluent](https://docs.confluent.io/platform/current/schema-registry/schema-validation.html)). Apache Kafka has neither. [[redpanda-compared]] runs it.
- **Pulsar** stores the schema with the topic: it "is stored and enforced on a per-topic basis and cannot be stored at the namespace or tenant level", and each message carries its schema version ([understand schema](https://pulsar.apache.org/docs/next/schema-understand/)). Its compatibility strategies mirror the Kafka registries', and "for Avro and JSON, the default one is `FULL`". By default "a producer without a schema can produce any messages to a topic with schemas"; enforcing schemas is a namespace policy, or `isSchemaValidationEnforced=true` in `broker.conf` for the whole cluster.
- **Redis Streams**: "Each stream entry consists of one or more field-value pairs, somewhat like a dictionary or a Redis hash" ([streams](https://redis.io/docs/latest/develop/data-types/streams/)), with the values read back as strings. Each entry names its fields, as JSON does, and nothing checks them.
- **AWS Glue Schema Registry** is a managed registry with serdes libraries and "convenient integrations with Apache Kafka, Amazon Managed Streaming for Apache Kafka, Amazon Kinesis Data Streams, Amazon Managed Service for Apache Flink, and AWS Lambda"; it is "serverless and free to use", limited to 10,000 schema versions per account in each AWS Region and 170 KB per schema ([Glue](https://docs.aws.amazon.com/glue/latest/dg/schema-registry.html)). Its `_ALL` modes check "against all previous schema versions", the transitive ones, and `DISABLED` freezes a schema: "No new versions can be added." Its serializer "decorates each record with the schema version ID" and its deserializer "parses the schema version ID from the record payload" ([how it works](https://docs.aws.amazon.com/glue/latest/dg/schema-registry-works.html)): a Glue id in Glue's framing, not the 5-byte Confluent header, so a topic written with Glue's serdes needs Glue's deserializers.
- **Azure Event Hubs** includes a Schema Registry on the Standard, Premium and Dedicated tiers, organized in schema groups whose compatibility mode is Backward, Forward or None, and "schema evolution is supported for Avro schema format only" ([Event Hubs](https://learn.microsoft.com/en-us/azure/event-hubs/schema-registry-concepts)).
- **Google Pub/Sub** is the only one here where the service itself validates every message: "If a specific message does not conform to the schema, the message is not published" ([Pub/Sub schemas](https://docs.cloud.google.com/pubsub/docs/schemas)). A schema can have up to 20 revisions.

When you would pick each, for this problem:

- **Kafka or Redpanda with a registry** when many teams share long-lived topics and need enforced, tested evolution; Redpanda if you want the registry inside the broker.
- **Pulsar** when you want the schema tied to the topic and checked by the brokers at connect time.
- **Google Pub/Sub** when every message must be validated by the service, not trusted to clients.
- **AWS Glue or Azure Schema Registry** when you are on that cloud's streams (MSK, Kinesis, Event Hubs) and want a managed registry with IAM or Entra ID permissions.
- **RabbitMQ, NATS or Redis Streams** when producers and consumers are owned by one team and a content type header plus shared code is enough; add a registry from your own code if that stops being true.

```mistakes
- **Assuming Apicurio enforces BACKWARD by default.** Its check endpoint does; registration does not until `PUT /config` sets a level.
- **Adding an Avro field without a default under BACKWARD.** New readers cannot read old records; the registry refuses it.
- **Using non-transitive modes on topics that are replayed.** Each step checks only against the latest version; an old record can still break the newest reader.
- **Upgrading in the wrong order.** BACKWARD wants consumers first, FORWARD producers first.
- **Using NONE to push a breaking change through.** Put the new shape on a new topic and migrate.
```

## Practice

```quiz
id: ce-backward
question: A subject is BACKWARD. Which change does the registry accept?
options:
  - Adding a field with no default
  - text: Removing a field
    correct: true
  - Changing a long field to int
  - Renaming a field
explain: A new reader ignores a field only old data has; adding a field without a default leaves old data unreadable.
```

```quiz
id: ce-order
question: A subject is FORWARD. Which side do you upgrade first?
options:
  - Consumers
  - text: Producers
    correct: true
  - Both at the same moment
  - It does not matter
explain: Old readers can read new data, so producers can switch first and consumers follow.
```

```quiz
id: ce-transitive
question: Versions 1 and 2 are registered. Under BACKWARD (not transitive), version 3 is checked against which versions?
options:
  - Versions 1 and 2
  - text: Version 2 only
    correct: true
  - Version 1 only
  - None
explain: Only the _TRANSITIVE modes check every earlier version.
```

```quiz
id: ce-apicurio
question: A fresh Apicurio Registry has no compatibility level configured. What happens when an incompatible version is registered through its Confluent-compatible API?
options:
  - It is refused, because BACKWARD is the default
  - text: It is accepted; only the compatibility check endpoint applies BACKWARD by default
    correct: true
  - It is accepted as a new subject
  - The registry asks for confirmation
explain: Apicurio enforces compatibility on registration only once a rule is set with PUT /config or PUT /config/{subject}.
```

```quiz
id: ce-pubsub
question: In which of these does the service itself refuse a message that does not match the topic's schema?
options:
  - RabbitMQ
  - Apache Kafka with Confluent Schema Registry
  - text: Google Pub/Sub with a schema attached to the topic
    correct: true
  - NATS JetStream
explain: In Kafka the serializer checks; the Apache Kafka broker stores any bytes.
```

```task
id: ce-full
title: A FULL subject, and a version that passes it
goal: |
  The subject `invoices-value` has version 1, `/home/learner/lab/schemas/invoice-v1.avsc`. Set its compatibility level to `FULL`, then register a version 2 that adds an `int` field `due_days` with the default `30`. Save the new schema as `/home/learner/lab/schemas/invoice-v2.avsc` first.
folder: /home/learner/lab/schemas
setup: |
  @include shared/registry.sh
  fresh_registry
  rm -f /home/learner/lab/schemas/invoice-v2.avsc
  printf '%s' '{"type":"record","name":"Invoice","namespace":"shop","fields":[{"name":"id","type":"string"},{"name":"total_cents","type":"long"}]}' > /home/learner/lab/schemas/invoice-v1.avsc
  register invoices-value /home/learner/lab/schemas/invoice-v1.avsc >/dev/null
hints:
  - "`PUT /config/invoices-value` with the body `{\"compatibility\": \"FULL\"}`."
  - "`jq '.fields += [{\"name\": \"due_days\", \"type\": \"int\", \"default\": 30}]' invoice-v1.avsc > invoice-v2.avsc` writes the new schema."
checks:
  - name: invoices-value is FULL
    run: curl -s http://localhost:8081/apis/ccompat/v7/config/invoices-value | jq -r .compatibilityLevel
    expect: FULL
  - name: invoices-value has two versions
    run: curl -s http://localhost:8081/apis/ccompat/v7/subjects/invoices-value/versions
    expect: "[1,2]"
  - name: version 2 has due_days, an int with default 30
    run: curl -s http://localhost:8081/apis/ccompat/v7/subjects/invoices-value/versions/2 | jq -r .schema | jq -c '.fields[] | select(.name == "due_days") | [.type, .default]'
    expect: '["int",30]'
solution: |
  curl -s -X PUT -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data '{"compatibility": "FULL"}' http://localhost:8081/apis/ccompat/v7/config/invoices-value
  jq '.fields += [{"name": "due_days", "type": "int", "default": 30}]' ~/lab/schemas/invoice-v1.avsc > ~/lab/schemas/invoice-v2.avsc
  jq -n --rawfile schema ~/lab/schemas/invoice-v2.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/invoices-value/versions
```

```task
id: ce-test-first
title: Test, then register the safe one
goal: |
  The subject `customers-value` is `BACKWARD` and has one version. Two teams propose a version 2: `/home/learner/lab/schemas/cand-a.avsc` and `/home/learner/lab/schemas/cand-b.avsc`. Use the compatibility endpoint to find the one that is compatible with the latest version, and register only that one.
folder: /home/learner/lab/schemas
setup: |
  @include shared/registry.sh
  fresh_registry
  cd /home/learner/lab/schemas
  printf '%s' '{"type":"record","name":"Customer","namespace":"shop","fields":[{"name":"id","type":"string"},{"name":"email","type":"string"}]}' > customer-v1.avsc
  printf '%s' '{"type":"record","name":"Customer","namespace":"shop","fields":[{"name":"id","type":"string"},{"name":"email","type":"string"},{"name":"tier","type":"string"}]}' > cand-a.avsc
  printf '%s' '{"type":"record","name":"Customer","namespace":"shop","fields":[{"name":"id","type":"string"},{"name":"email","type":"string"},{"name":"phone","type":["null","string"],"default":null}]}' > cand-b.avsc
  register customers-value customer-v1.avsc >/dev/null
  set_level customers-value BACKWARD
hints:
  - "`POST /compatibility/subjects/customers-value/versions/latest` with the same body as a registration returns `is_compatible`."
  - "A new field without a default cannot be read from old records."
checks:
  - name: customers-value has two versions
    run: curl -s http://localhost:8081/apis/ccompat/v7/subjects/customers-value/versions
    expect: "[1,2]"
  - name: version 2 is the candidate with phone
    run: curl -s http://localhost:8081/apis/ccompat/v7/subjects/customers-value/versions/2 | jq -r .schema | jq -r '[.fields[].name] | join(",")'
    expect: "id,email,phone"
solution: |
  for c in a b; do jq -n --rawfile schema ~/lab/schemas/cand-$c.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/compatibility/subjects/customers-value/versions/latest; echo " cand-$c"; done
  jq -n --rawfile schema ~/lab/schemas/cand-b.avsc '{schemaType: "AVRO", schema: $schema}' | curl -s -X POST -H 'Content-Type: application/vnd.schemaregistry.v1+json' --data @- http://localhost:8081/apis/ccompat/v7/subjects/customers-value/versions
```
