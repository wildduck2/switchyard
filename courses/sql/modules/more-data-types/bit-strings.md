---
id: bit-strings
title: Bit strings
summary: "A string of ones and zeros whose length is part of its type, a cast that pads on the right while an insert refuses, operators that need both sides the same width, bits numbered from the left, and a set of flags in one column that only a partial index can search."
minutes: 30
objectives:
  - Write bit string literals in binary and hex, and say what each type stores
  - Predict what a cast does to a value of the wrong length, and what an insert does instead
  - Combine bit strings with the bitwise operators, and say when they refuse
  - Read, set and find single bits, and say which end bit zero is
  - Convert between bit strings and integers, and spot the padding that changes the number
  - Store a set of flags in one column, query it, and index the one flag that matters
  - Port a bit column to and from MySQL and SQLite
sources:
  - title: "PostgreSQL bit string types"
    url: https://www.postgresql.org/docs/18/datatype-bit.html
  - title: "PostgreSQL bit string functions and operators"
    url: https://www.postgresql.org/docs/18/functions-bitstring.html
resources:
  - title: "PostgreSQL partial indexes"
    url: https://www.postgresql.org/docs/18/indexes-partial.html
    kind: reference
    note: "An index over only the rows a WHERE clause selects, which is how one flag in a bit column gets an index."
  - title: "MySQL bit-value type"
    url: https://dev.mysql.com/doc/refman/8.4/en/bit-type.html
    kind: reference
    note: "MySQL's BIT(M), which pads a short value on the left, the opposite of a PostgreSQL cast."
---

## Two types, and a length that is part of the type

```console runnable
$ psql -tAc "SELECT B'1010', X'1F', '1010'::bit(4), '1010'::varbit, pg_typeof(B'1010')"
1010|00011111|1010|1010|bit
```

A bit string is a sequence of ones and zeros. `B'1010'` writes one in binary, and `X'1F'` writes one in hex, each hex digit standing for four bits, so the two digits of `1F` become the eight bits `00011111`. A quoted string cast to `bit(4)` or `varbit` is a third way in. The literal's type is `bit`, and the output is always binary, whichever way the value came in.

There are two types. `bit(n)` holds exactly `n` bits, and `bit varying(n)`, usually written `varbit(n)`, holds up to `n`. A `varbit` with no length has no limit.

```console runnable
$ psql -tAc "SELECT typname, typlen FROM pg_type WHERE typname IN ('bit','varbit') ORDER BY typname"
bit|-1
varbit|-1

$ psql -tAc "SELECT pg_column_size(B'1'), pg_column_size(B'10101010'), pg_column_size(B'101010101'), pg_column_size(repeat('1',64)::varbit)"
9|9|10|16
```

Both types are variable length on disk, even `bit(n)`, whose length is fixed by the column and not by the type. A value is a four-byte header, four bytes holding the number of bits, and then one byte for every eight bits, rounded up. One bit and eight bits both take nine bytes, nine bits take ten, and sixty-four bits take sixteen. A single flag stored as a bit string is therefore larger than a `boolean`, which is one byte; the type pays off only when one value holds many bits.

```console runnable
$ psql -tAc "SELECT B'1012'"
ERROR:  "2" is not a valid binary digit
LINE 1: SELECT B'1012'
               ^

$ psql -tAc "SELECT X'1G'"
ERROR:  "G" is not a valid hexadecimal digit
LINE 1: SELECT X'1G'
               ^
```

A digit that is not binary in a `B` literal, or not hex in an `X` literal, is refused with the digit named.

## Fitting a value to the length

```console runnable
$ psql -tAc "SELECT '101'::bit, '101'::bit(4), '10101'::bit(4), '101'::varbit(4)"
1|1010|1010|101

$ psql -tAc "SELECT '10101'::varbit(4)"
1010
```

An explicit cast always succeeds, and it fits the value by working on the right-hand end. Three bits cast to `bit(4)` gain a zero on the right, `1010`. Five bits cast to `bit(4)` lose their last bit, also `1010`. A `varbit(4)` keeps a shorter value as it is and cuts a longer one to four bits.

