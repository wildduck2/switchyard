---
id: avro-and-the-writers-schema
title: "Avro and the writer's schema"
summary: "Protobuf and Thrift put a numeric tag in front of every field. Avro puts nothing in front of anything -- the encoded bytes are just the field values, concatenated in schema order, with no tags and no names. That makes Avro the most compact of the three and the only one whose bytes are meaningless on their own: to parse them at all you must have the exact schema the writer used. Compatibility is then not about tags but about resolving the writer's schema against the reader's by field name, filling reader-only fields from defaults and skipping writer-only ones. This lesson encodes a record with no tags, proves the bytes cannot be read with the wrong schema, and then runs Avro's resolution with a reader schema that reorders fields, adds one with a default, and drops another."
minutes: 34
objectives:
  - "Explain Avro's model: no field tags and no field names in the bytes, just values in schema order"
  - Encode a record and show the only readable text in it is the string values, not any field name or tag
  - Show that the bytes cannot be parsed without the exact writer's schema, so the format is not self-describing
  - Resolve a writer's schema against a different reader's schema, matching by name, defaulting reader-only fields and skipping writer-only ones
  - Say where the writer's schema comes from in a file, a database and an RPC, and why Avro suits dynamically generated schemas
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Encoding and Evolution (Chapter 5)"
    url: https://dataintensive.net/
  - title: "Apache Avro specification -- Schema Resolution"
    url: https://avro.apache.org/docs/1.11.1/specification/#schema-resolution
resources:
  - title: "Apache Avro specification -- Data Serialization and Encoding"
    url: https://avro.apache.org/docs/1.11.1/specification/#data-serialization-and-encoding
    kind: spec
  - title: "Avro object container files"
    url: https://avro.apache.org/docs/1.11.1/specification/#object-container-files
    kind: reference
---

Protobuf and Thrift both spend bytes telling you which field is which -- a tag, a wire type, a field
id. Avro spends none. An Avro record is its field values, encoded one after another in the order the
schema lists them, with nothing in between to say where one field ends and the next begins beyond the
values' own self-delimiting encoding. There is no tag. There is no name. If you lay out the bytes you
will find the string values and literally nothing else.

That buys two things and costs one. It buys the smallest encoding of the three, because even the
one-byte tag is gone. It buys a format that is wonderful for data whose schema is generated rather
than hand-written -- dump a database table to Avro and you do not have to invent and never-reuse a
tag number for every column. What it costs is self-description: a pile of Avro bytes means absolutely
nothing without the exact schema that wrote them, because the schema is the only thing that says the
first value is a string called `name` and the next is a long called `id`. Lose the schema and you
have lost the data.

Here is the schema we will encode. Remember as you read the bytes: none of these names will be in
them.

```text
record Person {
  string name;
  long   id;
  string country;
}
```

```mermaid
flowchart TB
  S["Person { name: Alan, id: 1337, country: UK }"]
  S --> E["encoder: write each value in schema order<br/>no tag, no name, no length prefix on the record"]
  E --> W["on the wire: 08 'Alan' f2 14 04 'UK'<br/>just values, back to back"]
  W --> R{"reader has the<br/>writer's schema?"}
  R -->|yes| OK["knows value 1 is string name,<br/>value 2 is long id, ..."]
  R -->|no| G["bytes are meaningless:<br/>nothing says where fields begin"]
```

## Encoding: values, and nothing but values

Avro's primitive encodings are the compact ones you have already met. A `long` or `int` is zig-zag
varint. A `string` is a `long` holding its byte length, then the UTF-8 bytes. A record is just its
fields, encoded in order, concatenated. There is no record header, no field separator, no count.

