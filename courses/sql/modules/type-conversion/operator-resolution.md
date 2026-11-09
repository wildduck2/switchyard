---
id: operator-resolution
title: "Operator resolution"
summary: "How PostgreSQL picks one operator out of the dozens that share a name: the exact match it looks for first and the guess it makes about a literal with no type, the cuts it makes when there is none, the preference for double precision and for text, the date arithmetic that cannot be decided, an operator of your own joining the candidates, and the two errors that say whether nothing matched or too much did."
minutes: 30
objectives:
  - List the candidates for an operator with \do and pg_operator
  - Predict the operator chosen when an exact match exists, including the guess made for an unknown literal
  - Apply the best-match steps to a call with no exact match, and say where the preferred type decides
  - Explain why '10' > '9' is false and why current_date + '1 day' cannot be resolved
  - Add an operator and predict which expressions it takes over and which it does not
  - Tell operator does not exist from operator is not unique, and fix each with a cast
  - Compare how SQLite and MySQL treat the same operators
sources:
  - title: "PostgreSQL operator type resolution"
    url: https://www.postgresql.org/docs/18/typeconv-oper.html
  - title: "PostgreSQL pg_operator"
    url: https://www.postgresql.org/docs/18/catalog-pg-operator.html
  - title: "PostgreSQL CREATE OPERATOR"
    url: https://www.postgresql.org/docs/18/sql-createoperator.html
resources:
  - title: "PostgreSQL mathematical operators"
    url: https://www.postgresql.org/docs/18/functions-math.html
    kind: reference
    note: "Every arithmetic operator with the types it is defined for, including integer division and the prefix operators."
  - title: "MySQL arithmetic operators"
    url: https://dev.mysql.com/doc/refman/8.4/en/arithmetic-functions.html
    kind: reference
    note: "Division that always returns a decimal, DIV for the integer kind, and the result types MySQL picks."
  - title: "SQLite operators"
    url: https://www.sqlite.org/lang_expr.html#operators
    kind: reference
    note: "SQLite's fixed set of operators, which never overload, and how its comparisons order values of different storage classes."
---

An operator in an expression is a name, and the catalog has many operators for most names. `+` alone is defined for every number type, for dates and times, for intervals, for points and for network addresses. PostgreSQL picks one by looking at the types on each side, in a fixed order of steps that ends either with exactly one operator or with an error. The steps are short, and this lesson walks every one of them.

## The candidates

psql lists the operators of one name:

```console runnable
$ psql -c "\do ^"
                                     List of operators
   Schema   | Name |  Left arg type   |  Right arg type  |   Result type    |  Description   
------------+------+------------------+------------------+------------------+----------------
 pg_catalog | ^    | double precision | double precision | double precision | exponentiation
 pg_catalog | ^    | numeric          | numeric          | numeric          | exponentiation
(2 rows)

```

Two candidates, and neither takes integers. Both can be reached from integers, through the implicit casts from this module's first lesson, and the choice shows in the type of the result:

```console runnable
$ psql -tAc "SELECT 2 ^ 3, pg_typeof(2 ^ 3), 2.0 ^ 3, pg_typeof(2.0 ^ 3)"
8|double precision|8.0000000000000000|numeric
```

With two integers both operators need a conversion on both sides, and the one that takes `double precision`, the preferred type of the numeric category, wins. With `2.0` on the left one side already matches the `numeric` operator exactly, and an exact match counts for more than a preferred type. The rest of the lesson is the order in which those two considerations, and three others, are applied.

`pg_operator` holds the same rows, with the operand types as oids:

```console runnable
$ psql -tAc "SELECT oprleft::regtype, oprright::regtype, oprresult::regtype FROM pg_operator WHERE oprname = '+' AND oprleft IN ('smallint'::regtype, 'integer'::regtype, 'bigint'::regtype) AND oprright IN ('smallint'::regtype, 'integer'::regtype, 'bigint'::regtype) ORDER BY oprleft::regtype::text, oprright::regtype::text"
bigint|bigint|bigint
bigint|integer|bigint
bigint|smallint|bigint
integer|bigint|bigint
integer|integer|integer
integer|smallint|integer
smallint|bigint|bigint
smallint|integer|integer
smallint|smallint|smallint
```

