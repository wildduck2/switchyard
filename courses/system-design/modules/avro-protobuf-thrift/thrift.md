---
id: thrift
title: "Thrift"
summary: "Thrift came out of Facebook with the same core idea as Protobuf -- a schema where fields carry integer ids, and only the id travels on the wire -- but it ships two different wire formats for the same schema. BinaryProtocol is simple and fat: a type byte and a two-byte field id in front of every field. CompactProtocol is where Thrift converges on Protobuf's tricks: varints, zig-zag integers, and a one-byte field header that stores the id as a delta from the previous field. This lesson encodes the same record three ways and measures all three, so you can see the twenty-one bytes CompactProtocol saves over BinaryProtocol and why, within a byte, it lands exactly where Protobuf does."
minutes: 30
objectives:
  - "Explain Thrift's model: one schema, numeric field ids on the wire, and a choice of wire format"
  - Encode a record in BinaryProtocol and read its fat per-field header of a type byte and a two-byte id
  - Encode the same record in CompactProtocol and read the one-byte header that packs a field-id delta and a type
  - Measure all three encodings and explain why CompactProtocol and Protobuf land within a byte of each other
  - Say what Thrift shares with Protobuf for evolution and where the two genuinely differ
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Encoding and Evolution (Chapter 5)"
    url: https://dataintensive.net/
  - title: "Thrift Compact Protocol specification"
    url: https://github.com/apache/thrift/blob/master/doc/specs/thrift-compact-protocol.md
resources:
  - title: "Thrift Binary Protocol specification"
    url: https://github.com/apache/thrift/blob/master/doc/specs/thrift-binary-protocol.md
    kind: spec
  - title: "Apache Thrift"
    url: https://thrift.apache.org/
    kind: reference
---

Thrift and Protobuf were invented for the same job at about the same time -- Thrift at Facebook,
Protobuf at Google -- and they agree on the central idea completely: you write a schema giving each
field a name and an integer id, you compile it, and on the wire only the id goes, never the name. If
you have the previous lesson in your head, you already know most of how Thrift's bytes behave.

What makes Thrift its own lesson is that it does not ship one wire format; it ships several for the
same schema, and the two that matter teach a lovely point. **BinaryProtocol** is the obvious, honest
encoding: put a type and an id in front of every value, fixed width, no cleverness. **CompactProtocol**
is what you get when you apply every space trick Protobuf uses -- and it ends up, byte for byte,
almost exactly where Protobuf ended up. Watching the same record shrink from one to the other, and
then comparing the small one with Protobuf, is the whole point of this lesson.

Here is the schema, the same shape as before so the comparison is clean.

```text
struct Person {
  1: string name,
  2: i32    id,
  4: list<string> interests,
}
```

```mermaid
flowchart TB
  S["Person { name: Alan, id: 1337, interests: [crypto, maths] }"]
  S --> B["BinaryProtocol<br/>type byte + 2-byte id + fixed-width value<br/>per field"]
  S --> C["CompactProtocol<br/>1-byte header (id delta + type)<br/>+ varint / zig-zag value"]
  B --> BN["46 bytes"]
  C --> CN["25 bytes"]
  CN --> P["Protobuf: 24 bytes<br/>same tricks, same size"]
```

## BinaryProtocol: honest and fat

In BinaryProtocol every field is a type byte, then the field id as a two-byte big-endian integer,
then the value. A string value is a four-byte length then the bytes; an `i32` is four bytes,
big-endian, fixed, whatever the number. A list is an element-type byte, a four-byte count, then the
elements. The struct ends with a single `0` type byte, the STOP marker.

Nothing here adapts to the data. The id 1337 takes four bytes even though it would fit in two; the
field id takes two bytes even though it is 1. That regularity makes the format trivial to implement
and trivial to read with your eyes, and it is why it is the one people reach for when debugging. It
is also why it is big.

```console runnable
$ mkdir -p ~/lab/encode/thrift && cd ~/lab/encode/thrift
$ python3 - <<'PY'
import struct

T_I32, T_STRING, T_LIST, T_STOP = 8, 11, 15, 0

def b_string(s):
    b = s.encode()
    return struct.pack(">i", len(b)) + b

def binary_person(name, id_, interests):
    out = bytearray()
    out += struct.pack(">bh", T_STRING, 1) + b_string(name)        # field 1
    out += struct.pack(">bh", T_I32,    2) + struct.pack(">i", id_) # field 2
    out += struct.pack(">bh", T_LIST,   4)                          # field 4 header
    out += struct.pack(">b", T_STRING) + struct.pack(">i", len(interests))
    for x in interests:
        out += b_string(x)
    out += struct.pack(">b", T_STOP)
    return bytes(out)

msg = binary_person("Alan", 1337, ["crypto", "maths"])
print("binary bytes:", len(msg))
print("hex:", msg.hex())
PY
binary bytes: 46
hex: 0b000100000004416c616e080002000005390f00040b000000020000000663727970746f000000056d6174687300
```