```console runnable
$ mkdir -p ~/lab/encode/avro && cd ~/lab/encode/avro
$ python3 - <<'PY'
def varint(n):
    out = bytearray()
    while True:
        b = n & 0x7F; n >>= 7
        out.append(b | 0x80 if n else b)
        if not n: return bytes(out)

def zigzag(n):
    return (n << 1) ^ (n >> 63)

def enc_long(n):  return varint(zigzag(n))
def enc_str(s):   b = s.encode(); return enc_long(len(b)) + b

# schema order: name (string), id (long), country (string) -- the ORDER is the only structure
msg = enc_str("Alan") + enc_long(1337) + enc_str("UK")
print("bytes:", len(msg))
print("hex  :", msg.hex())
PY
bytes: 10
hex  : 08416c616ef21404554b
```

The bytes are `08 41 6c 61 6e f2 14 04 55 4b`. Read them: `08` is the zig-zag length of `Alan` (4),
then `Alan`; `f2 14` is the zig-zag varint of the id (1337); `04` is the length of `UK` (2), then
`UK`. Ten bytes, and the only thing in them that is not raw numeric length is the two string values.
There is no `name`, no `id`, no `country`, and no `1`, `2` or `4`. The structure of the record lives
entirely in the fact that you know the schema says string, long, string in that order.

## Without the schema, the bytes are noise

This is the property that makes Avro different in kind, not just in size. Try to read those same ten
bytes with the wrong schema -- say one that thinks the first field is a `long` -- and you do not get
an error about a missing tag, because there are no tags. You get a wrong number, and then the parser
walks off into the middle of a string and produces garbage or crashes, because every field's position
depended on correctly decoding the one before it.

```console runnable
$ cd ~/lab/encode/avro
$ python3 - <<'PY'
def varint(n):
    out = bytearray()
    while True:
        b = n & 0x7F; n >>= 7
        out.append(b | 0x80 if n else b)
        if not n: return bytes(out)
def zigzag(n): return (n << 1) ^ (n >> 63)
def enc_long(n): return varint(zigzag(n))
def enc_str(s): b = s.encode(); return enc_long(len(b)) + b
msg = enc_str("Alan") + enc_long(1337) + enc_str("UK")

def read_varint(buf, i):
    n = shift = 0
    while True:
        b = buf[i]; i += 1
        n |= (b & 0x7F) << shift
        if not (b & 0x80): return n, i
        shift += 7
def read_long(buf, i):
    u, i = read_varint(buf, i)
    return (u >> 1) ^ -(u & 1), i                 # un-zig-zag
def read_str(buf, i):
    ln, i = read_long(buf, i)
    if ln < 0 or i + ln > len(buf):
        raise ValueError("length %d makes no sense here" % ln)
    return buf[i:i+ln].decode("utf-8", "replace"), i + ln

# WRONG schema: pretend the first field is a long, not a string
try:
    i = 0
    first, i = read_long(msg, i)                  # reads 4 -- the string length, as a number
    second, i = read_str(msg, i)                  # now reads from the 'A' of Alan as a length
    print("misread:", first, second)
except Exception as e:
    print("misread: FAILED:", e)
PY
misread: FAILED: length -33 makes no sense here
```

The wrong schema reads the string's length byte as the number 4, then tries to read a string starting
at the `A` of `Alan`, whose first byte it interprets as a length, and the decode collapses. Compare
this with Protobuf, where an old reader with a wrong-but-related schema could still skip fields by
wire type: Avro has no such safety net inside the bytes, because it chose to carry no per-field
metadata at all. The writer's schema is not optional. It is the decoder.

## Schema resolution: the reader's schema meets the writer's

So how does Avro evolve a schema if changing the field order or adding a field changes how the bytes
parse? The answer is **schema resolution**, and it is the heart of Avro. The reader has its own
schema -- the one its code was built against -- and it also obtains the writer's schema (we will see
how in a moment). It decodes the bytes using the **writer's** schema, because that is the only schema
the bytes obey, and then it maps the result onto its **own** schema field by field, **matched by
name**:

- A field in **both** schemas is carried across (with a defined conversion if the types differ, such
  as int to long).
- A field only the **reader** has gets its value from the **default** declared in the reader's
  schema. This is why every field you might add later needs a default.
- A field only the **writer** has is decoded (so the parser keeps its place) and then **dropped**,
  because the reader has nowhere to put it.

