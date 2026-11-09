---
id: uuid-bytea-and-binary
title: UUID, bytea and binary
summary: "Sixteen bytes that hold an identifier against forty that hold the same thing as text, a version 7 that sorts by the time it was made, two spellings of a byte string, the base64 that decodes without complaining, and where a payload goes when it does not fit in a row."
minutes: 35
objectives:
  - Store an identifier in a uuid column and say what the text form costs instead
  - Generate version 4 and version 7 identifiers, and read the version and timestamp back out
  - Explain why a version 7 key sorts in insertion order and a version 4 key does not
  - Write a bytea value in both input forms, and read it in both output formats
  - Convert bytes to and from hex, base64 and escaped text, and spot the conversion that lies
  - Inspect and change single bytes and bits, and know how the bits are numbered
  - Predict whether a large value is stored in the row, compressed, or moved out of it
sources:
  - title: "PostgreSQL UUID type"
    url: https://www.postgresql.org/docs/18/datatype-uuid.html
  - title: "PostgreSQL binary data types"
    url: https://www.postgresql.org/docs/18/datatype-binary.html
  - title: "PostgreSQL UUID functions"
    url: https://www.postgresql.org/docs/18/functions-uuid.html
resources:
  - title: "PostgreSQL TOAST"
    url: https://www.postgresql.org/docs/18/storage-toast.html
    kind: reference
    note: "What happens to a value too large for the page it would live on, and the four storage strategies a column can be given."
  - title: "RFC 9562: Universally Unique IDentifiers"
    url: https://www.rfc-editor.org/rfc/rfc9562.html
    kind: reference
    note: "The specification that defines version 7, the time-ordered layout this lesson generates."
---

## Sixteen bytes, and a length nobody writes down

```console runnable
$ psql -tAc "SELECT typname, typlen FROM pg_type WHERE typname IN ('uuid','bytea') ORDER BY typname"
bytea|-1
uuid|16

$ psql -tAc "SELECT pg_column_size('0192f0c0-2c4a-7f3e-8a1b-2c3d4e5f6071'::uuid), pg_column_size('\x'::bytea), pg_column_size('\x00112233'::bytea), pg_column_size('a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11'::text)"
16|4|8|40
```

A `uuid` is exactly sixteen bytes, which is the whole value: no length header, because there is nothing to vary. A `bytea` has the usual length header of a variable-length type, so an empty one costs four bytes and four bytes of payload cost eight. The last column is the thing people reach for instead: the same identifier as text is forty bytes, two and a half times the size, and that is before the index.

## Writing a uuid

```console runnable
$ psql -tAc "SELECT 'A0EEBC99-9C0B-4EF8-BB6D-6BB9BD380A11'::uuid, 'a0eebc999c0b4ef8bb6d6bb9bd380a11'::uuid, '{a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11}'::uuid"
a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11|a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11|a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11
```

Upper case, no hyphens, wrapped in braces: all accepted, and all stored as the same sixteen bytes, which come back in the canonical lower-case hyphenated form. The type is a normaliser, which is most of the argument for using it over text, where those three spellings are three different values.

```console runnable
$ psql -tAc "SELECT 'not-a-uuid'::uuid"
ERROR:  invalid input syntax for type uuid: "not-a-uuid"
LINE 1: SELECT 'not-a-uuid'::uuid
               ^

$ psql -tAc "SELECT 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a1'::uuid"
ERROR:  invalid input syntax for type uuid: "a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a1"
LINE 1: SELECT 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a1'::uuid
               ^
```

The second is one hex digit short, which a text column would have accepted without a word.

## Generating one, and reading it back

```console runnable
$ psql -tAc "SELECT uuid_extract_version(gen_random_uuid()), uuid_extract_version(uuidv4()), uuid_extract_version(uuidv7()), gen_random_uuid() = gen_random_uuid()"
4|4|7|f
```