Every pair of integer types has an addition of its own. These cross-type operators exist so that mixing integer types needs no conversion at all, which is the first rule in action.

## Step one: an exact match

The parser first looks for an operator whose operand types are exactly the types it has. If there is one, it is used, and nothing else is considered:

```console runnable
$ psql -tAc "SELECT pg_typeof(2::smallint + 2::bigint), 7 / 2, -7 / 2, 7 / 2.0, 7 / 2::float8"
bigint|3|-3|3.5000000000000000|3.5
```

`smallint + bigint` exists, so it is used, and the result is a `bigint`. `7 / 2` is the exact match `integer / integer`, which divides integers and drops the remainder, towards zero for a negative result too. That is the operator most often picked against the writer's wishes, and the fix is to make one side a type whose division keeps the fraction: then `numeric / numeric` or `double precision / double precision` is the better match.

A literal with no type takes part in step one with a guess: when one side is `unknown` and the other has a type, the parser assumes the unknown is of the same type:

```console runnable
$ psql -tAc "SELECT '2' + 2, pg_typeof('2' + 2)"
4|integer

$ psql -tAc "SELECT 2 + '2.5'"
ERROR:  invalid input syntax for type integer: "2.5"
LINE 1: SELECT 2 + '2.5'
                   ^
```

In both, the guess finds `integer + integer`, the operator is settled, and only then is the literal read, by the integer input function. `'2.5'` is not an integer, so the statement fails at the literal, not at the operator. Writing `2.5` without quotes makes it a `numeric`, and the steps below take over.

The guess is made from the other side alone, whatever the literal looks like:

```console runnable
$ psql -tAc "SELECT '2026-10-25' + interval '1 day'"
ERROR:  invalid input syntax for type interval: "2026-10-25"
LINE 1: SELECT '2026-10-25' + interval '1 day'
               ^

$ psql -tAc "SELECT date '2026-10-25' + interval '1 day'"
2026-10-26 00:00:00
```

`interval + interval` exists, so the date was read as an interval and failed. The literal needed its own type, and with it `date + interval` is an exact match.

## Step two: the best of the rest

Without an exact match the parser takes every operator of that name and cuts the list in turn:

1. Drop the candidates the operands cannot reach by implicit casts. An unknown literal is taken to reach anything.
2. Keep the candidates with the most operands that match exactly.
3. Keep the candidates that take a preferred type at the most positions where a conversion is needed.
4. For an unknown operand, choose the string category if any candidate takes a string type there, or else the one category all the candidates agree on, and keep the candidates that take that category, preferring its preferred type.
5. If the known operands all have one type, assume the unknown ones have it too, and keep the candidates that accept that.

As soon as one candidate is left it is used. If none is left at the first cut, the operator does not exist; if more than one is left at the end, it is not unique. The floating point types show steps 2 and 3 at work, because they have additions across the two of them:

```console runnable
$ psql -tAc "SELECT oprleft::regtype, oprright::regtype, oprresult::regtype FROM pg_operator WHERE oprname = '+' AND oprleft IN ('real'::regtype, 'double precision'::regtype) ORDER BY oprleft::regtype::text, oprright::regtype::text"
double precision|double precision|double precision
double precision|real|double precision
real|double precision|double precision
real|real|real

$ psql -tAc "SELECT pg_typeof(2::bigint + 1.5::numeric), pg_typeof(1.5::numeric + 1.5::real), pg_typeof(2 + 1.5::real), pg_typeof(1.5::real + 1.5::real)"
numeric|double precision|double precision|real
```

In the first, `numeric + numeric` is the only candidate that matches a side exactly, the right one, and a `bigint` reaches `numeric` implicitly, so step 2 settles it. The second is a closer race. `numeric + numeric` goes at the first cut, because a `real` does not convert to `numeric` implicitly. The four additions above remain, and two of them match the `real` on the right exactly: `real + real` and `double precision + real`. Step 3 separates them on the left, where both need a conversion: `double precision` is the preferred type, so `double precision + real` is chosen, and its result is a `double precision`. An integer and a `real` go the same way. Only two `real` values add up to a `real`, because only then is there an exact match on both sides.

