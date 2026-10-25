---
id: money-and-why-numeric-wins
title: "Money, and why numeric wins"
summary: "A type that is a count of cents in eight bytes, a symbol and a scale borrowed from the server's locale, an input parser that reads a European twelve euros as twelve hundred dollars, division that truncates or rounds depending on what it divides by, and the numeric column with a currency beside it that does the job properly."
minutes: 30
objectives:
  - Say what a money value is underneath, and what its range is
  - Explain where its symbol, separators and scale come from, and why the C locale prints dollars
  - Predict how money input rounds, and how a comma in the input is read
  - Tell apart the ways money arithmetic rounds, by the type of the other operand
  - Name the operators and aggregates money lacks, and go through numeric to get them
  - Read what a dump of a money column holds, and convert the column to numeric
  - Store an amount as numeric with a currency code, and split it without losing a cent
sources:
  - title: "PostgreSQL monetary types"
    url: https://www.postgresql.org/docs/18/datatype-money.html
  - title: "PostgreSQL numeric types"
    url: https://www.postgresql.org/docs/18/datatype-numeric.html
  - title: "PostgreSQL client connection defaults"
    url: https://www.postgresql.org/docs/18/runtime-config-client.html
resources:
  - title: "Don't Do This"
    url: https://wiki.postgresql.org/wiki/Don%27t_Do_This
    kind: reference
    note: "The PostgreSQL wiki's list of features to avoid, money among them, with the reasons."
  - title: "MySQL fixed-point types"
    url: https://dev.mysql.com/doc/refman/8.4/en/fixed-point-types.html
    kind: reference
    note: "DECIMAL, the exact type MySQL offers where PostgreSQL has both numeric and money."
---

## A count of cents in eight bytes

```console runnable
$ psql -tAc "SELECT 12.34::money, pg_typeof(12.34::money), pg_column_size(12.34::money), typlen FROM pg_type WHERE typname = 'money'"
$12.34|money|8|8
```

A `money` value is a 64-bit integer, the same eight bytes as a `bigint`, holding a count of the currency's smallest unit: this one is 1234 hundredths. The fixed size and the integer arithmetic make it fast, and exact for addition, which is most of its appeal.

```console runnable
$ psql -tAc "SELECT '\$1,234.56'::money, '1234.56'::money, '-\$1.00'::money, '(1.00)'::money, ' 7 '::money"
$1,234.56|$1,234.56|-$1.00|-$1.00|$7.00
```

The input is forgiving. The currency symbol and the thousands separators are optional, spaces around the number are skipped, and a value in parentheses is negative, the way accounts write a loss. The output always has the symbol and the separators. The backslash before each dollar sign in the command is for the shell, which would otherwise read `$1` inside the double quotes as one of its own variables.

```console runnable
$ psql -tAc "SELECT '12.345'::money, '12.344'::money, '-0.005'::money, 12.345::money"
$12.35|$12.34|-$0.01|$12.35
```

More digits than the scale are rounded to the nearest cent, a half away from zero, whether the value arrives as text or as a `numeric` cast to money.

```console runnable
$ psql -tAc "SELECT '92233720368547758.07'::money, '-92233720368547758.08'::money"
$92,233,720,368,547,758.07|-$92,233,720,368,547,758.08

$ psql -tAc "SELECT '92233720368547758.08'::money"
ERROR:  value "92233720368547758.08" is out of range for type money
LINE 1: SELECT '92233720368547758.08'::money
               ^

$ psql -tAc "SELECT '92233720368547758.07'::money + '0.01'::money"
ERROR:  money out of range
```

The limits are a `bigint`'s, 2^63 - 1 and -2^63, counted in cents. Going past them is an error, on input and in arithmetic, and never a silent wrap.

## Where the dollar sign comes from

```console runnable
$ psql -tAc "SHOW lc_monetary"
C.UTF-8

$ LC_ALL=C.UTF-8 locale -k currency_symbol frac_digits mon_decimal_point mon_thousands_sep
currency_symbol=""
frac_digits=-1
mon_decimal_point=""
mon_thousands_sep=""
```