`gen_random_uuid` and `uuidv4` are the same function under two names: 122 random bits with the version and variant pinned. `uuidv7` is the one added by RFC 9562 and available here since version 18: the first 48 bits are the Unix timestamp in milliseconds, and the rest is random. The version is recorded in the value, so you can ask which kind you were given:

```console runnable
$ psql -tAc "SELECT uuid_extract_timestamp(uuidv7()) > now() - interval '1 minute', uuid_extract_timestamp(uuidv4()) IS NULL, uuid_extract_version('00000000-0000-0000-0000-000000000000'::uuid) IS NULL"
t|t|t
```

The timestamp comes back out of a version 7 value and is null for a version 4 one, which has no timestamp to give. The last column is the nil uuid, all zeroes: it has no version field either, so the version is null rather than 0.

## Why version 7 is the one to use for a key

```console runnable
$ psql -q -c "CREATE TABLE u1 (seq int, v7 uuid, v4 uuid)" -c "INSERT INTO u1 SELECT g, uuidv7(), gen_random_uuid() FROM generate_series(1,100) g"

$ psql -tAc "SELECT count(*) FILTER (WHERE v7 < p7) = 0, count(*) FILTER (WHERE v4 < p4) > 20 FROM (SELECT v7, v4, lag(v7) OVER (ORDER BY seq) p7, lag(v4) OVER (ORDER BY seq) p4 FROM u1) s"
t|t
```

A hundred rows, each with one identifier of each kind, and the query counts the places where a value is smaller than the one inserted before it. For version 7 there are none: the values ascend with the clock. For version 4 there are dozens, because each one is a fresh random number. Both columns hold valid identifiers; only one of them makes a B-tree index append to the end of itself instead of writing into a random leaf page. That is the difference between a key whose index stays dense and one whose index splits pages all over the file, and it is the whole reason version 7 exists. [[indexes]] measures what that costs.

```console runnable
$ psql -tAc "SELECT '00000000-0000-0000-0000-000000000000'::uuid, 'ffffffff-ffff-ffff-ffff-ffffffffffff'::uuid < '00000000-0000-0000-0000-000000000001'::uuid"
00000000-0000-0000-0000-000000000000|f
```

Comparison is on the sixteen bytes, most significant first, so the ordering is the one you would guess from the printed form. There is no special treatment of the nil value: it is simply the smallest.

```console runnable
$ psql -tAc "SELECT length('a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11'::uuid::text), 'a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11'::uuid::text = 'A0EEBC99-9C0B-4EF8-BB6D-6BB9BD380A11'"
36|f
```

Cast to text and you get the canonical 36 characters, which no longer compare equal to the upper-case spelling of the same identifier. Casting out of the type gives the text problem back.

## What the type saves on a real table

```console runnable
$ psql -q -c "CREATE TABLE u2 (id uuid PRIMARY KEY, n bigint)" -c "CREATE TABLE b2 (id bigint PRIMARY KEY, n bigint)" -c "INSERT INTO u2 SELECT uuidv7(), g FROM generate_series(1,100000) g" -c "INSERT INTO b2 SELECT g, g FROM generate_series(1,100000) g" -c "VACUUM ANALYZE u2, b2"

$ psql -tAc "SELECT pg_size_pretty(pg_relation_size('u2')), pg_size_pretty(pg_relation_size('u2_pkey')), pg_size_pretty(pg_relation_size('b2')), pg_size_pretty(pg_relation_size('b2_pkey'))"
5096 kB|3104 kB|4328 kB|2208 kB
```

A hundred thousand rows of each. The uuid table is about 18 per cent larger and its index about 40 per cent larger, which is the price of sixteen bytes a row against eight, paid twice. That is the honest cost of a globally unique key, and it is the number to compare against whatever you would have to build to hand out `bigint` keys across several machines. The text form of the same key would have cost nearly three times as much as the uuid.

## Bytes: two ways in, two ways out

```console runnable
$ psql -tAc "SHOW bytea_output"
hex

$ psql -tAc "SELECT '\x48656c6c6f'::bytea, 'Hello'::bytea, length('\x48656c6c6f'::bytea), octet_length('Hello'::bytea)"
\x48656c6c6f|\x48656c6c6f|5|5
```

