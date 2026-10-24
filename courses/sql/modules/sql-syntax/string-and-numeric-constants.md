---
id: string-and-numeric-constants
title: Constants
summary: "Every literal value you can write in a statement, and the type it arrives as: one quote and how to put one inside it, two strings that silently become one, dollar quoting, why a backslash is only a backslash, the type a number gets and the one decimal comparison that is false, bit strings, and the typed form that puts a type name in front of a string."
minutes: 35
objectives:
  - Write a string constant containing a quote, a backslash or a tab, three different ways
  - Say what two adjacent string constants mean, and when that is a bug
  - Use dollar quoting, with and without a tag
  - Explain standard_conforming_strings, and why it is never turned off
  - Predict the type of an integer, a decimal, an exponent and a very large literal
  - Write bit string and typed constants, and read the error when a string will not fit its type
sources:
  - title: "PostgreSQL constants"
    url: https://www.postgresql.org/docs/18/sql-syntax-lexical.html#SQL-SYNTAX-CONSTANTS
  - title: "PostgreSQL numeric types"
    url: https://www.postgresql.org/docs/18/datatype-numeric.html
  - title: "SQLite literal values"
    url: https://sqlite.org/lang_expr.html#literal_values_constants_
  - title: "MySQL string literals"
    url: https://dev.mysql.com/doc/refman/8.4/en/string-literals.html
resources:
  - title: "PostgreSQL client and server configuration, standard_conforming_strings"
    url: https://www.postgresql.org/docs/18/runtime-config-compatible.html
    kind: reference
    note: "The compatibility settings, with the paragraph on why this one exists and what turning it off was for. A short history of an escape hatch nobody should need any more."
  - title: "What every computer scientist should know about floating-point arithmetic"
    url: https://docs.oracle.com/cd/E19957-01/806-3568/ncg_goldberg.html
    kind: article
    note: "The long answer to why the float comparison in this lesson is false. Long, old and still the reference; the first three pages are enough to never be surprised again."
  - title: "MySQL server SQL modes"
    url: https://dev.mysql.com/doc/refman/8.4/en/sql-mode.html
    kind: reference
    note: "The list of behaviours MySQL can be switched between, NO_BACKSLASH_ESCAPES among them. Worth knowing which ones your server has on before you port anything into it."
---

## A string is one pair of single quotes

A string constant is written between single quotes. Double quotes are for identifiers, as the last lesson showed, and there is no second string syntax to fall back on. So the first question anybody has is how to put a quote inside one, and the answer is to write it twice:

```console runnable
$ psql -c "SELECT 'it''s', length('it''s')"
 ?column? | length 
----------+--------
 it's     |      4
(1 row)
```

Four characters. The doubled quote is one quote in the value, not two, and the column has no name because the expression was not given one. Doubling is the only form the SQL standard has, which makes it the one to reach for when the statement might ever run against another engine.

## Two strings that become one

Here is a rule that exists to make long text readable and that bites people who do not know it. Two string constants separated by whitespace **containing a newline** are joined into one. On a single line, the parser refuses:

```console runnable
$ psql -c "SELECT 'one' 'two'"
ERROR:  syntax error at or near "'two'"
LINE 1: SELECT 'one' 'two'
                     ^
```

Across two lines, it does not:

```console runnable
$ printf "SELECT 'one'\n'two' AS joined;\n" > adj.sql
```

```console runnable
$ cat adj.sql
SELECT 'one'
'two' AS joined;
```

```console runnable
$ psql -f adj.sql
 joined 
--------
 onetwo
(1 row)
```

One value, `onetwo`. Nothing warned you, because nothing is wrong: this is how the standard says a long literal may be broken over lines.

Now picture a list of values in a file, one per line, and a missing comma on line 40. Two of the values silently become one, the row count comes out short by one, and there is no error anywhere. That is the bug this rule produces, and recognising it later is worth the two minutes now.

## Dollar quoting