The first column is the one to remember. `bit` with no length means `bit(1)`, so a cast to plain `bit` keeps the first bit and throws the rest away without a word. This is the opposite of `varbit`, where no length means no limit.

```console runnable
$ psql -q -c "CREATE TABLE bits (f bit(4), v varbit(4))"

$ psql -c "INSERT INTO bits (f) VALUES (B'101')"
ERROR:  bit string length 3 does not match type bit(4)

$ psql -c "INSERT INTO bits (f) VALUES (B'10101')"
ERROR:  bit string length 5 does not match type bit(4)

$ psql -c "INSERT INTO bits (v) VALUES (B'10101')"
ERROR:  bit string too long for type bit varying(4)

$ psql -c "INSERT INTO bits (f, v) VALUES (B'1010', B'10')"
INSERT 0 1

$ psql -tAc "SELECT f, v, length(f), length(v) FROM bits"
1010|10|4|2
```

Storing a value is stricter than casting one. A `bit(4)` column refuses three bits and refuses five, and a `varbit(4)` column refuses five, each with the length it got and the type it wanted. Only the row with exactly four bits for `f`, and at most four for `v`, goes in. The difference is deliberate: an explicit cast says that you want the value made to fit, and an insert says nothing of the kind, so a mismatch there is treated as a mistake.

```console runnable
$ psql -q -c "CREATE TABLE flags (b bit)"

$ psql -tAc "SELECT format_type(atttypid, atttypmod) FROM pg_attribute WHERE attrelid = 'flags'::regclass AND attname = 'b'"
bit(1)

$ psql -c "INSERT INTO flags VALUES (B'101')"
ERROR:  bit string length 3 does not match type bit(1)
```

The same rule applies to a column: declared as `bit`, it is a `bit(1)` column. `format_type` turns the stored type and modifier back into the name a person would write, which is how to check what a table really declared.

## The bitwise operators

```console runnable
$ psql -tAc "SELECT B'1100' & B'1010', B'1100' | B'1010', B'1100' # B'1010', ~ B'1100', B'1100' << 1, B'1100' >> 2, B'11' || B'00'"
1000|1110|0110|0011|1000|0011|1100
```

Seven operators, read column by column against the inputs `1100` and `1010`:

| Operator | Meaning | Result |
| --- | --- | --- |
| `&` | and: set where both are set | `1000` |
| `\|` | or: set where either is set | `1110` |
| `#` | exclusive or: set where exactly one is set | `0110` |
| `~` | not: every bit flipped | `0011` |
| `<< 1` | shift left by one | `1000` |
| `>> 2` | shift right by two | `0011` |
| `\|\|` | concatenate | `1100` |

Exclusive or is `#` in PostgreSQL, not the `^` other languages use; `^` is exponentiation here. The shifts keep the length: `1100` shifted left by one loses its leading one off the end and gains a zero on the right, and nothing grows. Concatenation is the only operator that changes the length, `11` and `00` making four bits.

```console runnable
$ psql -tAc "SELECT B'1100' & B'101'"
ERROR:  cannot AND bit strings of different sizes
```

`&`, `|` and `#` need both sides the same length, and refuse otherwise rather than padding one of them. That is one reason to keep flags in a `bit(n)` column, where every value and every mask has the same width.

## Reading and changing single bits

```console runnable
$ psql -tAc "SELECT length(B'10110'), bit_length(B'10110'), octet_length(B'10110'), bit_count(B'10110'), get_bit(B'10110', 0), get_bit(B'10110', 1), set_bit(B'10110', 1, 1)"
5|5|1|3|1|0|11110
```

`length` and `bit_length` both count the bits, five. `octet_length` counts the bytes the bits occupy, one. `bit_count` counts the ones, three.

`get_bit` reads one bit by position, and position zero is the leftmost: bit 0 of `10110` is `1` and bit 1 is `0`. `set_bit` returns a copy with one bit changed, here bit 1 set to one, giving `11110`. A `bytea` numbers its bits the other way inside each byte, starting from the lowest bit, which was the surprise in [[data-types]]; a bit string is numbered the way it is written.