Two input forms, one value. The hex form is a backslash, an `x`, and two hex digits a byte, and it is the one to use. The other form is the historical escape format, in which a printable character stands for itself and everything else is a backslash and three octal digits; a literal with no backslashes in it, like `Hello`, is therefore its own bytes. `length` of a `bytea` counts bytes, and so does `octet_length`: there are no characters here to count, which is the point of the type.

The output format is a setting, and the escape format is what you get if you ask for it:

```console runnable
$ psql -tAc "SET bytea_output = 'escape'; SELECT '\x48656c6c6f00ff'::bytea"
SET
Hello\000\377
```

Five printable bytes, a zero byte and a byte of all ones, printed as themselves where they can be and as octal where they cannot. It is compact for mostly-text data and unreadable for anything else, which is why `hex` has been the default since version 9.0. Anything parsing psql output has to know which one it is looking at.

## Converting, and the conversion that lies

```console runnable
$ psql -tAc "SELECT encode('\x48656c6c6f'::bytea,'hex'), encode('\x48656c6c6f'::bytea,'base64'), encode('\x48656c6c6f'::bytea,'escape'), decode('48656c6c6f','hex')"
48656c6c6f|SGVsbG8=|Hello|\x48656c6c6f
```

`encode` turns bytes into text in one of those three encodings and `decode` turns that text back into bytes. These are the functions to use at the edge of the database, when bytes have to travel through something that only carries text.

```console runnable
$ psql -tAc "SELECT '\xZZ'::bytea"
ERROR:  invalid hexadecimal digit: "Z"
LINE 1: SELECT '\xZZ'::bytea
               ^

$ psql -tAc "SELECT decode('4865','base64')"
\xe3ceb9
```

The first is an honest error. The second is the trap: `4865` is the hex for two bytes, but it is also four perfectly legal base64 characters, so asking for a base64 decode of it succeeds and hands back three bytes of nonsense. Nothing in the data says which encoding it is in, so a column that holds text-encoded bytes has to record that somewhere else, or only ever hold one encoding.

## Bytes and bits one at a time

```console runnable
$ psql -tAc "SELECT get_byte('\x48656c6c6f'::bytea, 0), get_byte('\x48656c6c6f'::bytea, 4), set_byte('\x48656c6c6f'::bytea, 0, 74), length(set_byte('\x48656c6c6f'::bytea, 0, 74))"
72|111|\x4a656c6c6f|5
```

`get_byte` reads the byte at a zero-based offset as a number, and `set_byte` returns a copy with one byte replaced, which is as close to mutation as a value gets here: the length does not change, and nothing is modified in place.

```console runnable
$ psql -tAc "SELECT get_bit('\x80'::bytea, 0), get_bit('\x80'::bytea, 7), get_bit('\x01'::bytea, 0), bit_count('\xff00'::bytea)"
0|1|1|8
```

Read that twice. In a byte of `0x80`, which prints as a one followed by seven zeroes, bit 0 is **zero** and bit 7 is **one**. The bits are numbered from the least significant end within each byte, while the bytes are numbered from the left, so bit 8 is the low bit of the second byte. If you need the bit order to match the printed hex, the type to reach for is a bit string rather than a byte string; [[more-data-types]] covers those. `bit_count` counts the set bits in the whole value and does not care about numbering.

## Cutting, searching and joining

```console runnable
$ psql -tAc "SELECT substring('\x48656c6c6f'::bytea from 2 for 3), position('\x6c6c'::bytea in '\x48656c6c6f'::bytea), overlay('\x48656c6c6f'::bytea placing '\x61'::bytea from 2)"
\x656c6c|3|\x48616c6c6f

$ psql -tAc "SELECT trim('\x11'::bytea from '\x1100ff11'::bytea), ltrim('\x1100ff'::bytea, '\x11'::bytea), rtrim('\x00ff11'::bytea, '\x11'::bytea)"
\x00ff|\x00ff|\x00ff
```

