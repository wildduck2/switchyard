---
id: protobuf
title: "Protocol Buffers"
summary: "Protobuf is a schema-driven binary format where every field carries a small integer tag, and the tag -- never the field name -- is what goes on the wire. That one decision is the whole compatibility story: you can rename a field freely, a reader skips a tag it does not recognise, and the rule never to reuse a retired tag number is the only rule you must obey. This lesson encodes a message by writing its wire format one byte at a time, so you can see the key byte that packs the tag and the wire type together, read the varint that holds a number, and watch an old reader skip a field a newer writer added."
minutes: 32
objectives:
  - "Explain Protobuf's model: a schema with named fields, each carrying an integer tag that is all that travels on the wire"
  - Read the wire format byte by byte -- the key byte that packs tag and wire type, and the varint that holds an integer
  - Show that the field name never appears in the bytes, so renaming a field is free and the tag is the identity
  - Demonstrate forward compatibility by having an old reader skip an unknown field using its wire type
  - State the evolution rules that fall out of tags -- keep tags stable, never reuse a retired number, add new fields as optional
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Encoding and Evolution (Chapter 5)"
    url: https://dataintensive.net/
  - title: "Protocol Buffers -- Encoding"
    url: https://protobuf.dev/programming-guides/encoding/
resources:
  - title: "Protocol Buffers -- Language Guide (proto3)"
    url: https://protobuf.dev/programming-guides/proto3/
    kind: reference
  - title: "Base 128 Varints"
    url: https://protobuf.dev/programming-guides/encoding/#varints
    kind: spec
---

The textual formats repeat the field name on every record and ship it as text. Protobuf throws the
name away. You write a schema -- a `.proto` file -- that gives every field a name for humans and an
integer **tag** for the machine, and when a message is encoded only the tag goes on the wire. The
name lives in the schema, which both sides compiled ahead of time; it is never in the bytes. That is
why Protobuf is small, and it is also why its compatibility rules are the shape they are: everything
that matters about a field's identity is the number you assigned it.

Here is the schema we will encode. The names on the left are for you; the numbers on the right are
what the bytes will actually carry.

```text
message Person {
  string name      = 1;   // tag 1
  int32  id        = 2;   // tag 2
  repeated string interests = 4;   // tag 4
}
```

We are going to encode a `Person` by hand, writing the wire format ourselves, because the only way
to truly believe that the name is gone and the tag is king is to read every byte that comes out. The
rules of the wire format are small enough to hold in your head, and this lesson is mostly about
holding them there.

```mermaid
flowchart TB
  S["Person { name: Alan, id: 1337, interests: [crypto, maths] }"]
  S --> E["encoder: for each field write a KEY byte then the VALUE"]
  E --> K["KEY = (tag << 3) | wire_type<br/>tag 2, wire type 0 -> 0x10"]
  E --> V["VALUE = varint, or length then bytes"]
  K --> W["on the wire: tags and values only, no field names"]
  V --> W
```

## The key byte packs two things

Every field on the wire starts with one byte -- usually one byte -- called the **key**, and it packs
two facts together. The top bits are the field's tag; the bottom three bits are the **wire type**,
which tells a reader how to find the end of the value without knowing the schema. The formula is
`key = (tag << 3) | wire_type`. There are only a few wire types that matter: `0` for a varint (an
integer), `2` for length-delimited (a string, bytes, or a nested message), and two fixed-width ones,
`1` and `5`, for 64-bit and 32-bit values.

So field 2, which is an `int32` and therefore a varint (wire type 0), has key `(2 << 3) | 0 = 16`,
which is `0x10`. Field 1, a string (wire type 2), has key `(1 << 3) | 2 = 10`, which is `0x0A`. The
wire type is the clever part: a reader that has never heard of tag 2 still knows, from the three low
bits, that what follows is a varint and exactly how to step over it. That single fact is forward
compatibility, and we will use it at the end.

## A varint holds a number in as few bytes as it can

Numbers are encoded as **varints** -- base-128, little-endian, with the top bit of each byte used as
a "more bytes follow" flag. A small number is one byte; a number needs another byte only when it runs
out of room. The id 1337 is `0x539`, which splits into two 7-bit groups and encodes as the two bytes
`0xB9 0x0A`. A number under 128 would have been a single byte. This is why Protobuf is compact for
the small integers that dominate real data: most ids, counts and enums cost one byte, not the four or
eight a fixed-width field would.

