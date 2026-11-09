---
id: numeric-and-floating-point
title: Numeric and floating point
summary: "Where real and double precision lose money and numeric does not, what each one costs in bytes and in speed, the two different rounding rules they follow, and how Infinity and NaN behave in a type system where NaN equals itself."
minutes: 35
objectives:
  - Say which of the four types is exact and which three are not
  - Show the cent that goes missing in a float sum and stays in a numeric one
  - Read the precision and scale of a numeric declaration, and the error past its limit
  - Predict the rounding of a half value in numeric and in double precision
  - Store and compare Infinity and NaN, and sort a column that holds them
  - Weigh the storage and speed of numeric against the exactness it buys
sources:
  - title: "PostgreSQL arbitrary precision numbers"
    url: https://www.postgresql.org/docs/18/datatype-numeric.html#DATATYPE-NUMERIC-DECIMAL
  - title: "PostgreSQL floating-point types"
    url: https://www.postgresql.org/docs/18/datatype-numeric.html#DATATYPE-FLOAT
  - title: "PostgreSQL mathematical functions"
    url: https://www.postgresql.org/docs/18/functions-math.html
resources:
  - title: "What Every Computer Scientist Should Know About Floating-Point Arithmetic"
    url: https://docs.oracle.com/cd/E19957-01/806-3568/ncg_goldberg.html
    kind: reference
    note: "Goldberg's paper, the standard reference for why binary floating point behaves the way it does. Long, and the first two sections answer most database questions."
  - title: "IEEE 754 on Wikipedia"
    url: https://en.wikipedia.org/wiki/IEEE_754
    kind: reference
    note: "The format real and double precision implement, including the bit layout that explains where the precision runs out."
---

## Four types, one of them exact

```console runnable
$ psql -tAc "SELECT pg_typeof(1.0::real), pg_typeof(1.0::float4), pg_typeof(1.0::double precision), pg_typeof(1.0::float8), pg_typeof(1.0::decimal)"
real|real|double precision|double precision|numeric
```

Five spellings, three types. `real` and `float4` are the same four-byte binary float; `double precision` and `float8` are the same eight-byte one; `decimal` is a synonym for `numeric`, which is the only one of the three that stores decimal digits rather than binary ones.

```console runnable
$ psql -tAc "SELECT pg_column_size(1.0::real), pg_column_size(1.0::float8), pg_column_size(1.0::numeric), pg_column_size(123456789.123456::numeric), pg_column_size(1e400::numeric)"
4|8|8|16|10
```

The first two are fixed. The last three are all `numeric`, and they are 8, 16 and 10 bytes for the same type, because `numeric` is variable length: it stores four decimal digits per two bytes, plus a header. The 10-byte one is the number with 401 digits in it, which takes less room than the 15-digit one because all but the first of those digits are zeros that the format does not have to write down.

`numeric` has a practical limit of 131072 digits before the decimal point and 16383 after it, which is to say no limit you will reach. What it costs is speed: every operation is software arithmetic over an array of digits, where the two floats are one machine instruction.

## The missing cent

```console runnable
$ psql -tAc "SELECT 0.1::float8 + 0.2::float8, (0.1::float8 + 0.2::float8) = 0.3::float8, 0.1::numeric + 0.2::numeric, (0.1::numeric + 0.2::numeric) = 0.3::numeric"
0.30000000000000004|f|0.3|t
```

That is the whole lesson in one row. A tenth cannot be written exactly in binary, any more than a third can be written exactly in decimal, so `0.1::float8` is the nearest double to a tenth and the sum of two of them is not the nearest double to three tenths. The difference is small and real:

```console runnable
$ psql -tAc "SELECT (0.1::float8 + 0.2::float8) - 0.3::float8"
5.551115123125783e-17
```

Five hundredths of an attometre, and enough to make an equality test false. In a money column the error accumulates:

```console runnable
$ psql -q -c "CREATE TABLE cents (f float8, n numeric(10,2))" -c "INSERT INTO cents SELECT 0.01, 0.01 FROM generate_series(1,100)"
```