How a money value is written, and how many of its digits come after the point, is decided by the `lc_monetary` setting, a locale name, which the server reads its currency conventions from. `locale -k` prints those conventions as the operating system defines them, and the C locale defines none: no symbol, no separators, and a `frac_digits` of -1, which means not specified. PostgreSQL then uses its own defaults, a dollar sign, two digits, a point and a comma. The dollar sign in this sandbox says nothing about what the amounts are. It is what PostgreSQL prints when the locale names no currency.

```console runnable
$ locale -a
C
C.utf8
POSIX

$ psql -c "SET lc_monetary = 'de_DE.UTF-8'"
ERROR:  invalid value for parameter "lc_monetary": "de_DE.UTF-8"
```

The setting accepts only locales installed on the server's machine, and this one has only the C locales. On a server that has others, any session may change the setting, and the same stored values then print with that locale's symbol and separators. The scale moves with them. A value is stored as a count of the smallest unit, and the locale decides how many digits of that count are fractional, so a column written under a two-digit locale and read under one whose currency has no minor unit, as the yen has none, shows every amount a hundred times larger, without an error.

```console runnable
$ psql -tAc "SELECT '12,34'::money, '1,2,3'::money"
$1,234.00|$123.00

$ psql -tAc "SELECT '1.234,56'::money"
ERROR:  invalid input syntax for type money: "1.234,56"
LINE 1: SELECT '1.234,56'::money
               ^
```

The input follows the locale too, and it skips the thousands separator wherever it appears. So `12,34`, which is how much of Europe writes twelve and thirty-four hundredths, is read here as one thousand two hundred and thirty-four, and `1,2,3` as a hundred and twenty-three. The full European form is refused only because it has a comma after the point.

## Arithmetic that rounds three ways

```console runnable
$ psql -tAc "SELECT '10'::money * 3, '10'::money / 3, '2'::money / 3, '-2'::money / 3"
$30.00|$3.33|$0.66|-$0.66
```

Dividing by an integer divides the count of cents as integers, which truncates toward zero. Two dollars in three parts is 66 cents each, and the two thirds of a cent left in each part are dropped, not rounded.

```console runnable
$ psql -tAc "SELECT '2'::money / 3, '2'::money / 3.0, '10'::money / '3'::money"
$0.66|$0.67|3.3333333333333335

$ psql -tAc "SELECT oprleft::regtype, oprright::regtype, oprresult::regtype FROM pg_operator WHERE oprname = '/' AND oprleft = 'money'::regtype ORDER BY oprright::regtype::text"
money|bigint|money
money|double precision|money
money|integer|money
money|money|double precision
money|real|money
money|smallint|money
```

Change 3 to 3.0 and the answer becomes 67 cents. The catalog shows why: money can be divided by each integer type, by `real` and `double precision`, and by money, but not by `numeric`. A `3.0` is a `numeric`, so it is converted to `double precision`, the division is done in floating point, and the result is rounded to a cent. Dividing one amount by another gives a `double precision` ratio rather than money.

```console runnable
$ psql -tAc "SELECT '1.00'::money * 0.125, '1.00'::money * 0.375, round(0.125, 2), round(0.375, 2)"
$0.12|$0.38|0.13|0.38
```

Multiplication goes through floating point the same way, and it rounds a half to the even neighbour, the rule `float8` follows in [[data-types]]. A dollar times an eighth is twelve and a half cents, exactly, since an eighth is exact in binary, and it rounds down to the even 12. Three eighths is thirty-seven and a half, and it rounds up to the even 38. `round` on a `numeric` takes both halves away from zero. So one type has three rounding rules: truncation for an integer divisor, half to even for anything that goes through a float, and half away from zero on input.

## What it cannot do