Let us build the encoder and watch it work. It is about fifteen lines, and every line corresponds to
a rule above.

```console runnable
$ mkdir -p ~/lab/encode/protobuf && cd ~/lab/encode/protobuf
$ python3 - <<'PY'
def varint(n):                      # base-128, 7 bits per byte, top bit = continue
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        out.append(b | 0x80 if n else b)
        if not n:
            return bytes(out)

def key(tag, wire):                 # (tag << 3) | wire_type
    return varint((tag << 3) | wire)

def field_varint(tag, n):           # wire type 0
    return key(tag, 0) + varint(n)

def field_bytes(tag, s):            # wire type 2: length then raw bytes
    b = s.encode()
    return key(tag, 2) + varint(len(b)) + b

msg  = field_bytes(1, "Alan")                 # name
msg += field_varint(2, 1337)                  # id
for x in ("crypto", "maths"):                 # repeated: one field each, same tag 4
    msg += field_bytes(4, x)

print("bytes:", len(msg))
print("hex  :", msg.hex())
PY
bytes: 24
hex  : 0a04416c616e10b90a220663727970746f22056d61746873
```

Read the hex. It opens with `0a` (the key for tag 1, wire type 2), then `04` (length 4), then
`41 6c 61 6e` -- the ASCII for `Alan`. The only text in the whole message is the *value*; the word
`name` appears nowhere, because the reader already knows that tag 1 is called name. Then `10` (tag 2,
varint) and `b9 0a` (1337). Then tag 4 twice, once for each interest. The repeated field is just the
same tag written more than once; there is no array wrapper and no count.

## Parsing back, and why the name was never missed

A parser walks the bytes the same way: read a key, split it into tag and wire type, use the wire type
to read the value, repeat. Because the wire type tells it how long each value is, it can parse a
message made of tags it has never seen -- it just will not know what to call them.

```console runnable
$ cd ~/lab/encode/protobuf
$ python3 - <<'PY'
def read_varint(buf, i):
    n = shift = 0
    while True:
        b = buf[i]; i += 1
        n |= (b & 0x7F) << shift
        if not (b & 0x80):
            return n, i
        shift += 7

def parse(buf):
    i = 0
    fields = []
    while i < len(buf):
        keyval, i = read_varint(buf, i)
        tag, wire = keyval >> 3, keyval & 0x7
        if wire == 0:
            val, i = read_varint(buf, i)
        elif wire == 2:
            ln, i = read_varint(buf, i); val = buf[i:i+ln]; i += ln
        fields.append((tag, wire, val))
    return fields

# rebuild the same message, then read it with no field names in hand
def varint(n):
    out = bytearray()
    while True:
        b = n & 0x7F; n >>= 7
        out.append(b | 0x80 if n else b)
        if not n: return bytes(out)
def key(t, w): return varint((t << 3) | w)
def fb(t, s): b = s.encode(); return key(t, 2) + varint(len(b)) + b
def fv(t, n): return key(t, 0) + varint(n)
msg = fb(1, "Alan") + fv(2, 1337) + fb(4, "crypto") + fb(4, "maths")

for tag, wire, val in parse(msg):
    print(tag, wire, val)
PY
1 2 b'Alan'
2 0 1337
4 2 b'crypto'
4 2 b'maths'
```

The parser recovers tag 1 as the bytes of `Alan`, tag 2 as the number 1337, and tag 4 twice. It
never needed a field name to do any of it. This is the fact to carry: **renaming a field is a
no-op on the wire.** Change `name` to `full_name` in the `.proto`, keep the tag at 1, recompile both
sides at your leisure, and nothing about the bytes changes. The name is documentation for your code;
the tag is the contract.

## An old reader skips a field it has never heard of

Now the payoff. Suppose a newer writer adds a field -- tag 5, a string `nickname` -- and sends a
message to a reader built before that field existed. The old reader knows tags 1, 2 and 4 and has
never heard of 5. Because the key byte carries the wire type, the old reader can read tag 5's key,
see "length-delimited", read the length, and step over exactly that many bytes -- skipping a field it
does not understand without losing its place for the fields it does.