```console runnable
$ psql -tAc "SELECT position(B'11' IN B'10110'), substring(B'10110' FROM 2 FOR 3), overlay(B'10110' PLACING B'00' FROM 1 FOR 2)"
3|011|00110

$ psql -tAc "SELECT get_bit(B'101', 5)"
ERROR:  bit index 5 out of valid range (0..2)
```

The string functions work on bits the way they work on characters, and these count from one, as string functions do. `11` first appears at position 3, the three bits starting at position 2 are `011`, and placing `00` over the first two bits gives `00110`. So the same string has two numbering schemes: `get_bit` and `set_bit` count from zero, the string functions from one.

The error shows the valid range for a three-bit value, zero to two, which is the clearest statement of the zero-based rule.

## Bits and integers

```console runnable
$ psql -tAc "SELECT 5::bit(8), (-1)::bit(8), 256::bit(8), 257::bit(8), B'101'::int, B'11111111'::int, '11111111111111111111111111111111'::bit(32)::int"
00000101|11111111|00000000|00000001|5|255|-1
```

An integer cast to `bit(n)` gives its lowest `n` bits, in two's complement: `5` is `00000101`, and `-1`, all ones in two's complement, is `11111111`. A number too big for the width loses its high bits without an error, so `256` becomes eight zeros and `257` becomes `00000001`.

The cast back reads the bits as an unsigned number when there are fewer than the integer's width, so `11111111` is `255`, and as a signed one when there are exactly thirty-two, so thirty-two ones are `-1`.

```console runnable
$ psql -tAc "SELECT B'10'::bit(4), B'10'::bit(4)::int, 2::bit(4), (B'0010')::int"
1000|8|0010|2
```

Here the two padding rules meet, and the result is the most common bit string bug. The number two is `10` in binary, and a cast of `B'10'` to `bit(4)` pads on the right, giving `1000`, which is eight. Casting the integer `2` to `bit(4)` pads on the left, giving `0010`, which is two. A bit string is padded like text and an integer like a number, so a short mask has to be written at its full width, or built from an integer.

```console runnable
$ psql -tAc "SELECT B'1010'::text, '1010'::text::bit(4), to_hex(B'11111111'::int)"
1010|1010|ff

$ psql -tAc "SELECT X'FF'::bit(8)::int, x'1F'::int, length(X'ABC')"
255|31|12
```

A bit string casts to text as its digits and back from text the same way. There is no hex output for a bit string, so `to_hex` of the integer is the route to one. A hex literal is a bit string and casts straight to an integer, and three hex digits make twelve bits.

## How they compare and sort

```console runnable
$ psql -tAc "SELECT B'10' < B'100', B'011' < B'1', B'10' = B'010', B'0010'::bit(4) = B'10'::bit(4)"
t|t|f|f

$ psql -tAc "SELECT v FROM (VALUES (B'1'::varbit),(B'011'),(B'10'),(B'100'),(B'0')) t(v) ORDER BY v"
0
011
1
10
100
```

Bit strings compare bit by bit from the left, like text, and not as numbers. A prefix sorts before the longer string, so `10` is less than `100`. `011` is less than `1` because its first bit is smaller, though as numbers three is greater than one. `10` and `010` are different strings, and the last column is the padding trap again: `B'10'::bit(4)` is `1000`, not `0010`. If the values are numbers, compare them as integers.

## A set of flags in one column

```console runnable
$ psql -q -c "CREATE TABLE perms (name text, p bit(4))" -c "INSERT INTO perms VALUES ('ana', B'1100'), ('ben', B'0110'), ('cy', B'0001'), ('dee', B'1111')"

$ psql -tAc "SELECT name FROM perms WHERE p & B'0100' = B'0100' ORDER BY name"
ana
ben
dee

$ psql -tAc "SELECT bit_or(p), bit_and(p), bit_xor(p) FROM perms"
1111|0000|0100
```

Each position of a `bit(4)` column can stand for one permission. Testing a flag is an `&` with a mask that has only that bit set, compared with the mask itself: the result keeps the flag if it is set and clears it otherwise. `ana`, `ben` and `dee` have the second bit set; `cy` does not.