```console runnable
$ psql -tAc "SELECT '1'::money + 1"
ERROR:  operator does not exist: money + integer
LINE 1: SELECT '1'::money + 1
                          ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.

$ psql -tAc "SELECT '1.10'::money = 1.1"
ERROR:  operator does not exist: money = numeric
LINE 1: SELECT '1.10'::money = 1.1
                             ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.

$ psql -tAc "SELECT avg(v) FROM (VALUES ('1.10'::money), ('2.20'::money)) t(v)"
ERROR:  function avg(money) does not exist
LINE 1: SELECT avg(v) FROM (VALUES ('1.10'::money), ('2.20'::money))...
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

Money adds only to money, compares only with money, and has no average. Each of these needs the other side cast to money, or the money cast to `numeric`.

```console runnable
$ psql -tAc "SELECT sum(v), min(v), max(v), avg(v::numeric)::money FROM (VALUES ('1.10'::money), ('2.20'::money), ('2.20'::money)) t(v)"
$5.50|$1.10|$2.20|$1.83
```

`sum`, `min` and `max` exist. The average is computed in `numeric` and cast back, which rounds 1.8333 to a cent.

## Casts in and out

```console runnable
$ psql -tAc "SELECT castsource::regtype, casttarget::regtype, castcontext FROM pg_cast WHERE castsource = 'money'::regtype OR casttarget = 'money'::regtype ORDER BY 1, 2"
bigint|money|a
integer|money|a
money|numeric|a
numeric|money|a
```

There are four casts, all marked `a` for assignment: an `INSERT` or an `UPDATE` applies them without being asked, and an expression applies them when they are written with `::`. There is no cast between money and the floating-point types, in either direction, and none from money to an integer.

```console runnable
$ psql -tAc "SELECT 1.5::float8::money"
ERROR:  cannot cast type double precision to money
LINE 1: SELECT 1.5::float8::money
                          ^

$ psql -tAc "SELECT 1.5::float8::numeric::money, '12.34'::money::numeric::float8"
$1.50|12.34
```

The way across is through `numeric`, and money to `numeric` loses nothing, which is what the documentation recommends: convert to `numeric` first, and from there to anything else.

```console runnable
$ psql -tAc "SELECT '12.34'::money::text, cash_words('1234.56'::money)"
$12.34|One thousand two hundred thirty four dollars and fifty six cents
```

The text form is the display form, symbol and separators included. `cash_words`, which spells an amount out for a cheque, always says dollars and cents, in English, whatever the locale.

## What a dump holds

```console runnable
$ psql -q -c "CREATE TABLE prices (id int, amount money)" -c "INSERT INTO prices VALUES (1, 1234.56), (2, 0.5)"

$ psql -c "COPY prices TO STDOUT"
1	$1,234.56
2	$0.50

$ psql -c "COPY prices TO STDOUT (FORMAT csv)"
1,"$1,234.56"
2,$0.50

$ pg_dump -t prices --data-only | grep -A3 '^COPY'
COPY public.prices (id, amount) FROM stdin;
1	$1,234.56
2	$0.50
\.
```

The insert gives numbers, and the assignment cast turns them into money. What comes out, from `COPY` and in a dump, is the display form: the symbol, the separators, and two digits because this locale has two. The CSV quotes the larger amount because of its comma. Loading that text back reads it with the `lc_monetary` of the server doing the loading, so the documentation's advice is to make sure the setting matches before restoring a dump that holds money. Any other program reading the file has to strip the symbol and the separators first.

## Converting the column

```console runnable
$ psql -c "ALTER TABLE prices ALTER COLUMN amount TYPE numeric(12,2)"
ALTER TABLE

$ psql -tAc "SELECT id, amount, pg_typeof(amount) FROM prices ORDER BY id"
1|1234.56|numeric
2|0.50|numeric
```

The assignment cast is enough for `ALTER COLUMN ... TYPE`, so no `USING` clause is needed, and the conversion is exact: the count of cents becomes a decimal with two places. Every row is rewritten and the table is locked while that happens, so on a large table it is a change to plan.

## The column to use instead

```console runnable
$ psql -q -c "CREATE TABLE payments (id int, amount numeric(12,2) NOT NULL, currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}\$'))" -c "INSERT INTO payments VALUES (1, 19.99, 'EUR'), (2, 5.01, 'EUR'), (3, 100, 'USD'), (4, 0.10, 'USD'), (5, 0.20, 'USD')"

