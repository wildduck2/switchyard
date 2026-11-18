---
id: converters-and-transforms
title: Converters and single message transforms
summary: "Between a connector and Kafka sit two layers you configure without writing code. Converters decide what the bytes in the topic look like: JSON with or without an embedded schema, plain strings, raw bytes. Single message transforms reshape each record on the way: wrap it, add fields, convert timestamps, drop or rename fields, mask secrets, change its topic, or drop the record when a predicate matches. This lesson runs one file through three converters and compares the bytes, then builds a chain of transforms on a source and on a sink, and filters records by topic and by header."
minutes: 45
objectives:
  - Describe Connect's data model (schemas, structs, logical types) and the converter's job between it and the bytes
  - Set converters per worker and per connector, and compare what JsonConverter with and without schemas, StringConverter and ByteArrayConverter write
  - Configure a chain of transforms with transforms, transforms.<alias>.type and the $Key and $Value variants
  - Use HoistField, InsertField, TimestampConverter, RegexRouter, ReplaceField and MaskField, and name what the other built-in transforms do
  - Drop records with Filter and the TopicNameMatches, HasHeaderKey and RecordIsTombstone predicates, and invert one with negate
  - Say what a transform should not do, and where that work goes instead
sources:
  - title: "Kafka Connect: user guide, transformations and predicates"
    url: https://kafka.apache.org/44/kafka-connect/user-guide/
  - title: "Kafka Connect configs"
    url: https://kafka.apache.org/44/configuration/kafka-connect-configs/
  - title: "JsonConverter.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/json/src/main/java/org/apache/kafka/connect/json/JsonConverter.java
  - title: "JsonConverterConfig.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/json/src/main/java/org/apache/kafka/connect/json/JsonConverterConfig.java
  - title: "InsertField.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/transforms/src/main/java/org/apache/kafka/connect/transforms/InsertField.java
  - title: "MaskField.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/transforms/src/main/java/org/apache/kafka/connect/transforms/MaskField.java
  - title: "ReplaceField.java (4.4.0)"
    url: https://raw.githubusercontent.com/apache/kafka/4.4.0/connect/transforms/src/main/java/org/apache/kafka/connect/transforms/ReplaceField.java
resources:
  - title: "KIP-66: Single message transforms for Kafka Connect"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-66%3A+Single+Message+Transforms+for+Kafka+Connect
    kind: spec
    note: The design of SMTs and the reasons for keeping them small.
  - title: "KIP-585: Filter and conditional SMTs"
    url: https://cwiki.apache.org/confluence/display/KAFKA/KIP-585%3A+Filter+and+Conditional+SMTs
    kind: spec
    note: Where Filter, predicates and negate came from.
---

## The data in the middle

Connectors do not produce bytes. A source task returns records in Connect's own model, a **schema** and a **value**, and a sink task receives the same. The schema types are:

| Kind | Types |
| --- | --- |
| primitive | `INT8`, `INT16`, `INT32`, `INT64`, `FLOAT32`, `FLOAT64`, `BOOLEAN`, `STRING`, `BYTES` |
| structured | `ARRAY`, `MAP`, `STRUCT` (named fields, each with its own schema) |
| logical (a named primitive) | `Decimal` (bytes), `Date` and `Time` (int32), `Timestamp` (int64) |

Any schema can be optional and have a default. A database row is a `STRUCT` with a field per column; a line of a file is a `STRING`. A record may also have no schema at all (schemaless), its value a plain map or list, which is what JSON without a schema turns into.

The **converter** maps between that model and the bytes in Kafka, once for the key and once for the value. Its settings are `key.converter` and `value.converter` on the worker, and the same keys in a connector's config override them for that connector. Settings for the converter itself are prefixed with the converter key: `value.converter.schemas.enable=false`.

## One file, three converters

klab's worker and a file of two words:

```console runnable
$ mkdir -p ~/lab

$ printf 'hello\nworld\n' > ~/lab/words.txt

$ for t in words-json words-plain words-string; do kafka-topics.sh --bootstrap-server localhost:9092 --create --topic $t --partitions 1; done
Created topic words-json.
Created topic words-plain.
Created topic words-string.

$ klab connect standalone
Connect (standalone) up: http://localhost:8083
```