The string functions that make sense on bytes are all here and all one-based in their positions, which sits oddly beside the zero-based `get_byte` on the line above. `||` concatenates, and the two hash functions in core take bytes and give back the two different kinds of answer:

```console runnable
$ psql -tAc "SELECT '\x4865'::bytea || '\x6c6c6f'::bytea, md5('Hello'), length(sha256('Hello'::bytea)), encode(sha256('Hello'::bytea),'hex')"
\x48656c6c6f|8b1a9953c4611296a827abf8c47804d7|32|185f8db32271fe25f561a6fc938b2e264306ec304eda518007d1764826381969
```

`md5` returns the digest as 32 characters of hex text; `sha256` returns 32 raw bytes, which is why the `encode` is needed to read it. Neither is a password hash; the module on security says what to use instead.

## Text is not bytes

```console runnable
$ psql -tAc "SELECT ('caf' || chr(233))::bytea, length('caf' || chr(233)), octet_length(('caf' || chr(233))::bytea), convert_from('\x636166c3a9'::bytea,'UTF8') = 'caf' || chr(233)"
\x636166c3a9|4|5|t
```

Four characters, five bytes, because the last character is two bytes in UTF-8. The cast from text to `bytea` is the encoding of the text in the database's encoding, and `convert_from` is the way back, with the encoding named explicitly because the bytes do not carry it.

```console runnable
$ psql -tAc "SELECT '\x4865'::bytea = 'He'"
t

$ psql -tAc "SELECT '\x4865'::bytea = 'He'::text"
ERROR:  operator does not exist: bytea = text
LINE 1: SELECT '\x4865'::bytea = 'He'::text
                               ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

There is no equality between `bytea` and `text`, which is correct: the same characters are different bytes in different encodings. The first line works only because an unadorned literal has no type yet, so it is read as a `bytea` in the escape format, and `He` happens to be its own bytes. Put a cast on it and the comparison has two real types and no operator to join them.

## Where a large value actually goes

```console runnable
$ psql -q -c "CREATE TABLE blobs (id int, payload bytea)" -c "INSERT INTO blobs SELECT 1, decode(string_agg(md5(g::text), ''), 'hex') FROM generate_series(1,2000) g" -c "INSERT INTO blobs SELECT 2, decode(repeat('ab', 16000), 'hex')"

$ psql -tAc "SELECT id, length(payload), pg_column_size(payload) FROM blobs ORDER BY id"
1|32000|32000
2|16000|194
```

Two payloads. The first is two thousand md5 digests end to end, which is 32000 bytes with no pattern in them; it is stored at its full size, because nothing could be squeezed out of it. The second is the byte `0xab` sixteen thousand times, and it occupies 194 bytes: `pg_column_size` reports what is stored, and a repeated byte compresses to almost nothing. Neither value could fit in a page beside its row, so both were moved out of the table:

```console runnable
$ psql -q -c "VACUUM ANALYZE blobs" -c "SELECT pg_size_pretty(pg_relation_size('blobs')), pg_size_pretty(pg_total_relation_size('blobs'))" -tA
8192 bytes|128 kB

$ psql -tAc "SELECT attname, attstorage FROM pg_attribute WHERE attrelid = 'blobs'::regclass AND attnum > 0 ORDER BY attnum"
id|p
payload|x
```

The table itself is one page, because both rows hold a pointer rather than a payload. The total, which includes the companion table those payloads went to, is 128 kB. `attstorage` says which of the four strategies each column gets: `p` is plain, for a fixed-size type that can neither be compressed nor moved, and `x` is extended, the default for a variable-length type, meaning compress it first and move it out if it still does not fit. That machinery is called TOAST, it is automatic, and the practical consequence is that `SELECT *` on a table of large payloads reads them all back from the companion table whether you looked at them or not.

```console runnable
$ psql -tAc "SELECT length(decode(replace('a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11','-',''),'hex')), encode(decode(replace('a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11','-',''),'hex'),'hex')"
16|a0eebc999c0b4ef8bb6d6bb9bd380a11
```

You can hold an identifier in a `bytea` of sixteen bytes by hand, and some schemas ported from elsewhere do. It costs four more bytes than the `uuid` for the length header, accepts a fifteen-byte value without complaint, prints without hyphens, and has no version or timestamp functions. Use the type that exists.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT typeof(x'48656c6c6f'), length(x'48656c6c6f'), hex(x'48656c6c6f'), quote(x'4865');"
blob|5|48656C6C6F|X'4865'

$ sqlite3 ":memory:" "SELECT typeof('48656c6c6f'), length(randomblob(16)), hex(zeroblob(3));"
text|16|000000
```

