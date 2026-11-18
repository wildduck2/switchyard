---
id: binary-encodings
title: "Binary encodings"
summary: "A textual format repeats every field name on every record and makes the parser tokenize text; a binary format packs the same data into bytes and, when a schema is involved, drops the field names off the wire entirely. This lesson reads a binary encoding byte by byte -- MessagePack's version of a sample record, showing why a self-describing binary format is only a modest win -- and then measures the real prize: a schema-driven binary layout for a batch of sensor readings, encoded next to the same batch in JSON. You weigh the two with wc and a stopwatch and find the binary form both smaller and several times faster to parse, because a known schema means there is nothing to tokenize."
minutes: 34
objectives:
  - Explain why textual formats are fat and slow and what a binary encoding trades to fix it
  - "Distinguish self-describing binary (MessagePack, CBOR, BSON) from schema-driven binary (Protobuf, Thrift, Avro)"
  - Read a MessagePack encoding of a record byte by byte and account for every byte
  - Encode one record as JSON and as a schema-driven binary layout and measure the size difference
  - Measure the parse-cost difference and explain why a known schema makes decoding a memcpy, not a parse
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Encoding and Evolution (Chapter 5)"
    url: https://dataintensive.net/
resources:
  - title: "MessagePack specification"
    url: https://github.com/msgpack/msgpack/blob/master/spec.md
    kind: spec
  - title: "Python struct -- interpret bytes as packed binary data"
    url: https://docs.python.org/3/library/struct.html
    kind: reference
---

A textual format pays twice for readability. It repeats the field names on every single record -- a
million-row export of `{"user_name": ..., "favorite_number": ...}` ships the strings `user_name` and
`favorite_number` a million times each -- and it forces the reader to *tokenize*: walk the text
character by character, find where each value starts and ends, and convert ASCII digits like `1337` or
`3.14159` into machine numbers. Both costs are pure overhead; neither carries any of your data. A binary
encoding trades the readability away to remove them. You can no longer open the bytes in an editor, but
the bytes are smaller and the parser is faster, and on a hot path or a large dataset that trade is
worth making.

Binary encodings come in two families, and the difference between them is the whole story of this part.

```mermaid
flowchart TB
  R["Record: userName, favoriteNumber, interests"]
  R --> J["JSON text<br/>names repeated, numbers as ASCII"]
  R --> M["Self-describing binary<br/>(MessagePack, CBOR, BSON)<br/>names still on the wire"]
  R --> S["Schema-driven binary<br/>(Protobuf, Thrift, Avro)<br/>names replaced by tags; smallest"]
  J -->|81 bytes| J2["read in an editor"]
  M -->|66 bytes| M2["modest win, still self-describing"]
  S -->|far fewer| S2["reader knows the schema;<br/>nothing to tokenize"]
```

## Self-describing binary: MessagePack, byte by byte

The gentler family keeps JSON's data model -- objects, arrays, strings, numbers -- and just packs it
into bytes instead of text. MessagePack, CBOR and BSON all live here. They are *self-describing*: the
bytes still carry the field names and enough type tags that a reader with no schema can decode them,
exactly like JSON. Take the sample record from Designing Data-Intensive Applications:

```console runnable
$ mkdir -p ~/lab/serialize/bin && cd ~/lab/serialize/bin
$ python3 - <<'PY'
import json
rec = {"userName": "Martin", "favoriteNumber": 1337, "interests": ["daydreaming", "hacking"]}
print("JSON (no whitespace):", len(json.dumps(rec, separators=(',', ':'))), "bytes")
PY
JSON (no whitespace): 81 bytes
```

That JSON is 81 bytes. The MessagePack encoding of the same record is 66 bytes, and it is worth
accounting for every one of them, because the breakdown shows exactly where a binary format saves and
where it does not:

- `83` -- one byte: "a map with 3 entries" (the high bits say map, the low bits say 3).
- `a8 userName` -- one length-tag byte ("an 8-character string") then the 8 bytes `userName`. The field
  name is still here, in full.
- `a6 Martin` -- "6-character string" then `Martin`: 7 bytes.
- `ae favoriteNumber` -- "14-character string" then the 14 bytes of the name: 15 bytes. The name again.
- `cd 05 39` -- three bytes: a tag meaning "a 16-bit unsigned integer" then `0x0539`, which is 1337. The
  number is now two bytes instead of the four ASCII characters `1337`.
- `a9 interests` -- "9-character string" then the name: 10 bytes.
- `92` -- one byte: "an array with 2 entries."
- `ab daydreaming` -- "11-character string" then the value: 12 bytes.
- `a7 hacking` -- "7-character string" then the value: 8 bytes.