The aggregates combine a column. `bit_or` gives every flag anyone has, `bit_and` the flags everyone has, which is none, and `bit_xor` the flags held by an odd number of people, where only the second bit is held by three.

```console runnable
$ psql -tAc "SELECT 12 & 4, 12 | 3, 12 # 10, ~12, 1 << 4, 12 >> 2, pg_typeof(12 & 4)"
4|15|6|-13|16|3|integer
```

The same operators work on integers, which is how most applications store a flag set: twelve is `1100` in binary, and `12 & 4` tests the third bit from the right. An integer is four bytes for thirty-two flags, it compares as a number, and every language reads it, which is why it is usually the better choice than a bit string for flags. `~12` is `-13` because the integer is signed and flipping all thirty-two bits gives a negative number.

```console runnable
$ psql -q -c "CREATE TABLE accounts (id int, p bit(4))" -c "INSERT INTO accounts SELECT g, CASE WHEN g % 100 = 0 THEN B'0100' ELSE B'1001' END FROM generate_series(1,100000) g" -c "CREATE INDEX accounts_admin ON accounts (id) WHERE p & B'0100' = B'0100'" -c "VACUUM ANALYZE accounts"

$ psql -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM accounts WHERE p & B'0100' = B'0100'"
                       QUERY PLAN                       
--------------------------------------------------------
 Aggregate
   ->  Index Only Scan using accounts_admin on accounts
(2 rows)

$ psql -tAc "SELECT count(*) FROM accounts WHERE p & B'0100' = B'0100'"
1000

$ psql -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM accounts WHERE p & B'1000' = B'1000'"
                      QUERY PLAN                       
-------------------------------------------------------
 Aggregate
   ->  Seq Scan on accounts
         Filter: ((p & '1000'::"bit") = '1000'::"bit")
(3 rows)
```

No index answers whether a given bit is set in general: the B-tree sorts whole values, and the rows with one bit set are scattered through that order. What works is a partial index for one flag that is queried often and is rare. `accounts_admin` holds only the rows whose second bit is set, a thousand out of a hundred thousand, and the plan reads that index and no table at all. The query for a different flag cannot use it and scans the table. When several flags each need to be searched, separate `boolean` columns, each with its own index or partial index, are the design that holds up.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT 12 & 4, 12 | 3, ~12, 1 << 4, 12 >> 2, (12 | 10) - (12 & 10);"
4|15|-13|16|3|6

$ sqlite3 ":memory:" "SELECT 12 ^ 10;"
Error: in prepare, unrecognized token: "^"
  SELECT 12 ^ 10;
            ^--- error here
```

SQLite has no bit string type, and flags live in an integer. It has and, or, not and both shifts, but no exclusive or operator at all; `(a | b) - (a & b)` computes one, which is the `6` in the last column of the first query.

```console runnable
$ mysql learner -N -B -e "SELECT b'1010' + 0, BIN(10), BIT_COUNT(22), 12 & 4, 12 | 3, 12 ^ 10, 1 << 4, ~0"
10	1010	3	4	15	6	16	18446744073709551615

$ mysql learner -N -B -e "DROP TABLE IF EXISTS bitt; CREATE TABLE bitt (b BIT(4)); INSERT INTO bitt VALUES (b'101'), (10); SELECT b + 0, BIN(b), HEX(b), LENGTH(b) FROM bitt; DROP TABLE bitt"
5	101	5	1
10	1010	A	1
```

MySQL has `b'1010'` literals and a `BIT(M)` type, and it treats both as numbers: adding zero shows the value, `BIN` writes it in binary, and `^` is exclusive or. `~0` is the largest unsigned 64-bit number, because MySQL does its bit arithmetic unsigned.

The second query is the porting trap. A `BIT(4)` column given `b'101'` stores the number five, padding on the left, where a PostgreSQL cast of the same literal to `bit(4)` pads on the right and gives ten. `BIN` drops the leading zero on the way out, so the four stored bits print as `101`. Moving data between the two by its binary text will change the values; move it as integers.

```quiz
id: bits-cast-pads-right
question: What does B'10'::bit(4) hold, read as an integer?
options:
  - text: 8, because a cast to bit(4) pads a short value on the right
    correct: true
  - 2, because the value is padded on the left like a number
  - Nothing, because the cast refuses a value of the wrong length
  - 10, because the digits are read as decimal