SQLite has a real BLOB storage class, written `x'...'`, and `length` on a blob counts bytes while `length` on text counts characters, so the same function answers two different questions depending on what it is given. There is no uuid type: an identifier is text or a sixteen-byte blob, and `randomblob(16)` is as close as the engine comes to generating one.

```console runnable
$ mysql learner -N -B -e "SELECT LENGTH(UUID()), LENGTH(UUID_TO_BIN('a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11')), BIN_TO_UUID(UUID_TO_BIN('a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11'))"
36	16	a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11
```

MySQL's `UUID()` returns the 36-character text of a version 1 identifier, which is time-based but with the time field in the wrong order to sort, and the pair `UUID_TO_BIN` and `BIN_TO_UUID` exist to get it into sixteen bytes of `BINARY(16)` and back. `UUID_TO_BIN` takes a second argument that swaps the time fields so that version 1 values do sort, which is the problem version 7 solves in the value itself.

```console runnable
$ mysql learner -N -B -e "SELECT HEX('Hello'), LENGTH(BINARY 'Hello'), HEX(UNHEX('48656c6c6f')), UNHEX('48656c6c6f')"
48656C6C6F	5	48656C6C6F	Hello

$ mysql learner -N -B -e "DROP TABLE IF EXISTS bt; CREATE TABLE bt (a BINARY(5), b VARBINARY(5)); INSERT INTO bt VALUES ('ab','ab'); SELECT HEX(a), HEX(b), LENGTH(a), LENGTH(b) FROM bt"
6162000000	6162	5	2
```

`HEX` and `UNHEX` are its `encode` and `decode` for hex, `TO_BASE64` and `FROM_BASE64` do base64, and there are three binary types rather than one: `BINARY(n)` pads with zero bytes to a fixed width, exactly as `char(n)` pads with spaces, `VARBINARY(n)` does not pad, and the `BLOB` family holds the large ones. The padding in the first column is a real byte of value zero, not nothing.

```quiz
id: uuid-sixteen-bytes
question: Why is a uuid column sixteen bytes while the same identifier as text is forty?
options:
  - text: The uuid stores the 128 bits themselves, while the text stores 36 characters plus a length header
    correct: true
  - The uuid is compressed
  - The text form includes the version and variant twice
  - They are the same size; pg_column_size rounds differently
explain: The hyphens and the hex spelling are presentation. Keeping them in the column also keeps three spellings of one identifier comparing unequal.
```

```quiz
id: uuid-version-seven
question: What makes a version 7 identifier better than a version 4 one as a primary key?
options:
  - text: Its leading bits are a millisecond timestamp, so successive values ascend and the index appends rather than splitting random pages
    correct: true
  - It is shorter
  - It is guaranteed unique while version 4 is not
  - It can be decoded back into the row it identifies
explain: Both are sixteen bytes and both are unique in practice. Only version 7 arrives in order, which is what a B-tree wants.
```

```quiz
id: bytea-base64-decode
question: Why does decode('4865','base64') return three bytes instead of an error?
options:
  - text: Those four characters are valid base64, so the decode succeeds; nothing in the data says which encoding was meant
    correct: true
  - Because base64 always returns three bytes
  - Because decode falls back to hex when base64 fails
  - Because the string is too short and is padded with zeroes
explain: 4865 is legal in both encodings and means different things in each. A column holding encoded bytes must record its encoding elsewhere or hold only one.
```