Field order does not matter, because matching is by name, not position. Let us run it. The writer
emits `name, id, country`. The reader was built later and its schema is `id, name, country, lang`
with `lang` defaulting to `"en"` -- it reordered the fields, added `lang`, and (to show the other
direction) imagine the writer also had an `internal` field the reader never knew about.

```console runnable
$ cd ~/lab/encode/avro
$ python3 - <<'PY'
def varint(n):
    out = bytearray()
    while True:
        b = n & 0x7F; n >>= 7
        out.append(b | 0x80 if n else b)
        if not n: return bytes(out)
def zigzag(n): return (n << 1) ^ (n >> 63)
def enc_long(n): return varint(zigzag(n))
def enc_str(s): b = s.encode(); return enc_long(len(b)) + b

# WRITER schema and record. Note 'internal', which the reader will not know.
writer = [("name","string"), ("id","long"), ("country","string"), ("internal","string")]
record = {"name":"Alan", "id":1337, "country":"UK", "internal":"secret"}
msg = b"".join(enc_str(record[n]) if t=="string" else enc_long(record[n]) for n,t in writer)

def read_varint(buf, i):
    n = shift = 0
    while True:
        b = buf[i]; i += 1
        n |= (b & 0x7F) << shift
        if not (b & 0x80): return n, i
        shift += 7
def read_long(buf, i):
    u, i = read_varint(buf, i); return (u >> 1) ^ -(u & 1), i
def read_str(buf, i):
    ln, i = read_long(buf, i); return buf[i:i+ln].decode(), i + ln

# decode with the WRITER schema -- the only one the bytes obey
i = 0; decoded = {}
for name, typ in writer:
    v, i = (read_str(msg, i) if typ == "string" else read_long(msg, i))
    decoded[name] = v

# resolve onto the READER schema: reordered, adds lang (default en), drops internal
reader = [("id","long"), ("name","string"), ("country","string"), ("lang","string")]
defaults = {"lang": "en"}
resolved = {}
for name, typ in reader:
    resolved[name] = decoded[name] if name in decoded else defaults[name]

print("resolved:", resolved["id"], resolved["name"], resolved["country"], resolved["lang"])
print("dropped :", [n for n,_ in writer if n not in dict(reader)])
PY
resolved: 1337 Alan UK en
dropped : ['internal']
```

The reader gets `1337 Alan UK en`. The `id` and `name` came across despite the reader listing them in
the opposite order, because they matched by name. The `lang` field, which exists only in the reader's
schema, was filled from its default `"en"` -- so a record written before `lang` existed still reads
cleanly, which is backward compatibility. The `internal` field, which existed only in the writer, was
decoded to keep the parser aligned and then dropped, because the reader has nowhere for it -- which is
forward compatibility. Both directions, one algorithm, keyed on names and defaults rather than tags.

## Where the writer's schema comes from

If the bytes need the writer's schema and the bytes do not contain it, where does the reader get it?
Avro's answer depends on the dataflow, and each path is deliberate.

```mermaid
sequenceDiagram
  participant W as Writer
  participant R as Reader
  Note over W,R: a large file (object container)
  W->>R: schema once in the file header, then millions of records
  Note over W,R: a database row / a message topic
  W->>R: a small schema version number with each record
  R->>R: look the version up in a schema registry
  Note over W,R: an RPC connection
  W->>R: exchange both schemas in the connection handshake
```

- **A large file.** Avro's object container format writes the schema once in the file header, then
  packs millions of records after it with no per-record overhead. The schema cost is amortised to
  nothing, which is why Avro is a favourite for data lakes and Hadoop-style bulk storage.
- **A database or a message stream.** You cannot afford the full schema on every row or every
  message, so each record carries a small schema **version number**, and the reader looks that number
  up in a **schema registry** -- a shared service that maps version to schema. (Confluent's registry
  for Kafka is the common example, and it is the subject of a later lesson in this part.)