## Unknown on both sides

With no types at all, step one cannot guess, and step 4 decides:

```console runnable
$ psql -tAc "SELECT '1' + '2'"
ERROR:  operator is not unique: unknown + unknown
LINE 1: SELECT '1' + '2'
                   ^
HINT:  Could not choose a best candidate operator. You might need to add explicit type casts.

$ psql -tAc "SELECT 'abc' || 'def', pg_typeof('abc' || 'def'), '10' > '9', 10 > 9"
abcdef|text|f|t
```

No `+` takes a string, and the ones left take numbers, dates, intervals and more, so no category can be chosen. `||` and `>` both have string candidates, and step 4 picks the string category whenever it is offered, since an unknown literal looks like a string. Then `text`, the preferred string type, is used. For `||` that is the right answer. For `>` it means `'10'` and `'9'` are compared as text, character by character, and `'1'` sorts before `'9'`. The operator was resolved exactly by the rules and still not as intended; numbers written without quotes, or a cast on either side, give the comparison between integers.

A prefix operator has one operand, so an unknown one is decided by the same step:

```console runnable
$ psql -tAc "SELECT @ '-5', pg_typeof(@ '-5')"
5|double precision

$ psql -tAc "SELECT - '5'"
ERROR:  operator is not unique: - unknown
LINE 1: SELECT - '5'
               ^
HINT:  Could not choose a best candidate operator. You might need to add explicit type casts.

$ psql -tAc "SELECT oprright::regtype FROM pg_operator WHERE oprname = '-' AND oprleft = 0 ORDER BY oprright::regtype::text"
bigint
double precision
integer
interval
numeric
real
smallint
```

The absolute value `@` is defined only for number types, so the numeric category is chosen and its preferred type with it. A prefix minus is defined for `interval` as well, which is a timespan, so the candidates do not agree on a category and nothing can be chosen.

## A known type on one side

Step 5 is the one that resolves most expressions written in practice, and its failure is one of the best-known errors in PostgreSQL:

```console runnable
$ psql -tAc "SELECT pg_typeof(now() + '1 day')"
timestamp with time zone

$ psql -tAc "SELECT current_date + '1 day'"
ERROR:  operator is not unique: date + unknown
LINE 1: SELECT current_date + '1 day'
                            ^
HINT:  Could not choose a best candidate operator. You might need to add explicit type casts.

$ psql -tAc "SELECT oprright::regtype, oprresult::regtype FROM pg_operator WHERE oprname = '+' AND oprleft = 'date'::regtype ORDER BY oprright::regtype::text"
integer|date
interval|timestamp without time zone
time with time zone|timestamp with time zone
time without time zone|timestamp without time zone
```

A `timestamp with time zone` can be added to only one thing, an `interval`, so `now() + '1 day'` has one candidate after step 2, and the literal is read as an interval. A `date` can be added to four, in three categories. Step 4 finds no string category among them and no single category to choose. Step 5 assumes the literal is a `date`, and no candidate takes a date on the right. The fix is to say which addition is meant:

```console runnable
$ psql -tAc "SELECT date '2026-10-25' + 1, date '2026-10-25' + interval '1 day'"
2026-10-26|2026-10-26 00:00:00
```

Adding an integer counts days and keeps a `date`; adding an interval produces a timestamp. Step 5 is also what makes an array literal work:

```console runnable
$ psql -tAc "SELECT ARRAY[1, 2] <@ '{1,2,3}'"
t
```

`<@` with an integer array on the left could be containment between arrays, or of an element in a range or in a multirange. Those operators take polymorphic types, none of them preferred, so step 5 assumes the literal is an integer array too, and only containment between arrays accepts one.

## An operator of your own

An operator added with `CREATE OPERATOR` joins the candidates on equal terms. This one appends plus signs to a string:

```console runnable
$ psql -c "CREATE FUNCTION text_plus_int(t text, n integer) RETURNS text LANGUAGE sql RETURN t || repeat('+', n)" -c "CREATE OPERATOR + (LEFTARG = text, RIGHTARG = integer, FUNCTION = text_plus_int)"
CREATE FUNCTION
CREATE OPERATOR

$ psql -tAc "SELECT 'abc'::text + 2, 'abc'::varchar + 2, '1' + 2"
abc++|abc++|3

$ psql -tAc "SELECT 'abc' + 2"
ERROR:  invalid input syntax for type integer: "abc"
LINE 1: SELECT 'abc' + 2
               ^
```

`'abc'::text + 2` is an exact match for the new operator. A `varchar` reaches it through its implicit cast to `text`, and no other `+` takes a string. But `'1' + 2` is still integer addition, and so is `'abc' + 2`: step one guesses that the unknown literal is an integer, finds `integer + integer`, and never sees the new operator. An operator is used for a literal only when the literal has been given its type.

```console runnable
$ psql -c "DROP OPERATOR + (text, integer)" -c "DROP FUNCTION text_plus_int(text, integer)"
DROP OPERATOR
DROP FUNCTION
```

The guess in step one has a variant for domains, and it can pass over an operator written for a domain:

```console runnable
$ psql -q -c "CREATE DOMAIN code AS text CHECK (VALUE = upper(VALUE))" -c "CREATE FUNCTION code_eq_text(a code, b text) RETURNS boolean LANGUAGE sql RETURN a::text = upper(b)" -c "CREATE OPERATOR = (LEFTARG = code, RIGHTARG = text, FUNCTION = code_eq_text)" -c "CREATE TABLE coded (c code)" -c "INSERT INTO coded VALUES ('ABC')"

$ psql -tAc "SELECT count(*) FILTER (WHERE c = 'abc'), count(*) FILTER (WHERE c = text 'abc') FROM coded"
0|1
```

The operator `code = text` compares without regard to case, and the first count did not use it. With an unknown on the right, step one assumed the literal was a `code` and found no `code = code`. For a domain it then tries the base type on both sides, found `text = text`, and used that, so `'ABC'` was compared with `'abc'` as text. Typing the literal as `text` makes the domain operator an exact match. An operator meant for a domain is reached only by an operand of exactly the types it declares.

## Reading the two errors

The two failures have different SQLSTATEs, and they call for different fixes:

```console runnable
$ psql -c '\set VERBOSITY sqlstate' -c "SELECT 'abc'::text - 1" -c "SELECT '1' + '2'"
ERROR:  42883
ERROR:  42725
```

`42883`, operator does not exist, means no candidate survived the first cut: nothing of that name accepts these types even through implicit casts. The fix is a cast that brings an operand to a type the operator is defined for, or a different operator. `42725`, operator is not unique, means several survived every step and nothing could separate them. It almost always involves an unknown literal, and the fix is to give the literal a type, which leaves one exact match. Both errors carry the same hint about explicit casts, so the SQLSTATE or the first words of the message are what tell them apart.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT '1' + '2', 7 / 2, 7 / 2.0, '10' > '9', 10 > 9, '1' > 9, 1 || 2;"
3|3|3.5|0|1|1|12
```

SQLite has a fixed set of operators and never overloads them. `+` is always arithmetic and converts strings to numbers; `||` is always concatenation and converts numbers to text. Integer division drops the remainder, as in PostgreSQL. Comparisons between two constants do not convert at all: two strings compare as text, so `'10' > '9'` is false here too, and a string compared with a number is always the larger, so `'1' > 9` is true.

```console runnable
$ mysql learner -N -B -e "SELECT '1' + '2', 7 / 2, 7 DIV 2, '10' > '9', '10' > 9, 1 || 2; SHOW WARNINGS"
3	3.5000	3	0	1	1
Warning	1287	'|| as a synonym for OR' is deprecated and will be removed in a future release. Please use OR instead
```

MySQL's `/` always returns a decimal, and `DIV` is the integer division. Two strings compare as strings, but a string compared with a number is converted to a number, so `'10' > 9` is true. `||` is not concatenation at all unless the `PIPES_AS_CONCAT` mode is set: by default it is a deprecated spelling of `OR`, and `1 || 2` is true.

```quiz
id: oper-preferred
question: What type is 2 ^ 3, and why?
options:
  - text: double precision, because both candidates need conversions and the one taking the preferred numeric type wins
    correct: true
  - integer, because both operands are integers
  - numeric, because numeric is exact
  - bigint, because a power can overflow an integer