```quiz
id: bytea-bit-numbering
question: get_bit on a byte of 0x80 returns 0 for bit 0 and 1 for bit 7. Why?
options:
  - text: Bits are numbered from the least significant end within each byte, while bytes are numbered from the left
    correct: true
  - Because 0x80 is stored as 0x01 internally
  - Because get_bit is one-based like substring
  - Because the value has only one byte, so the index wraps
explain: It is the opposite of the order the hex prints in. A bit string type numbers bits the way they are written.
```

```mistakes
- **Storing identifiers as text.** Forty bytes instead of sixteen, three spellings of each value comparing unequal, and no error on a malformed one.
- **Using version 4 for a primary key at volume.** Every insert lands in a random index page. Version 7 appends.
- **Expecting a version 4 value to carry a timestamp.** It carries none; uuid_extract_timestamp returns null.
- **Decoding without knowing the encoding.** Short hex is valid base64 and decodes to nonsense without an error.
- **Assuming get_bit numbers bits the way the hex prints.** Bit 0 is the low bit of the first byte.
- **Comparing bytea with text.** There is no such operator, and an unadorned literal that seems to compare is being read as bytes in the escape format.
- **Running SELECT * over a table of large payloads.** TOAST fetches every one of them back from the companion table.
- **Parsing psql bytea output without checking bytea_output.** The hex and escape formats look nothing alike.
```

## Practice

```task
id: uuid-the-version-and-the-clock
title: The version and the clock
goal: |
  The button below empties the working folder.

  - `sizes.txt`: one line, pipe separated, the stored size of a uuid value, of an empty bytea, of a four-byte bytea, and of the same identifier written as text. Use `a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11` for the text one.
  - `versions.txt`: one line, pipe separated, the version of a value from `gen_random_uuid`, from `uuidv4`, from `uuidv7`, and whether two calls to `gen_random_uuid` are equal.
  - `clock.txt`: one line, pipe separated: whether the timestamp extracted from a fresh version 7 value is later than a minute ago, whether the timestamp extracted from a version 4 value is null, and whether the version of the nil uuid is null.
  - `order.txt`: one line, pipe separated, over a table of a hundred rows each holding one version 7 and one version 4 identifier generated in the same statement: whether no version 7 value is smaller than the one before it, and whether more than twenty version 4 values are.
folder: /home/learner/lab/data-types/uuid-versions
setup: |
  mkdir -p /home/learner/lab/data-types/uuid-versions
  rm -f /home/learner/lab/data-types/uuid-versions/*.txt
  psql -q -c "DROP TABLE IF EXISTS u1 CASCADE" 2>/dev/null || true
hints:
  - 'uuid_extract_version and uuid_extract_timestamp read the fields out of a value; a version 4 value has no timestamp field.'
  - 'Give the hundred rows a sequence number so that lag can look at the previous row in insertion order.'
  - 'count(*) FILTER (WHERE ...) counts only the rows matching the condition.'
checks:
  - name: Sixteen bytes against forty
    run: cd /home/learner/lab/data-types/uuid-versions && test -s sizes.txt && cat sizes.txt
    expect: "16|4|8|40"
  - name: Two names for version 4, and one for version 7
    run: cd /home/learner/lab/data-types/uuid-versions && test -s versions.txt && cat versions.txt
    expect: "4|4|7|f"
  - name: Only version 7 carries a clock
    run: cd /home/learner/lab/data-types/uuid-versions && test -s clock.txt && cat clock.txt
    expect: "t|t|t"
  - name: Version 7 ascends and version 4 does not
    run: cd /home/learner/lab/data-types/uuid-versions && test -s order.txt && cat order.txt
    expect: "t|t"
solution: |
  cd ~/lab/data-types/uuid-versions
  psql -tAc "SELECT pg_column_size('0192f0c0-2c4a-7f3e-8a1b-2c3d4e5f6071'::uuid), pg_column_size('\x'::bytea), pg_column_size('\x00112233'::bytea), pg_column_size('a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11'::text)" > sizes.txt
  psql -tAc "SELECT uuid_extract_version(gen_random_uuid()), uuid_extract_version(uuidv4()), uuid_extract_version(uuidv7()), gen_random_uuid() = gen_random_uuid()" > versions.txt
  psql -tAc "SELECT uuid_extract_timestamp(uuidv7()) > now() - interval '1 minute', uuid_extract_timestamp(uuidv4()) IS NULL, uuid_extract_version('00000000-0000-0000-0000-000000000000'::uuid) IS NULL" > clock.txt
  psql -q -c "CREATE TABLE u1 (seq int, v7 uuid, v4 uuid)"
  psql -q -c "INSERT INTO u1 SELECT g, uuidv7(), gen_random_uuid() FROM generate_series(1,100) g"
  psql -tAc "SELECT count(*) FILTER (WHERE v7 < p7) = 0, count(*) FILTER (WHERE v4 < p4) > 20 FROM (SELECT v7, v4, lag(v7) OVER (ORDER BY seq) p7, lag(v4) OVER (ORDER BY seq) p4 FROM u1) s" > order.txt
  cat sizes.txt versions.txt clock.txt order.txt
```