Doubling every quote in a long piece of text is miserable to read and easy to get wrong. PostgreSQL has a second quoting form of its own for that: everything between `$$` and the next `$$` is the string, with no character inside it being special.

```console runnable
$ psql -c 'SELECT $$he said "it is fine" and it is$$ AS dollar'
             dollar             
--------------------------------
 he said "it is fine" and it is
(1 row)
```

Single quotes, double quotes and backslashes all pass through untouched. If the text itself contains `$$`, put a tag between the dollar signs and the inner pair stops mattering:

```console runnable
$ psql -c 'SELECT $tag$ an inner $$ pair survives $tag$ AS tagged'
           tagged            
-----------------------------
  an inner $$ pair survives 
(1 row)
```

The tag follows the rules for an identifier and is case sensitive, so `$body$ ... $body$` and `$func$ ... $func$` can nest inside each other. This is how function bodies are written, which is why the module on [[functions-and-procedures]] uses almost nothing else. Dollar quoting is PostgreSQL's own; neither SQLite nor MySQL has it.

## A backslash is a backslash

In PostgreSQL today, a backslash inside an ordinary string constant means a backslash. There is a setting that says so, and it has been on by default since version 9.1:

```console runnable
$ psql -c 'SHOW standard_conforming_strings'
 standard_conforming_strings 
-----------------------------
 on
(1 row)
```

So a string written with what looks like an escape sequence has two characters in it:

```console runnable
$ psql -c "SELECT '\n' AS plain, length('\n') AS len"
 plain | len 
-------+-----
 \n    |   2
(1 row)
```

When you do want an escape, ask for it with an `E` in front of the opening quote. Then the backslash sequences of C are available, and `\n` is one character:

```console runnable
$ psql -c "SELECT E'\n' = chr(10) AS same, length(E'\n') AS len, E'tab\there' AS tabbed"
 same | len |    tabbed    
------+-----+--------------
 t    |   1 | tab     here
(1 row)
```

There is a third form for Unicode code points, written with `U&` and four or six hex digits:

```console runnable
$ psql -c "SELECT U&'\0041\0042' AS unicode"
 unicode 
---------
 AB
(1 row)
```

That form is how to write a character you cannot type, and it is also a neat way to see that a character and a byte are different things. One code point above the ASCII range is one character and two bytes:

```console runnable
$ psql -tAc "SELECT length(U&'\00e9') AS chars, octet_length(U&'\00e9') AS bytes"
1|2
```

The setting can be turned off, and it is worth doing once to see what the world was like before. Both statements go in one psql invocation so that they share a session:

```console runnable
$ psql -c 'SET standard_conforming_strings = off' -c "SELECT '\n' = chr(10) AS same"
SET
WARNING:  nonstandard use of escape in a string literal
LINE 1: SELECT '\n' = chr(10) AS same
               ^
HINT:  Use the escape string syntax for escapes, e.g., E'\r\n'.
 same 
------
 t
(1 row)
```

The comparison is now true: the ordinary string interpreted the escape. The server warns every time, because this behaviour is not the standard's and because it is a security problem. An application that builds SQL by quoting user input doubles the quotes; with backslash escapes on, a backslash before the quote changes what the doubling means, and a value can escape its own string. Leave the setting alone, write `E''` when you want an escape, and the question never arises.

## What type a number gets

A numeric constant is written without quotes, and the parser decides its type from how it looks and how big it is:

```console runnable
$ psql -c 'SELECT pg_typeof(42) AS int_, pg_typeof(3.5) AS dec_, pg_typeof(4e2) AS exp_, pg_typeof(2147483648) AS big_, pg_typeof(9223372036854775808) AS huge_'
  int_   |  dec_   |  exp_   |  big_  |  huge_  
---------+---------+---------+--------+---------
 integer | numeric | numeric | bigint | numeric
(1 row)
```

Four rules in one row. A plain whole number is `integer` if it fits, `bigint` if it does not, and `numeric` if it will not fit in that either. Anything with a decimal point or an exponent is `numeric`, which is exact decimal arithmetic, and **not** a floating-point type.