explain: ^ is defined for double precision and for numeric only. 2.0 ^ 3 is numeric instead, because the left side matches the numeric operator exactly.
```

```quiz
id: oper-unknown-guess
question: Why does '2' + 2 return 4, while 2 + '2.5' fails?
options:
  - text: The unknown literal is assumed to have the other side's type, integer + integer is found, and '2.5' is not an integer
    correct: true
  - The literal on the left is read as numeric and the one on the right as integer
  - Addition is only defined with the literal on the left
  - The literal 2.5 cannot be converted to any number type
explain: Step one settles the operator before the literal is read. Writing 2.5 without quotes makes it numeric, and numeric + numeric is chosen.
```

```quiz
id: oper-string-bias
question: SELECT '10' > '9' returns false. Why?
options:
  - text: Both sides are unknown, the string category is chosen when any candidate offers it, and the comparison is between texts
    correct: true
  - Comparisons between literals are always false
  - The values are compared as integers and 10 is converted to 1
  - The comparison is between their lengths
explain: Character by character, '1' sorts before '9'. Writing the numbers without quotes, or casting either side, makes it an integer comparison.
```

```quiz
id: oper-date-unknown
question: now() + '1 day' works, but current_date + '1 day' is not unique. What is the difference?
options:
  - text: A timestamp with time zone can be added only to an interval, while a date has four additions in three categories, none of which takes a date on the right
    correct: true
  - current_date is not a function
  - Dates cannot be added to anything
  - The literal is read as a date in the second case and fails
explain: With one candidate left, the literal is read as an interval. For a date, nothing separates the candidates; write + 1 for a day, or + interval '1 day' for a timestamp.
```

```quiz
id: oper-two-errors
question: An expression fails with operator is not unique. What is the usual fix?
options:
  - text: Give the unknown literal a type, so that one operator matches exactly
    correct: true
  - Create an operator for the types involved
  - Cast the result of the expression
  - Change the order of the operands
explain: Not unique means several candidates survived every step, nearly always because of an untyped literal. Does not exist means none survived the first cut, and needs a cast to a type the operator takes.
```

```mistakes
- **Dividing two integers and expecting a fraction.** 7 / 2 is the exact match integer / integer, and it is 3; make one side numeric.
- **Quoting a number in a comparison.** '10' > '9' compares text and is false; write the numbers bare.
- **Adding a quoted interval to a date.** current_date + '1 day' is not unique; write + 1, or + interval '1 day'.
- **Expecting a new operator to catch literals.** 'abc' + 2 still means integer addition, because step one guesses the literal is an integer.
- **Writing an operator for a domain and comparing with a bare literal.** The base type's operator is found first; type the literal, or put the operator on the base type.
- **Treating the two errors as one.** Does not exist needs a type the operator takes; not unique needs a type on the literal.
- **Writing || for concatenation in MySQL.** It is OR there unless PIPES_AS_CONCAT is set; use CONCAT.
```

## Practice

```task
id: oper-exact-first
title: The exact match first
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `types.txt`: one line, pipe separated, the types of `2 ^ 3`, `2.0 ^ 3`, `2::smallint + 2::bigint`, `1.5::real + 1.5::real` and `1.5::real + 2`.
  - `division.txt`: one line, pipe separated, `7 / 2`, `7 / 2.0` rounded to one decimal place, and `-7 / 2`.
  - `guess.txt`: one line, pipe separated, `'2' + 2` and the count of lines saying the input is not a valid integer, from `2 + '2.5'`.
  - `pairs.txt`: one line, the number of `+` operators in `pg_operator` whose left and right operands are both one of `smallint`, `integer` and `bigint`.