Read the opening: `0b` is the type (string), `00 01` is field id 1, `00 00 00 04` is the length, then
`Alan`. Then `08 00 02 00 00 05 39` is field 2, type i32, id 2, the four-byte value 1337. The field
ids are on the wire as plain integers, exactly like Protobuf's tags -- Thrift just spends more bytes
saying them.

## CompactProtocol: the same record, squeezed

CompactProtocol keeps the ids and types but spends as few bytes as it can on them. Three changes do
almost all the work, and all three are Protobuf's tricks:

- **The field header becomes one byte.** The high nibble holds the field id *as a delta from the
  previous field's id*, and the low nibble holds a compact type code. Fields in a struct are written
  in ascending id order, so the deltas are small -- here 1, 1, 2 -- and fit in four bits. (If a delta
  ever exceeds 15, Thrift falls back to a type byte and a separate zig-zag varint id.)
- **Integers become varints**, base-128, so a small number is one byte instead of four.
- **Signed integers are zig-zagged first.** Zig-zag maps small-magnitude signed numbers to small
  unsigned ones -- `0, -1, 1, -2` become `0, 1, 2, 3` -- so a varint stays short for negative values
  too. 1337 zig-zags to 2674, which is still a two-byte varint.

```console runnable
$ cd ~/lab/encode/thrift
$ python3 - <<'PY'
CT_I32, CT_STRING, CT_LIST = 5, 8, 9

def varint(n):
    out = bytearray()
    while True:
        b = n & 0x7F; n >>= 7
        out.append(b | 0x80 if n else b)
        if not n: return bytes(out)

def zigzag(n):
    return (n << 1) ^ (n >> 63)

def c_string(s):
    b = s.encode()
    return varint(len(b)) + b                      # varint length, not 4 bytes

def compact_person(name, id_, interests):
    out = bytearray()
    prev = 0
    # field 1: string, delta 1
    out.append(((1 - prev) << 4) | CT_STRING); prev = 1
    out += c_string(name)
    # field 2: i32, delta 1
    out.append(((2 - prev) << 4) | CT_I32); prev = 2
    out += varint(zigzag(id_))
    # field 4: list, delta 2
    out.append(((4 - prev) << 4) | CT_LIST); prev = 4
    out.append((len(interests) << 4) | CT_STRING)  # short-form list header
    for x in interests:
        out += c_string(x)
    out.append(0x00)                               # STOP
    return bytes(out)

msg = compact_person("Alan", 1337, ["crypto", "maths"])
print("compact bytes:", len(msg))
print("hex:", msg.hex())
print("field-id deltas:", 1, 1, 2)
PY
compact bytes: 25
hex: 1804416c616e15f21429280663727970746f056d6174687300
field-id deltas: 1 1 2
```

The first byte is `18`: high nibble `1` (field id delta of 1, so id 1), low nibble `8` (compact type
string). One byte now does the job BinaryProtocol spent three on. The id 1337 is `f2 14`, the zig-zag
varint of 2674, two bytes instead of four. The list header is a single byte because two elements fit
in the high nibble. BinaryProtocol was 46 bytes; this is 25.

## The measurement that makes the point

Put all three side by side -- Thrift binary, Thrift compact, and the Protobuf encoding from the last
lesson -- and the lesson lands.

```console runnable
$ cd ~/lab/encode/thrift
$ python3 - <<'PY'
# protobuf encoding of the same Person, from the previous lesson
def varint(n):
    out = bytearray()
    while True:
        b = n & 0x7F; n >>= 7
        out.append(b | 0x80 if n else b)
        if not n: return bytes(out)
def pb_key(t, w): return varint((t << 3) | w)
def pb_bytes(t, s): b = s.encode(); return pb_key(t, 2) + varint(len(b)) + b
def pb_var(t, n): return pb_key(t, 0) + varint(n)
protobuf = pb_bytes(1, "Alan") + pb_var(2, 1337) + pb_bytes(4, "crypto") + pb_bytes(4, "maths")

print("thrift binary :", 46)
print("thrift compact:", 25)
print("protobuf      :", len(protobuf))
PY
thrift binary : 46
thrift compact: 25
protobuf      : 24
```