explain: The cast gives 1000. An integer cast to bit(4) pads on the left instead, so 2::bit(4) is 0010, and a short mask should be written at its full width.
```

```quiz
id: bits-insert-refuses
question: A column is declared bit(4). What happens when an INSERT gives it B'101'?
options:
  - text: The insert fails, because the length does not match the type
    correct: true
  - The value is padded to 1010 and stored
  - The value is padded to 0101 and stored
  - The value is stored as three bits
explain: Only an explicit cast pads or truncates. Storing a value of the wrong length is treated as a mistake, and the error says which length it got.
```

```quiz
id: bits-get-bit-zero
question: What does get_bit(B'10110', 0) return, and why?
options:
  - text: 1, because position zero is the leftmost bit of a bit string
    correct: true
  - 0, because position zero is the rightmost bit
  - An error, because positions start at one
  - 1, because get_bit counts the set bits
explain: get_bit and set_bit count from zero at the left. The string functions such as substring count from one, and a bytea numbers its bits from the lowest bit of each byte.
```

```quiz
id: bits-mysql-padding
question: The literal b'101' is stored in a MySQL BIT(4) column and, separately, cast to bit(4) in PostgreSQL. What numbers result?
options:
  - text: 5 in MySQL and 10 in PostgreSQL
    correct: true
  - 5 in both
  - 10 in both
  - 10 in MySQL and 5 in PostgreSQL
explain: MySQL treats the bits as a number and pads on the left. PostgreSQL treats them as a string and pads a cast on the right, so 101 becomes 1010.
```

```mistakes
- **Declaring a column as bit and expecting several bits.** Plain bit is bit(1); write the length, or use varbit.
- **Writing a short mask.** B'10'::bit(4) is 1000; write the mask at full width or cast it from an integer.
- **Expecting an insert to pad like a cast.** A value of the wrong length is refused on the way in.
- **Combining bit strings of different lengths.** And, or and exclusive or refuse; keep every mask the width of the column.
- **Writing ^ for exclusive or.** In PostgreSQL it is #, and ^ raises to a power.
- **Mixing the numbering schemes.** get_bit counts from zero at the left, substring from one, and bytea from the low end of each byte.
- **Sorting bit strings as numbers.** They compare like text; cast to an integer to compare values.
- **Expecting an index to find any set bit.** Only a partial index for one flag helps; give each searchable flag its own boolean.
- **Porting MySQL bit values as binary text.** MySQL pads on the left and PostgreSQL casts pad on the right; move them as integers.
```

## Practice

```task
id: bits-the-length-and-the-padding
title: The length, and the padding
goal: |
  The button below empties the working folder, drops the table if it is there, and creates `bits (f bit(4), v varbit(4))`.

  Write four files, as bare lines with no headers:

  - `fit.txt`: one line, pipe separated, the text `101` cast to plain `bit`, `101` cast to `bit(4)`, `10101` cast to `bit(4)`, and `101` cast to `varbit(4)`.
  - `refused.txt`: one line, the count of lines saying the length does not match the type, from inserting `B'101'` into the column `f`.
  - `padded.txt`: one line, pipe separated, `B'10'` cast to `bit(4)`, the same cast read as an integer, the integer `2` cast to `bit(4)`, and `B'0010'` read as an integer.
  - `sizes.txt`: one line, pipe separated, the stored size of `B'1'`, of `B'10101010'`, of `B'101010101'` and of sixty-four ones as a varbit.
