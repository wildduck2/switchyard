---
id: formats-compared
title: Avro, Protobuf, JSON Schema and JSON
summary: "The same order written four ways, byte by byte: plain JSON at 70 bytes, Avro at 18, Protobuf at 22, and JSON Schema, which is JSON with a contract on the side. Build each encoding by hand with printf and read it with od, learn the varints, zig-zag and field tags underneath, and the evolution rule each format is built on: Avro's defaults and name matching, Protobuf's field numbers, JSON Schema's open and closed content models."
minutes: 40
objectives:
  - Encode a record in Avro's binary format by hand, with zig-zag varints and length-prefixed strings
  - Encode the same record in Protobuf, with field tags and wire types
  - Explain why an Avro reader needs the writer's schema and a Protobuf reader does not
  - "State the evolution rule of each format: Avro defaults, Protobuf field numbers and `reserved`, JSON Schema's content model"
  - Choose between plain JSON, JSON Schema, Avro and Protobuf for a topic
sources:
  - title: "Apache Avro 1.12 specification"
    url: https://avro.apache.org/docs/1.12.0/specification/
  - title: "Protocol Buffers: encoding"
    url: https://protobuf.dev/programming-guides/encoding/
  - title: "Protocol Buffers: language guide (proto3), updating a message type"
    url: https://protobuf.dev/programming-guides/proto3/
  - title: "JSON Schema"
    url: https://json-schema.org/
  - title: "AWS Glue Schema Registry (compatibility examples for JSON Schema)"
    url: https://docs.aws.amazon.com/glue/latest/dg/schema-registry.html
  - title: "Confluent: schema evolution and compatibility"
    url: https://docs.confluent.io/platform/current/schema-registry/fundamentals/schema-evolution.html
---

## One order, four ways

Every format below encodes this order: id `o-1001`, customer `c-42`, a total of 1999 cents, currency `EUR`. The rest of the module uses the same record, so its bytes will come back.

## Plain JSON

```console runnable
$ mkdir -p ~/lab/schemas

$ printf '{"id":"o-1001","customer":"c-42","amount_cents":1999,"currency":"EUR"}' > ~/lab/schemas/order.json

$ wc -c < ~/lab/schemas/order.json
70
```

`printf` writes the text with no newline, `>` saves it, and `wc -c < file` counts its bytes without printing the name. 70 bytes: 30 of them are field names, 23 are quotes, colons, commas and braces, and the data itself is 17 characters.

JSON is **self-describing**: a reader needs nothing else to parse it. It has no schema, though: nothing says `amount_cents` is required, or that it is an integer and not `"1999"` or `19.99`. Its numbers are also only "numbers"; JavaScript and many parsers read them as 64-bit floats, so integers past 2^53 lose digits.

## JSON Schema: JSON with a contract