$ psql -tAc "SELECT currency, sum(amount), count(*) FROM payments GROUP BY currency ORDER BY currency"
EUR|25.00|2
USD|100.30|3
```

An amount in `numeric(12,2)` with a three-letter currency code beside it. The scale is in the column definition rather than in a server setting, the currency is stored with each amount, and a total is per currency, which is the only kind of total that means anything. Ten cents and twenty cents add up to thirty, exactly.

```console runnable
$ psql -c "INSERT INTO payments VALUES (6, 1, 'usd')"
ERROR:  new row for relation "payments" violates check constraint "payments_currency_check"
DETAIL:  Failing row contains (6, 1.00, usd).

$ psql -c "INSERT INTO payments VALUES (7, 12345678901, 'USD')"
ERROR:  numeric field overflow
DETAIL:  A field with precision 12, scale 2 must round to an absolute value less than 10^10.

$ psql -c "INSERT INTO payments VALUES (8, 1.005, 'USD')"
INSERT 0 1

$ psql -tAc "SELECT amount FROM payments WHERE id = 8"
1.01
```

The check keeps the code to three capitals, the form ISO 4217 uses. The precision caps the amount at ten digits before the point, and an amount over that is refused. A third decimal place is rounded on the way in, half away from zero. Two places suit most currencies but not all of them: a few have three minor digits, the Kuwaiti and Bahraini dinars among them, and some have none, like the yen. A table that holds every currency gives the column three places and rounds each amount to its own currency's.

```console runnable
$ psql -tAc "SELECT avg(amount), round(avg(amount), 2) FROM payments WHERE currency = 'USD'"
25.3275000000000000|25.33

$ psql -tAc "SELECT 19.99 * 1.0834, round(19.99 * 1.0834, 2)"
21.657166|21.66
```

An average keeps the digits it needs, sixteen after the point here, and rounding it to the currency's two places is a separate, deliberate step. Converting at an exchange rate keeps every digit of the product, six places, the sum of the two scales. The rounding happens once, at the end. Rounding the rate first, or each step of a longer calculation, is how cents go missing.

## Splitting an amount without losing a cent

```console runnable
$ psql -tAc "SELECT round(100.00 / 3, 2), round(100.00 / 3, 2) * 3"
33.33|99.99
```

A hundred split three ways and rounded per share leaves a cent unaccounted for. The fix is to work in cents and hand out what is left over:

```console runnable
$ psql -tAc "SELECT n, (10000 / 3 + (n <= 10000 % 3)::int) * 0.01 FROM generate_series(1, 3) n"
1|33.34
2|33.33
3|33.33

$ psql -tAc "SELECT sum((10000 / 3 + (n <= 10000 % 3)::int) * 0.01) FROM generate_series(1, 3) n"
100.00
```

10000 cents divided by 3 is 3333, as integers, with 1 left over, and the first share takes the extra cent. `n <= 10000 % 3` is true for as many shares as there are cents left over, and a boolean cast to an integer is 1 or 0. Multiplying by 0.01 turns cents back into an amount with two places. The shares add up to the total, which is the one property a split must have.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT typeof(12.34), 0.1 + 0.2, 0.1 + 0.2 = 0.3, 1234 / 100, 1234 / 100.0;"
real|0.3|0|12|12.34
```

SQLite has neither a money type nor a decimal one, and 12.34 is a double. The sum prints as 0.3, rounded to fifteen digits for display, and compares unequal to 0.3: the same float error, behind a tidier print. Integer division truncates, as in PostgreSQL.

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE p (cents integer); INSERT INTO p VALUES (1999), (501); SELECT sum(cents), printf('%d.%02d', sum(cents) / 100, sum(cents) % 100) FROM p;"
2500|25.00

$ sqlite3 ":memory:" "CREATE TABLE q (amount money); INSERT INTO q VALUES (12.34), ('12.34'), ('\$12.34'); SELECT amount, typeof(amount) FROM q;"
12.34|real
12.34|real
$12.34|text
```

The usual answer in SQLite is an integer count of cents, formatted on the way out. A column declared `money` is accepted, since SQLite takes any type name, and the name gives it numeric affinity: the number and the numeric text become doubles, and the text with a dollar sign stays text.

```console runnable
$ mysql learner -N -B -e "CREATE TABLE mm (a money)"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'money)' at line 1