That last point has one consequence worth memorising, because it is the opposite of what the same expression does in nearly every programming language:

```console runnable
$ psql -c "SELECT 0.1 + 0.2 = 0.3 AS numeric_ok, 0.1::float8 + 0.2::float8 = 0.3::float8 AS float_ok, pg_typeof(0.1) AS lit_type"
 numeric_ok | float_ok | lit_type 
------------+----------+----------
 t          | f        | numeric
(1 row)
```

In SQL, `0.1 + 0.2 = 0.3` is **true**, because the literals are decimals and the arithmetic is exact. Cast them to a binary float and the comparison goes false, exactly as it does in C or Python, because a tenth has no finite binary expansion. The lesson is not that floats are broken; it is that a decimal point in SQL gives you the exact type by default, and you get the fast inexact one only by asking. Money belongs in `numeric` for this reason, and the module on [[data-types]] has the whole argument.

Since version 16 there are three more ways to write a whole number, and a way to make a long one readable:

```console runnable
$ psql -c 'SELECT 0x1f AS hex, 0o17 AS octal, 0b1010 AS binary, 1_000_000 AS grouped'
 hex | octal | binary | grouped 
-----+-------+--------+---------
  31 |    15 |     10 | 1000000
(1 row)
```

The underscores are separators the parser throws away; the three prefixes are hexadecimal, octal and binary. All four are PostgreSQL's own rather than the standard's, so they are for statements you write by hand rather than for SQL that has to travel.

## Bit strings, and a string of bytes

A bit string constant is written with a `B` in front, and a hexadecimal one with an `X`. Both are of type `bit`, a string of bits rather than a number, and casting is what turns one into an integer:

```console runnable
$ psql -c "SELECT B'1010' AS bits, pg_typeof(B'1010') AS bit_type, B'1010'::int AS as_int, X'1FF' AS hex, X'1FF'::int AS hex_int"
 bits | bit_type | as_int |     hex      | hex_int 
------+----------+--------+--------------+---------
 1010 | bit      |     10 | 000111111111 |     511
(1 row)
```

Note what `X'1FF'` became: twelve bits, because each hex digit is four of them, and the leading zeros are part of the value. A bit string knows its length, which is the difference between it and the integer it casts to.

Bytes are a different thing again, with their own type and their own way of being printed:

```console runnable
$ psql -c "SELECT 'abc'::bytea AS b, length('abc'::bytea) AS len"
    b     | len 
----------+-----
 \x616263 |   3
(1 row)
```

Three bytes, shown as hexadecimal with a `\x` in front because that is the output format `bytea` uses.

## Writing the type in front

A string constant can be given a type by writing the type's name before it. This is not a cast applied afterwards; it is a constant of that type:

```console runnable
$ psql -c "SELECT date '2026-01-01' AS d, interval '1 day 2 hours' AS i, pg_typeof(interval '1 day') AS i_type, int4 '42' + 1 AS forty_three"
     d      |       i        |  i_type  | forty_three 
------------+----------------+----------+-------------
 2026-01-01 | 1 day 02:00:00 | interval |          43
(1 row)
```

There are three ways to say almost the same thing, and they are interchangeable for a literal:

```console runnable
$ psql -c "SELECT '42'::int + 1 AS a, CAST('42' AS int) + 1 AS b, int '42' + 1 AS c"
 a  | b  | c  
----+----+----
 43 | 43 | 43
(1 row)
```

`CAST(x AS type)` is the standard's and works on any expression. The `::` form is PostgreSQL's shorthand and also works on any expression. The `type 'string'` form works only on a string constant, which is why it reads well for dates and intervals and cannot be used on a column. The module on [[type-conversion]] is where the differences start to matter.

When the string does not fit the type, the error arrives at parse time, before any row is read, and carries a code:

```console runnable
$ psql -c '\set VERBOSITY verbose' -c "SELECT '2026-13-01'::date"
ERROR:  22008: date/time field value out of range: "2026-13-01"
LINE 1: SELECT '2026-13-01'::date
               ^
HINT:  Perhaps you need a different "DateStyle" setting.
LOCATION:  DateTimeParseError, datetime.c:4228
```