Add them up -- 1 + 9 + 7 + 15 + 3 + 10 + 1 + 12 + 8 -- and you get 66 bytes. Notice what shrank and what
did not. The structural punctuation (`{`, `}`, `[`, `]`, `"`, `:`, `,`) collapsed into single tag bytes,
and the number got smaller. But `userName`, `favoriteNumber` and `interests` are all still there, in
full, because the format is self-describing and the reader needs them. The field names are most of the
66 bytes, and they are the thing a self-describing format cannot drop. That is why MessagePack is only
a modest win over JSON -- roughly 20% here -- and why it buys you compactness without giving up the
nice property that a reader needs no schema.

## Schema-driven binary: drop the names entirely

The second family makes a bigger bet. If the reader and the writer both already know the schema -- that
a record is a string `userName`, then an integer `favoriteNumber`, then a list of strings `interests`
-- then the field names do not need to be on the wire at all. The writer emits just the values, in the
agreed order, with tiny tags; the reader, holding the same schema, knows that the first value is the
user name without being told. Protocol Buffers, Thrift and Avro all work this way, and they are the
subject of the next module. The payoff is the field names vanish from every record, so the encoding is
dramatically smaller and -- the part people forget -- dramatically faster to parse, because a schema
turns decoding from "tokenize and discover" into "copy the bytes into the fields you already know are
there."

We can measure that payoff right now without any of those libraries, with the plainest possible
schema-driven layout, because Python's `struct` module packs and unpacks fixed binary layouts directly.
Take a realistic record: a batch of sensor readings, each a timestamp and a value. In JSON that is text
like `[[1700000000, 0.0], [1700000001, 0.5], ...]`. As a schema-driven binary it is just the packed
numbers -- the "schema" is simply "an unsigned 32-bit integer then a 64-bit double, repeated," which the
reader knows, so nothing marks where one reading ends and the next begins:

```console runnable
$ cd ~/lab/serialize/bin
$ python3 - <<'PY'
import json, struct
N = 5000
readings = [(1700000000 + i, i * 0.5) for i in range(N)]
text = json.dumps(readings, separators=(',', ':'))
flat = [x for r in readings for x in r]
blob = struct.pack('<' + 'Id' * N, *flat)   # schema: uint32 + double, repeated
print("JSON bytes  :", len(text))
print("binary bytes:", len(blob))
print("bytes/reading in binary:", len(blob) // N)   # exactly 12: 4 for the int, 8 for the double
PY
JSON bytes  : 97781
binary bytes: 60000
bytes/reading in binary: 12
```

The binary form is exactly 12 bytes per reading -- four for the integer, eight for the double, and
nothing else, because the schema supplies all the framing. The JSON is far larger: every reading spends
characters on brackets, a comma, the ASCII digits of the timestamp, and the ASCII digits of the value.
There are no field names here to exaggerate the gap (this record uses positions, not names); a record
with named fields, like the MessagePack one above, would show an even wider margin, because JSON repeats
the names and the schema-driven binary omits them.

## Measure the parse cost

Size is the obvious win; parse speed is the one that matters on a hot path and the one a schema makes
possible. Decoding the binary is a single `struct.unpack` -- the reader already knows the layout, so it
copies 60000 bytes straight into numbers with no scanning. Decoding the JSON means tokenizing 100-odd
thousand characters: find each bracket, each comma, each number, and convert every run of ASCII digits
into a float. Time both over many iterations:

```console runnable
$ cd ~/lab/serialize/bin
$ python3 - <<'PY'
import json, struct, time
N = 5000
readings = [(1700000000 + i, i * 0.5) for i in range(N)]
text = json.dumps(readings, separators=(',', ':'))
blob = struct.pack('<' + 'Id' * N, *[x for r in readings for x in r])
fmt = '<' + 'Id' * N
K = 400
t = time.perf_counter()
for _ in range(K): json.loads(text)
jt = time.perf_counter() - t
t = time.perf_counter()
for _ in range(K): struct.unpack(fmt, blob)
bt = time.perf_counter() - t
print("json parse  : %.3f s" % jt)
print("binary parse: %.3f s" % bt)
print("binary faster by: %.1fx" % (jt / bt))
PY
json parse  : 0.985 s
binary parse: 0.080 s
binary faster by: 12.3x
```

Both calls are implemented in C, so this is a fair fight, and the binary parse wins by several times --
not because C is faster than C, but because there is nothing to tokenize. The schema told the reader the
shape in advance, so decoding is essentially a memory copy; JSON has to discover the shape from the
bytes every time. This is the real reason high-throughput systems reach for Protobuf or Avro on their
internal paths: the size saving is nice, but the parse saving is what shows up in the CPU profile when
you are decoding millions of records a second.