Thrift binary is 46 bytes, Thrift compact is 25, Protobuf is 24. The twenty-one bytes between the two
Thrift formats is the price of fixed-width ids and values: two bytes per field id become a nibble,
four bytes per integer become a varint, four-byte lengths become varints. And once you have squeezed
all of that out, CompactProtocol and Protobuf are within a single byte of each other -- the byte
being that Thrift wraps the repeated field in a list header and closes the struct with a STOP, while
Protobuf just writes the repeated tag twice and ends with the buffer. Two formats designed
independently, aimed at the same target, hit the same spot. That convergence is the real takeaway:
the compact binary encoding of a tagged record is a largely solved problem, and both landed on it.

## What is the same, and what is actually different

For **evolution**, Thrift is Protobuf with different bytes. Field ids are the identity; keep them
stable, do not reuse a retired id, add new fields that old readers can miss, and renaming is free
because the name is not on the wire. An old reader skips an unknown field by reading its type from
the header and stepping over the value, exactly as in Protobuf.

The genuine differences are elsewhere:

- **Two wire formats for one schema.** You pick BinaryProtocol or CompactProtocol (and there are
  others). Protobuf has one wire format. This is a real operational choice: compact on the hot path,
  binary when you want bytes you can read in a dump.
- **Declared container types.** Thrift's schema language has first-class `list`, `set` and `map`
  types, and the container's element type is written into the header. Protobuf models these with
  `repeated` fields and `map` as sugar over repeated key-value pairs, and has no distinct set type.
- **An RPC framework in the box.** Thrift shipped as a full RPC stack -- transport, protocol and
  service definitions together -- where Protobuf was for years just the encoding, with RPC
  (gRPC) arriving separately later.

```quiz
id: th-two-protocols
question: "What does it mean that Thrift offers both BinaryProtocol and CompactProtocol?"
options:
  - text: "One schema can be serialized with either wire format; Binary is simple and fixed-width, Compact applies varints, zig-zag and delta-encoded ids to shrink it"
    correct: true
  - text: "They are two different schema languages that happen to share a name"
    correct: false
  - text: "BinaryProtocol is for disk and CompactProtocol is for network, and they are not interchangeable for the same data"
    correct: false
  - text: "CompactProtocol drops field ids, so it cannot evolve a schema the way Binary can"
    correct: false
explain: "The schema is the same; only the encoding differs. BinaryProtocol spends a type byte, a two-byte id and fixed-width values per field, which is easy to implement and read. CompactProtocol keeps the same ids and types but encodes integers as varints, signs them with zig-zag, and stores each field id as a small delta in half a byte. Both carry the field ids, so both evolve a schema the same way; Compact just uses far fewer bytes to say the same thing."
```

```quiz
id: th-compact-header
question: "In Thrift CompactProtocol, what is packed into the single header byte that precedes most field values?"
options:
  - text: "The field id as a 4-bit delta from the previous field's id in the high nibble, and a 4-bit compact type code in the low nibble"
    correct: true
  - text: "The absolute field id as a full byte"
    correct: false
  - text: "A varint length of the value that follows"
    correct: false
  - text: "The field's name hashed to one byte"
    correct: false
explain: "Fields are written in ascending id order, so the gap to the previous id is usually tiny and fits in four bits; the other four bits hold the type. That is how a per-field header that cost three bytes in BinaryProtocol (a type byte plus a two-byte id) collapses to one. When a delta would exceed 15, Thrift falls back to a type byte followed by a zig-zag varint id, so arbitrary ids still work."
```

```quiz
id: th-converge
question: "Encoded the same record, Thrift CompactProtocol is 25 bytes and Protobuf is 24. Thrift BinaryProtocol is 46. What does this show?"
options:
  - text: "The compact binary encoding of a tagged record is essentially a solved problem: once you apply varints, zig-zag and small field-id headers, two independently designed formats land within a byte"
    correct: true
  - text: "Protobuf is fundamentally more efficient and Thrift should not be used"
    correct: false
  - text: "The 21-byte gap is measurement error; all three are really the same size"
    correct: false
  - text: "CompactProtocol is larger because it carries more schema information than Protobuf"
    correct: false
explain: "BinaryProtocol's 46 bytes come from fixed-width field ids and values; squeezing those out with the same techniques Protobuf uses gets you to 25. The last byte of difference from Protobuf's 24 is structural -- Thrift wraps the repeated field in a list header and ends the struct with a STOP byte, while Protobuf writes the repeated tag twice and stops at the buffer end. Two teams aiming at the same target hit the same spot, which is the real point."
```

