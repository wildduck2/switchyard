---
id: json-and-friends
title: "JSON, XML and CSV"
summary: "The textual formats are the lingua franca of the internet because a human can read them and every language can parse them, and that is a real and underrated strength. But each one has sharp edges that cut in production: JSON cannot be trusted with a 64-bit integer, none of them has a type for raw bytes, and CSV has no schema and only folklore for quoting. This lesson handles real payloads and reproduces the edges exactly -- the tweet ID that loses its last digits through a double, the binary blob that inflates by a third under Base64, and the one comma that makes a naive CSV parser miscount the columns -- so you know where the textual formats are safe and where they quietly lie."
minutes: 32
objectives:
  - Say why textual formats won as the default for data between services, and when that default is right
  - "Reproduce JSON's number problem: a large integer losing precision when parsed as a double"
  - Show that JSON and XML carry binary only via Base64, and measure the size it costs
  - Show how a single comma breaks a naive CSV parser and why the format needs a real parser
  - Weigh the textual formats against each other and know which edge each one has
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Encoding and Evolution (Chapter 5)"
    url: https://dataintensive.net/
resources:
  - title: "RFC 8259 -- The JavaScript Object Notation (JSON) Data Interchange Format"
    url: https://www.rfc-editor.org/rfc/rfc8259
    kind: spec
  - title: "RFC 4180 -- Common Format and MIME Type for CSV Files"
    url: https://www.rfc-editor.org/rfc/rfc4180
    kind: spec
---

JSON, XML and CSV are text. You can open any of them in an editor and read the data with your eyes, and
every programming language ever written has a parser for at least two of them. That is why they won.
When a format is human-readable, a debugging session is `curl` and a scroll rather than a hex dump and a
decoder ring; when it is language-independent, the team writing the mobile client in Swift and the team
writing the backend in Go can agree on an interface without agreeing on a runtime. Those two properties
-- readable and universal -- are worth a great deal, and for the public API of a service that other
people's code will call, a textual format is usually the right default and you should not feel clever
for avoiding it.

But "you can read it" is not the same as "it means what you think," and each of the three has a specific
place where the human reading and the machine parsing quietly disagree. These are not obscure corner
cases; each one has taken down real systems. We will hit all three with real payloads.

```mermaid
flowchart TB
  R["One record, three textual encodings"]
  R --> J["JSON<br/>numbers are ambiguous"]
  R --> X["XML<br/>verbose, schemas heavy"]
  R --> C["CSV<br/>no schema, quoting is folklore"]
  J --> JE["64-bit int through a double<br/>loses its low digits"]
  X --> XE["no byte type -> Base64"]
  C --> CE["a comma in a field<br/>breaks a naive split"]
```

## JSON cannot be trusted with a big integer

JSON has one number type and the specification deliberately does not say how precise it is or whether it
is an integer or a float. That looks harmless until you remember how JavaScript -- the J in JSON --
parses numbers: every JSON number becomes an IEEE 754 double, which has 53 bits of integer precision.
Any integer above 2^53 (about 9 quadrillion) cannot be represented exactly as a double, so it is rounded
to the nearest value that can be, and the rounding is silent.

Python's own `int` is arbitrary precision, so to see the damage you ask its parser to behave the way a
double-based parser does -- turn every JSON integer into a float on the way in:

```console runnable
$ mkdir -p ~/lab/serialize/text && cd ~/lab/serialize/text
$ python3 - <<'PY'
import json
doc = '{"tweet_id": 10000000000000001}'
exact  = json.loads(doc)["tweet_id"]                       # Python keeps it
as_dbl = int(json.loads(doc, parse_int=float)["tweet_id"]) # a double-based parser (e.g. JavaScript)
print("sent    :", exact)
print("received:", as_dbl)
print("equal?  :", exact == as_dbl)
PY
sent    : 10000000000000001
received: 10000000000000000
equal?  : False
```

The value sent ends in `...001`; the value a double-based parser hands back ends in `...000`. One of
the digits simply vanished, with no error and no warning. This is not hypothetical: Twitter's tweet IDs
crossed 2^53, JavaScript clients started mangling them, and the fix was to put the ID in the JSON twice
-- once as a number for old clients and once as a *string* (`"id_str"`) that any language parses without
touching a double. The lesson is a rule you carry forever: **any 64-bit identifier in JSON travels as a
string.** Account IDs, order IDs, snowflake IDs, anything you will compare for equality -- quote it, or
watch two different records collapse onto the same ID.