Class 22 is `data_exception`, as the lesson on reading the manual showed, and 22008 inside it is `datetime_field_overflow`. A thirteenth month is not a `DateStyle` problem whatever the hint suggests, but the hint is there because `'01-02-2026'` genuinely is one.

## The other two shells

The doubled quote works everywhere. Everything else about constants differs, and the backslash is the one that changes meaning between engines.

SQLite has no escape sequences in strings at all, so a backslash is always one character, and its `typeof` names the five storage classes it has:

```console runnable
$ sqlite3 ":memory:" "SELECT length('\n'), typeof(42), typeof(3.5), typeof('a'), typeof(x'41'), typeof(NULL)"
2|integer|real|text|blob|null
```

Its hex blob literal is written like PostgreSQL's hex bit string but means bytes, and it prints as the bytes themselves:

```console runnable
$ sqlite3 ":memory:" "SELECT x'4142', 'it''s'"
AB|it's
```

MySQL is the other way round from PostgreSQL: backslash escapes are **on** by default, in ordinary strings, with no `E` needed. The same two lengths come out as one and two:

```console runnable
$ mysql -N -B -e "SELECT length('\n'), length('\\\\n')"
1	2
```

Its behaviour is a setting too, in a list of modes the server carries:

```console runnable
$ mysql -N -B -e "SELECT @@sql_mode"
ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION
```

`NO_BACKSLASH_ESCAPES` is not in that list, which is why the first length was one. Adding it to the session makes MySQL behave the way PostgreSQL does:

```console runnable
$ mysql -N -B -e "SET sql_mode = 'NO_BACKSLASH_ESCAPES'; SELECT length('\n')"
2
```

So the portable rules for a string constant are short. Double the quote. Never put a backslash in a string and expect it to be an escape, or expect it not to be. And when the text is long or full of punctuation, use dollar quoting and accept that the statement is PostgreSQL's alone.

```quiz
id: constants-adjacent-literals
question: A file of values has a missing comma, so that one line ends with `'north'` and the next begins with `'south'`. What does PostgreSQL do?
options:
  - text: Joins them into the single value `northsouth`, with no error
    correct: true
    why: Two string constants separated by whitespace containing a newline are concatenated by the standard's own rule, so the statement is valid and the row count comes out one short.
  - text: Raises a syntax error at the second constant
    why: That is what happens when the two are on the same line; a newline between them makes it legal.
  - text: Inserts two rows, one for each value
    why: There is no comma, so there is no second value to insert.
  - text: Inserts `north` and ignores the rest of the line
    why: Nothing is ignored; both constants end up in one value.
explain: The concatenation rule exists so that a long literal can be broken over lines. The price is that a missing comma in a values list is not a syntax error, which makes it one of the quietest bugs in SQL.
```

```quiz
id: constants-decimal-exact
question: Why is `SELECT 0.1 + 0.2 = 0.3` true in PostgreSQL when the same expression is false in most programming languages?
options:
  - text: A decimal literal is `numeric`, which is exact decimal arithmetic rather than binary floating point
    correct: true
    why: The literals never become binary fractions, so there is nothing to round; casting them to float8 makes the comparison false again.
  - text: PostgreSQL rounds both sides before comparing them
    why: No rounding is applied; the values are equal exactly.
  - text: The comparison is done as text
    why: Both sides are numeric values, compared as numbers.
  - text: It is true only because the numbers are small
    why: Size is not the issue; the same comparison on float8 fails at these sizes too.
explain: A decimal point in SQL gets you the exact type by default. The inexact, faster type is available, but you have to ask for it with float4 or float8, or by casting.
```