```quiz
id: th-differences
question: "Setting byte sizes aside, what is a genuine design difference between Thrift and Protobuf rather than a difference in the wire bytes?"
options:
  - text: "Thrift's schema has first-class list, set and map container types and shipped with a full RPC framework; Protobuf models containers with repeated fields and added RPC (gRPC) separately"
    correct: true
  - text: "Thrift puts field names on the wire and Protobuf does not"
    correct: false
  - text: "Thrift cannot skip unknown fields, so it cannot evolve schemas"
    correct: false
  - text: "Protobuf uses field ids but Thrift uses field names as the identity"
    correct: false
explain: "Both throw away the field name and key on a numeric id, and both skip unknown fields by reading the type from the header -- so their evolution rules are the same. The real differences are in the surrounding design: Thrift's IDL has distinct container types and the element type is written into the list header, and Thrift was a complete RPC stack from the start, whereas Protobuf was the encoding alone for years before gRPC."
```

## Practice

```task
id: xth-measure-three
title: "Encode three ways and measure"
goal: |
  Work in `/home/learner/lab/encode/thrift/lab`. The setup makes the directory and nothing else.

  Encode the record `Person { 1: name="Alan", 2: id=1337, 4: interests=["crypto","maths"] }` in Thrift
  BinaryProtocol and in Thrift CompactProtocol, using the layouts from the lesson, and write three
  files:

  1. `sizes.txt`: one line, `binary compact` -- the byte length of the BinaryProtocol encoding and the
     byte length of the CompactProtocol encoding, space separated.
  2. `deltas.txt`: one line, the three field-id deltas CompactProtocol writes into its field headers,
     in order, space separated. (Fields go out in ascending id order; each delta is this id minus the
     previous id, starting from 0.)
  3. `smaller.txt`: one line, the single word `compact` if the CompactProtocol encoding is smaller than
     the BinaryProtocol one, else `binary`. Let the program decide by comparing the two lengths.

  Let the program compute the sizes; do not type them in.
folder: /home/learner/lab/encode/thrift/lab
setup: |
  mkdir -p /home/learner/lab/encode/thrift/lab
  rm -f /home/learner/lab/encode/thrift/lab/*.txt
hints:
  - "BinaryProtocol per field: a type byte, a two-byte big-endian id, then the value; a string value is a four-byte length then the bytes, an i32 is four bytes, a list is an element-type byte and a four-byte count; a STOP byte (0) ends the struct."
  - "CompactProtocol field header is one byte: (id_delta << 4) | compact_type, where the deltas here are 1, 1 and 2; integers are varints after zig-zag, string lengths are plain varints, and the short list header is (count << 4) | element_type."
  - "zig-zag of n is (n << 1) ^ (n >> 63); for 1337 that is 2674, a two-byte varint."
checks:
  - name: "Binary is 46 bytes and compact is 25"
    run: cd /home/learner/lab/encode/thrift/lab && test -s sizes.txt && cat sizes.txt
    expect: "46 25"
  - name: "The compact field-id deltas are 1, 1, 2"
    run: cd /home/learner/lab/encode/thrift/lab && test -s deltas.txt && cat deltas.txt
    expect: "1 1 2"
  - name: "Compact is the smaller of the two"
    run: cd /home/learner/lab/encode/thrift/lab && test -s smaller.txt && cat smaller.txt
    expect: "compact"
solution: |
  cd /home/learner/lab/encode/thrift/lab
  python3 - <<'PY'
  import struct
  T_I32, T_STRING, T_LIST, T_STOP = 8, 11, 15, 0
  CT_I32, CT_STRING, CT_LIST = 5, 8, 9

  def b_string(s):
      b = s.encode(); return struct.pack(">i", len(b)) + b
  def binary(name, id_, interests):
      out = bytearray()
      out += struct.pack(">bh", T_STRING, 1) + b_string(name)
      out += struct.pack(">bh", T_I32, 2) + struct.pack(">i", id_)
      out += struct.pack(">bh", T_LIST, 4)
      out += struct.pack(">b", T_STRING) + struct.pack(">i", len(interests))
      for x in interests: out += b_string(x)
      out += struct.pack(">b", T_STOP)
      return bytes(out)

  def varint(n):
      out = bytearray()
      while True:
          b = n & 0x7F; n >>= 7
          out.append(b | 0x80 if n else b)
          if not n: return bytes(out)
  def zigzag(n): return (n << 1) ^ (n >> 63)
  def c_string(s): b = s.encode(); return varint(len(b)) + b
  def compact(name, id_, interests):
      out = bytearray(); prev = 0; deltas = []
      d = 1 - prev; deltas.append(d); out.append((d << 4) | CT_STRING); prev = 1
      out += c_string(name)
      d = 2 - prev; deltas.append(d); out.append((d << 4) | CT_I32); prev = 2
      out += varint(zigzag(id_))
      d = 4 - prev; deltas.append(d); out.append((d << 4) | CT_LIST); prev = 4
      out.append((len(interests) << 4) | CT_STRING)
      for x in interests: out += c_string(x)
      out.append(0x00)
      return bytes(out), deltas

  bmsg = binary("Alan", 1337, ["crypto", "maths"])
  cmsg, deltas = compact("Alan", 1337, ["crypto", "maths"])
  open("sizes.txt", "w").write("%d %d\n" % (len(bmsg), len(cmsg)))
  open("deltas.txt", "w").write(" ".join(str(d) for d in deltas) + "\n")
  open("smaller.txt", "w").write(("compact" if len(cmsg) < len(bmsg) else "binary") + "\n")
  PY
```