## None of them has a type for bytes

Text formats hold text. There is no way to put a raw byte -- a thumbnail, a compressed blob, a
cryptographic signature -- directly into JSON or XML, because an arbitrary byte is not valid text. The
universal workaround is Base64: re-express the bytes using 64 safe ASCII characters. It works
everywhere and it costs you, because four Base64 characters encode three bytes, so the encoded form is
about one third larger than the raw bytes, before you even count the quoting:

```console runnable
$ cd ~/lab/serialize/text
$ python3 - <<'PY'
import base64
raw = bytes(range(9))                  # 9 raw bytes
enc = base64.b64encode(raw)            # the only way to put them in JSON
print("raw bytes   :", len(raw))
print("base64 chars:", len(enc), "->", enc.decode())
print("inflation   : %.0f%%" % (100 * (len(enc) - len(raw)) / len(raw)))
PY
raw bytes   : 9
base64 chars: 12 -> AAECAwQFBgcI
inflation   : 33%
```

Nine bytes become twelve characters, a 33% tax, and a megabyte image becomes about 1.33 MB on the wire
plus the cost of the receiver decoding it back. For a field or two this is fine and completely standard;
for a payload that is mostly binary -- a batch of images, a column of embeddings -- it is a signal that
a textual format is the wrong container and a binary one (the next lesson) belongs there instead. Note
too that Base64 is a *convention*, not a type: nothing in the JSON says "this string is bytes," so the
reader has to know out of band that `thumbnail` must be Base64-decoded. The format gives you no help.

## CSV has no schema and barely any rules

CSV looks like the simplest format in the world -- values separated by commas, rows separated by
newlines -- and that simplicity is exactly the trap. There is no schema, so nothing records what the
columns are or what type each holds; the reader hardcodes that knowledge. Worse, the separator can
appear *inside* a value, and the only defence is quoting, whose rules are vague folklore that each tool
implements slightly differently. Here is one honest row where a name contains a comma:

```console runnable
$ cd ~/lab/serialize/text
$ python3 - <<'PY'
import csv, io
row = '1,"Smith, John",tokyo'    # three fields: id, name, city
naive = row.split(",")           # the "obvious" parser
proper = next(csv.reader(io.StringIO(row)))
print("naive  :", len(naive), naive)
print("proper :", len(proper), proper)
PY
naive  : 4 ['1', '"Smith', ' John"', 'tokyo']
proper : 3 ['1', 'Smith, John', 'tokyo']
```

The naive split finds four fields and tears `Smith, John` into two; a real CSV parser honours the
quotes and finds the three the writer meant. A newline inside a quoted field is the same story one level
worse -- it splits one record into two rows for any reader that thinks a row ends at the first newline.
The practical rule: never parse CSV with `split`, always use a library that implements the quoting
rules, and remember that CSV carries no types at all -- every field arrives as a string and the number
`007`, the date `2024-01-02` and the boolean `true` are yours to interpret and yours to get wrong.

## XML, briefly, and the honest scorecard

XML is the heavyweight: verbose (every value wrapped in an open and a close tag), but with the most
powerful schema and validation ecosystem of the three and a genuine distinction between an element and
an attribute. It has JSON's number ambiguity and the same lack of a byte type, plus real
weight on the wire. Outside configuration files and a few enterprise and document domains, JSON has
displaced it for service-to-service data, mostly because it is lighter and maps more directly onto the
objects and arrays programs already have.

So the scorecard for the textual family, which you weigh against the binary formats next:

- **Readable and universal.** All three. This is the whole reason to use them, and it is not a small
  reason -- debuggability and language-independence are worth real money.
- **Numbers.** JSON and XML are ambiguous and unsafe above 2^53; send big integers as strings. CSV has
  no types at all.
- **Binary.** None has a byte type; Base64 it and pay a third more, or switch formats.
- **Schema.** XML's is powerful and heavy; JSON Schema exists but is optional and often skipped; CSV has
  none, so the reader hardcodes the columns.
- **Size and speed.** All are fat and comparatively slow to parse, because the field names repeat on
  every record and the parser tokenizes text. That is precisely what the binary formats fix.