A hundred rows of one cent, stored both ways. One hundred cents is one unit:

```console runnable
$ psql -tAc "SELECT sum(f), sum(n), sum(f) = 1.0, sum(n) = 1.0 FROM cents"
1.0000000000000007|1.00|f|t
```

```console runnable
$ psql -tAc "SELECT sum(f) - 1, sum(f)::numeric(10,2) FROM cents"
6.661338147750939e-16|1.00
```

The float total is wrong by seven parts in ten thousand million million, which nobody will see on a receipt and which will fail every reconciliation that compares it against a total computed in another order. Rounding the float at the end hides it rather than fixing it: the cast prints 1.00, and the sum of a million rows rounded the same way can still be off by a cent, because the error that was accumulating is now rounded along with the value. The averages show the same split:

```console runnable
$ psql -tAc "SELECT avg(f), avg(n), pg_typeof(avg(f)), pg_typeof(avg(n)) FROM cents"
0.010000000000000007|0.01000000000000000000|double precision|numeric
```

The rule that follows from all of this is short. Money, quantities that are counted, and anything that will be compared for equality or reconciled against another system go in `numeric`. Measurements, coordinates, scientific quantities and anything that came from a sensor go in `double precision`, which is faster, smaller and exactly as accurate as the measurement was. `real` is for when you have a great many of them and four bytes each matters, and the next section is about what it costs.

## Where real runs out

```console runnable
$ psql -tAc "SELECT 16777217::real, 16777217::real = 16777216::real, 1.1::real::float8"
1.6777216e+07|t|1.100000023841858
```

A `real` has 24 bits of mantissa, so it can represent every integer up to 16777216 and then starts skipping every other one. Sixteen million and seventeen is not one of them, so it becomes sixteen million and sixteen, and compares equal to it. Those are ordinary row counts and ordinary primary keys, which is one reason not to put an identifier in a float of any width. The third value shows the same thing from the other end: widening a `real` to a `double precision` does not recover the precision it never had, it just prints more of the binary number that was actually stored.

## Precision and scale

```console runnable
$ psql -tAc "SELECT 1.23456789::numeric, 1.23456789::numeric(6,2)"
1.23456789|1.23
```

`numeric` with no parentheses stores whatever it is given, to the digit. `numeric(6,2)` means six digits in total of which two are after the point, so four digits in front, and a value that needs more raises:

```console runnable
$ psql -c "SELECT 12345.67::numeric(6,2)"
ERROR:  numeric field overflow
DETAIL:  A field with precision 6, scale 2 must round to an absolute value less than 10^4.
```

The DETAIL line does the arithmetic for you. Note what it says about scale: the value is rounded to two places first and the overflow is judged after that, so `9999.994` fits a `numeric(6,2)` and `9999.996` does not.

## Two rounding rules

```console runnable
$ psql -tAc "SELECT 1.005::numeric(10,2), 1.015::numeric(10,2), 2.675::numeric(10,2), round(2.675, 2)"
1.01|1.02|2.68|2.68
```

A `numeric` rounds a half away from zero, every time, because the digits it is rounding are the digits that were written. Those four answers are the ones a person doing it by hand would give, and in most other languages, where those literals are doubles, at least two of them come out differently: 1.005 and 2.675 are both slightly below the halfway point once they are binary, so they round down.

The floats follow the other rule:

```console runnable
$ psql -tAc "SELECT 1.5::int, round(1.5), round(2.5), round(1.5::float8), round(2.5::float8)"
2|2|3|2|2
```

Read the last two. `round(2.5)` on a `numeric` gives 3, away from zero; `round(2.5::float8)` gives 2, to the nearest even number. Round half to even is what IEEE 754 specifies and what the C library does, and it is deliberate: over many values it does not drift upwards the way half-up does. It is also surprising the first time a report disagrees with a spreadsheet. The first value is a reminder from the casting lesson that `::int` rounds rather than truncating.