```task
id: bytea-the-encodings-and-the-bytes
title: The encodings and the bytes
goal: |
  The button below empties a second folder.

  - `forms.txt`: one line, pipe separated, the hex literal `\x48656c6c6f` as a bytea, the escape-format literal `Hello` as a bytea, the length of the first and the octet length of the second.
  - `encoded.txt`: one line, pipe separated, those five bytes encoded as hex, as base64 and as escaped text, and the hex text `48656c6c6f` decoded back to bytes.
  - `lies.txt`: one line, the result of decoding the text `4865` as base64, which succeeds and should not.
  - `bytes.txt`: one line, pipe separated, byte 0 and byte 4 of those five bytes as numbers, the value with byte 0 set to 74, bit 0 and bit 7 of a byte of `\x80`, and the number of set bits in `\xff00`.
folder: /home/learner/lab/data-types/bytea-encodings
setup: |
  mkdir -p /home/learner/lab/data-types/bytea-encodings
  rm -f /home/learner/lab/data-types/bytea-encodings/*.txt
hints:
  - 'There are two input forms for a bytea literal and they can describe the same value.'
  - 'encode takes bytes and a format name; decode takes text and a format name.'
  - 'get_byte and get_bit are zero-based, and the bits are numbered from the least significant end of each byte.'
checks:
  - name: Two spellings of five bytes
    run: cd /home/learner/lab/data-types/bytea-encodings && test -s forms.txt && cat forms.txt
    expect: "\\x48656c6c6f|\\x48656c6c6f|5|5"
  - name: The three encodings and the way back
    run: cd /home/learner/lab/data-types/bytea-encodings && test -s encoded.txt && cat encoded.txt
    expect: "48656c6c6f|SGVsbG8=|Hello|\\x48656c6c6f"
  - name: Hex that is also base64
    run: cd /home/learner/lab/data-types/bytea-encodings && test -s lies.txt && cat lies.txt
    expect: "\\xe3ceb9"
  - name: The bytes and the bits
    run: cd /home/learner/lab/data-types/bytea-encodings && test -s bytes.txt && cat bytes.txt
    expect: "72|111|\\x4a656c6c6f|0|1|8"
solution: |
  cd ~/lab/data-types/bytea-encodings
  psql -tAc "SELECT '\x48656c6c6f'::bytea, 'Hello'::bytea, length('\x48656c6c6f'::bytea), octet_length('Hello'::bytea)" > forms.txt
  psql -tAc "SELECT encode('\x48656c6c6f'::bytea,'hex'), encode('\x48656c6c6f'::bytea,'base64'), encode('\x48656c6c6f'::bytea,'escape'), decode('48656c6c6f','hex')" > encoded.txt
  psql -tAc "SELECT decode('4865','base64')" > lies.txt
  psql -tAc "SELECT get_byte('\x48656c6c6f'::bytea, 0), get_byte('\x48656c6c6f'::bytea, 4), set_byte('\x48656c6c6f'::bytea, 0, 74), get_bit('\x80'::bytea, 0), get_bit('\x80'::bytea, 7), bit_count('\xff00'::bytea)" > bytes.txt
  cat forms.txt encoded.txt lies.txt bytes.txt
```