```quiz
id: constants-backslash-engines
question: "`SELECT length('\\n')` is run on all three engines. Which answers does it give?"
options:
  - text: 2 in PostgreSQL, 2 in SQLite, 1 in MySQL
    correct: true
    why: PostgreSQL and SQLite treat the backslash as a character; MySQL interprets escape sequences in ordinary strings unless NO_BACKSLASH_ESCAPES is set.
  - text: 1 everywhere, since the sequence is a newline
    why: Only MySQL reads it that way by default.
  - text: 2 everywhere, since the standard has no escapes
    why: The standard has none, but MySQL adds them by default.
  - text: 1 in PostgreSQL and 2 in the other two
    why: PostgreSQL needs `E''` before a string for escapes to apply.
explain: This is the portability trap of string constants. A query that relies on a backslash meaning something changes its answer when it is moved, and nothing in the query looks engine-specific.
```

```mistakes
- **Assuming a backslash escapes something.** It does in MySQL, does not in PostgreSQL or SQLite, and used to in PostgreSQL before 9.1. Write `E'\n'` when you mean a newline in PostgreSQL, and never leave it to chance anywhere else.
- **Turning `standard_conforming_strings` off to make old SQL work.** It silences a problem and opens a quoting hole at the same time. Fix the SQL, or wrap the literals in `E''`.
- **Counting on a missing comma to be an error.** Two adjacent string constants over a newline are one value. If a load comes out one row short, look for the join before looking at the data.
- **Reaching for `float8` because the column holds money.** A decimal literal is already exact, and `numeric` keeps it that way. `0.1::float8 + 0.2::float8` is the only version of that sum that is wrong.
- **Expecting `X'1FF'` to be a number.** It is a twelve-bit bit string. Cast it when you want the integer 511, and remember that the leading zeros are part of the value until you do.
```

## Practice

```task
id: constants-four-bodies
title: Four strings, four ways of writing them
goal: |
  The button below creates an empty table called `notes` with an integer `id` and a text `body`, and empties the working folder.

  Insert exactly four rows, whose bodies hold these characters and nothing else:

  - id 1: `it's fine`, nine characters including one apostrophe.
  - id 2: an `a`, a backslash, an `n` and a `b`, four characters. Not a newline.
  - id 3: an `a`, a tab character, and a `b`, three characters.
  - id 4: `he said "no"`, twelve characters including the two double quotes.

  Each one needs a different trick, and the lesson has all four.

  Then write to `lengths.txt` the id and length of every row as `id|length`, one per line, in id order, with no headers.
folder: /home/learner/lab/sql-syntax/constants
setup: |
  @include shared/notes-table.sh
hints:
  - 'A quote inside a string is written twice. A backslash is already a backslash, so id 2 needs no trick at all.'
  - 'A real tab needs the escape form, `E''a\tb''`, because an ordinary string will not interpret the backslash.'
  - 'Double quotes inside a string need no escaping, but the shell around psql may; dollar quoting avoids the argument entirely.'
checks:
  - name: Four rows, with the lengths the four bodies should have
    run: psql -tAc 'SELECT count(*) FROM notes' && psql -tAc 'SELECT id, length(body) FROM notes ORDER BY id'
    expect: |
      4
      1|9
      2|4
      3|3
      4|12
  - name: The apostrophe and the double quotes are in the bodies themselves
    run: psql -tAc "SELECT body FROM notes WHERE id = 1" && psql -tAc "SELECT body FROM notes WHERE id = 4"
    expect: |
      it's fine
      he said "no"
  - name: The second character of each body is the right one, by code point
    run: psql -tAc 'SELECT id, ascii(substr(body, 2, 1)) FROM notes ORDER BY id'
    expect: |
      1|116
      2|92
      3|9
      4|101
  - name: The lengths file is what the table reports now
    run: cd /home/learner/lab/sql-syntax/constants && test -s lengths.txt && test "$(cat lengths.txt)" = "$(psql -tAc 'SELECT id, length(body) FROM notes ORDER BY id')" && cat lengths.txt
    expect: |
      1|9
      2|4
      3|3
      4|12