- **An RPC connection.** The two ends exchange their schemas once during the connection handshake and
  use them for every call on that connection.

The reason this design is a genuine advantage, and not just a complication, is **dynamically generated
schemas**. Because Avro fields have no tag numbers to assign and protect, you can generate a schema
straight from a database table's columns, re-generate it the moment the table changes, and never face
the Protobuf chore of allocating a fresh tag for each column and guarding it against reuse forever. A
schema derived from a relational table, column names and all, just works. That is why Avro is the
format you reach for when the schema is a product of some other system rather than something a person
sat down and numbered.

```quiz
id: av-no-tags
question: "What is in an Avro-encoded record besides the field values themselves?"
options:
  - text: "Nothing -- the values are concatenated in schema order, with no field tags, no field names, and no record header"
    correct: true
  - text: "A small integer tag before each field, like Protobuf but shorter"
    correct: false
  - text: "The field names as short strings, so the reader can match by name"
    correct: false
  - text: "A length prefix for the whole record followed by tagged fields"
    correct: false
explain: "Avro writes only the values, in the order the schema lists the fields, each in its own self-delimiting encoding (zig-zag varint for integers, a length-prefixed byte run for strings). There is no per-field tag or name and no record framing. That is why it is the most compact of the three and why the schema is mandatory to parse at all -- the order in the schema is the only thing that says which value is which field."
```

```quiz
id: av-need-schema
question: "You are handed a buffer of Avro bytes with no schema. What can you do with it?"
options:
  - text: "Essentially nothing reliable -- without the exact writer's schema there is no way to know where one field ends and the next begins or what each value means"
    correct: true
  - text: "Decode it fully, because Avro records are self-describing like JSON"
    correct: false
  - text: "Skip unknown fields by their wire type, as in Protobuf"
    correct: false
  - text: "Read the field names embedded in the bytes and infer the types"
    correct: false
explain: "Avro carries no per-field metadata, so there is no wire type to skip by and no name to read. The first value's decoding determines where the second begins, so a wrong schema desynchronises immediately and produces garbage or an error. The writer's schema is not documentation; it is the decoder. This is the price Avro pays for being the most compact format, and it is why every Avro dataflow has an explicit way to ship the writer's schema."
```

```quiz
id: av-resolution
question: "A reader's schema lists a field `lang` that the writer's schema did not have, and the writer had a field `internal` the reader does not. How does Avro's schema resolution handle each?"
options:
  - text: "`lang` is filled from the default declared in the reader's schema; `internal` is decoded to keep the parser aligned and then dropped because the reader has nowhere for it"
    correct: true
  - text: "Both fields cause a parse error, because the schemas do not match exactly"
    correct: false
  - text: "`lang` is left null and `internal` is kept as an extra field in the result"
    correct: false
  - text: "The reader must fall back to the writer's schema and ignore its own"
    correct: false
explain: "Resolution decodes with the writer's schema (the only one the bytes obey) and maps onto the reader's by name. A reader-only field takes its value from the reader schema's default, which is why added fields must declare one -- that is backward compatibility. A writer-only field is still decoded so the byte position stays correct, then discarded -- that is forward compatibility. Field order is irrelevant because the match is by name, so the reader can list id before name while the writer did the reverse."
```

```quiz
id: av-dynamic
question: "Why is Avro especially well suited to schemas that are generated from something else, such as a database table's columns?"
options:
  - text: "Avro fields have no tag numbers to assign and protect, so a schema can be generated straight from the columns and regenerated when they change, with no tag allocation or reuse rules to manage"
    correct: true
  - text: "Avro can parse without any schema, so generated schemas are optional"
    correct: false
  - text: "Avro embeds the schema in every record, so generation is unnecessary"
    correct: false
  - text: "Generated schemas are smaller in Avro because field names are omitted from the schema"
    correct: false
explain: "Protobuf and Thrift make you invent a stable integer tag for every field and guarantee you never reuse a retired one -- a real chore for a schema that mirrors a changing table. Avro keys on field names and resolves by name, so there are no tags to allocate; you can derive the schema from the table, regenerate it on a column change, and resolution handles the difference. That, plus the object container's one-schema-per-file layout, is why Avro dominates bulk and data-lake storage."
```