## Infinity, and a NaN that equals itself

```console runnable
$ psql -tAc "SELECT 1e308::float8, 'Infinity'::float8, '-Infinity'::float8, 'NaN'::float8, 'nan'::float8"
1e+308|Infinity|-Infinity|NaN|NaN
```

The three special values are written as strings and the spelling is not case sensitive. One past the top of the range is not one of them:

```console runnable
$ psql -c "SELECT '1e400'::float8"
ERROR:  "1e400" is out of range for type double precision
LINE 1: SELECT '1e400'::float8
               ^
```

An input that cannot be represented is an error, as it was for the integers. `numeric` accepts the same special spellings, and in both types `NaN` behaves in a way that will surprise anyone who knows IEEE 754:

```console runnable
$ psql -tAc "SELECT 'Infinity'::numeric, 'NaN'::numeric, 'NaN'::numeric = 'NaN'::numeric, 'NaN'::float8 = 'NaN'::float8, 'NaN'::float8 > 1e308"
Infinity|NaN|t|t|t
```

In the standard, NaN is equal to nothing, including itself. In SQL that would make a NaN impossible to index, impossible to group by and impossible to declare unique, so Postgres defines NaN as equal to itself and greater than every other value. That gives a total order, which is what an index needs, and it puts NaN at the end:

```console runnable
$ psql -tAc "SELECT x FROM (VALUES ('NaN'::float8),(1),(2),('-Infinity')) AS t(x) ORDER BY x"
-Infinity
1
2
NaN
```

Negative infinity first, NaN last, everything else in between. Note that this is a different rule from the one for nulls, which sort last by default but are not equal to anything, and [[filtering-in-depth]] has the difference.

## How the output is printed

```console runnable
$ psql -tAc "SELECT 0.1::float8, 1.0/3.0, (1.0/3.0)::float8, 2::float8/3"
0.1|0.33333333333333333333|0.3333333333333333|0.6666666666666666
```

The first value prints as `0.1`, not as the seventeen digits that are actually stored. Since version 12 the default is to print the shortest decimal string that reads back as exactly the same binary value, which is both honest and readable. The setting that controls it is still there:

```console runnable
$ psql -tAc "SHOW extra_float_digits"
1
```

Anything above zero means shortest-round-trip. A negative value asks for fewer digits and will print two different doubles identically, which is how a dump taken with the old default could restore slightly different numbers than it saved. Note also that `1.0/3.0` in the second column is a `numeric` division, because an unadorned decimal literal is a `numeric`, and it gives twenty digits rather than an endless number: `numeric` division computes a scale from its operands rather than going on forever.

## Storage and speed

```console runnable
$ psql -q -c "CREATE TABLE bench (f float8, n numeric)" -c "INSERT INTO bench SELECT g * 1.5, g * 1.5 FROM generate_series(1,200000) g"
```

```console runnable
$ psql -tAc "SELECT pg_size_pretty(pg_total_relation_size('bench')), sum(pg_column_size(f)), sum(pg_column_size(n)) FROM bench"
9424 kB|1600000|1586648
```

Two hundred thousand rows: the float column is eight bytes each, flat, and the `numeric` column averages a shade under eight, because most of these values are short. For a column of short numbers the storage is a wash and the cost of `numeric` is entirely in the arithmetic; for a column of long ones it is both. The two columns hold the same numbers here:

```console runnable
$ psql -tAc "SELECT count(*) FROM bench WHERE f = n"
200000
```

Every row, because each value is a multiple of a half, and a half is one binary digit. Binary floating point is exact for any value whose fractional part is a sum of halves, quarters and eighths; it is tenths and hundredths, which is to say money, that it cannot write down.

## Casting between them

```console runnable
$ psql -tAc "SELECT 1.9::numeric::int, 1.9::float8::int, (-1.9)::numeric::int, 1e20::float8::numeric"
2|2|-2|100000000000000000000
```