```quiz
id: jf-why-text
question: "What is the genuine, lasting advantage of textual formats like JSON that keeps them the default for service APIs?"
options:
  - text: "They are human-readable and language-independent, so they are easy to debug and let teams in different languages share an interface"
    correct: true
  - text: "They are the most compact encoding, so they minimise bandwidth"
    correct: false
  - text: "They guarantee type safety, including exact numbers and binary"
    correct: false
  - text: "They are the fastest to parse because text is simple"
    correct: false
explain: "Readability and language-independence are the point: a debugging session is curl and a scroll, and a Swift client and a Go backend can agree on JSON without agreeing on a runtime. They are not compact (field names repeat, everything is text), not type-safe (JSON numbers are ambiguous, there is no byte type), and not fast (tokenizing text is slower than reading a binary layout). Those weaknesses are what the binary formats trade readability to fix."
```

```quiz
id: jf-bigint
question: "A service returns an order ID of 10000000000000001 as a JSON number. A JavaScript client reads it. What happens, and what is the fix?"
options:
  - text: "The ID is parsed as a double and rounds to 10000000000000000, silently; send 64-bit IDs as JSON strings instead"
    correct: true
  - text: "The client throws a parse error on integers above 2^53"
    correct: false
  - text: "Nothing; JSON numbers are always exact integers"
    correct: false
  - text: "The ID is truncated to 32 bits"
    correct: false
explain: "JSON does not specify number precision, and JavaScript parses every JSON number into an IEEE 754 double with 53 bits of integer precision. An integer above 2^53 rounds to the nearest representable value with no error raised, so the last digits change and two different IDs can collapse onto one. Twitter hit this with tweet IDs and added a string id_str. The durable rule: any 64-bit identifier in JSON travels as a string."
```

```quiz
id: jf-binary
question: "You need to put a 900 KB thumbnail inside a JSON document. What is true?"
options:
  - text: "JSON has no byte type, so you Base64-encode it, which inflates it by about a third and relies on the reader knowing the field is Base64"
    correct: true
  - text: "JSON has a native binary type, so the bytes go in directly"
    correct: false
  - text: "You can embed the raw bytes as a string with no size change"
    correct: false
  - text: "Base64 compresses the image, so it gets smaller"
    correct: false
explain: "Text formats hold only text, so arbitrary bytes must be re-expressed in a safe ASCII alphabet, and Base64's four-chars-per-three-bytes ratio adds about 33%. Base64 is a convention, not a type: nothing in the JSON marks the string as bytes, so the reader must know out of band to decode it. A payload that is mostly binary is a sign to use a binary format instead of paying the tax."
```

```quiz
id: jf-csv-comma
question: "A CSV row is 1,\"Smith, John\",tokyo and you parse it with line.split(','). What goes wrong?"
options:
  - text: "The split finds four fields and tears the quoted name in two, because it ignores the quoting that protects the embedded comma"
    correct: true
  - text: "Nothing; split handles quoted commas correctly"
    correct: false
  - text: "It raises an error because the row is malformed"
    correct: false
  - text: "It returns three fields but drops the quotes silently, which is correct"
    correct: false
explain: "The separator can appear inside a value, and the only defence is quoting, which split knows nothing about -- so Smith, John becomes two fields and the row has four instead of three. A real CSV parser honours the quotes. Combined with CSV having no schema and no types (every field is a string), this is why you always use a library and never split, and why CSV is the most error-prone of the three for anything but the simplest tables."
```

## Practice