## Practice

```task
id: xav-resolve
title: "Encode with no tags, then resolve two schemas"
goal: |
  Work in `/home/learner/lab/encode/avro/lab`. The setup makes the directory and nothing else.

  Using Avro's primitive encodings -- a long is a zig-zag varint, a string is its zig-zag varint byte
  length followed by the UTF-8 bytes, a record is its fields concatenated in schema order with no tags
  or names -- write a `python3` program that does the following and writes three files.

  The WRITER schema is `name:string, id:long, country:string, internal:string` and the record is
  `{name:"Alan", id:1337, country:"UK", internal:"secret"}`.

  The READER schema is `id:long, name:string, country:string, lang:string` with `lang` defaulting to
  `"en"` -- it reorders the fields, adds `lang`, and does not know `internal`.

  1. `bytes.txt`: one line, the number of bytes in the encoded record under the writer schema (it is
     17 -- 5 for name, 2 for id, 3 for country, 7 for internal).
  2. `resolved.txt`: one line, `id name country lang`, the four reader fields after resolving the
     writer's bytes against the reader's schema -- matched by name, `lang` from its default, `internal`
     dropped.
  3. `needs_schema.txt`: one line, the single word `mismatch` if decoding the same bytes with the
     reader's field list treated as if it were the writer's schema fails or gives a different first
     field than the true one, else `ok`. (It should be `mismatch`, because the bytes only obey the
     writer's schema.)

  Let the program compute everything; do not type the byte count or the resolved values in by hand.
folder: /home/learner/lab/encode/avro/lab
setup: |
  mkdir -p /home/learner/lab/encode/avro/lab
  rm -f /home/learner/lab/encode/avro/lab/*.txt
hints:
  - "zig-zag of n is (n << 1) ^ (n >> 63); a varint writes 7 bits per byte with the top bit set on all but the last. A string is enc_long(len(bytes)) + bytes."
  - "Decode with the WRITER schema into a dict keyed by field name, then build the reader's result by taking each reader field from that dict or, if absent, from the reader's defaults."
  - "For needs_schema.txt, decode the bytes once with the writer schema and once pretending the reader's field list is the writer's; if the second raises or disagrees on the first field, write mismatch."
checks:
  - name: "The record is 17 bytes"
    run: cd /home/learner/lab/encode/avro/lab && test -s bytes.txt && cat bytes.txt
    expect: "17"
  - name: "Resolution reorders, defaults lang, and drops internal"
    run: cd /home/learner/lab/encode/avro/lab && test -s resolved.txt && cat resolved.txt
    expect: "1337 Alan UK en"
  - name: "The bytes cannot be read with the wrong schema"
    run: cd /home/learner/lab/encode/avro/lab && test -s needs_schema.txt && cat needs_schema.txt
    expect: "mismatch"
solution: |
  cd /home/learner/lab/encode/avro/lab
  python3 - <<'PY'
  def varint(n):
      out = bytearray()
      while True:
          b = n & 0x7F; n >>= 7
          out.append(b | 0x80 if n else b)
          if not n: return bytes(out)
  def zigzag(n): return (n << 1) ^ (n >> 63)
  def enc_long(n): return varint(zigzag(n))
  def enc_str(s): b = s.encode(); return enc_long(len(b)) + b

  writer = [("name","string"),("id","long"),("country","string"),("internal","string")]
  record = {"name":"Alan","id":1337,"country":"UK","internal":"secret"}
  msg = b"".join(enc_str(record[n]) if t=="string" else enc_long(record[n]) for n,t in writer)
  open("bytes.txt","w").write("%d\n" % len(msg))

  def read_varint(buf, i):
      n = shift = 0
      while True:
          b = buf[i]; i += 1
          n |= (b & 0x7F) << shift
          if not (b & 0x80): return n, i
          shift += 7
  def read_long(buf, i):
      u, i = read_varint(buf, i); return (u >> 1) ^ -(u & 1), i
  def read_str(buf, i):
      ln, i = read_long(buf, i)
      if ln < 0 or i + ln > len(buf): raise ValueError("bad length")
      return buf[i:i+ln].decode(), i + ln
  def decode(schema):
      i = 0; out = {}
      for name, typ in schema:
          v, i = (read_str(msg, i) if typ == "string" else read_long(msg, i))
          out[name] = v
      return out

  decoded = decode(writer)
  reader = [("id","long"),("name","string"),("country","string"),("lang","string")]
  defaults = {"lang":"en"}
  resolved = {n: (decoded[n] if n in decoded else defaults[n]) for n,_ in reader}
  open("resolved.txt","w").write("%s %s %s %s\n" %
      (resolved["id"], resolved["name"], resolved["country"], resolved["lang"]))

  try:
      wrong = decode(reader)                       # reader list used AS IF it were the writer
      verdict = "ok" if wrong.get("name") == decoded["name"] else "mismatch"
  except Exception:
      verdict = "mismatch"
  open("needs_schema.txt","w").write(verdict + "\n")
  PY
```