```console runnable
$ cd ~/lab/encode/protobuf
$ python3 - <<'PY'
def varint(n):
    out = bytearray()
    while True:
        b = n & 0x7F; n >>= 7
        out.append(b | 0x80 if n else b)
        if not n: return bytes(out)
def key(t, w): return varint((t << 3) | w)
def fb(t, s): b = s.encode(); return key(t, 2) + varint(len(b)) + b
def fv(t, n): return key(t, 0) + varint(n)

# NEW writer: adds tag 5 (nickname) the old reader has never heard of
new_msg = fb(1, "Alan") + fv(2, 1337) + fb(4, "crypto") + fb(5, "Turing")

def read_varint(buf, i):
    n = shift = 0
    while True:
        b = buf[i]; i += 1
        n |= (b & 0x7F) << shift
        if not (b & 0x80): return n, i
        shift += 7

KNOWN = {1, 2, 4}                      # the old reader's schema
name = id_ = None; skipped = 0; i = 0
while i < len(new_msg):
    k, i = read_varint(new_msg, i)
    tag, wire = k >> 3, k & 0x7
    if wire == 0:
        val, i = read_varint(new_msg, i)
    else:
        ln, i = read_varint(new_msg, i); val = new_msg[i:i+ln]; i += ln
    if tag not in KNOWN:
        skipped += 1                   # unknown: step over it, keep going
        continue
    if tag == 1: name = val.decode()
    if tag == 2: id_ = val
print(name, id_, "skipped=%d" % skipped)
PY
Alan 1337 skipped=1
```

The old reader comes out with `Alan 1337 skipped=1`. It read the message a newer system produced,
kept every field it understood, and quietly dropped the one it did not. That is forward
compatibility in one experiment, and it is a free consequence of the wire type living in the key
byte.

The rules a team actually follows all come straight out of this:

- **Never change a tag number** on a field that is in use. The number is the identity; change it and
  every old message becomes misread, because the reader keys on the number.
- **Never reuse a retired tag number** for a different field. A message written by an old client
  still carries the old meaning under that number, and a new reader would parse it as the new field.
  Protobuf has a `reserved` keyword precisely so you can fence off a number forever.
- **New fields are optional.** proto3 made every field optional on the wire for exactly this reason:
  an old message simply will not contain the new tag, and the reader must have a default. A `required`
  field (which proto2 had and proto3 removed) cannot be added compatibly, because old messages lack
  it -- which is why `required` is considered a design mistake.
- **Renaming is free.** The name is not on the wire, so rename for clarity whenever you like.

```quiz
id: pb-key-byte
question: "In the Protobuf wire format, what is in the key byte that precedes each field's value?"
options:
  - text: "The field's tag number and a 3-bit wire type, packed as (tag << 3) | wire_type, so a reader can find the value's end without the schema"
    correct: true
  - text: "The field's name as a short string, so the reader can match it by name"
    correct: false
  - text: "A checksum of the value, for integrity"
    correct: false
  - text: "The total length of the message so far"
    correct: false
explain: "The key packs the tag in the high bits and a wire type (0 varint, 2 length-delimited, 1 and 5 fixed-width) in the low three bits. The tag is the field's identity; the wire type tells a reader how many bytes the value occupies, which is what lets it skip a tag it has never seen. The field name is never on the wire -- it lives only in the compiled .proto on both sides."
```

```quiz
id: pb-rename
question: "You rename a Protobuf field from `name` to `full_name` in the .proto but keep its tag at 1. What happens to messages on the wire?"
options:
  - text: "Nothing changes; the name is not encoded, only the tag is, so old and new code interoperate once both are recompiled"
    correct: true
  - text: "Old messages become unreadable because the field name changed"
    correct: false
  - text: "The field is dropped until every client upgrades"
    correct: false
  - text: "The tag is automatically reassigned to avoid a collision"
    correct: false
explain: "Only the tag number travels on the wire; the name is documentation that both sides compiled into their own code. Keep the tag stable and a rename is invisible to the bytes. This is the flip side of the real rule: the tag number is the contract, so you must never change or reuse it, while the name you may change freely."
```