solution: |
  cd ~/lab/sql-syntax/constants
  psql -c "INSERT INTO notes VALUES (1, 'it''s fine')"
  psql -c "INSERT INTO notes VALUES (2, 'a\nb')"
  psql -c "INSERT INTO notes VALUES (3, E'a\tb')"
  psql -c 'INSERT INTO notes VALUES (4, $$he said "no"$$)'
  psql -c 'SELECT id, body, length(body) FROM notes ORDER BY id'
  psql -tAc 'SELECT id, length(body) FROM notes ORDER BY id' > lengths.txt
  cat lengths.txt
```

```task
id: constants-exact-and-not
title: The sum that is right and the sum that is not
goal: |
  Work in `/home/learner/lab/sql-syntax/numbers`, in your `learner` database.

  Create a table called `sums` with three columns: `kind`, text; `total`, `numeric`; and `total_f`, `float8`. Insert one row whose `kind` is `tenths` and whose two totals are both the sum of a tenth and two tenths, computed as decimal literals for `total` and as float8 for `total_f`.

  Then write three files, each one bare value:

  - `numeric.txt`: whether `total` equals three tenths.
  - `float.txt`: whether `total_f` equals three tenths as a float8.
  - `float-text.txt`: `total_f` written out as text, every digit the server has.

  Finally, write to `types.txt` the type of each of these five literals, one per line, in this order: 42, 3.5, 4e2, 2147483648, 9223372036854775808.