Both rounding rules agree on 1.9, a cast to `numeric` keeps every digit a float can produce, and the integers still have their limit:

```console runnable
$ psql -c "SELECT 1e20::float8::int"
ERROR:  integer out of range
```

## The money type, briefly

```console runnable
$ psql -tAc "SELECT 1.23::money, 1.23::money + 1::money, pg_column_size(1.23::money), 1.23::money::numeric"
$1.23|$2.23|8|1.23
```

`money` is a fixed-point eight-byte integer with a scale and a symbol taken from the server's `lc_monetary` setting. It is fast and it is tempting, and it is on the project's own list of things not to use: the scale is decided by a server setting rather than by the column, so a dump restored onto a server with a different locale means something different, and it has no idea which currency it is holding. Two `numeric` columns, one for the amount and one for the currency code, say what you mean.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT 0.1 + 0.2, (0.1 + 0.2) = 0.3, typeof(0.1), 1/3, 1.0/3;"
0.3|0|real|0|0.333333333333333
```

SQLite has no exact decimal type at all: a decimal literal is a `real`, which is a double. The first column prints `0.3` because its printing rounds to fifteen digits, and the second column shows that the value is not three tenths all the same, which is a bad combination to debug. Its `1/3` is integer division, as in Postgres.

MySQL does have one, and it is the default for a decimal literal:

```console runnable
$ mysql learner -N -B -e "SELECT 0.1+0.2, 0.1+0.2 = 0.3, 0.1e0+0.2e0, 0.1e0+0.2e0 = 0.3e0, 1/3"
0.3	1	0.30000000000000004	0	0.3333
```

A plain `0.1` there is a `DECIMAL`, so the first comparison is true; writing it as `0.1e0` makes it a `DOUBLE` and the comparison is false, exactly as in Postgres. Its `1/3` is a decimal division with a scale of four, rather than the integer division the other two do.

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS mc; CREATE TABLE mc (d decimal(10,2), f double); INSERT INTO mc VALUES (0.01,0.01); SELECT d, f FROM mc; SELECT 2.675, ROUND(2.675,2), CAST(2.675 AS decimal(10,2))"
0.01	0.01
2.675	2.68	2.68
```

`DECIMAL(10,2)` is what `numeric(10,2)` is, and it rounds a half away from zero the same way.

```quiz
id: numeric-which-type-money
question: Which type should a column of money amounts have?
options:
  - text: numeric, because it stores decimal digits and its arithmetic is exact
    correct: true
  - double precision, with a round to two places when reporting
  - real, because money never needs more than seven digits
  - money, because that is what it is for
explain: Rounding a float at the end hides the accumulated error rather than removing it. The money type takes its scale and symbol from a server setting rather than from the column, and knows no currency.
```

```quiz
id: numeric-round-half
question: Why does round(2.5) give 3 while round(2.5::float8) gives 2?
options:
  - text: numeric rounds a half away from zero, and the floats follow IEEE 754, which rounds a half to the nearest even number
    correct: true
  - Because 2.5 cannot be represented as a double, so it is slightly below the half
  - Because round on a float truncates
  - Because the float version rounds to an even number of digits
explain: Two and a half is exactly representable as a double, so this is not a representation effect. Round half to even is the IEEE rule, chosen because it does not drift upwards over many values.
```

```quiz
id: numeric-nan-equality
question: Why does Postgres define NaN as equal to itself, against IEEE 754?
options:
  - text: So that the type has a total order, which an index, a GROUP BY and a unique constraint all require
    correct: true
  - Because IEEE 754 changed the rule in a later revision
  - Because numeric has no NaN and the two types must agree
  - To make NaN behave like null
explain: NaN also sorts above every other value, including Infinity. Nulls are a different rule again, sorting last by default while being equal to nothing.
```