The trade, to be honest about it, is everything you gave up in the last lesson: you cannot read these
bytes in an editor, and -- for the schema-driven family -- the reader must have the schema, so the
writer and reader are now coupled through it. Managing that coupling as the schema changes over time is
the entire subject of the next two modules. But the measurement stands: for data on a hot path or at
rest in bulk, a binary encoding is smaller, and a schema-driven one is both smaller and markedly faster
to parse.

```quiz
id: be-why-binary
question: "What two overheads does a binary encoding remove that a textual format like JSON always pays?"
options:
  - text: "Repeating field names on every record and tokenizing text (scanning characters and converting ASCII numbers)"
    correct: true
  - text: "Encryption and compression, which text always applies"
    correct: false
  - text: "Network round trips and TCP handshakes"
    correct: false
  - text: "Schema validation and type checking"
    correct: false
explain: "A textual record carries its field names every time and stores numbers as ASCII the reader must parse digit by digit; both are pure overhead that carry none of your data. Binary formats pack the structure into tag bytes and store numbers in their native width, and schema-driven ones drop the field names entirely. Encryption, round trips and validation are separate concerns the format does not inherently add."
```

```quiz
id: be-msgpack-names
question: "MessagePack encodes the sample record in 66 bytes versus JSON's 81. Why is the win only modest?"
options:
  - text: "MessagePack is self-describing, so the field names (userName, favoriteNumber, interests) are still on the wire and make up most of the bytes"
    correct: true
  - text: "MessagePack stores numbers as ASCII, like JSON"
    correct: false
  - text: "MessagePack adds a large header that eats most of the saving"
    correct: false
  - text: "The record is too small for any binary format to help"
    correct: false
explain: "Self-describing binary formats keep JSON's data model and let a reader decode with no schema, which means the field names must stay in the bytes. The punctuation collapses into tag bytes and the number shrinks, but the three names dominate the 66 bytes. Dropping the names needs a schema both sides share -- the schema-driven family -- which is where the big size win comes from."
```

```quiz
id: be-schema-drop
question: "A schema-driven binary format (Protobuf, Thrift, Avro) is smaller than a self-describing one mainly because:"
options:
  - text: "The reader and writer share the schema, so field names are replaced by tiny tags or positions and need not appear on the wire"
    correct: true
  - text: "It compresses the data with gzip automatically"
    correct: false
  - text: "It stores only the fields that changed since the last record"
    correct: false
  - text: "It uses 4-bit numbers instead of 8-bit bytes"
    correct: false
explain: "If both sides already know the record is a string then an int then a list, the writer can emit just the values in that order with small tags, and the reader reconstructs the fields from the shared schema. The field names -- the bulk of a self-describing encoding -- disappear from every record. That shared schema is the coupling the next modules are about, and it is what makes the format both smaller and faster to parse."
```

```quiz
id: be-parse-speed
question: "Why does decoding a schema-driven binary layout beat json.loads on speed, even when both parsers are written in C?"
options:
  - text: "The schema gives the reader the shape in advance, so decoding is essentially a memory copy with no tokenizing or ASCII-number conversion"
    correct: true
  - text: "Binary parsers skip error checking, which is what makes them fast"
    correct: false
  - text: "C is inherently faster than the C that json.loads is written in"
    correct: false
  - text: "The binary is smaller, and parse time depends only on byte count"
    correct: false
explain: "json.loads must discover the structure from the bytes every time -- find each delimiter and convert every run of ASCII digits into a number -- while a struct.unpack against a known layout copies the bytes straight into typed values. The win is the absence of tokenizing, not a faster language or skipped safety. This parse-cost saving, more than the size, is why high-throughput internal paths use Protobuf or Avro."
```

## Practice