Three source connectors on the same file, differing only in their value converter. Each has its own name, so each keeps its own offset and reads the file from the start. The last line waits until each topic has its two records, giving up after 60 tries per topic:

```console runnable
$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/as-json/config --data '{"connector.class":"FileStreamSource","file":"/home/learner/lab/words.txt","topic":"words-json"}'
201

$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/as-plain/config --data '{"connector.class":"FileStreamSource","file":"/home/learner/lab/words.txt","topic":"words-plain","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false"}'
201

$ curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/as-string/config --data '{"connector.class":"FileStreamSource","file":"/home/learner/lab/words.txt","topic":"words-string","value.converter":"org.apache.kafka.connect.storage.StringConverter"}'
201

$ for t in words-json words-plain words-string; do w=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic $t | cut -d: -f3)" = 2 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done; done
```

What each wrote, with the value's size in bytes (`%S`):

```console runnable
$ for t in words-json words-plain words-string; do echo "== $t"; kcat -b localhost:9092 -C -t $t -e -q -f '%S %s\n'; done
== words-json
63 {"schema":{"type":"string","optional":false},"payload":"hello"}
63 {"schema":{"type":"string","optional":false},"payload":"world"}
== words-plain
7 "hello"
7 "world"
== words-string
5 hello
5 world
```