folder: /home/learner/lab/more-data-types/bits-length
setup: |
  mkdir -p /home/learner/lab/more-data-types/bits-length
  rm -f /home/learner/lab/more-data-types/bits-length/*.txt
  psql -q -c "DROP TABLE IF EXISTS bits CASCADE" -c "CREATE TABLE bits (f bit(4), v varbit(4))"
hints:
  - 'Plain bit with no length is bit(1), so the cast keeps one bit.'
  - 'Send the standard error of psql into the pipeline with 2>&1 before counting what it printed.'
  - 'repeat builds a text value of any length, which casts to varbit.'
checks:
  - name: The cast fitted every value on the right
    run: cd /home/learner/lab/more-data-types/bits-length && test -s fit.txt && cat fit.txt
    expect: "1|1010|1010|101"
  - name: The insert refused what the cast would have padded
    run: cd /home/learner/lab/more-data-types/bits-length && test -s refused.txt && cat refused.txt
    expect: "1"
  - name: Two ways to pad, two numbers
    run: cd /home/learner/lab/more-data-types/bits-length && test -s padded.txt && cat padded.txt
    expect: "1000|8|0010|2"
  - name: Eight bits to a byte, after a header and a count
    run: cd /home/learner/lab/more-data-types/bits-length && test -s sizes.txt && cat sizes.txt
    expect: "9|9|10|16"
solution: |
  cd ~/lab/more-data-types/bits-length
  psql -tAc "SELECT '101'::bit, '101'::bit(4), '10101'::bit(4), '101'::varbit(4)" > fit.txt
  psql -c "INSERT INTO bits (f) VALUES (B'101')" 2>&1 | grep -c 'does not match type' > refused.txt
  psql -tAc "SELECT B'10'::bit(4), B'10'::bit(4)::int, 2::bit(4), (B'0010')::int" > padded.txt
  psql -tAc "SELECT pg_column_size(B'1'), pg_column_size(B'10101010'), pg_column_size(B'101010101'), pg_column_size(repeat('1',64)::varbit)" > sizes.txt
  cat fit.txt refused.txt padded.txt sizes.txt
```

```task
id: bits-the-operators-and-one-bit
title: The operators, and one bit at a time
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `ops.txt`: one line, pipe separated, `B'1100'` and `B'1010'` combined with and, or and exclusive or, then `B'1100'` negated, shifted left by one and shifted right by two, then `B'11'` concatenated with `B'00'`.
  - `different.txt`: one line, the count of lines saying the bit strings are of different sizes, from and-ing `B'1100'` with `B'101'`.
  - `single.txt`: one line, pipe separated, for `B'10110'`: its length, its bit length, its octet length, its count of ones, bit 0, bit 1, and the value with bit 1 set to one.
  - `ints.txt`: one line, pipe separated, `5`, `-1`, `256` and `257` each cast to `bit(8)`, then `B'101'` and `B'11111111'` as integers, then thirty-two ones as a `bit(32)` read as an integer.
folder: /home/learner/lab/more-data-types/bits-ops
setup: |
  mkdir -p /home/learner/lab/more-data-types/bits-ops
  rm -f /home/learner/lab/more-data-types/bits-ops/*.txt
hints:
  - 'Exclusive or is # in PostgreSQL.'
  - 'bit_count counts the ones, and get_bit counts positions from zero at the left.'
  - 'A negative integer needs parentheses before the cast, as in (-1)::bit(8).'
checks:
  - name: Seven operators on two values
    run: cd /home/learner/lab/more-data-types/bits-ops && test -s ops.txt && cat ops.txt
    expect: "1000|1110|0110|0011|1000|0011|1100"
  - name: The widths had to match
    run: cd /home/learner/lab/more-data-types/bits-ops && test -s different.txt && cat different.txt
    expect: "1"
  - name: Counting from the left, from zero
    run: cd /home/learner/lab/more-data-types/bits-ops && test -s single.txt && cat single.txt
    expect: "5|5|1|3|1|0|11110"
  - name: The low bits of each number
    run: cd /home/learner/lab/more-data-types/bits-ops && test -s ints.txt && cat ints.txt
    expect: "00000101|11111111|00000000|00000001|5|255|-1"
solution: |
  cd ~/lab/more-data-types/bits-ops
  psql -tAc "SELECT B'1100' & B'1010', B'1100' | B'1010', B'1100' # B'1010', ~ B'1100', B'1100' << 1, B'1100' >> 2, B'11' || B'00'" > ops.txt
  psql -tAc "SELECT B'1100' & B'101'" 2>&1 | grep -c 'different sizes' > different.txt
  psql -tAc "SELECT length(B'10110'), bit_length(B'10110'), octet_length(B'10110'), bit_count(B'10110'), get_bit(B'10110', 0), get_bit(B'10110', 1), set_bit(B'10110', 1, 1)" > single.txt
  psql -tAc "SELECT 5::bit(8), (-1)::bit(8), 256::bit(8), 257::bit(8), B'101'::int, B'11111111'::int, '11111111111111111111111111111111'::bit(32)::int" > ints.txt
  cat ops.txt different.txt single.txt ints.txt
```

```task
id: bits-the-flags-in-one-column
title: The flags in one column
goal: |
  The button below empties the working folder, drops the tables if they are there, and creates two: `perms (name text, p bit(4))` holding `ana` with `1100`, `ben` with `0110`, `cy` with `0001` and `dee` with `1111`, and `accounts (id int, p bit(4))` holding a hundred thousand rows, one in a hundred with `0100` and the rest with `1001`.

  Write four files, as bare lines with no headers:

  - `who.txt`: the names in `perms` with the second bit from the left set, one per line in order.
  - `summary.txt`: one line, pipe separated, the or, the and and the exclusive or of every value of `p` in `perms`.
  - `indexed.txt`: create an index named `accounts_admin` on `accounts (id)` holding only the rows with the second bit set. One line, the count of lines mentioning `accounts_admin` in the plan for counting those rows.
  - `scanned.txt`: one line, the count of lines mentioning a sequential scan in the plan for counting the rows of `accounts` with the first bit set.
folder: /home/learner/lab/more-data-types/bits-flags
setup: |
  mkdir -p /home/learner/lab/more-data-types/bits-flags
  rm -f /home/learner/lab/more-data-types/bits-flags/*.txt
  psql -q -c "DROP TABLE IF EXISTS perms, accounts CASCADE" \
    -c "CREATE TABLE perms (name text, p bit(4))" \
    -c "INSERT INTO perms VALUES ('ana', B'1100'), ('ben', B'0110'), ('cy', B'0001'), ('dee', B'1111')" \
    -c "CREATE TABLE accounts (id int, p bit(4))" \
    -c "INSERT INTO accounts SELECT g, CASE WHEN g % 100 = 0 THEN B'0100' ELSE B'1001' END FROM generate_series(1,100000) g" \
    -c "VACUUM ANALYZE accounts"
hints:
  - 'p & B''0100'' = B''0100'' is true exactly when the second bit is set.'
  - 'bit_or, bit_and and bit_xor are aggregates, like sum.'
  - 'A partial index takes a WHERE clause after the column list, and a query uses it only when its condition matches that clause.'
checks:
  - name: Three people hold the second flag
    run: cd /home/learner/lab/more-data-types/bits-flags && test -s who.txt && cat who.txt
    expect: |
      ana
      ben
      dee
  - name: Any, all, and an odd number
    run: cd /home/learner/lab/more-data-types/bits-flags && test -s summary.txt && cat summary.txt
    expect: "1111|0000|0100"
  - name: The rare flag reads its own index
    run: cd /home/learner/lab/more-data-types/bits-flags && test -s indexed.txt && cat indexed.txt
    expect: "1"
  - name: Any other flag reads the table
    run: cd /home/learner/lab/more-data-types/bits-flags && test -s scanned.txt && cat scanned.txt
    expect: "1"
solution: |
  cd ~/lab/more-data-types/bits-flags
  psql -tAc "SELECT name FROM perms WHERE p & B'0100' = B'0100' ORDER BY name" > who.txt
  psql -tAc "SELECT bit_or(p), bit_and(p), bit_xor(p) FROM perms" > summary.txt
  psql -q -c "CREATE INDEX accounts_admin ON accounts (id) WHERE p & B'0100' = B'0100'" -c "VACUUM ANALYZE accounts"
  psql -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM accounts WHERE p & B'0100' = B'0100'" | grep -c accounts_admin > indexed.txt
  psql -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM accounts WHERE p & B'1000' = B'1000'" | grep -c 'Seq Scan' > scanned.txt
  cat who.txt summary.txt indexed.txt scanned.txt
```