```task
id: xjf-sharp-edges
title: "Reproduce the three sharp edges"
goal: |
  Work in `/home/learner/lab/serialize/text/edges`. The setup makes the directory and nothing else.

  Write a Python program (a `python3` heredoc is fine) that reproduces each edge and writes three files:

  1. `bigint.txt`: parse the JSON document `{"id": 10000000000000001}` the way a double-based parser
     does (turn integers into floats), convert the result back to an int, and write that value on one
     line. It will be `10000000000000000` -- the original ended in 1, and the 1 is gone.
  2. `b64.txt`: take the 9 raw bytes `bytes(range(9))`, Base64-encode them, and write the single line
     `9 12` -- the raw length and the encoded length -- showing the inflation.
  3. `csv.txt`: parse the row `1,"Smith, John",tokyo` two ways and write the single line `4 3` -- the
     field count from a naive comma split, then the field count from a real CSV reader.

  Let the program compute every value; do not type the numbers in yourself.
folder: /home/learner/lab/serialize/text/edges
setup: |
  mkdir -p /home/learner/lab/serialize/text/edges
  rm -f /home/learner/lab/serialize/text/edges/*.txt
hints:
  - "json.loads(doc, parse_int=float) makes every integer a float, which is how a double-based parser loses precision; int(...) then shows the rounded value."
  - "base64.b64encode returns bytes; len() both the raw and the encoded form."
  - "For the CSV counts use row.split(',') for the naive one and next(csv.reader(io.StringIO(row))) for the correct one."
checks:
  - name: "The big integer lost its last digit through a double"
    run: cd /home/learner/lab/serialize/text/edges && test -s bigint.txt && cat bigint.txt
    expect: "10000000000000000"
  - name: "Base64 inflated 9 bytes to 12 characters"
    run: cd /home/learner/lab/serialize/text/edges && test -s b64.txt && cat b64.txt
    expect: "9 12"
  - name: "The naive split miscounts the fields, the real parser does not"
    run: cd /home/learner/lab/serialize/text/edges && test -s csv.txt && cat csv.txt
    expect: "4 3"
solution: |
  cd /home/learner/lab/serialize/text/edges
  python3 - <<'PY'
  import json, base64, csv, io
  v = int(json.loads('{"id": 10000000000000001}', parse_int=float)["id"])
  open("bigint.txt", "w").write(str(v) + "\n")
  raw = bytes(range(9)); enc = base64.b64encode(raw)
  open("b64.txt", "w").write("%d %d\n" % (len(raw), len(enc)))
  row = '1,"Smith, John",tokyo'
  naive = len(row.split(","))
  proper = len(next(csv.reader(io.StringIO(row))))
  open("csv.txt", "w").write("%d %d\n" % (naive, proper))
  PY
```

```command
id: jf-parse-int-float
question: "Using the json module, write the call that parses a string named data while turning every JSON integer into a Python float -- the behaviour that loses large-integer precision."
accept:
  - "json.loads(data, parse_int=float)"
  - "json.loads(data, parse_int = float)"
placeholder: "json.loads(data, ...)"
explain: "parse_int is the hook json.loads calls for every integer literal; handing it float reproduces exactly what a double-based parser like JavaScript's does to the bytes. It is the clean way to see, in Python, why an ID above 2^53 comes back with its low digits rounded away -- and why 64-bit IDs must travel as strings."
```

## What to carry away

The textual formats earn their place by being readable and universal, and for a public, cross-language
API that is usually decisive. What you give up is precision and self-description: JSON and XML numbers
are ambiguous and unsafe past 2^53, so quote your 64-bit IDs; none of the three has a byte type, so
binary rides along as Base64 at a third more size; and CSV has no schema and only folklore for quoting,
so it needs a real parser and careful typing. Know these edges and the textual formats are a fine
default; forget them and they lie to you quietly, which is the worst way to be wrong. When the payload
is large, mostly binary, or on a hot internal path where size and parse speed matter, that is the signal
to move to a binary encoding -- which is exactly what you measure next.

```mistakes
- mistake: "Sending a 64-bit ID as a JSON number"
  fix: "Any integer above 2^53 is rounded when parsed into a double, which JavaScript always does and other languages often do, so the low digits change silently and distinct IDs can collide. Send the ID as a JSON string (Twitter's id_str pattern) so no parser ever puts it through a double."
- mistake: "Parsing CSV with line.split(',')"
  fix: "A comma or newline inside a quoted field breaks the split -- the field count is wrong and data is torn apart. Always use a CSV library that implements the quoting rules, and remember CSV has no types, so every field is a string you must interpret deliberately."
- mistake: "Putting a large binary payload into JSON as Base64 and ignoring the cost"
  fix: "Base64 inflates bytes by about a third and the reader must know out of band to decode it, since JSON has no byte type. For a field or two it is fine; for a payload that is mostly binary it is the wrong container, and a binary format belongs there."
- mistake: "Assuming a readable format is a self-describing or type-safe one"
  fix: "You can read JSON, XML and CSV, but readability does not give you exact numbers, a binary type, or (for JSON and CSV) a schema. The reader still has to know the types and conventions out of band. Pair a textual format with a schema or a strict convention, or move to a schema-based binary format where the types are explicit."
```