folder: /home/learner/lab/type-conversion/oper-exact
setup: |
  mkdir -p /home/learner/lab/type-conversion/oper-exact
  rm -f /home/learner/lab/type-conversion/oper-exact/*.txt
hints:
  - 'pg_typeof shows which operator was chosen, through the type of its result.'
  - 'An unknown literal next to an integer is assumed to be an integer before anything is read.'
  - 'oprleft and oprright are type oids; compare them with a list of regtype values.'
checks:
  - name: Preferred, exact, cross-type, exact, preferred again
    run: cd /home/learner/lab/type-conversion/oper-exact && test -s types.txt && cat types.txt
    expect: "double precision|numeric|bigint|real|double precision"
  - name: Integer division, and the fix
    run: cd /home/learner/lab/type-conversion/oper-exact && test -s division.txt && cat division.txt
    expect: "3|3.5|-3"
  - name: The guess settles the operator
    run: cd /home/learner/lab/type-conversion/oper-exact && test -s guess.txt && cat guess.txt
    expect: "4|1"
  - name: An addition for every pair
    run: cd /home/learner/lab/type-conversion/oper-exact && test -s pairs.txt && cat pairs.txt
    expect: "9"
solution: |
  cd ~/lab/type-conversion/oper-exact
  psql -tAc "SELECT pg_typeof(2 ^ 3), pg_typeof(2.0 ^ 3), pg_typeof(2::smallint + 2::bigint), pg_typeof(1.5::real + 1.5::real), pg_typeof(1.5::real + 2)" > types.txt
  psql -tAc "SELECT 7 / 2, round(7 / 2.0, 1), -7 / 2" > division.txt
  a=$(psql -tAc "SELECT '2' + 2")
  b=$(psql -tAc "SELECT 2 + '2.5'" 2>&1 | grep -c 'invalid input syntax for type integer')
  echo "$a|$b" > guess.txt
  psql -tAc "SELECT count(*) FROM pg_operator WHERE oprname = '+' AND oprleft IN ('smallint'::regtype, 'integer'::regtype, 'bigint'::regtype) AND oprright IN ('smallint'::regtype, 'integer'::regtype, 'bigint'::regtype)" > pairs.txt
  cat types.txt division.txt guess.txt pairs.txt
```

```task
id: oper-unknown-pairs
title: When the literal has no type
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `ambiguous.txt`: one line, the count of lines saying the operator is not unique, from `'1' + '2'`.
  - `strings.txt`: one line, pipe separated, `'10' > '9'`, `10 > 9` and `'10'::int > '9'`.
  - `prefix.txt`: one line, pipe separated, the value and the type of `@ '-8'`, and the count of lines saying the operator is not unique, from `- '8'`.
  - `dates.txt`: one line, pipe separated, the count of lines saying the operator is not unique, from `current_date + '2 days'`, then `date '2026-02-27' + 2`, then `date '2026-02-27' + interval '2 days'`.
folder: /home/learner/lab/type-conversion/oper-unknown
setup: |
  mkdir -p /home/learner/lab/type-conversion/oper-unknown
  rm -f /home/learner/lab/type-conversion/oper-unknown/*.txt
hints:
  - 'With two unknowns the string category is chosen whenever a candidate offers it.'
  - 'A prefix minus is defined for interval as well as for numbers; the absolute value is not.'
  - 'Send the standard error of psql into the pipeline with 2>&1 before counting what it printed.'
checks:
  - name: Nothing separates the additions
    run: cd /home/learner/lab/type-conversion/oper-unknown && test -s ambiguous.txt && cat ambiguous.txt
    expect: "1"
  - name: Text first, then numbers
    run: cd /home/learner/lab/type-conversion/oper-unknown && test -s strings.txt && cat strings.txt
    expect: "f|t|t"
  - name: One category, then two
    run: cd /home/learner/lab/type-conversion/oper-unknown && test -s prefix.txt && cat prefix.txt
    expect: "8|double precision|1"
  - name: Say which addition
    run: cd /home/learner/lab/type-conversion/oper-unknown && test -s dates.txt && cat dates.txt
    expect: "1|2026-03-01|2026-03-01 00:00:00"
solution: |
  cd ~/lab/type-conversion/oper-unknown
  psql -tAc "SELECT '1' + '2'" 2>&1 | grep -c 'operator is not unique' > ambiguous.txt
  psql -tAc "SELECT '10' > '9', 10 > 9, '10'::int > '9'" > strings.txt
  a=$(psql -tAc "SELECT @ '-8', pg_typeof(@ '-8')")
  b=$(psql -tAc "SELECT - '8'" 2>&1 | grep -c 'operator is not unique')
  echo "$a|$b" > prefix.txt
  c=$(psql -tAc "SELECT current_date + '2 days'" 2>&1 | grep -c 'operator is not unique')
  d=$(psql -tAc "SELECT date '2026-02-27' + 2, date '2026-02-27' + interval '2 days'")
  echo "$c|$d" > dates.txt
  cat ambiguous.txt strings.txt prefix.txt dates.txt
```

```task
id: oper-your-own
title: An operator of your own
goal: |
  The button below empties the working folder and drops the operator `+ (text, integer)` and the function `stars(text, integer)` if they are there.

  Create a function `stars(t text, n integer)` that returns `t` followed by `n` asterisks, and an operator `+` that takes `text` on the left and `integer` on the right and calls it. Then write four files, as bare lines with no headers:

  - `own.txt`: one line, `'ab'::text + 3`.
  - `varchar.txt`: one line, `'ab'::varchar(5) + 1`.
  - `still.txt`: one line, pipe separated, `'5' + 3` and the count of lines saying the input is not a valid integer, from `'ab' + 3`.
  - `operator.txt`: one line, the function behind the operator `+ (text, integer)`, read from `pg_operator` as a `regproc`.
folder: /home/learner/lab/type-conversion/oper-own
setup: |
  mkdir -p /home/learner/lab/type-conversion/oper-own
  rm -f /home/learner/lab/type-conversion/oper-own/*.txt
  psql -q -c "DROP OPERATOR IF EXISTS + (text, integer)" \
    -c "DROP FUNCTION IF EXISTS stars(text, integer)"
hints:
  - 'A SQL function can return an expression directly: CREATE FUNCTION ... RETURNS text LANGUAGE sql RETURN t || repeat(''*'', n).'
  - 'CREATE OPERATOR takes LEFTARG, RIGHTARG and FUNCTION.'
  - 'An unknown literal next to an integer is still assumed to be an integer; the new operator is never considered.'
checks:
  - name: The operator is in the catalog
    run: psql -tAc "SELECT oprresult::regtype FROM pg_operator WHERE oprname = '+' AND oprleft = 'text'::regtype AND oprright = 'integer'::regtype"
    expect: "text"
  - name: An exact match
    run: cd /home/learner/lab/type-conversion/oper-own && test -s own.txt && cat own.txt
    expect: "ab***"
  - name: Reached through the cast to text
    run: cd /home/learner/lab/type-conversion/oper-own && test -s varchar.txt && cat varchar.txt
    expect: "ab*"
  - name: Literals still add as integers
    run: cd /home/learner/lab/type-conversion/oper-own && test -s still.txt && cat still.txt
    expect: "8|1"
  - name: The function behind it
    run: cd /home/learner/lab/type-conversion/oper-own && test -s operator.txt && cat operator.txt
    expect: "stars"
solution: |
  cd ~/lab/type-conversion/oper-own
  psql -c "CREATE FUNCTION stars(t text, n integer) RETURNS text LANGUAGE sql RETURN t || repeat('*', n)" -c "CREATE OPERATOR + (LEFTARG = text, RIGHTARG = integer, FUNCTION = stars)"
  psql -tAc "SELECT 'ab'::text + 3" > own.txt
  psql -tAc "SELECT 'ab'::varchar(5) + 1" > varchar.txt
  a=$(psql -tAc "SELECT '5' + 3")
  b=$(psql -tAc "SELECT 'ab' + 3" 2>&1 | grep -c 'invalid input syntax for type integer')
  echo "$a|$b" > still.txt
  psql -tAc "SELECT oprcode::regproc FROM pg_operator WHERE oprname = '+' AND oprleft = 'text'::regtype AND oprright = 'integer'::regtype" > operator.txt
  cat own.txt varchar.txt still.txt operator.txt
```