```task
id: bytea-the-payload-that-leaves-the-row
title: The payload that leaves the row
goal: |
  The button below empties a third folder and drops the table if it is there.

  Build a table `blobs (id int, payload bytea)` with two rows: row 1 holding two thousand md5 digests decoded from hex end to end, and row 2 holding the byte `0xab` sixteen thousand times.

  - `stored.txt`: two lines, one per row in id order, each pipe separated: the id, the length of the payload in bytes, and the size it actually occupies.
  - `table.txt`: one line, pipe separated, the size of the table itself and the total size including what went with it, both after a `VACUUM ANALYZE`.
  - `strategy.txt`: two lines, one per column in column order, each pipe separated: the column name and its storage strategy letter.
  - `byhand.txt`: one line, pipe separated, the length in bytes of that module's example identifier with its hyphens removed and decoded from hex, and the same bytes encoded back to hex.
folder: /home/learner/lab/data-types/bytea-toast
setup: |
  mkdir -p /home/learner/lab/data-types/bytea-toast
  rm -f /home/learner/lab/data-types/bytea-toast/*.txt
  psql -q -c "DROP TABLE IF EXISTS blobs CASCADE" 2>/dev/null || true
hints:
  - 'string_agg over generate_series builds one long hex string, and decode turns it into bytes.'
  - 'length reports the bytes in the value and pg_column_size reports what is stored, which is smaller when the value compresses.'
  - 'attstorage in pg_attribute is one letter per column; the identifier for the example is a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11.'
checks:
  - name: One payload compresses and the other does not
    run: cd /home/learner/lab/data-types/bytea-toast && test -s stored.txt && cat stored.txt
    expect: |
      1|32000|32000
      2|16000|194
  - name: The table is one page and the payloads are elsewhere
    run: cd /home/learner/lab/data-types/bytea-toast && test -s table.txt && cat table.txt
    expect: "8192 bytes|128 kB"
  - name: Plain for the integer, extended for the bytes
    run: cd /home/learner/lab/data-types/bytea-toast && test -s strategy.txt && cat strategy.txt
    expect: |
      id|p
      payload|x
  - name: Sixteen bytes by hand
    run: cd /home/learner/lab/data-types/bytea-toast && test -s byhand.txt && cat byhand.txt
    expect: "16|a0eebc999c0b4ef8bb6d6bb9bd380a11"
solution: |
  cd ~/lab/data-types/bytea-toast
  psql -q -c "CREATE TABLE blobs (id int, payload bytea)"
  psql -q -c "INSERT INTO blobs SELECT 1, decode(string_agg(md5(g::text), ''), 'hex') FROM generate_series(1,2000) g"
  psql -q -c "INSERT INTO blobs SELECT 2, decode(repeat('ab', 16000), 'hex')"
  psql -tAc "SELECT id, length(payload), pg_column_size(payload) FROM blobs ORDER BY id" > stored.txt
  psql -q -c "VACUUM ANALYZE blobs"
  psql -tAc "SELECT pg_size_pretty(pg_relation_size('blobs')), pg_size_pretty(pg_total_relation_size('blobs'))" > table.txt
  psql -tAc "SELECT attname, attstorage FROM pg_attribute WHERE attrelid = 'blobs'::regclass AND attnum > 0 ORDER BY attnum" > strategy.txt
  psql -tAc "SELECT length(decode(replace('a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11','-',''),'hex')), encode(decode(replace('a0eebc99-9c0b-4ef8-bb6d-6bb9bd380a11','-',''),'hex'),'hex')" > byhand.txt
  cat stored.txt table.txt strategy.txt byhand.txt
```