$ mysql learner -N -B -e "SELECT CAST(10 AS DECIMAL(12,2)) / 3, @@div_precision_increment, ROUND(100.00 / 3, 2) * 3, FORMAT(1234.56, 2), FORMAT(1234.56, 2, 'de_DE')"
3.333333	4	99.99	1,234.56	1.234,56
```

MySQL has no money type, and `DECIMAL` is its exact type. A division adds `div_precision_increment` digits, four by default, to the scale of the dividend, which is why ten divided by three has six places. The cent lost by rounding each share is lost here as well. Formatting is a function rather than a property of the type: `FORMAT` takes a locale as its third argument, so the stored value stays a number and only the output changes.

```quiz
id: money-divide-by-integer
question: What does SELECT '2'::money / 3 return, and why?
options:
  - text: $0.66, because dividing by an integer divides the count of cents as integers, which truncates
    correct: true
  - $0.67, because money always rounds to the nearest cent
  - 0.6666666666666666, because dividing money gives a double precision
  - An error, because money cannot be divided by an integer
explain: Dividing by 3.0 instead gives $0.67, since a numeric divisor becomes a double precision and the result is rounded. Only money divided by money gives a double precision.
```

```quiz
id: money-dollar-sign
question: Why do money values print with a dollar sign in this sandbox?
options:
  - text: The C locale in lc_monetary names no currency symbol, and PostgreSQL then uses its own default
    correct: true
  - Because money always holds US dollars
  - Because the server was installed with a US English locale
  - Because the column was declared with a currency
explain: locale -k shows the C locale's currency_symbol as empty and its frac_digits as unspecified. Under another locale the same stored values print with that locale's symbol and number of fraction digits.
```

```quiz
id: money-comma-input
question: With lc_monetary set to the C locale, what does '12,34'::money give?
options:
  - text: $1,234.00, because the comma is the thousands separator and is skipped wherever it appears
    correct: true
  - $12.34, because the comma is read as a decimal point
  - An error, because the comma is in the wrong place
  - $12.00, because the input stops at the comma
explain: Money input follows the locale, so an amount written with a decimal comma is read as a much larger number with no error. A numeric refuses the comma outright.
```

```quiz
id: money-instead
question: Which definition stores amounts exactly and says what they are?
options:
  - text: An amount numeric(12,2) and a currency text column checked against three capital letters
    correct: true
  - An amount money column, since it is exact and fast
  - An amount double precision column, rounded on output
  - An amount text column, formatted the way the locale writes it
explain: numeric keeps the scale in the schema and rounds a half away from zero, and the currency column keeps each amount's meaning beside it, so totals are grouped by it.
```

```mistakes
- **Using money for amounts.** Its scale and symbol come from lc_monetary, it holds no currency code, and its text form changes with the locale.
- **Trusting the dollar sign.** Under the C locale it is PostgreSQL's default, not the currency of the data.
- **Accepting a decimal comma.** Where the comma is the thousands separator, 12,34 is read as 1234.
- **Dividing by an integer and expecting rounding.** Money divided by an integer truncates; divided by 3.0 it rounds.
- **Expecting half-up rounding from a product.** Money times a rate goes through a double and rounds a half to even.
- **Averaging money directly.** There is no avg(money); cast to numeric and back.
- **Rounding each share of a split.** The shares stop adding up to the total; split in cents and hand out the remainder.
- **Rounding before the last step.** Keep every digit of a product until the final round to the currency's places.
- **Adding up amounts in different currencies.** Group by the currency code.
- **Restoring a money dump onto a server with another lc_monetary.** The text is read with the new locale's rules.
```

## Practice

```task
id: money-the-count-of-cents
title: The count of cents
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `forms.txt`: one line, pipe separated, `$1,234.56`, `(1.00)`, `12.345` and `-0.005`, each cast to money.
  - `comma.txt`: one line, `12,34` cast to money.
  - `range.txt`: one line, the count of lines saying the value is out of range, from casting `92233720368547758.08` to money.
  - `casts.txt`: one line, pipe separated, `5.678` as a numeric cast to money, `12.34` as money cast to numeric, and `1.5` as a double precision cast to money by way of numeric.