- **`JsonConverter`**, `schemas.enable=true` (its default, and klab's worker leaves it on): an **envelope**, `{"schema": ..., "payload": ...}`. The schema travels with every record, so a sink can rebuild typed data (an `INT32` stays an `INT32`, a `Timestamp` stays a timestamp) with no registry. The price is size: 63 bytes to carry 5. With a table of thirty columns, the schema is most of every record.
- **`JsonConverter`**, `schemas.enable=false`: plain JSON, here a JSON string, so `"hello"` in quotes. Small and readable, but the types are gone: a sink sees maps, strings, numbers and booleans and must guess the rest.
- **`StringConverter`**: the value's text as UTF-8, no JSON. Right for lines of text; a struct would come out as its Java `toString()`, which nobody can parse.

The keys are null in all three: the FileStream source sets no key, and every converter maps a null to a null.

The other converters Kafka ships:

| Converter | Bytes |
| --- | --- |
| `org.apache.kafka.connect.converters.ByteArrayConverter` | passed through untouched: the converter for copying records whose format Connect need not understand, as MirrorMaker 2 does |
| `LongConverter`, `IntegerConverter`, `ShortConverter`, `DoubleConverter`, `FloatConverter`, `BooleanConverter` (same package) | one number or boolean, in the Kafka serializers' format |
| `org.apache.kafka.connect.storage.SimpleHeaderConverter` | the default `header.converter`: header values as strings |

`JsonConverter` has a few more settings: `decimal.format` (`BASE64`, the default, or `NUMERIC` for decimals written as JSON numbers), `replace.null.with.default` (on by default: a null field with a default value gets the default), `schemas.cache.size` (1000), and `schema.content`, which gives a sink one fixed schema for all records, with `schemas.enable` left on, so that plain JSON can be read as typed data.

For Avro, Protobuf and JSON Schema, a converter from a schema registry project stores the schema once in the registry and only its id in each record, the best of both: typed and small. [[serialization-and-schemas]] covers the registry; the converters come with it (Confluent's `io.confluent.connect.avro.AvroConverter`, or Apicurio's), installed on the plugin path like any plugin.

A sink must use the converter that matches the topic. A sink with `schemas.enable=true` reading `words-plain` fails at the first record, because `"hello"` has no envelope. That failure, and how to survive it, is in the next lesson.

## Single message transforms

A **transform** (SMT, single message transform) changes one record at a time: "lightweight message-at-a-time modifications", in the user guide's words, "convenient for data massaging and event routing". They run in the worker, between the connector and the converter: on a source after `poll()` and before the converter, on a sink after the converter and before `put()`.

A connector lists its transforms by alias, in order, and configures each under its alias:

```properties
transforms=wrap,stamp
transforms.wrap.type=org.apache.kafka.connect.transforms.HoistField$Value
transforms.wrap.field=line
transforms.stamp.type=org.apache.kafka.connect.transforms.InsertField$Value
transforms.stamp.static.field=origin
transforms.stamp.static.value=web-1
```

- **`transforms`**: the aliases, in the order they run. The alias is any name you like.
- **`transforms.<alias>.type`**: the class. Most transforms come in two: **`$Key`** works on the record's key, **`$Value`** on its value. The `$` is part of the Java class name, so in a shell it belongs inside single quotes.
- **`transforms.<alias>.<setting>`**: the transform's own settings.

### A chain on a source

Lines of an access log, wrapped into a struct, stamped with the record's time and the server's name, the time turned into a date, and the topic renamed:

```console runnable
$ printf 'GET /\nGET /cart\n' > ~/lab/access.log

$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic access.v2 --partitions 1
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic access.v2.
```

The warning is `kafka-topics.sh`'s usual note for a name with a dot: metric names treat `.` and `_` alike, so `access.v2` and `access_v2` would collide. It creates the topic all the same.

The connector, with its chain of four transforms. The JSON spans lines, so it is a block of its own:

```sh runnable
curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/access-in/config --data '{
  "connector.class": "FileStreamSource",
  "file": "/home/learner/lab/access.log",
  "topic": "access",
  "value.converter": "org.apache.kafka.connect.json.JsonConverter",
  "value.converter.schemas.enable": "false",
  "transforms": "wrap,stamp,day,route",
  "transforms.wrap.type": "org.apache.kafka.connect.transforms.HoistField$Value",
  "transforms.wrap.field": "line",
  "transforms.stamp.type": "org.apache.kafka.connect.transforms.InsertField$Value",
  "transforms.stamp.timestamp.field": "ts",
  "transforms.stamp.static.field": "origin",
  "transforms.stamp.static.value": "web-1",
  "transforms.day.type": "org.apache.kafka.connect.transforms.TimestampConverter$Value",
  "transforms.day.field": "ts",
  "transforms.day.target.type": "string",
  "transforms.day.format": "yyyy-MM-dd",
  "transforms.route.type": "org.apache.kafka.connect.transforms.RegexRouter",
  "transforms.route.regex": "(.*)",
  "transforms.route.replacement": "$1.v2"
}'
```

It answers `201`. Then wait for the two records (for up to 60 tries) and read them:

```console runnable
$ w=0; until [ "$(kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic access.v2 | cut -d: -f3)" = 2 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ kcat -b localhost:9092 -C -t access.v2 -e -q
{"line":"GET /","ts":"2026-11-15","origin":"web-1"}
{"line":"GET /cart","ts":"2026-11-15","origin":"web-1"}
```

The single quote opened before `{` holds until the one after `}`, so the shell passes the whole body as one argument. Step by step, for the line `GET /cart`:

1. The connector made a record with a `STRING` value `GET /cart`, for the topic `access`.
2. **`HoistField$Value`** with `field=line` wrapped it: a struct with one field, `line`.
3. **`InsertField$Value`** added fields, after the existing ones and in a fixed order: `timestamp.field=ts` the record's timestamp (as a `Timestamp`; the FileStream source stamps each line with the time it read it), then `static.field`/`static.value` a constant. It can also add `topic.field`, `partition.field`, and for sinks only `offset.field`. A name ending in `!` makes the new field required, `?` optional (the default). A record with no timestamp leaves the field null.
4. **`TimestampConverter$Value`** changed `ts` from a `Timestamp` to a `string` in the `SimpleDateFormat` pattern `yyyy-MM-dd`, in UTC, so the date is the day you run it. Its `target.type` may also be `unix` (with `unix.precision` from `seconds` to `nanoseconds`), `Date`, `Time` or `Timestamp`; with no `field` it converts the whole value.
5. **`RegexRouter`** matched the topic against `regex` and replaced it with `replacement`: `access` became `access.v2`. It has no `$Key`/`$Value` form, since the topic belongs to neither.
6. Then the converter, JSON without schemas.

The topic `access` was never written to. Routing with `RegexRouter` (or `TimestampRouter`, which builds `${topic}-${timestamp}` such as `access-20261114`) is how one connector feeds several topics, or how a sink picks a table or index name.

### A chain on a sink

On a sink the same transforms run on what the converter read. Payments arrive as JSON with a field the warehouse must not see and a card number it must not store:

```console runnable
$ kafka-topics.sh --bootstrap-server localhost:9092 --create --topic payments --partitions 1
Created topic payments.

$ printf '%s\n' '{"id":"p-1","amt":25,"card":"4111111111111111","internal":"x7"}' '{"id":"p-2","amt":40,"card":"5500000000000004","internal":"q2"}' | kcat -b localhost:9092 -P -t payments
```

The sink, with two transforms:

```sh runnable
curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/payments-out/config --data '{
  "connector.class": "FileStreamSink",
  "topics": "payments",
  "file": "/home/learner/lab/payments.txt",
  "value.converter": "org.apache.kafka.connect.json.JsonConverter",
  "value.converter.schemas.enable": "false",
  "transforms": "tidy,mask",
  "transforms.tidy.type": "org.apache.kafka.connect.transforms.ReplaceField$Value",
  "transforms.tidy.exclude": "internal",
  "transforms.tidy.renames": "amt:amount",
  "transforms.mask.type": "org.apache.kafka.connect.transforms.MaskField$Value",
  "transforms.mask.fields": "card",
  "transforms.mask.replacement": "****"
}'
```

It answers `201`. Wait for the two lines (for up to 60 tries):

```console runnable
$ w=0; until [ "$(wc -l 2>/dev/null < ~/lab/payments.txt)" = 2 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ cat ~/lab/payments.txt
{amount=25, card=****, id=p-1}
{amount=40, card=****, id=p-2}
```

- The converter, JSON without schemas, read each value as a map.
- **`ReplaceField$Value`**: `exclude` dropped `internal`, `renames` renamed `amt` to `amount` (pairs `old:new`, comma-separated). `include` instead keeps only the listed fields; `exclude` wins when both name a field.
- **`MaskField$Value`**: `fields` lists what to mask. With no `replacement`, a field becomes the empty value of its type (`0`, `false`, `""`); with one, that value, for strings and numbers.
- The FileStream sink printed each map with Java's `toString()`, `{key=value, ...}`, in the map's own order, which is a hash order and not the order of the JSON: `amount` came first here. A real sink (JDBC, Elasticsearch) would write columns or a document instead.

The card number never reached the file. Masking at the sink keeps it out of that one destination; it is still in the topic, so data that must never be stored anywhere is masked at the source.

### The rest of the built-in transforms

| Transform | Does |
| --- | --- |
| `Cast` | casts fields, or the whole key or value, to another type: `spec=amount:float64` |
| `DropHeaders` | removes headers by name |
| `ExtractField` | replaces the value with one of its fields (`field.syntax.version=V2` reaches nested fields as `a.b.c`) |
| `Filter` | drops the record; used with a predicate, below |
| `Flatten` | nested structs to flat fields named `outer.inner` (`delimiter` changes the dot) |
| `HeaderFrom` | copies or moves fields into headers (`fields`, `headers`, `operation=copy` or `move`) |
| `HoistField` | wraps the value in a struct or map with one field |
| `InsertField` | adds topic, partition, offset, timestamp or a constant |
| `InsertHeader` | adds a constant header (`header`, `value.literal`) |
| `MaskField` | blanks or replaces fields |
| `RegexRouter` | renames the topic by regular expression |
| `ReplaceField` | keeps, drops and renames fields |
| `SetSchemaMetadata` | sets the schema's name or version |
| `TimestampConverter` | converts between string, unix, Date, Time and Timestamp |
| `TimestampRouter` | renames the topic from the topic and the record's timestamp |
| `ValueToKey` | builds the key from fields of the value, for a sink that upserts by key or a topic that must be partitioned by them |

Each of the structure-changing ones works on structs (when the record has a schema) and on maps (schemaless), which is why they ran here on both.

## Predicates

**`Filter`** drops every record it sees. Alone it is useless; with a **predicate** it drops the ones that match. Predicates are declared like transforms, and every transform has two implicit settings: `predicate`, the alias of the predicate that decides whether it runs, and `negate`, which inverts the predicate.

The three Kafka ships:

| Predicate | True for records | Setting |
| --- | --- | --- |
| `org.apache.kafka.connect.transforms.predicates.TopicNameMatches` | whose topic matches a Java regular expression | `pattern` |
| `org.apache.kafka.connect.transforms.predicates.HasHeaderKey` | with at least one header of that name | `name` |
| `org.apache.kafka.connect.transforms.predicates.RecordIsTombstone` | whose value is null | none |

A shop's sink reads every topic named `shop.*`, and must skip the topic `shop.test` and any record a load test marked with a `test` header:

```console runnable
$ for t in shop.orders shop.test; do kafka-topics.sh --bootstrap-server localhost:9092 --create --topic $t --partitions 1; done
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic shop.orders.
WARNING: Due to limitations in metric names, topics with a period ('.') or underscore ('_') could collide. To avoid issues it is best to use either, but not both.
Created topic shop.test.

$ printf 'order-1\norder-2\n' | kcat -b localhost:9092 -P -t shop.orders

$ printf 'order-load-1\n' | kcat -b localhost:9092 -P -t shop.orders -H test=yes

$ printf 'order-staging-1\n' | kcat -b localhost:9092 -P -t shop.test

$ kcat -b localhost:9092 -C -t shop.orders -e -q -f '%s headers=[%h]\n'
%4|1794730078.686|CONFWARN|rdkafka#consumer-1| [thrd:app]: Configuration property api.version.request is deprecated: **Post-deprecation actions: remove this configuration property, brokers < 0.10.0 won't be supported anymore in librdkafka 3.x.** Request broker's supported API versions to adjust functionality to available protocol features. If set to false, or the ApiVersionRequest fails, the fallback version `broker.version.fallback` will be used. **NOTE**: Depends on broker version >=0.10.0. If the request is not supported by (an older) broker the `broker.version.fallback` fallback is used.
order-1 headers=[]
order-2 headers=[]
order-load-1 headers=[test=yes]
```

`-H test=yes` gives every record of that `kcat` run the header `test` with the value `yes`. `%h` prints a record's headers as `name=value` pairs, and nothing for a record with none, hence `headers=[]`. The first line is the librdkafka warning of [[first-steps]], on stderr: kcat turns on `api.version.request` itself whenever its format prints headers, and this librdkafka version warns that the setting is deprecated. It changes nothing in what is read, and `2>/dev/null` hides it. The sink:

```sh runnable
curl -s -o /dev/null -w '%{http_code}\n' -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/shop-out/config --data '{
  "connector.class": "FileStreamSink",
  "topics.regex": "shop\\..*",
  "file": "/home/learner/lab/shop.txt",
  "value.converter": "org.apache.kafka.connect.storage.StringConverter",
  "transforms": "noTestTopic,noTestRecord",
  "transforms.noTestTopic.type": "org.apache.kafka.connect.transforms.Filter",
  "transforms.noTestTopic.predicate": "isTestTopic",
  "transforms.noTestRecord.type": "org.apache.kafka.connect.transforms.Filter",
  "transforms.noTestRecord.predicate": "hasTestHeader",
  "predicates": "isTestTopic,hasTestHeader",
  "predicates.isTestTopic.type": "org.apache.kafka.connect.transforms.predicates.TopicNameMatches",
  "predicates.isTestTopic.pattern": ".*\\.test",
  "predicates.hasTestHeader.type": "org.apache.kafka.connect.transforms.predicates.HasHeaderKey",
  "predicates.hasTestHeader.name": "test"
}'
```

It answers `201`. Then wait until it has read every record, and look at the file:

```console runnable
$ w=0; until [ "$(curl -s localhost:8083/connectors/shop-out/offsets | jq '[.offsets[].offset.kafka_offset] | add')" = 4 ] || [ $w -ge 60 ]; do w=$((w+1)); sleep 1; done

$ cat ~/lab/shop.txt
order-1
order-2
```

- **`topics.regex`**: `shop\..*`, written `shop\\..*` because a backslash in JSON is escaped. It matches `shop.orders` and `shop.test`, and any `shop.` topic created later.
- **`predicates`**: the predicate aliases, then each one's `type` and settings, just like transforms.
- **`transforms.noTestTopic.predicate=isTestTopic`**: this `Filter` runs only when the topic matches `.*\.test`, so it drops everything from `shop.test`.
- **`transforms.noTestRecord.predicate=hasTestHeader`**: this one drops records with a `test` header.

The loop waits until the sink's committed offsets add up to four (3 in `shop.orders`, 1 in `shop.test`): it read all four records and wrote two. Filtered records count as processed, so the group does not lag behind them. A running sink commits only every `offset.flush.interval.ms`, which klab's worker leaves at 60 s, so this loop can take up to a minute; it gives up after 60 tries.

`negate=true` turns a predicate around: `Filter` with `TopicNameMatches` `pattern=shop\.orders` and `negate=true` keeps only `shop.orders`. And `RecordIsTombstone` guards sinks that cannot take a null value: `Filter` with it drops tombstones, or, as another transform's predicate with `negate=true`, it makes that transform skip them. Kafka's own `InsertField` and `ReplaceField` pass a tombstone through unchanged, but a transform from elsewhere may not.

## What a transform is not for

The design (KIP-66) keeps SMTs to one record at a time, with no state, no lookups and no side effects. So they cannot join with other data, aggregate, deduplicate, call an API per record or split one record into several. A transform that tries, written as a custom plugin, slows the whole task and makes its failures look like Connect's. That work belongs in Kafka Streams ([[kafka-streams-basics]]) or another stream processor between two topics, with Connect only moving data in and out.

A good rule: if the change could be described as "the same record, slightly different shape, or not at all", it is an SMT. Anything else is a stream processor.

Stop klab's worker:

```console runnable
$ klab stop
stopped
```

```mistakes
- **Reading a schemas.enable=false topic with schemas.enable=true, or the reverse.** The sink fails at the first record, or sees an envelope as data. The sink's converter must match how the topic was written.
- **Leaving schemas.enable on for big records.** The schema is repeated in every record. Use a schema registry converter, or turn it off if types do not matter.
- **Writing $Value in double quotes in a shell.** The shell expands $Value to nothing. Use single quotes around the JSON.
- **Forgetting that a Filter with no predicate drops everything.**
- **Masking at the sink data that must not be stored at all.** It is still in the topic; mask at the source.
- **Doing lookups, joins or aggregations in a custom SMT.** Use a stream processor between two topics.
```

## Practice

```quiz
id: ct-envelope
question: What does JsonConverter with schemas.enable=true write for the string value hello?
options:
  - text: '{"schema":{"type":"string","optional":false},"payload":"hello"}'
    correct: true
  - '"hello"'
  - 'hello'
  - '{"value":"hello"}'
explain: The schema travels in every record as an envelope; with schemas.enable=false it is the plain JSON "hello".
```

```quiz
id: ct-override
question: The worker's value.converter is JsonConverter. How does one connector write plain strings instead?
options:
  - It cannot; converters are per worker
  - text: By setting value.converter=org.apache.kafka.connect.storage.StringConverter in its own config
    correct: true
  - By setting value.serializer in its config
  - By adding a transform
explain: key.converter and value.converter in a connector's config override the worker's.
```

```quiz
id: ct-order
question: In a source connector, in what order do things happen to a record?
options:
  - text: The task's poll, the transforms in the order of the transforms list, the converters, the producer
    correct: true
  - The converters, the transforms, the producer
  - The transforms in alphabetical order of alias, then the converters
  - The producer, then the transforms
explain: Transforms work on Connect data, so on a source they run before the converter, and on a sink after it.
```

```quiz
id: ct-predicate
question: A sink must skip every record that has a header named replay. What do you configure?
options:
  - text: A Filter transform whose predicate is a HasHeaderKey predicate with name=replay
    correct: true
  - A DropHeaders transform with headers=replay
  - A TopicNameMatches predicate with pattern=replay
  - errors.tolerance=all
explain: DropHeaders removes the header but keeps the record; Filter with a matching predicate drops the record.
```

```quiz
id: ct-negate
question: A Filter has predicate=isOrders, where isOrders is TopicNameMatches with pattern=orders, and negate=true. Which records does it drop?
options:
  - Records in the topic orders
  - text: Records in every topic except orders
    correct: true
  - No records
  - Every record
explain: negate inverts the predicate, so the Filter applies to records whose topic does not match.
```

```quiz
id: ct-not-smt
question: Which job does not belong in a single message transform?
options:
  - Renaming a field
  - Masking a card number
  - Routing records to a topic named after the day
  - text: Enriching each order with the customer's address from another topic
    correct: true
explain: SMTs see one record at a time with no state or lookups; joins belong in a stream processor.
```

```task
id: ct-shape
title: Shape records at the source
goal: |
  klab's standalone worker is running, and `/home/learner/lab/signups.txt` holds two e-mail addresses. Create a source connector `signups-in` that reads it into the topic `signups` so that each record's value is plain JSON (no schema envelope) of the form `{"email":"<the line>","source":"form"}`, using transforms only.
setup: |
  @include shared/connect.sh
  fresh_connect standalone
  fresh_topic signups 1
  mkdir -p /home/learner/lab
  printf 'ana@example.com\nbo@example.com\n' > /home/learner/lab/signups.txt
hints:
  - "`value.converter` and `value.converter.schemas.enable=false` in the connector's config."
  - "`HoistField$Value` with `field=email`, then `InsertField$Value` with `static.field` and `static.value`."
  - "Put the JSON body in single quotes so the shell leaves `$Value` alone."
checks:
  - name: signups-in is running
    run: curl -s localhost:8083/connectors/signups-in/status | jq -r '.connector.state, .tasks[].state'
    expect: |
      RUNNING
      RUNNING
    within: 30
  - name: The records are shaped
    run: kcat -b localhost:9092 -C -t signups -e -q -f '%s\n' 2>/dev/null
    expect: |
      {"email":"ana@example.com","source":"form"}
      {"email":"bo@example.com","source":"form"}
    within: 60
solution: |
  curl -s -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/signups-in/config --data '{"connector.class":"FileStreamSource","file":"/home/learner/lab/signups.txt","topic":"signups","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false","transforms":"wrap,tag","transforms.wrap.type":"org.apache.kafka.connect.transforms.HoistField$Value","transforms.wrap.field":"email","transforms.tag.type":"org.apache.kafka.connect.transforms.InsertField$Value","transforms.tag.static.field":"source","transforms.tag.static.value":"form"}'
```

```task
id: ct-filter-mask
title: Mask and filter at the sink
goal: |
  The topic `cards` holds three JSON records with the fields `id` and `card`; one of them carries a header `test`. Create a sink connector `cards-out` that writes `cards` to `/home/learner/lab/cards.txt`, reading the values as plain JSON (no schema envelope), with every `card` replaced by `****` and the record with the `test` header dropped.
setup: |
  @include shared/connect.sh
  fresh_connect standalone
  fresh_topic cards 1
  kafka-consumer-groups.sh --bootstrap-server localhost:9092 --delete --group connect-cards-out >/dev/null 2>&1 || true
  mkdir -p /home/learner/lab
  rm -f /home/learner/lab/cards.txt
  printf '%s\n' '{"id":"c-1","card":"4111111111111111"}' '{"id":"c-2","card":"5500000000000004"}' | kcat -b localhost:9092 -P -t cards
  printf '%s\n' '{"id":"t-9","card":"4000000000000002"}' | kcat -b localhost:9092 -P -t cards -H test=1
hints:
  - "`MaskField$Value` takes `fields` and `replacement`."
  - "A `Filter` transform with `predicate` set to the alias of a `HasHeaderKey` predicate whose `name` is `test`."
checks:
  - name: cards-out is running
    run: curl -s localhost:8083/connectors/cards-out/status | jq -r '.connector.state, .tasks[].state'
    expect: |
      RUNNING
      RUNNING
    within: 30
  - name: cards.txt has the two real records, masked
    run: sort /home/learner/lab/cards.txt | grep -o 'id=c-[0-9]' ; grep -c 'card=\*\*\*\*' /home/learner/lab/cards.txt
    expect: |
      id=c-1
      id=c-2
      2
    within: 60
  - name: No card number and no test record reached the file
    run: grep -cE '[0-9]{12}|t-9' /home/learner/lab/cards.txt || true
    expect: "0"
solution: |
  curl -s -X PUT -H 'Content-Type: application/json' localhost:8083/connectors/cards-out/config --data '{"connector.class":"FileStreamSink","topics":"cards","file":"/home/learner/lab/cards.txt","value.converter":"org.apache.kafka.connect.json.JsonConverter","value.converter.schemas.enable":"false","transforms":"noTest,mask","transforms.noTest.type":"org.apache.kafka.connect.transforms.Filter","transforms.noTest.predicate":"isTest","transforms.mask.type":"org.apache.kafka.connect.transforms.MaskField$Value","transforms.mask.fields":"card","transforms.mask.replacement":"****","predicates":"isTest","predicates.isTest.type":"org.apache.kafka.connect.transforms.predicates.HasHeaderKey","predicates.isTest.name":"test"}'
```