folder: /home/learner/lab/sql-syntax/numbers
setup: |
  mkdir -p /home/learner/lab/sql-syntax/numbers
  rm -f /home/learner/lab/sql-syntax/numbers/*.txt
  psql -q -c "DROP TABLE IF EXISTS sums"
hints:
  - 'A decimal literal is already numeric; `0.1::float8` is how you get the other one.'
  - '`pg_typeof` takes any expression, so `SELECT pg_typeof(42)` answers the first line of the types file.'
  - 'Casting a float8 to text shows the digits psql would otherwise round for display.'
checks:
  - name: The table holds one row of tenths, in both types
    run: psql -tAc "SELECT count(*) FROM sums WHERE kind = 'tenths'" && psql -tAc 'SELECT total, total_f FROM sums'
    expect: |
      1
      0.3|0.30000000000000004
  - name: The columns are the two types the task asked for
    run: psql -tAc "SELECT format_type(atttypid, atttypmod) FROM pg_attribute WHERE attrelid = 'sums'::regclass AND attname IN ('total', 'total_f') ORDER BY attname"
    expect: |
      numeric
      double precision
  - name: The exact sum is exact and the float one is not
    run: cd /home/learner/lab/sql-syntax/numbers && test "$(cat numeric.txt)" = "$(psql -tAc 'SELECT total = 0.3 FROM sums')" && test "$(cat float.txt)" = "$(psql -tAc 'SELECT total_f = 0.3::float8 FROM sums')" && cat numeric.txt float.txt
    expect: |
      t
      f
  - name: The float's digits are the ones the server holds
    run: cd /home/learner/lab/sql-syntax/numbers && test "$(cat float-text.txt)" = "$(psql -tAc 'SELECT total_f::text FROM sums')" && cat float-text.txt
    expect: "0.30000000000000004"
  - name: The five literals have the types the parser gives them
    run: cd /home/learner/lab/sql-syntax/numbers && test -s types.txt && test "$(cat types.txt)" = "$(psql -tAc 'SELECT pg_typeof(42) UNION ALL SELECT pg_typeof(3.5) UNION ALL SELECT pg_typeof(4e2) UNION ALL SELECT pg_typeof(2147483648) UNION ALL SELECT pg_typeof(9223372036854775808)')" && cat types.txt
    expect: |
      integer
      numeric
      numeric
      bigint
      numeric
solution: |
  mkdir -p ~/lab/sql-syntax/numbers
  cd ~/lab/sql-syntax/numbers
  psql -c 'CREATE TABLE sums (kind text, total numeric, total_f float8)'
  psql -c "INSERT INTO sums VALUES ('tenths', 0.1 + 0.2, 0.1::float8 + 0.2::float8)"
  psql -c 'SELECT total, total_f, total = 0.3 AS numeric_exact, total_f = 0.3::float8 AS float_exact FROM sums'
  psql -tAc 'SELECT total = 0.3 FROM sums' > numeric.txt
  psql -tAc 'SELECT total_f = 0.3::float8 FROM sums' > float.txt
  psql -tAc 'SELECT total_f::text FROM sums' > float-text.txt
  psql -tAc 'SELECT pg_typeof(42) UNION ALL SELECT pg_typeof(3.5) UNION ALL SELECT pg_typeof(4e2) UNION ALL SELECT pg_typeof(2147483648) UNION ALL SELECT pg_typeof(9223372036854775808)' > types.txt
  cat numeric.txt float.txt float-text.txt types.txt
```

```task
id: constants-backslash-three-ways
title: What a backslash means to each engine
goal: |
  Work in `/home/learner/lab/sql-syntax/backslash`. Ask each engine on this machine for the length of a string written as a backslash followed by an `n`, and record the answers as bare numbers with no headers:

  - `pg.txt`: from PostgreSQL, as an ordinary string.
  - `pg-escape.txt`: from PostgreSQL, as an escape string.
  - `sqlite.txt`: from SQLite.
  - `mysql.txt`: from MySQL, as it is configured now.
  - `mysql-standard.txt`: from MySQL, in a session that has been told not to treat backslashes as escapes.
folder: /home/learner/lab/sql-syntax/backslash
setup: |
  mkdir -p /home/learner/lab/sql-syntax/backslash
  rm -f /home/learner/lab/sql-syntax/backslash/*.txt
hints:
  - 'An escape string is an ordinary string with `E` in front of its opening quote.'
  - '`sqlite3 ":memory:"` and `mysql -N -B -e` both print a bare value with no decoration.'
  - 'MySQL takes several statements in one `-e`, separated by semicolons, and they share the session, so a SET in front of the SELECT is enough.'
checks:
  - name: PostgreSQL counts the backslash as a character, and the escape form does not
    run: cd /home/learner/lab/sql-syntax/backslash && test "$(cat pg.txt)" = "$(psql -tAc "SELECT length('\\n')")" && test "$(cat pg-escape.txt)" = "$(psql -tAc "SELECT length(E'\\n')")" && cat pg.txt pg-escape.txt
    expect: |
      2
      1
  - name: SQLite agrees with PostgreSQL's ordinary string
    run: cd /home/learner/lab/sql-syntax/backslash && test "$(cat sqlite.txt)" = "$(sqlite3 ":memory:" "SELECT length('\\n')")" && cat sqlite.txt
    expect: "2"
  - name: MySQL as configured reads the escape
    run: cd /home/learner/lab/sql-syntax/backslash && test "$(cat mysql.txt)" = "$(mysql -N -B -e "SELECT length('\\n')")" && cat mysql.txt
    expect: "1"
  - name: MySQL told to follow the standard agrees with the other two
    run: cd /home/learner/lab/sql-syntax/backslash && test "$(cat mysql-standard.txt)" = "$(mysql -N -B -e "SET sql_mode = 'NO_BACKSLASH_ESCAPES'; SELECT length('\\n')")" && cat mysql-standard.txt
    expect: "2"
solution: |
  mkdir -p ~/lab/sql-syntax/backslash
  cd ~/lab/sql-syntax/backslash
  psql -tAc "SELECT length('\n')" > pg.txt
  psql -tAc "SELECT length(E'\n')" > pg-escape.txt
  sqlite3 ":memory:" "SELECT length('\n')" > sqlite.txt
  mysql -N -B -e "SELECT length('\n')" > mysql.txt
  mysql -N -B -e "SET sql_mode = 'NO_BACKSLASH_ESCAPES'; SELECT length('\n')" > mysql-standard.txt
  cat pg.txt pg-escape.txt sqlite.txt mysql.txt mysql-standard.txt
```