```quiz
id: numeric-real-limit
question: What does 16777217::real come out as, and why?
options:
  - text: 16777216, because a real has 24 bits of mantissa and stops representing every integer above that
    correct: true
  - 16777217, exactly, because the value is well inside the range of a real
  - An out of range error
  - 16777218, rounded to even
explain: The range of a real goes to about 10^38; it is the precision that runs out first, at about seven decimal digits. That is a reason not to store an identifier or a row count in a float of any width.
```

```mistakes
- **A money column in double precision.** The error accumulates, and the equality test that reconciles it against another system fails.
- **Rounding a float at the end and calling it exact.** The cast hides the error; it does not remove it.
- **Expecting round half up from a float.** The floats round a half to even, so a report can disagree with a spreadsheet by a cent.
- **Expecting round half to even from a numeric.** It rounds away from zero, so the same code against the two types gives two answers.
- **Storing an identifier in a real.** Above sixteen million it stops being able to tell consecutive integers apart.
- **Assuming NaN is never equal to anything.** Here it equals itself and sorts above everything, which is what makes it indexable.
- **Reaching for the money type.** Its scale and symbol come from a server setting, and it holds no currency code.
- **Declaring numeric(n,s) too tightly.** The value is rounded to the scale first and then checked, and the overflow is an error rather than a truncation.
```

## Practice

```task
id: numeric-the-cent-test
title: A hundred cents, two ways
goal: |
  The button below empties the working folder and drops any table called `ledger`.

  - Create `ledger (f double precision, n numeric(12,2))` and insert one hundred rows in which both columns hold one cent.
  - `sums.txt`: one line, pipe separated: the sum of the float column, the sum of the numeric column, whether the float sum equals one, and whether the numeric sum equals one.
  - `drift.txt`: one line, the float sum minus one.
folder: /home/learner/lab/data-types/cents
setup: |
  mkdir -p /home/learner/lab/data-types/cents
  rm -f /home/learner/lab/data-types/cents/*.txt
  psql -q -c "DROP TABLE IF EXISTS ledger CASCADE"
hints:
  - 'generate_series(1,100) gives a hundred rows to select constants from, with no table needed.'
  - 'The unaligned tuples-only form of psql, -tAc, prints the row as bare pipe separated fields.'
  - 'An equality test prints t or f.'
checks:
  - name: The table holds a hundred rows of a cent in both types
    run: psql -tAc "SELECT count(*), count(DISTINCT f), count(DISTINCT n) FROM ledger"
    expect: "100|1|1"
  - name: The float sum is wrong and the numeric sum is right
    run: cd /home/learner/lab/data-types/cents && test -s sums.txt && cat sums.txt
    expect: "1.0000000000000007|1.00|f|t"
  - name: The drift is the size the floats make it
    run: cd /home/learner/lab/data-types/cents && test -s drift.txt && cat drift.txt
    expect: "6.661338147750939e-16"
solution: |
  cd ~/lab/data-types/cents
  psql -q -c "CREATE TABLE ledger (f double precision, n numeric(12,2))" \
    -c "INSERT INTO ledger SELECT 0.01, 0.01 FROM generate_series(1,100)"
  psql -tAc "SELECT sum(f), sum(n), sum(f) = 1.0, sum(n) = 1.0 FROM ledger" > sums.txt
  psql -tAc "SELECT sum(f) - 1 FROM ledger" > drift.txt
  cat sums.txt drift.txt
```