```quiz
id: pb-skip
question: "An old reader that knows tags 1, 2 and 4 receives a message from a newer writer that also includes tag 5. How does it cope?"
options:
  - text: "It reads tag 5's key, learns the wire type, uses it to step over the value's exact length, and continues with the fields it knows"
    correct: true
  - text: "It raises an error, because an unknown tag means a corrupt message"
    correct: false
  - text: "It stops parsing at tag 5 and returns only the fields before it"
    correct: false
  - text: "It guesses the field is a string and tries to decode the rest as text"
    correct: false
explain: "Because the wire type is encoded in the key byte, the length or format of every value is self-describing even when the tag is unknown. The reader skips the unknown field by exactly its size and keeps its place for the known ones. That is forward compatibility, and it is why adding a new optional field never breaks an old reader."
```

```quiz
id: pb-reuse
question: "Why must you never reuse a retired tag number for a different field in a Protobuf schema?"
options:
  - text: "A message written by old code still carries the old field's meaning under that number, so a new reader would misinterpret those bytes as the new field"
    correct: true
  - text: "The compiler forbids it, so it is impossible to do by accident"
    correct: false
  - text: "Reusing a number makes every message larger"
    correct: false
  - text: "It is allowed; tag numbers can be freely recycled once a field is deleted"
    correct: false
explain: "The tag is the field's identity on the wire, and old messages do not disappear -- a record written years ago and a client that has not upgraded both still emit the old field under its old number. Give that number to a new field and the new reader parses old data as the new field, silently. Protobuf's `reserved` keyword exists to fence off deleted numbers so no future field can claim them."
```

## Practice

```task
id: xpb-wire-format
title: "Encode and skip, tag by tag"
goal: |
  Work in `/home/learner/lab/encode/protobuf/lab`. The setup makes the directory and nothing else.

  Write a `python3` program that encodes the `Person` message
  `{ name: "Alan" (tag 1), id: 1337 (tag 2), interests: ["crypto", "maths"] (tag 4) }`
  using the wire format from the lesson -- a key byte of `(tag << 3) | wire_type` per field, varints
  for integers and lengths -- and then writes four files:

  1. `bytes.txt`: one line, the number of bytes the encoded message occupies.
  2. `tags.txt`: one line, the field tag numbers in the order they appear on the wire, space
     separated. The repeated field appears twice.
  3. `roundtrip.txt`: one line, `name id interests`, where name is the decoded name, id the decoded
     id, and interests the two interests joined by a comma -- all read back from the bytes you
     encoded, using no field names.
  4. `skip.txt`: one line, `name id skipped=N`. Build a second message that also carries a field with
     tag 5 (a string), parse it with a reader that knows only tags 1, 2 and 4, and report the name,
     the id, and how many unknown fields it skipped.

  Let the program compute every number; do not type the byte count or the tags in by hand.
folder: /home/learner/lab/encode/protobuf/lab
setup: |
  mkdir -p /home/learner/lab/encode/protobuf/lab
  rm -f /home/learner/lab/encode/protobuf/lab/*.txt
hints:
  - "A varint writes 7 bits per byte, setting the top bit of every byte except the last; the key is varint((tag << 3) | wire_type)."
  - "Wire type 0 is a varint value, wire type 2 is a length (a varint) followed by that many raw bytes."
  - "To skip an unknown field, still read its key to get the wire type, then read the value the same way you would for a known one -- just discard it and count it."
checks:
  - name: "The message is 24 bytes"
    run: cd /home/learner/lab/encode/protobuf/lab && test -s bytes.txt && cat bytes.txt
    expect: "24"
  - name: "The tags appear in order, with tag 4 twice"
    run: cd /home/learner/lab/encode/protobuf/lab && test -s tags.txt && cat tags.txt
    expect: "1 2 4 4"
  - name: "The message round-trips with no field names"
    run: cd /home/learner/lab/encode/protobuf/lab && test -s roundtrip.txt && cat roundtrip.txt
    expect: "Alan 1337 crypto,maths"
  - name: "An old reader skips the one unknown field"
    run: cd /home/learner/lab/encode/protobuf/lab && test -s skip.txt && cat skip.txt
    expect: "Alan 1337 skipped=1"
solution: |
  cd /home/learner/lab/encode/protobuf/lab
  python3 - <<'PY'
  def varint(n):
      out = bytearray()
      while True:
          b = n & 0x7F; n >>= 7
          out.append(b | 0x80 if n else b)
          if not n: return bytes(out)
  def key(t, w): return varint((t << 3) | w)
  def fb(t, s): b = s.encode(); return key(t, 2) + varint(len(b)) + b
  def fv(t, n): return key(t, 0) + varint(n)

  msg = fb(1, "Alan") + fv(2, 1337) + fb(4, "crypto") + fb(4, "maths")
  open("bytes.txt", "w").write("%d\n" % len(msg))

  def read_varint(buf, i):
      n = shift = 0
      while True:
          b = buf[i]; i += 1
          n |= (b & 0x7F) << shift
          if not (b & 0x80): return n, i
          shift += 7
  def parse(buf):
      i = 0; out = []
      while i < len(buf):
          k, i = read_varint(buf, i)
          tag, wire = k >> 3, k & 0x7
          if wire == 0:
              v, i = read_varint(buf, i)
          else:
              ln, i = read_varint(buf, i); v = buf[i:i+ln]; i += ln
          out.append((tag, wire, v))
      return out

  fields = parse(msg)
  open("tags.txt", "w").write(" ".join(str(t) for t, _, _ in fields) + "\n")
  name = [f[2].decode() for f in fields if f[0] == 1][0]
  id_  = [f[2] for f in fields if f[0] == 2][0]
  ints = ",".join(f[2].decode() for f in fields if f[0] == 4)
  open("roundtrip.txt", "w").write("%s %d %s\n" % (name, id_, ints))

  new_msg = fb(1, "Alan") + fv(2, 1337) + fb(4, "crypto") + fb(5, "Turing")
  KNOWN = {1, 2, 4}; nm = None; idv = None; skipped = 0
  for tag, wire, v in parse(new_msg):
      if tag not in KNOWN: skipped += 1; continue
      if tag == 1: nm = v.decode()
      if tag == 2: idv = v
  open("skip.txt", "w").write("%s %d skipped=%d\n" % (nm, idv, skipped))
  PY
```