folder: /home/learner/lab/more-data-types/money-cents
setup: |
  mkdir -p /home/learner/lab/more-data-types/money-cents
  rm -f /home/learner/lab/more-data-types/money-cents/*.txt
hints:
  - 'Inside double quotes the shell reads $1 as a variable, so write the dollar sign as \$.'
  - 'Send the standard error of psql into the pipeline with 2>&1 before counting what it printed.'
  - 'There is no cast from double precision to money; cast to numeric on the way.'
checks:
  - name: Four inputs, as money
    run: cd /home/learner/lab/more-data-types/money-cents && test -s forms.txt && cat forms.txt
    expect: "$1,234.56|-$1.00|$12.35|-$0.01"
  - name: The comma was skipped
    run: cd /home/learner/lab/more-data-types/money-cents && test -s comma.txt && cat comma.txt
    expect: "$1,234.00"
  - name: One past the largest value
    run: cd /home/learner/lab/more-data-types/money-cents && test -s range.txt && cat range.txt
    expect: "1"
  - name: Across the types by way of numeric
    run: cd /home/learner/lab/more-data-types/money-cents && test -s casts.txt && cat casts.txt
    expect: "$5.68|12.34|$1.50"
solution: |
  cd ~/lab/more-data-types/money-cents
  psql -tAc "SELECT '\$1,234.56'::money, '(1.00)'::money, '12.345'::money, '-0.005'::money" > forms.txt
  psql -tAc "SELECT '12,34'::money" > comma.txt
  psql -tAc "SELECT '92233720368547758.08'::money" 2>&1 | grep -c 'out of range' > range.txt
  psql -tAc "SELECT 5.678::numeric::money, '12.34'::money::numeric, 1.5::float8::numeric::money" > casts.txt
  cat forms.txt comma.txt range.txt casts.txt
```

```task
id: money-three-ways-to-round
title: Three ways to round
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `divide.txt`: one line, pipe separated, `2` as money divided by the integer 3, the same divided by `3.0`, and `10` as money divided by `3` as money.
  - `half.txt`: one line, pipe separated, `1.00` as money times `0.125` and times `0.375`, then `round` of `0.125` and of `0.375` to two places.
  - `missing.txt`: one line, the count of lines saying a function does not exist, from taking `avg` of the money values `1.10` and `2.20`.
  - `average.txt`: one line, the average of the money values `1.10`, `2.20` and `2.20`, computed in numeric and cast back to money.
folder: /home/learner/lab/more-data-types/money-round
setup: |
  mkdir -p /home/learner/lab/more-data-types/money-round
  rm -f /home/learner/lab/more-data-types/money-round/*.txt
hints:
  - 'A literal such as 3.0 is numeric, and money has no division by numeric, so it becomes double precision.'
  - 'A VALUES list in FROM with an alias such as t(v) gives a column to aggregate.'
  - 'Cast the money column to numeric inside avg, and the result back to money.'
checks:
  - name: Truncated, rounded, and a ratio
    run: cd /home/learner/lab/more-data-types/money-round && test -s divide.txt && cat divide.txt
    expect: "$0.66|$0.67|3.3333333333333335"
  - name: Half to even, then half away from zero
    run: cd /home/learner/lab/more-data-types/money-round && test -s half.txt && cat half.txt
    expect: "$0.12|$0.38|0.13|0.38"
  - name: No average for money
    run: cd /home/learner/lab/more-data-types/money-round && test -s missing.txt && cat missing.txt
    expect: "1"
  - name: The average, by way of numeric
    run: cd /home/learner/lab/more-data-types/money-round && test -s average.txt && cat average.txt
    expect: "$1.83"
solution: |
  cd ~/lab/more-data-types/money-round
  psql -tAc "SELECT '2'::money / 3, '2'::money / 3.0, '10'::money / '3'::money" > divide.txt
  psql -tAc "SELECT '1.00'::money * 0.125, '1.00'::money * 0.375, round(0.125, 2), round(0.375, 2)" > half.txt
  psql -tAc "SELECT avg(v) FROM (VALUES ('1.10'::money), ('2.20'::money)) t(v)" 2>&1 | grep -c 'does not exist' > missing.txt
  psql -tAc "SELECT avg(v::numeric)::money FROM (VALUES ('1.10'::money), ('2.20'::money), ('2.20'::money)) t(v)" > average.txt
  cat divide.txt half.txt missing.txt average.txt
```

```task
id: money-numeric-and-a-currency
title: Numeric, and a currency
goal: |
  The button below empties the working folder, drops the tables if they are there, and creates two. `prices (id int, amount money)` holds the amounts 1234.56 and 0.50. `payments (id int, amount numeric(12,2), currency text)` holds 19.99 and 5.01 in `EUR`, and 100, 0.10 and 0.20 in `USD`.

  Write four files, as bare lines with no headers:

  - `dump.txt`: the `prices` table as it was set up, copied to standard output in CSV format.
  - `converted.txt`: after changing the type of `prices.amount` to `numeric(12,2)`, every row of `prices` in id order, pipe separated.
  - `totals.txt`: one line per currency in order, pipe separated, the currency, the sum of its amounts and the number of payments.
  - `split.txt`: 100.00 split into three shares that add up to it exactly, one line per share, pipe separated, the share number and its amount, with the first share taking the leftover cent.
folder: /home/learner/lab/more-data-types/money-numeric
setup: |
  mkdir -p /home/learner/lab/more-data-types/money-numeric
  rm -f /home/learner/lab/more-data-types/money-numeric/*.txt
  psql -q -c "DROP TABLE IF EXISTS prices, payments CASCADE" \
    -c "CREATE TABLE prices (id int, amount money)" \
    -c "INSERT INTO prices VALUES (1, 1234.56), (2, 0.50)" \
    -c "CREATE TABLE payments (id int, amount numeric(12,2) NOT NULL, currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}\$'))" \
    -c "INSERT INTO payments VALUES (1, 19.99, 'EUR'), (2, 5.01, 'EUR'), (3, 100, 'USD'), (4, 0.10, 'USD'), (5, 0.20, 'USD')"
hints:
  - 'COPY with TO STDOUT and the option (FORMAT csv) prints the table without psql formatting it.'
  - 'Money to numeric is an assignment cast, so ALTER COLUMN ... TYPE needs no USING clause.'
  - 'Work in cents: 10000 / 3 as integers, plus one for the first 10000 % 3 shares, times 0.01.'
checks:
  - name: The dump holds the display form
    run: cd /home/learner/lab/more-data-types/money-numeric && test -s dump.txt && cat dump.txt
    expect: |
      1,"$1,234.56"
      2,$0.50
  - name: The same amounts, now numeric
    run: cd /home/learner/lab/more-data-types/money-numeric && test -s converted.txt && cat converted.txt
    expect: |
      1|1234.56
      2|0.50
  - name: A total per currency
    run: cd /home/learner/lab/more-data-types/money-numeric && test -s totals.txt && cat totals.txt
    expect: |
      EUR|25.00|2
      USD|100.30|3
  - name: Three shares that add up
    run: cd /home/learner/lab/more-data-types/money-numeric && test -s split.txt && cat split.txt
    expect: |
      1|33.34
      2|33.33
      3|33.33
solution: |
  cd ~/lab/more-data-types/money-numeric
  psql -c "COPY prices TO STDOUT (FORMAT csv)" > dump.txt
  psql -c "ALTER TABLE prices ALTER COLUMN amount TYPE numeric(12,2)"
  psql -tAc "SELECT * FROM prices ORDER BY id" > converted.txt
  psql -tAc "SELECT currency, sum(amount), count(*) FROM payments GROUP BY currency ORDER BY currency" > totals.txt
  psql -tAc "SELECT n, (10000 / 3 + (n <= 10000 % 3)::int) * 0.01 FROM generate_series(1, 3) n" > split.txt
  cat dump.txt converted.txt totals.txt split.txt
```