**JSON Schema** leaves the bytes alone. The record is still the 70 bytes above; the schema is a separate JSON document that says what a valid record looks like ([json-schema.org](https://json-schema.org/)):

```json
{
  "$schema": "http://json-schema.org/draft-07/schema#",
  "title": "Order",
  "type": "object",
  "properties": {
    "id": {"type": "string"},
    "customer": {"type": "string"},
    "amount_cents": {"type": "integer"},
    "currency": {"type": "string", "minLength": 3, "maxLength": 3}
  },
  "required": ["id", "customer", "amount_cents", "currency"]
}
```

- **`$schema`** names the draft of the JSON Schema standard the document follows; validators differ between drafts.
- **`type: object`** and **`properties`**: the value is an object, and each listed property has its own schema.
- **`required`**: the properties that must be present. A property not listed may be missing.
- **`minLength` and `maxLength`**: constraints beyond the type. JSON Schema can say much more than Avro or Protobuf here: patterns, ranges, enums.

A serializer validates each value against the schema before sending it, so `"amount_cents": "1999"` is refused at the producer. What JSON Schema cannot do is make the record smaller or say how to read an old record with a new schema. Its evolution depends on one setting, the **content model**:

- **Open** (the default): `additionalProperties` is not set, so a record may carry properties the schema does not list.
- **Closed**: `"additionalProperties": false`, so it may not.

The model decides which changes are safe. AWS's Glue Schema Registry guide gives the cases plainly ([Glue schema registry](https://docs.aws.amazon.com/glue/latest/dg/schema-registry.html)): a new version that adds an optional property is backward compatible only "as long as the original schema version does not allow any additional properties", because in an open model an old record may already carry a property of that name with another type. In a closed model the reverse bites: old readers refuse any property they do not list. Confluent's guide spends a long section on these cases ([schema evolution](https://docs.confluent.io/platform/current/schema-registry/fundamentals/schema-evolution.html)). JSON Schema suits teams that want JSON on the wire, readable in any tool, with validation; it is the weakest of the three at evolution.

## Avro: no names on the wire

Avro's binary encoding writes only the values, in the order the schema declares the fields. The schema for the order:

```json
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
```

`namespace` plus `name` gives the type's full name, `shop.Order`, which registries and the record-name strategies of the next lesson use. Two encoding rules from the [specification](https://avro.apache.org/docs/1.12.0/specification/) are enough to write the order by hand:

- **`int` and `long`** are written as **zig-zag varints**. Zig-zag maps signed numbers to unsigned ones so that small negatives stay small: 0 becomes 0, -1 becomes 1, 1 becomes 2, -2 becomes 3, and n becomes 2n for n ≥ 0. The varint then writes 7 bits per byte, low bits first, with the top bit set on every byte but the last.
- **`string`** is "a long followed by that many bytes of UTF-8 encoded character data".

So the order is:

| Field | Value | Bytes | Why |
| --- | --- | --- | --- |
| `id` | `o-1001` | `0c` + 6 bytes | length 6, zig-zag 12, `0x0c` |
| `customer` | `c-42` | `08` + 4 bytes | length 4, zig-zag 8 |
| `amount_cents` | 1999 | `9e 1f` | zig-zag 3998 = 31 × 128 + 30; low 7 bits 30 with the top bit set is `0x9e`, then 31 is `0x1f` |
| `currency` | `EUR` | `06` + 3 bytes | length 3, zig-zag 6 |

Write those bytes with `printf`, whose octal escapes write any byte: `\014` is 12 (`0x0c`), `\010` is 8, `\236` is `0x9e`, `\037` is `0x1f` and `\006` is 6.

```console runnable
$ printf '\014o-1001\010c-42\236\037\006EUR' > ~/lab/schemas/order.avro

$ wc -c < ~/lab/schemas/order.avro
18

$ od -An -tx1 -c ~/lab/schemas/order.avro
  0c  6f  2d  31  30  30  31  08  63  2d  34  32  9e  1f  06  45
  \f   o   -   1   0   0   1  \b   c   -   4   2 236 037 006   E
  55  52
   U   R
```

`od -An -tx1 -c` dumps the file with no address column (`-An`), each byte in hex (`-tx1`) and as a character (`-c`), so every length byte sits next to the text it counts. With both, od gives every column four characters so the two lines line up, and puts 16 bytes on a line, which is why `U` and `R` wrap onto a second pair. In the character line, `\f` and `\b` are C's escapes for the bytes 0x0c and 0x08, and a byte with no printable form shows as three octal digits: `236` is 0x9e, `037` is 0x1f and `006` is 0x06, the same octal numbers the `printf` used. 18 bytes, against JSON's 70.

There is no field name and no type in those bytes. A reader that does not have this exact schema cannot even tell where `customer` ends and `amount_cents` begins, because `08` could be a length or a number. That is the price of Avro's size: **every read needs the writer's schema**. A Kafka record carries a schema id for exactly that reason.

### Avro's evolution rules

Avro matches the writer's and reader's fields **by name**, so fields can be reordered, and resolves differences by the rules the first lesson quoted:

- A field only the writer has is skipped.
- A field only the reader has takes the reader's `default`; with no default, the read fails.
- Some types are promoted: an `int` can be read as `long`, `float` or `double`, a `long` as `float` or `double`, a `float` as `double`, `string` and `bytes` as each other.
- An enum symbol the reader does not know takes the reader's enum default, if there is one.

An **optional** field is a union with `null`, with `null` as its default:

```json
{"name": "note", "type": ["null", "string"], "default": null}
```

A union is written as the index of the branch, a zig-zag `int`, then the value: `null` is the byte `00`, and the string `gift wrap` is `02`, then `12` for the length 9, then the text. Defaults are what make Avro evolve well: add a field with a default and old records still read.

Why `null` first? The 1.12 specification lets a union's default match any of its branches: "Default values for union fields correspond to the first schema that matches in the union." Earlier versions of the specification required the default to match the first branch, and libraries written against them may still refuse anything else. With `null` first, a `null` default is valid everywhere.

## Protobuf: field numbers on the wire

Protobuf describes the same order in a `.proto` file:

```proto
syntax = "proto3";
package shop;

message Order {
  string id = 1;
  string customer = 2;
  int64 amount_cents = 3;
  string currency = 4;
}
```

The numbers are **field numbers**, and they, not the names, go on the wire. Each field is written as a **tag**, `(field_number << 3) | wire_type`, then the value ([encoding](https://protobuf.dev/programming-guides/encoding/)). The wire type says how long the value is: 0 is a varint, 2 is length-delimited (strings, bytes, nested messages), 1 and 5 are fixed 8 and 4 bytes. So:

| Field | Tag | Value bytes |
| --- | --- | --- |
| `id = 1`, string | `(1 << 3) \| 2` = `0a` | `06` + `o-1001` |
| `customer = 2`, string | `(2 << 3) \| 2` = `12` | `04` + `c-42` |
| `amount_cents = 3`, int64 | `(3 << 3) \| 0` = `18` | `cf 0f`: 1999 as a plain varint, 15 × 128 + 79 |
| `currency = 4`, string | `(4 << 3) \| 2` = `22` | `03` + `EUR` |

`int64` is a plain varint, not zig-zag: a negative `int64` takes ten bytes, which is why Protobuf has `sint64` for fields that are often negative.

```console runnable
$ printf '\012\006o-1001\022\004c-42\030\317\017\042\003EUR' > ~/lab/schemas/order.pb

$ wc -c < ~/lab/schemas/order.pb
22

$ od -An -tx1 ~/lab/schemas/order.pb
 0a 06 6f 2d 31 30 30 31 12 04 63 2d 34 32 18 cf
 0f 22 03 45 55 52
```

22 bytes: four more than Avro, one tag byte per field. Those tags buy something Avro does not have: a reader can **walk the record without the schema**. It reads a tag, knows the wire type, and can skip a field it does not know. Old code reading a record with a new field 5 skips it, and proto3 messages "preserve unknown fields", so code that reads a message and writes it back keeps field 5 ([proto3 guide](https://protobuf.dev/programming-guides/proto3/)). It still needs the `.proto` to know what field 3 *means*, so registries store Protobuf schemas too.

### Protobuf's evolution rules

From the [proto3 guide](https://protobuf.dev/programming-guides/proto3/), "Updating a message type":

- "Changing field numbers for any existing field is not safe." A field number is the field's identity.
- "Adding new fields is safe": "old binaries simply ignore the new field when parsing."
- When you delete a field, "you must reserve the deleted field number", with `reserved 4;` and usually `reserved "currency";`, so nobody reuses it for something else.
- In proto3 every field is optional. A missing scalar reads as its zero value, "for numeric types, the default value is zero", and the reader cannot tell missing from zero unless the field is declared `optional`.

There are no defaults to write and no required fields to break, so most Protobuf changes are compatible in both directions. The dangerous ones are renumbering, reusing a number, and changing a field's type to one with another wire type.

## Side by side

| | Plain JSON | JSON Schema | Avro | Protobuf |
| --- | --- | --- | --- | --- |
| The order, in bytes | 70 | 70 | 18 | 22 |
| On the wire | names and values as text | the same text | values only, in schema order | field number and wire type, then value |
| Readable without the schema | yes | yes | no | its structure, not its meaning |
| Types | string, number, boolean, null, array, object | JSON's, plus `integer` and constraints | primitives, records, enums, arrays, maps, unions, fixed, logical types | scalars, messages, enums, repeated, map, oneof |
| Required fields | no such thing | `required` | every field without a default | none in proto3 |
| Missing field on read | absent, reads as null or undefined | the same | the reader's default, or an error | the zero value |
| Evolution built on | nothing | the content model | names and defaults | field numbers |
| Schema in code | none | none, or generated types | generic records, or generated classes | generated classes, usually |

The byte counts are for this record; with a compression codec ([[producer-basics]]) on a batch of similar records, the gap between JSON and the binary formats narrows, since repeated field names compress well. The schema, the validation and the evolution rules do not come back with compression.

When you would pick each:

- **Avro** for most Kafka topics: smallest records, schema evolution designed for exactly this, and the best support across the Kafka ecosystem (Connect, Streams, the registries all started with it).
- **Protobuf** when the same types already exist for gRPC services, or several languages want generated classes; its field numbers make it forgiving to evolve.
- **JSON Schema** when consumers need readable JSON (logs, browsers, tools that know no binary format) and you still want validation.
- **Plain JSON** for prototypes and internal topics with one producer and one consumer that deploy together, accepting the first lesson's risk.

```mistakes
- **Reading Avro without the writer's schema.** The bytes have no names or types; a different schema reads garbage or fails.
- **Adding an Avro field with no default.** New readers cannot read old records; use a default, `null` for an optional field.
- **Reusing or renumbering a Protobuf field.** Old records decode into the wrong field; reserve deleted numbers.
- **Expecting proto3 to say a field was missing.** It reads as zero unless the field is `optional`.
- **Putting `null` second in an optional field's union.** Avro 1.12 accepts a `null` default on any branch, but older readers and libraries require the default to match the first branch; write `["null", "string"]`.
```

## Practice

```quiz
id: fc-zigzag
question: How does Avro write the long value 3?
options:
  - "`03`"
  - text: "`06`"
    correct: true
  - "`00 00 00 03`"
  - "`33`, the character 3"
explain: Zig-zag turns n ≥ 0 into 2n, so 3 becomes 6, which fits in one varint byte.
```

```quiz
id: fc-tag
question: In Protobuf, what is the tag byte of field number 2 when it is a string?
options:
  - "`02`"
  - "`10`"
  - text: "`12`"
    correct: true
  - "`22`"
explain: (2 << 3) | 2 = 16 + 2 = 18 = 0x12. Wire type 2 is length-delimited.
```

```quiz
id: fc-skip
question: Old code reads a record with a field it does not know. Which format lets it skip that field without having the writer's schema?
options:
  - Avro
  - text: Protobuf
    correct: true
  - Neither
  - Both
explain: Protobuf's tag carries the wire type, so the length is known; Avro's bytes need the writer's schema even to find field boundaries.
```

```quiz
id: fc-optional
question: Which Avro field declaration is an optional field that old records without it can be read with?
options:
  - '`{"name": "note", "type": "string"}`'
  - '`{"name": "note", "type": ["null", "string"]}`'
  - text: '`{"name": "note", "type": ["null", "string"], "default": null}`'
    correct: true
  - '`{"name": "note", "type": "null"}`'
explain: The union with null lets the field be empty, and the default is what a reader fills in for old records without the field. With no default, reading an old record fails.
```

```task
id: fc-avro-by-hand
title: Encode Avro by hand
goal: |
  The schema `shop.Item` has two fields, `sku` of type `string` and `qty` of type `int`. Write the Avro binary encoding of the item with `sku` = `A1` and `qty` = `3`, and nothing else, to `/home/learner/lab/schemas/item.avro`.
folder: /home/learner/lab/schemas
setup: |
  mkdir -p /home/learner/lab/schemas
  rm -f /home/learner/lab/schemas/item.avro
hints:
  - "A string is its length as a zig-zag varint, then the bytes. `A1` has length 2."
  - "Zig-zag of n ≥ 0 is 2n. In `printf`, `\\004` is the byte 4."
checks:
  - name: item.avro is 4 bytes, 04 41 31 06
    run: od -An -tx1 /home/learner/lab/schemas/item.avro | tr -d ' \n'
    expect: "04413106"
solution: |
  printf '\004A1\006' > ~/lab/schemas/item.avro
```

```task
id: fc-proto-by-hand
title: Encode Protobuf by hand
goal: |
  The message `shop.Item` is `string sku = 1; int32 qty = 2;` in proto3. Write the Protobuf encoding of the item with `sku` = `A1` and `qty` = `3` to `/home/learner/lab/schemas/item.pb`.
folder: /home/learner/lab/schemas
setup: |
  mkdir -p /home/learner/lab/schemas
  rm -f /home/learner/lab/schemas/item.pb
hints:
  - "The tag is `(field_number << 3) | wire_type`: 2 for a string, 0 for a varint."
  - "`int32` is a plain varint, so 3 is the byte 3. In `printf` octal, `\\012` is 0x0a and `\\020` is 0x10."
checks:
  - name: item.pb is 6 bytes, 0a 02 41 31 10 03
    run: od -An -tx1 /home/learner/lab/schemas/item.pb | tr -d ' \n'
    expect: "0a0241311003"
solution: |
  printf '\012\002A1\020\003' > ~/lab/schemas/item.pb
```