```task
id: xbe-measure-binary
title: "Encode one record two ways and measure both"
goal: |
  Work in `/home/learner/lab/serialize/bin/measure`. The setup makes the directory and nothing else.

  Build a batch of `N = 5000` sensor readings, each a pair `(1700000000 + i, i * 0.5)` for i from 0 to
  4999. Encode the batch two ways and measure it, writing three files:

  1. `bytes.txt`: the size in bytes of the schema-driven binary encoding -- each reading packed as a
     little-endian unsigned 32-bit integer followed by a 64-bit double, with no padding. It must be
     exactly `60000` (12 bytes per reading, nothing else -- the schema supplies all the framing).
  2. `smaller.txt`: the word `true` if that binary encoding is smaller than the same batch encoded as
     compact JSON (`json.dumps` with no spaces), else `false`.
  3. `faster.txt`: the word `true` if decoding the binary (one `struct.unpack`) is faster than
     `json.loads` on the JSON, measured by timing each parse over many iterations (use at least a few
     hundred), else `false`.

  Assert relationships, not exact timings: `smaller` and `faster` are invariants that hold on any box,
  while the raw milliseconds wobble, so capture the verdict, not the numbers.
folder: /home/learner/lab/serialize/bin/measure
setup: |
  mkdir -p /home/learner/lab/serialize/bin/measure
  rm -f /home/learner/lab/serialize/bin/measure/*.txt
hints:
  - "The pack format for one reading is '<Id' -- < is little-endian with standard sizes (no alignment padding), I is uint32, d is double; repeat it N times."
  - "Flatten the pairs before packing: [x for r in readings for x in r], then struct.pack('<' + 'Id'*N, *flat)."
  - "Time with time.perf_counter() around a loop of json.loads(text) and a loop of struct.unpack(fmt, blob); compare the totals."
  - "Write the words true/false yourself from the comparisons; do not write the raw timings into the graded files."
checks:
  - name: "The binary layout is exactly 12 bytes per reading"
    run: cd /home/learner/lab/serialize/bin/measure && test -s bytes.txt && cat bytes.txt
    expect: "60000"
  - name: "The binary encoding is smaller than the JSON"
    run: cd /home/learner/lab/serialize/bin/measure && test -s smaller.txt && cat smaller.txt
    expect: "true"
  - name: "The binary parse is faster than json.loads"
    run: cd /home/learner/lab/serialize/bin/measure && test -s faster.txt && cat faster.txt
    expect: "true"
solution: |
  cd /home/learner/lab/serialize/bin/measure
  python3 - <<'PY'
  import json, struct, time
  N = 5000
  readings = [(1700000000 + i, i * 0.5) for i in range(N)]
  text = json.dumps(readings, separators=(',', ':'))
  fmt = '<' + 'Id' * N
  blob = struct.pack(fmt, *[x for r in readings for x in r])
  open("bytes.txt", "w").write(str(len(blob)) + "\n")
  open("smaller.txt", "w").write(("true" if len(blob) < len(text) else "false") + "\n")
  K = 400
  t = time.perf_counter()
  for _ in range(K): json.loads(text)
  jt = time.perf_counter() - t
  t = time.perf_counter()
  for _ in range(K): struct.unpack(fmt, blob)
  bt = time.perf_counter() - t
  open("faster.txt", "w").write(("true" if bt < jt else "false") + "\n")
  PY
```

```command
id: be-struct-fmt
question: "Write the Python struct format string that packs one reading as an unsigned 32-bit integer then a 64-bit double, little-endian with no padding."
accept:
  - "<Id"
  - "'<Id'"
  - "\"<Id\""
placeholder: "<..>"
explain: "< selects little-endian byte order and, crucially, standard sizes with no alignment padding, so the reading is exactly 4 + 8 = 12 bytes. I is a 32-bit unsigned integer and d is a 64-bit double. Repeat the two letters per reading. The absence of padding is why the batch comes out to exactly 12 bytes times the count -- the schema, not the bytes, carries the framing."
```

## What to carry away

A binary encoding trades the thing you liked about text -- reading it with your eyes -- for size and
speed. The self-describing binary formats (MessagePack, CBOR, BSON) keep JSON's model and a reader that
needs no schema, so they still ship the field names and win only modestly. The schema-driven formats
(Protobuf, Thrift, Avro) make the writer and reader share a schema, which lets them drop the field names
off the wire for a much smaller encoding and, more importantly, a decode that is closer to a memory copy
than a parse, because the shape is known in advance. You measured both: the schema-driven layout was
exactly 12 bytes per reading and several times faster to parse than the JSON. The price is coupling --
the reader must have the schema, and the schema will change over time -- and learning to change it
without breaking the readers and writers already running is the whole of the next two modules.

```mistakes
- mistake: "Expecting a self-describing binary format like MessagePack to be dramatically smaller than JSON"
  fix: "It keeps the field names on the wire so a schema-less reader can decode it, and those names are most of the bytes, so the win is modest (often around 20%). The big size win comes from a schema-driven format that drops the names; reach for one when size is the goal."
- mistake: "Thinking the main benefit of a binary format is bandwidth"
  fix: "Size matters, but on a hot path the parse cost usually matters more. A schema-driven decode is close to a memory copy because the reader knows the layout, while a text parser must tokenize and convert every number. The CPU saving is what shows up when you decode millions of records a second."
- mistake: "Using struct without specifying byte order, so '>Id' or native packing adds padding or flips endianness"
  fix: "Native mode ('@', the default) aligns fields and can insert padding and uses the machine's byte order, which makes the encoding non-portable and larger. Prefix the format with < (or >) to get standard sizes, no padding and a fixed byte order both ends agree on."
- mistake: "Adopting a schema-driven binary format without a plan for the schema changing"
  fix: "Smaller and faster comes at the cost of coupling: the reader must hold the schema the writer used, and the two drift apart as the system evolves. Before you commit, learn the compatibility rules -- the next modules on schema evolution and on Protobuf, Thrift and Avro are exactly that, and skipping them trades a size win for a deploy-day outage."
```