```command
id: th-compact-header-expr
question: "Write the Python expression for a Thrift CompactProtocol field header byte whose field-id delta is 2 and whose compact type code is 8 (string)."
accept:
  - "(2 << 4) | 8"
  - "2 << 4 | 8"
  - "(2<<4)|8"
  - "2<<4|8"
  - "40"
  - "0x28"
placeholder: "(id_delta << 4) | compact_type"
explain: "The high nibble is the field-id delta and the low nibble is the compact type, so the header is (2 << 4) | 8 = 32 | 8 = 40, which is 0x28. Packing the delta into four bits is what lets Thrift spend one byte where BinaryProtocol spent three, and it is why fields must be emitted in ascending id order so the deltas stay small."
```

## What to carry away

Thrift shares Protobuf's foundation: a schema whose field names stay home and whose integer ids are
the only identity on the wire, with the same evolution rules -- stable ids, no reuse, optional new
fields, free renames. What is distinctly Thrift is the choice of wire format. BinaryProtocol is fat
and readable, fixed-width ids and values, easy to implement and easy to dump. CompactProtocol applies
varints, zig-zag and delta-encoded field ids and lands within a byte of Protobuf, which is the
lesson's real point: the compact encoding of a tagged record is a solved problem two teams solved the
same way. Beyond the bytes, Thrift brings declared container types and a built-in RPC stack. Choose
Thrift or Protobuf on those surrounding differences and on your ecosystem, not on a byte of payload.
Avro, next, throws out the field tag entirely and pays for it with a schema that must travel with the
data.

```mistakes
- mistake: "Reaching for BinaryProtocol on a hot path because it is the default example"
  fix: "BinaryProtocol spends two bytes on every field id and four on every integer regardless of value, so it is roughly twice the size of CompactProtocol on small records. Use Compact where bytes or bandwidth matter, and keep Binary for the cases where reading a raw dump by eye is worth the size."
- mistake: "Assuming fields can be emitted in any order in CompactProtocol"
  fix: "The one-byte field header stores the id as a delta from the previous field, which only stays small if fields go out in ascending id order. Out-of-order fields force the fallback form (a type byte plus a full zig-zag varint id), losing the compactness the format exists for."
- mistake: "Treating Thrift and Protobuf as having different evolution rules"
  fix: "They do not. Both key on a numeric id, both drop the name, both skip unknown fields by reading the type from the header. Keep ids stable, never reuse a retired id, add optional fields, rename freely -- the rules are identical, so port your discipline straight across."
- mistake: "Choosing between Thrift and Protobuf on payload size"
  fix: "On the same record the compact encodings are within a byte, so size is not the deciding factor. Decide on the surrounding design -- Thrift's declared list/set/map types and bundled RPC stack versus Protobuf's single wire format and the gRPC ecosystem -- and on which toolchain your services already speak."
```