```command
id: av-zigzag
question: "Avro encodes an int or long value with which transformation applied before the base-128 varint bytes are written?"
accept:
  - "zigzag"
  - "zig-zag"
  - "zigzag encoding"
  - "zig-zag encoding"
  - "zigzag varint"
placeholder: "a ... transformation"
explain: "Avro applies zig-zag encoding -- (n << 1) ^ (n >> 63) for a 64-bit long -- which maps small-magnitude signed numbers to small unsigned ones (0, -1, 1, -2 become 0, 1, 2, 3) so the varint stays short for negatives as well as positives. Thrift's CompactProtocol uses the same trick. The decoder reverses it with (u >> 1) ^ -(u & 1)."
```

## What to carry away

Avro drops the field tag that Protobuf and Thrift rely on and encodes only the values, in schema
order. That makes it the most compact of the three and the one whose bytes are inert without the exact
writer's schema -- there is no wire type to skip by and no name to read, so a wrong schema
desynchronises on the first field. Evolution is handled not by tags but by schema resolution: decode
with the writer's schema, then map onto the reader's by field name, taking reader-only fields from
their declared defaults and dropping writer-only ones. The writer's schema travels differently per
dataflow -- once in a file header, as a version number resolved through a registry for rows and
messages, or in an RPC handshake. And because there are no tags to allocate and protect, Avro shines
when the schema is generated from something else, like a database table, which is why it owns bulk and
data-lake storage. You have now encoded the same record with all three systems; the next lessons take
these formats into a running service whose schema changes while its clients keep working.

```mistakes
- mistake: "Storing Avro bytes without keeping the writer's schema alongside them"
  fix: "Avro records carry no field names or tags, so the bytes are undecodable without the exact schema that wrote them. Keep the schema in the file header for bulk data, or a schema version plus a registry for rows and messages. Bytes with a lost schema are lost data, full stop."
- mistake: "Adding a field to a reader's schema without a default"
  fix: "A record written before the field existed has no value for it, and resolution fills reader-only fields from their declared default. No default means no legal value for old records, so the added field must declare one -- that is the whole mechanism of backward compatibility in Avro."
- mistake: "Assuming field order must match between writer and reader"
  fix: "Resolution matches fields by name, not position, so a reader may list fields in any order and still read a writer that used another. Order matters only within a single schema, where it determines how the bytes are laid out; across schemas, names are the identity."
- mistake: "Reaching for Protobuf-style tag numbers when the schema is generated from a database"
  fix: "Assigning and forever protecting a tag per column is a chore that fights a schema which mirrors a changing table. Avro has no tags to allocate and resolves by name, so a schema generated straight from the columns and regenerated on each change just works -- which is exactly why Avro dominates data-lake and Hadoop-style storage."
```