```command
id: pb-key-expr
question: "Write the Python expression for the Protobuf key byte of field number 3 with wire type 2 (length-delimited)."
accept:
  - "(3 << 3) | 2"
  - "3 << 3 | 2"
  - "(3<<3)|2"
  - "3<<3|2"
  - "26"
placeholder: "(tag << 3) | wire_type"
explain: "The key packs the tag in the high bits and the 3-bit wire type in the low bits: (3 << 3) | 2 = 24 | 2 = 26, which is 0x1A. A reader splits it back with keyval >> 3 for the tag and keyval & 7 for the wire type, and the wire type is what lets it skip the value even when tag 3 is unknown to it."
```

## What to carry away

Protobuf is a schema plus a wire format where the schema's field *names* stay home and only the
*tags* travel. Everything follows from that. Messages are small because names do not repeat and
integers are varints. Compatibility is a matter of tag discipline: keep a tag stable and the field
keeps its meaning, rename the field freely because the name is not on the wire, add fields as
optional so old messages can lack them, and never reuse a retired number because old data still
speaks it. The one tool that makes it all work is the key byte, which carries the wire type so a
reader can step over a field it was never told about. Thrift, next, reaches for the same idea with
numeric field ids and arrives at nearly the same bytes by a different route.

```mistakes
- mistake: "Changing a field's tag number to tidy up a schema"
  fix: "The tag is the field's identity on the wire; the name is not. Renumber a field and every message already written under the old number is misread. Rename freely, but treat the number as permanent once it has shipped."
- mistake: "Reusing a deleted field's tag number for a new field"
  fix: "Old clients and old stored records still carry the old field under that number, so a new reader parses them as the new field. Mark deleted numbers `reserved` so no future field can claim them."
- mistake: "Adding a new field as required (proto2) and expecting old messages to be readable"
  fix: "A required field has no value in a message written before it existed, so old data fails validation. New fields must be optional with a default, which is why proto3 made every field optional on the wire. Plan the removal of required fields before you ever need the compatibility."
- mistake: "Assuming an unknown field crashes or truncates an old reader"
  fix: "The wire type in the key byte tells the reader exactly how long an unknown value is, so it skips the field by its size and keeps parsing the rest. Adding an optional field is safe for every existing reader; you can rely on this rather than coordinating a lockstep upgrade."
```