```task
id: numeric-the-two-roundings
title: Two rounding rules and one overflow
goal: |
  The button below empties a second folder. No table is needed.

  Write three files, as bare lines:

  - `halves.txt`: one line, pipe separated: `round(0.5)`, `round(1.5)`, `round(2.5)` and `round(3.5)` on numeric values.
  - `floats.txt`: one line, the same four roundings on double precision values.
  - `over.txt`: the first two lines of what the server says when 12345.67 is cast to `numeric(6,2)`.
folder: /home/learner/lab/data-types/rounding
setup: |
  mkdir -p /home/learner/lab/data-types/rounding
  rm -f /home/learner/lab/data-types/rounding/*.txt
hints:
  - 'A decimal literal with no cast is a numeric; adding ::float8 makes it a double precision.'
  - 'The two rules differ on the halves, so the two files will not hold the same four numbers.'
  - 'The error has a DETAIL line under it, and both go to standard error.'
checks:
  - name: A numeric rounds a half away from zero
    run: cd /home/learner/lab/data-types/rounding && test -s halves.txt && cat halves.txt
    expect: "1|2|3|4"
  - name: A double precision rounds a half to even
    run: cd /home/learner/lab/data-types/rounding && test -s floats.txt && cat floats.txt
    expect: "0|2|2|4"
  - name: The overflow names the precision and scale that could not hold it
    run: cd /home/learner/lab/data-types/rounding && test -s over.txt && head -2 over.txt
    expect: |
      ERROR:  numeric field overflow
      DETAIL:  A field with precision 6, scale 2 must round to an absolute value less than 10^4.
solution: |
  cd ~/lab/data-types/rounding
  psql -tAc "SELECT round(0.5), round(1.5), round(2.5), round(3.5)" > halves.txt
  psql -tAc "SELECT round(0.5::float8), round(1.5::float8), round(2.5::float8), round(3.5::float8)" > floats.txt
  psql -c "SELECT 12345.67::numeric(6,2)" > over.txt 2>&1
  cat halves.txt floats.txt over.txt
```

```task
id: numeric-the-special-values
title: Infinity, NaN and the order they sort in
goal: |
  The button below empties a third folder and drops any table called `obs`.

  - Create `obs (id int, v double precision)` and insert five rows: 1 with NaN, 2 with 1.5, 3 with Infinity, 4 with -Infinity and 5 with 0.
  - `sorted.txt`: the `id|v` of every row, ordered by `v` ascending.
  - `eq.txt`: one line, pipe separated: whether NaN equals NaN, whether NaN is greater than Infinity, and how many rows have a `v` greater than 1.5.
  - `range.txt`: the first line of what the server says when the string `1e400` is cast to `double precision`.
folder: /home/learner/lab/data-types/specials
setup: |
  mkdir -p /home/learner/lab/data-types/specials
  rm -f /home/learner/lab/data-types/specials/*.txt
  psql -q -c "DROP TABLE IF EXISTS obs CASCADE"
hints:
  - 'The three special values are written as strings and cast, and the spelling is not case sensitive.'
  - 'Here NaN is equal to itself and sorts above every other value, so it is both the largest and a legal index entry.'
  - 'A number too large for the type is an error, not an infinity.'
checks:
  - name: NaN sorts last and negative infinity first
    run: cd /home/learner/lab/data-types/specials && test -s sorted.txt && test "$(cat sorted.txt)" = "$(psql -tAc "SELECT id, v FROM obs ORDER BY v")" && cat sorted.txt
    expect: |
      4|-Infinity
      5|0
      2|1.5
      3|Infinity
      1|NaN
  - name: NaN equals itself and outranks infinity
    run: cd /home/learner/lab/data-types/specials && test -s eq.txt && cat eq.txt
    expect: "t|t|2"
  - name: Out of range is an error rather than an infinity
    run: cd /home/learner/lab/data-types/specials && test -s range.txt && head -1 range.txt
    expect: 'ERROR:  "1e400" is out of range for type double precision'
solution: |
  cd ~/lab/data-types/specials
  psql -q -c "CREATE TABLE obs (id int, v double precision)" \
    -c "INSERT INTO obs VALUES (1,'NaN'),(2,1.5),(3,'Infinity'),(4,'-Infinity'),(5,0)"
  psql -tAc "SELECT id, v FROM obs ORDER BY v" > sorted.txt
  psql -tAc "SELECT 'NaN'::float8 = 'NaN'::float8, 'NaN'::float8 > 'Infinity'::float8, (SELECT count(*) FROM obs WHERE v > 1.5)" > eq.txt
  psql -c "SELECT '1e400'::float8" > range.txt 2>&1
  cat sorted.txt eq.txt range.txt
```
